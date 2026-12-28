import SwiftUI

// MARK: - Snapshot of today's numbers (read from the shared App Group store)

struct TodaySnapshot {
    /// Made-up but believable, for the widget gallery and an unconfigured editor.
    static let sample = TodaySnapshot(caloriesEaten: 1240, calorieBudget: 2000, protein: 92, proteinTarget: 140, waterOz: 64,
                                      waterGoal: 96, streak: 12, hasPlan: true, currentWeight: 182, startingWeight: 190,
                                      carbs: 130, workoutMinutes: 0, plannedWorkouts: ["Upper Body"],
                                      next: PlanStop(minutes: 750, title: "Lunch", detail: "about 610 cal", isWorkout: false), sleepHours: 7.4)

    var caloriesEaten = 0
    var calorieBudget = 2000
    var protein = 0
    var proteinTarget = 120
    var waterOz = 0
    var waterGoal = 96
    var waterStep = 8.0
    var waterExact: Double? = nil
    var water: Double { waterExact ?? Double(waterOz) }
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
    var next: PlanStop?
    var sleepHours: Double?
    var sleepGoal: Double = 8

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
        snapshot.waterStep = cached.waterStepExact ?? Double(max(1, cached.waterStep))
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

        if let b = cached.budgetByDay?[DayKey.string(asOf)], b.count == 3 {
            (snapshot.calorieBudget, snapshot.proteinTarget, snapshot.waterGoal) = (b[0], b[1], b[2])
        }
        let c = Calendar.current.dateComponents([.hour, .minute], from: asOf)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        // Half an hour's grace: lunch is still next at ten past twelve.
        snapshot.next = cached.stopsByDay?[DayKey.string(asOf)]?.first { $0.minutes + 30 > minute }
        snapshot.sleepHours = SleepNote.hours(on: asOf)
        snapshot.sleepGoal = cached.sleepGoal ?? 8

        // Trust the cached totals only if the cache belongs to the same day
        // this entry renders on; if the app hasn't run since midnight, show
        // targets with zero progress rather than yesterday's numbers.
        if let day = cached.dayDate, Calendar.current.isDate(day, inSameDayAs: asOf) {
            snapshot.caloriesEaten = cached.caloriesEaten
            snapshot.protein = cached.protein
            snapshot.waterOz = cached.waterOz
            snapshot.waterExact = cached.waterExact
            snapshot.carbs = cached.carbs
            snapshot.workoutMinutes = cached.workoutMinutes
            snapshot.workoutCount = cached.workoutCount
        }
        return snapshot
    }
}

// MARK: - Faces
//
// What each widget looks like, drawn from plain values. The widget extension
// and the editor in Settings both use these, so the preview can't drift from
// the real thing.

struct WidgetPalette {
    var accent: Color
    var accent2: Color
    var dark: Bool

    var background: Color { Color(hex: dark ? 0x0A0D13 : 0xEFF2F7) }
    var tile: Color { dark ? .white.opacity(0.09) : .white.opacity(0.85) }
    var over: Color { Color(hex: 0xE11D48) }
}

/// The app's sky, holding still: right for the hour, edge lit by the day.
struct WidgetSky: View {
    let palette: WidgetPalette
    let date: Date
    let progress: Double
    /// Where the planet crests, as a share of the height.
    var horizon: CGFloat = 0.3

    var body: some View {
        GeometryReader { geo in
            let phase = SkyPhase(date: date)
            let y = geo.size.height * horizon
            let edge = PlanetCurve(horizon: y)
            let lit = min(1, max(0, progress))
            ZStack(alignment: .top) {
                palette.background
                LinearGradient(colors: phase.colors(dark: palette.dark), startPoint: .top, endPoint: .bottom)
                    .frame(height: y + 40)
                Canvas { ctx, size in
                    var rng = SeededRandom(seed: 75)
                    let ink = Color(hex: palette.dark ? 0xEAF1FF : 0x4A5B7C)
                    for _ in 0..<Int(size.width * size.height / 700) {
                        let d = CGFloat.random(in: 0.8...2, using: &rng)
                        let at = CGPoint(x: .random(in: 0...size.width, using: &rng), y: .random(in: 0...size.height, using: &rng))
                        ctx.fill(Path(ellipseIn: CGRect(origin: at, size: CGSize(width: d, height: d))),
                                 with: .color(ink.opacity(.random(in: 0.2...0.8, using: &rng) * phase.starStrength)))
                    }
                }
                .frame(height: y + 30)
                // No blur: a wide faint stroke reads the same and costs a
                // widget's small memory budget nothing.
                edge.stroke(palette.accent.opacity(0.08 + 0.1 * lit), lineWidth: 14)
                edge.stroke(palette.accent.opacity(0.10 + 0.1 * lit), lineWidth: 6)
                PlanetFace(horizon: y).fill(palette.background)
                edge.stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
                edge.trim(from: 0.5 - lit / 2, to: 0.5 + lit / 2)
                    .stroke(LinearGradient(colors: [palette.accent, palette.accent2], startPoint: .leading, endPoint: .trailing),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
    }
}

/// One metric, however it's best shown: a dial toward a target where there
/// is one, a plain value where there isn't.
struct MetricReading {
    var headline: String
    var caption: String
    var progress: Double?
    var over = false

    init(_ headline: String, _ caption: String, _ progress: Double? = nil, over: Bool = false) {
        self.headline = headline; self.caption = caption; self.progress = progress; self.over = over
    }
}

extension TodaySnapshot {
    func reading(_ metric: WidgetMetric) -> MetricReading {
        func share(_ a: Int, _ b: Int) -> Double { Double(a) / Double(max(1, b)) }
        switch metric {
        case .calories:
            return MetricReading("\(abs(caloriesLeft))", caloriesLeft >= 0 ? "cal left" : "cal over",
                                 share(caloriesEaten, calorieBudget), over: caloriesLeft < 0)
        case .protein: return MetricReading("\(protein)", "of \(proteinTarget) g", share(protein, proteinTarget))
        case .water: return MetricReading(Units.waterTotalAmount(water), "of \(Units.waterGoal(waterGoal))", share(waterOz, waterGoal))
        case .carbs: return MetricReading("\(carbs)", "g carbs")
        case .workout:
            // Mirrors the app's Today card: done, planned (by name), or rest.
            if workedOut { return MetricReading(workoutMinutes > 0 ? "\(workoutMinutes)" : "Done", workoutMinutes > 0 ? "min done" : "workout", 1) }
            guard let planned = plannedWorkouts else { return MetricReading("—", "no workout", 0) }
            guard let first = planned.first else { return MetricReading("Rest", "rest day") }
            return MetricReading(first, planned.count > 1 ? "+\(planned.count - 1) more" : "planned", 0)
        case .next:
            guard let next else { return MetricReading("Clear", "nothing left") }
            return MetricReading(next.title, next.time)
        case .sleep:
            guard let sleepHours else { return MetricReading("—", "no sleep yet", 0) }
            return MetricReading(SleepNote.text(sleepHours), "last night", sleepHours / max(1, sleepGoal))
        case .weight:
            return MetricReading(currentWeight > 0 ? Units.weightValue(currentWeight) : "—",
                                 weightLost >= 0.1 ? "\(Units.weightUnit), down \(Units.weightValue(weightLost, 1...1))" : Units.weightUnit)
        }
    }

    /// How far through the day, for the planet's edge.
    var dayProgress: Double {
        let goals = Set(trackedGoals ?? ["calories", "protein", "water", "workout"])
        var parts: [Double] = []
        for metric in [WidgetMetric.calories, .protein, .water, .workout] where goals.contains(metric.rawValue) {
            // A rest day asks nothing of the workout goal.
            if metric == .workout, plannedWorkouts?.isEmpty == true, !workedOut { continue }
            let r = reading(metric)
            parts.append(r.over ? 0 : min(1, r.progress ?? 0))
        }
        return parts.isEmpty ? 0 : parts.reduce(0, +) / Double(parts.count)
    }
}

struct WidgetStreak: View {
    let streak: Int
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "flame.fill")
                .font(.footnote)
                .foregroundStyle(streak > 0 ? Color(hex: 0xF97316) : .secondary)
            Text("\(streak)").font(readoutFont(19))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(streak) day streak")
    }
}

/// A dial with its reading inside; the caption sits in the dial's open end.
struct WidgetDial: View {
    let metric: WidgetMetric
    let reading: MetricReading
    let palette: WidgetPalette

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                if let progress = reading.progress {
                    TickGauge(value: progress, tint: reading.over ? palette.over : metric.tint, ticks: side < 90 ? 31 : 41)
                        .frame(width: side, height: side)
                }
                VStack(spacing: 0) {
                    Text(reading.headline)
                        .font(readoutFont(side * 0.27))
                        .foregroundStyle(reading.over ? palette.over : .primary)
                    Text(reading.caption)
                        .font(.system(size: max(8.5, side * 0.095)))
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: side * (reading.progress == nil ? 1 : 0.6))
                Image(systemName: metric.icon)
                    .font(.system(size: side * 0.12, weight: .semibold))
                    .foregroundStyle(metric.tint)
                    .offset(y: side * (reading.progress == nil ? -0.34 : 0.38))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(metric.label), \(reading.headline) \(reading.caption)")
    }
}

struct SmallTodayFace: View {
    let s: TodaySnapshot
    let metric: WidgetMetric
    let palette: WidgetPalette

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                WidgetStreak(streak: s.streak)
                Spacer()
                Text(metric.label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            WidgetDial(metric: metric, reading: s.reading(metric), palette: palette)
        }
    }
}

struct MediumTodayFace<Buttons: View>: View {
    let s: TodaySnapshot
    let metrics: [WidgetMetric]
    let palette: WidgetPalette
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(metrics) { WidgetDial(metric: $0, reading: s.reading($0), palette: palette) }
            }
            HStack(spacing: 8) {
                WidgetStreak(streak: s.streak).padding(.trailing, 2)
                buttons
            }
        }
    }
}

struct LargeTodayFace<Buttons: View>: View {
    let s: TodaySnapshot
    let metrics: [WidgetMetric]
    let palette: WidgetPalette
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                WidgetStreak(streak: s.streak)
                Text("day streak").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let d = s.goalDate {
                    Text("Goal est. \(d.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            let rows = stride(from: 0, to: metrics.count, by: 3).map { Array(metrics[$0..<min($0 + 3, metrics.count)]) }
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row) { WidgetDial(metric: $0, reading: s.reading($0), palette: palette) }
                }
            }
            HStack(spacing: 8) { buttons }
        }
    }
}

struct SmallProteinFace: View {
    let s: TodaySnapshot
    let palette: WidgetPalette

    var body: some View {
        VStack(spacing: 2) {
            HStack {
                Text("Protein").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                if s.protein >= s.proteinTarget {
                    Image(systemName: "checkmark.circle.fill").font(.footnote).foregroundStyle(palette.accent)
                }
            }
            WidgetDial(metric: .protein, reading: s.reading(.protein), palette: palette)
        }
    }
}

struct MediumProteinFace<Buttons: View>: View {
    let s: TodaySnapshot
    let palette: WidgetPalette
    @ViewBuilder var buttons: Buttons

    var body: some View {
        let left = max(0, s.proteinTarget - s.protein)
        HStack(spacing: 16) {
            WidgetDial(metric: .protein, reading: s.reading(.protein), palette: palette).frame(width: 124)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Protein").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text(left == 0 ? "Target hit" : "\(left) g to go").font(readoutFont(22)).lineLimit(1).minimumScaleFactor(0.7)
                }
                HStack(spacing: 8) { buttons }
            }
        }
    }
}

struct WidgetButtonFace: View {
    let action: WidgetAction
    let waterStep: Double
    let palette: WidgetPalette

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: action.icon).font(.caption.weight(.semibold)).foregroundStyle(tint)
            Text(action == .logWater ? "+\(Units.water(waterStep))" : action.shortLabel)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.tile))
        .contentShape(Rectangle())
        .accessibilityLabel(action == .logWater ? "Add \(Units.waterAmount(waterStep)) \(Units.waterName) of water" : action.label)
    }

    private var tint: Color {
        switch action {
        case .logFood: WidgetMetric.calories.tint
        case .logWater: WidgetMetric.water.tint
        case .logWorkout: WidgetMetric.workout.tint
        case .today, .dayPlan, .calendar: palette.accent
        }
    }
}
