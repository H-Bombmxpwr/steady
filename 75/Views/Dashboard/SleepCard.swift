import SwiftUI
import SwiftData

/// Last night against the goal, the week behind it, and when to be in bed
/// tonight. Bedtime comes from the day plan, so there's something here even
/// with no watch to record sleep.
struct SleepCard: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HealthKitService.enabledKey) private var healthEnabled = false

    /// Hours by the day each night *ended*; nil until loaded.
    @State private var nights: [Date: Double]?
    @State private var recovery = Recovery()
    @State private var bedtime: Bedtime?

    private var today: Date { Calendar.current.startOfDay(for: Date()) }
    private var lastNight: Double? { nights?[today] }
    private var goal: Double { plan.sleepGoalHours }

    /// The last seven nights, oldest first.
    private var week: [(date: Date, hours: Double?)] {
        (0..<7).reversed().compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: today).map { ($0, nights?[$0]) }
        }
    }

    var body: some View {
        Folding(done: (lastNight ?? 0) >= goal - 0.05, title: "Sleep", line: lastNight.map(Self.hoursText) ?? "",
                tint: Theme.sleepTint) { card }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .dataRefreshed)) { _ in
            Task { await load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
    }

    private var card: some View {
        Card(title: "Sleep", icon: "bed.double.fill", tint: Theme.sleepTint) {
            if let hours = lastNight {
                let short = goal - hours
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Self.hoursText(hours)).font(Theme.readout(30))
                    Text("last night").foregroundStyle(Theme.textDim)
                    Spacer()
                    Text(short > 0.05 ? "\(Self.hoursText(short)) short" : "Goal met")
                        .font(.subheadline)
                        .foregroundStyle(short > 0.05 ? Theme.warn : Theme.accent)
                }
            } else {
                Text(healthEnabled ? "No sleep recorded for last night yet."
                                   : "Turn on Apple Health in Settings → Connections to see your nights here.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textDim)
            }

            if week.contains(where: { $0.hours != nil }) { weekBars }
            RecoveryLine(recovery: recovery)
            if let bedtime {
                Label("In bed by \(BedtimeRow.clock(bedtime.minutes)). \(bedtime.line(goal: goal))", icon: "moon.zzz.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var weekBars: some View {
        let known = week.compactMap(\.hours)
        let top = max(goal, known.max() ?? goal) * 1.05
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(week, id: \.date) { night in
                        VStack(spacing: 4) {
                            Spacer(minLength: 0)
                            Capsule()
                                .fill(night.hours == nil ? AnyShapeStyle(Theme.surface2)
                                      : AnyShapeStyle(Theme.sleepTint.opacity((night.hours ?? 0) >= goal - 0.05 ? 1 : 0.45)))
                                .frame(width: 12, height: max(12, 44 * (night.hours ?? 0) / top))
                            Text(night.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2).foregroundStyle(Theme.textDim)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(height: 62)
            if known.count >= 3 {
                Text("\(Self.hoursText(known.reduce(0, +) / Double(known.count))) a night this week")
                    .font(.caption).foregroundStyle(Theme.textDim)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(week.map { "\($0.date.formatted(.dateTime.weekday(.wide))) \($0.hours.map(Self.hoursText) ?? "not recorded")" }
            .joined(separator: ", "))
    }

    private func load() async {
        bedtime = plan.bedtime(on: today, profile: profile)
        nights = await HealthKitService.shared.nightlySleepHours(days: 14)
        await HealthKitService.shared.refreshSleepWeek()
        bedtime = plan.bedtime(on: today, profile: profile)
        if profile.mode == .athlete { recovery = await HealthKitService.shared.recovery(days: 30) }
    }

    static func hoursText(_ hours: Double) -> String { SleepNote.text(hours) }
}

/// Resting heart rate and variability, each against its own usual.
struct RecoveryLine: View {
    let recovery: Recovery

    var body: some View {
        let resting = Recovery.latest(recovery.resting), hrv = Recovery.latest(recovery.hrv)
        if resting != nil || hrv != nil {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 16) {
                    if let resting { reading("heart.fill", "Resting", resting, "bpm") }
                    if let hrv { reading("waveform.path.ecg", "HRV", hrv, "ms") }
                    Spacer(minLength: 0)
                }
                if let note = recovery.note {
                    Text(note).font(.caption).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func reading(_ icon: String, _ label: String, _ value: (now: Double, usual: Double?), _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("\(label) \(Int(value.now.rounded())) \(unit)", icon: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.sleepTint)
            if let usual = value.usual {
                Text("usually \(Int(usual.rounded()))").font(.caption2).foregroundStyle(Theme.textDim)
            }
        }
    }
}

/// The night before a day, at the top of its plan.
struct NightRow: View {
    let plan: Plan
    let date: Date
    let showsRecovery: Bool
    @State private var hours: Double?
    @State private var recovery = Recovery()

    var body: some View {
        // Always in the tree, so the task below runs while there's nothing yet.
        VStack(alignment: .leading, spacing: 8) {
            if let hours {
                HStack(spacing: 10) {
                    Image(icon: "bed.double.fill").foregroundStyle(Theme.sleepTint).frame(width: 24)
                    Text("Slept \(SleepNote.text(hours))").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("goal \(SleepNote.text(plan.sleepGoalHours))").font(.caption).foregroundStyle(Theme.textDim)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("dayplan.slept")
                if showsRecovery, Calendar.current.isDateInToday(date) { RecoveryLine(recovery: recovery) }
            }
        }
        .padding(hours == nil ? 0 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if hours != nil { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface) }
        }
        .task(id: date) {
            hours = nil
            let back = max(0, date.days(to: Calendar.current.startOfDay(for: Date())))
            guard date <= Date(), back < 60 else { return }
            let nights = await HealthKitService.shared.nightlySleepHours(days: back + 1)
            guard !Task.isCancelled else { return }
            hours = nights[date]
            if showsRecovery, back == 0 { recovery = await HealthKitService.shared.recovery(days: 30) }
        }
    }
}

/// The end of the day: when to be in bed for what tomorrow starts with.
struct BedtimeRow: View {
    let bedtime: Bedtime
    let goal: Double

    var body: some View {
        HStack(spacing: 10) {
            Image(icon: "moon.zzz.fill").foregroundStyle(Theme.sleepTint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("In bed by \(Self.clock(bedtime.minutes))").font(.subheadline.weight(.semibold))
                Text(bedtime.line(goal: goal)).font(.caption).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dayplan.bedtime")
    }

    static func clock(_ minutes: Int) -> String {
        PlanStop(minutes: minutes, title: "", detail: "", isWorkout: false).time
    }
}

/// The next thing on the day plan, one tap from it, on every dashboard.
struct UpNextRow: View {
    let plan: Plan
    let profile: UserProfile
    let date: Date
    @Environment(\.openDay) private var openDay
    /// Read below, so choosing a dish changes the name here.
    @Query private var dishes: [MealAssignment]

    var body: some View {
        let _ = dishes.count
        TimelineView(.periodic(from: .now, by: 300)) { context in
            if let next = plan.stops(on: date, profile: profile, now: context.date).first {
                Button { openDay(DayRequest(date: date)) } label: {
                    HStack(spacing: 12) {
                        Image(icon: next.isWorkout ? "figure.run" : "fork.knife")
                            .foregroundStyle(next.isWorkout ? Theme.workoutTint : Theme.foodTint)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(next.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(next.detail).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text(next.time).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textDim)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.textDim)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Opens the day plan")
                .accessibilityIdentifier("dashboard.next")
            }
        }
    }
}
