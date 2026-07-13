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
    @Environment(MediaMemory.self) private var memory

    private static let columnCount = 2

    private var columnWidth: CGFloat {
        let gutters = CardMetrics.gutter * CGFloat(Self.columnCount + 1)
        return max((width - gutters) / CGFloat(Self.columnCount), 0)
    }

    /// The namespace the zoom transition matches across: a tile registers itself in it, and the
    /// viewer grows out of *that* tile rather than appearing from nowhere.
    @Namespace private var media

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.lifecycle.title)
                .toolbar { shelfMenu }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .examining(
            Binding(
                get: { store.examined },
                set: { store.send(.examining($0?.id)) }
            )
        ) { card in
            if let url = card.imageURL {
                MediaViewer(
                    card: card,
                    url: url,
                    cellWidth: columnWidth,
                    namespace: media
                ) {
                    store.send(.examining(nil))
                }
                .environment(memory)
            }
        }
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
                        Array(
                            Masonry.columns(
                                store.cards,
                                count: Self.columnCount,
                                width: columnWidth,
                                // The packing asks the memory how tall each card's media really
                                // is. Everything the layout knows, it knows from the data.
                                aspect: memory.aspect(of:)
                            )
                            .enumerated()
                        ),
                        id: \.offset
                    ) { index, column in
                        LazyVStack(spacing: CardMetrics.gutter) {
                            // Identified by the backend's id, so a tile that gains a tag
                            // re-evaluates alone and its neighbours do not.
                            ForEach(Array(column.enumerated()), id: \.element.id) { position, card in
                                CardTile(card: card, width: columnWidth) {
                                    store.send(.examining(card.id))
                                }
                                // Where the medium will grow from. Registered on the tile
                                // itself, so what opens is visibly the thing that was touched.
                                .matchedTransitionSource(id: card.id, in: media)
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
///
/// It is a `Button`, not a rectangle with a tap on it: a button is a thing the system already
/// knows is interactive, and it gets the press, hover and focus trails below for free rather
/// than by imitation.
private struct CardTile: View {
    let card: Card
    let width: CGFloat
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: open) { face }
            .buttonStyle(CardPress(reduceMotion: reduceMotion))
            .focusable()
            .focused($focused)
            // Hover, on the devices that have a pointer. The card lifts — it says *this one*,
            // and it says it before you commit to touching it.
            .onHover { hovering = $0 }
            .scaleEffect(hovering ? 1.012 : 1)
            .shadow(color: .black.opacity(hovering ? 0.16 : 0), radius: hovering ? 18 : 0, y: hovering ? 8 : 0)
            // Focus is drawn on the card's own geometry — the same rounded rectangle the card
            // actually is — rather than the system's rectangle around a shape it can't see.
            .overlay {
                RoundedRectangle(cornerRadius: CardMetrics.corner)
                    .strokeBorder(.tint, lineWidth: focused ? 3 : 0)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
            // One element per card: a journey taps the card, not the third label inside it.
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AccessibilityID.card(card.id))
            .accessibilityAddTraits(.isButton)
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The media bleeds to the card's edges rather than sitting inside the padding.
            // That is how the thing being saved gets to be the thing you see — and it makes
            // the column width the media's true width, which is the number the request is
            // keyed on.
            if let url = card.imageURL {
                CardImage(card: card, url: url, width: width)
            }

            if card.hasText {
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
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
        .contentShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
    }
}

/// The press trail.
///
/// The card answers *under the finger* — it scales while held and releases when let go, so the
/// press is a conversation rather than a delayed reaction. The haptic fires on the press, not on
/// the action, because that is the moment the user is asking "did it hear me?".
///
/// Releasing outside the card cancels it, and the card returns to rest without opening: a press
/// is not a commitment until it ends where it started.
private struct CardPress: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.02 : 0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7),
                value: configuration.isPressed
            )
            .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in
                pressed
            }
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
