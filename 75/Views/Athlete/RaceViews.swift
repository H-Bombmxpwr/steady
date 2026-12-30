import SwiftUI

// The race on screen: a card on the dashboard, the weeks behind it, and a
// line on the Calendar and the Day Plan.

// MARK: - Dashboard card

struct RaceCard: View {
    let plan: Plan
    let profile: UserProfile

    var body: some View {
        if let goal = plan.activeRace(profile) {
            let race = plan.raceStatus(goal)
            NavigationLink { RaceView(plan: plan, profile: profile) } label: {
                Card(title: goal.title, icon: DashCard.race.icon, tint: Theme.accent, opens: true) {
                    RaceCountdown(race: race)
                    if let week = race.week, race.daysLeft > 0 {
                        RaceWeekBar(plan: plan, goal: goal, week: week)
                    }
                    if plan.shouldRebuildRace(goal) {
                        note("A week off? You can rebuild the plan from here.", "arrow.clockwise", Theme.warn)
                    } else if let warning = plan.raceWarnings(goal).first {
                        note(warning, "exclamationmark.triangle.fill", Theme.warn)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("race.card")
        } else {
            NavigationLink { RaceSetupView(plan: plan, profile: profile) } label: {
                Card(title: "Race", icon: DashCard.race.icon, tint: Theme.accent, opens: true) {
                    Text("Training for a race?").font(.system(.title3).bold())
                    Text("Set a 5K, 10K, half, or marathon. Steady plans the runs and the food up to it.")
                        .font(.footnote).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("race.set")
        }
    }

    private func note(_ text: String, _ icon: String, _ tint: Color) -> some View {
        Label(text, systemImage: icon).font(.caption).foregroundStyle(tint)
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
    }
}

/// Days to go, and where that is in the plan.
struct RaceCountdown: View {
    let race: Plan.RaceStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(.title2).bold()).accessibilityIdentifier("race.countdown")
            Text(line).font(.footnote).foregroundStyle(Theme.textDim)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        switch race.daysLeft {
        case ..<0: "Race done"
        case 0: "Race day"
        case 1: "Tomorrow"
        default: "\(race.daysLeft) days to go"
        }
    }

    private var line: String {
        let when = race.goal.date.formatted(.dateTime.weekday(.wide).month().day().hour().minute())
        if race.daysLeft < 0 { return "Take a week or so easy, then pick the next one." }
        guard race.daysLeft > 0, let week = race.week, let n = race.number else {
            guard race.daysLeft > 0, let first = race.weeks.first else { return when }
            return "\(when). The plan starts \(first.start.formatted(.dateTime.month().day())); keep running as you do until then."
        }
        return "\(when) · week \(n.now) of \(n.of) · \(week.phase.label)\(week.isEasier ? ", easier week" : "")"
    }
}

/// One week, planned against done.
struct RaceWeekBar: View {
    let plan: Plan
    let goal: RaceGoal
    let week: RaceWeek

    /// The runs Steady wrote, or the ones a calendar or coach has.
    static func planned(_ plan: Plan, _ goal: RaceGoal, _ week: RaceWeek) -> Double {
        let pace = RaceEngine.easyPace(goal)
        if goal.writesRuns {
            // Rebuilt partway through: what was already run that week counts.
            guard week.start < goal.start, let eve = Calendar.current.date(byAdding: .day, value: -1, to: goal.start) else { return week.miles }
            let rest = week.runs.filter { $0.kind != .race }.reduce(0) { $0 + $1.miles }
            return rest + plan.milesRun(from: week.start, through: eve, pace: pace)
        }
        return plan.plannedWorkouts.filter { week.contains($0.date) && $0.date != goal.day && Sport.named(in: $0.name).contains(.run) }
            .reduce(0) { $0 + ($1.distanceMiles ?? Double($1.minutes) / pace) }
    }

    var body: some View {
        let done = plan.milesRun(from: week.start, through: week.end, pace: RaceEngine.easyPace(goal))
        let planned = Self.planned(plan, goal, week)
        VStack(alignment: .leading, spacing: 5) {
            GradientBar(value: planned > 0 ? min(1, done / planned) : 0)
            Text("\(Units.distance(done)) of \(Units.distance(planned)) this week").font(.caption).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - The whole plan

struct RaceView: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openDay) private var openDay
    @State private var editing = false
    @State private var ending = false
    @State private var rebuilding = false

    var body: some View {
        ScrollView {
            if let goal = plan.activeRace(profile) {
                let race = plan.raceStatus(goal)
                VStack(alignment: .leading, spacing: 14) {
                    top(race)
                    if race.daysLeft > 0 { thisWeek(race) }
                    if race.daysLeft >= 0 { food(goal) }
                    if race.daysLeft >= 0 { timeline(race) }
                    actions(race)
                }
                .padding()
            }
        }
        .brandBackground()
        .navigationTitle(plan.raceGoal?.title ?? "Race")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Edit") { editing = true }.accessibilityIdentifier("race.edit")
        }
        .sheet(isPresented: $editing) {
            NavigationStack { RaceSetupView(plan: plan, profile: profile, isSheet: true) }.themedRoot()
        }
        .confirmationDialog("Rebuild from here?", isPresented: $rebuilding, titleVisibility: .visible) {
            Button("Rebuild") { plan.rebuildRace(); save() }
        } message: {
            Text("The runs ahead are worked out again from what you've run in the last four weeks. Missed runs aren't added on. Anything you finished, moved, edited, or skipped stays, and so does anything from a calendar or coach.")
        }
        .confirmationDialog("End this goal?", isPresented: $ending, titleVisibility: .visible) {
            Button("Remove the goal and its runs", role: .destructive) { end(keepingRuns: false) }
            Button("Remove the goal, keep the runs") { end(keepingRuns: true) }
        } message: {
            Text("Runs you finished, moved, or edited stay either way.")
        }
    }

    private func save() {
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
        Haptics.success()
    }

    private func end(keepingRuns: Bool) {
        plan.endRace(keepingRuns: keepingRuns)
        save()
        dismiss()
    }

    @ViewBuilder
    private func top(_ race: Plan.RaceStatus) -> some View {
        let check = RaceEngine.check(race.goal, now: race.goal.start)
        Card {
            RaceCountdown(race: race)
            if let phase = race.phase, race.daysLeft > 0 {
                Text(phase.line).font(.callout)
            }
            if race.daysLeft > 0, check.fit < .ready {
                advice("This is a shorter plan than the distance asks for. It gets you to a long run of about \(Units.distance(check.longest)), so expect to walk some of the race.")
            }
            ForEach(plan.raceWarnings(race.goal), id: \.self) { advice($0) }
            if plan.shouldRebuildRace(race.goal) {
                advice("You've had a week without running. Don't try to catch up. Rebuild the plan from where you are.")
                Button { rebuilding = true } label: {
                    Label("Rebuild from here", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("race.rebuild.offer")
            }
        }
    }

    private func advice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Theme.warn)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: This week

    @ViewBuilder
    private func thisWeek(_ race: Plan.RaceStatus) -> some View {
        if let week = race.week {
            let runs = sessions(week)
            Card(title: "This week", icon: "calendar", tint: Theme.workoutTint) {
                RaceWeekBar(plan: plan, goal: race.goal, week: week)
                if runs.isEmpty {
                    Text("No runs planned this week.").font(.footnote).foregroundStyle(Theme.textDim)
                }
                ForEach(runs, id: \.session.id) { run in
                    Button { openDay(DayRequest(date: run.date, focus: .session(run.session.skipKey))) } label: { row(run.date, run.session) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("race.run")
                }
            }
        }
    }

    private func sessions(_ week: RaceWeek) -> [(date: Date, session: TrainingSession)] {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: week.start) }.flatMap { date in
            plan.sessions(on: date).filter { Sport.named(in: $0.name).contains(.run) }.map { (date, $0) }
        }
    }

    private func row(_ date: Date, _ session: TrainingSession) -> some View {
        HStack(spacing: 10) {
            Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption.bold()).foregroundStyle(Theme.textDim).frame(width: 34, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.name).font(.subheadline.weight(.semibold))
                Text((session.distanceMiles.map { Units.distance($0) + " · " } ?? "") + session.subtitle)
                    .font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: session.completed ? "checkmark.circle.fill" : "chevron.right")
                .font(session.completed ? .body : .caption2)
                .foregroundStyle(session.completed ? Theme.accent : Theme.textDim)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Food

    private func food(_ goal: RaceGoal) -> some View {
        Card(title: "Food for the race", icon: "fork.knife", tint: Theme.foodTint,
             info: "From the 2016 sports nutrition position paper by the Academy of Nutrition and Dietetics, Dietitians of Canada, and ACSM. Your calorie target has no deficit in the peak and taper weeks, and your carb target rises for the two days before a race over 90 minutes.") {
            RaceFoodLines(lines: RaceFood.plan(goal, weightLbs: plan.currentWeight))
            Text("Try all of it on a long run first. Race day is no time for anything new.").font(.caption).foregroundStyle(Theme.textDim)
        }
    }

    // MARK: Timeline

    private func timeline(_ race: Plan.RaceStatus) -> some View {
        let today = Calendar.current.startOfDay(for: Date())
        let pace = RaceEngine.easyPace(race.goal)
        let past = race.goal.past.map { old in
            RaceTimelineWeek(start: old.start, phase: old.phase, isEasier: false, planned: old.miles, long: nil,
                             done: plan.milesRun(from: old.start, through: Calendar.current.date(byAdding: .day, value: 6, to: old.start) ?? old.start, pace: pace))
        }
        let weeks = past + race.weeks.map { week in
            RaceTimelineWeek(start: week.start, phase: week.phase, isEasier: week.isEasier,
                             planned: RaceWeekBar.planned(plan, race.goal, week),
                             long: race.goal.writesRuns ? week.runs.first { $0.kind == .long }?.miles : nil,
                             done: week.start > today ? nil : plan.milesRun(from: week.start, through: week.end, pace: pace),
                             isNow: week.contains(today), isRace: week.end == race.goal.day)
        }
        return Card(title: "The weeks", icon: "chart.bar.fill", tint: Theme.sleepTint) {
            RaceTimeline(weeks: weeks)
        }
    }

    // MARK: Changing it

    @ViewBuilder
    private func actions(_ race: Plan.RaceStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(RaceSetupView.careLine).font(.footnote).foregroundStyle(Theme.textDim)
            if race.daysLeft > 0, race.goal.writesRuns {
                Button { rebuilding = true } label: { Label("Rebuild from here", systemImage: "arrow.clockwise") }
                    .accessibilityIdentifier("race.rebuild")
            }
            Button(role: .destructive) { ending = true } label: { Label("End this goal", systemImage: "xmark.circle") }
                .accessibilityIdentifier("race.end")
        }
        .font(.subheadline)
        .padding(.horizontal, 4)
    }
}

struct RaceFoodLines: View {
    let lines: [RaceFood.Line]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.when).font(.subheadline.weight(.semibold))
                    Text(line.what).font(.footnote).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct RaceTimelineWeek: Identifiable {
    var start: Date
    var phase: RacePhase
    var isEasier: Bool
    var planned: Double
    var long: Double?
    /// Nil for a week still ahead.
    var done: Double?
    var isNow = false
    var isRace = false
    var id: Date { start }
}

/// A row a week: how far is planned, how much of it was run.
struct RaceTimeline: View {
    let weeks: [RaceTimelineWeek]

    var body: some View {
        let most = max(1, weeks.map { max($0.planned, $0.done ?? 0) }.max() ?? 1)
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(weeks.enumerated()), id: \.element.id) { i, week in
                if i == 0 || weeks[i - 1].phase != week.phase {
                    Text(week.phase.label.uppercased()).font(.caption2.weight(.semibold)).kerning(1.2)
                        .foregroundStyle(Theme.textDim).padding(.top, i == 0 ? 0 : 6)
                        .accessibilityAddTraits(.isHeader)
                }
                row(week, most: most)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("race.timeline")
    }

    private func row(_ week: RaceTimelineWeek, most: Double) -> some View {
        HStack(spacing: 10) {
            Text(week.start.formatted(.dateTime.month(.abbreviated).day()))
                .font(.caption.monospacedDigit()).fontWeight(week.isNow ? .bold : .regular)
                .foregroundStyle(week.isNow ? Theme.accent : Theme.textDim)
                .frame(width: 50, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2).frame(width: max(4, geo.size.width * week.planned / most))
                    if let done = week.done, done > 0 {
                        Capsule().fill(Theme.gradient).frame(width: max(4, geo.size.width * done / most))
                    }
                }
            }
            .frame(height: 10)
            Text(week.isRace ? "Race" : value(week)).font(.caption.monospacedDigit())
                .foregroundStyle(week.isNow || week.isRace ? Color.primary : Theme.textDim)
                .frame(width: 92, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken(week))
    }

    private func value(_ week: RaceTimelineWeek) -> String {
        guard let done = week.done else { return Units.distance(week.planned, 0...0) + (week.isEasier ? " easier" : "") }
        return "\(Units.number(Units.shownDistance(done), 0...0)) of \(Units.distance(week.planned, 0...0))"
    }

    private func spoken(_ week: RaceTimelineWeek) -> String {
        var parts = ["Week of \(week.start.formatted(.dateTime.month(.wide).day()))", "\(Units.distance(week.planned)) planned"]
        if let done = week.done { parts.append("\(Units.distance(done)) done") }
        if let long = week.long { parts.append("long run \(Units.distance(long))") }
        if week.isEasier { parts.append("easier week") }
        if week.isRace { parts.append("race week") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - On the Calendar and the Day Plan

/// The race, when it's on one of these days, and the food in the two days
/// before it. Nothing otherwise.
struct RaceDayNote: View {
    let plan: Plan
    let profile: UserProfile
    let dates: [Date]
    var showsFood = false

    var body: some View {
        if let goal = plan.activeRace(profile) {
            if let day = dates.first(where: { Calendar.current.isDate($0, inSameDayAs: goal.date) }) {
                banner(goal, "Race day", "\(goal.title), \(day.formatted(.dateTime.weekday(.wide))) at \(goal.date.formatted(date: .omitted, time: .shortened))",
                       showsFood ? RaceFood.plan(goal, weightLbs: plan.currentWeight).filter { $0.when.hasPrefix("Race") || $0.when == "During" } : [])
            } else if showsFood, let day = dates.first, (1...2).contains(day.days(to: goal.day)) {
                let left = day.days(to: goal.day)
                banner(goal, left == 1 ? "Race tomorrow" : "Race in two days", "\(goal.title). Rest your legs.",
                       Array(RaceFood.plan(goal, weightLbs: plan.currentWeight).prefix(1)))
            }
        }
    }

    private func banner(_ goal: RaceGoal, _ title: String, _ line: String, _ food: [RaceFood.Line]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.bold())
                    Text(line).font(.footnote).foregroundStyle(Theme.textDim)
                }
            } icon: { Image(systemName: "flag.checkered").foregroundStyle(Theme.accent) }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("race.day")
            if !food.isEmpty { RaceFoodLines(lines: food) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accent.opacity(0.12)))
    }
}
