import XCTest
@testable import _5

/// The key that comes from Steady's server, for people without their own.
/// Nothing here touches the network or the real Keychain.
final class SharedGeminiKeyTests: XCTestCase {
    private typealias AI = AIFoodEstimator

    /// The server, the Keychain and the clock, all pretend.
    private final class World: @unchecked Sendable {
        private let lock = NSLock()
        private var _kept: SharedGeminiKey.Kept?
        private var _requests: [URLRequest] = []
        private var _now = Date(timeIntervalSince1970: 1_800_000_000)
        private var _answer: Result<(Int, String), URLError> = .success((200, #"{"key":"shared-key-one"}"#))

        var kept: SharedGeminiKey.Kept? { get { lock.withLock { _kept } } set { lock.withLock { _kept = newValue } } }
        var requests: [URLRequest] { lock.withLock { _requests } }
        var now: Date { get { lock.withLock { _now } } set { lock.withLock { _now = newValue } } }
        var answer: Result<(Int, String), URLError> { get { lock.withLock { _answer } } set { lock.withLock { _answer = newValue } } }

        func gives(_ key: String) { answer = .success((200, #"{"key":"\#(key)"}"#)) }

        /// A new one is the app opened again: same Keychain, fresh memory.
        func launch() -> SharedGeminiKey {
            SharedGeminiKey(fetch: { [self] request in
                lock.withLock { _requests.append(request) }
                try await Task.sleep(for: .milliseconds(20))
                let (status, body) = try answer.get()
                return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            }, vault: .init(load: { [self] in kept }, save: { [self] in kept = $0 }), now: { [self] in now })
        }
    }

    private let world = World()
    private var savedOwn: Any?, savedOn: Any?

    override func setUp() {
        savedOwn = UserDefaults.standard.object(forKey: AI.apiKeyKey)
        savedOn = UserDefaults.standard.object(forKey: AI.onKey)
        UserDefaults.standard.removeObject(forKey: AI.apiKeyKey)
        UserDefaults.standard.removeObject(forKey: AI.onKey)
        SharedGeminiKey.shared = world.launch()
    }

    override func tearDown() {
        UserDefaults.standard.set(savedOwn, forKey: AI.apiKeyKey)
        UserDefaults.standard.set(savedOn, forKey: AI.onKey)
        SharedGeminiKey.shared = SharedGeminiKey()
    }

    private func isNoKey(_ error: Error) -> Bool { if case AI.EstimatorError.noKey = error { true } else { false } }

    func testOwnKeyWinsAndNothingIsAsked() async throws {
        UserDefaults.standard.set("  my-own-key ", forKey: AI.apiKeyKey)
        let used = try await AI.withKey { $0 }
        XCTAssertEqual(used, "my-own-key")
        XCTAssertTrue(world.requests.isEmpty)
    }

    func testFetchedOnceAndKept() async throws {
        let store = world.launch()
        // Several features at once share one request.
        let keys = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 { group.addTask { try await store.key() } }
            return try await group.reduce(into: Set<String>()) { $0.insert($1) }
        }
        XCTAssertEqual(keys, ["shared-key-one"])
        let later = try await world.launch().key()
        XCTAssertEqual(later, "shared-key-one")
        XCTAssertEqual(world.requests.count, 1)
    }

    func testTheRequestSaysNothingAboutAnyone() async throws {
        _ = try await world.launch().key()
        let request = try XCTUnwrap(world.requests.first)
        XCTAssertEqual(request.url?.path, "/v1/ai/key")
        XCTAssertNil(request.url?.query)
        XCTAssertEqual(request.allHTTPHeaderFields ?? [:], [:])
        XCTAssertNil(request.httpBody)
        XCTAssertFalse(request.httpShouldHandleCookies)
    }

    func testAskedAgainAfterADay() async throws {
        let store = world.launch()
        _ = try await store.key()
        world.gives("shared-key-two")
        world.now += 23 * 3600
        let same = try await store.key()
        XCTAssertEqual(same, "shared-key-one")
        world.now += 2 * 3600
        let new = try await store.key()
        XCTAssertEqual(new, "shared-key-two")
        XCTAssertEqual(world.requests.count, 2)
        XCTAssertEqual(world.kept?.key, "shared-key-two")
    }

    func testAChangedKeyWorksStraightAway() async throws {
        _ = try await AI.withKey { $0 }
        world.gives("shared-key-two")
        var tried: [String] = []
        let used = try await AI.withKey { key in
            tried.append(key)
            if key == "shared-key-one" { throw AI.EstimatorError.invalidKey(nil) }
            return key
        }
        XCTAssertEqual(used, "shared-key-two")
        XCTAssertEqual(tried, ["shared-key-one", "shared-key-two"])
    }

    func testABadKeyIsAskedAboutOnceNotForever() async throws {
        for _ in 0..<3 {
            do {
                _ = try await AI.withKey { _ in throw AI.EstimatorError.invalidKey("nope") }
                XCTFail("should have failed")
            } catch { if case AI.EstimatorError.invalidKey = error {} else { XCTFail("\(error)") } }
        }
        // The first fetch, and one look for something newer.
        XCTAssertEqual(world.requests.count, 2)
    }

    func testARejectedOwnKeyFallsBackAndStaysPut() async throws {
        UserDefaults.standard.set("my-old-key", forKey: AI.apiKeyKey)
        let used = try await AI.withKey { key in
            if key == "my-old-key" { throw AI.EstimatorError.invalidKey(nil) }
            return key
        }
        XCTAssertEqual(used, "shared-key-one")
        XCTAssertEqual(AI.ownKey, "my-old-key")
    }

    func testServerDownUsesTheLastKey() async throws {
        world.kept = .init(key: "shared-key-old", at: world.now - 3 * 86_400)
        world.answer = .failure(URLError(.cannotConnectToHost))
        let store = world.launch()
        for _ in 0..<3 {
            let key = try await store.key()
            XCTAssertEqual(key, "shared-key-old")
        }
        // And it isn't asked on every request while it's down.
        XCTAssertEqual(world.requests.count, 1)
        world.gives("shared-key-two")
        world.now += SharedGeminiKey.pause + 1
        let back = try await store.key()
        XCTAssertEqual(back, "shared-key-two")
    }

    func testServerDownWithNoKeySaysSo() async throws {
        for answer: Result<(Int, String), URLError> in [.failure(URLError(.timedOut)), .success((429, "")), .success((200, "<html>"))] {
            world.answer = answer
            do { _ = try await world.launch().key(); XCTFail("no key to give") } catch { XCTAssertTrue(isNoKey(error), "\(error)") }
        }
        XCTAssertTrue(AI.EstimatorError.noKey.localizedDescription.contains("couldn't be reached"))
        // Trying again a moment later works once the server's back.
        let store = world.launch()
        _ = try? await store.key()
        world.gives("shared-key-one")
        let key = try await store.key()
        XCTAssertEqual(key, "shared-key-one")
    }

    func testNoConnectionIsNotBlamedOnTheKey() async {
        world.answer = .failure(URLError(.notConnectedToInternet))
        do { _ = try await world.launch().key(); XCTFail("offline") } catch { XCTAssertEqual((error as? AI.EstimatorError)?.isOffline, true) }
    }

    func testAKeyTakenDownIsForgotten() async {
        world.kept = .init(key: "shared-key-old", at: world.now - 2 * 86_400)
        world.answer = .success((404, ""))
        do { _ = try await world.launch().key(); XCTFail("taken down") } catch { XCTAssertTrue(isNoKey(error)) }
        XCTAssertNil(world.kept)
    }

    func testAIOffAsksForNothing() async {
        UserDefaults.standard.set(false, forKey: AI.onKey)
        do { _ = try await AI.withKey { $0 }; XCTFail("AI is off") } catch {
            if case AI.EstimatorError.turnedOff = error {} else { XCTFail("\(error)") }
        }
        XCTAssertTrue(world.requests.isEmpty)
    }

    func testTheShareSheetGetsOnlyAPersonsOwnKey() async throws {
        let store = SharedSettings.store, before = store.object(forKey: AI.apiKeyKey)
        defer { store.set(before, forKey: AI.apiKeyKey) }
        _ = try await AI.withKey { $0 }
        store.set("left by an older version", forKey: AI.apiKeyKey)
        SharedSettings.publish(restrictions: nil)
        XCTAssertNil(store.string(forKey: AI.apiKeyKey))
        UserDefaults.standard.set("my-own-key", forKey: AI.apiKeyKey)
        SharedSettings.publish(restrictions: nil)
        XCTAssertEqual(store.string(forKey: AI.apiKeyKey), "my-own-key")
        UserDefaults.standard.set(false, forKey: AI.onKey)
        SharedSettings.publish(restrictions: nil)
        XCTAssertNil(store.string(forKey: AI.apiKeyKey))
    }

    func testNoGeminiKeyShipsInTheApp() {
        let secrets = Bundle.main.url(forResource: "Secrets", withExtension: "plist").flatMap { NSDictionary(contentsOf: $0) }
        XCTAssertNil(secrets?["GeminiAPIKey"])
    }
}
