import SwiftUI

enum FoodTransferKind: Identifiable {
    case move, copy
    var id: Self { self }
    var verb: String { self == .move ? "Move" : "Copy" }
}

/// Pick where checked foods go: a meal, and optionally another day.
struct FoodTransferSheet: View {
    @Environment(\.dismiss) private var dismiss
    var kind: FoodTransferKind
    var count: Int
    var from: Date
    /// The meals the checked foods are in now.
    var currentMeals: Set<Meal>
    var onConfirm: (Meal, [Date]) -> Void

    @State private var meal: Meal?
    @State private var dayOffset = 0
    /// Copying to more than one day.
    @State private var several = false
    @State private var picked: Set<DateComponents> = []

    private var days: [Date] {
        several ? picked.compactMap { Calendar.current.date(from: $0) }.sorted() : [target]
    }

    private var target: Date {
        Calendar.current.date(byAdding: .day, value: dayOffset, to: from) ?? from
    }

    private var dayLabel: String {
        let cal = Calendar.current
        if cal.isDateInToday(target) { return "Today" }
        if cal.isDateInYesterday(target) { return "Yesterday" }
        if cal.isDateInTomorrow(target) { return "Tomorrow" }
        return target.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Moving everything into the meal it's already in, same day, does nothing.
    private func isNoOp(_ m: Meal) -> Bool {
        kind == .move && dayOffset == 0 && currentMeals == [m]
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section("Meal") {
                    ForEach(Meal.allCases) { m in
                        Button { meal = m } label: {
                            HStack {
                                Image(systemName: m.icon).foregroundStyle(m.color).frame(width: 24)
                                Text(m.label).foregroundStyle(.primary)
                                Spacer()
                                if meal == m {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.accent).bold()
                                }
                            }
                        }
                        .disabled(isNoOp(m))
                    }
                }
                Section {
                    if !several { HStack {
                        Button { dayOffset -= 1 } label: {
                            Image(systemName: "chevron.left").font(.headline)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Previous day")
                        Spacer()
                        VStack(spacing: 2) {
                            Text(dayLabel).font(.headline)
                            if dayOffset != 0 {
                                Button("Back to the same day") { dayOffset = 0 }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                            }
                        }
                        Spacer()
                        Button { dayOffset += 1 } label: {
                            Image(systemName: "chevron.right").font(.headline)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Next day")
                    } }
                    if kind == .copy {
                        Toggle("Several days", isOn: $several.animation()).accessibilityIdentifier("transfer.several")
                        if several { MultiDatePicker("Days", selection: $picked).tint(Theme.accent) }
                    }
                } header: {
                    Text("Day")
                }
            }
            .themedForm()
            .navigationTitle("\(kind.verb) \(count) Item\(count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(kind.verb) {
                        guard let meal else { return }
                        dismiss()
                        onConfirm(meal, days)
                    }
                    .bold()
                    .disabled(meal == nil || meal.map(isNoOp) == true || days.isEmpty)
                }
            }
            .onChange(of: dayOffset) { _, _ in
                if let m = meal, isNoOp(m) { meal = nil }
            }
        }
    }
}

/// A meal's macros in grams and share of its calories, plus the extras.
struct MealMacroBreakdown: View {
    var foods: [FoodLog]
    var tint: Color

    var body: some View {
        let calories = Double(foods.reduce(0) { $0 + $1.calories })
        let protein = Double(foods.reduce(0) { $0 + $1.proteinGrams })
        let carbs = foods.reduce(0) { $0 + $1.carbsGrams }
        let fat = foods.reduce(0) { $0 + $1.fatGrams }
        let pct: (Double) -> String = { kcal in
            calories > 0 ? "\(Int((kcal / calories * 100).rounded()))%" : "–"
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                macro("Protein", grams: protein, share: pct(protein * 4), color: Theme.accent)
                macro("Carbs", grams: carbs, share: pct(carbs * 4), color: Theme.foodTint)
                macro("Fat", grams: fat, share: pct(fat * 9), color: Theme.warn)
            }
            HStack(spacing: 12) {
                extra("Fiber", "\(grams(foods.reduce(0) { $0 + $1.fiberGrams })) g")
                extra("Sugar", "\(grams(foods.reduce(0) { $0 + $1.sugarGrams })) g")
                extra("Sat fat", "\(grams(foods.reduce(0) { $0 + $1.saturatedFatGrams })) g")
                extra("Sodium", "\(Int(foods.reduce(0) { $0 + $1.sodiumMg }.rounded())) mg")
            }
            if foods.contains(where: \.partialNutrition) {
                Text("Some items only listed calories and macros.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 42)
    }

    private func grams(_ g: Double) -> String {
        g < 10 ? g.formatted(.number.precision(.fractionLength(0...1))) : "\(Int(g.rounded()))"
    }

    private func macro(_ name: String, grams g: Double, share: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption2.bold()).foregroundStyle(color)
            Text("\(grams(g)) g").font(.subheadline.bold().monospacedDigit())
            Text(share).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func extra(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
    }
}
