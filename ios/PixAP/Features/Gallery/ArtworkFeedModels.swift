import PixAPCore
import UIKit

struct ArtworkCardItem: Codable, Hashable, Sendable {
    let id: Int
    let title: String
    let authorName: String
    let authorId: Int
    let imagePath: String?
    let imageUrl: String?
    let width: Int
    let height: Int
    let pageCount: Int
    let isBookmarked: Bool
    let isAI: Bool
    let isUgoira: Bool
    let isMuted: Bool
    /// Whether the artwork is NSFW. Optional so older payloads keep decoding.
    let isNsfw: Bool?
    let tags: [String]
    /// Pre-evaluated 4-dimension filter display mode (`"show"`, `"mask"`, `"replace"`).
    /// Optional so cached payloads from older builds keep decoding cleanly.
    let maskMode: String?
    let totalBookmarks: Int?

    init(
        id: Int,
        title: String,
        authorName: String,
        authorId: Int,
        imagePath: String?,
        imageUrl: String?,
        width: Int,
        height: Int,
        pageCount: Int,
        isBookmarked: Bool,
        isAI: Bool,
        isUgoira: Bool,
        isMuted: Bool,
        isNsfw: Bool?,
        tags: [String],
        maskMode: String? = nil,
        totalBookmarks: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.authorName = authorName
        self.authorId = authorId
        self.imagePath = imagePath
        self.imageUrl = imageUrl
        self.width = width
        self.height = height
        self.pageCount = pageCount
        self.isBookmarked = isBookmarked
        self.isAI = isAI
        self.isUgoira = isUgoira
        self.isMuted = isMuted
        self.isNsfw = isNsfw
        self.tags = tags
        self.maskMode = maskMode
        self.totalBookmarks = totalBookmarks
    }

    var nsfw: Bool { isNsfw ?? false }

    /// Resolves effective overlay mode (`"show"`, `"mask"`, `"replace"`) combining the
    /// 4-dimension content filter (R-18, R-18G, Spoiler, AI) with legacy `nsfwMode` fallback.
    func effectiveOverlayMode(fallbackNsfwMode: String) -> String {
        if let maskMode, !maskMode.isEmpty {
            return maskMode
        }
        return nsfw ? fallbackNsfwMode : "show"
    }
}

struct SpotlightItem: Codable, Hashable, Sendable {
    let id: Int
    let title: String
    let pureTitle: String?
    let publishDate: String?
    let category: String?
    let subcategoryLabel: String?
    let thumbnailPath: String?
    let thumbnailUrl: String?
    let articleUrl: String

    init(
        id: Int,
        title: String,
        pureTitle: String? = nil,
        publishDate: String? = nil,
        category: String? = nil,
        subcategoryLabel: String? = nil,
        thumbnailPath: String?,
        thumbnailUrl: String?,
        articleUrl: String
    ) {
        self.id = id
        self.title = title
        self.pureTitle = pureTitle
        self.publishDate = publishDate
        self.category = category
        self.subcategoryLabel = subcategoryLabel
        self.thumbnailPath = thumbnailPath
        self.thumbnailUrl = thumbnailUrl
        self.articleUrl = articleUrl
    }

    /// Parses Pixivision's raw `title` + `pureTitle` into a clean `(headline, subtitle)`
    /// pair with all connecting dashes (`-`, `—`, `–`, `―`, `〜`, `~`, `|`) and
    /// surrounding spaces stripped.
    ///
    /// Example:
    /// - `title`: `"小心大灰狼！ - 小红帽插画特辑 -"`
    /// - `pureTitle`: `"小红帽插画特辑"`
    /// → `headline = "小心大灰狼！"`, `subtitle = "小红帽插画特辑"`
    var parsedTitles: (headline: String, subtitle: String?) {
        let connectorSet = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "-—–―~〜|｜·•:：")
        )
        func clean(_ raw: String) -> String {
            raw.trimmingCharacters(in: connectorSet)
        }

        let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPure = (pureTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPure = clean(rawPure)

        if !cleanPure.isEmpty, !rawTitle.isEmpty, rawTitle != rawPure {
            if let range = rawTitle.range(of: cleanPure) {
                let prefix = clean(String(rawTitle[..<range.lowerBound]))
                let suffix = clean(String(rawTitle[range.upperBound...]))
                if !prefix.isEmpty {
                    return (prefix, cleanPure)
                } else if !suffix.isEmpty {
                    return (cleanPure, suffix)
                }
            }
        }

        // Fallback: split on ` - ` or ` — ` or ` – `
        let separators = [" - ", " — ", " – ", " ― ", "- "]
        for sep in separators where rawTitle.contains(sep) {
            let parts = rawTitle
                .components(separatedBy: sep)
                .map { clean($0) }
                .filter { !$0.isEmpty }
            if parts.count >= 2 {
                return (parts[0], parts[1])
            } else if let first = parts.first {
                return (first, nil)
            }
        }

        let single = clean(rawTitle.isEmpty ? rawPure : rawTitle)
        return (single.isEmpty ? "Pixivision #\(id)" : single, nil)
    }
}

struct RecommendedUserItem: Codable, Hashable, Sendable {
    let id: Int
    let name: String
    let avatarPath: String?
    let avatarUrl: String?
}

struct TrendTagItem: Codable, Hashable, Sendable {
    let tag: String
    let translatedName: String?
    let imagePath: String?
    let imageUrl: String?
}

struct FeedDisplayConfig: Codable, Hashable, Sendable {
    let columns: Int
    let pureImageMode: Bool
    let showAIBadge: Bool
    /// NSFW display mode: `"show"`, `"mask"` or `"replace"`. Optional so
    /// cached payloads from older builds keep decoding.
    let nsfwMode: String?

    init(columns: Int, pureImageMode: Bool, showAIBadge: Bool, nsfwMode: String? = nil) {
        self.columns = columns
        self.pureImageMode = pureImageMode
        self.showAIBadge = showAIBadge
        self.nsfwMode = nsfwMode
    }

    var effectiveNsfwMode: String { nsfwMode ?? "mask" }
}

/// Lightweight local JSON disk cache for native feed tabs (`HomeFeedViewController`,
/// `RankingViewController`, `SearchViewController`) so launching the app or switching
/// tabs hydrates frame 0 synchronously in <2ms (zero 1–2s white/blank screen) and
/// smoothly crossfades when fresh network data arrives!
enum NativeFeedDiskCache {
    private static func currentModePrefix() -> String {
        PixAPRuntime.shared.isDemoMode ? "demo" : "live"
    }

    private static func cacheURL(for slot: String) -> URL? {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let filename = "pixez_native_feed_v2_\(currentModePrefix())_\(slot).json"
        return dir.appendingPathComponent(filename, isDirectory: false)
    }

    static func save<T: Encodable>(_ value: T, slot: String) {
        guard let url = cacheURL(for: slot),
              let data = try? JSONEncoder().encode(value) else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            try? data.write(to: url, options: [.atomic])
        }
    }

    static func load<T: Decodable>(_ type: T.Type, slot: String) -> T? {
        guard let url = cacheURL(for: slot),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(type, from: data)
    }
}

extension UIImageView {
    /// Applies a loaded artwork image with a reliable GPU opacity fade-in (`0.22s`)
    /// when transitioning from empty, or a smooth cross-dissolve when upgrading
    /// from a lower-resolution preview.
    func setArtworkImage(_ newImage: UIImage?, animated: Bool, duration: TimeInterval = 0.22) {
        guard let newImage else {
            self.image = nil
            self.alpha = 1
            return
        }
        guard animated && !UIAccessibility.isReduceMotionEnabled else {
            self.image = newImage
            self.alpha = 1
            return
        }
        if self.image == nil || self.alpha < 0.05 {
            self.alpha = 0
            self.image = newImage
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.alpha = 1
            }
        } else if self.image !== newImage {
            if self.window != nil && self.bounds.width > 1 && self.bounds.height > 1 {
                // Lightweight CoreAnimation fade executed in the render server so upgrading
                // an image mid-scroll never forces a synchronous main-thread UIView snapshot.
                let fade = CATransition()
                fade.type = .fade
                fade.duration = duration
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.isRemovedOnCompletion = true
                self.layer.add(fade, forKey: "pixez.artworkCrossfade")
                self.image = newImage
                self.alpha = 1
            } else {
                self.image = newImage
                self.alpha = 1
            }
        }
    }
}
