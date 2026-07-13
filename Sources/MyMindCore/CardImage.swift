import NukeUI
import SwiftUI

/// A card's image, at exactly the size the tile shows it.
///
/// The height is reserved from the column width and never from the image, because the
/// contract does not tell us the image's dimensions — so we cannot know its aspect until
/// the bytes land. Sizing the tile to the pixels *after* they arrive would reflow the
/// column and shove every card below it down the screen, which is precisely the promise
/// `Masonry` makes and keeps. The image fills that reserved box and is cropped: a card
/// that shifts under your thumb is a worse lie than a photo with its edges trimmed.
struct CardImage: View {
    let url: URL
    let width: CGFloat
    /// Shown when the image cannot be had. A card is still a card without its picture.
    let kind: Card.Kind

    @Environment(\.displayScale) private var scale

    var body: some View {
        LazyImage(request: CardImageRequest.make(url, width: width, scale: scale)) { state in
            if let image = state.image {
                image.resizable().scaledToFill()
            } else if state.error != nil {
                // A shimmer that never ends is a lie: it says *loading* about something that
                // has already failed. The web rots, and a saved card outlives the image it
                // was saved with — so this is a state the feed will really be in, and it
                // says the true thing instead.
                Missing(kind: kind)
            } else {
                Shimmer(width: width)
            }
        }
        .pipeline(.mymind)
        .frame(width: width, height: width * CardMetrics.imageAspect)
        .clipped()
    }
}

/// The image is gone, and the card is still here.
private struct Missing: View {
    let kind: Card.Kind

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: kind.symbol)
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
    }
}

/// What the tile shows while the pixels are in flight.
///
/// A sweep across the placeholder rather than a static grey block: it says *loading*, where
/// grey says *empty*, and the difference is the whole reason the feed doesn't read as broken
/// on a slow connection. It is honest about which of those two it is, and it stops the
/// moment there is something real to show.
struct Shimmer: View {
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweeping = false

    var body: some View {
        Rectangle()
            .fill(.quaternary)
            .overlay {
                // Reduce Motion means *no motion*, not slower motion. The plain fill still
                // reserves the space and still reads as pending; it just doesn't move.
                if !reduceMotion {
                    LinearGradient(
                        colors: [.clear, .white.opacity(0.22), .clear],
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
