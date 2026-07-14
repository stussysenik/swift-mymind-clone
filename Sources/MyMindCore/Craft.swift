import SwiftUI

/// The two GPU surfaces in the app, and the reasons they exist.
///
/// Both are about the same thing: something is *happening*, and the surface it is happening to says
/// so by being alive. A card the backend is still reading has a moving ground; a graph still finding
/// its shape has a moving ground. When the work finishes, the motion stops — which is the only thing
/// that makes the motion mean anything. A shimmer that never ends is a decoration; a shimmer that
/// ends is a status.
///
/// Neither is a shader for the sake of one. The mesh is a `MeshGradient` because a bloom that drifts
/// between four soft centres is what a mesh *is*, and hand-rolling it out of stacked gradients would
/// be more code for less. The substrate is a `colorEffect` — the cheapest of the three shader kinds
/// — because it reads no neighbouring pixels; escalating to `layerEffect` for an effect that never
/// samples its neighbours would buy nothing but a bigger bill.

// MARK: - The card being read

/// The surface of a card.
///
/// Flat, unless the backend is still reading it — then it is an animated mesh gradient, blooming in
/// the card's own accent. That is a claim about the *server*, so it stops when the server stops: the
/// mesh cross-fades away the instant enrichment lands, and what is left is the card.
///
/// The mesh is on the surface rather than on the media placeholder, and that is the design (spec
/// `visual-craft`, and the frame budget behind it). A wall of loading images is dozens of cells at
/// once — a shader apiece there is a bet paid on every scroll, and what it buys over the cheap sweep
/// in `Shimmer` is nothing anyone can see. Cards being enriched are the handful the user just saved.
struct CardSurface: View {
    /// Whether something is still being done to this card.
    let working: Bool

    /// The colour the bloom is made of: the accent of *this kind of card* in the active theme. It
    /// has no default, and that is deliberate — a call site that forgot to pass one would otherwise
    /// go on quietly painting the old hardcoded palette, and "no surface stays on a stale palette"
    /// would be a thing we hoped rather than a thing the compiler checks.
    let accent: Color

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Rectangle().fill(theme.surface)

            if working {
                // Reduce Motion means *no motion*, not slow motion: the mesh is still there, and it
                // still says the card is being read — it simply holds still while it says it.
                TimelineView(.animation(paused: reduceMotion)) { timeline in
                    Bloom(accent: accent, phase: reduceMotion ? 0 : timeline.date.phase)
                }
                .transition(.opacity)
            }
        }
        .motion(Motion.fade, value: working)
    }
}

/// Four soft centres of light, drifting.
///
/// A 3×3 mesh: the corners are pinned to the card's corners, so the bloom never separates from the
/// surface it belongs to, and the five points between them wander. What moves is the *geometry* of
/// the gradient rather than a gradient sliding across a mask — which is why it reads as something
/// turning over inside the card instead of a highlight passing over it.
private struct Bloom: View {
    let accent: Color
    let phase: Double

    var body: some View {
        MeshGradient(width: 3, height: 3, points: points, colors: colors)
    }

    /// Each wandering point gets its own frequency and its own offset, so the mesh never returns to
    /// a pose it has held before — a loop the eye can learn is a loop the eye starts watching.
    private var points: [SIMD2<Float>] {
        func drift(_ seed: Double, _ rate: Double) -> Float {
            Float(sin(phase * rate + seed) * 0.09)
        }

        return [
            SIMD2(0, 0), SIMD2(0.5 + drift(0.0, 0.7), 0), SIMD2(1, 0),
            SIMD2(0, 0.5 + drift(1.3, 0.9)),
            SIMD2(0.5 + drift(2.1, 1.1), 0.5 + drift(3.7, 0.8)),
            SIMD2(1, 0.5 + drift(4.4, 1.0)),
            SIMD2(0, 1), SIMD2(0.5 + drift(5.2, 0.6), 1), SIMD2(1, 1)
        ]
    }

    /// Clear at the corners, accent in the middle — so the bloom is light *added* to the card's own
    /// surface rather than a coloured rectangle laid over it, and the card still looks like the
    /// cards around it. The opacities are low on purpose: text is read on top of this.
    private var colors: [Color] {
        [
            accent.opacity(0.05), accent.opacity(0.22), accent.opacity(0.05),
            accent.opacity(0.20), accent.opacity(0.34), accent.opacity(0.18),
            accent.opacity(0.05), accent.opacity(0.16), accent.opacity(0.05)
        ]
    }
}

// MARK: - The mind finding its shape

/// The ground the graph is drawn on.
///
/// Its agitation is the simulation's own annealing temperature (`alpha`) — so the ground moves while
/// the layout is searching, goes still when the forces cool, and stirs again under a node the user
/// picks up, because picking one up is what reheats the simulation. The picture and the physics are
/// one fact told twice, which is the difference between a background that means something and a
/// background that is merely animated.
///
/// The caller drives it from the graph's existing `TimelineView` — the one that already pauses when
/// the layout settles. So a mind at rest costs no frames.
struct Substrate: View {
    let size: CGSize
    /// Seconds since this graph was opened — not since 2001. A `float` in Metal has about seven
    /// digits, and an absolute timestamp spends every one of them before the shader sees a decimal
    /// point: the field would quantise into visible steps.
    let elapsed: TimeInterval
    /// How hot the layout still is: 1 while it is searching, ~0 once the forces have cooled.
    let heat: Double
    /// The colour the field mixes toward — the active theme's accent. No default, for the reason
    /// `CardSurface.accent` has none.
    let accent: Color

    @Environment(\.theme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.background)
            .colorEffect(
                ShaderLibrary.default.substrate(
                    .float2(size),
                    .float(elapsed),
                    .float(heat),
                    .color(accent)
                )
            )
    }
}

extension Date {
    /// A clock the shaders and the mesh can both use, small enough to keep its precision.
    var phase: Double { timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) }
}
