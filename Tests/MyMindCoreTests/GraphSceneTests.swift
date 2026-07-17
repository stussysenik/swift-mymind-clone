import Foundation
import SceneKit
import Testing

@testable import MyMindCore

/// What the 3D graph promises a *finger*, proven without one.
///
/// The rendering is SceneKit's business and is not tested here — a sphere's tessellation is not a
/// fact about the user's mind. What is tested is the one thing the screen can get wrong in a way
/// that matters: the user taps a node and the *wrong card opens*, or none does. That contract is
/// carried entirely by the node's name, and a name is a thing a test can hold.
@Suite("Graph scene")
struct GraphSceneTests {
    private func fixture(clusters: Int = 3, each: Int = 4) -> Graph {
        Graph.of((0..<clusters).flatMap { cluster in
            (0..<each).map { index in
                Card(
                    id: "c\(cluster)-\(index)",
                    kind: .note,
                    tags: ["everything", "cluster-\(cluster)"]
                )
            }
        })
    }

    private func scene(_ graph: Graph) -> SCNScene {
        let state = GraphState(graph, dimension: .spatial)
        let degrees = graph.edges.reduce(into: [Card.ID: Int]()) { degrees, edge in
            degrees[edge.a, default: 0] += 1
            degrees[edge.b, default: 0] += 1
        }
        let species = graph.nodes.reduce(into: [Card.ID: Card.Kind]()) { species, card in
            species[card.id] = card.kind
        }
        return GraphScene.make(
            state,
            kinds: state.links.map { _ in .tag },
            degrees: degrees,
            species: species,
            theme: Theme.fallback.resolved(for: .dark)
        )
    }

    @Test("every card in the mind is a node a finger can land on")
    func nothingIsUnreachable() {
        let graph = fixture()
        let scene = scene(graph)

        // Not "the scene has twelve spheres" — that is a fact about SceneKit. This is the fact about
        // the *user*: whichever card they go looking for, there is something in the scene named for
        // it, and tapping that thing resolves back to the card they were looking for. A node the
        // hit-test cannot name is a card that silently cannot be opened.
        for card in graph.nodes {
            let node = scene.rootNode.childNode(withName: card.id, recursively: false)
            #expect(node != nil, "The card \(card.id) is in the mind but not in the picture of it.")
            #expect(node.flatMap(GraphScene.card(for:)) == card.id)
        }
    }

    @Test("a tap that lands on nothing opens nothing")
    func theSpaceBetweenThingsIsNotACard() {
        let scene = scene(fixture())

        // The camera and the bundle of edges are in the scene graph too, and a hit on either is the
        // user tapping *past* the graph. Unnamed is the whole defence: if either ever acquired a
        // name, `card(for:)` would hand it back as a card id and the app would try to open a card
        // called "camera".
        let strangers = scene.rootNode.childNodes.filter { node in
            node.geometry is SCNSphere == false
        }
        #expect(!strangers.isEmpty, "The scene has no camera and no edges — this test is testing nothing.")
        #expect(strangers.allSatisfy { GraphScene.card(for: $0) == nil })
    }

    @Test("a mind with nothing in it is a scene with nobody in it, not a crash")
    func theEmptyMindStillDraws() {
        // The graph screen is reachable before a single card is saved, and the camera framing divides
        // by the reach of the furthest node — which, in an empty mind, there isn't one of.
        let scene = scene(Graph.of([]))
        #expect(scene.rootNode.childNodes.allSatisfy { GraphScene.card(for: $0) == nil })
    }
}
