// 影见正式应用图标生成脚本：V2（复古放映机双盘 × 35mm 撕票）
// 输出三套 1024×1024 不透明 PNG（浅色默认 / 深色自动切换 / 单色着色 Tinted）
// 用法：swift scripts/generate-app-icon.swift YingJian/Assets.xcassets/AppIcon.appiconset
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outDir: URL
if CommandLine.arguments.count >= 2 {
    outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
} else {
    outDir = URL(fileURLWithPath: "YingJian/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
}

let S = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ciContext = CIContext(options: [.workingColorSpace: space])

enum IconMode {
    case light   // AC-2 暖棉纸浅底 + 赤陶主票「影」+ 炭黑副券「见」
    case dark    // AC-1 影院炭黑底 + 暖白主票「影」+ 琥珀副券「见」
    case tinted  // Apple HIG 单色灰度层次，适配 iOS 18/26 着色与透明玻璃模式
}

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

func makeContext(opaque: Bool = true) -> CGContext {
    let info = opaque ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
    let ctx = CGContext(
        data: nil, width: S, height: S, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: info
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    return ctx
}

func drawBlurredLayer(into dst: CGContext, radius: CGFloat, _ draw: (CGContext) -> Void) {
    let layer = makeContext(opaque: false)
    draw(layer)
    guard let rawImg = layer.makeImage() else { return }
    let ci = CIImage(cgImage: rawImg)
    guard let blur = CIFilter(name: "CIGaussianBlur") else { return }
    blur.setValue(ci, forKey: kCIInputImageKey)
    blur.setValue(radius, forKey: kCIInputRadiusKey)
    guard let out = blur.outputImage,
          let blurredCG = ciContext.createCGImage(out, from: CGRect(x: 0, y: 0, width: S, height: S)) else { return }
    dst.draw(blurredCG, in: CGRect(x: 0, y: 0, width: S, height: S))
}

func drawPaperGrain(_ ctx: CGContext, rect: CGRect, seed: UInt64, intensity: CGFloat, monochrome: Bool = false) {
    ctx.saveGState()
    var s = seed
    func nextRand() -> CGFloat {
        s = s &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((s >> 33) & 0xFFFF) / 65535.0
    }
    let darkHex: UInt32 = monochrome ? 0x202020 : 0x3C2A1A
    for _ in 0..<1400 {
        let x = rect.minX + nextRand() * rect.width
        let y = rect.minY + nextRand() * rect.height
        let r = 0.8 + nextRand() * 1.7
        let dark = nextRand() > 0.45
        ctx.setFillColor(dark ? rgb(darkHex, intensity) : rgb(0xFFFFFF, intensity * 1.1))
        ctx.fillEllipse(in: CGRect(x: x, y: y, width: r, height: r))
    }
    ctx.restoreGState()
}

func drawText(
    _ ctx: CGContext,
    _ text: String,
    fontName: String,
    size: CGFloat,
    color: CGColor,
    center: CGPoint,
    debossHighlight: CGColor? = nil,
    debossShadow: CGColor? = nil
) {
    let font = CTFontCreateWithName(fontName as CFString, size, nil)
    func drawPass(_ c: CGColor, dx: CGFloat, dy: CGFloat) {
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): c,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textPosition = CGPoint(x: center.x - b.midX + dx, y: center.y - b.midY + dy)
        CTLineDraw(line, ctx)
    }
    if let hl = debossHighlight { drawPass(hl, dx: 0, dy: -2.2) }
    if let sh = debossShadow { drawPass(sh, dx: 0, dy: 2.0) }
    drawPass(color, dx: 0, dy: 0)
}

func buildLeftTornPath(rect: CGRect, r: CGFloat, notch: CGFloat, toothR: CGFloat, teeth: Int) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: rect.minX + r, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    let step = rect.height / CGFloat(teeth)
    for i in 0..<teeth {
        let cy = rect.maxY - (CGFloat(i) + 0.5) * step
        p.addLine(to: CGPoint(x: rect.maxX, y: cy + toothR))
        p.addArc(center: CGPoint(x: rect.maxX, y: cy), radius: toothR, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
    }
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.minX + r, y: rect.minY))
    p.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r, startAngle: -.pi / 2, endAngle: .pi, clockwise: true)
    p.addLine(to: CGPoint(x: rect.minX, y: rect.midY - notch))
    p.addArc(center: CGPoint(x: rect.minX, y: rect.midY), radius: notch, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
    p.addArc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r), radius: r, startAngle: .pi, endAngle: .pi / 2, clockwise: true)
    p.closeSubpath()
    return p
}

func buildRightTornPath(rect: CGRect, r: CGFloat, notch: CGFloat, toothR: CGFloat, teeth: Int) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
    p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r), radius: r, startAngle: .pi / 2, endAngle: 0, clockwise: true)
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY + notch))
    p.addArc(center: CGPoint(x: rect.maxX, y: rect.midY), radius: notch, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: false)
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r))
    p.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r, startAngle: 0, endAngle: -.pi / 2, clockwise: true)
    p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
    let step = rect.height / CGFloat(teeth)
    for i in (0..<teeth).reversed() {
        let cy = rect.maxY - (CGFloat(i) + 0.5) * step
        p.addLine(to: CGPoint(x: rect.minX, y: cy - toothR))
        p.addArc(center: CGPoint(x: rect.minX, y: cy), radius: toothR, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
    }
    p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    p.closeSubpath()
    return p
}

func drawFilmReel(_ ctx: CGContext, center: CGPoint, outerR: CGFloat, mode: IconMode) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: -14 * .pi / 180)

    let shadowColor: CGColor = switch mode {
    case .light:  rgb(0x452611, 0.16)
    case .dark:   rgb(0x000000, 0.60)
    case .tinted: rgb(0x000000, 0.55)
    }
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: shadowColor)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    let path = CGMutablePath()
    path.addEllipse(in: CGRect(x: -outerR, y: -outerR, width: outerR * 2, height: outerR * 2))
    let holeOrbit = outerR * 0.53
    let holeR = outerR * 0.23
    for i in 0..<4 {
        let a = CGFloat(i) * (.pi / 2) + .pi / 4
        let hx = cos(a) * holeOrbit
        let hy = sin(a) * holeOrbit
        path.addEllipse(in: CGRect(x: hx - holeR, y: hy - holeR, width: holeR * 2, height: holeR * 2))
    }
    let hubHoleR = outerR * 0.13
    path.addEllipse(in: CGRect(x: -hubHoleR, y: -hubHoleR, width: hubHoleR * 2, height: hubHoleR * 2))

    ctx.addPath(path)
    ctx.clip(using: .evenOdd)

    let gradColors: [CGColor] = switch mode {
    case .light:  [rgb(0xDDD0BA), rgb(0xCBBAA0), rgb(0xB8A181)]
    case .dark:   [rgb(0x504135), rgb(0x322821), rgb(0x1D1814)]
    case .tinted: [rgb(0x787878), rgb(0x5A5A5A), rgb(0x424242)]
    }
    let reelGrad = CGGradient(colorsSpace: space, colors: gradColors as CFArray, locations: [0, 0.5, 1])!
    ctx.drawLinearGradient(reelGrad, start: CGPoint(x: -outerR, y: outerR), end: CGPoint(x: outerR, y: -outerR), options: [])

    // Subtle rim & hub ring
    ctx.resetClip()
    let rimColor: CGColor = switch mode {
    case .light:  rgb(0x8A5829, 0.28)
    case .dark:   rgb(0xF59E0B, 0.30)
    case .tinted: rgb(0xFFFFFF, 0.26)
    }
    ctx.setStrokeColor(rimColor)
    ctx.setLineWidth(4)
    ctx.strokeEllipse(in: CGRect(x: -outerR + 3, y: -outerR + 3, width: (outerR - 3) * 2, height: (outerR - 3) * 2))
    ctx.setLineWidth(3)
    ctx.strokeEllipse(in: CGRect(x: -outerR * 0.25, y: -outerR * 0.25, width: outerR * 0.5, height: outerR * 0.5))

    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func draw35mmSprockets(_ ctx: CGContext, rect: CGRect, count: Int, insetX: CGFloat, holeW: CGFloat, holeH: CGFloat, topY: CGFloat, bottomY: CGFloat, color: CGColor) {
    ctx.saveGState()
    ctx.setFillColor(color)
    let usable = rect.width - insetX * 2
    let step = count > 1 ? (usable - holeW) / CGFloat(count - 1) : 0
    for i in 0..<count {
        let x = rect.minX + insetX + CGFloat(i) * step
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: topY, width: holeW, height: holeH), cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.fillPath()
        ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: bottomY, width: holeW, height: holeH), cornerWidth: 5, cornerHeight: 5, transform: nil))
        ctx.fillPath()
    }
    ctx.restoreGState()
}

func renderIcon(mode: IconMode, filename: String) {
    let ctx = makeContext(opaque: true)

    // 1. Background
    let bgColors: [CGColor] = switch mode {
    case .light:  [rgb(0xFAF6EE), rgb(0xF1E9DB), rgb(0xE5D9C4)]
    case .dark:   [rgb(0x28211B), rgb(0x14110E), rgb(0x0A0908)]
    case .tinted: [rgb(0x1E1E1E), rgb(0x111111), rgb(0x080808)]
    }
    let bg = CGGradient(colorsSpace: space, colors: bgColors as CFArray, locations: [0, 0.58, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
    if mode == .light {
        drawPaperGrain(ctx, rect: CGRect(x: 0, y: 0, width: S, height: S), seed: 71, intensity: 0.022)
    }

    // 2. Silky Gaussian-blurred projector glow behind the torn seam
    drawBlurredLayer(into: ctx, radius: 54) { b in
        switch mode {
        case .light:
            b.setFillColor(rgb(0xF59E0B, 0.24))
            b.fillEllipse(in: CGRect(x: 470, y: 290, width: 310, height: 360))
        case .dark:
            b.setFillColor(rgb(0xF59E0B, 0.44))
            b.fillEllipse(in: CGRect(x: 450, y: 260, width: 360, height: 420))
            b.setFillColor(rgb(0xFEF3C7, 0.22))
            b.fillEllipse(in: CGRect(x: 540, y: 360, width: 170, height: 220))
        case .tinted:
            b.setFillColor(rgb(0xFFFFFF, 0.16))
            b.fillEllipse(in: CGRect(x: 470, y: 280, width: 320, height: 380))
        }
    }

    // 3. Vintage Dual Projector Film Reels peeking behind top of ticket
    drawFilmReel(ctx, center: CGPoint(x: 356, y: 694), outerR: 162, mode: mode)
    drawFilmReel(ctx, center: CGPoint(x: 626, y: 668), outerR: 122, mode: mode)

    let yShift: CGFloat = -48
    let H: CGFloat = 456, LW: CGFloat = 492, RW: CGFloat = 250
    let r: CGFloat = 42, notch: CGFloat = 44, toothR: CGFloat = 10, teeth = 11

    // 4. Right torn-off stub
    ctx.saveGState()
    ctx.translateBy(x: 616, y: 286 + yShift)
    ctx.rotate(by: -9.0 * .pi / 180)
    ctx.translateBy(x: 20, y: -4)
    ctx.setShadow(
        offset: CGSize(width: 6, height: mode == .light ? -20 : -26),
        blur: mode == .light ? 36 : 52,
        color: mode == .light ? rgb(0x2D1E12, 0.26) : rgb(0x000000, 0.68)
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    let rRect = CGRect(x: 0, y: 0, width: RW, height: H)
    let rPath = buildRightTornPath(rect: rRect, r: r, notch: notch, toothR: toothR, teeth: teeth)
    ctx.addPath(rPath); ctx.clip()

    let rightGradColors: [CGColor] = switch mode {
    case .light:  [rgb(0x2E2823), rgb(0x1C1917), rgb(0x110F0E)]
    case .dark:   [rgb(0xF59E0B), rgb(0xD97706), rgb(0x9E3D07)]
    case .tinted: [rgb(0xAEAEAE), rgb(0x929292), rgb(0x767676)]
    }
    let rGrad = CGGradient(colorsSpace: space, colors: rightGradColors as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(rGrad, start: CGPoint(x: 0, y: H), end: CGPoint(x: RW, y: 0), options: [])
    drawPaperGrain(ctx, rect: rRect, seed: 404, intensity: mode == .tinted ? 0.015 : 0.022, monochrome: mode == .tinted)

    let rightRim: CGColor = switch mode {
    case .light:  rgb(0xFFFFFF, 0.14)
    case .dark:   rgb(0xFEF3C7, 0.28)
    case .tinted: rgb(0xFFFFFF, 0.26)
    }
    ctx.addPath(rPath); ctx.setStrokeColor(rightRim); ctx.setLineWidth(3.5); ctx.strokePath()

    let rightGlyphColor: CGColor = switch mode {
    case .light:  rgb(0xF59E0B)
    case .dark:   rgb(0xFFFDF8, 0.96)
    case .tinted: rgb(0xFFFFFF, 0.98)
    }
    let rightGlyphShadow: CGColor = switch mode {
    case .light:  rgb(0x000000, 0.45)
    case .dark:   rgb(0x7C2D12, 0.35)
    case .tinted: rgb(0x000000, 0.30)
    }
    drawText(ctx, "见", fontName: "STSongti-SC-Black", size: 158, color: rightGlyphColor, center: CGPoint(x: RW * 0.44, y: H * 0.5), debossShadow: rightGlyphShadow)
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // 5. Left main ticket body
    ctx.saveGState()
    ctx.translateBy(x: 112, y: 284 + yShift)
    ctx.rotate(by: 1.5 * .pi / 180)
    ctx.setShadow(
        offset: CGSize(width: -4, height: mode == .light ? -22 : -28),
        blur: mode == .light ? 40 : 56,
        color: mode == .light ? rgb(0x6B2E08, 0.28) : rgb(0x000000, 0.70)
    )
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    let lRect = CGRect(x: 0, y: 0, width: LW, height: H)
    let lPath = buildLeftTornPath(rect: lRect, r: r, notch: notch, toothR: toothR, teeth: teeth)
    ctx.addPath(lPath); ctx.clip()

    let leftGradColors: [CGColor] = switch mode {
    case .light:  [rgb(0xEA8412), rgb(0xC95B0A), rgb(0x9E3D07)]
    case .dark:   [rgb(0xFFFDF8), rgb(0xF6F0E4), rgb(0xE9DFCC)]
    case .tinted: [rgb(0xF8F8F8), rgb(0xEAEAEA), rgb(0xDADADA)]
    }
    let lGrad = CGGradient(colorsSpace: space, colors: leftGradColors as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(lGrad, start: CGPoint(x: 0, y: H), end: CGPoint(x: LW, y: 0), options: [])
    drawPaperGrain(ctx, rect: lRect, seed: 202, intensity: mode == .tinted ? 0.015 : 0.026, monochrome: mode == .tinted)

    // 5-hole 35mm sprocket rows & subtle frame rails
    let spColor: CGColor = switch mode {
    case .light:  rgb(0xFFFDF8, 0.36)
    case .dark:   rgb(0xB45309, 0.30)
    case .tinted: rgb(0x1C1C1C, 0.28)
    }
    draw35mmSprockets(ctx, rect: lRect, count: 5, insetX: 72, holeW: 32, holeH: 18, topY: H - 46, bottomY: 28, color: spColor)

    let railColor: CGColor = switch mode {
    case .light:  rgb(0xFFFDF8, 0.22)
    case .dark:   rgb(0xB45309, 0.16)
    case .tinted: rgb(0x1C1C1C, 0.16)
    }
    ctx.setStrokeColor(railColor)
    ctx.setLineWidth(2.5)
    ctx.move(to: CGPoint(x: 56, y: H - 64)); ctx.addLine(to: CGPoint(x: LW - 34, y: H - 64))
    ctx.move(to: CGPoint(x: 56, y: 64)); ctx.addLine(to: CGPoint(x: LW - 34, y: 64))
    ctx.strokePath()

    // Crisp Songti "影"
    let leftGlyphColor: CGColor = switch mode {
    case .light:  rgb(0xFFFDF8)
    case .dark:   rgb(0x1C1917)
    case .tinted: rgb(0x141414)
    }
    drawText(
        ctx, "影", fontName: "STSongti-SC-Black", size: 268,
        color: leftGlyphColor,
        center: CGPoint(x: LW * 0.525, y: H * 0.5),
        debossHighlight: mode == .light ? nil : rgb(0xFFFFFF, 0.65),
        debossShadow: mode == .light ? rgb(0x7C2D12, 0.35) : nil
    )

    let leftRim: CGColor = switch mode {
    case .light:  rgb(0xFEF3C7, 0.28)
    case .dark:   rgb(0xFFFFFF, 0.45)
    case .tinted: rgb(0xFFFFFF, 0.55)
    }
    ctx.addPath(lPath); ctx.setStrokeColor(leftRim); ctx.setLineWidth(3); ctx.strokePath()

    ctx.endTransparencyLayer()
    ctx.restoreGState()

    let image = ctx.makeImage()!
    let destURL = outDir.appendingPathComponent(filename)
    let dest = CGImageDestinationCreateWithURL(destURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { fatalError("写入失败: \(destURL.path)") }
    print("wrote \(destURL.path)")
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
renderIcon(mode: .light,  filename: "AppIcon.png")
renderIcon(mode: .dark,   filename: "AppIcon-Dark.png")
renderIcon(mode: .tinted, filename: "AppIcon-Tinted.png")
