import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Pick another app's export, see what's in it, then add it.
struct OtherAppImportView: View {
    let plan: Plan
    @Environment(\.modelContext) private var context
    @State private var choosing = false
    @State private var found: OtherAppImport?
    @State private var unit = UnitSettings.shared.weight
    @State private var receipt: OtherAppImport.Receipt?
    @State private var problem: String?
    @State private var confirmUndo = false

    var body: some View {
        PanelForm {
            if let receipt { done(receipt) } else if let found { preview(found) } else { start }
            if let problem {
                Section { Text(problem).font(.footnote).foregroundStyle(.orange).accessibilityIdentifier("import.problem") }
            }
        }
        .themedForm()
        .navigationTitle("Import")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .data],
                      allowsMultipleSelection: true) { open($0) }
    }

    @ViewBuilder private var start: some View {
        Section {
            Button("Choose Files…") {
                problem = nil
                #if DEBUG
                if CommandLine.arguments.contains("-sampleImport") { return read([Self.sample]) }
                #endif
                choosing = true
            }
            .accessibilityIdentifier("import.choose")
        } footer: {
            Text("Files are read on this phone and aren't sent anywhere. You'll see what's in them before anything is added.")
        }
        Section("Where to find the file") {
            LabeledContent("Strong") { Text("Settings → Export Strong Data").multilineTextAlignment(.trailing) }
            LabeledContent("Hevy") { Text("Profile → Settings → Export & Import Data").multilineTextAlignment(.trailing) }
            LabeledContent("MyFitnessPal") { Text("Emailed as a ZIP by its export page (a Premium feature). Tap the ZIP in Files to open it, then choose the files inside.").multilineTextAlignment(.trailing) }
        }
        .font(.subheadline)
    }

    @ViewBuilder private func preview(_ found: OtherAppImport) -> some View {
        Section {
            if !found.workouts.isEmpty {
                LabeledContent("Workouts", value: found.workouts.count.formatted())
                if found.setCount > 0 { LabeledContent("Sets", value: found.setCount.formatted()) }
            }
            if !found.foods.isEmpty { LabeledContent("Food entries", value: found.foods.count.formatted()) }
            if !found.weights.isEmpty { LabeledContent("Weigh-ins", value: found.weights.count.formatted()) }
            if let dates = found.dates {
                LabeledContent("Dates", value: "\(dates.lowerBound.formatted(date: .abbreviated, time: .omitted)) – \(dates.upperBound.formatted(date: .abbreviated, time: .omitted))")
            }
            if found.skipped > 0 { LabeledContent("Rows that couldn't be read", value: found.skipped.formatted()) }
        } header: {
            Text("From \(found.sources.map(\.rawValue).formatted(.list(type: .and)))")
        }
        if let sample = found.workouts.last(where: { !$0.lifts.isEmpty }) {
            Section("For example") {
                Text("\(sample.name) · \(sample.start.formatted(date: .abbreviated, time: .shortened))").font(.subheadline.weight(.semibold))
                ForEach(Array(sample.lifts.prefix(4).enumerated()), id: \.offset) { _, lift in
                    LabeledContent(lift.exercise, value: "\(lift.reps) reps" + (lift.weight.map { " × \($0.formatted(.number.precision(.fractionLength(0...1)))) \((found.unit ?? unit).rawValue)" } ?? ""))
                        .font(.footnote)
                }
            }
        }
        if found.hasWeights, found.unit == nil {
            Section {
                Picker("Weights are in", selection: $unit) {
                    Text("Pounds").tag(WeightUnit.lb)
                    Text("Kilograms").tag(WeightUnit.kg)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("import.unit")
            } header: {
                Text("Weights are in")
            } footer: {
                Text("The file doesn't say, so check this against the numbers above.")
            }
        }
        Section {
            Button("Add to Steady") {
                do {
                    receipt = try found.apply(to: plan, context: context, unit: unit)
                    Haptics.success()
                } catch { problem = "Nothing was added: \(error.localizedDescription)" }
            }
            .accessibilityIdentifier("import.add")
            Button("Choose Different Files", role: .cancel) { self.found = nil; problem = nil }
        } footer: {
            Text("What you've already logged stays as it is: a workout, meal or weigh-in that's there already isn't added again.")
        }
    }

    @ViewBuilder private func done(_ receipt: OtherAppImport.Receipt) -> some View {
        Section {
            if receipt.workouts > 0 { LabeledContent("Workouts", value: receipt.workouts.formatted()) }
            if receipt.sets > 0 { LabeledContent("Sets", value: receipt.sets.formatted()) }
            if receipt.foods > 0 { LabeledContent("Food entries", value: receipt.foods.formatted()) }
            if receipt.weights > 0 { LabeledContent("Weigh-ins", value: receipt.weights.formatted()) }
            if receipt.undo.isEmpty { Text("Nothing new: all of it was already here.") }
            if receipt.alreadyThere > 0 { LabeledContent("Already here", value: receipt.alreadyThere.formatted()) }
        } header: {
            Text("Added").accessibilityIdentifier("import.done")
        }
        Section {
            if !receipt.undo.isEmpty {
                Button("Undo This Import", role: .destructive) { confirmUndo = true }
                    .confirmationDialog("Take out everything this import added?", isPresented: $confirmUndo, titleVisibility: .visible) {
                        Button("Undo Import", role: .destructive) {
                            do {
                                try receipt.takeBack(context)
                                self.receipt = nil
                                found = nil
                            } catch { problem = error.localizedDescription }
                        }
                    }
            }
            Button("Import Something Else") { self.receipt = nil; found = nil }
        } footer: {
            if !receipt.undo.isEmpty { Text("Undo is here until you leave this page.") }
        }
    }

    private func open(_ result: Result<[URL], Error>) {
        do {
            read(try result.get().map { url in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return try Data(contentsOf: url)
            })
        } catch { problem = error.localizedDescription }
    }

    private func read(_ files: [Data]) {
        let read = files.compactMap(OtherAppImport.read)
        var all = OtherAppImport()
        read.forEach { all.add($0) }
        if all.isEmpty {
            problem = files.contains { $0.starts(with: [0x50, 0x4B]) }
                ? "That's a ZIP. Tap it in the Files app to open it, then choose the files inside."
                : "That isn't an export Steady can read. It reads the CSV files from Strong, Hevy and MyFitnessPal."
            return
        }
        problem = read.count < files.count ? "\(files.count - read.count) of the files couldn't be read and \(files.count - read.count == 1 ? "was" : "were") left out." : nil
        found = all
    }

    #if DEBUG
    /// For the UI test, which can't use the file picker.
    private static let sample = Data("""
    Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,RPE
    2025-11-28 17:36:08,"Old Push Day",35m,"Bench Press (Barbell)",1,80.0,5.0,0,0.0,
    2025-11-28 17:36:08,"Old Push Day",35m,"Bench Press (Barbell)",2,82.5,5.0,0,0.0,
    """.utf8)
    #endif
}
