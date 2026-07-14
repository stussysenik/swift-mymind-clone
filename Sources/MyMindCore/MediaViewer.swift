import Nuke
import NukeUI
import SwiftUI

/// A medium, examined.
///
/// The tile is a thumbnail of a thing; this is the thing. It opens at full resolution, takes a
/// pinch down to the real pixels, and is dismissed by throwing it back where it came from — the
/// medium is the object under the finger the whole time, never a screen that replaced it.
struct MediaViewer: View {
    let card: Card
    let url: URL
    /// The width the tile decoded this medium at — the key to the very image already on screen.
    let cellWidth: CGFloat
    /// The namespace the tile registered itself in, so the medium grows out of *its own tile*.
    let namespace: Namespace.ID
    let dismiss: () -> Void

    @Environment(MediaMemory.self) private var memory
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Live pinch, and what it settled on. Two values rather than one because a gesture in
    /// flight must not destroy what it started from — that is what makes it cancellable.
    @State private var zoom = 1.0
    @State private var settledZoom = 1.0

    /// Where the medium has been panned to, and where the pan started.
    @State private var pan = CGSize.zero
    @State private var settledPan = CGSize.zero

    /// The throw-away drag. Separate from `pan` because they mean different things: one moves the
    /// medium *within* the viewer, the other moves the viewer out of existence.
    @State private var toss = CGSize.zero

    private static let maximumZoom = 6.0
    private static let restingZoom = 2.5

    /// How far along the dismissal is, 0 to 1. The backdrop reads this, so the world fades in
    /// exact proportion to the gesture — the user is doing the dismissing, not watching it.
    private var dismissal: Double {
        min(abs(toss.height) / 240, 1)
    }

    private var zoomedIn: Bool { settledZoom > 1.01 }

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - dismissal * 0.8)
                .ignoresSafeArea()

            medium
                .scaleEffect(zoom * (1 - dismissal * 0.2))
                .offset(x: pan.width + toss.width, y: pan.height + toss.height)
                .gesture(pinch)
                .simultaneousGesture(drag)
                .gesture(doubleTap)
                .accessibilityIdentifier(AccessibilityID.mediaViewer)

            closeButton
        }
        .grownFromItsTile(card.id, in: namespace)
    }

    /// The medium itself.
    ///
    /// The base layer is the very image the tile is showing — pulled straight out of the memory
    /// cache, so it is on screen in the first frame and the zoom transition has something real to
    /// grow. The full-resolution decode lands on top of it when it lands. There is no moment where
    /// the user is looking at nothing.
    private var medium: some View {
        LazyImage(request: ImageRequest(url: url)) { state in
            if let image = state.image {
                image.resizable().scaledToFit()
            } else if let cached = cellImage {
                Image(decorative: cached, scale: displayScale).resizable().scaledToFit()
            } else if let thumbnail = memory[card.id]?.image {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFit().blur(radius: 20)
            } else {
                ProgressView().tint(.white)
            }
        }
        .pipeline(.mymind)
    }

    /// The downsampled image the feed already decoded for this card, if it is still in memory.
    ///
    /// It asks the cache the *same question the tile asked* — same URL, same pixel size, same key
    /// — which is the only way the answer is the image the user is currently looking at. A miss
    /// costs nothing: the remembered thumbnail is underneath it.
    private var cellImage: CGImage? {
        let request = CardImageRequest.make(url, width: cellWidth, scale: displayScale)
        guard let cached = ImagePipeline.mymind.cache[request] else { return nil }
        return bitmap(of: cached.image)
    }

    /// Reduce Motion means the medium arrives where it is going without travelling there.
    private func settle(_ animation: Animation) -> Animation? {
        reduceMotion ? nil : animation
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Spacer()
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .padding(12)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier(AccessibilityID.mediaViewerClose)
                .padding()
            }
            Spacer()
        }
        .opacity(1 - dismissal)
    }

    // MARK: Gestures

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoom = settledZoom * value.magnification
            }
            .onEnded { value in
                // Below 1 the medium is smaller than its own frame, which is not a thing anyone
                // means to do — it springs back. Above the ceiling it stops, so a wild pinch
                // cannot lose the medium off the edge of the world.
                let resting = settledZoom, released = zoom
                settledZoom = min(max(resting * value.magnification, 1), Self.maximumZoom)

                // The pinch was still opening when the fingers left it. `magnification` is a ratio,
                // so its velocity is a ratio per second — the *zoom's* velocity is that scaled by
                // what the medium was resting at when the pinch began.
                let velocity = resting * value.velocity

                withAnimation(settle(Motion.handoff(velocity: velocity, from: released, to: settledZoom))) {
                    zoom = settledZoom
                    if !zoomedIn { pan = .zero; settledPan = .zero }
                }
            }
    }

    /// One drag gesture, two meanings — and which one it has depends on whether there is anything
    /// to pan. Zoomed in, the finger moves the medium; zoomed out, there is nowhere to move it, so
    /// the finger is throwing it away.
    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                if zoomedIn {
                    pan = CGSize(
                        width: settledPan.width + value.translation.width,
                        height: settledPan.height + value.translation.height
                    )
                } else {
                    // Rubber-banded sideways: the medium follows the finger down freely, but
                    // resists being dragged off-axis, which is how it stays legible as *dismissal*
                    // rather than as some other gesture that hasn't been invented.
                    toss = CGSize(width: value.translation.width * 0.35, height: value.translation.height)
                }
            }
            .onEnded { value in
                if zoomedIn {
                    settledPan = pan
                    return
                }

                // The velocity of the throw is handed in, not inferred from where the finger
                // stopped: a short fast flick means *go*, and a long slow drag that ran out of
                // patience means *stay*.
                let velocity = value.velocity.height
                let thrown = value.translation.height > 140 || velocity > 700

                if thrown {
                    dismiss()
                } else {
                    // Not thrown hard enough — so it comes home, still carrying the speed it was
                    // let go at. A medium released mid-fall keeps falling for a moment before the
                    // spring wins, which is what a hand expects of anything it lets go of.
                    let home = Motion.handoff(velocity: velocity, from: toss.height, to: 0)
                    withAnimation(settle(home)) { toss = .zero }
                }
            }
    }

    private var doubleTap: some Gesture {
        TapGesture(count: 2).onEnded {
            // No finger was driving this one — a tap has no velocity to hand on.
            withAnimation(settle(Motion.settle)) {
                if zoomedIn {
                    settledZoom = 1
                    pan = .zero
                    settledPan = .zero
                } else {
                    settledZoom = Self.restingZoom
                }
                zoom = settledZoom
            }
        }
    }
}

/// The two places the viewer touches UIKit-only SwiftUI.
///
/// The package builds for macOS as well, so that `swift test` runs the reducers and the pure
/// functions without a simulator. The zoom transition and the full-screen presentation are iOS
/// surfaces; on macOS they are simply absent, and nothing that is tested depends on them.
extension View {
    @ViewBuilder
    func grownFromItsTile(_ id: String, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
            navigationTransition(.zoom(sourceID: id, in: namespace)).statusBarHidden()
        #else
            self
        #endif
    }

    @ViewBuilder
    func examining<Item: Identifiable, Content: View>(
        _ item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(iOS)
            fullScreenCover(item: item, content: content)
        #else
            self
        #endif
    }
}
