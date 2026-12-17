import Foundation
import Observation
import MovieTrackerCore

@MainActor
@Observable
final class MovieStore {
    private(set) var payload: SyncPayload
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
        payload = local.load()
        syncConfig = configStore.load()
        lastSyncDate = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
    }

    /// 合并结果的数组顺序不固定，同一天的记录按片名排，免得每次同步后跳动
    var records: [MovieRecord] {
        payload.records.sorted { $0.date != $1.date ? $0.date > $1.date : $0.title < $1.title }
    }

    // MARK: - Mutations

    func add(_ record: MovieRecord) {
        var r = record
        r.updatedAt = now()
        payload.records.append(r)
        changed()
    }

    func delete(id: String) {
        payload.records.removeAll { $0.id == id }
        payload.tombstones.append(Tombstone(id: id, deletedAt: now()))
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
            payload = mergeSyncPayloads(merged, payload)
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
