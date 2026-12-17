import SwiftUI

struct ContentView: View {
    @Environment(MovieStore.self) private var store
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            MovieListView()
                .navigationTitle("影见")
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showSettings = true } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .symbolEffect(.pulse, isActive: store.isSyncing)
                        }
                    }
                }
        }
        .sheet(isPresented: $showSettings) {
            SyncSettingsView()
        }
    }
}
