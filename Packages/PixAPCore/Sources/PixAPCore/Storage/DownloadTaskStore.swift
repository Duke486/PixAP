import Foundation

public enum DownloadTaskStatus: Int, Codable, Sendable {
    case queued = 0
    case running = 1
    case completed = 2
    case failed = 3
    case allFilter = 10
}

/// 1:1 schema-compatible record for `task1.db` (`table: task`, v4).
public struct DownloadTaskRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var title: String
    public var userName: String
    public var url: String
    public var sanityLevel: Int?
    public var illustId: Int
    public var userId: Int
    public var status: Int
    public var fileName: String
    public var medium: String?
    /// Independent content restriction tier (`0` safe, `1` R-18, `2` R-18G); `nil` marks legacy v1–v3 rows.
    public var xRestrict: Int?

    public init(
        id: Int? = nil,
        title: String,
        userName: String,
        url: String,
        sanityLevel: Int? = 2,
        illustId: Int,
        userId: Int,
        status: Int = DownloadTaskStatus.queued.rawValue,
        fileName: String,
        medium: String? = nil,
        xRestrict: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.userName = userName
        self.url = url
        self.sanityLevel = sanityLevel
        self.illustId = illustId
        self.userId = userId
        self.status = status
        self.fileName = fileName
        self.medium = medium
        self.xRestrict = xRestrict
    }
}

public final class DownloadTaskStore: @unchecked Sendable {
    public static let filename = "task1.db"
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
            try c.migrate(to: 4, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS task (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    title TEXT NOT NULL,
                    user_name TEXT NOT NULL,
                    url TEXT NOT NULL,
                    sanity_level INTEGER,
                    illust_id INTEGER NOT NULL,
                    user_id INTEGER NOT NULL,
                    status INTEGER NOT NULL,
                    file_name TEXT NOT NULL,
                    medium TEXT,
                    x_restrict INTEGER
                );
                """)
                try db.execute("CREATE INDEX IF NOT EXISTS idx_task_status_id ON task(status, id);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_task_url ON task(url);")
                try db.execute("CREATE INDEX IF NOT EXISTS idx_task_illust_id ON task(illust_id);")
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2, try !db.hasColumn(table: "task", column: "medium") {
                    try db.execute("ALTER TABLE task ADD medium TEXT;")
                }
                if oldVersion < 3 {
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_task_status_id ON task(status, id);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_task_url ON task(url);")
                    try db.execute("CREATE INDEX IF NOT EXISTS idx_task_illust_id ON task(illust_id);")
                }
                if oldVersion < 4, try !db.hasColumn(table: "task", column: "x_restrict") {
                    try db.execute("ALTER TABLE task ADD x_restrict INTEGER;")
                }
            })
            connection = c
            return c
        }
    }

    @discardableResult
    public func insert(_ record: DownloadTaskRecord) throws -> DownloadTaskRecord {
        let c = try db()
        var saved = record
        if let id = record.id {
            try c.execute("""
            INSERT OR REPLACE INTO task (id, title, user_name, url, sanity_level, illust_id, user_id, status, file_name, medium, x_restrict)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(id),
                .text(record.title),
                .text(record.userName),
                .text(record.url),
                .optionalInt(record.sanityLevel),
                .int(record.illustId),
                .int(record.userId),
                .int(record.status),
                .text(record.fileName),
                .optionalText(record.medium),
                .optionalInt(record.xRestrict),
            ])
        } else {
            let rowId = try c.execute("""
            INSERT OR REPLACE INTO task (title, user_name, url, sanity_level, illust_id, user_id, status, file_name, medium, x_restrict)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .text(record.title),
                .text(record.userName),
                .text(record.url),
                .optionalInt(record.sanityLevel),
                .int(record.illustId),
                .int(record.userId),
                .int(record.status),
                .text(record.fileName),
                .optionalText(record.medium),
                .optionalInt(record.xRestrict),
            ])
            saved.id = Int(rowId)
        }
        return saved
    }

    public func update(_ record: DownloadTaskRecord) throws {
        guard let id = record.id else {
            _ = try insert(record)
            return
        }
        try db().execute("""
        UPDATE task
        SET title = ?, user_name = ?, url = ?, sanity_level = ?, illust_id = ?, user_id = ?, status = ?, file_name = ?, medium = ?, x_restrict = ?
        WHERE id = ?;
        """, params: [
            .text(record.title),
            .text(record.userName),
            .text(record.url),
            .optionalInt(record.sanityLevel),
            .int(record.illustId),
            .int(record.userId),
            .int(record.status),
            .text(record.fileName),
            .optionalText(record.medium),
            .optionalInt(record.xRestrict),
            .int(id),
        ])
    }

    public func updateStatus(id: Int, status: DownloadTaskStatus) throws {
        try db().execute("UPDATE task SET status = ? WHERE id = ?;", params: [.int(status.rawValue), .int(id)])
    }

    public func find(byURL url: String) throws -> DownloadTaskRecord? {
        try db().query("SELECT * FROM task WHERE url = ? LIMIT 1;", params: [.text(url)]).first.map(Self.decodeRow)
    }

    public func find(id: Int) throws -> DownloadTaskRecord? {
        try db().query("SELECT * FROM task WHERE id = ? LIMIT 1;", params: [.int(id)]).first.map(Self.decodeRow)
    }

    public func all(asc: Bool = false) throws -> [DownloadTaskRecord] {
        let dir = asc ? "ASC" : "DESC"
        return try db().query("SELECT * FROM task ORDER BY id \(dir);").map(Self.decodeRow)
    }

    public func query(status: Int, asc: Bool = false) throws -> [DownloadTaskRecord] {
        let dir = asc ? "ASC" : "DESC"
        if status == DownloadTaskStatus.allFilter.rawValue {
            return try db().query("SELECT * FROM task ORDER BY id \(dir);").map(Self.decodeRow)
        }
        return try db().query(
            "SELECT * FROM task WHERE status = ? ORDER BY id \(dir);",
            params: [.int(status)]
        ).map(Self.decodeRow)
    }

    public func delete(id: Int) throws {
        try db().execute("DELETE FROM task WHERE id = ?;", params: [.int(id)])
    }

    public func deleteCompleted() throws {
        try db().execute("DELETE FROM task WHERE status = ?;", params: [.int(DownloadTaskStatus.completed.rawValue)])
    }

    public func deleteAll() throws {
        try db().execute("DELETE FROM task;")
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    private static func decodeRow(_ row: SQLiteRow) -> DownloadTaskRecord {
        DownloadTaskRecord(
            id: row.int("id"),
            title: row.string("title") ?? "",
            userName: row.string("user_name") ?? "",
            url: row.string("url") ?? "",
            sanityLevel: row.int("sanity_level"),
            illustId: row.int("illust_id") ?? 0,
            userId: row.int("user_id") ?? 0,
            status: row.int("status") ?? 0,
            fileName: row.string("file_name") ?? "",
            medium: row.string("medium"),
            xRestrict: row.int("x_restrict")
        )
    }
}
