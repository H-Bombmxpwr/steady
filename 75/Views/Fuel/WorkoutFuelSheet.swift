import SwiftUI
import SwiftData

/// A session to log fuel for.
struct FuelRequest: Identifiable {
    let session: TrainingSession
    let target: FuelingPlan
    var id: String { session.skipKey }
}

/// "Add fuel", or what's been taken so far, under a session.
struct FuelButton: View {
    let plan: Plan
    let day: DayLog?
    let session: TrainingSession
    let target: FuelingPlan
    let open: (FuelRequest) -> Void

    var body: some View {
        let foods = day.map { $0.workoutFuel.isEmpty ? [] : $0.fuel(for: session, among: plan.trainedSessions(on: $0.date)) } ?? []
        Button { open(FuelRequest(session: session, target: target)) } label: {
            Label(foods.isEmpty ? "Add fuel" : "\(FuelTaken(foods).line(target: target.duringCarbs)). Add more", icon: "bolt.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.foodTint)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("session.fuel")
    }
}

/// Logging what was taken during a workout: one tap for a gel, chews or a
/// drink mix, the usual food search for anything else.
struct WorkoutFuelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let day: DayLog
    let request: FuelRequest

    @State private var editing: FoodLog?
    /// Earlier fuel, newest first.
    @State private var earlier: [FoodLog] = []

    private var session: TrainingSession { request.session }
    private var foods: [FoodLog] { day.fuel(for: session, among: plan.trainedSessions(on: day.date)) }

    /// Fuel used before that isn't one of the three buttons.
    private var recent: [FoodLog] {
        var seen = Set(QuickFuel.allCases.map(\.rawValue))
        return Array(earlier.filter { seen.insert($0.name).inserted }.prefix(8))
    }

    var body: some View {
        let foods = foods
        let taken = FuelTaken(foods)
        NavigationStack {
            PanelForm {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(taken.carbs)").font(readoutFont(44)).contentTransition(.numericText())
                            Text(request.target.duringCarbs > 0 ? "of \(request.target.duringCarbs) g carbs" : "g carbs")
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("fuel.taken")
                        if request.target.duringCarbs > 0 {
                            ProgressView(value: min(1, Double(taken.carbs) / Double(request.target.duringCarbs))).tint(Theme.foodTint)
                        }
                        Text("\(taken.sodium) mg sodium · \(taken.calories) cal").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } header: {
                    SectionHeader(icon: session.category.icon, title: session.name, tint: Theme.workoutTint)
                } footer: {
                    if request.target.needsInWorkoutFuel {
                        Text("Aim for \(request.target.carbsPerHour) g of carbs an hour over \(session.minutes) minutes.")
                    }
                }

                Section {
                    HStack(spacing: 8) {
                        ForEach(QuickFuel.allCases) { quick in
                            let next = quick.log(like: earlier)
                            Button { add(next) } label: {
                                VStack(spacing: 3) {
                                    Text(quick.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                                    Text("\(Int(next.carbsGrams.rounded())) g").font(.caption).foregroundStyle(Color.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.foodTint.opacity(0.16)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Add \(quick.rawValue), \(Int(next.carbsGrams.rounded())) grams of carbs")
                            .accessibilityIdentifier("fuel.quick.\(quick.rawValue)")
                        }
                    }
                    ForEach(recent, id: \.persistentModelID) { food in
                        Button { add(food.duplicate(keepingIdentity: false)) } label: {
                            HStack {
                                row(food)
                                Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Adds it again")
                    }
                    NavigationLink { CustomFuelView(onAdd: add) } label: {
                        Label("Your own numbers", systemImage: "square.and.pencil")
                    }
                    .accessibilityIdentifier("fuel.custom")
                    NavigationLink {
                        FoodSearchView(addingTo: "workout") { logs in logs.forEach { day.addFuel($0, for: session) } }
                    } label: {
                        Label("Search or scan a food", systemImage: "magnifyingglass")
                    }
                } header: {
                    SectionHeader(icon: "plus", title: "Add", tint: Theme.accent)
                } footer: {
                    Text("The three buttons start with typical numbers for one serving. Brands differ, so use Your own numbers to type in what the label says. It stays in this list to tap next time.")
                }

                if !foods.isEmpty {
                    Section {
                        ForEach(foods, id: \.persistentModelID) { food in
                            Button { editing = food } label: { row(food).contentShape(Rectangle()) }.buttonStyle(.plain)
                        }
                        .onDelete { index in
                            index.map { foods[$0] }.forEach { day.removeFood($0) }
                        }
                    } header: {
                        SectionHeader(icon: "bolt.fill", title: "Taken", tint: Theme.foodTint)
                    } footer: {
                        Text("These count in the day's calories, carbs and sodium. Tap one to change it, swipe to remove it.")
                    }
                }
            }
            .themedForm()
            .navigationTitle("Workout fuel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $editing, onDismiss: saveEdit) { FoodNutritionSheet(food: $0) }
        }
        .themedRoot()
        .onAppear(perform: loadEarlier)
    }

    private func row(_ food: FoodLog) -> some View {
        HStack {
            Text(food.name).lineLimit(1).foregroundStyle(Color.primary)
            Spacer()
            Text("\(Int(food.carbsGrams.rounded())) g carbs · \(Int(food.sodiumMg.rounded())) mg sodium").font(.caption).foregroundStyle(Color.secondary)
        }
    }

    private func add(_ log: FoodLog) {
        withAnimation(.snappy) { day.addFuel(log, for: session) }
        Haptics.success()
        loadEarlier()
    }

    private func saveEdit() {
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        loadEarlier()
    }

    private func loadEarlier() {
        var fetch = FetchDescriptor<FoodLog>(predicate: #Predicate { $0.workoutKey != nil },
                                             sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        fetch.fetchLimit = 60
        earlier = (try? context.fetch(fetch)) ?? []
    }
}

/// A gel, chew or drink by its label.
private struct CustomFuelView: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (FoodLog) -> Void

    @State private var name = ""
    @State private var carbs: Double?
    @State private var sodium: Double?
    @State private var calories: Double?

    private var fuel: FoodLog { .fuel(name: name, carbs: carbs, sodium: sodium, calories: calories) }
    private var hasNumbers: Bool { [carbs, sodium, calories].contains { ($0 ?? 0) > 0 } }

    var body: some View {
        PanelForm {
            Section {
                TextField("Name, such as the brand and flavor", text: $name)
                    .textInputAutocapitalization(.words)
                    .accessibilityIdentifier("fuel.custom.name")
            }
            Section {
                field("Carbs", $carbs, "g", "carbs")
                field("Sodium", $sodium, "mg", "sodium")
                field("Calories", $calories, "cal", "calories", placeholder: carbs == nil ? "0" : "\(FoodLog.fuel(name: "", carbs: carbs, sodium: nil, calories: nil).calories)")
            } header: {
                Text("In one serving")
            } footer: {
                Text("Leave calories blank to have them worked out from the carbs.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Your Own Numbers")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    onAdd(fuel)
                    dismiss()
                }
                .disabled(!hasNumbers)
                .accessibilityIdentifier("fuel.custom.add")
            }
        }
    }

    private func field(_ label: String, _ value: Binding<Double?>, _ unit: String, _ id: String, placeholder: String = "0") -> some View {
        HStack {
            Text(label)
            Spacer()
            TextField(placeholder, value: value, format: .number)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
                .accessibilityIdentifier("fuel.custom.\(id)")
            Text(unit).foregroundStyle(.secondary).frame(width: 30, alignment: .leading)
        }
    }
}
