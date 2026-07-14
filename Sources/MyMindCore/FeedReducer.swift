import ComposableArchitecture
import MyMindAPI

/// One shelf of cards — the feed, the archive, or the trash — and the walk that fills it.
@Reducer
public struct FeedReducer {
    /// The contract caps a page at 200. Asking for the cap is what keeps a 3k corpus to
    /// ~15 round trips instead of 60.
    static let pageSize = 200

    /// How many pages are in flight at once after the first one has painted.
    ///
    /// Five, because the point is to spend latency in parallel rather than to open as many sockets
    /// as the phone will allow: five covers a 3k corpus in three windows, and `URLSession`'s default
    /// per-host limit is six — asking for more would only queue them behind each other while looking
    /// like it hadn't.
    static let pageWindow = 5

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

        /// What the user is writing, if they are writing. `nil` is the compose sheet closed.
        public var composing: Composing?

        /// Cards the user has made that the server has not yet named. They stand at the head of the
        /// wall — where the card will be the moment it has an id — and they are `Draft`s rather than
        /// `Card`s because a card is a thing the backend holds (D16).
        public var drafts: IdentifiedArrayOf<Draft> = []

        /// The move just made, still takeable back.
        ///
        /// Set only once the server has *agreed* to it. "Archived · Undo" is a claim about what the
        /// backend now holds, and offering to take back a write that may never have happened would
        /// be offering to take back nothing — undoing an in-flight write would mean cancelling it,
        /// and cancellation is a request to stop, not a guarantee of silence (D13, D15).
        public var undo: Undo?

        /// The question being asked of the whole mind, if one is being asked. `nil` is the search
        /// field down, and the wall showing the shelf.
        public var search: Search?

        /// Every card the app has learned about that this shelf does not hold.
        ///
        /// One pen, not one per question, and that is load-bearing rather than tidy. A search reaches
        /// the whole mind and a neighbourhood does too, so both hand back cards from other shelves —
        /// and the neighbours of an open card include cards you can *open*, whose own neighbours you
        /// can open in turn. A pen that belonged to the question would evict the card the user was
        /// standing on the moment they stepped to the next one (D20).
        ///
        /// A card enters once and is never overwritten: a second copy of a card the app is already
        /// holding is not news, and taking it would silently discard a tag the user typed and the
        /// server has not confirmed yet (D13). The shelf's card always wins the lookup, so a card in
        /// both places is still one card — read once, written once, rendered once (D18).
        public var found: IdentifiedArrayOf<Card> = []

        /// The cards the user is holding together to be woven, if they are choosing any. `nil` is a
        /// wall you browse rather than one you are picking from.
        public var weaving: Weaving?

        /// What the server says the open card is about. Goes with the card: one card is open, so one
        /// question is out (D18).
        public var similar: Similar?

        /// The shelf, drawn as what connects it. `nil` is the graph closed.
        ///
        /// Held rather than computed, for two reasons that both matter. `Graph.of` weighs every
        /// *pair* of cards, and a computed property would do that again on every render of every
        /// frame of a sixty-hertz canvas. And a graph is a picture of the mind *at the moment it
        /// was asked for*: rebuilding it under the user because a card's enrichment landed would
        /// re-seed the simulation and throw the layout they are looking at on the floor.
        public var graph: Graph?

        /// What the *server* says connects these cards. Empty, today and every day until
        /// `mymind-api` writes its edge table (task 6.3) — kept in state rather than folded
        /// straight into `graph` so the graph can be rebuilt with them when they arrive late,
        /// which, being a network away, they always will.
        public var serverEdges: [Graph.Edge] = []

        /// A card, wherever the app is holding it.
        ///
        /// Two places, and only two: the shelf, and the pen of cards the shelf has not got. The
        /// shelf's card always wins, so a card that turns up in both is one card — read once, written
        /// once, rendered once (D18, D20).
        public func card(_ id: Card.ID) -> Card? {
            cards[id: id] ?? found[id: id]
        }

        /// Changes a card wherever it lives. Every write in this reducer goes through here, which is
        /// what makes "the tag you typed on a card you found is on the card you had" true by
        /// construction rather than by remembering to update two arrays.
        mutating func write(_ id: Card.ID, _ change: (inout Card) -> Void) {
            if var card = cards[id: id] {
                change(&card)
                cards[id: id] = card
            } else if var card = found[id: id] {
                change(&card)
                found[id: id] = card
            }
        }

        /// Takes cards into the pen — the ones the shelf has not got, and does not already hold.
        ///
        /// Insert-if-absent, never overwrite. A card the app is already holding *is* the card, and a
        /// fresher copy of it arriving as the answer to some other question is not news worth taking:
        /// it would silently roll back a tag the user typed a moment ago and the server has not
        /// confirmed. What keeps a card current is the enrichment poll and the user's own writes,
        /// both of which go through `write` and both of which know about D13.
        mutating func keep(_ cards: [Card]) {
            for card in cards where self.card(card.id) == nil {
                found.append(card)
            }
        }

        /// The cards the search found, in the order it found them — resolved wherever they live.
        public var matches: [Card] { (search?.matches ?? []).compactMap(card) }
        public var related: [Card] { (search?.related ?? []).compactMap(card) }

        /// The neighbours of the open card, in the server's order.
        public var neighbours: [Card] { (similar?.neighbours ?? []).compactMap(card) }

        /// The moves offered on a card.
        ///
        /// A fact about **where the card is**, not about which screen you are looking at — which is
        /// what D18 was really saying, one level up. The shelf's moves belong to the cards the shelf
        /// holds. A card that came back from a search, or was named as a neighbour of an open card,
        /// is not standing on this shelf and may not be standing on any: offering to archive it would
        /// be the app guessing, and the guess is a 404 waiting to happen.
        ///
        /// Stated this way it also closes a hole the old screen-shaped rule left open: a neighbour
        /// from the *archive*, opened from a card on the feed, would otherwise have been offered the
        /// feed's moves (D21). The contract does say where a card lives (`archived_at`,
        /// `deleted_at`); reading it is the one change that would give every one of these cards its
        /// moves back, and it is still task 5.3.
        ///
        /// And nothing is on offer while the user is choosing cards to weave: a long press in the
        /// middle of picking is not a move, it is the wrong sentence entirely.
        public func moves(for id: Card.ID) -> [Card.Move] {
            guard weaving == nil, cards[id: id] != nil else { return [] }
            return lifecycle.moves
        }

        public var examined: Card? {
            examining.flatMap(card)
        }

        /// Nothing is open. The neighbourhood goes with the card — it was a question *about* the
        /// card, and there is no longer a card for it to be about. (The effect that was asking is
        /// cancelled alongside; a `mutating` cannot do that, and the two callers below both do.)
        mutating func close() {
            examining = nil
            similar = nil
        }

        /// The palette, open for authoring. `nil` is the editor closed.
        ///
        /// The *theme* does not live here — it lives at the root, shared (D26). What lives here is
        /// only the fact that the user is looking at it, which is a fact about this screen.
        public var theming: ThemeReducer.State?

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

    /// The compose sheet: what the user has typed, and whether the last thing they typed was
    /// refused. The text is state rather than the field's own business precisely because of that
    /// second half — a refusal has to be able to hand it back.
    public struct Composing: Equatable, Sendable {
        public var text: String = ""
        public var refused = false

        public init(text: String = "", refused: Bool = false) {
            self.text = text
            self.refused = refused
        }

        /// What this would save, if it would save anything. `nil` is an empty box — and it is what
        /// the Save button is disabled on, so the reducer is never asked to save nothing.
        public var capture: Capture? { Capture(text: text) }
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
        /// The compose sheet: opened, closed, typed into, and sent.
        case captureOpened
        case captureDismissed
        case captureEdited(String)
        case captureSubmitted
        /// What became of the save.
        case captureSettled(Draft.ID, Creation)
        /// The palette, opened on the appearance the user is actually looking at (D25).
        case themeOpened(Appearance)
        case theme(ThemeReducer.Action)
        /// The graph, opened and closed.
        case graphOpened
        case graphDismissed
        /// The edges the server claims. Additive: not getting them is not a broken graph.
        case graphEdges([Graph.Edge])
        /// The search field, raised and lowered, and typed into.
        case searchOpened
        case searchDismissed
        case searchEdited(String)
        /// What the mind had to say — about *this* question, which is carried so that an answer the
        /// user has already typed past can be recognised as the stale news it is.
        case searched(String, Answer)
        /// The server has finished reading a card, and this is the card it ended up with.
        case enriched(Card)
        /// A card was opened, or closed. `nil` closes.
        case examining(Card.ID?)
        /// What the server says the card the user has open is about. Carries whose neighbours these
        /// are, so an answer about a card they have since navigated past is recognised as stale.
        /// Empty is what a failure sends, too — see `Similar`.
        case neighbours(Card.ID, [Card])
        /// Choosing cards to weave: begun, abandoned, and a card taken or let go.
        case weaveOpened
        case weaveDismissed
        case weaveToggled(Card.ID)
        /// The user has asked for the cards they chose to be made into one.
        case weaveSubmitted
        /// What became of that. There is no optimism to settle here — until this lands, the card does
        /// not exist even in principle (D22).
        case weaveSettled(WeaveOutcome)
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

    /// What became of a save. Success carries the card, because unlike every other write in here the
    /// card is *new* — the draft never had an id to give, and the server's answer is the first time
    /// anything knows what this card is called.
    public enum Creation: Equatable, Sendable {
        case created(Card)
        case refused
    }

    /// What the mind had to say. A failed search is not an empty one — "nothing matches" is a fact
    /// about the corpus, and a request that never landed is a fact about the network.
    public enum Answer: Equatable, Sendable {
        case found(Found)
        case failed
    }

    /// What became of a weave: the card, or the reason there isn't one.
    public enum WeaveOutcome: Equatable, Sendable {
        case woven(Card)
        case failed(Weaving.Failure)
    }

    private enum CancelID: Hashable {
        case load
        /// Per card, so an edit to one card never cancels an edit to another.
        case tags(Card.ID)
        case move(Card.ID)
        case undo
        /// Shared by every card being waited on, so leaving the shelf stops all of them at once.
        /// They do not cancel each other: nothing here is `cancelInFlight`.
        case enrichment
        /// One question at a time, and it is the last one asked. Everything §5 promises falls out of
        /// this one id being shared and `cancelInFlight`.
        case search
        /// Closing the graph stops the ask for the server's edges: they are only ever merged into a
        /// graph that is on screen.
        case graph
        /// One card is open, so one neighbourhood is out — and it is the open card's. Shared and
        /// `cancelInFlight`, exactly as the search is, and for exactly the same reason.
        case similar
        /// A weave the user walked away from is a weave nobody is waiting on.
        case weave
    }

    /// How long the field waits for the hand to stop.
    ///
    /// A quarter of a second is about a keystroke and a half of a fast typist: long enough that a
    /// typed word is one question rather than five, short enough that the wall feels like it is
    /// answering *you* rather than catching up with you.
    static let searchDebounce: Duration = .milliseconds(250)

    /// How often we ask after a card, and for how long. Enrichment is a fetch and an inference —
    /// seconds, not minutes — so a two-second tick fills the card in while the user is still looking
    /// at it, and a minute of asking is well past the point where the answer was coming.
    static let enrichmentInterval: Duration = .seconds(2)
    static let enrichmentAttempts = 30

    /// How long the offer stands. Long enough to catch the hand that already knows it was wrong,
    /// short enough that it is gone before it becomes furniture.
    static let undoWindow: Duration = .seconds(5)

    @Dependency(\.myMindAPI) var api
    @Dependency(\.continuousClock) var clock
    @Dependency(\.uuid) var uuid

    public init() {}

    public var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case .task:
                return load(state.lifecycle)

            case let .examining(id):
                state.examining = id

                // The card is closed, so the question about it is not worth asking. Nothing is out,
                // and nothing is held.
                guard let id else {
                    state.similar = nil
                    return .cancel(id: CancelID.similar)
                }

                // The section goes the instant the card does, rather than lingering over the next
                // card with the last one's neighbours in it — which is what a shared `cancelInFlight`
                // id buys and a per-card one would not.
                state.similar = Similar(of: id)

                return .run { [api] send in
                    await send(.neighbours(id, try await api.similar(id)))
                } catch: { error, send in
                    guard !MyMindError.isUnauthorized(error) else { return }
                    // The app asked this question, not the user. They opened a card; they did not ask
                    // what it was like. So a neighbourhood that never came back is not a failure the
                    // screen owes them a sentence about — it is a section that simply is not there,
                    // and an absent section claims nothing.
                    await send(.neighbours(id, []))
                }
                .cancellable(id: CancelID.similar, cancelInFlight: true)

            case let .neighbours(id, cards):
                // News about a card the user has already navigated past — they stepped from one
                // neighbour to the next while this was in flight. Cancellation is a request to stop,
                // not a guarantee of silence (D13).
                guard state.similar?.of == id else { return .none }

                // A neighbour can be on any shelf — the backend answers about the whole mind, and it
                // really does hand back archived cards. The ones this shelf has not got are kept, so
                // they can be opened; the ones it has are already the shelf's, and stay the shelf's.
                state.keep(cards)
                state.similar?.neighbours = cards.map(\.id)

                // A neighbour the backend is still reading is a card we are still waiting on, wherever
                // we came across it (§4.2).
                return .merge(cards.map(watch))

            case let .themeOpened(appearance):
                state.theming = ThemeReducer.State(appearance: appearance)
                return .none

            case .theme(.delegate(.done)):
                state.theming = nil
                return .none

            case .theme:
                return .none

            case .graphOpened:
                // Drawn from the cards on the shelf, because the cards are where the connections
                // actually are: a tag they share, a weave that named them. `GET /v1/graph` is asked
                // for the one kind this client will not invent — and it has never yet had one to
                // give (D19).
                state.graph = Graph.of(state.cards.elements).merging(state.serverEdges)

                return .run { [api] send in
                    await send(.graphEdges(try await api.graph()))
                } catch: { error, send in
                    guard !MyMindError.isUnauthorized(error) else { return }
                    // The server's edges are *additive*. Failing to get them does not leave the
                    // user with a broken graph — it leaves them with the graph their own cards
                    // describe, which is the whole of it today in any case. There is nothing here
                    // worth interrupting them to say.
                    await send(.graphEdges([]))
                }
                .cancellable(id: CancelID.graph, cancelInFlight: true)

            case let .graphEdges(edges):
                state.serverEdges = edges
                // Late is the only way they can arrive — they are a network away. The graph is
                // rebuilt around them rather than waiting on them, which is why the picture is up
                // before the request is back.
                state.graph = state.graph.map { Graph.of($0.nodes).merging(edges) }
                return .none

            case .graphDismissed:
                state.graph = nil
                return .cancel(id: CancelID.graph)

            case .searchOpened:
                // Raising a field that is already up is not a new question. SwiftUI drives a
                // presentation binding by *setting* it, and it sets it again on renders where nothing
                // has changed — so an open that wiped the search would wipe the words the user was in
                // the middle of typing, on the very keystroke they typed them.
                guard state.search == nil else { return .none }
                state.search = Search()
                return .none

            case .searchDismissed:
                // The question goes, and with it the answer: the ids the wall was packing. The
                // *cards* stay in the pen, and that is not a leak — the pen is not a screen. Nothing
                // renders it; it is only where a card lives when the shelf is not holding it, and one
                // of those cards may well be the card the user is standing on right now (D20).
                state.search = nil
                return .cancel(id: CancelID.search)

            case let .searchEdited(query):
                guard state.search != nil else { return .none }
                state.search?.query = query

                // An empty field is not a question. Nothing is asked, and the last answer goes with
                // the words it belonged to — leaving results up under an empty field would be the app
                // showing the user the answer to a question no longer on screen.
                guard !query.isEmpty else {
                    state.search = Search()
                    return .cancel(id: CancelID.search)
                }

                // Typing *is* the retry. The complaint about the last attempt goes with the first
                // keystroke of the next one, rather than sitting over a question that has moved on.
                state.search?.failed = false

                return .run { [api, clock] send in
                    // The pause *is* the debounce, and it is inside the same effect as the request —
                    // so a keystroke arriving before it is up cancels the sleep and the request
                    // together. There is therefore only ever one question in flight and it is the
                    // last one asked, which is why answers cannot arrive out of order rather than
                    // being sorted back into it after the fact.
                    try await clock.sleep(for: Self.searchDebounce)
                    await send(.searched(query, .found(try await api.search(query))))
                } catch: { error, send in
                    // A 401 is the root's to handle, and a cancellation never reaches here at all.
                    guard !MyMindError.isUnauthorized(error) else { return }
                    await send(.searched(query, .failed))
                }
                .cancellable(id: CancelID.search, cancelInFlight: true)

            case let .searched(query, answer):
                // News about a question the user has already typed past. Cancellation is a request to
                // stop, not a guarantee of silence (D13) — an answer that was already on its way when
                // the next keystroke cancelled it still lands, and it is not the answer to what is on
                // screen. The question they are waiting on is still out, and it will speak for itself.
                guard var search = state.search, search.query == query else { return .none }

                switch answer {
                case let .found(found):
                    search.failed = false
                    search.asked = query
                    search.matches = found.matches.map(\.id)
                    search.related = found.related.map(\.id)
                    // A card the shelf already holds is *the shelf's* card; the search only names it.
                    // What is kept is what nothing else is holding — the archived, the trashed, the
                    // pages the walk has not reached — so no card is ever held twice (D18, D20).
                    state.keep(found.cards)

                case .failed:
                    search.failed = true
                    // `asked` does not move, and the cards below it do not go. It names the question
                    // the wall is actually answering — and this question answered nothing. What is on
                    // the wall was true when it arrived, and taking it away because a *later* request
                    // failed would cost the user something they had.
                }

                state.search = search

                // A card the backend is still reading is a card we are still waiting on — and where
                // we happened to *find* it is not a fact about the card (§4.2).
                return .merge(state.found.map(watch))

            case .captureOpened:
                state.composing = Composing()
                return .none

            case .captureDismissed:
                state.composing = nil
                return .none

            case let .captureEdited(text):
                // Typing *is* the retry. The complaint about the last attempt goes with the first
                // keystroke of the next one, rather than sitting under a field that has since moved
                // on from what it is complaining about.
                state.composing?.text = text
                state.composing?.refused = false
                return .none

            case .captureSubmitted:
                guard let capture = state.composing?.capture else { return .none }
                state.composing = nil

                // The card stands in the feed the instant the user says save, because that is the
                // truth they just made. What the server has yet to do is *name* it — and until it
                // has, the thing on screen is a draft rather than a card, because there is nothing
                // to address a word about it to (D16).
                let draft = Draft(id: uuid(), capture: capture)
                state.drafts.insert(draft, at: 0)

                return .run { [api] send in
                    let card = try await api.create(capture)
                    await send(.captureSettled(draft.id, .created(card)))
                } catch: { error, send in
                    guard !MyMindError.isUnauthorized(error) else { return }
                    await send(.captureSettled(draft.id, .refused))
                }

            case let .captureSettled(id, .created(card)):
                // The user has walked off the shelf this card was made for. It is still made — and
                // the next load of the feed is where they will meet it.
                guard state.drafts.remove(id: id) != nil else { return .none }

                // The head of the feed, which is where the backend keeps it too: the shelf comes
                // back newest first, so the card the user just made is the card they just saw.
                state.cards.insert(card, at: 0)
                return watch(card)

            case let .captureSettled(id, .refused):
                guard let draft = state.drafts.remove(id: id) else { return .none }

                // The card goes, because it never was. What the user *wrote* does not: it comes back
                // in the sheet, in their own words, one tap away from being tried again. A capture
                // that eats the thing you typed is worse than one that fails.
                state.composing = Composing(text: draft.capture.text, refused: true)
                return .none

            case .weaveOpened:
                // The same guard the search field carries, for the same reason: SwiftUI drives a
                // presentation binding by *setting* it, including on renders where nothing changed,
                // and an open that started the selection over would throw away the cards the user had
                // already picked.
                guard state.weaving == nil else { return .none }
                state.weaving = Weaving()
                return .none

            case .weaveDismissed:
                state.weaving = nil
                return .cancel(id: CancelID.weave)

            case let .weaveToggled(id):
                // Only a card the shelf is actually holding. The wall the user is picking from is the
                // shelf, and a weave is a sentence about cards that are in front of them.
                guard state.cards[id: id] != nil else { return .none }
                state.weaving?.toggle(id)
                return .none

            case .weaveSubmitted:
                guard let weaving = state.weaving, weaving.isWeavable else { return .none }
                state.weaving?.status = .asking

                // Nothing is inserted in the feed, and that is the whole of D22. A capture is a fact
                // the user made — the card is theirs the instant they say save, and the POST is only
                // how the server finds out. A weave is a *question*, and its answer does not exist
                // yet, not even in principle: no card on this device knows what the synthesis will
                // say. There is nothing honest to show, so nothing is shown.
                return .run { [api] send in
                    switch try await api.weave(weaving.chosen) {
                    case let .card(card):
                        await send(.weaveSettled(.woven(card)))
                    case .unanswered:
                        await send(.weaveSettled(.failed(.unanswered)))
                    }
                } catch: { error, send in
                    guard !MyMindError.isUnauthorized(error) else { return }
                    await send(
                        .weaveSettled(.failed(MyMindError.isUnreachable(error) ? .unreachable : .unexpected))
                    )
                }
                .cancellable(id: CancelID.weave, cancelInFlight: true)

            case let .weaveSettled(.woven(card)):
                // The user walked off the shelf, or out of the selection, while their mind was being
                // made up. The card is still made — the next load of the feed is where they meet it.
                guard state.weaving != nil else { return .none }

                state.weaving = nil
                // The head of the feed, where the backend keeps it too: the shelf comes back newest
                // first, so the card they just made is the card they just saw.
                state.cards.insert(card, at: 0)

                // And it opens. A weave is the one card in this app the user asked a question to get
                // — leaving it face-down on the wall would be answering them and not saying so.
                // Opening it is what asks for its neighbours, and a woven card's neighbours are the
                // cards it was woven from, which is a rather good place to land.
                return .merge(
                    watch(card),
                    .send(.examining(card.id))
                )

            case let .weaveSettled(.failed(failure)):
                guard state.weaving != nil else { return .none }

                // The cards the user chose are still chosen. A failure that also cleared the
                // selection would charge them for the server's silence — and the retry is one tap,
                // on the very cards they picked. No local synthesis is attempted, here or anywhere:
                // the backend has no fallback by design, and neither does this.
                state.weaving?.status = .refused(failure)
                return .none

            case let .enriched(card):
                // A card that left the shelf while we were waiting on it does not come back for
                // this. The poll is a *read*, and a read does not get to overrule a move.
                guard let showing = state.card(card.id) else { return .none }

                var landed = card
                // An edit the user has made and the server has not yet confirmed is not the poll's
                // to undo — the read may well have been taken before the write arrived. A card that
                // silently loses the tag you just typed is the exact lie D13 exists to prevent, so
                // the unconfirmed edit stands and settles on its own terms.
                if let agreed = state.agreed[card.id], showing.tags != agreed {
                    landed.tags = showing.tags
                }

                state.write(card.id) { $0 = landed }
                return .none

            case let .lifecycleSelected(lifecycle):
                guard lifecycle != state.lifecycle else { return .none }
                // Whatever you were looking at is not on this shelf.
                state.close()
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
                // A draft is a card being made *for the feed*. Off the feed it has nowhere to stand,
                // so it stops standing — the POST is already gone and the card will be there when
                // the user comes back to the shelf it was made for.
                state.drafts = []
                // A search is a question about the whole mind; a shelf is a place you have gone to
                // look. Going there ends the question — and it has to, because the answer was
                // resolved against the shelf that is now being torn down: half its cards would
                // resolve to nothing and quietly vanish from the wall.
                state.search = nil
                // The pen goes with them. It is the cards *this* shelf did not hold, and there is no
                // longer a this shelf — every question that put a card in it has just been ended, and
                // keeping them would be the app hoarding the answers to questions nobody asked.
                state.found = []
                // A weave is a sentence about cards in front of you. Walk away from them and there is
                // no sentence — and the cards chosen are cards on a shelf you have left.
                state.weaving = nil
                // And nothing on this shelf is worth waiting on any more: the cards being waited on
                // are gone from the screen, so the asking stops with them.
                return .merge(
                    .cancel(id: CancelID.undo),
                    .cancel(id: CancelID.enrichment),
                    .cancel(id: CancelID.search),
                    .cancel(id: CancelID.similar),
                    .cancel(id: CancelID.weave),
                    load(lifecycle)
                )

            case let .pageLoaded(.page(cards)):
                // A page requested before the user archived a card is still carrying that card.
                // Appending it would let the walk overrule them — the card would reappear on the
                // shelf they had just taken it off, having done nothing wrong.
                let landed = cards.filter { state.departing[$0.id] == nil }
                state.cards.append(contentsOf: landed)
                state.status = .loaded

                // A card can be pending because it was made on this device a second ago — or on
                // another one, or because the app was killed while the backend was still reading it.
                // The rule does not care which: a card the server is still reading is a card we are
                // still waiting on, and where it came from is not a fact about the card.
                return .merge(landed.map(watch))

            case let .pageLoaded(.failed(failure)):
                state.status = .failed(failure)
                return .none

            case let .moved(id, move):
                guard let index = state.cards.index(id: id), let card = state.cards[id: id] else {
                    return .none
                }

                // A card you are looking at that is no longer on this shelf is not a card you are
                // looking at. The detail leaves with the card rather than hanging over the hole
                // where it was — and the question about its neighbours leaves with the detail.
                let closing = state.examining == id
                if closing { state.close() }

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
                    closing ? .cancel(id: CancelID.similar) : .none,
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
                guard let card = state.card(id), card.tags != tags else { return .none }

                // The first write to a card anchors on the card as the server handed it to us —
                // which is, by definition, what the server last agreed its tags were. Later writes
                // do not re-anchor here: they advance the anchor only when the server *confirms*
                // them, below.
                if state.agreed[id] == nil { state.agreed[id] = card.tags }
                state.tagFailure = nil
                state.write(id) { $0.tags = tags }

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
                guard state.card(id)?.tags == tags else { return .none }

                // The tag never reached the user's mind. Leaving it on the card would be the app
                // telling a comfortable lie about what it holds — so the card returns to what the
                // server actually has, and says out loud that it did.
                if let agreed = state.agreed.removeValue(forKey: id) {
                    state.write(id) { $0.tags = agreed }
                }
                state.tagFailure = id
                return .none
            }
        }
        .ifLet(\.theming, action: \.theme) {
            ThemeReducer()
        }
    }

    /// Waits on the backend to finish reading a card, and hands over the card it ends up with.
    ///
    /// There is no state machine here, because `pending` is a fact the server owns and the client's
    /// only move is to ask again. Three things that asking gets right:
    ///
    /// A card that is *not* pending is not waited on — that is the guard, and it is why this can be
    /// called on every card of every page without thinking about it.
    ///
    /// A failed ask is not a failed enrichment. The tick after it simply asks again: a card is not
    /// broken because a request was, and the server's word on it is still coming.
    ///
    /// And the asking is bounded. A card still pending after a minute is not pending because we
    /// stopped asking, and a client that polls forever is a client that never lets the radio sleep.
    /// We stop asking without pretending to know anything — the card still says it is being read,
    /// because that is the last thing the server said about it, and the next load of the shelf asks
    /// the question again.
    private func watch(_ card: Card) -> Effect<Action> {
        guard card.enrichment == .pending else { return .none }

        return .run { [api, clock] send in
            for _ in 0..<Self.enrichmentAttempts {
                try await clock.sleep(for: Self.enrichmentInterval)

                guard let read = try? await api.card(card.id) else { continue }
                guard read.enrichment != .pending else { continue }

                await send(.enriched(read))
                return
            }
        }
        .cancellable(id: CancelID.enrichment)
    }

    /// Walks the shelf, and gets the whole of it onto the device as fast as the network will give it
    /// up.
    ///
    /// The first page is asked for **alone**, because it is the only page anybody is waiting on: it
    /// paints, and until it has, nothing else is worth a round trip. From then on the situation is
    /// different — the shelf is a fixed corpus and the only thing standing between the user and all
    /// of it is latency — so the remaining pages are asked for `pageWindow` at a time. A 3k corpus is
    /// fifteen pages: end to end that is fifteen round trips asked one after another, and three
    /// asked in windows. On a phone, where a round trip is a hundred milliseconds of radio rather
    /// than a millisecond of loopback, that is the difference between a feed that is *there* and one
    /// the user can watch filling in.
    ///
    /// The pages are handed on **in order**, whatever order they come back in. The shelf has an
    /// order — newest first — and the wall is packed in that order, so a page appended out of turn
    /// would put the corpus on screen in an arrangement the backend never said and shuffle it on the
    /// next load. Waiting for a window before painting it is a few milliseconds; getting the order
    /// wrong is visible.
    ///
    /// The window is speculative past the end of the shelf, and that is fine and deliberate: pages
    /// beyond the last one come back empty rather than wrong, and an empty page is the cheapest
    /// answer the backend can give. That is what we spend to avoid a round trip spent *asking
    /// whether* to ask.
    private func load(_ lifecycle: Card.Lifecycle) -> Effect<Action> {
        .run { [api] send in
            // The page the screen is waiting on.
            let first = try await api.cards(lifecycle, Self.pageSize, 0)
            await send(.pageLoaded(.page(first)))

            // A short first page is the whole shelf.
            guard first.count == Self.pageSize else { return }

            var offset = Self.pageSize
            while true {
                let window = try await withThrowingTaskGroup(of: (Int, [Card]).self) { group in
                    for index in 0..<Self.pageWindow {
                        let at = offset + index * Self.pageSize
                        group.addTask { (index, try await api.cards(lifecycle, Self.pageSize, at)) }
                    }

                    var pages = [[Card]](repeating: [], count: Self.pageWindow)
                    for try await (index, page) in group { pages[index] = page }
                    return pages
                }

                for page in window where !page.isEmpty {
                    await send(.pageLoaded(.page(page)))
                }

                // A page that came back short is the end of the shelf — and everything we asked for
                // after it was past the end, which is exactly why it came back empty.
                guard window.allSatisfy({ $0.count == Self.pageSize }) else { return }
                offset += Self.pageWindow * Self.pageSize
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
