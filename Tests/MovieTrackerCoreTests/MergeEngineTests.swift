import Foundation
import Testing
@testable import MovieTrackerCore

struct MergeEngineTests {

    // MARK: - mergeSnapshots

    @Test func mergeEmptySnapshots() {
        let result = mergeSnapshots(.empty, .empty)
        #expect(result.records.isEmpty)
        #expect(result.tombstones.isEmpty)
    }

    @Test func mergeDisjointRecords() {
        let a = Snapshot(records: [makeRecord("1", updatedAt: 100)])
        let b = Snapshot(records: [makeRecord("2", updatedAt: 200)])
        let result = mergeSnapshots(a, b)
        #expect(result.records.count == 2)
    }

    @Test func mergePicksNewerRecord() {
        let old = makeRecord("1", title: "旧版", updatedAt: 100)
        let new = makeRecord("1", title: "新版", updatedAt: 200)
        let a = Snapshot(records: [old])
        let b = Snapshot(records: [new])
        let result = mergeSnapshots(a, b)
        #expect(result.records.count == 1)
        #expect(result.records[0].title == "新版")
    }

    @Test func mergeIsCommutative() {
        let r1 = makeRecord("1", title: "A", updatedAt: 100)
        let r2 = makeRecord("1", title: "B", updatedAt: 200)
        let a  = Snapshot(records: [r1])
        let b  = Snapshot(records: [r2])
        let ab = mergeSnapshots(a, b)
        let ba = mergeSnapshots(b, a)
        #expect(ab.records.count == ba.records.count)
        #expect(ab.records[0].title == ba.records[0].title)
    }

    @Test func tombstoneRemovesRecord() {
        let r  = makeRecord("1", updatedAt: 100)
        let a  = Snapshot(records: [r])
        let b  = Snapshot(tombstones: [Tombstone(id: "1", deletedAt: 200)])
        let result = mergeSnapshots(a, b)
        #expect(result.records.isEmpty)
        #expect(result.tombstones.count == 1)
    }

    @Test func newerRecordSurvivesTombstone() {
        let r  = makeRecord("1", updatedAt: 300)
        let a  = Snapshot(records: [r])
        let b  = Snapshot(tombstones: [Tombstone(id: "1", deletedAt: 200)])
        let result = mergeSnapshots(a, b)
        #expect(result.records.count == 1)
    }

    @Test func automaticPosterHitUpdatesEmptyRemote() {
        let empty = SyncPayload(posters: ["A|2026": PosterEntry(match: nil, updatedAt: 0)])
        let hit = SyncPayload(posters: ["A|2026": PosterEntry(
            match: PosterMatch(id: 1, poster: "/a.jpg", title: "A", year: 2026), updatedAt: 0
        )])
        let merged = mergeSyncPayloads(empty, hit)
        #expect(merged.posters == hit.posters)
        #expect(syncPayloadKey(merged) != syncPayloadKey(empty))
        #expect(mergeSyncPayloads(hit, empty).posters == hit.posters)
    }

    // MARK: - API Keys (schema 5)

    @Test func apiKeysMergeClearTieAndSchema() throws {
        let remoteSeed = SyncPayload(apiKeys: SyncedAPIKeys(
            tmdb: SyncedAPIKey(value: "tmdb-remote", updatedAt: 0)
        ))
        #expect(remoteSeed.schema == 5)
        let localSeed = SyncPayload(apiKeys: SyncedAPIKeys(
            tmdb: SyncedAPIKey(value: "tmdb-local", updatedAt: 0),
            omdb: SyncedAPIKey(value: "omdb-local", updatedAt: 0)
        ))
        // 相同 updatedAt 且均非空：远端（a）胜；空槽位补上本地种子
        let mergedSeed = mergeSyncPayloads(remoteSeed, localSeed)
        #expect(mergedSeed.schema == 5)
        #expect(mergedSeed.apiKeys?.tmdb == SyncedAPIKey(value: "tmdb-remote", updatedAt: 0))
        #expect(mergedSeed.apiKeys?.omdb == SyncedAPIKey(value: "omdb-local", updatedAt: 0))
        #expect(syncPayloadKey(mergedSeed) != syncPayloadKey(remoteSeed))

        // 相同 updatedAt：非空胜空串
        let emptyTie = SyncPayload(apiKeys: SyncedAPIKeys(
            tmdb: SyncedAPIKey(value: "", updatedAt: 0)
        ))
        #expect(mergeSyncedAPIKeys(emptyTie.apiKeys, localSeed.apiKeys)?.tmdb?.value == "tmdb-local")

        // 更新时间戳更大的清空操作必须传播
        let cleared = SyncPayload(apiKeys: SyncedAPIKeys(
            tmdb: SyncedAPIKey(value: "", updatedAt: 500)
        ))
        let mergedClear = mergeSyncPayloads(remoteSeed, cleared)
        #expect(mergedClear.apiKeys?.tmdb == SyncedAPIKey(value: "", updatedAt: 500))
        #expect(syncPayloadKey(mergedClear) != syncPayloadKey(remoteSeed))

        // 剥离 apiKeys 后 schema 自动回退为 3，且编码省略 apiKeys
        var stripped = mergedClear
        stripped.apiKeys = nil
        #expect(stripped.schema == 3)
        let encoded = try JSONEncoder().encode(stripped)
        let jsonText = String(decoding: encoded, as: UTF8.self)
        #expect(!jsonText.contains("apiKeys"))

        // 旧版 SyncConfig 缺少 syncAPIKeys 时默认关闭
        let legacyConfigJSON = #"{"url":"https://dav.example/","username":"u","password":"p","passphrase":"s","autoSync":true}"#
        let decodedConfig = try JSONDecoder().decode(SyncConfig.self, from: Data(legacyConfigJSON.utf8))
        #expect(decodedConfig.syncAPIKeys == false)
        #expect(decodedConfig.autoSync == true)
    }

    @Test func parseSyncPayloadAcceptsSchema5AndRejectsNewer() throws {
        let valid = #"{"schema":5,"records":[],"apiKeys":{"tmdb":{"value":"abc","updatedAt":42}}}"#
        let parsed = try parseSyncPayload(Data(valid.utf8))
        #expect(parsed.schema == 5)
        #expect(parsed.apiKeys?.tmdb == SyncedAPIKey(value: "abc", updatedAt: 42))

        let tooNew = #"{"schema":6,"records":[]}"#
        #expect(throws: SyncError.self) {
            _ = try parseSyncPayload(Data(tooNew.utf8))
        }
    }

    // MARK: - Crypto round-trip

    @Test func encryptDecryptRoundTrip() throws {
        let plain = "Hello, 影见！🎬"
        let encrypted = try encryptText(plain, passphrase: "test-passphrase")
        let decrypted = try decryptText(encrypted, passphrase: "test-passphrase")
        #expect(decrypted == plain)
    }

    @Test func wrongPassphraseThrows() {
        let encrypted = try? encryptText("secret", passphrase: "correct")
        #expect(encrypted != nil)
        #expect(throws: SyncDecryptError.self) {
            try decryptText(encrypted!, passphrase: "wrong")
        }
    }

    // MARK: - Helpers

    private func makeRecord(_ id: String, title: String = "测试片", updatedAt: Int64 = 0) -> MovieRecord {
        MovieRecord(id: id, title: title, date: "2024.01.01", updatedAt: updatedAt)
    }
}
