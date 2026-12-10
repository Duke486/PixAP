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
        let muteSnapshot = muteStore.snapshot()
        let banAI = settings.banAIIllust
        let widgetPolicy = settings.widgetNsfwPolicy
        let spoilerRule = settings.spoilerFilterRule
        let aiRule = settings.aiFilterRule

        let filtered = illusts.filter { ill in
            guard !ill.imageUrls.medium.isEmpty else { return false }
            guard Self.allowsIllust(
                ill,
                widgetPolicy: widgetPolicy,
                spoilerRule: spoilerRule,
                aiRule: aiRule,
                banAI: banAI
            ) else {
                return false
            }
            let muted = muteSnapshot.isMuted(
                illustId: ill.id,
                userId: ill.user.id,
                tags: ill.tags.map { ($0.name, $0.translatedName) },
                isAI: ill.isAI,
                banAIEnabled: banAI
            )
            return !muted
        }

        guard !filtered.isEmpty else {
            // Clear stale/sensitive records for this source so previously published NSFW items never linger.
            try? glanceStore.replaceSource(type: sourceType, entries: [])
            reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
            return
        }

        let candidates = Array(filtered.prefix(40))
        let sample = Array(candidates.shuffled().prefix(6))
        let pipeline = self.imagePipeline

        // Concurrently fetch & compress up to 6 thumbnails BEFORE touching SQLite so widgets never see an empty-thumbnail window.
        let thumbnails: [Int: Data] = await withTaskGroup(of: (Int, Data?).self) { group in
            for ill in sample {
                let illustId = ill.id
                let url = ill.imageUrls.large.isEmpty ? ill.imageUrls.medium : ill.imageUrls.large
                group.addTask(priority: .utility) {
                    guard let fileURL = try? await pipeline.fetchImageFileURL(for: url) else {
                        return (illustId, nil)
                    }
                    let jpeg = Self.makeThumbnailJPEG(at: fileURL, maxPixelSize: 1024, quality: 0.82)
                    return (illustId, jpeg)
                }
            }
            var map: [Int: Data] = [:]
            for await (illustId, jpeg) in group {
                if let jpeg {
                    map[illustId] = jpeg
                }
            }
            return map
        }

        let nowMicros = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let records = candidates.map { ill in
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
                thumbnail: thumbnails[ill.id]
            )
        }

        // Single atomic transaction write with thumbnails already attached.
        try? glanceStore.replaceSource(type: sourceType, entries: records)
        reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
    }

    public func setRecommendType(_ type: String) {
        settings.widgetIllustType = type
        reloadWidgetTimelines(selectedSourceType: type)
    }

    /// Evaluates whether an artwork may appear on the Home Screen widget under the dedicated
    /// `WidgetNsfwPolicy` (from Shield settings) while still respecting spoiler / AI hide rules.
    // 用户决策：桌面小组件 R-18 / R-18G 由屏蔽页「桌面小组件」三档策略独立控制（永不显示 NSFW / 允许 R-18 / 允许 R-18 怪诞）。
    public static func allowsIllust(
        _ ill: PixivIllust,
        widgetPolicy: WidgetNsfwPolicy,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        banAI: Bool
    ) -> Bool {
        switch widgetPolicy {
        case .never:
            if ill.isNsfw { return false }
        case .allowR18:
            if ill.isR18G { return false }
        case .allowR18G:
            break
        }
        if ill.isSpoiler && spoilerRule != .show && spoilerRule != .only {
            return false
        }
        if ill.isAI && (banAI || (aiRule != .show && aiRule != .only)) {
            return false
        }
        return true
    }

    /// Purges cached widget artworks immediately when the user tightens `widgetNsfwPolicy`
    /// so disallowed NSFW items vanish from the Home Screen without waiting for the next feed load.
    public func handleNsfwPolicyChanged(from oldPolicy: WidgetNsfwPolicy, to newPolicy: WidgetNsfwPolicy) {
        guard !settings.isDemoMode else { return }
        let tightened = (oldPolicy == .allowR18G && newPolicy != .allowR18G)
            || (oldPolicy == .allowR18 && newPolicy == .never)
        if tightened {
            try? glanceStore.deleteAll()
        }
        reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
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
