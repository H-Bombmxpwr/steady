import Foundation
import Observation

/// How amounts are shown and typed. Everything is stored in pounds, inches,
/// miles, ounces and °F whatever is picked here, so switching changes no data.
enum WeightUnit: String, CaseIterable { case lb, kg }
enum LengthUnit: String, CaseIterable { case inches = "in", cm }
enum DistanceUnit: String, CaseIterable { case mi, km }
enum VolumeUnit: String, CaseIterable { case oz, ml }
enum TemperatureUnit: String, CaseIterable { case f, c }

/// In the App Group, so the widgets agree with the app.
@Observable
final class UnitSettings {
    static let shared = UnitSettings()

    var weight: WeightUnit { didSet { save("units.weight", weight.rawValue) } }
    var length: LengthUnit { didSet { save("units.length", length.rawValue) } }
    var distance: DistanceUnit { didSet { save("units.distance", distance.rawValue) } }
    var volume: VolumeUnit { didSet { save("units.volume", volume.rawValue) } }
    var temperature: TemperatureUnit { didSet { save("units.temperature", temperature.rawValue) } }

    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults? = UserDefaults(suiteName: appGroupID), system: Locale.MeasurementSystem = Locale.current.measurementSystem) {
        self.defaults = defaults
        let metric = system != .us
        func read<U: RawRepresentable>(_ key: String, _ us: U, _ other: U) -> U where U.RawValue == String {
            defaults?.string(forKey: key).flatMap(U.init(rawValue:)) ?? (metric ? other : us)
        }
        weight = read("units.weight", .lb, .kg)
        length = read("units.length", .inches, .cm)
        // Britain still drives and runs in miles.
        distance = read("units.distance", .mi, system == .uk ? .mi : .km)
        volume = read("units.volume", .oz, .ml)
        temperature = read("units.temperature", .f, .c)
    }

    private func save(_ key: String, _ value: String) { defaults?.set(value, forKey: key) }

    /// Nil when some are metric and some aren't.
    var isMetric: Bool? {
        let all = [weight == .kg, length == .cm, distance == .km, volume == .ml, temperature == .c]
        return all.allSatisfy { $0 } ? true : all.contains(true) ? nil : false
    }

    func use(metric: Bool) {
        weight = metric ? .kg : .lb
        length = metric ? .cm : .inches
        distance = metric ? .km : .mi
        volume = metric ? .ml : .oz
        temperature = metric ? .c : .f
    }

    /// Write the choice down at the first launch. Someone who was already
    /// using Steady keeps the units they've been typing in.
    func settle(wasUsingSteady: Bool) {
        guard defaults?.string(forKey: "units.weight") == nil else { return }
        if wasUsingSteady { return use(metric: false) }
        (weight, length, distance, volume, temperature) = (weight, length, distance, volume, temperature)
    }

    /// A widget's process can outlive a change made in the app.
    func reload() {
        let now = UnitSettings(defaults: defaults)
        if now.weight != weight { weight = now.weight }
        if now.length != length { length = now.length }
        if now.distance != distance { distance = now.distance }
        if now.volume != volume { volume = now.volume }
        if now.temperature != temperature { temperature = now.temperature }
    }
}

/// Stored amounts to text, and typed amounts back to stored ones.
enum Units {
    private static var use: UnitSettings { .shared }
    private static let poundsPerKilo = 1 / 0.45359237
    private static let mlPerOunce = 29.5735295625
    private static let kmPerMile = 1.609344

    static func number(_ v: Double, _ digits: ClosedRange<Int> = 0...1) -> String {
        // No "-0".
        let tidy = abs(v) < 0.5 * pow(10, -Double(digits.upperBound)) ? 0 : v
        return tidy.formatted(.number.precision(.fractionLength(digits)))
    }

    // MARK: Weight

    static var weightUnit: String { use.weight.rawValue }
    static var weightName: String { use.weight == .kg ? "kilograms" : "pounds" }
    static func shownWeight(_ lb: Double) -> Double { use.weight == .kg ? lb / poundsPerKilo : lb }
    static func storedWeight(_ shown: Double) -> Double { use.weight == .kg ? shown * poundsPerKilo : shown }
    static func weight(_ lb: Double, _ digits: ClosedRange<Int> = 0...1) -> String { "\(weightValue(lb, digits)) \(weightUnit)" }
    static func weightValue(_ lb: Double, _ digits: ClosedRange<Int> = 0...1) -> String { number(shownWeight(lb), digits) }
    /// "+1.2" or "-0.8".
    static func weightChange(_ lb: Double) -> String {
        let v = shownWeight(lb)
        return (v >= 0.05 ? "+" : "") + number(v, 1...1)
    }
    /// What a text field starts with: no grouping, always a point.
    static func weightField(_ lb: Double) -> String {
        shownWeight(lb).formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
    static func pace(_ lbPerWeek: Double) -> String {
        use.weight == .kg ? "\(number(shownWeight(lbPerWeek), 2...2)) kg / week" : "\(number(lbPerWeek, 1...1)) lb / week"
    }

    /// A bar or a dumbbell. Two places, for 1.25 kg plates.
    static func lift(_ lb: Double) -> String { weight(lb, 0...2) }
    /// The nearest hundredth in the unit shown, so sums don't pick up dust.
    static func tidyLift(_ lb: Double) -> Double { storedWeight((shownWeight(lb) * 100).rounded() / 100) }

    // MARK: Length

    static var lengthUnit: String { use.length.rawValue }
    static func shownLength(_ inches: Double) -> Double { use.length == .cm ? inches * 2.54 : inches }
    static func storedLength(_ shown: Double) -> Double { use.length == .cm ? shown / 2.54 : shown }
    static func length(_ inches: Double) -> String { "\(number(shownLength(inches))) \(lengthUnit)" }

    // MARK: Distance

    static var distanceUnit: String { use.distance.rawValue }
    static var distanceName: String { use.distance == .km ? "kilometers" : "miles" }
    static var milesPerUnit: Double { use.distance == .km ? 1 / kmPerMile : 1 }
    static func shownDistance(_ miles: Double) -> Double { miles / milesPerUnit }
    static func storedDistance(_ shown: Double) -> Double { shown * milesPerUnit }
    static func distance(_ miles: Double, _ digits: ClosedRange<Int> = 0...1) -> String { "\(number(shownDistance(miles), digits)) \(distanceUnit)" }
    static func speed(_ mph: Double) -> String { "\(number(shownDistance(mph), 1...1)) \(use.distance == .km ? "km/h" : "mph")" }
    static var climbUnit: String { use.distance == .km ? "m" : "ft" }
    static func shownClimb(_ feet: Double) -> Double { use.distance == .km ? feet * 0.3048 : feet }

    // MARK: Water

    static var isMetricWater: Bool { use.volume == .ml }
    /// A glass or a bottle: "8 oz", "250 ml".
    static func water(_ oz: Double) -> String { "\(waterAmount(oz)) \(waterSmallUnit)" }
    static func waterAmount(_ oz: Double) -> String { number(isMetricWater ? oz * mlPerOunce : oz, 0...0) }
    static var waterSmallUnit: String { isMetricWater ? "ml" : "oz" }
    static var waterName: String { isMetricWater ? "milliliters" : "ounces" }
    static func storedWater(ml: Double) -> Double { ml / mlPerOunce }
    static func shownWater(_ oz: Double) -> Double { isMetricWater ? oz * mlPerOunce / 1000 : oz }

    /// A day's worth: "72 oz", "2.1 L".
    static var waterUnit: String { isMetricWater ? "L" : "oz" }
    static func waterTotal(_ oz: Double) -> String { "\(waterTotalAmount(oz)) \(waterUnit)" }
    static func waterTotalAmount(_ oz: Double) -> String { isMetricWater ? number(oz * mlPerOunce / 1000, 0...2) : number(oz, 0...0) }
    /// Goals are whole ounces underneath, so 2.5 L is kept as 84 of them.
    static func waterGoalAmount(_ oz: Int) -> String { isMetricWater ? number(Double(goalML(oz)) / 1000, 0...2) : "\(oz)" }
    static func waterGoal(_ oz: Int) -> String { "\(waterGoalAmount(oz)) \(waterUnit)" }
    /// Up to the next 50 ml, which undoes `goalOunces` rounding down.
    static func goalML(_ oz: Int) -> Int { Int((Double(oz) * mlPerOunce / 50 - 0.001).rounded(.up)) * 50 }
    /// Rounded down, so drinking the goal always meets it.
    static func goalOunces(ml: Int) -> Int { Int((Double(ml) / mlPerOunce).rounded(.down)) }

    /// Sweat and fluid rates.
    static func perHour(_ oz: Double) -> String {
        isMetricWater ? "\(number((oz * mlPerOunce / 10).rounded() * 10, 0...0)) ml/hr" : "\(number(oz, 0...0)) oz/hr"
    }

    // MARK: Temperature

    static var temperatureUnit: String { use.temperature == .c ? "°C" : "°F" }
    static func shownTemperature(_ f: Double) -> Double { use.temperature == .c ? (f - 32) / 1.8 : f }
    static func storedTemperature(_ shown: Double) -> Double { use.temperature == .c ? shown * 1.8 + 32 : shown }
    static func temperature(_ f: Double) -> String { "\(Int(shownTemperature(f).rounded()))\(temperatureUnit)" }
}
