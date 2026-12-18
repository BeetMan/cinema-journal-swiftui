import Foundation
import CoreGraphics
import CoreImage
import CoreText
import Testing
@testable import MovieTrackerCore

// 在 Mac 上画一张假票（内容都是编的），走一遍系统文字识别和二维码打码

private func renderTicket(_ rows: [(String, CGFloat)], qrPayload: String? = nil) -> CGImage {
    let width = 750, height = 1300
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var y = CGFloat(height) - 50
    for (text, size) in rows {
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        y -= size
        context.textPosition = CGPoint(x: 40, y: y)
        CTLineDraw(line, context)
        y -= size * 0.9
    }
    if let qrPayload {
        let filter = CIFilter(name: "CIQRCodeGenerator")!
        filter.setValue(Data(qrPayload.utf8), forKey: "inputMessage")
        let output = filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let qr = CIContext().createCGImage(output, from: output.extent)!
        context.interpolationQuality = .none
        context.draw(qr, in: CGRect(x: 40, y: 40, width: qr.width, height: qr.height))
    }
    return context.makeImage()!
}

private let fakeTicket: [(String, CGFloat)] = [
    ("星海归途", 64),
    ("2026年12月20日 周日 19:30", 30),
    ("示例影城（测试广场店）", 30),
    ("5号激光厅 7排8座", 30),
    ("国语 IMAX 2D", 30),
    ("实付 ¥45.00", 30),
]

@Test func ocrReadsARenderedTicket() throws {
    let lines = try TicketOCR.recognizeNow(renderTicket(fakeTicket))
    let draft = TicketText.parse(TicketOCR.fullText(lines), lines: lines)
    #expect(draft.title == "星海归途")
    #expect(draft.date == "2026.12.20")
    #expect(draft.cinema == "示例影城（测试广场店）")
    #expect(draft.hall == "5号激光厅")
    #expect(draft.seat == "7排8座")
    #expect(draft.price == 45)
    #expect(draft.format == "IMAX 2D")
    #expect(draft.note == "国语")
}

@Test func ocrLinesAreInReadingOrder() throws {
    let lines = try TicketOCR.recognizeNow(renderTicket(fakeTicket))
    let text = TicketOCR.fullText(lines)
    let title = try #require(text.range(of: "星海归途"))
    let price = try #require(text.range(of: "45"))
    #expect(title.lowerBound < price.lowerBound)
    #expect(lines.first?.box.minY ?? 999 < 150)
}

@Test func barcodesAreMaskedBeforeUpload() throws {
    let image = renderTicket(fakeTicket, qrPayload: "TEST-ONLY-0000")
    #expect(try TicketOCR.barcodeBoxes(image).count == 1)
    let masked = try TicketOCR.maskingBarcodes(image)
    #expect(try TicketOCR.barcodeBoxes(masked).isEmpty)
    // 字没被涂掉
    let lines = try TicketOCR.recognizeNow(masked)
    #expect(TicketText.parse(TicketOCR.fullText(lines), lines: lines).title == "星海归途")
}

@Test func imageWithoutBarcodesIsLeftAlone() throws {
    let image = renderTicket(fakeTicket)
    #expect(try TicketOCR.maskingBarcodes(image) === image)
}

@Test func rowsGroupSideBySideText() {
    let lines = [
        OCRLine(text: "7排8座", box: CGRect(x: 300, y: 100, width: 100, height: 30)),
        OCRLine(text: "5号厅", box: CGRect(x: 40, y: 104, width: 80, height: 30)),
        OCRLine(text: "星海归途", box: CGRect(x: 40, y: 20, width: 200, height: 60)),
    ]
    #expect(TicketOCR.fullText(lines) == "星海归途\n5号厅 7排8座")
}
