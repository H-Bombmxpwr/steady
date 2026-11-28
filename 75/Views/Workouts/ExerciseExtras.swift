import PhotosUI
import SwiftData
import SwiftUI

// MARK: - Exercise photos

/// Downloads an exercise photo once and keeps it in Caches, so the How To
/// works offline after the first look.
enum ExercisePhotoCache {
    private static var dir: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("exercise-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func file(for url: URL) -> URL {
        let parts = url.pathComponents.suffix(2).joined(separator: "-")
        return dir.appendingPathComponent(parts.replacingOccurrences(of: "/", with: "-"))
    }

    static func image(for url: URL) async -> UIImage? {
        let local = file(for: url)
        if let data = try? Data(contentsOf: local), let image = UIImage(data: data) { return image }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let image = UIImage(data: data) else { return nil }
        try? data.write(to: local, options: .atomic)
        return image
    }
}

/// Start and finish positions, side by side.
struct ExercisePhotosView: View {
    let exercise: Exercise
    @State private var images: [UIImage?] = []
    @State private var loading = true

    var body: some View {
        let urls = exercise.photoURLs
        Group {
            if urls.isEmpty {
                EmptyView()
            } else if !loading && images.allSatisfy({ $0 == nil }) {
                Label("Photos load when you're online.", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { i, _ in
                        VStack(spacing: 4) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10).fill(Theme.surface2)
                                if i < images.count, let image = images[i] {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    ProgressView()
                                }
                            }
                            .aspectRatio(4 / 3, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(i == 0 ? "Start" : (i == urls.count - 1 ? "Finish" : "Step \(i + 1)"))
                                .font(.caption2.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Photos of \(exercise.name), start and finish positions")
            }
        }
        .task(id: exercise.id) {
            loading = true
            var loaded: [UIImage?] = []
            for url in urls { loaded.append(await ExercisePhotoCache.image(for: url)) }
            images = loaded
            loading = false
        }
    }
}

// MARK: - Build your own exercise

struct CustomExerciseFormView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var plan: Plan
    /// Editing an existing one; nil to build a new one.
    var existing: CustomExercise? = nil
    var initialName: String = ""
    var onSave: (Exercise) -> Void = { _ in }

    @State private var name = ""
    @State private var category = "strength"
    @State private var muscle = ""
    @State private var equipment = ""
    @State private var stepsText = ""
    @State private var photo: Data?
    @State private var pick: PhotosPickerItem?
    @State private var loaded = false

    static let categories = ["strength", "cardio", "stretching", "plyometrics", "powerlifting",
                             "olympic weightlifting", "strongman"]
    static let equipmentOptions = ["", "body only", "barbell", "dumbbell", "kettlebells", "cable",
                                   "machine", "bands", "medicine ball", "exercise ball", "e-z curl bar",
                                   "foam roll", "other"]

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Names are how history links up, so two exercises can't share one.
    private var nameTaken: Bool {
        guard !trimmedName.isEmpty else { return false }
        if let other = plan.customExercise(named: trimmedName), other !== existing { return true }
        return existing == nil && ExerciseDatabase.shared.byName(trimmedName) != nil
    }

    var body: some View {
        Form {
            Section {
                TextField("Name (e.g., Landmine Press)", text: $name)
                if nameTaken {
                    Text("That name's already taken — pick it from search, or name this one differently.")
                        .font(.caption).foregroundStyle(Theme.warn)
                }
                Picker("Type", selection: $category) {
                    ForEach(Self.categories, id: \.self) { Text($0.capitalized).tag($0) }
                }
                Picker("Main muscle", selection: $muscle) {
                    Text("None").tag("")
                    ForEach(ExerciseDatabase.shared.muscleGroups, id: \.self) { Text($0.capitalized).tag($0) }
                }
                Picker("Equipment", selection: $equipment) {
                    ForEach(Self.equipmentOptions, id: \.self) { Text($0.isEmpty ? "None" : $0.capitalized).tag($0) }
                }
            } header: {
                Text("Exercise")
            }

            Section {
                PhotosPicker(selection: $pick, matching: .images) {
                    if let photo, let image = UIImage(data: photo) {
                        Image(uiImage: image)
                            .resizable().scaledToFit()
                            .frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .frame(maxWidth: .infinity)
                    } else {
                        Label("Add a photo", systemImage: "photo.badge.plus")
                    }
                }
                if photo != nil {
                    Button("Remove photo", role: .destructive) { photo = nil }
                }
            } header: {
                Text("Photo")
            } footer: {
                Text("Optional — a picture of you (or anyone) doing it, shown in How To.")
            }

            Section {
                TextField("One step per line", text: $stepsText, axis: .vertical)
                    .lineLimit(4...12)
            } header: {
                Text("How To")
            } footer: {
                Text("Optional. Each line becomes a numbered step.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle(existing == nil ? "New Exercise" : "Edit Exercise")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(trimmedName.isEmpty || nameTaken)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let existing {
                name = existing.name
                category = existing.category
                muscle = existing.muscle
                equipment = existing.equipment
                stepsText = existing.steps.joined(separator: "\n")
                photo = existing.photo
            } else {
                name = initialName
            }
        }
        .onChange(of: pick) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    photo = Self.downsized(image)
                }
            }
        }
    }

    private func save() {
        let steps = stepsText.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let target: CustomExercise
        if let existing {
            let oldName = existing.name
            target = existing
            if oldName != trimmedName { renameEverywhere(from: oldName, to: trimmedName) }
        } else {
            target = CustomExercise(name: trimmedName)
            plan.customExercises.append(target)
        }
        target.name = trimmedName
        target.category = category
        target.muscle = muscle
        target.equipment = equipment
        target.steps = steps
        target.photo = photo
        try? context.save()
        onSave(target.asExercise)
        dismiss()
    }

    /// History and workouts find exercises by name, so a rename carries over.
    private func renameEverywhere(from old: String, to new: String) {
        for preset in plan.presets {
            for ex in preset.exercises where ex.name == old { ex.name = new }
        }
        for day in plan.days {
            for workout in day.workouts {
                for set in workout.sets where set.exerciseName == old { set.exerciseName = new }
            }
        }
    }

    /// Keep stored photos reasonable: 1200 px on the long side, JPEG.
    static func downsized(_ image: UIImage) -> Data? {
        let longSide = max(image.size.width, image.size.height)
        let scale = min(1, 1200 / max(1, longSide))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }
}

// MARK: - Progression (one exercise)

/// In the exercise editor: what last time says, and a one-tap bump.
struct ProgressionSection: View {
    var plan: Plan
    @Bindable var exercise: PresetExercise

    var body: some View {
        let suggestion = Progression.suggest(for: exercise, in: plan)
        let increment = exercise.incrementLbs
            ?? Progression.defaultIncrement(for: plan.exercise(named: exercise.name))
        Section {
            Label {
                Text(suggestion.note).font(.footnote)
            } icon: {
                Image(systemName: icon(for: suggestion.verdict))
                    .foregroundStyle(suggestion.verdict == .ready ? Theme.accent : Theme.textDim)
            }
            if suggestion.verdict == .ready {
                Button {
                    exercise.weightLbs = suggestion.weight
                    exercise.reps = suggestion.reps
                } label: {
                    Label("Level up to \(targetText(weight: suggestion.weight, reps: suggestion.reps))",
                          systemImage: "arrow.up.circle.fill")
                }
            }
            if (exercise.weightLbs ?? 0) > 0 {
                Stepper(value: Binding(get: { increment }, set: { exercise.incrementLbs = $0 }),
                        in: 1...50, step: increment < 5 ? 1.25 : 2.5) {
                    HStack {
                        Text("Increase by")
                        Spacer()
                        Text("\(increment.formatted()) lb").foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Progressive Overload")
        }
    }

    private func targetText(weight: Double?, reps: Int) -> String {
        var text = "\(exercise.sets)×\(reps)"
        if let weight, weight > 0 { text += " @ \(weight.formatted()) lb" }
        return text
    }

    private func icon(for verdict: Progression.Verdict) -> String {
        switch verdict {
        case .ready: "arrow.up.circle.fill"
        case .notYet: "pause.circle"
        case .noHistory: "questionmark.circle"
        }
    }
}

// MARK: - Level up (whole workout)

/// Progressive overload for a whole workout: each exercise gets a suggestion
/// from its own last session, everything is adjustable, and the result
/// either updates this workout or becomes a new, heavier one.
struct LevelUpView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var plan: Plan
    var preset: WorkoutPreset

    private struct Row: Identifiable {
        let id: PersistentIdentifier
        let name: String
        let sets: Int
        let currentReps: Int
        let currentWeight: Double?
        let increment: Double
        let range: ClosedRange<Int>?
        let suggestion: Progression.Suggestion
        var reps: Int
        var weight: Double?
        var changed: Bool { reps != currentReps || weight != currentWeight }
    }

    @State private var rows: [Row] = []
    @State private var saveAsNew = false
    @State private var newName = ""
    @State private var moveSchedule = true

    var body: some View {
        Form {
            Section {
                ForEach($rows) { $row in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(row.name).font(.headline).lineLimit(2)
                            Spacer()
                            badge(row.suggestion.verdict)
                        }
                        Text(row.suggestion.note).font(.caption).foregroundStyle(.secondary)
                        if (row.currentWeight ?? 0) > 0 {
                            Stepper(value: Binding(get: { row.weight ?? 0 }, set: { row.weight = max(0, $0) }),
                                    step: row.increment) {
                                weightLabel(row)
                            }
                        }
                        Stepper(value: $row.reps, in: row.range ?? 1...50) {
                            HStack {
                                Text(row.range.map { "Reps (\($0.lowerBound)–\($0.upperBound))" } ?? "Reps")
                                Spacer()
                                Text("\(row.sets)×\(row.reps)")
                                    .foregroundStyle(row.reps != row.currentReps ? Theme.accent : .secondary)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Exercises")
            } footer: {
                Text("Exercises where you hit every set last time start bumped up; the rest hold. Adjust anything.")
            }

            Section {
                Toggle("Save as a new workout", isOn: $saveAsNew)
                if saveAsNew {
                    TextField("Name", text: $newName)
                    if !plan.scheduleEntries(named: preset.name).isEmpty {
                        Toggle("Move \(preset.name)'s schedule to it", isOn: $moveSchedule)
                    }
                }
            } footer: {
                Text(saveAsNew
                     ? "Keeps \(preset.name) as it is, so you can go back to it."
                     : "Updates \(preset.name) with the new targets.")
            }
        }
        .themedForm()
        .navigationTitle("Level Up")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save() }
                    .disabled(!rows.contains(where: \.changed)
                              || (saveAsNew && newName.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .onAppear {
            guard rows.isEmpty else { return }
            newName = Self.nextName(after: preset.name, existing: Set(plan.presets.map(\.name)))
            rows = preset.orderedExercises.map { ex in
                let s = Progression.suggest(for: ex, in: plan)
                let ready = s.verdict == .ready
                return Row(id: ex.persistentModelID, name: ex.name, sets: ex.sets,
                           currentReps: ex.reps, currentWeight: ex.weightLbs,
                           increment: ex.incrementLbs ?? Progression.defaultIncrement(for: plan.exercise(named: ex.name)),
                           range: ex.repRange,
                           suggestion: s,
                           reps: ready ? s.reps : ex.reps,
                           weight: ready ? s.weight : ex.weightLbs)
            }
        }
    }

    private func weightLabel(_ row: Row) -> some View {
        HStack {
            Text("Weight")
            Spacer()
            if let w = row.weight, row.weight != row.currentWeight, let from = row.currentWeight {
                Text("\(from.formatted()) → ").foregroundStyle(.secondary)
                Text("\(w.formatted()) lb").foregroundStyle(Theme.accent).bold()
            } else {
                Text("\((row.weight ?? 0).formatted()) lb").foregroundStyle(.secondary)
            }
        }
    }

    private func badge(_ verdict: Progression.Verdict) -> some View {
        let (text, tint): (String, Color) = switch verdict {
        case .ready: ("Ready", Theme.accent)
        case .notYet: ("Hold", Theme.warn)
        case .noHistory: ("No log yet", Theme.textDim)
        }
        return Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.18)))
            .foregroundStyle(tint)
    }

    private func save() {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        if saveAsNew {
            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            let copy = WorkoutPreset(name: name, defaultMinutes: preset.defaultMinutes,
                                     outdoor: preset.outdoor, category: preset.category, notes: preset.notes)
            for ex in preset.orderedExercises {
                let row = byID[ex.persistentModelID]
                let new = PresetExercise(name: ex.name, orderIndex: ex.orderIndex, sets: ex.sets,
                                         reps: row?.reps ?? ex.reps, weightLbs: row?.weight ?? ex.weightLbs)
                new.incrementLbs = ex.incrementLbs
                new.repRangeLow = ex.repRangeLow
                new.repRangeHigh = ex.repRangeHigh
                new.dropToBottomOnIncrease = ex.dropToBottomOnIncrease
                copy.exercises.append(new)
            }
            plan.presets.append(copy)
            if moveSchedule { plan.renameScheduleEntries(from: preset.name, to: name) }
        } else {
            for ex in preset.exercises {
                guard let row = byID[ex.persistentModelID] else { continue }
                ex.reps = row.reps
                ex.weightLbs = row.weight
            }
        }
        try? context.save()
        if saveAsNew && moveSchedule { NotificationManager.rescheduleAll(plan: plan) }
        dismiss()
    }

    /// "Push Day" → "Push Day 2" → "Push Day 3"…
    static func nextName(after name: String, existing: Set<String>) -> String {
        var base = name
        var n = 2
        if let last = name.split(separator: " ").last, let k = Int(last) {
            base = String(name.dropLast(last.count)).trimmingCharacters(in: .whitespaces)
            n = k + 1
        }
        while existing.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
}
