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

// MARK: - Account-Scoped Novel Continue Reading Store (Shared Across iOS / iPadOS & macOS)

/// Strictly account- and DemoMode-scoped novel Continue Reading metadata store with explicit
/// `ClassificationState` (`.unknown` vs `.verified`), monotonic clear epochs, and per-novel deletion
/// versions so delayed reader saves or cancelled detail heals can never resurrect cleared/deleted novels
/// or leak unverified titles/covers across content filters and AI translation routing.
public final class NovelContinueReadingStore: @unchecked Sendable {
    public static let didChangeNotification = Notification.Name("pixap.novelContinueReadingDidChange")
    public static let shared = NovelContinueReadingStore()

    public enum ClassificationState: String, Codable, Equatable, Sendable {
        case unknown
        case verified
    }

    public struct Record: Codable, Equatable, Sendable {
        public struct Tag: Codable, Equatable, Sendable {
            public let name: String
            public let translatedName: String?

            public init(name: String, translatedName: String?) {
                self.name = name
                self.translatedName = translatedName
            }
        }

        public let novelId: Int
        public var userId: Int
        public var title: String
        public var userName: String
        public var coverURL: String
        public var seriesTitle: String
        public var caption: String
        public var xRestrict: Int
        public var isAI: Bool
        public var tags: [Tag]
        public var updatedAtMs: Int64
        public var needsDetailHeal: Bool
        public var classificationState: ClassificationState?

        public init(
            novelId: Int,
            userId: Int,
            title: String,
            userName: String,
            coverURL: String,
            seriesTitle: String,
            caption: String,
            xRestrict: Int,
            isAI: Bool,
            tags: [Tag],
            updatedAtMs: Int64,
            needsDetailHeal: Bool,
            classificationState: ClassificationState?
        ) {
            self.novelId = novelId
            self.userId = userId
            self.title = title
            self.userName = userName
            self.coverURL = coverURL
            self.seriesTitle = seriesTitle
            self.caption = caption
            self.xRestrict = xRestrict
            self.isAI = isAI
            self.tags = tags
            self.updatedAtMs = updatedAtMs
            self.needsDetailHeal = needsDetailHeal
            self.classificationState = classificationState
        }

        public var isClassificationVerified: Bool {
            (classificationState ?? (needsDetailHeal ? .unknown : .verified)) == .verified
        }

        public var requiresCoverOrMetadataHeal: Bool {
            coverURL.isEmpty || coverURL.hasPrefix("/") || needsDetailHeal || !isClassificationVerified
        }

        public static func canonicalRemoteCoverURL(from raw: String?) -> String {
            let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("/"),
                  !trimmed.lowercased().hasPrefix("file://") else {
                return ""
            }
            return trimmed
        }

        public func asFilterNovel() -> PixivNovel {
            PixivNovel(
                id: novelId,
                title: title,
                caption: caption,
                xRestrict: xRestrict,
                imageUrls: PixivImageUrls(squareMedium: coverURL, medium: coverURL, large: coverURL),
                tags: tags.map { PixivTag(name: $0.name, translatedName: $0.translatedName) },
                user: PixivUser(id: userId, name: userName),
                series: PixivNovelSeriesRef(id: nil, title: seriesTitle.isEmpty ? nil : seriesTitle),
                isXRestricted: xRestrict >= 1,
                novelAIType: isAI ? 2 : 1
            )
        }
    }

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let legacyClaimedKey: String
    private let maxStoredEntries: Int

    private var globalClearEpoch: UInt64 = 0
    private var clearEpochByScopeKey: [String: UInt64] = [:]
    private var deletedNovelVersionByScopeKey: [String: [Int: UInt64]] = [:]

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "pixap.home_novel_continue_meta.",
        legacyClaimedKey: String = "pixap.home_novel_continue_meta.legacy_history_claimed",
        maxStoredEntries: Int = 24
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
        self.legacyClaimedKey = legacyClaimedKey
        self.maxStoredEntries = max(1, maxStoredEntries)
    }

    private func storageKey(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> String {
        "\(keyPrefix)\(scope.isDemoMode ? "demo" : "live").\(scope.userId ?? "guest")"
    }

    public func currentClearEpoch(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        let key = storageKey(for: scope)
        return lock.withLock { globalClearEpoch &+ (clearEpochByScopeKey[key] ?? 0) }
    }

    public func currentNovelDeletionVersion(
        novelId: Int,
        for scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> UInt64 {
        let key = storageKey(for: scope)
        return lock.withLock { deletedNovelVersionByScopeKey[key]?[novelId] ?? 0 }
    }

    public func loadRecords(
        for scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        legacyHistoryProvider: (() throws -> [NovelHistoryRecord])? = nil
    ) -> [Record] {
        let key = storageKey(for: scope)
        return lock.withLock {
            loadRecordsLocked(for: scope, key: key, legacyHistoryProvider: legacyHistoryProvider)
        }
    }

    private func loadRecordsLocked(
        for scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        key: String,
        legacyHistoryProvider: (() throws -> [NovelHistoryRecord])?
    ) -> [Record] {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Record].self, from: data) {
            return decoded
        }

        // One-time smooth migration for active real account; only mark claimed AFTER SQLite read + write succeed.
        if !scope.isDemoMode,
           let uid = scope.userId, !uid.isEmpty,
           !defaults.bool(forKey: legacyClaimedKey),
           let legacyHistoryProvider {
            do {
                let allLegacy = try legacyHistoryProvider()
                let migrated: [Record] = Array(allLegacy.prefix(10)).map { item in
                    Record(
                        novelId: item.novelId,
                        userId: item.userId,
                        title: item.title,
                        userName: item.userName,
                        coverURL: Record.canonicalRemoteCoverURL(from: item.pictureUrl),
                        seriesTitle: "",
                        caption: "",
                        xRestrict: 0,
                        isAI: false,
                        tags: [],
                        updatedAtMs: item.time,
                        needsDetailHeal: true,
                        classificationState: .unknown
                    )
                }
                if saveRecordsLocked(migrated, forKey: key), defaults.data(forKey: key) != nil {
                    defaults.set(true, forKey: legacyClaimedKey)
                }
                return migrated
            } catch {
                return []
            }
        }
        return []
    }

    @discardableResult
    public func upsert(
        novel: PixivNovel,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil,
        legacyHistoryProvider: (() throws -> [NovelHistoryRecord])? = nil
    ) -> Bool {
        guard novel.id > 0 else { return false }
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) {
            return false
        }
        let key = storageKey(for: liveScope)
        let saved: Bool = lock.withLock {
            let currentEpoch = globalClearEpoch &+ (clearEpochByScopeKey[key] ?? 0)
            if let expectedClearEpoch, currentEpoch != expectedClearEpoch {
                return false
            }
            let currentDelVer = deletedNovelVersionByScopeKey[key]?[novel.id] ?? 0
            if let expectedNovelDeletionVersion, currentDelVer != expectedNovelDeletionVersion {
                return false
            }
            var records = loadRecordsLocked(for: liveScope, key: key, legacyHistoryProvider: legacyHistoryProvider)
            let remoteMedium = Record.canonicalRemoteCoverURL(from: novel.imageUrls.medium)
            let remoteCover = remoteMedium.isEmpty
                ? Record.canonicalRemoteCoverURL(from: novel.imageUrls.large)
                : remoteMedium
            let record = Record(
                novelId: novel.id,
                userId: novel.user.id,
                title: novel.title,
                userName: novel.user.name,
                coverURL: remoteCover,
                seriesTitle: novel.series.title ?? "",
                caption: novel.caption,
                xRestrict: novel.xRestrict,
                isAI: novel.isAI,
                tags: novel.tags.map { Record.Tag(name: $0.name, translatedName: $0.translatedName) },
                updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                needsDetailHeal: remoteCover.isEmpty,
                classificationState: .verified
            )
            records.removeAll { $0.novelId == novel.id }
            records.insert(record, at: 0)
            if records.count > maxStoredEntries {
                records = Array(records.prefix(maxStoredEntries))
            }
            return saveRecordsLocked(records, forKey: key)
        }
        if saved {
            postDidChange()
        }
        return saved
    }

    @discardableResult
    public func applyHealedNovel(
        _ novel: PixivNovel,
        liveScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil
    ) -> Bool {
        guard liveScope.matchesActiveSession(expectedScope) else { return false }
        let key = storageKey(for: liveScope)
        let updated: Bool = lock.withLock {
            let currentEpoch = globalClearEpoch &+ (clearEpochByScopeKey[key] ?? 0)
            if let expectedClearEpoch, currentEpoch != expectedClearEpoch {
                return false
            }
            let currentDelVer = deletedNovelVersionByScopeKey[key]?[novel.id] ?? 0
            if let expectedNovelDeletionVersion, currentDelVer != expectedNovelDeletionVersion {
                return false
            }
            var records = loadRecordsLocked(for: liveScope, key: key, legacyHistoryProvider: nil)
            guard let idx = records.firstIndex(where: { $0.novelId == novel.id }) else { return false }
            let remoteMedium = Record.canonicalRemoteCoverURL(from: novel.imageUrls.medium)
            let remoteCover = remoteMedium.isEmpty
                ? Record.canonicalRemoteCoverURL(from: novel.imageUrls.large)
                : remoteMedium
            records[idx].userId = novel.user.id
            records[idx].title = novel.title
            records[idx].userName = novel.user.name
            if !remoteCover.isEmpty {
                records[idx].coverURL = remoteCover
            }
            records[idx].seriesTitle = novel.series.title ?? ""
            records[idx].caption = novel.caption
            records[idx].xRestrict = novel.xRestrict
            records[idx].isAI = novel.isAI
            records[idx].tags = novel.tags.map { Record.Tag(name: $0.name, translatedName: $0.translatedName) }
            records[idx].needsDetailHeal = false
            records[idx].classificationState = .verified
            return saveRecordsLocked(records, forKey: key)
        }
        if updated {
            postDidChange()
        }
        return updated
    }

    public func remove(
        novelId: Int,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        legacyHistoryProvider: (() throws -> [NovelHistoryRecord])? = nil
    ) {
        guard novelId > 0 else { return }
        let key = storageKey(for: scope)
        lock.withLock {
            var perNovel = deletedNovelVersionByScopeKey[key] ?? [:]
            perNovel[novelId] = (perNovel[novelId] ?? 0) &+ 1
            deletedNovelVersionByScopeKey[key] = perNovel
            var records = loadRecordsLocked(for: scope, key: key, legacyHistoryProvider: legacyHistoryProvider)
            let before = records.count
            records.removeAll { $0.novelId == novelId }
            if records.count != before {
                _ = saveRecordsLocked(records, forKey: key)
            }
        }
        postDidChange()
    }

    /// Clears Continue Reading records. When `clearAllScopes == true` (matching global `NovelHistoryStore.deleteAll()`),
    /// clears every persisted scope key and bumps `globalClearEpoch` so SQLite history and Continue Reading stay 1:1 aligned.
    public func clearAll(
        scope: AuthSessionManager.ActiveAccountScopeSnapshot,
        clearAllScopes: Bool = false
    ) {
        let currentKey = storageKey(for: scope)
        lock.withLock {
            if clearAllScopes {
                globalClearEpoch &+= 1
                let allKeys = defaults.dictionaryRepresentation().keys.filter {
                    $0.hasPrefix(keyPrefix) && $0 != legacyClaimedKey
                }
                for existingKey in allKeys {
                    _ = saveRecordsLocked([], forKey: existingKey)
                }
                _ = saveRecordsLocked([], forKey: currentKey)
                defaults.set(true, forKey: legacyClaimedKey)
            } else {
                clearEpochByScopeKey[currentKey, default: 0] &+= 1
                _ = saveRecordsLocked([], forKey: currentKey)
                if !scope.isDemoMode, let uid = scope.userId, !uid.isEmpty {
                    defaults.set(true, forKey: legacyClaimedKey)
                }
            }
        }
        postDidChange()
    }

    @discardableResult
    private func saveRecordsLocked(_ records: [Record], forKey key: String) -> Bool {
        guard let data = try? JSONEncoder().encode(records) else { return false }
        defaults.set(data, forKey: key)
        return true
    }

    private func postDidChange() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        } else {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
            }
        }
    }
}
