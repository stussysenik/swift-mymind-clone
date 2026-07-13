import Foundation
import Nuke

extension ImagePipeline {
    /// The one pipeline every card image goes through.
    ///
    /// Nuke's aggressive `DataCache` rather than the default `URLCache`: the corpus is a few
    /// thousand images the user scrolls past again and again, and an HTTP cache that
    /// revalidates on every appearance would put a network round trip in front of pixels we
    /// already hold on disk.
    static let mymind = ImagePipeline(configuration: .withDataCache(name: "com.senik.mymind.images"))
}

/// What the feed asks the pipeline for. A free function rather than a method on the view,
/// because the tile and the prefetcher must ask for *the same thing* — see below.
enum CardImageRequest {
    /// A request for exactly the pixels the cell will show.
    ///
    /// `ThumbnailOptions` downsamples at *decode* time (`CGImageSourceCreateThumbnailAtIndex`)
    /// instead of decoding a full-size image and shrinking it after, so a 4000px hero never
    /// exists in memory at 4000px. On a wall of these that is the difference between a feed
    /// that scrolls and one that gets jettisoned by the OS.
    ///
    /// The pixel size is part of Nuke's cache key. That is why width and scale are threaded
    /// through instead of read from the environment at each call site: a tile and the
    /// prefetch that ran ahead of it must produce the *same* key, or the prefetch was a
    /// download the user paid for and nobody used.
    static func make(_ url: URL, width: CGFloat, scale: CGFloat) -> ImageRequest {
        ImageRequest(
            url: url,
            userInfo: [.thumbnailKey: ImageRequest.ThumbnailOptions(maxPixelSize: Float(width * scale))]
        )
    }
}

/// Loads the images just past the scroll frontier, and — the half that actually matters —
/// stops loading the ones behind it.
///
/// Nuke runs prefetches at `.low` priority, so a tile that has become visible always
/// outranks speculation about one that might. Without the cancelling half, a flick through
/// a 3k corpus queues up hundreds of images nobody will ever see, ahead of the handful
/// under the user's thumb.
@MainActor
final class CardImagePrefetcher {
    /// How far ahead of the frontier we speculate. Deliberately small: the cost of guessing
    /// wrong is bandwidth on a cellular connection, and `LazyVStack` already builds a little
    /// past the viewport on its own.
    nonisolated static let lookahead = 8

    private let prefetcher = ImagePrefetcher(pipeline: .mymind)

    /// The URLs we are currently speculating on, per column. Kept per column because the two
    /// columns hold different cards at the same scroll offset, and a single shared window
    /// would have each one cancelling the other's frontier.
    private var speculating: [Int: Set<URL>] = [:]

    /// What is worth having in memory when the frontier of a column sits at `index`: the
    /// images of the cards immediately ahead of it, and nothing else.
    ///
    /// Pure, and separated from the pipeline calls below, because this is the half that can
    /// be wrong — the half that decides whether the user pays for bytes they will see.
    nonisolated static func window(from index: Int, in cards: [Card], lookahead: Int = lookahead) -> Set<URL> {
        guard cards.indices.contains(index) else { return [] }
        let ahead = cards[index..<min(index + lookahead, cards.count)]
        // A card whose image we already passed is not worth a byte; a card with no image is
        // not worth a request at all.
        return Set(ahead.compactMap(\.imageURL))
    }

    /// A tile appeared: the frontier of `column` is now `index`.
    func frontier(_ index: Int, of column: Int, in cards: [Card], width: CGFloat, scale: CGFloat) {
        let wanted = Self.window(from: index, in: cards)
        let current = speculating[column] ?? []
        guard wanted != current else { return }

        prefetcher.stopPrefetching(with: current.subtracting(wanted).map { request($0, width, scale) })
        prefetcher.startPrefetching(with: wanted.subtracting(current).map { request($0, width, scale) })
        speculating[column] = wanted
    }

    /// The feed left the screen, or swapped shelves under us. Nothing we were speculating on
    /// is worth a byte now.
    func stop() {
        prefetcher.stopPrefetching()
        speculating.removeAll()
    }

    private func request(_ url: URL, _ width: CGFloat, _ scale: CGFloat) -> ImageRequest {
        CardImageRequest.make(url, width: width, scale: scale)
    }
}
