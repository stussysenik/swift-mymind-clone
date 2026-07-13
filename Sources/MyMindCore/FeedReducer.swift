import ComposableArchitecture
import MyMindAPI

/// One shelf of cards — the feed, the archive, or the trash — and the walk that fills it.
@Reducer
public struct FeedReducer {
    /// The contract caps a page at 200. Asking for the cap is what keeps a 3k corpus to
    /// ~15 round trips instead of 60.
    static let pageSize = 200

    public enum Failure: Equatable, Sendable {
        /// The backend never answered. Retryable, and not the user's fault.
        case unreachable
        case unexpected
    }

    public enum Status: Equatable, Sendable {
        /// Genuinely nothing to show yet — which is not the same as "no cards", and must
        /// not render as it.
        case loading
        case loaded
        /// A page failed. Any pages that already landed stay on screen: a half-loaded
        /// corpus is still the user's, and blanking it would be a lie about what we know.
        case failed(Failure)
    }

    @ObservableState
    public struct State: Equatable, Sendable {
        public var lifecycle: Card.Lifecycle
        public var cards: IdentifiedArrayOf<Card>
        public var status: Status

        /// The medium the user is examining. State, not a view's private business: what you are
        /// looking at is a fact about the app, and the card it points at is the one in `cards` —
        /// so a card that is edited while open is edited *while open*.
        public var examining: Card.ID?

        public var examined: Card? {
            examining.flatMap { cards[id: $0] }
        }

        public init(
            lifecycle: Card.Lifecycle = .active,
            cards: IdentifiedArrayOf<Card> = [],
            status: Status = .loading,
            examining: Card.ID? = nil
        ) {
            self.lifecycle = lifecycle
            self.cards = cards
            self.status = status
            self.examining = examining
        }

        /// An empty shelf is a fact we have established, not a screen we are still loading.
        public var isEmpty: Bool { status == .loaded && cards.isEmpty }

        public var failure: Failure? {
            guard case let .failed(failure) = status else { return nil }
            return failure
        }
    }

    public enum Action: Equatable {
        case task
        case lifecycleSelected(Card.Lifecycle)
        case pageLoaded(Outcome)
        /// A medium was opened, or closed. `nil` closes.
        case examining(Card.ID?)
    }

    public enum Outcome: Equatable, Sendable {
        case page([Card])
        case failed(Failure)
    }

    private enum CancelID { case load }

    @Dependency(\.myMindAPI) var api

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return load(state.lifecycle)

            case let .examining(id):
                state.examining = id
                return .none

            case let .lifecycleSelected(lifecycle):
                guard lifecycle != state.lifecycle else { return .none }
                // Whatever you were looking at is not on this shelf.
                state.examining = nil
                // The old shelf's cards are not this shelf's cards. Leaving them up while
                // the new ones load would show the user their archive labelled as their
                // feed — briefly, and wrongly.
                state.lifecycle = lifecycle
                state.cards = []
                state.status = .loading
                return load(lifecycle)

            case let .pageLoaded(.page(cards)):
                state.cards.append(contentsOf: cards)
                state.status = .loaded
                return .none

            case let .pageLoaded(.failed(failure)):
                state.status = .failed(failure)
                return .none
            }
        }
    }

    /// Walks the shelf page by page, sending each one as it lands: the first page paints
    /// immediately and the rest fill in behind it, so no screen ever waits on a corpus.
    private func load(_ lifecycle: Card.Lifecycle) -> Effect<Action> {
        .run { [api] send in
            var offset = 0
            while true {
                let page = try await api.cards(lifecycle, Self.pageSize, offset)
                await send(.pageLoaded(.page(page)))
                // A short page is the last page. A full one might not be, so we ask again.
                guard page.count == Self.pageSize else { return }
                offset += page.count
            }
        } catch: { error, send in
            // A 401 is not the feed's to report. The middleware has already cleared the
            // token and the root reducer is on its way back to sign-in; an error banner on
            // a screen that is about to be replaced tells the user nothing true.
            guard !MyMindError.isUnauthorized(error) else { return }
            await send(.pageLoaded(.failed(MyMindError.isUnreachable(error) ? .unreachable : .unexpected)))
        }
        // Switching shelves mid-walk must not let the old shelf's pages land in the new
        // one's grid.
        .cancellable(id: CancelID.load, cancelInFlight: true)
    }
}
