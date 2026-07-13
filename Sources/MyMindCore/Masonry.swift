import Foundation

/// The numbers `CardTile` lays itself out with, in one place, because `Masonry` has to
/// predict that layout to pack it and two copies of these would drift apart silently.
enum CardMetrics {
    /// The shape a tile reserves for media it has never seen. The only guess in the feed: the
    /// contract carries no image dimensions, so the first sight of a card is the first chance
    /// to know its true shape — after which `MediaMemory` knows it, on this launch and every
    /// one after, and nothing about that card is guessed again.
    static let unknownAspect = 0.75
    static let padding = 12.0
    static let spacing = 8.0
    static let gutter = 12.0

    /// The detail breathes where a tile cannot: it is one card on a whole screen, and the margin
    /// is what says so.
    static let detailPadding = 20.0

    /// The card's shape. The fill, the clip, the focus ring and the hit area all draw the same
    /// rounded rectangle — a focus ring that doesn't fit the thing it is focusing is worse than
    /// no ring at all.
    static let corner = 16.0

    static let titleLine = 22.0
    static let titleCharacter = 9.0
    static let titleLineLimit = 2.0

    static let bodyLine = 18.0
    static let bodyCharacter = 7.0
    static let bodyLineLimit = 4.0

    static let tagRow = 24.0

    /// The line a card shows about its own enrichment, and the one a draft shows about its save.
    static let newsRow = 22.0
}

/// Masonry packing as a pure function: each card falls into whichever column is shortest
/// so far.
///
/// Two properties make this safe to run on every card in the corpus. It is *append-only*
/// — a card's column never changes when later cards arrive, so pages can stream in
/// without the grid reshuffling under the user's thumb. And it is *deterministic* — ties
/// break leftward, so the same corpus always packs the same way.
enum Masonry {
    /// `aspect` is how the caller answers "how tall is this card's media, really?" — which the
    /// contract cannot answer and only `MediaMemory` can. It is a parameter rather than a
    /// lookup so that the packing stays a pure function of its inputs, and so these tests stay
    /// the cheapest in the repo.
    static func columns(
        _ cards: some Sequence<Card>,
        count: Int,
        width: Double,
        aspect: (Card) -> Double = { _ in CardMetrics.unknownAspect }
    ) -> [[Card]] {
        guard count > 0 else { return [] }

        var columns = [[Card]](repeating: [], count: count)
        var heights = [Double](repeating: 0, count: count)

        for card in cards {
            // `min(by:)` returns the first minimum, so equal columns go left. That is the
            // whole tie-break, and it is why the layout is reproducible.
            guard let shortest = heights.indices.min(by: { heights[$0] < heights[$1] }) else { continue }
            columns[shortest].append(card)
            heights[shortest] += estimatedHeight(of: card, width: width, aspect: aspect(card))
        }

        return columns
    }

    /// What `CardTile` will roughly come out to. An estimate on purpose for the *text*: the
    /// true height of a paragraph is whatever the text engine decides, and asking it would mean
    /// laying out every card twice. A wrong guess costs column balance — never correctness, and
    /// never a card's position, which is fixed the moment it is packed.
    ///
    /// The media half is not an estimate once we have seen the media: it is the shape the
    /// original really is, which is the shape the tile really renders.
    static func estimatedHeight(
        of card: Card,
        width: Double,
        aspect: Double = CardMetrics.unknownAspect
    ) -> Double {
        var height = 0.0

        if card.imageURL != nil {
            // The media bleeds to the card's edges, so it pays no padding — it is the card.
            height += width * aspect
        }

        // Only the text block is padded, and only when there is text: a card that is nothing
        // but a photograph is nothing but a photograph.
        if card.hasText {
            height += CardMetrics.padding * 2
        }

        // The card's name — its title, or the link it came from while nothing has read it yet. The
        // tile draws whichever of those it has, so the packing measures whichever of those it has.
        if let name = card.name {
            height += CardMetrics.titleLine * lines(
                name,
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

        // The line a card carries while the backend is still reading it, or has given up on it. It
        // is a row on the tile, so it is a row here — and it goes away when the news does, which is
        // one of the reasons a card visibly changes shape when its enrichment lands.
        if card.enrichment != .done {
            height += CardMetrics.newsRow
        }

        // A tile is never nothing. A card with neither media nor a word in it still draws as a
        // card, and a zero here would pack every such card into the same column — which is
        // exactly what a column-balancing function must never do.
        return max(height, CardMetrics.padding * 2)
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
