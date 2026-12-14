import CryptoKit
import Foundation
import os

/// Pure Swift disk-backed image pipeline directly powered by `PixivNetworkEngine`
/// (supports `standard` / `compat` transport / custom `PixivImageSource` / DemoMode bundle assets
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
    private var cacheEpoch: UInt64 = 0
    private var writesSincePrune = 0
    private var activePrune: ActivePruneState?
    private var activeClearCount = 0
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

    private nonisolated static let hexChars: [UInt8] = Array("0123456789abcdef".utf8)

    private nonisolated static func hexString<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for byte in bytes {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    private nonisolated static func atomicWriteData(
        _ data: Data,
        to destination: URL,
        modificationDate: Date? = nil
    ) throws {
        let fm = FileManager.default
        let temp = destination.appendingPathExtension("tmp.\(UUID().uuidString)")
        do {
            do {
                try data.write(to: temp, options: [])
            } catch {
                try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: temp, options: [])
            }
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
        let hash = Self.hexString(digest)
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
        if isAllowedLocalImagePath(reference), FileManager.default.fileExists(atPath: reference) {
            return URL(fileURLWithPath: reference)
        }
        let diskURL = diskCacheURL(for: reference)
        if FileManager.default.fileExists(atPath: diskURL.path) {
            touchDiskCacheEntryIfNeeded(at: diskURL)
            return diskURL
        }
        return nil
    }

    private nonisolated static let forbiddenLocalImageExtensions: Set<String> = [
        "db", "sqlite", "sqlite3", "plist", "bak", "wal", "shm", "journal", "json",
    ]

    private nonisolated func isAllowedLocalImagePath(_ reference: String) -> Bool {
        guard reference.hasPrefix("/"), !reference.contains("://") else { return false }
        let candidate = URL(fileURLWithPath: reference).resolvingSymlinksInPath().standardizedFileURL
        let ext = candidate.pathExtension.lowercased()
        if Self.forbiddenLocalImageExtensions.contains(ext) {
            return false
        }
        let candidatePath = candidate.path
        let docsRoot = locations.documentsDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        let cachesRoot = locations.cachesDirectory.resolvingSymlinksInPath().standardizedFileURL.path
        if docsRoot != cachesRoot,
           candidatePath == docsRoot || candidatePath.hasPrefix(docsRoot + "/") {
            return false
        }
        var allowedRoots: [URL] = [
            locations.cachesDirectory,
            locations.imageCacheDirectory,
            locations.ugoiraCacheDirectory,
            locations.demoGalleryCacheDirectory,
            FileManager.default.temporaryDirectory,
            Bundle.main.bundleURL,
        ]
        if let demoAssetDir = DemoAssetBundle.urlForIndex(0)?.deletingLastPathComponent() {
            allowedRoots.append(demoAssetDir)
        }
        for root in allowedRoots {
            let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
            if candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/") {
                return true
            }
        }
        return false
    }

    /// Fetches raw image bytes under actor-isolated handoff protection against concurrent `clearCache()`.
    /// If `clearCache()` rotates and deletes the cache directory right at the suspension boundary after
    /// `fetchImageFileURL` completes, transparently re-fetches once without masking non-cache errors.
    public func fetchImageData(
        for reference: String,
        onProgress: (@Sendable (Int64, Int64?) -> Void)? = nil
    ) async throws -> Data {
        for attempt in 0..<2 {
            try Task.checkCancellation()
            let epochBefore = cacheEpoch
            let url = try await fetchImageFileURL(for: reference, onProgress: onProgress)
            try Task.checkCancellation()
            do {
                return try Data(contentsOf: url)
            } catch {
                let cacheInvalidated = (cacheEpoch != epochBefore)
                    || !FileManager.default.fileExists(atPath: url.path)
                    || Self.isMissingFileReadError(error)
                if attempt == 0 && !Task.isCancelled && cacheInvalidated {
                    continue
                }
                throw error
            }
        }
        throw CancellationError()
    }

    private static func isMissingFileReadError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            return ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError
        }
        if ns.domain == NSPOSIXErrorDomain {
            return ns.code == Int(ENOENT)
        }
        return false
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
            let expectedEpoch = cacheEpoch

            // 用户决策：演示模式远端图优先从 GitHub Raw 拉取，失败自动降级至 jsDelivr CDN，写入独立 7 天磁盘缓存；全部失败时回退过期缓存或内置轻量占位图，确保断网也能完整浏览。
            if let demoItem = DemoGalleryCatalog.item(forRemoteURL: reference) {
                isDiskCacheImage = false
                let destination = demoGalleryCacheURL(for: demoItem)
                let fetcher = demoGalleryFetcher
                let nowProvider = self.nowProvider
                let staleFallback = existingDemoGalleryCacheURLIgnoringAge(for: demoItem)
                work = { [weak self] in
                    var lastError: Error?
                    for candidate in demoItem.candidateURLs {
                        try Task.checkCancellation()
                        do {
                            let (data, status) = try await fetcher(candidate)
                            guard (200..<300).contains(status), DemoGalleryCatalog.isLikelyValidImageData(data) else {
                                lastError = PixAPTransportError.httpStatus(status, data)
                                continue
                            }
                            guard let self else { throw CancellationError() }
                            try await self.commitFetchedData(
                                data,
                                to: destination,
                                expectedEpoch: expectedEpoch,
                                modificationDate: nowProvider()
                            )
                            progressCallback(Int64(data.count), Int64(data.count))
                            return destination
                        } catch {
                            if error is CancellationError { throw error }
                            lastError = error
                        }
                    }
                    if let staleFallback, FileManager.default.fileExists(atPath: staleFallback.path) {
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
                work = { [weak self] in
                    try Task.checkCancellation()
                    guard let url = URL(string: reference),
                          let scheme = url.scheme?.lowercased(),
                          scheme == "https" || scheme == "http" else {
                        throw PixAPTransportError.invalidURL(reference)
                    }
                    let (req, policy) = await network.prepareImageRequest(for: url, timeout: 60)
                    let resp = try await network.send(req, policy: policy, onProgress: progressCallback)
                    try Task.checkCancellation()
                    guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                        throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
                    }
                    guard let self else { throw CancellationError() }
                    try await self.commitFetchedData(
                        resp.data,
                        to: destination,
                        expectedEpoch: expectedEpoch,
                        modificationDate: nowProvider()
                    )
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

    private func commitFetchedData(
        _ data: Data,
        to destination: URL,
        expectedEpoch: UInt64,
        modificationDate: Date
    ) throws {
        guard !Task.isCancelled, cacheEpoch == expectedEpoch else {
            throw CancellationError()
        }
        try Self.atomicWriteData(data, to: destination, modificationDate: modificationDate)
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
        guard !settings.isDemoMode, activeClearCount == 0 else { return }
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
        guard !settings.isDemoMode, activeClearCount == 0 else { return }
        while let existing = activePrune {
            await existing.task.value
            guard !settings.isDemoMode, activeClearCount == 0 else { return }
        }
        guard !settings.isDemoMode, activeClearCount == 0 else { return }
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

    nonisolated static func performDiskCachePrune(
        imageCacheDir: URL,
        ugoiraCacheDir: URL,
        maxBytes: Int64,
        maxAge: TimeInterval,
        now: Date
    ) {
        let fm = FileManager.default
        let cutoff = now.addingTimeInterval(-maxAge)
        let staleTempCutoff = now.addingTimeInterval(-3600)
        let recentCommitCutoff = now.addingTimeInterval(-30)
        var entries: [(url: URL, size: Int64, mtime: Date)] = []
        var totalBytes: Int64 = 0

        if fm.fileExists(atPath: imageCacheDir.path),
           let enumerator = fm.enumerator(
               at: imageCacheDir,
               includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
               options: [.skipsHiddenFiles]
           ) {
            for case let fileURL as URL in enumerator {
                if Task.isCancelled { return }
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
        // Active staging/trash directories (leading `.` or `.tmp.`) are strictly excluded from LRU eviction
        // and only reaped once abandoned beyond `staleTempCutoff`.
        if fm.fileExists(atPath: ugoiraCacheDir.path),
           let subItems = try? fm.contentsOfDirectory(
               at: ugoiraCacheDir,
               includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey],
               options: []
           ) {
            for itemURL in subItems {
                if Task.isCancelled { return }
                let name = itemURL.lastPathComponent
                let isStagingOrHidden = name.hasPrefix(".") || name.contains(".tmp.")
                let itemValues = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey])
                if itemValues?.isDirectory == true {
                    var bundleSize: Int64 = 0
                    var latestMtime = itemValues?.contentModificationDate ?? .distantPast
                    if let subEnum = fm.enumerator(
                        at: itemURL,
                        includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                        options: []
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
                    if isStagingOrHidden {
                        if latestMtime < staleTempCutoff {
                            try? fm.removeItem(at: itemURL)
                        }
                        continue
                    }
                    if latestMtime < cutoff {
                        try? fm.removeItem(at: itemURL)
                        continue
                    }
                    totalBytes += bundleSize
                    // Protect freshly committed Ugoira bundles from immediate concurrent trim eviction.
                    if latestMtime < recentCommitCutoff {
                        entries.append((itemURL, bundleSize, latestMtime))
                    }
                } else {
                    let mtime = itemValues?.contentModificationDate ?? .distantPast
                    if isStagingOrHidden {
                        if mtime < staleTempCutoff {
                            try? fm.removeItem(at: itemURL)
                        }
                        continue
                    }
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
            if Task.isCancelled { return }
            try? fm.removeItem(at: entry.url)
            totalBytes -= entry.size
        }
    }

    private nonisolated static func pruneDemoGalleryCacheSync(dir: URL, cutoff: Date) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                  at: dir,
                  includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return
        }
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true else { continue }
            let mtime = values.contentModificationDate ?? .distantPast
            if mtime < cutoff {
                try? fm.removeItem(at: fileURL)
            }
        }
    }

    /// Removes expired (> 7 days) cached DemoMode gallery images from `demoGalleryCacheDirectory`.
    /// Runs filesystem traversal off-actor so concurrent image fetches are never blocked.
    public func pruneDemoGalleryCacheIfNeeded(maxAge: TimeInterval = DemoGalleryCatalog.cacheTTL) async {
        let dir = locations.demoGalleryCacheDirectory
        let cutoff = nowProvider().addingTimeInterval(-maxAge)
        await Task.detached(priority: .utility) {
            Self.pruneDemoGalleryCacheSync(dir: dir, cutoff: cutoff)
        }.value
    }

    private nonisolated static func directorySizeBytes(_ dir: URL) -> Int64 {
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

    public func cacheSizeBytes() async -> Int64 {
        let isDemo = settings.isDemoMode
        let demoCacheMB = settings.demoCacheMB
        let demoDir = locations.demoGalleryCacheDirectory
        let imageDir = locations.imageCacheDirectory
        let ugoiraDir = locations.ugoiraCacheDirectory
        let dioDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true)
        return await Task.detached(priority: .utility) {
            if isDemo {
                let demoBytes = Self.directorySizeBytes(demoDir) + Self.directorySizeBytes(imageDir)
                if demoBytes > 0 {
                    return demoBytes
                }
                return Int64(demoCacheMB) * 1024 * 1024
            }
            return Self.directorySizeBytes(imageDir)
                + Self.directorySizeBytes(ugoiraDir)
                + Self.directorySizeBytes(dioDir)
        }.value
    }

    public func clearCache() async {
        // Reject new prune/trim tasks while clearing (reference-counted for concurrent callers),
        // cancel all in-flight fetches & prunes, wait until every prune exits, THEN bump `cacheEpoch`
        // and atomically rotate directories so neither an orphaned prune nor a reentrant fetch can
        // touch the freshly recreated directory.
        activeClearCount += 1
        defer { activeClearCount -= 1 }

        let cancelledEntries = inFlight.values
        inFlight.removeAll()
        for entry in cancelledEntries {
            entry.task.cancel()
            for (_, continuation) in entry.waiters {
                continuation.resume(throwing: CancellationError())
            }
        }
        while let prune = activePrune {
            prune.task.cancel()
            await prune.task.value
            if activePrune?.id == prune.id {
                activePrune = nil
            }
        }
        cacheEpoch &+= 1
        // Cancel any new in-flight fetches that arrived while awaiting prune cancellation.
        let lateEntries = inFlight.values
        inFlight.removeAll()
        for entry in lateEntries {
            entry.task.cancel()
            for (_, continuation) in entry.waiters {
                continuation.resume(throwing: CancellationError())
            }
        }
        progressRegistry.withLock { reg in
            reg.latest.removeAll()
        }
        lruTouchRegistry.withLock { map in
            map.removeAll()
        }

        let isDemo = settings.isDemoMode
        let demoDir = locations.demoGalleryCacheDirectory
        let imageDir = locations.imageCacheDirectory
        let dioDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true)

        // Note: `UgoiraEngine.clearAllCache()` is the sole owner of `ugoiraCacheDirectory` so two actors
        // never race rotating/deleting the same Ugoira directory; `cacheSizeBytes()` only reads its size.
        let fm = FileManager.default
        let targetsToRotate = isDemo ? [demoDir, imageDir] : [imageDir, dioDir]
        var trashDirs: [URL] = []
        for dir in targetsToRotate where fm.fileExists(atPath: dir.path) {
            let trash = dir.deletingLastPathComponent()
                .appendingPathComponent(".\(dir.lastPathComponent).trash.\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.moveItem(at: dir, to: trash)
                trashDirs.append(trash)
            } catch {
                // Never pass an active live directory into off-actor deletion (new fetches could write into it
                // before background removal runs). Remove synchronously inside actor isolation instead.
                try? fm.removeItem(at: dir)
            }
        }
        if isDemo {
            try? fm.createDirectory(at: demoDir, withIntermediateDirectories: true)
        }
        try? fm.createDirectory(at: imageDir, withIntermediateDirectories: true)

        let dirsToDelete = trashDirs
        await Task.detached(priority: .utility) {
            let bgFM = FileManager.default
            for dir in dirsToDelete where bgFM.fileExists(atPath: dir.path) {
                try? bgFM.removeItem(at: dir)
            }
        }.value
        if isDemo {
            settings.demoCacheMB = 0
        }
    }
}
