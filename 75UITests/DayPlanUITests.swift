import XCTest

/// The Day Plan is where every day, meal and workout link in the app lands.
final class DayPlanUITests: XCTestCase {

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

    /// Scroll without tapping — a fast swipe over a card of buttons reads as
    /// a tap often enough to make this flaky.
    private func scroll(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.1, thenDragTo: end)
    }

    func testDayPlanTabOpens() {
        let app = launch()
        let tab = app.tabBars.buttons["Day Plan"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15), "the Day Plan tab should exist")
        tab.tap()
        XCTAssertTrue(app.buttons["dayplan.adjust"].waitForExistence(timeout: 10),
                      "the Day Plan tab opened on nothing")
    }

    /// Lunch keeps happening at 2:30: the plan asks, and moves it only then.
    func testOffersToMoveAMealThatDrifted() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-seedLateLunch"]
        app.launch()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Day Plan"].tap()
        let move = app.buttons["mealtime.move.lunch"]
        XCTAssertTrue(move.waitForExistence(timeout: 10))
        shot("meal time offer")
        move.tap()
        XCTAssertTrue(move.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '2:30'")).firstMatch.waitForExistence(timeout: 5))
        shot("lunch moved")
    }

    /// Five tabs, and the last one is Workouts every time — no system "More"
    /// list, and no picker asking which screen you meant.
    func testLastTabIsAlwaysWorkouts() {
        let app = launch()
        XCTAssertFalse(app.tabBars.buttons["More"].exists,
                       "the system More tab should be gone entirely")
        XCTAssertFalse(app.tabBars.buttons["Photos"].exists,
                       "Photos moved to the Calendar — it shouldn't hold a tab")

        let workouts = app.tabBars.buttons["Workouts"]
        XCTAssertTrue(workouts.waitForExistence(timeout: 15))
        workouts.tap()

        // Straight there: no sheet in between.
        XCTAssertFalse(app.buttons["overflow.workouts"].exists,
                       "tapping Workouts should not ask which screen you meant")
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 5),
                      "the Workouts tab opened on nothing")
    }

    /// Workouts tab → All Workouts → tap one. The library is a pushed view,
    /// and its rows used value-based links resolved by a `navigationDestination`
    /// declared back on the Workouts form — which isn't on screen any more by
    /// then, so the tap pushed a broken screen you had to back out of.
    func testTappingAWorkoutOpensItsEditor() {
        let app = launch()
        let tab = app.tabBars.buttons["Workouts"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()

        // The row stacks a title and a subtitle, so its accessibility label
        // is the two joined — match the prefix.
        let library = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'All Workouts'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 5),
                      "the seeded plan should have a workout library")
        library.tap()
        XCTAssertTrue(app.navigationBars["All Workouts"].waitForExistence(timeout: 5))

        let row = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'Upper Body'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the seeded workout should be listed")
        row.tap()

        // The editor's own content. If the link couldn't resolve its
        // destination, this is a blank screen.
        XCTAssertTrue(app.staticTexts["Bench Press"].waitForExistence(timeout: 10),
                      "tapping a workout went nowhere — the destination didn't resolve")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).exists,
                      "no back button — the push replaced the stack instead of adding to it")
    }

    /// Photos hangs off the Calendar now, and has to actually arrive — it
    /// owns a NavigationStack of its own, which is the same trap the day plan
    /// fell into.
    func testPhotosPushesFromTheCalendar() {
        let app = launch()
        let calendar = app.tabBars.buttons["Calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 15))
        calendar.tap()

        let photos = app.buttons["calendar.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5),
                      "the Calendar should offer a way into Progress Photos")
        photos.tap()

        XCTAssertTrue(app.navigationBars["Progress Photos"].waitForExistence(timeout: 10),
                      "Progress Photos went nowhere — the destination is empty")
        XCTAssertTrue(app.navigationBars.buttons.element(boundBy: 0).exists,
                      "no back button — the push replaced the stack instead of adding to it")
    }

    /// Settings has one home: the dashboard.
    func testDayPlanHasNoSettingsGear() {
        let app = launch()
        let tab = app.tabBars.buttons["Day Plan"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(app.buttons["dayplan.adjust"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Settings"].exists,
                       "Settings belongs on the dashboard, not on every tab")
    }

    func testPlanTheWholeDayGoesToTheDayPlan() {
        let app = launch()

        let openToday = app.buttons["dashboard.today"].firstMatch
        XCTAssertTrue(openToday.waitForExistence(timeout: 15))
        openToday.tap()

        let link = app.buttons["Plan the Whole Day"].firstMatch
        for _ in 0..<6 where !link.exists {
            scroll(app)
        }
        XCTAssertTrue(link.waitForExistence(timeout: 5),
                      "\"Plan the Whole Day\" should be in the Food section of Today")
        link.tap()

        XCTAssertTrue(app.buttons["dayplan.adjust"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Day Plan"].isSelected)
        // And back the other way.
        app.buttons["dayplan.log"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 10))
    }

    /// Tapping a session offers a menu: check it off, or open it as a workout
    /// in the Workouts tab.
    func testTappingASessionChecksItOffOrOpensIt() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedAthlete"]
        app.launch()
        let tab = app.tabBars.buttons["Day Plan"]
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(tab.waitForExistence(timeout: 15))

        // Twice: the second must replace whatever the first left open.
        for name in ["Core & Mobility", "Threshold 3x12"] {
            tab.tap()
            let row = app.buttons.matching(NSPredicate(
                format: "identifier == 'session.menu' AND label CONTAINS %@", name)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            for _ in 0..<6 where !row.isHittable { scroll(app) }
            sleep(1)
            row.tap()
            XCTAssertTrue(app.buttons["Open workout"].firstMatch.waitForExistence(timeout: 5))
            // The seed already logged a ride, which answers the threshold one.
            XCTAssertEqual(app.buttons["Check it off"].firstMatch.exists, name == "Core & Mobility")
            app.buttons["Open workout"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 10))
            XCTAssertTrue(app.tabBars.buttons["Workouts"].isSelected)
        }
        app.buttons["workout.log"].tap()
        XCTAssertTrue(app.navigationBars["Add Workout"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["Name (e.g., Upper body, Run)"].value as? String, "Threshold 3x12")

        tab.tap()
        let row = app.buttons.matching(NSPredicate(
            format: "identifier == 'session.menu' AND label CONTAINS 'Core'")).firstMatch
        for _ in 0..<6 where !row.isHittable { scroll(app) }
        row.tap()
        app.buttons["Check it off"].firstMatch.tap()
        sleep(1)
        for _ in 0..<6 where !row.isHittable { scroll(app) }
        row.tap()
        XCTAssertTrue(app.buttons["Undo check-off"].firstMatch.waitForExistence(timeout: 5))
    }

    /// Pulling down on the Day Plan and the dashboard refreshes everything
    /// and says how it went.
    func testPullingDownRefreshes() {
        let app = launch()
        for tab in ["Dashboard", "Day Plan"] {
            app.tabBars.buttons[tab].tap()
            let note = app.staticTexts["refresh.note"]
            XCTAssertTrue(note.waitForNonExistence(timeout: 10))
            app.scrollViews.firstMatch.swipeDown(velocity: .fast)   // to the top
            XCTAssertTrue(note.waitForNonExistence(timeout: 15))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.25))
            start.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.85)))
            XCTAssertTrue(note.waitForExistence(timeout: 20), "no refresh on \(tab)")
        }
    }
}
