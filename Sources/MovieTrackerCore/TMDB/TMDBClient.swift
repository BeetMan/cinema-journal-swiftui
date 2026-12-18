import Foundation

public enum TMDBError: LocalizedError, Equatable {
    case invalidAPIKey
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidAPIKey: "TMDB Key 无效，请检查后重新填写"
        case .http(let status): "TMDB 请求失败（HTTP \(status)）"
        }
    }
}

/// TMDB 影片搜索，与网页版 src/lib/tmdb.ts 的 searchMovie 一致（同样直连 api.tmdb.org）
public struct TMDBClient: Sendable {
    static let searchURL = URL(string: "https://api.tmdb.org/3/search/movie")!

    let apiKey: String
    let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    /// 按片名（和年份）搜索，最多返回 8 个候选
    public func search(title: String, year: Int?) async throws -> [PosterMatch] {
        let url = Self.searchRequestURL(apiKey: apiKey, title: title, year: year)
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TMDBError.invalidAPIKey }
        guard (200..<300).contains(status) else { throw TMDBError.http(status) }
        return try Self.parseSearch(data, fallbackTitle: title)
    }

    /// 检查 Key：请求一次配置接口，Key 无效时抛 invalidAPIKey
    public func checkKey() async throws {
        let (_, response) = try await session.data(from: Self.configurationRequestURL(apiKey: apiKey))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw TMDBError.invalidAPIKey }
        guard (200..<300).contains(status) else { throw TMDBError.http(status) }
    }

    static func configurationRequestURL(apiKey: String) -> URL {
        var comps = URLComponents(string: "https://api.tmdb.org/3/configuration")!
        comps.queryItems = [URLQueryItem(name: "api_key", value: apiKey)]
        return comps.url!
    }

    static func searchRequestURL(apiKey: String, title: String, year: Int?) -> URL {
        var comps = URLComponents(url: searchURL, resolvingAgainstBaseURL: false)!
        var items = [
            URLQueryItem(name: "api_key", value: apiKey),
            URLQueryItem(name: "query", value: title),
        ]
        if let year { items.append(URLQueryItem(name: "year", value: String(year))) }
        items.append(URLQueryItem(name: "language", value: "zh-CN"))
        comps.queryItems = items
        // URLComponents 不转义「+」，服务器会把它当成空格
        comps.percentEncodedQuery = comps.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return comps.url!
    }

    static func parseSearch(_ data: Data, fallbackTitle: String) throws -> [PosterMatch] {
        struct Response: Decodable {
            let results: [Result]?
        }
        struct Result: Decodable {
            let id: Int
            let title: String?
            let poster_path: String?
            let release_date: String?
        }
        let results = try JSONDecoder().decode(Response.self, from: data).results ?? []
        return results.prefix(8).map { r in
            PosterMatch(
                id: r.id,
                poster: r.poster_path,
                title: r.title ?? fallbackTitle,
                year: r.release_date.flatMap { $0.isEmpty ? nil : Int($0.prefix(4)) }
            )
        }
    }
}

/// 自动匹配取第一个有海报的候选，都没有海报就取第一个（与网页版 pickBest 一致）
public func pickBestPoster(_ candidates: [PosterMatch]) -> PosterMatch? {
    candidates.first { !($0.poster ?? "").isEmpty } ?? candidates.first
}
