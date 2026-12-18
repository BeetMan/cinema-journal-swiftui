import Foundation

/// 观影统计汇总：从记录集合派生年度/月度趋势、多币种花费、制式分布、影院排行、二刷榜、同比与日历热力数据。
public struct MovieStats: Equatable, Sendable {
    public struct CurrencySpend: Equatable, Sendable, Identifiable {
        public let currency: String
        public let total: Double
        public let count: Int
        public let average: Double

        public var id: String { currency }

        public init(currency: String, total: Double, count: Int, average: Double) {
            self.currency = currency
            self.total = total
            self.count = count
            self.average = average
        }
    }

    public struct YearTrendPoint: Equatable, Sendable, Identifiable {
        public let year: Int
        public let count: Int
        public let cnySpend: Double

        public var id: Int { year }

        public init(year: Int, count: Int, cnySpend: Double) {
            self.year = year
            self.count = count
            self.cnySpend = cnySpend
        }
    }

    public struct MonthTrendPoint: Equatable, Sendable, Identifiable {
        public let month: Int
        public let count: Int
        public let cnySpend: Double

        public var id: Int { month }

        public init(month: Int, count: Int, cnySpend: Double) {
            self.month = month
            self.count = count
            self.cnySpend = cnySpend
        }
    }

    public struct FormatSlice: Equatable, Sendable, Identifiable {
        public let category: String
        public let count: Int
        public let share: Double
        public let colorHex: UInt32

        public var id: String { category }

        public init(category: String, count: Int, share: Double, colorHex: UInt32) {
            self.category = category
            self.count = count
            self.share = share
            self.colorHex = colorHex
        }
    }

    public struct CinemaRank: Equatable, Sendable, Identifiable {
        public let name: String
        public let chain: String
        public let region: String
        public let count: Int
        public let latestDate: String

        public var id: String { name }

        public init(name: String, chain: String, region: String, count: Int, latestDate: String = "") {
            self.name = name
            self.chain = chain
            self.region = region
            self.count = count
            self.latestDate = latestDate
        }
    }

    public struct RewatchRank: Equatable, Sendable, Identifiable {
        public let title: String
        public let count: Int
        public let recordIDs: [String]
        public let latestDate: String

        public var id: String { title }

        public init(title: String, count: Int, recordIDs: [String], latestDate: String) {
            self.title = title
            self.count = count
            self.recordIDs = recordIDs
            self.latestDate = latestDate
        }
    }

    public struct YearOverYear: Equatable, Sendable {
        public let previousYear: Int
        public let maxMonth: Int
        public let count: Int
        public let previousCount: Int
        public let cnySpend: Double
        public let previousCNYSpend: Double

        public init(
            previousYear: Int,
            maxMonth: Int,
            count: Int,
            previousCount: Int,
            cnySpend: Double,
            previousCNYSpend: Double
        ) {
            self.previousYear = previousYear
            self.maxMonth = maxMonth
            self.count = count
            self.previousCount = previousCount
            self.cnySpend = cnySpend
            self.previousCNYSpend = previousCNYSpend
        }

        public var countDelta: Int { count - previousCount }

        public var countPercent: Int? {
            guard previousCount > 0 else { return nil }
            return Int((Double(countDelta) / Double(previousCount) * 100).rounded())
        }

        public var spendDelta: Int {
            Int(cnySpend.rounded()) - Int(previousCNYSpend.rounded())
        }

        public var spendPercent: Int? {
            let prev = Int(previousCNYSpend.rounded())
            guard prev > 0 else { return nil }
            return Int((Double(spendDelta) / Double(prev) * 100).rounded())
        }
    }

    public struct DayKey: Hashable, Sendable {
        public let month: Int
        public let day: Int

        public init(month: Int, day: Int) {
            self.month = month
            self.day = day
        }
    }

    public struct BusiestDay: Equatable, Sendable {
        public let month: Int
        public let day: Int
        public let count: Int

        public init(month: Int, day: Int, count: Int) {
            self.month = month
            self.day = day
            self.count = count
        }
    }

    public let selectedYear: Int?
    public let availableYears: [Int]
    public let totalScreenings: Int
    public let uniqueFilms: Int
    public let uniqueCinemas: Int
    public let uniqueRegions: Int
    public let spending: [CurrencySpend]
    public let hasForeignCurrency: Bool
    public let yearlyTrend: [YearTrendPoint]
    public let monthlyTrend: [MonthTrendPoint]
    public let formats: [FormatSlice]
    public let topCinemas: [CinemaRank]
    public let rewatched: [RewatchRank]
    public let yoy: YearOverYear?
    public let dayCounts: [DayKey: Int]
    public let dayRecords: [DayKey: [String]]
    public let activeDays: Int
    public let busiestDay: BusiestDay?

    public init(
        records: [MovieRecord],
        year: Int? = nil,
        cinemaLimit: Int = 10,
        rewatchLimit: Int = 10
    ) {
        selectedYear = year
        availableYears = Array(Set(records.map { Self.viewingYear(of: $0) })).sorted(by: >)

        let filtered = year.map { y in
            records.filter { Self.viewingYear(of: $0) == y }
        } ?? records

        totalScreenings = filtered.count
        uniqueFilms = Set(
            filtered
                .map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        ).count

        let knownCinemaRecords = filtered.filter { !isUnknownCinema($0.cinema) }
        uniqueCinemas = Set(knownCinemaRecords.map(\.cinema)).count
        uniqueRegions = Set(
            knownCinemaRecords
                .map { $0.region.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        ).count

        // 多币种花费
        var spendMap: [String: (total: Double, count: Int)] = [:]
        for record in filtered {
            guard let price = record.price else { continue }
            let cur = Self.normalizedCurrency(record.currency)
            var entry = spendMap[cur] ?? (0, 0)
            entry.total += price
            entry.count += 1
            spendMap[cur] = entry
        }
        spending = spendMap
            .map { currency, value in
                CurrencySpend(
                    currency: currency,
                    total: value.total,
                    count: value.count,
                    average: value.count > 0 ? value.total / Double(value.count) : 0
                )
            }
            .sorted { a, b in
                let ca = approxCNY(price: a.total, currency: a.currency) ?? 0
                let cb = approxCNY(price: b.total, currency: b.currency) ?? 0
                if ca != cb { return ca > cb }
                if (a.currency == "CNY") != (b.currency == "CNY") { return a.currency == "CNY" }
                return a.currency < b.currency
            }
        hasForeignCurrency = spending.contains { $0.currency != "CNY" }

        // 年度趋势：始终基于全量记录
        var yearMap: [Int: (count: Int, spend: Double)] = [:]
        for record in records {
            let y = Self.viewingYear(of: record)
            var entry = yearMap[y] ?? (0, 0)
            entry.count += 1
            entry.spend += Self.cnySpend(for: record)
            yearMap[y] = entry
        }
        yearlyTrend = yearMap.keys.sorted().map { y in
            let entry = yearMap[y]!
            return YearTrendPoint(year: y, count: entry.count, cnySpend: entry.spend)
        }

        // 月度趋势：基于当前年份过滤后的记录
        var monthCounts = Array(repeating: 0, count: 12)
        var monthSpends = Array(repeating: 0.0, count: 12)
        for record in filtered {
            if let month = Self.month(of: record.date) {
                monthCounts[month - 1] += 1
                monthSpends[month - 1] += Self.cnySpend(for: record)
            }
        }
        monthlyTrend = (1...12).map { month in
            MonthTrendPoint(month: month, count: monthCounts[month - 1], cnySpend: monthSpends[month - 1])
        }

        // 制式分布
        var formatCounts: [String: Int] = [:]
        for record in filtered {
            let category = formatCategory(format: record.format, special: record.special)
            formatCounts[category, default: 0] += 1
        }
        let denom = Double(filtered.count)
        formats = formatCounts
            .map { category, count in
                FormatSlice(
                    category: category,
                    count: count,
                    share: denom > 0 ? Double(count) / denom : 0,
                    colorHex: formatBrandColor(category)
                )
            }
            .sorted { a, b in
                a.count != b.count ? a.count > b.count : a.category < b.category
            }

        // 常去影院 TOP N
        let regionMap = learnRegionMap(filtered)
        var cinemaCounts: [String: Int] = [:]
        var cinemaLatestDate: [String: String] = [:]
        for record in knownCinemaRecords {
            cinemaCounts[record.cinema, default: 0] += 1
            if let existing = cinemaLatestDate[record.cinema] {
                if record.date > existing { cinemaLatestDate[record.cinema] = record.date }
            } else {
                cinemaLatestDate[record.cinema] = record.date
            }
        }
        topCinemas = Array(
            cinemaCounts
                .map { name, count in
                    CinemaRank(
                        name: name,
                        chain: cinemaChain(name),
                        region: regionMap[name] ?? "",
                        count: count,
                        latestDate: cinemaLatestDate[name] ?? ""
                    )
                }
                .sorted { a, b in
                    a.count != b.count
                        ? a.count > b.count
                        : a.name.localizedStandardCompare(b.name) == .orderedAscending
                }
                .prefix(max(0, cinemaLimit))
        )

        // 二刷影片榜
        var byTitle: [String: [MovieRecord]] = [:]
        for record in filtered {
            let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            byTitle[title, default: []].append(record)
        }
        rewatched = Array(
            byTitle
                .compactMap { title, group -> RewatchRank? in
                    guard group.count > 1 else { return nil }
                    let sortedGroup = group.sorted { a, b in
                        a.date != b.date ? a.date > b.date : a.id < b.id
                    }
                    return RewatchRank(
                        title: title,
                        count: sortedGroup.count,
                        recordIDs: sortedGroup.map(\.id),
                        latestDate: sortedGroup.first?.date ?? ""
                    )
                }
                .sorted { a, b in
                    if a.count != b.count { return a.count > b.count }
                    if a.latestDate != b.latestDate { return a.latestDate > b.latestDate }
                    return a.title.localizedStandardCompare(b.title) == .orderedAscending
                }
                .prefix(max(0, rewatchLimit))
        )

        // 同期对比 & 日历热力（仅选中单一年份时）
        if let year {
            yoy = Self.computeYoY(records: records, year: year)
            var counts: [DayKey: Int] = [:]
            var titlesByDay: [DayKey: [MovieRecord]] = [:]
            for record in filtered {
                guard let key = Self.dayKey(of: record.date, expectedYear: year) else { continue }
                counts[key, default: 0] += 1
                titlesByDay[key, default: []].append(record)
            }
            dayCounts = counts
            dayRecords = titlesByDay.mapValues { list in
                list
                    .sorted { $0.id < $1.id }
                    .map(\.title)
            }
            activeDays = counts.count
            busiestDay = counts.max { a, b in
                if a.value != b.value { return a.value < b.value }
                if a.key.month != b.key.month { return a.key.month < b.key.month }
                return a.key.day < b.key.day
            }.map { BusiestDay(month: $0.key.month, day: $0.key.day, count: $0.value) }
        } else {
            yoy = nil
            dayCounts = [:]
            dayRecords = [:]
            activeDays = 0
            busiestDay = nil
        }
    }

    public static func viewingYear(of record: MovieRecord) -> Int {
        Int(record.date.prefix(4)) ?? record.year
    }

    private static func normalizedCurrency(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "CNY" : trimmed
    }

    private static func cnySpend(for record: MovieRecord) -> Double {
        guard normalizedCurrency(record.currency) == "CNY" else { return 0 }
        return record.price ?? 0
    }

    private static func month(of date: String) -> Int? {
        let parts = date.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              parts[0].count == 4, Int(parts[0]) != nil,
              let month = Int(parts[1]), (1...12).contains(month) else {
            return nil
        }
        return month
    }

    private static func dayKey(of date: String, expectedYear: Int) -> DayKey? {
        let parts = date.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let y = Int(parts[0]), y == expectedYear,
              let m = Int(parts[1]), (1...12).contains(m),
              let d = Int(parts[2]), (1...31).contains(d) else {
            return nil
        }
        return DayKey(month: m, day: d)
    }

    private static func computeYoY(records: [MovieRecord], year: Int) -> YearOverYear? {
        let current = records.filter { viewingYear(of: $0) == year }
        guard !current.isEmpty else { return nil }
        let previousAll = records.filter { viewingYear(of: $0) == year - 1 }
        guard !previousAll.isEmpty else { return nil }

        var maxMonth = 0
        for record in current {
            if let m = month(of: record.date) {
                maxMonth = max(maxMonth, m)
            }
        }
        if maxMonth == 0 { maxMonth = 12 }

        func inRange(_ record: MovieRecord) -> Bool {
            guard let m = month(of: record.date) else { return true }
            return m <= maxMonth
        }

        let currentInRange = current.filter(inRange)
        let previousInRange = previousAll.filter(inRange)
        let currentSpend = currentInRange.reduce(0.0) { $0 + cnySpend(for: $1) }
        let previousSpend = previousInRange.reduce(0.0) { $0 + cnySpend(for: $1) }

        return YearOverYear(
            previousYear: year - 1,
            maxMonth: maxMonth,
            count: currentInRange.count,
            previousCount: previousInRange.count,
            cnySpend: currentSpend,
            previousCNYSpend: previousSpend
        )
    }
}
