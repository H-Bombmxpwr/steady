import XCTest
@testable import _5

/// The iPhone's half of Friends against a real server on this Mac. Skipped
/// unless one is named:
/// `TEST_RUNNER_FRIENDS_TEST_SERVER=http://localhost:8099 xcodebuild test …`
@MainActor
final class FriendServerTests: XCTestCase {
    private final class Box { var secrets: FriendSecrets?; var person: PersonKeys? }

    private func phone(_ box: Box = Box()) throws -> FriendServer {
        guard let origin = ProcessInfo.processInfo.environment["FRIENDS_TEST_SERVER"] else { throw XCTSkip("No test server") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return FriendServer(origin: origin, folder: folder, keys: .init(read: { box.secrets }, write: { box.secrets = $0 }, synced: { box.person }, writeSynced: { box.person = $0 }))
    }
    private func on(_ name: String) async throws -> FriendServer {
        let p = try phone()
        try await p.turnOn()
        p.setProfile(name: name, avatar: nil)
        return p
    }
    private func status(_ name: String) -> StatusRecord {
        StatusRecord(status: FriendStatus(name: name, day: "2026-12-31", goals: [], streak: 3, history: [:], updatedAt: Date()), cloudID: nil)
    }
    private func befriend(_ a: FriendServer, _ b: FriendServer) async throws {
        let url = try await a.invite()
        let link = try XCTUnwrap(InviteLink.parse(url.absoluteString))
        let person = try await b.accept(link)
        XCTAssertEqual(person, a.state.me)
        try await a.refresh()
        try await b.refresh()
    }
    /// Until nothing's waiting on either.
    private func settle(_ phones: FriendServer...) async throws { for _ in 0..<2 { for p in phones { try await p.refresh() } } }

    func testFriendsMessagesAndRecords() async throws {
        let ada = try await on("Ada"), ben = try await on("Ben")
        let a = try XCTUnwrap(ada.state.me), b = try XCTUnwrap(ben.state.me)
        ada.keep("status", status("Ada"))
        ben.keep("status", status("Ben"))
        try await befriend(ada, ben)
        try await settle(ada, ben)
        XCTAssertEqual(ada.friendIDs, [b]); XCTAssertEqual(ben.friendIDs, [a])
        XCTAssertEqual(ada.status(of: b)?.name, "Ben"); XCTAssertEqual(ben.status(of: a)?.streak, 3)

        // Written, read, answered with an emoji.
        let id = ada.send("Run at 6?", to: .with(b))
        try await settle(ada, ben)
        let got = try XCTUnwrap(ben.messages(in: .with(a)).first)
        XCTAssertEqual(ben.body(of: got)?.text, "Run at 6?"); XCTAssertEqual(ben.unread(in: .with(a)), 1)
        ben.markRead(.with(a)); ben.react("🔥", to: id)
        try await settle(ben, ada)
        XCTAssertGreaterThanOrEqual(ada.readUpTo(.with(b), by: b), got.at); XCTAssertEqual(ada.reactions(to: id), [b: "🔥"])

        // Changed, then taken back.
        try await ada.edit(try XCTUnwrap(ada.messages(in: .with(b)).first), text: "Run at 7?")
        try await settle(ben)
        XCTAssertEqual(ben.messages(in: .with(a)).first.flatMap(ben.body)?.text, "Run at 7?"); XCTAssertNotNil(ben.messages(in: .with(a)).first?.edited)
        try await ada.unsend(id)
        try await settle(ben)
        XCTAssertTrue(ben.messages(in: .with(a)).isEmpty)

        // A photo, which the server only has sealed.
        let ref = ada.newPhoto(Data(repeating: 7, count: 5000), width: 10, height: 10)
        ada.send("", to: .with(b), photo: ref)
        try await settle(ada, ben)
        let shown = try XCTUnwrap(ben.messages(in: .with(a)).last.flatMap(ben.body)?.photo)
        let data = await ben.photo(shown)
        XCTAssertEqual(data, Data(repeating: 7, count: 5000))

        // Later: mine to see, and nobody else's until it goes.
        ada.send("Tomorrow", to: .with(b), at: Date().addingTimeInterval(3600))
        try await settle(ada, ben)
        XCTAssertEqual(ada.messages(in: .with(b)).last?.scheduled, true); XCTAssertEqual(ben.messages(in: .with(a)).count, 1)

        // A record for one person goes away when it's dropped.
        ada.keep("coachplan-\(b)", CoachPlan(coaching: b, offeredAt: Date(), sessions: []))
        try await settle(ada, ben)
        XCTAssertEqual(ben.record(a, "coachplan-\(b)", CoachPlan.self)?.coaching, b)
        ada.drop("coachplan-\(b)")
        try await settle(ada, ben)
        XCTAssertNil(ben.record(a, "coachplan-\(b)", CoachPlan.self))

        try await ada.remove(b)
        try await settle(ben)
        XCTAssertTrue(ben.friendIDs.isEmpty); XCTAssertNil(ben.status(of: a))
        try await ada.turnOff(); try await ben.turnOff()
    }

    func testGroupsAndBlocking() async throws {
        let ada = try await on("Ada"), ben = try await on("Ben"), cy = try await on("Cy")
        let a = try XCTUnwrap(ada.state.me), b = try XCTUnwrap(ben.state.me), c = try XCTUnwrap(cy.state.me)
        try await befriend(ada, ben); try await befriend(ada, cy)
        let group = try await ada.makeGroup("Runners", [b, c])
        try await settle(ben, cy, ada)
        XCTAssertEqual(ben.groupName(group), "Runners")
        ben.send("Hi all", to: .inGroup(group))
        try await settle(ben, cy, ada)
        XCTAssertEqual(cy.messages(in: .inGroup(group)).first.flatMap(cy.body)?.text, "Hi all")
        // Not friends, but they know each other's names here.
        XCTAssertEqual(cy.name(of: b), "Ben")
        try await cy.leaveGroup(group)
        try await settle(ada)
        XCTAssertEqual(ada.group(group)?.members.contains(c), false)

        try await ben.block(a)
        try await settle(ada, ben)
        XCTAssertTrue(ada.friendIDs == [c]); XCTAssertEqual(ben.state.lists.blocked, [a])
        for p in [ada, ben, cy] { try await p.turnOff() }
    }

    /// iCloud friends: each reads the other's ID and keys there and asks.
    func testICloudFriendsFindEachOther() async throws {
        let ada = try await on("Ada"), ben = try await on("Ben")
        let a = try XCTUnwrap(ada.state.me), b = try XCTUnwrap(ben.state.me)
        let mine = try XCTUnwrap(ada.firstKeys()), theirs = try XCTUnwrap(ben.firstKeys())
        let first = try await ada.link(b, sign: theirs.sign, box: theirs.box, name: "Ben")
        XCTAssertFalse(first, "one side asking isn't enough")
        let second = try await ben.link(a, sign: mine.sign, box: mine.box, name: "Ada")
        XCTAssertTrue(second)
        try await settle(ada, ben)
        XCTAssertEqual(ada.friendIDs, [b]); XCTAssertEqual(ben.friendIDs, [a])
        ada.send("Still here", to: .with(b))
        try await settle(ada, ben)
        XCTAssertEqual(ben.messages(in: .with(a)).first.flatMap(ben.body)?.text, "Still here")
        // What I kept about them under the old ID follows.
        ada.keep("coachplan-_old", CoachPlan(coaching: "_old", offeredAt: Date(), sessions: []))
        ada.renameMine { SocialService.swap($0, ["_old": b]) }
        try await settle(ada, ben)
        XCTAssertEqual(ben.record(a, "coachplan-\(b)", CoachPlan.self)?.coaching, b)
        try await ada.turnOff(); try await ben.turnOff()
    }

    func testASecondPhoneAndTurningOneOff() async throws {
        let ada = try await on("Ada"), ben = try await on("Ben"), second = try phone()
        let a = try XCTUnwrap(ada.state.me), b = try XCTUnwrap(ben.state.me)
        ada.keep("status", status("Ada"))
        try await befriend(ada, ben)
        let code = second.startPairing()
        try await ada.giveKeys(to: code.link)
        let took = try await second.takeKeys(code)
        XCTAssertTrue(took); XCTAssertEqual(second.state.me, a)
        ben.send("Both of you", to: .with(a))
        try await settle(ben, second, ada)
        XCTAssertEqual(second.messages(in: .with(b)).first.flatMap(second.body)?.text, "Both of you")

        let gone = try XCTUnwrap(ada.state.lists.me?.devices.first { $0.this != true }?.id)
        try await ada.removeDevice(gone)
        ben.send("Only the first", to: .with(a))
        try await settle(ben, ada, ben, ada)
        XCTAssertEqual(ada.messages(in: .with(b)).last.flatMap(ada.body)?.text, "Only the first")
        try await second.refresh()
        XCTAssertTrue(second.state.removed); XCTAssertFalse(second.state.on)
        try await ada.turnOff(); try await ben.turnOff()
    }

    func testTimesComeBackAsTheyWere() {
        for ms in 0..<1000 {
            let text = String(format: "2026-12-31T07:11:46.%03dZ", ms)
            XCTAssertEqual(Date(iso: text)?.iso, text)
        }
    }

    func testNewsAndFeedback() async throws {
        let ada = try await on("Ada")
        _ = try await ada.announcements()
        try await ada.giveFeedback("It works", app: "iPhone test")
        let lines = try await ada.feedback()
        XCTAssertEqual(lines.map(\.text), ["It works"]); XCTAssertEqual(lines.first?.answer, false)
        try await ada.turnOff()
    }
}
