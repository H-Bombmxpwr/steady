import SwiftUI

/// Set a race, or change it: what, when, and where you're starting from. Says
/// so when there isn't time.
struct RaceSetupView: View {
    let plan: Plan
    let profile: UserProfile
    var isSheet = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var goal = RaceGoal(date: Date(), start: Date())
    @State private var forTime = false
    @State private var hours = 0
    @State private var minutes = 30
    @State private var seconds = 0
    @State private var weekly = 0.0
    @State private var longest = 0.0
    @State private var running = RunningNow()
    @State private var loaded = false
    @FocusState private var focused: Bool

    static let careLine = "If something hurts, or you're ill, stop and rest. A run missed costs nothing. Pain that lasts more than a few days, or chest pain, is one for a doctor. This plan is general advice, not medical advice."

    private var draft: RaceGoal {
        var g = goal
        g.goalSeconds = forTime ? max(60, hours * 3600 + minutes * 60 + seconds) : nil
        g.weeklyMiles = Units.storedDistance(weekly)
        g.longestMiles = Units.storedDistance(longest)
        g.start = Calendar.current.startOfDay(for: Date())
        return g
    }

    private var others: Int { plan.runsFromOthers(until: goal.date).count }

    var body: some View {
        PanelForm {
            raceSection
            nowSection
            runsSection
            checkSection
            Section { Text(Self.careLine).font(.footnote).foregroundStyle(Theme.textDim) }
        }
        .themedForm()
        .navigationTitle(plan.raceGoal == nil ? "Set a Race" : "Edit Race")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSheet { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).accessibilityIdentifier("race.save")
            }
        }
        .keyboardDoneButton()
        .onAppear(perform: load)
    }

    // MARK: Sections

    private var raceSection: some View {
        Section {
            Picker("Distance", selection: $goal.distance) {
                ForEach(RaceDistance.allCases) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("race.distance")
            .onChange(of: goal.distance) { _, new in if loaded { setTime(from: Self.usualTime(new)) } }
            DatePicker("Start", selection: $goal.date, in: Date().startOfDay()...)
                .accessibilityIdentifier("race.date")
            Toggle("Go for a time", isOn: $forTime.animation()).accessibilityIdentifier("race.forTime")
            if forTime {
                HStack {
                    timePicker("Hours", $hours, 0..<9, "h")
                    timePicker("Minutes", $minutes, 0..<60, "m")
                    timePicker("Seconds", $seconds, 0..<60, "s")
                }
            }
        } header: {
            SectionHeader(icon: "flag.checkered", title: "The race", tint: Theme.accent)
        } footer: {
            if forTime, let note = timeNote { Text(note) } else if !forTime { Text("Left off, the plan is about finishing.") }
        }
    }

    private func timePicker(_ label: String, _ value: Binding<Int>, _ range: Range<Int>, _ unit: String) -> some View {
        Picker(label, selection: value) { ForEach(range, id: \.self) { Text("\($0) \(unit)").tag($0) } }
            .labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity)
            .accessibilityLabel(label)
    }

    /// Only when recorded runs say something about it.
    private var timeNote: String? {
        let pace = RaceEngine.raceMinutes(draft) / goal.distance.miles
        let text = "That's \(Self.paceText(pace))."
        guard let easy = running.pace, pace < easy * 0.7 else { return text }
        return text + " Your easy runs are around \(Self.paceText(easy)), so it may be out of reach this time."
    }

    static func paceText(_ perMile: Double) -> String {
        let seconds = Int((perMile * Units.milesPerUnit * 60).rounded())
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60)) a \(Units.distanceUnit == "km" ? "kilometer" : "mile")"
    }

    private var nowSection: some View {
        Section {
            distanceField("Running a week", $weekly, "race.weekly")
            distanceField("Longest run lately", $longest, "race.longest")
        } header: {
            SectionHeader(icon: "figure.run", title: "Where you are now", tint: Theme.workoutTint)
        } footer: {
            Text(running.runs > 0
                 ? "Filled in from \(running.runs) run\(running.runs == 1 ? "" : "s") in the last 30 days. Change it if that's not the whole story."
                 : "No runs logged in the last 30 days. Zero is fine: you'll start with short runs and walk breaks.")
        }
    }

    private func distanceField(_ label: String, _ value: Binding<Double>, _ id: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70)
                .focused($focused)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
            Text(Units.distanceUnit).foregroundStyle(Theme.textDim)
        }
    }

    private var runsSection: some View {
        Section {
            Toggle("Steady plans the runs", isOn: $goal.writesRuns.animation()).accessibilityIdentifier("race.writes")
            if goal.writesRuns {
                Stepper("\(goal.daysPerWeek) days a week", value: $goal.daysPerWeek, in: 3...6)
                Picker("Long run", selection: $goal.longRunDay) {
                    ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                }
                DatePicker("Usual time", selection: runTime, displayedComponents: .hourAndMinute)
            }
        } header: {
            SectionHeader(icon: "calendar", title: "The runs", tint: Theme.sleepTint)
        } footer: {
            Text(runsNote)
        }
    }

    private var runsNote: String {
        let theirs = others == 0 ? "" : "Your calendar or coach has \(others) run\(others == 1 ? "" : "s") before the race. "
        guard goal.writesRuns else {
            return theirs + "Steady uses the runs already on your plan, and adds the phases, the food, and a warning when something looks off."
        }
        var text = theirs + "Runs go on your plan beside your other workouts."
        if others > 0 { text += " Days that already have a run are left alone." }
        if plan.schedule.contains(where: { Sport.named(in: $0.name) == [.run] }) { text += " On those days they take the place of the runs in your weekly schedule." }
        if liftsOnTheEve { text += " Lifting on the day before a long run moves to the nearest free day earlier in the week." }
        return text
    }

    private var liftsOnTheEve: Bool {
        let eve = (goal.longRunDay + 5) % 7 + 1
        return plan.schedule.contains { $0.weekday == eve && $0.category == .strength }
    }

    private var runTime: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: goal.runMinutes / 60, minute: goal.runMinutes % 60, second: 0, of: Date()) ?? Date()
        } set: { new in
            let c = Calendar.current.dateComponents([.hour, .minute], from: new)
            goal.runMinutes = (c.hour ?? 7) * 60 + (c.minute ?? 0)
        }
    }

    // MARK: Is there time?

    private var checkSection: some View {
        let goal = draft
        let check = RaceEngine.check(goal)
        let weeks = RaceEngine.weeks(from: Date(), to: goal)
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(title(check.fit)).font(.headline).foregroundStyle(check.fit == .ready ? Theme.accent : Theme.warn)
                Text(line(check, weeks: weeks)).font(.footnote).foregroundStyle(Theme.textDim)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("race.check")
            if check.fit < .ready {
                if let instead = check.instead {
                    Button("Train for a \(instead == .half ? "half marathon" : instead.label) instead") { self.goal.distance = instead; forTime = false }
                        .accessibilityIdentifier("race.instead")
                }
                if let from = check.from {
                    Button("Move it to \(from.formatted(.dateTime.month().day().year())) or later") { move(to: from) }
                }
            }
        } footer: {
            if check.fit < .ready { Text("Or keep it, with a shorter plan. The weeks still build gradually, so expect to walk some of the race.") }
        }
    }

    private func title(_ fit: RaceEngine.Fit) -> String {
        switch fit {
        case .ready: "There's time"
        case .tight: "It's tight"
        case .tooSoon: "That's too soon"
        }
    }

    private func line(_ check: RaceEngine.Check, weeks: Int) -> String {
        let span = weeks == 0 ? "Less than a week" : weeks == 1 ? "1 week" : "\(weeks) weeks"
        if check.fit == .ready {
            return goal.writesRuns ? "\(span), with a longest run of about \(Units.distance(check.longest))." : "\(span) to go."
        }
        let race = goal.distance == .fiveK || goal.distance == .tenK ? goal.distance.label : goal.distance.label.lowercased()
        return "\(span) isn't long enough to build safely to a \(race) from here. You'd get to a longest run of about \(Units.distance(check.longest))."
    }

    private func move(to day: Date) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: goal.date)
        // The same day of the week, on or after.
        let shift = (Calendar.current.component(.weekday, from: goal.date) - Calendar.current.component(.weekday, from: day) + 7) % 7
        let date = Calendar.current.date(byAdding: .day, value: shift, to: day) ?? day
        goal.date = Calendar.current.date(bySettingHour: c.hour ?? 8, minute: c.minute ?? 0, second: 0, of: date) ?? date
    }

    // MARK: Loading and saving

    /// Somewhere sensible for the pickers to start.
    private static func usualTime(_ distance: RaceDistance) -> Int {
        switch distance { case .fiveK: 30 * 60; case .tenK: 60 * 60; case .half: 2 * 3600 + 10 * 60; case .marathon: 4 * 3600 + 30 * 60 }
    }

    private func setTime(from total: Int) { (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60) }

    private func load() {
        guard !loaded else { return }
        running = plan.runningNow()
        if let saved = plan.raceGoal {
            goal = saved
            // Well into a plan, what counts is what's being run now.
            if running.runs > 0, saved.start.days(to: Date()) >= 7 {
                goal.weeklyMiles = running.weeklyMiles
                goal.longestMiles = running.longestMiles
                goal.easyPace = running.pace ?? saved.easyPace
            }
            forTime = saved.goalSeconds != nil
            setTime(from: saved.goalSeconds ?? Self.usualTime(saved.distance))
        } else {
            goal.weeklyMiles = running.weeklyMiles
            goal.longestMiles = running.longestMiles
            goal.easyPace = running.pace
            goal.runMinutes = running.startMinutes ?? 7 * 60
            goal.date = Self.firstDate(goal.distance)
            goal.writesRuns = plan.runsFromOthers().isEmpty
            setTime(from: Self.usualTime(goal.distance))
        }
        weekly = (Units.shownDistance(goal.weeklyMiles) * 10).rounded() / 10
        longest = (Units.shownDistance(goal.longestMiles) * 10).rounded() / 10
        // After the pickers have heard about it.
        DispatchQueue.main.async { loaded = true }
    }

    /// A Sunday morning, a usual plan's length away.
    private static func firstDate(_ distance: RaceDistance) -> Date {
        let cal = Calendar.current
        let far = cal.date(byAdding: .day, value: distance.usualWeeks * 7, to: Date()) ?? Date()
        let sunday = cal.date(byAdding: .day, value: (8 - cal.component(.weekday, from: far)) % 7, to: far) ?? far
        return cal.date(bySettingHour: 8, minute: 0, second: 0, of: sunday) ?? sunday
    }

    private func save() {
        focused = false
        plan.setRace(draft)
        try? context.save()
        PlanCopies.updateSoon(plan: plan, profile: profile)
        Haptics.success()
        dismiss()
    }
}
