import XCTest
import SwiftData
@testable import _5

/// Food planning lives or dies on keeping planned, prepared, bought and
/// eaten food apart. These pin down the boundaries — the places a merged
/// meal-prep feature most easily double-counts, loses something, or quietly
/// turns a plan into intake.
@MainActor
final class FoodPlanningTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var plan: Plan!
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private var tomorrow: Date { cal.date(byAdding: .day, value: 1, to: today)! }

    override func setUp() async throws {
        let schema = Schema([
            UserProfile.self, Plan.self, DayLog.self, WorkoutLog.self, FoodLog.self, PhotoEntry.self,
            WorkoutPreset.self, PresetExercise.self, SetLog.self, WorkoutScheduleEntry.self, Supplement.self,
            MeasurementLog.self, LabResult.self, SavedMeal.self, SavedMealItem.self, PlannedWorkout.self,
            SweatTest.self, CycleEntry.self, MealSlot.self, CustomExercise.self,
            MealAssignment.self, PrepSession.self, PreparedBatch.self, GroceryPurchase.self,
            GroceryExtra.self, MealPlanWindow.self
        ])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        context = ModelContext(container)
        plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        context.insert(plan)
        try context.save()
        FoodSideEffects.suspended = true
    }

    override func tearDown() async throws {
        FoodSideEffects.suspended = false
        UserDefaults.standard.removeObject(forKey: "food.storeOverrides")
    }

    private var store: FoodPlanningStore { FoodPlanningStore(context: context, plan: plan) }

    /// A four-portion recipe at 500 cal per portion — a 2,000-cal batch.
    private func chili(freezes: Bool = true) -> SavedMeal {
        let recipe = SavedMeal.recipe(
            name: "Turkey Chili", servings: 4,
            perPortion: ServingNutrition(calories: 500, protein: 40, facts: .macros(carbs: 40, fat: 15, fiber: 10), partial: true),
            ingredients: [
                RecipeIngredient(name: "ground turkey", quantity: 900, unit: .grams, category: .protein),
                RecipeIngredient(name: "Yellow onions, diced", quantity: 2, unit: .count, category: .produce),
                RecipeIngredient(name: "dry rice", quantity: 800, unit: .grams, category: .grains),
                RecipeIngredient(name: "chili powder", quantity: nil, unit: .count, category: .spices)
            ],
            steps: ["Brown the turkey.", "Simmer everything."])
        recipe.freezes = freezes
        recipe.activeMinutes = 25
        context.insert(recipe)
        return recipe
    }

    @discardableResult
    private func plan(_ recipe: SavedMeal, on date: Date, meal: Meal = .lunch, servings: Double = 1,
                      key: String? = nil, household: Double = 0) throws -> MealAssignment {
        var choice = store.choice(for: recipe, servings: servings)
        choice.servings = servings
        return try store.assign(choice, date: date, meal: meal, occurrenceKey: key ?? FoodOccurrence.key(for: meal),
                                label: meal.label, household: household)
    }

    // MARK: 1–2. Planning isn't eating; one portion is one portion

    func testPlanningTomorrowChangesNothingToday() throws {
        let day = ensureDay(plan: plan, date: today)
        try plan(chili(), on: tomorrow)
        XCTAssertEqual(day.totalCalories, 0)
        XCTAssertTrue(day.foods.isEmpty)
        XCTAssertFalse(day.hasActivity)
        XCTAssertNil(plan.dayLog(on: tomorrow)?.foods.first, "planning must not create food logs")
    }

    func testLoggingOneServingOfAFourServingRecipeCountsOneServing() throws {
        let a = try plan(chili(), on: today)
        try store.log(a)
        let day = try XCTUnwrap(plan.dayLog(on: today))
        XCTAssertEqual(day.foodCalories, 500, "500 per portion, not 2,000 and not 125")
        XCTAssertEqual(day.foodProtein, 40)
        XCTAssertTrue(day.foods.allSatisfy(\.partialNutrition), "macros-only recipes are flagged, not zero-filled")
    }

    // MARK: 3. Household portions inflate shopping, never intake

    func testCookingForTwoDoublesShoppingButNotIntake() throws {
        let recipe = chili()
        let a = try plan(recipe, on: tomorrow, household: 1)
        let turkey = try XCTUnwrap(store.groceryLines().first { $0.key == "ground turkey" })
        XCTAssertEqual(turkey.needed[.grams] ?? 0, 450, accuracy: 0.1, "2 portions of a 4-portion, 900 g recipe")
        let session = try XCTUnwrap(store.openSessions().first)
        let batch = try store.completeSession(session, actualPortions: 2)
        try store.log(a)
        XCTAssertEqual(plan.dayLog(on: tomorrow)?.foodCalories, 500)
        XCTAssertEqual(batch.remaining, 0, accuracy: 0.01, "the other person's portion left the batch too")
    }

    // MARK: 14–15. Idempotent logging and Undo

    func testDoubleLogDoesNotDuplicate() throws {
        let a = try plan(chili(), on: today)
        let first = try store.log(a)
        let second = try store.log(a)
        XCTAssertEqual(first, second)
        XCTAssertEqual(plan.dayLog(on: today)?.foods.count, 1)
    }

    func testUndoPutsThePortionBackAndRemovesTheLog() throws {
        let recipe = chili()
        let a = try plan(recipe, on: today)
        let session = try XCTUnwrap(store.openSessions().first)
        let batch = try store.completeSession(session, actualPortions: 4, cookedAt: Date())
        XCTAssertEqual(batch.remaining, 4)
        try store.log(a)
        XCTAssertEqual(batch.remaining, 3)
        try store.undoLog(a)
        XCTAssertEqual(batch.remaining, 4)
        XCTAssertEqual(plan.dayLog(on: today)?.foods.count, 0)
        XCTAssertEqual(a.status, .planned)
    }

    func testDeletedLogIsReportedNotSilentlyRestored() throws {
        let a = try plan(chili(), on: today)
        try store.log(a)
        let day = try XCTUnwrap(plan.dayLog(on: today))
        day.removeFood(day.foods[0])
        XCTAssertFalse(store.logStillExists(a))
        XCTAssertEqual(store.readiness(a).state, .logged)
    }

    // MARK: 16. Someone else ate it

    func testSomeoneElseEatingReducesInventoryNotNutrition() throws {
        let a = try plan(chili(), on: tomorrow)
        let session = try XCTUnwrap(store.openSessions().first)
        let batch = try store.completeSession(session, actualPortions: 4)
        try store.release(a, as: .ateElse, someoneElseAte: true)
        XCTAssertEqual(batch.remaining, 3)
        XCTAssertEqual(plan.dayLog(on: tomorrow)?.foodCalories ?? 0, 0)
    }

    // MARK: 7 & 9. Occurrences and per-meal portions

    func testTwoSnackOccurrencesStaySeparate() throws {
        let recipe = chili()
        try plan(recipe, on: tomorrow, meal: .morningSnack, servings: 0.5)
        try plan(recipe, on: tomorrow, meal: .afternoonSnack, servings: 0.75)
        let both = store.assignments(on: tomorrow)
        XCTAssertEqual(both.count, 2)
        XCTAssertEqual(Set(both.map(\.occurrenceKey)).count, 2)
    }

    func testSameRecipeDifferentPortionsDoesNotMutateRecipe() throws {
        let recipe = chili()
        let big = try plan(recipe, on: tomorrow, servings: 1.5)
        let small = try plan(recipe, on: cal.date(byAdding: .day, value: 2, to: today)!, servings: 0.75)
        XCTAssertEqual(big.portionNutrition.calories, 750)
        XCTAssertEqual(small.portionNutrition.calories, 375)
        XCTAssertEqual(recipe.caloriesPerServing, 500)
    }

    // MARK: Prep: one session, freezer for late meals, conflicts flagged

    func testOneSessionFeedsAWeekWithLatePortionsFrozen() throws {
        let recipe = chili(freezes: true)
        for offset in 1...5 { try plan(recipe, on: cal.date(byAdding: .day, value: offset, to: today)!) }
        let sessions = store.openSessions()
        XCTAssertEqual(sessions.count, 1)
        let batch = try store.completeSession(sessions[0], actualPortions: 5, cookedAt: today)
        XCTAssertEqual(batch.freezerPortions, 2, "days 4 and 5 are beyond the 3-day fridge window")
    }

    func testNonFreezingRecipeIsCookedAgainRatherThanKeptTooLong() throws {
        let recipe = chili(freezes: false)
        for offset in [1, 2, 6] { try plan(recipe, on: cal.date(byAdding: .day, value: offset, to: today)!) }
        XCTAssertEqual(store.openSessions().count, 2)
    }

    func testMissedPrepRescheduleNeverRewritesCookedTime() throws {
        try plan(chili(), on: cal.date(byAdding: .day, value: 3, to: today)!)
        let session = try XCTUnwrap(store.openSessions().first)
        try store.reschedule(session, to: cal.date(byAdding: .day, value: 2, to: today)!)
        XCTAssertNil(session.completedAt)
        XCTAssertTrue(store.batches().isEmpty, "rescheduling doesn't manufacture food")
    }

    // MARK: 10–12. Swaps after shopping and cooking

    func testSwapAfterShoppingKeepsPurchaseAndShowsSurplus() throws {
        let recipe = chili()
        let a = try plan(recipe, on: tomorrow)
        let turkey = try XCTUnwrap(store.groceryLines().first { $0.key == "ground turkey" })
        try store.markBought(turkey, store: nil)
        let salad = SavedMeal.recipe(name: "Bean Salad", servings: 2,
                                     perPortion: ServingNutrition(calories: 450, protein: 20, facts: NutritionFacts(), partial: true),
                                     ingredients: [RecipeIngredient(name: "black beans", quantity: 2, unit: .count, category: .canned)],
                                     steps: [])
        context.insert(salad)
        try store.swap(a, to: salad, scope: .one)
        XCTAssertEqual(store.purchases().count, 1, "a purchase is history")
        let leftover = try XCTUnwrap(store.groceryLines().first { $0.key == "ground turkey" })
        XCTAssertTrue(leftover.hasSurplus, "the turkey is still in the kitchen, shown as surplus")
        XCTAssertTrue(leftover.isCovered, "and it isn't on the list to buy")
        XCTAssertNotNil(store.groceryLines().first { $0.key == "black bean" })
    }

    func testSwapAfterCookingLeavesTheBatch() throws {
        let recipe = chili()
        let a = try plan(recipe, on: tomorrow)
        let batch = try store.completeSession(try XCTUnwrap(store.openSessions().first), actualPortions: 4)
        try store.release(a, as: .ateElse)
        XCTAssertEqual(batch.remaining, 4)
        XCTAssertEqual(store.freePortions(in: batch), 4)
    }

    // MARK: 17–21. Groceries

    func testPartialPantryAmountIsSubtracted() throws {
        try plan(chili(), on: tomorrow, servings: 4)
        let rice = try XCTUnwrap(store.groceryLines().first { $0.key == "dry rice" })
        XCTAssertEqual(rice.needed[.grams] ?? 0, 800, accuracy: 0.1)
        try store.setHave(rice, quantity: 300, unit: .grams)
        let after = try XCTUnwrap(store.groceryLines().first { $0.key == "dry rice" })
        XCTAssertEqual(after.toBuy[.grams] ?? 0, 500, accuracy: 0.1)
    }

    func testUnknownAmountsStayVisible() throws {
        try plan(chili(), on: tomorrow)
        let spice = try XCTUnwrap(store.groceryLines().first { $0.key == "chili powder" })
        XCTAssertEqual(spice.unresolved, 1)
        XCTAssertFalse(spice.isCovered)
    }

    func testNoStoresKeepsEverythingOnTheList() throws {
        try plan(chili(), on: tomorrow)
        let lines = store.groceryLines()
        let trip = store.trip(lines: lines)
        XCTAssertTrue(trip.stops.isEmpty)
        XCTAssertEqual(trip.unassigned.count, lines.filter { !$0.isCovered }.count)
    }

    func testMissingPriceMakesTheTotalIncomplete() {
        let a = line("a"), b = line("b")
        let prices = ["a": ["Aldi": quote(5)]]
        let trip = TripOptimizer.plan(lines: [a, b], prices: prices, overrides: [:], stores: ["Aldi"], primary: "Aldi",
                                      maxStops: 1, extraStopThreshold: 10)
        XCTAssertEqual(trip.knownTotal, 5)
        XCTAssertEqual(trip.unpricedCount, 1)
        XCTAssertFalse(trip.isPriceComplete)
    }

    func testPinnedStoreBeyondTheStopLimitIsReported() {
        let a = line("a"), b = line("b")
        let prices = ["a": ["Aldi": quote(2), "Costco": quote(3)], "b": ["Aldi": quote(2), "Costco": quote(3)]]
        let trip = TripOptimizer.plan(lines: [a, b], prices: prices, overrides: ["b": "Costco"], stores: ["Aldi", "Costco"],
                                      primary: "Aldi", maxStops: 1, extraStopThreshold: 10)
        XCTAssertEqual(trip.forcedStops, ["Costco"])
        XCTAssertEqual(trip.stops.count, 2)
    }

    func testNormalizingKeepsFormsThatChangeThePurchase() {
        XCTAssertEqual(GroceryPlanner.normalize("Yellow Onions, diced"), "yellow onion")
        XCTAssertNotEqual(GroceryPlanner.normalize("dry rice"), GroceryPlanner.normalize("cooked rice"))
        XCTAssertEqual(GroceryPlanner.normalize("green onions"), "scallion")
    }

    func testCountsRoundUpAfterSubtraction() {
        let demand = [GroceryDemand(key: "lemon", name: "lemon", category: .produce, quantity: 2.4, unit: .count, usedIn: "x")]
        let lines = GroceryPlanner.lines(demand: demand, extras: [], pantry: ["lemon": PantryEntry(quantity: 1, unitRaw: "count")],
                                         staples: [], purchases: [])
        XCTAssertEqual(lines.first?.toBuy[.count], 2)
    }

    // MARK: 22. Restrictions block, not warn

    func testAllergyConflictIsBlockingAndLeavesTheMealOpen() async throws {
        let slot = PlannedMealSlot(date: tomorrow, meal: .lunch, occurrenceKey: "slot-lunch", label: "Lunch", minutesOfDay: 750,
                                   role: nil, calories: 600, proteinGrams: 40, carbGrams: 60, fatGrams: 20,
                                   remainingCalories: 600, isWorkDay: false, isPast: false, minutesBeforeSession: nil)
        let reply = """
        {"recipes":[{"key":"r1","name":"Shrimp Bowl","servings":1,"ingredients":[{"name":"shrimp","quantity":200,"unit":"g","category":"protein"},{"name":"rice","quantity":100,"unit":"g","category":"grains"},{"name":"broccoli","quantity":100,"unit":"g","category":"produce"}],"steps":["Cook."],"nutrition":{"calories":600,"protein":40,"carbs":60,"fat":20,"fiber":5},"activeMinutes":20,"freezes":false,"packable":true,"makeFresh":false,"serve":"reheat"}],
         "schedule":[{"slot":0,"recipe":"r1"}]}
        """
        let request = PlanRequest(slots: [slot], cookTimes: [.lunch: 1],
                                  restrictions: FoodRestrictions(avoid: [], allergies: ["Shellfish"], diets: []),
                                  prefs: FoodPlanningPreferences(), stores: [], mode: .generalHealth)
        let draft = try await MealPlannerAI(client: StubAI(replies: [reply, reply])).makePlan(request)
        XCTAssertTrue(draft.placements.isEmpty, "a shellfish allergy can't be accepted as a warning")
        XCTAssertEqual(draft.unfilled, [slot.id])
        XCTAssertTrue(draft.issues.contains { $0.severity == .blocking })
    }

    // MARK: 4. Lunch-only plans use lunch targets, and cook counts hold

    func testAssemblerEnforcesCookCountsAndOnlyFillsRequestedSlots() throws {
        let slots = (1...4).map { offset -> PlannedMealSlot in
            PlannedMealSlot(date: cal.date(byAdding: .day, value: offset, to: today)!, meal: .lunch, occurrenceKey: "slot-lunch",
                            label: "Lunch", minutesOfDay: 750, role: nil, calories: 600, proteinGrams: 40, carbGrams: 60,
                            fatGrams: 20, remainingCalories: 600, isWorkDay: true, isPast: false, minutesBeforeSession: nil)
        }
        // The model sends four different lunches; "cook twice" means two.
        let recipes = (1...4).map { "{\"key\":\"r\($0)\",\"name\":\"Dish \($0)\",\"servings\":2,\"ingredients\":[],\"steps\":[],\"nutrition\":{\"calories\":600,\"protein\":40}}" }
        let schedule = (0..<4).map { "{\"slot\":\($0),\"recipe\":\"r\($0 + 1)\"}" }
        let text = "{\"recipes\":[\(recipes.joined(separator: ","))],\"schedule\":[\(schedule.joined(separator: ","))]}"
        let request = PlanRequest(slots: slots, cookTimes: [.lunch: 2], restrictions: FoodRestrictions(avoid: [], allergies: [], diets: []),
                                  prefs: FoodPlanningPreferences(), stores: [], mode: .athlete)
        let draft = try MealPlannerAI(client: StubAI(replies: [])).assemble(text, request: request)
        XCTAssertEqual(Set(draft.placements.map(\.recipeKey)).count, 2)
        XCTAssertEqual(draft.placements.count, 4)
    }

    func testPortionFitUsesTheMealTargetNotTheDay() {
        XCTAssertEqual(PortionFit.servings(for: 600, perServing: 400), 1.5)
        XCTAssertEqual(PortionFit.servings(for: 2400, perServing: 400), 2.0, "never a day's food in one lunch")
    }

    // MARK: Planning progress

    func testProgressNeverClaimsDoneEarlyAndCountsSkippedSteps() {
        var run = PlanningProgress.newRun()
        let start = Date()
        run.start("targets", now: start)
        run.start("taste", now: start)
        run.start("plan", now: start)
        let hourLater = start.addingTimeInterval(3600)
        XCTAssertLessThan(run.fraction(now: hourLater), 0.99 + 1e-9, "a stalled AI step never reads as finished")
        let early = run.fraction(now: start.addingTimeInterval(2))
        XCTAssertLessThan(early, run.fraction(now: start.addingTimeInterval(10)), "the bar keeps moving while it waits")
        run.start("check", now: hourLater)   // no repair needed
        XCTAssertEqual(run.steps.first { $0.id == "repair" }?.state, .skipped)
        XCTAssertEqual(run.steps.first { $0.id == "plan" }?.state, .done)
        run.finish()
        XCTAssertEqual(run.fraction(), 1)
    }

    // MARK: CookSplit

    func testCookSplitPutsShorterStretchesFirst() {
        let dates = (0..<7).map { cal.date(byAdding: .day, value: $0, to: today)! }
        let blocks = CookSplit.blocks(times: 2, dates: dates)
        XCTAssertEqual(blocks.map(\.count), [3, 4])
    }

    // MARK: 29. Widget checks reconcile instead of overwriting

    func testWidgetCommandsAreAppliedOnceAndDropStaleItems() throws {
        try plan(chili(), on: tomorrow)
        ShoppingFile.save(ShoppingSnapshot(revision: 3, items: [ShoppingItem(key: "ground turkey", name: "Turkey", amount: "", store: "Groceries"),
                                                                ShoppingItem(key: "gone", name: "Gone", amount: "", store: "Groceries")]))
        _ = ShoppingFile.drainCommands()
        ShoppingFile.append(ShoppingCommand(action: .check, key: "ground turkey", revision: 3))
        ShoppingFile.append(ShoppingCommand(action: .check, key: "gone", revision: 3))
        ShoppingPublisher.applyWidgetCommands(store: store)
        XCTAssertEqual(store.purchases().count, 1)
        XCTAssertTrue(ShoppingFile.pendingCommands().isEmpty)
        ShoppingPublisher.applyWidgetCommands(store: store)
        XCTAssertEqual(store.purchases().count, 1, "a drained journal can't apply twice")
    }

    // MARK: 34. Backup round trip

    func testBackupRestoresPlanningWithoutDuplicates() throws {
        let recipe = chili()
        let a = try plan(recipe, on: tomorrow)
        _ = try store.completeSession(try XCTUnwrap(store.openSessions().first), actualPortions: 4)
        let backup = FoodBackup.export(plan: plan, context: context)
        let data = try JSONEncoder().encode(backup)
        let decoded = try JSONDecoder().decode(FoodBackup.self, from: data)

        // Into an empty store…
        let other = ModelContext(container)
        for model in try other.fetch(FetchDescriptor<MealAssignment>()) { other.delete(model) }
        for model in try other.fetch(FetchDescriptor<PreparedBatch>()) { other.delete(model) }
        try other.save()
        let otherPlan = try XCTUnwrap(try other.fetch(FetchDescriptor<Plan>()).first)
        let restored = try decoded.restore(into: otherPlan, context: other)
        XCTAssertGreaterThan(restored, 0)
        let back = try XCTUnwrap(try other.fetch(FetchDescriptor<MealAssignment>()).first { $0.uid == a.uid })
        XCTAssertEqual(back.batchID, a.batchID)
        XCTAssertEqual(back.perServing.calories, 500)
        // …and again: nothing new.
        XCTAssertEqual(try decoded.restore(into: otherPlan, context: other), 0)
    }

    // MARK: Helpers

    private func line(_ key: String) -> GroceryLine {
        GroceryLine(key: key, name: key, category: .other, needed: [.count: 1], pantry: [:], purchased: [:],
                    toBuy: [.count: 1], surplus: [:], haveAll: false, isStaple: false, unresolved: 0, usedIn: [], extraID: nil)
    }

    private func quote(_ amount: Double) -> PriceQuote {
        PriceQuote(amount: amount, currency: "USD", package: nil, basis: .estimate, observedAt: Date(), coversQuantity: nil)
    }
}

/// Replies in order; no network, no quota.
private final class StubAI: FoodAIClient, @unchecked Sendable {
    private var replies: [String]
    init(replies: [String]) { self.replies = replies }
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        guard !replies.isEmpty else { throw FoodAIError.unusable }
        return AIFoodEstimator.RawReply(text: replies.removeFirst(), sources: [], grounded: grounded)
    }
}
