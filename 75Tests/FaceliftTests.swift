import CoreLocation
import XCTest
@testable import _5

final class FaceliftTests: XCTestCase {
    private func makePlan() -> Plan {
        Plan(startDate: Date().addingTimeInterval(-30 * 86_400), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 140)
    }

    func testLayoutKeepsOrderAndSlotsInNewCards() {
        var layout = DashboardLayout()
        layout.order = [.week, .today, .weight]
        // Sleep is new to this person: it follows its usual neighbour, weight.
        XCTAssertEqual(layout.arranged([.today, .weight, .sleep, .week]), [.week, .today, .weight, .sleep])
        // A card that's no longer on offer simply isn't shown.
        XCTAssertEqual(layout.arranged([.today, .week]), [.week, .today])
        XCTAssertEqual(DashboardLayout().arranged([.today, .week]), [.today, .week])
    }

    func testNewFirstCardGoesFirst() {
        var layout = DashboardLayout()
        layout.order = [.week]
        XCTAssertEqual(layout.arranged([.today, .week]), [.today, .week])
    }

    func testLayoutSurvivesSaving() {
        let defaults = UserDefaults(suiteName: "facelift-tests")!
        defaults.removePersistentDomain(forName: "facelift-tests")
        var layout = DashboardLayout()
        layout.order = [.sleep, .today]
        layout.hidden = [.friends]
        layout.save(.athlete, to: defaults)
        XCTAssertEqual(DashboardLayout.load(.athlete, from: defaults), layout)
        XCTAssertEqual(DashboardLayout.load(.weightLoss, from: defaults), DashboardLayout())
    }

    func testSkyFollowsTheClock() {
        func phases(_ zone: String, _ month: Int, _ hours: [Int]) -> [SkyPhase] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(identifier: zone)!
            return hours.map { h in
                SkyPhase(date: cal.date(from: DateComponents(year: 2026, month: month, day: 21, hour: h))!, timeZone: cal.timeZone)
            }
        }
        // Chicago: sunrise 7:15 and sunset 4:23 in December, 5:16 and 8:29 in June.
        XCTAssertEqual(phases("America/Chicago", 12, [5, 7, 12, 16, 18, 23]), [.night, .dawn, .day, .dusk, .night, .night])
        XCTAssertEqual(phases("America/Chicago", 6, [2, 5, 7, 18, 20, 23]), [.night, .dawn, .day, .day, .dusk, .night])
        // Upside down in Sydney, and across the date line from UTC.
        XCTAssertEqual(phases("Australia/Sydney", 12, [6, 12, 18, 23]), [.dawn, .day, .day, .night])
        XCTAssertEqual(phases("Australia/Sydney", 6, [7, 12, 18, 23]), [.dawn, .day, .night, .night])
        for zone in TimeZone.knownTimeZoneIdentifiers where !zone.hasPrefix("Antarctica") {
            XCTAssertEqual(phases(zone, 3, [12]), [.day], zone)
            XCTAssertEqual(phases(zone, 3, [0]), [.night], zone)
        }
    }

    func testEveryIconHasItsPicture() {
        for option in AppIconOption.all { XCTAssertNotNil(UIImage(named: option.preview), option.preview) }
        XCTAssertEqual(AppIconOption.standard.assetName, "Icon-Sunset-Dark")
        XCTAssertNil(AppIconOption.standard.alternateName, "the primary icon has no name")
        // Nothing chosen, and "Sunset, dark" chosen before it was the default.
        XCTAssertEqual(AppIconOption.named(""), .standard)
        XCTAssertEqual(AppIconOption.named("Icon-Sunset-Dark"), .standard)
        XCTAssertEqual(ThemePalette.standard, .sunset)
    }

    @MainActor func testScreensFollowTheGlass() {
        let c: [CGFloat] = [68, 139, 204, 270, 338]
        XCTAssertEqual(c.map { TabSwipe.Coordinator.page(at: $0, centers: c) }, [0, 1, 2, 3, 4])
        XCTAssertEqual(TabSwipe.Coordinator.page(at: 103.5, centers: c), 0.5, accuracy: 0.001)
        XCTAssertEqual(TabSwipe.Coordinator.page(at: 10, centers: c), 0)
        XCTAssertEqual(TabSwipe.Coordinator.page(at: 400, centers: c), 4)
        XCTAssertEqual(TabSwipe.Coordinator.page(at: 338, centers: c.reversed()), 0, "right to left")
    }

    @MainActor func testLettingGoOfASwipe() {
        XCTAssertEqual(TabSwipe.Coordinator.landing(moved: 0.5, speed: 0), 1)
        XCTAssertEqual(TabSwipe.Coordinator.landing(moved: -0.1, speed: -2), -1, "a flick")
        XCTAssertEqual(TabSwipe.Coordinator.landing(moved: 0.2, speed: 0.1), 0, "not far enough")
        XCTAssertEqual(TabSwipe.Coordinator.landing(moved: 0.5, speed: -1), 0, "on the way back")
        XCTAssertEqual(TabSwipe.Coordinator.held(-0.5, last: 4), -0.11, accuracy: 0.001)
    }

    func testRocketsByDayAstronautsByNight() {
        XCTAssertEqual(SkyVisitor.options(for: .day), [.launch, .flyby])
        XCTAssertEqual(SkyVisitor.options(for: .dawn), [.launch, .flyby])
        XCTAssertEqual(SkyVisitor.options(for: .night), [.orion, .moonwalker])
        XCTAssertEqual(SkyVisitor.options(for: .dusk), [.orion, .moonwalker])
    }

    func testVisitorsComeNowAndThen() {
        let hits = stride(from: 0.0, to: 1, by: 0.001).compactMap { SkyVisitor.delay(roll: $0, sinceLast: 9999) }
        XCTAssertEqual(Double(hits.count) / 1000, 1.0 / 3, accuracy: 0.01)
        XCTAssertTrue(hits.allSatisfy { (4...7.1).contains($0) })
        XCTAssertNil(SkyVisitor.delay(roll: 0, sinceLast: 30), "two in a row")
    }

    func testTiltFollowsThePhoneThenSettles() {
        var t = TiltTracker()
        var p = CGPoint.zero
        // 17° in a third of a second.
        for _ in 0..<20 { p = t.step(rateX: 0, rateY: 0.9, dt: 1.0 / 60) }
        XCTAssertLessThan(p.x, -0.65); XCTAssertEqual(p.y, 0)
        for _ in 0..<1800 { p = t.step(rateX: 0, rateY: 0, dt: 1.0 / 60) }
        XCTAssertEqual(p.x, 0, accuracy: 0.01)
        for _ in 0..<600 { p = t.step(rateX: 3, rateY: 0, dt: 1.0 / 60) }
        XCTAssertGreaterThanOrEqual(p.y, -1)
    }

    func testWidgetSlots() {
        let slots: [WidgetMetric] = [.calories, .protein, .water]
        XCTAssertEqual(WidgetLayout.placing(.weight, at: 1, in: slots, capacity: 3), [.calories, .weight, .water])
        // Already on the widget: they trade places instead of doubling up.
        XCTAssertEqual(WidgetLayout.placing(.water, at: 0, in: slots, capacity: 3), [.water, .protein, .calories])
        XCTAssertEqual(WidgetLayout.placing(nil, at: 1, in: slots, capacity: 3), [.calories, .water])
        XCTAssertEqual(WidgetLayout.placing(nil, at: 0, in: [WidgetMetric.water], capacity: 3), [.water], "never empty")
        XCTAssertEqual(WidgetLayout.placing(.carbs, at: 3, in: slots, capacity: 3), slots, "never over capacity")
        XCTAssertEqual(WidgetLayout.placing(.carbs, at: 2, in: [WidgetMetric.water, .protein], capacity: 3), [.water, .protein, .carbs])
    }

    func testWidgetReadings() {
        var s = TodaySnapshot.sample
        s.caloriesEaten = 2300
        XCTAssertTrue(s.reading(.calories).over)
        XCTAssertEqual(s.reading(.calories).headline, "300")
        XCTAssertEqual(s.reading(.workout).headline, "Upper Body")
        s.plannedWorkouts = []
        XCTAssertEqual(s.reading(.workout).headline, "Rest")
        // A rest day doesn't hold the edge back: protein and water met is 2 of 2.
        s.trackedGoals = ["protein", "water", "workout"]
        s.protein = 200; s.waterOz = 100
        XCTAssertEqual(s.dayProgress, 1, accuracy: 0.001)
    }

    func testRestrictionsMatchWholeIngredients() {
        func hit(_ allergy: String, _ text: String) -> Bool {
            FoodRestrictions(avoid: [], allergies: [allergy], diets: []).conflict(in: [text]) != nil
        }
        XCTAssertFalse(hit("Eggs", "roasted eggplant"))
        XCTAssertTrue(hit("Eggs", "2 large eggs"))
        XCTAssertFalse(hit("Dairy", "coconut milk and peanut butter"))
        XCTAssertTrue(hit("Dairy", "coconut milk, 1 tbsp butter"))
        XCTAssertTrue(hit("Gluten", "1 cup panko"))
        XCTAssertFalse(hit("Gluten", "rice noodles"))
        XCTAssertTrue(hit("Peanuts", "peanut butter"))
        let vegan = FoodRestrictions(avoid: [], allergies: [], diets: ["Vegan"])
        XCTAssertNotNil(vegan.conflict(in: ["Bean bowl", "black beans", "feta"]))
        XCTAssertNil(vegan.conflict(in: ["Bean bowl", "black beans", "rice"]))
    }

    func testTrainingCalendarReading() {
        XCTAssertNil(TrainingPeaksSync.duration(in: "6 hill repeats at 145 HR"))
        XCTAssertEqual(TrainingPeaksSync.duration(in: "Ride 1h30"), 90)
        XCTAssertEqual(TrainingPeaksSync.miles(in: "Distance: 10 km") ?? 0, 6.21, accuracy: 0.01)
        XCTAssertEqual(TrainingPeaksSync.category(for: "recovery ride"), .cardio)
        XCTAssertEqual(TrainingPeaksSync.category(for: "skills for tomorrow"), .other)
    }

    func testChosenIdeaIsReadFromItsPage() async {
        let page = #"<meta property="og:image" content="https://x.com/share.jpg"><script type="application/ld+json">{"@type":"Recipe","name":"Chili","recipeIngredient":["1 lb turkey","&frac12; cup beans"],"totalTime":"PT1H30M","nutrition":{"calories":"410 kcal","proteinContent":"32 g"},"image":"https://x.com/dead.jpg"}</script>"#
        let idea = RecipeIdea(title: "Chili", why: "", calories: 1, sourceURL: "https://x.com/chili")
        let found = await RecipeCatalog.completed(idea, feedImage: nil) { _ in Data(page.utf8) }
        XCTAssertEqual(found?.ingredients, ["1 lb turkey", "½ cup beans"])
        XCTAssertEqual(found?.calories, 410)
        XCTAssertEqual(found?.protein, 32)
        XCTAssertEqual(found?.minutes, 90)
        XCTAssertEqual(found?.imageURL, "https://x.com/share.jpg")
        let roundup = await RecipeCatalog.completed(idea, feedImage: nil) { _ in Data("<html>27 dinners</html>".utf8) }
        XCTAssertNil(roundup)
        let blocked = await RecipeCatalog.completed(idea, feedImage: "https://x.com/f.jpg") { _ in throw URLError(.timedOut) }
        XCTAssertEqual(blocked?.imageURL, "https://x.com/f.jpg")
    }

    func testCatalogHasEachDishOnce() {
        let ideas = RecipeCatalog.bundled()?.ideas ?? []
        XCTAssertGreaterThan(ideas.count, 60)
        XCTAssertEqual(Set(ideas.compactMap(\.sourceURL)).count, ideas.count)
        let nuts = FoodRestrictions(avoid: [], allergies: ["Nuts"], diets: [])
        XCTAssertFalse(RecipeCatalog.bundled()!.usable(taste: TasteProfile(ratings: []), restrictions: nuts)
            .contains { ($0.ingredients ?? []).isEmpty || $0.partialIngredients == true })
    }

    /// Two apps, one ride; and deleting it must be final.
    func testSameWorkoutFromTwoAppsCountsOnceAndStaysDeleted() {
        let plan = makePlan()
        let start = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date())!
        XCTAssertTrue(plan.record(RecordedWorkout(id: "garmin", name: "Cycling", start: start, minutes: 60, category: .cardio)))
        XCTAssertFalse(plan.record(RecordedWorkout(id: "strava", name: "Workout", start: start.addingTimeInterval(120), minutes: 58, category: .other)))
        let day = plan.dayLog(on: start)!
        XCTAssertEqual(day.workouts.count, 1)
        plan.deleteWorkout(day.workouts[0], from: day)
        XCTAssertEqual(Set(plan.ignoredHealthIDs), ["garmin", "strava"])
    }

    func testTwoCalendarsWithTheSameSession() {
        let plan = makePlan()
        let today = Calendar.current.startOfDay(for: Date())
        let event = ICSEvent(uid: "a", summary: "Bike: Endurance", description: "Duration: 1:30", start: today, end: nil, isAllDay: true)
        TrainingPeaksSync.apply([event], to: plan)
        TrainingPeaksSync.apply([event], to: plan, source: "calendar:Coach")
        XCTAssertEqual(plan.plannedWorkouts.count, 2)
        XCTAssertEqual(plan.sessions(on: today).count, 1)
        // One calendar dropping it leaves the other's.
        TrainingPeaksSync.apply([ICSEvent(uid: "b", summary: "Run: Easy", description: "Duration: 0:30", start: today, end: nil, isAllDay: true)],
                                to: plan, source: "calendar:Coach")
        XCTAssertTrue(plan.plannedWorkouts.contains { $0.source == "trainingpeaks" })
    }

    func testRemindersFollowThePlan() {
        let plan = makePlan()
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        plan.plannedWorkouts.append(PlannedWorkout(date: tomorrow, name: "Tempo Run", minutes: 45, hour: 7, minute: 0, category: .cardio, intensity: .hard))
        XCTAssertEqual(NotificationManager.workoutReminders(plan: plan, lead: 30).map(\.title), ["Tempo Run in 30 minutes"])
        let day = ensureDay(plan: plan, date: tomorrow)
        day.setWorkoutSkipped(plan.sessions(on: tomorrow)[0].skipKey, true)
        XCTAssertTrue(NotificationManager.workoutReminders(plan: plan, lead: 30).isEmpty)
    }

    /// The evening reminder names the person's own goals, and what's left.
    func testStreakReminderNamesWhatIsLeft() {
        let plan = makePlan()
        let day = ensureDay(plan: plan, date: Calendar.current.startOfDay(for: Date()))
        let targets = DailyTargets(calories: 2000, proteinGrams: 140, waterOunces: 96)
        func body() -> String? { NotificationManager.streakBody(day: day, plan: plan, targets: targets) }
        for goal in DailyGoal.allCases { plan.setTracking(goal, [.calories, .protein, .water, .photo].contains(goal)) }
        plan.streakMode = .oneGoal
        XCTAssertEqual(body(), "Any one of these does it: logging your food, 140 g of protein, \(Units.waterTotal(96)) of water, or a progress photo.")

        plan.streakMode = .allGoals
        day.addFood(FoodLog(name: "Chicken", calories: 600, proteinGrams: 100), meal: .lunch, at: Date())
        day.addWater(64)
        XCTAssertEqual(body(), "Still open: 40 g of protein, \(Units.waterTotal(32)) of water, and a progress photo.")
        // Goals that are off aren't mentioned.
        plan.setTracking(.water, false)
        plan.setTracking(.photo, false)
        XCTAssertEqual(body(), "Still open: 40 g of protein.")

        // The workout and the supplements by name.
        plan.setTracking(.workout, true)
        plan.setTracking(.supplements, true)
        plan.plannedWorkouts.append(PlannedWorkout(date: day.date, name: "Tempo Run", minutes: 45, hour: 18, minute: 0, category: .cardio, intensity: .hard))
        plan.supplements = [Supplement(name: "Vitamin D"), Supplement(name: "Creatine")]
        day.takenSupplements = ["Creatine"]
        XCTAssertEqual(body(), "Still open: 40 g of protein, Tempo Run, and Vitamin D.")

        // Over on calories and the rest done: nothing to be done about it.
        plan.setTracking(.workout, false)
        plan.setTracking(.supplements, false)
        day.addFood(FoodLog(name: "Feast", calories: 3000, proteinGrams: 80), meal: .dinner, at: Date())
        XCTAssertNil(body())
        plan.streakMode = .anything
        XCTAssertEqual(body(), "Log anything today to keep it going.")
    }

    func testFinishedRemindersAreCleared() {
        let plan = makePlan()
        let cal = Calendar.current, today = cal.startOfDay(for: Date()), noon = today.addingTimeInterval(12 * 3600)
        let yesterday = cal.date(byAdding: .day, value: -1, to: today)!
        func finished(_ id: String) -> Bool { NotificationManager.isFinished(id, plan: plan, now: noon) }
        let day = ensureDay(plan: plan, date: today)
        XCTAssertFalse(finished("weighin"))
        day.weight = 170
        XCTAssertTrue(finished("weighin"))

        XCTAssertFalse(finished("hydration1"))
        day.addWater(Double(plan.waterGoalOunces))
        XCTAssertTrue(finished("hydration1"))

        XCTAssertFalse(finished("supplement-Vitamin D"))
        day.takenSupplements.append("Vitamin D")
        XCTAssertTrue(finished("supplement-Vitamin D"))

        plan.plannedWorkouts.append(PlannedWorkout(date: today, name: "Tempo Run", minutes: 45, hour: 18, minute: 0, category: .cardio, intensity: .hard))
        let key = plan.sessions(on: today)[0].skipKey
        XCTAssertFalse(finished("workout-\(DayKey.string(today))-\(key)"))
        day.setWorkoutSkipped(key, true)
        XCTAssertTrue(finished("workout-\(DayKey.string(today))-\(key)"))
        XCTAssertTrue(finished("workout-\(DayKey.string(yesterday))-anything"), "that day's over")

        XCTAssertFalse(finished("bedtime-\(DayKey.string(today))"))
        XCTAssertTrue(finished("bedtime-\(DayKey.string(yesterday))"))
        XCTAssertFalse(finished("friend.reply.failed"), "not a reminder")
    }

    func testRecoveryNeedsABaseline() {
        let today = Calendar.current.startOfDay(for: Date())
        func days(_ values: [Double]) -> [Date: Double] {
            Dictionary(uniqueKeysWithValues: values.reversed().enumerated().map { (Calendar.current.date(byAdding: .day, value: -$0.offset, to: today)!, $0.element) })
        }
        XCTAssertNil(Recovery(resting: days([50, 60])).note)
        XCTAssertNotNil(Recovery(resting: days([50, 50, 50, 50, 50, 50, 50, 58])).note)
        XCTAssertNil(Recovery(resting: days([50, 50, 50, 50, 50, 50, 50, 52])).note)
    }

    // MARK: TrainingPeaks without Premium

    private func planned(_ uid: String, _ title: String, _ offset: Int) -> ICSEvent {
        let day = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date()))!
        return ICSEvent(uid: uid, summary: title, description: "Duration: 1:00", start: day, end: nil, isAllDay: true)
    }

    func testPremiumNoticeIsNeverAWorkoutAndLeavesThePlanAlone() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170,
                        paceLbsPerWeek: 1, proteinTargetGrams: 140)
        TrainingPeaksSync.apply([planned("a", "Run: Easy", 1)], to: plan)
        // As an earlier version stored it.
        plan.plannedWorkouts.append(PlannedWorkout(date: Date(), name: "You must have TrainingPeaks Premium",
                                                   source: "trainingpeaks", externalID: "ad"))
        let result = TrainingPeaksSync.apply([planned("ad", "You must have TrainingPeaks Premium", 0)], to: plan)
        XCTAssertTrue(result.needsPremium)
        XCTAssertEqual(result.summary, TrainingPeaksSync.premiumNote)
        XCTAssertEqual(plan.plannedWorkouts.map(\.name), ["Run: Easy"])
        XCTAssertFalse(plan.presets.contains { $0.name.contains("Premium") })
        // The right link later just works.
        let good = TrainingPeaksSync.apply([planned("a", "Run: Easy", 1), planned("b", "Bike: Tempo", 3)], to: plan)
        XCTAssertFalse(good.needsPremium)
        XCTAssertEqual(good.added, 1)
        XCTAssertFalse(TrainingPeaksSync.isPremiumNotice("Premium Endurance Ride"))
    }

    func testSessionsOlderThanTheFeedStay() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170,
                        paceLbsPerWeek: 1, proteinTargetGrams: 140)
        TrainingPeaksSync.apply([planned("old", "Run: Long", -10), planned("mid", "Swim", -2), planned("next", "Bike", 2)], to: plan)
        // A later read only reaches back five days, and Thursday was cancelled.
        TrainingPeaksSync.apply([planned("p", "Row", -5), planned("mid", "Swim", -2)], to: plan)
        XCTAssertEqual(Set(plan.plannedWorkouts.map(\.name)), ["Run: Long", "Swim", "Row"])
    }

    func testFuelingShowsOnlyWithTraining() {
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170,
                        paceLbsPerWeek: 1, proteinTargetGrams: 140)
        let me = UserProfile(birthDate: Date(), heightInches: 70, sex: .male, activityLevel: .moderate)
        XCTAssertFalse(plan.showsFueling(me))
        plan.trainingPeaksFeedURL = "https://example.com/a.ics"
        XCTAssertTrue(plan.showsFueling(me))
    }

    // MARK: Recordings

    func testSplitsAndClimb() {
        let start = Date()
        // Due north, 100 m every 30 s, climbing 1 m a step.
        let points = (0...40).map { i in
            CLLocation(coordinate: .init(latitude: 40 + Double(i) * 100 / 111_035, longitude: -74), altitude: Double(i),
                       horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: start.addingTimeInterval(Double(i) * 30))
        }
        let r = WorkoutRecording(source: "x", route: WorkoutRecording.clean(points.shuffled()))
        XCTAssertEqual(r.splits().count, 3)
        XCTAssertEqual(r.splits()[0].seconds, 482.8, accuracy: 3)
        XCTAssertEqual(r.splits().reduce(0) { $0 + $1.seconds }, 1200, accuracy: 1)
        XCTAssertEqual(r.ascentFeet ?? 0, 131, accuracy: 8)
        XCTAssertTrue(WorkoutRecording(source: "x").splits().isEmpty)
    }

    // MARK: Moving things on the Day Plan

    func testMovedMealAndSessionStayWhereTheyWerePut() {
        let plan = makePlan()
        let me = UserProfile(birthDate: Date(timeIntervalSince1970: 0), heightInches: 70, sex: .male, activityLevel: .moderate)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))!
        plan.plannedWorkouts.append(PlannedWorkout(date: tomorrow, name: "Tempo Run", minutes: 60, hour: 7, minute: 0, category: .cardio, intensity: .hard))
        let day = ensureDay(plan: plan, date: tomorrow)
        let key = plan.sessions(on: tomorrow)[0].skipKey
        func build() -> MealPlanEngine.DayPlan {
            MealPlanEngine.plan(for: tomorrow, day: day, plan: plan, profile: me,
                                targets: CalorieEngine.targets(profile: me, plan: plan, on: tomorrow))
        }
        func lunch() -> MealPlanEngine.MealTarget? {
            build().items.compactMap { if case .meal(let m) = $0, m.meal == .lunch { return m } else { return nil } }.first
        }
        let before = lunch()!.minutesOfDay

        day.setMovedTime(DayLog.moveKey(session: key), to: 17 * 60)
        XCTAssertEqual(plan.sessions(on: tomorrow).map(\.hour), [17])
        XCTAssertEqual(plan.sessions(on: tomorrow)[0].skipKey, key, "moving it must not lose track of it")
        // Right where training would otherwise push it from.
        day.setMovedTime(DayLog.moveKey(.lunch), to: 16 * 60 + 45)
        XCTAssertEqual(lunch()?.minutesOfDay, 16 * 60 + 45)
        XCTAssertEqual(lunch()?.movedByHand, true)
        XCTAssertTrue(day.hasDayShapeChanges)

        // Checking it off still finds it, at the new time.
        day.setCheckedOff(plan.bookedSessions(on: tomorrow)[0], true)
        XCTAssertEqual(plan.allSessions(on: tomorrow).filter(\.completed).map(\.hour), [17])

        day.resetDayShape()
        XCTAssertEqual(lunch()?.movedByHand, false)
        day.setMovedTime(DayLog.moveKey(.lunch), to: 15 * 60)
        day.setMovedTime(DayLog.moveKey(.lunch), to: nil)
        XCTAssertNil(day.movedTime(DayLog.moveKey(.lunch)))
        XCTAssertGreaterThan(before, 0)
    }

    func testDraggingMovesAtASteadyRate() {
        var drag = TimelineDrag(id: "a", from: 100, start: 740, y: 100)
        XCTAssertEqual(drag.minutes, 740, "held but not moved")
        drag.y = 140
        XCTAssertEqual(drag.minutes, 795)
        drag.y = 60
        XCTAssertEqual(drag.minutes, 675)
        drag.y = 9000
        XCTAssertEqual(drag.minutes, 23 * 60 + 45)
    }

    @MainActor func testUndoTakesBackEverythingOfferedTogether() {
        let center = UndoCenter()
        var water = 24
        center.add(.water, amount: 8) { water -= 8 }
        center.add(.water, amount: 16) { water -= 16 }
        XCTAssertEqual(center.offer?.text, "Added 24 oz of water")
        center.undo()
        XCTAssertEqual(water, 0)
        XCTAssertNil(center.offer)
        // Something else logged replaces the offer; it doesn't join it.
        center.add(.water, amount: 8) { water = -1 }
        center.add(.food, name: "Eggs") {}
        XCTAssertEqual(center.offer?.text, "Logged Eggs")
        center.undo()
        XCTAssertEqual(water, 0)
    }

    func testRouteShapeKeepsItsProportions() {
        let line = (0...50).map { CLLocation(latitude: 40 + Double($0) * 0.001, longitude: -74) }
        let shape = RouteThumbnail.shape(line)
        XCTAssertEqual(shape.first?.y ?? 0, 1, accuracy: 0.001, "north is up")
        XCTAssertEqual(shape.last?.y ?? 1, 0, accuracy: 0.001)
        XCTAssertTrue(shape.allSatisfy { abs($0.x - 0.5) < 0.001 })
        XCTAssertTrue(RouteThumbnail.shape([]).isEmpty)
    }
}
