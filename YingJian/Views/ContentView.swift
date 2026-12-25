import SwiftUI
import VisionKit
import MovieTrackerCore

/// 详情页左右滑动的范围
enum DetailScope: Hashable {
    /// 首页的全部记录（新 → 旧）
    case all
    /// 一家影院的记录
    case cinema(String)
    /// 指定的几条，比如搜索结果
    case list([String])
}

/// 打开详情页的路由；sourceID 区分是从海报墙还是主卡打开，缩放转场从对应位置展开
struct DetailRoute: Hashable {
    let recordID: String
    let sourceID: String
    var scope: DetailScope = .all
    var transition: DetailTransitionStyle = .zoom
}

/// 影院总览与整理相关页面的路由
enum ToolRoute: Hashable {
    case search
    case stats
    case cinemas
    case viewingMap
    case cinema(String)
    case cinemaMerge
    case titleFix
}

/// 首页弹出的表单
private enum HomeSheet: Identifiable {
    case add
    case addPhoto
    case addScan
    case addShared(id: UUID, image: UIImage)
    case settings
    case syncSettings

    var id: String {
        switch self {
        case .add: "add"
        case .addPhoto: "addPhoto"
        case .addScan: "addScan"
        case .addShared(let id, _): "shared-\(id.uuidString)"
        case .settings: "settings"
        case .syncSettings: "syncSettings"
        }
    }
}

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(Appearance.highRefreshRateKey) private var preferHighRefreshRate = false
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    @State private var path = NavigationPath()
    @State private var sheet: HomeSheet?
    @State private var sharedQueue: [UIImage] = []
    @State private var undoTrigger = 0
    @State private var screening: Screening?
    @State private var ticketTransition = TicketTransitionController()
    @State private var safeAreaInsets = EdgeInsets()
    @Namespace private var zoom

    private var hasTrailingRail: Bool {
        safeAreaInsets.hasTrailingStatusRail
    }

    private var showFAB: Bool {
        !store.records.isEmpty && path.isEmpty
    }

    var body: some View {
        let toolbarLock = HomeToolbarLock(controller: ticketTransition)
        ZStack {
            NavigationStack(path: $path) {
                Group {
                    if store.records.isEmpty {
                        ContentUnavailableView {
                            Label("还没有观影记录", systemImage: "film.stack")
                        } description: {
                            Text("记下第一场电影，或者连上同步，取回其他设备上的记录")
                        } actions: {
                            Button("新增记录") { sheet = .add }
                                .buttonStyle(.borderedProminent)
                            Button("设置同步") { sheet = .syncSettings }
                        }
                    } else {
                        HomeView(
                            zoom: zoom,
                            play: { screening = $0 },
                            pushDetail: pushDetail
                        )
                        .environment(\.heroAutoplayPaused, scenePhase != .active || !path.isEmpty || sheet != nil || screening != nil)
                    }
                }
                .background(Palette.background)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: DetailRoute.self) { route in
                    if route.transition == .zoom {
                        MovieDetailPager(route: route, library: store.library)
                            .toolbar(.visible, for: .navigationBar)
                            .zoomDestination(route.sourceID, in: zoom)
                    } else {
                        MovieDetailPager(route: route, library: store.library)
                            .toolbar(.visible, for: .navigationBar)
                    }
                }
                .navigationDestination(for: ToolRoute.self) { route in
                    Group {
                        switch route {
                        case .search: SearchView(zoom: zoom)
                        case .stats: StatsView(zoom: zoom)
                        case .viewingMap: ViewingMapView(cities: ViewingCity.grouped(store.records))
                        case .cinemas: CinemaOverviewView()
                        case .cinema(let name): CinemaDetailView(name: name, zoom: zoom)
                        case .cinemaMerge: CinemaMergeView()
                        case .titleFix: TitleFixView()
                        }
                    }
                    .toolbar(.visible, for: .navigationBar)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if !store.records.isEmpty {
                            Button {
                                path.append(ToolRoute.stats)
                            } label: {
                                Image(systemName: "chart.bar")
                                    .foregroundStyle(Palette.ink)
                            }
                            .accessibilityLabel("观影统计")
                            .modifier(toolbarLock)
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !store.records.isEmpty {
                            Button {
                                path.append(ToolRoute.search)
                            } label: {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(Palette.ink)
                            }
                            .accessibilityLabel("搜索与筛选")
                            .modifier(toolbarLock)
                        }
                        syncButton.modifier(toolbarLock)
                        moreMenu.modifier(toolbarLock)
                    }
                }
            }
            .modifier(HomeInteraction(controller: ticketTransition))
            .overlay {
                HomeDimmer(controller: ticketTransition)
            }

            if showFAB {
                AddRecordFAB(
                    diameter: hasTrailingRail ? 48 : 56,
                    onAdd: { sheet = .add },
                    onPickPhoto: { sheet = .addPhoto },
                    onScanDocument: { sheet = .addScan }
                )
                .padding(.trailing, hasTrailingRail ? 24 : 20)
                .padding(.bottom, hasTrailingRail ? 24 : 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .ignoresSafeArea(.container, edges: hasTrailingRail ? .trailing : [])
                .transition(.scale(scale: 0.78).combined(with: .opacity))
            }

            TicketDetailOverlay(controller: ticketTransition)
        }
        .animation(.snappy(duration: 0.24), value: showFAB)
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeAreaInsets = $0 }
        .overlay(alignment: .bottom) {
            if let pending = store.pendingUndo, !ticketTransition.blocksHomeInteraction {
                UndoDeleteToast(
                    title: pending.record.title,
                    onUndo: {
                        undoTrigger += 1
                        withAnimation(.snappy(duration: 0.24)) {
                            store.undoLastDelete()
                        }
                    },
                    onDismiss: {
                        withAnimation(.snappy(duration: 0.22)) {
                            store.dismissUndo()
                        }
                    }
                )
                .padding(.leading, 16)
                .padding(.trailing, showFAB && !hasTrailingRail ? 88 : 16)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.26), value: store.pendingUndo?.id)
        .sensoryFeedback(.success, trigger: undoTrigger)
        .background(Palette.background.ignoresSafeArea())
        .background {
            if #available(iOS 18.0, *) {
                HighRefreshRatePreference(controller: ticketTransition.refreshRate, enabled: preferHighRefreshRate && scenePhase == .active)
                    .allowsHitTesting(false)
            }
        }
        .alert("未能保存更改", isPresented: Binding(
            get: { store.saveError != nil },
            set: { if !$0 { store.saveError = nil } }
        )) {
            Button("好") {}
        } message: {
            Text(store.saveError ?? "")
        }
        .environment(ticketTransition)
        .tint(Palette.accent)
        .sheet(item: $sheet, onDismiss: {
            presentNextSharedTicketIfNeeded()
        }) { sheet in
            Group {
                switch sheet {
                case .add: RecordFormView()
                case .addPhoto: RecordFormView(initialScanAction: .photoLibrary)
                case .addScan: RecordFormView(initialScanAction: .documentScan)
                case .addShared(_, let image): RecordFormView(initialImage: image)
                case .settings: SettingsView()
                case .syncSettings: SettingsView(open: .sync)
                }
            }
            .environment(store)
        }
        .fullScreenCover(item: $screening) { screening in
            ScreeningView(screening: screening)
                .environment(store)
        }
        .environment(ticketTransition.refreshRate)
        .onOpenURL { url in
            if url.scheme == "yingjian" {
                drainSharedTickets()
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active {
                store.autoSyncOnActive()
                drainSharedTickets()
            }
        }
        .onChange(of: appearance, initial: true) { _, value in
            value.apply()
        }
    }

    private func drainSharedTickets() {
        let incoming = SharedTicketInbox.dequeueAll()
        guard !incoming.isEmpty else { return }
        sharedQueue.append(contentsOf: incoming)
        presentNextSharedTicketIfNeeded()
    }

    private func presentNextSharedTicketIfNeeded() {
        guard sheet == nil, !sharedQueue.isEmpty else { return }
        let next = sharedQueue.removeFirst()
        if ticketTransition.isActive {
            ticketTransition.dismissImmediately()
        }
        sheet = .addShared(id: UUID(), image: next)
    }

    private func pushDetail(_ route: DetailRoute, animated: Bool) {
        if animated {
            path.append(route)
        } else {
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) {
                path.append(route)
            }
        }
    }

    /// 更多菜单：收纳布局切换、放映模式与设置，让顶栏保持简洁
    private var moreMenu: some View {
        Menu {
            if !store.records.isEmpty {
                Section("视图") {
                    Picker("布局", selection: $layout) {
                        ForEach(HomeLayout.allCases) { item in
                            Label(item.label, systemImage: item.icon).tag(item)
                        }
                    }
                }
                Section("放映") {
                    Button("放映全部", systemImage: "play.rectangle") {
                        screening = Screening(title: "全部", records: store.library.records)
                    }
                    Button("随机放映", systemImage: "shuffle") {
                        screening = Screening(title: "随机", records: store.library.records, shuffled: true)
                    }
                }
                Section {
                    Button("观影统计", systemImage: "chart.bar") {
                        path.append(ToolRoute.stats)
                    }
                }
            }
            Section {
                Button("设置", systemImage: "gearshape") {
                    sheet = .settings
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Palette.ink)
        }
        .accessibilityLabel("更多")
    }

    /// 点一下立即同步（没配置时去设置）；长按看同步状态（与网页版顶栏同步按钮一致）
    private var syncButton: some View {
        Menu {
            Section(syncStatus) {
                Button("同步设置", systemImage: "gearshape") { sheet = .syncSettings }
            }
        } label: {
            Image(systemName: store.syncError == nil
                  ? "arrow.triangle.2.circlepath"
                  : "exclamationmark.arrow.triangle.2.circlepath")
                .foregroundStyle(store.syncError == nil ? Palette.ink : Palette.accent)
                .symbolEffect(.pulse, isActive: store.isSyncing)
        } primaryAction: {
            if store.syncConfig == nil {
                sheet = .syncSettings
            } else {
                Task { await store.syncNow() }
            }
        }
        .accessibilityLabel(store.syncConfig == nil ? "设置同步" : "立即同步")
    }

    private var syncStatus: String {
        if store.syncConfig == nil { return "还没设置同步" }
        if store.isSyncing { return "正在同步…" }
        if let error = store.syncError { return "同步失败：\(error.localizedDescription)" }
        if let date = store.lastSyncDate { return "上次同步：\(date.formatted(.relative(presentation: .named)))" }
        return "还没同步过"
    }
}

/// 只更新首页的交互状态，避免在松手时重新构建导航栈和影片列表。
private struct HomeInteraction: ViewModifier {
    let controller: TicketTransitionController

    func body(content: Content) -> some View {
        let locked = controller.blocksHomeInteraction
        content
            .allowsHitTesting(!locked)
            .accessibilityHidden(locked)
            .scrollDisabled(locked)
    }
}

/// 系统导航栏独立处理按钮事件。
private struct HomeToolbarLock: ViewModifier {
    let controller: TicketTransitionController

    func body(content: Content) -> some View {
        content.disabled(controller.blocksHomeInteraction)
    }
}

/// 只有遮罩跟随拖动变化，首页和导航栏不订阅手势进度。
private struct HomeDimmer: View {
    let controller: TicketTransitionController

    var body: some View {
        Color.black
            .opacity(controller.backgroundRecession * 0.25)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.4), value: controller.enterLaunched)
            .animation(.spring(response: 0.36, dampingFraction: 0.9), value: controller.isClosing)
    }
}

// MARK: - 底部独立添加按钮（FAB）

private struct AddRecordFAB: View {
    var diameter: CGFloat = 56
    let onAdd: () -> Void
    let onPickPhoto: () -> Void
    let onScanDocument: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var tapCount = 0

    var body: some View {
        Button {
            tapCount += 1
            onAdd()
        } label: {
            Image(systemName: "plus")
                .font(.system(size: diameter <= 48 ? 20 : 22, weight: .semibold))
                .imageScale(.large)
                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
                .frame(width: diameter, height: diameter)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [Color(hex: 0xFBBF24), Color(hex: 0xD97706)]
                                    : [Color(hex: 0xC8610B), Color(hex: 0x9A4407)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: Palette.accent.opacity(colorScheme == .dark ? 0.38 : 0.32), radius: 14, y: 7)
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                )
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.28 : 0.22), lineWidth: 1)
                )
        }
        .buttonStyle(FABPressStyle())
        .contextMenu {
            Button("从相册识票", systemImage: "photo.on.rectangle", action: onPickPhoto)
            if VNDocumentCameraViewController.isSupported {
                Button("扫描纸质票", systemImage: "doc.viewfinder", action: onScanDocument)
            }
            Button("手动录入", systemImage: "square.and.pencil", action: onAdd)
        }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: tapCount)
        .accessibilityLabel("新增记录")
        .accessibilityHint("长按可直接识票或扫描纸质票")
        .modifier(FABTransitionVisibility())
    }
}

/// 隔离转场显隐状态读取，避免松手帧重建 FAB 按钮、渐变与菜单。
private struct FABTransitionVisibility: ViewModifier {
    @Environment(TicketTransitionController.self) private var ticketTransition

    func body(content: Content) -> some View {
        let hidden = ticketTransition.blocksHomeInteraction
        content
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

private struct FABPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.91 : 1)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

// MARK: - 删除撤销横幅

private struct UndoDeleteToast: View {
    let title: String
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.amber)
            Text("已删除《\(title)》")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("撤销", action: onUndo)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundStyle(Palette.amber)
                .buttonStyle(.plain)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(Color(hex: 0x1E1B18).opacity(0.95), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .frame(maxWidth: 420)
    }
}
