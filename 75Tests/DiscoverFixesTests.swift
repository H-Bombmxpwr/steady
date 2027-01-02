import SwiftData
import XCTest
@testable import _5

/// What was wrong with Discover and the blood-work switch before the new
/// Discover was built.
@MainActor
final class DiscoverFixesTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext!
    private var plan: Plan!
    private let anyone = FoodRestrictions(avoid: [], allergies: [], diets: [])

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
    }

    // MARK: Hiding a dish

    func testNotForMeHidesThatDishOnly() {
        plan.hideDish("Chili")
        func taste() -> TasteProfile { TasteProfile(ratings: [], rejectedIdeas: plan.foodPlanning.rejectedIdeas) }
        XCTAssertTrue(taste().rejects("chili!"))
        XCTAssertFalse(taste().rejects("White Bean Turkey Chili"))
        plan.hideDish("Chili")
        XCTAssertEqual(plan.foodPlanning.rejectedIdeas, ["Chili"], "hiding it twice lists it once")
        plan.showDish("Chili")
        XCTAssertFalse(taste().rejects("Chili"))
        XCTAssertFalse(TasteProfile(ratings: [], rejectedIdeas: ["!!"]).rejects("🍜"), "no letters isn't a match")

        // "Not again" after cooking it stays as broad as it was.
        let cooked = TasteProfile(ratings: [RecipeRating(recipeUID: nil, recipeName: "Turkey Chili", verdict: .notAgain)])
        XCTAssertTrue(cooked.rejects("Healthy Turkey Chili"))
    }

    // MARK: Dates

    func testFeedDatesAreRead() throws {
        let rss = #"<rss><channel><pubDate>Mon, 01 Jan 2001 00:00:00 +0000</pubDate><item><title>Chili</title><link>https://x.com/a</link><pubDate>Fri, 01 Jan 2027 15:55:00 +0000</pubDate></item><item><title>Soup</title><link>https://x.com/b</link></item></channel></rss>"#
        let items = FeedParser.items(from: Data(rss.utf8))
        let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T15:55:00Z"))
        XCTAssertEqual(items.map(\.published), [expected, nil])

        let atom = #"<feed><entry><title>Bowl</title><link href="https://x.com/c"/><updated>2027-01-01T20:00:00Z</updated><published>2027-01-01T07:55:00.000-08:00</published></entry><entry><title>Stew</title><link href="https://x.com/d"/><updated>2027-01-01T15:55:00Z</updated></entry></feed>"#
        XCTAssertEqual(FeedParser.items(from: Data(atom.utf8)).map(\.published), [expected, expected])
    }

    func testNewThisWeekIsOnlySaidWhenItIs() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-15T12:00:00Z"))
        XCTAssertEqual(FeedEntry.signal(published: now.addingTimeInterval(-2 * 86_400), now: now), "New this week")
        XCTAssertEqual(FeedEntry.signal(published: now.addingTimeInterval(-10 * 86_400), now: now)?.hasPrefix("Published"), true)
        XCTAssertEqual(FeedEntry.signal(published: now.addingTimeInterval(-60 * 86_400), now: now)?.contains("2026"), true)
        XCTAssertNil(FeedEntry.signal(published: nil, now: now))
        XCTAssertNil(FeedEntry.signal(published: now.addingTimeInterval(5 * 86_400), now: now), "a date in the future is a mistake")

        // A saved list ages: the same dish isn't new a fortnight later.
        let idea = RecipeIdea(title: "Chili", why: "Freezes well.", sourceName: "X", publishedAt: now)
        XCTAssertEqual(idea.reason(now: now.addingTimeInterval(86_400)), "New this week on X. Freezes well.")
        XCTAssertFalse(idea.reason(now: now.addingTimeInterval(14 * 86_400)).contains("New this week"))
        XCTAssertEqual(RecipeIdea(title: "Chili", why: "New this week on X. Freezes well.").reason(now: now), "From X. Freezes well.")
    }

    // MARK: Lab-aware coaching

    func testIronAdviceFollowsTheSwitch() {
        let labs = LabResult(date: Date())
        labs.ferritin = 12
        plan.labs.append(labs)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!,
                                  heightInches: 66, sex: .female, activityLevel: .moderate)
        let day = DayLog(date: Date())
        let noon = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: Date())!
        func build() -> MealPlanEngine.DayPlan {
            MealPlanEngine.plan(for: day.date, day: day, plan: plan, profile: profile,
                                targets: CalorieEngine.targets(profile: profile, plan: plan, on: day.date), now: noon)
        }
        let before = UserDefaults.standard.object(forKey: LabCoaching.key)
        defer { UserDefaults.standard.set(before, forKey: LabCoaching.key) }

        UserDefaults.standard.set(true, forKey: LabCoaching.key)
        let on = build()
        XCTAssertEqual(on.iron?.status, .depleted)
        XCTAssertTrue(on.meals.contains { $0.isIronFocus })

        UserDefaults.standard.set(false, forKey: LabCoaching.key)
        let off = build()
        XCTAssertNil(off.iron)
        XCTAssertFalse(off.meals.contains { $0.isIronFocus })
        UserDefaults.standard.removeObject(forKey: LabCoaching.key)
        XCTAssertNil(build().iron, "off until someone turns it on")
    }

    // MARK: Google's search suggestions

    func testSearchSuggestionsComeThrough() async throws {
        let reply = ##"{"candidates":[{"content":{"parts":[{"text":"{}"}]},"groundingMetadata":{"searchEntryPoint":{"renderedContent":"<div>poke near me</div>"}}}]}"##
        XCTAssertEqual(AIFoodEstimator.searchSuggestions(in: Data(reply.utf8)), "<div>poke near me</div>")
        XCTAssertNil(AIFoodEstimator.searchSuggestions(in: Data(#"{"candidates":[{"content":{"parts":[{"text":"{}"}]}}]}"#.utf8)))

        let found = #"{"suggestions":[{"name":"Poke bowl","restaurant":"Pono, Ballard","food":{"calories":560,"protein_g":38,"carbs_g":60,"fat_g":16}}]}"#
        let ideas = try await AIFoodEstimator.suggestMeals(meal: "lunch", remainingCalories: 700, remainingProtein: 40, eatenToday: [],
                                                           nearby: "Ballard", client: Replies([found], suggestions: "<div>poke</div>"))
        XCTAssertEqual(ideas.first?.searchSuggestions, "<div>poke</div>")
        XCTAssertTrue(SearchSuggestionsView.page("<div>poke</div>").contains("<div>poke</div>"))
    }

    // MARK: Saving

    private func page(_ nutrition: String, steps: String = #"[{"@type":"HowToStep","text":"Brown the turkey."},{"@type":"HowToStep","text":"Simmer."}]"#,
                      yield: String = #"["4","4 servings"]"#) -> Data {
        Data(#"<meta property="og:image" content="https://x.com/p.jpg"><script type="application/ld+json">{"@type":"Recipe","name":"Turkey Chili","recipeYield":\#(yield),"recipeIngredient":["1 lb ground turkey","1 can black beans"],"recipeInstructions":\#(steps),"totalTime":"PT45M","nutrition":\#(nutrition)}</script>"#.utf8)
    }
    private let whole = #"{"calories":"410 kcal","proteinContent":"32 g","carbohydrateContent":"40 g","fatContent":"12 g","saturatedFatContent":"3.5 g","fiberContent":"9 g","sugarContent":"6 g","sodiumContent":"1,050 mg","cholesterolContent":"80 mg"}"#
    private let idea = RecipeIdea(title: "Turkey Chili", why: "", sourceName: "X", sourceURL: "https://x.com/chili", crockPot: true)

    func testPageNutritionIsReadInTheRightUnits() throws {
        let found = try XCTUnwrap(RecipePage.extract(from: String(decoding: page(whole), as: UTF8.self)))
        XCTAssertEqual(found.sodium, 1050)
        XCTAssertEqual(found.saturatedFat, 3.5)
        XCTAssertEqual(found.fiber, 9)
        XCTAssertEqual(found.perPortion?.partial, false)
        let grams = try XCTUnwrap(RecipePage.extract(from: String(decoding: page(#"{"calories":410,"sodiumContent":"1.05 g","fiberContent":"900 mg"}"#), as: UTF8.self)))
        XCTAssertEqual(grams.sodium ?? 0, 1050, accuracy: 0.01)
        XCTAssertEqual(grams.fiber ?? 0, 0.9, accuracy: 0.001)
        XCTAssertNil(grams.saturatedFat, "not stated isn't zero")
        XCTAssertEqual(grams.perPortion?.partial, true)
        XCTAssertFalse(grams.isComplete, "no protein")
    }

    func testAWholeRecipeIsSavedWithoutAI() async throws {
        let ai = Replies([])
        let data = page(whole)
        let meal = try await RecipeSaver(client: ai, fetch: { _ in data }).save(idea, plan: plan, in: context)
        let asked = await ai.asked
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(meal.servings, 4)
        XCTAssertEqual(meal.caloriesPerServing, 410)
        XCTAssertEqual(meal.proteinPerServing, 32)
        XCTAssertEqual(meal.factsPerServing.sodiumMg, 1050, accuracy: 1)
        XCTAssertFalse(meal.partialNutrition)
        XCTAssertEqual(meal.ingredients.count, 2)
        XCTAssertEqual(meal.steps, ["Brown the turkey.", "Simmer."])
        XCTAssertEqual(meal.origin, .imported)
        XCTAssertEqual(meal.sourceURL, "https://x.com/chili")
        XCTAssertEqual(meal.imageURL, "https://x.com/p.jpg")
        XCTAssertTrue(meal.crockPot)
        XCTAssertTrue(meal.inLibrary)
        XCTAssertEqual(meal.books, ["Web recipes"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavedMeal>()), 1)
    }

    func testAIWritesUpWhatAPageLeavesOut() async throws {
        let written = #"{"name":"Turkey Chili","servings":4,"ingredients":[{"name":"ground turkey","quantity":450,"unit":"g","category":"protein"}],"steps":["Cook it."],"nutrition":{"calories":420,"protein":33,"carbs":30,"fat":12,"fiber":8}}"#
        let ai = Replies([written])
        let data = page(whole, steps: "[]")
        let meal = try await RecipeSaver(client: ai, fetch: { _ in data }).recipe(from: idea, restrictions: anyone)
        let asked = await ai.asked
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(meal.origin, .adapted)
        XCTAssertEqual(meal.caloriesPerServing, 420)

        // No AI to ask: only its protein is missing, so it's kept and marked.
        let short = page(#"{"calories":"410"}"#)
        let kept = try await RecipeSaver(client: Replies([]), fetch: { _ in short }).recipe(from: idea, restrictions: anyone)
        XCTAssertEqual(kept.caloriesPerServing, 410)
        XCTAssertTrue(kept.partialNutrition)
        // Nothing to go on is an error, not an empty recipe.
        do {
            _ = try await RecipeSaver(client: Replies([]), fetch: { _ in throw URLError(.timedOut) }).recipe(from: idea, restrictions: anyone)
            XCTFail("should have thrown")
        } catch {}
    }

    func testSavingStillChecksRestrictionsAndKind() async throws {
        let data = page(whole)
        let saver = RecipeSaver(client: Replies([]), fetch: { _ in data })
        do {
            _ = try await saver.recipe(from: idea, restrictions: FoodRestrictions(avoid: [], allergies: [], diets: ["Vegetarian"]))
            XCTFail("turkey isn't vegetarian")
        } catch { XCTAssertTrue(error is MealPlannerAI.RestrictionError) }

        var item = DiscoverItem(id: "a", kind: .recipe, title: "Turkey Chili", source: "X", platform: "site", url: "https://x.com/chili",
                                nutrition: .init(calories: 409.6, protein: 32))
        XCTAssertEqual(RecipeIdea(item).calories, 410)
        let meal = try await saver.recipe(from: item, restrictions: anyone)
        XCTAssertEqual(meal.name, "Turkey Chili")
        item.kind = .video
        do {
            _ = try await saver.recipe(from: item, restrictions: anyone)
            XCTFail("a video's title isn't its recipe")
        } catch { XCTAssertEqual(error as? RecipeSaver.Problem, .notARecipePage) }
    }
}

private actor Replies: FoodAIClient {
    private var replies: [String]
    private let suggestions: String?
    private(set) var asked = 0
    init(_ replies: [String], suggestions: String? = nil) { self.replies = replies; self.suggestions = suggestions }
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        asked += 1
        guard !replies.isEmpty else { throw FoodAIError.unusable }
        return .init(text: replies.removeFirst(), sources: [], grounded: grounded, searchSuggestions: suggestions)
    }
}
