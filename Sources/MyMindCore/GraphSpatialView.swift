import SceneKit
import SwiftUI
import simd

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// The same mind, with the camera let off the plane.
///
/// Nothing here simulates anything. `GraphSimulation` already settles in three components — the 2D
/// screen is that same simulation seeded flat — so this file is only ever a *picture* of a state it
/// is handed, and every frame it draws was decided somewhere else. That is the whole reason the
/// third dimension cost a seeding function and not a second physics.
///
/// SceneKit rather than a hand-projected `Canvas`: the 2D screen projects because it *can* (its z is
/// zero by construction), and the moment z is real you want a camera you did not write — orbit,
/// pinch, depth sorting, perspective — plus a hit-test that answers in world space. That is
/// SceneKit's whole job, and re-deriving it in `Canvas` would be a renderer pretending to be a
/// design decision.
enum GraphScene {
    /// The node name *is* the card id, and that is not a shortcut — it is the entire hit-test.
    /// SceneKit hands back an `SCNNode`, and the only question ever asked of it is which card the
    /// user just tapped. A side dictionary from node to id would be a second source of truth that
    /// can drift; a name cannot drift from itself.
    static func card(for node: SCNNode) -> Card.ID? {
        // The camera and the edge geometry are nodes too, and neither is a card. Only the spheres
        // are named, so an unnamed hit is the user tapping the space between things.
        node.name
    }

    static func make(
        _ state: GraphState,
        kinds: [Graph.Edge.Kind],
        degrees: [Card.ID: Int],
        species: [Card.ID: Card.Kind],
        theme: ResolvedTheme
    ) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = tint(theme.background)

        for node in state.nodes {
            let sphere = SCNSphere(radius: radius(degree: degrees[node.id] ?? 0))
            // Fewer than the default 48×48: five hundred spheres at full tessellation is a quarter
            // of a million triangles to say "there is a card here", and at the size these are drawn
            // nobody can tell. This is the 60fps in D5's budget, spent before it is missed.
            sphere.segmentCount = 12
            sphere.firstMaterial = material(
                species[node.id].map { theme.accent(for: $0) } ?? theme.accent
            )

            let sceneNode = SCNNode(geometry: sphere)
            sceneNode.name = node.id
            sceneNode.simdPosition = SIMD3<Float>(node.position)
            scene.rootNode.addChildNode(sceneNode)
        }

        scene.rootNode.addChildNode(edges(state, kinds: kinds, theme: theme))
        scene.rootNode.addChildNode(camera(for: state))
        return scene
    }

    /// One geometry per *kind*, not one per edge: a cylinder per link would be a mesh per fact, and
    /// a thousand facts is a thousand draw calls to say something a single line primitive says.
    ///
    /// What is lost crossing over is the dash — SceneKit lines do not have one — and with it the 2D
    /// screen's rule that the three claims are told apart by colour *and* line, never colour alone.
    /// So the second channel becomes opacity: an inferred edge is drawn faintly because it *is*
    /// faint, and an asserted one solidly. Colour still says who is claiming it. What no longer
    /// survives per-edge is `weight` — one material cannot vary down a line strip — so it is folded
    /// into the kind's opacity rather than silently dropped and quietly lied about.
    static func edges(_ state: GraphState, kinds: [Graph.Edge.Kind], theme: ResolvedTheme) -> SCNNode {
        let container = SCNNode()
        container.name = nil

        let byKind = Dictionary(grouping: state.links.indices) { index in
            index < kinds.count ? kinds[index] : .tag
        }

        for (kind, indices) in byKind {
            let vertices = indices.flatMap { index -> [SCNVector3] in
                let link = state.links[index]
                return [
                    SCNVector3(SIMD3<Float>(state.nodes[link.a].position)),
                    SCNVector3(SIMD3<Float>(state.nodes[link.b].position)),
                ]
            }
            guard !vertices.isEmpty else { continue }

            let geometry = SCNGeometry(
                sources: [SCNGeometrySource(vertices: vertices)],
                elements: [
                    SCNGeometryElement(
                        indices: Array(Int32(0)..<Int32(vertices.count)),
                        primitiveType: .line
                    )
                ]
            )
            let paint = material(kind.tint(theme))
            paint.transparency = kind.solidity
            geometry.firstMaterial = paint

            container.addChildNode(SCNNode(geometry: geometry))
        }

        return container
    }

    /// Far enough out to hold the whole mind, pointed at the middle of it.
    ///
    /// The 2D screen frames itself only once the layout stops moving, because it cannot know how big
    /// the thing is until it has stopped growing. Here the seed already knows: the phyllotactic ball
    /// is bounded by `extent` before a single force runs, so the camera can be right from the first
    /// frame instead of snapping into place on settle.
    private static func camera(for state: GraphState) -> SCNNode {
        let reach = state.nodes.reduce(0.0) { far, node in max(far, simd_length(node.position)) }

        let node = SCNNode()
        node.camera = SCNCamera()
        // The graph swells as the springs push it apart, so the far plane is generous: a node that
        // drifted past it would not be far away, it would be *gone*.
        node.camera?.zFar = max(reach, 1) * 20
        node.simdPosition = SIMD3<Float>(0, 0, Float(max(reach, 1) * 2.6))
        return node
    }

    private static func radius(degree: Int) -> Double {
        // The 2D screen's rule, unchanged: √degree, so a node with nine links is three times the
        // node with one and not nine times it. The same mind has to be the same size in both.
        7 + 3 * Double(degree).squareRoot()
    }

    /// Unlit, on purpose. There is no light in this scene and there should not be: a shadow across a
    /// node would be a fact about a lamp, and every mark in this picture is supposed to be a fact
    /// about the card. `.constant` means the colour the theme chose is the colour that arrives.
    private static func material(_ color: Color) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = tint(color)
        material.isDoubleSided = true
        return material
    }

    #if os(iOS)
        private static func tint(_ color: Color) -> UIColor { UIColor(color) }
    #else
        private static func tint(_ color: Color) -> NSColor { NSColor(color) }
    #endif
}

private extension Graph.Edge.Kind {
    /// How sure the line looks. The dash's job, done by the only channel a line strip has left.
    var solidity: CGFloat {
        switch self {
        case .manual: 0.9
        case .tag: 0.45
        case .semantic: 0.3
        }
    }
}

// MARK: - The view

#if os(iOS)
    private typealias SceneRepresentable = UIViewRepresentable
#else
    private typealias SceneRepresentable = NSViewRepresentable
#endif

/// The scene, wired to a finger.
///
/// SwiftUI ships `SceneView`, and it is not enough: it renders a scene and answers no questions
/// about it, so a tap on a node could never become the card. `SCNView` is the same renderer with a
/// `hitTest` — which is the one thing this screen exists to do, since a graph you cannot open is a
/// picture, not a way in.
struct GraphSpatialView: SceneRepresentable {
    let state: GraphState
    let kinds: [Graph.Edge.Kind]
    let degrees: [Card.ID: Int]
    let species: [Card.ID: Card.Kind]
    let theme: ResolvedTheme
    let examine: (Card.ID) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(examine: examine) }

    #if os(iOS)
        func makeUIView(context: Context) -> SCNView { view(context) }
        func updateUIView(_ view: SCNView, context: Context) { refresh(view, context) }
    #else
        func makeNSView(context: Context) -> SCNView { view(context) }
        func updateNSView(_ view: SCNView, context: Context) { refresh(view, context) }
    #endif

    private func view(_ context: Context) -> SCNView {
        let view = SCNView()
        // The camera the user gets for free, and the reason this is SceneKit at all: orbit, pinch,
        // and the inertia between them, none of it written here.
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.scene = rebuilt(context.coordinator)

        let tap = TapRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.tapped)
        )
        view.addGestureRecognizer(tap)
        return view
    }

    private func refresh(_ view: SCNView, _ context: Context) {
        let coordinator = context.coordinator
        coordinator.examine = examine

        // The graph itself changed — new cards, or a reseed into another dimension — so the scene it
        // was drawing is about a mind that no longer exists. Everything below assumes node *i* is
        // still node *i*; this is the one case where that is false.
        guard coordinator.cards == state.nodes.map(\.id) else {
            view.scene = rebuilt(coordinator)
            return
        }

        // The nodes are the same nodes; they have only moved. So move them — a transform each,
        // rather than a scene each, sixty times a second.
        for (index, node) in state.nodes.enumerated() where index < coordinator.spheres.count {
            coordinator.spheres[index].simdPosition = SIMD3<Float>(node.position)
        }

        // Edges are the expensive half: a line strip cannot be *moved*, only rebuilt, because its
        // vertices are its endpoints. So they are rebuilt exactly as long as the layout is still
        // moving and not one frame longer — which is what `isSettled` is for, and why the graph
        // going quiet is a performance property and not just an aesthetic one.
        guard !state.isSettled else { return }
        coordinator.wires?.removeFromParentNode()
        let wires = GraphScene.edges(state, kinds: kinds, theme: theme)
        view.scene?.rootNode.addChildNode(wires)
        coordinator.wires = wires
    }

    private func rebuilt(_ coordinator: Coordinator) -> SCNScene {
        let scene = GraphScene.make(state, kinds: kinds, degrees: degrees, species: species, theme: theme)
        coordinator.adopt(scene, cards: state.nodes.map(\.id))
        return scene
    }

    /// Holds what the scene cannot be asked for cheaply every frame: which spheres are which cards,
    /// in the simulation's own order, and which child node is the current bundle of edges.
    ///
    /// `@MainActor` because a gesture action *is* main-thread — UIKit and AppKit both promise it —
    /// and the compiler cannot read that promise off an `@objc` selector. Stating it is what lets
    /// the hit-test call the view without an unchecked escape.
    @MainActor
    final class Coordinator: NSObject {
        var examine: (Card.ID) -> Void
        private(set) var cards: [Card.ID] = []
        private(set) var spheres: [SCNNode] = []
        var wires: SCNNode?

        init(examine: @escaping (Card.ID) -> Void) {
            self.examine = examine
        }

        func adopt(_ scene: SCNScene, cards: [Card.ID]) {
            self.cards = cards
            spheres = cards.compactMap { scene.rootNode.childNode(withName: $0, recursively: false) }
            wires = nil
        }

        @objc fileprivate func tapped(_ gesture: TapRecognizer) {
            guard let view = gesture.view as? SCNView else { return }
            let point = gesture.location(in: view)

            // First hit only: the nearest thing under the finger is the thing the user meant, and a
            // node behind it is a node they cannot see.
            guard let hit = view.hitTest(point, options: [.firstFoundOnly: true]).first,
                  let card = GraphScene.card(for: hit.node)
            else { return }

            examine(card)
        }
    }
}

#if os(iOS)
    private typealias TapRecognizer = UITapGestureRecognizer
#else
    private typealias TapRecognizer = NSClickGestureRecognizer
#endif
