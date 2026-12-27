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
        }
        XCTAssertEqual(meal.items.map(\.name), ["Egg, whole, raw"])
        XCTAssertEqual(meal.items[0].calories, 143)      // 2 × 50 g
        XCTAssertEqual(meal.missing, ["zorbfruit"])
        XCTAssertEqual(meal.origin, .databases)
    }

    func testYourOwnFoodWins() async throws {
        let mine = food("Protein oats", 200, src: nil, pd: "Your usual", pg: 250)
        let meal = try await LocalMealEstimator.breakdown(description: "protein oats", history: [mine], useModel: false) { _ in
            XCTFail("no lookup needed"); return []
        }
        XCTAssertEqual(meal.items[0].calories, 500)
    }
}
