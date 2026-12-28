import WidgetKit
import SwiftUI
import SwiftData
import AppIntents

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
        let cached = WidgetSnapshot.load() ?? WidgetSnapshot()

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
        day.addWater(cached.waterStepExact ?? Double(max(1, cached.waterStep)))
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
        TodayTimelineEntry(date: Date(), snapshot: .sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayTimelineEntry) -> Void) {
        let live = TodaySnapshot.load()
        // The gallery shows what a day looks like, not a row of zeroes.
        completion(TodayTimelineEntry(date: Date(), snapshot: context.isPreview && !live.hasPlan ? .sample : live))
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
        UnitSettings.shared.reload()
        let now = Date()
        let cal = Calendar.current
        let midnight = cal.startOfDay(for: cal.date(byAdding: .day, value: 1, to: now) ?? now)

        let entries = [
            TodayTimelineEntry(date: now, snapshot: .load(asOf: now)),
            // Renders itself with progress zeroed: `load(asOf:)` sees the
            // cache's dayDate no longer matches, so the day resets on time
            // with no reload required.
            TodayTimelineEntry(date: midnight, snapshot: .load(asOf: midnight)),
        ] + (WidgetSnapshot.load()?.stopsByDay?[DayKey.string(now)] ?? []).compactMap { stop in
            // "Up next" moves on by itself once a meal or session has passed.
            guard let at = cal.date(byAdding: .minute, value: stop.minutes + 30, to: cal.startOfDay(for: now)), at > now, at < midnight else { return nil }
            return TodayTimelineEntry(date: at, snapshot: .load(asOf: at))
        } + [5, 8, 17, 21].compactMap { hour in
            // The sky changes with the hour. Entries made ahead cost none of
            // the refresh budget.
            guard let at = cal.date(bySettingHour: hour, minute: 0, second: 0, of: now), at > now else { return nil }
            return TodayTimelineEntry(date: at, snapshot: .load(asOf: at))
        }
        completion(Timeline(entries: entries.sorted { $0.date < $1.date }, policy: .after(midnight)))
    }
}

// MARK: - Shared bits

/// Widgets follow the in-app accent and light/dark choice, which the app
/// mirrors into the App Group.
private var appPalette: ThemePalette {
    ThemePalette(rawValue: UserDefaults(suiteName: appGroupID)?.string(forKey: "theme.palette") ?? "") ?? .standard
}
var accent: Color { appPalette.accents.0 }
var accent2: Color { appPalette.accents.1 }

/// nil follows the phone, as "System" does in the app.
private var forcedScheme: ColorScheme? {
    switch UserDefaults(suiteName: appGroupID)?.string(forKey: "theme.mode") {
    case "light": .light
    case "dark": .dark
    default: nil
    }
}

/// The widget's surroundings: the sky behind, and text that matches it. Text
/// used the phone's appearance over an always-dark background before, which
/// left it black on black in light mode.
struct WidgetStage<Content: View>: View {
    @Environment(\.colorScheme) private var system
    let date: Date
    let progress: Double
    var horizon: CGFloat = 0.235
    @ViewBuilder var content: (WidgetPalette) -> Content

    var body: some View {
        let scheme = forcedScheme ?? system
        let palette = WidgetPalette(accent: accent, accent2: accent2, dark: scheme == .dark)
        content(palette)
            .environment(\.colorScheme, scheme)
            .containerBackground(for: .widget) {
                WidgetSky(palette: palette, date: date, progress: progress, horizon: horizon)
                    .environment(\.colorScheme, scheme)
            }
    }
}

/// Buttons from Settings → Widgets: water logs in place, the rest open the
/// app where they say.
struct WidgetButtons: View {
    let actions: [WidgetAction]
    let waterStep: Double
    let palette: WidgetPalette

    var body: some View {
        ForEach(actions) { action in
            let face = WidgetButtonFace(action: action, waterStep: waterStep, palette: palette)
            if let url = action.url {
                Link(destination: url) { face }
            } else {
                Button(intent: LogWaterIntent()) { face }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Widget views

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayTimelineEntry

    private var s: TodaySnapshot { entry.snapshot }

    var body: some View {
        switch family {
        case .accessoryCircular: circularView
        case .accessoryRectangular: rectangularView
        case .accessoryInline: inlineView
        case .systemMedium:
            WidgetStage(date: entry.date, progress: s.dayProgress, horizon: 0.92) { palette in
                MediumTodayFace(s: s, metrics: s.metrics(.medium), palette: palette) {
                    WidgetButtons(actions: WidgetLayout.buttons(for: .medium), waterStep: s.waterStep, palette: palette)
                }
            }
        case .systemLarge:
            WidgetStage(date: entry.date, progress: s.dayProgress, horizon: 0.12) { palette in
                LargeTodayFace(s: s, metrics: s.metrics(.large), palette: palette) {
                    WidgetButtons(actions: WidgetLayout.buttons(for: .large), waterStep: s.waterStep, palette: palette)
                }
            }
        default:
            WidgetStage(date: entry.date, progress: s.dayProgress) { palette in
                SmallTodayFace(s: s, metric: s.metrics(.small).first ?? .calories, palette: palette)
            }
        }
    }

    // Lock screen: the same metric as the small widget. It used to show the
    // streak inside a ring that was secretly water.
    private var circularView: some View {
        let metric = s.metrics(.small).first ?? .calories
        let r = s.reading(metric)
        return Gauge(value: min(1, r.progress ?? 0)) {
            Image(systemName: metric.icon)
        } currentValueLabel: {
            Text(r.headline).minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircular)
        .containerBackground(for: .widget) { Color.clear }
    }

    // Lock screen: streak + calories + water
    private var rectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "flame.fill")
                Text("\(s.streak) day streak")
            }
            .font(.headline)
            Text(s.caloriesLeft >= 0 ? "\(s.caloriesLeft) cal left" : "\(-s.caloriesLeft) cal over")
            Text("\(Units.waterTotalAmount(s.water))/\(Units.waterGoal(s.waterGoal)) water")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inlineView: some View {
        Text(s.caloriesLeft >= 0 ? "🔥\(s.streak)  ·  \(s.caloriesLeft) cal left"
                                 : "🔥\(s.streak)  ·  \(-s.caloriesLeft) cal over")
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
                WidgetStreak(streak: context.state.streak)
                Spacer()
                liveStat("fork.knife",
                         context.state.caloriesLeft >= 0
                            ? "\(context.state.caloriesLeft) left"
                            : "\(-context.state.caloriesLeft) over",
                         context.state.caloriesLeft >= 0 ? accent : over)
                liveStat("bolt.fill",
                         "\(context.state.proteinGrams)/\(context.state.proteinTarget)g",
                         context.state.proteinGrams >= context.state.proteinTarget ? accent : .primary)
                liveStat("drop.fill",
                         "\(Units.waterTotalAmount(context.state.water ?? Double(context.state.waterOz)))/\(Units.waterGoalAmount(context.state.waterGoal))\(Units.waterUnit)",
                         context.state.waterOz >= context.state.waterGoal ? accent : .primary)
            }
            .padding(14)
            .environment(\.colorScheme, .dark)
            .activityBackgroundTint(Color(hex: 0x0A0D13))
            .activitySystemActionForegroundColor(accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    WidgetStreak(streak: context.state.streak)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.caloriesLeft >= 0
                         ? "\(context.state.caloriesLeft) cal left"
                         : "\(-context.state.caloriesLeft) cal over")
                        .font(readoutFont(17))
                        .foregroundStyle(context.state.caloriesLeft >= 0 ? accent : over)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 10) {
                        liveBar("bolt.fill", "Protein", context.state.proteinGrams, context.state.proteinTarget)
                        liveBar("drop.fill", "Water", context.state.waterOz, context.state.waterGoal,
                                text: "\(Units.waterTotalAmount(context.state.water ?? Double(context.state.waterOz)))/\(Units.waterGoal(context.state.waterGoal))")
                    }
                }
            } compactLeading: {
                Image(systemName: "flame.fill")
                    .foregroundStyle(.orange)
            } compactTrailing: {
                Text("\(abs(context.state.caloriesLeft))")
                    .font(readoutFont(14))
                    .foregroundStyle(context.state.caloriesLeft >= 0 ? accent : over)
            } minimal: {
                Image(systemName: "flame.fill")
                    .foregroundStyle(.orange)
            }
        }
    }
}

private let over = Color(hex: 0xE11D48)

private func liveBar(_ icon: String, _ label: String, _ value: Int, _ total: Int, text: String? = nil) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2)
            Text(label).font(.caption)
            Spacer()
            Text(text ?? "\(value)/\(total)").font(readoutFont(14))
        }
        ProgressView(value: min(1, Double(value) / Double(max(1, total)))).tint(accent)
    }
}

private func liveStat(_ icon: String, _ text: String, _ color: Color) -> some View {
    VStack(spacing: 3) {
        Image(systemName: icon)
            .font(.caption)
            .foregroundStyle(.secondary)
        Text(text)
            .font(readoutFont(14))
            .foregroundStyle(color)
    }
}

@main
struct FitnessWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        ProteinWidget()
        FitnessLiveActivity()
        RestLiveActivity()
        ShoppingListWidget()
        ShoppingLiveActivity()
    }
}
