import Foundation
import Observation
import MovieTrackerCore

/// 详情页的影片资料（TMDB）和评分（OMDb）：内存 + 磁盘缓存，加载过的离线也能看。不进同步数据
@MainActor
@Observable
final class FilmInfoStore {
    enum Status: Equatable {
        case loading
        case failed(String)
    }

    private(set) var infos: [Int: FilmInfo] = [:]
    /// 按 IMDb 编号
    private(set) var ratings: [String: ExternalRatings] = [:]
    private(set) var status: [Int: Status] = [:]
    private(set) var ratingsError: String?

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var fetchedAt: [String: Date] = [:]
    @ObservationIgnored private var inFlight: Set<String> = []

    /// 资料很少变；评分会慢慢变，几天刷新一次
    private static let infoTTL: TimeInterval = 14 * 86_400
    private static let ratingsTTL: TimeInterval = 3 * 86_400

    init() {
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FilmInfo")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// 详情页出现时调用：先读磁盘缓存，没有或过期了再联网；没填 Key 时只用缓存
    func load(_ id: Int, tmdbKey: String, omdbKey: String) async {
        let key = "tmdb-\(id)"
        if infos[id] == nil, let cached: Cached<FilmInfo> = read(key) {
            infos[id] = cached.value
            fetchedAt[key] = cached.fetchedAt
        }
        if !tmdbKey.isEmpty, isStale(key, ttl: Self.infoTTL), inFlight.insert(key).inserted {
            if infos[id] == nil { status[id] = .loading }
            do {
                let info = try await TMDBClient(apiKey: tmdbKey).details(id: id)
                infos[id] = info
                status[id] = nil
                fetchedAt[key] = .now
                write(Cached(fetchedAt: .now, value: info), key)
            } catch {
                // 有旧资料就继续用旧的
                status[id] = infos[id] == nil ? .failed(error.localizedDescription) : nil
            }
            inFlight.remove(key)
        } else if infos[id] == nil, tmdbKey.isEmpty {
            status[id] = nil
        }
        if let imdbID = infos[id]?.imdbID {
            await loadRatings(imdbID, omdbKey: omdbKey)
        }
    }

    func omdbKeyChanged() {
        ratingsError = nil
        fetchedAt = fetchedAt.filter { !$0.key.hasPrefix("omdb-") }
    }

    private func loadRatings(_ imdbID: String, omdbKey: String) async {
        let key = "omdb-\(imdbID)"
        if ratings[imdbID] == nil, let cached: Cached<ExternalRatings> = read(key) {
            ratings[imdbID] = cached.value
            fetchedAt[key] = cached.fetchedAt
        }
        guard !omdbKey.isEmpty, isStale(key, ttl: Self.ratingsTTL), inFlight.insert(key).inserted else { return }
        defer { inFlight.remove(key) }
        do {
            let value = try await OMDbClient(apiKey: omdbKey).ratings(imdbID: imdbID)
            ratings[imdbID] = value
            ratingsError = nil
            fetchedAt[key] = .now
            write(Cached(fetchedAt: .now, value: value), key)
        } catch let error as OMDbError {
            ratingsError = error.localizedDescription
        } catch {
            // 网络问题：下次打开再试
        }
    }

    // MARK: - 磁盘缓存

    private struct Cached<Value: Codable>: Codable {
        let fetchedAt: Date
        let value: Value
    }

    private func isStale(_ key: String, ttl: TimeInterval) -> Bool {
        fetchedAt[key].map { Date.now.timeIntervalSince($0) > ttl } ?? true
    }

    private func file(_ key: String) -> URL {
        directory.appendingPathComponent(key + ".json")
    }

    private func read<Value: Codable>(_ key: String) -> Cached<Value>? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(Cached<Value>.self, from: data)
    }

    private func write<Value: Codable>(_ cached: Cached<Value>, _ key: String) {
        guard let data = try? JSONEncoder().encode(cached) else { return }
        try? data.write(to: file(key), options: .atomic)
    }
}
