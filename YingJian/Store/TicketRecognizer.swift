import UIKit
import MovieTrackerCore

/// 一次识别的结果
struct TicketScan {
    enum Source: Equatable {
        /// 本机认了一遍，再交给 AI
        case ai(provider: String)
        /// 只用了本机识别
        case local(LocalReason)
    }

    enum LocalReason: Equatable {
        case noKey
        case localOnly
        /// AI 没认成，退回本机认出的
        case aiFailed(message: String, needsSettings: Bool)
    }

    var draft: TicketDraft
    var source: Source
}

struct TicketScanError: LocalizedError {
    let message: String
    var needsSettings = false

    var errorDescription: String? { message }
}

/// 识别一张票：先用系统自带的文字识别在本机认一遍、按规则填；
/// 填了 Key 又没设置只在本机时，把截图（二维码、条形码先涂掉）和认出的字一起交给 AI，AI 漏掉的栏用本机的补上
enum TicketRecognizer {
    static func recognize(
        _ image: UIImage,
        knownRegions: [String],
        progress: @MainActor (String) -> Void
    ) async throws -> TicketScan {
        guard let upright = image.uprightCGImage(maxSide: 3000) else {
            throw TicketScanError(message: "这张图片读不出来，换一张试试")
        }
        // 本机识别出错不要紧，还有 AI
        let lines = (try? await TicketOCR.recognize(upright)) ?? []
        let text = TicketOCR.fullText(lines)
        let local = TicketText.parse(text, lines: lines, knownRegions: knownRegions)
        try Task.checkCancellation()

        let reader = VisionSettings.reader()
        guard reader.hasKey else { return TicketScan(draft: local, source: .local(.noKey)) }
        guard !VisionSettings.localOnly else { return TicketScan(draft: local, source: .local(.localOnly)) }

        await progress("\(reader.provider.name) 在看这张票，通常要十几秒")
        func fallBack(_ message: String, needsSettings: Bool = false) throws -> TicketScan {
            guard local.hasContent else { throw TicketScanError(message: message, needsSettings: needsSettings) }
            return TicketScan(draft: local, source: .local(.aiFailed(message: message, needsSettings: needsSettings)))
        }
        // 取票二维码拿去就能取票：涂不掉就不上传
        guard let masked = try? await Task.detached(priority: .userInitiated, operation: {
            try TicketOCR.maskingBarcodes(upright)
        }).value, let jpeg = UIImage(cgImage: masked).jpegForRecognition() else {
            return try fallBack("没能先涂掉二维码，这次没有上传")
        }
        do {
            var draft = try await reader.read(jpeg: jpeg, ocrText: text.isEmpty ? nil : text)
            draft.fillGaps(from: local)
            return TicketScan(draft: draft, source: .ai(provider: reader.provider.name))
        } catch let error as TicketReaderError {
            try Task.checkCancellation()
            switch error {
            case .missingKey, .invalidKey, .modelNotFound:
                return try fallBack(error.localizedDescription, needsSettings: true)
            default:
                return try fallBack(error.localizedDescription)
            }
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            return try fallBack(KeyChecker.describe(error, service: reader.provider.name))
        }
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

    /// 识别用的 JPEG：最长边不超过 1600 像素，质量 0.92（与网页版一致）
    func jpegForRecognition(maxSide: CGFloat = 1600) -> Data? {
        guard let upright = uprightCGImage(maxSide: maxSide) else { return nil }
        return UIImage(cgImage: upright).jpegData(compressionQuality: 0.92)
    }
}
