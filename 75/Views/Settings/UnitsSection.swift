import SwiftUI
import WidgetKit

/// Pounds or kilograms, and the rest. Each on its own, since plenty of people
/// lift in kilograms and run in miles.
struct UnitsSection: View {
    let plan: Plan
    @State private var units = UnitSettings.shared

    private enum System: Hashable { case us, metric, mixed }
    private var system: System {
        switch units.isMetric {
        case true? where plan.foodPlanning.unitSystem == .metric: .metric
        case false? where plan.foodPlanning.unitSystem == .us: .us
        default: .mixed
        }
    }
    private var food: Binding<FoodUnitSystem> {
        Binding(get: { plan.foodPlanning.unitSystem }, set: { plan.useFoodUnits($0) })
    }

    var body: some View {
        Section {
            Picker("Default system", selection: Binding(get: { system }, set: { new in
                guard new != .mixed else { return }
                units.use(metric: new == .metric)
                plan.useFoodUnits(new == .metric ? .metric : .us)
            })) {
                Text("US").tag(System.us)
                Text("Metric").tag(System.metric)
                if system == .mixed { Text("Mixed").tag(System.mixed) }
            }
            .accessibilityIdentifier("units.system")
            Picker("Recipes and groceries", selection: food) { Text("cups and oz").tag(FoodUnitSystem.us); Text("g and ml").tag(FoodUnitSystem.metric) }
                .accessibilityIdentifier("units.food")
            Picker("Weight", selection: $units.weight) { Text("lb").tag(WeightUnit.lb); Text("kg").tag(WeightUnit.kg) }
                .accessibilityIdentifier("units.weight")
            Picker("Water", selection: $units.volume) { Text("oz").tag(VolumeUnit.oz); Text("ml and L").tag(VolumeUnit.ml) }
                .accessibilityIdentifier("units.water")
            Picker("Distance", selection: $units.distance) { Text("mi").tag(DistanceUnit.mi); Text("km").tag(DistanceUnit.km) }
            Picker("Height and measurements", selection: $units.length) { Text("ft and in").tag(LengthUnit.inches); Text("cm").tag(LengthUnit.cm) }
            Picker("Temperature", selection: $units.temperature) { Text("°F").tag(TemperatureUnit.f); Text("°C").tag(TemperatureUnit.c) }
        } header: {
            Text("Units")
        } footer: {
            Text("The default system sets everything below it, and you can still change any one. What you've logged stays the same. Food you log has its own units where you log it.")
        }
        .onChange(of: units.volume) { plan.roundWaterStep() }
        .onDisappear { WidgetCenter.shared.reloadAllTimelines() }
    }
}

extension Plan {
    /// The share sheet is told too, since it can't read the plan.
    func useFoodUnits(_ system: FoodUnitSystem) {
        updateFoodPlanning { $0.unitSystem = system }
        try? modelContext?.save()
        SharedSettings.publish(restrictions: nil, units: system)
    }

    /// The + button adds a round amount in whichever unit is in use: 8 oz is
    /// 250 ml, not 237.
    func roundWaterStep() {
        if Units.isMetricWater {
            waterStep = Units.storedWater(ml: max(50, (Units.shownWater(waterStep) * 1000 / 50).rounded() * 50))
        } else {
            waterStep = max(1, waterStep.rounded())
        }
    }
}
