import Foundation
import Testing
@testable import MovieTrackerCore

@Test func tmdbDetailsURLAsksForCredits() {
    let url = TMDBClient.detailsRequestURL(apiKey: "k", id: 157336).absoluteString
    #expect(url.hasPrefix("https://api.tmdb.org/3/movie/157336?"))
    #expect(url.contains("language=zh-CN"))
    #expect(url.contains("append_to_response=credits"))
}

@Test func tmdbDetailsParsesInfoAndCredits() throws {
    let json = """
    {"id":157336,"title":"\\u200b星际穿越","original_title":"Interstellar","overview":" 近未来的地球… ",
     "tagline":"","release_date":"2014-11-05","runtime":169,
     "genres":[{"id":12,"name":"冒险"},{"id":18,"name":"剧情"}],
     "production_countries":[{"iso_3166_1":"GB","name":"United Kingdom"},{"iso_3166_1":"US","name":"United States of America"}],
     "vote_average":8.466,"vote_count":37000,"imdb_id":"tt0816692",
     "credits":{"cast":[{"name":"Anne Hathaway","order":1},{"name":"Matthew McConaughey","order":0}],
                "crew":[{"name":"Hans Zimmer","job":"Original Music Composer"},{"name":"Christopher Nolan","job":"Director"},
                        {"name":"Christopher Nolan","job":"Director"}]}}
    """
    let info = try TMDBClient.parseDetails(Data(json.utf8))
    #expect(info.title == "星际穿越")
    #expect(info.overview == "近未来的地球…")
    #expect(info.runtime == 169)
    #expect(info.genres == ["冒险", "剧情"])
    #expect(info.countries == ["GB", "US"])
    #expect(info.imdbID == "tt0816692")
    #expect(info.directors == ["Christopher Nolan"])
    #expect(info.cast == ["Matthew McConaughey", "Anne Hathaway"])
    #expect(info.releaseYear == 2014)
}

@Test func tmdbDetailsToleratesMissingFields() throws {
    let info = try TMDBClient.parseDetails(Data(#"{"id":1,"runtime":0,"vote_average":0,"vote_count":0,"imdb_id":""}"#.utf8))
    #expect(info.runtime == nil)
    #expect(info.voteAverage == nil)
    #expect(info.imdbID == nil)
    #expect(info.directors.isEmpty)
}

@Test func omdbParsesRatings() throws {
    let json = """
    {"Title":"Interstellar","imdbRating":"8.7","imdbVotes":"2,300,000","Metascore":"74",
     "Ratings":[{"Source":"Internet Movie Database","Value":"8.7/10"},{"Source":"Rotten Tomatoes","Value":"73%"},
                {"Source":"Metacritic","Value":"74/100"}],"Response":"True"}
    """
    let parsed = try OMDbClient.parse(Data(json.utf8))
    #expect(parsed.error == nil)
    #expect(parsed.ratings == ExternalRatings(imdb: "8.7", imdbVotes: "2,300,000", rottenTomatoes: "73%", metacritic: "74"))
}

@Test func omdbTreatsNAAsMissingAndReportsKeyErrors() throws {
    let partial = try OMDbClient.parse(Data(#"{"imdbRating":"N/A","Metascore":"N/A","Ratings":[],"Response":"True"}"#.utf8))
    #expect(partial.ratings?.isEmpty == true)
    let badKey = try OMDbClient.parse(Data(#"{"Response":"False","Error":"Invalid API key!"}"#.utf8))
    #expect(badKey.error == .invalidAPIKey)
    let limit = try OMDbClient.parse(Data(#"{"Response":"False","Error":"Request limit reached!"}"#.utf8))
    #expect(limit.error == .limitReached)
    let missing = try OMDbClient.parse(Data(#"{"Response":"False","Error":"Incorrect IMDb ID."}"#.utf8))
    #expect(missing.error == nil)
    #expect(missing.ratings?.isEmpty == true)
}

@Test func doubanLinkSearchesByIMDbIDFirst() {
    #expect(FilmLinks.douban(imdbID: "tt0816692", title: "星际穿越").absoluteString
        == "https://search.douban.com/movie/subject_search?search_text=tt0816692&cat=1002")
    #expect(FilmLinks.douban(imdbID: nil, title: "情书").absoluteString.contains("search_text=%E6%83%85%E4%B9%A6"))
    #expect(FilmLinks.imdb("tt0816692").absoluteString == "https://www.imdb.com/title/tt0816692/")
}
