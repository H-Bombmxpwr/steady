import XCTest
@testable import _5

final class FoodUnitsTests: XCTestCase {

    func testServingGramsParsing() {
        XCTAssertEqual(FoodMeasure.grams(inServingSize: "1 tortilla (45 g)"), 45)
        XCTAssertEqual(FoodMeasure.grams(inServingSize: "30g"), 30)
        XCTAssertEqual(FoodMeasure.grams(inServingSize: "2 tbsp (32 g)"), 32)
        XCTAssertEqual(FoodMeasure.grams(inServingSize: "1 cup (240 ml)"), 240)
        XCTAssertEqual(FoodMeasure.grams(inServingSize: "1,5 g"), 1.5)
        XCTAssertNil(FoodMeasure.grams(inServingSize: "1 cup"))
        XCTAssertNil(FoodMeasure.grams(inServingSize: nil))
    }

    func testCupParsing() {
        XCTAssertEqual(FoodMeasure.cups(inServingSize: "1 cup (240 ml)"), 1)
        XCTAssertEqual(FoodMeasure.cups(inServingSize: "1/2 cup (45 g)"), 0.5)
        XCTAssertEqual(FoodMeasure.cups(inServingSize: "0.75 cups"), 0.75)
        XCTAssertNil(FoodMeasure.cups(inServingSize: "2 tbsp"))
    }

    func testTortillaDefaultsToOneTortilla() {
        // No serving size from the source: a common-food guess.
        let guess = FoodMeasure.serving(name: "Flour Tortillas", description: nil, grams: nil)
        XCTAssertEqual(guess?.grams, 45)
        XCTAssertEqual(guess?.guessed, true)
        // The source's own serving wins.
        let real = FoodMeasure.serving(name: "Flour Tortillas", description: "1 tortilla (49 g)", grams: 49)
        XCTAssertEqual(real, FoodMeasure.Serving(label: "1 tortilla (49 g)", grams: 49, guessed: false))
        // Not a unit food: nothing to guess.
        XCTAssertNil(FoodMeasure.serving(name: "Olive oil", description: nil, grams: nil))
        XCTAssertNil(FoodMeasure.serving(name: "Orange juice", description: nil, grams: nil))
    }

    func testCupsFromDescriptionThenTable() {
        let fromLabel = FoodMeasure.gramsPerCup(name: "Granola", description: "1/2 cup (60 g)", servingGrams: 60)
        XCTAssertEqual(fromLabel?.grams, 120)
        XCTAssertEqual(fromLabel?.guessed, false)
        XCTAssertEqual(FoodMeasure.gramsPerCup(name: "Cooked white rice", description: nil, servingGrams: nil)?.grams, 158)
        XCTAssertNil(FoodMeasure.gramsPerCup(name: "Chicken breast", description: nil, servingGrams: nil))
    }

    func testKinds() {
        XCTAssertEqual(FoodMeasure.kind(of: "Grilled chicken breast"), .meat)
        XCTAssertEqual(FoodMeasure.kind(of: "93% lean ground turkey"), .meat)
        XCTAssertEqual(FoodMeasure.kind(of: "Jasmine rice"), .grain)
        XCTAssertEqual(FoodMeasure.kind(of: "Flour tortilla"), .other)
    }

    func testSavedMealSignatureIgnoresOrderAndCase() {
        let a = SavedMeal.signature(of: [("Eggs", 140, 12), ("Toast", 80, 3)])
        let b = SavedMeal.signature(of: [("toast", 80, 3), ("eggs ", 140, 12)])
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, SavedMeal.signature(of: [("Eggs", 140, 12)]))
    }
}
