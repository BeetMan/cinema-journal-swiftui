import Foundation
import Testing
@testable import MovieTrackerCore

private func rec(_ title: String, _ date: String, cinema: String = "", region: String = "", updatedAt: Int64 = 1) -> MovieRecord {
    MovieRecord(id: UUID().uuidString, title: title, date: date, cinema: cinema, region: region, updatedAt: updatedAt)
}

private func match(_ id: Int, _ title: String, year: Int? = nil) -> PosterMatch {
    PosterMatch(id: id, poster: "/\(id).jpg", title: title, year: year)
}

// MARK: - 名称

@Test func comparableNameIgnoresWidthCaseAndSpaces() {
    #expect(comparableName("万达影城（华南Mall店）") == comparableName("万达影城(华南MALL店)"))
    #expect(comparableName(" CGV 影城 ") == "cgv影城")
    #expect(cleanedName("\u{200B}记忆囚笼 ") == "记忆囚笼")
    #expect(nameSkeleton("排球少年!! 垃圾场决战") == nameSkeleton("排球少年！！垃圾场决战"))
    #expect(nameSkeleton("扫黑：决战") == nameSkeleton("扫黑·决战"))
}

@Test func typoMeansSameSoundDifferentCharacters() {
    #expect(isLikelyTypo("碟中碟8：最终清算", "碟中谍8：最终清算"))
    #expect(isLikelyTypo("当哒当：斜视", "胆大党：邪视"))
    // 两个字都不同音：不是错字
    #expect(!isLikelyTypo("解密", "记忆"))
    // 续集、上下集不算
    #expect(!isLikelyTypo("唐人街探案2", "唐人街探案3"))
    #expect(!isLikelyTypo("孤独摇滚（上）", "孤独摇滚（下）"))
    // 繁简不同不算错字
    #expect(!isLikelyTypo("奧德賽", "奥德赛"))
    #expect(!isLikelyTypo("沙丘", "沙丘"))
}

// MARK: - 影院

@Test func cinemaChainRecognizesBrands() {
    #expect(cinemaChain("万达影城（高新万达广场店）") == "万达")
    #expect(cinemaChain("CGV影城（万象城IMAX店）") == "CGV")
    #expect(cinemaChain("万象电影中心（万象前海店）") == "万象")
    #expect(cinemaChain("英皇戲院（尖沙咀iSQUARE）") == "英皇")
    #expect(cinemaChain("西安耀莱成龙影城（西咸店）") == "耀莱成龙")
    // 括号里的「万达」是商场，不是院线
    #expect(cinemaChain("鑫苑星空影城（丰禾万达店）") == "鑫苑星空")
    #expect(cinemaChain("格莱美艺术影城") == "格莱美")
    #expect(cinemaChain("开顿IMAX影城（光美老城根店）") == "开顿")
    #expect(cinemaChain("?") == "")
}

@Test func mergeSuggestionsFindSameCinema() {
    let records = [
        rec("A", "2025.07.26", cinema: "万达影城（华南Mall店）", region: "东莞"),
        rec("B", "2025.08.01", cinema: "万达影城（华南Mall店）", region: "东莞"),
        rec("C", "2026.12.20", cinema: "万达影城(华南MALL店)", region: "东莞"),
        rec("D", "2023.04.05", cinema: "CGV影城（万象城激光IMAX店）", region: "西安"),
        rec("E", "2024.04.27", cinema: "CGV影城（万象城IMAX店）", region: "西安"),
        rec("F", "2024.05.01", cinema: "CGV影城（万象城IMAX店）", region: "西安"),
        // 不同的店：名字像但地点不同
        rec("G", "2024.01.01", cinema: "万象影城（深圳湾万象城旗舰店）", region: "深圳"),
        rec("H", "2024.01.02", cinema: "万象影城（深圳万象城店）", region: "深圳"),
        rec("I", "2024.01.03", cinema: "万达影城（高新万达广场店）", region: "西安"),
        rec("J", "2024.01.04", cinema: "万达影城（碑林万达广场店）", region: "西安"),
        // 同名但在不同城市：不合并
        rec("K", "2024.01.05", cinema: "CGV影城（万象城店）", region: "青岛"),
        rec("L", "2024.01.06", cinema: "?", region: "西安"),
        rec("M", "2024.01.07", cinema: "？", region: "西安"),
    ]
    let suggestions = cinemaMergeSuggestions(records)
    #expect(suggestions == [
        CinemaMerge(reason: .sameName, names: ["万达影城（华南Mall店）", "万达影城(华南MALL店)"]),
        CinemaMerge(reason: .similarName, names: ["CGV影城（万象城IMAX店）", "CGV影城（万象城激光IMAX店）"]),
    ])
}

@Test func renamingCinemasStampsOnlyChangedRecords() {
    let a = rec("A", "2025.01.01", cinema: "甲", updatedAt: 5)
    let b = rec("B", "2025.01.02", cinema: "乙", updatedAt: 5)
    let c = rec("C", "2025.01.03", cinema: "丙", updatedAt: 5)
    let out = renamingCinemas([a, b, c], ["甲", "乙"], to: " 乙 ", now: 99)
    #expect(out.map(\.cinema) == ["乙", "乙", "丙"])
    #expect(out.map(\.updatedAt) == [99, 5, 5])
    #expect(renamingCinemas([a], ["甲"], to: "  ", now: 99) == [a])
}

@Test func settingRegionForOneCinema() {
    let a = rec("A", "2025.01.01", cinema: "甲", region: "", updatedAt: 5)
    let b = rec("B", "2025.01.02", cinema: "甲", region: "西安", updatedAt: 5)
    let c = rec("C", "2025.01.03", cinema: "乙", region: "", updatedAt: 5)
    let out = settingRegion([a, b, c], cinema: "甲", to: "西安", now: 99)
    #expect(out.map(\.region) == ["西安", "西安", ""])
    #expect(out.map(\.updatedAt) == [99, 5, 5])
}

// MARK: - 片名

@Test func renamingTitleCarriesPosterAlong() {
    let payload = SyncPayload(
        records: [rec("碟中碟8", "2025.05.30", updatedAt: 5), rec("碟中碟8", "2026.01.02", updatedAt: 5), rec("别的", "2025.01.01", updatedAt: 5)],
        posters: ["碟中碟8|2025": PosterEntry(match: match(1, "碟中谍8"), updatedAt: 0)]
    )
    let out = renamingTitle(payload, from: "碟中碟8", to: "碟中谍8", now: 99)
    #expect(out.records.map(\.title) == ["碟中谍8", "碟中谍8", "别的"])
    #expect(out.records.map(\.updatedAt) == [99, 99, 5])
    #expect(out.posters["碟中谍8|2025"]?.match == match(1, "碟中谍8"))
    #expect(out.posters["碟中谍8|2025"]?.updatedAt == 99)
    // 旧条目留着：别的设备上可能还有旧片名的记录没同步过来
    #expect(out.posters["碟中碟8|2025"] != nil)
}

@Test func renamingTitleKeepsExistingPosterOfNewTitle() {
    let payload = SyncPayload(
        records: [rec("沙丘 2", "2024.03.08"), rec("沙丘2", "2024.04.01")],
        posters: [
            "沙丘 2|2024": PosterEntry(match: match(1, "沙丘2"), updatedAt: 0),
            "沙丘2|2024": PosterEntry(match: match(2, "沙丘2"), updatedAt: 7),
        ]
    )
    let out = renamingTitle(payload, from: "沙丘 2", to: "沙丘2", now: 99)
    #expect(out.posters["沙丘2|2024"]?.match?.id == 2)
    #expect(out.posters["沙丘2|2024"]?.updatedAt == 7)
}

@Test func renamingTitleLetsUnmatchedTitleSearchAgain() {
    let payload = SyncPayload(
        records: [rec("错字片", "2025.01.01")],
        posters: ["错字片|2025": PosterEntry(match: nil, updatedAt: 0)]
    )
    let out = renamingTitle(payload, from: "错字片", to: "对的片", now: 99)
    #expect(out.posters["对的片|2025"] == nil)
    #expect(postersToMatch(records: out.records, posters: out.posters).map(\.key) == ["对的片|2025"])
}

@Test func settingPosterUpdatesEveryYearOfTheFilm() {
    let payload = SyncPayload(
        records: [rec("情书", "2021.05.20"), rec("情书", "2025.02.14")],
        posters: [
            "情书|2025": PosterEntry(match: match(1, "电子情书"), updatedAt: 0),
            "情书|2021": PosterEntry(match: match(1, "电子情书"), updatedAt: 0),
        ]
    )
    let out = settingPoster(payload, title: "情书", match: match(2, "情书", year: 1995), now: 99)
    #expect(out.posters["情书|2021"]?.match?.id == 2)
    #expect(out.posters["情书|2025"]?.match?.id == 2)
    #expect(out.posters.values.allSatisfy { $0.updatedAt == 99 })
}

@Test func findPosterEntryPrefersExactThenNearestYear() {
    let posters: PosterEntries = [
        "片|2020": PosterEntry(match: match(1, "片"), updatedAt: 0),
        "片|2024": PosterEntry(match: match(2, "片"), updatedAt: 0),
        "片子|2023": PosterEntry(match: match(3, "片子"), updatedAt: 0),
    ]
    #expect(findPosterEntry(posters, title: "片", year: 2024)?.match?.id == 2)
    #expect(findPosterEntry(posters, title: "片", year: 2023)?.match?.id == 2)
    #expect(findPosterEntry(posters, title: "片", year: 2022)?.match?.id == 1)
    #expect(findPosterEntry(posters, title: "片子", year: 2020)?.match?.id == 3)
    #expect(findPosterEntry(posters, title: "片儿", year: 2020) == nil)
}

@Test func titleReportFindsTyposVariantsAndOddMatches() {
    let records = [
        rec("碟中碟8：最终清算", "2025.05.30"),
        rec("沙丘 2", "2024.03.08"), rec("沙丘 2", "2024.03.20"), rec("沙丘2", "2024.04.01"),
        rec("天堂电影院", "2024.06.01"),
        rec("流浪地球 2", "2023.01.22"),
        rec("温泉屋的小老板娘", "2018.09.21"),
        rec("当哒当：斜视", "2025.09.12"),
        rec("奧德賽", "2026.07.17"),
    ]
    let posters: PosterEntries = [
        "碟中碟8：最终清算|2025": PosterEntry(match: match(1, "碟中谍8：最终清算"), updatedAt: 0),
        "沙丘 2|2024": PosterEntry(match: match(2, "沙丘2"), updatedAt: 0),
        "沙丘2|2024": PosterEntry(match: match(2, "沙丘2"), updatedAt: 0),
        "天堂电影院|2024": PosterEntry(match: match(3, "最后一场胶片电影放映"), updatedAt: 0),
        "流浪地球 2|2023": PosterEntry(match: match(4, "流浪地球2"), updatedAt: 0),
        // 手动选过的：译名不同不再提示
        "温泉屋的小老板娘|2018": PosterEntry(match: match(5, "年轻的老板娘是小学生！"), updatedAt: 9),
        // 手动选过的同音错字仍提示
        "当哒当：斜视|2025": PosterEntry(match: match(6, "胆大党：邪视"), updatedAt: 9),
        "奧德賽|2026": PosterEntry(match: match(7, "奥德赛"), updatedAt: 0),
    ]
    let report = titleReport(records: records, posters: posters)
    #expect(report.fixes == [
        TitleFix(reason: .typo, titles: ["碟中碟8：最终清算"], suggested: "碟中谍8：最终清算"),
        TitleFix(reason: .typo, titles: ["当哒当：斜视"], suggested: "胆大党：邪视"),
        TitleFix(reason: .variant, titles: ["沙丘 2", "沙丘2"], suggested: "沙丘 2"),
    ])
    #expect(report.reviews == [
        MatchReview(title: "天堂电影院", match: match(3, "最后一场胶片电影放映"), related: false),
    ])
}

@Test func wandaChainLogoSwitchesByRebrandDate() {
    #expect(chainLogoName("万达", on: "2026.04.19") == "chain-wanda")
    #expect(chainLogoName("万达", on: "2024.08.01") == "chain-wanda")
    #expect(chainLogoName("万达", on: "2026.04.20") == "chain-wanda-rtime")
    #expect(chainLogoName("万达", on: "2026-04-20") == "chain-wanda-rtime")
    #expect(chainLogoName("万达", on: "2026.05.01") == "chain-wanda-rtime")
    #expect(chainLogoName("万达") == "chain-wanda-rtime")
    #expect(chainLogoName("万达", on: "") == "chain-wanda-rtime")
    #expect(chainLogoName("博纳", on: "2020.01.01") == "chain-bona")
}
