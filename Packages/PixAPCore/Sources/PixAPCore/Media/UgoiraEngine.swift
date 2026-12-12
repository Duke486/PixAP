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
                try outputData.write(to: destURL, options: .atomic)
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
    private let locations: StorageLocations
    private let settings: AppSettingsStore
    private let api: PixivAPIClient
    private let network: PixivNetworkEngine
    private let imagePipeline: PixAPImagePipeline?
    private var inFlight: [Int: Task<[UgoiraFrameAsset], Error>] = [:]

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

    public func loadFrames(illustId: Int) async throws -> [UgoiraFrameAsset] {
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

        let workDir = locations.ugoiraCacheDirectory.appendingPathComponent(String(illustId), isDirectory: true)
        let manifestURL = workDir.appendingPathComponent("frames.json")
        if let data = try? Data(contentsOf: manifestURL),
           let cached = try? JSONDecoder().decode([UgoiraFrameAsset].self, from: data),
           !cached.isEmpty,
           cached.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) {
            let touchPath = manifestURL.path
            Task.detached(priority: .utility) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: touchPath)
            }
            return cached
        }

        if let existing = inFlight[illustId] {
            return try await existing.value
        }

        let api = self.api
        let network = self.network
        let task: Task<[UgoiraFrameAsset], Error> = Task.detached(priority: .userInitiated) {
            let meta = try await api.getUgoiraMetadata(illustId: illustId)
            guard let zipURL = URL(string: meta.zipUrls.medium) else {
                throw PixAPTransportError.invalidURL(meta.zipUrls.medium)
            }
            let (req, policy) = await network.prepareImageRequest(for: zipURL, timeout: 60)
            let resp = try await network.send(req, policy: policy)
            guard (200..<300).contains(resp.statusCode), !resp.data.isEmpty else {
                throw PixAPTransportError.httpStatus(resp.statusCode, resp.data)
            }
            let files = try PureSwiftZipExtractor.extract(zipData: resp.data, to: workDir)
            let frames: [UgoiraFrameAsset] = meta.frames.compactMap { frame in
                guard let url = files[frame.file] else { return nil }
                return UgoiraFrameAsset(path: url.path, delayMs: max(16, frame.delay))
            }
            guard !frames.isEmpty else { throw UgoiraError.emptyFrames }
            if let encoded = try? JSONEncoder().encode(frames) {
                try? encoded.write(to: manifestURL, options: .atomic)
            }
            return frames
        }

        inFlight[illustId] = task
        do {
            let result = try await task.value
            inFlight.removeValue(forKey: illustId)
            return result
        } catch {
            inFlight.removeValue(forKey: illustId)
            throw error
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
    public static func encodeGIF(frames: [UgoiraFrameAsset], outputURL: URL? = nil) throws -> URL {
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

        var addedCount = 0
        for item in scheduled {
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
                CGImageDestinationAddImage(destination, cgImage, frameProperties as CFDictionary)
                addedCount += 1
            }
        }
        guard addedCount > 0, CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: dest)
            throw UgoiraError.gifEncodeFailed
        }
        return dest
    }

    public func renderGIFFile(illustId: Int) async throws -> URL {
        let frames = try await loadFrames(illustId: illustId)
        return try await Task.detached(priority: .userInitiated) {
            try Self.encodeGIF(frames: frames)
        }.value
    }

    public func exportGIFToPhotos(illustId: Int, albumName: String = "PixAP") async throws -> URL {
        let gifURL = try await renderGIFFile(illustId: illustId)
        defer {
            try? FileManager.default.removeItem(at: gifURL)
        }
        if !settings.isDemoMode {
            try await PhotosAlbumSaver.saveFileURL(gifURL, albumName: albumName)
        }
        return gifURL
    }
}
