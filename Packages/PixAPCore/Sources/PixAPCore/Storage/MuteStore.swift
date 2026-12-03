import Foundation

public struct BanTagRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var name: String
    public var translateName: String

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case translateName = "translate_name"
    }

    public init(id: Int? = nil, name: String, translateName: String = "") {
        self.id = id
        self.name = name
        self.translateName = translateName
    }

    /// Matches Dart `BanTagPersistExtension.isRegexMatch`: `r'<pattern>'` evaluates regex,
    /// otherwise case-insensitive exact match on `name` or `translateName`.
    public func matches(tag: String, translatedTag: String? = nil) -> Bool {
        if name.count >= 3, name.hasPrefix("r'"), name.hasSuffix("'") {
            let pattern = String(name.dropFirst(2).dropLast(1))
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let nsTag = tag as NSString
                if regex.firstMatch(in: tag, range: NSRange(location: 0, length: nsTag.length)) != nil {
                    return true
                }
                if let translatedTag, !translatedTag.isEmpty {
                    let nsTr = translatedTag as NSString
                    if regex.firstMatch(in: translatedTag, range: NSRange(location: 0, length: nsTr.length)) != nil {
                        return true
                    }
                }
            }
            return false
        }
        let lower = name.lowercased()
        if tag.lowercased() == lower { return true }
        if let translatedTag, !translatedTag.isEmpty, translatedTag.lowercased() == lower { return true }
        if !translateName.isEmpty {
            let lowerTr = translateName.lowercased()
            if tag.lowercased() == lowerTr { return true }
            if let translatedTag, !translatedTag.isEmpty, translatedTag.lowercased() == lowerTr { return true }
        }
        return false
    }
}

public struct BanIllustRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var illustId: String
    public var name: String

    enum CodingKeys: String, CodingKey {
        case id
        case illustId = "illust_id"
        case name
    }

    public init(id: Int? = nil, illustId: String, name: String) {
        self.id = id
        self.illustId = illustId
        self.name = name
    }
}

public struct BanUserRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var userId: String
    public var name: String

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case name
    }

    public init(id: Int? = nil, userId: String, name: String) {
        self.id = id
        self.userId = userId
        self.name = name
    }
}

public struct BanCommentRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var commentId: String
    public var name: String

    enum CodingKeys: String, CodingKey {
        case id
        case commentId = "comment_id"
        case name
    }

    public init(id: Int? = nil, commentId: String, name: String) {
        self.id = id
        self.commentId = commentId
        self.name = name
    }
}

public struct MuteExportPayload: Codable, Equatable, Sendable {
    public var banillustid: [BanIllustRecord]
    public var banuserid: [BanUserRecord]
    public var bantag: [BanTagRecord]

    public init(banillustid: [BanIllustRecord], banuserid: [BanUserRecord], bantag: [BanTagRecord]) {
        self.banillustid = banillustid
        self.banuserid = banuserid
        self.bantag = bantag
    }
}

/// Manages all 4 mute/shield SQLite databases with exact legacy filenames and table names:
/// - `bantag.db` (`table: bantag`)
/// - `banillustid.db` (`table: banillustid`)
/// - `banuserid.db` (`table: banuserid`)
/// - `banncommentid.db` (double `n`, `table: banComment` camelCase)
public final class MuteStore: @unchecked Sendable {
    private let locations: StorageLocations
    private let lock = NSRecursiveLock()
    private var tagConn: SQLiteConnection?
    private var illustConn: SQLiteConnection?
    private var userConn: SQLiteConnection?
    private var commentConn: SQLiteConnection?

    private var cachedTags: [BanTagRecord] = []
    private var cachedIllusts: [BanIllustRecord] = []
    private var cachedUsers: [BanUserRecord] = []
    private var cachedComments: [BanCommentRecord] = []
    private var loaded = false

    public init(locations: StorageLocations) {
        self.locations = locations
    }

    public func reload() throws {
        lock.lock()
        defer { lock.unlock() }
        cachedTags = try openTagDB().query("SELECT id, name, translate_name FROM bantag ORDER BY id ASC;").map {
            BanTagRecord(id: $0.int("id"), name: $0.string("name") ?? "", translateName: $0.string("translate_name") ?? "")
        }
        cachedIllusts = try openIllustDB().query("SELECT id, illust_id, name FROM banillustid ORDER BY id ASC;").map {
            BanIllustRecord(id: $0.int("id"), illustId: $0.string("illust_id") ?? "", name: $0.string("name") ?? "")
        }
        cachedUsers = try openUserDB().query("SELECT id, user_id, name FROM banuserid ORDER BY id ASC;").map {
            BanUserRecord(id: $0.int("id"), userId: $0.string("user_id") ?? "", name: $0.string("name") ?? "")
        }
        cachedComments = try openCommentDB().query("SELECT id, comment_id, name FROM banComment ORDER BY id ASC;").map {
            BanCommentRecord(id: $0.int("id"), commentId: $0.string("comment_id") ?? "", name: $0.string("name") ?? "")
        }
        loaded = true
    }

    private func ensureLoaded() {
        lock.lock()
        defer { lock.unlock() }
        if !loaded {
            try? reload()
        }
    }

    public var banTags: [BanTagRecord] {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return cachedTags
    }

    public var banIllusts: [BanIllustRecord] {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return cachedIllusts
    }

    public var banUsers: [BanUserRecord] {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return cachedUsers
    }

    public var banComments: [BanCommentRecord] {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        return cachedComments
    }

    public func seedDemoSamplesIfNeeded(settings: AppSettingsStore) {
        guard locations.demoMode, !settings.shieldSamplesSeeded else { return }
        ensureLoaded()
        if cachedTags.isEmpty && cachedUsers.isEmpty && cachedIllusts.isEmpty {
            _ = try? addBanTag(name: "演示标签", translateName: "演示标签")
            _ = try? addBanUser(userId: "8100", name: "演示画师")
            _ = try? addBanIllust(illustId: "8100", name: "演示作品")
        }
        settings.shieldSamplesSeeded = true
    }

    // MARK: - Queries

    public func isMuted(
        illustId: Int,
        userId: Int,
        tags: [(name: String, translated: String?)],
        isAI: Bool,
        banAIEnabled: Bool
    ) -> Bool {
        if banAIEnabled && isAI { return true }
        ensureLoaded()
        lock.lock()
        let illusts = cachedIllusts
        let users = cachedUsers
        let banTags = cachedTags
        lock.unlock()

        let illustStr = String(illustId)
        if illusts.contains(where: { $0.illustId == illustStr }) { return true }
        let userStr = String(userId)
        if users.contains(where: { $0.userId == userStr }) { return true }
        if !banTags.isEmpty {
            for tag in tags {
                if banTags.contains(where: { $0.matches(tag: tag.name, translatedTag: tag.translated) }) {
                    return true
                }
            }
            let combined = tags.map { "#\($0.name)" }.joined()
            if !combined.isEmpty && banTags.contains(where: { $0.matches(tag: combined) }) {
                return true
            }
        }
        return false
    }

    public func isUserMuted(userId: Int) -> Bool {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        let s = String(userId)
        return cachedUsers.contains { $0.userId == s }
    }

    public func isCommentMuted(commentId: Int) -> Bool {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        let s = String(commentId)
        return cachedComments.contains { $0.commentId == s }
    }

    // MARK: - Mutations

    @discardableResult
    public func addBanTag(name: String, translateName: String = "") throws -> BanTagRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        if let existing = cachedTags.first(where: { $0.name == trimmed }) {
            return existing
        }
        let conn = try openTagDB()
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO bantag (name, translate_name) VALUES (?, ?);",
            params: [.text(trimmed), .text(translateName.isEmpty ? trimmed : translateName)]
        )
        let record = BanTagRecord(id: Int(rowId), name: trimmed, translateName: translateName.isEmpty ? trimmed : translateName)
        cachedTags.append(record)
        return record
    }

    public func deleteBanTag(id: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try openTagDB().execute("DELETE FROM bantag WHERE id = ?;", params: [.int(id)])
        cachedTags.removeAll { $0.id == id }
    }

    @discardableResult
    public func addBanIllust(illustId: String, name: String) throws -> BanIllustRecord {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        if let existing = cachedIllusts.first(where: { $0.illustId == illustId }) {
            return existing
        }
        let conn = try openIllustDB()
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO banillustid (illust_id, name) VALUES (?, ?);",
            params: [.text(illustId), .text(name)]
        )
        let record = BanIllustRecord(id: Int(rowId), illustId: illustId, name: name)
        cachedIllusts.append(record)
        return record
    }

    public func deleteBanIllust(id: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try openIllustDB().execute("DELETE FROM banillustid WHERE id = ?;", params: [.int(id)])
        cachedIllusts.removeAll { $0.id == id }
    }

    @discardableResult
    public func addBanUser(userId: String, name: String) throws -> BanUserRecord {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        if let existing = cachedUsers.first(where: { $0.userId == userId }) {
            return existing
        }
        let conn = try openUserDB()
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO banuserid (user_id, name) VALUES (?, ?);",
            params: [.text(userId), .text(name)]
        )
        let record = BanUserRecord(id: Int(rowId), userId: userId, name: name)
        cachedUsers.append(record)
        return record
    }

    public func deleteBanUser(id: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try openUserDB().execute("DELETE FROM banuserid WHERE id = ?;", params: [.int(id)])
        cachedUsers.removeAll { $0.id == id }
    }

    @discardableResult
    public func addBanComment(commentId: String, name: String) throws -> BanCommentRecord {
        ensureLoaded()
        lock.lock(); defer { lock.unlock() }
        if let existing = cachedComments.first(where: { $0.commentId == commentId }) {
            return existing
        }
        let conn = try openCommentDB()
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO banComment (comment_id, name) VALUES (?, ?);",
            params: [.text(commentId), .text(name)]
        )
        let record = BanCommentRecord(id: Int(rowId), commentId: commentId, name: name)
        cachedComments.append(record)
        return record
    }

    public func deleteBanComment(id: Int) throws {
        lock.lock(); defer { lock.unlock() }
        try openCommentDB().execute("DELETE FROM banComment WHERE id = ?;", params: [.int(id)])
        cachedComments.removeAll { $0.id == id }
    }

    // MARK: - JSON Export / Import (100% compatible with Dart `MuteStore`)

    public func exportJSON() throws -> Data {
        ensureLoaded()
        lock.lock()
        let payload = MuteExportPayload(banillustid: cachedIllusts, banuserid: cachedUsers, bantag: cachedTags)
        lock.unlock()
        return try JSONEncoder().encode(payload)
    }

    public func importJSON(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PixAPCore.MuteStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid mute JSON"])
        }
        let decoder = JSONDecoder()
        if let rawIllusts = root["banillustid"] as? [Any],
           let bytes = try? JSONSerialization.data(withJSONObject: rawIllusts),
           let items = try? decoder.decode([BanIllustRecord].self, from: bytes) {
            let conn = try openIllustDB()
            try conn.transaction {
                for item in items {
                    if let id = item.id {
                        try conn.execute(
                            "INSERT OR REPLACE INTO banillustid (id, illust_id, name) VALUES (?, ?, ?);",
                            params: [.int(id), .text(item.illustId), .text(item.name)]
                        )
                    } else {
                        try conn.execute(
                            "INSERT OR REPLACE INTO banillustid (illust_id, name) VALUES (?, ?);",
                            params: [.text(item.illustId), .text(item.name)]
                        )
                    }
                }
            }
        }
        if let rawUsers = root["banuserid"] as? [Any],
           let bytes = try? JSONSerialization.data(withJSONObject: rawUsers),
           let items = try? decoder.decode([BanUserRecord].self, from: bytes) {
            let conn = try openUserDB()
            try conn.transaction {
                for item in items {
                    if let id = item.id {
                        try conn.execute(
                            "INSERT OR REPLACE INTO banuserid (id, user_id, name) VALUES (?, ?, ?);",
                            params: [.int(id), .text(item.userId), .text(item.name)]
                        )
                    } else {
                        try conn.execute(
                            "INSERT OR REPLACE INTO banuserid (user_id, name) VALUES (?, ?);",
                            params: [.text(item.userId), .text(item.name)]
                        )
                    }
                }
            }
        }
        if let rawTags = root["bantag"] as? [Any],
           let bytes = try? JSONSerialization.data(withJSONObject: rawTags),
           let items = try? decoder.decode([BanTagRecord].self, from: bytes) {
            let conn = try openTagDB()
            try conn.transaction {
                for item in items {
                    if let id = item.id {
                        try conn.execute(
                            "INSERT OR REPLACE INTO bantag (id, translate_name, name) VALUES (?, ?, ?);",
                            params: [.int(id), .text(item.translateName), .text(item.name)]
                        )
                    } else {
                        try conn.execute(
                            "INSERT OR REPLACE INTO bantag (translate_name, name) VALUES (?, ?);",
                            params: [.text(item.translateName), .text(item.name)]
                        )
                    }
                }
            }
        }
        try reload()
    }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        tagConn?.close(); tagConn = nil
        illustConn?.close(); illustConn = nil
        userConn?.close(); userConn = nil
        commentConn?.close(); commentConn = nil
    }

    // MARK: - DB Handles

    private func openTagDB() throws -> SQLiteConnection {
        if let tagConn { return tagConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "bantag.db"))
        try conn.migrate(to: 1) { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS bantag (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                translate_name TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
        }
        tagConn = conn
        return conn
    }

    private func openIllustDB() throws -> SQLiteConnection {
        if let illustConn { return illustConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banillustid.db"))
        try conn.migrate(to: 1) { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banillustid (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                illust_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
        }
        illustConn = conn
        return conn
    }

    private func openUserDB() throws -> SQLiteConnection {
        if let userConn { return userConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banuserid.db"))
        try conn.migrate(to: 1) { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banuserid (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
        }
        userConn = conn
        return conn
    }

    private func openCommentDB() throws -> SQLiteConnection {
        if let commentConn { return commentConn }
        // Exact legacy filename with double 'n' and camelCase table name `banComment`.
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banncommentid.db"))
        try conn.migrate(to: 1) { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banComment (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                comment_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
        }
        commentConn = conn
        return conn
    }
}
