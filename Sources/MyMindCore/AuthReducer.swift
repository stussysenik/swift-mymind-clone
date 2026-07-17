import ComposableArchitecture
import MyMindAPI

/// Sign-in and sign-up. The whole point of this reducer is that the three ways it can
/// fail are three different things, and it never conflates them: a server that didn't
/// answer is not a wrong password.
@Reducer
public struct AuthReducer {
    public enum Mode: Equatable, Sendable {
        case signIn
        case signUp
    }

    public enum Failure: Equatable, Sendable {
        case invalidCredentials
        case emailTaken
        /// The backend never answered. Retryable, and not the user's fault.
        case unreachable
        case unexpected
    }

    public enum Status: Equatable, Sendable {
        case editing
        case inFlight
        case failed(Failure)
    }

    @ObservableState
    public struct State: Equatable, Sendable {
        public var mode: Mode = .signIn
        public var email = ""
        public var password = ""
        public var status: Status = .editing

        public init(mode: Mode = .signIn, email: String = "", password: String = "") {
            self.mode = mode
            self.email = email
            self.password = password
        }

        public var isInFlight: Bool { status == .inFlight }

        /// The contract asks only for a non-empty password (`minLength: 1`), so this
        /// asks for exactly that. Inventing a stricter client-side rule would be the
        /// client lying about what the backend accepts.
        public var canSubmit: Bool {
            !isInFlight && !email.isEmpty && !password.isEmpty
        }

        public var failure: Failure? {
            guard case let .failed(failure) = status else { return nil }
            return failure
        }
    }

    /// What the network came back with. Not a `Result`: a wrong password is a normal
    /// answer to a well-formed question, not an error.
    public enum Outcome: Equatable, Sendable {
        case signedIn
        case rejected(Failure)
    }

    public enum Action: BindableAction, Equatable {
        case binding(BindingAction<State>)
        case modeToggled
        case submitTapped
        case browseAsGuestTapped
        case authResponse(Outcome)
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case signedIn
            /// The visitor chose to look before they commit. No credentials, no request —
            /// the root swaps to the guest showcase, and this screen (with its half-typed
            /// password) is gone.
            case browseAsGuest
        }
    }

    @Dependency(\.myMindAPI) var api

    public init() {}

    public var body: some ReducerOf<Self> {
        BindingReducer()

        Reduce { state, action in
            switch action {
            case .binding:
                // A failure message describes the attempt that produced it. The moment
                // the user edits the form, it is describing something that no longer
                // exists — so it goes.
                if case .failed = state.status { state.status = .editing }
                return .none

            case .modeToggled:
                state.mode = state.mode == .signIn ? .signUp : .signIn
                state.status = .editing
                return .none

            case .submitTapped:
                guard state.canSubmit else { return .none }
                state.status = .inFlight

                let mode = state.mode
                let email = state.email
                let password = state.password

                return .run { [api] send in
                    await send(.authResponse(await attempt(api, mode, email, password)))
                }

            case .browseAsGuestTapped:
                // A pure hand-off: browsing as a guest asks the backend for nothing here.
                // The guest showcase does its own reading once the root has swapped to it.
                return .send(.delegate(.browseAsGuest))

            case let .authResponse(outcome):
                switch outcome {
                case .signedIn:
                    // The token is already in the keychain; hold no plaintext password
                    // a moment longer than the request needed it.
                    state.password = ""
                    state.status = .editing
                    return .send(.delegate(.signedIn))

                case let .rejected(failure):
                    state.status = .failed(failure)
                    return .none
                }

            case .delegate:
                return .none
            }
        }
    }
}

/// Free function so the effect closure captures nothing but its arguments.
private func attempt(
    _ api: MyMindAPIClient,
    _ mode: AuthReducer.Mode,
    _ email: String,
    _ password: String
) async -> AuthReducer.Outcome {
    do {
        switch mode {
        case .signIn:
            return try await api.signIn(email: email, password: password) == .signedIn
                ? .signedIn : .rejected(.invalidCredentials)
        case .signUp:
            return try await api.signUp(email: email, password: password) == .signedIn
                ? .signedIn : .rejected(.emailTaken)
        }
    } catch {
        return .rejected(MyMindError.isUnreachable(error) ? .unreachable : .unexpected)
    }
}
