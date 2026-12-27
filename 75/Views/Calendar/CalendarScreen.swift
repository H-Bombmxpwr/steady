import SwiftUI

/// Day-by-day history: a custom month grid (the system picker can't mark
/// days) where every logged day carries a small accent dot — today is the
/// outlined ring, the selected day is the filled pill. No endless list;
/// pick a day, see its score, open it.
struct CalendarScreen: View {
    var plan: Plan
    var profile: UserProfile
    @State private var selectedDate = Date().startOfDay()
    @Environment(\.openDay) private var openDay

    private func fraction(for day: DayLog) -> Double {
        CalorieEngine.completionFraction(day: day, plan: plan,
                                         targets: CalorieEngine.targets(profile: profile, plan: plan, on: day.date))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    MonthGrid(plan: plan, selected: $selectedDate)
                        .padding(.horizontal)

                    // Not created just by looking: only logging makes a day.
                    let day = plan.dayLog(on: selectedDate) ?? DayLog(date: selectedDate)
                    let isAhead = selectedDate > Date()
                    let sessions = plan.sessions(on: selectedDate)
                    let f = isAhead ? 0 : fraction(for: day)
                    Card {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(selectedDate.formatted(.dateTime.weekday(.wide).month().day()))
                                    .font(.headline)
                                Text(formattedDayNumber(for: selectedDate) + (isAhead ? "" : " · \(Int(f * 100))% of goals"))
                                    .font(.caption)
                                    .foregroundStyle(Theme.textDim)
                            }
                            Spacer()
                            if let w = day.weight {
                                Text("\(w.formatted(.number.precision(.fractionLength(0...1)))) lb")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.textDim)
                            }
                        }
                        if !isAhead { GradientBar(value: f) }
                        ForEach(sessions) { s in
                            Button {
                                openDay(DayRequest(date: selectedDate, focus: .session(s.skipKey)))
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: s.completed ? "checkmark.circle.fill" : s.category.icon)
                                        .foregroundStyle(Theme.workoutTint).frame(width: 20)
                                    Text(s.name).lineLimit(1)
                                    Spacer()
                                    Text("\(s.minutes) min").foregroundStyle(Theme.textDim)
                                }
                                .font(.subheadline)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        Button { openDay(DayRequest(date: selectedDate)) } label: {
                            Label("Open Day", systemImage: "list.bullet.clipboard")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                    }
                    .padding(.horizontal)

                    HStack(spacing: 14) {
                        legendItem(label: "today") {
                            Circle().strokeBorder(Theme.accent, lineWidth: 1.5)
                        }
                        legendItem(label: "logged") {
                            Circle().fill(Theme.accent)
                        }
                        legendItem(label: "workout planned") {
                            Circle().strokeBorder(Theme.workoutTint, lineWidth: 1.5)
                        }
                    }
                    .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .brandBackground()
            .navigationTitle("Calendar")
            .toolbar {
                // Progress photos are browsed by date, so the calendar is
                // where they belong — and it keeps them one tap away without
                // spending a tab on them.
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        PhotosGalleryView(plan: plan, isRoot: false)
                    } label: {
                        Image(systemName: "photo.on.rectangle")
                    }
                    .accessibilityLabel("Progress Photos")
                    .accessibilityIdentifier("calendar.photos")
                }
            }
        }
    }

    private func legendItem<S: View>(label: String, @ViewBuilder swatch: () -> S) -> some View {
        HStack(spacing: 5) {
            swatch().frame(width: 8, height: 8)
            Text(label).font(.caption2).foregroundStyle(Theme.textDim)
        }
    }

    /// "Day N" from the start date; days backfilled from before it are
    /// just "Before you started".
    func formattedDayNumber(for date: Date) -> String {
        let n = plan.startDate.days(to: date)
        return n < 0 ? "Before you started" : "Day \(n + 1)"
    }
}

// MARK: - Month grid

/// One month of tappable day cells. Logged days show a small accent dot
/// under the number; today wears an outlined ring; the selected day is a
/// filled gradient circle. Any past day can be opened — including ones
/// from before the app was installed, to backfill. So can the next few
/// months, with a hollow dot where a workout is planned.
private struct MonthGrid: View {
    var plan: Plan
    @Binding var selected: Date

    /// First day of the displayed month.
    @State private var month: Date

    private let cal = Calendar.current

    init(plan: Plan, selected: Binding<Date>) {
        self.plan = plan
        _selected = selected
        let comps = Calendar.current.dateComponents([.year, .month], from: selected.wrappedValue)
        _month = State(initialValue: Calendar.current.date(from: comps)!)
    }

    private var today: Date { cal.startOfDay(for: Date()) }
    private var horizon: Date { cal.date(byAdding: .day, value: 120, to: today)! }

    /// Back to the earlier of your history or `Plan.backfillYears` ago.
    private var canGoBack: Bool {
        let limit = min(plan.historyStart,
                        cal.date(byAdding: .year, value: -Plan.backfillYears, to: today)!)
        return month > cal.date(from: cal.dateComponents([.year, .month], from: limit))!
    }
    private var canGoForward: Bool {
        cal.date(byAdding: .month, value: 1, to: month)! <= horizon
    }

    /// Start-of-day for each logged (has-activity) day, for the dots.
    private var loggedDays: Set<Date> {
        Set(plan.days.filter(\.hasActivity).map { cal.startOfDay(for: $0.date) })
    }

    /// Leading blanks (nil) + every day of the month.
    private var cells: [Date?] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = cal.component(.weekday, from: month)
        let leading = (firstWeekday - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading) + range.map {
            cal.date(byAdding: .day, value: $0 - 1, to: month)!
        }
    }

    /// Weekday symbols rotated to the calendar's first weekday.
    private var weekdaySymbols: [String] {
        let symbols = cal.veryShortWeekdaySymbols
        let shift = cal.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    month = cal.date(byAdding: .month, value: -1, to: month)!
                } label: { Image(systemName: "chevron.left") }
                .disabled(!canGoBack)
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year()))
                    .font(.headline)
                Spacer()
                Button {
                    month = cal.date(byAdding: .month, value: 1, to: month)!
                } label: { Image(systemName: "chevron.right") }
                .disabled(!canGoForward)
            }
            .font(.body.bold())
            .padding(.horizontal, 4)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 6) {
                // Index-keyed: weekday initials repeat (S, T…), so \.self collides.
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in
                    Text(s)
                        .font(.caption2.bold())
                        .foregroundStyle(Theme.textDim)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date {
                        dayCell(date)
                    } else {
                        Color.clear.frame(height: 40)
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.hairline))
        )
    }

    @ViewBuilder
    private func dayCell(_ date: Date) -> some View {
        let inRange = date <= horizon
        let isPlanned = date > today && inRange && !plan.sessions(on: date).isEmpty
        let isSelected = cal.isDate(date, inSameDayAs: selected)
        let isToday = cal.isDate(date, inSameDayAs: today)
        let isLogged = loggedDays.contains(date)

        Button {
            selected = date
        } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: date))")
                    .font(.system(.subheadline).weight(isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? .white : (inRange ? .primary : Theme.textDim.opacity(0.5)))
                // The logged marker — a dot, so it can't be confused with
                // today's ring or the selection pill.
                Circle()
                    .fill(isLogged ? (isSelected ? Color.white : Theme.accent) : Color.clear)
                    .overlay {
                        if isPlanned { Circle().strokeBorder(isSelected ? .white : Theme.workoutTint, lineWidth: 1.2) }
                    }
                    .frame(width: 5, height: 5)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background {
                if isSelected {
                    Circle().fill(Theme.gradient).frame(width: 38, height: 38)
                } else if isToday {
                    Circle().strokeBorder(Theme.accent, lineWidth: 1.5)
                        .frame(width: 38, height: 38)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!inRange)
    }
}
