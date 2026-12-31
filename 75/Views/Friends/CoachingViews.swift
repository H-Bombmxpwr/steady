import SwiftData
import SwiftUI

// MARK: - On the Friends screen

/// Who coaches me, and who I coach.
struct CoachingSection: View {
    let plan: Plan
    /// Both opened by the screen: a sheet hung on a section closes when its
    /// rows change, which choosing a coach does.
    let onApprove: (Friend) -> Void
    let onEnd: (String) -> Void
    let onProblem: (String) -> Void
    private var desk: CoachDesk { .shared }
    private var social: SocialService { .shared }
    @State private var working = false
    @State private var showingShares = false

    var body: some View {
        Section {
            if let coach = desk.coach {
                HStack(spacing: 12) {
                    FriendAvatar(name: coach.status.name, photo: coach.photo, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(coach.status.name) is your coach").font(.headline)
                        Text("Their workouts go straight on your calendar. You can skip any of them.")
                            .font(.caption).foregroundStyle(Theme.textDim)
                    }
                    Spacer(minLength: 0)
                    Menu {
                        if desk.shares != nil { Button("What \(coach.status.name) sees") { showingShares = true } }
                        Button("End coaching", role: .destructive) { onEnd(coach.status.name) }
                    } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36) }
                        .accessibilityLabel("Coaching options")
                        .accessibilityIdentifier("coach.options")
                }
                .sheet(isPresented: $showingShares) { NavigationStack { CoachSharesView(plan: plan, coach: coach.status.name) }.themedRoot() }
            }
            ForEach(desk.coached) { friend in
                NavigationLink { CoachCalendarView(plan: plan, friend: friend) } label: {
                    HStack(spacing: 12) {
                        FriendAvatar(name: friend.status.name, photo: friend.photo, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(friend.status.name).font(.headline)
                            Text(summary(friend)).font(.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                }
                .accessibilityIdentifier("coach.\(friend.status.name)")
            }
            ForEach(social.friends.filter { desk.isWaiting(on: $0.id) }) { friend in
                HStack {
                    Text("Waiting for \(friend.status.name) to answer").font(.subheadline)
                    Spacer()
                    Button("Take back") { run { await desk.stopCoaching(friend) } }.font(.footnote).buttonStyle(.borderless)
                }
            }
            if let friends = free, !friends.isEmpty {
                Menu {
                    Section("Plan their workouts") {
                        ForEach(friends) { f in Button("Offer to coach \(f.status.name)") { run { await desk.offer(to: f) } } }
                    }
                    if desk.coach == nil {
                        Section("Have them plan yours") {
                            ForEach(friends) { f in Button("Make \(f.status.name) my coach") { onApprove(f) } }
                        }
                    }
                } label: { Label("Coach a friend, or be coached", icon: "figure.strengthtraining.functional") }
                    .accessibilityIdentifier("coach.start")
            }
        } header: {
            Text("Coaching")
        } footer: {
            if desk.coach == nil, desk.coached.isEmpty {
                Text("A coach plans workouts on a friend's calendar and sees how they went. It starts only when the person being coached agrees, and either of you can end it.")
            }
        }
        .disabled(working)
    }

    /// Friends whose Steady is new enough, and who I'm not already coaching.
    private var free: [Friend]? {
        social.friends.filter { desk.canCoach($0) && !desk.coaches($0.id) && !desk.isWaiting(on: $0.id) && desk.coach?.id != $0.id }
    }

    private func summary(_ friend: Friend) -> String {
        guard let report = desk.report(for: friend.id) else { return "Their calendar will show when their app next opens" }
        let today = DayKey.string(Date())
        let from = DayKey.string(Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date())
        let week = report.days.filter { $0.day >= from && $0.day < today }.flatMap(\.sessions)
        let done = week.filter { $0.state == .done }.count
        return week.isEmpty ? "Nothing in the last week" : "\(done) of \(week.count) done in the last 7 days"
    }

    private func run(_ work: @escaping () async -> String?) {
        working = true
        Task {
            if let problem = await work() { onProblem(problem) } else { Haptics.success() }
            working = false
        }
    }
}

/// Offers to coach me, and a coach who's gone: both want an answer.
struct CoachAttentionRows: View {
    let plan: Plan
    /// Opened by the screen, whose sheet outlives the row.
    let onReview: (Friend) -> Void
    let onEnd: (String) -> Void
    private var desk: CoachDesk { .shared }

    var body: some View {
        ForEach(desk.offers) { friend in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    FriendAvatar(name: friend.status.name, photo: friend.photo, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(friend.status.name) wants to coach you").font(.headline)
                        Text("They'd plan workouts on your calendar.").font(.caption).foregroundStyle(Theme.textDim)
                    }
                }
                HStack(spacing: 10) {
                    Button("See what that means") { onReview(friend) }.buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("coach.review")
                    Button("No thanks") { Task { await desk.decline(friend) } }.buttonStyle(.bordered)
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.vertical, 4)
        }
        if let name = desk.formerCoach {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(name) isn't coaching you any more").font(.headline)
                Button("Choose what happens to their workouts") { onEnd(name) }.buttonStyle(.bordered)
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.vertical, 4)
        }
    }

    static var isEmpty: Bool { CoachDesk.shared.offers.isEmpty && CoachDesk.shared.formerCoach == nil }
}

struct EndCoachingDialog: ViewModifier {
    /// The coach's name while it's being asked.
    @Binding var name: String?
    let plan: Plan
    let onProblem: (String) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("End coaching with \(name ?? "your coach")?", isPresented: Binding(get: { name != nil }, set: { if !$0 { name = nil } }),
                                   titleVisibility: .visible) {
            Button("Keep the upcoming workouts") { end(keeping: true) }
            Button("Remove the upcoming workouts", role: .destructive) { end(keeping: false) }
        } message: {
            Text("They stop seeing your training. Workouts you've done stay either way.")
        }
    }

    private func end(keeping: Bool) {
        Task { if let problem = await CoachDesk.shared.endMine(keeping: keeping, plan: plan) { onProblem(problem) } }
    }
}

/// The one time you're asked: exactly what a coach can do and see.
struct ApproveCoachView: View {
    let plan: Plan
    let friend: Friend
    let onProblem: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var shares = CoachShares()
    private var onServer: Bool { SocialService.shared.server.isFriend(friend.id) || SocialService.demo }
    private var name: String { friend.status.name }

    var body: some View {
        PanelForm {
            Section {
                VStack(spacing: 10) {
                    FriendAvatar(name: name, photo: friend.photo, size: 84)
                    Text("\(name) as your coach").font(.title3.bold())
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section("What \(name) can do") {
                row("calendar.badge.plus", "Add, change, move, and remove the workouts they plan for you. They show on your calendar with \(name)'s name.")
                row("lock", "They can't change workouts you or anyone else put there, or anything you've logged.")
            }
            Section {
                row("list.bullet", "Your training calendar: every workout's name, type, time, and length, whether it was done or skipped, and your rest days, from four weeks back to six weeks ahead.")
                row("chart.bar", "For workouts they set: your sets, reps, and weights, your time and distance, and how hard it felt if you say.")
                row("eye.slash", onServer ? "Not your weight, heart rate, or photos, or anything else you don't turn on below." : "Not your food, weight, heart rate, calories, photos, or anything else.")
            } header: {
                Text("What \(name) can see")
            } footer: {
                Text("It's encrypted so that only the two of you can read it. You can end this any time under Friends, Train.")
            }
            if onServer {
                Section { CoachSharesRows(shares: $shares) } header: { Text("Also show them") } footer: {
                    Text("All off unless you turn them on. You can change these any time under Friends, Train.")
                }
            }
            if let coach = CoachDesk.shared.coach, coach.id != friend.id {
                Section { Label("This replaces \(coach.status.name) as your coach. Their upcoming workouts come off your calendar.", systemImage: "arrow.triangle.swap") }
            }
        }
        .themedForm()
        .navigationTitle("Coaching")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Agree") {
                    working = true
                    Task {
                        let problem = await CoachDesk.shared.approve(friend, plan: plan, shares: shares)
                        working = false
                        if let problem { onProblem(problem) } else { Haptics.success() }
                        dismiss()
                    }
                }
                .disabled(working)
                .accessibilityIdentifier("coach.agree")
            }
        }
    }

    private func row(_ icon: String, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(icon: icon).foregroundStyle(Theme.accent) }
    }
}

// MARK: - The coach's view of someone's training

struct CoachCalendarView: View {
    let plan: Plan
    let friend: Friend
    @Environment(\.dismiss) private var dismiss
    @State private var week = Date().startOfDay()
    @State private var editing: Editing?
    @State private var viewing: CoachedDay.Item?
    @State private var drag = SessionDrag()
    @State private var confirmEnd = false
    @State private var problem: String?
    @State private var tab = TrainingReport.Tab.training
    @State private var asked = false
    private var desk: CoachDesk { .shared }
    private let cal = Calendar.current

    private struct Editing: Identifiable { let id = UUID(); let date: Date; let session: CoachSession? }

    private var days: [CoachedDay] {
        guard let span = cal.dateInterval(of: .weekOfYear, for: week) else { return [] }
        return CoachedDay.build((0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: span.start) },
                                report: desk.report(for: friend.id), sessions: desk.sessions(for: friend.id))
    }

    var body: some View {
        let days = days
        let today = cal.startOfDay(for: Date())
        let first = days.first?.date ?? week, last = days.last?.date ?? week
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let report = desk.report(for: friend.id), tabs = report?.tabs ?? [.training]
                if tabs.count > 1 { TextTabs("Show", selection: $tab, options: tabs.map { ($0, $0.rawValue) }).accessibilityIdentifier("coach.tabs") }
                if tab == .food, tabs.contains(.food), let report { CoachFoodView(report: report) }
                else if tab == .sleep, let sleep = report?.sleep { CoachSleepView(sleep: sleep) }
                else {
                PeriodHeader(title: "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))",
                             canGoBack: first > (cal.date(byAdding: .day, value: -TrainingReport.daysBack, to: today) ?? today),
                             canGoForward: last < (cal.date(byAdding: .day, value: TrainingReport.daysAhead, to: today) ?? today)) { by in
                    week = cal.date(byAdding: .weekOfYear, value: by, to: week) ?? week
                }
                if desk.report(for: friend.id) == nil {
                    Text("\(friend.status.name)'s calendar will show here when their app next opens. You can plan ahead meanwhile.")
                        .font(.footnote).foregroundStyle(Theme.textDim)
                }
                DragTip(text: "Hold a workout you set, then drag it to another day.")
                VStack(spacing: 8) {
                    ForEach(days) { day in
                        TrainingDayRow(date: day.date, isRest: day.rest, items: day.items.map { row($0, day.date) }, drag: drag,
                                       showsAdd: day.date >= today, onOpenDay: nil,
                                       onOpen: { open($0, day) }, onDrop: { drop($0, day, $1) },
                                       addMenu: { Button { editing = Editing(date: day.date, session: nil) } label: { Label("Plan a workout", systemImage: "plus") } },
                                       itemMenu: { menu($0, day) })
                    }
                }
                Text("Workouts you set can be changed until they're done. “On its way” means \(friend.status.name)'s phone hasn't picked up your last change yet.")
                    .font(.caption2).foregroundStyle(Theme.textDim)
                if report != nil, tabs.count < 3, SocialService.shared.server.isFriend(friend.id) {
                    Button(asked ? "Asked \(friend.status.name)" : "Ask to see their meals and sleep") {
                        asked = true
                        Task { problem = await SocialService.shared.send(.cheer, text: "Could I see your meals and sleep too? You choose what, under Friends, Train 🍽️", to: friend.id, topic: .coach) }
                    }
                    .font(.footnote.weight(.semibold)).disabled(asked).accessibilityIdentifier("coach.askMeals")
                }
                }
            }
            .padding()
            .sessionDragArea(drag)
        }
        .brandBackground()
        .navigationTitle(friend.status.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu { Button("Stop coaching \(friend.status.name)", role: .destructive) { confirmEnd = true } } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("Coaching options")
            }
        }
        .sheet(item: $editing) { e in
            CoachSessionSheet(plan: plan, name: friend.status.name, date: e.date, session: e.session) { desk.put($0, for: friend) }
        }
        .sheet(item: $viewing) { item in
            NavigationStack { CoachResultView(item: item, name: friend.status.name) }
                .presentationDetents([.medium, .large])
                .themedRoot()
        }
        .confirmationDialog("Stop coaching \(friend.status.name)?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Stop coaching", role: .destructive) {
                Task { if let failed = await desk.stopCoaching(friend) { problem = failed } else { dismiss() } }
            }
        } message: {
            Text("You'll stop seeing their training. They choose whether to keep the workouts you'd planned.")
        }
        .refreshable { await SocialService.shared.refresh(fresh: true) }
        .onDisappear { desk.finishEditing(friend) }
        .onChange(of: desk.problem) { _, new in if let new { problem = new } }
        .friendProblem($problem)
    }

    private func row(_ item: CoachedDay.Item, _ date: Date) -> TrainingRowItem {
        let s = item.session
        let category = WorkoutCategory(rawValue: s.category) ?? .other
        let intensity = (WorkoutIntensity(rawValue: s.intensity) ?? .moderate).label
        var detail = "\(s.minutes) min · \(intensity)"
        if s.state == .missed { detail += " · not done" }
        if let effort = s.result?.effort { detail += " · felt \(effort)/10" }
        return TrainingRowItem(id: "\(DayKey.string(date))|\(item.id)", name: s.name, detail: detail, category: category,
                               done: s.state == .done, skipped: s.state == .skipped, movable: item.mine != nil,
                               from: item.pending ? "on its way" : s.coachID == nil ? "theirs" : nil)
    }

    private func find(_ row: TrainingRowItem, _ day: CoachedDay) -> CoachedDay.Item? {
        day.items.first { "\(DayKey.string(day.date))|\($0.id)" == row.id }
    }

    private func open(_ row: TrainingRowItem, _ day: CoachedDay) {
        guard let item = find(row, day) else { return }
        if let mine = item.mine { editing = Editing(date: day.date, session: mine) } else { viewing = item }
    }

    private func drop(_ row: TrainingRowItem, _ day: CoachedDay, _ to: Date) {
        guard var mine = find(row, day)?.mine else { return }
        mine.day = DayKey.string(to)
        change("Moved \(mine.name)") { desk.put(mine, for: friend) }
    }

    @ViewBuilder
    private func menu(_ row: TrainingRowItem, _ day: CoachedDay) -> some View {
        if let item = find(row, day) {
            if let mine = item.mine {
                Button { editing = Editing(date: day.date, session: mine) } label: { Label("Change", systemImage: "pencil") }
                Button {
                    var copy = mine
                    copy.id = UUID().uuidString
                    copy.rev = 1
                    copy.day = DayKey.date(mine.day).flatMap { cal.date(byAdding: .day, value: 7, to: $0) }.map { DayKey.string($0) } ?? mine.day
                    change("Copied to next week") { desk.put(copy, for: friend) }
                } label: { Label("Copy to next week", systemImage: "doc.on.doc") }
                Button(role: .destructive) { change("Removed \(mine.name)") { desk.remove(mine.id, for: friend) } } label: { Label("Remove", systemImage: "trash") }
            } else {
                Button { viewing = item } label: { Label("See details", systemImage: "info.circle") }
            }
        }
    }

    private func change(_ name: String, _ work: () -> Void) {
        let before = desk.sessions(for: friend.id)
        withAnimation(.snappy) { work() }
        Haptics.success()
        UndoCenter.shared.add(.plan, name: name) { desk.replaceAll(before, for: friend) }
    }
}

/// How one session went.
private struct CoachResultView: View {
    let item: CoachedDay.Item
    let name: String
    @Environment(\.dismiss) private var dismiss
    private var status: String {
        switch item.session.state {
        case .planned: "Planned"
        case .done: "Done"
        case .skipped: "Skipped"
        case .missed: "Not done"
        }
    }

    var body: some View {
        let s = item.session
        PanelForm {
            Section {
                LabeledContent("Planned", value: "\(s.minutes) min, \((WorkoutIntensity(rawValue: s.intensity) ?? .moderate).label.lowercased())")
                LabeledContent("Status", value: status)
            }
            if let r = s.result {
                Section("How it went") {
                    LabeledContent("Time", value: "\(r.minutes) min")
                    if let miles = r.miles { LabeledContent("Distance", value: Units.distance(miles, 0...2)) }
                    ForEach(r.liftLines, id: \.self) { Text($0) }
                }
                if r.effort != nil || r.note?.isEmpty == false {
                    Section("How it felt") {
                        if let effort = r.effort { LabeledContent("Effort", value: "\(effort) out of 10, \(Effort.word(effort).lowercased())") }
                        if let note = r.note, !note.isEmpty { Text("“\(note)”") }
                    }
                }
            } else if s.coachID == nil {
                Section { Text("\(name) planned this one, so you see that it's there and whether it was done.").font(.footnote).foregroundStyle(Theme.textDim) }
            }
        }
        .themedForm()
        .navigationTitle(s.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// Plan a session for someone, or change one.
private struct CoachSessionSheet: View {
    let plan: Plan
    let name: String
    let date: Date
    let session: CoachSession?
    let onSave: (CoachSession) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var when = Date()
    @State private var minutes = 45
    @State private var category: WorkoutCategory = .cardio
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var notes = ""
    @State private var workout: SharedWorkout?
    @State private var preset: WorkoutPreset?
    @State private var weights = false
    @State private var picking = false

    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    if plan.presets.contains(where: { !$0.isRestDay }) {
                        Button { picking = true } label: { Label(workout == nil ? "Use one of my workouts" : "Use a different workout", icon: "list.bullet") }
                            .accessibilityIdentifier("coach.pick")
                    }
                    TextField("Name (e.g. Easy Run)", text: $title).accessibilityIdentifier("coach.name")
                    DatePicker("When", selection: $when, in: Calendar.current.startOfDay(for: Date())...)
                    Stepper("Length: \(minutes) min", value: $minutes, in: 5...480, step: 5)
                }
                Section {
                    Picker("Type", selection: $category) {
                        ForEach(WorkoutCategory.allCases) { Label($0.label, icon: $0.icon).tag($0) }
                    }
                }
                Section("How hard") { IntensityRows(intensity: $intensity) }
                if let workout, !workout.exercises.isEmpty {
                    Section("Exercises") {
                        ForEach(Array(workout.exercises.enumerated()), id: \.offset) { _, e in
                            LabeledContent(e.name, value: "\(e.sets)×\(e.reps)" + (e.weightLbs.map { $0 > 0 ? " @ \(Units.lift($0))" : "" } ?? ""))
                        }
                        if let preset, preset.exercises.contains(where: { ($0.weightLbs ?? 0) > 0 }) {
                            Toggle("Include my weights", isOn: $weights)
                        }
                    }
                }
                Section("Notes for \(name)") {
                    TextField("Warm up 10 min, then…", text: $notes, axis: .vertical).lineLimit(3...8)
                }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle(session == nil ? "Plan a Workout" : "Change Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(session == nil ? "Add" : "Save") { save() }.disabled(clean.isEmpty).accessibilityIdentifier("coach.save")
                }
            }
            .sheet(isPresented: $picking) {
                PresetPickerSheet(plan: plan) { picked in
                    preset = picked
                    title = picked.name
                    minutes = max(5, picked.defaultMinutes)
                    category = picked.category
                    workout = SharedWorkout(picked, weights: weights, notes: false)
                }
            }
            .onChange(of: weights) { _, on in if let preset { workout = SharedWorkout(preset, weights: on, notes: false) } }
        }
        .themedRoot()
        .onAppear(perform: load)
    }

    private func load() {
        let cal = Calendar.current
        guard let s = session else {
            when = cal.date(bySettingHour: 7, minute: 0, second: 0, of: date) ?? date
            if when < Date() { when = cal.date(bySettingHour: min(23, cal.component(.hour, from: Date()) + 1), minute: 0, second: 0, of: date) ?? date }
            return
        }
        title = s.name
        when = cal.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: DayKey.date(s.day) ?? date) ?? date
        minutes = s.minutes
        category = WorkoutCategory(rawValue: s.category) ?? .other
        intensity = WorkoutIntensity(rawValue: s.intensity) ?? .moderate
        notes = s.notes ?? ""
        workout = s.workout
    }

    private func save() {
        let t = Calendar.current.dateComponents([.hour, .minute], from: when)
        // Under the session's name, so it opens with its exercises on their side.
        var sent = workout
        sent?.name = clean
        let note = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        onSave(CoachSession(id: session?.id ?? UUID().uuidString, day: DayKey.string(when), name: clean, minutes: minutes,
                            hour: t.hour ?? 7, minute: t.minute ?? 0, category: category.rawValue, intensity: intensity.rawValue,
                            notes: note.isEmpty ? nil : note, workout: sent, rev: session?.rev ?? 1))
        Haptics.success()
        dismiss()
    }
}

// MARK: - How it felt

enum Effort {
    static func word(_ n: Int) -> String {
        switch n {
        case ...2: "Very easy"
        case 3...4: "Easy"
        case 5...6: "Somewhat hard"
        case 7...8: "Hard"
        case 9: "Very hard"
        default: "All out"
        }
    }
}

/// How hard a finished workout felt, and a line about it, for the coach who set it.
struct EffortSheet: View {
    let log: WorkoutLog
    let coach: String
    let onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var effort = 5.0
    @State private var note = ""

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    VStack(spacing: 6) {
                        Text("\(Int(effort))").font(Theme.readout(44))
                        Text(Effort.word(Int(effort))).foregroundStyle(Theme.textDim)
                        Slider(value: $effort, in: 1...10, step: 1) { Text("Effort") }.accessibilityIdentifier("effort.slider")
                    }
                    .frame(maxWidth: .infinity)
                }
                Section { TextField("Anything to tell \(coach)?", text: $note, axis: .vertical).lineLimit(2...5) }
            }
            .themedForm()
            .keyboardDoneButton()
            .navigationTitle("How did it feel?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Skip") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        log.effort = Int(effort)
                        let clean = note.trimmingCharacters(in: .whitespacesAndNewlines)
                        log.effortNote = clean.isEmpty ? nil : String(clean.prefix(500))
                        onSave()
                        Haptics.success()
                        dismiss()
                    }
                    .accessibilityIdentifier("effort.save")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .themedRoot()
        .onAppear {
            effort = Double(log.effort ?? 5)
            note = log.effortNote ?? ""
        }
    }
}
