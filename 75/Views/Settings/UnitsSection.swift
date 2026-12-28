import SwiftUI
import WidgetKit

/// Pounds or kilograms, and the rest. Each on its own, since plenty of people
/// lift in kilograms and run in miles.
struct UnitsSection: View {
    let plan: Plan
    @State private var units = UnitSettings.shared

    var body: some View {
        Section {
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
            Text("Changes how amounts are shown and typed. What you've logged stays the same. Food amounts have their own units where you log them.")
        }
        .onChange(of: units.volume) { plan.roundWaterStep() }
        .onDisappear { WidgetCenter.shared.reloadAllTimelines() }
    }
}

extension Plan {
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
