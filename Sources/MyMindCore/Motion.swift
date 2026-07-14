import SwiftUI

/// How this app moves.
///
/// Every animation in the app is one of these, named for what it *is* rather than tuned where it
/// stands. Before this there were eight springs across five files, each with its own hand-picked
/// response and damping, which meant a press on a card and a press on a node moved differently for
/// no reason anyone had decided — the numbers had simply been typed on different days.
///
/// They are springs, and springs are the whole point: a spring is redirectable mid-flight. Retarget
/// one and SwiftUI carries the current velocity into the new animation, so a card grabbed while it
/// is still settling continues from where it is rather than jumping to where it was. A timing curve
/// cannot do that — it knows where it started and where it ends, and interrupting it is a cut. That
/// is why the fade below is a spring with no bounce and not an `easeOut`: the same interruptibility,
/// and no overshoot on an opacity, which would read as a flicker.
///
/// Written in the duration/bounce API rather than response/damping, because those are the two
/// questions a designer actually asks: how long, and how much does it overshoot.
///
/// Two animations in the app are deliberately *not* here, and they are the two that repeat forever:
/// the sweep across a loading medium, and the pulse on a card that is still being read. Neither is
/// a transition — nothing is travelling from one state to another — so there is no velocity to
/// carry and nothing to redirect. A spring that repeats forever is not a spring; it is a loop
/// wearing one.
enum Motion {
    /// A finger on the thing. Short, with life in it — the card is answering the touch.
    static let press = Animation.spring(duration: 0.25, bounce: 0.3)

    /// Something arrives, or leaves. The toast, the weave bar, the mark on a chosen card.
    static let reveal = Animation.spring(duration: 0.35, bounce: 0.15)

    /// A gesture handed back to physics. Prefer ``handoff(velocity:from:to:)`` — this is the
    /// spring for a settle that no finger was driving (a double tap, say).
    static let settle = Animation.spring(duration: 0.4, bounce: 0.2)

    /// The camera moving of its own accord — framing the graph. Slower, and it does not overshoot,
    /// because the world is not a thing that should bounce.
    static let survey = Animation.spring(duration: 0.5, bounce: 0.1)

    /// One thing becoming another: the blur becoming the photograph, the mesh becoming the card.
    /// No bounce — an opacity that overshoots is a flicker.
    static let fade = Animation.spring(duration: 0.3, bounce: 0)

    /// The spring a finger let go of.
    ///
    /// The gesture knows how fast the thing was moving when it was released, and that number dies
    /// on the floor unless it is handed to the spring that takes over. Without it, a fast flick and
    /// a slow drag released at the same place settle identically — the medium stops dead the instant
    /// the finger lifts and then eases back, which is precisely the "animation, not physics" tell.
    static func handoff(velocity: Double, from: Double, to: Double) -> Animation {
        .interpolatingSpring(duration: 0.4, bounce: 0.2, initialVelocity: initialVelocity(velocity, from: from, to: to))
    }

    /// A velocity in points (or zoom, or anything) per second, in the units a spring speaks:
    /// fractions of the journey per second, positive when the thing is already moving toward where
    /// it is going.
    ///
    /// A medium flicked *downward* while its spring pulls it back *up* therefore hands in a negative
    /// velocity, and keeps falling for a moment before it comes home. That is the same thing your
    /// hand does with a ball, and it is what the number is for.
    ///
    /// A journey of no distance has no velocity to speak of — dividing by it would hand the spring
    /// an infinity, and a spring given an infinity draws nothing.
    static func initialVelocity(_ velocity: Double, from: Double, to: Double) -> Double {
        let distance = to - from
        guard abs(distance) > 0.001, velocity.isFinite else { return 0 }
        return velocity / distance
    }
}

extension View {
    /// Animate on a change, honestly.
    ///
    /// Reduce Motion means *no motion*, not slow motion — the element arrives without travelling.
    /// Said once, here, rather than as a ternary at every call site that has to remember it (and,
    /// before this, as an `@Environment` read in every view that owned one).
    func motion<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(Moving(animation: animation, value: value))
    }
}

private struct Moving<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}
