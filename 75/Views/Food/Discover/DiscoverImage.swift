import ImageIO
import SwiftUI

/// Pictures for a long scroll: shrunk to the size they're shown at while
/// they're decoded, off the main thread, and kept for scrolling back.
actor DiscoverImageLoader {
    static let shared = DiscoverImageLoader()

    /// Pictures already decoded, readable without waiting so a card scrolled
    /// back to doesn't blink.
    nonisolated(unsafe) static let ready: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()

    private var loading: [String: Task<UIImage?, Never>] = [:]

    static func key(_ url: URL, _ pixels: Int) -> NSString { "\(pixels)|\(url.absoluteString)" as NSString }

    func image(_ url: URL, pixels: Int) async -> UIImage? {
        let key = Self.key(url, pixels)
        if let image = Self.ready.object(forKey: key) { return image }
        if let task = loading[key as String] { return await task.value }
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.cachePolicy = .returnCacheDataElseLoad
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  ((response as? HTTPURLResponse)?.statusCode ?? 200) < 400, data.count < 15_000_000 else { return nil }
            return Self.decode(data, pixels: pixels)
        }
        loading[key as String] = task
        let image = await task.value
        loading[key as String] = nil
        if let image { Self.ready.setObject(image, forKey: key, cost: image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0) }
        return image
    }

    private static func decode(_ data: Data, pixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options).map { UIImage(cgImage: $0) }
    }
}

/// Fills whatever frame it's given, so nothing moves when it arrives.
struct DiscoverImage: View {
    let url: String?
    /// The longest side it will be shown at, in points.
    var side: CGFloat = 480
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?
    @State private var failed = false

    private var link: URL? { url.flatMap(URL.init(string:)) }
    private var pixels: Int { Int(side * scale) }

    var body: some View {
        Color.clear
            .overlay {
                if let image = image ?? link.flatMap({ DiscoverImageLoader.ready.object(forKey: DiscoverImageLoader.key($0, pixels)) }) {
                    Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                } else {
                    ZStack {
                        Theme.surface2
                        if link == nil || failed { Image(icon: "fork.knife").font(.largeTitle).foregroundStyle(Theme.textDim) }
                    }
                }
            }
            .clipped()
            // Clipping hides what spills over but leaves it taking taps meant
            // for the buttons above and below.
            .contentShape(Rectangle())
            .task(id: url) {
                guard let link else { return }
                image = await DiscoverImageLoader.shared.image(link, pixels: pixels)
                failed = image == nil
            }
            .accessibilityHidden(true)
    }
}
