import Foundation
import Observation
import UIKit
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

    /// TMDB API Key（存钥匙串）；有 Key 时自动给缺海报的影片匹配海报
    private(set) var tmdbKey: String
    private(set) var posterError: TMDBError?
    /// 排队或正在搜索的海报
    private(set) var matchingPosterKeys: Set<String> = []
    /// OMDb API Key（存钥匙串）；有 Key 时详情页显示 IMDb、烂番茄、Metacritic 评分
    private(set) var omdbKey: String

    /// 详情页的影片资料和评分（只缓存在本机）
    let filmInfo = FilmInfoStore()
    /// 票根原图本地留档
    let ticketPhotos = TicketPhotoStore.appDefault
    private(set) var ticketPhotoRevision = 0

    /// 最近一次删除，供底部撤销横幅恢复
    struct PendingDeletion: Identifiable, Equatable {
        let record: MovieRecord
        let deletedAt: Int64
        var id: String { "\(record.id)-\(deletedAt)" }
    }
    private(set) var pendingUndo: PendingDeletion?
    private var undoExpiryTask: Task<Void, Never>?

    /// 整理工具的候选：影院合并、片名纠错。数据变了才重算
    private(set) var cleanup: CleanupReport?
    private var cleanupKey: String?
    /// 数据每变一次加一，页面用它判断要不要重算
    private(set) var revision = 0

    private let local = LocalStore.appDefault
    private let configStore = SyncConfigStore()
    private let tmdbKeyItem = KeychainItem(service: "app.yingjian.tmdb", account: "apiKey")
    private let omdbKeyItem = KeychainItem(service: "app.yingjian.omdb", account: "apiKey")
    private var lastSyncedKey: String?
    private var lastAutoPull: Date?
    private var autoSyncTask: Task<Void, Never>?
    private var posterQueue: [PosterJob] = []
    private var posterWorkers = 0

    private static let lastSyncKey = "lastSyncDate"

    init() {
        let loaded = local.load()
        payload = loaded
        library = Library(payload: loaded)
        syncConfig = configStore.load()
        tmdbKey = tmdbKeyItem.read().flatMap { String(data: $0, encoding: .utf8) } ?? ""
        omdbKey = omdbKeyItem.read().flatMap { String(data: $0, encoding: .utf8) } ?? ""
        lastSyncDate = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
    }

    var records: [MovieRecord] { library.records }

    // MARK: - Mutations

    /// 新增一条。地区留空时按这家影院去过的地区补上（与网页版一致）
    @discardableResult
    func add(_ draft: MovieRecord) -> String {
        var r = draft
        r.id = UUID().uuidString.lowercased()
        r.year = MovieRecord.deriveYear(from: r.date)
        if r.region.isEmpty { r.region = library.regionByCinema[r.cinema] ?? "" }
        r.updatedAt = now()
        var next = payload
        next.records.append(r)
        apply(next)
        changed()
        matchMissingPosters()
        return r.id
    }

    func update(_ draft: MovieRecord) {
        guard let index = payload.records.firstIndex(where: { $0.id == draft.id }) else { return }
        let current = payload.records[index]
        var r = draft
        r.year = MovieRecord.deriveYear(from: r.date)
        if r.region.isEmpty {
            r.region = learnRegionMap(payload.records.filter { $0.id != r.id })[r.cinema] ?? ""
        }
        r.updatedAt = current.updatedAt
        // 没改内容就不动，免得白白触发一次同步
        guard r != current else { return }
        r.updatedAt = now()
        var next = payload
        next.records[index] = r
        apply(next)
        changed()
        matchMissingPosters()
    }

    func delete(id: String) {
        guard let removed = payload.records.first(where: { $0.id == id }) else { return }
        // 若上一条删除尚未过期，先完成它的原图清理
        finalizePendingDeletion(removePhoto: true)

        let deletedAt = now()
        var next = payload
        next.records.removeAll { $0.id == id }
        next.tombstones.append(Tombstone(id: id, deletedAt: deletedAt))
        apply(next)
        changed()

        pendingUndo = PendingDeletion(record: removed, deletedAt: deletedAt)
        undoExpiryTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            finalizePendingDeletion(removePhoto: true)
        }
    }

    /// 撤销最近一次删除：移除本地墓碑并把 updatedAt 抬高到 deletedAt 之后，保证同步时也能正确恢复
    func undoLastDelete() {
        guard let pending = pendingUndo else { return }
        undoExpiryTask?.cancel()
        undoExpiryTask = nil
        pendingUndo = nil

        var restored = pending.record
        restored.updatedAt = max(pending.deletedAt + 1, now())
        var next = payload
        next.tombstones.removeAll { $0.id == restored.id }
        next.records.removeAll { $0.id == restored.id }
        next.records.append(restored)
        apply(next)
        changed()
        matchMissingPosters()
    }

    func dismissUndo() {
        finalizePendingDeletion(removePhoto: true)
    }

    private func finalizePendingDeletion(removePhoto: Bool) {
        undoExpiryTask?.cancel()
        undoExpiryTask = nil
        guard let pending = pendingUndo else { return }
        pendingUndo = nil
        if removePhoto {
            deleteTicketPhoto(for: pending.record.id)
        }
    }

    // MARK: - 票根原图留档

    func hasTicketPhoto(for recordID: String) -> Bool {
        _ = ticketPhotoRevision
        return ticketPhotos.exists(for: recordID)
    }

    func ticketPhotoIDs() -> Set<String> {
        _ = ticketPhotoRevision
        return ticketPhotos.allRecordIDs()
    }

    func loadTicketPhoto(for recordID: String) -> UIImage? {
        _ = ticketPhotoRevision
        return ticketPhotos.load(for: recordID)
    }

    func saveTicketPhoto(_ image: UIImage, for recordID: String) {
        try? ticketPhotos.save(image, for: recordID)
        ticketPhotoRevision += 1
    }

    func deleteTicketPhoto(for recordID: String) {
        guard ticketPhotos.exists(for: recordID) else { return }
        ticketPhotos.delete(for: recordID)
        ticketPhotoRevision += 1
    }

    var ticketPhotoSummary: (count: Int, bytes: Int64) {
        _ = ticketPhotoRevision
        return ticketPhotos.summary()
    }

    // MARK: - 本地导入

    @discardableResult
    func mergeImported(_ list: [MovieRecord]) -> (added: Int, skipped: Int) {
        let result = RecordTransfer.mergeInto(existing: payload.records, incoming: list, now: now())
        if result.added > 0 {
            let liveIDs = Set(result.records.map(\.id))
            var next = payload
            next.records = result.records
            next.tombstones.removeAll { liveIDs.contains($0.id) }
            apply(next)
            changed()
            matchMissingPosters()
        }
        return (result.added, result.skipped)
    }

    func replaceImported(_ list: [MovieRecord]) {
        let next = RecordTransfer.replacePayload(payload, with: list, now: now())
        apply(next)
        changed()
        matchMissingPosters()
    }

    @discardableResult
    func mergeBackup(_ parsed: ParsedImport) -> (added: Int, skipped: Int, posterCount: Int, appliedSettings: Bool) {
        let result = RecordTransfer.mergeInto(existing: payload.records, incoming: parsed.records, now: now())
        var next = payload
        var didChange = false
        if result.added > 0 {
            let liveIDs = Set(result.records.map(\.id))
            next.records = result.records
            next.tombstones.removeAll { liveIDs.contains($0.id) }
            didChange = true
        }
        var posterCount = 0
        if !parsed.posters.isEmpty {
            let mergedPosters = mergePosterEntries(next.posters, parsed.posters)
            if mergedPosters != next.posters {
                next.posters = mergedPosters
                didChange = true
            }
            posterCount = parsed.posters.count
        }
        if didChange {
            apply(next)
            changed()
            matchMissingPosters()
        }
        var appliedSettings = false
        if let settings = parsed.settings {
            AppBackupBridge.apply(settings)
            appliedSettings = true
        }
        return (result.added, result.skipped, posterCount, appliedSettings)
    }

    func replaceBackup(_ parsed: ParsedImport) {
        var next = RecordTransfer.replacePayload(payload, with: parsed.records, now: now())
        if !parsed.posters.isEmpty {
            next.posters = mergePosterEntries(next.posters, parsed.posters)
        }
        apply(next)
        changed()
        matchMissingPosters()
        if let settings = parsed.settings {
            AppBackupBridge.apply(settings)
        }
    }

    // MARK: - 整理（只改已有字段，各版本照常同步）

    /// 几家影院合成一个名字，或给一家影院改名；返回改动的记录数
    @discardableResult
    func renameCinemas(_ names: Set<String>, to newName: String) -> Int {
        commit(records: renamingCinemas(payload.records, names, to: newName, now: now()))
    }

    /// 一家影院所有记录的城市
    @discardableResult
    func setRegion(_ region: String, forCinema cinema: String) -> Int {
        commit(records: settingRegion(payload.records, cinema: cinema, to: region, now: now()))
    }

    /// 一部片的所有记录改片名，海报跟着走；新片名没有海报时会重新匹配
    @discardableResult
    func renameTitle(_ old: String, to newTitle: String) -> Int {
        let next = renamingTitle(payload, from: old, to: newTitle, now: now())
        let count = zip(payload.records, next.records).filter { $0.title != $1.title }.count
        guard count > 0 else { return 0 }
        apply(next)
        changed()
        matchMissingPosters()
        return count
    }

    /// 手动指定一部片匹配的影片（换海报）；nil 表示不匹配任何影片
    func setPoster(_ match: PosterMatch?, forTitle title: String) {
        apply(settingPoster(payload, title: title, match: match, now: now()))
        changed()
    }

    /// 打开工具箱等页面时调用；在后台算，几百部片也不卡界面
    func refreshCleanup() async {
        let key = syncPayloadKey(payload)
        guard key != cleanupKey else { return }
        let (records, posters) = (payload.records, payload.posters)
        let report = await Task.detached(priority: .userInitiated) {
            CleanupReport(
                cinemaMerges: cinemaMergeSuggestions(records),
                titles: titleReport(records: records, posters: posters)
            )
        }.value
        // 算的时候数据又变了：这份结果已经过时，等下一次
        guard key == syncPayloadKey(payload) else { return }
        cleanup = report
        cleanupKey = key
    }

    private func commit(records: [MovieRecord]) -> Int {
        let count = zip(payload.records, records).filter { $0.updatedAt != $1.updatedAt }.count
        guard count > 0 else { return 0 }
        var next = payload
        next.records = records
        apply(next)
        changed()
        return count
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
        // 别的设备新加的影片可能还没海报
        matchMissingPosters()
    }

    /// 启动和回到前台时拉取远端改动；下拉控制中心等也会触发，60 秒内拉过就跳过
    func autoSyncOnActive() {
        matchMissingPosters()
        guard syncConfig?.autoSync == true else { return }
        if let lastAutoPull, Date().timeIntervalSince(lastAutoPull) < 60 { return }
        lastAutoPull = Date()
        scheduleAutoSync(after: .zero, force: true)
    }

    // MARK: - Posters

    func saveTMDBKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != tmdbKey else { return }
        if trimmed.isEmpty {
            tmdbKeyItem.delete()
        } else {
            try tmdbKeyItem.write(Data(trimmed.utf8))
        }
        tmdbKey = trimmed
        posterError = nil
        matchMissingPosters()
    }

    func saveOMDbKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != omdbKey else { return }
        if trimmed.isEmpty {
            omdbKeyItem.delete()
        } else {
            try omdbKeyItem.write(Data(trimmed.utf8))
        }
        omdbKey = trimmed
        filmInfo.omdbKeyChanged()
    }

    /// 给缺海报的影片排队搜索（同时最多 3 个请求，与网页版一致）；没填 Key 或 Key 无效时不动作
    func matchMissingPosters() {
        guard !tmdbKey.isEmpty, posterError != .invalidAPIKey else { return }
        for job in postersToMatch(records: payload.records, posters: payload.posters)
        where !matchingPosterKeys.contains(job.key) {
            matchingPosterKeys.insert(job.key)
            posterQueue.append(job)
        }
        pumpPosterQueue()
    }

    private func pumpPosterQueue() {
        while posterWorkers < 3, !posterQueue.isEmpty {
            let job = posterQueue.removeFirst()
            let client = TMDBClient(apiKey: tmdbKey)
            posterWorkers += 1
            Task {
                do {
                    let candidates = try await client.search(title: job.title, year: job.year)
                    setAutoPoster(pickBestPoster(candidates), for: job.key)
                } catch TMDBError.invalidAPIKey {
                    for queued in posterQueue { matchingPosterKeys.remove(queued.key) }
                    posterQueue.removeAll()
                    posterError = .invalidAPIKey
                } catch {
                    // 网络等错误不写入，下次打开时再试（与网页版一致）
                }
                posterWorkers -= 1
                matchingPosterKeys.remove(job.key)
                pumpPosterQueue()
            }
        }
    }

    /// 自动匹配的结果：已有条目（比如别的设备同步来的）不覆盖；
    /// updatedAt 记 0，任何设备上手动换的海报都能在合并时胜出（与网页版一致）
    private func setAutoPoster(_ match: PosterMatch?, for key: String) {
        guard payload.posters[key] == nil else { return }
        var next = payload
        next.posters[key] = PosterEntry(match: match, updatedAt: 0)
        apply(next)
        changed()
    }

    // MARK: - Private

    private func apply(_ next: SyncPayload) {
        payload = next
        library = Library(payload: next)
        revision += 1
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
