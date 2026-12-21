import Foundation

public final class LocalStore: @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "app.yingjian.localstore", attributes: .concurrent)

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("snapshot.json")
    }

    public func load(syncAPIKeys: Bool = false, tmdbKey: String = "", omdbKey: String = "") throws -> SyncPayload {
        try queue.sync {
            let data: Data
            do {
                data = try Data(contentsOf: fileURL)
            } catch CocoaError.fileReadNoSuchFile {
                var empty = SyncPayload.empty
                if syncAPIKeys { empty.seedAPIKeys(tmdb: tmdbKey, omdb: omdbKey) }
                return empty
            }
            let snapshot: LocalSnapshot
            do {
                snapshot = try JSONDecoder().decode(LocalSnapshot.self, from: data)
            } catch {
                throw SyncError.invalidFormat
            }
            var payload = snapshot.payload
            if payload.schema > schemaVersion { throw SyncError.schemaTooNew(payload.schema) }
            payload.apiKeys = nil
            if syncAPIKeys {
                payload.seedAPIKeys(tmdb: tmdbKey, omdb: omdbKey)
                var keys = payload.apiKeys ?? SyncedAPIKeys()
                keys.tmdb = snapshot.tmdb?.restore(keys.tmdb) ?? keys.tmdb
                keys.omdb = snapshot.omdb?.restore(keys.omdb) ?? keys.omdb
                payload.apiKeys = keys.isEmpty ? nil : keys
            }
            return payload
        }
    }

    public func save(_ payload: SyncPayload) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(LocalSnapshot(payload))
        try queue.sync(flags: .barrier) {
            try data.write(to: fileURL, options: .atomic)
        }
    }
}

extension LocalStore {
    /// App 默认存储路径：ApplicationSupport/YingJian/snapshot.json
    public static var appDefault: LocalStore {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("YingJian")
        return LocalStore(directory: dir)
    }
}

extension SyncPayload {
    /// 新开启同步或切换账号时，只带本机现有的 Key，远端同名项优先。
    public mutating func seedAPIKeys(tmdb: String, omdb: String) {
        let keys = SyncedAPIKeys(
            tmdb: tmdb.isEmpty ? nil : SyncedAPIKey(value: tmdb, updatedAt: 0),
            omdb: omdb.isEmpty ? nil : SyncedAPIKey(value: omdb, updatedAt: 0)
        )
        apiKeys = keys.isEmpty ? nil : keys
    }
}

/// 本机只记修改时间与显式清空，钥匙串中缺失的 Key 不等于用户主动清空。
private struct LocalSnapshot: Codable {
    struct KeyUpdate: Codable {
        let updatedAt: Int64
        let cleared: Bool

        init(_ key: SyncedAPIKey) {
            updatedAt = key.updatedAt
            cleared = key.value.isEmpty
        }

        func restore(_ seed: SyncedAPIKey?) -> SyncedAPIKey? {
            if let seed {
                return cleared ? seed : SyncedAPIKey(value: seed.value, updatedAt: updatedAt)
            }
            return cleared ? SyncedAPIKey(value: "", updatedAt: updatedAt) : nil
        }
    }

    let payload: SyncPayload
    let tmdb: KeyUpdate?
    let omdb: KeyUpdate?

    init(_ payload: SyncPayload) {
        self.payload = payload
        tmdb = payload.apiKeys?.tmdb.map(KeyUpdate.init)
        omdb = payload.apiKeys?.omdb.map(KeyUpdate.init)
    }

    enum CodingKeys: CodingKey { case localTMDB, localOMDb }

    init(from decoder: Decoder) throws {
        if let records = try? decoder.singleValueContainer().decode([MovieRecord].self) {
            payload = SyncPayload(records: records)
            tmdb = nil
            omdb = nil
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        payload = try SyncPayload(from: decoder)
        tmdb = try container.decodeIfPresent(KeyUpdate.self, forKey: .localTMDB)
        omdb = try container.decodeIfPresent(KeyUpdate.self, forKey: .localOMDb)
    }

    func encode(to encoder: Encoder) throws {
        var local = payload
        local.apiKeys = nil
        try local.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(tmdb, forKey: .localTMDB)
        try container.encodeIfPresent(omdb, forKey: .localOMDb)
    }
}
