import SwiftData
import SwiftUI

/// The calendar, by month or by week. Past days show how much of their goals
/// was met; training shows by type of workout. Sessions can be dragged to
/// another day, and each day can take a new one.
struct CalendarScreen: View {
    var plan: Plan
    var profile: UserProfile
    @State private var selected = Date().startOfDay()
    @AppStorage("calendar.byWeek") private var byWeek = false
    @State private var adding: Adding?
    @State private var moving: Moving?
    @State private var editing: Moving?
    @State private var drag = SessionDrag()
    @Environment(\.openDay) private var openDay
    @Environment(\.modelContext) private var context

    private struct Adding: Identifiable { let id = UUID(); let date: Date; let weekly: Bool }
    private struct Moving: Identifiable { let id = UUID(); let session: TrainingSession; let date: Date }

    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    /// How far ahead can be opened.
    private var horizon: Date { max(cal.date(byAdding: .day, value: 120, to: today) ?? today, plan.activeRace(profile)?.day ?? today) }
    /// Back to the earlier of your history or `Plan.backfillYears` ago.
    private var earliest: Date {
        min(plan.historyStart, cal.date(byAdding: .year, value: -Plan.backfillYears, to: today) ?? today)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TextTabs("View", selection: $byWeek, options: [(false, "Month"), (true, "Week")])
                    .accessibilityIdentifier("calendar.mode")
                    DragTip(text: "Hold a workout with this mark, then drag it to another day.")
                    if byWeek { week } else { month }
                    if let outlook { OutlookCard(plan: plan, outlook: outlook, selected: selected) }
                    legend
                }
                .padding()
                .sessionDragArea(drag)
            }
            .brandBackground()
            .navigationTitle("Calendar")
            .toolbar {
                if !cal.isDate(selected, inSameDayAs: today) {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Today") { withAnimation { selected = today } }
                    }
                }
                // Progress photos are browsed by date, so the calendar is
                // where they belong.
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
            .sheet(item: $adding) { a in
                let undo = plan.trainingRestore(for: [a.date])
                AddToDaySheet(plan: plan, date: a.date, weekly: a.weekly) { name in
                    selected = a.date
                    saved("Added \(name)", undo: undo)
                }
            }
            .sheet(item: $moving) { m in
                MoveSessionSheet(plan: plan, name: m.session.name, from: m.date) { move(m.session, from: m.date, to: $0) }
            }
            .sheet(item: $editing) { e in
                PlannedWorkoutFormView(plan: plan, date: e.date, editing: e.session) { name, undo in saved("Changed \(name)", undo: undo) }
            }
        }
    }

    /// Weight loss only: the other modes don't aim at a number.
    private var outlook: Outlook? { profile.mode == .weightLoss ? Outlook.of(profile: profile, plan: plan) : nil }

    // MARK: Month

    @ViewBuilder
    private var month: some View {
        let start = cal.dateInterval(of: .month, for: selected)?.start ?? selected
        MonthGrid(month: start, days: CalendarDay.build(dates(in: .month, of: selected), plan: plan, profile: profile),
                  selected: $selected, horizon: horizon, canGoBack: start > earliest,
                  canGoForward: (cal.date(byAdding: .month, value: 1, to: start) ?? start) <= horizon,
                  step: { step(.month, $0) }, drag: drag, raceDay: plan.activeRace(profile)?.day)
        dayCard
    }

    private var dayCard: some View {
        // Not created just by looking: only logging makes a day.
        let day = plan.dayLog(on: selected) ?? DayLog(date: selected)
        let ahead = selected > Date()
        let info = CalendarDay.build([selected], plan: plan, profile: profile)[0]
        let f = info.fraction ?? 0
        return Card {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selected.formatted(.dateTime.weekday(.wide).month().day())).font(.headline)
                    Text(dayNumber(selected) + (ahead ? "" : " · \(Int(f * 100))% of goals"))
                        .font(.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                if let w = day.weight {
                    Text(Units.weight(w))
                        .font(.subheadline).foregroundStyle(Theme.textDim)
                }
                Menu { addMenu(selected) } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                }
                .accessibilityLabel("Add to this day")
                .accessibilityIdentifier("calendar.add")
            }
            if !ahead { GradientBar(value: f) }
            RaceDayNote(plan: plan, profile: profile, dates: [selected])
            ForEach(items(info)) { item in
                TrainingRow(item: item, drag: drag, onOpen: { open(item, on: selected) }, onDrop: { drop(item, on: $0) },
                            menu: { itemMenu(item, on: selected) })
            }
            if info.sessions.isEmpty, info.extras.isEmpty, info.isRest {
                Label("Rest day", icon: "moon.zzz").font(.subheadline).foregroundStyle(Theme.textDim)
            }
            Button { openDay(DayRequest(date: selected)) } label: {
                Label("Open Day", icon: "list.bullet.clipboard")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
    }

    // MARK: Week

    @ViewBuilder
    private var week: some View {
        let days = CalendarDay.build(dates(in: .weekOfYear, of: selected), plan: plan, profile: profile)
        let first = days.first?.date ?? selected, last = days.last?.date ?? selected
        let totals = TrainingTotals(days)
        PeriodHeader(title: "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))",
                     canGoBack: first > earliest, canGoForward: last < horizon) { step(.weekOfYear, $0) }
        HStack(spacing: 0) {
            total("\(totals.workouts)", totals.workouts == 1 ? "workout" : "workouts")
            total(TrainingTotals.text(totals.minutesDone), "done")
            total(TrainingTotals.text(totals.minutesAhead), "to go")
        }
        .accessibilityIdentifier("calendar.totals")
        RaceDayNote(plan: plan, profile: profile, dates: days.map(\.date))
        VStack(spacing: 8) {
            ForEach(days) { day in
                TrainingDayRow(date: day.date, fraction: day.fraction, isRest: day.isRest, items: items(day), drag: drag,
                               onOpenDay: { openDay(DayRequest(date: day.date)) },
                               onOpen: { open($0, on: day.date) },
                               onDrop: { drop($0, on: $1) },
                               addMenu: { addMenu(day.date) },
                               itemMenu: { itemMenu($0, on: day.date) })
            }
        }
    }

    private func total(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(Theme.readout(19))
            Text(label).font(.caption).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                ForEach(WorkoutCategory.allCases) { c in
                    HStack(spacing: 5) {
                        Circle().fill(c.tint).frame(width: 7, height: 7)
                        Text(c.label)
                    }
                }
            }
            Text(byWeek ? "The ring is how much of the day's goals you met. Hold a workout and drag it to another day."
                 : "The ring is how much of the day's goals you met. A hollow dot is planned, a filled one is done. Hold a workout and drag it to another date.")
        }
        .font(.caption2)
        .foregroundStyle(Theme.textDim)
        .accessibilityElement(children: .combine)
    }

    // MARK: Pieces

    private func items(_ day: CalendarDay) -> [TrainingRowItem] {
        day.sessions.map { s in
            TrainingRowItem(id: "\(DayKey.string(day.date))|\(s.id)", name: s.name, detail: s.subtitle, category: s.category,
                            done: s.completed, movable: plan.canMove(s),
                            from: s.withFriend ? "with a friend" : s.fromCoach ? s.sourceName.map { "from \($0)" }
                                : s.calendarHas.map { "calendar has \($0.formatted(.dateTime.weekday(.abbreviated)))" })
        } + day.extras.map { log in
            TrainingRowItem(id: "\(DayKey.string(day.date))|log\(log.persistentModelID.hashValue)", name: log.name,
                            detail: "\(log.minutes) min · \(log.timeString)", category: log.category, done: true)
        }
    }

    /// The session a dragged or tapped row stands for.
    private func session(_ id: String) -> (session: TrainingSession, date: Date)? {
        guard let bar = id.firstIndex(of: "|"), let date = DayKey.date(String(id[..<bar])) else { return nil }
        let key = String(id[id.index(after: bar)...])
        return plan.sessions(on: date).first { $0.id == key }.map { ($0, date) }
    }

    @ViewBuilder
    private func addMenu(_ date: Date) -> some View {
        let weekday = date.formatted(.dateTime.weekday(.wide))
        if date >= today {
            Button { adding = Adding(date: date, weekly: false) } label: { Label("Workout on this day", systemImage: "plus") }
        }
        Button { adding = Adding(date: date, weekly: true) } label: { Label("Workout every \(weekday)", systemImage: "repeat") }
        if date >= today {
            if plan.plannedWorkouts(on: date).contains(where: \.isRest) {
                Button {
                    let undo = plan.trainingRestore(for: [date])
                    plan.clearRestDay(date)
                    saved("Rest day removed", undo: undo)
                } label: { Label("Remove rest day", icon: "moon.zzz") }
            } else {
                Button {
                    let undo = plan.trainingRestore(for: [date])
                    plan.makeRestDay(date)
                    saved("\(weekday) is a rest day", undo: undo)
                } label: { Label("Make it a rest day", icon: "moon.zzz") }
            }
        }
    }

    @ViewBuilder
    private func itemMenu(_ item: TrainingRowItem, on date: Date) -> some View {
        if let found = session(item.id) {
            Button { open(item, on: date) } label: { Label("Open", icon: "list.bullet.clipboard") }
            if plan.canEdit(found.session) {
                Button { editing = Moving(session: found.session, date: date) } label: { Label("Edit", systemImage: "pencil") }
            }
            if found.session.isEdited {
                Button { useCalendar(found.session, on: date) } label: {
                    Label(found.session.calendarHas.map { "Use the calendar's \($0.formatted(.dateTime.weekday(.wide)))" } ?? "Use the calendar's version",
                          systemImage: "arrow.uturn.backward")
                }
            }
            if plan.canMove(found.session) {
                Button { moving = Moving(session: found.session, date: date) } label: { Label("Move to another day", icon: "calendar") }
            }
            if !found.session.completed {
                Button {
                    let undo = plan.trainingRestore(for: [date])
                    ensureDay(plan: plan, date: date).setWorkoutSkipped(found.session.skipKey, true)
                    saved("Skipped \(item.name)", undo: undo)
                } label: { Label("Skip it", systemImage: "xmark.circle") }
            }
        }
    }

    private func open(_ item: TrainingRowItem, on date: Date) {
        openDay(DayRequest(date: date, focus: session(item.id).map { .session($0.session.skipKey) }))
    }

    private func drop(_ item: TrainingRowItem, on date: Date) {
        if let found = session(item.id) { move(found.session, from: found.date, to: date) }
    }

    private func move(_ session: TrainingSession, from: Date, to: Date) {
        let undo = plan.trainingRestore(for: [from, to])
        guard plan.move(session, from: from, to: to) else { return }
        withAnimation(.snappy) { selected = cal.startOfDay(for: to) }
        saved("\(session.name) moved to \(to.formatted(.dateTime.weekday(.wide)))", undo: undo)
    }

    private func useCalendar(_ session: TrainingSession, on date: Date) {
        let to = plan.plannedWorkouts(on: date).first { $0.externalID == session.skipKey }?.edits?.calendar.date ?? date
        let undo = plan.trainingRestore(for: Array(Set([date, to])))
        guard plan.useCalendarVersion(session, on: date) != nil else { return }
        saved("\(session.name) is as the calendar has it", undo: undo)
    }

    /// Everything that copies the plan (reminders, widgets, the iPhone
    /// calendar) hears about it, and again if it's undone.
    private func saved(_ text: String?, undo: (() -> Void)?) {
        func save() {
            try? context.save()
            PlanCopies.updateSoon(plan: plan, profile: profile)
        }
        save()
        Haptics.success()
        guard let text, let undo else { return }
        UndoCenter.shared.add(.plan, name: text) { undo(); save() }
    }

    private func dates(in unit: Calendar.Component, of date: Date) -> [Date] {
        guard let span = cal.dateInterval(of: unit, for: date) else { return [date] }
        let count = cal.dateComponents([.day], from: span.start, to: span.end).day ?? 0
        return (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: span.start) }
    }

    private func step(_ unit: Calendar.Component, _ by: Int) {
        guard let start = cal.dateInterval(of: unit, for: selected)?.start,
              let next = cal.date(byAdding: unit, value: by, to: start) else { return }
        // Landing on today's month or week lands on today.
        selected = cal.isDate(next, equalTo: today, toGranularity: unit == .month ? .month : .weekOfYear) ? today : next
    }

    /// "Day N" from the start date; days backfilled from before it are
    /// just "Before you started".
    private func dayNumber(_ date: Date) -> String {
        let n = plan.startDate.days(to: date)
        return n >= 0 ? "Day \(n + 1)" : plan.startHistory.restarted ? "Before your new start" : "Before you started"
    }
}

// MARK: - Month grid

/// One month of day cells, with each week's training time at the end of its row.
private struct MonthGrid: View {
    let month: Date
    let days: [CalendarDay]
    @Binding var selected: Date
    let horizon: Date
    let canGoBack: Bool
    let canGoForward: Bool
    let step: (Int) -> Void
    let drag: SessionDrag
    var raceDay: Date? = nil

    private let cal = Calendar.current

    /// The month cut into weeks, padded with nils at either end.
    private var weeks: [[CalendarDay?]] {
        let leading = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        var cells: [CalendarDay?] = Array(repeating: nil, count: leading) + days.map { $0 }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// Weekday symbols rotated to the calendar's first weekday.
    private var weekdaySymbols: [String] {
        let symbols = cal.veryShortWeekdaySymbols
        let shift = cal.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    var body: some View {
        VStack(spacing: 8) {
            PeriodHeader(title: month.formatted(.dateTime.month(.wide).year()), canGoBack: canGoBack, canGoForward: canGoForward, step: step)
            HStack(spacing: 2) {
                // Index-keyed: weekday initials repeat (S, T…), so \.self collides.
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, s in Text(s).frame(maxWidth: .infinity) }
                Image(systemName: "clock").frame(width: 34).accessibilityLabel("Training time each week")
            }
            .font(.caption2.bold())
            .foregroundStyle(Theme.textDim)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 2) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day {
                            DayCell(day: day, isSelected: cal.isDate(day.date, inSameDayAs: selected), enabled: day.date <= horizon,
                                    drag: drag, onTap: { selected = day.date })
                                .overlay(alignment: .topTrailing) {
                                    if day.date == raceDay {
                                        Image(systemName: "flag.checkered").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.accent)
                                            .padding(3).accessibilityLabel("Race day")
                                    }
                                }
                        } else {
                            Color.clear.frame(maxWidth: .infinity).frame(height: 48)
                        }
                    }
                    let total = TrainingTotals(week.compactMap { $0 })
                    Text(total.minutes == 0 ? "" : "\(total.minutes / 60):\(String(format: "%02d", total.minutes % 60))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.textDim)
                        .frame(width: 34)
                        .accessibilityLabel(total.minutes == 0 ? "" : "\(TrainingTotals.text(total.minutes)) of training this week")
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline))
        )
    }
}

private struct DayCell: View {
    let day: CalendarDay
    let isSelected: Bool
    let enabled: Bool
    let drag: SessionDrag
    let onTap: () -> Void

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day.date)
        Button(action: onTap) {
            VStack(spacing: 3) {
                Text("\(Calendar.current.component(.day, from: day.date))")
                    .font(.system(.subheadline).weight(isSelected || isToday ? .bold : .medium))
                    .foregroundStyle(isSelected ? .white : !enabled ? Theme.textDim.opacity(0.5) : isToday ? Theme.accent : .primary)
                    .frame(width: 34, height: 34)
                    .background { if isSelected { Circle().fill(Theme.gradient).padding(day.fraction == nil ? 0 : 4) } }
                    .overlay { if let f = day.fraction { DayRing(fraction: f) } }
                HStack(spacing: 2) {
                    ForEach(Array(day.marks.prefix(4).enumerated()), id: \.offset) { _, mark in
                        Circle().strokeBorder(mark.category.tint, lineWidth: mark.done ? 3 : 1.2).frame(width: 5.5, height: 5.5)
                    }
                    if day.isRest { Image(icon: "moon.fill").font(.system(size: 6)).foregroundStyle(Theme.textDim) }
                }
                .frame(height: 6)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background { if drag.target == day.date { RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.22)) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .sessionDropDay(day.date, drag)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("cell.\(DayKey.string(day.date))")
    }

    private var label: String {
        var parts = [day.date.formatted(.dateTime.weekday(.wide).month().day())]
        if let f = day.fraction { parts.append("\(Int(f * 100)) percent of goals") }
        parts += day.sessions.map { "\($0.name), \($0.completed ? "done" : "planned")" } + day.extras.map { "\($0.name), done" }
        if day.isRest { parts.append("rest day") }
        return parts.joined(separator: ", ")
    }
}
