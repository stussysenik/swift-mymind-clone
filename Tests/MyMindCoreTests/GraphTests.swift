import Foundation
import Testing

@testable import MyMindCore

/// The graph is a pure function of the cards, so these cost nothing to run — and they pin the
/// one claim the whole feature rests on: **every edge is a fact the card already carried.**
@Suite("Graph derivation")
struct GraphTests {
    private func card(_ id: String, tags: [String] = [], sources: [String] = []) -> Card {
        Card(id: id, kind: .note, tags: tags, sources: sources)
    }

    @Test("a tag every card carries connects nothing")
    func universalTagIsNotAConnection() {
        // The seeded corpus really is like this: `fixture` sits on all of them. Counted naively it
        // is a complete graph — every card joined to every other, all equally, which is a hairball
        // that says precisely nothing. `log(N/N)` is zero, so the arithmetic throws it away and no
        // threshold had to be invented to do it.
        let graph = Graph.of([
            card("a", tags: ["fixture"]),
            card("b", tags: ["fixture"]),
            card("c", tags: ["fixture"])
        ])

        #expect(graph.nodes.count == 3)
        #expect(graph.edges.isEmpty)
        #expect(graph.isUnconnected)
    }

    @Test("a rare tag binds harder than a common one")
    func rarityIsTheWeight() {
        // `looking` is on two of the four; `fixture` is on all four and is worth nothing. So a and
        // b are joined by exactly one thing, and it is the only thing worth drawing.
        let graph = Graph.of([
            card("a", tags: ["fixture", "looking"]),
            card("b", tags: ["fixture", "looking"]),
            card("c", tags: ["fixture", "reading"]),
            card("d", tags: ["fixture"])
        ])

        #expect(graph.edges.count == 1)

        let edge = try! #require(graph.edges.first)
        #expect(edge.a == "a" && edge.b == "b")
        #expect(edge.kind == .tag)
        // log(4/2): the surprise of a tag that only half the corpus shares.
        #expect(abs(edge.weight - log(2)) < 0.0001)
    }

    @Test("a woven card is joined to the cards it was woven from")
    func weaveIsAManualEdge() {
        // The only connection in this system a *person* asserted. `POST /v1/weave` does not create
        // an edge — it creates a card that names its parents — so this is that fact, read off the
        // card rather than invented.
        let graph = Graph.of([
            card("parent-a"),
            card("parent-b"),
            card("woven", tags: ["woven"], sources: ["parent-a", "parent-b"])
        ])

        #expect(graph.edges.count == 2)
        #expect(graph.edges.allSatisfy { $0.kind == .manual })
        #expect(Set(graph.edges.map(\.a)) == ["parent-a", "parent-b"])
        #expect(graph.edges.allSatisfy { $0.b == "woven" })
    }

    @Test("a weave whose parent is not on the shelf draws no edge into the void")
    func weaveToAnAbsentParent() {
        // A weave outlives its parents being archived. An edge to a node that is not on screen is
        // an edge to nowhere — so it is dropped rather than drawn at a card that is not there.
        let graph = Graph.of([card("woven", sources: ["archived-parent", "gone"])])

        #expect(graph.nodes.count == 1)
        #expect(graph.edges.isEmpty)
    }

    @Test("an edge is a fact about a pair, not about an order")
    func edgesAreUnordered() {
        #expect(
            Graph.Edge(a: "z", b: "a", kind: .tag, weight: 1)
                == Graph.Edge(a: "a", b: "z", kind: .tag, weight: 1)
        )
    }

    @Test("the server's edges land on top of the ones the cards told us")
    func serverEdgesMergeIn() {
        // The day `mymind-api` writes its edge table, this is what happens — and nothing above the
        // seam changes. Today the list is empty, which is the whole of task 6.3.
        let derived = Graph.of([
            card("a", tags: ["fixture", "looking"]),
            card("b", tags: ["fixture", "looking"]),
            card("c", tags: ["fixture"])
        ])
        #expect(derived.edges.count == 1)

        let merged = derived.merging([
            // The server has read the cards; we only counted their tags. Where both have an opinion
            // about the same pair, its word wins — a↔b becomes semantic, not tag.
            Graph.Edge(a: "a", b: "b", kind: .semantic, weight: 2),
            Graph.Edge(a: "b", b: "c", kind: .semantic, weight: 1),
            // An edge naming a card we do not hold has no node to join.
            Graph.Edge(a: "a", b: "not-on-this-shelf", kind: .semantic, weight: 9)
        ])

        #expect(merged.edges.count == 2)
        #expect(merged.edges.allSatisfy { $0.kind == .semantic })
        #expect(!merged.edges.contains { $0.b == "not-on-this-shelf" })
    }

    @Test("merging nothing is what the backend does today, and it costs the graph nothing")
    func mergingTheEmptyTruth() {
        let derived = Graph.of([card("a", tags: ["x"]), card("b", tags: ["x"])])

        #expect(derived.merging([]) == derived)
    }

    @Test("one card is a graph; no cards is not")
    func degenerateCorpora() {
        #expect(Graph.of([Card]()).isEmpty)
        #expect(!Graph.of([card("a", tags: ["x"])]).isEmpty)
        #expect(Graph.of([card("a", tags: ["x"])]).edges.isEmpty)
    }
}
