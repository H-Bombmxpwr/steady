#if DEBUG
import Foundation
import SwiftData

/// `-seedDocs weight|athlete|race|health`: an invented person with months of
/// varied days, a cookbook and a planned week, for the pictures in the docs
/// (scripts/docs-screenshots.sh). The other seeds stay small, so tests can
/// know what's in them.
enum DocsSeed {
    enum Who: String { case weight, athlete, race, health }

    static var asked: Who? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "-seedDocs"), i + 1 < args.count else { return nil }
        return Who(rawValue: args[i + 1])
    }

    private static let cal = Calendar.current
    private static var today: Date { cal.startOfDay(for: Date()) }
    private static func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today)! }

    static func fill(_ who: Who, _ context: ModelContext) {
        guard ((try? context.fetch(FetchDescriptor<Plan>())) ?? []).isEmpty else { return }
        let plan: Plan
        switch who {
        case .weight: plan = weightLoss(context)
        case .athlete, .race: plan = athlete(context, racing: who == .race)
        case .health: plan = generalHealth(context)
        }
        for goal in [DailyGoal.photo, .supplements] { plan.setTracking(goal, false) }
        UserDefaults.standard.set(true, forKey: DragTip.key)
        presets(plan)
        kitchen(plan, context)
        try? context.save()
    }

    // MARK: Food

    private struct Dish {
        let name: String, cal: Int, protein: Int, grams: Double
        let carbs, fat, sat, sodium, fiber, sugar, added, potassium, calcium, iron: Double

        func log(_ meal: Meal, _ hour: Int, _ minute: Int, on date: Date, scale: Double) -> FoodLog {
            var f = NutritionFacts()
            f.carbsGrams = carbs; f.fatGrams = fat; f.saturatedFatGrams = sat; f.sodiumMg = sodium; f.fiberGrams = fiber
            f.sugarGrams = sugar; f.addedSugarGrams = added; f.potassiumMg = potassium; f.calciumMg = calcium; f.ironMg = iron
            f.cholesterolMg = Double(protein) * 1.6
            let food = FoodLog(name: name, calories: Int(Double(cal) * scale), proteinGrams: Int(Double(protein) * scale),
                               grams: grams * scale, source: "custom", meal: meal, facts: f.scaled(by: scale))
            food.density = FoodDensity(caloriesPer100g: Double(cal) / grams * 100)?.rawValue
            food.setEatenTime(cal_(hour, minute, date), onDayOf: date)
            return food
        }
        private func cal_(_ h: Int, _ m: Int, _ d: Date) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: d) ?? d }
    }

    private static let breakfasts = [
        Dish(name: "Greek yogurt, berries & granola", cal: 395, protein: 28, grams: 340, carbs: 48, fat: 10, sat: 3, sodium: 130, fiber: 7, sugar: 24, added: 6, potassium: 420, calcium: 280, iron: 1.8),
        Dish(name: "Eggs & avocado toast", cal: 430, protein: 22, grams: 260, carbs: 30, fat: 25, sat: 6, sodium: 520, fiber: 9, sugar: 3, added: 1, potassium: 610, calcium: 110, iron: 3.4),
        Dish(name: "Overnight oats with banana", cal: 425, protein: 20, grams: 380, carbs: 62, fat: 11, sat: 2, sodium: 150, fiber: 9, sugar: 19, added: 4, potassium: 640, calcium: 260, iron: 2.9)]
    private static let lunches = [
        Dish(name: "Chicken burrito bowl", cal: 585, protein: 45, grams: 460, carbs: 62, fat: 17, sat: 4, sodium: 690, fiber: 12, sugar: 6, added: 0, potassium: 980, calcium: 120, iron: 4.1),
        Dish(name: "Turkey & hummus wrap", cal: 500, protein: 36, grams: 310, carbs: 48, fat: 18, sat: 4, sodium: 820, fiber: 8, sugar: 5, added: 2, potassium: 560, calcium: 140, iron: 3.6),
        Dish(name: "Lentil soup & sourdough", cal: 480, protein: 26, grams: 520, carbs: 70, fat: 10, sat: 2, sodium: 760, fiber: 14, sugar: 8, added: 1, potassium: 890, calcium: 90, iron: 6.2)]
    private static let snacks = [
        Dish(name: "Apple & peanut butter", cal: 250, protein: 7, grams: 210, carbs: 30, fat: 12, sat: 2, sodium: 95, fiber: 6, sugar: 20, added: 1, potassium: 380, calcium: 25, iron: 0.7),
        Dish(name: "Cottage cheese & pineapple", cal: 195, protein: 22, grams: 240, carbs: 18, fat: 4, sat: 2, sodium: 380, fiber: 2, sugar: 14, added: 0, potassium: 260, calcium: 150, iron: 0.4),
        Dish(name: "Almonds & clementines", cal: 235, protein: 8, grams: 150, carbs: 22, fat: 14, sat: 1, sodium: 5, fiber: 6, sugar: 14, added: 0, potassium: 430, calcium: 120, iron: 1.2)]
    private static let dinners = [
        Dish(name: "Sheet-pan salmon & potatoes", cal: 610, protein: 44, grams: 480, carbs: 48, fat: 27, sat: 5, sodium: 480, fiber: 7, sugar: 6, added: 0, potassium: 1420, calcium: 90, iron: 3.1),
        Dish(name: "Turkey chili", cal: 545, protein: 46, grams: 470, carbs: 50, fat: 18, sat: 5, sodium: 720, fiber: 14, sugar: 9, added: 1, potassium: 1180, calcium: 130, iron: 6.0),
        Dish(name: "Lemon chicken with rice", cal: 590, protein: 48, grams: 450, carbs: 66, fat: 15, sat: 3, sodium: 560, fiber: 5, sugar: 5, added: 0, potassium: 820, calcium: 80, iron: 2.8),
        Dish(name: "Peanut noodles with tofu", cal: 580, protein: 27, grams: 410, carbs: 68, fat: 23, sat: 4, sodium: 790, fiber: 8, sugar: 9, added: 3, potassium: 640, calcium: 210, iron: 4.4)]

    private static let shake = Dish(name: "Protein shake", cal: 150, protein: 30, grams: 380, carbs: 5, fat: 2, sat: 1, sodium: 160, fiber: 1, sugar: 3, added: 0, potassium: 310, calcium: 240, iron: 0.6)

    private static func eat(_ log: DayLog, _ i: Int, scale: Double, isToday: Bool) {
        let add = { (d: Dish, m: Meal, h: Int, min: Int) in log.foods.append(d.log(m, h, min, on: log.date, scale: scale)) }
        add(breakfasts[i % 3], .breakfast, 7, 5 + i % 3 * 5)
        add(shake, .breakfast, 7, 10)
        add(lunches[(i + i / 3) % 3], .lunch, 12, 20 + i % 3 * 10)
        add(snacks[(i + 1) % 3], .afternoonSnack, 15, 30)
        // Today's dinner is still only planned.
        if !isToday { add(dinners[i % 4], .dinner, 18, 40 + i % 3 * 10) }
    }

    // MARK: The three people

    private static func weightLoss(_ context: ModelContext) -> Plan {
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -36, to: Date())!, heightInches: 70, sex: .male, activityLevel: .light)
        let span = 84
        let plan = Plan(startDate: day(-span), startingWeight: 204, goalWeight: 180, paceLbsPerWeek: 0.75, proteinTargetGrams: 120)
        context.insert(profile); context.insert(plan)
        week(plan, [(0, "Upper Body", 45, 18, .strength), (1, "Brisk Walk", 40, 8, .cardio), (3, "Lower Body", 50, 18, .strength), (5, "Upper Body", 45, 18, .strength)])
        for i in 0...span {
            let log = DayLog(date: day(i - span)), x = Double(i), ago = span - i
            plan.days.append(log)
            // A few missed days, further back.
            if [9, 23, 24, 41, 58].contains(i) { continue }
            log.weight = round10(204 - x * 0.146 + sin(x * 1.7) * 0.7 + cos(x * 0.6) * 0.5)
            log.waterOunces = ago == 0 ? 72 : [112, 108, 120, 112, 108, 88][i % 6]
            eat(log, i, scale: 0.92, isToday: ago == 0)
            switch ago % 7 {
            case 0 where ago > 0, 2: log.workouts.append(lift(upper, week: i / 7, name: "Upper Body", minutes: 45))
            case 4: log.workouts.append(lift(lower, week: i / 7, name: "Lower Body", minutes: 50))
            case 6: log.workouts.append(WorkoutLog(name: "Brisk Walk", minutes: 40, outdoor: true, category: .cardio, intensity: .easy, startHour: 8, startMinute: 0))
            default: break
            }
        }
        return plan
    }

    private static func athlete(_ context: ModelContext, racing: Bool) -> Plan {
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -31, to: Date())!, heightInches: 66, sex: .female, activityLevel: .moderate, mode: .athlete)
        let span = 77
        let plan = Plan(startDate: day(-span), startingWeight: 138, goalWeight: 138, paceLbsPerWeek: 0, proteinTargetGrams: 115)
        plan.eatAtMaintenance = true
        context.insert(profile); context.insert(plan)
        for i in 0...span {
            let log = DayLog(date: day(i - span)), x = Double(i), ago = span - i, weeks = Double(i) / 7
            plan.days.append(log)
            log.weight = round10(138 + sin(x / 5) * 0.6 + cos(x * 1.3) * 0.4)
            log.waterOunces = ago == 0 ? 88 : [144, 128, 136, 112][i % 4]
            eat(log, i, scale: 1.18, isToday: ago == 0)
            func run(_ name: String, _ miles: Double, _ pace: Double, _ intensity: WorkoutIntensity, _ beats: Int) {
                let w = WorkoutLog(name: name, minutes: Int(miles * pace), outdoor: true, category: .cardio, intensity: intensity, startHour: 7, startMinute: 0)
                w.recordedMiles = miles; w.recordedHeartRate = beats; w.recordedCalories = Int(miles * 98)
                log.workouts.append(w)
            }
            guard ago > 0 else { continue }
            switch ago % 7 {
            case 0: run("Tempo Run", 4 + (weeks * 0.2 * 10).rounded() / 10, 8.4, .hard, 164)
            case 2: log.workouts.append(lift(lower, week: i / 7, name: "Lower Body", minutes: 50))
            case 3: run("Easy Run", 4, 9.6, .easy, 138)
            case 5: run("Long Run", min(10, 5 + (weeks * 0.5 * 2).rounded() / 2), 9.8, .moderate, 146)
            case 6: log.workouts.append(lift(upper, week: i / 7, name: "Upper Body", minutes: 45))
            default: break
            }
        }
        for (ago, temp, lost, drank) in [(-24, 56.0, 1.4, 18), (-9, 74.0, 1.9, 24)] {
            plan.sweatTests.append(SweatTest(date: day(ago), preWeightLbs: 138.6, postWeightLbs: 138.6 - lost, fluidOunces: Double(drank), minutes: 75,
                                             category: .cardio, intensity: .moderate, tempF: temp, humidityPercent: 55))
        }
        if racing {
            week(plan, [(1, "Upper Body", 45, 17, .strength), (5, "Lower Body", 50, 17, .strength)])
            let race = cal.date(bySettingHour: 8, minute: 0, second: 0, of: day(66))!
            let from = day(-28)
            plan.setRace(RaceGoal(distance: .half, date: race, goalSeconds: 1 * 3600 + 55 * 60, weeklyMiles: 18, longestMiles: 8, easyPace: 9.6, start: from), now: from)
        } else {
            let ahead: [(Int, String, Int, Int, WorkoutCategory, WorkoutIntensity, Double?, Double?)] = [
                (0, "Tempo Run", 70, 18, .cardio, .hard, 82, 8), (1, "Upper Body", 45, 17, .strength, .moderate, nil, nil),
                (2, "Long Run", 105, 8, .cardio, .moderate, 105, 11), (4, "Easy Run", 40, 7, .cardio, .easy, 32, 4),
                (5, "Lower Body", 50, 17, .strength, .moderate, nil, nil), (6, "Hill Repeats", 60, 7, .cardio, .hard, 74, 6)]
            for w in ahead {
                plan.plannedWorkouts.append(PlannedWorkout(date: day(w.0), name: w.1, minutes: w.2, hour: w.3, category: w.4, intensity: w.5, tss: w.6, distanceMiles: w.7))
            }
        }
        return plan
    }

    private static func generalHealth(_ context: ModelContext) -> Plan {
        let profile = UserProfile(birthDate: cal.date(byAdding: .year, value: -44, to: Date())!, heightInches: 65, sex: .female, activityLevel: .light, mode: .generalHealth)
        let span = 60
        let plan = Plan(startDate: day(-span), startingWeight: 151, goalWeight: 151, paceLbsPerWeek: 0, proteinTargetGrams: 105)
        plan.eatAtMaintenance = true
        context.insert(profile); context.insert(plan)
        for i in 0...span {
            let log = DayLog(date: day(i - span)), x = Double(i), ago = span - i
            plan.days.append(log)
            log.weight = round10(151 + sin(x / 6) * 0.7 + cos(x * 1.1) * 0.4)
            log.waterOunces = ago == 0 ? 64 : [108, 112, 104, 112][i % 4]
            log.sleepTyped = ago == 0 ? 7.25 : [7.75, 8, 6.75, 7.5, 8.25, 7, 8][i % 7]
            eat(log, i, scale: 0.95, isToday: ago == 0)
            switch ago % 7 {
            case 0: log.workouts.append(WorkoutLog(name: "Morning Walk", minutes: 35, outdoor: true, category: .cardio, intensity: .easy, startHour: 7, startMinute: 0))
            case 1, 4: log.workouts.append(WorkoutLog(name: "Walk", minutes: 30 + i % 3 * 5, outdoor: true, category: .cardio, intensity: .easy, startHour: 12, startMinute: 50))
            case 2: log.workouts.append(WorkoutLog(name: "Yoga", minutes: 40, category: .mobility, intensity: .easy, startHour: 18, startMinute: 0))
            case 5: log.workouts.append(WorkoutLog(name: "Strength", minutes: 35, category: .strength, startHour: 17, startMinute: 30))
            default: break
            }
        }
        for (ago, ldl, hdl, trig, glucose, a1c, ferritin) in [(-56, 124.0, 54.0, 128.0, 97.0, 5.6, 28.0), (-29, 116, 57, 112, 94, 5.5, 36), (-3, 106, 61, 96, 91, 5.4, 47)] {
            let labs = LabResult(date: day(ago))
            labs.ldl = ldl; labs.hdl = hdl; labs.triglycerides = trig; labs.fastingGlucose = glucose; labs.a1c = a1c; labs.ferritin = ferritin
            plan.labs.append(labs)
        }
        return plan
    }

    // MARK: Training

    private static func round10(_ x: Double) -> Double { (x * 10).rounded() / 10 }

    /// By days from today, so there's always something on.
    private static func week(_ plan: Plan, _ entries: [(Int, String, Int, Int, WorkoutCategory)]) {
        for e in entries {
            plan.schedule.append(WorkoutScheduleEntry(weekday: cal.component(.weekday, from: day(e.0)), name: e.1, minutes: e.2, hour: e.3, category: e.4))
        }
    }

    private typealias Lift = (name: String, weight: Double, step: Double, reps: Int)
    private static let lower: [Lift] = [("Barbell Squat", 115, 5, 5), ("Romanian Deadlift", 95, 5, 8), ("Dumbbell Lunges", 25, 2.5, 10)]
    private static let upper: [Lift] = [("Barbell Bench Press - Medium Grip", 95, 2.5, 6), ("Bent Over Barbell Row", 85, 2.5, 8), ("Dumbbell Shoulder Press", 30, 1.25, 10)]

    private static func lift(_ lifts: [Lift], week: Int, name: String, minutes: Int) -> WorkoutLog {
        let w = WorkoutLog(name: name, minutes: minutes, category: .strength, startHour: 17, startMinute: 30)
        for l in lifts {
            for s in 0..<3 {
                // Up most weeks, with one that didn't go.
                let up = Double(week - (week > 5 ? 1 : 0)) * l.step
                w.sets.append(SetLog(exerciseName: l.name, setIndex: s, reps: l.reps + (s == 0 ? 1 : 0), weightLbs: l.weight + up))
            }
        }
        return w
    }

    private static func presets(_ plan: Plan) {
        for (name, lifts, minutes) in [("Upper Body", upper, 45), ("Lower Body", lower, 50)] {
            let p = WorkoutPreset(name: name, defaultMinutes: minutes, category: .strength)
            for (i, l) in lifts.enumerated() {
                p.exercises.append(PresetExercise(name: l.name, orderIndex: i, sets: 3, reps: l.reps, weightLbs: l.weight + 10 * l.step))
            }
            plan.presets.append(p)
        }
    }

    // MARK: Kitchen

    private static func item(_ name: String, _ amount: Double, _ measure: KitchenMeasure, _ category: GroceryCategory, _ note: String? = nil) -> RecipeIngredient {
        RecipeIngredient(name: name, quantity: amount * measure.factor, unit: measure.base, category: category, note: note)
    }

    private static func recipes() -> [SavedMeal] {
        func make(_ name: String, _ servings: Int, _ dish: (Int, Int, Double, Double, Double), _ active: Int, _ total: Int, _ books: [String], freezes: Bool = false,
                  _ summary: String, _ items: [RecipeIngredient], _ steps: [String]) -> SavedMeal {
            let per = ServingNutrition(calories: dish.0, protein: dish.1, facts: .macros(carbs: dish.2, fat: dish.3, fiber: dish.4), partial: false)
            let meal = SavedMeal.recipe(name: name, servings: servings, perPortion: per, ingredients: items, steps: steps)
            meal.summary = summary
            meal.activeMinutes = active; meal.totalMinutes = total
            meal.books = books; meal.origin = .manual
            meal.freezes = freezes; meal.packable = true
            return meal
        }
        return [
            make("Banana Oat Pancakes", 2, (410, 20, 58, 11, 7), 15, 20, ["Breakfasts"], "Blender pancakes with no flour.",
                 [item("rolled oats", 1, .cup, .grains), item("banana", 2, .count, .produce, "ripe"), item("egg", 2, .count, .dairy), item("milk", 0.5, .cup, .dairy), item("cinnamon", 1, .tsp, .spices)],
                 ["Blend everything until smooth.", "Cook in a lightly oiled pan, 2 minutes a side."]),
            make("Overnight Oats", 4, (425, 20, 62, 11, 9), 10, 480, ["Breakfasts", "Meal prep"], "Four breakfasts in ten minutes.",
                 [item("rolled oats", 2, .cup, .grains), item("milk", 2, .cup, .dairy), item("Greek yogurt", 1, .cup, .dairy), item("chia seeds", 0.25, .cup, .grains), item("banana", 2, .count, .produce, "sliced")],
                 ["Stir everything but the banana together and divide between four jars.", "Chill overnight. Top with banana."]),
            make("Lentil Soup", 6, (340, 20, 52, 6, 15), 20, 50, ["Meal prep"], freezes: true, "Better the next day.",
                 [item("brown lentils", 2, .cup, .grains), item("carrot", 3, .count, .produce, "diced"), item("yellow onion", 1, .count, .produce, "diced"), item("vegetable broth", 6, .cup, .canned), item("olive oil", 2, .tbsp, .spices)],
                 ["Soften the onion and carrot in the oil.", "Add the lentils and broth and simmer 35 minutes."]),
            make("Peanut Noodles with Tofu", 4, (580, 27, 68, 23, 8), 25, 30, ["Weeknight dinners"], "Creamy, salty and quick.",
                 [item("spaghetti", 12, .oz, .grains), item("extra-firm tofu", 14, .oz, .protein, "cubed"), item("peanut butter", 0.5, .cup, .canned), item("soy sauce", 3, .tbsp, .canned), item("lime", 1, .count, .produce)],
                 ["Crisp the tofu in a hot pan.", "Boil the noodles and save a cup of the water.", "Whisk the sauce with some of the water and toss it all together."]),
            make("Chicken Burrito Bowls", 4, (585, 45, 62, 17, 12), 30, 40, ["Meal prep"], "Lunches for most of the week.",
                 [item("chicken breast", 1.5, .lb, .protein), item("brown rice", 1.5, .cup, .grains), item("black beans", 1.5, .cup, .canned, "drained"), item("bell pepper", 2, .count, .produce, "sliced"), item("salsa", 1, .cup, .canned), item("avocado", 2, .count, .produce)],
                 ["Cook the rice.", "Season and sear the chicken, then slice it.", "Soften the peppers. Divide everything between four boxes."]),
            make("Lemon Chicken with Rice", 4, (590, 48, 66, 15, 5), 20, 40, ["Weeknight dinners"], "One pan, bright and simple.",
                 [item("chicken thigh", 1.75, .lb, .protein), item("white rice", 1.5, .cup, .grains), item("lemon", 2, .count, .produce), item("chicken broth", 3, .cup, .canned), item("garlic clove", 4, .count, .produce, "minced"), item("olive oil", 1, .tbsp, .spices)],
                 ["Brown the chicken in the oil.", "Stir in the garlic and rice, then the broth and lemon juice.", "Cover and cook 20 minutes."]),
            make("Turkey Chili", 6, (545, 46, 50, 18, 14), 20, 60, ["Weeknight dinners", "Meal prep"], freezes: true, "A pot for tonight and a few for the freezer.",
                 [item("ground turkey", 2, .lb, .protein), item("kidney beans", 3, .cup, .canned, "drained"), item("crushed tomatoes", 3.5, .cup, .canned), item("yellow onion", 1, .count, .produce, "diced"), item("bell pepper", 2, .count, .produce, "diced"), item("chili powder", 2, .tbsp, .spices)],
                 ["Brown the turkey with the onion.", "Add everything else and simmer 40 minutes."]),
            make("Sheet-Pan Salmon & Potatoes", 4, (610, 44, 48, 27, 7), 15, 40, ["Weeknight dinners"], "Dinner on one tray, with fifteen minutes of work.",
                 [item("salmon fillet", 1.5, .lb, .protein), item("baby potatoes", 1.5, .lb, .produce, "halved"), item("broccoli florets", 4, .cup, .produce), item("olive oil", 3, .tbsp, .spices), item("lemon", 1, .count, .produce), item("smoked paprika", 1, .tsp, .spices)],
                 ["Heat the oven to 425°F.", "Toss the potatoes with half the oil and roast for 20 minutes.", "Add the broccoli and salmon, the rest of the oil and the paprika.", "Roast 12 minutes more. Squeeze the lemon over the top."])
        ]
    }

    private static func kitchen(_ plan: Plan, _ context: ModelContext) {
        let all = recipes()
        for (i, r) in all.enumerated() {
            r.createdAt = Date().addingTimeInterval(Double(i - all.count) * 86_400)
            context.insert(r)
        }
        plan.updateFoodPlanning { $0.recipeBooks = ["Weeknight dinners", "Meal prep", "Breakfasts"] }
        // Cook once, eat it on a few days.
        let cooking: [(String, Int, [(Int, Meal)])] = [
            ("Sheet-Pan Salmon & Potatoes", 0, [(0, .dinner)]),
            ("Chicken Burrito Bowls", 1, [(1, .lunch), (2, .lunch), (3, .lunch)]),
            ("Lemon Chicken with Rice", 1, [(1, .dinner)]),
            ("Turkey Chili", 3, [(3, .dinner), (4, .lunch), (5, .dinner)]),
            ("Peanut Noodles with Tofu", 4, [(4, .dinner)])]
        for (name, on, meals) in cooking {
            guard let r = all.first(where: { $0.name == name }) else { continue }
            let eats = meals.map { offset, meal in
                MealAssignment(date: day(offset), meal: meal, occurrenceKey: FoodOccurrence.key(for: meal), label: meal.label, source: .cook,
                               title: r.name, nutrition: r.servingNutrition, recipeUID: r.ensureUID(), recipeRevision: r.revision)
            }
            eats.forEach { context.insert($0) }
            context.insert(PrepSession(plannedDate: day(on), recipeUID: r.ensureUID(), title: r.name, portions: r.servings,
                                       assignmentIDs: eats.map(\.uid), windowID: nil))
        }
        if let soup = all.first(where: { $0.name == "Lentil Soup" }) {
            context.insert(PreparedBatch(title: soup.name, recipeUID: soup.ensureUID(), sessionID: nil, preparedAt: day(-1).addingTimeInterval(64_800),
                                         portions: 5, freezerPortions: 2, freezes: true, nutrition: soup.servingNutrition, imageURL: nil))
        }
        for (name, amount, measure) in [("brown rice", 1.5, KitchenMeasure.cup), ("olive oil", 4, .tbsp), ("chili powder", 2, .tbsp)] {
            context.insert(GroceryPurchase(key: GroceryPlanner.normalize(name), name: name, quantity: amount * measure.factor, unit: measure.base))
        }
    }
}
#endif
