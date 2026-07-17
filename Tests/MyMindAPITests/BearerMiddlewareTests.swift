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

    @Test("environment overrides the Info.plist injection")
    func environmentOverridesPlist() {
        let url = MyMindConfiguration.resolve(
            environmentValue: "https://env.example",
            plistValue: "https://plist.example"
        )
        #expect(url == URL(string: "https://env.example"))
    }

    // WS0: `$(MYMIND_API_BASE_URL)` expanding to empty (or whitespace) in a mis-built
    // archive must fall back, not resolve to a broken origin.
    @Test("blank or absent injection falls back to local dev", arguments: [nil, "", "   ", "\n"] as [String?])
    func blankInjectionFallsBack(_ value: String?) {
        let url = MyMindConfiguration.resolve(environmentValue: value, plistValue: value)
        #expect(url == MyMindConfiguration.localDevelopmentURL)
    }

    // WS0's actual disaster: a Release archive pinned at localhost, unreachable from a
    // tester's phone. Reads the committed project.yml and fails if the Release origin is
    // ever localhost or non-TLS — red against the pre-WS0 config, green after.
    @Test("Release configuration targets the live backend, never localhost")
    func releaseConfigurationTargetsLiveBackend() throws {
        let value = try releaseBaseURL()
        #expect(value.hasPrefix("https://"), "Release must ship TLS, got \(value)")
        #expect(!value.contains("localhost"), "Release must not ship localhost, got \(value)")
        #expect(!value.contains("127.0.0.1"), "Release must not ship loopback, got \(value)")
    }

    /// Reads `configs.Release.MYMIND_API_BASE_URL` out of `project.yml` without a YAML
    /// dependency: find the `Release:` block, then its first non-comment key line.
    private func releaseBaseURL() throws -> String {
        let repoRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()  // MyMindAPITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // repo root
        let key = MyMindConfiguration.baseURLKey
        let lines = try String(contentsOf: repoRoot.appending(path: "project.yml"), encoding: .utf8)
            .components(separatedBy: .newlines)

        guard let releaseIndex = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "Release:"
        }) else {
            throw ConfigurationError.missing("Release: block in project.yml")
        }
        for line in lines[(releaseIndex + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            guard trimmed.hasPrefix("\(key):") else { break }
            return trimmed.dropFirst("\(key):".count).trimmingCharacters(in: .whitespaces)
        }
        throw ConfigurationError.missing("\(key) under Release: in project.yml")
    }

    private enum ConfigurationError: Error { case missing(String) }
}
