import AuthenticationServices
import CryptoKit
import Foundation

/// Talking to Intervals.icu: signing in, and the few requests Steady makes.
/// Athlete "0" means whoever the sign-in belongs to.
struct IntervalsAPI {
    enum Credential: Codable, Equatable {
        /// A person's own key. For testing with your own account only:
        /// Intervals.icu requires an app with other users to use its sign-in.
        case key(String)
        case token(String)

        var header: String {
            switch self {
            case .key(let k): "Basic " + Data("API_KEY:\(k)".utf8).base64EncodedString()
            case .token(let t): "Bearer \(t)"
            }
        }
    }

    enum Problem: LocalizedError, Equatable {
        case signedOut, busy, gone, server(Int), offline(String), unreadable

        var errorDescription: String? {
            switch self {
            case .signedOut: "Intervals.icu didn't accept the sign-in. Connect it again in Settings → Connections."
            case .busy: "Intervals.icu is limiting requests right now. Steady will try again later."
            case .gone: "That isn't on Intervals.icu any more."
            case .server(let code): "Intervals.icu answered with an error (\(code))."
            case .offline(let why): "Couldn't reach Intervals.icu: \(why)"
            case .unreadable: "Intervals.icu sent something Steady couldn't read."
            }
        }
    }

    static let base = URL(string: "https://intervals.icu/api/v1/")!
    let credential: Credential
    var session: URLSession = .shared

    @discardableResult
    func send(_ method: String, _ path: String, query: [String: String] = [:], body: Any? = nil) async throws -> Data {
        var parts = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: parts.url!, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(credential.header, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw Problem.offline(error.localizedDescription) }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw Problem.signedOut
        case 404: throw Problem.gone
        case 429: throw Problem.busy
        case let code: throw Problem.server(code)
        }
    }

    /// A list, less any entry that can't be read.
    func list<T: Decodable>(_ type: T.Type, _ path: String, _ query: [String: String]) async throws -> [T] {
        let data = try await send("GET", path, query: query)
        guard let found = try? Self.decoder.decode([Lossy<T>].self, from: data) else { throw Problem.unreadable }
        return found.compactMap(\.value)
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    // MARK: What it sends

    struct Event: Decodable {
        var id: Int
        var startDateLocal: String?
        var category: String?
        var type: String?
        var name: String?
        var description: String?
        var movingTime: Double?
        var distance: Double?
        var icuTrainingLoad: Double?
        var externalId: String?
        var workoutDoc: Doc?

        /// The workout as Intervals.icu read it. Only its length is used, and
        /// a shape that isn't expected is no reason to lose the session.
        struct Doc: Decodable {
            var minutes: Double?
            private struct Step: Decodable {
                var duration: Double?
                var reps: Double?
                var steps: [Step]?
                /// Nil when a step has no time, such as "2 km".
                var seconds: Double? {
                    guard let steps, !steps.isEmpty else { return duration.flatMap { $0 > 0 ? $0 : nil } }
                    let each = steps.map(\.seconds)
                    return each.contains { $0 == nil } ? nil : each.compactMap { $0 }.reduce(0, +) * max(1, reps ?? 1)
                }
            }
            private enum Keys: String, CodingKey { case steps, duration }

            init(from decoder: Decoder) {
                guard let c = try? decoder.container(keyedBy: Keys.self) else { return }
                let steps = (try? c.decode([Step].self, forKey: .steps)) ?? []
                let each = steps.map(\.seconds)
                let sum = each.isEmpty || each.contains { $0 == nil } ? nil : each.compactMap { $0 }.reduce(0, +)
                minutes = (sum ?? (steps.isEmpty ? nil : try? c.decode(Double.self, forKey: .duration))).map { $0 / 60 }
            }
        }
    }

    /// Strava's activities come back as empty stubs, so nearly all of this
    /// can be missing.
    struct Activity: Codable, Equatable {
        var id: String
        var startDateLocal: String?
        var type: String?
        var name: String?
        var movingTime: Double?
        var distance: Double?
        var calories: Double?
        var averageHeartrate: Double?
        var source: String?
        var deviceName: String?
    }

    /// Metric, by day.
    struct Wellness: Codable, Equatable {
        var id: String
        var ctl: Double?
        var atl: Double?
        var rampRate: Double?
        var weight: Double?
        var restingHR: Double?
        /// RMSSD. Health's is SDNN, so the two are never mixed.
        var hrv: Double?
        var sleepSecs: Double?
    }

    static let wellnessFields = "id,ctl,atl,rampRate,weight,restingHR,hrv,sleepSecs"

    /// One channel of a recording. Positions come as two lists or as pairs.
    struct Stream: Decodable {
        var type: String
        var values: [Double?] = []
        var second: [Double?] = []

        private enum Keys: String, CodingKey { case type, data, data2 }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            type = try c.decode(String.self, forKey: .type)
            if let flat = try? c.decode([Double?].self, forKey: .data) {
                values = flat
                second = (try? c.decode([Double?].self, forKey: .data2)) ?? []
            } else if let pairs = try? c.decode([[Double]?].self, forKey: .data) {
                values = pairs.map { $0.flatMap { $0.count == 2 ? $0[0] : nil } }
                second = pairs.map { $0.flatMap { $0.count == 2 ? $0[1] : nil } }
            }
        }
    }

    // MARK: Dates

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    /// Local wall-clock time, with no zone.
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        return formatter("yyyy-MM-dd'T'HH:mm:ss").date(from: String(text.prefix(19))) ?? DayKey.date(text)
    }

    static func text(_ day: Date, minutes: Int) -> String {
        "\(DayKey.string(day))T\(String(format: "%02d:%02d:00", minutes / 60, minutes % 60))"
    }
}

// MARK: - Signing in

/// Intervals.icu's own sign-in, for a "public" app: proof by PKCE, no secret
/// shipped in the app.
@MainActor
final class IntervalsSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    /// From intervals.icu/settings/apps once Steady is approved. Not a secret.
    /// Empty: the Sign In button isn't offered.
    static let clientID = ""
    static let redirect = "seventyfive://intervals-signin"
    static let scopes = "ACTIVITY:READ,WELLNESS:WRITE,CALENDAR:WRITE"
    static var isAvailable: Bool { !clientID.isEmpty }

    private var web: ASWebAuthenticationSession?

    static func verifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URL(Data(bytes))
    }

    static func challenge(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Nil when the person backs out.
    func signIn() async throws -> IntervalsAPI.Credential? {
        let verifier = Self.verifier(), state = Self.verifier()
        var page = URLComponents(string: "https://intervals.icu/oauth/authorize")!
        page.queryItems = [("client_id", Self.clientID), ("redirect_uri", Self.redirect), ("scope", Self.scopes), ("state", state),
                           ("code_challenge", Self.challenge(verifier)), ("code_challenge_method", "S256")]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        let back: URL
        do {
            back = try await withCheckedThrowingContinuation { cont in
                let session = ASWebAuthenticationSession(url: page.url!, callbackURLScheme: "seventyfive") { url, error in
                    if let url { cont.resume(returning: url) } else { cont.resume(throwing: error ?? IntervalsAPI.Problem.unreadable) }
                }
                session.presentationContextProvider = self
                web = session
                session.start()
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { return nil }
        let answer = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { answer.first { $0.name == name }?.value }
        if value("error") == "access_denied" { return nil }
        guard value("state") == state, let code = value("code") else { throw IntervalsAPI.Problem.signedOut }

        var request = URLRequest(url: URL(string: "https://intervals.icu/api/oauth/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [("client_id", Self.clientID), ("code", code), ("code_verifier", verifier), ("redirect_uri", Self.redirect)]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        request.httpBody = form.percentEncodedQuery.map { Data($0.replacingOccurrences(of: "+", with: "%2B").utf8) }
        let (data, response) = try await URLSession.shared.data(for: request)
        struct Token: Decodable { let accessToken: String }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let token = try? IntervalsAPI.decoder.decode(Token.self, from: data) else {
            throw IntervalsAPI.Problem.signedOut
        }
        return .token(token.accessToken)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

/// One credential in the Keychain, on this device only.
enum IntervalsVault {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: "steady.intervals", kSecAttrAccount as String: "credential"]

    static func save(_ credential: IntervalsAPI.Credential?) {
        SecItemDelete(query as CFDictionary)
        guard let credential, let data = try? JSONEncoder().encode(credential) else { return }
        var item = query
        item[kSecValueData as String] = data
        // Readable while locked: a refresh can run in the background.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func load() -> IntervalsAPI.Credential? {
        var ask = query
        ask[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(IntervalsAPI.Credential.self, from: data)
    }
}
