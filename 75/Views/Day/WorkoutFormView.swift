
import SwiftUI

/// Log any workout — scheduled or not, as many per day as you like.
///
/// This is also where progressive overload lives. Picking a workout (or
/// opening this on a day one is scheduled) pre-fills every exercise with
/// what to do *today*: the saved targets, bumped up wherever last session
/// hit them all. Edit the numbers to what you actually did; on Log, if they
/// differ from the saved workout, you're offered to save them back to it so
/// next time starts from here.
struct WorkoutFormView: View {
    @Environment(\.dismiss) private var dismiss
    var day: DayLog
    var plan: Plan
    /// Open with this workout loaded, rather than whatever's scheduled.
    var startWith: WorkoutPreset? = nil

    @State private var selectedPreset: WorkoutPreset?
    @State private var name: String = ""
    @State private var minutes: Int = 45
    @State private var outdoor: Bool = false
    @State private var category: WorkoutCategory = .strength
    /// How hard it was and when it started. Both feed the fueling math and
    /// put the session in the right place on the day plan — a 6 a.m. session
    /// and a 6 p.m. one are the same workout and a completely different day.
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var startTime: Date = Date()

    @State private var entries: [ExerciseEntry] = []
    @State private var showExercisePicker = false
    @State private var showPresetPicker = false
    /// Asked on Log when today's numbers differ from the saved workout.
    @State private var confirmSaveToPreset = false
    /// Only the first appearance pre-loads today's scheduled workout.
    @State private var didPreload = false

    /// Which set box has the keyboard — drives the keyboard's Next/Previous.
    enum SetField: Hashable {
        case reps(UUID), weight(UUID)
    }
    @FocusState private var focusedField: SetField?

    /// Every set box in reading order: weight then reps, set by set,
    /// exercise by exercise.
    private var fieldOrder: [SetField] {
        entries.flatMap { $0.sets.flatMap { [SetField.weight($0.id), .reps($0.id)] } }
    }

    private func move(by step: Int) {
        guard let current = focusedField,
              let i = fieldOrder.firstIndex(of: current),
              fieldOrder.indices.contains(i + step) else { return }
        focusedField = fieldOrder[i + step]
    }

    struct SetEntry: Identifiable {
        let id = UUID()
        var reps: Int
        var weight: Double?
        var type: SetType = .normal
    }

    struct ExerciseEntry: Identifiable {
        let id = UUID()
        var name: String
        var sets: [SetEntry]
        /// What the saved workout says for this exercise — nil when it was
        /// added here rather than coming from the preset.
        var target: PresetTarget? = nil
        /// Progressive-overload call from the last session, when it came
        /// from a preset.
        var suggestion: Progression.Suggestion? = nil
        /// The last session of this exercise before today — what the
        /// PREVIOUS column and the hints show.
        var last: Progression.Session? = nil
    }

    struct PresetTarget: Equatable {
        var sets: Int
        var reps: Int
        var weight: Double?
    }

    var body: some View {
        PanelForm {
            if plan.presets.contains(where: { !$0.isRestDay }) {
                Section("Presets") {
                    // A button into the searchable alphabetized picker — the
                    // inline Picker menu became a giant unusable list once
                    // the workout collection grew.
                    Button {
                        showPresetPicker = true
                    } label: {
                        HStack {
                            Label(selectedPreset?.name ?? "Choose a Workout",
                                  systemImage: selectedPreset?.category.icon ?? "list.bullet")
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if selectedPreset != nil {
                        Button("Clear preset", role: .destructive) {
                            selectedPreset = nil
                        }
                    }
                }
            }
            Section("Workout") {
                TextField("Name (e.g., Upper body, Run)", text: $name)
                Picker("Type", selection: $category) {
                    ForEach(WorkoutCategory.allCases) { c in
                        Label(c.label, systemImage: c.icon).tag(c)
                    }
                }
                Stepper("Minutes: \(minutes)", value: $minutes, in: 5...600, step: 5)
                DatePicker("Started at", selection: $startTime, displayedComponents: .hourAndMinute)
                Toggle("Outdoors", isOn: $outdoor)
            }

            if let preset = selectedPreset, preset.isImported, let notes = preset.notes, !notes.isEmpty {
                Section("Coach's notes") { Text(notes).font(.footnote) }
            }

            Section {
                Picker("Intensity", selection: $intensity) {
                    ForEach(WorkoutIntensity.allCases) { level in
                        Text(level.label).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                Text(intensity.cue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } header: {
                Text("How hard")
            } footer: {
                Text("Drives the calorie estimate and the fueling around it — carbs, fluid, and sodium all scale with effort, not just with time.")
            }

            ForEach($entries) { $entry in
                Section {
                    if let last = entry.last {
                        Text("Last time: \(SetSlots.summary(last))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    // Column labels once, so each row is just the boxes.
                    HStack(spacing: 10) {
                        Text("SET").frame(width: 34)
                        Text("PREVIOUS").frame(width: 76, alignment: .leading)
                        Text("LB").frame(maxWidth: .infinity)
                        Text("REPS").frame(maxWidth: .infinity)
                    }
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
                    let types = entry.sets.map(\.type)
                    let labels = SetSlots.labels(types)
                    let lastSets = entry.last?.sets ?? []
                    ForEach(Array($entry.sets.enumerated()), id: \.element.id) { index, $set in
                        let prev = SetSlots.previous(for: types, at: index, in: lastSets)
                        HStack(spacing: 10) {
                            setBadge(labels[index], type: $set.type) {
                                let id = set.id
                                withAnimation { entry.sets.removeAll { $0.id == id } }
                            }
                            Button {
                                guard let prev else { return }
                                set.weight = prev.weight
                                set.reps = prev.reps
                            } label: {
                                Text(prev.map(SetSlots.describe) ?? "—")
                                    .font(.footnote.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .frame(width: 76, alignment: .leading)
                            }
                            .buttonStyle(.borderless)
                            .disabled(prev == nil)
                            .accessibilityLabel(prev.map { "Copy last time: \(SetSlots.describe($0))" } ?? "No previous set")
                            NumberBox(value: $set.weight,
                                      placeholder: prev.flatMap { ($0.weight ?? 0) > 0 ? NumberBoxText.format($0.weight) : nil } ?? "BW",
                                      focus: $focusedField, field: .weight(set.id))
                            NumberBox(int: $set.reps,
                                      placeholder: prev.map { "\($0.reps)" } ?? "Reps",
                                      focus: $focusedField, field: .reps(set.id))
                        }
                        .padding(.vertical, 2)
                    }
                    .onDelete { idx in entry.sets.remove(atOffsets: idx) }
                    HStack {
                        Button {
                            let last = entry.sets.last { $0.type.isWorking } ?? entry.sets.last
                            entry.sets.append(SetEntry(reps: last?.reps ?? 10, weight: last?.weight))
                        } label: {
                            Label("Add Set", systemImage: "plus")
                        }
                        .buttonStyle(.borderless)
                        Spacer()
                        Button(role: .destructive) {
                            entries.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    HStack {
                        Text(entry.name)
                        Spacer()
                        if let s = entry.suggestion { badge(s.verdict) }
                    }
                } footer: {
                    if let s = entry.suggestion, s.verdict != .noHistory {
                        Text(s.note)
                    }
                }
            }

            Section {
                Button {
                    showExercisePicker = true
                } label: {
                    Label("Add Exercise", systemImage: "plus.circle.fill")
                }
            } footer: {
                entries.isEmpty
                    ? Text("Optional: add exercises to log sets, reps, and weight.")
                    : Text("Tap a set's badge to mark it warm-up, drop set or to failure, or to remove it. Tap PREVIOUS to copy last time's numbers. Leave weight empty for bodyweight.")
            }

            if let preset = selectedPreset, !presetChanges(for: preset).isEmpty {
                Section {
                    ForEach(presetChanges(for: preset), id: \.self) { line in
                        Text(line).font(.caption.monospacedDigit())
                    }
                } header: {
                    Text("Changes from \(preset.name)")
                } footer: {
                    Text("When you log, you can save these as \(preset.name)'s new targets so next time starts here.")
                }
            }

            Button("Log Workout") {
                if let preset = selectedPreset, !presetChanges(for: preset).isEmpty {
                    confirmSaveToPreset = true
                } else {
                    logWorkout()
                }
            }
                .buttonStyle(.borderedProminent)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .themedForm()
        .toolbar {
            // Replaces the shared Done-only bar here: number pads have no
            // return key, so this is the only way to step through the sets.
            ToolbarItemGroup(placement: .keyboard) {
                if let current = focusedField, let i = fieldOrder.firstIndex(of: current) {
                    Button { move(by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(i == 0)
                        .accessibilityLabel("Previous field")
                    Button { move(by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(i == fieldOrder.count - 1)
                        .accessibilityLabel("Next field")
                }
                Spacer()
                if let current = focusedField, let i = fieldOrder.firstIndex(of: current),
                   i < fieldOrder.count - 1 {
                    Button("Next") { move(by: 1) }
                        .fontWeight(.semibold)
                }
                Button("Done") {
                    focusedField = nil
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
        .navigationTitle("Add Workout")
        .sheet(isPresented: $showExercisePicker) {
            ExercisePickerView(plan: plan) { exercise in
                let last = Progression.lastSession(of: exercise.name, in: plan, before: day.date)
                entries.append(ExerciseEntry(name: exercise.name,
                                             sets: Self.freshSets(after: last),
                                             last: last))
            }
            .themedRoot()
        }
        .sheet(isPresented: $showPresetPicker) {
            PresetPickerSheet(plan: plan) { p in applyPreset(p) }
        }
        .confirmationDialog("Save to \(selectedPreset?.name ?? "workout")?",
                            isPresented: $confirmSaveToPreset, titleVisibility: .visible) {
            if let preset = selectedPreset {
                Button("Log & Update \(preset.name)") {
                    saveTargets(to: preset)
                    logWorkout()
                }
            }
            Button("Just Log It") { logWorkout() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Today's numbers differ from the saved workout. Update it so next time pre-fills from what you did today?")
        }
        .onAppear(perform: preloadScheduled)
    }

    // MARK: Presets + progressive overload

    /// On a day a built workout is scheduled and not yet done, open with it
    /// already loaded — the common case is "log today's Push Day".
    private func preloadScheduled() {
        guard !didPreload else { return }
        didPreload = true
        guard selectedPreset == nil, entries.isEmpty, name.isEmpty else { return }
        if let startWith {
            let session = plan.sessions(on: day.date).first {
                !$0.completed && plan.preset(named: $0.name) === startWith
            }
            load(startWith, for: session)
            return
        }
        let done = Set(day.workouts.map { $0.name.lowercased() })
        for session in plan.sessions(on: day.date) where !session.completed {
            let key = session.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !done.contains(key), let preset = plan.preset(named: session.name) else { continue }
            load(preset, for: session)
            return
        }
    }

    /// A workout, sized to the session it's being logged for: today's easy
    /// run may be longer than the last one that shared its name.
    private func load(_ preset: WorkoutPreset, for session: TrainingSession?) {
        applyPreset(preset)
        if let session {
            minutes = session.minutes
            intensity = session.intensity
        }
    }

    /// Load a workout with today's targets: the saved ones, stepped up
    /// wherever the last session earned it.
    private func applyPreset(_ p: WorkoutPreset) {
        selectedPreset = p
        name = p.name
        minutes = p.defaultMinutes
        outdoor = p.outdoor
        category = p.category
        // Mobility work isn't a moderate effort by any reading of it.
        if p.category == .mobility { intensity = .easy }
        entries = p.orderedExercises.map { ex in
            let last = Progression.lastSession(of: ex.name, in: plan, before: day.date)
            let s = Progression.suggest(for: ex, in: plan, before: day.date)
            let ready = s.verdict == .ready
            let reps = ready ? s.reps : ex.reps
            let weight = ready ? s.weight : ex.weightLbs
            let working = (0..<max(1, ex.sets)).map { _ in SetEntry(reps: reps, weight: weight) }
            return ExerciseEntry(name: ex.name,
                                 sets: Self.carriedWarmups(from: last) + working,
                                 target: PresetTarget(sets: ex.sets, reps: ex.reps, weight: ex.weightLbs),
                                 suggestion: s,
                                 last: last)
        }
    }

    /// Last session's warm-ups, ready to do again ahead of today's working
    /// sets — the presets only know working sets.
    static func carriedWarmups(from last: Progression.Session?) -> [SetEntry] {
        (last?.sets ?? []).filter { $0.type == .warmup }
            .map { SetEntry(reps: $0.reps, weight: $0.weight, type: .warmup) }
    }

    /// Sets for an exercise added by hand: last session's shape, left
    /// empty so its numbers show as hints — or 3 × 10 the first time.
    static func freshSets(after last: Progression.Session?) -> [SetEntry] {
        guard let last, !last.sets.isEmpty else {
            return (0..<3).map { _ in SetEntry(reps: 10, weight: nil) }
        }
        return last.sets.map { SetEntry(reps: 0, weight: nil, type: $0.type) }
    }

    /// What today's working sets say the target is: the heaviest weight
    /// used, the reps of the first set at it, and how many sets were done.
    /// Warm-ups and drop sets don't count.
    static func performedTarget(_ sets: [SetEntry]) -> PresetTarget? {
        let done = sets.filter { $0.reps > 0 && $0.type.isWorking }
        guard let first = done.first else { return nil }
        let top = done.compactMap(\.weight).filter { $0 > 0 }.max()
        let topSet = done.first { ($0.weight ?? 0) == (top ?? 0) } ?? first
        return PresetTarget(sets: done.count, reps: topSet.reps, weight: top)
    }

    private static func describe(_ t: PresetTarget) -> String {
        var text = "\(t.sets)×\(t.reps)"
        if let w = t.weight, w > 0 { text += " @ \(w.formatted()) lb" }
        return text
    }

    /// One line per exercise whose numbers differ from the saved workout.
    private func presetChanges(for preset: WorkoutPreset) -> [String] {
        entries.compactMap { entry in
            guard let now = Self.performedTarget(entry.sets) else { return nil }
            guard let was = entry.target else { return "\(entry.name): new · \(Self.describe(now))" }
            let normalized = PresetTarget(sets: was.sets, reps: was.reps,
                                          weight: (was.weight ?? 0) > 0 ? was.weight : nil)
            guard now != normalized else { return nil }
            return "\(entry.name): \(Self.describe(was)) → \(Self.describe(now))"
        }
    }

    /// Write today's numbers back to the saved workout. Exercises added here
    /// join it; ones skipped today stay in it untouched.
    private func saveTargets(to preset: WorkoutPreset) {
        var nextIndex = (preset.exercises.map(\.orderIndex).max() ?? -1) + 1
        for entry in entries {
            guard let now = Self.performedTarget(entry.sets) else { continue }
            if let ex = preset.exercises.first(where: {
                $0.name.caseInsensitiveCompare(entry.name) == .orderedSame
            }) {
                ex.sets = now.sets
                ex.reps = now.reps
                ex.weightLbs = now.weight
                // Keep a rep range honest if today went outside it.
                if let lo = ex.repRangeLow, now.reps < lo { ex.repRangeLow = now.reps }
                if let hi = ex.repRangeHigh, now.reps > hi { ex.repRangeHigh = now.reps }
            } else {
                preset.exercises.append(PresetExercise(name: entry.name, orderIndex: nextIndex,
                                                       sets: now.sets, reps: now.reps,
                                                       weightLbs: now.weight))
                nextIndex += 1
            }
        }
    }

    /// The set's badge: its number or letter, and a menu to change its type
    /// or remove it.
    private func setBadge(_ label: String, type: Binding<SetType>,
                          remove: @escaping () -> Void) -> some View {
        let tint: Color = switch type.wrappedValue {
        case .normal: Theme.accent
        case .warmup: .orange
        case .drop: .purple
        case .failure: .red
        }
        return Menu {
            Picker("Set type", selection: type) {
                ForEach(SetType.allCases) { t in
                    Text(t.letter.map { "\(t.label) (\($0))" } ?? t.label).tag(t)
                }
            }
            Divider()
            Button(role: .destructive, action: remove) {
                Label("Remove Set", systemImage: "trash")
            }
        } label: {
            Text(label)
                .font(.subheadline.bold().monospacedDigit())
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.18)))
                .foregroundStyle(tint)
        }
        .frame(width: 34)
        .accessibilityLabel("Set \(label), \(type.wrappedValue.label). Change type or remove.")
    }

    private func badge(_ verdict: Progression.Verdict) -> some View {
        let (text, tint): (String, Color) = switch verdict {
        case .ready: ("Level up", Theme.accent)
        case .notYet: ("Hold", Theme.warn)
        case .noHistory: ("First time", Theme.textDim)
        }
        return Text(text)
            .font(.caption2.bold())
            .textCase(nil)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.18)))
            .foregroundStyle(tint)
    }

    private func logWorkout() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let comps = Calendar.current.dateComponents([.hour, .minute], from: startTime)
        let log = WorkoutLog(name: trimmed, minutes: minutes, outdoor: outdoor,
                             category: category, intensity: intensity,
                             startHour: comps.hour, startMinute: comps.minute)
        for entry in entries {
            for (index, set) in entry.sets.enumerated() where set.reps > 0 {
                log.sets.append(SetLog(exerciseName: entry.name, setIndex: index,
                                       reps: set.reps, weightLbs: set.weight, type: set.type))
            }
        }
        day.workouts.append(log)
        try? day.modelContext?.save()
        WidgetSnapshot.refreshTotals(from: day)
        let date = day.date
        Task { await HealthKitService.shared.saveWorkout(log, on: date) }
        UndoCenter.shared.add(.workout, name: trimmed) { [plan, day] in
            withAnimation { plan.removeWorkout(log, from: day) }
            try? plan.modelContext?.save()
            WidgetSnapshot.refreshTotals(from: day)
        }
        dismiss()
    }
}
