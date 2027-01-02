import SwiftData
import XCTest
@testable import _5

/// What's saved belongs to the screen's thread. Reading it from another while
/// the screen does crashed the app (2.3, in the calendar and the dashboard).
@MainActor final class MainThreadTests: XCTestCase {
    private func store() throws -> ModelContainer {
        let schema = Schema(PersistenceController.models)
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let today = Calendar.current.startOfDay(for: Date())
        let plan = Plan(startDate: today, startingWeight: 200, goalWeight: 180, paceLbsPerWeek: 1, proteinTargetGrams: 144)
        container.mainContext.insert(plan)
        for n in 0..<150 {
            let day = DayLog(date: Calendar.current.date(byAdding: .day, value: -n, to: today)!)
            day.sleepTyped = 7
            plan.days.append(day)
            for _ in 0..<3 { day.foods.append(FoodLog(name: "Oats", calories: 300, proteinGrams: 10)) }
        }
        try container.mainContext.save()
        return container
    }

    func testSleepAndHealthStayOffTheScreensData() async throws {
        let container = try store()
        for _ in 0..<15 {
            // Nothing's loaded yet in a new one, as when the app opens.
            let context = ModelContext(container)
            let plan = try XCTUnwrap(context.fetch(FetchDescriptor<Plan>()).first)
            let day = try XCTUnwrap(plan.days.first)
            let work = (0..<4).map { _ in Task {
                await HealthKitService.shared.bringInSleep(for: plan)
                await HealthKitService.shared.syncDay(day)
            } }
            for _ in 0..<5 {
                await Task.yield()
                XCTAssertEqual(plan.days.reduce(0) { $0 + $1.foodCalories }, 150 * 900)
            }
            for w in work { await w.value }
        }
    }
}
