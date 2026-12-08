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

    // MARK: USDA FoodData Central

    private let fdcJSON = """
    {"foods":[
     {"description":"Hot dog, beef","dataType":"Survey (FNDDS)",
      "foodMeasures":[{"disseminationText":"Quantity not specified","gramWeight":57},
                      {"disseminationText":"1 regular","gramWeight":57}],
      "foodNutrients":[{"nutrientNumber":"208","value":310},{"nutrientNumber":"203","value":11.7},
                       {"nutrientNumber":"204","value":28},{"nutrientNumber":"205","value":2.89},
                       {"nutrientNumber":"307","value":828},{"nutrientNumber":"606","value":11.4}]},
     {"description":"HOT DOG","dataType":"Branded","brandName":"BROOKLYN",
      "servingSize":57,"servingSizeUnit":"g","householdServingFullText":"1 HOT DOG",
      "foodNutrients":[{"nutrientNumber":"208","value":211},{"nutrientNumber":"204","value":14}]},
     {"description":"Water","dataType":"Foundation","foodNutrients":[]}
    ]}
    """

    func testUSDAFoodsDecode() throws {
        let items = FoodDataCentral.foods(from: Data(fdcJSON.utf8))
        XCTAssertEqual(items.count, 2, "foods without calories are dropped")

        let generic = items[0]
        XCTAssertEqual(generic.n, "Hot dog, beef")
        XCTAssertEqual(generic.c, 310)
        XCTAssertEqual(generic.p, 11.7)
        XCTAssertEqual(generic.pd, "1 regular", "skips 'Quantity not specified'")
        XCTAssertEqual(generic.pg, 57)
        XCTAssertEqual(generic.micro?.sodiumMg, 828, "USDA minerals are already mg")
        XCTAssertEqual(generic.src, "usda")

        let branded = items[1]
        XCTAssertEqual(branded.n, "Hot Dog — Brooklyn")
        XCTAssertEqual(branded.pd, "1 hot dog")
        XCTAssertEqual(branded.pg, 57)
        XCTAssertTrue(branded.pu ?? false, "no protein value → flagged unknown")
    }

    func testMergeDedupesAndRanksBothSources() {
        func item(_ n: String) -> FoodItem { FoodItem(n: n, c: 100, p: 1, f: 1, cb: 1, pd: nil, pg: nil) }
        let merged = FoodSearchService.merge([item("Hot sauce"), item("Beef Franks")],
                                             [item("beef franks"), item("Hot dog, beef")],
                                             query: "beef hot dog")
        XCTAssertEqual(merged.map(\.n), ["beef franks", "Hot dog, beef", "Hot sauce"], "one entry per name; leading word wins")
    }

    func testLoadMoreAppendsWithoutReshuffling() {
        func item(_ n: String) -> FoodItem { FoodItem(n: n, c: 100, p: 1, f: 1, cb: 1, pd: nil, pg: nil) }
        let shown = [item("Chicken breast"), item("Chicken thigh")]
        let next = [item("Chicken Breast"), item("Chicken wings"), item("Chicken")]
        XCTAssertEqual(FoodSearchService.append(next, to: shown).map(\.n),
                       ["Chicken breast", "Chicken thigh", "Chicken wings", "Chicken"])
    }

    // MARK: Name cleanup

    func testRepeatedSegmentsAndBrandMoveToTheEnd() {
        XCTAssertEqual(FoodSearch.displayName("Hebrew National, Beef Franks, Hebrew National, Beef Franks",
                                              brand: "hebrew-national"),
                       "Beef Franks — Hebrew National")
        XCTAssertEqual(FoodSearch.displayName("Hebrew national beef salami", brand: "hebrew-national"),
                       "Beef salami — Hebrew National")
    }

    func testPackageSizesDropped() {
        XCTAssertEqual(FoodSearch.displayName("Beef Franks, 12 OZ"), "Beef Franks")
        XCTAssertEqual(FoodSearch.displayName("Greek yogurt 5.3 oz"), "Greek yogurt")
        XCTAssertEqual(FoodSearch.displayName("Cola (2 L)"), "Cola")
        XCTAssertEqual(FoodSearch.displayName("2% Milk"), "2% Milk", "numbers without a unit stay")
    }

    func testShoutingFixed() {
        XCTAssertEqual(FoodSearch.fixShouting("HOT DOG"), "Hot Dog")
        XCTAssertEqual(FoodSearch.fixShouting("MAC AND CHEESE"), "Mac and Cheese")
        XCTAssertEqual(FoodSearch.fixShouting("HEBREW NATIONAL Lean Beef Salami Roll"),
                       "Hebrew National Lean Beef Salami Roll")
        XCTAssertEqual(FoodSearch.fixShouting("BBQ Chips"), "BBQ Chips")
        XCTAssertEqual(FoodSearch.fixShouting("DAVE'S HOT CHICKEN"), "Dave's Hot Chicken")
    }

    func testBrandSlugsBecomeNames() {
        XCTAssertEqual(FoodSearch.brandName("hebrew-national"), "Hebrew National")
        XCTAssertEqual(FoodSearch.brandName("tyson"), "Tyson")
        XCTAssertEqual(FoodSearch.brandName("BROOKLYN"), "Brooklyn")
        XCTAssertEqual(FoodSearch.brandName("Ball Park"), "Ball Park")
    }

    func testNameThatIsOnlyTheBrandStays() {
        XCTAssertEqual(FoodSearch.displayName("Nutella", brand: "nutella"), "Nutella")
    }

    func testDuplicatesMergeAcrossCaseAndPunctuation() {
        func item(_ n: String) -> FoodItem { FoodItem(n: n, c: 100, p: 1, f: 1, cb: 1, pd: nil, pg: nil) }
        let merged = FoodSearchService.merge([item("Beef Franks — Hebrew National")],
                                             [item("Beef franks - Hebrew National")], query: "franks")
        XCTAssertEqual(merged.count, 1)
    }
}
