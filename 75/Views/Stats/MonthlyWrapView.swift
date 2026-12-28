import SwiftUI
import SwiftData

/// "Wrapped"-style recap of whatever range Stats has selected — a week,
/// 30 days, 90 days, the year so far — as one poster, private by default,
/// shareable as an image. Chevrons step back one period at a time (whole
/// earlier years for YTD).
struct MonthlyWrapView: View {
    @Environment(\.dismiss) private var dismiss
    var plan: Plan
    var profile: UserProfile
    var range: StatsRange = .month
    var customInterval: (Date, Date)? = nil

    /// How many periods back from the current one.
    @State private var offset = 0
    @State private var shareItem: UIImage?
    @State private var presentShare = false

    private var cal: Calendar { Calendar.current }
    private var today: Date { cal.startOfDay(for: Date()) }

    /// Ranges with a fixed length can be stepped through; All and Custom can't.
    private var steppable: Bool { ![.all, .custom].contains(range) }

    private var period: (start: Date, end: Date) {
        func back(_ days: Int) -> (Date, Date) {
            let end = cal.date(byAdding: .day, value: -days * offset, to: today)!
            return (cal.date(byAdding: .day, value: -(days - 1), to: end)!, end)
        }
        switch range {
        case .day: return back(1)
        case .week: return back(7)
        case .month: return back(30)
        case .quarter: return back(90)
        case .ytd:
            let year = cal.component(.year, from: today) - offset
            let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
            let end = offset == 0 ? today : cal.date(from: DateComponents(year: year, month: 12, day: 31))!
            return (start, end)
        case .all: return (plan.historyStart, today)
        case .custom:
            let (s, e) = customInterval ?? (today, today)
            return (cal.startOfDay(for: s), cal.startOfDay(for: e))
        }
    }

    private var title: String {
        if range == .ytd && offset > 0 {
            return "\(cal.component(.year, from: period.start)) in Review"
        }
        return range.reviewTitle
    }

    /// "this week" now, "that week" once you've stepped back.
    private var phrase: String {
        guard offset > 0 else { return range.periodPhrase }
        switch range {
        case .ytd: return "that year"
        case .day: return "that day"
        default: return range.periodPhrase.replacingOccurrences(of: "this ", with: "that ")
                                           .replacingOccurrences(of: "these ", with: "those ")
        }
    }

    private var spanText: String {
        let (s, e) = period
        if s == e { return s.formatted(.dateTime.weekday(.wide).month().day()) }
        if range == .ytd && offset > 0 { return String(cal.component(.year, from: s)) }
        return "\(s.formatted(.dateTime.month(.abbreviated).day())) – \(e.formatted(.dateTime.month(.abbreviated).day().year()))"
    }

    private var canGoForward: Bool { steppable && offset > 0 }
    private var canGoBack: Bool { steppable && period.start > plan.historyStart }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        if steppable {
                            Button { offset += 1 } label: { Image(systemName: "chevron.left") }
                                .disabled(!canGoBack)
                                .accessibilityLabel("Previous period")
                        }
                        Spacer()
                        Text(spanText)
                            .font(.headline)
                        Spacer()
                        if steppable {
                            Button { offset -= 1 } label: { Image(systemName: "chevron.right") }
                                .disabled(!canGoForward)
                                .accessibilityLabel("Next period")
                        }
                    }
                    .font(.title3.bold())
                    .padding(.horizontal, 4)

                    poster

                    Button {
                        let renderer = ImageRenderer(content: poster.frame(width: 360))
                        renderer.scale = 3
                        if let img = renderer.uiImage {
                            shareItem = img
                            presentShare = true
                        }
                    } label: {
                        Label("Share as Image", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                .padding()
            }
            .brandBackground()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $presentShare) {
                if let shareItem {
                    ActivityView(activityItems: [shareItem])
                }
            }
        }
    }

    // MARK: - Poster

    private var poster: some View {
        let s = MonthSummary(plan: plan, profile: profile, start: period.start, end: period.end)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "chart.line.downtrend.xyaxis")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(.white.opacity(0.22)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(spanText)
                        .font(.system(.title3).bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(title)
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer()
            }

            if s.daysLogged == 0 {
                Text("Nothing logged \(phrase).")
                    .font(.subheadline)
                    .opacity(0.9)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Units.weightChange(s.trendDelta))
                        .font(Theme.readout(48))
                    Text("\(Units.weightUnit) \(phrase)")
                        .font(.headline)
                        .opacity(0.85)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                          alignment: .leading, spacing: 14) {
                    stat("\(s.daysLogged)", "days showed up")
                    stat("\(s.bestStreak)", "best streak")
                    stat(s.workoutCount > 0 ? "\(s.workoutCount) · \(hm(s.workoutMinutes))" : "0",
                         "workouts")
                    stat(Units.isMetricWater ? "\(Units.number(Units.shownWater(s.waterOunces), 0...1)) L" : "\(Units.number(s.waterOunces / 128, 1...1)) gal",
                         "water drunk")
                    if s.avgCalories > 0 {
                        stat("\(s.avgCalories)", "avg cal (budget \(s.budget))")
                    }
                    if let top = s.topFood {
                        stat(top.name, "most-logged food (\(top.count)×)")
                    }
                    if s.photos > 0 { stat("\(s.photos)", "progress photos") }
                    if s.drinks > 0 { stat(s.drinks.formatted(), "drinks") }
                }
            }

            Text("Made with Steady")
                .font(.caption2.bold())
                .opacity(0.7)
        }
        .foregroundStyle(Theme.onAccent)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Theme.gradient)
        )
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(.title3).bold())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption)
                .opacity(0.85)
        }
    }

    private func hm(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// Everything the poster shows, computed from one period of logs.
private struct MonthSummary {
    let trendDelta: Double
    let daysLogged: Int
    let bestStreak: Int
    let workoutCount: Int
    let workoutMinutes: Int
    let waterOunces: Double
    let avgCalories: Int
    let budget: Int
    let topFood: (name: String, count: Int)?
    let photos: Int
    let drinks: Double

    init(plan: Plan, profile: UserProfile, start: Date, end requestedEnd: Date) {
        let cal = Calendar.current
        let end = min(requestedEnd, cal.startOfDay(for: Date()))
        let days = plan.days
            .filter { $0.date >= start && $0.date <= end }
            .sorted { $0.date < $1.date }
        let byDate = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })

        let trend = CalorieEngine.weightTrend(plan: plan)
            .filter { $0.date >= start && $0.date <= end }
        trendDelta = trend.count >= 2
            ? (trend.last?.trend ?? 0) - (trend.first?.trend ?? 0) : 0

        daysLogged = days.filter(\.hasActivity).count

        var best = 0, run = 0
        var d = start
        while d <= end {
            if byDate[d]?.hasActivity == true { run += 1; best = max(best, run) } else { run = 0 }
            d = cal.date(byAdding: .day, value: 1, to: d) ?? end.addingTimeInterval(1)
        }
        bestStreak = best

        let workouts = days.flatMap(\.workouts)
        workoutCount = workouts.count
        workoutMinutes = workouts.reduce(0) { $0 + $1.minutes }
        waterOunces = days.reduce(0) { $0 + $1.water }

        let logged = days.filter { $0.totalCalories > 0 }
        avgCalories = logged.isEmpty ? 0
            : logged.reduce(0) { $0 + $1.totalCalories } / logged.count
        let book = TargetBook(profile: profile, plan: plan)
        budget = logged.isEmpty ? book.targets(on: Date()).calories
            : logged.reduce(0) { $0 + book.targets(on: $1.date).calories } / logged.count

        let counts = Dictionary(grouping: days.flatMap(\.foods), by: \.name)
            .mapValues(\.count)
        // A "favorite" needs at least a repeat — one-offs aren't a pattern.
        topFood = counts.filter { $0.value >= 2 }
            .max { $0.value < $1.value }
            .map { (name: $0.key, count: $0.value) }

        photos = days.reduce(0) { $0 + $1.photos.count }
        drinks = days.reduce(0.0) { $0 + $1.standardDrinks }
    }
}
