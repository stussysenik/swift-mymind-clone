import ComposableArchitecture
import SwiftUI
import simd

/// The mind, drawn as what connects it.
///
/// One `Canvas`, not a view per node: a few hundred nodes and their edges are a few hundred
/// SwiftUI identities to diff on every frame of a sixty-hertz simulation, and the whole picture is
/// a few dozen strokes. The nodes are still *reachable* — VoiceOver and the journeys get a real
/// element each, through `accessibilityChildren`, because "we drew it as pixels" is not a reason a
/// person cannot use it.
///
/// The simulation lives here, in `@State`, and not in the store. Where a node has drifted to is not
/// a fact about the user's mind — it is a fact about a picture of it, and one that changes sixty
/// times a second. Putting it in TCA would mean diffing the entire feed on every frame to animate
/// something no other screen can see.
struct GraphView: View {
    @Bindable var store: StoreOf<FeedReducer>
    let graph: Graph

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    @State private var simulation: GraphState
    /// Time the simulation is owed but has not yet been paid in whole steps (`GraphSimulation`).
    @State private var carried = 0.0
    @State private var lastTick: Date?

    /// The camera. `settled` is what the last gesture left behind; the other is what the gesture in
    /// progress is adding — kept apart so a pinch and a pan compose instead of fighting.
    @State private var pan = CGSize.zero
    @State private var settledPan = CGSize.zero
    @State private var zoom = 1.0
    @State private var settledZoom = 1.0

    /// The node under the finger, if the finger came down on one. `nil` means the drag is moving
    /// the camera instead — which is the whole of the disambiguation, decided once when the gesture
    /// starts rather than re-guessed on every change.
    @State private var dragging: Int?

    /// Whether the camera has been pointed at the graph yet. Set the moment the layout stops moving
    /// — and the moment the user touches it, because a camera that re-framed itself under a hand
    /// that had just framed it would be arguing with them.
    @State private var framed = false

    /// Which space the mind is being drawn in. The 2D screen is the default and stays the default:
    /// it is the one with the substrate, the labels, and an accessibility element per node, and it
    /// is the one a person can read. Three dimensions is a way of *looking*, offered — not the
    /// picture demoted to a projection of one.
    @State private var dimension: GraphDimension = .planar

    /// Everything the draw needs that the *simulation* does not carry: how connected each node is,
    /// what each node is called, and what each edge is claiming.
    ///
    /// All three are worked out once, here, because none of them can change while the picture is
    /// open — and the draw runs sixty times a second. Looking an edge's kind up by walking the edge
    /// list, which is what the obvious version of this does, is a quadratic scan per frame to
    /// re-learn something that was already known before the first one.
    private let degrees: [Card.ID: Int]
    private let names: [Card.ID: String]
    private let kinds: [Graph.Edge.Kind]
    /// What kind of card each node *is* — the one thing on a node that a colour can honestly carry.
    ///
    /// Looked up here rather than resolved to a colour here: the kind cannot change while the picture
    /// is open, but the theme can, and a palette baked into this dictionary would leave the graph the
    /// last screen in the app still wearing the old one.
    private let species: [Card.ID: Card.Kind]

    init(store: StoreOf<FeedReducer>, graph: Graph) {
        self.store = store
        self.graph = graph

        let state = GraphState(graph)
        _simulation = State(initialValue: state)

        degrees = graph.edges.reduce(into: [:]) { degrees, edge in
            degrees[edge.a, default: 0] += 1
            degrees[edge.b, default: 0] += 1
        }
        names = graph.nodes.reduce(into: [:]) { names, card in
            names[card.id] = card.name
        }
        species = graph.nodes.reduce(into: [:]) { species, card in
            species[card.id] = card.kind
        }

        // Built *from* the simulation's links rather than from the graph's edges, so the two are
        // aligned by construction instead of by coincidence. Mapping the edge list directly would
        // line up only as long as `GraphState` never drops one — and the frame after it did, every
        // edge past the gap would be drawn as the wrong claim: a weave rendered as a guess.
        let claims = Dictionary(
            graph.edges.map { (Self.pair($0.a, $0.b), $0.kind) },
            uniquingKeysWith: { first, _ in first }
        )
        kinds = state.links.map { link in
            claims[Self.pair(state.nodes[link.a].id, state.nodes[link.b].id)] ?? .tag
        }
    }

    /// An edge is a fact about a pair, not about an order — so its key must not have one either.
    private static func pair(_ a: Card.ID, _ b: Card.ID) -> String {
        a <= b ? "\(a)\u{1}\(b)" : "\(b)\u{1}\(a)"
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size

            // One clock, both pictures. The simulation is the same simulation whichever space it is
            // drawn in — so the tick that advances it, and the settling that pauses it, are shared
            // rather than reimplemented per renderer.
            TimelineView(.animation(minimumInterval: 1 / 60, paused: simulation.isSettled)) { timeline in
                picture(in: size, at: timeline.date)
                    // The simulation is advanced *here* rather than inside the draw: a canvas that
                    // mutated state while it was being rendered would be a canvas rendering
                    // something other than what it was handed.
                    .onChange(of: timeline.date) { _, now in advance(to: now) }
            }
        }
        .background(theme.background)
        .overlay(alignment: .top) { news }
        .navigationTitle("Connections")
        // The package builds for macOS so that `swift test` runs without a simulator, and the
        // iOS-only title style would not compile there.
        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // A toggle, not a mode switch: the label says where the tap *goes*, which is the
                // only thing the user is deciding.
                Button(
                    dimension == .planar ? "View in three dimensions" : "View flat",
                    systemImage: dimension == .planar ? "rotate.3d" : "square.on.square"
                ) {
                    dimension = dimension == .planar ? .spatial : .planar
                    // The seed is where the dimension lives, so changing it means seeding again —
                    // and the layout is deterministic, so this is the same mind, re-found, not a
                    // different one.
                    reseed(graph)
                }
                .accessibilityIdentifier(AccessibilityID.graphDimension)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Settle", systemImage: "arrow.counterclockwise") { reseed(graph) }
                    .accessibilityIdentifier(AccessibilityID.graphSettle)
            }
        }
        .onAppear {
            // The first graph is seeded in `init`, which cannot see the environment — so the
            // reduce-motion promise is kept here, before the first tick rather than after it.
            if reduceMotion, !simulation.isSettled { simulation = settled(simulation) }
        }
        .onChange(of: graph) { _, connected in
            // The server's edges are a network late — they cannot be anything else — and they are
            // new *connections*, not a new camera angle. `@State` survives this view being handed a
            // new graph, so without this the picture would keep the arrangement it worked out
            // before it knew about them: a graph quietly ignoring the edges it just asked for.
            reseed(connected)
        }
    }

    // MARK: - Drawing

    /// The mind, in whichever space it is being looked at.
    ///
    /// The gestures live on the flat branch and not out here, because they are not shared: in three
    /// dimensions the camera belongs to SceneKit, and a pan gesture layered over an orbit controller
    /// is two hands on one wheel. Same for the framing — a camera that must be *aimed* only exists
    /// on a canvas that has no camera of its own.
    @ViewBuilder
    private func picture(in size: CGSize, at date: Date) -> some View {
        switch dimension {
        case .planar:
            Canvas(opaque: false) { context, size in
                draw(in: &context, size: size)
            }
            // The ground under the graph, and it is the graph's own physics: the substrate's
            // agitation is `alpha`, the annealing temperature that decides how much of the forces
            // still apply. The mind moves while it is finding its shape and stills when it is found
            // — and stirs again under a node you pick up, because a held node is what reheats the
            // simulation. Same tick, same pause: when the layout settles this timeline stops, and
            // the shader stops with it.
            .background {
                Substrate(
                    size: size,
                    elapsed: date.phase,
                    heat: simulation.alpha,
                    accent: theme.accent
                )
            }
            .accessibilityChildren { nodeElements(in: size) }
            .accessibilityIdentifier(AccessibilityID.graphCanvas)
            .contentShape(.rect)
            .gesture(drag(in: size))
            .simultaneousGesture(magnify)
            .onTapGesture { point in
                guard let index = node(nearest: point, in: size) else { return }
                store.send(.examining(simulation.nodes[index].id))
            }
            // The camera is pointed at the graph the moment the graph stops moving — keyed off the
            // settling itself rather than off a tick, because a graph that arrives already settled
            // (reduce-motion) never ticks at all, and would otherwise never be framed.
            .onChange(of: simulation.isSettled, initial: true) { _, atRest in
                guard atRest, !framed else { return }
                withAnimation(reduceMotion ? nil : Motion.survey) {
                    frame(in: size)
                }
            }

        case .spatial:
            GraphSpatialView(
                state: simulation,
                kinds: kinds,
                degrees: degrees,
                species: species,
                theme: theme,
                examine: { store.send(.examining($0)) }
            )
            .accessibilityIdentifier(AccessibilityID.graphScene)
            // Said plainly, because SceneKit renders one surface and a VoiceOver user standing on it
            // has no nodes to land on — the flat screen is the one with an element per card, and it
            // is the default for exactly that reason. Naming the shape here is honest; pretending
            // this view is navigable would not be.
            .accessibilityLabel("Connections in three dimensions. Switch to the flat view to move between cards.")
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        for (index, link) in simulation.links.enumerated() {
            let a = screen(simulation.nodes[link.a].position, in: size)
            let b = screen(simulation.nodes[link.b].position, in: size)
            let kind = kinds[index]

            var line = Path()
            line.move(to: a)
            line.addLine(to: b)

            // The stroke is the weight. A connection this client is *sure* of — a weave, a tag
            // almost nothing else carries — is drawn like one, and a faint one is drawn faintly
            // rather than being drawn as though it were the same claim.
            context.stroke(
                line,
                with: .color(kind.tint(theme).opacity(min(0.25 + link.weight * 0.3, 0.9))),
                style: StrokeStyle(
                    lineWidth: min(0.6 + link.weight * 0.7, 3) * zoom,
                    lineCap: .round,
                    dash: kind.dash
                )
            )
        }

        for (index, node) in simulation.nodes.enumerated() {
            let point = screen(node.position, in: size)
            let radius = radius(degree: degrees[node.id] ?? 0) * zoom
            let box = CGRect(
                x: point.x - radius,
                y: point.y - radius,
                width: radius * 2,
                height: radius * 2
            )

            // A node is coloured by what kind of card it is — the first place in this app where a
            // colour carries information rather than mood. A wall of tiles already says what each
            // card is (it has the thing itself on it); a dot does not, and until now every dot was
            // the same dot. A kind the theme gives no colour of its own wears the accent, which is
            // the palette's own fallback rule and not a special case here.
            //
            // Being *held* is therefore said by the ring rather than by the fill: the fill is
            // already spoken for, and a hold that recoloured the node would trade a fact about the
            // card for a fact about the finger.
            let held = simulation.held == index
            let tint = species[node.id].map { theme.accent(for: $0) } ?? theme.accent
            context.fill(Circle().path(in: box), with: .color(tint))
            context.stroke(
                Circle().path(in: box.insetBy(dx: -2, dy: -2)),
                with: .color(theme.textPrimary.opacity(held ? 0.9 : 0)),
                lineWidth: 2
            )

            // Labels are for reading, and a graph zoomed out past legibility is not being read. So
            // they arrive as you zoom in, rather than piling into a grey mat at every scale.
            guard zoom >= 0.9, let name = names[node.id] else { continue }

            context.draw(
                Text(name.prefix(24))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.textSecondary),
                at: CGPoint(x: point.x, y: point.y + radius + 9),
                anchor: .top
            )
        }
    }

    /// What the graph has to say about itself, when what it has to say is not the picture.
    @ViewBuilder
    private var news: some View {
        if graph.isEmpty {
            ContentUnavailableView(
                "Nothing to connect",
                systemImage: "point.3.connected.trianglepath.dotted",
                description: Text("Cards you save will show up here, and what they have in common will show up between them.")
            )
            .accessibilityIdentifier(AccessibilityID.graphEmpty)
        } else if graph.isUnconnected {
            // Not an error, and not an empty graph: a mind whose cards have not yet been given
            // anything in common. Rendering *that* as a failure would blame the user for a corpus
            // that is simply young — and rendering it as nothing at all would hide the cards they
            // do have.
            Text("Nothing connects these yet")
                .font(.footnote)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.thinMaterial, in: Capsule())
                .padding(.top, 8)
                .accessibilityIdentifier(AccessibilityID.graphUnconnected)
        }
    }

    /// One real accessibility element per node, laid over a canvas that has none of its own.
    ///
    /// A node is a thing you can open, so it says it is a button and it says which card it is. That
    /// this is also what lets a storefront journey tap a node is not a coincidence — a graph a test
    /// cannot reach is a graph VoiceOver cannot reach either.
    @ViewBuilder
    private func nodeElements(in size: CGSize) -> some View {
        ZStack {
            ForEach(simulation.nodes, id: \.id) { node in
                Color.clear
                    // The 44pt the platform asks for. A node drawn at seven points across is still
                    // a thing a thumb has to be able to hit.
                    .frame(width: 44, height: 44)
                    .position(screen(node.position, in: size))
                    .accessibilityIdentifier(AccessibilityID.graphNode(node.id))
                    .accessibilityLabel(names[node.id] ?? "Card")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { store.send(.examining(node.id)) }
            }
        }
    }

    // MARK: - The camera, and the finger

    /// World → screen. The one place the two coordinate systems meet. `z` is ignored rather than
    /// projected: on this screen it is zero by construction (a planar seed stays planar), so the
    /// straight-down view *is* the picture, not an approximation of one.
    private func screen(_ world: SIMD3<Double>, in size: CGSize) -> CGPoint {
        CGPoint(
            x: size.width / 2 + world.x * zoom + pan.width,
            y: size.height / 2 + world.y * zoom + pan.height
        )
    }

    private func world(_ point: CGPoint, in size: CGSize) -> SIMD3<Double> {
        SIMD3(
            (point.x - size.width / 2 - pan.width) / zoom,
            (point.y - size.height / 2 - pan.height) / zoom,
            0
        )
    }

    private func radius(degree: Int) -> Double {
        // A node's size is how connected it is — √degree, so a node with nine links is three times
        // the node with one rather than nine times it, and one busy card does not eat the picture.
        7 + 3 * Double(degree).squareRoot()
    }

    private func node(nearest point: CGPoint, in size: CGSize) -> Int? {
        let target = world(point, in: size)
        // In world units, so the hit area is the same *finger* whatever the zoom.
        let reach = 22.0 / zoom

        return simulation.nodes.indices
            .map { ($0, simd_distance(simulation.nodes[$0].position, target)) }
            .filter { $0.1 < reach }
            .min { $0.1 < $1.1 }?
            .0
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                // The camera is theirs from the moment they touch it.
                framed = true

                // Decided once, when the finger lands: it is either moving a node or moving the
                // camera. Re-deciding it every frame is how a drag ends up doing both.
                if dragging == nil, simulation.held == nil {
                    dragging = node(nearest: value.startLocation, in: size)
                    simulation.held = dragging
                }

                if let index = simulation.held {
                    simulation.nodes[index].position = world(value.location, in: size)
                } else {
                    pan = CGSize(
                        width: settledPan.width + value.translation.width,
                        height: settledPan.height + value.translation.height
                    )
                }
            }
            .onEnded { _ in
                if simulation.held != nil {
                    // Let go, and the graph takes it back. It does not keep the velocity of the
                    // hand — a node flung across the screen is the gesture's momentum, not the
                    // layout's, and the springs are what should decide where it lands.
                    simulation.held = nil
                    dragging = nil
                } else {
                    settledPan = pan
                }
            }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged {
                framed = true
                zoom = min(max(settledZoom * $0.magnification, 0.35), 3)
            }
            .onEnded { _ in settledZoom = zoom }
    }

    // MARK: - Time

    private func advance(to now: Date) {
        defer { lastTick = now }
        guard let lastTick else { return }

        // Real seconds in, whole fixed steps out. The simulation never sees a frame time, so a
        // 120 Hz iPad and a 60 Hz phone draw the same mind the same way.
        simulation = GraphSimulation.advance(
            simulation,
            by: now.timeIntervalSince(lastTick),
            carrying: &carried
        )
    }

    /// Point the camera at the graph, once it has stopped moving.
    ///
    /// Not a nicety: the layout is as big as the corpus is — a settled graph of five hundred cards
    /// is some fourteen hundred points across — so a camera fixed at 1× would simply have most of
    /// the user's mind off the side of the screen. It is done on settle rather than on appear
    /// because the size of the thing being framed is not known until it has stopped changing.
    private func frame(in size: CGSize) {
        framed = true

        let xs = simulation.nodes.map(\.position.x)
        let ys = simulation.nodes.map(\.position.y)
        guard let left = xs.min(), let right = xs.max(),
              let top = ys.min(), let bottom = ys.max() else { return }

        // The margin is for the *labels*, not the nodes. A name is centred under its node and is far
        // wider than it — so framing to the node bounds alone hangs the outermost label off the side
        // of the screen, which is exactly what it did.
        let fit = min(
            (size.width - 150) / max(right - left, 1),
            (size.height - 140) / max(bottom - top, 1)
        )
        zoom = min(max(fit, 0.35), 1.8)
        settledZoom = zoom

        // And centred on what is actually there, which is not the origin: the graph settles around
        // its own balance, not around the middle of the maths.
        pan = CGSize(
            width: -(left + right) / 2 * zoom,
            height: -(top + bottom) / 2 * zoom
        )
        settledPan = pan
    }

    /// Throw it back in the air. The layout is deterministic, so this lands exactly where it landed
    /// the first time — which is the point: it is a way to *watch it happen again*, not a reroll.
    private func reseed(_ graph: Graph) {
        carried = 0
        lastTick = nil
        framed = false
        simulation = GraphState(graph, dimension: dimension)

        // The motion is the *explanation* — a graph that snaps to its answer never shows you that
        // the answer was arrived at. But a user who has asked not to be moved gets the arrangement
        // without the journey to it: the layout is deterministic, so the still picture they get is
        // exactly the one everyone else watches assemble. It arrives already settled, and is framed
        // on that rather than on a tick it will never take.
        if reduceMotion { simulation = settled(simulation) }
    }

    /// The layout, arrived at without the arriving. The bound is a real one — every graph is at rest
    /// by `settlingBound` — so this terminates, and it lands exactly where the animated version
    /// lands, because the simulation is deterministic.
    private func settled(_ state: GraphState) -> GraphState {
        (0..<GraphSimulation.settlingBound).reduce(state) { current, _ in
            GraphSimulation.step(current)
        }
    }
}

extension Graph.Edge.Kind {
    /// Each kind is a different *claim*, so each is drawn differently. A weave is the user's own
    /// word and is drawn like it; a shared tag is an observation; the server's semantic edge — when
    /// it ever ships one — is a third thing again, and must not arrive disguised as either.
    ///
    /// The three are told apart by **colour and line**, not by colour alone, and that is what §9 cost
    /// this function. There used to be a `.purple` here, which is a colour no theme role can name —
    /// and a "semantic edge" role would be exactly the per-view one-off the theming spec forbids. So
    /// the palette says *who is claiming it* (the user's accent, or the quiet of an observation) and
    /// the line says *how sure they are*: solid is asserted, dashed is inferred. A server that starts
    /// shipping semantic edges gets a drawing that is honest about what they are.
    func tint(_ theme: ResolvedTheme) -> Color {
        switch self {
        case .manual: theme.accent
        case .tag: theme.textSecondary
        case .semantic: theme.accent
        }
    }

    var dash: [CGFloat] {
        switch self {
        case .manual, .tag: []
        case .semantic: [4, 3]
        }
    }
}
