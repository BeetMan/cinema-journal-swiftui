import Foundation

public let schemaVersion = 4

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
        didSet { if !cinemaCorrections.isEmpty { schema = schemaVersion } }
    }

    public init(schema: Int = 3, records: [MovieRecord] = [], tombstones: [Tombstone] = [], posters: PosterEntries = [:], cinemaCorrections: CinemaCorrections = [:]) {
        self.schema = schema; self.records = records; self.tombstones = tombstones; self.posters = posters
        self.cinemaCorrections = cinemaCorrections
        if !cinemaCorrections.isEmpty { self.schema = schemaVersion }
    }

    public static var empty: SyncPayload { .init() }
}

extension SyncPayload {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schema = try c.decodeIfPresent(Int.self, forKey: .schema) ?? 3
        records = try c.decode([MovieRecord].self, forKey: .records)
        tombstones = try c.decodeIfPresent([Tombstone].self, forKey: .tombstones) ?? []
        cinemaCorrections = try c.decodeIfPresent(CinemaCorrections.self, forKey: .cinemaCorrections) ?? [:]
        posters = try c.decodeIfPresent(PosterEntries.self, forKey: .posters) ?? [:]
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
    return snapshotKey(Snapshot(schema: p.schema, records: p.records, tombstones: p.tombstones))
        + "#" + posters + "#" + locations
}
