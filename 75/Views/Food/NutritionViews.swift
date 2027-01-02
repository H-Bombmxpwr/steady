import SwiftUI
import SwiftData

// MARK: - Shared nutrient rows

/// Label/value rows for a `NutritionFacts` block. `compact` hides zeros —
/// used inline on portion/custom sheets; the full report shows everything.
struct NutritionFactsRows: View {
    let facts: NutritionFacts
    var compact = false

    private var rows: [(name: String, value: Double, unit: String)] {
        [("Carbs", facts.carbsGrams, "g"),
         ("Fiber", facts.fiberGrams, "g"),
         ("Total Sugar", facts.sugarGrams, "g"),
         ("Added Sugar", facts.addedSugarGrams, "g"),
         ("Fat", facts.fatGrams, "g"),
         ("Saturated Fat", facts.saturatedFatGrams, "g"),
         ("Trans Fat", facts.transFatGrams, "g"),
         ("Cholesterol", facts.cholesterolMg, "mg"),
         ("Sodium", facts.sodiumMg, "mg"),
         ("Potassium", facts.potassiumMg, "mg"),
         ("Calcium", facts.calciumMg, "mg"),
         ("Iron", facts.ironMg, "mg")]
    }

    var body: some View {
        ForEach(rows.filter { !compact || $0.value > 0 }, id: \.name) { row in
            HStack {
                Text(row.name)
                Spacer()
                Text(Nutrient.format(row.value, unit: row.unit))
                    .foregroundStyle(.secondary)
            }
            .font(compact ? .subheadline : .body)
        }
    }
}

/// Where an estimate's numbers came from: a live web lookup, food databases,
/// or model memory alone. The difference is worth a glance before trusting a
/// number.
struct GroundingBadge: View {
    let origin: AIFoodEstimator.Origin

    init(origin: AIFoodEstimator.Origin) { self.origin = origin }
    init(grounded: Bool) { origin = grounded ? .web : .model }

    var body: some View {
        Label(text, icon: icon)
            .font(.caption2.bold())
            .foregroundStyle(tint)
    }

    private var text: String {
        switch origin {
        case .web: "Looked up"
        case .model: "Best guess"
        case .databases: "From databases"
        }
    }
    private var icon: String {
        switch origin {
        case .web: "checkmark.seal.fill"
        case .model: "wand.and.stars"
        case .databases: "books.vertical.fill"
        }
    }
    private var tint: Color {
        switch origin {
        case .web: .green
        case .model: .orange
        case .databases: Theme.waterTint
        }
    }
}

enum Nutrient {
    static func format(_ value: Double, unit: String) -> String {
        let shown: String
        if unit == "mg" || value >= 10 {
            shown = "\(Int(value.rounded()))"
        } else {
            shown = value.formatted(.number.precision(.fractionLength(0...1)))
        }
        return unit.isEmpty ? shown : "\(shown) \(unit)"
    }
}

// MARK: - Single food detail (editable)

/// Nutrition label for one logged food — every value is editable in place,
/// so estimates can be corrected after logging. Saves straight to the log;
/// the density color re-buckets from the edited numbers.
struct FoodNutritionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var food: FoodLog

    /// Portion multiplier vs what was logged — stepping it rescales the
    /// whole row (by ratio, so it composes with manual edits).
    @State private var servings = 1.0

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    HStack(spacing: 8) {
                        if let d = FoodDensity(rawValue: food.density ?? "") {
                            Circle().fill(d.color).frame(width: 10, height: 10)
                        }
                        TextField("Name", text: $food.name)
                            .font(.headline)
                    }
                    if food.workoutKey == nil {
                        Picker("Meal", selection: Binding(
                            get: { food.meal ?? .lunch },
                            set: { food.meal = $0 }
                        )) {
                            ForEach(Meal.allCases) { m in
                                Label(m.label, icon: m.icon).tag(m)
                            }
                        }
                    }
                    // Logging runs behind eating. The plan moves a meal to
                    // when it was eaten and pushes everything after it along,
                    // so a log stamped two hours late has to be fixable — and
                    // this is the one screen every logged food can reach.
                    DatePicker("Eaten at",
                               selection: Binding(
                                    get: { food.occurredAt },
                                    set: { food.setEatenTime($0, onDayOf: food.occurredAt) }
                               ),
                               displayedComponents: .hourAndMinute)
                    if food.timeWasAdjusted {
                        HStack {
                            Text("Logged at \(food.createdAt.formatted(date: .omitted, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Reset") { food.eatenAt = nil; food.timeIsDefault = false }
                                .font(.caption.bold())
                        }
                    }
                    HStack {
                        Text("Portion (g)")
                        Spacer()
                        TextField("–", value: $food.grams, format: .number)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                    if food.calories > 0 {
                        Stepper(value: $servings, in: 0.25...10, step: 0.25) {
                            HStack {
                                Text("Portion")
                                Spacer()
                                Text("\(servings.formatted())× logged")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onChange(of: servings) { old, new in
                            guard old > 0 else { return }
                            let f = new / old
                            food.calories = Int((Double(food.calories) * f).rounded())
                            food.proteinGrams = Int((Double(food.proteinGrams) * f).rounded())
                            food.grams = food.grams.map { $0 * f }
                            food.facts = food.facts.scaled(by: f)
                        }
                    }
                }
                Section {
                    HStack {
                        Text("Calories")
                        Spacer()
                        TextField("0", value: $food.calories, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            .bold()
                    }
                    HStack {
                        Text("Protein (g)")
                        Spacer()
                        TextField("0", value: $food.proteinGrams, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            .bold()
                    }
                    editRow("Carbs (g)", $food.carbsGrams)
                    editRow("Fat (g)", $food.fatGrams)
                } header: {
                    Text("Nutrition — tap a value to fix it")
                } footer: {
                    if food.source == "ai" || food.source == "custom" {
                        Text("Estimated values. Adjust anything that looks off.")
                    }
                }
                Section("Detail") {
                    editRow("Saturated Fat (g)", $food.saturatedFatGrams)
                    editRow("Trans Fat (g)", $food.transFatGrams)
                    editRow("Cholesterol (mg)", $food.cholesterolMg)
                    editRow("Sodium (mg)", $food.sodiumMg)
                    editRow("Fiber (g)", $food.fiberGrams)
                    editRow("Total Sugar (g)", $food.sugarGrams)
                    editRow("Added Sugar (g)", $food.addedSugarGrams)
                    editRow("Potassium (mg)", $food.potassiumMg)
                    editRow("Calcium (mg)", $food.calciumMg)
                    editRow("Iron (mg)", $food.ironMg)
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Food Detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        rebucketDensity()
                        dismiss()
                    }
                }
            }
            .onDisappear {
                rebucketDensity()
                try? context.save()
            }
        }
        .themedRoot()
        .presentationDetents([.medium, .large])
    }

    private func rebucketDensity() {
        guard let g = food.grams, g > 0, food.calories > 0 else { return }
        food.density = FoodDensity(caloriesPer100g: Double(food.calories) / g * 100)?.rawValue
    }

    private func editRow(_ label: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField("0", value: value, format: .number.precision(.fractionLength(0...1)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Daily nutrient goals

/// Daily limits/goals. Defaults are FDA daily values; a logged lab panel
/// (opt-in) tightens the relevant ones — framed as talking points for the
/// doctor, not medical advice.
struct NutrientGoals {
    var satFatG = 20.0
    var cholesterolMg = 300.0
    var sodiumMg = 2300.0
    var addedSugarG = 50.0
    var fiberG = 28.0
    var note: String?

    /// Results at or above these tighten the goals. Discover uses the same ones.
    static let highLDL = 130.0
    static let highTriglycerides = 150.0
    static let highGlucose = 100.0
    static let highA1C = 5.7

    static func adjusted(for labs: LabResult?) -> NutrientGoals {
        var goals = NutrientGoals()
        guard let labs else { return goals }
        var reasons: [String] = []
        if (labs.ldl ?? 0) >= highLDL || (labs.triglycerides ?? 0) >= highTriglycerides {
            goals.satFatG = 13
            goals.cholesterolMg = 200
            goals.fiberG = 35
            reasons.append("cholesterol")
        }
        if (labs.fastingGlucose ?? 0) >= highGlucose || (labs.a1c ?? 0) >= highA1C {
            goals.addedSugarG = 25
            reasons.append("blood sugar")
        }
        if !reasons.isEmpty {
            goals.note = "Some targets are tightened because of the \(reasons.joined(separator: " and ")) numbers you logged. This is general guidance, not medical advice."
        }
        return goals
    }
}

// MARK: - Whole-day nutrition report

/// Noom-level day report: energy + macro split, "keep under" limits,
/// "get enough" goals, calorie-density mix, and per-meal breakdown —
/// built from the detailed nutrition every logged food now carries.
struct DayNutritionView: View {
    let day: DayLog
    let targets: DailyTargets
    var goals = NutrientGoals()

    private var facts: NutritionFacts { day.totalFacts }

    // Macro calories only cover itemized foods (quick-add is calories-only).
    private var proteinCal: Double { Double(day.foodProtein) * 4 }
    private var carbsCal: Double { facts.carbsGrams * 4 }
    private var fatCal: Double { facts.fatGrams * 9 }
    private var macroCal: Double { max(proteinCal + carbsCal + fatCal, 1) }

    var body: some View {
        PanelForm {
            Section {
                TargetRow(label: "Calories", value: Double(day.totalCalories),
                          target: Double(targets.calories), unit: "cal", limit: true)
                if day.alcoholCalories > 0 {
                    HStack {
                        Text("From alcohol")
                        Spacer()
                        Text("\(day.alcoholCalories) cal").foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeader(icon: "flame.fill", title: "Energy")
            }

            if day.foods.contains(where: \.partialNutrition) {
                Section {
                    Label("Some of today's food only lists calories and macros, so sodium, sugar, iron and the rest are incomplete.",
                          systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                TargetRow(label: "Protein", value: Double(day.totalProtein),
                          target: Double(targets.proteinGrams), unit: "g")
                if let goal = targets.carbGrams {
                    TargetRow(label: targets.netCarbs ? "Net carbs" : "Carbs", value: facts.carbs(net: targets.netCarbs),
                              target: Double(goal), unit: "g", limit: targets.netCarbs)
                }
                if let goal = targets.fatGrams {
                    TargetRow(label: "Fat", value: facts.fatGrams, target: Double(goal), unit: "g")
                }
                macroRow("Protein", grams: Double(day.foodProtein), cal: proteinCal)
                macroRow("Carbs", grams: facts.carbsGrams, cal: carbsCal)
                macroRow("Fat", grams: facts.fatGrams, cal: fatCal)
            } header: {
                SectionHeader(icon: "chart.pie.fill", title: "Macros")
            } footer: {
                Text("Percentages are the calorie split across itemized foods. A rough guide: 10–35% protein, 45–65% carbs, 20–35% fat.")
            }

            Section {
                TargetRow(label: "Saturated Fat", value: facts.saturatedFatGrams,
                          target: goals.satFatG, unit: "g", limit: true)
                HStack {
                    Text("Trans Fat")
                    Spacer()
                    Text(Nutrient.format(facts.transFatGrams, unit: "g"))
                        .foregroundStyle(facts.transFatGrams > 0 ? Theme.danger : .secondary)
                }
                TargetRow(label: "Cholesterol", value: facts.cholesterolMg,
                          target: goals.cholesterolMg, unit: "mg", limit: true)
                TargetRow(label: "Sodium", value: facts.sodiumMg,
                          target: goals.sodiumMg, unit: "mg", limit: true)
                TargetRow(label: "Added Sugar", value: facts.addedSugarGrams,
                          target: goals.addedSugarG, unit: "g", limit: true)
                HStack {
                    Text("Total Sugar")
                    Spacer()
                    Text(Nutrient.format(facts.sugarGrams, unit: "g"))
                        .foregroundStyle(.secondary)
                }
            } header: {
                SectionHeader(icon: "arrow.down.circle.fill", title: "Keep Under")
            } footer: {
                Text(goals.note ?? "Daily limits: ≤\(Int(goals.satFatG)) g saturated fat, 0 g trans fat, ≤\(Int(goals.cholesterolMg)) mg cholesterol, ≤\(Int(goals.sodiumMg)) mg sodium, ≤\(Int(goals.addedSugarG)) g added sugar.")
            }

            Section {
                TargetRow(label: "Fiber", value: facts.fiberGrams, target: goals.fiberG, unit: "g")
                TargetRow(label: "Potassium", value: facts.potassiumMg,
                          target: 4700, unit: "mg")
                TargetRow(label: "Calcium", value: facts.calciumMg,
                          target: 1300, unit: "mg")
                TargetRow(label: "Iron", value: facts.ironMg, target: 18, unit: "mg")
            } header: {
                SectionHeader(icon: "arrow.up.heart.fill", title: "Get Enough")
            } footer: {
                Text("FDA daily values. Database entries sometimes omit micronutrients, so these can read low — described or photographed meals carry the full panel.")
            }

            if !day.foods.isEmpty {
                Section {
                    densityRow(.green)
                    densityRow(.orange)
                    densityRow(.red)
                } header: {
                    SectionHeader(icon: "circle.hexagongrid.fill", title: "Calorie Density Mix")
                } footer: {
                    Text("Aim for most of your calories from green (under 1 cal/g) foods, and keep red (over 2.4 cal/g) portions small.")
                }

                Section {
                    ForEach(Meal.allCases) { meal in
                        let foods = day.foods(for: meal)
                        if !foods.isEmpty {
                            mealRow(label: meal.label, icon: meal.icon, foods: foods)
                        }
                    }
                    if !day.workoutFuel.isEmpty {
                        mealRow(label: "During workouts", icon: "bolt.fill", foods: day.workoutFuel)
                    }
                    let unassigned = day.foods(for: nil)
                    if !unassigned.isEmpty {
                        mealRow(label: "Other", icon: "fork.knife", foods: unassigned)
                    }
                } header: {
                    SectionHeader(icon: "fork.knife", title: "By Meal")
                }
            }
        }
        .themedForm()
        .navigationTitle("Nutrition Report")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func macroRow(_ label: String, grams: Double, cal: Double) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text("\(Nutrient.format(grams, unit: "g"))  ·  \(Int((cal / macroCal * 100).rounded()))%")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private func densityRow(_ density: FoodDensity) -> some View {
        let foods = day.foods.filter { $0.density == density.rawValue }
        let cal = foods.reduce(0) { $0 + $1.calories }
        let share = day.foodCalories > 0 ? Double(cal) / Double(day.foodCalories) : 0
        return HStack(spacing: 8) {
            Circle().fill(density.color).frame(width: 10, height: 10)
            Text("\(foods.count) item\(foods.count == 1 ? "" : "s")")
            Spacer()
            Text("\(cal) cal · \(Int((share * 100).rounded()))%")
                .foregroundStyle(.secondary)
        }
    }

    private func mealRow(label: String, icon: String, foods: [FoodLog]) -> some View {
        let cal = foods.reduce(0) { $0 + $1.calories }
        let protein = foods.reduce(0) { $0 + $1.proteinGrams }
        return HStack {
            Label(label, icon: icon)
            Spacer()
            Text("\(cal) cal · \(protein) g protein")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Progress toward a daily amount; red bar when a limit is blown.
private struct TargetRow: View {
    let label: String
    let value: Double
    let target: Double
    let unit: String
    var limit = false

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Nutrient.format(value, unit: "")) / \(Nutrient.format(target, unit: unit))")
                    .font(.subheadline)
                    .foregroundStyle(limit && value > target ? Theme.danger : .secondary)
            }
            GradientBar(value: target > 0 ? value / target : 0, overIsBad: limit)
        }
        .padding(.vertical, 2)
    }
}
