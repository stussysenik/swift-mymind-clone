import CoreGraphics
import Foundation
import Testing

@testable import MyMindCore

/// The memory is what the layout reads to know the shape of a card's media, so what it
/// remembers has to survive both the encoding and the relaunch. These are the two claims.
@MainActor
@Suite("Media memory")
struct MediaMemoryTests {
    /// A bitmap of a given shape, which is all the memory ever looks at.
    private func bitmap(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func card(_ id: String) -> Card {
        Card(id: id, kind: .image, imageURL: URL(string: "https://example.com/\(id).png"))
    }

    @Test("the media's real shape is what is remembered, not the shape we guessed")
    func remembersTheAspect() {
        let memory = MediaMemory(store: nil)

        // A portrait photograph: taller than it is wide, and nothing like the 0.75 the feed
        // assumes before it has looked.
        memory.remember("portrait", image: bitmap(width: 1200, height: 1600))

        #expect(memory.aspect(of: card("portrait")) == 1600.0 / 1200.0)
        #expect(memory.aspect(of: card("never-seen")) == CardMetrics.unknownAspect)
    }

    @Test("the thumbnail decodes back to an image of the same shape")
    func thumbnailRoundTrips() throws {
        let memory = MediaMemory(store: nil)
        memory.remember("wide", image: bitmap(width: 1600, height: 900))

        let brief = try #require(memory["wide"])
        let thumbnail = try #require(brief.image)

        // Small enough to be free, and still the shape of the thing it stands in for — a
        // placeholder of the wrong shape is just a differently coloured grey box.
        #expect(max(thumbnail.width, thumbnail.height) == Int(MediaBrief.thumbnailEdge))
        #expect(abs(Double(thumbnail.height) / Double(thumbnail.width) - 900.0 / 1600.0) < 0.05)
        #expect(brief.thumbnail.count < 2_048)
    }

    @Test("what the app learned in one launch is known at the start of the next")
    func survivesRelaunch() async throws {
        let store = URL.temporaryDirectory.appending(path: "media-memory-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: store) }

        let first = MediaMemory(store: store)
        first.remember("portrait", image: bitmap(width: 1200, height: 1600))

        // The write is debounced — a screen of tiles landing at once is one write, not twelve —
        // so the relaunch is only honest after it has actually happened.
        try await Task.sleep(for: .seconds(1.5))

        let relaunched = MediaMemory(store: store)
        #expect(relaunched.aspect(of: card("portrait")) == 1600.0 / 1200.0)
        #expect(relaunched["portrait"]?.thumbnail == first["portrait"]?.thumbnail)
    }
}
