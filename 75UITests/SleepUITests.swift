import XCTest

final class SleepUITests: XCTestCase {
    func testTypingInLastNight() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedAthlete"]
        app.launch()
        let add = app.buttons["sleep.type"]
        for _ in 0..<12 where !(add.exists && add.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(add.exists, "nowhere to type it in")
        XCTAssertEqual(add.label, "Add last night's sleep")
        add.tap()
        let stepper = app.steppers["sleep.hours"]
        XCTAssertTrue(stepper.waitForExistence(timeout: 5))
        stepper.buttons.element(boundBy: 0).tap()
        stepper.buttons.element(boundBy: 0).tap()
        shot("sleep-sheet")
        app.buttons["sleep.save"].tap()
        XCTAssertTrue(app.staticTexts["7h 30m"].waitForExistence(timeout: 5))
        XCTAssertEqual(add.label, "Change last night's sleep")
        shot("sleep-card")
    }
}
