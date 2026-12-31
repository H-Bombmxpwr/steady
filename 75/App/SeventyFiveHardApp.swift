
import CloudKit
import SwiftUI
import SwiftData
import UserNotifications
import WidgetKit

@main
struct SeventyFiveHardApp: App {
    var sharedModelContainer: ModelContainer = {
        // A restored backup takes its place before anything opens the database.
        Backups.finishRestoreIfWaiting(store: PersistenceController.storeURL())
        UnitSettings.shared.reload()
        UnitSettings.shared.settle(wasUsingSteady: FileManager.default.fileExists(atPath: PersistenceController.storeURL().path))
        return PersistenceController.shared.container
    }()
    @UIApplicationDelegateAdaptor(SocialAppDelegate.self) private var appDelegate
    @StateObject private var appLock = AppLockManager()
    @Environment(\.scenePhase) private var scenePhase
    /// App-switcher privacy cover (branded, not a lock). Off until the app
    /// has been active once, so it never flashes over the launch screen.
    @State private var showPrivacyShield = false
    @State private var hasBecomeActive = false
    /// Cold-launch loading screen, dismissed once its progress bar fills.
    @State private var launching = true

    private static let notificationDelegate = NotificationDelegate()

    init() {
        UNUserNotificationCenter.current().delegate = Self.notificationDelegate
        NotificationManager.registerCategories()
        #if DEBUG
        // Simulator/UI-test hooks: `-seedDemo` fills an empty store with a
        // month of plausible weight-loss data, `-seedAthlete` and
        // `-seedHealth` do the same for the other two modes, so screens
        // render without walking onboarding.
        // Both no-op on a non-empty store, so `-resetStore` clears it first —
        // UI tests share one container and would otherwise inherit whichever
        // mode the previous test seeded.
        if CommandLine.arguments.contains("-resetStore") {
            Self.resetStore()
        }
        if CommandLine.arguments.contains("-seedDemo") {
            Self.seedDemoData()
        }
        if CommandLine.arguments.contains("-seedAthlete") {
            Self.seedAthleteData()
        }
        // With `-seedAthlete`: a month of runs, and `-seedRaceGoal` a race to
        // go with them.
        if CommandLine.arguments.contains("-seedRace") || CommandLine.arguments.contains("-seedRaceGoal") {
            Self.seedRunner(goal: CommandLine.arguments.contains("-seedRaceGoal"))
        }
        if CommandLine.arguments.contains("-seedHealth") {
            Self.seedGeneralHealthData()
        }
        if let who = DocsSeed.asked {
            DocsSeed.fill(who, ModelContext(PersistenceController.shared.container))
        }
        if CommandLine.arguments.contains("-seedPlanned") {
            Self.seedPlannedLunch()
        }
        if CommandLine.arguments.contains("-seedShared") {
            _ = try? RecipeInbox.shared.receive("Lemon Orzo\nServes 2\nIngredients:\n200 g orzo\n1 lemon\nMethod:\nBoil and toss.")
        }
        if CommandLine.arguments.contains("-seedRoute") {
            Self.seedRecordedRun()
        }
        if CommandLine.arguments.contains("-seedSavedFriends") {
            SocialService.seedSaved()
        }
        #endif
    }

    #if DEBUG
    /// A dish planned for today's lunch, where the seeds logged something else.
    private static func seedPlannedLunch() {
        let context = ModelContext(PersistenceController.shared.container)
        let a = MealAssignment(date: Calendar.current.startOfDay(for: Date()), meal: .lunch,
                               occurrenceKey: FoodOccurrence.key(for: .lunch), label: "Lunch",
                               source: .cook, title: "Turkey Chili",
                               nutrition: ServingNutrition(calories: 520, protein: 38,
                                                           facts: .macros(carbs: 48, fat: 16, fiber: 11), partial: true))
        context.insert(a)
        try? context.save()
    }

    /// A run a watch recorded this morning; its map comes from
    /// `WorkoutRecording.sample`.
    private static func seedRecordedRun() {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first else { return }
        let run = WorkoutLog(name: "Morning Run", minutes: 42, outdoor: true, category: .cardio, startHour: 0, startMinute: 5)
        run.healthKitID = "sample-run"
        run.fill(from: RecordedStats(calories: 455, miles: 4.62, heartRate: 148))
        ensureDay(plan: plan, date: Date()).workouts.append(run)
        try? context.save()
    }

    /// Runs in place of the athlete's rides, lifting twice a week, and nothing
    /// imported, so Steady plans the runs.
    private static func seedRunner(goal wantsGoal: Bool) {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first else { return }
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        plan.plannedWorkouts.forEach { context.delete($0) }
        plan.plannedWorkouts.removeAll()
        plan.trainingPeaksFeedURL = nil
        for day in plan.days {
            day.workouts.forEach { context.delete($0) }
            let ago = day.date.days(to: today)
            guard ago > 0, [1, 3, 6].contains(ago % 7) else { day.workouts = []; continue }
            let miles = ago % 7 == 1 ? 6.0 : 4
            let run = WorkoutLog(name: ago % 7 == 1 ? "Long Run" : "Easy Run", minutes: Int(miles * 10), outdoor: true, category: .cardio, startHour: 7, startMinute: 0)
            run.recordedMiles = miles
            day.workouts = [run]
        }
        for weekday in [3, 6] {
            plan.schedule.append(WorkoutScheduleEntry(weekday: weekday, name: "Strength", minutes: 45, hour: 17, category: .strength))
        }
        if wantsGoal {
            let now = plan.runningNow()
            let race = cal.date(bySettingHour: 8, minute: 0, second: 0, of: cal.date(byAdding: .day, value: 90, to: today)!)!
            // Three weeks in, so there's something behind it.
            let from = cal.date(byAdding: .day, value: -21, to: today)!
            plan.setRace(RaceGoal(distance: .half, date: race, weeklyMiles: 12, longestMiles: 5, easyPace: now.pace, start: from), now: from)
        }
        try? context.save()
    }

    /// Wipe every plan and profile. The cascade rules take the days, foods,
    /// workouts, sweat tests, and cycles with them.
    private static func resetStore() {
        let context = ModelContext(PersistenceController.shared.container)
        PersistenceController.eraseEverything(context)
        WorkoutDraft.clear()
        RecipeInbox.shared.items().forEach { RecipeInbox.shared.remove($0.id) }
        UserDefaults.standard.removeObject(forKey: "calendar.byWeek")
        UserDefaults.standard.removeObject(forKey: DragTip.key)
    }

    private static func seedDemoData() {
        let context = ModelContext(PersistenceController.shared.container)
        guard ((try? context.fetch(FetchDescriptor<Plan>())) ?? []).isEmpty else { return }
        let cal = Calendar.current
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -30, to: Date())!,
                                  heightInches: 70, sex: .male, activityLevel: .moderate)
        let plan = Plan(startDate: cal.date(byAdding: .day, value: -29, to: Date())!,
                        startingWeight: 230, goalWeight: 200, paceLbsPerWeek: 1.5,
                        proteinTargetGrams: 160)
        context.insert(profile)
        context.insert(plan)
        for i in 0..<30 {
            let date = cal.date(byAdding: .day, value: i, to: plan.startDate)!
            let day = DayLog(date: date)
            // Downhill with believable wobble; every 4th day unlogged.
            if i % 4 != 3 {
                day.weight = ((230 - Double(i) * 0.28 + sin(Double(i)) * 0.8) * 10).rounded() / 10
                day.waterOunces = 64 + (i % 3) * 16
                day.foods.append(FoodLog(name: "Chicken bowl", calories: 650,
                                         proteinGrams: 45, grams: 420, source: "custom",
                                         meal: .lunch))
                if CommandLine.arguments.contains("-seedLateLunch"), let half = Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: day.date) {
                    day.foods.last?.setEatenTime(half, onDayOf: day.date)
                }
                day.foods.append(FoodLog(name: "Yogurt + berries", calories: 220,
                                         proteinGrams: 18, grams: 250, source: "custom",
                                         meal: .breakfast))
                if i % 3 == 0 {
                    day.workouts.append(WorkoutLog(name: "Strength", minutes: 45,
                                                   category: .strength))
                }
            }
            plan.days.append(day)
        }

        // A couple of built workouts, so the Workouts tab has a library to
        // open rather than only its empty state.
        let upper = WorkoutPreset(name: "Upper Body", defaultMinutes: 45, category: .strength)
        upper.exercises.append(PresetExercise(name: "Bench Press", orderIndex: 0,
                                              sets: 4, reps: 8, weightLbs: 135))
        upper.exercises.append(PresetExercise(name: "Bent Over Row", orderIndex: 1,
                                              sets: 4, reps: 10, weightLbs: 95))
        let legs = WorkoutPreset(name: "Lower Body", defaultMinutes: 50, category: .strength)
        legs.exercises.append(PresetExercise(name: "Back Squat", orderIndex: 0,
                                             sets: 5, reps: 5, weightLbs: 185))
        plan.presets.append(upper)
        plan.presets.append(legs)

        try? context.save()
    }

    /// An athlete mid-training-block: a dated plan for the week, a couple of
    /// sweat tests, and cycle history — enough for every athlete-mode card to
    /// render with real numbers.
    private static func seedAthleteData() {
        let context = ModelContext(PersistenceController.shared.container)
        guard ((try? context.fetch(FetchDescriptor<Plan>())) ?? []).isEmpty else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -34, to: Date())!,
                                  heightInches: 68, sex: .female, activityLevel: .moderate,
                                  mode: .athlete, generalHealth: true)
        profile.cycleTracking = true
        profile.cycleTrackingOffered = true

        let plan = Plan(startDate: cal.date(byAdding: .day, value: -29, to: today)!,
                        startingWeight: 142, goalWeight: 142, paceLbsPerWeek: 0,
                        proteinTargetGrams: 115)
        plan.eatAtMaintenance = true
        context.insert(profile)
        context.insert(plan)

        // A month of logging, with weight holding steady the way it should
        // during a block that's fuelled properly.
        for i in 0..<30 {
            let date = cal.date(byAdding: .day, value: i - 29, to: today)!
            let day = DayLog(date: date)
            day.weight = ((142 + sin(Double(i) / 3) * 0.7) * 10).rounded() / 10
            day.waterOunces = 80 + (i % 3) * 16
            day.foods.append(FoodLog(name: "Oats, banana, peanut butter", calories: 620,
                                     proteinGrams: 20, grams: 380, source: "custom",
                                     meal: .breakfast,
                                     facts: NutritionFacts(carbsGrams: 92, fatGrams: 18,
                                                           fiberGrams: 11, sugarGrams: 22)))
            day.foods.append(FoodLog(name: "Chicken, rice, greens", calories: 780,
                                     proteinGrams: 52, grams: 520, source: "custom",
                                     meal: .dinner,
                                     facts: NutritionFacts(carbsGrams: 96, fatGrams: 18,
                                                           sodiumMg: 780, fiberGrams: 8)))
            if i % 7 != 0 {
                day.workouts.append(WorkoutLog(name: "Endurance ride", minutes: 75,
                                               category: .cardio))
            }
            plan.days.append(day)
        }

        // This week's plan — the shape of a real block: a big weekend ride,
        // intervals midweek, a lifting day, and a genuine rest day.
        let week: [(offset: Int, name: String, minutes: Int, category: WorkoutCategory,
                    intensity: WorkoutIntensity, tss: Double?, hour: Int)] = [
            (0, "Threshold 3x12", 90, .cardio, .hard, 95, 6),
            (0, "Core & Mobility", 25, .mobility, .easy, nil, 19),
            (1, "Recovery Spin", 45, .cardio, .easy, 28, 7),
            (2, "Strength — Lower", 60, .strength, .moderate, nil, 17),
            (3, "Endurance Ride", 150, .cardio, .moderate, 130, 6),
            (5, "Long Ride", 240, .cardio, .moderate, 210, 7),
            (6, "Brick — Ride + Run", 120, .cardio, .hard, 140, 8)
        ]
        for entry in week {
            plan.plannedWorkouts.append(
                PlannedWorkout(date: cal.date(byAdding: .day, value: entry.offset, to: today)!,
                               name: entry.name,
                               minutes: entry.minutes,
                               hour: entry.hour,
                               category: entry.category,
                               intensity: entry.intensity,
                               details: "Seeded demo session.",
                               source: "trainingpeaks",
                               externalID: "demo-\(entry.offset)-\(entry.name)",
                               tss: entry.tss))
        }
        plan.trainingPeaksFeedURL = "https://www.trainingpeaks.com/ical/DEMO.ics"
        plan.trainingPeaksLastSync = Date()

        // Two sweat tests in different conditions.
        plan.sweatTests.append(SweatTest(date: cal.date(byAdding: .day, value: -21, to: today)!,
                                         preWeightLbs: 142.4, postWeightLbs: 140.9,
                                         fluidOunces: 20, minutes: 75,
                                         category: .cardio, intensity: .moderate,
                                         tempF: 58, humidityPercent: 60))
        plan.sweatTests.append(SweatTest(date: cal.date(byAdding: .day, value: -6, to: today)!,
                                         preWeightLbs: 142.1, postWeightLbs: 140.0,
                                         fluidOunces: 26, minutes: 80,
                                         category: .cardio, intensity: .hard,
                                         tempF: 81, humidityPercent: 55))

        // Three cycles of history, currently mid-luteal.
        for offset in [58, 30, 2] {
            let start = cal.date(byAdding: .day, value: -offset - 18, to: today)!
            let entry = CycleEntry(startDate: start,
                                   endDate: cal.date(byAdding: .day, value: 4, to: start)!)
            entry.symptoms = ["Cramps", "Fatigue"]
            plan.cycles.append(entry)
        }

        try? context.save()
    }

    /// Someone tracking general health: no deficit, no training plan, a bit of
    /// walking and lifting, cycle tracking on, and a lab panel on file.
    private static func seedGeneralHealthData() {
        let context = ModelContext(PersistenceController.shared.container)
        guard ((try? context.fetch(FetchDescriptor<Plan>())) ?? []).isEmpty else { return }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -41, to: Date())!,
                                  heightInches: 66, sex: .female, activityLevel: .light,
                                  mode: .generalHealth)
        profile.cycleTracking = true
        profile.cycleTrackingOffered = true

        let plan = Plan(startDate: cal.date(byAdding: .day, value: -29, to: today)!,
                        startingWeight: 158, goalWeight: 158, paceLbsPerWeek: 0,
                        proteinTargetGrams: 126)
        plan.eatAtMaintenance = true
        context.insert(profile)
        context.insert(plan)

        for i in 0..<30 {
            let date = cal.date(byAdding: .day, value: i - 29, to: today)!
            let day = DayLog(date: date)
            day.weight = ((158 + sin(Double(i) / 4) * 0.9) * 10).rounded() / 10
            day.waterOunces = 96 + (i % 3) * 8
            day.foods.append(FoodLog(name: "Greek yogurt, berries, walnuts", calories: 380,
                                     proteinGrams: 24, grams: 300, source: "custom",
                                     meal: .breakfast,
                                     facts: NutritionFacts(carbsGrams: 34, fatGrams: 16,
                                                           sodiumMg: 110, fiberGrams: 7,
                                                           sugarGrams: 18)))
            day.foods.append(FoodLog(name: "Lentil soup and bread", calories: 540,
                                     proteinGrams: 30, grams: 480, source: "custom",
                                     meal: .lunch,
                                     facts: NutritionFacts(carbsGrams: 72, fatGrams: 12,
                                                           sodiumMg: 940, fiberGrams: 14)))
            day.foods.append(FoodLog(name: "Cottage cheese and fruit", calories: 240,
                                     proteinGrams: 28, grams: 220, source: "custom",
                                     meal: .afternoonSnack,
                                     facts: NutritionFacts(carbsGrams: 22, fatGrams: 5,
                                                           sodiumMg: 380, fiberGrams: 3,
                                                           sugarGrams: 14)))
            day.foods.append(FoodLog(name: "Salmon, potatoes, salad", calories: 660,
                                     proteinGrams: 46, grams: 520, source: "custom",
                                     meal: .dinner,
                                     facts: NutritionFacts(carbsGrams: 54, fatGrams: 26,
                                                           sodiumMg: 620, fiberGrams: 9)))
            // Moves most days, nothing that looks like a training plan.
            if i % 3 != 2 {
                day.workouts.append(WorkoutLog(name: i % 6 == 0 ? "Strength" : "Walk",
                                               minutes: i % 6 == 0 ? 40 : 35,
                                               category: i % 6 == 0 ? .strength : .cardio))
            }
            plan.days.append(day)
        }

        let labs = LabResult(date: cal.date(byAdding: .day, value: -40, to: today)!)
        labs.ldl = 108
        labs.hdl = 62
        labs.triglycerides = 94
        labs.fastingGlucose = 91
        labs.a1c = 5.3
        plan.labs.append(labs)

        for offset in [56, 28, 1] {
            let start = cal.date(byAdding: .day, value: -offset - 16, to: today)!
            let entry = CycleEntry(startDate: start,
                                   endDate: cal.date(byAdding: .day, value: 4, to: start)!)
            entry.symptoms = ["Cramps"]
            plan.cycles.append(entry)
        }

        try? context.save()
    }
    #endif


    var body: some Scene {
        WindowGroup {
            RootRouterView()
                .modifier(SharedRecipeBanner())
                .modelContainer(sharedModelContainer)
                .environmentObject(appLock)
                .themedRoot()
                // Branded privacy cover in the app switcher / when backgrounded.
                .overlay { if showPrivacyShield { PrivacyShieldView() } }
                // Themed launch screen on top, until its progress bar fills.
                .overlay {
                    if launching {
                        LaunchLoadingView {
                            withAnimation(.easeOut(duration: 0.35)) { launching = false }
                        }
                        .transition(.opacity)
                    }
                }
                .onChange(of: scenePhase) { phase in
                    switch phase {
                    case .active:
                        hasBecomeActive = true
                        showPrivacyShield = false
                        Task { await Backups.shared.backUpIfDue() }
                        SharedRecipes.shared.collect(into: sharedModelContainer.mainContext)
                        mergeDuplicateWorkouts()
                    case .inactive:
                        // Fires constantly — app switcher peeks, Control Center,
                        // an incoming banner. Cheap work only; rebuilding the
                        // widget cache here walked the whole plan for the streak
                        // and spent a refresh from WidgetKit's daily budget every
                        // time, which is what starved the reloads that mattered.
                        if hasBecomeActive { showPrivacyShield = true }
                        appLock.lockAll()      // photos and cycle log re-lock on return
                    case .background:
                        if hasBecomeActive { showPrivacyShield = true }
                        appLock.lockAll()
                        refreshStreakGuard()   // and the widgets, reminders and calendar
                        SharedRecipes.shared.publishSettings(from: sharedModelContainer.mainContext)
                    @unknown default:
                        if hasBecomeActive { showPrivacyShield = true }
                        appLock.lockAll()
                    }
                }
        }
    }

    /// Workouts an older build counted more than once. Nothing to do, on most
    /// opens.
    private func mergeDuplicateWorkouts() {
        let context = sharedModelContainer.mainContext
        guard let plan = try? context.fetch(FetchDescriptor<Plan>(sortBy: [SortDescriptor(\.createdAt)])).first,
              plan.mergeDuplicateWorkouts() > 0,
              let profile = try? context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return }
        PlanCopies.update(plan: plan, profile: profile)
    }

    /// Re-evaluates the streak-at-risk notification whenever the app backgrounds.
    private func refreshStreakGuard() {
        let context = ModelContext(PersistenceController.shared.container)
        guard let plan = try? context.fetch(FetchDescriptor<Plan>()).first,
              let profile = try? context.fetch(FetchDescriptor<UserProfile>()).first else { return }
        LiveActivityManager.sync(plan: plan, profile: profile)
        let targets = TargetBook(profile: profile, plan: plan)
        let today = Calendar.current.startOfDay(for: Date())
        let day = plan.days.first { Calendar.current.isDate($0.date, inSameDayAs: today) }
        let met = day.map {
            CalorieEngine.dayCounts(day: $0, plan: plan, targets: targets.targets(on: today))
        } ?? false
        let streak = CalorieEngine.streakStats(plan: plan, targets: targets).current
        NotificationManager.updateStreakGuard(todayMet: met, streak: streak)

        // Precompute the widget's numbers here, in the app process — the
        // widget's memory cap can't afford opening the store, let alone
        // walking the full plan graph. Includes today's live totals so the
        // widget renders entirely from this cache.
        PlanCopies.update(plan: plan, profile: profile)

        // Friends see today's rings as of the moment you put the phone down.
        SocialService.shared.publishInBackground(plan: plan, profile: profile)
    }
}

/// Handles notification actions (e.g. "Log a bottle" on hydration nudges)
/// and keeps banners visible while the app is foregrounded.
///
/// `didReceive` takes a completion handler on purpose. UIKit asserts that it's
/// called on the main thread, and the `async` form calls it from whichever
/// thread the work ended on, which crashed the app on every notification tap.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            await self.handle(response, center: center)
            completionHandler()
        }
    }

    @MainActor
    private func handle(_ response: UNNotificationResponse, center: UNUserNotificationCenter) async {
        if let text = NotificationManager.friendReply(from: response) {
            let userInfo = response.notification.request.content.userInfo
            if let problem = await SocialService.shared.reply(toPush: userInfo, text: text) {
                // The app isn't on screen, so say so where they are.
                let content = UNMutableNotificationContent()
                content.title = "Your reply didn't send"
                content.body = problem
                try? await center.add(UNNotificationRequest(identifier: "friend.reply.failed", content: content, trigger: nil))
            }
            return
        }
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            SocialService.shared.opened(response.notification.request)
            return
        }
        guard response.actionIdentifier == NotificationManager.logWaterAction else { return }
        let context = ModelContext(PersistenceController.shared.container)
        if let plan = try? context.fetch(FetchDescriptor<Plan>()).first {
            let day = ensureDay(plan: plan, date: Date())
            day.addWater(plan.waterStep)
            try? context.save()
            // The widget draws from its cache; a bare reload redrew the old number.
            WidgetSnapshot.refreshTotals(from: day)
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // A friend's cheer or nudge while the app is open: skip the system
        // banner and show our own once the message has been fetched.
        let userInfo = notification.request.content.userInfo
        if FriendPush(userInfo) != nil || CKNotification(fromRemoteNotificationDictionary: userInfo) != nil {
            await SocialService.shared.refresh()
            return []
        }
        // The rest bar already says it on screen.
        if notification.request.identifier == RestTimer.notificationID { return [.sound] }
        return [.banner, .sound]
    }
}

struct RootRouterView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: \Plan.createdAt, order: .forward) private var plans: [Plan]
    @Query(sort: \UserProfile.createdAt, order: .forward) private var profiles: [UserProfile]

    var body: some View {
        if let plan = plans.first, let profile = profiles.first {
            MainTabView(plan: plan, profile: profile)
                .overlay(alignment: .top) {
                    if let note = PersistenceController.shared.recoveryNote {
                        Text(note)
                            .font(.caption)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.danger.opacity(0.9)))
                            .foregroundStyle(.white)
                            .padding()
                    }
                }
                .task {
                    CalorieEngine.todaysWeather = { WeatherService.shared.effective }
                    if plan.removeSetupPlaceholderWorkouts() > 0 { try? context.save() }
                    // Once: after that, a called-off workout and one like it
                    // are two decisions.
                    if !UserDefaults.standard.bool(forKey: "plan.joinedMovedCopies") {
                        if plan.joinMovedCopies() > 0 { try? context.save() }
                        UserDefaults.standard.set(true, forKey: "plan.joinedMovedCopies")
                    }
                    plan.removeBlankDays()
                    // Sessions imported before workouts were built from them.
                    if plan.usesDatedPlan {
                        plan.buildImportedWorkouts()
                        try? context.save()
                    }
                    if !plan.presets.contains(where: \.isRestDay) {
                        plan.ensureRestDayPreset()
                        try? context.save()
                    }
                    _ = await NotificationManager.requestAuthorization()
                    // Before anything asks for today's targets.
                    PlanCopies.update(plan: plan, profile: profile)
                    // Meal planning: pick up grocery checks made from the
                    // widget, then refresh prep reminders and the list.
                    let food = FoodPlanningStore(context: context, plan: plan)
                    ShoppingPublisher.applyWidgetCommands(store: food)
                    FoodSideEffects.publish(store: food)
                    // Seed the widget cache on launch too, so widgets have
                    // numbers before the app ever hits the background.
                    let today = Calendar.current.startOfDay(for: Date())
                    let day = plan.days.first { Calendar.current.isDate($0.date, inSameDayAs: today) }
                    WidgetSnapshot.build(plan: plan, profile: profile, today: day).save()
                    // Friends (opt-in): publish today, then see everyone else's.
                    await SocialService.shared.publish(plan: plan, profile: profile)
                    await SocialService.shared.refresh()
                }
                // Friends see a log a few seconds after it's saved, whichever
                // screen it came from.
                .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in
                    SocialService.shared.logChanged(plan: plan, profile: profile)
                    Task { await NotificationManager.clearFinished(plan: plan) }
                }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active {
                        SocialService.shared.appeared()
                        Task { await NotificationManager.clearFinished(plan: plan) }
                    } else if phase == .background {
                        // Its last words go first; from here on, notifications do.
                        SocialService.shared.disappeared()
                    }
                }
        } else {
            OnboardingView()
        }
    }
}
