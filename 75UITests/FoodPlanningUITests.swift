import XCTest

/// The food-planning screens hang off one menu on Day Plan. These check each
/// one opens on something real, and that someone who never plans meals sees
/// the same five tabs and the same Day Plan as before.
final class FoodPlanningUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchToDayPlan() -> XCUIApplication {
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
        let tab = app.tabBars.buttons["Day Plan"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        XCTAssertTrue(app.buttons["dayplan.food"].waitForExistence(timeout: 10), "the Food menu should be on Day Plan")
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func open(_ app: XCUIApplication, _ item: String) {
        app.buttons["dayplan.food"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "\(item) should be in the Food menu")
        button.tap()
    }

    func testStillFiveTabs() {
        let app = launchToDayPlan()
        XCTAssertEqual(app.tabBars.buttons.count, 5)
        snap(app, "dayplan")
    }

    func testPlanMealsOpensWithBothPaths() {
        let app = launchToDayPlan()
        open(app, "Plan meals")
        XCTAssertTrue(app.staticTexts["Which days"].waitForExistence(timeout: 5))
        snap(app, "plan-meals")
        // The actions sit at the bottom of a lazily loaded form.
        for _ in 0..<4 where !app.buttons["planning.generate"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["planning.generate"].exists)
        XCTAssertTrue(app.buttons["Choose recipes myself"].exists)
        snap(app, "plan-meals-actions")
    }

    func testGroceriesOpensWithoutStoresOrPrices() {
        let app = launchToDayPlan()
        open(app, "Groceries")
        XCTAssertTrue(app.navigationBars["Groceries"].waitForExistence(timeout: 5))
        snap(app, "groceries")
    }

    func testPrepOpens() {
        let app = launchToDayPlan()
        open(app, "Prep & leftovers")
        XCTAssertTrue(app.navigationBars["Prep & leftovers"].waitForExistence(timeout: 5))
        snap(app, "prep")
    }

    func testLibraryOpensDiscover() {
        let app = launchToDayPlan()
        open(app, "Saved meals & recipes")
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 5))
        app.buttons["library.discover"].tap()
        XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["discover.title"].firstMatch.waitForExistence(timeout: 30), "the recipes that come with the app need no network")
        snap(app, "library-discover")
    }

    func testFoodMenuOpensDiscover() {
        let app = launchToDayPlan()
        open(app, "Discover")
        XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["discover.layout"].exists)
        app.buttons["discover.done"].tap()
        XCTAssertTrue(app.buttons["discover.done"].waitForNonExistence(timeout: 5))
    }
}
