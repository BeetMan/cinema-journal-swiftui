import SwiftUI

/// 打开详情页的路由；sourceID 区分是从海报墙还是主卡打开，缩放转场从对应位置展开
struct DetailRoute: Hashable {
    let recordID: String
    let sourceID: String
}

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false
    @Namespace private var zoom

    var body: some View {
        NavigationStack {
            Group {
                if store.records.isEmpty {
                    ContentUnavailableView(
                        "还没有观影记录",
                        systemImage: "film.stack",
                        description: Text("同步一次，或手动添加第一条记录")
                    )
                } else {
                    HomeView(zoom: zoom)
                }
            }
            .background(Palette.background)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: DetailRoute.self) { route in
                MovieDetailView(recordID: route.recordID)
                    .zoomDestination(route.sourceID, in: zoom)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: store.syncError == nil
                              ? "arrow.triangle.2.circlepath"
                              : "exclamationmark.arrow.triangle.2.circlepath")
                            .symbolEffect(.pulse, isActive: store.isSyncing)
                    }
                    .accessibilityLabel("同步设置")
                }
            }
        }
        .tint(Palette.accent)
        .sheet(isPresented: $showSettings) {
            SyncSettingsView()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.autoSyncOnActive() }
        }
    }
}
