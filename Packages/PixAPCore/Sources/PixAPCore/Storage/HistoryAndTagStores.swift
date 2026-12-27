import Foundation
import os

// MARK: - Illust Browsing History (`illustpersist.db`, v4, tables: `illustpersist`, `illust_bookmark_state`)

public struct IllustHistoryRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var illustId: Int
    public var userId: Int
    public var pictureUrl: String
    public var title: String?
    public var userName: String?
    public var time: Int64
    public var xRestrict: Int
    public var illustAIType: Int
    public var sanityLevel: Int

    enum CodingKeys: String, CodingKey {
        case id
        case illustId = "illust_id"
        case userId = "user_id"
        case pictureUrl = "picture_url"
        case title
        case userName = "user_name"
        case time
        case xRestrict = "x_restrict"
        case illustAIType = "illust_ai_type"
        case sanityLevel = "sanity_level"
    }

    public init(
        id: Int? = nil,
        illustId: Int,
        userId: Int,
        pictureUrl: String,
        title: String? = nil,
        userName: String? = nil,
        time: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        xRestrict: Int = 0,
        illustAIType: Int = 0,
        sanityLevel: Int = 0
    ) {
        self.id = id
        self.illustId = illustId
        self.userId = userId
        self.pictureUrl = pictureUrl
        self.title = title
        self.userName = userName
        self.time = time
        self.xRestrict = xRestrict
        self.illustAIType = illustAIType
        self.sanityLevel = sanityLevel
    }

    /// Backward-compatible JSON decoder defaulting newly added NSFW/AI metadata fields to `0` for older exports.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(Int.self, forKey: .id)
        self.illustId = try c.decode(Int.self, forKey: .illustId)
        self.userId = try c.decode(Int.self, forKey: .userId)
        self.pictureUrl = try c.decode(String.self, forKey: .pictureUrl)
        self.title = try c.decodeIfPresent(String.self, forKey: .title)
        self.userName = try c.decodeIfPresent(String.self, forKey: .userName)
        self.time = try c.decode(Int64.self, forKey: .time)
        self.xRestrict = try c.decodeIfPresent(Int.self, forKey: .xRestrict) ?? 0
        self.illustAIType = try c.decodeIfPresent(Int.self, forKey: .illustAIType) ?? 0
        self.sanityLevel = try c.decodeIfPresent(Int.self, forKey: .sanityLevel) ?? 0
    }
}

public final class IllustHistoryStore: @unchecked Sendable {
    public static let filename = "illustpersist.db"
    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?
    private var isRetired = false

    struct BookmarkMutationState {
        var nextSeq: UInt64 = 0
        /// Tracks explicit user bookmark mutations in the current process (`accountKey -> illustId -> (state, seq)`)
        /// so delayed background `recordHistory` / feed-cache sync tasks can never clobber a newer explicit toggle.
        var explicitByAccount: [String: [Int: (isBookmarked: Bool, seq: UInt64)]] = [:]
    }

    let bookmarkMutationLock = OSAllocatedUnfairLock<BookmarkMutationState>(initialState: BookmarkMutationState())

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    /// Returns the current bookmark mutation sequence without advancing it (captured *before* starting
    /// an async fetch so late-arriving responses can be reconciled against newer explicit toggles).
    public func currentBookmarkMutationSequence() -> UInt64 {
        bookmarkMutationLock.withLock { $0.nextSeq }
    }

    /// Allocates a monotonically increasing sequence token used to order background history/feed bookmark syncs
    /// against explicit user bookmark toggles.
    public func captureBookmarkMutationSequence() -> UInt64 {
        bookmarkMutationLock.withLock { state in
            state.nextSeq &+= 1
            return state.nextSeq
        }
    }

    /// Returns the newest explicit user bookmark state for `(accountKey, illustId)` if it was committed
    /// strictly after `afterSeq`, or `nil` when no newer explicit toggle exists.
    public func newerExplicitBookmarkState(
        accountKey: String,
        illustId: Int,
        afterSeq: UInt64
    ) -> Bool? {
        guard !accountKey.isEmpty, illustId > 0 else { return nil }
        return bookmarkMutationLock.withLock { state in
            guard let entry = state.explicitByAccount[accountKey]?[illustId],
                  entry.seq > afterSeq else {
                return nil
            }
            return entry.isBookmarked
        }
    }

    func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if isRetired {
                throw SQLiteError.openFailed(path: path, message: "IllustHistoryStore retired")
            }
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 4, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS illustpersist (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    illust_id INTEGER NOT NULL,
                    user_id INTEGER NOT NULL,
                    picture_url TEXT NOT NULL,
                    title TEXT,
                    user_name TEXT,
                    time INTEGER NOT NULL,
                    x_restrict INTEGER NOT NULL DEFAULT 0,
                    illust_ai_type INTEGER NOT NULL DEFAULT 0,
                    sanity_level INTEGER NOT NULL DEFAULT 0
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_illustpersist_time ON illustpersist(time DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_illustpersist_illust_id ON illustpersist(illust_id);")
                try Self.createBookmarkStateTable(on: db)
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    if try !db.hasColumn(table: "illustpersist", column: "title") {
                        try db.execute("ALTER TABLE illustpersist ADD title TEXT;")
                    }
                    if try !db.hasColumn(table: "illustpersist", column: "user_name") {
                        try db.execute("ALTER TABLE illustpersist ADD user_name TEXT;")
                    }
                }
                if oldVersion < 3 {
                    if try !db.hasColumn(table: "illustpersist", column: "x_restrict") {
                        try db.execute("ALTER TABLE illustpersist ADD COLUMN x_restrict INTEGER NOT NULL DEFAULT 0;")
                    }
                    if try !db.hasColumn(table: "illustpersist", column: "illust_ai_type") {
                        try db.execute("ALTER TABLE illustpersist ADD COLUMN illust_ai_type INTEGER NOT NULL DEFAULT 0;")
                    }
                    if try !db.hasColumn(table: "illustpersist", column: "sanity_level") {
                        try db.execute("ALTER TABLE illustpersist ADD COLUMN sanity_level INTEGER NOT NULL DEFAULT 0;")
                    }
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_illustpersist_time ON illustpersist(time DESC);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_illustpersist_illust_id ON illustpersist(illust_id);")
                }
                if oldVersion < 4 {
                    try Self.createBookmarkStateTable(on: db)
                }
            })
            // Belt-and-suspenders: guarantee `illust_bookmark_state` exists even if an older DB's user_version was already >= 4.
            try Self.createBookmarkStateTable(on: c)
            connection = c
            return c
        }
    }

    @discardableResult
    public func insert(
        _ record: IllustHistoryRecord,
        accountKey: String? = nil,
        isBookmarked: Bool? = nil,
        capturedMutationSeq: UInt64? = nil,
        expectedClearEpoch: UInt64? = nil
    ) throws -> IllustHistoryRecord {
        if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return record }
        let c = try db()
        return try c.transaction {
            if let expectedClearEpoch, currentClearEpoch != expectedClearEpoch { return record }
            let saved = try upsertUnlocked(record, on: c)
            if let accountKey, !accountKey.isEmpty, let isBookmarked {
                let seq = capturedMutationSeq ?? 0
                let resolvedBookmarked: Bool = bookmarkMutationLock.withLock { state in
                    if let newer = state.explicitByAccount[accountKey]?[record.illustId], newer.seq > seq {
                        return newer.isBookmarked
                    }
                    return isBookmarked
                }
                let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
                try upsertBookmarkStateUnlocked(
                    accountKey: accountKey,
                    illustId: record.illustId,
                    isBookmarked: resolvedBookmarked,
                    updatedAt: nowMs,
                    on: c
                )
            }
            return saved
        }
    }

    @discardableResult
    private func upsertUnlocked(_ record: IllustHistoryRecord, on c: SQLiteConnection) throws -> IllustHistoryRecord {
        let existing = try c.query(
            "SELECT id FROM illustpersist WHERE illust_id = ? LIMIT 1;",
            params: [.int(record.illustId)]
        ).first?.int("id")
        var saved = record
        if let existingId = existing {
            try c.execute("""
            INSERT OR REPLACE INTO illustpersist (id, illust_id, user_id, picture_url, title, user_name, time, x_restrict, illust_ai_type, sanity_level)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(existingId),
                .int(record.illustId),
                .int(record.userId),
                .text(record.pictureUrl),
                .optionalText(record.title),
                .optionalText(record.userName),
                .int(record.time),
                .int(record.xRestrict),
                .int(record.illustAIType),
                .int(record.sanityLevel),
            ])
            saved.id = existingId
        } else {
            let rowId = try c.execute("""
            INSERT OR REPLACE INTO illustpersist (illust_id, user_id, picture_url, title, user_name, time, x_restrict, illust_ai_type, sanity_level)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(record.illustId),
                .int(record.userId),
                .text(record.pictureUrl),
                .optionalText(record.title),
                .optionalText(record.userName),
                .int(record.time),
                .int(record.xRestrict),
                .int(record.illustAIType),
                .int(record.sanityLevel),
            ])
            saved.id = Int(rowId)
        }
        return saved
    }

    public func hasAnyData() throws -> Bool {
        try !db().query("SELECT 1 FROM illustpersist LIMIT 1;").isEmpty
    }

    public func all(newestFirst: Bool = true) throws -> [IllustHistoryRecord] {
        let order = newestFirst ? "DESC" : "ASC"
        let rows = try db().query("SELECT * FROM illustpersist ORDER BY time \(order);")
        return rows.map(Self.decodeRow)
    }

    public func search(_ word: String, newestFirst: Bool = true) throws -> [IllustHistoryRecord] {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return try all(newestFirst: newestFirst) }
        let escaped = trimmed
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        let pattern = "%\(escaped)%"
        let order = newestFirst ? "DESC" : "ASC"
        let rows = try db().query(
            """
            SELECT * FROM illustpersist
            WHERE title LIKE ? ESCAPE '\\'
               OR user_name LIKE ? ESCAPE '\\'
               OR CAST(illust_id AS TEXT) LIKE ? ESCAPE '\\'
            ORDER BY time \(order);
            """,
            params: [.text(pattern), .text(pattern), .text(pattern)]
        )
        return rows.map(Self.decodeRow)
    }

    /// Matches Dart `IllustPersistProvider.delete(id)`: deletes by `illust_id` and purges local history bookmark rows.
    /// Does NOT erase in-memory `explicitByAccount` because deleting local browsing history does not unbookmark on Pixiv,
    /// and in-flight slow GETs must still reconcile against confirmed session bookmark mutations.
    public func delete(illustId: Int) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM illustpersist WHERE illust_id = ?;", params: [.int(illustId)])
            try c.execute("DELETE FROM illust_bookmark_state WHERE illust_id = ?;", params: [.int(illustId)])
        }
    }

    private let clearEpochLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    public var currentClearEpoch: UInt64 { clearEpochLock.withLock { $0 } }

    public func deleteAll() throws {
        let c = try db()
        try c.withLock { conn in
            try conn.transaction {
                try conn.execute("DELETE FROM illustpersist;")
                try conn.execute("DELETE FROM illust_bookmark_state;")
            }
            // Advance clear epoch strictly AFTER COMMIT succeeds and BEFORE releasing `c.lock`
            // so no concurrent writer waiting on `c.lock` can slip in with a stale `expectedClearEpoch`.
            clearEpochLock.withLock { $0 &+= 1 }
        }
    }

    public func exportJSON() throws -> Data {
        let list = try all(newestFirst: false)
        return try JSONEncoder().encode(list)
    }

    public func importJSON(_ data: Data) throws {
        let items = try JSONDecoder().decode([IllustHistoryRecord].self, from: data)
        guard !items.isEmpty else { return }
        let c = try db()
        try c.transaction {
            for var item in items {
                // Preserve newer local browsing timestamp when merging an older backup.
                if let existingTime = try c.query(
                    "SELECT time FROM illustpersist WHERE illust_id = ? LIMIT 1;",
                    params: [.int(item.illustId)]
                ).first?.int64("time"), existingTime > item.time {
                    continue
                }
                item.id = nil
                _ = try upsertUnlocked(item, on: c)
            }
        }
    }

    /// Atomically replaces the entire illust history table from a backup JSON array inside a single
    /// SQLite lock + transaction (used for rollback so the table can never be left half-cleared).
    public func replaceAllFromBackupJSON(_ data: Data) throws {
        let items = try JSONDecoder().decode([IllustHistoryRecord].self, from: data)
        let c = try db()
        try c.withLock { conn in
            try conn.transaction {
                try conn.execute("DELETE FROM illustpersist;")
                for var item in items {
                    item.id = nil
                    _ = try upsertUnlocked(item, on: conn)
                }
            }
        }
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    /// Permanently closes this store instance so detached background tasks from a retired
    /// `PixAPRuntime` can never lazily reopen `illustpersist.db`.
    public func retire() {
        let old: SQLiteConnection? = connLock.withLock {
            isRetired = true
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    static func decodeRow(_ row: SQLiteRow) -> IllustHistoryRecord {
        IllustHistoryRecord(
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
    }
}

// MARK: - Search Tag History (`tag.db` [NOT `tags.db`!], v3, table: `tag`, PK: `_id`)

public struct TagHistoryRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var name: String
    public var translatedName: String
    public var type: Int?

    enum CodingKeys: String, CodingKey {
        case id = "_id"
        case name
        case translatedName = "translated_name"
        case type
    }

    public init(id: Int? = nil, name: String, translatedName: String = "", type: Int? = 0) {
        self.id = id
        self.name = name
        self.translatedName = translatedName
        self.type = type
    }
}

/// Exact legacy JSON backup format (preserving historical typo key `"tagHisotry"`).
public struct ExportTagHistoryPayload: Codable, Equatable, Sendable {
    public var tagHisotry: [TagHistoryRecord]?
    public var bookTags: [String]?

    public init(tagHisotry: [TagHistoryRecord]? = nil, bookTags: [String]? = nil) {
        self.tagHisotry = tagHisotry
        self.bookTags = bookTags
    }
}

public final class TagHistoryStore: @unchecked Sendable {
    /// Exact legacy filename on disk (`tableTag = 'tag'`, `${tableTag}.db`).
    public static let filename = "tag.db"
    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 3, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS tag (
                    _id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    translated_name TEXT NOT NULL,
                    type INTEGER
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_tag_type_id ON tag(type, _id DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_tag_name_type ON tag(name, type);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2, try !db.hasColumn(table: "tag", column: "type") {
                    try db.execute("ALTER TABLE tag ADD type INTEGER;")
                }
                if oldVersion < 3 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_tag_type_id ON tag(type, _id DESC);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_tag_name_type ON tag(name, type);")
                }
            })
            connection = c
            return c
        }
    }

    public func all(type: Int? = nil) throws -> [TagHistoryRecord] {
        let rows: [SQLiteRow]
        if let type {
            rows = try db().query(
                "SELECT _id, name, translated_name, type FROM tag WHERE type = ? OR (type IS NULL AND ? = 0) ORDER BY _id DESC;",
                params: [.int(type), .int(type)]
            )
        } else {
            rows = try db().query("SELECT _id, name, translated_name, type FROM tag ORDER BY _id DESC;")
        }
        return rows.map {
            TagHistoryRecord(
                id: $0.int("_id"),
                name: $0.string("name") ?? "",
                translatedName: $0.string("translated_name") ?? "",
                type: $0.int("type")
            )
        }
    }

    @discardableResult
    public func insert(name: String, translatedName: String = "", type: Int = 0) throws -> TagHistoryRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TagHistoryRecord(name: "", translatedName: "", type: type)
        }
        let c = try db()
        return try c.transaction {
            try c.execute(
                "DELETE FROM tag WHERE name = ? AND (type = ? OR (type IS NULL AND ? = 0));",
                params: [.text(trimmed), .int(type), .int(type)]
            )
            let rowId = try c.execute(
                "INSERT INTO tag (name, translated_name, type) VALUES (?, ?, ?);",
                params: [.text(trimmed), .text(translatedName), .int(type)]
            )
            return TagHistoryRecord(id: Int(rowId), name: trimmed, translatedName: translatedName, type: type)
        }
    }

    public func delete(id: Int) throws {
        try db().execute("DELETE FROM tag WHERE _id = ?;", params: [.int(id)])
    }

    public func delete(name: String, type: Int = 0) throws {
        try db().execute(
            "DELETE FROM tag WHERE name = ? AND (type = ? OR (type IS NULL AND ? = 0));",
            params: [.text(name), .int(type), .int(type)]
        )
    }

    public func deleteAll(type: Int = 0) throws {
        try db().execute(
            "DELETE FROM tag WHERE type = ? OR (type IS NULL AND ? = 0);",
            params: [.int(type), .int(type)]
        )
    }

    public func exportJSON() throws -> Data {
        let allItems = try all(type: nil).map {
            TagHistoryRecord(id: nil, name: $0.name, translatedName: $0.translatedName, type: $0.type ?? 0)
        }
        return try JSONEncoder().encode(ExportTagHistoryPayload(tagHisotry: allItems, bookTags: nil))
    }

    public func importJSON(_ data: Data) throws {
        let payload = try JSONDecoder().decode(ExportTagHistoryPayload.self, from: data)
        guard let imported = payload.tagHisotry else { return }
        let c = try db()
        try c.transaction {
            let existingRows = try c.query("SELECT name, type FROM tag;")
            var existingKeys = Set(existingRows.map { "\($0.string("name") ?? "")|\($0.int("type") ?? 0)" })
            for item in imported {
                let key = "\(item.name)|\(item.type ?? 0)"
                if !existingKeys.insert(key).inserted { continue }
                try c.execute(
                    "INSERT INTO tag (name, translated_name, type) VALUES (?, ?, ?);",
                    params: [.text(item.name), .text(item.translatedName), .int(item.type ?? 0)]
                )
            }
        }
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }
}

// MARK: - Key-Value Store (`kvpair.db`, v2, table: `kvpair`, PK: `_id`)

public struct KeyValueRecord: Codable, Equatable, Sendable {
    public var id: Int?
    public var key: String
    public var value: String
    public var expireTime: Int64
    public var dateTime: Int64

    public init(id: Int? = nil, key: String, value: String, expireTime: Int64, dateTime: Int64) {
        self.id = id
        self.key = key
        self.value = value
        self.expireTime = expireTime
        self.dateTime = dateTime
    }
}

public final class KeyValueStore: @unchecked Sendable {
    public static let filename = "kvpair.db"
    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS kvpair (
                    _id INTEGER PRIMARY KEY AUTOINCREMENT,
                    key TEXT NOT NULL,
                    value TEXT NOT NULL,
                    expire_time INTEGER NOT NULL,
                    date_time INTEGER NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_kvpair_key ON kvpair(key);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_kvpair_key ON kvpair(key);")
                }
            })
            connection = c
            return c
        }
    }

    public func get(_ key: String) throws -> KeyValueRecord? {
        let rows = try db().query("SELECT * FROM kvpair WHERE key = ? LIMIT 1;", params: [.text(key)])
        return rows.first.map {
            KeyValueRecord(
                id: $0.int("_id"),
                key: $0.string("key") ?? "",
                value: $0.string("value") ?? "",
                expireTime: $0.int64("expire_time") ?? 0,
                dateTime: $0.int64("date_time") ?? 0
            )
        }
    }

    public func set(_ record: KeyValueRecord) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM kvpair WHERE key = ?;", params: [.text(record.key)])
            try c.execute(
                "INSERT INTO kvpair (key, value, expire_time, date_time) VALUES (?, ?, ?, ?);",
                params: [.text(record.key), .text(record.value), .int(record.expireTime), .int(record.dateTime)]
            )
        }
    }

    public func remove(_ key: String) throws {
        try db().execute("DELETE FROM kvpair WHERE key = ?;", params: [.text(key)])
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }
}

// MARK: - Novel History (`Novelpersist.db`, v2) & Viewer Offset (`NovelViewerPersist.db`, v2)

public struct NovelHistoryRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var novelId: Int
    public var userId: Int
    public var pictureUrl: String
    public var title: String
    public var userName: String
    public var time: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case novelId = "novel_id"
        case userId = "user_id"
        case pictureUrl = "picture_url"
        case title
        case userName = "user_name"
        case time
    }

    public init(
        id: Int? = nil,
        novelId: Int,
        userId: Int,
        pictureUrl: String,
        title: String,
        userName: String,
        time: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.novelId = novelId
        self.userId = userId
        self.pictureUrl = pictureUrl
        self.title = title
        self.userName = userName
        self.time = time
    }
}

public final class NovelHistoryStore: @unchecked Sendable {
    public static let filename = "Novelpersist.db"
    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS Novelpersist (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    novel_id INTEGER NOT NULL,
                    user_id INTEGER NOT NULL,
                    picture_url TEXT NOT NULL,
                    title TEXT NOT NULL,
                    user_name TEXT NOT NULL,
                    time INTEGER NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_novelpersist_time ON Novelpersist(time DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_novelpersist_novel_id ON Novelpersist(novel_id);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_novelpersist_time ON Novelpersist(time DESC);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_novelpersist_novel_id ON Novelpersist(novel_id);")
                }
            })
            connection = c
            return c
        }
    }

    private let clearEpochLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    private let novelDeleteVersionLock = OSAllocatedUnfairLock<[Int: UInt64]>(initialState: [:])
    public var currentClearEpoch: UInt64 { clearEpochLock.withLock { $0 } }

    public func currentDeletionVersion(forNovelId novelId: Int) -> UInt64 {
        novelDeleteVersionLock.withLock { $0[novelId] ?? 0 }
    }

    @discardableResult
    public func insert(
        _ record: NovelHistoryRecord,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil
    ) throws -> NovelHistoryRecord {
        let c = try db()
        return try c.withLock { conn in
            if let expected = expectedClearEpoch, currentClearEpoch != expected {
                return record
            }
            if let expectedDel = expectedNovelDeletionVersion,
               currentDeletionVersion(forNovelId: record.novelId) != expectedDel {
                return record
            }
            return try conn.transaction {
                try upsertUnlocked(record, on: conn)
            }
        }
    }

    @discardableResult
    private func upsertUnlocked(_ record: NovelHistoryRecord, on c: SQLiteConnection) throws -> NovelHistoryRecord {
        let existing = try c.query(
            "SELECT id FROM Novelpersist WHERE novel_id = ? LIMIT 1;",
            params: [.int(record.novelId)]
        ).first?.int("id")
        var saved = record
        if let existingId = existing {
            try c.execute("""
            INSERT OR REPLACE INTO Novelpersist (id, novel_id, user_id, picture_url, title, user_name, time)
            VALUES (?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(existingId),
                .int(record.novelId),
                .int(record.userId),
                .text(record.pictureUrl),
                .text(record.title),
                .text(record.userName),
                .int(record.time),
            ])
            saved.id = existingId
        } else {
            let rowId = try c.execute("""
            INSERT OR REPLACE INTO Novelpersist (novel_id, user_id, picture_url, title, user_name, time)
            VALUES (?, ?, ?, ?, ?, ?);
            """, params: [
                .int(record.novelId),
                .int(record.userId),
                .text(record.pictureUrl),
                .text(record.title),
                .text(record.userName),
                .int(record.time),
            ])
            saved.id = Int(rowId)
        }
        return saved
    }

    public func hasAnyData() throws -> Bool {
        try !db().query("SELECT 1 FROM Novelpersist LIMIT 1;").isEmpty
    }

    public func all() throws -> [NovelHistoryRecord] {
        try db().query("SELECT * FROM Novelpersist ORDER BY time DESC;").map {
            NovelHistoryRecord(
                id: $0.int("id"),
                novelId: $0.int("novel_id") ?? 0,
                userId: $0.int("user_id") ?? 0,
                pictureUrl: $0.string("picture_url") ?? "",
                title: $0.string("title") ?? "",
                userName: $0.string("user_name") ?? "",
                time: $0.int64("time") ?? 0
            )
        }
    }

    public func delete(novelId: Int) throws {
        let c = try db()
        try c.withLock { conn in
            _ = try conn.transaction {
                try conn.execute("DELETE FROM Novelpersist WHERE novel_id = ?;", params: [.int(novelId)])
            }
            // Advance per-novel deletion version strictly AFTER COMMIT succeeds and BEFORE releasing `c.lock`
            // so no concurrent writer holding a stale `expectedNovelDeletionVersion` can resurrect the deleted row.
            novelDeleteVersionLock.withLock { $0[novelId, default: 0] &+= 1 }
        }
    }

    public func deleteAll() throws {
        let c = try db()
        try c.withLock { conn in
            _ = try conn.transaction {
                try conn.execute("DELETE FROM Novelpersist;")
            }
            // Advance clear epoch strictly AFTER COMMIT succeeds and BEFORE releasing `c.lock`
            // so no concurrent writer waiting on `c.lock` can slip in with a stale `expectedClearEpoch`.
            clearEpochLock.withLock { $0 &+= 1 }
        }
    }

    public func exportJSON() throws -> Data {
        try JSONEncoder().encode(try all())
    }

    public func importJSON(_ data: Data) throws {
        let items = try JSONDecoder().decode([NovelHistoryRecord].self, from: data)
        guard !items.isEmpty else { return }
        let c = try db()
        try c.transaction {
            for var item in items {
                // Preserve newer local browsing timestamp when merging an older backup.
                if let existingTime = try c.query(
                    "SELECT time FROM Novelpersist WHERE novel_id = ? LIMIT 1;",
                    params: [.int(item.novelId)]
                ).first?.int64("time"), existingTime > item.time {
                    continue
                }
                item.id = nil
                _ = try upsertUnlocked(item, on: c)
            }
        }
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }
}

public struct NovelViewerOffsetRecord: Codable, Equatable, Sendable {
    public var id: Int?
    public var novelId: Int
    public var offset: Double

    public init(id: Int? = nil, novelId: Int, offset: Double) {
        self.id = id
        self.novelId = novelId
        self.offset = offset
    }
}

public final class NovelViewerStore: @unchecked Sendable {
    public static let filename = "NovelViewerPersist.db"
    private let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS NovelViewerPersist (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    novel_id INTEGER NOT NULL,
                    offset REAL NOT NULL
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_novelviewer_novel_id ON NovelViewerPersist(novel_id);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_novelviewer_novel_id ON NovelViewerPersist(novel_id);")
                }
            })
            connection = c
            return c
        }
    }

    public func offset(forNovelId novelId: Int) throws -> NovelViewerOffsetRecord? {
        try db().query(
            "SELECT id, novel_id, offset FROM NovelViewerPersist WHERE novel_id = ? LIMIT 1;",
            params: [.int(novelId)]
        ).first.map {
            NovelViewerOffsetRecord(
                id: $0.int("id"),
                novelId: $0.int("novel_id") ?? novelId,
                offset: $0.double("offset") ?? 0
            )
        }
    }

    public func saveOffset(_ offset: Double, forNovelId novelId: Int) throws {
        let c = try db()
        try c.transaction {
            let existing = try c.query(
                "SELECT id FROM NovelViewerPersist WHERE novel_id = ? LIMIT 1;",
                params: [.int(novelId)]
            ).first?.int("id")
            if let existingId = existing {
                try c.execute(
                    "UPDATE NovelViewerPersist SET offset = ? WHERE id = ?;",
                    params: [.double(offset), .int(existingId)]
                )
            } else {
                try c.execute(
                    "INSERT INTO NovelViewerPersist (novel_id, offset) VALUES (?, ?);",
                    params: [.int(novelId), .double(offset)]
                )
            }
        }
    }

    public func delete(novelId: Int) throws {
        try db().execute("DELETE FROM NovelViewerPersist WHERE novel_id = ?;", params: [.int(novelId)])
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }
}

// MARK: - Unified Browsing History Export / Import (Illust + Novel, Backward-Compatible)

/// Unified browsing history backup container merging illust & novel browsing histories into one file.
/// Imports also remain 100% backward-compatible with legacy standalone illust-only or novel-only JSON arrays.
public struct CombinedBrowsingHistoryPayload: Codable, Equatable, Sendable {
    public static let formatIdentifier = "pixap_browsing_history_v1"

    public let backupFormat: String
    public let schemaVersion: Int
    public let exportedAt: Date
    public let illustHistory: [IllustHistoryRecord]
    public let novelHistory: [NovelHistoryRecord]

    enum CodingKeys: String, CodingKey {
        case backupFormat = "backup_format"
        case schemaVersion = "schema_version"
        case exportedAt = "exported_at"
        case illustHistory = "illust_history"
        case novelHistory = "novel_history"
    }

    public init(
        backupFormat: String = Self.formatIdentifier,
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        illustHistory: [IllustHistoryRecord],
        novelHistory: [NovelHistoryRecord]
    ) {
        self.backupFormat = backupFormat
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.illustHistory = illustHistory
        self.novelHistory = novelHistory
    }
}

public struct BrowsingHistoryImportOutcome: Equatable, Sendable {
    public let importedIllustCount: Int
    public let importedNovelCount: Int
    public let importedIllust: Bool
    public let importedNovel: Bool

    public init(
        importedIllustCount: Int = 0,
        importedNovelCount: Int = 0,
        importedIllust: Bool = false,
        importedNovel: Bool = false
    ) {
        self.importedIllustCount = importedIllustCount
        self.importedNovelCount = importedNovelCount
        self.importedIllust = importedIllust
        self.importedNovel = importedNovel
    }
}

public enum BrowsingHistoryBackupCodec {
    public static func exportCombinedJSON(
        illustStore: IllustHistoryStore,
        novelStore: NovelHistoryStore
    ) throws -> Data {
        let payload = CombinedBrowsingHistoryPayload(
            illustHistory: try illustStore.all(),
            novelHistory: try novelStore.all()
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(payload)
    }

    /// Commits illust + novel history payloads with an atomic single-transaction compensating rollback
    /// on `illustStore` if `novelStore` fails, preventing half-imported state across the two SQLite files.
    private static func commitBothWithRollback(
        illustData: Data?,
        novelData: Data?,
        illustStore: IllustHistoryStore,
        novelStore: NovelHistoryStore
    ) throws {
        let shouldWriteIllust = illustData != nil
        let shouldWriteNovel = novelData != nil
        // Require a verified pre-import snapshot BEFORE mutating either store when both stores participate.
        let backupBeforeIllust: Data? = (shouldWriteIllust && shouldWriteNovel)
            ? try illustStore.exportJSON()
            : nil

        if let illustData {
            try illustStore.importJSON(illustData)
        }
        if let novelData {
            do {
                try novelStore.importJSON(novelData)
            } catch let novelError {
                if let backupBeforeIllust {
                    do {
                        try illustStore.replaceAllFromBackupJSON(backupBeforeIllust)
                    } catch let rollbackError {
                        throw NSError(
                            domain: "PixAPCore.BrowsingHistoryBackupCodec",
                            code: 500,
                            userInfo: [
                                NSLocalizedDescriptionKey: "Novel history import failed (\(novelError.localizedDescription)) and illust rollback also failed (\(rollbackError.localizedDescription))"
                            ]
                        )
                    }
                }
                throw novelError
            }
        }
    }

    /// Imports either the new unified `CombinedBrowsingHistoryPayload` OR legacy standalone
    /// `[IllustHistoryRecord]` / `[NovelHistoryRecord]` JSON arrays (including empty `[]`).
    @discardableResult
    public static func importHistoryJSON(
        _ data: Data,
        illustStore: IllustHistoryStore,
        novelStore: NovelHistoryStore
    ) throws -> BrowsingHistoryImportOutcome {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601

        // 1. Unified combined history backup (`pixap_browsing_history_v1`)
        if let combined = try? dec.decode(CombinedBrowsingHistoryPayload.self, from: data),
           combined.backupFormat == CombinedBrowsingHistoryPayload.formatIdentifier {
            guard combined.schemaVersion == 1 else {
                throw NSError(
                    domain: "BrowsingHistoryBackupCodec",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Unsupported browsing history backup schemaVersion: \(combined.schemaVersion)"
                    ]
                )
            }
            let illustData: Data? = combined.illustHistory.isEmpty ? nil : try JSONEncoder().encode(combined.illustHistory)
            let novelData: Data? = combined.novelHistory.isEmpty ? nil : try JSONEncoder().encode(combined.novelHistory)
            try commitBothWithRollback(
                illustData: illustData,
                novelData: novelData,
                illustStore: illustStore,
                novelStore: novelStore
            )
            return BrowsingHistoryImportOutcome(
                importedIllustCount: combined.illustHistory.count,
                importedNovelCount: combined.novelHistory.count,
                importedIllust: true,
                importedNovel: true
            )
        }

        // 2. Full settings backup payload (pre-validate ALL declared history fields before writing either store)
        if let full = try? dec.decode(AppSettingsStore.FullSettingsBackupPayload.self, from: data),
           (full.illustHistoryJSONBase64 != nil || full.novelHistoryJSONBase64 != nil) {
            var preparedIllust: (data: Data, count: Int)? = nil
            var preparedNovel: (data: Data, count: Int)? = nil

            if let illustB64 = full.illustHistoryJSONBase64 {
                guard let illustData = Data(base64Encoded: illustB64) else {
                    throw NSError(
                        domain: "PixAPCore.BrowsingHistoryBackupCodec",
                        code: 422,
                        userInfo: [NSLocalizedDescriptionKey: "Corrupted illust history data in backup"]
                    )
                }
                let records = try JSONDecoder().decode([IllustHistoryRecord].self, from: illustData)
                preparedIllust = (illustData, records.count)
            }
            if let novelB64 = full.novelHistoryJSONBase64 {
                guard let novelData = Data(base64Encoded: novelB64) else {
                    throw NSError(
                        domain: "PixAPCore.BrowsingHistoryBackupCodec",
                        code: 422,
                        userInfo: [NSLocalizedDescriptionKey: "Corrupted novel history data in backup"]
                    )
                }
                let records = try JSONDecoder().decode([NovelHistoryRecord].self, from: novelData)
                preparedNovel = (novelData, records.count)
            }

            try commitBothWithRollback(
                illustData: (preparedIllust?.count ?? 0) > 0 ? preparedIllust?.data : nil,
                novelData: (preparedNovel?.count ?? 0) > 0 ? preparedNovel?.data : nil,
                illustStore: illustStore,
                novelStore: novelStore
            )
            return BrowsingHistoryImportOutcome(
                importedIllustCount: preparedIllust?.count ?? 0,
                importedNovelCount: preparedNovel?.count ?? 0,
                importedIllust: preparedIllust != nil,
                importedNovel: preparedNovel != nil
            )
        }

        // 3. Legacy standalone illust-only or novel-only JSON array (including valid empty `[]`)
        if let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            if let first = rawArray.first {
                if first["illust_id"] != nil {
                    let records = try JSONDecoder().decode([IllustHistoryRecord].self, from: data)
                    try illustStore.importJSON(data)
                    return BrowsingHistoryImportOutcome(
                        importedIllustCount: records.count,
                        importedNovelCount: 0,
                        importedIllust: true,
                        importedNovel: false
                    )
                }
                if first["novel_id"] != nil {
                    let records = try JSONDecoder().decode([NovelHistoryRecord].self, from: data)
                    try novelStore.importJSON(data)
                    return BrowsingHistoryImportOutcome(
                        importedIllustCount: 0,
                        importedNovelCount: records.count,
                        importedIllust: false,
                        importedNovel: true
                    )
                }
            } else {
                return BrowsingHistoryImportOutcome(importedIllust: true, importedNovel: true)
            }
        }

        throw NSError(
            domain: "PixAPCore.BrowsingHistoryBackupCodec",
            code: 422,
            userInfo: [NSLocalizedDescriptionKey: "Unrecognized browsing history backup format"]
        )
    }
}
