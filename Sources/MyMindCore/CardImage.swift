import Nuke
import NukeUI
import SwiftUI

/// A card's media, in the shape the media actually is.
///
/// The contract carries no dimensions, so the first sight of a card is the first chance to
/// learn its true shape. `MediaMemory` learns it there and keeps it, which is what lets every
/// later render — this launch and every one after — lay the card out correctly *before* a byte
/// of it is drawn. Only a card we have genuinely never seen is ever a guess, and it corrects
/// itself once, quietly, in the one place a correction is honest: the first time.
///
/// Nothing is cropped. What the tile shows is the media's real proportions, because on a wall
/// of saved things the proportions are part of the thing.
struct CardImage: View {
    let card: Card
    let url: URL
    let width: CGFloat

    @Environment(\.displayScale) private var scale
    @Environment(MediaMemory.self) private var memory

    private var brief: MediaBrief? { memory[card.id] }

    var body: some View {
        LazyImage(request: CardImageRequest.make(url, width: width, scale: scale)) { state in
            if let image = state.image {
                image.resizable().scaledToFill()
            } else if state.error != nil {
                // A shimmer that never ends is a lie: it says *loading* about something already
                // dead. Links rot, and a card outlives the picture it was saved with.
                Missing(kind: card.kind)
            } else if let thumbnail = brief?.image {
                // We have seen this before, so we do not show a grey box: we show what it looked
                // like, blurred, until it looks like itself again.
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 12, opaque: true)
                    .transition(.opacity)
            } else {
                Shimmer(width: width)
            }
        }
        .pipeline(.mymind)
        .onCompletion { result in
            guard let response = try? result.get(), let bitmap = bitmap(of: response.image) else { return }
            memory.remember(card.id, image: bitmap)
        }
        // Fade rather than snap: the blur *becomes* the photograph, and a hard cut there reads
        // as a flicker on a wall where a dozen of these resolve at once.
        .motion(Motion.fade, value: brief)
        .frame(width: width, height: width * memory.aspect(of: card))
        .clipped()
    }
}

/// The media is gone, and the card is still here.
private struct Missing: View {
    let kind: Card.Kind

    @Environment(\.theme) private var theme

    var body: some View {
        Rectangle()
            .fill(theme.surface)
            .overlay {
                // The symbol of the kind, in the colour of the kind. A medium that has rotted away
                // still leaves the app knowing what sort of thing used to be there, and that is the
                // most a placeholder can honestly say.
                Image(systemName: kind.symbol)
                    .font(.title2)
                    .foregroundStyle(theme.accent(for: kind).opacity(0.55))
            }
    }
}

/// What a card shows the very first time, having never seen its media.
///
/// A sweep rather than a static grey block: it says *loading*, where grey says *empty*, and the
/// difference is the whole reason a slow connection doesn't read as a broken app. A card only
/// ever sees this once — after that there is a thumbnail to show instead.
struct Shimmer: View {
    let width: CGFloat

    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweeping = false

    var body: some View {
        Rectangle()
            .fill(theme.surface)
            .overlay {
                // Reduce Motion means *no motion*, not slower motion. The plain fill still
                // reserves the space and still reads as pending; it just doesn't move.
                if !reduceMotion {
                    // The band is drawn in the *text* colour, not in white, and that is the theme
                    // making a decision the old hardcode could not. A white sweep is invisible on a
                    // white surface — the same thing the additive composite taught us in D24 — and a
                    // theme is free to author a pale surface. The one colour guaranteed to be seen
                    // against this surface is the colour the contrast guard already measures against
                    // it: the text. So the sweep is a low-opacity band of it, which darkens a light
                    // theme's card and lightens a dark one's without either being a special case.
                    LinearGradient(
                        colors: [.clear, theme.textPrimary.opacity(0.14), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .rotationEffect(.degrees(18))
                    .offset(x: sweeping ? width * 1.6 : -width * 1.6)
                }
            }
            .clipped()
            .task {
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) {
                    sweeping = true
                }
            }
    }
}

/// Nuke hands back the platform's image type; the memory keeps `CGImage`, the one currency both
/// platforms and ImageIO agree on.
func bitmap(of image: PlatformImage) -> CGImage? {
    #if canImport(UIKit)
        image.cgImage
    #else
        image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    #endif
}
