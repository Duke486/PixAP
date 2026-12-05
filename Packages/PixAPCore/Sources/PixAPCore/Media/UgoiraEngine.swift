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

/// Zero-dependency pure-Swift ZIP extractor using system `zlib` (supports STORED=0 & DEFLATE=8).
public enum PureSwiftZipExtractor {
    public static func extract(zipData: Data, to directory: URL) throws -> [String: URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        // Find End of Central Directory (EOCD signature 0x06054b50) scanning backwards
        let bytes = [UInt8](zipData)
        guard bytes.count >= 22 else { throw UgoiraError.invalidZip("File too small") }
        let minStart = max(0, bytes.count - 65_557)
        var eocdOffset: Int?
        var i = bytes.count - 22
        while i >= minStart {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else {
            throw UgoiraError.invalidZip("Missing EOCD signature")
        }

        let entryCount = Int(readLE16(bytes, eocd + 10))
        let cdOffset = Int(readLE32(bytes, eocd + 16))
        var cursor = cdOffset
        var extracted: [String: URL] = [:]

        for _ in 0..<entryCount {
            guard cursor + 46 <= bytes.count,
                  bytes[cursor] == 0x50 && bytes[cursor + 1] == 0x4B && bytes[cursor + 2] == 0x01 && bytes[cursor + 3] == 0x02 else {
                throw UgoiraError.invalidZip("Invalid central directory header")
            }
            let method = readLE16(bytes, cursor + 10)
            let compSize = Int(readLE32(bytes, cursor + 20))
            let uncompSize = Int(readLE32(bytes, cursor + 24))
            let nameLen = Int(readLE16(bytes, cursor + 28))
            let extraLen = Int(readLE16(bytes, cursor + 30))
            let commentLen = Int(readLE16(bytes, cursor + 32))
            let localHeaderOffset = Int(readLE32(bytes, cursor + 42))

            guard cursor + 46 + nameLen <= bytes.count else { break }
            let rawName = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLen)], as: UTF8.self)
            cursor += 46 + nameLen + extraLen + commentLen

            // Reject path traversal & directories
            let safeName = URL(fileURLWithPath: rawName).lastPathComponent
            if rawName.hasSuffix("/") || safeName.isEmpty || safeName == "." || safeName == ".." {
                continue
            }

            // Read Local File Header to locate actual compressed payload
            guard localHeaderOffset + 30 <= bytes.count,
                  bytes[localHeaderOffset] == 0x50 && bytes[localHeaderOffset + 1] == 0x4B &&
                  bytes[localHeaderOffset + 2] == 0x03 && bytes[localHeaderOffset + 3] == 0x04 else {
                continue
            }
            let localNameLen = Int(readLE16(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readLE16(bytes, localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= bytes.count else { continue }

            let payloadSlice = Data(bytes[dataStart..<dataEnd])
            let outputData: Data
            switch method {
            case 0: // STORED
                outputData = payloadSlice
            case 8: // DEFLATE (raw deflate, windowBits = -15)
                outputData = try rawInflate(payloadSlice, expectedSize: uncompSize)
            default:
                continue
            }

            let destURL = directory.appendingPathComponent(safeName)
            try outputData.write(to: destURL, options: .atomic)
            extracted[safeName] = destURL
        }
        return extracted
    }

    private static func readLE16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readLE32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func rawInflate(_ input: Data, expectedSize: Int) throws -> Data {
        var stream = z_stream()
        var status = inflateInit2_(&stream, -15, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw UgoiraError.invalidZip("inflateInit2 failed") }
        defer { inflateEnd(&stream) }

        var out = Data()
        out.reserveCapacity(max(expectedSize, input.count * 2))
        let chunkSize = 32_768
        var chunk = Data(count: chunkSize)

        try input.withUnsafeBytes { rawIn in
            guard let base = rawIn.bindMemory(to: Bytef.self).baseAddress else { return }
            stream.next_in = UnsafeMutablePointer<Bytef>(mutating: base)
            stream.avail_in = uInt(input.count)
            repeat {
                let produced: Int = chunk.withUnsafeMutableBytes { rawOut in
                    guard let outPtr = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = outPtr
                    stream.avail_out = uInt(chunkSize)
                    status = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 { out.append(chunk.prefix(produced)) }
                if status != Z_OK && status != Z_STREAM_END {
                    throw UgoiraError.invalidZip("inflate failed (\(status))")
                }
            } while status != Z_STREAM_END && stream.avail_out == 0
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
            return cached
        }

        if let existing = inFlight[illustId] {
            return try await existing.value
        }

        let task = Task<[UgoiraFrameAsset], Error> {
            let meta = try await self.api.getUgoiraMetadata(illustId: illustId)
            guard let zipURL = URL(string: meta.zipUrls.medium) else {
                throw PixAPTransportError.invalidURL(meta.zipUrls.medium)
            }
            let (req, policy) = await self.network.prepareImageRequest(for: zipURL, timeout: 60)
            let resp = try await self.network.send(req, policy: policy)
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

    /// Encodes a variable-delay animated GIF from `frames` to a temporary `.gif` URL.
    public static func encodeGIF(frames: [UgoiraFrameAsset], outputURL: URL? = nil) throws -> URL {
        guard !frames.isEmpty else { throw UgoiraError.emptyFrames }
        let dest = outputURL ?? FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).gif")
        guard let destination = CGImageDestinationCreateWithURL(
            dest as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw UgoiraError.gifEncodeFailed
        }
        let fileProperties: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0],
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)

        var addedCount = 0
        for frame in frames {
            let fileURL: URL
            if let demoURL = DemoAssetBundle.fileURL(for: frame.path) {
                fileURL = demoURL
            } else {
                fileURL = URL(fileURLWithPath: frame.path)
            }
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                continue
            }
            let delaySeconds = max(0.02, Double(frame.delayMs) / 1000.0)
            let frameProperties: [CFString: Any] = [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFUnclampedDelayTime: delaySeconds,
                    kCGImagePropertyGIFDelayTime: delaySeconds,
                ],
            ]
            CGImageDestinationAddImage(destination, cgImage, frameProperties as CFDictionary)
            addedCount += 1
        }
        guard addedCount > 0, CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: dest)
            throw UgoiraError.gifEncodeFailed
        }
        return dest
    }

    public func renderGIFFile(illustId: Int) async throws -> URL {
        let frames = try await loadFrames(illustId: illustId)
        return try Self.encodeGIF(frames: frames)
    }

    public func exportGIFToPhotos(illustId: Int, albumName: String = "pxez") async throws -> URL {
        let gifURL = try await renderGIFFile(illustId: illustId)
        if !settings.isDemoMode {
            try await PhotosAlbumSaver.saveFileURL(gifURL, albumName: albumName)
        }
        return gifURL
    }
}
