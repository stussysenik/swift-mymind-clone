import ComposableArchitecture

/// What came back from a weave.
///
/// Two outcomes, not one-and-an-error, because the 502 is not an error — it is the backend telling
/// the truth about an LLM: it asked, and nothing came back. There is no fallback behind it *by
/// design* on the server, and there is none here either. A client that answered a failed synthesis
/// with a locally-stitched summary would be inventing the one thing this whole feature exists to
/// get from a model that has actually read the cards.
public enum Woven: Equatable, Sendable {
    case card(Card)
    case unanswered
}

extension FeedReducer {
    /// The cards the user is holding together, to be made into one.
    ///
    /// `nil` is not choosing — the wall is a wall, and a tap on a card opens it. This is a *mode*,
    /// and it is worth being one: while you are picking cards to weave, a tap means "this one too"
    /// and a long press means nothing at all, because neither opening a card nor archiving it is a
    /// sentence you are in the middle of saying.
    public struct Weaving: Equatable, Sendable {
        /// In the order they were chosen. The array is what the contract takes, and the order the
        /// user picked them in is the only order this client has any business claiming.
        public var chosen: [Card.ID] = []

        /// Where the weave is. One field rather than a `weaving` flag beside a `failure` optional,
        /// which would spell four states for a thing that has three (§2: no impossible states).
        public var status: Status = .choosing

        public enum Status: Equatable, Sendable {
            case choosing
            /// The question is out. Nothing is shown in the feed while it is — see `Failure`, and
            /// D22: there is no optimistic card to show, because nothing here knows what it will say.
            case asking
            case refused(Failure)
        }

        /// What became of a weave that did not happen. Three facts, three sentences — the user's next
        /// move is different in each case, and "something went wrong" would tell them none of it.
        public enum Failure: Equatable, Sendable {
            /// The model did not answer (502). The cards are fine; the synthesis simply is not there.
            case unanswered
            case unreachable
            case unexpected
        }

        public init(chosen: [Card.ID] = [], status: Status = .choosing) {
            self.chosen = chosen
            self.status = status
        }

        /// The contract's bound (`minItems: 2`, `maxItems: 12`), which is also the only bound that
        /// makes sense: one card is not a weave, and a dozen is already more than a model can hold in
        /// its head at once.
        public static let least = 2
        public static let most = 12

        /// Whether this is a weave yet. The button is disabled on exactly this answer, so the reducer
        /// is never asked to send a body the server would refuse — the same way the Save button is
        /// disabled on an empty capture.
        public var isWeavable: Bool { (Self.least...Self.most).contains(chosen.count) }

        /// Whether another card can still be taken. At the cap the tiles stop answering, and the bar
        /// says why — a card that silently declines to select is a card the user will tap twice.
        public var isFull: Bool { chosen.count >= Self.most }

        public var asking: Bool { status == .asking }

        public var failure: Failure? {
            guard case let .refused(failure) = status else { return nil }
            return failure
        }

        /// Choosing a card, or letting it go — and, either way, dropping any complaint about the last
        /// attempt. Changing the selection *is* the retry: a refusal that hangs over a question the
        /// user has already changed is noise, exactly as it is in the capture sheet and the search
        /// field.
        mutating func toggle(_ id: Card.ID) {
            status = .choosing

            if let index = chosen.firstIndex(of: id) {
                chosen.remove(at: index)
            } else if !isFull {
                chosen.append(id)
            }
        }
    }

    /// The cards the server says the open card is about.
    ///
    /// It holds ids, not cards: a neighbour can be a card the shelf already has, and a card is held
    /// once (D20). And it holds *whose* neighbours they are, which is what lets an answer about a
    /// card the user has already navigated past be recognised as the stale news it is — the same
    /// guard the search carries, for the same reason.
    ///
    /// There is no `failed` here, and that is deliberate. This is the one question in the app the
    /// *app* asked, not the user: they opened a card, they did not ask what it was like. So a
    /// neighbourhood that never came back simply does not appear — and an absent section claims
    /// nothing, where "Nothing is similar to this" would be a claim, and a false one (§5.2's rule,
    /// pointed at a question nobody put).
    public struct Similar: Equatable, Sendable {
        public var of: Card.ID
        /// In the server's order. It ranked them, and it is the only thing here that has read them.
        public var neighbours: [Card.ID] = []

        public init(of: Card.ID, neighbours: [Card.ID] = []) {
            self.of = of
            self.neighbours = neighbours
        }
    }
}
