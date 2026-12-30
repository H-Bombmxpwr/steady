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

/// The mark on anything that can be held and dragged.
struct Grip: View {
    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.textDim.opacity(0.75))
            .accessibilityHidden(true)
    }
}

/// Says what the mark is for, until the first drag.
struct DragTip: View {
    static let key = "tip.dragged"
    let text: String
    @AppStorage(DragTip.key) private var done = false

    static func learned() { UserDefaults.standard.set(true, forKey: key) }

    var body: some View {
        if !done {
            HStack(spacing: 10) {
                Grip()
                Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { withAnimation { done = true } } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.textDim)
                .accessibilityLabel("Hide tip")
            }
            .padding(.leading, 12).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("drag.tip")
        }
    }
}

/// Another day, offered at the bottom of the screen while a workout is
/// being dragged.
@MainActor @Observable
final class DayDrop {
    private(set) var over: Date?
    @ObservationIgnored var origin = CGPoint.zero
    @ObservationIgnored var frames: [Date: CGRect] = [:]

    /// `point` is in the timeline.
    func moved(to point: CGPoint) {
        let at = CGPoint(x: origin.x + point.x, y: origin.y + point.y)
        let next = frames.first { $0.value.contains(at) }?.key
        guard next != over else { return }
        over = next
        if next != nil { Haptics.selection() }
    }

    func end() -> Date? { defer { over = nil }; return over }
}

struct DayDropBar: View {
    let days: [Date]
    let drop: DayDrop

    var body: some View {
        HStack(spacing: 10) {
            ForEach(days, id: \.self) { day in
                let on = drop.over == day
                Label(Calendar.current.isDateInTomorrow(day) ? "Tomorrow" : Calendar.current.isDateInToday(day) ? "Today"
                      : day.formatted(.dateTime.weekday(.wide)), systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(on ? Theme.onAccent : Theme.accent)
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Theme.surface)))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: on ? [] : [5, 4])))
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { drop.frames[day] = $0 }
                    .onDisappear { drop.frames[day] = nil }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 10)
        .allowsHitTesting(false)
        .transition(.move(edge: .bottom).combined(with: .opacity))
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
