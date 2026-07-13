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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(MediaMemory.self) private var memory

    private static let columnCount = 2

    private var columnWidth: CGFloat {
        let gutters = CardMetrics.gutter * CGFloat(Self.columnCount + 1)
        return max((width - gutters) / CGFloat(Self.columnCount), 0)
    }

    /// The namespace the zoom transition matches across: a tile registers itself in it, and the
    /// card grows out of *that* tile rather than appearing from nowhere.
    @Namespace private var cards

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(store.lifecycle.title)
                .toolbar {
                    captureButton
                    shelfMenu
                }
                .overlay(alignment: .bottom) { toast }
                .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: store.undo)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sheet(
            isPresented: Binding(
                get: { store.composing != nil },
                set: { presented in if !presented { store.send(.captureDismissed) } }
            )
        ) {
            CaptureSheet(store: store)
                .presentationDetents([.medium])
        }
        .examining(
            Binding(
                get: { store.examined },
                set: { store.send(.examining($0?.id)) }
            )
        ) { card in
            // The card is what opens — every card, not only the ones with a picture. The medium
            // is examined from inside it, which is where the medium actually lives.
            CardDetail(store: store, presented: card, namespace: cards)
                .environment(memory)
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

            // The card is already back in the grid below by the time this is read. The banner is
            // the app admitting the optimism was wrong, rather than letting the card reappear
            // with no explanation for why it ever left.
            if let refused = store.moveFailure {
                Banner(text: refused.message)
                    .accessibilityIdentifier(AccessibilityID.moveFailure)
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
                            // The drafts stand at the head of the first column — which is exactly
                            // where the masonry will put the card the moment the server names it,
                            // because the newest card is the first one packed and the first one
                            // packed falls leftmost. The placeholder is standing where the thing it
                            // stands for is about to be.
                            if index == 0 {
                                ForEach(store.drafts) { draft in
                                    DraftTile(draft: draft, width: columnWidth)
                                }
                            }

                            // Identified by the backend's id, so a tile that gains a tag
                            // re-evaluates alone and its neighbours do not.
                            ForEach(Array(column.enumerated()), id: \.element.id) { position, card in
                                CardTile(
                                    card: card,
                                    width: columnWidth,
                                    // Which moves this shelf offers is the shelf's to say, not the
                                    // tile's — the tile only shows what it is handed.
                                    moves: store.lifecycle.moves,
                                    open: { store.send(.examining(card.id)) },
                                    move: { store.send(.moved(card.id, $0)) }
                                )
                                // Where the card will grow from. Registered on the tile itself,
                                // so what opens is visibly the thing that was touched.
                                .matchedTransitionSource(id: card.id, in: cards)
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

    @ViewBuilder
    private var toast: some View {
        if let undo = store.undo {
            UndoToast(move: undo.move) { store.send(.undoRequested) }
                .padding(.horizontal, CardMetrics.gutter)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Offered on the feed and nowhere else. A card you save lands in the feed — that is what the
    /// backend does with a new card — so a plus button on the archive would be an invitation to make
    /// something the user then cannot see. The draft would have no shelf to stand on.
    @ToolbarContentBuilder
    private var captureButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if store.lifecycle == .active {
                Button {
                    store.send(.captureOpened)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Save something")
                .accessibilityIdentifier(AccessibilityID.capture)
            }
        }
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
    let moves: [Card.Move]
    let open: () -> Void
    let move: (Card.Move) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: open) { face }
            .buttonStyle(CardPress(reduceMotion: reduceMotion))
            .focusable()
            .focused($focused)
            // A masonry tile is not a list row: it has no row to slide out of, and `.swipeActions`
            // exists only inside a `List`. The context menu is what the platform gives a *grid*
            // cell — the same long-press Photos and Files answer to — and it costs nothing to
            // VoiceOver, which reads it as the card's available actions (design D14).
            .contextMenu {
                MoveButtons(card: card.id, moves: moves, move: move)
            }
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
                    // Its title, or — while nothing has read it — the link the user saved.
                    if let name = card.name {
                        Text(name)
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

                    // What the card has to say about its own enrichment — and nothing at all once
                    // it has landed, because a card that worked has no news.
                    if let news = card.enrichment.news {
                        News(
                            text: news.text,
                            symbol: news.symbol,
                            waiting: card.enrichment == .pending
                        )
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

/// A card the user has made, standing where it will be, before the server has named it.
///
/// It is not a `Button`, and that is the design rather than an omission: it cannot be opened,
/// archived or tagged, because every one of those is a sentence addressed to a card the backend
/// holds and this is not one yet (D16). What it can do is show the user their own words back and say
/// that they are on their way — which, for the half-second the POST takes, is the whole truth.
private struct DraftTile: View {
    let draft: Draft
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: CardMetrics.spacing) {
            Text(draft.capture.text)
                .font(.headline)
                .lineLimit(Int(CardMetrics.titleLineLimit))

            News(text: "Saving", symbol: draft.capture.kind.symbol, waiting: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CardMetrics.padding)
        .frame(width: width)
        .background(.background.secondary)
        .clipShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.draft)
    }
}

/// A line on the face of a card about something that is still happening to it — the save that is in
/// flight, the reading the backend has not finished, the reading it gave up on.
///
/// It pulses only while something really is coming: the pulse is a claim about the *server*, and it
/// stops when the server stops. A card the backend gave up on holds still, because it is not waiting
/// for anything. And neither is a spinner, which would be the app saying *it* is busy — it isn't.
/// The card is on screen, it is already the user's, and nothing about it is blocked.
private struct News: View {
    let text: String
    let symbol: String
    let waiting: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .opacity(pulsing ? 0.45 : 1)
            .animation(
                reduceMotion || !waiting
                    ? nil
                    : .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                value: pulsing
            )
            .onAppear { pulsing = waiting }
    }
}

/// The compose sheet.
///
/// One field, because there is one question: what do you want to keep? A link and a thought go in
/// the same box — the app reads which of the two it was handed (D16) rather than making the user
/// classify their own mind, and what the link actually *is* is the backend's to work out (D4).
private struct CaptureSheet: View {
    @Bindable var store: StoreOf<FeedReducer>

    /// The keyboard is up when the sheet is: the user tapped a plus to write something, and making
    /// them then tap the field would be asking twice.
    @FocusState private var writing: Bool

    private var text: Binding<String> {
        Binding(
            get: { store.composing?.text ?? "" },
            set: { store.send(.captureEdited($0)) }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Paste a link, or write a note", text: text, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...8)
                    // A URL is not a sentence: capitalised or autocorrected, it is a different
                    // address — and often not one at all. (Only iOS has a keyboard with an opinion;
                    // the package builds for macOS so `swift test` needs no simulator.)
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .focused($writing)
                    .accessibilityIdentifier(AccessibilityID.captureField)

                // The one moment the optimism was wrong. The text above is the user's own, handed
                // back untouched: Save is one tap away, and nothing they wrote was spent on the
                // attempt that failed.
                if store.composing?.refused == true {
                    Text("That didn't reach your mind. Nothing was saved — try again.")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .accessibilityIdentifier(AccessibilityID.captureFailure)
                }

                Spacer()
            }
            .padding(CardMetrics.detailPadding)
            .navigationTitle("Save")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { store.send(.captureDismissed) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store.send(.captureSubmitted) }
                        // An empty box saves nothing, and the button says so rather than the
                        // reducer having to know how to refuse it.
                        .disabled(store.composing?.capture == nil)
                        .accessibilityIdentifier(AccessibilityID.captureSave)
                }
            }
        }
        .onAppear { writing = true }
    }
}

/// The moves a shelf offers a card.
///
/// The tile's context menu and the open card's menu are the same offer made in two places — the
/// card is the surface (D12), and a card you are holding open should not be harder to archive than
/// one you are merely looking at — so they are one view, and neither of them knows the rules.
struct MoveButtons: View {
    let card: Card.ID
    let moves: [Card.Move]
    let move: (Card.Move) -> Void

    var body: some View {
        ForEach(moves, id: \.self) { offered in
            Button(role: offered.role) {
                move(offered)
            } label: {
                Label(offered.title, systemImage: offered.symbol)
            }
            .accessibilityIdentifier(AccessibilityID.move(card, offered))
        }
    }
}

/// What just happened, and the way to take it back.
///
/// It appears only once the server has agreed to the move — an offer to undo a write that may
/// never have happened is an offer to undo nothing (D15) — and it leaves on its own, because an
/// undo you have to dismiss is a chore rather than a mercy.
private struct UndoToast: View {
    let move: Card.Move
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            Text(move.past)
                .font(.callout)
            Button("Undo", action: undo)
                .font(.callout.weight(.semibold))
                .accessibilityIdentifier(AccessibilityID.undo)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.thinMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        // A container, not a leaf: an identifier on a plain `HStack` propagates down and paints
        // over the identifiers its children already have — which would take the Undo button's own
        // name off it, and with it the only way anything has of pressing the button.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.undoToast)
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

extension Card.Move {
    var title: String {
        switch self {
        case .archive: "Archive"
        // Not "Delete": the card is going to a shelf the user can walk back to, and the word has
        // to mean what the backend actually does.
        case .trash: "Move to Trash"
        case .restore: "Restore"
        }
    }

    var symbol: String {
        switch self {
        case .archive: "archivebox"
        case .trash: "trash"
        case .restore: "arrow.uturn.backward"
        }
    }

    /// Only the trash is destructive, and even that one is soft — but it is the move that a
    /// mis-tap would most regret, so it is the one the system paints in red.
    var role: ButtonRole? {
        switch self {
        case .trash: .destructive
        case .archive, .restore: nil
        }
    }

    /// What the app says when the server would not do it. Named after the move, because "something
    /// went wrong" tells the user nothing about what they still have.
    var failure: String {
        switch self {
        case .archive: "Couldn't archive that card. It's still here."
        case .trash: "Couldn't move that card to the trash. It's still here."
        case .restore: "Couldn't restore that card. It hasn't moved."
        }
    }

    /// What the toast says the app just did. Past tense, and only ever said after the server has
    /// agreed to it — this is a report, not a hope.
    var past: String {
        switch self {
        case .archive: "Archived"
        case .trash: "Moved to Trash"
        case .restore: "Restored"
        }
    }
}

extension FeedReducer.MoveFailure {
    /// A move that failed leaves the card where it was; a homecoming that failed takes it away
    /// again. The user is owed the difference — they are looking at a different shelf in each case.
    var message: String {
        switch self {
        case let .move(_, move): move.failure
        case .homecoming: "Couldn't put that card back."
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
