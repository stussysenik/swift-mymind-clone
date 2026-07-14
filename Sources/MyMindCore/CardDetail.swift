import ComposableArchitecture
import SwiftUI

/// A card, opened.
///
/// The tile is what a card looks like on a wall; this is the card. Everything the backend holds
/// about it and the app has been truncating — the whole body, the link it came from, when it was
/// saved, what kind of thing it is — is here at full length, and the tags are editable in place
/// rather than behind an edit mode.
///
/// It grows out of the tile that was touched, and the medium inside it grows out of *itself* into
/// the viewer. That nesting is the honest one: the card is the thing you opened, and the medium is
/// a thing within it.
struct CardDetail: View {
    @Bindable var store: StoreOf<FeedReducer>
    /// The card as it was when it was tapped. The live one is `store.examined` — this is only
    /// what the dismissal has left to draw once the store has already let go of it.
    let presented: Card
    /// The feed's namespace, in which the tapped tile registered itself.
    let namespace: Namespace.ID

    @Environment(MediaMemory.self) private var memory
    @Environment(\.theme) private var theme
    @Environment(\.displayScale) private var scale

    /// The namespace the medium grows out of — the detail's own, not the feed's. What opens is
    /// the picture you are looking at, not the tile it came from two screens ago.
    @Namespace private var medium

    @State private var width: CGFloat = 0

    /// Whether the medium is blown up. View state, deliberately: *which card you have open* is a
    /// fact about the app, but whether you are currently squinting at its photograph is a fact
    /// about this screen, and it dies with it — like the zoom and pan inside the viewer already do.
    @State private var examining: Card?

    /// The live card, so a tag typed here appears here — and on the tile underneath — at once.
    private var card: Card { store.examined ?? presented }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    media
                    provenance
                    prose
                    link
                    tags
                    similar
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CardMetrics.detailPadding)
            }
            .toolbar {
                moveMenu
                closeButton
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityIdentifier(AccessibilityID.cardDetail)
        .grownFromItsTile(card.id, in: namespace)
        .examining($examining) { card in
            if let url = card.imageURL {
                MediaViewer(
                    card: card,
                    url: url,
                    // The width this screen decoded the medium at — the same question, so the
                    // same cache key, so the viewer opens on the very image already on screen.
                    cellWidth: mediaWidth,
                    namespace: medium
                ) {
                    examining = nil
                }
                .environment(memory)
            }
        }
    }

    private var mediaWidth: CGFloat {
        max(width - CardMetrics.detailPadding * 2, 0)
    }

    @ViewBuilder
    private var media: some View {
        if let url = card.imageURL, mediaWidth > 0 {
            Button { examining = card } label: {
                CardImage(card: card, url: url, width: mediaWidth)
                    .clipShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: card.id, in: medium)
            .accessibilityIdentifier(AccessibilityID.cardDetailMedium)
            .accessibilityLabel("Medium")
            .accessibilityAddTraits(.isButton)
        }
    }

    /// Where the card came from and what it is. Small type: it is the caption to the thing, never
    /// the thing.
    private var provenance: some View {
        HStack(spacing: 8) {
            // The one thing in this line that is not a caption: what kind of thing the card *is*,
            // in the colour this theme gives that kind. It is the same colour the tile bloomed in
            // while the backend was reading it and the same colour the card's dot wears in the
            // graph — one fact, said the same way in all three places.
            Label(card.kind.rawValue.capitalized, systemImage: card.kind.symbol)
                .foregroundStyle(theme.accent(for: card.kind))

            if card.createdAt != .distantPast {
                Text(card.createdAt.formatted(date: .abbreviated, time: .omitted))
            }

            // Nothing is said when enrichment is done — a card that worked has no news.
            if let news = card.enrichment.news {
                Label(news.text, systemImage: news.symbol)
            }
        }
        .font(.caption)
        .foregroundStyle(theme.textSecondary)
        .labelStyle(.titleAndIcon)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var prose: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = card.title, !title.isEmpty {
                Text(title)
                    .font(.title2.weight(.semibold))
            }

            // No line limit, and selectable: the whole point of opening a card is to read the
            // part the tile could only hint at, and to be able to take it with you.
            if let content = card.content, !content.isEmpty {
                Text(content)
                    .font(.body)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var link: some View {
        if let url = card.url {
            Link(destination: url) {
                // The host, not the URL: a 200-character tracking link tells the user nothing
                // about where they are going, and the domain tells them everything.
                Label(url.host() ?? url.absoluteString, systemImage: "arrow.up.right")
                    .font(.callout)
                    .lineLimit(1)
            }
            .accessibilityIdentifier(AccessibilityID.cardDetailLink)
        }
    }

    private var tags: some View {
        TagEditor(
            tags: card.tags,
            refused: store.tagFailure == card.id
        ) { tags in
            store.send(.tagsEdited(card.id, tags))
        }
    }

    /// What the mind says this card is about.
    ///
    /// The one connection this client does not compute — it is the server's vector index, its
    /// ranking, its order, and re-sorting it here would be second-guessing the only thing in the
    /// system that has actually read the cards (D19).
    ///
    /// It appears when it has something to say and not before, and — this is the part that matters —
    /// it stays away when it has nothing. There is no "Nothing is similar to this", because that
    /// would be a claim, and a request that never came back would make it a false one (§5.2's rule,
    /// pointed at a question the *app* asked rather than the user). An absent section claims nothing.
    ///
    /// A neighbour can be on any shelf — the backend answers about the whole mind, and really does
    /// hand back archived cards — so these tiles offer no moves. That is not a special case for this
    /// screen: it falls straight out of `moves(for:)`, which asks where the card is rather than which
    /// wall it is on (D21).
    @ViewBuilder
    private var similar: some View {
        let neighbours = store.neighbours

        if !neighbours.isEmpty, mediaWidth > 0 {
            VStack(alignment: .leading, spacing: 16) {
                Divider()

                Heading(
                    title: "Similar",
                    detail: "Your mind says this card is about the same things as these."
                )

                // The same wall, so a neighbour looks exactly like a card looks everywhere else —
                // because it *is* one. Tapping it opens it: the app has one open card, so the
                // neighbour becomes the card you are looking at, and its own neighbours are asked
                // for in turn. A woven card's neighbourhood is a particularly good place to land —
                // it is standing among the cards it was made from.
                Wall(
                    cards: neighbours,
                    subject: "similar.\(card.id)",
                    moves: { store.state.moves(for: $0) },
                    columnWidth: Wall.columnWidth(in: mediaWidth),
                    namespace: medium,
                    open: { store.send(.examining($0)) },
                    move: { store.send(.moved($0, $1)) }
                )
            }
            // A container, not a leaf. An identifier on a plain `VStack` propagates down and paints
            // over the identifiers its children already carry — which would take every neighbour's
            // own name off it, and with it the only way anything has of tapping one.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(AccessibilityID.similar)
        }
    }

    /// The same moves the tile offers, offered to the card you are actually holding. Sending one
    /// closes this screen — the reducer takes the card off the shelf, and a detail over a card
    /// that is no longer there has nothing left to be about.
    ///
    /// A card the shelf is not holding has none, and so has no menu — the card a search turned up,
    /// or the neighbour this card is standing next to. It is not on any shelf we can name, so there
    /// is nowhere to send it *from* (D21). Its tags are still its own: a tag is a fact about the
    /// card, and a move is a sentence about a shelf.
    @ToolbarContentBuilder
    private var moveMenu: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            let moves = store.state.moves(for: card.id)

            if !moves.isEmpty {
                Menu {
                    MoveButtons(card: card.id, moves: moves) { move in
                        store.send(.moved(card.id, move))
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Move this card")
                .accessibilityIdentifier(AccessibilityID.moveMenu)
            }
        }
    }

    @ToolbarContentBuilder
    private var closeButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                store.send(.examining(nil))
            } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier(AccessibilityID.cardDetailClose)
        }
    }
}

/// The tags, edited in place.
///
/// There is no edit mode and no save button, because a tag is not a form: you say what the card is
/// about and it is about that. The write goes out behind the change — the tag is on the card the
/// instant it is typed, and the only thing that ever takes it back off is the server refusing it.
private struct TagEditor: View {
    @Environment(\.theme) private var theme

    let tags: [String]
    let refused: Bool
    /// The whole set the card should now have. A removal is a smaller set; an addition is a
    /// larger one. The caller has no idea which, and does not need one.
    let commit: ([String]) -> Void

    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    Chip(tag: tag) { commit(tags.filter { $0 != tag }) }
                }
            }

            TextField("Add a tag", text: $draft)
                .font(.callout)
                .onSubmit(add)
                .submitLabel(.done)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(theme.surface, in: Capsule())
                .accessibilityIdentifier(AccessibilityID.tagField)

            if refused {
                Text("That didn't reach your mind. The tags are as the server has them.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier(AccessibilityID.tagFailure)
            }
        }
    }

    private func add() {
        // Lowercased, because `Swift` and `swift` are one idea, and a tag that groups the cards
        // about an idea has to be the same tag every time you reach for it.
        let tag = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        draft = ""
        guard !tag.isEmpty, !tags.contains(tag) else { return }
        commit(tags + [tag])
    }
}

private struct Chip: View {
    @Environment(\.theme) private var theme

    let tag: String
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text("#\(tag)")
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(tag)")
            .accessibilityIdentifier(AccessibilityID.tagRemove(tag))
        }
        .font(.callout)
        .foregroundStyle(theme.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.surface, in: Capsule())
        .accessibilityIdentifier(AccessibilityID.tag(tag))
    }
}

/// Tags wrap onto the next line; they do not scroll sideways out of sight.
///
/// A card's tags are a set the user is meant to *see* — all of them, at a glance, so they know what
/// they have already said about it. A horizontal scroller would hide the tail of that set behind an
/// edge, which is the one thing this control must not do.
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, within: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY

        for row in rows(subviews, within: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(_ subviews: Subviews, within width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extended = row.indices.isEmpty ? size.width : row.width + spacing + size.width

            // A chip wider than the row it is in still gets its own row rather than none.
            if extended > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }

            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }

        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

extension Card.Enrichment {
    /// What the card has to say about its own enrichment: the words, and the mark that goes with
    /// them. A card that enriched successfully says nothing — it has nothing to report, and a green
    /// tick on every card is noise. Which is why this is one optional rather than two: there is no
    /// symbol for a card with no news, and `nil` is the only honest thing to hold for it.
    var news: (text: String, symbol: String)? {
        switch self {
        case .pending: ("Still reading it", "sparkles")
        case .done: nil
        case .failed: ("Couldn't read this one", "exclamationmark.triangle")
        }
    }
}
