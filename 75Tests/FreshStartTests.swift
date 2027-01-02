import XCTest
@testable import _5

/// Starting over: a new day one and new goals, with the log left alone.
final class FreshStartTests: XCTestCase {
    private let cal = Calendar.current
    private var today: Date { cal.startOfDay(for: Date()) }
    private func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }

    /// Ninety days in, something logged on every one.
    private func setup(_ mode: AppMode = .weightLoss) -> (Plan, UserProfile) {
        let plan = Plan(startDate: day(-90), startingWeight: 216, goalWeight: 200, paceLbsPerWeek: 1, proteinTargetGrams: 160)
        plan.createdAt = day(-90)
        plan.adaptiveBudget = false
        plan.streakMode = .anything
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -28, to: Date())!, heightInches: 70, sex: .male,
                                  activityLevel: .moderate, mode: mode)
        for n in -90...0 {
            let log = DayLog(date: day(n))
            log.waterOunces = 64
            if n % 10 == 0 { log.weight = n < 0 ? 210 : nil }
            plan.days.append(log)
        }
        return (plan, profile)
    }
    private func calories(_ plan: Plan, _ profile: UserProfile, _ n: Int) -> Int { TargetBook(profile: profile, plan: plan).targets(on: day(n)).calories }
    private func streak(_ plan: Plan, _ profile: UserProfile) -> Int {
        CalorieEngine.streakStats(plan: plan, targets: TargetBook(profile: profile, plan: plan)).current
    }

    func testTodayKeepsTheLogAndTheOldGoals() {
        let (plan, profile) = setup()
        let before = calories(plan, profile, -5)
        plan.startOver(FreshStart(date: today, goalWeight: 180, pace: 2, protein: 144, resetsStreak: true), profile: profile)
        XCTAssertEqual(plan.startDate, today)
        XCTAssertEqual(plan.days.count, 91)
        XCTAssertEqual(plan.startingWeight, 210, "the last weigh-in")
        XCTAssertEqual(plan.goalWeight, 180)
        XCTAssertEqual(calories(plan, profile, -5), before, "finished days keep their goals")
        XCTAssertEqual(calories(plan, profile, 0), before - 500)
        XCTAssertEqual(plan.proteinTargetGrams, 144)
        XCTAssertEqual(streak(plan, profile), 1)
        XCTAssertEqual(plan.historyStart, day(-90))
        XCTAssertEqual(plan.importStart, day(-90), "Health still fills in older days")
    }

    func testStreakCanCarryOn() {
        let (plan, profile) = setup()
        plan.startOver(FreshStart(date: today, resetsStreak: false), profile: profile)
        XCTAssertEqual(streak(plan, profile), 91)
    }

    func testAPastStartMovesTheDaysSince() {
        let (plan, profile) = setup()
        let before = calories(plan, profile, -11)
        plan.keepPastTargets(profile: profile)
        plan.startOver(FreshStart(date: day(-10), goalWeight: 190, pace: 2, resetsStreak: true), profile: profile)
        XCTAssertEqual(calories(plan, profile, -11), before)
        XCTAssertEqual(calories(plan, profile, -10), before - 500)
        XCTAssertEqual(calories(plan, profile, -1), before - 500)
        XCTAssertEqual(streak(plan, profile), 11)
    }

    func testAFutureStartWaitsForItsDay() {
        let (plan, profile) = setup()
        let before = calories(plan, profile, 0)
        plan.startOver(FreshStart(date: day(5), goalWeight: 180, pace: 2, resetsStreak: true), profile: profile)
        XCTAssertEqual(plan.startDate, day(-90))
        XCTAssertEqual(calories(plan, profile, 0), before)
        XCTAssertEqual(calories(plan, profile, 4), before)
        XCTAssertEqual(calories(plan, profile, 5), before - 500, "meals planned past it use the new goals")
        XCTAssertEqual(streak(plan, profile), 91)

        plan.beginNextStart(profile: profile)
        XCTAssertNotNil(plan.startHistory.next, "not yet")
        // Opened two days late.
        plan.beginNextStart(profile: profile, now: day(7))
        XCTAssertNil(plan.startHistory.next)
        XCTAssertEqual(plan.startDate, day(5))
        XCTAssertEqual(plan.paceLbsPerWeek, 2)

        let (other, _) = setup()
        other.startOver(FreshStart(date: day(5), resetsStreak: true), profile: profile)
        other.cancelNextStart()
        XCTAssertNil(other.startHistoryData)
    }

    func testProgressStartsFromTheNewWeight() {
        let (plan, profile) = setup()
        plan.startOver(FreshStart(date: today, startingWeight: 215, isWeighIn: true, resetsStreak: true), profile: profile)
        XCTAssertEqual(plan.dayLog(on: today)?.weight, 215)
        XCTAssertEqual(CalorieEngine.progressWeight(plan: plan), 215, accuracy: 0.001, "not pounds lost on day one")
        XCTAssertGreaterThan(plan.startHistory.mostLost ?? 0, 4, "what was lost before still counts for its badges")
    }

    func testATypedBudgetGivesWayOnlyWhenAsked() {
        let (plan, profile) = setup()
        plan.calorieBudgetOverride = 1900
        plan.startOver(FreshStart(date: today, pace: 2, resetsStreak: true), profile: profile)
        XCTAssertEqual(calories(plan, profile, 0), 1900)
        plan.startOver(FreshStart(date: today, pace: 2, clearsBudget: true, resetsStreak: true), profile: profile)
        XCTAssertNil(plan.calorieBudgetOverride)
    }

    func testAthletePreviewUsesThePace() {
        let (plan, profile) = setup(.athlete)
        plan.eatAtMaintenance = false
        plan.paceLbsPerWeek = 0.5
        plan.proteinPerPoundTarget = false
        profile.activityLevel = .veryActive
        let now = TargetBook(profile: profile, plan: plan).targets(on: today).calories
        let start = FreshStart(date: today, pace: 1, resetsStreak: true)
        let preview = TargetBook(profile: profile, plan: plan, trial: start.goals(for: plan, profile: profile)).targets(on: today).calories
        XCTAssertLessThan(preview, now)
        plan.startOver(start, profile: profile)
        XCTAssertEqual(calories(plan, profile, 0), preview)
    }

    private let paces = [0.5, 1, 1.5, 2]
    private func aim(_ plan: Plan, _ profile: UserProfile, weeks: Int, goal: Double) -> (pace: Double, says: String) {
        let event = PlanEvent(name: "Wedding", date: day(weeks * 7))
        var start = FreshStart(date: today, goalWeight: goal, pace: 1, resetsStreak: true, event: event)
        start.pace = Outlook.bestPace(profile: profile, plan: plan, start: start, by: event.date, options: paces)
        return (start.pace!, Outlook.forecast(profile: profile, plan: plan, start: start, event: event, options: paces) ?? "")
    }

    func testTheLowestBudgetIsSaid() {
        let (plan, profile) = setup()
        func at(_ pace: Double) -> Outlook { Outlook.of(profile: profile, plan: plan, start: FreshStart(date: today, goalWeight: 150, pace: pace, resetsStreak: true))! }
        XCTAssertNil(at(2).lowest, "still above it")
        profile.activityLevel = .sedentary
        profile.heightInches = 64
        XCTAssertNil(at(0.5).lowest)
        let a = at(1.5), b = at(2)
        XCTAssertEqual(a.on(day(90))!.weight, b.on(day(90))!.weight, accuracy: 0.01, "both are the lowest budget, so they come out the same")
        XCTAssertEqual(a.lowest, b.lowest)
        XCTAssertEqual(b.lowest?.calories, 1500)
        XCTAssertTrue(b.lowest?.says.hasPrefix("This is the lowest budget Steady sets, 1,500 calories a day. It loses about 1") ?? false, b.lowest?.says ?? "")
        plan.calorieBudgetOverride = 1500
        XCTAssertNil(at(2).lowest, "their own number")
    }

    func testAnEventSetsThePace() {
        let (plan, profile) = setup()
        let near = aim(plan, profile, weeks: 12, goal: 200)
        XCTAssertEqual(near.pace, 1, "the gentlest that gets there")
        XCTAssertTrue(near.says.hasPrefix("You could reach 200 lb around"), near.says)
        let far = aim(plan, profile, weeks: 6, goal: 180)
        XCTAssertEqual(far.pace, 2, "as far as is sensible")
        XCTAssertTrue(far.says.contains("isn't realistic") && far.says.contains("about 198 lb, 12 lb down") && far.says.contains("Keep going"), far.says)
        let slow = FreshStart(date: today, goalWeight: 200, pace: 0.5, resetsStreak: true)
        let says = Outlook.forecast(profile: profile, plan: plan, start: slow, event: PlanEvent(name: "Wedding", date: day(84)), options: paces) ?? ""
        XCTAssertTrue(says.hasSuffix("1.0 lb / week would reach 200 lb in time."), says)
        XCTAssertEqual(Outlook.sensible(paces, weight: 140), [0.5, 1])
        let event = PlanEvent(name: "Wedding", date: day(84))
        XCTAssertEqual(event.countdown(from: today), "12 weeks to Wedding")
        XCTAssertNil(event.countdown(from: day(85)))
    }

    func testTheOutlookHoldsThePaceToTheGoal() throws {
        let (plan, profile) = setup()
        let o = try XCTUnwrap(Outlook.of(profile: profile, plan: plan))
        XCTAssertEqual(o.start.weight, 210, accuracy: 0.01)
        XCTAssertEqual(o.reached, day(70), "ten pounds at one a week")
        XCTAssertEqual(o.on(day(49))!.weight, 203, accuracy: 0.05)
        XCTAssertLessThan(o.soonest!, o.reached!)
        XCTAssertLessThan(o.reached!, o.latest!)
        XCTAssertNil(o.learnedDays)
        XCTAssertNil(o.on(day(-1)))
        plan.calorieBudgetOverride = 3200
        XCTAssertTrue(Outlook.of(profile: profile, plan: plan)!.isFlat, "nothing to lose at that budget")
        plan.calorieBudgetOverride = nil
        plan.goalWeight = 215
        XCTAssertNil(Outlook.of(profile: profile, plan: plan), "already there")
    }

    /// The budget says a pound a week, but the log shows what really happened.
    func testItLearnsFromTheLog() throws {
        let (plan, profile) = setup()
        let formula = try XCTUnwrap(Outlook.of(profile: profile, plan: plan))
        for n in -28 ... -1 {
            let log = plan.dayLog(on: day(n))!
            log.foods.append(FoodLog(name: "Food", calories: 2000, proteinGrams: 150))
            log.weight = 210
        }
        let o = try XCTUnwrap(Outlook.of(profile: profile, plan: plan))
        XCTAssertEqual(o.learnedDays, 28)
        XCTAssertGreaterThan(o.reached!, formula.reached!, "holding steady on 2,000 means less is burned than the formula says")
        func width(_ x: Outlook) -> Double { Double(x.soonest!.days(to: x.latest!)) / Double(today.days(to: x.reached!)) }
        XCTAssertLessThan(width(o), width(formula), "and the range is narrower")
    }

    func testASetUpStartIsInTheOutlook() throws {
        let (plan, profile) = setup()
        plan.startOver(FreshStart(date: day(14), goalWeight: 190, pace: 2, resetsStreak: true), profile: profile)
        let o = try XCTUnwrap(Outlook.of(profile: profile, plan: plan))
        XCTAssertEqual(o.goal, 190)
        XCTAssertEqual(o.on(day(14))!.weight, 208, accuracy: 0.4)
        XCTAssertEqual(o.on(day(28))!.weight, 204, accuracy: 0.5)
    }

    func testNewYearOffer() {
        let (plan, profile) = setup()
        func at(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 9))! }
        plan.startDate = at(2026, 10, 3)
        func offer(_ date: Date, dismissed: Int = 0) -> Int? { NewYearStart.offer(plan: plan, dismissed: dismissed, now: date) }
        XCTAssertNil(offer(at(2026, 12, 25)))
        XCTAssertEqual(offer(at(2026, 12, 26)), 2027)
        XCTAssertEqual(offer(at(2027, 1, 15)), 2027)
        XCTAssertNil(offer(at(2027, 1, 16)))
        XCTAssertNil(offer(at(2027, 1, 2), dismissed: 2027))
        XCTAssertEqual(offer(at(2027, 12, 28), dismissed: 2027), 2028)
        plan.startDate = at(2026, 12, 26)
        XCTAssertNil(offer(at(2027, 1, 14)), "already started over for it")
        plan.startDate = at(2026, 12, 20)
        XCTAssertNil(offer(at(2027, 1, 1)), "only just started")
        _ = profile
    }
}
