import Foundation
import os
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
    /// Fine-grained artwork classification flags (default `false` so legacy disk
    /// snapshots and older call sites remain 100% compatible).
    let isManga: Bool
    let isR18G: Bool
    let isSpoiler: Bool
    /// Optional raw caption and followed state for AI junk filtering (omitted in legacy snapshots).
    let caption: String?
    let authorFollowed: Bool?

    enum CodingKeys: String, CodingKey {
        case id, title, authorName, authorId, imagePath, imageUrl, width, height, pageCount
        case isBookmarked, isAI, isUgoira, isMuted, isNsfw, tags, maskMode, totalBookmarks
        case isManga, isR18G, isSpoiler, caption, authorFollowed
    }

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
        totalBookmarks: Int? = nil,
        isManga: Bool = false,
        isR18G: Bool = false,
        isSpoiler: Bool = false,
        caption: String? = nil,
        authorFollowed: Bool? = nil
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
        self.isManga = isManga
        self.isR18G = isR18G
        self.isSpoiler = isSpoiler
        self.caption = caption
        self.authorFollowed = authorFollowed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try c.decode(Int.self, forKey: .id)
        let decodedTitle = try c.decode(String.self, forKey: .title)
        let decodedAuthorName = try c.decode(String.self, forKey: .authorName)
        let decodedAuthorId = try c.decode(Int.self, forKey: .authorId)
        let decodedImagePath = try c.decodeIfPresent(String.self, forKey: .imagePath)
        let decodedImageUrl = try c.decodeIfPresent(String.self, forKey: .imageUrl)
        let decodedWidth = try c.decode(Int.self, forKey: .width)
        let decodedHeight = try c.decode(Int.self, forKey: .height)
        let decodedPageCount = try c.decode(Int.self, forKey: .pageCount)
        let decodedIsBookmarked = try c.decode(Bool.self, forKey: .isBookmarked)
        let decodedIsAI = try c.decode(Bool.self, forKey: .isAI)
        let decodedIsUgoira = try c.decode(Bool.self, forKey: .isUgoira)
        let decodedIsMuted = try c.decode(Bool.self, forKey: .isMuted)
        let decodedIsNsfw = try c.decodeIfPresent(Bool.self, forKey: .isNsfw)
        let decodedTags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        let decodedMaskMode = try c.decodeIfPresent(String.self, forKey: .maskMode)
        let decodedTotalBookmarks = try c.decodeIfPresent(Int.self, forKey: .totalBookmarks)
        let decodedIsManga = try c.decodeIfPresent(Bool.self, forKey: .isManga) ?? false
        let decodedIsR18G = try c.decodeIfPresent(Bool.self, forKey: .isR18G) ?? false
        let decodedIsSpoiler = try c.decodeIfPresent(Bool.self, forKey: .isSpoiler) ?? false
        let decodedCaption = try c.decodeIfPresent(String.self, forKey: .caption)
        let decodedAuthorFollowed = try c.decodeIfPresent(Bool.self, forKey: .authorFollowed)

        self.id = decodedId
        self.title = decodedTitle
        self.authorName = decodedAuthorName
        self.authorId = decodedAuthorId
        self.imagePath = decodedImagePath
        self.imageUrl = decodedImageUrl
        self.width = decodedWidth
        self.height = decodedHeight
        self.pageCount = decodedPageCount
        self.isBookmarked = decodedIsBookmarked
        self.isAI = decodedIsAI
        self.isUgoira = decodedIsUgoira
        self.isMuted = decodedIsMuted
        self.isNsfw = decodedIsNsfw
        self.tags = decodedTags
        self.totalBookmarks = decodedTotalBookmarks
        self.isManga = decodedIsManga
        self.isR18G = decodedIsR18G
        self.isSpoiler = decodedIsSpoiler
        self.caption = decodedCaption
        self.authorFollowed = decodedAuthorFollowed

        // Defense-in-depth: when decoding through `NativeFeedDiskCache.load`, never
        // blindly trust a stale cached `"show"` `maskMode` if live rules tightened.
        if let allowAI = decoder.userInfo[NativeFeedDiskCache.liveContentFilterAllowAIUserInfoKey] as? Bool {
            self.maskMode = NativeFeedDiskCache.liveMaskModeString(
                isR18: Self.inferIsR18(isNsfw: decodedIsNsfw, isR18G: decodedIsR18G, tags: decodedTags),
                isR18G: Self.inferIsR18G(isR18G: decodedIsR18G, tags: decodedTags),
                isSpoiler: Self.inferIsSpoiler(isSpoiler: decodedIsSpoiler, tags: decodedTags),
                isAI: decodedIsAI,
                allowAI: allowAI
            )
        } else {
            self.maskMode = decodedMaskMode
        }
    }

    var nsfw: Bool { isNsfw ?? false }

    var aiFilterCandidate: AIFilterWorkCandidate {
        AIFilterWorkCandidate(
            id: id,
            kind: .illust,
            title: title,
            caption: caption ?? "",
            tags: tags,
            authorName: authorName,
            pageCount: pageCount,
            textLength: nil,
            totalBookmarks: totalBookmarks ?? 0,
            isFollowed: authorFollowed ?? false,
            isSensitive: Self.inferIsR18(isNsfw: isNsfw, isR18G: isR18G, tags: tags)
        )
    }

    private static let spoilerTagKeywords: [String] = [
        "ネタバレ", "spoiler", "剧透", "劇透", "スポイラー", "스포일러", "バレ注意", "ネタバレ注意",
    ]

    static func inferIsR18G(isR18G: Bool, tags: [String]) -> Bool {
        if isR18G { return true }
        return tags.contains {
            $0.caseInsensitiveCompare("R-18G") == .orderedSame
                || $0.caseInsensitiveCompare("R18G") == .orderedSame
        }
    }

    static func inferIsR18(isNsfw: Bool?, isR18G: Bool, tags: [String]) -> Bool {
        if isNsfw == true || inferIsR18G(isR18G: isR18G, tags: tags) {
            return true
        }
        return tags.contains {
            $0.range(of: "R-18", options: [.caseInsensitive, .anchored]) != nil
                || $0.caseInsensitiveCompare("R18") == .orderedSame
        }
    }

    static func inferIsSpoiler(isSpoiler: Bool, tags: [String]) -> Bool {
        if isSpoiler { return true }
        return tags.contains { raw in
            let lower = raw.lowercased()
            return spoilerTagKeywords.contains { lower.contains($0) }
        }
    }

    var effectiveIsR18G: Bool {
        Self.inferIsR18G(isR18G: isR18G, tags: tags)
    }

    var effectiveIsR18: Bool {
        Self.inferIsR18(isNsfw: isNsfw, isR18G: isR18G, tags: tags)
    }

    var effectiveIsSpoiler: Bool {
        Self.inferIsSpoiler(isSpoiler: isSpoiler, tags: tags)
    }

    func withBookmarked(_ bookmarked: Bool) -> ArtworkCardItem {
        ArtworkCardItem(
            id: id,
            title: title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl,
            width: width,
            height: height,
            pageCount: pageCount,
            isBookmarked: bookmarked,
            isAI: isAI,
            isUgoira: isUgoira,
            isMuted: isMuted,
            isNsfw: isNsfw,
            tags: tags,
            maskMode: maskMode,
            totalBookmarks: totalBookmarks,
            isManga: isManga,
            isR18G: isR18G,
            isSpoiler: isSpoiler
        )
    }

    func withMaskMode(_ newMaskMode: String?) -> ArtworkCardItem {
        ArtworkCardItem(
            id: id,
            title: title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl,
            width: width,
            height: height,
            pageCount: pageCount,
            isBookmarked: isBookmarked,
            isAI: isAI,
            isUgoira: isUgoira,
            isMuted: isMuted,
            isNsfw: isNsfw,
            tags: tags,
            maskMode: newMaskMode,
            totalBookmarks: totalBookmarks,
            isManga: isManga,
            isR18G: isR18G,
            isSpoiler: isSpoiler
        )
    }

    private static func overlaySeverityRank(_ mode: String) -> Int {
        switch mode {
        case "replace": return 2
        case "mask": return 1
        default: return 0
        }
    }

    /// Resolves effective overlay mode (`"show"`, `"mask"`, `"replace"`) combining the
    /// 4-dimension content filter (R-18, R-18G, Spoiler, AI) with legacy `nsfwMode` fallback.
    ///
    /// Safety guard: for R-18 items, a stale `"show"` cached in `maskMode` never weakens
    /// a stricter live `fallbackNsfwMode` (`"mask"` / `"replace"`).
    func effectiveOverlayMode(fallbackNsfwMode: String) -> String {
        if let maskMode, !maskMode.isEmpty {
            if Self.overlaySeverityRank(fallbackNsfwMode) > Self.overlaySeverityRank(maskMode),
               effectiveIsR18 && !effectiveIsR18G {
                return fallbackNsfwMode
            }
            return maskMode
        }
        return effectiveIsR18 ? fallbackNsfwMode : "show"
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
/// `RankingViewController`, `QuickViewViewController`, `SearchViewController`) so launching
/// the app or switching tabs hydrates frame 0 synchronously in <2ms while enforcing:
/// 1. Strict per-account + DemoMode disk isolation (`guest` vs `u<userId>`);
/// 2. Automatic cleanup of previous account snapshots on switch/logout;
/// 3. Fully serialized read/write/delete on a single private `ioQueue` (zero async-save vs clear race);
/// 4. Live 4-dimension content filter & mute re-evaluation upon hydration.
// 用户决策：QuickView 及主列表冷启必须保留本地磁盘快照水合以消除白屏等待，同时严格按账号隔离并按实时内容过滤规则重算。
protocol FeedSnapshotFilterable {
    mutating func reapplyLiveContentFilter(allowAI: Bool)
}

enum NativeFeedDiskCache {
    static let liveContentFilterAllowAIUserInfoKey = CodingUserInfoKey(
        rawValue: "com.duke486.pixap.feedDiskCache.liveContentFilterAllowAI"
    )!

    private static let filePrefixV3 = "pixap_native_feed_v3_"
    private static let legacyFilePrefixV3 = "pixez_native_feed_v3_"
    private static let legacyFilePrefixV2 = "pixez_native_feed_v2_"

    private struct WriteState {
        var clearEpoch: UInt64 = 0
        var latestVersionByPath: [String: UInt64] = [:]
    }
    /// Fast serial file-syscall queue (default QoS for priority inheritance on `@MainActor` reads) paired
    /// with per-file monotonic `latestVersionByPath` + `clearEpoch` so out-of-order `.utility` JSON encodes
    /// and post-clear stale encodes can never overwrite newer snapshots.
    private static let ioQueue = DispatchQueue(label: "com.duke486.pixap.feedDiskCache.io")
    private static let writeStateLock = OSAllocatedUnfairLock<WriteState>(initialState: WriteState())

    private static let authorIdNeedle = Data("\"authorId\"".utf8)

    private final class AccountScopeTracker: @unchecked Sendable {
        static let shared = AccountScopeTracker()

        private let lock = NSLock()
        private var cachedRuntimeId: ObjectIdentifier?
        private var cachedIsDemo: Bool?
        private var cachedSelectIndex: Int?
        private var cachedScopeKey: String?
        private var demoUserIdOverride: String?
        private var demoOverrideSelectIndex: Int?
        private var didCleanLegacyUnscoped = false

        private init() {
            NotificationCenter.default.addObserver(
                forName: .pixapAccountDidChange,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.handleAccountDidChange()
            }
            NotificationCenter.default.addObserver(
                forName: .pixapDemoModeRestartRequested,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.invalidateCache()
            }
        }

        func invalidateCache() {
            lock.withLock {
                cachedRuntimeId = nil
                cachedIsDemo = nil
                cachedSelectIndex = nil
                cachedScopeKey = nil
                demoUserIdOverride = nil
                demoOverrideSelectIndex = nil
            }
        }

        /// Synchronously resolves the active account scope key (`"guest"` or `"u<userId>"`)
        /// without ever blocking on the `AuthSessionManager` actor.
        func currentScopeKey() -> String {
            let runtime = PixAPRuntime.shared
            let runtimeId = ObjectIdentifier(runtime)
            let isDemo = runtime.settings.isDemoMode
            let selectIndex = runtime.settings.accountSelectIndex

            if let cached: String = lock.withLock({
                if cachedRuntimeId == runtimeId,
                   cachedIsDemo == isDemo,
                   cachedSelectIndex == selectIndex,
                   let scope = cachedScopeKey {
                    return scope
                }
                return nil
            }) {
                return cached
            }

            let resolved = resolveScopeKeySynchronously(
                runtime: runtime,
                isDemo: isDemo,
                selectIndex: selectIndex
            )

            let (previousLiveScope, shouldPurgeLegacy): (String?, Bool) = lock.withLock {
                let prev: String?
                if cachedIsDemo == false,
                   let old = cachedScopeKey,
                   old != resolved,
                   old != "guest" {
                    prev = old
                } else {
                    prev = nil
                }
                let purgeLegacy = !isDemo && !didCleanLegacyUnscoped
                if purgeLegacy {
                    didCleanLegacyUnscoped = true
                }
                cachedRuntimeId = runtimeId
                cachedIsDemo = isDemo
                cachedSelectIndex = selectIndex
                cachedScopeKey = resolved
                return (prev, purgeLegacy)
            }

            if let previousLiveScope {
                NativeFeedDiskCache.removeSnapshots(modePrefix: "live", scopeKey: previousLiveScope)
            }
            if shouldPurgeLegacy {
                NativeFeedDiskCache.removeLegacyUnscopedLiveSnapshots()
            }
            return resolved
        }

        private func resolveScopeKeySynchronously(
            runtime: PixAPRuntime,
            isDemo: Bool,
            selectIndex: Int
        ) -> String {
            if isDemo {
                let matchingOverride: String? = lock.withLock {
                    if let overrideId = demoUserIdOverride,
                       demoOverrideSelectIndex == selectIndex {
                        return overrideId
                    }
                    return nil
                }
                if let matchingOverride {
                    return Self.sanitizeScope(userId: matchingOverride)
                }
                let demoAccounts = AuthSessionManager.demoAccounts()
                guard !demoAccounts.isEmpty else { return "guest" }
                let idx = min(max(0, selectIndex), demoAccounts.count - 1)
                return Self.sanitizeScope(userId: demoAccounts[idx].userId)
            }
            // `AccountStore.allAccounts()` is synchronous & lock-protected (no actor hop).
            let accounts = (try? runtime.accountStore.allAccounts()) ?? []
            guard !accounts.isEmpty else { return "guest" }
            let idx = min(max(0, selectIndex), accounts.count - 1)
            return Self.sanitizeScope(userId: accounts[idx].userId)
        }

        fileprivate static func sanitizeScope(userId: String?) -> String {
            guard let raw = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return "guest"
            }
            let safe = raw.unicodeScalars.map { scalar -> Character in
                if CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-" {
                    return Character(scalar)
                }
                return "_"
            }
            let joined = String(safe)
            return joined.isEmpty ? "guest" : "u\(joined)"
        }

        private func handleAccountDidChange() {
            let runtime = PixAPRuntime.shared
            let runtimeId = ObjectIdentifier(runtime)
            let isDemo = runtime.settings.isDemoMode
            let selectIndex = runtime.settings.accountSelectIndex

            if isDemo {
                // Demo accounts can be logged out in-memory inside `AuthSessionManager`.
                Task.detached(priority: .utility) { [weak self] in
                    let activeUserId = await runtime.auth.activeAccount()?.userId ?? ""
                    guard let self else { return }
                    let newScope = Self.sanitizeScope(userId: activeUserId)
                    let currentSelectIdx = runtime.settings.accountSelectIndex
                    let prevDemoScope: String? = self.lock.withLock {
                        let prev = (self.cachedIsDemo == true && self.cachedScopeKey != newScope)
                            ? self.cachedScopeKey
                            : nil
                        self.demoUserIdOverride = activeUserId
                        self.demoOverrideSelectIndex = currentSelectIdx
                        self.cachedRuntimeId = runtimeId
                        self.cachedIsDemo = true
                        self.cachedSelectIndex = currentSelectIdx
                        self.cachedScopeKey = newScope
                        return prev
                    }
                    if let prevDemoScope, prevDemoScope != "guest" {
                        NativeFeedDiskCache.removeSnapshots(modePrefix: "demo", scopeKey: prevDemoScope)
                    }
                }
                return
            }

            let resolved = resolveScopeKeySynchronously(
                runtime: runtime,
                isDemo: false,
                selectIndex: selectIndex
            )
            let prevLiveScope: String? = lock.withLock {
                let prev = (cachedIsDemo == false && cachedScopeKey != resolved)
                    ? cachedScopeKey
                    : nil
                cachedRuntimeId = runtimeId
                cachedIsDemo = false
                cachedSelectIndex = selectIndex
                cachedScopeKey = resolved
                return prev
            }
            if let prevLiveScope, prevLiveScope != "guest" {
                NativeFeedDiskCache.removeSnapshots(modePrefix: "live", scopeKey: prevLiveScope)
            }
        }
    }

    private static func currentModePrefix() -> String {
        PixAPRuntime.shared.settings.isDemoMode ? "demo" : "live"
    }

    /// Returns the active account isolation bucket (`"guest"` or `"u<userId>"`).
    static func currentAccountScopeKey() -> String {
        AccountScopeTracker.shared.currentScopeKey()
    }

    /// Converts an `AuthSessionManager.ActiveAccountScopeSnapshot` into the canonical disk cache
    /// account bucket (`"guest"` or `"u<userId>"`) matching `load` / `remove` / `currentAccountScopeKey()`.
    static func diskScopeKey(for snapshot: AuthSessionManager.ActiveAccountScopeSnapshot) -> String {
        AccountScopeTracker.sanitizeScope(userId: snapshot.userId)
    }

    private static func cachesDirectoryURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private static func cacheURL(for slot: String, modePrefix: String? = nil, scopeKey: String? = nil) -> URL? {
        guard let dir = cachesDirectoryURL() else {
            return nil
        }
        let mode = modePrefix ?? currentModePrefix()
        let scope = scopeKey ?? currentAccountScopeKey()
        let filename = "\(filePrefixV3)\(mode)_\(scope)_\(slot).json"
        return dir.appendingPathComponent(filename, isDirectory: false)
    }

    static func save<T: Encodable & Sendable>(_ value: T, slot: String, scopeKey: String? = nil) {
        guard let url = cacheURL(for: slot, scopeKey: scopeKey) else { return }
        let pathKey = url.path
        let (expectedEpoch, assignedVersion) = writeStateLock.withLock { state -> (UInt64, UInt64) in
            let nextVer = (state.latestVersionByPath[pathKey] ?? 0) &+ 1
            state.latestVersionByPath[pathKey] = nextVer
            return (state.clearEpoch, nextVer)
        }
        DispatchQueue.global(qos: .utility).async {
            guard let data = try? JSONEncoder().encode(value) else { return }
            ioQueue.async {
                let canWrite = writeStateLock.withLock { $0.clearEpoch == expectedEpoch && $0.latestVersionByPath[pathKey] == assignedVersion }
                guard canWrite else { return }
                try? data.write(to: url, options: [.atomic])
            }
        }
    }

    /// Loads a cached snapshot from the current `(mode, accountScope)` bucket on the
    /// priority-inheriting `ioQueue` (never stalled behind `.utility` JSON encoding).
    static func load<T: Decodable>(
        _ type: T.Type,
        slot: String,
        reapplyContentFilter: Bool = true,
        allowAI: Bool = false
    ) -> T? {
        guard let url = cacheURL(for: slot) else {
            return nil
        }
        let rawData: Data? = ioQueue.sync {
            try? Data(contentsOf: url)
        }
        guard let data = rawData, !data.isEmpty else {
            return nil
        }

        if reapplyContentFilter {
            if type == [ArtworkCardItem].self,
               let decodedCards = try? JSONDecoder().decode([ArtworkCardItem].self, from: data) {
                let filtered = reapplyLiveContentFilter(to: decodedCards, allowAI: allowAI)
                return filtered as? T
            }

            // Fast single-pass typed path: avoids 6-round JSONSerialization/JSONDecoder cloning.
            if type is any FeedSnapshotFilterable.Type {
                guard var decoded = try? JSONDecoder().decode(type, from: data),
                      var filterable = decoded as? any FeedSnapshotFilterable else {
                    return nil
                }
                filterable.reapplyLiveContentFilter(allowAI: allowAI)
                if let typed = filterable as? T {
                    decoded = typed
                    return decoded
                }
                return nil
            }

            let effectiveData: Data
            if data.range(of: authorIdNeedle) != nil,
               let sanitized = sanitizeArtworkArraysInJSON(data, allowAI: allowAI) {
                effectiveData = sanitized
            } else {
                effectiveData = data
            }

            let decoder = JSONDecoder()
            decoder.userInfo[liveContentFilterAllowAIUserInfoKey] = allowAI
            return try? decoder.decode(type, from: effectiveData)
        }

        return try? JSONDecoder().decode(type, from: data)
    }

    private static func invalidateInFlightSaves(where matchesFileName: (String) -> Bool) {
        writeStateLock.withLock { state in
            for key in Array(state.latestVersionByPath.keys) where matchesFileName((key as NSString).lastPathComponent) {
                state.latestVersionByPath[key] = (state.latestVersionByPath[key] ?? 0) &+ 1
            }
        }
    }

    /// Removes the cached snapshot for `slot` in the current `(mode, accountScope)` bucket, serialized on `ioQueue`.
    static func remove(slot: String) {
        guard let dir = cachesDirectoryURL() else { return }
        let currentURL = cacheURL(for: slot)
        let legacyLiveURL = dir.appendingPathComponent("\(legacyFilePrefixV2)live_\(slot).json", isDirectory: false)
        let legacyDemoURL = dir.appendingPathComponent("\(legacyFilePrefixV2)demo_\(slot).json", isDirectory: false)
        if let pathKey = currentURL?.path {
            writeStateLock.withLock { $0.latestVersionByPath[pathKey] = ($0.latestVersionByPath[pathKey] ?? 0) &+ 1 }
        }
        ioQueue.async {
            let fm = FileManager.default
            if let currentURL { try? fm.removeItem(at: currentURL) }
            try? fm.removeItem(at: legacyLiveURL)
            try? fm.removeItem(at: legacyDemoURL)
        }
    }

    /// Removes cached snapshots for all specified `slots`, serialized on `ioQueue`.
    static func removeAll(slots: [String], allAccounts: Bool = true) {
        guard !slots.isEmpty, let dir = cachesDirectoryURL() else { return }
        let mode = currentModePrefix()
        let scope = currentAccountScopeKey()
        let slotSuffixes = slots.map { "_\($0).json" }
        if allAccounts {
            let v3Prefix = "\(filePrefixV3)\(mode)_"
            invalidateInFlightSaves { name in name.hasPrefix(v3Prefix) && slotSuffixes.contains(where: { name.hasSuffix($0) }) }
        } else {
            let targets = Set(slots.map { "\(filePrefixV3)\(mode)_\(scope)_\($0).json" })
            invalidateInFlightSaves { targets.contains($0) }
        }
        ioQueue.async {
            let fm = FileManager.default
            if allAccounts {
                let v3Prefix = "\(filePrefixV3)\(mode)_"
                if let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                    for url in entries {
                        let name = url.lastPathComponent
                        let matchesV3 = name.hasPrefix(v3Prefix) && slotSuffixes.contains(where: { name.hasSuffix($0) })
                        let matchesLegacyV3 = name.hasPrefix("\(legacyFilePrefixV3)\(mode)_") && slotSuffixes.contains(where: { name.hasSuffix($0) })
                        let matchesLegacyV2 = name.hasPrefix(legacyFilePrefixV2) && slotSuffixes.contains(where: { name.hasSuffix($0) })
                        if matchesV3 || matchesLegacyV3 || matchesLegacyV2 { try? fm.removeItem(at: url) }
                    }
                }
            } else {
                for slot in slots {
                    try? fm.removeItem(at: dir.appendingPathComponent("\(filePrefixV3)\(mode)_\(scope)_\(slot).json", isDirectory: false))
                    try? fm.removeItem(at: dir.appendingPathComponent("\(legacyFilePrefixV3)\(mode)_\(scope)_\(slot).json", isDirectory: false))
                    try? fm.removeItem(at: dir.appendingPathComponent("\(legacyFilePrefixV2)\(mode)_\(slot).json", isDirectory: false))
                }
            }
        }
    }

    private static func removeSnapshots(modePrefix: String, scopeKey: String) {
        guard let dir = cachesDirectoryURL() else { return }
        let prefix = "\(filePrefixV3)\(modePrefix)_\(scopeKey)_"
        invalidateInFlightSaves { $0.hasPrefix(prefix) }
        ioQueue.async {
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for url in entries where url.lastPathComponent.hasPrefix(prefix) { try? fm.removeItem(at: url) }
        }
    }

    private static func removeLegacyUnscopedLiveSnapshots() {
        guard let dir = cachesDirectoryURL() else { return }
        let legacyPrefix = "\(legacyFilePrefixV2)live_"
        let legacyV3Prefix = legacyFilePrefixV3
        let malformedColonPrefix = "\(filePrefixV3)"
        ioQueue.async {
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
                return
            }
            for url in entries {
                let name = url.lastPathComponent
                let isLegacy = name.hasPrefix(legacyPrefix) || name.hasPrefix(legacyV3Prefix)
                let isMalformedScope = name.hasPrefix(malformedColonPrefix) && name.contains(":")
                if isLegacy || isMalformedScope {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }

    // MARK: - Live Content Filter Re-Evaluation

    /// Re-evaluates every card against live `AppSettingsStore` 4-dimension rules
    /// (`R-18`, `R-18G`, `Spoiler`, `AI`) and `MuteStore.snapshot()`, dropping items
    /// that must now be hidden or muted and overwriting stale `maskMode` values.
    static func reapplyLiveContentFilter(
        to items: [ArtworkCardItem],
        allowAI: Bool = false
    ) -> [ArtworkCardItem] {
        guard !items.isEmpty else { return [] }
        let runtime = PixAPRuntime.shared
        let settings = runtime.settings
        let muteSnapshot = runtime.muteStore.snapshot()
        let banAIEnabled = settings.banAIIllust && !allowAI

        var filtered: [ArtworkCardItem] = []
        filtered.reserveCapacity(items.count)

        for item in items {
            if item.isMuted {
                continue
            }
            let tagPairs: [(name: String, translated: String?)] = item.tags.map { ($0, nil) }
            if muteSnapshot.isMuted(
                illustId: item.id,
                userId: item.authorId,
                tags: tagPairs,
                isAI: item.isAI,
                banAIEnabled: banAIEnabled
            ) {
                continue
            }

            let decision = settings.evaluateContentFilter(
                isR18: item.effectiveIsR18,
                isR18G: item.effectiveIsR18G,
                isSpoiler: item.effectiveIsSpoiler,
                isAI: item.isAI,
                allowAI: allowAI
            )
            switch decision {
            case .hide:
                continue
            case .replace:
                filtered.append(item.withMaskMode("replace"))
            case .mask:
                filtered.append(item.withMaskMode("mask"))
            case .show:
                filtered.append(item.withMaskMode("show"))
            }
        }

        return filtered
    }

    fileprivate static func liveMaskModeString(
        isR18: Bool,
        isR18G: Bool,
        isSpoiler: Bool,
        isAI: Bool,
        allowAI: Bool
    ) -> String {
        let decision = PixAPRuntime.shared.settings.evaluateContentFilter(
            isR18: isR18,
            isR18G: isR18G,
            isSpoiler: isSpoiler,
            isAI: isAI,
            allowAI: allowAI
        )
        switch decision {
        case .hide, .replace:
            return "replace"
        case .mask:
            return "mask"
        case .show:
            return "show"
        }
    }

    private static func isArtworkCardDictionary(_ dict: [String: Any]) -> Bool {
        dict["id"] != nil
            && dict["authorId"] != nil
            && dict["pageCount"] != nil
            && dict["isBookmarked"] != nil
            && dict["isAI"] != nil
            && dict["tags"] is [Any]
    }

    private static func sanitizeArtworkArraysInJSON(_ data: Data, allowAI: Bool) -> Data? {
        guard let root = try? JSONSerialization.jsonObject(with: data, options: []) else {
            return nil
        }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        var didModify = false

        func transform(_ value: Any) -> Any {
            if let dict = value as? [String: Any] {
                var updated = dict
                for (key, child) in dict {
                    updated[key] = transform(child)
                }
                return updated
            }
            if let array = value as? [Any] {
                if let firstDict = array.first as? [String: Any],
                   isArtworkCardDictionary(firstDict),
                   let subData = try? JSONSerialization.data(withJSONObject: array, options: []),
                   let cards = try? decoder.decode([ArtworkCardItem].self, from: subData) {
                    let filtered = reapplyLiveContentFilter(to: cards, allowAI: allowAI)
                    if filtered != cards,
                       let encoded = try? encoder.encode(filtered),
                       let rebuilt = try? JSONSerialization.jsonObject(with: encoded, options: []) {
                        didModify = true
                        return rebuilt
                    }
                    return array
                }
                return array.map { transform($0) }
            }
            return value
        }

        let sanitizedRoot = transform(root)
        guard didModify else { return data }
        return try? JSONSerialization.data(withJSONObject: sanitizedRoot, options: [])
    }
}

/// 3-zone viewport-safe removal helper for UIKit `UICollectionView` feeds receiving async AI filter verdicts:
/// - Zone 1 (Above viewport — already scrolled past top): skipped so zero scroll jump occurs.
/// - Zone 2 (Inside viewport): removed with smooth refill animation and anchored scroll offset.
/// - Zone 3 (Below viewport / not yet laid out): removed silently without animation.
@MainActor
enum ViewportSafeCollectionRemoval {
    @discardableResult
    static func apply<Item>(
        blockedIDs: Set<Int>,
        idOf: (Item) -> Int,
        section: Int,
        currentItems: [Item],
        collectionView: UICollectionView,
        waterfallLayout: WaterfallLayout? = nil,
        commitItems: ([Item]) -> Void
    ) -> Set<Int> {
        guard !blockedIDs.isEmpty, !currentItems.isEmpty else { return [] }
        guard collectionView.window != nil,
              collectionView.bounds.height > 1,
              collectionView.numberOfSections > section,
              collectionView.numberOfItems(inSection: section) == currentItems.count else {
            var removed: Set<Int> = []
            var nextItems = currentItems
            nextItems.removeAll { item in
                let hit = blockedIDs.contains(idOf(item))
                if hit { removed.insert(idOf(item)) }
                return hit
            }
            if !removed.isEmpty {
                commitItems(nextItems)
                waterfallLayout?.invalidateLayout()
                collectionView.reloadData()
            }
            return removed
        }

        let visibleTopY = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let visibleBottomY = collectionView.contentOffset.y + collectionView.bounds.height

        var visibleIndices: [Int] = []
        var belowIndices: [Int] = []

        for idx in currentItems.indices where blockedIDs.contains(idOf(currentItems[idx])) {
            let ip = IndexPath(item: idx, section: section)
            if let attrs = collectionView.layoutAttributesForItem(at: ip) {
                let frame = attrs.frame
                if frame.maxY <= visibleTopY + 1.0 {
                    // Already scrolled past above viewport -> never kill (prevents scroll shift).
                    continue
                } else if frame.minY < visibleBottomY {
                    visibleIndices.append(idx)
                } else {
                    belowIndices.append(idx)
                }
            } else {
                belowIndices.append(idx)
            }
        }

        let allToDelete = (visibleIndices + belowIndices).sorted()
        guard !allToDelete.isEmpty else { return [] }

        let savedOffset = collectionView.contentOffset
        var removedIDs: Set<Int> = []
        for idx in allToDelete { removedIDs.insert(idOf(currentItems[idx])) }

        let deleteIndexPaths = allToDelete.map { IndexPath(item: $0, section: section) }
        let hasVisibleDeletes = !visibleIndices.isEmpty

        let sectionCount = collectionView.numberOfSections
        let priorOtherSectionCounts: [Int: Int] = (0..<sectionCount).reduce(into: [:]) { acc, s in
            if s != section {
                acc[s] = collectionView.numberOfItems(inSection: s)
            }
        }

        // Compute new array off-property and commit via closure BEFORE touching `collectionView.dataSource`
        // or `performBatchUpdates` so Swift exclusive access (`inout`) can NEVER overlap with dataSource reads.
        var nextItems = currentItems
        for idx in allToDelete.reversed() {
            nextItems.remove(at: idx)
        }
        commitItems(nextItems)

        // Guard against sibling sections whose item count depends on `items.isEmpty`
        // (e.g. HomeFeedViewController's Section 0 `.feedHeader` disappearing when artworks becomes empty).
        let otherSectionChanged = priorOtherSectionCounts.contains { sec, oldCount in
            collectionView.dataSource?.collectionView(collectionView, numberOfItemsInSection: sec) != oldCount
        }
        if otherSectionChanged {
            waterfallLayout?.invalidateLayout()
            collectionView.reloadData()
            return removedIDs
        }

        let performDelete: () -> Void = {
            collectionView.performBatchUpdates({
                collectionView.deleteItems(at: deleteIndexPaths)
            }, completion: { _ in
                let minY = -collectionView.adjustedContentInset.top
                let maxY = max(minY, collectionView.contentSize.height + collectionView.adjustedContentInset.bottom - collectionView.bounds.height)
                let clampedY = min(max(savedOffset.y, minY), maxY)
                if abs(collectionView.contentOffset.y - clampedY) > 1.0 && !collectionView.isDragging && !collectionView.isDecelerating {
                    collectionView.setContentOffset(CGPoint(x: savedOffset.x, y: clampedY), animated: false)
                }
            })
        }

        if hasVisibleDeletes && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.28,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0.2,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                performDelete()
            }
        } else {
            UIView.performWithoutAnimation {
                performDelete()
            }
        }
        return removedIDs
    }
}

/// Tracks in-flight `SmartWorkAIFilterRunner` tasks per controller, auto-pruning completed
/// handles and cancelling all active work on reset, switch, or controller deallocation.
final class SmartWorkAIFilterTaskBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]

    deinit {
        cancelAll()
    }

    func track(_ task: Task<Void, Never>?) {
        guard let task else { return }
        let id = UUID()
        lock.withLock { tasks[id] = task }
        Task { [weak self] in
            _ = await task.value
            guard let self else { return }
            self.lock.withLock { _ = self.tasks.removeValue(forKey: id) }
        }
    }

    func cancelAll() {
        let snapshot = lock.withLock { () -> [Task<Void, Never>] in
            let all = Array(tasks.values)
            tasks.removeAll()
            return all
        }
        for task in snapshot {
            task.cancel()
        }
    }
}

/// Shared main-actor dispatcher for batched AI work junk filtering (with fused title translation
/// when translation is enabled, respecting `TranslationScheduler`'s concurrency window and
/// sensitive-content AI routing).
@MainActor
enum SmartWorkAIFilterRunner {
    @discardableResult
    static func schedule(
        artworks: [ArtworkCardItem],
        onBlockedIDs: @escaping @MainActor (Set<Int>) -> Void
    ) -> Task<Void, Never>? {
        let settings = PixAPRuntime.shared.settings
        guard settings.filterJunkContentEnabled else { return nil }
        let transSnap = TranslationSettingsStore.shared.snapshot
        guard settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else { return nil }
        let candidates = artworks.map(\.aiFilterCandidate)
        guard !candidates.isEmpty else { return nil }
        let wantTitleTrans = TranslationService.shared.canTranslate
        return Task {
            let outcome = await AIContentFilterEngine.shared.evaluateWorks(
                candidates,
                wantTitleTranslation: wantTitleTrans,
                config: transSnap
            )
            guard !Task.isCancelled else { return }
            let blocked = outcome.blockedIDs
            guard !blocked.isEmpty else { return }
            await MainActor.run {
                onBlockedIDs(blocked)
            }
        }
    }

    @discardableResult
    static func schedule(
        novels: [PixivNovel],
        onBlockedIDs: @escaping @MainActor (Set<Int>) -> Void
    ) -> Task<Void, Never>? {
        let settings = PixAPRuntime.shared.settings
        guard settings.filterJunkContentEnabled else { return nil }
        let transSnap = TranslationSettingsStore.shared.snapshot
        guard settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap) else { return nil }
        let candidates = novels.map { AIFilterWorkCandidate(novel: $0) }
        guard !candidates.isEmpty else { return nil }
        let wantTitleTrans = TranslationService.shared.canTranslate
        return Task {
            let outcome = await AIContentFilterEngine.shared.evaluateWorks(
                candidates,
                wantTitleTranslation: wantTitleTrans,
                config: transSnap
            )
            guard !Task.isCancelled else { return }
            let blocked = outcome.blockedIDs
            guard !blocked.isEmpty else { return }
            await MainActor.run {
                onBlockedIDs(blocked)
            }
        }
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
                self.layer.add(fade, forKey: "pixap.artworkCrossfade")
                self.image = newImage
                self.alpha = 1
            } else {
                self.image = newImage
                self.alpha = 1
            }
        }
    }
}
