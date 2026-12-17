import SwiftUI

@main
struct YingJianApp: App {
    @State private var store = MovieStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
    }
}
