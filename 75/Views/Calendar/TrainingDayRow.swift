import SwiftUI

extension WorkoutCategory {
    /// One colour per type of workout, wherever training is drawn on a calendar.
    var tint: Color {
        switch self {
        case .cardio: Theme.waterTint
        case .strength: Theme.workoutTint
        case .mobility: Theme.supplementTint
        case .sports: Theme.alcoholTint
        case .other: Theme.weightTint
        }
    }
}

/// A day's goals as a ring around whatever it's drawn over.
struct DayRing: View {
    let fraction: Double
    var width: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().stroke(Theme.accent.opacity(0.16), lineWidth: width)
            Circle().trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// One session in a day row.
struct TrainingRowItem: Identifiable {
    let id: String
    let name: String
    let detail: String
    let category: WorkoutCategory
    var done = false
    var skipped = false
    var movable = false
    var from: String?
}

/// A session being dragged from one day to another, and the day it's over.
@MainActor @Observable
final class SessionDrag {
    static let space = "sessions"
    private(set) var item: TrainingRowItem?
    private(set) var at = CGPoint.zero
    private(set) var target: Date?
    @ObservationIgnored var frames: [Date: CGRect] = [:]
    /// Letting go of a dragged row isn't a tap on it.
    @ObservationIgnored private var droppedAt = Date.distantPast
    var justDropped: Bool { Date().timeIntervalSince(droppedAt) < 0.4 }

    func change(_ phase: HoldToDrag.Phase, _ point: CGPoint, item moving: TrainingRowItem, drop: (Date) -> Void) {
        switch phase {
        case .began:
            Haptics.soft()
            at = point
            withAnimation(.spring(response: 0.25)) { item = moving }
        case .moved:
            at = point
            let today = Calendar.current.startOfDay(for: Date())
            let over = frames.first { $0.value.contains(point) }?.key
            let next = over.flatMap { $0 >= today && !moving.id.hasPrefix(DayKey.string($0) + "|") ? $0 : nil }
            guard next != target else { return }
            target = next
            if next != nil { Haptics.selection() }
        case .ended, .cancelled:
            droppedAt = Date()
            let to = phase == .ended ? target : nil
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                item = nil
                target = nil
            }
            if let to { drop(to) }
            // Not before: the tip going would move the days under the finger.
            DragTip.learned()
        }
    }
}

extension View {
    /// A day a session can be dropped on.
    func sessionDropDay(_ date: Date, _ drag: SessionDrag) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SessionDrag.space)) } action: { drag.frames[date] = $0 }
            .onDisappear { drag.frames[date] = nil }
    }

    /// Everything a session can be dragged across, with the session drawn
    /// under the finger.
    func sessionDragArea(_ drag: SessionDrag) -> some View {
        overlay { DraggedSession(drag: drag) }
            .coordinateSpace(.named(SessionDrag.space))
    }
}

private struct DraggedSession: View {
    let drag: SessionDrag
    var body: some View {
        if let item = drag.item {
            TrainingRowLabel(item: item)
                .frame(width: 230).fixedSize()
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
                .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                .position(x: drag.at.x, y: drag.at.y - 34)
                .allowsHitTesting(false)
                .transition(.scale(scale: 0.9).combined(with: .opacity))
        }
    }
}

/// A day in a week: its date, its training by name, and a menu to add more.
/// Shared by the calendar and a coach's view of someone else's.
struct TrainingDayRow<AddMenu: View, ItemMenu: View>: View {
    let date: Date
    var fraction: Double?
    var isRest = false
    let items: [TrainingRowItem]
    let drag: SessionDrag
    var showsAdd = true
    let onOpenDay: (() -> Void)?
    let onOpen: (TrainingRowItem) -> Void
    let onDrop: (TrainingRowItem, Date) -> Void
    @ViewBuilder let addMenu: AddMenu
    @ViewBuilder let itemMenu: (TrainingRowItem) -> ItemMenu

    private var isToday: Bool { Calendar.current.isDateInToday(date) }

    var body: some View {
        let targeted = drag.target == date
        HStack(alignment: .top, spacing: 12) {
            if let onOpenDay {
                Button(action: onOpenDay) { dateMark }.buttonStyle(.plain)
                    .accessibilityHint("Opens the day")
            } else {
                dateMark
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items) { item in
                    TrainingRow(item: item, drag: drag, onOpen: { onOpen(item) }, onDrop: { onDrop(item, $0) }, menu: { itemMenu(item) })
                }
                if items.isEmpty {
                    Text(isRest ? "Rest day" : "Nothing planned")
                        .font(.subheadline).foregroundStyle(Theme.textDim)
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                }
            }
            if showsAdd {
                Menu { addMenu } label: {
                    Image(systemName: "plus").font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 34, height: 40)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Add to \(date.formatted(.dateTime.weekday(.wide).month().day()))")
                .accessibilityIdentifier("day.add.\(DayKey.string(date))")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(targeted ? Theme.accent.opacity(0.3) : .clear))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(targeted ? Theme.accent : isToday ? Theme.accent.opacity(0.5) : Theme.hairline, lineWidth: targeted ? 2 : 1))
        .sessionDropDay(date, drag)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day.\(DayKey.string(date))")
    }

    private var dateMark: some View {
        VStack(spacing: 2) {
            Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2.weight(.semibold))
                .foregroundStyle(isToday ? Theme.accent : Theme.textDim)
            Text("\(Calendar.current.component(.day, from: date))")
                .font(.subheadline.weight(.semibold))
                .frame(width: 32, height: 32)
                .overlay { if let fraction { DayRing(fraction: fraction) } }
        }
        .frame(width: 38)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).month().day())
                            + (fraction.map { ", \(Int($0 * 100)) percent of goals" } ?? ""))
    }
}

/// A session row: tap to open, hold and drag to move it, and a menu at the end.
struct TrainingRow<ItemMenu: View>: View {
    let item: TrainingRowItem
    let drag: SessionDrag
    let onOpen: () -> Void
    let onDrop: (Date) -> Void
    @ViewBuilder let menu: ItemMenu

    var body: some View {
        HStack(spacing: 0) {
            Button { if !drag.justDropped { onOpen() } } label: { TrainingRowLabel(item: item, background: false) }
                .buttonStyle(.plain)
                .gesture(HoldToDrag(isEnabled: item.movable, space: SessionDrag.space) { phase, at in
                    drag.change(phase, at, item: item, drop: onDrop)
                })
                .accessibilityIdentifier("session.\(item.name)")
            Menu { menu } label: {
                Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDim)
                    .frame(width: 32, height: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("More for \(item.name)")
            .accessibilityIdentifier("more.\(item.name)")
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(item.category.tint.opacity(item.skipped ? 0.05 : 0.11)))
        .opacity(drag.item?.id == item.id ? 0.35 : 1)
    }
}

struct TrainingRowLabel: View {
    let item: TrainingRowItem
    var background = true

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 2).fill(item.category.tint.opacity(item.skipped ? 0.35 : 1)).frame(width: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1).strikethrough(item.skipped)
                HStack(spacing: 4) {
                    Text(item.detail)
                    if let from = item.from { Text("· \(from)") }
                }
                .font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer(minLength: 0)
            if item.done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(item.category.tint).accessibilityLabel("Done")
            }
            if item.movable { Grip() }
        }
        .foregroundStyle(item.skipped ? AnyShapeStyle(Theme.textDim) : AnyShapeStyle(.primary))
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(item.category.tint.opacity(background ? 0.11 : 0)))
        .contentShape(Rectangle())
    }
}

/// The previous and next buttons either side of a month or week.
struct PeriodHeader: View {
    let title: String
    var canGoBack = true
    var canGoForward = true
    let step: (Int) -> Void

    var body: some View {
        HStack {
            Button { step(-1) } label: { Image(systemName: "chevron.left").frame(width: 40, height: 32) }
                .disabled(!canGoBack).accessibilityLabel("Previous")
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Button { step(1) } label: { Image(systemName: "chevron.right").frame(width: 40, height: 32) }
                .disabled(!canGoForward).accessibilityLabel("Next")
        }
        .font(.body.bold())
    }
}
