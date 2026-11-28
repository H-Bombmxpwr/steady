import PhotosUI
import SwiftUI

// MARK: - Shared pieces

extension DailyGoal {
    var tint: Color {
        switch self {
        case .calories: Theme.foodTint
        case .protein: Theme.workoutTint
        case .water: Theme.waterTint
        case .photo: Theme.photoTint
        case .workout: Theme.weightTint
        case .supplements: Theme.supplementTint
        }
    }
}

/// Round photo (or initial) with an optional ring of the day's progress.
struct FriendAvatar: View {
    let name: String
    let photo: Data?
    var size: CGFloat = 44
    var progress: Double? = nil

    var body: some View {
        ZStack {
            if let progress {
                Circle().stroke(Theme.surface2, lineWidth: 3)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(progress >= 1 ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.gradient),
                            style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Group {
                if let photo, let image = UIImage(data: photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(String(name.first ?? "?").uppercased())
                        .font(.system(size: size * 0.42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.gradient)
                }
            }
            .clipShape(Circle())
            .padding(progress == nil ? 0 : 5)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// One small ring per goal the person tracks.
struct GoalDots: View {
    let goals: [GoalProgress]
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: 5) {
            ForEach(goals, id: \.goal) { g in
                ZStack {
                    Circle().stroke(g.goal.tint.opacity(0.22), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: min(1, g.progress))
                        .stroke(g.met ? g.goal.tint : g.goal.tint.opacity(0.6),
                                style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    if g.met {
                        Image(systemName: "checkmark")
                            .font(.system(size: size * 0.42, weight: .heavy))
                            .foregroundStyle(g.goal.tint)
                    }
                }
                .frame(width: size, height: size)
                .accessibilityLabel("\(g.goal.label) \(g.met ? "done" : "\(Int(g.progress * 100)) percent")")
            }
        }
    }
}

private struct StreakBadge: View {
    let days: Int
    var body: some View {
        Label("\(days)", systemImage: "flame.fill")
            .font(.caption.bold())
            .foregroundStyle(Theme.warn)
            .labelStyle(.titleAndIcon)
            .accessibilityLabel("\(days) day streak")
    }
}

// MARK: - In-app banner

/// Slides down when a cheer or nudge arrives while the app is open; goes
/// away on its own after a few seconds, or on a tap.
struct FriendMessageBanner: View {
    let message: CheerMessage
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 12) {
                Image(systemName: message.kind.icon)
                    .font(.title3)
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.kind == .nudge ? "\(message.fromName) nudged you"
                         : message.kind == .challenge ? "\(message.fromName) challenged you"
                         : "\(message.fromName) cheered you on")
                        .font(.subheadline.bold())
                    Text(message.text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Dismisses")
        .task(id: message.id) {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            onDismiss()
        }
    }
}

extension CheerMessage.Kind {
    var icon: String {
        switch self {
        case .cheer: "hands.clap.fill"
        case .nudge: "hand.point.right.fill"
        case .challenge: "trophy.fill"
        }
    }
}

// MARK: - Dashboard card

/// A row of friends' faces, each ringed with how far through today's goals
/// they are. Opens the Friends screen. Shown on every dashboard.
struct FriendsCard: View {
    let plan: Plan
    let profile: UserProfile
    private var social: SocialService { .shared }

    var body: some View {
        NavigationLink {
            FriendsView(plan: plan, profile: profile)
        } label: {
            Card(title: "Friends", icon: "person.2.fill", tint: Theme.accent) {
                if !social.enabled {
                    HStack(spacing: 10) {
                        Text("Add friends and keep each other honest — see who's closed their goals today.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textDim)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                    }
                } else if social.friends.isEmpty {
                    HStack {
                        Label("Invite a friend", systemImage: "person.crop.circle.badge.plus")
                            .font(.subheadline.bold())
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                    }
                } else {
                    let today = DayKey.string(Date())
                    HStack(spacing: 14) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(social.friends) { friend in
                                    VStack(spacing: 4) {
                                        FriendAvatar(name: friend.status.name, photo: friend.photo, size: 50,
                                                     progress: friend.status.todayFraction(today: today))
                                        Text(friend.status.name)
                                            .font(.caption2)
                                            .lineLimit(1)
                                            .frame(maxWidth: 56)
                                    }
                                }
                            }
                        }
                        Image(systemName: "chevron.right").foregroundStyle(Theme.textDim)
                    }
                }
                // The newest cheer or nudge you haven't opened Friends to see.
                if social.enabled, let message = social.latestUnread {
                    HStack(spacing: 8) {
                        Image(systemName: message.kind.icon).foregroundStyle(Theme.accent)
                        Text("\(message.fromName): ").font(.footnote.bold())
                            + Text(message.text).font(.footnote)
                        Spacer(minLength: 0)
                        if social.unreadCount > 1 {
                            Text("+\(social.unreadCount - 1)")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Theme.danger))
                                .foregroundStyle(.white)
                        }
                    }
                    .lineLimit(2)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.accent.opacity(0.1)))
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("friends.card")
    }
}

// MARK: - Friends screen

struct FriendsView: View {
    let plan: Plan
    let profile: UserProfile
    private var social: SocialService { .shared }

    @State private var showSettings = false
    @State private var showNewChallenge = false

    /// My own status for the leaderboard — always complete, whatever I share.
    private var me: FriendStatus {
        FriendStatus.build(plan: plan, profile: profile, name: social.name.isEmpty ? "Me" : social.name,
                           shareGoals: true, shareStreak: true,
                           challenges: social.challenges, myID: social.myID)
    }

    var body: some View {
        Group {
            if social.enabled {
                content
            } else {
                FriendsSetupView(plan: plan, profile: profile)
            }
        }
        .navigationTitle("Friends")
        .background(Theme.background.ignoresSafeArea())
    }

    private var content: some View {
        let today = DayKey.string(Date())
        let me = me
        return List {
            if let error = social.lastError {
                Section {
                    Label(error, systemImage: "exclamationmark.icloud").foregroundStyle(Theme.warn)
                }
            }

            Section {
                HStack(spacing: 12) {
                    FriendAvatar(name: me.name, photo: social.myPhoto, size: 50,
                                 progress: me.todayFraction(today: today))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("You").font(.headline)
                        GoalDots(goals: me.goals)
                    }
                    Spacer()
                    if let streak = me.streak, streak > 0 { StreakBadge(days: streak) }
                }
                if let url = social.shareURL {
                    ShareLink(item: url,
                              subject: Text("Be my Steady friend"),
                              message: Text("Let's keep each other on track — tap to add me as a friend on Steady.")) {
                        Label("Invite a friend", systemImage: "person.crop.circle.badge.plus")
                    }
                } else if social.lastError != nil {
                    Label("Your invite link isn't available yet — see the note above. You can still accept a friend's invite.",
                          systemImage: "link.badge.plus")
                        .font(.footnote)
                        .foregroundStyle(Theme.textDim)
                } else {
                    HStack {
                        ProgressView()
                        Text("Setting up your invite link…").foregroundStyle(Theme.textDim)
                    }
                }
            }

            if !social.inbox.isEmpty {
                Section("Cheers") {
                    ForEach(social.inbox.prefix(5)) { message in
                        HStack(alignment: .top) {
                            Image(systemName: message.kind.icon).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(message.fromName).font(.subheadline.bold())
                                Text(message.text).font(.subheadline)
                            }
                            Spacer()
                            Text(message.sentAt, style: .relative)
                                .font(.caption2).foregroundStyle(Theme.textDim)
                        }
                    }
                }
            }

            Section {
                if social.friends.isEmpty {
                    Text("No friends yet. Send your invite link — once they tap it, you'll see each other here.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textDim)
                }
                ForEach(social.friends) { friend in
                    NavigationLink {
                        FriendDetailView(friend: friend)
                    } label: {
                        FriendRow(friend: friend, today: today)
                    }
                }
                if !social.waitingOn.isEmpty {
                    let names = ListFormatter.localizedString(byJoining: social.waitingOn)
                    Label {
                        Text("\(names) accepted your invite, but you haven't joined theirs yet. Ask them to send you their invite link — tap it and you'll see each other.")
                            .font(.footnote)
                    } icon: {
                        Image(systemName: "hourglass").foregroundStyle(Theme.warn)
                    }
                }
            } header: {
                Text("Today")
            }

            if !social.friends.isEmpty {
                LeaderboardSection(me: me, friends: social.friends)
                ChallengesSection(me: me, myID: social.myID, friends: social.friends,
                                  showNew: $showNewChallenge)
            }

            PointsExplainerSection()
        }
        .scrollContentBackground(.hidden)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Pull-to-refresh does the same; this is the one people find.
                if social.refreshing {
                    ProgressView()
                } else {
                    Button {
                        Task { await sync() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("Refresh friends")
                    .accessibilityIdentifier("friends.refresh")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Friends settings")
            }
        }
        .refreshable { await sync() }
        .task {
            await sync()
            social.markInboxRead()
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack { SocialSettingsView(plan: plan, profile: profile) }.themedRoot()
        }
        .sheet(isPresented: $showNewChallenge) {
            NavigationStack {
                NewChallengeView(plan: plan, friends: social.friends) {
                    // So my side of a new workout challenge shows straight away.
                    Task { await social.publish(plan: plan, profile: profile) }
                }
            }
            .themedRoot()
        }
    }

    private func sync() async {
        await social.publish(plan: plan, profile: profile)
        await social.refresh()
        // A workout challenge that just arrived means sharing those numbers
        // now; unchanged, this second publish is a no-op.
        await social.publish(plan: plan, profile: profile)
    }

    private func icon(for kind: CheerMessage.Kind) -> String {
        switch kind {
        case .cheer: "hands.clap.fill"
        case .nudge: "hand.point.right.fill"
        case .challenge: "trophy.fill"
        }
    }
}

private struct FriendRow: View {
    let friend: Friend
    let today: String

    var body: some View {
        let status = friend.status
        HStack(spacing: 12) {
            FriendAvatar(name: status.name, photo: friend.photo, size: 46,
                         progress: status.todayFraction(today: today))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(status.name).font(.headline)
                    if status.closedAllGoals(today: today) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                            .accessibilityLabel("All goals closed")
                    }
                }
                if status.day == today, !status.goals.isEmpty {
                    GoalDots(goals: status.goals, size: 16)
                } else if status.day != today {
                    Text("Not checked in today").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            Spacer()
            if let streak = status.streak, streak > 0 { StreakBadge(days: streak) }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Friend detail

struct FriendDetailView: View {
    let friend: Friend
    private var social: SocialService { .shared }
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false
    @State private var sent: String?
    @State private var composing: CheerMessage.Kind?

    var body: some View {
        let today = DayKey.string(Date())
        let status = friend.status
        List {
            Section {
                VStack(spacing: 10) {
                    FriendAvatar(name: status.name, photo: friend.photo, size: 96,
                                 progress: status.todayFraction(today: today))
                    Text(status.name).font(.title2.bold())
                    if let streak = status.streak {
                        Text("\(streak)-day streak").font(.subheadline).foregroundStyle(Theme.warn)
                    }
                    Text(status.updatedAt == .distantPast
                         ? "Hasn't synced yet — this fills in when their app next opens."
                         : "Updated \(status.updatedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section("Today") {
                if status.updatedAt == .distantPast {
                    Text("Waiting for \(status.name)'s first sync.").foregroundStyle(Theme.textDim)
                } else if status.day != today {
                    Text("\(status.name) hasn't checked in today yet.").foregroundStyle(Theme.textDim)
                } else if status.goals.isEmpty {
                    Text("\(status.name) keeps their goals private.").foregroundStyle(Theme.textDim)
                } else {
                    ForEach(status.goals, id: \.goal) { g in
                        HStack {
                            Image(systemName: g.goal.icon).foregroundStyle(g.goal.tint).frame(width: 24)
                            Text(g.goal.label)
                            Spacer()
                            if g.met {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                            } else {
                                Text("\(Int(min(1, g.progress) * 100))%").foregroundStyle(Theme.textDim)
                            }
                        }
                    }
                }
            }

            Section("Last 5 weeks") {
                HistoryGrid(history: status.history)
            }

            Section {
                Button {
                    composing = .cheer
                } label: {
                    Label("Send a cheer", systemImage: "hands.clap.fill")
                }
                .disabled(!social.canMessage(friend))
                if !status.closedAllGoals(today: today) {
                    Button {
                        composing = .nudge
                    } label: {
                        Label("Nudge", systemImage: "hand.point.right.fill")
                    }
                    .disabled(!social.canMessage(friend))
                }
                if !social.canMessage(friend) {
                    Text("You've sent \(SocialService.dailyMessageLimit) messages today — the limit resets tomorrow.")
                        .font(.caption).foregroundStyle(Theme.textDim)
                }
                if let sent {
                    Text(sent).font(.caption).foregroundStyle(Theme.accent)
                }
            }

            Section {
                Button("Remove friend", role: .destructive) { confirmRemove = true }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(status.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $composing) { kind in
            NavigationStack {
                MessageComposer(kind: kind, friendName: status.name) { text in
                    send(kind, text)
                }
            }
            .presentationDetents([.medium, .large])
            .themedRoot()
        }
        .confirmationDialog("Remove \(status.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    await social.remove(friend)
                    dismiss()
                }
            }
        } message: {
            Text("You'll stop seeing each other's goals. You can invite them again any time.")
        }
    }

    private func send(_ kind: CheerMessage.Kind, _ text: String) {
        Task {
            await social.send(kind, text: text, to: friend.id)
            sent = social.lastError == nil ? "Sent “\(text)”" : nil
        }
    }
}

/// Write your own cheer or nudge; the presets sit underneath as suggestions
/// to tap (and then tweak) when words won't come.
private struct MessageComposer: View {
    let kind: CheerMessage.Kind
    let friendName: String
    let onSend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    static let limit = 140

    private var presets: [String] { kind == .nudge ? CheerMessage.nudges : CheerMessage.cheers }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                TextField(presets.first ?? "", text: $text, axis: .vertical)
                    .lineLimit(2...5)
                    .focused($focused)
                    .onChange(of: text) { _, new in
                        if new.count > Self.limit { text = String(new.prefix(Self.limit)) }
                    }
            } header: {
                Text(kind == .nudge ? "Nudge \(friendName)" : "Cheer on \(friendName)")
            } footer: {
                HStack {
                    Text("Up to \(SocialService.dailyMessageLimit) messages a day per friend.")
                    Spacer()
                    Text("\(text.count)/\(Self.limit)").monospacedDigit()
                }
            }

            Section("Or start from one of these") {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        text = preset
                        focused = true
                    } label: {
                        Text(preset)
                            .foregroundStyle(text == preset ? Theme.accent : .secondary)
                    }
                }
            }
        }
        .navigationTitle(kind == .nudge ? "Nudge" : "Cheer")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Send") {
                    onSend(trimmed)
                    dismiss()
                }
                .disabled(trimmed.isEmpty)
            }
        }
        .onAppear { focused = true }
    }
}

/// Five weeks of daily completion, oldest top-left, like a contribution grid.
private struct HistoryGrid: View {
    let history: [String: Double]

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let days = (0..<FriendStatus.historyDays).reversed().compactMap {
            cal.date(byAdding: .day, value: -$0, to: today)
        }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(days, id: \.self) { date in
                let f = history[DayKey.string(date)]
                RoundedRectangle(cornerRadius: 4)
                    .fill(f.map { Theme.accent.opacity(0.15 + 0.85 * $0) } ?? Theme.surface2)
                    .aspectRatio(1, contentMode: .fit)
                    .accessibilityLabel("\(date.formatted(date: .abbreviated, time: .omitted)): \(f.map { "\(Int($0 * 100)) percent" } ?? "no data")")
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Leaderboard

private struct LeaderboardSection: View {
    let me: FriendStatus
    let friends: [Friend]

    var body: some View {
        let week = DayKey.thisWeek()
        let entries = Leaderboard.rank([(Leaderboard.meID, me)] + friends.map { ($0.id, $0.status) }, days: week)
        Section {
            ForEach(entries) { entry in
                HStack {
                    Text(medal(entry.rank))
                        .font(.headline.monospacedDigit())
                        .frame(width: 30, alignment: .leading)
                    Text(entry.id == Leaderboard.meID ? "You" : entry.name)
                        .fontWeight(entry.id == Leaderboard.meID ? .bold : .regular)
                    Spacer()
                    Text("\(entry.points)")
                        .font(.subheadline.monospacedDigit().bold())
                    Text("pts").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
        } header: {
            Text("This week")
        } footer: {
            Text("Each day is worth up to 100 points: the share of your own goals you hit. Everyone's measured against their own targets, whatever mode they're in.")
        }
    }

    private func medal(_ rank: Int) -> String {
        switch rank {
        case 1: "🥇"
        case 2: "🥈"
        case 3: "🥉"
        default: "\(rank)"
        }
    }
}

// MARK: - How points work

/// Plain-language rules behind `Leaderboard.points` and `FriendStatus.build`'s
/// history, so nobody has to guess why a friend is ahead.
private struct PointsExplainerSection: View {
    @State private var expanded = false

    var body: some View {
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    rule("calendar", "Up to 100 a day",
                         "Each day's score is the share of your goals you met that day. Meet 3 of 4 and you earn 75; meet them all and you earn 100.")
                    rule("checkmark.circle", "Met or not — no partial credit",
                         "A goal counts only once it's fully met. Drinking most of your water still scores zero for water.")
                    rule("person.2", "Your goals, your targets",
                         "Everyone is scored against the goals they track and their own targets, so someone tracking two goals can tie someone tracking five.")
                    rule("moon.zzz", "Unlogged days score 0",
                         "A day with nothing logged earns nothing. A day where no goal applies — say, a rest day when you only track workouts — earns 100 if you logged anything.")
                    rule("chart.bar", "This week's total",
                         "The leaderboard adds up every day from the start of this week through today, so the most anyone can have is 100 × days so far.")
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text("What counts as met")
                        .font(.subheadline.bold())
                    ForEach(DailyGoal.allCases) { goal in
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(goal.label).font(.subheadline)
                                Text(metRule(goal)).font(.caption).foregroundStyle(Theme.textDim)
                            }
                        } icon: {
                            Image(systemName: goal.icon).foregroundStyle(Theme.accent)
                        }
                    }
                }
                .padding(.vertical, 4)

                Text("Challenges use the same daily score: “Most goal points” adds it up over the challenge, and “Most perfect days” counts days at 100. Workout challenges score minutes, workouts, or pounds lifted instead.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
                    .padding(.vertical, 4)
            } label: {
                Label("How points work", systemImage: "questionmark.circle")
            }
        }
    }

    private func rule(_ icon: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(Theme.textDim)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(Theme.accent)
        }
    }

    /// Mirrors the `met` checks in `CalorieEngine.goalProgress`.
    private func metRule(_ goal: DailyGoal) -> String {
        switch goal {
        case .calories: "Logged some food and stayed at or under your calorie budget."
        case .protein: "Reached your protein target."
        case .water: "Reached your water target."
        case .photo: "Took at least one progress photo."
        case .workout: "Logged a workout — only on days you've scheduled one."
        case .supplements: "Took every supplement due — only on days one is due."
        }
    }
}

// MARK: - Challenges

private struct ChallengesSection: View {
    let me: FriendStatus
    let myID: String?
    let friends: [Friend]
    @Binding var showNew: Bool
    private var social: SocialService { .shared }

    var body: some View {
        let today = DayKey.string(Date())
        let people: [(id: String, status: FriendStatus)] =
            (myID.map { [($0, me)] } ?? []) + friends.map { ($0.id, $0.status) }
        Section {
            ForEach(social.challenges) { challenge in
                ChallengeRow(challenge: challenge, people: people, myID: myID, today: today)
                    .swipeActions {
                        if challenge.creatorID == myID {
                            Button("Delete", role: .destructive) {
                                Task { await social.deleteChallenge(challenge) }
                            }
                        }
                    }
            }
            Button {
                showNew = true
            } label: {
                Label("New challenge", systemImage: "trophy")
            }
        } header: {
            Text("Challenges")
        }
    }
}

private struct ChallengeRow: View {
    let challenge: Challenge
    let people: [(id: String, status: FriendStatus)]
    let myID: String?
    let today: String

    var body: some View {
        let standings = challenge.standings(people)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(challenge.title).font(.headline)
                Spacer()
                Text(statusText).font(.caption).foregroundStyle(Theme.textDim)
            }
            ForEach(Array(standings.enumerated()), id: \.element.id) { i, s in
                HStack {
                    Text(i == 0 && challenge.hasStarted(today: today) && s.score > 0
                         ? (challenge.isOver(today: today) ? "🏆" : "👑") : "  ")
                    Text(s.id == myID ? "You" : s.name)
                        .fontWeight(s.id == myID ? .bold : .regular)
                    Spacer()
                    Text("\(s.score.formatted()) \(challenge.kind.unit)")
                        .font(.subheadline.monospacedDigit())
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusText: String {
        let days = challenge.days
        guard let first = days.first.flatMap({ DayKey.date($0) }),
              let last = days.last.flatMap({ DayKey.date($0) }) else { return "" }
        let span = "\(first.formatted(.dateTime.month(.abbreviated).day()))–\(last.formatted(.dateTime.month(.abbreviated).day()))"
        if challenge.isOver(today: today) { return "Finished · \(span)" }
        if !challenge.hasStarted(today: today) { return "Starts \(first.formatted(.dateTime.weekday(.wide)))" }
        let left = (DayKey.date(today).map { Calendar.current.dateComponents([.day], from: $0, to: last).day ?? 0 } ?? 0) + 1
        return "\(left) day\(left == 1 ? "" : "s") left"
    }
}

struct NewChallengeView: View {
    var plan: Plan
    let friends: [Friend]
    var onCreated: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Challenge.Kind = .points
    @State private var exercise: String?
    @State private var pickingExercise = false
    @State private var selected: Set<String> = []
    @State private var length: Length = .thisWeek
    @State private var saving = false

    enum Length: String, CaseIterable, Identifiable {
        case thisWeek, sevenDays, fourteenDays, thirtyDays
        var id: String { rawValue }
        var label: String {
            switch self {
            case .thisWeek: "Rest of this week"
            case .sevenDays: "7 days from today"
            case .fourteenDays: "14 days from today"
            case .thirtyDays: "30 days from today"
            }
        }
        func range(now: Date = Date(), calendar: Calendar = .current) -> (Date, Date) {
            let today = calendar.startOfDay(for: now)
            let days: Int
            switch self {
            case .thisWeek:
                let end = calendar.dateInterval(of: .weekOfYear, for: now)?.end ?? today
                return (today, calendar.date(byAdding: .day, value: -1, to: end) ?? today)
            case .sevenDays: days = 7
            case .fourteenDays: days = 14
            case .thirtyDays: days = 30
            }
            return (today, calendar.date(byAdding: .day, value: days - 1, to: today) ?? today)
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Challenge", selection: $kind) {
                    Section("Goals") {
                        ForEach(Challenge.Kind.goalKinds) { Text($0.label).tag($0) }
                    }
                    Section("Workouts") {
                        ForEach(Challenge.Kind.workoutKinds) { Text($0.label).tag($0) }
                    }
                }
                if kind == .liftPR {
                    Button {
                        pickingExercise = true
                    } label: {
                        HStack {
                            Text("Exercise").foregroundStyle(.primary)
                            Spacer()
                            Text(exercise ?? "Choose…").foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.detail)
                    if kind.isWorkout {
                        Text(kind == .liftPR
                             ? "While it runs, everyone in it sees each other's heaviest sets of this exercise — no other workout numbers."
                             : "While it runs, everyone in it sees each other's daily workout totals — minutes, workouts, and weight lifted.")
                    }
                }
            }
            Section("How long") {
                Picker("Length", selection: $length) {
                    ForEach(Length.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section("Who") {
                ForEach(friends) { friend in
                    Button {
                        if selected.contains(friend.id) { selected.remove(friend.id) } else { selected.insert(friend.id) }
                    } label: {
                        HStack {
                            FriendAvatar(name: friend.status.name, photo: friend.photo, size: 30)
                            Text(friend.status.name).foregroundStyle(.primary)
                            Spacer()
                            if selected.contains(friend.id) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("New challenge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Start") {
                    saving = true
                    let (start, end) = length.range()
                    Task {
                        await SocialService.shared.createChallenge(kind: kind, exercise: exercise,
                                                                   with: Array(selected),
                                                                   start: start, end: end)
                        onCreated()
                        dismiss()
                    }
                }
                .disabled(selected.isEmpty || saving || (kind == .liftPR && exercise == nil))
            }
        }
        .sheet(isPresented: $pickingExercise) {
            ExercisePickerView(plan: plan) { picked in exercise = picked.name }
                .themedRoot()
        }
    }
}

// MARK: - Setup

/// First-run: a name, an optional photo, and a plain account of what's shared.
struct FriendsSetupView: View {
    let plan: Plan
    let profile: UserProfile
    @State private var name = SocialService.shared.name
    @State private var photo: Data?
    @State private var pick: PhotosPickerItem?
    @State private var working = false
    @AppStorage(SocialService.Keys.shareGoals) private var shareGoals = true
    @AppStorage(SocialService.Keys.shareStreak) private var shareStreak = true

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    PhotosPicker(selection: $pick, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            FriendAvatar(name: name.isEmpty ? "?" : name, photo: photo, size: 88)
                            Image(systemName: "camera.circle.fill")
                                .font(.title2)
                                .foregroundStyle(Theme.accent, Theme.surface)
                        }
                    }
                    .accessibilityLabel("Choose a profile photo")
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                        .multilineTextAlignment(.center)
                        .font(.title3.bold())
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            } footer: {
                Text("This is how friends will see you.")
                    .frame(maxWidth: .infinity)
            }

            Section {
                Toggle("Today's goal progress", isOn: $shareGoals)
                Toggle("Streak", isOn: $shareStreak)
            } header: {
                Text("What friends see")
            } footer: {
                Text("Friends see how far along you are on each goal you track and your daily score for the leaderboard — never your calories, food, water amounts, weight, or photos. Joining a workout challenge shares just the workout numbers it compares, while it runs. Shared through iCloud, only with people you invite.")
            }

            if SocialService.shared.pendingInvite != nil {
                Section {
                    Label("You've been invited — set up your profile to accept.", systemImage: "envelope.open.fill")
                        .foregroundStyle(Theme.accent)
                }
            }

            if let error = SocialService.shared.lastError {
                Section { Text(error).foregroundStyle(Theme.warn) }
            }

            Section {
                Button {
                    working = true
                    Task {
                        await SocialService.shared.enable(name: name, photo: photo)
                        await SocialService.shared.publish(plan: plan, profile: profile)
                        await SocialService.shared.refresh()
                        working = false
                    }
                } label: {
                    HStack {
                        Spacer()
                        if working { ProgressView() } else { Text("Turn on Friends").bold() }
                        Spacer()
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || working)
            }
        }
        .scrollContentBackground(.hidden)
        .onChange(of: pick) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self) {
                    photo = SocialService.avatarJPEG(data)
                }
            }
        }
    }
}

// MARK: - Settings

struct SocialSettingsView: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.dismiss) private var dismiss
    @State private var name = SocialService.shared.name
    @State private var pick: PhotosPickerItem?
    @State private var confirmOff = false
    @AppStorage(SocialService.Keys.shareGoals) private var shareGoals = true
    @AppStorage(SocialService.Keys.shareStreak) private var shareStreak = true
    @AppStorage(SocialService.Keys.notifyClosed) private var notifyClosed = true
    @AppStorage(SocialService.Keys.notifyStreak) private var notifyStreak = true
    @AppStorage(SocialService.Keys.notifyCheers) private var notifyCheers = true
    @AppStorage(SocialService.Keys.notifyNudges) private var notifyNudges = true

    private var social: SocialService { .shared }

    var body: some View {
        Form {
            Section("Profile") {
                HStack(spacing: 14) {
                    PhotosPicker(selection: $pick, matching: .images) {
                        FriendAvatar(name: name.isEmpty ? "?" : name, photo: social.myPhoto, size: 56)
                    }
                    .accessibilityLabel("Change profile photo")
                    TextField("Your name", text: $name)
                        .onSubmit { social.setName(name) }
                }
                if social.myPhoto != nil {
                    Button("Remove photo", role: .destructive) { social.setPhoto(nil) }
                }
            }

            Section {
                Toggle("Today's goal progress", isOn: $shareGoals)
                Toggle("Streak", isOn: $shareStreak)
            } header: {
                Text("Share with friends")
            } footer: {
                Text("Your daily score always counts toward the leaderboard and challenges. Food, weight, and photos are never shared; workout numbers are shared only inside a workout challenge you're in, while it runs.")
            }

            Section {
                Toggle("A friend closes every goal", isOn: $notifyClosed)
                Toggle("A friend hits a streak milestone", isOn: $notifyStreak)
                Toggle("A friend nudges me", isOn: $notifyNudges)
                Toggle("Cheers & challenge invites", isOn: $notifyCheers)
            } header: {
                Text("Notify me when")
            }

            Section {
                Button("Turn off Friends", role: .destructive) { confirmOff = true }
            } footer: {
                Text("Removes your profile from iCloud and stops sharing with everyone.")
            }
        }
        .navigationTitle("Friends settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    social.setName(name)
                    Task { await social.publish(plan: plan, profile: profile) }
                    dismiss()
                }
            }
        }
        .onChange(of: pick) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self) {
                    social.setPhoto(data)
                }
            }
        }
        .onChange(of: notifyCheers) { _, _ in
            Task { try? await social.updateCheerSubscription() }
        }
        .onChange(of: notifyNudges) { _, _ in
            Task { try? await social.updateCheerSubscription() }
        }
        .confirmationDialog("Turn off Friends?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                Task {
                    await social.disable()
                    dismiss()
                }
            }
        } message: {
            Text("Every friend will lose access to your goals, and you'll stop seeing theirs.")
        }
    }
}
