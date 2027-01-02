import SwiftUI
import SwiftData

/// The general-health dashboard.
///
/// Neither of the other two fits someone who isn't chasing a number. There's
/// no deficit to defend and no session to fuel, so this one opens on the day
/// itself — what you ate, how well you ate it, whether you moved — and keeps
/// the scale as a quiet trend further down.
struct GeneralHealthDashboardView: View {
    @Environment(\.modelContext) private var context

    var plan: Plan
    var profile: UserProfile

    @AppStorage(Fasting.enabledKey) private var fastingEnabled = false
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false

    private var targets: TargetBook { TargetBook(profile: profile, plan: plan) }

    private var cards: [DashCard] {
        var c: [DashCard] = [.today, .health, .friends, .sleep, .movement]
        if !Intervals.shared.load.isEmpty { c.append(.form) }
        if profile.cycleTracking { c.append(.cycle) }
        if fastingEnabled { c.append(.fasting) }
        return c + [.discover, .weight, .week, .milestones]
    }

    var body: some View {
        DashboardShell(plan: plan, profile: profile, cards: cards, line: { _ in encouragement }) {
            EmptyView()
        } card: { card, today in
            switch card {
            case .today:
                TodayCard(day: ensureDay(plan: plan, date: today),
                          targets: CalorieEngine.targets(profile: profile, plan: plan, on: today), plan: plan)
            case .health: GeneralHealthCard(plan: plan, day: ensureDay(plan: plan, date: today))
            case .friends: FriendsCard(plan: plan, profile: profile)
            case .discover: DiscoverDashCard(plan: plan, profile: profile)
            case .sleep: SleepCard(plan: plan, profile: profile)
            case .movement: MovementCard(plan: plan, day: ensureDay(plan: plan, date: today))
            case .form: FormCard(plan: plan, profile: profile)
            case .cycle: CycleCard(plan: plan)
            case .fasting: FastingCard(plan: plan)
            case .weight:
                if hideWeight {
                    HiddenWeightSection { WeightTrendCard(plan: plan) }
                } else {
                    WeightTrendCard(plan: plan)
                }
            case .week:
                InsightCard(insight: CalorieEngine.weeklyInsight(plan: plan, targets: targets),
                            showsWeight: !hideWeight)
            case .milestones: MilestonesCard(plan: plan, profile: profile)
            default: EmptyView()
            }
        }
        .task {
            if await HealthKitService.shared.importExternalWorkouts(into: plan) > 0 {
                try? context.save()
            }
        }
    }

    /// One line under the header. Nothing here congratulates a number going
    /// down — that isn't what this mode is for.
    private var encouragement: String {
        let stats = CalorieEngine.streakStats(plan: plan, targets: targets)
        var lines: [String] = []
        if stats.current >= 3 {
            lines.append("\(stats.current) days in a row.")
        }
        if stats.consistency >= 0.7, stats.daysTracked >= 14 {
            lines.append("You've logged \(Int(stats.consistency * 100))% of days.")
        }
        if lines.isEmpty {
            lines.append(stats.daysTracked == 0 ? "Log a meal to get started."
                         : "\(stats.daysTracked) day\(stats.daysTracked == 1 ? "" : "s") logged so far.")
        }

        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        return lines[dayOfYear % lines.count]
    }
}

// MARK: - Movement

/// Movement without a training plan attached: did you move today, and how
/// much have you moved this week. Deliberately not scored against a target —
/// there's no plan to fall behind on.
struct MovementCard: View {
    let plan: Plan
    let day: DayLog

    private var week: [DayLog] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekAgo = cal.date(byAdding: .day, value: -6, to: today)!
        return plan.days.filter { $0.date >= weekAgo && $0.date <= today }
    }

    var body: some View {
        Card(title: "Movement", icon: "figure.walk", tint: Theme.workoutTint) {
            let minutes = week.reduce(0) { $0 + $1.workoutMinutes }
            let days = week.filter { !$0.workouts.isEmpty }.count

            HStack(spacing: 18) {
                stat("\(day.workoutMinutes)", "min today")
                stat("\(minutes)", "min, 7 days")
                stat("\(days)/7", "days active")
            }

            // 150 min/week of moderate activity is the WHO's adult floor —
            // shown as context, not as a goal you can fail.
            Text(minutes >= 150
                 ? "Past 150 minutes this week — the usual weekly guideline for adults."
                 : "\(max(0, 150 - minutes)) minutes short of the 150-a-week guideline. Walking counts.")
                .font(.caption)
                .foregroundStyle(Theme.textDim)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(.title3).bold())
            Text(label).font(.caption2).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - General health add-on

/// The nutrition-quality numbers that neither a deficit nor a training plan
/// will surface on their own. The heart of general-health mode, and an opt-in
/// add-on card on the other two dashboards.
struct GeneralHealthCard: View {
    let plan: Plan
    let day: DayLog

    var body: some View {
        Card(title: "General Health", icon: "heart.text.square.fill", tint: Theme.supplementTint) {
            let facts = day.totalFacts
            HStack(spacing: 14) {
                metric("Fiber", "\(Int(facts.fiberGrams.rounded()))g", target: "30g",
                       good: facts.fiberGrams >= 25)
                metric("Sodium", "\(Int(facts.sodiumMg.rounded()))mg", target: "2300mg",
                       good: facts.sodiumMg <= 2300)
                metric("Added sugar", "\(Int(facts.addedSugarGrams.rounded()))g", target: "<36g",
                       good: facts.addedSugarGrams <= 36)
            }
            if let labs = plan.latestLabs {
                Text("Last panel \(labs.date.formatted(.dateTime.month(.abbreviated).day().year()))")
                    .font(.caption2)
                    .foregroundStyle(Theme.textDim)
            }
        }
    }

    private func metric(_ label: String, _ value: String, target: String, good: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(.subheadline).bold())
                .foregroundStyle(good ? Theme.accent : Theme.warn)
            Text(label).font(.caption2).foregroundStyle(Theme.textDim)
            Text(target).font(.caption2).foregroundStyle(Theme.textDim.opacity(0.7))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
