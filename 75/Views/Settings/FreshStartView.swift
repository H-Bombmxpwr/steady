import SwiftData
import SwiftUI

/// Move day one, and set new goals to go with it.
struct FreshStartView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let profile: UserProfile

    @State private var date: Date
    /// nil until it's changed by hand.
    @State private var typedWeight: Double?
    @State private var goalWeight: Double
    @State private var pace: Double
    @State private var usesPace = true
    @State private var hasEvent: Bool
    @State private var eventName: String
    @State private var eventDate: Date
    @State private var resetsStreak: Bool
    @FocusState private var typing: Bool

    private let today = Calendar.current.startOfDay(for: Date())

    init(plan: Plan, profile: UserProfile, date: Date? = nil) {
        self.plan = plan
        self.profile = profile
        let next = plan.startHistory.next
        _date = State(initialValue: next?.date ?? date ?? Calendar.current.startOfDay(for: Date()))
        _goalWeight = State(initialValue: next?.goalWeight ?? plan.goalWeight)
        let wanted = next?.pace ?? plan.paceLbsPerWeek
        _pace = State(initialValue: wanted > 0 ? wanted : profile.mode == .athlete ? 0.5 : 1)
        _usesPace = State(initialValue: next?.clearsBudget ?? true)
        _resetsStreak = State(initialValue: next?.resetsStreak ?? true)
        let event = next?.event ?? plan.startHistory.event.flatMap { $0.countdown() == nil ? nil : $0 }
        _hasEvent = State(initialValue: event != nil)
        _eventName = State(initialValue: event?.name ?? "")
        _eventDate = State(initialValue: event?.date ?? Calendar.current.date(byAdding: .month, value: 3, to: max(Date(), next?.date ?? date ?? Date())) ?? Date())
    }

    private struct Aim: Equatable { let hasEvent: Bool, event: Date, goal: Double, weight: Double, day: Date, usesPace: Bool }

    private var usual: [Double] { profile.mode == .athlete ? [0.5, 1] : [0.5, 1, 1.5, 2] }
    /// And whatever it's at now, so opening this changes nothing.
    private var paces: [Double] { usual.contains(pace) ? usual : (usual + [pace]).sorted() }

    private var day: Date { Calendar.current.startOfDay(for: date) }
    private var isAhead: Bool { day > today }
    private var takesPace: Bool { plan.takesPace(profile) }
    private var startingWeight: Double { typedWeight ?? plan.weight(around: day) }
    private var isWeighIn: Bool { !isAhead && typedWeight != nil && plan.dayLog(on: day)?.weight == nil }
    private var isValid: Bool { (50...800).contains(startingWeight) && (!takesPace || (50...800).contains(goalWeight)) }

    private var event: PlanEvent? {
        let name = eventName.trimmingCharacters(in: .whitespacesAndNewlines)
        return hasEvent ? PlanEvent(name: name.isEmpty ? "your event" : name, date: Calendar.current.startOfDay(for: eventDate)) : nil
    }

    private var start: FreshStart {
        let newGoal = takesPace && abs(goalWeight - plan.goalWeight) > 0.05
        return FreshStart(date: day, startingWeight: isAhead ? nil : typedWeight, isWeighIn: isWeighIn,
                          goalWeight: takesPace ? goalWeight : nil, pace: takesPace ? pace : nil,
                          protein: newGoal ? CalorieEngine.proteinTargetGrams(goalWeightLbs: goalWeight) : nil,
                          clearsBudget: takesPace && plan.calorieBudgetOverride != nil && usesPace, resetsStreak: resetsStreak, event: event)
    }

    var body: some View {
        PanelList {
            Section {
                DatePicker("Day one", selection: $date, in: earliest...latest, displayedComponents: .date)
                    .accessibilityIdentifier("freshStart.date")
                if isAhead {
                    LabeledContent("Starting weight", value: "Your weigh-in that day")
                } else {
                    weightRow("Starting weight", value: startingWeight) { typedWeight = $0 }
                }
            } footer: {
                Text(isAhead
                     ? "Your goals stay as they are until then. Everything you've logged stays."
                     : "Everything you've logged stays, and days before this keep the goals they had."
                        + (isWeighIn ? " The weight is saved as that day's weigh-in." : ""))
            }

            Section {
                Toggle("Getting ready for something?", isOn: $hasEvent.animation()).accessibilityIdentifier("freshStart.event")
                if hasEvent {
                    TextField("What is it? A wedding, a trip, a race", text: $eventName).focused($typing).accessibilityIdentifier("freshStart.eventName")
                    DatePicker("When", selection: $eventDate, in: max(day, today).addingTimeInterval(86_400)...(Calendar.current.date(byAdding: .year, value: 2, to: today) ?? today),
                               displayedComponents: .date)
                }
                if hasEvent, profile.mode == .athlete, plan.raceGoal == nil {
                    NavigationLink("Training for a race? Build a race plan") { RaceSetupView(plan: plan, profile: profile) }
                }
            } footer: {
                if hasEvent {
                    Text(takesPace ? "The pace below is set to get you as close to your goal as is sensible by then. You can change it."
                         : "It counts down on your dashboard.")
                }
            }

            if takesPace {
                Section {
                    weightRow("Goal weight", value: goalWeight) { goalWeight = $0 }
                    Picker("Pace", selection: $pace) {
                        ForEach(paces, id: \.self) { Text(Units.pace($0)).tag($0) }
                    }
                    if let event, isValid, let says = Outlook.forecast(profile: profile, plan: plan, start: start, event: event, options: usual) {
                        Text(says).font(.subheadline).accessibilityIdentifier("freshStart.forecast")
                    }
                    if isValid, let lowest = Outlook.of(profile: profile, plan: plan, start: start)?.lowest {
                        Text(lowest.says).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("freshStart.lowest")
                    }
                    if let budget = plan.calorieBudgetOverride {
                        Toggle("Set calories from the pace", isOn: $usesPace)
                        Text("You typed in a budget of \(budget.formatted()) cal. \(usesPace ? "This replaces it." : "It stays, so the pace won't change your calories.")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Goal")
                }
            }

            Section {
                if isValid { preview }
            } header: {
                Text("Daily targets")
            } footer: {
                if !takesPace { Text("Calories sit at maintenance in this mode, so a new start doesn't change them.") }
            }

            Section {
                Toggle("Start the streak over", isOn: $resetsStreak).accessibilityIdentifier("freshStart.streak")
            } footer: {
                Text((resetsStreak ? "Your streak counts from day one." : "Your streak keeps going.") + " Badges you've earned stay either way.")
            }

            Section {
                Button(isAhead ? "Start on \(day.formatted(.dateTime.month(.wide).day()))" : "Start over") { save() }
                    .disabled(!isValid)
                    .accessibilityIdentifier("freshStart.save")
                if plan.startHistory.next != nil {
                    Button("Cancel the new start", role: .destructive) {
                        plan.cancelNextStart()
                        finish()
                    }
                }
            }
        }
        .onChange(of: Aim(hasEvent: hasEvent, event: eventDate, goal: goalWeight, weight: startingWeight, day: day, usesPace: usesPace)) { old, new in
            // Nothing to aim for by a date, so the pace is left as it was picked.
            guard let event, takesPace, isValid, old != new else { return }
            pace = Outlook.bestPace(profile: profile, plan: plan, start: start, by: event.date, options: usual)
        }
        .navigationTitle("New Start")
        .navigationBarTitleDisplayMode(.inline)
        .themedForm()
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { typing = false } }
        }
    }

    private var earliest: Date { min(plan.historyStart, Calendar.current.date(byAdding: .year, value: -Plan.backfillYears, to: today) ?? today) }
    private var latest: Date { Calendar.current.date(byAdding: .year, value: 1, to: today) ?? today }

    @ViewBuilder private var preview: some View {
        let now = CalorieEngine.targets(profile: profile, plan: plan, on: today)
        let new = TargetBook(profile: profile, plan: plan, trial: start.goals(for: plan, profile: profile)).targets(on: today)
        row("Calories", now.calories.formatted(), "\(new.calories.formatted()) cal", id: "freshStart.calories")
        row("Protein", "\(now.proteinGrams)", "\(new.proteinGrams) g", id: "freshStart.protein")
        if !plan.trainedOn(today).isEmpty {
            Text("With today's training.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ name: String, _ old: String, _ new: String, id: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            if !new.hasPrefix("\(old) ") {
                Text(old).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
            }
            Text(new).fontWeight(.semibold)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    private func weightRow(_ name: String, value: Double, set: @escaping (Double) -> Void) -> some View {
        let shown = (Units.shownWeight(value) * 10).rounded() / 10
        return HStack {
            Text(name)
            Spacer()
            // Leaving the field hands back the same number, which isn't a change.
            TextField(Units.weightUnit, value: Binding(get: { shown }, set: { if $0 != shown { set(Units.storedWeight($0)) } }), format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .focused($typing)
                .accessibilityLabel(name)
            Text(Units.weightUnit).foregroundStyle(.secondary)
        }
    }

    private func save() {
        plan.startOver(start, profile: profile)
        finish()
    }

    private func finish() {
        try? context.save()
        PlanCopies.update(plan: plan, profile: profile)
        LiveActivityManager.sync(plan: plan, profile: profile)
        Haptics.success()
        dismiss()
    }
}

/// Around New Year, a way in from the dashboard.
struct NewYearCard: View {
    let plan: Plan
    let profile: UserProfile
    @AppStorage(NewYearStart.dismissedKey) private var dismissed = 0

    var body: some View {
        if let year = NewYearStart.offer(plan: plan, dismissed: dismissed) {
            let name = String(year)
            VStack(alignment: .leading, spacing: 8) {
                Text("Start \(name) at day one").font(.headline)
                Text("Set a new goal for the year, and count from January 1. Everything you've logged stays.")
                    .font(.subheadline).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 20) {
                    NavigationLink("Set it up") { FreshStartView(plan: plan, profile: profile, date: NewYearStart.firstDay(of: year)) }
                        .accessibilityIdentifier("newYear.open")
                    Button("Not this year") { withAnimation { dismissed = year } }
                        .foregroundStyle(Theme.textDim)
                        .accessibilityIdentifier("newYear.close")
                }
                .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .panel(tint: Theme.accent)
        }
    }
}
