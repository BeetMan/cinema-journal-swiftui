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

    /// 录入表单的联想（按出现次数排序，与网页版一致）
    let cinemas: [String]
    let regions: [String]
    let regionByCinema: [String: String]
    private let hallsByCinema: [String: [String]]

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

        // 与影院总览同一口径：「?」不算一家影院，它的「未知」也不算一座城市
        let knownCinema = sorted.filter { !isUnknownCinema($0.cinema) }
        cinemaCount = Set(knownCinema.map(\.cinema)).count
        regionCount = Set(knownCinema.map(\.region).filter { !$0.isEmpty }).count

        // 按存储顺序统计，次数相同时的先后与网页版一致
        let stored = payload.records
        cinemas = rankedValues(stored.map(\.cinema).filter { $0 != "?" && $0 != "？" })
        regions = rankedValues(stored.map(\.region))
        regionByCinema = learnRegionMap(stored)
        var hallLists: [String: [String]] = [:]
        for r in stored where !r.cinema.isEmpty && !r.hall.isEmpty {
            hallLists[r.cinema, default: []].append(r.hall)
        }
        hallsByCinema = hallLists.mapValues { rankedValues($0) }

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
    func halls(for cinema: String) -> [String] { hallsByCinema[cinema] ?? [] }

    /// 疑似重复：同片名同日期。可能是误录，也可能是同一天二刷，由用户确认
    func duplicate(title: String, date: String) -> MovieRecord? {
        records.first {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title && normalizeDate($0.date) == date
        }
    }
    /// 认出的票可能是这条：同片名同一天（记过了，可能缺几栏），或者那条只记了月份、和票同一个月（先记下的待看）
    func recordToComplete(title: String, date: String) -> MovieRecord? {
        guard !title.isEmpty, date.count == 10 else { return nil }
        if let same = duplicate(title: title, date: date) { return same }
        let month = String(date.prefix(7))
        return records.first {
            $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title && $0.date.hasSuffix("?") && $0.date.hasPrefix(month)
        }
    }

    func ordinal(of id: String) -> Int? { ordinals[id] }
    func yearOrdinal(of id: String) -> Int? { yearOrdinals[id] }

    /// 与网页版 findPoster 一致：先按「片名|年份」找，再找同名的其他年份
    func poster(for r: MovieRecord) -> PosterMatch? {
        if let entry = posters["\(r.title)|\(r.year)"] { return entry.match }
        // 网页版取第一个同名键；字典无序，这里取年份最接近的（一样近取早的），与 findPosterEntry 一致
        return postersByTitle[r.title]?.min {
            abs($0.year - r.year) != abs($1.year - r.year) ? abs($0.year - r.year) < abs($1.year - r.year) : $0.year < $1.year
        }?.match
    }

    /// 一部片的海报（用最早观看的年份找）
    func poster(forTitle title: String) -> PosterMatch? {
        records.last { $0.title == title }.flatMap { poster(for: $0) }
    }

    /// 同名的记录数
    func count(ofTitle title: String) -> Int {
        records.reduce(0) { $0 + ($1.title == title ? 1 : 0) }
    }

    func records(atCinema name: String) -> [MovieRecord] {
        records.filter { $0.cinema == name }
    }

    /// 每家影院的概况，去得多的在前
    func cinemaSummaries() -> [CinemaSummary] {
        var groups: [String: [MovieRecord]] = [:]
        for r in records where !r.cinema.isEmpty { groups[r.cinema, default: []].append(r) }
        return groups.map { name, rs in
            // records 是新 → 旧
            CinemaSummary(
                name: name,
                chain: cinemaChain(name),
                region: rankedValues(rs.map(\.region)).first ?? "",
                visits: rs.count,
                firstDate: rs.last?.date ?? "",
                lastDate: rs.first?.date ?? "",
                spend: rs.reduce(0) { $0 + (approxCNY(price: $1.price, currency: $1.currency) ?? 0) },
                formats: rankedValues(rs.map(\.category).filter { $0 != "其他" })
            )
        }
        .sorted { $0.visits != $1.visits ? $0.visits > $1.visits : $0.lastDate > $1.lastDate }
    }

    /// 首页主卡：最近的一场待看；没有待看就是最近看过的一场
    var featured: MovieRecord? {
        let upcoming = records.compactMap { r -> (record: MovieRecord, days: Int)? in
            guard let d = r.daysFromToday, d > 0 else { return nil }
            return (r, d)
        }
        return upcoming.min { $0.days < $1.days }?.record ?? records.first { !$0.isUpcoming }
    }

    /// 宽屏首页的轮播：待看的场次（近的在前），接着是最近看过的，最多 8 张
    var highlights: [MovieRecord] {
        let upcoming = records.filter(\.isUpcoming)
            .sorted { ($0.daysFromToday ?? 0) < ($1.daysFromToday ?? 0) }
        let past = records.lazy.filter { !$0.isUpcoming }.prefix(8)
        return Array((upcoming + past).prefix(8))
    }
}
