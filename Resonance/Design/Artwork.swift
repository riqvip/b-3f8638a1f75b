import ImageIO
import SwiftUI
import UIKit

nonisolated private struct DecodedImage: @unchecked Sendable {
    let image: UIImage?
}

/// Loads covers through the server with the session cookie. Decoded images stay in memory; the
/// bytes go to a capped disk cache, so offline screens still show the covers they showed before.
final class ImageLoader {
    static let shared = ImageLoader()

    var api: API?
    private let memory = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private let disk: URLCache
    private let session: URLSession

    init() {
        // By what they take: a cover in a list is 80 KB, the player's 4 MB.
        memory.totalCostLimit = 160 * 1024 * 1024
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("covers")
        let limitMB = UserDefaults.standard.integer(forKey: "coverCacheMB")
        disk = URLCache(memoryCapacity: 0, diskCapacity: (limitMB > 0 ? limitMB : 300) * 1024 * 1024, directory: folder)
        let config = URLSessionConfiguration.default
        config.urlCache = disk
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config)
    }

    func clearDisk() { disk.removeAllCachedResponses() }
    var diskUsage: Int { disk.currentDiskUsage }

    /// The URL for a cover at a size (the server snaps `s` to 64…2048).
    func url(_ path: String, pixels: Int) -> URL? {
        guard let api else { return nil }
        let sizes = [64, 128, 256, 512, 1024, 2048]
        // The player's cover is 1,062 pixels wide: nobody sees the difference to 1,024, and the next
        // size has four times as many.
        let s = sizes.first(where: { $0 * 21 / 20 >= pixels }) ?? 2048
        guard path.hasPrefix("/api/artwork/") else { return api.url(path) }
        // Artist banners arrive with `?s=1600&wide=true`: keep `wide` but replace `s` rather
        // than sending the server two values for it, which fails the query parse.
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let base = String(parts[0])
        var query = parts.count > 1 ? parts[1].split(separator: "&").map(String.init) : []
        var replaced = false
        for i in query.indices where query[i] == "s" || query[i].hasPrefix("s=") {
            query[i] = "s=\(s)"
            replaced = true
        }
        if !replaced { query.append("s=\(s)") }
        return api.url(base + "?" + query.joined(separator: "&"))
    }

    func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    /// A cover as the server sends it, for the widgets: not decoded and not kept in memory.
    func data(_ path: String, pixels: Int) async -> Data? {
        guard path.hasPrefix("/") || path.hasPrefix("http"), let request = request(path, pixels: pixels) else { return nil }
        return await bytes(request, path)
    }

    private func request(_ path: String, pixels: Int) -> URLRequest? {
        guard let url = url(path, pixels: pixels) else { return nil }
        var request = URLRequest(url: url)
        if let cookie = api?.cookieHeader { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        request.setValue("image/webp,image/jpeg", forHTTPHeaderField: "Accept")
        return request
    }

    private func bytes(_ request: URLRequest, _ path: String) async -> Data? {
        // Offline, go straight to what's kept instead of waiting for the request to fail.
        if Connectivity.shared.online, let (fetched, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 {
            return fetched
        }
        // Offline: the cache answers even after the server's max-age. Else a downloaded song's,
        // playlist's or album's cover, kept at one size.
        let (disk, kept) = (disk, OfflineCovers.shared.file(path))
        return await Task.detached(priority: .userInitiated) {
            disk.cachedResponse(for: request)?.data ?? (try? Data(contentsOf: kept))
        }.value
    }

    func load(_ path: String, pixels: Int) async -> UIImage? {
        // Synthetic covers (demo mode, Liked Songs) are drawn, not fetched.
        guard path.hasPrefix("/") || path.hasPrefix("http") else { return nil }
        let key = "\(path)#\(pixels)"
        if let image = memory.object(forKey: key as NSString) { return image }
        if let task = running[key] { return await task.value }
        guard let request = request(path, pixels: pixels) else { return nil }
        let task = Task<UIImage?, Never> {
            guard let data = await self.bytes(request, path) else { return nil }
            // Image decoding is CPU work: keep it off the main actor so scrolling stays smooth.
            return await Self.decode(data, pixels: pixels)
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image {
            let bytes = Int(image.size.width * image.scale * image.size.height * image.scale) * 4
            memory.setObject(image, forKey: key as NSString, cost: bytes)
        }
        return image
    }

    private static func decode(_ data: Data, pixels: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) {
            if let small = scaled(data, pixels: pixels) { return DecodedImage(image: small) }
            guard let image = UIImage(data: data) else { return DecodedImage(image: nil) }
            let prepared = await image.byPreparingForDisplay() ?? image
            return DecodedImage(image: prepared)
        }.value.image
    }

    /// The picture at the size it is drawn, decoded. A cover kept for offline has 1,024 pixels, which
    /// take 4 MB for every row of a list. Nil when it isn't bigger than asked for.
    nonisolated static func scaled(_ data: Data, pixels: Int) -> UIImage? {
        guard pixels > 0, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? Int, let height = about[kCGImagePropertyPixelHeight] as? Int,
              min(width, height) > pixels else { return nil }
        // The short side fills the box; the rest is cut off when it is drawn.
        let longest = (Double(pixels) * Double(max(width, height)) / Double(min(width, height))).rounded(.up)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longest),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

enum ArtworkShape { case square, rounded, circle }

struct ArtworkView: View {
    let path: String?
    var size: CGFloat
    var shape: ArtworkShape = .rounded
    var symbol: String = "music.note"
    /// When set, the view covers `size` by `height` like CSS `object-fit: cover` instead of a
    /// `size` square, positioning the image around `focalPoint` like `object-position`.
    var height: CGFloat? = nil
    var focalPoint: UnitPoint = .center
    @State private var image: UIImage?
    /// Whose cover `image` is.
    @State private var shown: String?
    /// What was in memory when the view was first drawn.
    @State private var ready = Ready()
    @Environment(\.displayScale) private var scale

    private final class Ready { var path: String?; var image: UIImage? }

    private var boxHeight: CGFloat { height ?? size }

    private var key: String { "\(path ?? "")#\(Int(size * scale))" }

    /// A cover in memory is there with the first picture: no empty box first, and nothing drawn
    /// twice while a list scrolls.
    private var picture: UIImage? {
        guard let path, path != "liked:", !path.hasPrefix("demo:") else { return nil }
        if shown == path, let image { return image }
        if ready.path != path, let hit = ImageLoader.shared.cached(key) { (ready.path, ready.image) = (path, hit) }
        // Until the new one is here, the one before it.
        return ready.image ?? image
    }

    private func show(_ next: UIImage?, of path: String?) {
        (ready.path, ready.image) = (nil, nil)
        (image, shown) = (next, path)
    }

    var body: some View {
        ZStack {
            if let image = picture {
                if let height {
                    GeometryReader { geo in
                        let factor = max(geo.size.width / max(image.size.width, 1),
                                         geo.size.height / max(image.size.height, 1))
                        let scaledWidth = image.size.width * factor
                        let scaledHeight = image.size.height * factor
                        Image(uiImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: scaledWidth, height: scaledHeight)
                            .offset(x: (geo.size.width - scaledWidth) * focalPoint.x,
                                    y: (geo.size.height - scaledHeight) * focalPoint.y)
                    }
                    .frame(width: size, height: height)
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else if path == "liked:" {
                LinearGradient(colors: [Color(hex: "#4b3bdb"), Color(hex: "#a7c4c4")], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "heart.fill").font(.system(size: size * 0.36)).foregroundStyle(.white)
            } else if let path, path.hasPrefix("demo:") {
                DemoCover(seed: path)
            } else {
                Rectangle().fill(Theme.surface3)
                Image(systemName: symbol).font(.system(size: min(size, boxHeight) * 0.32, weight: .regular)).foregroundStyle(Theme.text3)
            }
        }
        .frame(width: size, height: boxHeight)
        .clipShape(clip)
        // Back online, a cover that couldn't load offline tries again.
        .task(id: LoadKey(path: path, online: Connectivity.shared.online)) { await load() }
        .accessibilityHidden(true)
    }

    private struct LoadKey: Equatable { let path: String?; let online: Bool }

    private var clip: AnyShape {
        switch shape {
        case .square: AnyShape(Rectangle())
        case .rounded: AnyShape(RoundedRectangle(cornerRadius: max(4, size * 0.04), style: .continuous))
        case .circle: AnyShape(Circle())
        }
    }

    private func load() async {
        guard let path, !path.hasPrefix("demo:"), path != "liked:" else {
            if image != nil || ready.image != nil { show(nil, of: nil) }
            return
        }
        let pixels = Int(size * scale)
        if ready.path == path || (shown == path && image != nil) { return }
        if let hit = ImageLoader.shared.cached("\(path)#\(pixels)") { return show(hit, of: path) }
        // A cover the server is still making can fail the first time: try again shortly.
        for wait in [0.0, 1.5, 5.0] {
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            let loaded = await ImageLoader.shared.load(path, pixels: pixels)
            // Another cover is shown by now: a late one must not replace it.
            guard !Task.isCancelled else { return }
            if let loaded { return show(loaded, of: path) }
        }
        // No cover rather than the previous song's.
        if shown != path { show(nil, of: nil) }
    }
}

/// Synthetic covers for demo mode and screenshots: a gradient picked from the seed.
struct DemoCover: View {
    let seed: String
    var body: some View {
        let n = abs(seed.hashValueStable) % DemoCover.palettes.count
        let p = DemoCover.palettes[n]
        ZStack {
            LinearGradient(colors: [p.0, p.1], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: DemoCover.symbols[n % DemoCover.symbols.count])
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }
    static let palettes: [(Color, Color)] = [
        (Color(hex: "#ff3b4e"), Color(hex: "#5b0c18")), (Color(hex: "#3ddc97"), Color(hex: "#0b3d2c")),
        (Color(hex: "#5b8cff"), Color(hex: "#14204a")), (Color(hex: "#f5a623"), Color(hex: "#4a2c05")),
        (Color(hex: "#b05bff"), Color(hex: "#2a0d4a")), (Color(hex: "#21c4d9"), Color(hex: "#063a42")),
        (Color(hex: "#ff7ab6"), Color(hex: "#4a0f2b")), (Color(hex: "#8fd14f"), Color(hex: "#1f3a0a")),
    ]
    static let symbols = ["waveform", "music.note", "headphones", "guitars", "pianokeys", "music.mic", "sparkles", "moon.stars"]
}

extension String {
    /// A hash that stays the same between launches (Swift's `hashValue` is seeded per run).
    nonisolated var hashValueStable: Int {
        var h: UInt64 = 1469598103934665603
        for b in utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Int(truncatingIfNeeded: h & 0x7fffffffffffffff)
    }
}
