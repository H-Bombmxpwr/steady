import SwiftUI
import SwiftData
import Charts

enum StatsRange: String, CaseIterable, Identifiable {
    case day = "Today"
    case week = "7D"
    case month = "30D"
    case quarter = "90D"
    case ytd = "YTD"
    case all = "All"
    case custom = "Custom"

    var id: String { rawValue }

    /// "Week in Review", "90 Days in Review"… — the review follows the range.
    var reviewTitle: String {
        switch self {
        case .day: "Today in Review"
        case .week: "Week in Review"
        case .month: "Month in Review"
        case .quarter: "90 Days in Review"
        case .ytd: "YTD in Review"
        case .all: "All-Time in Review"
        case .custom: "Your Range in Review"
        }
    }

    /// For sentences: "lb this week", "patterns from the last 90 days".
    var periodPhrase: String {
        switch self {
        case .day: "today"
        case .week: "this week"
        case .month: "this month"
        case .quarter: "these 90 days"
        case .ytd: "this year"
        case .all: "all time"
        case .custom: "in this range"
        }
    }

    /// "Your week", "Your 90 days"… for the recap card's blurb.
    var recapNoun: String {
        switch self {
        case .day: "Today"
        case .week: "Your week"
        case .month: "Your month"
        case .quarter: "Your 90 days"
        case .ytd: "Your year so far"
        case .all: "Your whole history"
        case .custom: "Your range"
        }
    }

    /// What the AI coach is told it's reviewing.
    var coachPeriod: String {
        switch self {
        case .day: "DAY"
        case .week: "WEEK"
        case .month: "MONTH"
        case .quarter: "90 DAYS"
        case .ytd: "YEAR SO FAR"
        case .all: "FULL HISTORY"
        case .custom: "PERIOD"
        }
    }
}

enum StatsTab: String, CaseIterable, Identifiable {
    case body = "Body"
    case food = "Food"
    var id: String { rawValue }
}

/// Every tracked series, charted over a selectable time range.
/// Two tabs: Body (weight, water, workouts, health) and Food (everything
/// nutrition).
struct StatsView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    var profile: UserProfile

    @State private var tab: StatsTab = .body
    @State private var range: StatsRange = .month
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -14, to: Date())!
    @State private var customEnd = Date()

    // HealthKit series
    @State private var steps: [Date: Int] = [:]
    @State private var sleep: [Date: Double] = [:]

    @State private var showMeasurementSheet = false
    @State private var showWeekReport = false
    @State private var showMonthWrap = false
    @AppStorage("labs.enabled") private var labsEnabled = false
    @AppStorage(Fasting.enabledKey) private var fastingEnabled = false
    @AppStorage("chart.showGoal") private var showGoal = true

    private var targets: DailyTargets { CalorieEngine.targets(profile: profile, plan: plan) }

    private var interval: (start: Date, end: Date) {
        let cal = Calendar.current
        let end = cal.startOfDay(for: Date())
        switch range {
        case .day:     return (end, end)
        case .week:    return (cal.date(byAdding: .day, value: -6, to: end)!, end)
        case .month:   return (cal.date(byAdding: .day, value: -29, to: end)!, end)
        case .quarter: return (cal.date(byAdding: .day, value: -89, to: end)!, end)
        case .ytd:     return (cal.date(from: cal.dateComponents([.year], from: end))!, end)
        case .all:     return (plan.historyStart, end)
        case .custom:  return (cal.startOfDay(for: customStart), cal.startOfDay(for: customEnd))
        }
    }

    private var daysInRange: [DayLog] {
        plan.days
            .filter { $0.date >= interval.start && $0.date <= interval.end }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("Section", selection: $tab) {
                        ForEach(StatsTab.allCases) { t in Text(t.rawValue).tag(t) }
                    }
                    .pickerStyle(.segmented)

                    rangePicker

                    if tab == .body {
                        monthWrapButton
                        bodyTiles
                        patternsCard
                        weightChart
                        waterChart
                        workoutChart
                        if !steps.isEmpty { stepsChart }
                        if !sleep.isEmpty { sleepChart }
                        if TrainingCoach.shows(profile) { formChart }
                        measurementsCard
                    } else {
                        weekReportButton
                        foodTiles
                        caloriesChart
                        proteinChart
                        energyByTimeChart
                        mealTimingCard
                        densityChart
                        fiberChart
                        sodiumChart
                        if fastingEnabled { eatingWindowChart }
                        alcoholChart
                        if plan.labs.contains(where: { !$0.isEmpty }) { labsChart }
                    }
                }
                .padding()
            }
            .brandBackground()
            .navigationTitle("Stats")
            .task { await loadHealth() }
            .onChange(of: range) { _ in Task { await loadHealth() } }
            .sheet(isPresented: $showWeekReport) {
                let days = daysInRange
                let labs = labsEnabled ? AIFoodEstimator.LabSnapshot(labs: plan.latestLabs) : nil
                let period = range.coachPeriod
                CoachReviewSheet(title: range.reviewTitle) { [targets] in
                    try await AIFoodEstimator.reviewWeek(days: days, targets: targets, labs: labs,
                                                         period: period)
                }
                .themedRoot()
            }
            .sheet(isPresented: $showMeasurementSheet) {
                MeasurementSheet(plan: plan)
                    .themedRoot()
            }
            .sheet(isPresented: $showMonthWrap) {
                MonthlyWrapView(plan: plan, profile: profile, range: range,
                                customInterval: (customStart, customEnd))
                    .themedRoot()
            }
        }
    }

    private func loadHealth() async {
        let days = max(7, Calendar.current.dateComponents([.day], from: interval.start, to: Date()).day ?? 30)
        steps = await HealthKitService.shared.dailySteps(days: days)
        sleep = await HealthKitService.shared.nightlySleepHours(days: days)
        _ = await HealthKitService.shared.importExternalWeights(into: plan)
        _ = await HealthKitService.shared.importExternalWorkouts(into: plan)
        try? context.save()
    }

    // MARK: - Range picker

    private var rangePicker: some View {
        VStack(spacing: 8) {
            Picker("Range", selection: $range) {
                ForEach(StatsRange.allCases) { r in Text(r.rawValue).tag(r) }
            }
            .pickerStyle(.segmented)
            if range == .custom {
                HStack {
                    DatePicker("From", selection: $customStart, in: plan.historyStart...Date(), displayedComponents: .date)
                        .labelsHidden()
                    Text("–").foregroundStyle(Theme.textDim)
                    DatePicker("To", selection: $customEnd, in: customStart...Date(), displayedComponents: .date)
                        .labelsHidden()
                }
            }
        }
    }

    // MARK: - Summary tiles

    private var bodyTiles: some View {
        let days = daysInRange
        let totalMin = days.reduce(0) { $0 + $1.workoutMinutes }
        let totalWater = days.reduce(0.0) { $0 + $1.water }
        let trend = CalorieEngine.weightTrend(plan: plan)
        let trendInRange = trend.filter { $0.date >= interval.start && $0.date <= interval.end }
        // Explicitly Double: a bare `0` in the format vararg resolves as Int
        // and trips "%+.1f does not match %lld" at runtime.
        let weightDelta: Double = trendInRange.count >= 2
            ? (trendInRange.last?.trend ?? 0) - (trendInRange.first?.trend ?? 0)
            : 0

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            tile(Units.weightChange(weightDelta), "\(Units.weightUnit) trend",
                 tint: Theme.weightTint)
            tile(hm(totalMin), "exercise", tint: Theme.workoutTint)
            tile(Units.waterTotalAmount(totalWater / Double(max(1, days.count))), "avg \(Units.waterUnit) water", tint: Theme.waterTint)
        }
    }

    private var monthWrapButton: some View {
        Button { showMonthWrap = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "party.popper.fill")
                    .font(.title3.bold())
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(range.reviewTitle).font(.headline)
                    Text("\(range.recapNoun) as one shareable card — weight, streaks, workouts, wins")
                        .font(.caption)
                        .opacity(0.9)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.7)
            }
            .foregroundStyle(Color.primary)
            .padding(14)
            .panel(tint: Theme.accent)
        }
        .buttonStyle(.plain)
    }

    private var weekReportButton: some View {
        Button { showWeekReport = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3.bold())
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(range.reviewTitle).font(.headline)
                    Text("Eating patterns from \(range.periodPhrase), and the swaps that matter most")
                        .font(.caption)
                        .opacity(0.9)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.bold()).opacity(0.7)
            }
            .foregroundStyle(Color.primary)
            .padding(14)
            .panel(tint: Theme.accent)
        }
        .buttonStyle(.plain)
    }

    private var foodTiles: some View {
        let days = daysInRange
        let logged = days.filter { $0.totalCalories > 0 }
        let avgCal = logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.totalCalories } / logged.count
        let avgProtein = logged.isEmpty ? 0 : logged.reduce(0) { $0 + $1.totalProtein } / logged.count
        let facts = logged.map(\.totalFacts)
        let avgFiber = facts.isEmpty ? 0 : facts.reduce(0.0) { $0 + $1.fiberGrams } / Double(facts.count)
        let avgSodium = facts.isEmpty ? 0 : facts.reduce(0.0) { $0 + $1.sodiumMg } / Double(facts.count)
        let drinks = days.reduce(0.0) { $0 + $1.standardDrinks }

        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            tile("\(avgCal)", "avg cal", tint: Theme.foodTint)
            tile("\(avgProtein)", "avg g protein", tint: Theme.workoutTint)
            tile("\(Int(avgFiber))", "avg g fiber", tint: .green)
            tile("\(Int(avgSodium))", "avg mg sodium", tint: Theme.weightTint)
            tile(drinks.formatted(), "drinks", tint: Theme.alcoholTint)
            tile("\(logged.count)/\(max(1, days.count))", "days logged", tint: Theme.supplementTint)
        }
    }

    private func tile(_ value: String, _ label: String, tint: Color = Theme.accent) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.readout(22))
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 5, height: 5)
                Text(label).font(.caption2).foregroundStyle(Theme.textDim)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .panel(radius: 14)
        .accessibilityElement(children: .combine)
    }

    private func hm(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    // MARK: - Patterns (local correlation mining, last 90 days)

    private var patternsCard: some View {
        let patterns = InsightsEngine.patterns(plan: plan, sleep: sleep)
        return Card(title: "Patterns", icon: "sparkle.magnifyingglass", tint: Theme.sleepTint) {
            if patterns.isEmpty {
                Text("Your data hasn't shown a repeating pattern yet — alcohol vs the scale, sleep vs appetite, weekends vs weekdays all get checked as history builds.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
            } else {
                ForEach(patterns) { p in
                    HStack(alignment: .top, spacing: 10) {
                        SectionIcon(systemImage: p.icon, size: 26, tint: p.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.title).font(.subheadline.weight(.semibold))
                            Text(p.detail).font(.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
                Text("Found in your last 90 days — computed on-device.")
                    .font(.caption2)
                    .foregroundStyle(Theme.textDim)
            }
        }
    }

    // MARK: - Charts

    private func count(_ hits: Int, of all: Int, _ unit: String = "day") -> String {
        "\(hits) of \(all) \(unit)\(all == 1 ? "" : "s")"
    }

    private func average(_ values: [Double]) -> Int {
        values.isEmpty ? 0 : Int((values.reduce(0, +) / Double(values.count)).rounded())
    }

    private var workoutNote: String {
        let n = daysInRange.reduce(0) { $0 + $1.workouts.count }
        return "\(n) workout\(n == 1 ? "" : "s") \(range.periodPhrase)"
    }

    private func greenShare(_ slices: [(String, Int)]) -> Int {
        let rated = slices.filter { $0.0 != "Unrated" }.reduce(0) { $0 + $1.1 }
        return rated == 0 ? 0 : slices.filter { $0.0 == "Green" }.reduce(0) { $0 + $1.1 } * 100 / rated
    }

    private func weightHeadline(_ trend: [TrendPoint]) -> Headline? {
        guard let first = trend.first, let last = trend.last, trend.count > 1 else { return nil }
        let delta = last.trend - first.trend
        let size = Units.weightValue(abs(delta), 1...1)
        return Headline(value: abs(Units.shownWeight(delta)) < 0.05 ? "Holding steady" : "\(delta < 0 ? "Down" : "Up") \(size) \(Units.weightUnit)",
                        note: "\(range.periodPhrase), by the smoothed trend")
    }

    /// Tapping anywhere on it (or its History label) opens Weight History.
    private var weightChart: some View {
        NavigationLink {
            WeightHistoryView(plan: plan)
        } label: {
            weightChartCard
                .overlay(alignment: .topTrailing) {
                    WeightHistoryLinkLabel().padding(16)
                }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens weight history")
    }

    private var weightChartCard: some View {
        let trend = CalorieEngine.weightTrend(plan: plan)
            .filter { $0.date >= interval.start && $0.date <= interval.end }
        return ChartCard(title: "Weight", icon: "scalemass.fill", tint: Theme.weightTint, headline: weightHeadline(trend), empty: trend.count < 2,
                         emptyText: "Log weigh-ins to see your trend.") {
            Chart {
                ForEach(trend) { p in
                    if let raw = p.raw {
                        LineMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(raw)),
                                 series: .value("Series", "daily"))
                            .foregroundStyle(Theme.weightTint.opacity(0.35))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(raw)))
                            .foregroundStyle(Theme.weightTint).symbolSize(24)
                    }
                    LineMark(x: .value("Date", p.date), y: .value("Trend", Units.shownWeight(p.trend)),
                             series: .value("Series", "trend"))
                        .foregroundStyle(Theme.weightTint)
                        .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                        .interpolationMethod(.catmullRom)
                }
                if showGoal {
                    RuleMark(y: .value("Goal", Units.shownWeight(plan.goalWeight)))
                        .foregroundStyle(Theme.warn.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
        }
    }

    private var caloriesChart: some View {
        let data = daysInRange.filter { $0.totalCalories > 0 }
        let book = TargetBook(profile: profile, plan: plan)
        return ChartCard(title: "Calories", icon: "flame.fill", tint: Theme.foodTint,
                         info: "Each bar is a day. Red days went over that day's budget, the dashed line.", headline: Headline(value: "\(average(data.map { Double($0.totalCalories) }).formatted()) cal a day", note: "On budget \(count(data.filter { $0.totalCalories <= book.targets(on: $0.date).calories }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Log food to see calories here.") {
            Chart {
                ForEach(data) { d in
                    BarMark(x: .value("Date", d.date, unit: .day), y: .value("cal", d.totalCalories))
                        .foregroundStyle(d.totalCalories <= book.targets(on: d.date).calories
                                         ? AnyShapeStyle(Theme.foodTint) : AnyShapeStyle(Theme.danger))
                        .cornerRadius(3)
                }
                ForEach(data) { d in
                    LineMark(x: .value("Date", d.date, unit: .day), y: .value("Budget", book.targets(on: d.date).calories))
                        .interpolationMethod(.stepCenter)
                }
                    .foregroundStyle(Theme.warn.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
    }

    private var proteinChart: some View {
        let data = daysInRange.filter { $0.totalProtein > 0 }
        let book = TargetBook(profile: profile, plan: plan)
        return ChartCard(title: "Protein", icon: "fish.fill", tint: Theme.workoutTint,
                         info: "Full-strength bars reached that day's protein target, the dashed line.", headline: Headline(value: "\(average(data.map { Double($0.totalProtein) })) g a day", note: "Target reached \(count(data.filter { $0.totalProtein >= book.targets(on: $0.date).proteinGrams }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Protein shows up once you log food.") {
            Chart {
                ForEach(data) { d in
                    BarMark(x: .value("Date", d.date, unit: .day), y: .value("g", d.totalProtein))
                        .foregroundStyle(d.totalProtein >= book.targets(on: d.date).proteinGrams
                                         ? Theme.workoutTint : Theme.workoutTint.opacity(0.3))
                        .cornerRadius(3)
                }
                ForEach(data) { d in
                    LineMark(x: .value("Date", d.date, unit: .day), y: .value("Target", book.targets(on: d.date).proteinGrams))
                        .interpolationMethod(.stepCenter)
                }
                    .foregroundStyle(Theme.warn.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
    }

    private var waterChart: some View {
        let data = daysInRange.filter { $0.waterOunces > 0 }
        let book = TargetBook(profile: profile, plan: plan)
        return ChartCard(title: "Water", icon: "drop.fill", tint: Theme.waterTint,
                         info: "Full-strength bars reached that day's water goal, the dashed line.", headline: Headline(value: "\(Units.waterTotal(data.map(\.water).reduce(0, +) / Double(max(1, data.count)))) a day", note: "Goal reached \(count(data.filter { $0.waterOunces >= book.targets(on: $0.date).waterOunces }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Water logs appear here.") {
            Chart {
                ForEach(data) { d in
                    BarMark(x: .value("Date", d.date, unit: .day), y: .value("Water", Units.shownWater(d.water)))
                        .foregroundStyle(d.waterOunces >= book.targets(on: d.date).waterOunces
                                         ? Theme.waterTint : Theme.waterTint.opacity(0.3))
                        .cornerRadius(3)
                }
                ForEach(data) { d in
                    LineMark(x: .value("Date", d.date, unit: .day), y: .value("Goal", Units.shownWater(Double(book.targets(on: d.date).waterOunces))))
                        .interpolationMethod(.stepCenter)
                }
                    .foregroundStyle(Theme.warn.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
    }

    private var workoutChart: some View {
        struct Slice: Identifiable {
            let date: Date; let category: String; let minutes: Int
            var id: String { "\(date)-\(category)" }
        }
        let slices: [Slice] = daysInRange.flatMap { d in
            Dictionary(grouping: d.workouts, by: { $0.category.label })
                .map { Slice(date: d.date, category: $0.key, minutes: $0.value.reduce(0) { $0 + $1.minutes }) }
        }
        return ChartCard(title: "Workouts", icon: "figure.run", tint: Theme.workoutTint,
                         info: "Minutes per day, split by the type of workout.", headline: Headline(value: hm(slices.reduce(0) { $0 + $1.minutes }), note: workoutNote), empty: slices.isEmpty,
                         emptyText: "Logged workouts stack up here by type.") {
            Chart(slices) { s in
                BarMark(x: .value("Date", s.date, unit: .day), y: .value("min", s.minutes))
                    .foregroundStyle(by: .value("Type", s.category))
                    .cornerRadius(3)
            }
            .chartForegroundStyleScale(range: [Theme.workoutTint, Theme.waterTint, Theme.foodTint,
                                               Theme.weightTint, Theme.supplementTint, Theme.photoTint])
            .chartLegend(position: .bottom, spacing: 8)
        }
    }

    /// Where the calories came from, Noom-style: stacked green/orange/red
    /// per day (gray = foods without a density rating, e.g. quick adds).
    private var densityChart: some View {
        struct Slice: Identifiable {
            let date: Date; let bucket: String; let calories: Int
            var id: String { "\(date)-\(bucket)" }
        }
        let slices: [Slice] = daysInRange.flatMap { d -> [Slice] in
            Dictionary(grouping: d.foods, by: { FoodDensity(rawValue: $0.density ?? "")?.rawValue ?? "unrated" })
                .map { Slice(date: d.date, bucket: $0.key.capitalized,
                             calories: $0.value.reduce(0) { $0 + $1.calories }) }
        }.filter { $0.calories > 0 }
        return ChartCard(title: "Calorie Density", icon: "circle.hexagongrid.fill", tint: .green,
                         info: "Green foods are under 1 calorie per gram, orange 1 to 2.4, red over 2.4. Unrated foods, such as quick adds, are grey.", headline: Headline(value: "\(greenShare(slices.map { ($0.bucket, $0.calories) }))% green", note: "Share of rated calories \(range.periodPhrase)"), empty: slices.isEmpty,
                         emptyText: "Log foods to see how much of your intake is green vs red.") {
            Chart(slices) { s in
                BarMark(x: .value("Date", s.date, unit: .day), y: .value("cal", s.calories))
                    .foregroundStyle(by: .value("Bucket", s.bucket))
                    .cornerRadius(3)
            }
            .chartForegroundStyleScale([
                "Green": Color.green, "Orange": Color.orange,
                "Red": Color.red, "Unrated": Color.gray.opacity(0.5)
            ])
            .chartLegend(position: .bottom, spacing: 8)
        }
    }

    private var fiberChart: some View {
        let data = daysInRange.map { (date: $0.date, grams: $0.totalFacts.fiberGrams) }
            .filter { $0.grams > 0 }
        return ChartCard(title: "Fiber", icon: "leaf.fill", tint: .green,
                         info: "Grams per day. Full-strength bars reached 28 g.", headline: Headline(value: "\(average(data.map(\.grams))) g a day", note: "28 g or more \(count(data.filter { $0.grams >= 28 }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Fiber shows up once foods carry detailed nutrition.") {
            Chart(data, id: \.date) { d in
                BarMark(x: .value("Date", d.date, unit: .day), y: .value("g", d.grams))
                    .foregroundStyle(d.grams >= 28
                                     ? Color.green : Color.green.opacity(0.3))
                    .cornerRadius(3)
            }
        }
    }

    private var sodiumChart: some View {
        let data = daysInRange.map { (date: $0.date, mg: $0.totalFacts.sodiumMg) }
            .filter { $0.mg > 0 }
        return ChartCard(title: "Sodium", icon: "aqi.medium", tint: Theme.sleepTint,
                         info: "Milligrams per day. Red bars went over 2,300 mg, the dashed line.", headline: Headline(value: "\(average(data.map(\.mg)).formatted()) mg a day", note: "Over 2,300 mg \(count(data.filter { $0.mg > 2300 }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Sodium shows up once foods carry detailed nutrition.") {
            Chart {
                ForEach(data, id: \.date) { d in
                    BarMark(x: .value("Date", d.date, unit: .day), y: .value("mg", d.mg))
                        .foregroundStyle(d.mg > 2300
                                         ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.sleepTint))
                        .cornerRadius(3)
                }
                RuleMark(y: .value("Limit", 2300))
                    .foregroundStyle(Theme.warn.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
    }

    /// Logged lab panels over time — the levers the Food charts above
    /// pull on (worth bringing to the doctor, not medical advice).
    private var labsChart: some View {
        struct Point: Identifiable {
            let date: Date; let marker: String; let value: Double
            var id: String { "\(date)-\(marker)" }
        }
        let panels = plan.labs.filter { !$0.isEmpty }.sorted { $0.date < $1.date }
        let points: [Point] = panels.flatMap { l -> [Point] in
            var out: [Point] = []
            if let v = l.ldl { out.append(Point(date: l.date, marker: "LDL", value: v)) }
            if let v = l.hdl { out.append(Point(date: l.date, marker: "HDL", value: v)) }
            if let v = l.triglycerides { out.append(Point(date: l.date, marker: "Triglycerides", value: v)) }
            if let v = l.fastingGlucose { out.append(Point(date: l.date, marker: "Glucose", value: v)) }
            return out
        }
        return ChartCard(title: "Lab Panels", icon: "testtube.2", tint: Theme.supplementTint,
                         info: "Your logged panels in mg/dL. Worth taking to your doctor; not medical advice.", empty: points.isEmpty,
                         emptyText: "Log lab results in Settings → Training & Health to track them here.") {
            Chart(points) { pt in
                LineMark(x: .value("Date", pt.date, unit: .day), y: .value("mg/dL", pt.value))
                    .foregroundStyle(by: .value("Marker", pt.marker))
                    .symbol(by: .value("Marker", pt.marker))
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartLegend(position: .bottom, spacing: 8)
        }
    }

    // MARK: - When the eating happens
    //
    // The day plan made logging times real — a meal knows when it was eaten,
    // not just when it was typed in — and these are the two charts that fall
    // out of that. They answer a question no total can: at what hours does the
    // day's food actually land, and what kind of food is it when it does.

    /// Calories across the clock, stacked by macro. Averaged per logging day,
    /// so a week and a quarter read the same.
    ///
    /// Not a `ChartCard`: this one needs its own x-axis. The shared card thins
    /// a *date* axis to four labels, and twelve clock labels in that width
    /// print on top of each other.
    private var energyByTimeChart: some View {
        let buckets = EatingRhythm.byTimeOfDay(days: daysInRange)
        let hasFood = buckets.contains { $0.totalCalories > 0 }
        let lateShare = EatingRhythm.shareAfter(hour: 20, days: daysInRange)
        return Card(title: "When You Eat (avg day)", icon: "clock.badge.checkmark",
                    tint: Theme.foodTint) {
            if !hasFood {
                Text("Log a few meals and this fills in — it reads the time each food was eaten, so fixing a late log fixes this too.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
            } else {
                if let lateShare {
                    HeadlineText(headline: Headline(value: "\(Int((lateShare * 100).rounded()))% after 8 PM",
                                                    note: "Share of the day's calories"))
                }
                Chart {
                    ForEach(buckets) { b in
                        macroBar(b, b.carbCalories, "Carbs")
                        macroBar(b, b.proteinCalories, "Protein")
                        macroBar(b, b.fatCalories, "Fat")
                        macroBar(b, b.unattributedCalories, "Unlabelled")
                    }
                }
                .chartForegroundStyleScale([
                    "Carbs": Theme.foodTint,
                    "Protein": Theme.workoutTint,
                    "Fat": Theme.alcoholTint,
                    "Unlabelled": Theme.textDim
                ])
                .chartLegend(position: .bottom, spacing: 6)
                .chartXScale(domain: -1...24)
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18]) { value in
                        AxisValueLabel {
                            Text(Self.hourLabel(value.as(Int.self) ?? 0))
                                .foregroundStyle(Theme.textDim)
                        }
                        AxisGridLine().foregroundStyle(Theme.hairline)
                    }
                }
                .chartYAxis {
                    AxisMarks {
                        AxisValueLabel().foregroundStyle(Theme.textDim)
                        AxisGridLine().foregroundStyle(Theme.hairline)
                    }
                }
                .frame(height: 170)
            }
        }
    }

    /// One macro's slice of one two-hour bucket. Zero-height slices are still
    /// emitted so the legend keeps all four colors in the same order.
    private func macroBar(_ bucket: EatingRhythm.Bucket, _ calories: Double,
                          _ series: String) -> some ChartContent {
        BarMark(x: .value("Hour", Double(bucket.startMinutes) / 60 + Double(bucket.widthMinutes) / 120),
                y: .value("cal", calories),
                width: .fixed(14))
            .foregroundStyle(by: .value("Macro", series))
            .cornerRadius(2)
    }

    private static func hourLabel(_ hour: Int) -> String {
        let comps = DateComponents(hour: hour % 24)
        let date = Calendar.current.date(from: comps) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    /// Each meal's real clock time and size — when breakfast actually happens,
    /// not when the schedule says it should.
    private var mealTimingCard: some View {
        let timings = EatingRhythm.timings(days: daysInRange)
        let window = EatingRhythm.window(days: daysInRange)
        return Card(title: "Meal Times", icon: "clock.fill", tint: Theme.foodTint) {
            if timings.isEmpty {
                Text("Once meals are logged with their times, each one's typical hour and size shows up here.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let window {
                        Text("First food around \(window.firstString), last around \(window.lastString) — a \(window.hours.formatted(.number.precision(.fractionLength(0...1))))-hour window across \(window.daysCounted) day\(window.daysCounted == 1 ? "" : "s").")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider().opacity(0.4)
                    }
                    ForEach(timings) { t in
                        HStack(spacing: 8) {
                            Image(systemName: t.meal.icon)
                                .font(.caption)
                                .foregroundStyle(t.meal.color)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.meal.label)
                                    .font(.subheadline.weight(.medium))
                                Text("\(t.daysLogged) day\(t.daysLogged == 1 ? "" : "s") · \(t.averageCalories) cal · \(t.averageProtein) g protein")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 1) {
                                Text(t.timeString)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(t.meal.color)
                                if let swing = t.swingString {
                                    Text(swing)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.textDim)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// How long the eating window ran each day (first food → last food).
    /// Shorter bars = longer fasts; the rule marks the target window.
    private var eatingWindowChart: some View {
        let data = Fasting.eatingWindows(days: daysInRange)
        let targetWindow = max(1, 24 - Fasting.targetHours)
        return ChartCard(title: "Eating Window", icon: "timer", tint: Theme.foodTint,
                         info: "Hours from the first food of the day to the last. Shorter bars are longer fasts. The dashed line is your \(targetWindow)-hour target.", headline: Headline(value: "\((data.map(\.hours).reduce(0, +) / Double(max(1, data.count))).formatted(.number.precision(.fractionLength(0...1)))) hours", note: "Within target \(count(data.filter { $0.hours <= Double(targetWindow) }.count, of: data.count))"), empty: data.isEmpty,
                         emptyText: "Log meals and each day's first-to-last-food window shows up here.") {
            Chart {
                ForEach(data, id: \.date) { d in
                    BarMark(x: .value("Date", d.date, unit: .day), y: .value("h", d.hours))
                        .foregroundStyle(d.hours <= Double(targetWindow)
                                         ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.warn))
                        .cornerRadius(3)
                }
                RuleMark(y: .value("Target", targetWindow))
                    .foregroundStyle(Theme.warn.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
    }

    private var alcoholChart: some View {
        let data = daysInRange.filter { $0.standardDrinks > 0 }
        return ChartCard(title: "Alcohol", icon: "wineglass.fill", tint: Theme.alcoholTint, info: "Standard drinks per day.", headline: Headline(value: "\(data.reduce(0) { $0 + $1.standardDrinks }.formatted()) drinks", note: "On \(count(data.count, of: daysInRange.count))"), empty: data.isEmpty,
                         emptyText: "No drinks logged in this range. 🎉") {
            Chart(data) { d in
                BarMark(x: .value("Date", d.date, unit: .day), y: .value("drinks", d.standardDrinks))
                    .foregroundStyle(Theme.alcoholTint)
                    .cornerRadius(3)
            }
        }
    }

    private var stepsChart: some View {
        let data = steps
            .filter { $0.key >= interval.start && $0.key <= interval.end }
            .sorted { $0.key < $1.key }
        return ChartCard(title: "Steps", icon: "shoeprints.fill", tint: Theme.weightTint, info: "From Apple Health.", headline: Headline(value: "\(average(data.map { Double($0.value) }).formatted()) a day", note: "Best day \((data.map(\.value).max() ?? 0).formatted())"), empty: data.isEmpty, emptyText: "") {
            Chart(data, id: \.key) { day, count in
                BarMark(x: .value("Date", day, unit: .day), y: .value("steps", count))
                    .foregroundStyle(Theme.weightTint)
                    .cornerRadius(3)
            }
        }
    }

    private var sleepChart: some View {
        let data = sleep
            .filter { $0.key >= interval.start && $0.key <= interval.end }
            .sorted { $0.key < $1.key }
        return ChartCard(title: "Sleep", icon: "bed.double.fill", tint: Theme.sleepTint, info: Intervals.isConnected ? "Hours a night, from Apple Health. Nights it missed come from Intervals.icu." : "Hours a night, from Apple Health.", headline: Headline(value: "\(SleepNote.text(data.map(\.value).reduce(0, +) / Double(max(1, data.count)))) a night", note: "Goal met \(count(data.filter { $0.value >= plan.sleepGoalHours - 0.05 }.count, of: data.count, "night"))"), empty: data.isEmpty, emptyText: "") {
            Chart(data, id: \.key) { day, hours in
                BarMark(x: .value("Date", day, unit: .day), y: .value("h", hours))
                    .foregroundStyle(Theme.sleepTint)
                    .cornerRadius(3)
            }
        }
    }

    private var formChart: some View {
        let source = TrainingCoach.days(plan: plan)
        let data = source.days.filter { $0.date >= interval.start && $0.date <= interval.end }
        let gain = Int(((data.last?.fitness ?? 0) - (data.first?.fitness ?? 0)).rounded())
        return ChartCard(title: DashCard.form.label, icon: DashCard.form.icon, tint: Theme.accent, info: source.fromIntervals ? FormCard.intervalsInfo : FormCard.info,
                         headline: Headline(value: gain == 0 ? "Fitness is level" : "Fitness \(gain > 0 ? "up" : "down") \(abs(gain))",
                                            note: "Now \(Int((data.last?.fitness ?? 0).rounded())), with form at \(Int((data.last?.form ?? 0).rounded()))"),
                         empty: data.count < 2 || source.days.count < TrainingCoach.enoughDays, emptyText: "Three weeks of workouts and this fills in.") {
            LoadChart(days: data)
        }
    }

    private var measurementsCard: some View {
        let data = plan.measurements
            .filter { $0.date >= interval.start && $0.date <= interval.end && !$0.isEmpty }
            .sorted { $0.date < $1.date }
        struct Point: Identifiable {
            let date: Date; let part: String; let value: Double
            var id: String { "\(date)-\(part)" }
        }
        let points: [Point] = data.flatMap { m -> [Point] in
            var out: [Point] = []
            if let v = m.waist { out.append(Point(date: m.date, part: "Waist", value: v)) }
            if let v = m.hips { out.append(Point(date: m.date, part: "Hips", value: v)) }
            if let v = m.chest { out.append(Point(date: m.date, part: "Chest", value: v)) }
            if let v = m.arm { out.append(Point(date: m.date, part: "Arm", value: v)) }
            if let v = m.thigh { out.append(Point(date: m.date, part: "Thigh", value: v)) }
            return out
        }
        return Card(title: "Measurements", icon: "ruler.fill", tint: Theme.weightTint) {
            if points.isEmpty {
                Text("Track waist, hips, chest, arm, and thigh — these often move before the scale does.")
                    .font(.footnote).foregroundStyle(Theme.textDim)
            } else {
                Chart(points) { p in
                    LineMark(x: .value("Date", p.date, unit: .day), y: .value("Size", Units.shownLength(p.value)))
                        .foregroundStyle(by: .value("Part", p.part))
                        .symbol(by: .value("Part", p.part))
                        .interpolationMethod(.catmullRom)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartLegend(position: .bottom, spacing: 8)
                .frame(height: 170)
            }
            Button {
                showMeasurementSheet = true
            } label: {
                Label("Log Measurements", systemImage: "ruler")
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - Chart card wrapper

private struct Headline {
    let value: String
    let note: String
}

private struct HeadlineText: View {
    let headline: Headline
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(headline.value).font(Theme.readout(26)).lineLimit(1).minimumScaleFactor(0.7)
            Text(headline.note).font(.caption).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Every chart on this screen: its own hue, full strength where the goal was
/// met and faint where it wasn't, with a dashed line at the goal.
private struct ChartCard<Content: View>: View {
    let title: String
    var icon: String? = nil
    var tint: Color? = nil
    var info: String? = nil
    /// The answer, in large type, before the chart that backs it up.
    var headline: Headline? = nil
    let empty: Bool
    let emptyText: String
    @ViewBuilder var content: Content

    var body: some View {
        Card(title: title, icon: icon, tint: tint, info: info) {
            if empty {
                Text(emptyText).font(.footnote).foregroundStyle(Theme.textDim)
            } else {
                if let headline { HeadlineText(headline: headline) }
                content
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) {
                            AxisValueLabel().foregroundStyle(Theme.textDim)
                            AxisGridLine().foregroundStyle(Theme.hairline)
                        }
                    }
                    .chartYAxis {
                        AxisMarks {
                            AxisValueLabel().foregroundStyle(Theme.textDim)
                            AxisGridLine().foregroundStyle(Theme.hairline)
                        }
                    }
                    .frame(height: 170)
            }
        }
    }
}

// MARK: - Measurement entry

private struct MeasurementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    var plan: Plan

    @State private var date = Date()
    @State private var waist = ""
    @State private var hips = ""
    @State private var chest = ""
    @State private var arm = ""
    @State private var thigh = ""

    var body: some View {
        NavigationStack {
            PanelForm {
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                Section("\(Units.lengthUnit == "cm" ? "Centimeters" : "Inches") (leave blank to skip)") {
                    field("Waist", $waist)
                    field("Hips", $hips)
                    field("Chest", $chest)
                    field("Arm", $arm)
                    field("Thigh", $thigh)
                }
                Button("Save") {
                    let m = MeasurementLog(date: date)
                    m.waist = NumberBoxText.parse(waist).map(Units.storedLength)
                    m.hips = NumberBoxText.parse(hips).map(Units.storedLength)
                    m.chest = NumberBoxText.parse(chest).map(Units.storedLength)
                    m.arm = NumberBoxText.parse(arm).map(Units.storedLength)
                    m.thigh = NumberBoxText.parse(thigh).map(Units.storedLength)
                    if !m.isEmpty {
                        plan.measurements.append(m)
                        try? context.save()
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .themedForm()
            .navigationTitle("Measurements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("–", text: text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
        }
    }
}
