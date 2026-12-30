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
    /// Persisted JSON array of `[name, translatedName?]` tag pairs for mute-rule reconciliation across restarts.
    public var tagsJson: String?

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
        thumbnail: Data? = nil,
        tagsJson: String? = nil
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
        self.tagsJson = tagsJson
    }

    public static func encodeTags(_ tags: [(String, String?)]) -> String? {
        let payload: [[String]] = tags.map { pair in
            if let translated = pair.1, !translated.isEmpty {
                return [pair.0, translated]
            }
            return [pair.0]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public static func decodeTags(_ json: String?) -> [(String, String?)]? {
        guard let json, let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String]] else {
            return nil
        }
        return arr.compactMap { item in
            guard let name = item.first, !name.isEmpty else { return nil }
            let translated = item.count > 1 && !item[1].isEmpty ? item[1] : nil
            return (name, translated)
        }
    }
}

public final class GlanceIllustStore: @unchecked Sendable {
    public static let table = "glanceillustpersist"
    public static let metaTable = "glance_meta"
    public static let personalizedOwnerMetaKey = "personalized_owner"
    public static let activeOwnerDefaultsKey = "widget_active_account_owner"
    public static let invalidatedOwnerSentinel = "__invalidated__"
    public static let personalizedSourceTypes: Set<String> = ["follow_illust", "recom"]
    public let path: String
    private let appGroupDefaults: UserDefaults?
    private let connLock = NSLock()
    private var connection: SQLiteConnection?
    private var isRetired = false

    public init(locations: StorageLocations, appGroupDefaults: UserDefaults? = nil) {
        self.path = locations.glanceDatabasePath
        self.appGroupDefaults = appGroupDefaults
    }

    public init(databasePath: String, appGroupDefaults: UserDefaults? = nil) {
        self.path = databasePath
        self.appGroupDefaults = appGroupDefaults
    }

    public static func ownerScope(forUserId userId: String?) -> String {
        guard let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return "guest"
        }
        return "u:\(trimmed)"
    }

    /// Resolves the independent active-account marker file in the shared App Group container root
    /// (outside `DB/` so it remains writable even if `glanceillustpersist.db` or `DB/` is locked/read-only).
    public static func activeOwnerMarkerURL(forDatabasePath databasePath: String) -> URL {
        let dbURL = URL(fileURLWithPath: databasePath)
        let parent = dbURL.deletingLastPathComponent()
        if dbURL.lastPathComponent == "glanceillustpersist.db", parent.lastPathComponent == "DB" {
            return parent.deletingLastPathComponent().appendingPathComponent("glance_active_owner.txt")
        }
        return URL(fileURLWithPath: databasePath + ".owner")
    }

    /// Immediately invalidates the shared active-account marker before an account switch or logout commits.
    public static func invalidateSharedActiveOwner(
        glanceDatabasePath: String?,
        appGroupDefaults: UserDefaults? = nil
    ) {
        writeSharedOwnerToken(
            Self.invalidatedOwnerSentinel,
            glanceDatabasePath: glanceDatabasePath,
            appGroupDefaults: appGroupDefaults
        )
    }

    /// Publishes the active account owner (`"u:<userId>"` or `"guest"`) to the shared container for read-side verification.
    public static func syncSharedActiveOwner(
        userId: String?,
        glanceDatabasePath: String?,
        appGroupDefaults: UserDefaults? = nil
    ) {
        writeSharedOwnerToken(
            Self.ownerScope(forUserId: userId),
            glanceDatabasePath: glanceDatabasePath,
            appGroupDefaults: appGroupDefaults
        )
    }

    /// Captures the source type, display preferences, and verified active account owner observed during a widget read session
    /// so `Tinker` can re-verify authorization and settings parity right before submitting an entry to WidgetKit.
    public struct WidgetReadCommitToken: Equatable, Sendable {
        public let sourceType: String
        public let activeOwner: String?
        public let isAuthorizedAtRead: Bool
        public let contentRevision: Int64
        public let followsAppSource: Bool
        public let hideText: Bool

        public init(
            sourceType: String,
            activeOwner: String?,
            isAuthorizedAtRead: Bool,
            contentRevision: Int64 = 0,
            followsAppSource: Bool = false,
            hideText: Bool = false
        ) {
            self.sourceType = sourceType
            self.activeOwner = activeOwner
            self.isAuthorizedAtRead = isAuthorizedAtRead
            self.contentRevision = contentRevision
            self.followsAppSource = followsAppSource
            self.hideText = hideText
        }
    }

    private static func writeSharedOwnerToken(
        _ token: String,
        glanceDatabasePath: String?,
        appGroupDefaults: UserDefaults?
    ) {
        if let glanceDatabasePath, !glanceDatabasePath.isEmpty {
            let markerURL = Self.activeOwnerMarkerURL(forDatabasePath: glanceDatabasePath)
            let parentDir = markerURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            if (try? Data(token.utf8).write(to: markerURL, options: .atomic)) == nil {
                // Fail closed: if atomic marker write fails, remove the file AND invalidate defaults so stale defaults cannot authorize reads.
                try? FileManager.default.removeItem(at: markerURL)
                appGroupDefaults?.set(Self.invalidatedOwnerSentinel, forKey: Self.activeOwnerDefaultsKey)
                return
            }
        }
        appGroupDefaults?.set(token, forKey: Self.activeOwnerDefaultsKey)
    }

    /// Independently resolves the currently authorized user owner (`"u:<userId>"`) from the shared container.
    /// The atomic marker file is strictly mandatory (never falls back to potentially stale UserDefaults alone);
    /// when `appGroupDefaults` is also supplied, both must be present and identical.
    public static func readAuthorizedActiveOwner(
        forDatabasePath databasePath: String,
        appGroupDefaults: UserDefaults? = nil
    ) -> String? {
        let markerURL = Self.activeOwnerMarkerURL(forDatabasePath: databasePath)
        guard let data = try? Data(contentsOf: markerURL),
              let fileToken = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !fileToken.isEmpty else {
            return nil
        }

        if let appGroupDefaults {
            guard let defaultsToken = appGroupDefaults.string(forKey: Self.activeOwnerDefaultsKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !defaultsToken.isEmpty,
                  defaultsToken == fileToken else {
                return nil
            }
        }

        guard fileToken != "guest",
              fileToken != Self.invalidatedOwnerSentinel,
              fileToken.hasPrefix("u:"),
              fileToken.count > 2 else {
            return nil
        }
        return fileToken
    }

    private func resolvedActiveOwner(overrideDefaults: UserDefaults? = nil) -> String? {
        Self.readAuthorizedActiveOwner(
            forDatabasePath: path,
            appGroupDefaults: overrideDefaults ?? appGroupDefaults
        )
    }

    private func db(readOnly: Bool = false) throws -> SQLiteConnection {
        if connLock.withLock({ isRetired }) {
            throw SQLiteError.openFailed(path: path, message: "GlanceIllustStore has been retired")
        }
        if readOnly {
            return try SQLiteConnection(path: path, readOnly: true, enableWAL: false, busyTimeoutMs: 500)
        }
        return try connLock.withLock {
            if isRetired {
                throw SQLiteError.openFailed(path: path, message: "GlanceIllustStore has been retired")
            }
            if let connection { return connection }
            let c = try SQLiteConnection(path: path, readOnly: false, enableWAL: false)
            try c.migrate(to: 5, onCreate: { db in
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
                    thumbnail BLOB,
                    tags_json TEXT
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
                if oldVersion < 5 {
                    if try !db.hasColumn(table: Self.table, column: "tags_json") {
                        try db.execute("ALTER TABLE \(Self.table) ADD tags_json TEXT;")
                    }
                }
            })
            try c.execute("""
            CREATE TABLE IF NOT EXISTS \(Self.metaTable) (
                meta_key TEXT PRIMARY KEY,
                meta_value TEXT NOT NULL
            );
            """)
            connection = c
            return c
        }
    }

    private static func setMetaValue(on c: SQLiteConnection, key: String, value: String) throws {
        try c.execute(
            """
            INSERT INTO \(Self.metaTable) (meta_key, meta_value)
            VALUES (?, ?)
            ON CONFLICT(meta_key) DO UPDATE SET meta_value = excluded.meta_value;
            """,
            params: [.text(key), .text(value)]
        )
    }

    private static func contentRevisionMetaKey(for type: String) -> String {
        "content_rev:\(type)"
    }

    private static func currentContentRevision(on c: SQLiteConnection, type: String) -> Int64 {
        guard Self.hasMetaTable(on: c),
              let raw = try? Self.metaValue(on: c, key: Self.contentRevisionMetaKey(for: type)),
              let val = Int64(raw) else {
            return 0
        }
        return val
    }

    private static func bumpContentRevision(on c: SQLiteConnection, type: String) throws {
        let next = Self.currentContentRevision(on: c, type: type) &+ 1
        try Self.setMetaValue(on: c, key: Self.contentRevisionMetaKey(for: type), value: String(next))
    }

    private static func metaValue(on c: SQLiteConnection, key: String) throws -> String? {
        try c.query(
            "SELECT meta_value FROM \(Self.metaTable) WHERE meta_key = ? LIMIT 1;",
            params: [.text(key)]
        ).first?.string("meta_value")
    }

    /// Verifies against persisted SQLite metadata whether personalized widget sources (`follow_illust`, `recom`)
    /// are confirmed clean or owned by `expectedOwner`. Returns `false` if personalized records belong to
    /// another account or have unrecorded legacy ownership.
    public func isPersonalizedDataClean(forOwner expectedOwner: String) throws -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return true }
        let c = try db()
        if let storedOwner = try Self.metaValue(on: c, key: Self.personalizedOwnerMetaKey) {
            return storedOwner == expectedOwner
        }
        let existing = try c.query(
            "SELECT 1 FROM \(Self.table) WHERE type IN ('follow_illust', 'recom') LIMIT 1;"
        )
        return existing.isEmpty
    }

    /// Atomically purges both personalized widget feeds (`follow_illust` and `recom`) and records
    /// `ownerScope` in a single SQLite transaction so partial cleanup or restart drift cannot occur.
    public func purgePersonalizedSources(ownerScope: String?) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM \(Self.table) WHERE type IN ('follow_illust', 'recom');")
            for pType in Self.personalizedSourceTypes {
                try Self.bumpContentRevision(on: c, type: pType)
            }
            if let ownerScope {
                try Self.setMetaValue(on: c, key: Self.personalizedOwnerMetaKey, value: ownerScope)
            } else {
                try c.execute(
                    "DELETE FROM \(Self.metaTable) WHERE meta_key = ?;",
                    params: [.text(Self.personalizedOwnerMetaKey)]
                )
            }
        }
    }

    public func replaceSource(
        type: String,
        entries: [GlanceIllustRecord],
        ownerScope: String? = nil
    ) throws {
        let c = try db()
        try c.transaction {
            try c.execute("DELETE FROM \(Self.table) WHERE type = ?;", params: [.text(type)])
            for entry in entries {
                try c.execute("""
                INSERT INTO \(Self.table)
                (illust_id, user_id, picture_url, type, title, large_url, original_url, user_name, time, thumbnail, tags_json)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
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
                    .optionalText(entry.tagsJson),
                ])
            }
            if let ownerScope, Self.personalizedSourceTypes.contains(type) {
                try Self.setMetaValue(on: c, key: Self.personalizedOwnerMetaKey, value: ownerScope)
            }
            try Self.bumpContentRevision(on: c, type: type)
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
                thumbnail: $0.blob("thumbnail"),
                tagsJson: $0.string("tags_json")
            )
        }
    }

    /// Atomically deletes rows in `type` that satisfy `shouldDelete` inside a single SQLite transaction.
    /// For personalized sources, verifies that `personalized_owner` already matches `expectedPersonalizedOwner`
    /// and NEVER mutates `personalized_owner`, preventing cross-account ownership re-stamping.
    /// Returns the number of deleted rows.
    @discardableResult
    public func deleteRowsMatching(
        type: String,
        expectedPersonalizedOwner: String?,
        shouldDelete: (GlanceIllustRecord) -> Bool
    ) throws -> Int {
        guard FileManager.default.fileExists(atPath: path) else { return 0 }
        let c = try db()
        var deletedCount = 0
        try c.transaction {
            if Self.personalizedSourceTypes.contains(type) {
                let storedOwner = try Self.metaValue(on: c, key: Self.personalizedOwnerMetaKey)
                guard let expectedPersonalizedOwner, storedOwner == expectedPersonalizedOwner else {
                    return
                }
            }
            let rows = try c.query(
                "SELECT id, illust_id, user_id, picture_url, type, title, large_url, original_url, user_name, time, tags_json FROM \(Self.table) WHERE type = ?;",
                params: [.text(type)]
            )
            var idsToDelete: [Int] = []
            for row in rows {
                guard let rowId = row.int("id") else { continue }
                let rec = GlanceIllustRecord(
                    id: rowId,
                    illustId: row.int("illust_id") ?? 0,
                    userId: row.int("user_id") ?? 0,
                    pictureUrl: row.string("picture_url") ?? "",
                    type: row.string("type") ?? type,
                    title: row.string("title"),
                    largeUrl: row.string("large_url"),
                    originalUrl: row.string("original_url"),
                    userName: row.string("user_name"),
                    time: row.int64("time") ?? 0,
                    thumbnail: nil,
                    tagsJson: row.string("tags_json")
                )
                if shouldDelete(rec) {
                    idsToDelete.append(rowId)
                }
            }
            for rowId in idsToDelete {
                try c.execute("DELETE FROM \(Self.table) WHERE id = ?;", params: [.int(rowId)])
                deletedCount += 1
            }
            if deletedCount > 0 {
                try Self.bumpContentRevision(on: c, type: type)
            }
        }
        return deletedCount
    }

    public func deleteAll(ownerScope: String? = nil) throws {
        let c = try db()
        try c.transaction {
            let existingTypes = (try? c.query("SELECT DISTINCT type FROM \(Self.table);"))?.compactMap { $0.string("type") } ?? []
            try c.execute("DELETE FROM \(Self.table);")
            let typesToBump = Set(["recom", "rank", "follow_illust"]).union(existingTypes)
            for t in typesToBump {
                try Self.bumpContentRevision(on: c, type: t)
            }
            if let ownerScope {
                try Self.setMetaValue(on: c, key: Self.personalizedOwnerMetaKey, value: ownerScope)
            } else {
                try c.execute(
                    "DELETE FROM \(Self.metaTable) WHERE meta_key = ?;",
                    params: [.text(Self.personalizedOwnerMetaKey)]
                )
            }
        }
    }

    public func retire() {
        let old: SQLiteConnection? = connLock.withLock {
            isRetired = true
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    public func close() {
        let old: SQLiteConnection? = connLock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    /// Lightweight random sample query for Widget Extensions.
    /// Verifies personalized account ownership inside the same read-only transaction before returning rows.
    public func fetchRandomSample(type: String, limit: Int = 2, readOnly: Bool = true) throws -> [GlanceIllustRecord] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let c = try db(readOnly: readOnly)
        let beganTx = readOnly && ((try? c.execute("BEGIN DEFERRED;")) != nil)
        defer {
            if beganTx { _ = try? c.execute("COMMIT;") }
            if readOnly { c.close() }
        }
        guard Self.isWidgetReadAuthorized(on: c, type: type, activeOwner: resolvedActiveOwner()) else {
            return []
        }
        let orderClause = Self.tableColumns(on: c).contains("thumbnail")
            ? "ORDER BY (thumbnail IS NOT NULL) DESC, RANDOM()"
            : "ORDER BY RANDOM()"
        let rows = try c.query(
            "SELECT * FROM \(Self.table) WHERE type = ? \(orderClause) LIMIT ?;",
            params: [.text(type), .int(max(1, limit))]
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
                thumbnail: $0.blob("thumbnail"),
                tagsJson: $0.string("tags_json")
            )
        }
    }

    /// Reads up to `limit` lightweight metadata candidates WITHOUT loading JPEG `thumbnail` BLOBs,
    /// preserving full 40-item offline coverage while keeping Widget Extension RAM near zero.
    /// Automatically adapts to unmigrated legacy v1/v2 schemas when opened read-only by WidgetKit,
    /// and verifies personalized account ownership inside the same read transaction.
    public func fetchWidgetMetadata(type: String, limit: Int = 40, readOnly: Bool = true) throws -> [GlanceIllustRecord] {
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        let c = try db(readOnly: readOnly)
        let beganTx = readOnly && ((try? c.execute("BEGIN DEFERRED;")) != nil)
        defer {
            if beganTx { _ = try? c.execute("COMMIT;") }
            if readOnly { c.close() }
        }
        guard Self.isWidgetReadAuthorized(on: c, type: type, activeOwner: resolvedActiveOwner()) else {
            return []
        }
        return try Self.queryWidgetMetadata(on: c, type: type, limit: limit)
    }

    private static func queryWidgetMetadata(
        on c: SQLiteConnection,
        type: String,
        limit: Int
    ) throws -> [GlanceIllustRecord] {
        let columns = Self.tableColumns(on: c)
        guard columns.contains("illust_id"), columns.contains("picture_url") else { return [] }

        var selectCols = ["id", "illust_id", "user_id", "picture_url", "type", "title", "user_name", "time"]
        if columns.contains("large_url") {
            selectCols.append("large_url")
        }
        if columns.contains("original_url") {
            selectCols.append("original_url")
        }
        let orderClause = columns.contains("thumbnail")
            ? "ORDER BY (thumbnail IS NOT NULL) DESC, RANDOM()"
            : "ORDER BY RANDOM()"

        let rows = try c.query(
            """
            SELECT \(selectCols.joined(separator: ", "))
            FROM \(Self.table)
            WHERE type = ?
            \(orderClause)
            LIMIT ?;
            """,
            params: [.text(type), .int(max(1, limit))]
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
                thumbnail: nil
            )
        }
    }

    /// Reads a single row's `thumbnail` BLOB on demand so Widget Extensions load at most 1 thumbnail at a time.
    /// Safely returns `nil` on unmigrated v1/v2 schemas that lack the `thumbnail` column or when personalized
    /// ownership does not match in the same read transaction, and falls back to `(type, illust_id)` on `rowId` drift.
    public func fetchThumbnail(rowId: Int?, illustId: Int, type: String, readOnly: Bool = true) throws -> Data? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let c = try db(readOnly: readOnly)
        let beganTx = readOnly && ((try? c.execute("BEGIN DEFERRED;")) != nil)
        defer {
            if beganTx { _ = try? c.execute("COMMIT;") }
            if readOnly { c.close() }
        }
        guard Self.isWidgetReadAuthorized(on: c, type: type, activeOwner: resolvedActiveOwner()),
              Self.tableColumns(on: c).contains("thumbnail") else { return nil }
        return Self.queryThumbnail(on: c, rowId: rowId, illustId: illustId, type: type)
    }

    private static func queryThumbnail(
        on c: SQLiteConnection,
        rowId: Int?,
        illustId: Int,
        type: String
    ) -> Data? {
        if let rowId, rowId > 0,
           let byId = (try? c.query(
               "SELECT thumbnail FROM \(Self.table) WHERE id = ? AND illust_id = ? AND type = ? LIMIT 1;",
               params: [.int(rowId), .int(illustId), .text(type)]
           ))?.first?.blob("thumbnail") {
            return byId
        }
        return (try? c.query(
            "SELECT thumbnail FROM \(Self.table) WHERE type = ? AND illust_id = ? AND thumbnail IS NOT NULL ORDER BY time DESC LIMIT 1;",
            params: [.text(type), .int(illustId)]
        ))?.first?.blob("thumbnail")
    }

    private static func tableColumns(on connection: SQLiteConnection) -> Set<String> {
        let rows = (try? connection.query("PRAGMA table_info(\(Self.table));")) ?? []
        return Set(rows.compactMap { $0.string("name") })
    }

    private static func hasMetaTable(on connection: SQLiteConnection) -> Bool {
        let rows = (try? connection.query(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
            params: [.text(Self.metaTable)]
        )) ?? []
        return !rows.isEmpty
    }

    /// Checks personalized source ownership inside the active SQLite read snapshot.
    /// Public feeds (`rank`) always pass; personalized feeds (`recom`, `follow_illust`) fail closed
    /// whenever the shared active-owner marker or `glance_meta['personalized_owner']` is missing or mismatched.
    private static func isWidgetReadAuthorized(
        on c: SQLiteConnection,
        type: String,
        activeOwner: String?
    ) -> Bool {
        guard Self.personalizedSourceTypes.contains(type) else {
            return true
        }
        guard let activeOwner,
              activeOwner.hasPrefix("u:"),
              Self.hasMetaTable(on: c),
              let storedOwner = try? Self.metaValue(on: c, key: Self.personalizedOwnerMetaKey) else {
            return false
        }
        return storedOwner == activeOwner
    }

    public enum BucketThumbnailState: Equatable, Sendable {
        case populated
        case empty
        case unavailable
    }

    /// Distinguishes non-empty thumbnail buckets, genuinely empty buckets, and transient SQLite busy/retired states
    /// so background seeding never wastes network calls on locked databases or gets blocked by 0-byte BLOBs.
    public func bucketThumbnailState(type: String) -> BucketThumbnailState {
        if connLock.withLock({ isRetired }) {
            return .unavailable
        }
        guard FileManager.default.fileExists(atPath: path) else {
            return .empty
        }
        guard let c = try? db(readOnly: true) else {
            return .unavailable
        }
        defer { c.close() }
        guard let tableRows = try? c.query(
            "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;",
            params: [.text(Self.table)]
        ) else {
            return .unavailable
        }
        guard !tableRows.isEmpty else {
            return .empty
        }
        guard let colRows = try? c.query("PRAGMA table_info(\(Self.table));") else {
            return .unavailable
        }
        let cols = Set(colRows.compactMap { $0.string("name") })
        guard cols.contains("thumbnail") else {
            return .empty
        }
        guard let rows = try? c.query(
            "SELECT 1 FROM \(Self.table) WHERE type = ? AND thumbnail IS NOT NULL AND length(thumbnail) > 0 LIMIT 1;",
            params: [.text(type)]
        ) else {
            return .unavailable
        }
        return rows.isEmpty ? .empty : .populated
    }

    /// Checks whether the specified source bucket already holds at least one record with a non-empty embedded thumbnail BLOB.
    public func hasThumbnailRecords(type: String) -> Bool {
        bucketThumbnailState(type: type) == .populated
    }

    private static func makeWidgetStore(
        appGroupIdentifier: String,
        overrideType: String? = nil,
        markExtensionVerified: Bool = false
    ) -> (store: GlanceIllustStore?, selectedType: String, followsAppSource: Bool, hideText: Bool) {
        let groupDefaults = UserDefaults(suiteName: appGroupIdentifier)
        let trimmedOverride = overrideType?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasExplicitOverride = (trimmedOverride?.isEmpty == false)
        let selectedType = (hasExplicitOverride ? trimmedOverride : nil)
            ?? groupDefaults?.string(forKey: "widget_illust_type")
            ?? "recom"
        let hideText = groupDefaults?.bool(forKey: "widget_hide_text") ?? false
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            return (nil, selectedType, !hasExplicitOverride, hideText)
        }
        if markExtensionVerified {
            let sig = StorageLocations.currentAppInstallSignature
            if groupDefaults?.string(forKey: StorageLocations.widgetExtensionVerifiedInstallSigKey) != sig {
                groupDefaults?.set(sig, forKey: StorageLocations.widgetExtensionVerifiedInstallSigKey)
            }
        }
        let dbPath = container.appendingPathComponent("DB/glanceillustpersist.db").path
        return (GlanceIllustStore(databasePath: dbPath, appGroupDefaults: groupDefaults), selectedType, !hasExplicitOverride, hideText)
    }

    public static func isWidgetHideTextEnabled(
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier
    ) -> Bool {
        UserDefaults(suiteName: appGroupIdentifier)?.bool(forKey: "widget_hide_text") ?? false
    }

    /// Deterministically orders candidates per calendar day and selects the artwork for an absolute
    /// 30-minute time slot (`floor(date / 1800)`) combined with the WidgetFamily offset and manual refresh nonce.
    /// Using the absolute 30-minute slot guarantees:
    /// 1) All 5 widget sizes remain mutually disjoint at any wall-clock moment even when refreshed independently;
    /// 2) Tapping the manual refresh button (`nonce + 1`) advances strictly away from whichever artwork is
    ///    currently displayed at that 30-minute slot (never repeating entry #2 after 30 minutes elapsed).
    public static func rotateWidgetCandidates<T>(
        _ items: [T],
        idExtractor: (T) -> Int,
        familySlot: Int,
        familyCount: Int = 5,
        slot30Min: Int64,
        manualRefreshNonce: Int
    ) -> [T] {
        let count = items.count
        guard count > 1 else { return items }
        let dayBucket = UInt64(max(0, slot30Min / 48))
        let seed = dayBucket &* 0x9E37_79B9_7F4A_7C15 ^ 0xBF58_476D_1CE4_E5B9

        let ordered = items.sorted { lhs, rhs in
            func mix(_ id: Int) -> UInt64 {
                var x = UInt64(bitPattern: Int64(id)) ^ seed
                x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
                x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
                return x ^ (x >> 31)
            }
            let mL = mix(idExtractor(lhs))
            let mR = mix(idExtractor(rhs))
            if mL != mR { return mL < mR }
            return idExtractor(lhs) < idExtractor(rhs)
        }

        let safeFamilyCount = max(1, familyCount)
        let normalizedSlot = ((familySlot % safeFamilyCount) + safeFamilyCount) % safeFamilyCount
        let baseOffset = count >= safeFamilyCount
            ? (normalizedSlot * count) / safeFamilyCount
            : (normalizedSlot % count)
        let slotMod = Int(((slot30Min % Int64(count)) + Int64(count)) % Int64(count))
        let nonceMod = ((manualRefreshNonce % count) + count) % count
        let offset = (baseOffset + slotMod + nonceMod) % count
        guard offset > 0 else { return ordered }
        return Array(ordered[offset...]) + Array(ordered[..<offset])
    }

    public static func fetchMetadataForWidget(
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier,
        overrideType: String? = nil,
        limit: Int = 40
    ) -> [GlanceIllustRecord] {
        let (store, selectedType, _, _) = makeWidgetStore(appGroupIdentifier: appGroupIdentifier, overrideType: overrideType)
        guard let store else { return [] }
        return (try? store.fetchWidgetMetadata(type: selectedType, limit: limit, readOnly: true)) ?? []
    }

    /// Scoped single-connection thumbnail reader valid only during `withWidgetThumbnailReader` / `withWidgetReadSession`.
    public final class WidgetThumbnailReader {
        private var connection: SQLiteConnection?
        private let hasThumbnailColumn: Bool
        private let activeOwner: String?

        fileprivate init(connection: SQLiteConnection?, activeOwner: String?) {
            self.connection = connection
            self.activeOwner = activeOwner
            if let connection {
                self.hasThumbnailColumn = GlanceIllustStore.tableColumns(on: connection).contains("thumbnail")
            } else {
                self.hasThumbnailColumn = false
            }
        }

        fileprivate func close() {
            connection?.close()
            connection = nil
        }

        public func thumbnail(rowId: Int?, illustId: Int, type: String) -> Data? {
            guard hasThumbnailColumn,
                  let c = connection,
                  GlanceIllustStore.isWidgetReadAuthorized(on: c, type: type, activeOwner: activeOwner) else {
                return nil
            }
            return GlanceIllustStore.queryThumbnail(on: c, rowId: rowId, illustId: illustId, type: type)
        }
    }

    /// Opens ONE read-only SQLite connection inside a `BEGIN DEFERRED` read transaction, verifies personalized
    /// account ownership against the shared container marker on that snapshot, loads up to `limit` lightweight
    /// metadata candidates, and passes `(candidates, reader, commitToken)` to `body` on the exact same read snapshot.
    public func withWidgetReadSessionValidatingCommit<Result>(
        type: String,
        followsAppSource: Bool = false,
        hideText: Bool = false,
        limit: Int = 40,
        _ body: ([GlanceIllustRecord], WidgetThumbnailReader, WidgetReadCommitToken) -> Result
    ) -> Result {
        guard FileManager.default.fileExists(atPath: path),
              let c = try? db(readOnly: true) else {
            let emptyToken = WidgetReadCommitToken(
                sourceType: type,
                activeOwner: nil,
                isAuthorizedAtRead: false,
                followsAppSource: followsAppSource,
                hideText: hideText
            )
            return body([], WidgetThumbnailReader(connection: nil, activeOwner: nil), emptyToken)
        }
        let beganTx = (try? c.execute("BEGIN DEFERRED;")) != nil
        let activeOwner = resolvedActiveOwner()
        let reader = WidgetThumbnailReader(connection: c, activeOwner: activeOwner)
        defer {
            if beganTx {
                _ = try? c.execute("COMMIT;")
            }
            reader.close()
        }
        guard Self.isWidgetReadAuthorized(on: c, type: type, activeOwner: activeOwner) else {
            let deniedToken = WidgetReadCommitToken(
                sourceType: type,
                activeOwner: activeOwner,
                isAuthorizedAtRead: false,
                contentRevision: Self.currentContentRevision(on: c, type: type),
                followsAppSource: followsAppSource,
                hideText: hideText
            )
            return body([], reader, deniedToken)
        }
        let rev = Self.currentContentRevision(on: c, type: type)
        let token = WidgetReadCommitToken(
            sourceType: type,
            activeOwner: activeOwner,
            isAuthorizedAtRead: true,
            contentRevision: rev,
            followsAppSource: followsAppSource,
            hideText: hideText
        )
        let candidates = (try? Self.queryWidgetMetadata(on: c, type: type, limit: limit)) ?? []
        return body(candidates, reader, token)
    }

    /// Re-verifies right before submitting a timeline/snapshot entry to WidgetKit that:
    /// 1. Shared display settings (`widget_hide_text` and, when following app settings, `widget_illust_type`) still match;
    /// 2. The persisted per-source `contentRevision` has NOT changed since the read snapshot (for ALL sources,
    ///    including public `rank`, so muted/purged rows can never be committed by an in-flight timeline task);
    /// 3. For personalized sources, account ownership is still active and valid in both marker and SQLite.
    public func isTimelineCommitAuthorized(_ token: WidgetReadCommitToken) -> Bool {
        guard token.isAuthorizedAtRead else { return false }
        if let appGroupDefaults {
            if appGroupDefaults.bool(forKey: "widget_hide_text") != token.hideText {
                return false
            }
            if token.followsAppSource {
                let currentSelected = appGroupDefaults.string(forKey: "widget_illust_type") ?? "recom"
                if currentSelected != token.sourceType {
                    return false
                }
            }
        }
        let isPersonalized = Self.personalizedSourceTypes.contains(token.sourceType)
        var verifiedOwner: String?
        if isPersonalized {
            guard let capturedOwner = token.activeOwner,
                  let currentOwner = resolvedActiveOwner(),
                  currentOwner == capturedOwner else {
                return false
            }
            verifiedOwner = currentOwner
        }
        guard FileManager.default.fileExists(atPath: path),
              let c = try? db(readOnly: true) else {
            return false
        }
        let beganTx = (try? c.execute("BEGIN DEFERRED;")) != nil
        defer {
            if beganTx { _ = try? c.execute("COMMIT;") }
            c.close()
        }
        guard Self.currentContentRevision(on: c, type: token.sourceType) == token.contentRevision else {
            return false
        }
        if isPersonalized {
            return Self.isWidgetReadAuthorized(on: c, type: token.sourceType, activeOwner: verifiedOwner)
        }
        return true
    }

    /// Opens ONE read-only SQLite connection inside a `BEGIN DEFERRED` read transaction, verifies personalized
    /// account ownership against the shared container marker on that snapshot, loads up to `limit` lightweight
    /// metadata candidates, and passes `(candidates, reader)` to `body` on the exact same read snapshot.
    public func withWidgetReadSession<Result>(
        type: String,
        limit: Int = 40,
        _ body: ([GlanceIllustRecord], WidgetThumbnailReader) -> Result
    ) -> Result {
        withWidgetReadSessionValidatingCommit(type: type, limit: limit) { candidates, reader, _ in
            body(candidates, reader)
        }
    }

    /// Opens ONE read-only SQLite connection inside a `BEGIN DEFERRED` read transaction and passes a scoped
    /// `WidgetThumbnailReader` (enforcing personalized account ownership on the snapshot) to `body`.
    public func withWidgetThumbnailReader<Result>(_ body: (WidgetThumbnailReader) -> Result) -> Result {
        let conn: SQLiteConnection? = FileManager.default.fileExists(atPath: path)
            ? (try? db(readOnly: true))
            : nil
        let beganTx = (conn != nil) && ((try? conn?.execute("BEGIN DEFERRED;")) != nil)
        let reader = WidgetThumbnailReader(connection: conn, activeOwner: resolvedActiveOwner())
        defer {
            if beganTx {
                _ = try? conn?.execute("COMMIT;")
            }
            reader.close()
        }
        return body(reader)
    }

    public static func withWidgetReadSessionValidatingCommit<Result>(
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier,
        overrideType: String? = nil,
        markExtensionVerified: Bool = false,
        limit: Int = 40,
        _ body: ([GlanceIllustRecord], WidgetThumbnailReader, WidgetReadCommitToken) -> Result
    ) -> Result {
        let (store, selectedType, followsAppSource, hideText) = makeWidgetStore(
            appGroupIdentifier: appGroupIdentifier,
            overrideType: overrideType,
            markExtensionVerified: markExtensionVerified
        )
        guard let store else {
            let emptyToken = WidgetReadCommitToken(
                sourceType: selectedType,
                activeOwner: nil,
                isAuthorizedAtRead: false,
                followsAppSource: followsAppSource,
                hideText: hideText
            )
            return body([], WidgetThumbnailReader(connection: nil, activeOwner: nil), emptyToken)
        }
        return store.withWidgetReadSessionValidatingCommit(
            type: selectedType,
            followsAppSource: followsAppSource,
            hideText: hideText,
            limit: limit,
            body
        )
    }

    public static func isWidgetTimelineCommitAuthorized(
        _ token: WidgetReadCommitToken,
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier
    ) -> Bool {
        guard token.isAuthorizedAtRead else { return false }
        guard let store = makeWidgetStore(appGroupIdentifier: appGroupIdentifier).store else { return false }
        return store.isTimelineCommitAuthorized(token)
    }

    public static func fetchWidgetThumbnail(
        rowId: Int?,
        illustId: Int,
        type: String,
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier
    ) -> Data? {
        guard let store = makeWidgetStore(appGroupIdentifier: appGroupIdentifier).store else { return nil }
        return try? store.fetchThumbnail(rowId: rowId, illustId: illustId, type: type, readOnly: true)
    }

    public static func withWidgetThumbnailReader<Result>(
        appGroupIdentifier: String = StorageLocations.appGroupIdentifier,
        _ body: (WidgetThumbnailReader) -> Result
    ) -> Result {
        guard let store = makeWidgetStore(appGroupIdentifier: appGroupIdentifier).store else {
            return body(WidgetThumbnailReader(connection: nil, activeOwner: nil))
        }
        return store.withWidgetThumbnailReader(body)
    }
}
