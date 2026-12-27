import Foundation

// MARK: - Local Bookmark Tag Index Store (`bookmark_tag_index.db`, WAL + FULL)

// 用户决策：退役旧版独立「收藏标签」入口，改为在收藏作品或打开已收藏作品时静默将标签（日文原名 + 最新译文）写入本地索引；
// 同名标签在不同作品收藏时存在不同译文，以最新一次写入为准；由偏好设置「使用标签筛选收藏（仅对本机浏览过的作品生效）」控制前端显隐。

public enum BookmarkIndexMediaType: String, Codable, CaseIterable, Sendable {
    case illustManga = "illust_manga"
    case novel = "novel"
}

public struct BookmarkTagInput: Equatable, Sendable {
    public let jp: String
    public let translated: String?

    public init(jp: String, translated: String? = nil) {
        self.jp = jp
        self.translated = translated
    }
}

public struct IndexedBookmarkTag: Codable, Equatable, Sendable, Identifiable {
    public var id: String { jp }
    public let jp: String
    public let translated: String?
    public let workCount: Int
    public let updatedAtMs: Int64

    public init(jp: String, translated: String?, workCount: Int, updatedAtMs: Int64) {
        self.jp = jp
        self.translated = translated
        self.workCount = workCount
        self.updatedAtMs = updatedAtMs
    }
}

public struct LocalBookmarkTagIndexSnapshot: Codable, Equatable, Sendable {
    public struct LexiconEntry: Codable, Equatable, Sendable {
        public let accountKey: String
        public let jp: String
        public let translated: String
        public let updatedAtMs: Int64

        public init(accountKey: String, jp: String, translated: String, updatedAtMs: Int64) {
            self.accountKey = accountKey
            self.jp = jp
            self.translated = translated
            self.updatedAtMs = updatedAtMs
        }
    }

    public struct MappingEntry: Codable, Equatable, Sendable {
        public let accountKey: String
        public let mediaType: String
        public let workId: Int
        public let jp: String
        public let updatedAtMs: Int64

        public init(accountKey: String, mediaType: String, workId: Int, jp: String, updatedAtMs: Int64) {
            self.accountKey = accountKey
            self.mediaType = mediaType
            self.workId = workId
            self.jp = jp
            self.updatedAtMs = updatedAtMs
        }
    }

    public let schemaVersion: Int
    public let lexicon: [LexiconEntry]
    public let mappings: [MappingEntry]

    public init(schemaVersion: Int = 1, lexicon: [LexiconEntry], mappings: [MappingEntry]) {
        self.schemaVersion = schemaVersion
        self.lexicon = lexicon
        self.mappings = mappings
    }
}

/// Strictly account- and DemoMode-scoped SQLite store indexing bookmarked works' tags locally
/// whenever the user bookmarks a work or opens an already-bookmarked work on this device.
public final class LocalBookmarkTagIndexStore: @unchecked Sendable {
    public static let filename = "bookmark_tag_index.db"

    private let path: String
    private let lock = NSLock()
    private var database: SQLiteConnection?
    private var mutationRevision: UInt64 = 0
    private var lastMutationRevisionByKey: [String: UInt64] = [:]

    /// Returns a monotonic revision snapshot of local bookmark index mutations (remove / explicit index).
    /// Callers launching async list fetches should capture this BEFORE the network request and pass it
    /// to `indexWorksBatch(..., capturedRevision:)` so a delayed batch write can never resurrect a work
    /// that was unbookmarked while the fetch or background write was in flight.
    public func currentMutationRevision() -> UInt64 {
        lock.withLock { mutationRevision }
    }

    private static func workRevisionKey(
        accountKey: String,
        mediaType: BookmarkIndexMediaType,
        workId: Int
    ) -> String {
        "\(accountKey)|\(mediaType.rawValue)|\(workId)"
    }

    public init(locations: StorageLocations) {
        self.path = locations.databaseDirectory.appendingPathComponent(Self.filename).path
    }

    public init(path: String) {
        self.path = path
    }

    private func openDatabaseLocked() throws -> SQLiteConnection {
        if let database { return database }
        let db = try SQLiteConnection(path: path, journalPolicy: .walFull)
        try db.transaction {
            try db.execute("""
                CREATE TABLE IF NOT EXISTS bookmark_tag_lexicon (
                    account_key TEXT NOT NULL,
                    tag_jp TEXT NOT NULL,
                    tag_translated TEXT NOT NULL DEFAULT '',
                    updated_at_ms INTEGER NOT NULL,
                    source INTEGER NOT NULL DEFAULT 1,
                    PRIMARY KEY (account_key, tag_jp)
                );
            """)
            try db.execute("""
                CREATE TABLE IF NOT EXISTS bookmark_tag_work_map (
                    account_key TEXT NOT NULL,
                    media_type TEXT NOT NULL,
                    work_id INTEGER NOT NULL,
                    tag_jp TEXT NOT NULL,
                    updated_at_ms INTEGER NOT NULL,
                    source INTEGER NOT NULL DEFAULT 1,
                    PRIMARY KEY (account_key, media_type, work_id, tag_jp)
                );
            """)
            try db.execute("""
                CREATE TABLE IF NOT EXISTS bookmark_index_work_state (
                    account_key TEXT NOT NULL,
                    media_type TEXT NOT NULL,
                    work_id INTEGER NOT NULL,
                    source INTEGER NOT NULL DEFAULT 1,
                    deleted INTEGER NOT NULL DEFAULT 0,
                    updated_at_ms INTEGER NOT NULL,
                    PRIMARY KEY (account_key, media_type, work_id)
                );
            """)
            let lexCols = Set(try db.query("PRAGMA table_info(bookmark_tag_lexicon);").compactMap { $0.string("name") })
            if !lexCols.contains("source") {
                try db.execute("ALTER TABLE bookmark_tag_lexicon ADD COLUMN source INTEGER NOT NULL DEFAULT 1;")
            }
            let mapCols = Set(try db.query("PRAGMA table_info(bookmark_tag_work_map);").compactMap { $0.string("name") })
            if !mapCols.contains("source") {
                try db.execute("ALTER TABLE bookmark_tag_work_map ADD COLUMN source INTEGER NOT NULL DEFAULT 1;")
            }
            try db.execute("""
                CREATE INDEX IF NOT EXISTS idx_bm_tag_map_lookup
                ON bookmark_tag_work_map(account_key, media_type, tag_jp);
            """)
            try db.execute("""
                CREATE INDEX IF NOT EXISTS idx_bm_tag_map_work
                ON bookmark_tag_work_map(account_key, media_type, work_id);
            """)
        }
        self.database = db
        return db
    }

    public func close() {
        lock.withLock {
            database?.close()
            database = nil
        }
    }

    /// Silently records or refreshes all tags for a bookmarked work.
    /// - If a tag has a non-empty translation, the latest translation always wins.
    /// - If a tag's translation is nil/empty on a subsequent browse, any previously stored non-empty translation is preserved.
    public func indexWorkTags(
        accountKey: String,
        mediaType: BookmarkIndexMediaType,
        workId: Int,
        tags: [BookmarkTagInput],
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws {
        try indexWorksBatch(
            accountKey: accountKey,
            mediaType: mediaType,
            works: [(workId: workId, tags: tags)],
            updatedAtMs: updatedAtMs,
            capturedRevision: nil
        )
    }

    /// Batch-indexes tags for multiple bookmarked works in a single SQLite transaction.
    /// - Parameter capturedRevision: Optional revision captured before the list request started.
    ///   When supplied, any work removed after `capturedRevision` (or holding a newer live deletion
    ///   tombstone in SQLite) is atomically skipped inside the write transaction.
    public func indexWorksBatch(
        accountKey: String,
        mediaType: BookmarkIndexMediaType,
        works: [(workId: Int, tags: [BookmarkTagInput])],
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        capturedRevision: UInt64? = nil
    ) throws {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty, !works.isEmpty else { return }

        var preparedWorks: [(workId: Int, normalizedOrder: [String], translationByJP: [String: String])] = []
        preparedWorks.reserveCapacity(works.count)
        for work in works {
            guard work.workId > 0 else { continue }
            var normalizedOrder: [String] = []
            var translationByJP: [String: String] = [:]
            for raw in work.tags {
                let jp = raw.jp.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !jp.isEmpty else { continue }
                if translationByJP[jp] == nil {
                    normalizedOrder.append(jp)
                    translationByJP[jp] = ""
                }
                if let tr = raw.translated?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
                    translationByJP[jp] = tr
                }
            }
            preparedWorks.append((workId: work.workId, normalizedOrder: normalizedOrder, translationByJP: translationByJP))
        }
        guard !preparedWorks.isEmpty else { return }

        try lock.withLock {
            let db = try openDatabaseLocked()
            var explicitlyMutatedKeys: [String] = []
            try db.transaction {
                for item in preparedWorks {
                    let revKey = Self.workRevisionKey(accountKey: safeAccount, mediaType: mediaType, workId: item.workId)
                    if let capturedRevision {
                        if let lastMutRev = lastMutationRevisionByKey[revKey], lastMutRev > capturedRevision {
                            continue
                        }
                        if let existingState = try db.query(
                            """
                            SELECT source, deleted, updated_at_ms
                            FROM bookmark_index_work_state
                            WHERE account_key = ? AND media_type = ? AND work_id = ?
                            LIMIT 1;
                            """,
                            params: [.text(safeAccount), .text(mediaType.rawValue), .int(item.workId)]
                        ).first,
                           (existingState.int("source") ?? 0) == 1 {
                            let existingMs = existingState.int64("updated_at_ms") ?? 0
                            let isDeleted = (existingState.int("deleted") ?? 0) == 1
                            if existingMs > updatedAtMs || (isDeleted && existingMs >= updatedAtMs) {
                                continue
                            }
                        }
                    } else {
                        explicitlyMutatedKeys.append(revKey)
                    }

                    try db.execute(
                        "DELETE FROM bookmark_tag_work_map WHERE account_key = ? AND media_type = ? AND work_id = ?;",
                        params: [.text(safeAccount), .text(mediaType.rawValue), .int(item.workId)]
                    )
                    // Record authoritative live state even when the work currently has 0 tags so an
                    // older imported backup can never resurrect stale tags for this work.
                    try db.execute(
                        """
                        INSERT INTO bookmark_index_work_state (account_key, media_type, work_id, source, deleted, updated_at_ms)
                        VALUES (?, ?, ?, 1, 0, ?)
                        ON CONFLICT(account_key, media_type, work_id) DO UPDATE SET
                            source = 1,
                            deleted = 0,
                            updated_at_ms = excluded.updated_at_ms;
                        """,
                        params: [.text(safeAccount), .text(mediaType.rawValue), .int(item.workId), .int(updatedAtMs)]
                    )
                    for jp in item.normalizedOrder {
                        let translated = item.translationByJP[jp] ?? ""
                        // 用户决策：收藏数据出现冲突时，联网获取的新数据（source = 1）无条件覆盖导入/旧本地数据。
                        try db.execute(
                            """
                            INSERT INTO bookmark_tag_work_map (account_key, media_type, work_id, tag_jp, updated_at_ms, source)
                            VALUES (?, ?, ?, ?, ?, 1);
                            """,
                            params: [
                                .text(safeAccount),
                                .text(mediaType.rawValue),
                                .int(item.workId),
                                .text(jp),
                                .int(updatedAtMs),
                            ]
                        )
                        try db.execute(
                            """
                            INSERT INTO bookmark_tag_lexicon (account_key, tag_jp, tag_translated, updated_at_ms, source)
                            VALUES (?, ?, ?, ?, 1)
                            ON CONFLICT(account_key, tag_jp) DO UPDATE SET
                                tag_translated = CASE
                                    WHEN excluded.tag_translated <> '' THEN excluded.tag_translated
                                    ELSE bookmark_tag_lexicon.tag_translated
                                END,
                                updated_at_ms = excluded.updated_at_ms,
                                source = 1;
                            """,
                            params: [
                                .text(safeAccount),
                                .text(jp),
                                .text(translated),
                                .int(updatedAtMs),
                            ]
                        )
                    }
                }
            }
            // Commit memory mutation revisions strictly AFTER the SQLite transaction commits.
            if !explicitlyMutatedKeys.isEmpty {
                mutationRevision &+= 1
                for revKey in explicitlyMutatedKeys {
                    lastMutationRevisionByKey[revKey] = mutationRevision
                }
                if lastMutationRevisionByKey.count > 2048 {
                    let cutoff = mutationRevision > 1024 ? mutationRevision - 1024 : 0
                    lastMutationRevisionByKey = lastMutationRevisionByKey.filter { $0.value > cutoff }
                }
            }
        }
    }

    /// Removes a work from the local index (e.g. when unbookmarked) and prunes orphaned lexicon tags.
    public func removeWork(
        accountKey: String,
        mediaType: BookmarkIndexMediaType,
        workId: Int,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty, workId > 0 else { return }
        try lock.withLock {
            let db = try openDatabaseLocked()
            try db.transaction {
                try db.execute(
                    "DELETE FROM bookmark_tag_work_map WHERE account_key = ? AND media_type = ? AND work_id = ?;",
                    params: [.text(safeAccount), .text(mediaType.rawValue), .int(workId)]
                )
                // Persist a live deletion tombstone so importing an older backup cannot resurrect
                // local tag mappings for a work that was already unbookmarked online.
                try db.execute(
                    """
                    INSERT INTO bookmark_index_work_state (account_key, media_type, work_id, source, deleted, updated_at_ms)
                    VALUES (?, ?, ?, 1, 1, ?)
                    ON CONFLICT(account_key, media_type, work_id) DO UPDATE SET
                        source = 1,
                        deleted = 1,
                        updated_at_ms = excluded.updated_at_ms;
                    """,
                    params: [.text(safeAccount), .text(mediaType.rawValue), .int(workId), .int(updatedAtMs)]
                )
                try db.execute(
                    """
                    DELETE FROM bookmark_tag_lexicon
                    WHERE account_key = ?
                      AND NOT EXISTS (
                          SELECT 1 FROM bookmark_tag_work_map m
                          WHERE m.account_key = bookmark_tag_lexicon.account_key
                            AND m.tag_jp = bookmark_tag_lexicon.tag_jp
                      );
                    """,
                    params: [.text(safeAccount)]
                )
            }
            mutationRevision &+= 1
            let revKey = Self.workRevisionKey(accountKey: safeAccount, mediaType: mediaType, workId: workId)
            lastMutationRevisionByKey[revKey] = mutationRevision
            if lastMutationRevisionByKey.count > 2048 {
                let cutoff = mutationRevision > 1024 ? mutationRevision - 1024 : 0
                lastMutationRevisionByKey = lastMutationRevisionByKey.filter { $0.value > cutoff }
            }
        }
    }

    /// Returns all locally indexed tags for the given account and media type, ordered by frequency then recency.
    public func indexedTags(
        accountKey: String,
        mediaType: BookmarkIndexMediaType
    ) throws -> [IndexedBookmarkTag] {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty else { return [] }
        return try lock.withLock {
            let db = try openDatabaseLocked()
            let rows = try db.query(
                """
                SELECT m.tag_jp AS tag_jp,
                       COALESCE(l.tag_translated, '') AS tag_translated,
                       COUNT(DISTINCT m.work_id) AS work_count,
                       MAX(m.updated_at_ms) AS latest_ms
                FROM bookmark_tag_work_map m
                LEFT JOIN bookmark_tag_lexicon l
                  ON l.account_key = m.account_key AND l.tag_jp = m.tag_jp
                WHERE m.account_key = ? AND m.media_type = ?
                GROUP BY m.tag_jp
                ORDER BY work_count DESC, latest_ms DESC, m.tag_jp ASC;
                """,
                params: [.text(safeAccount), .text(mediaType.rawValue)]
            )
            return rows.compactMap { row in
                guard let jp = row.string("tag_jp"), !jp.isEmpty else { return nil }
                let rawTranslated = row.string("tag_translated") ?? ""
                let translated = rawTranslated.isEmpty ? nil : rawTranslated
                return IndexedBookmarkTag(
                    jp: jp,
                    translated: translated,
                    workCount: row.int("work_count") ?? 0,
                    updatedAtMs: row.int64("latest_ms") ?? 0
                )
            }
        }
    }

    /// Returns all indexed work IDs for `(accountKey, mediaType, tagJP)`.
    public func workIds(
        accountKey: String,
        mediaType: BookmarkIndexMediaType,
        tagJP: String
    ) throws -> Set<Int> {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let jp = tagJP.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty, !jp.isEmpty else { return [] }
        return try lock.withLock {
            let db = try openDatabaseLocked()
            let rows = try db.query(
                """
                SELECT work_id FROM bookmark_tag_work_map
                WHERE account_key = ? AND media_type = ? AND tag_jp = ?;
                """,
                params: [.text(safeAccount), .text(mediaType.rawValue), .text(jp)]
            )
            return Set(rows.compactMap { $0.int("work_id") })
        }
    }

    /// Returns a map of `workId -> Set<tagJP>` across all locally indexed works for `(accountKey, mediaType)`.
    public func indexedWorkTagSets(
        accountKey: String,
        mediaType: BookmarkIndexMediaType
    ) throws -> [Int: Set<String>] {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty else { return [:] }
        return try lock.withLock {
            let db = try openDatabaseLocked()
            let rows = try db.query(
                """
                SELECT work_id, tag_jp FROM bookmark_tag_work_map
                WHERE account_key = ? AND media_type = ?;
                """,
                params: [.text(safeAccount), .text(mediaType.rawValue)]
            )
            var result: [Int: Set<String>] = [:]
            for row in rows {
                guard let wid = row.int("work_id"), let jp = row.string("tag_jp"), !jp.isEmpty else { continue }
                result[wid, default: []].insert(jp)
            }
            return result
        }
    }

    public func clearAccount(_ accountKey: String) throws {
        let safeAccount = accountKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeAccount.isEmpty else { return }
        try lock.withLock {
            let db = try openDatabaseLocked()
            try db.transaction {
                try db.execute(
                    "DELETE FROM bookmark_tag_work_map WHERE account_key = ?;",
                    params: [.text(safeAccount)]
                )
                try db.execute(
                    "DELETE FROM bookmark_tag_lexicon WHERE account_key = ?;",
                    params: [.text(safeAccount)]
                )
                try db.execute(
                    "DELETE FROM bookmark_index_work_state WHERE account_key = ?;",
                    params: [.text(safeAccount)]
                )
            }
        }
    }

    public func exportJSON() throws -> Data {
        let snapshot = try lock.withLock { () -> LocalBookmarkTagIndexSnapshot in
            let db = try openDatabaseLocked()
            let lexRows = try db.query(
                "SELECT account_key, tag_jp, tag_translated, updated_at_ms FROM bookmark_tag_lexicon;"
            )
            let mapRows = try db.query(
                "SELECT account_key, media_type, work_id, tag_jp, updated_at_ms FROM bookmark_tag_work_map;"
            )
            let lexicon = lexRows.compactMap { row -> LocalBookmarkTagIndexSnapshot.LexiconEntry? in
                guard let ak = row.string("account_key"), let jp = row.string("tag_jp") else { return nil }
                return .init(
                    accountKey: ak,
                    jp: jp,
                    translated: row.string("tag_translated") ?? "",
                    updatedAtMs: row.int64("updated_at_ms") ?? 0
                )
            }
            let mappings = mapRows.compactMap { row -> LocalBookmarkTagIndexSnapshot.MappingEntry? in
                guard let ak = row.string("account_key"),
                      let mt = row.string("media_type"),
                      let wid = row.int("work_id"),
                      let jp = row.string("tag_jp") else { return nil }
                return .init(
                    accountKey: ak,
                    mediaType: mt,
                    workId: wid,
                    jp: jp,
                    updatedAtMs: row.int64("updated_at_ms") ?? 0
                )
            }
            return LocalBookmarkTagIndexSnapshot(lexicon: lexicon, mappings: mappings)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        return try enc.encode(snapshot)
    }

    public func importJSON(_ data: Data) throws {
        let snapshot = try JSONDecoder().decode(LocalBookmarkTagIndexSnapshot.self, from: data)
        try lock.withLock {
            let db = try openDatabaseLocked()
            try db.transaction {
                // 用户决策：导入的收藏数据（source = 0）绝不覆盖已有的联网实时数据（source = 1）；
                // 一旦联网获取到作品或标签新数据，立即覆盖冲突的导入记录。
                for item in snapshot.lexicon {
                    try db.execute(
                        """
                        INSERT INTO bookmark_tag_lexicon (account_key, tag_jp, tag_translated, updated_at_ms, source)
                        VALUES (?, ?, ?, ?, 0)
                        ON CONFLICT(account_key, tag_jp) DO UPDATE SET
                            tag_translated = CASE
                                WHEN bookmark_tag_lexicon.source = 1 THEN
                                    CASE
                                        WHEN bookmark_tag_lexicon.tag_translated = '' AND excluded.tag_translated <> ''
                                            THEN excluded.tag_translated
                                        ELSE bookmark_tag_lexicon.tag_translated
                                    END
                                WHEN excluded.updated_at_ms >= bookmark_tag_lexicon.updated_at_ms AND excluded.tag_translated <> ''
                                    THEN excluded.tag_translated
                                WHEN bookmark_tag_lexicon.tag_translated = '' AND excluded.tag_translated <> ''
                                    THEN excluded.tag_translated
                                ELSE bookmark_tag_lexicon.tag_translated
                            END,
                            updated_at_ms = CASE
                                WHEN bookmark_tag_lexicon.source = 1 THEN bookmark_tag_lexicon.updated_at_ms
                                ELSE MAX(bookmark_tag_lexicon.updated_at_ms, excluded.updated_at_ms)
                            END;
                        """,
                        params: [
                            .text(item.accountKey),
                            .text(item.jp),
                            .text(item.translated),
                            .int(item.updatedAtMs),
                        ]
                    )
                }
                let liveWorkRows = try db.query(
                    """
                    SELECT DISTINCT account_key, media_type, work_id FROM bookmark_tag_work_map WHERE source = 1
                    UNION
                    SELECT account_key, media_type, work_id FROM bookmark_index_work_state WHERE source = 1;
                    """
                )
                var liveWorkKeys = Set<String>()
                for row in liveWorkRows {
                    if let ak = row.string("account_key"),
                       let mt = row.string("media_type"),
                       let wid = row.int("work_id") {
                        liveWorkKeys.insert("\(ak)|\(mt)|\(wid)")
                    }
                }
                for m in snapshot.mappings {
                    if liveWorkKeys.contains("\(m.accountKey)|\(m.mediaType)|\(m.workId)") {
                        continue
                    }
                    try db.execute(
                        """
                        INSERT INTO bookmark_tag_work_map (account_key, media_type, work_id, tag_jp, updated_at_ms, source)
                        VALUES (?, ?, ?, ?, ?, 0)
                        ON CONFLICT(account_key, media_type, work_id, tag_jp) DO UPDATE SET
                            updated_at_ms = CASE
                                WHEN bookmark_tag_work_map.source = 1 THEN bookmark_tag_work_map.updated_at_ms
                                ELSE MAX(bookmark_tag_work_map.updated_at_ms, excluded.updated_at_ms)
                            END;
                        """,
                        params: [
                            .text(m.accountKey),
                            .text(m.mediaType),
                            .int(m.workId),
                            .text(m.jp),
                            .int(m.updatedAtMs),
                        ]
                    )
                }
            }
        }
        NotificationCenter.default.postOnMain(name: .pixapBookmarkTagIndexDidChange, object: self)
    }
}

public extension Notification.Name {
    static let pixapBookmarkTagIndexDidChange = Notification.Name("pixap.bookmarkTagIndexDidChange")
}

// MARK: - 3-State Include / Exclude Dynamic Tag Filter Engine

public enum BookmarkTagSelectionState: Equatable, Sendable {
    case none
    case include
    case exclude
}

public struct VisibleBookmarkTag: Identifiable, Equatable, Sendable {
    public var id: String { tag.jp }
    public let tag: IndexedBookmarkTag
    public let state: BookmarkTagSelectionState
    public let dynamicWorkCount: Int

    public init(tag: IndexedBookmarkTag, state: BookmarkTagSelectionState, dynamicWorkCount: Int) {
        self.tag = tag
        self.state = state
        self.dynamicWorkCount = dynamicWorkCount
    }
}

public struct BookmarkTagFilterSnapshot: Equatable, Sendable {
    public let includedTags: Set<String>
    public let excludedTags: Set<String>
    public let visibleTags: [VisibleBookmarkTag]
    public let matchingWorkCount: Int

    public init(
        includedTags: Set<String>,
        excludedTags: Set<String>,
        visibleTags: [VisibleBookmarkTag],
        matchingWorkCount: Int
    ) {
        self.includedTags = includedTags
        self.excludedTags = excludedTags
        self.visibleTags = visibleTags
        self.matchingWorkCount = matchingWorkCount
    }
}

/// Pure, deterministic 3-state tag filter engine for Bookmarks:
/// - Tap cycle: `none -> include (theme checkmark) -> exclude (soft red X) -> none`.
/// - Exclusion is ALWAYS AND (any work carrying ANY excluded tag is filtered out).
/// - Inclusion supports `matchAll == false` (OR / 满足任一) and `matchAll == true` (AND / 满足全部).
/// - Dead included tags whose surviving work count after exclusions drops to 0 are immediately unchecked & hidden.
/// - In `matchAll` mode, unselected tags with 0 remaining works are immediately hidden and surviving tags recompute counts.
// 用户决策：收藏标签筛选支持三态点击（主题色对勾包含 → 淡红色叉号排除 → 恢复）；排除始终为与关系；满足全部模式下动态重算作品数并立即隐藏 0 匹配标签；排除导致某已选包含标签剩余作品为 0 时自动取消勾选并隐藏。
public enum BookmarkTagFilterEngine {
    public static func matches(
        workTags: Set<String>,
        included: Set<String>,
        excluded: Set<String>,
        matchAll: Bool
    ) -> Bool {
        if !excluded.isEmpty, !workTags.isDisjoint(with: excluded) {
            return false
        }
        guard !included.isEmpty else { return true }
        return matchAll
            ? included.isSubset(of: workTags)
            : !included.isDisjoint(with: workTags)
    }

    public static func cycleTap(
        tagJP: String,
        allTags: [IndexedBookmarkTag],
        workTagSets: [Int: Set<String>],
        included: Set<String>,
        excluded: Set<String>,
        matchAll: Bool
    ) -> BookmarkTagFilterSnapshot {
        var nextIncluded = included
        var nextExcluded = excluded
        if nextExcluded.contains(tagJP) {
            nextExcluded.remove(tagJP)
        } else if nextIncluded.contains(tagJP) {
            nextIncluded.remove(tagJP)
            nextExcluded.insert(tagJP)
        } else {
            nextIncluded.insert(tagJP)
        }
        return reconcile(
            allTags: allTags,
            workTagSets: workTagSets,
            included: nextIncluded,
            excluded: nextExcluded,
            matchAll: matchAll
        )
    }

    public static func reconcile(
        allTags: [IndexedBookmarkTag],
        workTagSets: [Int: Set<String>],
        included: Set<String>,
        excluded: Set<String>,
        matchAll: Bool
    ) -> BookmarkTagFilterSnapshot {
        let availableJPs = Set(allTags.map(\.jp))
        let exc = excluded.intersection(availableJPs)
        var inc = included.intersection(availableJPs).subtracting(exc)

        let allWorkSets = Array(workTagSets.values)
        let afterExclude: [Set<String>] = exc.isEmpty
            ? allWorkSets
            : allWorkSets.filter { $0.isDisjoint(with: exc) }

        // Prune any included tag that has 0 remaining works after applying AND exclusions.
        if !inc.isEmpty {
            var survivingCounts: [String: Int] = [:]
            for tags in afterExclude {
                for t in inc where tags.contains(t) {
                    survivingCounts[t, default: 0] += 1
                }
            }
            inc = inc.filter { (survivingCounts[$0] ?? 0) > 0 }
        }

        var matchingWorks: [Set<String>]
        if inc.isEmpty {
            matchingWorks = afterExclude
        } else if matchAll {
            matchingWorks = afterExclude.filter { inc.isSubset(of: $0) }
            if inc.count > 1 && matchingWorks.isEmpty {
                let orderedCandidates = allTags.map(\.jp).filter { inc.contains($0) }.reversed()
                for candidate in orderedCandidates where inc.count > 1 && matchingWorks.isEmpty {
                    let trial = inc.subtracting([candidate])
                    let trialMatches = afterExclude.filter { trial.isSubset(of: $0) }
                    if !trialMatches.isEmpty {
                        inc = trial
                        matchingWorks = trialMatches
                        break
                    }
                }
                if inc.count > 1 && matchingWorks.isEmpty {
                    for candidate in orderedCandidates where inc.count > 1 && matchingWorks.isEmpty {
                        inc.remove(candidate)
                        matchingWorks = afterExclude.filter { inc.isSubset(of: $0) }
                    }
                }
            }
        } else {
            matchingWorks = afterExclude.filter { !inc.isDisjoint(with: $0) }
        }

        // Precompute per-tag frequencies in `afterExclude` and `matchingWorks` in O(works * tagsPerWork).
        var afterExcludeFreq: [String: Int] = [:]
        for tags in afterExclude {
            for t in tags { afterExcludeFreq[t, default: 0] += 1 }
        }
        var matchingFreq: [String: Int] = [:]
        if matchAll {
            for tags in matchingWorks {
                for t in tags { matchingFreq[t, default: 0] += 1 }
            }
        }

        var visible: [VisibleBookmarkTag] = []
        visible.reserveCapacity(allTags.count)
        for tag in allTags {
            let jp = tag.jp
            if exc.contains(jp) {
                let otherExcludes = exc.subtracting([jp])
                let count = allWorkSets.reduce(into: 0) { acc, tags in
                    if tags.contains(jp) && tags.isDisjoint(with: otherExcludes) {
                        acc += 1
                    }
                }
                visible.append(VisibleBookmarkTag(tag: tag, state: .exclude, dynamicWorkCount: count))
            } else if inc.contains(jp) {
                let count = matchAll ? matchingWorks.count : (afterExcludeFreq[jp] ?? 0)
                visible.append(VisibleBookmarkTag(tag: tag, state: .include, dynamicWorkCount: count))
            } else {
                let count = matchAll ? (matchingFreq[jp] ?? 0) : (afterExcludeFreq[jp] ?? 0)
                guard count > 0 else { continue }
                visible.append(VisibleBookmarkTag(tag: tag, state: .none, dynamicWorkCount: count))
            }
        }

        return BookmarkTagFilterSnapshot(
            includedTags: inc,
            excludedTags: exc,
            visibleTags: visible,
            matchingWorkCount: matchingWorks.count
        )
    }
}
