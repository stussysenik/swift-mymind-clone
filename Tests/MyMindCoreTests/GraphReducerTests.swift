import ComposableArchitecture
import Foundation
import Testing

@testable import MyMindCore

/// Free, so the `@Sendable` API stubs below can build cards without hopping actors.
private func card(_ id: String, tags: [String] = [], sources: [String] = []) -> Card {
    Card(id: id, kind: .note, title: "Card \(id)", tags: tags, sources: sources)
}

@MainActor
@Suite("Graph, in the store")
struct GraphReducerTests {
    private func shelf(_ cards: Card...) -> FeedReducer.State {
        FeedReducer.State(cards: IdentifiedArray(uniqueElements: cards), status: .loaded)
    }

    @Test("the graph is drawn from the shelf, and asks the server what else it knows")
    func opensOverTheCardsWeHold() async {
        let asked = LockIsolated(0)

        let store = TestStore(
            initialState: shelf(
                card("a", tags: ["fixture", "looking"]),
                card("b", tags: ["fixture", "looking"]),
                card("c", tags: ["fixture"])
            )
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.graph = {
                asked.withValue { $0 += 1 }
                // What the live backend actually returns, today and every day until it writes its
                // edge table. Verified against it: no edges on create, none after enrichment, none
                // after a weave.
                return []
            }
        }

        await store.send(.graphOpened) {
            // The picture is up *before* the request comes back — it is drawn from the cards, which
            // we already hold. `fixture` is on all three and joins nothing; `looking` is on two and
            // is the only line worth drawing.
            $0.graph = Graph(
                nodes: [
                    card("a", tags: ["fixture", "looking"]),
                    card("b", tags: ["fixture", "looking"]),
                    card("c", tags: ["fixture"])
                ],
                edges: [Graph.Edge(a: "a", b: "b", kind: .tag, weight: log(1.5))]
            )
        }

        await store.receive(.graphEdges([]))
        #expect(asked.value == 1)
    }

    @Test("the server's edges land on a graph that is already on screen")
    func serverEdgesArriveLate() async {
        let store = TestStore(initialState: shelf(card("a", tags: ["x"]), card("b", tags: ["x"]))) {
            FeedReducer()
        } withDependencies: {
            // The day `mymind-api` writes its edge table. Nothing else in this client changes.
            $0.myMindAPI.graph = { [Graph.Edge(a: "a", b: "b", kind: .semantic, weight: 2)] }
        }

        await store.send(.graphOpened) {
            // Ours: the tag they share. Both cards have it, so `log(2/2)` is zero and it joins
            // nothing — this graph starts with no edges at all.
            $0.graph = Graph(nodes: [card("a", tags: ["x"]), card("b", tags: ["x"])], edges: [])
        }
        #expect(store.state.graph?.isUnconnected == true)

        await store.receive(.graphEdges([Graph.Edge(a: "a", b: "b", kind: .semantic, weight: 2)])) {
            $0.serverEdges = [Graph.Edge(a: "a", b: "b", kind: .semantic, weight: 2)]
            $0.graph = Graph(
                nodes: [card("a", tags: ["x"]), card("b", tags: ["x"])],
                edges: [Graph.Edge(a: "a", b: "b", kind: .semantic, weight: 2)]
            )
        }
    }

    @Test("a graph whose server edges never arrive is still a graph")
    func theServersSilenceIsNotAFailure() async {
        struct Unreachable: Error {}

        let store = TestStore(
            initialState: shelf(card("a", tags: ["rare"]), card("b", tags: ["rare"]), card("c"))
        ) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.graph = { throw Unreachable() }
        }

        await store.send(.graphOpened) {
            $0.graph = Graph(
                nodes: [card("a", tags: ["rare"]), card("b", tags: ["rare"]), card("c")],
                edges: [Graph.Edge(a: "a", b: "b", kind: .tag, weight: log(1.5))]
            )
        }

        // The server's edges are *additive*. Not getting them leaves the user with the graph their
        // own cards describe — which is the whole of it today in any case — so there is no failure
        // state here, and nothing worth interrupting them to say.
        await store.receive(.graphEdges([]))
        #expect(store.state.graph?.edges.count == 1)
    }

    @Test("a node opens the card the shelf is already holding")
    func aNodeOpensItsCard() async {
        let store = TestStore(initialState: shelf(card("a"), card("b"))) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.graph = { [] }
            $0.myMindAPI.similar = { _ in [] }
        }

        await store.send(.graphOpened) {
            $0.graph = Graph(nodes: [card("a"), card("b")], edges: [])
        }
        await store.receive(.graphEdges([]))

        // The very same action a tile sends. A node is not a copy of a card — it *is* the card, so
        // the tags edited from a graph are the tags on the shelf, by construction rather than by
        // remembering to update two places (D18, D19).
        //
        // And the card opened from a node asks what it is about, exactly as one opened from a tile
        // does: the ask hangs off *opening a card*, not off the screen the card was opened from.
        await store.send(.examining("b")) {
            $0.examining = "b"
            $0.similar = FeedReducer.Similar(of: "b")
        }
        #expect(store.state.examined == card("b"))
        await store.receive(.neighbours("b", []))
    }

    @Test("closing the graph puts it down")
    func dismissing() async {
        let store = TestStore(initialState: shelf(card("a"))) {
            FeedReducer()
        } withDependencies: {
            $0.myMindAPI.graph = { [] }
        }

        await store.send(.graphOpened) { $0.graph = Graph(nodes: [card("a")], edges: []) }
        await store.receive(.graphEdges([]))

        await store.send(.graphDismissed) { $0.graph = nil }
    }
}
