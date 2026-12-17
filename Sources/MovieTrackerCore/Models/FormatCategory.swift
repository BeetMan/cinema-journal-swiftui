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
        if s.contains("激光") || s.contains("COLA") || s.contains("XT") || s.contains("GT") || f.contains("激光") {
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
    if f.contains("3D") { return "普通 3D" }
    if f.contains("2D") { return "普通 2D" }
    return "其他"
}

/// 各制式的品牌色（0xRRGGBB），与网页版 BRAND_COLORS 一致
public let formatBrandColors: [String: UInt32] = [
    "IMAX（氙灯）": 0x2F80ED,
    "激光 IMAX": 0x56CCF2,
    "杜比视界": 0x8B5CF6,
    "CINITY": 0xDC2626,
    "中国巨幕": 0xEA580C,
    "LUXE 巨幕": 0xEAB308,
    "Onyx LED": 0x14B8A6,
    "4DX": 0xFB7185,
    "MX4D": 0x4ADE80,
    "ScreenX": 0x38BDF8,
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
