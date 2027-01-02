import SwiftData
import XCTest
@testable import _5

/// Importing, writing and editing recipes, and the limits on how long any of
/// it can take. No network: every reply is canned.
@MainActor
final class RecipeTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        let schema = PersistenceController.shared.container.schema
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
    }

    private let chili = #"{"isRecipe":true,"name":"Turkey Chili","servings":4,"ingredients":[{"name":"ground turkey","quantity":450,"unit":"g","category":"protein","original":"1 lb turkey","nutrition":{"calories":1200,"protein":120,"carbs":0,"fat":70,"fiber":0}},{"name":"black beans","quantity":800,"unit":"g","category":"canned","nutrition":{"calories":800,"protein":50,"carbs":140,"fat":4,"fiber":40}}],"steps":["Brown it.","Simmer."],"nutrition":{"calories":500,"protein":42,"carbs":35,"fat":18,"fiber":10}}"#

    private let caption = """
    High Protein Turkey Chili 🌶️ #mealprep
    Serves 4

    Ingredients:
    - 1 lb ground turkey
    - 2 (15 oz) cans black beans, drained
    - 1 1/2 cups chicken broth
    - salt to taste

    Instructions:
    1. Brown the turkey.
    2. Add everything else and simmer 30 minutes.

    Macros per serving: 480 calories | 45g protein | 38g carbs | 14g fat
    Follow for more!
    """

    private func importer(_ replies: [Canned.Reply], page: String? = nil, seconds: TimeInterval = 45,
                          restrictions: FoodRestrictions = .init(avoid: [], allergies: [], diets: [])) -> (RecipeImporter, Canned) {
        let ai = Canned(replies)
        var i = RecipeImporter(client: ai)
        i.fetch = { _ in
            guard let page else { throw URLError(.fileDoesNotExist) }
            return Data(page.utf8)
        }
        i.restrictions = restrictions
        i.seconds = seconds
        return (i, ai)
    }

    private func run(_ i: RecipeImporter, _ text: String, mode: RecipeImporter.Mode = .keep) async throws -> RecipeImporter.Result {
        try await i.draft(from: try await i.read(text), mode: mode)
    }

    // MARK: Cups or grams

    private let bread = #"{"isRecipe":true,"name":"Bread","servings":4,"ingredients":[{"name":"flour","quantity":1.5,"unit":"cup","original":"1 1/2 cups flour","nutrition":{"calories":680,"protein":20,"carbs":140,"fat":2,"fiber":5}},{"name":"oats","quantity":80,"unit":"g","original":"1 cup oats","nutrition":{"calories":300,"protein":10,"carbs":54,"fat":5,"fiber":8}},{"name":"turkey","quantity":1,"unit":"lb","original":"1 lb turkey","nutrition":{"calories":1200,"protein":120,"carbs":0,"fat":70,"fiber":0}}],"steps":["Bake."],"nutrition":{"calories":545,"protein":38,"carbs":49,"fat":19,"fiber":3}}"#

    private func amounts(_ d: RecipeDraft, _ system: FoodUnitSystem) -> [String] {
        d.ingredients.map { QuantityFormatter.string($0.quantity ?? 0, $0.unit, in: system) }
    }

    func testCupsStayCupsForSomeoneOnUSUnits() async throws {
        var (i, ai) = importer([.text(bread)])
        i.system = .us
        let r = try await run(i, caption)
        XCTAssertEqual(ai.calls, 1)
        // The oats came back weighed anyway, and go back to what was written.
        XCTAssertEqual(amounts(r.draft, .us), ["1½ cups", "1 cup", "1 lb"])
        XCTAssertEqual(r.draft.ingredientTotal.calories, 2180, accuracy: 0.5, "the same food either way")
        let source = RecipeImporter.Source(text: "x")
        let none = FoodRestrictions(avoid: [], allergies: [], diets: [])
        XCTAssertFalse(RecipeImporter.prompt(source, mode: .keep, restrictions: none, system: .us).contains("weigh solids in g"))
        XCTAssertTrue(RecipeImporter.prompt(source, mode: .keep, restrictions: none, system: .metric).contains("weigh solids in g"))
        XCTAssertTrue(String(decoding: RecipeImporter.schema(.us), as: UTF8.self).contains("tbsp"))
        XCTAssertFalse(String(decoding: RecipeImporter.schema(.metric), as: UTF8.self).contains("tbsp"))
    }

    func testAnOldImportGoesBackToCupsUnlessItWasChanged() {
        var old = RecipeIngredient(name: "flour", quantity: 120, unit: .grams, originalText: "1 cup flour, sifted",
                                   food: MeasuredNutrition(calories: 440, protein: 12, facts: NutritionFacts(), per: 120, source: "ai"))
        XCTAssertEqual(old.measured(in: .metric), old)
        let cups = old.measured(in: .us)
        XCTAssertEqual(QuantityFormatter.string(cups.quantity!, cups.unit, in: .us), "1 cup")
        XCTAssertEqual(cups.nutrition?.calories ?? 0, 440, accuracy: 0.01)
        old.quantity = 200
        XCTAssertEqual(old.measured(in: .us), old, "an amount someone changed is theirs")
        old.quantity = 120; old.originalText = "120 g flour"
        XCTAssertEqual(old.measured(in: .us), old)
    }

    /// Most old imports lost the line, but kept the text it came from.
    func testAnOldImportFindsItsLineInTheSourceText() {
        func ai(_ name: String, _ grams: Double) -> RecipeIngredient {
            RecipeIngredient(name: name, quantity: grams, unit: .grams,
                             food: MeasuredNutrition(calories: 100, protein: 1, facts: NutritionFacts(), per: grams, source: "ai"))
        }
        let text = "Pancakes\nIngredients:\n2 cups all-purpose flour\n1 tbsp butter\n1/2 cup peanut butter\n1 lb bacon\n1 cup dark chocolate\n1 cup milk chocolate\nInstructions:\nMix."
        let items = [ai("flour", 240), ai("butter", 14), ai("peanut butter", 128), ai("bacon", 454), ai("chocolate", 170)]
        let shown = items.measured(in: .us, from: text).map { QuantityFormatter.string($0.quantity!, $0.unit, in: .us) }
        XCTAssertEqual(shown, ["2 cups", "1 tbsp", "½ cup", "1 lb", "6 oz"], "two chocolates, so it's left as it was")
        XCTAssertEqual(items.measured(in: .metric, from: text), items)
    }

    /// Setup writes the units down, which mustn't cost a backup's allergies.
    func testABackupStillBringsItsAllergiesAfterSetup() throws {
        func plan() -> Plan { let p = Plan(startDate: Date(), startingWeight: 170, goalWeight: 160, paceLbsPerWeek: 1, proteinTargetGrams: 150); context.insert(p); return p }
        let old = plan(), new = plan(), mine = plan()
        old.updateFoodPlanning { $0.allergies = ["peanut"]; $0.unitSystem = .us }
        let backup = FoodBackup.export(plan: old, context: context)
        new.updateFoodPlanning { $0.unitSystem = .metric }
        _ = try backup.restore(into: new, context: context)
        XCTAssertEqual(new.foodPlanning.allergies, ["peanut"])
        XCTAssertEqual(new.foodPlanning.unitSystem, .metric, "the units just picked stay")
        mine.updateFoodPlanning { $0.allergies = ["shellfish"] }
        _ = try backup.restore(into: mine, context: context)
        XCTAssertEqual(mine.foodPlanning.allergies, ["shellfish"], "preferences already set are kept")
    }

    func testKitchenAmounts() {
        func us(_ ml: Double) -> String { QuantityFormatter.string(ml, .milliliters, in: .us) }
        XCTAssertEqual(us(4.92892), "1 tsp"); XCTAssertEqual(us(14.7868), "1 tbsp"); XCTAssertEqual(us(59.147), "¼ cup")
        XCTAssertEqual(us(236.588), "1 cup"); XCTAssertEqual(us(4 * 236.588), "4 cups")
        for m in KitchenMeasure.allCases {
            XCTAssertEqual(m.shown(3 * m.factor), 3)
            if m != .count { XCTAssertEqual(RecipeAmount.unit(m.rawValue)?.unit, m.base) }
        }
        XCTAssertEqual(KitchenMeasure.natural(236.588, .milliliters, in: .us), .cup)
        XCTAssertEqual(KitchenMeasure.natural(236.588, .milliliters, in: .metric), .ml)
    }

    // MARK: Replies, good and bad

    func testImportKeepsTheRecipesOwnNumbersAndWording() async throws {
        let (i, ai) = importer([.text(chili)])
        let r = try await run(i, caption)
        XCTAssertTrue(r.usedAI)
        XCTAssertEqual(ai.calls, 1)
        XCTAssertEqual(r.draft.servings, 4)
        XCTAssertEqual(r.draft.perServing.calories, 480, accuracy: 0.01, "the caption's figure, not the estimate")
        XCTAssertEqual(r.draft.perServing.protein, 45, accuracy: 0.01)
        XCTAssertEqual(r.draft.statedBy, .recipe)
        XCTAssertEqual(r.draft.sourceText, caption.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(r.draft.ingredients.first?.originalText, "1 lb turkey")
    }

    func testOddRepliesStillGiveARecipe() async throws {
        let odd = #"{"isRecipe":true,"name":"Soup","servings":"4 servings","ingredients":[{"name":"rice","quantity":"200g","unit":"g","nutrition":{"calories":"700 kcal","protein":"14g","carbs":150,"fat":1,"fiber":2}},{"name":"oil","quantity":-3,"unit":"tbsp","nutrition":{"calories":1e300,"protein":0,"carbs":0,"fat":0,"fiber":0}},42,{"quantity":5}],"steps":["Cook.",7],"activeMinutes":1e40,"nutrition":{"calories":200,"protein":5}}"#
        for wrapped in ["```json\n\(odd)\n```", "Sure! Here it is:\n\(odd)\nEnjoy."] {
            let (i, _) = importer([.text(wrapped), .text(wrapped)])
            let r = try await run(i, "rice soup with oil and rice, enough words here to be read as text")
            XCTAssertEqual(r.draft.servings, 4)
            XCTAssertEqual(r.draft.ingredients.map(\.name), ["rice", "oil"])
            XCTAssertEqual(r.draft.ingredients[0].quantity, 200)
            XCTAssertEqual(r.draft.ingredients[0].nutrition?.calories, 700)
            XCTAssertNil(r.draft.ingredients[1].quantity, "a negative amount is no amount")
            XCTAssertNil(r.draft.ingredients[1].food, "an absurd number is unknown, not zero")
            XCTAssertEqual(r.draft.steps.map(\.text), ["Cook."])
        }
    }

    func testOneRepairThenTheTextItself() async throws {
        let (i, ai) = importer([.text("I can't do that."), .text("{\"name\":"), .text(chili)])
        let r = try await run(i, caption)
        XCTAssertEqual(ai.calls, 2, "one repair, never more")
        XCTAssertFalse(r.usedAI)
        XCTAssertEqual(r.draft.name, "High Protein Turkey Chili")
        XCTAssertEqual(r.draft.ingredients.count, 4)
        XCTAssertEqual(r.draft.steps.count, 2)
        XCTAssertEqual(r.draft.perServing.calories, 480, accuracy: 0.01)
        XCTAssertTrue(r.notices.first?.contains("read straight from the text") == true)
    }

    func testEveryAIFailureFallsBackAndSaysWhich() async throws {
        let cases: [(Error, String)] = [(AIFoodEstimator.EstimatorError.turnedOff, "AI is off"), (AIFoodEstimator.EstimatorError.noKey, "shared Gemini key"),
                                        (AIFoodEstimator.EstimatorError.quotaExhausted(grounded: false), "used up"), (AIFoodEstimator.EstimatorError.offline, "no connection")]
        for (error, words) in cases {
            let (i, _) = importer([.fail(error)])
            let r = try await run(i, caption)
            XCTAssertFalse(r.usedAI)
            XCTAssertEqual(r.draft.ingredients.count, 4)
            XCTAssertTrue(r.notices.contains { $0.contains(words) }, "\(r.notices)")
        }
    }

    func testNotARecipeKeepsTheText() async throws {
        let (i, ai) = importer([.text(#"{"isRecipe":false}"#)])
        let r = try await run(i, "Sunset at the beach with friends last night, what a view. Can't wait to go back next summer!")
        XCTAssertEqual(ai.calls, 1, "no point asking twice")
        XCTAssertTrue(r.draft.ingredients.isEmpty)
        XCTAssertTrue(r.notices.first?.contains("doesn't look like a recipe") == true)
        XCTAssertTrue(r.draft.sourceText?.contains("Sunset") == true)
    }

    func testSlowAIIsCutOffAndCancelStopsIt() async throws {
        let (i, _) = importer([.wait(30)], seconds: 0.3)
        let start = Date()
        let r = try await run(i, caption)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertTrue(r.notices.contains { $0.contains("too long") })
        XCTAssertEqual(r.draft.ingredients.count, 4)

        let (slow, _) = importer([.wait(30)])
        let text = caption
        let task = Task { try await slow.draft(from: try await slow.read(text), mode: .keep) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do { _ = try await task.value; XCTFail("cancelled work must not return a draft") } catch is CancellationError {} catch { XCTFail("\(error)") }
    }

    func testCreateAvoidsRestrictionsAndImportOnlyWarns() async throws {
        let nuts = FoodRestrictions(avoid: [], allergies: ["Beans", "black bean"], diets: [])
        let (i, ai) = importer([.text(chili), .text(chili)], restrictions: nuts)
        let kept = try await run(i, caption)
        XCTAssertTrue(kept.notices.first?.contains("allergy") == true)
        XCTAssertFalse(kept.draft.ingredients.isEmpty, "someone else's recipe is still theirs to import")
        _ = try await run(i, "a bean chili", mode: .create)
        XCTAssertTrue(ai.prompts[1].contains("strictly avoided"))
        XCTAssertFalse(ai.prompts[0].contains("strictly avoided"))
    }

    // MARK: Reading links and text

    func testLongTextIsRefusedAndSaysSo() async {
        let (i, ai) = importer([])
        do { _ = try await i.read(String(repeating: "a", count: 20_001)); XCTFail() }
        catch { XCTAssertEqual(error as? RecipeImporter.Problem, .tooLong(20_001)) }
        XCTAssertEqual(ai.calls, 0)
    }

    func testUnreadableLinksSayWhichAndNeverReachTheAI() async {
        let link = "https://www.instagram.com/reel/abc123/?igsh=xyz"
        let pages: [(String?, RecipeImporter.Problem)] = [(nil, .linkUnreadable("Instagram")),
                                                          (#"<title>Instagram</title><meta property="og:title" content="Instagram">"#, .noCaption("Instagram")),
                                                          ("<html>Log in</html>", .noCaption("Instagram"))]
        for (page, expected) in pages {
            let (i, ai) = importer([.text(chili)], page: page)
            do { _ = try await run(i, link); XCTFail() } catch { XCTAssertEqual(error as? RecipeImporter.Problem, expected) }
            XCTAssertEqual(ai.calls, 0)
        }
    }

    func testReelLinkIsReadFromItsPreview() async throws {
        let escaped = caption.replacingOccurrences(of: "\n", with: "&#10;")
        let page = #"<meta property="og:title" content="Chef Sam on Instagram: &quot;High Protein…&quot;"/><meta property="og:description" content="1,204 likes, 33 comments - chefsam on June 1, 2026: &quot;\#(escaped)&quot;. "/>"#
        let (i, ai) = importer([.text(chili)], page: page)
        let source = try await i.read("Look at this https://www.instagram.com/reel/abc123/?igsh=xyz")
        XCTAssertEqual(source.text, caption)
        XCTAssertFalse(source.isCutOff)
        XCTAssertEqual(source.siteName, "Chef Sam on Instagram")
        let r = try await i.draft(from: source, mode: .keep)
        XCTAssertTrue(ai.prompts[0].contains("2 (15 oz) cans black beans"))
        XCTAssertEqual(r.draft.sourceURL, "https://www.instagram.com/reel/abc123/?igsh=xyz")
    }

    func testCutOffAndCommentCaptionsWarn() async throws {
        let page = #"<meta property="og:description" content="5 likes - sam on May 2: &quot;Best chili! 1 lb turkey, beans... full recipe in the pinned comment…&quot;"/>"#
        let (i, _) = importer([.text(chili)], page: page)
        let r = try await run(i, "https://instagram.com/p/xyz")
        XCTAssertTrue(r.notices.contains { $0.contains("cut off") })
        XCTAssertTrue(r.notices.contains { $0.contains("in the comments") })
    }

    func testAPlainPageKeepsItsLinesAndDropsItsScripts() async throws {
        let page = "<head><title>x</title></head><script>\nvar a = 'junk';\n</script><h1>Orzo &amp; Lemon</h1><p>Serves 4</p><p>Ingredients:<br>300 g orzo<br/>2 lemons</p><p>Instructions:</p><ol><li>Boil.</li><li>Toss.</li></ol>"
        XCTAssertEqual(RecipePage.text(from: page), "Orzo & Lemon\nServes 4\nIngredients:\n300 g orzo\n2 lemons\nInstructions:\nBoil.\nToss.")
        let (i, _) = importer([.fail(AIFoodEstimator.EstimatorError.overloaded)], page: page)
        let r = try await run(i, "https://example.com/orzo")
        XCTAssertEqual(r.draft.name, "Orzo & Lemon")
        XCTAssertEqual(r.draft.ingredients.map(\.name), ["orzo", "lemons"])
        XCTAssertEqual(r.draft.steps.count, 2)
    }

    func testCaptionPastedAfterALinkFailsKeepsTheLink() async throws {
        let (i, _) = importer([.text(chili)])
        let source = try await i.read("turkey chili", keeping: URL(string: "https://instagram.com/p/xyz"))
        XCTAssertEqual(source.text, "turkey chili")
        XCTAssertEqual(source.url?.absoluteString, "https://instagram.com/p/xyz")
    }

    func testPlainLinksAreOpenedSecurely() {
        XCTAssertEqual(RecipeImporter.links(in: "see www.example.com/soup").map(RecipeImporter.secure).first?.absoluteString, "https://www.example.com/soup")
    }

    func testAmounts() {
        func check(_ line: String, _ name: String, _ quantity: Double?, _ unit: FoodBaseUnit, note: String? = nil, file: StaticString = #filePath, row: UInt = #line) {
            let i = RecipeAmount.ingredient(line)
            XCTAssertEqual(i?.name, name, file: file, line: row)
            if let quantity { XCTAssertEqual(i?.quantity ?? -1, quantity, accuracy: 0.1, file: file, line: row) } else { XCTAssertNil(i?.quantity, file: file, line: row) }
            XCTAssertEqual(i?.unit, unit, file: file, line: row)
            if let note { XCTAssertEqual(i?.note, note, file: file, line: row) }
            XCTAssertNotNil(i?.originalText, file: file, line: row)
        }
        check("- 1 1/2 cups flour, sifted", "flour", 354.9, .milliliters, note: "sifted")
        check("• 200g chicken breast (diced)", "chicken breast", 200, .grams, note: "diced")
        check("½ tsp salt", "salt", 2.46, .milliliters)
        check("2-3 cloves garlic", "cloves garlic", 2, .count)
        check("1,200 g potatoes", "potatoes", 1200, .grams)
        check("3 eggs", "eggs", 3, .count)
        check("salt to taste", "salt", nil, .count, note: "to taste")
        check("1 lb ground turkey", "ground turkey", 453.6, .grams)
        XCTAssertNil(RecipeAmount.ingredient("— 123 —"))
        XCTAssertEqual(RecipeAmount.number(in: "1/2"), 0.5)
        XCTAssertEqual(RecipeAmount.number(in: "about 1,200 kcal"), 1200)
    }

    func testCaloriesInCaptions() {
        XCTAssertEqual(RecipeTextParser.stated(in: "520 cals | 40P / 30C / 12F"), .init(calories: 520, protein: 40, carbs: 30, fat: 12))
        XCTAssertEqual(RecipeTextParser.stated(in: "Calories: 1,020\nProtein: 80g"), .init(calories: 1020, protein: 80))
        XCTAssertNil(RecipeTextParser.stated(in: "Whole recipe is 2000 calories"), "a batch isn't a portion")
        XCTAssertNil(RecipeTextParser.stated(in: "Add 1 tbsp oil (120 cal) and stir"))
    }

    // MARK: Draft maths

    private func food(_ name: String, _ calories: Int, grams: Double? = nil, protein: Int = 0) -> FoodLog {
        FoodLog(name: name, calories: calories, proteinGrams: protein, grams: grams, source: "custom")
    }

    func testBatchDividesOnceByWhatItMakes() {
        var d = RecipeDraft()
        d.name = "Bowl"
        d.servings = 4
        d.add([food("Rice", 800, grams: 600), food("Chicken", 1200, grams: 700, protein: 200)])
        XCTAssertEqual(d.perServing.calories, 500)
        d.servings = 5
        XCTAssertEqual(d.perServing.calories, 400)
        XCTAssertEqual(d.total.calories, 2000, "changing the yield leaves the batch alone")
        d.ingredients[0].quantity = 300
        d.ingredientsChanged()
        XCTAssertEqual(d.total.calories, 1600)
        for _ in 0..<50 { d.ingredients[0].quantity = 7; d.ingredients[0].quantity = 300 }
        XCTAssertEqual(d.total.calories, 1600, "no drift from retyping an amount")
        let meal = d.makeSavedMeal()
        XCTAssertEqual(meal.totalCalories, 1600)
        XCTAssertEqual(meal.caloriesPerServing, 320)
    }

    func testAnImportedTotalIsNeverCountedOnTopOfFoods() {
        var d = RecipeDraft()
        d.servings = 2
        d.ingredients = [RecipeIngredient(name: "eggs", quantity: 4, unit: .count), RecipeIngredient(name: "spinach", quantity: 100, unit: .grams)]
        d.stated = MeasuredNutrition(calories: 900, protein: 40, facts: NutritionFacts())
        d.statedBy = .recipe
        d.match(d.ingredients[0].id, with: food("Egg, whole, raw", 280, grams: 200, protein: 24))
        XCTAssertEqual(d.total.calories, 900, "still the recipe's own total while one is unknown")
        XCTAssertTrue(d.statedIsOld)
        XCTAssertEqual(d.ingredients[0].name, "eggs")
        XCTAssertEqual(d.ingredients[0].quantity, 4)
        d.match(d.ingredients[1].id, with: food("Spinach, raw", 23, grams: 100))
        XCTAssertEqual(d.total.calories, 303, "now the foods stand in for it, not on top")
        d.ingredients[0].quantity = 2
        d.ingredientsChanged()
        XCTAssertEqual(d.total.calories, 163)
    }

    func testUnknownIsNotZeroAndSurvivesSaving() throws {
        var d = RecipeDraft()
        d.name = "Salad"
        d.add([food("Lettuce", 20, grams: 100)])
        d.ingredients.append(RecipeIngredient(name: "mystery sauce", quantity: 50, unit: .grams))
        d.ingredients.append(RecipeIngredient(name: "salt", quantity: nil, unit: .count, category: .spices))
        XCTAssertEqual(d.unknown.map(\.name), ["mystery sauce"])
        let meal = try RecipeSheet.save(d, in: context)
        XCTAssertTrue(meal.partialNutrition)
        XCTAssertEqual(meal.ingredientsWithoutNutrition, ["mystery sauce"])
    }

    // MARK: References

    func testAReferenceNeedsOnlyAName() throws {
        var d = RecipeDraft()
        d.asReference = true
        XCTAssertNotNil(d.problem)
        d.name = "That noodle place's noodles"
        XCTAssertNil(d.problem)
        d.sourceURL = "example.com/noodles"
        d.tidyLink()
        let meal = try RecipeSheet.save(d, in: context)
        XCTAssertTrue(meal.isReference)
        XCTAssertEqual(meal.sourceURL, "https://example.com/noodles")
        XCTAssertEqual(meal.totalCalories, 0)
        XCTAssertTrue(meal.makeLogs(servings: 1, meal: .dinner).isEmpty)
        XCTAssertTrue(RecipeDraft(meal: meal).isReference, "opens as one again")
    }

    func testAnUnreadableShareBecomesAReference() async throws {
        let (i, _) = importer([.text(#"{"isRecipe":false}"#)])
        var d = try await run(i, "Best dinner of my life!!\nYou have to try this one, I make it every single week and everyone asks me for it. Save it for later.").draft
        XCTAssertEqual(d.name, "")
        d.becomeReference()
        XCTAssertFalse(d.name.isEmpty, "its first line, to change")
        let meal = try RecipeSheet.save(d, in: context)
        XCTAssertTrue(meal.isReference)
        XCTAssertTrue(meal.notes?.contains("every single week") == true)
        // Drafts from before there were references still open.
        let old = try JSONDecoder().decode(RecipeDraft.self, from: JSONEncoder().encode(RecipeDraft()))
        XCTAssertFalse(old.isReference)
    }

    func testAPlannedReferenceAddsNothingUntilItsFilledIn() throws {
        let plan = Plan(startDate: Date(), startingWeight: 170, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 150)
        context.insert(plan)
        var d = RecipeDraft()
        d.asReference = true
        d.name = "Noodles"
        let meal = try RecipeSheet.save(d, in: context)
        let store = FoodPlanningStore(context: context, plan: plan)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        let planned = try store.assign(store.choice(for: meal), date: tomorrow, meal: .dinner, occurrenceKey: "slot-dinner", label: "Dinner")
        XCTAssertTrue(planned.isReference)
        XCTAssertTrue(store.demand().isEmpty)
        XCTAssertThrowsError(try store.log(planned))

        var full = RecipeDraft(meal: meal)
        full.asReference = false
        XCTAssertNotNil(full.problem)
        full.add([food("Noodles", 400, grams: 100)])
        _ = try RecipeSheet.save(full, to: meal, in: context)
        XCTAssertFalse(meal.isReference)
        XCTAssertEqual(meal.totalCalories, 400)
        XCTAssertFalse(planned.isReference)
        XCTAssertEqual(planned.perServing.calories, 400)
        XCTAssertFalse(store.demand().isEmpty, "now it needs shopping for")
    }

    func testOnlyANameAndAnIngredientAreNeeded() throws {
        var d = RecipeDraft()
        XCTAssertNotNil(d.problem)
        d.name = "  Toast "
        XCTAssertNotNil(d.problem)
        d.add([food("Bread", 200, grams: 80)])
        XCTAssertNil(d.problem)
        let meal = try RecipeSheet.save(d, in: context)
        XCTAssertEqual(meal.name, "Toast")
        XCTAssertTrue(meal.steps.isEmpty)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FoodLog>()), 0, "building a recipe logs nothing")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DayLog>()), 0)
    }

    func testEditingAndReopeningKeepsEverything() throws {
        var d = RecipeDraft()
        d.name = "Bowl"
        d.servings = 2
        d.add([food("Rice", 700, grams: 540), food("Beans", 300, grams: 250)])
        d.steps = [.init(text: "Cook"), .init(text: "Eat")]
        let meal = try RecipeSheet.save(d, in: context)
        let uid = meal.uidRaw, revision = meal.revision
        var again = RecipeDraft(meal: meal)
        XCTAssertTrue(again.usesIngredients, "the ingredients carry on adding up")
        XCTAssertEqual(again.ingredients, meal.ingredients)
        again.ingredients.swapAt(0, 1)
        again.ingredients.removeLast()
        again.ingredientsChanged()
        again.steps.removeFirst()
        _ = try RecipeSheet.save(again, to: meal, in: context)
        XCTAssertEqual(meal.uidRaw, uid)
        XCTAssertNotEqual(meal.revision, revision)
        XCTAssertEqual(meal.totalCalories, 300)
        XCTAssertEqual(meal.items.count, 1)
        XCTAssertEqual(meal.steps, ["Eat"])
    }

    func testAnOldQuickMealOpensAndSavesUnchanged() throws {
        let meal = SavedMeal(name: "Lunch", servings: 1)
        meal.items = [SavedMealItem(name: "Turkey", calories: 200, proteinGrams: 30, grams: 150), SavedMealItem(name: "Bun", orderIndex: 1, calories: 150, proteinGrams: 5)]
        context.insert(meal)
        try context.save()
        let d = RecipeDraft(meal: meal)
        XCTAssertEqual(d.ingredients.map(\.name), ["Turkey", "Bun"])
        XCTAssertEqual(d.total.calories, 350)
        _ = try RecipeSheet.save(d, to: meal, in: context)
        XCTAssertEqual(meal.items.count, 2, "its foods still log one by one")
        XCTAssertEqual(meal.totalCalories, 350)
    }

    func testIngredientsSavedBeforeFoodsWereMatchedStillDecode() throws {
        let old = #"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"rice","quantity":200,"unit":"grams","category":"grains"}]"#
        let items = try JSONDecoder().decode([RecipeIngredient].self, from: Data(old.utf8))
        XCTAssertNil(items[0].food)
        var d = RecipeDraft()
        d.add([food("Rice", 260, grams: 200)])
        let back = try JSONDecoder().decode([RecipeIngredient].self, from: JSONEncoder().encode(d.ingredients))
        XCTAssertEqual(back, d.ingredients)
    }

    // MARK: Shared recipes

    func testInboxKeepsOneCopyAndSurvives() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = RecipeInbox(folder: folder)
        XCTAssertTrue(inbox.items().isEmpty)
        let first = try inbox.receive("https://www.instagram.com/reel/abc/?igsh=111")
        try inbox.receive("https://instagram.com/reel/abc?igsh=222&utm_source=x")
        XCTAssertEqual(inbox.items().count, 1)
        try inbox.receive("https://instagram.com/reel/other/")
        XCTAssertEqual(RecipeInbox(folder: folder).items().count, 2, "read back from disk")

        var done = first
        done.finished = RecipeDraft()
        done.finished?.name = "Chili"
        try inbox.save(done)
        try inbox.receive("https://instagram.com/reel/abc/")
        XCTAssertEqual(inbox.item(first.id)?.finished?.name, "Chili", "sharing again can't undo a finished one")
        try Data("junk".utf8).write(to: folder.appendingPathComponent("bad.json"))
        XCTAssertEqual(inbox.items().count, 2, "one bad file doesn't hide the rest")
        inbox.remove(first.id)
        inbox.remove(first.id)
        XCTAssertEqual(inbox.items().count, 1)
    }

    func testFinishedSharesJoinTheLibraryOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inbox = RecipeInbox(folder: folder)
        var item = try inbox.receive("https://instagram.com/reel/abc")
        try inbox.receive("https://instagram.com/reel/later")
        var d = RecipeDraft()
        d.name = "Chili"
        d.add([food("Beans", 300, grams: 250)])
        item.finished = d
        try inbox.save(item)
        SharedRecipes.shared.collect(into: context, inbox: inbox)
        XCTAssertEqual(try context.fetch(FetchDescriptor<SavedMeal>()).map(\.name), ["Chili"])
        XCTAssertEqual(inbox.items().count, 1, "the unread one still waits")
        XCTAssertEqual(SharedRecipes.shared.notice, .added("Chili"))
        // As if the app had stopped before clearing the inbox.
        try inbox.save(item)
        SharedRecipes.shared.collect(into: context, inbox: inbox)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedMeal>()), 1)
        XCTAssertNil(inbox.item(item.id))
        SharedRecipes.shared.notice = nil
    }

    func testBackupKeepsWhatEachIngredientIsWorth() throws {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        context.insert(plan)
        var d = RecipeDraft()
        d.name = "Rice Bowl"
        d.add([food("Rice", 260, grams: 200)])
        let meal = try RecipeSheet.save(d, in: context)
        let data = try JSONEncoder().encode(FoodBackup.export(plan: plan, context: context))
        context.delete(meal)
        try context.save()
        _ = try JSONDecoder().decode(FoodBackup.self, from: data).restore(into: plan, context: context)
        let back = try XCTUnwrap(try context.fetch(FetchDescriptor<SavedMeal>()).first { $0.name == "Rice Bowl" })
        XCTAssertEqual(back.ingredients.first?.nutrition?.calories, 260)
    }

    // MARK: Books

    func testBooksAreSuggestedByWhereARecipeCameFrom() {
        func book(_ origin: SavedMeal.Origin, _ link: String? = nil) -> String? { RecipeBooks.suggestion(origin: origin, link: link) }
        XCTAssertEqual(book(.imported, "https://www.instagram.com/reel/abc"), "Instagram")
        XCTAssertEqual(book(.imported, "https://youtu.be/abc"), "YouTube")
        XCTAssertEqual(book(.adapted, "https://www.budgetbytes.com/chili"), "Web recipes")
        XCTAssertEqual(book(.manual), "Homemade")
        XCTAssertNil(book(.imported), "pasted text could be anyone's")

        var draft = RecipeDraft()
        draft.suggestBook(from: ["homemade"])
        XCTAssertEqual(draft.books, ["homemade"], "a book that's there is used as it's written")
        draft.books = []
        draft.suggestBook(from: [])
        XCTAssertEqual(draft.books, [], "unticking it sticks")
    }

    func testARecipeCanBeInSeveralBooks() throws {
        let plan = Plan(startDate: Date(), startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        context.insert(plan)
        var d = RecipeDraft()
        d.name = "Rice Bowl"
        d.books = ["Instagram", "Dinner"]
        d.add([food("Rice", 260, grams: 200)])
        let bowl = try RecipeSheet.save(d, in: context)
        d.name = "Soup"
        d.books = ["Dinner"]
        let soup = try RecipeSheet.save(d, in: context)
        plan.addBook(" empty   one ", meals: [bowl, soup])
        plan.addBook("DINNER", meals: [bowl, soup])
        XCTAssertEqual(plan.recipeBooks([bowl, soup]), ["Dinner", "Instagram", "empty one"])

        XCTAssertTrue(bowl.matches(search: "insta"))
        XCTAssertTrue(bowl.matches(search: "rice"))
        XCTAssertFalse(soup.matches(search: "insta"))

        // An edit keeps them, and so does a backup.
        XCTAssertEqual(RecipeDraft(meal: bowl).books, ["Instagram", "Dinner"])
        let data = try JSONEncoder().encode(FoodBackup.export(plan: plan, context: context))
        let decoded = try JSONDecoder().decode(FoodBackup.self, from: data)
        XCTAssertEqual(decoded.recipes.first { $0.name == "Rice Bowl" }?.books, ["Instagram", "Dinner"])
        XCTAssertEqual(decoded.preferences.recipeBooks, ["Dinner", "Instagram", "empty one"])

        plan.renameBook("Instagram", to: "dinner", meals: [bowl, soup])
        XCTAssertEqual(bowl.books, ["Dinner"], "two books with one name become one")
        plan.deleteBook("Dinner", meals: [bowl, soup])
        XCTAssertEqual([bowl.books, soup.books], [[], []])
        XCTAssertEqual(plan.recipeBooks([bowl, soup]), ["empty one"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedMeal>()), 2, "the recipes stay")
    }

    func testADraftFromBeforeBooksStillOpens() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(RecipeDraft())) as? [String: Any])
        json["bookNames"] = nil
        XCTAssertNil(try JSONDecoder().decode(RecipeDraft.self, from: JSONSerialization.data(withJSONObject: json)).bookNames)
    }

    // MARK: Planning can't freeze

    private func planRequest() -> PlanRequest {
        let slot = PlannedMealSlot(date: Date(), meal: .lunch, occurrenceKey: "slot-lunch", label: "Lunch", minutesOfDay: 750, role: nil,
                                   calories: 600, proteinGrams: 40, carbGrams: 60, fatGrams: 20,
                                   remainingCalories: 1800, isWorkDay: false, isPast: false, minutesBeforeSession: nil)
        return PlanRequest(slots: [slot], cookTimes: [.lunch: 1], restrictions: .init(avoid: [], allergies: ["Shellfish"], diets: []),
                           prefs: FoodPlanningPreferences(), stores: [], mode: .generalHealth)
    }

    private func plan(_ main: String) -> String {
        """
        {"recipes":[{"key":"r1","name":"\(main) Bowl","servings":1,"ingredients":[{"name":"\(main)","quantity":200,"unit":"g","category":"protein"},{"name":"rice","quantity":100,"unit":"g","category":"grains"},{"name":"broccoli","quantity":100,"unit":"g","category":"produce"}],"steps":["Cook."],"nutrition":{"calories":600,"protein":40,"carbs":60,"fat":20,"fiber":5},"activeMinutes":20,"freezes":false,"packable":true,"makeFresh":false,"serve":"reheat"}],"schedule":[{"slot":0,"recipe":"r1"}]}
        """
    }

    func testAPlanThatNeverAnswersIsStopped() async {
        let start = Date()
        do {
            _ = try await MealPlannerAI(client: Canned([.wait(60)])).makePlan(planRequest(), seconds: 0.4)
            XCTFail("nothing came back, so nothing can be returned")
        } catch { XCTAssertEqual(error as? FoodAIError, .tooSlow) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testASlowRepairLeavesTheDraftWithItsUnsafeMealOpen() async throws {
        let ai = Canned([.text(plan("shrimp")), .wait(60)])
        let start = Date()
        let draft = try await MealPlannerAI(client: ai).makePlan(planRequest(), seconds: Deadline.worthAsking + 0.5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 15)
        XCTAssertTrue(draft.placements.isEmpty, "running out of time can't let an allergen through")
        XCTAssertEqual(draft.unfilled.count, 1)
        // With too little time left to be worth it, the repair isn't tried.
        let short = Canned([.text(plan("shrimp")), .text(plan("chicken"))])
        _ = try await MealPlannerAI(client: short).makePlan(planRequest(), seconds: 5)
        XCTAssertEqual(short.calls, 1)
    }

    func testABusyModelLeavesTimeForTheNextTwo() async throws {
        GeminiTransport.reset()
        defer { GeminiTransport.reset() }
        let times = Times()
        _ = try? await GeminiTransport.send(body: Data(), models: GeminiTransport.timed, key: "test", attemptTimeout: GeminiTransport.timedAttempt,
                                            laterTimeout: GeminiTransport.timedFallback, budget: MealPlannerAI.planSeconds) { request in
            await times.add(request.timeoutInterval)
            throw URLError(.timedOut)
        }
        let first = await times.all.prefix(3)
        XCTAssertEqual(first.count, 3)
        XCTAssertLessThanOrEqual(first.reduce(0, +), MealPlannerAI.planSeconds)
        XCTAssertGreaterThan(first[1], first[0])
    }

    func testCancellingAPlanCancelsTheRequest() async throws {
        let ai = Canned([.wait(60)])
        let request = planRequest()
        let task = Task { try await MealPlannerAI(client: ai).makePlan(request) }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch is CancellationError {} catch { XCTFail("\(error)") }
        XCTAssertTrue(ai.sawCancel)
    }

    /// Only a dish that can't stay is worth asking about again. A note about
    /// protein used to send the whole plan back and wait out the minute.
    func testSmallThingsAreShownAndNotSentBack() async throws {
        let light = plan("chicken").replacingOccurrences(of: "\"protein\":40", with: "\"protein\":22")
        let ai = Canned([.text(light), .wait(60)])
        let start = Date()
        let draft = try await MealPlannerAI(client: ai).makePlan(planRequest())
        XCTAssertEqual(ai.calls, 1)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
        XCTAssertEqual(draft.placements.count, 1)
        XCTAssertFalse(draft.issues.isEmpty, "still listed in the review")
    }

    func testOnlyTheWrongDishIsReplaced() async throws {
        var request = planRequest()
        let dinner = PlannedMealSlot(date: Date(), meal: .dinner, occurrenceKey: "slot-dinner", label: "Dinner", minutesOfDay: 1110, role: nil,
                                     calories: 600, proteinGrams: 40, carbGrams: 60, fatGrams: 20,
                                     remainingCalories: 1800, isWorkDay: false, isPast: false, minutesBeforeSession: nil)
        request.slots.append(dinner)
        request.cookTimes[.dinner] = 1
        func recipe(_ key: String, _ main: String) -> String {
            let text = plan(main).replacingOccurrences(of: "\"key\":\"r1\"", with: "\"key\":\"\(key)\"")
            let from = text.range(of: "[")!.upperBound, to = text.range(of: "],\"schedule\"")!.lowerBound
            return String(text[from..<to])
        }
        let first = "{\"recipes\":[\(recipe("r1", "shrimp")),\(recipe("r2", "chicken"))],\"schedule\":[{\"slot\":0,\"recipe\":\"r1\"},{\"slot\":1,\"recipe\":\"r2\"}]}"
        let ai = Canned([.text(first), .text("{\"recipes\":[\(recipe("r1", "turkey")),\(recipe("r2", "beef"))]}")])
        let draft = try await MealPlannerAI(client: ai).makePlan(request)
        XCTAssertEqual(ai.calls, 2)
        XCTAssertFalse(ai.prompts[1].contains("replace “chicken Bowl”"))
        XCTAssertEqual(Set(draft.recipes.map(\.name)), ["turkey Bowl", "chicken Bowl"], "the good dish is left alone")
        XCTAssertEqual(draft.placements.count, 2)
    }

    func testPricesFallBackToAPlainEstimateWhenSearchIsUsedUp() async throws {
        let demand = [GroceryDemand(key: "milk", name: "milk", category: .dairy, quantity: 900, unit: .milliliters, usedIn: "x")]
        let line = try XCTUnwrap(GroceryPlanner.lines(demand: demand, extras: [], pantry: [:], staples: [], purchases: []).first)
        let ai = Canned([.fail(AIFoodEstimator.EstimatorError.quotaExhausted(grounded: true)),
                         .text("{\"items\":[{\"item\":0,\"quotes\":[{\"store\":0,\"price\":3.5,\"package\":\"1 gal\"}]}]}")])
        let quotes = try await MealPlannerAI(client: ai).prices(for: [line], stores: ["Aldi"], system: .us, currency: "USD", search: true)
        XCTAssertEqual(quotes[line.key]?["Aldi"]?.amount, 3.5)
        XCTAssertEqual(quotes[line.key]?["Aldi"]?.basis, .estimate)
    }

    func testRepairCorrectsTheReplyItIsShown() async throws {
        // Unusable, then a shrimp dish: the repair has to be shown the shrimp.
        let ai = Canned([.text("nope"), .text(plan("shrimp")), .text(plan("chicken"))])
        let draft = try await MealPlannerAI(client: ai).makePlan(planRequest())
        XCTAssertTrue(ai.prompts[2].contains("shrimp Bowl"))
        XCTAssertEqual(draft.placements.count, 1)
        XCTAssertEqual(draft.recipes.first?.name, "chicken Bowl")
    }
}

/// Replies in order, slowly or not at all if asked.
private final class Canned: FoodAIClient, @unchecked Sendable {
    enum Reply { case text(String), fail(Error), wait(Double) }
    private let lock = NSLock()
    private var replies: [Reply]
    private(set) var prompts: [String] = []
    private(set) var sawCancel = false
    var calls: Int { prompts.count }
    init(_ replies: [Reply]) { self.replies = replies }

    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        let next: Reply? = lock.withLock {
            prompts.append(prompt)
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        switch next {
        case .text(let text): return .init(text: text, sources: [], grounded: false)
        case .fail(let error): throw error
        case .wait(let seconds):
            do { try await Task.sleep(for: .seconds(seconds)) } catch { lock.withLock { sawCancel = true }; throw error }
            return .init(text: "{}", sources: [], grounded: false)
        case nil: throw FoodAIError.unusable
        }
    }
}

private actor Times {
    var all: [TimeInterval] = []
    func add(_ t: TimeInterval) { all.append(t) }
}
