import ComposableArchitecture
import Foundation
import MyMindAPI
import Testing

@testable import MyMindCore

@MainActor
@Suite("Auth flow")
struct AuthReducerTests {
    private func filledIn(_ mode: AuthReducer.Mode = .signIn) -> AuthReducer.State {
        AuthReducer.State(mode: mode, email: "a@b.com", password: "hunter2")
    }

    @Test("a correct password signs in and stops holding the plaintext")
    func successfulSignIn() async {
        let store = TestStore(initialState: filledIn()) {
            AuthReducer()
        } withDependencies: {
            $0.myMindAPI.signIn = { _, _ in .signedIn }
        }

        await store.send(.submitTapped) { $0.status = .inFlight }
        await store.receive(.authResponse(.signedIn)) {
            $0.password = ""
            $0.status = .editing
        }
        await store.receive(.delegate(.signedIn))
    }

    @Test("a wrong password is reported as a wrong password")
    func wrongCredentials() async {
        let store = TestStore(initialState: filledIn()) {
            AuthReducer()
        } withDependencies: {
            $0.myMindAPI.signIn = { _, _ in .invalidCredentials }
        }

        await store.send(.submitTapped) { $0.status = .inFlight }
        await store.receive(.authResponse(.rejected(.invalidCredentials))) {
            $0.status = .failed(.invalidCredentials)
        }
    }

    /// The requirement this whole reducer exists to satisfy: a server that never
    /// answered must never be rendered as "wrong password".
    @Test("an unreachable backend is never blamed on the user's password")
    func unreachableBackend() async {
        let store = TestStore(initialState: filledIn()) {
            AuthReducer()
        } withDependencies: {
            $0.myMindAPI.signIn = { _, _ in throw URLError(.cannotConnectToHost) }
        }

        await store.send(.submitTapped) { $0.status = .inFlight }
        await store.receive(.authResponse(.rejected(.unreachable))) {
            $0.status = .failed(.unreachable)
        }
        #expect(store.state.failure == .unreachable)
    }

    @Test("signing up with a taken email says so, rather than failing vaguely")
    func emailAlreadyTaken() async {
        let store = TestStore(initialState: filledIn(.signUp)) {
            AuthReducer()
        } withDependencies: {
            $0.myMindAPI.signUp = { _, _ in .emailTaken }
        }

        await store.send(.submitTapped) { $0.status = .inFlight }
        await store.receive(.authResponse(.rejected(.emailTaken))) {
            $0.status = .failed(.emailTaken)
        }
    }

    @Test("submit is refused while a request is in flight, and on an empty form")
    func submitGuards() async {
        let empty = TestStore(initialState: AuthReducer.State()) { AuthReducer() }
        #expect(!empty.state.canSubmit)
        // No dependency is stubbed: if this fired a request, the test would fail.
        await empty.send(.submitTapped)

        var inFlight = filledIn()
        inFlight.status = .inFlight
        let busy = TestStore(initialState: inFlight) { AuthReducer() }
        #expect(!busy.state.canSubmit)
        await busy.send(.submitTapped)
    }

    @Test("editing the form clears a failure that described the previous attempt")
    func editingClearsStaleFailure() async {
        var failed = filledIn()
        failed.status = .failed(.invalidCredentials)

        let store = TestStore(initialState: failed) { AuthReducer() }

        await store.send(.binding(.set(\.password, "hunter3"))) {
            $0.password = "hunter3"
            $0.status = .editing
        }
    }

    @Test("switching between sign-in and sign-up drops the other mode's failure")
    func togglingModeClearsFailure() async {
        var failed = filledIn()
        failed.status = .failed(.invalidCredentials)

        let store = TestStore(initialState: failed) { AuthReducer() }

        await store.send(.modeToggled) {
            $0.mode = .signUp
            $0.status = .editing
        }
    }
}

@MainActor
@Suite("Auth reaches the root")
struct AuthIntegrationTests {
    @Test("a successful sign-in flips the app to its authenticated state")
    func signInAuthenticatesTheApp() async {
        let store = TestStore(
            initialState: AppReducer.State(
                session: .unauthenticated(
                    AuthReducer.State(email: "a@b.com", password: "hunter2")
                )
            )
        ) {
            AppReducer()
        } withDependencies: {
            $0.myMindAPI.signIn = { _, _ in .signedIn }
        }

        await store.send(.auth(.submitTapped)) {
            $0.session = .unauthenticated(
                AuthReducer.State(mode: .signIn, email: "a@b.com", password: "hunter2")
                    .with { $0.status = .inFlight }
            )
        }
        await store.receive(.auth(.authResponse(.signedIn))) {
            $0.session = .unauthenticated(
                AuthReducer.State(mode: .signIn, email: "a@b.com", password: "")
            )
        }
        await store.receive(.auth(.delegate(.signedIn))) {
            $0.session = .authenticated(FeedReducer.State())
        }
    }
}

extension AuthReducer.State {
    fileprivate func with(_ mutate: (inout Self) -> Void) -> Self {
        var copy = self
        mutate(&copy)
        return copy
    }
}
