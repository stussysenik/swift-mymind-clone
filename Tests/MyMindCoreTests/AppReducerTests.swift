import ComposableArchitecture
import Testing

@testable import MyMindCore

/// Exhaustive by default: every state mutation and every effect is asserted, and no
/// test touches the network, the keychain or a clock.
@MainActor
@Suite("App session state machine")
struct AppReducerTests {
    @Test("a cold launch with no stored token lands on sign-in")
    func coldLaunchSignedOut() async {
        let store = TestStore(initialState: AppReducer.State()) {
            AppReducer()
        } withDependencies: {
            $0.myMindAPI.hasSession = { false }
            $0.myMindAPI.unauthorizedEvents = { .finished }
        }

        await store.send(.task)
        await store.receive(.sessionRestored(hasSession: false)) {
            $0.session = .unauthenticated(AuthReducer.State())
        }
    }

    @Test("a cold launch with a stored token restores the session without a round trip")
    func coldLaunchRestoresSession() async {
        let store = TestStore(initialState: AppReducer.State()) {
            AppReducer()
        } withDependencies: {
            $0.myMindAPI.hasSession = { true }
            $0.myMindAPI.unauthorizedEvents = { .finished }
        }

        await store.send(.task)
        await store.receive(.sessionRestored(hasSession: true)) {
            $0.session = .authenticated(FeedReducer.State())
        }
    }

    @Test("a 401 from any screen drops the session back to sign-in")
    func unauthorizedEndsSession() async {
        let (events, continuation) = AsyncStream.makeStream(of: Void.self)

        let store = TestStore(initialState: AppReducer.State()) {
            AppReducer()
        } withDependencies: {
            $0.myMindAPI.hasSession = { true }
            $0.myMindAPI.unauthorizedEvents = { events }
        }

        await store.send(.task)
        await store.receive(.sessionRestored(hasSession: true)) {
            $0.session = .authenticated(FeedReducer.State())
        }

        // The backend rejects a stale token mid-session.
        continuation.yield(())
        await store.receive(.sessionExpired) {
            $0.session = .unauthenticated(AuthReducer.State())
        }

        continuation.finish()
        await store.finish()
    }

    @Test("browsing as a guest enters the read-only showcase and mints no token")
    func browseAsGuest() async {
        let store = TestStore(initialState: AppReducer.State(session: .unauthenticated(AuthReducer.State()))) {
            AppReducer()
        }

        // No credentials, no request, no keychain write — a pure hand-off to the showcase.
        await store.send(.auth(.browseAsGuestTapped))
        await store.receive(.auth(.delegate(.browseAsGuest))) {
            $0.session = .guest(GuestReducer.State())
        }
    }

    @Test("a guest asking to sign up lands on the sign-up form")
    func guestSignsUp() async {
        let store = TestStore(initialState: AppReducer.State(session: .guest(GuestReducer.State()))) {
            AppReducer()
        }

        await store.send(.guest(.signUpTapped))
        await store.receive(.guest(.delegate(.signUpRequested))) {
            $0.session = .unauthenticated(AuthReducer.State(mode: .signUp))
        }
    }

    @Test("signing out clears the token and does not wait for the keychain to say so")
    func signOutClearsToken() async {
        let cleared = LockIsolated(false)

        let store = TestStore(initialState: AppReducer.State(session: .authenticated(FeedReducer.State()))) {
            AppReducer()
        } withDependencies: {
            $0.myMindAPI.signOut = { cleared.setValue(true) }
        }

        await store.send(.signOutTapped) {
            $0.session = .unauthenticated(AuthReducer.State())
        }
        await store.finish()

        #expect(cleared.value)
    }
}
