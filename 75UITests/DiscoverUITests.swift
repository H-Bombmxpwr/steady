import XCTest

/// Discover on a made-up feed, so none of these need the server or a network.
final class DiscoverUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openDiscover", "-sampleDiscover"] + extra
        addUIInterruptionMonitor(withDescription: "system alert") { alert in
            for label in ["Allow", "Allow While Using App", "OK", "Don't Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        app.launch()
        XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 20))
        // The layout is remembered from the last test.
        if app.buttons["discover.layout"].label == "Show as a feed" { app.buttons["discover.layout"].tap() }
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func find(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 8) {
        for _ in 0..<swipes where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, "\(element) should be there after scrolling")
    }

    private func first(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.buttons.matching(identifier: id).firstMatch }

    func testFeedShowsDishes() {
        let app = launch()
        app.buttons["discover.blood.decline"].tap()
        XCTAssertTrue(app.buttons["discover.blood.decline"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(first(app, "discover.title").waitForExistence(timeout: 5))
        snap(app, "feed")
        find(first(app, "discover.save"), in: app)
        XCTAssertTrue(first(app, "discover.add").exists)
        XCTAssertTrue(first(app, "discover.reject").exists)
        app.buttons["discover.filter.restaurants"].tapAfterScrolling(in: app)
        XCTAssertTrue(app.buttons["Sample: Grilled Chicken Protein Bowl"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["discover.filter.bloodWork"].exists, "no blood work filter until it's on")
        snap(app, "restaurants")
    }

    func testLayoutSwitchAndSwipe() {
        let app = launch()
        app.buttons["discover.blood.decline"].tap()
        app.buttons["discover.layout"].tap()
        let pages = app.scrollViews["discover.pages"]
        XCTAssertTrue(pages.waitForExistence(timeout: 5))
        func showing() -> String {
            let titles = app.buttons.matching(identifier: "discover.title").allElementsBoundByIndex.filter(\.isHittable)
            return titles.first?.label ?? ""
        }
        let before = showing()
        XCTAssertFalse(before.isEmpty)
        sleep(2)
        snap(app, "page-photo")
        // From the words under the picture, where a video page is swiped too.
        func swipe() {
            pages.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.84))
                .press(forDuration: 0.02, thenDragTo: pages.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            sleep(2)
        }
        swipe()
        let second = showing()
        XCTAssertNotEqual(before, second)
        sleep(6)
        snap(app, "page-video")
        swipe()
        XCTAssertNotEqual(second, showing(), "a page with a player can be swiped past")
        app.buttons["discover.layout"].tap()
        XCTAssertTrue(app.scrollViews["discover.feed"].waitForExistence(timeout: 5))
    }

    func testNotForMeAndUndo() {
        let app = launch()
        app.buttons["discover.blood.decline"].tap()
        let title = first(app, "discover.title")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        let name = title.label
        find(first(app, "discover.reject"), in: app)
        first(app, "discover.reject").tap()
        XCTAssertTrue(app.buttons["discover.undo"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons[name].exists)
        snap(app, "hidden")
        app.buttons["discover.undo"].tap()
        XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5))
    }

    func testDishPage() {
        let app = launch()
        app.buttons["discover.blood.decline"].tap()
        let title = first(app, "discover.title")
        find(title, in: app)
        title.tap()
        XCTAssertTrue(app.navigationBars["Dish"].waitForExistence(timeout: 5))
        sleep(1)
        snap(app, "dish")
        app.swipeUp()
        snap(app, "dish-ingredients")
        for _ in 0..<5 where !app.staticTexts["More like this"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["More like this"].exists)
        snap(app, "dish-more")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Discover"].waitForExistence(timeout: 5))
    }

    /// Nothing uses the results before Use, every dish they move says so, and
    /// Turn off takes all of it away.
    func testBloodWorkIsAskedLabelledAndTurnedOff() {
        let app = launch()
        XCTAssertTrue(app.buttons["discover.blood.use"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["discover.blood.label"].exists)
        XCTAssertFalse(app.buttons["discover.blood.off"].exists)
        snap(app, "blood-ask")
        app.buttons["discover.blood.use"].tap()
        XCTAssertTrue(app.buttons["discover.blood.off"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["discover.blood.use"].exists)
        let label = first(app, "discover.blood.label")
        find(label, in: app)
        snap(app, "blood-label")
        label.tap()
        XCTAssertTrue(app.navigationBars["Why this is here"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'not medical advice'")).firstMatch.exists)
        snap(app, "blood-why")
        app.navigationBars["Why this is here"].buttons["Done"].tap()
        app.buttons["discover.blood.off"].tap()
        XCTAssertTrue(app.buttons["discover.blood.off"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.buttons["discover.blood.label"].exists)
        XCTAssertFalse(app.buttons["discover.blood.use"].exists, "turning it off isn't an invitation to ask again")
    }

    func testSearch() {
        let app = launch()
        let field = app.textFields["discover.search"]
        field.tap()
        field.typeText("enchiladas")
        XCTAssertTrue(app.buttons["Turkey and Black Bean Enchiladas"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Chicken Curry"].exists)
        field.typeText("zz\n")
        XCTAssertTrue(app.staticTexts["No matches"].waitForExistence(timeout: 5))
        app.buttons["Clear search"].tap()
        XCTAssertTrue(app.staticTexts["No matches"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(first(app, "discover.title").waitForExistence(timeout: 5), "the feed comes back")
    }

    /// A restaurant dish needs nobody to read a recipe: it goes on the plan as
    /// eating out, and into a book as it is.
    func testRestaurantDishIsPlannedAndSaved() {
        let app = launch()
        app.buttons["discover.blood.decline"].tap()
        app.buttons["discover.filter.restaurants"].tapAfterScrolling(in: app)
        first(app, "discover.add").tap()
        XCTAssertTrue(app.navigationBars["Add to a meal"].waitForExistence(timeout: 5))
        snap(app, "order")
        app.navigationBars["Add to a meal"].buttons["Add"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Added to'")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["discover.undo"].exists)
        first(app, "discover.save").tap()
        sleep(2)
        snap(app, "books")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.navigationBars.count > 1 || !app.buttons["discover.save"].isHittable, "the book choice opened")
    }

    func testEmptyFeedSaysSo() {
        let app = XCUIApplication()
        app.launchArguments = ["-resetStore", "-seedDemo", "-openDiscover", "-discover.layout", "feed", "-emptyDiscover"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Nothing to show yet"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["You're caught up"].exists)
        snap(app, "empty")
    }

    func testLargeText() {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        snap(app, "large-ask")
        app.buttons["discover.blood.use"].tapAfterSwiping(in: app)
        find(first(app, "discover.title"), in: app)
        snap(app, "large-feed")
        find(first(app, "discover.reject"), in: app)
        snap(app, "large-buttons")
        app.buttons["discover.layout"].tap()
        sleep(2)
        XCTAssertTrue(first(app, "discover.save").isHittable, "the buttons fit on the page")
        snap(app, "large-page")
    }

    func testLight() {
        let app = launch(["-theme.mode", "light"])
        snap(app, "light-ask")
        app.buttons["discover.blood.use"].tap()
        sleep(2)
        snap(app, "light-feed")
        app.buttons["discover.layout"].tap()
        sleep(3)
        snap(app, "light-page")
    }
}

private extension XCUIElement {
    /// A chip off the side of its row.
    func tapAfterScrolling(in app: XCUIApplication) {
        for _ in 0..<4 where !isHittable { app.buttons["discover.filter.videos"].swipeLeft() }
        tap()
    }

    func tapAfterSwiping(in app: XCUIApplication) {
        for _ in 0..<6 where !(exists && isHittable) { app.swipeUp(velocity: .slow) }
        tap()
    }
}
