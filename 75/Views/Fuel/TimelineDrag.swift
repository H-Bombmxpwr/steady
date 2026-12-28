import SwiftUI
import UIKit

/// Hold, then drag. A UIKit long press, because it leaves scrolling and taps
/// alone until the hold is long enough.
struct HoldToDrag: UIGestureRecognizerRepresentable {
    enum Phase { case began, moved, ended, cancelled }
    static let space = "timeline"
    let isEnabled: Bool
    var space = Self.space
    let onChange: (Phase, CGPoint) -> Void

    /// The row under the finger is a button, which would otherwise keep the
    /// touch to itself. Scrolling still gives way once the hold has begun.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.delegate = context.coordinator
        g.minimumPressDuration = 0.35
        g.isEnabled = isEnabled
        return g
    }

    func updateUIGestureRecognizer(_ g: UILongPressGestureRecognizer, context: Context) {
        if g.isEnabled != isEnabled { g.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let at = context.converter.location(in: .named(space))
        switch g.state {
        case .began: onChange(.began, at)
        case .changed: onChange(.moved, at)
        case .ended: onChange(.ended, at)
        default: onChange(.cancelled, at)
        }
    }
}

/// A row being dragged, and the time it would land on.
///
/// Rows are packed tighter than the hours between them, so the time follows
/// the finger at a steady rate instead of the rows it passes: a quarter hour
/// is always the same small distance.
struct TimelineDrag {
    static let minutesPerPoint = 1.5
    let id: String
    let from: CGFloat
    let start: Int
    var y: CGFloat

    var offset: CGFloat { y - from }
    var minutes: Int {
        // Not moved yet: a meal at 12:20 stays at 12:20.
        guard abs(offset) >= 5 else { return start }
        return MealPlanEngine.snapped(start + Int((Double(offset) * Self.minutesPerPoint).rounded()))
    }
}

/// The present, across the timeline.
struct NowLine: View {
    var body: some View {
        HStack(spacing: 10) {
            Text(Date().formatted(date: .omitted, time: .shortened))
                .font(.caption2.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 58, alignment: .trailing)
            Circle().fill(Theme.accent).frame(width: 9, height: 9)
                .shadow(color: Theme.accent.opacity(0.9), radius: 5)
            Capsule().fill(LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.15)], startPoint: .leading, endPoint: .trailing))
                .frame(height: 2)
                .shadow(color: Theme.accent.opacity(0.9), radius: 5)
        }
        .padding(.bottom, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now")
        .accessibilityIdentifier("dayplan.now")
    }
}
