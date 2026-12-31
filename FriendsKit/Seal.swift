import CryptoKit
import Foundation

// The message format, as SteadyServer/docs/format.md describes it. The tests
// check it against the server's own vectors, as Android's do.

extension Data {
    var b64: String { base64EncodedString() }
    /// Base64 for links and IDs: no padding, and nothing a URL minds.
    var b64url: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(b64 text: String?) {
        guard let text, let data = Data(base64Encoded: text) else { return nil }
        self = data
    }
    init?(b64url text: String) {
        var plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        plain += String(repeating: "=", count: (4 - plain.count % 4) % 4)
        self.init(base64Encoded: plain)
    }
    static func random(_ count: Int) -> Data { SymmetricKey(size: .init(bitCount: count * 8)).withUnsafeBytes { Data($0) } }
    var sha256: Data { Data(SHA256.hash(data: self)) }
    /// From zero, whatever it was cut from.
    func part(_ from: Int, _ to: Int? = nil) -> Data { Data(dropFirst(from).prefix((to ?? count) - from)) }
}

typealias SignKey = Curve25519.Signing.PrivateKey
typealias BoxKey = Curve25519.KeyAgreement.PrivateKey

/// Why something can't be opened. `newer` is a format from a later Steady;
/// `key` may come right once keys arrive.
enum SealProblem: String, Error { case newer, key, broken }

enum Seal {
    /// A new ID for a message, group or photo.
    static func newID() -> String { Data.random(16).b64url }
    static func id(of signKey: Data) -> String { signKey.sha256.part(0, 16).b64url }

    static func verified(_ text: String, _ signature: Data?, by signKey: Data?) -> Bool {
        guard let signature, let signKey, let key = try? Curve25519.Signing.PublicKey(rawRepresentation: signKey) else { return false }
        return key.isValidSignature(signature, for: Data(text.utf8))
    }

    // MARK: Locking

    /// ChaCha20-Poly1305 as nonce, ciphertext, tag.
    static func lock(_ data: Data, _ key: Data, _ about: Data, nonce: Data? = nil) throws -> Data {
        try ChaChaPoly.seal(data, using: SymmetricKey(data: key), nonce: nonce.map { try .init(data: $0) } ?? .init(), authenticating: about).combined
    }
    static func unlock(_ box: Data, _ key: Data, _ about: Data) throws -> Data {
        do { return try ChaChaPoly.open(.init(combined: box), using: SymmetricKey(data: key), authenticating: about) }
        catch { throw SealProblem.broken }
    }

    private static let salt = Data("steady.friends.v1".utf8)
    private static func between(_ mine: BoxKey, _ theirs: Data, _ about: String) throws -> Data {
        guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              let secret = try? mine.sharedSecretFromKeyAgreement(with: key) else { throw SealProblem.broken }
        return secret.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(about.utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
    }

    // MARK: Messages, records and groups

    private static func wrapAbout(_ owner: String, _ to: String, _ item: String) -> String { "key|\(owner)|\(to)|\(item)" }

    /// `people` is everyone who may open it, by their box key. Include yourself.
    static func item(_ content: Data, owner: String, item: String, mine: BoxKey, people: [String: Data],
                     key: Data = .random(32), nonce: Data? = nil, wrapNonce: Data? = nil) throws -> (box: Data, keys: [String: Data]) {
        let box = try lock(content, key, Data("item|\(owner)|\(item)".utf8), nonce: nonce)
        // Tied to this very box, so someone else in a group can't put another under it.
        let hash = box.sha256
        var keys: [String: Data] = [:]
        for (to, theirs) in people {
            let about = wrapAbout(owner, to, item)
            keys[to] = Data([1]) + mine.publicKey.rawRepresentation + theirs
                + (try lock(key, between(mine, theirs, about), Data(about.utf8) + hash, nonce: wrapNonce))
        }
        return (box, keys)
    }

    /// `trusted` is every box key the owner has had; `mine` every one of my own.
    static func open(box: Data, wrap: Data, owner: String, item: String, me: String, mine: [BoxKey], trusted: [Data]) throws -> Data {
        guard wrap.first == 1 else { throw SealProblem.newer }
        guard wrap.count == 125 else { throw SealProblem.broken }
        let from = wrap.part(1, 33), to = wrap.part(33, 65)
        guard trusted.contains(from), let my = mine.first(where: { $0.publicKey.rawRepresentation == to }) else { throw SealProblem.key }
        let about = wrapAbout(owner, me, item)
        let key = try unlock(wrap.part(65), between(my, from, about), Data(about.utf8) + box.sha256)
        return try unlock(box, key, Data("item|\(owner)|\(item)".utf8))
    }

    static func photo(_ data: Data, id: String, key: Data, nonce: Data? = nil) throws -> Data { try lock(data, key, Data("blob|\(id)".utf8), nonce: nonce) }
    static func openPhoto(_ box: Data, id: String, key: Data) throws -> Data { try unlock(box, key, Data("blob|\(id)".utf8)) }

    // MARK: Invites

    static func fingerprint(sign: Data, box: Data) -> Data { (Data("steady.keys.v1".utf8) + sign + box).sha256.part(0, 16) }
    static func proof(secret: Data, code: Data, person: String, sign: Data, box: Data) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data("steady.accept.v1".utf8) + code + Data(person.utf8) + sign + box, using: SymmetricKey(data: secret)))
    }
    private static func helloKey(_ secret: Data) -> Data {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: Data("hello".utf8), outputByteCount: 32).withUnsafeBytes { Data($0) }
    }
    static func hello(_ name: Data, secret: Data, code: Data, nonce: Data? = nil) throws -> Data { try lock(name, helloKey(secret), code, nonce: nonce) }
    static func openHello(_ box: Data, secret: Data, code: Data) throws -> Data { try unlock(box, helloKey(secret), code) }

    // MARK: Keys and devices

    static func deviceText(_ device: String, box: Data) -> String { ["steady.device.v1", device, box.b64].joined(separator: "\n") }
    static func rotateText(_ person: String, _ n: Int, sign: Data, box: Data) -> String {
        ["steady.rotate.v1", person, "\(n)", sign.b64, box.b64].joined(separator: "\n")
    }
    static func requestText(_ method: String, _ path: String, _ time: Int64, _ nonce: String, _ body: Data) -> String {
        ["steady.request.v1", method, path, "\(time)", nonce, body.sha256.map { String(format: "%02x", $0) }.joined()].joined(separator: "\n")
    }
    static func authorization(_ method: String, _ path: String, _ body: Data, device: SignKey, time: Int64, nonce: String = newID()) throws -> String {
        let signature = try device.signature(for: Data(requestText(method, path, time, nonce, body).utf8))
        return "Steady \(id(of: device.publicKey.rawRepresentation)).\(time).\(nonce).\(signature.b64url)"
    }

    /// Both of a person's secret keys, sealed for one of their own devices.
    static func keys(sign: SignKey, box: BoxKey, person: String, device: String, from: BoxKey, to: Data, nonce: Data? = nil) throws -> Data {
        let about = "keys|\(person)|\(device)"
        return Data([1]) + from.publicKey.rawRepresentation
            + (try lock(sign.rawRepresentation + box.rawRepresentation, between(from, to, about), Data(about.utf8), nonce: nonce))
    }
    static func openKeys(_ sealed: Data, person: String, device: String, mine: BoxKey) throws -> (sign: SignKey, box: BoxKey) {
        guard sealed.first == 1, sealed.count > 33 else { throw SealProblem.newer }
        let about = "keys|\(person)|\(device)"
        let raw = try unlock(sealed.part(33), between(mine, sealed.part(1, 33), about), Data(about.utf8))
        guard raw.count == 64 else { throw SealProblem.broken }
        return (try SignKey(rawRepresentation: raw.part(0, 32)), try BoxKey(rawRepresentation: raw.part(32)))
    }
}

/// An invite link, as made here and as opened.
struct InviteLink: Equatable {
    var code: Data
    var secret: Data
    var fingerprint: Data
    var name: String
    var hash: Data { code.sha256 }

    /// What JavaScript's `encodeURIComponent` leaves alone.
    private static let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    func url(_ origin: String) -> String {
        "\(origin)/i/\(code.b64url)#s=\(secret.b64url)&k=\(fingerprint.b64url)&n=\(name.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? "")"
    }

    /// nil when it isn't an invite. Takes a whole message that has one in it.
    static func parse(_ text: String) -> InviteLink? {
        guard let m = text.firstMatch(of: #/\/i\/([A-Za-z0-9_-]{22})#(\S+)/#) else { return nil }
        var parts: [String: String] = [:]
        for part in m.2.split(separator: "&") {
            let bits = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if bits.count == 2 { parts[String(bits[0])] = String(bits[1]) }
        }
        guard let code = Data(b64url: String(m.1)), let secret = parts["s"].flatMap(Data.init(b64url:)), secret.count == 16,
              let print = parts["k"].flatMap(Data.init(b64url:)), print.count == 16 else { return nil }
        return InviteLink(code: code, secret: secret, fingerprint: print, name: parts["n"]?.removingPercentEncoding ?? "")
    }
}
