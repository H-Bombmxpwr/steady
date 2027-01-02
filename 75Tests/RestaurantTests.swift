import SwiftData
import XCTest
@testable import _5

@MainActor
final class RestaurantTests: XCTestCase {
    private let anything = FoodRestrictions(avoid: [], allergies: [], diets: [])
    private let lunch = AIFoodEstimator.MealBrief(label: "Lunch", calories: 600, carbGrams: 60, proteinGrams: 45, fatGrams: 20,
                                                  role: nil, minutesBeforeSession: nil)

    private func dish(_ name: String, kind: String = "fits", calories: Int = 550, basis: String = "published", url: String = "https://example.com/menu") -> String {
        #"{"kind":"\#(kind)","name":"\#(name)","order":"Dressing on the side","why":"Filling","assumed":"the usual size","basis":"\#(basis)","menu_url":"\#(url)","food":{"portion_grams":400,"calories":\#(calories),"protein_g":42,"carbs_g":50,"fat_g":18}}"#
    }
    private func answer(_ dishes: String...) -> String { #"Here: {"found":true,"dishes":[\#(dishes.joined(separator: ","))]}"# }

    // MARK: Names

    func testAChainIsTheSameHoweverItsWritten() {
        for (chain, others) in [
            "Chick-fil-A": ["chick fil a", "Chick‑fil‑A", "CHICKFILA", "Chick-fil-A Restaurant"],
            "McDonald's": ["McDonalds", "mcdonald’s", "MCDONALD'S"],
            "Chipotle": ["Chipotle Mexican Grill"], "Dunkin'": ["Dunkin Donuts", "dunkin’"],
            "Starbucks": ["Starbucks Coffee", "Starbucks Coffee Company"], "KFC": ["Kentucky Fried Chicken"],
            "Noodles & Company": ["Noodles and Company", "Noodles & Co."], "Sonic": ["SONIC Drive-In"],
            "Jersey Mike's": ["Jersey Mike's Subs"], "P.F. Chang's": ["PF Changs"], "Carl's Jr.": ["Carls Jr"]
        ] {
            let place = Restaurant(name: chain)
            for other in others {
                XCTAssertTrue(place.isSame(chain: other), "\(chain) / \(other)")
                XCTAssertEqual(RestaurantNames.knownChain(other), chain)
            }
        }
        XCTAssertFalse(Restaurant(name: "Jack in the Box").isSame(chain: "Jack's"))
        XCTAssertFalse(Restaurant(name: "Burger King").isSame(chain: "Burger"))
        XCTAssertFalse(Restaurant(name: "Jack's", area: "Peoria", isChain: false).isSame(chain: "Jack's"), "a local place isn't the chain of that name")
        XCTAssertEqual(Set(RestaurantNames.commonChains.map(RestaurantNames.key)).count, RestaurantNames.commonChains.count)
    }

    func testAPlaceIsReadAsAChainOrALocalOne() {
        XCTAssertEqual(Restaurant.named("chipotle mexican grill", address: "1 Main St", area: "Peoria, IL"), Restaurant(name: "Chipotle"))
        let local = Restaurant.named(" Joe's Diner ", address: "2 Main St", area: "Peoria, IL")
        XCTAssertEqual(local, Restaurant(name: "Joe's Diner", address: "2 Main St", area: "Peoria, IL", isChain: false))
        XCTAssertNil(Restaurant.named("  "))
        XCTAssertNil(Restaurant.named("--"))
    }

    func testTheListHasNoDoubles() {
        var prefs = DiscoverPreferences()
        XCTAssertTrue(prefs.add(Restaurant(name: "McDonald's")))
        XCTAssertFalse(prefs.add(Restaurant(name: "mcdonalds")))
        prefs.add(Restaurant(name: "Joe's", area: "Peoria", isChain: false))
        XCTAssertTrue(prefs.add(Restaurant(name: "Joe's", area: "Pekin", isChain: false)))
        prefs.setMuted(true, prefs.restaurants[0].id)
        XCTAssertTrue(prefs.restaurants[0].isMuted)
        prefs.replace(prefs.restaurants[1].id, with: Restaurant(name: "MCDONALDS"))
        XCTAssertEqual(prefs.restaurants.filter { $0.isSame(chain: "McDonald's") }.count, 1)
        prefs.remove(prefs.restaurants[0].id)
        XCTAssertEqual(prefs.restaurants.count, 1)
    }

    func testNamingAPlaceInADescription() {
        XCTAssertEqual(RestaurantNames.adding("Chipotle", to: ""), "Chipotle ")
        XCTAssertEqual(RestaurantNames.adding("Chipotle", to: "a burrito bowl "), "a burrito bowl from Chipotle")
        XCTAssertEqual(RestaurantNames.adding("Chipotle", to: "chipotle bowl"), "chipotle bowl")
    }

    // MARK: Lookups

    func testANewItemComesWithALighterOrder() async throws {
        let client = MenuStub(answer(dish("Lighter wrap", kind: "lighter", basis: "estimated"), dish("New wrap", kind: "as_sold", calories: 900), dish("Odd", kind: "other")))
        let item = DiscoverItem(id: "1", kind: .restaurant, title: "Chipotle has a New Wrap", source: "Brand Eating", platform: "news",
                                url: "https://example.com", chain: "Chipotle")
        let found = try await RestaurantMenus.order(for: item, brief: lunch, restrictions: anything, client: client)
        XCTAssertEqual(found.options.map(\.kind), [.asSold, .lighter])
        XCTAssertEqual(found.options.map(\.meal.publishedNutrition), [true, false])
        let asked = await client.asked
        XCTAssertTrue(asked[0].grounded)
        XCTAssertTrue(asked[0].prompt.contains("Chipotle has a New Wrap"))
    }

    func testAMenuThatCantBeCheckedIsNotShown() async {
        let place = Restaurant(name: "Joe's Diner", area: "Peoria, IL", isChain: false)
        func problem(_ reply: String, _ limits: FoodRestrictions) async -> RestaurantMenus.Problem? {
            do { _ = try await RestaurantMenus.menu(of: place, brief: lunch, restrictions: limits, client: MenuStub(reply)); return nil }
            catch { return error as? RestaurantMenus.Problem }
        }
        let missing = await problem(#"{"found": false}"#, anything)
        XCTAssertEqual(missing, .menuNotFound("Joe's Diner"))
        let unsourced = await problem(answer(dish("Turkey plate", url: "")), anything)
        XCTAssertEqual(unsourced, .menuNotFound("Joe's Diner"), "a dish with no page behind it is a guess")
        let allergic = await problem(answer(dish("Shrimp bowl")), FoodRestrictions(avoid: [], allergies: ["Shellfish"], diets: []))
        XCTAssertEqual(allergic, .nothingFits("Joe's Diner"))
        let sourced = await problem(answer(dish("Turkey plate")), anything)
        XCTAssertNil(sourced)
    }

    func testTheQuestionNamesThePlaceAndNothingMedical() async throws {
        let client = MenuStub(answer(dish("Turkey plate")))
        _ = try await RestaurantMenus.menu(of: Restaurant(name: "Joe's Diner", address: "2 Main St", area: "Peoria, IL", isChain: false),
                                           brief: lunch, restrictions: anything, client: client)
        let prompt = await client.asked[0].prompt
        XCTAssertTrue(prompt.contains("Joe's Diner in Peoria, IL"))
        XCTAssertFalse(prompt.contains("2 Main St"))
        for word in ["LDL", "ferritin", "A1C", "blood"] { XCTAssertFalse(prompt.contains(word), word) }
    }

    // MARK: Plan and backup

    private func container() throws -> ModelContainer {
        let schema = Schema(PersistenceController.models)
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    func testAnOrderGoesOnThePlanAsEatingOut() async throws {
        let box = try container(), context = ModelContext(box)
        let plan = Plan(startDate: Date(), startingWeight: 170, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 140)
        context.insert(plan)
        let found = try await RestaurantMenus.menu(of: Restaurant(name: "Chipotle"), brief: lunch, restrictions: anything, client: MenuStub(answer(dish("Chicken bowl"))))
        let store = FoodPlanningStore(context: context, plan: plan)
        let made = try store.assign(found.options[0].choice, date: Date(), meal: .lunch, occurrenceKey: FoodOccurrence.key(for: .lunch), label: "Lunch")
        XCTAssertEqual(made.source, .eatOut)
        XCTAssertEqual(made.restaurant, "Chipotle")
        XCTAssertEqual(made.orderNote, "Dressing on the side")
        XCTAssertEqual(made.perServing.calories, 550)
        XCTAssertTrue(store.sessions().isEmpty)
    }

    func testRestaurantsAreInABackup() throws {
        let box = try container(), context = ModelContext(box)
        func plan(_ places: [Restaurant]) -> Plan {
            let plan = Plan(startDate: Date(), startingWeight: 170, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 140)
            context.insert(plan)
            plan.updateFoodPlanning { $0.discover.restaurants = places }
            return plan
        }
        let joes = Restaurant(name: "Joe's Diner", address: "2 Main St", area: "Peoria, IL", isChain: false, isMuted: true)
        let old = plan([Restaurant(name: "Chipotle"), joes])
        let data = try JSONEncoder().encode(FoodBackup.export(plan: old, context: context))
        let backup = try JSONDecoder().decode(FoodBackup.self, from: data)
        let fresh = plan([])
        _ = try backup.restore(into: fresh, context: context)
        XCTAssertEqual(fresh.foodPlanning.discover.restaurants, [Restaurant(name: "Chipotle"), joes])
        // Someone who already has a list keeps it, and gains what's missing.
        let mine = plan([Restaurant(name: "chipotle"), Restaurant(name: "Subway")])
        _ = try backup.restore(into: mine, context: context)
        XCTAssertEqual(mine.foodPlanning.discover.restaurants.map(\.name), ["chipotle", "Subway", "Joe's Diner"])
    }
}

private actor MenuStub: FoodAIClient {
    private let reply: String
    private(set) var asked: [(prompt: String, grounded: Bool)] = []
    init(_ reply: String) { self.reply = reply }
    func generate(_ prompt: String, grounded: Bool, temperature: Double, interactive: Bool) async throws -> AIFoodEstimator.RawReply {
        asked.append((prompt, grounded))
        return AIFoodEstimator.RawReply(text: reply, sources: [], grounded: grounded)
    }

    func testNicknamesAreTheSameChain() throws {
        for (typed, chain) in [("BWW", "Buffalo Wild Wings"), ("DQ", "Dairy Queen"), ("Outback", "Outback Steakhouse"), ("CPK", "California Pizza Kitchen"), ("Church's Chicken", "Church's Texas Chicken")] {
            XCTAssertTrue(try XCTUnwrap(Restaurant.named(typed)).isSame(chain: chain), typed)
        }
    }

    func testAMutedPlaceShowsNothingNew() throws {
        var place = try XCTUnwrap(Restaurant.named("Chipotle Mexican Grill"))
        let item = DiscoverItem(id: "r", kind: .restaurant, title: "New bowl", source: "QSR", platform: "site", url: "https://x.test/", chain: "Chipotle")
        XCTAssertTrue(DiscoverRanker.isAllowed(item, for: DiscoverContext(restaurants: [place])))
        place.isMuted = true
        XCTAssertFalse(DiscoverRanker.isAllowed(item, for: DiscoverContext(restaurants: [place])))
    }
}
