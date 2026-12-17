import Foundation
import Observation
import MovieTrackerCore

@MainActor
@Observable
final class MovieStore {
    private(set) var payload: SyncPayload
    /// 排序、分组、序号、海报查找；payload 每次变化时重建
    private(set) var library: Library
    private(set) var syncConfig: SyncConfig?
    private(set) var isSyncing = false
    private(set) var lastSyncDate: Date?
    private(set) var syncError: Error?

    private let local = LocalStore.appDefault
    private let configStore = SyncConfigStore()
    private var lastSyncedKey: String?
    private var lastAutoPull: Date?
    private var autoSyncTask: Task<Void, Never>?

    private static let lastSyncKey = "lastSyncDate"

    init() {
        let loaded = local.load()
        payload = loaded
        library = Library(payload: loaded)
        syncConfig = configStore.load()
        lastSyncDate = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
    }

    var records: [MovieRecord] { library.records }

    // MARK: - Mutations

    func add(_ record: MovieRecord) {
        var r = record
        r.updatedAt = now()
        var next = payload
        next.records.append(r)
        apply(next)
        changed()
    }

    func delete(id: String) {
        var next = payload
        next.records.removeAll { $0.id == id }
        next.tombstones.append(Tombstone(id: id, deletedAt: now()))
        apply(next)
        changed()
    }

    // MARK: - Sync

    func saveSyncConfig(_ config: SyncConfig) throws {
        try configStore.save(config)
        syncConfig = config
    }

    func syncNow() async {
        guard let config = syncConfig, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let merged = try await WebDAVClient(config: config).sync(local: payload)
            // 同步期间可能有本地编辑：再与当前本地合并一次，免得被覆盖
            apply(mergeSyncPayloads(merged, payload))
            lastSyncedKey = syncPayloadKey(merged)
            save()
            let date = Date()
            lastSyncDate = date
            UserDefaults.standard.set(date, forKey: Self.lastSyncKey)
            syncError = nil
        } catch {
            syncError = error
        }
    }

    /// 启动和回到前台时拉取远端改动；下拉控制中心等也会触发，60 秒内拉过就跳过
    func autoSyncOnActive() {
        guard syncConfig?.autoSync == true else { return }
        if let lastAutoPull, Date().timeIntervalSince(lastAutoPull) < 60 { return }
        lastAutoPull = Date()
        scheduleAutoSync(after: .zero, force: true)
    }

    // MARK: - Private

    private func apply(_ next: SyncPayload) {
        payload = next
        library = Library(payload: next)
    }

    /// 与网页版一致：编辑后防抖 5 秒自动推送
    private func changed() {
        save()
        scheduleAutoSync(after: .seconds(5), force: false)
    }

    private func scheduleAutoSync(after delay: Duration, force: Bool) {
        guard syncConfig?.autoSync == true else { return }
        autoSyncTask?.cancel()
        autoSyncTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            if isSyncing {
                scheduleAutoSync(after: .seconds(5), force: force)
                return
            }
            guard force || syncPayloadKey(payload) != lastSyncedKey else { return }
            // 开始同步后不再可取消：同步中途的编辑只排下一轮，不打断这一轮
            autoSyncTask = nil
            await syncNow()
        }
    }

    private func save() { try? local.save(payload) }
    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
