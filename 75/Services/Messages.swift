import CryptoKit
import Foundation

// MARK: - What a friend's version can do

extension FriendStatus {
    /// Opens sealed messages and shows reactions.
    static let chatOpens = 1
    /// Also hears about sealed messages. iCloud has to accept a new kind of
    /// notification for that; until it does, sealing would make them silent.
    static let chatAnnounces = 2

    private var hasKey: Bool { coachKey?.count == 32 }
    var canReact: Bool { hasKey && (chat ?? 0) >= Self.chatOpens }
    var canSeal: Bool { hasKey && (chat ?? 0) >= Self.chatAnnounces }
}

// MARK: - Sealed messages

/// A message only the two people in the conversation can read. It travels in
/// the same text field a plain one does, so iCloud's schema stays as it was.
/// Who it's from, who it's for, and when aren't hidden.
enum MessageSeal {
    /// Any version of the format, including ones newer than this app.
    static let marker = "steady-sealed:"
    private static let prefix = marker + "1:"
    static let unreadable = "Can't be opened on this phone yet"

    struct Body: Codable, Equatable {
        var kind: String
        var text: String
    }

    static func isSealed(_ text: String) -> Bool { text.hasPrefix(marker) }

    /// The record's own kind: its own values, so the notification for a
    /// sealed message can leave the text out.
    static func kind(for kind: CheerMessage.Kind) -> String { kind == .nudge ? "sealed-nudge" : "sealed" }

    /// Tied to who, to whom, and which message, so one can't be passed off
    /// as another.
    private static func context(from: String, to: String, id: String) -> String { "message|\(from)|\(to)|\(id)" }

    static func seal(_ body: Body, from: String, to: String, id: String,
                     mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data) throws -> String {
        let note = try SealedNote.seal(body, mine: mine, theirs: theirs, context: context(from: from, to: to, id: id))
        return prefix + (try JSONEncoder().encode(note)).base64EncodedString()
    }

    /// nil when it's for a key this phone doesn't have, from a key that was
    /// never theirs, or in a newer format.
    static func open(_ text: String, from: String, to: String, id: String,
                     mine: Curve25519.KeyAgreement.PrivateKey, trusted: [Data]) -> Body? {
        guard text.hasPrefix(prefix), let data = Data(base64Encoded: String(text.dropFirst(prefix.count))),
              let note = try? JSONDecoder().decode(SealedNote.self, from: data), trusted.contains(note.from) else { return nil }
        return try? note.open(Body.self, mine: mine, context: context(from: from, to: to, id: id))
    }

    /// Which two keys something was sealed between. When either changes, it's
    /// sealed again.
    static func pair(mine: Curve25519.KeyAgreement.PrivateKey, theirs: Data) -> Data {
        mine.publicKey.rawRepresentation + theirs
    }
}

extension CheerMessage {
    /// A record from iCloud, opened if it was sealed. One that won't open is
    /// kept and says so.
    static func read(id: String, from: String, name: String, kind: String, text: String, sentAt: Date, to: String,
                     mine: Curve25519.KeyAgreement.PrivateKey, trusted: [Data]) -> CheerMessage {
        guard MessageSeal.isSealed(text) else {
            return CheerMessage(id: id, fromID: from, fromName: name, kind: Kind(rawValue: kind) ?? .cheer, text: text, sentAt: sentAt)
        }
        guard let body = MessageSeal.open(text, from: from, to: to, id: id, mine: mine, trusted: trusted) else {
            return CheerMessage(id: id, fromID: from, fromName: name, kind: kind == MessageSeal.kind(for: .nudge) ? .nudge : .cheer,
                                text: MessageSeal.unreadable, sentAt: sentAt, sealed: true, unreadable: true)
        }
        return CheerMessage(id: id, fromID: from, fromName: name, kind: Kind(rawValue: body.kind) ?? .cheer,
                            text: body.text, sentAt: sentAt, sealed: true)
    }
}

/// What a conversation says about who can read it.
enum ThreadPrivacy: Equatable {
    case sealed, partly, plain

    static func of(_ lines: [ThreadLine], friend: FriendStatus) -> ThreadPrivacy {
        guard friend.canSeal else { return .plain }
        return lines.allSatisfy(\.sealed) ? .sealed : .partly
    }

    func words(_ name: String) -> String {
        switch self {
        case .sealed: "Encrypted. Only you and \(name) can read these messages."
        case .partly: "New messages are encrypted, so only you and \(name) can read them. Some older ones aren't yet."
        case .plain: "Not encrypted yet. That starts once \(name)'s version of Steady supports it."
        }
    }
}

// MARK: - A conversation

/// One line of a conversation, from either side.
struct ThreadLine: Identifiable, Equatable {
    let id: String
    let mine: Bool
    let kind: CheerMessage.Kind
    let topic: CheerMessage.Topic?
    let text: String
    let sentAt: Date
    var sealed = false
    var unreadable = false
    /// The emoji each of us put on it.
    var myReaction: String? = nil
    var theirReaction: String? = nil
    /// Who wrote it, in a group.
    var from: String? = nil
    var photo: PhotoRef? = nil
    var edited = false
    /// When it goes, for one of mine that hasn't yet.
    var goesAt: Date? = nil
    /// On its way, or why it won't go.
    var sending = false
    var failed: String? = nil
    /// Went through Steady's server rather than iCloud.
    var server = false
    /// Everyone's emoji, in a group.
    var reactions: [String] = []

    /// Both sides in the order they were said, with reactions by message.
    static func between(_ friendID: String, received: [CheerMessage], sent: [SentMessage],
                        mine: [String: String] = [:], theirs: [String: String] = [:]) -> [ThreadLine] {
        (received.filter { $0.fromID == friendID }.map {
            ThreadLine(id: $0.id, mine: false, kind: $0.kind, topic: $0.topic, text: $0.text, sentAt: $0.sentAt,
                       sealed: $0.sealed, unreadable: $0.unreadable, myReaction: mine[$0.id], theirReaction: theirs[$0.id])
        } + sent.filter { $0.to == friendID }.map {
            ThreadLine(id: $0.id, mine: true, kind: $0.kind, topic: CheerMessage.topic(of: $0.id), text: $0.text, sentAt: $0.sentAt,
                       sealed: $0.sealedFor != nil, myReaction: mine[$0.id], theirReaction: theirs[$0.id])
        }).sorted { ($0.sentAt, $0.id) < ($1.sentAt, $1.id) }
    }
}

// MARK: - Reactions

/// An emoji on a message, one from each person.
enum MessageReaction {
    static let choices = ["❤️", "👍", "😂", "🔥", "💪", "👏"]
    static let kind = "reaction"

    /// Not the person's own address, where a version that doesn't know
    /// reactions would find them and show them as messages.
    static func address(_ person: String) -> String { "reaction:\(person)" }

    /// The same for the same person and message, so a new one replaces the last.
    static func recordName(by person: String, on message: String) -> String { "reaction-\(person)-\(message)" }
    static func message(in recordName: String, by person: String) -> String? {
        let start = "reaction-\(person)-"
        return recordName.hasPrefix(start) && recordName.count > start.count ? String(recordName.dropFirst(start.count)) : nil
    }

    /// Tapping the one that's there takes it off.
    static func after(_ current: String?, tapping emoji: String) -> String? { current == emoji ? nil : emoji }

    /// One emoji, whichever it is: a later version may offer others.
    static func valid(_ text: String) -> Bool {
        text.count == 1 && text.unicodeScalars.contains { $0.properties.isEmoji && $0.value > 0xFF }
    }
}

/// A reaction I've given. Kept here for the same reason as `SentMessage`.
struct SentReaction: Codable, Equatable {
    var to: String
    var emoji: String
    var sealedFor: Data?
}

// MARK: - Waiting for a pause

/// Runs shortly after the last change, but never puts it off for longer than
/// `most`, however often things change.
struct Debounce {
    var most: TimeInterval
    private var first: Date?

    init(most: TimeInterval) { self.most = most }

    mutating func due(after wait: TimeInterval, now: Date = Date()) -> Date {
        let start = first ?? now
        first = start
        return min(now.addingTimeInterval(wait), max(now, start.addingTimeInterval(most)))
    }
    mutating func ran() { first = nil }
}
