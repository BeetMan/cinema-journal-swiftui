import SwiftUI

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
}

/// 首页弹出的表单
private enum HomeSheet: String, Identifiable {
    case add, settings, syncSettings
    var id: String { rawValue }
}

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(HomeLayout.storageKey) private var layout = HomeLayout.wall
    @State private var sheet: HomeSheet?
    @State private var screening: Screening?
    @State private var query = ""
    @State private var searching = false
    @Namespace private var zoom

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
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
                    // 搜索结果盖在首页上面，首页不销毁，搜完回来还在原来的位置
                    ZStack {
                        HomeView(zoom: zoom) { screening = $0 }
                        if !trimmedQuery.isEmpty {
                            SearchResultsView(query: trimmedQuery, zoom: zoom)
                        }
                    }
                }
            }
            .background(Palette.background)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                isPresented: $searching,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: "片名、影院、城市、制式、备注"
            )
            .navigationDestination(for: DetailRoute.self) { route in
                MovieDetailPager(route: route)
                    .zoomDestination(route.sourceID, in: zoom)
            }
            .navigationDestination(for: ToolRoute.self) { route in
                switch route {
                case .toolbox: ToolboxView()
                case .cinemas: CinemaOverviewView()
                case .cinema(let name): CinemaDetailView(name: name, zoom: zoom)
                case .cinemaMerge: CinemaMergeView()
                case .titleFix: TitleFixView()
                }
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { sheet = .settings } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                    if !store.records.isEmpty {
                        NavigationLink(value: ToolRoute.toolbox) {
                            Image(systemName: "wrench.and.screwdriver")
                        }
                        .accessibilityLabel("工具箱")
                        displayMenu
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !store.records.isEmpty {
                        Button { searching = true } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel("搜索")
                    }
                    syncButton
                    Button { sheet = .add } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新增记录")
                }
            }
        }
        .tint(Palette.accent)
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .add: RecordFormView()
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

    /// 布局切换与放映模式
    private var displayMenu: some View {
        Menu {
            Picker("布局", selection: $layout) {
                ForEach(HomeLayout.allCases) { item in
                    Label(item.label, systemImage: item.icon).tag(item)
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
        } label: {
            Image(systemName: layout.icon)
        }
        .accessibilityLabel("显示方式")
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
