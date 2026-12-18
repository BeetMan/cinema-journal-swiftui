import UIKit
import MovieTrackerCore

/// 一次识别的结果
struct TicketScan {
    enum Source: Equatable {
        /// 云端视觉模型直接看图（辅以本机 OCR 文字）
        case cloud(provider: String, model: String)
        /// 本机识别（Apple 智能本机模型或离线规则）
        case local(LocalEngine, fallbackReason: FallbackReason? = nil)
    }

    enum LocalEngine: Equatable {
        case appleIntelligence
        case rules

        var label: String {
            switch self {
            case .appleIntelligence: "Apple 智能"
            case .rules: "本机规则"
            }
        }
    }

    enum FallbackReason: Equatable {
        case notConfigured(String)
        case cloudFailed(message: String, needsSettings: Bool)
    }

    var draft: TicketDraft
    var source: Source
}

struct TicketScanError: LocalizedError {
    let message: String
    var needsSettings = false

    var errorDescription: String? { message }
}

/// 识别一张票：
/// - 本机模式：Vision OCR → Apple 智能本机大模型（iOS 26+）结构化提取，不可用或失败时回退离线规则。
/// - 云端模式：自动涂掉二维码/条形码后把截图与 OCR 辅助文字发给视觉模型；不拿本机正则污染 AI 明确留空的字段，
///   仅在云端未配置或请求失败时降级本机识别并明确提示原因。
enum TicketRecognizer {
    static func recognize(
        _ image: UIImage,
        knownRegions: [String],
        progress: @MainActor (String) -> Void
    ) async throws -> TicketScan {
        guard let upright = image.uprightCGImage(maxSide: 3000) else {
            throw TicketScanError(message: "这张图片读不出来，换一张试试")
        }

        await progress("正在读取票面文字…")
        let lines = (try? await TicketOCR.recognize(upright)) ?? []
        let text = TicketOCR.fullText(lines)
        try Task.checkCancellation()

        // 1. 本机识别模式：完全离线，不联网
        if VisionSettings.mode == .local {
            return await recognizeLocally(
                text: text,
                lines: lines,
                knownRegions: knownRegions,
                fallbackReason: nil,
                progress: progress
            )
        }

        // 2. 云端 AI 模式：校验配置是否完整
        let reader = VisionSettings.reader()
        if !reader.isConfigured {
            let reason: String
            if reader.baseURL == nil {
                reason = "还没填自定义接口地址"
            } else if !reader.hasKey {
                reason = "还没填 \(reader.provider.shortName) 的 API Key"
            } else {
                reason = "还没填模型名称"
            }
            return await recognizeLocally(
                text: text,
                lines: lines,
                knownRegions: knownRegions,
                fallbackReason: .notConfigured(reason),
                progress: progress
            )
        }

        await progress("正在使用 \(reader.modelName) 识别…")

        // 取票二维码拿去就能取票：涂掉后再上传
        guard let masked = try? await Task.detached(priority: .userInitiated, operation: {
            try TicketOCR.maskingBarcodes(upright)
        }).value, let jpeg = UIImage(cgImage: masked).jpegForRecognition() else {
            return try await fallbackOrThrow(
                message: "图片预处理失败，未能上传",
                needsSettings: false,
                text: text, lines: lines, knownRegions: knownRegions, progress: progress
            )
        }

        do {
            var draft = try await reader.read(jpeg: jpeg, ocrText: text.isEmpty ? nil : text)
            // 仅当 AI 漏掉最基础的片名/日期/影院时才用本机兜底，不污染 AI 明确留空的票价、特效厅、备注
            if draft.title.isEmpty || draft.date.isEmpty || draft.cinema.isEmpty {
                let local = TicketText.parse(text, lines: lines, knownRegions: knownRegions)
                draft.fillMissingCoreFields(from: local)
            }
            return TicketScan(draft: draft, source: .cloud(provider: reader.provider.shortName, model: reader.modelName))
        } catch let error as TicketReaderError {
            try Task.checkCancellation()
            let needsSettings: Bool = switch error {
            case .missingKey, .missingBaseURL, .missingModel, .invalidKey, .modelNotFound: true
            default: false
            }
            return try await fallbackOrThrow(
                message: error.localizedDescription,
                needsSettings: needsSettings,
                text: text, lines: lines, knownRegions: knownRegions, progress: progress
            )
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            return try await fallbackOrThrow(
                message: KeyChecker.describe(error, service: reader.provider.shortName),
                needsSettings: false,
                text: text, lines: lines, knownRegions: knownRegions, progress: progress
            )
        }
    }

    private static func recognizeLocally(
        text: String,
        lines: [OCRLine],
        knownRegions: [String],
        fallbackReason: TicketScan.FallbackReason?,
        progress: @MainActor (String) -> Void
    ) async -> TicketScan {
        if OnDeviceTicketLLM.isAvailable, !text.isEmpty {
            await progress("本机 Apple 智能正在整理票面…")
            if let smart = await OnDeviceTicketLLM.parse(ocrText: text, knownRegions: knownRegions) {
                return TicketScan(draft: smart, source: .local(.appleIntelligence, fallbackReason: fallbackReason))
            }
        }
        let rules = TicketText.parse(text, lines: lines, knownRegions: knownRegions)
        return TicketScan(draft: rules, source: .local(.rules, fallbackReason: fallbackReason))
    }

    private static func fallbackOrThrow(
        message: String,
        needsSettings: Bool,
        text: String,
        lines: [OCRLine],
        knownRegions: [String],
        progress: @MainActor (String) -> Void
    ) async throws -> TicketScan {
        let local = await recognizeLocally(
            text: text,
            lines: lines,
            knownRegions: knownRegions,
            fallbackReason: .cloudFailed(message: message, needsSettings: needsSettings),
            progress: progress
        )
        guard local.draft.hasContent else {
            throw TicketScanError(message: message, needsSettings: needsSettings)
        }
        return local
    }
}

extension UIImage {
    /// 按方向摆正、最长边不超过 maxSide 的位图（拍照的竖图本身是横着存的）
    func uprightCGImage(maxSide: CGFloat) -> CGImage? {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let ratio = min(1, maxSide / max(pixels.width, pixels.height))
        if ratio == 1, imageOrientation == .up, let cgImage { return cgImage }
        let target = CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            // 透明底的图垫白，免得黑字落在黑底上
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            draw(in: CGRect(origin: .zero, size: target))
        }.cgImage
    }

    /// 识别用的 JPEG：最长边不超过 1600 像素，质量 0.92
    func jpegForRecognition(maxSide: CGFloat = 1600) -> Data? {
        guard let upright = uprightCGImage(maxSide: maxSide) else { return nil }
        return UIImage(cgImage: upright).jpegData(compressionQuality: 0.92)
    }
}
