import SwiftUI

/// The rest countdown, along the bottom while a workout is being logged.
struct RestBar: View {
    @State private var timer = RestTimer.shared

    var body: some View {
        if let rest = timer.current {
            TimelineView(.periodic(from: rest.startedAt, by: 0.5)) { context in
                let left = rest.left(at: context.date)
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(left > 0 ? Self.clock(left) : "Rest over")
                                .font(Theme.readout(26)).contentTransition(.numericText())
                                .accessibilityIdentifier("rest.left")
                            if !rest.next.isEmpty {
                                Text("Next: \(rest.next)").font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        if left > 0 {
                            Button("−15") { timer.add(-15) }.accessibilityLabel("15 seconds less")
                            Button("+15") { timer.add(15) }.accessibilityLabel("15 seconds more")
                        }
                        Button(left > 0 ? "Skip" : "Done") { timer.stop() }.accessibilityIdentifier("rest.skip")
                    }
                    .buttonStyle(.bordered)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    GradientBar(value: left / rest.total)
                }
                .onChange(of: left > 0) { _, resting in if !resting { Haptics.success() } }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 12).padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
