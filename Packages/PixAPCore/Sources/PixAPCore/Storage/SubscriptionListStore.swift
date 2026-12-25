import Foundation

// MARK: - Account- & DemoMode-Isolated Subscription Lists SQLite Store (`subscription_lists.db`, WAL + FULL)

/// Strictly account- and DemoMode-isolated persistence store for user Subscription Lists.
/// Invariant: querying an account's lists always guarantees at least one default list exists
/// (auto-creating an empty default list on first launch or after deleting all lists).
public final class SubscriptionListStore: @unchecked Sendable {
    public static let filename = "subscription_lists.db"

    private let path: String
    private let lock = NSLock()
    private var database: SQLiteConnection?
    private var isRetired = false
    private var coverInvalidationEpoch: UInt64 = 0

    public func currentCoverEpoch() -> UInt64 {
        lock.withLock { coverInvalidationEpoch }
    }

    public init(locations: StorageLocations) {
        self.path = locations.databaseDirectory.appendingPathComponent(Self.filename).path
    }

    public init(path: String) {
        self.path = path
    }

    public func close() {
        lock.withLock {
            database?.close()
            database = nil
        }
    }

    public func retire() {
        lock.withLock {
            isRetired = true
            database?.close()
            database = nil
        }
    }

    private func openDatabaseLocked() throws -> SQLiteConnection {
        if isRetired {
            throw NSError(
                domain: "PixAPCore.SubscriptionListStore",
                code: 410,
                userInfo: [NSLocalizedDescriptionKey: "SubscriptionListStore has been retired"]
            )
        }
        if let database { return database }
        let db = try SQLiteConnection(path: path, journalPolicy: .walFull)
        try db.transaction {
            try db.execute("""
                CREATE TABLE IF NOT EXISTS subscription_lists (
                    account_key TEXT NOT NULL,
                    list_id TEXT NOT NULL,
                    sort_order INTEGER NOT NULL DEFAULT 0,
                    updated_at_ms INTEGER NOT NULL DEFAULT 0,
                    payload_json TEXT NOT NULL,
                    PRIMARY KEY (account_key, list_id)
                );
            """)
            try db.execute("""
                CREATE INDEX IF NOT EXISTS idx_subscription_lists_account_order
                ON subscription_lists(account_key, sort_order, updated_at_ms);
            """)
            try db.execute("""
                CREATE TABLE IF NOT EXISTS subscription_lists_meta (
                    meta_key TEXT PRIMARY KEY,
                    meta_value TEXT NOT NULL
                );
            """)
        }
        self.database = db
        return db
    }

    private static func normalizedAccountKey(_ key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? BrowsingStatsAccountScope.guestKey : trimmed
    }

    private static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private static func encodeList(_ list: SubscriptionList) throws -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(list)
        guard let str = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "PixAPCore.SubscriptionListStore", code: 500, userInfo: [NSLocalizedDescriptionKey: "UTF-8 encode failed"])
        }
        return str
    }

    private static func decodeList(_ json: String) -> SubscriptionList? {
        guard let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(SubscriptionList.self, from: data)
    }

    private static func sanitizeImportedList(_ raw: SubscriptionList, fallbackName: String, sortOrder: Int) -> SubscriptionList {
        let cleanTags = SubscriptionList.deduplicatedTags(
            raw.tags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
        )
        let cappedTags = Array(cleanTags.prefix(SubscriptionListLimits.maxSourcesPerList))
        let remainingSlots = max(0, SubscriptionListLimits.maxSourcesPerList - cappedTags.count)
        let cleanCreators = SubscriptionList.deduplicatedCreators(
            raw.creators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
        )
        let cappedCreators = Array(cleanCreators.prefix(remainingSlots))
        let cleanFilter = SubscriptionFilterConfig(
            tagMatchMode: raw.filter.tagMatchMode,
            mustIncludeKeywords: raw.filter.mustIncludeKeywords,
            minBookmarks: raw.filter.minBookmarks,
            aiFilterType: raw.filter.aiFilterType,
            dateRange: raw.filter.dateRange,
            searchTarget: raw.filter.searchTarget
        )
        let trimmedName = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? fallbackName : trimmedName
        let isEmpty = cappedTags.isEmpty && cappedCreators.isEmpty
        return SubscriptionList(
            id: raw.id,
            name: resolvedName,
            mode: raw.mode,
            tags: cappedTags,
            creators: cappedCreators,
            blockedKeywords: raw.blockedKeywords,
            filter: cleanFilter,
            coverURLs: isEmpty ? [] : SubscriptionList.sanitizedCoverURLs(raw.coverURLs),
            coverUpdatedAtMs: isEmpty ? 0 : raw.coverUpdatedAtMs,
            isPinnedToMacSidebar: raw.isPinnedToMacSidebar,
            sortOrder: sortOrder,
            isDefaultSeed: raw.isDefaultSeed,
            createdAtMs: raw.createdAtMs,
            updatedAtMs: raw.updatedAtMs
        )
    }

    private func fetchRawListsLocked(db: SQLiteConnection, accountKey: String) throws -> [SubscriptionList] {
        let rows = try db.query(
            """
            SELECT payload_json FROM subscription_lists
            WHERE account_key = ?
            ORDER BY sort_order ASC, updated_at_ms ASC;
            """,
            params: [.text(accountKey)]
        )
        return rows.compactMap { row in
            guard let json = row.string("payload_json") else { return nil }
            return Self.decodeList(json)
        }
    }

    private func upsertListLocked(db: SQLiteConnection, accountKey: String, list: SubscriptionList) throws {
        let json = try Self.encodeList(list)
        try db.execute(
            """
            INSERT INTO subscription_lists (account_key, list_id, sort_order, updated_at_ms, payload_json)
            VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(account_key, list_id) DO UPDATE SET
                sort_order = excluded.sort_order,
                updated_at_ms = excluded.updated_at_ms,
                payload_json = excluded.payload_json;
            """,
            params: [
                .text(accountKey),
                .text(list.id.uuidString),
                .int(Int64(list.sortOrder)),
                .int(list.updatedAtMs),
                .text(json),
            ]
        )
    }

    private func ensureDefaultListLocked(
        db: SQLiteConnection,
        accountKey: String,
        defaultListName: String
    ) throws -> [SubscriptionList] {
        let existing = try fetchRawListsLocked(db: db, accountKey: accountKey)
        if !existing.isEmpty {
            return existing
        }
        let now = Self.nowMs()
        let fallbackName = defaultListName.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = SubscriptionList(
            id: UUID(),
            name: fallbackName.isEmpty ? "默认清单" : fallbackName,
            mode: .illust,
            tags: [],
            creators: [],
            blockedKeywords: [],
            filter: SubscriptionFilterConfig(),
            coverURLs: [],
            coverUpdatedAtMs: 0,
            isPinnedToMacSidebar: false,
            sortOrder: 0,
            isDefaultSeed: true,
            createdAtMs: now,
            updatedAtMs: now
        )
        try upsertListLocked(db: db, accountKey: accountKey, list: list)
        return [list]
    }

    // MARK: - Queries

    public func lists(
        forAccountKey accountKey: String,
        defaultListName: String = "默认清单"
    ) throws -> [SubscriptionList] {
        let key = Self.normalizedAccountKey(accountKey)
        return try lock.withLock {
            let db = try openDatabaseLocked()
            // Fast read-only path avoids opening a write transaction & fsync on every query.
            let existing = try fetchRawListsLocked(db: db, accountKey: key)
            if !existing.isEmpty {
                return existing
            }
            return try db.transaction {
                try ensureDefaultListLocked(db: db, accountKey: key, defaultListName: defaultListName)
            }
        }
    }

    public func list(id: UUID, forAccountKey accountKey: String) throws -> SubscriptionList? {
        let key = Self.normalizedAccountKey(accountKey)
        return try lock.withLock {
            let db = try openDatabaseLocked()
            let rows = try db.query(
                "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                params: [.text(key), .text(id.uuidString)]
            )
            guard let json = rows.first?.string("payload_json") else { return nil }
            return Self.decodeList(json)
        }
    }

    /// True iff the account currently has exactly 1 list and it contains zero tags and zero creators
    /// (used to render the onboarding guide in both Dynamic -> Subscriptions and Me -> Subscription Lists).
    public func isSingleEmptyDefaultList(
        forAccountKey accountKey: String,
        defaultListName: String = "默认清单"
    ) throws -> Bool {
        let all = try lists(forAccountKey: accountKey, defaultListName: defaultListName)
        return all.count == 1 && all[0].isEmptySources
    }

    /// Returns deduplicated tags present in all OTHER lists of this account (for Tag Picker's "在其他清单中" section).
    public func tagsFromOtherLists(
        excludingListId: UUID?,
        forAccountKey accountKey: String
    ) throws -> [SubscriptionTagItem] {
        let key = Self.normalizedAccountKey(accountKey)
        let all: [SubscriptionList] = try lock.withLock {
            let db = try openDatabaseLocked()
            return try fetchRawListsLocked(db: db, accountKey: key)
        }
        var seen = Set<String>()
        var result: [SubscriptionTagItem] = []
        for list in all where list.id != excludingListId {
            for tag in list.tags {
                if seen.insert(tag.id).inserted {
                    result.append(tag)
                }
            }
        }
        return result
    }

    // MARK: - Mutations

    /// Computes the next unused untitled name (`未命名清单 (1)`, `未命名清单 (2)`, ...).
    public static func nextUntitledName(prefix: String = "未命名清单", existingNames: [String]) -> String {
        let normalizedExisting = Set(existingNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let base = prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名清单" : prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        var index = 1
        while true {
            let candidate = "\(base) (\(index))"
            if !normalizedExisting.contains(candidate) {
                return candidate
            }
            index += 1
        }
    }

    /// Builds an in-memory unsaved draft list (computes `未命名清单 (N)` and validates account/source limits
    /// without inserting any row into SQLite until the user explicitly taps Save).
    public func makePendingNewList(
        forAccountKey accountKey: String,
        name: String? = nil,
        untitledPrefix: String = "未命名清单",
        mode: SubscriptionListMode = .illust,
        initialTags: [SubscriptionTagItem] = [],
        initialCreators: [SubscriptionCreatorItem] = [],
        initialFilter: SubscriptionFilterConfig = SubscriptionFilterConfig(),
        defaultListName: String = "默认清单"
    ) throws -> SubscriptionList {
        let existing = try lists(forAccountKey: accountKey, defaultListName: defaultListName)
        guard existing.count < SubscriptionListLimits.maxListsPerAccount else {
            throw SubscriptionListStoreError.listLimitReached(max: SubscriptionListLimits.maxListsPerAccount)
        }
        let cleanTags = SubscriptionList.deduplicatedTags(
            initialTags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
        )
        let cleanCreators = SubscriptionList.deduplicatedCreators(
            initialCreators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
        )
        if cleanTags.count + cleanCreators.count > SubscriptionListLimits.maxSourcesPerList {
            throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
        }
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName = trimmedName.isEmpty
            ? Self.nextUntitledName(prefix: untitledPrefix, existingNames: existing.map(\.name))
            : trimmedName
        let now = Self.nowMs()
        return SubscriptionList(
            id: UUID(),
            name: resolvedName,
            mode: mode,
            tags: cleanTags,
            creators: cleanCreators,
            blockedKeywords: [],
            filter: initialFilter,
            coverURLs: [],
            coverUpdatedAtMs: 0,
            isPinnedToMacSidebar: false,
            sortOrder: (existing.map(\.sortOrder).max() ?? -1) + 1,
            isDefaultSeed: false,
            createdAtMs: now,
            updatedAtMs: now
        )
    }

    /// Persists a previously prepared unsaved draft list atomically when the user confirms Save.
    @discardableResult
    public func insertNewList(
        _ draft: SubscriptionList,
        forAccountKey accountKey: String,
        defaultListName: String = "默认清单"
    ) throws -> SubscriptionList {
        let key = Self.normalizedAccountKey(accountKey)
        let cleanTags = SubscriptionList.deduplicatedTags(
            draft.tags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
        )
        let cleanCreators = SubscriptionList.deduplicatedCreators(
            draft.creators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
        )
        if cleanTags.count + cleanCreators.count > SubscriptionListLimits.maxSourcesPerList {
            throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
        }
        let persisted: SubscriptionList = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let existing = try ensureDefaultListLocked(db: db, accountKey: key, defaultListName: defaultListName)
                guard existing.count < SubscriptionListLimits.maxListsPerAccount else {
                    throw SubscriptionListStoreError.listLimitReached(max: SubscriptionListLimits.maxListsPerAccount)
                }
                let existingIds = Set(existing.map(\.id))
                let resolvedId = existingIds.contains(draft.id) ? UUID() : draft.id
                let nextOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
                let now = Self.nowMs()
                let trimmedName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = defaultListName.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanFilter = SubscriptionFilterConfig(
                    tagMatchMode: draft.filter.tagMatchMode,
                    mustIncludeKeywords: draft.filter.mustIncludeKeywords,
                    minBookmarks: draft.filter.minBookmarks,
                    aiFilterType: draft.filter.aiFilterType,
                    dateRange: draft.filter.dateRange,
                    searchTarget: draft.filter.searchTarget
                )
                let isEmptySources = cleanTags.isEmpty && cleanCreators.isEmpty
                let list = SubscriptionList(
                    id: resolvedId,
                    name: trimmedName.isEmpty ? (fallback.isEmpty ? "默认清单" : fallback) : trimmedName,
                    mode: draft.mode,
                    tags: cleanTags,
                    creators: cleanCreators,
                    blockedKeywords: SubscriptionFilterConfig.sanitizedKeywords(draft.blockedKeywords),
                    filter: cleanFilter,
                    coverURLs: isEmptySources ? [] : SubscriptionList.sanitizedCoverURLs(draft.coverURLs),
                    coverUpdatedAtMs: isEmptySources ? 0 : draft.coverUpdatedAtMs,
                    isPinnedToMacSidebar: draft.isPinnedToMacSidebar,
                    sortOrder: nextOrder,
                    isDefaultSeed: false,
                    createdAtMs: now,
                    updatedAtMs: now
                )
                try upsertListLocked(db: db, accountKey: key, list: list)
                return list
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        return persisted
    }

    @discardableResult
    public func createList(
        forAccountKey accountKey: String,
        name: String? = nil,
        untitledPrefix: String = "未命名清单",
        mode: SubscriptionListMode = .illust,
        initialTags: [SubscriptionTagItem] = [],
        initialCreators: [SubscriptionCreatorItem] = [],
        defaultListName: String = "默认清单"
    ) throws -> SubscriptionList {
        let key = Self.normalizedAccountKey(accountKey)
        let cleanTags = SubscriptionList.deduplicatedTags(
            initialTags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
        )
        let cleanCreators = SubscriptionList.deduplicatedCreators(
            initialCreators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
        )
        if cleanTags.count + cleanCreators.count > SubscriptionListLimits.maxSourcesPerList {
            throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
        }

        let created: SubscriptionList = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let existing = try ensureDefaultListLocked(db: db, accountKey: key, defaultListName: defaultListName)
                guard existing.count < SubscriptionListLimits.maxListsPerAccount else {
                    throw SubscriptionListStoreError.listLimitReached(max: SubscriptionListLimits.maxListsPerAccount)
                }
                let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let resolvedName = trimmedName.isEmpty
                    ? Self.nextUntitledName(prefix: untitledPrefix, existingNames: existing.map(\.name))
                    : trimmedName
                let nextOrder = (existing.map(\.sortOrder).max() ?? -1) + 1
                let now = Self.nowMs()
                let list = SubscriptionList(
                    id: UUID(),
                    name: resolvedName,
                    mode: mode,
                    tags: cleanTags,
                    creators: cleanCreators,
                    blockedKeywords: [],
                    filter: SubscriptionFilterConfig(),
                    coverURLs: [],
                    coverUpdatedAtMs: 0,
                    isPinnedToMacSidebar: false,
                    sortOrder: nextOrder,
                    isDefaultSeed: false,
                    createdAtMs: now,
                    updatedAtMs: now
                )
                try upsertListLocked(db: db, accountKey: key, list: list)
                return list
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        return created
    }

    @discardableResult
    public func updateList(
        _ list: SubscriptionList,
        forAccountKey accountKey: String,
        defaultListName: String = "默认清单"
    ) throws -> SubscriptionList {
        let key = Self.normalizedAccountKey(accountKey)
        var sanitized = list
        sanitized.tags = SubscriptionList.deduplicatedTags(
            list.tags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
        )
        sanitized.creators = SubscriptionList.deduplicatedCreators(
            list.creators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
        )
        if sanitized.sourceCount > SubscriptionListLimits.maxSourcesPerList {
            throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
        }
        sanitized.blockedKeywords = SubscriptionFilterConfig.sanitizedKeywords(list.blockedKeywords)
        sanitized.filter = SubscriptionFilterConfig(
            tagMatchMode: list.filter.tagMatchMode,
            mustIncludeKeywords: list.filter.mustIncludeKeywords,
            minBookmarks: list.filter.minBookmarks,
            aiFilterType: list.filter.aiFilterType,
            dateRange: list.filter.dateRange,
            searchTarget: list.filter.searchTarget
        )
        sanitized.coverURLs = SubscriptionList.sanitizedCoverURLs(list.coverURLs)
        if sanitized.isEmptySources {
            sanitized.coverURLs = []
            sanitized.coverUpdatedAtMs = 0
        }
        let trimmedName = sanitized.name.trimmingCharacters(in: .whitespacesAndNewlines)
        sanitized.updatedAtMs = Self.nowMs()

        let committed: SubscriptionList = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(sanitized.id.uuidString)]
                )
                guard let oldJson = rows.first?.string("payload_json"),
                      let old = Self.decodeList(oldJson) else {
                    throw SubscriptionListStoreError.listNotFound
                }
                if trimmedName.isEmpty {
                    let oldTrimmed = old.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let fallback = defaultListName.trimmingCharacters(in: .whitespacesAndNewlines)
                    sanitized.name = oldTrimmed.isEmpty ? (fallback.isEmpty ? "默认清单" : fallback) : oldTrimmed
                } else {
                    sanitized.name = trimmedName
                }
                // Preserve cached covers only when safe; clear stale covers immediately whenever
                // mode changes, sources are removed, or filters/blocked words change so muted/removed works never linger.
                let removedTag = !Set(old.tags.map(\.id)).isSubset(of: Set(sanitized.tags.map(\.id)))
                let removedCreator = !Set(old.creators.map(\.userId)).isSubset(of: Set(sanitized.creators.map(\.userId)))
                let tightenedAllTags = sanitized.filter.tagMatchMode == .all && sanitized.tags != old.tags
                let filterOrBlockChanged = old.filter != sanitized.filter || old.blockedKeywords != sanitized.blockedKeywords
                if sanitized.isEmptySources || old.mode != sanitized.mode || removedTag || removedCreator || tightenedAllTags || filterOrBlockChanged {
                    sanitized.coverURLs = []
                    sanitized.coverUpdatedAtMs = 0
                } else if old.tags != sanitized.tags || old.creators != sanitized.creators {
                    // Only new OR sources were added; keep existing covers as placeholder and lift cooldown.
                    sanitized.coverURLs = old.coverURLs
                    sanitized.coverUpdatedAtMs = 0
                } else {
                    sanitized.coverURLs = old.coverURLs
                    sanitized.coverUpdatedAtMs = old.coverUpdatedAtMs
                }
                try upsertListLocked(db: db, accountKey: key, list: sanitized)
                return sanitized
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        return committed
    }

    @discardableResult
    public func addTag(
        _ tag: SubscriptionTagItem,
        toListId listId: UUID,
        forAccountKey accountKey: String
    ) throws -> (list: SubscriptionList, added: Bool) {
        let trimmed = tag.rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SubscriptionListStoreError.emptyTagName }
        let cleanTag = SubscriptionTagItem(rawName: trimmed, displayName: tag.displayName)
        let key = Self.normalizedAccountKey(accountKey)

        let outcome: (list: SubscriptionList, added: Bool, didMutate: Bool) = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(listId.uuidString)]
                )
                guard let json = rows.first?.string("payload_json"),
                      var list = Self.decodeList(json) else {
                    throw SubscriptionListStoreError.listNotFound
                }
                if let existingIdx = list.tags.firstIndex(where: { $0.id == cleanTag.id }) {
                    if let newDisplay = cleanTag.displayName, list.tags[existingIdx].displayName != newDisplay {
                        list.tags[existingIdx].displayName = newDisplay
                        list.updatedAtMs = Self.nowMs()
                        try upsertListLocked(db: db, accountKey: key, list: list)
                        return (list, false, true)
                    }
                    return (list, false, false)
                }
                guard list.sourceCount < SubscriptionListLimits.maxSourcesPerList else {
                    throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
                }
                let hadTagsBefore = !list.tags.isEmpty
                list.tags.append(cleanTag)
                if list.filter.tagMatchMode == .all && hadTagsBefore {
                    list.coverURLs = []
                }
                list.coverUpdatedAtMs = 0
                list.updatedAtMs = Self.nowMs()
                try upsertListLocked(db: db, accountKey: key, list: list)
                return (list, true, true)
            }
        }
        if outcome.didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
        return (outcome.list, outcome.added)
    }

    @discardableResult
    public func addCreator(
        _ creator: SubscriptionCreatorItem,
        toListId listId: UUID,
        forAccountKey accountKey: String
    ) throws -> (list: SubscriptionList, added: Bool) {
        guard creator.userId > 0 else { throw SubscriptionListStoreError.invalidCreatorId }
        let cleanCreator = SubscriptionCreatorItem(userId: creator.userId, name: creator.name, avatarURL: creator.avatarURL)
        let key = Self.normalizedAccountKey(accountKey)

        let outcome: (list: SubscriptionList, added: Bool, didMutate: Bool) = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(listId.uuidString)]
                )
                guard let json = rows.first?.string("payload_json"),
                      var list = Self.decodeList(json) else {
                    throw SubscriptionListStoreError.listNotFound
                }
                if let existingIdx = list.creators.firstIndex(where: { $0.userId == cleanCreator.userId }) {
                    var changed = false
                    if !cleanCreator.name.isEmpty && cleanCreator.name != "ID \(cleanCreator.userId)" && list.creators[existingIdx].name != cleanCreator.name {
                        list.creators[existingIdx].name = cleanCreator.name
                        changed = true
                    }
                    if let avatar = cleanCreator.avatarURL, list.creators[existingIdx].avatarURL != avatar {
                        list.creators[existingIdx].avatarURL = avatar
                        changed = true
                    }
                    if changed {
                        list.updatedAtMs = Self.nowMs()
                        try upsertListLocked(db: db, accountKey: key, list: list)
                    }
                    return (list, false, changed)
                }
                guard list.sourceCount < SubscriptionListLimits.maxSourcesPerList else {
                    throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
                }
                list.creators.append(cleanCreator)
                list.coverUpdatedAtMs = 0
                list.updatedAtMs = Self.nowMs()
                try upsertListLocked(db: db, accountKey: key, list: list)
                return (list, true, true)
            }
        }
        if outcome.didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
        return (outcome.list, outcome.added)
    }

    /// Atomically enriches an existing creator's display name / avatar ONLY if the creator is still
    /// present in `listId` (never resurrects a creator the user removed while network enrichment was in flight).
    @discardableResult
    public func updateCreatorMetadataIfPresent(
        _ creator: SubscriptionCreatorItem,
        inListId listId: UUID,
        forAccountKey accountKey: String
    ) throws -> Bool {
        guard creator.userId > 0 else { return false }
        let cleanCreator = SubscriptionCreatorItem(userId: creator.userId, name: creator.name, avatarURL: creator.avatarURL)
        let key = Self.normalizedAccountKey(accountKey)

        let didMutate: Bool = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(listId.uuidString)]
                )
                guard let json = rows.first?.string("payload_json"),
                      var list = Self.decodeList(json),
                      let idx = list.creators.firstIndex(where: { $0.userId == cleanCreator.userId }) else {
                    return false
                }
                var changed = false
                if !cleanCreator.name.isEmpty && cleanCreator.name != "ID \(cleanCreator.userId)" && list.creators[idx].name != cleanCreator.name {
                    list.creators[idx].name = cleanCreator.name
                    changed = true
                }
                if let avatar = cleanCreator.avatarURL, list.creators[idx].avatarURL != avatar {
                    list.creators[idx].avatarURL = avatar
                    changed = true
                }
                if changed {
                    list.updatedAtMs = Self.nowMs()
                    try upsertListLocked(db: db, accountKey: key, list: list)
                }
                return changed
            }
        }
        if didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
        return didMutate
    }

    /// Deletes one or more lists (default list included). If the account becomes empty,
    /// atomically recreates a fresh empty default list inside the same transaction.
    @discardableResult
    public func deleteLists(
        ids: Set<UUID>,
        forAccountKey accountKey: String,
        defaultListName: String = "默认清单"
    ) throws -> [SubscriptionList] {
        guard !ids.isEmpty else {
            return try lists(forAccountKey: accountKey, defaultListName: defaultListName)
        }
        let key = Self.normalizedAccountKey(accountKey)
        let remaining: [SubscriptionList] = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                for id in ids {
                    try db.execute(
                        "DELETE FROM subscription_lists WHERE account_key = ? AND list_id = ?;",
                        params: [.text(key), .text(id.uuidString)]
                    )
                }
                let after = try ensureDefaultListLocked(db: db, accountKey: key, defaultListName: defaultListName)
                var reindexed: [SubscriptionList] = []
                for (idx, var item) in after.enumerated() {
                    if item.sortOrder != idx {
                        item.sortOrder = idx
                        try upsertListLocked(db: db, accountKey: key, list: item)
                    }
                    reindexed.append(item)
                }
                return reindexed
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        return remaining
    }

    /// Clears every subscription list for an account (Preferences -> "隐藏并清空订阅清单").
    /// Subsequent reads recreate a fresh empty default list.
    public func clearAllLists(forAccountKey accountKey: String) throws {
        let key = Self.normalizedAccountKey(accountKey)
        try lock.withLock {
            let db = try openDatabaseLocked()
            _ = try db.transaction {
                try db.execute(
                    "DELETE FROM subscription_lists WHERE account_key = ?;",
                    params: [.text(key)]
                )
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
    }

    public func reorderLists(orderedIds: [UUID], forAccountKey accountKey: String) throws {
        let key = Self.normalizedAccountKey(accountKey)
        let didMutate: Bool = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let existing = try fetchRawListsLocked(db: db, accountKey: key)
                let byId = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
                var ordered: [SubscriptionList] = []
                var seen = Set<UUID>()
                for id in orderedIds where seen.insert(id).inserted {
                    if let item = byId[id] { ordered.append(item) }
                }
                for item in existing where seen.insert(item.id).inserted {
                    ordered.append(item)
                }
                var changed = false
                for (idx, var item) in ordered.enumerated() where item.sortOrder != idx {
                    item.sortOrder = idx
                    item.updatedAtMs = Self.nowMs()
                    try upsertListLocked(db: db, accountKey: key, list: item)
                    changed = true
                }
                return changed
            }
        }
        if didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
    }

    @discardableResult
    public func setPinnedToMacSidebar(
        _ pinned: Bool,
        listId: UUID,
        forAccountKey accountKey: String
    ) throws -> SubscriptionList {
        let key = Self.normalizedAccountKey(accountKey)
        let outcome: (list: SubscriptionList, didMutate: Bool) = try lock.withLock {
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(listId.uuidString)]
                )
                guard let json = rows.first?.string("payload_json"),
                      var list = Self.decodeList(json) else {
                    throw SubscriptionListStoreError.listNotFound
                }
                if list.isPinnedToMacSidebar != pinned {
                    list.isPinnedToMacSidebar = pinned
                    list.updatedAtMs = Self.nowMs()
                    try upsertListLocked(db: db, accountKey: key, list: list)
                    return (list, true)
                }
                return (list, false)
            }
        }
        if outcome.didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
        return outcome.list
    }

    /// Clears cached cover thumbnails across an account (e.g. when global mute/NSFW rules tighten)
    /// so previously cached covers never skip updated content filters.
    public func invalidateCachedCovers(forAccountKey accountKey: String) throws {
        let key = Self.normalizedAccountKey(accountKey)
        let didMutate: Bool = try lock.withLock {
            coverInvalidationEpoch &+= 1
            let db = try openDatabaseLocked()
            return try db.transaction {
                let existing = try fetchRawListsLocked(db: db, accountKey: key)
                var changed = false
                for var item in existing where !item.coverURLs.isEmpty || item.coverUpdatedAtMs != 0 {
                    item.coverURLs = []
                    item.coverUpdatedAtMs = 0
                    try upsertListLocked(db: db, accountKey: key, list: item)
                    changed = true
                }
                return changed
            }
        }
        if didMutate {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
    }

    /// Cautiously caches up to 4 cover URLs strictly after an actual browse/preview fetch.
    /// Guards against stale async writers via `expectedSignature` and `expectedCoverEpoch`, avoids churn
    /// within the cooldown window, and supports clearing stale covers when a settled fetch returns zero safe candidates.
    @discardableResult
    public func updateCoverURLsIfEligible(
        listId: UUID,
        forAccountKey accountKey: String,
        candidateURLs: [String],
        expectedSignature: SubscriptionListContentSignature? = nil,
        expectedCoverEpoch: UInt64? = nil,
        allowClearWhenEmpty: Bool = false,
        force: Bool = false,
        now: Date = Date()
    ) throws -> Bool {
        let sanitized = SubscriptionList.sanitizedCoverURLs(candidateURLs)
        if sanitized.isEmpty && !allowClearWhenEmpty { return false }
        let key = Self.normalizedAccountKey(accountKey)
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let cooldownMs = Int64(SubscriptionListLimits.coverRefreshCooldownSeconds * 1000)

        let didWrite: Bool = try lock.withLock {
            if let expectedCoverEpoch, expectedCoverEpoch != coverInvalidationEpoch {
                return false
            }
            let db = try openDatabaseLocked()
            return try db.transaction {
                let rows = try db.query(
                    "SELECT payload_json FROM subscription_lists WHERE account_key = ? AND list_id = ? LIMIT 1;",
                    params: [.text(key), .text(listId.uuidString)]
                )
                guard let json = rows.first?.string("payload_json"),
                      var list = Self.decodeList(json),
                      !list.isEmptySources else {
                    return false
                }
                if let expectedSignature, list.contentSignature != expectedSignature {
                    return false
                }
                if sanitized.isEmpty {
                    guard allowClearWhenEmpty, !list.coverURLs.isEmpty else { return false }
                    list.coverURLs = []
                    list.coverUpdatedAtMs = 0
                    try upsertListLocked(db: db, accountKey: key, list: list)
                    return true
                }
                let hasQuadCover = list.coverURLs.count >= SubscriptionListLimits.maxCoverURLs
                let withinCooldown = list.coverUpdatedAtMs > 0 && (nowMs - list.coverUpdatedAtMs) < cooldownMs
                let upgradingCount = sanitized.count > list.coverURLs.count
                // Do not downgrade an intact 4-grid collage to <4 URLs on a partial snapshot unless sources changed (`coverUpdatedAtMs == 0`) or `force`.
                if hasQuadCover && !force && list.coverUpdatedAtMs > 0 && sanitized.count < SubscriptionListLimits.maxCoverURLs {
                    return false
                }
                guard force || (!hasQuadCover && upgradingCount) || !withinCooldown || list.coverURLs.isEmpty else {
                    return false
                }
                guard list.coverURLs != sanitized else {
                    return false
                }
                list.coverURLs = sanitized
                list.coverUpdatedAtMs = nowMs
                try upsertListLocked(db: db, accountKey: key, list: list)
                return true
            }
        }
        if didWrite {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
        return didWrite
    }

    // MARK: - Backup Export / Import

    public func exportJSON() throws -> Data {
        let snapshot: SubscriptionListsBackupSnapshot = try lock.withLock {
            let db = try openDatabaseLocked()
            let rows = try db.query(
                """
                SELECT account_key, payload_json FROM subscription_lists
                ORDER BY account_key ASC, sort_order ASC, updated_at_ms ASC;
                """
            )
            var grouped: [String: [SubscriptionList]] = [:]
            for row in rows {
                guard let acc = row.string("account_key"),
                      let json = row.string("payload_json"),
                      let list = Self.decodeList(json) else {
                    throw SubscriptionListStoreError.corruptedStoredData
                }
                grouped[acc, default: []].append(list)
            }
            let accounts = grouped.keys.sorted().map {
                SubscriptionListsBackupSnapshot.AccountLists(accountKey: $0, lists: grouped[$0] ?? [])
            }
            return SubscriptionListsBackupSnapshot(accounts: accounts)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(snapshot)
    }

    public func importJSON(_ data: Data, defaultListName: String = "默认清单") throws {
        let snapshot = try JSONDecoder().decode(SubscriptionListsBackupSnapshot.self, from: data)
        guard snapshot.backupFormat == SubscriptionListsBackupSnapshot.formatIdentifier else {
            throw SubscriptionListStoreError.invalidBackupData("Invalid subscription lists backup format")
        }
        guard snapshot.schemaVersion == 1 else {
            throw SubscriptionListStoreError.unsupportedBackupVersion(snapshot.schemaVersion)
        }

        // Pre-validate EVERY account group and list BEFORE mutating SQLite so invalid/lossy backups
        // never delete existing user data or silently truncate lists/sources.
        var mergedByAccount: [String: [SubscriptionList]] = [:]
        for group in snapshot.accounts {
            let key = Self.normalizedAccountKey(group.accountKey)
            mergedByAccount[key, default: []].append(contentsOf: group.lists)
        }

        let fallback = defaultListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "默认清单"
            : defaultListName.trimmingCharacters(in: .whitespacesAndNewlines)

        var validatedByAccount: [String: [SubscriptionList]] = [:]
        for key in mergedByAccount.keys.sorted() {
            let rawLists = mergedByAccount[key] ?? []
            var seenIds = Set<UUID>()
            var cleanedLists: [SubscriptionList] = []
            for raw in rawLists {
                guard seenIds.insert(raw.id).inserted else {
                    throw SubscriptionListStoreError.invalidBackupData("Duplicate subscription list ID in backup")
                }
                guard cleanedLists.count < SubscriptionListLimits.maxListsPerAccount else {
                    throw SubscriptionListStoreError.listLimitReached(max: SubscriptionListLimits.maxListsPerAccount)
                }
                // Validate raw source integrity BEFORE deduplication/sanitization so corrupted sources
                // (empty tag name or userId <= 0) never silently drop data while overwriting local lists.
                for tag in raw.tags {
                    if tag.rawName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        throw SubscriptionListStoreError.emptyTagName
                    }
                }
                for creator in raw.creators {
                    if creator.userId <= 0 {
                        throw SubscriptionListStoreError.invalidCreatorId
                    }
                }
                let dedupedTags = SubscriptionList.deduplicatedTags(
                    raw.tags.map { SubscriptionTagItem(rawName: $0.rawName, displayName: $0.displayName) }
                )
                let dedupedCreators = SubscriptionList.deduplicatedCreators(
                    raw.creators.map { SubscriptionCreatorItem(userId: $0.userId, name: $0.name, avatarURL: $0.avatarURL) }
                )
                guard dedupedTags.count + dedupedCreators.count <= SubscriptionListLimits.maxSourcesPerList else {
                    throw SubscriptionListStoreError.sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList)
                }
                let clean = Self.sanitizeImportedList(raw, fallbackName: fallback, sortOrder: cleanedLists.count)
                cleanedLists.append(clean)
            }
            validatedByAccount[key] = cleanedLists
        }

        try lock.withLock {
            let db = try openDatabaseLocked()
            _ = try db.transaction {
                for key in validatedByAccount.keys.sorted() {
                    let cleanLists = validatedByAccount[key] ?? []
                    try db.execute("DELETE FROM subscription_lists WHERE account_key = ?;", params: [.text(key)])
                    for clean in cleanLists {
                        try upsertListLocked(db: db, accountKey: key, list: clean)
                    }
                }
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
    }

    // MARK: - DemoMode Seeding (Strict SFW, Zero Compliance Redlines)

    public func seedDemoListsIfNeeded(accountKey: String) {
        let key = Self.normalizedAccountKey(accountKey)
        let metaKey = "demo_seeded:\(key)"
        let didSeed: Bool = lock.withLock {
            guard !isRetired, let db = try? openDatabaseLocked() else { return false }
            let metaRows = (try? db.query(
                "SELECT meta_value FROM subscription_lists_meta WHERE meta_key = ? LIMIT 1;",
                params: [.text(metaKey)]
            )) ?? []
            if !metaRows.isEmpty {
                return false
            }
            let existing = (try? fetchRawListsLocked(db: db, accountKey: key)) ?? []
            // Allow seeding if DB is empty OR only contains an untouched empty auto-created default seed
            // (eliminates startup race when UI reads `lists()` before background bootstrap finishes).
            let canReplaceUntouchedSeed = existing.isEmpty
                || (existing.count == 1 && existing[0].isDefaultSeed && existing[0].isEmptySources)
            guard canReplaceUntouchedSeed else {
                _ = try? db.execute(
                    "INSERT OR REPLACE INTO subscription_lists_meta (meta_key, meta_value) VALUES (?, '1');",
                    params: [.text(metaKey)]
                )
                return false
            }
            let now = Self.nowMs()
            let sampleIllustCovers = (0..<4).map { DemoAssetBundle.canonicalAssetPath(index: $0) }
            let sampleNovelCover = DemoAssetBundle.canonicalAssetPath(index: 5)
            let illustList = SubscriptionList(
                id: UUID(uuidString: "11111111-2222-3333-4444-555555555501") ?? UUID(),
                name: "风景与日常",
                mode: .illust,
                tags: [
                    SubscriptionTagItem(rawName: "風景", displayName: "风景"),
                    SubscriptionTagItem(rawName: "青空", displayName: "蓝天"),
                ],
                creators: [
                    SubscriptionCreatorItem(userId: 1, name: "凪咲ハル"),
                ],
                blockedKeywords: [],
                filter: SubscriptionFilterConfig(),
                coverURLs: sampleIllustCovers,
                coverUpdatedAtMs: now,
                isPinnedToMacSidebar: true,
                sortOrder: 0,
                isDefaultSeed: true,
                createdAtMs: now,
                updatedAtMs: now
            )
            let novelList = SubscriptionList(
                id: UUID(uuidString: "11111111-2222-3333-4444-555555555502") ?? UUID(),
                name: "轻小说精选",
                mode: .novel,
                tags: [
                    SubscriptionTagItem(rawName: "ファンタジー", displayName: "奇幻"),
                ],
                creators: [],
                blockedKeywords: [],
                filter: SubscriptionFilterConfig(),
                coverURLs: [sampleNovelCover],
                coverUpdatedAtMs: now,
                isPinnedToMacSidebar: false,
                sortOrder: 1,
                isDefaultSeed: false,
                createdAtMs: now,
                updatedAtMs: now
            )
            do {
                try db.transaction {
                    try db.execute("DELETE FROM subscription_lists WHERE account_key = ?;", params: [.text(key)])
                    try upsertListLocked(db: db, accountKey: key, list: illustList)
                    try upsertListLocked(db: db, accountKey: key, list: novelList)
                    try db.execute(
                        "INSERT OR REPLACE INTO subscription_lists_meta (meta_key, meta_value) VALUES (?, '1');",
                        params: [.text(metaKey)]
                    )
                }
                return true
            } catch {
                return false
            }
        }
        if didSeed {
            NotificationCenter.default.postOnMain(name: .pixapSubscriptionListsDidChange, object: self)
        }
    }
}
