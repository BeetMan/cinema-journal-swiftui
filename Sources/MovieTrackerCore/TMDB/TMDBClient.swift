import Foundation

public struct TMDBMovie: Codable, Identifiable, Sendable {
    public let id: Int
    public let title: String
    public let originalTitle: String
    public let releaseDate: String?
    public let posterPath: String?

    enum CodingKeys: String, CodingKey {
        case id, title
        case originalTitle = "original_title"
        case releaseDate   = "release_date"
        case posterPath    = "poster_path"
    }

    public var releaseYear: Int? {
        guard let d = releaseDate, d.count >= 4 else { return nil }
        return Int(d.prefix(4))
    }
}

public enum TMDBError: Error {
    case invalidAPIKey
    case networkError(Error)
    case decodingError(Error)
}

public struct TMDBClient: Sendable {
    private let apiKey: String
    private let language: String

    public init(apiKey: String, language: String = "zh-CN") {
        self.apiKey = apiKey
        self.language = language
    }

    // MARK: - Search

    public func search(query: String, year: Int? = nil) async throws -> [TMDBMovie] {
        var items: [URLQueryItem] = [
            .init(name: "api_key", value: apiKey),
            .init(name: "query", value: query),
            .init(name: "language", value: language),
        ]
        if let year { items.append(.init(name: "year", value: "\(year)")) }

        var comps = URLComponents(string: "https://api.themoviedb.org/3/search/movie")!
        comps.queryItems = items
        guard let url = comps.url else { throw TMDBError.invalidAPIKey }

        let (data, response) = try await URLSession.shared.data(from: url)
        if (response as? HTTPURLResponse)?.statusCode == 401 { throw TMDBError.invalidAPIKey }

        struct SearchResponse: Decodable { let results: [TMDBMovie] }
        return try JSONDecoder().decode(SearchResponse.self, from: data).results
    }

    // MARK: - Poster URL

    public func posterURL(path: String, size: PosterSize = .w342) -> URL {
        URL(string: "https://image.tmdb.org/t/p/\(size.rawValue)\(path)")!
    }

    public enum PosterSize: String {
        case w185, w342, w500, w780, original
    }
}
