import CryptoKit
import XCTest
@testable import _5

/// The format, against the server's own vectors: the same file Android and
/// the server are checked with.
final class FriendSealTests: XCTestCase {
    private var v: [String: Any] = [:]

    override func setUpWithError() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "friend-vectors", withExtension: "json"))
        v = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func text(_ path: String...) -> String { path.dropLast().reduce(v) { $0[$1] as? [String: Any] ?? [:] }[path.last!] as? String ?? "" }
    private func bytes(_ path: String...) -> Data { Data(b64: path.dropLast().reduce(v) { $0[$1] as? [String: Any] ?? [:] }[path.last!] as? String) ?? Data() }
    private func box(_ who: String) throws -> BoxKey { try BoxKey(rawRepresentation: bytes("people", who, "boxSecret")) }
    private func sign(_ who: String) throws -> SignKey { try SignKey(rawRepresentation: bytes("people", who, "signSecret")) }

    func testPeople() throws {
        for who in ["ana", "ben", "cy"] {
            XCTAssertEqual(try sign(who).publicKey.rawRepresentation, bytes("people", who, "sign"))
            XCTAssertEqual(try box(who).publicKey.rawRepresentation, bytes("people", who, "box"))
            XCTAssertEqual(Seal.id(of: bytes("people", who, "sign")), text("people", who, "id"))
        }
    }

    func testItemsAreSealedAndOpened() throws {
        let people = Dictionary(uniqueKeysWithValues: ["ana", "ben", "cy"].map { (text("people", $0, "id"), bytes("people", $0, "box")) })
        let content = Data(text("item", "content").utf8), id = text("item", "id"), owner = text("item", "owner")
        let made = try Seal.item(content, owner: owner, item: id, mine: box("ana"), people: people,
                                 key: bytes("item", "key"), nonce: bytes("item", "nonce"), wrapNonce: bytes("item", "wrapNonce"))
        XCTAssertEqual(made.box, bytes("item", "box"))
        for (who, wrap) in made.keys { XCTAssertEqual(wrap, bytes("item", "keys", who)) }

        let ben = text("people", "ben", "id"), wrap = bytes("item", "keys", ben)
        func open(_ wrap: Data, box: Data = bytes("item", "box"), trusted: [Data]) throws -> Data {
            try Seal.open(box: box, wrap: wrap, owner: owner, item: id, me: ben, mine: [self.box("ben")], trusted: trusted)
        }
        XCTAssertEqual(try open(wrap, trusted: [bytes("people", "ana", "box")]), content)
        XCTAssertThrowsError(try open(wrap, trusted: [bytes("people", "cy", "box")])) { XCTAssertEqual($0 as? SealProblem, .key) }
        XCTAssertThrowsError(try open(Data([2]) + wrap.dropFirst(), trusted: [bytes("people", "ana", "box")])) { XCTAssertEqual($0 as? SealProblem, .newer) }
        var other = bytes("item", "box"); other[20] ^= 1
        XCTAssertThrowsError(try open(wrap, box: other, trusted: [bytes("people", "ana", "box")])) { XCTAssertEqual($0 as? SealProblem, .broken) }
    }

    func testPhotos() throws {
        let id = text("blob", "id"), key = bytes("blob", "key"), content = Data(text("blob", "content").utf8)
        XCTAssertEqual(try Seal.photo(content, id: id, key: key, nonce: bytes("blob", "nonce")), bytes("blob", "box"))
        XCTAssertEqual(try Seal.openPhoto(bytes("blob", "box"), id: id, key: key), content)
    }

    func testDevicesAndRequests() throws {
        let device = try SignKey(rawRepresentation: bytes("device", "signSecret"))
        XCTAssertEqual(Seal.id(of: device.publicKey.rawRepresentation), text("device", "id"))
        XCTAssertTrue(Seal.verified(Seal.deviceText(text("device", "id"), box: bytes("device", "box")), bytes("device", "sig"), by: bytes("people", "ana", "sign")))
        // CryptoKit signs differently every time, so the signature itself is checked, not compared.
        let request = v["request"] as? [String: Any] ?? [:], body = Data(text("request", "body").utf8)
        let time = (request["time"] as? NSNumber)?.int64Value ?? 0
        let words = Seal.requestText(text("request", "method"), text("request", "path"), time, text("request", "nonce"), body)
        let theirs = try XCTUnwrap(Data(b64url: String(try XCTUnwrap(text("request", "authorization").split(separator: ".").last))))
        XCTAssertTrue(Seal.verified(words, theirs, by: device.publicKey.rawRepresentation))
        let mine = try Seal.authorization(text("request", "method"), text("request", "path"), body, device: device, time: time, nonce: text("request", "nonce"))
        XCTAssertEqual(mine.split(separator: ".").dropLast(), text("request", "authorization").split(separator: ".").dropLast())
        XCTAssertTrue(Seal.verified(words, Data(b64url: String(try XCTUnwrap(mine.split(separator: ".").last))), by: device.publicKey.rawRepresentation))
    }

    func testInvites() throws {
        let link = try XCTUnwrap(InviteLink.parse("Join me: " + text("invite", "link")))
        XCTAssertEqual(link.code, bytes("invite", "code"))
        XCTAssertEqual(link.secret, bytes("invite", "secret"))
        XCTAssertEqual(link.hash, bytes("invite", "hash"))
        XCTAssertEqual(link.url("https://steady.hxr.life"), text("invite", "link"))
        XCTAssertEqual(link.fingerprint, Seal.fingerprint(sign: bytes("people", "ana", "sign"), box: bytes("people", "ana", "box")))
        XCTAssertEqual(Seal.proof(secret: link.secret, code: link.code, person: text("invite", "acceptedBy"),
                                  sign: bytes("people", "ben", "sign"), box: bytes("people", "ben", "box")), bytes("invite", "proof"))
        let hello = try JSONSerialization.jsonObject(with: Seal.openHello(bytes("invite", "hello", "box"), secret: link.secret, code: link.code)) as? [String: String]
        XCTAssertEqual(hello?["name"], text("invite", "hello", "name"))
        XCTAssertNil(InviteLink.parse("https://steady.hxr.life/i/abc"))
        let odd = InviteLink(code: link.code, secret: link.secret, fingerprint: link.fingerprint, name: "Zoë & Ben+1 #2")
        XCTAssertEqual(InviteLink.parse(odd.url("https://steady.hxr.life")), odd)
    }

    @MainActor func testChangedKeysHaveToFollowOn() throws {
        let ana = text("people", "ana", "id")
        let first = PublicKeys(sign: text("people", "ana", "sign"), box: text("people", "ana", "box"))
        let second = PublicKeys(sign: text("rotation", "sign"), box: text("rotation", "box"), sig: text("rotation", "sig"))
        XCTAssertEqual(FriendServer.checkedChain(ana, [first, second], nil), [first, second])
        XCTAssertEqual(FriendServer.checkedChain(ana, [first, second], [first])?.count, 2)
        var forged = second; forged.box = text("people", "cy", "box")
        XCTAssertEqual(FriendServer.checkedChain(ana, [first, forged], nil), [first])
        // Never back to fewer keys than were seen, nor to someone else's.
        XCTAssertEqual(FriendServer.checkedChain(ana, [first], [first, second])?.count, 2)
        XCTAssertNil(FriendServer.checkedChain(ana, [PublicKeys(sign: text("people", "ben", "sign"), box: text("people", "ben", "box"))], nil))
    }

    /// A push as the server builds it for Apple, opened as the notification
    /// extension does, with keys kept where the extension looks for them.
    func testAPushOpensOnThePhone() throws {
        let ana = FriendSecrets.new(), ben = FriendSecrets.new(), id = Seal.newID()
        let anaBox = try XCTUnwrap(ana.boxKeys.last), benBox = try XCTUnwrap(ben.boxKeys.last)
        let made = try Seal.item(JSONEncoder().encode(MessageBody(text: "Run at 6?", name: "Ana")), owner: ana.person, item: id, mine: anaBox,
                                 people: [ana.person: anaBox.publicKey.rawRepresentation, ben.person: benBox.publicKey.rawRepresentation])
        let wrap = try XCTUnwrap(made.keys[ben.person])
        let push = try XCTUnwrap(FriendPush(["aps": [:], "steady": ["c": "message", "i": id, "f": ana.person, "b": made.box.b64, "k": wrap.b64]]))
        let trusted = [ana.person: [anaBox.publicKey.rawRepresentation.b64]]
        let body = try JSONDecoder().decode(MessageBody.self, from: XCTUnwrap(push.open(ben, keys: trusted)))
        XCTAssertEqual(body.shown, "Run at 6?")
        XCTAssertEqual(body.headline(from: "Ana", group: nil), "Ana")
        XCTAssertEqual(body.headline(from: "Ana", group: "Runners"), "Ana in Runners")
        // From someone this phone doesn't know, it stays "New message".
        XCTAssertNil(push.open(ben, keys: [:]))
        XCTAssertNil(FriendPush(["aps": [:]]))
    }
}
