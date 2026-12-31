import Foundation
import SwiftData

extension TrainingReport {
    /// Meals, food and sleep, each only when its switch is on. For the server
    /// alone: none of it may go to iCloud.
    @MainActor mutating func add(_ shares: CoachShares, plan: Plan, now: Date = Date()) {
        guard let context = plan.modelContext else { return }
        let cal = Calendar.current, today = cal.startOfDay(for: now)
        guard let first = cal.date(byAdding: .day, value: -Self.foodBack, to: today), let last = cal.date(byAdding: .day, value: Self.foodAhead, to: today) else { return }
        let days = plan.days.filter { $0.date >= first && $0.date <= today }.sorted { $0.date < $1.date }
        if shares.meals {
            let all = (try? context.fetch(FetchDescriptor<MealAssignment>(predicate: #Predicate { $0.date >= today && $0.date <= last }, sortBy: [SortDescriptor(\.date)]))) ?? []
            planned = all.filter { $0.statusRaw == AssignmentStatus.planned.rawValue }.map { PlannedMeal(day: DayKey.string($0.date), meal: $0.label, name: $0.title) }
        }
        if shares.food, let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first {
            let book = TargetBook(profile: profile, plan: plan)
            eaten = days.filter { $0.totalCalories > 0 }.map { d in
                let goal = book.targets(on: d.date), facts = d.totalFacts
                return EatenDay(day: DayKey.string(d.date), calories: d.totalCalories, protein: d.totalProtein, carbs: facts.carbsGrams, fat: facts.fatGrams,
                                goalCalories: goal.calories, goalProtein: goal.proteinGrams,
                                foods: d.foods.sorted { $0.occurredAt < $1.occurredAt }.map { EatenFood(name: $0.name, meal: $0.meal?.label, calories: $0.calories, protein: $0.proteinGrams) })
            }
        }
        if shares.sleep {
            sleep = Dictionary(days.compactMap { d in d.sleepHours.map { (DayKey.string(d.date), ($0 * 10).rounded() / 10) } }, uniquingKeysWith: { a, _ in a })
        }
    }
}
