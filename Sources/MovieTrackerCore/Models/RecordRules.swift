import Foundation

// 录入表单用到的规则，与网页版 src/types/movie.ts 一致

/// 制式（影片拷贝版本）可选列表，也可手动输入其他值
public let formatOptions = [
    "2D", "3D",
    "IMAX 2D", "IMAX 3D",
    "杜比视界 2D", "杜比视界 3D",
    "CINITY 2D", "CINITY 3D",
    "CINITY LED 2D", "CINITY LED 3D",
    "中国巨幕 CGS 2D", "中国巨幕 CGS 3D",
    "4DX 2D", "4DX 3D",
    "MX4D 2D", "MX4D 3D",
    "ScreenX",
    "IMAX 70mm 胶片",
    "70mm 胶片", "35mm 胶片", "16mm 胶片",
    "球幕 2D", "球幕 3D",
]

/// 特效厅标注可选列表，也可手动输入其他值；普通场次留空
public let specialHallOptions = [
    "IMAX Xenon", "IMAX COLA", "IMAX XT", "IMAX GT", "IMAX GT 胶片", "IMAX 球幕",
    "杜比影院", "杜比视界·全景声厅", "杜比全景声厅", "CINITY", "CINITY LED",
    "中国巨幕 CGS", "LUXE 巨幕", "Onyx LED", "4DX", "MX4D", "ScreenX",
    "球幕影院", "天象厅", "360° 环幕", "飞行影院", "4D 动感",
]

public let currencyNames: [String: String] = [
    "CNY": "人民币 ¥", "HKD": "港币 HK$", "MOP": "澳门币 MOP$", "TWD": "新台币 NT$",
    "USD": "美元 US$", "EUR": "欧元 €", "JPY": "日元 JP¥", "KRW": "韩元 ₩",
]

/// 日期补零：2026.7.4 → 2026.07.04；日未知写作 2026.07.?；其他写法原样返回
public func normalizeDate(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let parts = t.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3,
          isDigits(parts[0], count: 4...4),
          isDigits(parts[1], count: 1...2) else { return t }
    let month = parts[1].count == 1 ? "0" + parts[1] : String(parts[1])
    if isDigits(parts[2], count: 1...2) {
        let day = parts[2].count == 1 ? "0" + parts[2] : String(parts[2])
        return "\(parts[0]).\(month).\(day)"
    }
    if parts[2] == "?" || parts[2] == "？" { return "\(parts[0]).\(month).?" }
    return t
}

private func isDigits(_ s: Substring, count: ClosedRange<Int>) -> Bool {
    count.contains(s.count) && s.allSatisfy { $0.isASCII && $0.isNumber }
}

/// 去重并按出现次数降序；次数相同的保持首次出现的顺序（与网页版的稳定排序一致）
public func rankedValues<S: Sequence>(_ values: S) -> [String] where S.Element == String {
    var counts: [String: Int] = [:]
    var order: [String] = []
    for value in values where !value.isEmpty {
        if counts[value] == nil { order.append(value) }
        counts[value, default: 0] += 1
    }
    return order.enumerated()
        .sorted { a, b in
            let (ca, cb) = (counts[a.element]!, counts[b.element]!)
            return ca != cb ? ca > cb : a.offset < b.offset
        }
        .map(\.element)
}

/// 影院 → 最常出现的地区，用来给新记录自动带出地区
public func learnRegionMap(_ records: [MovieRecord]) -> [String: String] {
    var regionsByCinema: [String: [String]] = [:]
    for r in records where !r.cinema.isEmpty && !r.region.isEmpty {
        regionsByCinema[r.cinema, default: []].append(r.region)
    }
    return regionsByCinema.compactMapValues { rankedValues($0).first }
}

// MARK: - 海报自动匹配

public struct PosterJob: Equatable, Sendable {
    public let key: String
    public let title: String
    public let year: Int
}

/// 需要自动匹配海报的影片。每部片用最早观看的年份做键（与网页版海报墙一致）；
/// 已有条目的跳过，包括同名其他年份的条目和「搜过但没结果」的空条目
public func postersToMatch(records: [MovieRecord], posters: PosterEntries) -> [PosterJob] {
    var firstYear: [String: Int] = [:]
    var titles: [String] = []
    for r in records {
        if let y = firstYear[r.title] {
            if r.year < y { firstYear[r.title] = r.year }
        } else {
            firstYear[r.title] = r.year
            titles.append(r.title)
        }
    }
    let titlesWithEntry = Set(posters.keys.compactMap { key in
        key.lastIndex(of: "|").map { String(key[..<$0]) }
    })
    return titles.compactMap { title in
        let year = firstYear[title]!
        let key = posterCacheKey(title: title, year: year)
        guard posters[key] == nil, !titlesWithEntry.contains(title) else { return nil }
        return PosterJob(key: key, title: title, year: year)
    }
}
