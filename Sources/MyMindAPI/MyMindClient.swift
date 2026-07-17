import Foundation
import OpenAPIRuntime
import OpenAPIURLSession

/// The app's single seam onto `mymind-api`.
///
/// Everything below `client` is generated from the contract; this type only owns the
/// two things generation can't: where the backend is, and what a session is.
public struct MyMindClient: Sendable {
    /// The generated client. Feature code calls this directly — `getV1Cards`,
    /// `getV1Search`, `postV1Weave` — and gets `Components.Schemas.Card` back from
    /// all of them.
    public let client: Client
    private let tokens: any TokenStore

    public init(
        serverURL: URL = MyMindConfiguration.serverURL(),
        tokens: any TokenStore = KeychainTokenStore(),
        transport: any ClientTransport = URLSessionTransport(),
        onUnauthorized: @escaping @Sendable () -> Void = {}
    ) {
        self.tokens = tokens
        self.client = Client(
            serverURL: serverURL,
            transport: transport,
            middlewares: [BearerMiddleware(tokens: tokens, onUnauthorized: onUnauthorized)]
        )
    }

    /// A restored session is just a token we still hold. Whether the backend still
    /// honours it is answered by the first `/v1` call — a 401 there clears it.
    public var hasSession: Bool { tokens.token() != nil }

    public enum SignInResult: Equatable {
        case signedIn
        case invalidCredentials
    }

    /// Exchanges credentials for a Surreal JWT and stores it. A wrong password is a
    /// normal outcome (`.invalidCredentials`), not an error to throw — the sign-in
    /// screen renders it. Only a genuinely broken call throws.
    public func signIn(email: String, password: String) async throws -> SignInResult {
        let response = try await client.postV1AuthSignin(
            body: .json(.init(email: email, password: password))
        )

        switch response {
        case .ok(let ok):
            try tokens.store(try ok.body.json.token)
            return .signedIn
        case .unauthorized:
            return .invalidCredentials
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    public enum SignUpResult: Equatable {
        case signedIn
        case emailTaken
    }

    public func signUp(email: String, password: String) async throws -> SignUpResult {
        let response = try await client.postV1AuthSignup(
            body: .json(.init(email: email, password: password))
        )

        switch response {
        case .ok(let ok):
            try tokens.store(try ok.body.json.token)
            return .signedIn
        case .conflict:
            return .emailTaken
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    public func signOut() throws {
        try tokens.clear()
    }

    /// One page of one shelf. Paging is the caller's business — this asks exactly what it
    /// was told to ask and returns exactly what came back.
    public func cards(
        view: Operations.getV1Cards.Input.Query.viewPayload,
        limit: Int,
        offset: Int
    ) async throws -> [Components.Schemas.Card] {
        let response = try await client.getV1Cards(
            query: .init(
                view: view,
                limit: .init(value2: Double(limit)),
                offset: .init(value2: Double(offset))
            )
        )

        switch response {
        case .ok(let ok):
            return try ok.body.json.cards
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// Asks the whole mind a question.
    ///
    /// There is no `view` here, and that is the contract speaking rather than an omission: a search
    /// reaches every card the user has, on whatever shelf it happens to sit. What comes back is one
    /// list plus the ids of the cards the words are literally *in* — the rest are what the embedding
    /// says the question is *about*, which is a different claim and the caller is told which is which.
    ///
    /// `q` is `minLength: 1`. An empty question is not asked.
    public func search(query: String) async throws -> (cards: [Components.Schemas.Card], exact: [String]) {
        let response = try await client.getV1Search(query: .init(q: query))

        switch response {
        case .ok(let ok):
            let found = try ok.body.json
            return (found.cards, found.exact_ids)
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// The public showcase feed — one page of the showcase owner's corpus, served
    /// without a token. The guest door's read surface (`open-guest-door`): there is no
    /// `view` and no shelf, because the server serves exactly one curated corpus and
    /// this asks for a page of it. A guest holds no session, so nothing here touches the
    /// keychain or the Bearer header.
    public func publicFeed(limit: Int, offset: Int) async throws -> [Components.Schemas.Card] {
        let response = try await client.getV1PublicFeed(
            query: .init(
                limit: .init(value2: Double(limit)),
                offset: .init(value2: Double(offset))
            )
        )

        switch response {
        case .ok(let ok):
            return try ok.body.json.cards
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// The public showcase, questioned. The guest door's search (`open-guest-door`).
    ///
    /// Same call as `search` with the token taken away — and with the exact/related split taken
    /// away too. The contract still sends `exact_ids`, but the guest browse has no two-section
    /// wall to spend that distinction on, so it stops here: what comes back is one list of cards
    /// in the backend's own order. A GET, like every guest call — a question is not a write.
    ///
    /// `q` is `minLength: 1`; an empty question is not asked, which the reducer enforces above.
    public func publicSearch(query: String) async throws -> [Components.Schemas.Card] {
        let response = try await client.getV1PublicSearch(query: .init(q: query))

        switch response {
        case .ok(let ok):
            return try ok.body.json.cards
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// One showcase card, unauthenticated. A 404 is a card that is not in the showcase —
    /// either it does not exist or it is not the owner's, and the guest door never says
    /// which. Thrown like any other answer a caller cannot use.
    public func publicCard(id: String) async throws -> Components.Schemas.Card {
        let response = try await client.getV1PublicCardsById(path: .init(id: id))

        switch response {
        case .ok(let ok):
            return try ok.body.json
        case .notFound:
            throw MyMindClientError.unexpectedStatus(404)
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// The backend's own edges, and only those.
    ///
    /// The contract declares four kinds (semantic/tag/manual/temporal) and `mymind-api` writes
    /// **none** of them: the edge table has the right shape and nothing filling it, verified
    /// against a live backend on card creation, after enrichment, and after a weave. So this comes
    /// back empty today, and that is a fact about the backend rather than a bug here — the graph is
    /// drawn from the facts the cards themselves carry, and the day the server has an opinion it
    /// arrives through this call and changes nothing above it (task 6.3).
    ///
    /// The response's `nodes` are deliberately dropped. A graph node carries an id, a title and a
    /// type — no tags — so it can be neither connected to anything nor opened, and a dot that
    /// cannot be joined or tapped is not a node. The cards are the nodes.
    public func graph() async throws -> [(a: String, b: String, weight: Double, kind: String)] {
        let response = try await client.getV1Graph()

        switch response {
        case .ok(let ok):
            return try ok.body.json.edges.map { ($0._in, $0.out, $0.weight, $0.kind) }
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// Makes a card.
    ///
    /// The card comes back *before* it means anything: an id, the type we asked for, whatever the
    /// user gave it, and `enrichment_status: pending`. The title, the tags and the image are the
    /// backend's to fetch, and `card(id:)` is how a caller finds out that it has.
    ///
    /// `title` and `image_url` are the enrichment's to fill in, so this does not offer them: a
    /// client that titled its own cards would be a client whose titles the enrichment then
    /// overwrites.
    public func create(
        type: Operations.postV1Cards.Input.Body.jsonPayload._typePayload,
        url: String?,
        content: String?
    ) async throws -> Components.Schemas.Card {
        let response = try await client.postV1Cards(
            body: .json(.init(_type: type, url: url, content: content))
        )

        switch response {
        case .ok(let ok):
            return try ok.body.json
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// One card, as the server now has it.
    ///
    /// The enrichment poll's only question. A 404 is a card that is not there — thrown, like any
    /// other answer we cannot use, because a caller asking after a card it just made has no more
    /// idea what to do with "gone" than with "500".
    public func card(id: String) async throws -> Components.Schemas.Card {
        let response = try await client.getV1CardsById(path: .init(id: id))

        switch response {
        case .ok(let ok):
            return try ok.body.json
        case .notFound:
            throw MyMindClientError.unexpectedStatus(404)
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// Replaces a card's tags with exactly this set.
    ///
    /// The contract has no add-one and no remove-one — `PATCH` takes the whole array — so the
    /// caller sends the tags it wants to be true and the server makes them true. That the write
    /// is a replacement rather than a delta is what lets a later edit overtake an earlier one
    /// without the two of them having to be applied in order.
    ///
    /// The response is `{ ok: true }` and carries no card, so a caller that needs the card
    /// afterwards already holds it: it is the one it just described.
    public func updateTags(id: String, tags: [String]) async throws {
        let response = try await client.patchV1CardsById(
            path: .init(id: id),
            body: .json(.init(tags: tags))
        )

        switch response {
        case .ok:
            return
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// The three lifecycle writes.
    ///
    /// Each answers `{ ok: true }` and carries no card back, which is right: the shelf the card is
    /// now on is the one the caller just asked for, and asking the server to repeat it would be a
    /// round trip spent confirming our own sentence.
    ///
    /// `restore` clears *both* the archived and the deleted marks — it does not put a card back
    /// where it came from, it puts it back in the feed. What that costs an undo is the caller's
    /// problem, and `Card.Lifecycle.homecoming` is where it is paid.
    ///
    /// The three switches below are written out rather than folded into one helper: the generated
    /// `Output` types are three unrelated enums, and the only thing that could unify them is a
    /// runtime cast with a `default` — which would swallow a case the contract grows instead of
    /// failing to compile when it does.
    public func archive(id: String) async throws {
        switch try await client.postV1CardsByIdArchive(path: .init(id: id)) {
        case .ok: return
        case .undocumented(let status, _): throw MyMindClientError.unexpectedStatus(status)
        }
    }

    public func restore(id: String) async throws {
        switch try await client.postV1CardsByIdRestore(path: .init(id: id)) {
        case .ok: return
        case .undocumented(let status, _): throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// A soft delete: the card lands in the trash, and `restore` walks it back out.
    public func trash(id: String) async throws {
        switch try await client.deleteV1CardsById(path: .init(id: id)) {
        case .ok: return
        case .undocumented(let status, _): throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// The cards the backend's vector index says this one is nearest to.
    ///
    /// It answers about the **whole mind**, exactly as search does — verified live: asked for the
    /// neighbours of a card on the feed, it named an *archived* one. So a neighbour is not a card on
    /// any particular shelf, and what that costs the caller is stated in D21.
    ///
    /// It excludes the card itself, and it applies no similarity floor: on a six-card corpus it
    /// returns all five of the others. That is the honest shape of a KNN — `k` nearest, not "the ones
    /// that are close enough" — and this client does not invent a threshold to make it look cleverer
    /// than it is. Ranking the cards is the one thing in this system that has *read* them; second-
    /// guessing it here would be the same mistake D19 refused.
    ///
    /// `k` is left to the contract's own default of 8. A number this client picked would be a number
    /// this client would then have to defend.
    public func similar(id: String) async throws -> [Components.Schemas.Card] {
        let response = try await client.getV1CardsByIdSimilar(path: .init(id: id))

        switch response {
        case .ok(let ok):
            return try ok.body.json.cards
        case .notFound:
            throw MyMindClientError.unexpectedStatus(404)
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }

    /// What became of a weave.
    ///
    /// The 502 is a case rather than an error because it is a **normal outcome**, in the same way a
    /// wrong password is: the backend reached its model, the model did not answer, and there is no
    /// fallback behind it — deliberately, per the contract. That is a fact the screen renders, not an
    /// exception the screen guesses at.
    public enum WeaveResult: Equatable {
        case woven(Components.Schemas.Card)
        /// The synthesis did not happen. Nothing was created, and nothing is wrong with the cards.
        case unanswered
    }

    /// Two to twelve cards, synthesized into one new note.
    ///
    /// This does not create an *edge* — the contract has no way to. It creates a card, tagged
    /// `woven`, whose `metadata.sources` names the cards it came from. Which makes it the only
    /// connection in this system a person actually asserted, and the reason the graph can draw it
    /// (D19).
    ///
    /// The 2–12 bound is the contract's (`minItems`/`maxItems`), and a body outside it comes back
    /// 422. That is a disagreement between this client and the server rather than news for the user,
    /// so it throws: the surface that offers the weave is what keeps the bound, and the reducer is
    /// never asked to send an impossible body.
    ///
    /// `intent` — the free-text steer the contract also accepts — is not sent. §7 asks for a weave,
    /// not for a prompt box, and a field with no surface driving it is a parameter the app would be
    /// declaring and never meaning.
    public func weave(cardIDs: [String]) async throws -> WeaveResult {
        let response = try await client.postV1Weave(body: .json(.init(card_ids: cardIDs)))

        switch response {
        case .ok(let ok):
            return .woven(try ok.body.json)
        case .badGateway:
            return .unanswered
        case .unprocessableContent:
            throw MyMindClientError.unexpectedStatus(422)
        case .undocumented(let status, _):
            throw MyMindClientError.unexpectedStatus(status)
        }
    }
}

public enum MyMindClientError: Error, Equatable {
    case unexpectedStatus(Int)
}
