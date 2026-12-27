import CoreLocation
import SwiftUI

/// Where a recorded workout went, as one small glowing line. Nothing is shown
/// when there's no route.
struct RouteThumbnail: View {
    let log: WorkoutLog
    let date: Date
    var size: CGFloat = 44
    @State private var points: [CGPoint] = []
    /// Shapes only, for as long as the app is open.
    @MainActor private static var cache: [String: [CGPoint]] = [:]

    var body: some View {
        // Always in the tree, so the task runs while there's nothing to draw.
        ZStack {
            if points.count > 1 {
                let line = RouteShape(points: points)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                ZStack { line.blur(radius: 4).opacity(0.8); line }
                    .padding(6)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accent.opacity(0.1)))
            }
        }
        .accessibilityHidden(true)
        .task(id: key) {
            if let known = Self.cache[key] { points = known; return }
            guard log.recorded != nil, let found = await HealthKitService.shared.recording(of: log, on: date) else { return }
            let shape = Self.shape(found.route)
            // A route can reach Health after the workout, so only keep a real one.
            if shape.count > 1 { Self.cache[key] = shape }
            withAnimation { points = shape }
        }
    }

    private var key: String { log.healthKitID ?? "\(log.persistentModelID.hashValue)" }

    /// The route in a unit square, north up, its proportions kept.
    static func shape(_ route: [CLLocation]) -> [CGPoint] {
        guard route.count > 1 else { return [] }
        let step = max(1, route.count / 90)
        let kept = route.enumerated().filter { $0.offset % step == 0 || $0.offset == route.count - 1 }.map(\.element.coordinate)
        let squeeze = cos(kept[0].latitude * .pi / 180)
        let xs = kept.map { $0.longitude * squeeze }, ys = kept.map { -$0.latitude }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return [] }
        let span = max(x1 - x0, y1 - y0)
        guard span > 0 else { return [] }
        let dx = (1 - (x1 - x0) / span) / 2, dy = (1 - (y1 - y0) / span) / 2
        return zip(xs, ys).map { CGPoint(x: ($0 - x0) / span + dx, y: ($1 - y0) / span + dy) }
    }
}

private struct RouteShape: Shape {
    let points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addLines(points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
        return p
    }
}
