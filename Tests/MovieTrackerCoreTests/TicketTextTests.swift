import Foundation
import CoreGraphics
import Testing
@testable import MovieTrackerCore

// 前 11 条移植自网页版 src/lib/ocr.test.ts（日期改成补零的写法），后面是原生版补的规则

private func line(_ text: String, _ y0: CGFloat, _ height: CGFloat) -> OCRLine {
    OCRLine(text: text, box: CGRect(x: 0, y: y0, width: 100, height: height))
}

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

@Test func ocrTaopiaopiaoStyleTicketFillsEveryField() {
    let text = "流浪地球3 2026年8月15日 19:30 万达影城（CBD万达广场店） 1号激光IMAX厅 5排13座 实付：¥68.00 淘票票 取票码 1234"
    let lines = [
        line("流浪地球3", 10, 40),
        line("2026年8月15日 19:30", 60, 20),
        line("万达影城（CBD万达广场店）", 90, 20),
        line("1号激光IMAX厅 5排13座", 120, 20),
        line("实付：¥68.00", 150, 20),
    ]
    let r = TicketText.parse(text, lines: lines)
    #expect(r.title == "流浪地球3")
    #expect(r.date == "2026.08.15")
    #expect(r.cinema == "万达影城（CBD万达广场店）")
    #expect(r.seat == "5排13座")
    #expect(r.price == 68)
    #expect(r.currency == "CNY")
    #expect(r.format == "IMAX 2D")
    #expect(r.hall == "1号激光IMAX厅")
}

@Test func ocrDateWrittenThreeWays() {
    #expect(TicketText.parse("2026年8月15日 某影城", lines: []).date == "2026.08.15")
    #expect(TicketText.parse("2026-08-15 某影城", lines: []).date == "2026.08.15")
    #expect(TicketText.parse("2026.08.15 某影城", lines: []).date == "2026.08.15")
}

@Test func ocrSeatsMergedWithoutDuplicates() {
    #expect(TicketText.parse("5排13座 5排14座 5排13座 某影城", lines: []).seat == "5排13座 5排14座")
}

@Test func ocrHongKongDollarTicket() {
    let r = TicketText.parse("某電影 2026年1月1日 百老匯戲院 HK$110", lines: [])
    #expect(r.price == 110)
    #expect(r.currency == "HKD")
}

@Test func ocrPricePrefersAmountPaid() {
    let r = TicketText.parse("票价¥45 服务费¥5 实付¥50 某影城", lines: [])
    #expect(r.price == 50)
    #expect(!r.uncertain.contains(.price))
}

@Test func ocrOldDolbyCinemaLabelUsesNewFormat() {
    let r = TicketText.parse("某片 2026年1月1日 某影城 杜比影院 3D", lines: [])
    #expect(r.format == "杜比视界 3D")
    #expect(r.special == "杜比影院")
}

@Test func ocrCinityLedBeatsCinity() {
    let r = TicketText.parse("某片 2026年1月1日 某影城 CINITY LED厅", lines: [])
    #expect(r.format == "CINITY LED 2D")
    #expect(r.special == "CINITY LED")
}

@Test func ocrImaxLeavesSpecialHallToTheUser() {
    let r = TicketText.parse("某片 2026年1月1日 某影城 IMAX 3D", lines: [])
    #expect(r.format == "IMAX 3D")
    #expect(r.special == nil)
}

@Test func ocrDolbyAtmosHallSetsSpecialOnly() {
    let r = TicketText.parse("某片 2026年1月1日 某影城 杜比全景声厅 3D", lines: [])
    #expect(r.format == "3D")
    #expect(r.special == "杜比全景声厅")

    let cinity = TicketText.parse("某片 2026年1月1日 某影城 CINITY 3D 全景声", lines: [])
    #expect(cinity.format == "CINITY 3D")
    #expect(cinity.special == "CINITY")
}

@Test func ocrSpecialScienceAndFilmFormats() {
    let imaxFilm = TicketText.parse("奥本海默 2024年1月1日 某影城 IMAX 70mm 胶片", lines: [])
    #expect(imaxFilm.format == "IMAX 70mm 胶片")
    #expect(imaxFilm.special == "IMAX GT 胶片")

    let imaxDome = TicketText.parse("宇宙探秘 2024年1月1日 科技馆 IMAX 球幕 2D", lines: [])
    #expect(imaxDome.format == "IMAX 2D")
    #expect(imaxDome.special == "IMAX 球幕")

    let dome = TicketText.parse("穹顶星空 2024年1月1日 天文馆 球幕影院 2D", lines: [])
    #expect(dome.format == "球幕 2D")
    #expect(dome.special == "球幕影院")

    let film35 = TicketText.parse("花样年华 2024年1月1日 资料馆 35mm 胶片", lines: [])
    #expect(film35.format == "35mm 胶片")
    #expect(film35.special == nil)
}

@Test func ocrEventKeywordsGoToNote() {
    let note = TicketText.parse("某片 2026年1月1日 某影城 超前点映场 主创路演", lines: []).note ?? ""
    #expect(note.contains("点映"))
    #expect(note.contains("路演"))
}

@Test func ocrTitleIsTheLargestLineNearTheTop() {
    let lines = [
        line("淘票票", 0, 20),
        line("长安的荔枝", 30, 44),
        line("2026年8月1日", 90, 18),
        line("幸福蓝海影城（江宁店）", 120, 18),
    ]
    let r = TicketText.parse(lines.map(\.text).joined(separator: " "), lines: lines)
    #expect(r.title == "长安的荔枝")
    #expect(r.uncertain.contains(.title))
}

@Test func ocrNoiseLineIsNotATitle() {
    let lines = [line("取票二维码", 0, 30), line("2026年8月1日", 40, 18)]
    #expect(TicketText.parse(lines.map(\.text).joined(separator: " "), lines: lines).title == "")
}

// MARK: - 原生版补的规则

@Test func ocrMonthDayOnlyInfersTheYear() {
    let today = day(2026, 12, 18)
    let soon = TicketText.parse("沙丘3 12月20日 周日 19:30 某影城", lines: [], today: today)
    #expect(soon.date == "2026.12.20")
    #expect(soon.uncertain.contains(.date))
    #expect(TicketText.parse("11月3日 某影城", lines: [], today: today).date == "2026.11.03")
    // 年初看到一张六月的票：是去年的；两个月内的是今年还没看的
    #expect(TicketText.parse("6月1日 某影城", lines: [], today: day(2026, 1, 10)).date == "2025.06.01")
    #expect(TicketText.parse("3月1日 某影城", lines: [], today: day(2026, 1, 10)).date == "2026.03.01")
    #expect(TicketText.parse("2月30日 某影城", lines: [], today: today).date == "")
}

@Test func ocrPrefersScreeningDateOverOrderDate() {
    let text = "下单时间 2026-12-01 10:02 沙丘3 2026年12月20日 周日 19:30 万达影城"
    #expect(TicketText.parse(text, lines: []).date == "2026.12.20")
    // 都没有星期、时间时取先出现的（与网页版一致）
    #expect(TicketText.parse("2026.08.15 2026.08.16", lines: []).date == "2026.08.15")
}

@Test func ocrCinemaLabelIsStripped() {
    let lines = [line("影院：万达影城(华南MALL店)", 0, 20)]
    #expect(TicketText.parse("影院：万达影城(华南MALL店)", lines: lines).cinema == "万达影城（华南MALL店）")
}

@Test func ocrThreeDimensionsWrittenWithoutSpace() {
    #expect(TicketText.parse("某影城 IMAX3D", lines: []).format == "IMAX 3D")
    #expect(TicketText.parse("某影城 中国巨幕3D厅", lines: []).format == "中国巨幕 CGS 3D")
    #expect(TicketText.parse("某影城 4DX厅", lines: []).format == "4DX 2D")
}

@Test func ocrLooseOrMissingPriceIsUncertain() {
    let r = TicketText.parse("某影城 ¥39.9", lines: [])
    #expect(r.price == 39.9)
    #expect(r.uncertain.contains(.price))
}

@Test func ocrFindsAKnownCity() {
    let r = TicketText.parse("万达影城（东莞华南MALL店）", lines: [], knownRegions: ["东", "深圳", "东莞"])
    #expect(r.city == "东莞")
    #expect(TicketText.parse("某影城", lines: [], knownRegions: ["深圳"]).city == "")
}

@Test func ocrTimeAndCodeLinesAreNotTitles() {
    // 放映时间字最大、还在最上面，按网页版的规则会被当成片名
    let lines = [
        line("19:30", 0, 50),
        line("沙丘3", 60, 50),
        line("1234 5678", 120, 40),
        line("某影城", 200, 20),
        line("5排6座", 230, 20),
        line("2026年12月20日", 260, 20),
        line("实付 ¥50", 290, 20),
    ]
    #expect(TicketText.parse(lines.map(\.text).joined(separator: " "), lines: lines).title == "沙丘3")
}
