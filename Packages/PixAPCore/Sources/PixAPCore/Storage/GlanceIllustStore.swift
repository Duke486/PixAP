import Foundation

/// Shared record for `glanceillustpersist.db` (`table: glanceillustpersist`, v3),
/// read directly by both the main app and the `Tinker` Widget Extension (retiring `FMDB`).
public struct GlanceIllustRecord: Equatable, Sendable {
    public var id: Int?
    public var illustId: Int
    public var userId: Int
    public var pictureUrl: String
    public var type: String
    public var title: String?
    public var largeUrl: String?
    public var originalUrl: String?
    public var userName: String?
    public var time: Int64
    public var thumbnail: Data?

    public init(
        id: Int? = nil,
        illustId: Int,
        userId: Int,
        pictureUrl: String,
        type: String,
        title: String? = nil,
        largeUrl: String? = nil,
        originalUrl: String? = nil,
        userName: String? = nil,
        time: Int64 = Int64(Date().timeIntervalSince1970 * 1_000_000),
        thumbnail: Data? = nil
    ) {
        self.id = id
        self.illustId = illustId
        self.userId = userId
        self.pictureUrl = pictureUrl
        self.type = type
        self.title = title
        self.largeUrl = largeUrl
        self.originalUrl = originalUrl
        self.userName = userName
        self.time = time
        self.thumbnail = thumbnail
    }
}

public final class GlanceIllustStore: @unchecked Sendable {
    public static let table = "glanceillustpersist"
    public let path: String
    private let connLock = NSLock()
    private var connection: SQLiteConnection?

    public init(locations: StorageLocations) {
        self.path = locations.glanceDatabasePath
    }

    public init(databasePath: String) {
        self.path = databasePath
    }

    private func db(readOnly: Bool = false) throws -> SQLiteConnection {
        if readOnly {
            return try SQLiteConnection(path: path, readOnly: true)
        }
        return try connLock.withLock {
            if let connection { return connection }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 4, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS \(Self.table) (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    illust_id INTEGER NOT NULL,
                    user_id INTEGER NOT NULL,
                    picture_url TEXT NOT NULL,
                    type TEXT NOT NULL,
                    title TEXT,
                    large_url TEXT,
                    original_url TEXT,
                    user_name TEXT,
                    time INTEGER NOT NULL,
                    thumbnail BLOB
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_type_time ON \(Self.table)(type, time DESC);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_type_time_illust ON \(Self.table)(type, time, illust_id);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_illust_id ON \(Self.table)(illust_id);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    if try !db.hasColumn(table: Self.table, column: "original_url") {
                        try db.execute("ALTER TABLE \(Self.table) ADD original_url TEXT;")
                    }
                    if try !db.hasColumn(table: Self.table, column: "large_url") {
                        try db.execute("ALTER TABLE \(Self.table) ADD large_url TEXT;")
                    }
                }
                if oldVersion < 3 {
                    if try !db.hasColumn(table: Self.table, column: "thumbnail") {
                        try db.execute("ALTER TABLE \(Self.table) ADD thumbnail BLOB;")
                    }
                }
                if oldVersion < 4 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_type_time ON \(Self.table)(type, time DESC);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_type_time_illust ON \(Self.table)(type, time, illust_id);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_glance_illust_id ON \(Self.table)(illust_id);")
                }
            })
            connection = c
            return c
        }
    }

    public func replaceSource(type: String, entries: [GlanceIllustRecord]) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM \(Self.table) WHERE type = ?;", params: [.text(type)])
            for entry in entries {
                try c.execute("""
                INSERT INTO \(Self.table)
                (illust_id, user_id, picture_url, type, title, large_url, original_url, user_name, time, thumbnail)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """, params: [
                    .int(entry.illustId),
                    .int(entry.userId),
                    .text(entry.pictureUrl),
                    .text(type),
                    .optionalText(entry.title),
                    .optionalText(entry.largeUrl),
                    .optionalText(entry.originalUrl),
                    .optionalText(entry.userName),
                    .int(entry.time),
                    .optionalBlob(entry.thumbnail),
                ])
            }
        }
    }

    public func saveThumbnails(type: String, time: Int64, thumbnails: [Int: Data]) throws {
        guard !thumbnails.isEmpty else { return }
        let c = try db()
        try c.transaction {
            for (illustId, data) in thumbnails {
                try c.execute("""
                UPDATE \(Self.table) SET thumbnail = ?
                WHERE type = ? AND time = ? AND illust_id = ?;
                """, params: [.blob(data), .text(type), .int(time), .int(illustId)])
            }
        }
    }

    /// Reads up to `limit` entries for the given widget source `type` (`"recom"`, `"rank"`, `"follow_illust"`).
    /// Safe to call from Widget Extensions in read-only mode.
    public func fetch(type: String, limit: Int = 40, readOnly: Bool = false) throws -> [GlanceIllustRecord] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let c = try db(readOnly: readOnly)
        defer { if readOnly { c.close() } }
        let rows = try c.query(
            "SELECT * FROM \(Self.table) WHERE type = ? ORDER BY time DESC LIMIT ?;",
            params: [.text(type), .int(limit)]
        )
        return rows.map {
            GlanceIllustRecord(
                id: $0.int("id"),
                illustId: $0.int("illust_id") ?? 0,
                userId: $0.int("user_id") ?? 0,
                pictureUrl: $0.string("picture_url") ?? "",
                type: $0.string("type") ?? type,
                title: $0.string("title"),
                largeUrl: $0.string("large_url"),
                originalUrl: $0.string("original_url"),
                userName: $0.string("user_name"),
                time: $0.int64("time") ?? 0,
                thumbnail: $0.blob("thumbnail")
            )
        }
    }

    public func deleteAll() throws {
        try db().execute("DELETE FROM \(Self.table);")
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    /// Convenience static helper for `Tinker` Widget Extension using pure `libsqlite3` (no `FMDB`).
    public static func fetchForWidget(
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier,
        limit: Int = 40
    ) -> [GlanceIllustRecord] {
        let selectedType = UserDefaults(suiteName: appGroupIdentifier)?.string(forKey: "widget_illust_type") ?? "recom"
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            return []
        }
        let dbPath = container.appendingPathComponent("DB/glanceillustpersist.db").path
        let store = GlanceIllustStore(databasePath: dbPath)
        return ((try? store.fetch(type: selectedType, limit: limit, readOnly: true)) ?? []).shuffled()
    }
}
