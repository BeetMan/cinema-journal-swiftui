import Foundation

/// 与首页城市数共用口径。按场次上的城市归组，同名影院可以出现在不同城市。
public struct ViewingCity: Identifiable, Sendable {
    public struct Cinema: Identifiable, Sendable {
        public let name: String
        public let visits: Int
        public let lastDate: String
        public var id: String { name }
    }

    public let name: String
    public let visits: Int
    public let cinemas: [Cinema]
    public var id: String { name }

    public static func grouped(_ records: [MovieRecord]) -> [Self] {
        let known = records.filter { !isUnknownCinema($0.cinema) && !$0.region.isEmpty }
        var cities: [Self] = []
        for (city, screenings) in Dictionary(grouping: known, by: \.region) {
            var cinemas: [Cinema] = []
            for (name, entries) in Dictionary(grouping: screenings, by: \.cinema) {
                let date = entries.map(\.date).max() ?? ""
                cinemas.append(Cinema(name: name, visits: entries.count, lastDate: date))
            }
            cinemas.sort { $0.visits == $1.visits ? $0.name < $1.name : $0.visits > $1.visits }
            cities.append(Self(name: city, visits: screenings.count, cinemas: cinemas))
        }
        return cities.sorted { $0.visits == $1.visits ? $0.name < $1.name : $0.visits > $1.visits }
    }
}
