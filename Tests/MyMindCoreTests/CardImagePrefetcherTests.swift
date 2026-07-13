import Foundation
import Testing

@testable import MyMindCore

/// The prefetch window is the one part of the image pipeline that decides what the user
/// pays for. Nuke does the loading; this decides what is worth loading, and that is what is
/// worth testing.
@Suite("Image prefetch window")
struct CardImagePrefetcherTests {
    private func image(_ id: String) -> Card {
        Card(id: id, kind: .image, imageURL: URL(string: "https://example.com/\(id).png"))
    }

    private func note(_ id: String) -> Card {
        Card(id: id, kind: .note)
    }

    private func url(_ id: String) -> URL {
        URL(string: "https://example.com/\(id).png")!
    }

    @Test("the window looks ahead of the frontier, never behind it")
    func looksAhead() {
        let cards = ["a", "b", "c", "d"].map(image)

        let window = CardImagePrefetcher.window(from: 1, in: cards, lookahead: 2)

        // `b` is the frontier itself — the tile that just appeared, whose image is being
        // loaded by the tile. `a` is behind us and will not be asked for again.
        #expect(window == [url("b"), url("c")])
    }

    @Test("a card with no image is not a request")
    func skipsImagelessCards() {
        let cards = [image("a"), note("b"), image("c")]

        #expect(CardImagePrefetcher.window(from: 0, in: cards, lookahead: 3) == [url("a"), url("c")])
    }

    @Test("the window stops at the end of the corpus rather than past it")
    func clampsAtTheEnd() {
        let cards = ["a", "b"].map(image)

        // A lookahead that runs off the end must clamp, not trap: the last page of every
        // shelf hits this, so it is the common case and not the edge one.
        #expect(CardImagePrefetcher.window(from: 1, in: cards, lookahead: 8) == [url("b")])
        #expect(CardImagePrefetcher.window(from: 2, in: cards, lookahead: 8).isEmpty)
    }
}
