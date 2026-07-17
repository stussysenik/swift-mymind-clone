import ComposableArchitecture
import MyMindCore
import SwiftUI

/// The whole app target: one store, one view. Everything else lives in `MyMindCore`,
/// where it builds and tests without a simulator.
@main
struct MyMindApp: App {
    @State private var store = MyMindApp.makeStore()

    #if canImport(MetricKit)
        /// Wired once, for the life of the process: the subscriber registers with `MXMetricManager`
        /// in its initializer, and is held here so the subscription outlives the call. Field
        /// telemetry (§10) — the launch and scroll-hitch numbers the budget is written in.
        private let metrics = MetricSubscriber()
    #endif

    /// The store, and the one thing that has to happen before there is one.
    ///
    /// `AppReducer.State()` reads the persisted themes as it is constructed (`@Shared`), so a
    /// journey that wants to start from a known palette has to be given its chance *here* — a
    /// property initialiser runs before any `init` body, so there is nowhere later to put it.
    private static func makeStore() -> StoreOf<AppReducer> {
        #if DEBUG
            TestSession.resetThemesIfRequested()
        #endif
        return Store(initialState: AppReducer.State()) { AppReducer() }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
                // Under UI tests this mints the session first; otherwise it is a
                // pass-through. See `TestSession`.
                TestSessionGate { AppView(store: store) }
            #else
                AppView(store: store)
            #endif
        }
    }
}
