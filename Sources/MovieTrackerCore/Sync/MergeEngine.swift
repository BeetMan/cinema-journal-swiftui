import Foundation

// MARK: - mergeSnapshots

/// 合并两份快照（满足交换律，各设备合并结果一致）。
/// 同一 id 取 updatedAt 最新的版本；deletedAt >= updatedAt 时视为已删除。
public func mergeSnapshots(_ a: Snapshot, _ b: Snapshot) -> Snapshot {
    var recs: [String: MovieRecord] = [:]
    for r in a.records + b.records {
        recs[r.id] = recs[r.id].map { newer($0, r) } ?? r
    }
    var dead: [String: Int64] = [:]
    for t in a.tombstones + b.tombstones {
        dead[t.id] = max(dead[t.id] ?? 0, t.deletedAt)
    }
    var records: [MovieRecord] = []
    for r in recs.values {
        if let d = dead[r.id], d >= r.updatedAt { continue }
        dead.removeValue(forKey: r.id)
        records.append(r)
    }
    let tombstones = dead.map { Tombstone(id: $0.key, deletedAt: $0.value) }
    return Snapshot(schema: schemaVersion, records: records, tombstones: tombstones)
}

/// 合并两份同步内容（记录部分满足交换律；海报部分时间相同时 a 胜）。
public func mergeSyncPayloads(_ a: SyncPayload, _ b: SyncPayload) -> SyncPayload {
    let merged = mergeSnapshots(
        Snapshot(schema: a.schema, records: a.records, tombstones: a.tombstones),
        Snapshot(schema: b.schema, records: b.records, tombstones: b.tombstones)
    )
    return SyncPayload(
        schema: 3,
        records: merged.records,
        tombstones: merged.tombstones,
        posters: mergePosterEntries(a.posters, b.posters),
        cinemaCorrections: mergeCorrections(a.cinemaCorrections, b.cinemaCorrections),
        apiKeys: mergeSyncedAPIKeys(a.apiKeys, b.apiKeys)
    )
}

/// 同步 API Key 合并：updatedAt 大的一方胜；相同时非空 value 胜（a 优先）。
public func mergeSyncedAPIKeys(_ a: SyncedAPIKeys?, _ b: SyncedAPIKeys?) -> SyncedAPIKeys? {
    func pick(_ x: SyncedAPIKey?, _ y: SyncedAPIKey?) -> SyncedAPIKey? {
        guard let x else { return y }
        guard let y else { return x }
        if x.updatedAt != y.updatedAt { return x.updatedAt > y.updatedAt ? x : y }
        if x.value.isEmpty != y.value.isEmpty { return x.value.isEmpty ? y : x }
        return x
    }
    let merged = SyncedAPIKeys(tmdb: pick(a?.tmdb, b?.tmdb), omdb: pick(a?.omdb, b?.omdb))
    return merged.isEmpty ? nil : merged
}

/// 海报合并：updatedAt 大的一方胜；相同时 match 非 nil 的一方胜（a 优先）。
public func mergePosterEntries(_ a: PosterEntries, _ b: PosterEntries) -> PosterEntries {
    var out = b
    for (k, ea) in a {
        guard let eb = out[k] else { out[k] = ea; continue }
        if ea.updatedAt > eb.updatedAt { out[k] = ea }
        else if ea.updatedAt == eb.updatedAt && ea.match != nil { out[k] = ea }
    }
    return out
}

// MARK: - 记录时间戳修改

/// 对比修改前后，给有变化的记录打上新时间戳；消失的记录写入删除标记。
public func stampChanges(prev: Snapshot, next: [MovieRecord], now: Int64) -> Snapshot {
    let before = Dictionary(uniqueKeysWithValues: prev.records.map { ($0.id, $0) })
    let nextIds = Set(next.map(\.id))
    let records = next.map { r -> MovieRecord in
        guard before[r.id] == r else { var m = r; m.updatedAt = now; return m }
        return r
    }
    var tombstones = prev.tombstones.filter { !nextIds.contains($0.id) }
    for r in prev.records where !nextIds.contains(r.id) {
        tombstones.append(Tombstone(id: r.id, deletedAt: now))
    }
    return Snapshot(schema: schemaVersion, records: records, tombstones: tombstones)
}

// MARK: - Private

private func newer(_ a: MovieRecord, _ b: MovieRecord) -> MovieRecord {
    guard a.updatedAt == b.updatedAt else { return a.updatedAt > b.updatedAt ? a : b }
    let enc = JSONEncoder()
    let da = (try? enc.encode(a)) ?? Data()
    let db = (try? enc.encode(b)) ?? Data()
    return da.lexicographicallyPrecedes(db) ? b : a
}
