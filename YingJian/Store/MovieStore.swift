import Foundation
import Observation
import MovieTrackerCore

@Observable
final class MovieStore {
    private(set) var payload: SyncPayload = .empty
    private(set) var isSyncing = false
    private(set) var lastSyncDate: Date?
    var syncError: Error?

    private let local = LocalStore.appDefault

    init() { payload = local.load() }

    var records: [MovieRecord] { payload.records.sorted { $0.date > $1.date } }

    // MARK: - Mutations

    func add(_ record: MovieRecord) {
        var r = record
        r.updatedAt = now()
        payload.records.append(r)
        save()
    }

    func delete(id: String) {
        payload.records.removeAll { $0.id == id }
        payload.tombstones.append(Tombstone(id: id, deletedAt: now()))
        save()
    }

    // MARK: - Sync

    func sync(config: SyncConfig) async {
        isSyncing = true
        syncError = nil
        defer { isSyncing = false }
        do {
            let merged = try await WebDAVClient(config: config).sync(local: payload)
            payload = merged
            save()
            lastSyncDate = Date()
        } catch {
            syncError = error
        }
    }

    // MARK: - Private

    private func save() { try? local.save(payload) }
    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
