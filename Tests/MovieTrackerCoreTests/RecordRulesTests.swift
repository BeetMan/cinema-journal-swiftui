import Foundation
import Testing
@testable import MovieTrackerCore

@Test func normalizeDateMatchesWeb() {
    #expect(normalizeDate("2026.7.4") == "2026.07.04")
    #expect(normalizeDate(" 2026.12.20 ") == "2026.12.20")
    #expect(normalizeDate("2026.7.?") == "2026.07.?")
    #expect(normalizeDate("2026.07.？") == "2026.07.?")
    #expect(normalizeDate("2026-07-04") == "2026-07-04")
    #expect(normalizeDate("26.7.4") == "26.7.4")
    #expect(normalizeDate("2026.123.4") == "2026.123.4")
}

@Test func rankedValuesSortsByCountThenFirstSeen() {
    #expect(rankedValues(["a", "b", "b", "c", "a", "b", ""]) == ["b", "a", "c"])
    #expect(rankedValues(["x", "y"]) == ["x", "y"])
}

@Test func regionMapPicksMostCommonRegion() {
    let records = [
        MovieRecord(title: "1", date: "2026.01.01", cinema: "A", region: "上海"),
        MovieRecord(title: "2", date: "2026.01.02", cinema: "A", region: "北京"),
        MovieRecord(title: "3", date: "2026.01.03", cinema: "A", region: "上海"),
        MovieRecord(title: "4", date: "2026.01.04", cinema: "B", region: "杭州"),
        MovieRecord(title: "5", date: "2026.01.05", cinema: "B", region: "宁波"),
        MovieRecord(title: "6", date: "2026.01.06", cinema: "", region: "深圳"),
        MovieRecord(title: "7", date: "2026.01.07", cinema: "C", region: ""),
    ]
    #expect(learnRegionMap(records) == ["A": "上海", "B": "杭州"])
}

@Test func postersToMatchSkipsExistingEntries() {
    let records = [
        MovieRecord(title: "沙丘3", date: "2026.12.20"),
        MovieRecord(title: "A", date: "2024.05.01"),
        MovieRecord(title: "沙丘3", date: "2025.03.01"),
        MovieRecord(title: "B", date: "2024.06.01"),
        MovieRecord(title: "C", date: "2020.01.01"),
    ]
    let posters: PosterEntries = [
        "A|2023": PosterEntry(match: PosterMatch(id: 1, poster: "/a.jpg", title: "A", year: 2023), updatedAt: 0),
        "B|2024": PosterEntry(match: nil, updatedAt: 0),
    ]
    #expect(postersToMatch(records: records, posters: posters) == [
        PosterJob(key: "沙丘3|2025", title: "沙丘3", year: 2025),
        PosterJob(key: "C|2020", title: "C", year: 2020),
    ])
}

@Test func tmdbSearchURLEncodesQuery() throws {
    let url = TMDBClient.searchRequestURL(apiKey: "k", title: "速度与激情 + 7 & more", year: 2015)
    #expect(url.host == "api.tmdb.org")
    #expect(url.absoluteString.contains("%2B"))
    let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    #expect(query == ["api_key": "k", "query": "速度与激情 + 7 & more", "year": "2015", "language": "zh-CN"])

    let noYear = TMDBClient.searchRequestURL(apiKey: "k", title: "x", year: nil)
    #expect(!noYear.absoluteString.contains("year="))
}

@Test func tmdbSearchParsesCandidates() throws {
    var results: [[String: Any]] = [
        ["id": 1, "title": "无海报", "poster_path": NSNull(), "release_date": ""],
        ["id": 2, "poster_path": "/b.jpg", "release_date": "2021-10-22"],
    ]
    for i in 3...10 { results.append(["id": i, "title": "T\(i)", "poster_path": "/\(i).jpg"]) }
    let data = try JSONSerialization.data(withJSONObject: ["results": results])

    let candidates = try TMDBClient.parseSearch(data, fallbackTitle: "沙丘")
    #expect(candidates.count == 8)
    #expect(candidates[0] == PosterMatch(id: 1, poster: nil, title: "无海报", year: nil))
    #expect(candidates[1] == PosterMatch(id: 2, poster: "/b.jpg", title: "沙丘", year: 2021))
    #expect(pickBestPoster(candidates)?.id == 2)
}

@Test func pickBestPosterFallsBackToFirst() {
    let noPoster = [
        PosterMatch(id: 1, poster: nil, title: "a", year: nil),
        PosterMatch(id: 2, poster: "", title: "b", year: nil),
    ]
    #expect(pickBestPoster(noPoster)?.id == 1)
    #expect(pickBestPoster([]) == nil)
}
