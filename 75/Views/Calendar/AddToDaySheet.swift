import SwiftData
import SwiftUI

/// Plan a session from the calendar: one of your workouts or a new one, on
/// this date or every week.
struct AddToDaySheet: View {
    let plan: Plan
    let date: Date
    var weekly = false
    let onAdd: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preset: WorkoutPreset?
    @State private var picking = false
    @State private var name = ""
    @State private var minutes = 45
    @State private var category: WorkoutCategory = .strength
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var repeats = false
    @State private var time = Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date()

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var weekday: String { date.formatted(.dateTime.weekday(.wide)) }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    if plan.presets.contains(where: { !$0.isRestDay }) {
                        Button { picking = true } label: {
                            HStack {
                                Label(preset?.name ?? "Choose one of my workouts", systemImage: preset?.category.icon ?? "list.bullet")
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.secondary)
                            }
                            .foregroundStyle(Color.primary)
                        }
                        .accessibilityIdentifier("add.pick")
                    }
                    TextField("Name (e.g. Easy Run)", text: $name).accessibilityIdentifier("add.name")
                    DatePicker("Start", selection: $time, displayedComponents: .hourAndMinute)
                    Stepper("Length: \(minutes) min", value: $minutes, in: 5...480, step: 5)
                }
                Section {
                    Picker("Type", selection: $category) {
                        ForEach(WorkoutCategory.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                    Picker("Intensity", selection: $intensity) {
                        ForEach(WorkoutIntensity.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle("Repeat every \(weekday)", isOn: $repeats).accessibilityIdentifier("add.repeat")
                } footer: {
                    Text(repeats ? "Added to your weekly schedule. Change it any time in the Workouts tab." : "Only on this date.")
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(cleanName.isEmpty).accessibilityIdentifier("add.save")
                }
            }
            .sheet(isPresented: $picking) {
                PresetPickerSheet(plan: plan) { picked in
                    preset = picked
                    name = picked.name
                    minutes = max(5, picked.defaultMinutes)
                    category = picked.category
                }
            }
        }
        .themedRoot()
        .onAppear {
            repeats = weekly
            // Seven has been and gone today: the next hour, then.
            let cal = Calendar.current, hour = cal.component(.hour, from: Date())
            if cal.isDateInToday(date), hour >= 7 {
                time = cal.date(from: DateComponents(hour: min(hour + 1, 23), minute: 0)) ?? time
            }
        }
        .onChange(of: cleanName) { _, new in
            if preset == nil, !Sport.named(in: new).isEmpty { category = .cardio }
        }
    }

    private func add() {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        plan.addSession(name: cleanName, minutes: minutes, hour: c.hour ?? 7, minute: c.minute ?? 0,
                        category: category, intensity: intensity, on: date, weekly: repeats)
        onAdd(cleanName)
        dismiss()
    }
}

/// Pick another day, for anyone who'd rather not drag.
struct MoveSessionSheet: View {
    let name: String
    let from: Date
    let onMove: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            PanelForm {
                DatePicker("Move to", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            .themedForm()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") { onMove(date); dismiss() }
                        .disabled(Calendar.current.isDate(date, inSameDayAs: from))
                }
            }
        }
        .presentationDetents([.large])
        .themedRoot()
        .onAppear { date = max(from, Date()) }
    }
}
