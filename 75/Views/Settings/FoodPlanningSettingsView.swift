import SwiftUI
import SwiftData

/// Defaults for planning meals. Everything here is optional — someone who
/// only logs food never needs to open it, and each planning screen asks
/// only for what it needs at the time.
struct FoodPlanningSettingsView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan

    @State private var prefs = FoodPlanningPreferences()
    @State private var loaded = false
    @State private var newAllergy = ""
    @State private var zip = ""
    @State private var results: [StoreInfo] = []
    @State private var searching = false
    @State private var storeMessage: String?
    @State private var finder: StoreFinder?

    @State private var shareStyle = SharedSettings.shareStyle

    var body: some View {
        PanelForm {
            Section {
                ForEach(FoodPlanningContextBuilder.scheduledMeals(plan: plan)) { meal in
                    Stepper(value: Binding(get: { prefs.timesToCook(meal) }, set: { prefs.setTimesToCook($0, for: meal) }),
                            in: 0...CookSplit.maxTimes) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(meal.label)
                            Text(CookSplit.label(prefs.timesToCook(meal)) + " per plan").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Stepper("Hands-on cooking: up to \(prefs.maxPrepMinutes) min", value: $prefs.maxPrepMinutes, in: 15...300, step: 15)
                Toggle("Slow cooker meals are welcome", isOn: $prefs.wantsCrockPot)
                Stepper(value: $prefs.householdPortions, in: 0...8, step: 1) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(prefs.householdPortions == 0 ? "Cooking for just me" : "Cooking for me + \(Int(prefs.householdPortions))")
                        Text("Groceries and batches scale. Your own portion and logs don't.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeader(icon: "frying.pan.fill", title: "Cooking", tint: Theme.foodTint)
            }

            Section {
                WeekdayPicker(days: $prefs.workDays)
                Toggle("Plan lunches only on work days", isOn: $prefs.lunchOnWorkDaysOnly)
                Toggle("Microwave at work", isOn: $prefs.workHasMicrowave)
                Toggle("Fridge at work", isOn: $prefs.workHasFridge)
            } header: {
                SectionHeader(icon: "briefcase.fill", title: "Work lunches", tint: Theme.accent)
            } footer: {
                Text("Used for packing reminders and to keep cold-only lunches cold.")
            }

            Section {
                ForEach(prefs.allergies, id: \.self) { Label($0, systemImage: "exclamationmark.shield.fill") }
                    .onDelete { prefs.allergies.remove(atOffsets: $0) }
                HStack {
                    TextField("Add an allergy", text: $newAllergy)
                        .onSubmit(addAllergy)
                    Button(action: addAllergy) { Image(systemName: "plus.circle.fill") }
                        .disabled(newAllergy.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ForEach(FoodPlanningPreferences.dietOptions, id: \.self) { diet in
                    Toggle(diet, isOn: Binding(get: { prefs.diets.contains(diet) },
                                               set: { if $0 { prefs.diets.insert(diet) } else { prefs.diets.remove(diet) } }))
                }
                TextField("Favorite cuisines (optional)", text: $prefs.cuisines)
            } header: {
                SectionHeader(icon: "exclamationmark.shield.fill", title: "Allergies & diet", tint: Theme.danger)
            } footer: {
                Text("Allergies are checked against every suggestion's name and ingredients, including common forms (dairy → milk, cheese, butter…). That's a text check: restaurant dishes with unknown ingredients can't be confirmed safe, so always ask when you order.")
            }

            Section {
                if plan.preferredStores.isEmpty {
                    Text("Add the stores you shop at in Food Preferences, or find them below.").font(.footnote).foregroundStyle(.secondary)
                }
                Picker("Main store", selection: Binding(get: { prefs.primaryStore ?? plan.preferredStores.first ?? "" },
                                                        set: { prefs.primaryStore = $0.isEmpty ? nil : $0 })) {
                    ForEach(plan.preferredStores, id: \.self) { Text($0).tag($0) }
                }
                .disabled(plan.preferredStores.isEmpty)
                Stepper("Most stops per trip: \(prefs.maxStops)", value: $prefs.maxStops, in: 1...5)
                if prefs.maxStops > 1 {
                    HStack {
                        Text("Extra stop must save")
                        TextField("Savings", value: $prefs.extraStopMinSavings, format: .currency(code: Money.localCode))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                }
                HStack {
                    Text("Weekly grocery budget")
                    TextField("Optional", value: $prefs.weeklyBudget, format: .currency(code: Money.localCode))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
                Picker("Recipe and grocery units", selection: $prefs.unitSystem) {
                    ForEach(FoodUnitSystem.allCases) { Text($0.label).tag($0) }
                }
            } header: {
                SectionHeader(icon: "cart.fill", title: "Shopping", tint: Theme.accent)
            } footer: {
                Text("Prices are optional estimates. A missing price is shown as unknown.")
            }

            Section {
                ForEach(prefs.stores) { s in
                    VStack(alignment: .leading) {
                        Text(s.name)
                        if !s.address.isEmpty { Text(s.address).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .onDelete { prefs.stores.remove(atOffsets: $0) }
                Button { search { try await $0.nearMe() } } label: { Label("Find stores near me", systemImage: "location") }
                HStack {
                    TextField("Or a ZIP code or town", text: $zip).submitLabel(.search).onSubmit(searchZip)
                    Button("Search", action: searchZip).disabled(zip.isEmpty)
                }
                if searching { ProgressView() }
                if let storeMessage { Text(storeMessage).font(.footnote).foregroundStyle(.secondary) }
                ForEach(results.filter { r in !prefs.stores.contains { $0.id == r.id } }) { result in
                    Button { addStore(result) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(result.name).foregroundStyle(.primary)
                                Text(result.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(Theme.accent)
                        }
                    }
                }
            } header: {
                SectionHeader(icon: "mappin.and.ellipse", title: "Store locations", tint: Theme.accent)
            } footer: {
                Text("Optional. Location is used once for an Apple Maps search when you tap “near me” and isn't kept. The stores you add — name and address — are saved here and can be deleted.")
            }

            Section {
                Toggle("Prep reminders", isOn: $prefs.remindersOn)
                    .onChange(of: prefs.remindersOn) { _, on in
                        if on { Task { _ = await NotificationManager.requestAuthorization() } }
                    }
                if prefs.remindersOn {
                    DatePicker("Evening reminder", selection: Binding(
                        get: { Calendar.current.date(bySettingHour: prefs.reminderHour, minute: prefs.reminderMinute, second: 0, of: Date()) ?? Date() },
                        set: {
                            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                            prefs.reminderHour = c.hour ?? 19
                            prefs.reminderMinute = c.minute ?? 30
                        }), displayedComponents: .hourAndMinute)
                }
            } header: {
                SectionHeader(icon: "bell.fill", title: "Reminders", tint: Theme.supplementTint)
            } footer: {
                Text("A morning note on cooking days and an evening one to thaw or pack. Turning these off doesn't affect other reminders.")
            }

            Section {
                Picker("When you share one", selection: $shareStyle) {
                    ForEach(SharedSettings.ShareStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .accessibilityIdentifier("settings.shareStyle")
                .onChange(of: shareStyle) { _, new in SharedSettings.shareStyle = new }
            } header: {
                SectionHeader(icon: "square.and.arrow.up.fill", title: "Sharing recipes to Steady", tint: Theme.foodTint)
            } footer: {
                Text("\(shareStyle.detail) To share one, tap Share on a reel, post or web page, then Steady. If Steady isn't in the row, tap More to add it.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Meal Planning")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            prefs = plan.foodPlanning
            loaded = true
        }
        .onChange(of: prefs) { _, new in
            guard loaded else { return }
            plan.foodPlanning = new
            try? FoodPlanningStore(context: context, plan: plan).commit()
        }
    }

    private func addAllergy() {
        let trimmed = newAllergy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        prefs.allergies = FoodPreferences.clean(prefs.allergies + [trimmed])
        newAllergy = ""
    }

    private func addStore(_ s: StoreInfo) {
        prefs.stores.append(s)
        if !plan.preferredStores.contains(where: { $0.caseInsensitiveCompare(s.name) == .orderedSame }) {
            plan.preferredStores.append(s.name)
        }
        Haptics.tap()
    }

    private func searchZip() {
        let place = zip
        search { try await $0.near(place: place) }
    }

    private func search(_ action: @escaping (StoreFinder) async throws -> [StoreInfo]) {
        searching = true
        storeMessage = nil
        let f = finder ?? StoreFinder()
        finder = f
        Task {
            do {
                results = try await action(f)
                if results.isEmpty { storeMessage = "No stores found there." }
            } catch { storeMessage = error.localizedDescription }
            searching = false
        }
    }
}

struct WeekdayPicker: View {
    @Binding var days: Set<Int>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let on = days.contains(day)
                Button {
                    if on { days.remove(day) } else { days.insert(day) }
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[day - 1])
                        .font(.caption.bold())
                        .frame(width: 34, height: 34)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(Circle().fill(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface2)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Calendar.current.weekdaySymbols[day - 1])\(on ? ", work day" : "")")
            }
        }
        .frame(maxWidth: .infinity)
    }
}
