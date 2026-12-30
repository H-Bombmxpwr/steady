import SwiftUI
import SwiftData
import WidgetKit

/// Last night against the goal, the week behind it, and when to be in bed
/// tonight. Bedtime comes from the day plan, so there's something here even
/// with no watch to record sleep.
struct SleepCard: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HealthKitService.enabledKey) private var healthEnabled = false

    /// Recorded hours by the day each night *ended*; nil until loaded.
    @State private var recorded: [Date: Double]?
    @State private var typing = false
    @State private var recovery = Recovery()
    @State private var bedtime: Bedtime?

    private var today: Date { Calendar.current.startOfDay(for: Date()) }
    /// Typed ones fill the gaps.
    private var nights: [Date: Double] { plan.withTypedSleep(recorded ?? [:]) }
    private var lastNight: Double? { nights[today] }
    private var goal: Double { plan.sleepGoalHours }

    /// The last seven nights, oldest first.
    private var week: [(date: Date, hours: Double?)] {
        (0..<7).reversed().compactMap { offset in
            Calendar.current.date(byAdding: .day, value: -offset, to: today).map { ($0, nights[$0]) }
        }
    }

    var body: some View {
        Folding(done: lastNight.map(plan.sleepMet) ?? false, title: "Sleep", line: lastNight.map(Self.hoursText) ?? "",
                tint: Theme.sleepTint) { card }
        .task { await load() }
        .sheet(isPresented: $typing) { TypeSleepSheet(plan: plan, date: today) }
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
                let met = plan.sleepMet(hours)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Self.hoursText(hours)).font(Theme.readout(30))
                    Text("last night").foregroundStyle(Theme.textDim)
                    Spacer()
                    Text(met ? "Goal met" : "\(Self.hoursText(goal - hours)) short")
                        .font(.subheadline)
                        .foregroundStyle(met ? Theme.accent : Theme.warn)
                }
            } else {
                Text(healthEnabled ? "No sleep recorded for last night yet."
                                   : "Type in last night, or turn on Apple Health in Settings → Connections to have your nights fill in.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textDim)
            }

            // A recorded night is what it is.
            if recorded != nil, recorded?[today] == nil {
                Button(lastNight == nil ? "Add last night's sleep" : "Change last night's sleep") { typing = true }
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("sleep.type")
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
                                      : AnyShapeStyle(Theme.sleepTint.opacity(plan.sleepMet(night.hours ?? 0) ? 1 : 0.45)))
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
        recorded = await HealthKitService.shared.bringInSleep(for: plan)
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

/// Hours slept, for a night nothing recorded.
struct TypeSleepSheet: View {
    let plan: Plan
    /// The day the night ended.
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var hours = 8.0

    private var typed: Double? { plan.dayLog(on: date)?.sleepTyped }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    Stepper(value: $hours, in: 0.25...16, step: 0.25) {
                        Text(SleepNote.text(hours)).font(Theme.readout(30)).contentTransition(.numericText())
                    }
                    .accessibilityValue(SleepNote.text(hours))
                    .accessibilityIdentifier("sleep.hours")
                } header: {
                    Text("Slept")
                } footer: {
                    Text("If Apple Health or Intervals.icu records this night, that's used instead.")
                }
                if typed != nil {
                    Section { Button("Remove", role: .destructive) { save(nil) } }
                }
            }
            .themedForm()
            .navigationTitle(Calendar.current.isDateInToday(date) ? "Last Night" : "Night Before \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(hours) }.accessibilityIdentifier("sleep.save") }
            }
        }
        .presentationDetents([.medium])
        .themedRoot()
        .onAppear { hours = typed ?? plan.sleepGoalHours }
    }

    private func save(_ hours: Double?) {
        plan.typeSleep(hours, on: date)
        try? plan.modelContext?.save()
        if Calendar.current.isDateInToday(date) { SleepNote.clear() }
        Haptics.success()
        // For the widgets and tonight's bedtime.
        Task {
            await HealthKitService.shared.bringInSleep(for: plan)
            WidgetCenter.shared.reloadAllTimelines()
        }
        dismiss()
    }
}

/// The night before a day, at the top of its plan.
struct NightRow: View {
    let plan: Plan
    let date: Date
    let showsRecovery: Bool
    @State private var recorded: Double?
    @State private var loaded = false
    @State private var typing = false
    @State private var recovery = Recovery()

    private var hours: Double? { recorded ?? plan.dayLog(on: date)?.sleepTyped }
    /// Offered where it counts, for a night that's over and has nothing.
    private var asks: Bool { loaded && hours == nil && date <= Date() && plan.sleepGoalSince.map { date >= $0 } ?? false }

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
                if loaded, recorded == nil {
                    Button("Change") { typing = true }.font(.caption.weight(.semibold)).accessibilityIdentifier("dayplan.sleep.change")
                }
                if showsRecovery, Calendar.current.isDateInToday(date) { RecoveryLine(recovery: recovery) }
            } else if asks {
                Button { typing = true } label: {
                    Label("Add how long you slept", icon: "bed.double.fill").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityIdentifier("dayplan.sleep.add")
            }
        }
        .sheet(isPresented: $typing) { TypeSleepSheet(plan: plan, date: date) }
        .padding(hours == nil && !asks ? 0 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if hours != nil || asks { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface) }
        }
        .task(id: date) {
            recorded = nil
            loaded = false
            let back = max(0, date.days(to: Calendar.current.startOfDay(for: Date())))
            guard date <= Date(), back < 60 else { loaded = true; return }
            let nights = await HealthKitService.shared.nightlySleepHours(days: back + 1)
            guard !Task.isCancelled else { return }
            recorded = nights[date]
            loaded = true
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
