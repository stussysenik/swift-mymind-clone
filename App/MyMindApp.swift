import ComposableArchitecture
import MyMindCore
import SwiftUI

/// The whole app target: one store, one view. Everything else lives in `MyMindCore`,
/// where it builds and tests without a simulator.
@main
struct MyMindApp: App {
    @State private var store = Store(initialState: AppReducer.State()) {
        AppReducer()
    }

    var body: some Scene {
        WindowGroup {
            AppView(store: store)
        }
    }
}
