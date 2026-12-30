import SwiftUI
import SwiftData

/// Add a dated session by hand, or change one on one date.
struct PlannedWorkoutFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    var date: Date = Calendar.current.startOfDay(for: Date())
    /// Change this one instead of adding.
    var editing: TrainingSession?
    /// How to take it back, for the screen that offers Undo.
    var onSaved: (String, @escaping () -> Void) -> Void = { _, _ in }

    @State private var name = ""
    @State private var day = Date()
    @State private var minutes = 60
    @State private var time = Calendar.current.date(from: DateComponents(hour: 7, minute: 0))!
    @State private var category: WorkoutCategory = .cardio
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var details = ""

    @FocusState private var focused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var fuelingPreview: FuelingPlan {
        FuelingEngine.plan(category: category, intensity: intensity, minutes: minutes,
                           bodyweightLbs: plan.currentWeight,
                           sweat: plan.sweatProfile(matching: category, intensity: intensity),
                           weather: plan.weatherAwareFueling
                               ? WeatherService.shared.effective : nil)
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    TextField("Name (e.g. Long Ride, Track Session)", text: $name)
                        .accessibilityIdentifier("workout.name")
                        .focused($focused)
                    DatePicker("Date", selection: $day, displayedComponents: .date)
                    DatePicker("Start", selection: $time, displayedComponents: .hourAndMinute)
                    Stepper("Length: \(minutes) min", value: $minutes, in: 5...480, step: 5).accessibilityIdentifier("workout.length")
                }

                Section {
                    Picker("Type", selection: $category) {
                        ForEach(WorkoutCategory.allCases) { c in
                            Label(c.label, icon: c.icon).tag(c)
                        }
                    }
                    IntensityRows(intensity: $intensity)
                } header: {
                    Text("How hard")
                } footer: {
                    Text("Type and intensity decide whether you need carbs during the session or only around it.")
                }

                Section {
                    Text(fuelingPreview.headline).font(.callout)
                    Text(fuelingPreview.carbRationale)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("Fluid")
                        Spacer()
                        Text(Units.perHour(Double(fuelingPreview.fluidOzPerHour)))
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Estimated burn")
                        Spacer()
                        Text("\(fuelingPreview.burnCalories) cal")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    SectionHeader(icon: "bolt.fill", title: "Fuel for this", tint: Theme.foodTint)
                }

                Section("Notes") {
                    TextField("The session, in your own words", text: $details, axis: .vertical)
                        .lineLimit(2...6)
                        .focused($focused)
                }

                if let editing {
                    Section {} footer: {
                        Text(editing.origin == .trainingPeaks
                             ? "Changes this workout only. New versions from \(editing.sourceName ?? "your calendar") still come in for anything you haven't changed, and you can go back to the calendar's version any time."
                             : editing.origin == .schedule ? "Changes this day only. Your weekly schedule stays as it is."
                             : "Changes this workout only.")
                    }
                }
            }
            .themedForm()
            .navigationTitle(editing == nil ? "Add Session" : "Edit Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(trimmedName.isEmpty).accessibilityIdentifier("workout.save")
                }
            }
            .keyboardDoneButton()
        }
        .themedRoot()
        .onAppear(perform: load)
    }

    private func load() {
        day = date
        guard let editing else { return }
        name = editing.name
        minutes = editing.minutes
        time = Calendar.current.date(from: DateComponents(hour: editing.hour, minute: editing.minute)) ?? time
        category = editing.category
        intensity = editing.intensity
        details = editing.details ?? ""
    }

    private func save() {
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        let notes = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = Calendar.current.startOfDay(for: day)
        let undo = plan.trainingRestore(for: Array(Set([date, to])))
        if let editing {
            plan.edit(editing, on: date, to: WorkoutFacts(date: to, name: trimmedName, minutes: minutes, hour: clock.hour ?? 7, minute: clock.minute ?? 0,
                                                          category: category, intensity: intensity, details: notes.isEmpty ? nil : details,
                                                          tss: editing.tss, miles: editing.distanceMiles))
            plan.buildImportedWorkouts()
        } else {
            plan.plannedWorkouts.append(PlannedWorkout(date: to, name: trimmedName, minutes: minutes, hour: clock.hour ?? 7, minute: clock.minute ?? 0,
                                                       category: category, intensity: intensity, details: notes.isEmpty ? nil : details))
        }
        try? context.save()
        Haptics.success()
        onSaved(trimmedName, undo)
        dismiss()
    }
}

/// Correct a workout that's been done: when, how long, how hard.
struct EditLoggedWorkoutView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let day: DayLog
    let log: WorkoutLog
    /// The plan names a planned one.
    let canRename: Bool

    @State private var name = ""
    @State private var minutes = 30
    @State private var time = Date()
    @State private var category: WorkoutCategory = .cardio
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var note = ""

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    if canRename { TextField("Name", text: $name).accessibilityIdentifier("workout.name") }
                    DatePicker("Started", selection: $time, displayedComponents: .hourAndMinute)
                    Stepper("Length: \(minutes) min", value: $minutes, in: 1...720).accessibilityIdentifier("workout.length")
                    Picker("Type", selection: $category) {
                        ForEach(WorkoutCategory.allCases) { Label($0.label, icon: $0.icon).tag($0) }
                    }
                } footer: {
                    if log.recorded != nil { Text("The calories, distance, and heart rate your watch recorded stay as they are.") }
                }
                Section("How hard") { IntensityRows(intensity: $intensity) }
                Section("Notes") { TextField("How it went", text: $note, axis: .vertical).lineLimit(2...6) }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(canRename ? "Edit Workout" : log.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).accessibilityIdentifier("workout.save")
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .themedRoot()
        .onAppear {
            name = log.name
            minutes = max(1, log.minutes)
            time = Calendar.current.date(byAdding: .minute, value: log.minutesOfDay, to: Calendar.current.startOfDay(for: day.date)) ?? time
            category = log.category
            intensity = log.intensity
            note = log.effortNote ?? ""
        }
    }

    private func save() {
        let start = Calendar.current.startOfDay(for: day.date)
        let was = start.addingTimeInterval(TimeInterval(log.minutesOfDay * 60)), length = log.minutes
        let clock = Calendar.current.dateComponents([.hour, .minute], from: time)
        log.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        log.minutes = minutes
        (log.startHour, log.startMinute) = (clock.hour, clock.minute)
        log.category = category
        log.intensity = intensity
        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
        log.effortNote = clean.isEmpty ? nil : String(clean.prefix(500))
        try? context.save()
        WidgetSnapshot.refreshTotals(from: day)
        Haptics.success()
        // Steady's own copy in Health follows.
        if log.healthKitID == nil {
            let date = day.date
            Task {
                await HealthKitService.shared.removeOwnWorkouts(from: was, minutes: length)
                await HealthKitService.shared.saveWorkout(log, on: date)
            }
        }
        dismiss()
    }
}
