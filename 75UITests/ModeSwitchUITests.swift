import XCTest

/// Settings used to close, now and then taking the app with it, whenever a
/// new mode swapped the dashboard underneath.
final class ModeSwitchUITests: XCTestCase {
    func testSettingsStaysOpenThroughEveryMode() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))

        let page = app.buttons["Mode"].firstMatch
        if !app.buttons["mode.picker"].exists, page.waitForExistence(timeout: 2) { page.tap() }
        let picker = app.buttons["mode.picker"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        for mode in ["Athlete", "General Health", "Weight Loss", "Athlete", "Weight Loss", "General Health", "Weight Loss"] {
            picker.tap()
            let choice = app.buttons[mode].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 5), mode)
            choice.tap()
            sleep(1)
            XCTAssertEqual(app.state, .runningForeground)
            XCTAssertTrue(picker.waitForExistence(timeout: 5), "Settings closed on \(mode)")
        }
    }
}
