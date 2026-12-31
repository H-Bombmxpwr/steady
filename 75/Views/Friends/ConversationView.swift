import PhotosUI
import SwiftUI

/// The latest few conversations, on the feed.
struct MessagesSection: View {
    let onOpen: (Chat) -> Void
    let onAll: () -> Void
    private var social: SocialService { .shared }

    var body: some View {
        let threads = social.threads
        if !threads.isEmpty {
            Section("Messages") {
                ForEach(threads.prefix(3)) { thread in
                    Button { onOpen(thread.chat) } label: { ThreadRow(thread: thread) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("thread.\(thread.name)")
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
    @State private var makingGroup = false

    var body: some View {
        let threads = social.threads
        let talking = Set(threads.map(\.id))
        let others = social.friends.filter { !talking.contains($0.id) }
        PanelList {
            if !threads.isEmpty {
                Section {
                    ForEach(threads) { thread in
                        NavigationLink { ConversationView(chat: thread.chat) } label: { ThreadRow(thread: thread) }
                            .accessibilityIdentifier("messages.\(thread.name)")
                    }
                }
            }
            if !others.isEmpty {
                Section("Start a conversation") {
                    ForEach(others) { friend in
                        NavigationLink { ConversationView(chat: .with(friend.id)) } label: {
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
        .toolbar {
            if !social.server.friendIDs.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { makingGroup = true } label: { Image(systemName: "person.3") }
                        .accessibilityLabel("New group").accessibilityIdentifier("messages.newGroup")
                }
            }
        }
        .sheet(isPresented: $makingGroup) { NavigationStack { GroupEditView(group: nil) }.themedRoot() }
        .refreshable { await social.refresh() }
        .keepsFriendsFresh()
    }
}

private struct ThreadRow: View {
    let thread: MessageThread
    private var social: SocialService { .shared }
    private var preview: String {
        guard let last = thread.last else { return "Nobody's written yet" }
        let who = last.mine ? "You: " : last.from.map { "\(social.server.name(of: $0)): " } ?? ""
        return who + (last.text.isEmpty && last.photo != nil ? "Sent a photo" : last.text)
    }

    var body: some View {
        HStack(spacing: 12) {
            if let friend = thread.friend { FriendAvatar(name: friend.status.name, photo: friend.photo, size: 42) } else { GroupFace(size: 42) }
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    PersonName(name: thread.name, id: thread.friend?.id).font(.subheadline.weight(.semibold))
                    if social.isMuted(thread.chat) {
                        Image(systemName: "bell.slash.fill").font(.caption2).foregroundStyle(Theme.textDim).accessibilityLabel("Muted")
                    }
                    Spacer(minLength: 8)
                    if let last = thread.last { Text(last.sentAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.textDim) }
                }
                HStack(spacing: 6) {
                    Text(preview)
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

/// Both sides of what you and a friend, or a group, have said, with somewhere
/// to type.
struct ConversationView: View {
    let chat: Chat
    @State private var text = ""
    @State private var sending = false
    @State private var problem: String?
    /// The message being held down, by ID.
    @State private var held: String?
    @State private var picked: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var editing: ThreadLine?
    @State private var scheduling = false
    @State private var unsending: ThreadLine?
    @State private var viewing: PhotoRef?
    @State private var showingGroup = false
    @State private var position = ScrollPosition(edge: .bottom)
    /// At the newest message, and kept there as things arrive or change size.
    /// Off while someone has scrolled up to read.
    @State private var following = true
    @State private var scrolling = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    private var social: SocialService { .shared }
    private var server: FriendServer { social.server }

    /// To a friend whose Steady only reads short messages.
    static let limit = 140
    /// What the server takes, less room for sealing it.
    static let most = 8000
    private var friend: Friend? { chat.person.flatMap { id in social.friends.first { $0.id == id } } }
    /// Whether what's written here goes through the server.
    private var onServer: Bool { chat.group.map { server.group($0) != nil } ?? server.isFriend(chat.person ?? "") }
    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { (!trimmed.isEmpty || photo != nil) && !sending && (friend != nil || onServer) }

    var body: some View {
        let lines = social.conversation(in: chat)
        let name = social.chatName(chat)
        ScrollView {
            LazyVStack(spacing: 6) {
                if lines.isEmpty {
                    Text(chat.group == nil ? "Say something to \(name)." : "Say something to everyone in \(name).")
                        .font(.subheadline).foregroundStyle(Theme.textDim)
                        .multilineTextAlignment(.center)
                        .padding(.top, 40)
                }
                privacy(lines, name)
                ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
                    if i == 0 || !Calendar.current.isDate(lines[i - 1].sentAt, inSameDayAs: line.sentAt) {
                        Text(Self.day(line.sentAt)).font(.caption).foregroundStyle(Theme.textDim).padding(.top, 14).padding(.bottom, 2)
                    }
                    if let from = line.from, !line.isNote, i == 0 || lines[i - 1].from != from {
                        Text(server.name(of: from)).font(.caption).foregroundStyle(Theme.textDim)
                            .padding(.leading, 14).padding(.top, 4).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    bubble(line, name: line.from.map(server.name) ?? name)
                    note(under: line, last: line.id == lastMine(lines)?.id)
                }
                TypingLine(chat: chat)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        // Rows are only measured as they're drawn, and photos load late, so
        // the bottom moves after the chat opens.
        .onScrollGeometryChange(for: [CGFloat].self) { [$0.contentSize.height, $0.containerSize.height, $0.contentInsets.bottom] } action: { _, _ in
            if following, !scrolling { position.scrollTo(edge: .bottom) }
        }
        .onScrollPhaseChange { _, phase, context in
            switch phase {
            case .tracking, .interacting, .decelerating: scrolling = true
            case .idle where scrolling:
                scrolling = false
                let g = context.geometry
                following = g.contentSize.height + g.contentInsets.bottom - g.contentOffset.y - g.containerSize.height < 80
            default: break
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer(name, answering: lines.last { !$0.isNote }.map { !$0.mine } ?? false) }
        .brandBackground()
        .toolbar {
            ToolbarItem(placement: .principal) { PersonName(name: name, id: chat.person).font(.headline) }
            if chat.group != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingGroup = true } label: { Image(systemName: "info.circle") }
                        .accessibilityLabel("About this group").accessibilityIdentifier("conversation.group")
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .friendProblem($problem)
        .onAppear { social.markRead(chat); social.reading = chat }
        .onDisappear { if social.reading == chat { social.reading = nil } }
        .keepsFriendsFresh()
        .onChange(of: lines.last?.id) { _, _ in
            social.markRead(chat)
            // Writing something goes to it, wherever you'd scrolled to.
            if lines.last?.mine == true { following = true }
            if following { withAnimation { position.scrollTo(edge: .bottom) } }
        }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            Task {
                photo = (try? await item.loadTransferable(type: Data.self)).flatMap { $0.flatMap(UIImage.init) }
                if photo == nil { problem = "That photo couldn't be loaded. Try another one." }
                picked = nil
            }
        }
        .sheet(isPresented: $scheduling) {
            NavigationStack { SendLaterView(line: editing) { date in send(answering: false, at: date) } }.presentationDetents([.medium]).themedRoot()
        }
        .sheet(isPresented: $showingGroup) {
            NavigationStack { GroupInfoView(id: chat.group ?? "") { dismiss() } }.themedRoot()
        }
        .sheet(item: $viewing) { ref in
            NavigationStack {
                SealedPhoto(ref: ref).padding().frame(maxWidth: .infinity, maxHeight: .infinity).brandBackground()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { viewing = nil } } }
            }
            .themedRoot()
        }
        .confirmationDialog(unsending?.goesAt == nil ? "Unsend this message?" : "Cancel this message?", isPresented: Binding(get: { unsending != nil }, set: { if !$0 { unsending = nil } }), titleVisibility: .visible, presenting: unsending) { line in
            Button(line.goesAt == nil ? "Unsend" : "Cancel message", role: .destructive) { act { try await server.unsend(line.id) } }
        } message: { line in
            Text(line.goesAt == nil ? "It goes from everyone's phone. They may have seen it already." : "It won't be sent.")
        }
    }

    /// My newest message that has gone, which is where a receipt shows.
    private func lastMine(_ lines: [ThreadLine]) -> ThreadLine? { lines.last { $0.mine && $0.server && !$0.sending && $0.failed == nil && $0.goesAt == nil && !$0.isNote } }

    @ViewBuilder
    private func note(under line: ThreadLine, last: Bool) -> some View {
        if let failed = line.failed {
            HStack(spacing: 10) {
                Text(failed).foregroundStyle(Theme.danger)
                Button("Try again") { server.tryAgain(line.id) }
                Button("Delete") { server.discard(line.id) }
            }
            .font(.caption).buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else if let words = under(line, last: last) {
            Text(words).font(.caption2).foregroundStyle(Theme.textDim)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
        }
    }
    private func under(_ line: ThreadLine, last: Bool) -> String? {
        if let at = line.goesAt {
            let day = Self.day(at)
            return "Goes \(["Today", "Tomorrow"].contains(day) ? day.lowercased() : day) at \(at.formatted(date: .omitted, time: .shortened))"
        }
        if line.sending { return "Sending…" }
        var words: [String] = line.edited ? ["Edited"] : []
        if last {
            if chat.group != nil {
                let seen = server.people(in: chat).filter { server.readUpTo(chat, by: $0) >= line.sentAt }
                if !seen.isEmpty { words.append("Read by \(seen.count == server.people(in: chat).count ? "everyone" : ListFormatter.localizedString(byJoining: seen.map(server.name)))") }
            } else if let person = chat.person, server.readUpTo(chat, by: person) >= line.sentAt { words.append("Read") }
        }
        return words.isEmpty ? nil : words.joined(separator: " · ")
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
            let emoji = line.reactions + [line.theirReaction, line.myReaction].compactMap { $0 }
            VStack(alignment: side, spacing: -6) {
                VStack(alignment: .leading, spacing: 0) {
                    if let ref = line.photo { SealedPhoto(ref: ref).frame(maxWidth: 240, maxHeight: 300) }
                    if !line.text.isEmpty { words(line).padding(.horizontal, 14).padding(.vertical, 9) }
                }
                .foregroundStyle(line.mine ? Theme.onAccent : Color.primary)
                .background(line.mine ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .opacity(line.goesAt != nil || line.sending ? 0.6 : 1)
                .onTapGesture { if let ref = line.photo { viewing = ref } }
                .onLongPressGesture(minimumDuration: 0.35) {
                    Haptics.tap()
                    held = line.id
                }
                .popover(isPresented: Binding(get: { held == line.id }, set: { if !$0 { held = nil } })) {
                    options(line, name: name).presentationCompactAdaptation(.popover)
                }
                if !emoji.isEmpty {
                    Text(emoji.joined(separator: " "))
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
            .accessibilityAction(named: "Options") { held = line.id }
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
        let said = [line.photo == nil ? nil : "a photo", line.text.isEmpty ? nil : line.text].compactMap { $0 }.joined(separator: ", ")
        var out = "\(line.mine ? "You" : name): \(said), \(line.sentAt.formatted(date: .omitted, time: .shortened))"
        if let theirs = line.theirReaction { out += ", \(name) reacted \(theirs)" }
        if !line.reactions.isEmpty { out += ", reactions \(line.reactions.joined(separator: " "))" }
        if let mine = line.myReaction { out += ", you reacted \(mine)" }
        return out
    }

    /// Mine can be changed for fifteen minutes, or until a scheduled one goes.
    private func canEdit(_ line: ThreadLine) -> Bool {
        line.mine && line.server && !line.sending && line.failed == nil && !line.unreadable && (line.goesAt != nil || line.sentAt.timeIntervalSinceNow > -15 * 60)
    }

    private func options(_ line: ThreadLine, name: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if social.canReact(to: line, in: chat) {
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
                Divider()
            } else if !line.server {
                Text("\(name)'s version of Steady doesn't show reactions yet.")
                    .font(.footnote).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
            }
            if !line.unreadable, !line.text.isEmpty {
                option("Copy", "doc.on.doc") { UIPasteboard.general.string = line.text }
            }
            if canEdit(line) {
                option("Edit", "pencil") { editing = line; text = line.text; photo = nil; focused = true }
                if line.goesAt != nil { option("Change the time", "clock") { editing = line; text = line.text; scheduling = true } }
            }
            if line.mine, line.server, !line.sending, line.failed == nil {
                option(line.goesAt == nil ? "Unsend" : "Cancel message", "arrow.uturn.backward") { unsending = line }
            }
        }
        .padding(14)
        .frame(maxWidth: 320)
    }
    private func option(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button { held = nil; run() } label: { Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading) }
            .accessibilityIdentifier("option.\(title)")
    }

    private func react(_ emoji: String, to line: ThreadLine) {
        held = nil
        Haptics.tap()
        Task {
            if let failed = await social.react(MessageReaction.after(line.myReaction, tapping: emoji), to: line, in: chat) { problem = failed }
        }
    }
    private func act(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { problem = SocialService.describe(error) } }
    }

    @ViewBuilder
    private func privacy(_ lines: [ThreadLine], _ name: String) -> some View {
        if onServer {
            let old = lines.contains { !$0.sealed }
            note("End-to-end encrypted. Only \(chat.group == nil ? "you and \(name)" : "people in this group") can read these messages." + (old ? " Some older ones from iCloud weren't." : ""), locked: true)
        } else if let friend {
            let state = ThreadPrivacy.of(lines, friend: friend.status)
            note(state.words(name), locked: state != .plain)
        }
    }
    private func note(_ words: String, locked: Bool) -> some View {
        Label(words, systemImage: locked ? "lock.fill" : "lock.open")
            .font(.caption).foregroundStyle(Theme.textDim)
            .multilineTextAlignment(.center)
            .padding(.top, 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
            .accessibilityIdentifier("conversation.privacy")
    }

    private func composer(_ name: String, answering: Bool) -> some View {
        VStack(spacing: 8) {
            if editing != nil, !scheduling {
                HStack {
                    Label("Editing", systemImage: "pencil").font(.caption).foregroundStyle(Theme.textDim)
                    Spacer()
                    Button("Cancel") { editing = nil; text = "" }.font(.caption)
                }
                .padding(.horizontal)
            }
            if let photo {
                HStack {
                    Image(uiImage: photo).resizable().scaledToFill().frame(width: 72, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel("Photo to send")
                    Button { self.photo = nil } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel("Remove photo")
                    Spacer()
                }
                .padding(.horizontal)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if onServer, editing == nil {
                    PhotosPicker(selection: $picked, matching: .images) { Image(systemName: "photo").font(.title3).frame(width: 32, height: 36) }
                        .accessibilityLabel("Add a photo").accessibilityIdentifier("conversation.photo")
                }
                TextField("Message \(name)", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface2))
                    .onChange(of: text) { _, new in
                        let limit = onServer ? Self.most : Self.limit
                        if new.count > limit { text = String(new.prefix(limit)) }
                        if onServer, !new.isEmpty, editing == nil { server.iAmTyping(in: chat) }
                    }
                    .accessibilityIdentifier("conversation.text")
                if onServer, editing == nil, canSend {
                    Button { scheduling = true } label: { Image(systemName: "clock").font(.title3).frame(width: 32, height: 36) }
                        .accessibilityLabel("Send later").accessibilityIdentifier("conversation.later")
                }
                Button { send(answering: answering) } label: {
                    Image(systemName: editing == nil ? "arrow.up.circle.fill" : "checkmark.circle.fill").font(.system(size: 34))
                        .foregroundStyle(canSend ? Theme.accent : Theme.textDim.opacity(0.5))
                }
                .disabled(!canSend)
                .accessibilityLabel(editing == nil ? "Send" : "Save")
                .accessibilityIdentifier("conversation.send")
            }
            .padding(.horizontal)
            if !onServer, text.count > Self.limit - 30 {
                Text("\(text.count) of \(Self.limit)").font(.caption2).foregroundStyle(Theme.textDim).monospacedDigit()
            }
        }
        .padding(.vertical, 10)
        .background(.bar)
        .keepsKeyboard()
    }

    private func send(answering: Bool, at: Date? = nil) {
        let words = trimmed
        if let line = editing {
            guard let item = server.messages(in: chat).first(where: { $0.id == line.id }) else { editing = nil; return }
            editing = nil
            text = ""
            return act { try await server.edit(item, text: words, at: at ?? line.goesAt) }
        }
        text = ""
        if onServer {
            let picture = photo
            photo = nil
            problem = social.write(words, to: chat, answering: answering, photo: picture, at: at)
            if problem == nil { Haptics.success() } else { text = words }
            return
        }
        guard let person = chat.person else { return }
        sending = true
        Task {
            problem = await social.send(.cheer, text: words, to: person, topic: answering ? .reply : nil)
            sending = false
            // Not sent: give the words back, unless they've started on others.
            if problem != nil { if text.isEmpty { text = words } } else { Haptics.success() }
        }
    }

    static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInYesterday(date) { return "Yesterday" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

/// Who's writing, gone a few seconds after they stop.
private struct TypingLine: View {
    let chat: Chat
    private var server: FriendServer { SocialService.shared.server }

    var body: some View {
        if server.typing.contains(where: { $0.key.hasSuffix("|\(chat.key)") }) {
            TimelineView(.periodic(from: .now, by: 1)) { time in
                let who = server.typing(in: chat, now: time.date)
                if !who.isEmpty {
                    Text(who.count == 1 ? "\(server.name(of: who[0])) is typing…" : "\(who.count) people are typing…")
                        .font(.caption).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// When a message should go: a new one, or one that's waiting.
private struct SendLaterView: View {
    let line: ThreadLine?
    let onPick: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()

    var body: some View {
        PanelForm {
            Section {
                DatePicker("When", selection: $date, in: Date().addingTimeInterval(60)...Date().addingTimeInterval(86400 * 60))
            } footer: {
                Text("It goes at that time even if your phone is off. You can change or stop it until then.")
            }
        }
        .themedForm()
        .navigationTitle(line == nil ? "Send Later" : "Change the Time")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(line == nil ? "Schedule" : "Save") { onPick(date); dismiss() }.accessibilityIdentifier("later.done")
            }
        }
        .onAppear { date = line?.goesAt ?? Calendar.current.nextDate(after: Date().addingTimeInterval(300), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600) }
    }
}

/// A photo from the server, opened on this phone.
struct SealedPhoto: View {
    let ref: PhotoRef
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else {
                Rectangle().fill(Theme.surface2)
                    .aspectRatio(CGFloat(max(1, ref.width)) / CGFloat(max(1, ref.height)), contentMode: .fit)
                    .overlay { if failed { Label("Couldn't load", systemImage: "photo").font(.caption).foregroundStyle(Theme.textDim) } else { ProgressView() } }
            }
        }
        .task(id: ref.id) {
            guard image == nil else { return }
            image = await SocialService.shared.server.photo(ref).flatMap(UIImage.init)
            failed = image == nil
        }
    }
}
extension PhotoRef: Identifiable {}

struct GroupFace: View {
    var size: CGFloat = 42
    var body: some View {
        Image(systemName: "person.3.fill").font(.system(size: size * 0.34)).foregroundStyle(Theme.onAccent)
            .frame(width: size, height: size).background(Circle().fill(Theme.gradient)).accessibilityHidden(true)
    }
}

extension ThreadLine {
    /// Something the app said for you, about a workout or a challenge.
    var isNote: Bool { kind == .challenge || [.workout, .session, .coach, .post].contains(topic) }
    var icon: String {
        CheerMessage(id: id, fromID: "", fromName: "", kind: kind, text: text, sentAt: sentAt).icon
    }
}
