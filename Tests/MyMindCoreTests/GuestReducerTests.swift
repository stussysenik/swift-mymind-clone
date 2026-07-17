import ComposableArchitecture
import Testing

@testable import MyMindCore

/// The guest showcase. The load-bearing test here is `noWriteSurface`: it proves the one
/// property the whole guest design exists for — a guest can perform no write — not by
/// asserting a flag, but by driving the entire browse with every write dependency left
/// unimplemented, so the reducer reaching for one would fail the test.
@MainActor
@Suite("Guest showcase")
struct GuestReducerTests {
    private func card(_ id: String) -> Card { Card(id: id, kind: .note, title: "title-\(id)") }

    @Test("loads the public showcase on appear")
    func loadsShowcase() async {
        let cards = [card("a"), card("b")]
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            $0.myMindAPI.publicFeed = { _, _ in cards }
        }

        await store.send(.task) // already `.loading`; no diff
        await store.receive(.feedLoaded(cards)) {
            $0.cards = IdentifiedArray(uniqueElements: cards)
            $0.status = .loaded
        }
    }

    @Test("a showcase that will not load says so, rather than hanging on the spinner")
    func loadFailure() async {
        struct Boom: Error {}
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            $0.myMindAPI.publicFeed = { _, _ in throw Boom() }
        }

        await store.send(.task)
        await store.receive(.feedFailed) { $0.status = .failed }
    }

    @Test("a guest can emit no write: the full browse touches only the public read")
    func noWriteSurface() async {
        let cards = [card("a")]
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            // ONLY the public read is stubbed. `create`, `move`, `updateTags`, `weave`
            // are left unimplemented on `testValue`, so the reducer reaching for any of
            // them fails this test. It completing green is the proof it cannot.
            $0.myMindAPI.publicFeed = { _, _ in cards }
        }

        await store.send(.task)
        await store.receive(.feedLoaded(cards)) {
            $0.cards = IdentifiedArray(uniqueElements: cards)
            $0.status = .loaded
        }

        // Open a card to read it, close it — a guest's whole interaction vocabulary.
        await store.send(.cardTapped("a")) { $0.examining = "a" }
        await store.send(.detailDismissed) { $0.examining = nil }

        // The one thing a guest can ask for.
        await store.send(.signUpTapped)
        await store.receive(.delegate(.signUpRequested))

        await store.finish()
    }

    @Test("opening a card the showcase never handed us is a no-op")
    func opensOnlyKnownCards() async {
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        }
        // No cards loaded — a fabricated id changes nothing.
        await store.send(.cardTapped("ghost"))
    }
}
