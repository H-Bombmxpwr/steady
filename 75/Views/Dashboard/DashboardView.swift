import SwiftUI
import SwiftData
import Charts

struct MainTabView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    var profile: UserProfile

    @State private var tab = 0
    @Environment(\.scenePhase) private var scenePhase

    // Widget deep links (seventyfive://log-food, log-workout, today).
    //
    // One slot, not three flags: tapping a widget on a cold launch delivers
    // the URL while the launch screen is still up and the tab view is mid
    // transition, and asking SwiftUI to present a sheet in that window either
    // does nothing or lands on top of the splash. So the link is *parked* and
    // presented once the app is genuinely on screen, and only ever one at a
    // time — two flags going true together is what produced the "attempt to
    // present while a presentation is in progress" failure.
    @State private var link: DeepLink?
    @State private var pending: DeepLink?
    @State private var readyForLinks = false
    @State private var foodLink: FoodDestination?
    /// A workout opened from the day plan, shown in the Workouts tab.
    @State private var openedWorkout: OpenedWorkout?
    /// A day opened from anywhere else, shown on the Day Plan.
    @State private var dayRequest: DayRequest?

    enum DeepLink: String, Identifiable {
        case food, workout, today, friends
        var id: String { rawValue }

        init?(host: String?) {
            switch host {
            case "log-food": self = .food
            case "log-workout": self = .workout
            case "today": self = .today
            default: return nil
            }
        }
    }

    // Five tabs, no overflow. Photos used to share the last slot with
    // Workouts behind a picker, which meant a sheet every time you wanted the
    // one you always want. Workouts owns the tab outright now, and Photos —
    // which is browsed by date anyway — hangs off the Calendar.
    private static let tabs: [(label: String, icon: String)] = [
        ("Dashboard", "house.fill"),
        ("Day Plan", "list.bullet.clipboard.fill"),
        ("Stats", "chart.xyaxis.line"),
        ("Calendar", "calendar"),
        ("Workouts", "figure.strengthtraining.traditional")
    ]

    @ViewBuilder
    private func screen(_ index: Int) -> some View {
        switch index {
        // The mode picks the dashboard; every other tab is shared. An athlete,
        // someone in a deficit, and someone just keeping an eye on things all
        // want the same stats, calendar, and photos — they just want a
        // different thing to open on.
        case 0:
            switch profile.mode {
            case .athlete: AthleteDashboardView(plan: plan, profile: profile)
            case .generalHealth: GeneralHealthDashboardView(plan: plan, profile: profile)
            case .weightLoss: DashboardView(plan: plan, profile: profile)
            }
        // The day plan is the same screen in every mode. What changes is the
        // targets feeding it, and those already come from the mode.
        case 1: DayPlanView(plan: plan, profile: profile, request: dayRequest)
        case 2: StatsView(plan: plan, profile: profile)
        case 3: CalendarScreen(plan: plan, profile: profile)
        // A fresh identity per request: the tab starts over on the workout
        // asked for, however deep it was left.
        default: WorkoutsView(plan: plan, open: openedWorkout).id(openedWorkout?.id)
        }
    }

    var body: some View {
        TabView(selection: $tab) {
            ForEach(0..<Self.tabs.count, id: \.self) { i in
                screen(i)
                    .tabItem { Label(Self.tabs[i].label, systemImage: Self.tabs[i].icon) }
                    .tag(i)
            }
        }
        .background(SkyGoalWatcher(plan: plan, profile: profile))
        .background(TabSwipe(tab: $tab, count: Self.tabs.count))
        .environment(\.openWorkout) { request in
            openedWorkout = request
            tab = 4
        }
        .onOpenURL { url in
            // Widget buttons that go to a tab rather than a sheet.
            switch url.host {
            case "day-plan": openDay(DayRequest(date: Date())); return
            case "calendar": tab = 3; return
            // Grocery widget and food-planning links open over Day Plan.
            case "groceries": tab = 1; foodLink = .groceries; return
            case "prep": tab = 1; foodLink = .prep; return
            case "plan-meals": tab = 1; foodLink = .plan; return
            default: break
            }
            guard let incoming = DeepLink(host: url.host) else { return }
            pending = incoming
            presentPendingLinkIfReady()
        }
        .task {
            // The launch screen owns the first beat and a half of the app's
            // life; anything presented before it finishes is presented over a
            // splash screen.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            readyForLinks = true
            presentPendingLinkIfReady()
        }
        .onChange(of: scenePhase) { _, phase in
            // Returning from the background with a link waiting (the app was
            // already running when the widget was tapped) presents it now.
            if phase == .active {
                presentPendingLinkIfReady()
                DataRefresh.watchHealth()
                let food = FoodPlanningStore(context: context, plan: plan)
                ShoppingPublisher.applyWidgetCommands(store: food)
                Task { await SocialService.shared.refresh() }
                // Back from a ride: whatever the watch has put in Health
                // since checks itself off.
                Task {
                    let synced = await DataRefresh.syncCalendarsIfStale(plan: plan)
                    let arrived = await HealthKitService.shared.importExternalWorkouts(into: plan)
                    _ = await HealthKitService.shared.nightlySleepHours(days: 2)   // for the widgets
                    if synced || arrived > 0 { try? context.save() }
                    PlanCopies.updateSoon(plan: plan, profile: profile)
                }
            }
        }
        // A cheer or nudge that arrives while you're in the app.
        .overlay(alignment: .top) {
            if let message = SocialService.shared.banner {
                FriendMessageBanner(message: message) {
                    withAnimation(.spring(response: 0.35)) { SocialService.shared.banner = nil }
                }
                .padding(.horizontal, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(message.id)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: SocialService.shared.banner?.id)
        // Opening an invite link always ends in a visible answer.
        .alert("Friends", isPresented: Binding(
            get: { SocialService.shared.inviteResult != nil },
            set: { if !$0 { SocialService.shared.inviteResult = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(SocialService.shared.inviteResult ?? "")
        }
        // A friend's invite opened before Friends was set up: profile first,
        // then it's accepted.
        .sheet(isPresented: Binding(
            get: { SocialService.shared.pendingInvite != nil && !SocialService.shared.enabled },
            set: { if !$0 { SocialService.shared.pendingInvite = nil } }
        )) {
            NavigationStack {
                FriendsSetupView(plan: plan, profile: profile)
                    .navigationTitle("Join a friend")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .themedRoot()
        }
        .sheet(item: $foodLink) { destination in
            FoodDestinationView(destination: destination, plan: plan, profile: profile)
        }
        .sheet(item: $link) { destination in
            NavigationStack {
                switch destination {
                case .today:
                    DayDetailView(plan: plan, profile: profile,
                                  date: Calendar.current.startOfDay(for: Date()))
                case .food:
                    let today = ensureDay(plan: plan, date: Date())
                    FoodSearchView(day: today, meal: plan.suggestedMeal(for: today))
                case .workout:
                    WorkoutFormView(day: ensureDay(plan: plan, date: Date()), plan: plan)
                case .friends:
                    FriendsView(plan: plan, profile: profile, forNotification: true)
                }
            }
            .themedRoot()
        }
        // A friend's notification was tapped. With Friends already up from an
        // earlier one, that screen takes it.
        .onChange(of: SocialService.shared.tapped, initial: true) { _, tapped in
            guard tapped != nil, link != .friends else { return }
            pending = .friends
            presentPendingLinkIfReady()
        }
        .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 62) }
        .onAppear {
            DayLog.onFoodAdded = { day, food in
                UndoCenter.shared.add(.food, name: food.name) {
                    // Deleted by hand in the meantime: nothing to take back.
                    guard day.foods.contains(where: { $0 === food }) else { return }
                    withAnimation { day.removeFood(food) }
                }
            }
        }
        // Last, so the sheets above can use it too.
        .environment(\.openDay, openDay)
    }

    private func openDay(_ request: DayRequest) {
        link = nil
        dayRequest = request
        tab = 1
    }
}

extension MainTabView {
    /// Present a parked deep link, but only when there's somewhere to present
    /// it and nothing already up.
    fileprivate func presentPendingLinkIfReady() {
        guard readyForLinks, link == nil, let next = pending else { return }
        pending = nil
        link = next
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    var profile: UserProfile

    // One-shot celebration when a new milestone lands
    @State private var showConfetti = false
    @AppStorage("milestones.celebrated") private var celebratedRaw = ""

    // Fasting timer card (opt-in, Settings → Fasting)
    @AppStorage(Fasting.enabledKey) private var fastingEnabled = false

    // Weight behind Face ID (opt-in, Settings → Security)
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false

    private var targets: TargetBook { TargetBook(profile: profile, plan: plan) }

    private var cards: [DashCard] {
        var c: [DashCard] = [.today, .weight, .friends]
        if plan.showsFueling(profile), !plan.sessions(on: Date()).isEmpty { c.append(.sessionFuel) }
        c.append(.sleep)
        if !Intervals.shared.load.isEmpty { c.append(.form) }
        if profile.cycleTracking { c.append(.cycle) }
        if profile.showsGeneralHealth { c.append(.health) }
        if fastingEnabled { c.append(.fasting) }
        return c + [.week, .milestones]
    }

    var body: some View {
        DashboardShell(plan: plan, profile: profile, cards: cards, line: { _ in encouragement }) {
            EmptyView()
        } card: { card, today in
            switch card {
            case .today:
                // Training-day fuel is folded into today's budget only;
                // history cards stay on the base budget.
                TodayCard(day: ensureDay(plan: plan, date: today),
                          targets: CalorieEngine.targets(profile: profile, plan: plan, on: today), plan: plan)
            case .weight:
                if hideWeight {
                    HiddenWeightSection { WeightCard(plan: plan) }
                } else {
                    WeightCard(plan: plan)
                }
            case .friends: FriendsCard(plan: plan, profile: profile)
            case .sessionFuel: FuelCard(plan: plan)
            case .sleep: SleepCard(plan: plan, profile: profile)
            case .form: FormCard(plan: plan, profile: profile)
            case .cycle: CycleCard(plan: plan)
            case .health: GeneralHealthCard(plan: plan, day: ensureDay(plan: plan, date: today))
            case .fasting: FastingCard(plan: plan)
            case .week:
                InsightCard(insight: CalorieEngine.weeklyInsight(plan: plan, targets: targets),
                            showsWeight: !hideWeight)
            case .milestones: MilestonesCard(milestones: Milestone.all(plan: plan, targets: targets))
            default: EmptyView()
            }
        }
        .overlay { if showConfetti { ConfettiView() } }
        .onAppear { celebrateNewMilestones() }
        // Watch/Garmin sessions land in Health on their own schedule —
        // pull them in whenever the dashboard comes up so today's
        // workout credit (and the streak) is never waiting on Stats.
        .task {
            if await HealthKitService.shared.importExternalWorkouts(into: plan) > 0 {
                try? context.save()
            }
        }
    }

    /// One human line under the header, built from the actual numbers and
    /// rotated daily so it doesn't wear out its welcome.
    private var encouragement: String {
        let stats = CalorieEngine.streakStats(plan: plan, targets: targets)
        let trendDelta = CalorieEngine.trendWeight(plan: plan) - plan.startingWeight

        var lines: [String] = []
        if trendDelta <= -1 && !hideWeight {
            lines.append("Down \(Units.weight(abs(trendDelta), 1...1)) from day one. That didn't happen by accident.")
            lines.append("The trend is \(Units.weight(abs(trendDelta), 1...1)) lighter than when you started. Keep feeding it.")
        }
        if stats.current >= 3 {
            lines.append("\(stats.current) days straight of showing up. Streaks are just proof you're someone who does this.")
        }
        if stats.consistency >= 0.7, stats.daysTracked >= 14 {
            lines.append("You've shown up \(Int(stats.consistency * 100))% of days. That's the whole secret, honestly.")
        }
        lines.append("Log the day you actually had, not the one you planned. The math works either way.")
        lines.append("Nobody's watching. Show up anyway.")
        lines.append("A boring day on plan beats a heroic Monday.")

        let dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        return lines[dayOfYear % lines.count]
    }

    /// Fire confetti once per newly earned milestone (ids remembered in
    /// UserDefaults so a badge only ever celebrates once).
    private func celebrateNewMilestones() {
        let earned = Set(Milestone.all(plan: plan, targets: targets)
            .filter(\.earned).map(\.id))
        var celebrated = Set(celebratedRaw.split(separator: ",").map(String.init))
        let fresh = earned.subtracting(celebrated)
        // First launch after the feature ships: mark history as celebrated
        // quietly instead of dumping confetti for months-old wins.
        guard !celebrated.isEmpty || celebratedRaw != "" || fresh.count <= 2 else {
            celebratedRaw = earned.joined(separator: ",")
            return
        }
        guard !fresh.isEmpty else { return }
        celebrated.formUnion(earned)
        celebratedRaw = celebrated.joined(separator: ",")
        showConfetti = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { showConfetti = false }
    }
}

// MARK: - Weight

/// The trend, the change, and where it's headed. The full chart, with its
/// goal line and explanation, is a tap away in Weight History.
private struct WeightCard: View {
    let plan: Plan

    var body: some View {
        NavigationLink {
            WeightHistoryView(plan: plan)
        } label: {
            Card(title: "Weight", icon: "scalemass.fill", tint: Theme.weightTint, opens: true) {
                let trend = CalorieEngine.weightTrend(plan: plan)
                let now = trend.last?.trend ?? plan.startingWeight
                let delta = now - plan.startingWeight
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Units.weightValue(now, 1...1)).font(Theme.readout(36))
                            Text(Units.weightUnit).font(.subheadline).foregroundStyle(Theme.textDim)
                        }
                        Text("\(Units.weightChange(delta)) \(Units.weightUnit) since day one")
                            .font(.caption)
                            .foregroundStyle(delta <= 0 ? Theme.accent : Theme.danger)
                    }
                    if trend.count >= 2 { sparkline(trend.suffix(30)) }
                }
                if trend.count < 2 {
                    Text("Weigh in a few days in a row and the trend appears here.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textDim)
                }
                if plan.goalWeight < plan.startingWeight {
                    let gone = (plan.startingWeight - now) / (plan.startingWeight - plan.goalWeight)
                    VStack(spacing: 6) {
                        GradientBar(value: max(0, gone))
                        HStack {
                            Text("Goal \(Units.weight(plan.goalWeight))")
                            Spacer()
                            if let date = plan.projectedGoalDate {
                                Text("Est. \(date.formatted(.dateTime.month(.abbreviated).day()))")
                            } else {
                                Text("Reached").foregroundStyle(Theme.accent)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(Theme.textDim)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens weight history")
    }

    private func sparkline(_ trend: ArraySlice<TrendPoint>) -> some View {
        let values = trend.flatMap { [$0.raw, $0.trend].compactMap { $0 } }
        return Chart(trend) { point in
            if let raw = point.raw {
                PointMark(x: .value("Date", point.date), y: .value("Weight", raw))
                    .foregroundStyle(Theme.weightTint.opacity(0.45))
                    .symbolSize(10)
            }
            LineMark(x: .value("Date", point.date), y: .value("Trend", point.trend))
                .foregroundStyle(Theme.weightTint)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                .interpolationMethod(.catmullRom)
        }
        .chartYScale(domain: ((values.min() ?? 0) - 0.5)...((values.max() ?? 1) + 0.5))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 54)
        .accessibilityHidden(true)
    }
}

// MARK: - Today rings

struct TodayCard: View {
    let day: DayLog
    let targets: DailyTargets
    let plan: Plan

    var body: some View {
        // What you've had and done today, so it opens where that's logged.
        NavigationLink(value: day.date) { card }
            .buttonStyle(.plain)
            .accessibilityHint("Opens today's log")
            .accessibilityIdentifier("dashboard.todayCard")
    }

    private var card: some View {
        Card(title: "Today", icon: "sun.max.fill", tint: Theme.foodTint, opens: true) {
            // Only the goals this person tracks (Settings → Daily Goals).
            if plan.tracks(.calories) {
                HeroDial(eaten: day.totalCalories, budget: targets.calories, arcs: arcs)
                Divider().overlay(Theme.hairline)
            } else if !arcs.isEmpty {
                HStack {
                    ForEach(arcs) { arc in
                        StatRing(value: arc.share, label: arc.label, detail: "\(arc.haveShown)/\(arc.goalShown)\(arc.unit)", tint: arc.tint)
                            .frame(maxWidth: .infinity)
                    }
                }
                Divider().overlay(Theme.hairline)
            }

            if plan.tracks(.workout) { workoutRow }
            if plan.tracks(.photo) {
                row(icon: "camera.fill", text: "Progress photo", done: !day.photos.isEmpty)
            }

            if !plan.supplements.isEmpty {
                supplementsRow
            }
            if day.standardDrinks > 0 {
                HStack(spacing: 8) {
                    Image(systemName: "wineglass").foregroundStyle(Theme.warn)
                    Text("\(day.standardDrinks.formatted()) standard drink\(day.standardDrinks == 1 ? "" : "s") (~\(day.alcoholCalories) cal counted)")
                        .font(.subheadline)
                        .foregroundStyle(Theme.warn)
                    Spacer()
                }
            }
        }
    }

    private var arcs: [HeroDial.Arc] {
        var out: [HeroDial.Arc] = []
        if plan.tracks(.protein) {
            out.append(.init(label: "Protein", have: day.totalProtein, goal: targets.proteinGrams, unit: "g", tint: Theme.workoutTint))
        }
        if plan.tracks(.water) {
            out.append(.init(label: "Water", have: day.waterOunces, goal: targets.waterOunces, unit: Units.waterUnit, tint: Theme.waterTint,
                             haveText: Units.waterTotalAmount(day.water), goalText: Units.waterGoalAmount(targets.waterOunces)))
        }
        return out
    }

    private var workoutRow: some View {
        let scheduled = plan.sessions(on: day.date)
        let done = !day.workouts.isEmpty
        let text: String
        if !scheduled.isEmpty {
            text = done ? "Workout done — \(day.workoutMinutes) min"
                        : "Planned: \(scheduled.map(\.name).joined(separator: ", "))"
        } else {
            text = done ? "Bonus workout — \(day.workoutMinutes) min" : "Rest day"
        }
        return row(icon: "figure.run", text: text,
                   done: done || scheduled.isEmpty)
    }

    private var supplementsRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "pills.fill").foregroundStyle(Theme.textDim)
            ForEach(plan.supplements) { s in
                let taken = day.takenSupplements.contains(s.name)
                Text(s.name)
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(taken ? Theme.accent.opacity(0.25) : Theme.surface2))
                    .foregroundStyle(taken ? Theme.accent : Theme.textDim)
            }
            Spacer()
        }
    }

    private func row(icon: String, text: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : icon)
                .foregroundStyle(done ? Theme.accent : Theme.textDim)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(done ? Color.primary : Theme.textDim)
            Spacer()
        }
    }
}

// MARK: - Streak

/// The streak, up in the top bar between Today and Settings — always in
/// view instead of at the bottom of the dashboard. Tap for consistency.
struct StreakPill: View {
    let stats: StreakStats
    @State private var showDetail = false

    var body: some View {
        Button { showDetail = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                    .foregroundStyle(stats.current > 0 ? AnyShapeStyle(Theme.flame) : AnyShapeStyle(Theme.textDim))
                Text("\(stats.current)")
                    .font(.system(.headline).monospacedDigit())
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(Theme.surface2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(stats.current) day streak")
        .accessibilityIdentifier("dashboard.streak")
        .popover(isPresented: $showDetail) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(stats.current)-day streak").font(.headline)
                Text("\(Int(stats.consistency * 100))% consistency since you started")
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
            }
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }
}

// MARK: - Weekly insight

struct InsightCard: View {
    let insight: WeeklyInsight
    /// False while weight is hidden behind Face ID — drops the trend stat.
    var showsWeight = true

    var body: some View {
        Card(title: "This Week", icon: "calendar", tint: Theme.sleepTint) {
            HStack(spacing: 16) {
                stat("\(insight.daysMet)/\(insight.daysApplicable)", "days on target")
                if insight.avgCalories > 0 {
                    stat("\(insight.avgCalories)", "avg cal (budget \(insight.calorieBudget))")
                }
                if showsWeight, let delta = insight.trendDelta7d {
                    stat(String(format: "%@%.1f", delta > 0 ? "+" : "", delta), "trend lb, 7d")
                }
            }
            Text(insight.suggestion)
                .font(.footnote)
                .foregroundStyle(Theme.textDim)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(Theme.readout(20))
            Text(label).font(.caption2).foregroundStyle(Theme.textDim)
        }
    }
}
