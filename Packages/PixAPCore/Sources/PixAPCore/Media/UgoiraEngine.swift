import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

public struct UgoiraFrameAsset: Codable, Equatable, Sendable {
    public let path: String
    public let delayMs: Int

    public init(path: String, delayMs: Int) {
        self.path = path
        self.delayMs = delayMs
    }
}

public enum UgoiraError: Error, LocalizedError, Sendable {
    case invalidZip(String)
    case emptyFrames
    case gifEncodeFailed

    public var errorDescription: String? {
        switch self {
        case .invalidZip(let msg): return "Invalid Ugoira ZIP: \(msg)"
        case .emptyFrames: return "No frames available for Ugoira"
        case .gifEncodeFailed: return "Failed to encode animated GIF"
        }
    }
}

/// Zero-dependency pure-Swift ZIP extractor using system `zlib` (supports STORED=0 & DEFLATE=8),
/// with zero-copy buffer scanning, strict `Z_STREAM_END` verification, and ZIP-bomb size caps.
public enum PureSwiftZipExtractor {
    public static let maxEntryUncompressedBytes: Int = 32 * 1024 * 1024
    public static let maxTotalUncompressedBytes: Int = 256 * 1024 * 1024
    public static let maxEntryCount: Int = 4096

    public static func extract(zipData: Data, to directory: URL) throws -> [String: URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        return try zipData.withUnsafeBytes { (raw: UnsafeRawBufferPointer) throws -> [String: URL] in
            let count = raw.count
            guard count >= 22, let basePtr = raw.baseAddress else {
                throw UgoiraError.invalidZip("File too small")
            }

            // Find End of Central Directory (EOCD signature 0x06054b50) scanning backwards
            let minStart = max(0, count - 65_557)
            var eocdOffset: Int?
            var i = count - 22
            while i >= minStart {
                if raw[i] == 0x50 && raw[i + 1] == 0x4B && raw[i + 2] == 0x05 && raw[i + 3] == 0x06 {
                    eocdOffset = i
                    break
                }
                i -= 1
            }
            guard let eocd = eocdOffset else {
                throw UgoiraError.invalidZip("Missing EOCD signature")
            }

            let entryCount = Int(readLE16(raw, eocd + 10))
            guard entryCount <= maxEntryCount else {
                throw UgoiraError.invalidZip("Too many ZIP entries (\(entryCount))")
            }
            let cdOffset = Int(readLE32(raw, eocd + 16))
            guard cdOffset >= 0 && cdOffset <= count else {
                throw UgoiraError.invalidZip("Invalid central directory offset")
            }

            var cursor = cdOffset
            var extracted: [String: URL] = [:]
            var totalExtractedBytes = 0

            for _ in 0..<entryCount {
                guard cursor + 46 <= count,
                      raw[cursor] == 0x50 && raw[cursor + 1] == 0x4B && raw[cursor + 2] == 0x01 && raw[cursor + 3] == 0x02 else {
                    throw UgoiraError.invalidZip("Invalid central directory header")
                }
                let method = readLE16(raw, cursor + 10)
                let compSizeU32 = readLE32(raw, cursor + 20)
                let uncompSizeU32 = readLE32(raw, cursor + 24)
                let compSize = Int(compSizeU32)
                let uncompSize = Int(uncompSizeU32)
                let nameLen = Int(readLE16(raw, cursor + 28))
                let extraLen = Int(readLE16(raw, cursor + 30))
                let commentLen = Int(readLE16(raw, cursor + 32))
                let localHeaderOffset = Int(readLE32(raw, cursor + 42))

                guard cursor + 46 + nameLen <= count else { break }
                let nameSlice = UnsafeBufferPointer(
                    start: basePtr.advanced(by: cursor + 46).assumingMemoryBound(to: UInt8.self),
                    count: nameLen
                )
                let rawName = String(decoding: nameSlice, as: UTF8.self)
                cursor += 46 + nameLen + extraLen + commentLen

                // Reject path traversal & directories
                let safeName = URL(fileURLWithPath: rawName).lastPathComponent
                if rawName.hasSuffix("/") || safeName.isEmpty || safeName == "." || safeName == ".." {
                    continue
                }

                guard uncompSize >= 0, uncompSize <= maxEntryUncompressedBytes else {
                    throw UgoiraError.invalidZip("Entry \(safeName) exceeds single-entry uncompressed limit")
                }
                let remainingBudget = maxTotalUncompressedBytes - totalExtractedBytes
                guard remainingBudget > 0 else {
                    throw UgoiraError.invalidZip("Archive exceeds total uncompressed size limit")
                }

                // Read Local File Header to locate actual compressed payload
                guard localHeaderOffset >= 0, localHeaderOffset + 30 <= count,
                      raw[localHeaderOffset] == 0x50 && raw[localHeaderOffset + 1] == 0x4B &&
                      raw[localHeaderOffset + 2] == 0x03 && raw[localHeaderOffset + 3] == 0x04 else {
                    continue
                }
                let localNameLen = Int(readLE16(raw, localHeaderOffset + 26))
                let localExtraLen = Int(readLE16(raw, localHeaderOffset + 28))
                let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
                let (dataEnd, overflow) = dataStart.addingReportingOverflow(compSize)
                guard !overflow, dataStart >= 0, dataEnd >= dataStart, dataEnd <= count else { continue }

                let entryCap = min(maxEntryUncompressedBytes, remainingBudget)
                let outputData: Data
                switch method {
                case 0: // STORED
                    guard compSize <= entryCap else {
                        throw UgoiraError.invalidZip("Stored entry \(safeName) exceeds size limit")
                    }
                    outputData = Data(bytes: basePtr.advanced(by: dataStart), count: compSize)
                case 8: // DEFLATE (raw deflate, windowBits = -15)
                    let payloadPtr = basePtr.advanced(by: dataStart).assumingMemoryBound(to: Bytef.self)
                    outputData = try rawInflate(
                        inputPtr: payloadPtr,
                        inputCount: compSize,
                        expectedSize: uncompSize,
                        maxOutputBytes: entryCap
                    )
                default:
                    continue
                }

                totalExtractedBytes += outputData.count
                let destURL = directory.appendingPathComponent(safeName)
                try outputData.write(to: destURL, options: [])
                extracted[safeName] = destURL
            }
            return extracted
        }
    }

    private static func readLE16(_ b: UnsafeRawBufferPointer, _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readLE32(_ b: UnsafeRawBufferPointer, _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func rawInflate(
        inputPtr: UnsafePointer<Bytef>,
        inputCount: Int,
        expectedSize: Int,
        maxOutputBytes: Int
    ) throws -> Data {
        guard inputCount > 0, inputCount <= Int(UInt32.max) else {
            throw UgoiraError.invalidZip("Invalid compressed size")
        }
        var stream = z_stream()
        var status = inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw UgoiraError.invalidZip("inflateInit2 failed") }
        defer { inflateEnd(&stream) }

        var out = Data()
        let initialCap = min(max(expectedSize, inputCount * 2), min(maxOutputBytes, 4 * 1024 * 1024))
        if initialCap > 0 {
            out.reserveCapacity(initialCap)
        }
        let chunkSize = 32_768
        var chunk = Data(count: chunkSize)

        stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inputPtr)
        stream.avail_in = uInt(inputCount)

        while true {
            let produced: Int = chunk.withUnsafeMutableBytes { rawOut in
                guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                stream.next_out = outPtr
                stream.avail_out = uInt(chunkSize)
                status = inflate(&stream, Z_NO_FLUSH)
                return chunkSize - Int(stream.avail_out)
            }
            if produced > 0 {
                if out.count + produced > maxOutputBytes {
                    throw UgoiraError.invalidZip("Deflate stream exceeded uncompressed size limit")
                }
                out.append(chunk.prefix(produced))
            }
            if status == Z_STREAM_END {
                break
            }
            if status != Z_OK {
                throw UgoiraError.invalidZip("inflate failed (\(status))")
            }
            if produced == 0 && stream.avail_in == 0 {
                throw UgoiraError.invalidZip("Truncated deflate stream before Z_STREAM_END")
            }
        }
        guard status == Z_STREAM_END else {
            throw UgoiraError.invalidZip("Incomplete deflate stream (\(status))")
        }
        return out
    }
}

/// Native Ugoira engine: fetches Pixiv Ugoira metadata + ZIP, extracts frames on disk,
/// caches extracted frames for smooth playback, and exports true variable-delay animated GIFs.
public actor UgoiraEngine {
    private struct InFlightEntry {
        let token: UUID
        let globalGeneration: UInt64
        let generation: UInt64
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<[UgoiraFrameAsset], Error>]
    }

    private struct InvalidationEntry {
        let token: UUID
        let task: Task<Void, Never>
    }

    private let locations: StorageLocations
    private let settings: AppSettingsStore
    private let api: PixivAPIClient
    private let network: PixivNetworkEngine
    private let imagePipeline: PixAPImagePipeline?
    private var inFlight: [Int: InFlightEntry] = [:]
    private var cacheGenerations: [Int: UInt64] = [:]
    private var globalClearGeneration: UInt64 = 0
    private var invalidatingTasks: [Int: InvalidationEntry] = [:]
    private var globalClearingTask: InvalidationEntry?

    public init(
        locations: StorageLocations,
        settings: AppSettingsStore,
        api: PixivAPIClient,
        network: PixivNetworkEngine,
        imagePipeline: PixAPImagePipeline? = nil
    ) {
        self.locations = locations
        self.settings = settings
        self.api = api
        self.network = network
        self.imagePipeline = imagePipeline
    }

    public func loadFrames(illustId: Int, forceRefresh: Bool = false) async throws -> [UgoiraFrameAsset] {
        if settings.isDemoMode {
            let demoFrames = await api.demo.ugoiraDemoFrames()
            var resolved: [UgoiraFrameAsset] = []
            resolved.reserveCapacity(demoFrames.count)
            for frame in demoFrames {
                if DemoGalleryCatalog.item(forRemoteURL: frame.path) != nil {
                    if let imagePipeline, let local = try? await imagePipeline.fetchImageFileURL(for: frame.path) {
                        resolved.append(UgoiraFrameAsset(path: local.path, delayMs: frame.delayMs))
                        continue
                    }
                    if let fallback = DemoGalleryCatalog.fallbackBundledURL(for: frame.path) {
                        resolved.append(UgoiraFrameAsset(path: fallback.path, delayMs: frame.delayMs))
                        continue
                    }
                }
                resolved.append(UgoiraFrameAsset(path: frame.path, delayMs: frame.delayMs))
            }
            return resolved
        }

        // Wait for any in-flight global clear or per-illust invalidation before reading disk cache.
        while let clear = globalClearingTask {
            await clear.task.value
            try Task.checkCancellation()
        }
        while let inv = invalidatingTasks[illustId] {
            await inv.task.value
            try Task.checkCancellation()
        }

        let initialGlobalGen = globalClearGeneration
        let initialGen = cacheGenerations[illustId] ?? 0
        let workDir = locations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        if !forceRefresh {
            let manifestURL = workDir.appendingPathComponent("frames.json")
            let cachedFrames: [UgoiraFrameAsset]? = await Task.detached(priority: .userInitiated) {
                Self.validatedCachedFrames(manifestURL: manifestURL)
            }.value
            try Task.checkCancellation()
            if let cachedFrames,
               globalClearGeneration == initialGlobalGen,
               (cacheGenerations[illustId] ?? 0) == initialGen {
                return cachedFrames
            }

            // Re-wait if a global clear or per-illust invalidation started while checking disk cache.
            while let clear = globalClearingTask {
                await clear.task.value
                try Task.checkCancellation()
            }
            while let inv = invalidatingTasks[illustId] {
                await inv.task.value
                try Task.checkCancellation()
            }
        }

        let currentGlobalGen = globalClearGeneration
        let currentGen = cacheGenerations[illustId] ?? 0
        let taskToken: UUID
        if let existing = inFlight[illustId],
           existing.globalGeneration == currentGlobalGen,
           existing.generation == currentGen {
            taskToken = existing.token
        } else {
            let api = self.api
            let network = self.network
            let newToken = UUID()
            taskToken = newToken
            let expectedGlobalGen = currentGlobalGen
            let expectedGen = currentGen
            let workerTask = Task.detached(priority: .userInitiated) { [weak self] in
                let result: Result<[UgoiraFrameAsset], Error>
                do {
                    try Task.checkCancellation()
                    let meta = try await api.getUgoiraMetadata(illustId: illustId)
                    try Task.checkCancellation()
                    guard let zipURL = URL(string: meta.zipUrls.medium) else {
                        throw PixAPTransportError.invalidURL(meta.zipUrls.medium)
                    }
                    let (req, policy) = await network.prepareImageRequest(for: zipURL, timeout: 60)
                    try Task.checkCancellation()
                    let resp = try await network.send(req, policy: policy)
                    try Task.checkCancellation()
                    guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                        throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
                    }
                    let fm = FileManager.default
                    let parentDir = workDir.deletingLastPathComponent()
                    try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
                    // Prefix staging dir with `.tmp.` so cache pruning excludes active extractions.
                    let stagingDir = parentDir.appendingPathComponent(".tmp.\(illustId).\(UUID().uuidString)", isDirectory: true)
                    do {
                        let files = try PureSwiftZipExtractor.extract(zipData: resp.data, to: stagingDir)
                        try Task.checkCancellation()
                        var frames: [UgoiraFrameAsset] = []
                        frames.reserveCapacity(meta.frames.count)
                        for frame in meta.frames {
                            guard let extractedURL = files[frame.file],
                                  Self.isValidExtractedFrameFile(at: extractedURL) else {
                                throw UgoiraError.invalidZip("Invalid extracted Ugoira frame \(frame.file)")
                            }
                            let finalURL = workDir.appendingPathComponent(extractedURL.lastPathComponent)
                            frames.append(UgoiraFrameAsset(path: finalURL.path, delayMs: max(16, frame.delay)))
                        }
                        guard !frames.isEmpty else { throw UgoiraError.emptyFrames }
                        if let encoded = try? JSONEncoder().encode(frames) {
                            try encoded.write(to: stagingDir.appendingPathComponent("frames.json"), options: [])
                        }
                        try Task.checkCancellation()
                        guard let self else {
                            try? fm.removeItem(at: stagingDir)
                            throw CancellationError()
                        }
                        try await self.commitExtractedFrames(
                            illustId: illustId,
                            expectedGlobalGeneration: expectedGlobalGen,
                            expectedGeneration: expectedGen,
                            stagingDir: stagingDir,
                            workDir: workDir
                        )
                        result = .success(frames)
                    } catch {
                        try? fm.removeItem(at: stagingDir)
                        throw error
                    }
                } catch {
                    result = .failure(error)
                }
                await self?.completeInFlight(illustId: illustId, token: newToken, result: result)
            }

            inFlight[illustId] = InFlightEntry(
                token: newToken,
                globalGeneration: expectedGlobalGen,
                generation: expectedGen,
                task: workerTask,
                waiters: [:]
            )
        }

        let waiterId = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[UgoiraFrameAsset], Error>) in
                if Task.isCancelled {
                    if let entry = self.inFlight[illustId], entry.token == taskToken, entry.waiters.isEmpty {
                        entry.task.cancel()
                        self.inFlight.removeValue(forKey: illustId)
                    }
                    continuation.resume(throwing: CancellationError())
                    return
                }
                guard var entry = self.inFlight[illustId], entry.token == taskToken else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                entry.waiters[waiterId] = continuation
                self.inFlight[illustId] = entry
            }
        } onCancel: {
            Task { [weak self] in
                await self?.cancelInFlightWaiter(illustId: illustId, token: taskToken, waiterId: waiterId)
            }
        }
    }

    private func cancelInFlightWaiter(illustId: Int, token: UUID, waiterId: UUID) {
        guard var entry = inFlight[illustId], entry.token == token else { return }
        guard let continuation = entry.waiters.removeValue(forKey: waiterId) else { return }
        continuation.resume(throwing: CancellationError())
        if entry.waiters.isEmpty {
            entry.task.cancel()
            inFlight.removeValue(forKey: illustId)
        } else {
            inFlight[illustId] = entry
        }
    }

    private func completeInFlight(illustId: Int, token: UUID, result: Result<[UgoiraFrameAsset], Error>) {
        guard let entry = inFlight[illustId], entry.token == token else { return }
        inFlight.removeValue(forKey: illustId)
        for (_, continuation) in entry.waiters {
            continuation.resume(with: result)
        }
    }

    /// Actor-serialized commit: only the active generation may move `stagingDir` into `workDir`,
    /// preventing a cancelled, invalidated, or pre-global-clear download from writing stale frames.
    func commitExtractedFrames(
        illustId: Int,
        expectedGlobalGeneration: UInt64? = nil,
        expectedGeneration: UInt64,
        stagingDir: URL,
        workDir: URL
    ) throws {
        let fm = FileManager.default
        let globalMatches = (expectedGlobalGeneration == nil || expectedGlobalGeneration == globalClearGeneration)
        guard !Task.isCancelled,
              globalMatches,
              (cacheGenerations[illustId] ?? 0) == expectedGeneration else {
            try? fm.removeItem(at: stagingDir)
            throw CancellationError()
        }
        try fm.createDirectory(at: workDir.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: workDir.path) {
            _ = try fm.replaceItemAt(workDir, withItemAt: stagingDir, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: stagingDir, to: workDir)
        }
    }

    /// Validates that an extracted frame file is non-empty and carries a readable image header
    /// before committing `stagingDir` over an existing cached `workDir`.
    private nonisolated static func isValidExtractedFrameFile(at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber,
              size.int64Value > 0 else {
            return false
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return false
        }
        return CGImageSourceGetCount(source) > 0
    }

    /// Validates that `frames.json` decodes cleanly AND every single frame file exists on disk.
    nonisolated static func validatedCachedFrames(manifestURL: URL) -> [UgoiraFrameAsset]? {
        guard let data = try? Data(contentsOf: manifestURL),
              let cached = try? JSONDecoder().decode([UgoiraFrameAsset].self, from: data),
              !cached.isEmpty else {
            return nil
        }
        let fm = FileManager.default
        guard cached.allSatisfy({ fm.fileExists(atPath: $0.path) }) else {
            return nil
        }
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: manifestURL.path)
        return cached
    }

    /// Removes the cached Ugoira frame directory under a bumped cache generation so any prior
    /// in-flight download cannot commit stale frames or clear a newer download's tracking entry.
    public func invalidateCache(illustId: Int) async {
        cacheGenerations[illustId, default: 0] &+= 1
        if let removed = inFlight.removeValue(forKey: illustId) {
            removed.task.cancel()
            for (_, cont) in removed.waiters {
                cont.resume(throwing: CancellationError())
            }
        }
        let previousInv = invalidatingTasks[illustId]?.task
        let workDir = locations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        let invToken = UUID()
        let task = Task.detached(priority: .utility) {
            await previousInv?.value
            try? FileManager.default.removeItem(at: workDir)
        }
        invalidatingTasks[illustId] = InvalidationEntry(token: invToken, task: task)
        await task.value
        if invalidatingTasks[illustId]?.token == invToken {
            invalidatingTasks.removeValue(forKey: illustId)
        }
    }

    /// Cancels all in-flight Ugoira downloads, bumps the global clear generation so no pre-clear
    /// extraction can commit stale frames afterward, and atomically rotates + removes the cache directory.
    public func clearAllCache() async {
        globalClearGeneration &+= 1
        let activeEntries = Array(inFlight.values)
        inFlight.removeAll()
        for entry in activeEntries {
            entry.task.cancel()
            for (_, cont) in entry.waiters {
                cont.resume(throwing: CancellationError())
            }
        }

        let pendingPerIllust = invalidatingTasks.values.map(\.task)
        invalidatingTasks.removeAll()
        let previousGlobal = globalClearingTask?.task

        let ugoiraDir = locations.ugoiraCacheDirectory
        let fm = FileManager.default
        var rotatedTrash: URL?
        if fm.fileExists(atPath: ugoiraDir.path) {
            let trash = ugoiraDir.deletingLastPathComponent()
                .appendingPathComponent(".\(ugoiraDir.lastPathComponent).trash.\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.moveItem(at: ugoiraDir, to: trash)
                rotatedTrash = trash
            } catch {
                // If atomic rotation fails, delete synchronously inside actor isolation
                // before recreating the active directory so no off-actor delete can race new writes.
                try? fm.removeItem(at: ugoiraDir)
            }
        }
        try? fm.createDirectory(at: ugoiraDir, withIntermediateDirectories: true)

        let clearToken = UUID()
        let trashToDelete = rotatedTrash
        let task = Task.detached(priority: .utility) {
            await previousGlobal?.value
            for t in pendingPerIllust {
                await t.value
            }
            if let trashToDelete, FileManager.default.fileExists(atPath: trashToDelete.path) {
                try? FileManager.default.removeItem(at: trashToDelete)
            }
        }
        globalClearingTask = InvalidationEntry(token: clearToken, task: task)
        await task.value
        if globalClearingTask?.token == clearToken {
            globalClearingTask = nil
        }
    }

    /// Resamples Ugoira frames onto a 10ms-quantized GIF timeline with a 20ms per-frame minimum floor
    /// using cumulative PTS tracking so 60fps (16ms) and 30fps (33ms) sequences preserve true playback speed.
    public static func resampleFramesForGIF(
        _ frames: [UgoiraFrameAsset]
    ) -> [(frame: UgoiraFrameAsset, delaySeconds: Double)] {
        guard !frames.isEmpty else { return [] }
        var resampled: [(frame: UgoiraFrameAsset, delaySeconds: Double)] = []
        resampled.reserveCapacity(frames.count)
        var sourcePtsMs = 0
        var outputPtsMs = 0

        for frame in frames {
            let frameDelayMs = max(1, frame.delayMs)
            let frameEndMs = sourcePtsMs + frameDelayMs
            sourcePtsMs = frameEndMs

            // Drop intermediate frames already covered by the 20ms GIF floor to prevent 60fps slowdown.
            if !resampled.isEmpty && frameEndMs <= outputPtsMs {
                continue
            }
            let remainingMs = frameEndMs - outputPtsMs
            let delayCentiseconds = max(2, Int((Double(remainingMs) / 10.0).rounded()))
            outputPtsMs += delayCentiseconds * 10
            resampled.append((frame, Double(delayCentiseconds) / 100.0))
        }
        return resampled
    }

    /// Encodes a variable-delay animated GIF from `frames` to a temporary `.gif` URL.
    public static func encodeGIF(
        frames: [UgoiraFrameAsset],
        outputURL: URL? = nil,
        description: String? = nil
    ) throws -> URL {
        let scheduled = resampleFramesForGIF(frames)
        guard !scheduled.isEmpty else { throw UgoiraError.emptyFrames }
        let dest = outputURL ?? FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gif")
        guard let destination = CGImageDestinationCreateWithURL(
            dest as CFURL,
            UTType.gif.identifier as CFString,
            scheduled.count,
            nil
        ) else {
            throw UgoiraError.gifEncodeFailed
        }
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        let gifMetadata = description.flatMap { ImageMetadataEmbedder.makeMutableMetadata(description: $0) }

        var addedCount = 0
        for item in scheduled {
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dest)
                throw CancellationError()
            }
            autoreleasepool {
                let fileURL: URL
                if let demoURL = DemoAssetBundle.fileURL(for: item.frame.path) {
                    fileURL = demoURL
                } else {
                    fileURL = URL(fileURLWithPath: item.frame.path)
                }
                guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    return
                }
                let frameProperties: [CFString: Any] = [
                    kCGImagePropertyGIFDictionary: [
                        kCGImagePropertyGIFUnclampedDelayTime: item.delaySeconds,
                        kCGImagePropertyGIFDelayTime: item.delaySeconds,
                    ],
                ]
                if addedCount == 0, let gifMetadata {
                    CGImageDestinationAddImageAndMetadata(destination, cgImage, gifMetadata, frameProperties as CFDictionary)
                } else {
                    CGImageDestinationAddImage(destination, cgImage, frameProperties as CFDictionary)
                }
                addedCount += 1
            }
        }
        guard addedCount > 0, CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: dest)
            throw UgoiraError.gifEncodeFailed
        }
        return dest
    }

    public func renderGIFFile(illustId: Int, description: String? = nil) async throws -> URL {
        let frames = try await loadFrames(illustId: illustId)
        let encodeTask = Task.detached(priority: .userInitiated) {
            try Self.encodeGIF(frames: frames, description: description)
        }
        return try await withTaskCancellationHandler {
            try await encodeTask.value
        } onCancel: {
            encodeTask.cancel()
        }
    }

    public func exportGIFToPhotos(
        illustId: Int,
        albumName: String = "PixAP",
        description: String? = nil
    ) async throws -> URL {
        let gifURL = try await renderGIFFile(illustId: illustId, description: description)
        defer {
            try? FileManager.default.removeItem(at: gifURL)
        }
        if !settings.isDemoMode {
            try await PhotosAlbumSaver.saveFileURL(gifURL, albumName: albumName)
        }
        return gifURL
    }
}
