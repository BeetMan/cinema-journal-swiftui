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
