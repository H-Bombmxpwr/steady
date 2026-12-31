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

    private func launch(_ args: String...) { launch(args) }
    private func launch(_ args: [String]) {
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

    private func openFriends(_ page: String? = nil, _ extra: String...) {
        launch(["-seedDemo", "-seedFriends"] + extra)
        let card = app.buttons["friends.card"]
        for _ in 0..<5 where !(card.exists && card.frame.maxY < app.frame.height * 0.85) { app.swipeUp(velocity: .slow) }
        // On the faces: they used to sit in a scroll view that ate the tap.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["face.Riley"].waitForExistence(timeout: 5), "Friends didn't open")
        if let page { app.otherElements["friends.page"].buttons[page].tap() }
    }

    private func reveal(_ e: XCUIElement) {
        for _ in 0..<8 where !(e.exists && e.isHittable) { app.swipeUp(velocity: .slow) }
    }

    func testFriendsDetail() {
        openFriends("Compete")
        let jo = app.staticTexts["Jo"].firstMatch
        reveal(jo)
        jo.tap()
        XCTAssertTrue(app.navigationBars["Jo"].waitForExistence(timeout: 5))
    }

    func testWhoReactedToAPost() {
        openFriends()
        let count = app.buttons.matching(NSPredicate(format: "identifier == 'feed.reactions' AND label CONTAINS 'Riley 🔥'")).firstMatch
        reveal(count)
        count.tap()
        XCTAssertTrue(app.navigationBars["Reactions"].waitForExistence(timeout: 5), "tapping the reactions didn't list them")
        XCTAssertTrue(app.descendants(matching: .any)["reaction.Riley"].firstMatch.exists)
        keepScreenshot("friends-reactions")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Friends"].waitForExistence(timeout: 5))
    }

    func testFriendsFeed() {
        openFriends()
        keepScreenshot("friends-feed")
        // My own first, so there's something of mine to find.
        reveal(app.buttons["feed.post"])
        app.buttons["feed.post"].tap()
        let text = app.textViews["post.text"].exists ? app.textViews["post.text"] : app.textFields["post.text"]
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        text.typeText("Rest day, finally")
        app.buttons["post.send"].tap()
        let mine = app.staticTexts["Rest day, finally"]
        XCTAssertTrue(mine.waitForExistence(timeout: 5), "the post isn't in the feed")

        let jos = app.staticTexts["First 5K without stopping. Knees held up!"]
        reveal(jos)
        XCTAssertTrue(jos.exists)
        let comment = app.buttons["feed.comment"].firstMatch
        reveal(comment)
        comment.tap()
        let field = app.textViews["feed.comment.text"].exists ? app.textViews["feed.comment.text"] : app.textFields["feed.comment.text"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Well done")
        app.buttons["feed.comment.send"].tap()
        XCTAssertTrue(app.staticTexts["Well done"].waitForExistence(timeout: 5))
        keepScreenshot("friends-comments")
    }

    func testMessagesAndReactions() {
        openFriends()
        let button = app.buttons["friends.messages"]
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        XCTAssertTrue(button.label.contains("2 new"), button.label)
        button.tap()
        XCTAssertTrue(app.navigationBars["Messages"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["messages.Casey"].exists, "nobody new to start a conversation with")
        keepScreenshot("friends-messages")
        app.buttons["messages.Riley"].tap()

        let theirs = app.descendants(matching: .any)["bubble.c1"].firstMatch
        XCTAssertTrue(theirs.waitForExistence(timeout: 5))
        let mine = app.descendants(matching: .any)["bubble.s1"].firstMatch
        XCTAssertTrue(mine.label.contains("Riley reacted 🔥"), mine.label)
        let privacy = app.descendants(matching: .any)["conversation.privacy"].firstMatch
        XCTAssertTrue(privacy.label.hasPrefix("Encrypted"), privacy.label)

        func react(_ emoji: String) {
            theirs.press(forDuration: 1)
            let choice = app.buttons["react.\(emoji)"]
            XCTAssertTrue(choice.waitForExistence(timeout: 5), "no reactions on a long press")
            keepScreenshot("friends-react")
            choice.tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
        }
        react("💪")
        XCTAssertTrue(theirs.label.contains("you reacted 💪"), theirs.label)
        react("👏")
        XCTAssertTrue(theirs.label.contains("you reacted 👏"), "a second one replaces the first: \(theirs.label)")
        keepScreenshot("friends-conversation")
        react("👏")
        XCTAssertFalse(theirs.label.contains("you reacted"), "tapping it again takes it off")

        // Jo's version can't: no reactions, and the conversation says so.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["messages.Jo"].tap()
        let jos = app.descendants(matching: .any)["bubble.c2"].firstMatch
        XCTAssertTrue(jos.waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["conversation.privacy"].firstMatch.label.hasPrefix("Not encrypted"))
        jos.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["react.💪"].exists)
    }

    /// A long conversation opens on its newest message, every time, and stays
    /// there while the keyboard comes up and a message goes.
    func testALongConversationOpensAtTheEnd() {
        openFriends(nil, "-seedLongChat")
        app.buttons["friends.messages"].tap()
        let row = app.buttons["messages.Casey"]
        let newest = app.descendants(matching: .any)["bubble.long150"].firstMatch
        let field = app.descendants(matching: .any)["conversation.text"].firstMatch
        func atTheEnd(_ when: String, _ bubble: XCUIElement) {
            XCTAssertTrue(bubble.waitForExistence(timeout: 5), "the newest message isn't there \(when)")
            Thread.sleep(forTimeInterval: 1)
            let gap = field.frame.minY - bubble.frame.maxY
            XCTAssertTrue((0...60).contains(gap), "\(when), the newest message is \(gap) above the text box")
        }
        for time in 1...3 {
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            atTheEnd("on opening it, time \(time)", newest)
            if time == 1 { keepScreenshot("friends-long-conversation") }
            if time < 3 { app.navigationBars.buttons.element(boundBy: 0).tap() }
        }
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        atTheEnd("with the keyboard up", newest)

        // Reading back isn't interrupted, and sending comes back to the end.
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 6)
        XCTAssertFalse(newest.exists && newest.isHittable, "it jumped back while reading older messages")
        field.tap()
        field.typeText("On my way")
        app.buttons["conversation.send"].tap()
        atTheEnd("after sending", app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'bubble.' AND label CONTAINS 'On my way'")).firstMatch)
    }

    func testMyProfileAsFriendsSeeIt() {
        openFriends()
        app.buttons["Friends settings"].tap()
        let preview = app.buttons["friends.preview"]
        reveal(preview)
        preview.tap()
        XCTAssertTrue(app.navigationBars["As Friends See You"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sam"].waitForExistence(timeout: 5))
        keepScreenshot("friends-preview")
        XCTAssertFalse(app.buttons["friend.message"].exists, "that's for messaging someone else")
        reveal(app.staticTexts["preview.note"])
        XCTAssertTrue(app.staticTexts["preview.note"].exists)
        XCTAssertFalse(app.buttons["Remove friend"].exists)
    }

    /// The sheet used to close as soon as it opened.
    func testMakingAFriendMyCoach() {
        openFriends("Train")
        let start = app.buttons["coach.start"]
        reveal(start)
        start.tap()
        let make = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Make '")).firstMatch
        XCTAssertTrue(make.waitForExistence(timeout: 5))
        make.tap()
        XCTAssertTrue(app.buttons["coach.agree"].waitForExistence(timeout: 5))
        sleep(3)
        XCTAssertTrue(app.buttons["coach.agree"].exists, "it closed by itself")
    }

    func testCoaching() {
        openFriends()
        reveal(app.buttons["coach.review"])
        app.buttons["coach.review"].tap()
        XCTAssertTrue(app.buttons["coach.agree"].waitForExistence(timeout: 5))
        keepScreenshot("coach-approve")
        app.buttons["coach.agree"].tap()
        XCTAssertTrue(app.buttons["coach.review"].waitForNonExistence(timeout: 5), "it asks again")

        for _ in 0..<4 where !app.otherElements["friends.page"].isHittable { app.swipeDown() }
        app.otherElements["friends.page"].buttons["Train"].tap()
        XCTAssertTrue(app.staticTexts["Riley is your coach"].waitForExistence(timeout: 5))
        keepScreenshot("coach-train")
        reveal(app.buttons["coach.Jo"])
        app.buttons["coach.Jo"].tap()
        XCTAssertTrue(app.navigationBars["Jo"].waitForExistence(timeout: 5))
        let today = app.descendants(matching: .any)["day.add.\(key(0))"]
        reveal(today)
        today.tap()
        app.buttons["Plan a workout"].tap()
        let name = app.textFields["coach.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Hill Sprints\n")
        app.buttons["coach.save"].tap()
        let added = app.buttons["session.Hill Sprints"]
        reveal(added)
        XCTAssertTrue(added.exists)
        keepScreenshot("coach-week")
    }

    private func key(_ days: Int) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Calendar.current.date(byAdding: .day, value: days, to: Date())!)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Add a workout from the calendar, drag it to another day, and take that back.
    func testCalendarPlansAndMoves() {
        launch("-seedDemo")
        app.tabBars.buttons["Calendar"].tap()
        let mode = app.otherElements["calendar.mode"]
        XCTAssertTrue(mode.waitForExistence(timeout: 5))
        mode.buttons["Week"].tap()
        // On a Saturday today is the week's last day, so work in the next one.
        app.buttons["Next"].firstMatch.tap()
        let days = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'day.add.'"))
        XCTAssertTrue(days.firstMatch.waitForExistence(timeout: 5))
        let first = String(days.element(boundBy: 0).identifier.dropFirst(8)), second = String(days.element(boundBy: 1).identifier.dropFirst(8))
        app.descendants(matching: .any)["day.add.\(first)"].tap()
        app.buttons["Workout on this day"].tap()
        let name = app.textFields["add.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Beach Run\n")
        app.buttons["add.save"].tap()

        let row = app.buttons["session.Beach Run"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        func inDay(_ key: String) -> Bool { app.descendants(matching: .any)["day.\(key)"].buttons["session.Beach Run"].exists }
        XCTAssertTrue(inDay(first))
        let target = app.descendants(matching: .any)["day.\(second)"].firstMatch
        row.press(forDuration: 0.8, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.staticTexts["Beach Run"].waitForExistence(timeout: 3))
        XCTAssertTrue(inDay(second), "dragging didn't move it")
        keepScreenshot("calendar-dragged")
        app.buttons["undo"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["day.\(first)"].buttons["session.Beach Run"].waitForExistence(timeout: 4), "undo didn't put it back")
    }

    func testFriendsSendWorkoutsAndTrainTogether() {
        openFriends()
        let workout = app.buttons["offer.workout"]
        reveal(workout)
        workout.tap()
        XCTAssertTrue(app.buttons["offer.add"].waitForExistence(timeout: 5))
        app.buttons["offer.add"].tap()
        XCTAssertTrue(workout.waitForNonExistence(timeout: 5), "an added workout still asks")

        app.otherElements["friends.page"].buttons["Train"].tap()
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
        let jo = app.buttons["pick.Jo"]
        reveal(jo)
        jo.tap()
        app.buttons["Invite"].tap()
        XCTAssertTrue(app.staticTexts["Hill Repeats"].waitForExistence(timeout: 5), "the invite isn't listed")

        for _ in 0..<5 where !app.otherElements["friends.page"].isHittable { app.swipeDown() }
        app.otherElements["friends.page"].buttons["Compete"].tap()
        reveal(app.buttons["challenge.join"])
        XCTAssertTrue(app.buttons["challenge.join"].exists, "a steps challenge shares without asking")
    }

    /// Make a file here; that restoring it works is covered by unit tests.
    func testBackupMetricAndAIPages() {
        launch("-seedDemo")
        app.buttons["Settings"].firstMatch.tap()
        func page(_ name: String) {
            let row = app.buttons["settings.\(name)"]
            reveal(row)
            row.tap()
        }
        func back() { app.navigationBars.buttons.firstMatch.tap() }
        page("data")
        reveal(app.buttons["settings.backup"])
        app.buttons["settings.backup"].tap()
        let password = app.secureTextFields["backup.password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        keepScreenshot("backup")
        password.tap()
        password.typeText("steady-test-1")
        reveal(app.buttons["backup.make"])
        app.buttons["backup.make"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20) || app.sheets.firstMatch.exists || app.navigationBars["UIActivityContentView"].exists, "no share sheet")
        keepScreenshot("backup-share")
        app.terminate()

        app.launchArguments = ["-seedDemo", "-units.weight", "kg"]
        app.launch()
        app.buttons["Settings"].firstMatch.tap()
        page("goals")
        reveal(app.descendants(matching: .any)["units.weight"].firstMatch)
        keepScreenshot("units")
        back()
        page("food")
        let ai = app.buttons.matching(NSPredicate(format: "label CONTAINS 'AI & Estimates'")).firstMatch
        reveal(ai)
        ai.tap()
        XCTAssertTrue(app.switches["ai.enabled"].waitForExistence(timeout: 5))
        keepScreenshot("ai")
    }

    /// Every screen that shows amounts, in metric.
    func testMetricScreens() {
        launch("-seedDemo", "-units.weight", "kg", "-units.length", "cm", "-units.distance", "km", "-units.volume", "ml", "-units.temperature", "c")
        for tab in ["Dashboard", "Day Plan", "Stats", "Calendar", "Workouts"] {
            app.tabBars.buttons[tab].tap()
            sleep(1)
            keepScreenshot("metric-\(tab)")
            let pounds = app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", ".*[0-9] ?(lb|lbs|oz|mi)( .*|$)"))
            for i in 0..<pounds.count { XCTFail("\(tab) still says: \(pounds.element(boundBy: i).label)") }
        }
    }

    /// iOS 27 rebuilds a sheet opened from inside a scroll view when you leave
    /// the app and come back, emptying whatever was being typed.
    func testLeavingTheAppKeepsWhatYouTyped() {
        launch("-seedDemo")
        app.buttons["quick.food"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("half typed")
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.activate()
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        XCTAssertEqual(search.value as? String, "half typed")
    }

    /// The bar floats over the dashboard's cards. A tap that just missed
    /// Undo used to open the one behind it.
    func testMissingUndoOpensNothing() {
        launch("-seedDemo")
        app.buttons["quick.food"].tap()
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Log ' AND label ENDSWITH ' again'")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        again.tap()
        app.buttons["Done (1)"].tap()
        let undo = app.buttons["undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(undo.frame.height, 43)
        undo.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.1)).withOffset(CGVector(dx: -20, dy: 0)).tap()
        XCTAssertFalse(app.navigationBars["Weight History"].waitForExistence(timeout: 2), "the tap went through to the card")
        undo.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.15)).tap()
        XCTAssertTrue(undo.waitForNonExistence(timeout: 2), "the edge of Undo doesn't undo")
    }

    func testImportFromAnotherApp() {
        launch("-seedDemo", "-sampleImport")
        app.buttons["Settings"].firstMatch.tap()
        let data = app.buttons["settings.data"]
        reveal(data)
        data.tap()
        app.buttons["settings.import"].tap()
        app.buttons["import.choose"].tap()
        XCTAssertTrue(app.buttons["Kilograms"].waitForExistence(timeout: 5), "Strong's file doesn't say its unit")
        app.buttons["Kilograms"].tap()
        keepScreenshot("import-preview")
        reveal(app.buttons["import.add"])
        app.buttons["import.add"].tap()
        XCTAssertTrue(app.buttons["Undo This Import"].waitForExistence(timeout: 5))
        keepScreenshot("import-done")
        app.buttons["Import Something Else"].tap()
        app.buttons["import.choose"].tap()
        reveal(app.buttons["import.add"])
        app.buttons["import.add"].tap()
        XCTAssertTrue(app.staticTexts["Nothing new to add."].waitForExistence(timeout: 5))
    }

    /// Ticking sets rests, a superset doesn't, leaving loses nothing, and
    /// logging asks about the sets that weren't done.
    func testLoggingSetBySet() {
        launch("-seedDemo")
        func addExercise(_ name: String) {
            let add = app.buttons["Add Exercise"]
            reveal(add)
            add.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText(name)
            let hit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            XCTAssertTrue(hit.waitForExistence(timeout: 5), name)
            hit.tap()
        }
        app.buttons["quick.workout"].tap()
        let title = app.textFields["Name (e.g., Upper body, Run)"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText("Arms\n")
        addExercise("Dips - Triceps Version")
        addExercise("Hammer Curls")

        let ticks = app.buttons.matching(identifier: "set.done")
        reveal(ticks.firstMatch)
        ticks.firstMatch.tap()
        XCTAssertTrue(app.buttons["rest.skip"].waitForExistence(timeout: 3), "ticking a set starts the rest")
        keepScreenshot("lift-rest")
        app.buttons["rest.skip"].tap()
        XCTAssertTrue(app.buttons["rest.skip"].waitForNonExistence(timeout: 3))

        let options = app.buttons["Options for Dips - Triceps Version"]
        reveal(options)
        options.tap()
        app.buttons["Superset with Hammer Curls"].tap()
        XCTAssertTrue(app.staticTexts["Superset A1"].waitForExistence(timeout: 3))
        ticks.element(boundBy: 1).tap()
        XCTAssertFalse(app.buttons["rest.skip"].waitForExistence(timeout: 1), "the other half of the superset is next")
        keepScreenshot("lift-superset")

        app.buttons["Close"].tap()
        app.buttons["quick.workout"].tap()
        XCTAssertTrue(app.buttons["workout.startOver"].waitForExistence(timeout: 5), "leaving lost the workout")
        let finish = app.buttons["workout.finish"]
        for _ in 0..<8 where !finish.isHittable { app.swipeUp() }
        finish.tap()
        let ticked = app.buttons["Log Only the Ticked Ones"]
        XCTAssertTrue(ticked.waitForExistence(timeout: 3))
        ticked.tap()
        XCTAssertTrue(app.buttons["undo"].waitForExistence(timeout: 5))

        app.tabBars.buttons["Workouts"].tap()
        app.buttons["workouts.lifts"].tap()
        XCTAssertTrue(app.staticTexts["Dips - Triceps Version"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Hammer Curls"].exists, "nothing ticked there")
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

    /// The way a thumb does it: on a slant, from the edge, short and quick.
    /// From a tab in the middle, where a swipe once always led to the second.
    func testSwipesDontHaveToBeNeat() {
        launch("-seedDemo")
        let tabs = app.tabBars.buttons
        func swipe(_ from: CGVector, _ to: CGVector, _ speed: XCUIGestureVelocity = .default) {
            app.coordinate(withNormalizedOffset: from).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: to),
                                                             withVelocity: speed, thenHoldForDuration: 0)
        }
        for (from, to, speed) in [(CGVector(dx: 0.85, dy: 0.5), CGVector(dx: 0.35, dy: 0.64), XCUIGestureVelocity.default),
                                  (CGVector(dx: 0.98, dy: 0.5), CGVector(dx: 0.4, dy: 0.5), .default),
                                  (CGVector(dx: 0.7, dy: 0.5), CGVector(dx: 0.45, dy: 0.5), .fast)] {
            tabs["Stats"].tap()
            sleep(1)
            swipe(from, to, speed)
            XCTAssertTrue(tabs["Calendar"].wait(for: \.isSelected, toEqual: true, timeout: 3), "\(from) to \(to)")
        }
        // Scrolling, even carelessly, isn't a swipe.
        tabs["Stats"].tap()
        sleep(1)
        swipe(CGVector(dx: 0.5, dy: 0.7), CGVector(dx: 0.38, dy: 0.45))
        sleep(1)
        XCTAssertTrue(tabs["Stats"].isSelected)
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
        // The number pad has no return key: swipe down above it.
        let pad = app.keyboards.firstMatch
        if pad.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
            XCTAssertTrue(pad.waitForNonExistence(timeout: 3), "swiping down left the keyboard up")
        }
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
