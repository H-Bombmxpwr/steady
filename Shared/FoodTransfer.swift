import Foundation
import SwiftData

// Moving and copying logged food between meals and days.

extension Plan {
    /// When `meal` happens on this person's day: their meal schedule's time
    /// (an enabled slot first, then any slot for it), falling back to the
    /// meal's typical hour when the schedule doesn't have it.
    func mealMinutes(_ meal: Meal) -> Int {
        let slots = orderedMealSlots.filter { $0.meal == meal }
        return (slots.first(where: \.enabled) ?? slots.first)?.minutesOfDay
            ?? meal.typicalMinutesOfDay
    }

    /// Moves or copies `foods` (all logged on `source`) into `meal` on
    /// `date`. Copies are new entries — not favorited, not tied to any
    /// planning operation — and the originals stay put. Returns the foods
    /// now sitting in the target meal, in order.
    @discardableResult
    func transferFoods(_ foods: [FoodLog], from source: DayLog, to meal: Meal,
                       on date: Date, copy: Bool) -> [FoodLog] {
        let ordered = foods.sorted { $0.occurredAt < $1.occurredAt }
        guard !ordered.isEmpty else { return [] }
        let target = Calendar.current.isDate(source.date, inSameDayAs: date)
            ? source : ensureDay(plan: self, date: date)
        let minutes = mealMinutes(meal)

        let landing: [FoodLog]
        if !copy && target === source {
            source.moveFoods(ordered, to: meal, emptyMealMinutes: minutes)
            landing = ordered
        } else {
            // A copy is a new entry. A move to another day is too, carrying
            // the original's identity (favorite, planning link, when it was
            // logged) before the original goes: re-parenting a food between
            // days isn't reliable in SwiftData without an inverse
            // relationship, and the food can end up on neither day.
            landing = ordered.map { $0.duplicate(keepingIdentity: !copy) }
            // Timed before they join the day, so "right after what's there"
            // only sees what was there.
            target.place(landing, in: meal, emptyMealMinutes: minutes)
            target.foods.append(contentsOf: landing)
            if !copy { source.detachFoods(ordered) }
        }

        try? modelContext?.save()
        WidgetSnapshot.refreshTotals(from: source)
        if target !== source { WidgetSnapshot.refreshTotals(from: target) }
        return landing
    }
}

extension FoodLog {
    /// The same food as a new entry. With `keepingIdentity` it's the same
    /// log in a new place — favorite, planning link and logging time kept;
    /// without, a fresh copy that isn't favorited or tied to any planning.
    func duplicate(keepingIdentity: Bool) -> FoodLog {
        let c = FoodLog(name: name, calories: calories, proteinGrams: proteinGrams,
                        grams: grams, source: source, density: density,
                        meal: meal, facts: facts)
        c.partialNutrition = partialNutrition
        if keepingIdentity {
            c.favorite = favorite
            c.planningOpID = planningOpID
            c.createdAt = createdAt
        }
        return c
    }
}

extension DayLog {
    /// Reassigns `foods` (already on this day) to `meal` and re-times them,
    /// in their current order, right after that meal's other items — or from
    /// `emptyMealMinutes` when the meal has nothing else in it.
    func moveFoods(_ foods: [FoodLog], to meal: Meal, emptyMealMinutes: Int) {
        let ordered = foods.sorted { $0.occurredAt < $1.occurredAt }
        place(ordered, in: meal, emptyMealMinutes: emptyMealMinutes)
    }

    /// Sets meal and clock time for `foods`, a minute apart, after whatever
    /// else of this day's is already in `meal`.
    fileprivate func place(_ foods: [FoodLog], in meal: Meal, emptyMealMinutes: Int) {
        let cal = Calendar.current
        let moving = Set(foods.map(\.persistentModelID))
        let start: Date
        if let last = self.foods(for: meal).last(where: { !moving.contains($0.persistentModelID) }) {
            start = cal.date(byAdding: .minute, value: 1, to: last.occurredAt) ?? last.occurredAt
        } else {
            start = cal.date(bySettingHour: emptyMealMinutes / 60, minute: emptyMealMinutes % 60,
                             second: 0, of: cal.startOfDay(for: date)) ?? date
        }
        for (i, f) in foods.enumerated() {
            f.meal = meal
            f.setEatenTime(cal.date(byAdding: .minute, value: i, to: start) ?? start, onDayOf: date)
        }
    }
}
