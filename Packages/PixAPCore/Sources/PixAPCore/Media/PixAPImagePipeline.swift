import CryptoKit
import Foundation
import os

/// Pure Swift disk-backed image pipeline directly powered by `PixivNetworkEngine`
/// (supports `standard` / `compat` SNI-less direct IP / custom mirror `PixivImageSource` / DemoMode bundle assets
/// with ZERO `FlutterMethodChannel` round-trips).
public actor PixAPImagePipeline {
    private typealias ProgressHandler = @Sendable (Int64, Int64?) -> Void

    private struct ProgressSnapshot: Sendable {
        let received: Int64
        let expected: Int64?
    }

    private struct ProgressRegistry: Sendable {
        var listeners: [String: [UUID: ProgressHandler]] = [:]
        var latest: [String: ProgressSnapshot] = [:]
    }

    public typealias DemoGalleryFetchHandler = @Sendable (URL) async throws -> (Data, Int)

    public let locations: StorageLocations
    public let settings: AppSettingsStore
    public let network: PixivNetworkEngine

    private let demoGalleryFetcher: DemoGalleryFetchHandler
    private let nowProvider: @Sendable () -> Date

    private var inFlight: [String: Task<URL, Error>] = [:]
    private let progressRegistry = OSAllocatedUnfairLock<ProgressRegistry>(initialState: ProgressRegistry())
    private var writesSincePrune = 0

    public static let defaultMaxDiskCacheBytes: Int64 = 400 * 1024 * 1024
    public static let defaultMaxDiskCacheAge: TimeInterval = 14 * 24 * 60 * 60

    public init(
        locations: StorageLocations,
        settings: AppSettingsStore,
        network: PixivNetworkEngine,
        demoGalleryFetcher: DemoGalleryFetchHandler? = nil,
        nowProvider: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.locations = locations
        self.settings = settings
        self.network = network
        self.demoGalleryFetcher = demoGalleryFetcher ?? { url in
            try await Self.defaultDemoGalleryFetch(url: url)
        }
        self.nowProvider = nowProvider
        try? FileManager.default.createDirectory(at: locations.imageCacheDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: locations.demoGalleryCacheDirectory, withIntermediateDirectories: true)
    }

    private static func defaultDemoGalleryFetch(url: URL) async throws -> (Data, Int) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    public nonisolated func demoGalleryCacheURL(for item: DemoGalleryItem) -> URL {
        locations.demoGalleryCacheDirectory.appendingPathComponent(item.file)
    }

    private nonisolated func freshDemoGalleryCacheURL(for item: DemoGalleryItem) -> URL? {
        let url = demoGalleryCacheURL(for: item)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, size > 0,
              let mtime = values.contentModificationDate else {
            return nil
        }
        let age = nowProvider().timeIntervalSince(mtime)
        if age <= DemoGalleryCatalog.cacheTTL {
            return url
        }
        return nil
    }

    private nonisolated func existingDemoGalleryCacheURLIgnoringAge(for item: DemoGalleryItem) -> URL? {
        let url = demoGalleryCacheURL(for: item)
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size > 0 else {
            return nil
        }
        return url
    }

    public nonisolated func diskCacheURL(for remoteURLString: String) -> URL {
        let digest = SHA256.hash(data: Data(remoteURLString.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        let ext = (URL(string: remoteURLString)?.pathExtension.lowercased()).flatMap {
            ["jpg", "jpeg", "png", "gif", "webp"].contains($0) ? $0 : nil
        } ?? "img"
        return locations.imageCacheDirectory.appendingPathComponent("\(hash).\(ext)")
    }

    public nonisolated func cachedFileURLIfPresent(for reference: String) -> URL? {
        if let demoURL = DemoAssetBundle.fileURL(for: reference) {
            return demoURL
        }
        if let demoItem = DemoGalleryCatalog.item(forRemoteURL: reference) {
            return freshDemoGalleryCacheURL(for: demoItem)
        }
        if FileManager.default.fileExists(atPath: reference) {
            return URL(fileURLWithPath: reference)
        }
        let diskURL = diskCacheURL(for: reference)
        if FileManager.default.fileExists(atPath: diskURL.path) {
            return diskURL
        }
        return nil
    }

    public func fetchImageFileURL(
        for reference: String,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil
    ) async throws -> URL {
        if let local = cachedFileURLIfPresent(for: reference) {
            onProgress?(1, 1)
            return local
        }

        let listenerID: UUID?
        if let onProgress {
            let id = UUID()
            listenerID = id
            let snapshot = progressRegistry.withLock { reg -> ProgressSnapshot? in
                reg.listeners[reference, default: [:]][id] = onProgress
                return reg.latest[reference]
            }
            if let snapshot {
                onProgress(snapshot.received, snapshot.expected)
            }
        } else {
            listenerID = nil
        }

        defer {
            if let listenerID {
                progressRegistry.withLock { reg in
                    reg.listeners[reference]?.removeValue(forKey: listenerID)
                    if reg.listeners[reference]?.isEmpty == true {
                        reg.listeners.removeValue(forKey: reference)
                    }
                }
            }
        }

        if let existing = inFlight[reference] {
            return try await existing.value
        }

        let registry = progressRegistry
        let progressCallback: ProgressHandler = { received, expected in
            let callbacks = registry.withLock { reg -> [ProgressHandler] in
                reg.latest[reference] = ProgressSnapshot(received: received, expected: expected)
                guard let map = reg.listeners[reference], !map.isEmpty else { return [] }
                return Array(map.values)
            }
            for cb in callbacks {
                cb(received, expected)
            }
        }

        // 用户决策：演示模式远端图优先从 GitHub Raw 拉取，失败自动降级至 jsDelivr CDN，写入独立 7 天磁盘缓存；全部失败时回退过期缓存或内置轻量占位图，确保断网也能完整浏览。
        if let demoItem = DemoGalleryCatalog.item(forRemoteURL: reference) {
            let destination = demoGalleryCacheURL(for: demoItem)
            let fetcher = demoGalleryFetcher
            let nowProvider = self.nowProvider
            let staleFallback = existingDemoGalleryCacheURLIgnoringAge(for: demoItem)
            let task = Task<URL, Error> {
                var lastError: Error?
                for candidate in demoItem.candidateURLs {
                    do {
                        let (data, status) = try await fetcher(candidate)
                        guard (200..<300).contains(status), DemoGalleryCatalog.isLikelyValidImageData(data) else {
                            lastError = PixAPTransportError.httpStatus(status, data)
                            continue
                        }
                        let fm = FileManager.default
                        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let temp = destination.appendingPathExtension("tmp.\(UUID().uuidString)")
                        try data.write(to: temp, options: .atomic)
                        if fm.fileExists(atPath: destination.path) {
                            try? fm.removeItem(at: destination)
                        }
                        try fm.moveItem(at: temp, to: destination)
                        try? fm.setAttributes([.modificationDate: nowProvider()], ofItemAtPath: destination.path)
                        progressCallback(Int64(data.count), Int64(data.count))
                        return destination
                    } catch {
                        if error is CancellationError { throw error }
                        lastError = error
                    }
                }
                if let staleFallback {
                    progressCallback(1, 1)
                    return staleFallback
                }
                if let bundled = DemoAssetBundle.urlForIndex(demoItem.fallbackIndex) {
                    progressCallback(1, 1)
                    return bundled
                }
                throw lastError ?? PixAPTransportError.invalidURL(reference)
            }
            inFlight[reference] = task
            do {
                let result = try await task.value
                inFlight.removeValue(forKey: reference)
                progressRegistry.withLock { reg in
                    _ = reg.latest.removeValue(forKey: reference)
                }
                return result
            } catch {
                inFlight.removeValue(forKey: reference)
                progressRegistry.withLock { reg in
                    _ = reg.latest.removeValue(forKey: reference)
                }
                throw error
            }
        }

        let destination = diskCacheURL(for: reference)

        let task = Task<URL, Error> {
            guard let url = URL(string: reference) else {
                throw PixAPTransportError.invalidURL(reference)
            }
            let (req, policy) = await self.network.prepareImageRequest(for: url, timeout: 30)
            let resp = try await self.network.send(req, policy: policy, onProgress: progressCallback)
            guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
            }
            let fm = FileManager.default
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temp = destination.appendingPathExtension("tmp.\(UUID().uuidString)")
            try resp.data.write(to: temp, options: .atomic)
            if fm.fileExists(atPath: destination.path) {
                try? fm.removeItem(at: destination)
            }
            try fm.moveItem(at: temp, to: destination)
            return destination
        }

        inFlight[reference] = task
        do {
            let result = try await task.value
            inFlight.removeValue(forKey: reference)
            progressRegistry.withLock { reg in
                _ = reg.latest.removeValue(forKey: reference)
            }
            writesSincePrune += 1
            if writesSincePrune >= 250 {
                writesSincePrune = 0
                pruneDiskCacheIfNeeded()
            }
            return result
        } catch {
            inFlight.removeValue(forKey: reference)
            progressRegistry.withLock { reg in
                _ = reg.latest.removeValue(forKey: reference)
            }
            throw error
        }
    }

    /// Bounded LRU disk cache maintenance so browsed images never grow without limit.
    public func pruneDiskCacheIfNeeded(
        maxBytes: Int64 = PixAPImagePipeline.defaultMaxDiskCacheBytes,
        maxAge: TimeInterval = PixAPImagePipeline.defaultMaxDiskCacheAge
    ) {
        guard !settings.isDemoMode else { return }
        let fm = FileManager.default
        let dir = locations.imageCacheDirectory
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                  at: dir,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }

        let cutoff = Date().addingTimeInterval(-maxAge)
        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var totalBytes: Int64 = 0

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            let mtime = values.contentModificationDate ?? .distantPast
            if mtime < cutoff {
                try? fm.removeItem(at: fileURL)
                continue
            }
            totalBytes += size
            entries.append((fileURL, size, mtime))
        }

        guard totalBytes > maxBytes else { return }
        entries.sort { $0.mtime < $1.mtime }
        let targetBytes = Int64(Double(maxBytes) * 0.8)
        for entry in entries where totalBytes > targetBytes {
            try? fm.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }

    /// Removes expired (> 7 days) cached DemoMode gallery images from `demoGalleryCacheDirectory`.
    public func pruneDemoGalleryCacheIfNeeded(maxAge: TimeInterval = DemoGalleryCatalog.cacheTTL) {
        let fm = FileManager.default
        let dir = locations.demoGalleryCacheDirectory
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                  at: dir,
                  includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }
        let cutoff = nowProvider().addingTimeInterval(-maxAge)
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let mtime = values.contentModificationDate ?? .distantPast
            if mtime < cutoff {
                try? fm.removeItem(at: fileURL)
            }
        }
    }

    public func fetchImageData(for reference: String) async throws -> Data {
        let fileURL = try await fetchImageFileURL(for: reference)
        return try Data(contentsOf: fileURL)
    }

    private func directorySizeBytes(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else { return 0 }
        var total: Int64 = 0
        if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let url as URL in enumerator {
                if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    total += Int64(size)
                }
            }
        }
        return total
    }

    public func cacheSizeBytes() -> Int64 {
        if settings.isDemoMode {
            let demoBytes = directorySizeBytes(locations.demoGalleryCacheDirectory)
                + directorySizeBytes(locations.imageCacheDirectory)
            if demoBytes > 0 {
                return demoBytes
            }
            return Int64(settings.demoCacheMB) * 1024 * 1024
        }
        var total: Int64 = 0
        let dirs: [URL] = [
            locations.imageCacheDirectory,
            locations.ugoiraCacheDirectory,
            URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true),
        ]
        for dir in dirs {
            total += directorySizeBytes(dir)
        }
        return total
    }

    public func clearCache() {
        let fm = FileManager.default
        if settings.isDemoMode {
            for dir in [locations.demoGalleryCacheDirectory, locations.imageCacheDirectory] where fm.fileExists(atPath: dir.path) {
                try? fm.removeItem(at: dir)
            }
            try? fm.createDirectory(at: locations.demoGalleryCacheDirectory, withIntermediateDirectories: true)
            try? fm.createDirectory(at: locations.imageCacheDirectory, withIntermediateDirectories: true)
            settings.demoCacheMB = 0
            return
        }
        let dirs: [URL] = [
            locations.imageCacheDirectory,
            locations.ugoiraCacheDirectory,
            URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true),
        ]
        for dir in dirs where fm.fileExists(atPath: dir.path) {
            try? fm.removeItem(at: dir)
        }
        try? fm.createDirectory(at: locations.imageCacheDirectory, withIntermediateDirectories: true)
    }
}
