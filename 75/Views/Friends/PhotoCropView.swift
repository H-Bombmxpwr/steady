import ImageIO
import PhotosUI
import SwiftUI

extension View {
    /// Asks which part of a picked photo to keep, then hands back that square.
    func cropsPhoto(_ pick: Binding<PhotosPickerItem?>, problem: Binding<String?>, onCrop: @escaping (Data) -> Void) -> some View {
        modifier(CropsPhoto(pick: pick, problem: problem, onCrop: onCrop))
    }
}

private struct CropsPhoto: ViewModifier {
    @Binding var pick: PhotosPickerItem?
    @Binding var problem: String?
    let onCrop: (Data) -> Void
    private struct Loaded: Identifiable { let id = UUID(); let image: UIImage }
    @State private var loaded: Loaded?

    func body(content: Content) -> some View {
        content
            .onChange(of: pick) { _, item in
                guard let item else { return }
                // Cleared so the same photo can be picked again and cropped
                // another way.
                pick = nil
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = await PhotoCrop.load(data) {
                        loaded = Loaded(image: image)
                    } else {
                        problem = "That photo couldn't be loaded. Try another one."
                    }
                }
            }
            // Not a sheet: dragging the photo down would drag the sheet away.
            .fullScreenCover(item: $loaded) { PhotoCropView(image: $0.image, onCrop: onCrop) }
    }
}

enum PhotoCrop {
    /// Upright, and no bigger than the crop needs: a 48-megapixel photo is
    /// 190 MB opened in full.
    static func load(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 2400]
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }.value
    }

    /// The part of `image` inside `rect`, in its own points.
    static func square(_ image: UIImage, _ rect: CGRect, side: CGFloat = 512) -> Data? {
        guard rect.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scale = side / rect.width
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: -rect.minX * scale, y: -rect.minY * scale,
                                  width: image.size.width * scale, height: image.size.height * scale))
        }.jpegData(compressionQuality: 0.95)
    }
}

/// Drag and pinch the photo under a circle.
struct PhotoCropView: View {
    let image: UIImage
    let onCrop: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scroller: CropScrollView

    init(image: UIImage, onCrop: @escaping (Data) -> Void) {
        self.image = image
        self.onCrop = onCrop
        _scroller = State(initialValue: CropScrollView(image: image))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black
                CropArea(view: scroller)
                CropShade().fill(.black.opacity(0.6), style: FillStyle(eoFill: true)).allowsHitTesting(false)
                CropShade(ring: true).stroke(.white.opacity(0.9), lineWidth: 1.5).allowsHitTesting(false)
            }
            .clipped()
            .safeAreaInset(edge: .bottom) {
                Text("Drag to move. Pinch to zoom.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Crop Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.accessibilityIdentifier("crop.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let data = PhotoCrop.square(image, scroller.crop) { onCrop(data) }
                        dismiss()
                    }
                    .accessibilityIdentifier("crop.use")
                }
            }
        }
        .tint(Theme.accent)
    }
}

/// Everything but the circle, or just its edge.
private struct CropShade: Shape {
    var ring = false
    func path(in rect: CGRect) -> Path {
        let side = CropScrollView.side(in: rect.size)
        var path = ring ? Path() : Path(rect)
        path.addEllipse(in: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
        return path
    }
}

private struct CropArea: UIViewRepresentable {
    let view: CropScrollView
    func makeUIView(context: Context) -> CropScrollView { view }
    func updateUIView(_ view: CropScrollView, context: Context) {}
}

/// Zooms no further out than the photo filling the circle, and scrolls until
/// its edges meet the circle's.
final class CropScrollView: UIScrollView, UIScrollViewDelegate {
    private let photo: UIImageView
    private let full: CGSize
    private var laidOut = CGSize.zero
    private var side: CGFloat = 0
    /// The last crop at this size: turning the phone moves the scroll before
    /// there's a chance to read it.
    private var settled: CGRect?

    static func side(in size: CGSize) -> CGFloat { max(1, min(size.width, size.height) - 40) }

    init(image: UIImage) {
        photo = UIImageView(image: image)
        full = image.size
        super.init(frame: .zero)
        addSubview(photo)
        contentSize = full
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = true
        alwaysBounceHorizontal = true
        decelerationRate = .fast
        backgroundColor = .black
        accessibilityIdentifier = "crop.photo"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// What's in the circle, in the photo's own points.
    var crop: CGRect {
        let short = min(full.width, full.height)
        guard laidOut != .zero else { return CGRect(x: (full.width - short) / 2, y: (full.height - short) / 2, width: short, height: short) }
        // It can be past an edge for a moment, while it bounces.
        let width = min(side / zoomScale, short)
        return CGRect(x: min(max(0, (contentOffset.x + contentInset.left) / zoomScale), full.width - width),
                      y: min(max(0, (contentOffset.y + contentInset.top) / zoomScale), full.height - width),
                      width: width, height: width)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0, full.width > 0, full.height > 0 else { return }
        // The middle to begin with; after that, whatever was there before the
        // screen turned.
        let keep = settled ?? crop
        settled = nil
        side = Self.side(in: bounds.size)
        let fit = side / min(full.width, full.height)
        contentInset = UIEdgeInsets(top: (bounds.height - side) / 2, left: (bounds.width - side) / 2,
                                    bottom: (bounds.height - side) / 2, right: (bounds.width - side) / 2)
        minimumZoomScale = fit
        maximumZoomScale = fit * 6
        zoomScale = side / keep.width
        contentOffset = CGPoint(x: keep.minX * zoomScale - contentInset.left, y: keep.minY * zoomScale - contentInset.top)
        laidOut = bounds.size
        settled = crop
    }

    private func settle() { if bounds.size == laidOut { settled = crop } }
    func scrollViewDidScroll(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { settle() }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
}
