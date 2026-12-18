import SwiftUI
import MovieTrackerCore

/// 工具箱和影院相关页面的路由
enum ToolRoute: Hashable {
    case toolbox
    case cinemas
    case cinema(String)
    case cinemaMerge
    case titleFix
}

/// 工具箱：影院总览、影院合并与纠错、片名纠错
struct ToolboxView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(IgnoreList.cinemaMerges) private var ignoredCinemas = IgnoreList()
    @AppStorage(IgnoreList.titleFixes) private var ignoredTitles = IgnoreList()

    private var columns: [GridItem] {
        sizeClass == .regular
            ? [GridItem(.adaptive(minimum: 280), spacing: 16, alignment: .top)]
            : [GridItem(.flexible(), alignment: .top)]
    }

    var body: some View {
        let library = store.library
        let report = store.cleanup
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("把重复的影院合在一起、改正片名里的错字。改动和平时编辑一样，会同步到其他设备。")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)

                LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                    NavigationLink(value: ToolRoute.cinemas) {
                        ToolCard(
                            icon: "popcorn",
                            tint: Palette.accent,
                            title: "影院总览",
                            detail: "\(library.cinemaCount) 家影院 · \(library.regionCount) 座城市，按城市、院线筛选",
                            pending: nil
                        )
                    }
                    NavigationLink(value: ToolRoute.cinemaMerge) {
                        ToolCard(
                            icon: "arrow.triangle.merge",
                            tint: Color(light: 0x0F766E, dark: 0x2DD4BF),
                            title: "影院合并与纠错",
                            detail: cinemaDetail(report),
                            pending: report.map { pendingCinemas($0).count }
                        )
                    }
                    NavigationLink(value: ToolRoute.titleFix) {
                        ToolCard(
                            icon: "character.cursor.ibeam",
                            tint: Color(light: 0xBE185D, dark: 0xF472B6),
                            title: "片名纠错",
                            detail: titleDetail(report),
                            pending: report.map { pendingTitles($0) }
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 40)
            .frame(maxWidth: 980)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.background)
        .navigationTitle("工具箱")
        .navigationBarTitleDisplayMode(.large)
        .task(id: store.revision) { await store.refreshCleanup() }
    }

    private func pendingCinemas(_ report: CleanupReport) -> [CinemaMerge] {
        report.cinemaMerges.filter { !ignoredCinemas.contains($0.id) }
    }

    private func pendingTitles(_ report: CleanupReport) -> Int {
        report.titles.fixes.filter { !ignoredTitles.contains($0.id) }.count
            + report.titles.reviews.filter { !ignoredTitles.contains($0.id) }.count
    }

    private func cinemaDetail(_ report: CleanupReport?) -> String {
        guard let report else { return "正在检查…" }
        let pending = pendingCinemas(report)
        guard !pending.isEmpty else { return "没发现重复的影院；也可以在影院页里手动改名、合并" }
        let same = pending.filter { $0.reason == .sameName }.count
        let similar = pending.count - same
        return [same > 0 ? "\(same) 组只差写法" : nil, similar > 0 ? "\(similar) 组名字相近" : nil]
            .compactMap { $0 }.joined(separator: " · ") + "，确认后合并"
    }

    private func titleDetail(_ report: CleanupReport?) -> String {
        guard let report else { return "正在检查…" }
        let fixes = report.titles.fixes.filter { !ignoredTitles.contains($0.id) }
        let reviews = report.titles.reviews.filter { !ignoredTitles.contains($0.id) }
        let typos = fixes.filter { $0.reason == .typo }.count
        let variants = fixes.count - typos
        let parts = [
            typos > 0 ? "\(typos) 个疑似错别字" : nil,
            variants > 0 ? "\(variants) 部写法不一" : nil,
            reviews.isEmpty ? nil : "\(reviews.count) 部待核对海报",
        ].compactMap { $0 }
        return parts.isEmpty ? "没发现问题；也可以搜索片名手动改" : parts.joined(separator: " · ")
    }
}

private struct ToolCard: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    /// 待确认的条数；nil 表示不显示
    let pending: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 46, height: 46)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Spacer()
                if let pending, pending > 0 {
                    Text("\(pending) 处待确认")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .foregroundStyle(.black.opacity(0.85))
                        .background(Palette.amber, in: Capsule())
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(alignment: .bottomTrailing) {
            // 角落里放大的淡图标
            Image(systemName: icon)
                .font(.system(size: 96, weight: .regular))
                .foregroundStyle(tint.opacity(0.07))
                .offset(x: 14, y: 18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .card(radius: 20)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
