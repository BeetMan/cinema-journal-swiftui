import Foundation

// 影院、片名的整理：院线识别、合并与纠错的候选、批量改名。
// 改动只用已有字段（cinema、title、region），不改同步格式，旧版本照常同步。

// MARK: - 名称比较

/// 零宽字符等看不见的字符：TMDB 片名里偶尔带着
private let invisibleScalars: Set<UInt32> = [0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]

/// 去掉看不见的字符和首尾空白（用在外来的片名上）
public func cleanedName(_ s: String) -> String {
    var scalars = String.UnicodeScalarView()
    scalars.append(contentsOf: s.unicodeScalars.filter { !invisibleScalars.contains($0.value) })
    return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// 只差全半角、大小写、空白时相同：「万达影城（华南Mall店）」和「万达影城(华南MALL店)」
public func comparableName(_ s: String) -> String {
    cleanedName(s).precomposedStringWithCompatibilityMapping
        .lowercased()
        .filter { !$0.isWhitespace }
}

/// 再去掉标点符号：只差空格、标点的写法相同（「排球少年!! 垃圾场决战」和「排球少年！！垃圾场决战」）
func nameSkeleton(_ s: String) -> String {
    let drop = CharacterSet.punctuationCharacters.union(.symbols)
    var scalars = String.UnicodeScalarView()
    scalars.append(contentsOf: comparableName(s).unicodeScalars.filter { !drop.contains($0) })
    return String(scalars)
}

/// 繁体转简体（「奧德賽」→「奥德赛」）
func simplifiedChinese(_ s: String) -> String {
    s.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? s
}

/// 汉字的拼音（不带声调），查过的字记下来：比较几百个片名时同一个字会查很多次
private final class PinyinTable {
    private var cache: [Character: String] = [:]

    func callAsFunction(_ c: Character) -> String {
        if let hit = cache[c] { return hit }
        let value = String(c).applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? String(c)
        cache[c] = value
        return value
    }
}

/// 比较片名用的几种形式，每个片名只算一次
private struct TitleForms {
    let skeleton: [Character]
    /// 去掉空格标点、转成简体：只差这些的是同一种写法
    let key: String

    init(_ title: String) {
        let s = nameSkeleton(title)
        skeleton = Array(s)
        key = simplifiedChinese(s)
    }
}

private extension Character {
    var isHan: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0xF900...0xFAFF).contains(v) || (0x20000...0x2FA1F).contains(v)
    }
}

private func editDistance(_ a: String, _ b: String) -> Int {
    let x = Array(a), y = Array(b)
    if x.isEmpty { return y.count }
    if y.isEmpty { return x.count }
    var row = Array(0...y.count)
    for i in 1...x.count {
        var previous = row[0]
        row[0] = i
        for j in 1...y.count {
            let current = row[j]
            row[j] = x[i - 1] == y[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
            previous = current
        }
    }
    return row[y.count]
}

/// 同音错字：字数一样，不同的都是汉字，读音相同，最多一个字差一个字母
/// （「碟中碟」和「碟中谍」、「当哒当」和「胆大党」；「解密」和「记忆」两个字都不同音，不算）。繁简不同不算
private func isLikelyTypo(_ x: TitleForms, _ y: TitleForms, pinyin: PinyinTable) -> Bool {
    guard x.skeleton.count == y.skeleton.count, x.skeleton.count >= 2, x.key != y.key else { return false }
    var total = 0
    for (p, q) in zip(x.skeleton, y.skeleton) where p != q {
        guard p.isHan, q.isHan else { return false }
        total += editDistance(pinyin(p), pinyin(q))
        if total > 1 { return false }
    }
    return true
}

func isLikelyTypo(_ a: String, _ b: String) -> Bool {
    isLikelyTypo(TitleForms(a), TitleForms(b), pinyin: PinyinTable())
}

// MARK: - 影院

/// 「?」或空：影院没填
public func isUnknownCinema(_ name: String) -> Bool {
    let t = name.trimmingCharacters(in: .whitespaces)
    return t.isEmpty || t == "?" || t == "？"
}

/// 常见院线和影院品牌：括号前的部分出现关键字就归到这个品牌，先匹配的优先
let cinemaChains: [(keyword: String, name: String)] = [
    ("万达", "万达"), ("万象", "万象"), ("cgv", "CGV"), ("卢米埃", "卢米埃"), ("博纳", "博纳"),
    ("奥斯卡", "奥斯卡"), ("幸福蓝海", "幸福蓝海"), ("沃美", "沃美"), ("寰映", "寰映"),
    ("上影", "上影"), ("sfc", "上影"), ("横店", "横店"), ("中影", "中影"), ("英皇", "英皇"),
    ("ume", "UME"), ("金逸", "金逸"), ("大地", "大地"), ("耀莱", "耀莱成龙"), ("星轶", "星轶"),
    ("华夏", "华夏"), ("保利", "保利"), ("百老汇", "百老汇"), ("嘉禾", "嘉禾"), ("mcl", "MCL"),
    ("星美", "星美"), ("太平洋", "太平洋"), ("苏宁", "苏宁"), ("文投", "文投"), ("喜满客", "喜满客"),
    ("海岸", "海岸"), ("宝能", "宝能"), ("银兴", "银兴"), ("新天地", "新天地"), ("嘉华", "嘉华"),
    ("百丽宫", "百丽宫"), ("飞扬", "飞扬"), ("cinema city", "Cinema City"), ("amc", "AMC"), ("cinemark", "Cinemark"),
]

/// 院线 Logo 图片的名字（Assets 里是 chain-<这个>）；键是上面的统一名称
let chainLogoSlugs: [String: String] = [
    "万达": "wanda", "万象": "mixc", "CGV": "cgv", "卢米埃": "lumiere", "博纳": "bona",
    "奥斯卡": "oscar", "幸福蓝海": "omnijoi", "沃美": "wome", "寰映": "huanying",
    "上影": "sfc", "横店": "hengdian", "中影": "chinafilm", "英皇": "emperor", "UME": "ume",
    "金逸": "jinyi", "大地": "dadi", "耀莱成龙": "yaolai", "星轶": "xingyi", "华夏": "huaxia",
    "保利": "poly", "百老汇": "broadway", "嘉禾": "goldenharvest", "MCL": "mcl", "星美": "stellar",
    "太平洋": "pacific", "苏宁": "suning", "文投": "wentou", "喜满客": "ximanke", "海岸": "haian",
    "宝能": "baoneng", "银兴": "yinxing", "新天地": "xintiandi", "嘉华": "jiahua", "百丽宫": "palace",
    "飞扬": "feiyang", "Cinema City": "cinemacity", "AMC": "amc", "Cinemark": "cinemark",
]

/// 万达电影官宣完成工商变更并正式更名「儒意电影」（Rtime）的日期节点（2026-04-19 官宣工商变更，2026-04-20 证券简称正式启用）
public let wandaRebrandDate = "2026.04.20"

/// 院线 Logo 图片在 Assets 里的名字；不在上面名单里的院线为 nil
public func chainLogoName(_ chain: String, on date: String? = nil) -> String? {
    if chain == "万达" {
        if let raw = date?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let normalized = raw.replacingOccurrences(of: "-", with: ".")
            return normalized >= wandaRebrandDate ? "chain-wanda-rtime" : "chain-wanda"
        }
        return "chain-wanda-rtime"
    }
    return chainLogoSlugs[chain].map { "chain-" + $0 }
}

/// 不区分影院的通用词：影城、国际、IMAX、店……按长的先删
private let genericCinemaWords = [
    "国际影城", "电影城堡", "电影中心", "电影城", "电影院", "大戏院", "大戲院", "影城", "影院", "戏院", "戲院",
    "影都", "国际", "國際", "艺术", "藝術", "imax", "cinity", "dolby", "杜比", "激光", "巨幕", "全景声",
    "led", "4dx", "screenx", "cgs", "旗舰", "店", "厅",
]

private func removingGenericWords(_ s: String) -> String {
    var out = s
    for word in genericCinemaWords {
        out = out.replacingOccurrences(of: word, with: "", options: .caseInsensitive)
    }
    return out
}

/// 影院所属的院线或品牌：认得的用统一名称，不认得的取括号前去掉「影城」等通用词的部分；没填影院为空
public func cinemaChain(_ name: String) -> String {
    guard !isUnknownCinema(name) else { return "" }
    let full = cleanedName(name).precomposedStringWithCompatibilityMapping
    let head = full.split(separator: "(", maxSplits: 1).first.map(String.init) ?? full
    let lower = head.lowercased()
    if let chain = cinemaChains.first(where: { lower.contains($0.keyword) }) { return chain.name }
    let rest = removingGenericWords(head).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? head.trimmingCharacters(in: .whitespaces) : rest
}

/// 去掉通用词和标点后的影院名：「CGV影城（万象城激光IMAX店）」和「CGV影城（万象城IMAX店）」都是「cgv万象城」
func cinemaCore(_ name: String) -> String {
    nameSkeleton(removingGenericWords(comparableName(name)))
}

/// 名字里认出的院线关键字（小写）；认不出为 nil
func cinemaChainKeyword(_ name: String) -> String? {
    let full = cleanedName(name).precomposedStringWithCompatibilityMapping.lowercased()
    let head = full.split(separator: "(", maxSplits: 1).first.map(String.init) ?? full
    return cinemaChains.first { head.contains($0.keyword) }?.keyword
}

/// 分店部分：再去掉院线关键字。「万达影城（东莞华南MALL店）」是「东莞华南mall」
func cinemaBranch(_ name: String) -> String {
    let core = cinemaCore(name)
    guard let keyword = cinemaChainKeyword(name) else { return core }
    return core.replacingOccurrences(of: nameSkeleton(keyword), with: "")
}

public struct CinemaMerge: Identifiable, Equatable, Sendable {
    public enum Reason: Int, Comparable, Sendable {
        /// 只差全半角、大小写、空格
        case sameName
        /// 同城同院线，去掉 IMAX、激光、店等字眼后相同或包含
        case similarName

        public static func < (a: Reason, b: Reason) -> Bool { a.rawValue < b.rawValue }
    }

    public let reason: Reason
    /// 场次多的在前
    public let names: [String]

    public var id: String { names.sorted().joined(separator: "\u{1F}") }
}

/// 可能是同一家的影院；只是建议，要用户确认后才合并
public func cinemaMergeSuggestions(_ records: [MovieRecord]) -> [CinemaMerge] {
    var counts: [String: Int] = [:]
    var regionLists: [String: [String]] = [:]
    for r in records where !isUnknownCinema(r.cinema) {
        counts[r.cinema, default: 0] += 1
        regionLists[r.cinema, default: []].append(r.region)
    }
    let region = regionLists.mapValues { rankedValues($0).first ?? "" }
    func byCount(_ names: [String]) -> [String] {
        names.sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
    }

    // 只差写法的合成一组，组里场次最多的名字代表这一组
    var groups: [String: [String]] = [:]
    for name in counts.keys { groups[comparableName(name), default: []].append(name) }
    var suggestions = groups.values.filter { $0.count > 1 }
        .map { CinemaMerge(reason: .sameName, names: byCount($0)) }

    // 同城同院线的两两比较
    let leaders = byCount(groups.values.map { byCount($0)[0] })
    var buckets: [String: [(name: String, core: String)]] = [:]
    for name in leaders {
        let core = cinemaCore(name)
        guard core.count >= 2 else { continue }
        buckets[region[name]! + "\u{1F}" + cinemaChain(name), default: []].append((name, core))
    }
    for bucket in buckets.values {
        for (i, a) in bucket.enumerated() {
            for b in bucket[(i + 1)...] where a.core == b.core || a.core.contains(b.core) || b.core.contains(a.core) {
                suggestions.append(CinemaMerge(reason: .similarName, names: byCount([a.name, b.name])))
            }
        }
    }
    return suggestions.sorted {
        $0.reason != $1.reason ? $0.reason < $1.reason
            : counts[$0.names[0]]! != counts[$1.names[0]]! ? counts[$0.names[0]]! > counts[$1.names[0]]!
            : $0.id < $1.id
    }
}

/// 把这些影院的记录改成同一个名字（合并、纠错）。只改有变化的记录，并记修改时间
public func renamingCinemas(_ records: [MovieRecord], _ names: Set<String>, to newName: String, now: Int64) -> [MovieRecord] {
    let target = cleanedName(newName)
    guard !target.isEmpty else { return records }
    return records.map { r in
        guard names.contains(r.cinema), r.cinema != target else { return r }
        var next = r
        next.cinema = target
        next.updatedAt = now
        return next
    }
}

/// 把一家影院所有记录的地区改成同一个（与网页版的批量设置地区一致）
public func settingRegion(_ records: [MovieRecord], cinema: String, to region: String, now: Int64) -> [MovieRecord] {
    let target = region.trimmingCharacters(in: .whitespacesAndNewlines)
    return records.map { r in
        guard r.cinema == cinema, r.region != target else { return r }
        var next = r
        next.region = target
        next.updatedAt = now
        return next
    }
}

// MARK: - 片名

/// 海报键「片名|年份」里的年份；片名不同时为 nil
private func posterKeyYear(_ key: String, title: String) -> Int? {
    let prefix = title + "|"
    guard key.hasPrefix(prefix) else { return nil }
    return Int(key.dropFirst(prefix.count))
}

/// 与网页版 findPoster 一致：先按「片名|年份」找，再找同名的其他年份（取年份最近的，一样近取早的）
public func findPosterEntry(_ posters: PosterEntries, title: String, year: Int) -> PosterEntry? {
    if let entry = posters[posterCacheKey(title: title, year: year)] { return entry }
    return posters
        .compactMap { key, entry in posterKeyYear(key, title: title).map { (year: $0, entry: entry) } }
        .min { abs($0.year - year) != abs($1.year - year) ? abs($0.year - year) < abs($1.year - year) : $0.year < $1.year }?
        .entry
}

/// 一部片的所有记录改用新片名。海报：新片名还没有条目时，把原来匹配到的影片带过去，
/// 记修改时间，各设备都以它为准；原来没匹配到就不带，让新片名重新搜
public func renamingTitle(_ payload: SyncPayload, from old: String, to newTitle: String, now: Int64) -> SyncPayload {
    let target = cleanedName(newTitle)
    guard !target.isEmpty, target != old else { return payload }
    var next = payload
    var firstYear: Int?
    for i in next.records.indices where next.records[i].title == old {
        next.records[i].title = target
        next.records[i].updatedAt = now
        firstYear = min(firstYear ?? .max, next.records[i].year)
    }
    guard let year = firstYear else { return payload }
    if !payload.posters.keys.contains(where: { posterKeyYear($0, title: target) != nil }),
       let match = findPosterEntry(payload.posters, title: old, year: year)?.match {
        next.posters[posterCacheKey(title: target, year: year)] = PosterEntry(match: match, updatedAt: now)
    }
    return next
}

/// 手动指定一部片匹配的影片（换海报）：写在最早观看年份的键下，同名其他年份的条目一起改，
/// 免得某些年份的记录还显示旧海报。match 为 nil 表示「不匹配任何影片」
public func settingPoster(_ payload: SyncPayload, title: String, match: PosterMatch?, now: Int64) -> SyncPayload {
    guard let year = payload.records.filter({ $0.title == title }).map(\.year).min() else { return payload }
    var next = payload
    for key in payload.posters.keys where posterKeyYear(key, title: title) != nil {
        next.posters[key] = PosterEntry(match: match, updatedAt: now)
    }
    next.posters[posterCacheKey(title: title, year: year)] = PosterEntry(match: match, updatedAt: now)
    return next
}

public struct TitleFix: Identifiable, Equatable, Sendable {
    public enum Reason: Int, Comparable, Sendable {
        /// 同音错字（和 TMDB 片名或库里另一个写法比）
        case typo
        /// 同一部片有几种写法：只差空格、标点、繁简
        case variant

        public static func < (a: Reason, b: Reason) -> Bool { a.rawValue < b.rawValue }
    }

    public let reason: Reason
    /// 库里现有的写法，记录多的在前
    public let titles: [String]
    /// 建议统一成的写法；可能是库里还没有的 TMDB 片名
    public let suggested: String

    public var id: String { ([suggested] + titles).joined(separator: "\u{1F}") }
}

/// 自动匹配到的影片和片名差得多：可能配错了海报，也可能只是译名不同，让用户看一眼
public struct MatchReview: Identifiable, Equatable, Sendable {
    public let title: String
    public let match: PosterMatch
    /// 一个片名包含另一个（多了副标题、序号），多半是同一部片
    public let related: Bool

    public var id: String { "\(title)\u{1F}\(match.id)" }
}

public struct TitleReport: Equatable, Sendable {
    public var fixes: [TitleFix] = []
    public var reviews: [MatchReview] = []
}

/// 片名纠错的候选。手动选过海报的片子不再提示核对匹配；同音错字仍会提示
public func titleReport(records: [MovieRecord], posters: PosterEntries) -> TitleReport {
    var counts: [String: Int] = [:]
    var firstYear: [String: Int] = [:]
    for r in records {
        counts[r.title, default: 0] += 1
        firstYear[r.title] = min(firstYear[r.title] ?? .max, r.year)
    }
    let titles = counts.keys.sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
    func byCount(_ list: [String]) -> [String] {
        list.sorted { counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0 < $1 }
    }
    var forms: [String: TitleForms] = [:]
    var tmdb: [String: (entry: PosterEntry, match: PosterMatch, title: String, forms: TitleForms)] = [:]
    for t in titles {
        forms[t] = TitleForms(t)
        if let entry = findPosterEntry(posters, title: t, year: firstYear[t]!), let match = entry.match {
            let other = cleanedName(match.title)
            if !other.isEmpty { tmdb[t] = (entry, match, other, TitleForms(other)) }
        }
    }
    let pinyin = PinyinTable()
    /// 和 TMDB 片名只差空格、标点、繁简
    func agreesWithTMDB(_ t: String) -> Bool { tmdb[t].map { $0.forms.key == forms[t]!.key } ?? false }
    /// 和 TMDB 片名只差全半角、空格
    func sameAsTMDB(_ t: String) -> Bool { tmdb[t].map { comparableName($0.title) == comparableName(t) } ?? false }

    var report = TitleReport()
    var covered = Set<String>()

    // 同一部片的几种写法：记录多的写法优先，一样多时取和 TMDB 一致的
    var groups: [String: [String]] = [:]
    for t in titles { groups[forms[t]!.key, default: []].append(t) }
    for t in titles {
        guard let group = groups[forms[t]!.key], group.count > 1, group[0] == t else { continue }
        let top = counts[group[0]]!
        let suggested = group.first { counts[$0] == top && sameAsTMDB($0) } ?? group[0]
        report.fixes.append(TitleFix(reason: .variant, titles: group, suggested: suggested))
        covered.formUnion(group)
    }

    // 库里两种写法读音相同
    var byLength: [Int: [String]] = [:]
    for t in titles where groups[forms[t]!.key]?.first == t {
        byLength[forms[t]!.skeleton.count, default: []].append(t)
    }
    for bucket in byLength.values {
        for (i, a) in bucket.enumerated() {
            for b in bucket[(i + 1)...] where isLikelyTypo(forms[a]!, forms[b]!, pinyin: pinyin) {
                let pair = byCount([a, b])
                let suggested = pair.first(where: agreesWithTMDB) ?? pair[0]
                report.fixes.append(TitleFix(reason: .typo, titles: pair, suggested: suggested))
                covered.formUnion(pair)
            }
        }
    }

    // 和 TMDB 片名比
    for t in titles where !covered.contains(t) {
        guard let other = tmdb[t], !agreesWithTMDB(t) else { continue }
        if isLikelyTypo(forms[t]!, other.forms, pinyin: pinyin) {
            report.fixes.append(TitleFix(reason: .typo, titles: [t], suggested: other.title))
        } else if other.entry.updatedAt == 0 {
            let (x, y) = (forms[t]!.key, other.forms.key)
            let related = !x.isEmpty && !y.isEmpty && (x.contains(y) || y.contains(x))
            report.reviews.append(MatchReview(title: t, match: other.match, related: related))
        }
    }

    report.fixes.sort { $0.reason != $1.reason ? $0.reason < $1.reason : $0.id < $1.id }
    // 差得最多的在前：不相干的片名最可能是配错了
    report.reviews.sort { $0.related != $1.related ? !$0.related : $0.title < $1.title }
    return report
}
