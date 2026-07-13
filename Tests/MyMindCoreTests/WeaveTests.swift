import ComposableArchitecture
import Testing

@testable import MyMindCore

/// The weave: choosing cards, the bound the contract puts on how many, and the one write in this
/// client whose result cannot be guessed.
@MainActor
struct WeaveTests {
    private func card(_ id: String) -> Card {
        Card(id: id, kind: .article, title: id)
    }

    private func feed(_ ids: String..., weaving: FeedReducer.Weaving? = nil) -> FeedReducer.State {
        var state = FeedReducer.State(
            cards: IdentifiedArray(uniqueElements: ids.map(card)),
            status: .loaded
        )
        state.weaving = weaving
        return state
    }

    @Test
    func choosingCardsAndLettingThemGo() async {
        let store = TestStore(initialState: feed("a", "b", "c")) { FeedReducer() }

        await store.send(.weaveOpened) { $0.weaving = FeedReducer.Weaving() }
        await store.send(.weaveToggled("a")) { $0.weaving?.chosen = ["a"] }
        await store.send(.weaveToggled("b")) { $0.weaving?.chosen = ["a", "b"] }

        // In the order they were picked — the only order this client has any business claiming.
        #expect(store.state.weaving?.chosen == ["a", "b"])
        #expect(store.state.weaving?.isWeavable == true)

        await store.send(.weaveToggled("a")) { $0.weaving?.chosen = ["b"] }
        #expect(store.state.weaving?.isWeavable == false)

        await store.send(.weaveDismissed) { $0.weaving = nil }
    }

    /// Opening a selection that is already open does not start it over.
    ///
    /// Not a hypothetical: SwiftUI drives a presentation binding by *setting* it, on renders where
    /// nothing has changed — and a re-open that cleared the chosen cards would throw away the user's
    /// picks on the very tap that made the last one.
    @Test
    func reopeningDoesNotThrowAwayWhatWasChosen() async {
        let store = TestStore(initialState: feed("a", "b")) { FeedReducer() }

        await store.send(.weaveOpened) { $0.weaving = FeedReducer.Weaving() }
        await store.send(.weaveToggled("a")) { $0.weaving?.chosen = ["a"] }
        await store.send(.weaveOpened)
    }

    /// The contract's cap, kept by the app rather than discovered from a 422.
    @Test
    func theTwelfthCardIsTheLastOne() async {
        let ids = (0..<14).map { "card\($0)" }
        let store = TestStore(
            initialState: FeedReducer.State(
                cards: IdentifiedArray(uniqueElements: ids.map(card)),
                status: .loaded
            )
        ) { FeedReducer() }

        await store.send(.weaveOpened) { $0.weaving = FeedReducer.Weaving() }

        for id in ids.prefix(12) {
            await store.send(.weaveToggled(id)) { $0.weaving?.chosen.append(id) }
        }
        #expect(store.state.weaving?.isFull == true)

        // The thirteenth is not taken — and nothing else moves either.
        await store.send(.weaveToggled("card12"))
        #expect(store.state.weaving?.chosen.count == 12)

        // But a card already chosen can still be let go at the cap, which is the only way back.
        await store.send(.weaveToggled("card0")) { $0.weaving?.chosen.removeFirst() }
        #expect(store.state.weaving?.isFull == false)
    }

    /// A card the shelf is not holding cannot be woven. The wall the user picks from is the shelf,
    /// and a weave is a sentence about the cards in front of them.
    @Test
    func onlyCardsTheShelfHoldsCanBeChosen() async {
        var state = feed("a")
        state.found = [card("elsewhere")]
        state.weaving = FeedReducer.Weaving()

        let store = TestStore(initialState: state) { FeedReducer() }
        await store.send(.weaveToggled("elsewhere"))
        #expect(store.state.weaving?.chosen.isEmpty == true)
    }

    /// Nothing is sent until it is a weave. The button is disabled on exactly this, so the reducer is
    /// never asked to send a body the server would only bounce — but it refuses anyway, because a
    /// guard that lives only in a view is a guard the next view forgets.
    @Test
    func oneCardIsNotAWeave() async {
        let store = TestStore(initialState: feed("a", "b", weaving: FeedReducer.Weaving(chosen: ["a"]))) {
            FeedReducer()
        }
        await store.send(.weaveSubmitted)
    }

    /// The whole of §7.1's happy path: the cards go, a card comes back, it stands at the head of the
    /// feed, and it *opens* — which is what asks for its neighbours in turn.
    @Test
    func aWeaveMakesACardAndTheCardOpens() async {
        let woven = Card(
            id: "woven",
            kind: .note,
            title: "What these have in common",
            tags: ["woven"],
            sources: ["a", "b"]
        )

        let store = TestStore(initialState: feed("a", "b", weaving: FeedReducer.Weaving(chosen: ["a", "b"]))) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.weave = { ids in
                #expect(ids == ["a", "b"])
                return .card(woven)
            }
            // Opening the woven card asks what it is like. Nothing is asserted about the answer here;
            // that is `SimilarTests`.
            $0.myMindAPI.similar = { _ in [] }
        }

        await store.send(.weaveSubmitted) { $0.weaving?.status = .asking }

        await store.receive(.weaveSettled(.woven(woven))) {
            $0.weaving = nil
            $0.cards.insert(woven, at: 0)
        }
        await store.receive(.examining("woven")) {
            $0.examining = "woven"
            $0.similar = FeedReducer.Similar(of: "woven")
        }
        await store.receive(.neighbours("woven", []))
    }

    /// The 502, which is the scenario the spec names: the backend reached its model and the model did
    /// not answer. There is no fallback behind it on the server — deliberately — and there is none
    /// here. Nothing is invented, nothing is saved, and the cards the user chose are still chosen.
    @Test
    func aSynthesisThatDidNotHappenSaysSoAndKeepsTheCards() async {
        let store = TestStore(initialState: feed("a", "b", weaving: FeedReducer.Weaving(chosen: ["a", "b"]))) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.weave = { _ in .unanswered }
        }

        await store.send(.weaveSubmitted) { $0.weaving?.status = .asking }
        await store.receive(.weaveSettled(.failed(.unanswered))) {
            $0.weaving?.status = .refused(.unanswered)
        }

        // No card was made, and no card was faked.
        #expect(store.state.cards.count == 2)
        #expect(store.state.examining == nil)
        // The retry is one tap, on the very cards they picked.
        #expect(store.state.weaving?.chosen == ["a", "b"])
        #expect(store.state.weaving?.isWeavable == true)
    }

    /// Changing the selection *is* the retry — the complaint about the last attempt goes with the
    /// first card of the next one, rather than hanging over a question the user has already changed.
    @Test
    func choosingAgainClearsTheComplaint() async {
        let store = TestStore(
            initialState: feed(
                "a", "b", "c",
                weaving: FeedReducer.Weaving(chosen: ["a", "b"], status: .refused(.unanswered))
            )
        ) { FeedReducer() }

        await store.send(.weaveToggled("c")) {
            $0.weaving?.chosen = ["a", "b", "c"]
            $0.weaving?.status = .choosing
        }
    }

    /// A weave the user walked away from is a weave nobody is waiting on. The card is still made —
    /// the next load of the feed is where they will meet it — but it does not come back and take over
    /// a screen they have left.
    @Test
    func aWeaveAbandonedDoesNotComeBackToTheScreen() async {
        let woven = Card(id: "woven", kind: .note, sources: ["a", "b"])

        let store = TestStore(initialState: feed("a", "b", weaving: FeedReducer.Weaving(chosen: ["a", "b"]))) {
            FeedReducer()
        }

        await store.send(.weaveDismissed) { $0.weaving = nil }
        await store.send(.weaveSettled(.woven(woven)))

        #expect(store.state.cards.count == 2)
        #expect(store.state.examining == nil)
    }
}
