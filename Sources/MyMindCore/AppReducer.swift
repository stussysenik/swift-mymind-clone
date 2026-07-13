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
    public enum Session: Equatable {
        case launching
        case unauthenticated
        case authenticated
    }

    @ObservableState
    public struct State: Equatable {
        public var session: Session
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
                state.session = hasSession ? .authenticated : .unauthenticated
                return .none

            case .sessionExpired:
                state.session = .unauthenticated
                return .none

            case .signOutTapped:
                // The UI obeys immediately — a sign-out the user has to wait for is a
                // sign-out they distrust. If the keychain delete fails, the worst case
                // is a stale token restored on the next cold launch, where the first
                // `/v1` call 401s and clears it: self-healing, via `.sessionExpired`.
                state.session = .unauthenticated
                return .run { [api] _ in try api.signOut() }
            }
        }
    }
}
