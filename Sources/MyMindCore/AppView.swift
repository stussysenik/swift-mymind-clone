import ComposableArchitecture
import SwiftUI

/// `UI = f(state)`: the root renders one of three things and decides nothing.
/// The sign-in and feed screens replace these placeholders in tasks §2 and §3.
public struct AppView: View {
    @Bindable var store: StoreOf<AppReducer>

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
                    AuthView(store: auth)
                }

            case .authenticated:
                Placeholder(title: "Your mind", detail: "Card feed — tasks §3")
            }
        }
        .task { await store.send(.task).finish() }
    }
}

private struct Placeholder: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.largeTitle.weight(.semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }
}
