import Foundation
import SwiftUI

// Plain codable forms (avoid encoding SwiftData @Model types directly)
struct BackupPayload: Codable {
    struct BPhoto: Codable {
        let filename: String
        let createdAt: Date
        let base64JPEG: String   // embedded photo
    }
    struct BWorkout: Codable {
        let name: String
        let minutes: Int
        let outdoor: Bool
        let createdAt: Date
        // Added with the day plan. Optional so older backups still decode.
        var categoryRaw: String? = nil
        var intensityRaw: String? = nil
        var startHour: Int? = nil
        var startMinute: Int? = nil
        var effort: Int? = nil
        var effortNote: String? = nil
    }
    struct BFood: Codable {
        let name: String
        let calories: Int
        let proteinGrams: Int
        let grams: Double?
        let source: String
        // Version 3: the whole log, not just its headline numbers. Optional
        // so older backups still decode.
        var mealRaw: String? = nil
        var createdAt: Date? = nil
        var eatenAt: Date? = nil
        var density: String? = nil
        var favorite: Bool? = nil
        var facts: NutritionFacts? = nil
        var partialNutrition: Bool? = nil
        /// Links a log to the planned meal it came from.
        var planningOpID: String? = nil
        /// The workout it was taken during.
        var workoutKey: String? = nil
    }
    struct BDay: Codable {
        let date: Date
        let weight: Double?
        let waterOunces: Int
        let caloriesEaten: Int
        let proteinGrams: Int
        let standardDrinks: Double
        let takenSupplements: [String]
        let notes: String?
        // The day's shape — a late start, skipped meals, the meal it was
        // planned around. Optional for backwards compatibility.
        var wakeHour: Int? = nil
        var wakeMinute: Int? = nil
        var skippedMealsRaw: [String]? = nil
        var bigMealRaw: String? = nil
        var skippedWorkoutsRaw: [String]? = nil
        let workouts: [BWorkout]
        let foods: [BFood]
        let photos: [BPhoto]
    }
    struct BScheduleEntry: Codable {
        let weekday: Int
        let name: String
        let minutes: Int
        let hour: Int
        let minute: Int
    }
    struct BSupplement: Codable {
        let name: String
        let hour: Int
        let minute: Int
        let remind: Bool
    }
    struct BPreset: Codable {
        let name: String
        let defaultMinutes: Int
        let outdoor: Bool
        let notes: String?
    }
    struct BProfile: Codable {
        let birthDate: Date
        let heightInches: Double
        let sex: String
        let activityLevel: String
    }

    let version: Int
    let exportedAt: Date

    // Plan-level
    let createdAt: Date
    let startDate: Date
    let startingWeight: Double
    let goalWeight: Double
    let paceLbsPerWeek: Double
    let waterGoalOunces: Int
    let waterStepOunces: Int
    let proteinTargetGrams: Int
    let calorieBudgetOverride: Int?
    var macroGoals: MacroGoals? = nil
    var startHistory: StartHistory? = nil

    let profile: BProfile
    let days: [BDay]
    let presets: [BPreset]
    let schedule: [BScheduleEntry]
    let supplements: [BSupplement]
    /// Recipes, meal plans, prepared food, groceries and planning
    /// preferences (version 3+).
    var food: FoodBackup? = nil
}

enum BackupService {
    /// Builds a single JSON file containing profile, plan, days, presets, and embedded photos.
    @MainActor
    static func exportJSON(profile: UserProfile, plan: Plan) throws -> URL {
        let sortedDays = plan.days.sorted { $0.date < $1.date }

        let bDays: [BackupPayload.BDay] = sortedDays.map { d in
            let photos: [BackupPayload.BPhoto] = d.photos.compactMap { p in
                let url = photosDir().appendingPathComponent(p.filename)
                guard let data = try? Data(contentsOf: url) else { return nil }
                return .init(filename: p.filename, createdAt: p.createdAt, base64JPEG: data.base64EncodedString())
            }
            let workouts: [BackupPayload.BWorkout] = d.workouts.map {
                .init(name: $0.name, minutes: $0.minutes, outdoor: $0.outdoor,
                      createdAt: $0.createdAt, categoryRaw: $0.categoryRaw,
                      intensityRaw: $0.intensityRaw, startHour: $0.startHour,
                      startMinute: $0.startMinute, effort: $0.effort, effortNote: $0.effortNote)
            }
            let foods: [BackupPayload.BFood] = d.foods.map {
                .init(name: $0.name, calories: $0.calories, proteinGrams: $0.proteinGrams,
                      grams: $0.grams, source: $0.source, mealRaw: $0.mealRaw, createdAt: $0.createdAt,
                      eatenAt: $0.eatenAt, density: $0.density, favorite: $0.favorite, facts: $0.facts,
                      partialNutrition: $0.partialNutrition, planningOpID: $0.planningOpID, workoutKey: $0.workoutKey)
            }
            return .init(
                date: d.date,
                weight: d.weight,
                waterOunces: d.waterOunces,
                caloriesEaten: d.caloriesEaten,
                proteinGrams: d.proteinGrams,
                standardDrinks: d.standardDrinks,
                takenSupplements: d.takenSupplements,
                notes: d.notes,
                wakeHour: d.wakeHour,
                wakeMinute: d.wakeMinute,
                skippedMealsRaw: d.skippedMealsRaw,
                bigMealRaw: d.bigMealRaw,
                skippedWorkoutsRaw: d.skippedWorkoutsRaw,
                workouts: workouts,
                foods: foods,
                photos: photos
            )
        }

        let bPresets: [BackupPayload.BPreset] = plan.presets.map {
            .init(name: $0.name, defaultMinutes: $0.defaultMinutes, outdoor: $0.outdoor, notes: $0.notes)
        }

        let payload = BackupPayload(
            version: 3,
            exportedAt: Date(),
            createdAt: plan.createdAt,
            startDate: plan.startDate,
            startingWeight: plan.startingWeight,
            goalWeight: plan.goalWeight,
            paceLbsPerWeek: plan.paceLbsPerWeek,
            waterGoalOunces: plan.waterGoalOunces,
            waterStepOunces: plan.waterStepOunces,
            proteinTargetGrams: plan.proteinTargetGrams,
            calorieBudgetOverride: plan.calorieBudgetOverride,
            macroGoals: plan.macroGoals,
            startHistory: plan.startHistory,
            profile: .init(birthDate: profile.birthDate,
                           heightInches: profile.heightInches,
                           sex: profile.sexRaw,
                           activityLevel: profile.activityRaw),
            days: bDays,
            presets: bPresets,
            schedule: plan.schedule.map {
                .init(weekday: $0.weekday, name: $0.name, minutes: $0.minutes,
                      hour: $0.hour, minute: $0.minute)
            },
            supplements: plan.supplements.map {
                .init(name: $0.name, hour: $0.hour, minute: $0.minute, remind: $0.remind)
            },
            food: plan.modelContext.map { FoodBackup.export(plan: plan, context: $0) }
        )

        // Encode JSON
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try enc.encode(payload)

        // Write to a temp file
        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("75-fitness-\(Int(Date().timeIntervalSince1970)).75-backup.json")
        try data.write(to: outURL, options: .atomic)
        return outURL
    }
}
