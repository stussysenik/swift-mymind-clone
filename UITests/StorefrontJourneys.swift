import MyMindCore
import XCTest

/// One test per user journey, against the real app and a seeded local `mymind-api`.
/// Logic branches are not re-litigated here — `swift test` owns those. These prove the
/// parts a `TestStore` cannot: the generated client, real HTTP, real rendering.
///
/// Feed, capture, search, graph and archive/trash journeys land with their features.
@MainActor
final class StorefrontJourneys: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// The harness proving itself: the seam mints a real session and the app opens on
    /// the storefront, with the sign-in screen never rendered.
    func testSeamOpensDirectlyOnTheStorefront() {
        let app = XCUIApplication.launchedOnStorefront()

        XCTAssertTrue(
            app.element(AccessibilityID.storefront).waitForExistence(timeout: 15),
            "The seam did not land on the authenticated storefront."
        )
        XCTAssertFalse(
            app.element(AccessibilityID.signInForm).exists,
            "A journey saw the sign-in screen; the seam is bypassing the wrong thing."
        )
    }

    /// The feed shows the corpus the backend actually holds — every seeded active card,
    /// and nothing that belongs on another shelf.
    func testFeedRendersTheActiveCorpus() async throws {
        let active = try await Fixture.cards(on: "active")
        let archived = try await Fixture.cards(on: "archived")
        XCTAssertFalse(active.isEmpty, "Nothing is seeded; run Scripts/seed-test-data.sh.")
        XCTAssertFalse(archived.isEmpty, "The archived fixture is missing; the absence check below would prove nothing.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        for card in active {
            XCTAssertTrue(
                app.element(AccessibilityID.card(card.id)).waitForExistence(timeout: 10),
                "Seeded card '\(card.title ?? card.id)' never rendered in the feed."
            )
        }

        for card in archived {
            XCTAssertFalse(
                app.element(AccessibilityID.card(card.id)).exists,
                "An archived card is in the active feed; the view filter is not being applied."
            )
        }
    }

    /// A tag typed into an open card reaches the user's actual mind.
    ///
    /// The assertion that matters is the last one: not that a chip appeared — optimism would put a
    /// chip there whether or not the write ever left the device — but that the backend, asked
    /// independently, now says the card has it.
    func testTaggingACardReachesTheBackend() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(active.first, "Nothing is seeded; run Scripts/seed-test-data.sh.")

        // Unique per run: the fixture backend keeps what previous runs wrote, and a tag the card
        // already had would make this test pass without a single byte crossing the wire.
        let tag = "journey\(UInt64(Date().timeIntervalSince1970))"

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.card(card.id)).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 10),
            "Tapping a card did not open it."
        )

        let field = app.element(AccessibilityID.tagField)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("\(tag)\n")

        XCTAssertTrue(
            app.element(AccessibilityID.tag(tag)).waitForExistence(timeout: 5),
            "The tag never appeared on the card the user typed it into."
        )
        XCTAssertFalse(
            app.element(AccessibilityID.tagFailure).exists,
            "The write was refused; the optimistic tag has been rolled back."
        )

        try await assertBackendEventually(
            holds: tag,
            on: card.id,
            "The tag is on screen but not in the user's mind — the optimism was never made true."
        )
    }

    /// The medium opens out of the card, and closes back into it.
    ///
    /// The transition and the gestures are not a screenshot's to prove; what a journey can prove is
    /// that the surface the gestures live on is reachable, real, and leaves when asked.
    func testOpeningAMediumFromTheCard() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(
            active.first { $0.imageURL != nil },
            "No seeded active card carries a medium; this journey would prove nothing."
        )

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.card(card.id)).tap()
        XCTAssertTrue(app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 10))

        app.element(AccessibilityID.cardDetailMedium).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.mediaViewer).waitForExistence(timeout: 10),
            "The medium did not open into the viewer."
        )

        app.element(AccessibilityID.mediaViewerClose).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 5),
            "Closing the medium did not put the user back on the card it belongs to."
        )
    }

    /// A card archived from the shelf it was on, found on the shelf it was sent to, and put back.
    ///
    /// This is the spec's scenario walked end to end — and the restore at the finish is not a
    /// courtesy to the next run, it is half of what is being proven. The card leaving the grid
    /// proves nothing on its own: optimism takes it off screen whether or not a byte ever left the
    /// device. What proves it is the backend, asked independently, agreeing the card has moved.
    func testArchivingACardAndRestoringIt() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(active.first, "Nothing is seeded; run Scripts/seed-test-data.sh.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        // A masonry tile is not a list row, so its moves are where the platform keeps a grid
        // cell's actions: behind a long press.
        let tile = app.element(AccessibilityID.card(card.id))
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.press(forDuration: 1)
        app.element(AccessibilityID.move(card.id, .archive)).tap()

        XCTAssertTrue(
            tile.waitForNonExistence(timeout: 10),
            "The archived card is still sitting in the feed it was archived out of."
        )
        XCTAssertFalse(
            app.element(AccessibilityID.moveFailure).exists,
            "The server refused the archive; the card has been put back."
        )
        try await assertBackendEventually(
            keeps: card.id,
            on: "archived",
            "The card is off the feed but the backend still calls it active — the move was never made."
        )

        // And it is really there, on the shelf it was sent to — read out of the backend a second
        // time, by the app itself.
        app.element(AccessibilityID.shelfMenu).tap()
        app.element(AccessibilityID.shelf(.archived)).tap()

        let archived = app.element(AccessibilityID.card(card.id))
        XCTAssertTrue(
            archived.waitForExistence(timeout: 10),
            "The card the backend says is archived is not on the archived shelf."
        )

        archived.press(forDuration: 1)
        app.element(AccessibilityID.move(card.id, .restore)).tap()

        XCTAssertTrue(
            archived.waitForNonExistence(timeout: 10),
            "The restored card is still sitting on the archive it was restored out of."
        )
        try await assertBackendEventually(
            keeps: card.id,
            on: "active",
            "The card left the archive on screen but the backend still holds it there."
        )
    }

    /// An archive, taken back.
    ///
    /// The offer to undo is itself the proof the archive happened: the toast is not optimistic — it
    /// appears only once the backend has agreed to the move (D15) — so a journey that sees it, taps
    /// Undo, and finds the card back in the feed has watched the whole loop go out to the server
    /// and come home. The last assertion asks the backend anyway, because "back on screen" is a
    /// claim the app is perfectly capable of making on its own.
    func testTakingBackAnArchive() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(active.first, "Nothing is seeded; run Scripts/seed-test-data.sh.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        let tile = app.element(AccessibilityID.card(card.id))
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.press(forDuration: 1)
        app.element(AccessibilityID.move(card.id, .archive)).tap()

        XCTAssertTrue(
            app.element(AccessibilityID.undoToast).waitForExistence(timeout: 10),
            "Nothing offered to take the archive back — so the backend never confirmed it."
        )
        app.element(AccessibilityID.undo).tap()

        XCTAssertTrue(
            app.element(AccessibilityID.card(card.id)).waitForExistence(timeout: 10),
            "The card did not come back to the feed it was taken out of."
        )
        try await assertBackendEventually(
            keeps: card.id,
            on: "active",
            "The card is back on screen but the backend still holds it in the archive."
        )
    }

    /// A link saved, and watched all the way home: the app makes the card, the backend names it, and
    /// the backend's reading of the page lands on the card *while the user is looking at it*.
    ///
    /// The last assertion is the whole of §4. Nothing was refreshed, nothing was re-fetched, no shelf
    /// was re-walked — the tile that was on screen with nothing but a URL on it now carries the title
    /// the backend scraped, which is the promise the spec makes and the only one a journey can prove.
    ///
    /// What is *not* asserted here: the draft — the placeholder that stands in the feed before the
    /// server answers. Its whole life is the POST's, which against a local backend is milliseconds,
    /// so a journey that waited for it would be racing the network it is supposed to be testing. The
    /// `TestStore` proves it exists before the response, deterministically and every time; this tier
    /// proves the parts a `TestStore` cannot.
    func testCapturingALinkEnrichesInPlace() async throws {
        // Unique per run. The backend keeps what earlier runs saved, and a URL it has already read
        // would let this pass without a page ever being fetched.
        let url = "https://example.com/?run=\(UInt64(Date().timeIntervalSince1970))"

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.capture).tap()
        let field = app.element(AccessibilityID.captureField)
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(url)
        app.element(AccessibilityID.captureSave).tap()

        // The id is the backend's to mint, so the URL is the only thing this test and the app both
        // know about the card. Finding it here is itself the proof that the POST really happened.
        let id = try await backendEventually(holds: url)
        addTeardownBlock { try await Fixture.discard(id) }

        let tile = app.element(AccessibilityID.card(id))
        XCTAssertTrue(
            tile.waitForExistence(timeout: 10),
            "The saved card never appeared in the feed — and nothing here reloaded it, so if it is not there it never arrived."
        )

        // It gains its title where it stands. The card was on the wall with a bare URL on its face;
        // now it says what the page is called, and nobody asked it to.
        await fulfillment(
            of: [
                expectation(
                    for: NSPredicate(format: "label CONTAINS[c] %@", "Example Domain"),
                    evaluatedWith: tile
                )
            ],
            timeout: 60
        )
    }

    /// A word typed into the field, and the card that has it.
    ///
    /// What this tier proves that a `TestStore` cannot: the query really reaches `GET /v1/search`, the
    /// backend's hybrid answer really decodes, and the card it names really lands on the wall — a wall
    /// that is *not* the feed, which is the assertion that the results are the search's own and not
    /// the shelf sitting underneath them.
    ///
    /// What it does not assert is the no-results state. Search is hybrid: a query with no exact match
    /// still has nearest neighbours, so "nothing matches" is a claim about the *backend's* similarity
    /// floor rather than about this client, and a journey that leaned on it would be testing the
    /// embedding. The `TestStore` proves the state deterministically; the empty *field*, which is this
    /// client's own to get right, is proven below.
    func testSearchingForACardTheMindHolds() async throws {
        // A word out of a card's own title — the one thing the seed and the backend's index are
        // guaranteed to agree on. The *last* word, because every fixture title begins with the same
        // one, and a query that matched the whole corpus would prove nothing about which card it found.
        //
        // A *seeded* card, and that is the whole point of `sources.isEmpty`. The weave journey leaves
        // a synthesis card behind, and it is the newest card in the corpus — so reaching for whatever
        // is first here meant, whenever weave ran before search, searching for a word out of a card
        // that was minted seconds ago and is not in the backend's index yet. The answer comes back
        // empty, the app correctly paints "nothing matched" (§5.2), and the journey fails having
        // proved nothing about search. The seeded cards have been indexed since the seed ran, which
        // is the property this test actually needs and was only accidentally getting.
        let active = try await Fixture.cards(on: "active")
        let titled = try XCTUnwrap(
            active.first {
                $0.sources.isEmpty && ($0.title?.split(separator: " ").last?.count ?? 0) >= 5
            },
            "No seeded card's title ends in a word distinctive enough to search for."
        )
        let word = try XCTUnwrap(titled.title?.split(separator: " ").last).lowercased()

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "The feed has no search field.")
        field.tap()

        // An empty field has asked nothing, and says so — rather than showing a blank wall or a
        // spinner for a question nobody has put (§5.2).
        XCTAssertTrue(
            app.element(AccessibilityID.searchPrompt).waitForExistence(timeout: 5),
            "A raised, empty search field showed no designed state."
        )

        // Typed into whatever the tap put the cursor in, rather than into the element handle we
        // reached for it by: raising the search bar replaces the field, and the one we tapped is not
        // the one that ends up holding the keyboard.
        app.typeText(word)
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, word, "The query never reached the field.")

        XCTAssertTrue(
            app.element(AccessibilityID.searchResults).waitForExistence(timeout: 15),
            "The query never came back with an answer to paint."
        )
        XCTAssertTrue(
            app.element(AccessibilityID.card(titled.id)).waitForExistence(timeout: 10),
            "The card whose own title carries '\(word)' is not in the results for it."
        )
        // The results are the search's wall, not the shelf showing through it.
        XCTAssertFalse(
            app.element(AccessibilityID.feedGrid).exists,
            "The feed is still on screen underneath the results; the search is rendering as a filter."
        )

        // And taking the words back out takes the answer with them: an answer left standing under an
        // empty field is the app answering a question no longer on the screen.
        for _ in 0..<word.count { field.typeText(XCUIKeyboardKey.delete.rawValue) }

        XCTAssertTrue(
            app.element(AccessibilityID.searchPrompt).waitForExistence(timeout: 10),
            "Emptying the field left the last answer on the wall."
        )
    }

    /// The card the backend made for a URL we just saved — waited for, because the app is ahead of
    /// the server by design and a first read can honestly be too early.
    private func backendEventually(holds url: String, deadline: Int = 20) async throws -> String {
        for _ in 0..<deadline {
            let cards = try await Fixture.cards(on: "active")
            if let card = cards.first(where: { $0.url == url }) { return card.id }
            try await Task.sleep(for: .seconds(1))
        }
        // Not a skip and not a soft assertion: without an id there is no card to look for, and every
        // claim below this line would be about nothing.
        struct NeverLanded: Error {}
        XCTFail("The backend never received the card the app said it saved.")
        throw NeverLanded()
    }

    /// The backend, asked independently, and given a moment: the write is optimistic, so the app
    /// is ahead of the server by design and a first read can honestly be too early.
    private func assertBackendEventually(
        holds tag: String,
        on id: String,
        _ message: String,
        deadline: Int = 10
    ) async throws {
        for _ in 0..<deadline {
            let cards = try await Fixture.cards(on: "active")
            if cards.first(where: { $0.id == id })?.tags.contains(tag) == true { return }
            try await Task.sleep(for: .seconds(1))
        }
        XCTFail(message)
    }

    /// The same question asked of a shelf: does the backend now keep this card here?
    private func assertBackendEventually(
        keeps id: String,
        on shelf: String,
        _ message: String,
        deadline: Int = 10
    ) async throws {
        for _ in 0..<deadline {
            let cards = try await Fixture.cards(on: shelf)
            if cards.contains(where: { $0.id == id }) { return }
            try await Task.sleep(for: .seconds(1))
        }
        XCTFail(message)
    }

    /// The mind, drawn — and a node that opens the card it stands for.
    ///
    /// This is the one thing a `TestStore` cannot say about the graph. The simulation is proved
    /// pure and convergent at the package tier; what is only true on a device is that a `Canvas`
    /// — which has no accessibility children of its own, being pixels — still hands a real,
    /// reachable element to every node. A node VoiceOver cannot find is a node this test cannot
    /// find either, which is exactly why finding it here is worth something.
    ///
    /// The wait before the tap is not a guess. The forces are annealed on a schedule, so the
    /// layout is frozen after `GraphSimulation.coolingSteps` — four seconds at 60 Hz — whatever
    /// the graph. Tapping a node while it is still moving would be tapping where it *was*.
    func testGraphOpensACardFromANode() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(active.first, "Nothing is seeded; run Scripts/seed-test-data.sh.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.graph).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.graphCanvas).waitForExistence(timeout: 10),
            "The graph did not draw."
        )

        let node = app.element(AccessibilityID.graphNode(card.id))
        XCTAssertTrue(
            node.waitForExistence(timeout: 10),
            "The card the backend says is on the shelf has no node in the graph of that shelf."
        )

        // Settled — a bound the simulation guarantees rather than a hope this test is holding.
        try await Task.sleep(for: .seconds(5))
        node.tap()

        XCTAssertTrue(
            app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 10),
            "Tapping a node opened nothing."
        )
        // The node *is* the card — not a copy of one. So the card that opens is the card the shelf
        // was already holding, and the tags edited here are the tags edited there (D19).
        XCTAssertTrue(
            app.element(AccessibilityID.card(card.id)).exists
                || app.staticTexts[card.title ?? ""].exists,
            "A card opened, but not the one whose node was tapped."
        )
    }

    /// Two cards, chosen and made into one — the whole of §7.1, walked against the real model.
    ///
    /// The `TestStore` proves every branch of the choosing. What only this tier can prove is the part
    /// that leaves the device: that `POST /v1/weave` really reaches a backend that really calls a
    /// model, that the card it invents really decodes, and that the parents it names are the very
    /// cards the user picked. The last assertion is the one that matters — the backend, asked
    /// independently, says the card exists and `metadata.sources` names them. A card on screen is a
    /// claim the app is perfectly capable of making on its own.
    func testWeavingTwoCardsIntoOne() async throws {
        let active = try await Fixture.cards(on: "active")
        // Cards that have something to say. A weave of two pictures is a synthesis of two captions,
        // and the model would be working with nothing.
        let chosen = Array(active.filter { $0.title != nil }.prefix(2))
        try XCTSkipUnless(chosen.count == 2, "Fewer than two seeded cards have a title to weave.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.weave).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.weaveBar).waitForExistence(timeout: 5),
            "Choosing cards to weave showed nothing to choose them with."
        )

        // The tile the user taps to pick a card is the tile they would otherwise tap to open it —
        // which is the point of a mode, and why the card needs no second name to be chosen by.
        for card in chosen {
            app.element(AccessibilityID.card(card.id)).tap()
        }

        let submit = app.element(AccessibilityID.weaveSubmit)
        XCTAssertTrue(submit.isEnabled, "Two cards are a weave, and the app will not send them.")
        submit.tap()

        // The card opens on its own — that is the spec's scenario, and it is also how a journey knows
        // the synthesis landed rather than merely that a request went out.
        XCTAssertTrue(
            app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 60),
            "The weave never came back with a card. If the model refused, the bar would say so."
        )
        XCTAssertFalse(
            app.element(AccessibilityID.weaveFailure).exists,
            "The synthesis failed; nothing was made."
        )

        // And it is really in the user's mind — woven, and naming the cards it came from.
        let woven = try await backendEventually(wove: chosen.map(\.id))
        addTeardownBlock { try await Fixture.discard(woven) }
    }

    /// The card the backend made for the cards we just wove — found by the one thing this test and
    /// the backend both know about it, which is *what it was made from*.
    ///
    /// The id is the server's to mint and the title is the model's to invent, so `metadata.sources`
    /// is the only handle there is. That it is also the fact the graph draws a weave-edge from (D19)
    /// is not a coincidence: it is the one connection in this system a person actually asserted.
    private func backendEventually(wove parents: [String], deadline: Int = 30) async throws -> String {
        for _ in 0..<deadline {
            let cards = try await Fixture.cards(on: "active")
            if let woven = cards.first(where: { $0.sources.sorted() == parents.sorted() }) {
                XCTAssertTrue(
                    woven.tags.contains("woven"),
                    "The backend made a card from those cards but does not call it woven."
                )
                return woven.id
            }
            try await Task.sleep(for: .seconds(1))
        }
        struct NeverWoven: Error {}
        XCTFail("The app opened a woven card the backend does not have.")
        throw NeverWoven()
    }

    /// A card, opened, and the cards the user's own mind says it is about.
    ///
    /// The section is fed by `GET /v1/cards/:id/similar` — a vector KNN this client neither computes
    /// nor second-guesses — so what a journey can prove is that the call really goes out, the
    /// neighbours really render, and tapping one really lands on *that* card. Which is the whole of
    /// §7.2, and none of it is provable without a real embedding index behind it.
    func testSimilarCardsRenderAndNavigate() async throws {
        let active = try await Fixture.cards(on: "active")
        let card = try XCTUnwrap(active.first, "Nothing is seeded; run Scripts/seed-test-data.sh.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.card(card.id)).tap()
        XCTAssertTrue(app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 10))

        // It appears when the answer does, and not before — the card is readable in the meantime.
        let similar = app.element(AccessibilityID.similar)
        XCTAssertTrue(
            similar.waitForExistence(timeout: 20),
            "The open card never showed what it is similar to. With a seeded corpus and a live index, it has neighbours."
        )

        // A neighbour is a card, and it opens like one. Which neighbour the index names is the
        // *backend's* claim, so the journey asks the backend rather than assuming — asserting on a
        // particular card here would be a test of the embedding, not of this client.
        //
        // Looked for *within the section*, not in the app: a neighbour can perfectly well be a card
        // that is also sitting on the feed underneath, and it wears the same name in both places
        // because it is the same card (D20). Reaching for it app-wide would be reaching for whichever
        // of the two the tree handed over first.
        let neighbour = try await Fixture.neighbour(of: card.id)
        let tile = similar.descendants(matching: .any)[AccessibilityID.card(neighbour)].firstMatch
        XCTAssertTrue(
            tile.waitForExistence(timeout: 10),
            "The card the index calls this one's nearest neighbour is not in its similar section."
        )

        tile.tap()
        XCTAssertTrue(
            app.element(AccessibilityID.cardDetail).waitForExistence(timeout: 10),
            "Tapping a neighbour opened nothing."
        )
        // And it is the neighbour that is open now — its own neighbourhood is the one being asked
        // for, so the section is about *this* card, not the one we came from.
        XCTAssertTrue(
            app.element(AccessibilityID.similar).waitForExistence(timeout: 20),
            "The neighbour opened but was never asked what it is about."
        )
    }

    /// Switching shelves goes to the backend, not to a client-side filter over cards we
    /// already had: the archived card is one the active feed never held.
    func testArchivedShelfShowsWhatTheFeedDoesNot() async throws {
        let archived = try await Fixture.cards(on: "archived")
        let card = try XCTUnwrap(archived.first, "Nothing is seeded on the archived shelf.")

        let app = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.shelfMenu).tap()
        app.element(AccessibilityID.shelf(.archived)).tap()

        XCTAssertTrue(
            app.element(AccessibilityID.card(card.id)).waitForExistence(timeout: 10),
            "The archived shelf did not render the card the backend says is archived."
        )
    }

    /// A theme the user authored is still the app's theme after a force-quit.
    ///
    /// The only journey in the suite that has nothing to do with the backend, and the only one that
    /// writes something the app *keeps* — so it is the only one that starts by forgetting what
    /// previous runs wrote (`forgettingThemes`). It relaunches without that key, because a relaunch
    /// that cleared the file first would be a relaunch that proved nothing.
    ///
    /// What is asserted is the **colour**, not merely that a theme by that name came back. A
    /// `ThemeBook` that persisted its names and lost its palettes would satisfy the weaker test and
    /// fail the user — so the journey reads the hex back out of the field it typed it into, which is
    /// the one control in the editor that says what a colour actually *is*.
    func testAnAuthoredThemeSurvivesAForceQuit() throws {
        // Not a colour any preset holds, so it cannot pass by looking like something we shipped.
        let authored = "2E7D32"

        let app = XCUIApplication.launchedOnStorefront(forgettingThemes: true)
        XCTAssertTrue(app.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        app.element(AccessibilityID.themeMenu).tap()
        XCTAssertTrue(
            app.element(AccessibilityID.themeEditor).waitForExistence(timeout: 10),
            "The palette never opened."
        )

        // A preset is read-only, so authoring begins by forking it — and the fork is worn the moment
        // it exists, which is what makes the next line edit the theme the app is actually wearing.
        app.revealed(AccessibilityID.themeDuplicate).tap()

        let background = app.revealed(AccessibilityID.themeHex(Role.background.rawValue))
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        background.tap()
        // Whatever the fork's background was, typed over rather than appended to.
        background.press(forDuration: 1.1)
        app.menuItems["Select All"].firstMatch.tap()
        background.typeText("\(authored)\n")

        let name = app.revealed(AccessibilityID.themeName)
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        let authoredName = try XCTUnwrap(name.value as? String, "The authored theme has no name.")

        app.element(AccessibilityID.themeDone).tap()

        // The force-quit.
        app.terminate()
        let relaunched = XCUIApplication.launchedOnStorefront()
        XCTAssertTrue(relaunched.element(AccessibilityID.feedGrid).waitForExistence(timeout: 15))

        relaunched.element(AccessibilityID.themeMenu).tap()
        XCTAssertTrue(
            relaunched.element(AccessibilityID.themeEditor).waitForExistence(timeout: 10),
            "The palette never opened after the relaunch."
        )

        XCTAssertTrue(
            relaunched.element(AccessibilityID.theme(authoredName)).exists,
            "The theme the user authored is gone; only the shipped presets came back."
        )

        let restored = relaunched.revealed(AccessibilityID.themeHex(Role.background.rawValue))
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(
            restored.value as? String,
            authored,
            "The theme survived the relaunch but its colours did not — the app came back wearing a palette the user did not author."
        )
    }
}
