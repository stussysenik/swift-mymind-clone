import Foundation
import Testing

@testable import MyMindCore

/// The packing is a pure function, so these are the cheapest tests in the repo — and they
/// cover the two properties the feed's correctness rests on: a card's column never moves
/// once assigned, and the same corpus always packs the same way.
@Suite("Masonry packing")
struct MasonryTests {
    /// Tall enough that one of these outweighs several notes, so "shortest column" has
    /// something to actually decide.
    private func image(_ id: String) -> Card {
        Card(id: id, kind: .image, imageURL: URL(string: "https://example.com/\(id).png"))
    }

    private func note(_ id: String) -> Card {
        Card(id: id, kind: .note)
    }

    @Test("cards fall into the shortest column, ties leftward")
    func shortestColumnWins() {
        // Two equal cards open the columns level, so they split. The third lands in
        // whichever the first two left shorter — and they are equal, so it goes left.
        let packed = Masonry.columns([note("a"), note("b"), note("c")], count: 2, width: 180)

        #expect(packed.map { $0.map(\.id) } == [["a", "c"], ["b"]])
    }

    @Test("a tall card pushes the next ones to the other column")
    func tallCardDivertsTheFlow() {
        // `a` is an image (tall); `b` opens the empty right column. `c` and `d` then keep
        // going right until it catches up with `a`'s height.
        let packed = Masonry.columns([image("a"), note("b"), note("c"), note("d")], count: 2, width: 180)

        #expect(packed[0].map(\.id) == ["a"])
        #expect(packed[1].map(\.id) == ["b", "c", "d"])
    }

    @Test("appending cards never moves the ones already placed")
    func packingIsAppendOnly() {
        let corpus = (0..<40).map { $0.isMultiple(of: 3) ? image("i\($0)") : note("n\($0)") }

        let firstPage = Masonry.columns(corpus.prefix(20), count: 2, width: 180)
        let both = Masonry.columns(corpus, count: 2, width: 180)

        // Every card the first page placed is still in the same column, in the same order,
        // once the second page lands. This is what lets pages stream in under the user's
        // thumb without the grid reshuffling.
        for (column, cards) in firstPage.enumerated() {
            #expect(both[column].prefix(cards.count).map(\.id) == cards.map(\.id))
        }
    }

    @Test("an empty corpus packs into empty columns, not into nothing")
    func emptyCorpus() {
        #expect(Masonry.columns([Card](), count: 2, width: 180) == [[], []])
    }
}
