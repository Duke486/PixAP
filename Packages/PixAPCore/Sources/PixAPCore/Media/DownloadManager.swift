import Foundation
#if canImport(Photos)
import Photos
#endif

public enum EnqueueSaveOutcome: Equatable, Sendable {
    case enqueued(DownloadTaskRecord)
    case alreadyInQueue(DownloadTaskRecord)
    case demoSimulated
}

public struct DownloadJobSnapshot: Codable, Equatable, Sendable, Identifiable {
    public let id: Int
    public let illustId: Int
    public let userId: Int
    public let title: String
    public let userName: String
    public let fileName: String
    public let url: String
    public let status: Int
    public let progress: Double?

    public init(
        id: Int,
        illustId: Int,
        userId: Int,
        title: String,
        userName: String,
        fileName: String,
        url: String,
        status: Int,
        progress: Double? = nil
    ) {
        self.id = id
        self.illustId = illustId
        self.userId = userId
        self.title = title
        self.userName = userName
        self.fileName = fileName
        self.url = url
        self.status = status
        self.progress = progress
    }
}

public enum FilenameFormatter {
    public static func sanitize(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?>|<\"")
            .union(.controlCharacters)
        return String(raw.unicodeScalars.filter { !forbidden.contains($0) })
    }

    public static func buildFileName(
        illust: PixivIllust,
        pageIndex: Int,
        url: String,
        formatTemplate: String,
        singleFolder: Bool,
        overSanityLevelFolder: Bool
    ) -> String {
        let ext = url.lowercased().contains(".png") ? ".png" : ".jpg"
        let template = formatTemplate.isEmpty ? AppSettingsStore.defaultSaveFormat : formatTemplate
        var base = template
            .replacingOccurrences(of: "{illust_id}", with: String(illust.id))
            .replacingOccurrences(of: "{user_id}", with: String(illust.user.id))
            .replacingOccurrences(of: "{part}", with: String(pageIndex))
            .replacingOccurrences(of: "{user_name}", with: sanitize(illust.user.name))
            .replacingOccurrences(of: "{title}", with: sanitize(illust.title))
        base = sanitize(base)
        if base.isEmpty {
            base = "\(illust.id)_p\(pageIndex)"
        }
        let withExt = base + ext
        if overSanityLevelFolder && illust.sanityLevel > 2 {
            return "sanity/\(withExt)"
        }
        if singleFolder {
            let folder = "\(sanitize(illust.user.name))_\(illust.user.id)"
            return "\(folder)/\(withExt)"
        }
        return withExt
    }

    public static func formatCopyInfo(illust: PixivIllust, template: String) -> String {
        let raw = template.isEmpty ? AppSettingsStore.defaultCopyInfoText : template
        return raw
            .replacingOccurrences(of: "{title}", with: illust.title)
            .replacingOccurrences(of: "{user_name}", with: illust.user.name)
            .replacingOccurrences(of: "{illust_id}", with: String(illust.id))
            .replacingOccurrences(of: "{user_id}", with: String(illust.user.id))
    }
}

/// Pure Swift concurrent download queue backed by `task1.db` (`DownloadTaskStore`)
/// and native Photos saving (`pxez` / `pxez_sanity` albums), fixing `DocumentPlugin`'s
/// `/` path staging bug and awaiting actual Photos commit completion.
public actor DownloadManager {
    public let taskStore: DownloadTaskStore
    public let settings: AppSettingsStore
    public let network: PixivNetworkEngine
    public let imagePipeline: PixAPImagePipeline

    private var activeTasks: [Int: Task<Void, Never>] = [:]
    private var progressByTaskId: [Int: Double] = [:]
    private var pendingQueue: [DownloadTaskRecord] = []

    /// Optional custom saver hook for unit tests or macOS Finder export (P4).
    public var customSaveHandler: (@Sendable (Data, String, Int) async throws -> Void)?

    public func setCustomSaveHandler(_ handler: (@Sendable (Data, String, Int) async throws -> Void)?) {
        self.customSaveHandler = handler
    }

    public init(
        taskStore: DownloadTaskStore,
        settings: AppSettingsStore,
        network: PixivNetworkEngine,
        imagePipeline: PixAPImagePipeline
    ) {
        self.taskStore = taskStore
        self.settings = settings
        self.network = network
        self.imagePipeline = imagePipeline
    }

    public func enqueue(
        illust: PixivIllust,
        pageIndex: Int = 0,
        forceRetry: Bool = false
    ) async throws -> EnqueueSaveOutcome {
        let url = illust.originalImageURL(at: pageIndex) ?? illust.detailURL(pageIndex: pageIndex, quality: 2)
        guard !url.isEmpty else {
            throw PixAPTransportError.invalidURL("Empty artwork download URL")
        }

        let fileName = FilenameFormatter.buildFileName(
            illust: illust,
            pageIndex: pageIndex,
            url: url,
            formatTemplate: settings.saveFormat,
            singleFolder: settings.singleFolder,
            overSanityLevelFolder: settings.overSanityLevelFolder
        )

        if settings.isDemoMode {
            // In DemoMode, record a completed local task in isolated `demo/task1.db` without hitting live network or Photos
            let existing = try taskStore.find(byURL: url)
            if let existing, !forceRetry {
                return .alreadyInQueue(existing)
            }
            if let existing, let eid = existing.id {
                try taskStore.delete(id: eid)
            }
            let rec = try taskStore.insert(DownloadTaskRecord(
                title: illust.title,
                userName: illust.user.name,
                url: url,
                sanityLevel: illust.sanityLevel,
                illustId: illust.id,
                userId: illust.user.id,
                status: DownloadTaskStatus.completed.rawValue,
                fileName: fileName,
                medium: illust.imageUrls.medium
            ))
            _ = rec
            return .demoSimulated
        }

        if let existing = try taskStore.find(byURL: url) {
            if !forceRetry {
                return .alreadyInQueue(existing)
            }
            if let eid = existing.id {
                activeTasks[eid]?.cancel()
                activeTasks.removeValue(forKey: eid)
                try taskStore.delete(id: eid)
            }
        }

        let record = try taskStore.insert(DownloadTaskRecord(
            title: illust.title,
            userName: illust.user.name,
            url: url,
            sanityLevel: illust.sanityLevel,
            illustId: illust.id,
            userId: illust.user.id,
            status: DownloadTaskStatus.queued.rawValue,
            fileName: fileName,
            medium: illust.imageUrls.medium
        ))
        pendingQueue.append(record)
        pumpQueue()
        return .enqueued(record)
    }

    public func enqueueAllPages(illust: PixivIllust) async throws -> Int {
        let count = illust.pageCountNormalized()
        var added = 0
        for idx in 0..<count {
            let outcome = try await enqueue(illust: illust, pageIndex: idx, forceRetry: false)
            if case .enqueued = outcome { added += 1 }
            if case .demoSimulated = outcome { added += 1 }
        }
        return added
    }

    public func jobs(status: Int = DownloadTaskStatus.allFilter.rawValue, asc: Bool = false) -> [DownloadJobSnapshot] {
        let allRecords = (try? taskStore.all(asc: asc)) ?? []
        var snapshots: [DownloadJobSnapshot] = []
        for rec in allRecords {
            guard let id = rec.id else { continue }
            let isRunning = activeTasks[id] != nil
            let effectiveStatus = isRunning ? DownloadTaskStatus.running.rawValue : rec.status
            if status != DownloadTaskStatus.allFilter.rawValue && effectiveStatus != status {
                continue
            }
            snapshots.append(DownloadJobSnapshot(
                id: id,
                illustId: rec.illustId,
                userId: rec.userId,
                title: rec.title,
                userName: rec.userName,
                fileName: rec.fileName,
                url: rec.url,
                status: effectiveStatus,
                progress: isRunning ? (progressByTaskId[id] ?? 0.0) : nil
            ))
        }
        return snapshots
    }

    public func retry(id: Int? = nil, url: String? = nil) -> Bool {
        var target: DownloadTaskRecord?
        if let id { target = try? taskStore.find(id: id) }
        if target == nil, let url { target = try? taskStore.find(byURL: url) }
        guard var rec = target, let recId = rec.id else { return false }

        activeTasks[recId]?.cancel()
        activeTasks.removeValue(forKey: recId)
        progressByTaskId.removeValue(forKey: recId)
        rec.status = DownloadTaskStatus.queued.rawValue
        try? taskStore.update(rec)
        pendingQueue.removeAll { $0.id == recId }
        pendingQueue.append(rec)
        pumpQueue()
        return true
    }

    public func retryAllFailed() {
        let failed = (try? taskStore.query(status: DownloadTaskStatus.failed.rawValue, asc: true)) ?? []
        for var rec in failed {
            guard let id = rec.id else { continue }
            rec.status = DownloadTaskStatus.queued.rawValue
            try? taskStore.update(rec)
            pendingQueue.removeAll { $0.id == id }
            pendingQueue.append(rec)
        }
        pumpQueue()
    }

    public func delete(id: Int) -> Bool {
        activeTasks[id]?.cancel()
        activeTasks.removeValue(forKey: id)
        progressByTaskId.removeValue(forKey: id)
        pendingQueue.removeAll { $0.id == id }
        do {
            try taskStore.delete(id: id)
            return true
        } catch {
            return false
        }
    }

    public func clear(onlyCompleted: Bool) {
        if onlyCompleted {
            try? taskStore.deleteCompleted()
        } else {
            for (_, task) in activeTasks { task.cancel() }
            activeTasks.removeAll()
            progressByTaskId.removeAll()
            pendingQueue.removeAll()
            try? taskStore.deleteAll()
        }
    }

    // MARK: - Queue Execution

    private func pumpQueue() {
        let maxConcurrent = max(1, settings.maxRunningTask)
        while activeTasks.count < maxConcurrent && !pendingQueue.isEmpty {
            let next = pendingQueue.removeFirst()
            guard let id = next.id, activeTasks[id] == nil else { continue }
            progressByTaskId[id] = 0.0
            let task = Task { [weak self] in
                guard let self else { return }
                await self.runDownload(record: next, taskId: id)
            }
            activeTasks[id] = task
        }
    }

    private func updateProgress(taskId: Int, value: Double) {
        progressByTaskId[taskId] = min(max(0, value), 1)
    }

    private func runDownload(record: DownloadTaskRecord, taskId: Int) async {
        defer {
            activeTasks.removeValue(forKey: taskId)
            progressByTaskId.removeValue(forKey: taskId)
            pumpQueue()
        }

        do {
            let data: Data
            if let cached = imagePipeline.cachedFileURLIfPresent(for: record.url) {
                data = try Data(contentsOf: cached)
                updateProgress(taskId: taskId, value: 0.9)
            } else {
                guard let url = URL(string: record.url) else {
                    throw PixAPTransportError.invalidURL(record.url)
                }
                let (req, policy) = await network.prepareImageRequest(for: url, timeout: 60)
                let resp = try await network.send(req, policy: policy) { [weak self] received, total in
                    guard let self, let total, total > 0 else { return }
                    let pct = Double(received) / Double(total)
                    Task { await self.updateProgress(taskId: taskId, value: pct) }
                }
                guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                    throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
                }
                data = resp.data
                // Warm disk cache too
                let cacheDest = imagePipeline.diskCacheURL(for: record.url)
                try? FileManager.default.createDirectory(at: cacheDest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheDest, options: .atomic)
            }

            if let custom = customSaveHandler {
                try await custom(data, record.fileName, record.sanityLevel ?? 2)
            } else {
                let album = (record.fileName.contains("sanity") || (settings.overSanityLevelFolder && (record.sanityLevel ?? 0) > 2))
                    ? "pxez_sanity" : "pxez"
                try await PhotosAlbumSaver.saveImageData(data, fileName: record.fileName, albumName: album)
            }

            try? taskStore.updateStatus(id: taskId, status: .completed)
        } catch {
            if !Task.isCancelled {
                try? taskStore.updateStatus(id: taskId, status: .failed)
            }
        }
    }
}

// MARK: - Photos Library Saver (Fixes legacy `/` path bug & awaits actual commit)

public enum PhotosSaveError: Error, LocalizedError, Sendable {
    case permissionDenied
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Photos library permission denied"
        case .writeFailed(let msg): return "Failed to save to Photos: \(msg)"
        }
    }
}

public enum PhotosAlbumSaver {
    public static func saveImageData(_ data: Data, fileName: String, albumName: String) async throws {
        #if canImport(Photos)
        try await ensureAuthorization()
        let album = try await findOrCreateAlbum(named: albumName)

        // Safely flatten any `/` directory prefix (e.g. `sanity/...` or `artist_123/...`) so staging NEVER fails!
        let ext = URL(fileURLWithPath: fileName).pathExtension
        let safeExt = ext.isEmpty ? "jpg" : ext
        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("PixAPSaveStage", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagedURL = stagingDir.appendingPathComponent("\(UUID().uuidString).\(safeExt)")
        try data.write(to: stagedURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: stagedURL) }

        try await saveFileURL(stagedURL, to: album)
        #else
        throw PhotosSaveError.writeFailed("Photos framework unavailable")
        #endif
    }

    public static func saveFileURL(_ fileURL: URL, albumName: String) async throws {
        #if canImport(Photos)
        try await ensureAuthorization()
        let album = try await findOrCreateAlbum(named: albumName)
        try await saveFileURL(fileURL, to: album)
        #else
        throw PhotosSaveError.writeFailed("Photos framework unavailable")
        #endif
    }

    #if canImport(Photos)
    private static func ensureAuthorization() async throws {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited { return }
        let granted = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard granted == .authorized || granted == .limited else {
            throw PhotosSaveError.permissionDenied
        }
    }

    private static func findOrCreateAlbum(named name: String) async throws -> PHAssetCollection {
        if let existing = findAlbum(named: name) {
            return existing
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            }) { success, error in
                if success {
                    cont.resume(returning: ())
                } else {
                    cont.resume(throwing: PhotosSaveError.writeFailed(error?.localizedDescription ?? "Album creation failed"))
                }
            }
        }
        if let created = findAlbum(named: name) {
            return created
        }
        throw PhotosSaveError.writeFailed("Unable to locate created album \(name)")
    }

    private static func findAlbum(named name: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", name)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }

    private static func saveFileURL(_ fileURL: URL, to album: PHAssetCollection) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                guard let req = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL),
                      let placeholder = req.placeholderForCreatedAsset else {
                    return
                }
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSFastEnumeration)
            }) { success, error in
                if success {
                    cont.resume(returning: ())
                } else {
                    cont.resume(throwing: PhotosSaveError.writeFailed(error?.localizedDescription ?? "Asset write failed"))
                }
            }
        }
    }
    #endif
}
