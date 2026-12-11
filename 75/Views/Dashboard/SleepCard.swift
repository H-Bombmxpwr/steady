import SwiftUI

/// Last night's sleep from Apple Health against the person's goal. Hidden
/// entirely when Health has no sleep for them (no Watch, no sleep app, or
/// Health not connected) — an empty card would just be noise.
struct SleepCard: View {
    let plan: Plan
    @Environment(\.scenePhase) private var scenePhase

    /// Hours by the day each night *ended*; nil until loaded.
    @State private var nights: [Date: Double]?

    private var today: Date { Calendar.current.startOfDay(for: Date()) }
    private var lastNight: Double? { nights?[today] }
    private var goal: Double { plan.sleepGoalHours }

    /// Average over the last week of recorded nights (not counting tonight-to-be).
    private var weekAverage: Double? {
        guard let nights else { return nil }
        let cal = Calendar.current
        let week = (1...7).compactMap { nights[cal.date(byAdding: .day, value: -$0, to: today)!] }
        guard week.count >= 3 else { return nil }
        return week.reduce(0, +) / Double(week.count)
    }

    var body: some View {
        Group {
            if let nights, !nights.isEmpty {
                Card(title: "Sleep", icon: "bed.double.fill", tint: Theme.sleepTint) {
                    if let hours = lastNight {
                        let short = hours < goal - 0.05
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(Self.hoursText(hours))
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                            Text("last night").foregroundStyle(Theme.textDim)
                        }
                        ProgressView(value: min(1, hours / max(1, goal)))
                            .tint(short ? Theme.warn : Theme.sleepTint)
                        Text(short
                             ? "\(Self.hoursText(goal - hours)) short of your \(Self.hoursText(goal)) goal — try to get more sleep tonight."
                             : "You hit your \(Self.hoursText(goal)) goal. Nice.")
                            .font(.subheadline)
                            .foregroundStyle(short ? Theme.warn : .primary)
                    } else {
                        Text("No sleep recorded for last night yet.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textDim)
                    }
                    if let avg = weekAverage {
                        Text("7-night average: \(Self.hoursText(avg))")
                            .font(.caption)
                            .foregroundStyle(Theme.textDim)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .dataRefreshed)) { _ in
            Task { await load() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
        }
    }

    private func load() async {
        nights = await HealthKitService.shared.nightlySleepHours(days: 14)
    }

    /// 7.5 → "7h 30m", 8 → "8h".
    static func hoursText(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
