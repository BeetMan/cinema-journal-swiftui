import SwiftUI
import VisionKit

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
    case stats
    case cinemas
    case cinema(String)
    case cinemaMerge
    case titleFix
}

/// 首页弹出的表单
private enum HomeSheet: String, Identifiable {
    case add, addPhoto, addScan, settings, syncSettings
    var id: String { rawValue }
}

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    @State private var path = NavigationPath()
    @State private var sheet: HomeSheet?
    @State private var screening: Screening?
    @State private var query = ""
    @State private var searching = false
    @State private var ticketTransition = TicketTransitionController()
    @Namespace private var zoom

    private var showFAB: Bool {
        !store.records.isEmpty && !searching
    }

    var body: some View {
        let recession = ticketTransition.backgroundRecession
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
                        // 搜索层盖在首页上面，首页不销毁，搜完回来还在原来的位置
                        ZStack {
                            HomeView(
                                zoom: zoom,
                                play: { screening = $0 },
                                pushDetail: pushDetail
                            )
                            if searching {
                                SearchOverlay(query: $query, zoom: zoom) {
                                    withAnimation(.snappy(duration: 0.22)) {
                                        searching = false
                                        query = ""
                                    }
                                }
                                .transition(.opacity)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if showFAB {
                        AddRecordFAB(
                            onAdd: { sheet = .add },
                            onPickPhoto: { sheet = .addPhoto },
                            onScanDocument: { sheet = .addScan }
                        )
                        .padding(.trailing, 20)
                        .padding(.bottom, 16)
                        .transition(.scale(scale: 0.78).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.24), value: showFAB)
                .background(Palette.background)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(searching ? .hidden : .visible, for: .navigationBar)
                .navigationDestination(for: DetailRoute.self) { route in
                    if route.transition == .zoom {
                        MovieDetailPager(route: route)
                            .toolbar(.visible, for: .navigationBar)
                            .zoomDestination(route.sourceID, in: zoom)
                    } else {
                        MovieDetailPager(route: route)
                            .toolbar(.visible, for: .navigationBar)
                    }
                }
                .navigationDestination(for: ToolRoute.self) { route in
                    Group {
                        switch route {
                        case .stats: StatsView(zoom: zoom)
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
                            NavigationLink(value: ToolRoute.stats) {
                                Image(systemName: "chart.bar")
                            }
                            .accessibilityLabel("观影统计")
                        }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !store.records.isEmpty {
                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    searching = true
                                }
                            } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            .accessibilityLabel("搜索")
                        }
                        syncButton
                        moreMenu
                    }
                }
            }
            // 详情页展开时首页柔和压暗（不缩放 NavigationStack，避免顶部导航栏与状态栏脱节露边）
            .overlay {
                Color.black
                    .opacity(recession * 0.25)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            .animation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.4), value: ticketTransition.enterLaunched)
            .animation(.spring(response: 0.36, dampingFraction: 0.9), value: ticketTransition.dismissLaunched)

            if let session = ticketTransition.session {
                TicketDetailPresenter(controller: ticketTransition, session: session)
                    .id(session.id)
            }
        }
        .background(Palette.background.ignoresSafeArea())
        .environment(ticketTransition)
        .tint(Palette.accent)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: RecordFormView()
            case .addPhoto: RecordFormView(initialScanAction: .photoLibrary)
            case .addScan: RecordFormView(initialScanAction: .documentScan)
            case .settings: SettingsView()
            case .syncSettings: SettingsView(open: .sync)
            }
        }
        .fullScreenCover(item: $screening) { screening in
            ScreeningView(screening: screening)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.autoSyncOnActive() }
        }
        .onChange(of: appearance, initial: true) { _, value in
            value.apply()
        }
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

// MARK: - 底部独立添加按钮（FAB）

private struct AddRecordFAB: View {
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
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(colorScheme == .dark ? Color.black.opacity(0.88) : Color.white)
                .frame(width: 56, height: 56)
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
                )
                .overlay(
                    Circle()
                        .strokeBorder(.white.opacity(colorScheme == .dark ? 0.28 : 0.22), lineWidth: 1)
                )
                .shadow(color: Palette.accent.opacity(colorScheme == .dark ? 0.38 : 0.32), radius: 14, y: 7)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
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
