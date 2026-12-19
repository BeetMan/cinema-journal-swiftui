import SwiftUI
import MovieTrackerCore

@main
struct YingJianApp: App {
    @State private var library = Result { try MovieStore() }

    var body: some Scene {
        WindowGroup {
            switch library {
            case .success(let store):
                ContentView().environment(store)
            case .failure(let error):
                ContentUnavailableView {
                    Label("无法读取观影记录", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    if case SyncError.schemaTooNew = error {
                        Text("存档来自更高版本的影见，请更新应用后再打开。")
                    } else {
                        Text("原存档已保留。请重试，若问题持续，请检查本机存档。")
                    }
                } actions: {
                    Button("重新读取") { library = Result { try MovieStore() } }
                }
            }
        }
    }
}
