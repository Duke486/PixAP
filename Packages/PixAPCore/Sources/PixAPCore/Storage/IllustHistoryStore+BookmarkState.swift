import Foundation
import os

private let historyBookmarkLogger = Logger(subsystem: "com.duke486.pixap", category: "HistoryBookmarkStore")

extension IllustHistoryStore {
    static func createBookmarkStateTable(on db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS illust_bookmark_state (
            account_key TEXT NOT NULL,
            illust_id INTEGER NOT NULL,
            is_bookmarked INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (account_key, illust_id)
        );
        """)
        try db.execute("CREATE INDEX IF NOT EXISTS idx_illust_bookmark_state_illust_id ON illust_bookmark_state(illust_id);")
    }

    /// Persists an explicit bookmark mutation for `accountKey` whenever `illustId` already exists in
    /// browsing history, and records the mutation sequence in memory so in-flight `recordHistory` / GET tasks
    /// inherit the newer state rather than overwriting it. Returns the allocated monotonic sequence number.
    @discardableResult
    public func setBookmarkState(
        illustId: Int,
        isBookmarked: Bool,
        accountKey: String
    ) throws -> UInt64 {
        guard illustId > 0, !accountKey.isEmpty else { return 0 }
        let seq = bookmarkMutationLock.withLock { state -> UInt64 in
            state.nextSeq &+= 1
            let next = state.nextSeq
            state.explicitByAccount[accountKey, default: [:]][illustId] = (isBookmarked, next)
            return next
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let c = try db()
        try c.transaction {
            try upsertBookmarkStateIfInHistoryUnlocked(
                accountKey: accountKey,
                illustId: illustId,
                isBookmarked: isBookmarked,
                updatedAt: nowMs,
                on: c
            )
        }
        // Flush WAL frames into the main DB file immediately so an instant app force-quit
        // right after tapping the heart never relies solely on uncheckpointed sidecars.
        _ = try? c.execute("PRAGMA wal_checkpoint(PASSIVE);")
        return seq
    }

    /// Batch-syncs server-reported bookmark states for artworks that already exist in `illustpersist`
    /// without inserting new history rows or overriding a newer explicit user toggle.
    /// When none of the given `illustId`s exist in browsing history, performs zero SQLite writes.
    public func syncBookmarkStates(
        _ states: [(illustId: Int, isBookmarked: Bool)],
        accountKey: String,
        capturedMutationSeq: UInt64,
        expectedClearEpoch: UInt64? = nil
    ) throws {
        guard !accountKey.isEmpty, !states.isEmpty else { return }
        if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return }
        var latestByIllust: [Int: Bool] = [:]
        latestByIllust.reserveCapacity(states.count)
        for entry in states where entry.illustId > 0 {
            latestByIllust[entry.illustId] = entry.isBookmarked
        }
        guard !latestByIllust.isEmpty else { return }

        let c = try db()
        let ids = Array(latestByIllust.keys)
        var existingHistoryIds: Set<Int> = []
        let chunkSize = 200
        for start in stride(from: 0, to: ids.count, by: chunkSize) {
            let chunk = Array(ids[start..<min(start + chunkSize, ids.count)])
            let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ",")
            let rows = try c.query(
                "SELECT illust_id FROM illustpersist WHERE illust_id IN (\(placeholders));",
                params: chunk.map { .int($0) }
            )
            for row in rows {
                if let id = row.int("illust_id") {
                    existingHistoryIds.insert(id)
                }
            }
        }
        guard !existingHistoryIds.isEmpty else { return }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        try c.transaction {
            if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return }
            for illustId in existingHistoryIds {
                guard let serverBookmarked = latestByIllust[illustId] else { continue }
                let hasNewerExplicit: Bool = bookmarkMutationLock.withLock { state in
                    if let explicit = state.explicitByAccount[accountKey]?[illustId] {
                        return explicit.seq > capturedMutationSeq
                    }
                    return false
                }
                if hasNewerExplicit { continue }
                try upsertBookmarkStateIfInHistoryUnlocked(
                    accountKey: accountKey,
                    illustId: illustId,
                    isBookmarked: serverBookmarked,
                    updatedAt: nowMs,
                    on: c
                )
            }
        }
        _ = try? c.execute("PRAGMA wal_checkpoint(PASSIVE);")
    }

    public func bookmarkStates(forAccountKey accountKey: String) throws -> [Int: Bool] {
        guard !accountKey.isEmpty else { return [:] }
        let rows = try db().query(
            "SELECT illust_id, is_bookmarked FROM illust_bookmark_state WHERE account_key = ?;",
            params: [.text(accountKey)]
        )
        var result: [Int: Bool] = [:]
        result.reserveCapacity(rows.count)
        for row in rows {
            if let illustId = row.int("illust_id") {
                result[illustId] = (row.int("is_bookmarked") ?? 0) != 0
            }
        }
        return result
    }

    /// Returns the most recent explicit bookmark mutation confirmed in the current process for
    /// `(accountKey, illustId)`, or `nil` if no explicit mutation occurred in this session.
    public func latestSessionExplicitBookmarkState(
        accountKey: String,
        illustId: Int
    ) -> Bool? {
        guard !accountKey.isEmpty, illustId > 0 else { return nil }
        return bookmarkMutationLock.withLock { $0.explicitByAccount[accountKey]?[illustId]?.isBookmarked }
    }

    /// Rekeys persisted DemoMode history rows to match the current session's shuffled artwork slot IDs
    /// and aligns `illust_bookmark_state` with `bookmarkedIds` atomically inside one transaction.
    public func rekeyDemoRecords(
        accountKey: String?,
        bookmarkedIds: Set<Int>,
        expectedClearEpoch: UInt64? = nil,
        resolveId: (IllustHistoryRecord) -> Int
    ) throws {
        if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return }
        let c = try db()
        try c.transaction {
            if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return }
            let existingRows = try c.query("SELECT * FROM illustpersist ORDER BY time DESC;")
            guard !existingRows.isEmpty else { return }
            var deduped: [Int: IllustHistoryRecord] = [:]
            var orderedIds: [Int] = []
            var anyChanged = false
            for row in existingRows {
                var rec = IllustHistoryRecord(
                    id: row.int("id"),
                    illustId: row.int("illust_id") ?? 0,
                    userId: row.int("user_id") ?? 0,
                    pictureUrl: row.string("picture_url") ?? "",
                    title: row.string("title"),
                    userName: row.string("user_name"),
                    time: row.int64("time") ?? 0,
                    xRestrict: row.int("x_restrict") ?? 0,
                    illustAIType: row.int("illust_ai_type") ?? 0,
                    sanityLevel: row.int("sanity_level") ?? 0
                )
                let newId = resolveId(rec)
                if newId != rec.illustId {
                    anyChanged = true
                    rec.illustId = newId
                }
                if deduped[newId] == nil {
                    deduped[newId] = rec
                    orderedIds.append(newId)
                } else {
                    anyChanged = true
                }
            }
            if anyChanged {
                try c.execute("DELETE FROM illustpersist;")
                try c.execute("DELETE FROM illust_bookmark_state;")
                for id in orderedIds.reversed() {
                    guard let rec = deduped[id] else { continue }
                    try c.execute("""
                    INSERT INTO illustpersist (illust_id, user_id, picture_url, title, user_name, time, x_restrict, illust_ai_type, sanity_level)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """, params: [
                        .int(rec.illustId),
                        .int(rec.userId),
                        .text(rec.pictureUrl),
                        .optionalText(rec.title),
                        .optionalText(rec.userName),
                        .int(rec.time),
                        .int(rec.xRestrict),
                        .int(rec.illustAIType),
                        .int(rec.sanityLevel),
                    ])
                }
            }
            if let accountKey, !accountKey.isEmpty {
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                for id in orderedIds {
                    try upsertBookmarkStateUnlocked(
                        accountKey: accountKey,
                        illustId: id,
                        isBookmarked: bookmarkedIds.contains(id),
                        updatedAt: nowMs,
                        on: c
                    )
                }
            }
        }
    }

    func upsertBookmarkStateUnlocked(
        accountKey: String,
        illustId: Int,
        isBookmarked: Bool,
        updatedAt: Int64,
        on c: SQLiteConnection
    ) throws {
        try c.execute("""
        INSERT OR REPLACE INTO illust_bookmark_state (account_key, illust_id, is_bookmarked, updated_at)
        VALUES (?, ?, ?, ?);
        """, params: [
            .text(accountKey),
            .int(illustId),
            .int(isBookmarked ? 1 : 0),
            .int(updatedAt),
        ])
    }

    func upsertBookmarkStateIfInHistoryUnlocked(
        accountKey: String,
        illustId: Int,
        isBookmarked: Bool,
        updatedAt: Int64,
        on c: SQLiteConnection
    ) throws {
        let exists = try !c.query(
            "SELECT 1 FROM illustpersist WHERE illust_id = ? LIMIT 1;",
            params: [.int(illustId)]
        ).isEmpty
        guard exists else { return }
        try upsertBookmarkStateUnlocked(
            accountKey: accountKey,
            illustId: illustId,
            isBookmarked: isBookmarked,
            updatedAt: updatedAt,
            on: c
        )
    }

    static func logStoreError(_ context: String, error: Error) {
        historyBookmarkLogger.error("IllustHistoryStore.\(context, privacy: .public) failed: \(String(describing: type(of: error)), privacy: .public)")
    }
}
