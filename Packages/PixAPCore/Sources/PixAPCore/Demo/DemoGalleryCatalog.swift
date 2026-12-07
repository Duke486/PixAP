import Foundation

/// Metadata for a single remote-hosted harmless anime illustration or artist avatar
/// stored in the repository's `assets/demo-gallery/` directory (outside the app bundle
/// so the IPA stays lightweight while DemoMode displays rich Pixiv-style anime art).
public struct DemoGalleryItem: Sendable, Equatable, Hashable {
    public let file: String
    public let width: Int
    public let height: Int
    public let title: String
    public let tags: [String]
    public let fallbackIndex: Int
    public let isAvatar: Bool

    public init(
        file: String,
        width: Int,
        height: Int,
        title: String,
        tags: [String],
        fallbackIndex: Int,
        isAvatar: Bool = false
    ) {
        self.file = file
        self.width = width
        self.height = height
        self.title = title
        self.tags = tags
        self.fallbackIndex = fallbackIndex
        self.isAvatar = isAvatar
    }

    public var primaryURLString: String {
        DemoGalleryCatalog.rawBaseURL + file
    }

    public var fallbackCDNURLString: String {
        DemoGalleryCatalog.jsDelivrBaseURL + file
    }

    /// Ordered download channels: GitHub Raw primary, jsDelivr CDN automatic fallback.
    public var candidateURLs: [URL] {
        [primaryURLString, fallbackCDNURLString].compactMap(URL.init(string:))
    }
}

/// Curated catalog of 20 diverse-aspect-ratio Pixiv-style anime illustrations and 6 artist avatars
/// hosted under `assets/demo-gallery/` in the `Duke486/PixAP` GitHub repository.
// 用户决策：演示模式图片存放于仓库独立目录 `assets/demo-gallery/`（不打包进 IPA），开启演示模式/冷启动时按随机序列洗牌循环拉取；优先 GitHub Raw 并自动降级 jsDelivr CDN，本地独立缓存 7 天（清理缓存可清空），断网时回退内置轻量占位图。
public enum DemoGalleryCatalog {
    public static let rawBaseURL = "https://raw.githubusercontent.com/Duke486/PixAP/main/assets/demo-gallery/"
    public static let jsDelivrBaseURL = "https://cdn.jsdelivr.net/gh/Duke486/PixAP@main/assets/demo-gallery/"

    /// 7-day dedicated disk cache TTL for remote demo gallery assets.
    public static let cacheTTL: TimeInterval = 7 * 24 * 60 * 60

    public static let artworks: [DemoGalleryItem] = [
        DemoGalleryItem(file: "art-01.jpg", width: 848, height: 1264, title: "青空のバルコニー", tags: ["初音ミク", "青空", "VOCALOID"], fallbackIndex: 0),
        DemoGalleryItem(file: "art-02.jpg", width: 896, height: 1200, title: "午後三時のティータイム", tags: ["オリジナル", "メイド", "女の子"], fallbackIndex: 1),
        DemoGalleryItem(file: "art-03.jpg", width: 1200, height: 896, title: "海辺の無人駅・17:30", tags: ["風景", "夕焼け", "海辺"], fallbackIndex: 2),
        DemoGalleryItem(file: "art-04.jpg", width: 1024, height: 1024, title: "Pop☆Miku!", tags: ["初音ミク", "VOCALOID", "ポップ"], fallbackIndex: 3),
        DemoGalleryItem(file: "art-05.jpg", width: 1200, height: 896, title: "SNOW MIKU 2026", tags: ["雪ミク", "初音ミク", "冬"], fallbackIndex: 4),
        DemoGalleryItem(file: "art-06.jpg", width: 896, height: 1200, title: "古い石門と魔導書", tags: ["ファンタジー", "エルフ", "水彩"], fallbackIndex: 5),
        DemoGalleryItem(file: "art-07.jpg", width: 848, height: 1264, title: "紅葉の石段", tags: ["巫女", "紅葉", "和風"], fallbackIndex: 6),
        DemoGalleryItem(file: "art-08.jpg", width: 1360, height: 759, title: "夏の歩道橋", tags: ["初音ミク", "VOCALOID", "夏"], fallbackIndex: 7),
        DemoGalleryItem(file: "art-09.jpg", width: 759, height: 1360, title: "無重力の桜", tags: ["オリジナル", "宇宙服", "桜"], fallbackIndex: 8),
        DemoGalleryItem(file: "art-10.jpg", width: 896, height: 1200, title: "窓辺のメロンソーダ", tags: ["オリジナル", "猫耳", "喫茶店"], fallbackIndex: 9),
        DemoGalleryItem(file: "art-11.jpg", width: 848, height: 1264, title: "古書店とラベンダー", tags: ["オリジナル", "女の子", "日常"], fallbackIndex: 10),
        DemoGalleryItem(file: "art-12.jpg", width: 1024, height: 1024, title: "Mint Street", tags: ["オリジナル", "テックウェア", "女の子"], fallbackIndex: 11),
        DemoGalleryItem(file: "art-13.jpg", width: 896, height: 1200, title: "雨上がりの紫陽花", tags: ["オリジナル", "浴衣", "紫陽花"], fallbackIndex: 12),
        DemoGalleryItem(file: "art-14.jpg", width: 1200, height: 896, title: "防波堤の夏", tags: ["オリジナル", "セーラー服", "海辺"], fallbackIndex: 13),
        DemoGalleryItem(file: "art-15.jpg", width: 759, height: 1360, title: "星を摘む見習い魔女", tags: ["オリジナル", "魔女", "星空"], fallbackIndex: 14),
        DemoGalleryItem(file: "art-16.jpg", width: 1024, height: 1024, title: "After School Mirror", tags: ["オリジナル", "日常", "女の子"], fallbackIndex: 15),
        DemoGalleryItem(file: "art-17.jpg", width: 896, height: 1200, title: "蛍と鉄塔の夜", tags: ["風景", "星空", "蛍"], fallbackIndex: 16),
        DemoGalleryItem(file: "art-18.jpg", width: 848, height: 1264, title: "夕焼けと星海のグラス", tags: ["オリジナル", "夕焼け", "星空"], fallbackIndex: 17),
        DemoGalleryItem(file: "art-19.jpg", width: 1360, height: 759, title: "雨上がりの海辺坂", tags: ["風景", "夕焼け", "海辺"], fallbackIndex: 18),
        DemoGalleryItem(file: "art-20.jpg", width: 1024, height: 1024, title: "夏雲と水鏡", tags: ["風景", "入道雲", "夏休み"], fallbackIndex: 19),
    ]

    public static let avatars: [DemoGalleryItem] = [
        DemoGalleryItem(file: "avatar-01.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 32, isAvatar: true),
        DemoGalleryItem(file: "avatar-02.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 33, isAvatar: true),
        DemoGalleryItem(file: "avatar-03.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 34, isAvatar: true),
        DemoGalleryItem(file: "avatar-04.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 35, isAvatar: true),
        DemoGalleryItem(file: "avatar-05.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 32, isAvatar: true),
        DemoGalleryItem(file: "avatar-06.jpg", width: 512, height: 512, title: "", tags: [], fallbackIndex: 33, isAvatar: true),
    ]

    public static let itemsByFilename: [String: DemoGalleryItem] = {
        var map: [String: DemoGalleryItem] = [:]
        for item in artworks + avatars {
            map[item.file] = item
        }
        return map
    }()

    /// Resolves a remote DemoGallery URL (either GitHub Raw or jsDelivr CDN) back to its catalog item.
    public static func item(forRemoteURL reference: String) -> DemoGalleryItem? {
        if reference.hasPrefix(rawBaseURL) {
            let file = String(reference.dropFirst(rawBaseURL.count))
            return itemsByFilename[file]
        }
        if reference.hasPrefix(jsDelivrBaseURL) {
            let file = String(reference.dropFirst(jsDelivrBaseURL.count))
            return itemsByFilename[file]
        }
        return nil
    }

    /// Resolves a remote DemoGallery URL to its bundled lightweight offline placeholder PNG.
    public static func fallbackBundledURL(for reference: String) -> URL? {
        guard let item = item(forRemoteURL: reference) else { return nil }
        return DemoAssetBundle.urlForIndex(item.fallbackIndex)
    }

    /// Lightweight magic-byte check so captive portals or CDN HTML error pages are never cached as images.
    public static func isLikelyValidImageData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let b = [UInt8](data.prefix(12))
        // JPEG: FF D8 FF
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return true }
        // PNG: 89 50 4E 47 0D 0A 1A 0A
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return true }
        // GIF: GIF8
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38 { return true }
        // WebP: RIFF....WEBP
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 &&
            b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50 {
            return true
        }
        return false
    }
}
