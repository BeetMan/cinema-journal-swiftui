import Foundation
import MovieTrackerCore

/// 工具箱里各项整理工具的候选，在后台一次算好
struct CleanupReport: Sendable {
    let cinemaMerges: [CinemaMerge]
    let titles: TitleReport
}

/// 用户点过「不是同一家」「忽略」的候选，只存在本机（@AppStorage 用）
struct IgnoreList: RawRepresentable, Equatable {
    static let cinemaMerges = "ignoredCinemaMerges"
    static let titleFixes = "ignoredTitleFixes"

    var ids: Set<String>

    init(ids: Set<String> = []) { self.ids = ids }

    init?(rawValue: String) {
        ids = Set(rawValue.split(separator: "\n").map(String.init))
    }

    var rawValue: String { ids.sorted().joined(separator: "\n") }

    func contains(_ id: String) -> Bool { ids.contains(id) }
    mutating func insert(_ id: String) { ids.insert(id) }
}

/// 一家影院的概况：影院总览和单家影院页用
struct CinemaSummary: Identifiable, Hashable {
    let name: String
    let chain: String
    /// 去过最多的地区；没填为空
    let region: String
    let visits: Int
    let firstDate: String
    let lastDate: String
    /// 折合人民币
    let spend: Double
    /// 常看的制式（按场次）
    let formats: [String]

    var id: String { name }
    var isUnknown: Bool { isUnknownCinema(name) }
    var displayName: String { isUnknown ? "未填写的影院" : name }
}
