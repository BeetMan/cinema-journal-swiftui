import SwiftUI

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            MovieListView()
                .navigationTitle("影见")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showSettings = true } label: {
                            Image(systemName: store.syncError == nil
                                  ? "arrow.triangle.2.circlepath"
                                  : "exclamationmark.arrow.triangle.2.circlepath")
                                .symbolEffect(.pulse, isActive: store.isSyncing)
                        }
                    }
                }
        }
        .sheet(isPresented: $showSettings) {
            SyncSettingsView()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.autoSyncOnActive() }
        }
    }
}
