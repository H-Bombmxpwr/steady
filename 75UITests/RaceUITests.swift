import XCTest

/// Setting a race, and finding it on the dashboard, its own page, the
/// Calendar, and the Day Plan.
final class RaceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ seeds: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedAthlete"] + seeds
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

    private func scroll(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.8))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    private func find(_ element: XCUIElement, in app: XCUIApplication, _ message: String) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(element.exists && element.isHittable) { scroll(app) }
        XCTAssertTrue(element.exists && element.isHittable, message)
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testSettingARace() {
        let app = launch("-seedRace")
        find(app.buttons["race.set"], in: app, "no race card")
        attach("race-empty")
        app.buttons["race.set"].tap()
        let distance = app.buttons["race.distance"].firstMatch
        XCTAssertTrue(distance.waitForExistence(timeout: 5))
        attach("race-setup")
        // A marathon in eight weeks isn't on, and it says so.
        distance.tap()
        app.buttons["Marathon"].firstMatch.tap()
        find(app.buttons["race.instead"], in: app, "too soon, and nothing offered instead")
        attach("race-too-soon")
        app.buttons["race.instead"].tap()
        XCTAssertFalse(app.buttons["race.instead"].waitForExistence(timeout: 2))
        attach("race-ready")
        app.buttons["race.save"].tap()

        let card = app.buttons["race.card"]
        find(card, in: app, "the goal isn't on the dashboard")
        attach("race-card")
        card.tap()
        let run = app.buttons["race.run"].firstMatch
        find(run, in: app, "no runs this week")
        attach("race-plan")
        let timeline = app.descendants(matching: .any)["race.timeline"].firstMatch
        for _ in 0..<6 where !timeline.exists { scroll(app) }
        XCTAssertTrue(timeline.exists, "no weeks")
        for _ in 0..<2 { scroll(app) }
        attach("race-weeks")
        for _ in 0..<8 where !(run.exists && run.isHittable) { app.swipeDown() }
        run.tap()
        let session = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Run'")).firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 10), "the run isn't on the Day Plan")
        attach("race-day-plan")
    }

    func testAPlanUnderWay() {
        let app = launch("-seedRaceGoal")
        find(app.buttons["race.card"], in: app, "no card")
        attach("race-under-way-card")
        app.buttons["race.card"].tap()
        XCTAssertTrue(app.staticTexts["race.countdown"].firstMatch.waitForExistence(timeout: 5))
        attach("race-under-way")
        scroll(app); scroll(app)
        attach("race-under-way-food")
        scroll(app); scroll(app)
        attach("race-under-way-weeks")
        app.navigationBars.buttons.firstMatch.tap()

        // 90 days out: three months on.
        app.tabBars.buttons["Calendar"].tap()
        let flag = app.images["Race day"].firstMatch
        for _ in 0..<4 where !flag.exists { app.buttons["Next"].firstMatch.tap() }
        attach("race-calendar-month")
        XCTAssertTrue(flag.exists, "race day isn't marked")
        flag.tap()
        attach("race-calendar-day")
        XCTAssertTrue(app.descendants(matching: .any)["race.day"].firstMatch.waitForExistence(timeout: 5))
        find(app.buttons["Open Day"].firstMatch, in: app, "no way to the day")
        app.buttons["Open Day"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["race.day"].firstMatch.waitForExistence(timeout: 10), "race day isn't on the Day Plan")
        attach("race-day-plan-race")
    }
}
