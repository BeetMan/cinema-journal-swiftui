import Foundation
import Testing
@testable import MovieTrackerCore

@Test func localStoreFirstLaunchAndRoundTrip() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = LocalStore(directory: dir)
    #expect(try store.load().records.isEmpty)
    let saved = SyncPayload(records: [MovieRecord(title: "花样年华", date: "2026.12.19")])
    try store.save(saved)
    #expect(try store.load().records == saved.records)
}

@Test(arguments: ["{", "{}", #"{"schema":99,"records":[]}"#])
func unreadableSnapshotIsPreserved(json: String) throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = LocalStore(directory: dir)
    let url = dir.appendingPathComponent("snapshot.json")
    let bytes = Data(json.utf8)
    try bytes.write(to: url)
    #expect(throws: SyncError.self) { try store.load() }
    #expect(try Data(contentsOf: url) == bytes)
}

@Test func localWriteFailureIsReported() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = LocalStore(directory: dir)
    try FileManager.default.removeItem(at: dir)
    #expect(throws: CocoaError.self) { try store.save(.empty) }
}

@Test func localKeyDatesRestoreValuesFromKeychainOnly() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = LocalStore(directory: dir)
    let keys = SyncedAPIKeys(
        tmdb: SyncedAPIKey(value: "tmdb-secret", updatedAt: 123),
        omdb: SyncedAPIKey(value: "", updatedAt: 456)
    )
    try store.save(SyncPayload(apiKeys: keys))
    let bytes = try Data(contentsOf: dir.appendingPathComponent("snapshot.json"))
    #expect(!String(decoding: bytes, as: UTF8.self).contains("tmdb-secret"))
    let restored = try store.load(syncAPIKeys: true, tmdbKey: "tmdb-secret")
    #expect(restored.apiKeys == keys)
    #expect(restored.schema == 5)
    let missingKey = try store.load(syncAPIKeys: true)
    #expect(missingKey.apiKeys?.tmdb == nil)
    #expect(missingKey.apiKeys?.omdb == keys.omdb)
    let disabled = try store.load(tmdbKey: "tmdb-secret")
    #expect(disabled.apiKeys == nil)
    #expect(disabled.schema == 3)
    try store.save(disabled)
    let enabled = try store.load(syncAPIKeys: true, tmdbKey: "new", omdbKey: "local")
    #expect(enabled.apiKeys?.tmdb == SyncedAPIKey(value: "new", updatedAt: 0))
    #expect(enabled.apiKeys?.omdb == SyncedAPIKey(value: "local", updatedAt: 0))
}

@Test func switchingAccountDropsPreviousKeysAndDeletionTimes() {
    var local = SyncPayload(apiKeys: SyncedAPIKeys(
        tmdb: SyncedAPIKey(value: "old", updatedAt: 500),
        omdb: SyncedAPIKey(value: "", updatedAt: 500)
    ))
    local.seedAPIKeys(tmdb: "current", omdb: "")
    #expect(local.apiKeys?.tmdb == SyncedAPIKey(value: "current", updatedAt: 0))
    #expect(local.apiKeys?.omdb == nil)
    let remote = SyncPayload(apiKeys: SyncedAPIKeys(
        tmdb: SyncedAPIKey(value: "remote", updatedAt: 0),
        omdb: SyncedAPIKey(value: "remote", updatedAt: 100)
    ))
    #expect(mergeSyncPayloads(remote, local).apiKeys == remote.apiKeys)
    local.seedAPIKeys(tmdb: "", omdb: "")
    #expect(local.apiKeys == nil)
    #expect(local.schema == 3)
}
