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

    private struct InFlightEntry {
        let id: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<URL, Error>] = [:]
    }

    private final class ObserverTokenBox: @unchecked Sendable {
        private let lock = NSLock()
        private var token: NSObjectProtocol?

        func store(_ token: NSObjectProtocol) {
            lock.withLock {
                if let old = self.token {
                    NotificationCenter.default.removeObserver(old)
                }
                self.token = token
            }
        }

        deinit {
            lock.withLock {
                if let token {
                    NotificationCenter.default.removeObserver(token)
                    self.token = nil
                }
            }
        }
    }

    private struct ActivePruneState {
        let id: UUID
        let task: Task<Void, Never>
    }

    private var inFlight: [String: InFlightEntry] = [:]
    private let progressRegistry = OSAllocatedUnfairLock<ProgressRegistry>(initialState: ProgressRegistry())
    private let lruTouchRegistry = OSAllocatedUnfairLock<[String: Date]>(initialState: [:])
    private var writesSincePrune = 0
    private var activePrune: ActivePruneState?
    private let settingsObserverBox = ObserverTokenBox()

    public static let defaultMaxDiskCacheBytes: Int64 = Int64(AppSettingsStore.defaultImageCacheLimitMB) * 1024 * 1024
    public static let defaultMaxDiskCacheAge: TimeInterval = 14 * 24 * 60 * 60
    private static let lruTouchThrottleInterval: TimeInterval = 10 * 60

    public nonisolated var configuredMaxDiskCacheBytes: Int64 {
        Int64(max(128, settings.imageCacheLimitMB)) * 1024 * 1024
    }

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

        let token = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: settings,
            queue: nil
        ) { [weak self] note in
            guard AppSettingsStore.changeCategory(from: note).contains(.storage) else { return }
            Task(priority: .utility) { [weak self] in
                await self?.trimDiskCacheIfNeeded()
            }
        }
        settingsObserverBox.store(token)
    }

    private static func defaultDemoGalleryFetch(url: URL) async throws -> (Data, Int) {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("PixAP", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    private nonisolated static func atomicWriteData(
        _ data: Data,
        to destination: URL,
        modificationDate: Date? = nil
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = destination.appendingPathExtension("tmp.\(UUID().uuidString)")
        do {
            try data.write(to: temp, options: .atomic)
            if let modificationDate {
                try? fm.setAttributes([.modificationDate: modificationDate], ofItemAtPath: temp.path)
            }
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp, backupItemName: nil, options: [])
            } else {
                do {
                    try fm.moveItem(at: temp, to: destination)
                } catch {
                    if fm.fileExists(atPath: destination.path) {
                        _ = try fm.replaceItemAt(destination, withItemAt: temp, backupItemName: nil, options: [])
                    } else {
                        throw error
                    }
                }
            }
            if let modificationDate {
                try? fm.setAttributes([.modificationDate: modificationDate], ofItemAtPath: destination.path)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    private nonisolated func touchDiskCacheEntryIfNeeded(at url: URL) {
        guard !settings.isDemoMode else { return }
        let path = url.path
        let now = nowProvider()
        let shouldTouch = lruTouchRegistry.withLock { map -> Bool in
            if let last = map[path], now.timeIntervalSince(last) < Self.lruTouchThrottleInterval {
                return false
            }
            if map.count >= 2048 {
                map.removeAll(keepingCapacity: true)
            }
            map[path] = now
            return true
        }
        guard shouldTouch else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: path)
        }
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
            #if DEBUG
            if let localDir = ProcessInfo.processInfo.environment["PIXAP_DEMO_GALLERY_LOCAL_DIR"],
               !localDir.isEmpty {
                let candidate = URL(fileURLWithPath: localDir).appendingPathComponent(demoItem.file)
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
            #endif
            return freshDemoGalleryCacheURL(for: demoItem)
        }
        if FileManager.default.fileExists(atPath: reference) {
            return URL(fileURLWithPath: reference)
        }
        let diskURL = diskCacheURL(for: reference)
        if FileManager.default.fileExists(atPath: diskURL.path) {
            touchDiskCacheEntryIfNeeded(at: diskURL)
            return diskURL
        }
        return nil
    }

    public func fetchImageFileURL(
        for reference: String,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil
    ) async throws -> URL {
        try Task.checkCancellation()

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

        let boxId: UUID
        if let existing = inFlight[reference] {
            boxId = existing.id
        } else {
            let newId = UUID()
            boxId = newId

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

            let isDiskCacheImage: Bool
            let work: @Sendable () async throws -> URL

            // 用户决策：演示模式远端图优先从 GitHub Raw 拉取，失败自动降级至 jsDelivr CDN，写入独立 7 天磁盘缓存；全部失败时回退过期缓存或内置轻量占位图，确保断网也能完整浏览。
            if let demoItem = DemoGalleryCatalog.item(forRemoteURL: reference) {
                isDiskCacheImage = false
                let destination = demoGalleryCacheURL(for: demoItem)
                let fetcher = demoGalleryFetcher
                let nowProvider = self.nowProvider
                let staleFallback = existingDemoGalleryCacheURLIgnoringAge(for: demoItem)
                work = {
                    var lastError: Error?
                    for candidate in demoItem.candidateURLs {
                        try Task.checkCancellation()
                        do {
                            let (data, status) = try await fetcher(candidate)
                            guard (200..<300).contains(status), DemoGalleryCatalog.isLikelyValidImageData(data) else {
                                lastError = PixAPTransportError.httpStatus(status, data)
                                continue
                            }
                            try Self.atomicWriteData(data, to: destination, modificationDate: nowProvider())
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
            } else {
                isDiskCacheImage = true
                let destination = diskCacheURL(for: reference)
                let network = self.network
                let nowProvider = self.nowProvider
                work = {
                    try Task.checkCancellation()
                    guard let url = URL(string: reference) else {
                        throw PixAPTransportError.invalidURL(reference)
                    }
                    let (req, policy) = await network.prepareImageRequest(for: url, timeout: 30)
                    let resp = try await network.send(req, policy: policy, onProgress: progressCallback)
                    try Task.checkCancellation()
                    guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                        throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
                    }
                    try Self.atomicWriteData(resp.data, to: destination, modificationDate: nowProvider())
                    return destination
                }
            }

            let workerTask = Task<Void, Never> { [weak self] in
                let result: Result<URL, Error>
                do {
                    let url = try await work()
                    result = .success(url)
                } catch {
                    result = .failure(error)
                }
                await self?.completeInFlight(
                    reference: reference,
                    boxId: newId,
                    result: result,
                    isDiskCacheImage: isDiskCacheImage
                )
            }
            inFlight[reference] = InFlightEntry(id: newId, task: workerTask)
        }

        let waiterId = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
                if Task.isCancelled {
                    if let entry = self.inFlight[reference], entry.id == boxId, entry.waiters.isEmpty {
                        entry.task.cancel()
                        self.inFlight.removeValue(forKey: reference)
                        self.progressRegistry.withLock { reg in
                            _ = reg.latest.removeValue(forKey: reference)
                        }
                    }
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard var entry = self.inFlight[reference], entry.id == boxId else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                entry.waiters[waiterId] = continuation
                self.inFlight[reference] = entry
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelWaiter(reference: reference, boxId: boxId, waiterId: waiterId)
            }
        }
    }

    private func cancelWaiter(reference: String, boxId: UUID, waiterId: UUID) {
        guard var entry = inFlight[reference], entry.id == boxId else { return }
        guard let continuation = entry.waiters.removeValue(forKey: waiterId) else { return }
        continuation.resume(throwing: CancellationError())
        if entry.waiters.isEmpty {
            entry.task.cancel()
            inFlight.removeValue(forKey: reference)
            progressRegistry.withLock { reg in
                _ = reg.latest.removeValue(forKey: reference)
            }
        } else {
            inFlight[reference] = entry
        }
    }

    private func completeInFlight(
        reference: String,
        boxId: UUID,
        result: Result<URL, Error>,
        isDiskCacheImage: Bool
    ) {
        guard let entry = inFlight[reference], entry.id == boxId else { return }
        inFlight.removeValue(forKey: reference)
        progressRegistry.withLock { reg in
            _ = reg.latest.removeValue(forKey: reference)
        }
        for (_, continuation) in entry.waiters {
            continuation.resume(with: result)
        }
        if isDiskCacheImage, case .success = result {
            writesSincePrune += 1
            if writesSincePrune >= 250 {
                writesSincePrune = 0
                pruneDiskCacheIfNeeded()
            }
        }
    }

    /// Prefetches a remote image directly into the disk cache as raw bytes without decoding
    /// into `CGImage`/`UIImage`, keeping prefetch CPU and memory overhead minimal.
    /// Coalesces with any active download for the same URL and respects task cancellation.
    @discardableResult
    public func prefetchToDisk(for reference: String) async -> URL? {
        guard !reference.isEmpty, !Task.isCancelled else { return nil }
        if let local = cachedFileURLIfPresent(for: reference) {
            return local
        }
        return try? await fetchImageFileURL(for: reference, onProgress: nil)
    }

    /// Convenience alias for disk-only raw-byte prefetching without bitmap decoding.
    @discardableResult
    public func prefetchImage(for reference: String) async -> URL? {
        await prefetchToDisk(for: reference)
    }

    /// Prefetches a bounded batch of remote images strictly to disk (no bitmap decoding),
    /// skipping entries already present on disk and stopping promptly if cancelled.
    public func prefetchToDisk(for references: [String], maxConcurrent: Int = 2) async {
        var seen = Set<String>()
        let pending = references.filter { ref in
            !ref.isEmpty && seen.insert(ref).inserted && cachedFileURLIfPresent(for: ref) == nil
        }
        guard !pending.isEmpty, !Task.isCancelled else { return }
        let limit = max(1, min(maxConcurrent, 4))
        await withTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            let initialCount = min(limit, pending.count)
            while nextIndex < initialCount {
                let ref = pending[nextIndex]
                nextIndex += 1
                group.addTask { [weak self] in
                    guard !Task.isCancelled else { return }
                    _ = await self?.prefetchToDisk(for: ref)
                }
            }
            for await _ in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIndex < pending.count {
                    let ref = pending[nextIndex]
                    nextIndex += 1
                    group.addTask { [weak self] in
                        guard !Task.isCancelled else { return }
                        _ = await self?.prefetchToDisk(for: ref)
                    }
                }
            }
        }
    }

    private func clearActivePruneTask(id: UUID) {
        if activePrune?.id == id {
            activePrune = nil
        }
    }

    /// Bounded LRU disk cache maintenance running asynchronously off-actor on a low-priority utility task,
    /// honoring the live `settings.imageCacheLimitMB` cap across both `imageCacheDirectory` and `ugoiraCacheDirectory`.
    public func pruneDiskCacheIfNeeded(
        maxBytes: Int64? = nil,
        maxAge: TimeInterval = PixAPImagePipeline.defaultMaxDiskCacheAge
    ) {
        guard !settings.isDemoMode else { return }
        guard activePrune == nil else { return }
        let effectiveMaxBytes = maxBytes ?? configuredMaxDiskCacheBytes
        let imageDir = locations.imageCacheDirectory
        let ugoiraDir = locations.ugoiraCacheDirectory
        let now = nowProvider()
        let pruneId = UUID()
        let task = Task.detached(priority: .utility) { [weak self] in
            Self.performDiskCachePrune(
                imageCacheDir: imageDir,
                ugoiraCacheDir: ugoiraDir,
                maxBytes: effectiveMaxBytes,
                maxAge: maxAge,
                now: now
            )
            await self?.clearActivePruneTask(id: pruneId)
        }
        activePrune = ActivePruneState(id: pruneId, task: task)
    }

    /// Immediately trims the disk cache off-actor against the current `settings.imageCacheLimitMB` cap
    /// (e.g., right after the user lowers the cap in settings) and awaits completion.
    public func trimDiskCacheIfNeeded(
        maxBytes: Int64? = nil,
        maxAge: TimeInterval = PixAPImagePipeline.defaultMaxDiskCacheAge
    ) async {
        guard !settings.isDemoMode else { return }
        if let existing = activePrune {
            await existing.task.value
        }
        let effectiveMaxBytes = maxBytes ?? configuredMaxDiskCacheBytes
        let imageDir = locations.imageCacheDirectory
        let ugoiraDir = locations.ugoiraCacheDirectory
        let now = nowProvider()
        let pruneId = UUID()
        let task = Task.detached(priority: .utility) { [weak self] in
            Self.performDiskCachePrune(
                imageCacheDir: imageDir,
                ugoiraCacheDir: ugoiraDir,
                maxBytes: effectiveMaxBytes,
                maxAge: maxAge,
                now: now
            )
            await self?.clearActivePruneTask(id: pruneId)
        }
        activePrune = ActivePruneState(id: pruneId, task: task)
        await task.value
    }

    private nonisolated static func performDiskCachePrune(
        imageCacheDir: URL,
        ugoiraCacheDir: URL,
        maxBytes: Int64,
        maxAge: TimeInterval,
        now: Date
    ) {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-maxAge)
        let staleTempCutoff = now.addingTimeInterval(-3600)
        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var totalBytes: Int64 = 0

        if fm.fileExists(atPath: imageCacheDir.path),
           let enumerator = fm.enumerator(
               at: imageCacheDir,
               includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let fileURL as URL in enumerator {
                guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                      values.isRegularFile == true else { continue }
                let mtime = values.contentModificationDate ?? .distantPast
                if fileURL.lastPathComponent.contains(".tmp.") {
                    if mtime < staleTempCutoff {
                        try? fm.removeItem(at: fileURL)
                    }
                    continue
                }
                if mtime < cutoff {
                    try? fm.removeItem(at: fileURL)
                    continue
                }
                let size = Int64(values.fileSize ?? 0)
                totalBytes += size
                entries.append((fileURL, size, mtime))
            }
        }

        // Treat each `<ugoiraCacheDir>/<illustId>/` bundle as a single atomic LRU unit so frame sets are never half-evicted.
        if fm.fileExists(atPath: ugoiraCacheDir.path),
           let subItems = try? fm.contentsOfDirectory(
               at: ugoiraCacheDir,
               includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
               options: [.skipsHiddenFiles]
           ) {
            for itemURL in subItems {
                let itemValues = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                if itemValues?.isDirectory == true {
                    var bundleSize: Int64 = 0
                    var latestMtime = itemValues?.contentModificationDate ?? .distantPast
                    if let subEnum = fm.enumerator(
                        at: itemURL,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                        options: [.skipsHiddenFiles]
                    ) {
                        for case let fURL as URL in subEnum {
                            guard let fv = try? fURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
                                  fv.isRegularFile == true else { continue }
                            bundleSize += Int64(fv.fileSize ?? 0)
                            if let m = fv.contentModificationDate, m > latestMtime {
                                latestMtime = m
                            }
                        }
                    }
                    if latestMtime < cutoff {
                        try? fm.removeItem(at: itemURL)
                        continue
                    }
                    totalBytes += bundleSize
                    entries.append((itemURL, bundleSize, latestMtime))
                } else {
                    let mtime = itemValues?.contentModificationDate ?? .distantPast
                    if mtime < cutoff {
                        try? fm.removeItem(at: itemURL)
                        continue
                    }
                    let size = Int64(itemValues?.fileSize ?? 0)
                    totalBytes += size
                    entries.append((itemURL, size, mtime))
                }
            }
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
