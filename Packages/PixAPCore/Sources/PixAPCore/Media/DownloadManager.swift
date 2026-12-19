import Foundation
import os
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
    public let sanityLevel: Int?
    public let xRestrict: Int?
    public let mediumUrl: String?

    public init(
        id: Int,
        illustId: Int,
        userId: Int,
        title: String,
        userName: String,
        fileName: String,
        url: String,
        status: Int,
        progress: Double? = nil,
        sanityLevel: Int? = nil,
        xRestrict: Int? = nil,
        mediumUrl: String? = nil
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
        self.sanityLevel = sanityLevel
        self.xRestrict = xRestrict
        self.mediumUrl = mediumUrl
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
        let rawExt = URL(string: url)?.pathExtension.lowercased() ?? ""
        let ext: String
        switch rawExt {
        case "png", "jpg", "jpeg", "webp", "gif":
            ext = ".\(rawExt)"
        default:
            ext = url.lowercased().contains(".png") ? ".png" : ".jpg"
        }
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
}

/// Pure Swift concurrent download queue backed by `task1.db` (`DownloadTaskStore`)
/// and native Photos saving (`PixAP` / `PixAP_sanity` albums), fixing `DocumentPlugin`'s
/// `/` path staging bug and awaiting actual Photos commit completion.
public actor DownloadManager {
    public let taskStore: DownloadTaskStore
    public let settings: AppSettingsStore
    public let network: PixivNetworkEngine
    public let imagePipeline: PixAPImagePipeline

    private struct ActiveDownload {
        let attemptID: UUID
        let task: Task<Void, Never>
    }

    private var activeTasks: [Int: ActiveDownload] = [:]
    private var progressByTaskId: [Int: Double] = [:]
    private var pendingQueue: [DownloadTaskRecord] = []
    private var didRestorePersistedQueue = false

    /// Optional custom saver hook for unit tests or macOS Finder export (P4).
    public var customSaveHandler: (@Sendable (Data, String, Int) async throws -> Void)?

    /// Optional hook provided by the app layer to look up cached translated artwork titles
    /// when `settings.saveImageEmbedMetadata` has `.translatedTitle` enabled.
    public var translatedTitleProvider: (@Sendable (String) async -> String?)?

    public func setCustomSaveHandler(_ handler: (@Sendable (Data, String, Int) async throws -> Void)?) {
        self.customSaveHandler = handler
    }

    public func setTranslatedTitleProvider(_ provider: (@Sendable (String) async -> String?)?) {
        self.translatedTitleProvider = provider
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
        if !settings.isDemoMode {
            Task { [weak self] in
                await self?.restorePersistedQueueIfNeeded()
            }
        }
    }

    /// Restores unfinished `.queued` and interrupted `.running` records from `task1.db` on cold start
    /// so tasks left behind by a killed process never get permanently wedged.
    public func restorePersistedQueueIfNeeded() {
        guard !didRestorePersistedQueue else { return }
        didRestorePersistedQueue = true
        guard !settings.isDemoMode else { return }

        let interruptedRunning = (try? taskStore.query(status: DownloadTaskStatus.running.rawValue, asc: true)) ?? []
        let persistedQueued = (try? taskStore.query(status: DownloadTaskStatus.queued.rawValue, asc: true)) ?? []

        var existingIds = Set(pendingQueue.compactMap(\.id))
        for var rec in interruptedRunning {
            guard let id = rec.id, activeTasks[id] == nil else { continue }
            rec.status = DownloadTaskStatus.queued.rawValue
            try? taskStore.updateStatus(id: id, status: .queued)
            if existingIds.insert(id).inserted {
                pendingQueue.append(rec)
            }
        }
        for rec in persistedQueued {
            guard let id = rec.id, activeTasks[id] == nil else { continue }
            if existingIds.insert(id).inserted {
                pendingQueue.append(rec)
            }
        }
        if !pendingQueue.isEmpty {
            pumpQueue()
        }
    }

    /// Cancels all in-memory download tasks (e.g. during runtime teardown / DemoMode switch)
    /// without deleting persisted task rows.
    public func cancelAllActive() {
        for (id, entry) in activeTasks {
            entry.task.cancel()
            try? taskStore.updateStatus(id: id, status: .queued)
        }
        activeTasks.removeAll()
        progressByTaskId.removeAll()
        pendingQueue.removeAll()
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
            // Preserve raw `sanity_level` semantics for album routing and store content restriction independently in `x_restrict`.
            // Store page-specific `medium` URL (`detailURL(pageIndex:quality:0)`) so multi-page comic tasks never show page 0 for page N.
            let ratingTier = illust.isR18G ? 2 : (illust.isR18Only ? 1 : 0)
            let pageMediumURL = illust.detailURL(pageIndex: pageIndex, quality: 0)
            let rec = try taskStore.insert(DownloadTaskRecord(
                title: illust.title,
                userName: illust.user.name,
                url: url,
                sanityLevel: illust.sanityLevel,
                illustId: illust.id,
                userId: illust.user.id,
                status: DownloadTaskStatus.completed.rawValue,
                fileName: fileName,
                medium: pageMediumURL,
                xRestrict: ratingTier
            ))
            _ = rec
            return .demoSimulated
        }

        if !settings.isDemoMode {
            restorePersistedQueueIfNeeded()
        }
        if let existing = try taskStore.find(byURL: url) {
            if !forceRetry {
                return .alreadyInQueue(existing)
            }
            if let eid = existing.id {
                activeTasks[eid]?.task.cancel()
                activeTasks.removeValue(forKey: eid)
                progressByTaskId.removeValue(forKey: eid)
                pendingQueue.removeAll { $0.id == eid || $0.url == url }
                try taskStore.delete(id: eid)
            }
        }
        pendingQueue.removeAll { $0.url == url }

        let ratingTier = illust.isR18G ? 2 : (illust.isR18Only ? 1 : 0)
        let pageMediumURL = illust.detailURL(pageIndex: pageIndex, quality: 0)
        let record = try taskStore.insert(DownloadTaskRecord(
            title: illust.title,
            userName: illust.user.name,
            url: url,
            sanityLevel: illust.sanityLevel,
            illustId: illust.id,
            userId: illust.user.id,
            status: DownloadTaskStatus.queued.rawValue,
            fileName: fileName,
            medium: pageMediumURL,
            xRestrict: ratingTier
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
        if !settings.isDemoMode {
            restorePersistedQueueIfNeeded()
        }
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
                progress: isRunning ? (progressByTaskId[id] ?? 0.0) : nil,
                sanityLevel: rec.sanityLevel,
                xRestrict: rec.xRestrict,
                mediumUrl: rec.medium
            ))
        }
        return snapshots
    }

    public func retry(id: Int? = nil, url: String? = nil) -> Bool {
        var target: DownloadTaskRecord?
        if let id { target = try? taskStore.find(id: id) }
        if target == nil, let url { target = try? taskStore.find(byURL: url) }
        guard var rec = target, let recId = rec.id else { return false }

        activeTasks[recId]?.task.cancel()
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
        activeTasks[id]?.task.cancel()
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
            for (_, entry) in activeTasks { entry.task.cancel() }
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
            guard let id = next.id,
                  activeTasks[id] == nil,
                  (try? taskStore.find(id: id)) != nil else { continue }
            let attemptID = UUID()
            progressByTaskId[id] = 0.0
            let task = Task { [weak self] in
                guard let self else { return }
                await self.runDownload(record: next, taskId: id, attemptID: attemptID)
            }
            activeTasks[id] = ActiveDownload(attemptID: attemptID, task: task)
        }
    }

    private func updateProgress(taskId: Int, attemptID: UUID, value: Double) {
        guard activeTasks[taskId]?.attemptID == attemptID else { return }
        let clamped = min(max(0, value), 1)
        let current = progressByTaskId[taskId] ?? 0
        if clamped >= current {
            progressByTaskId[taskId] = clamped
        }
    }

    private func runDownload(record: DownloadTaskRecord, taskId: Int, attemptID: UUID) async {
        defer {
            if activeTasks[taskId]?.attemptID == attemptID {
                activeTasks.removeValue(forKey: taskId)
                progressByTaskId.removeValue(forKey: taskId)
            }
            pumpQueue()
        }

        guard activeTasks[taskId]?.attemptID == attemptID else { return }
        try? taskStore.updateStatus(id: taskId, status: .running)

        do {
            try Task.checkCancellation()
            let lastReported = OSAllocatedUnfairLock<Double>(initialState: -1.0)
            let data = try await imagePipeline.fetchImageData(for: record.url) { [weak self] received, total in
                guard let self, let total, total > 0 else { return }
                let pct = min(max(0.0, Double(received) / Double(total)), 1.0)
                let shouldEmit = lastReported.withLock { prev -> Bool in
                    guard pct >= 1.0 || pct - prev >= 0.02 else { return false }
                    prev = pct
                    return true
                }
                guard shouldEmit else { return }
                Task { await self.updateProgress(taskId: taskId, attemptID: attemptID, value: pct * 0.9) }
            }
            try Task.checkCancellation()
            guard !data.isEmpty else {
                throw PixAPTransportError.invalidURL("Downloaded image data was empty")
            }
            updateProgress(taskId: taskId, attemptID: attemptID, value: 0.9)
            let saveData = try await prepareSaveData(data, for: record)

            if let custom = customSaveHandler {
                try await custom(saveData, record.fileName, record.sanityLevel ?? 2)
            } else {
                let album = (record.fileName.hasPrefix("sanity/") || (settings.overSanityLevelFolder && (record.sanityLevel ?? 0) > 2))
                    ? "PixAP_sanity" : "PixAP"
                try await PhotosAlbumSaver.saveImageData(saveData, fileName: record.fileName, albumName: album)
            }

            guard activeTasks[taskId]?.attemptID == attemptID else { return }
            updateProgress(taskId: taskId, attemptID: attemptID, value: 1.0)
            try? taskStore.updateStatus(id: taskId, status: .completed)
        } catch {
            guard activeTasks[taskId]?.attemptID == attemptID else { return }
            if Task.isCancelled || error is CancellationError {
                try? taskStore.updateStatus(id: taskId, status: .queued)
                // When the download task itself was NOT cancelled (`!Task.isCancelled`), the cancellation
                // came from `imagePipeline.clearCache()` interrupting an in-flight image fetch. Re-enqueue
                // at the head of `pendingQueue` so `defer { pumpQueue() }` transparently resumes the download.
                if !Task.isCancelled && !pendingQueue.contains(where: { $0.id == taskId }) {
                    var requeued = record
                    requeued.status = DownloadTaskStatus.queued.rawValue
                    pendingQueue.insert(requeued, at: 0)
                }
            } else {
                try? taskStore.updateStatus(id: taskId, status: .failed)
            }
        }
    }

    private func prepareSaveData(_ rawData: Data, for record: DownloadTaskRecord) async throws -> Data {
        guard settings.saveImageEmbedMetadata else { return rawData }
        let orderedFields = settings.orderedEnabledImageMetadataFields
        guard !orderedFields.isEmpty else { return rawData }

        var translatedTitle: String?
        if orderedFields.contains(.translatedTitle),
           !record.title.isEmpty,
           let provider = translatedTitleProvider {
            translatedTitle = await provider(record.title)
        }
        try Task.checkCancellation()

        let context = ImageMetadataContext(
            title: record.title,
            translatedTitle: translatedTitle,
            illustId: record.illustId,
            userId: record.userId,
            part: ImageMetadataEmbedder.extractPartIndex(fromURL: record.url, fileName: record.fileName)
        )
        guard let description = ImageMetadataEmbedder.renderDescription(
            orderedEnabledFields: orderedFields,
            context: context
        ) else {
            return rawData
        }

        let embedTask = Task.detached(priority: .utility) {
            ImageMetadataEmbedder.embedDescription(description, into: rawData)
        }
        return try await withTaskCancellationHandler {
            let embedded = await embedTask.value
            try Task.checkCancellation()
            return embedded
        } onCancel: {
            embedTask.cancel()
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

#if canImport(Photos)
private actor PhotosAlbumRegistry {
    static let shared = PhotosAlbumRegistry()

    /// Serializes album lookup and creation so concurrent downloads never create duplicate albums.
    func findOrCreateAlbumLocalIdentifier(named name: String) async throws -> String {
        if let existing = Self.findAlbum(named: name) {
            return existing.localIdentifier
        }
        let createdLocalId = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String?, Error>) in
            final class PlaceholderBox: @unchecked Sendable {
                private let lock = NSLock()
                private var _id: String?
                var id: String? {
                    get { lock.withLock { _id } }
                    set { lock.withLock { _id = newValue } }
                }
            }
            let box = PlaceholderBox()
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
                box.id = req.placeholderForCreatedAssetCollection.localIdentifier
            }) { success, error in
                if success {
                    cont.resume(returning: box.id)
                } else {
                    cont.resume(throwing: PhotosSaveError.writeFailed(error?.localizedDescription ?? "Album creation failed"))
                }
            }
        }
        if let createdLocalId, !createdLocalId.isEmpty {
            return createdLocalId
        }
        if let created = Self.findAlbum(named: name) {
            return created.localIdentifier
        }
        throw PhotosSaveError.writeFailed("Unable to locate created album \(name)")
    }

    private static func findAlbum(named name: String) -> PHAssetCollection? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", name)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
    }
}
#endif

public enum PhotosAlbumSaver {
    public static func saveImageData(_ data: Data, fileName: String, albumName: String) async throws {
        #if canImport(Photos)
        try await ensureAuthorization()
        let albumLocalId = try await PhotosAlbumRegistry.shared.findOrCreateAlbumLocalIdentifier(named: albumName)

        // Safely flatten any `/` directory prefix (e.g. `sanity/...` or `artist_123/...`) so staging NEVER fails!
        let ext = URL(fileURLWithPath: fileName).pathExtension
        let safeExt = ext.isEmpty ? "jpg" : ext
        let stagingDir = FileManager.default.temporaryDirectory.appendingPathComponent("PixAPSaveStage", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        let stagedURL = stagingDir.appendingPathComponent("\(UUID().uuidString).\(safeExt)")
        try data.write(to: stagedURL, options: .atomic)
        defer { try? FileManager.default.removeItem(at: stagedURL) }

        try await saveFileURL(stagedURL, albumLocalIdentifier: albumLocalId)
        #else
        throw PhotosSaveError.writeFailed("Photos framework unavailable")
        #endif
    }

    public static func saveFileURL(_ fileURL: URL, albumName: String) async throws {
        #if canImport(Photos)
        try await ensureAuthorization()
        let albumLocalId = try await PhotosAlbumRegistry.shared.findOrCreateAlbumLocalIdentifier(named: albumName)
        try await saveFileURL(fileURL, albumLocalIdentifier: albumLocalId)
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

    private static func saveFileURL(_ fileURL: URL, albumLocalIdentifier: String) async throws {
        final class CreationState: @unchecked Sendable {
            private let lock = NSLock()
            private var _didCreateAsset = false
            var didCreateAsset: Bool {
                get { lock.withLock { _didCreateAsset } }
                set { lock.withLock { _didCreateAsset = newValue } }
            }
        }
        let state = CreationState()
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                guard let req = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL),
                      let placeholder = req.placeholderForCreatedAsset else {
                    return
                }
                state.didCreateAsset = true
                if let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumLocalIdentifier], options: nil).firstObject {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSFastEnumeration)
                }
            }) { success, error in
                if success && state.didCreateAsset {
                    cont.resume(returning: ())
                } else if !state.didCreateAsset {
                    cont.resume(throwing: PhotosSaveError.writeFailed(error?.localizedDescription ?? "Failed to create photo asset from image data"))
                } else {
                    cont.resume(throwing: PhotosSaveError.writeFailed(error?.localizedDescription ?? "Asset write failed"))
                }
            }
        }
    }
    #endif
}
