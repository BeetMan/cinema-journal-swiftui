import Foundation

/// 观影记录排序方式（用于全局搜索与多维筛选页）
public enum RecordSort: String, CaseIterable, Identifiable, Sendable {
    case dateDesc
    case dateAsc
    case priceDesc
    case priceAsc
    case titleAsc

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .dateDesc: "最新观影"
        case .dateAsc: "最早观影"
        case .priceDesc: "票价从高到低"
        case .priceAsc: "票价从低到高"
        case .titleAsc: "片名 A–Z"
        }
    }
}

/// 全局多维筛选条件：关键词 + 年份 / 地区 / 制式类别 / 影院 / 有票根原图 + 排序
public struct RecordFilter: Equatable, Sendable {
    public var query: String
    public var year: Int?
    public var region: String?
    public var formatCategory: String?
    public var cinema: String?
    public var onlyWithPhoto: Bool
    public var sort: RecordSort

    public init(
        query: String = "",
        year: Int? = nil,
        region: String? = nil,
        formatCategory: String? = nil,
        cinema: String? = nil,
        onlyWithPhoto: Bool = false,
        sort: RecordSort = .dateDesc
    ) {
        self.query = query
        self.year = year
        self.region = region
        self.formatCategory = formatCategory
        self.cinema = cinema
        self.onlyWithPhoto = onlyWithPhoto
        self.sort = sort
    }

    public var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasActiveConstraints: Bool {
        year != nil || region != nil || formatCategory != nil || cinema != nil || onlyWithPhoto
    }

    public var activeConstraintCount: Int {
        var count = 0
        if year != nil { count += 1 }
        if region != nil { count += 1 }
        if formatCategory != nil { count += 1 }
        if cinema != nil { count += 1 }
        if onlyWithPhoto { count += 1 }
        return count
    }

    public var isActive: Bool {
        !trimmedQuery.isEmpty || hasActiveConstraints || sort != .dateDesc
    }

    public mutating func resetConstraints() {
        year = nil
        region = nil
        formatCategory = nil
        cinema = nil
        onlyWithPhoto = false
        sort = .dateDesc
    }

    public func apply(
        to records: [MovieRecord],
        posterTitle: (MovieRecord) -> String? = { _ in nil },
        photoIDs: Set<String> = []
    ) -> [MovieRecord] {
        let tokens = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)
        let filtered = records.filter { r in
            if let year {
                let recordYear = Int(r.date.prefix(4)) ?? r.year
                guard recordYear == year else { return false }
            }
            if let region, r.region != region {
                return false
            }
            if let formatCategory, MovieTrackerCore.formatCategory(format: r.format, special: r.special) != formatCategory {
                return false
            }
            if let cinema, r.cinema != cinema {
                return false
            }
            if onlyWithPhoto, !photoIDs.contains(r.id) {
                return false
            }
            if !tokens.isEmpty {
                let fields = [
                    r.title, r.cinema, r.region, r.hall, r.seat,
                    r.format, r.special ?? "", r.note ?? "", r.date,
                    posterTitle(r) ?? "",
                ]
                guard tokens.allSatisfy({ token in
                    fields.contains { $0.localizedStandardContains(token) }
                }) else { return false }
            }
            return true
        }

        switch sort {
        case .dateDesc:
            return filtered.sorted { $0.date != $1.date ? $0.date > $1.date : $0.title < $1.title }
        case .dateAsc:
            return filtered.sorted { $0.date != $1.date ? $0.date < $1.date : $0.title < $1.title }
        case .priceDesc:
            return filtered.sorted { a, b in
                let pa = approxCNY(price: a.price, currency: a.currency)
                let pb = approxCNY(price: b.price, currency: b.currency)
                switch (pa, pb) {
                case let (x?, y?) where x != y: return x > y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.date != b.date ? a.date > b.date : a.title < b.title
                }
            }
        case .priceAsc:
            return filtered.sorted { a, b in
                let pa = approxCNY(price: a.price, currency: a.currency)
                let pb = approxCNY(price: b.price, currency: b.currency)
                switch (pa, pb) {
                case let (x?, y?) where x != y: return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                default: return a.date != b.date ? a.date > b.date : a.title < b.title
                }
            }
        case .titleAsc:
            return filtered.sorted { a, b in
                let cmp = a.title.localizedStandardCompare(b.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return a.date > b.date
            }
        }
    }
}
