import Charts
import SwiftUI

/// How an exercise has gone: a chart, the bests, and the latest sessions.
struct ExerciseHistorySection: View {
    var plan: Plan
    let exerciseName: String
    /// Every session, rather than the last few.
    var full = false

    private enum Measure: String, CaseIterable, Identifiable {
        case max = "Est. 1RM", top = "Top set", volume = "Volume"
        var id: String { rawValue }
        func value(_ s: LiftHistory.Session) -> Double? {
            switch self {
            case .max: s.oneRepMax
            case .top: s.topWeight
            case .volume: s.volume > 0 ? s.volume : nil
            }
        }
    }
    @State private var measure = Measure.max

    var body: some View {
        if let history = LiftHistory.of(exerciseName, in: plan) {
            Section {
                if history.isWeighted, history.sessions.count >= 2 {
                    Picker("Chart", selection: $measure) { ForEach(Measure.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("lift.measure")
                    chart(history)
                }
                if let best = history.best, let max = best.oneRepMax {
                    LabeledContent("Best est. 1RM", value: "\(Units.weight(max, 0...0)) · \(day(best.date))")
                        .accessibilityIdentifier("lift.best")
                }
                if let heavy = history.heaviest, let top = heavy.topWeight {
                    LabeledContent("Heaviest set", value: "\(Units.lift(top)) · \(day(heavy.date))")
                } else if let most = history.sessions.max(by: { $0.mostReps < $1.mostReps }) {
                    LabeledContent("Most reps in a set", value: "\(most.mostReps) · \(day(most.date))")
                }
            } header: {
                Text("Progress")
            } footer: {
                if history.best != nil {
                    Text("Estimated one-rep max: weight × (1 + reps ÷ 30), from sets of \(OneRepMax.mostReps) reps or fewer. It's a guide for comparing sessions, not a weight to try.")
                }
            }
            Section(full ? "Every session" : "Latest") {
                ForEach(full ? history.sessions.reversed() : Array(history.sessions.suffix(3).reversed())) { s in
                    Text(SetSlots.summary(.init(date: s.date, sets: s.sets))).font(.footnote)
                }
            }
        }
    }

    private func day(_ date: Date) -> String {
        date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
                       ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    @ViewBuilder private func chart(_ history: LiftHistory) -> some View {
        let points = history.sessions.compactMap { s in measure.value(s).map { (date: s.date, value: Units.shownWeight($0)) } }
        if points.isEmpty {
            Text("No sets of \(OneRepMax.mostReps) reps or fewer to estimate from.").font(.footnote).foregroundStyle(.secondary)
        } else {
            Chart(points, id: \.date) { p in
                LineMark(x: .value("Date", p.date), y: .value(measure.rawValue, p.value))
                    .foregroundStyle(Theme.gradient)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                PointMark(x: .value("Date", p.date), y: .value(measure.rawValue, p.value)).foregroundStyle(Theme.accent)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartYAxisLabel(Units.weightUnit)
            .frame(height: 160)
            .padding(.vertical, 4)
        }
    }
}

/// Every exercise ever logged, latest first.
struct LiftsView: View {
    let plan: Plan
    @State private var query = ""

    var body: some View {
        let all = LiftHistory.all(in: plan)
        let shown = query.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(query) }
        PanelList {
            if all.isEmpty {
                Text("Exercises show up here once you've logged sets of them.").foregroundStyle(.secondary)
            }
            ForEach(shown) { lift in
                NavigationLink { LiftView(plan: plan, name: lift.name) } label: { row(lift) }
            }
        }
        .themedForm()
        .navigationTitle("Lifts")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search your exercises")
    }

    private func row(_ lift: LiftHistory) -> some View {
        let last = lift.sessions.last!
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(lift.name).lineLimit(2)
                Text("\(last.date.formatted(.dateTime.month(.abbreviated).day())) · \(lift.sessions.count) session\(lift.sessions.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let max = lift.best?.oneRepMax {
                    Text(Units.weight(max, 0...0)).font(.subheadline.weight(.semibold).monospacedDigit())
                    Text("est. 1RM").font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text("\(lift.sessions.map(\.mostReps).max() ?? 0) reps").font(.subheadline.weight(.semibold).monospacedDigit())
                    Text("best set").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct LiftView: View {
    let plan: Plan
    let name: String
    var body: some View {
        PanelForm { ExerciseHistorySection(plan: plan, exerciseName: name, full: true) }
            .themedForm()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
    }
}
