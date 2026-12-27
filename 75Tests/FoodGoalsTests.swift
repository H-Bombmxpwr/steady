import HealthKit
import UIKit
import XCTest
@testable import _5

final class FoodGoalsTests: XCTestCase {
    private func setup(_ mode: AppMode = .weightLoss) -> (Plan, UserProfile) {
        let plan = Plan(startDate: Date().addingTimeInterval(-5 * 86400), startingWeight: 200, goalWeight: 180,
                        paceLbsPerWeek: 1, proteinTargetGrams: 150)
        let profile = UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!,
                                  heightInches: 70, sex: .male, activityLevel: .moderate)
        profile.mode = mode
        return (plan, profile)
    }
    private func date(_ weekday: Int) -> Date {
        Calendar.current.nextDate(after: Date(), matching: DateComponents(hour: 0, weekday: weekday), matchingPolicy: .nextTime)!
    }

    // MARK: Goals

    func testNothingSetChangesNothing() {
        let (plan, profile) = setup()
        let t = CalorieEngine.targets(profile: profile, plan: plan, on: date(7))
        XCTAssertNil(t.carbGrams); XCTAssertNil(t.fatGrams); XCTAssertFalse(t.netCarbs)
        XCTAssertNil(plan.macroGoalsData)
    }

    func testOneGoalLeavesTheRestToTheOther() {
        let (plan, profile) = setup()
        plan.macroGoals.carbs = 100
        let t = CalorieEngine.targets(profile: profile, plan: plan, on: date(3))
        XCTAssertEqual(t.carbGrams, 100)
        XCTAssertEqual(Double(t.proteinGrams * 4 + 400 + t.fatGrams! * 9), Double(t.calories), accuracy: 5)
        XCTAssertFalse(t.netCarbs)
        plan.macroGoals.netCarbs = true
        XCTAssertTrue(CalorieEngine.targets(profile: profile, plan: plan, on: date(3)).netCarbs)
    }

    func testADayShiftsTheLearnedBudgetAndOnlyThatDay() {
        let (plan, profile) = setup()
        plan.calorieBudgetOverride = 2000
        plan.macroGoals.set(.init(calorieShift: 400, protein: 180), on: 7)
        let sat = CalorieEngine.targets(profile: profile, plan: plan, on: date(7))
        XCTAssertEqual(sat.calories, 2400); XCTAssertEqual(sat.proteinGrams, 180)
        XCTAssertEqual(CalorieEngine.targets(profile: profile, plan: plan, on: date(3)).calories, 2000)
        XCTAssertEqual(CalorieEngine.targets(profile: profile, plan: plan).calories, 2000, "the usual budget, no day in particular")
        plan.calorieBudgetOverride = 2100
        XCTAssertEqual(CalorieEngine.targets(profile: profile, plan: plan, on: date(7)).calories, 2500)
        XCTAssertEqual(plan.macroGoals.averageShift, 57)
        plan.macroGoals.set(.init(), on: 7)
        XCTAssertNil(plan.macroGoalsData, "back to automatic leaves nothing behind")
    }

    func testACutStopsAtTheFloor() {
        let (plan, profile) = setup()
        plan.calorieBudgetOverride = 1700
        plan.macroGoals.set(.init(calorieShift: -800), on: 2)
        XCTAssertEqual(CalorieEngine.targets(profile: profile, plan: plan, on: date(2)).calories, 1500)
        plan.calorieBudgetOverride = 1300
        XCTAssertEqual(CalorieEngine.targets(profile: profile, plan: plan, on: date(2)).calories, 1300, "a cut never raises it")
    }

    func testAthleteCardAndTargetsAgree() {
        let (plan, profile) = setup(.athlete)
        plan.macroGoals.carbs = 300
        plan.macroGoals.set(.init(calorieShift: 200, fat: 90), on: 4)
        let day = date(4)
        let t = CalorieEngine.targets(profile: profile, plan: plan, on: day)
        let a = CalorieEngine.athleteTargets(profile: profile, plan: plan, on: day)
        XCTAssertEqual([t.calories, t.proteinGrams, t.carbGrams, t.fatGrams], [a.calories, a.proteinGrams, a.carbGrams, a.fatGrams])
        XCTAssertEqual([t.carbGrams, t.fatGrams], [300, 90])
    }

    func testNetCarbsInTheDaySummary() {
        let day = DayLog(date: Date())
        day.foods = [FoodLog(name: "Beans", calories: 200, proteinGrams: 12, facts: NutritionFacts(carbsGrams: 40, fiberGrams: 15))]
        let s = DaySummary(day: day, targets: DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 90, carbGrams: 50, fatGrams: 100, netCarbs: true))
        XCTAssertEqual(s.carbs.grams, 25); XCTAssertEqual(s.carbs.name, "Net carbs")
    }

    // MARK: Barcodes

    func testBarcodeForms() {
        XCTAssertEqual(BarcodeLookup.forms(of: "0016000275287"),
                       ["0016000275287", "016000275287", "00016000275287", "16000275287"])
        XCTAssertEqual(BarcodeLookup.expandedUPCE("04252614"), "042100005264")
        XCTAssertNil(BarcodeLookup.expandedUPCE("04252615"), "an EAN-8 isn't a UPC-E")
        XCTAssertNil(BarcodeLookup.expandedUPCE("40170725"))
    }

    func testUSDABarcodeTakesOnlyTheExactProduct() {
        let json = """
        {"foods":[{"description":"OTHER 16000275287","gtinUpc":"00099999999999","foodNutrients":[{"nutrientNumber":"208","value":100}]},
                  {"description":"CHEERIOS","gtinUpc":"00016000275287","servingSize":39,"servingSizeUnit":"MG",
                   "foodNutrients":[{"nutrientNumber":"208","value":360},{"nutrientNumber":"203","value":12}]}]}
        """
        let item = FoodDataCentral.food(barcodes: BarcodeLookup.forms(of: "016000275287"), in: Data(json.utf8))
        XCTAssertEqual(item?.c, 360); XCTAssertEqual(item?.pg, 39)
        XCTAssertNil(FoodDataCentral.food(barcodes: ["123"], in: Data(json.utf8)))
    }

    func testAnEnteredBarcodeIsKnownNextTime() async throws {
        let saved = UserDefaults.standard.data(forKey: "food.barcodes")
        defer { UserDefaults.standard.set(saved, forKey: "food.barcodes") }
        let log = FoodLog(name: "Local granola", calories: 230, proteinGrams: 5, grams: 50)
        BarcodeLookup.remember(FoodItem(log: log), for: "999000111222")
        let item = try await BarcodeLookup.find("0999000111222")
        XCTAssertEqual(item?.name, "Local granola")
        XCTAssertEqual(item?.calories(grams: 50), 230)

        // Two servings logged is still one serving next time.
        let two = FoodItem(log: FoodLog(name: "Bar", calories: 400, proteinGrams: 20, facts: NutritionFacts(carbsGrams: 60)), servings: 2)
        XCTAssertEqual(two.calories(grams: two.pg ?? 0), 200)
        XCTAssertEqual(two.facts(grams: two.pg ?? 0).carbsGrams, 30)
        let weighed = FoodItem(log: FoodLog(name: "Bar", calories: 400, proteinGrams: 20, grams: 100), servings: 2)
        XCTAssertEqual(weighed.pg, 50)
        XCTAssertEqual(weighed.calories(grams: 50), 200)
    }

    // MARK: Labels

    private let usLabel = ["Nutrition Facts", "8 servings per container", "Serving size 2/3 cup (55g)", "Amount per serving", "Calories 230",
                           "% Daily Value*", "Total Fat 8g 10%", "Saturated Fat 1g 5%", "Trans Fat 0g", "Cholesterol 0mg 0%", "Sodium 160mg 7%",
                           "Total Carbohydrate 37g 13%", "Dietary Fiber 4g 14%", "Total Sugars 12g", "Includes 10g Added Sugars 20%", "Protein 3g",
                           "Vitamin D 2mcg 10%", "Calcium 260mg 20%", "Iron 8mg 45%", "Potassium 240mg 6%",
                           "2,000 calories a day is used for general nutrition advice."]
    private func checkUS(_ l: NutritionLabelReader.Label?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(l?.calories, 230, file: file, line: line)
        XCTAssertEqual(l?.protein, 3, file: file, line: line)
        XCTAssertEqual(l?.grams, 55, file: file, line: line)
        XCTAssertEqual(l?.facts, NutritionFacts(carbsGrams: 37, fatGrams: 8, saturatedFatGrams: 1, sodiumMg: 160, fiberGrams: 4, sugarGrams: 12,
                                               addedSugarGrams: 10, potassiumMg: 240, calciumMg: 260, ironMg: 8), file: file, line: line)
        XCTAssertEqual(l?.looksOff, false, file: file, line: line)
    }

    func testUSLabel() { checkUS(NutritionLabelReader.parse(usLabel)) }

    func testUsualMisreads() {
        let l = NutritionLabelReader.parse(["Calories", "150", "Total Fat 89 10%", "Trans Fat Og", "Total Carb. 1O g", "Protein less than 1g"])
        XCTAssertEqual(l?.calories, 150); XCTAssertEqual(l?.facts.fatGrams, 8)
        XCTAssertEqual(l?.facts.transFatGrams, 0); XCTAssertEqual(l?.facts.carbsGrams, 10); XCTAssertEqual(l?.protein, 1)
    }

    func testEuropeanLabel() {
        let l = NutritionLabelReader.parse(["Typical values per 100g per 30g", "Energy 1046kJ / 250kcal 75kcal", "Fat 10g 3g", "of which saturates 3,5g 1g",
                                            "Carbohydrate 30g 9g", "of which sugars 5g 1.5g", "Fibre 2g", "Protein 9g 2.7g", "Salt 1,2g 0.36g"])
        XCTAssertEqual(l?.calories, 250); XCTAssertEqual(l?.per100g, true); XCTAssertEqual(l?.grams, 100)
        XCTAssertEqual(l?.facts.fatGrams, 10); XCTAssertEqual(l?.facts.saturatedFatGrams, 3.5)
        XCTAssertEqual(l?.facts.sugarGrams, 5); XCTAssertEqual(l?.facts.sodiumMg ?? 0, 480, accuracy: 0.1)
    }

    func testNotALabel() {
        XCTAssertNil(NutritionLabelReader.parse(["Burn 500 calories", "Join today"]))
        XCTAssertNil(NutritionLabelReader.parse([]))
    }

    /// Through the real text recognizer, laid out in columns like a real one.
    func testReadsADrawnLabel() async {
        let rows = usLabel.dropLast()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1500)).image { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 1500))
            for (i, row) in rows.enumerated() {
                let y = CGFloat(40 + i * 70), big = row.hasPrefix("Calories")
                func draw(_ s: String, _ x: CGFloat, _ size: CGFloat, _ y: CGFloat) {
                    (s as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold)])
                }
                var words = row.split(separator: " ").map(String.init)
                if big { draw("Calories", 40, 44, y); draw("230", 700, 60, y - 10); continue }
                if words.last?.hasSuffix("%") == true { draw(words.removeLast(), 760, 34, y) }
                draw(words.joined(separator: " "), 40, 34, y)
            }
        }
        checkUS(await NutritionLabelReader.read(image))
    }

    // MARK: Health and copying

    func testHealthGetsWhatIsKnown() {
        let s = HealthKitService.samples(of: NutritionFacts(carbsGrams: 40, sodiumMg: 900), at: Date())
        XCTAssertEqual(s.count, 2, "unknown nutrients aren't written as zero")
        XCTAssertEqual(s.last?.quantity.doubleValue(for: .gram()) ?? 0, 0.9, accuracy: 0.0001)
    }

    func testCopyingToSeveralDays() {
        let (plan, _) = setup()
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        let day = DayLog(date: today)
        plan.days.append(day)
        let oats = FoodLog(name: "Oats", calories: 300, proteinGrams: 10, meal: .breakfast, facts: NutritionFacts(carbsGrams: 50))
        day.foods.append(oats)
        let targets = (1...3).map { cal.date(byAdding: .day, value: $0, to: today)! }
        for d in targets { plan.transferFoods([oats], from: day, to: .breakfast, on: d, copy: true) }
        XCTAssertEqual(targets.compactMap { plan.dayLog(on: $0)?.foods.first?.carbsGrams }, [50, 50, 50])
        XCTAssertEqual(day.foods.count, 1)
    }
}
