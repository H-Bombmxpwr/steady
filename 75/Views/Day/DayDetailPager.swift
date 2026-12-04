import SwiftUI
import SwiftData

/// The day screen: swipe left/right between days, a week strip to jump
/// around, and Today / date-picker / Select in the toolbar. Each page is a
/// full `DayPage`.
struct DayDetailView: View {
    var plan: Plan
    var profile: UserProfile

    /// Only a week of pages exists at a time — `center` ±3 days — and the
    /// window re-centers when a swipe reaches either end. The first version
    /// laid out ±10 years of pages in a lazy stack; SwiftUI built all 7,301
    /// of them (each creating its DayLog), pinning the CPU and running the
    /// app out of memory the moment anything re-rendered the screen.
    private static let reach = 3

    @State private var date: Date
    @State private var center: Date
    @State private var isSelecting = false
    @State private var showDatePicker = false
    @State private var pickedDate = Date()

    init(plan: Plan, profile: UserProfile, date: Date) {
        self.plan = plan
        self.profile = profile
        let start = Calendar.current.startOfDay(for: date)
        _date = State(initialValue: start)
        _center = State(initialValue: start)
    }

    private var pages: [Date] {
        (-Self.reach...Self.reach).compactMap {
            Calendar.current.date(byAdding: .day, value: $0, to: center)
        }
    }

    private func distance(_ a: Date, _ b: Date) -> Int {
        Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func go(to target: Date) {
        let day = Calendar.current.startOfDay(for: target)
        guard day != date else { return }
        Haptics.selection()
        if abs(distance(center, day)) < Self.reach {
            withAnimation(.easeInOut(duration: 0.25)) { date = day }
        } else {
            // Out of the window: rebuild it around the target, no slide
            // through the days in between.
            center = day
            date = day
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WeekStrip(plan: plan, selected: date) { go(to: $0) }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            TabView(selection: $date) {
                ForEach(pages, id: \.self) { d in
                    DayPage(plan: plan, profile: profile, date: d, isSelecting: $isSelecting)
                        .tag(d)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .onChange(of: date) { _, new in
                isSelecting = false
                // Reached the end of the window: re-center so there's always
                // a day to swipe to. The selected day keeps its tag, so the
                // page on screen doesn't move.
                if abs(distance(center, new)) >= Self.reach { center = new }
            }
        }
        .brandBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isSelecting {
                    Button("Cancel") { isSelecting = false }
                        .bold()
                } else {
                    if !Calendar.current.isDateInToday(date) {
                        Button("Today") { go(to: Date()) }
                    }
                    Button {
                        pickedDate = date
                        showDatePicker = true
                    } label: {
                        Label("Pick a date", systemImage: "calendar")
                    }
                    Button("Select") { isSelecting = true }
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
        .sheet(isPresented: $showDatePicker) {
            NavigationStack {
                DatePicker("Date", selection: $pickedDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Go to Date")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showDatePicker = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Go") {
                                showDatePicker = false
                                go(to: pickedDate)
                            }
                        }
                    }
                Spacer()
            }
            .presentationDetents([.medium, .large])
            .themedRoot()
        }
    }
}

/// Sun–Sat for the week holding the selected day. Days with food show a
/// check and their calories; today gets a dot, the selected day a ring.
private struct WeekStrip: View {
    var plan: Plan
    var selected: Date
    var onPick: (Date) -> Void

    private var days: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = 1   // Sunday, matching Android
        let start = cal.dateInterval(of: .weekOfYear, for: selected)?.start
            ?? cal.startOfDay(for: selected)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    var body: some View {
        let cal = Calendar.current
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { d in
                let isSelected = cal.isDate(d, inSameDayAs: selected)
                let isToday = cal.isDateInToday(d)
                let log = plan.dayLog(on: d)
                let calories = log?.totalCalories ?? 0
                let hasFood = !(log?.foods.isEmpty ?? true)
                Button { onPick(d) } label: {
                    VStack(spacing: 3) {
                        Text(d.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                        ZStack {
                            Circle()
                                .fill(isSelected ? Theme.accent.opacity(0.15) : .clear)
                            Circle()
                                .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 2)
                            if hasFood {
                                Image(systemName: "checkmark")
                                    .font(.caption.bold())
                                    .foregroundStyle(Theme.accent)
                            } else {
                                Text(d.formatted(.dateTime.day()))
                                    .font(.subheadline.weight(isSelected ? .bold : .regular))
                                    .foregroundStyle(.primary)
                            }
                        }
                        .frame(width: 34, height: 34)
                        Text(hasFood ? "\(calories)" : " ")
                            .font(.system(size: 9).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Circle()
                            .fill(isToday ? Theme.accent : .clear)
                            .frame(width: 5, height: 5)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(d.formatted(date: .complete, time: .omitted)
                                    + (hasFood ? ", \(calories) calories logged" : ""))
            }
        }
    }
}
