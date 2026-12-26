import SwiftUI
import ImageIO

/// Pictures from the web (covers, the small frames along a video), decoded off the main thread and kept in memory,
/// so a picture never blinks or loads twice when the window is rebuilt.
@MainActor
final class PictureStore {
    static let shared = PictureStore()

    private final class Box { let image: CGImage; init(_ i: CGImage) { image = i } }
    private let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.totalCostLimit = 96 << 20
        return c
    }()
    private var loading: [String: Task<CGImage?, Never>] = [:]

    private func key(_ url: URL, _ pixels: Int) -> String { "\(pixels) \(url.absoluteString)" }

    func cached(_ url: URL, pixels: Int) -> CGImage? { cache.object(forKey: key(url, pixels) as NSString)?.image }

    /// The picture, no larger than `pixels` on its longer side; nil when the address has none.
    func load(_ url: URL, pixels: Int) async -> CGImage? {
        if let hit = cached(url, pixels: pixels) { return hit }
        let k = key(url, pixels)
        let task = loading[k] ?? Task.detached(priority: .userInitiated) { await Self.fetch(url, pixels: pixels) }
        loading[k] = task
        let image = await task.value
        loading[k] = nil
        if let image { cache.setObject(Box(image), forKey: k as NSString, cost: image.bytesPerRow * image.height) }
        return image
    }

    nonisolated private static func fetch(_ url: URL, pixels: Int) async -> CGImage? {
        var data: Data?
        if url.isFileURL {
            data = try? Data(contentsOf: url)
        } else if let (d, answer) = try? await URLSession.shared.data(from: url),
                  (answer as? HTTPURLResponse)?.statusCode ?? 200 == 200 {
            data = d
        }
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ] as CFDictionary)
    }
}

/// A small cover picture (shelf rows, menu bar).
struct ThumbnailView: View {
    let url: URL?
    var width: CGFloat = 64
    var radius: CGFloat = 7
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.juktoRaise
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.high).scaledToFill()
            } else {
                Image(systemName: "film").font(.system(size: width / 5)).foregroundStyle(Color.juktoSub)
            }
        }
        .frame(width: width, height: width * 9 / 16)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: url) {
            guard let url else { image = nil; return }
            image = await PictureStore.shared.load(url, pixels: 360)
        }
    }
}

struct PlatformBadge: View {
    let platform: Platform
    var body: some View {
        Label(platform.displayName, systemImage: platform.symbol)
            .font(.jukto(11, .semibold))
            .foregroundStyle(Color.juktoSub)
    }
}

/// 2160 → "4K", 4320 → "8K", 1080 → "1080p".
func qualityName(_ height: Int) -> String {
    switch height {
    case 8640...: return "16K"
    case 4320...: return "8K"
    case 2880...: return "5K"
    case 2160...: return "4K"
    default: return "\(height)p"
    }
}

/// 1 400 000 000 → "1.4 GB", 248 000 000 → "248 MB" (the way Finder counts).
func sizeText(_ bytes: Double) -> String {
    bytes >= 999_500_000 ? String(format: "%.1f GB", bytes / 1e9) : "\(max(1, Int((bytes / 1e6).rounded()))) MB"
}
