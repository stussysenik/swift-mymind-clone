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
}

public enum MyMindClientError: Error, Equatable {
    case unexpectedStatus(Int)
}
