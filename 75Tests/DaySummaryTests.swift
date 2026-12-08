import XCTest
@testable import _5

final class DaySummaryTests: XCTestCase {
    func testCaloriesLeftAndSources() {
        let s = DaySummary(goal: 2100, food: 1640, alcohol: 150, quickAdd: 50, proteinGrams: 150,
                           facts: NutritionFacts(carbsGrams: 190, fatGrams: 54), proteinTarget: 180)
        XCTAssertEqual(s.eaten, 1840)
        XCTAssertEqual(s.left, 260)
        let over = DaySummary(goal: 1800, food: 2000, alcohol: 0, quickAdd: 0, proteinGrams: 0,
                              facts: NutritionFacts(), proteinTarget: 150)
        XCTAssertEqual(over.left, -200)
    }

    func testDefaultMacroSplit() {
        let t = DaySummary.macroTargets(calories: 2000, protein: 150, carbs: nil, fat: nil)
        XCTAssertEqual(t.fat, 2000 * 0.3 / 9, accuracy: 0.001)
        XCTAssertEqual(t.carbs, (2000 - 600 - 600) / 4, accuracy: 0.001)
        let athlete = DaySummary.macroTargets(calories: 3000, protein: 160, carbs: 400, fat: 80)
        XCTAssertEqual(athlete.carbs, 400)
        XCTAssertEqual(athlete.fat, 80)
    }

    func testPercentOfCaloriesAddsUp() {
        let s = DaySummary(goal: 2000, food: 1500, alcohol: 0, quickAdd: 0, proteinGrams: 100,
                           facts: NutritionFacts(carbsGrams: 150, fatGrams: 50), proteinTarget: 150)
        // 400 + 600 + 450 = 1450 kcal
        XCTAssertEqual(s.percentOfCalories(s.protein), 28)
        XCTAssertEqual(s.percentOfCalories(s.carbs), 41)
        XCTAssertEqual(s.percentOfCalories(s.fat), 31)
        XCTAssertEqual(s.protein.progress, 100.0 / 150, accuracy: 0.0001)
    }

    func testEmptyDayIsZeroNotNaN() {
        let s = DaySummary(goal: 2000, food: 0, alcohol: 0, quickAdd: 0, proteinGrams: 0,
                           facts: NutritionFacts(), proteinTarget: 0)
        XCTAssertEqual(s.percentOfCalories(s.fat), 0)
        XCTAssertEqual(s.protein.progress, 0)
    }
}
