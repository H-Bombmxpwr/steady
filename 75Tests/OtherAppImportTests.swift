import SwiftData
import XCTest
@testable import _5

final class OtherAppImportTests: XCTestCase {
    private func read(_ text: String) throws -> OtherAppImport { try XCTUnwrap(OtherAppImport.read(Data(text.utf8))) }

    private let hevy = """
    "title","start_time","end_time","description","exercise_title","superset_id","exercise_notes","set_index","set_type","weight_kg","reps","distance_km","duration_seconds","rpe"
    "Lower, heavy","15 Sep 2025, 07:48","15 Sep 2025, 09:13","","Squat (Barbell)",0,"",0,"warmup",37.5,10,,0,6
    "Lower, heavy","15 Sep 2025, 07:48","15 Sep 2025, 09:13","","Squat (Barbell)",0,"",1,"normal",100,5,,0,9
    "Lower, heavy","15 Sep 2025, 07:48","15 Sep 2025, 09:13","","Seated Leg Curl (Machine)",0,"",0,"failure",78,12,,0,9.5
    "Lower, heavy","15 Sep 2025, 07:48","15 Sep 2025, 09:13","","Plank",,"",0,"normal",,,,60,
    "Run","16 Sep 2025, 07:00","16 Sep 2025, 07:30","","Running",,"",0,"normal",,,5,1800,
    """

    func testReadsHevy() throws {
        let got = try read(hevy)
        XCTAssertEqual(got.sources, [.hevy])
        XCTAssertEqual(got.unit, .kg)
        XCTAssertEqual(got.workouts.map(\.name), ["Lower, heavy", "Run"])
        XCTAssertEqual(got.workouts[0].minutes, 85)
        XCTAssertEqual(got.workouts[0].lifts.map(\.type), [.warmup, .normal, .failure])
        XCTAssertNotNil(got.workouts[0].lifts[0].superset)
        XCTAssertEqual(got.workouts[0].lifts[0].superset, got.workouts[0].lifts[2].superset)
        XCTAssertEqual(got.workouts[1].miles!, 3.107, accuracy: 0.001)
        XCTAssertEqual(got.skipped, 0)
    }

    func testReadsStrongOldAndNew() throws {
        let old = try read("Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,RPE\n"
            + "2024-11-28 17:36:08,\"B\",1h 5m,\"Bent Over Row (Barbell)\",W,10.0,13.0,0,0.0,\n"
            + "2024-11-28 17:36:08,\"B\",1h 5m,\"Bent Over Row (Barbell)\",1,20.0,5.0,0,0.0,\n"
            + "2024-11-28 17:36:08,\"B\",1h 5m,\"Bent Over Row (Barbell)\",Rest Timer,,,0,90.0,\n")
        XCTAssertNil(old.unit, "the file doesn't say, so the person is asked")
        XCTAssertEqual(old.workouts.count, 1)
        XCTAssertEqual(old.workouts[0].minutes, 65)
        XCTAssertEqual(old.workouts[0].lifts, [.init(exercise: "Bent Over Row (Barbell)", reps: 13, weight: 10, type: .warmup),
                                               .init(exercise: "Bent Over Row (Barbell)", reps: 5, weight: 20)])
        // Semicolons, decimal commas, a byte-order mark and Windows line ends.
        let new = try read("\u{FEFF}Date;Workout Name;Exercise Name;Set Order;Weight;Weight Unit;Reps\r\n2024-01-15 10:30:00;A;Squat;1;82,5;kg;5\r\n")
        XCTAssertEqual(new.unit, .kg)
        XCTAssertEqual(new.workouts.first?.lifts.first?.weight, 82.5)
    }

    func testReadsMyFitnessPal() throws {
        let meals = try read("Date,Meal,Calories,Fat (g),Saturated Fat,Polyunsaturated Fat,Cholesterol,Sodium (mg),Potassium,Carbohydrates (g),Fiber,Sugar,Protein (g),Note\n"
            + "2025-03-01,Breakfast,412.6,12,3,1,40,\"1,436\",200,50,6,12,24.6,\n2025-03-01,Snacks,150,5,1,0,0,80,0,20,2,8,4,\n2025-03-02,Lunch,0,0,0,0,0,0,0,0,0,0,0,\n")
        XCTAssertEqual(meals.foods.count, 2, "an empty meal is nothing to log")
        XCTAssertEqual(meals.foods[0].calories, 413)
        XCTAssertEqual(meals.foods[0].facts.sodiumMg, 1436)
        XCTAssertEqual(meals.foods[0].facts.saturatedFatGrams, 3)
        XCTAssertEqual(meals.foods[1].meal, .afternoonSnack)

        let foods = try read("Date,Entry,Item,Amount,Calories,Carbs,Fat,Protein,Cholest,Sodium,Sugars,Fiber\n"
            + "\"January 1, 2019\",Breakfast,Sweet Potato Soup,2 serving(s),638,103g,15g,32g,52mg,\"3,436mg\",40g,17g\nTOTAL:,,,,638,,,,,,,\n")
        XCTAssertEqual(foods.foods.map(\.name), ["Sweet Potato Soup"])
        XCTAssertEqual(foods.foods[0].facts.carbsGrams, 103)
        XCTAssertEqual(foods.foods[0].facts.cholesterolMg, 52)
        XCTAssertEqual(foods.skipped, 0)

        let weights = try read("Date,Weight\n2025-03-01,181.4\n2025-03-02,\n")
        XCTAssertEqual(weights.weights.map(\.amount), [181.4])
        XCTAssertNil(weights.unit)

        let exercise = try read("Date,Exercise,Type,Exercise Calories,Exercise Minutes,Sets\n2025-03-01,Running,Cardio,300,30,\n2025-03-01,Garmin calorie adjustment,Cardio,120,1,\n")
        XCTAssertEqual(exercise.workouts.map(\.name), ["Running"])
        XCTAssertEqual(exercise.workouts[0].calories, 300)
        XCTAssertNil(OtherAppImport.read(Data("hello, there\n1,2\n".utf8)))
    }

    func testNumbersAndDates() {
        XCTAssertEqual(CSVFile.number("3,436mg"), 3436)
        XCTAssertEqual(CSVFile.number("82,5"), 82.5)
        XCTAssertEqual(CSVFile.number("1.234,5"), 1234.5)
        XCTAssertEqual(CSVFile.number("1,234", commaIsDecimal: true), 1.234)
        XCTAssertNil(CSVFile.number("--"))
        // One day past the 12th settles the whole column.
        let dates = CSVDates(["03/04/2025", "25/04/2025"])
        XCTAssertEqual(Calendar.current.dateComponents([.month, .day], from: dates.date("03/04/2025")!), DateComponents(month: 4, day: 3))
        XCTAssertNil(dates.date("2999-01-01"))
        XCTAssertEqual(["1h 23m", "55m", "01:23:45", "23:45", "3600", "2h", nil].map(OtherAppImport.minutes), [83, 55, 83, 23, 60, 120, 0])
    }

    func testExerciseNamesMatchOnlyWhenTheWordsDo() {
        let names = ExerciseNames(["Barbell Squat", "Hammer Curls", "Front Barbell Squat"])
        XCTAssertEqual(names.match("Squat (Barbell)"), "Barbell Squat")
        XCTAssertEqual(names.match("Hammer Curl"), "Hammer Curls")
        XCTAssertNil(names.match("Squat (Smith Machine)"))
    }

    @MainActor func testAddsOnceKeepsWhatsThereAndCanBeUndone() throws {
        let container = try ModelContainer(for: PersistenceController.shared.container.schema,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let context = container.mainContext
        let plan = Plan(startDate: Date(), startingWeight: 180, goalWeight: 170, paceLbsPerWeek: 1, proteinTargetGrams: 150)
        context.insert(plan)
        let march = Calendar.current.date(from: DateComponents(year: 2025, month: 3, day: 1))!
        let mine = DayLog(date: march)
        mine.weight = 180
        plan.days.append(mine)
        mine.appendFoods([FoodLog(name: "Eggs", calories: 200, proteinGrams: 18)], meal: .breakfast)
        // The same session, already here from Apple Health without its sets.
        let watch = WorkoutLog(name: "Traditional Strength Training", minutes: 84, category: .strength, startHour: 7, startMinute: 50)
        watch.healthKitID = "x"
        let september = DayLog(date: Calendar.current.date(from: DateComponents(year: 2025, month: 9, day: 15))!)
        plan.days.append(september)
        september.workouts.append(watch)
        try context.save()

        var all = try read(hevy)
        all.add(try read("Date,Meal,Calories,Fat (g),Carbohydrates (g),Protein (g)\n2025-03-01,Breakfast,412,12,50,24\n2025-03-01,Lunch,600,20,70,40\n2025-03-01,Lunch,100,0,25,0\n"))
        all.add(try read("Date,Weight\n2025-03-01,79\n2025-03-02,80\n"))
        XCTAssertEqual(all.unit, .kg)

        let first = try all.apply(to: plan, context: context, unit: .lb)
        XCTAssertEqual([first.workouts, first.sets, first.foods, first.weights, first.alreadyThere], [2, 3, 2, 1, 2])
        XCTAssertEqual(september.workouts.count, 1, "the sets joined the recorded session")
        let squat = watch.sets.first { $0.reps == 5 }!
        XCTAssertEqual(squat.exerciseName, "Barbell Squat")
        XCTAssertEqual(squat.weightLbs!, 220.46, accuracy: 0.01)
        XCTAssertEqual(mine.weight, 180)
        XCTAssertEqual(mine.foods.count, 3)
        XCTAssertEqual(plan.days.count, 4)

        let again = try all.apply(to: plan, context: context, unit: .lb)
        XCTAssertTrue(again.undo.isEmpty, "a second go adds nothing")
        XCTAssertEqual(plan.days.count, 4)

        try first.takeBack(context)
        XCTAssertEqual(plan.days.count, 2)
        XCTAssertEqual(mine.foods.map(\.name), ["Eggs"])
        XCTAssertTrue(watch.sets.isEmpty)
        XCTAssertTrue(plan.customExercises.isEmpty)
    }
}
