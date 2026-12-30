import CloudKit
import CryptoKit
import XCTest
@testable import _5

final class MessagesTests: XCTestCase {
    private typealias Key = Curve25519.KeyAgreement.PrivateKey
    private let me = Key(), riley = Key(), stranger = Key()
    private func pub(_ key: Key) -> Data { key.publicKey.rawRepresentation }

    private func sealed(_ text: String, kind: String = "cheer", id: String = "m1", by key: Key? = nil, for other: Key? = nil) throws -> String {
        try MessageSeal.seal(.init(kind: kind, text: text), from: "riley", to: "me", id: id, mine: key ?? riley, theirs: pub(other ?? me))
    }
    private func read(_ text: String, kind: String = "sealed", id: String = "m1", with key: Key? = nil, trusted: [Data]? = nil) -> CheerMessage {
        CheerMessage.read(id: id, from: "riley", name: "Riley", kind: kind, text: text, sentAt: Date(), to: "me",
                          mine: key ?? me, trusted: trusted ?? [pub(riley)])
    }
    private func status(chat: Int?, key: Data?) -> FriendStatus {
        var s = FriendStatus(name: "Riley", day: "", goals: [], streak: nil, history: [:], updatedAt: Date())
        s.chat = chat
        s.coachKey = key
        return s
    }

    // MARK: Sealing

    func testASealedMessageOpensForItsReaderOnly() throws {
        let text = try sealed("Leg day at 6? 🦵", kind: "nudge")
        XCTAssertFalse(text.contains("Leg day"))
        let message = read(text)
        XCTAssertEqual(message.text, "Leg day at 6? 🦵")
        XCTAssertEqual(message.kind, .nudge, "the kind inside is the real one")
        XCTAssertTrue(message.sealed)
        XCTAssertFalse(message.unreadable)

        let other = read(text, with: stranger)
        XCTAssertTrue(other.unreadable)
        XCTAssertEqual(other.text, MessageSeal.unreadable, "shown as unreadable, not dropped or shown raw")
    }

    func testASealedMessageCantBeMovedOrForged() throws {
        let text = try sealed("Yes")
        XCTAssertTrue(read(text, id: "m2").unreadable, "copied onto another message")
        XCTAssertTrue(read(try sealed("It's me", by: stranger)).unreadable, "sealed with a key that was never Riley's")
        // A key they used before still counts.
        XCTAssertEqual(read(text, trusted: [pub(riley), pub(stranger)]).text, "Yes")
    }

    func testPlainMessagesStillRead() {
        let message = read("On it 🏃", kind: "cheer")
        XCTAssertEqual(message.text, "On it 🏃")
        XCTAssertFalse(message.sealed)
        XCTAssertEqual(read("hm", kind: "something newer").kind, .cheer)
    }

    func testANewerFormatSaysItCantBeOpened() {
        XCTAssertTrue(read(MessageSeal.marker + "2:abcd").unreadable)
        XCTAssertTrue(read(MessageSeal.marker + "1:not base64!").unreadable)
    }

    func testANewKeyMeansSealingAgain() {
        let before = MessageSeal.pair(mine: me, theirs: pub(riley))
        XCTAssertEqual(before, MessageSeal.pair(mine: me, theirs: pub(riley)))
        XCTAssertNotEqual(before, MessageSeal.pair(mine: me, theirs: pub(stranger)), "their new phone")
        XCTAssertNotEqual(before, MessageSeal.pair(mine: stranger, theirs: pub(riley)), "mine")
    }

    /// The subscriptions filter on the record's kind, so a sealed message
    /// must never match the ones that put its text in the notification.
    func testSealedKindsAreTheirOwn() {
        for kind in CheerMessage.Kind.allCases { XCTAssertNil(CheerMessage.Kind(rawValue: MessageSeal.kind(for: kind))) }
        XCTAssertNotEqual(MessageSeal.kind(for: .nudge), MessageSeal.kind(for: .cheer), "each has its own switch")
    }

    func testOnlyFriendsWhoseVersionCanGetSealedMessages() throws {
        XCTAssertFalse(status(chat: nil, key: pub(riley)).canSeal)
        XCTAssertFalse(status(chat: nil, key: pub(riley)).canReact)
        XCTAssertTrue(status(chat: FriendStatus.chatOpens, key: pub(riley)).canReact)
        XCTAssertFalse(status(chat: FriendStatus.chatOpens, key: pub(riley)).canSeal, "they'd get no notification")
        XCTAssertTrue(status(chat: FriendStatus.chatAnnounces, key: pub(riley)).canSeal)
        XCTAssertFalse(status(chat: FriendStatus.chatAnnounces, key: nil).canSeal)

        // An older version's payload has no such field.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(status(chat: 2, key: nil))) as? [String: Any])
        json["chat"] = nil
        XCTAssertNil(try JSONDecoder().decode(FriendStatus.self, from: JSONSerialization.data(withJSONObject: json)).chat)
        // And turning it on is worth an upload.
        XCTAssertFalse(status(chat: 1, key: nil).sameContent(as: status(chat: 2, key: nil)))
    }

    func testTheConversationSaysWhatIsEncrypted() {
        let ready = status(chat: FriendStatus.chatAnnounces, key: pub(riley))
        let plain = ThreadLine(id: "a", mine: true, kind: .cheer, topic: nil, text: "Hi", sentAt: Date())
        var sealed = plain
        sealed.sealed = true
        XCTAssertEqual(ThreadPrivacy.of([sealed], friend: ready), .sealed)
        XCTAssertEqual(ThreadPrivacy.of([], friend: ready), .sealed)
        XCTAssertEqual(ThreadPrivacy.of([plain, sealed], friend: ready), .partly)
        XCTAssertEqual(ThreadPrivacy.of([sealed], friend: status(chat: nil, key: pub(riley))), .plain)
    }

    func testMessagesKeptByAnOlderVersionStillLoad() throws {
        let json = #"[{"id":"s1","to":"riley","kind":"cheer","text":"Hi","sentAt":700000000}]"#
        let kept = try JSONDecoder().decode([SentMessage].self, from: Data(json.utf8))
        XCTAssertNil(kept.first?.sealedFor, "went as plain text, so it's due to be sealed")
    }

    // MARK: Reactions

    func testReactionsReplaceAndComeOff() {
        XCTAssertEqual(MessageReaction.after(nil, tapping: "🔥"), "🔥")
        XCTAssertEqual(MessageReaction.after("👍", tapping: "🔥"), "🔥")
        XCTAssertNil(MessageReaction.after("🔥", tapping: "🔥"))
        XCTAssertEqual(MessageReaction.choices.count, 6)
        XCTAssertTrue(MessageReaction.choices.allSatisfy(MessageReaction.valid))
        for text in ["", "1", "a", "🔥🔥", "Hello"] { XCTAssertFalse(MessageReaction.valid(text), text) }
    }

    func testOneReactionRecordPerPersonAndMessage() {
        let name = MessageReaction.recordName(by: "_me", on: "reply-123")
        XCTAssertEqual(name, MessageReaction.recordName(by: "_me", on: "reply-123"))
        XCTAssertNotEqual(name, MessageReaction.recordName(by: "_riley", on: "reply-123"))
        XCTAssertEqual(MessageReaction.message(in: name, by: "_me"), "reply-123")
        XCTAssertNil(MessageReaction.message(in: name, by: "_riley"), "claims to be from someone else")
        XCTAssertNil(MessageReaction.message(in: "reply-123", by: "_me"))
        // Older versions ask for what's addressed to them, and get every
        // record there as a message.
        XCTAssertNotEqual(MessageReaction.address("_me"), "_me")
        XCTAssertNil(CheerMessage.topic(of: name))
    }

    func testReactionsShowOnTheirMessage() {
        let got = CheerMessage(id: "c1", fromID: "riley", fromName: "Riley", kind: .cheer, text: "Hi", sentAt: Date(timeIntervalSince1970: 1))
        let said = SentMessage(id: "s1", to: "riley", kind: .cheer, text: "Hello", sentAt: Date(timeIntervalSince1970: 2), sealedFor: Data())
        let lines = ThreadLine.between("riley", received: [got], sent: [said], mine: ["c1": "👍"], theirs: ["s1": "🔥", "gone": "💪"])
        XCTAssertEqual(lines.map(\.id), ["c1", "s1"], "a reaction is never a line of its own")
        XCTAssertEqual(lines[0].myReaction, "👍")
        XCTAssertNil(lines[0].theirReaction)
        XCTAssertEqual(lines[1].theirReaction, "🔥")
        XCTAssertTrue(lines[1].sealed)
    }

    // MARK: What a sync keeps

    private func record(_ name: String, _ payload: String) -> ZoneRecord { ZoneRecord(name: name, type: "Challenge", payload: Data(payload.utf8)) }

    func testAZoneCopyFollowsChanges() {
        var copy = ZoneCopy()
        XCTAssertFalse(copy.usable, "nothing downloaded yet")
        copy.apply(changed: [record("a", "1"), record("b", "1")], deleted: [], token: Data([1]))
        copy.apply(changed: [record("a", "2"), record("c", "1")], deleted: ["b", "never here"], token: Data([2]))
        XCTAssertEqual(copy.all, [record("a", "2"), record("c", "1")])
        XCTAssertEqual(copy.token, Data([2]))
        XCTAssertTrue(copy.usable)
        copy.apply(changed: [], deleted: [], token: Data([3]))
        XCTAssertEqual(copy.all.count, 2, "nothing new isn't nothing there")
    }

    func testARecordThatFailedIsAskedForAgain() {
        var copy = ZoneCopy()
        copy.apply(changed: [record("a", "1")], deleted: [], token: Data([1]), complete: false)
        XCTAssertEqual(copy.all.count, 1, "shown for now")
        XCTAssertFalse(copy.usable, "but the next sync starts over")
    }

    func testCopiesSurviveARelaunchForTheSamePersonAndFormat() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zones-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let rileys = CKRecordZone.ID(zoneName: "Social", ownerName: "riley"), jos = CKRecordZone.ID(zoneName: "Social", ownerName: "jo")
        var copy = ZoneCopy()
        copy.apply(changed: [record("status", "{}")], deleted: [], token: Data([1]))
        var copies = ZoneCopies()
        copies.ownerID = "me"
        copies[rileys] = copy
        copy.format = ZoneCopy.current + 1
        copies[jos] = copy
        copies.save(to: url)

        let back = ZoneCopies.load(from: url, ownerID: "me")
        XCTAssertEqual(back[rileys]?.all.count, 1)
        XCTAssertNil(back[jos], "kept by a version that kept something else: read it all again")
        XCTAssertNil(ZoneCopies.load(from: url, ownerID: "someone else")[rileys])
        XCTAssertNil(ZoneCopies.load(from: url, ownerID: nil)[rileys])

        var fewer = back
        fewer.keepOnly([jos])
        XCTAssertNil(fewer[rileys], "no longer friends")
    }

    // MARK: Uploading soon

    func testUploadsWaitForAPauseButNotForever() {
        let start = Date(timeIntervalSince1970: 0)
        func at(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var wait = Debounce(most: 10)
        XCTAssertEqual(wait.due(after: 3, now: at(0)), at(3))
        XCTAssertEqual(wait.due(after: 3, now: at(2)), at(5), "another change puts it off")
        XCTAssertEqual(wait.due(after: 3, now: at(9)), at(10), "but not past ten seconds")
        XCTAssertEqual(wait.due(after: 3, now: at(12)), at(12), "overdue is now, not the past")
        wait.ran()
        XCTAssertEqual(wait.due(after: 3, now: at(20)), at(23), "starts over once it's gone")
    }

    // MARK: The profile preview

    func testThePreviewListsWhatThePageDoesNotShow() {
        var s = status(chat: 2, key: nil)
        XCTAssertTrue(s.alsoShared.isEmpty)
        s.moments = [FeedMoment(id: "w", kind: FeedMoment.workout, at: Date(), name: "Push Day", number: 50)]
        s.lifts = ["Squat": [:], "Bench Press": [:]]
        s.steps = ["2026-12-29": 9000]
        XCTAssertEqual(s.alsoShared.count, 3)
        XCTAssertTrue(s.alsoShared[0].hasPrefix("1 finished workout in"))
        XCTAssertTrue(s.alsoShared[1].contains("Bench Press and Squat"))
    }
}
