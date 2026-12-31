import XCTest
@testable import _5

final class UnitsTests: XCTestCase {
    override func tearDown() { UnitSettings.shared.use(metric: false) }

    private func metric() { UnitSettings.shared.use(metric: true) }

    func testNothingChangesInPoundsAndOunces() {
        UnitSettings.shared.use(metric: false)
        XCTAssertEqual(Units.weight(182.4), "182.4 lb")
        XCTAssertEqual(Units.lift(135), "135 lb")
        XCTAssertEqual(Units.water(8), "8 oz")
        XCTAssertEqual(Units.waterGoal(96), "96 oz")
        XCTAssertEqual(Units.perHour(24), "24 oz/hr")
        XCTAssertEqual(Units.temperature(72), "72°F")
        XCTAssertEqual(Units.distance(3.1), "3.1 mi")
        XCTAssertEqual(Units.weightChange(-1.2), "-1.2")
        XCTAssertEqual(Units.weightChange(0.01), "0.0")
        XCTAssertEqual(Units.pace(1.5), "1.5 lb / week")
    }

    func testMetric() {
        metric()
        XCTAssertEqual(Units.weight(Units.storedWeight(82.5)), "82.5 kg")
        XCTAssertEqual(Units.lift(Units.storedWeight(61.25)), "61.25 kg")
        XCTAssertEqual(Units.water(Units.storedWater(ml: 250)), "250 ml")
        XCTAssertEqual(Units.temperature(212), "100°C")
        XCTAssertEqual(Units.distance(Units.storedDistance(5)), "5 km")
        XCTAssertEqual(Units.length(Units.storedLength(81)), "81 cm")
    }

    /// Whatever's typed comes back as typed, for every weight someone may type.
    func testTypedWeightsComeBackAsTyped() {
        metric()
        for tenth in 300...2500 {
            let typed = Double(tenth) / 10
            XCTAssertEqual(Double(Units.weightField(Units.storedWeight(typed))), typed)
        }
    }

    /// Whole ounces alone made four 250 ml glasses into 946 ml.
    func testGlassesInMillilitersAddUp() {
        metric()
        let day = DayLog(date: Date())
        for _ in 0..<4 { day.addWater(Units.storedWater(ml: 250)) }
        XCTAssertEqual(Units.waterTotal(day.water), "1 L")
        day.addWater(-Units.storedWater(ml: 250))
        XCTAssertEqual(Units.waterTotal(day.water), "0.75 L")
        day.addWater(-100)
        XCTAssertEqual(day.water, 0)
    }

    /// Every goal the stepper offers: shown as picked, and met by drinking it.
    func testDrinkingTheGoalMeetsIt() {
        metric()
        for ml in stride(from: 1000, through: 7500, by: 250) {
            let goal = Units.goalOunces(ml: ml)
            XCTAssertEqual(Units.goalML(goal), ml)
            let day = DayLog(date: Date())
            for _ in 0..<(ml / 250) { day.addWater(Units.storedWater(ml: 250)) }
            XCTAssertGreaterThanOrEqual(day.waterOunces, goal, "\(ml)")
        }
    }

    func testTheGlassSizeKeepsItsMilliliters() {
        metric()
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        XCTAssertEqual(plan.waterStep, 8)
        plan.waterStep = Units.storedWater(ml: 330)
        XCTAssertEqual(Units.water(plan.waterStep), "330 ml")
    }

    /// Kilograms go up in kilogram plates, and a hit at the target counts.
    @MainActor func testTheWaterButtonStaysRound() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        plan.waterStep = 8
        metric()
        plan.roundWaterStep()
        XCTAssertEqual(Units.water(plan.waterStep), "250 ml")
        UnitSettings.shared.use(metric: false)
        plan.roundWaterStep()
        XCTAssertEqual(Units.water(plan.waterStep), "8 oz")
    }

    func testProgressionInKilograms() {
        metric()
        XCTAssertEqual(Units.lift(Progression.defaultIncrement(for: nil)), "2.5 kg")
        let target = Units.storedWeight(60)
        let session = Progression.Session(date: Date(), sets: (0..<3).map { _ in .init(reps: 5, weight: target) })
        let next = Progression.suggest(sets: 3, reps: 5, weight: target, increment: Units.storedWeight(2.5), last: session)
        XCTAssertEqual(next.verdict, .ready)
        XCTAssertEqual(next.note, "Hit all 3×5 at 60 kg — go to 62.5 kg.")
        let done = Progression.Session(date: Date(), sets: (0..<3).map { _ in .init(reps: 5, weight: Units.storedWeight(62.5)) })
        XCTAssertEqual(Progression.suggest(sets: 3, reps: 5, weight: next.weight, increment: 5, last: done).verdict, .ready)
    }

    func testPeopleAlreadyUsingSteadyKeepTheirUnits() {
        let name = "UnitsTests.\(UUID().uuidString)", store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let fresh = UnitSettings(defaults: store, system: .metric)
        XCTAssertEqual(fresh.weight, .kg)
        XCTAssertEqual(UnitSettings(defaults: store, system: .uk).distance, .mi)
        fresh.settle(wasUsingSteady: true)
        XCTAssertEqual(UnitSettings(defaults: store, system: .metric).weight, .lb)
        fresh.use(metric: true)
        fresh.settle(wasUsingSteady: true)
        XCTAssertEqual(fresh.weight, .kg, "a choice already made is kept")
    }

    func testOneSystemOrAMix() {
        let units = UnitSettings(defaults: nil, system: .us)
        XCTAssertEqual(units.isMetric, false)
        units.use(metric: true)
        XCTAssertEqual(units.isMetric, true)
        units.distance = .mi
        XCTAssertNil(units.isMetric)
    }

    func testSplitsByTheKilometer() {
        XCTAssertGreaterThan(WorkoutRecording.sample(minutes: 40).splits(every: 1 / 1.609344).count, WorkoutRecording.sample(minutes: 40).splits().count)
    }
}
