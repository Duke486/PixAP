import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Pure Swift replacement for Dart `LightingStore._publishWidgetSource` + `AppWidgetPlugin`.
/// Writes filtered artworks & 1024px JPEG thumbnails into `<AppGroup>/DB/glanceillustpersist.db`
/// and triggers `WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")`.
public actor WidgetTimelinePublisher {
    private let glanceStore: GlanceIllustStore
    private let settings: AppSettingsStore
    private let muteStore: MuteStore
    private let imagePipeline: PixAPImagePipeline

    public init(
        glanceStore: GlanceIllustStore,
        settings: AppSettingsStore,
        muteStore: MuteStore,
        imagePipeline: PixAPImagePipeline
    ) {
        self.glanceStore = glanceStore
        self.settings = settings
        self.muteStore = muteStore
        self.imagePipeline = imagePipeline
    }

    public func publish(sourceType: String, illusts: [PixivIllust]) async {
        guard !settings.isDemoMode else { return }
        let allowNsfw = settings.nsfwDisplayMode == .show
        let banAI = settings.banAIIllust
        let filtered = illusts.filter { ill in
            if !allowNsfw && ill.isNsfw { return false }
            if ill.isHiddenByMute(store: muteStore, banAIEnabled: banAI) { return false }
            return !ill.imageUrls.medium.isEmpty
        }
        guard !filtered.isEmpty else { return }

        let nowMicros = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let records = filtered.prefix(40).map { ill in
            GlanceIllustRecord(
                illustId: ill.id,
                userId: ill.user.id,
                pictureUrl: ill.imageUrls.medium,
                type: sourceType,
                title: ill.title,
                largeUrl: ill.imageUrls.large,
                originalUrl: ill.originalImageURL(at: 0),
                userName: ill.user.name,
                time: nowMicros,
                thumbnail: nil
            )
        }
        try? glanceStore.replaceSource(type: sourceType, entries: records)

        // Generate 1024px JPEG thumbnails (q=0.82) for up to 6 shuffled works
        let sample = Array(filtered.shuffled().prefix(6))
        var thumbnails: [Int: Data] = [:]
        for ill in sample {
            let url = ill.imageUrls.large.isEmpty ? ill.imageUrls.medium : ill.imageUrls.large
            if let fileURL = try? await imagePipeline.fetchImageFileURL(for: url),
               let jpeg = Self.makeThumbnailJPEG(at: fileURL, maxPixelSize: 1024, quality: 0.82) {
                thumbnails[ill.id] = jpeg
            }
        }
        if !thumbnails.isEmpty {
            try? glanceStore.saveThumbnails(type: sourceType, time: nowMicros, thumbnails: thumbnails)
        }
        reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
    }

    public func setRecommendType(_ type: String) {
        settings.widgetIllustType = type
        reloadWidgetTimelines(selectedSourceType: type)
    }

    private func reloadWidgetTimelines(selectedSourceType: String) {
        guard !settings.isDemoMode else { return }
        settings.appGroupDefaults?.set(selectedSourceType, forKey: "widget_illust_type")
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")
        #endif
    }

    public static func makeThumbnailJPEG(at url: URL, maxPixelSize: Int, quality: Double) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
