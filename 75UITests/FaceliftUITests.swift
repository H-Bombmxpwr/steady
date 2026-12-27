import XCTest

/// The paths the 2.0 redesign added or moved.
final class FaceliftUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "System alert") { alert in
            for label in ["Allow", "OK", "Don’t Allow"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    private func launch(_ args: String...) {
        app.launchArguments = ["-resetStore"] + args
        app.launch()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 15), "no quick log row")
    }

    func testQuickWeightSavesToToday() {
        launch("-seedDemo")
        app.buttons["quick.weight"].tap()
        let field = app.textFields["Weight in pounds"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let before = field.value as? String
        app.buttons["Up a tenth"].tap()
        let after = field.value as? String
        XCTAssertNotEqual(before, after)
        app.buttons["Save"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        app.buttons["quick.weight"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, after, "the weigh-in didn't stick")
    }

    func testHidingACardTakesItOffTheDashboard() {
        launch("-seedDemo")
        let arrange = app.buttons["dashboard.arrange"]
        for _ in 0..<6 where !(arrange.exists && arrange.isHittable) { app.swipeUp() }
        arrange.tap()
        let toggle = app.switches["This Week"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["THIS WEEK"].waitForNonExistence(timeout: 5))
        // Put it back: the layout outlives a store reset.
        arrange.tap()
        app.buttons["Reset to default"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["THIS WEEK"].waitForExistence(timeout: 5))
    }

    func testRecentFoodLogsAndStaysPut() {
        launch("-seedDemo")
        app.buttons["quick.food"].tap()
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Log ' AND label ENDSWITH ' again'")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5), "no recent foods without scrolling")
        XCTAssertTrue(again.isHittable, "recents are pushed off the first screen")
        again.tap()
        XCTAssertTrue(app.buttons["Done (1)"].waitForExistence(timeout: 5), "logging left the screen")
    }

    private func keepScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testCarbGoalAndADayOfItsOwn() {
        launch("-seedDemo")
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["settings.goals"].tap()
        let macros = app.buttons["settings.macros"]
        for _ in 0..<5 where !(macros.exists && macros.isHittable) { app.swipeUp() }
        macros.tap()
        let carbs = app.switches["Set my own carbs"]
        XCTAssertTrue(carbs.waitForExistence(timeout: 5))
        carbs.switches.firstMatch.tap()
        XCTAssertTrue(app.switches["Count net carbs"].waitForExistence(timeout: 3))
        keepScreenshot("macros")
        let saturday = app.buttons["macro.day.7"]
        for _ in 0..<3 where !(saturday.exists && saturday.isHittable) { app.swipeUp() }
        saturday.tap()
        XCTAssertTrue(app.navigationBars["Saturday"].waitForExistence(timeout: 5))
        app.steppers["macro.shift"].buttons.element(boundBy: 1).tap()
        keepScreenshot("saturday")
        app.navigationBars["Saturday"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Saturday, +50 cal"].waitForExistence(timeout: 5), "the shift isn't listed")
        keepScreenshot("days")
    }

    func testCopyingFoodToSeveralDays() {
        launch("-seedDemo")
        app.buttons["dashboard.todayCard"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        app.buttons["Select"].firstMatch.tap()
        let all = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Select all'")).firstMatch
        for _ in 0..<5 where !(all.exists && all.isHittable) { app.swipeUp() }
        all.tap()
        app.buttons["Copy"].firstMatch.tap()
        let several = app.switches["transfer.several"]
        for _ in 0..<4 where !(several.exists && several.isHittable) { app.swipeUp() }
        several.switches.firstMatch.tap()
        app.swipeUp()
        keepScreenshot("several")
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5) || app.collectionViews.count > 1, "no calendar")
        XCTAssertFalse(app.navigationBars.buttons["Copy"].isEnabled, "nothing picked yet")
    }

    func testCustomFoodOffersTheLabel() {
        launch("-seedDemo")
        app.buttons["quick.food"].tap()
        let custom = app.buttons["Custom Food"].firstMatch
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<6 where !(custom.exists && custom.isHittable) { app.swipeUp() }
        custom.tap()
        XCTAssertTrue(app.textFields["custom.name"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Label from Photos"].exists)
        keepScreenshot("custom")
    }

    func testEverySettingsPageOpens() {
        launch("-seedAthlete")
        app.buttons["Settings"].firstMatch.tap()
        for (id, landmark) in [("goals", "Goals & Targets"), ("food", "Food"), ("connections", "Connections"), ("training", "Training & Health"),
                               ("appearance", "Appearance"), ("notifications", "Notifications"), ("data", "Privacy & Data")] {
            let row = app.buttons["settings.\(id)"]
            for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
            XCTAssertTrue(row.exists, "no \(id) row")
            row.tap()
            XCTAssertTrue(app.navigationBars[landmark].waitForExistence(timeout: 5), "\(id) didn't open")
            app.navigationBars[landmark].buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        }
    }

    func testFriendsCheerAndDetail() {
        launch("-seedDemo", "-seedFriends")
        let card = app.buttons["friends.card"]
        for _ in 0..<5 where !(card.exists && card.frame.maxY < app.frame.height * 0.85) { app.swipeUp(velocity: .slow) }
        // On the faces: they used to sit in a scroll view that ate the tap.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        let cheer = app.buttons["Cheer Riley on"]
        for _ in 0..<4 where !(cheer.exists && cheer.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(cheer.exists, "Friends didn't open")
        cheer.tap()
        XCTAssertTrue(app.navigationBars["Friends"].exists, "cheering opened the friend instead")
        app.staticTexts["Jo"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Jo"].waitForExistence(timeout: 5))
    }

    func testFriendsSendWorkoutsAndTrainTogether() {
        launch("-seedDemo", "-seedFriends")
        let card = app.buttons["friends.card"]
        for _ in 0..<5 where !(card.exists && card.frame.maxY < app.frame.height * 0.85) { app.swipeUp(velocity: .slow) }
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        func reveal(_ e: XCUIElement) {
            for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
        }
        func snap(_ name: String) {
            let shot = XCTAttachment(screenshot: app.screenshot()); shot.name = name; shot.lifetime = .keepAlways; add(shot)
        }

        let workout = app.buttons["offer.workout"]
        reveal(workout)
        snap("friends-offers")
        workout.tap()
        XCTAssertTrue(app.buttons["offer.add"].waitForExistence(timeout: 5))
        snap("friends-received")
        app.buttons["offer.add"].tap()
        XCTAssertTrue(workout.waitForNonExistence(timeout: 5), "an added workout still asks")

        let yes = app.buttons["offer.yes"]
        reveal(yes)
        yes.tap()
        XCTAssertTrue(app.staticTexts["It's on your Day Plan."].waitForExistence(timeout: 5))

        let plan = app.buttons["friends.train"]
        reveal(plan)
        plan.tap()
        XCTAssertTrue(app.textFields["train.name"].waitForExistence(timeout: 5))
        app.textFields["train.name"].tap()
        app.textFields["train.name"].typeText("Hill Repeats\n")
        snap("friends-train")
        let jo = app.buttons["pick.Jo"]
        reveal(jo)
        jo.tap()
        app.buttons["Invite"].tap()
        XCTAssertTrue(app.staticTexts["Hill Repeats"].waitForExistence(timeout: 5), "the invite isn't listed")

        reveal(app.buttons["challenge.join"])
        XCTAssertTrue(app.buttons["challenge.join"].exists, "a steps challenge shares without asking")
        snap("friends-challenges")
    }

    func testNewWorkoutOpensForExercises() {
        launch("-seedDemo")
        app.tabBars.buttons["Workouts"].tap()
        app.buttons["workouts.add"].tap()
        app.buttons["New Workout"].tap()
        let name = app.textFields["Name (e.g., Chest Day)"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Facelift Day")
        app.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["workout.log"].waitForExistence(timeout: 5), "the new workout didn't open")
    }

    func testWidgetEditorChangesStick() {
        launch("-seedDemo")
        openWidgets()
        let follow = app.switches["Match my daily goals"]
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        if follow.value as? String == "1" { follow.switches.firstMatch.tap() }
        let first = app.buttons["widget.dial.1"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        // Not the dashboard's Weight button, which is still there behind the sheet.
        let choice = app.buttons.matching(NSPredicate(format: "label == 'Weight' AND identifier != 'quick.weight'"))
            .allElementsBoundByIndex.last { $0.isHittable }
        XCTAssertNotNil(choice, "Weight isn't in the menu")
        choice?.tap()
        sleep(1)
        XCTAssertTrue(first.label.contains("Weight") || (first.value as? String ?? "").contains("Weight"), first.debugDescription)
        // Leave and come back: it was saved, not just shown.
        app.navigationBars["Widgets"].buttons.firstMatch.tap()
        app.buttons["Widgets"].firstMatch.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("Weight") || (first.value as? String ?? "").contains("Weight"))
        follow.switches.firstMatch.tap()   // back to following the goals
    }

    private func openWidgets() {
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["settings.appearance"]
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        let widgets = app.buttons["Widgets"].firstMatch
        for _ in 0..<4 where !(widgets.exists && widgets.isHittable) { app.swipeUp() }
        widgets.tap()
    }

    /// Something else logged at a planned meal: asked once, on the plan.
    func testAteSomethingElseIsAskedOnThePlan() {
        launch("-seedDemo", "-seedPlanned")
        app.tabBars.buttons["Day Plan"].tap()
        let instead = app.buttons["plan.instead"]
        for _ in 0..<6 where !(instead.exists && instead.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(instead.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["plan.both"].exists)
        instead.tap()
        XCTAssertTrue(instead.waitForNonExistence(timeout: 5))
        app.buttons["meal.lunch"].firstMatch.tap()   // answered, so the row has closed
        XCTAssertTrue(app.buttons["Plan again"].waitForExistence(timeout: 5), "the dish should be let go, not deleted")
    }

    func testNotYetKeepsThePlannedDish() {
        launch("-seedDemo", "-seedPlanned")
        app.tabBars.buttons["Day Plan"].tap()
        let log = app.buttons["plan.notYet"]
        for _ in 0..<6 where !(log.exists && log.isHittable) { app.swipeUp(velocity: .slow) }
        log.tap()
        XCTAssertTrue(log.waitForNonExistence(timeout: 5))
        app.buttons["meal.lunch"].firstMatch.tap()
        XCTAssertTrue(app.buttons["plan.logMeal"].waitForExistence(timeout: 5), "putting it off keeps the plan")
    }

    /// A day tapped anywhere opens on the Day Plan.
    func testDaysOpenOnTheDayPlan() {
        launch("-seedAthlete", "-seedSleep")
        let session = app.staticTexts["Core & Mobility"].firstMatch
        for _ in 0..<3 where !session.isHittable { app.swipeUp(velocity: .slow) }
        session.tap()
        XCTAssertTrue(app.tabBars.buttons["Day Plan"].isSelected)
        XCTAssertTrue(app.buttons["dayplan.adjust"].waitForExistence(timeout: 5))
        app.buttons["Next day"].tap()
        XCTAssertTrue(app.buttons["dayplan.backToToday"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["dayplan.log"].exists, "there's nothing to log on a day that hasn't come")
        app.buttons["dayplan.backToToday"].tap()
        XCTAssertTrue(app.buttons["dayplan.log"].waitForExistence(timeout: 5))
    }

    /// Sideways between the main screens, but not off either end, and not from
    /// inside something that scrolls sideways or a screen you've gone into.
    func testSwipingMovesBetweenTabs() {
        launch("-seedDemo")
        let tabs = app.tabBars.buttons
        app.swipeLeft()
        XCTAssertTrue(tabs["Day Plan"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.swipeLeft()
        XCTAssertTrue(tabs["Stats"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.swipeRight()
        app.swipeRight()
        XCTAssertTrue(tabs["Dashboard"].wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.swipeRight()
        XCTAssertTrue(tabs["Dashboard"].isSelected)

        // The badges scroll sideways themselves, and keep their swipe.
        let badges = app.staticTexts["MILESTONES"].firstMatch
        for _ in 0..<8 where !(badges.exists && badges.isHittable && badges.frame.maxY < app.frame.height * 0.7) { app.swipeUp(velocity: .slow) }
        let row = badges.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: 90))
        row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: -170, dy: 0)))
        sleep(1)
        XCTAssertTrue(tabs["Dashboard"].isSelected, "swiping the badges changed tabs")
    }

    func testDraggingTheGlassChangesTabs() {
        launch("-seedDemo")
        let bar = app.tabBars.firstMatch
        let first = bar.buttons["Dashboard"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let calendar = bar.buttons["Calendar"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        first.press(forDuration: 0.3, thenDragTo: calendar, withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(1)
        XCTAssertTrue(bar.buttons["Calendar"].isSelected)
        XCTAssertTrue(app.navigationBars["Calendar"].isHittable || app.staticTexts["Calendar"].firstMatch.isHittable)
        // Tapping still works afterwards, and so does what's on the screen.
        bar.buttons["Dashboard"].tap()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 5))
        app.buttons["quick.weight"].tap()
        XCTAssertTrue(app.textFields["Weight in pounds"].waitForExistence(timeout: 5))
    }

    func testEveryAppIconIsListed() {
        launch("-seedDemo")
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons["settings.appearance"]
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        let last = app.buttons["Rose, dark"]
        for _ in 0..<5 where !(last.exists && last.isHittable) { app.swipeUp() }
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(app.buttons["Emerald, dark"].exists)
        keepScreenshot("icons")
    }

    func testTodayCardOpensTodaysLog() {
        launch("-seedDemo")
        app.buttons["dashboard.todayCard"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        // In here a swipe changes the day, not the tab.
        app.swipeLeft()
        XCTAssertTrue(app.navigationBars["Tomorrow"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Dashboard"].isSelected)
    }

    func testRecordedWorkoutShowsItsMap() {
        launch("-seedDemo", "-seedRoute")
        app.buttons["dashboard.today"].firstMatch.tap()
        let run = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Morning Run'")).firstMatch
        for _ in 0..<8 where !(run.exists && run.isHittable) { app.swipeUp() }
        run.tap()
        XCTAssertTrue(app.descendants(matching: .any)["recording.map"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["4.62"].exists)
    }

    /// Hold a row, drag it, and it stays at the new time until reset.
    func testHoldingARowMovesIt() {
        launch("-seedAthlete")
        app.tabBars.buttons["Day Plan"].tap()
        app.buttons["Next day"].tap()
        for row in [app.buttons["meal.lunch"].firstMatch, app.buttons["session.menu"].firstMatch] {
            for _ in 0..<6 where !(row.exists && row.isHittable && row.frame.maxY < app.frame.height * 0.7) { app.swipeUp(velocity: .slow) }
            sleep(1)
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 55)), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
            XCTAssertFalse(app.buttons["Open workout"].exists, "holding opened the menu instead")
        }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Moved from'")).firstMatch.exists
                      || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Moved from'")).firstMatch.exists, "the workout didn't move")
        let reset = app.buttons["Back to the normal day"]
        for _ in 0..<6 where !(reset.exists && reset.isHittable) { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(reset.exists)
        reset.tap()
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
    }

    func testUndoTakesBackWater() {
        launch("-seedDemo")
        app.buttons["quick.water"].tap()
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Added 8 oz of water"].exists)
        undo.tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 4))
    }

    func testScrollingShrinksTheHeader() {
        launch("-seedDemo")
        let slim = app.descendants(matching: .any)["dashboard.slim"].firstMatch
        XCTAssertFalse(slim.exists)
        app.swipeUp()
        XCTAssertTrue(slim.waitForExistence(timeout: 4))
    }

    /// Five steps, and the rest waits on the dashboard.
    func testSetupIsShortAndLeavesTheRestForLater() {
        app.launchArguments = ["-resetStore"]
        app.launch()
        let next = app.buttons["setup.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 12))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Weight Loss'")).firstMatch.tap()
        next.tap()
        XCTAssertTrue(app.buttons["setup.health"].waitForExistence(timeout: 5))
        let garmin = app.buttons["watch.garmin"]
        XCTAssertTrue(garmin.exists)
        garmin.tap()
        XCTAssertTrue(garmin.isSelected)
        XCTAssertEqual(next.label, "Not Now")
        next.tap()
        next.tap()
        for (field, value) in [("Current weight (lb)", "185"), ("Goal weight (lb)", "170")] {
            let f = app.textFields[field]
            XCTAssertTrue(f.waitForExistence(timeout: 5))
            f.tap(); f.typeText(value)
        }
        app.toolbars.buttons["Done"].firstMatch.tap()
        next.tap()
        XCTAssertEqual(next.label, "Start Tracking")
        next.tap()
        let labs = app.buttons["finish.labs"]
        XCTAssertTrue(labs.waitForExistence(timeout: 10))
        labs.tap()
        XCTAssertTrue(app.navigationBars["Training & Health"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(labs.waitForNonExistence(timeout: 5), "a row you've looked at should go")
        app.buttons["finish.close"].tap()
        XCTAssertTrue(app.buttons["finish.targets"].waitForNonExistence(timeout: 5))
    }
}
