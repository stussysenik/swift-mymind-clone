import ComposableArchitecture
import Foundation

/// The guest showcase: a fresh install browsing one curated corpus, read-only, before
/// it has an account.
///
/// The whole design is in what this reducer's `Action` does *not* contain. There is no
/// capture, no weave, no move, no tag edit, no theme write — not disabled, *absent*. A
/// guest cannot emit a write action because no write action exists to emit; the
/// read-only guarantee is a fact about this type, not a flag checked at runtime (D3).
/// It reaches the backend only through `publicFeed` / `publicCard`, the two calls that
/// need no token — never through `cards`, which needs a session it does not have.
@Reducer
public struct GuestReducer {
    public enum Status: Equatable, Sendable {
        case loading
        case loaded
        case failed
    }

    @ObservableState
    public struct State: Equatable, Sendable {
        public var status: Status = .loading
        public var cards: IdentifiedArrayOf<Card> = []
        /// The card the guest is reading, if any. A guest opens a card to look at it and
        /// nothing more — there is no edit surface beneath it.
        public var examining: Card.ID?

        /// The question the guest is asking of the showcase, if any. `nil` is the search field
        /// down and the wall showing the curated corpus. A search is still a read (`publicSearch`,
        /// which needs no token), so it changes nothing about the guarantee this reducer exists for.
        public var search: Search?

        public init() {}

        /// Empty is only honest once the load has landed — never while it is still out.
        public var isEmpty: Bool { status == .loaded && cards.isEmpty }

        /// A card, wherever the guest is holding it: the showcase it loaded, or the answer to the
        /// question it is asking. The showcase wins, so a card in both is one card. The tap and the
        /// detail both go through here — which is what lets a guest open a card the search found
        /// exactly as it opens one the showcase handed it.
        public func card(_ id: Card.ID) -> Card? {
            cards[id: id] ?? search?.results[id: id]
        }

        public var examined: Card? { examining.flatMap(card) }
    }

    /// A question asked of the showcase.
    ///
    /// Minimal by design: the guest browse has two card sources and only two — the showcase and the
    /// current answer — so, unlike the feed's search, there is no shared pen and no exact/related
    /// split to keep. The answer is held here as cards, in the backend's order, and thrown away with
    /// the question.
    public struct Search: Equatable, Sendable {
        /// What is in the field, this instant.
        public var query = ""

        /// The question `results` actually answers — it runs behind `query`, because the field is
        /// faster than the network, and results for "swif" are the honest thing to leave up while
        /// "swift" is still in flight. It is also what the no-results state names, so the screen
        /// never says "nothing matches" about a question it has not finished asking.
        public var asked: String?

        /// The answer, in the backend's order. Held as cards rather than ids because the guest has
        /// nowhere else to keep them: there is no shelf a result might already be sitting on.
        public var results: IdentifiedArrayOf<Card> = []

        /// The question could not be asked. Cleared by the next keystroke — typing is the retry.
        public var failed = false

        public init() {}

        /// Nothing was found — as opposed to nothing having been asked, which is a different screen.
        public var isEmpty: Bool { results.isEmpty }
    }

    public enum Action: Equatable {
        /// The showcase appeared.
        case task
        case feedLoaded([Card])
        case feedFailed
        /// A card, opened to read. Not to edit — there is nowhere in this reducer that could.
        case cardTapped(Card.ID)
        case detailDismissed
        /// The search field, raised and lowered, and typed into.
        case searchOpened
        case searchDismissed
        case searchEdited(String)
        /// What the showcase had to say — about *this* question, carried so that an answer the guest
        /// has already typed past is recognised as the stale news it is.
        case searched(String, Answer)
        /// The guest wants an account. The root turns this into the sign-in screen; the
        /// guest session, holding no token, simply ends.
        case signUpTapped
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case signUpRequested
        }
    }

    /// What the showcase had to say. A failed search is not an empty one: "nothing matches" is a
    /// fact about the corpus, and a request that never landed is a fact about the network.
    public enum Answer: Equatable, Sendable {
        case results([Card])
        case failed
    }

    /// The showcase page size. One page is the whole guest experience for now — a browse,
    /// not an archive dig — so there is no paging surface and no offset state to carry.
    private static let pageSize = 60

    /// How long the field waits for the hand to stop before it asks. A quarter second — a typed word
    /// is one question, not five — the same beat the feed's search keeps.
    static let searchDebounce: Duration = .milliseconds(250)

    /// One question at a time, and it is the last one asked. Everything the debounce promises falls
    /// out of this id being shared and `cancelInFlight`.
    private enum CancelID { case search }

    @Dependency(\.myMindAPI) var api
    @Dependency(\.continuousClock) var clock

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                state.status = .loading
                return .run { [api] send in
                    do {
                        await send(.feedLoaded(try await api.publicFeed(Self.pageSize, 0)))
                    } catch {
                        await send(.feedFailed)
                    }
                }

            case let .feedLoaded(cards):
                state.cards = IdentifiedArray(uniqueElements: cards)
                state.status = .loaded
                return .none

            case .feedFailed:
                state.status = .failed
                return .none

            case let .cardTapped(id):
                // Only a card the guest is actually holding can be opened — one the showcase handed
                // it, or one the search found. There is no other way for a guest to name a card.
                guard state.card(id) != nil else { return .none }
                state.examining = id
                return .none

            case .detailDismissed:
                state.examining = nil
                return .none

            case .searchOpened:
                // Raising a field that is already up is not a new question. SwiftUI drives a
                // presentation binding by setting it, including on renders where nothing changed —
                // an open that wiped the field would wipe the word the guest was mid-way through.
                guard state.search == nil else { return .none }
                state.search = Search()
                return .none

            case .searchDismissed:
                // The question goes, and the answer with it. The showcase is still loaded underneath;
                // lowering the field simply shows it again.
                state.search = nil
                return .cancel(id: CancelID.search)

            case let .searchEdited(query):
                guard state.search != nil else { return .none }
                state.search?.query = query

                // An empty field is not a question. The last answer goes with the words it belonged
                // to, and the showcase comes back.
                guard !query.isEmpty else {
                    state.search = Search()
                    return .cancel(id: CancelID.search)
                }

                // Typing is the retry: the complaint about the last attempt goes with the first
                // keystroke of the next one.
                state.search?.failed = false

                return .run { [api, clock] send in
                    // The pause is the debounce, inside the same effect as the request, so a
                    // keystroke arriving before it is up cancels the sleep and the request together.
                    // One question in flight, and it is the last one asked.
                    try await clock.sleep(for: Self.searchDebounce)
                    await send(.searched(query, .results(try await api.publicSearch(query))))
                } catch: { _, send in
                    // A guest holds no token, so there is no 401 to defer to the root — an error
                    // here is simply a question that did not land.
                    await send(.searched(query, .failed))
                }
                .cancellable(id: CancelID.search, cancelInFlight: true)

            case let .searched(query, answer):
                // News about a question the guest has already typed past. Cancellation is a request
                // to stop, not a guarantee of silence — a late answer to an abandoned question still
                // lands, and is not the answer to what is on screen.
                guard var search = state.search, search.query == query else { return .none }

                switch answer {
                case let .results(cards):
                    search.failed = false
                    search.asked = query
                    search.results = IdentifiedArray(uniqueElements: cards)
                case .failed:
                    // `asked` does not move and the cards below it do not go: what was on the wall was
                    // true when it arrived, and a later request failing does not unmake it.
                    search.failed = true
                }

                state.search = search
                return .none

            case .signUpTapped:
                return .send(.delegate(.signUpRequested))

            case .delegate:
                return .none
            }
        }
    }
}
