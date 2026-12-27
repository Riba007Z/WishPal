import AppKit
import Foundation
import ImageIO
import SwiftUI

/// In-memory downsampled thumbnail cache so scrolling `SidebarView`, selecting items in `ItemDetailView`,
/// and viewing `SearchResultsPanel` never re-fetch or re-decode full-resolution product images on the main thread.
public final class ProductThumbnailCache: @unchecked Sendable {
    public static let shared = ProductThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 180
        c.totalCostLimit = 32 * 1024 * 1024 // ~32 MB decoded RGBA cap
        return c
    }()

    private let lock = NSLock()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    private init() {}

    public func cachedImage(urlString: String, maxPixelSize: Int) -> NSImage? {
        let key = cacheKey(urlString: urlString, maxPixelSize: maxPixelSize) as NSString
        return cache.object(forKey: key)
    }

    public func loadImage(urlString: String, maxPixelSize: Int) async -> NSImage? {
        let key = cacheKey(urlString: urlString, maxPixelSize: maxPixelSize)
        if let hit = cache.object(forKey: key as NSString) {
            return hit
        }

        let task: Task<NSImage?, Never> = lock.withLock {
            if let existing = inFlight[key] {
                return existing
            }
            let created = Task.detached(priority: .utility) { () -> NSImage? in
                guard let url = URL(string: urlString),
                      let scheme = url.scheme?.lowercased(),
                      (scheme == "http" || scheme == "https") else {
                    return nil
                }
                var req = URLRequest(url: url, timeoutInterval: 15)
                req.cachePolicy = .returnCacheDataElseLoad
                do {
                    let (data, response) = try await URLSession.shared.data(for: req)
                    if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                        return nil
                    }
                    guard !data.isEmpty else { return nil }
                    return Self.downsample(data: data, maxPixelSize: maxPixelSize)
                } catch {
                    return nil
                }
            }
            inFlight[key] = created
            return created
        }

        let image = await task.value
        _ = lock.withLock {
            inFlight.removeValue(forKey: key)
        }

        if let image {
            let cost = max(1, Int(image.size.width * image.size.height * 4))
            cache.setObject(image, forKey: key as NSString, cost: cost)
        }
        return image
    }

    private func cacheKey(urlString: String, maxPixelSize: Int) -> String {
        "\(maxPixelSize)|\(urlString)"
    }

    private static func downsample(data: Data, maxPixelSize: Int) -> NSImage? {
        let cfData = data as CFData
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(cfData, sourceOptions as CFDictionary) else {
            return NSImage(data: data)
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(40, maxPixelSize)
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(data: data)
    }
}

@MainActor
private final class CachedImageLoader: ObservableObject {
    @Published var image: NSImage?
    private(set) var loadedKey: String?
    private var task: Task<Void, Never>?

    func ensureLoaded(urlString: String?, maxPixelSize: Int) {
        guard let urlString, !urlString.isEmpty else {
            cancel()
            if image != nil { image = nil }
            loadedKey = nil
            return
        }
        let key = "\(maxPixelSize)|\(urlString)"
        if loadedKey == key { return }

        if let hit = ProductThumbnailCache.shared.cachedImage(urlString: urlString, maxPixelSize: maxPixelSize) {
            cancel()
            loadedKey = key
            if image !== hit { image = hit }
            return
        }

        cancel()
        loadedKey = key
        if image != nil { image = nil }
        task = Task { [weak self] in
            let loaded = await ProductThumbnailCache.shared.loadImage(
                urlString: urlString,
                maxPixelSize: maxPixelSize
            )
            guard !Task.isCancelled, let self, self.loadedKey == key else { return }
            if self.image !== loaded {
                self.image = loaded
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }

    deinit {
        task?.cancel()
    }
}

public struct CachedProductImage<Placeholder: View>: View {
    public let urlString: String?
    public let maxPixelSize: Int
    public let contentMode: ContentMode
    private let placeholder: () -> Placeholder

    @StateObject private var loader = CachedImageLoader()

    public init(
        urlString: String?,
        maxPixelSize: Int = 96,
        contentMode: ContentMode = .fill,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.urlString = urlString
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
        self.placeholder = placeholder
    }

    public var body: some View {
        let displayedImage: NSImage? = {
            guard let urlString, !urlString.isEmpty else { return nil }
            let expectedKey = "\(maxPixelSize)|\(urlString)"
            if loader.loadedKey == expectedKey, let loaded = loader.image {
                return loaded
            }
            return ProductThumbnailCache.shared.cachedImage(
                urlString: urlString,
                maxPixelSize: maxPixelSize
            )
        }()

        Group {
            if let displayedImage {
                Image(nsImage: displayedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .onAppear {
            loader.ensureLoaded(urlString: urlString, maxPixelSize: maxPixelSize)
        }
        .onChange(of: urlString) { _, nextURL in
            loader.ensureLoaded(urlString: nextURL, maxPixelSize: maxPixelSize)
        }
    }
}
