import SwiftUI

/// Which watch you wear, and how to get its data in.
struct DevicesView: View {
    let plan: Plan
    let profile: UserProfile
    @Environment(\.openURL) private var openURL
    @AppStorage(Watch.key) private var chosenRaw: String?
    @AppStorage(HealthKitService.enabledKey) private var healthOn = false

    /// Garmin until someone says otherwise, as it was before this was asked.
    private var watch: Watch { chosenRaw.flatMap(Watch.init) ?? .garmin }

    var body: some View {
        PanelForm {
            Section {
                WatchChoices(selected: watch) { picked in withAnimation { chosenRaw = picked.rawValue } }
            } header: {
                Text("Your Watch")
            } footer: {
                Text("Watches reach Steady through Apple Health. If two devices record the same workout, it's counted once.")
            }

            if watch != .none {
                Section("Getting Its Data In") {
                    if !healthOn {
                        NavigationLink {
                            ConnectionsView(plan: plan, profile: profile)
                        } label: {
                            Label("Turn On Apple Health First", systemImage: "heart.fill")
                        }
                    }
                    NavigationLink { steps } label: { Label("How to Set It Up", systemImage: "list.number") }
                    if let app = watch.app {
                        Button { watch.openApp(openURL) } label: {
                            Label("Open \(app.name) to Sync", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .accessibilityIdentifier("devices.sync")
                    }
                }
            }
        }
        .themedForm()
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var steps: ConnectionSteps {
        switch watch {
        case .garmin: .garmin
        case .samsung: .samsung
        case .other, .none: .otherWatch
        case .apple: .watch
        }
    }
}
