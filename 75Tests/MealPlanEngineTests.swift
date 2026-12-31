import XCTest
@testable import _5

/// The meal plan is arithmetic with no UI to check it against — a number that
/// is quietly 200 calories wrong looks exactly like one that's right. These
/// pin the parts that have to hold: the day adds up, workout fuel lands where
/// it's needed, and the reallocation rules do what the buttons promise.
final class MealPlanEngineTests: XCTestCase {

    // MARK: Fixtures

    private func profile(_ mode: AppMode = .athlete) -> UserProfile {
        UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -32, to: Date())!,
                    heightInches: 70, sex: .male, activityLevel: .moderate, mode: mode)
    }

    private func plan() -> Plan {
        let p = Plan(startDate: Date(), startingWeight: 170, goalWeight: 170,
                     paceLbsPerWeek: 0, proteinTargetGrams: 170)
        p.ensureMealSchedule()
        return p
    }

    /// Calories must equal 4C + 4P + 9F or the fixture is asking the engine to
    /// reconcile a contradiction, which it will — correctly — do.
    private func targets(protein: Int = 170, carbs: Int = 375, fat: Int = 83) -> DailyTargets {
        DailyTargets(calories: carbs * 4 + protein * 4 + fat * 9,
                     proteinGrams: protein, waterOunces: 96,
                     carbGrams: carbs, fatGrams: fat, trainingLoad: .moderate)
    }

    private func session(at hour: Int, minutes: Int = 90,
                         category: WorkoutCategory = .cardio,
                         intensity: WorkoutIntensity = .moderate) -> TrainingSession {
        TrainingSession(id: "s-\(hour)", name: "Intervals", minutes: minutes,
                        hour: hour, minute: 0, category: category, intensity: intensity)
    }

    private func fuel(for session: TrainingSession, weight: Double = 170) -> FuelingPlan {
        FuelingEngine.plan(for: session, bodyweightLbs: weight)
    }

    /// Noon on a fixed date, so "what has already passed" is never the clock.
    private var noon: Date {
        Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
    }

    private func build(day: DayLog,
                       plan p: Plan,
                       targets t: DailyTargets,
                       sessions: [TrainingSession] = [],
                       iron: IronCoach.Finding? = nil,
                       now: Date? = nil) -> MealPlanEngine.DayPlan {
        MealPlanEngine.plan(date: day.date, day: day, plan: p, profile: profile(),
                            targets: t, sessions: sessions,
                            fuels: sessions.map { fuel(for: $0) },
                            iron: iron, now: now ?? noon)
    }

    // MARK: - distribute: the primitive everything else rests on

    func testDistributeSplitsByWeight() {
        let result = MealPlanEngine.distribute(total: 100,
                                               weights: [1, 1, 2],
                                               floors: [0, 0, 0],
                                               ceilings: [100, 100, 100])
        XCTAssertEqual(result.allocation[0], 25, accuracy: 0.01)
        XCTAssertEqual(result.allocation[1], 25, accuracy: 0.01)
        XCTAssertEqual(result.allocation[2], 50, accuracy: 0.01)
        XCTAssertEqual(result.overflow, 0, accuracy: 0.01)
    }

    func testDistributeHonorsFloors() {
        let result = MealPlanEngine.distribute(total: 100,
                                               weights: [1, 1],
                                               floors: [60, 0],
                                               ceilings: [100, 100])
        XCTAssertGreaterThanOrEqual(result.allocation[0], 60)
        XCTAssertEqual(result.allocation.reduce(0, +), 100, accuracy: 0.01)
    }

    /// The case the whole ceiling mechanism exists for: what one slot can't
    /// take has to land on the others, not vanish.
    func testDistributeSpillsPastCeilings() {
        let result = MealPlanEngine.distribute(total: 100,
                                               weights: [1, 1],
                                               floors: [0, 0],
                                               ceilings: [20, 100])
        XCTAssertEqual(result.allocation[0], 20, accuracy: 0.01)
        XCTAssertEqual(result.allocation[1], 80, accuracy: 0.01)
        XCTAssertEqual(result.overflow, 0, accuracy: 0.01)
    }

    /// And when nothing has room, it's reported rather than forced in.
    func testDistributeReportsWhatWillNotFit() {
        let result = MealPlanEngine.distribute(total: 100,
                                               weights: [1, 1],
                                               floors: [0, 0],
                                               ceilings: [20, 20])
        XCTAssertEqual(result.allocation.reduce(0, +), 40, accuracy: 0.01)
        XCTAssertEqual(result.overflow, 60, accuracy: 0.01)
    }

    // MARK: - The day adds up

    func testMealsSumToTheDaysTargets() {
        let p = plan()
        let day = DayLog(date: noon)
        let t = targets()
        let result = build(day: day, plan: p, targets: t)

        let carbs = result.plannedMeals.reduce(0) { $0 + $1.carbGrams }
        let protein = result.plannedMeals.reduce(0) { $0 + $1.proteinGrams }
        let fat = result.plannedMeals.reduce(0) { $0 + $1.fatGrams }

        XCTAssertEqual(carbs, t.carbGrams!, accuracy: 3)
        XCTAssertEqual(protein, t.proteinGrams, accuracy: 3)
        XCTAssertEqual(fat, t.fatGrams!, accuracy: 3)
        XCTAssertEqual(result.plannedCalories, t.calories, accuracy: 40)
    }

    /// Weight-loss and general-health targets carry no carb/fat split. The
    /// plan still has to produce all four without inventing calories.
    func testDerivesMacrosWhenTheModeDoesNotPeriodizeThem() {
        let p = plan()
        let day = DayLog(date: noon)
        let t = DailyTargets(calories: 2000, proteinGrams: 150, waterOunces: 96)
        let result = build(day: day, plan: p, targets: t)

        XCTAssertFalse(result.plannedMeals.isEmpty)
        let protein = result.plannedMeals.reduce(0) { $0 + $1.proteinGrams }
        XCTAssertEqual(protein, 150, accuracy: 3)
        XCTAssertEqual(result.plannedCalories, 2000, accuracy: 60)
        XCTAssertTrue(result.plannedMeals.allSatisfy { $0.carbGrams > 0 && $0.fatGrams > 0 })
    }

    /// Carbs taken mid-session belong to the session. If they stayed in the
    /// meal pool the day would be over-fed by exactly that much.
    func testMidSessionCarbsComeOutOfTheMealPool() {
        let p = plan()
        let day = DayLog(date: noon)
        let t = targets()
        let long = session(at: 9, minutes: 180)
        let result = build(day: day, plan: p, targets: t, sessions: [long])

        XCTAssertGreaterThan(result.duringSessionCarbs, 0,
                             "a three-hour endurance session needs carbs during it")
        let mealCarbs = result.plannedMeals.reduce(0) { $0 + $1.carbGrams }
        XCTAssertEqual(mealCarbs + result.duringSessionCarbs, t.carbGrams!, accuracy: 4)
    }

    // MARK: - Workout-adjacent fuel

    func testPreAndPostSessionMealsAreIdentifiedAndFloored() {
        let p = plan()
        let day = DayLog(date: noon)
        // 12:30 lunch sits inside the pre-window for a 2pm session; the 6:30
        // dinner is outside the recovery window, so one gets synthesized.
        let afternoon = session(at: 14, minutes: 120)
        let result = build(day: day, plan: p, targets: targets(), sessions: [afternoon])

        guard let pre = result.meals.first(where: { $0.role == .preWorkout }) else {
            return XCTFail("no pre-session meal was identified")
        }
        guard let recovery = result.meals.first(where: { $0.role == .recovery }) else {
            return XCTFail("no recovery meal was identified")
        }

        let f = fuel(for: afternoon)
        XCTAssertGreaterThanOrEqual(pre.carbGrams, f.preCarbs - 1,
                                    "the pre-load is a floor, not a suggestion")
        XCTAssertGreaterThanOrEqual(recovery.proteinGrams, f.recoveryProtein - 1)
        XCTAssertLessThan(pre.minutesOfDay, 14 * 60)
        XCTAssertGreaterThanOrEqual(recovery.minutesOfDay, 16 * 60)
    }

    /// Fat before a session slows the stomach down. The pre-session meal has
    /// to be lighter in fat than an ordinary meal of similar size.
    func testPreSessionMealIsLowerInFat() {
        let p = plan()
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets(), sessions: [session(at: 14)])

        guard let pre = result.meals.first(where: { $0.role == .preWorkout }),
              let ordinary = result.meals.first(where: { $0.role == .normal && !$0.skipped }) else {
            return XCTFail("expected both a pre-session and an ordinary meal")
        }
        let preFatShare = Double(pre.fatGrams) / Double(max(1, pre.calories))
        let ordinaryFatShare = Double(ordinary.fatGrams) / Double(max(1, ordinary.calories))
        XCTAssertLessThan(preFatShare, ordinaryFatShare)
    }

    /// A 6 a.m. session is before every scheduled meal. Rather than leave the
    /// pre-load homeless, the engine adds a slot for it.
    func testEarlySessionGetsASyntheticPreMeal() {
        let p = plan()
        let day = DayLog(date: noon)
        let dawn = session(at: 5, minutes: 120)
        let result = build(day: day, plan: p, targets: targets(), sessions: [dawn])

        let synthetic = result.meals.filter(\.isSynthetic)
        XCTAssertTrue(synthetic.contains { $0.minutesOfDay < 5 * 60 },
                      "nothing was scheduled before the session, so one had to be added")
    }

    /// Dinner used to show twice, once as itself and once as pre-session fuel.
    func testAFullDayNeverSharesAMeal() {
        let p = plan()
        p.mealSlots.forEach { $0.enabled = true }
        for meal in Meal.allCases where !p.mealSlots.contains(where: { $0.meal == meal }) {
            p.mealSlots.append(MealSlot(meal: meal, hour: meal.typicalMinutesOfDay / 60))
        }
        XCTAssertEqual(Set(p.activeMealSlots.map(\.meal)).count, Meal.allCases.count)
        for hour in [5, 9, 14, 18, 20] {
            let day = DayLog(date: noon)
            let food = FoodLog(name: "Pasta", calories: 800, proteinGrams: 40, source: "custom", meal: .dinner)
            food.createdAt = Calendar.current.date(bySettingHour: 17, minute: 30, second: 0, of: noon)!
            day.foods.append(food)
            let night = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: noon)!
            for now in [noon, night] {
                let result = build(day: day, plan: p, targets: targets(), sessions: [session(at: hour)], now: now)
                XCTAssertEqual(result.meals.count, Set(result.meals.map(\.meal)).count, "session at \(hour)")
                XCTAssertFalse(result.meals.contains(where: \.isSynthetic))
                XCTAssertTrue(result.meals.contains { $0.role == .preWorkout } || hour == 5, "someone has to do the job at \(hour)")
            }
        }
    }

    func testFoodBeatsAnEarlierSkip() {
        let p = plan(), day = DayLog(date: noon)
        day.setSkipped(.breakfast, true)
        day.foods.append(FoodLog(name: "Eggs", calories: 300, proteinGrams: 20, source: "custom", meal: .breakfast))
        let breakfast = build(day: day, plan: p, targets: targets()).meals.first { $0.meal == .breakfast }
        XCTAssertEqual(breakfast?.skipped, false)
        XCTAssertEqual(breakfast?.isLocked, true)
    }

    /// 30 December: dinner skipped, then logged at 7:30 with lifting at 7:45,
    /// showed as Skipped and again as Pre-Session Fuel, with its food in both.
    func testSkippedThenEatenDinnerIsNotAlsoPreSessionFuel() {
        let p = plan(), day = DayLog(date: noon)
        p.mealSlots.forEach { $0.enabled = true }
        for meal in Meal.allCases where !p.mealSlots.contains(where: { $0.meal == meal }) {
            p.mealSlots.append(MealSlot(meal: meal, hour: meal.typicalMinutesOfDay / 60))
        }
        func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: noon)! }
        day.setSkipped(.dinner, true)
        for calories in [225, 150, 100, 80] {
            let food = FoodLog(name: "Food \(calories)", calories: calories, proteinGrams: 10, meal: .dinner)
            food.setEatenTime(at(19, 30), onDayOf: noon)
            day.foods.append(food)
        }
        let lifting = TrainingSession(id: "lift", name: "Strength", minutes: 60, hour: 19, minute: 45, category: .strength, intensity: .moderate)
        for sessions in [[lifting], [session(at: 7), lifting]] {
            let meals = build(day: day, plan: p, targets: targets(), sessions: sessions, now: at(19, 32)).meals
            XCTAssertEqual(meals.filter { $0.eatenCalories == 555 }.map(\.meal), [.dinner], "counted once")
            XCTAssertEqual(meals.first { $0.meal == .dinner }?.skipped, false)
            XCTAssertFalse(meals.contains(where: \.isSynthetic))
        }
    }

    // MARK: - Logging at the plan's time

    func testFoodIsLoggedWhereTheDayPlanHasTheMeal() {
        let p = plan(), day = DayLog(date: Calendar.current.startOfDay(for: noon)), me = profile()
        let usual = p.mealMinutes(.lunch)
        XCTAssertEqual(p.plannedMealMinutes(on: day, profile: me, now: noon)[.lunch], usual)
        day.setMovedTime(DayLog.moveKey(.lunch), to: usual + 90)
        XCTAssertEqual(p.plannedMealMinutes(on: day, profile: me, now: noon)[.lunch], usual + 90)
        XCTAssertEqual(p.mealMinutes(.lunch), usual, "the schedule itself stays put")
        day.setWake(hour: 11, minute: 0)
        XCTAssertGreaterThanOrEqual(p.plannedMealMinutes(on: day, profile: me, now: noon)[.breakfast] ?? 0, 11 * 60, "not before getting up")
    }

    // MARK: - Reallocation

    func testSkippingAMealMovesItsFoodToTheRest() {
        let p = plan()
        let day = DayLog(date: noon)
        // Before any skipping, so the comparison is like for like.
        let dinnerBefore = build(day: day, plan: p, targets: targets())
            .meals.first { $0.meal == .dinner }!

        day.setSkipped(.lunch, true)
        let after = build(day: day, plan: p, targets: targets())
        let dinnerAfter = after.meals.first { $0.meal == .dinner }!
        let lunchAfter = after.meals.first { $0.meal == .lunch }!

        XCTAssertTrue(lunchAfter.skipped)
        XCTAssertEqual(lunchAfter.calories, 0)
        XCTAssertGreaterThan(dinnerAfter.calories, dinnerBefore.calories)
        // And the day still adds up — reallocation, not deletion.
        let protein = after.plannedMeals.reduce(0) { $0 + $1.proteinGrams }
        XCTAssertEqual(protein, 170, accuracy: 4)
    }

    /// Skipping everything but one meal can't be made up. The plan is
    /// expected to cap the survivor and say so rather than print 3,000
    /// calories of dinner.
    func testUnmakeupableShortfallIsSaidOutLoudNotStuffedIntoOneMeal() {
        let p = plan()
        let day = DayLog(date: noon)
        day.setSkipped(.breakfast, true)
        day.setSkipped(.lunch, true)

        let result = build(day: day, plan: p, targets: targets())
        let dinner = result.meals.first { $0.meal == .dinner }!

        XCTAssertLessThan(dinner.calories, targets().calories,
                          "one meal should not silently absorb the entire day")
        XCTAssertFalse(result.advisories.isEmpty,
                       "the shortfall has to be stated, not hidden")
    }

    func testBigMealTakesTheLargestShare() {
        let p = plan()
        let day = DayLog(date: noon)
        day.setBigMeal(.breakfast)

        let result = build(day: day, plan: p, targets: targets())
        let breakfast = result.meals.first { $0.meal == .breakfast }!
        XCTAssertTrue(breakfast.isBig)
        let others = result.plannedMeals.filter { $0.meal != .breakfast }
        XCTAssertTrue(others.allSatisfy { $0.calories <= breakfast.calories },
                      "the meal being planned around should be the biggest one")
    }

    /// Marking a skipped meal as the big one is contradictory; the later
    /// instruction wins and the earlier one is cleared.
    func testBigMealAndSkippedAreMutuallyExclusive() {
        let day = DayLog(date: noon)
        day.setSkipped(.dinner, true)
        day.setBigMeal(.dinner)
        XCTAssertFalse(day.isSkipped(.dinner))

        day.setSkipped(.dinner, true)
        XCTAssertNil(day.bigMeal)
    }

    /// Waking at one o'clock doesn't mean eating one meal. The meals move
    /// into the hours that are left rather than being deleted.
    func testLateStartCompressesTheDayRatherThanDeletingMeals() {
        let p = plan()
        let day = DayLog(date: noon)
        day.setWake(hour: 13, minute: 0)

        let result = build(day: day, plan: p, targets: targets())
        XCTAssertFalse(result.plannedMeals.isEmpty)
        XCTAssertTrue(result.plannedMeals.allSatisfy { $0.minutesOfDay >= 13 * 60 },
                      "nothing should be scheduled before they were awake")
        XCTAssertGreaterThan(result.plannedMeals.count, 1,
                             "a whole day's food should not land on one sitting")
        XCTAssertEqual(result.plannedCalories, targets().calories, accuracy: 60,
                       "the day's food moves into the hours that are left")
    }

    /// Waking after every scheduled meal still has to produce something
    /// edible rather than an empty plan.
    func testWakingAfterEveryMealStillLeavesAPlan() {
        let p = plan()
        let day = DayLog(date: noon)
        day.setWake(hour: 22, minute: 0)

        let result = build(day: day, plan: p, targets: targets())
        XCTAssertFalse(result.plannedMeals.isEmpty)
    }

    /// The quiet half of "reallocate everything": a meal already eaten is a
    /// fact, and what's ahead adjusts around it in both directions.
    func testAlreadyEatenMealsAreLockedAndTheRestReplansAroundThem() {
        let p = plan()
        let day = DayLog(date: noon)
        // A 1,400-calorie breakfast, logged, with lunch and dinner still ahead.
        let big = FoodLog(name: "Diner breakfast", calories: 1400, proteinGrams: 40,
                          meal: .breakfast,
                          facts: NutritionFacts(carbsGrams: 140, fatGrams: 60))
        day.foods.append(big)

        let result = build(day: day, plan: p, targets: targets(), now: noon)
        let breakfast = result.meals.first { $0.meal == .breakfast }!
        XCTAssertTrue(breakfast.isLocked)
        // 1,400 on the label, but its macros only account for 1,260 — exactly
        // the mismatch real logged food produces. The label is what's trusted.
        XCTAssertEqual(breakfast.calories, 1400, accuracy: 5)

        let ahead = result.plannedMeals.filter { !$0.isLocked }
        let aheadCalories = ahead.reduce(0) { $0 + $1.calories }
        XCTAssertEqual(aheadCalories, targets().calories - 1400, accuracy: 60,
                       "what's left of the day is the budget minus what went in")
    }

    // MARK: - Training owns the clock

    /// The case that started this: lunch at 12:30 and a session at 12:30.
    /// One of them has to move, and it isn't the session.
    func testMealIsMovedOutOfTheWayOfASessionAtTheSameTime() {
        let p = plan()
        let day = DayLog(date: noon)
        // The default schedule puts lunch at 12:30.
        let result = build(day: day, plan: p, targets: targets(),
                           sessions: [TrainingSession(id: "clash", name: "Tempo",
                                                      minutes: 90, hour: 12, minute: 30,
                                                      category: .cardio, intensity: .moderate)])
        guard let lunch = result.meals.first(where: { $0.meal == .lunch }) else {
            return XCTFail("lunch should still be on the plan")
        }
        XCTAssertNotNil(lunch.movedFrom, "lunch should have been moved off the session")
        XCTAssertEqual(lunch.movedFrom, 12 * 60 + 30)
        XCTAssertNotEqual(lunch.minutesOfDay, 12 * 60 + 30)
        XCTAssertNotNil(lunch.movedNote)
    }

    /// No meal may sit inside a session, or so close to the start that it
    /// hasn't cleared. The window it needs scales with how big it is.
    func testNoMealLandsInsideOrTooCloseToASession() {
        let p = plan()
        let day = DayLog(date: noon)
        let sessions = [
            TrainingSession(id: "am", name: "Intervals", minutes: 75, hour: 7, minute: 0,
                            category: .cardio, intensity: .hard),
            TrainingSession(id: "pm", name: "Lift", minutes: 60, hour: 18, minute: 0,
                            category: .strength, intensity: .moderate)
        ]
        let result = build(day: day, plan: p, targets: targets(), sessions: sessions)

        for meal in result.plannedMeals {
            for block in result.sessions {
                XCTAssertFalse(meal.minutesOfDay >= block.minutesOfDay
                                   && meal.minutesOfDay < block.endMinutesOfDay,
                               "\(meal.label) is scheduled during \(block.session.name)")
                // Anything before the session must clear it — 45 minutes is
                // the smallest window any meal size asks for.
                if meal.minutesOfDay < block.minutesOfDay {
                    XCTAssertLessThanOrEqual(meal.minutesOfDay, block.minutesOfDay - 45,
                                             "\(meal.label) is too close to \(block.session.name) to have cleared")
                }
            }
        }
    }

    /// A meal that moves to clear a session should then be the session's
    /// pre-session meal, not have a snack invented next to it.
    func testAMovedMealBecomesThePreSessionMealInsteadOfSpawningOne() {
        let p = plan()
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets(),
                           sessions: [TrainingSession(id: "clash", name: "Tempo",
                                                      minutes: 90, hour: 13, minute: 0,
                                                      category: .cardio, intensity: .moderate)])

        guard let pre = result.meals.first(where: { $0.role == .preWorkout }) else {
            return XCTFail("something has to be the pre-session meal")
        }
        XCTAssertEqual(pre.meal, .lunch, "the moved lunch should be doing that job")
        XCTAssertFalse(pre.isSynthetic, "no snack should have been invented beside it")
    }

    /// Meals stay in clock order and don't stack on top of each other after
    /// being shuffled around.
    func testShiftedMealsStayOrderedAndApart() {
        let p = plan()
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets(),
                           sessions: [TrainingSession(id: "mid", name: "Long ride",
                                                      minutes: 180, hour: 11, minute: 0,
                                                      category: .cardio, intensity: .moderate)])
        let times = result.plannedMeals.map(\.minutesOfDay)
        XCTAssertEqual(times, times.sorted(), "meals came out of order")
        for (a, b) in zip(times, times.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b - a, 45, "two meals ended up on top of each other")
        }
    }

    /// An early session shouldn't drag breakfast to five in the morning. The
    /// right shape is a small top-up before and the real meal after, and the
    /// engine has to arrive at that on its own.
    func testAnEarlySessionGetsATopUpNotABreakfastAtFiveAM() {
        let p = plan()
        let day = DayLog(date: noon)
        let dawn = TrainingSession(id: "dawn", name: "Intervals", minutes: 75,
                                   hour: 7, minute: 0, category: .cardio, intensity: .hard)
        let result = build(day: day, plan: p, targets: targets(), sessions: [dawn])

        guard let breakfast = result.meals.first(where: { $0.meal == .breakfast }) else {
            return XCTFail("breakfast should still be on the plan")
        }
        XCTAssertGreaterThan(breakfast.minutesOfDay, 7 * 60,
                             "breakfast belongs after the session, not before dawn")
        XCTAssertEqual(breakfast.role, .recovery)

        guard let pre = result.meals.first(where: { $0.role == .preWorkout }) else {
            return XCTFail("something small should still go in beforehand")
        }
        XCTAssertTrue(pre.isSynthetic)
        XCTAssertLessThan(pre.calories, breakfast.calories,
                          "the pre-session top-up should be the smaller of the two")

        XCTAssertTrue(result.plannedMeals.allSatisfy { $0.minutesOfDay >= 5 * 60 + 30 },
                      "nothing should be scheduled before half five")
    }

    /// When the day's carb target can't cover its own session, the meals that
    /// aren't feeding it still get something — a breakfast of zero carbs is a
    /// symptom, not a plan.
    func testWorkoutFuelDoesNotStripEveryOtherMealOfCarbs() {
        let p = plan()
        let day = DayLog(date: noon)
        // A three-hour ride against a carb target set for something smaller.
        let long = session(at: 11, minutes: 180)
        let result = build(day: day, plan: p, targets: targets(), sessions: [long])

        XCTAssertFalse(result.advisories.isEmpty, "the mismatch has to be stated")
        for meal in result.plannedMeals where meal.role == .normal {
            XCTAssertGreaterThan(meal.carbGrams, 0,
                                 "\(meal.label) was stripped of carbs entirely")
        }
    }

    /// No two meals on a plan may share a `Meal`: food logged to one would
    /// count against both, and the progress bars would disagree with the log.
    func testEveryMealOnThePlanHasItsOwnIdentity() {
        let p = plan()
        let scenarios: [[TrainingSession]] = [
            [],
            [session(at: 7, minutes: 75)],
            [session(at: 11, minutes: 180)],
            [session(at: 6, minutes: 60), session(at: 18, minutes: 60, category: .strength)]
        ]
        for sessions in scenarios {
            let day = DayLog(date: noon)
            let result = build(day: day, plan: p, targets: targets(), sessions: sessions)
            let meals = result.plannedMeals.map(\.meal)
            XCTAssertEqual(Set(meals).count, meals.count,
                           "two meals shared an identity with \(sessions.count) session(s): \(meals)")
        }
    }

    /// A day with no training must leave the schedule exactly as written.
    func testMealsAreNotMovedWhenThereIsNoTraining() {
        let p = plan()
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets())

        XCTAssertTrue(result.meals.allSatisfy { $0.movedFrom == nil },
                      "nothing should move on a rest day")
        let lunch = result.meals.first { $0.meal == .lunch }
        XCTAssertEqual(lunch?.minutesOfDay, 12 * 60 + 30, "lunch should be where the schedule put it")
    }

    /// A called-off session doesn't get to move anything.
    func testASkippedSessionDoesNotShoveMealsAround() {
        let p = plan()
        let day = DayLog(date: noon)
        let clash = TrainingSession(id: "clash", name: "Tempo", minutes: 90,
                                    hour: 12, minute: 30,
                                    category: .cardio, intensity: .moderate)
        let result = MealPlanEngine.plan(date: day.date, day: day, plan: p, profile: profile(),
                                         targets: targets(), sessions: [], fuels: [],
                                         skipped: [MealPlanEngine.SessionBlock(
                                            id: clash.id, session: clash,
                                            fuel: fuel(for: clash), isSkipped: true)],
                                         now: noon)
        let lunch = result.meals.first { $0.meal == .lunch }
        XCTAssertEqual(lunch?.minutesOfDay, 12 * 60 + 30)
        XCTAssertNil(lunch?.movedFrom)
    }

    // MARK: - Windows around a session

    /// After a hard effort the window that matters is the first 30–60
    /// minutes. A lunch ninety minutes later is not the recovery meal, and
    /// the engine has to put something in that window rather than counting
    /// the next scheduled meal as good enough.
    func testHardSessionGetsSomethingInsideTheRecoveryWindow() {
        let p = plan()
        let day = DayLog(date: noon)
        // Ends 10:30. The nearest scheduled meal is lunch at 12:30.
        let hard = session(at: 9, minutes: 90, intensity: .hard)
        let result = build(day: day, plan: p, targets: targets(), sessions: [hard])

        guard let recovery = result.meals.first(where: { $0.role == .recovery }) else {
            return XCTFail("a hard session must be followed by something")
        }
        let end = 10 * 60 + 30
        XCTAssertGreaterThanOrEqual(recovery.minutesOfDay, end)
        XCTAssertLessThanOrEqual(recovery.minutesOfDay, end + 60,
                                 "recovery after a hard session has to land inside the hour")
    }

    /// Easy work doesn't carry that urgency — the next normal meal is fine,
    /// and inventing a snack for it would just be noise.
    func testEasySessionLetsTheNextNormalMealDoTheJob() {
        let p = plan()
        let day = DayLog(date: noon)
        let easy = session(at: 9, minutes: 90, intensity: .easy)
        let result = build(day: day, plan: p, targets: targets(), sessions: [easy])

        let recovery = result.meals.first { $0.role == .recovery }
        XCTAssertEqual(recovery?.meal, .lunch,
                       "lunch should be allowed to be the recovery meal after easy work")
        XCTAssertEqual(recovery?.isSynthetic, false)
    }

    /// How long before training you finish eating is a preference, and
    /// setting it has to actually move the meal.
    func testPreSessionLeadIsHonoured() {
        let session = TrainingSession(id: "s", name: "Threshold", minutes: 60,
                                      hour: 15, minute: 0, category: .cardio, intensity: .hard)

        func preMealTime(lead: Int) -> Int? {
            let p = plan()
            p.preSessionLeadMinutes = lead
            p.mealSlots.forEach { if $0.meal == .afternoonSnack { $0.enabled = true } }
            let day = DayLog(date: noon)
            return build(day: day, plan: p, targets: targets(), sessions: [session])
                .meals.first { $0.role == .preWorkout }?.minutesOfDay
        }

        guard let long = preMealTime(lead: 180), let short = preMealTime(lead: 45) else {
            return XCTFail("there should be a pre-session meal either way")
        }
        XCTAssertLessThan(long, short, "a longer lead should put the meal earlier")
        XCTAssertLessThanOrEqual(long, 15 * 60, "and still clear of the session")
        XCTAssertLessThanOrEqual(short, 15 * 60)
    }

    /// A hard two-hour session ending at eleven and a lunch at half twelve is
    /// the case the recovery pull exists for: one meal moved, not one meal
    /// left alone with a snack invented in front of it.
    func testHardSessionPullsTheNextMealIntoTheRecoveryWindow() {
        let p = plan()
        let day = DayLog(date: noon)
        let hard = session(at: 9, minutes: 120, intensity: .hard)
        let result = build(day: day, plan: p, targets: targets(), sessions: [hard])

        guard let lunch = result.meals.first(where: { $0.meal == .lunch }) else {
            return XCTFail("lunch should be on the plan")
        }
        XCTAssertEqual(lunch.role, .recovery)
        XCTAssertEqual(lunch.minutesOfDay, 11 * 60 + 30,
                       "lunch should come back to half an hour after the session")
        XCTAssertEqual(lunch.movedFrom, 12 * 60 + 30)
        XCTAssertFalse(result.meals.contains { $0.isSynthetic },
                       "moving lunch means there's nothing left to invent")
    }

    /// The same rule, later in the day — it's about the session, not about
    /// which meal happens to be next.
    func testTheAfternoonSnackGetsPulledTheSameWay() {
        let p = plan()
        p.mealSlots.forEach { if $0.meal == .afternoonSnack { $0.enabled = true } }
        let day = DayLog(date: noon)
        let hard = session(at: 13, minutes: 60, intensity: .hard)
        let result = build(day: day, plan: p, targets: targets(), sessions: [hard])

        guard let snack = result.meals.first(where: { $0.meal == .afternoonSnack }) else {
            return XCTFail("the afternoon snack should be on the plan")
        }
        XCTAssertEqual(snack.role, .recovery)
        XCTAssertEqual(snack.minutesOfDay, 14 * 60 + 30)
    }

    /// Easy and moderate work has no deadline worth rearranging a day around,
    /// and their windows are wide enough that the next meal already fits.
    func testAModerateSessionLeavesTheNextMealWhereItIs() {
        let p = plan()
        let day = DayLog(date: noon)
        let moderate = session(at: 9, minutes: 120, intensity: .moderate)
        let result = build(day: day, plan: p, targets: targets(), sessions: [moderate])

        let lunch = result.meals.first { $0.meal == .lunch }
        XCTAssertEqual(lunch?.minutesOfDay, 12 * 60 + 30, "moderate work doesn't move lunch")
        XCTAssertEqual(lunch?.role, .recovery, "it's still the meal that does the job")
    }

    /// A dinner two hours past the window isn't a meal that slipped, it's the
    /// evening. Pulling it to half four would be the same kind of wrong.
    func testAMealTooFarPastTheWindowIsLeftAlone() {
        let p = plan()
        let day = DayLog(date: noon)
        let hard = session(at: 15, minutes: 60, intensity: .hard)
        let result = build(day: day, plan: p, targets: targets(), sessions: [hard])

        XCTAssertEqual(result.meals.first { $0.meal == .dinner }?.minutesOfDay, 18 * 60 + 30)
        XCTAssertTrue(result.meals.contains { $0.isSynthetic && $0.role == .recovery },
                      "so the invented snack is still the right answer here")
    }

    // MARK: - Times people recognise

    /// "Eat at 2:12" is arithmetic showing through. Every time the engine
    /// worked out for itself lands on a quarter hour.
    func testEngineTimesLandOnTheQuarterHour() {
        let p = plan()
        p.mealSlots.forEach {
            if $0.meal == .morningSnack || $0.meal == .afternoonSnack { $0.enabled = true }
        }
        let day = DayLog(date: noon)

        for hour in [7, 9, 11, 13, 15, 17] {
            for intensity in [WorkoutIntensity.easy, .moderate, .hard] {
                let s = session(at: hour, minutes: 120, intensity: intensity)
                let result = build(day: day, plan: p, targets: targets(), sessions: [s])
                for meal in result.meals where meal.movedFrom != nil || meal.isSynthetic {
                    XCTAssertEqual(meal.minutesOfDay % 15, 0,
                                   "\(meal.label) at \(meal.timeString) (\(hour):00 \(intensity))")
                }
            }
        }
    }

    /// A time the *user* set is never rounded. Breakfast at 7:05 stays at 7:05.
    func testAUserSetTimeIsLeftExactlyWhereTheyPutIt() {
        let p = plan()
        p.mealSlots.forEach { if $0.meal == .breakfast { $0.hour = 7; $0.minute = 5 } }
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets())

        XCTAssertEqual(result.meals.first { $0.meal == .breakfast }?.minutesOfDay, 7 * 60 + 5)
    }

    /// An invented pre-session top-up used to land 75 minutes out whatever
    /// the athlete had asked for. It's their stomach and their setting.
    func testTheInventedPreSessionSlotHonoursTheLeadSetting() {
        func preTime(lead: Int) -> Int? {
            let p = plan()
            p.preSessionLeadMinutes = lead
            let day = DayLog(date: noon)
            // Late enough in the morning that no scheduled meal covers it.
            let s = session(at: 11, minutes: 60, intensity: .hard)
            return build(day: day, plan: p, targets: targets(), sessions: [s])
                .meals.first { $0.isSynthetic && $0.role == .preWorkout }?.minutesOfDay
        }

        XCTAssertEqual(preTime(lead: 90), 11 * 60 - 90, "ninety minutes means ninety minutes")
        XCTAssertEqual(preTime(lead: 120), 11 * 60 - 120)
    }

    // MARK: - Following the log

    /// The plan says 12:20, the log says 1:30. The row follows the food —
    /// leaving it at 12:20 makes everything after it wrong.
    func testAMealMovesToWhenItWasActuallyEaten() {
        let p = plan()
        let day = DayLog(date: noon)
        let cal = Calendar.current

        let late = FoodLog(name: "Late lunch", calories: 800, proteinGrams: 45,
                           meal: .lunch, facts: NutritionFacts(carbsGrams: 90, fatGrams: 25))
        late.createdAt = cal.date(bySettingHour: 13, minute: 30, second: 0, of: day.date)!
        day.foods.append(late)

        let now = cal.date(bySettingHour: 14, minute: 0, second: 0, of: day.date)!
        let result = build(day: day, plan: p, targets: targets(), now: now)

        guard let lunch = result.meals.first(where: { $0.meal == .lunch }) else {
            return XCTFail("lunch should be on the plan")
        }
        XCTAssertTrue(lunch.isLocked)
        XCTAssertEqual(lunch.minutesOfDay, 13 * 60 + 30, "the row should sit where the food went in")
        XCTAssertEqual(lunch.movedFrom, 12 * 60 + 30)
        XCTAssertNotNil(lunch.movedNote)
    }

    /// And a meal eaten very late pushes what's after it along, rather than
    /// leaving dinner an hour after lunch.
    func testEatingVeryLatePushesTheNextMealBack() {
        let p = plan()
        let day = DayLog(date: noon)
        let cal = Calendar.current

        // Lunch at half five, ninety minutes before dinner is due.
        let late = FoodLog(name: "Very late lunch", calories: 700, proteinGrams: 40,
                           meal: .lunch, facts: NutritionFacts(carbsGrams: 80, fatGrams: 22))
        late.createdAt = cal.date(bySettingHour: 17, minute: 30, second: 0, of: day.date)!
        day.foods.append(late)

        let now = cal.date(bySettingHour: 18, minute: 0, second: 0, of: day.date)!
        let result = build(day: day, plan: p, targets: targets(), now: now)

        guard let dinner = result.meals.first(where: { $0.meal == .dinner }) else {
            return XCTFail("dinner should be on the plan")
        }
        XCTAssertGreaterThanOrEqual(dinner.minutesOfDay, 17 * 60 + 30 + 60,
                                    "dinner should keep its distance from a very late lunch")
    }

    /// The point of a corrected time: the log lands at three, the food was
    /// eaten at one, and the plan has to believe the correction — otherwise
    /// logging late drags dinner along behind it.
    func testACorrectedTimeBeatsWhenItWasLogged() {
        let p = plan()
        let day = DayLog(date: noon)
        let cal = Calendar.current

        // Eaten at one, typed in at three.
        let lunch = FoodLog(name: "Lunch, logged late", calories: 800, proteinGrams: 45,
                            meal: .lunch, facts: NutritionFacts(carbsGrams: 90, fatGrams: 25))
        lunch.createdAt = cal.date(bySettingHour: 15, minute: 0, second: 0, of: day.date)!
        lunch.setEatenTime(cal.date(bySettingHour: 13, minute: 0, second: 0, of: day.date)!,
                           onDayOf: day.date)
        day.foods.append(lunch)

        let now = cal.date(bySettingHour: 16, minute: 0, second: 0, of: day.date)!
        let result = build(day: day, plan: p, targets: targets(), now: now)

        guard let row = result.meals.first(where: { $0.meal == .lunch }) else {
            return XCTFail("lunch should be on the plan")
        }
        XCTAssertEqual(row.minutesOfDay, 13 * 60,
                       "the row should follow the corrected time, not the log's timestamp")
    }

    private func lunch(on day: DayLog, at hour: Int, _ minute: Int, filledIn: Bool = false) {
        let food = FoodLog(name: "Lunch", calories: 700, proteinGrams: 40, meal: .lunch)
        food.setEatenTime(Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day.date)!, onDayOf: day.date)
        food.timeIsDefault = filledIn
        day.foods.append(food)
    }

    private func lunchTime(_ day: DayLog, _ p: Plan, now: Date? = nil) -> Int? {
        build(day: day, plan: p, targets: targets(), now: now).meals.first { $0.meal == .lunch }?.minutesOfDay
    }

    func testAChangedMealTimeShowsOnAnEarlierDay() {
        let day = DayLog(date: Calendar.current.date(byAdding: .day, value: -1, to: noon)!)
        lunch(on: day, at: 14, 10)
        XCTAssertEqual(lunchTime(day, plan()), 14 * 60 + 10)
        // Dragged first, then corrected on the meal itself.
        day.setMovedTime(DayLog.moveKey(.lunch), to: 15 * 60)
        XCTAssertEqual(lunchTime(day, plan()), 14 * 60 + 10)
    }

    func testAChangedMealTimeShowsTodayBeforeItsUsualHourAndWhenSmall() {
        let early = DayLog(date: noon)
        lunch(on: early, at: 11, 30)
        XCTAssertEqual(lunchTime(early, plan(), now: noon), 11 * 60 + 30)
        let nudged = DayLog(date: noon)
        lunch(on: nudged, at: 12, 40)
        let two = Calendar.current.date(bySettingHour: 14, minute: 0, second: 0, of: noon)!
        XCTAssertEqual(lunchTime(nudged, plan(), now: two), 12 * 60 + 40)
    }

    /// Logged without a time, then the schedule moves: the filled-in time
    /// isn't when it was eaten, so the row goes with the schedule.
    func testAFilledInTimeFollowsTheSchedule() {
        let p = plan(), four = Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: noon)!
        p.mealSlots.forEach { if $0.meal == .lunch { $0.hour = 13; $0.minute = 30 } }
        for offset in [0, -1] {
            let day = DayLog(date: Calendar.current.date(byAdding: .day, value: offset, to: noon)!)
            lunch(on: day, at: 12, 30, filledIn: true)
            XCTAssertEqual(lunchTime(day, p, now: four), 13 * 60 + 30)
        }
    }

    /// Resetting the correction puts it back on the timestamp — the override is
    /// the only thing that moved.
    func testClearingTheCorrectionFallsBackToWhenItWasLogged() {
        let cal = Calendar.current
        let day = DayLog(date: noon)
        let food = FoodLog(name: "Snack", calories: 200, proteinGrams: 10, meal: .lunch)
        food.createdAt = cal.date(bySettingHour: 15, minute: 30, second: 0, of: day.date)!
        day.foods.append(food)

        food.setEatenTime(cal.date(bySettingHour: 13, minute: 0, second: 0, of: day.date)!,
                          onDayOf: day.date)
        XCTAssertEqual(food.minutesOfDay, 13 * 60)
        XCTAssertTrue(food.timeWasAdjusted)

        food.eatenAt = nil
        XCTAssertEqual(food.minutesOfDay, 15 * 60 + 30)
        XCTAssertFalse(food.timeWasAdjusted)
    }

    /// A meal moved wholesale keeps its items in order rather than stacking
    /// them all on the same minute.
    func testMovingAWholeMealKeepsTheItemsInOrder() {
        let cal = Calendar.current
        let day = DayLog(date: noon)
        for (i, name) in ["Rice", "Chicken", "Broccoli"].enumerated() {
            let f = FoodLog(name: name, calories: 200, proteinGrams: 20, meal: .dinner)
            f.createdAt = cal.date(byAdding: .minute, value: i,
                                   to: cal.date(bySettingHour: 21, minute: 0, second: 0,
                                                of: day.date)!)!
            day.foods.append(f)
        }

        day.setMealTime(.dinner, to: cal.date(bySettingHour: 18, minute: 0, second: 0,
                                              of: day.date)!)

        let times = day.foods(for: .dinner).map(\.minutesOfDay)
        XCTAssertEqual(times, [18 * 60, 18 * 60 + 1, 18 * 60 + 2])
        XCTAssertEqual(day.foods(for: .dinner).map(\.name), ["Rice", "Chicken", "Broccoli"],
                       "the order within the meal should survive the move")
    }

    /// Back-filling an earlier day can't use "now" — it isn't that day.
    func testBackfillingAnEarlierDayLandsAtTheMealsUsualTime() {
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: noon)!
        let day = DayLog(date: yesterday)
        day.addFood(FoodLog(name: "Yesterday's dinner", calories: 700, proteinGrams: 40),
                    meal: .dinner)

        guard let logged = day.foods.first else { return XCTFail("nothing logged") }
        XCTAssertEqual(logged.minutesOfDay, Meal.dinner.typicalMinutesOfDay)
        XCTAssertTrue(cal.isDate(logged.occurredAt, inSameDayAs: yesterday),
                      "a back-filled log belongs on its own day")
    }

    // MARK: - Batches

    /// Meal prep, both ways round: four servings stored once, and a third of it
    /// eaten on Wednesday scales every number — micronutrients included.
    func testABatchScalesByServingsAndByPercent() {
        let batch = SavedMeal(name: "Sunday chili", servings: 4)
        batch.items.append(SavedMealItem(name: "Chili", calories: 2000, proteinGrams: 160,
                                         grams: 2400,
                                         facts: NutritionFacts(carbsGrams: 200, fatGrams: 60,
                                                               fiberGrams: 40, ironMg: 20)))

        XCTAssertEqual(batch.caloriesPerServing, 500)
        XCTAssertEqual(batch.proteinPerServing, 40)
        XCTAssertEqual(batch.factsPerServing.ironMg, 5, accuracy: 0.001)

        // One serving is a quarter of the batch, said either way.
        XCTAssertEqual(batch.percent(forServings: 1), 25, accuracy: 0.001)
        XCTAssertEqual(batch.servings(forPercent: 25), 1, accuracy: 0.001)

        let logs = batch.makeLogs(servings: 1, meal: .dinner)
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs[0].calories, 500)
        XCTAssertEqual(logs[0].proteinGrams, 40)
        XCTAssertEqual(logs[0].grams ?? 0, 600, accuracy: 0.001)
        XCTAssertEqual(logs[0].facts.fiberGrams, 10, accuracy: 0.001)
        XCTAssertEqual(logs[0].meal, .dinner)

        // "I ate 30% of the container."
        let third = batch.makeLogs(servings: batch.servings(forPercent: 30), meal: .lunch)
        XCTAssertEqual(third[0].calories, 600)
    }

    /// Correcting the yield moves every per-serving number and leaves the batch
    /// alone — that's what makes it a correction rather than a re-entry.
    func testFixingTheYieldRedividesTheBatch() {
        let batch = SavedMeal(name: "Tray bake", servings: 4)
        batch.items.append(SavedMealItem(name: "Tray bake", calories: 2400, proteinGrams: 120))
        XCTAssertEqual(batch.caloriesPerServing, 600)

        batch.setServings(6)
        XCTAssertEqual(batch.totalCalories, 2400, "the batch itself doesn't change")
        XCTAssertEqual(batch.caloriesPerServing, 400)
        XCTAssertEqual(batch.percent(forServings: 1), 100.0 / 6, accuracy: 0.001)
    }

    // MARK: - Calling a session off

    /// The row going grey is the least of it. A session that isn't happening
    /// must stop fuelling the day: no pre-load, no recovery meal, no
    /// mid-session carbs.
    func testSkippedSessionStopsFuellingTheDay() {
        let p = plan()
        let day = DayLog(date: noon)
        let ride = session(at: 14, minutes: 120)

        let before = build(day: day, plan: p, targets: targets(), sessions: [ride])
        XCTAssertTrue(before.meals.contains { $0.role == .preWorkout })
        XCTAssertTrue(before.meals.contains { $0.role == .recovery })
        XCTAssertGreaterThan(before.duringSessionCarbs, 0)

        // Called off: the engine is handed it as a skipped block instead.
        let after = MealPlanEngine.plan(date: day.date, day: day, plan: p, profile: profile(),
                                        targets: targets(), sessions: [], fuels: [],
                                        skipped: [MealPlanEngine.SessionBlock(
                                            id: ride.id, session: ride,
                                            fuel: fuel(for: ride), isSkipped: true)],
                                        now: noon)

        XCTAssertEqual(after.duringSessionCarbs, 0, "nothing is being eaten mid-ride")
        XCTAssertTrue(after.meals.allSatisfy { $0.role == .normal },
                      "no meal should still be timed around a session that isn't happening")
        XCTAssertFalse(after.meals.contains(where: \.isSynthetic),
                       "the recovery snack existed only to feed the session")
        // But it's still on screen, so it can be put back.
        XCTAssertEqual(after.sessions.count, 1)
        XCTAssertTrue(after.sessions[0].isSkipped)
    }

    /// And the day's own targets have to come down — a rest day's food is not
    /// a training day's food. This is the path every other screen reads.
    func testSkippingASessionTakesItOutOfTheDaysTargets() {
        let p = plan()
        let day = DayLog(date: noon)
        p.days.append(day)

        let workout = WorkoutScheduleEntry(weekday: Calendar.current.component(.weekday, from: day.date),
                                           name: "Threshold intervals", minutes: 90,
                                           hour: 17, minute: 0,
                                           category: .cardio, intensity: .hard)
        p.schedule.append(workout)

        let live = p.sessions(on: day.date)
        XCTAssertEqual(live.count, 1)
        let trainingTargets = AthleteEngine.targets(profile: profile(), plan: p,
                                                    maintenanceTDEE: 2600,
                                                    sessions: live)

        day.setWorkoutSkipped(live[0].skipKey, true)

        XCTAssertTrue(p.sessions(on: day.date).isEmpty,
                      "a called-off session must not reach the engines")
        XCTAssertEqual(p.allSessions(on: day.date).count, 1,
                       "but it's still on the books, so it can be put back")

        let restTargets = AthleteEngine.targets(profile: profile(), plan: p,
                                                maintenanceTDEE: 2600,
                                                sessions: p.sessions(on: day.date))
        XCTAssertLessThan(restTargets.calories, trainingTargets.calories)
        XCTAssertLessThan(restTargets.carbGrams, trainingTargets.carbGrams)
        XCTAssertEqual(restTargets.load, .rest)
    }

    /// Work already done can't be called off — the calories were spent.
    func testLoggedWorkoutsCannotBeSkipped() {
        let logged = WorkoutLog(name: "Morning run", minutes: 45, category: .cardio,
                                intensity: .moderate, startHour: 6, startMinute: 30)
        XCTAssertFalse(TrainingSession(logged).canBeSkipped)
        XCTAssertTrue(session(at: 9).canBeSkipped)
    }

    /// Putting it back has to restore the day exactly.
    func testUnskippingRestoresTheSession() {
        let p = plan()
        let day = DayLog(date: noon)
        p.days.append(day)
        let entry = WorkoutScheduleEntry(weekday: Calendar.current.component(.weekday, from: day.date),
                                         name: "Easy spin", minutes: 60, hour: 7, minute: 0)
        p.schedule.append(entry)

        let key = p.sessions(on: day.date)[0].skipKey
        day.setWorkoutSkipped(key, true)
        XCTAssertTrue(p.sessions(on: day.date).isEmpty)

        day.setWorkoutSkipped(key, false)
        XCTAssertEqual(p.sessions(on: day.date).count, 1)
        XCTAssertFalse(day.hasDayShapeChanges)
    }

    // MARK: - Protein

    /// Spread, not stacked: a day that puts 150 g of protein into dinner and
    /// 20 into breakfast wastes most of the dinner.
    ///
    /// Deliberately *not* asserting a hard per-meal cap. 200 g across three
    /// meals is 67 g each, and there is no version of this where the right
    /// answer is to tell someone to eat 165 g instead. What has to hold is
    /// that no meal runs away with it.
    func testProteinIsSpreadAcrossMealsRatherThanStacked() {
        let p = plan()
        let day = DayLog(date: noon)
        let result = build(day: day, plan: p, targets: targets(protein: 200))

        let evenShare = 200.0 / Double(result.plannedMeals.count)
        for meal in result.plannedMeals {
            XCTAssertLessThanOrEqual(Double(meal.proteinGrams), evenShare * 1.5,
                                     "\(meal.label) is carrying far more than its share of the day's protein")
            XCTAssertGreaterThanOrEqual(Double(meal.proteinGrams), evenShare * 0.5,
                                        "\(meal.label) is carrying too little to be worth eating protein at")
        }
        let total = result.plannedMeals.reduce(0) { $0 + $1.proteinGrams }
        XCTAssertEqual(total, 200, accuracy: 3, "and the day still has to add up")
    }

    // MARK: - Iron

    func testLowIronMarksAMealToCarryIt() {
        let p = plan()
        let day = DayLog(date: noon)
        let labs = LabResult(date: Date())
        labs.ferritin = 14
        let finding = IronCoach.evaluate(labs: labs, sex: .female)

        let result = MealPlanEngine.plan(date: day.date, day: day, plan: p,
                                         profile: profile(), targets: targets(),
                                         sessions: [], fuels: [], iron: finding, now: noon)
        XCTAssertEqual(result.meals.filter(\.isIronFocus).count, 1)
    }

    func testHealthyIronDoesNotSteerAnything() {
        let p = plan()
        let day = DayLog(date: noon)
        let labs = LabResult(date: Date())
        labs.ferritin = 90
        let finding = IronCoach.evaluate(labs: labs, sex: .female)

        let result = MealPlanEngine.plan(date: day.date, day: day, plan: p,
                                         profile: profile(), targets: targets(),
                                         sessions: [], fuels: [], iron: finding, now: noon)
        XCTAssertTrue(result.meals.allSatisfy { !$0.isIronFocus })
    }

    // MARK: - Planned at one time, done at another

    private func today(_ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())!
    }

    /// A 9:00 run on today's weekly schedule.
    private func planWithMorningRun() -> Plan {
        let p = plan()
        let weekday = Calendar.current.component(.weekday, from: Date())
        p.schedule.append(WorkoutScheduleEntry(weekday: weekday, name: "Run", minutes: 45,
                                               hour: 9, category: .cardio, intensity: .moderate))
        return p
    }

    private func breakfast(at date: Date) -> FoodLog {
        let f = FoodLog(name: "Eggs and toast", calories: 500, proteinGrams: 30, meal: .breakfast,
                        facts: NutritionFacts(carbsGrams: 45, fatGrams: 20))
        f.eatenAt = date
        f.createdAt = date
        return f
    }

    func testALoggedWorkoutTakesOverThePlannedSessionsTime() {
        let planned = TrainingSession(id: "a", name: "Push Day", minutes: 45, hour: 9, minute: 0,
                                      category: .strength, intensity: .moderate)
        let log = WorkoutLog(name: "push day", minutes: 60, category: .strength,
                             intensity: .hard, startHour: 11, startMinute: 0)
        let paired = TrainingSession.reconciled([planned], with: [log])
        let s = paired.sessions[0]
        XCTAssertEqual(s.hour, 11)
        XCTAssertEqual(s.minutes, 60)
        XCTAssertEqual(s.intensity, .hard, "a full log's effort wins")
        XCTAssertTrue(s.completed)
        XCTAssertEqual(s.rescheduledFrom, 9 * 60)
        XCTAssertEqual(s.skipKey, planned.skipKey, "identity survives the move")
        XCTAssertTrue(paired.unmatched.isEmpty)
    }

    func testPairingFallsBackToTheSameKindOfTrainingAndLeavesTheRestAsBonus() {
        let lift = TrainingSession(id: "a", name: "Push Day", minutes: 45, hour: 9, minute: 0,
                                   category: .strength, intensity: .moderate)
        let upper = WorkoutLog(name: "Upper body", minutes: 50, category: .strength,
                               startHour: 17, startMinute: 0)
        let walk = WorkoutLog(name: "Walk", minutes: 30, category: .cardio,
                              startHour: 19, startMinute: 0)
        let paired = TrainingSession.reconciled([lift], with: [upper, walk])
        XCTAssertEqual(paired.sessions[0].hour, 17)
        XCTAssertEqual(paired.unmatched.map(\.name), ["Walk"])
    }

    /// The reported case: run planned at 9, breakfast at 10, run actually at
    /// 11. Breakfast is breakfast — the meal before the run — not its recovery.
    func testBreakfastBeforeALateWorkoutIsNotItsRecovery() {
        let p = planWithMorningRun()
        let day = DayLog(date: today(12))
        day.foods.append(breakfast(at: today(10)))
        day.workouts.append(WorkoutLog(name: "Run", minutes: 45, category: .cardio,
                                       startHour: 11, startMinute: 0))

        let result = MealPlanEngine.plan(for: day.date, day: day, plan: p, profile: profile(),
                                         targets: targets(), now: today(12))
        let run = result.sessions.first!
        XCTAssertEqual(run.minutesOfDay, 11 * 60, "the run sits where it happened")
        XCTAssertTrue(run.session.completed)

        let eaten = result.meals.first { $0.meal == .breakfast }!
        XCTAssertEqual(eaten.minutesOfDay, 10 * 60)
        XCTAssertNotEqual(eaten.role, .recovery)
        XCTAssertFalse(result.meals.contains { $0.isSynthetic && $0.minutesOfDay < 11 * 60 && $0.role == .recovery },
                       "no recovery snack for a workout that hadn't happened yet")
        XCTAssertTrue(result.meals.contains { $0.role == .recovery && $0.minutesOfDay >= 11 * 60 + 45 },
                      "recovery lands after the run as done")
    }

    /// Same morning, before the run is logged: the 9:00 slot went by with
    /// breakfast eaten in it, so the run is still to come.
    func testAnOverdueUnloggedSessionMovesToNow() {
        let p = planWithMorningRun()
        let day = DayLog(date: today(10, 30))
        day.foods.append(breakfast(at: today(10)))

        let result = MealPlanEngine.plan(for: day.date, day: day, plan: p, profile: profile(),
                                         targets: targets(), now: today(10, 30))
        let run = result.sessions.first!
        XCTAssertEqual(run.minutesOfDay, 10 * 60 + 30)
        XCTAssertFalse(run.session.completed)
        XCTAssertEqual(run.session.rescheduledFrom, 9 * 60)
        XCTAssertNotEqual(result.meals.first { $0.meal == .breakfast }?.role, .recovery)
    }

    func testAStillUpcomingSessionStaysPut() {
        let p = planWithMorningRun()
        let day = DayLog(date: today(8))
        let result = MealPlanEngine.plan(for: day.date, day: day, plan: p, profile: profile(),
                                         targets: targets(), now: today(8))
        XCTAssertEqual(result.sessions.first?.minutesOfDay, 9 * 60)
        XCTAssertNil(result.sessions.first?.session.rescheduledFrom)
    }

    /// Food logged "now" at 10:00 with breakfast still uneaten is breakfast,
    /// not the clock's morning snack.
    func testLoggingNowFilesUnderTheUneatenPlannedMeal() {
        let p = plan()
        let day = DayLog(date: today(10))
        XCTAssertEqual(Meal.suggested(at: today(10)), .morningSnack, "the clock alone gets it wrong")
        XCTAssertEqual(p.suggestedMeal(for: day, at: today(10)), .breakfast)
        day.foods.append(breakfast(at: today(10)))
        XCTAssertEqual(p.suggestedMeal(for: day, at: today(12, 15)), .lunch)
    }
}

// MARK: - Iron thresholds

/// Ferritin is read against sports-medicine guidance, not the clinical anemia
/// cut-off — the question is whether it's costing training, which happens
/// well before a blood count looks wrong.
final class IronCoachTests: XCTestCase {

    private func labs(ferritin: Double? = nil, hemoglobin: Double? = nil,
                      saturation: Double? = nil, date: Date = Date()) -> LabResult {
        let l = LabResult(date: date)
        l.ferritin = ferritin
        l.hemoglobin = hemoglobin
        l.transferrinSaturation = saturation
        return l
    }

    func testNoIronMarkersMeansNoOpinion() {
        let lipidsOnly = LabResult(date: Date())
        lipidsOnly.ldl = 130
        XCTAssertNil(IronCoach.evaluate(labs: lipidsOnly, sex: .female))
        XCTAssertNil(IronCoach.evaluate(labs: nil, sex: .female))
    }

    func testFerritinBands() {
        XCTAssertEqual(IronCoach.evaluate(labs: labs(ferritin: 12), sex: .female)?.status, .depleted)
        XCTAssertEqual(IronCoach.evaluate(labs: labs(ferritin: 25), sex: .female)?.status, .low)
        XCTAssertEqual(IronCoach.evaluate(labs: labs(ferritin: 40), sex: .female)?.status, .watch)
        XCTAssertEqual(IronCoach.evaluate(labs: labs(ferritin: 80), sex: .female)?.status, .stocked)
    }

    /// The case that matters clinically: stores can read fine while the blood
    /// count says otherwise, and the blood count wins.
    func testLowHemoglobinOverridesAReassuringFerritin() {
        let finding = IronCoach.evaluate(labs: labs(ferritin: 90, hemoglobin: 10.5), sex: .female)
        XCTAssertEqual(finding?.status, .depleted)
    }

    func testLowSaturationPullsABorderlineReadingDown() {
        let finding = IronCoach.evaluate(labs: labs(ferritin: 45, saturation: 14), sex: .male)
        XCTAssertEqual(finding?.status, .low)
    }

    /// Non-negotiable: this must never point someone at an iron supplement.
    func testNeverRecommendsSupplementing() {
        let finding = IronCoach.evaluate(labs: labs(ferritin: 10), sex: .female)!
        let text = (finding.actions + [finding.explanation, finding.mealNote]).joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("doctor"))
        XCTAssertFalse(text.contains("take an iron supplement"))
        XCTAssertFalse(text.contains("start supplementing"))
    }

    func testStaleResultsAreFlagged() {
        let old = Calendar.current.date(byAdding: .month, value: -18, to: Date())!
        let finding = IronCoach.evaluate(labs: labs(ferritin: 15, date: old), sex: .female)
        XCTAssertNotNil(finding?.staleness)
        XCTAssertNil(IronCoach.evaluate(labs: labs(ferritin: 15), sex: .female)?.staleness)
    }

    /// Women of menstruating age need more than double the male RDA, and
    /// endurance training raises it again on top of that.
    func testIronTargetsReflectSexAndTraining() {
        let woman = IronCoach.dailyIronTargetMg(sex: .female, age: 30, isAthlete: false)
        let man = IronCoach.dailyIronTargetMg(sex: .male, age: 30, isAthlete: false)
        let athlete = IronCoach.dailyIronTargetMg(sex: .female, age: 30, isAthlete: true)
        XCTAssertGreaterThan(woman, man)
        XCTAssertGreaterThan(athlete, woman)
    }
}

// MARK: - Protein convention

final class AthleteProteinTests: XCTestCase {

    private func profile() -> UserProfile {
        UserProfile(birthDate: Calendar.current.date(byAdding: .year, value: -30, to: Date())!,
                    heightInches: 70, sex: .male, activityLevel: .moderate, mode: .athlete)
    }

    private func plan(perPound: Bool) -> Plan {
        let p = Plan(startDate: Date(), startingWeight: 180, goalWeight: 180,
                     paceLbsPerWeek: 0, proteinTargetGrams: 180)
        p.proteinPerPoundTarget = perPound
        return p
    }

    func testProteinFloorIsOneGramPerPound() {
        let t = AthleteEngine.targets(profile: profile(), plan: plan(perPound: true),
                                      maintenanceTDEE: 2600, sessions: [])
        XCTAssertEqual(t.proteinGrams, 180, accuracy: 1)
    }

    /// Switched off, it falls back to the load-based g/kg bands — which for a
    /// rest day is meaningfully less.
    func testFallsBackToTheLoadBandsWhenSwitchedOff() {
        let t = AthleteEngine.targets(profile: profile(), plan: plan(perPound: false),
                                      maintenanceTDEE: 2600, sessions: [])
        XCTAssertLessThan(t.proteinGrams, 180)
        XCTAssertEqual(Double(t.proteinGrams), 180 * 0.45359237 * 1.6, accuracy: 2)
    }

    /// It's a floor, not a cap: a day whose load already asks for more keeps
    /// asking for more.
    func testHardDaysAreNotCappedByIt() {
        let big = TrainingSession(id: "big", name: "Long ride", minutes: 300,
                                  hour: 7, minute: 0, category: .cardio, intensity: .hard)
        let t = AthleteEngine.targets(profile: profile(), plan: plan(perPound: true),
                                      maintenanceTDEE: 2600, sessions: [big])
        XCTAssertGreaterThanOrEqual(t.proteinGrams, 180)
    }
}
