import XCTest

/// The pictures in docs/key-features.md, of invented people. Skipped unless
/// scripts/docs-screenshots.sh asks for them.
final class DocsShots: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOCS_SHOTS"] != nil, "only for scripts/docs-screenshots.sh")
        continueAfterFailure = true
    }

    private func start(_ who: String, _ extra: String...) {
        app.terminate()
        app.launchArguments = ["-resetStore", "-seedDocs", who, "-ai.enabled", "<false/>", "-targets.newBudgetNote", "<false/>", "-theme.palette", "sunset", "-theme.mode", "dark",
                               "-units.weight", "lb", "-units.volume", "oz", "-units.distance", "mi", "-units.length", "in", "-units.temperature", "f"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 25))
        sleep(3)
    }

    /// Slowly, so it stops where it's let go.
    private func scroll(_ share: CGFloat = 0.4) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5 + share / 2))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5 - share / 2)), withVelocity: .slow, thenHoldForDuration: 0.3)
    }

    /// Scroll until `element` is near the top.
    private func bring(_ element: XCUIElement, to y: CGFloat = 0.2) {
        for _ in 0..<16 {
            if element.exists {
                let off = element.frame.minY / app.frame.height - y
                if abs(off) < 0.06 { return }
                if off > 0 { scroll(min(0.6, max(0.08, off))) } else { return }
            } else { scroll(0.5) }
        }
    }

    private func text(_ label: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", label)).firstMatch }
    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func picture(_ name: String) {
        sleep(1)
        shot(name)
    }

    func testWeightLoss() {
        start("weight")
        picture("weight-dashboard")
        app.tabBars.buttons["Calendar"].tap()
        sleep(1)
        picture("weight-calendar")
        app.tabBars.buttons["Dashboard"].tap()
        let weight = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Weight,'")).firstMatch
        let title = text("Weight")
        bring(title, to: 0.35)
        if weight.exists { weight.tap() } else { title.tap() }
        sleep(2)
        picture("weight-trend")
        start("weight")
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["settings.goals"].tap()
        bring(app.staticTexts["Calorie budget"].firstMatch, to: 0.25)
        picture("weight-budget")
    }

    func testAthlete() {
        start("athlete")
        picture("athlete-dashboard")
        app.staticTexts.matching(identifier: "Tempo Run").element(boundBy: 1).press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["See the fueling"].waitForExistence(timeout: 5))
        app.buttons["See the fueling"].tap()
        sleep(1)
        app.navigationBars["Fueling"].swipeUp()
        sleep(1)
        picture("athlete-session")
        start("athlete")
        app.buttons["session.fuel"].firstMatch.tap()
        for (name, carbs, sodium) in [("Maple gel", "30", "110"), ("Lemon drink mix", "45", "500")] {
            app.buttons["fuel.custom"].tap()
            for (field, value) in [("name", name), ("carbs", carbs), ("sodium", sodium)] {
                app.textFields["fuel.custom.\(field)"].tap()
                app.typeText(value)
            }
            app.buttons["fuel.custom.add"].tap()
            XCTAssertTrue(app.buttons["fuel.custom"].waitForExistence(timeout: 5))
            sleep(1)
        }
        picture("athlete-fuel")
        app.buttons["Done"].firstMatch.tap()
        bring(any("form.advice"), to: 0.2)
        picture("athlete-form")
        app.tabBars.buttons["Workouts"].tap()
        app.buttons["workouts.lifts"].tap()
        app.staticTexts["Barbell Squat"].firstMatch.tap()
        sleep(1)
        picture("athlete-lift")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All Workouts'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lower Body'")).firstMatch.tap()
        app.buttons["workout.log"].tap()
        let ticks = app.buttons.matching(identifier: "set.done")
        for _ in 0..<8 where !(ticks.firstMatch.exists && ticks.firstMatch.isHittable) { scroll(0.3) }
        ticks.element(boundBy: 0).tap()
        ticks.element(boundBy: 1).tap()
        sleep(1)
        picture("athlete-sets")
        start("race")
        bring(app.buttons["race.card"], to: 0.3)
        app.buttons["race.card"].tap()
        XCTAssertTrue(any("race.countdown").waitForExistence(timeout: 5))
        picture("athlete-race")
        bring(any("race.timeline"), to: 0.3)
        picture("athlete-race-weeks")
    }

    func testGeneralHealth() {
        start("health", "-labs.enabled", "YES")
        picture("health-dashboard")
        bring(text("Sleep"))
        picture("health-sleep")
        app.tabBars.buttons["Stats"].tap()
        app.buttons["Food"].firstMatch.tap()
        app.buttons["90D"].firstMatch.tap()
        bring(text("Lab Panels"), to: 0.3)
        picture("health-labs")
        app.tabBars.buttons["Dashboard"].tap()
        for _ in 0..<6 { app.swipeDown(velocity: .fast) }
        app.buttons["dashboard.todayCard"].firstMatch.tap()
        let report = app.buttons["Nutrition Report"].firstMatch
        bring(report, to: 0.6)
        report.tap()
        sleep(1)
        picture("health-report")
    }

    func testShared() {
        start("weight", "-seedFriends")
        app.tabBars.buttons["Day Plan"].tap()
        XCTAssertTrue(app.buttons["dayplan.food"].waitForExistence(timeout: 10))
        sleep(2)
        scroll(-0.12) // the top card clear of the toolbar
        picture("shared-dayplan")
        func food(_ item: String) {
            app.buttons["dayplan.food"].tap()
            XCTAssertTrue(app.buttons[item].waitForExistence(timeout: 5))
            app.buttons[item].tap()
            sleep(2)
        }
        food("Saved meals & recipes")
        picture("shared-library")
        app.staticTexts["Sheet-Pan Salmon & Potatoes"].firstMatch.tap()
        sleep(1)
        bring(text("Ingredients"), to: 0.18)
        picture("shared-recipe")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        food("Prep & leftovers")
        picture("shared-prep")
        app.buttons["Done"].firstMatch.tap()
        food("Groceries")
        picture("shared-groceries")
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Dashboard"].tap()
        let card = app.buttons["friends.card"]
        bring(card, to: 0.4)
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(app.otherElements["friends.page"].waitForExistence(timeout: 8))
        sleep(1)
        picture("shared-friends")
        app.otherElements["friends.page"].buttons["Compete"].tap()
        sleep(1)
        picture("shared-friends-compete")
    }
}
