import ComposableArchitecture

/// What the backend found, and why each card is in the answer.
///
/// Two lists, because they are two different claims. The cards the query's words are literally
/// **in** — a title, a note, a tag — and the cards the embedding says the question is merely
/// **about**. The contract spells that as one array plus a list of ids (`exact_ids`); that is a wire
/// encoding, and it stops at the seam. Above it the distinction is what it actually is: the reason a
/// card is on the screen, which the user is owed and a single undifferentiated wall would not tell
/// them.
public struct Found: Equatable, Sendable {
    public var matches: [Card]
    public var related: [Card]

    public init(matches: [Card] = [], related: [Card] = []) {
        self.matches = matches
        self.related = related
    }

    /// The wire's answer, partitioned: one list of cards, plus the ids of the ones the words are in.
    ///
    /// Each group keeps the backend's own order. It ranked them, and it is the only thing in this
    /// system that has read the cards — re-sorting its answer would be the client second-guessing the
    /// one component that actually knows.
    public init(cards: [Card], exact: Set<Card.ID>) {
        matches = cards.filter { exact.contains($0.id) }
        related = cards.filter { !exact.contains($0.id) }
    }

    public var cards: [Card] { matches + related }
    public var isEmpty: Bool { matches.isEmpty && related.isEmpty }
}

extension FeedReducer {
    /// A question asked of the whole mind.
    ///
    /// It is not a shelf and it is not a filter over one. `GET /v1/search` takes no `view`, so the
    /// answer can carry a card from anywhere — the archive, the trash, a page the walk has not
    /// reached — and the wall shows it wherever it came from. What that costs is stated in D18.
    public struct Search: Equatable, Sendable {
        /// What is in the field, this instant.
        public var query = ""

        /// The question the cards below actually answer.
        ///
        /// It runs behind `query`, because the field is faster than the network — and results for
        /// "swif" are the honest thing to leave on the wall while "swift" is still in flight, rather
        /// than blanking it on every keystroke. It is also what the no-results state names, so the app
        /// never says "nothing matches" about a question it has not finished asking — and it does not
        /// move for a question that *failed*, because a question that failed answered nothing.
        public var asked: String?

        /// The answer, in the backend's order, as ids: the cards the words are in, then the cards
        /// that are merely about them. Ids rather than cards because a card the shelf already holds
        /// is *the shelf's card* — see `found`, and D18.
        public var matches: [Card.ID] = []
        public var related: [Card.ID] = []

        /// The cards of the answer that the shelf does not hold — the archived, the trashed, the ones
        /// the walk has not reached yet. The shelf's card always wins the lookup, so a card that is on
        /// both is read, written and rendered as one card.
        public var found: IdentifiedArrayOf<Card> = []

        /// The question could not be asked. Cleared by the next keystroke, because typing *is* the
        /// retry — a complaint about an attempt the user has already moved past is noise.
        public var failed = false

        public init() {}

        /// Nothing was found — as opposed to nothing having been *asked*, which is a different screen
        /// and must not render as this one.
        public var isEmpty: Bool { matches.isEmpty && related.isEmpty }
    }
}
