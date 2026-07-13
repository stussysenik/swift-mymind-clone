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

        /// The card the user has open. State, not a view's private business: what you are
        /// looking at is a fact about the app, and the card it points at is the one in `cards` —
        /// so a card that is edited while open is edited *while open*.
        public var examining: Card.ID?

        /// The server's last word on a card's tags, for the cards we have written to.
        ///
        /// This is what an optimistic edit rolls back *to*, and the reason it is the server's last
        /// word rather than the card's is that the card's may itself be a guess the server has
        /// never seen. It starts as the card the shelf handed us — already server truth — and only
        /// ever moves forward when a write comes back confirmed.
        public var agreed: [Card.ID: [String]] = [:]

        /// The card whose tags the server refused. Cleared the moment the user tries again —
        /// a stale complaint about an edit that has since been retried is noise.
        public var tagFailure: Card.ID?

        /// Cards taken off this shelf before the server has agreed to it, and the place each one
        /// sat. The place is the load-bearing half: a card that fails to archive and reappears at
        /// the bottom of the feed has been moved twice, and only one of those moves was the
        /// user's.
        public var departing: [Card.ID: Departure] = [:]

        /// A move the server refused. The card is already back on the shelf by the time this is
        /// set; this is the app saying out loud that it put it there.
        public var moveFailure: MoveFailure?

        /// The move just made, still takeable back.
        ///
        /// Set only once the server has *agreed* to it. "Archived · Undo" is a claim about what the
        /// backend now holds, and offering to take back a write that may never have happened would
        /// be offering to take back nothing — undoing an in-flight write would mean cancelling it,
        /// and cancellation is a request to stop, not a guarantee of silence (D13, D15).
        public var undo: Undo?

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

    /// A card in the act of leaving, and where it was standing when it left.
    public struct Departure: Equatable, Sendable {
        public var card: Card
        public var index: Int
    }

    /// A move the server has *confirmed*, still takeable back — the card, where it stood, and what
    /// was done to it, which is what the toast says out loud.
    public struct Undo: Equatable, Sendable {
        public var card: Card
        public var index: Int
        public var move: Card.Move
    }

    /// What the server would not do. Two things can fail here and they are not the same news: a
    /// move the user made, which leaves the card still on the shelf, and a move they took back,
    /// which leaves it gone again.
    public enum MoveFailure: Equatable, Sendable {
        case move(Card.ID, Card.Move)
        case homecoming(Card.ID)
    }

    public enum Action: Equatable {
        case task
        case lifecycleSelected(Card.Lifecycle)
        case pageLoaded(Outcome)
        /// The user has sent a card to another shelf.
        case moved(Card.ID, Card.Move)
        /// What became of that move.
        case moveSettled(Card.ID, Card.Move, Settlement)
        /// The user has taken the last move back.
        case undoRequested
        /// The offer has stood long enough. An undo for something you did a while ago is clutter
        /// rather than mercy — and the shelves are where a card is taken back from after that.
        case undoExpired
        /// What became of the homecoming.
        case undoSettled(Card.ID, Settlement)
        /// A card was opened, or closed. `nil` closes.
        case examining(Card.ID?)
        /// The tags the user has just said this card should have. The whole set, not a delta.
        case tagsEdited(Card.ID, [String])
        /// What became of the write of *these* tags. Carrying the set is what lets a settlement
        /// that arrives about a set the card has already moved past be recognised as stale news.
        case tagsSettled(Card.ID, [String], Settlement)
    }

    public enum Outcome: Equatable, Sendable {
        case page([Card])
        case failed(Failure)
    }

    /// What became of a write. There is nothing to carry back from a success — the card we
    /// already show *is* the card the server now holds.
    public enum Settlement: Equatable, Sendable {
        case saved
        case refused
    }

    private enum CancelID: Hashable {
        case load
        /// Per card, so an edit to one card never cancels an edit to another.
        case tags(Card.ID)
        case move(Card.ID)
        case undo
    }

    /// How long the offer stands. Long enough to catch the hand that already knows it was wrong,
    /// short enough that it is gone before it becomes furniture.
    static let undoWindow: Duration = .seconds(5)

    @Dependency(\.myMindAPI) var api
    @Dependency(\.continuousClock) var clock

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
                // The writes stay in flight — a card the user archived is a card they archived,
                // and walking away from the shelf is not a change of mind. What they leave behind
                // is the *rollback*: there is no longer a shelf to put the card back onto, so a
                // refusal that arrives now is news about a place the user is not, and the next
                // load of that shelf will show them the truth of it.
                state.departing = [:]
                state.moveFailure = nil
                // An undo is an offer about the shelf you are standing on. Step off it and there is
                // nothing left to take back — the card is on another shelf, which is where it is
                // taken back from now.
                state.undo = nil
                return .merge(.cancel(id: CancelID.undo), load(lifecycle))

            case let .pageLoaded(.page(cards)):
                // A page requested before the user archived a card is still carrying that card.
                // Appending it would let the walk overrule them — the card would reappear on the
                // shelf they had just taken it off, having done nothing wrong.
                state.cards.append(contentsOf: cards.filter { state.departing[$0.id] == nil })
                state.status = .loaded
                return .none

            case let .pageLoaded(.failed(failure)):
                state.status = .failed(failure)
                return .none

            case let .moved(id, move):
                guard let index = state.cards.index(id: id), let card = state.cards[id: id] else {
                    return .none
                }

                // A card you are looking at that is no longer on this shelf is not a card you are
                // looking at. The detail leaves with the card rather than hanging over the hole
                // where it was.
                if state.examining == id { state.examining = nil }

                state.moveFailure = nil
                state.departing[id] = Departure(card: card, index: index)
                state.cards.remove(at: index)

                // The offer to take back the *last* move dies the moment another one is made. An
                // Undo button that puts back a card other than the one that just vanished is a trap.
                state.undo = nil

                // The card leaves the instant the user says so, because that is the truth they
                // just made. The request is how the server finds out, not how we do.
                return .merge(
                    .cancel(id: CancelID.undo),
                    .run { [api] send in
                        try await api.move(id, move)
                        await send(.moveSettled(id, move, .saved))
                    } catch: { error, send in
                        guard !MyMindError.isUnauthorized(error) else { return }
                        await send(.moveSettled(id, move, .refused))
                    }
                    .cancellable(id: CancelID.move(id), cancelInFlight: true)
                )

            case let .moveSettled(id, move, .saved):
                // Nothing to offer back: the user has left the shelf the card departed from, and
                // an undo is an offer about a place they are standing.
                guard let departure = state.departing.removeValue(forKey: id) else { return .none }

                // *Now* the app can say "Archived" and mean it. Not a moment before: the toast is a
                // claim about what the backend holds, and it waits until the backend has said so.
                state.undo = Undo(card: departure.card, index: departure.index, move: move)

                return .run { [clock] send in
                    try await clock.sleep(for: Self.undoWindow)
                    await send(.undoExpired)
                }
                .cancellable(id: CancelID.undo, cancelInFlight: true)

            case .undoExpired:
                state.undo = nil
                return .none

            case .undoRequested:
                guard let undo = state.undo else { return .none }
                state.undo = nil
                state.moveFailure = nil

                // Back where it stood, at once — the same optimism the departure had, pointed the
                // other way.
                state.cards.insert(undo.card, at: min(undo.index, state.cards.count))

                let id = undo.card.id
                let homecoming = state.lifecycle.homecoming
                return .merge(
                    // The offer has been taken. Letting its clock run on would be an expiry with
                    // nothing left to expire.
                    .cancel(id: CancelID.undo),
                    .run { [api] send in
                        // What it takes to put a card back on *this* shelf — not the inverse of the
                        // move, which `restore` cannot express: it clears both marks at once, so a
                        // card returning to the archive has to come home through the feed.
                        for move in homecoming { try await api.move(id, move) }
                        await send(.undoSettled(id, .saved))
                    } catch: { error, send in
                        guard !MyMindError.isUnauthorized(error) else { return }
                        await send(.undoSettled(id, .refused))
                    }
                    .cancellable(id: CancelID.move(id), cancelInFlight: true)
                )

            case .undoSettled(_, .saved):
                return .none

            case let .undoSettled(id, .refused):
                // The card never came home. Leaving it on the shelf would be the app showing the
                // user a card the server does not agree is here — and a half-finished homecoming
                // (restored, but not re-archived) leaves it in the feed, which is a shelf away and
                // the next load of that one will show.
                state.cards.remove(id: id)
                state.moveFailure = .homecoming(id)
                return .none

            case let .moveSettled(id, move, .refused):
                // Nothing to put back — the user has left the shelf the card departed from, and a
                // refusal about a shelf they are no longer standing on changes nothing they can
                // see. The card is still on it, which is exactly what the next load will say.
                guard let departure = state.departing.removeValue(forKey: id) else { return .none }

                // Back where it stood. Pages that landed while the write was in flight can have
                // grown the shelf past that index, and the end of it is then the closest to where
                // it was that the shelf still has.
                state.cards.insert(departure.card, at: min(departure.index, state.cards.count))
                state.moveFailure = .move(id, move)
                return .none

            case let .tagsEdited(id, tags):
                guard let card = state.cards[id: id], card.tags != tags else { return .none }

                // The first write to a card anchors on the card as the server handed it to us —
                // which is, by definition, what the server last agreed its tags were. Later writes
                // do not re-anchor here: they advance the anchor only when the server *confirms*
                // them, below.
                if state.agreed[id] == nil { state.agreed[id] = card.tags }
                state.tagFailure = nil
                state.cards[id: id]?.tags = tags

                // The tag is on the card the instant it is typed, because that is the truth the
                // user just made — the request is how we tell the server about it, not how we
                // find out whether it happened.
                return .run { [api] send in
                    try await api.updateTags(id, tags)
                    await send(.tagsSettled(id, tags, .saved))
                } catch: { error, send in
                    // A 401 is the root's to handle; it is already clearing the session, and a
                    // rollback on a screen about to be replaced would be a flicker with no reader.
                    guard !MyMindError.isUnauthorized(error) else { return }
                    await send(.tagsSettled(id, tags, .refused))
                }
                // The tags are a replacement, so a later edit wholly supersedes an earlier one —
                // there is nothing in the older request worth waiting for. (What we cannot know is
                // whether a cancelled request had already landed server-side; if it had, our anchor
                // is one step staler than the truth, and the next load of the shelf corrects it.)
                .cancellable(id: CancelID.tags(id), cancelInFlight: true)

            case let .tagsSettled(id, tags, .saved):
                // The server has agreed to *this* set, so this set is what a later failure goes
                // back to. Confirmation is the only thing that moves the anchor forward.
                state.agreed[id] = tags
                return .none

            case let .tagsSettled(id, tags, .refused):
                // News about a set the card has already moved past — a write the user overtook
                // before it failed. The edit that superseded it is the one whose fate they are
                // waiting on, and it will speak for itself.
                guard state.cards[id: id]?.tags == tags else { return .none }

                // The tag never reached the user's mind. Leaving it on the card would be the app
                // telling a comfortable lie about what it holds — so the card returns to what the
                // server actually has, and says out loud that it did.
                if let agreed = state.agreed.removeValue(forKey: id) {
                    state.cards[id: id]?.tags = agreed
                }
                state.tagFailure = id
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
