import Foundation

// 识别出的片名、影院、影厅对到库里已有的写法上，免得同一家影院、同一部片记成两个名字。
// 只决定表单里先填哪个写法，不改已有记录。

/// 认出的名字和库里已有写法的对照结果
public enum NameMatch: Equatable, Sendable {
    /// 就是这家：只差全半角、空格、标点，直接用库里的写法
    case same(String)
    /// 多半是这家：同一院线，分店名一个包含另一个（比如票面多了城市名）。用库里的写法，同时告诉用户票面原样
    case likely(String)
    /// 可能是这家：只提示，不替换
    case maybe(String)
    case none
}

/// 认出的影院对到去过的影院上。known 按去的次数排，一样像时取去得多的；
/// city 是认出的城市，和那家记过的地区对不上的不算
public func matchCinema(
    _ name: String,
    among known: [String],
    city: String = "",
    regionByCinema: [String: String] = [:]
) -> NameMatch {
    guard !isUnknownCinema(name) else { return .none }
    let key = comparableName(name)
    if let hit = known.first(where: { comparableName($0) == key }) { return .same(hit) }
    let skeleton = nameSkeleton(name)
    if let hit = known.first(where: { nameSkeleton($0) == skeleton }) { return .same(hit) }

    let chain = cinemaChain(name)
    let branch = cinemaBranch(name)
    guard !chain.isEmpty, branch.count >= 2 else { return .none }
    var likely: [String] = []
    var maybe: (name: String, score: Double)?
    for candidate in known where cinemaChain(candidate) == chain {
        if !city.isEmpty, let region = regionByCinema[candidate], !region.isEmpty, region != city { continue }
        let other = cinemaBranch(candidate)
        guard other.count >= 2 else { continue }
        let contained = other.contains(branch) || branch.contains(other)
        // 短的那个要占长的六成以上：「宝安」和「宝安大仟里」可能是两家，只提示
        let ratio = Double(min(branch.count, other.count)) / Double(max(branch.count, other.count))
        if other == branch || (contained && ratio >= 0.6) {
            likely.append(candidate)
        } else {
            let score = contained ? 0.7 : bigramSimilarity(branch, other)
            if score >= 0.6, score > (maybe?.score ?? 0) { maybe = (candidate, score) }
        }
    }
    if likely.count == 1 { return .likely(likely[0]) }
    // 好几家都像：只提示去得最多的那家
    if let first = likely.first { return .maybe(first) }
    if let maybe { return .maybe(maybe.name) }
    return .none
}

/// 认出的影厅对到这家影院去过的厅上：只差空格标点、「号」「厅」字，
/// 或者字一样只是顺序不同（「IMAX激光厅」和「激光IMAX厅」，数字要一样）
public func matchHall(_ hall: String, among known: [String]) -> String? {
    func key(_ s: String) -> String {
        nameSkeleton(s)
            .replacingOccurrences(of: "影厅", with: "")
            .replacingOccurrences(of: "厅", with: "")
            .replacingOccurrences(of: "号", with: "")
    }
    func digits(_ s: String) -> [String] { s.allMatches("\\d+").map { $0[0] } }
    let k = key(hall)
    guard !k.isEmpty else { return nil }
    if let hit = known.first(where: { key($0) == k }) { return hit }
    let letters = String(k.sorted())
    return known.first {
        let other = key($0)
        return String(other.sorted()) == letters && digits(other) == digits(k)
    }
}

/// 认出的片名对到库里已有的片名上：只差空格、标点、繁简
public func matchTitle(_ title: String, among known: [String]) -> String? {
    let key = simplifiedChinese(nameSkeleton(title))
    guard !key.isEmpty else { return nil }
    return known.first { simplifiedChinese(nameSkeleton($0)) == key }
}

/// 两个字串的相像程度（相邻两字的重合，0...1）
func bigramSimilarity(_ a: String, _ b: String) -> Double {
    func bigrams(_ s: String) -> [String] {
        let chars = Array(s)
        return chars.count < 2 ? [s] : (0..<(chars.count - 1)).map { String(chars[$0...$0 + 1]) }
    }
    let x = bigrams(a), y = bigrams(b)
    var counts: [String: Int] = [:]
    for g in x { counts[g, default: 0] += 1 }
    var shared = 0
    for g in y where counts[g, default: 0] > 0 {
        counts[g]! -= 1
        shared += 1
    }
    return 2 * Double(shared) / Double(x.count + y.count)
}
