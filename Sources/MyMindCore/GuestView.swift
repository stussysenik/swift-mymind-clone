import ComposableArchitecture
import SwiftUI

/// The guest showcase: one curated corpus, laid out to browse and nothing else.
///
/// It shares the feed's masonry packing (`Masonry`) and its image loading (`CardImage`)
/// so the showcase looks like the app it is a window onto — but it shares none of the
/// feed's *verbs*. There is no capture button, no move menu, no tag field, because the
/// reducer behind it has no action that could carry them. The one thing it asks of the
/// visitor is the one thing a guest can give: to make an account.
public struct GuestView: View {
    @Bindable var store: StoreOf<GuestReducer>

    @Environment(\.theme) private var theme

    public init(store: StoreOf<GuestReducer>) {
        self.store = store
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                content
                signUpBanner
            }
            .background(theme.background)
            .searchable(
                text: Binding(
                    get: { store.search?.query ?? "" },
                    set: { store.send(.searchEdited($0)) }
                ),
                isPresented: Binding(
                    get: { store.search != nil },
                    set: { store.send($0 ? .searchOpened : .searchDismissed) }
                ),
                prompt: "Search the showcase"
            )
            // A query is not a sentence — capitalised or autocorrected it is a different word than
            // the one typed, which is the same reason the feed's field refuses both. (Only iOS has
            // a keyboard with an opinion; the package builds for macOS so `swift test` needs none.)
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            .autocorrectionDisabled()
        }
        .sheet(isPresented: Binding(
            get: { store.examining != nil },
            set: { presented in if !presented { store.send(.detailDismissed) } }
        )) {
            if let card = store.examined {
                GuestCardDetail(card: card, dismiss: { store.send(.detailDismissed) })
                    .environment(\.theme, theme)
            }
        }
        .task { await store.send(.task).finish() }
    }

    /// A search takes the wall: it is a different question, whose answer comes from wherever the
    /// cards live, and leaving the showcase visible underneath would invite reading the results as
    /// part of it.
    @ViewBuilder
    private var content: some View {
        if let search = store.search {
            answer(search)
        } else {
            showcase
        }
    }

    @ViewBuilder
    private var showcase: some View {
        switch store.status {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed:
            ContentUnavailableView(
                "Couldn't reach the showcase",
                systemImage: "wifi.exclamationmark",
                description: Text("Check the connection and try again.")
            )
            .accessibilityIdentifier(AccessibilityID.feedFailure)

        case .loaded where store.isEmpty:
            ContentUnavailableView("Nothing here yet", systemImage: "square.stack.3d.up.slash")
                .accessibilityIdentifier(AccessibilityID.feedEmpty)

        case .loaded:
            masonry(store.cards.elements)
        }
    }

    /// The showcase's answer to a question. The order is load-bearing: an answer already up stays
    /// up while a newer question is in flight (results for "swif" while "swift" is asked), a failed
    /// question keeps whatever it had, and only a question that came back genuinely empty says so.
    @ViewBuilder
    private func answer(_ search: GuestReducer.Search) -> some View {
        if search.query.isEmpty {
            ContentUnavailableView("Search the showcase", systemImage: "magnifyingglass")
        } else if !search.results.isEmpty {
            masonry(search.results.elements)
                .accessibilityIdentifier(AccessibilityID.guestSearchResults)
        } else if search.failed {
            ContentUnavailableView(
                "Couldn't search",
                systemImage: "wifi.exclamationmark",
                description: Text("The search didn't answer. Nothing is lost — try again in a moment.")
            )
            .accessibilityIdentifier(AccessibilityID.guestSearchEmpty)
        } else if search.asked != nil {
            ContentUnavailableView.search(text: search.query)
                .accessibilityIdentifier(AccessibilityID.guestSearchEmpty)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func masonry(_ cards: [Card]) -> some View {
        GeometryReader { proxy in
            let columnWidth = Self.columnWidth(in: proxy.size.width)
            ScrollView {
                HStack(alignment: .top, spacing: CardMetrics.gutter) {
                    ForEach(
                        Array(Masonry.columns(cards, count: Self.columnCount, width: columnWidth).enumerated()),
                        id: \.offset
                    ) { _, column in
                        LazyVStack(spacing: CardMetrics.gutter) {
                            ForEach(column) { card in
                                GuestTile(card: card, width: columnWidth) { store.send(.cardTapped(card.id)) }
                            }
                        }
                        .frame(width: columnWidth)
                    }
                }
                .padding(.horizontal, CardMetrics.gutter)
                // Room above the persistent banner so the last card is never trapped under it.
                .padding(.bottom, 88)
                .padding(.top, CardMetrics.gutter)
            }
            .accessibilityIdentifier(AccessibilityID.feedGrid)
        }
    }

    /// The one persistent affordance a guest has. It does not scroll away, because the
    /// invitation is the point of the whole screen.
    private var signUpBanner: some View {
        Button {
            store.send(.signUpTapped)
        } label: {
            Text("Make a mind of your own")
                .font(.callout.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .accessibilityIdentifier(AccessibilityID.guestSignUp)
    }

    static let columnCount = 2
    static func columnWidth(in width: CGFloat) -> CGFloat {
        let gutters = CardMetrics.gutter * CGFloat(columnCount + 1)
        return max((width - gutters) / CGFloat(columnCount), 0)
    }
}

/// A showcase card. A `Button` that opens the card to read — and, unlike the feed's tile,
/// carries no context menu of moves, because a guest has nowhere to send a card to.
private struct GuestTile: View {
    let card: Card
    let width: CGFloat
    let open: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                if let url = card.imageURL {
                    CardImage(card: card, url: url, width: width)
                }
                if card.hasText {
                    VStack(alignment: .leading, spacing: CardMetrics.spacing) {
                        if let name = card.name {
                            Text(name).font(.headline).lineLimit(Int(CardMetrics.titleLineLimit))
                        }
                        if let content = card.content, !content.isEmpty {
                            Text(content)
                                .font(.subheadline)
                                .foregroundStyle(theme.textSecondary)
                                .lineLimit(Int(CardMetrics.bodyLineLimit))
                        }
                        if !card.tags.isEmpty {
                            Text(card.tags.map { "#\($0)" }.joined(separator: " "))
                                .font(.caption)
                                .foregroundStyle(theme.textSecondary.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(CardMetrics.padding)
                }
            }
            .frame(width: width)
            .foregroundStyle(theme.textPrimary)
            .background(theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
            .contentShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.card(card.id))
        .accessibilityAddTraits(.isButton)
    }
}

/// One showcase card, opened. Read-only: its image, its words, its tags, and a link out
/// to wherever it came from — and no way to change any of it.
private struct GuestCardDetail: View {
    let card: Card
    let dismiss: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let url = card.imageURL {
                        CardImage(card: card, url: url, width: 600)
                            .clipShape(RoundedRectangle(cornerRadius: CardMetrics.corner))
                    }
                    if let name = card.name {
                        Text(name).font(.title2.weight(.semibold))
                    }
                    if let content = card.content, !content.isEmpty {
                        Text(content).font(.body).foregroundStyle(theme.textSecondary)
                    }
                    if !card.tags.isEmpty {
                        Text(card.tags.map { "#\($0)" }.joined(separator: " "))
                            .font(.callout)
                            .foregroundStyle(theme.textSecondary.opacity(0.75))
                    }
                    if let url = card.url {
                        Link(destination: url) {
                            Label(url.host() ?? url.absoluteString, systemImage: "arrow.up.right.square")
                        }
                        .accessibilityIdentifier(AccessibilityID.cardDetailLink)
                    }
                }
                .padding(CardMetrics.detailPadding)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(theme.background)
            .foregroundStyle(theme.textPrimary)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: dismiss)
                        .accessibilityIdentifier(AccessibilityID.cardDetailClose)
                }
            }
        }
        .accessibilityIdentifier(AccessibilityID.cardDetail)
    }
}
