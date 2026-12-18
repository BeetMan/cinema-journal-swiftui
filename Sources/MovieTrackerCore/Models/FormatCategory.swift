import Foundation

/// 制式归类，规则与网页版 `formatCategory`（src/types/movie.ts）一致
public func formatCategory(format: String, special: String?) -> String {
    let f = format
    let s = special ?? ""
    func either(_ needle: String) -> Bool { s.contains(needle) || f.contains(needle) }
    func eitherIgnoringCase(_ needle: String) -> Bool {
        s.range(of: needle, options: .caseInsensitive) != nil
            || f.range(of: needle, options: .caseInsensitive) != nil
    }
    // 「杜比影院」为旧标注，统一归入「杜比视界」
    if either("杜比影院") || either("杜比视界") { return "杜比视界" }
    if either("CINITY") { return "CINITY" }
    if either("IMAX") {
        // 胶片（15/70mm）和球幕（OMNIMAX/Dome）先于激光/GT 判断，避免「IMAX GT 胶片」误归入激光 IMAX
        if eitherIgnoringCase("胶片") || eitherIgnoringCase("70mm") || eitherIgnoringCase("15/70") || eitherIgnoringCase("film") {
            return "IMAX（胶片）"
        }
        if eitherIgnoringCase("球幕") || eitherIgnoringCase("dome") || eitherIgnoringCase("omnimax") {
            return "IMAX（球幕）"
        }
        if s.contains("激光") || s.contains("COLA") || s.contains("CoLa") || s.contains("XT") || s.contains("GT")
            || eitherIgnoringCase("laser") || f.contains("激光") {
            return "激光 IMAX"
        }
        return "IMAX（氙灯）"
    }
    if eitherIgnoringCase("中国巨幕") || eitherIgnoringCase("CGS") { return "中国巨幕" }
    if eitherIgnoringCase("MX4D") { return "MX4D" }
    if eitherIgnoringCase("4DX") { return "4DX" }
    if eitherIgnoringCase("ScreenX") { return "ScreenX" }
    if eitherIgnoringCase("LUXE") { return "LUXE 巨幕" }
    if eitherIgnoringCase("Onyx") { return "Onyx LED" }
    // 科教馆 / 天文馆 / 特种影院与传统胶片格式
    if eitherIgnoringCase("球幕") || eitherIgnoringCase("天象") || eitherIgnoringCase("dome") || eitherIgnoringCase("planetarium") {
        return "球幕"
    }
    if eitherIgnoringCase("飞行影院") || eitherIgnoringCase("flying")
        || eitherIgnoringCase("环幕") || eitherIgnoringCase("弧幕") || eitherIgnoringCase("穹幕") {
        return "环幕 / 飞行"
    }
    if eitherIgnoringCase("动感") || eitherIgnoringCase("4D") { return "4D 动感" }
    if eitherIgnoringCase("70mm") || eitherIgnoringCase("35mm") || eitherIgnoringCase("16mm")
        || eitherIgnoringCase("胶片") || eitherIgnoringCase("film") {
        return "胶片"
    }
    if f.contains("3D") { return "普通 3D" }
    if f.contains("2D") { return "普通 2D" }
    return "其他"
}

/// 各制式的品牌色（0xRRGGBB），与网页版 BRAND_COLORS 一致
public let formatBrandColors: [String: UInt32] = [
    "IMAX（氙灯）": 0x2F80ED,
    "激光 IMAX": 0x56CCF2,
    "IMAX（胶片）": 0xF59E0B,
    "IMAX（球幕）": 0x06B6D4,
    "杜比视界": 0x8B5CF6,
    "CINITY": 0xDC2626,
    "中国巨幕": 0xEA580C,
    "LUXE 巨幕": 0xEAB308,
    "Onyx LED": 0x14B8A6,
    "4DX": 0xFB7185,
    "MX4D": 0x4ADE80,
    "ScreenX": 0x38BDF8,
    "球幕": 0x06B6D4,
    "环幕 / 飞行": 0x0EA5E9,
    "4D 动感": 0xF472B6,
    "胶片": 0xD97706,
    "普通 2D": 0x78716C,
    "普通 3D": 0xA8A29E,
    "其他": 0x57534E,
]

public func formatBrandColor(_ category: String) -> UInt32 {
    formatBrandColors[category] ?? 0x94A3B8
}

/// 票根编号：FNV-1a 32 位哈希取 8 位，与网页版分享卡片上的编号一致
public func ticketNumber(for id: String) -> Int {
    var h: UInt32 = 2_166_136_261
    for unit in id.utf16 {
        h ^= UInt32(unit)
        h = h &* 16_777_619
    }
    return Int(h % 100_000_000)
}
