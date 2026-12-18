import Foundation
import CoreGraphics
import Vision

/// 本机识别：用系统自带的文字识别（Vision）读出票面上的字，也在这里找二维码、条形码。全程不联网
public enum TicketOCR {
    /// 读出图里的文字（简体中文 + 英文），一个识别块一行，按从上到下、从左到右排好
    public static func recognize(_ image: CGImage) async throws -> [OCRLine] {
        try await Task.detached(priority: .userInitiated) {
            try recognizeNow(image)
        }.value
    }

    static func recognizeNow(_ image: CGImage) throws -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        // 默认只认高过图高 1/32 的字：长截图里的正文会被漏掉，改成 12 像素起
        let height = CGFloat(image.height)
        request.minimumTextHeight = Float(min(1.0 / 32, 12 / max(height, 1)))
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let size = CGSize(width: image.width, height: image.height)
        let lines = (request.results ?? []).compactMap { observation -> OCRLine? in
            guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            return OCRLine(text: text, box: pixelRect(observation.boundingBox, in: size))
        }
        return rows(lines).flatMap { $0 }
    }

    /// 二维码、条形码的位置（左上角为原点，像素）
    public static func barcodeBoxes(_ image: CGImage) throws -> [CGRect] {
        let request = VNDetectBarcodesRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let size = CGSize(width: image.width, height: image.height)
        return (request.results ?? []).map { pixelRect($0.boundingBox, in: size) }
    }

    /// 把二维码、条形码涂掉：发给 AI 之前用，待看场次的取票二维码拿去就能取票。没有码时原样返回
    public static func maskingBarcodes(_ image: CGImage) throws -> CGImage {
        let boxes = try barcodeBoxes(image)
        guard !boxes.isEmpty else { return image }
        let width = image.width, height = image.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0.15, alpha: 1))
        for box in boxes {
            // 码的边缘留一圈，免得认出来的框偏小时露出一条
            let pad = max(box.width, box.height) * 0.08
            let r = box.insetBy(dx: -pad, dy: -pad)
            context.fill(CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height))
        }
        return context.makeImage() ?? image
    }

    /// 整页文字：同一排的块用空格连起来，排与排之间换行。给票面规则解析和 AI 提示用
    public static func fullText(_ lines: [OCRLine]) -> String {
        rows(lines).map { $0.map(\.text).joined(separator: " ") }.joined(separator: "\n")
    }

    /// 按位置分排：从上往下扫，和这一排在竖直方向重叠一半以上的算同一排，排内从左到右
    static func rows(_ lines: [OCRLine]) -> [[OCRLine]] {
        var rows: [[OCRLine]] = []
        var band = CGRect.null
        for line in lines.sorted(by: { $0.box.minY < $1.box.minY }) {
            let overlap = min(band.maxY, line.box.maxY) - max(band.minY, line.box.minY)
            if !band.isNull, overlap > min(band.height, line.box.height) / 2 {
                rows[rows.count - 1].append(line)
                band = band.union(line.box)
            } else {
                rows.append([line])
                band = line.box
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// Vision 的框是 0...1、左下角为原点
    private static func pixelRect(_ normalized: CGRect, in size: CGSize) -> CGRect {
        CGRect(
            x: normalized.minX * size.width,
            y: (1 - normalized.maxY) * size.height,
            width: normalized.width * size.width,
            height: normalized.height * size.height
        )
    }
}
