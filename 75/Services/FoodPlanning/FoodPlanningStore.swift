import Foundation
import SwiftData

/// Every change to planned, prepared, bought, and eaten food goes through
/// here, so the rules hold in one place:
///
/// - Planning never changes intake. Only `log` writes FoodLogs.
/// - Logging is one operation with one id: the FoodLogs, the portion taken
///   out of a batch, and the meal's status commit together or not at all,
///   and a second tap on an already-logged meal does nothing.
/// - Purchases and cooking are history. Swapping a meal changes demand, not
///   what was bought or made.
///
/// A thin, stateless wrapper over the model context — views keep their own
/// `@Query`s for reactivity and call this to change things.
@MainActor
struct FoodPlanningStore {
    let context: ModelContext
    let plan: Plan
    var calendar: Calendar = .current
    var now: () -> Date = { Date() }

    enum StoreError: LocalizedError {
        case saveFailed(String)
        case nothingToLog
        var errorDescription: String? {
            switch self {
            case .saveFailed(let why): return "Couldn't save that change — nothing was changed. (\(why))"
            case .nothingToLog: return "There are no calories in that to log. If it's a reference, fill in its recipe, or add what you ate with Add Food."
            }
        }
    }

    var prefs: FoodPlanningPreferences { plan.foodPlanning }

    // MARK: - Reading

    func recipe(_ uid: String?) -> SavedMeal? {
        guard let uid, !uid.isEmpty else { return nil }
        let descriptor = FetchDescriptor<SavedMeal>(predicate: #Predicate { $0.uidRaw == uid })
        return try? context.fetch(descriptor).first
    }

    func allAssignments() -> [MealAssignment] {
        (try? context.fetch(FetchDescriptor<MealAssignment>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    func assignments(on date: Date) -> [MealAssignment] {
        let day = calendar.startOfDay(for: date)
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        let descriptor = FetchDescriptor<MealAssignment>(predicate: #Predicate { $0.date >= day && $0.date < next })
        return (try? context.fetch(descriptor)) ?? []
    }

    func upcomingAssignments(days: Int = 21) -> [MealAssignment] {
        let today = calendar.startOfDay(for: now())
        guard let end = calendar.date(byAdding: .day, value: days, to: today) else { return [] }
        let descriptor = FetchDescriptor<MealAssignment>(predicate: #Predicate { $0.date >= today && $0.date < end },
                                                         sortBy: [SortDescriptor(\.date)])
        return (try? context.fetch(descriptor)) ?? []
    }

    func sessions() -> [PrepSession] {
        (try? context.fetch(FetchDescriptor<PrepSession>(sortBy: [SortDescriptor(\.plannedDate)]))) ?? []
    }

    func openSessions() -> [PrepSession] { sessions().filter(\.isOpen) }

    func batches(includeFinished: Bool = false) -> [PreparedBatch] {
        let all = (try? context.fetch(FetchDescriptor<PreparedBatch>(sortBy: [SortDescriptor(\.preparedAt, order: .reverse)]))) ?? []
        return includeFinished ? all : all.filter { $0.finishedAt == nil && !$0.isEmpty }
    }

    func batch(_ uid: String?) -> PreparedBatch? {
        guard let uid else { return nil }
        return batches(includeFinished: true).first { $0.uid == uid }
    }

    func purchases() -> [GroceryPurchase] {
        (try? context.fetch(FetchDescriptor<GroceryPurchase>(sortBy: [SortDescriptor(\.date)]))) ?? []
    }

    func extras() -> [GroceryExtra] {
        (try? context.fetch(FetchDescriptor<GroceryExtra>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    func windows() -> [MealPlanWindow] {
        (try? context.fetch(FetchDescriptor<MealPlanWindow>(sortBy: [SortDescriptor(\.startDate)]))) ?? []
    }

    func window(_ uid: String?) -> MealPlanWindow? {
        guard let uid else { return nil }
        return windows().first { $0.uid == uid }
    }

    /// Portions of a batch already promised to planned meals.
    func reserved(in batch: PreparedBatch) -> Double {
        allAssignments()
            .filter { $0.batchID == batch.uid && $0.status == .planned }
            .map(\.servings).reduce(0, +)
    }

    func freePortions(in batch: PreparedBatch) -> Double {
        max(0, batch.remaining - reserved(in: batch))
    }

    /// Whether the logs this meal created still exist — a log deleted from
    /// the day doesn't silently put the portion back.
    func logStillExists(_ assignment: MealAssignment) -> Bool {
        guard let op = assignment.operationID else { return false }
        guard let day = plan.dayLog(on: assignment.date) else { return false }
        return day.foods.contains { $0.planningOpID == op }
    }

    // MARK: - Choosing food

    struct Choice {
        var source: MealSourceKind
        var title: String
        var nutrition: ServingNutrition
        var servings: Double = 1
        var recipe: SavedMeal?
        var batch: PreparedBatch?
        var restaurant: String?
        var orderNote: String?
        var sourceURL: String?
        var imageURL: String?
        var notes: String?
    }

    /// Put food on a meal. Replaces whatever was planned there (unless it's
    /// already been logged), and never touches the day's intake.
    @discardableResult
    func assign(_ choice: Choice, date: Date, meal: Meal, occurrenceKey: String, label: String,
                targetCalories: Int = 0, targetProtein: Int = 0, windowID: String? = nil,
                household: Double? = nil, resync: Bool = true) throws -> MealAssignment {
        let day = calendar.startOfDay(for: date)
        for old in assignments(on: day) where old.occurrenceKey == occurrenceKey && old.status == .planned {
            context.delete(old)
        }
        let assignment = MealAssignment(date: day, meal: meal, occurrenceKey: occurrenceKey, label: label,
                                        source: choice.source, title: choice.title, nutrition: choice.nutrition,
                                        servings: choice.servings,
                                        recipeUID: choice.recipe?.ensureUID(),
                                        recipeRevision: choice.recipe?.revision ?? 0,
                                        windowID: windowID)
        assignment.restaurant = choice.restaurant
        assignment.orderNote = choice.orderNote
        assignment.sourceURL = choice.sourceURL ?? choice.recipe?.sourceURL
        assignment.imageURL = choice.imageURL ?? choice.recipe?.imageURL
        assignment.notes = choice.notes
        assignment.targetCalories = targetCalories
        assignment.targetProtein = targetProtein
        assignment.householdPortions = choice.source == .cook ? (household ?? prefs.householdPortions) : 0
        if let batch = choice.batch {
            assignment.batchID = batch.uid
            assignment.storage = batch.fridgePortions >= choice.servings ? .fridge : .freezer
        }
        context.insert(assignment)
        if resync { resyncSessions() }
        try commit()
        return assignment
    }

    func choice(for recipe: SavedMeal, servings: Double = 1) -> Choice {
        let source: MealSourceKind = recipe.hasRecipeDetails ? .cook : .saved
        return Choice(source: source, title: recipe.name, nutrition: recipe.servingNutrition,
                      servings: servings, recipe: recipe, sourceURL: recipe.sourceURL, imageURL: recipe.imageURL)
    }

    /// Meals planned from a reference, once it has been written up: they get
    /// its numbers, and it joins the groceries and prep.
    func fillInReferences(to recipe: SavedMeal) throws {
        guard let uid = recipe.uidRaw, !recipe.isReference else { return }
        let new = choice(for: recipe)
        let waiting = allAssignments().filter { $0.recipeUID == uid && $0.isReference && $0.status == .planned }
        guard !waiting.isEmpty else { return }
        for a in waiting {
            a.source = new.source
            a.title = new.title
            a.perServing = new.nutrition
            a.recipeRevision = recipe.revision
            a.sourceURL = new.sourceURL
            a.imageURL = new.imageURL
        }
        resyncSessions()
        try commit()
    }

    func choice(for batch: PreparedBatch, servings: Double = 1) -> Choice {
        Choice(source: .ready, title: batch.title, nutrition: batch.perServing, servings: servings,
               recipe: recipe(batch.recipeUID), batch: batch, imageURL: batch.imageURL)
    }

    func remove(_ assignment: MealAssignment) throws {
        guard assignment.status != .logged else { return }
        context.delete(assignment)
        resyncSessions()
        try commit()
    }

    /// Ate something else, skipped it, or someone else had it. The portion
    /// reserved for it goes back to being available (or, for someone else,
    /// leaves the batch without touching the user's nutrition).
    func release(_ assignment: MealAssignment, as status: AssignmentStatus, someoneElseAte: Bool = false) throws {
        guard assignment.status == .planned else { return }
        if someoneElseAte, let batch = batch(assignment.batchID) {
            take(assignment.servings, from: batch, storage: assignment.storage)
            batch.record(BatchEvent(kind: .givenAway, date: now(), portions: assignment.servings,
                                    note: "Someone else ate \(assignment.label.lowercased())"))
            if batch.isEmpty { batch.finishedAt = now() }
        }
        assignment.status = status
        assignment.notes = someoneElseAte ? "Someone else had it" : assignment.notes
        resyncSessions()
        try commit()
    }

    func reopen(_ assignment: MealAssignment) throws {
        guard assignment.status == .ateElse || assignment.status == .skipped else { return }
        assignment.status = .planned
        resyncSessions()
        try commit()
    }

    /// Move a planned meal to another day or meal. Food that's been cooked
    /// keeps its batch and its history; only the plan moves.
    func move(_ assignment: MealAssignment, to date: Date, meal: Meal, occurrenceKey: String, label: String) throws {
        guard assignment.status == .planned else { return }
        let day = calendar.startOfDay(for: date)
        for old in assignments(on: day) where old.occurrenceKey == occurrenceKey && old.status == .planned && old.uid != assignment.uid {
            context.delete(old)
        }
        assignment.date = day
        assignment.meal = meal
        assignment.occurrenceKey = occurrenceKey
        assignment.label = label
        resyncSessions()
        try commit()
    }

    func setServings(_ servings: Double, for assignment: MealAssignment) throws {
        assignment.servings = min(6, max(0.25, servings))
        resyncSessions()
        try commit()
    }

    func togglePin(_ assignment: MealAssignment) throws {
        assignment.pinned.toggle()
        try commit()
    }

    // MARK: - Logging (the bridge to ordinary Steady FoodLogs)

    /// Log a planned meal as eaten. Returns the operation id. Calling it again
    /// for a meal that's already logged returns the existing id and changes
    /// nothing — a double tap or a retry can't log twice.
    @discardableResult
    func log(_ assignment: MealAssignment, servings: Double? = nil, meal: Meal? = nil, at time: Date? = nil) throws -> String {
        if assignment.status == .logged, let op = assignment.operationID { return op }
        let portion = max(0.25, servings ?? assignment.servings)
        let opID = UUID().uuidString
        let logs = makeLogs(for: assignment, servings: portion)
        guard !logs.isEmpty else { throw StoreError.nothingToLog }
        logs.forEach { $0.planningOpID = opID }

        let day = ensureDay(plan: plan, date: assignment.date)
        day.appendFoods(logs, meal: meal ?? assignment.meal, at: time)
        if let batch = batch(assignment.batchID) {
            take(portion, from: batch, storage: assignment.storage)
            batch.record(BatchEvent(kind: .eaten, date: now(), portions: portion, operationID: opID))
            // Everyone else's portions at this meal leave the batch too —
            // inventory falls, the user's intake doesn't.
            if assignment.householdPortions > 0 {
                take(assignment.householdPortions, from: batch, storage: assignment.storage)
                batch.record(BatchEvent(kind: .givenAway, date: now(), portions: assignment.householdPortions,
                                        note: "Household", operationID: opID))
            }
            if batch.isEmpty { batch.finishedAt = now() }
        }
        assignment.servings = portion
        assignment.status = .logged
        assignment.loggedAt = now()
        assignment.operationID = opID
        try commit()
        WidgetSnapshot.refreshTotals(from: day)
        return opID
    }

    /// Undo a planned meal's log: its FoodLogs go, the portion goes back into
    /// the batch where it came from, and the meal is planned again.
    func undoLog(_ assignment: MealAssignment) throws {
        guard assignment.status == .logged, let op = assignment.operationID else { return }
        let day = plan.dayLog(on: assignment.date)
        if let day {
            day.detachFoods(day.foods.filter { $0.planningOpID == op })
        }
        if let batch = batch(assignment.batchID) {
            let back = batch.events.filter { $0.operationID == op && ($0.kind == .eaten || $0.kind == .givenAway) }
                .map(\.portions).reduce(0, +)
            if back > 0 {
                switch assignment.storage {
                case .freezer: batch.freezerPortions += back
                default: batch.fridgePortions += back
                }
                batch.finishedAt = nil
                batch.record(BatchEvent(kind: .returned, date: now(), portions: back, operationID: op))
            }
        }
        assignment.status = .planned
        assignment.loggedAt = nil
        assignment.operationID = nil
        try commit()
        if let day { WidgetSnapshot.refreshTotals(from: day) }
    }

    /// The logs a meal becomes. A saved recipe that hasn't changed since it was
    /// planned logs item by item, exactly like Saved Meals; otherwise the
    /// snapshot taken when it was chosen is what gets logged, so editing a
    /// recipe later can't rewrite what you ate.
    func makeLogs(for assignment: MealAssignment, servings: Double) -> [FoodLog] {
        if let recipe = recipe(assignment.recipeUID), recipe.revision == assignment.recipeRevision,
           !recipe.items.isEmpty, assignment.source != .eatOut {
            return recipe.makeLogs(servings: servings, meal: assignment.meal).map {
                $0.source = "plan"
                return $0
            }
        }
        let nutrition = assignment.perServing.scaled(by: servings)
        guard nutrition.calories > 0 || nutrition.protein > 0 else { return [] }
        var name = assignment.title
        if let restaurant = assignment.restaurant, !restaurant.isEmpty, !name.contains(restaurant) {
            name += " — \(restaurant)"
        }
        let log = FoodLog(name: name, calories: nutrition.calories, proteinGrams: nutrition.protein,
                          source: assignment.source == .eatOut ? "ai" : "plan",
                          meal: assignment.meal, facts: nutrition.facts)
        log.partialNutrition = nutrition.partial
        return [log]
    }

    // MARK: - Cooking

    /// Rebuild the open cooking sessions from what's planned now. Sessions
    /// already cooked are history and never touched; an open session that's
    /// recreated for the same recipe and day keeps its checked-off steps.
    func resyncSessions() {
        let today = calendar.startOfDay(for: now())
        let open = sessions().filter(\.isOpen)
        var progress: [String: [Int]] = [:]
        for session in open {
            progress["\(session.recipeUID)|\(Int(session.plannedDate.timeIntervalSince1970))"] = session.stepsDone
            context.delete(session)
        }
        let planned = allAssignments().filter {
            $0.status == .planned && $0.source == .cook && $0.batchID == nil && $0.date >= today && $0.recipeUID != nil
        }
        var facts: [String: RecipeFacts] = [:]
        for uid in Set(planned.compactMap(\.recipeUID)) {
            guard let recipe = recipe(uid) else { continue }
            facts[uid] = RecipeFacts(uid: uid, title: recipe.name, freezes: recipe.keepsFrozen,
                                     makeFresh: recipe.makeFresh, activeMinutes: recipe.activeMinutesValue,
                                     elapsedMinutes: recipe.elapsedMinutes, crockPot: recipe.crockPot)
        }
        let byWindow = Dictionary(grouping: planned) { $0.windowID ?? "" }
        for (windowID, group) in byWindow {
            let firstCook = window(windowID.isEmpty ? nil : windowID)?.prepDate
            let portions = group.map {
                PlannedPortion(assignmentID: $0.uid, date: $0.date, meal: $0.meal,
                               recipeUID: $0.recipeUID ?? "", production: $0.productionPortions)
            }
            let proposals = PrepPlanner.proposals(portions: portions, recipes: facts,
                                                  firstCookDate: firstCook, today: today, calendar: calendar)
            for proposal in proposals {
                let session = PrepSession(plannedDate: proposal.date, recipeUID: proposal.recipeUID,
                                          title: proposal.title, portions: proposal.portions,
                                          assignmentIDs: proposal.assignmentIDs,
                                          windowID: windowID.isEmpty ? nil : windowID)
                session.stepsDone = progress["\(proposal.recipeUID)|\(Int(session.plannedDate.timeIntervalSince1970))"] ?? []
                context.insert(session)
                for id in proposal.keepingConflicts {
                    group.first { $0.uid == id }?.notes = "Won't keep in the fridge until then and doesn't freeze well — swap it, or cook it again closer to the day."
                }
            }
        }
    }

    /// "Finished cooking": record what was actually made, when, and where it
    /// went. The yield is the user's answer, not the plan's; any portions
    /// beyond what's reserved stay in the batch as free leftovers.
    @discardableResult
    func completeSession(_ session: PrepSession, actualPortions: Double, cookedAt: Date? = nil) throws -> PreparedBatch {
        let cooked = cookedAt ?? now()
        let recipe = recipe(session.recipeUID)
        let linked = allAssignments().filter { session.assignmentIDs.contains($0.uid) && $0.status == .planned }
            .sorted { $0.date < $1.date }
        let freezes = recipe?.keepsFrozen ?? false

        // Fill meals in date order from what was actually made. Only portions
        // that really exist get a reservation; the rest of the plan is told.
        var remaining = max(0, actualPortions)
        var freezer = 0.0
        var reservations: [(MealAssignment, PortionStorage)] = []
        for assignment in linked {
            let need = assignment.productionPortions
            if remaining >= need - 0.001 {
                let storage = PrepPlanner.storage(eatOn: assignment.date, cookedAt: cooked, freezes: freezes, calendar: calendar)
                if storage == .freezer { freezer += need }
                reservations.append((assignment, storage))
                remaining -= need
            } else {
                assignment.storage = nil
                assignment.notes = "Not enough was made for this one — choose something else, or cook again."
            }
        }
        let batch = PreparedBatch(title: session.title, recipeUID: session.recipeUID, sessionID: session.uid,
                                  preparedAt: cooked, portions: actualPortions, freezerPortions: freezer,
                                  freezes: freezes, nutrition: recipe?.servingNutrition ?? linked.first?.perServing ?? .zero,
                                  imageURL: recipe?.imageURL)
        context.insert(batch)
        for (assignment, storage) in reservations {
            assignment.batchID = batch.uid
            assignment.storage = storage
            assignment.source = .ready
        }
        if let recipe {
            recordUsage(for: recipe, portions: session.portions, operationID: session.uid)
        }
        session.completedAt = cooked
        session.batchID = batch.uid
        try commit()
        return batch
    }

    /// Missed prep: move it, or drop it. The food doesn't exist until it's cooked.
    func reschedule(_ session: PrepSession, to date: Date) throws {
        session.plannedDate = calendar.startOfDay(for: date)
        try commit()
    }

    func toggleStep(_ index: Int, in session: PrepSession) throws {
        if session.stepsDone.contains(index) { session.stepsDone.removeAll { $0 == index } }
        else { session.stepsDone.append(index) }
        try commit()
    }

    /// Leftovers you made without a plan — "I cooked a pot of chili".
    @discardableResult
    func addBatch(from recipe: SavedMeal, portions: Double, frozen: Double, cookedAt: Date) throws -> PreparedBatch {
        let batch = PreparedBatch(title: recipe.name, recipeUID: recipe.ensureUID(), sessionID: nil,
                                  preparedAt: cookedAt, portions: portions, freezerPortions: frozen,
                                  freezes: recipe.keepsFrozen, nutrition: recipe.servingNutrition,
                                  imageURL: recipe.imageURL)
        context.insert(batch)
        try commit()
        return batch
    }

    // MARK: - Storage

    func thaw(_ assignment: MealAssignment) throws {
        guard assignment.storage == .freezer, let batch = batch(assignment.batchID) else { return }
        let n = min(assignment.servings, batch.freezerPortions)
        batch.freezerPortions -= n
        batch.fridgePortions += n
        batch.record(BatchEvent(kind: .thawed, date: now(), portions: n))
        assignment.storage = .thawing
        try commit()
    }

    func pack(_ assignment: MealAssignment) throws {
        guard assignment.storage == .fridge || assignment.storage == .thawing else { return }
        assignment.storage = .packed
        assignment.packedAt = now()
        batch(assignment.batchID)?.record(BatchEvent(kind: .packed, date: now(), portions: assignment.servings))
        try commit()
    }

    func freeze(_ portions: Double, of batch: PreparedBatch) throws {
        let n = min(portions, batch.fridgePortions)
        guard n > 0 else { return }
        batch.fridgePortions -= n
        batch.freezerPortions += n
        batch.record(BatchEvent(kind: .froze, date: now(), portions: n))
        try commit()
    }

    func thaw(_ portions: Double, of batch: PreparedBatch) throws {
        let n = min(portions, batch.freezerPortions)
        guard n > 0 else { return }
        batch.freezerPortions -= n
        batch.fridgePortions += n
        batch.record(BatchEvent(kind: .thawed, date: now(), portions: n))
        try commit()
    }

    /// Throw some out, or give it away. Reservations on portions that no
    /// longer exist are released so a meal never claims food that's gone.
    func remove(_ portions: Double, from batch: PreparedBatch, kind: BatchEvent.Kind) throws {
        let n = min(portions, batch.remaining)
        guard n > 0 else { return }
        let fromFridge = min(n, batch.fridgePortions)
        batch.fridgePortions -= fromFridge
        batch.freezerPortions = max(0, batch.freezerPortions - (n - fromFridge))
        batch.record(BatchEvent(kind: kind, date: now(), portions: n))
        if batch.isEmpty { batch.finishedAt = now() }
        var available = batch.remaining
        for assignment in allAssignments().filter({ $0.batchID == batch.uid && $0.status == .planned }).sorted(by: { $0.date < $1.date }) {
            if available >= assignment.servings - 0.001 {
                available -= assignment.servings
            } else {
                assignment.batchID = nil
                assignment.storage = nil
                assignment.source = recipe(assignment.recipeUID)?.hasRecipeDetails == true ? .cook : .saved
                assignment.notes = "The portion for this was used up — choose again or cook more."
            }
        }
        resyncSessions()
        try commit()
    }

    private func take(_ portions: Double, from batch: PreparedBatch, storage: PortionStorage?) {
        if storage == .freezer {
            let n = min(portions, batch.freezerPortions)
            batch.freezerPortions -= n
            batch.fridgePortions = max(0, batch.fridgePortions - (portions - n))
        } else {
            let n = min(portions, batch.fridgePortions)
            batch.fridgePortions -= n
            batch.freezerPortions = max(0, batch.freezerPortions - (portions - n))
        }
    }

    // MARK: - Groceries

    /// Demand from food still to be made or bought. Restaurant orders,
    /// already-cooked food, and saved quick meals ask for nothing.
    func demand() -> [GroceryDemand] {
        var result: [GroceryDemand] = []
        func add(_ recipe: SavedMeal, portions: Double) {
            let factor = portions / max(0.25, recipe.servings)
            for item in recipe.ingredients {
                result.append(GroceryDemand(key: GroceryPlanner.normalize(item.name), name: item.name,
                                            category: item.category,
                                            quantity: item.quantity.map { $0 * factor }, unit: item.unit,
                                            usedIn: recipe.name))
            }
        }
        for session in openSessions() {
            if let recipe = recipe(session.recipeUID) { add(recipe, portions: session.portions) }
        }
        let today = calendar.startOfDay(for: now())
        for a in allAssignments() where a.status == .planned && a.date >= today && a.batchID == nil {
            switch a.source {
            case .cook:
                if let recipe = recipe(a.recipeUID), recipe.makeFresh { add(recipe, portions: a.productionPortions) }
            case .buy:
                if let recipe = recipe(a.recipeUID), recipe.hasRecipeDetails {
                    add(recipe, portions: a.productionPortions)
                } else {
                    result.append(GroceryDemand(key: GroceryPlanner.normalize(a.title), name: a.title, category: .other,
                                                quantity: max(1, a.productionPortions), unit: .count,
                                                usedIn: "\(a.label), \(a.date.formatted(.dateTime.weekday(.abbreviated)))"))
                }
            default: break
            }
        }
        return result
    }

    /// Purchases still worth counting: recent ones. Three-week-old produce
    /// isn't sensibly "already bought" for next week's plan.
    func activePurchases() -> [GroceryPurchase] {
        let cutoff = calendar.date(byAdding: .day, value: -21, to: now()) ?? now()
        return purchases().filter { $0.date >= cutoff }
    }

    func groceryLines() -> [GroceryLine] {
        GroceryPlanner.lines(demand: demand(), extras: extras(), pantry: prefs.pantry,
                             staples: prefs.staples, purchases: activePurchases())
    }

    func trip(lines: [GroceryLine]? = nil) -> TripPlan {
        let lines = lines ?? groceryLines()
        let p = prefs
        return TripOptimizer.plan(lines: lines, prices: p.prices, overrides: storeOverrides,
                                  stores: plan.preferredStores, primary: p.primaryStore ?? plan.preferredStores.first,
                                  maxStops: p.maxStops, extraStopThreshold: p.extraStopMinSavings)
    }

    private var storeOverrides: [String: String] {
        UserDefaults.standard.dictionary(forKey: "food.storeOverrides") as? [String: String] ?? [:]
    }

    func setStoreOverride(_ store: String?, for key: String) {
        var all = storeOverrides
        all[key] = store
        UserDefaults.standard.set(all, forKey: "food.storeOverrides")
    }

    func storeOverride(for key: String) -> String? { storeOverrides[key] }

    /// Bought it. Records the quantity still needed (or what you say you
    /// bought), so a later swap shows the difference instead of forgetting.
    func markBought(_ line: GroceryLine, store: String?, price: Double? = nil) throws {
        if let extraID = line.extraID, let extra = extras().first(where: { $0.uid == extraID }) {
            extra.boughtAt = now()
            try commit()
            return
        }
        let op = UUID().uuidString
        let amounts = line.toBuy.isEmpty ? [FoodBaseUnit.count: 1] : line.toBuy
        for (unit, quantity) in amounts {
            context.insert(GroceryPurchase(key: line.key, name: line.name, quantity: quantity, unit: unit,
                                           store: store, price: price, date: now(), operationID: op))
        }
        if let price, let store {
            plan.updateFoodPlanning {
                $0.prices[line.key, default: [:]][store] = PriceQuote(amount: price, currency: Money.localCode, package: nil,
                                                                      basis: .actual, observedAt: now(),
                                                                      coversQuantity: amounts.values.reduce(0, +))
            }
        }
        try commit()
    }

    /// Take back the most recent purchase of this item — the checkbox undo.
    func unmarkBought(_ line: GroceryLine) throws {
        if let extraID = line.extraID, let extra = extras().first(where: { $0.uid == extraID }) {
            extra.boughtAt = nil
            try commit()
            return
        }
        let mine = activePurchases().filter { $0.key == line.key && !$0.isUse }
        guard let last = mine.last else { return }
        for purchase in mine where purchase.operationID == last.operationID { context.delete(purchase) }
        try commit()
    }

    /// Something bought for a plan that changed: keep it (it stays as food in
    /// the kitchen) or say it's gone.
    func discardSurplus(_ line: GroceryLine) throws {
        for (unit, quantity) in line.surplus {
            context.insert(GroceryPurchase(key: line.key, name: line.name, quantity: quantity, unit: unit, kind: "used"))
        }
        try commit()
    }

    /// "Have it": nil quantity = enough; a number = a partial amount.
    func setHave(_ line: GroceryLine, quantity: Double?, unit: FoodBaseUnit?) throws {
        plan.updateFoodPlanning { $0.pantry[line.key] = PantryEntry(quantity: quantity, unitRaw: unit?.rawValue) }
        try commit()
    }

    func clearHave(_ line: GroceryLine) throws {
        plan.updateFoodPlanning {
            $0.pantry[line.key] = nil
            $0.staples.remove(line.key)
        }
        try commit()
    }

    func setStaple(_ line: GroceryLine, _ on: Bool) throws {
        plan.updateFoodPlanning {
            if on { $0.staples.insert(line.key) } else { $0.staples.remove(line.key) }
        }
        try commit()
    }

    func addExtra(name: String, quantity: Double, category: GroceryCategory) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        context.insert(GroceryExtra(name: trimmed, quantity: max(1, quantity), category: category))
        try commit()
    }

    func removeExtra(_ line: GroceryLine) throws {
        guard let id = line.extraID, let extra = extras().first(where: { $0.uid == id }) else { return }
        context.delete(extra)
        try commit()
    }

    /// Cooking used the ingredients: record it against purchases (and partial
    /// pantry amounts), so the next list doesn't count them twice.
    private func recordUsage(for recipe: SavedMeal, portions: Double, operationID: String) {
        let factor = portions / max(0.25, recipe.servings)
        var ledger: [String: [FoodBaseUnit: Double]] = [:]
        for purchase in activePurchases() {
            ledger[purchase.key, default: [:]][purchase.unit, default: 0] += purchase.isUse ? -purchase.quantity : purchase.quantity
        }
        var pantry = prefs.pantry
        for item in recipe.ingredients {
            guard let quantity = item.quantity else { continue }
            let key = GroceryPlanner.normalize(item.name)
            var need = quantity * factor
            let bought = max(0, ledger[key]?[item.unit] ?? 0)
            let used = min(need, bought)
            if used > 0 {
                context.insert(GroceryPurchase(key: key, name: item.name, quantity: used, unit: item.unit,
                                               kind: "used", operationID: operationID))
                ledger[key, default: [:]][item.unit, default: 0] -= used
                need -= used
            }
            if need > 0, var entry = pantry[key], let have = entry.quantity, entry.unit == item.unit {
                entry.quantity = max(0, have - need)
                pantry[key] = entry
            }
        }
        if pantry != prefs.pantry { plan.updateFoodPlanning { $0.pantry = pantry } }
    }

    // MARK: - Readiness and agenda

    func readiness(_ a: MealAssignment, lines: [GroceryLine]? = nil) -> Readiness {
        let recipe = recipe(a.recipeUID)
        let session = openSessions().first { $0.assignmentIDs.contains(a.uid) }
        let batch = batch(a.batchID)
        var covered = true
        if let recipe, a.batchID == nil, a.source == .cook || a.source == .buy {
            let lines = lines ?? groceryLines()
            let keys = Set(recipe.ingredients.map { GroceryPlanner.normalize($0.name) })
            covered = !lines.contains { keys.contains($0.key) && !$0.isCovered }
        } else if a.source == .buy {
            let key = GroceryPlanner.normalize(a.title)
            covered = !(lines ?? groceryLines()).contains { $0.key == key && !$0.isCovered }
        }
        let facts = ReadinessExplainer.Facts(status: a.status, source: a.source, date: a.date,
                                             restaurant: a.restaurant, storage: a.storage,
                                             batchAgeDays: batch?.daysOld(now: now(), calendar: calendar),
                                             batchFreezes: batch?.freezes ?? false,
                                             session: session.map { ($0.plannedDate, $0.completedAt != nil) },
                                             ingredientsCovered: covered,
                                             makeFresh: recipe?.makeFresh ?? false,
                                             activeMinutes: recipe?.activeMinutes,
                                             logRemoved: a.status == .logged && !logStillExists(a))
        return ReadinessExplainer.explain(facts, today: now(), calendar: calendar)
    }

    /// The next few things worth doing. Shopping only shows up once cooking
    /// is close, so planning ahead never nags you to shop early.
    func agenda(lines: [GroceryLine]? = nil) -> [PrepAgendaItem] {
        let today = calendar.startOfDay(for: now())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let lines = lines ?? groceryLines()
        var items: [PrepAgendaItem] = []
        let open = openSessions()
        let upcoming = allAssignments().filter { $0.status == .planned && $0.date >= today }

        let toBuy = lines.filter { !$0.isCovered }
        let soonCook = open.contains { PrepPlanner.days(from: today, to: $0.plannedDate, calendar) <= 2 }
        let soonBuy = upcoming.contains { $0.source == .buy && PrepPlanner.days(from: today, to: $0.date, calendar) <= 2 }
        if !toBuy.isEmpty && (soonCook || soonBuy) {
            let stores = trip(lines: lines).stops.map(\.store)
            items.append(PrepAgendaItem(id: "shop", kind: .shop, title: "Go shopping",
                                        detail: (stores.isEmpty ? "" : stores.joined(separator: " + ") + " · ")
                                            + "\(toBuy.count) item\(toBuy.count == 1 ? "" : "s")",
                                        targetID: nil))
        }

        for session in open where session.plannedDate <= today {
            let late = session.plannedDate < today
            let recipe = recipe(session.recipeUID)
            let still = upcoming.contains { session.assignmentIDs.contains($0.uid) }
            guard !late || still else { continue }
            var detail = "\(QuantityFormatter.servings(session.portions)) portions"
            if let recipe {
                detail += " · about \(recipe.activeMinutesValue) min hands-on"
                if recipe.elapsedMinutes > recipe.activeMinutesValue + 15 {
                    detail += ", ready in \(Self.duration(recipe.elapsedMinutes))"
                }
                if recipe.crockPot { detail += ". Start the slow cooker first." }
            }
            items.append(PrepAgendaItem(id: "cook-\(session.uid)", kind: .cook,
                                        title: late ? "Not too late: cook \(session.title)" : "Cook \(session.title) today",
                                        detail: detail, targetID: session.uid))
        }

        let thawing = upcoming.filter { $0.storage == .freezer && $0.date <= tomorrow }
        for a in thawing {
            items.append(PrepAgendaItem(id: "thaw-\(a.uid)", kind: .thaw,
                                        title: a.date <= today ? "Thaw \(a.title) for \(a.label.lowercased())" : "Tonight: move tomorrow's \(a.label.lowercased()) to the fridge",
                                        detail: "\(QuantityFormatter.servings(a.servings)) × \(a.title)", targetID: a.uid))
        }

        let p = prefs
        for a in upcoming where a.meal == .lunch && calendar.isDate(a.date, inSameDayAs: tomorrow)
            && p.isWorkDay(a.date, calendar: calendar) && (a.storage == .fridge || a.storage == .thawing) {
            var detail = a.title
            if !p.workHasFridge { detail += ". No fridge at work — pack an ice pack." }
            if let recipe = recipe(a.recipeUID) {
                if recipe.serve == .reheat && !p.workHasMicrowave { detail += " Needs reheating and there's no microwave at work." }
                if let notes = recipe.packNotes, !notes.isEmpty { detail += " \(notes)" }
            }
            items.append(PrepAgendaItem(id: "pack-\(a.uid)", kind: .pack, title: "Pack tomorrow's lunch",
                                        detail: detail, targetID: a.uid))
        }

        for batch in batches() where batch.fridgePortions > 0.01 && batch.daysOld(now: now(), calendar: calendar) > PrepPlanner.maxFridgeDays + 1 {
            items.append(PrepAgendaItem(id: "old-\(batch.uid)", kind: .attention,
                                        title: "Check the \(batch.title)",
                                        detail: "Cooked \(batch.daysOld(now: now(), calendar: calendar)) days ago. Leftovers are best eaten within 3–4 days, or frozen.",
                                        targetID: batch.uid))
        }
        return items
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 90 ? "about \(Int((Double(minutes) / 60).rounded())) h" : "\(minutes) min"
    }

    // MARK: - Saving

    func commit() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw StoreError.saveFailed(error.localizedDescription)
        }
        FoodSideEffects.publish(store: self)
    }
}

/// Things that follow a committed change: reminders and the shopping widget.
/// Run after persistence succeeds, and idempotent, so retrying is harmless.
@MainActor
enum FoodSideEffects {
    static var suspended = false

    static func publish(store: FoodPlanningStore) {
        guard !suspended else { return }
        let lines = store.groceryLines()
        ShoppingPublisher.publish(store: store, lines: lines)
        FoodNotifications.reschedule(store: store, lines: lines)
    }
}
