import SwiftUI

/// Asked once, before any result is used.
struct BloodWorkAskCard: View {
    let goals: BloodWorkGoals
    let use: () -> Void
    let decline: () -> Void

    private var date: String {
        goals.panelDate.formatted(.dateTime.month(.abbreviated).day())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(icon: "testtube.2", title: "Blood work", tint: Theme.supplementTint)
            Text("Use your \(date) results?").font(.title3.bold())
            Text("\(goals.readings.map(\.text).joined(separator: ", ")): would favor \(goals.favors).")
                .font(.subheadline)
            Text("Dishes it moves up will say so. It's worked out on this phone, the results aren't sent anywhere, and you can turn it off here any time. Not medical advice.")
                .font(.footnote).foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(tint: Theme.supplementTint)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.blood.ask")
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: use) { Text("Use them").lineLimit(1).frame(maxWidth: .infinity, minHeight: 30) }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Theme.onAccent)
            .accessibilityIdentifier("discover.blood.use")
        Button(action: decline) { Text("No thanks").lineLimit(1).frame(maxWidth: .infinity, minHeight: 30) }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("discover.blood.decline")
    }
}

/// Always in sight while results are being used.
struct BloodWorkLine: View {
    let turnOff: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(icon: "testtube.2").foregroundStyle(Theme.supplementTint).accessibilityHidden(true)
            Text("Using your blood work").font(.footnote).lineLimit(2)
            Spacer(minLength: 8)
            Button("Turn off", action: turnOff)
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 36)
                .contentShape(Rectangle())
                .accessibilityLabel("Turn off blood work in Discover")
                .accessibilityIdentifier("discover.blood.off")
        }
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("discover.blood.line")
    }
}

/// On every dish blood results moved up. Opens why.
struct BloodWorkLabel: View {
    let match: BloodWorkMatch
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(icon: "testtube.2").accessibilityHidden(true)
                // A number stays on the line its unit is on.
                Text("Blood work: \(match.label.replacingOccurrences(of: " g ", with: "\u{00A0}g "))").multilineTextAlignment(.leading)
                Image(systemName: "info.circle").accessibilityHidden(true)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.supplementTint.opacity(0.18)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows which result and rule")
        .accessibilityIdentifier("discover.blood.label")
    }
}

struct BloodWorkReasonSheet: View {
    @Environment(\.dismiss) private var dismiss
    let match: BloodWorkMatch
    let actions: DiscoverActions

    var body: some View {
        NavigationStack {
            PanelForm {
                Section {
                    Text("This dish: \(match.label)").font(.headline)
                    Text(match.detail)
                }
                if let goals = actions.personal.goalsInUse {
                    Section("Your results") {
                        ForEach(Array(goals.readings.enumerated()), id: \.offset) { _, reading in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(reading.text).fontWeight(.semibold)
                                    Spacer()
                                    Text(reading.date.formatted(.dateTime.month(.abbreviated).day().year())).foregroundStyle(.secondary)
                                }
                                Text("Favors \(reading.goal.favors.formatted(.list(type: .and)))").font(.footnote).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Section {
                    Button("Turn off blood work in Discover", role: .destructive, action: actions.turnOffBloodWork)
                        .accessibilityIdentifier("discover.blood.sheetOff")
                } footer: {
                    Text("Not medical advice. Your results stay on this phone. Talk to your doctor about what they mean for you.")
                }
            }
            .themedForm()
            .navigationTitle("Why this is here")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
