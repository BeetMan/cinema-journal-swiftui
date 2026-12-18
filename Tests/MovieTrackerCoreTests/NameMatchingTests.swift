import Testing
@testable import MovieTrackerCore

private let cinemas = [
    "万达影城 (华南 MALL 店)",
    "CGV影城（万象城IMAX店）",
    "CGV影城（万象天地店）",
    "万达影城（宝安大仟里店）",
    "奥斯卡熙地港国际影城",
]

@Test func cinemaSameNameUsesTheKnownSpelling() {
    #expect(matchCinema("万达影城(华南MALL店)", among: cinemas) == .same("万达影城 (华南 MALL 店)"))
    // 只差标点（少了括号）
    #expect(matchCinema("万达影城华南MALL店", among: cinemas) == .same("万达影城 (华南 MALL 店)"))
}

@Test func cinemaWithCityPrefixIsLikelyTheSame() {
    #expect(matchCinema("万达影城（东莞华南MALL店）", among: cinemas) == .likely("万达影城 (华南 MALL 店)"))
    // 激光、IMAX 这些字眼不算
    #expect(matchCinema("CGV影城（万象城激光IMAX店）", among: cinemas) == .likely("CGV影城（万象城IMAX店）"))
}

@Test func cinemaWithShortSharedBranchIsOnlyAHint() {
    // 「宝安」只占「宝安大仟里」的四成：可能是两家
    #expect(matchCinema("万达影城（宝安店）", among: cinemas) == .maybe("万达影城（宝安大仟里店）"))
}

@Test func cinemaDifferentBranchOrCityIsNotMatched() {
    #expect(matchCinema("CGV影城（欢乐海岸店）", among: cinemas) == .none)
    #expect(matchCinema("博纳影城（华南MALL店）", among: cinemas) == .none)
    let regions = ["万达影城 (华南 MALL 店)": "东莞"]
    #expect(matchCinema("万达影城（广州华南MALL店）", among: cinemas, city: "广州", regionByCinema: regions) == .none)
    #expect(matchCinema("?", among: cinemas) == .none)
}

@Test func hallMatchesSpellingAndWordOrder() {
    let halls = ["激光IMAX厅", "3号厅", "12号激光厅"]
    #expect(matchHall("IMAX激光厅", among: halls) == "激光IMAX厅")
    #expect(matchHall("3厅", among: halls) == "3号厅")
    #expect(matchHall("3号 厅", among: halls) == "3号厅")
    // 数字顺序不同是另一个厅
    #expect(matchHall("21号激光厅", among: halls) == nil)
    #expect(matchHall("IMAX厅", among: halls) == nil)
}

@Test func titleMatchesSpacingPunctuationAndTraditional() {
    let titles = ["沙丘3", "排球少年!! 垃圾场决战", "奥德赛"]
    #expect(matchTitle("沙丘 3", among: titles) == "沙丘3")
    #expect(matchTitle("排球少年！！垃圾场决战", among: titles) == "排球少年!! 垃圾场决战")
    #expect(matchTitle("奧德賽", among: titles) == "奥德赛")
    #expect(matchTitle("沙丘2", among: titles) == nil)
}
