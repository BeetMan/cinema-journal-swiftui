import SwiftUI
import UIKit
import MovieTrackerCore

/// 内置的 Logo 图：Assets 里有 format-imax、chain-wanda 这样的图就用图，没有就画字。
///
/// 现有的图都来自 Wikimedia Commons，标为 PD-textlogo（文字 Logo，不受版权保护，但仍是各家的商标）。
/// 下载后去掉了编辑器元数据、改成不带单位的尺寸，IMAX 去掉了 ®：
/// - format-imax：File:IMAX.svg
/// - format-dolby-cinema：File:Dolby_Cinema_2021_logo.svg
/// - format-dolby-vision：File:Dolby_Vision_2021_logo.svg
/// - format-dolby-atmos：File:Dolby_Atmos_(logo).svg
/// - format-4dx：File:4DX_2019_logo.svg
/// - format-screenx：File:SCREENX_Logo_(2024).svg
/// - format-cinity / cled / cgs / mx4d / dtsx / onyx / luxe / cinity-led / dolby-vision-atmos：
///   官网公开徽标 / Wikimedia Commons / Dolby Newsroom（单色模板图）
/// - chain-cgv：File:CGV_logo.svg
/// - chain-huanying：File:HOYTS_LOGO_RED-01.png（缩到 900 像素宽）
/// - chain-emperor / goldenharvest / amc / cinemark：Wikimedia Commons / Wikipedia 官方徽标 SVG
/// - chain-broadway / lumiere / mcl / poly：各院线官网公开徽标
/// - chain-bona / hengdian / sfc / jinyi / omnijoi / chinafilm / pacific / cinemacity / wanda-rtime：
///   各院线官方 App / 官网 / Wikipedia 品牌徽标 PNG（含红黄蓝霓虹 C 与 2026-04-20 更名后的 Rtime 儒意电影）
/// - chain-wanda：2024 万达影城官网经典徽标（用于 2026-04-20 更名前的观影记录）
/// - chain-ximanke / mixc / ume / dadi / xingyi / palace / yaolai / wome / stellar / baoneng / xintiandi：
///   各院线品牌徽标 PNG
@MainActor
enum BrandArt {
    private static var cache: [String: UIImage?] = [:]

    static func image(_ name: String) -> UIImage? {
        if let hit = cache[name] { return hit }
        let image = UIImage(named: name)
        cache[name] = image
        return image
    }
}

extension MovieRecord {
    /// 影片制式（拷贝的版本）
    var formatTag: FilmFormat { filmFormat(format) }
    /// 特效厅；普通厅为 nil
    var hallTag: SpecialHall? { specialHall(special) }
}

/// 品牌色：深色下原样，浅色下压暗，米白底上才看得清
func brandTint(_ hex: UInt32) -> Color {
    Color(uiColor: UIColor { traits in
        let color = UIColor(hex: hex)
        return traits.userInterfaceStyle == .dark ? color : color.darkened(by: 0.38)
    })
}

extension FilmFormat {
}

extension SpecialHall {
    /// 标签上 Logo 后面的字：「GT」；杜比影院这样只有品牌的留空，不再追加「厅」字
    var caption: String {
        variant ?? ""
    }

    var spokenText: String {
        [brand?.spokenName, variant, "厅"].compactMap { $0 }.joined(separator: " ")
    }
}

// MARK: - 制式

extension FormatBrand {
    /// Logo 图的视觉高度系数：按各资源实际的墨迹高度比例校准，
    /// 让单行字标与旁边的 2D / GT 等高，双行杜比标紧凑居中不显得突兀
    fileprivate var artScale: CGFloat {
        switch self {
        case .dolbyCinema, .dolbyVision: 1.48
        case .dolbyVisionAtmos: 1.56
        case .dolbyAtmos: 0.95
        case .imax: 0.90
        case .screenX: 0.86
        case .fourDX: 1.05
        case .dtsX: 1.20
        case .cinity: 0.92
        case .cled: 1.20
        case .cgs: 1.06
        case .mx4d: 1.12
        case .onyx: 1.10
        case .luxe: 1.18
        }
    }
}

/// 制式品牌的 Logo：单色，跟着前景色走；没图时按各家字标的样子写字
struct FormatLogo: View {
    let brand: FormatBrand
    /// 大致的字高
    var height: CGFloat = 11
    /// 可选覆盖资源名（例如 CINITY + LED 组合显示为 format-cinity-led）
    var assetOverride: String? = nil

    var body: some View {
        let name = assetOverride ?? brand.logoName
        if let image = BrandArt.image(name) {
            let scale = assetOverride == "format-cinity-led" ? 1.24 : brand.artScale
            Image(uiImage: image)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: height * 1.15 * scale)
        } else {
            wordmark
                .lineLimit(1)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var wordmark: some View {
        let size = height * 1.3
        switch brand {
        case .imax:
            Text(verbatim: "IMAX")
                .font(.system(size: size, weight: .black))
                .fontWidth(.expanded)
                .tracking(-size * 0.02)
        case .dolbyCinema, .dolbyVisionAtmos, .dolbyVision, .dolbyAtmos:
            // 像杜比现在的 Logo 那样上下叠：Dolby 大字，下面一行小字，窄卡片上也放得下
            VStack(alignment: .leading, spacing: -size * 0.12) {
                Text(verbatim: "Dolby").font(.system(size: size * 0.86, weight: .heavy))
                Text(verbatim: dolbySuffix)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .tracking(size * 0.09)
            }
        case .cinity:
            Text(verbatim: "CINITY")
                .font(.system(size: size * 0.92, weight: .semibold))
                .fontWidth(.expanded)
                .tracking(size * 0.08)
        case .cled:
            Text(verbatim: "CLED")
                .font(.system(size: size * 0.92, weight: .semibold))
                .fontWidth(.expanded)
                .tracking(size * 0.08)
        case .onyx:
            Text(verbatim: "ONYX")
                .font(.system(size: size * 0.92, weight: .light))
                .fontWidth(.expanded)
                .tracking(size * 0.22)
        case .cgs:
            HStack(alignment: .firstTextBaseline, spacing: size * 0.25) {
                Text(verbatim: "CGS").font(.system(size: size, weight: .black)).italic()
                Text(verbatim: "中国巨幕").font(.system(size: size * 0.8, weight: .semibold))
            }
        case .dtsX:
            Text(verbatim: "DTS:X").font(.system(size: size, weight: .heavy)).italic()
        case .fourDX:
            Text(verbatim: "4DX").font(.system(size: size, weight: .black)).italic()
        case .screenX:
            Text(verbatim: "ScreenX").font(.system(size: size, weight: .bold))
        case .mx4d:
            Text(verbatim: "MX4D").font(.system(size: size, weight: .black))
        case .luxe:
            Text(verbatim: "LUXE")
                .font(.system(size: size * 0.95, weight: .medium, design: .serif))
                .tracking(size * 0.2)
        }
    }

    private var dolbySuffix: String {
        switch brand {
        case .dolbyVisionAtmos: "VISION + ATMOS"
        case .dolbyVision: "VISION"
        case .dolbyAtmos: "ATMOS"
        default: "CINEMA"
        }
    }
}

/// 制式和特效厅的标签行：拷贝的版本（IMAX 2D）、声音格式（杜比全景声）、特效厅（IMAX GT厅）各是各的，
/// 在特效厅看普通拷贝时一眼看得出来（2D + IMAX GT厅）
struct FormatTags: View {
    enum Look {
        /// 海报、深色底上：白字白描边
        case outline
        /// 票根、卡片上：各自的品牌色，浅品牌色的底
        case tinted
    }

    enum Part { case film, sound, hall }

    let record: MovieRecord
    var look: Look = .outline
    var fontSize: CGFloat = 12
    var parts: [Part] = [.film, .sound, .hall]
    /// 只放一个（最窄的卡片）：按 parts 的顺序放第一个，一般是制式
    var single = false
    /// 再省：有 Logo 的只留 Logo 加「厅」/2D，不写型号（GT、XT）和认不出的字
    var brief = false
    /// 放不下时标签可以截断，不撑宽
    var compressible = false

    private enum Item: Hashable {
        case film(FormatBrand?, String, UInt32)
        case sound(FormatBrand)
        case hall(FormatBrand?, String, UInt32)
    }

    private func isDolbyCinemaSeries(_ brand: FormatBrand?) -> Bool {
        guard let brand else { return false }
        return brand == .dolbyCinema || brand == .dolbyVisionAtmos || brand == .dolbyVision
    }

    private var activeDolbyHall: SpecialHall? {
        guard parts.contains(.film), parts.contains(.hall),
              isDolbyCinemaSeries(record.formatTag.brand),
              let hall = record.hallTag, isDolbyCinemaSeries(hall.brand) else {
            return nil
        }
        return hall
    }

    private var items: [Item] {
        let film = record.formatTag
        var items: [Item] = []

        // 杜比影院系列且制式至少为杜比视界时，在摘要卡片上用影厅 Logo 加 2D/3D 替代制式标签，避免重复；
        // 普通 2D/3D 拷贝则走默认逻辑，不把普通拷贝显示成杜比影院制式
        if let hall = activeDolbyHall, let hallBrand = hall.brand {
            let caption = [film.dimension, brief ? nil : hall.variant]
                .compactMap { $0 }
                .joined(separator: " · ")
            items.append(.hall(hallBrand, caption, hall.colorHex))
            if parts.contains(.sound) {
                let extraSounds = hallBrand == .dolbyVision
                    ? film.sound
                    : film.sound.filter { $0 != .dolbyAtmos }
                items += extraSounds.map(Item.sound)
            }
            return single ? Array(items.prefix(1)) : items
        }

        for part in parts {
            switch part {
            case .film where film.brand != nil || !film.caption.isEmpty:
                let caption = brief && film.brand != nil ? film.dimension ?? "" : film.caption
                items.append(.film(film.brand, caption, film.colorHex))
            case .sound:
                // 影厅本身已经是同一个声音品牌（如杜比全景声厅 / DTS:X 厅）且两栏同时显示时，避免画两个相同 Logo
                let skipHallSound = parts.contains(.hall) ? record.hallTag?.brand : nil
                items += film.sound.filter { $0 != skipHallSound }.map(Item.sound)
            case .hall:
                if let hall = record.hallTag {
                    let caption = brief && hall.brand != nil ? "" : hall.caption
                    items.append(.hall(hall.brand, caption, hall.colorHex))
                }
            default:
                break
            }
        }
        return single ? Array(items.prefix(1)) : items
    }

    /// 读屏念的只含 parts 里的部分（票根上影厅、制式两栏各念各的）；省掉没画的也照念
    private var spokenText: String {
        let film = record.formatTag
        if let hall = activeDolbyHall {
            var spoken = ["特效厅 " + hall.spokenText]
            let dimAndExtra = [film.dimension, film.extra].compactMap { $0 }.joined(separator: " ")
            if !dimAndExtra.isEmpty { spoken.append("制式 " + dimAndExtra) }
            if parts.contains(.sound) {
                let extraSounds = hall.brand == .dolbyVision
                    ? film.sound
                    : film.sound.filter { $0 != .dolbyAtmos }
                if !extraSounds.isEmpty {
                    spoken.append(extraSounds.map(\.spokenName).joined(separator: " "))
                }
            }
            return spoken.joined(separator: "，")
        }
        var words: [String] = []
        if parts.contains(.film) { words += [film.brand?.spokenName, film.dimension, film.extra].compactMap { $0 } }
        if parts.contains(.sound) {
            let skipHallSound = parts.contains(.hall) ? record.hallTag?.brand : nil
            words += film.sound.filter { $0 != skipHallSound }.map(\.spokenName)
        }
        var spoken: [String] = []
        if !words.isEmpty { spoken.append("制式 " + words.joined(separator: " ")) }
        if parts.contains(.hall), let hall = record.hallTag { spoken.append("特效厅 " + hall.spokenText) }
        return spoken.joined(separator: "，")
    }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { item in
                chip(item)
                    .fixedSize(horizontal: !compressible, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenText)
    }

    @ViewBuilder
    private func chip(_ item: Item) -> some View {
        switch item {
        case .film(let brand, let caption, let color), .hall(let brand, let caption, let color):
            capsule(color: color) { BrandLabel(brand: brand, text: caption, fontSize: fontSize) }
        case .sound(let brand):
            capsule(color: brand.colorHex) { FormatLogo(brand: brand, height: fontSize * 0.8) }
        }
    }

    private func capsule(color: UInt32, @ViewBuilder content: () -> some View) -> some View {
        content()
            .lineLimit(1)
            .padding(.horizontal, fontSize * 0.68)
            .frame(minHeight: fontSize * 1.95)
            .modifier(TagLook(look: look, color: brandTint(color)))
    }
}

/// Logo 加后面的小字（2D、GT）；没品牌时只有字
struct BrandLabel: View {
    let brand: FormatBrand?
    let text: String
    var fontSize: CGFloat = 12

    /// 若为 CINITY + LED，自动切换为官方 CINITY LED 组合标并去掉重复的 "LED"
    private var resolved: (assetOverride: String?, text: String) {
        guard brand == .cinity, !text.isEmpty,
              text.range(of: "LED", options: .caseInsensitive) != nil,
              BrandArt.image("format-cinity-led") != nil else {
            return (nil, text)
        }
        let stripped = text
            .replacingOccurrences(of: "LED", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: #"^\s*[·•/]+\s*|\s*[·•/]+\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return ("format-cinity-led", stripped)
    }

    var body: some View {
        let r = resolved
        HStack(alignment: .center, spacing: fontSize * 0.42) {
            if let brand { FormatLogo(brand: brand, height: fontSize * 0.8, assetOverride: r.assetOverride) }
            if !r.text.isEmpty {
                Text(verbatim: r.text)
                    .font(.system(size: brand == nil ? fontSize : fontSize * 0.94, weight: .semibold))
                    .textCase(.uppercase)
                    .opacity(brand == nil ? 1 : 0.88)
            }
        }
    }
}

private struct TagLook: ViewModifier {
    let look: FormatTags.Look
    let color: Color

    func body(content: Content) -> some View {
        switch look {
        case .outline:
            content
                .foregroundStyle(.white.opacity(0.92))
                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
        case .tinted:
            content
                .foregroundStyle(color)
                .background(color.opacity(0.14), in: Capsule())
        }
    }
}

// MARK: - 院线

/// 院线的 Logo 图；名单外的院线或还没放图的为 nil。万达按观影日期区分旧「万达影城」与更名后的「Rtime 儒意电影」
@MainActor
func chainLogo(_ chain: String, on date: String? = nil) -> UIImage? {
    chainLogoName(chain, on: date).flatMap(BrandArt.image)
}

/// 满铺方形 App 图标 / 黑底全幅徽标：直接裁切到圆角方块内，不再套白边
func isFullBleedChainLogo(_ assetName: String) -> Bool {
    switch assetName {
    case "chain-wanda-rtime", "chain-cinemacity", "chain-chinafilm", "chain-pacific",
         "chain-xingyi", "chain-baoneng":
        true
    default:
        false
    }
}
