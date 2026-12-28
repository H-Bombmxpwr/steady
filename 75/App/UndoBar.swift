import SwiftUI
import UIKit

/// The last thing logged, and how to take it back.
///
/// Logging several of the same thing in a row is one offer: three glasses of
/// water, one Undo.
@MainActor @Observable
final class UndoCenter {
    static let shared = UndoCenter()

    enum Kind { case food, water, workout, plan }
    struct Offer {
        let id = UUID()
        let kind: Kind
        var amount: Double
        var name: String
        var undo: [() -> Void]

        var text: String {
            switch kind {
            case .water: "Added \(Units.water(amount)) of water"
            case .workout: "Logged \(name)"
            case .plan: name
            case .food: amount == 1 ? "Logged \(name)" : "Logged \(Int(amount)) foods"
            }
        }
    }

    private(set) var offer: Offer?
    private var expiry: Task<Void, Never>?

    func add(_ kind: Kind, amount: Double = 1, name: String = "", undo: @escaping () -> Void) {
        if var same = offer, same.kind == kind, kind == .food || kind == .water {
            same.amount += amount
            same.name = name
            same.undo.append(undo)
            offer = same
        } else {
            offer = Offer(kind: kind, amount: amount, name: name, undo: [undo])
        }
        expiry?.cancel()
        expiry = Task {
            // Logged from a sheet: the clock starts once it's out of the way.
            while Self.isCovered, !Task.isCancelled { try? await Task.sleep(for: .seconds(0.3)) }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { offer = nil }
        }
    }

    func undo() {
        let steps = offer?.undo ?? []
        clear()
        steps.reversed().forEach { $0() }
        Haptics.success()
    }

    func clear() {
        expiry?.cancel()
        offer = nil
    }

    private static var isCovered: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .contains { $0.keyWindow?.rootViewController?.presentedViewController != nil }
    }
}

struct UndoBar: View {
    private let center = UndoCenter.shared

    var body: some View {
        ZStack {
            if let offer = center.offer {
                HStack(spacing: 12) {
                    Text(offer.text).font(.subheadline.weight(.medium)).lineLimit(1)
                        .padding(.vertical, 13)
                    Spacer(minLength: 0)
                    // The whole end of the bar, not just the word.
                    Button { center.undo() } label: {
                        Text("Undo")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Theme.accent)
                            .padding(.leading, 14).padding(.trailing, 18)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("undo")
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 18)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
                // A tap that misses Undo stops here. It used to go through to
                // the card behind and open it.
                .contentShape(Capsule())
                .onTapGesture {}
                .padding(.horizontal, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: center.offer?.id)
    }
}
