import Foundation
import SwiftData

/// History from another app's export, read and ready to look over. Nothing is
/// sent anywhere, and nothing is kept until `apply`.
struct OtherAppImport {
    enum Source: String { case strong = "Strong", hevy = "Hevy", myFitnessPal = "MyFitnessPal" }

    struct Lift: Equatable {
        var exercise: String
        var reps: Int
        /// In whichever unit the file uses.
        var weight: Double?
        var type: SetType = .normal
        var superset: String?
    }
    struct Workout: Equatable {
        var start: Date
        var name: String
        var minutes: Int
        var lifts: [Lift] = []
        var miles: Double?
        var calories: Int?
        var hasTime = true
    }
    struct Food: Equatable {
        var day: Date
        var meal: Meal
        var name: String
        var calories: Int
        var protein: Double
        var facts: NutritionFacts
    }
    struct Weight: Equatable { var day: Date; var amount: Double }

    var sources: [Source] = []
    var workouts: [Workout] = []
    var foods: [Food] = []
    var weights: [Weight] = []
    /// Rows that couldn't be read.
    var skipped = 0
    /// Nil when the file doesn't say, which is when the person is asked.
    var unit: WeightUnit?

    var isEmpty: Bool { workouts.isEmpty && foods.isEmpty && weights.isEmpty }
    var hasWeights: Bool { !weights.isEmpty || workouts.contains { $0.lifts.contains { $0.weight != nil } } }
    var setCount: Int { workouts.reduce(0) { $0 + $1.lifts.count } }
    var dates: ClosedRange<Date>? {
        let all = workouts.map(\.start) + foods.map(\.day) + weights.map(\.day)
        return all.min().flatMap { low in all.max().map { low...$0 } }
    }

    // MARK: Reading

    /// Nil when it isn't an export this knows.
    static func read(_ data: Data) -> OtherAppImport? {
        guard let csv = CSVFile(data) else { return nil }
        if csv.column("exercisetitle") != nil, csv.column("starttime") != nil { return hevy(csv) }
        if csv.column("exercisename") != nil, csv.column("setorder") != nil { return strong(csv) }
        guard csv.column("date") != nil else { return nil }
        if csv.column("calories") != nil, csv.column("meal", "entry") != nil { return diary(csv) }
        if csv.column("exercise") != nil, csv.column("exerciseminutes", "minutes") != nil { return exercise(csv) }
        if csv.column("weight", "weightlbs", "weightlb", "weightkg", "weightkgs") != nil { return weighIns(csv) }
        return nil
    }

    /// Several files at once, as MyFitnessPal sends them.
    mutating func add(_ other: OtherAppImport) {
        sources += other.sources.filter { !sources.contains($0) }
        workouts += other.workouts
        foods += other.foods
        weights += other.weights
        skipped += other.skipped
        if other.hasWeights { unit = unit ?? other.unit }
    }

    private static func dates(_ csv: CSVFile, _ column: Int?) -> CSVDates { CSVDates(csv.rows.compactMap { CSVFile.value($0, column) }) }

    private static func hevy(_ csv: CSVFile) -> OtherAppImport {
        var out = OtherAppImport(sources: [.hevy])
        let title = csv.column("title"), start = csv.column("starttime"), end = csv.column("endtime"), exercise = csv.column("exercisetitle")
        let group = csv.column("supersetid"), type = csv.column("settype"), reps = csv.column("reps")
        let km = csv.column("distancekm"), mi = csv.column("distancemiles")
        let kilos = csv.column("weightkg"), pounds = csv.column("weightlbs", "weightlb")
        // Some exports carry both, with one left at nothing.
        let usesKilos = kilos != nil && (pounds == nil || csv.rows.contains { (csv.number($0, kilos) ?? 0) > 0 })
        out.unit = usesKilos ? .kg : .lb
        let weight = usesKilos ? kilos : pounds
        let dates = dates(csv, start)
        var found: [String: Int] = [:]
        for row in csv.rows {
            guard let when = dates.date(CSVFile.value(row, start)), let name = CSVFile.value(row, exercise) else { out.skipped += 1; continue }
            let workout = CSVFile.value(row, title) ?? "Workout"
            let key = "\(when.timeIntervalSince1970)|\(workout)"
            let i = found[key] ?? {
                let length = dates.date(CSVFile.value(row, end)).map { Int($0.timeIntervalSince(when) / 60) } ?? 0
                out.workouts.append(Workout(start: when, name: workout, minutes: sane(length)))
                found[key] = out.workouts.count - 1
                return out.workouts.count - 1
            }()
            if let far = csv.number(row, mi) ?? csv.number(row, km).map({ $0 / 1.609344 }), far > 0 {
                out.workouts[i].miles = (out.workouts[i].miles ?? 0) + far
            }
            guard let n = csv.number(row, reps), n >= 1, n < 1000 else { continue }
            out.workouts[i].lifts.append(Lift(exercise: name, reps: Int(n), weight: positive(csv.number(row, weight)), type: setType(CSVFile.value(row, type)),
                                              superset: CSVFile.value(row, group).map { "\(Int(when.timeIntervalSince1970))-\($0)" }))
        }
        return out
    }

    private static func strong(_ csv: CSVFile) -> OtherAppImport {
        var out = OtherAppImport(sources: [.strong])
        let date = csv.column("date"), title = csv.column("workoutname"), length = csv.column("duration", "workoutduration"), exercise = csv.column("exercisename")
        let order = csv.column("setorder"), type = csv.column("settype"), reps = csv.column("reps"), unit = csv.column("weightunit")
        let kilos = csv.column("weightkg", "weightkgs"), pounds = csv.column("weightlbs", "weightlb"), weight = kilos ?? pounds ?? csv.column("weight")
        if kilos != nil { out.unit = .kg } else if pounds != nil { out.unit = .lb } else if let said = csv.rows.lazy.compactMap({ CSVFile.value($0, unit) }).first {
            out.unit = said.lowercased().hasPrefix("k") ? .kg : .lb
        }
        let dates = dates(csv, date)
        var found: [String: Int] = [:]
        for row in csv.rows {
            guard let when = dates.date(CSVFile.value(row, date)), let name = CSVFile.value(row, exercise) else { out.skipped += 1; continue }
            let workout = CSVFile.value(row, title) ?? "Workout"
            let key = "\(when.timeIntervalSince1970)|\(workout)"
            let i = found[key] ?? {
                out.workouts.append(Workout(start: when, name: workout, minutes: sane(minutes(CSVFile.value(row, length)))))
                found[key] = out.workouts.count - 1
                return out.workouts.count - 1
            }()
            // "Rest Timer" and "Note" rows sit among the sets.
            let place = CSVFile.value(row, order) ?? ""
            if place.localizedCaseInsensitiveContains("rest") || place.localizedCaseInsensitiveContains("note") { continue }
            guard let n = csv.number(row, reps), n >= 1, n < 1000 else { continue }
            let marked = CSVFile.value(row, type) ?? (Int(place) == nil ? place : nil)
            out.workouts[i].lifts.append(Lift(exercise: name, reps: Int(n), weight: positive(csv.number(row, weight)), type: setType(marked)))
        }
        return out
    }

    /// The official export has a row per meal; other tools give one per food.
    private static func diary(_ csv: CSVFile) -> OtherAppImport {
        var out = OtherAppImport(sources: [.myFitnessPal])
        let date = csv.column("date"), meal = csv.column("meal", "entry"), name = csv.column("foodname", "item", "food", "name")
        let calories = csv.column("calories"), protein = csv.column("proteing", "protein")
        let dates = dates(csv, date)
        func n(_ row: [String], _ names: String...) -> Double {
            for one in names { if let v = csv.number(row, csv.column(one)) { return max(0, v) } }
            return 0
        }
        for row in csv.rows {
            let label = CSVFile.value(row, meal) ?? ""
            if label.lowercased().hasPrefix("total") || (CSVFile.value(row, date) ?? "").lowercased().hasPrefix("total") { continue }
            guard let day = dates.date(CSVFile.value(row, date)), let cal = csv.number(row, calories), cal >= 0, cal < 20_000 else { out.skipped += 1; continue }
            let facts = NutritionFacts(carbsGrams: n(row, "carbohydratesg", "carbohydrates", "carbsg", "carbs"), fatGrams: n(row, "fatg", "fat"),
                                       saturatedFatGrams: n(row, "saturatedfatg", "saturatedfat"), transFatGrams: n(row, "transfatg", "transfat"),
                                       cholesterolMg: n(row, "cholesterolmg", "cholesterol", "cholest"), sodiumMg: n(row, "sodiummg", "sodium"),
                                       fiberGrams: n(row, "fiberg", "fiber"), sugarGrams: n(row, "sugarg", "sugar", "sugars"),
                                       potassiumMg: n(row, "potassiummg", "potassium"))
            let grams = max(0, csv.number(row, protein) ?? 0)
            guard cal > 0 || grams > 0 || facts.carbsGrams > 0 || facts.fatGrams > 0 else { continue }
            out.foods.append(Food(day: Calendar.current.startOfDay(for: day), meal: Self.meal(label), name: CSVFile.value(row, name) ?? "\(label.isEmpty ? "Food" : label) (MyFitnessPal)",
                                  calories: Int(cal.rounded()), protein: grams, facts: facts))
        }
        return out
    }

    private static func exercise(_ csv: CSVFile) -> OtherAppImport {
        var out = OtherAppImport(sources: [.myFitnessPal])
        let date = csv.column("date"), name = csv.column("exercise"), length = csv.column("exerciseminutes", "minutes"), burn = csv.column("exercisecalories", "calories")
        let dates = dates(csv, date)
        for row in csv.rows {
            guard let day = dates.date(CSVFile.value(row, date)), let title = CSVFile.value(row, name) else { out.skipped += 1; continue }
            // A step counter's correction, not something anyone did.
            guard let m = csv.number(row, length), m >= 1, !title.localizedCaseInsensitiveContains("adjustment") else { continue }
            out.workouts.append(Workout(start: Calendar.current.startOfDay(for: day), name: title, minutes: sane(Int(m)),
                                        calories: csv.number(row, burn).flatMap { $0 >= 1 && $0 < 10_000 ? Int($0) : nil }, hasTime: false))
        }
        return out
    }

    private static func weighIns(_ csv: CSVFile) -> OtherAppImport {
        var out = OtherAppImport(sources: [.myFitnessPal])
        let kilos = csv.column("weightkg", "weightkgs"), pounds = csv.column("weightlbs", "weightlb"), date = csv.column("date")
        out.unit = kilos != nil ? .kg : pounds != nil ? .lb : nil
        let dates = dates(csv, date)
        for row in csv.rows {
            guard let day = dates.date(CSVFile.value(row, date)) else { out.skipped += 1; continue }
            // Days with only a waist or a neck have no weight.
            guard let w = csv.number(row, kilos ?? pounds ?? csv.column("weight")), w > 20, w < 1000 else { continue }
            out.weights.append(Weight(day: Calendar.current.startOfDay(for: day), amount: w))
        }
        return out
    }

    // MARK: Small readings

    private static func positive(_ v: Double?) -> Double? { v.flatMap { $0 > 0 && $0 < 5000 ? $0 : nil } }
    private static func sane(_ minutes: Int) -> Int { minutes < 1 ? 45 : min(minutes, 600) }

    static func setType(_ raw: String?) -> SetType {
        switch CSVFile.plain(raw ?? "") {
        case "warmup", "w": .warmup
        case "drop", "dropset", "d": .drop
        case "failure", "f": .failure
        default: .normal
        }
    }

    /// "1h 23m", "55m", "01:23:45", "3600".
    static func minutes(_ raw: String?) -> Int {
        guard let raw = raw?.lowercased() else { return 0 }
        if raw.contains(":") {
            let parts = raw.split(separator: ":").compactMap { Int($0) }
            return parts.count == 3 ? parts[0] * 60 + parts[1] : parts.first ?? 0
        }
        if let seconds = Double(raw) { return Int(seconds / 60) }
        func part(_ unit: Character) -> Int {
            guard let at = raw.firstIndex(of: unit) else { return 0 }
            return Int(String(raw[..<at].reversed().drop { $0 == " " }.prefix { $0.isNumber }.reversed())) ?? 0
        }
        return part("h") * 60 + part("m")
    }

    static func meal(_ label: String) -> Meal {
        let l = label.lowercased()
        if l.contains("breakfast") { return .breakfast }
        if l.contains("lunch") { return .lunch }
        if l.contains("dinner") || l.contains("supper") { return .dinner }
        if l.contains("morning") { return .morningSnack }
        return .afternoonSnack
    }
}

// MARK: - Into Steady

/// Finds the database's name for an exercise when it's the same words in
/// another order: "Squat (Barbell)" is "Barbell Squat". Anything less certain
/// keeps the name it came with.
struct ExerciseNames {
    private var known: [Set<String>: String] = [:]

    init(_ names: [String]) { for name in names where known[Self.words(name)] == nil { known[Self.words(name)] = name } }

    func match(_ name: String) -> String? { known[Self.words(name)] }

    private static func words(_ name: String) -> Set<String> {
        Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w in
            w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") ? String(w.dropLast()) : String(w)
        })
    }
}

extension OtherAppImport {
    /// What an import added, so it can be taken back.
    struct Receipt {
        var workouts = 0, sets = 0, foods = 0, weights = 0
        /// Left alone because Steady already had something there.
        var alreadyThere = 0
        fileprivate(set) var undo: [() -> Void] = []
    }

    /// Adds what isn't there yet, in one save. What's already logged always
    /// wins, so importing twice, or over days logged in both, doubles nothing.
    @MainActor
    func apply(to plan: Plan, context: ModelContext, unit chosen: WeightUnit) throws -> Receipt {
        var receipt = Receipt()
        let unit = self.unit ?? chosen
        func pounds(_ w: Double) -> Double { unit == .kg ? w / 0.45359237 : w }
        let cal = Calendar.current
        var days = Dictionary(plan.days.map { (cal.startOfDay(for: $0.date), $0) }, uniquingKeysWith: { a, _ in a })
        func day(_ date: Date) -> DayLog {
            let start = cal.startOfDay(for: date)
            if let have = days[start] { return have }
            let made = DayLog(date: start)
            plan.days.append(made)
            days[start] = made
            receipt.undo.append {
                // Unless something else has been logged on it since.
                guard !made.hasActivity else { return }
                plan.days.removeAll { $0 === made }
                context.delete(made)
            }
            return made
        }

        let names = ExerciseNames(plan.customExercises.map(\.name) + ExerciseDatabase.shared.exercises.map(\.name))
        var renamed: [String: String] = [:]
        func exercise(_ name: String) -> String {
            if let done = renamed[name.lowercased()] { return done }
            let found = names.match(name) ?? {
                // So it can be picked for a workout like any other.
                let mine = CustomExercise(name: name)
                plan.customExercises.append(mine)
                receipt.undo.append { plan.customExercises.removeAll { $0 === mine }; context.delete(mine) }
                return name
            }()
            renamed[name.lowercased()] = found
            return found
        }

        for w in workouts {
            let log = day(w.start)
            let at = cal.component(.hour, from: w.start) * 60 + cal.component(.minute, from: w.start)
            func sets() -> [SetLog] {
                var counts: [String: Int] = [:]
                return w.lifts.map { l in
                    let name = exercise(l.exercise)
                    defer { counts[name, default: 0] += 1 }
                    let made = SetLog(exerciseName: name, setIndex: counts[name] ?? 0, reps: l.reps, weightLbs: l.weight.map(pounds), type: l.type)
                    made.superset = l.superset
                    return made
                }
            }
            let same = log.workouts.first { have in
                have.name.caseInsensitiveCompare(w.name) == .orderedSame && (!w.hasTime || abs(have.minutesOfDay - at) <= 2)
            }
            // The same session, counted by a watch or sent to Apple Health by
            // the other app: the sets belong with it.
            let recorded = log.workouts.first { have in
                guard have.healthKitID != nil else { return false }
                guard w.hasTime else {
                    // Only a day and a length to go on.
                    return abs(have.minutes - w.minutes) * 4 <= max(have.minutes, w.minutes)
                }
                if have.category == .strength, !w.lifts.isEmpty, abs(have.minutesOfDay - at) <= 30 { return true }
                return RecordedWorkout(id: "", name: w.name, start: w.start, minutes: w.minutes, category: w.lifts.isEmpty ? .cardio : .strength).isSame(as: have)
            }
            if let target = same ?? recorded {
                guard target.sets.isEmpty, !w.lifts.isEmpty else { receipt.alreadyThere += 1; continue }
                let made = sets()
                target.sets = made
                receipt.sets += made.count
                receipt.workouts += 1
                receipt.undo.append { target.sets = []; made.forEach { context.delete($0) } }
                continue
            }
            let made = WorkoutLog(name: w.name, minutes: w.minutes, category: w.lifts.isEmpty ? .cardio : .strength,
                                  startHour: w.hasTime ? at / 60 : 12, startMinute: w.hasTime ? at % 60 : 0)
            made.createdAt = w.hasTime ? w.start : w.start.addingTimeInterval(12 * 3600)
            made.recordedMiles = w.miles
            made.recordedCalories = w.calories
            made.sets = sets()
            log.workouts.append(made)
            receipt.workouts += 1
            receipt.sets += made.sets.count
            receipt.undo.append { log.workouts.removeAll { $0 === made }; context.delete(made) }
        }

        // Decided before any are added: a meal already logged stays as it is.
        struct Slot: Hashable { let day: Date, meal: Meal? }
        let logged = Set(days.flatMap { start, log in log.foods.map { Slot(day: start, meal: $0.meal) } })
        for food in foods {
            guard !logged.contains(Slot(day: food.day, meal: food.meal)) else { receipt.alreadyThere += 1; continue }
            let log = day(food.day)
            let made = FoodLog(name: food.name, calories: food.calories, proteinGrams: Int(food.protein.rounded()), source: "custom", facts: food.facts)
            log.appendFoods([made], meal: food.meal)
            receipt.foods += 1
            receipt.undo.append { log.foods.removeAll { $0 === made }; context.delete(made) }
        }

        for weight in weights {
            let log = day(weight.day)
            guard log.weight == nil else { receipt.alreadyThere += 1; continue }
            log.weight = pounds(weight.amount)
            receipt.weights += 1
            receipt.undo.append { log.weight = nil }
        }
        do { try context.save() } catch {
            context.rollback()
            throw error
        }
        return receipt
    }
}

extension OtherAppImport.Receipt {
    @MainActor func takeBack(_ context: ModelContext) throws {
        undo.reversed().forEach { $0() }
        try context.save()
    }
}
