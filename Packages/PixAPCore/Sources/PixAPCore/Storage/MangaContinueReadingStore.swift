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
        public let authorName: String
        public let coverURL: String?
        public let pageIndex: Int
        public let pageCount: Int
        public let updatedAtMs: Int64

        public var progress: Double {
            guard pageCount > 1 else { return 1.0 }
            return min(max(Double(pageIndex + 1) / Double(pageCount), 0.0), 1.0)
        }

        public init(
            illustId: Int,
            seriesId: Int? = nil,
            seriesTitle: String? = nil,
            title: String,
            authorName: String,
            coverURL: String? = nil,
            pageIndex: Int,
            pageCount: Int,
            updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
        ) {
            self.illustId = illustId
            self.seriesId = seriesId
            self.seriesTitle = seriesTitle
            self.title = title
            self.authorName = authorName
            self.coverURL = coverURL
            self.pageIndex = max(0, pageIndex)
            self.pageCount = max(1, pageCount)
            self.updatedAtMs = updatedAtMs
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
