import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What we remember about a card's media once we have seen it once.
///
/// Two facts, and they are the two the feed cannot get from the contract: how tall the media
/// really is, and roughly what it looks like.
struct MediaBrief: Codable, Equatable, Sendable {
    /// Height ÷ width of the original. The media's true shape — a portrait photo is portrait
    /// here, and the tile that shows it is portrait too.
    let aspect: Double
    /// A thumbnail small enough to be free and large enough to be recognisable, blurred on
    /// the way to the screen.
    let thumbnail: Data
}

/// The app's memory of media it has already decoded.
///
/// This is deliberately *not* ThumbHash. ThumbHash exists to be tiny over the wire — 25 bytes
/// a server sends so a client can paint a blur before the image downloads. Our contract has no
/// such field, so the hash would have to be computed here, from an image we have by then
/// already downloaded in full — which means its compactness, the entire reason it exists, buys
/// nothing that a small cached thumbnail doesn't. So: a small cached thumbnail, on platform
/// APIs, instead of a hand-rolled DCT. (The right home for a real hash is the enrichment step
/// on the backend, where it would cost one computation and serve every client before the first
/// byte of image. That is a contract change, and it is noted as one.)
///
/// The aspect is the half that matters most. Without it the feed must guess a height before the
/// pixels land, and a guess means either cropping the media to a shape it isn't, or reflowing
/// the column when the truth arrives. Remembered, it means a card you have seen before is laid
/// out correctly *before* it is drawn — on this launch and every one after.
@MainActor
@Observable
final class MediaMemory {
    private var briefs: [String: MediaBrief]
    private let store: URL?
    private var saving: Task<Void, Never>?

    init(store: URL? = .mediaMemory) {
        self.store = store
        self.briefs = store.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: MediaBrief].self, from: $0) } ?? [:]
    }

    subscript(id: String) -> MediaBrief? { briefs[id] }

    /// The shape to lay a card out in: its media's true shape if we have seen it, and the one
    /// guess in the feed if we have not.
    func aspect(of card: Card) -> Double {
        briefs[card.id]?.aspect ?? CardMetrics.unknownAspect
    }

    /// First sight of a card's media. Everything we will ever need to lay it out and to paint
    /// it before it loads, learned once and kept.
    func remember(_ id: String, image: CGImage) {
        guard briefs[id] == nil, image.width > 0, image.height > 0 else { return }
        guard let thumbnail = MediaBrief.thumbnail(of: image) else { return }

        briefs[id] = MediaBrief(
            aspect: Double(image.height) / Double(image.width),
            thumbnail: thumbnail
        )
        save()
    }

    /// Debounced, because a screen of tiles all landing at once is one write, not twelve. This
    /// is a cache: losing the tail of it costs a re-decode, not a card.
    private func save() {
        guard let store else { return }
        saving?.cancel()
        let briefs = briefs
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            guard let data = try? JSONEncoder().encode(briefs) else { return }
            try? data.write(to: store, options: .atomic)
        }
    }
}

extension MediaBrief {
    /// 32px on the long edge: a handful of hundreds of bytes, and enough — it is going to be
    /// blurred and stretched across a card, where any more detail is detail nobody can see.
    static let thumbnailEdge = 32.0

    static func thumbnail(of image: CGImage) -> Data? {
        let scale = Self.thumbnailEdge / Double(max(image.width, image.height))
        let width = max(Int((Double(image.width) * scale).rounded()), 1)
        let height = max(Int((Double(image.height) * scale).rounded()), 1)

        guard
            let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        else { return nil }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        guard let scaled = context.makeImage() else { return nil }
        return scaled.jpeg
    }

    /// Back to pixels. Cheap enough to do at layout time, which is the point of it.
    var image: CGImage? {
        guard let source = CGImageSourceCreateWithData(thumbnail as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

extension CGImage {
    var jpeg: Data? {
        let data = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                data, UTType.jpeg.identifier as CFString, 1, nil
            )
        else { return nil }

        CGImageDestinationAddImage(destination, self, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

extension URL {
    /// Caches, not Application Support: every byte of this is reconstructible from the images
    /// themselves, so the OS is welcome to it when it needs the space.
    static var mediaMemory: URL? {
        try? FileManager.default
            .url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "media-memory.json")
    }
}
