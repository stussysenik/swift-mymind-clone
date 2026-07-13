import Foundation

/// The numbers `CardTile` lays itself out with, in one place, because `Masonry` has to
/// predict that layout to pack it and two copies of these would drift apart silently.
enum CardMetrics {
    static let imageAspect = 0.75
    static let padding = 12.0
    static let spacing = 8.0
    static let gutter = 12.0

    static let titleLine = 22.0
    static let titleCharacter = 9.0
    static let titleLineLimit = 2.0

    static let bodyLine = 18.0
    static let bodyCharacter = 7.0
    static let bodyLineLimit = 4.0

    static let tagRow = 24.0
}

/// Masonry packing as a pure function: each card falls into whichever column is shortest
/// so far.
///
/// Two properties make this safe to run on every card in the corpus. It is *append-only*
/// — a card's column never changes when later cards arrive, so pages can stream in
/// without the grid reshuffling under the user's thumb. And it is *deterministic* — ties
/// break leftward, so the same corpus always packs the same way.
enum Masonry {
    static func columns(_ cards: some Sequence<Card>, count: Int, width: Double) -> [[Card]] {
        guard count > 0 else { return [] }

        var columns = [[Card]](repeating: [], count: count)
        var heights = [Double](repeating: 0, count: count)

        for card in cards {
            // `min(by:)` returns the first minimum, so equal columns go left. That is the
            // whole tie-break, and it is why the layout is reproducible.
            guard let shortest = heights.indices.min(by: { heights[$0] < heights[$1] }) else { continue }
            columns[shortest].append(card)
            heights[shortest] += estimatedHeight(of: card, width: width)
        }

        return columns
    }

    /// What `CardTile` will roughly come out to. An estimate on purpose: the true height
    /// is whatever the text engine decides, and asking it would mean laying out every card
    /// twice. A wrong guess costs column balance — never correctness, and never a card's
    /// position, which is fixed the moment it is packed.
    static func estimatedHeight(of card: Card, width: Double) -> Double {
        var height = CardMetrics.padding * 2

        if card.imageURL != nil {
            height += width * CardMetrics.imageAspect + CardMetrics.spacing
        }
        if let title = card.title, !title.isEmpty {
            height += CardMetrics.titleLine * lines(
                title,
                width: width,
                characterWidth: CardMetrics.titleCharacter,
                limit: CardMetrics.titleLineLimit
            ) + CardMetrics.spacing
        }
        if let content = card.content, !content.isEmpty {
            height += CardMetrics.bodyLine * lines(
                content,
                width: width,
                characterWidth: CardMetrics.bodyCharacter,
                limit: CardMetrics.bodyLineLimit
            ) + CardMetrics.spacing
        }
        if !card.tags.isEmpty {
            height += CardMetrics.tagRow
        }

        return height
    }

    private static func lines(
        _ text: String,
        width: Double,
        characterWidth: Double,
        limit: Double
    ) -> Double {
        let usable = max(width - CardMetrics.padding * 2, characterWidth)
        let perLine = max(usable / characterWidth, 1)
        return min((Double(text.count) / perLine).rounded(.up), limit)
    }
}
