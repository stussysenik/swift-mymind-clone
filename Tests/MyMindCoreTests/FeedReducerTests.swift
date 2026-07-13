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

    @Test("the medium being examined is the card in the feed, not a copy of it")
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
}
