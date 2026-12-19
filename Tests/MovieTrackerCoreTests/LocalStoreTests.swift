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
