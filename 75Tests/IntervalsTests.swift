import SwiftData
import XCTest
@testable import _5

/// Answers in place of Intervals.icu, and keeps what it was asked.
private final class FakeServer: URLProtocol {
    struct Ask { let method: String, path: String, auth: String?, body: [String: Any] }
    nonisolated(unsafe) static var asks: [Ask] = []
    nonisolated(unsafe) static var answer: (Ask) -> (Int, String) = { _ in (200, "[]") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&buffer, maxLength: 4096), n > 0 { data.append(buffer, count: n) }
        }
        let ask = Ask(method: request.httpMethod ?? "", path: request.url?.path ?? "", auth: request.value(forHTTPHeaderField: "Authorization"),
                      body: (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
        let (code, text) = DispatchQueue.main.sync { Self.asks.append(ask); return Self.answer(ask) }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class IntervalsTests: XCTestCase {
    private var container: ModelContainer!
    private var plan: Plan!
    private var profile: UserProfile!
    private let intervals = Intervals.shared
    private let today = Calendar.current.startOfDay(for: Date())

    override func setUp() async throws {
        let schema = Schema([
            UserProfile.self, Plan.self, DayLog.self, WorkoutLog.self, FoodLog.self, PhotoEntry.self,
            WorkoutPreset.self, PresetExercise.self, SetLog.self, WorkoutScheduleEntry.self, Supplement.self,
            MeasurementLog.self, LabResult.self, SavedMeal.self, SavedMealItem.self, PlannedWorkout.self,
            SweatTest.self, CycleEntry.self, MealSlot.self, CustomExercise.self,
            MealAssignment.self, PrepSession.self, PreparedBatch.self, GroceryPurchase.self,
            GroceryExtra.self, MealPlanWindow.self
        ])
        container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
        plan = Plan(startDate: day(-30), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 0, proteinTargetGrams: 140)
        profile = UserProfile(birthDate: day(-12000), heightInches: 70, sex: .male, activityLevel: .moderate, mode: .athlete)
        container.mainContext.insert(plan)
        container.mainContext.insert(profile)
        intervals.forget()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeServer.self]
        intervals.session = URLSession(configuration: config)
        intervals.testCredential = .key("abc")
        FakeServer.asks = []
        serve()
    }

    override func tearDown() async throws {
        intervals.forget()
        intervals.testCredential = nil
        intervals.session = .shared
    }

    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: today)! }
    private func key(_ offset: Int) -> String { DayKey.string(day(offset)) }

    /// `posted` events are given ids from 900 and listed from then on.
    private func serve(events: [String] = [], activities: String = "[]", wellness: String = "[]") {
        var held = events, next = 900
        FakeServer.answer = { ask in
            switch (ask.method, ask.path.components(separatedBy: "/").last ?? "") {
            case ("GET", "events"): return (200, "[\(held.joined(separator: ","))]")
            case ("GET", "activities"): return (200, activities)
            case ("GET", "wellness"): return (200, wellness)
            case ("POST", "events"):
                next += 1
                var made = ask.body
                made["id"] = next
                let text = String(data: try! JSONSerialization.data(withJSONObject: made), encoding: .utf8)!
                held.append(text)
                return (200, text)
            case ("DELETE", let id):
                held.removeAll { $0.contains("\"id\":\(id)") }
                return (200, "{}")
            default: return (200, "{}")
            }
        }
    }

    private func ride(id: Int = 5, name: String = "Tempo Ride") -> String {
        #"{"id":\#(id),"start_date_local":"\#(key(1))T06:30:00","category":"WORKOUT","type":"Ride","name":"\#(name)","description":"- 60m 80%","moving_time":5400,"distance":48280,"icu_training_load":95,"workout_doc":{"steps":[]}}"#
    }

    func testReadsAPlannedSession() throws {
        let event = try IntervalsAPI.decoder.decode(IntervalsAPI.Event.self, from: Data(ride().utf8))
        let (id, w) = try XCTUnwrap(Intervals.read(event))
        XCTAssertEqual(id, "icu-5")
        XCTAssertEqual([w.minutes, w.hour, w.minute], [90, 6, 30])
        XCTAssertEqual(w.category, .cardio)
        XCTAssertEqual(w.tss, 95)
        XCTAssertEqual(w.distanceMiles ?? 0, 30, accuracy: 0.01)
        XCTAssertEqual(w.date, day(1))

        var note = event
        note.category = "NOTE"
        XCTAssertNil(Intervals.read(note))
        var off = event
        off.name = "Rest Day"
        XCTAssertNil(Intervals.read(off))
    }

    func testSyncBringsThePlanAndFollowsIt() async throws {
        serve(events: [ride(), #"{"nonsense":true}"#])
        let result = try await intervals.sync(plan: plan)
        XCTAssertEqual(result.added, 1)
        XCTAssertEqual(plan.sessions(on: day(1)).map(\.sourceName), ["Intervals.icu"])
        XCTAssertEqual(FakeServer.asks.first?.auth, "Basic " + Data("API_KEY:abc".utf8).base64EncodedString())

        serve()
        _ = try await intervals.sync(plan: plan)
        XCTAssertTrue(plan.sessions(on: day(1)).isEmpty, "deleted there, gone here")
    }

    func testTheSameSessionInTrainingPeaksShowsOnce() async throws {
        plan.plannedWorkouts.append(PlannedWorkout(date: day(1), name: "Tempo Ride", minutes: 90, hour: 7, minute: 0, category: .cardio,
                                                   intensity: .moderate, source: "trainingpeaks", externalID: "tp-1"))
        serve(events: [ride()])
        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(plan.plannedWorkouts.count, 2, "both kept")
        XCTAssertEqual(plan.sessions(on: day(1)).count, 1)
    }

    func testAFinishedActivityCountsOnceWithHealth() async throws {
        let noon = Calendar.current.date(bySettingHour: 0, minute: 5, second: 0, of: day(-1))!
        plan.record(RecordedWorkout(id: "health-1", name: "Running", start: noon, minutes: 40, category: .cardio))
        let activities = """
        [{"id":"i77","start_date_local":"\(key(-1))T00:06:00","type":"Run","name":"Morning","moving_time":2340,"distance":8046.7,"average_heartrate":151,"source":"GARMIN_CONNECT","device_name":"Garmin Forerunner 265"},
         {"id":"i78","start_date_local":"\(key(-2))T07:00:00","type":"WeightTraining","moving_time":2700,"source":"GARMIN_CONNECT"},
         {"id":"123","start_date_local":"\(key(-2))T18:00:00","source":"STRAVA","_note":"not available"}]
        """
        serve(activities: activities)
        _ = try await intervals.sync(plan: plan)
        _ = try await intervals.sync(plan: plan)
        let run = try XCTUnwrap(plan.dayLog(on: day(-1)))
        XCTAssertEqual(run.workouts.count, 1)
        XCTAssertEqual(run.workouts.first?.recordedHeartRate, 151, "what Health lacked is filled in")
        XCTAssertEqual(plan.dayLog(on: day(-2))?.workouts.map(\.category), [.strength])

        // Deleted here stays deleted.
        let lift = try XCTUnwrap(plan.dayLog(on: day(-2)))
        plan.deleteWorkout(try XCTUnwrap(lift.workouts.first), from: lift)
        _ = try await intervals.sync(plan: plan)
        XCTAssertTrue(lift.workouts.isEmpty)
    }

    func testSendsTheDayPlanAndFollowsChanges() async throws {
        UserDefaults.standard.set(true, forKey: Intervals.sendPlanKey)
        serve(events: [ride()])
        let mine = PlannedWorkout(date: day(2), name: "Easy Run", minutes: 40, hour: 7, minute: 15, category: .cardio, intensity: .easy)
        plan.plannedWorkouts.append(mine)
        _ = try await intervals.sync(plan: plan)
        func asks(_ method: String) -> [FakeServer.Ask] { FakeServer.asks.filter { $0.method == method } }
        XCTAssertEqual(asks("POST").count, 1, "the imported ride isn't sent back")
        let sent = try XCTUnwrap(asks("POST").first?.body)
        XCTAssertEqual(sent["type"] as? String, "Run")
        XCTAssertEqual(sent["moving_time"] as? Int, 2400)
        XCTAssertEqual(sent["start_date_local"] as? String, "\(key(2))T07:15:00")
        XCTAssertEqual(sent["description"] as? String, "- 40m Z2 HR")

        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(asks("POST").count, 1, "nothing changed, nothing sent")
        XCTAssertEqual(asks("PUT").count, 0)
        XCTAssertEqual(plan.sessions(on: day(2)).count, 1, "it doesn't come back as an import")

        mine.minutes = 55
        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(asks("PUT").map(\.path), ["/api/v1/athlete/0/events/901"])

        UserDefaults.standard.set(false, forKey: Intervals.sendPlanKey)
        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(asks("DELETE").map(\.path), ["/api/v1/athlete/0/events/901"], "switched off takes it back")
    }

    func testDeletedThereIsNotSentAgain() async throws {
        UserDefaults.standard.set(true, forKey: Intervals.sendPlanKey)
        plan.plannedWorkouts.append(PlannedWorkout(date: day(2), name: "Easy Run", minutes: 40, hour: 7, minute: 15, category: .cardio, intensity: .easy))
        _ = try await intervals.sync(plan: plan)
        serve()
        _ = try await intervals.sync(plan: plan)
        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(FakeServer.asks.filter { $0.method == "POST" }.count, 1)
        XCTAssertEqual(plan.sessions(on: day(2)).count, 1, "still on the Day Plan")
    }

    func testABadKeySaysSo() async {
        FakeServer.answer = { _ in (401, "") }
        do { _ = try await intervals.sync(plan: plan); XCTFail("should fail") } catch { XCTAssertEqual(error as? IntervalsAPI.Problem, .signedOut) }
        XCTAssertNotNil(intervals.problem)
    }

    func testWeightFillsOnlyEmptyDays() async throws {
        ensureDay(plan: plan, date: day(-1)).weight = 181
        serve(wellness: #"[{"id":"\#(key(-1))","weight":80,"ctl":40,"atl":50},{"id":"\#(key(-2))","weight":81.5,"sleepSecs":27000}]"#)
        _ = try await intervals.sync(plan: plan)
        XCTAssertEqual(plan.dayLog(on: day(-1))?.weight, 181)
        XCTAssertEqual(plan.dayLog(on: day(-2))?.weight ?? 0, 179.7, accuracy: 0.05)
        plan.dayLog(on: day(-2))?.weight = nil
        _ = try await intervals.sync(plan: plan)
        XCTAssertNil(plan.dayLog(on: day(-2))?.weight, "cleared stays cleared")
    }

    func testTheDayIsSentInTheirUnits() {
        let log = DayLog(date: today)
        log.waterOunces = 100
        log.weight = 180
        log.foods.append(FoodLog(name: "Rice bowl", calories: 600, proteinGrams: 30, grams: 400, source: "custom", meal: .lunch,
                                 facts: NutritionFacts(carbsGrams: 80, fatGrams: 15)))
        let body = Intervals.body(of: log)
        XCTAssertEqual(body["hydrationVolume"] as? Double, 2.96)
        XCTAssertEqual(body["weight"] as? Double, 81.6)
        XCTAssertEqual(body["kcalConsumed"] as? Int, 600)
        XCTAssertEqual(body["carbohydrates"] as? Int, 80)
        XCTAssertNil(Intervals.body(of: log, borrowedWeight: 180)["weight"], "their own weigh-in isn't sent back")
        XCTAssertTrue(Intervals.body(of: DayLog(date: today)).isEmpty)
    }

    func testRouteFromEitherShape() throws {
        func read(_ latlng: String) throws -> WorkoutRecording {
            let json = #"[{"type":"time","data":[0,10,20]},\#(latlng),{"type":"heartrate","data":[120,null,140]},{"type":"altitude","data":[10,12,15]}]"#
            return Intervals.recording(try JSONDecoder().decode([IntervalsAPI.Stream].self, from: Data(json.utf8)), start: today, source: "x")
        }
        for shape in [#"{"type":"latlng","data":[45.1,null,45.3],"data2":[-93.1,null,-93.3]}"#, #"{"type":"latlng","data":[[45.1,-93.1],null,[45.3,-93.3]]}"#] {
            let r = try read(shape)
            XCTAssertEqual(r.route.map(\.coordinate.longitude), [-93.1, -93.3])
            XCTAssertEqual(r.route.last?.timestamp, today.addingTimeInterval(20))
            XCTAssertEqual(r.beats.map(\.bpm), [120, 140])
        }
    }

    func testStrengthStepsHaveALengthEach() {
        let squat = PresetExercise(name: "Back Squat 5x5", sets: 5, reps: 5)
        let session = TrainingSession(PlannedWorkout(date: today, name: "Lower", minutes: 45, hour: 17, minute: 0, category: .strength, intensity: .moderate))
        XCTAssertEqual(IntervalsOutgoing.type(of: session), "WeightTraining")
        XCTAssertTrue(IntervalsOutgoing.steps(session, exercises: [squat]).hasSuffix("- Back Squat x 9m"))
    }

    func testSignInProof() {
        // The example in RFC 7636.
        XCTAssertEqual(IntervalsSignIn.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        XCTAssertTrue((43...128).contains(IntervalsSignIn.verifier().count))
        XCTAssertFalse(IntervalsSignIn.isAvailable, "turn on once the client ID is real")
    }

    // MARK: Coaching

    private func session(_ intensity: WorkoutIntensity, tss: Double? = nil) -> TrainingSession {
        TrainingSession(PlannedWorkout(date: today, name: "Threshold 3x12", minutes: 60, hour: 18, minute: 0, category: .cardio, intensity: intensity, tss: tss))
    }

    private func advise(_ fitness: Double, _ fatigue: Double, ramp: Double? = 3, sessions: [TrainingSession] = [], ahead: [LoadDay] = [],
                        recovery: Recovery = Recovery(), losing: Bool = false, on date: Date? = nil) -> TrainingCoach.Advice? {
        TrainingCoach.advise((0..<30).reversed().map { back in
            LoadDay(date: Calendar.current.date(byAdding: .day, value: -back, to: date ?? today)!, fitness: fitness, fatigue: fatigue, ramp: ramp)
        }, ahead: ahead, today: sessions,
                             recovery: recovery, losingWeight: losing)
    }

    func testAdviceFollowsForm() {
        XCTAssertNil(advise(50, 50, on: day(-5)), "nothing recent")
        XCTAssertEqual(advise(5, 9)?.title, "Getting a baseline")
        let tired = advise(50, 70, sessions: [session(.hard)], losing: true)
        XCTAssertEqual(tired?.mood, .tired)
        XCTAssertEqual(tired?.aboutToday, true)
        XCTAssertTrue(tired?.line.contains("maintenance") ?? false)
        XCTAssertEqual(advise(50, 45, sessions: [session(.hard)])?.title, "A good day to go hard")
        XCTAssertEqual(advise(50, 58)?.title, "Building well")
        XCTAssertEqual(advise(50, 55, ramp: 9)?.title, "Building fast")
        let heavy = TrainingCoach.ahead(from: LoadDay(date: today, fitness: 50, fatigue: 55), loads: [200, 200, 0])
        XCTAssertEqual(advise(50, 55, ahead: heavy)?.title, "A big week ahead")
        let rough = Recovery(resting: Dictionary(uniqueKeysWithValues: (0..<14).map { (day(-$0), $0 == 0 ? 58.0 : 48.0) }))
        XCTAssertEqual(advise(50, 48, sessions: [session(.hard)], recovery: rough)?.title, "Check in before you go hard")
    }

    /// Nothing about the coaching needs Intervals.icu.
    func testSteadyWorksOutFitnessByItself() throws {
        intervals.testCredential = nil
        XCTAssertNil(TrainingCoach.read(plan: plan, profile: profile), "nothing logged, nothing said")
        for back in 0..<30 {
            let log = ensureDay(plan: plan, date: day(-back))
            log.workouts.append(WorkoutLog(name: "Ride", minutes: back < 5 ? 150 : 60, outdoor: true, category: .cardio))
        }
        let read = try XCTUnwrap(TrainingCoach.read(plan: plan, profile: profile))
        XCTAssertFalse(read.fromIntervals)
        XCTAssertEqual(read.days.count, 30)
        XCTAssertGreaterThan(try XCTUnwrap(read.days.last).fatigue, try XCTUnwrap(read.days.last).fitness)
        XCTAssertEqual(read.advice.mood, .tired)

        for log in plan.days where log.date < day(-6) { log.workouts.removeAll() }
        XCTAssertEqual(TrainingCoach.read(plan: plan, profile: profile)?.advice.mood, .learning, "a week isn't enough")
        profile.mode = .weightLoss
        XCTAssertNil(TrainingCoach.read(plan: plan, profile: profile))
    }

    func testTheirNumbersTakeOverWhileCurrent() async throws {
        ensureDay(plan: plan, date: day(-1)).workouts.append(WorkoutLog(name: "Ride", minutes: 60, outdoor: true, category: .cardio))
        UserDefaults.standard.set(true, forKey: Intervals.connectedKey)
        serve(wellness: #"[{"id":"\#(key(0))","ctl":60,"atl":70}]"#)
        _ = try await intervals.sync(plan: plan)
        XCTAssertTrue(TrainingCoach.days(plan: plan).fromIntervals)
        XCTAssertFalse(TrainingCoach.days(plan: plan, now: day(4)).fromIntervals, "gone stale, so Steady's own")
    }

    func testLoadUsesThePlanThenAGuess() {
        XCTAssertEqual(TrainingCoach.load(of: session(.hard, tss: 95)), 95)
        XCTAssertEqual(TrainingCoach.load(of: session(.easy)), 40)
    }
}
