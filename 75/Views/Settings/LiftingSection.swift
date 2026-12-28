import SwiftUI

struct LiftingSection: View {
    @AppStorage(RestTimer.autoKey) private var auto = true
    @AppStorage(RestTimer.secondsKey) private var seconds = 90

    var body: some View {
        Section {
            Toggle("Start rest when I tick a set", isOn: $auto)
                .accessibilityIdentifier("lift.rest.auto")
            Picker("Usual rest", selection: $seconds) {
                ForEach(RestTimer.choices, id: \.self) { Text(RestBar.clock(TimeInterval($0))).tag($0) }
            }
        } header: {
            Text("Lifting")
        } footer: {
            Text("The countdown shows on the Lock Screen and in the Dynamic Island, and notifies you when it's over. An exercise can have its own rest, set in its workout.")
        }
    }
}
