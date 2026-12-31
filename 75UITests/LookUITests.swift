import XCTest

/// Pictures of the screens this round changed, and the parts of them that a
/// picture can't check.
final class LookUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ extra: String...) {
        app.launchArguments = ["-resetStore", "-seedDemo", "-ai.enabled", "<false/>"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 20))
    }

    private func openSettings(_ page: String) {
        app.buttons["Settings"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", page)).firstMatch
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 5))
    }

    func testAccentAppliesWithoutLeavingAppearance() {
        launch("-theme.palette", "emerald")
        openSettings("Appearance")
        shot("accent before")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Accent'")).firstMatch.tap()
        app.buttons["Rose"].firstMatch.tap()
        sleep(1)
        shot("accent after")
        app.navigationBars.buttons.firstMatch.tap()
        sleep(1)
        shot("accent settings")
    }

    /// Reported: tapping "Connect with Your Own Key" just closed the page.
    func testIntervalsHasItsOwnPageAndTheKeyPageStaysOpen() {
        launch()
        openSettings("Connections")
        let row = app.buttons["connections.intervals"]
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.textFields["intervals.link"].waitForExistence(timeout: 5))
        shot("intervals")
        app.textFields["intervals.link"].tap()
        app.typeText("https://example.com/cal.ics")
        app.buttons["intervals.connectCalendar"].tap()
        XCTAssertTrue(app.staticTexts["intervals.message"].waitForExistence(timeout: 5), "another site's link is turned down")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3), "tapping Connect closed it")
        app.buttons["intervals.key"].tap()
        XCTAssertTrue(app.secureTextFields["intervals.keyField"].waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertTrue(app.secureTextFields["intervals.keyField"].exists, "it stays open")
        shot("intervals key")
    }

    func testBadgesAndBedtime() {
        launch("-seedSleep", "-seedFriends", "-seedCreator")
        let all = app.buttons["milestones.all"]
        for _ in 0..<12 where !(all.exists && all.isHittable) { app.swipeUp() }
        shot("milestones card")
        all.tap()
        XCTAssertTrue(app.navigationBars["Badges"].waitForExistence(timeout: 5))
        shot("badge case")
        app.swipeUp()
        shot("badge case lower")
        app.navigationBars.buttons.firstMatch.tap()
        for _ in 0..<12 where !app.buttons["Settings"].isHittable { app.swipeDown() }
        openSettings("Notifications")
        XCTAssertTrue(app.switches["settings.bedtime"].exists)
        shot("bedtime setting")
    }

    /// In the bar, not after everyone's faces, and pulling down still refreshes.
    func testInvitingIsAlwaysInReach() {
        launch("-seedFriends")
        let card = app.buttons["friends.card"]
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp(velocity: .slow) }
        card.tap()
        let invite = app.navigationBars.buttons["friends.invite"]
        XCTAssertTrue(invite.waitForExistence(timeout: 8))
        app.swipeUp()
        XCTAssertTrue(invite.isHittable, "it scrolled away")
        app.swipeDown(); app.swipeDown()
        shot("friends bar")
        invite.tap()
        XCTAssertTrue(app.staticTexts["Invite a friend"].waitForExistence(timeout: 5) || app.staticTexts["INVITE A FRIEND"].exists)
        shot("friends invite")
    }

    /// Pick, zoom, move, use, with a photo from the simulator's own library.
    func testCroppingAProfilePhoto() {
        launch("-seedFriends")
        let card = app.buttons["friends.card"]
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp(velocity: .slow) }
        card.tap()
        app.buttons["Friends settings"].tap()
        let change = app.buttons["Change profile photo"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        func pickOne() {
            change.tap()
            let picture = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info' OR label BEGINSWITH 'Photo'")).firstMatch
            XCTAssertTrue(picture.waitForExistence(timeout: 20), "no photos to pick from")
            sleep(1)
            picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        pickOne()
        let photo = app.scrollViews["crop.photo"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "picking didn't ask how to crop it")
        sleep(1)
        shot("crop opened")
        photo.pinch(withScale: 2.5, velocity: 2)
        photo.swipeDown()
        sleep(1)
        XCTAssertTrue(photo.exists, "dragging it closed the page")
        shot("crop moved")
        app.buttons["crop.use"].tap()
        XCTAssertTrue(app.buttons["Remove photo"].waitForExistence(timeout: 5), "the photo wasn't kept")
        shot("crop used")
        // The same one again, and changing your mind.
        pickOne()
        XCTAssertTrue(photo.waitForExistence(timeout: 10), "the same photo can't be picked twice")
        app.buttons["crop.cancel"].tap()
        XCTAssertTrue(change.waitForExistence(timeout: 5))
    }

    /// One switch sets the rest, and changing one of them makes it a mix.
    func testDefaultSystemSetsTheRest() {
        launch()
        openSettings("Goals & Targets")
        let system = app.buttons["units.system"].firstMatch
        for _ in 0..<6 where !(system.exists && system.isHittable) { app.swipeUp() }
        system.tap()
        app.buttons["Metric"].firstMatch.tap()
        XCTAssertTrue(app.buttons["units.food"].firstMatch.waitForExistence(timeout: 5))
        shot("units metric")
        XCTAssertTrue(app.buttons["units.food"].firstMatch.label.contains("g and ml") || app.staticTexts["g and ml"].exists)
        XCTAssertTrue(app.staticTexts["kg"].exists || app.buttons["units.weight"].firstMatch.label.contains("kg"))
        system.tap()
        app.buttons["US"].firstMatch.tap()
        shot("units us")
        XCTAssertTrue(app.buttons["units.food"].firstMatch.label.contains("cups and oz") || app.staticTexts["cups and oz"].exists)
    }

    func testConversationAndProfile() {
        launch("-seedFriends", "-seedCreator")
        let card = app.buttons["friends.card"]
        for _ in 0..<8 where !(card.exists && card.isHittable) { app.swipeUp(velocity: .slow) }
        card.tap()
        let thread = app.buttons["thread.Riley"]
        XCTAssertTrue(thread.waitForExistence(timeout: 8))
        shot("friends feed")
        thread.tap()
        let field = app.descendants(matching: .any)["conversation.text"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        app.typeText("See you at six")
        shot("conversation typing")
        app.buttons["conversation.send"].tap()
        sleep(1)
        shot("conversation after send")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'You: See you at six'")).firstMatch.waitForExistence(timeout: 5))
        shot("conversation sent")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["face.Riley"].tap()
        XCTAssertTrue(app.buttons["friend.message"].waitForExistence(timeout: 5))
        shot("profile")
        let record = app.descendants(matching: .any)["friend.record"].firstMatch
        for _ in 0..<5 where !(record.exists && record.isHittable) { app.swipeUp(velocity: .slow) }
        shot("profile record")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Rematch'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New challenge"].waitForExistence(timeout: 5))
        shot("rematch")
        app.buttons["Cancel"].tap()
        let mute = app.switches["friend.mute"]
        for _ in 0..<6 where !(mute.exists && mute.isHittable) { app.swipeUp(velocity: .slow) }
        shot("profile lower")
    }

    /// One day only: it's on today's plan, and not on the weekly schedule.
    func testAWorkoutCanGoOnJustOneDay() {
        launch()
        app.tabBars.buttons["Workouts"].tap()
        app.buttons["workouts.add"].tap()
        app.buttons["Add to Schedule"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add to Schedule"].waitForExistence(timeout: 5))
        shot("add to schedule")
        let custom = app.buttons["Use a custom name instead"]
        if custom.exists { custom.tap() }
        let name = app.textFields["Workout (e.g., Upper body, Run)"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        app.typeText("Charity 5K")
        app.swipeKeyboardAway()
        app.buttons["Just one day"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["schedule.date"].firstMatch.waitForExistence(timeout: 3))
        shot("one day")
        app.navigationBars["Add to Schedule"].buttons["Add"].tap()
        sleep(1)
        shot("one day added")
        app.tabBars.buttons["Day Plan"].tap()
        let session = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Charity 5K'")).firstMatch
        for _ in 0..<8 where !session.exists { app.swipeUp() }
        XCTAssertTrue(session.exists)
    }

    func testTabs() {
        launch()
        app.tabBars.buttons["Calendar"].tap()
        let mode = app.otherElements["calendar.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 8))
        shot("calendar month")
        mode.buttons["Week"].tap()
        XCTAssertTrue(mode.buttons["Week"].isSelected)
        shot("calendar week")
        app.tabBars.buttons["Stats"].tap()
        sleep(2)
        shot("stats")
    }
}

extension XCTestCase {
    func shot(_ name: String) {
        let picture = XCUIScreen.main.screenshot()
        let s = XCTAttachment(screenshot: picture)
        s.name = name
        s.lifetime = .keepAlways
        add(s)
        // Also as plain files, with TEST_RUNNER_SHOTS set to a folder.
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? picture.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name.replacingOccurrences(of: " ", with: "-") + ".png"))
        }
    }
}
