import ComposableArchitecture
import Foundation
import MyMindAPI
import Testing

@testable import MyMindCore

/// Free, so the `@Sendable` API stubs below can build cards without hopping actors.
private func card(_ id: String) -> Card {
    Card(id: id, kind: .note, title: "Card \(id)")
}

@MainActor
@Suite("Card feed")
struct FeedReducerTests {
    @Test("the feed loads the active shelf and paints it")
    func loadsActiveShelf() async {
        let store = TestStore(initialState: FeedReducer.State()) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { lifecycle, _, _ in
                #expect(lifecycle == .active)
                return [card("a"), card("b")]
            }
        }

        await store.send(.task)
        await store.receive(.pageLoaded(.page([card("a"), card("b")]))) {
            $0.cards = [card("a"), card("b")]
            $0.status = .loaded
        }
    }

    @Test("a full page is not assumed to be the last one")
    func walksEveryPage() async {
        // Exactly a page: the only honest reading is "there may be more", so it asks again.
        let full = (0..<FeedReducer.pageSize).map { card("p\($0)") }
        let tail = [card("tail")]

        let store = TestStore(initialState: FeedReducer.State()) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, limit, offset in
                #expect(limit == FeedReducer.pageSize)
                return offset == 0 ? full : tail
            }
        }

        await store.send(.task)
        // The first page paints before the second is even asked for — the point of
        // streaming pages rather than awaiting the corpus.
        await store.receive(.pageLoaded(.page(full))) {
            $0.cards = IdentifiedArray(uniqueElements: full)
            $0.status = .loaded
        }
        await store.receive(.pageLoaded(.page(tail))) {
            $0.cards.append(contentsOf: tail)
        }
    }

    @Test("a server that never answered is not blamed on the user")
    func unreachableBackend() async {
        let store = TestStore(initialState: FeedReducer.State()) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in throw URLError(.cannotConnectToHost) }
        }

        await store.send(.task)
        await store.receive(.pageLoaded(.failed(.unreachable))) {
            $0.status = .failed(.unreachable)
        }
    }

    @Test("pages that already landed survive a page that fails")
    func partialCorpusSurvivesFailure() async {
        let full = (0..<FeedReducer.pageSize).map { card("p\($0)") }

        let store = TestStore(initialState: FeedReducer.State()) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, offset in
                guard offset == 0 else { throw URLError(.timedOut) }
                return full
            }
        }

        await store.send(.task)
        await store.receive(.pageLoaded(.page(full))) {
            $0.cards = IdentifiedArray(uniqueElements: full)
            $0.status = .loaded
        }
        await store.receive(.pageLoaded(.failed(.unreachable))) {
            // The cards stay. Half a corpus is still the user's corpus.
            $0.status = .failed(.unreachable)
        }
        #expect(store.state.cards.count == FeedReducer.pageSize)
    }

    @Test("a 401 is the root's to handle, so the feed says nothing")
    func unauthorizedIsSilentHere() async {
        let store = TestStore(initialState: FeedReducer.State()) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in throw MyMindError.unauthorized }
        }

        // No `receive`: an error banner on a screen the root is already replacing with
        // sign-in would tell the user nothing true. Exhaustive TestStore proves the silence.
        await store.send(.task)
        await store.finish()
    }

    @Test("switching shelves drops the old shelf's cards before the new ones arrive")
    func switchingShelvesClearsTheGrid() async {
        let store = TestStore(
            initialState: FeedReducer.State(
                cards: [card("a")],
                status: .loaded
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { lifecycle, _, _ in
                #expect(lifecycle == .archived)
                return [card("archived")]
            }
        }

        await store.send(.lifecycleSelected(.archived)) {
            $0.lifecycle = .archived
            // Showing the feed's cards under the Archived title would be a lie, however brief.
            $0.cards = []
            $0.status = .loading
        }
        await store.receive(.pageLoaded(.page([card("archived")]))) {
            $0.cards = [card("archived")]
            $0.status = .loaded
        }
    }

    @Test("selecting the shelf already on screen does not reload it")
    func reselectingTheSameShelfIsInert() async {
        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        }
        // `cards` is unimplemented: if this reloaded, the test would fail on the call.
        await store.send(.lifecycleSelected(.active))
    }

    @Test("a tag is on the card the instant it is typed, and the server is told afterwards")
    func tagAppearsBeforeTheServerAgrees() async {
        let told = LockIsolated<[String]?>(nil)

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.updateTags = { id, tags in
                #expect(id == "a")
                told.setValue(tags)
            }
        }

        await store.send(.tagsEdited("a", ["swift"])) {
            // On the card now — not once a round trip agrees it may be.
            $0.cards[id: "a"]?.tags = ["swift"]
            // And the tagless card it was is kept, because that is what a failure goes back to.
            $0.agreed = ["a": []]
        }
        await store.receive(.tagsSettled("a", ["swift"], .saved)) {
            // The server has agreed to this set, so this set is now the one a later failure
            // would fall back to.
            $0.agreed = ["a": ["swift"]]
        }

        #expect(told.value == ["swift"], "The whole set is sent, not a delta.")
    }

    @Test("a refused tag comes back off the card, and the app says so")
    func refusedTagRollsBack() async {
        let store = TestStore(
            initialState: FeedReducer.State(
                cards: [Card(id: "a", kind: .note, tags: ["swift"])],
                status: .loaded
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.updateTags = { _, _ in throw URLError(.cannotConnectToHost) }
        }

        await store.send(.tagsEdited("a", ["swift", "tca"])) {
            $0.cards[id: "a"]?.tags = ["swift", "tca"]
            $0.agreed = ["a": ["swift"]]
        }
        await store.receive(.tagsSettled("a", ["swift", "tca"], .refused)) {
            // Back to what the server actually holds. A tag left on screen that the user's mind
            // does not have is the app lying about what it saved.
            $0.cards[id: "a"]?.tags = ["swift"]
            $0.agreed = [:]
            $0.tagFailure = "a"
        }
    }

    @Test("a failure the user has already typed past is not allowed to undo them")
    func staleRefusalDoesNotUndoTheNewerEdit() async {
        // A write that hangs, so the second edit lands while the first is genuinely in flight.
        let hang = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(
                cards: [Card(id: "a", kind: .note, tags: ["swift"])],
                status: .loaded
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.updateTags = { _, _ in
                try await hang.sleep(for: .seconds(1))
                throw URLError(.timedOut)
            }
        }

        await store.send(.tagsEdited("a", ["swift", "tca"])) {
            $0.cards[id: "a"]?.tags = ["swift", "tca"]
            $0.agreed = ["a": ["swift"]]
        }
        // A second edit before the first has settled. It does not re-anchor: `["swift", "tca"]` is
        // a value the server has never seen, and falling back to it would strand the user on a
        // fiction.
        await store.send(.tagsEdited("a", ["swift", "tca", "grid"])) {
            $0.cards[id: "a"]?.tags = ["swift", "tca", "grid"]
        }

        // The first write's refusal, arriving anyway — cancellation is a request to stop, not a
        // guarantee of silence, and a failure that lost the race to a keystroke still gets to
        // speak. It is news about a set the card has already moved past, so it must change nothing.
        await store.send(.tagsSettled("a", ["swift", "tca"], .refused))
        #expect(
            store.state.cards[id: "a"]?.tags == ["swift", "tca", "grid"],
            "A superseded write's failure reached back and undid the edit that replaced it."
        )
        #expect(store.state.tagFailure == nil, "The user was blamed for a write they had already replaced.")

        // The edit they are actually waiting on speaks for itself — and *that* is what takes them
        // back to the server's last word.
        await hang.advance(by: .seconds(1))
        await store.receive(.tagsSettled("a", ["swift", "tca", "grid"], .refused)) {
            $0.cards[id: "a"]?.tags = ["swift"]
            $0.agreed = [:]
            $0.tagFailure = "a"
        }
    }

    @Test("trying again clears the complaint about the last try")
    func retryClearsTheFailure() async {
        // The first write fails, the second succeeds — a flaky connection, which is the only
        // reason a retry is a thing a user ever does.
        let refusals = LockIsolated(1)

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.updateTags = { _, _ in
                guard refusals.withValue({ $0 -= 1; return $0 }) < 0 else {
                    throw URLError(.networkConnectionLost)
                }
            }
        }

        await store.send(.tagsEdited("a", ["swift"])) {
            $0.cards[id: "a"]?.tags = ["swift"]
            $0.agreed = ["a": []]
        }
        await store.receive(.tagsSettled("a", ["swift"], .refused)) {
            $0.cards[id: "a"]?.tags = []
            $0.agreed = [:]
            $0.tagFailure = "a"
        }

        await store.send(.tagsEdited("a", ["swift"])) {
            $0.cards[id: "a"]?.tags = ["swift"]
            $0.agreed = ["a": []]
            // The user is trying again; a red line about the try before it is now just noise.
            $0.tagFailure = nil
        }
        await store.receive(.tagsSettled("a", ["swift"], .saved)) {
            $0.agreed = ["a": ["swift"]]
        }
    }

    @Test("a set the card already has is not a write")
    func unchangedTagsAreInert() async {
        let store = TestStore(
            initialState: FeedReducer.State(
                cards: [Card(id: "a", kind: .note, tags: ["swift"])],
                status: .loaded
            )
        ) {
            FeedReducer()
        }
        // `updateTags` is unimplemented: were this to reach the network, the test would fail on it.
        await store.send(.tagsEdited("a", ["swift"]))
    }

    @Test("the card being examined is the card in the feed, not a copy of it")
    func examinedCardIsTheLiveOne() async {
        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a"), card("b")], status: .loaded)
        ) {
            FeedReducer()
        }

        await store.send(.examining("b")) { $0.examining = "b" }
        // Resolved through `cards` rather than held alongside them: a card edited while it is
        // open is edited *while it is open*, with nothing to keep in sync.
        #expect(store.state.examined == card("b"))

        await store.send(.examining(nil)) { $0.examining = nil }
        #expect(store.state.examined == nil)
    }

    @Test("changing shelves closes the medium that shelf does not hold")
    func switchingShelvesClosesTheViewer() async {
        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded, examining: "a")
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in [] }
        }

        await store.send(.lifecycleSelected(.archived)) {
            $0.lifecycle = .archived
            $0.cards = []
            $0.status = .loading
            // The card you were looking at is not on this shelf, and a viewer left open over a
            // card that is no longer there is a window onto nothing.
            $0.examining = nil
        }
        await store.receive(.pageLoaded(.page([]))) { $0.status = .loaded }
    }

    @Test("an archived card leaves the shelf at once, and the server is told after")
    func archiveTakesTheCardOffTheShelf() async {
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a"), card("b")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.move = { id, move in
                #expect(id == "a")
                #expect(move == .archive)
            }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = [card("b")]
            // Where it stood, kept for exactly as long as it might be needed.
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .archive, .saved)) {
            $0.departing = [:]
            // Only now — with the server's word in hand — does the app claim the card is archived
            // and offer to take it back.
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .archive)
        }

        await clock.advance(by: FeedReducer.undoWindow)
        await store.receive(.undoExpired) { $0.undo = nil }
    }

    @Test("a refused move puts the card back where it stood, and says so")
    func refusedMoveRestoresThePosition() async {
        let store = TestStore(
            initialState: FeedReducer.State(
                cards: [card("a"), card("b"), card("c")],
                status: .loaded
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.move = { _, _ in throw URLError(.networkConnectionLost) }
        }

        // The card in the middle: an insertion that merely appended would pass a test written
        // against the first or the last one, and be wrong about every card in between.
        await store.send(.moved("b", .trash)) {
            $0.cards = [card("a"), card("c")]
            $0.departing = ["b": FeedReducer.Departure(card: card("b"), index: 1)]
        }
        await store.receive(.moveSettled("b", .trash, .refused)) {
            $0.cards = [card("a"), card("b"), card("c")]
            $0.departing = [:]
            $0.moveFailure = .move("b", .trash)
        }

        #expect(
            store.state.undo == nil,
            "The app offered to undo a move the server never made — an offer to take back nothing."
        )
    }

    @Test("undo puts the card back on the shelf it left, whatever that takes")
    func undoIsTheShelfsHomecoming() async {
        let clock = TestClock()
        let told = LockIsolated<[Card.Move]>([])

        let store = TestStore(
            initialState: FeedReducer.State(
                lifecycle: .archived,
                cards: [card("a"), card("b")],
                status: .loaded
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.move = { _, move in told.withValue { $0.append(move) } }
        }

        // Trashed off the *archive*. `restore` alone would not put this card back: it clears the
        // deleted mark and the archived one together, and the card would land in the feed — a
        // shelf it was never on.
        await store.send(.moved("a", .trash)) {
            $0.cards = [card("b")]
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .trash, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .trash)
        }

        await store.send(.undoRequested) {
            $0.undo = nil
            $0.cards = [card("a"), card("b")]
        }
        await store.receive(.undoSettled("a", .saved))

        #expect(
            told.value == [.trash, .restore, .archive],
            "The card did not come home through the feed — the only road back to the archive the contract has."
        )
    }

    @Test("an undo the server refuses takes the card away again")
    func refusedUndoRemovesTheCardAgain() async {
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            // The archive lands. The way back does not.
            $0.myMindAPI.move = { _, move in
                guard move == .restore else { return }
                throw URLError(.networkConnectionLost)
            }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = []
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .archive, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .archive)
        }

        await store.send(.undoRequested) {
            $0.undo = nil
            $0.cards = [card("a")]
        }
        await store.receive(.undoSettled("a", .refused)) {
            // The card never came home. Leaving it in the feed would be the app showing the user a
            // card the server says is in the archive.
            $0.cards = []
            $0.moveFailure = .homecoming("a")
        }
    }

    @Test("the offer to take back the last move dies the moment another is made")
    func aNewMoveBuriesTheOldOffer() async {
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a"), card("b")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.move = { _, _ in }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = [card("b")]
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .archive, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .archive)
        }

        // A second card archived while the first offer still stands. An Undo button that puts back
        // a card other than the one that just vanished is a trap, so the old offer goes at once —
        // not when the new one is confirmed.
        await store.send(.moved("b", .archive)) {
            $0.cards = []
            $0.undo = nil
            $0.departing = ["b": FeedReducer.Departure(card: card("b"), index: 0)]
        }
        await store.receive(.moveSettled("b", .archive, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("b"), index: 0, move: .archive)
        }

        // And the first card's expiry does not come back to close the second card's offer: the
        // clock was restarted with it.
        await clock.advance(by: FeedReducer.undoWindow)
        await store.receive(.undoExpired) { $0.undo = nil }
    }

    @Test("no offer is made about a shelf the user has walked off")
    func leavingTheShelfWithdrawsTheOffer() async {
        let write = TestClock()
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.cards = { _, _, _ in [] }
            $0.myMindAPI.move = { _, _ in try await write.sleep(for: .seconds(1)) }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = []
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.send(.lifecycleSelected(.deleted)) {
            $0.lifecycle = .deleted
            $0.status = .loading
            $0.departing = [:]
        }
        await store.receive(.pageLoaded(.page([]))) { $0.status = .loaded }

        // The write lands — the archive really happened, and walking away was never a change of
        // mind about it. But an undo is an offer about the shelf you are standing on, and the user
        // is standing on the trash. The archived shelf is where that card is taken back from now.
        await write.advance(by: .seconds(1))
        await store.receive(.moveSettled("a", .archive, .saved))

        #expect(
            store.state.undo == nil,
            "A toast offered to undo a move on a shelf the user had already left."
        )
    }

    @Test("a page still carrying an archived card does not put it back")
    func aLatePageDoesNotResurrectADepartingCard() async {
        // A walk that lands while the archive is still in flight. The server answers out of the
        // corpus it had when it was asked — which still has the card in it — so it answers
        // honestly, and wrongly. `cards` cannot dedupe this away: the card is not *in* `cards`,
        // which is the whole point of it having departed.
        let write = TestClock()
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a"), card("b")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.cards = { _, _, _ in [card("a"), card("b")] }
            $0.myMindAPI.move = { _, _ in try await write.sleep(for: .seconds(1)) }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = [card("b")]
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }

        // The feed walks again — a re-entered view, and soon a refresh after a capture — while the
        // server has not yet been told.
        await store.send(.task)
        // The page lands and changes nothing: `b` it already had, and `a` is not the walk's to
        // give back. A shelf that is the same after a page as it was before it is the whole claim.
        await store.receive(.pageLoaded(.page([card("a"), card("b")])))
        #expect(
            store.state.cards == [card("b")],
            "A page fetched before the write landed put the archived card back on the shelf."
        )

        await write.advance(by: .seconds(1))
        await store.receive(.moveSettled("a", .archive, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .archive)
        }

        await clock.advance(by: FeedReducer.undoWindow)
        await store.receive(.undoExpired) { $0.undo = nil }
    }

    @Test("a refusal about a shelf the user has left changes nothing")
    func refusalAfterLeavingTheShelfIsStaleNews() async {
        let hang = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.cards = { _, _, _ in [card("z")] }
            $0.myMindAPI.move = { _, _ in
                try await hang.sleep(for: .seconds(1))
                throw URLError(.timedOut)
            }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = []
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }

        await store.send(.lifecycleSelected(.archived)) {
            $0.lifecycle = .archived
            $0.cards = []
            $0.status = .loading
            // There is no longer a shelf to put the card back onto. The write is still in flight —
            // walking away is not a change of mind — but its rollback died with the shelf.
            $0.departing = [:]
        }
        await store.receive(.pageLoaded(.page([card("z")]))) {
            $0.cards = [card("z")]
            $0.status = .loaded
        }

        // The refusal, arriving into a room that has moved on. It must not shove an active card
        // into the archived shelf, and it must not blame the user on a screen the card was never
        // on: the next load of the feed is where they will learn the card is still there.
        await hang.advance(by: .seconds(1))
        await store.receive(.moveSettled("a", .archive, .refused))
        #expect(
            store.state.cards == [card("z")],
            "A refusal reached back into a shelf the user had left and put a card on it."
        )
        #expect(store.state.moveFailure == nil, "The user was told off about a shelf they are not on.")
    }

    @Test("restoring from the trash is the only move that shelf offers")
    func theTrashOffersOnlyRestore() async {
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(lifecycle: .deleted, cards: [card("a")], status: .loaded)
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.move = { _, move in #expect(move == .restore) }
        }

        // The contract has no purge — `DELETE` is what *put* the card here — so the trash cannot
        // honestly offer to empty itself.
        #expect(Card.Lifecycle.deleted.moves == [.restore])

        await store.send(.moved("a", .restore)) {
            $0.cards = []
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .restore, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .restore)
        }

        await clock.advance(by: FeedReducer.undoWindow)
        await store.receive(.undoExpired) { $0.undo = nil }
    }

    @Test("a card that leaves the shelf takes its open detail with it")
    func movingTheOpenCardClosesIt() async {
        let clock = TestClock()

        let store = TestStore(
            initialState: FeedReducer.State(cards: [card("a")], status: .loaded, examining: "a")
        ) {
            FeedReducer()
        } withDependencies: {
            $0.continuousClock = clock
            $0.myMindAPI.move = { _, _ in }
        }

        await store.send(.moved("a", .archive)) {
            $0.cards = []
            // A detail hanging over the hole where its card was is a screen about nothing.
            $0.examining = nil
            $0.departing = ["a": FeedReducer.Departure(card: card("a"), index: 0)]
        }
        await store.receive(.moveSettled("a", .archive, .saved)) {
            $0.departing = [:]
            $0.undo = FeedReducer.Undo(card: card("a"), index: 0, move: .archive)
        }

        await clock.advance(by: FeedReducer.undoWindow)
        await store.receive(.undoExpired) { $0.undo = nil }
    }
}
