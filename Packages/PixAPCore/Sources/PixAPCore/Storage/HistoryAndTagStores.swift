import Foundation
import os

// MARK: - Illust Browsing History (`illustpersist.db`, v2, table: `illustpersist`)

public struct IllustHistoryRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var illustId: Int
    public var userId: Int
    public var pictureUrl: String
    public var title: String?
    public var userName: String?
    public var time: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case illustId = "illust_id"
        case userId = "user_id"
        case pictureUrl = "picture_url"
        case title
        case userName = "user_name"
        case time
    }

    public init(
        id: Int? = nil,
        illustId: Int,
        userId: Int,
        pictureUrl: String,
        title: String? = nil,
        userName: String? = nil,
        time: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.illustId = illustId
        self.userId = userId
        self.pictureUrl = pictureUrl
        self.title = title
        self.userName = userName
        self.time = time
    }
}

public final class IllustHistoryStore: Sendable {
    public static let filename = "illustpersist.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS illustpersist (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    illust_id INTEGER NOT NULL,
                    user_id INTEGER NOT NULL,
                    picture_url TEXT NOT NULL,
                    title TEXT,
                    user_name TEXT,
                    time INTEGER NOT NULL
                );
                """)
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2 {
                    if try !db.hasColumn(table: "illustpersist", column: "title") {
                        try db.execute("ALTER TABLE illustpersist ADD title TEXT;")
                    }
                    if try !db.hasColumn(table: "illustpersist", column: "user_name") {
                        try db.execute("ALTER TABLE illustpersist ADD user_name TEXT;")
                    }
                }
            })
            conn = c
            return c
        }
    }

    @discardableResult
    public func insert(_ record: IllustHistoryRecord) throws -> IllustHistoryRecord {
        let c = try db()
        return try c.transaction {
            let existing = try c.query(
                "SELECT id FROM illustpersist WHERE illust_id = ? LIMIT 1;",
                params: [.int(record.illustId)]
            ).first?.int("id")
            var saved = record
            if let existingId = existing {
                try c.execute("""
                INSERT OR REPLACE INTO illustpersist (id, illust_id, user_id, picture_url, title, user_name, time)
                VALUES (?, ?, ?, ?, ?, ?, ?);
                """, params: [
                    .int(existingId),
                    .int(record.illustId),
                    .int(record.userId),
                    .text(record.pictureUrl),
                    .optionalText(record.title),
                    .optionalText(record.userName),
                    .int(record.time),
                ])
                saved.id = existingId
            } else {
                let rowId = try c.execute("""
                INSERT OR REPLACE INTO illustpersist (illust_id, user_id, picture_url, title, user_name, time)
                VALUES (?, ?, ?, ?, ?, ?);
                """, params: [
                    .int(record.illustId),
                    .int(record.userId),
                    .text(record.pictureUrl),
                    .optionalText(record.title),
                    .optionalText(record.userName),
                    .int(record.time),
                ])
                saved.id = Int(rowId)
            }
            return saved
        }
    }

    public func all(newestFirst: Bool = true) throws -> [IllustHistoryRecord] {
        let order = newestFirst ? "DESC" : "ASC"
        let rows = try db().query("SELECT * FROM illustpersist ORDER BY time \(order);")
        return rows.map(Self.decodeRow)
    }

    public func search(_ word: String, newestFirst: Bool = true) throws -> [IllustHistoryRecord] {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return try all(newestFirst: newestFirst) }
        let pattern = "%\(trimmed)%"
        let order = newestFirst ? "DESC" : "ASC"
        let rows = try db().query(
            "SELECT * FROM illustpersist WHERE title LIKE ? OR user_name LIKE ? ORDER BY time \(order);",
            params: [.text(pattern), .text(pattern)]
        )
        return rows.map(Self.decodeRow)
    }

    /// Matches Dart `IllustPersistProvider.delete(id)`: deletes by `illust_id`!
    public func delete(illustId: Int) throws {
        try db().execute("DELETE FROM illustpersist WHERE illust_id = ?;", params: [.int(illustId)])
    }

    public func deleteAll() throws {
        try db().execute("DELETE FROM illustpersist;")
    }

    public func exportJSON() throws -> Data {
        let list = try all(newestFirst: false)
        return try JSONEncoder().encode(list)
    }

    public func importJSON(_ data: Data) throws {
        let items = try JSONDecoder().decode([IllustHistoryRecord].self, from: data)
        for var item in items {
            item.id = nil
            _ = try insert(item)
        }
    }

    public func close() {
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
            return existing
        }
        old?.close()
    }

    private static func decodeRow(_ row: SQLiteRow) -> IllustHistoryRecord {
        IllustHistoryRecord(
            id: row.int("id"),
            illustId: row.int("illust_id") ?? 0,
            userId: row.int("user_id") ?? 0,
            pictureUrl: row.string("picture_url") ?? "",
            title: row.string("title"),
            userName: row.string("user_name"),
            time: row.int64("time") ?? 0
        )
    }
}

// MARK: - Search Tag History (`tag.db` [NOT `tags.db`!], v2, table: `tag`, PK: `_id`)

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

public final class TagHistoryStore: Sendable {
    /// Exact legacy filename on disk (`tableTag = 'tag'`, `${tableTag}.db`).
    public static let filename = "tag.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 2, onCreate: { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS tag (
                    _id INTEGER PRIMARY KEY AUTOINCREMENT,
                    name TEXT NOT NULL,
                    translated_name TEXT NOT NULL,
                    type INTEGER
                );
                """)
            }, onUpgrade: { db, oldVersion, _ in
                if oldVersion < 2, try !db.hasColumn(table: "tag", column: "type") {
                    try db.execute("ALTER TABLE tag ADD type INTEGER;")
                }
            })
            conn = c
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
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
            return existing
        }
        old?.close()
    }
}

// MARK: - Key-Value Store (`kvpair.db`, v1, table: `kvpair`, PK: `_id`)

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

public final class KeyValueStore: Sendable {
    public static let filename = "kvpair.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 1) { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS kvpair (
                    _id INTEGER PRIMARY KEY AUTOINCREMENT,
                    key TEXT NOT NULL,
                    value TEXT NOT NULL,
                    expire_time INTEGER NOT NULL,
                    date_time INTEGER NOT NULL
                );
                """)
            }
            conn = c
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
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
            return existing
        }
        old?.close()
    }
}

// MARK: - Novel History (`Novelpersist.db`) & Viewer Offset (`NovelViewerPersist.db`)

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

public final class NovelHistoryStore: Sendable {
    public static let filename = "Novelpersist.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 1) { db in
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
            }
            conn = c
            return c
        }
    }

    @discardableResult
    public func insert(_ record: NovelHistoryRecord) throws -> NovelHistoryRecord {
        let c = try db()
        return try c.transaction {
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
        try db().execute("DELETE FROM Novelpersist WHERE novel_id = ?;", params: [.int(novelId)])
    }

    public func deleteAll() throws {
        try db().execute("DELETE FROM Novelpersist;")
    }

    public func exportJSON() throws -> Data {
        try JSONEncoder().encode(try all())
    }

    public func importJSON(_ data: Data) throws {
        let items = try JSONDecoder().decode([NovelHistoryRecord].self, from: data)
        for var item in items {
            item.id = nil
            _ = try insert(item)
        }
    }

    public func close() {
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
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

public final class NovelViewerStore: Sendable {
    public static let filename = "NovelViewerPersist.db"
    private let path: String
    private let connLock = OSAllocatedUnfairLock<SQLiteConnection?>(initialState: nil)

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
    }

    private func db() throws -> SQLiteConnection {
        try connLock.withLock { conn in
            if let conn { return conn }
            let c = try SQLiteConnection(path: path)
            try c.migrate(to: 1) { db in
                try db.execute("""
                CREATE TABLE IF NOT EXISTS NovelViewerPersist (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    novel_id INTEGER NOT NULL,
                    offset REAL NOT NULL
                );
                """)
            }
            conn = c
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
        let old = connLock.withLock { conn -> SQLiteConnection? in
            let existing = conn
            conn = nil
            return existing
        }
        old?.close()
    }
}
