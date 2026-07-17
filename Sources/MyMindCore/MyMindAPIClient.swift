import ComposableArchitecture
import Foundation
import MyMindAPI

/// The single `@Dependency`-registered seam onto the backend.
///
/// Reducers depend on *this*, never on the generated client — which is what lets every
/// feature test run with no network, no keychain and no clock. Endpoint-shaped members
/// (cards, search, weave…) land here as their features do; today it carries the session
/// surface the root reducer needs.
@DependencyClient
public struct MyMindAPIClient: Sendable {
    /// Whether a token survives from a previous launch. Whether the *backend* still
    /// honours it is a different question, answered by the first `/v1` call.
    public var hasSession: @Sendable () -> Bool = { false }

    public var signIn: @Sendable (_ email: String, _ password: String) async throws -> MyMindClient.SignInResult
    public var signUp: @Sendable (_ email: String, _ password: String) async throws -> MyMindClient.SignUpResult
    public var signOut: @Sendable () throws -> Void

    /// One page of one shelf, already in the app's own `Card` shape — the generated type,
    /// with its embeddings and stringly dates, never reaches a reducer.
    public var cards: @Sendable (
        _ lifecycle: Card.Lifecycle,
        _ limit: Int,
        _ offset: Int
    ) async throws -> [Card]

    /// A question, asked of the whole mind. The answer says which cards the words are *in* and which
    /// are merely *about* them — two claims, kept apart from here up (D18).
    public var search: @Sendable (_ query: String) async throws -> Found

    /// The connections the *server* claims, which today are none (task 6.3). The graph itself is
    /// not fetched: it is the cards, and what the cards already say joins them (D19).
    public var graph: @Sendable () async throws -> [Graph.Edge]

    /// A card, made. The client says which of the two things it was handed — a link, or something
    /// the user wrote — and nothing more; what the link turns out to *be* is read off the page by
    /// the backend, never guessed here (D4).
    public var create: @Sendable (_ capture: Capture) async throws -> Card

    /// One card, as the server now has it. The enrichment poll's only question.
    public var card: @Sendable (_ id: Card.ID) async throws -> Card

    /// The card's tags, as the user has just said they should be. A replacement, not a delta —
    /// which is what the contract offers, and what makes a burst of edits converge on the last
    /// one instead of on whichever request happened to land last.
    public var updateTags: @Sendable (_ id: Card.ID, _ tags: [String]) async throws -> Void

    /// A card, sent to another shelf. Three endpoints behind one word, because above this seam
    /// they are one idea: the card is not where it was.
    public var move: @Sendable (_ id: Card.ID, _ move: Card.Move) async throws -> Void

    /// The cards the server says this one is about — its vector index, its ranking, its order.
    ///
    /// The one kind of connection this client will not invent (D19), asked for the one card the user
    /// is actually holding open. It answers about the whole mind, so a neighbour can be sitting on
    /// any shelf — which is a fact about the card and not about this screen (D21).
    public var similar: @Sendable (_ id: Card.ID) async throws -> [Card]

    /// Two to twelve cards, made into one.
    ///
    /// The only connection in this system a person actually asserted — and the only write in this
    /// client whose result *cannot be guessed*: there is no optimistic card to show, because nothing
    /// on this device knows what the synthesis will say (D22).
    public var weave: @Sendable (_ ids: [Card.ID]) async throws -> Woven

    /// One page of the public showcase — the owner's corpus, read without a token. The
    /// guest door (`open-guest-door`). A guest reducer reaches for *this* and never for
    /// `cards`, which needs a session; the two never mix, which is what makes a guest's
    /// read read-only by state rather than by flag.
    public var publicFeed: @Sendable (_ limit: Int, _ offset: Int) async throws -> [Card]

    /// The showcase, questioned without a token. The guest door's search (`open-guest-door`).
    /// One list in the backend's order — the exact/related split stops at the live seam, because
    /// the guest browse has no section to render it into. Another read: a guest still cannot write.
    public var publicSearch: @Sendable (_ query: String) async throws -> [Card]

    /// One showcase card, unauthenticated. The guest detail's only fetch.
    public var publicCard: @Sendable (_ id: Card.ID) async throws -> Card

    /// Fires when the backend rejects our token. The middleware has already cleared it
    /// by the time this arrives — the app's only job is to stop pretending it has a
    /// session. Coalesced to the newest event: a burst of concurrent 401s is still one
    /// trip back to the sign-in screen.
    public var unauthorizedEvents: @Sendable () -> AsyncStream<Void> = { .never }
}

extension MyMindAPIClient: DependencyKey {
    /// Every endpoint is unimplemented here, deliberately: a reducer that reaches for a
    /// call its test didn't stub fails the test instead of quietly hitting the network.
    public static let testValue = MyMindAPIClient()

    public static let liveValue: MyMindAPIClient = {
        let (events, continuation) = AsyncStream.makeStream(
            of: Void.self,
            bufferingPolicy: .bufferingNewest(1)
        )
        let client = MyMindClient(onUnauthorized: { continuation.yield(()) })

        return MyMindAPIClient(
            hasSession: { client.hasSession },
            signIn: { try await client.signIn(email: $0, password: $1) },
            signUp: { try await client.signUp(email: $0, password: $1) },
            signOut: { try client.signOut() },
            cards: { lifecycle, limit, offset in
                try await client.cards(view: lifecycle.wire, limit: limit, offset: offset)
                    .map(Card.init)
            },
            search: { query in
                let found = try await client.search(query: query)
                // Partitioned at the seam, where the wire's `exact_ids` is still in hand. Above here
                // the answer is two answers, and nothing has to remember to keep them apart.
                return Found(
                    cards: found.cards.map(Card.init),
                    exact: Set(found.exact)
                )
            },
            graph: {
                // The wire's `kind` is a free string. An edge whose kind we do not recognise is
                // dropped rather than guessed at: the renderer draws each kind differently because
                // they *mean* different things, and a connection we cannot name is one we cannot
                // honestly draw.
                try await client.graph().compactMap { edge in
                    guard let kind = Graph.Edge.Kind(rawValue: edge.kind) else { return nil }
                    return Graph.Edge(a: edge.a, b: edge.b, kind: kind, weight: edge.weight)
                }
            },
            create: { capture in
                Card(
                    try await client.create(
                        type: capture.wire,
                        url: capture.url?.absoluteString,
                        content: capture.content
                    )
                )
            },
            card: { Card(try await client.card(id: $0)) },
            updateTags: { try await client.updateTags(id: $0, tags: $1) },
            move: { id, move in
                switch move {
                case .archive: try await client.archive(id: id)
                case .trash: try await client.trash(id: id)
                case .restore: try await client.restore(id: id)
                }
            },
            similar: { try await client.similar(id: $0).map(Card.init) },
            weave: { ids in
                switch try await client.weave(cardIDs: ids) {
                case let .woven(card): .card(Card(card))
                case .unanswered: .unanswered
                }
            },
            publicFeed: { limit, offset in
                try await client.publicFeed(limit: limit, offset: offset).map(Card.init)
            },
            publicSearch: { try await client.publicSearch(query: $0).map(Card.init) },
            publicCard: { Card(try await client.publicCard(id: $0)) },
            unauthorizedEvents: { events }
        )
    }()
}

extension DependencyValues {
    public var myMindAPI: MyMindAPIClient {
        get { self[MyMindAPIClient.self] }
        set { self[MyMindAPIClient.self] = newValue }
    }
}
