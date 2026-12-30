import SwiftUI

/// The latest few conversations, on the feed.
struct MessagesSection: View {
    let onOpen: (String) -> Void
    let onAll: () -> Void
    private var social: SocialService { .shared }

    var body: some View {
        let threads = social.threads
        if !threads.isEmpty {
            Section("Messages") {
                ForEach(threads.prefix(3)) { thread in
                    Button { onOpen(thread.id) } label: { ThreadRow(thread: thread) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("thread.\(thread.friend.status.name)")
                }
                if threads.count > 3 {
                    Button("Show all \(threads.count)", action: onAll).font(.footnote)
                }
            }
        }
    }

}

/// Every conversation, and everyone there isn't one with yet.
struct MessagesView: View {
    private var social: SocialService { .shared }

    var body: some View {
        let threads = social.threads
        let talking = Set(threads.map(\.id))
        let others = social.friends.filter { !talking.contains($0.id) }
        PanelList {
            if !threads.isEmpty {
                Section {
                    ForEach(threads) { thread in
                        NavigationLink { ConversationView(friendID: thread.id) } label: { ThreadRow(thread: thread) }
                            .accessibilityIdentifier("messages.\(thread.friend.status.name)")
                    }
                }
            }
            if !others.isEmpty {
                Section("Start a conversation") {
                    ForEach(others) { friend in
                        NavigationLink { ConversationView(friendID: friend.id) } label: {
                            HStack(spacing: 12) {
                                FriendAvatar(name: friend.status.name, photo: friend.photo, size: 42)
                                PersonName(name: friend.status.name, id: friend.id)
                            }
                        }
                        .accessibilityIdentifier("messages.\(friend.status.name)")
                    }
                }
            }
            if social.friends.isEmpty {
                Text("Once you've added a friend, you can message them here.").foregroundStyle(Theme.textDim)
            }
        }
        .themedForm()
        .navigationTitle("Messages")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await social.refresh() }
        .keepsFriendsFresh()
    }
}

private struct ThreadRow: View {
    let thread: MessageThread
    private var social: SocialService { .shared }

    var body: some View {
        HStack(spacing: 12) {
            FriendAvatar(name: thread.friend.status.name, photo: thread.friend.photo, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    PersonName(name: thread.friend.status.name, id: thread.id).font(.subheadline.weight(.semibold))
                    if social.isMuted(thread.id) {
                        Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(Theme.textDim).accessibilityLabel("Muted")
                    }
                    Spacer(minLength: 8)
                    Text(thread.last.sentAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.textDim)
                }
                HStack(spacing: 6) {
                    Text((thread.last.mine ? "You: " : "") + thread.last.text)
                        .font(.subheadline).foregroundStyle(thread.unread ? .primary : Theme.textDim).lineLimit(1)
                    Spacer(minLength: 0)
                    if thread.unread {
                        Text("\(thread.unreadCount)")
                            .font(.caption2.bold()).monospacedDigit()
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(Theme.accent))
                            .accessibilityLabel("\(thread.unreadCount) new")
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// Looks for anything new every few seconds, while this is on screen and
    /// the app is in front.
    func keepsFriendsFresh() -> some View { modifier(FriendsPolling()) }
}

private struct FriendsPolling: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.task(id: phase) {
            guard phase == .active else { return }
            // Opening the screen, or coming back to the app, already looked.
            while (try? await Task.sleep(for: .seconds(SocialService.pollEvery))) != nil {
                await SocialService.shared.poll()
            }
        }
    }
}

/// Both sides of what you and a friend have said, with somewhere to type.
struct ConversationView: View {
    let friendID: String
    @State private var text = ""
    @State private var sending = false
    @State private var problem: String?
    /// The message being held down, by ID.
    @State private var held: String?
    @FocusState private var focused: Bool
    private var social: SocialService { .shared }

    static let limit = 140
    private var friend: Friend? { social.friends.first { $0.id == friendID } }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let lines = social.conversation(with: friendID)
        let name = friend?.status.name ?? "Friend"
        ScrollView {
            LazyVStack(spacing: 6) {
                if lines.isEmpty {
                    Text("Say something to \(name).")
                        .font(.subheadline).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.center)
                        .padding(.top, 40)
                }
                if let friend { privacy(ThreadPrivacy.of(lines, friend: friend.status), name) }
                ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                    if i == 0 || !Calendar.current.isDate(lines[i - 1].sentAt, inSameDayAs: line.sentAt) {
                        Text(Self.day(line.sentAt)).font(.caption).foregroundStyle(Theme.textDim).padding(.top, 14).padding(.bottom, 2)
                    }
                    bubble(line, name: name)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .defaultScrollAnchor(.bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer(name, answering: lines.last { !$0.isNote }.map { !$0.mine } ?? false) }
        .brandBackground()
        .toolbar { ToolbarItem(placement: .principal) { PersonName(name: name, id: friendID).font(.headline) } }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .onAppear { social.markRead(friendID); social.reading = friendID }
        .onDisappear { if social.reading == friendID { social.reading = nil } }
        .keepsFriendsFresh()
        .onChange(of: lines.last?.id) { _, _ in social.markRead(friendID) }
    }

    @ViewBuilder
    private func bubble(_ line: ThreadLine, name: String) -> some View {
        if line.isNote {
            Label { Text(line.text) } icon: { Image(icon: line.icon) }
                .font(.caption).foregroundStyle(Theme.textDim)
                .padding(.vertical, 4)
                .accessibilityLabel("\(line.mine ? "You" : name): \(line.text)")
        } else {
            let side: HorizontalAlignment = line.mine ? .trailing : .leading
            VStack(alignment: side, spacing: -6) {
                words(line)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .foregroundStyle(line.mine ? Theme.onAccent : Color.primary)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(line.mine ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface)))
                    .onLongPressGesture(minimumDuration: 0.35) {
                        Haptics.tap()
                        held = line.id
                    }
                    .popover(isPresented: Binding(get: { held == line.id }, set: { if !$0 { held = nil } })) {
                        options(line, name: name).presentationCompactAdaptation(.popover)
                    }
                if line.myReaction != nil || line.theirReaction != nil {
                    Text([line.theirReaction, line.myReaction].compactMap { $0 }.joined(separator: " "))
                        .font(.footnote)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Theme.surface2))
                        .overlay(Capsule().strokeBorder(Theme.hairline))
                        .padding(.horizontal, 8)
                }
            }
            .frame(maxWidth: 290, alignment: line.mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(line, name))
            .accessibilityAction(named: "React or copy") { held = line.id }
            .accessibilityIdentifier("bubble.\(line.id)")
        }
    }

    @ViewBuilder
    private func words(_ line: ThreadLine) -> some View {
        if line.unreadable {
            Label(line.text, systemImage: "lock.fill").italic().foregroundStyle(Theme.textDim)
        } else {
            Text(line.text)
        }
    }

    private func spoken(_ line: ThreadLine, _ name: String) -> String {
        var out = "\(line.mine ? "You" : name): \(line.text), \(line.sentAt.formatted(date: .omitted, time: .shortened))"
        if let theirs = line.theirReaction { out += ", \(name) reacted \(theirs)" }
        if let mine = line.myReaction { out += ", you reacted \(mine)" }
        return out
    }

    private func options(_ line: ThreadLine, name: String) -> some View {
        VStack(spacing: 12) {
            if friend?.status.canReact == true {
                HStack(spacing: 4) {
                    ForEach(MessageReaction.choices, id: \.self) { emoji in
                        Button { react(emoji, to: line) } label: {
                            Text(emoji).font(.title2).padding(7)
                                .background(Circle().fill(line.myReaction == emoji ? Theme.accent.opacity(0.35) : .clear))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(line.myReaction == emoji ? "Remove \(emoji)" : "React \(emoji)")
                        .accessibilityIdentifier("react.\(emoji)")
                    }
                }
            } else {
                Text("\(name)'s version of Steady doesn't show reactions yet.")
                    .font(.footnote).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !line.unreadable {
                Divider()
                Button { UIPasteboard.general.string = line.text; held = nil } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
        .padding(14)
        .frame(maxWidth: 320)
    }

    private func react(_ emoji: String, to line: ThreadLine) {
        held = nil
        Haptics.tap()
        Task {
            if let failed = await social.react(MessageReaction.after(line.myReaction, tapping: emoji), to: line.id, with: friendID) { problem = failed }
        }
    }

    private func privacy(_ state: ThreadPrivacy, _ name: String) -> some View {
        Label(state.words(name), systemImage: state == .plain ? "lock.open" : "lock.fill")
            .font(.caption).foregroundStyle(Theme.textDim)
            .multilineTextAlignment(.center)
            .padding(.top, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.words(name))
            .accessibilityIdentifier("conversation.privacy")
    }

    private func composer(_ name: String, answering: Bool) -> some View {
        let ideas = answering ? CheerMessage.replies : CheerMessage.cheers
        return VStack(spacing: 8) {
            if text.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ideas, id: \.self) { idea in
                            Button(idea) { text = idea; focused = true }
                                .font(.footnote)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Capsule().fill(Theme.surface2))
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Message \(name)", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface2))
                    .onChange(of: text) { _, new in if new.count > Self.limit { text = String(new.prefix(Self.limit)) } }
                    .accessibilityIdentifier("conversation.text")
                Button { send(answering: answering) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 34))
                        .foregroundStyle(trimmed.isEmpty || sending ? Theme.textDim.opacity(0.5) : Theme.accent)
                }
                .disabled(trimmed.isEmpty || sending || friend == nil)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("conversation.send")
            }
            .padding(.horizontal)
            if text.count > Self.limit - 30 {
                Text("\(text.count) of \(Self.limit)").font(.caption2).foregroundStyle(Theme.textDim).monospacedDigit()
            }
        }
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func send(answering: Bool) {
        let words = trimmed
        text = ""
        sending = true
        Task {
            problem = await social.send(.cheer, text: words, to: friendID, topic: answering ? .reply : nil)
            sending = false
            // Not sent: give the words back, unless they've started on others.
            if problem != nil { if text.isEmpty { text = words } } else { Haptics.success() }
        }
    }

    private static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

extension ThreadLine {
    /// Something the app said for you, about a workout or a challenge.
    var isNote: Bool { kind == .challenge || [.workout, .session, .coach, .post].contains(topic) }
    var icon: String {
        CheerMessage(id: id, fromID: "", fromName: "", kind: kind, text: text, sentAt: sentAt).icon
    }
}
