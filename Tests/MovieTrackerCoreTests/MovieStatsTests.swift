import Testing
@testable import MovieTrackerCore

@Suite struct MovieStatsTests {
    private func record(
        id: String,
        title: String,
        date: String,
        format: String = "2D",
        special: String? = nil,
        cinema: String = "万达影城（CBD店）",
        region: String = "北京",
        price: Double? = nil,
        currency: String = "CNY"
    ) -> MovieRecord {
        MovieRecord(
            id: id,
            title: title,
            date: date,
            format: format,
            cinema: cinema,
            price: price,
            currency: currency,
            special: special,
            region: region
        )
    }

    @Test func overallCountsExcludeUnknownCinemasAndBlankRegions() {
        let records = [
            record(id: "1", title: "沙丘2", date: "2026.03.10", cinema: "万达影城（CBD店）", region: "北京"),
            record(id: "2", title: "沙丘2", date: "2026.03.15", cinema: "?", region: "未知"),
            record(id: "3", title: "奥本海默", date: "2026.04.01", cinema: "？", region: ""),
            record(id: "4", title: "盗梦空间", date: "2026.05.02", cinema: "", region: "上海"),
            record(id: "5", title: "星际穿越", date: "2026.05.09", cinema: "CGV影城（颐堤港店）", region: ""),
        ]

        let stats = MovieStats(records: records)
        #expect(stats.totalScreenings == 5)
        #expect(stats.uniqueFilms == 4)
        #expect(stats.uniqueCinemas == 2)
        #expect(stats.uniqueRegions == 1)
    }

    @Test func multiCurrencySpendingGroupsAndExcludesNilPrice() {
        let records = [
            record(id: "1", title: "A", date: "2026.01.01", price: 60, currency: "CNY"),
            record(id: "2", title: "B", date: "2026.01.02", price: 90, currency: ""),
            record(id: "3", title: "C", date: "2026.01.03", price: nil, currency: "CNY"),
            record(id: "4", title: "D", date: "2026.02.01", price: 120, currency: "HKD"),
            record(id: "5", title: "E", date: "2026.02.02", price: 160, currency: "HKD"),
        ]

        let stats = MovieStats(records: records)
        #expect(stats.hasForeignCurrency)
        #expect(stats.spending.count == 2)

        #expect(stats.spending[0].currency == "HKD")
        #expect(stats.spending[0].total == 280)
        #expect(stats.spending[0].count == 2)
        #expect(stats.spending[0].average == 140)

        #expect(stats.spending[1].currency == "CNY")
        #expect(stats.spending[1].total == 150)
        #expect(stats.spending[1].count == 2)
        #expect(stats.spending[1].average == 75)
    }

    @Test func yearlyAndMonthlyTrendsKeepCNYSpendAndFullYears() {
        let records = [
            record(id: "1", title: "A", date: "2025.01.10", price: 50, currency: "CNY"),
            record(id: "2", title: "B", date: "2026.05.?", price: 70, currency: "CNY"),
            record(id: "3", title: "C", date: "2026.05.12", price: 100, currency: "HKD"),
            record(id: "4", title: "D", date: "2026.05.20", price: 80, currency: "CNY"),
        ]

        let stats2026 = MovieStats(records: records, year: 2026)
        #expect(stats2026.availableYears == [2026, 2025])
        #expect(stats2026.yearlyTrend == [
            .init(year: 2025, count: 1, cnySpend: 50),
            .init(year: 2026, count: 3, cnySpend: 150),
        ])
        #expect(stats2026.monthlyTrend.count == 12)
        #expect(stats2026.monthlyTrend[4] == .init(month: 5, count: 3, cnySpend: 150))
        #expect(stats2026.monthlyTrend[0] == .init(month: 1, count: 0, cnySpend: 0))
    }

    @Test func formatsClassifyAndSumSharesToOne() {
        let records = [
            record(id: "1", title: "A", date: "2026.01.01", format: "2D", special: "杜比影院"),
            record(id: "2", title: "B", date: "2026.01.02", format: "IMAX 3D", special: "IMAX GT"),
            record(id: "3", title: "C", date: "2026.01.03", format: "IMAX 2D", special: nil),
            record(id: "4", title: "D", date: "2026.01.04", format: "2D", special: "杜比视界"),
        ]

        let stats = MovieStats(records: records)
        #expect(stats.formats.count == 3)
        #expect(stats.formats[0].category == "杜比视界")
        #expect(stats.formats[0].count == 2)
        #expect(stats.formats[0].share == 0.5)
        #expect(stats.formats.contains { $0.category == "激光 IMAX" && $0.count == 1 })
        #expect(stats.formats.contains { $0.category == "IMAX（氙灯）" && $0.count == 1 })
        let totalShare = stats.formats.reduce(0.0) { $0 + $1.share }
        #expect(abs(totalShare - 1.0) < 0.0001)
    }

    @Test func yoyComparesPartialYearFairlyAndReturnsNilWithoutPreviousYear() {
        let records = [
            record(id: "1", title: "A", date: "2025.02.10", price: 50),
            record(id: "2", title: "B", date: "2025.04.10", price: 70),
            record(id: "3", title: "C", date: "2025.11.10", price: 200),
            record(id: "4", title: "D", date: "2026.01.15", price: 60),
            record(id: "5", title: "E", date: "2026.04.01", price: 90),
        ]

        let stats2026 = MovieStats(records: records, year: 2026)
        let yoy = stats2026.yoy
        #expect(yoy != nil)
        #expect(yoy?.previousYear == 2025)
        #expect(yoy?.maxMonth == 4)
        #expect(yoy?.count == 2)
        #expect(yoy?.previousCount == 2)
        #expect(yoy?.countDelta == 0)
        #expect(yoy?.countPercent == 0)
        #expect(yoy?.cnySpend == 150)
        #expect(yoy?.previousCNYSpend == 120)
        #expect(yoy?.spendDelta == 30)
        #expect(yoy?.spendPercent == 25)

        let stats2025 = MovieStats(records: records, year: 2025)
        #expect(stats2025.yoy == nil)
    }

    @Test func dayCountsHeatmapAndRewatchedRanking() {
        let records = [
            record(id: "r1", title: "沙丘2", date: "2026.03.05", cinema: "万达影城（CBD店）"),
            record(id: "r2", title: "奥本海默", date: "2026.03.05", cinema: "万达影城（CBD店）"),
            record(id: "r3", title: "沙丘2", date: "2026.04.10", cinema: "CGV影城（颐堤港店）"),
            record(id: "r4", title: "沙丘2", date: "2026.05.?", cinema: "万达影城（CBD店）"),
            record(id: "r5", title: "花样年华", date: "2026.02.14", cinema: "百老汇电影中心"),
            record(id: "r6", title: "花样年华", date: "2026.02.14", cinema: "百老汇电影中心"),
        ]

        let stats = MovieStats(records: records, year: 2026)
        #expect(stats.dayCounts[.init(month: 3, day: 5)] == 2)
        #expect(stats.dayCounts[.init(month: 2, day: 14)] == 2)
        #expect(stats.dayCounts[.init(month: 4, day: 10)] == 1)
        #expect(stats.dayCounts.count == 3)
        #expect(stats.activeDays == 3)
        #expect(stats.dayRecords[.init(month: 3, day: 5)] == ["沙丘2", "奥本海默"])
        #expect(stats.busiestDay == .init(month: 3, day: 5, count: 2))

        #expect(stats.rewatched.count == 2)
        #expect(stats.rewatched[0].title == "沙丘2")
        #expect(stats.rewatched[0].count == 3)
        #expect(stats.rewatched[0].recordIDs == ["r4", "r3", "r1"])
        #expect(stats.rewatched[1].title == "花样年华")
        #expect(stats.rewatched[1].count == 2)

        #expect(stats.topCinemas.first?.name == "万达影城（CBD店）")
        #expect(stats.topCinemas.first?.chain == "万达")
        #expect(stats.topCinemas.first?.count == 3)
        #expect(stats.topCinemas.first?.latestDate == "2026.05.?")
    }
}
