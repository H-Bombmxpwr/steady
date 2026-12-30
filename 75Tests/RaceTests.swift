import SwiftData
import XCTest
@testable import _5

/// Every distance, with little time, the usual time, and plenty.
final class RaceEngineTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }

    private func goal(_ distance: RaceDistance, weeks: Int, weekly: Double = 12, longest: Double = 5, days: Int = 4, seconds: Int? = nil) -> RaceGoal {
        let day = cal.date(byAdding: .day, value: weeks * 7 - 1, to: today)!
        return RaceGoal(distance: distance, date: cal.date(bySettingHour: 8, minute: 0, second: 0, of: day)!, goalSeconds: seconds,
                        daysPerWeek: days, weeklyMiles: weekly, longestMiles: longest, start: today)
    }

    private func everyGoal(_ body: (RaceGoal, String) -> Void) {
        for distance in RaceDistance.allCases {
            for weeks in [1, 2, 3, 5, distance.usualWeeks, 30, 52] {
                for (weekly, longest) in [(0.0, 0.0), (6, 2), (15, 6), (60, 18)] {
                    for days in 3...6 {
                        for seconds in [nil, Int(distance.miles * 8 * 60)] {
                            body(goal(distance, weeks: weeks, weekly: weekly, longest: longest, days: days, seconds: seconds),
                                 "\(distance) \(weeks) wk, \(weekly)/\(longest) mi, \(days) days, \(seconds.map(String.init) ?? "finish")")
                        }
                    }
                }
            }
        }
    }

    func testEveryPlanIsSafeAndEndsOnTheRace() {
        everyGoal { goal, name in
            let weeks = RaceEngine.weeks(goal)
            XCTAssertEqual(weeks.last?.end, goal.day, name)
            XCTAssertEqual(weeks.last?.phase, .taper, name)
            XCTAssertEqual(weeks.flatMap(\.runs).filter { $0.kind == .race }.map(\.date), [goal.day], name)
            var biggest = 0.0, longest = max(goal.longestMiles, 1.5)
            for (i, week) in weeks.enumerated() {
                XCTAssertEqual(week.start.days(to: week.end), 6, name)
                if i > 0 { XCTAssertEqual(weeks[i - 1].end.days(to: week.start), 1, name) }
                if i > 0, biggest > 0 { XCTAssertLessThanOrEqual(week.miles, max(biggest * 1.3, biggest + 3), "\(name), week \(i): too big a step") }
                biggest = max(biggest, week.miles)
                XCTAssertEqual(Set(week.runs.map(\.date)).count, week.runs.count, "\(name): two runs in a day")
                XCTAssertLessThanOrEqual(week.runs.count, goal.daysPerWeek + 1, name)
                for run in week.runs where run.kind != .race {
                    XCTAssertTrue(week.contains(run.date) && run.date >= goal.start, name)
                    XCTAssertGreaterThanOrEqual(run.date.days(to: goal.day), 1, name)
                    XCTAssertLessThanOrEqual(run.minutes, goal.longestMiles >= 18 ? 200 : Int(goal.distance.longRunMinutes) + 5, name)
                    XCTAssertTrue(Sport.named(in: run.name).contains(.run), run.name)
                }
                if let long = week.runs.first(where: { $0.kind == .long }) {
                    XCTAssertLessThanOrEqual(long.miles, max(longest * 1.1, longest + 0.5) + 0.11, "\(name), week \(i): long run jumps")
                    longest = max(longest, long.miles)
                }
                let hard = week.runs.filter { $0.isHard || $0.kind == .long }.map(\.date).sorted()
                for (a, b) in zip(hard, hard.dropFirst()) { XCTAssertGreaterThanOrEqual(a.days(to: b), 2, "\(name): hard days back to back") }
            }
            let races = weeks.last!.runs.filter { $0.kind != .race }
            XCTAssertTrue(races.allSatisfy { $0.date.days(to: goal.day) >= 3 && $0.minutes <= 45 }, "\(name): race week")
        }
    }

    func testPhasesComeInOrderWithEasierWeeks() {
        for distance in RaceDistance.allCases {
            let weeks = RaceEngine.weeks(goal(distance, weeks: distance.usualWeeks, weekly: 20, longest: 8))
            XCTAssertEqual(weeks.count, distance.usualWeeks)
            let order: [RacePhase] = [.base, .build, .peak, .taper]
            let at = weeks.map { order.firstIndex(of: $0.phase)! }
            XCTAssertEqual(at, at.sorted())
            XCTAssertEqual(Set(at).count, 4, "\(distance) skips a phase")
            XCTAssertTrue(weeks.contains(where: \.isEasier))
            XCTAssertFalse(weeks.last { $0.phase == .peak }!.isEasier, "the last week before the taper is a big one")
        }
    }

    /// 41 to 60% off over the last two weeks is what the studies used.
    func testTheTaper() {
        for distance in RaceDistance.allCases {
            let loads = RaceEngine.loads(goal(distance, weeks: 20, weekly: 30, longest: 12), weeks: 20)
            let top = loads.filter { $0.phase != .taper }.map(\.miles).max()!
            let taper = loads.filter { $0.phase == .taper }.map(\.miles)
            XCTAssertEqual(taper.count, distance.taperWeeks)
            let cut = 1 - taper.suffix(2).reduce(0, +) / Double(taper.suffix(2).count) / top
            XCTAssertTrue((0.41...0.6).contains(cut), "\(distance): \(cut)")
        }
    }

    func testNewRunnersWalkAndTheTextSaysHowMuch() throws {
        let new = goal(.fiveK, weeks: 8, weekly: 0, longest: 0)
        let runs = RaceEngine.weeks(new).flatMap(\.runs)
        let first = try XCTUnwrap(runs.first)
        for run in runs.filter({ $0.name.contains("Walk") }) {
            let mix = try XCTUnwrap(WorkoutText.runWalk(in: run.name + "\n" + run.details), run.details)
            XCTAssertTrue(run.details.hasPrefix("\(Int(mix.run)) min run / \(Int(mix.walk)) min walk"), run.details)
            XCTAssertEqual(mix.total, Double(run.minutes), run.details)
        }
        XCTAssertTrue(first.details.hasPrefix("1 min run / 2 min walk"))
        XCTAssertFalse(runs.contains(where: \.isHard) && runs.first(where: \.isHard)!.date < runs.last { $0.name == "Easy Run/Walk" }!.date)
        XCTAssertTrue(runs.contains { $0.name == "Easy Run" }, "and get to running all the way")
        let experienced = RaceEngine.weeks(goal(.half, weeks: 14, weekly: 20, longest: 8)).flatMap(\.runs)
        XCTAssertFalse(experienced.contains { $0.details.localizedCaseInsensitiveContains("walk") })
    }

    /// Written as steps, so Intervals.icu and the watch get them right.
    func testHardRunsAddUp() {
        everyGoal { goal, name in
            for run in RaceEngine.weeks(goal).flatMap(\.runs) where run.details.hasPrefix("- ") {
                XCTAssertEqual(WorkoutText.minutes(in: run.details), run.minutes, "\(name): \(run.details)")
            }
        }
    }

    func testIsThereTime() {
        let start = Date()
        let marathon = RaceEngine.check(goal(.marathon, weeks: 6, weekly: 0, longest: 0))
        XCTAssertEqual(marathon.fit, .tooSoon)
        XCTAssertGreaterThan(marathon.from!, cal.date(byAdding: .day, value: 25 * 7, to: start)!)
        XCTAssertNil(marathon.instead, "six weeks from nothing isn't enough for any of them")
        XCTAssertEqual(RaceEngine.check(goal(.marathon, weeks: 9, weekly: 0, longest: 0)).instead, .fiveK)
        XCTAssertEqual(RaceEngine.check(goal(.marathon, weeks: 8, weekly: 20, longest: 7)).instead, .half)
        for distance in RaceDistance.allCases {
            XCTAssertEqual(RaceEngine.check(goal(distance, weeks: distance.weeksFromScratch, weekly: 0, longest: 0)).fit, .ready, "\(distance) from nothing")
            XCTAssertEqual(RaceEngine.check(goal(distance, weeks: distance.usualWeeks, weekly: 20, longest: 7)).fit, .ready, "\(distance), usual")
            XCTAssertEqual(RaceEngine.check(goal(distance, weeks: 1, weekly: 50, longest: 18)).fit, .ready, "already fit")
            let late = RaceEngine.check(goal(distance, weeks: 2, weekly: 0, longest: 0))
            XCTAssertEqual(late.fit, .tooSoon)
            var moved = goal(distance, weeks: 2, weekly: 0, longest: 0)
            moved.date = late.from!
            XCTAssertEqual(RaceEngine.check(moved).fit, .ready, "the day it offers is one that works")
        }
    }

    func testARaceFarOffWaits() {
        let weeks = RaceEngine.weeks(goal(.fiveK, weeks: 52, weekly: 20, longest: 8))
        XCTAssertEqual(weeks.count, 8)
        XCTAssertGreaterThan(weeks[0].start, today)
    }

    func testRaceTodayAndYesterday() {
        XCTAssertEqual(RaceEngine.weeks(goal(.half, weeks: 1)).count, 1)
        var g = goal(.half, weeks: 1)
        g.date = Date()
        XCTAssertEqual(RaceEngine.weeks(g).flatMap(\.runs).map(\.kind), [.race])
        g.date = cal.date(byAdding: .day, value: -1, to: Date())!
        XCTAssertEqual(RaceEngine.weeks(g), [])
    }

    func testFood() {
        let half = goal(.half, weeks: 10), weeks = RaceEngine.weeks(half)
        func needs(_ left: Int) -> RaceNeeds? { RaceFood.needs(half, weeks: weeks, on: cal.date(byAdding: .day, value: -left, to: half.day)!) }
        XCTAssertNil(needs(60))
        XCTAssertEqual(needs(20), RaceNeeds(noDeficit: true))
        XCTAssertNil(needs(3)?.carbsPerKg)
        XCTAssertEqual(needs(2)?.carbsPerKg, 10)
        XCTAssertEqual(needs(1)?.carbsPerKg, 10)
        XCTAssertEqual(needs(0)?.carbsPerKg, 7)
        XCTAssertNil(needs(-1))
        XCTAssertFalse(RaceFood.loads(goal(.fiveK, weeks: 8)))
        XCTAssertFalse(RaceFood.loads(goal(.half, weeks: 8, seconds: 85 * 60)), "under 90 minutes")
        XCTAssertNil(RaceFood.perHour(30))
        XCTAssertEqual(RaceFood.perHour(120), 30...60)
        XCTAssertEqual(RaceFood.perHour(240), 60...90)
        // The session's own fuel line agrees with the race's.
        for minutes in [80, 127, 149, 151, 300] {
            let fuel = FuelingEngine.plan(category: .cardio, intensity: .hard, minutes: minutes, bodyweightLbs: 154)
            XCTAssertTrue(RaceFood.perHour(Double(minutes))!.contains(fuel.carbsPerHour), "\(minutes) min: \(fuel.carbsPerHour)")
        }
        XCTAssertTrue(RaceFood.plan(half, weightLbs: 154.3)[0].what.hasPrefix("700–840 g"))
    }
}

/// The race on a real plan: writing runs, and never touching anyone else's.
final class RacePlanTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
    private func weekday(_ n: Int) -> Int { cal.component(.weekday, from: day(n)) }

    private var container: ModelContainer!
    private var plan: Plan!
    private var profile: UserProfile!

    @MainActor override func setUp() {
        super.setUp()
        container = try! ModelContainer(for: PersistenceController.shared.container.schema,
                                        configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        plan = Plan(startDate: day(-40), startingWeight: 154, goalWeight: 150, paceLbsPerWeek: 0, proteinTargetGrams: 120)
        plan.eatAtMaintenance = true
        profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -30, to: Date())!, heightInches: 68, sex: .female, activityLevel: .moderate, mode: .athlete)
        container.mainContext.insert(plan)
        container.mainContext.insert(profile)
    }

    /// The race is on the long run's weekday, `weeks` from today.
    private func goal(_ distance: RaceDistance = .half, weeks: Int = 12) -> RaceGoal {
        RaceGoal(distance: distance, date: cal.date(bySettingHour: 9, minute: 0, second: 0, of: day(weeks * 7))!,
                 daysPerWeek: 4, longRunDay: weekday(0), weeklyMiles: 15, longestMiles: 6, start: today)
    }
    private var runs: [PlannedWorkout] { plan.plannedWorkouts.filter(\.isFromRace).sorted { $0.date < $1.date } }
    private func contents() -> [String] { plan.plannedWorkouts.map { "\($0.source) \($0.fingerprint)" }.sorted() }
    @MainActor private func save() { try! container.mainContext.save() }
    @discardableResult private func log(_ n: Int, _ name: String, minutes: Int, miles: Double? = nil) -> WorkoutLog {
        let w = WorkoutLog(name: name, minutes: minutes, category: .cardio)
        w.recordedMiles = miles
        ensureDay(plan: plan, date: day(n)).workouts.append(w)
        return w
    }

    @MainActor func testRunsAreWrittenAndAreNotImports() {
        XCTAssertGreaterThan(plan.setRace(goal()), 40)
        save()
        let run = runs[0], session = TrainingSession(run)
        XCTAssertFalse(run.isImported)
        XCTAssertEqual(session.origin, .planned)
        XCTAssertNil(session.sourceName)
        XCTAssertTrue(plan.canMove(session))
        plan.buildImportedWorkouts()
        XCTAssertTrue(plan.presets.isEmpty, "no library workouts for them")
        for source in ["trainingpeaks", "intervals"] { plan.disconnectCalendar(source: source) }
        XCTAssertFalse(runs.isEmpty)
        let race = plan.sessions(on: goal().day)
        XCTAssertEqual(race.map(\.name), ["Race Day: Half marathon"])
        XCTAssertEqual(race[0].hour, 9)
        XCTAssertEqual(IntervalsOutgoing.type(of: race[0]), "Run")
        XCTAssertFalse(IntervalsOutgoing.week(of: plan, includingImported: false).items.isEmpty)
    }

    @MainActor func testLiftingStaysAndKeepsOffTheEveOfALongRun() {
        let eve = cal.component(.weekday, from: day(6)), mid = weekday(3)
        plan.schedule.append(WorkoutScheduleEntry(weekday: eve, name: "Gym", minutes: 45, hour: 17, category: .strength))
        plan.schedule.append(WorkoutScheduleEntry(weekday: mid, name: "Gym", minutes: 45, hour: 17, category: .strength))
        plan.schedule.append(WorkoutScheduleEntry(weekday: mid, name: "Morning Run", minutes: 30))
        plan.setRace(goal())
        save()
        for week in 1...10 {
            let gym = (0..<7).filter { plan.sessions(on: day(week * 7 + $0)).contains { $0.name == "Gym" } }
            XCTAssertEqual(gym.count, 2, "week \(week) lost a lift: \(gym)")
            XCTAssertFalse(gym.contains(6), "lifting the day before the long run")
            XCTAssertEqual(plan.sessions(on: day(week * 7 + 3)).filter { Sport.named(in: $0.name).contains(.run) }.count, 1, "one run, not two")
        }
        XCTAssertEqual(plan.sessions(on: day(100)).map(\.name).sorted(), plan.scheduledWorkouts(on: day(100)).map(\.name).sorted(), "after the race it's the weekly schedule")
        // Taking the goal away puts the week back as it was.
        plan.endRace(keepingRuns: false)
        save()
        XCTAssertEqual(plan.plannedWorkouts.count, 0)
        XCTAssertEqual(plan.sessions(on: day(13)).map(\.name), ["Gym"])
    }

    @MainActor func testRebuildingLeavesEverythingElseAlone() {
        let theirs = [
            PlannedWorkout(date: day(5), name: "Coach Run", source: "trainingpeaks", externalID: "tp"),
            PlannedWorkout(date: day(7), name: "Track Run", source: "coach:Sam", externalID: "c"),
            PlannedWorkout(date: day(9), name: "Parkrun", source: PlannedWorkout.friendsSource, externalID: "f"),
            PlannedWorkout(date: day(10), name: "Swim", source: "manual"),
            PlannedWorkout(date: day(14), name: WorkoutPreset.restDayName, minutes: 0, category: .mobility)
        ]
        plan.plannedWorkouts.append(contentsOf: theirs)
        plan.setRace(goal())
        save()
        for busy in [5, 7, 9, 14] { XCTAssertFalse(plan.plannedWorkouts(on: day(busy)).contains(where: \.isFromRace), "day \(busy) was taken") }

        let mine = runs.filter { $0.date > day(14) }
        mine[0].minutes += 10                                                         // edited
        plan.move(TrainingSession(mine[1]), from: mine[1].date, to: cal.date(byAdding: .day, value: 1, to: mine[1].date)!)
        mine[2].completedAt = Date()                                                  // finished
        ensureDay(plan: plan, date: mine[3].date).setWorkoutSkipped(mine[3].externalID!, true)
        ensureDay(plan: plan, date: mine[4].date).workouts.append({ let w = WorkoutLog(name: mine[4].name, minutes: 40, category: .cardio); w.scheduledKey = mine[4].externalID; return w }())
        save()
        let kept = mine[0...4].map(\.fingerprint) + theirs.map(\.fingerprint)
        plan.rebuildRace()
        plan.rebuildRace()
        save()
        let now = plan.plannedWorkouts.map(\.fingerprint)
        for print in kept { XCTAssertEqual(now.filter { $0 == print }.count, 1, print) }
        for date in Set(runs.map(\.date)) {
            XCTAssertEqual(plan.plannedWorkouts(on: date).filter(\.isFromRace).count, 1, "two on \(date)")
        }
        plan.endRace(keepingRuns: false)
        let left = plan.plannedWorkouts.map(\.fingerprint)
        for print in kept { XCTAssertTrue(left.contains(print), print) }
    }

    /// Tuesday's run went to Wednesday. A rebuild doesn't owe Tuesday another.
    @MainActor func testAMovedRunIsNotDoubledByARebuild() {
        plan.setRace(goal())
        save()
        let run = runs.first { $0.date > day(7) && plan.plannedWorkouts(on: cal.date(byAdding: .day, value: 1, to: $0.date)!).isEmpty }!
        let was = run.date, next = cal.date(byAdding: .day, value: 1, to: was)!
        XCTAssertTrue(plan.move(TrainingSession(run), from: was, to: next))
        plan.setRace(goal())
        save()
        XCTAssertEqual(plan.sessions(on: was).map(\.name), [])
        XCTAssertEqual(plan.plannedWorkouts(on: next).filter(\.isFromRace).count, 1)
    }

    @MainActor func testPushingBackKeepsTheRunsAndTheRace() {
        for scope in ScheduleShift.allCases {
            plan.setRace(goal())
            save()
            let first = runs.first { $0.date >= today }!, count = runs.count, was = first.date, id = first.externalID
            plan.pushBack(from: was, scope: scope)
            save()
            XCTAssertEqual(runs.count, count, "\(scope): copies instead of the runs")
            XCTAssertFalse(plan.plannedWorkouts(on: was).contains(where: \.isFromRace), "\(scope)")
            XCTAssertEqual(plan.sessions(on: goal().day).map(\.name), ["Race Day: Half marathon"], "\(scope): the race moved")
            if scope == .forever {
                XCTAssertEqual(plan.raceGoal?.longRunDay, weekday(1))
                XCTAssertTrue(runs.allSatisfy { $0.externalID == $0.fingerprint }, "a rebuild has to be able to change them")
            } else {
                XCTAssertTrue(runs.contains { $0.externalID == id && $0.date > was })
            }
            plan.plannedWorkouts.removeAll()
            plan.raceGoal = nil
            save()
        }
    }

    @MainActor func testSettingItTwiceIsTheSameAsOnce() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(6), name: "Gym", minutes: 45, category: .strength))
        plan.setRace(goal())
        save()
        let once = contents()
        plan.setRace(goal())
        save()
        XCTAssertEqual(contents(), once)
    }

    /// Friday's lift went to Thursday, and Thursday's run was edited, so
    /// Thursday stays. Friday's mustn't come back as well.
    @MainActor func testAMovedLiftIsNotDoubledByARebuild() {
        plan.schedule.append(WorkoutScheduleEntry(weekday: weekday(6), name: "Gym", minutes: 45, hour: 17, category: .strength))
        plan.setRace(goal())
        save()
        XCTAssertEqual((14..<21).filter { plan.sessions(on: day($0)).contains { $0.name == "Gym" } }, [19])
        plan.plannedWorkouts(on: day(19)).first(where: \.isFromRace)!.minutes += 5
        save()
        for _ in 0..<3 { plan.rebuildRace() }
        save()
        XCTAssertEqual((14..<21).filter { plan.sessions(on: day($0)).contains { $0.name == "Gym" } }, [19])
        XCTAssertEqual(plan.sessions(on: day(19)).filter { $0.name == "Gym" }.count, 1)
        XCTAssertEqual((21..<28).filter { plan.sessions(on: day($0)).contains { $0.name == "Gym" } }, [26])
    }

    @MainActor func testRunsFromACoachAreUsedInstead() {
        for week in 0..<11 { plan.plannedWorkouts.append(PlannedWorkout(date: day(week * 7 + 2), name: "Long Run", minutes: 60, source: "trainingpeaks", externalID: "l\(week)", distanceMiles: 6)) }
        plan.plannedWorkouts.append(PlannedWorkout(date: day(81), name: "Long Run", minutes: 130, source: "trainingpeaks", externalID: "late", distanceMiles: 12))
        XCTAssertEqual(plan.runsFromOthers().count, 12)
        var g = goal()
        g.writesRuns = false
        XCTAssertEqual(plan.setRace(g), 0)
        XCTAssertTrue(runs.isEmpty)
        let status = plan.raceStatus(plan.raceGoal!)
        XCTAssertEqual(status.phase, .base)
        XCTAssertEqual(RaceWeekBar.planned(plan, status.goal, status.weeks[2]), 6)
        XCTAssertTrue(plan.raceWarnings(status.goal).contains { $0.contains("race week") }, "\(plan.raceWarnings(status.goal))")
        XCTAssertNotNil(RaceFood.needs(status.goal, weeks: status.weeks, on: day(83))?.carbsPerKg)
        XCTAssertFalse(plan.shouldRebuildRace(status.goal, now: day(20)))
    }

    /// Two weeks off, then back: the plan starts from less, and owes nothing.
    @MainActor func testMissedWeeksAreNotCrammedIn() {
        var g = goal(weeks: 8)
        g.start = day(-28)
        plan.setRace(g, now: day(-28))
        save()
        let before = RaceEngine.weeks(plan.raceGoal!)
        for n in stride(from: -28, to: -12, by: 3) { log(n, "Easy Run", minutes: 40, miles: 4) }
        XCTAssertTrue(plan.shouldRebuildRace(plan.raceGoal!))
        let old = runs.filter { $0.date < today }.count
        plan.rebuildRace()
        save()
        let after = plan.raceGoal!
        XCTAssertEqual(after.weeklyMiles, 5, accuracy: 1.1, "what was really run, weeks off included")
        XCTAssertEqual(runs.filter { $0.date < today }.count, old, "what's behind stays as it was")
        XCTAssertEqual(after.past.count, 4)
        let status = plan.raceStatus(after)
        XCTAssertLessThan(status.weeks[1].miles, before[5].miles, "a smaller week than the one first planned")
        XCTAssertEqual(status.number?.of, before.count)
        XCTAssertFalse(plan.shouldRebuildRace(after), "asked once")
    }

    @MainActor func testWhatsBeingRunNow() {
        XCTAssertEqual(plan.runningNow(), RunningNow())
        log(-1, "Morning Run · Strava", minutes: 50, miles: 5)
        log(-4, "Easy Run", minutes: 33, miles: 3)
        log(-8, "Dog walk", minutes: 60, miles: 3)
        log(-9, "Ride", minutes: 60, miles: 15)
        log(-40, "Long Run", minutes: 200, miles: 20)
        let now = plan.runningNow()
        XCTAssertEqual(now.weeklyMiles, 2, accuracy: 0.01)
        XCTAssertEqual(now.longestMiles, 5)
        XCTAssertEqual(now.runs, 2)
        XCTAssertEqual(now.pace!, 11, accuracy: 0.01)
    }

    @MainActor func testNoDeficitCloseToTheRaceAndThePaceIsKept() {
        plan.eatAtMaintenance = false
        plan.paceLbsPerWeek = 1
        plan.setRace(goal())
        save()
        // With room between the target and the least anyone should eat.
        func engine(_ race: RaceNeeds?) -> Int {
            AthleteEngine.targets(profile: profile, plan: plan, maintenanceTDEE: 3000, sessions: [], race: race).calories
        }
        XCTAssertEqual(engine(RaceNeeds(noDeficit: true)) - engine(nil), 500, accuracy: 2)
        let peak = RaceEngine.weeks(plan.raceGoal!).first { $0.phase == .peak }!
        let rest = (0..<7).map { cal.date(byAdding: .day, value: $0, to: peak.start)! }.first { plan.sessions(on: $0).isEmpty }!
        func at(_ date: Date) -> AthleteTargets { CalorieEngine.athleteTargets(profile: profile, plan: plan, on: date) }
        let early = (0..<14).map(day).first { plan.sessions(on: $0).isEmpty }!
        let close = at(rest).calories
        plan.eatAtMaintenance = true
        XCTAssertEqual(close, at(rest).calories, "the same as with no pace set")
        plan.eatAtMaintenance = false
        XCTAssertEqual(plan.paceLbsPerWeek, 1)
        XCTAssertFalse(plan.eatAtMaintenance)
        // Carb loading, then the race.
        let kg = 154 * 0.45359237
        XCTAssertEqual(Double(at(cal.date(byAdding: .day, value: -1, to: goal().day)!).carbGrams), kg * 10, accuracy: 2)
        // A budget typed in can't take food away near the race.
        let full = at(rest).calories
        plan.calorieBudgetOverride = 1500
        XCTAssertEqual(at(rest).calories, full)
        XCTAssertEqual(at(early).calories, 1500)
    }

    @MainActor func testLeavingAthleteModePausesIt() {
        plan.setRace(goal())
        save()
        let count = runs.count, saved = plan.raceGoal
        plan.switchMode(of: profile, to: .weightLoss)
        XCTAssertNil(plan.activeRace(profile))
        XCTAssertEqual(runs.count, count, "runs already planned stay")
        plan.switchMode(of: profile, to: .athlete)
        XCTAssertEqual(plan.activeRace(profile), saved)
        XCTAssertEqual(runs.count, count)
    }

    @MainActor func testAdviceInTheTaper() {
        plan.setRace(goal())
        save()
        let g = plan.raceGoal!
        let fresh = TrainingCoach.Advice(mood: .fresh, title: "Very fresh", line: "it's time to train")
        func advice(_ left: Int) -> String? { TrainingCoach.racing(plan.raceStatus(g, now: cal.date(byAdding: .day, value: -left, to: g.day)!), otherwise: fresh)?.title }
        XCTAssertNil(advice(40))
        XCTAssertEqual(advice(8), "Tapering")
        XCTAssertEqual(advice(1), "Race tomorrow")
        XCTAssertEqual(advice(0), "Race day")
        XCTAssertEqual(advice(-2), "Recover")
        XCTAssertNil(advice(-20))
    }

    func testTheCardIsNew() {
        XCTAssertEqual(DashCard.race.rawValue, "race")
        var layout = DashboardLayout()
        layout.order = [.fuel, .training]
        XCTAssertEqual(layout.arranged([.training, .race, .fuel]), [.fuel, .training, .race])
    }
}
