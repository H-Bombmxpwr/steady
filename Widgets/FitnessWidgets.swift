import WidgetKit
import SwiftUI
import SwiftData
import AppIntents

// MARK: - Snapshot of today's numbers (read from the shared App Group store)

struct TodaySnapshot {
    var caloriesEaten = 0
    var calorieBudget = 2000
    var protein = 0
    var proteinTarget = 120
    var waterOz = 0
    var waterGoal = 96
    var waterStep = 8
    var streak = 0
    var goalDate: Date?
    var hasPlan = false
    var currentWeight: Double = 0
    var startingWeight: Double = 0
    var carbs = 0
    var workoutMinutes = 0
    var workoutCount = 0
    /// Names of what's planned on the entry's day, skips removed. Nil when
    /// the cache predates planned sessions — fall back to minutes only.
    var plannedWorkouts: [String]?
    var trackedGoals: [String]?

    var workedOut: Bool { workoutCount > 0 || workoutMinutes > 0 }

    func metrics(_ size: WidgetSize) -> [WidgetMetric] {
        WidgetLayout.metrics(for: size, trackedGoals: trackedGoals)
    }

    var caloriesLeft: Int { calorieBudget - caloriesEaten }
    var weightLost: Double { max(0, startingWeight - currentWeight) }

    /// Everything comes from the WidgetSnapshot the app precomputed — the
    /// render path never opens SwiftData, which is what kept getting this
    /// process killed at the ~30 MB widget memory cap (opening the store,
    /// especially with a grown WAL, spikes memory). The app rewrites the
    /// cache on every launch/background, and the water button below keeps it
    /// in sync, so today's numbers stay current without a fetch here.
    /// - Parameter asOf: the moment the resulting entry will be *rendered*,
    ///   not the moment it is built. The timeline emits entries ahead of time,
    ///   so "is this cache still for today?" has to be asked about the entry's
    ///   own date — asking it at build time bakes the answer in and is why a
    ///   6 PM entry kept showing yesterday's totals the next morning.
    static func load(asOf: Date = Date()) -> TodaySnapshot {
        var snapshot = TodaySnapshot()
        guard let cached = WidgetSnapshot.load(), cached.hasPlan else { return snapshot }
        snapshot.hasPlan = true
        snapshot.calorieBudget = cached.calorieBudget
        snapshot.proteinTarget = cached.proteinTarget
        snapshot.waterGoal = cached.waterGoal
        snapshot.waterStep = max(1, cached.waterStep)
        snapshot.streak = cached.streak
        snapshot.goalDate = cached.goalDate
        snapshot.currentWeight = cached.currentWeight
        snapshot.startingWeight = cached.startingWeight
        snapshot.trackedGoals = cached.trackedGoals

        // The plan for the day this entry renders on, not the day the cache
        // was written — so the midnight entry already shows tomorrow's.
        let sameDay = cached.dayDate.map { Calendar.current.isDate($0, inSameDayAs: asOf) } ?? false
        if let byDay = cached.sessionsByDay, let sessions = byDay[DayKey.string(asOf)] {
            let skipped = sameDay ? Set(cached.skippedToday ?? []) : []
            snapshot.plannedWorkouts = sessions.filter { !skipped.contains($0.key) }.map(\.name)
        }

        // Trust the cached totals only if the cache belongs to the same day
        // this entry renders on; if the app hasn't run since midnight, show
        // targets with zero progress rather than yesterday's numbers.
        if let day = cached.dayDate, Calendar.current.isDate(day, inSameDayAs: asOf) {
            snapshot.caloriesEaten = cached.caloriesEaten
            snapshot.protein = cached.protein
            snapshot.waterOz = cached.waterOz
            snapshot.carbs = cached.carbs
            snapshot.workoutMinutes = cached.workoutMinutes
            snapshot.workoutCount = cached.workoutCount
        }
        return snapshot
    }
}

/// Fetches today's DayLog by date predicate — O(1) regardless of history.
/// DayLog.date is normalized to startOfDay, but match by range so a
/// timezone change can't orphan the row. Used only by the water button
/// (a user tap, with more memory headroom than a render), never at render.
private func fetchToday(in context: ModelContext) -> DayLog? {
    let start = Calendar.current.startOfDay(for: Date())
    guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return nil }
    var descriptor = FetchDescriptor<DayLog>(
        predicate: #Predicate { $0.date >= start && $0.date < end })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
}

// MARK: - Interactive intent: log one water step from the widget

struct LogWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Water"
    static var description = IntentDescription("Adds one bottle/step of water to today's log.")

    func perform() async throws -> some IntentResult {
        let context = ModelContext(PersistenceController.shared.container)
        var cached = WidgetSnapshot.load() ?? WidgetSnapshot()
        let step = max(1, cached.waterStep)

        let day: DayLog
        if let existing = fetchToday(in: context) {
            day = existing
        } else if let plan = try? context.fetch(FetchDescriptor<Plan>()).first {
            // First log of the day: appending materializes the day rows but
            // not their foods/photos, so it stays under the widget memory cap.
            day = DayLog(date: Date())
            plan.days.append(day)
        } else {
            return .result()
        }
        day.waterOunces += step
        try? context.save()

        // Keep the render cache in sync so the widget shows the new total
        // without opening the DB. Refreshes every one of today's numbers from
        // the row (cheap — today only) so a first-tap after midnight can't
        // leave yesterday's calories showing under today's date.
        WidgetSnapshot.refreshTotals(from: day)
        return .result()
    }
}

// MARK: - Timeline

struct TodayTimelineEntry: TimelineEntry {
    let date: Date
    let snapshot: TodaySnapshot
}

struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayTimelineEntry {
        TodayTimelineEntry(date: Date(), snapshot: TodaySnapshot())
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayTimelineEntry) -> Void) {
        completion(TodayTimelineEntry(date: Date(), snapshot: TodaySnapshot.load()))
    }

    /// Two entries, then wait for midnight.
    ///
    /// The widget renders from a cache only the *app* can write, so polling
    /// cannot discover new data — a 30-minute refresh policy re-read the same
    /// bytes 48 times a day and exhausted WidgetKit's daily refresh budget.
    /// Once that budget is gone the system drops the reloads that do carry new
    /// numbers (the ones fired after you actually log something), and the
    /// widget freezes on whatever it last got. So: ask for the one reload that
    /// is genuinely needed, and cover the only unattended change — the date
    /// rolling over — with a future-dated entry instead of a refresh.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayTimelineEntry>) -> Void) {
        let now = Date()
        let cal = Calendar.current
        let midnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now)

        let entries = [
            TodayTimelineEntry(date: now, snapshot: .load(asOf: now)),
            // Renders itself with progress zeroed: `load(asOf:)` sees the
            // cache's dayDate no longer matches, so the day resets on time
            // with no reload required.
            TodayTimelineEntry(date: midnight, snapshot: .load(asOf: midnight)),
        ]
        completion(Timeline(entries: entries, policy: .after(midnight)))
    }
}

// MARK: - Shared bits

private func hex(_ value: UInt32) -> Color {
    Color(.sRGB,
          red: Double((value >> 16) & 0xFF) / 255,
          green: Double((value >> 8) & 0xFF) / 255,
          blue: Double(value & 0xFF) / 255,
          opacity: 1)
}

/// Widgets follow the in-app accent palette — the app mirrors its theme
/// choice into the App Group defaults and reloads timelines on change.
/// Hues match ThemePalette in the app's Theme.swift.
var accents: (Color, Color) {
    switch UserDefaults(suiteName: appGroupID)?.string(forKey: "theme.palette") ?? "emerald" {
    case "ocean":  return (hex(0x38BDF8), hex(0x6366F1))
    case "sunset": return (hex(0xFB923C), hex(0xF43F5E))
    case "violet": return (hex(0xA78BFA), hex(0xEC4899))
    case "rose":   return (hex(0xFB7185), hex(0xFBBF24))
    default:       return (hex(0x34D399), hex(0x22D3EE))   // emerald
    }
}
var accent: Color { accents.0 }
var accent2: Color { accents.1 }
private var gradient: LinearGradient {
    LinearGradient(colors: [accent, accent2],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}
private let widgetBG = Color(red: 0.055, green: 0.067, blue: 0.086)

/// Deep base with an accent-tinted corner wash, so the themed color reads
/// even on a fresh day with nothing logged (when the ring/stat fills are
/// empty and would otherwise leave the widget looking grey).
var widgetBackground: some View {
    ZStack {
        widgetBG
        LinearGradient(colors: [accent.opacity(0.28), accent2.opacity(0.12), .clear],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private let good = Color(red: 0.29, green: 0.87, blue: 0.50)
private let bad = Color(red: 0.98, green: 0.44, blue: 0.52)

private struct StreakBadge: View {
    let streak: Int
    var large = false

    var body: some View {
        HStack(spacing: large ? 6 : 4) {
            Image(systemName: "flame.fill")
                .font(large ? .title : .subheadline)
                .foregroundStyle(streak > 0
                                 ? AnyShapeStyle(LinearGradient(colors: [.orange, .yellow],
                                                                startPoint: .bottom, endPoint: .top))
                                 : AnyShapeStyle(.secondary))
            Text("\(streak)")
                .font(large ? .system(size: 34, weight: .bold, design: .rounded)
                            : .system(.headline, design: .rounded).bold())
            if large {
                Text("day streak")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// consumed/total in red or green — no bars.
private struct RatioRow: View {
    let icon: String
    let label: String
    let consumed: Int
    let total: Int
    var overIsBad = false

    private var ok: Bool { overIsBad ? (consumed <= total && consumed > 0) : consumed >= total }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(consumed)/\(total)")
                .font(.system(.subheadline, design: .rounded).bold())
                .foregroundStyle(ok ? good : bad)
        }
    }
}

/// A neutral stat row (no goal coloring) with an optional trailing note —
/// for the large widget's extra stats like weight, carbs, and workout.
private struct InfoRow: View {
    let icon: String
    let label: String
    let value: String
    var note: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            if let note {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(.green)
            }
            Text(value)
                .font(.system(.subheadline, design: .rounded).bold())
        }
    }
}

// MARK: - Widget views

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayTimelineEntry

    var body: some View {
        switch family {
        case .accessoryCircular: circularView
        case .accessoryRectangular: rectangularView
        case .accessoryInline: inlineView
        case .systemMedium: mediumView
        case .systemLarge: largeView
        default: smallView
        }
    }

    private var s: TodaySnapshot { entry.snapshot }

    // Lock screen — circular streak flame
    private var circularView: some View {
        Gauge(value: min(1, Double(s.waterOz) / Double(max(1, s.waterGoal)))) {
            Image(systemName: "flame.fill")
        } currentValueLabel: {
            Text("\(s.streak)")
        }
        .gaugeStyle(.accessoryCircular)
    }

    // Lock screen — streak + calories + water
    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                Text("\(s.streak) day streak")
            }
            .font(.headline)
            Text(s.caloriesLeft >= 0 ? "\(s.caloriesLeft) cal left" : "\(-s.caloriesLeft) cal over")
            Text("\(s.waterOz)/\(s.waterGoal) oz water")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
    }

    private var inlineView: some View {
        Text(s.caloriesLeft >= 0 ? "🔥\(s.streak)  ·  \(s.caloriesLeft) cal left"
                                 : "🔥\(s.streak)  ·  \(-s.caloriesLeft) cal over")
    }

    // Home screen small — streak headline + calorie ring
    private var smallView: some View {
        VStack(spacing: 8) {
            StreakBadge(streak: s.streak)
            let metric = s.metrics(.small).first ?? .calories
            let shown = value(metric)
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: min(1, shown.progress ?? 0))
                    .stroke(shown.bad ? AnyShapeStyle(bad) : AnyShapeStyle(gradient),
                            style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(shown.headline)
                        .font(.system(.title3, design: .rounded).bold())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(shown.caption)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
            }
        }
        .containerBackground(for: .widget) { widgetBackground }
    }

    // Home screen medium — streak, stat columns, and one row of action buttons
    private var mediumView: some View {
        VStack(spacing: 9) {
            HStack {
                StreakBadge(streak: s.streak)
                Spacer()
            }

            HStack(spacing: 0) {
                ForEach(s.metrics(.medium)) { metric in
                    metricColumn(metric)
                }
            }

            HStack(spacing: 8) {
                ForEach(WidgetLayout.buttons(for: .medium)) { action in
                    actionButton(action, short: true)
                }
            }
        }
        .containerBackground(for: .widget) { widgetBackground }
    }

    /// One metric, however it's best shown: progress toward a target where
    /// there is one, a plain value where there isn't.
    private struct Shown {
        var headline: String
        var caption: String
        var progress: Double?
        var bad = false
    }

    private func value(_ metric: WidgetMetric) -> Shown {
        switch metric {
        case .calories:
            return Shown(headline: "\(abs(s.caloriesLeft))", caption: s.caloriesLeft >= 0 ? "cal left" : "cal over",
                         progress: Double(s.caloriesEaten) / Double(max(1, s.calorieBudget)),
                         bad: s.caloriesLeft < 0)
        case .protein:
            return Shown(headline: "\(s.protein)g", caption: "of \(s.proteinTarget)g protein",
                         progress: Double(s.protein) / Double(max(1, s.proteinTarget)))
        case .water:
            return Shown(headline: "\(s.waterOz)oz", caption: "of \(s.waterGoal)oz water",
                         progress: Double(s.waterOz) / Double(max(1, s.waterGoal)))
        case .carbs:
            return Shown(headline: "\(s.carbs)g", caption: "carbs", progress: nil)
        case .workout:
            // Mirrors the app's Today card: done, planned (by name), or rest.
            guard let planned = s.plannedWorkouts else {
                return Shown(headline: s.workoutMinutes > 0 ? "\(s.workoutMinutes)m" : "—",
                             caption: s.workoutMinutes > 0 ? "worked out" : "no workout yet",
                             progress: s.workoutMinutes > 0 ? 1 : 0)
            }
            if s.workedOut {
                return Shown(headline: s.workoutMinutes > 0 ? "\(s.workoutMinutes)m" : "Done",
                             caption: planned.isEmpty ? "bonus workout" : "workout done", progress: 1)
            }
            if let first = planned.first {
                return Shown(headline: first,
                             caption: planned.count > 1 ? "planned · +\(planned.count - 1) more" : "planned",
                             progress: 0)
            }
            return Shown(headline: "Rest", caption: "rest day", progress: nil)
        case .weight:
            return Shown(headline: s.currentWeight > 0 ? "\(Int(s.currentWeight.rounded()))" : "—",
                         caption: s.weightLost >= 0.1 ? "lb · ↓\(String(format: "%.1f", s.weightLost))" : "lb",
                         progress: nil)
        }
    }

    @ViewBuilder
    private func metricColumn(_ metric: WidgetMetric) -> some View {
        switch metric {
        case .calories:
            statColumn(metric.icon, "Cal", consumed: s.caloriesEaten, total: s.calorieBudget, overIsBad: true)
        case .protein:
            statColumn(metric.icon, "Protein", consumed: s.protein, total: s.proteinTarget)
        case .water:
            statColumn(metric.icon, "Water", consumed: s.waterOz, total: s.waterGoal)
        default:
            let shown = value(metric)
            VStack(spacing: 2) {
                HStack(spacing: 3) {
                    Image(systemName: metric.icon)
                    Text(metric.label)
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                Text(shown.headline)
                    .font(.system(.subheadline, design: .rounded).bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func largeRow(_ metric: WidgetMetric) -> some View {
        switch metric {
        case .calories:
            RatioRow(icon: metric.icon, label: "Calories",
                     consumed: s.caloriesEaten, total: s.calorieBudget, overIsBad: true)
        case .protein:
            RatioRow(icon: metric.icon, label: "Protein", consumed: s.protein, total: s.proteinTarget)
        case .water:
            RatioRow(icon: metric.icon, label: "Water", consumed: s.waterOz, total: s.waterGoal)
        case .weight:
            InfoRow(icon: metric.icon, label: "Weight",
                    value: s.currentWeight > 0 ? "\(Int(s.currentWeight.rounded())) lb" : "—",
                    note: s.weightLost >= 0.1 ? "↓\(String(format: "%.1f", s.weightLost)) lb" : nil)
        case .carbs:
            InfoRow(icon: metric.icon, label: "Carbs", value: "\(s.carbs) g")
        case .workout:
            InfoRow(icon: metric.icon, label: "Workout", value: largeWorkoutText)
        }
    }

    private var largeWorkoutText: String {
        if s.workedOut { return s.workoutMinutes > 0 ? "Done · \(s.workoutMinutes) min" : "Done" }
        guard let planned = s.plannedWorkouts else { return "—" }
        return planned.isEmpty ? "Rest day" : planned.joined(separator: ", ")
    }

    /// icon + label with the consumed/total value right underneath.
    private func statColumn(_ icon: String, _ label: String,
                            consumed: Int, total: Int, overIsBad: Bool = false) -> some View {
        let ok = overIsBad ? (consumed <= total && consumed > 0) : consumed >= total
        return VStack(spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                Text(label)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            Text("\(consumed)/\(total)")
                .font(.system(.subheadline, design: .rounded).bold())
                .foregroundStyle(ok ? good : bad)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    // Home screen large — everything + weight
    private var largeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                StreakBadge(streak: s.streak, large: true)
                Spacer()
                if let d = s.goalDate {
                    Text("goal est. \(d.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 8) {
                ForEach(s.metrics(.large)) { metric in
                    largeRow(metric)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.06)))

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                ForEach(WidgetLayout.buttons(for: .large)) { action in
                    actionButton(action, short: false)
                }
            }
        }
        .containerBackground(for: .widget) { widgetBackground }
    }

    /// A button from Settings → Widgets: water logs in place, the rest open
    /// the app where they say.
    @ViewBuilder
    private func actionButton(_ action: WidgetAction, short: Bool) -> some View {
        let tint: Color = switch action {
        case .logFood: accent
        case .logWater: accent2
        case .today: .orange
        default: accent
        }
        if action == .logWater {
            Button(intent: LogWaterIntent()) {
                actionLabel(action.icon, short ? "+\(s.waterStep)oz" : "+\(s.waterStep) oz", tint, wide: true)
            }
            .buttonStyle(.plain)
        } else if let url = action.url {
            Link(destination: url) {
                actionLabel(action.icon, short ? action.shortLabel : action.label, tint, wide: true)
            }
        }
    }

    private func actionLabel(_ icon: String, _ text: String, _ color: Color, wide: Bool = false) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption)
            Text(text)
                .font(.system(.caption2, design: .rounded).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, wide ? 8 : 9)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.1)))
        .foregroundStyle(color)
    }
}

// MARK: - Widget declarations

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayWidget", provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Goals")
        .description("Your streak and the goals you pick in Settings → Widgets — with one-tap logging.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// Lock Screen / Dynamic Island live view of today's remaining budget.
struct FitnessLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FitnessActivityAttributes.self) { context in
            // Lock Screen banner
            HStack(spacing: 14) {
                StreakBadge(streak: context.state.streak)
                Spacer()
                liveStat("fork.knife",
                         context.state.caloriesLeft >= 0
                            ? "\(context.state.caloriesLeft) left"
                            : "\(-context.state.caloriesLeft) over",
                         context.state.caloriesLeft >= 0 ? good : bad)
                liveStat("bolt.fill",
                         "\(context.state.proteinGrams)/\(context.state.proteinTarget)g",
                         context.state.proteinGrams >= context.state.proteinTarget ? good : .secondary)
                liveStat("drop.fill",
                         "\(context.state.waterOz)/\(context.state.waterGoal)oz",
                         context.state.waterOz >= context.state.waterGoal ? good : .secondary)
            }
            .padding(14)
            .activityBackgroundTint(widgetBG)
            .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    StreakBadge(streak: context.state.streak)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.caloriesLeft >= 0
                         ? "\(context.state.caloriesLeft) cal left"
                         : "\(-context.state.caloriesLeft) cal over")
                        .font(.system(.subheadline, design: .rounded).bold())
                        .foregroundStyle(context.state.caloriesLeft >= 0 ? good : bad)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        RatioRow(icon: "bolt.fill", label: "Protein",
                                 consumed: context.state.proteinGrams,
                                 total: context.state.proteinTarget)
                        RatioRow(icon: "drop.fill", label: "Water",
                                 consumed: context.state.waterOz,
                                 total: context.state.waterGoal)
                    }
                }
            } compactLeading: {
                Image(systemName: "flame.fill")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                Text("\(abs(context.state.caloriesLeft))")
                    .font(.system(.caption, design: .rounded).bold())
                    .foregroundStyle(context.state.caloriesLeft >= 0 ? good : bad)
            } minimal: {
                Image(systemName: "flame.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private func liveStat(_ icon: String, _ text: String, _ color: Color) -> some View {
    VStack(spacing: 3) {
        Image(systemName: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
        Text(text)
            .font(.system(.caption, design: .rounded).bold())
            .foregroundStyle(color)
    }
}

@main
struct FitnessWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        ProteinWidget()
        FitnessLiveActivity()
        ShoppingListWidget()
        ShoppingLiveActivity()
    }
}
