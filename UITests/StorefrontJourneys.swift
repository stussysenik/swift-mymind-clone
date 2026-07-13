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
}
