import XCTest
@testable import _5

final class MealRecommendationTests: XCTestCase {
    private let restrictions = FoodRestrictions(avoid: [], allergies: [], diets: [])

    private func slot(calories: Int = 600, meal: Meal = .lunch) -> PlannedMealSlot {
        PlannedMealSlot(date: Date(timeIntervalSince1970: 1795957200), meal: meal,
                        occurrenceKey: FoodOccurrence.key(for: meal), label: meal.label,
                        minutesOfDay: meal.typicalMinutesOfDay, role: nil, calories: calories,
                        proteinGrams: calories > 0 ? 40 : 0, carbGrams: calories > 0 ? 60 : 0,
                        fatGrams: calories > 0 ? 20 : 0, remainingCalories: calories,
                        isWorkDay: false, isPast: false, minutesBeforeSession: nil)
    }

    private func recipe(_ name: String, calories: Int?, ingredients: [String]) -> String {
        let items = ingredients.map { ["name": $0, "category": "other"] }
        var value: [String: Any] = ["key": "r1", "name": name, "servings": 1,
                                    "ingredients": items, "steps": ["Prepare and serve."],
                                    "activeMinutes": 5, "makeFresh": true]
        if let calories { value["nutrition"] = ["calories": calories, "protein": 20] }
        return String(data: try! JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
    }

    private var lunch: String { recipe("Chicken rice bowl", calories: 600, ingredients: ["chicken", "rice", "broccoli", "water"]) }
    private var water: String { recipe("Plain Tap Water", calories: 0, ingredients: ["water"]) }
    private func response(_ recipes: [String]) -> String { "{\"recipes\":[\(recipes.joined(separator: ","))]}" }

    private func cook(_ client: FoodAIClient, slot: PlannedMealSlot? = nil) async throws -> [DraftRecipe] {
        try await MealPlannerAI(client: client).cookIdeas(for: slot ?? self.slot(), count: 3,
            maxMinutes: nil, noMicrowave: false, restrictions: restrictions, stores: [], avoid: [],
            taste: TasteProfile(ratings: []))
    }

    func testCookRejectsScreenshotRecipesAtZeroAndNormalTargets() async throws {
        let reply = response([water,
            recipe("Zero-Calorie Ice Cubes", calories: 0, ingredients: ["water"]),
            recipe("Steamed Water Vapor", calories: 0, ingredients: ["water"])])
        for calories in [0, 600] {
            let client = RecommendationStub([reply, reply])
            do {
                _ = try await cook(client, slot: slot(calories: calories))
                XCTFail("Water and ice must never be returned as lunch")
            } catch FoodAIError.nothingFits { }
            let calls = await client.prompts
            XCTAssertEqual(calls.count, 2, "Only one repair attempt")
        }
    }

    func testCookRetriesInvalidReplyAndReturnsRealFood() async throws {
        let client = RecommendationStub([response([water]), response([lunch])])
        let ideas = try await cook(client, slot: slot(calories: 0))
        XCTAssertEqual(ideas.map(\.name), ["Chicken rice bowl"])
        let prompts = await client.prompts
        XCTAssertTrue(prompts[0].contains("light but complete meal"))
        XCTAssertFalse(prompts[0].contains("target: about 0 calories"))
        XCTAssertEqual(prompts.count, 2)
    }

    func testCookDropsMissingNegativeTinyAndFabricatedNutrition() async throws {
        let client = RecommendationStub([response([
            recipe("Unknown soup", calories: nil, ingredients: ["beans"]),
            recipe("Negative soup", calories: -50, ingredients: ["beans"]),
            recipe("One lettuce leaf", calories: 1, ingredients: ["lettuce"]),
            recipe("Magic water", calories: 600, ingredients: ["water", "salt"]),
            lunch])])
        let ideas = try await cook(client)
        XCTAssertEqual(ideas.map(\.name), ["Chicken rice bowl"])
    }

    func testSmallSnackIsAllowedAndWaterInFoodIsAllowed() async throws {
        let snack = recipe("Yogurt and berries", calories: 150, ingredients: ["yogurt", "berries"])
        let ideas = try await cook(RecommendationStub([response([snack])]), slot: slot(calories: 0, meal: .afternoonSnack))
        XCTAssertEqual(ideas.first?.perPortion.calories, 150)
        XCTAssertTrue(FoodRecommendationPolicy.accepts(name: "Protein smoothie", calories: 300,
            label: "Breakfast", ingredients: ["milk", "protein powder", "ice"]))
        XCTAssertTrue(FoodRecommendationPolicy.accepts(name: "Watercress soup", calories: 350,
            label: "Lunch", ingredients: ["watercress", "potato", "water"]))
        XCTAssertFalse(FoodRecommendationPolicy.accepts(name: "Plain Tap Water", calories: 500, label: "Lunch"))
    }

    func testBuyFiltersInvalidOptionsAndRetriesWhenNecessary() async throws {
        let bad = """
        {"meals":[{"name":"Bottled water","calories":0},{"name":"Salt water","calories":500,"items":["250 ml water","salt"]}]}
        """
        let good = """
        {"meals":[{"name":"One lettuce leaf","calories":1},{"name":"Chicken salad sandwich","calories":450,"protein":30,"items":["chicken","bread","salad"]}]}
        """
        let client = RecommendationStub([bad, good])
        let options = try await MealPlannerAI(client: client).storeMeals(for: slot(calories: 0), stores: [],
            restrictions: restrictions, count: 3, avoid: [])
        XCTAssertEqual(options.map(\.name), ["Chicken salad sandwich"])
        let calls = await client.prompts
        XCTAssertEqual(calls.count, 2)
    }

    func testRestaurantsFilterWaterWithoutLosingVerifiedFood() async throws {
        let reply = """
        {"suggestions":[
          {"name":"Plain Tap Water","restaurant":"Cafe","food":{"calories":0}},
          {"name":"Zero-Calorie Ice Cubes","restaurant":"Cafe","food":{"calories":500}},
          {"name":"Rice bowl","restaurant":"Cafe","food":{"calories":550,"protein_g":30},"basis":"published","menu_url":"https://example.com/menu"}
        ]}
        """
        let client = RecommendationStub([reply])
        let ideas = try await AIFoodEstimator.suggestMeals(meal: "lunch", remainingCalories: 0,
            remainingProtein: 0, eatenToday: [], nearby: "Test area", client: client)
        XCTAssertEqual(ideas.map(\.name), ["Rice bowl"])
        XCTAssertTrue(ideas[0].publishedNutrition)
        let grounded = await client.grounded
        XCTAssertEqual(grounded, [true])
        let prompts = await client.prompts
        XCTAssertTrue(prompts[0].contains("light but complete meal"))
        XCTAssertFalse(prompts[0].contains("every option must fit inside"))
    }

    func testMultiMealPlanBlocksInvalidRecipesAfterRepair() async throws {
        let reply = "{\"recipes\":[\(water)],\"schedule\":[{\"slot\":0,\"recipe\":\"r1\"}]}"
        let request = PlanRequest(slots: [slot(calories: 0)], cookTimes: [.lunch: 1], restrictions: restrictions,
                                  prefs: FoodPlanningPreferences(), stores: [], mode: .generalHealth)
        let client = RecommendationStub([reply, reply])
        let draft = try await MealPlannerAI(client: client).makePlan(request)
        XCTAssertTrue(draft.placements.isEmpty)
        XCTAssertTrue(draft.recipes.isEmpty, "Invalid recipes must not remain in the review UI")
        XCTAssertEqual(draft.unfilled, [request.slots[0].id])
        XCTAssertTrue(draft.issues.contains { $0.severity == .blocking })
        let prompts = await client.prompts
        XCTAssertFalse(prompts[0].contains("about 0 kcal"))
    }

    func testSavedZeroCalorieRecipeCannotFillAPlan() async throws {
        let reply = "{\"schedule\":[{\"slot\":0,\"recipe\":\"s1\"}]}"
        var request = PlanRequest(slots: [slot()], cookTimes: [.lunch: 1], restrictions: restrictions,
                                  prefs: FoodPlanningPreferences(), stores: [], mode: .generalHealth)
        request.saved = [.init(uid: "water", name: "Plain Tap Water", calories: 0, protein: 0, packable: true, freezes: true)]
        let draft = try await MealPlannerAI(client: RecommendationStub([reply, reply])).makePlan(request)
        XCTAssertTrue(draft.placements.isEmpty)
        XCTAssertEqual(draft.unfilled.count, 1)
    }

    func testCatalogExpansionRejectsWater() async throws {
        let idea = RecipeIdea(title: "Water", why: "", calories: 0, protein: 0)
        do {
            _ = try await MealPlannerAI(client: RecommendationStub([water])).recipe(from: idea, for: slot(), servings: 1, restrictions: restrictions)
            XCTFail("An invalid catalog recipe must not be offered")
        } catch FoodAIError.nothingFits { }
    }

    func testMissingMacrosAreNotPresentedAsZeroTargets() {
        let brief = AIFoodEstimator.MealBrief(label: "Lunch", calories: 600, carbGrams: 0, proteinGrams: 40,
                                             fatGrams: 0, role: nil, minutesBeforeSession: nil)
        XCTAssertFalse(brief.promptLine.contains("0 g carbs"))
        XCTAssertTrue(brief.promptLine.contains("600 calories"))
        XCTAssertTrue(slot(calories: 0, meal: .afternoonSnack).brief.promptLine.contains("small nourishing snack"))
    }

    @MainActor
    func testFoodLoggingEntryUsesTheRealMealTarget() throws {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 11, minute: 45))!
        let plan = Plan(startDate: date, startingWeight: 170, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 140)
        plan.ensureMealSchedule()
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: date)!,
                                  heightInches: 70, sex: .male, activityLevel: .moderate, mode: .generalHealth)
        let slot = try XCTUnwrap(FoodPlanningContextBuilder.recommendationSlot(on: date, meal: .lunch,
            plan: plan, profile: profile, now: date))
        let expected = try XCTUnwrap(FoodPlanningContextBuilder.mealTargets(on: date, plan: plan, profile: profile, now: date)
            .first { $0.target.meal == .lunch })
        let pick = MealPickTarget(slot: slot)
        XCTAssertEqual(pick.calories, expected.target.calories)
        XCTAssertGreaterThan(pick.calories, 0)
        XCTAssertGreaterThan(pick.slot.carbGrams, 0)
        XCTAssertEqual(pick.slot.brief.proteinGrams, expected.target.proteinGrams)
        XCTAssertEqual(pick.meal, .lunch)
    }
}

private actor RecommendationStub: FoodAIClient {
    private var replies: [String]
    private(set) var prompts: [String] = []
    private(set) var grounded: [Bool] = []
    init(_ replies: [String]) { self.replies = replies }
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        prompts.append(prompt)
        self.grounded.append(grounded)
        guard !replies.isEmpty else { throw FoodAIError.unusable }
        return AIFoodEstimator.RawReply(text: replies.removeFirst(), sources: [], grounded: grounded)
    }
}
