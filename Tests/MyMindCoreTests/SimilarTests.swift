import ComposableArchitecture
import Testing

@testable import MyMindCore

/// The neighbourhood of an open card — and the pen, which is what makes it possible to walk it.
@MainActor
struct SimilarTests {
    private func card(_ id: String, tags: [String] = []) -> Card {
        Card(id: id, kind: .article, title: id, tags: tags)
    }

    private func feed(_ ids: String...) -> FeedReducer.State {
        FeedReducer.State(
            cards: IdentifiedArray(uniqueElements: ids.map { card($0) }),
            status: .loaded
        )
    }

    /// Opening a card asks what it is about; closing it stops asking.
    @Test
    func openingACardAsksWhatItIsAbout() async {
        let neighbour = card("b")

        let store = TestStore(initialState: feed("a", "b")) { FeedReducer() } withDependencies: {
            $0.myMindAPI.similar = { id in
                #expect(id == "a")
                return [neighbour]
            }
        }

        await store.send(.examining("a")) {
            $0.examining = "a"
            $0.similar = FeedReducer.Similar(of: "a")
        }
        await store.receive(.neighbours("a", [neighbour])) {
            $0.similar?.neighbours = ["b"]
        }

        // The shelf already holds `b`. It is not held twice — the neighbourhood only *names* it.
        #expect(store.state.found.isEmpty)
        #expect(store.state.neighbours == [neighbour])

        await store.send(.examining(nil)) {
            $0.examining = nil
            $0.similar = nil
        }
    }

    /// The fact only the live backend could have told us: `GET /v1/cards/:id/similar` answers about
    /// the **whole mind**. Asked for the neighbours of a card on the feed, it hands back an archived
    /// one. So a neighbour has to be somewhere the app can hold it, and it must be openable.
    @Test
    func aNeighbourFromAnotherShelfIsKeptAndCanBeOpened() async {
        let elsewhere = card("archived-one")

        let store = TestStore(initialState: feed("a")) { FeedReducer() } withDependencies: {
            $0.myMindAPI.similar = { $0 == "a" ? [elsewhere] : [] }
        }

        await store.send(.examining("a")) {
            $0.examining = "a"
            $0.similar = FeedReducer.Similar(of: "a")
        }
        await store.receive(.neighbours("a", [elsewhere])) {
            $0.found = [elsewhere]
            $0.similar?.neighbours = ["archived-one"]
        }

        // And it is a card you can open — resolved through the pen, exactly as a shelf card is
        // through the shelf.
        await store.send(.examining("archived-one")) {
            $0.examining = "archived-one"
            $0.similar = FeedReducer.Similar(of: "archived-one")
        }
        #expect(store.state.examined == elsewhere)

        await store.receive(.neighbours("archived-one", []))
    }

    /// The move a card is offered is a fact about **where the card is**, not about which screen you
    /// are on (D21).
    ///
    /// This is the hole the old screen-shaped rule left: a neighbour from the archive, opened from a
    /// card on the feed, is not in a search — so the old rule would have offered it the *feed's*
    /// moves, and archiving an already-archived card is the 404 D18 existed to prevent.
    @Test
    func aCardTheShelfIsNotHoldingIsOfferedNoMoves() async {
        var state = feed("mine")
        state.found = [card("elsewhere")]

        #expect(state.moves(for: "mine") == [.archive, .trash])
        #expect(state.moves(for: "elsewhere").isEmpty)

        // And nothing at all is on offer while cards are being picked to weave: a long press in the
        // middle of choosing is not a move, it is the wrong sentence entirely.
        state.weaving = FeedReducer.Weaving()
        #expect(state.moves(for: "mine").isEmpty)
    }

    /// A neighbourhood that never came back is a section that is not there — not a section that says
    /// "nothing is similar to this", which would be a claim, and a false one. The user did not ask
    /// this question; the app did, on their behalf, and it does not owe them a sentence about it.
    @Test
    func aNeighbourhoodThatFailedSaysNothing() async {
        struct Unreachable: Error {}

        let store = TestStore(initialState: feed("a")) { FeedReducer() } withDependencies: {
            $0.myMindAPI.similar = { _ in throw Unreachable() }
        }

        await store.send(.examining("a")) {
            $0.examining = "a"
            $0.similar = FeedReducer.Similar(of: "a")
        }
        await store.receive(.neighbours("a", []))

        #expect(store.state.neighbours.isEmpty)
    }

    /// News about a card the user has already navigated past. Cancellation is a request to stop, not
    /// a guarantee of silence (D13) — an answer that was already on its way when the next card was
    /// opened still lands, and it is not the answer to what is on screen.
    @Test
    func anAnswerAboutACardTheUserHasWalkedPastIsIgnored() async {
        var state = feed("a", "b")
        state.examining = "b"
        state.similar = FeedReducer.Similar(of: "b")

        let store = TestStore(initialState: state) { FeedReducer() }
        await store.send(.neighbours("a", [card("stale")]))

        #expect(store.state.similar?.neighbours.isEmpty == true)
        #expect(store.state.found.isEmpty)
    }

    /// The pen takes a card once and never overwrites it.
    ///
    /// A fresher copy of a card the app is already holding, arriving as the answer to some *other*
    /// question, is not news worth taking: it would silently roll back a tag the user typed a moment
    /// ago that the server has not confirmed yet (D13). What keeps a card current is the enrichment
    /// poll and the user's own writes — both of which know that.
    @Test
    func aFreshCopyDoesNotClobberAnUnconfirmedEdit() async {
        // The server's copy: the card as it was before the user typed on it.
        let stale = card("found")

        var state = feed()
        state.found = [card("found", tags: ["typed-just-now"])]

        // The pen takes it once. A second offer of the same card changes nothing.
        state.keep([stale])
        #expect(state.found[id: "found"]?.tags == ["typed-just-now"])

        let store = TestStore(initialState: state) { FeedReducer() } withDependencies: {
            $0.myMindAPI.similar = { _ in [stale] }
        }

        // And it still changes nothing when it arrives as a neighbour of the card itself.
        await store.send(.examining("found")) {
            $0.examining = "found"
            $0.similar = FeedReducer.Similar(of: "found")
        }
        await store.receive(.neighbours("found", [stale])) {
            $0.similar?.neighbours = ["found"]
        }
        #expect(store.state.found[id: "found"]?.tags == ["typed-just-now"])
    }

    /// Stepping onto another shelf ends every question and empties the pen. The cards in it were the
    /// cards *this* shelf did not hold, and there is no longer a this shelf.
    @Test
    func steppingOntoAnotherShelfEmptiesThePen() async {
        var state = feed("a")
        state.found = [card("elsewhere")]
        state.examining = "a"
        state.similar = FeedReducer.Similar(of: "a", neighbours: ["elsewhere"])
        state.weaving = FeedReducer.Weaving(chosen: ["a"])

        let store = TestStore(initialState: state) { FeedReducer() } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in [] }
        }

        await store.send(.lifecycleSelected(.archived)) {
            $0.lifecycle = .archived
            $0.cards = []
            $0.status = .loading
            $0.examining = nil
            $0.similar = nil
            $0.found = []
            $0.weaving = nil
        }
        await store.receive(.pageLoaded(.page([]))) { $0.status = .loaded }
    }
}
