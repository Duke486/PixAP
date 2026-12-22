import AppKit
import ImageIO
import PixAPCore
import SwiftUI

/// High-performance, DemoMode-isolated macOS image memory cache and off-main-thread
/// `CGImageSource` thumbnail decoder for AppKit feeds and SwiftUI shelves.
@MainActor
final class MacImageLoaderCache {
    static let shared = MacImageLoaderCache()

    private let cache: NSCache<NSString, NSImage>
    private var cacheGeneration: UInt64 = 0

    private final class InFlightEntry {
        var waiters: Set<UUID> = []
        var task: Task<NSImage?, Never>?
    }

    private var inFlight: [String: InFlightEntry] = [:]
    private var prefetchTask: Task<Void, Never>?

    private init() {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 160 * 1024 * 1024
        cache.countLimit = 800
        self.cache = cache
    }

    private func makeKey(urlString: String, maxPixelSize: Int, isDemoMode: Bool) -> String {
        let demoFlag = isDemoMode ? "1" : "0"
        return "\(demoFlag)|\(max(64, maxPixelSize))|\(urlString)"
    }

    func cachedImage(for urlString: String, maxPixelSize: Int, isDemoMode: Bool) -> NSImage? {
        guard !urlString.isEmpty else { return nil }
        let key = makeKey(urlString: urlString, maxPixelSize: maxPixelSize, isDemoMode: isDemoMode)
        return cache.object(forKey: key as NSString)
    }

    func loadImage(
        urlString: String,
        maxPixelSize: Int = 720,
        runtime: PixAPRuntime
    ) async -> NSImage? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isDemoMode = runtime.settings.isDemoMode
        let pixelLimit = max(64, maxPixelSize)
        let key = makeKey(urlString: trimmed, maxPixelSize: pixelLimit, isDemoMode: isDemoMode)

        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        let waiterID = UUID()
        let entry: InFlightEntry
        if let existing = inFlight[key] {
            entry = existing
            entry.waiters.insert(waiterID)
        } else {
            let newEntry = InFlightEntry()
            newEntry.waiters.insert(waiterID)
            let expectedGeneration = cacheGeneration
            let pipeline = runtime.imagePipeline

            newEntry.task = Task<NSImage?, Never> { [weak self] in
                guard !Task.isCancelled else { return nil }
                do {
                    let data = try await pipeline.fetchImageData(for: trimmed)
                    guard !Task.isCancelled else { return nil }

                    let decoded = await Self.decodeOffMainThread(data: data, maxPixelSize: pixelLimit)
                    guard !Task.isCancelled, let decoded else { return nil }

                    let image = NSImage(
                        cgImage: decoded.cgImage,
                        size: NSSize(width: decoded.cgImage.width, height: decoded.cgImage.height)
                    )
                    if let self, self.cacheGeneration == expectedGeneration {
                        self.cache.setObject(image, forKey: key as NSString, cost: decoded.byteCost)
                    }
                    return image
                } catch {
                    return nil
                }
            }

            inFlight[key] = newEntry
            entry = newEntry
        }

        defer {
            if let current = inFlight[key], current === entry {
                current.waiters.remove(waiterID)
                if current.waiters.isEmpty {
                    current.task?.cancel()
                    inFlight.removeValue(forKey: key)
                }
            }
        }

        guard let task = entry.task else { return nil }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self, weak entry] in
                guard let self, let entry else { return }
                guard let current = self.inFlight[key], current === entry else { return }
                current.waiters.remove(waiterID)
                if current.waiters.isEmpty {
                    current.task?.cancel()
                    self.inFlight.removeValue(forKey: key)
                }
            }
        }
    }

    /// Prefetches upcoming artwork URLs with bounded concurrency (`<= 4`),
    /// cancelling any stale prefetch batch immediately.
    func prefetch(urls: [String], maxPixelSize: Int = 720, runtime: PixAPRuntime) {
        prefetchTask?.cancel()
        prefetchTask = nil

        let isDemoMode = runtime.settings.isDemoMode
        let pixelLimit = max(64, maxPixelSize)

        var seen = Set<String>()
        var pending: [String] = []
        pending.reserveCapacity(urls.count)
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            if cachedImage(for: trimmed, maxPixelSize: pixelLimit, isDemoMode: isDemoMode) == nil {
                pending.append(trimmed)
            }
        }

        guard !pending.isEmpty else { return }

        let maxConcurrency = 4
        prefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                var nextIndex = 0
                let initialCount = min(maxConcurrency, pending.count)
                while nextIndex < initialCount {
                    let url = pending[nextIndex]
                    nextIndex += 1
                    group.addTask { [weak self] in
                        guard !Task.isCancelled else { return }
                        _ = await self?.loadImage(urlString: url, maxPixelSize: pixelLimit, runtime: runtime)
                    }
                }

                while await group.next() != nil {
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        break
                    }
                    if nextIndex < pending.count {
                        let url = pending[nextIndex]
                        nextIndex += 1
                        group.addTask { [weak self] in
                            guard !Task.isCancelled else { return }
                            _ = await self?.loadImage(urlString: url, maxPixelSize: pixelLimit, runtime: runtime)
                        }
                    }
                }
            }
        }
    }

    func cancelPrefetch() {
        prefetchTask?.cancel()
        prefetchTask = nil
    }

    func clearMemoryCache() {
        cacheGeneration &+= 1
        prefetchTask?.cancel()
        prefetchTask = nil
        for entry in inFlight.values {
            entry.task?.cancel()
        }
        inFlight.removeAll()
        cache.removeAllObjects()
    }

    // MARK: - Off-Main-Thread ImageIO Downsampling

    private struct DecodedThumbnail: @unchecked Sendable {
        let cgImage: CGImage
        let byteCost: Int
    }

    private nonisolated static func decodeOffMainThread(
        data: Data,
        maxPixelSize: Int
    ) async -> DecodedThumbnail? {
        let detached = Task.detached(priority: .userInitiated) { () -> DecodedThumbnail? in
            guard !Task.isCancelled else { return nil }
            guard let cgImage = Self.downsampleToCGImage(data: data, maxPixelSize: maxPixelSize) else {
                return nil
            }
            guard !Task.isCancelled else { return nil }
            let cost = max(1, cgImage.bytesPerRow * cgImage.height)
            return DecodedThumbnail(cgImage: cgImage, byteCost: cost)
        }
        return await withTaskCancellationHandler {
            await detached.value
        } onCancel: {
            detached.cancel()
        }
    }

    nonisolated static func downsampleToCGImage(data: Data, maxPixelSize: Int) -> CGImage? {
        guard !data.isEmpty else { return nil }
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    nonisolated static func downsampleToNSImage(data: Data, maxPixelSize: Int) -> NSImage? {
        guard let cgImage = downsampleToCGImage(data: data, maxPixelSize: maxPixelSize) else {
            return nil
        }
        return NSImage(
            cgImage: cgImage,
            size: NSSize(width: cgImage.width, height: cgImage.height)
        )
    }
}

/// SwiftUI async image view backed by `MacImageLoaderCache`.
/// Performs synchronous memory-cache lookup on first render to avoid flicker
/// and fades in newly decoded thumbnails smoothly (`0.18s`).
struct MacAsyncImageView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let urlString: String
    let maxPixelSize: Int
    let contentMode: SwiftUI.ContentMode
    let onImageLoaded: ((CGSize) -> Void)?

    @State private var loadedImage: NSImage?
    @State private var loadedKey: String = ""
    @State private var isVisible: Bool = false

    init(
        urlString: String,
        maxPixelSize: Int = 720,
        contentMode: SwiftUI.ContentMode = .fill,
        onImageLoaded: ((CGSize) -> Void)? = nil
    ) {
        self.urlString = urlString
        self.maxPixelSize = maxPixelSize
        self.contentMode = contentMode
        self.onImageLoaded = onImageLoaded

        let isDemo = PixAPRuntime.shared.settings.isDemoMode
        let cached = MacImageLoaderCache.shared.cachedImage(
            for: urlString,
            maxPixelSize: maxPixelSize,
            isDemoMode: isDemo
        )
        let key = "\(isDemo ? "1" : "0")|\(maxPixelSize)|\(urlString)"
        _loadedImage = State(initialValue: cached)
        _loadedKey = State(initialValue: cached != nil ? key : "")
        _isVisible = State(initialValue: cached != nil)
    }

    private var currentKey: String {
        "\(appState.isDemoMode ? "1" : "0")|\(maxPixelSize)|\(urlString)"
    }

    private var resolvedImage: NSImage? {
        if loadedKey == currentKey, let loadedImage {
            return loadedImage
        }
        return MacImageLoaderCache.shared.cachedImage(
            for: urlString,
            maxPixelSize: maxPixelSize,
            isDemoMode: appState.isDemoMode
        )
    }

    var body: some View {
        let displayedImage = resolvedImage
        let isSyncHit = (loadedKey != currentKey && displayedImage != nil)

        ZStack {
            Rectangle()
                .fill(colorScheme == .dark ? Color(white: 0.11) : Color(nsColor: .quaternaryLabelColor).opacity(0.18))

            if let displayedImage {
                Image(nsImage: displayedImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .opacity((isVisible || isSyncHit) ? 1.0 : 0.0)
            }
        }
        .clipped()
        .task(id: currentKey) {
            let key = currentKey
            if let cached = MacImageLoaderCache.shared.cachedImage(
                for: urlString,
                maxPixelSize: maxPixelSize,
                isDemoMode: appState.isDemoMode
            ) {
                loadedImage = cached
                loadedKey = key
                isVisible = true
                onImageLoaded?(cached.size)
                return
            }

            if loadedKey != key {
                loadedImage = nil
                loadedKey = ""
                isVisible = false
            }

            let fetched = await MacImageLoaderCache.shared.loadImage(
                urlString: urlString,
                maxPixelSize: maxPixelSize,
                runtime: appState.runtime
            )
            guard !Task.isCancelled, key == currentKey else { return }
            if let fetched {
                loadedImage = fetched
                loadedKey = key
                onImageLoaded?(fetched.size)
                withAnimation(.easeOut(duration: 0.18)) {
                    isVisible = true
                }
            }
        }
    }
}
