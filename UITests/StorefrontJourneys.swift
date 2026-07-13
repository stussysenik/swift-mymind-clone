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
