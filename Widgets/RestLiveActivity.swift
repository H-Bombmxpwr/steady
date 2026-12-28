import ActivityKit
import SwiftUI
import WidgetKit

/// The rest between two sets, counted down by the system.
struct RestLiveActivity: Widget {
    private let tint = Color(hex: 0xF97316)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.isStale ? "Rest over" : "Rest").font(.caption).foregroundStyle(.secondary)
                    if context.isStale {
                        Text("Ready").font(.system(size: 34, weight: .semibold, design: .rounded))
                    } else {
                        countdown(context.state).font(.system(size: 34, weight: .semibold, design: .rounded))
                    }
                    if !context.state.next.isEmpty {
                        Text("Next: \(context.state.next)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                buttons(stale: context.isStale)
            }
            .padding(16)
            .environment(\.colorScheme, .dark)
            .activityBackgroundTint(Color(hex: 0x0A0D13))
            .activitySystemActionForegroundColor(tint)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rest", systemImage: "timer").font(.headline).foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Group {
                        if context.isStale { Text("Over") } else { countdown(context.state) }
                    }
                    .font(.title2.weight(.semibold)).frame(maxWidth: 80, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text(context.state.next.isEmpty ? "" : "Next: \(context.state.next)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        buttons(stale: context.isStale)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(tint)
            } compactTrailing: {
                if context.isStale { Image(systemName: "checkmark").foregroundStyle(tint) } else { countdown(context.state).frame(width: 44) }
            } minimal: {
                Image(systemName: context.isStale ? "checkmark" : "timer").foregroundStyle(tint)
            }
        }
    }

    private func countdown(_ state: RestAttributes.ContentState) -> some View {
        Text(timerInterval: min(state.startedAt, state.endsAt)...state.endsAt, countsDown: true).monospacedDigit().foregroundStyle(tint)
    }

    private func buttons(stale: Bool) -> some View {
        HStack(spacing: 8) {
            if !stale { Button(intent: AddRestIntent()) { Text("+15 s") } }
            Button(intent: SkipRestIntent()) { Text(stale ? "Done" : "Skip") }
        }
        .font(.subheadline.weight(.semibold))
        .tint(tint)
    }
}
