import Foundation

// 认出的票按你自己的记录校正：片名、影院、影厅用你记过的写法，特效厅按这个厅以前的记录补，
// 新影院用票上的城市当地区。都只影响表单里先填什么，保存前你都能改

/// 你记过的名字
public struct KnownNames: Sendable {
    public var titles: [String]
    /// 按去的次数排
    public var cinemas: [String]
    public var regionByCinema: [String: String]
    public var hallsByCinema: [String: [String]]
    /// 「影院|影厅」→ 这个厅多数记录标的特效厅
    public var specialByHall: [String: String]

    public init(
        titles: [String] = [],
        cinemas: [String] = [],
        regionByCinema: [String: String] = [:],
        hallsByCinema: [String: [String]] = [:],
        specialByHall: [String: String] = [:]
    ) {
        self.titles = titles
        self.cinemas = cinemas
        self.regionByCinema = regionByCinema
        self.hallsByCinema = hallsByCinema
        self.specialByHall = specialByHall
    }

    public init(records: [MovieRecord]) {
        self.init(
            titles: rankedValues(records.map(\.title)),
            cinemas: rankedValues(records.map(\.cinema).filter { !isUnknownCinema($0) }),
            regionByCinema: learnRegionMap(records)
        )
        var halls: [String: [String]] = [:]
        var specials: [String: [String]] = [:]
        for r in records where !r.cinema.isEmpty && !r.hall.isEmpty {
            halls[r.cinema, default: []].append(r.hall)
            specials[Self.hallKey(r.cinema, r.hall), default: []].append(r.special ?? "")
        }
        hallsByCinema = halls.mapValues { rankedValues($0) }
        // 没标特效厅的记录也算一票：这个厅多数时候是普通场就不补
        specialByHall = specials.compactMapValues { values in
            let counts = Dictionary(values.map { ($0, 1) }, uniquingKeysWith: +)
            guard let top = rankedValues(values).first, !top.isEmpty,
                  counts[top, default: 0] > counts["", default: 0] else { return nil }
            return top
        }
    }

    static func hallKey(_ cinema: String, _ hall: String) -> String { "\(cinema)|\(hall)" }
}

/// 改过的识别结果：下次认出同样的字直接用改后的写法。只存在本机，不同步
public struct TicketAliases: Codable, Equatable, Sendable {
    public var titles: [String: String] = [:]
    public var cinemas: [String: String] = [:]
    /// 键是「影院|认出的影厅」
    public var halls: [String: String] = [:]

    public init() {}

    func title(for recognized: String) -> String? { titles[comparableName(recognized)] }
    func cinema(for recognized: String) -> String? { cinemas[comparableName(recognized)] }
    func hall(for recognized: String, at cinema: String) -> String? {
        halls[KnownNames.hallKey(cinema, comparableName(recognized))]
    }

    /// 保存时对照：认出的写法被改成了别的，记下来；改回认出的样子就删掉。返回有没有变
    @discardableResult
    public mutating func learn(recognized: TicketDraft, saved: MovieRecord) -> Bool {
        let before = self
        // 片名只记错字式的改法：本机猜错了行（比如把广告语当片名）改成别的片，下次不能照搬
        let a = nameSkeleton(recognized.title), b = nameSkeleton(saved.title)
        let misread = a.contains(b) || b.contains(a) || bigramSimilarity(a, b) >= 0.5
        Self.remember(&titles, recognized.title, misread ? saved.title : "")
        Self.remember(&cinemas, recognized.cinema, saved.cinema)
        if !saved.cinema.isEmpty, !recognized.hall.isEmpty {
            let key = KnownNames.hallKey(saved.cinema, comparableName(recognized.hall))
            if saved.hall.isEmpty || comparableName(saved.hall) == comparableName(recognized.hall) {
                halls[key] = nil
            } else {
                halls[key] = saved.hall
            }
        }
        return self != before
    }

    private static func remember(_ table: inout [String: String], _ recognized: String, _ saved: String) {
        let key = comparableName(recognized)
        guard !key.isEmpty else { return }
        if saved.isEmpty || comparableName(saved) == key {
            table[key] = nil
        } else {
            table[key] = saved
            // 别让表无限长：最多记 300 条，多了丢掉任意一条旧的
            if table.count > 300, let drop = table.keys.first(where: { $0 != key }) { table[drop] = nil }
        }
    }
}

/// 校正后的票和要告诉用户的事
public struct GroundedTicket: Equatable, Sendable {
    public enum CinemaNote: Equatable, Sendable {
        /// 换成了你记过的写法，票面原样是 original
        case replaced(original: String)
        /// 按你上次的改法换的，票面原样是 original
        case remembered(original: String)
        /// 可能是你去过的这家，只提示
        case suggestion(String)
    }

    /// 校正后的内容
    public var draft: TicketDraft
    /// 认出来的原样（记改法用）
    public var recognized: TicketDraft
    public var cinemaNote: CinemaNote?
    /// 特效厅是按这个厅以前的记录补的
    public var rememberedSpecial = false
    /// 地区：去过的影院用记过的地区，新影院用票上的城市
    public var region = ""
}

public func groundTicket(_ scanned: TicketDraft, known: KnownNames, aliases: TicketAliases = TicketAliases()) -> GroundedTicket {
    var d = scanned
    var result = GroundedTicket(draft: scanned, recognized: scanned)

    if !d.title.isEmpty {
        // 猜出的片名正好是你记过的片：多半没猜错
        if let alias = aliases.title(for: d.title) {
            d.title = alias
            d.uncertain.remove(.title)
        } else if let hit = matchTitle(d.title, among: known.titles) {
            d.title = hit
            d.uncertain.remove(.title)
        }
    }

    if !d.cinema.isEmpty {
        if let alias = aliases.cinema(for: d.cinema) {
            if comparableName(alias) != comparableName(d.cinema) { result.cinemaNote = .remembered(original: d.cinema) }
            d.cinema = alias
            d.uncertain.remove(.cinema)
        } else {
            switch matchCinema(d.cinema, among: known.cinemas, city: d.city, regionByCinema: known.regionByCinema) {
            case .same(let name):
                d.cinema = name
                d.uncertain.remove(.cinema)
            case .likely(let name):
                result.cinemaNote = .replaced(original: d.cinema)
                d.cinema = name
            case .maybe(let name):
                result.cinemaNote = .suggestion(name)
            case .none:
                break
            }
        }
    }

    if !d.hall.isEmpty, !d.cinema.isEmpty {
        if let alias = aliases.hall(for: d.hall, at: d.cinema) {
            d.hall = alias
        } else if let hit = matchHall(d.hall, among: known.hallsByCinema[d.cinema] ?? []) {
            d.hall = hit
        }
    }

    if d.special == nil, !d.cinema.isEmpty, !d.hall.isEmpty,
       let special = known.specialByHall[KnownNames.hallKey(d.cinema, d.hall)] {
        d.special = special
        d.uncertain.insert(.special)
        result.rememberedSpecial = true
    }

    result.region = known.regionByCinema[d.cinema] ?? d.city
    result.draft = d
    return result
}

extension TicketDraft {
    /// 认出的内容并进一条记录，返回改了哪些栏。
    /// 新增时（fillingGaps 为 false）认出的栏都填上，认不出的不动，免得把已经填好的清掉；
    /// 补全已有记录时（true）只填那条空着的栏，日期只在那条没写到哪天时换成票上的
    public func apply(to r: inout MovieRecord, region: String = "", fillingGaps: Bool) -> Set<TicketField> {
        var changed: Set<TicketField> = []
        /// blank：那条里这样的值也算空着（影院「?」、地区「未知」）
        func set(
            _ path: WritableKeyPath<MovieRecord, String>, _ value: String, _ field: TicketField,
            blank: (String) -> Bool = { $0.isEmpty }
        ) {
            let current = r[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, current != value, !(fillingGaps && !blank(current)) else { return }
            r[keyPath: path] = value
            changed.insert(field)
        }
        set(\.title, title, .title)
        if !date.isEmpty, r.date != date, !fillingGaps || r.date.isEmpty || r.date.hasSuffix("?") {
            r.date = date
            changed.insert(.date)
        }
        set(\.cinema, cinema, .cinema, blank: { $0.isEmpty || isUnknownCinema($0) })
        set(\.hall, hall, .hall)
        set(\.seat, seat, .seat)
        set(\.region, region, .city, blank: { $0.isEmpty || $0 == "未知" })
        // 制式总有值：补全时只换掉默认的 2D
        if !format.isEmpty, r.format != format, !fillingGaps || r.format.isEmpty || r.format == "2D" {
            r.format = format
            changed.insert(.format)
        }
        if let price, r.price != price, !fillingGaps || r.price == nil {
            r.price = price
            changed.insert(.price)
            if r.currency != currency {
                r.currency = currency
                changed.insert(.currency)
            }
        } else if !fillingGaps, price == nil, r.price == nil, r.currency != currency {
            r.currency = currency
        }
        if let special, r.special != special, !fillingGaps || r.special == nil {
            r.special = special
            changed.insert(.special)
        }
        if let note, r.note != note, !fillingGaps || r.note == nil {
            r.note = note
            changed.insert(.note)
        }
        return changed
    }
}
