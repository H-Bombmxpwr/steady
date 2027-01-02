import SwiftUI
import SwiftData
import Charts

/// The athlete dashboard. Where the weight-loss dashboard opens on a weight
/// trend and a budget, this one opens on the work: today's session, then the
/// fuel built around it. Weight is still here, further down, framed as a data
/// point rather than the scoreboard.
struct AthleteDashboardView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appLock: AppLockManager
    @StateObject private var weather = WeatherService.shared

    var plan: Plan
    var profile: UserProfile

    @State private var syncMessage: String?
    @State private var isSyncing = false
    @State private var planning = false

    @AppStorage(Fasting.enabledKey) private var fastingEnabled = false
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false

    private var cyclePhase: CyclePhase? {
        guard profile.cycleTracking else { return nil }
        return CycleEngine.status(entries: plan.cycles)?.phase
    }

    private func athleteTargets(_ date: Date) -> AthleteTargets {
        CalorieEngine.athleteTargets(profile: profile, plan: plan, on: date,
                                     weather: weather.effective, cyclePhase: cyclePhase)
    }

    private var cards: [DashCard] {
        var c: [DashCard] = [.training, .race, .form, .fuel, .hydration, .friends, .sleep]
        if profile.cycleTracking { c.append(.cycle) }
        if fastingEnabled { c.append(.fasting) }
        c += [.discover, .weekLoad, .weight]
        if profile.showsGeneralHealth { c.append(.health) }
        return c + [.milestones]
    }

    var body: some View {
        DashboardShell(plan: plan, profile: profile, cards: cards,
                       line: { AthleteEngine.summary(athleteTargets($0)) }) {
            if let context = weather.effective { WeatherChip(context: context) }
        } card: { card, today in
            switch card {
            case .training:
                TodaysSessionCard(plan: plan, showAdd: $planning,
                                  // Unplanned work is still today's training.
                                  sessions: plan.sessions(on: today)
                                      + plan.bonusWorkouts(on: today).filter { $0.minutes > 0 }.map(TrainingSession.init),
                                  weather: weather.effective, cyclePhase: cyclePhase,
                                  isSyncing: isSyncing, syncMessage: syncMessage, onSync: sync)
            case .fuel: FuelTodayCard(targets: athleteTargets(today), day: ensureDay(plan: plan, date: today))
            case .hydration:
                HydrationCard(plan: plan, day: ensureDay(plan: plan, date: today),
                              target: athleteTargets(today).waterOunces)
            case .friends: FriendsCard(plan: plan, profile: profile)
            case .discover: DiscoverDashCard(plan: plan, profile: profile)
            case .sleep: SleepCard(plan: plan, profile: profile)
            case .cycle: CycleCard(plan: plan)
            case .fasting: FastingCard(plan: plan)
            case .form: FormCard(plan: plan, profile: profile)
            case .race: RaceCard(plan: plan, profile: profile)
            case .weekLoad: WeekLoadCard(plan: plan, profile: profile)
            case .weight:
                if hideWeight {
                    HiddenWeightSection { WeightTrendCard(plan: plan) }
                } else {
                    WeightTrendCard(plan: plan)
                }
            case .health: GeneralHealthCard(plan: plan, day: ensureDay(plan: plan, date: today))
            case .milestones: MilestonesCard(plan: plan, profile: profile)
            default: EmptyView()
            }
        }
        // Out here rather than on the card (see `QuickLogSheet`).
        .sheet(isPresented: $planning) {
            PlannedWorkoutFormView(plan: plan, date: Calendar.current.startOfDay(for: Date()))
        }
        .task {
            await weather.refreshIfNeeded()
            if await HealthKitService.shared.importExternalWorkouts(into: plan) > 0 {
                try? context.save()
            }
        }
    }

    private func sync() async {
        guard plan.hasTrainingFeed, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let result = try await TrainingPeaksSync.sync(plan: plan)
            plan.buildImportedWorkouts()
            PlanCopies.updateSoon(plan: plan, profile: profile)
            try? context.save()
            syncMessage = result.isEmpty ? nil : result.summary
        } catch {
            syncMessage = error.localizedDescription
        }
    }
}

// MARK: - Weather chip

struct WeatherChip: View {
    let context: WeatherContext

    var body: some View {
        HStack(spacing: 5) {
            Image(icon: context.severity.icon)
            Text("\(Int(context.tempF.rounded()))°")
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(tint.opacity(0.15)))
    }

    private var tint: Color {
        switch context.severity {
        case .extreme: return Theme.danger
        case .hot: return Theme.warn
        case .cold: return Theme.waterTint
        default: return Theme.textDim
        }
    }
}

// MARK: - Today's session

/// The centrepiece. Whatever the training plan says today is, plus the fuel
/// for it one tap away.
struct TodaysSessionCard: View {
    let plan: Plan
    @Binding var showAdd: Bool
    let sessions: [TrainingSession]
    let weather: WeatherContext?
    let cyclePhase: CyclePhase?
    let isSyncing: Bool
    let syncMessage: String?
    let onSync: () async -> Void

    @State private var detail: FuelingPlan?
    @State private var fueling: FuelRequest?
    @Environment(\.openDay) private var openDay

    private func fuel(for session: TrainingSession) -> FuelingPlan {
        FuelingEngine.plan(for: session,
                           bodyweightLbs: plan.currentWeight,
                           sweat: plan.sweatProfile(matching: session.category,
                                                    intensity: session.intensity),
                           weather: plan.weatherAwareFueling ? weather : nil,
                           cyclePhase: cyclePhase)
    }

    var body: some View {
        Folding(done: !sessions.isEmpty && sessions.allSatisfy(\.completed), title: "Today's Training",
                line: "\(sessions.reduce(0) { $0 + $1.minutes }) min", tint: Theme.workoutTint) { card }
        .sheet(item: $fueling) { WorkoutFuelSheet(plan: plan, day: ensureDay(plan: plan, date: Calendar.current.startOfDay(for: Date())), request: $0) }
        .sheet(item: $detail) { fp in
            NavigationStack {
                Form { FuelPlanBreakdown(plan: fp, sweatPlan: plan) }
                    .themedForm()
                    .navigationTitle("Fueling")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .themedRoot()
            .presentationDetents([.medium, .large])
        }
    }

    private var card: some View {
        Card(title: "Today's Training", icon: "figure.run", tint: Theme.workoutTint) {
            if sessions.isEmpty {
                restDay
            } else {
                ForEach(sessions) { session in
                    sessionRow(session)
                    if fuel(for: session).needsInWorkoutFuel {
                        FuelButton(plan: plan, day: plan.dayLog(on: Date()), session: session, target: fuel(for: session)) { fueling = $0 }
                    }
                    if session.id != sessions.last?.id {
                        Divider().overlay(Theme.hairline)
                    }
                }
            }

            if let advisory = weather?.advisory {
                HStack(alignment: .top, spacing: 6) {
                    Image(icon: weather?.severity.icon ?? "thermometer")
                        .foregroundStyle(Theme.warn)
                    Text(advisory)
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(Theme.warn)
                .padding(.top, 2)
            }

            footerRow
        }
    }

    private var restDay: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rest day")
                .font(.system(.title3).bold())
            Text(plan.hasTrainingFeed
                 ? "Nothing planned today."
                 : "Nothing planned. Add a session, or connect your training calendar in Settings → Connections to pull your week in automatically.")
                .font(.footnote)
                .foregroundStyle(Theme.textDim)
        }
    }

    private func sessionRow(_ session: TrainingSession) -> some View {
        let fp = fuel(for: session)
        return Button {
            openDay(DayRequest(date: Date(), focus: .session(session.skipKey)))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(icon: session.completed ? "checkmark.circle.fill" : session.category.icon)
                        .font(.caption)
                        .foregroundStyle(session.completed ? Theme.accent : Theme.workoutTint)
                        .accessibilityLabel(session.completed ? "Done" : "Planned")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(session.subtitle)
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if fp.needsInWorkoutFuel {
                            Text("\(fp.carbsPerHour) g/hr")
                                .font(.system(.body).weight(.bold))
                            Text("carbs during")
                                .font(.caption2).foregroundStyle(Theme.textDim)
                        } else {
                            Text("\(fp.recoveryProtein) g")
                                .font(.system(.body).weight(.bold))
                            Text("protein after")
                                .font(.caption2).foregroundStyle(Theme.textDim)
                        }
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2).foregroundStyle(Theme.textDim)
                }

                HStack(spacing: 10) {
                    pill("drop.fill", Units.perHour(Double(fp.fluidOzPerHour)), Theme.waterTint)
                    if fp.sodiumMgPerHour > 0 {
                        pill("bolt.horizontal.fill", "\(fp.sodiumMgPerHour) mg Na/hr", Theme.supplementTint)
                    }
                    pill("flame.fill", "\(fp.burnIsMeasured ? "" : "~")\(fp.burnCalories) cal", Theme.foodTint)
                }

                if let source = session.sourceName {
                    Label("From \(source)", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption2)
                        .foregroundStyle(Theme.textDim)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens it on the day plan")
        .contextMenu {
            Button { detail = fp } label: { Label("See the fueling", icon: "drop.fill") }
        }
    }

    private func pill(_ icon: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(icon: icon).font(.caption2)
            Text(text).font(.caption2.weight(.medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(tint.opacity(0.14)))
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            Button { showAdd = true } label: {
                Label("Add session", systemImage: "plus.circle")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)

            if plan.hasTrainingFeed {
                Button { Task { await onSync() } } label: {
                    HStack(spacing: 4) {
                        if isSyncing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text(isSyncing ? "Syncing…" : "Sync")
                    }
                    .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .disabled(isSyncing)
            }
            Spacer()
            if let syncMessage {
                Text(syncMessage)
                    .font(.caption2)
                    .foregroundStyle(Theme.textDim)
                    .lineLimit(1)
            }
        }
        .padding(.top, 2)
    }
}

// MARK: - Fuel today

/// The day's macros, periodized against the training load rather than a fixed
/// split. Carbs lead because they're the number that actually moves.
struct FuelTodayCard: View {
    let targets: AthleteTargets
    let day: DayLog

    private var facts: NutritionFacts { day.totalFacts }

    var body: some View {
        // Opens where the food is logged, like the Today card.
        NavigationLink(value: day.date) { card }
            .buttonStyle(.plain)
            .accessibilityHint("Opens today's log")
    }

    private var card: some View {
        Card(title: "Fuel Today", icon: "fork.knife", tint: Theme.foodTint, opens: true) {
            HeroDial(eaten: day.totalCalories, budget: targets.calories, arcs: [
                .init(label: targets.netCarbs ? "Net carbs" : "Carbs", have: Int(facts.carbs(net: targets.netCarbs).rounded()), goal: targets.carbGrams, unit: "g", tint: Theme.weightTint),
                .init(label: "Protein", have: day.totalProtein, goal: targets.proteinGrams, unit: "g", tint: Theme.workoutTint),
                .init(label: "Fat", have: Int(facts.fatGrams.rounded()), goal: targets.fatGrams, unit: "g", tint: Theme.warn)
            ])

            Text(targets.load.label).font(.headline)
            Text(targets.load.detail)
                .font(.caption)
                .foregroundStyle(Theme.textDim)

            if targets.trainingBurn > 0 {
                Text("Includes ~\(targets.trainingBurn) cal for today's training.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textDim)
            }
        }
    }
}

// MARK: - Hydration

/// Hydration in athlete mode is a sweat-rate problem, not a "drink 8 glasses"
/// problem. This card says where the number came from and how to sharpen it.
struct HydrationCard: View {
    let plan: Plan
    let day: DayLog
    /// The same number the day plan and the widgets use.
    let target: Int

    private var profile: SweatProfile? { plan.sweatProfile() }
    private var sessionFluid: Int { max(0, target - plan.waterGoalOunces) }

    var body: some View {
        Folding(done: day.waterOunces >= target, title: "Hydration", line: Units.waterTotal(day.water), tint: Theme.waterTint) { card }
    }

    private var card: some View {
        Card(title: "Hydration", icon: "drop.fill", tint: Theme.waterTint) {
            HStack(alignment: .firstTextBaseline) {
                Text(Units.waterTotalAmount(day.water))
                    .font(Theme.readout(34))
                Text("of \(Units.waterGoal(target))").foregroundStyle(Theme.textDim)
                Spacer()
                if sessionFluid > 0 {
                    Text("+\(Units.water(Double(sessionFluid))) for training")
                        .font(.caption)
                        .foregroundStyle(Theme.waterTint)
                }
            }

            GradientBar(value: Double(day.waterOunces) / Double(max(1, target)))

            NavigationLink {
                SweatTestView(plan: plan)
            } label: {
                HStack(spacing: 8) {
                    Image(icon: profile == nil ? "exclamationmark.circle" : "checkmark.seal.fill")
                        .foregroundStyle(profile == nil ? Theme.warn : Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        if let profile {
                            Text("Your sweat rate: \(Units.perHour(profile.ouncesPerHour))")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("From \(profile.testCount) test\(profile.testCount == 1 ? "" : "s")"
                                 + (profile.baselineTempF.map { " at ~\(Units.temperature($0))" } ?? ""))
                                .font(.caption2)
                                .foregroundStyle(Theme.textDim)
                        } else {
                            Text("Run a sweat test")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("Based on averages. A 20-minute test with a scale gives your own rate.")
                                .font(.caption2)
                                .foregroundStyle(Theme.textDim)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2).foregroundStyle(Theme.textDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Week load

/// The training week at a glance — a bar per day, so a block's shape is
/// visible and tomorrow is never a surprise.
struct WeekLoadCard: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.openDay) private var openDay

    private var days: [Date] {
        let start = Calendar.current.startOfDay(for: Date())
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        Card(title: "Week Ahead", icon: "calendar", tint: Theme.sleepTint) {
            let loads = days.map { (date: $0, sessions: plan.sessions(on: $0)) }
            let maxMinutes = max(60, loads.map { $0.sessions.reduce(0) { $0 + $1.minutes } }.max() ?? 60)

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(loads.enumerated()), id: \.offset) { _, entry in
                    let minutes = entry.sessions.reduce(0) { $0 + $1.minutes }
                    let load = AthleteEngine.load(for: entry.sessions)
                    Button { openDay(DayRequest(date: entry.date)) } label: { VStack(spacing: 5) {
                        Text(minutes > 0 ? "\(minutes)" : "–")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Theme.textDim)
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(minutes > 0
                                  ? AnyShapeStyle(Theme.gradient)
                                  : AnyShapeStyle(Theme.surface2))
                            .frame(height: max(6, 62 * Double(minutes) / Double(maxMinutes)))
                        Text(entry.date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                            .foregroundStyle(Theme.textDim)
                    }
                    .contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.date.formatted(.dateTime.weekday(.wide))): \(load.label), \(minutes) minutes")
                }
            }
            .frame(height: 96)

            NavigationLink {
                WeekFuelView(plan: plan)
            } label: {
                HStack {
                    Text("This week's fuel, day by day")
                        .font(.caption)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption2)
                }
                .foregroundStyle(Theme.textDim)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Weight, as a reading rather than a score

/// Weight still matters when you're not dieting — it's just not the score.
/// Smaller, no goal line, framed as a trend to watch: under-fuelling for an
/// athlete, drift for someone tracking general health.
struct WeightTrendCard: View {
    let plan: Plan

    var body: some View {
        Card(title: "Weight", icon: "scalemass.fill", tint: Theme.weightTint) {
            let trend = CalorieEngine.weightTrend(plan: plan)
            let headline = trend.last?.trend ?? plan.startingWeight

            HStack(alignment: .firstTextBaseline) {
                Text(Units.weightValue(headline, 1...1))
                    .font(Theme.readout(32))
                Text("\(Units.weightUnit) trend").foregroundStyle(Theme.textDim)
                Spacer()
                if let delta = sevenDayDelta(trend) {
                    Text("\(Units.weightChange(delta)) \(Units.weightUnit) / 7d")
                        .font(.subheadline)
                        .foregroundStyle(abs(delta) > 2 ? Theme.warn : Theme.textDim)
                }
            }

            if trend.count >= 2 {
                Chart(trend) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Trend", point.trend))
                        .foregroundStyle(Theme.gradient)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
                // Frame the data, not zero. An athlete's weight barely moves,
                // and a 0–150 axis renders that as a flat line with no
                // information in it.
                .chartYScale(domain: yDomain(trend))
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) {
                        AxisValueLabel().foregroundStyle(Theme.textDim)
                        AxisGridLine().foregroundStyle(Theme.hairline)
                    }
                }
                .frame(height: 90)
            }

            if let delta = sevenDayDelta(trend), delta < -2 {
                Text("Dropping fast for a training block. During hard training this often means you're not eating enough.")
                    .font(.caption)
                    .foregroundStyle(Theme.warn)
            }
        }
    }

    /// A minimum 4 lb window, so day-to-day noise doesn't fill the chart and
    /// read as a crisis.
    private func yDomain(_ trend: [TrendPoint]) -> ClosedRange<Double> {
        let values = trend.map(\.trend)
        let lo = values.min() ?? 0
        let hi = values.max() ?? 200
        let mid = (lo + hi) / 2
        let halfSpan = max(2.0, (hi - lo) / 2 + 0.5)
        return (mid - halfSpan)...(mid + halfSpan)
    }

    private func sevenDayDelta(_ trend: [TrendPoint]) -> Double? {
        guard let last = trend.last,
              let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: last.date),
              let earlier = trend.last(where: { $0.date <= weekAgo })
        else { return nil }
        return last.trend - earlier.trend
    }
}
