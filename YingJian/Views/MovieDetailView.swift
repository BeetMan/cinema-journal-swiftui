import SwiftUI
import MovieTrackerCore

/// 详情页：左右滑动切换相邻的影片。首页进来是全部记录（新 → 旧），影院页是这家影院的，搜索是结果。
/// 编辑、删除放在这一层：相邻几页会预先建好，放在每页里工具栏会出现好几个「编辑」
struct MovieDetailPager: View {
    var overlayController: TicketTransitionController? = nil
    var overlaySessionID: UUID? = nil
    var overlaySafeInsets: EdgeInsets = EdgeInsets()
    var onCurrentChange: ((String) -> Void)? = nil
    var onScrollAtTopChange: ((Bool) -> Void)? = nil
    var onOverlayClose: (() -> Void)? = nil
    var onDeleteClose: (() -> Void)? = nil

    @Environment(MovieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var current: String?
    /// 进来时定下的顺序：在这里改了日期、影院，页面也不会跳走
    @State private var ids: [String]
    @State private var editing: MovieRecord?
    @State private var sharing: MovieRecord?
    @State private var screening: Screening?
    @State private var pendingDelete: MovieRecord?
    @State private var deleteOnExit: String?

    init(
        route: DetailRoute,
        library: Library,
        overlayController: TicketTransitionController? = nil,
        overlaySessionID: UUID? = nil,
        overlaySafeInsets: EdgeInsets = EdgeInsets(),
        onCurrentChange: ((String) -> Void)? = nil,
        onScrollAtTopChange: ((Bool) -> Void)? = nil,
        onOverlayClose: (() -> Void)? = nil,
        onDeleteClose: (() -> Void)? = nil
    ) {
        self.overlayController = overlayController
        self.overlaySessionID = overlaySessionID
        self.overlaySafeInsets = overlaySafeInsets
        self.onCurrentChange = onCurrentChange
        self.onScrollAtTopChange = onScrollAtTopChange
        self.onOverlayClose = onOverlayClose
        self.onDeleteClose = onDeleteClose
        _current = State(initialValue: route.recordID)
        _ids = State(initialValue: Self.scopeIDs(for: route, in: library))
    }

    private var isOverlay: Bool { overlayController != nil }
    private var hasTrailingRail: Bool {
        overlaySafeInsets.hasTrailingStatusRail
    }

    var body: some View {
        let library = store.library
        let record = current.flatMap { library.record(id: $0) }
        let topContentInset: CGFloat = isOverlay
            ? (hasTrailingRail ? 44 : overlaySafeInsets.top + TicketTransitionController.overlayTopBarHeight)
            : 0
        let trailingSafeInset: CGFloat = isOverlay ? overlaySafeInsets.trailing : 0
        let leadingSafeInset: CGFloat = isOverlay ? overlaySafeInsets.leading : 0
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(ids, id: \.self) { id in
                        // 只按视口估算页宽，避免预排前面各页的文字。高度由横向滚动容器提供。
                        Color.clear
                            .containerRelativeFrame(.horizontal)
                            .overlay {
                                MovieDetailView(
                                    recordID: id,
                                    overlayController: overlayController,
                                    isCurrentPage: id == current,
                                    topContentInset: topContentInset,
                                    leadingSafeInset: leadingSafeInset,
                                    trailingSafeInset: trailingSafeInset,
                                    bottomSafeInset: isOverlay ? overlaySafeInsets.bottom : 0,
                                    onScrollAtTopChange: onScrollAtTopChange
                                ) { pendingDelete = $0 }
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $current)
            .modifier(KeepsPageAligned(current: current, proxy: proxy, overlayController: overlayController))
        }
        .hidesTopScrollEdgeEffect()
        // 相邻那页不从两侧安全区（Duo 右边的状态栏一列、横屏时的刘海两侧）露出来
        .clipShape(HorizontalClip())
        // 用同步 overlay 叠放导航控件：iOS 26+ 标准机改由顶层 UnifiedTopBarOverlay 无缝形变接管，
        // iOS 17–25 与 iPhone Duo 右侧栏形态继续使用页面内 overlayChrome。
        .overlay(alignment: .top) {
            if let overlayController, !overlayController.usesUnifiedTopBar || hasTrailingRail {
                Group {
                    if #available(iOS 26.0, *) {
                        GlassEffectContainer(spacing: 0) {
                            overlayChrome(ids: ids, record: record, library: library)
                        }
                    } else {
                        overlayChrome(ids: ids, record: record, library: library)
                    }
                }
                .modifier(DetailBarFade(controller: overlayController))
            }
        }
        // 背景跟着当前这部片平滑过渡，旧图 100% 托底、新图 0 → 1 淡入，中间绝不闪黑
        .background {
            if let record {
                CrossfadingBackdrop(
                    recordID: record.id,
                    path: library.poster(for: record)?.poster,
                    title: record.title
                )
                // 首页画布已经铺满屏幕，再扩展安全区会让下拉起手时的背景纹理变高。
                .ignoresSafeArea(edges: isOverlay ? [] : .all)
            } else {
                Palette.background.ignoresSafeArea()
            }
        }
        .onAppear {
            if let current { onCurrentChange?(current) }
            syncDetailChrome(ids: ids, record: record, library: library)
        }
        .onChange(of: current) { _, value in
            if let value { onCurrentChange?(value) }
            let nextRecord = value.flatMap { library.record(id: $0) }
            syncDetailChrome(ids: ids, record: nextRecord, library: library)
        }
        .onChange(of: ids.count) { _, _ in
            syncDetailChrome(ids: ids, record: record, library: library)
        }
        .onChange(of: record?.id) { _, _ in
            syncDetailChrome(ids: ids, record: record, library: library)
        }
        .onChange(of: hasTrailingRail) { _, _ in
            syncDetailChrome(ids: ids, record: record, library: library)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isOverlay {
                if ids.count > 1, let i = current.flatMap({ ids.firstIndex(of: $0) }) {
                    ToolbarItem(placement: .principal) {
                        pagePill(index: i, total: ids.count)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        openCoverFlow(startingAt: record, in: library)
                    } label: {
                        Image(systemName: "play.rectangle")
                            .foregroundStyle(Palette.ink)
                    }
                    .accessibilityLabel("放映全部")
                    .disabled(record == nil)

                    Button {
                        sharing = record
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundStyle(Palette.ink)
                    }
                    .accessibilityLabel("分享票根")
                    .disabled(record == nil)

                    Button {
                        editing = record
                    } label: {
                        Image(systemName: "pencil")
                            .foregroundStyle(Palette.ink)
                    }
                    .accessibilityLabel("编辑")
                    .disabled(record == nil)
                }
            }
        }
        .sheet(item: $editing) { record in
            RecordFormView(editing: record)
                .environment(store)
        }
        .sheet(item: $sharing) { record in
            SharePreviewSheet(mode: .ticket(record: record))
                .environment(store)
        }
        .fullScreenCover(item: $screening) { screening in
            ScreeningView(screening: screening)
                .environment(store)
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
                if let onDeleteClose {
                    onDeleteClose()
                } else {
                    dismiss()
                }
            }
        } message: { record in
            Text("「\(record.title)」会从所有同步的设备上删除")
        }
        .onDisappear {
            if let deleteOnExit { store.delete(id: deleteOnExit) }
        }
    }

    /// 垫一层深色磨砂：海报偏亮时（比如沙丘）白字照样看得清；往下滚时票根的字从底下经过，
    /// 也被虚化压暗，不会和页码叠成一团
    private func pagePill(index: Int, total: Int) -> some View {
        Text(verbatim: "\(index + 1) / \(total)")
            .font(Typeface.mono(12))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .accessibilityLabel("第 \(index + 1) 部，共 \(total) 部，左右滑动切换")
    }

    /// 同树呈现时的悬浮控件：普通机放顶栏，iPhone Duo 侧边状态栏形态把返回、放映、分享和编辑图标放到右侧侧栏
    @ViewBuilder
    private func overlayChrome(ids: [String], record: MovieRecord?, library: Library) -> some View {
        if hasTrailingRail {
            ZStack(alignment: .topTrailing) {
                if ids.count > 1, let i = current.flatMap({ ids.firstIndex(of: $0) }) {
                    pagePill(index: i, total: ids.count)
                        .frame(maxWidth: .infinity)
                        .padding(.leading, overlaySafeInsets.leading)
                        .padding(.trailing, overlaySafeInsets.trailing)
                        .padding(.top, 14)
                }

                // 紧跟 iPhone Duo 右侧状态区下方：与系统工具栏同直径 48pt、同边距 24pt 的返回圆钮 + 三合一竖胶囊
                VStack(spacing: 12) {
                    overlayBackButton(size: 48)
                    VStack(spacing: 2) {
                        overlayActionIcon("play.rectangle", label: "放映全部", width: 48, height: 48, iconSize: 17, disabled: record == nil) {
                            openCoverFlow(startingAt: record, in: library)
                        }
                        overlayActionIcon("square.and.arrow.up", label: "分享票根", width: 48, height: 48, iconSize: 17, disabled: record == nil) {
                            sharing = record
                        }
                        overlayActionIcon("pencil", label: "编辑", width: 48, height: 48, iconSize: 17, disabled: record == nil) {
                            editing = record
                        }
                    }
                    .padding(.vertical, 2)
                    .overlayBarGlass(circle: false)
                }
                .padding(.trailing, 24)
                .padding(.top, sizeClass == .regular ? 124 : 174)
            }
        } else {
            let actionPill = HStack(spacing: 11) {
                overlayActionIcon("play.rectangle", label: "放映全部", width: 44, height: 44, iconSize: 17, disabled: record == nil) {
                    openCoverFlow(startingAt: record, in: library)
                }
                overlayActionIcon("square.and.arrow.up", label: "分享票根", width: 44, height: 44, iconSize: 17, disabled: record == nil) {
                    sharing = record
                }
                overlayActionIcon("pencil", label: "编辑", width: 44, height: 44, iconSize: 17, disabled: record == nil) {
                    editing = record
                }
            }
            .padding(.horizontal, 2)
            .overlayBarGlass(circle: false)

            Group {
                if sizeClass == .compact {
                    // 窄屏与系统 NavigationStack 顶栏一致：页码紧跟返回钮，避免与加宽后的三图标胶囊碰撞
                    HStack(spacing: 16) {
                        overlayBackButton(size: 44)
                        if ids.count > 1, let i = current.flatMap({ ids.firstIndex(of: $0) }) {
                            pagePill(index: i, total: ids.count)
                        }
                        Spacer(minLength: 8)
                        actionPill
                    }
                } else {
                    ZStack {
                        HStack {
                            overlayBackButton(size: 44)
                            Spacer()
                            actionPill
                        }
                        if ids.count > 1, let i = current.flatMap({ ids.firstIndex(of: $0) }) {
                            pagePill(index: i, total: ids.count)
                        }
                    }
                }
            }
            .padding(.horizontal, overlayHorizontalPadding)
            .padding(.leading, overlaySafeInsets.leading)
            .padding(.trailing, overlaySafeInsets.trailing)
            .frame(height: 44)
            .padding(.top, max(8, overlaySafeInsets.top))
        }
    }

    private var overlayHorizontalPadding: CGFloat {
        if #available(iOS 26.0, *) { return 20 }
        return 16
    }

    private func syncDetailChrome(ids: [String], record: MovieRecord?, library: Library) {
        guard let overlayController, overlayController.usesUnifiedTopBar, !hasTrailingRail else { return }
        if let overlaySessionID, overlayController.session?.id != overlaySessionID { return }
        let chrome = overlayController.detailChrome
        chrome.sessionID = overlaySessionID ?? overlayController.session?.id
        chrome.hasRecord = record != nil
        chrome.pageIndex = current.flatMap { ids.firstIndex(of: $0) }
        chrome.pageTotal = ids.count
        chrome.onClose = { onOverlayClose?() }
        chrome.onPlay = { openCoverFlow(startingAt: record, in: library) }
        chrome.onShare = { sharing = record }
        chrome.onEdit = { editing = record }
    }

    private func openCoverFlow(startingAt record: MovieRecord?, in library: Library) {
        let all = library.records
        guard !all.isEmpty else { return }
        let start = record.flatMap { rec in all.firstIndex { $0.id == rec.id } } ?? 0
        screening = Screening(title: "全部", records: all, start: start)
    }

    private func overlayActionIcon(
        _ symbol: String,
        label: String,
        width: CGFloat,
        height: CGFloat,
        iconSize: CGFloat,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .medium))
                .imageScale(.large)
                .foregroundStyle(Palette.ink)
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(disabled)
    }

    private func overlayBackButton(size: CGFloat) -> some View {
        Button {
            onOverlayClose?()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: size >= 48 ? 18 : 17, weight: .medium))
                .imageScale(.large)
                .foregroundStyle(Palette.ink)
                .frame(width: size, height: size)
                .overlayBarGlass(circle: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回")
    }

    private static func scopeIDs(for route: DetailRoute, in library: Library) -> [String] {
        let ids: [String] = switch route.scope {
        case .all: library.records.map(\.id)
        case .cinema(let name): library.records(atCinema: name).map(\.id)
        case .list(let list): list.filter { library.record(id: $0) != nil }
        }
        return ids.contains(route.recordID) ? ids : [route.recordID]
    }
}

private struct DetailBarFade: ViewModifier {
    let controller: TicketTransitionController

    func body(content: Content) -> some View {
        let visible = controller.enterLaunched && !controller.isClosing
        let opacity = visible ? max(0, 1 - controller.drag.progress * 2.4) : 0
        content
            .visualEffect { bar, _ in bar.opacity(opacity) }
            .animation(.easeOut(duration: 0.16).delay(0.20), value: controller.enterLaunched)
            .animation(.easeOut(duration: 0.08), value: controller.isClosing)
    }
}

/// 详情页「原始票根」留档卡片：后台解码图片保证翻页流畅，点击全屏放大查看
private struct TicketPhotoCard: View {
    let recordID: String

    @Environment(MovieStore.self) private var store
    @State private var image: UIImage?
    @State private var showViewer = false

    var body: some View {
        Button {
            if image != nil { showViewer = true }
        } label: {
            HStack(spacing: 14) {
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Palette.ink.opacity(0.08))
                            .overlay {
                                ProgressView().controlSize(.small)
                            }
                    }
                }
                .frame(width: 44, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.8)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("原始票根")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text("已在本机留档 · 点击查看大图")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.muted.opacity(0.75))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .card(radius: 14)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看留档的原始票根图片")
        .task(id: "\(recordID)-\(store.ticketPhotoRevision)") {
            let photos = store.ticketPhotos
            let id = recordID
            image = await Task.detached(priority: .utility) {
                photos.load(for: id)
            }.value
        }
        .sheet(isPresented: $showViewer) {
            if let image {
                TicketImageViewer(image: image) {
                    showViewer = false
                }
                .presentationDetents([.large])
            }
        }
    }
}

/// 详情页的一页：海报 + 票根 + 影片资料；宽屏时海报在左、票根在右
struct MovieDetailView: View {
    let recordID: String
    let overlayController: TicketTransitionController?
    var isCurrentPage = true
    var topContentInset: CGFloat = 0
    var leadingSafeInset: CGFloat = 0
    var trailingSafeInset: CGFloat = 0
    var bottomSafeInset: CGFloat = 0
    var onScrollAtTopChange: ((Bool) -> Void)? = nil
    let onDelete: (MovieRecord) -> Void

    @Environment(MovieStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let library = store.library
        let infoMotion = DetailInfoMotion(controller: isCurrentPage ? overlayController : nil)
        let topObserver = ScrollAtTopObserver(active: isCurrentPage, onAtTopChange: onScrollAtTopChange)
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
                            ticketPhotoCard(recordID: record.id)
                            FilmInfoSection(record: record, match: match)
                            deleteButton(record)
                        }
                        .frame(maxWidth: 520)
                        .modifier(infoMotion)
                    }
                    .padding(.horizontal, 40)
                    .padding(.top, topContentInset + 16)
                    .padding(.bottom, 48 + bottomSafeInset)
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, leadingSafeInset)
                    .padding(.trailing, trailingSafeInset)
                    .modifier(topObserver)
                } else {
                    VStack(spacing: 26) {
                        poster(match, title: record.title, width: 210)
                            .padding(.top, topContentInset + 12)
                        VStack(spacing: 26) {
                            titleBlock(record, match: match, alignment: .center)
                            ticket
                            ticketPhotoCard(recordID: record.id)
                            FilmInfoSection(record: record, match: match)
                            deleteButton(record)
                                .padding(.top, 6)
                        }
                        .modifier(infoMotion)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 48 + bottomSafeInset)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, leadingSafeInset)
                    .padding(.trailing, trailingSafeInset)
                    .modifier(topObserver)
                }
            }
        } else {
            ContentUnavailableView("这条记录已删除", systemImage: "film")
        }
    }

    private func poster(_ match: PosterMatch?, title: String, width: CGFloat) -> some View {
        PosterArt(path: match?.poster, title: title, size: "w500")
            .frame(width: width, height: (width * 1.5).rounded())
            .modifier(DetailPosterSurface(
                shape: RoundedRectangle(cornerRadius: 14, style: .continuous),
                uniformShadowRadius: 14
            ))
            .modifier(DetailPosterPosition(controller: overlayController, recordID: recordID, isCurrentPage: isCurrentPage))
    }

    @ViewBuilder
    private func ticketPhotoCard(recordID: String) -> some View {
        if store.hasTicketPhoto(for: recordID) {
            TicketPhotoCard(recordID: recordID)
        }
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

private struct DetailPosterPosition: ViewModifier {
    let controller: TicketTransitionController?
    let recordID: String
    let isCurrentPage: Bool

    func body(content: Content) -> some View {
        if let controller {
            let hidden = controller.hidesDetailPoster(for: recordID)
            content
                .opacity(hidden ? 0 : 1)
                .animation(nil, value: hidden)
                .onGeometryChange(for: CGRect?.self) { [isCurrentPage] geo in
                    isCurrentPage ? geo.frame(in: .named(TicketTransitionController.Space.page)) : nil
                } action: { frame in
                    if let frame { controller.reportDetailPosterFrame(frame, for: recordID) }
                }
        } else {
            content
        }
    }
}

/// 片名和观影信息稍晚于海报出现，拖动时随手指淡出，取消时跟随卡片回弹。
private struct DetailInfoMotion: ViewModifier {
    let controller: TicketTransitionController?

    func body(content: Content) -> some View {
        let entering = controller?.enterLaunched == false
        let closing = controller?.isClosing == true
        let progress = controller?.drag.progress ?? 0
        content
            .compositingGroup()
            .opacity(entering || closing ? 0 : 1 - progress)
            .offset(y: entering ? 16 : 0)
            .animation(.easeOut(duration: 0.24).delay(0.15), value: entering)
            .animation(.easeOut(duration: 0.12), value: closing)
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

    /// 悬浮顶栏按钮的玻璃质感（iOS 26 用原生 Liquid Glass，低版本回退磨砂材质）
    @ViewBuilder
    func overlayBarGlass(circle: Bool) -> some View {
        if #available(iOS 26.0, *) {
            if circle {
                self.glassEffect(.regular.interactive(), in: .circle)
            } else {
                self.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            if circle {
                self.background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(Palette.hairline, lineWidth: 0.5))
            } else {
                self.background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 0.5))
            }
        }
    }
}

/// 实时上报当前页纵向 ScrollView 是否在最顶部，供下拉退出手势精准判断是否接管
private struct ScrollAtTopObserver: ViewModifier {
    let active: Bool
    let onAtTopChange: ((Bool) -> Void)?

    @State private var atTop = true

    func body(content: Content) -> some View {
        if let onAtTopChange {
            content
                .onGeometryChange(for: Bool.self) { geo in
                    geo.frame(in: .scrollView(axis: .vertical)).minY >= -4
                } action: { value in
                    atTop = value
                    if active { onAtTopChange(value) }
                }
                .onChange(of: active, initial: true) { _, isActive in
                    if isActive { onAtTopChange(atTop) }
                }
        } else {
            content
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
    let overlayController: TicketTransitionController?

    @State private var idle = true

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, phase in
                    idle = phase == .idle
                    if phase == .interacting { overlayController?.finishEntering() }
                }
                .onScrollGeometryChange(for: PagerLayout.self) { geometry in
                    PagerLayout(pageWidth: geometry.containerSize.width, contentWidth: geometry.contentSize.width)
                } action: { _, _ in
                    guard idle, let current else { return }
                    proxy.scrollTo(current, anchor: .leading)
                }
        } else {
            // iOS 17 通过容器宽度对齐初始页，用页码变化判断翻页。
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
                    if let current { proxy.scrollTo(current, anchor: .leading) }
                }
                .onChange(of: current) { _, _ in overlayController?.finishEntering() }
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

/// 平滑过渡的虚化海报背景：旧背景 100% 不透明托底，新背景在上方从 0 → 1 线性叠化，
/// 任意过渡时刻总不透明度恒为 1，左右翻页背景色自然过渡、彻底不闪黑
private struct CrossfadingBackdrop: View {
    private let layer: Layer
    @State private var current: Layer
    @State private var previous: Layer?
    @State private var cleanupTask: Task<Void, Never>?

    // 同一条记录改名或重新匹配海报时，背景也要随之切换。
    private struct Layer: Hashable {
        let recordID: String
        let path: String?
        let title: String
    }

    init(recordID: String, path: String?, title: String) {
        let layer = Layer(recordID: recordID, path: path, title: title)
        self.layer = layer
        _current = State(initialValue: layer)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Palette.background
            if let previous {
                Backdrop(path: previous.path, title: previous.title)
                    .id(previous)
            }
            CrossfadeInBackdrop(
                path: current.path,
                title: current.title,
                animateIn: previous != nil
            )
            .id(current)
        }
        .onChange(of: layer) { _, next in
            cleanupTask?.cancel()
            previous = current
            current = next
            // 淡入完全覆盖后释放旧层，此时 current 已是 100% 不透明，卸载完全不可见
            cleanupTask = Task {
                try? await Task.sleep(for: .milliseconds(520))
                guard !Task.isCancelled else { return }
                previous = nil
            }
        }
    }
}

/// 独立挂载的新背景层：从 0 → 1 平滑淡入，不会被同轮状态更新合并掉动画
private struct CrossfadeInBackdrop: View {
    let path: String?
    let title: String
    let animateIn: Bool

    @State private var opacity: Double

    init(path: String?, title: String, animateIn: Bool) {
        self.path = path
        self.title = title
        self.animateIn = animateIn
        _opacity = State(initialValue: animateIn ? 0 : 1)
    }

    var body: some View {
        Backdrop(path: path, title: title)
            .opacity(opacity)
            .onAppear {
                guard animateIn, opacity < 1 else { return }
                withAnimation(.easeInOut(duration: 0.45)) {
                    opacity = 1
                }
            }
    }
}

/// 单张虚化海报背景：有缓存海报时复用 48px 预模糊纹理 + 渐变叠层，避免实时大半径模糊与离屏 mask。
private struct Backdrop: View {
    let path: String?
    let title: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var blurredImage: UIImage?

    init(path: String?, title: String) {
        self.path = path
        self.title = title
        _blurredImage = State(initialValue: PosterLoader.shared.cachedBlurredBackdrop(for: path))
    }

    private var url: URL? { path.flatMap { PosterLoader.url($0, size: "w342") } }

    var body: some View {
        let alpha = colorScheme == .dark ? 0.7 : 0.5
        ZStack(alignment: .top) {
            Palette.background
            if let blurredImage {
                Image(uiImage: blurredImage)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 560)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            stops: [
                                .init(color: Palette.background.opacity(1 - alpha), location: 0),
                                .init(color: Palette.background.opacity(1 - alpha * 0.7), location: 0.55),
                                .init(color: Palette.background, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
            } else if url == nil {
                // 无海报的文字封面保留原有模糊回落效果。
                TypographicPoster(title: title)
                    .compositingGroup()
                    .frame(height: 560)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .blur(radius: 60, opaque: true)
                    .opacity(alpha)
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
                    .drawingGroup()
            }
        }
        .task(id: path) {
            guard blurredImage == nil, let path else { return }
            let src = PosterLoader.shared.bestCachedImage(for: path)
            guard let blurred = await PosterLoader.shared.loadBlurredBackdrop(for: path, source: src) else { return }
            withAnimation(.easeOut(duration: 0.22)) { blurredImage = blurred }
        }
    }
}
