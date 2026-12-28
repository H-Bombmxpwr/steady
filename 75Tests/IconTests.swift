import XCTest
@testable import _5

final class IconTests: XCTestCase {
    /// A missing drawing, or one without the large size, shows as nothing.
    func testEachIconHasItsDrawing() {
        for (name, asset) in SteadyIcon.drawn {
            for scale in [UIImage.SymbolScale.small, .medium, .large] {
                let image = UIImage(named: asset, in: .main, with: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular, scale: scale))
                XCTAssertGreaterThan(image?.size.width ?? 0, 5, "\(name) → \(asset)")
            }
        }
    }

    func testNames() {
        XCTAssertEqual(SteadyIcon.asset(for: "drop.fill"), "water")
        XCTAssertEqual(SteadyIcon.asset(for: "drop"), "water")
        XCTAssertNil(SteadyIcon.asset(for: "chevron.right"))
        for meal in Meal.allCases { XCTAssertNotNil(SteadyIcon.asset(for: meal.icon), meal.label) }
        for kind in WorkoutCategory.allCases { XCTAssertNotNil(SteadyIcon.asset(for: kind.icon), kind.label) }
    }
}
