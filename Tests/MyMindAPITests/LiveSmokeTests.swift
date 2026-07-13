import Foundation
import Testing

@testable import MyMindAPI

/// The seam against a real `mymind-api`. Skipped unless `MYMIND_API_BASE_URL` is set,
/// so the default `swift test` stays hermetic:
///
///     MYMIND_API_BASE_URL=http://localhost:3001 swift test
///
/// Uses an in-memory token store — a live test has no business writing the Keychain.
@Suite(
    "Live mymind-api",
    .enabled(if: ProcessInfo.processInfo.environment[MyMindConfiguration.baseURLKey] != nil)
)
struct LiveSmokeTests {
    private func signedInClient() async throws -> MyMindClient {
        let tokens = InMemoryTokenStore()
        let client = MyMindClient(serverURL: MyMindConfiguration.serverURL(), tokens: tokens)

        // A run-unique account keeps the smoke idempotent against a persistent backend.
        let email = "swift-smoke+\(UUID().uuidString.prefix(8))@example.com"
        let signUp = try await client.signUp(email: email, password: "hunter2hunter2")
        #expect(signUp == .signedIn)
        #expect(client.hasSession)

        return client
    }

    @Test("sign up → create → list → search, all through the generated client")
    func roundTrip() async throws {
        let client = try await signedInClient()

        let created = try await client.client.postV1Cards(
            body: .json(.init(_type: .note, title: "Swift seam smoke", content: "quokka"))
        )
        let card = try created.ok.body.json
        #expect(card.title == "Swift seam smoke")

        let listed = try await client.client.getV1Cards(query: .init())
        let cards = try listed.ok.body.json.cards
        #expect(cards.contains { $0.id == card.id }, "the created card comes back in the feed")

        let found = try await client.client.getV1Search(query: .init(q: "quokka"))
        let hits = try found.ok.body.json.cards
        #expect(hits.contains { $0.id == card.id }, "the created card is searchable")

        let graph = try await client.client.getV1Graph()
        let nodes = try graph.ok.body.json.nodes
        #expect(nodes.isEmpty == false, "the graph exposes the corpus")

        // The payoff of the contract fix: list and search hand back the SAME type.
        let sameType: (Components.Schemas.Card) -> String = \.id
        #expect(sameType(cards[0]).isEmpty == false)
        #expect(hits.allSatisfy { !sameType($0).isEmpty })

        // And the fields that make a card a card actually survived generation.
        #expect(card.title == "Swift seam smoke")
        #expect(card.content == "quokka")
    }

    @Test("an invalid token is cleared and surfaced as unauthorized, not swallowed")
    func staleTokenEndsSession() async throws {
        let tokens = InMemoryTokenStore(token: "not-a-real-jwt")
        let client = MyMindClient(serverURL: MyMindConfiguration.serverURL(), tokens: tokens)

        let thrown = await #expect(throws: (any Error).self) {
            _ = try await client.client.getV1Cards(query: .init())
        }
        #expect(MyMindError.isUnauthorized(try #require(thrown)))
        #expect(tokens.token() == nil)
    }

    @Test("wrong credentials are a result, not a thrown error")
    func wrongPassword() async throws {
        let client = MyMindClient(
            serverURL: MyMindConfiguration.serverURL(),
            tokens: InMemoryTokenStore()
        )
        let result = try await client.signIn(email: "nobody@example.com", password: "wrong")
        #expect(result == .invalidCredentials)
    }
}
