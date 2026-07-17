import ComposableArchitecture
import SwiftUI

/// `UI = f(state)`: the root renders one of three things and decides nothing.
public struct AppView: View {
    @Bindable var store: StoreOf<AppReducer>

    /// What the app has learned about the media it has already seen — the shape of it, and what
    /// it looked like. Owned at the root because it outlives every screen that reads it, and
    /// because two copies of it would disagree about the same photograph.
    @State private var media = MediaMemory()

    /// The appearance the *system* asked for. The theme does not get a vote on this: a user who has
    /// put their phone in dark mode has already answered the question, and an app that overrode them
    /// because its palette prefers white would be the app deciding it knows better.
    @Environment(\.colorScheme) private var scheme

    public init(store: StoreOf<AppReducer>) {
        self.store = store
    }

    /// Resolved once, here, and read everywhere through the environment. This line is the whole of
    /// "no view owns a colour": there is exactly one place in the app that turns a stored theme into
    /// colours, and every view downstream of it can only *ask*.
    private var theme: ResolvedTheme {
        store.themes.active.resolved(for: Appearance(scheme))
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

            case .guest:
                if let guest = store.scope(state: \.guest, action: \.guest) {
                    GuestView(store: guest)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(AccessibilityID.guestShowcase)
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
        .environment(\.theme, theme)
        // The system's own controls — a `ColorPicker`'s ring, a `Button`'s label, the search field's
        // cursor — take their colour from the tint, and they are not ours to restyle one by one. One
        // line here is what makes the accent reach the parts of the app SwiftUI draws.
        .tint(theme.accent)
        .background(theme.background)
        .task { await store.send(.task).finish() }
    }
}
