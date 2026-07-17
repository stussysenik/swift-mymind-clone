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

        public init() {}

        /// Empty is only honest once the load has landed — never while it is still out.
        public var isEmpty: Bool { status == .loaded && cards.isEmpty }
        public var examined: Card? { examining.flatMap { cards[id: $0] } }
    }

    public enum Action: Equatable {
        /// The showcase appeared.
        case task
        case feedLoaded([Card])
        case feedFailed
        /// A card, opened to read. Not to edit — there is nowhere in this reducer that could.
        case cardTapped(Card.ID)
        case detailDismissed
        /// The guest wants an account. The root turns this into the sign-in screen; the
        /// guest session, holding no token, simply ends.
        case signUpTapped
        case delegate(Delegate)

        public enum Delegate: Equatable {
            case signUpRequested
        }
    }

    /// The showcase page size. One page is the whole guest experience for now — a browse,
    /// not an archive dig — so there is no paging surface and no offset state to carry.
    private static let pageSize = 60

    @Dependency(\.myMindAPI) var api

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
                // Only a card the showcase actually handed us can be opened — a guest has
                // no other way to name one.
                guard state.cards[id: id] != nil else { return .none }
                state.examining = id
                return .none

            case .detailDismissed:
                state.examining = nil
                return .none

            case .signUpTapped:
                return .send(.delegate(.signUpRequested))

            case .delegate:
                return .none
            }
        }
    }
}
