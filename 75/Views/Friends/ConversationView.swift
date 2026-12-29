import SwiftUI

/// Everyone you've talked to, the latest first.
struct MessagesSection: View {
    let onOpen: (String) -> Void
    @State private var showAll = false
    private var social: SocialService { .shared }

    var body: some View {
        let threads = social.threads
        if !threads.isEmpty {
            Section("Messages") {
                ForEach(threads.prefix(showAll ? threads.count : 3)) { thread in
                    Button { onOpen(thread.id) } label: { row(thread) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("thread.\(thread.friend.status.name)")
                }
                if threads.count > 3 {
                    Button(showAll ? "Show fewer" : "Show all \(threads.count)") { withAnimation { showAll.toggle() } }.font(.footnote)
                }
            }
        }
    }

    private func row(_ thread: MessageThread) -> some View {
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
                    if thread.unread { Circle().fill(Theme.accent).frame(width: 9, height: 9).accessibilityLabel("New") }
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Both sides of what you and a friend have said, with somewhere to type.
struct ConversationView: View {
    let friendID: String
    @State private var text = ""
    @State private var sending = false
    @State private var problem: String?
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
                    Text("Say something to \(name). Only the two of you see it.")
                        .font(.subheadline).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.center)
                        .padding(.vertical, 40)
                }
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
        .onAppear { social.markRead(friendID) }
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
            Text(line.text)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .foregroundStyle(line.mine ? Theme.onAccent : Color.primary)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(line.mine ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface)))
                .frame(maxWidth: 290, alignment: line.mine ? .trailing : .leading)
                .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
                .contextMenu { Button { UIPasteboard.general.string = line.text } label: { Label("Copy", systemImage: "doc.on.doc") } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(line.mine ? "You" : name): \(line.text), \(line.sentAt.formatted(date: .omitted, time: .shortened))")
        }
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
