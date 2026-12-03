import SwiftUI
import SwiftData

/// The day screen: swipe left/right between days, a week strip to jump
/// around, and Today / date-picker / Select in the toolbar. Each page is a
/// full `DayPage`.
struct DayDetailView: View {
    var plan: Plan
    var profile: UserProfile

    /// Pages are offsets in days from `anchor`, ±10 years.
    private let anchor: Date
    private static let span = 3650

    @State private var offset: Int
    @State private var position: ScrollPosition
    @State private var isSelecting = false
    @State private var showDatePicker = false
    @State private var pickedDate = Date()

    init(plan: Plan, profile: UserProfile, date: Date) {
        self.plan = plan
        self.profile = profile
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        anchor = today
        let start = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: date)).day ?? 0
        let clamped = min(max(start, -Self.span), Self.span)
        _offset = State(initialValue: clamped)
        _position = State(initialValue: ScrollPosition(id: clamped))
    }

    private func date(at offset: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: anchor) ?? anchor
    }

    private var date: Date { date(at: offset) }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func go(to target: Date, animated: Bool = true) {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: anchor, to: cal.startOfDay(for: target)).day ?? 0
        let clamped = min(max(days, -Self.span), Self.span)
        guard clamped != offset else { return }
        Haptics.selection()
        if animated {
            withAnimation(.easeInOut(duration: 0.25)) { position.scrollTo(id: clamped) }
        } else {
            position.scrollTo(id: clamped)
        }
        offset = clamped
    }

    var body: some View {
        VStack(spacing: 0) {
            WeekStrip(plan: plan, selected: date) { go(to: $0) }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(-Self.span...Self.span, id: \.self) { i in
                        DayPage(plan: plan, profile: profile, date: date(at: i),
                                isSelecting: $isSelecting)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(i)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollIndicators(.hidden)
            .scrollPosition($position)
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.6) { visible in
                if let i = visible.first, i != offset { offset = i }
            }
        }
        .brandBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: offset) { _, _ in isSelecting = false }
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
                                go(to: pickedDate, animated: false)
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
