import Foundation
import MovieTrackerCore

struct YearSection: Identifiable {
    let year: Int
    let records: [MovieRecord]
    /// 折合人民币的花费；含外币时为约数
    let spend: Double
    let hasForeignCurrency: Bool

    var id: Int { year }
}

/// 由同步数据派生出的只读视图：排序、按年分组、观影序号、海报查找
struct Library {
    let records: [MovieRecord]
    let sections: [YearSection]
    let cinemaCount: Int
    let regionCount: Int

    private let byID: [String: MovieRecord]
    private let ordinals: [String: Int]
    private let yearOrdinals: [String: Int]
    private let posters: PosterEntries
    private let postersByTitle: [String: [(year: Int, match: PosterMatch?)]]

    init(payload: SyncPayload) {
        // 新 → 旧；同一天按片名，免得合并后顺序跳动
        let sorted = payload.records.sorted {
            $0.date != $1.date ? $0.date > $1.date : $0.title < $1.title
        }
        records = sorted
        byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var ordinals: [String: Int] = [:]
        var yearOrdinals: [String: Int] = [:]
        var yearCounts: [Int: Int] = [:]
        for (i, r) in sorted.reversed().enumerated() {
            ordinals[r.id] = i + 1
            let y = Self.viewingYear(r)
            yearCounts[y, default: 0] += 1
            yearOrdinals[r.id] = yearCounts[y]
        }
        self.ordinals = ordinals
        self.yearOrdinals = yearOrdinals

        var groups: [Int: [MovieRecord]] = [:]
        var years: [Int] = []
        for r in sorted {
            let y = Self.viewingYear(r)
            if groups[y] == nil { years.append(y) }
            groups[y, default: []].append(r)
        }
        sections = years.map { y in
            let rs = groups[y] ?? []
            let priced = rs.filter { $0.price != nil }
            return YearSection(
                year: y,
                records: rs,
                spend: priced.reduce(0) { $0 + (approxCNY(price: $1.price, currency: $1.currency) ?? 0) },
                hasForeignCurrency: priced.contains { $0.currency != "CNY" }
            )
        }

        cinemaCount = Set(sorted.map(\.cinema).filter { !$0.isEmpty }).count
        regionCount = Set(sorted.map(\.region).filter { !$0.isEmpty }).count

        posters = payload.posters
        var byTitle: [String: [(year: Int, match: PosterMatch?)]] = [:]
        for (key, entry) in payload.posters {
            guard let bar = key.lastIndex(of: "|") else { continue }
            let year = Int(key[key.index(after: bar)...]) ?? 0
            byTitle[String(key[..<bar]), default: []].append((year, entry.match))
        }
        postersByTitle = byTitle
    }

    static func viewingYear(_ r: MovieRecord) -> Int {
        Int(r.date.prefix(4)) ?? r.year
    }

    func record(id: String) -> MovieRecord? { byID[id] }
    func ordinal(of id: String) -> Int? { ordinals[id] }
    func yearOrdinal(of id: String) -> Int? { yearOrdinals[id] }

    /// 与网页版 findPoster 一致：先按「片名|年份」找，再找同名的其他年份
    func poster(for r: MovieRecord) -> PosterMatch? {
        if let entry = posters["\(r.title)|\(r.year)"] { return entry.match }
        // 网页版取第一个同名键；字典无序，这里取年份最接近的，结果固定
        return postersByTitle[r.title]?.min { abs($0.year - r.year) < abs($1.year - r.year) }?.match
    }

    /// 首页主卡：最近的一场待看；没有待看就是最近看过的一场
    var featured: MovieRecord? {
        let upcoming = records.compactMap { r -> (record: MovieRecord, days: Int)? in
            guard let d = r.daysFromToday, d > 0 else { return nil }
            return (r, d)
        }
        return upcoming.min { $0.days < $1.days }?.record ?? records.first { !$0.isUpcoming }
    }
}
