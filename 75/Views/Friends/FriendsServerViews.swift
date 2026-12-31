import CoreImage.CIFilterBuiltins
import SwiftUI

// Inviting, groups, my phones, blocking and reporting, and news from Steady.

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

// MARK: - Codes

struct QRCode: View {
    let text: String
    let label: String

    private static func image(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let out = filter.outputImage, let drawn = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: drawn)
    }

    var body: some View {
        if let image = Self.image(text) {
            Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                .frame(width: 220, height: 220).padding(12)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white))
                .frame(maxWidth: .infinity)
                .accessibilityLabel(label)
        }
    }
}

/// Reads an invite, or the code of a phone being added.
struct FriendScanView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pairing: String?
    @State private var wrong = false
    @State private var problem: String?
    @State private var round = 0

    var body: some View {
        BarcodeScannerView(forFriends: true) { text in
            if let link = InviteLink.parse(text) {
                dismiss()
                Task { await SocialService.shared.accept(link) }
            } else if FriendServer.isPairing(text) { pairing = text } else { wrong = true }
        }
        .id(round)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle("Scan a Code")
        .navigationBarTitleDisplayMode(.inline)
        .alert("That isn't a Steady code", isPresented: $wrong) { Button("OK") { round += 1 } } message: {
            Text("Scan a friend's invite, or the code on another phone of yours.")
        }
        .confirmationDialog("Add this phone?", isPresented: Binding(get: { pairing != nil }, set: { if !$0 { pairing = nil; round += 1 } }), titleVisibility: .visible, presenting: pairing) { code in
            Button("Add it") {
                Task {
                    do {
                        try await SocialService.shared.server.giveKeys(to: code)
                        SocialService.shared.inviteResult = "Added. It'll finish on that phone."
                        dismiss()
                    } catch { problem = SocialService.describe(error) }
                }
            }
        } message: { _ in Text("Only do this for a phone that's yours. It gets everything you have in Friends and can read and write as you.") }
        .friendProblem($problem)
    }
}

// MARK: - Inviting

struct InviteView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var link: URL?
    @State private var working = false
    @State private var problem: String?
    @State private var pasted = ""
    private var social: SocialService { .shared }

    var body: some View {
        PanelForm {
            Section {
                if let link {
                    QRCode(text: link.absoluteString, label: "Invite code").listRowBackground(Color.clear)
                    ShareLink(item: link, subject: Text("Be my Steady friend"), message: Text(FriendStrip.invite)) { Label("Share the link", systemImage: "square.and.arrow.up") }
                        .accessibilityIdentifier("invite.share")
                } else {
                    Button { make() } label: { HStack { Text("Make an invite"); Spacer(); if working { ProgressView() } } }
                        .disabled(working).accessibilityIdentifier("invite.make")
                }
            } header: { Text("Invite a friend") } footer: {
                Text("\(link == nil ? "" : "They can scan this, or open the link on their phone. ")It works once, for one person, for a week, on iPhone or Android. Send it only to the person it's for.")
            }
            Section("Got one from a friend?") {
                NavigationLink { FriendScanView() } label: { Label("Scan their code", systemImage: "qrcode.viewfinder") }
                TextField("Or paste their link", text: $pasted).textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("invite.paste")
                if !pasted.isEmpty {
                    Button("Add them") {
                        guard let link = InviteLink.parse(pasted) else { return problem = "That isn't a Steady invite. Copy the whole link." }
                        working = true
                        Task { await social.accept(link); working = false; dismiss() }
                    }
                    .disabled(working).accessibilityIdentifier("invite.accept")
                }
            }
            if let old = social.shareURL, !social.onlyInCloud.isEmpty {
                Section {
                    ShareLink(item: old, subject: Text("Be my Steady friend"), message: Text(FriendStrip.invite)) { Label("Share an iCloud invite", systemImage: "icloud") }
                } footer: { Text("Only for a friend whose iPhone can't get this version of Steady yet.") }
            }
        }
        .themedForm()
        .navigationTitle("Invite")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .friendProblem($problem)
    }

    private func make() {
        working = true
        Task {
            switch await social.invite() {
            case .success(let url): link = url
            case .failure(let why): problem = why.reason
            }
            working = false
        }
    }
}

// MARK: - Groups

/// A new group, or a new name and more people for one.
struct GroupEditView: View {
    let group: String?
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var chosen: Set<String> = []
    @State private var working = false
    @State private var problem: String?
    private var social: SocialService { .shared }
    private var server: FriendServer { social.server }
    private var members: [String] { group.flatMap(server.group)?.members ?? [] }
    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let friends = social.friends.filter { server.isFriend($0.id) && !members.contains($0.id) }
        PanelForm {
            Section { TextField("Group name", text: $name).accessibilityIdentifier("group.name").onChange(of: name) { _, new in if new.count > 40 { name = String(new.prefix(40)) } } }
            if !friends.isEmpty {
                Section {
                    ForEach(friends) { friend in
                        Button { if chosen.remove(friend.id) == nil { chosen.insert(friend.id) } } label: {
                            HStack(spacing: 12) {
                                FriendAvatar(name: friend.status.name, photo: friend.photo, size: 36)
                                Text(friend.status.name)
                                Spacer()
                                Image(systemName: chosen.contains(friend.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(chosen.contains(friend.id) ? Theme.accent : Theme.textDim)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(chosen.contains(friend.id) ? .isSelected : [])
                        .accessibilityIdentifier("group.\(friend.status.name)")
                    }
                } header: { Text(group == nil ? "Who's in it" : "Add people") } footer: {
                    Text("Up to 20 people. They don't all have to be friends with each other: everyone in the group sees each other's name and photo, and nothing else of anyone's. New people see only what's written after they join." + (social.onlyInCloud.isEmpty ? "" : " Friends who haven't updated Steady can't be in one yet."))
                }
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle(group == nil ? "New Group" : "Edit Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(group == nil ? "Make" : "Save") { save() }
                    .disabled(trimmed.isEmpty || working || (group == nil && chosen.isEmpty) || max(1, members.count) + chosen.count > 20)
                    .accessibilityIdentifier("group.save")
            }
        }
        .friendProblem($problem)
        .onAppear { if let group { name = server.groupName(group) ?? "" } }
    }

    private func save() {
        working = true
        Task {
            do {
                if let group { try await server.changeGroup(group, name: trimmed, adding: Array(chosen)) } else { _ = try await server.makeGroup(trimmed, Array(chosen)) }
                dismiss()
            } catch { problem = SocialService.describe(error) }
            working = false
        }
    }
}

struct GroupInfoView: View {
    let id: String
    let onLeft: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false
    @State private var leaving = false
    @State private var removing: String?
    @State private var problem: String?
    private var social: SocialService { .shared }
    private var server: FriendServer { social.server }

    var body: some View {
        let group = server.group(id), me = server.state.me, isMine = group?.creator == me
        PanelForm {
            Section { Button { editing = true } label: { Label("Change the name or add people", systemImage: "pencil") }.accessibilityIdentifier("group.edit") }
            Section("\(group?.members.count ?? 0) people") {
                ForEach(group?.members ?? [], id: \.self) { person in
                    HStack(spacing: 12) {
                        PersonFace(id: person, size: 36)
                        Text(person == me ? "You" : server.name(of: person))
                        Spacer()
                        if isMine, person != me { Button("Remove", role: .destructive) { removing = person }.font(.footnote).buttonStyle(.borderless) }
                    }
                }
            }
            Section { Toggle("Mute", isOn: Binding(get: { server.isMuted(.inGroup(id)) }, set: { on in act { try await server.mute(.inGroup(id), on) } })) }
            Section { Button("Leave group", role: .destructive) { leaving = true }.accessibilityIdentifier("group.leave") }
        }
        .themedForm()
        .navigationTitle(server.groupName(id) ?? "Group")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .sheet(isPresented: $editing) { NavigationStack { GroupEditView(group: id) }.themedRoot() }
        .confirmationDialog("Leave this group?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { act { try await server.leaveGroup(id); dismiss(); onLeft() } }
        } message: { Text("Its messages go from this phone. Someone in it can add you again.") }
        .confirmationDialog("Remove \(removing.map(server.name) ?? "them")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { person in
            Button("Remove", role: .destructive) { act { try await server.leaveGroup(id, person) } }
        }
        .friendProblem($problem)
    }
    private func act(_ work: @escaping () async throws -> Void) { Task { do { try await work() } catch { problem = SocialService.describe(error) } } }
}

/// Anyone's face, friend or not.
struct PersonFace: View {
    let id: String
    var size: CGFloat = 40
    @State private var photo: Data?
    private var server: FriendServer { SocialService.shared.server }

    var body: some View {
        let ref = server.avatar(of: id)
        FriendAvatar(name: server.name(of: id), photo: photo, size: size)
            .task(id: ref) { photo = nil; if let ref { photo = await server.photo(ref) } }
    }
}

// MARK: - My phones

struct FriendPhonesView: View {
    @State private var removing: FriendDevice?
    @State private var problem: String?
    @AppStorage(SocialService.Keys.sharesHere) private var sharesHere = true
    private var server: FriendServer { SocialService.shared.server }

    private static func name(_ d: FriendDevice) -> String { d.platform == "ios" ? "iPhone" : "Android phone" }

    var body: some View {
        PanelForm {
            Section {
                ForEach(server.state.lists.me?.devices ?? []) { d in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(Self.name(d) + (d.this == true ? " (this one)" : ""))
                            Text("Added \((Date(iso: d.added) ?? Date()).formatted(date: .abbreviated, time: .omitted)), last used \((Date(iso: d.seen) ?? Date()).formatted(.relative(presentation: .named)))")
                                .font(.caption).foregroundStyle(Theme.textDim)
                        }
                        Spacer()
                        if d.this != true { Button("Turn off", role: .destructive) { removing = d }.font(.footnote).buttonStyle(.borderless) }
                    }
                }
            }
            Section {
                NavigationLink { FriendScanView() } label: { Label("Scan its code", systemImage: "qrcode.viewfinder") }
            } header: { Text("Add another phone") } footer: { Text("On that phone, open Friends and choose Add this phone. Then scan the code it shows.") }
            Section { Toggle("Share goals from this phone", isOn: $sharesHere) } footer: { Text("Leave this on for one phone only: the one you log on.") }
        }
        .themedForm()
        .navigationTitle("Your Phones")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Turn off Friends on that \(removing.map(Self.name) ?? "phone")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { d in
            Button("Turn off", role: .destructive) { Task { do { try await server.removeDevice(d.id) } catch { problem = SocialService.describe(error) } } }
        } message: { _ in Text("Do this if it's lost or sold. It can't read anything new, and your keys are replaced. What's already on it stays there.") }
        .friendProblem($problem)
    }
}

/// On a phone that's joining one that already has Friends.
struct AddThisPhoneView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pairing: FriendServer.Pairing?
    @State private var also = true
    private var social: SocialService { .shared }

    var body: some View {
        PanelForm {
            Section {
                if let pairing { QRCode(text: pairing.link, label: "Code for adding this phone").listRowBackground(Color.clear) }
            } footer: { Text("On the phone that has Friends, open Friends, settings, Your phones, and scan this. Keep this screen open until it's done. The code works for ten minutes.") }
            Section {
                Picker("How you'll use this phone", selection: $also) {
                    Text("As well as the other one").tag(true)
                    Text("Instead of the other one").tag(false)
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("How you'll use this phone") } footer: { Text(also ? "Your goals keep coming from the other phone." : "Your goals come from what you log here.") }
        }
        .themedForm()
        .navigationTitle("Add This Phone")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let code = social.server.startPairing()
            pairing = code
            while (try? await Task.sleep(for: .seconds(3))) != nil {
                guard (try? await social.server.takeKeys(code)) == true else { continue }
                UserDefaults.standard.set(!also, forKey: SocialService.Keys.sharesHere)
                await social.joinedOtherPhone()
                social.inviteResult = "Friends is on this phone now."
                return dismiss()
            }
        }
    }
}

// MARK: - Blocking and reporting

/// Tells whoever runs Steady about someone. The words are the person's own,
/// since nobody else can read what was sent.
struct ReportView: View {
    let person: String
    var post: FeedPost?
    var onSent: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var reason = "Harassment"
    @State private var details = ""
    @State private var includes = true
    @State private var alsoBlock = false
    @State private var working = false
    @State private var problem: String?
    private var social: SocialService { .shared }

    private var recent: String {
        if let post { return "Post: \(post.text)" }
        return social.server.messages(in: .with(person)).filter { $0.owner == person }.suffix(10)
            .map { "\($0.at.iso) \(social.server.body(of: $0)?.shown ?? "(couldn't be opened)")" }.joined(separator: "\n")
    }

    var body: some View {
        let name = social.server.name(of: person)
        PanelForm {
            Section {
                Picker("What's wrong", selection: $reason) { ForEach(["Harassment", "Sexual content", "Spam", "Something else"], id: \.self) { Text($0) } }
                TextField("What happened", text: $details, axis: .vertical).lineLimit(3...8).accessibilityIdentifier("report.details")
            }
            Section {
                if !recent.isEmpty { Toggle(post == nil ? "Include their last messages to me" : "Include the post", isOn: $includes) }
                Toggle("Block \(name) too", isOn: $alsoBlock)
            } footer: { Text("Messages are encrypted, so whoever looks at this can only read what you include. \(name) isn't told.") }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("Report \(name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Send") { send() }.disabled(working).accessibilityIdentifier("report.send") }
        }
        .friendProblem($problem)
    }

    private func send() {
        working = true
        Task {
            do {
                try await social.server.report(person, reason: reason, content: [details, includes ? recent : ""].filter { !$0.isEmpty }.joined(separator: "\n\n").nonEmpty ?? "Nothing added")
                if alsoBlock { problem = await social.block(person) }
                if problem == nil { social.inviteResult = "Thanks. It's been sent."; onSent(); dismiss() }
            } catch { problem = SocialService.describe(error) }
            working = false
        }
    }
}

// MARK: - News and feedback

struct NewsView: View {
    @State private var news: [Announcement]?
    @State private var mine: [FeedbackLine] = []
    @State private var text = ""
    @State private var working = false
    @State private var problem: String?
    private var server: FriendServer { SocialService.shared.server }

    var body: some View {
        PanelForm {
            Section("From Steady") {
                if let news {
                    if news.isEmpty { Text("No news yet.").foregroundStyle(Theme.textDim) }
                    ForEach(news) { n in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(n.title).font(.headline)
                            Text(n.body).font(.subheadline)
                            Text((Date(iso: n.at) ?? Date()).formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.textDim)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } else { ProgressView() }
            }
            Section {
                TextField("Something broken, missing, or good?", text: $text, axis: .vertical).lineLimit(2...8).accessibilityIdentifier("feedback.text")
                Button("Send") { send() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || working).accessibilityIdentifier("feedback.send")
            } header: { Text("Tell the developer") } footer: { Text("This isn't end-to-end encrypted, so it can be read and answered. Answers come here.") }
            if !mine.isEmpty {
                Section {
                    ForEach(mine) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(line.answer ? "Steady" : "You"): \(line.text)").font(.subheadline)
                            Text((Date(iso: line.at) ?? Date()).formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Theme.textDim)
                        }
                    }
                }
            }
        }
        .themedForm()
        .keyboardDoneButton()
        .navigationTitle("News and Feedback")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .friendProblem($problem)
    }

    private func load() async {
        do {
            let all = try await server.announcements()
            news = all
            mine = try await server.feedback()
            SocialService.shared.sawNews(all.first)
        } catch { news = news ?? []; problem = SocialService.describe(error) }
    }
    private func send() {
        working = true
        Task {
            do {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                try await server.giveFeedback(text.trimmingCharacters(in: .whitespacesAndNewlines), app: "iPhone \(version)")
                text = ""
                Haptics.success()
                await load()
            } catch { problem = SocialService.describe(error) }
            working = false
        }
    }
}
