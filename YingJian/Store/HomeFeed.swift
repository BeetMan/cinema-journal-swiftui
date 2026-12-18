import SwiftUI
import Observation
import MovieTrackerCore

/// 首页的一行：年份标题，或者一行海报 / 票根卡片。
///
/// 首页只有一层懒加载：LazyVStack 一行一行排。以前是 LazyVStack 里每年再套一个 LazyVGrid，
/// 两层懒加载在快速滑动时会估错高度、反复修正滚动位置，看起来像内容在循环、滑不到早年的记录。
struct FeedRow: Identifiable {
    enum Kind {
        case header(YearSection)
        /// first：这一年的第一行（和年份标题之间不再加行距）
        case records([MovieRecord], section: YearSection, first: Bool)
    }

    let id: String
    let kind: Kind
    let year: Int
    /// 这一行第一部片的月份；年份标题为 nil
    let month: Int?
}

/// 时间轴上的一个月：拖到这里就跳到对应的行
struct TimeMark: Identifiable, Equatable {
    let rowID: String
    let year: Int
    let month: Int
    /// 在首页里的位置：0 在最上面，1 在最下面
    let position: Double

    var id: String { "\(year)-\(month)" }
}

struct HomeFeed {
    static let topID = "masthead"
    static let heroID = "hero"

    let rows: [FeedRow]
    /// 从新到旧（从上到下）
    let marks: [TimeMark]
    /// 每年第一个月，时间轴上标年份用
    let yearMarks: [TimeMark]
    private let indexByID: [String: Int]

    init(sections: [YearSection], columns: Int) {
        let columns = max(columns, 1)
        var rows: [FeedRow] = []
        var pending: [(rowID: String, year: Int, month: Int)] = []
        for section in sections {
            let headerID = "year-\(section.year)"
            rows.append(FeedRow(id: headerID, kind: .header(section), year: section.year, month: nil))
            var months = Set<Int>()
            for start in stride(from: 0, to: section.records.count, by: columns) {
                let chunk = Array(section.records[start..<min(start + columns, section.records.count)])
                let rowID = "row-\(chunk[0].id)"
                rows.append(FeedRow(
                    id: rowID,
                    kind: .records(chunk, section: section, first: start == 0),
                    year: section.year,
                    month: Self.month(of: chunk[0])
                ))
                for r in chunk {
                    guard let m = Self.month(of: r), months.insert(m).inserted else { continue }
                    // 一年里最新的那个月跳到年份标题，标题不会被顶出屏幕；
                    // 最新的那个月拖到顶，回到刊头
                    let target = pending.isEmpty ? Self.topID : (months.count == 1 ? headerID : rowID)
                    pending.append((target, section.year, m))
                }
            }
        }
        var index: [String: Int] = [:]
        for (i, row) in rows.enumerated() { index[row.id] = i }
        let last = Double(max(rows.count - 1, 1))
        let marks = pending.map { p in
            TimeMark(rowID: p.rowID, year: p.year, month: p.month, position: Double(index[p.rowID] ?? 0) / last)
        }
        var seenYears = Set<Int>()
        self.rows = rows
        self.marks = marks
        self.yearMarks = marks.filter { seenYears.insert($0.year).inserted }
        self.indexByID = index
    }

    /// 顶部这一行在首页里的位置（0…1）；刊头和主卡算 0
    func position(of rowID: String?) -> Double {
        guard let rowID, let i = indexByID[rowID] else { return 0 }
        return Double(i) / Double(max(rows.count - 1, 1))
    }

    /// 顶部这一行属于哪一年；刊头和主卡算最新的一年
    func year(of rowID: String?) -> Int? {
        guard let rowID, let i = indexByID[rowID] else { return rows.first?.year }
        return rows[i].year
    }

    /// 最早的一年（列表最底下）
    var lastYear: Int? { rows.last?.year }

    /// 离某个位置最近的月份
    func nearestMark(to position: Double) -> TimeMark? {
        marks.min { abs($0.position - position) < abs($1.position - position) }
    }

    /// 一行排几个：按最小宽度能放下几个就放几个
    static func columns(width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> Int {
        guard width > 0 else { return 0 }
        return max(1, Int((width + spacing) / (minimum + spacing)))
    }

    private static func month(of r: MovieRecord) -> Int? {
        RecordDate.parts(r.date)?.month
    }
}

/// 首页滚动到了哪一行。放在可观察对象里：只有时间轴读它，滚动时不用重算整个首页
@MainActor
@Observable
final class FeedTracker {
    var topRowID: String?
    /// 最后一行整个露出来了，列表到底。宽屏一行两张票，最早那年只有一两行时顶不到顶边，
    /// 光看顶部那行，时间轴到了最底下还写着上一年
    var atBottom = false
}

extension View {
    /// 首页的一行跨过可见区顶边时，记成顶部这一行，时间轴据此定位。
    /// .scrollView 坐标里 0 就是顶边，导航栏、展开的搜索栏都已扣掉，不用再加安全区
    ///
    /// 不用 scrollPosition(id:)：它会一直把列表钉在记下的那一行上，时间轴用 scrollTo
    /// 跳走后又被拉回原处；改它的绑定来跳又会估错懒加载的高度，白屏后停错位置
    ///
    /// 第一行（刊头）只要还露着就算在顶上：滑到顶回弹时它整个在顶边下面，没有「跨过」这回事
    func reportsTopRow(_ id: String, first: Bool = false, to tracker: FeedTracker) -> some View {
        onGeometryChange(for: Bool.self) { geo in
            let frame = geo.frame(in: .scrollView)
            return frame.maxY > 1 && (first || frame.minY <= 1)
        } action: { atTop in
            if atTop { tracker.topRowID = id }
        }
    }

    /// 挂在紧跟最后一行的标记上：标记露出来就是到底了。懒加载把它卸掉时（跳回上面）一定不在底部
    func reportsBottom(to tracker: FeedTracker) -> some View {
        onGeometryChange(for: Bool.self) { geo in
            // bounds(of:) 给的是滚动区可见范围在这个视图自己坐标里的位置：下沿到了它这里，它就露出来了
            guard let visible = geo.bounds(of: .scrollView) else { return false }
            return visible.maxY >= 0
        } action: { tracker.atBottom = $0 }
        .onDisappear { tracker.atBottom = false }
    }
}
