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
    private var activeSync: Task<SyncPayload, Error>?
    var isSyncing: Bool { activeSync != nil }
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
    let cinemaLocator = CinemaLocator()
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

    var saveError: String?

    init() throws {
        let config = configStore.load()
        let tmdb = tmdbKeyItem.read().flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let omdb = omdbKeyItem.read().flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let loaded = try local.load(syncAPIKeys: config?.syncAPIKeys == true, tmdbKey: tmdb, omdbKey: omdb)
        payload = loaded
        library = Library(payload: loaded)
        syncConfig = config
        tmdbKey = tmdb
        omdbKey = omdb
        lastSyncDate = UserDefaults.standard.object(forKey: Self.lastSyncKey) as? Date
        cinemaLocator.pruneCache(keeping: CinemaSite.all(in: loaded.records))
    }

    var records: [MovieRecord] { library.records }

    // MARK: - Mutations

    /// 新增一条。地区留空时按这家影院去过的地区补上（与网页版一致）
    @discardableResult
    func add(_ draft: MovieRecord) throws -> String {
        var r = draft
        r.id = UUID().uuidString.lowercased()
        r.year = MovieRecord.deriveYear(from: r.date)
        if r.region.isEmpty { r.region = library.regionByCinema[r.cinema] ?? "" }
        r.updatedAt = now()
        var next = payload
        next.records.append(r)
        try persist(next)
        matchMissingPosters()
        return r.id
    }

    func update(_ draft: MovieRecord) throws {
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
        try persist(next)
        matchMissingPosters()
    }

    func delete(id: String) {
        guard let removed = payload.records.first(where: { $0.id == id }) else { return }
        let deletedAt = now()
        var next = payload
        next.records.removeAll { $0.id == id }
        next.tombstones.append(Tombstone(id: id, deletedAt: deletedAt))
        guard saveChange(next) else { return }
        finalizePendingDeletion(removePhoto: true)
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
        var restored = pending.record
        restored.updatedAt = max(pending.deletedAt + 1, now())
        var next = payload
        next.tombstones.removeAll { $0.id == restored.id }
        next.records.removeAll { $0.id == restored.id }
        next.records.append(restored)
        guard saveChange(next) else { return }
        finalizePendingDeletion(removePhoto: false)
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

    func saveTicketPhoto(_ image: UIImage, for recordID: String) throws {
        try ticketPhotos.save(image, for: recordID)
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

    func correctLocation(_ location: CinemaLocation?, key: String) throws {
        var next = payload
        next.cinemaCorrections[key] = CinemaCorrection(location: location, updatedAt: now())
        try persist(next)
    }

    // MARK: - 本地导入

    @discardableResult
    func mergeImported(_ list: [MovieRecord]) throws -> (added: Int, skipped: Int) {
        let result = RecordTransfer.mergeInto(existing: payload.records, incoming: list, now: now())
        if result.added > 0 {
            let liveIDs = Set(result.records.map(\.id))
            var next = payload
            next.records = result.records
            next.tombstones.removeAll { liveIDs.contains($0.id) }
            try persist(next)
            matchMissingPosters()
        }
        return (result.added, result.skipped)
    }

    func replaceImported(_ list: [MovieRecord]) throws {
        let next = RecordTransfer.replacePayload(payload, with: list, now: now())
        try persist(next)
        matchMissingPosters()
    }

    @discardableResult
    func mergeBackup(_ parsed: ParsedImport) throws -> (added: Int, skipped: Int, posterCount: Int, appliedSettings: Bool) {
        let result = RecordTransfer.mergeInto(existing: payload.records, incoming: parsed.records, now: now())
        var next = payload
        next.cinemaCorrections = mergeCorrections(payload.cinemaCorrections, parsed.cinemaCorrections)
        var didChange = next.cinemaCorrections != payload.cinemaCorrections
        if result.added > 0 {
            let liveIDs = Set(result.records.map(\.id))
            next.records = result.records
            next.tombstones.removeAll { liveIDs.contains($0.id) }
            didChange = true
        }
        RecordTransfer.restoreTombstones(parsed.tombstones, into: &next)
        if next.tombstones != payload.tombstones { didChange = true }
        var posterCount = 0
        if !parsed.posters.isEmpty {
            let mergedPosters = mergePosterEntries(next.posters, parsed.posters)
            if mergedPosters != next.posters {
                next.posters = mergedPosters
                didChange = true
            }
            posterCount = parsed.posters.count
        }
        try persistBackup(didChange ? next : nil, settings: parsed.settings)
        return (result.added, result.skipped, posterCount, parsed.settings != nil)
    }

    func replaceBackup(_ parsed: ParsedImport) throws {
        var next = RecordTransfer.replacePayload(payload, with: parsed.records, now: now())
        RecordTransfer.restoreTombstones(parsed.tombstones, into: &next)
        next.cinemaCorrections = mergeCorrections(payload.cinemaCorrections, parsed.cinemaCorrections)
        if !parsed.posters.isEmpty {
            next.posters = mergePosterEntries(next.posters, parsed.posters)
        }
        try persistBackup(next, settings: parsed.settings)
    }

    private func persistBackup(_ next: SyncPayload?, settings: AppBackupSettings?) throws {
        try saveAPIKeys(tmdb: settings?.importedTMDBKey, omdb: settings?.importedOMDbKey, into: next)
        if let settings { AppBackupBridge.apply(settings) }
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
        guard saveChange(next) else { return 0 }
        matchMissingPosters()
        return count
    }

    /// 手动指定一部片匹配的影片（换海报）；nil 表示不匹配任何影片
    func setPoster(_ match: PosterMatch?, forTitle title: String) {
        saveChange(settingPoster(payload, title: title, match: match, now: now()))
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
        for (old, new) in zip(payload.records, records) where old.cinema != new.cinema || old.region != new.region {
            let source = CinemaCorrection.key(city: old.region, cinema: old.cinema)
            let target = CinemaCorrection.key(city: new.region, cinema: new.cinema)
            guard let location = next.cinemaCorrections[source]?.location else { continue }
            if next.cinemaCorrections[target]?.location == nil {
                next.cinemaCorrections[target] = CinemaCorrection(location: location, updatedAt: new.updatedAt)
            }
            next.cinemaCorrections[source] = CinemaCorrection(location: nil, updatedAt: new.updatedAt)
        }
        return saveChange(next) ? count : 0
    }

    // MARK: - Sync

    func saveSyncConfig(_ config: SyncConfig) throws {
        let accountChanged = syncConfig?.url != config.url || syncConfig?.username != config.username
        let resetKeys = accountChanged || syncConfig?.syncAPIKeys != config.syncAPIKeys
        let invalidateSync = resetKeys || syncConfig?.passphrase != config.passphrase
        var next = payload
        if resetKeys {
            if config.syncAPIKeys {
                next.seedAPIKeys(tmdb: tmdbKey, omdb: omdbKey)
            } else {
                next.apiKeys = nil
            }
        }
        let keysChanged = next.apiKeys != payload.apiKeys
        if keysChanged { try local.save(next) }
        do {
            try configStore.save(config)
        } catch {
            if keysChanged { try? local.save(payload) }
            throw error
        }
        syncConfig = config
        if accountChanged {
            lastSyncDate = nil
            UserDefaults.standard.removeObject(forKey: Self.lastSyncKey)
        }
        if !config.autoSync || invalidateSync { autoSyncTask?.cancel() }
        if invalidateSync {
            activeSync?.cancel()
            lastSyncedKey = nil
            lastAutoPull = nil
            syncError = nil
            if keysChanged { payload = next }
            scheduleAutoSync(after: .seconds(5), force: false)
        }
    }

    func syncNow() async {
        guard let config = syncConfig, !isSyncing else { return }
        let request = Task { [payload] in try await WebDAVClient(config: config).sync(local: payload) }
        activeSync = request
        defer { activeSync = nil }
        do {
            var merged = try await request.value
            guard !request.isCancelled else { return }
            // 网盘保留其他设备上传的 Key；本机关闭同步时不留副本。
            if !config.syncAPIKeys { merged.apiKeys = nil }
            let final = mergeSyncPayloads(merged, payload)
            try persistKeys(
                tmdb: final.apiKeys?.tmdb?.value ?? tmdbKey,
                omdb: final.apiKeys?.omdb?.value ?? omdbKey,
                into: final, fromSync: true
            )
            lastSyncedKey = syncPayloadKey(merged)
            let date = Date()
            lastSyncDate = date
            UserDefaults.standard.set(date, forKey: Self.lastSyncKey)
            syncError = nil
        } catch {
            guard !request.isCancelled else { return }
            syncError = error
        }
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

    // MARK: - TMDB / OMDb

    func saveAPIKeys(tmdb: String? = nil, omdb: String? = nil, into imported: SyncPayload? = nil) throws {
        let newTMDB = tmdb?.trimmingCharacters(in: .whitespacesAndNewlines) ?? tmdbKey
        let newOMDb = omdb?.trimmingCharacters(in: .whitespacesAndNewlines) ?? omdbKey
        let changed = newTMDB != tmdbKey || newOMDb != omdbKey
        guard changed || imported != nil else { return }
        var next = imported
        if changed && syncConfig?.syncAPIKeys == true {
            var updated = imported ?? payload
            var keys = updated.apiKeys ?? SyncedAPIKeys()
            if newTMDB != tmdbKey { keys.tmdb = SyncedAPIKey(value: newTMDB, updatedAt: now()) }
            if newOMDb != omdbKey { keys.omdb = SyncedAPIKey(value: newOMDb, updatedAt: now()) }
            updated.apiKeys = keys
            next = updated
        }
        let needsPosters = newTMDB != tmdbKey || imported != nil
        try persistKeys(tmdb: newTMDB, omdb: newOMDb, into: next)
        if needsPosters { matchMissingPosters() }
    }

    private func persistKeys(tmdb: String, omdb: String, into next: SyncPayload?, fromSync: Bool = false) throws {
        func write(_ value: String, to item: KeychainItem) throws {
            if value.isEmpty { try item.delete() }
            else { try item.write(Data(value.utf8)) }
        }

        // 所有写入都成功才更新内存，失败后仍可重试同一份输入。
        var saved: [(KeychainItem, String)] = []
        do {
            for (item, old, new) in [(tmdbKeyItem, tmdbKey, tmdb), (omdbKeyItem, omdbKey, omdb)] where old != new {
                try write(new, to: item)
                saved.append((item, old))
            }
            if let next { try persist(next, fromSync: fromSync) }
        } catch {
            for (item, old) in saved { try? write(old, to: item) }
            throw error
        }
        if tmdb != tmdbKey {
            tmdbKey = tmdb
            posterError = nil
            if tmdb.isEmpty { clearPosterQueue() }
        }
        if omdb != omdbKey {
            omdbKey = omdb
            filmInfo.omdbKeyChanged()
        }
    }

    // MARK: - Posters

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

    private func clearPosterQueue() {
        for queued in posterQueue { matchingPosterKeys.remove(queued.key) }
        posterQueue.removeAll()
    }

    private func pumpPosterQueue() {
        while posterWorkers < 3, !posterQueue.isEmpty {
            let job = posterQueue.removeFirst()
            let key = tmdbKey
            let client = TMDBClient(apiKey: key)
            posterWorkers += 1
            Task {
                do {
                    let candidates = try await client.search(title: job.title, year: job.year)
                    setAutoPoster(pickBestPoster(candidates), for: job.key)
                } catch TMDBError.invalidAPIKey where key == tmdbKey {
                    clearPosterQueue()
                    posterError = .invalidAPIKey
                } catch {
                    // 网络等错误不写入，下次打开时再试（与网页版一致）
                }
                posterWorkers -= 1
                matchingPosterKeys.remove(job.key)
                if key != tmdbKey { matchMissingPosters() }
                else { pumpPosterQueue() }
            }
        }
    }

    /// 自动匹配的结果：已有条目（比如别的设备同步来的）不覆盖；
    /// updatedAt 记 0，任何设备上手动换的海报都能在合并时胜出（与网页版一致）
    private func setAutoPoster(_ match: PosterMatch?, for key: String) {
        guard payload.posters[key] == nil else { return }
        var next = payload
        next.posters[key] = PosterEntry(match: match, updatedAt: 0)
        saveChange(next)
    }

    // MARK: - Private

    @discardableResult
    private func saveChange(_ next: SyncPayload) -> Bool {
        do {
            try persist(next)
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    private func persist(_ next: SyncPayload, fromSync: Bool = false) throws {
        try local.save(next)
        payload = next
        library = Library(payload: next)
        cinemaLocator.pruneCache(keeping: CinemaSite.all(in: next.records))
        revision += 1
        if !fromSync { scheduleAutoSync(after: .seconds(5), force: false) }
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
            // 同步中途的编辑只排下一轮，不打断这一轮
            autoSyncTask = nil
            await syncNow()
        }
    }

    private func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

extension AppBackupSettings {
    var importedTMDBKey: String? { nonemptyKey(tmdbKey) }
    var importedOMDbKey: String? { nonemptyKey(omdbKey) }

    private func nonemptyKey(_ key: String?) -> String? {
        guard let value = key?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}
