import SwiftUI

// What a coach may see besides training: the switches on one side, and what
// they show on the other.

struct CoachSharesRows: View {
    @Binding var shares: CoachShares

    var body: some View {
        row("Planned meals", "What's on your meal plan for the next two weeks.", $shares.meals)
        row("Food eaten", "Foods, calories, and macros for the last two weeks, against your goals.", $shares.food)
        row("Sleep", "Hours each night for the last two weeks.", $shares.sleep)
    }

    private func row(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(Theme.textDim)
            }
        }
        .accessibilityIdentifier("shares.\(title)")
    }
}

/// Changing it later, from Friends, Train.
struct CoachSharesView: View {
    let plan: Plan
    let coach: String
    @Environment(\.dismiss) private var dismiss
    private var desk: CoachDesk { .shared }

    var body: some View {
        PanelForm {
            Section {
                CoachSharesRows(shares: Binding(get: { desk.shares ?? CoachShares() }, set: { new in Task { await desk.setShares(new, plan: plan) } }))
            } footer: { Text("\(coach) always sees your training calendar. These are up to you. Turning one off takes it off \(coach)'s phone the next time it's online.") }
        }
        .themedForm()
        .navigationTitle("What \(coach) Sees")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

extension TrainingReport {
    enum Tab: String { case training = "Training", food = "Food", sleep = "Sleep" }
    /// Only what they've turned on.
    var tabs: [Tab] { [.training] + (planned != nil || eaten != nil ? [.food] : []) + (sleep != nil ? [.sleep] : []) }
}

/// Someone's meals, as their coach.
struct CoachFoodView: View {
    let report: TrainingReport

    var body: some View {
        if let planned = report.planned {
            panel("Planned meals") {
                if planned.isEmpty { Text("Nothing planned in the next two weeks.").foregroundStyle(Theme.textDim) }
                ForEach(Dictionary(grouping: planned, by: \.day).sorted { $0.key < $1.key }, id: \.key) { day, meals in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.words(day)).font(.subheadline.weight(.semibold))
                        ForEach(Array(meals.enumerated()), id: \.offset) { _, m in LabeledContent(m.meal, value: m.name).font(.subheadline) }
                    }
                }
            }
        }
        if let eaten = report.eaten {
            if eaten.isEmpty { panel("Food eaten") { Text("Nothing logged in the last two weeks.").foregroundStyle(Theme.textDim) } }
            ForEach(eaten.reversed(), id: \.day) { day in
                panel(Self.words(day.day)) {
                    LabeledContent("Calories", value: "\(day.calories) of \(day.goalCalories)")
                    LabeledContent("Protein", value: "\(day.protein) of \(day.goalProtein) g")
                    LabeledContent("Carbs and fat", value: "\(Int(day.carbs.rounded())) g, \(Int(day.fat.rounded())) g")
                    DisclosureGroup("\(day.foods.count) \(day.foods.count == 1 ? "food" : "foods")") {
                        ForEach(Array(day.foods.enumerated()), id: \.offset) { _, f in
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading) {
                                    Text(f.name)
                                    if let meal = f.meal { Text(meal).font(.caption).foregroundStyle(Theme.textDim) }
                                }
                                Spacer()
                                Text("\(f.calories) cal, \(f.protein) g").foregroundStyle(Theme.textDim).monospacedDigit()
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .font(.subheadline)
            }
        }
    }

    static func words(_ day: String) -> String { DayKey.date(day).map(ConversationView.day) ?? day }

    private func panel(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }
}

struct CoachSleepView: View {
    let sleep: [String: Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sleep.isEmpty { Text("No nights recorded in the last two weeks.").foregroundStyle(Theme.textDim) }
            ForEach(sleep.sorted { $0.key > $1.key }, id: \.key) { day, hours in
                let minutes = Int((hours * 60).rounded())
                LabeledContent(CoachFoodView.words(day), value: "\(minutes / 60) h \(minutes % 60) m")
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }
}
