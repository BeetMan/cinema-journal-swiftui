import Foundation
import MovieTrackerCore

struct HeroSlideItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case upcoming(isNext: Bool, days: Int)
        case today
        case onThisDay(yearsAgo: Int)
        case thisWeekInHistory(yearsAgo: Int, monthDay: String)
        case sameMonthInHistory(yearsAgo: Int, month: Int)
        case memoryNote(year: Int)
        case firstFilm(year: Int)
        case randomFlashback(year: Int)
        case recent(days: Int?)
    }

    let record: MovieRecord
    let kind: Kind

    var id: String { record.id }
}

private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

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

    /// 是否存在足够的历史片单可供随机刷新回顾
    var hasRandomizablePool: Bool {
        records.filter { !$0.isUpcoming }.count > 1
    }

    /// 宽屏首页轮播：今日/待看场次 + 历史上的今天/往年同周或同月 + 观影随笔 + 跨年份随机回顾
    func heroItems(on today: Date = Date(), seed: UInt64 = 0, limit: Int = 5) -> [HeroSlideItem] {
        guard limit > 0, !records.isEmpty else { return [] }

        let cal = Calendar.current
        let todayComps = cal.dateComponents([.year, .month, .day], from: today)
        let todayYear = todayComps.year ?? 0
        let todayMonth = todayComps.month ?? 0
        let todayDay = todayComps.day ?? 0
        let daySeed = UInt64(todayYear * 1000 + todayMonth * 32 + todayDay)
        var rng = SplitMix64(seed: seed ^ (daySeed &* 0x517C_C1B7_2722_0A95))

        var used = Set<String>()
        var result: [HeroSlideItem] = []

        func append(_ record: MovieRecord, kind: HeroSlideItem.Kind) {
            guard result.count < limit, !used.contains(record.id) else { return }
            used.insert(record.id)
            result.append(HeroSlideItem(record: record, kind: kind))
        }

        // 1. 今日场次与未来待看场次（近的在前）
        let todayFilms = records.filter { $0.daysFromToday == 0 }
        for r in todayFilms {
            append(r, kind: .today)
        }

        let upcoming = records.compactMap { r -> (record: MovieRecord, days: Int)? in
            guard let d = r.daysFromToday, d > 0 else { return nil }
            return (r, d)
        }
        .sorted {
            $0.days != $1.days ? $0.days < $1.days : $0.record.title < $1.record.title
        }
        for (idx, item) in upcoming.enumerated() {
            append(item.record, kind: .upcoming(isNext: idx == 0, days: item.days))
        }

        // 2. 历史上的今天 / 本周 / 本月（仅取往年已看影片）
        let priorWatched = records.compactMap { r -> (record: MovieRecord, year: Int, month: Int, day: Int?)? in
            guard !r.isUpcoming, let parts = RecordDate.parts(r.date), parts.year < todayYear else { return nil }
            return (r, parts.year, parts.month, parts.day)
        }

        let exactOnThisDay = priorWatched
            .filter { entry in
                entry.month == todayMonth && entry.day == todayDay
            }
            .sorted { lhs, rhs in
                lhs.year > rhs.year
            }

        if !exactOnThisDay.isEmpty {
            for entry in exactOnThisDay.prefix(2) {
                append(entry.record, kind: .onThisDay(yearsAgo: todayYear - entry.year))
            }
        } else if let refToday = cal.date(from: DateComponents(year: 2024, month: todayMonth, day: todayDay)) {
            let nearMatches = priorWatched.compactMap { entry -> (record: MovieRecord, year: Int, dist: Int)? in
                guard let day = entry.day, day > 0,
                      let refRec = cal.date(from: DateComponents(year: 2024, month: entry.month, day: day)),
                      let delta = cal.dateComponents([.day], from: refToday, to: refRec).day else { return nil }
                let dist = min(abs(delta), abs(delta - 366), abs(delta + 366))
                guard dist > 0, dist <= 3 else { return nil }
                return (entry.record, entry.year, dist)
            }
            .sorted { lhs, rhs in
                lhs.dist != rhs.dist ? lhs.dist < rhs.dist : lhs.year > rhs.year
            }

            if let closest = nearMatches.first {
                append(
                    closest.record,
                    kind: .thisWeekInHistory(
                        yearsAgo: todayYear - closest.year,
                        monthDay: RecordDate.monthDay(closest.record.date)
                    )
                )
            } else {
                var sameMonth = priorWatched.filter { $0.month == todayMonth && !used.contains($0.record.id) }
                if !sameMonth.isEmpty {
                    sameMonth.shuffle(using: &rng)
                    let pick = sameMonth[0]
                    append(pick.record, kind: .sameMonthInHistory(yearsAgo: todayYear - pick.year, month: todayMonth))
                }
            }
        }

        // 3. 观影随笔（避开首页第一排刚看过的 5 部，保留有真实感悟的旧票根）
        let watched = records.filter { !$0.isUpcoming }
        let recentFiveIDs = Set(watched.prefix(5).map(\.id))
        let recentSixIDs = Set(watched.prefix(6).map(\.id))

        if result.count < limit {
            var noteCandidates = watched.filter { r in
                !used.contains(r.id)
                    && !recentFiveIDs.contains(r.id)
                    && !(r.note?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            }
            if !noteCandidates.isEmpty {
                noteCandidates.shuffle(using: &rng)
                let pick = noteCandidates[0]
                append(pick, kind: .memoryNote(year: Self.viewingYear(pick)))
            }
        }

        // 4. 跨年份随机回顾（优先避开最近 6 部，并尽量每部来自不同年份）
        if result.count < limit {
            var primary = watched.filter { !used.contains($0.id) && !recentSixIDs.contains($0.id) }
            primary.shuffle(using: &rng)
            var fallback = watched.filter { !used.contains($0.id) && recentSixIDs.contains($0.id) }
            fallback.shuffle(using: &rng)

            let orderedPool = primary + fallback
            var seenYears = Set<Int>()
            // 第一轮：优先不同年份
            for r in orderedPool where result.count < limit {
                let y = Self.viewingYear(r)
                guard !seenYears.contains(y) else { continue }
                seenYears.insert(y)
                let kind: HeroSlideItem.Kind = (ordinal(of: r.id) == 1 && records.count >= 10)
                    ? .firstFilm(year: y)
                    : .randomFlashback(year: y)
                append(r, kind: kind)
            }
            // 第二轮：记录年份较少时补足剩余席位
            for r in orderedPool where result.count < limit {
                let y = Self.viewingYear(r)
                let kind: HeroSlideItem.Kind = (ordinal(of: r.id) == 1 && records.count >= 10)
                    ? .firstFilm(year: y)
                    : .randomFlashback(year: y)
                append(r, kind: kind)
            }
        }

        // 极小片库兜底
        if result.isEmpty, let featured {
            result.append(HeroSlideItem(record: featured, kind: .recent(days: featured.daysFromToday)))
        }

        return result
    }
}
