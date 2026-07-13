import ComposableArchitecture
import SwiftUI

/// `UI = f(state)`: the root renders one of three things and decides nothing.
public struct AppView: View {
    @Bindable var store: StoreOf<AppReducer>

    /// What the app has learned about the media it has already seen — the shape of it, and what
    /// it looked like. Owned at the root because it outlives every screen that reads it, and
    /// because two copies of it would disagree about the same photograph.
    @State private var media = MediaMemory()

    public init(store: StoreOf<AppReducer>) {
        self.store = store
    }

    public var body: some View {
        Group {
            switch store.session {
            case .launching:
                ProgressView()

            case .unauthenticated:
                if let auth = store.scope(state: \.auth, action: \.auth) {
                    // `.contain` makes the screen itself an element a journey can find,
                    // while its fields stay individually addressable.
                    AuthView(store: auth)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(AccessibilityID.signInForm)
                }

            case .authenticated:
                if let feed = store.scope(state: \.feed, action: \.feed) {
                    FeedView(store: feed)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(AccessibilityID.storefront)
                }
            }
        }
        .environment(media)
        .task { await store.send(.task).finish() }
    }
}
