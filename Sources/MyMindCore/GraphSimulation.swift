import Foundation
import simd

/// Where the nodes are, and where they are going. The whole of the simulation's memory.
///
/// Positions are not app state. They are not a fact about the user's mind — they are a fact about
/// a picture of it, and a picture that is still moving. So this lives in the view that draws it,
/// never in the store: a reducer that took an action sixty times a second to nudge some floats
/// would be diffing the entire feed on every frame to animate something no other screen can see.
public struct GraphState: Equatable, Sendable {
    public struct Node: Equatable, Sendable {
        public let id: Card.ID
        /// Three components whatever the screen shows. The physics never asks which dimension it
        /// is in: seed every `z` at zero and every force stays in the plane, so `z` *remains* zero
        /// and the 2D graph is this same simulation looked at from straight above. The dimension
        /// lives entirely in the seeding (see `init(_:dimension:)`), never in the stepping.
        public var position: SIMD3<Double>
        public var velocity: SIMD3<Double> = .zero
    }

    /// An edge, resolved to *indices*. The simulation reads this array once per node per frame;
    /// looking a card id up in a dictionary each time would be the same physics at a fraction of
    /// the speed, and the translation only has to happen once.
    public struct Link: Equatable, Sendable {
        public var a: Int
        public var b: Int
        public var weight: Double
    }

    public var nodes: [Node]
    public var links: [Link]

    /// The node under a finger. Forces are still computed *from* it — the graph reacts to being
    /// pulled, which is the entire point of dragging one — but none are applied *to* it: while
    /// the user is holding it, where it is is their business and not the physics'.
    public var held: Int?

    /// How much of the forces still apply. It starts at one and cools toward zero, and it is the
    /// reason this thing is guaranteed to stop.
    ///
    /// Without it the layout still converges — but on a corpus with any symmetry it wanders
    /// through a saddle first, and the measured curve was 26 seconds of visible drift before it
    /// came to rest. Nobody watches a graph for 26 seconds. So the forces are annealed: the layout
    /// is free to rearrange while it is hot and is progressively frozen as it cools, which turns
    /// convergence from something observed into something *bounded* — `coolingSteps` and no more,
    /// whatever the graph. That is the property the test can actually assert.
    ///
    /// This is what d3-force does, and it is here for that reason rather than for the novelty.
    public var alpha: Double = 1

    /// Half the sum of the squared speeds. The number the convergence test watches fall.
    public var kineticEnergy: Double {
        nodes.reduce(0) { $0 + simd_length_squared($1.velocity) } / 2
    }

    /// Settled: the forces have cooled away and nothing is moving that a person could see. The
    /// renderer stops stepping here, which is not an optimisation so much as a refusal to keep a
    /// phone's GPU warm redrawing a still image. Picking a node up reheats it.
    public var isSettled: Bool {
        held == nil && alpha < GraphSimulation.restAlpha && kineticEnergy < GraphSimulation.restEnergy
    }
}

/// A force-directed layout as a pure function.
///
/// `step` is `(GraphState, dt) -> GraphState` and nothing else: no clock, no randomness, no
/// stored scratch. Which makes the determinism test a one-liner and the whole thing an honest
/// answer to "does this converge?" rather than an opinion about it.
///
/// The forces are the three every such layout has, and each is here for a reason that shows on
/// screen: nodes **repel** so the picture is legible rather than a pile; edges **pull** so what
/// is connected sits together; and everything is drawn gently **toward the middle** so a graph
/// with two unconnected halves does not slowly push them off opposite edges of the screen.
public enum GraphSimulation {
    /// How hard nodes shove each other apart. Read together with `centering`: it is the *ratio*
    /// that decides how big a settled graph is, not either number alone.
    ///
    /// The two are solved rather than tuned. An unconnected node sits where the shove out balances
    /// the pull in — `centering · r = (n-1) · repulsion / r²` — so the graph settles at a radius of
    /// roughly `∛((n-1) · repulsion / centering)`, which these numbers put at ~150 pt for a handful
    /// of cards and ~700 pt for five hundred. Grown as `∛n`, so a big corpus spreads without a small
    /// one being flung off the screen. The first pass at this had them nine times out of balance and
    /// the whole mind collapsed into a blob forty points across.
    static let repulsion = 90_000.0
    static let centering = 0.15

    static let springStiffness = 8.0

    /// How long an edge wants to be. Weight pulls it shorter — a surprising connection is a short
    /// one — so this is the length of the least surprising edge worth drawing at all.
    static let springLength = 90.0

    /// What is left of a node's speed after a step. This is the whole reason the graph settles
    /// instead of ringing forever — the energy has to leave somewhere, and it leaves here.
    static let damping = 0.82

    /// No node may move further than this in one step. The one guard against a graph that
    /// explodes: two nodes landing almost on top of each other generate an enormous repulsion,
    /// and without a ceiling the next frame throws them to infinity — and then to `nan`, which
    /// is a picture that never comes back.
    static let maximumSpeed = 240.0

    /// Below this, nothing is moving that a person could see. ~0.05 px/frame across a node.
    static let restEnergy = 0.02

    /// The forces are cold. Reached in `coolingSteps` from a standing start, always — which is
    /// what makes "this graph will settle" a claim with a number attached rather than a hope.
    static let restAlpha = 0.001

    /// Four seconds of settling at 60 Hz. Long enough that the layout finds its arrangement rather
    /// than being frozen mid-scramble, short enough that nobody is left watching it think.
    static let coolingSteps = 240.0

    /// What is left of the forces after a step. Solved from the two numbers above rather than
    /// tuned, so the two of them are the only things anyone has to have an opinion about:
    /// `restAlpha = (1 - alphaDecay) ^ coolingSteps`.
    static let alphaDecay = 1 - pow(restAlpha, 1 / coolingSteps)

    /// The step by which *any* graph has come to rest.
    ///
    /// Cooling the forces takes `coolingSteps`; what is left afterwards is whatever speed the nodes
    /// were still carrying, and with the forces off that bleeds away geometrically — `damping` a
    /// step, so sixty steps leave a millionth of it. Hence a bound that holds whatever the graph is,
    /// which is the thing worth being able to say.
    static let settlingBound = Int(coolingSteps) + 60

    /// How hot a graph gets when the user picks a node up. Enough that the neighbours visibly
    /// answer the drag, not so much that the whole layout comes apart in the hand — and it cools
    /// back down from here the moment the finger lifts.
    static let dragAlpha = 0.3

    /// The step the simulation is *defined* at.
    ///
    /// Fixed, and it is load-bearing rather than tidy. A frame is not a unit of time: a 120 Hz
    /// iPad, a 60 Hz phone and a frame the system dropped all hand you a different `dt`, and a
    /// simulation integrated against that would settle into a *different layout* on each — same
    /// mind, same cards, different picture, and no test could pin it. So the renderer accumulates
    /// real elapsed time and runs whole steps of this length. The simulation does not know what a
    /// frame is, and that is exactly why its output is the same everywhere.
    public static let timestep = 1.0 / 60.0

    /// Enough steps that a frame the system lost does not make the graph lurch to catch up. Time
    /// beyond this is dropped: a simulation that owes a second of work will spend it all in one
    /// frame and hitch, and nobody is owed the intermediate states of an animation they did not
    /// see.
    static let maximumStepsPerFrame = 4

    /// One step. Pure: same state, same `dt`, same graph — on every device, every launch.
    public static func step(_ state: GraphState, dt: Double = timestep) -> GraphState {
        var next = state
        let count = state.nodes.count
        guard count > 1 else { return next }

        var forces = [SIMD3<Double>](repeating: .zero, count: count)

        // Every pair shoves every other pair apart. O(n²), deliberately: it is the honest,
        // obvious solution, and at the corpus this app actually holds it is nowhere near the
        // frame budget. A Barnes–Hut quadtree is what this becomes when a measurement — not a
        // hunch — says it must (D5, task 6.3).
        for i in 0..<count {
            for j in (i + 1)..<count {
                let offset = state.nodes[i].position - state.nodes[j].position
                let distanceSquared = simd_length_squared(offset)

                // Two nodes exactly on top of each other have no direction to separate *along*,
                // and dividing by that zero is how a graph becomes `nan`. They are pushed apart
                // along a direction derived from their indices — deterministic, so this stays a
                // pure function, and different for each pair, so a whole pile does not leave in
                // convoy.
                let direction: SIMD3<Double>
                let falloff: Double
                if distanceSquared > 0.0001 {
                    let distance = distanceSquared.squareRoot()
                    direction = offset / distance
                    falloff = distanceSquared
                } else {
                    // In-plane on purpose, even in three dimensions: it still separates the pair,
                    // and it is what keeps a z seeded at zero *at* zero — the 2D case's whole claim.
                    let angle = Double(i &* 31 &+ j) * 0.7
                    direction = SIMD3(cos(angle), sin(angle), 0)
                    falloff = 0.0001
                }

                let push = direction * (repulsion / falloff)
                forces[i] += push
                forces[j] -= push
            }
        }

        // What is connected pulls together, as hard as the connection is surprising. A Hookean
        // spring: the weight shortens the rest length rather than stiffening the spring, so a
        // strong edge is a *short* edge — which is the thing the eye actually reads off a graph.
        for link in state.links {
            let offset = state.nodes[link.b].position - state.nodes[link.a].position
            let distance = max(simd_length(offset), 0.01)
            let direction = offset / distance

            let rest = springLength / (1 + link.weight)
            let pull = direction * (springStiffness * (distance - rest))

            forces[link.a] += pull
            forces[link.b] -= pull
        }

        // A finger on a node keeps the graph awake. Everything the drag disturbs has to be able to
        // answer it, and a graph that had already cooled would take the shove and hold the dent.
        if state.held != nil { next.alpha = max(state.alpha, dragAlpha) }

        for index in 0..<count {
            // The held node is where the finger says it is. It still pushed and pulled everything
            // else above — a node you drag drags its neighbours — it simply does not answer to
            // them, and it carries no velocity to fling itself away with when released.
            guard index != state.held else {
                next.nodes[index].velocity = .zero
                continue
            }

            forces[index] -= next.nodes[index].position * centering

            // Semi-implicit Euler, with the forces annealed and the velocity decayed each step.
            // Not velocity Verlet, and the difference is the point: Verlet's virtue is that it
            // *conserves* energy, and a layout that conserves energy is a layout that never stops
            // moving. This is a relaxation, not an orbit. It has to lose energy to arrive
            // anywhere — so it loses it twice, to the damping and to the cooling.
            var velocity = (next.nodes[index].velocity + forces[index] * next.alpha * dt) * damping

            let speed = simd_length(velocity)
            if speed > maximumSpeed { velocity *= maximumSpeed / speed }

            next.nodes[index].velocity = velocity
            next.nodes[index].position += velocity * dt
        }

        next.alpha -= next.alpha * alphaDecay

        return next
    }

    /// Real time in, whole fixed steps out.
    ///
    /// This is the only place the wall clock and the simulation meet, and it is why a dropped
    /// frame costs the layout nothing: the elapsed time buys as many `timestep`s as it can afford,
    /// the remainder is carried, and anything past `maximumStepsPerFrame` is written off rather
    /// than repaid in one lurch.
    public static func advance(
        _ state: GraphState,
        by elapsed: Double,
        carrying remainder: inout Double
    ) -> GraphState {
        guard !state.isSettled else {
            remainder = 0
            return state
        }

        var next = state
        remainder += elapsed

        var steps = 0
        while remainder >= timestep, steps < maximumStepsPerFrame {
            next = step(next)
            remainder -= timestep
            steps += 1
        }

        // Owed more than we will ever pay back. Forget it: the user did not see those frames and
        // is owed nothing for them.
        if remainder >= timestep { remainder = 0 }

        return next
    }
}

private extension Double {
    var cbrt: Double { Foundation.cbrt(self) }
}

/// Which space the picture lives in. The simulation itself never knows: a planar seed keeps every
/// force in the plane, so the dimension is decided here, once, and the stepping is one code path.
public enum GraphDimension: Sendable {
    case planar
    case spatial
}

extension GraphState {
    /// Where the nodes start.
    ///
    /// Deterministic, and it has to be: seed a force-directed layout from a random scatter and the
    /// same mind draws a different picture every time it is opened — which would also make every
    /// assertion in the test suite a coin toss. So the nodes are placed on a phyllotactic spiral
    /// (the golden angle — the one sunflowers use), which is the cheapest way to get points that
    /// are *evenly spread and nowhere coincident* without asking for a random number. The forces
    /// take it from there. Spatially, the same idea one dimension up: a Fibonacci lattice through
    /// the ball — ∛ of the index for even *volume*, where the disc took √ for even area.
    public init(_ graph: Graph, dimension: GraphDimension = .planar) {
        let index = Dictionary(
            uniqueKeysWithValues: graph.nodes.enumerated().map { ($0.element.id, $0.offset) }
        )

        // Started at the size it is going to end up. An unconnected node comes to rest where the
        // shove out balances the pull in, which is `∛((n-1) · repulsion / centering)` — so that is
        // where the nodes are put, and the forces spend their heat *arranging* the graph rather than
        // inflating it.
        //
        // This is not a nicety. The forces are annealed, so they go cold on a schedule whether or
        // not the layout has finished growing — seeded too small, the graph froze at a third of its
        // proper size, a blob in the middle of an empty screen. The starting scale is part of the
        // physics, not a decoration on it.
        let count = Double(max(graph.nodes.count - 1, 1))
        let extent = (count * GraphSimulation.repulsion / GraphSimulation.centering).cbrt

        let goldenAngle = .pi * (3 - 5.0.squareRoot())
        nodes = graph.nodes.enumerated().map { offset, card in
            let angle = Double(offset) * goldenAngle
            switch dimension {
            case .planar:
                // √ of the index, so the nodes fill the *disc* evenly instead of crowding its rim —
                // the golden angle is what keeps them off each other's toes while they do (it is the
                // one sunflowers use, and it is here because it is the cheapest way to get points
                // that are evenly spread and nowhere coincident without asking for a random number).
                // z is zero, and because every force is then in-plane, zero it stays.
                let radius = extent * (Double(offset) / count).squareRoot()
                return Node(id: card.id, position: SIMD3(cos(angle) * radius, sin(angle) * radius, 0))
            case .spatial:
                // The Fibonacci lattice: latitudes marched evenly down the sphere, longitudes a
                // golden angle apart, and ∛ of the index so the *ball* fills evenly the way the
                // disc did. Off the plane from the first frame — a volume seeded flat would stay
                // flat, exactly the property the planar case is built on.
                let fraction = (Double(offset) + 0.5) / (count + 1)
                let pole = 1 - 2 * fraction
                let ring = (1 - pole * pole).squareRoot()
                let radius = extent * fraction.cbrt
                return Node(
                    id: card.id,
                    position: SIMD3(cos(angle) * ring, sin(angle) * ring, pole) * radius
                )
            }
        }

        links = graph.edges.compactMap { edge in
            guard let a = index[edge.a], let b = index[edge.b], a != b else { return nil }
            return Link(a: a, b: b, weight: edge.weight)
        }

        held = nil
    }
}
