import Foundation
import Testing
import simd

@testable import MyMindCore

/// The two properties the spec asks for — determinism and convergence — plus the two that make
/// them worth having: it cannot produce a `nan`, and it is fast enough to be run at all.
///
/// This is the artifact D5 is about. It is a pure function, so it can be *proved* here rather than
/// eyeballed on a device.
@Suite("Graph simulation")
struct GraphSimulationTests {
    /// A corpus with real structure: two clusters that share a rare tag within themselves and a
    /// worthless one across everything — which is exactly the shape of a real mind, and of the
    /// seeded one.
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

    private func settle(_ state: GraphState, steps: Int = 400) -> GraphState {
        (0..<steps).reduce(state) { current, _ in GraphSimulation.step(current) }
    }

    /// The step this graph first came to rest on, or `nil` if it never did.
    private func restingStep(_ state: GraphState, within limit: Int = 900) -> Int? {
        var current = state
        for step in 0..<limit {
            if current.isSettled { return step }
            current = GraphSimulation.step(current)
        }
        return nil
    }

    @Test("the same state and the same dt produce the same state, always")
    func stepIsDeterministic() {
        let start = GraphState(fixture())

        // Not "close enough" — identical. It is a pure function of floats with no clock and no
        // randomness in it, so the only honest assertion is equality.
        #expect(GraphSimulation.step(start) == GraphSimulation.step(start))
        #expect(settle(start, steps: 120) == settle(start, steps: 120))
    }

    @Test("the same mind draws the same picture on every launch")
    func layoutIsReproducible() {
        // The initial placement is a spiral, not a scatter. If it were seeded from a random number
        // the graph would settle somewhere new every time it was opened — and no assertion in this
        // file could exist.
        #expect(GraphState(fixture()) == GraphState(fixture()))
        #expect(settle(GraphState(fixture())) == settle(GraphState(fixture())))
    }

    @Test("the graph settles, and it settles within a number known in advance")
    func convergesWithinItsBound() {
        var state = GraphState(fixture())
        #expect(!state.isSettled)

        // Not "it converged when we ran it" — *it cannot fail to*, and here is the step by which.
        // The forces are annealed, so they are cold after `coolingSteps` whatever shape the graph
        // is, and the speed left over bleeds away geometrically once they are: a bound rather than
        // an observation. Measured without the annealing, this same fixture wandered through a
        // saddle and was still visibly drifting 1,600 steps in.
        let resting = try! #require(restingStep(state))
        #expect(resting <= GraphSimulation.settlingBound)

        state = settle(state)
        #expect(state.isSettled)
        #expect(state.kineticEnergy < GraphSimulation.restEnergy)

        // And it stays settled. A layout that converges and then wanders off again has not
        // converged, it has paused.
        #expect(settle(state, steps: 200).isSettled)
    }

    @Test("the bound holds whatever the graph is")
    func everyGraphSettlesWithinTheBound() {
        // The shape of the corpus cannot change *whether* the picture stops moving, nor push it
        // past the step by which it must — which is the point of cooling the forces on a schedule
        // rather than waiting for the physics to exhaust itself. A mind with nothing connected in
        // it and a mind that is all clusters both come to rest inside the same bound.
        let unconnected = Graph.of((0..<21).map { Card(id: "n\($0)", kind: .note, tags: ["fixture"]) })
        #expect(unconnected.isUnconnected)

        for graph in [unconnected, fixture(clusters: 6, each: 5), fixture(clusters: 1, each: 2)] {
            let resting = try! #require(restingStep(GraphState(graph)))
            #expect(resting <= GraphSimulation.settlingBound)
        }
    }

    @Test("picking a node up wakes a graph that had gone to sleep")
    func draggingReheats() {
        let settled = settle(GraphState(fixture()))
        #expect(settled.isSettled)

        var grabbed = settled
        grabbed.held = 0

        // A cold graph would take the shove and hold the dent. The neighbours have to be able to
        // answer a drag, so a finger on a node puts the heat back in — and then the same step
        // cools it, like every other, which is why this is a shade under the heat it was given.
        let stepped = GraphSimulation.step(grabbed)
        #expect(stepped.alpha == GraphSimulation.dragAlpha * (1 - GraphSimulation.alphaDecay))
        #expect(!stepped.isSettled)

        // And it cools back down once let go, rather than staying warm forever.
        var released = stepped
        released.held = nil
        #expect(restingStep(released) != nil)
    }

    @Test("what is connected ends up together")
    func connectedNodesFinishCloserThanUnconnectedOnes() {
        // Convergence to *a* fixed point is not enough — it has to be the right one. Cards sharing
        // a rare tag must settle nearer each other than cards sharing only the worthless one, or
        // the picture is a lie regardless of how still it is.
        let settled = settle(GraphState(fixture(clusters: 3, each: 4)))
        let position = Dictionary(
            uniqueKeysWithValues: settled.nodes.map { ($0.id, $0.position) }
        )

        func distance(_ a: String, _ b: String) -> Double {
            simd_distance(position[a]!, position[b]!)
        }

        // Two cards of the same cluster, against two cards from different ones.
        let together = distance("c0-0", "c0-1")
        let apart = distance("c0-0", "c1-0")

        #expect(together < apart)
    }

    @Test("nodes on top of each other separate instead of becoming nan")
    func coincidentNodesDoNotExplode() {
        // The one way a force-directed layout dies: a zero distance, a division by it, and a
        // picture full of `nan` that never comes back. The nodes are pushed apart along a
        // direction derived from their indices — deterministic, so the function stays pure.
        var state = GraphState(Graph.of([
            Card(id: "a", kind: .note, tags: ["x"]),
            Card(id: "b", kind: .note, tags: ["x"]),
            Card(id: "c", kind: .note, tags: ["x"])
        ]))
        for index in state.nodes.indices { state.nodes[index].position = .zero }

        state = settle(state)

        #expect(state.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })
        #expect(state.isSettled)
        // They did not merely survive — they actually separated.
        #expect(simd_distance(state.nodes[0].position, state.nodes[1].position) > 1)
    }

    @Test("a held node is moved by the finger, never by the forces")
    func heldNodeIsTheUsersBusiness() {
        var state = GraphState(fixture())
        state.held = 0
        state.nodes[0].position = SIMD3(500, 500, 0)

        let stepped = GraphSimulation.step(state)

        // It stays exactly where the finger put it, and carries no velocity to fling itself away
        // with when it is let go.
        #expect(stepped.nodes[0].position == SIMD3(500, 500, 0))
        #expect(stepped.nodes[0].velocity == .zero)
        // But the graph felt it: everything else has been shoved by a node that is now across the
        // screen. Dragging a node drags its neighbours.
        #expect(stepped.nodes[1].velocity != .zero)
        // And a graph with a finger in it is not settled, however still it looks.
        #expect(!stepped.isSettled)
    }

    @Test("a dropped frame costs the layout nothing")
    func fixedStepsAbsorbAJitteryClock() {
        let start = GraphState(fixture())

        // Two frames of 1/60 and one frame of 2/60 buy the same two steps, because the simulation
        // is integrated at a fixed step and does not know what a frame is. A layout integrated
        // against the wall clock would settle differently on a 120 Hz iPad than on a 60 Hz phone.
        var remainder = 0.0
        var byFrames = GraphSimulation.advance(start, by: 1.0 / 60, carrying: &remainder)
        byFrames = GraphSimulation.advance(byFrames, by: 1.0 / 60, carrying: &remainder)

        var hitched = 0.0
        let byOneLongFrame = GraphSimulation.advance(start, by: 2.0 / 60, carrying: &hitched)

        #expect(byFrames == byOneLongFrame)

        // And a frame the system lost for a whole second is written off, not repaid in one lurch:
        // four steps, the ceiling, and no more.
        var stalled = 0.0
        let afterAStall = GraphSimulation.advance(start, by: 1.0, carrying: &stalled)
        #expect(afterAStall == settle(start, steps: GraphSimulation.maximumStepsPerFrame))
        #expect(stalled == 0)
    }

    @Test("a settled graph stops stepping")
    func settledGraphsCostNothing() {
        let settled = settle(GraphState(fixture()))
        var remainder = 0.0

        // Not an optimisation so much as a refusal to keep the GPU warm redrawing a still image.
        #expect(GraphSimulation.advance(settled, by: 1.0 / 60, carrying: &remainder) == settled)
        #expect(remainder == 0)
    }

    @Test("a planar seed stays planar — the 2D graph is the 3D simulation on a plane")
    func planarSeedNeverLeavesThePlane() {
        // The whole claim of the SIMD3 generalization: the dimension lives in the seeding, not the
        // stepping. Every force on a z-zero layout is in-plane — including the deterministic shove
        // that separates coincident nodes — so z is not *clamped* at zero, it *remains* zero, and
        // exactly, not approximately: no arithmetic in the step can manufacture a z from zeros.
        let settled = settle(GraphState(fixture()))
        #expect(settled.nodes.allSatisfy { $0.position.z == 0 && $0.velocity.z == 0 })
    }

    @Test("a spatial seed settles off the plane, deterministically, within the same bound")
    func spatialLayoutIsAsProvenAsThePlanarOne() {
        let start = GraphState(fixture(), dimension: .spatial)

        // Actually three-dimensional — a volume that settled onto a plane would be the 2D graph
        // wearing a camera it does not need.
        #expect(start.nodes.contains { $0.position.z != 0 })

        // Every property the planar case proves, unchanged by the third component: the same seed
        // draws the same picture, the annealing bound is dimension-blind, and nothing is nan.
        #expect(GraphState(fixture(), dimension: .spatial) == start)
        #expect(settle(start, steps: 120) == settle(start, steps: 120))

        let resting = try! #require(restingStep(start))
        #expect(resting <= GraphSimulation.settlingBound)

        let settled = settle(start)
        #expect(settled.nodes.contains { $0.position.z != 0 })
        #expect(settled.nodes.allSatisfy {
            $0.position.x.isFinite && $0.position.y.isFinite && $0.position.z.isFinite
        })
    }

    @Test("what is connected ends up together in three dimensions too")
    func connectedNodesFinishCloserInSpace() {
        let settled = settle(GraphState(fixture(clusters: 3, each: 4), dimension: .spatial))
        let position = Dictionary(
            uniqueKeysWithValues: settled.nodes.map { ($0.id, $0.position) }
        )
        #expect(
            simd_distance(position["c0-0"]!, position["c0-1"]!)
                < simd_distance(position["c0-0"]!, position["c1-0"]!)
        )
    }

    @Test("a graph the size of a real shelf steps inside a frame")
    func fastEnoughToActuallyRun() {
        // D5 says Barnes–Hut only when a measurement demands it. This is the measurement, and the
        // step is O(n²) — the obvious, boring solution — so the only question worth asking is where
        // that stops fitting in a frame.
        let graph = Graph.of((0..<500).map {
            Card(id: "n\($0)", kind: .note, tags: ["everything", "cluster-\($0 % 20)"])
        })
        var state = GraphState(graph)
        #expect(state.nodes.count == 500)

        let started = ContinuousClock.now
        for _ in 0..<10 { state = GraphSimulation.step(state) }
        let perStep = (ContinuousClock.now - started) / 10

        #expect(state.nodes.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite })

        // The timing is only asserted where it means anything. `swift test` builds `-Onone`, and an
        // unoptimised numeric kernel measured 36 ms here against the 0.49 ms the same code takes
        // when it is actually compiled — gating CI on that would be gating on a build nobody runs.
        //
        // Measured in release, on this machine: **0.49 ms** for 500 nodes (125k pairs) against a
        // 16 ms frame. Which also says exactly where this stops working, because the cost is
        // quadratic: ~2 ms at 1k cards, ~8 ms at 2k, and ~17 ms at 3k — *over* the frame budget on
        // the corpus the performance spec actually names. So the measurement D5 asked for has
        // come back, and it says a quadtree is owed at around two thousand cards (task 6.3). It is
        // not owed today, and building it today would be speculation with a data structure
        // attached.
        #if !DEBUG
        #expect(perStep < .milliseconds(2), "500 nodes stepped in \(perStep) — see task 6.3")
        #endif
    }
}
