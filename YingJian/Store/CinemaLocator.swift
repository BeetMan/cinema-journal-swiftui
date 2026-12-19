import MapKit
import MovieTrackerCore
import Observation

struct CinemaSite: Identifiable, Equatable {
    let city: String
    let name: String
    let visits: Int
    var id: String { CinemaCorrection.key(city: city, cinema: name) }
}

extension CinemaSite {
    /// 当前整个片单里的所有影院（与观影地图同一个城市分组口径）。
    static func all(in records: [MovieRecord]) -> [CinemaSite] {
        ViewingCity.grouped(records).flatMap { city in
            city.cinemas.map { CinemaSite(city: city.name, name: $0.name, visits: $0.visits) }
        }
    }
}

extension CinemaLocation {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func openInMaps() {
        let item: MKMapItem
        if #available(iOS 26, *) {
            item = MKMapItem(location: CLLocation(latitude: latitude, longitude: longitude), address: nil)
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        item.name = name
        item.openInMaps()
    }
}

@MainActor @Observable
final class CinemaLocator {
    private(set) var matches: [String: CinemaLocation] = [:]
    private(set) var candidates: [String: [CinemaLocation]] = [:]
    private(set) var searching: String?
    private(set) var failed: Set<String> = []

    private static let cacheKey = "cinemaAutoLocations"
    private static let legacyPrefix = "cinema.auto."
    private var searchGeneration = 0

    private static func loadCache(from defaults: UserDefaults) -> [String: CinemaLocation] {
        guard let data = defaults.data(forKey: cacheKey),
              let cache = try? JSONDecoder().decode([String: CinemaLocation].self, from: data) else {
            return [:]
        }
        return cache
    }

    private static func saveCache(_ cache: [String: CinemaLocation], to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(cache) else { return }
        defaults.set(data, forKey: cacheKey)
    }

    func loadCached(_ sites: [CinemaSite]) {
        let defaults = UserDefaults.standard
        var cache = Self.loadCache(from: defaults)
        var migrated = false
        for site in sites where matches[site.id] == nil {
            if let match = cache[site.id] {
                matches[site.id] = match
                continue
            }
            // 旧版把每次自动匹配分散存在 "cinema.auto.<id>"，读到后迁移进字典并删掉旧键。
            let legacyKey = Self.legacyPrefix + site.id
            if let data = defaults.data(forKey: legacyKey),
               let match = try? JSONDecoder().decode(CinemaLocation.self, from: data) {
                matches[site.id] = match
                cache[site.id] = match
                migrated = true
                defaults.removeObject(forKey: legacyKey)
            }
        }
        if migrated { Self.saveCache(cache, to: defaults) }
    }

    /// 清理已经不在当前片单里的影院自动匹配缓存；旧版分散存储的 key 一并迁移或删除。
    func pruneCache(keeping sites: [CinemaSite]) {
        let defaults = UserDefaults.standard
        let keys = Set(sites.map(\.id))
        var cache = Self.loadCache(from: defaults)
        var changed = false

        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.legacyPrefix) {
            let id = String(key.dropFirst(Self.legacyPrefix.count))
            if keys.contains(id), cache[id] == nil,
               let data = defaults.data(forKey: key),
               let match = try? JSONDecoder().decode(CinemaLocation.self, from: data) {
                cache[id] = match
                changed = true
            }
            defaults.removeObject(forKey: key)
        }

        let pruned = cache.filter { keys.contains($0.key) }
        if pruned.count != cache.count { changed = true }
        matches = matches.filter { keys.contains($0.key) }
        if changed {
            Self.saveCache(pruned, to: defaults)
        }
    }

    private func remember(_ match: CinemaLocation, for key: String) {
        let defaults = UserDefaults.standard
        var cache = Self.loadCache(from: defaults)
        cache[key] = match
        Self.saveCache(cache, to: defaults)
    }

    func locate(_ sites: [CinemaSite], center: CLLocationCoordinate2D?, store: MovieStore) async {
        loadCached(sites)
        searchGeneration += 1
        let generation = searchGeneration
        // 无论正常结束、抛错还是 Task 被取消，退出时都要清掉「正在匹配地址…」；
        // 已被新的 locate 取代时不覆盖新一轮的 searching。
        defer { if generation == searchGeneration { searching = nil } }
        for site in sites {
            guard !Task.isCancelled else { return }
            let key = site.id
            guard matches[key] == nil, candidates[key] == nil,
                  store.payload.cinemaCorrections[key]?.location == nil else { continue }
            searching = key
            failed.remove(key)
            do {
                let results = try await Self.search(site.city + " " + site.name, center: center)
                guard !Task.isCancelled else { return }
                candidates[key] = results
                if let match = CinemaLocation.automatic(city: site.city, cinema: site.name, candidates: results) {
                    matches[key] = match
                    remember(match, for: key)
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed.insert(key)
            }
            searching = nil
            try? await Task.sleep(for: .milliseconds(650))
        }
    }

    static func search(_ query: String, center: CLLocationCoordinate2D?) async throws -> [CinemaLocation] {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.resultTypes = .pointOfInterest
        if let center {
            request.region = MKCoordinateRegion(center: center, latitudinalMeters: 80000, longitudinalMeters: 80000)
        }
        let response: MKLocalSearch.Response
        do {
            response = try await MKLocalSearch(request: request).start()
        } catch MKError.placemarkNotFound {
            return []
        }
        return response.mapItems.compactMap { item in
            guard let name = item.name else { return nil }
            let point: CLLocationCoordinate2D
            let address: String
            if #available(iOS 26, *) {
                point = item.location.coordinate
                address = item.address?.fullAddress ?? ""
            } else {
                point = item.placemark.coordinate
                address = item.placemark.title ?? ""
            }
            return CinemaLocation(name: name, address: address, latitude: point.latitude, longitude: point.longitude)
        }
    }
}
