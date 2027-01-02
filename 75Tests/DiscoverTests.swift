import SwiftData
import XCTest
@testable import _5

/// What Discover hides, how it orders the rest, and what it says to the server.
final class DiscoverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, _ title: String = "Bowl", kind: DiscoverItem.Kind = .recipe, source: String? = nil, platform: String? = nil,
                      ingredients: [String]? = ["1 cup rice", "2 cups peas"], calories: Double? = nil, protein: Double? = nil,
                      configure: (inout DiscoverItem) -> Void = { _ in }) -> DiscoverItem {
        var item = DiscoverItem(id: id, kind: kind, title: title, source: source ?? "Site \(id)", platform: platform ?? "p\(id)", url: "https://x.com/\(id)")
        item.ingredients = ingredients
        item.nutrition = .init(calories: calories, protein: protein)
        configure(&item)
        return item
    }

    private func feed(_ items: [DiscoverItem]) -> DiscoverFeed { DiscoverFeed(generatedAt: now, items: items) }

    private func ids(_ items: [DiscoverItem], _ context: DiscoverContext, _ filter: DiscoverFilter = .forYou, search: String = "") -> [String] {
        DiscoverRanker.cards(from: feed(items), for: context, filter: filter, search: search).map(\.id)
    }

    private func context(_ change: (inout DiscoverContext) -> Void = { _ in }) -> DiscoverContext {
        var c = DiscoverContext()
        c.now = now
        change(&c)
        return c
    }

    private func slot(_ calories: Int = 600, protein: Int = 0, role: String? = nil, remaining: Int? = nil, date: Date? = nil) -> PlannedMealSlot {
        PlannedMealSlot(date: Calendar.current.startOfDay(for: date ?? now), meal: .dinner, occurrenceKey: "slot-dinner", label: "Dinner", minutesOfDay: 1_110,
                        role: role, calories: calories, proteinGrams: protein, carbGrams: 0, fatGrams: 0, remainingCalories: remaining ?? calories,
                        isWorkDay: false, isPast: false, minutesBeforeSession: nil)
    }

    private func card(_ item: DiscoverItem, _ context: DiscoverContext) -> DiscoverCard? {
        DiscoverRanker.cards(from: feed([item]), for: context).first
    }

    // MARK: Hidden

    func testAllergiesDietsAndNeverSuggestAreHidden() {
        let shrimp = item("a", "Garlic Shrimp", ingredients: ["1 lb shrimp"])
        let hidden = item("b", "Pad Thai", ingredients: ["rice noodles", "2 tbsp peanut butter"])
        let mushroom = item("c", "Creamy Mushrooms")
        let fine = item("d")
        let all = [shrimp, hidden, mushroom, fine]
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: [], allergies: ["Shellfish", "Peanuts"], diets: []) }).sorted(), ["c", "d"])
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: [], allergies: [], diets: ["Vegan"]) }).sorted(), ["b", "c", "d"])
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: ["mushroom"], allergies: [], diets: []) }).sorted(), ["a", "b", "d"])
    }

    func testUnknownIngredientsAreHiddenOnlyWithAnAllergyOrDiet() {
        let none = item("none", ingredients: nil)
        let partial = item("partial") { $0.partialIngredients = true }
        let known = item("known")
        let all = [none, partial, known]
        XCTAssertEqual(ids(all, context()).count, 3)
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: ["olives"], allergies: [], diets: []) }).count, 3)
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: [], allergies: ["Nuts"], diets: []) }), ["known"])
        XCTAssertEqual(ids(all, context { $0.restrictions = .init(avoid: [], allergies: [], diets: ["Vegetarian"]) }), ["known"])
    }

    func testRejectedAndExpiredAreHidden() {
        let c = context { $0.taste = TasteProfile(ratings: [RecipeRating(recipeName: "Tuna Bake", verdict: .notAgain)], rejectedIdeas: ["Kale Soup"]) }
        let old = item("old") { $0.expiresAt = self.now.addingTimeInterval(-1) }
        let soon = item("soon") { $0.expiresAt = self.now.addingTimeInterval(60) }
        XCTAssertEqual(ids([item("a", "Kale Soup"), item("b", "Tuna Bake"), old, soon], c), ["soon"])
    }

    func testOnlyYourRestaurants() {
        func new(_ id: String, _ chain: String) -> DiscoverItem { item(id, "New Bowl", kind: .restaurant, ingredients: nil) { $0.chain = chain } }
        let c = context {
            $0.restaurants = [Restaurant(name: "Chipotle Mexican Grill"), Restaurant(name: "Wendy’s"), Restaurant(name: "Subway", isMuted: true)]
        }
        let all = [new("a", "Chipotle"), new("b", "Wendys"), new("c", "Subway"), new("d", "Taco Bell")]
        XCTAssertEqual(ids(all, c).sorted(), ["a", "b"])
        XCTAssertEqual(ids(all, context()), [])
        XCTAssertEqual(card(all[0], c)?.reasons.first, "New at Chipotle")
        // An allergy can't be checked there, so it says so rather than hiding it.
        var allergic = c
        allergic.restrictions = .init(avoid: [], allergies: ["Nuts"], diets: [])
        XCTAssertEqual(card(all[0], allergic)?.reasons.first, "Check ingredients")
        XCTAssertNil(card(item("e", "Peanut Chicken", kind: .restaurant, ingredients: nil) { $0.chain = "Chipotle" }, allergic))
    }

    // MARK: Video sound

    @MainActor func testTappingPlayHasSoundUntilItsTurnedOff() {
        let playback = DiscoverPlayback()
        playback.show("a", true)
        XCTAssertEqual(playback.active, "a")
        XCTAssertFalse(playback.isLoud("a"), "starting by itself follows the setting")
        playback.play("a")
        XCTAssertTrue(playback.isLoud("a"))
        playback.hush()
        XCTAssertFalse(playback.isLoud("a"))
        XCTAssertEqual(playback.active, "a", "still playing")
        playback.play("a")
        playback.show("a", false)
        XCTAssertFalse(playback.isLoud("a"), "scrolled away")
    }

    // MARK: Fit and reasons

    func testFitInWords() {
        let c = context { $0.slot = self.slot(600) }
        XCTAssertEqual(card(item("a", calories: 620), c)?.fit.text, "Fits dinner")
        XCTAssertEqual(card(item("a", calories: 903), c)?.fit.text, "300 cal over dinner")
        XCTAssertEqual(card(item("a", calories: 350), c)?.fit.text, "250 cal under dinner")
        XCTAssertEqual(card(item("a"), c)?.fit.text, "Calories not given")
        XCTAssertEqual(card(item("a", calories: 600), context())?.fit.text, "Fits a typical meal")
        // What's left of the meal, not all of it.
        XCTAssertEqual(card(item("a", calories: 600), context { $0.slot = self.slot(600, remaining: 300) })?.fit.text, "300 cal over dinner")
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        XCTAssertEqual(card(item("a", calories: 600), context { $0.slot = self.slot(date: tomorrow) })?.fit.text, "Fits tomorrow's dinner")
    }

    func testBetterFitsComeFirst() {
        let c = context { $0.slot = self.slot(600, protein: 40) }
        XCTAssertEqual(ids([item("over", calories: 1_000, protein: 50), item("short", calories: 600, protein: 10), item("fits", calories: 600, protein: 45)], c),
                       ["fits", "short", "over"])
        XCTAssertEqual(card(item("short", calories: 600, protein: 10), c)?.reasons, ["30 g short on protein"])
        XCTAssertEqual(card(item("short", calories: 600, protein: 10), c)?.fit.text, "Calories fit dinner", "not a full fit when it's badly short on protein")
        XCTAssertEqual(ids([item("short", calories: 600, protein: 10)], c, .fitsMyDay), [])
        // Protein that isn't given isn't called short.
        XCTAssertEqual(card(item("none", calories: 600), c)?.reasons, [])
    }

    func testTrainingRoles() {
        func meal(_ carbs: Double, _ fat: Double, _ protein: Double) -> DiscoverItem {
            item("a") { $0.nutrition = .init(calories: 500, protein: protein, carbs: carbs, fat: fat, fiber: 3) }
        }
        XCTAssertEqual(card(meal(60, 8, 15), context { $0.slot = self.slot(500, role: "pre-workout") })?.reasons, ["Light before training"])
        XCTAssertEqual(card(meal(60, 30, 15), context { $0.slot = self.slot(500, role: "pre-workout") })?.reasons, [])
        XCTAssertEqual(card(meal(60, 8, 30), context { $0.slot = self.slot(500, role: "recovery") })?.reasons, ["Carbs and protein after training"])
    }

    func testPantryTasteTimeAndFreshness() {
        let chili = item("a", "Chili", ingredients: ["1 lb ground turkey", "2 cans black beans", "1 cup rice", "1 zucchini", "salt to taste"]) {
            $0.minutes = 25
            $0.publishedAt = self.now.addingTimeInterval(-2 * 86_400)
        }
        XCTAssertEqual(chili.groceryKeys.count, 4)
        let keys = Array(chili.groceryKeys).sorted()
        let c = context {
            $0.pantry = Set(keys.prefix(3))
            $0.taste = TasteProfile(ratings: [RecipeRating(recipeName: "Turkey Rice", verdict: .loved, ingredients: ["ground turkey", "zucchini", "rice"])])
        }
        let reasons = card(chili, c)?.reasons ?? []
        XCTAssertTrue(reasons.contains("You have 3 of 4 ingredients"), "\(reasons)")
        XCTAssertTrue(reasons.contains("Like Turkey Rice, which you loved"), "\(reasons)")
        XCTAssertTrue(reasons.contains("Ready in 25 min"))
        XCTAssertTrue(reasons.contains("New this week"))
        // "New this week" is only said when a date says so.
        let old = item("b") { $0.publishedAt = self.now.addingTimeInterval(-9 * 86_400) }
        XCTAssertEqual(card(old, context())?.reasons, [])
        XCTAssertEqual(ids([item("undated"), chili], context()), ["a", "undated"])
    }

    func testSeenSinks() {
        let c = context { $0.seen = ["a": self.now.addingTimeInterval(-3600)] }
        XCTAssertEqual(ids([item("a"), item("b")], c), ["b", "a"])
        XCTAssertEqual(ids([item("a"), item("b")], context()), ["a", "b"])
    }

    func testViewsAreShownButNeverCounted() {
        let popular = item("z", kind: .video) { $0.views = 5_000_000 }, quiet = item("a", kind: .video) { $0.views = 12 }
        XCTAssertEqual(ids([popular, quiet], context()), ["a", "z"])
        XCTAssertEqual(popular.viewsText, "5M views")
        XCTAssertEqual(item("b") { $0.views = 1 }.viewsText, "1 view")
        XCTAssertEqual(card(popular, context())?.reasons, [])
    }

    // MARK: Variety and order

    func testNothingRunsThreeInARow() {
        let chicken: [DiscoverItem] = (0..<4).map { item("c\($0)", "Chicken \($0)") }
        let tofu: [DiscoverItem] = (0..<2).map { item("t\($0)", "Tofu \($0)") }
        let kinds = ids(chicken + tofu, context()).map { $0.first! }
        XCTAssertEqual(kinds.count, 6)
        XCTAssertFalse(zip(kinds, zip(kinds.dropFirst(), kinds.dropFirst(2))).contains { $0 == $1.0 && $0 == $1.1 }, "\(kinds)")

        var one: [DiscoverItem] = (0..<4).map { item("a\($0)", source: "One", platform: "site") }
        one.append(item("b", source: "Two", platform: "youtube"))
        let sources = ids(one, context())
        XCTAssertEqual(sources.firstIndex(of: "b"), 2)
        // Nothing else to show: everything still comes up.
        let salmon: [DiscoverItem] = (0..<5).map { item("s\($0)", "Salmon", source: "One", platform: "site") }
        XCTAssertEqual(ids(salmon, context()).count, 5)
    }

    func testSameInputSameOrder() {
        let items: [DiscoverItem] = (0..<40).map { n in
            let calories = Double(300 + n * 20)
            return item("i\(n)", n % 3 == 0 ? "Chicken" : "Beans", calories: calories)
        }
        let c = context { $0.slot = self.slot(600) }
        XCTAssertEqual(ids(items, c), ids(items.reversed(), c))
    }

    // MARK: Filters and search

    func testFilters() {
        let c = context { $0.slot = self.slot(600); $0.restaurants = [Restaurant(name: "Chipotle")] }
        let all = [item("recipe", calories: 600), item("post", kind: .post, calories: 1_200), item("video", kind: .video),
                   item("menu", kind: .restaurant) { $0.chain = "Chipotle" }, item("slow") { $0.crockPot = true }, item("named", "Slow Cooker Stew")]
        XCTAssertEqual(ids(all, c, .forYou).count, 6)
        XCTAssertEqual(ids(all, c, .videos), ["video"])
        XCTAssertEqual(ids(all, c, .recipes).sorted(), ["named", "post", "recipe", "slow"])
        XCTAssertEqual(ids(all, c, .restaurants), ["menu"])
        XCTAssertEqual(ids(all, c, .slowCooker).sorted(), ["named", "slow"])
        XCTAssertEqual(ids(all, c, .fitsMyDay), ["recipe"])
        XCTAssertEqual(ids(all, c, .bloodWork), [])
    }

    func testSearchLooksAtTitlesSourcesAndIngredients() {
        let all = [item("a", "Turkey Chili", source: "Skinnytaste"), item("b", "Stew", ingredients: ["2 cups lentils"])]
        XCTAssertEqual(ids(all, context(), search: "skinny chili"), ["a"])
        XCTAssertEqual(ids(all, context(), search: "LENTIL"), ["b"])
        XCTAssertEqual(ids(all, context(), search: "  ").count, 2)
    }

    // MARK: Reading the feed

    private let wire = """
    {"version":1,"generatedAt":"2027-01-01T06:00:00Z","items":[
     {"id":"1","kind":"recipe","title":"Chili","source":"S","platform":"site","url":"https://x.com/1","image":"http://x.com/i.jpg","publishedAt":"2026-12-30T10:00:00Z","nutrition":{"calories":410,"fiber":-2,"sodium":1e99}},
     {"id":"2","kind":"hologram","title":"Later","source":"S","platform":"site","url":"https://x.com/2"},
     {"id":"3","kind":"recipe","title":"Plain","source":"S","platform":"site","url":"http://x.com/3"},
     {"id":"4","kind":"recipe","title":"Script","source":"S","platform":"site","url":"javascript:alert(1)"},
     {"id":"5","kind":"recipe","source":"S","platform":"site","url":"https://x.com/5"},
     {"id":"6","kind":"video","title":"Short","source":"C","platform":"youtube","url":"https://www.youtube.com/shorts/abcdefghijk","videoID":"abcdefghijk","views":9,"expiresAt":"2028-01-01T00:00:00Z"},
     {"id":"7","kind":"video","title":"Bad","source":"C","platform":"youtube","url":"https://www.youtube.com/","videoID":"a\\"><script>"},
     {"id":"8","kind":"restaurant","title":"Nowhere","source":"N","platform":"news","url":"https://x.com/8"},
     {"id":"1","kind":"recipe","title":"Again","source":"S","platform":"site","url":"https://x.com/9"},
     "nonsense"]}
    """

    func testABadItemCostsOnlyItself() throws {
        let feed = try XCTUnwrap(DiscoverFeed.read(Data(wire.utf8)))
        XCTAssertEqual(feed.items.map(\.id), ["1", "6"])
        XCTAssertEqual(feed.items[0].title, "Chili")
        XCTAssertNil(feed.items[0].image)
        XCTAssertEqual(feed.items[0].nutrition, .init(calories: 410))
        XCTAssertNotNil(feed.items[0].publishedAt)
        // No longer than YouTube allows, whatever the feed says.
        XCTAssertEqual(feed.items[1].expiresAt, feed.generatedAt.addingTimeInterval(30 * 86_400))
        XCTAssertNil(DiscoverFeed.read(Data("<html>".utf8)))
    }

    // MARK: The store

    private actor Server {
        var requests: [URLRequest] = []
        var status = 200
        var body = Data()
        var offline = false
        func set(status: Int = 200, body: Data = Data(), offline: Bool = false) { self.status = status; self.body = body; self.offline = offline }
        func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
            requests.append(request)
            if offline { throw URLError(.notConnectedToInternet) }
            return (status == 200 ? body : Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["ETag": "\"v1\""])!)
        }
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("discover-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    @MainActor
    func testFeedRequestHoldsNothingPersonal() async throws {
        let server = Server()
        await server.set(body: Data(wire.utf8))
        let start = Date(iso: "2027-01-01T08:00:00Z")!
        let clock = Clock(start)
        let store = DiscoverStore(origin: "https://steady.test", folder: try folder(), now: { clock.now }) { try await server.answer($0) }
        store.markSeen("1")
        await store.refresh()
        clock.now = start.addingTimeInterval(7200)
        await server.set(status: 304)
        await store.refresh()
        let requests = await server.requests
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            XCTAssertEqual(request.url?.absoluteString, "https://steady.test/v1/discover")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertNil(request.httpBodyStream)
            XCTAssertFalse(request.httpShouldHandleCookies)
        }
        let plain = ["Accept": "application/json", "Accept-Language": "en", "User-Agent": "Steady"]
        XCTAssertEqual(requests[0].allHTTPHeaderFields, plain)
        XCTAssertEqual(requests[1].allHTTPHeaderFields, plain.merging(["If-None-Match": "\"v1\""]) { a, _ in a })
        XCTAssertEqual(downloaded(store), ["1", "6"])
        XCTAssertNil(store.problem)
    }

    @MainActor
    func testFreshFeedIsntAskedForAgain() async throws {
        let server = Server()
        await server.set(body: Data(wire.utf8))
        let start = Date(iso: "2027-01-01T08:00:00Z")!
        let store = DiscoverStore(origin: "https://steady.test", folder: try folder(), now: { start }) { try await server.answer($0) }
        async let a: Void = store.refresh()
        async let b: Void = store.refresh()
        _ = await (a, b)
        await store.refresh()
        let count = await server.requests.count
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testOfflineShowsTheLastFeedWithoutWhatExpired() async throws {
        let server = Server(), folder = try folder()
        await server.set(body: Data(wire.utf8))
        let clock = Clock(Date(iso: "2027-01-01T08:00:00Z")!)
        let first = DiscoverStore(origin: "https://steady.test", folder: folder, now: { clock.now }) { try await server.answer($0) }
        XCTAssertTrue(first.isBuiltIn)
        await first.refresh()
        XCTAssertFalse(first.isBuiltIn)
        first.markSeen("1")

        await server.set(offline: true)
        clock.now = Date(iso: "2027-02-15T08:00:00Z")!
        let later = DiscoverStore(origin: "https://steady.test", folder: folder, now: { clock.now }) { try await server.answer($0) }
        XCTAssertEqual(downloaded(later), ["1"])
        XCTAssertEqual(Array(later.seen.keys), ["1"])
        await later.refresh()
        XCTAssertEqual(downloaded(later), ["1"])
        XCTAssertEqual(later.problem, "You're offline. This is the last list it got.")
        let file = try String(contentsOf: folder.appendingPathComponent("discover-feed.json"), encoding: .utf8)
        XCTAssertFalse(file.contains("abcdefghijk"), "an expired video is gone from the phone, not only from the screen")

        clock.now = Date(iso: "2027-04-15T08:00:00Z")!
        XCTAssertTrue(DiscoverStore(origin: "https://steady.test", folder: folder, now: { clock.now }) { try await server.answer($0) }.seen.isEmpty)
    }

    @MainActor
    func testANewPhoneStartsFromTheBuiltInRecipes() async throws {
        let server = Server()
        await server.set(status: 503)
        let store = DiscoverStore(origin: "https://steady.test", folder: try folder()) { try await server.answer($0) }
        XCTAssertGreaterThan(store.feed.items.count, 60)
        await store.refresh()
        XCTAssertGreaterThan(store.feed.items.count, 60)
        XCTAssertEqual(store.problem, "Couldn't get anything new right now. These are the recipes that come with Steady.")
        XCTAssertFalse(store.isLoading)
        XCTAssertTrue(store.feed.items.contains { $0.isSlowCooker })
    }

    @MainActor
    private func downloaded(_ store: DiscoverStore) -> [String] { store.feed.items.map(\.id).filter { !$0.hasPrefix("built-in:") } }

    func testAShortFeedIsFilledOutAndALongOneIsLeftAlone() throws {
        let own = try XCTUnwrap(DiscoverStore.builtIn.items.first { $0.kind == .recipe && ($0.nutrition?.protein ?? 0) >= 20 })
        var mine = own
        mine.id = "mine"
        let short = DiscoverStore.filled(feed([mine]))
        XCTAssertEqual(short.items.count, DiscoverStore.enough)
        XCTAssertEqual(short.items.first?.id, "mine", "what was downloaded comes first")
        XCTAssertEqual(short.items.count { $0.url == own.url }, 1, "not the same recipe twice")
        XCTAssertTrue(short.items.dropFirst().allSatisfy { $0.kind == .recipe && ($0.nutrition?.protein ?? 0) >= 20 })

        let long = feed((0..<DiscoverStore.enough).map { var item = own; item.id = "\($0)"; return item })
        XCTAssertEqual(DiscoverStore.filled(long), long)
    }

    @MainActor
    func testThePlannerPicksFromTheFeedFirst() async throws {
        let server = Server()
        await server.set(body: Data(wire.utf8))
        let store = DiscoverStore(origin: "https://steady.test", folder: try folder(), now: { Date(iso: "2027-01-01T08:00:00Z")! }) { try await server.answer($0) }
        await store.refresh()
        let all = store.ideas(taste: TasteProfile(ratings: []), restrictions: FoodRestrictions(avoid: [], allergies: [], diets: []))
        XCTAssertEqual(all.first?.title, "Chili")
        XCTAssertGreaterThan(all.count, 60, "and the built-in ones after it")
        XCTAssertFalse(all.contains { $0.sourceURL?.contains("youtube") == true }, "a video isn't a recipe to plan from")
        let less = store.ideas(taste: TasteProfile(ratings: [], rejectedIdeas: ["Chili"]), restrictions: FoodRestrictions(avoid: [], allergies: [], diets: []))
        XCTAssertFalse(less.contains { $0.title == "Chili" })
    }

    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    // MARK: Gathering what's known

    @MainActor
    func testContextComesFromSteadysOwnRecords() throws {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!, heightInches: 70, sex: .male, activityLevel: .moderate, mode: .weightLoss)
        plan.updateFoodPlanning {
            $0.staples = ["rice"]
            $0.pantry = ["pea": PantryEntry(), "milk": PantryEntry(quantity: 0, unitRaw: "ml")]
            $0.rejectedIdeas = ["Kale Soup"]
            $0.allergies = ["Nuts"]
            $0.discover.restaurants = [Restaurant(name: "Chipotle")]
        }
        let morning = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: Date())!
        let c = DiscoverContext.make(plan: plan, profile: profile, seen: ["a": morning], now: morning)
        XCTAssertEqual(c.pantry, ["rice", "pea"])
        XCTAssertEqual(c.restaurants.map(\.name), ["Chipotle"])
        XCTAssertEqual(c.restrictions.allergies, ["Nuts"])
        XCTAssertTrue(c.taste.rejects("Kale Soup"))
        XCTAssertEqual(c.seen.count, 1)
        XCTAssertNil(c.bloodWork)
        let first = try XCTUnwrap(c.slot)
        XCTAssertTrue([.breakfast, .lunch, .dinner].contains(first.meal))

        // A meal with food chosen isn't open any more.
        let chosen = MealAssignment(date: Calendar.current.startOfDay(for: morning), meal: first.meal, occurrenceKey: first.occurrenceKey, label: first.label,
                                    source: .cook, title: "Eggs", nutrition: .zero)
        let next = DiscoverContext.nextOpenMeal(plan: plan, profile: profile, assignments: [chosen], now: morning)
        XCTAssertNotEqual(next?.occurrenceKey, first.occurrenceKey)
        // Opened from a meal, it's aimed at that one.
        XCTAssertEqual(DiscoverContext.make(plan: plan, profile: profile, slot: slot(444), now: morning).slot?.calories, 444)
    }
}

/// Blood results only ever move food up, only after a yes, and always say so.
final class DiscoverBloodWorkTests: XCTestCase {
    private let now = Calendar.current.startOfDay(for: Date())

    private func panel(daysAgo: Int = 20, _ set: (LabResult) -> Void) -> LabResult {
        let labs = LabResult(date: Calendar.current.date(byAdding: .day, value: -daysAgo, to: now)!)
        set(labs)
        return labs
    }

    private func goals(_ set: (LabResult) -> Void) -> BloodWorkGoals? {
        let labs = panel(set)
        return BloodWorkGoals(lipids: labs, iron: labs, sex: .male, now: now)
    }

    private func dish(_ n: DiscoverItem.Nutrition?, _ ingredients: [String] = ["rice"], id: String = "a") -> DiscoverItem {
        var item = DiscoverItem(id: id, kind: .recipe, title: "Bowl", source: id, platform: id, url: "https://x.com/\(id)")
        item.nutrition = n
        item.ingredients = ingredients
        return item
    }

    private let lean = DiscoverItem.Nutrition(calories: 450, saturatedFat: 2, fiber: 9, sugar: 5)

    // MARK: Which results count

    func testOnlyResultsSteadyAlreadyActsOnSetAGoal() {
        XCTAssertNil(goals { _ in })
        XCTAssertNil(goals { $0.ldl = 129; $0.triglycerides = 149; $0.fastingGlucose = 99; $0.a1c = 5.6; $0.ferritin = 30 })
        XCTAssertNil(goals { $0.hdl = 25 })
        XCTAssertNil(goals { $0.ferritin = 400 }, "high iron calls for nothing here")
        XCTAssertEqual(goals { $0.ldl = 130 }?.goals, [.cholesterol])
        XCTAssertEqual(goals { $0.triglycerides = 150 }?.goals, [.cholesterol])
        XCTAssertEqual(goals { $0.fastingGlucose = 100 }?.goals, [.bloodSugar])
        XCTAssertEqual(goals { $0.a1c = 5.7 }?.goals, [.bloodSugar])
        XCTAssertEqual(goals { $0.ferritin = 18 }?.goals, [.iron])
        XCTAssertEqual(goals { $0.ferritin = 80; $0.hemoglobin = 12.1 }?.readings.map(\.text), ["Hemoglobin 12.1"])
        XCTAssertEqual(goals { $0.ferritin = 80; $0.transferrinSaturation = 14 }?.readings.map(\.text), ["Transferrin saturation 14%"])
        XCTAssertEqual(goals { $0.ldl = 142; $0.a1c = 6; $0.ferritin = 12 }?.readings.map(\.text), ["LDL 142", "A1C 6%", "Ferritin 12"])
    }

    /// The same numbers tighten the day's targets and Discover.
    func testLimitsAreShared() {
        let labs = panel { $0.ldl = NutrientGoals.highLDL; $0.a1c = NutrientGoals.highA1C }
        XCTAssertEqual(NutrientGoals.adjusted(for: labs).satFatG, 13)
        XCTAssertEqual(NutrientGoals.adjusted(for: labs).addedSugarG, 25)
        XCTAssertEqual(NutrientGoals.adjusted(for: panel { $0.ldl = 129.9 }).satFatG, 20)
    }

    func testNewestPanelThatMeasuredEachThing() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        plan.labs = [panel(daysAgo: 200) { $0.ldl = 160 }, panel(daysAgo: 90) { $0.ldl = 142 }, panel(daysAgo: 5) { $0.fastingGlucose = 110 }]
        let found = BloodWorkGoals(plan: plan, sex: .male, now: now)
        XCTAssertEqual(found?.readings.map(\.text), ["LDL 142", "Fasting glucose 110"])
        XCTAssertEqual(found?.panelDate, plan.labs[2].date)
        // A better result since then ends it.
        plan.labs.append(panel(daysAgo: 1) { $0.ldl = 95; $0.fastingGlucose = 85 })
        XCTAssertNil(BloodWorkGoals(plan: plan, sex: .male, now: now))
    }

    func testOldResultsSaySo() {
        let old = panel(daysAgo: 500) { $0.ldl = 150 }
        let found = BloodWorkGoals(lipids: old, iron: nil, sex: .male, now: now)
        XCTAssertEqual(found?.readings.first?.text, "LDL 150 (over a year old)")
        XCTAssertTrue(found?.question.contains("over a year old") ?? false)
        XCTAssertTrue(found?.match(dish(lean))?.detail.contains("over a year old") ?? false)
        XCTAssertEqual(goals { $0.ldl = 150 }?.readings.first?.text, "LDL 150")
    }

    // MARK: The rules

    func testCholesterol() {
        let g = goals { $0.ldl = 142 }!
        XCTAssertEqual(g.match(dish(lean))?.label, "2 g saturated fat, 9 g fiber")
        XCTAssertNotNil(g.match(dish(.init(calories: 400, saturatedFat: 4, fiber: 5))))
        XCTAssertNil(g.match(dish(.init(calories: 600, saturatedFat: 4.1, fiber: 9))))
        XCTAssertNil(g.match(dish(.init(calories: 400, saturatedFat: 2, fiber: 4.9))))
        XCTAssertNil(g.match(dish(.init(calories: 120, saturatedFat: 3, fiber: 6))), "most of a small snack's calories")
    }

    func testBloodSugar() {
        let g = goals { $0.a1c = 6.1 }!
        XCTAssertEqual(g.match(dish(lean))?.label, "5 g sugar, 9 g fiber")
        XCTAssertNil(g.match(dish(.init(fiber: 9, sugar: 8.1))))
        XCTAssertNil(g.match(dish(.init(fiber: 3, sugar: 2))))
    }

    func testIron() {
        let g = goals { $0.ferritin = 15 }!
        XCTAssertEqual(g.match(dish(nil, ["1 cup lentils", "2 red bell peppers"]))?.label, "Iron from lentils, vitamin C from bell peppers")
        XCTAssertNotNil(g.match(dish(nil, ["1 lb ground beef", "1 can diced tomatoes"])))
        XCTAssertNil(g.match(dish(nil, ["1 lb ground beef", "1 cup rice"])), "nothing with vitamin C")
        XCTAssertNil(g.match(dish(nil, ["2 cups beef broth", "1 lemon"])))
        XCTAssertNil(g.match(dish(nil, ["1 tbsp oyster sauce", "8 oz oyster mushrooms", "1 lime"])))
        XCTAssertNil(g.match(dish(nil, ["1 cup lentils", "1 tsp red pepper flakes"])))
        XCTAssertNil(g.match(dish(.init(iron: 1), ["1 cup lentils", "1 lemon"])), "the source says there isn't much")
    }

    func testIronStaysLeanWhenCholesterolIsHighToo() {
        let g = goals { $0.ferritin = 15; $0.ldl = 150 }!
        XCTAssertNil(g.match(dish(.init(calories: 500, saturatedFat: 3, fiber: 2), ["1 lb ground beef", "2 tomatoes"])))
        XCTAssertNotNil(g.match(dish(.init(calories: 500, saturatedFat: 3, fiber: 2), ["1 lb sirloin", "2 tomatoes"])))
        XCTAssertNil(g.match(dish(nil, ["1 lb sirloin", "2 tomatoes"])), "lean has to be known")
        XCTAssertEqual(g.match(dish(lean, ["1 cup lentils", "1 lemon"]))?.label, "2 g saturated fat, 9 g fiber, iron from lentils, vitamin C from lemon")
    }

    func testGoodForOneAndBadForAnotherIsNotMovedUp() {
        let g = goals { $0.ldl = 150; $0.fastingGlucose = 120 }!
        XCTAssertNil(g.match(dish(.init(calories: 500, saturatedFat: 1, fiber: 9, sugar: 40))))
        XCTAssertEqual(g.match(dish(lean))?.label, "2 g saturated fat, 9 g fiber, 5 g sugar")
    }

    func testMissingNumbersAreNeverLabelled() {
        let g = goals { $0.ldl = 142; $0.a1c = 6 }!
        XCTAssertNil(g.match(dish(nil)))
        XCTAssertNil(g.match(dish(.init(calories: 400, protein: 30))))
        XCTAssertNil(g.match(dish(.init(saturatedFat: 1))))
        XCTAssertNil(g.match(dish(.init(fiber: 12))))
    }

    func testCookAndBuyIdeasGetTheSameCheck() {
        let g = goals { $0.ldl = 142 }!
        var facts = NutritionFacts.macros(carbs: 50, fat: 10, fiber: 9)
        facts.saturatedFatGrams = 2
        XCTAssertEqual(g.match(ServingNutrition(calories: 450, protein: 30, facts: facts, partial: false), ingredients: [])?.label, "2 g saturated fat, 9 g fiber")
        // Only macros known: the zero for saturated fat isn't a real zero.
        XCTAssertNil(g.match(ServingNutrition(calories: 450, protein: 30, facts: .macros(carbs: 50, fat: 10, fiber: 9), partial: true), ingredients: []))
    }

    /// The food is described, never the person's health, and never a pill.
    func testWording() {
        let g = goals { $0.ldl = 142; $0.a1c = 6; $0.ferritin = 12 }!
        let match = g.match(dish(lean, ["lentils", "1 lemon"]))!
        for text in [match.label, match.detail, g.question, g.summary].map({ $0.lowercased() }) {
            for word in ["supplement", "lowers", "lower your", "treat", "cure", "diagnos", "your cholesterol", "diabet", "anemi", "improve"] {
                XCTAssertFalse(text.contains(word), "“\(word)” in \(text)")
            }
        }
        XCTAssertTrue(match.detail.contains("not medical advice"))
        XCTAssertTrue(match.detail.contains("LDL 142"))
        XCTAssertFalse(match.label.contains("142"), "a label can be seen over a shoulder, so it leaves the result out")
    }

    func testTheQuestion() {
        let date = Calendar.current.date(from: DateComponents(year: 2020, month: 10, day: 3))!
        let labs = LabResult(date: date)
        labs.ldl = 142
        let g = BloodWorkGoals(lipids: labs, iron: nil, sex: .male, now: date.addingTimeInterval(86_400))!
        XCTAssertTrue(g.question.hasPrefix("LDL 142, "), g.question)
        XCTAssertTrue(g.question.hasSuffix(": would favor less saturated fat and more fiber."), g.question)
        labs.fastingGlucose = 120
        XCTAssertEqual(BloodWorkGoals(lipids: labs, iron: nil, sex: .male, now: date)?.favors, "less saturated fat, more fiber, and less sugar")
    }

    // MARK: Consent

    func testAskingAndAnswering() {
        let first = now.addingTimeInterval(-40 * 86_400), newer = now
        var p = DiscoverPreferences()
        XCTAssertFalse(p.usesBloodWork(labsEnabled: true), "nobody's are used before they say so")
        XCTAssertTrue(p.shouldAsk(panelDate: first, labsEnabled: true))
        XCTAssertFalse(p.shouldAsk(panelDate: first, labsEnabled: false))
        XCTAssertFalse(p.shouldAsk(panelDate: nil, labsEnabled: true))

        p.decline(first)
        XCTAssertFalse(p.usesBloodWork(labsEnabled: true))
        XCTAssertFalse(p.shouldAsk(panelDate: first, labsEnabled: true))
        XCTAssertTrue(p.shouldAsk(panelDate: newer, labsEnabled: true))

        p.accept(newer)
        XCTAssertTrue(p.usesBloodWork(labsEnabled: true))
        XCTAssertFalse(p.usesBloodWork(labsEnabled: false))
        XCTAssertFalse(p.shouldAsk(panelDate: newer, labsEnabled: true))

        p.turnOff()
        XCTAssertFalse(p.usesBloodWork(labsEnabled: true))
        XCTAssertFalse(p.shouldAsk(panelDate: newer, labsEnabled: true))
    }

    /// Results added while it was on were already in use, so turning it off
    /// isn't met by the same question again.
    func testTurningOffCoversResultsAddedWhileOn() {
        var p = DiscoverPreferences()
        let day = 86_400.0
        p.accept(now.addingTimeInterval(-90 * day))
        p.turnOff(now: now)
        XCTAssertFalse(p.shouldAsk(panelDate: now.addingTimeInterval(-5 * day), labsEnabled: true))
        XCTAssertTrue(p.shouldAsk(panelDate: now.addingTimeInterval(5 * day), labsEnabled: true))
    }

    func testTurningLabAwareCoachingOffTurnsThisOff() {
        var p = DiscoverPreferences()
        p.accept(now)
        p.labAwareChanged(to: false)
        XCTAssertFalse(p.usesBloodWork(labsEnabled: true), "switching it back on doesn't carry on by itself")
        XCTAssertTrue(p.shouldAsk(panelDate: now, labsEnabled: true))
        p.decline(now)
        p.labAwareChanged(to: false)
        XCTAssertFalse(p.shouldAsk(panelDate: now, labsEnabled: true), "a no still stands")
    }

    @MainActor
    func testUsedOnlyWithBothSwitchesAndAResult() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!, heightInches: 70, sex: .male, activityLevel: .moderate, mode: .weightLoss)
        func used(_ labs: Bool) -> Bool { DiscoverContext.make(plan: plan, profile: profile, seen: [:], labsEnabled: labs).bloodWork != nil }
        plan.updateFoodPlanning { $0.discover.accept(self.now) }
        XCTAssertFalse(used(true), "no results")
        plan.labs = [panel { $0.ldl = 142 }]
        XCTAssertTrue(used(true))
        XCTAssertFalse(used(false))
        plan.updateFoodPlanning { $0.discover.turnOff() }
        XCTAssertFalse(used(true))
    }

    // MARK: In the feed

    func testOnAndOffInTheFeed() {
        let feed = DiscoverFeed(generatedAt: now, items: [dish(.init(calories: 450, saturatedFat: 9, fiber: 1)), dish(lean, id: "b")])
        var c = DiscoverContext()
        c.now = now
        XCTAssertEqual(DiscoverRanker.cards(from: feed, for: c).map(\.id), ["a", "b"])
        XCTAssertTrue(DiscoverRanker.cards(from: feed, for: c, filter: .bloodWork).isEmpty)
        c.bloodWork = goals { $0.ldl = 142 }
        let cards = DiscoverRanker.cards(from: feed, for: c)
        XCTAssertEqual(cards.map(\.id), ["b", "a"])
        XCTAssertEqual(cards.map { $0.bloodWork != nil }, [true, false])
        XCTAssertEqual(DiscoverRanker.cards(from: feed, for: c, filter: .bloodWork).map(\.id), ["b"])
        // An allergy still comes first.
        c.restrictions = .init(avoid: ["rice"], allergies: [], diets: [])
        XCTAssertTrue(DiscoverRanker.cards(from: feed, for: c).isEmpty)
    }
}
