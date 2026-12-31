import CryptoKit
import Foundation
import Observation

/// A conversation: with one friend, or a group.
struct Chat: Codable, Hashable {
    var person: String?
    var group: String?
    static func with(_ person: String) -> Chat { Chat(person: person) }
    static func inGroup(_ group: String) -> Chat { Chat(group: group) }
    var key: String { group ?? person ?? "" }
}

/// A message or a record, opened. `content` is nil while it can't be.
struct FriendItem: Codable, Equatable, Identifiable {
    var id: String
    var kind: String
    var owner: String
    var name: String?
    var to: String?
    var group: String?
    var category: String?
    var at: Date
    var edited: Date?
    var expires: Date?
    var scheduled = false
    var content: Data?
    var box: Data?
    var wrap: Data?
    var why: SealProblem.RawValue?
    /// Who a message of mine was sealed for.
    var people: [String]?

    var isMessage: Bool { kind == "message" }
    func read<T: Decodable>(_ type: T.Type) -> T? { content.flatMap { try? JSONDecoder().decode(type, from: $0) } }
    var body: MessageBody? { read(MessageBody.self) }
}

/// A message on its way. It stays until the server has it.
struct Outgoing: Codable, Equatable, Identifiable {
    var id: String
    var to: String?
    var group: String?
    var category: String
    var content: Data
    var photo: PhotoRef?
    var at: Date?
    var made: Date
    var uploaded = false
    /// Why it won't go, in words.
    var failed: String?
    var chat: Chat { Chat(person: to, group: group) }
}

/// Something I keep for others: what it says, and what was last sent.
struct MyRecord: Codable, Equatable {
    var content: Data
    var photo: PhotoRef?
    var uploaded = false
    /// What was sent and who it was sealed for, so either changing sends it again.
    var sent: String?
    var gone = false
}

struct StatusRecord: Codable, Equatable { var status: FriendStatus; var cloudID: String? }
struct AvatarRecord: Codable, Equatable { var photo: PhotoRef }
struct PostRecord: Codable, Equatable { var post: FeedPost; var photo: PhotoRef? }
struct ReactionRecord: Codable, Equatable { var on: String; var emoji: String }
struct ProfileRecord: Codable, Equatable { var name: String; var photo: PhotoRef? }
struct OwnRecord: Codable, Equatable {
    struct Invite: Codable, Equatable { var link: String; var expires: Date }
    var invites: [Invite]
}

/// Friends through Steady's server: keys, what's been sent and received, and
/// keeping up. `SocialService` puts it together with what's still in iCloud.
///
/// Everything here works offline and is sent when it can be; `refresh` does
/// the network's side of all of it, and can be run at any time.
@MainActor @Observable
final class FriendServer {
    struct State: Codable, Equatable {
        var me: String?
        var seq: Int64 = 0
        var lists = FriendLists()
        var items: [String: FriendItem] = [:]
        var outbox: [Outgoing] = []
        var mine: [String: MyRecord] = [:]
        /// Everyone's keys, as checked.
        var pins: [String: [PublicKeys]] = [:]
        var checked: Set<String> = []
        var refused: Set<String> = []
        /// Whose invite I took, and the fingerprint it promised.
        var expecting: [String: String] = [:]
        var names: [String: String] = [:]
        /// Turned off from another device.
        var removed = false
        var name = ""
        var deviceWanted: Data?
        var deviceSent: Data?
        var on: Bool { me != nil && !removed }
    }
    /// What came in that this phone hadn't seen.
    struct Fresh { var items: [FriendItem] = []; var newFriends: [String] = [] }

    private(set) var state = State()
    /// Something the person should know, until they've read it.
    var notice: String?
    private(set) var connected = false
    /// Who's typing, by person and conversation, and when they last were.
    private(set) var typing: [String: Date] = [:]
    /// Runs after anything in `state` changes.
    @ObservationIgnored var changed: () -> Void = {}

    @ObservationIgnored private let wire: FriendWire
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let keys: Keys
    @ObservationIgnored private var secrets: FriendSecrets?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var readsToSend: [Chat: Date] = [:]
    @ObservationIgnored private var records: [String: [String: FriendItem]] = [:]
    @ObservationIgnored private var chats: [Chat: [FriendItem]] = [:]
    @ObservationIgnored private var bodies: [String: (content: Data, body: MessageBody)] = [:]

    /// Where the keys are kept: the Keychain, or a test's own place.
    struct Keys {
        var read: () throws -> FriendSecrets?
        var write: (FriendSecrets?) throws -> Void
        /// Someone's keys that another iPhone of theirs put in iCloud Keychain.
        var synced: () throws -> PersonKeys?
        var writeSynced: (PersonKeys?) throws -> Void

        static let keychain = Keys(
            read: { try FriendKeychain.secrets() },
            write: { try FriendKeychain.write($0.map { try JSONEncoder().encode($0) }, FriendKeychain.device) },
            synced: { try FriendKeychain.read(FriendKeychain.person, synced: true).flatMap { try? JSONDecoder().decode(PersonKeys.self, from: $0) } },
            writeSynced: { try FriendKeychain.write($0.map { try JSONEncoder().encode($0) }, FriendKeychain.person, synced: true) })
    }

    var origin: String { wire.origin }

    init(origin: String, folder: URL, keys: Keys = .keychain) {
        wire = FriendWire(origin: origin)
        self.folder = folder
        self.keys = keys
    }

    // MARK: Keeping

    private var file: URL { folder.appendingPathComponent("friends.json") }
    private var photos: URL { folder.appendingPathComponent("photos") }

    /// Before anything reads `state`. False when the phone hasn't been
    /// unlocked since it started, and the keys can't be read yet.
    @discardableResult
    func load() -> Bool {
        if loaded { return true }
        do { secrets = try keys.read() } catch { return false }
        loaded = true
        try? FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        guard secrets != nil, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(State.self, from: data) else { return true }
        state = saved
        sortRecords()
        // A newer Steady may read what the last one couldn't.
        openAgain()
        expire()
        return true
    }

    private func sortRecords() {
        records = [:]
        chats = [:]
        for item in state.items.values {
            if let name = item.name { records[item.owner, default: [:]][name] = item }
            if item.isMessage, item.category != "update" {
                let chat = item.group.map(Chat.inGroup) ?? .with(item.owner == state.me ? item.to ?? "" : item.owner)
                chats[chat, default: []].append(item)
            }
        }
        chats = chats.mapValues { $0.sorted { ($0.at, $0.id) < ($1.at, $1.id) } }
        bodies = bodies.filter { state.items[$0.key] != nil }
    }

    /// What a message says. Kept, since lists ask again on every redraw.
    func body(of item: FriendItem) -> MessageBody? {
        guard let content = item.content else { return nil }
        if let kept = bodies[item.id], kept.content == content { return kept.body }
        guard let body = item.body else { return nil }
        bodies[item.id] = (content, body)
        return body
    }

    private func change(_ edit: (inout State) -> Void) {
        var after = state
        edit(&after)
        guard after != state else { return }
        let items = after.items != state.items
        state = after
        if items { sortRecords() }
        save()
        changed()
    }

    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var writing: Task<Void, Never>?
    /// Off the main thread, one at a time, and always ending on the newest.
    private func save() {
        dirty = true
        guard writing == nil else { return }
        writing = Task {
            while dirty {
                dirty = false
                let state = state, file = file
                await Task.detached(priority: .utility) {
                    try? JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }.value
            }
            writing = nil
        }
    }
    /// Everything on disk, for when iOS is about to stop the app, and tests.
    func saved() async { await writing?.value }

    private func keep(_ new: FriendSecrets?) throws { try keys.write(new); secrets = new }
    private func forget() {
        hangUp()
        records = [:]
        chats = [:]
        bodies = [:]
        readsToSend = [:]
        state = State()
        try? FileManager.default.removeItem(at: photos)
        try? FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        FriendsHandoff.clear()
        save()
        changed()
    }
    private func device() throws -> SignKey { guard let secrets else { throw ServerProblem.off }; return try secrets.deviceKey }

    @ObservationIgnored private var last: Task<Void, Never>?
    /// One at a time, and not stopped by whoever asked going away.
    private func alone<T>(_ work: @escaping @MainActor () async throws -> T) async throws -> T {
        let before = last
        let task = Task { @MainActor in
            await before?.value
            return try await work()
        }
        last = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: Reading

    func record<T: Decodable>(_ owner: String, _ name: String, _ type: T.Type) -> T? {
        if owner == state.me { return state.mine[name].flatMap { $0.gone ? nil : try? JSONDecoder().decode(type, from: $0.content) } }
        return records[owner]?[name]?.read(type)
    }
    /// iCloud IDs that friends' records may still name people by, and whose
    /// they are here.
    @ObservationIgnored var others: [String: String] = [:]
    /// Everyone's records whose name starts with `prefix`, mine included.
    func records<T: Decodable>(_ prefix: String, _ type: T.Type) -> [(owner: String, value: T)] {
        guard let me = state.me else { return [] }
        let own = state.mine.filter { $0.key.hasPrefix(prefix) && !$0.value.gone }.compactMap { try? JSONDecoder().decode(type, from: $0.value.content) }
        return own.map { (me, $0) } + records.filter { $0.key != me }.flatMap { owner, all in
            all.filter { $0.key.hasPrefix(prefix) }.compactMap { $0.value.content }.compactMap { data in
                (try? JSONDecoder().decode(type, from: SocialService.swap(data, others))).map { (owner, $0) }
            }
        }
    }
    var friendIDs: [String] { state.lists.friends.map(\.id).filter { !state.refused.contains($0) } }
    func isFriend(_ id: String) -> Bool { state.lists.friends.contains { $0.id == id } && !state.refused.contains(id) }
    func status(of person: String) -> FriendStatus? { record(person, "status", StatusRecord.self)?.status }
    func name(of person: String) -> String { status(of: person)?.name ?? state.names[person] ?? "Someone" }
    func group(_ id: String) -> FriendLists.Group? { state.lists.groups.first { $0.id == id } }

    func messages(in chat: Chat) -> [FriendItem] { chats[chat] ?? [] }
    /// Every conversation with something in it.
    var chatsWithMessages: [Chat] { Array(chats.keys) }
    /// How far someone has read. Mine when `by` is nil.
    func readUpTo(_ chat: Chat, by person: String? = nil) -> Date {
        let who = person ?? state.me
        let with = person == nil ? chat.person : state.me
        return state.lists.reads.first { $0.person == who && (chat.group != nil ? $0.group == chat.group : $0.group == nil && $0.with == with) }
            .flatMap { Date(iso: $0.at) } ?? .distantPast
    }
    func unread(in chat: Chat) -> Int {
        let mark = readUpTo(chat)
        return messages(in: chat).filter { $0.owner != state.me && $0.at > mark }.count
    }

    // MARK: On and off

    /// Keys another iPhone of mine left in iCloud Keychain, or that this one
    /// had before Steady was deleted.
    var hasKeys: Bool { load() && (secrets != nil || ((try? keys.synced()) ?? nil) != nil) }

    /// Makes this phone's keys, or uses the ones it has, and signs up. Safe
    /// to repeat.
    func turnOn() async throws {
        try await alone { [self] in
            guard load() else { throw ServerProblem(status: 0, code: "locked", words: "Unlock your phone and try again.") }
            var s = secrets ?? .new()
            if secrets == nil, let mine = try keys.synced() { s.person = mine.person; s.sign = mine.sign; s.boxes = mine.boxes }
            try await signUp(s)
        }
    }
    private func signUp(_ s: FriendSecrets, sync: Bool = true) async throws {
        struct Reply: Decodable { var person: String }
        let device = try s.deviceKey, sign = try s.signing, deviceBox = try s.deviceBoxKey.publicKey.rawRepresentation
        guard let box = s.boxKeys.last else { throw ServerProblem.off }
        let sig = try sign.signature(for: Data(Seal.deviceText(s.deviceID, box: deviceBox).utf8))
        do {
            let reply = try await wire.ask(Reply.self, "POST", "/v1/people", device, [
                "sign": sign.publicKey.rawRepresentation.b64, "box": box.publicKey.rawRepresentation.b64, "sig": sig.b64,
                "device": ["sign": device.publicKey.rawRepresentation.b64, "box": deviceBox.b64, "platform": "ios"]])
            var s = s
            s.person = reply.person
            try keep(s)
            if sync { try? keys.writeSynced(PersonKeys(person: s.person, sign: s.sign, boxes: s.boxes)) }
            change { $0.me = s.person; $0.removed = false; $0.deviceSent = nil }
        } catch let problem as ServerProblem where problem.code == "key_replaced" {
            // Another device of mine turned this one off, so these keys are finished.
            forget()
            try? keep(nil)
            try? keys.writeSynced(nil)
            throw problem
        }
    }

    /// Friends off on every device of mine, and everything the server had gone.
    func turnOff() async throws {
        try await alone { [self] in
            do { try await wire.ask("DELETE", "/v1/me", device()) } catch let p as ServerProblem where p.code == "unknown_device" {}
            forget()
            try? keep(nil)
            try? keys.writeSynced(nil)
        }
    }
    /// This phone only. The others, and what's on the server, stay.
    func leave() async throws { try await alone { [self] in forget(); try? keep(nil) } }

    // MARK: Another device of mine

    /// What a new phone shows as a code, for the one that already has Friends
    /// to scan.
    struct Pairing { var link: String; fileprivate var code: Data; fileprivate var secrets: FriendSecrets; fileprivate var box: BoxKey }
    func startPairing() -> Pairing {
        let code = Data.random(16), box = BoxKey(), secrets = FriendSecrets.new()
        return Pairing(link: "\(origin)/pair#c=\(code.b64url)&d=\(secrets.deviceID)&b=\(box.publicKey.rawRepresentation.b64url)", code: code, secrets: secrets, box: box)
    }
    static func isPairing(_ link: String) -> Bool { link.contains("/pair#c=") }

    /// On the phone that has Friends: hand its keys to the one whose code this is.
    func giveKeys(to link: String) async throws {
        guard let m = link.firstMatch(of: #/\/pair#c=([\w-]{22})&d=([\w-]{22})&b=([\w-]{43})/#), let code = Data(b64url: String(m.1)), let to = Data(b64url: String(m.3)) else {
            throw ServerProblem(status: 0, code: "bad_link", words: "That isn't a code for adding a phone.")
        }
        guard let s = secrets, let box = s.boxKeys.last else { throw ServerProblem.off }
        let sealed = Data(s.person.utf8) + (try Seal.keys(sign: s.signing, box: box, person: s.person, device: String(m.2), from: BoxKey(), to: to))
        try await wire.ask("PUT", "/v1/pairings/\(code.sha256.b64url)", device(), ["sealed": sealed.b64])
    }
    /// On the new phone: true once the keys have arrived and it's signed up.
    func takeKeys(_ p: Pairing) async throws -> Bool {
        try await alone { [self] in
            struct Reply: Decodable { var sealed: String }
            let sealed: Data
            do { sealed = Data(b64: try await wire.ask(Reply.self, "POST", "/v1/pairings/take", nil, ["code": p.code.b64]).sealed) ?? Data() }
            catch let problem as ServerProblem where problem.status == 404 { return false }
            guard sealed.count > 22, let person = String(data: sealed.part(0, 22), encoding: .utf8) else { throw SealProblem.broken }
            let (sign, box) = try Seal.openKeys(sealed.part(22), person: person, device: p.secrets.deviceID, mine: p.box)
            load()
            forget()
            var s = p.secrets
            s.person = person; s.sign = sign.rawRepresentation; s.boxes = [box.rawRepresentation]
            try await signUp(s)
            return true
        }
    }

    /// Turn off a device of mine, and replace the keys it had.
    func removeDevice(_ id: String) async throws {
        _ = try await refresh()
        try await alone { [self] in
            guard let s = secrets, let old = s.boxKeys.last else { return }
            let chain = state.pins[s.person] ?? [], sign = SignKey(), box = BoxKey()
            var sealed: [String: String] = [:]
            for d in state.lists.me?.devices ?? [] where d.id != id && d.id != s.deviceID {
                // Only for a device one of my own keys vouched for.
                guard let theirs = Data(b64: d.box), let sig = Data(b64: d.sig),
                      chain.contains(where: { Seal.verified(Seal.deviceText(d.id, box: theirs), sig, by: Data(b64: $0.sign)) }) else {
                    throw ServerProblem(status: 0, code: "device", words: "One of your other devices couldn't be checked. Remove that one first.")
                }
                sealed[d.id] = try Seal.keys(sign: sign, box: box, person: s.person, device: d.id, from: old, to: theirs).b64
            }
            let sig = try s.signing.signature(for: Data(Seal.rotateText(s.person, chain.count, sign: sign.publicKey.rawRepresentation, box: box.publicKey.rawRepresentation).utf8))
            try await wire.ask("POST", "/v1/devices/\(id)/remove", s.deviceKey, [
                "sign": sign.publicKey.rawRepresentation.b64, "box": box.publicKey.rawRepresentation.b64, "sig": sig.b64, "devices": sealed])
            var new = s
            new.sign = sign.rawRepresentation
            new.boxes.append(box.rawRepresentation)
            try keep(new)
            // The phone that's gone may still have iCloud Keychain, so from
            // here on the keys stay out of it.
            try? keys.writeSynced(nil)
        }
        _ = try await refresh()
    }

    // MARK: Keeping up

    @ObservationIgnored private var line: URLSessionWebSocketTask?
    @ObservationIgnored private var staying: Task<Void, Never>?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var askAgain = false
    /// Hears what's new, whoever asked for it.
    @ObservationIgnored var came: (Fresh) async -> Void = { _ in }

    /// Send and fetch soon, without waiting for it.
    func soon() {
        guard state.on else { return }
        askAgain = true
        guard asking == nil else { return }
        asking = Task {
            var wait = 5.0
            while askAgain {
                askAgain = false
                do { try await refresh(); wait = 5 }
                catch {
                    guard error is URLError || (error as? ServerProblem)?.passing == true, !Task.isCancelled, staying != nil else { break }
                    try? await Task.sleep(for: .seconds(wait))
                    wait = min(wait * 2, 300)
                    askAgain = true
                }
            }
            asking = nil
        }
    }

    /// While Steady is on screen. A phone that's connected gets no
    /// notifications, so `disconnect` when it isn't.
    func connect() {
        guard staying == nil else { return soon() }
        staying = Task {
            var wait = 1.0
            while !Task.isCancelled {
                guard state.on, let device = try? device(), let socket = try? wire.live(device) else { try? await Task.sleep(for: .seconds(1)); continue }
                line = socket
                socket.resume()
                let opened = await listen(to: socket)
                connected = false
                if line === socket { line = nil }
                if Task.isCancelled { break }
                // Also how a phone that was turned off hears about it.
                soon()
                wait = opened ? 1 : min(wait * 2, 60)
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
    func disconnect() { staying?.cancel(); staying = nil; hangUp() }
    private func hangUp() { line?.cancel(with: .normalClosure, reason: nil); line = nil; connected = false }

    /// True when it had connected.
    private func listen(to socket: URLSessionWebSocketTask) async -> Bool {
        // The first answer says it's open; after that, that it still is.
        let pings = Task {
            while !Task.isCancelled {
                let fine = await withCheckedContinuation { done in
                    var told = false
                    socket.sendPing { error in if !told { told = true; done.resume(returning: error == nil) } }
                }
                guard fine else { socket.cancel(); return }
                if !connected, line === socket { connected = true; soon() }
                try? await Task.sleep(for: .seconds(25))
            }
        }
        defer { pings.cancel(); socket.cancel() }
        while let message = try? await socket.receive() {
            if case .string(let text) = message { heard(text) }
        }
        return connected
    }
    private func heard(_ text: String) {
        struct Said: Decodable { var t: String; var from: String?; var group: String? }
        guard let said = try? JSONDecoder().decode(Said.self, from: Data(text.utf8)) else { return }
        if said.t == "sync" { soon() }
        if said.t == "typing", let from = said.from {
            typing = typing.filter { $0.value > Date().addingTimeInterval(-10) }
            typing["\(from)|\(said.group ?? from)"] = Date()
        }
    }
    /// Who's typing in a conversation right now.
    func typing(in chat: Chat, now: Date = Date()) -> [String] {
        typing.filter { $0.value > now.addingTimeInterval(-6) && $0.key.hasSuffix("|\(chat.key)") }.map { String($0.key.prefix(22)) }.sorted()
    }
    private func stoppedTyping(_ person: String) { typing = typing.filter { !$0.key.hasPrefix(person) } }
    @ObservationIgnored private var typedAt = Date.distantPast
    /// I'm typing. Call as often as you like.
    func iAmTyping(in chat: Chat) {
        guard let line, connected, typedAt < Date().addingTimeInterval(-3) else { return }
        typedAt = Date()
        let to = chat.group.map { ["t": "typing", "group": $0] } ?? ["t": "typing", "to": chat.person ?? ""]
        if let data = try? JSONEncoder().encode(to), let text = String(data: data, encoding: .utf8) { Task { try? await line.send(.string(text)) } }
    }

    /// Fetch what's new, then send what's waiting. Throws only when the
    /// network or the server failed.
    @discardableResult
    func refresh() async throws -> Fresh {
        let fresh = try await alone { [self] in
            guard load(), state.on else { return Fresh() }
            do {
                let fresh = try await pull()
                try await push()
                handOff()
                return fresh
            } catch let problem as ServerProblem where problem.code == "unknown_device" {
                let me = secrets?.person
                forget()
                change { $0.me = me; $0.removed = true }
                return Fresh()
            }
        }
        if !fresh.items.isEmpty || !fresh.newFriends.isEmpty { await came(fresh) }
        return fresh
    }

    private func pull() async throws -> Fresh {
        let before = state.lists
        var fresh: [FriendItem] = []
        while true {
            let page = try await wire.ask(SyncPage.self, "GET", "/v1/sync?after=\(state.seq)", device())
            fresh += take(page)
            if page.more != true { break }
        }
        expire()
        let known = Set(before.friends.map(\.id))
        return Fresh(items: fresh.compactMap { state.items[$0.id] }, newFriends: before.me == nil ? [] : friendIDs.filter { !known.contains($0) })
    }

    private func take(_ page: SyncPage) -> [FriendItem] {
        guard let me = secrets?.person else { return [] }
        if page.reset == true {
            change { s in
                s.items = [:]
                for name in s.mine.keys { s.mine[name]?.sent = nil; s.mine[name]?.uploaded = false }
            }
        }
        if let lists = page.lists { take(lists) }
        var fresh: [FriendItem] = []
        change { s in
            for i in page.items ?? [] {
                let own = i.kind == "record" && i.owner == me
                if i.removed == true {
                    s.items[i.id] = nil
                    if own, let name = i.name, let had = s.mine[name], had.sent != nil, !had.gone { s.mine[name] = nil }
                    continue
                }
                let item = opened(FriendItem(id: i.id, kind: i.kind, owner: i.owner, name: i.name, to: i.to, group: i.group, category: i.category,
                                             at: Date(iso: i.at) ?? Date(), edited: Date(iso: i.edited), expires: Date(iso: i.expires), scheduled: i.scheduled ?? false,
                                             box: Data(b64: i.box), wrap: Data(b64: i.wrap), people: s.items[i.id]?.people), s.pins)
                if item.isMessage, i.owner != me, s.items[i.id] == nil { fresh.append(item); stoppedTyping(i.owner) }
                s.items[i.id] = item
                // Changed on another device of mine, unless there's a newer
                // change waiting here.
                if own, let name = i.name, let content = item.content {
                    let had = s.mine[name]
                    if had == nil || had?.sent != nil && had?.gone == false && had?.content != content {
                        struct WithPhoto: Decodable { var photo: PhotoRef }
                        s.mine[name] = MyRecord(content: content, photo: (try? JSONDecoder().decode(WithPhoto.self, from: content))?.photo, uploaded: true)
                    }
                }
                if let name = Self.name(in: item), !name.isEmpty { s.names[i.owner] = name }
            }
        }
        checkFriends()
        change { $0.seq = page.seq }
        return fresh
    }
    private static func name(in i: FriendItem) -> String? {
        if i.isMessage { return i.body?.name }
        if i.name == "status" { return i.read(StatusRecord.self)?.status.name }
        return i.name?.hasPrefix("profile-") == true ? i.read(ProfileRecord.self)?.name : nil
    }

    private func opened(_ i: FriendItem, _ pins: [String: [PublicKeys]]) -> FriendItem {
        guard let s = secrets, let box = i.box, let wrap = i.wrap else { return i }
        var out = i
        do {
            out.content = try Seal.open(box: box, wrap: wrap, owner: i.owner, item: i.isMessage ? i.id : "\(i.owner)/\(i.name ?? "")", me: s.person, mine: s.boxKeys,
                                        trusted: (pins[i.owner] ?? []).compactMap { Data(b64: $0.box) })
            out.box = nil; out.wrap = nil; out.why = nil
        } catch { out.why = (error as? SealProblem ?? .broken).rawValue }
        return out
    }
    private func openAgain() {
        let again = state.items.values.filter { $0.box != nil }.map { opened($0, state.pins) }.filter { $0.content != nil }
        if !again.isEmpty { change { s in again.forEach { s.items[$0.id] = $0 } } }
    }
    private func expire() {
        let now = Date()
        let old = state.items.values.filter { $0.expires.map { $0 <= now } ?? false }.map(\.id)
        if !old.isEmpty { change { s in old.forEach { s.items[$0] = nil } } }
    }

    // MARK: Keys

    private func take(_ lists: FriendLists) {
        guard let s = secrets else { return }
        change { state in
            state.lists = lists
            for (who, chain) in lists.keys { if let good = Self.checkedChain(who, chain, state.pins[who]) { state.pins[who] = good } }
        }
        if let newest = state.pins[s.person]?.last, newest.box != s.boxKeys.last?.publicKey.rawRepresentation.b64,
           let sealed = Data(b64: lists.me?.newKeys), let mine = try? s.deviceBoxKey,
           let new = try? Seal.openKeys(sealed, person: s.person, device: s.deviceID, mine: mine),
           new.sign.publicKey.rawRepresentation.b64 == newest.sign, new.box.publicKey.rawRepresentation.b64 == newest.box {
            var s = s
            s.sign = new.sign.rawRepresentation
            s.boxes.append(new.box.rawRepresentation)
            try? keep(s)
            try? keys.writeSynced(nil)
        }
        openAgain()
    }

    /// Someone's keys as far as they check out. Never goes back on what's
    /// been seen before.
    static func checkedChain(_ who: String, _ chain: [PublicKeys], _ known: [PublicKeys]?) -> [PublicKeys]? {
        guard let first = chain.first, let sign = Data(b64: first.sign), Seal.id(of: sign) == who else { return known }
        var good = [first]
        for n in chain.indices.dropFirst() {
            let k = chain[n]
            guard let sign = Data(b64: k.sign), let box = Data(b64: k.box),
                  Seal.verified(Seal.rotateText(who, n, sign: sign, box: box), Data(b64: k.sig), by: Data(b64: good[n - 1].sign)) else { break }
            good.append(k)
        }
        if let known, good.count < known.count || known.indices.contains(where: { good[$0].sign != known[$0].sign || good[$0].box != known[$0].box }) { return known }
        return good
    }

    /// The keys everyone's ID and first check rest on: the ones I started with.
    func firstKeys() -> (sign: Data, box: Data)? {
        guard let s = secrets else { return nil }
        if let first = state.pins[s.person]?.first, let sign = Data(b64: first.sign), let box = Data(b64: first.box) { return (sign, box) }
        guard let sign = try? s.signing.publicKey.rawRepresentation, let box = s.boxKeys.first?.publicKey.rawRepresentation else { return nil }
        return (sign, box)
    }

    /// New friends came by an invite, which says whose keys to expect.
    private func checkFriends() {
        let invites = openInvites
        for f in state.lists.friends where !state.checked.contains(f.id) && !state.refused.contains(f.id) {
            guard let keys = state.pins[f.id]?.first, let sign = Data(b64: keys.sign), let box = Data(b64: keys.box) else { continue }
            var good: Bool?
            if let expected = state.expecting[f.id] { good = expected == Seal.fingerprint(sign: sign, box: box).b64 }
            else if let link = invites.first(where: { $0.hash.b64 == f.invite }) {
                good = f.proof == Seal.proof(secret: link.secret, code: link.code, person: f.id, sign: sign, box: box).b64
                if good == true {
                    struct Hello: Decodable { var name: String }
                    if let sealed = Data(b64: f.hello), let raw = try? Seal.openHello(sealed, secret: link.secret, code: link.code),
                       let hello = try? JSONDecoder().decode(Hello.self, from: raw), state.names[f.id] == nil { change { $0.names[f.id] = hello.name } }
                    setInvites { $0.filter { InviteLink.parse($0.link) != link } }
                }
            }
            switch good {
            case true: change { $0.checked.insert(f.id); $0.expecting[f.id] = nil }
            case false:
                change { $0.refused.insert(f.id) }
                notice = "Someone's keys didn't match their invite, so they weren't added. Make a new invite and send it again."
            default: break
            }
        }
    }

    // MARK: Sending

    private func boxKey(_ person: String) -> Data? {
        person == secrets?.person ? secrets?.boxKeys.last?.publicKey.rawRepresentation : Data(b64: state.pins[person]?.last?.box)
    }
    private func sealed(_ content: Data, _ item: String, for people: [String]) throws -> [String: Any] {
        guard let s = secrets, let mine = s.boxKeys.last else { throw ServerProblem.off }
        var keys: [String: Data] = [:]
        for person in Set(people + [s.person]) {
            guard let key = boxKey(person) else { throw ServerProblem(status: 409, code: "members_changed", words: "Someone's key hasn't arrived yet. Try again.") }
            keys[person] = key
        }
        let made = try Seal.item(content, owner: s.person, item: item, mine: mine, people: keys)
        return ["box": made.box.b64, "keys": made.keys.mapValues(\.b64)]
    }
    private func upload(_ ref: PhotoRef) async throws {
        guard let data = kept(ref), let key = Data(b64: ref.key) else { throw ServerProblem(status: 404, code: "photo_missing", words: "The photo isn't on this phone any more.") }
        try await wire.put("/v1/blobs/\(ref.id)", Seal.photo(data, id: ref.id, key: key), device())
    }

    private func push() async throws {
        try await sendOutbox()
        tidyMine()
        giveProfiles()
        try await sendMine()
        try await regroup()
        for id in state.refused where state.lists.friends.contains(where: { $0.id == id }) { try await wire.ask("DELETE", "/v1/friends/\(id)", device()) }
        for (chat, at) in readsToSend {
            var body: [String: Any] = ["at": at.iso]
            if let group = chat.group { body["group"] = group } else { body["person"] = chat.person }
            do { try await wire.ask("PUT", "/v1/read", device(), body) } catch let p as ServerProblem where !p.passing && p.status != 401 {}
            if readsToSend[chat] == at { readsToSend[chat] = nil }
        }
        if let wanted = state.deviceWanted, wanted != state.deviceSent, let body = try? JSONSerialization.jsonObject(with: wanted) as? [String: Any] {
            try await wire.ask("PUT", "/v1/device", device(), body)
            change { $0.deviceSent = wanted }
        }
    }

    private func sendOutbox() async throws {
        for id in state.outbox.filter({ $0.failed == nil }).map(\.id) {
            var again = false
            while let o = state.outbox.first(where: { $0.id == id }) {
                do {
                    if let photo = o.photo, !o.uploaded { try await upload(photo); outgoing(id) { $0.uploaded = true } }
                    let people = people(in: o.chat)
                    var body = try sealed(o.content, id, for: people)
                    body["id"] = id
                    body["category"] = o.category
                    if let group = o.group { body["group"] = group } else { body["to"] = o.to }
                    if let at = o.at { body["at"] = at.iso }
                    if let photo = o.photo { body["blobs"] = [photo.id] }
                    struct Reply: Decodable { var at: String }
                    let at = Date(iso: try await wire.ask(Reply.self, "POST", "/v1/messages", device(), body).at) ?? Date()
                    change { s in
                        s.outbox.removeAll { $0.id == id }
                        s.items[id] = FriendItem(id: id, kind: "message", owner: s.me ?? "", to: o.to, group: o.group, category: o.category, at: at,
                                                 scheduled: o.at.map { $0 > Date() } ?? false, content: o.content, people: people)
                    }
                    break
                } catch let p as ServerProblem {
                    if p.passing || p.status == 401 { throw p }
                    if !again, p.code == "members_changed" { again = true; _ = try await pull(); continue }
                    if !again, p.code == "photo_missing", o.photo != nil, o.uploaded { again = true; outgoing(id) { $0.uploaded = false }; continue }
                    outgoing(id) { $0.failed = p.words }
                    break
                }
            }
        }
    }
    private func outgoing(_ id: String, _ edit: (inout Outgoing) -> Void) {
        change { s in if let i = s.outbox.firstIndex(where: { $0.id == id }) { edit(&s.outbox[i]) } }
    }
    /// Everyone else in a conversation.
    func people(in chat: Chat) -> [String] {
        chat.group.map { id in (group(id)?.members ?? []).filter { $0 != state.me } } ?? [chat.person].compactMap { $0 }
    }

    /// JSON that comes out the same each time, so it's only sent when it differs.
    private static func encode(_ value: some Encodable) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(value)) ?? Data()
    }

    /// Write to a friend or a group. It's sent as soon as it can be, and kept
    /// until then.
    @discardableResult
    func send(_ text: String, to chat: Chat, kind: String = "cheer", topic: String? = nil, photo: PhotoRef? = nil, at: Date? = nil) -> String {
        queue(chat, kind == "nudge" ? "nudge" : "message", Self.encode(MessageBody(text: text, kind: kind, topic: topic, name: state.name, photo: photo)), photo, at)
    }
    /// Closed every goal, or a streak: a notification for each friend, and not
    /// in the conversation.
    func tell(_ news: NewsBody) { for id in friendIDs { _ = queue(.with(id), "update", Self.encode(news)) } }
    private func queue(_ chat: Chat, _ category: String, _ content: Data, _ photo: PhotoRef? = nil, _ at: Date? = nil) -> String {
        let o = Outgoing(id: Seal.newID(), to: chat.person, group: chat.group, category: category, content: content, photo: photo, at: at, made: Date())
        change { $0.outbox.append(o) }
        soon()
        return o.id
    }
    func tryAgain(_ id: String) { outgoing(id) { $0.failed = nil }; soon() }
    func discard(_ id: String) { change { $0.outbox.removeAll { $0.id == id } } }

    /// Change a message of mine: within 15 minutes, or any time before a
    /// scheduled one goes.
    func edit(_ message: FriendItem, text: String, at: Date? = nil) async throws {
        guard var body = message.body else { return }
        body.text = text
        let content = Self.encode(body)
        var ask = try sealed(content, message.id, for: message.people ?? people(in: Chat(person: message.to, group: message.group)))
        if let at { ask["at"] = at.iso }
        if let photo = body.photo { ask["blobs"] = [photo.id] }
        try await wire.ask("PUT", "/v1/messages/\(message.id)", device(), ask)
        change { s in
            s.items[message.id]?.content = content
            if let at { s.items[message.id]?.at = at }
            if !message.scheduled { s.items[message.id]?.edited = Date() }
        }
    }
    /// Take a message back from everyone.
    func unsend(_ id: String) async throws {
        do { try await wire.ask("DELETE", "/v1/messages/\(id)", device()) } catch let p as ServerProblem where p.status == 404 {}
        change { $0.items[id] = nil }
    }

    func markRead(_ chat: Chat) {
        guard let last = messages(in: chat).last(where: { !$0.scheduled })?.at, last > readUpTo(chat), let me = state.me else { return }
        readsToSend[chat] = last
        change { s in
            s.lists.reads.removeAll { $0.person == me && $0.with == chat.person && $0.group == chat.group }
            s.lists.reads.append(.init(person: me, with: chat.person, group: chat.group, at: last.iso))
        }
        soon()
    }

    // MARK: Photos

    private func path(_ id: String) -> URL { photos.appendingPathComponent(id) }
    private func kept(_ ref: PhotoRef) -> Data? { try? Data(contentsOf: path(ref.id)) }
    func newPhoto(_ data: Data, width: Int, height: Int) -> PhotoRef {
        let ref = PhotoRef(id: Seal.newID(), key: Data.random(32).b64, width: width, height: height)
        try? data.write(to: path(ref.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return ref
    }
    /// From this phone, or fetched and opened.
    func photo(_ ref: PhotoRef) async -> Data? {
        if let data = kept(ref) { return data }
        guard let key = Data(b64: ref.key), let device = try? device(), let sealed = try? await wire.bytes("/v1/blobs/\(ref.id)", device),
              let data = try? Seal.openPhoto(sealed, id: ref.id, key: key) else { return nil }
        try? data.write(to: path(ref.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return data
    }
    /// Photos nothing mentions any more.
    func tidyPhotos() {
        var used = Set(state.mine.values.compactMap { $0.photo?.id } + state.outbox.compactMap { $0.photo?.id })
        struct WithPhoto: Decodable { var photo: PhotoRef? }
        for item in state.items.values { if let id = item.read(WithPhoto.self)?.photo?.id { used.insert(id) } }
        let month = Date().addingTimeInterval(-86400)
        for url in (try? FileManager.default.contentsOfDirectory(at: photos, includingPropertiesForKeys: [.creationDateKey])) ?? [] where !used.contains(url.lastPathComponent) {
            if let made = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate, made < month { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: What I keep for others

    func keep(_ name: String, _ value: some Encodable, photo: PhotoRef? = nil) {
        let content = Self.encode(value)
        if let had = state.mine[name], !had.gone, had.content == content { return }
        change { s in
            let had = s.mine[name]
            s.mine[name] = MyRecord(content: content, photo: photo, uploaded: photo != nil && photo == had?.photo && had?.uploaded == true)
        }
        soon()
    }
    /// Someone I knew by another ID: my records about them say the new one.
    func renameMine(_ new: (Data) -> Data) {
        for (name, had) in state.mine where !had.gone {
            let content = new(had.content), renamed = String(decoding: new(Data(name.utf8)), as: UTF8.self)
            guard content != had.content || renamed != name else { continue }
            change { $0.mine[renamed] = MyRecord(content: content, photo: had.photo, uploaded: had.uploaded) }
            if renamed != name { drop(name) }
        }
        soon()
    }
    func drop(_ name: String) {
        guard let had = state.mine[name], !had.gone else { return }
        change { $0.mine[name]?.gone = true; $0.mine[name]?.sent = nil }
        soon()
    }
    static func reactionName(_ message: String) -> String { "r-" + Data(message.utf8).sha256.part(0, 16).b64url }
    func react(_ emoji: String?, to message: String) {
        if let emoji { keep(Self.reactionName(message), ReactionRecord(on: message, emoji: emoji)) } else { drop(Self.reactionName(message)) }
    }
    /// Everyone's emoji on a message.
    func reactions(to message: String) -> [String: String] {
        let name = Self.reactionName(message)
        var out: [String: String] = [:]
        for owner in Set(records.keys).union([state.me].compactMap { $0 }) {
            if let r = record(owner, name, ReactionRecord.self), r.on == message, MessageReaction.valid(r.emoji) { out[owner] = r.emoji }
        }
        return out
    }

    /// Who a record of mine is for now. nil leaves it as it was last sent.
    private func audience(_ name: String, _ content: Data) -> (people: [String], group: String?)? {
        let friends = friendIDs
        func read<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: content) }
        func among(_ people: [String]?) -> (people: [String], group: String?)? { people.map { p in (friends.filter(p.contains), nil) } }
        func members(_ id: String) -> (people: [String], group: String?)? { group(id).map { g in (g.members.filter { $0 != state.me }, id) } }
        if name == "own" { return ([], nil) }
        if name == "coachgrant" { return among(read(CoachGrant.self).map { [$0.grantedTo] }) }
        if name.hasPrefix("coachplan-") { return among(read(CoachPlan.self).map { [$0.coaching] }) }
        if name.hasPrefix("challenge-") { return among(read(Challenge.self)?.participantIDs) }
        if name.hasPrefix("offer-") { return among(read(FriendOffer.self)?.to) }
        if name.hasPrefix("reply-") {
            guard let about = read(FriendReply.self)?.about else { return nil }
            if let coach = CoachDesk.coach(offering: about) { return among([coach]) }
            if let offer = records("offer-", FriendOffer.self).first(where: { $0.value.id == about })?.value { return among(offer.to + [offer.fromID]) }
            return among(records("challenge-", Challenge.self).first { $0.value.id == about }.map { $0.value.participantIDs + [$0.value.creatorID] })
        }
        if name.hasPrefix("r-") {
            guard let on = read(ReactionRecord.self)?.on, let m = state.items[on] else { return nil }
            return m.group.map(members) ?? among([m.owner == state.me ? m.to ?? "" : m.owner])
        }
        if name.hasPrefix("profile-") { return members(String(name.dropFirst(8))) }
        return (friends, nil)
    }
    private func days(_ name: String, _ content: Data) -> Int? {
        func left(_ until: Date?) -> Int { until.map { min(90, max(1, Int($0.timeIntervalSinceNow / 86400) + 1)) } ?? 90 }
        if name.hasPrefix("post-") {
            return left((try? JSONDecoder().decode(PostRecord.self, from: content))?.post.at.addingTimeInterval(Double(FeedPost.keepDays) * 86400))
        }
        if name.hasPrefix("r-") { return left((try? JSONDecoder().decode(ReactionRecord.self, from: content)).flatMap { state.items[$0.on]?.expires }) }
        return nil
    }

    private func sendMine() async throws {
        for name in state.mine.keys.sorted() {
            var again = false
            while let m = state.mine[name], let me = state.me {
                do {
                    if m.gone {
                        try await wire.ask("DELETE", "/v1/records/\(name)", device())
                        change { if $0.mine[name]?.gone == true { $0.mine[name] = nil } }
                        break
                    }
                    guard let to = audience(name, m.content) else { break }
                    let who = Set(to.people + [me]).sorted().map { "\($0):\(boxKey($0)?.b64 ?? "")" }.joined(separator: ",")
                    let mark = (m.content + Data("|\(to.group ?? "")|\(who)".utf8)).sha256.b64
                    if m.sent == mark { break }
                    if let photo = m.photo, !m.uploaded { try await upload(photo); mine(name, m) { $0.uploaded = true } }
                    var body = try sealed(m.content, "\(me)/\(name)", for: to.people)
                    if let group = to.group { body["group"] = group }
                    if let days = days(name, m.content) { body["days"] = days }
                    if let photo = m.photo { body["blobs"] = [photo.id] }
                    try await wire.ask("PUT", "/v1/records/\(name)", device(), body)
                    mine(name, m) { $0.sent = mark }
                    break
                } catch let p as ServerProblem {
                    if p.passing || p.status == 401 { throw p }
                    if again { break }
                    again = true
                    if p.code == "photo_missing", let photo = m.photo {
                        guard await self.photo(photo) != nil else { break }
                        mine(name, m) { $0.uploaded = false }
                    } else if p.code == "members_changed" { _ = try await pull() } else { break }
                }
            }
        }
    }
    /// Only while it still says what was sent.
    private func mine(_ name: String, _ was: MyRecord, _ edit: (inout MyRecord) -> Void) {
        change { s in
            guard var m = s.mine[name], !m.gone, m.content == was.content else { return }
            edit(&m)
            s.mine[name] = m
        }
    }

    /// Things nobody needs any more.
    private func tidyMine() {
        guard let me = state.me else { return }
        let now = Date(), month = now.addingTimeInterval(-40 * 86400)
        var old: [String] = []
        let offers = records("offer-", FriendOffer.self), challenges = records("challenge-", Challenge.self)
        for (owner, o) in offers where owner == me && (o.endsAt ?? o.createdAt) < month { old.append("offer-\(o.id)") }
        for (owner, c) in challenges where owner == me && c.repeats == nil && (DayKey.date(c.end) ?? now) < month { old.append("challenge-\(c.id)") }
        let about = Set(offers.map(\.value.id) + challenges.map(\.value.id))
        for (owner, r) in records("reply-", FriendReply.self) where owner == me && r.at < month && !about.contains(r.about) { old.append("reply-\(r.about)") }
        for (owner, p) in records("post-", PostRecord.self) where owner == me && p.post.at.addingTimeInterval(Double(FeedPost.keepDays) * 86400) < now { old.append("post-\(p.post.id)") }
        for name in state.mine.keys where name.hasPrefix("profile-") && group(String(name.dropFirst(8))) == nil { old.append(name) }
        change { s in for name in old where s.mine[name]?.gone == false { s.mine[name]?.gone = true; s.mine[name]?.sent = nil } }
    }

    // MARK: Me

    /// My name and photo, as friends and people in my groups see them.
    func setProfile(name: String, avatar: Data?) {
        let had = record(state.me ?? "", "avatar", AvatarRecord.self)?.photo
        let same = had.flatMap(kept) == avatar
        if name == state.name, same { return }
        change { s in
            s.name = name
            // Each group gets its own copy, made again with the new one.
            s.mine = s.mine.filter { !$0.key.hasPrefix("profile-") }
        }
        guard !same else { return soon() }
        if let avatar {
            let ref = newPhoto(avatar, width: 256, height: 256)
            keep("avatar", AvatarRecord(photo: ref), photo: ref)
        } else { drop("avatar") }
    }
    private func giveProfiles() {
        guard !state.name.isEmpty, let me = state.me else { return }
        for g in state.lists.groups where state.mine["profile-\(g.id)"] == nil {
            let photo = record(me, "avatar", AvatarRecord.self).flatMap { kept($0.photo) }.map { newPhoto($0, width: 256, height: 256) }
            keep("profile-\(g.id)", ProfileRecord(name: state.name, photo: photo), photo: photo)
        }
    }
    func avatar(of person: String) -> PhotoRef? {
        record(person, "avatar", AvatarRecord.self)?.photo
            ?? state.lists.groups.lazy.compactMap { self.record(person, "profile-\($0.id)", ProfileRecord.self)?.photo }.first
    }

    /// Where notifications go, and which. nil `token` when there are none.
    func setDevice(token: String?, sandbox: Bool, messages: Bool, nudges: Bool, updates: Bool) {
        let body: [String: Any] = ["token": token ?? NSNull(), "sandbox": sandbox, "notify": ["message": messages, "nudge": nudges, "update": updates]]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys), data != state.deviceWanted else { return }
        change { $0.deviceWanted = data }
        soon()
    }
    func setReceipts(_ on: Bool) async throws { try await wire.ask("PATCH", "/v1/me", device(), ["receipts": on]); _ = try await refresh() }

    /// For the notification extension.
    private func handOff() {
        var h = FriendsHandoff.load()
        let was = h
        h.keys = state.pins.mapValues { $0.map(\.box) }
        h.names = Dictionary(uniqueKeysWithValues: state.pins.keys.map { ($0, name(of: $0)) }.filter { $0.1 != "Someone" })
        h.groups = Dictionary(uniqueKeysWithValues: state.lists.groups.compactMap { g in groupName(g.id).map { (g.id, $0) } })
        if h != was { h.save() }
    }

    // MARK: Friends

    private var openInvites: [InviteLink] {
        guard let me = state.me else { return [] }
        return (record(me, "own", OwnRecord.self)?.invites ?? []).filter { $0.expires > Date() }.compactMap { InviteLink.parse($0.link) }
    }
    private func setInvites(_ edit: ([OwnRecord.Invite]) -> [OwnRecord.Invite]) {
        guard let me = state.me else { return }
        keep("own", OwnRecord(invites: edit((record(me, "own", OwnRecord.self)?.invites ?? []).filter { $0.expires > Date() })))
    }

    /// A link for one friend, good for a week.
    func invite() async throws -> URL {
        guard let first = firstKeys() else { throw ServerProblem.off }
        let link = InviteLink(code: .random(16), secret: .random(16), fingerprint: Seal.fingerprint(sign: first.sign, box: first.box), name: state.name)
        struct Reply: Decodable { var expires: String }
        let reply = try await wire.ask(Reply.self, "POST", "/v1/invites", device(), ["hash": link.hash.b64])
        let text = link.url(origin)
        setInvites { $0 + [.init(link: text, expires: Date(iso: reply.expires) ?? Date().addingTimeInterval(7 * 86400))] }
        guard let url = URL(string: text) else { throw URLError(.badURL) }
        return url
    }
    /// Accept someone's invite. Returns their ID.
    func accept(_ link: InviteLink) async throws -> String {
        guard let s = secrets, let first = firstKeys() else { throw ServerProblem.off }
        struct Reply: Decodable { var person: String }
        let hello = try Seal.hello(JSONEncoder().encode(["name": state.name]), secret: link.secret, code: link.code)
        let person = try await wire.ask(Reply.self, "POST", "/v1/invites/accept", device(), [
            "code": link.code.b64, "hello": hello.b64,
            "proof": Seal.proof(secret: link.secret, code: link.code, person: s.person, sign: first.sign, box: first.box).b64]).person
        change { s in
            s.expecting[person] = link.fingerprint.b64
            if s.names[person] == nil, !link.name.isEmpty { s.names[person] = link.name }
        }
        _ = try await refresh()
        if state.refused.contains(person) {
            throw ServerProblem(status: 0, code: "keys", words: "This invite's keys don't match, so it may have been tampered with. Ask for a new one.")
        }
        return person
    }
    /// Someone I'm already friends with in iCloud, whose ID and keys I read
    /// there. True once they've asked for me too.
    func link(_ person: String, sign: Data, box: Data, name: String) async throws -> Bool {
        guard Seal.id(of: sign) == person else { return false }
        if state.pins[person] == nil { change { $0.pins[person] = [PublicKeys(sign: sign.b64, box: box.b64)]; $0.names[person] = name } }
        guard state.pins[person]?.first?.box == box.b64 else { return false }
        change { $0.checked.insert(person) }
        struct Reply: Decodable { var friends: Bool }
        return try await wire.ask(Reply.self, "POST", "/v1/friends/link", device(), ["person": person]).friends
    }
    private func act(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws {
        try await wire.ask(method, path, device(), body)
        _ = try await refresh()
    }
    func remove(_ id: String) async throws { try await act("DELETE", "/v1/friends/\(id)") }
    func block(_ id: String) async throws { try await act("PUT", "/v1/blocks/\(id)") }
    func unblock(_ id: String) async throws { try await act("DELETE", "/v1/blocks/\(id)") }
    func mute(_ chat: Chat, _ on: Bool) async throws {
        try await act("PATCH", chat.group.map { "/v1/groups/\($0)" } ?? "/v1/friends/\(chat.person ?? "")", ["muted": on])
    }
    func isMuted(_ chat: Chat) -> Bool {
        chat.group.map { group($0)?.muted ?? false } ?? state.lists.friends.first { $0.id == chat.person }?.muted ?? false
    }
    func report(_ person: String, reason: String, content: String) async throws {
        try await wire.ask("POST", "/v1/reports", device(), ["about": person, "reason": reason, "content": String(content.prefix(10_000))])
    }

    // MARK: Groups

    func groupName(_ id: String) -> String? {
        guard let g = group(id), let s = secrets, let box = Data(b64: g.box), let wrap = Data(b64: g.wrap),
              let data = try? Seal.open(box: box, wrap: wrap, owner: g.by, item: "group/\(id)", me: s.person, mine: s.boxKeys,
                                        trusted: (state.pins[g.by] ?? []).compactMap { Data(b64: $0.box) }) else { return nil }
        return (try? JSONDecoder().decode(GroupRecord.self, from: data))?.name
    }
    private func put(_ method: String, _ path: String, _ id: String, _ name: String, _ people: [String]) async throws {
        var body = try sealed(Self.encode(GroupRecord(name: name)), "group/\(id)", for: people)
        if method == "POST" { body["id"] = id }
        try await wire.ask(method, path, device(), body)
    }
    func makeGroup(_ name: String, _ people: [String]) async throws -> String {
        let id = Seal.newID()
        try await put("POST", "/v1/groups", id, name, people)
        _ = try await refresh()
        return id
    }
    /// A new name, or more people.
    func changeGroup(_ id: String, name: String? = nil, adding: [String] = []) async throws {
        _ = try await refresh()
        guard let g = group(id) else { throw ServerProblem(status: 404, code: "not_found", words: "You're not in that group.") }
        try await put("PUT", "/v1/groups/\(id)", id, name ?? groupName(id) ?? "Group", g.members + adding)
        _ = try await refresh()
    }
    func leaveGroup(_ id: String, _ person: String? = nil) async throws { try await act("DELETE", "/v1/groups/\(id)/members/\(person ?? state.me ?? "")") }
    /// After my keys change, my copy of a group's name is for the old one.
    private func regroup() async throws {
        guard let s = secrets, s.boxes.count > 1, let mine = s.boxKeys.last?.publicKey.rawRepresentation else { return }
        for g in state.lists.groups where Data(b64: g.wrap)?.part(33, 65) != mine {
            guard let name = groupName(g.id) else { continue }
            do { try await put("PUT", "/v1/groups/\(g.id)", g.id, name, g.members) } catch let p as ServerProblem where !p.passing {}
        }
    }

    // MARK: From Hunter

    func announcements() async throws -> [Announcement] {
        struct Reply: Decodable { var announcements: [Announcement] }
        return try await wire.ask(Reply.self, "GET", "/v1/announcements", device()).announcements.filter { $0.platform == nil || $0.platform == "ios" }
    }
    func feedback() async throws -> [FeedbackLine] {
        struct Reply: Decodable { var feedback: [FeedbackLine] }
        return try await wire.ask(Reply.self, "GET", "/v1/feedback", device()).feedback
    }
    func giveFeedback(_ text: String, app: String) async throws { try await wire.ask("POST", "/v1/feedback", device(), ["text": text, "app": app]) }
}
