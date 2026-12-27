import XCTest

/// The swipeable day screen: moving between days, jumping back with Today,
/// and the progress-photo camera, all of which have to survive being driven
/// for real.
final class DayPagerUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for label in ["Allow", "Allow While Using App", "OK", "Don't Allow"] {
                let button = alert.buttons[label]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
        _ = app.staticTexts.firstMatch.waitForExistence(timeout: 15)
        app.swipeDown(velocity: .slow)
        return app
    }

    /// Calendar → Open Day → Log lands on today's page.
    private func openToday(_ app: XCUIApplication) {
        let tab = app.tabBars.buttons["Calendar"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let open = app.buttons["Open Day"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(app.tabBars.buttons["Day Plan"].isSelected, "a day opens on the Day Plan")
        app.buttons["dayplan.log"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10),
                      "the day screen should open on Today")
    }

    func testSwipeAwayThenTodayComesBack() {
        let app = launch()
        openToday(app)

        app.swipeRight()
        XCTAssertTrue(app.navigationBars["Yesterday"].waitForExistence(timeout: 5))
        app.swipeRight()

        let today = app.navigationBars.buttons["Today"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        today.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5),
                      "Today should bring the day screen back to today")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testDatePickerThenToday() {
        let app = launch()
        openToday(app)

        app.navigationBars.buttons["Pick a date"].tap()
        let go = app.buttons["Go"]
        XCTAssertTrue(go.waitForExistence(timeout: 5))
        // Pick the 1st of the month (or the 2nd when today is the 1st).
        let day = Calendar.current.component(.day, from: Date()) == 1 ? "2" : "1"
        let cell = app.datePickers.buttons.matching(NSPredicate(format: "label ENDSWITH %@ OR label CONTAINS %@", " \(day)", " \(day),")).firstMatch
        if cell.waitForExistence(timeout: 3) { cell.tap() }
        go.tap()

        let today = app.navigationBars.buttons["Today"]
        XCTAssertTrue(today.waitForExistence(timeout: 5))
        today.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testProgressPhotoCameraOpens() {
        let app = launch()
        openToday(app)

        let camera = app.buttons["Camera"]
        for _ in 0..<8 where !camera.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(camera.waitForExistence(timeout: 5))
        camera.tap()
        // The simulator has no camera, so the picker falls back to the library.
        sleep(3)
        XCTAssertEqual(app.state, .runningForeground, "opening the camera crashed the app")
    }
}

