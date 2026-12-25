import SwiftUI
import UIKit
import MovieTrackerCore

/// 首页：刊头 + 最近一场（宽屏是轮播大卡）+ 按年份分组的海报墙或票根卡片，右侧是时间轴
struct HomeView: View {
    @Environment(MovieStore.self) private var store
    @Environment(TicketTransitionController.self) private var ticketTransition: TicketTransitionController?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    let zoom: Namespace.ID
    let play: (Screening) -> Void
    let pushDetail: (DetailRoute, Bool) -> Void
    var topBarInset: CGFloat = 0

    @State private var pendingDelete: MovieRecord?
    @State private var editing: MovieRecord?
    @State private var tracker = FeedTracker()
    @State private var heroSeed: UInt64 = UInt64.random(in: 1...UInt64.max)
    /// 内容区宽度，决定一行排几个
    @State private var contentWidth: CGFloat = 0

    /// iPad、Duo 展开时为宽屏
    private var wide: Bool { sizeClass == .regular }

    /// 一行几个：海报墙按最小宽度能放几个放几个；票根卡片窄屏一行一张
    private var columns: Int {
        let measured = switch layout {
        case .wall: HomeFeed.columns(width: contentWidth, minimum: wide ? 150 : 104, spacing: spacing)
        case .tickets: wide ? HomeFeed.columns(width: contentWidth, minimum: 380, spacing: spacing) : 1
        }
        // 还没量到宽度时先按常见屏幕估一个
        if measured > 0 { return measured }
        return layout == .tickets ? (wide ? 2 : 1) : (wide ? 5 : 3)
    }

    private var spacing: CGFloat {
        switch layout {
        case .wall: wide ? 18 : 14
        case .tickets: 18
        }
    }

    private var rowSpacing: CGFloat { layout == .wall ? 22 : 18 }
    private var ticketHeight: CGFloat { wide ? 196 : 180 }

    var body: some View {
        let library = store.library
        let feed = HomeFeed(sections: library.sections, columns: columns)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Masthead(library: library, wide: wide)
                        .padding(.horizontal, wide ? 24 : 20)
                        .padding(.top, 4)
                        .reportsTopRow(HomeFeed.topID, first: true, to: tracker)
                        // id 要放在最外层：懒加载还没排出来时，scrollTo 只认得这一层的 id
                        .id(HomeFeed.topID)

                    HomeHighlights(
                        zoom: zoom, wide: wide,
                        day: Calendar.current.startOfDay(for: Date()), heroSeed: $heroSeed
                    ) { record, source in
                        openPoster(record, at: .banner(record.id), source: source)
                    }
                    .transformEnvironment(\.heroAutoplayPaused) { paused in
                        if editing != nil || pendingDelete != nil { paused = true }
                    }
                    .reportsTopRow(HomeFeed.heroID, to: tracker)
                    .id(HomeFeed.heroID)

                    ForEach(feed.rows) { row in
                        rowView(row, library: library)
                            .reportsTopRow(row.id, to: tracker)
                    }

                    // 紧跟最后一行的标记：它露出来，最后一行就整个看得见了，列表到底
                    Color.clear
                        .frame(height: 1)
                        .reportsBottom(to: tracker)
                }
                .padding(.bottom, 104)
            }
            // 时间轴代替系统滚动条
            .scrollIndicators(.hidden)
            .contentMargins(.top, topBarInset, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width - 32 } action: { contentWidth = $0 }
            .overlay {
                if feed.rows.count > 12 {
                    TimeScrubber(feed: feed, tracker: tracker) { mark in
                        proxy.scrollTo(mark.rowID, anchor: .top)
                    }
                    .padding(.top, topBarInset + 8)
                    .padding(.bottom, 88)
                }
            }
        }
        .background(Palette.background)
        // 配好同步后可以下拉同步
        .refreshable(enabled: store.syncConfig != nil) { await store.syncNow() }
        .sheet(item: $editing) { record in
            RecordFormView(editing: record)
                .environment(store)
        }
        .confirmationDialog(
            "删除这条记录？",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: pendingDelete
        ) { record in
            Button("删除", role: .destructive) { store.delete(id: record.id) }
        } message: { record in
            Text("「\(record.title)」会从所有同步的设备上删除")
        }
    }

    @ViewBuilder
    private func rowView(_ row: FeedRow, library: Library) -> some View {
        switch row.kind {
        case .header(let section):
            YearHeader(section: section) {
                play(Screening(title: "\(section.year) 年", records: section.records))
            }
            .padding(.horizontal, wide ? 24 : 20)
            .padding(.top, 36)
            .padding(.bottom, 16)
        case .records(let records, let section, let first):
            recordRow(records, in: section, library: library)
                .padding(.horizontal, 16)
                .padding(.top, first ? 0 : rowSpacing)
        }
    }

    @ViewBuilder
    private func recordRow(_ records: [MovieRecord], in section: YearSection, library: Library) -> some View {
        if layout == .tickets, columns == 1, let record = records.first {
            // 单列票根本身就是一行，直接给懒加载列表行高，省去网格的测量和补位。
            card(record, in: section, library: library)
                .frame(height: ticketHeight)
        } else {
            HStack(alignment: .top, spacing: spacing) {
                ForEach(records) { record in
                    cell(record, in: section, library: library)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                // 最后一行不满时用空位补齐，格子和上面几行一样宽
                ForEach(records.count..<max(columns, records.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity, maxHeight: 0)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ record: MovieRecord, in section: YearSection, library: Library) -> some View {
        switch layout {
        case .wall: tile(record, in: section, match: library.poster(for: record))
        case .tickets: card(record, in: section, library: library)
        }
    }

    private func openPoster(_ record: MovieRecord, at slot: HomePosterSlot, source: String, ordinal: Int? = nil) {
        if !reduceMotion, let ticketTransition,
           ticketTransition.present(
               record: record, match: store.library.poster(for: record), at: slot, sourceID: source, ordinal: ordinal
           ) {
            return
        }
        pushDetail(DetailRoute(recordID: record.id, sourceID: source), true)
    }

    private func tile(_ record: MovieRecord, in section: YearSection, match: PosterMatch?) -> some View {
        let source = "wall-\(record.id)"
        let slot = HomePosterSlot.list(record.id)
        return Button {
            openPoster(record, at: slot, source: source)
        } label: {
            PosterTile(
                record: record, match: match, zoom: zoom, sourceID: source,
                homeTransition: ticketTransition
            )
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: record, in: section) }
    }

    private func card(_ record: MovieRecord, in section: YearSection, library: Library) -> some View {
        let source = "card-\(record.id)"
        let match = library.poster(for: record)
        let ordinal = library.ordinal(of: record.id)
        let slot = HomePosterSlot.list(record.id)
        return Button {
            openPoster(record, at: slot, source: source, ordinal: ordinal)
        } label: {
            TicketCard(
                record: record, match: match, ordinal: ordinal, height: ticketHeight,
                controller: ticketTransition
            )
            .modifier(HomePosterAnchor(controller: ticketTransition, slot: slot, kind: .ticket))
            .zoomSource(source, in: zoom)
        }
        .buttonStyle(.plain)
        .contextMenu { menu(for: record, in: section) }
    }

    @ViewBuilder
    private func menu(for record: MovieRecord, in section: YearSection) -> some View {
        Button("编辑", systemImage: "pencil") { editing = record }
        Button("从这部开始放映", systemImage: "play.rectangle") {
            let start = section.records.firstIndex { $0.id == record.id } ?? 0
            play(Screening(title: "\(section.year) 年", records: section.records, start: start))
        }
        Button("删除", systemImage: "trash", role: .destructive) { pendingDelete = record }
    }
}

/// 将需要遍历片库的轮播选片与首页的转场状态分开。
private struct HomeHighlights: View {
    @Environment(MovieStore.self) private var store
    let zoom: Namespace.ID
    let wide: Bool
    let day: Date
    @Binding var heroSeed: UInt64
    let open: (MovieRecord, String) -> Void

    var body: some View {
        let library = store.library
        let items = library.heroItems(on: day, seed: heroSeed)
        if !items.isEmpty {
            HeroCarousel(
                items: items,
                library: library,
                zoom: zoom,
                open: open,
                height: wide ? 320 : 214,
                compact: !wide,
                canRefresh: library.hasRandomizablePool,
                onRefresh: {
                    withAnimation(.smooth(duration: 0.35)) {
                        heroSeed &+= 0x9E37_79B9_7F4A_7C15
                    }
                }
            )
            .padding(.horizontal, 16)
            .padding(.top, wide ? 20 : 18)
        }
    }
}

private extension View {
    @ViewBuilder
    func refreshable(enabled: Bool, action: @escaping @Sendable () async -> Void) -> some View {
        if enabled {
            refreshable(action: action)
        } else {
            self
        }
    }
}

// MARK: - 刊头

private struct Masthead: View {
    let library: Library
    let wide: Bool

    var body: some View {
        // 宽屏时统计数字和刊名排在同一行
        if wide {
            HStack(alignment: .bottom, spacing: 0) {
                brand
                Spacer(minLength: 32)
                HStack(spacing: 44) { stats(fill: false) }
            }
        } else {
            VStack(alignment: .leading, spacing: 20) {
                brand
                HStack(spacing: 0) { stats(fill: true) }
            }
        }
    }

    private var brand: some View {
        HStack(alignment: .center, spacing: 12) {
            Text("影见")
                .font(.system(size: 38, weight: .heavy))
                .foregroundStyle(Palette.ink)
            Rectangle()
                .fill(Palette.accent)
                .frame(width: 1.5, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "CINEMA")
                Text(verbatim: "JOURNAL")
            }
            .font(.system(size: 10, weight: .bold))
            .tracking(3)
            .foregroundStyle(Palette.accent)
        }
    }

    /// 电影、影院、城市分别进入片名纠错、影院总览和观影地图
    @ViewBuilder
    private func stats(fill: Bool) -> some View {
        NavigationLink(value: ToolRoute.titleFix) {
            stat(library.records.count, "部电影", fill: fill, linked: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开片名纠错")
        NavigationLink(value: ToolRoute.cinemas) {
            stat(library.cinemaCount, "家影院", fill: fill, linked: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开影院总览")
        NavigationLink(value: ToolRoute.viewingMap) {
            stat(library.regionCount, "座城市", fill: fill, linked: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开观影地图")
    }

    private func stat(_ value: Int, _ label: String, fill: Bool, linked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: String(value))
                .font(Typeface.numeral(30, weight: .regular))
                .foregroundStyle(Palette.ink)
            HStack(spacing: 3) {
                Text(label)
                if linked {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - 年份

private struct YearHeader: View {
    let section: YearSection
    let onPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text(verbatim: String(section.year))
                    .font(Typeface.numeral(46))
                    .foregroundStyle(Palette.ink)
                Button(action: onPlay) {
                    Label("放映", systemImage: "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .overlay(Capsule().strokeBorder(Palette.accent.opacity(0.45), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
                .accessibilityLabel("放映 \(String(section.year)) 年")
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: "\(section.records.count) 部")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    if section.spend > 0 {
                        Text(verbatim: spend)
                            .font(Typeface.mono(11))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
        }
    }

    private var spend: String {
        (section.hasForeignCurrency ? "约 ¥" : "¥") + Int(section.spend.rounded()).formatted()
    }
}

// MARK: - 海报格

struct PosterTile: View {
    let record: MovieRecord
    let match: PosterMatch?
    let zoom: Namespace.ID
    let sourceID: String
    var homeTransition: TicketTransitionController?

    var body: some View {
        let posterShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { PosterArt(path: match?.poster, title: record.title) }
                .clipShape(posterShape)
                .overlay {
                    posterShape
                        .strokeBorder(Palette.hairline, lineWidth: 0.5)
                }
                // 放右上角：文字海报的片名从左上角开始排
                .overlay(alignment: .topTrailing) {
                    if record.isUpcoming {
                        Text("待看")
                            .font(.system(size: 10, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Palette.amber, in: Capsule())
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(6)
                    }
                }
                .background {
                    ShadowPathBackground(cornerRadius: 9, opacity: 0.16, radius: 10, y: 5)
                }
                .modifier(HomePosterAnchor(controller: homeTransition, slot: .list(record.id), kind: .poster(radius: 9)))
                .zoomSource(sourceID, in: zoom)

            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(verbatim: RecordDate.short(record.date))
                        .font(Typeface.mono(11))
                        .fixedSize()
                        .layoutPriority(1)
                    if let format = record.posterFormat {
                        Circle()
                            .fill(format.color)
                            .frame(width: 5, height: 5)
                            .fixedSize()
                        MarqueeText(text: format.name, fontSize: 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// 显式 shadowPath 的硬件阴影背景，零离屏渲染 pass。
struct ShadowPathBackground: UIViewRepresentable {
    var cornerRadius: CGFloat
    var opacity: Float
    var radius: CGFloat
    var x: CGFloat = 0
    var y: CGFloat
    var isCapsule: Bool = false

    final class ShadowView: UIView {
        var cornerRadius: CGFloat = 0
        var isCapsule = false
        private var lastBounds: CGRect = .zero
        private var lastRadius: CGFloat = -1
        private var lastIsCapsule = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            backgroundColor = .clear
            clipsToBounds = false
            layer.masksToBounds = false
            layer.shadowColor = UIColor.black.cgColor
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            updatePath()
        }

        func updatePath() {
            guard bounds.width > 0, bounds.height > 0 else {
                layer.shadowPath = nil
                lastBounds = .zero
                return
            }
            if bounds != lastBounds || cornerRadius != lastRadius || isCapsule != lastIsCapsule {
                let r = isCapsule ? min(bounds.width, bounds.height) / 2 : cornerRadius
                layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: r).cgPath
                lastBounds = bounds
                lastRadius = cornerRadius
                lastIsCapsule = isCapsule
            }
        }
    }

    func makeUIView(context: Context) -> ShadowView {
        let view = ShadowView()
        apply(to: view)
        return view
    }

    func updateUIView(_ uiView: ShadowView, context: Context) {
        apply(to: uiView)
    }

    private func apply(to view: ShadowView) {
        view.cornerRadius = cornerRadius
        view.isCapsule = isCapsule
        view.layer.shadowOpacity = opacity
        view.layer.shadowRadius = radius
        view.layer.shadowOffset = CGSize(width: x, height: y)
        view.updatePath()
    }
}

/// 直接用字体测量文本宽度判断是否放得下，只有溢出时才启动跑马灯。
private struct MarqueeText: View {
    let text: String
    let fontSize: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var overflows = false

    private var textWidth: CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: fontSize)]).width)
    }

    var body: some View {
        let font = Font.system(size: fontSize)
        let label = Text(verbatim: text).font(font).lineLimit(1)
        if reduceMotion {
            label
        } else {
            let width = textWidth
            label
                .opacity(overflows ? 0 : 1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.size.width > 0 && width > proxy.size.width + 0.5
                } action: { overflows = $0 }
                .overlay(alignment: .leading) {
                    if overflows {
                        ScrollingLabel(text: text, font: font, textWidth: width)
                    }
                }
                .clipped()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
        }
    }
}

private struct ScrollingLabel: View {
    let text: String
    let font: Font
    let textWidth: CGFloat
    @State private var moving = false

    private let gap: CGFloat = 20
    private let speed: CGFloat = 22
    private let pause: TimeInterval = 1.4

    var body: some View {
        let distance = textWidth + gap
        let duration = Double(distance / speed)
        Text(verbatim: " ")
            .font(font)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                let label = Text(verbatim: text).font(font).lineLimit(1).fixedSize()
                HStack(spacing: gap) {
                    label
                    label
                }
                .fixedSize()
                .offset(x: moving ? -distance : 0)
                .animation(moving ? .linear(duration: duration) : nil, value: moving)
            }
            .overlay(alignment: .leading) {
                if moving {
                    LinearGradient(
                        colors: [Palette.background, Palette.background.opacity(0)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 4)
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .trailing) {
                LinearGradient(
                    colors: [Palette.background.opacity(0), Palette.background],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 8)
                .allowsHitTesting(false)
            }
            .task(id: textWidth) {
                // 两份文字首尾相接，系统插值位移，离屏时随视图取消。
                while !Task.isCancelled {
                    moving = false
                    try? await Task.sleep(for: .seconds(pause))
                    guard !Task.isCancelled else { return }
                    moving = true
                    try? await Task.sleep(for: .seconds(duration))
                }
            }
    }
}
