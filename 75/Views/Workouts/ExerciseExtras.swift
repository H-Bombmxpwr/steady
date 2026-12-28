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
        PanelForm {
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

/// In the exercise editor: what last time says, and how big a step to take.
/// The bump itself happens in Log Workout, where the sets are.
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
            if (exercise.weightLbs ?? 0) > 0 {
                Stepper(value: Binding(get: { Units.shownWeight(Units.tidyLift(increment)) }, set: { exercise.incrementLbs = Units.storedWeight($0) }),
                        in: 1...50, step: Units.shownWeight(increment) < 4.99 ? 1.25 : 2.5) {
                    HStack {
                        Text("Increase by")
                        Spacer()
                        Text(Units.lift(increment)).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Progressive Overload")
        } footer: {
            Text("Applied when you log: Log Workout pre-fills the stepped-up numbers, and saving them there updates this target.")
        }
    }

    private func icon(for verdict: Progression.Verdict) -> String {
        switch verdict {
        case .ready: "arrow.up.circle.fill"
        case .notYet: "pause.circle"
        case .noHistory: "questionmark.circle"
        }
    }
}
