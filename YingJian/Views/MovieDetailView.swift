import SwiftUI
import MovieTrackerCore

/// 详情页：左右滑动切换相邻的影片。首页进来是全部记录（新 → 旧），影院页是这家影院的，搜索是结果。
/// 编辑、删除放在这一层：相邻几页会预先建好，放在每页里工具栏会出现好几个「编辑」
struct MovieDetailPager: View {
    let route: DetailRoute

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var current: String?
    /// 进来时定下的顺序：在这里改了日期、影院，页面也不会跳走
    @State private var frozenIDs: [String]?
    @State private var editing: MovieRecord?
    @State private var pendingDelete: MovieRecord?
    @State private var deleteOnExit: String?

    init(route: DetailRoute) {
        self.route = route
        _current = State(initialValue: route.recordID)
    }

    var body: some View {
        let library = store.library
        let ids = frozenIDs ?? scopeIDs(library)
        let record = current.flatMap { library.record(id: $0) }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(ids, id: \.self) { id in
                        MovieDetailView(recordID: id) { pendingDelete = $0 }
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .modifier(KeepsPageAligned(current: current, proxy: proxy))
        }
        .hidesTopScrollEdgeEffect()
        // 相邻那页不从两侧安全区（Duo 右边的状态栏一列、横屏时的刘海两侧）露出来
        .clipShape(HorizontalClip())
        // 背景跟着当前这部片淡入淡出
        .background {
            ZStack {
                Palette.background
                if let record {
                    Backdrop(path: library.poster(for: record)?.poster, title: record.title)
                        .id(record.id)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.45), value: record?.id)
            .ignoresSafeArea()
        }
        .onAppear {
            if frozenIDs == nil { frozenIDs = ids }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if ids.count > 1, let i = current.flatMap({ ids.firstIndex(of: $0) }) {
                ToolbarItem(placement: .principal) {
                    // 垫一层深色磨砂：海报偏亮时（比如沙丘）白字照样看得清；往下滚时票根的字从底下经过，
                    // 也被虚化压暗，不会和页码叠成一团
                    Text(verbatim: "\(i + 1) / \(ids.count)")
                        .font(Typeface.mono(12))
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .accessibilityLabel("第 \(i + 1) 部，共 \(ids.count) 部，左右滑动切换")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("编辑") { editing = record }
                    .disabled(record == nil)
            }
        }
        .sheet(item: $editing) { record in
            RecordFormView(editing: record)
        }
        .confirmationDialog(
            "删除这条记录？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { record in
            // 先退出再删，免得页面在转场时闪成「已删除」
            Button("删除", role: .destructive) {
                deleteOnExit = record.id
                dismiss()
            }
        } message: { record in
            Text("「\(record.title)」会从所有同步的设备上删除")
        }
        .onDisappear {
            if let deleteOnExit { store.delete(id: deleteOnExit) }
        }
    }

    private func scopeIDs(_ library: Library) -> [String] {
        let ids: [String] = switch route.scope {
        case .all: library.records.map(\.id)
        case .cinema(let name): library.records(atCinema: name).map(\.id)
        case .list(let list): list.filter { library.record(id: $0) != nil }
        }
        return ids.contains(route.recordID) ? ids : [route.recordID]
    }
}

/// 详情页的一页：海报 + 票根 + 影片资料；宽屏时海报在左、票根在右
struct MovieDetailView: View {
    let recordID: String
    let onDelete: (MovieRecord) -> Void

    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let library = store.library
        if let record = library.record(id: recordID) {
            let match = library.poster(for: record)
            let ticket = TicketStub(
                record: record,
                ordinal: library.ordinal(of: record.id),
                yearOrdinal: library.yearOrdinal(of: record.id)
            )
            ScrollView {
                if sizeClass == .regular {
                    HStack(alignment: .top, spacing: 48) {
                        poster(match, title: record.title, width: 320)
                            .padding(.top, 8)
                        VStack(alignment: .leading, spacing: 26) {
                            titleBlock(record, match: match, alignment: .leading)
                            ticket
                            FilmInfoSection(record: record, match: match)
                            deleteButton(record)
                        }
                        .frame(maxWidth: 520)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, 16)
                    .padding(.bottom, 48)
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
                } else {
                    VStack(spacing: 26) {
                        poster(match, title: record.title, width: 210)
                            .padding(.top, 12)
                        titleBlock(record, match: match, alignment: .center)
                        ticket
                        FilmInfoSection(record: record, match: match)
                        deleteButton(record)
                            .padding(.top, 6)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 48)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            ContentUnavailableView("这条记录已删除", systemImage: "film")
        }
    }

    private func poster(_ match: PosterMatch?, title: String, width: CGFloat) -> some View {
        PosterArt(path: match?.poster, title: title, size: "w500")
            .frame(width: width, height: (width * 1.5).rounded())
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 26, y: 16)
    }

    private func deleteButton(_ record: MovieRecord) -> some View {
        Button(role: .destructive) {
            onDelete(record)
        } label: {
            Label("删除这条记录", systemImage: "trash")
                .font(.system(size: 14, weight: .medium))
        }
    }

    private func titleBlock(_ record: MovieRecord, match: PosterMatch?, alignment: HorizontalAlignment) -> some View {
        let textAlignment: TextAlignment = alignment == .center ? .center : .leading
        return VStack(alignment: alignment, spacing: 8) {
            Text(record.title)
                .font(.system(size: alignment == .center ? 26 : 34, weight: .bold))
                .foregroundStyle(Palette.ink)
                .multilineTextAlignment(textAlignment)
            if let caption = record.tmdbCaption(match) {
                Text(verbatim: caption)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(textAlignment)
            }
        }
    }
}

private extension View {
    /// 关掉顶部的滚动边缘效果（iOS 26 起）。导航栏只给翻页的横向 ScrollView 加这层效果，
    /// 而每一页都从屏幕最上面排起，它就一直当作有内容压在导航栏底下，在顶上常驻一条磨砂叠层
    @ViewBuilder
    func hidesTopScrollEdgeEffect() -> some View {
        if #available(iOS 26.0, *) {
            scrollEdgeEffectHidden(true, for: .top)
        } else {
            self
        }
    }
}

/// 排版一变，就把翻页对齐回 current 那一页。
/// 详情页推进来时，第一次排版还没算上安全区（Duo 右边状态栏那一列），初始页按这个宽度定好；紧接着页宽缩回去，
/// 系统重算滚动偏移时对不上页了（实测差的正好是那一列的宽度），分页也不会自己吸回整页。scrollPosition 的绑定
/// 却还记着点进来那页，于是页码对、内容错。开合、转屏改页宽时也是同一回事。
/// 页宽或内容总宽一变，说明刚重新排过版；手指按着、惯性还在走的时候不动，免得和滑动抢
private struct KeepsPageAligned: ViewModifier {
    let current: String?
    let proxy: ScrollViewProxy

    @State private var idle = true

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    idle = phase == .idle
                }
                .onScrollGeometryChange(for: PagerLayout.self) { geometry in
                    PagerLayout(pageWidth: geometry.containerSize.width, contentWidth: geometry.contentSize.width)
                } action: { _, _ in
                    guard idle, let current else { return }
                    proxy.scrollTo(current, anchor: .leading)
                }
        } else {
            // iOS 17 读不到滚动几何和滚动阶段，保持原样
            content
        }
    }
}

private struct PagerLayout: Equatable {
    var pageWidth: CGFloat
    var contentWidth: CGFloat
}

/// 只在左右方向裁切；上下放开，页面内容照常滑到导航栏底下
private struct HorizontalClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -10_000))
    }
}

/// 虚化海报做底，往下渐隐到背景色
private struct Backdrop: View {
    let path: String?
    let title: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background
            PosterArt(path: path, title: title)
                .frame(height: 560)
                .frame(maxWidth: .infinity)
                .clipped()
                .blur(radius: 60, opaque: true)
                .opacity(colorScheme == .dark ? 0.7 : 0.5)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black.opacity(0.7), location: 0.55),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
        .ignoresSafeArea()
    }
}
