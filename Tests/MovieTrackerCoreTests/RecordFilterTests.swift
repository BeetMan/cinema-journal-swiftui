import Testing
@testable import MovieTrackerCore

@Suite struct RecordFilterTests {
    private let sample: [MovieRecord] = [
        MovieRecord(id: "1", title: "沙丘2", date: "2024.03.08", format: "IMAX 2D", cinema: "万达影城（CBD店）", price: 95, currency: "CNY", special: "IMAX GT", region: "北京"),
        MovieRecord(id: "2", title: "奥本海默", date: "2023.08.30", format: "2D", cinema: "百老汇电影中心", price: 68, currency: "CNY", special: nil, region: "北京"),
        MovieRecord(id: "3", title: "F1：狂飙飞车", date: "2025.06.27", format: "IMAX 2D", cinema: "英皇戲院（iSQUARE）", price: 140, currency: "HKD", special: "激光IMAX", region: "香港"),
        MovieRecord(id: "4", title: "机器人之梦", date: "2024.06.10", format: "2D", cinema: "CGV影城（万象城店）", price: nil, currency: "CNY", special: "杜比影院", region: "深圳"),
    ]

    @Test func filtersByYearRegionFormatCinemaAndPhoto() {
        let byYear = RecordFilter(year: 2024).apply(to: sample)
        #expect(byYear.map(\.id) == ["4", "1"])

        let byRegion = RecordFilter(region: "北京").apply(to: sample)
        #expect(byRegion.map(\.id) == ["1", "2"])

        let byFormat = RecordFilter(formatCategory: "IMAX 激光").apply(to: sample)
        #expect(byFormat.map(\.id) == ["3", "1"])

        let byDolby = RecordFilter(formatCategory: "杜比视界").apply(to: sample)
        #expect(byDolby.map(\.id) == ["4"])

        let byCinema = RecordFilter(cinema: "百老汇电影中心").apply(to: sample)
        #expect(byCinema.map(\.id) == ["2"])

        let byPhoto = RecordFilter(onlyWithPhoto: true).apply(to: sample, photoIDs: ["2", "4"])
        #expect(byPhoto.map(\.id) == ["4", "2"])
    }

    @Test func combinesMultiTokenQueryWithStructuredFiltersAndSorting() {
        let combined = RecordFilter(query: "北京 2024", formatCategory: "IMAX 激光")
        #expect(combined.apply(to: sample).map(\.id) == ["1"])

        let priceDesc = RecordFilter(sort: .priceDesc).apply(to: sample)
        #expect(priceDesc.map(\.id) == ["3", "1", "2", "4"])

        let priceAsc = RecordFilter(sort: .priceAsc).apply(to: sample)
        #expect(priceAsc.map(\.id) == ["2", "1", "3", "4"])

        let dateAsc = RecordFilter(sort: .dateAsc).apply(to: sample)
        #expect(dateAsc.map(\.id) == ["2", "1", "4", "3"])
    }

    @Test func matchesPosterTitleAndTracksConstraintCount() {
        var filter = RecordFilter(query: "Dune", year: 2024, region: "北京")
        #expect(filter.activeConstraintCount == 2)
        #expect(filter.isActive)
        let matched = filter.apply(to: sample, posterTitle: { $0.id == "1" ? "Dune: Part Two" : nil })
        #expect(matched.map(\.id) == ["1"])
        filter.resetConstraints()
        #expect(filter.activeConstraintCount == 0)
        #expect(filter.hasActiveConstraints == false)
        #expect(filter.isActive) // query still non-empty
    }
}
