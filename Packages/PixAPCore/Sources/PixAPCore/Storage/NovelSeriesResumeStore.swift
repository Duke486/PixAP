import Foundation

/// Strictly account- and DemoMode-scoped series recency store (`seriesId -> { novelId, updatedAtMs }`)
/// with synchronous in-memory mirror, off-main JSON encoding for reading updates, synchronous `UserDefaults`
/// commit for deletions, and monotonic epoch/version guards preventing delayed reader callbacks from
/// resurrecting deleted or cleared entries.
public final class NovelSeriesResumeStore: @unchecked Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let novelId: Int
        public let updatedAtMs: Int64

        public init(novelId: Int, updatedAtMs: Int64) {
            self.novelId = novelId
            self.updatedAtMs = updatedAtMs
        }
    }

    public static let shared = NovelSeriesResumeStore()

    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "pixap.novel.series.lastread", qos: .utility)
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let maxEntries: Int

    private var memoryCacheByScope: [String: [String: Entry]] = [:]
    private var writeVersionByScope: [String: UInt64] = [:]
    private var clearAllEpochByScope: [String: UInt64] = [:]
    private var deletedNovelVersionByScope: [String: [Int: UInt64]] = [:]

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "pixap.novel_series_last_read_v1.",
        maxEntries: Int = 200
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
        self.maxEntries = max(1, maxEntries)
    }

    private func defaultsKey(for scopeKey: String) -> String {
        "\(keyPrefix)\(scopeKey)"
    }

    public func currentClearEpoch(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        lock.withLock { clearAllEpochByScope[scope.scopeKey] ?? 0 }
    }

    public func currentNovelDeletionVersion(novelId: Int, for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        lock.withLock { deletedNovelVersionByScope[scope.scopeKey]?[novelId] ?? 0 }
    }

    /// Shared guard used by both SQLite browsing history inserts and series-resume updates so a delayed reader
    /// callback opened before an account switch, history clear, or single-item delete can never resurrect stale entries.
    public func isSessionValid(
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedClearEpoch: UInt64,
        novelId: Int,
        expectedNovelDeletionVersion: UInt64
    ) -> Bool {
        guard liveScope.matchesActiveSession(expectedScope) else { return false }
        let scopeKey = liveScope.scopeKey
        return lock.withLock {
            (clearAllEpochByScope[scopeKey] ?? 0) == expectedClearEpoch
                && (deletedNovelVersionByScope[scopeKey]?[novelId] ?? 0) == expectedNovelDeletionVersion
        }
    }

    @discardableResult
    public func record(
        seriesId: Int,
        novelId: Int,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> Bool {
        guard seriesId > 0, novelId > 0 else { return false }
        guard liveScope.accountStoreReadable else { return false }
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) { return false }
        return save(
            seriesId: seriesId,
            novelId: novelId,
            updatedAtMs: updatedAtMs,
            scopeKey: liveScope.scopeKey,
            expectedClearEpoch: expectedClearEpoch,
            expectedNovelDeletionVersion: expectedNovelDeletionVersion
        )
    }

    @discardableResult
    public func save(
        seriesId: Int,
        novelId: Int,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        scopeKey: String,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil
    ) -> Bool {
        guard seriesId > 0, novelId > 0 else { return false }
        let snapshotToFlush: (map: [String: Entry], version: UInt64)? = lock.withLock {
            if let expectedClearEpoch, (clearAllEpochByScope[scopeKey] ?? 0) != expectedClearEpoch {
                return nil
            }
            if let expectedNovelDeletionVersion,
               (deletedNovelVersionByScope[scopeKey]?[novelId] ?? 0) != expectedNovelDeletionVersion {
                return nil
            }
            var map = mapUnlocked(for: scopeKey)
            let key = String(seriesId)
            if let existing = map[key], existing.updatedAtMs > updatedAtMs {
                return nil
            }
            map[key] = Entry(novelId: novelId, updatedAtMs: updatedAtMs)
            if map.count > maxEntries {
                let keep = Set(map.sorted { $0.value.updatedAtMs > $1.value.updatedAtMs }.prefix(maxEntries).map(\.key))
                map = map.filter { keep.contains($0.key) }
            }
            memoryCacheByScope[scopeKey] = map
            let nextVersion = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            writeVersionByScope[scopeKey] = nextVersion
            return (map, nextVersion)
        }
        guard let snapshotToFlush else { return false }
        writeQueue.async { [weak self] in
            guard let self, let data = try? JSONEncoder().encode(snapshotToFlush.map) else { return }
            self.flushDataIfCurrent(data, scopeKey: scopeKey, expectedVersion: snapshotToFlush.version)
        }
        return true
    }

    public func removeNovel(novelId: Int, scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        guard scope.accountStoreReadable else { return }
        let scopeKey = scope.scopeKey
        let fullKey = defaultsKey(for: scopeKey)
        lock.withLock {
            var versions = deletedNovelVersionByScope[scopeKey] ?? [:]
            versions[novelId] = (versions[novelId] ?? 0) &+ 1
            deletedNovelVersionByScope[scopeKey] = versions

            var map = mapUnlocked(for: scopeKey)
            let before = map.count
            map = map.filter { $0.value.novelId != novelId }
            guard map.count != before else { return }
            memoryCacheByScope[scopeKey] = map
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            if map.isEmpty {
                defaults.removeObject(forKey: fullKey)
            } else if let data = try? JSONEncoder().encode(map) {
                defaults.set(data, forKey: fullKey)
            }
        }
    }

    public func removeSeries(
        seriesId: Int,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedNovelId: Int? = nil
    ) {
        guard seriesId > 0, scope.accountStoreReadable else { return }
        let scopeKey = scope.scopeKey
        let fullKey = defaultsKey(for: scopeKey)
        lock.withLock {
            var map = mapUnlocked(for: scopeKey)
            let key = String(seriesId)
            if let expectedNovelId, map[key]?.novelId != expectedNovelId { return }
            guard map.removeValue(forKey: key) != nil else { return }
            memoryCacheByScope[scopeKey] = map
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            if map.isEmpty {
                defaults.removeObject(forKey: fullKey)
            } else if let data = try? JSONEncoder().encode(map) {
                defaults.set(data, forKey: fullKey)
            }
        }
    }

    public func clearAll(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        guard scope.accountStoreReadable else { return }
        let scopeKey = scope.scopeKey
        let fullKey = defaultsKey(for: scopeKey)
        lock.withLock {
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            clearAllEpochByScope[scopeKey] = (clearAllEpochByScope[scopeKey] ?? 0) &+ 1
            deletedNovelVersionByScope.removeValue(forKey: scopeKey)
            memoryCacheByScope[scopeKey] = [:]
            defaults.removeObject(forKey: fullKey)
        }
    }

    public func lastReadEntry(
        forSeriesId seriesId: Int,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> Entry? {
        guard seriesId > 0, scope.accountStoreReadable else { return nil }
        return lock.withLock {
            mapUnlocked(for: scope.scopeKey)[String(seriesId)]
        }
    }

    public func hasAnyEntries(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> Bool {
        guard scope.accountStoreReadable else { return false }
        return lock.withLock {
            !mapUnlocked(for: scope.scopeKey).isEmpty
        }
    }

    /// Attaches the active account scope's `novelSeriesResume` map onto a full backup JSON payload when non-empty.
    public func attachToFullBackupJSON(
        _ payload: Data,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> Data {
        guard scope.accountStoreReadable else { return payload }
        let entries: [String: Entry] = lock.withLock { mapUnlocked(for: scope.scopeKey) }
        guard !entries.isEmpty,
              var root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              let encodedEntries = try? JSONEncoder().encode(entries),
              let entriesJSON = try? JSONSerialization.jsonObject(with: encodedEntries) else {
            return payload
        }
        root["novelSeriesResume"] = entriesJSON
        let opts: JSONSerialization.WritingOptions = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? JSONSerialization.data(withJSONObject: root, options: opts)) ?? payload
    }

    /// Monotonically merges `novelSeriesResume` from an imported full backup JSON strictly into the active `scope`,
    /// never affecting other accounts or downgrading newer local reading timestamps.
    @discardableResult
    public func mergeFromBackupJSONIfPresent(
        _ payload: Data,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> Bool {
        guard scope.accountStoreReadable,
              let root = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any],
              let rawMap = root["novelSeriesResume"],
              JSONSerialization.isValidJSONObject(rawMap),
              let mapData = try? JSONSerialization.data(withJSONObject: rawMap),
              let imported = try? JSONDecoder().decode([String: Entry].self, from: mapData),
              !imported.isEmpty else {
            return false
        }
        let scopeKey = scope.scopeKey
        let fullKey = defaultsKey(for: scopeKey)
        return lock.withLock {
            var current = mapUnlocked(for: scopeKey)
            var didMutate = false
            for (seriesKey, entry) in imported {
                guard let sid = Int(seriesKey), sid > 0, entry.novelId > 0 else { continue }
                if let existing = current[seriesKey], existing.updatedAtMs >= entry.updatedAtMs {
                    continue
                }
                current[seriesKey] = entry
                didMutate = true
            }
            guard didMutate else { return false }
            if current.count > maxEntries {
                let keep = Set(current.sorted { $0.value.updatedAtMs > $1.value.updatedAtMs }.prefix(maxEntries).map(\.key))
                current = current.filter { keep.contains($0.key) }
            }
            memoryCacheByScope[scopeKey] = current
            writeVersionByScope[scopeKey] = (writeVersionByScope[scopeKey] ?? 0) &+ 1
            if let encoded = try? JSONEncoder().encode(current) {
                defaults.set(encoded, forKey: fullKey)
            }
            return true
        }
    }

    /// Waits for queued background JSON flushes to complete (used in deterministic storage tests).
    public func flushPendingWritesForTesting() {
        writeQueue.sync {}
    }

    private func flushDataIfCurrent(_ data: Data, scopeKey: String, expectedVersion: UInt64) {
        let fullKey = defaultsKey(for: scopeKey)
        lock.withLock {
            guard (writeVersionByScope[scopeKey] ?? 0) == expectedVersion else { return }
            defaults.set(data, forKey: fullKey)
        }
    }

    private func mapUnlocked(for scopeKey: String) -> [String: Entry] {
        if let cached = memoryCacheByScope[scopeKey] {
            return cached
        }
        let loaded: [String: Entry]
        if let data = defaults.data(forKey: defaultsKey(for: scopeKey)),
           let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            loaded = decoded
        } else {
            loaded = [:]
        }
        memoryCacheByScope[scopeKey] = loaded
        return loaded
    }
}
