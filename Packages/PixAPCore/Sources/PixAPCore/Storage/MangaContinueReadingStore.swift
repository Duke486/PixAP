import Foundation

// MARK: - Manga Continue Reading Store

/// Strictly account- and DemoMode-scoped reading progress store for serialized or long multi-page manga,
/// powering the optional Infuse-style "Continue Reading" shelf on the 3.0 Manga Home tab.
/// Uses the same monotonic `clearAllEpoch` + per-work deletion version guards as `NovelSeriesResumeStore`.
public final class MangaContinueReadingStore: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        public var id: Int { illustId }
        public let illustId: Int
        public let seriesId: Int?
        public let seriesTitle: String?
        public let title: String
        public let authorId: Int
        public let authorName: String
        public let coverURL: String?
        public let pageIndex: Int
        public let pageCount: Int
        public let isNsfw: Bool
        public let isR18G: Bool
        public let isSpoiler: Bool
        public let isAI: Bool
        public let tags: [String]
        /// `true` when this entry carries authoritative content-filter metadata.
        /// Legacy persisted records without this key decode as `false` so UI never renders
        /// an unverified raw cover bypassing live content-filter rules.
        public let hasContentMetadata: Bool
        public let updatedAtMs: Int64

        public var progress: Double {
            guard pageCount > 1 else { return 1.0 }
            return min(max(Double(pageIndex + 1) / Double(pageCount), 0.0), 1.0)
        }

        private enum CodingKeys: String, CodingKey {
            case illustId, seriesId, seriesTitle, title, authorId, authorName, coverURL
            case pageIndex, pageCount, isNsfw, isR18G, isSpoiler, isAI, tags
            case hasContentMetadata, updatedAtMs
        }

        public init(
            illustId: Int,
            seriesId: Int? = nil,
            seriesTitle: String? = nil,
            title: String,
            authorId: Int = 0,
            authorName: String,
            coverURL: String? = nil,
            pageIndex: Int,
            pageCount: Int,
            isNsfw: Bool = false,
            isR18G: Bool = false,
            isSpoiler: Bool = false,
            isAI: Bool = false,
            tags: [String] = [],
            hasContentMetadata: Bool = true,
            updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.illustId = illustId
            self.seriesId = seriesId
            self.seriesTitle = seriesTitle
            self.title = title
            self.authorId = authorId
            self.authorName = authorName
            self.coverURL = coverURL
            self.pageIndex = max(0, pageIndex)
            self.pageCount = max(1, pageCount)
            self.isNsfw = isNsfw
            self.isR18G = isR18G
            self.isSpoiler = isSpoiler
            self.isAI = isAI
            self.tags = tags
            self.hasContentMetadata = hasContentMetadata
            self.updatedAtMs = updatedAtMs
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.illustId = try c.decode(Int.self, forKey: .illustId)
            self.seriesId = try c.decodeIfPresent(Int.self, forKey: .seriesId)
            self.seriesTitle = try c.decodeIfPresent(String.self, forKey: .seriesTitle)
            self.title = try c.decode(String.self, forKey: .title)
            self.authorId = try c.decodeIfPresent(Int.self, forKey: .authorId) ?? 0
            self.authorName = try c.decode(String.self, forKey: .authorName)
            self.coverURL = try c.decodeIfPresent(String.self, forKey: .coverURL)
            self.pageIndex = max(0, try c.decode(Int.self, forKey: .pageIndex))
            self.pageCount = max(1, try c.decode(Int.self, forKey: .pageCount))
            self.isNsfw = try c.decodeIfPresent(Bool.self, forKey: .isNsfw) ?? false
            self.isR18G = try c.decodeIfPresent(Bool.self, forKey: .isR18G) ?? false
            self.isSpoiler = try c.decodeIfPresent(Bool.self, forKey: .isSpoiler) ?? false
            self.isAI = try c.decodeIfPresent(Bool.self, forKey: .isAI) ?? false
            self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
            self.hasContentMetadata = try c.decodeIfPresent(Bool.self, forKey: .hasContentMetadata) ?? false
            self.updatedAtMs = try c.decode(Int64.self, forKey: .updatedAtMs)
        }
    }

    public static let shared = MangaContinueReadingStore()

    /// Minimum page count for a standalone (non-series) manga to qualify for "Continue Reading".
    public static let minimumStandalonePageCount = 8

    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "pixap.manga.continue.reading", qos: .utility)
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let maxEntries: Int

    private var memoryByScope: [String: [Int: Entry]] = [:]
    private var writeVersionByScope: [String: UInt64] = [:]
    private var clearEpochByScope: [String: UInt64] = [:]
    private var deletedVersionByScope: [String: [Int: UInt64]] = [:]

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "pixap.manga_continue_reading_v1.",
        maxEntries: Int = 40
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
        self.maxEntries = max(1, maxEntries)
    }

    private func defaultsKey(for scopeKey: String) -> String {
        "\(keyPrefix)\(scopeKey)"
    }

    public func currentClearEpoch(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        lock.withLock { clearEpochByScope[scope.scopeKey] ?? 0 }
    }

    public func currentDeletionVersion(illustId: Int, for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        lock.withLock { deletedVersionByScope[scope.scopeKey]?[illustId] ?? 0 }
    }

    private func mapLocked(for scopeKey: String) -> [Int: Entry] {
        if let cached = memoryByScope[scopeKey] {
            return cached
        }
        if let data = defaults.data(forKey: defaultsKey(for: scopeKey)),
           let list = try? JSONDecoder().decode([Entry].self, from: data) {
            let map = Dictionary(uniqueKeysWithValues: list.map { ($0.illustId, $0) })
            memoryByScope[scopeKey] = map
            return map
        }
        let empty: [Int: Entry] = [:]
        memoryByScope[scopeKey] = empty
        return empty
    }

    private func flushAsyncLocked(map: [Int: Entry], scopeKey: String) {
        let nextVer = (writeVersionByScope[scopeKey] ?? 0) &+ 1
        writeVersionByScope[scopeKey] = nextVer
        let storageKey = defaultsKey(for: scopeKey)
        let sortedList = map.values.sorted { $0.updatedAtMs > $1.updatedAtMs }
        writeQueue.async { [weak self] in
            guard let self else { return }
            let encoded = try? JSONEncoder().encode(sortedList)
            self.lock.withLock {
                guard self.writeVersionByScope[scopeKey] == nextVer else { return }
                if let encoded {
                    self.defaults.set(encoded, forKey: storageKey)
                }
            }
        }
    }

    /// Records reading progress for a serialized manga or long multi-page manga.
    /// Automatically ignores short standalone works (not part of a series and fewer than `minimumStandalonePageCount` pages)
    /// and ignores entries already finished at the very last page for standalone works.
    @discardableResult
    public func record(
        _ entry: Entry,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        expectedClearEpoch: UInt64? = nil,
        expectedDeletionVersion: UInt64? = nil
    ) -> Bool {
        guard entry.illustId > 0, liveScope.accountStoreReadable else { return false }
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) { return false }

        let isSeries = (entry.seriesId ?? 0) > 0
        guard isSeries || entry.pageCount >= Self.minimumStandalonePageCount else { return false }

        let scopeKey = liveScope.scopeKey
        return lock.withLock {
            if let expectedClearEpoch, (clearEpochByScope[scopeKey] ?? 0) != expectedClearEpoch {
                return false
            }
            if let expectedDeletionVersion,
               (deletedVersionByScope[scopeKey]?[entry.illustId] ?? 0) != expectedDeletionVersion {
                return false
            }

            var map = mapLocked(for: scopeKey)
            // Keep at most one active continue-reading card per series (replace older episode in same series).
            if let sid = entry.seriesId, sid > 0 {
                map = map.filter { $0.value.seriesId != sid || $0.key == entry.illustId }
            }

            // If user finished the last page of a standalone (non-series) manga, remove it from "Continue Reading".
            if !isSeries && entry.pageIndex >= entry.pageCount - 1 {
                map.removeValue(forKey: entry.illustId)
            } else {
                map[entry.illustId] = entry
            }

            if map.count > maxEntries {
                let keepIds = Set(
                    map.values
                        .sorted { $0.updatedAtMs > $1.updatedAtMs }
                        .prefix(maxEntries)
                        .map(\.illustId)
                )
                map = map.filter { keepIds.contains($0.key) }
            }

            memoryByScope[scopeKey] = map
            flushAsyncLocked(map: map, scopeKey: scopeKey)
            return true
        }
    }

    /// Repairs a missing or stale local sandbox cover path with a canonical remote/demo URL
    /// without altering `updatedAtMs` or disturbing card order.
    public func updateCoverURL(
        _ coverURL: String,
        forIllustId illustId: Int,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        let trimmed = coverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard illustId > 0, !trimmed.isEmpty, !trimmed.hasPrefix("/"), liveScope.accountStoreReadable else { return }
        let scopeKey = liveScope.scopeKey
        lock.withLock {
            var map = mapLocked(for: scopeKey)
            guard let old = map[illustId], old.coverURL != trimmed else { return }
            let repaired = Entry(
                illustId: old.illustId,
                seriesId: old.seriesId,
                seriesTitle: old.seriesTitle,
                title: old.title,
                authorId: old.authorId,
                authorName: old.authorName,
                coverURL: trimmed,
                pageIndex: old.pageIndex,
                pageCount: old.pageCount,
                isNsfw: old.isNsfw,
                isR18G: old.isR18G,
                isSpoiler: old.isSpoiler,
                isAI: old.isAI,
                tags: old.tags,
                hasContentMetadata: old.hasContentMetadata,
                updatedAtMs: old.updatedAtMs
            )
            map[illustId] = repaired
            memoryByScope[scopeKey] = map
            flushAsyncLocked(map: map, scopeKey: scopeKey)
        }
    }

    public func recentEntries(
        for scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        limit: Int = 12
    ) -> [Entry] {
        guard scope.accountStoreReadable, limit > 0 else { return [] }
        return lock.withLock {
            let map = mapLocked(for: scope.scopeKey)
            return Array(map.values.sorted { $0.updatedAtMs > $1.updatedAtMs }.prefix(limit))
        }
    }

    public func remove(illustId: Int, for scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        guard illustId > 0 else { return }
        let scopeKey = scope.scopeKey
        lock.withLock {
            var delMap = deletedVersionByScope[scopeKey] ?? [:]
            delMap[illustId] = (delMap[illustId] ?? 0) &+ 1
            deletedVersionByScope[scopeKey] = delMap

            var map = mapLocked(for: scopeKey)
            map.removeValue(forKey: illustId)
            memoryByScope[scopeKey] = map
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            let sortedList = map.values.sorted { $0.updatedAtMs > $1.updatedAtMs }
            if let data = try? JSONEncoder().encode(sortedList) {
                defaults.set(data, forKey: defaultsKey(for: scopeKey))
            }
        }
    }

    public func clearAll(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        let scopeKey = scope.scopeKey
        lock.withLock {
            clearEpochByScope[scopeKey] = (clearEpochByScope[scopeKey] ?? 0) &+ 1
            deletedVersionByScope.removeValue(forKey: scopeKey)
            memoryByScope[scopeKey] = [:]
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            defaults.removeObject(forKey: defaultsKey(for: scopeKey))
        }
    }
}

public extension Notification.Name {
    /// Posted whenever illust or novel browsing history is cleared so mounted Continue Reading
    /// shelves immediately flush removed items.
    static let pixapHistoryDidClear = Notification.Name("pixapHistoryDidClear")
}
