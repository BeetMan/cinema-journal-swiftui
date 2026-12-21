import Foundation

public let schemaVersion = 5

// MARK: - Tombstone

public struct Tombstone: Codable, Equatable, Sendable {
    public var id: String
    public var deletedAt: Int64

    public init(id: String, deletedAt: Int64) {
        self.id = id
        self.deletedAt = deletedAt
    }
}

// MARK: - Poster types

public struct PosterMatch: Codable, Equatable, Sendable {
    public var id: Int
    public var poster: String?
    public var title: String
    public var year: Int?

    public init(id: Int, poster: String?, title: String, year: Int?) {
        self.id = id; self.poster = poster; self.title = title; self.year = year
    }
}

public struct PosterEntry: Equatable, Sendable {
    /// nil = 搜过但无结果 / 用户清除；与 JSON null 对应
    public var match: PosterMatch?
    public var updatedAt: Int64

    public init(match: PosterMatch?, updatedAt: Int64) {
        self.match = match; self.updatedAt = updatedAt
    }
}

extension PosterEntry: Codable {
    enum CodingKeys: String, CodingKey { case match, updatedAt }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
        match = try c.decodeIfPresent(PosterMatch.self, forKey: .match)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(updatedAt, forKey: .updatedAt)
        if let match { try c.encode(match, forKey: .match) } else { try c.encodeNil(forKey: .match) }
    }
}

public typealias PosterEntries = [String: PosterEntry]

public func posterCacheKey(title: String, year: Int) -> String { "\(title)|\(year)" }

// MARK: - Synced API Keys (schema 5)

public struct SyncedAPIKey: Codable, Equatable, Sendable {
    public var value: String
    public var updatedAt: Int64

    public init(value: String, updatedAt: Int64) {
        self.value = value
        self.updatedAt = updatedAt
    }
}

public struct SyncedAPIKeys: Codable, Equatable, Sendable {
    public var tmdb: SyncedAPIKey?
    public var omdb: SyncedAPIKey?

    public init(tmdb: SyncedAPIKey? = nil, omdb: SyncedAPIKey? = nil) {
        self.tmdb = tmdb
        self.omdb = omdb
    }

    public var isEmpty: Bool { tmdb == nil && omdb == nil }
}

// MARK: - Snapshot / SyncPayload

public struct Snapshot: Codable, Sendable {
    public var schema: Int
    public var records: [MovieRecord]
    public var tombstones: [Tombstone]

    public init(schema: Int = 3, records: [MovieRecord] = [], tombstones: [Tombstone] = []) {
        self.schema = schema; self.records = records; self.tombstones = tombstones
    }

    public static var empty: Snapshot { .init() }
}

public struct SyncPayload: Codable, Sendable {
    public var schema: Int
    public var records: [MovieRecord]
    public var tombstones: [Tombstone]
    public var posters: PosterEntries
    public var cinemaCorrections: CinemaCorrections {
        didSet { schema = Self.requiredSchema(cinemaCorrections: cinemaCorrections, apiKeys: apiKeys) }
    }
    public var apiKeys: SyncedAPIKeys? {
        didSet { schema = Self.requiredSchema(cinemaCorrections: cinemaCorrections, apiKeys: apiKeys) }
    }

    public static func requiredSchema(cinemaCorrections: CinemaCorrections, apiKeys: SyncedAPIKeys?) -> Int {
        if let apiKeys, !apiKeys.isEmpty { return 5 }
        if !cinemaCorrections.isEmpty { return 4 }
        return 3
    }

    public init(
        schema: Int = 3,
        records: [MovieRecord] = [],
        tombstones: [Tombstone] = [],
        posters: PosterEntries = [:],
        cinemaCorrections: CinemaCorrections = [:],
        apiKeys: SyncedAPIKeys? = nil
    ) {
        self.records = records
        self.tombstones = tombstones
        self.posters = posters
        self.cinemaCorrections = cinemaCorrections
        let normalizedKeys = (apiKeys?.isEmpty == false) ? apiKeys : nil
        self.apiKeys = normalizedKeys
        self.schema = max(schema, Self.requiredSchema(cinemaCorrections: cinemaCorrections, apiKeys: normalizedKeys))
    }

    public static var empty: SyncPayload { .init() }
}

extension SyncPayload {
    enum CodingKeys: String, CodingKey {
        case schema, records, tombstones, posters, cinemaCorrections, apiKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 3
        records = try c.decode([MovieRecord].self, forKey: .records)
        tombstones = try c.decodeIfPresent([Tombstone].self, forKey: .tombstones) ?? []
        cinemaCorrections = try c.decodeIfPresent(CinemaCorrections.self, forKey: .cinemaCorrections) ?? [:]
        posters = try c.decodeIfPresent(PosterEntries.self, forKey: .posters) ?? [:]
        let decodedKeys = try c.decodeIfPresent(SyncedAPIKeys.self, forKey: .apiKeys)
        apiKeys = (decodedKeys?.isEmpty == false) ? decodedKeys : nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schema, forKey: .schema)
        try c.encode(records, forKey: .records)
        try c.encode(tombstones, forKey: .tombstones)
        try c.encode(posters, forKey: .posters)
        try c.encode(cinemaCorrections, forKey: .cinemaCorrections)
        if let apiKeys, !apiKeys.isEmpty {
            try c.encode(apiKeys, forKey: .apiKeys)
        }
    }
}

// MARK: - Parse helpers

public enum SyncError: Error {
    case invalidFormat
    case schemaTooNew(Int)
    case decryptFailed
}

public func parseSyncPayload(_ data: Data) throws -> SyncPayload {
    let decoder = JSONDecoder()
    if let payload = try? decoder.decode(SyncPayload.self, from: data) {
        if payload.schema > schemaVersion { throw SyncError.schemaTooNew(payload.schema) }
        return payload
    }
    if let records = try? decoder.decode([MovieRecord].self, from: data) {
        return SyncPayload(records: records)
    }
    throw SyncError.invalidFormat
}

// MARK: - Fingerprint

public func snapshotKey(_ s: Snapshot) -> String {
    let recs = s.records.map { "\($0.id)=\($0.updatedAt)" }.sorted().joined(separator: ",")
    let tombs = s.tombstones.map { "\($0.id)~\($0.deletedAt)" }.sorted().joined(separator: ",")
    return recs + "|" + tombs
}

public func syncPayloadKey(_ p: SyncPayload) -> String {
    let locations = p.cinemaCorrections.map { "\($0.key)=\($0.value.updatedAt)" }.sorted().joined(separator: ",")
    // 自动匹配从空结果变为命中时，时间仍是 0。
    let posters = p.posters.map { key, entry in
        "\(key)=\(entry.updatedAt)" + (entry.match == nil ? "?" : "")
    }.sorted().joined(separator: ",")
    var keySlots: [String] = []
    if let tmdb = p.apiKeys?.tmdb { keySlots.append("tmdb=\(tmdb.updatedAt):\(tmdb.value)") }
    if let omdb = p.apiKeys?.omdb { keySlots.append("omdb=\(omdb.updatedAt):\(omdb.value)") }
    let apiKeysKey = keySlots.joined(separator: ",")
    return snapshotKey(Snapshot(schema: p.schema, records: p.records, tombstones: p.tombstones))
        + "#" + posters + "#" + locations + "#" + apiKeysKey
}
