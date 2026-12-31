import Foundation

// What the server says, and asking it. SteadyServer/docs/format.md.

struct PublicKeys: Codable, Equatable { var sign: String; var box: String; var sig: String? }
struct FriendDevice: Codable, Equatable, Identifiable {
    var id: String
    var platform: String
    var box: String?
    var sig: String?
    var added: String
    var seen: String
    var this: Bool?
}

struct FriendLists: Codable, Equatable {
    struct Me: Codable, Equatable { var id: String; var receipts: Bool; var newKeys: String?; var devices: [FriendDevice] }
    struct Person: Codable, Equatable { var id: String; var since: String; var muted: Bool; var invite: String?; var proof: String?; var hello: String? }
    struct Group: Codable, Equatable, Identifiable {
        var id: String; var creator: String; var by: String; var muted: Bool; var members: [String]; var box: String; var wrap: String
    }
    struct Read: Codable, Equatable { var person: String; var with: String?; var group: String?; var at: String }

    var me: Me?
    var keys: [String: [PublicKeys]] = [:]
    var friends: [Person] = []
    var groups: [Group] = []
    var reads: [Read] = []
    var blocked: [String] = []
}

struct ServerItem: Codable {
    var id: String, kind: String, owner: String
    var name: String?, to: String?, group: String?, category: String?
    var at: String
    var edited: String?, expires: String?
    var scheduled: Bool?, removed: Bool?
    var box: String?, wrap: String?
}
struct SyncPage: Codable { var seq: Int64; var more: Bool?; var reset: Bool?; var items: [ServerItem]?; var lists: FriendLists? }

struct Announcement: Codable, Equatable, Identifiable { var id: Int64; var title: String; var body: String; var platform: String?; var at: String }
struct FeedbackLine: Codable, Equatable, Identifiable { var id: Int64; var answer: Bool; var text: String; var at: String }

/// The server said no. `words` are for the person.
struct ServerProblem: Error, LocalizedError {
    var status: Int
    var code: String
    var words: String
    var errorDescription: String? { words }
    /// Worth trying again by itself later.
    var passing: Bool { status >= 500 || code == "slow_down" || code == "clock" }
    static let off = ServerProblem(status: 0, code: "off", words: "Turn on Friends first.")
}

extension Date {
    init?(iso text: String?) {
        guard let text else { return nil }
        if let d = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { self = d }
        else if let d = try? Date(text, strategy: .iso8601) { self = d } else { return nil }
    }
    /// To the nearest millisecond. The formatter cuts off instead, so a time
    /// from the server came back a millisecond earlier than it was.
    var iso: String {
        Date(timeIntervalSince1970: (timeIntervalSince1970 * 1000).rounded() / 1000 + 0.0001).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Signs each request with this phone's key, and sets its clock by the
/// server's when they disagree.
@MainActor final class FriendWire {
    let origin: String
    private let session: URLSession
    private var ahead: TimeInterval = 0

    init(origin: String) {
        self.origin = origin
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    private func request(_ method: String, _ path: String, _ body: Data, device: SignKey?, live: Bool = false) throws -> URLRequest {
        let base = live ? origin.replacingOccurrences(of: "http", with: "ws", options: .anchored) : origin
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: url)
        r.httpMethod = method
        if let device {
            let time = Int64((Date().timeIntervalSince1970 + ahead) * 1000)
            r.setValue(try Seal.authorization(method, path, body, device: device, time: time), forHTTPHeaderField: "Authorization")
        }
        return r
    }

    private func send(_ method: String, _ path: String, _ body: Data?, type: String, device: SignKey?) async throws -> Data {
        var again = true
        while true {
            var r = try request(method, path, body ?? Data(), device: device)
            if let body { r.httpBody = body; r.setValue(type, forHTTPHeaderField: "Content-Type") }
            let (data, response) = try await session.data(for: r)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            if (200..<300).contains(http.statusCode) { return data }
            struct Said: Decodable { var error: String?; var message: String? }
            let said = try? JSONDecoder().decode(Said.self, from: data)
            if said?.error == "clock", again, let theirs = Self.date(http.value(forHTTPHeaderField: "Date")) {
                again = false
                ahead = theirs.timeIntervalSinceNow
                continue
            }
            throw ServerProblem(status: http.statusCode, code: said?.error ?? "server",
                                words: said?.message ?? "Steady's server isn't answering properly. Try again.")
        }
    }
    private static func date(_ text: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return text.flatMap(f.date)
    }

    @discardableResult
    func ask(_ method: String, _ path: String, _ device: SignKey?, _ body: [String: Any]? = nil) async throws -> Data {
        try await send(method, path, body.map { try JSONSerialization.data(withJSONObject: $0, options: .withoutEscapingSlashes) }, type: "application/json", device: device)
    }
    func ask<T: Decodable>(_ type: T.Type, _ method: String, _ path: String, _ device: SignKey?, _ body: [String: Any]? = nil) async throws -> T {
        try JSONDecoder().decode(type, from: await ask(method, path, device, body))
    }
    func put(_ path: String, _ bytes: Data, _ device: SignKey) async throws { _ = try await send("PUT", path, bytes, type: "application/octet-stream", device: device) }
    func bytes(_ path: String, _ device: SignKey) async throws -> Data { try await send("GET", path, nil, type: "", device: device) }

    func live(_ device: SignKey) throws -> URLSessionWebSocketTask {
        session.webSocketTask(with: try request("GET", "/v1/live", Data(), device: device, live: true))
    }
}
