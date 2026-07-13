import XCTest

/// The fixture user `Scripts/seed-test-data.sh` provisions, and the launch keys the
/// DEBUG-only seam in `App/TestSession.swift` reads. Not a secret: it exists only on a
/// local `mymind-api`. Change it in both places or in neither.
enum Fixture {
    static let email = "storefront@mymind.test"
    static let password = "storefront-fixture"

    static let baseURL = URL(
        string: ProcessInfo.processInfo.environment["MYMIND_API_BASE_URL"] ?? "http://localhost:3001"
    )!

    struct Card: Decodable {
        let id: String
        let title: String?
        let tags: [String]
        /// Where the card came from — which is how the capture journey finds the card it just made:
        /// the id is the backend's to mint, so the URL the user typed is the only thing the test and
        /// the backend both already know about it.
        let url: String?
        /// Which seeded cards actually carry a medium — so the media journey opens one that has
        /// something to open, rather than whichever card happened to be first.
        let imageURL: String?

        enum CodingKeys: String, CodingKey {
            case id, title, tags, url
            case imageURL = "image_url"
        }
    }

    /// What the backend says is on a shelf, read through the same public `/v1` the app
    /// reads it through.
    ///
    /// The journey has to learn the ids rather than hold them: they are minted by the
    /// backend, so a hardcoded list would be stale the first time anyone re-seeds. This is
    /// also the only honest way to assert the feed shows *the user's* cards — the
    /// assertion and the app are reading the same source of truth, independently.
    static func cards(on shelf: String) async throws -> [Card] {
        struct Session: Decodable { let token: String }
        struct Page: Decodable { let cards: [Card] }

        let signIn = request("/v1/auth/signin", method: "POST", token: nil, body: [
            "email": email, "password": password,
        ])
        let (session, _) = try await URLSession.shared.data(for: signIn)
        let token = try JSONDecoder().decode(Session.self, from: session).token

        let list = request("/v1/cards/?view=\(shelf)&limit=200", method: "GET", token: token, body: nil)
        let (page, _) = try await URLSession.shared.data(for: list)
        return try JSONDecoder().decode(Page.self, from: page).cards
    }

    /// Takes a card the journey made back out of the feed.
    ///
    /// A capture journey is the one journey that *adds* to the corpus, and a corpus that grows by a
    /// card every run is a fixture drifting away from what the seed script says it is. This is a
    /// soft delete — the contract has no purge (task 3.4a) — so the card ends up in the trash, which
    /// is the closest thing to "not in the mind" the backend offers.
    static func discard(_ id: String) async throws {
        struct Session: Decodable { let token: String }

        let signIn = request("/v1/auth/signin", method: "POST", token: nil, body: [
            "email": email, "password": password,
        ])
        let (session, _) = try await URLSession.shared.data(for: signIn)
        let token = try JSONDecoder().decode(Session.self, from: session).token

        _ = try await URLSession.shared.data(
            for: request("/v1/cards/\(id)", method: "DELETE", token: token, body: nil)
        )
    }

    private static func request(
        _ path: String,
        method: String,
        token: String?,
        body: [String: String]?
    ) -> URLRequest {
        var request = URLRequest(url: URL(string: path, relativeTo: baseURL)!)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        token.map { request.setValue("Bearer \($0)", forHTTPHeaderField: "authorization") }
        request.httpBody = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        return request
    }
}

extension XCUIApplication {
    /// An element by its identifier, whatever XCUITest decided to call its class.
    ///
    /// A journey's claim is "the thing we labelled `feed.grid` is on screen" — not "it is
    /// an `otherElement`". Querying by type as well means a `ScrollView` that becomes a
    /// `List` fails a test that should not care.
    func element(_ identifier: String) -> XCUIElement {
        descendants(matching: .any)[identifier].firstMatch
    }

    /// Every journey starts here: signed in, on the storefront, having never rendered
    /// the sign-in screen — because sign-in is proven exhaustively at the package tier,
    /// not re-walked before each journey.
    static func launchedOnStorefront() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MYMIND_TEST_EMAIL"] = Fixture.email
        app.launchEnvironment["MYMIND_TEST_PASSWORD"] = Fixture.password
        app.launch()
        return app
    }
}
