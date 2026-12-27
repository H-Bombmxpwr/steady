import Charts
import SwiftUI

/// What the training load means for today, and the six weeks behind it.
struct FormCard: View {
    let plan: Plan
    let profile: UserProfile
    @State private var recovery = Recovery()

    static let info = "Fitness is your training averaged over six weeks, fatigue over one. Form is the gap: below zero means you're carrying fatigue, which is how fitness gets built. The dashed part is where your plan takes you. Worked out on this phone from how long and how hard your workouts were."
    static let intervalsInfo = info + " While Intervals.icu is connected, fitness and fatigue are its numbers."

    var body: some View {
        if let read = TrainingCoach.read(plan: plan, profile: profile, recovery: recovery) {
            Card(title: DashCard.form.label, icon: DashCard.form.icon, tint: Self.tint(read.advice.mood), info: read.fromIntervals ? Self.intervalsInfo : Self.info) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(read.advice.title).font(.system(.title3).bold())
                    Text(read.advice.line).font(.footnote).foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("form.advice")

                if read.advice.mood != .learning { LoadChart(days: read.days.suffix(42), ahead: read.ahead).frame(height: 96) }

                if read.advice.mood != .learning, let now = read.days.last {
                    HStack(spacing: 0) {
                        reading("Fitness", now.fitness, Theme.accent)
                        reading("Fatigue", now.fatigue, Theme.warn)
                        reading("Form", now.form, Self.tint(read.advice.mood), signed: true)
                    }
                }
            }
            .task { recovery = await HealthKitService.shared.recovery(days: 30) }
        }
    }

    private func reading(_ label: String, _ value: Double, _ tint: Color, signed: Bool = false) -> some View {
        let n = Int(value.rounded())
        return VStack(alignment: .leading, spacing: 1) {
            Text(signed && n > 0 ? "+\(n)" : "\(n)").font(Theme.readout(22)).foregroundStyle(tint)
            Text(label).font(.caption2).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    static func tint(_ mood: TrainingCoach.Mood) -> Color {
        switch mood {
        case .fresh: Theme.waterTint
        case .learning, .steady: Theme.sleepTint
        case .building: Theme.accent
        case .tired: Theme.warn
        }
    }
}

struct LoadChart: View {
    let days: [LoadDay]
    var ahead: [LoadDay] = []

    var body: some View {
        Chart {
            ForEach(days) { d in
                AreaMark(x: .value("Date", d.date), y: .value("Fitness", d.fitness))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                line(d, d.fitness, "Fitness", Theme.accent, StrokeStyle(lineWidth: 2.5, lineCap: .round))
                line(d, d.fatigue, "Fatigue", Theme.warn, StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            // Joined to the last real day, so the line carries on.
            ForEach(ahead.isEmpty ? [] : days.suffix(1) + ahead) { d in
                line(d, d.fitness, "Fitness ahead", Theme.accent.opacity(0.7), StrokeStyle(lineWidth: 2, dash: [3, 4]))
                line(d, d.fatigue, "Fatigue ahead", Theme.warn.opacity(0.7), StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            }
        }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in
            AxisValueLabel {
                if let day = v.as(Date.self) { Text(day, format: .dateTime.month(.abbreviated).day()).fixedSize() }
            }
            .foregroundStyle(Theme.textDim)
        } }
        .chartYScale(domain: 0...max(20, (days + ahead).map { max($0.fitness, $0.fatigue) }.max() ?? 0) * 1.08)
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { AxisValueLabel().foregroundStyle(Theme.textDim); AxisGridLine().foregroundStyle(Theme.hairline) } }
        .accessibilityLabel("Fitness and fatigue over time")
    }

    private func line(_ d: LoadDay, _ value: Double, _ series: String, _ tint: Color, _ style: StrokeStyle) -> some ChartContent {
        LineMark(x: .value("Date", d.date), y: .value("Load", value), series: .value("Line", series))
            .foregroundStyle(tint).lineStyle(style).interpolationMethod(.monotone)
    }
}
