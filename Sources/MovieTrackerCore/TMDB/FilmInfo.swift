import Foundation

/// TMDB 的影片资料：详情页的评分、片长、类型、导演、主演、简介。只缓存在本机，不进同步数据
public struct FilmInfo: Codable, Equatable, Sendable {
    public var tmdbID: Int
    public var title: String
    public var originalTitle: String
    public var overview: String
    public var tagline: String
    /// "2014-11-05"
    public var releaseDate: String
    /// 分钟
    public var runtime: Int?
    public var genres: [String]
    /// 制片国家/地区代码（ISO 3166-1），显示时再翻成中文
    public var countries: [String]
    /// 0–10；评分人数太少时 TMDB 给的分没有参考价值，由界面决定显不显示
    public var voteAverage: Double?
    public var voteCount: Int
    public var imdbID: String?
    public var directors: [String]
    /// 前几位主演
    public var cast: [String]

    public init(
        tmdbID: Int, title: String, originalTitle: String = "", overview: String = "", tagline: String = "",
        releaseDate: String = "", runtime: Int? = nil, genres: [String] = [], countries: [String] = [],
        voteAverage: Double? = nil, voteCount: Int = 0, imdbID: String? = nil,
        directors: [String] = [], cast: [String] = []
    ) {
        self.tmdbID = tmdbID; self.title = title; self.originalTitle = originalTitle
        self.overview = overview; self.tagline = tagline; self.releaseDate = releaseDate
        self.runtime = runtime; self.genres = genres; self.countries = countries
        self.voteAverage = voteAverage; self.voteCount = voteCount; self.imdbID = imdbID
        self.directors = directors; self.cast = cast
    }

    public var releaseYear: Int? { releaseDate.count >= 4 ? Int(releaseDate.prefix(4)) : nil }
}

/// 换海报时的候选：比 PosterMatch 多原名和简介，方便认出是哪一部
public struct TMDBCandidate: Identifiable, Equatable, Sendable {
    public let match: PosterMatch
    public let originalTitle: String
    public let overview: String

    public var id: Int { match.id }
}

extension TMDBClient {
    static func detailsRequestURL(apiKey: String, id: Int) -> URL {
        var comps = URLComponents(string: "https://api.tmdb.org/3/movie/\(id)")!
        comps.queryItems = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "language", value: "zh-CN"),
            URLQueryItem(name: "append_to_response", value: "credits"),
        ]
        return comps.url!
    }

    /// 影片详情 + 演职员（一次请求）
    public func details(id: Int) async throws -> FilmInfo {
        let (data, response) = try await session.data(from: Self.detailsRequestURL(apiKey: apiKey, id: id))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TMDBError.invalidAPIKey }
        guard (200..<300).contains(status) else { throw TMDBError.http(status) }
        return try Self.parseDetails(data)
    }

    static func parseDetails(_ data: Data) throws -> FilmInfo {
        struct Named: Decodable { let name: String? }
        struct Country: Decodable { let iso_3166_1: String? }
        struct Person: Decodable {
            let name: String?
            let job: String?
            let order: Int?
        }
        struct Credits: Decodable {
            let cast: [Person]?
            let crew: [Person]?
        }
        struct Response: Decodable {
            let id: Int
            let title: String?
            let original_title: String?
            let overview: String?
            let tagline: String?
            let release_date: String?
            let runtime: Int?
            let genres: [Named]?
            let production_countries: [Country]?
            let vote_average: Double?
            let vote_count: Int?
            let imdb_id: String?
            let credits: Credits?
        }
        let r = try JSONDecoder().decode(Response.self, from: data)
        let cast = (r.credits?.cast ?? [])
            .sorted { ($0.order ?? .max) < ($1.order ?? .max) }
            .compactMap(\.name)
        var directors: [String] = []
        for p in r.credits?.crew ?? [] where p.job == "Director" {
            if let name = p.name, !directors.contains(name) { directors.append(name) }
        }
        return FilmInfo(
            tmdbID: r.id,
            title: cleanedName(r.title ?? ""),
            originalTitle: r.original_title ?? "",
            overview: (r.overview ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            tagline: (r.tagline ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            releaseDate: r.release_date ?? "",
            runtime: (r.runtime ?? 0) > 0 ? r.runtime : nil,
            genres: (r.genres ?? []).compactMap(\.name),
            countries: (r.production_countries ?? []).compactMap(\.iso_3166_1),
            voteAverage: (r.vote_count ?? 0) > 0 ? r.vote_average : nil,
            voteCount: r.vote_count ?? 0,
            imdbID: r.imdb_id.flatMap { $0.hasPrefix("tt") ? $0 : nil },
            directors: directors,
            cast: Array(cast.prefix(6))
        )
    }

    /// 换海报用的搜索：不限年份时重映的老片也能找到
    public func candidates(query: String, year: Int?) async throws -> [TMDBCandidate] {
        let (data, response) = try await session.data(from: Self.searchRequestURL(apiKey: apiKey, title: query, year: year))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TMDBError.invalidAPIKey }
        guard (200..<300).contains(status) else { throw TMDBError.http(status) }
        return try Self.parseCandidates(data, fallbackTitle: query, limit: 20)
    }

    static func parseCandidates(_ data: Data, fallbackTitle: String, limit: Int) throws -> [TMDBCandidate] {
        struct Response: Decodable {
            let results: [Result]?
        }
        struct Result: Decodable {
            let id: Int
            let title: String?
            let original_title: String?
            let overview: String?
            let poster_path: String?
            let release_date: String?
        }
        let results = try JSONDecoder().decode(Response.self, from: data).results ?? []
        return results.prefix(limit).map { r in
            TMDBCandidate(
                match: PosterMatch(
                    id: r.id,
                    poster: r.poster_path,
                    title: r.title ?? fallbackTitle,
                    year: r.release_date.flatMap { $0.isEmpty ? nil : Int($0.prefix(4)) }
                ),
                originalTitle: r.original_title ?? "",
                overview: r.overview ?? ""
            )
        }
    }
}

// MARK: - IMDb 等评分（OMDb）

/// IMDb、烂番茄、Metacritic 的评分，来自 OMDb（要另外申请免费的 Key）
public struct ExternalRatings: Codable, Equatable, Sendable {
    /// "8.6"
    public var imdb: String?
    /// "2,912,345"
    public var imdbVotes: String?
    /// "93%"
    public var rottenTomatoes: String?
    /// "82"
    public var metacritic: String?

    public init(imdb: String? = nil, imdbVotes: String? = nil, rottenTomatoes: String? = nil, metacritic: String? = nil) {
        self.imdb = imdb; self.imdbVotes = imdbVotes; self.rottenTomatoes = rottenTomatoes; self.metacritic = metacritic
    }

    public var isEmpty: Bool { imdb == nil && rottenTomatoes == nil && metacritic == nil }
}

public enum OMDbError: LocalizedError, Equatable {
    case invalidAPIKey
    case limitReached
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidAPIKey: "OMDb Key 无效，请检查后重新填写"
        case .limitReached: "OMDb 今天的请求次数用完了"
        case .http(let status): "OMDb 请求失败（HTTP \(status)）"
        }
    }
}

public struct OMDbClient: Sendable {
    private let apiKey: String
    private let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    static func requestURL(apiKey: String, imdbID: String) -> URL {
        var comps = URLComponents(string: "https://www.omdbapi.com/")!
        comps.queryItems = [URLQueryItem(name: "i", value: imdbID), URLQueryItem(name: "apikey", value: apiKey)]
        return comps.url!
    }

    public func ratings(imdbID: String) async throws -> ExternalRatings {
        let (data, response) = try await session.data(from: Self.requestURL(apiKey: apiKey, imdbID: imdbID))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = try? Self.parse(data)
        if let error = parsed?.error { throw error }
        guard (200..<300).contains(status), let ratings = parsed?.ratings else {
            throw status == 401 ? OMDbError.invalidAPIKey : OMDbError.http(status)
        }
        return ratings
    }

    /// 找不到影片时返回空评分（不算错误）；Key 无效、次数用完时返回对应错误
    static func parse(_ data: Data) throws -> (ratings: ExternalRatings?, error: OMDbError?) {
        struct Rating: Decodable {
            let Source: String
            let Value: String
        }
        struct Response: Decodable {
            let Response: String?
            let Error: String?
            let imdbRating: String?
            let imdbVotes: String?
            let Metascore: String?
            let Ratings: [Rating]?
        }
        let r = try JSONDecoder().decode(Response.self, from: data)
        if r.Response == "False" {
            let message = (r.Error ?? "").lowercased()
            if message.contains("api key") { return (nil, .invalidAPIKey) }
            if message.contains("limit") { return (nil, .limitReached) }
            return (ExternalRatings(), nil)
        }
        func value(_ s: String?) -> String? {
            guard let s, !s.isEmpty, s != "N/A" else { return nil }
            return s
        }
        let sources = Dictionary((r.Ratings ?? []).map { ($0.Source, $0.Value) }, uniquingKeysWith: { a, _ in a })
        let metacritic = value(r.Metascore)
            ?? value(sources["Metacritic"]).map { String($0.split(separator: "/")[0]) }
        return (ExternalRatings(
            imdb: value(r.imdbRating),
            imdbVotes: value(r.imdbVotes),
            rottenTomatoes: value(sources["Rotten Tomatoes"]),
            metacritic: metacritic
        ), nil)
    }
}

// MARK: - 跳转

public enum FilmLinks {
    /// 豆瓣没有开放接口：用 IMDb 编号搜（结果通常只有这一部），没有编号时按片名搜
    public static func douban(imdbID: String?, title: String) -> URL {
        var comps = URLComponents(string: "https://search.douban.com/movie/subject_search")!
        comps.queryItems = [
            URLQueryItem(name: "search_text", value: imdbID ?? title),
            URLQueryItem(name: "cat", value: "1002"),
        ]
        return comps.url!
    }

    public static func imdb(_ imdbID: String) -> URL {
        URL(string: "https://www.imdb.com/title/\(imdbID)/")!
    }

    public static func tmdb(_ id: Int) -> URL {
        URL(string: "https://www.themoviedb.org/movie/\(id)?language=zh-CN")!
    }
}
