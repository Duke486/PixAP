import Foundation
import os

private enum BanTagRegexCache {
    private static let cache = OSAllocatedUnfairLock<[String: NSRegularExpression?]>(initialState: [:])

    static func regex(for pattern: String) -> NSRegularExpression? {
        cache.withLock { map in
            if let existing = map[pattern] {
                return existing
            }
            let compiled = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            if map.count >= 256 {
                map.removeAll(keepingCapacity: true)
            }
            map[pattern] = compiled
            return compiled
        }
    }
}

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
            if let regex = BanTagRegexCache.regex(for: pattern) {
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
    public var bancomment: [BanCommentRecord]?

    public init(
        banillustid: [BanIllustRecord],
        banuserid: [BanUserRecord],
        bantag: [BanTagRecord],
        bancomment: [BanCommentRecord]? = nil
    ) {
        self.banillustid = banillustid
        self.banuserid = banuserid
        self.bantag = bantag
        self.bancomment = bancomment
    }
}

/// Manages all 4 mute/shield SQLite databases with exact legacy filenames and table names:
/// - `bantag.db` (`table: bantag`)
/// - `banillustid.db` (`table: banillustid`)
/// - `banuserid.db` (`table: banuserid`)
/// - `banncommentid.db` (double `n`, `table: banComment` camelCase)
public final class MuteStore: Sendable {
    private struct State: Sendable {
        var tagConn: SQLiteConnection?
        var illustConn: SQLiteConnection?
        var userConn: SQLiteConnection?
        var commentConn: SQLiteConnection?

        var cachedTags: [BanTagRecord] = []
        var cachedIllusts: [BanIllustRecord] = []
        var cachedUsers: [BanUserRecord] = []
        var cachedComments: [BanCommentRecord] = []
        var loaded = false
    }

    private let locations: StorageLocations
    private let state = OSAllocatedUnfairLock<State>(initialState: State())

    public init(locations: StorageLocations) {
        self.locations = locations
    }

    public func reload() throws {
        try state.withLock { s in
            try reloadLocked(&s)
        }
    }

    private func reloadLocked(_ s: inout State) throws {
        s.cachedTags = try openTagDBLocked(&s).query("SELECT id, name, translate_name FROM bantag ORDER BY id ASC;").map {
            BanTagRecord(id: $0.int("id"), name: $0.string("name") ?? "", translateName: $0.string("translate_name") ?? "")
        }
        s.cachedIllusts = try openIllustDBLocked(&s).query("SELECT id, illust_id, name FROM banillustid ORDER BY id ASC;").map {
            BanIllustRecord(id: $0.int("id"), illustId: $0.string("illust_id") ?? "", name: $0.string("name") ?? "")
        }
        s.cachedUsers = try openUserDBLocked(&s).query("SELECT id, user_id, name FROM banuserid ORDER BY id ASC;").map {
            BanUserRecord(id: $0.int("id"), userId: $0.string("user_id") ?? "", name: $0.string("name") ?? "")
        }
        s.cachedComments = try openCommentDBLocked(&s).query("SELECT id, comment_id, name FROM banComment ORDER BY id ASC;").map {
            BanCommentRecord(id: $0.int("id"), commentId: $0.string("comment_id") ?? "", name: $0.string("name") ?? "")
        }
        s.loaded = true
    }

    private func ensureLoadedLocked(_ s: inout State) {
        if !s.loaded {
            try? reloadLocked(&s)
        }
    }

    public var banTags: [BanTagRecord] {
        state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedTags
        }
    }

    public var banIllusts: [BanIllustRecord] {
        state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedIllusts
        }
    }

    public var banUsers: [BanUserRecord] {
        state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedUsers
        }
    }

    public var banComments: [BanCommentRecord] {
        state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedComments
        }
    }

    public func seedDemoSamplesIfNeeded(settings: AppSettingsStore) {
        guard locations.demoMode, !settings.shieldSamplesSeeded else { return }
        state.withLock { s in
            ensureLoadedLocked(&s)
            if s.cachedTags.isEmpty && s.cachedUsers.isEmpty && s.cachedIllusts.isEmpty {
                _ = try? addBanTagLocked(&s, name: "演示标签", translateName: "演示标签")
                _ = try? addBanUserLocked(&s, userId: "8100", name: "演示画师")
                _ = try? addBanIllustLocked(&s, illustId: "8100", name: "演示作品")
            }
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
        let (illusts, users, banTags) = state.withLock { s -> ([BanIllustRecord], [BanUserRecord], [BanTagRecord]) in
            ensureLoadedLocked(&s)
            return (s.cachedIllusts, s.cachedUsers, s.cachedTags)
        }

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
        let sId = String(userId)
        return state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedUsers.contains { $0.userId == sId }
        }
    }

    public func isCommentMuted(commentId: Int) -> Bool {
        let sId = String(commentId)
        return state.withLock { s in
            ensureLoadedLocked(&s)
            return s.cachedComments.contains { $0.commentId == sId }
        }
    }

    // MARK: - Mutations

    @discardableResult
    public func addBanTag(name: String, translateName: String = "") throws -> BanTagRecord {
        try state.withLock { s in
            try addBanTagLocked(&s, name: name, translateName: translateName)
        }
    }

    private func addBanTagLocked(_ s: inout State, name: String, translateName: String = "") throws -> BanTagRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ensureLoadedLocked(&s)
        if let existing = s.cachedTags.first(where: { $0.name == trimmed }) {
            return existing
        }
        let conn = try openTagDBLocked(&s)
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO bantag (name, translate_name) VALUES (?, ?);",
            params: [.text(trimmed), .text(translateName.isEmpty ? trimmed : translateName)]
        )
        let record = BanTagRecord(id: Int(rowId), name: trimmed, translateName: translateName.isEmpty ? trimmed : translateName)
        s.cachedTags.append(record)
        return record
    }

    public func deleteBanTag(id: Int) throws {
        try state.withLock { s in
            try openTagDBLocked(&s).execute("DELETE FROM bantag WHERE id = ?;", params: [.int(id)])
            s.cachedTags.removeAll { $0.id == id }
        }
    }

    @discardableResult
    public func addBanIllust(illustId: String, name: String) throws -> BanIllustRecord {
        try state.withLock { s in
            try addBanIllustLocked(&s, illustId: illustId, name: name)
        }
    }

    private func addBanIllustLocked(_ s: inout State, illustId: String, name: String) throws -> BanIllustRecord {
        ensureLoadedLocked(&s)
        if let existing = s.cachedIllusts.first(where: { $0.illustId == illustId }) {
            return existing
        }
        let conn = try openIllustDBLocked(&s)
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO banillustid (illust_id, name) VALUES (?, ?);",
            params: [.text(illustId), .text(name)]
        )
        let record = BanIllustRecord(id: Int(rowId), illustId: illustId, name: name)
        s.cachedIllusts.append(record)
        return record
    }

    public func deleteBanIllust(id: Int) throws {
        try state.withLock { s in
            try openIllustDBLocked(&s).execute("DELETE FROM banillustid WHERE id = ?;", params: [.int(id)])
            s.cachedIllusts.removeAll { $0.id == id }
        }
    }

    @discardableResult
    public func addBanUser(userId: String, name: String) throws -> BanUserRecord {
        try state.withLock { s in
            try addBanUserLocked(&s, userId: userId, name: name)
        }
    }

    private func addBanUserLocked(_ s: inout State, userId: String, name: String) throws -> BanUserRecord {
        ensureLoadedLocked(&s)
        if let existing = s.cachedUsers.first(where: { $0.userId == userId }) {
            return existing
        }
        let conn = try openUserDBLocked(&s)
        let rowId = try conn.execute(
            "INSERT OR REPLACE INTO banuserid (user_id, name) VALUES (?, ?);",
            params: [.text(userId), .text(name)]
        )
        let record = BanUserRecord(id: Int(rowId), userId: userId, name: name)
        s.cachedUsers.append(record)
        return record
    }

    public func deleteBanUser(id: Int) throws {
        try state.withLock { s in
            try openUserDBLocked(&s).execute("DELETE FROM banuserid WHERE id = ?;", params: [.int(id)])
            s.cachedUsers.removeAll { $0.id == id }
        }
    }

    @discardableResult
    public func addBanComment(commentId: String, name: String) throws -> BanCommentRecord {
        try state.withLock { s in
            ensureLoadedLocked(&s)
            if let existing = s.cachedComments.first(where: { $0.commentId == commentId }) {
                return existing
            }
            let conn = try openCommentDBLocked(&s)
            let rowId = try conn.execute(
                "INSERT OR REPLACE INTO banComment (comment_id, name) VALUES (?, ?);",
                params: [.text(commentId), .text(name)]
            )
            let record = BanCommentRecord(id: Int(rowId), commentId: commentId, name: name)
            s.cachedComments.append(record)
            return record
        }
    }

    public func deleteBanComment(id: Int) throws {
        try state.withLock { s in
            try openCommentDBLocked(&s).execute("DELETE FROM banComment WHERE id = ?;", params: [.int(id)])
            s.cachedComments.removeAll { $0.id == id }
        }
    }

    // MARK: - JSON Export / Import (100% compatible with Dart `MuteStore`)

    public func exportJSON() throws -> Data {
        let payload = state.withLock { s -> MuteExportPayload in
            ensureLoadedLocked(&s)
            return MuteExportPayload(
                banillustid: s.cachedIllusts,
                banuserid: s.cachedUsers,
                bantag: s.cachedTags,
                bancomment: s.cachedComments
            )
        }
        return try JSONEncoder().encode(payload)
    }

    public func importJSON(_ data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "PixAPCore.MuteStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid mute JSON"])
        }
        let decoder = JSONDecoder()
        let illustItems: [BanIllustRecord]? = {
            guard let raw = root["banillustid"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([BanIllustRecord].self, from: bytes)
        }()
        let userItems: [BanUserRecord]? = {
            guard let raw = root["banuserid"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([BanUserRecord].self, from: bytes)
        }()
        let tagItems: [BanTagRecord]? = {
            guard let raw = root["bantag"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([BanTagRecord].self, from: bytes)
        }()
        let commentItems: [BanCommentRecord]? = {
            guard let raw = root["bancomment"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([BanCommentRecord].self, from: bytes)
        }()

        try state.withLock { s in
            if let items = illustItems {
                let conn = try openIllustDBLocked(&s)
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
            if let items = userItems {
                let conn = try openUserDBLocked(&s)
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
            if let items = tagItems {
                let conn = try openTagDBLocked(&s)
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
            if let items = commentItems {
                let conn = try openCommentDBLocked(&s)
                try conn.transaction {
                    for item in items {
                        if let id = item.id {
                            try conn.execute(
                                "INSERT OR REPLACE INTO banComment (id, comment_id, name) VALUES (?, ?, ?);",
                                params: [.int(id), .text(item.commentId), .text(item.name)]
                            )
                        } else {
                            try conn.execute(
                                "INSERT OR REPLACE INTO banComment (comment_id, name) VALUES (?, ?);",
                                params: [.text(item.commentId), .text(item.name)]
                            )
                        }
                    }
                }
            }
            try reloadLocked(&s)
        }
    }

    public func close() {
        let conns = state.withLock { s -> [SQLiteConnection] in
            let active = [s.tagConn, s.illustConn, s.userConn, s.commentConn].compactMap { $0 }
            s.tagConn = nil
            s.illustConn = nil
            s.userConn = nil
            s.commentConn = nil
            return active
        }
        for conn in conns {
            conn.close()
        }
    }

    // MARK: - DB Handles

    private func openTagDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let tagConn = s.tagConn { return tagConn }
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
        s.tagConn = conn
        return conn
    }

    private func openIllustDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let illustConn = s.illustConn { return illustConn }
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
        s.illustConn = conn
        return conn
    }

    private func openUserDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let userConn = s.userConn { return userConn }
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
        s.userConn = conn
        return conn
    }

    private func openCommentDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let commentConn = s.commentConn { return commentConn }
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
        s.commentConn = conn
        return conn
    }
}
