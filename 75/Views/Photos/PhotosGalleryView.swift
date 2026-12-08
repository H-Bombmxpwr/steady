import SwiftUI
import Photos

struct PhotosGalleryView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var appLock: AppLockManager
    var plan: Plan
    /// False when pushed onto an existing stack rather than owning a tab. A
    /// view that supplies its own NavigationStack can't be pushed onto one —
    /// the push lands on a blank screen.
    var isRoot: Bool = true
    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 12)]

    // Flatten days → ordered items
    var items: [PhotoItem] {
        plan.days
            .sorted(by: { $0.date < $1.date })
            .flatMap { d -> [PhotoItem] in
                let dayNo = plan.startDate.days(to: d.date) + 1
                return d.photos.map { PhotoItem(dayNumber: dayNo, date: d.date, filename: $0.filename) }
            }
    }

    @State private var compareMode = false
    @State private var selectedForCompare: [PhotoItem] = []

    @State private var showViewer = false
    @State private var viewerIndex = 0

    @State private var showCompare = false
    @State private var showCamera = false

    // Timelapse
    @State private var buildingTimelapse = false
    @State private var timelapseURL: URL?
    @State private var timelapseError: String?

    var body: some View {
        if isRoot {
            NavigationStack { content }
        } else {
            content
        }
    }

    @ViewBuilder
    private var content: some View {
        Group {
            Group {
                if appLock.photosUnlocked {
                    gallery
                } else {
                    PhotoLockGate()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Progress Photos")
            .toolbar {
                if appLock.photosUnlocked {
                    ToolbarItem(placement: isRoot ? .topBarLeading : .topBarTrailing) {
                        Button {
                            appLock.lockPhotos()
                        } label: {
                            Image(systemName: "lock.fill")
                        }
                        .accessibilityLabel("Lock photos")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            buildingTimelapse = true
                            Task {
                                do { timelapseURL = try await TimelapseService.build(plan: plan) }
                                catch { timelapseError = error.localizedDescription }
                                buildingTimelapse = false
                            }
                        } label: {
                            if buildingTimelapse { ProgressView() }
                            else { Image(systemName: "play.rectangle.on.rectangle") }
                        }
                        .disabled(buildingTimelapse)
                        Button { showCamera = true } label: {
                            Image(systemName: "camera.fill")
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(get: { timelapseURL != nil },
                                        set: { if !$0 { timelapseURL = nil } })) {
                if let url = timelapseURL {
                    ActivityView(activityItems: [url])
                }
            }
            .alert("Timelapse", isPresented: Binding(get: { timelapseError != nil },
                                                     set: { if !$0 { timelapseError = nil } })) {
                Button("OK") {}
            } message: {
                Text(timelapseError ?? "")
            }
            .sheet(isPresented: $showCamera) {
                CameraCaptureView { saveToToday($0) }
            }
            .fullScreenCover(isPresented: $showViewer) {
                PhotoDetailView(items: items, initialIndex: viewerIndex)
                    .themedRoot()
            }
            .sheet(isPresented: $showCompare) {
                if selectedForCompare.count == 2 {
                    CompareView(left: selectedForCompare[0], right: selectedForCompare[1])
                        .themedRoot()
                }
            }
        }
    }

    private var gallery: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(items) { item in
                        ThumbCell(item: item,
                                  isSelected: compareMode && selectedForCompare.contains(item))
                        .onTapGesture {
                            if compareMode {
                                toggleSelect(item)
                            } else {
                                if let idx = items.firstIndex(of: item) {
                                    viewerIndex = idx
                                    showViewer = true
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }
        }
    }

    private func saveToToday(_ image: UIImage) {
        let filename = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
        let url = photosDir().appendingPathComponent(filename)
        if let data = image.jpegData(compressionQuality: 0.9) {
            try? data.write(to: url)
        }
        let day = ensureDay(plan: plan, date: Date())
        day.photos.append(PhotoEntry(filename: filename))
        try? context.save()
    }

    // MARK: Header
    @ViewBuilder
    private var header: some View {
        HStack {
            if compareMode {
                Button(role: .cancel) {
                    selectedForCompare.removeAll()
                    compareMode = false
                } label: { Label("Cancel", systemImage: "xmark.circle") }

                Spacer()

                Button {
                    if selectedForCompare.count == 2 { showCompare = true }
                } label: {
                    Label("Compare", systemImage: "square.split.2x1")
                }
                .disabled(selectedForCompare.count != 2)
            } else {
                Spacer()
                Button {
                    compareMode = true
                    selectedForCompare.removeAll()
                } label: { Label("Select 2 to Compare", systemImage: "square.on.square") }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func toggleSelect(_ item: PhotoItem) {
        if let i = selectedForCompare.firstIndex(of: item) {
            selectedForCompare.remove(at: i)
        } else if selectedForCompare.count < 2 {
            selectedForCompare.append(item)
        }
    }
}

// MARK: - Types

struct PhotoItem: Identifiable, Equatable {
    var id: String { filename }
    /// From the plan's start; zero or less for photos backfilled from before it.
    let dayNumber: Int
    let date: Date
    let filename: String
    /// That day's weigh-in, when the caption should show it (Weight History).
    var weight: Double? = nil

    /// "Day N", or the date for a photo from before the start — plus the
    /// weight when there is one.
    var label: String {
        let base = dayNumber > 0 ? "Day \(dayNumber)" : date.formatted(.dateTime.month(.abbreviated).day())
        return weight.map { "\(base) · \(String(format: "%.1f", $0)) lb" } ?? base
    }
}

private struct ThumbCell: View {
    let item: PhotoItem
    var isSelected: Bool

    var body: some View {
        let url = photosDir().appendingPathComponent(item.filename)
        ZStack(alignment: .bottomLeading) {
            if let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 110, height: 160)
                    .clipped()
                    .cornerRadius(10)
            } else {
                Rectangle()
                    .fill(.secondary)
                    .frame(width: 110, height: 160)
                    .cornerRadius(10)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.caption2).bold().foregroundStyle(.white)
                Text(item.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2).foregroundStyle(.white.opacity(0.9))
            }
            .padding(6)
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            .padding(6)
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.white, .green)
                    .padding(6)
            }
        }
    }
}
