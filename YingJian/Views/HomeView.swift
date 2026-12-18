import SwiftUI
import MovieTrackerCore

/// 首页：刊头 + 最近一场（宽屏是轮播大卡）+ 按年份分组的海报墙或票根卡片，右侧是时间轴
struct HomeView: View {
    @Environment(MovieStore.self) private var store
    @Environment(TicketTransitionController.self) private var ticketTransition
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    let zoom: Namespace.ID
    let play: (Screening) -> Void
    let pushDetail: (DetailRoute, Bool) -> Void

    @State private var pendingDelete: MovieRecord?
    @State private var editing: MovieRecord?
    @State private var tracker = FeedTracker()
    /// 内容区宽度，决定一行排几个
    @State private var contentWidth: CGFloat = 0
    /// 导航栏挡住的高度：跨过这条线的那一行算顶部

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

                    hero(library)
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
            .onGeometryChange(for: CGFloat.self) { $0.size.width - 32 } action: { contentWidth = $0 }
            .overlay {
                if feed.rows.count > 12 {
                    TimeScrubber(feed: feed, tracker: tracker) { mark in
                        proxy.scrollTo(mark.rowID, anchor: .top)
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 88)
                    // 详情页打开或退出动画期间禁用底层时间轴触控，防止误触滑走列表导致返程坐标错位
                    .allowsHitTesting(!ticketTransition.isActive)
                }
            }
        }
        .background(Palette.background)
        // 配好同步后可以下拉同步
        .refreshable(enabled: store.syncConfig != nil) { await store.syncNow() }
        .sheet(item: $editing) { record in
            RecordFormView(editing: record)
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
    private func hero(_ library: Library) -> some View {
        if wide {
            let slides = library.highlights
            if !slides.isEmpty {
                HeroCarousel(slides: slides, library: library, zoom: zoom)
                    .padding(.horizontal, 16)
                    .padding(.top, 28)
            }
        } else if let featured = library.featured {
            let source = "featured-\(featured.id)"
            NavigationLink(value: DetailRoute(recordID: featured.id, sourceID: source)) {
                FeaturedCard(record: featured, match: library.poster(for: featured))
            }
            .buttonStyle(.plain)
            .zoomSource(source, in: zoom)
            .padding(.horizontal, 16)
            .padding(.top, 24)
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
            .padding(.horizontal, 16)
            .padding(.top, first ? 0 : rowSpacing)
        }
    }

    @ViewBuilder
    private func cell(_ record: MovieRecord, in section: YearSection, library: Library) -> some View {
        switch layout {
        case .wall: tile(record, in: section, match: library.poster(for: record))
        case .tickets: card(record, in: section, library: library)
        }
    }

    private func tile(_ record: MovieRecord, in section: YearSection, match: PosterMatch?) -> some View {
        let source = "wall-\(record.id)"
        return PosterTileCell(
            record: record,
            match: match,
            zoom: zoom,
            sourceID: source,
            posterHidden: ticketTransition.hidesHomePoster(for: record.id),
            onPosterFrameChange: { ticketTransition.registerPosterTile($0, cornerRadius: 9, for: record.id) },
            onDisappear: { ticketTransition.unregisterHomeTarget(for: record.id) }
        ) { posterFrame in
            if reduceMotion || posterFrame.width <= 0 || posterFrame.height <= 0 {
                pushDetail(DetailRoute(recordID: record.id, sourceID: source, transition: .zoom), true)
            } else {
                ticketTransition.presentFromPosterWall(
                    record: record,
                    match: match,
                    posterFrame: posterFrame,
                    cornerRadius: 9,
                    sourceID: source
                )
            }
        }
        .contextMenu { menu(for: record, in: section) }
    }

    private func card(_ record: MovieRecord, in section: YearSection, library: Library) -> some View {
        let source = "card-\(record.id)"
        let match = library.poster(for: record)
        let ordinal = library.ordinal(of: record.id)
        let cardHeight: CGFloat = wide ? 196 : 180
        return TicketCardCell(
            record: record,
            match: match,
            ordinal: ordinal,
            height: cardHeight,
            wholeHidden: ticketTransition.hidesWholeTicketCard(for: record.id),
            posterHidden: ticketTransition.hidesHomePoster(for: record.id),
            onFrameChange: { ticketTransition.registerTicketCard($0, height: cardHeight, for: record.id) },
            onDisappear: { ticketTransition.unregisterHomeTarget(for: record.id) }
        ) { cardFrame in
            if reduceMotion || cardFrame.width <= 0 || cardFrame.height <= 0 {
                pushDetail(DetailRoute(recordID: record.id, sourceID: source, transition: .zoom), true)
            } else {
                ticketTransition.presentFromTicket(
                    record: record,
                    match: match,
                    ordinal: ordinal,
                    cardFrame: cardFrame,
                    cardHeight: cardHeight,
                    sourceID: source
                )
            }
        }
        .zoomSource(source, in: zoom)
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

    /// 电影数点进去是片名纠错，影院数、城市数点进去是影院总览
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
        NavigationLink(value: ToolRoute.cinemas) {
            stat(library.regionCount, "座城市", fill: fill, linked: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("打开影院总览")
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

// MARK: - 最近一场

private struct FeaturedCard: View {
    let record: MovieRecord
    let match: PosterMatch?

    var body: some View {
        HStack(alignment: .bottom, spacing: 16) {
            PosterArt(path: match?.poster, title: record.title)
                .frame(width: 92, height: 138)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.45), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 7) {
                Text(label).eyebrow(Palette.amber)
                Text(record.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                if !record.formatTags.isEmpty {
                    FormatTags(record: record, fontSize: 11)
                        .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 196, alignment: .bottomLeading)
        .background {
            PosterArt(path: match?.poster, title: record.title)
                .scaleEffect(1.6)
                .blur(radius: 30, opaque: true)
                .overlay(
                    LinearGradient(
                        colors: [.black.opacity(0.2), .black.opacity(0.78)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        // 背景的海报放大了 1.6 倍，裁剪只管画面不管点按：不限定点按范围的话，
        // 卡片上方刊头的「家影院」「座城市」会被这张卡抢走
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
    }

    private var label: String {
        guard let days = record.daysFromToday else { return "最近一场" }
        if days > 0 { return "下一场 · \(RecordDate.relative(days: days))" }
        if days == 0 { return "今天" }
        return "最近一场 · \(RecordDate.relative(days: days))"
    }

    private var subtitle: String {
        [RecordDate.monthDay(record.date), record.cinema].filter { !$0.isEmpty }.joined(separator: " · ")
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
    var posterHidden = false
    var onPosterFrame: ((CGRect) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay { PosterArt(path: match?.poster, title: record.title) }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                .shadow(color: .black.opacity(0.16), radius: 10, y: 5)
                .opacity(posterHidden ? 0 : 1)
                .onGeometryChange(for: CGRect.self) {
                    $0.frame(in: .global)
                } action: { rect in
                    onPosterFrame?(rect)
                }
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
                    if !record.shortFormat.isEmpty {
                        Circle()
                            .fill(record.shortFormat.hasPrefix("杜比") ? brandTint(formatBrandColor("杜比视界")) : record.brandColor)
                            .frame(width: 5, height: 5)
                            .fixedSize()
                        MarqueeText(text: record.shortFormat, font: .system(size: 11))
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

/// 文本放不下时才启用的轻量横向循环滚动标签；放得下时保持静止，尊重减弱动态效果
private struct MarqueeText: View {
    let text: String
    let font: Font

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var containerWidth: CGFloat = 0
    @State private var textWidth: CGFloat = 0
    @State private var startTime = Date()

    private let gap: CGFloat = 20
    private let speed: CGFloat = 22
    private let pause: TimeInterval = 1.4

    private var overflows: Bool {
        containerWidth > 0 && textWidth > containerWidth + 0.5
    }

    var body: some View {
        // 用单行占位决定宽度与高度，测量文字与滚动层都挂在 overlay 里，绝不撑宽 PosterTile
        Text(verbatim: overflows && !reduceMotion ? " " : text)
            .font(font)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(text)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
            .overlay(alignment: .leading) {
                Text(verbatim: text)
                    .font(font)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .hidden()
                    .accessibilityHidden(true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { textWidth = $0 }
            }
            .overlay(alignment: .leading) {
                if overflows && !reduceMotion {
                    let cycle = textWidth + gap
                    let scrollDuration = Double(cycle / speed)
                    let totalPeriod = pause + scrollDuration
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
                        let elapsed = max(0, context.date.timeIntervalSince(startTime))
                        let t = elapsed.truncatingRemainder(dividingBy: totalPeriod)
                        let offset: CGFloat = t < pause ? 0 : -CGFloat((t - pause) * Double(speed))
                        HStack(spacing: gap) {
                            Text(verbatim: text).font(font).lineLimit(1).fixedSize()
                            Text(verbatim: text).font(font).lineLimit(1).fixedSize()
                        }
                        .offset(x: offset)
                        .frame(width: containerWidth, alignment: .leading)
                        .mask {
                            HStack(spacing: 0) {
                                LinearGradient(
                                    colors: [t < pause ? .black : .clear, .black],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                                .frame(width: 4)
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 8)
                            }
                        }
                    }
                    .onAppear { startTime = Date() }
                    .accessibilityHidden(true)
                }
            }
            .clipped()
    }
}

// MARK: - 海报墙格子入口（记录封面位置以衔接一镜到底）

private struct PosterTileCell: View {
    let record: MovieRecord
    let match: PosterMatch?
    let zoom: Namespace.ID
    let sourceID: String
    let posterHidden: Bool
    let onPosterFrameChange: (CGRect) -> Void
    let onDisappear: () -> Void
    let onTap: (CGRect) -> Void

    @State private var posterFrame: CGRect = .zero

    var body: some View {
        Button {
            onTap(posterFrame)
        } label: {
            PosterTile(
                record: record,
                match: match,
                zoom: zoom,
                sourceID: sourceID,
                posterHidden: posterHidden
            ) { rect in
                posterFrame = rect
                onPosterFrameChange(rect)
            }
        }
        .buttonStyle(.plain)
        .onDisappear { onDisappear() }
    }
}

// MARK: - 票根卡片入口（记录屏幕位置以衔接撕票转场）

private struct TicketCardCell: View {
    let record: MovieRecord
    let match: PosterMatch?
    let ordinal: Int?
    let height: CGFloat
    let wholeHidden: Bool
    let posterHidden: Bool
    let onFrameChange: (CGRect) -> Void
    let onDisappear: () -> Void
    let onTap: (CGRect) -> Void

    @State private var frame: CGRect = .zero

    var body: some View {
        Button {
            onTap(frame)
        } label: {
            TicketCard(record: record, match: match, ordinal: ordinal, height: height, posterHidden: posterHidden)
        }
        .buttonStyle(.plain)
        .opacity(wholeHidden ? 0 : 1)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: { rect in
            frame = rect
            onFrameChange(rect)
        }
        .onDisappear { onDisappear() }
    }
}
