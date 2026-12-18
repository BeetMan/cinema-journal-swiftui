// 影见的临时图标：放映厅的暗底 + 一张琥珀色的电影票，票面「影」，票根「见」
// 用法：swift scripts/placeholder-icon.swift YingJian/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let out = URL(fileURLWithPath: CommandLine.arguments[1])

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
// 不带透明通道：App 图标要求不透明
let ctx = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
)!
let full = CGRect(x: 0, y: 0, width: size, height: size)

// 底：上暖下黑
let background = CGGradient(colorsSpace: space, colors: [rgb(0x2E261F), rgb(0x0D0C0B)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(background, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 0, y: 0), options: [])

// 放映机的光
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xF59E0B, 0.30), rgb(0xF59E0B, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 560), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 560), endRadius: 560, options: [])

// 票：中心 (512, 500)，微微向右上倾
let w: CGFloat = 760, h: CGFloat = 440, radius: CGFloat = 54
let ticket = CGRect(x: -w / 2, y: -h / 2, width: w, height: h)
let perforationX = ticket.minX + w * 0.69
let notch: CGFloat = 44

ctx.saveGState()
ctx.translateBy(x: 512, y: 498)
ctx.rotate(by: 8 * .pi / 180)

ctx.setShadow(offset: CGSize(width: 0, height: -30), blur: 70, color: rgb(0x000000, 0.65))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)

// 先裁成票身，再用奇偶规则挖掉撕线上下两个半圆缺口
let body = CGPath(roundedRect: ticket, cornerWidth: radius, cornerHeight: radius, transform: nil)
ctx.addPath(body)
ctx.clip()
let holes = CGMutablePath()
holes.addRect(ticket.insetBy(dx: -80, dy: -80))
holes.addEllipse(in: CGRect(x: perforationX - notch, y: ticket.maxY - notch, width: notch * 2, height: notch * 2))
holes.addEllipse(in: CGRect(x: perforationX - notch, y: ticket.minY - notch, width: notch * 2, height: notch * 2))
ctx.addPath(holes)
ctx.clip(using: .evenOdd)

let amber = CGGradient(
    colorsSpace: space,
    colors: [rgb(0xFCD34D), rgb(0xF59E0B), rgb(0xD97706)] as CFArray,
    locations: [0, 0.55, 1]
)!
ctx.drawLinearGradient(amber, start: CGPoint(x: ticket.minX, y: ticket.maxY),
                       end: CGPoint(x: ticket.maxX, y: ticket.minY), options: [])

// 票面的细框
let inner = ticket.insetBy(dx: 26, dy: 26)
ctx.addPath(CGPath(roundedRect: inner, cornerWidth: radius - 22, cornerHeight: radius - 22, transform: nil))
ctx.setStrokeColor(rgb(0x7C2D12, 0.28))
ctx.setLineWidth(4)
ctx.strokePath()

// 撕线：一列小孔
ctx.setFillColor(rgb(0x1F1A16))
var y = ticket.minY + notch + 26
while y < ticket.maxY - notch - 14 {
    ctx.fillEllipse(in: CGRect(x: perforationX - 7, y: y - 7, width: 14, height: 14))
    y += 30
}

func draw(_ text: String, font name: String, size: CGFloat, color: CGColor, center: CGPoint) {
    let font = CTFontCreateWithName(name as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
    ctx.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y - bounds.midY)
    CTLineDraw(line, ctx)
}

let ink = rgb(0x1C1917)
draw("影", font: "STSongti-SC-Black", size: 300, color: ink,
     center: CGPoint(x: (ticket.minX + perforationX) / 2, y: 4))
draw("见", font: "STSongti-SC-Black", size: 132, color: rgb(0x1C1917, 0.82),
     center: CGPoint(x: (perforationX + ticket.maxX) / 2, y: 4))

ctx.endTransparencyLayer()
ctx.restoreGState()

let image = ctx.makeImage()!
let destination = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("写入失败") }
print("wrote \(out.path)")
