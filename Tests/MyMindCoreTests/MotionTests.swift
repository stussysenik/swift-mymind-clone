import Testing

@testable import MyMindCore

/// The one part of the craft pass that is a fact rather than a taste: what happens to the speed a
/// gesture was carrying when the finger lifts.
///
/// A spring is told its starting velocity in fractions of the remaining journey per second, which is
/// not the unit any gesture reports — so there is an arithmetic between them, and it is arithmetic
/// that gets the *sign* wrong in the obvious implementation. Everything else in §8 is a spring
/// constant nobody can assert; this is the piece that can be.
@Suite("Motion")
struct MotionTests {
    @Test("A medium still falling when it is released keeps falling for a moment")
    func awayFromHome() {
        // Dragged 100pt down, still moving down at 800 pt/s, and the spring's target is home (0).
        // The velocity is *away* from where the spring is pulling, so it is handed in negative — a
        // thing let go of mid-fall keeps going before it comes back, which is what a hand expects.
        #expect(Motion.initialVelocity(800, from: 100, to: 0) < 0)
    }

    @Test("A medium already on its way back arrives sooner")
    func towardHome() {
        // Dragged down, but the finger was already returning it when it lifted: the spring inherits
        // that and does not have to start the journey from a standstill.
        #expect(Motion.initialVelocity(-800, from: 100, to: 0) > 0)
    }

    @Test("The speed is measured against the journey, not in points")
    func normalised() {
        // 400 pt/s across 100pt is four journeys a second, whichever way the journey runs — the
        // number a spring is asking for, rather than the one the gesture happens to report.
        #expect(Motion.initialVelocity(-400, from: 100, to: 0) == 4)
        #expect(Motion.initialVelocity(400, from: -100, to: 0) == 4)
    }

    @Test("A journey of no distance has no velocity to hand on")
    func degenerate() {
        // Released exactly where the spring was going to put it. Dividing by that distance hands the
        // spring an infinity, and a spring given an infinity draws nothing at all — so it is zero,
        // and the thing simply stays where it already is.
        #expect(Motion.initialVelocity(800, from: 0, to: 0) == 0)
        #expect(Motion.initialVelocity(.infinity, from: 100, to: 0) == 0)
    }
}
