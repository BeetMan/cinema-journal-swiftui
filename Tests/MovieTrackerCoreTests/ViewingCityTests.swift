import Testing
@testable import MovieTrackerCore

@Test func cityVisitsFollowIndividualScreenings() {
    func visit(_ city: String, _ cinema: String, _ date: String = "2026.01.01") -> MovieRecord {
        MovieRecord(title: "春光乍泄", date: date, cinema: cinema, region: city)
    }
    let cities = ViewingCity.grouped([
        visit("深圳", "万达"), visit("广州", "万达"), visit("深圳", "百老汇"),
        visit("深圳", "万达", "2026.12.01"), visit("", "万达"),
        visit("未知", "？"), visit("上海", ""), visit("未知", "?")
    ])
    #expect(cities.map(\.name) == ["深圳", "广州"])
    #expect(cities.map(\.visits) == [3, 1])
    #expect(cities.first?.cinemas.map(\.visits) == [2, 1])
    #expect(cities.first?.cinemas.first?.lastDate == "2026.12.01")
    #expect(ViewingCity.grouped([]).isEmpty)
}
