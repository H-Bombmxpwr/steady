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
                                Label(preset?.name ?? "Choose one of my workouts", icon: preset?.category.icon ?? "list.bullet")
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
                        ForEach(WorkoutCategory.allCases) { Label($0.label, icon: $0.icon).tag($0) }
                    }
                }
                Section("How hard") { IntensityRows(intensity: $intensity) }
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

/// Pick another day, for anyone who'd rather not drag: one of the next
/// seven in a tap, or any date.
struct MoveSessionSheet: View {
    let plan: Plan
    let name: String
    let from: Date
    let onMove: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    private var week: [Date] {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        return (0..<8).compactMap { cal.date(byAdding: .day, value: $0, to: today) }.filter { !cal.isDate($0, inSameDayAs: from) }.prefix(7).map { $0 }
    }

    private func title(_ day: Date) -> String {
        let cal = Calendar.current
        return cal.isDateInToday(day) ? "Today" : cal.isDateInTomorrow(day) ? "Tomorrow" : day.formatted(.dateTime.weekday(.wide))
    }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section("Next seven days") {
                    ForEach(week, id: \.self) { day in
                        let there = plan.sessions(on: day).map(\.name)
                        Button { onMove(day); dismiss() } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(title(day)).foregroundStyle(Color.primary)
                                    Text(there.isEmpty ? "Nothing planned" : there.joined(separator: ", "))
                                        .font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(day.formatted(.dateTime.month(.abbreviated).day())).font(.subheadline).foregroundStyle(Color.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("move.\(DayKey.string(day))")
                    }
                }
                Section("Another date") {
                    DatePicker("Move to", selection: $date, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                    Button("Move to \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))") { onMove(date); dismiss() }
                        .disabled(Calendar.current.isDate(date, inSameDayAs: from))
                }
            }
            .themedForm()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
        .themedRoot()
        .onAppear { date = Calendar.current.date(byAdding: .day, value: 8, to: max(from, Date())) ?? Date() }
    }
}
