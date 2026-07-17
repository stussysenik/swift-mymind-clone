import MyMindCore
import XCTest

/// The scroll regression gate (§10.2). Distinct from the journeys on purpose: a journey asserts the
/// app did the right thing; this measures how smoothly it did it.
///
/// `scrollDecelerationMetric` reads the OS's own scroll signposts, so it measures the hitches the
/// feed actually drops as it decelerates on a device — the real scroll the budget (<5 ms/s hitch
/// ratio) is about, with no hand-placed instrumentation to drift from it. Against the local seeded
/// backend it proves the scroll is measurable and the gate is wired; the baseline it gates against
/// is recorded in the device performance pass (`ship-product-v1` §6.1), where a real device and a
/// release build make the number mean something.
@MainActor
final class PerformanceJourneys: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testFeedScrollHoldsItsFrame() {
        let app = XCUIApplication.launchedOnStorefront()
        let grid = app.element(AccessibilityID.feedGrid)
        XCTAssertTrue(
            grid.waitForExistence(timeout: 15),
            "The feed never rendered, so there was nothing to scroll."
        )

        // Fast flicks, because a hitch shows up under a flick and not a crawl; up then down so the
        // metric has a deceleration to read at each end.
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric]) {
            grid.swipeUp(velocity: .fast)
            grid.swipeDown(velocity: .fast)
        }
    }
}
