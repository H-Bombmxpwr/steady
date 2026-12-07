import XCTest
@testable import _5

final class FoodSearchTests: XCTestCase {

    // MARK: Normalising

    func testPunctuationAndApostrophesAreIgnored() {
        XCTAssertEqual(FoodSearch.words("Dave's Hot Chicken"), ["daves", "hot", "chicken"])
        XCTAssertEqual(FoodSearch.words("Hebrew National, hot-dog"), ["hebrew", "national", "hot", "dog"])
        XCTAssertEqual(FoodSearch.words("Jalapeño"), ["jalapeno"])
        XCTAssertTrue(FoodSearch.matchesAll("Dave's Hot Chicken Slider", query: "daves slider"))
        XCTAssertTrue(FoodSearch.matchesAll("Daves Hot Chicken", query: "dave's"))
        XCTAssertTrue(FoodSearch.matchesAll("Hebrew National Beef Franks", query: "Hebrew National, hot dog"))
    }

    // MARK: Words

    func testPlurals() {
        XCTAssertEqual(FoodSearch.singular("berries"), "berry")
        XCTAssertEqual(FoodSearch.singular("tomatoes"), "tomato")
        XCTAssertEqual(FoodSearch.singular("peaches"), "peach")
        XCTAssertEqual(FoodSearch.singular("franks"), "frank")
        XCTAssertEqual(FoodSearch.singular("hummus"), "hummus")
        XCTAssertTrue(FoodSearch.matchesAll("Strawberries, raw", query: "strawberry"))
        XCTAssertTrue(FoodSearch.matchesAll("Banana", query: "bananas"))
    }

    func testPrefixesAndTypos() {
        XCTAssertTrue(FoodSearch.matchesAll("Chicken breast", query: "chick"))
        XCTAssertTrue(FoodSearch.matchesAll("Chicken breast", query: "chiken"))
        XCTAssertTrue(FoodSearch.matchesAll("Chicken breast", query: "chicken brest"))
        XCTAssertFalse(FoodSearch.matchesAll("Beet salad", query: "beef"), "short words need an exact match")
        XCTAssertFalse(FoodSearch.matchesAll("Chicken breast", query: "ch"))
    }

    func testOneEdit() {
        XCTAssertTrue(FoodSearch.withinOneEdit("chiken", "chicken"))
        XCTAssertTrue(FoodSearch.withinOneEdit("chickne", "chicken") == false)
        XCTAssertTrue(FoodSearch.withinOneEdit("brest", "breast"))
        XCTAssertTrue(FoodSearch.withinOneEdit("salmom", "salmon"))
        XCTAssertFalse(FoodSearch.withinOneEdit("salami", "salmon"))
    }

    // MARK: Synonyms

    func testSynonyms() {
        XCTAssertTrue(FoodSearch.matchesAll("Beef Franks", query: "hot dog"))
        XCTAssertTrue(FoodSearch.matchesAll("Jumbo Frankfurters", query: "hot dogs"))
        XCTAssertTrue(FoodSearch.matchesAll("Classic Wieners", query: "hotdog"))
        XCTAssertTrue(FoodSearch.matchesAll("Greek Yoghurt", query: "greek yogurt"))
        XCTAssertTrue(FoodSearch.matchesAll("Lemon-lime pop", query: "soda"))
        XCTAssertTrue(FoodSearch.matchesAll("French Fries, medium", query: "fries"))
        XCTAssertTrue(FoodSearch.matchesAll("Macaroni & Cheese", query: "mac and cheese"))
    }

    func testSynonymsDontPrefixMatch() {
        XCTAssertFalse(FoodSearch.matchesAll("Popcorn, buttered", query: "soda"))
        XCTAssertFalse(FoodSearch.matchesAll("Frankly Good Granola", query: "hot dog"))
    }

    // MARK: Ranking

    func testFullMatchesBeforePartialsBeforeMisses() {
        let names = ["Apple juice", "Hebrew National Salami", "Hebrew National Beef Franks", "Hot dog buns"]
        let ranked = FoodSearch.rank(names, query: "hebrew national hot dog") { $0 }
        XCTAssertEqual(ranked, ["Hebrew National Beef Franks", "Hebrew National Salami", "Hot dog buns", "Apple juice"])
    }

    func testShorterMoreSpecificNamesWinTies() {
        let names = ["Chicken breast with garlic herb marinade", "Chicken breast", "Chicken breast, grilled"]
        XCTAssertEqual(FoodSearch.rank(names, query: "chicken breast") { $0 },
                       ["Chicken breast", "Chicken breast, grilled", "Chicken breast with garlic herb marinade"])
    }

    func testExactBeatsPrefixBeatsTypo() {
        let names = ["Chiken nuggets", "Chickpeas", "Chick fil a sauce"]
        // "chick": exact word beats prefix ("chickpeas"); the typo-ish word doesn't prefix-match.
        XCTAssertEqual(FoodSearch.rank(names, query: "chick", requireAll: true) { $0 },
                       ["Chick fil a sauce", "Chickpeas"])
    }

    func testNameStartingWithTheQueryLeads() {
        let names = ["Grilled chicken", "Chicken thigh"]
        XCTAssertEqual(FoodSearch.rank(names, query: "chicken") { $0 }.first, "Chicken thigh")
    }

    func testTiesKeepSourceOrder() {
        let names = ["Cola, Brand Y", "Cola, Brand X"]
        XCTAssertEqual(FoodSearch.rank(names, query: "cola") { $0 }, names)
    }

    func testRequireAllDropsPartials() {
        let names = ["Hot sauce", "Beef Franks"]
        XCTAssertEqual(FoodSearch.rank(names, query: "beef hot dog", requireAll: true) { $0 }, ["Beef Franks"])
        XCTAssertEqual(FoodSearch.fullMatchCount(names, query: "beef hot dog") { $0 }, 1)
    }

    func testEmptyQueryLeavesOrderAlone() {
        XCTAssertEqual(FoodSearch.rank(["b", "a"], query: "  ") { $0 }, ["b", "a"])
    }

    // MARK: Open Food Facts queries

    func testPluralForms() {
        XCTAssertEqual(FoodSearch.plural("berry"), "berries")
        XCTAssertEqual(FoodSearch.plural("day"), "days")
        XCTAssertEqual(FoodSearch.plural("peach"), "peaches")
        XCTAssertEqual(FoodSearch.plural("tomato"), "tomatoes")
        XCTAssertEqual(FoodSearch.plural("frank"), "franks")
    }

    func testStrictQueryRequiresEveryTermWithSynonyms() {
        XCTAssertEqual(FoodSearch.offStrictQuery("Hebrew National, hot dog"),
                       "(hebrew OR hebrews) (national OR nationals) " +
                       "(\"hot dog\" OR hotdog OR hotdogs OR frank OR franks OR frankfurter OR frankfurters OR wiener OR wieners OR weiner OR weiners)")
    }

    func testLastWordGetsAWildcard() {
        XCTAssertEqual(FoodSearch.offStrictQuery("grilled chick"),
                       "(grilled OR grilleds) (chick OR chicks OR chick*)")
        XCTAssertEqual(FoodSearch.offStrictQuery("dave's"), "(daves OR dave OR daves*)")
    }

    func testAnyWordQueryOrsEverything() {
        XCTAssertEqual(FoodSearch.offAnyWordQuery("chicken breast"),
                       "(chicken OR chickens OR breast OR breasts OR breast*)")
    }

    func testQueriesAreEmptyForNothingSearchable() {
        XCTAssertEqual(FoodSearch.offStrictQuery(" ,. "), "")
        XCTAssertEqual(FoodSearch.offAnyWordQuery(""), "")
    }
}
