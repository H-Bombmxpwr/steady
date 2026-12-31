import SwiftData
import SwiftUI

// Workouts and training sessions between friends, shared badges, and the
// week in review.

extension FriendOffer {
    var categoryIcon: String { (WorkoutCategory(rawValue: category) ?? .other).icon }
    var whenText: String {
        startsAt?.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute()) ?? ""
    }
}

// MARK: - On the Friends screen

/// What friends have sent that needs an answer, then what's agreed or sent.
struct FriendTrainingSection: View {
    let plan: Plan
    let onOpen: (FriendOffer) -> Void
    let onPlan: () -> Void
    let onProblem: (String) -> Void
    /// Only sessions friends have invited me to.
    var invitesOnly = false

    var body: some View {
        Section("Train with friends") {
            FriendTrainingRows(plan: plan, onOpen: onOpen, onProblem: onProblem, invitesOnly: invitesOnly)
            if !invitesOnly {
                Button(action: onPlan) { Label("Plan a session together", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier("friends.train")
            }
        }
    }
}

struct FriendTrainingRows: View {
    let plan: Plan
    let onOpen: (FriendOffer) -> Void
    let onProblem: (String) -> Void
    var invitesOnly = false
    /// Only what I haven't answered, for the feed.
    var unansweredOnly = false
    private var social: SocialService { .shared }
    @State private var working: String?
    /// Answered just now, so the row stays to say so.
    @State private var justAnswered: Set<String> = []

    var body: some View {
        let mine = social.offers.filter { $0.fromID == social.myID }
        let theirs = social.offers.filter { $0.fromID != social.myID && $0.isSession }
        ForEach(invitesOnly ? [] : social.openWorkouts) { offer in
            Button { onOpen(offer) } label: {
                row(offer, "\(offer.fromName) sent you a workout",
                    "\(offer.minutes) min · \(offer.workout?.exercises.count ?? 0) exercises")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("offer.workout")
        }
        ForEach(unansweredOnly ? theirs.filter { social.answer(to: $0.id) == nil || justAnswered.contains($0.id) } : theirs) { invitation($0) }
        if !invitesOnly, !unansweredOnly { ForEach(mine) { sent($0) } }
    }

    private func row(_ offer: FriendOffer, _ caption: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            SectionIcon(systemImage: offer.categoryIcon, size: 38, tint: Theme.workoutTint)
            VStack(alignment: .leading, spacing: 2) {
                Text(offer.name).font(.headline)
                Text(caption).font(.subheadline)
                Text(detail).font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func invitation(_ offer: FriendOffer) -> some View {
        let answer = social.answer(to: offer.id)
        VStack(alignment: .leading, spacing: 10) {
            row(offer, offer.isCancelled ? "\(offer.fromName) called this off" : "With \(offer.fromName)",
                "\(offer.whenText) · \(offer.minutes) min")
            if offer.isCancelled {
                if plan.plannedSession(for: offer.id) != nil {
                    Button("Take it off my Day Plan") { withAnimation { social.unplan(offer, from: plan) } }
                        .buttonStyle(.bordered)
                }
            } else {
                HStack(spacing: 10) {
                    Button { respond(.yes, offer) } label: { Text(answer == .yes ? "You're in" : "I'm in") }
                        .buttonStyle(.borderedProminent)
                        .disabled(answer == .yes)
                        .accessibilityIdentifier("offer.yes")
                    Button("Can't make it") { respond(.no, offer) }
                        .buttonStyle(.bordered)
                        .disabled(answer == .no)
                }
                .font(.subheadline.weight(.semibold))
                .disabled(working == offer.id)
                if answer == .yes {
                    Text("It's on your Day Plan.").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func sent(_ offer: FriendOffer) -> some View {
        row(offer, offer.isCancelled ? "You called this off" : offer.isSession ? offer.whenText : "Workout you sent", standing(offer))
            .swipeActions {
                if !offer.isSession {
                    Button("Take back", role: .destructive) { run(offer) { await social.withdraw(offer) } }
                } else if !offer.isCancelled {
                    Button("Call off", role: .destructive) {
                        run(offer) {
                            let problem = await social.cancel(offer)
                            if problem == nil { social.unplan(offer, from: plan) }
                            return problem
                        }
                    }
                }
            }
    }

    /// "Riley: in · Jo: no answer yet"
    private func standing(_ offer: FriendOffer) -> String {
        offer.to.compactMap { id in
            guard let name = social.friends.first(where: { $0.id == id })?.status.name else { return nil }
            let said = switch social.answer(to: offer.id, from: id) {
            case .yes: offer.isSession ? "in" : "added it"
            case .no: offer.isSession ? "can't" : "passed"
            case nil: "no answer yet"
            }
            return "\(name): \(said)"
        }.joined(separator: " · ")
    }

    private func respond(_ answer: FriendReply.Answer, _ offer: FriendOffer) {
        justAnswered.insert(offer.id)
        run(offer) {
            let problem = await social.reply(answer, about: offer.id)
            if problem == nil {
                Haptics.success()
                if answer == .no { social.unplan(offer, from: plan) }
            }
            return problem
        }
    }

    private func run(_ offer: FriendOffer, _ work: @escaping () async -> String?) {
        working = offer.id
        Task {
            if let problem = await work() { onProblem(problem) }
            working = nil
        }
    }
}

// MARK: - A workout someone sent

struct ReceivedWorkoutView: View {
    let plan: Plan
    let offer: FriendOffer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var schedule = false
    @State private var date = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0,
                                                    of: Date().addingTimeInterval(86400)) ?? Date()

    var body: some View {
        PanelForm {
            if let workout = offer.workout {
                Section {
                    LabeledContent("From", value: offer.fromName)
                    LabeledContent("Length", value: "\(workout.minutes) min")
                }
                if !workout.exercises.isEmpty {
                    Section("Exercises") {
                        ForEach(Array(workout.exercises.enumerated()), id: \.offset) { _, e in
                            LabeledContent(e.name, value: "\(e.sets)×\(e.reps)"
                                           + (e.weightLbs.map { $0 > 0 ? " @ \(Units.lift($0))" : "" } ?? ""))
                        }
                    }
                }
                if let notes = workout.notes, !notes.isEmpty { Section("Notes") { Text(notes).font(.footnote) } }
                Section {
                    Toggle("Also put it on my Day Plan", isOn: $schedule.animation())
                    if schedule { DatePicker("When", selection: $date, in: Calendar.current.startOfDay(for: Date())...) }
                } footer: {
                    Text("It goes in All Workouts, yours to edit.")
                }
                Section {
                    Button("No thanks", role: .destructive) {
                        SocialService.shared.settle(offer, .no)
                        dismiss()
                    }
                }
            }
        }
        .themedForm()
        .navigationTitle(offer.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Add") { add() }.accessibilityIdentifier("offer.add") }
        }
    }

    private func add() {
        guard let workout = offer.workout else { return }
        let preset = plan.addSharedWorkout(workout, from: offer.fromName)
        if schedule { plan.planSession(offer, at: date, name: preset.name, with: "From \(offer.fromName)") }
        try? context.save()
        SocialService.shared.settle(offer, .yes)
        Haptics.success()
        dismiss()
    }
}

// MARK: - Choosing friends

struct FriendPickerRows: View {
    @Binding var selected: Set<String>

    var body: some View {
        ForEach(SocialService.shared.friends) { friend in
            Button {
                if selected.contains(friend.id) { selected.remove(friend.id) } else { selected.insert(friend.id) }
            } label: {
                HStack {
                    FriendAvatar(name: friend.status.name, photo: friend.photo, size: 30)
                    Text(friend.status.name).foregroundStyle(Color.primary)
                    Spacer()
                    if selected.contains(friend.id) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
            }
            .accessibilityAddTraits(selected.contains(friend.id) ? .isSelected : [])
            .accessibilityIdentifier("pick.\(friend.status.name)")
        }
    }
}

// MARK: - Sending a workout

struct SendWorkoutView: View {
    let preset: WorkoutPreset
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var weights = false
    @State private var notes = false
    @State private var sending = false
    @State private var problem: String?

    private var hasWeights: Bool { preset.exercises.contains { ($0.weightLbs ?? 0) > 0 } }
    private var hasNotes: Bool { !(preset.notes ?? "").isEmpty }

    var body: some View {
        PanelForm {
            Section("Send to") { FriendPickerRows(selected: $selected) }
            Section {
                LabeledContent(preset.name, value: "\(preset.defaultMinutes) min")
                if !preset.exercises.isEmpty { LabeledContent("Exercises, sets, and reps", value: "\(preset.exercises.count)") }
                if hasWeights { Toggle("Include my weights", isOn: $weights) }
                if hasNotes { Toggle("Include notes", isOn: $notes) }
            } header: {
                Text("What they get")
            } footer: {
                Text("Only the friends you pick are shown it, and it's removed after a month or two." + SendWorkoutCloud.note)
            }
        }
        .themedForm()
        .navigationTitle("Send Workout")
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Send") { send() }.disabled(selected.isEmpty || sending)
            }
        }
    }

    private func send() {
        sending = true
        let offer = FriendOffer(id: UUID().uuidString, fromID: "", fromName: "", to: Array(selected), createdAt: Date(),
                                name: preset.name, minutes: preset.defaultMinutes, category: preset.categoryRaw,
                                intensity: WorkoutIntensity.moderate.rawValue,
                                workout: SharedWorkout(preset, weights: weights, notes: notes))
        Task {
            problem = await SocialService.shared.send(offer: offer)
            sending = false
            guard problem == nil else { return }
            Haptics.success()
            dismiss()
        }
    }
}

// MARK: - Planning a session together

struct TrainTogetherView: View {
    let plan: Plan
    @State var selected: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var preset: WorkoutPreset?
    @State private var category: WorkoutCategory = .cardio
    @State private var intensity: WorkoutIntensity = .moderate
    @State private var minutes = 45
    @State private var date = Calendar.current.nextDate(after: Date().addingTimeInterval(3600), matching: DateComponents(minute: 0),
                                                        matchingPolicy: .nextTime) ?? Date()
    @State private var sending = false
    @State private var problem: String?

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var library: [WorkoutPreset] {
        plan.presets.filter { !$0.isRestDay }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        PanelForm {
            Section {
                TextField("Name (e.g. Saturday Ride)", text: $name).accessibilityIdentifier("train.name")
                if !library.isEmpty {
                    Picker("Use one of my workouts", selection: $preset) {
                        Text("None").tag(WorkoutPreset?.none)
                        ForEach(library) { Text($0.name).tag(WorkoutPreset?.some($0)) }
                    }
                }
                DatePicker("When", selection: $date, in: Date()...)
                Stepper("Length: \(minutes) min", value: $minutes, in: 5...480, step: 5)
                Picker("Type", selection: $category) {
                    ForEach(WorkoutCategory.allCases) { Label($0.label, icon: $0.icon).tag($0) }
                }
                Picker("Intensity", selection: $intensity) {
                    ForEach(WorkoutIntensity.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                if preset != nil { Text("They get its exercises, sets, and reps, without your weights or notes.") }
            }
            Section {
                FriendPickerRows(selected: $selected)
            } header: {
                Text("Invite")
            } footer: {
                Text("It goes on your Day Plan as soon as someone says yes, and on theirs when they do. Only the friends you pick are shown it." + SendWorkoutCloud.note)
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Train Together")
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .onChange(of: preset) { _, picked in
            guard let picked else { return }
            name = picked.name
            minutes = picked.defaultMinutes
            category = picked.category
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Invite") { send() }.disabled(cleanName.isEmpty || selected.isEmpty || sending)
            }
        }
    }

    private func send() {
        sending = true
        var workout = preset.map { SharedWorkout($0, weights: false, notes: false) }
        // So opening the session finds these exercises on their side too.
        workout?.name = cleanName
        let offer = FriendOffer(id: UUID().uuidString, fromID: "", fromName: "", to: Array(selected), createdAt: Date(),
                                name: cleanName, minutes: minutes, category: category.rawValue, intensity: intensity.rawValue,
                                workout: workout, startsAt: date)
        Task {
            problem = await SocialService.shared.send(offer: offer)
            sending = false
            guard problem == nil else { return }
            Haptics.success()
            dismiss()
        }
    }
}

// MARK: - The week in review

struct WeeklyRecapSection: View {
    let recap: WeeklyRecap
    let myID: String?

    var body: some View {
        Section("Last week") {
            line("crown.fill", "\(who(recap.top)) led the week", "\(recap.top.value) pts")
            if let i = recap.improved { line("arrow.up.right", "\(who(i)) improved most", "+\(i.value) pts") }
            if let s = recap.streak { line("flame.fill", "Longest streak: \(who(s))", "\(s.value) days") }
            ForEach(recap.results) { r in
                line("trophy.fill", "\(r.winners(myID: myID)) won \(r.title.lowercased())", r.score)
            }
        }
    }

    private func who(_ line: WeeklyRecap.Line) -> String { line.id == myID ? "You" : line.name }

    private func line(_ icon: String, _ text: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Image(icon: icon).foregroundStyle(Theme.warn).frame(width: 22)
            Text(text).font(.subheadline)
            Spacer(minLength: 8)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Badges

/// Choose which earned badges friends see. Off until you turn one on.
struct ShareMilestonesSection: View {
    let plan: Plan
    let profile: UserProfile
    let onChange: () -> Void
    @State private var earned: [Milestone] = []
    @AppStorage(SocialService.shareNewBadgesKey) private var shareNew = false

    var body: some View {
        let shared = SocialService.shared.sharedMilestones
        Section {
            Toggle("Share new badges as I earn them", isOn: $shareNew)
                .accessibilityIdentifier("friends.shareNewBadges")
            if earned.isEmpty {
                Text("Badges you earn show up here to share.").foregroundStyle(Theme.textDim)
            }
            ForEach(Milestone.Group.allCases.filter { g in earned.contains { $0.group == g } }) { group in
                let badges = earned.filter { $0.group == group }
                DisclosureGroup {
                    ForEach(badges) { badge in
                        Toggle(isOn: Binding(get: { shared.contains(badge.id) }, set: {
                            SocialService.shared.setMilestone(badge.id, shared: $0)
                            onChange()
                        })) {
                            Label { Text(badge.label) } icon: { Image(icon: badge.icon).foregroundStyle(badge.tint) }
                        }
                    }
                } label: {
                    HStack {
                        Text(group.label)
                        Spacer()
                        Text("\(badges.filter { shared.contains($0.id) }.count) of \(badges.count)").foregroundStyle(Theme.textDim)
                    }
                }
            }
        } header: {
            Text("Badges friends can see")
        } footer: {
            Text("Weight badges are never offered.")
        }
        .onAppear {
            let now = Milestone.all(plan: plan, targets: TargetBook(profile: profile, plan: plan)).filter { $0.earned && $0.canShare }
            // One already shared stays listed after its streak ends, to turn off.
            let kept = shared.filter { id in !now.contains { $0.id == id } }.compactMap(Milestone.badge)
            earned = now + kept
        }
    }
}

extension View {
    func friendProblem(_ problem: Binding<String?>) -> some View {
        alert("That didn't work", isPresented: Binding(get: { problem.wrappedValue != nil },
                                                       set: { if !$0 { problem.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem.wrappedValue ?? "")
        }
    }
}

/// True only until every friend has moved over from iCloud.
enum SendWorkoutCloud {
    @MainActor static var note: String {
        SocialService.shared.cloudMatters ? " While some of your friends are still on iCloud, a copy is kept there, where all of them could read it." : ""
    }
}
