import ComposableArchitecture
import Foundation

/// The root of the app: it owns exactly one question — *are we signed in?* — and
/// nothing else. Feature reducers (auth, feed, capture, graph) are scoped beneath the
/// session cases as they land.
@Reducer
public struct AppReducer {
    /// `launching` is a real state, not a loading flag: on a cold launch we genuinely
    /// do not know yet whether a token survives, and neither the sign-in screen nor the
    /// feed is the honest thing to show. Modelling it away would mean flashing one of
    /// them for a frame.
    ///
    /// The sign-in form lives *inside* `unauthenticated` because a signed-in app does
    /// not have a half-typed password sitting in memory.
    public enum Session: Equatable, Sendable {
        case launching
        case unauthenticated(AuthReducer.State)
        case authenticated(FeedReducer.State)
    }

    @ObservableState
    public struct State: Equatable {
        public var session: Session

        /// What the app looks like. It lives at the root because the theme outlives every screen
        /// that reads it and because two copies of it would disagree about what colour the app is —
        /// the same reason `MediaMemory` is owned here.
        ///
        /// It sits *outside* `session` deliberately: a theme is the user's, not the session's. Signing
        /// out empties the app of cards; it does not repaint it.
        @Shared(.themeBook) public var themes: ThemeBook

        /// TCA scopes a child through a key path, and a *case* of an enum nested in a
        /// struct is not one. This is that adapter and nothing else — `session` stays
        /// the single source of truth, and there is still no form when signed in.
        var auth: AuthReducer.State? {
            get {
                guard case let .unauthenticated(auth) = session else { return nil }
                return auth
            }
            set {
                guard let newValue, case .unauthenticated = session else { return }
                session = .unauthenticated(newValue)
            }
        }

        /// The same adapter, for the other side of the session. A signed-out app holds no
        /// cards, exactly as a signed-in one holds no half-typed password.
        var feed: FeedReducer.State? {
            get {
                guard case let .authenticated(feed) = session else { return nil }
                return feed
            }
            set {
                guard let newValue, case .authenticated = session else { return }
                session = .authenticated(newValue)
            }
        }

        public init(session: Session = .launching) {
            self.session = session
        }
    }

    public enum Action: Equatable {
        /// The root view appeared.
        case task
        case sessionRestored(hasSession: Bool)
        /// The backend rejected our token; the middleware has already cleared it.
        case sessionExpired
        case signOutTapped
        case auth(AuthReducer.Action)
        case feed(FeedReducer.Action)
    }

    @Dependency(\.myMindAPI) var api

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return .merge(
                    .send(.sessionRestored(hasSession: api.hasSession())),
                    // Lives as long as the app does: a 401 can arrive from any screen,
                    // at any time, and must always land back here.
                    .run { [api] send in
                        for await _ in api.unauthorizedEvents() {
                            await send(.sessionExpired)
                        }
                    }
                )

            case let .sessionRestored(hasSession):
                state.session = hasSession
                    ? .authenticated(FeedReducer.State())
                    : .unauthenticated(AuthReducer.State())
                return .none

            case .sessionExpired:
                // A rejected token means the data on screen is no longer ours to show.
                // Back to sign-in — never a silent retry, never stale cards.
                state.session = .unauthenticated(AuthReducer.State())
                return .none

            case .signOutTapped:
                // The UI obeys immediately — a sign-out the user has to wait for is a
                // sign-out they distrust. If the keychain delete fails, the worst case
                // is a stale token restored on the next cold launch, where the first
                // `/v1` call 401s and clears it: self-healing, via `.sessionExpired`.
                state.session = .unauthenticated(AuthReducer.State())
                return .run { [api] _ in try api.signOut() }

            case .auth(.delegate(.signedIn)):
                state.session = .authenticated(FeedReducer.State())
                return .none

            case .auth, .feed:
                return .none
            }
        }
        .ifLet(\.auth, action: \.auth) {
            AuthReducer()
        }
        .ifLet(\.feed, action: \.feed) {
            FeedReducer()
        }
    }
}
