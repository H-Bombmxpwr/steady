
import SwiftUI
import SwiftData

/// Workouts tab: build workouts (with exercises from the bundled database),
/// then put them on the weekly schedule — in that order.
struct WorkoutsView: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [UserProfile]
    var plan: Plan
    /// A workout opened from another screen, pushed as the tab appears.
    @State private var opened: OpenedWorkout?

    init(plan: Plan, open: OpenedWorkout? = nil) {
        self.plan = plan
        _opened = State(initialValue: open)
    }

    private enum Sheet: String, Identifiable { case workout, schedule; var id: String { rawValue } }
    @State private var sheet: Sheet?
    @State private var today = Calendar.current.startOfDay(for: Date())

    // Calendar sync feedback

    /// The week ahead, and the on-demand calculator.
    private var fueling: some View {
        Section {
            NavigationLink {
                WeekFuelView(plan: plan)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Week's Fuel")
                        Text("Day-by-day nutrition for the next 7 days of training")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "calendar.badge.clock").foregroundStyle(Theme.foodTint)
                }
            }
            .disabled(plan.schedule.isEmpty && !plan.usesDatedPlan)
            NavigationLink {
                FuelCalculatorView(plan: plan)
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Fuel Calculator")
                        Text("Carbs/hr, fluids, and recovery for any session")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(icon: "bolt.fill").foregroundStyle(Theme.foodTint)
                }
            }
        } footer: {
            if plan.schedule.isEmpty, !plan.usesDatedPlan {
                Text("Schedule a workout above and Week's Fuel maps the next seven days of eating around your training.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                todaySection

                Section {
                    // The full list lives one tap in, alphabetized and
                    // searchable, so a growing collection never clogs this page.
                    NavigationLink {
                        WorkoutLibraryView(plan: plan)
                    } label: {
                        libraryRow("All Workouts", "\(plan.presets.count) built · search, edit, delete",
                                   "list.bullet.rectangle.fill", Theme.accent)
                    }
                    NavigationLink {
                        TemplatesView(plan: plan)
                    } label: {
                        libraryRow("Start from a Template", "Ready-made programs to add", "square.stack.3d.up.fill", Theme.weightTint)
                    }
                    NavigationLink {
                        LiftsView(plan: plan)
                    } label: {
                        libraryRow("Lifts", "1RM, top set, and volume charts", "chart.line.uptrend.xyaxis", Theme.workoutTint)
                    }
                    .accessibilityIdentifier("workouts.lifts")
                } header: {
                    Text("Library")
                }

                // --- 2. Weekly schedule
                Section {
                    if plan.schedule.isEmpty, !plan.usesDatedPlan {
                        Text("Nothing scheduled yet. Put a workout on a day and it repeats every week.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(plan.schedule.sorted(by: { ($0.weekday, $0.hour) < ($1.weekday, $1.hour) })) { entry in
                        HStack {
                            VStack(alignment: .leading) {
                                Text("\(entry.weekdayName) — \(entry.name)")
                                Text(entry.isRest ? "No training"
                                                  : "\(entry.minutes) min · \(entry.intensity.label) at \(entry.timeString)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: deleteScheduleEntries)
                    Button { sheet = .schedule } label: { Label("Add to Schedule", systemImage: "calendar.badge.plus") }
                } header: {
                    Text("Every Week")
                } footer: {
                    Text("Workouts count toward your daily goals only on scheduled days. Swipe a row left to take it off the week.")
                }

                if let profile = profiles.first, plan.showsFueling(profile) { fueling }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("Workouts")
            .navigationDestination(item: $opened) { request in
                WorkoutDetailView(plan: plan, preset: request.preset, logDate: request.date)
            }
            .onAppear {
                if !plan.presets.contains(where: \.isRestDay) {
                    plan.ensureRestDayPreset()
                    try? context.save()
                }
            }
            .onAppear { today = Calendar.current.startOfDay(for: Date()) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { sheet = .workout } label: { Label("New Workout", icon: "dumbbell") }
                        Button { sheet = .schedule } label: { Label("Add to Schedule", systemImage: "calendar.badge.plus") }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add")
                    .accessibilityIdentifier("workouts.add")
                }
            }
            .sheet(item: $sheet) { which in
                NavigationStack {
                    switch which {
                    case .workout:
                        NewWorkoutSheet(plan: plan) { opened = OpenedWorkout(preset: $0, date: today) }
                    case .schedule: ScheduleWorkoutSheet(plan: plan)
                    }
                }
                .themedRoot()
            }
        }
    }

    /// What to do now, before anything about managing workouts.
    @ViewBuilder
    private var todaySection: some View {
        let sessions = plan.sessions(on: today)
        Section {
            ForEach(sessions) { session in
                Button {
                    guard let preset = plan.presetToOpen(for: session) else { return }
                    try? context.save()
                    opened = OpenedWorkout(preset: preset, date: today)
                } label: {
                    HStack(spacing: 12) {
                        SectionIcon(systemImage: session.category.icon, size: 38, tint: Theme.workoutTint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.name).font(.headline).foregroundStyle(Color.primary)
                            Text("\(session.minutes) min · \(session.intensity.label) · \(session.timeString)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if session.completed {
                            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.accent)
                                .accessibilityLabel("Done")
                        } else {
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.origin == .logged && plan.preset(named: session.name) == nil)
            }
            if sessions.isEmpty {
                Label("Nothing scheduled today", icon: "moon.zzz.fill").foregroundStyle(.secondary)
            }
            NavigationLink {
                WorkoutFormView(day: ensureDay(plan: plan, date: today), plan: plan)
            } label: {
                Label(sessions.isEmpty ? "Log a Workout" : "Log Something Else", systemImage: "plus.circle.fill")
                    .foregroundStyle(Theme.accent)
            }
        } header: {
            Text("Today")
        }
    }

    private func libraryRow(_ title: String, _ detail: String, _ icon: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            SectionIcon(systemImage: icon, size: 32, tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func deleteScheduleEntries(_ idx: IndexSet) {
        let sorted = plan.schedule.sorted(by: { ($0.weekday, $0.hour) < ($1.weekday, $1.hour) })
        let entries = idx.map { sorted[$0] }
        plan.removeScheduleEntries(entries)
        try? context.save()
        NotificationManager.rescheduleAll(plan: plan)
    }
}

// MARK: - Adding

/// Name it, then straight into it to add exercises.
private struct NewWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    let onCreate: (WorkoutPreset) -> Void
    @State private var name = ""
    @State private var minutes = 45
    @State private var outdoor = false
    @State private var category: WorkoutCategory = .strength
    @FocusState private var focused: Bool

    var body: some View {
        PanelForm {
            TextField("Name (e.g., Chest Day)", text: $name).focused($focused)
            Picker("Type", selection: $category) {
                ForEach(WorkoutCategory.allCases) { c in Label(c.label, icon: c.icon).tag(c) }
            }
            Stepper("Minutes: \(minutes)", value: $minutes, in: 5...180, step: 5)
            Toggle("Outdoors", isOn: $outdoor)
        }
        .themedForm()
        .navigationTitle("New Workout")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    let preset = WorkoutPreset(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                               defaultMinutes: minutes, outdoor: outdoor, category: category)
                    plan.presets.append(preset)
                    try? context.save()
                    dismiss()
                    onCreate(preset)
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { focused = true }
    }
}

/// Put a workout on a weekday every week, or on one date.
private struct ScheduleWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: Plan
    @State private var scheduleSource = ""   // preset name, or "" = custom
    @State private var weekly = true
    @State private var newDate = Date()
    @State private var newWeekday = Calendar.current.component(.weekday, from: Date())
    @State private var newName = ""
    @State private var newMinutes = 45
    @State private var newTime = Calendar.current.date(from: DateComponents(hour: 7, minute: 0))!
    @State private var newCategory: WorkoutCategory = .cardio
    @State private var newIntensity: WorkoutIntensity = .moderate
    @State private var showSchedulePicker = false

    var body: some View {
        PanelForm {
            Section {
                Button {
                    showSchedulePicker = true
                } label: {
                    HStack {
                        Text("Workout").foregroundStyle(.primary)
                        Spacer()
                        Text(scheduleSource.isEmpty ? "Custom…" : scheduleSource)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !scheduleSource.isEmpty {
                    Button("Use a custom name instead") { scheduleSource = "" }
                        .font(.footnote)
                }
                if scheduleSource.isEmpty {
                    TextField("Workout (e.g., Upper body, Run)", text: $newName)
                    Stepper("Minutes: \(newMinutes)", value: $newMinutes, in: 5...300, step: 5)
                    Picker("Type", selection: $newCategory) {
                        ForEach(WorkoutCategory.allCases) { c in
                            Label(c.label, icon: c.icon).tag(c)
                        }
                    }
                }
            }
            Section("When") {
                ChoiceRows(selection: $weekly, options: [
                    .init(value: true, label: "Every week"),
                    .init(value: false, label: "Just one day")
                ])
                if weekly {
                    Picker("Day", selection: $newWeekday) {
                        ForEach(1...7, id: \.self) { d in
                            Text(Calendar.current.weekdaySymbols[d - 1]).tag(d)
                        }
                    }
                } else {
                    DatePicker("Date", selection: $newDate, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                        .accessibilityIdentifier("schedule.date")
                }
                DatePicker("Time", selection: $newTime, displayedComponents: .hourAndMinute)
            }
            Section {
                IntensityRows(intensity: $newIntensity)
            } header: {
                Text("How hard")
            } footer: {
                Text("Type and intensity size the fueling plan. Mid-workout carbs matter mostly for cardio and sports over an hour.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Add to Schedule")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") { addToSchedule() }
                    .disabled(scheduleSource.isEmpty && newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear {
            if scheduleSource.isEmpty, let first = plan.presets.first(where: { !$0.isRestDay }) {
                scheduleSource = first.name
            }
        }
        .sheet(isPresented: $showSchedulePicker) {
            PresetPickerSheet(plan: plan, includeRestDay: true) { p in scheduleSource = p.name }
        }
    }

    private func addToSchedule() {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: newTime)
        let preset = plan.presets.first { $0.name == scheduleSource }
        let name = preset?.name ?? newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let minutes = preset?.defaultMinutes ?? newMinutes, category = preset?.category ?? newCategory
        if weekly {
            plan.schedule.append(WorkoutScheduleEntry(
                weekday: newWeekday, name: name, minutes: minutes, hour: comps.hour ?? 7, minute: comps.minute ?? 0,
                category: category, intensity: newIntensity))
        } else if preset?.isRestDay == true {
            plan.makeRestDay(newDate)
        } else {
            plan.addSession(name: name, minutes: minutes, hour: comps.hour ?? 7, minute: comps.minute ?? 0,
                            category: category, intensity: newIntensity, on: newDate, weekly: false)
        }
        try? context.save()
        NotificationManager.rescheduleAll(plan: plan)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Templates

struct TemplatesView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    @State private var added: Set<String> = []

    var body: some View {
        PanelForm {
            ForEach(WorkoutTemplates.programs) { program in
                Section {
                    ForEach(program.workouts) { t in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.name).font(.headline)
                                Text(t.summary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if added.contains(t.name) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Theme.accent)
                            } else {
                                Button("Add") {
                                    WorkoutTemplates.apply(t, to: plan)
                                    try? context.save()
                                    added.insert(t.name)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                } header: {
                    Text(program.name)
                } footer: {
                    Text(program.summary)
                }
            }
        }
        .themedForm()
        .navigationTitle("Templates")
    }
}

// MARK: - Workout (preset) editor

/// A workout to show in the Workouts tab, and the day it's being done.
struct OpenedWorkout: Identifiable, Hashable {
    let id = UUID()
    let preset: WorkoutPreset
    let date: Date
}

extension EnvironmentValues {
    /// Switch to the Workouts tab with a workout open.
    @Entry var openWorkout: (OpenedWorkout) -> Void = { _ in }
}

struct WorkoutDetailView: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    @Bindable var preset: WorkoutPreset
    /// The day Log This Workout logs to.
    var logDate = Date()

    @State private var showExercisePicker = false
    @State private var sending = false
    @State private var scheduleWeekday = 2
    @State private var scheduleTime = Calendar.current.date(from: DateComponents(hour: 7, minute: 0))!
    @State private var scheduledConfirm: String?
    /// The name this workout had on the way in. A weekday slot stores the
    /// name rather than a reference, so a rename has to be carried across to
    /// the schedule or the week keeps advertising a workout that's gone.
    /// Captured once and applied on the way out, so it doesn't chase every
    /// keystroke in the text field.
    @State private var nameOnEntry: String?

    var body: some View {
        PanelForm {
            if preset.isRestDay {
                Section {
                    Label("Put it on your weekly schedule to make that day a rest day.",
                          icon: "bed.double.fill")
                        .font(.footnote)
                }
            } else {
            Section {
                NavigationLink {
                    WorkoutFormView(day: ensureDay(plan: plan, date: logDate), plan: plan, startWith: preset)
                } label: {
                    Label("Log This Workout", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                }
                .accessibilityIdentifier("workout.log")
            }

            if preset.isImported, let notes = preset.notes, !notes.isEmpty {
                Section("Coach's notes") { Text(notes).font(.footnote) }
            }

            Section("Workout") {
                TextField("Name", text: $preset.name)
                Picker("Type", selection: Binding(get: { preset.category }, set: { preset.category = $0 })) {
                    ForEach(WorkoutCategory.allCases) { c in
                        Label(c.label, icon: c.icon).tag(c)
                    }
                }
                Stepper("Default minutes: \(preset.defaultMinutes)",
                        value: $preset.defaultMinutes, in: 5...600, step: 5)
                Toggle("Outdoors", isOn: $preset.outdoor)
            }

            Section {
                let ordered = preset.orderedExercises
                let labels = Superset.labels(ordered.map(\.superset))
                ForEach(Array(ordered.enumerated()), id: \.element.id) { index, ex in
                    NavigationLink {
                        PresetExerciseEditor(plan: plan, exercise: ex, preset: preset)
                    } label: {
                        HStack {
                            if let label = labels[index] { SupersetBadge(label: label) }
                            Text(ex.name).lineLimit(2)
                            Spacer()
                            Text(ex.targetText)
                                .font(.caption.bold())
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .onDelete { idx in
                    let ordered = preset.orderedExercises
                    preset.removeExercises(idx.map { ordered[$0] })
                    preset.setSupersets(Superset.tidy(preset.orderedExercises.map(\.superset)))
                    try? context.save()
                }
                Button {
                    showExercisePicker = true
                } label: {
                    Label("Add Exercise", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("Exercises")
            } footer: {
                Text(preset.exercises.isEmpty
                     ? "Search 870+ exercises by name or muscle. Sets, reps, and weight become the pre-fill when you log this workout."
                     : "Tap an exercise for targets, instructions, and your progress history. Log Workout pre-fills these, and can save today's numbers back here.")
            }

            }   // end non-rest sections

            Section {
                Picker("Day", selection: $scheduleWeekday) {
                    ForEach(1...7, id: \.self) { d in
                        Text(Calendar.current.weekdaySymbols[d - 1]).tag(d)
                    }
                }
                DatePicker("Time", selection: $scheduleTime, displayedComponents: .hourAndMinute)
                Button {
                    let comps = Calendar.current.dateComponents([.hour, .minute], from: scheduleTime)
                    plan.schedule.append(WorkoutScheduleEntry(
                        weekday: scheduleWeekday,
                        name: preset.name,
                        minutes: preset.defaultMinutes,
                        hour: comps.hour ?? 7,
                        minute: comps.minute ?? 0))
                    try? context.save()
                    NotificationManager.rescheduleAll(plan: plan)
                    scheduledConfirm = "Added to \(Calendar.current.weekdaySymbols[scheduleWeekday - 1])s."
                } label: {
                    Label("Add to Weekly Schedule", systemImage: "calendar.badge.plus")
                }
                if let msg = scheduledConfirm {
                    Text(msg).font(.footnote).foregroundStyle(Theme.accent)
                }
            } header: {
                Text("Schedule")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle(preset.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !preset.isRestDay, SocialService.shared.enabled, !SocialService.shared.friends.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { sending = true } label: { Image(systemName: "paperplane") }
                        .accessibilityLabel("Send to a friend")
                        .accessibilityIdentifier("workout.send")
                }
            }
        }
        .sheet(isPresented: $sending) {
            NavigationStack { SendWorkoutView(preset: preset) }.themedRoot()
        }
        .sheet(isPresented: $showExercisePicker) {
            ExercisePickerView(plan: plan) { exercise in
                let next = (preset.exercises.map(\.orderIndex).max() ?? -1) + 1
                preset.exercises.append(PresetExercise(name: exercise.name, orderIndex: next))
                try? context.save()
            }
            .themedRoot()
        }
        .onAppear { if nameOnEntry == nil { nameOnEntry = preset.name } }
        .onDisappear {
            let renamed = nameOnEntry.map { $0 != preset.name } ?? false
            if let old = nameOnEntry, renamed {
                plan.renameScheduleEntries(from: old, to: preset.name)
                nameOnEntry = preset.name
            }
            try? context.save()
            // Only when the name actually moved — the reminder text quotes it.
            if renamed { NotificationManager.rescheduleAll(plan: plan) }
        }
    }
}

// MARK: - Exercise picker (bundled database)

struct ExercisePickerView: View {
    @Environment(\.dismiss) private var dismiss
    var plan: Plan
    let onPick: (Exercise) -> Void

    @State private var query = ""
    @State private var muscle: String?
    @State private var building = false

    private var results: [Exercise] {
        ExerciseDatabase.shared.search(query, muscle: muscle)
    }

    /// Exercises this person built, filtered the same way as the database.
    private var custom: [Exercise] {
        let tokens = query.lowercased().split(separator: " ").map(String.init)
        return plan.customExercises
            .map(\.asExercise)
            .filter { ex in muscle.map { ex.m.contains($0) } ?? true }
            .filter { ex in tokens.allSatisfy { ex.name.lowercased().contains($0) } }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            PanelList {
                // Not in the database? Build it — always one tap away, and
                // the obvious next step when a search comes up empty.
                Section {
                    Button {
                        building = true
                    } label: {
                        Label(query.trimmingCharacters(in: .whitespaces).isEmpty
                              ? "Build your own exercise"
                              : "Create “\(query.trimmingCharacters(in: .whitespaces))”",
                              systemImage: "plus.square.dashed")
                    }
                    .accessibilityIdentifier("exercise.create")
                } footer: {
                    if results.isEmpty && custom.isEmpty && !query.isEmpty {
                        Text("No matches in the 870+ exercise database. You can add your own.")
                    }
                }
                if !custom.isEmpty {
                    Section("Your Exercises") {
                        ForEach(custom) { ex in
                            Button {
                                onPick(ex)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ex.name).foregroundStyle(.primary).lineLimit(2)
                                    Text(ex.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                ForEach(results) { ex in
                    Button {
                        onPick(ex)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(ex.name).foregroundStyle(.primary).lineLimit(2)
                            Text(ex.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .themedForm()
            .navigationTitle("Add Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $building) {
                CustomExerciseFormView(plan: plan, initialName: query.trimmingCharacters(in: .whitespaces)) { ex in
                    onPick(ex)
                    dismiss()
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search exercises (e.g. squat)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("All muscles") { muscle = nil }
                        ForEach(ExerciseDatabase.shared.muscleGroups, id: \.self) { m in
                            Button(m.capitalized) { muscle = m }
                        }
                    } label: {
                        Label(muscle?.capitalized ?? "Muscle",
                              systemImage: "line.3.horizontal.decrease.circle")
                    }
                }
            }
        }
    }
}

// MARK: - Per-exercise targets, instructions, history

struct PresetExerciseEditor: View {
    @Environment(\.modelContext) private var context
    var plan: Plan
    @Bindable var exercise: PresetExercise

    /// The workout it's in.
    var preset: WorkoutPreset? = nil

    private var dbEntry: Exercise? { plan.exercise(named: exercise.name) }
    private var custom: CustomExercise? { plan.customExercise(named: exercise.name) }

    var body: some View {
        PanelForm {
            Section {
                Stepper("Sets: \(exercise.sets)", value: $exercise.sets, in: 1...12)
                Toggle("Rep range", isOn: Binding(
                    get: { exercise.repRange != nil },
                    set: { on in
                        if on {
                            exercise.repRangeLow = max(1, exercise.reps - 2)
                            exercise.repRangeHigh = exercise.reps + 2
                        } else {
                            exercise.repRangeLow = nil
                            exercise.repRangeHigh = nil
                        }
                    }
                ))
                if let range = exercise.repRange {
                    Stepper("Bottom of range: \(range.lowerBound)", value: Binding(
                        get: { range.lowerBound },
                        set: { lo in
                            exercise.repRangeLow = lo
                            exercise.reps = max(exercise.reps, lo)
                        }
                    ), in: 1...range.upperBound)
                    Stepper("Top of range: \(range.upperBound)", value: Binding(
                        get: { range.upperBound },
                        set: { hi in
                            exercise.repRangeHigh = hi
                            exercise.reps = min(exercise.reps, hi)
                        }
                    ), in: range.lowerBound...50)
                    Stepper("Current target: \(exercise.reps) reps", value: $exercise.reps, in: range)
                    Toggle("At the top: drop to the bottom & add weight", isOn: $exercise.dropToBottomOnIncrease)
                } else {
                    Stepper("Reps: \(exercise.reps)", value: $exercise.reps, in: 1...50)
                }
                HStack {
                    Text("Weight")
                    Spacer()
                    StandaloneNumberBox(value: $exercise.weightLbs.inLiftUnits, placeholder: "Bodyweight")
                        .frame(width: 130)
                    Text(Units.weightUnit).foregroundStyle(.secondary)
                }
            } header: {
                Text("Targets")
            } footer: {
                if let range = exercise.repRange {
                    Text(exercise.dropToBottomOnIncrease
                         ? "Add reps each session until every set hits \(range.upperBound), then add weight and start back at \(range.lowerBound)."
                         : "Add reps each session until every set hits \(range.upperBound), then add weight and keep the reps.")
                }
            }

            Section {
                Picker("Rest after a set", selection: $exercise.restSeconds) {
                    Text("Usual (\(RestBar.clock(TimeInterval(RestTimer.usualSeconds))))").tag(Int?.none)
                    ForEach(RestTimer.choices, id: \.self) { Text(RestBar.clock(TimeInterval($0))).tag(Int?.some($0)) }
                }
                if let preset, let index = preset.orderedExercises.firstIndex(where: { $0 === exercise }) {
                    let ids = preset.orderedExercises.map(\.superset)
                    if index + 1 < ids.count, ids[index] == nil || ids[index] != ids[index + 1] {
                        Button("Superset with \(preset.orderedExercises[index + 1].name)", systemImage: "link") {
                            preset.setSupersets(Superset.link(ids, at: index))
                        }
                        .accessibilityIdentifier("exercise.superset")
                    }
                    if ids[index] != nil {
                        Button("Take out of superset", systemImage: "minus.circle") { preset.setSupersets(Superset.unlink(ids, at: index)) }
                    }
                }
            } header: {
                Text("Between sets")
            } footer: {
                Text("Exercises in a superset are done back to back, and the rest comes after the last of them.")
            }

            ProgressionSection(plan: plan, exercise: exercise)

            ExerciseHistorySection(plan: plan, exerciseName: exercise.name)

            if let db = dbEntry {
                Section {
                    if let photo = custom?.photo, let image = UIImage(data: photo) {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel("Photo of \(db.name)")
                    } else {
                        ExercisePhotosView(exercise: db)
                    }
                    ForEach(Array(db.i.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(i + 1).").bold().foregroundStyle(Theme.accent)
                            Text(step)
                        }
                        .font(.footnote)
                    }
                    if let custom {
                        NavigationLink {
                            CustomExerciseFormView(plan: plan, existing: custom)
                        } label: {
                            Label("Edit exercise", systemImage: "pencil")
                        }
                    }
                } header: {
                    Text(db.muscles.isEmpty ? "How To" : "How To — \(db.muscles)")
                }
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { try? context.save() }
    }
}

extension WorkoutPreset {
    /// One ID (or nil) for each exercise, in order.
    func setSupersets(_ ids: [String?]) {
        for (exercise, id) in zip(orderedExercises, ids) where exercise.superset != id { exercise.superset = id }
    }
}

/// "A1" beside an exercise that's part of a superset.
struct SupersetBadge: View {
    let label: String
    var body: some View {
        Text(label)
            .font(.caption2.bold().monospacedDigit())
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Capsule().fill(Theme.accent2.opacity(0.2)))
            .foregroundStyle(Theme.accent2)
            .accessibilityLabel("Superset \(label)")
    }
}
