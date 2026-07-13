import ComposableArchitecture
import SwiftUI

/// The masonry feed.
///
/// Two `LazyVStack`s side by side rather than one `LazyVGrid`: a grid gives every cell the
/// same height, and a wall of identical rectangles is not what a mind looks like. Cards
/// keep their natural height, `Masonry` decides which column each one falls into, and both
/// columns stay lazy — a 3k corpus builds only the tiles on screen.
struct FeedView: View {
    @Bindable var store: StoreOf<FeedReducer>

    /// The grid needs a column width to pack against, and the honest source of that is the
    /// container. `onGeometryChange` reads it without a `GeometryReader` distorting the
    /// layout it is trying to measure.
    @State private var width: CGFloat = 0

    /// Owned by the view, not the reducer: what is worth speculatively downloading is a
    /// function of where the user is looking, and where the user is looking is not state
    /// the app has any business remembering.
    @State private var prefetch = CardImagePrefetcher()

    @Environment(\.displayScale) private var scale

    private static let columnCount = 2

    private var columnWidth: CGFloat {
        let gutters = CardMetrics.gutter * CGFloat(Self.columnCount + 1)
        return max((width - gutters) / CGFloat(Self.columnCount), 0)
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.lifecycle.title)
                .toolbar { shelfMenu }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task { await store.send(.task).finish() }
    }

    @ViewBuilder
    private var content: some View {
        switch store.status {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .loaded where store.cards.isEmpty:
            Message(
                title: store.lifecycle.emptyTitle,
                detail: store.lifecycle.emptyDetail
            )
            .accessibilityIdentifier(AccessibilityID.feedEmpty)

        case let .failed(failure) where store.cards.isEmpty:
            Message(title: failure.title, detail: failure.detail)
                .accessibilityIdentifier(AccessibilityID.feedFailure)

        case .loaded, .failed:
            // A failure with cards already on screen keeps them: the corpus we did load is
            // real, and the banner says what is missing without taking away what is not.
            grid
        }
    }

    private var grid: some View {
        ScrollView {
            if let failure = store.failure {
                Banner(text: failure.title)
                    .accessibilityIdentifier(AccessibilityID.feedFailure)
                    .padding(.horizontal, CardMetrics.gutter)
            }

            // Before the first layout pass there is no width to pack against, and an image
            // requested at zero pixels is a decode we would have to throw away — and a
            // poisoned cache key besides.
            if columnWidth > 0 {
                HStack(alignment: .top, spacing: CardMetrics.gutter) {
                    ForEach(
                        Array(Masonry.columns(store.cards, count: Self.columnCount, width: columnWidth).enumerated()),
                        id: \.offset
                    ) { index, column in
                        LazyVStack(spacing: CardMetrics.gutter) {
                            // Identified by the backend's id, so a tile that gains a tag
                            // re-evaluates alone and its neighbours do not.
                            ForEach(Array(column.enumerated()), id: \.element.id) { position, card in
                                CardTile(card: card, width: columnWidth)
                                    // The frontier is wherever a tile last came into being.
                                    // `LazyVStack` only builds tiles near the viewport, so
                                    // this fires exactly where the user is looking.
                                    .onAppear {
                                        prefetch.frontier(
                                            position,
                                            of: index,
                                            in: column,
                                            width: columnWidth,
                                            scale: scale
                                        )
                                    }
                            }
                        }
                        .frame(width: columnWidth)
                    }
                }
                .padding(CardMetrics.gutter)
            }
        }
        .accessibilityIdentifier(AccessibilityID.feedGrid)
        // A shelf we have left is not worth another byte, and neither is a feed off screen.
        .onChange(of: store.lifecycle) { prefetch.stop() }
        .onDisappear { prefetch.stop() }
    }

    @ToolbarContentBuilder
    private var shelfMenu: some ToolbarContent {
        // `.primaryAction`, not `.topBarTrailing`: the package builds for macOS so that
        // `swift test` runs without a simulator, and the iOS-only placement would not compile.
        ToolbarItem(placement: .primaryAction) {
            Menu {
                ForEach(Card.Lifecycle.allCases, id: \.self) { lifecycle in
                    Button {
                        store.send(.lifecycleSelected(lifecycle))
                    } label: {
                        Label(lifecycle.title, systemImage: lifecycle.symbol)
                    }
                    .accessibilityIdentifier(AccessibilityID.shelf(lifecycle))
                }
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
            }
            .accessibilityIdentifier(AccessibilityID.shelfMenu)
        }
    }
}

/// One card. Everything it renders comes from the card and nothing from the feed around
/// it — which is what lets a mutation re-evaluate one tile instead of the grid.
private struct CardTile: View {
    let card: Card
    let width: CGFloat

    /// A card with an image and nothing else is a photo, and a photo does not want an empty
    /// padded gutter under it.
    private var hasText: Bool {
        card.title?.isEmpty == false || card.content?.isEmpty == false || !card.tags.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The image bleeds to the card's edges rather than sitting inside the padding.
            // That is how the thing being saved gets to be the thing you see — and it makes
            // the column width the image's true width, which is the number the request is
            // keyed on.
            if let url = card.imageURL {
                CardImage(url: url, width: width, kind: card.kind)
            }

            if hasText {
                VStack(alignment: .leading, spacing: CardMetrics.spacing) {
                    if let title = card.title, !title.isEmpty {
                        Text(title)
                            .font(.headline)
                            .lineLimit(Int(CardMetrics.titleLineLimit))
                    }

                    if let content = card.content, !content.isEmpty {
                        Text(content)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(Int(CardMetrics.bodyLineLimit))
                    }

                    if !card.tags.isEmpty {
                        Text(card.tags.map { "#\($0)" }.joined(separator: " "))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(CardMetrics.padding)
            }
        }
        .frame(width: width)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        // One element per card: a journey taps the card, not the third label inside it.
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.card(card.id))
    }
}

private struct Message: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 8) {
            Text(title).font(.title3.weight(.semibold))
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Banner: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
}

extension Card.Kind {
    var symbol: String {
        switch self {
        case .article: "doc.richtext"
        case .image: "photo"
        case .note: "note.text"
        case .product: "bag"
        case .book: "book"
        case .video: "play.rectangle"
        case .social: "bubble.left.and.bubble.right"
        case .movie: "film"
        case .audio: "waveform"
        }
    }
}

extension Card.Lifecycle {
    var symbol: String {
        switch self {
        case .active: "square.grid.2x2"
        case .archived: "archivebox"
        case .deleted: "trash"
        }
    }

    var emptyTitle: String {
        switch self {
        case .active: "Nothing saved yet"
        case .archived: "Nothing archived"
        case .deleted: "Trash is empty"
        }
    }

    var emptyDetail: String {
        switch self {
        case .active: "Anything you save lands here."
        case .archived: "Cards you archive are kept here, out of the feed."
        case .deleted: "Cards you delete rest here before they go."
        }
    }
}

extension FeedReducer.Failure {
    /// The two failures are two different things, and the copy says which: one is worth
    /// retrying, the other means something is broken and retrying will not help.
    var title: String {
        switch self {
        case .unreachable: "Can't reach your mind"
        case .unexpected: "Something went wrong"
        }
    }

    var detail: String {
        switch self {
        case .unreachable: "The server didn't answer. Your cards are safe — try again in a moment."
        case .unexpected: "The server answered with something we didn't understand."
        }
    }
}
