import Charts
import SwiftUI

/// What the weight could be from here to the goal, if the goals are held.
struct OutlookCard: View {
    let plan: Plan
    let outlook: Outlook
    /// The day picked on the calendar.
    let selected: Date
    @AppStorage(WeightPrivacy.hideKey) private var hideWeight = false
    @EnvironmentObject private var appLock: AppLockManager

    var body: some View {
        Card(title: "Outlook", icon: "chart.line.downtrend.xyaxis", tint: Theme.weightTint) {
            if hideWeight {
                HiddenWeightSection { content }
            } else {
                content
            }
        }
        .accessibilityIdentifier("calendar.outlook")
    }

    private var event: PlanEvent? {
        (plan.startHistory.next?.event ?? plan.startHistory.event).flatMap { $0.countdown() == nil ? nil : $0 }
    }
    private func day(_ date: Date) -> String {
        date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if outlook.isFlat {
                Text("Your budget is about what you burn, so your weight would hold near \(Units.weight(outlook.start.weight, 0...0)). A lower budget or a faster pace would move it.")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
            } else {
                headline
                chart
                rows
            }
            Text(outlook.basis + " Real weeks go up and down.")
                .font(.caption).foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let reached = outlook.reached {
                Text("Hold your goals and you could reach \(Units.weight(outlook.goal)) around \(day(reached)).").font(.headline)
                if let soonest = outlook.soonest, let latest = outlook.latest {
                    Text("Likely between \(day(soonest)) and \(day(latest)).").font(.subheadline).foregroundStyle(Theme.textDim)
                }
            } else {
                Text("Hold your goals and you could be at \(Units.weight(outlook.points[outlook.points.count - 1].weight, 0...0)) in two years.").font(.headline)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Where the trend has been since day one, up to three months of it, then
    /// where it's going.
    private var chart: some View {
        let from = max(plan.startDate, Calendar.current.date(byAdding: .day, value: -90, to: outlook.start.date) ?? plan.startDate)
        let past = CalorieEngine.weightTrend(plan: plan).filter { $0.date >= from }
        let step = max(1, outlook.points.count / 60)
        let last = outlook.points.count - 1
        let ahead = outlook.points.enumerated().filter { $0.offset % step == 0 || $0.offset == last }.map(\.element)
        return Chart {
            ForEach(ahead) { p in
                AreaMark(x: .value("Date", p.date), yStart: .value("Low", Units.shownWeight(p.low)), yEnd: .value("High", Units.shownWeight(p.high)))
                    .foregroundStyle(Theme.weightTint.opacity(0.18))
            }
            ForEach(past) { p in
                LineMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(p.trend)), series: .value("Line", "past"))
                    .foregroundStyle(Theme.weightTint)
            }
            ForEach(ahead) { p in
                LineMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(p.weight)), series: .value("Line", "ahead"))
                    .foregroundStyle(Theme.weightTint)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [2, 5]))
            }
            RuleMark(y: .value("Goal", Units.shownWeight(outlook.goal)))
                .foregroundStyle(Theme.accent.opacity(0.7))
                .lineStyle(StrokeStyle(lineWidth: 1))
            if let event, event.date <= (ahead.last?.date ?? event.date), let p = outlook.on(event.date) {
                PointMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(p.weight))).foregroundStyle(Theme.accent).symbolSize(60)
            }
            if let p = picked {
                PointMark(x: .value("Date", p.date), y: .value("Weight", Units.shownWeight(p.weight))).foregroundStyle(Theme.weightTint).symbolSize(70)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 170)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Weight from \(Units.weight(outlook.start.weight, 0...0)) today toward \(Units.weight(outlook.goal))")
    }

    /// The day picked, when it's on the way.
    private var picked: Outlook.Point? {
        guard selected > outlook.start.date, outlook.reached.map({ selected <= $0 }) ?? true else { return nil }
        return outlook.on(selected)
    }

    @ViewBuilder private var rows: some View {
        VStack(spacing: 8) {
            if let p = picked { row(day(p.date), p, tint: Theme.weightTint) }
            if let event, let p = outlook.on(event.date) { row("\(event.name.prefix(1).uppercased() + event.name.dropFirst()), \(day(event.date))", p, tint: Theme.accent) }
            ForEach(outlook.months(6)) { row("End of \($0.date.formatted(.dateTime.month(.wide)))", $0, tint: nil) }
        }
    }

    private func row(_ name: String, _ p: Outlook.Point, tint: Color?) -> some View {
        HStack {
            Text(name).fontWeight(tint == nil ? .regular : .semibold).foregroundStyle(tint ?? .primary)
            Spacer()
            Text("\(Units.weightChange(p.weight - outlook.start.weight)) \(Units.weightUnit)").foregroundStyle(Theme.textDim)
            Text(Units.weight(p.weight, 0...0)).fontWeight(.semibold).frame(minWidth: 64, alignment: .trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
