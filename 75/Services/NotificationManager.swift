import Foundation
import SwiftData
import UserNotifications

/// Local-notification scheduling. Reminder times are user-configurable;
/// the streak guard is a smart one-off scheduled when today is actually
/// at risk (plus a next-day fallback).
enum NotificationManager {

    static let logWaterAction = "LOG_WATER"
    static let hydrationCategory = "HYDRATION"

    enum Keys {
        static let weighInEnabled = "notify.weighIn"
        static let weighInHour = "notify.weighIn.hour"
        static let hydrationEnabled = "notify.hydration"
        static let hydrationTimes = "notify.hydration.times"     // "11:00,15:00,19:00"
        static let workoutEnabled = "notify.workout"
        static let workoutLeadMinutes = "notify.workout.lead"    // minutes before
        static let bedtimeEnabled = "notify.bedtime"
        static let bedtimeLeadMinutes = "notify.bedtime.lead"    // minutes before
        static let streakEnabled = "notify.streak"
        static let streakHour = "notify.streak.hour"
        static let streakMinute = "notify.streak.minute"
    }

    /// Asked the first time a rest starts, which is when it makes sense.
    static func askForRestTimer() async {
        #if DEBUG
        if CommandLine.arguments.contains(where: { $0.hasPrefix("-seed") }) { return }
        #endif
        guard await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .notDetermined else { return }
        _ = await requestAuthorization()
    }

    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        registerCategories()
        return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// A friend's cheer, nudge, or invite: answer it from the notification.
    static let friendCategory = "friendMessage"
    static let friendReplyAction = "friend.reply"
    static let friendReplyPrefix = "friend.quick."
    private static let quickReplies = ["❤️", "💪"]

    /// What to send back, if this response is a reply to a friend.
    static func friendReply(from response: UNNotificationResponse) -> String? {
        let id = response.actionIdentifier
        if id.hasPrefix(friendReplyPrefix) { return String(id.dropFirst(friendReplyPrefix.count)) }
        guard id == friendReplyAction, let typed = (response as? UNTextInputNotificationResponse)?.userText else { return nil }
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(140))
    }

    static func registerCategories() {
        let logWater = UNNotificationAction(identifier: logWaterAction,
                                            title: "Log a bottle",
                                            options: [])
        let hydration = UNNotificationCategory(identifier: hydrationCategory,
                                               actions: [logWater],
                                               intentIdentifiers: [])
        let friend = UNNotificationCategory(identifier: friendCategory, actions: quickReplies.map {
            UNNotificationAction(identifier: friendReplyPrefix + $0, title: $0, options: [])
        } + [UNTextInputNotificationAction(identifier: friendReplyAction, title: "Reply", options: [],
                                           textInputButtonTitle: "Send", textInputPlaceholder: "Say something back")],
                                            intentIdentifiers: [])
        UNUserNotificationCenter.current().setNotificationCategories([hydration, friend])
    }

    static func hydrationTimes() -> [(hour: Int, minute: Int)] {
        let raw = UserDefaults.standard.string(forKey: Keys.hydrationTimes) ?? "11:00,15:00,19:00"
        return raw.split(separator: ",").compactMap { part in
            let bits = part.split(separator: ":")
            guard bits.count == 2, let h = Int(bits[0]), let m = Int(bits[1]) else { return nil }
            return (h, m)
        }
    }

    /// Clears and re-schedules the repeating reminders from settings + plan.
    static func rescheduleAll(plan: Plan) {
        let center = UNUserNotificationCenter.current()
        // Only this manager's own repeating reminders. Clearing everything
        // used to also erase meal-prep reminders (`food.` ids) and the streak
        // guard's one-offs, which are scheduled by other code.
        let ownPrefixes = ["weighin", "hydration", "workout-", "supplement-", "bedtime-"]
        center.getPendingNotificationRequests { pending in
            let mine = pending.map(\.identifier).filter { id in ownPrefixes.contains { id.hasPrefix($0) } }
            center.removePendingNotificationRequests(withIdentifiers: mine)
            // Back on the main thread: `plan` is a SwiftData model.
            DispatchQueue.main.async { scheduleRepeating(plan: plan) }
        }
    }

    private static func scheduleRepeating(plan: Plan) {
        let d = UserDefaults.standard

        // Morning weigh-in
        if d.object(forKey: Keys.weighInEnabled) as? Bool ?? true {
            let hour = d.object(forKey: Keys.weighInHour) as? Int ?? 8
            schedule(id: "weighin",
                     title: "Morning weigh-in",
                     body: "Step on the scale before breakfast.",
                     hour: hour, minute: 0)
        }

        // Hydration nudges (configurable times, with a quick-log action)
        if d.object(forKey: Keys.hydrationEnabled) as? Bool ?? true {
            for (i, t) in hydrationTimes().enumerated() {
                schedule(id: "hydration\(i)",
                         title: "Hydration check",
                         body: "Behind on water? Tap to log \(Units.water(plan.waterStep)).",
                         hour: t.hour, minute: t.minute,
                         category: hydrationCategory)
            }
        }

        // Scheduled workouts (per weekday, configurable lead time)
        if d.object(forKey: Keys.workoutEnabled) as? Bool ?? true {
            let lead = d.object(forKey: Keys.workoutLeadMinutes) as? Int ?? 30
            for r in workoutReminders(plan: plan, lead: lead) {
                oneOff(id: r.id, title: r.title, body: r.body, at: r.at)
            }
        }

        for r in bedtimeReminders(plan: plan) {
            oneOff(id: r.id, title: r.title, body: r.body, at: r.at)
        }

        // Supplements — daily or weekly
        for s in plan.supplements where s.remind {
            schedule(id: "supplement-\(s.name)",
                     title: "Take your \(s.name)",
                     body: "Check it off in today's log.",
                     hour: s.hour, minute: s.minute,
                     weekday: s.frequency == .weekly ? s.weekday : nil)
        }
    }

    /// One reminder per session actually on the plan for the next two weeks:
    /// imported ones included, skipped and finished ones left out. These used
    /// to repeat off the weekly schedule, so TrainingPeaks sessions never got
    /// one and a skipped Tuesday still did. iOS keeps 64 at most, for
    /// everything, hence the cap.
    static func workoutReminders(plan: Plan, lead: Int, now: Date = Date()) -> [(id: String, title: String, body: String, at: Date)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let all = (0..<14).flatMap { offset -> [(id: String, title: String, body: String, at: Date)] in
            guard let date = cal.date(byAdding: .day, value: offset, to: today) else { return [] }
            return plan.sessions(on: date).filter { !$0.completed }.compactMap { s in
                guard let start = cal.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: date) else { return nil }
                let at = start.addingTimeInterval(TimeInterval(-lead * 60))
                guard at > now else { return nil }
                return (id: "workout-\(DayKey.string(date))-\(s.skipKey)",
                        title: lead == 0 ? "\(s.name) now" : "\(s.name) in \(lead) minutes",
                        body: "\(s.minutes) min planned.", at: at)
            }
        }
        return Array(all.sorted { $0.at < $1.at }.prefix(20))
    }

    /// The next few nights, each at its own time. Days with no plan and no
    /// usual wake time to go by get none. Catching up on sleep only moves
    /// tonight and tomorrow: past that, this week's nights are old news.
    static func bedtimeReminders(plan: Plan, sleep: SleepWeek = .saved, now: Date = Date()) -> [(id: String, title: String, body: String, at: Date)] {
        let d = UserDefaults.standard
        guard d.object(forKey: Keys.bedtimeEnabled) as? Bool ?? true,
              let profile = try? plan.modelContext?.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return [] }
        let lead = d.object(forKey: Keys.bedtimeLeadMinutes) as? Int ?? 30
        let cal = Calendar.current
        return (-1..<5).compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) else { return nil }
            let known = offset < 2 ? sleep : SleepWeek(nights: [], wakes: sleep.wakes)
            guard let bed = plan.bedtime(on: date, profile: profile, sleep: known), let moment = bed.moment(on: date),
                  let at = cal.date(byAdding: .minute, value: -lead, to: moment), at > now else { return nil }
            return (id: "bedtime-\(DayKey.string(date))", title: "Bed by \(moment.formatted(date: .omitted, time: .shortened))",
                    body: bed.line(goal: plan.sleepGoalHours), at: at)
        }
    }

    /// Smart streak guard: kept up to date with every change to the plan or
    /// the day. While today doesn't count yet, a one-off at the configured
    /// evening time says what's left; there's always a fallback for tomorrow,
    /// in case the app isn't opened at all.
    static func updateStreakGuard(plan: Plan) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["streak-today", "streak-tomorrow"])
        guard let profile = try? plan.modelContext?.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return }
        let d = UserDefaults.standard, cal = Calendar.current, now = Date()
        let targets = TargetBook(profile: profile, plan: plan)
        let today = cal.startOfDay(for: now)
        let day = plan.dayLog(on: today) ?? DayLog(date: today)
        let todayMet = CalorieEngine.dayCounts(day: day, plan: plan, targets: targets.targets(on: today))
        if todayMet { center.removeDeliveredNotifications(withIdentifiers: ["streak-today", "streak-tomorrow"]) }
        guard d.object(forKey: Keys.streakEnabled) as? Bool ?? true else { return }
        let hour = d.object(forKey: Keys.streakHour) as? Int ?? 20
        let minute = d.object(forKey: Keys.streakMinute) as? Int ?? 30
        let streak = CalorieEngine.streakStats(plan: plan, targets: targets).current

        if !todayMet, let fire = cal.date(bySettingHour: hour, minute: minute, second: 0, of: today), fire > now,
           let body = streakBody(day: day, plan: plan, targets: targets.targets(on: today)) {
            oneOff(id: "streak-today", title: streak > 0 ? "🔥 \(streak)-day streak on the line" : "Finish the day strong", body: body, at: fire)
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: today),
           let fire = cal.date(bySettingHour: hour, minute: minute, second: 0, of: tomorrow),
           let body = streakBody(day: DayLog(date: tomorrow), plan: plan, targets: targets.targets(on: tomorrow)) {
            oneOff(id: "streak-tomorrow", title: "Protect the streak", body: body, at: fire)
        }
    }

    /// The person's own goals that are still open, with how much is left.
    /// Nil when there's nothing left to do about the day: over on calories
    /// with the rest met, say.
    static func streakBody(day: DayLog, plan: Plan, targets: DailyTargets) -> String? {
        let open = CalorieEngine.goalProgress(day: day, plan: plan, targets: targets).filter { !$0.met }
            .flatMap { left($0.goal, day: day, plan: plan, targets: targets) }
        switch plan.streakMode {
        case .anything:
            return open.isEmpty ? "Log anything today to keep it going." : "Log anything to keep it going. Still open: \(open.formatted(.list(type: .and)))."
        case .oneGoal:
            guard let only = open.first else { return nil }
            return open.count == 1 ? "Still open: \(only)." : "Any one of these does it: \(open.formatted(.list(type: .or)))."
        case .allGoals:
            return open.isEmpty ? nil : "Still open: \(open.formatted(.list(type: .and)))."
        }
    }

    /// What's left of one goal. Empty for what an evening can't change: last
    /// night's sleep, or calories already over.
    private static func left(_ goal: DailyGoal, day: DayLog, plan: Plan, targets: DailyTargets) -> [String] {
        switch goal {
        case .calories: return day.totalCalories > 0 ? [] : ["logging your food"]
        case .protein: return ["\(targets.proteinGrams - day.totalProtein) g of protein"]
        case .water: return ["\(Units.waterTotal(Double(targets.waterOunces - day.waterOunces))) of water"]
        case .photo: return ["a progress photo"]
        case .workout:
            // Any one of the day's workouts meets it.
            let names = plan.sessions(on: day.date).filter { !$0.completed }.map(\.name)
            return [names.count == 1 ? names[0] : "a workout"]
        case .supplements:
            let missing = plan.supplementsDue(on: day.date).filter { !day.takenSupplements.contains($0) }
            return missing.count > 2 ? ["\(missing.count) supplements"] : missing
        case .sleep: return []
        }
    }

    // MARK: - Clearing what's been dealt with

    /// Whether a reminder still sitting in Notification Centre is finished
    /// with: done, or about a day that's over. Unknown ones are left alone.
    static func isFinished(_ id: String, plan: Plan, now: Date = Date()) -> Bool {
        let cal = Calendar.current
        let today = plan.dayLog(on: now)
        /// "workout-2026-12-30-<session>" → that day, and what follows it.
        func dated(_ prefix: String) -> (day: Date, rest: String)? {
            let tail = id.dropFirst(prefix.count)
            return DayKey.date(String(tail.prefix(10))).map { ($0, String(tail.dropFirst(11))) }
        }
        if id == "weighin" { return today?.weight != nil }
        if id.hasPrefix("hydration") { return (today?.water ?? 0) >= Double(plan.waterGoalOunces) }
        if id.hasPrefix("supplement-") { return today?.takenSupplements.contains(String(id.dropFirst("supplement-".count))) ?? false }
        if id.hasPrefix("workout-"), let (day, key) = dated("workout-") {
            return day < cal.startOfDay(for: now) || !plan.sessions(on: day).contains { $0.skipKey == key && !$0.completed }
        }
        if id.hasPrefix("bedtime-"), let (day, _) = dated("bedtime-") {
            // Tonight's is still good after midnight.
            return now.timeIntervalSince(day) > 30 * 3600
        }
        return false
    }

    /// Takes finished reminders out of Notification Centre.
    @MainActor
    static func clearFinished(plan: Plan) async {
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        guard !delivered.isEmpty else { return }
        // Water going up answers the nudge, whether or not it's the whole goal.
        let water = plan.dayLog(on: Date())?.water ?? 0
        let drank = lastWater.map { water > $0 } ?? false
        lastWater = water
        let food = delivered.contains { $0.hasPrefix(FoodNotifications.prefix) }
            ? plan.modelContext.map { FoodPlanningStore(context: $0, plan: plan) } : nil
        let done = delivered.filter { id in
            isFinished(id, plan: plan) || (drank && id.hasPrefix("hydration"))
                || food.map { FoodNotifications.isFinished(id, store: $0) } ?? false
        }
        if !done.isEmpty { center.removeDeliveredNotifications(withIdentifiers: done) }
    }
    @MainActor private static var lastWater: Double?

    private static func oneOff(id: String, title: String, body: String, at date: Date) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    private static func schedule(id: String, title: String, body: String,
                                 hour: Int, minute: Int,
                                 weekday: Int? = nil,
                                 category: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let category { content.categoryIdentifier = category }

        var comps = DateComponents()
        comps.hour = hour
        comps.minute = minute
        comps.weekday = weekday

        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
