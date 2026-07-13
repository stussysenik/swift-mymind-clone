import Foundation
import HTTPTypes
import OpenAPIRuntime
import Testing

@testable import MyMindAPI

/// Records what the middleware actually put on the wire, and replies with whatever
/// status the test is interested in. No network.
private actor StubTransport: ClientTransport {
    private(set) var lastRequest: HTTPRequest?
    private let status: HTTPResponse.Status
    private let body: String

    init(status: HTTPResponse.Status, body: String) {
        self.status = status
        self.body = body
    }

    func send(
        _ request: HTTPRequest,
        body: HTTPBody?,
        baseURL: URL,
        operationID: String
    ) async throws -> (HTTPResponse, HTTPBody?) {
        lastRequest = request
        let response = HTTPResponse(
            status: status,
            headerFields: [.contentType: "application/json"]
        )
        return (response, HTTPBody(self.body))
    }

    var authorizationHeader: String? {
        lastRequest?.headerFields[.authorization]
    }
}

private func makeClient(
    tokens: any TokenStore,
    status: HTTPResponse.Status,
    body: String,
    onUnauthorized: @escaping @Sendable () -> Void = {}
) -> (MyMindClient, StubTransport) {
    let transport = StubTransport(status: status, body: body)
    let client = MyMindClient(
        serverURL: URL(string: "http://localhost:3001")!,
        tokens: tokens,
        transport: transport,
        onUnauthorized: onUnauthorized
    )
    return (client, transport)
}

private let emptyCards = #"{"cards":[],"total":0}"#

@Suite("Bearer middleware")
struct BearerMiddlewareTests {
    @Test("attaches the stored JWT to a /v1 request")
    func attachesBearerToken() async throws {
        let tokens = InMemoryTokenStore(token: "jwt-abc")
        let (client, transport) = makeClient(tokens: tokens, status: .ok, body: emptyCards)

        _ = try await client.client.getV1Cards(query: .init())

        #expect(await transport.authorizationHeader == "Bearer jwt-abc")
    }

    @Test("sends no Authorization header when signed out")
    func noTokenNoHeader() async throws {
        let tokens = InMemoryTokenStore()
        let (client, transport) = makeClient(tokens: tokens, status: .ok, body: emptyCards)

        _ = try await client.client.getV1Cards(query: .init())

        #expect(await transport.authorizationHeader == nil)
    }

    @Test("a 401 on a /v1 route clears the token and throws — never silently retried")
    func unauthorizedEndsSession() async throws {
        let tokens = InMemoryTokenStore(token: "stale-jwt")
        let reAuthPrompted = InMemoryTokenStore()  // reused as a simple sink

        let (client, _) = makeClient(
            tokens: tokens,
            status: .unauthorized,
            body: #"{"error":"unauthorized"}"#,
            onUnauthorized: { try? reAuthPrompted.store("prompted") }
        )

        // OpenAPIRuntime wraps a middleware's error, so assert on the signal the app
        // actually receives — not on the bare type.
        let thrown = await #expect(throws: (any Error).self) {
            _ = try await client.client.getV1Cards(query: .init())
        }
        #expect(MyMindError.isUnauthorized(try #require(thrown)))

        #expect(tokens.token() == nil, "the invalid token must be cleared")
        #expect(reAuthPrompted.token() == "prompted", "the app must be told to re-authenticate")
    }

    @Test("sign-in carries no bearer token and reports wrong credentials as a result, not a throw")
    func authRouteIsExempt() async throws {
        let tokens = InMemoryTokenStore(token: "some-jwt")
        let (client, transport) = makeClient(
            tokens: tokens,
            status: .unauthorized,
            body: #"{"error":"invalid credentials"}"#
        )

        let result = try await client.signIn(email: "a@b.com", password: "wrong")

        #expect(result == .invalidCredentials)
        #expect(await transport.authorizationHeader == nil, "/v1/auth must not be bearer-authenticated")
        #expect(tokens.token() == "some-jwt", "a failed sign-in must not destroy an existing session")
    }

    @Test("a successful sign-in stores the returned JWT")
    func signInStoresToken() async throws {
        let tokens = InMemoryTokenStore()
        let (client, _) = makeClient(tokens: tokens, status: .ok, body: #"{"token":"fresh-jwt"}"#)

        let result = try await client.signIn(email: "a@b.com", password: "right")

        #expect(result == .signedIn)
        #expect(tokens.token() == "fresh-jwt")
        #expect(client.hasSession)
    }
}

@Suite("Configuration")
struct ConfigurationTests {
    @Test("MYMIND_API_BASE_URL selects the backend; local and cloud differ only by it")
    func environmentOverridesBaseURL() throws {
        let url = MyMindConfiguration.serverURL(
            environment: ["MYMIND_API_BASE_URL": "https://api.example.com"]
        )
        #expect(url == URL(string: "https://api.example.com"))
    }

    @Test("falls back to local dev when unset")
    func defaultsToLocalDev() throws {
        let url = MyMindConfiguration.serverURL(environment: [:], bundle: Bundle(for: NSNull.self))
        #expect(url == MyMindConfiguration.localDevelopmentURL)
    }
}
