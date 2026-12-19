import Foundation

public struct CinemaLocation: Codable, Equatable, Sendable {
    public let name: String
    public let address: String
    public let latitude: Double
    public let longitude: Double

    public init(name: String, address: String, latitude: Double, longitude: Double) {
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct CinemaCorrection: Codable, Equatable, Sendable {
    /// 清除校正时保留时间，避免另一台设备的旧位置重新生效。
    public let location: CinemaLocation?
    public let updatedAt: Int64

    public init(location: CinemaLocation?, updatedAt: Int64) {
        self.location = location
        self.updatedAt = updatedAt
    }

    public static func key(city: String, cinema: String) -> String { city + "\n" + cinema }
}

public typealias CinemaCorrections = [String: CinemaCorrection]

public func mergeCorrections(_ a: CinemaCorrections, _ b: CinemaCorrections) -> CinemaCorrections {
    a.merging(b) { first, second in
        first.updatedAt >= second.updatedAt ? first : second
    }
}

extension CinemaLocation {
    public static func automatic(city: String, cinema: String, candidates: [Self]) -> Self? {
        let region = city.hasSuffix("市") ? String(city.dropLast()) : city
        var exact: [Self] = []
        var likely: [Self] = []
        for candidate in candidates where candidate.address.contains(region) {
            switch matchCinema(cinema, among: [candidate.name]) {
            case .same: exact.append(candidate)
            case .likely: likely.append(candidate)
            default: break
            }
        }
        let matches = exact.isEmpty ? likely : exact
        return matches.count == 1 ? matches.first : nil
    }
}
