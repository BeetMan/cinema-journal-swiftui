import MapKit
import MovieTrackerCore
import Observation

struct CinemaSite: Identifiable, Equatable {
    let city: String
    let name: String
    let visits: Int
    var id: String { CinemaCorrection.key(city: city, cinema: name) }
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

    func loadCached(_ sites: [CinemaSite]) {
        let defaults = UserDefaults.standard
        for site in sites where matches[site.id] == nil {
            if let data = defaults.data(forKey: "cinema.auto." + site.id) {
                matches[site.id] = try? JSONDecoder().decode(CinemaLocation.self, from: data)
            }
        }
    }

    func locate(_ sites: [CinemaSite], center: CLLocationCoordinate2D?, store: MovieStore) async {
        loadCached(sites)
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
                    UserDefaults.standard.set(try JSONEncoder().encode(match), forKey: "cinema.auto." + key)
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
