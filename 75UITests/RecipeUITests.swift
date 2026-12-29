import XCTest

extension XCUIApplication {
    /// What a person does: a short swipe down on the page above the keys.
    func swipeKeyboardAway(file: StaticString = #filePath, line: UInt = #line) {
        let keys = keyboards.firstMatch
        XCTAssertTrue(keys.waitForExistence(timeout: 3), file: file, line: line)
        XCTAssertFalse(toolbars.buttons["Done"].exists, "nothing sits over the page", file: file, line: line)
        let from = windows.firstMatch.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 200, dy: keys.frame.minY - 140))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: 0, dy: 90)), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(keys.waitForNonExistence(timeout: 3), "a swipe down closes the keyboard", file: file, line: line)
    }
}

/// Writing, importing and reviewing recipes, with AI off so nothing here
/// needs a network or spends a request.
final class RecipeUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws { continueAfterFailure = false }

    private func openLibrary(_ extra: String...) {
        app.launchArguments = ["-resetStore", "-seedDemo", "-ai.enabled", "<false/>"] + extra
        app.launch()
        XCTAssertTrue(app.buttons["quick.food"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Day Plan"].tap()
        let menu = app.buttons["dayplan.food"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        app.buttons["Saved meals & recipes"].tap()
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 5))
    }

    private func add(_ kind: String) {
        app.buttons["library.add"].tap()
        XCTAssertTrue(app.buttons[kind].waitForExistence(timeout: 3))
        app.buttons[kind].tap()
    }

    private func field(_ id: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: id).firstMatch }

    /// Name it, add a food from the rebranded food search, change how much,
    /// save, and find it in the library with nothing logged.
    func testCreateByHand() {
        openLibrary()
        add("Create by hand")
        let name = app.textFields["recipe.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Test Bowl")
        app.swipeKeyboardAway()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))

        app.buttons["recipe.addFood"].tap()
        XCTAssertTrue(app.navigationBars["Food search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Recipe from a Link"].exists)
        shot("food search")
        let bowl = app.buttons["Add Chicken bowl"].firstMatch
        XCTAssertTrue(bowl.waitForExistence(timeout: 5))
        bowl.tap()
        app.buttons["food.search.done"].tap()

        let amount = app.textFields["recipe.amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["650 cal"].exists)
        amount.tap()
        amount.press(forDuration: 1)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        else { amount.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5)) }
        amount.typeText("210")
        app.swipeKeyboardAway()
        XCTAssertTrue(app.staticTexts["325 cal"].waitForExistence(timeout: 3), "half the food is half the calories")
        shot("editor")
        app.buttons["recipe.save"].tap()
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Test Bowl"].waitForExistence(timeout: 5))
        shot("library")

        // Edit it, and save with the number pad still up.
        app.staticTexts["Test Bowl"].tap()
        app.buttons["recipe.edit"].tap()
        let again = app.textFields["recipe.amount"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        again.tap()
        again.typeText("0")
        app.buttons["recipe.save"].tap()
        XCTAssertTrue(app.staticTexts["3250"].waitForExistence(timeout: 5), "the amount being typed counts")
    }

    /// The suggested book, a new one, the shelf, search, and Delete on the
    /// edit screen.
    func testBooksAndDeleting() {
        openLibrary()
        add("Create by hand")
        let name = app.textFields["recipe.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Test Pie")
        app.swipeKeyboardAway()
        app.buttons["recipe.typeIngredient"].tap()
        app.typeText("Apples")
        app.swipeKeyboardAway()
        app.swipeDown()
        let books = app.buttons["recipe.books"]
        XCTAssertTrue(books.waitForExistence(timeout: 5))
        XCTAssertTrue(books.label.contains("Homemade"), books.label)
        books.tap()
        let new = app.textFields["book.new"]
        XCTAssertTrue(new.waitForExistence(timeout: 5))
        new.tap()
        new.typeText("Desserts")
        app.buttons["book.add"].tap()
        XCTAssertTrue(app.buttons["book.Desserts"].isSelected)
        shot("checklist")
        app.navigationBars["Books"].buttons.firstMatch.tap()
        app.buttons["recipe.save"].tap()

        let shelf = app.buttons["shelf.Desserts"]
        XCTAssertTrue(shelf.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["shelf.Homemade"].exists)
        shot("shelf")
        shelf.tap()
        XCTAssertTrue(app.navigationBars["Desserts"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Test Pie"].waitForExistence(timeout: 5))
        shot("book")
        app.buttons["book.addRecipes"].tap()
        XCTAssertTrue(app.buttons["book.fill.done"].waitForExistence(timeout: 5))
        shot("fill")
        app.buttons["book.fill.done"].tap()
        app.navigationBars["Desserts"].buttons.firstMatch.tap()

        app.swipeDown()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("dessert")
        XCTAssertTrue(app.staticTexts["Test Pie"].waitForExistence(timeout: 5), "found by its book")
        XCTAssertTrue(shelf.exists)
        shot("search")
        app.staticTexts["Test Pie"].firstMatch.tap()
        app.buttons["recipe.edit"].tap()
        let delete = app.buttons["recipe.delete"]
        for _ in 0..<8 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        shot("delete")
        let sure = app.sheets.buttons["Delete recipe"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 3))
        sure.tap()
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Test Pie"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    func testCancelAsksOnlyWhenThereIsWork() {
        openLibrary()
        add("Create by hand")
        XCTAssertTrue(app.textFields["recipe.name"].waitForExistence(timeout: 5))
        app.buttons["recipe.cancel"].tap()
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 5))
        add("Create by hand")
        app.textFields["recipe.name"].tap()
        app.textFields["recipe.name"].typeText("Oops")
        app.buttons["recipe.cancel"].tap()
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 3))
        app.buttons["Discard"].tap()
        XCTAssertTrue(app.navigationBars["Saved meals & recipes"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Oops"].exists)
    }

    /// The reported bug: a long caption pushed everything off the screen and
    /// the keyboard wouldn't go.
    func testLongCaptionStaysPutAndImportsWithoutAI() {
        openLibrary()
        add("Import recipe")
        let box = field("recipe.input")
        XCTAssertTrue(box.waitForExistence(timeout: 5))
        let height = box.frame.height
        box.tap()
        box.typeText("Long Chili\nServes 4\nIngredients:\n" + (1...14).map { "\($0) cans beans\n" }.joined() + "Method:\nStir it all together.\nSimmer.\n")
        XCTAssertEqual(box.frame.height, height, accuracy: 1, "the box scrolls inside and never grows")
        XCTAssertTrue(app.buttons["recipe.read"].isHittable)
        shot("long caption")
        app.buttons["recipe.read"].tap()
        XCTAssertTrue(app.textFields["recipe.name"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        XCTAssertEqual(app.textFields["recipe.name"].value as? String, "Long Chili")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'AI is off'")).firstMatch.exists)
        shot("review")
    }

    func testSharedRecipeWaitsForReview() {
        openLibrary("-seedShared")
        let row = app.staticTexts["Lemon Orzo"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        shot("to review")
        row.tap()
        XCTAssertTrue(app.textFields["recipe.name"].waitForExistence(timeout: 10))
        app.buttons["recipe.save"].tap()
        XCTAssertTrue(app.staticTexts["Lemon Orzo"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["To review"].exists)
    }

    func testPlanningKeyboardGoesAway() {
        openLibrary()
        app.navigationBars.buttons["Done"].tap()
        app.buttons["dayplan.food"].tap()
        app.buttons["Plan meals"].tap()
        XCTAssertTrue(app.staticTexts["Which days"].waitForExistence(timeout: 5))
        // The form loads its rows as they come into view.
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'In the mood'")).firstMatch
        for _ in 0..<5 where !note.exists || !note.isHittable { app.swipeUp() }
        note.tap()
        note.typeText("spicy")
        app.swipeKeyboardAway()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 3))
    }
}
