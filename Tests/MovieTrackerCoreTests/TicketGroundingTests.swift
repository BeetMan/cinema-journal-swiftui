import Testing
@testable import MovieTrackerCore

private let history = [
    MovieRecord(title: "沙丘3", date: "2026.12.01", format: "IMAX 2D", cinema: "万达影城 (华南 MALL 店)",
                hall: "激光IMAX厅", seat: "7排8座", special: "IMAX GT", region: "东莞"),
    MovieRecord(title: "奥德赛", date: "2026.07.20", format: "IMAX 2D", cinema: "万达影城 (华南 MALL 店)",
                hall: "激光IMAX厅", seat: "6排9座", special: "IMAX GT", region: "东莞"),
    MovieRecord(title: "星海归途", date: "2026.05.02", format: "2D", cinema: "万达影城 (华南 MALL 店)",
                hall: "3号厅", seat: "5排5座", region: "东莞"),
    MovieRecord(title: "星海归途", date: "2026.05.09", format: "2D", cinema: "万达影城 (华南 MALL 店)",
                hall: "3号厅", seat: "5排6座", special: "LUXE 巨幕", region: "东莞"),
    MovieRecord(title: "长夜", date: "2026.03.01", format: "2D", cinema: "示例影城（测试广场店）",
                hall: "1号厅", seat: "1排1座", region: "深圳"),
]

private func draft(title: String = "", cinema: String = "", hall: String = "", city: String = "") -> TicketDraft {
    var d = TicketDraft()
    d.title = title
    d.date = "2026.12.20"
    d.cinema = cinema
    d.hall = hall
    d.city = city
    return d
}

@Test func knownNamesRememberSpecialHallsByMajority() {
    let known = KnownNames(records: history)
    #expect(known.specialByHall["万达影城 (华南 MALL 店)|激光IMAX厅"] == "IMAX GT")
    // 一次普通、一次 LUXE：不算这个厅的特效
    #expect(known.specialByHall["万达影城 (华南 MALL 店)|3号厅"] == nil)
    #expect(known.titles.first == "星海归途")
    #expect(known.hallsByCinema["万达影城 (华南 MALL 店)"] == ["激光IMAX厅", "3号厅"])
}

@Test func groundingUsesYourSpellingAndRemembersTheHall() {
    var scanned = draft(title: "沙丘 3", cinema: "万达影城（东莞华南MALL店）", hall: "IMAX激光厅")
    scanned.uncertain = [.title]
    let g = groundTicket(scanned, known: KnownNames(records: history))
    #expect(g.draft.title == "沙丘3")
    // 猜出的片名是记过的片，不再标没把握
    #expect(!g.draft.uncertain.contains(.title))
    #expect(g.draft.cinema == "万达影城 (华南 MALL 店)")
    #expect(g.cinemaNote == .replaced(original: "万达影城（东莞华南MALL店）"))
    #expect(g.draft.hall == "激光IMAX厅")
    #expect(g.draft.special == "IMAX GT")
    #expect(g.rememberedSpecial)
    #expect(g.draft.uncertain.contains(.special))
    #expect(g.region == "东莞")
    #expect(g.recognized.cinema == "万达影城（东莞华南MALL店）")
}

@Test func groundingKeepsASpecialHallFromTheTicket() {
    var d = draft(cinema: "万达影城(华南MALL店)", hall: "激光IMAX厅")
    d.special = "IMAX 激光"
    let g = groundTicket(d, known: KnownNames(records: history))
    #expect(g.draft.special == "IMAX 激光")
    #expect(!g.rememberedSpecial)
    #expect(g.cinemaNote == nil)
}

@Test func groundingNewCinemaUsesTheTicketCity() {
    let g = groundTicket(draft(cinema: "博纳影城（滨江店）", city: "杭州"), known: KnownNames(records: history))
    #expect(g.draft.cinema == "博纳影城（滨江店）")
    #expect(g.cinemaNote == nil)
    #expect(g.region == "杭州")
}

@Test func groundingOnlySuggestsAShortBranchMatch() {
    let records = history + [MovieRecord(title: "长夜", date: "2026.01.01", cinema: "万达影城（宝安大仟里店）")]
    let g = groundTicket(draft(cinema: "万达影城（宝安店）"), known: KnownNames(records: records))
    #expect(g.draft.cinema == "万达影城（宝安店）")
    #expect(g.cinemaNote == .suggestion("万达影城（宝安大仟里店）"))
}

@Test func aliasesAreLearnedAppliedAndForgotten() {
    var aliases = TicketAliases()
    let recognized = draft(title: "星海归逢", cinema: "WANDA CINEMA 华南", hall: "3厅")
    var saved = MovieRecord(title: "星海归途", date: "2026.12.20", cinema: "万达影城 (华南 MALL 店)", hall: "3号厅")
    let learned = aliases.learn(recognized: recognized, saved: saved)
    #expect(learned)

    let g = groundTicket(recognized, known: KnownNames(records: history), aliases: aliases)
    #expect(g.draft.title == "星海归途")
    #expect(g.draft.cinema == "万达影城 (华南 MALL 店)")
    #expect(g.cinemaNote == .remembered(original: "WANDA CINEMA 华南"))
    #expect(g.draft.hall == "3号厅")

    // 照认出的样子保存：之前记的改法作废
    saved.title = "星海归逢"
    let forgot = aliases.learn(recognized: recognized, saved: saved)
    #expect(forgot)
    #expect(aliases.titles.isEmpty)
    #expect(!aliases.cinemas.isEmpty)
    let again = aliases.learn(recognized: recognized, saved: saved)
    #expect(!again)
}

@Test func applyingANewTicketOverwritesOnlyRecognizedFields() {
    var r = MovieRecord(title: "", date: "2026.12.17", format: "2D", seat: "手填的", note: "自己写的")
    var d = draft(title: "星海归途", cinema: "示例影城")
    d.format = "IMAX 2D"
    d.price = 45
    let changed = d.apply(to: &r, region: "深圳", fillingGaps: false)
    #expect(r.title == "星海归途")
    #expect(r.date == "2026.12.20")
    #expect(r.seat == "手填的")
    #expect(r.note == "自己写的")
    #expect(r.region == "深圳")
    #expect(changed == [.title, .date, .cinema, .format, .price, .city])
}

@Test func completingARecordFillsOnlyItsGaps() {
    var planned = MovieRecord(title: "星海归途", date: "2026.12.?", format: "2D", cinema: "示例影城（测试广场店）", region: "深圳")
    var d = draft(title: "星海归途", cinema: "万达影城", hall: "5号厅")
    d.seat = "7排8座"
    d.format = "IMAX 2D"
    d.price = 45
    d.currency = "HKD"
    let changed = d.apply(to: &planned, region: "东莞", fillingGaps: true)
    #expect(planned.date == "2026.12.20")
    #expect(planned.cinema == "示例影城（测试广场店）")
    #expect(planned.region == "深圳")
    #expect(planned.hall == "5号厅")
    #expect(planned.seat == "7排8座")
    #expect(planned.format == "IMAX 2D")
    #expect(planned.price == 45)
    #expect(planned.currency == "HKD")
    #expect(changed == [.date, .hall, .seat, .format, .price, .currency])

    // 影院「?」、地区「未知」也算空着
    var unknown = MovieRecord(title: "星海归途", date: "2018.07.?", format: "2D", cinema: "?", region: "未知")
    let filled = d.apply(to: &unknown, region: "东莞", fillingGaps: true)
    #expect(unknown.cinema == "万达影城")
    #expect(unknown.region == "东莞")
    #expect(filled.isSuperset(of: [.cinema, .city]))

    // 已经齐全的记录没什么可补
    var full = planned
    let nothing = d.apply(to: &full, region: "东莞", fillingGaps: true)
    #expect(nothing.isEmpty)
}

@Test func titleAliasOnlyForMisreads() {
    var aliases = TicketAliases()
    let wrongLine = draft(title: "限时优惠")
    aliases.learn(recognized: wrongLine, saved: MovieRecord(title: "星海归途", date: "2026.12.20"))
    #expect(aliases.titles.isEmpty)
    aliases.learn(recognized: draft(title: "星海归逢"), saved: MovieRecord(title: "星海归途", date: "2026.12.20"))
    #expect(aliases.titles == [comparableName("星海归逢"): "星海归途"])
}
