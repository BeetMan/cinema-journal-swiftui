import Foundation

/// 特效厅、制式和声音格式的品牌：界面上用它们的 Logo
public enum FormatBrand: String, CaseIterable, Sendable {
    case imax, dolbyCinema, dolbyVisionAtmos, dolbyVision, dolbyAtmos, cinity, cled, onyx, cgs, dtsX, fourDX, screenX, mx4d, luxe

    /// Logo 图片在 Assets 里的名字
    public var logoName: String {
        switch self {
        case .imax: "format-imax"
        case .dolbyCinema: "format-dolby-cinema"
        case .dolbyVisionAtmos: "format-dolby-vision-atmos"
        case .dolbyVision: "format-dolby-vision"
        case .dolbyAtmos: "format-dolby-atmos"
        case .cinity: "format-cinity"
        case .cled: "format-cled"
        case .onyx: "format-onyx"
        case .cgs: "format-cgs"
        case .dtsX: "format-dtsx"
        case .fourDX: "format-4dx"
        case .screenX: "format-screenx"
        case .mx4d: "format-mx4d"
        case .luxe: "format-luxe"
        }
    }

    /// 没有 Logo 图时写的字
    public var wordmark: String {
        switch self {
        case .imax: "IMAX"
        case .dolbyCinema: "Dolby Cinema"
        case .dolbyVisionAtmos: "Dolby Vision + Atmos"
        case .dolbyVision: "Dolby Vision"
        case .dolbyAtmos: "Dolby Atmos"
        case .cinity: "CINITY"
        case .cled: "CLED"
        case .onyx: "ONYX"
        case .cgs: "中国巨幕"
        case .dtsX: "DTS:X"
        case .fourDX: "4DX"
        case .screenX: "ScreenX"
        case .mx4d: "MX4D"
        case .luxe: "LUXE"
        }
    }

    /// 读屏念的名字
    public var spokenName: String {
        switch self {
        case .dolbyCinema: "杜比影院"
        case .dolbyVisionAtmos: "杜比视界加全景声"
        case .dolbyVision: "杜比视界"
        case .dolbyAtmos: "杜比全景声"
        default: wordmark
        }
    }

    /// 认这个品牌的字眼，不分大小写；长的写在前面，先删长的
    var words: [String] {
        switch self {
        case .imax: ["imax"]
        case .dolbyCinema: ["杜比影院", "dolby cinema"]
        case .dolbyVisionAtmos: [
            "杜比视界·杜比全景声", "杜比视界+杜比全景声", "杜比视界 + 杜比全景声",
            "杜比视界·全景声", "杜比视界+全景声", "杜比视界 + 全景声", "杜比视界 · 全景声",
            "杜比视界/全景声", "杜比视界 / 全景声", "杜比视界全景声",
            "dolby vision + dolby atmos", "dolby vision + atmos", "dolby vision+atmos",
            "dolby vision and atmos", "dolby vision·atmos", "vision + atmos",
        ]
        case .dolbyVision: ["杜比视界", "dolby vision"]
        case .dolbyAtmos: ["杜比全景声", "dolby atmos", "全景声", "atmos"]
        case .cinity: ["cinity"]
        case .cled: ["cled"]
        case .onyx: ["onyx"]
        case .cgs: ["中国巨幕", "cgs"]
        case .dtsX: ["dts:x", "dts-x", "dtsx"]
        case .fourDX: ["4dx"]
        case .screenX: ["screenx"]
        case .mx4d: ["mx4d"]
        case .luxe: ["luxe 巨幕", "luxe巨幕", "luxe"]
        }
    }
}

/// 杜比官方正式启用 2019 扁平横向 VI 系统的日期节点（2019-09-25 首次亮相，2019-11-15 官方正式启用）
public let dolbyRebrandDate = "2019.11.15"

/// 制式品牌在 Assets 里的 Logo 名；杜比 Cinema / Vision / Atmos 按观影日期区分 2019 改版前后
public func formatLogoName(_ brand: FormatBrand, on date: String? = nil) -> String {
    if let raw = date?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
        let normalized = normalizeDate(raw.replacingOccurrences(of: "-", with: "."))
        if normalized < dolbyRebrandDate {
            switch brand {
            case .dolbyCinema: return "format-dolby-cinema-legacy"
            case .dolbyVision: return "format-dolby-vision-legacy"
            case .dolbyAtmos: return "format-dolby-atmos-legacy"
            default: break
            }
        }
    }
    return brand.logoName
}

/// 拷贝和特效厅的品牌，写了几个时取前面的：杜比影院本来就含杜比视界
private let screenBrands: [FormatBrand] = [
    .dolbyVisionAtmos, .dolbyCinema, .cinity, .cled, .imax, .cgs, .onyx, .mx4d, .fourDX, .screenX, .luxe, .dolbyVision,
]
private let soundBrands: [FormatBrand] = [.dolbyAtmos, .dtsX]
private let hallBrands = screenBrands + soundBrands
// 先删长词，避免把组合品牌拆开。词表和分隔符由所有记录共用。
private let formatWords = (FormatBrand.allCases.flatMap(\.words) + ["2d", "3d", "影厅", "厅"])
    .sorted { $0.count > $1.count }
private let formatSeparators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "/／·•,，、+＋|｜()（）"))

extension FormatBrand {
    /// 标签用的品牌色（0xRRGGBB），和统计里制式类别的颜色一致
    public var colorHex: UInt32 {
        let category: String = switch self {
        case .imax: "IMAX 氙灯"
        case .dolbyCinema, .dolbyVisionAtmos, .dolbyVision, .dolbyAtmos: "杜比视界"
        case .cinity, .cled: "CINITY"
        case .cgs: "中国巨幕"
        case .luxe: "LUXE 巨幕"
        case .onyx: "Onyx LED"
        case .fourDX: "4DX"
        case .mx4d: "MX4D"
        case .screenX: "ScreenX"
        case .dtsX: ""
        }
        return formatBrandColor(category)
    }

    fileprivate func isMentioned(in text: String) -> Bool {
        words.contains { text.range(of: $0, options: .caseInsensitive) != nil }
    }
}

/// 影片制式：拷贝是什么版本。IMAX 2D、杜比影院 3D、CINITY 2D、2D/杜比全景声……
/// 和特效厅分开看：在 IMAX 厅放普通 2D 拷贝时，制式只是 2D
public struct FilmFormat: Equatable, Sendable {
    /// 拷贝的品牌；普通拷贝为 nil
    public var brand: FormatBrand?
    /// 2D / 3D
    public var dimension: String?
    /// 声音格式（杜比影院版本自带全景声，不另列）
    public var sound: [FormatBrand]
    /// 认不出的字，原样留着
    public var extra: String?

    public init(brand: FormatBrand? = nil, dimension: String? = nil, sound: [FormatBrand] = [], extra: String? = nil) {
        self.brand = brand
        self.dimension = dimension
        self.sound = sound
        self.extra = extra
    }

    public var isEmpty: Bool { brand == nil && dimension == nil && sound.isEmpty && extra == nil }

    /// 跟在 Logo 后面的小字：2D · 其他
    public var caption: String { [dimension, extra].compactMap { $0 }.joined(separator: " · ") }

    /// 标签颜色：品牌色；区分 IMAX 胶片 / 球幕 / 激光与传统胶片、科教格式
    public var colorHex: UInt32 {
        if let brand {
            if brand == .imax, let extra {
                if extra.containsAny(["胶片", "film", "70mm", "15/70"]) { return formatBrandColor("IMAX 胶片") }
                if extra.containsAny(["球幕", "dome", "omnimax"]) { return formatBrandColor("IMAX 球幕") }
                if extra.containsAny(["激光", "laser", "cola", "xt", "gt"]) { return formatBrandColor("IMAX 激光") }
            }
            return brand.colorHex
        }
        if let extra {
            if extra.containsAny(["球幕", "天象", "dome", "planetarium"]) { return formatBrandColor("球幕") }
            if extra.containsAny(["飞行", "环幕", "弧幕", "穹幕"]) { return formatBrandColor("环幕 / 飞行") }
            if extra.containsAny(["动感", "4d"]) { return formatBrandColor("4D 动感") }
            if extra.containsAny(["胶片", "film", "70mm", "35mm", "16mm"]) { return formatBrandColor("胶片") }
        }
        return formatBrandColor(dimension == "3D" ? "普通 3D" : "普通 2D")
    }
}

/// 特效厅：在什么厅放的。IMAX GT、杜比影院、CINITY LED、ONYX LED……
public struct SpecialHall: Equatable, Sendable {
    public var brand: FormatBrand?
    /// 品牌以外的字：GT、XT、COLA、Xenon、LED……；认不出品牌时是整个名字
    public var variant: String?

    public init(brand: FormatBrand? = nil, variant: String? = nil) {
        self.brand = brand
        self.variant = variant
    }

    /// 标签颜色：IMAX 胶片 / 球幕 / 激光 / 氙灯与科教、胶片格式分开，和统计一致
    public var colorHex: UInt32 {
        guard let brand else {
            if let variant {
                if variant.containsAny(["球幕", "天象", "dome", "planetarium"]) { return formatBrandColor("球幕") }
                if variant.containsAny(["飞行", "环幕", "弧幕", "穹幕"]) { return formatBrandColor("环幕 / 飞行") }
                if variant.containsAny(["动感", "4d"]) { return formatBrandColor("4D 动感") }
                if variant.containsAny(["胶片", "film", "70mm", "35mm", "16mm"]) { return formatBrandColor("胶片") }
            }
            return formatBrandColor("")
        }
        if brand == .imax, let variant {
            if variant.containsAny(["胶片", "film", "70mm", "15/70"]) { return formatBrandColor("IMAX 胶片") }
            if variant.containsAny(["球幕", "dome", "omnimax"]) { return formatBrandColor("IMAX 球幕") }
            if variant.containsAny(["激光", "laser", "cola", "xt", "gt"]) { return formatBrandColor("IMAX 激光") }
        }
        return brand.colorHex
    }
}

private extension String {
    func containsAny(_ needles: [String]) -> Bool {
        needles.contains { range(of: $0, options: .caseInsensitive) != nil }
    }
}

/// 认制式栏：拷贝的品牌、2D/3D、声音格式
public func filmFormat(_ format: String) -> FilmFormat {
    let f = format.precomposedStringWithCompatibilityMapping
    var film = FilmFormat()
    film.brand = screenBrands.first { $0.isMentioned(in: f) }
    film.sound = soundBrands.filter { $0.isMentioned(in: f) }
    if film.brand == .dolbyCinema || film.brand == .dolbyVisionAtmos { film.sound.removeAll { $0 == .dolbyAtmos } }
    if f.range(of: "3D", options: .caseInsensitive) != nil {
        film.dimension = "3D"
    } else if f.range(of: "2D", options: .caseInsensitive) != nil {
        film.dimension = "2D"
    }
    film.extra = leftover(f)
    return film
}

/// 认特效厅栏；没填（普通厅）为 nil
public func specialHall(_ special: String?) -> SpecialHall? {
    let s = (special ?? "").precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespaces)
    guard !s.isEmpty else { return nil }
    var brand = hallBrands.first { $0.isMentioned(in: s) }
    // 「杜比视界·全景声厅」（非杜比影院）：即使中间隔了其他分隔符或空格，也统一归为 dolbyVisionAtmos
    if (brand == nil || brand == .dolbyVision || brand == .dolbyAtmos),
       !FormatBrand.dolbyCinema.isMentioned(in: s),
       FormatBrand.dolbyVision.isMentioned(in: s),
       FormatBrand.dolbyAtmos.isMentioned(in: s) {
        brand = .dolbyVisionAtmos
    }
    return SpecialHall(brand: brand, variant: leftover(s))
}

/// 删掉认得的字眼后剩下的部分；什么都不剩为 nil
private func leftover(_ text: String) -> String? {
    var rest = text
    for word in formatWords {
        rest = rest.replacingOccurrences(of: word, with: " ", options: .caseInsensitive)
    }
    let tokens = rest.components(separatedBy: formatSeparators).filter { !$0.isEmpty }
    return tokens.isEmpty ? nil : tokens.joined(separator: " ")
}
