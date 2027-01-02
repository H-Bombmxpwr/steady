import AppIntents
import SwiftData
import WidgetKit
import Foundation

// MARK: - Intents ("Hey Siri, log water in 75")

/// Adds one bottle/step of water to today — same as the widget button.
struct QuickLogWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Water"
    static var description = IntentDescription("Adds one bottle/step of water to today's log.")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first else {
            return .result(dialog: "Set up your plan in the app first.")
        }
        let day = ensureDay(plan: plan, date: Date())
        day.addWater(plan.waterStep)
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        NotificationManager.updateStreakGuard(plan: plan)
        return .result(dialog: "Added \(Units.water(plan.waterStep)). \(Units.waterTotal(day.water)) today.")
    }
}

/// Describe a meal by voice; it's itemized with full nutrition and logged
/// to the current meal of the day.
struct LogMealIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a Meal"
    static var description = IntentDescription("Describe what you ate and it's logged with full nutrition.")

    @Parameter(title: "What did you eat?",
               requestValueDialog: "What did you eat?")
    var mealDescription: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first else {
            return .result(dialog: "Set up your plan in the app first.")
        }
        let breakdown: AIFoodEstimator.MealBreakdown
        do {
            breakdown = try await MealEstimates.meal(mealDescription, history: []).meal
        } catch {
            return .result(dialog: "Couldn't estimate that meal — check your connection and try again.")
        }
        let day = ensureDay(plan: plan, date: Date())
        let meal = plan.suggestedMeal(for: day)
        for item in breakdown.items {
            day.addFood(FoodLog(name: item.name,
                                calories: item.calories,
                                proteinGrams: item.proteinGrams,
                                grams: item.grams,
                                source: "ai",
                                density: item.density,
                                facts: item.facts),
                        meal: meal)
        }
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        NotificationManager.updateStreakGuard(plan: plan)
        let missed = breakdown.missing.isEmpty ? "" : " No match for \(breakdown.missing.formatted(.list(type: .and)))."
        let cal = breakdown.items.reduce(0) { $0 + $1.calories }
        let protein = breakdown.items.reduce(0) { $0 + $1.proteinGrams }
        return .result(dialog: """
        Logged \(breakdown.items.count) item\(breakdown.items.count == 1 ? "" : "s") \
        to \(meal.label.lowercased()) — \(cal) calories, \(protein) grams of protein.\(missed)
        """)
    }
}

/// The next meal or workout on the day plan, said out loud.
struct WhatsNextIntent: AppIntent {
    static var title: LocalizedStringResource = "What's Next"
    static var description = IntentDescription("Says the next meal or workout on your day plan.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first,
              let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first else {
            return .result(dialog: "Set up your plan in the app first.")
        }
        return .result(dialog: "\(Self.sentence(plan: plan, profile: profile))")
    }

    @MainActor
    static func sentence(plan: Plan, profile: UserProfile, now: Date = Date()) -> String {
        if let next = plan.stops(on: now, profile: profile, now: now).first {
            return "\(next.title) at \(next.time). \(next.detail.replacingOccurrences(of: " · ", with: ", "))."
        }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now
        guard let first = plan.stops(on: tomorrow, profile: profile, now: tomorrow).first else { return "Nothing left on today's plan." }
        return "Nothing left today. Tomorrow starts with \(first.title) at \(first.time)."
    }
}

/// Jumps straight into today's log.
struct OpenTodayIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Today"
    static var description = IntentDescription("Opens today's log.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "seventyfive://today")!))
    }
}

// MARK: - Shortcut phrases

struct SeventyFiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: QuickLogWaterIntent(),
                    phrases: ["Log water in \(.applicationName)",
                              "Add water in \(.applicationName)"],
                    shortTitle: "Log Water",
                    systemImageName: "drop.fill")
        AppShortcut(intent: LogMealIntent(),
                    phrases: ["Log a meal in \(.applicationName)",
                              "Log food in \(.applicationName)"],
                    shortTitle: "Log Meal",
                    systemImageName: "fork.knife")
        AppShortcut(intent: WhatsNextIntent(),
                    phrases: ["What's next in \(.applicationName)",
                              "What do I eat next in \(.applicationName)"],
                    shortTitle: "What's Next",
                    systemImageName: "arrow.forward.circle")
        AppShortcut(intent: OpenTodayIntent(),
                    phrases: ["Open today in \(.applicationName)"],
                    shortTitle: "Today",
                    systemImageName: "square.and.pencil")
    }
}
