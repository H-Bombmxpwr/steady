import XCTest

/// The Friends card has to open Friends from every mode's dashboard — the
/// athlete one included.
final class FriendsUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ seed: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", seed]
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for label in ["Allow", "Allow While Using App", "OK", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
        _ = app.staticTexts.firstMatch.waitForExistence(timeout: 10)
        app.swipeDown(velocity: .slow)
        return app
    }

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !(element.exists && element.isHittable) {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.1, thenDragTo: end)
        }
    }

    private func assertFriendsOpens(_ seed: String) {
        let app = launch(seed)
        let card = app.buttons["friends.card"]
        scrollTo(card, in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "no Friends card on the \(seed) dashboard")
        card.tap()
        XCTAssertTrue(app.buttons["Turn on Friends"].waitForExistence(timeout: 5),
                      "Friends card on the \(seed) dashboard didn't open Friends")
    }

    func testFriendsOpensFromWeightLossDashboard() { assertFriendsOpens("-seedDemo") }
    func testFriendsOpensFromAthleteDashboard() { assertFriendsOpens("-seedAthlete") }
    func testFriendsOpensFromGeneralHealthDashboard() { assertFriendsOpens("-seedHealth") }
}
