import ComposableArchitecture
import Testing

@testable import MyMindCore

/// Free, so the `@Sendable` API stubs below can build cards without hopping actors.
private func card(_ id: String) -> Card { Card(id: id, kind: .note, title: "title-\(id)") }

/// The guest showcase. The load-bearing test here is `noWriteSurface`: it proves the one
/// property the whole guest design exists for — a guest can perform no write — not by
/// asserting a flag, but by driving the entire browse with every write dependency left
/// unimplemented, so the reducer reaching for one would fail the test.
@MainActor
@Suite("Guest showcase")
struct GuestReducerTests {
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

    @Test("a typed question fetches the showcase's matches")
    func searchFetchesMatches() async {
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.publicSearch = { _ in [card("a"), card("b")] }
        }

        await store.send(.searchOpened) { $0.search = GuestReducer.Search() }
        await store.send(.searchEdited("swift")) { $0.search?.query = "swift" }
        await store.receive(.searched("swift", .results([card("a"), card("b")]))) {
            $0.search?.asked = "swift"
            $0.search?.results = [card("a"), card("b")]
        }
    }

    @Test("an empty field asks nothing, and puts the showcase back")
    func emptyFieldClearsTheSearch() async {
        let asked = LockIsolated([String]())

        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.publicSearch = { query in
                asked.withValue { $0.append(query) }
                return [card("a")]
            }
        }

        await store.send(.searchOpened) { $0.search = GuestReducer.Search() }
        await store.send(.searchEdited("swift")) { $0.search?.query = "swift" }
        await store.receive(.searched("swift", .results([card("a")]))) {
            $0.search?.asked = "swift"
            $0.search?.results = [card("a")]
        }

        await store.send(.searchEdited("")) { $0.search = GuestReducer.Search() }

        #expect(asked.value == ["swift"], "An empty field was put to the backend as a question.")
    }

    /// D13, on the guest's side: cancellation is a request to stop, not a guarantee of silence. A
    /// late answer to a question the field has already moved past is not the answer on screen.
    @Test("an answer to a question the guest has already typed past changes nothing")
    func discardsAStaleAnswer() async {
        var state = GuestReducer.State()
        state.search = GuestReducer.Search()
        state.search?.query = "swift"

        let store = TestStore(initialState: state) { GuestReducer() }

        await store.send(.searched("swif", .results([card("stale")])))
    }

    /// The guarantee `noWriteSurface` proves, extended over the search that WS2 deferred: a question
    /// is another read (`publicSearch`), so the whole browse — feed, question, and opening a card the
    /// question alone found — still emits no write. Every write dependency is left unimplemented; the
    /// reducer reaching for one fails the test.
    @Test("a search is only a read: the browse plus a question still emits no write")
    func searchAddsNoWrite() async {
        let store = TestStore(initialState: GuestReducer.State()) {
            GuestReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.publicFeed = { _, _ in [card("a")] }
            $0.myMindAPI.publicSearch = { _ in [card("b")] }
        }

        await store.send(.task)
        await store.receive(.feedLoaded([card("a")])) {
            $0.cards = [card("a")]
            $0.status = .loaded
        }

        await store.send(.searchOpened) { $0.search = GuestReducer.Search() }
        await store.send(.searchEdited("q")) { $0.search?.query = "q" }
        await store.receive(.searched("q", .results([card("b")]))) {
            $0.search?.asked = "q"
            $0.search?.results = [card("b")]
        }

        // A card only the search found opens exactly like one the showcase handed over — proof the
        // tap resolves across both sources, and still with nothing to write.
        await store.send(.cardTapped("b")) { $0.examining = "b" }
        await store.send(.detailDismissed) { $0.examining = nil }

        await store.finish()
    }
}
