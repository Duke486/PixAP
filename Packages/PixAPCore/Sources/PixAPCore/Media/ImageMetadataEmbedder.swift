import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// 用户决策：保存图片时可选写入系统相册作品信息，采用自然语言 Tag 多选勾选与拖动排序，
// 默认勾选：标题、译文标题（如果可用）、插画ID、Part；默认不勾选：画师ID、作品链接。
public enum ImageMetadataField: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case title = "title"
    case translatedTitle = "translated_title"
    case illustId = "illust_id"
    case part = "part"
    case userId = "user_id"
    case artworkUrl = "artwork_url"

    public var id: String { rawValue }

    public static let defaultOrder: [ImageMetadataField] = [
        .title,
        .translatedTitle,
        .illustId,
        .part,
        .userId,
        .artworkUrl,
    ]

    public static let defaultEnabled: [ImageMetadataField] = [
        .title,
        .translatedTitle,
        .illustId,
        .part,
    ]

    /// Normalizes a persisted raw-value order so it always contains every known case exactly once.
    public static func normalizedOrder(from rawValues: [String]?) -> [ImageMetadataField] {
        var seen = Set<ImageMetadataField>()
        var result: [ImageMetadataField] = []
        if let rawValues {
            for raw in rawValues {
                if let field = ImageMetadataField(rawValue: raw), seen.insert(field).inserted {
                    result.append(field)
                }
            }
        }
        for field in defaultOrder where seen.insert(field).inserted {
            result.append(field)
        }
        return result
    }
}

public struct ImageMetadataContext: Equatable, Sendable {
    public let title: String
    public let translatedTitle: String?
    public let illustId: Int
    public let userId: Int
    public let part: Int

    public init(
        title: String,
        translatedTitle: String? = nil,
        illustId: Int,
        userId: Int,
        part: Int
    ) {
        self.title = title
        self.translatedTitle = translatedTitle
        self.illustId = illustId
        self.userId = userId
        self.part = max(0, part)
    }
}

/// Lossless ImageIO metadata embedder for writing artwork information into the system Photos
/// "Caption / Description" field without recompressing JPEG/PNG pixel streams.
public enum ImageMetadataEmbedder {
    /// Extracts the zero-based Pixiv page index (`_p0`, `_p1`, ...) from a download URL or filename.
    public static func extractPartIndex(fromURL urlString: String, fileName: String) -> Int {
        for candidate in [urlString, fileName] where !candidate.isEmpty {
            if let match = candidate.range(of: #"_p(\d+)"#, options: .regularExpression) {
                let token = candidate[match].dropFirst(2)
                if let value = Int(token), value >= 0 {
                    return value
                }
            }
        }
        return 0
    }

    /// Renders a clean multi-line description string following the user's ordered enabled fields.
    public static func renderDescription(
        orderedEnabledFields: [ImageMetadataField],
        context: ImageMetadataContext
    ) -> String? {
        guard !orderedEnabledFields.isEmpty else { return nil }
        let trimmedTitle = context.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTranslated = context.translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines)

        var lines: [String] = []
        lines.reserveCapacity(orderedEnabledFields.count)

        for field in orderedEnabledFields {
            switch field {
            case .title:
                if !trimmedTitle.isEmpty {
                    lines.append(trimmedTitle)
                }
            case .translatedTitle:
                if let translated = trimmedTranslated,
                   !translated.isEmpty,
                   translated.caseInsensitiveCompare(trimmedTitle) != .orderedSame {
                    lines.append(translated)
                }
            case .illustId:
                if context.illustId > 0 {
                    lines.append("PID: \(context.illustId)")
                }
            case .part:
                lines.append("Part: \(context.part)")
            case .userId:
                if context.userId > 0 {
                    lines.append("UID: \(context.userId)")
                }
            case .artworkUrl:
                if context.illustId > 0 {
                    lines.append("https://www.pixiv.net/artworks/\(context.illustId)")
                }
            }
        }

        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? nil : joined
    }

    /// Losslessly embeds `description` into JPEG/PNG image bytes so Apple Photos indexes and displays
    /// it in the native Caption/Description field. Falls back safely to `imageData` on unsupported
    /// containers or any ImageIO failure so saving never breaks.
    public static func embedDescription(_ description: String, into imageData: Data) -> Data {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !imageData.isEmpty else { return imageData }
        #if canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let uti = CGImageSourceGetType(source) else {
            return imageData
        }
        let imageCount = CGImageSourceGetCount(source)
        guard imageCount == 1 else {
            // Animated images (GIF/APNG) are handled at encode time so frame timings stay intact.
            return imageData
        }

        // Primary path: lossless container copy via `CGImageMetadata` (zero pixel decode / zero JPEG recompression).
        // ImageIO maps `dc:description` and `tiff:ImageDescription` to XMP, IPTC CaptionAbstract, and TIFF ImageDescription.
        if let copied = copyImageSourceWithMetadata(source: source, uti: uti, description: trimmed) {
            return copied
        }

        // Fallback for PNG containers where `CGImageDestinationCopyImageSource` may decline rewriting chunks:
        // lossless PNG repack preserving full pixel fidelity.
        let isPNG = (uti as String) == UTType.png.identifier
        if isPNG, let repacked = repackSingleFramePNG(source: source, uti: uti, description: trimmed) {
            return repacked
        }

        return imageData
        #else
        return imageData
        #endif
    }

    #if canImport(ImageIO)
    public static func makeMetadataProperties(description: String, uti: String? = nil) -> [CFString: Any] {
        var props: [CFString: Any] = [
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFImageDescription: description,
            ],
            kCGImagePropertyIPTCDictionary: [
                kCGImagePropertyIPTCCaptionAbstract: description,
            ],
        ]
        if uti == UTType.png.identifier {
            props[kCGImagePropertyPNGDictionary] = [
                kCGImagePropertyPNGDescription: description,
            ]
        }
        return props
    }

    public static func makeMutableMetadata(description: String) -> CGMutableImageMetadata? {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let mutable = CGImageMetadataCreateMutable()
        return populateDescription(into: mutable, description: trimmed) ? mutable : nil
    }

    private static func populateDescription(into mutable: CGMutableImageMetadata, description: String) -> Bool {
        CGImageMetadataRegisterNamespaceForPrefix(
            mutable,
            kCGImageMetadataNamespaceDublinCore,
            kCGImageMetadataPrefixDublinCore,
            nil
        )
        CGImageMetadataRegisterNamespaceForPrefix(
            mutable,
            kCGImageMetadataNamespaceTIFF,
            kCGImageMetadataPrefixTIFF,
            nil
        )
        let dcOK = CGImageMetadataSetValueWithPath(mutable, nil, "dc:description" as CFString, description as CFString)
        let tiffOK = CGImageMetadataSetValueWithPath(mutable, nil, "tiff:ImageDescription" as CFString, description as CFString)
        return dcOK || tiffOK
    }

    private static func buildMutableMetadata(from source: CGImageSource, description: String) -> CGMutableImageMetadata? {
        let mutable: CGMutableImageMetadata
        if let existing = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let copy = CGImageMetadataCreateMutableCopy(existing) {
            mutable = copy
        } else {
            mutable = CGImageMetadataCreateMutable()
        }
        return populateDescription(into: mutable, description: description) ? mutable : nil
    }

    private static func copyImageSourceWithMetadata(
        source: CGImageSource,
        uti: CFString,
        description: String
    ) -> Data? {
        guard let metadata = buildMutableMetadata(from: source, description: description) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, uti, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: true,
        ]
        var copyError: Unmanaged<CFError>?
        let ok = CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &copyError)
        copyError?.release()
        guard ok, output.length > 0 else {
            return nil
        }
        return output as Data
    }

    private static func repackSingleFramePNG(
        source: CGImageSource,
        uti: CFString,
        description: String
    ) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, uti, 1, nil) else {
            return nil
        }
        let metadata = makeMetadataProperties(description: description, uti: uti as String)
        var merged = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        for (dictKey, dictValue) in metadata {
            if let incoming = dictValue as? [CFString: Any],
               var existing = merged[dictKey] as? [CFString: Any] {
                for (k, v) in incoming { existing[k] = v }
                merged[dictKey] = existing
            } else {
                merged[dictKey] = dictValue
            }
        }
        CGImageDestinationAddImageFromSource(destination, source, 0, merged as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length > 0 else {
            return nil
        }
        return output as Data
    }
    #endif
}
