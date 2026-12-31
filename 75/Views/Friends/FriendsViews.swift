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
        case .sleep: Theme.sleepTint
        }
    }
}

/// Decoded once each, rather than from JPEG on every redraw.
@MainActor private enum AvatarImages {
    static let cache = NSCache<NSData, UIImage>()
    static func image(_ data: Data) -> UIImage? {
        if let hit = cache.object(forKey: data as NSData) { return hit }
        guard let image = UIImage(data: data)?.preparingForDisplay() else { return nil }
        cache.setObject(image, forKey: data as NSData)
        return image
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
                if let photo, let image = AvatarImages.image(photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Text(String(name.first ?? "?").uppercased())
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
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
        // Not a Label: a list spaces those out like row icons.
        HStack(spacing: 3) { Image(icon: "flame.fill"); Text("\(days)") }
            .accessibilityElement(children: .ignore)
            .font(.caption.bold())
            .foregroundStyle(Theme.warn)
            .accessibilityLabel("\(days) day streak")
    }
}

// MARK: - In-app banner

/// Slides down when a cheer or nudge arrives while the app is open; goes
/// away on its own after a few seconds, or on a tap.
struct FriendMessageBanner: View {
    let message: CheerMessage
    let onDismiss: () -> Void

    private var headline: String {
        switch message.topic {
        case .reply: return "\(message.fromName) replied"
        case .workout: return "\(message.fromName) sent you a workout"
        case .session: return "Training with \(message.fromName)"
        case .coach: return "Coaching with \(message.fromName)"
        case .post: return "\(message.fromName), on your feed"
        case nil: break
        }
        return switch message.kind {
        case .nudge: "\(message.fromName) nudged you"
        case .challenge: "\(message.fromName) challenged you"
        case .cheer: "\(message.fromName) cheered you on"
        }
    }

    var body: some View {
        Button(action: onDismiss) {
            HStack(spacing: 12) {
                Image(icon: message.icon)
                    .font(.title3)
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(Theme.gradient))
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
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
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline))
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

extension CheerMessage {
    var icon: String {
        switch topic {
        case .reply: "arrowshape.turn.up.left.fill"
        case .workout: "dumbbell.fill"
        case .session: "calendar"
        case .coach: "figure.strengthtraining.functional"
        case .post: "bubble.left.fill"
        case nil: kind.icon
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
            Card(title: "Friends", icon: "person.2.fill", tint: Theme.accent, opens: true) {
                if !social.enabled {
                    HStack(spacing: 10) {
                        Text("Add friends to see who's closed their goals today.")
                            .font(.subheadline)
                            .foregroundStyle(Theme.textDim)
                            .multilineTextAlignment(.leading)
                        Spacer()
                    }
                } else if social.friends.isEmpty {
                    HStack {
                        Label("Invite a friend", systemImage: "person.crop.circle.badge.plus")
                            .font(.subheadline.bold())
                        Spacer()
                    }
                } else {
                    let today = DayKey.string(Date())
                    // Not a scroll view: inside a link it took the taps
                    // meant to open Friends.
                    let shown = social.friends.count > 5 ? 4 : 5
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(social.friends.prefix(shown)) { friend in
                            VStack(spacing: 4) {
                                FriendAvatar(name: friend.status.name, photo: friend.photo, size: 50,
                                             progress: friend.status.todayFraction(today: today))
                                Text(friend.status.name).font(.caption2).lineLimit(1)
                            }
                            .frame(maxWidth: 60)
                        }
                        if social.friends.count > shown {
                            Text("+\(social.friends.count - shown)")
                                .font(Theme.readout(17))
                                .foregroundStyle(Theme.textDim)
                                .frame(width: 50, height: 50)
                                .background(Circle().fill(Theme.surface2))
                        }
                        Spacer(minLength: 0)
                    }
                }
                // The newest cheer or nudge you haven't opened Friends to see.
                if social.enabled, let message = social.latestUnread {
                    HStack(spacing: 8) {
                        Image(icon: message.icon).foregroundStyle(Theme.accent)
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
    /// Opened over everything by tapping a notification, to show what it was
    /// about. Any other Friends screen leaves the tap alone.
    var forNotification = false
    @Environment(\.dismiss) private var dismiss
    private var social: SocialService { .shared }

    @State private var sheet: Sheet?
    @State private var opened: String?
    /// My own status for the leaderboard: always complete, whatever I share.
    /// Worked out when something changes, not on every redraw; it reads five
    /// weeks of days.
    @State private var me: FriendStatus?
    @State private var actionProblem: String?
    @State private var thread: Chat?
    @State private var showingMessages = false
    @State private var showingNews = false
    @State private var received: FriendOffer?
    @State private var reviewingCoach: Friend?
    @State private var endingCoach: String?

    private var recap: WeeklyRecap? {
        guard let me, let myID = social.myID else { return nil }
        return WeeklyRecap.build(people: [(id: myID, status: me)] + social.friends.map { (id: $0.id, status: $0.status) },
                                 results: social.results)
    }

    private enum Sheet: String, Identifiable { case settings, challenge, points, training, invites, post, invite; var id: String { rawValue } }
    private enum Page: String, CaseIterable { case feed = "Feed", compete = "Compete", train = "Train" }
    @State private var page = Page.feed
    @State private var reading: FeedItem?

    var body: some View {
        Group {
            if social.enabled {
                content
            } else {
                FriendsSetupView(plan: plan, profile: profile)
            }
        }
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if forNotification { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func rebuildMe() {
        me = FriendStatus.build(plan: plan, profile: profile, name: social.name.isEmpty ? "Me" : social.name,
                                shareGoals: true, shareStreak: true,
                                challenges: social.joinedChallenges, myID: social.myID, steps: social.steps)
    }

    private var content: some View {
        let today = DayKey.string(Date())
        return PanelList {
            Section {
                FriendStrip(me: me, photo: social.myPhoto, friends: social.friends, today: today, onInvite: { sheet = .invite }) { opened = $0 }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                TextTabs("Show", selection: $page, options: Page.allCases.map { ($0, $0.rawValue) })
                    .listRowBackground(Color.clear)
                    .listRowInsets(.tabs)
                    .accessibilityIdentifier("friends.page")
            }
            .listRowSeparator(.hidden)

            if let problem = social.problem {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.warn)
                        Text(problem).font(.footnote)
                        Spacer(minLength: 0)
                        Button("Retry") { Task { await sync(retrySetup: true) } }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.borderless)
                            .disabled(social.refreshing)
                    }
                }
            }

            if social.movedElsewhere { movedRow }
            if let notice = social.server.notice {
                Section {
                    HStack(alignment: .top) {
                        Text(notice).font(.footnote)
                        Spacer(minLength: 8)
                        Button("OK") { social.server.notice = nil }.font(.footnote.weight(.semibold)).buttonStyle(.borderless)
                    }
                }
            }
            if let news = social.unseenNews {
                Section {
                    NavigationLink { NewsView() } label: {
                        Label { VStack(alignment: .leading, spacing: 2) { Text(news.title).font(.headline); Text("News from Steady").font(.caption).foregroundStyle(Theme.textDim) } } icon: { Image(systemName: "megaphone") }
                    }
                    .accessibilityIdentifier("friends.news")
                }
            }

            switch page {
            case .feed: feedPage
            case .compete: competePage(today)
            case .train: trainPage
            }
        }
        .themedForm()
        .navigationDestination(item: $opened) { FriendDetailView(plan: plan, friendID: $0) }
        .navigationDestination(item: $thread) { ConversationView(chat: $0) }
        .navigationDestination(isPresented: $showingMessages) { MessagesView() }
        .navigationDestination(isPresented: $showingNews) { NewsView() }
        .keepsFriendsFresh()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let unread = social.unreadMessages
                Button { showingMessages = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: unread > 0 ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                        if unread > 0 { Text(unread > 99 ? "99+" : "\(unread)").font(.footnote.bold()).monospacedDigit() }
                    }
                }
                .accessibilityLabel(unread > 0 ? "Messages, \(unread) new" : "Messages")
                .accessibilityIdentifier("friends.messages")
            }
            ToolbarItem(placement: .topBarTrailing) {
                // Pull-to-refresh does the same; this is the one people find.
                Button { Task { await sync(retrySetup: true) } } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: social.refreshing)
                }
                .disabled(social.refreshing)
                .accessibilityLabel("Refresh friends")
                .accessibilityIdentifier("friends.refresh")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .settings } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Friends settings")
            }
        }
        .refreshable { await sync(retrySetup: true) }
        .task {
            rebuildMe()
            social.markInboxRead()
            await sync()
            social.markInboxRead()
            await social.checkNews()
            openTapped()
        }
        // Tapped while this screen was already up.
        .onChange(of: social.tapped) { _, new in
            guard forNotification, new != nil else { return }
            Task {
                await sync()
                openTapped()
            }
        }
        .onChange(of: social.challenges) { _, _ in rebuildMe() }
        .sheet(item: $reviewingCoach) { friend in
            NavigationStack { ApproveCoachView(plan: plan, friend: friend, onProblem: { actionProblem = $0 }) }.themedRoot()
        }
        .modifier(EndCoachingDialog(name: $endingCoach, plan: plan) { actionProblem = $0 })
        .sheet(item: $received) { offer in
            NavigationStack { ReceivedWorkoutView(plan: plan, offer: offer) }.themedRoot()
        }
        .onChange(of: social.name) { _, _ in rebuildMe() }
        .sheet(item: $sheet) { which in
            NavigationStack {
                switch which {
                case .settings: SocialSettingsView(plan: plan, profile: profile)
                case .points: PointsExplainer()
                case .training: TrainTogetherView(plan: plan)
                case .post: NewPostView()
                case .invite: InviteView()
                case .invites:
                    PanelList {
                        FriendTrainingSection(plan: plan, onOpen: { _ in }, onPlan: {}, onProblem: { actionProblem = $0 },
                                              invitesOnly: true)
                    }
                    .themedForm()
                    .navigationTitle("Training Invites")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.sheet = nil } } }
                case .challenge:
                    NewChallengeView(plan: plan, friends: social.friends) {
                        // So my side of a new workout challenge shows straight away.
                        social.publishSoon(plan: plan, profile: profile)
                    }
                }
            }
            .themedRoot()
        }
        .sheet(item: $reading) { item in NavigationStack { FeedItemView(item: item) }.themedRoot() }
        .onChange(of: FriendFeed.shared.problem) { _, new in
            guard let new else { return }
            actionProblem = new
            FriendFeed.shared.problem = nil
        }
        .friendProblem($actionProblem)
        #if DEBUG
        .onAppear { CoachDesk.shared.seedDemo(plan: plan) }
        #endif
    }

    /// The newest first, with whatever wants an answer above it.
    @ViewBuilder
    private var feedPage: some View {
        if !CoachAttentionRows.isEmpty || !social.openWorkouts.isEmpty || social.offers.contains(where: { $0.isSession && $0.fromID != social.myID && social.answer(to: $0.id) == nil }) {
            Section("Waiting for you") {
                CoachAttentionRows(plan: plan, onReview: { reviewingCoach = $0 }, onEnd: { endingCoach = $0 })
                FriendTrainingRows(plan: plan, onOpen: { received = $0 }, onProblem: { actionProblem = $0 }, unansweredOnly: true)
            }
        }
        MessagesSection(onOpen: { thread = $0 }, onAll: { showingMessages = true })
        if social.friends.isEmpty {
            Section {
                waiting
                inviteRow
            }
        } else {
            FeedSection(plan: plan, items: FriendFeed.shared.items(me: sharedMe), onOpen: { reading = $0 },
                        onProblem: { actionProblem = $0 }, onPost: { sheet = .post })
        }
    }

    /// What of mine is in the feed is what friends are shown, no more.
    private var sharedMe: FriendStatus? { social.myStatus ?? (SocialService.demo ? me : nil) }

    @ViewBuilder
    private func competePage(_ today: String) -> some View {
        Section("Today") {
            ForEach(social.friends) { friend in
                Button { opened = friend.id } label: {
                    FriendRow(friend: friend, today: today)
                }
                .buttonStyle(.plain)
            }
            waiting
        }
        if let me, !social.friends.isEmpty {
            LeaderboardSection(me: me, friends: social.friends) { sheet = .points }
            ChallengesSection(me: me, myID: social.myID, friends: social.friends,
                              onNew: { sheet = .challenge }, onProblem: { actionProblem = $0 },
                              onJoined: { await sync() })
        }
        if let recap { WeeklyRecapSection(recap: recap, myID: social.myID) }
    }

    @ViewBuilder
    private var trainPage: some View {
        if social.friends.isEmpty {
            Section { inviteRow }
        } else {
            CoachingSection(plan: plan, onApprove: { reviewingCoach = $0 }, onEnd: { endingCoach = $0 }, onProblem: { actionProblem = $0 })
            FriendTrainingSection(plan: plan, onOpen: { received = $0 }, onPlan: { sheet = .training },
                                  onProblem: { actionProblem = $0 })
        }
    }

    @ViewBuilder
    private var waiting: some View {
        if !social.waitingOn.isEmpty {
            let names = ListFormatter.localizedString(byJoining: social.waitingOn)
            Label {
                Text("\(names) accepted your invite, but you haven't joined theirs yet. Ask them to send you their invite link — tap it and you'll see each other.")
                    .font(.footnote)
            } icon: {
                Image(systemName: "hourglass").foregroundStyle(Theme.warn)
            }
        }
    }

    /// Straight to what a tapped notification was about: the workout or
    /// invite it brought, or the conversation, ready to answer. A challenge
    /// is already here on the screen.
    private func openTapped() {
        guard forNotification, let tapped = social.tapped else { return }
        social.tapped = nil
        if tapped.category == "feedback" { showingNews = true; return }
        if tapped.category == "friend" || tapped.category == "update" { opened = tapped.chat?.person; return }
        if let chat = tapped.chat, chat.group != nil { thread = chat; return }
        guard let id = tapped.messageID, let message = social.inbox.first(where: { $0.id == id }) else { return }
        switch message.topic {
        case .workout: received = social.openWorkouts.filter { $0.fromID == message.fromID }.max { $0.createdAt < $1.createdAt }
        case .session: sheet = .invites
        case .coach:
            page = CoachAttentionRows.isEmpty ? .train : .feed
        case .post: page = .feed
        case .reply, nil: if message.kind != .challenge { thread = .with(message.fromID) } else { page = .compete }
        }
    }

    private var inviteRow: some View {
        Button { sheet = .invite } label: {
            Label("Invite a friend", systemImage: "person.crop.circle.badge.plus").frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Friends moved to the server on another iPhone of mine, and its keys
    /// aren't in this one's iCloud Keychain.
    private var movedRow: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Friends is on another phone of yours").font(.headline)
                Text("Add this one from there to have the same friends and messages. If that phone's gone, start again here. Friends whose Steady is up to date join you by themselves.")
                    .font(.footnote).foregroundStyle(Theme.textDim)
                HStack {
                    NavigationLink("Add this phone") { AddThisPhoneView() }.fixedSize()
                    Spacer()
                    Button("Start again") { Task { await social.startAgainHere() } }.buttonStyle(.borderless)
                }
                .font(.subheadline.weight(.semibold))
            }
        }
    }

    private func sync(retrySetup: Bool = false) async {
        await social.sync(plan: plan, profile: profile, retrySetup: retrySetup)
        rebuildMe()
    }
}

private struct FriendRow: View {
    let friend: Friend
    let today: String
    private var social: SocialService { .shared }

    var body: some View {
        let status = friend.status
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    PersonName(name: status.name, id: friend.id).font(.headline)
                    if status.closedAllGoals(today: today) {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                            .accessibilityLabel("All goals closed")
                    }
                    if let streak = status.streak, streak > 0 { StreakBadge(days: streak) }
                    if let together = social.pairStreaks[friend.id]?.days, together > 1 {
                        HStack(spacing: 3) { Image(icon: "person.2.fill"); Text("\(together)") }
                            .accessibilityElement(children: .ignore)
                            .font(.caption.bold())
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("\(together) perfect days in a row together")
                    }
                }
                if status.day == today, !status.goals.isEmpty {
                    GoalDots(goals: status.goals, size: 16)
                } else if status.day != today {
                    Text("Not checked in today").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Friend detail

/// Looks the friend up as it draws, so a sync that lands while it's open shows.
struct FriendDetailView: View {
    let plan: Plan
    let friendID: String
    @State private var last: Friend?

    var body: some View {
        let live = SocialService.shared.friends.first { $0.id == friendID }
        Group {
            // `last` covers the moment between removing someone and leaving.
            if let friend = live ?? last { FriendDetailContent(plan: plan, friend: friend) }
        }
        .onChange(of: live, initial: true) { _, new in if let new { last = new } }
    }
}

struct FriendDetailContent: View {
    /// My own page, which has nothing to press.
    enum Preview { case live, lastUpload }

    let plan: Plan
    let friend: Friend
    var preview: Preview?
    private var social: SocialService { .shared }
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var reporting = false
    @State private var sent: String?
    @State private var sending = false
    @State private var problem: String?
    @State private var nudging = false
    @State private var training = false
    @State private var challenging: Rematch?

    /// A challenge to start with them: the same again, or a new one.
    private struct Rematch: Identifiable {
        let id = UUID()
        var like: ChallengeResult?
    }

    var body: some View {
        let today = DayKey.string(Date())
        let status = friend.status
        PanelList {
            Section {
                VStack(spacing: 10) {
                    FriendAvatar(name: status.name, photo: friend.photo, size: 96,
                                 progress: status.todayFraction(today: today))
                    Text(status.name).font(.title2.bold())
                    if social.isCreator(friend.id) { CreatorCard() }
                    if let streak = status.streak, streak > 0 {
                        Text("\(streak)-day streak").font(.subheadline).foregroundStyle(Theme.warn)
                    }
                    if let together = social.pairStreaks[friend.id]?.days, together > 1 {
                        Text("\(together) perfect days in a row together").font(.subheadline).foregroundStyle(Theme.accent)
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
                            Image(icon: g.goal.icon).foregroundStyle(g.goal.tint).frame(width: 24)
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

            if preview == nil {
                Section {
                    NavigationLink { ConversationView(chat: .with(friend.id)) } label: { Label("Message", systemImage: "bubble.left.fill") }
                        .accessibilityIdentifier("friend.message")
                    if !status.closedAllGoals(today: today) {
                        Button {
                            nudging = true
                        } label: {
                            Label("Nudge", systemImage: "hand.point.right.fill")
                        }
                        .disabled(sending || !social.canMessage(friend))
                    }
                    Button { training = true } label: { Label("Train together", systemImage: "calendar.badge.plus") }
                    Button { challenging = .init() } label: { Label("Challenge \(status.name)", icon: "trophy.fill") }
                        .accessibilityIdentifier("friend.challenge")
                    if !social.canMessage(friend) {
                        Text("You've sent \(SocialService.dailyMessageLimit) messages today — the limit resets tomorrow.")
                            .font(.caption).foregroundStyle(Theme.textDim)
                    }
                    if let sent {
                        Text(sent).font(.caption).foregroundStyle(Theme.accent)
                    }
                }
            }

            if preview == nil, let myID = social.myID {
                let record = HeadToHead.between(myID, friend.id, results: social.results, challenges: social.challenges)
                if !record.results.isEmpty { together(record, myID: myID) }
            }

            let badges = Milestone.highlights((status.milestones ?? []).compactMap(Milestone.badge))
            if !badges.isEmpty {
                Section("Badges") { BadgeGrid(badges: badges) }
            }

            Section("Last 5 weeks") {
                HistoryGrid(history: status.history)
            }

            if let preview { previewNotes(status, live: preview == .live) } else { manage(status) }
        }
        .themedForm()
        .navigationTitle(preview == nil ? status.name : "As Friends See You")
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .sheet(isPresented: $nudging) {
            NavigationStack { NudgeComposer(friend: friend, onSend: nudge) }
            .presentationDetents([.medium, .large])
            .themedRoot()
        }
        .sheet(isPresented: $training) {
            NavigationStack { TrainTogetherView(plan: plan, selected: [friend.id]) }.themedRoot()
        }
        .sheet(item: $challenging) { rematch in
            NavigationStack {
                NewChallengeView(plan: plan, friends: social.friends, with: [friend.id], like: rematch.like)
            }
            .themedRoot()
        }
        .confirmationDialog("Remove \(status.name)?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    if let failed = await social.remove(friend) { problem = failed } else { dismiss() }
                }
            }
        } message: {
            Text("You'll stop seeing each other's goals. You can invite them again any time.")
        }
        .confirmationDialog("Block \(status.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { Task { if let failed = await social.block(friend.id) { problem = failed } else { dismiss() } } }
        } message: {
            Text("They're removed as a friend and can't add you or message you. They aren't told. You can unblock them in Friends settings.")
        }
        .sheet(isPresented: $reporting) { NavigationStack { ReportView(person: friend.id) }.themedRoot() }
    }

    /// The rest of what's in the profile, so the page leaves nothing out.
    @ViewBuilder
    private func previewNotes(_ status: FriendStatus, live: Bool) -> some View {
        let more = status.alsoShared
        Section {
            if more.isEmpty { Text("Nothing else").foregroundStyle(Theme.textDim) }
            ForEach(more, id: \.self) { Text($0).font(.subheadline) }
        } header: {
            Text("Also in your profile")
        } footer: {
            Text(live ? "This is what friends have right now. Posts, workouts you send, and what a coach sees are separate."
                      : "Steady's server couldn't be reached, so this is your last upload. Posts, workouts you send, and what a coach sees are separate.")
                .accessibilityIdentifier("preview.note")
        }
    }

    @ViewBuilder
    private func manage(_ status: FriendStatus) -> some View {
        Section {
            Toggle(isOn: Binding(get: { social.isMuted(friend.id) }, set: { on in Task { if let failed = await social.setMuted(.with(friend.id), on) { problem = failed } } })) {
                Label("Mute", systemImage: "bell.slash")
            }
            .accessibilityIdentifier("friend.mute")
        } footer: {
            Text(social.isMuted(friend.id) && !social.muteCoversPushes
                 ? "\(status.name)'s goals and streaks are quiet. iCloud wouldn't leave their messages out of your notifications, so those can still show up."
                 : "No notifications about \(status.name). Their messages still arrive, and they aren't told.")
        }

        Section {
            Button("Remove friend", role: .destructive) { confirmRemove = true }
            if social.server.isFriend(friend.id) {
                Button("Block \(status.name)", role: .destructive) { confirmBlock = true }.accessibilityIdentifier("friend.block")
                Button("Report \(status.name)", role: .destructive) { reporting = true }.accessibilityIdentifier("friend.report")
            }
        }
    }

    private func together(_ record: HeadToHead, myID: String) -> some View {
        Section {
            HStack {
                score("You", record.mine)
                Text(record.ties > 0 ? "\(record.ties) tied" : "–").font(.subheadline).foregroundStyle(Theme.textDim)
                score(friend.status.name, record.theirs)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Challenges won: you \(record.mine), \(friend.status.name) \(record.theirs)" + (record.ties > 0 ? ", \(record.ties) tied" : ""))
            .accessibilityIdentifier("friend.record")
            ForEach(record.results.prefix(5)) { r in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).font(.subheadline.weight(.medium))
                        Text("\(r.winners(myID: myID)) won, \(r.score)").font(.caption).foregroundStyle(Theme.textDim)
                    }
                    Spacer(minLength: 0)
                    if r.kind != nil {
                        Button("Rematch") { challenging = .init(like: r) }
                            .font(.subheadline.weight(.semibold))
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Rematch: \(r.title)")
                    }
                }
            }
        } header: {
            Text("You and \(friend.status.name)")
        }
    }

    private func score(_ name: String, _ wins: Int) -> some View {
        VStack(spacing: 2) {
            Text("\(wins)").font(Theme.readout(30))
            Text(name).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func nudge(_ text: String) {
        Task {
            sending = true
            problem = await social.send(.nudge, text: text, to: friend.id)
            sending = false
            sent = problem == nil ? "Sent “\(text)”" : nil
        }
    }
}

/// Write a friend a nudge.
private struct NudgeComposer: View {
    let friend: Friend
    private var friendName: String { friend.status.name }
    let onSend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    static let limit = 140

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        PanelForm {
            Section {
                TextField("Your message", text: $text, axis: .vertical)
                    .lineLimit(2...5)
                    .focused($focused)
                    .onChange(of: text) { _, new in
                        if new.count > Self.limit { text = String(new.prefix(Self.limit)) }
                    }
            } header: {
                Text("Nudge \(friendName)")
            } footer: {
                HStack {
                    Text(SocialService.shared.server.isFriend(friend.id) ? "Up to 5 nudges a day per friend." : "Up to \(SocialService.dailyMessageLimit) messages a day per friend.")
                    Spacer()
                    Text("\(text.count)/\(Self.limit)").monospacedDigit()
                }
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Nudge")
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

/// The week as a race: everyone's bar against what a perfect week so far is
/// worth, so you see the gap and not just the order.
private struct LeaderboardSection: View {
    let me: FriendStatus
    let friends: [Friend]
    let explain: () -> Void

    var body: some View {
        let week = DayKey.thisWeek()
        let entries = Leaderboard.rank([(Leaderboard.meID, me)] + friends.map { ($0.id, $0.status) }, days: week)
        let most = Double(max(1, week.count) * 100)
        Section {
            ForEach(entries) { entry in
                RaceBar(name: entry.id == Leaderboard.meID ? "You" : entry.name,
                        score: "\(entry.points)", unit: "pts", fraction: Double(entry.points) / most,
                        isMe: entry.id == Leaderboard.meID, leads: entry.rank == 1 && entry.points > 0)
            }
        } header: {
            HStack {
                Text("This week")
                Spacer()
                Button(action: explain) { Image(systemName: "info.circle") }
                    .accessibilityLabel("How points work")
            }
        }
    }
}

private struct RaceBar: View {
    let name: String
    let score: String
    let unit: String
    let fraction: Double
    let isMe: Bool
    var leads = false
    var leadIcon = "crown.fill"

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text(name).font(.subheadline.weight(isMe ? .semibold : .regular)).lineLimit(1)
                if leads {
                    Image(icon: leadIcon).font(.caption2).foregroundStyle(Theme.warn)
                        .accessibilityLabel("Leading")
                }
                Spacer()
                Text(score).font(Theme.readout(19))
                Text(unit).font(.caption).foregroundStyle(Theme.textDim)
            }
            GradientBar(value: fraction, tint: isMe ? nil : Theme.textDim.opacity(0.55))
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - How points work

/// Plain-language rules behind `Leaderboard.points` and `FriendStatus.build`'s
/// history, so nobody has to guess why a friend is ahead.
private struct PointsExplainer: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PanelForm {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    rule("calendar", "Up to 100 a day",
                         "Each day's score is the share of your goals you met that day. Meet 3 of 4 and you earn 75; meet them all and you earn 100.")
                    rule("checkmark.circle", "Met or not — no partial credit",
                         "A goal counts only once it's fully met.")
                    rule("person.2", "Your goals, your targets",
                         "Everyone is scored against the goals they track and their own targets, so someone tracking two goals can tie someone tracking five.")
                    rule("moon.zzz", "Unlogged days score 0",
                         "A day with nothing logged earns nothing. A day where no goal applies — say, a rest day when you only track workouts — earns 100 if you logged anything.")
                    rule("chart.bar", "This week's total",
                         "The leaderboard adds up every day from the start of this week through today, so the most anyone can have is 100 × days so far.")
                }
                .padding(.vertical, 4)
            }
            Section {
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
                            Image(icon: goal.icon).foregroundStyle(Theme.accent)
                        }
                    }
                }
                .padding(.vertical, 4)

            }
            Section {
                Text("Challenges use the same daily score: “Most goal points” adds it up over the challenge, and “Most perfect days” counts days at 100. Workout challenges score minutes, workouts, or pounds lifted instead.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textDim)
                    .padding(.vertical, 4)
            }
        }
        .themedForm()
        .navigationTitle("How Points Work")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func rule(_ icon: String, _ title: String, _ detail: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.caption).foregroundStyle(Theme.textDim)
            }
        } icon: {
            Image(icon: icon).foregroundStyle(Theme.accent)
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
        case .sleep: "Not part of your points. Sleep stays on your phone."
        }
    }
}

// MARK: - Challenges

private struct ChallengesSection: View {
    let me: FriendStatus
    let myID: String?
    let friends: [Friend]
    let onNew: () -> Void
    let onProblem: (String) -> Void
    let onJoined: () async -> Void
    private var social: SocialService { .shared }
    @State private var joining: String?

    var body: some View {
        let today = DayKey.string(Date())
        let people: [(id: String, status: FriendStatus)] =
            (myID.map { [($0, me)] } ?? []) + friends.map { ($0.id, $0.status) }
        Section {
            ForEach(social.challenges) { challenge in
                VStack(alignment: .leading, spacing: 10) {
                    ChallengeRow(challenge: challenge.round(on: today), people: people, myID: myID, today: today,
                                 past: challenge.repeats == nil ? [] : social.results.filter { $0.challengeID == challenge.id })
                    if social.needsMyAnswer(challenge) {
                        Text("Joining shares your daily \(challenge.kind == .steps ? "steps from Apple Health" : "distance from recorded workouts") with everyone in it, for the days of the challenge. They're stored in your iCloud.")
                            .font(.caption).foregroundStyle(Theme.textDim)
                        HStack {
                            Button("Join") { join(challenge) }.buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("challenge.join")
                            Button("Not for me") { leave(challenge) }.buttonStyle(.bordered)
                        }
                        .font(.subheadline.weight(.semibold))
                        .disabled(joining == challenge.id)
                    }
                }
                    .swipeActions {
                        if challenge.creatorID != myID {
                            Button("Leave", role: .destructive) { leave(challenge) }
                        }
                        if challenge.creatorID == myID {
                            Button("Delete", role: .destructive) {
                                Task {
                                    if let problem = await social.deleteChallenge(challenge) { onProblem(problem) }
                                }
                            }
                        }
                    }
            }
            Button {
                onNew()
            } label: {
                Label("New challenge", icon: "trophy")
            }
        } header: {
            Text("Challenges")
        }
    }

    private func join(_ challenge: Challenge) {
        joining = challenge.id
        Task {
            if challenge.kind == .steps, !HealthKitService.shared.isEnabled {
                onProblem("Steps come from Apple Health. Turn it on in Settings first.")
            } else if let problem = await social.reply(.yes, about: challenge.id) {
                onProblem(problem)
            } else {
                await onJoined()
            }
            joining = nil
        }
    }

    private func leave(_ challenge: Challenge) {
        Task {
            if let problem = await social.reply(.no, about: challenge.id) { onProblem(problem) } else { await onJoined() }
        }
    }
}

private struct ChallengeRow: View {
    let challenge: Challenge
    let people: [(id: String, status: FriendStatus)]
    let myID: String?
    let today: String
    var past: [ChallengeResult] = []

    var body: some View {
        let standings = challenge.standings(people)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(challenge.title).font(.headline)
                Spacer()
                Text(statusText).font(.caption).foregroundStyle(Theme.textDim)
            }
            let best = Double(max(1, standings.first?.score ?? 1))
            ForEach(Array(standings.enumerated()), id: \.element.id) { i, s in
                RaceBar(name: s.id == myID ? "You" : s.name, score: challenge.kind.scoreText(s.score), unit: challenge.kind.unit,
                        fraction: Double(s.score) / best, isMe: s.id == myID,
                        leads: i == 0 && s.score > 0 && challenge.hasStarted(today: today),
                        leadIcon: challenge.isOver(today: today) ? "trophy.fill" : "crown.fill")
            }
            if let repeats = challenge.repeats {
                Label(repeats.label, systemImage: "repeat").font(.caption).foregroundStyle(Theme.textDim)
            }
            if !past.isEmpty {
                DisclosureGroup("Past winners") {
                    ForEach(past) { r in
                        LabeledContent("\(r.winners(myID: myID)), \(r.score)",
                                       value: DayKey.date(r.end)?.formatted(.dateTime.month(.abbreviated).day()) ?? r.end)
                    }
                }
                .font(.caption)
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
    var onCreated: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: Challenge.Kind = .points
    @State private var exercise: String?
    @State private var pickingExercise = false
    @State private var selected: Set<String> = []
    @State private var length: Length = .thisWeek
    @State private var repeats: Challenge.Repeat?
    @State private var saving = false
    @State private var problem: String?

    /// `with` ticks people to begin with; `like` starts from one that's over.
    init(plan: Plan, friends: [Friend], with people: Set<String> = [], like: ChallengeResult? = nil, onCreated: @escaping () -> Void = {}) {
        self.plan = plan
        self.friends = friends
        self.onCreated = onCreated
        _selected = State(initialValue: people)
        _kind = State(initialValue: like?.kind ?? .points)
        _exercise = State(initialValue: like?.exercise)
        guard let like, let start = DayKey.date(like.start), let end = DayKey.date(like.end) else { return }
        let days = start.days(to: end) + 1
        _length = State(initialValue: days < 11 ? .sevenDays : days < 22 ? .fourteenDays : .thirtyDays)
    }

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
        PanelForm {
            Section {
                Picker("Challenge", selection: $kind) {
                    Section("Goals") {
                        ForEach(Challenge.Kind.goalKinds) { Text($0.label).tag($0) }
                    }
                    Section("Workouts & activity") {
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
                        Text(kind.asksToJoin
                             ? "Starting it shares your daily \(kind == .steps ? "steps" : "distance") with everyone in it, for the days of the challenge. They're stored in your iCloud. Friends share theirs only if they join, and need this version of Steady to see it."
                             : kind == .liftPR
                             ? "While it runs, everyone in it sees each other's heaviest sets of this exercise — no other workout numbers."
                             : "While it runs, everyone in it sees each other's daily workout totals — minutes, workouts, and weight lifted.")
                    }
                }
            }
            Section {
                Picker("Repeat", selection: $repeats) {
                    Text("Never").tag(Challenge.Repeat?.none)
                    ForEach(Challenge.Repeat.allCases) { Text($0.label).tag(Challenge.Repeat?.some($0)) }
                }
                if repeats == nil {
                    Picker("Length", selection: $length) {
                        ForEach(Length.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            } header: {
                Text("How long")
            } footer: {
                if repeats != nil {
                    Text("Starts today and again each \(repeats == .weekly ? "week" : "month") on this day, until you delete it. Anyone can leave.")
                }
            }
            Section("Who") {
                FriendPickerRows(selected: $selected)
            }
        }
        .themedForm()
        .friendProblem($problem)
        .navigationTitle("New challenge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Start") {
                    if kind == .steps, !HealthKitService.shared.isEnabled {
                        problem = "Steps come from Apple Health. Turn it on in Settings first."
                        return
                    }
                    let cal = Calendar.current
                    let today = cal.startOfDay(for: Date())
                    let next = repeats.flatMap { cal.date(byAdding: $0 == .weekly ? .day : .month, value: $0 == .weekly ? 7 : 1, to: today) }
                    let (start, end) = next.flatMap { cal.date(byAdding: .day, value: -1, to: $0) }.map { (today, $0) } ?? length.range()
                    saving = true
                    Task {
                        problem = await SocialService.shared.createChallenge(kind: kind, exercise: exercise,
                                                                   with: Array(selected),
                                                                   start: start, end: end, repeats: repeats)
                        saving = false
                        guard problem == nil else { return }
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
    @AppStorage(SocialService.Keys.shareWorkoutsSince) private var shareWorkoutsSince = 0.0

    var body: some View {
        PanelForm {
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
                Toggle("Finished workouts", isOn: Binding(get: { shareWorkoutsSince > 0 },
                                                          set: { shareWorkoutsSince = $0 ? Date().timeIntervalSince1970 : 0 }))
            } header: {
                Text("What friends see")
            } footer: {
                Text("Friends see how far along you are on each goal you track, your daily score, and anything you post. They don't see your calories, food, water amounts, or weight. Finished workouts share each one's name, type, and length, from now on. A workout challenge shares the numbers it compares, while it runs. All of it is end-to-end encrypted: it goes through Steady's server, which can't read it, only to people you invite.")
            }

            if SocialService.shared.isInvited {
                Section {
                    Label("You've been invited — set up your profile to accept.", systemImage: "envelope.open.fill")
                        .foregroundStyle(Theme.accent)
                }
            }

            if let error = SocialService.shared.problem {
                Section { Text(error).foregroundStyle(Theme.warn) }
            }

            if !SocialService.shared.isInvited {
                Section { NavigationLink { AddThisPhoneView() } label: { Label("Add this phone", systemImage: "iphone.gen3.badge.plus") }.accessibilityIdentifier("friends.addPhone") } footer: {
                    Text("Already use Friends on another phone? Bring everyone here with a code from it.")
                }
            }

            Section {
                Button {
                    working = true
                    Task {
                        await SocialService.shared.enable(name: name, photo: photo)
                        await SocialService.shared.sync(plan: plan, profile: profile)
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
        .themedForm()
        .keyboardDoneButton()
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

/// Everything here saves as it changes; there's nothing to confirm on the way
/// out, so swiping the sheet away loses nothing.
struct SocialSettingsView: View {
    let plan: Plan
    let profile: UserProfile
    /// False when pushed from Settings, where Back already leaves.
    var showsDone = true
    @Environment(\.dismiss) private var dismiss
    @State private var name = SocialService.shared.name
    @State private var pick: PhotosPickerItem?
    @State private var confirmOff = false
    @State private var turningOff = false
    @State private var problem: String?
    @AppStorage(SocialService.Keys.shareGoals) private var shareGoals = true
    @AppStorage(SocialService.Keys.shareStreak) private var shareStreak = true
    @AppStorage(SocialService.Keys.shareWorkoutsSince) private var shareWorkoutsSince = 0.0
    @AppStorage(SocialService.Keys.notifyClosed) private var notifyClosed = true
    @AppStorage(SocialService.Keys.notifyStreak) private var notifyStreak = true
    @AppStorage(SocialService.Keys.notifyCheers) private var notifyCheers = true
    @AppStorage(SocialService.Keys.notifyNudges) private var notifyNudges = true
    @AppStorage(SocialService.Keys.hideText) private var hideText = false

    private var social: SocialService { .shared }
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        PanelForm {
            Section {
                VStack(spacing: 12) {
                    PhotosPicker(selection: $pick, matching: .images) {
                        ZStack(alignment: .bottomTrailing) {
                            FriendAvatar(name: cleanName.isEmpty ? "?" : cleanName, photo: social.myPhoto, size: 88)
                            Image(systemName: "camera.circle.fill")
                                .font(.title2)
                                .foregroundStyle(Theme.accent, Theme.surface)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Change profile photo")
                    TextField("Your name", text: $name)
                        .textContentType(.givenName)
                        .submitLabel(.done)
                        .multilineTextAlignment(.center)
                        .font(.title3.weight(.semibold))
                    if cleanName.isEmpty {
                        Text("Friends will keep seeing “\(social.name)” until you type a new name.")
                            .font(.caption).foregroundStyle(Theme.warn)
                    }
                    if social.isCreator { CreatorCard() }
                    if social.myPhoto != nil {
                        Button("Remove photo", role: .destructive) {
                            social.setPhoto(nil)
                            pick = nil
                            publish()
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                Toggle("Today's goal progress", isOn: $shareGoals)
                Toggle("Streak", isOn: $shareStreak)
                Toggle("Finished workouts", isOn: Binding(get: { shareWorkoutsSince > 0 },
                                                          set: { shareWorkoutsSince = $0 ? Date().timeIntervalSince1970 : 0 }))
            } header: {
                Text("Share with friends")
            } footer: {
                Text("Your daily score always counts toward the leaderboard and challenges. Finished workouts share each one's name, type, and length in the feed, starting from when you turn it on. Food, weight, and progress photos are never shared. Other workout numbers are shared only inside a workout challenge you're in, while it runs, and steps or miles only once you start or join a challenge on them. A coach you've agreed to sees more, listed when you agree.")
            }

            Section {
                NavigationLink { ProfilePreviewView(plan: plan, profile: profile) } label: {
                    Label("See your profile as friends do", systemImage: "eye")
                }
                .accessibilityIdentifier("friends.preview")
            }

            ShareMilestonesSection(plan: plan, profile: profile, onChange: publish)

            Section("Notify me when") {
                Toggle("A friend closes every goal", isOn: $notifyClosed)
                Toggle("A friend hits a streak milestone", isOn: $notifyStreak)
                pushToggle("A friend nudges me", $notifyNudges)
                pushToggle("Cheers, replies & invites", $notifyCheers)
            }

            Section {
                Toggle("Hide what messages say", isOn: $hideText).accessibilityIdentifier("friends.hideText")
            } footer: { Text("Notifications show who it's from and nothing else.") }

            if social.server.state.on {
                Section {
                    Toggle("Read receipts", isOn: Binding(get: { social.server.state.lists.me?.receipts ?? true }, set: { on in act { try await social.server.setReceipts(on) } }))
                        .accessibilityIdentifier("friends.receipts")
                } header: { Text("Privacy") } footer: { Text("Off means friends don't see when you've read their messages, and you don't see when they have.") }
                if !social.server.state.lists.blocked.isEmpty {
                    Section("Blocked") {
                        ForEach(social.server.state.lists.blocked, id: \.self) { id in
                            HStack {
                                Text(social.server.name(of: id))
                                Spacer()
                                Button("Unblock") { Task { if let failed = await social.unblock(id) { problem = failed } } }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section {
                    NavigationLink { FriendPhonesView() } label: {
                        HStack { Label("Your phones", systemImage: "iphone.gen3"); Spacer(); Text("\(social.server.state.lists.me?.devices.count ?? 1)").foregroundStyle(Theme.textDim) }
                    }
                    .accessibilityIdentifier("friends.phones")
                    NavigationLink { NewsView() } label: { Label("News and feedback", systemImage: "megaphone") }.accessibilityIdentifier("friends.newsRow")
                }
            }

            Section {
                Button(role: .destructive) { confirmOff = true } label: {
                    HStack {
                        Text(turningOff ? "Turning off…" : "Turn off Friends")
                        Spacer()
                        if turningOff { ProgressView() }
                    }
                }
                .disabled(turningOff)
            } footer: {
                Text("Deletes your messages, posts, and everything else you share, on all your phones. Your journal stays.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Friends Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onChange(of: pick) { _, item in
            Task {
                guard let item else { return }
                if let data = try? await item.loadTransferable(type: Data.self) {
                    social.setPhoto(data)
                    publish()
                } else {
                    problem = "That photo couldn't be loaded. Try another one."
                }
            }
        }
        .onChange(of: name) { _, _ in
            guard !cleanName.isEmpty else { return }
            social.setName(cleanName)
            publish()
        }
        .onChange(of: shareGoals) { _, _ in publish() }
        .onChange(of: shareStreak) { _, _ in publish() }
        .onChange(of: hideText) { _, _ in social.tellServerAboutPhone() }
        .onChange(of: notifyClosed) { _, _ in social.tellServerAboutPhone() }
        .onChange(of: notifyStreak) { _, _ in social.tellServerAboutPhone() }
        .onChange(of: shareWorkoutsSince) { _, _ in publish() }
        .friendProblem($problem)
        .confirmationDialog("Turn off Friends?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                turningOff = true
                Task {
                    problem = await social.disable()
                    turningOff = false
                    if problem == nil { dismiss() }
                }
            }
            if (social.server.state.lists.me?.devices.count ?? 1) > 1 {
                Button("Only on this phone", role: .destructive) { Task { problem = await social.leaveHere(); if problem == nil { dismiss() } } }
            }
        } message: {
            Text("Every friend will lose access to your goals, and you'll stop seeing theirs. Your messages are deleted from the server. It can't be undone.")
        }
    }

    private func publish() { social.publishSoon(plan: plan, profile: profile) }
    private func act(_ work: @escaping () async throws -> Void) { Task { do { try await work() } catch { problem = SocialService.describe(error) } } }

    /// These two live on the sender's side. If it can't be told, the switch goes
    /// back, so it never shows something that isn't so.
    private func pushToggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(title, isOn: Binding(get: { value.wrappedValue }, set: { on in
            value.wrappedValue = on
            Task {
                do { try await social.updateCheerSubscription() } catch {
                    value.wrappedValue = !on
                    problem = "Couldn't change that notification. Check your connection and try again."
                }
            }
        }))
    }
}
