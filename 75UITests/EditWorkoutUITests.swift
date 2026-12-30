import XCTest

final class EditWorkoutUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launchArguments = ["-resetStore", "-seedAthlete"]
        app.launch()
        app.tabBars.buttons["Day Plan"].tap()
    }

    private func session(_ name: String) -> XCUIElement {
        app.buttons.matching(identifier: "session.menu").matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    }

    private func reveal(_ e: XCUIElement) {
        for _ in 0..<4 where !(e.exists && e.isHittable) { app.swipeDown(velocity: .slow) }
        for _ in 0..<10 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
    }

    func testEditThenMoveThenUseTheCalendars() {
        let workout = session("Core & Mobility")
        reveal(workout)
        shot("dayplan-grips")
        workout.tap()
        app.buttons["Edit"].firstMatch.tap()
        let name = app.textFields["workout.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(" Plus")
        shot("edit-workout")
        app.buttons["workout.save"].tap()
        let renamed = session("Plus")
        XCTAssertTrue(renamed.waitForExistence(timeout: 5))

        reveal(renamed)
        renamed.tap()
        XCTAssertTrue(app.buttons["Use the calendar's version"].waitForExistence(timeout: 5))
        app.buttons["Move to another day"].firstMatch.tap()
        let tomorrow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'move.'")).firstMatch
        XCTAssertTrue(tomorrow.waitForExistence(timeout: 5))
        shot("move-sheet")
        tomorrow.tap()
        XCTAssertTrue(renamed.waitForNonExistence(timeout: 5), "still here")
        reveal(app.buttons["Next day"])
        app.buttons["Next day"].tap()
        reveal(renamed)
        XCTAssertTrue(renamed.exists, "not on the next day")
    }

    func testDraggingToTomorrow() {
        let workout = session("Core & Mobility")
        reveal(workout)
        XCTAssertTrue(app.descendants(matching: .any)["drag.tip"].exists)
        let from = workout.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        // Above the tab bar, where the day appears.
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86))
        from.press(forDuration: 0.8, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(workout.waitForNonExistence(timeout: 5), "it didn't leave")
        XCTAssertFalse(app.descendants(matching: .any)["drag.tip"].exists, "the tip goes after one drag")
        reveal(app.buttons["Next day"])
        app.buttons["Next day"].tap()
        reveal(workout)
        XCTAssertTrue(workout.exists)
        shot("dragged-to-tomorrow")
    }
}
