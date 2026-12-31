import XCTest
@testable import _5

/// Gemini being busy shouldn't be the person's problem: other free models get
/// asked, repeats cost nothing, and databases cover the rest.
final class FoodPlumbingTests: XCTestCase {

    override func setUp() {
        GeminiTransport.reset()
        EstimateCache.fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID()).json")
        EstimateCache.clear()
    }

    private func reply(_ status: Int, _ body: String = "{}") -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: URL(string: "https://x.y")!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    private func model(_ r: URLRequest) -> String {
        r.url!.lastPathComponent.replacingOccurrences(of: ":generateContent", with: "")
    }

    // MARK: Falling through models

    func testBusyModelHandsOverToTheNext() async throws {
        var asked: [String] = []
        let data = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "k") { r in
            asked.append(self.model(r))
            return self.model(r) == "a" ? self.reply(503) : self.reply(200, "ok")
        }
        XCTAssertEqual(asked, ["a", "b"])
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "ok")
    }

    func testSpentModelIsSkippedNextTimeButOnlyForThatKey() async throws {
        var asked: [String] = []
        let fetch: GeminiTransport.Fetch = { r in
            asked.append(self.model(r))
            return self.model(r) == "a" ? self.reply(429, #"{"quotaId":"RequestsPerDayPerModel"}"#) : self.reply(200)
        }
        _ = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "k", fetch: fetch)
        _ = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "k", fetch: fetch)
        XCTAssertEqual(asked, ["a", "b", "b"])
        _ = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "other", fetch: fetch)
        XCTAssertEqual(asked.suffix(2), ["a", "b"])
    }

    func testRejectedKeyStopsAtOnce() async {
        var calls = 0
        do {
            _ = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "k") { _ in calls += 1; return self.reply(403) }
            XCTFail("should throw")
        } catch AIFoodEstimator.EstimatorError.invalidKey { } catch { XCTFail("\(error)") }
        XCTAssertEqual(calls, 1)
    }

    func testOverloadGetsOneMoreLap() async throws {
        var calls = 0
        _ = try await GeminiTransport.send(body: Data(), models: ["a", "b"], key: "k") { _ in
            calls += 1
            return calls <= 2 ? self.reply(503) : self.reply(200)
        }
        XCTAssertEqual(calls, 3)
    }

    func testRestPeriods() {
        let minute = Data(#"{"quotaId":"PerMinute","retryDelay": "31s"}"#.utf8)
        XCTAssertEqual(GeminiTransport.restPeriod(status: 429, data: minute), 31)
        let day = Data(#"{"quotaId":"GenerateRequestsPerDayPerProjectPerModel-FreeTier","retryDelay":"9s"}"#.utf8)
        let noonPacific = ISO8601DateFormatter().date(from: "2026-12-26T20:00:00Z")!
        XCTAssertEqual(GeminiTransport.restPeriod(status: 429, data: day, now: noonPacific), 12 * 3600)
    }

    // MARK: Cache

    func testSameWordsHitTheCache() {
        let k = EstimateCache.key("meal", "Two eggs,  toast!", accurate: false)
        XCTAssertEqual(k, EstimateCache.key("meal", "two eggs, toast", accurate: false))
        XCTAssertNotEqual(k, EstimateCache.key("meal", "two eggs, toast", accurate: true))
        XCTAssertNotEqual(EstimateCache.key("meal", "1.5 cups rice", accurate: false),
                          EstimateCache.key("meal", "15 cups rice", accurate: false))
        EstimateCache.put(k, .init(json: "{}", grounded: false, saved: Date()))
        XCTAssertNotNil(EstimateCache.get(k))
        XCTAssertNil(EstimateCache.get(k, now: Date().addingTimeInterval(EstimateCache.maxAge + 1)))
    }

    // MARK: When to search the web

    func testOnlyNamedPlacesAreLookedUp() {
        XCTAssertTrue(BrandHint.namesBrand("Chipotle chicken bowl"))
        XCTAssertTrue(BrandHint.namesBrand("a mcdonald's cheeseburger"))
        XCTAssertTrue(BrandHint.namesBrand("slice of sam's club pepperoni pizza"))
        XCTAssertTrue(BrandHint.namesBrand("a slider from Dave's Hot Chicken"))
        XCTAssertFalse(BrandHint.namesBrand("Two scrambled eggs, sourdough toast with butter"))
        XCTAssertFalse(BrandHint.namesBrand("eggs and I had toast"))
        XCTAssertFalse(BrandHint.namesBrand(""))
    }

    // MARK: Without Gemini at all

    func testParsesAmounts() {
        typealias M = LocalMealEstimator.Mention
        XCTAssertEqual(LocalMealEstimator.parse("I had two eggs, toast with butter and half a cup of rice"),
                       [M(name: "eggs", quantity: 2, unit: nil), M(name: "toast", quantity: 1, unit: nil),
                        M(name: "butter", quantity: 1, unit: nil), M(name: "rice", quantity: 0.5, unit: "cup")])
        XCTAssertEqual(LocalMealEstimator.parse("200g chicken breast. 1 1/2 cups mac and cheese"),
                       [M(name: "chicken breast", quantity: 200, unit: "g"),
                        M(name: "mac and cheese", quantity: 1.5, unit: "cup")])
    }

    private func food(_ n: String, _ c: Double, src: String? = "usda", pd: String? = nil, pg: Double? = nil) -> FoodItem {
        FoodItem(n: n, c: c, p: 10, f: 5, cb: 5, pd: pd, pg: pg, src: src)
    }

    func testBuildsAMealFromDatabases() async throws {
        let egg = food("Egg, whole, raw", 143), branded = food("Egg — Acme", 999, src: nil)
        let meal = try await LocalMealEstimator.breakdown(description: "two eggs, zorbfruit", useModel: false) {
            $0 == "eggs" ? [branded, egg] : []
        } everyday: { _ in [] }
        XCTAssertEqual(meal.items.map(\.name), ["Egg, whole, raw"])
        XCTAssertEqual(meal.items[0].calories, 143)      // 2 × 50 g
        XCTAssertEqual(meal.missing, ["zorbfruit"])
        XCTAssertEqual(meal.origin, .databases)
    }

    /// Gemini first, unless the setting says the phone.
    func testDescribedMealsStartWithGemini() {
        XCTAssertTrue(MealEstimates.startsOnPhone(ai: true, model: true, preferred: true))
        XCTAssertFalse(MealEstimates.startsOnPhone(ai: true, model: false, preferred: true))
        XCTAssertFalse(MealEstimates.startsOnPhone(ai: true, model: true, preferred: false))
        XCTAssertFalse(MealEstimates.startsOnPhone(ai: false, model: true, preferred: true), "off is off, on the phone too")
        XCTAssertFalse(MealEstimates.prefersPhone, "the default")
        XCTAssertEqual(AIFoodEstimator.promptCatalog.filter(\.onPhone).map(\.id), ["describe-on-phone"])
        XCTAssertTrue(AIFoodEstimator.promptCatalog[0].template.hasPrefix(LocalMealEstimator.modelInstructions))
    }

    /// Names and order as USDA returns them.
    func testOrdinaryNamesMeanTheOrdinaryFood() {
        func pick(_ typed: String, _ names: String...) -> String? {
            EverydayFoods.best(for: EverydayFoods.searchText(typed), in: names.map { food($0, 100) })?.food.n
        }
        XCTAssertEqual(pick("apple", "Apple, candied", "Apple, raw", "Apple, dried", "Apple cider"), "Apple, raw")
        XCTAssertEqual(pick("salmon", "Lomi salmon", "Salmon salad", "Fish, salmon, raw", "Fish, salmon, NFS"), "Fish, salmon, NFS")
        XCTAssertEqual(pick("white rice", "Beans and white rice", "Rice, white, cooked, as ingredient", "Rice, white, cooked, NS as to fat"), "Rice, white, cooked, NS as to fat")
        XCTAssertEqual(pick("almonds", "Almond butter", "Almonds, flavored", "Almonds, NFS"), "Almonds, NFS")
        XCTAssertEqual(pick("sourdough toast", "Melba toast", "Bread, sourdough", "Bread, French or Vienna, toasted", "Bread, sourdough, toasted"), "Bread, sourdough, toasted")
        XCTAssertEqual(pick("steak", "Pepper steak", "Steak sauce", "Beef, steak, chuck", "Beef, steak, NFS"), "Beef, steak, NFS")
        XCTAssertEqual(pick("strawberries", "Strawberry milk, NFS", "Strawberries, raw", "Pie, strawberry"), "Strawberries, raw")
        XCTAssertEqual(pick("coke", "Whiskey and cola", "Soft drink, cola, diet", "Soft drink, cola"), "Soft drink, cola")
        XCTAssertGreaterThanOrEqual(EverydayFoods.distance("tomato sauce", "Ravioli, NS as to filling, with tomato sauce")!, 1)
        XCTAssertNil(pick("chipotle bowl", "Burrito bowl, chicken"))
        XCTAssertGreaterThanOrEqual(EverydayFoods.distance("pizza", "Mexican pizza")!, 1, "a different dish looks further afield first")
    }

    func testPortionsComeFromUSDA() {
        let portions: [FoodItem.Portion] = [.init(t: "1 cubic inch", g: 4), .init(t: "1 thin slice", g: 20), .init(t: "1 medium or regular slice", g: 28),
                                            .init(t: "1 cup, whole", g: 144), .init(t: "1 fruit", g: 18), .init(t: "Quantity not specified", g: 150)]
        func grams(_ q: Double, _ unit: String?) -> Double? { EverydayFoods.portion(quantity: q, unit: unit, of: "strawberries", in: portions)?.grams }
        XCTAssertEqual(grams(1, nil), 150)
        XCTAssertEqual(grams(3, nil), 54)
        XCTAssertEqual(grams(2, "slice"), 56)
        XCTAssertEqual(grams(0.5, "cup"), 72)
        XCTAssertNil(grams(1, "can"), "no such portion, so the usual rules apply")
    }

    func testYourOwnFoodWins() async throws {
        let mine = food("Protein oats", 200, src: nil, pd: "Your usual", pg: 250)
        let meal = try await LocalMealEstimator.breakdown(description: "protein oats", history: [mine], useModel: false) { _ in
            XCTFail("no lookup needed"); return []
        } everyday: { _ in XCTFail("no lookup needed"); return [] }
        XCTAssertEqual(meal.items[0].calories, 500)
    }

    /// Reported: a cookie came back as two cookies' worth or more.
    func testOneCookieIsOneCookie() {
        XCTAssertEqual(FoodMeasure.single("chocolate chip cookie")?.grams, 30)
        XCTAssertEqual(FoodMeasure.single("banana")?.grams, 118)
        XCTAssertNil(FoodMeasure.single("cookies"), "some cookies is a helping")
        XCTAssertNil(FoodMeasure.single("sourdough toast"), "counted in slices")
        XCTAssertNil(FoodMeasure.single("cookie dough"))
    }
}
