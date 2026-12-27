import Charts
import MapKit
import SwiftUI

/// A recorded workout: its map, heart rate, climbing and mile splits, as far
/// as the app that recorded it shared them with Apple Health.
struct WorkoutRecordingView: View {
    let log: WorkoutLog
    let date: Date
    @Environment(\.dismiss) private var dismiss
    @State private var recording: WorkoutRecording?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let r = recording, r.route.count > 1 { map(r) }
                    numbers
                    if let r = recording {
                        if r.beats.count > 2 { heart(r) }
                        if r.route.count > 1 {
                            if r.climbs.count > 2 { climb(r) }
                            if r.splits.count > 1 { splits(r) }
                        }
                    }
                    if loading { ProgressView().padding() } else if (recording?.route.count ?? 0) < 2 { noMap }
                }
                .padding(.horizontal)
                .padding(.bottom)
            }
            .brandBackground(horizon: 138)
            .navigationTitle(log.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task {
            recording = await HealthKitService.shared.recording(of: log, on: date)
            loading = false
        }
    }

    private func map(_ r: WorkoutRecording) -> some View {
        let line = r.route.map(\.coordinate)
        return Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
            MapPolyline(coordinates: line).stroke(.black.opacity(0.35), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: line).stroke(Theme.gradient, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            if let first = line.first { Annotation("Start", coordinate: first) { end(Theme.accent) }.annotationTitles(.hidden) }
            if let last = line.last { Annotation("Finish", coordinate: last) { end(Theme.accent2) }.annotationTitles(.hidden) }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline))
        .accessibilityLabel("Map of the route")
        .accessibilityIdentifier("recording.map")
    }

    private func end(_ tint: Color) -> some View {
        Circle().fill(.white).frame(width: 14, height: 14).overlay(Circle().fill(tint).padding(3.5)).shadow(radius: 2)
    }

    private var numbers: some View {
        let cells: [(String, String)] = [
            ("Time", length(Double(log.minutes * 60))),
            log.recordedMiles.map { ("Miles", $0.formatted(.number.precision(.fractionLength(2)))) },
            pace.map { ("Pace", $0) },
            log.recordedHeartRate.map { ("Avg bpm", "\($0)") },
            log.recordedCalories.map { ("Calories", "\($0)") },
            recording?.ascentFeet.map { ("Feet up", "\(Int($0.rounded()))") }
        ].compactMap { $0 }
        return Card(title: recording.map { "Recorded by \($0.source)" } ?? "Recorded", icon: "applewatch", tint: Theme.workoutTint) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 14) {
                ForEach(cells, id: \.0) { name, value in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(value).font(Theme.readout(24)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(name).font(.caption).foregroundStyle(Theme.textDim)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Minutes a mile on foot, miles an hour on wheels.
    private var pace: String? {
        guard let miles = log.recordedMiles, miles > 0.1, log.minutes > 0 else { return nil }
        let mph = miles / (Double(log.minutes) / 60)
        return mph > 10 ? "\(mph.formatted(.number.precision(.fractionLength(1)))) mph" : "\(length(Double(log.minutes * 60) / miles)) /mi"
    }

    private func length(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    private func heart(_ r: WorkoutRecording) -> some View {
        let values = r.beats.map(\.bpm), low = (values.min() ?? 60) - 8, high = (values.max() ?? 180) + 8
        return Card(title: "Heart Rate", icon: "heart.fill", tint: Theme.danger) {
            Chart(r.beats) { b in
                AreaMark(x: .value("Minute", b.minute), yStart: .value("Low", low), yEnd: .value("bpm", b.bpm))
                    .foregroundStyle(LinearGradient(colors: [Theme.danger.opacity(0.3), .clear], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Minute", b.minute), y: .value("bpm", b.bpm)).foregroundStyle(Theme.danger).interpolationMethod(.monotone)
            }
            .chartYScale(domain: low...high)
            .chartXAxisLabel("minutes")
            .frame(height: 130)
        }
    }

    private func climb(_ r: WorkoutRecording) -> some View {
        let feet = r.climbs.map(\.feet), low = (feet.min() ?? 0) - 15, high = (feet.max() ?? 100) + 15
        return Card(title: "Elevation", icon: "mountain.2.fill", tint: Theme.accent) {
            Chart(r.climbs) { c in
                AreaMark(x: .value("Mile", c.mile), yStart: .value("Low", low), yEnd: .value("Feet", c.feet))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.45), Theme.accent.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: low...high)
            .chartXAxisLabel("miles")
            .frame(height: 110)
        }
    }

    private func splits(_ r: WorkoutRecording) -> some View {
        let all = r.splits, slowest = all.map(\.pace).max() ?? 1
        return Card(title: "Splits", icon: "flag.checkered", tint: Theme.accent2) {
            ForEach(all.prefix(60)) { s in
                HStack(spacing: 10) {
                    Text(s.miles == 1 ? "\(s.id)" : s.miles.formatted(.number.precision(.fractionLength(2))))
                        .font(.caption.monospacedDigit()).foregroundStyle(Theme.textDim)
                        .frame(width: 34, alignment: .leading)
                    GeometryReader { geo in
                        Capsule().fill(Theme.gradient).frame(width: geo.size.width * max(0.08, s.pace / slowest))
                    }
                    .frame(height: 8)
                    Text(length(s.pace)).font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Mile \(s.id), \(length(s.pace)) a mile")
            }
        }
    }

    private var noMap: some View {
        Text(HealthKitService.shared.isEnabled
             ? "No map came with this one. Steady shows a route when the app that recorded the workout shares it with Apple Health. Apple Watch does. Garmin Connect may send only the numbers."
             : "Turn on Apple Health in Settings to see maps and heart rate.")
            .font(.footnote)
            .foregroundStyle(Theme.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}
