import SwiftUI

/// The watch someone wears, which decides what a refresh offers. Every watch
/// reaches Steady through Apple Health; what differs is the app that has to
/// run before its data gets there.
enum Watch: String, CaseIterable, Identifiable {
    case apple, garmin, samsung, other, none

    static let key = "device.watch"
    var id: String { rawValue }

    /// nil until someone has said: setup didn't always ask.
    static var chosen: Watch? { UserDefaults.standard.string(forKey: key).flatMap(Watch.init) }

    var label: String {
        switch self {
        case .apple: "Apple Watch"
        case .garmin: "Garmin"
        case .samsung: "Samsung Galaxy Watch"
        case .other: "Another watch"
        case .none: "No watch"
        }
    }

    var icon: String {
        switch self {
        case .apple: "applewatch"
        case .garmin, .samsung, .other: "applewatch.side.right"
        case .none: "iphone"
        }
    }

    var note: String {
        switch self {
        case .apple: "It sends everything to Apple Health by itself."
        case .garmin: "It sends new data when Garmin Connect runs, so a refresh offers to open it."
        case .samsung: "Only older ones work with an iPhone, up to Galaxy Watch3 and Active2. They may send Apple Health little more than steps."
        case .other: "Turn on Apple Health in its app, and what it records comes in."
        case .none: "Your iPhone counts steps, and you can log workouts yourself."
        }
    }

    /// The app that has to run for the watch's data to reach Health.
    var app: (name: String, scheme: URL?, store: URL)? {
        switch self {
        case .garmin: ("Garmin Connect", URL(string: "gcm-ciq://"), URL(string: "https://apps.apple.com/app/id583446403")!)
        // Samsung publishes no link that opens it, so this is its App Store
        // page, which has an Open button.
        case .samsung: ("Samsung Health", nil, URL(string: "https://apps.apple.com/app/id1224541484")!)
        case .apple, .other, .none: nil
        }
    }

    /// The watch to offer a sync for after a refresh. Someone who set up
    /// before this was asked keeps what they had: Garmin, once one has sent
    /// something.
    static func toSync(chosen: Watch?, garminSeen: Bool, healthOn: Bool) -> Watch? {
        guard let chosen else { return garminSeen ? .garmin : nil }
        return healthOn && chosen.app != nil ? chosen : nil
    }

    @MainActor static var toSync: Watch? {
        toSync(chosen: chosen, garminSeen: HealthKitService.usesGarmin, healthOn: HealthKitService.shared.isEnabled)
    }

    @MainActor func openApp(_ openURL: OpenURLAction) {
        guard let app else { return }
        guard let scheme = app.scheme else { return openURL(app.store) }
        openURL(scheme) { opened in if !opened { openURL(app.store) } }
    }
}

/// One row per watch, for setup and for Settings.
struct WatchChoices: View {
    let selected: Watch?
    let onPick: (Watch) -> Void

    var body: some View {
        ForEach(Watch.allCases) { watch in
            Button {
                Haptics.selection()
                onPick(watch)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: watch.icon).foregroundStyle(Theme.accent).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(watch.label).foregroundStyle(Color.primary)
                        if selected == watch {
                            Text(watch.note).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    if selected == watch { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected == watch ? .isSelected : [])
            .accessibilityIdentifier("watch.\(watch.rawValue)")
        }
    }
}
