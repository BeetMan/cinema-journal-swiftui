import Foundation
import CoreGraphics

/// 本机文字识别读出的一行字，和它在图里的位置（左上角为原点；单位不限，只用来比大小、比上下）
public struct OCRLine: Equatable, Sendable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }
}

/// 票面文字按规则解析成各栏：本机识别（不用 AI）时用。
/// 规则移植自网页版 src/lib/ocr.ts 的 parseTicketText，另外补了几条：
/// - 只有「12月20日」没有年份时按今天推年份（淘票票、猫眼的场次常这样写）
/// - 有好几个日期时挑后面跟着星期或时间、前面不是「下单」「支付」的那个，免得拿成购票日期
/// - 「IMAX3D」这种连写也认得出 3D；影院那行去掉「影院：」这类标签
/// - 票面上出现去过的城市时填进 city
public enum TicketText {
    public static func parse(
        _ fullText: String,
        lines: [OCRLine],
        knownRegions: [String] = [],
        today: Date = .now
    ) -> TicketDraft {
        let text = fullText
            .replacingOccurrences(of: "(", with: "（")
            .replacingOccurrences(of: ")", with: "）")
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)

        var draft = TicketDraft()

        // 日期
        if let date = screeningDate(in: text) {
            draft.date = date
        } else if let m = text.firstMatch("(\\d{1,2})\\s*月\\s*(\\d{1,2})\\s*日"),
                  let date = inferYear(month: Int(m[1]) ?? 0, day: Int(m[2]) ?? 0, today: today) {
            draft.date = date
            draft.uncertain.insert(.date)
        }

        // 座位：5排13座（多张合并去重）；香港票常见 C7、E11 这样的座位号
        var seats: [String] = []
        for m in text.allMatches("(\\d{1,2})\\s*排\\s*(\\d{1,2})\\s*座") {
            let seat = "\(m[1])排\(m[2])座"
            if !seats.contains(seat) { seats.append(seat) }
        }
        if seats.isEmpty {
            for m in text.allMatches("座位[:：]?\\s*([A-Z]\\d{1,2}(?:\\s+[A-Z]\\d{1,2})*)") {
                seats.append(m[1])
            }
        }
        draft.seat = seats.joined(separator: " ")

        // 票价：先找「实付 / 总价」这类（实际支付），再找「票价」（原价），最后才是随便一个 ¥xx、xx元
        let symbol = "[¥￥]|HK\\$|US\\$|NT\\$|MOP\\$?"
        let number = "(\\d+(?:\\.\\d{1,2})?)"
        let labelled = text.firstMatch("(?:实付|总价|合计|应付|金额)[^0-9]{0,8}(?:\(symbol))?\\s*\(number)", caseInsensitive: true)
            ?? text.firstMatch("票价[^0-9]{0,8}(?:\(symbol))?\\s*\(number)", caseInsensitive: true)
        let loose = labelled == nil
            ? text.firstMatch("(?:\(symbol))\\s*\(number)", caseInsensitive: true) ?? text.firstMatch("\(number)\\s*元")
            : nil
        if let m = labelled ?? loose, let value = Double(m[1]), value > 0, value < 20000 {
            draft.price = value
            if labelled == nil { draft.uncertain.insert(.price) }
        }

        // 币种：默认人民币，出现外币标识时换掉
        if text.matches("HK\\$|HKD|港币|港幣", caseInsensitive: true) {
            draft.currency = "HKD"
        } else if text.matches("MOP|澳门币|澳門幣", caseInsensitive: true) {
            draft.currency = "MOP"
        } else if text.matches("NT\\$|TWD|新台币|新台幣", caseInsensitive: true) {
            draft.currency = "TWD"
        } else if text.matches("US\\$|USD|美元", caseInsensitive: true) {
            draft.currency = "USD"
        }

        // 影院：含「影城 / 影院 / 戏院」的那行里最长的一段，尽量带上（分店名）
        let cinemaWords = "影城|影院|戏院|戲院|电影城|电影中心"
        for line in lines {
            var t = line.text
                .replacingOccurrences(of: "(", with: "（")
                .replacingOccurrences(of: ")", with: "）")
                .replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
            guard t.matches(cinemaWords) else { continue }
            t = t.replacingOccurrences(of: "^(?:影院|影城|电影院|影院名称|地址)[:：]", with: "", options: .regularExpression)
            if let m = t.firstMatch("([^\\s，,、]{2,30}(?:\(cinemaWords))(?:（[^）]{2,25}）)?)"),
               m[1].count > draft.cinema.count {
                draft.cinema = m[1]
            }
        }

        // 影厅：x号厅 / IMAX厅 / 杜比影院厅 / House 3
        if let m = text.firstMatch(
            "((?:\\d{1,2}号)?[A-Za-z\\u4e00-\\u9fa5+·]{0,12}?(?:激光|巨幕|杜比|全景声|IMAX|CINITY|LED|DTS|球幕|天象|环幕|飞行)?厅)"
        ), !m[1].matches("影城|影院") {
            draft.hall = m[1]
        } else if let m = text.firstMatch("House\\s*\\d+", caseInsensitive: true) {
            draft.hall = m[0]
        }

        // 制式与特效厅
        let dimension = text.matches("(?<![0-9])3D(?![A-Za-z0-9])", caseInsensitive: true) ? "3D" : "2D"
        (draft.format, draft.special) = formatAndSpecial(text, dimension: dimension)

        // 备注关键词
        let notes = ["点映", "路演", "观影团", "国语", "配音", "首映", "零点场", "包场"].filter { text.contains($0) }
        draft.note = notes.isEmpty ? nil : notes.joined(separator: " ")

        // 片名：画面上半部分字最大、又不是噪声的那一行。猜的，要核对
        draft.title = guessTitle(lines)
        if !draft.title.isEmpty { draft.uncertain.insert(.title) }

        // 城市：票面上出现了去过的城市（长的先比，「东莞」不会被「东」抢先）
        draft.city = knownRegions
            .filter { $0.count >= 2 }
            .sorted { $0.count > $1.count }
            .first { text.contains($0) } ?? ""

        return draft
    }

    // MARK: - 日期

    /// 有年份的日期里挑放映那天：后面紧跟星期或时间的加分，前面是「下单」「支付」这类的减分，一样时取先出现的
    static func screeningDate(in text: String) -> String? {
        let pattern = "(20\\d{2})\\s*[年.\\-/]\\s*(\\d{1,2})\\s*[月.\\-/]\\s*(\\d{1,2})"
        var best: (date: String, score: Int)?
        for (groups, range) in text.allMatchesWithRanges(pattern) {
            guard let month = Int(groups[2]), let day = Int(groups[3]), (1...12).contains(month), (1...31).contains(day) else {
                continue
            }
            let after = String(text[range.upperBound...].prefix(16))
            let before = String(text[..<range.lowerBound].suffix(8))
            var score = 0
            if after.matches("周[一二三四五六日天]|星期|\\d{1,2}:\\d{2}") { score += 1 }
            if before.matches("下单|购买|购票|支付|订单|付款|有效期") { score -= 2 }
            if best == nil || score > best!.score {
                best = (normalizeDate("\(groups[1]).\(month).\(day)"), score)
            }
        }
        return best?.date
    }

    /// 只有月日时推年份：今年这天在两个月以内的未来（买了还没看）或已经过去，就是今年；再远就是去年的票
    static func inferYear(month: Int, day: Int, today: Date) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let year = calendar.component(.year, from: today)
        guard let candidate = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.day, from: candidate) == day else { return nil }
        let ahead = calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: candidate).day ?? 0
        return normalizeDate("\(ahead > 62 ? year - 1 : year).\(month).\(day)")
    }

    // MARK: - 制式

    /// 与网页版一致：特效厅关键词决定制式前缀和特效厅；IMAX 看不出氙灯还是激光，特效厅留给用户
    static func formatAndSpecial(_ text: String, dimension: String) -> (format: String, special: String?) {
        if text.matches("杜比影院|杜比视界") {
            // 「杜比影院」是旧标注，制式统一记成新标注「杜比视界」
            return ("杜比视界 \(dimension)", text.contains("杜比视界") ? "杜比视界·全景声厅" : "杜比影院")
        }
        if text.matches("CINITY\\s*LED", caseInsensitive: true) { return ("CINITY LED \(dimension)", "CINITY LED") }
        if text.matches("CINITY", caseInsensitive: true) { return ("CINITY \(dimension)", "CINITY") }
        if text.matches("中国巨幕|CGS", caseInsensitive: true) { return ("中国巨幕 CGS \(dimension)", "中国巨幕 CGS") }
        if text.matches("MX4D", caseInsensitive: true) { return ("MX4D \(dimension)", "MX4D") }
        if text.matches("4DX", caseInsensitive: true) { return ("4DX \(dimension)", "4DX") }
        // LUXE、Onyx 没有专门的拷贝制式，只标特效厅
        if text.matches("LUXE", caseInsensitive: true) { return (dimension, "LUXE 巨幕") }
        if text.matches("ScreenX", caseInsensitive: true) { return ("ScreenX", "ScreenX") }
        if text.matches("Onyx", caseInsensitive: true) { return (dimension, "Onyx LED") }
        if text.matches("IMAX", caseInsensitive: true) {
            if text.matches("胶片|15/70|70\\s*mm", caseInsensitive: true) {
                return ("IMAX 70mm 胶片", "IMAX GT 胶片")
            }
            if text.matches("球幕|OMNIMAX|Dome", caseInsensitive: true) {
                return ("IMAX \(dimension)", "IMAX 球幕")
            }
            return ("IMAX \(dimension)", nil)
        }
        if text.matches("杜比全景声|全景声|Dolby\\s*Atmos", caseInsensitive: true) {
            return (dimension, "杜比全景声厅")
        }
        if text.matches("球幕|Dome", caseInsensitive: true) { return ("球幕 \(dimension)", "球幕影院") }
        if text.matches("天象") { return (dimension, "天象厅") }
        if text.matches("飞行影院") { return (dimension, "飞行影院") }
        if text.matches("环幕|弧幕|穹幕") { return (dimension, "360° 环幕") }
        if text.matches("70\\s*mm", caseInsensitive: true) { return ("70mm 胶片", nil) }
        if text.matches("35\\s*mm", caseInsensitive: true) { return ("35mm 胶片", nil) }
        if text.matches("16\\s*mm", caseInsensitive: true) { return ("16mm 胶片", nil) }
        return (dimension, nil)
    }

    // MARK: - 片名

    /// 取票页上常见、但不会是片名的字
    private static let appNoise = "淘票票|猫眼|取票|订单|票根|二维码|验票|购票|影评|想看|看过|小程序|凭此|检票|入场|副券"

    /// 画面上半部分、字高明显大于一般字、不是噪声也不是日期座位价格的那一行；字越大越靠上越像
    static func guessTitle(_ lines: [OCRLine]) -> String {
        guard !lines.isEmpty else { return "" }
        let maxY = max(lines.map(\.box.maxY).max() ?? 1, 1)
        let heights = lines.map(\.box.height).sorted()
        let median = heights[heights.count / 2] > 0 ? heights[heights.count / 2] : 1
        var best: (text: String, score: CGFloat)?
        for line in lines {
            let height = line.box.height
            let t = line.text.replacingOccurrences(of: "\\s", with: "", options: .regularExpression)
            guard (2...30).contains(t.count),
                  line.box.minY <= maxY * 0.5,
                  !t.matches(appNoise),
                  !t.matches("影城|影院|戏院|戲院|排|座|¥|￥|\\d{4}\\s*[年.\\-/]"),
                  // 时间、取票码这种纯数字符号的行不算
                  t.matches("[\\p{Han}A-Za-z]"),
                  height >= median * 1.1 else { continue }
            let score = height - line.box.minY * 0.02
            if best == nil || score > best!.score { best = (t, score) }
        }
        return best?.text ?? ""
    }
}

// MARK: - 正则

extension String {
    /// 第一处匹配的各个分组（0 是整段，没参与匹配的分组为空串）；没匹配到为 nil
    func firstMatch(_ pattern: String, caseInsensitive: Bool = false) -> [String]? {
        allMatchesWithRanges(pattern, caseInsensitive: caseInsensitive, limit: 1).first?.groups
    }

    func allMatches(_ pattern: String, caseInsensitive: Bool = false) -> [[String]] {
        allMatchesWithRanges(pattern, caseInsensitive: caseInsensitive).map(\.groups)
    }

    func allMatchesWithRanges(
        _ pattern: String,
        caseInsensitive: Bool = false,
        limit: Int = .max
    ) -> [(groups: [String], range: Range<String.Index>)] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else {
            return []
        }
        var results: [(groups: [String], range: Range<String.Index>)] = []
        for match in regex.matches(in: self, range: NSRange(startIndex..., in: self)) {
            guard let whole = Range(match.range, in: self) else { continue }
            let groups = (0..<match.numberOfRanges).map { i in
                Range(match.range(at: i), in: self).map { String(self[$0]) } ?? ""
            }
            results.append((groups, whole))
            if results.count >= limit { break }
        }
        return results
    }

    func matches(_ pattern: String, caseInsensitive: Bool = false) -> Bool {
        range(of: pattern, options: caseInsensitive ? [.regularExpression, .caseInsensitive] : .regularExpression) != nil
    }
}
