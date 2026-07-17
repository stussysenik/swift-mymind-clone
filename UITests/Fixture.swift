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
        /// The cards this one was woven from. The weave journey's only handle on the card it made:
        /// the id is the server's to mint and the title is the *model's* to invent, so what it was
        /// made from is the one fact the test and the backend both already know.
        let sources: [String]

        enum CodingKeys: String, CodingKey {
            case id, title, tags, url, metadata
            case imageURL = "image_url"
        }

        private enum MetadataKeys: String, CodingKey {
            case sources
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            tags = try container.decode([String].self, forKey: .tags)
            url = try container.decodeIfPresent(String.self, forKey: .url)
            imageURL = try container.decodeIfPresent(String.self, forKey: .imageURL)

            // `metadata` is an open object and a card that is not a weave has no `sources` in it.
            // Absent is empty, never a failure to decode: a fixture card must not fail to exist
            // because of a field only one journey reads.
            let metadata = try container.nestedContainer(keyedBy: MetadataKeys.self, forKey: .metadata)
            sources = (try? metadata.decode([String].self, forKey: .sources)) ?? []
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

    /// The card the backend's vector index calls this one's nearest neighbour.
    ///
    /// Asked of the backend rather than assumed, because *which* card is nearest is the index's claim
    /// and not this client's: a journey that hardcoded the answer would be testing an embedding it
    /// does not own, and would break the day the model changes without anything being wrong.
    static func neighbour(of id: String) async throws -> String {
        struct Session: Decodable { let token: String }
        struct Neighbours: Decodable { let cards: [Card] }

        let signIn = request("/v1/auth/signin", method: "POST", token: nil, body: [
            "email": email, "password": password,
        ])
        let (session, _) = try await URLSession.shared.data(for: signIn)
        let token = try JSONDecoder().decode(Session.self, from: session).token

        let ask = request("/v1/cards/\(id)/similar", method: "GET", token: token, body: nil)
        let (found, _) = try await URLSession.shared.data(for: ask)
        let cards = try JSONDecoder().decode(Neighbours.self, from: found).cards

        struct NoNeighbours: Error {}
        guard let nearest = cards.first else { throw NoNeighbours() }
        return nearest.id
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

    /// The element, made reachable by walking the sheet it lives in.
    ///
    /// The theme editor opens at a medium detent on purpose — half the point of editing a
    /// palette is watching the app behind it wear the change — which means most of its `Form`
    /// starts below the fold. And a List row below the fold is not merely unhittable, it is
    /// not in the accessibility tree at all. So the journey swipes upward (which raises the
    /// detent first and scrolls the form after) until the row it is after is really there,
    /// then walks back down for rows it overshot. Bounded both ways: a journey that can
    /// scroll forever is a journey that can hang forever.
    func revealed(_ identifier: String) -> XCUIElement {
        let target = element(identifier)
        for _ in 0..<5 where !target.isHittable { swipeUp() }
        for _ in 0..<5 where !target.isHittable { swipeDown() }
        return target
    }

    /// Every journey starts here: signed in, on the storefront, having never rendered
    /// the sign-in screen — because sign-in is proven exhaustively at the package tier,
    /// not re-walked before each journey.
    ///
    /// `forgettingThemes` clears the palettes the user authored before the app reads them. It is
    /// off by default and belongs to exactly one journey — the theming one, which is the only
    /// journey that *writes* something the app keeps. It asks for it on the first launch and
    /// pointedly does not on the second: a relaunch that wiped the file would be a relaunch that
    /// proved nothing.
    static func launchedOnStorefront(forgettingThemes: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MYMIND_TEST_EMAIL"] = Fixture.email
        app.launchEnvironment["MYMIND_TEST_PASSWORD"] = Fixture.password
        if forgettingThemes { app.launchEnvironment["MYMIND_TEST_RESET_THEMES"] = "1" }
        app.launch()
        return app
    }
}
