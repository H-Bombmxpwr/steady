import PhotosUI
import SwiftUI

// MARK: - Faces across the top

/// Everyone's day at a glance: a face for each friend, ringed with how far
/// through today's goals they are.
struct FriendStrip: View {
    let me: FriendStatus?
    let photo: Data?
    let friends: [Friend]
    let today: String
    let onInvite: () -> Void
    let open: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                face("You", photo: photo, name: me?.name ?? "Me", progress: me?.todayFraction(today: today) ?? 0, creator: SocialService.shared.isCreator)
                ForEach(friends) { friend in
                    let progress = friend.status.todayFraction(today: today)
                    Button { open(friend.id) } label: { face(friend.status.name, photo: friend.photo, name: friend.status.name, progress: progress, creator: SocialService.shared.isCreator(friend.id)) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(friend.status.name), \(Int(progress * 100)) percent of today's goals")
                        .accessibilityIdentifier("face.\(friend.status.name)")
                }
                Button(action: onInvite) {
                    VStack(spacing: 5) {
                        Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                            .frame(width: 64, height: 64)
                            .background(Circle().strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                        Text("Invite").font(.caption).foregroundStyle(Theme.textDim)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Invite a friend")
                .accessibilityIdentifier("friends.invite")
            }
            .padding(.horizontal, 4).padding(.vertical, 6)
        }
    }

    static let invite = "Let's keep each other on track — tap to add me as a friend on Steady."

    private func face(_ label: String, photo: Data?, name: String, progress: Double, creator: Bool) -> some View {
        VStack(spacing: 5) {
            FriendAvatar(name: name, photo: photo, size: 64, progress: progress)
            HStack(spacing: 3) {
                Text(label).font(.caption).lineLimit(1)
                if creator { CreatorBadge(size: 15) }
            }
            .frame(maxWidth: 74)
        }
        .contentShape(Rectangle())
    }
}

// MARK: - The feed

struct FeedSection: View {
    let plan: Plan
    let items: [FeedItem]
    let onOpen: (FeedItem) -> Void
    let onProblem: (String) -> Void
    let onPost: () -> Void
    @State private var limit = 25

    var body: some View {
        Section {
            Button(action: onPost) {
                HStack(spacing: 12) {
                    FriendAvatar(name: SocialService.shared.name, photo: SocialService.shared.myPhoto, size: 34)
                    Text("Share something…").foregroundStyle(Theme.textDim)
                    Spacer()
                    Image(systemName: "photo").foregroundStyle(Theme.accent)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share something with friends")
            .accessibilityIdentifier("feed.post")
        }
        if items.isEmpty {
            Section {
                Text("Closed goals, streaks, badges, and challenge wins show up here, along with anything you or your friends post.")
                    .font(.subheadline).foregroundStyle(Theme.textDim)
            }
        }
        ForEach(items.prefix(limit)) { item in
            Section { FeedCard(item: item, onOpen: { onOpen(item) }, onProblem: onProblem) }
        }
        if items.count > limit {
            Section { Button("Show more") { limit += 25 } }
        }
    }
}

struct FeedCard: View {
    let item: FeedItem
    /// nil on the item's own page, where there's nowhere further to go.
    var onOpen: (() -> Void)?
    let onProblem: (String) -> Void
    private var feed: FriendFeed { .shared }
    private var social: SocialService { .shared }
    @State private var confirmDelete = false
    @State private var showingReactions = false
    @State private var reporting: FeedPost?
    @Environment(\.openURL) private var openURL

    private var isMine: Bool { item.ownerID == social.myID }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FriendAvatar(name: item.name, photo: isMine ? social.myPhoto : social.friends.first { $0.id == item.ownerID }?.photo, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    PersonName(name: isMine ? "You" : item.name, id: item.ownerID).font(.subheadline.weight(.semibold))
                    Text(when).font(.caption).foregroundStyle(Theme.textDim)
                }
                Spacer()
                Menu {
                    if isMine {
                        if case .post = item.kind { Button("Delete", role: .destructive) { confirmDelete = true } }
                        else { Button("Hide from my feed") { withAnimation { feed.hide(item) } } }
                    } else {
                        Button { withAnimation { feed.hide(item) } } label: { Label("Hide this", systemImage: "eye.slash") }
                        if case .post(let post) = item.kind {
                            Button(role: .destructive) { report(post) } label: { Label("Report", systemImage: "exclamationmark.bubble") }
                        }
                    }
                } label: { Image(systemName: "ellipsis").foregroundStyle(Theme.textDim).frame(width: 32, height: 32) }
                    .accessibilityLabel("More")
            }
            content
            HStack(spacing: 14) {
                reactButton
                if let onOpen {
                    let count = feed.comments(on: item).count
                    Button(action: onOpen) {
                        Label(count == 0 ? "Comment" : "\(count)", systemImage: "bubble.left")
                    }
                    .accessibilityLabel(count == 0 ? "Comment" : "\(count) comments")
                    .accessibilityIdentifier("feed.comment")
                }
                Spacer()
                let others = feed.reactions(to: item)
                if !others.isEmpty {
                    Button { showingReactions = true } label: {
                        Text(Array(NSOrderedSet(array: others.map(\.emoji))).compactMap { $0 as? String }.joined() + " \(others.count)")
                            .foregroundStyle(Theme.textDim)
                            .padding(.vertical, 6).padding(.leading, 12)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("feed.reactions")
                    .accessibilityHint("Shows who reacted")
                    .accessibilityLabel("\(others.count) reactions: " + others.map { "\($0.name) \($0.emoji)" }.joined(separator: ", "))
                }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showingReactions) {
            NavigationStack { ReactionsView(item: item) }
                .presentationDetents([.medium, .large])
                .themedRoot()
        }
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                guard case .post(let post) = item.kind else { return }
                Task { if let problem = await feed.delete(post) { onProblem(problem) } }
            }
        }
        .sheet(item: $reporting) { post in NavigationStack { ReportView(person: item.ownerID, post: post) { withAnimation { feed.hide(item) } } }.themedRoot() }
    }

    @ViewBuilder
    private var content: some View {
        switch item.kind {
        case .goals: line("checkmark.seal.fill", Theme.accent, "Closed every goal", nil)
        case .streak(let n): line("flame.fill", Theme.warn, "Reached a \(n)-day streak", nil)
        case .badge(let id): if let badge = Milestone.badge(id) { line(badge.icon, badge.tint, "Earned a badge: \(badge.label)", nil) }
        case .win(let title, let score): line("trophy.fill", Theme.warn, "Won \(title.lowercased())", score)
        case .workout(let name, let minutes, let raw):
            let category = WorkoutCategory(rawValue: raw) ?? .other
            line(category.icon, category.tint, name, minutes > 0 ? "\(category.label), \(minutes) min" : category.label)
        case .post(let post):
            if !post.text.isEmpty { Text(post.text).frame(maxWidth: .infinity, alignment: .leading) }
            if post.hasPhoto { FeedPhoto(post: post, owner: item.ownerID) }
        }
    }

    private func line(_ icon: String, _ tint: Color, _ title: String, _ detail: String?) -> some View {
        HStack(spacing: 12) {
            SectionIcon(systemImage: icon, size: 38, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.textDim) }
            }
            Spacer(minLength: 0)
        }
    }

    /// Tap for a heart, hold for the others.
    private var reactButton: some View {
        let mine = feed.myReaction(to: item)
        return Menu {
            ForEach(FeedAnswers.emoji, id: \.self) { e in
                Button(e) { react(e) }
            }
            if mine != nil { Button("Remove") { react(nil) } }
        } label: {
            if let mine { Text(mine) } else { Label("React", icon: "heart") }
        } primaryAction: {
            react(mine == nil ? FeedAnswers.emoji[0] : nil)
        }
        .accessibilityLabel(mine.map { "Your reaction: \($0)" } ?? "React")
        .accessibilityIdentifier("feed.react")
    }

    private func react(_ emoji: String?) {
        Haptics.tap()
        withAnimation(.snappy) { feed.react(emoji, to: item) }
    }

    private var when: String {
        guard item.dayOnly else { return item.at.formatted(.relative(presentation: .named)) }
        let cal = Calendar.current
        return cal.isDateInToday(item.at) ? "Today" : cal.isDateInYesterday(item.at) ? "Yesterday" : item.at.formatted(.dateTime.weekday(.wide).month().day())
    }

    /// Through the server when they're on it; otherwise an email with what was
    /// posted, for the person to send.
    private func report(_ post: FeedPost) {
        if social.server.isFriend(item.ownerID) { reporting = post; return }
        var c = URLComponents(string: "mailto:support@hxr.life")
        c?.queryItems = [URLQueryItem(name: "subject", value: "Report a post on Steady"),
                         URLQueryItem(name: "body", value: "What's wrong with it:\n\n\nPost \(post.id) by \(item.name):\n\(post.text)")]
        if let url = c?.url { openURL(url) }
        withAnimation { feed.hide(item) }
    }
}

/// Who reacted to something in the feed, and with what.
private struct ReactionsView: View {
    let item: FeedItem
    private var social: SocialService { .shared }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PanelList {
            ForEach(FriendFeed.shared.reactions(to: item)) { reaction in
                let isMe = reaction.id == social.myID
                HStack(spacing: 12) {
                    FriendAvatar(name: isMe ? social.name : reaction.name,
                                 photo: isMe ? social.myPhoto : social.friends.first { $0.id == reaction.id }?.photo, size: 38)
                    PersonName(name: reaction.name, id: reaction.id)
                    Spacer()
                    Text(reaction.emoji).font(.title3)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(reaction.name) reacted \(reaction.emoji)")
                .accessibilityIdentifier("reaction.\(reaction.name)")
            }
        }
        .themedForm()
        .navigationTitle("Reactions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

private struct FeedPhoto: View {
    let post: FeedPost
    let owner: String
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 420)
            } else {
                Rectangle().fill(Theme.surface2).frame(height: 200).overlay {
                    if missing { Label("Couldn't load this photo", systemImage: "photo").font(.footnote).foregroundStyle(Theme.textDim) } else { ProgressView() }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Photo")
        .task(id: post.id) {
            image = await FriendFeed.shared.photo(for: post, from: owner)
            missing = image == nil
        }
    }
}

// MARK: - One item and its comments

struct FeedItemView: View {
    let item: FeedItem
    private var feed: FriendFeed { .shared }
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?
    static let limit = 300

    var body: some View {
        let comments = feed.comments(on: item)
        PanelList {
            Section { FeedCard(item: item, onProblem: { problem = $0 }) }
            Section("Comments") {
                if comments.isEmpty { Text("None yet.").foregroundStyle(Theme.textDim) }
                ForEach(comments) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(c.name).font(.subheadline.weight(.semibold))
                            Text(c.at.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.textDim)
                        }
                        Text(c.text)
                    }
                    .swipeActions {
                        if c.personID == SocialService.shared.myID {
                            Button("Delete", role: .destructive) { withAnimation { feed.removeComment(c.id, from: item) } }
                        }
                    }
                }
            }
        }
        .themedForm()
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                TextField("Add a comment", text: $text, axis: .vertical).lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 20).fill(Theme.surface2))
                    .accessibilityIdentifier("feed.comment.text")
                    .onChange(of: text) { _, new in if new.count > Self.limit { text = String(new.prefix(Self.limit)) } }
                Button {
                    feed.comment(text.trimmingCharacters(in: .whitespacesAndNewlines), on: item)
                    text = ""
                    Keyboard.dismiss()
                    Haptics.success()
                } label: { Image(systemName: "arrow.up.circle.fill").font(.title) }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("Send comment")
                    .accessibilityIdentifier("feed.comment.send")
            }
            .padding(.horizontal).padding(.vertical, 8)
            .background(.bar)
        }
        .keyboardDoneButton()
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .friendProblem($problem)
    }
}

// MARK: - Writing a post

struct NewPostView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var pick: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var posting = false
    @State private var problem: String?
    @FocusState private var focused: Bool
    static let limit = 500

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        PanelForm {
            Section {
                TextField("What's going on?", text: $text, axis: .vertical).lineLimit(4...10).focused($focused)
                    .accessibilityIdentifier("post.text")
                    .onChange(of: text) { _, new in if new.count > Self.limit { text = String(new.prefix(Self.limit)) } }
                if let image {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12)).frame(maxWidth: .infinity)
                    Button("Remove photo", role: .destructive) { self.image = nil; pick = nil }
                }
                PhotosPicker(selection: $pick, matching: .images) { Label(image == nil ? "Add a photo" : "Choose another", systemImage: "photo") }
            } footer: {
                Text("All your friends on Steady can see this. It's kept in your iCloud for 90 days, or until you delete it. Where and when a photo was taken is left out, and your progress photos are never offered here.")
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("New Post")
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let loaded = UIImage(data: data) { image = loaded }
                else { problem = "That photo couldn't be loaded. Try another one." }
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Post") {
                    posting = true
                    Task {
                        problem = await FriendFeed.shared.post(clean, photo: image)
                        posting = false
                        guard problem == nil else { return }
                        Haptics.success()
                        dismiss()
                    }
                }
                .disabled(posting || (clean.isEmpty && image == nil))
                .accessibilityIdentifier("post.send")
            }
        }
        .onAppear { focused = true }
    }
}
