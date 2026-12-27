import SwiftUI

/// Carb and fat goals of your own, and days of the week that differ.
struct MacroGoalsView: View {
    @Bindable var plan: Plan
    let profile: UserProfile

    /// Without your own goals: where a switch starts from.
    private var usual: DailyTargets { CalorieEngine.targets(profile: profile, plan: plan) }

    var body: some View {
        let goals = plan.macroGoals
        let t = usual
        let split = DaySummary.macroTargets(calories: t.calories, protein: t.proteinGrams, carbs: t.carbGrams, fat: t.fatGrams)
        PanelForm {
            Section {
                GoalRow("Carbs", unit: "g", step: 5, range: 0...800, start: Int(split.carbs.rounded()), value: $plan.macroGoals.carbs)
                GoalRow("Fat", unit: "g", step: 5, range: 0...400, start: Int(split.fat.rounded()), value: $plan.macroGoals.fat)
                if goals.hasCarbGoal {
                    Toggle("Count net carbs", isOn: Binding(get: { plan.macroGoals.netCarbs == true },
                                                            set: { plan.macroGoals.netCarbs = $0 ? true : nil }))
                }
            } header: {
                Text("Every day")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(note(goals, t))
                    if goals.hasCarbGoal {
                        Text("Net carbs are carbs less fiber. European labels already leave fiber out, so those foods can read a little low.")
                    }
                }
            }

            Section {
                ForEach(weekdays, id: \.self) { weekday in
                    NavigationLink {
                        DayGoalsView(plan: plan, weekday: weekday, usual: t)
                    } label: {
                        LabeledContent(Calendar.current.weekdaySymbols[weekday - 1], value: summary(goals.day(weekday)))
                    }
                    .accessibilityIdentifier("macro.day.\(weekday)")
                }
            } header: {
                Text("Days that differ")
            } footer: {
                Text(shiftNote(goals.averageShift))
            }
        }
        .themedForm()
        .navigationTitle("Macros by Day")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// In the order this person's calendar shows them.
    private var weekdays: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    private func note(_ goals: MacroGoals, _ t: DailyTargets) -> String {
        guard let carbs = goals.carbs, let fat = goals.fat else {
            if goals.carbs == nil, goals.fat == nil {
                return profile.mode == .athlete ? "Off, carbs and fat follow each day's training." : "Off, Steady splits what protein leaves."
            }
            return "\(goals.carbs == nil ? "Carbs take" : "Fat takes") the calories that are left."
        }
        let sum = t.proteinGrams * 4 + carbs * 4 + fat * 9
        return "With \(t.proteinGrams) g protein that's \(sum) of your \(t.calories) calories."
            + (profile.mode == .athlete ? " These replace the amounts worked out from your training." : "")
    }

    private func shiftNote(_ average: Int) -> String {
        let base = "Calories move up or down from your usual budget, so it can keep learning. They count in streaks, stats, widgets, and the Day Plan. Changing a goal also changes how past days score."
        guard average != 0 else { return base }
        return "Across the week that averages \(abs(average)) calories a day \(average > 0 ? "over" : "under") your usual budget. " + base
    }

    private func summary(_ day: MacroGoals.Day) -> String {
        var parts: [String] = []
        if let s = day.calorieShift, s != 0 { parts.append("\(s > 0 ? "+" : "−")\(abs(s)) cal") }
        if let p = day.protein { parts.append("\(p)P") }
        if let c = day.carbs { parts.append("\(c)C") }
        if let f = day.fat { parts.append("\(f)F") }
        return parts.isEmpty ? "Usual" : parts.joined(separator: " · ")
    }
}

private struct DayGoalsView: View {
    @Bindable var plan: Plan
    let weekday: Int
    let usual: DailyTargets

    private var day: Binding<MacroGoals.Day> {
        Binding(get: { plan.macroGoals.day(weekday) }, set: { plan.macroGoals.set($0, on: weekday) })
    }

    var body: some View {
        let split = DaySummary.macroTargets(calories: usual.calories, protein: usual.proteinGrams, carbs: usual.carbGrams, fat: usual.fatGrams)
        let shift = day.wrappedValue.calorieShift ?? 0
        PanelForm {
            Section {
                Stepper(value: Binding(get: { shift }, set: { day.wrappedValue.calorieShift = $0 == 0 ? nil : $0 }),
                        in: -1000...1500, step: 50) {
                    LabeledContent("Calories", value: shift == 0 ? "Usual" : "\(shift > 0 ? "+" : "−")\(abs(shift))")
                }
                .accessibilityIdentifier("macro.shift")
                GoalRow("Protein", unit: "g", step: 5, range: 40...400, start: usual.proteinGrams, value: day.protein)
                GoalRow("Carbs", unit: "g", step: 5, range: 0...800, start: Int(split.carbs.rounded()), value: day.carbs)
                GoalRow("Fat", unit: "g", step: 5, range: 0...400, start: Int(split.fat.rounded()), value: day.fat)
            } footer: {
                Text("Anything off uses your everyday goal. Training still adds its calories on top, and a cut stops at a safe minimum.")
            }
            Section {
                Menu("Copy to another day") {
                    ForEach(1...7, id: \.self) { other in
                        if other != weekday {
                            Button(Calendar.current.weekdaySymbols[other - 1]) { plan.macroGoals.set(day.wrappedValue, on: other) }
                        }
                    }
                }
                Button("Back to usual", role: .destructive) { day.wrappedValue = MacroGoals.Day() }
                    .disabled(day.wrappedValue.isEmpty)
            }
        }
        .themedForm()
        .navigationTitle(Calendar.current.weekdaySymbols[weekday - 1])
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A goal that's automatic until switched on.
private struct GoalRow: View {
    let name: String
    let unit: String
    let step: Int
    let range: ClosedRange<Int>
    let start: Int
    @Binding var value: Int?

    init(_ name: String, unit: String, step: Int, range: ClosedRange<Int>, start: Int, value: Binding<Int?>) {
        self.name = name; self.unit = unit; self.step = step; self.range = range; self.start = start; _value = value
    }

    var body: some View {
        Toggle("Set my own \(name.lowercased())", isOn: Binding(get: { value != nil }, set: {
            value = $0 ? min(range.upperBound, max(range.lowerBound, (start + step / 2) / step * step)) : nil
        }))
        if let set = value {
            Stepper("\(name): \(set) \(unit)", value: Binding(get: { set }, set: { value = $0 }), in: range, step: step)
        }
    }
}
