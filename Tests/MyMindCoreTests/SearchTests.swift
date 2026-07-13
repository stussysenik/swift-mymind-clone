import ComposableArchitecture
import Foundation
import MyMindAPI
import Testing

@testable import MyMindCore

/// Free, so the `@Sendable` API stubs below can build cards without hopping actors.
private func card(_ id: String, tags: [String] = []) -> Card {
    Card(id: id, kind: .note, title: "Card \(id)", tags: tags)
}

/// A search already up, holding a question.
private func searching(_ query: String, shelf: IdentifiedArrayOf<Card> = []) -> FeedReducer.State {
    var state = FeedReducer.State(cards: shelf, status: .loaded)
    var search = FeedReducer.Search()
    search.query = query
    state.search = search
    return state
}

@MainActor
@Suite("Search")
struct SearchTests {
    /// The whole of §5.1 in one claim: a typed word is **one** question, and it is the last one.
    ///
    /// The pause and the request live in the same effect under the same cancellation id, so a
    /// keystroke arriving mid-flight kills both. Four keystrokes, one round trip.
    @Test("a word typed is one question asked, not one per letter")
    func debouncesToTheLastKeystroke() async {
        let asked = LockIsolated([String]())
        let clock = TestClock()

        let store = TestStore(initialState: FeedReducer.State(status: .loaded)) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.search = { query in
                asked.withValue { $0.append(query) }
                return Found(matches: [card("a")], related: [])
            }
        }

        await store.send(.searchOpened) { $0.search = FeedReducer.Search() }

        for (typed, pause) in [("s", 100), ("sw", 100), ("swi", 100), ("swift", 0)] {
            await store.send(.searchEdited(typed)) { $0.search?.query = typed }
            await clock.advance(by: .milliseconds(pause))
        }

        // Nothing has gone out yet: the hand has not stopped.
        #expect(asked.value.isEmpty, "A request went out while the user was still typing.")

        await clock.advance(by: FeedReducer.searchDebounce)
        await store.receive(.searched("swift", .found(Found(matches: [card("a")], related: [])))) {
            $0.search?.asked = "swift"
            $0.search?.matches = ["a"]
            $0.search?.found = [card("a")]
        }

        #expect(
            asked.value == ["swift"],
            "The mind was asked \(asked.value.count) questions for one word."
        )
    }

    /// The other half, and the one a debounce alone does not buy: a question that has *already gone
    /// out* is called back when the user types past it.
    ///
    /// Proven by the request itself noticing it was cancelled, rather than by the absence of an
    /// action — an answer that is merely ignored is a round trip the user still paid for.
    @Test("a question already in flight is called back when the user types past it")
    func cancelsTheRequestInFlight() async {
        let (cancellations, cancelled) = AsyncStream<String>.makeStream()
        let unanswerable = AsyncStream<Void>.makeStream()
        let clock = TestClock()

        let store = TestStore(initialState: FeedReducer.State(status: .loaded)) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.search = { query in
                guard query == "swift" else {
                    // The question that never gets an answer. What is being tested is what becomes of
                    // it — so it hangs until it is cancelled, and says so when it is.
                    await withTaskCancellationHandler {
                        for await _ in unanswerable.stream {}
                    } onCancel: {
                        cancelled.yield(query)
                    }
                    throw CancellationError()
                }
                return Found(matches: [card("a")], related: [])
            }
        }

        await store.send(.searchOpened) { $0.search = FeedReducer.Search() }
        await store.send(.searchEdited("swif")) { $0.search?.query = "swif" }

        // Past the debounce: this one is really out on the wire.
        await clock.advance(by: FeedReducer.searchDebounce)

        await store.send(.searchEdited("swift")) { $0.search?.query = "swift" }

        // Awaited, not polled: the test finishes exactly when the cancellation lands, and hangs if it
        // never does. There is no timing here to get lucky with.
        var landed = cancellations.makeAsyncIterator()
        #expect(await landed.next() == "swif", "The superseded request was left running.")

        await clock.advance(by: FeedReducer.searchDebounce)
        await store.receive(.searched("swift", .found(Found(matches: [card("a")], related: [])))) {
            $0.search?.asked = "swift"
            $0.search?.matches = ["a"]
            $0.search?.found = [card("a")]
        }
    }

    /// Cancellation is a request to stop, not a guarantee of silence (D13). An answer that was already
    /// on its way home when the keystroke that superseded it cancelled it still lands — and it is not
    /// the answer to what is on the screen.
    ///
    /// This is why the answer carries the question it is about, and why the results can never arrive
    /// out of order: not because they are sorted back into order, but because an answer to anything
    /// other than the question being asked is not an answer at all.
    @Test("an answer to a question the user has already typed past changes nothing")
    func discardsTheAnswerToASupersededQuestion() async {
        let store = TestStore(initialState: searching("swift")) {
            FeedReducer()
        }

        await store.send(.searched("swif", .found(Found(matches: [card("stale")], related: []))))
    }

    /// SwiftUI drives a presentation binding by *setting* it, and it sets it again on renders where
    /// nothing has changed. So raising a field that is already up has to be nothing at all — an open
    /// that started a fresh search would throw away the words the user was in the middle of typing, on
    /// the very keystroke they typed them, and the field would sit there stuck on its placeholder.
    @Test("raising a field that is already up does not wipe the question being typed into it")
    func raisingAnOpenFieldKeepsTheQuestion() async {
        let store = TestStore(initialState: searching("swift")) {
            FeedReducer()
        }

        await store.send(.searchOpened)
    }

    /// The backend hands back one list and the ids of the cards the words are actually *in*. Which of
    /// them is which is the difference between a search that looks clever and one that looks broken,
    /// so the partition happens once, at the seam, and each group keeps the order the backend ranked
    /// it in.
    @Test("the cards your words are in come first, each group in the order the backend ranked it")
    func pinsExactMatchesAboveNeighbours() {
        let found = Found(
            cards: [card("a"), card("b"), card("c"), card("d")],
            exact: ["c", "a"]
        )

        #expect(found.matches.map(\.id) == ["a", "c"])
        #expect(found.related.map(\.id) == ["b", "d"])
        #expect(found.cards.map(\.id) == ["a", "c", "b", "d"])
    }

    /// D18. A search reaches the whole mind, so its answer can carry a card the shelf already holds
    /// *and* a card it never will — an archived one. The shelf's card stays the shelf's; the search
    /// keeps only what the shelf has not got.
    ///
    /// The tag is the proof. Typed on a card found by the search, it lands on the card the *feed* is
    /// holding — because there is only one of it. Two copies would be two cards, and the user would
    /// find the tag missing the moment they closed the search.
    @Test("a card the shelf already holds is the shelf's card, and a tag typed on it is one tag")
    func holdsEachFoundCardExactlyOnce() async {
        let store = TestStore(initialState: searching("swift", shelf: [card("shelved")])) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.updateTags = { _, _ in }
        }

        let found = Found(matches: [card("shelved"), card("archived")], related: [])
        await store.send(.searched("swift", .found(found))) {
            $0.search?.asked = "swift"
            $0.search?.matches = ["shelved", "archived"]
            // Only the one the shelf has not got.
            $0.search?.found = [card("archived")]
        }

        #expect(store.state.matches.map(\.id) == ["shelved", "archived"])

        // A tag typed on the card the search found, landing on the card the shelf holds.
        await store.send(.tagsEdited("shelved", ["ios"])) {
            $0.agreed["shelved"] = []
            $0.cards[id: "shelved"]?.tags = ["ios"]
        }
        await store.receive(.tagsSettled("shelved", ["ios"], .saved)) {
            $0.agreed["shelved"] = ["ios"]
        }

        // And one typed on a card only the search is holding lands there, since nothing else has it.
        await store.send(.tagsEdited("archived", ["old"])) {
            $0.agreed["archived"] = []
            $0.search?.found[id: "archived"]?.tags = ["old"]
        }
        await store.receive(.tagsSettled("archived", ["old"], .saved)) {
            $0.agreed["archived"] = ["old"]
        }
    }

    /// §5.2. Nothing found is a fact about the corpus; nothing *asked* is a fact about the field.
    /// They are different screens, and the state says which is which — `asked` is what the app has
    /// actually put to the backend, so it can never claim "nothing matches" about words it has not
    /// sent.
    @Test("a question answered with nothing is not the same as a question never asked")
    func nothingFoundIsNotNothingAsked() async {
        let store = TestStore(initialState: FeedReducer.State(status: .loaded)) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.search = { _ in Found() }
        }

        await store.send(.searchOpened) { $0.search = FeedReducer.Search() }
        #expect(store.state.search?.asked == nil, "The app has a question it was never given.")

        await store.send(.searchEdited("qqq")) { $0.search?.query = "qqq" }
        await store.receive(.searched("qqq", .found(Found()))) { $0.search?.asked = "qqq" }

        #expect(store.state.search?.isEmpty == true)
        #expect(store.state.search?.asked == "qqq", "The empty state cannot name the words that found nothing.")
    }

    /// An empty field is not a question. Nothing goes out, and the last answer goes with the words it
    /// belonged to — results left standing under an empty field would be the app answering a question
    /// that is no longer on the screen.
    @Test("an empty field asks nothing, and keeps nothing")
    func anEmptyFieldIsNotAQuestion() async {
        let asked = LockIsolated([String]())

        let store = TestStore(initialState: FeedReducer.State(status: .loaded)) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.search = { query in
                asked.withValue { $0.append(query) }
                return Found(matches: [card("a")], related: [])
            }
        }

        await store.send(.searchOpened) { $0.search = FeedReducer.Search() }
        await store.send(.searchEdited("swift")) { $0.search?.query = "swift" }
        await store.receive(.searched("swift", .found(Found(matches: [card("a")], related: [])))) {
            $0.search?.asked = "swift"
            $0.search?.matches = ["a"]
            $0.search?.found = [card("a")]
        }

        await store.send(.searchEdited("")) { $0.search = FeedReducer.Search() }

        #expect(asked.value == ["swift"], "An empty field was put to the backend as a question.")
    }

    /// A search that could not be asked has not answered "nothing" — it has not answered. So the wall
    /// keeps the last answer it was given (it was true when it arrived), `asked` does not move to a
    /// question that was never put, and the app says out loud which of the two it is.
    @Test("a search that failed keeps the last answer, and does not pretend it found none")
    func aFailedSearchKeepsWhatItHad() async {
        let store = TestStore(initialState: FeedReducer.State(status: .loaded)) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = ImmediateClock()
            $0.myMindAPI.search = { query in
                guard query == "swift" else { throw URLError(.cannotConnectToHost) }
                return Found(matches: [card("a")], related: [])
            }
        }

        await store.send(.searchOpened) { $0.search = FeedReducer.Search() }
        await store.send(.searchEdited("swift")) { $0.search?.query = "swift" }
        await store.receive(.searched("swift", .found(Found(matches: [card("a")], related: [])))) {
            $0.search?.asked = "swift"
            $0.search?.matches = ["a"]
            $0.search?.found = [card("a")]
        }

        await store.send(.searchEdited("swifty")) { $0.search?.query = "swifty" }
        await store.receive(.searched("swifty", .failed)) { $0.search?.failed = true }

        #expect(
            store.state.search?.asked == "swift",
            "The wall claims to be answering a question that never reached the backend."
        )
        #expect(store.state.matches.map(\.id) == ["a"], "A failed search took away the answer to the one before it.")
    }

    /// A search is a question about the whole mind; a shelf is a place you have gone to look. Going
    /// there ends the question — and it has to: the answer was resolved against a shelf that is now
    /// being torn down, so half of it would quietly stop resolving and vanish off the wall.
    @Test("stepping onto a shelf ends the question")
    func aShelfEndsTheSearch() async {
        var state = searching("swift", shelf: [card("a")])
        state.search?.asked = "swift"
        state.search?.matches = ["a"]

        let store = TestStore(initialState: state) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in [] }
        }

        await store.send(.lifecycleSelected(.archived)) {
            $0.lifecycle = .archived
            $0.cards = []
            $0.status = .loading
            $0.search = nil
        }
        await store.receive(.pageLoaded(.page([]))) { $0.status = .loaded }
    }

    /// A card the backend is still reading is a card we are still waiting on — and where we happened
    /// to *find* it is not a fact about the card (§4.2). An archived card that only a search has ever
    /// put on screen fills itself in exactly like one that came off the shelf.
    @Test("a pending card a search found is waited on like any other")
    func waitsOnAPendingCardItFound() async {
        let pending = Card(id: "p", kind: .note, title: nil, url: URL(string: "https://example.com"), enrichment: .pending)
        let read = Card(id: "p", kind: .article, title: "Example Domain", url: pending.url, enrichment: .done)
        let clock = TestClock()

        let store = TestStore(initialState: searching("example")) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.card = { _ in read }
        }

        await store.send(.searched("example", .found(Found(matches: [pending], related: [])))) {
            $0.search?.asked = "example"
            $0.search?.matches = ["p"]
            $0.search?.found = [pending]
        }

        await clock.advance(by: FeedReducer.enrichmentInterval)
        await store.receive(.enriched(read)) {
            $0.search?.found[id: "p"] = read
        }

        #expect(store.state.matches.first?.title == "Example Domain")
    }
}
