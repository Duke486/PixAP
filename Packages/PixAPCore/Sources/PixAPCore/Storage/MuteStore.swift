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

/// Decodes array items tolerantly so one malformed backup entry does not fail the entire import.
private struct LossyDecodable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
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
    public var novelMutedKeywords: [String]?
    public var commentBlockedUsers: [CommentBlockedUserRecord]?
    public var commentKeywordRules: [CommentKeywordRuleRecord]?

    public init(
        banillustid: [BanIllustRecord],
        banuserid: [BanUserRecord],
        bantag: [BanTagRecord],
        bancomment: [BanCommentRecord]? = nil,
        novelMutedKeywords: [String]? = nil,
        commentBlockedUsers: [CommentBlockedUserRecord]? = nil,
        commentKeywordRules: [CommentKeywordRuleRecord]? = nil
    ) {
        self.banillustid = banillustid
        self.banuserid = banuserid
        self.bantag = bantag
        self.bancomment = bancomment
        self.novelMutedKeywords = novelMutedKeywords
        self.commentBlockedUsers = commentBlockedUsers
        self.commentKeywordRules = commentKeywordRules
    }
}

internal enum NovelCaptionPlainText {
    private static let brRegex = try! NSRegularExpression(pattern: #"(?i)<br\s*/?>"#)
    private static let tagRegex = try! NSRegularExpression(pattern: #"<[^>]+>"#)

    static func stripHTML(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
        if text.contains("<") {
            let brRange = NSRange(location: 0, length: (text as NSString).length)
            text = brRegex.stringByReplacingMatches(in: text, range: brRange, withTemplate: " ")
            let tagRange = NSRange(location: 0, length: (text as NSString).length)
            text = tagRegex.stringByReplacingMatches(in: text, range: tagRange, withTemplate: "")
        }
        if text.contains("&") {
            text = decodeHTMLEntities(text)
        }
        return text
    }
}

/// Manages all 5 mute/shield SQLite databases with exact legacy filenames and table names:
/// - `bantag.db` (`table: bantag`)
/// - `banillustid.db` (`table: banillustid`)
/// - `banuserid.db` (`table: banuserid`)
/// - `banncommentid.db` (double `n`, `table: banComment` camelCase)
/// - `ban_novel_keyword.db` (`table: ban_novel_keyword`)
public final class MuteStore: @unchecked Sendable {
    public struct MuteSnapshot: Sendable {
        public let illustIds: Set<String>
        public let userIds: Set<String>
        public let banTags: [BanTagRecord]
        public let commentIds: Set<String>
        public let novelMutedKeywordsLower: [String]
        public let commentBlock: CommentBlockSnapshot

        public init(
            illustIds: Set<String>,
            userIds: Set<String>,
            banTags: [BanTagRecord],
            commentIds: Set<String>,
            novelMutedKeywordsLower: [String] = [],
            commentBlock: CommentBlockSnapshot = CommentBlockSnapshot()
        ) {
            self.illustIds = illustIds
            self.userIds = userIds
            self.banTags = banTags
            self.commentIds = commentIds
            self.novelMutedKeywordsLower = novelMutedKeywordsLower
            self.commentBlock = commentBlock
        }

        public func isMuted(
            illustId: Int,
            userId: Int,
            tags: [(name: String, translated: String?)],
            isAI: Bool,
            banAIEnabled: Bool
        ) -> Bool {
            if banAIEnabled && isAI { return true }
            if illustIds.contains(String(illustId)) { return true }
            if userIds.contains(String(userId)) { return true }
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
            userIds.contains(String(userId))
        }

        public func isTagMuted(name: String, translatedName: String? = nil) -> Bool {
            banTags.contains { $0.matches(tag: name, translatedTag: translatedName) }
        }

        public func isCommentMuted(commentId: Int) -> Bool {
            commentIds.contains(String(commentId))
        }

        public func isNovelMuted(title: String, seriesTitle: String?, caption: String) -> Bool {
            MuteStore.matchesNovelMutedKeywords(
                novelMutedKeywordsLower,
                title: title,
                seriesTitle: seriesTitle,
                caption: caption
            )
        }
    }

    private struct State {
        var tagConn: SQLiteConnection?
        var illustConn: SQLiteConnection?
        var userConn: SQLiteConnection?
        var commentConn: SQLiteConnection?
        var novelKeywordConn: SQLiteConnection?

        var cachedTags: [BanTagRecord] = []
        var cachedIllusts: [BanIllustRecord] = []
        var cachedUsers: [BanUserRecord] = []
        var cachedComments: [BanCommentRecord] = []
        var cachedCommentBlockedUsers: [CommentBlockedUserRecord] = []
        var cachedCommentKeywordRules: [CommentKeywordRuleRecord] = []
        var cachedNovelKeywords: [String] = []

        var cachedIllustIds: Set<String> = []
        var cachedUserIds: Set<String> = []
        var cachedCommentIds: Set<String> = []
        var cachedCommentBlockedUserIds: Set<String> = []
        var cachedNovelKeywordsLower: [String] = []
        var loaded = false
    }

    private let locations: StorageLocations
    private let lock = NSLock()
    private var state = State()

    public init(locations: StorageLocations) {
        self.locations = locations
    }

    public func reload() throws {
        try lock.withLock {
            try reloadLocked(&state)
        }
    }

    private func reloadLocked(_ s: inout State) throws {
        // Stage into locals before assigning so partial read failures never leave mixed cache state.
        let tags = try openTagDBLocked(&s).query("SELECT id, name, translate_name FROM bantag ORDER BY id ASC;").map {
            BanTagRecord(id: $0.int("id"), name: $0.string("name") ?? "", translateName: $0.string("translate_name") ?? "")
        }
        let illusts = try openIllustDBLocked(&s).query("SELECT id, illust_id, name FROM banillustid ORDER BY id ASC;").map {
            BanIllustRecord(id: $0.int("id"), illustId: $0.string("illust_id") ?? "", name: $0.string("name") ?? "")
        }
        let users = try openUserDBLocked(&s).query("SELECT id, user_id, name FROM banuserid ORDER BY id ASC;").map {
            BanUserRecord(id: $0.int("id"), userId: $0.string("user_id") ?? "", name: $0.string("name") ?? "")
        }
        let commentConn = try openCommentDBLocked(&s)
        let comments = try commentConn.query("SELECT id, comment_id, name FROM banComment ORDER BY id ASC;").map {
            BanCommentRecord(id: $0.int("id"), commentId: $0.string("comment_id") ?? "", name: $0.string("name") ?? "")
        }
        let commentBlockedUsers = try commentConn.query("SELECT id, user_id, name FROM ban_comment_user ORDER BY id ASC;").map {
            CommentBlockedUserRecord(id: $0.int("id"), userId: $0.string("user_id") ?? "", name: $0.string("name") ?? "")
        }
        let commentKeywordRules = try commentConn.query("SELECT id, pattern, is_regex, is_enabled FROM ban_comment_keyword ORDER BY id ASC;").map {
            CommentKeywordRuleRecord(
                id: $0.int("id"),
                pattern: $0.string("pattern") ?? "",
                isRegex: $0.bool("is_regex"),
                isEnabled: $0.bool("is_enabled")
            )
        }
        let rawNovelKeywords = try openNovelKeywordDBLocked(&s)
            .query("SELECT id, keyword FROM ban_novel_keyword ORDER BY id ASC;")
            .compactMap { $0.string("keyword")?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var seenNovelLower = Set<String>()
        var novelKeywords: [String] = []
        var novelKeywordsLower: [String] = []
        novelKeywords.reserveCapacity(rawNovelKeywords.count)
        novelKeywordsLower.reserveCapacity(rawNovelKeywords.count)
        for keyword in rawNovelKeywords {
            let lower = keyword.lowercased()
            if seenNovelLower.insert(lower).inserted {
                novelKeywords.append(keyword)
                novelKeywordsLower.append(lower)
            }
        }
        s.cachedTags = tags
        s.cachedIllusts = illusts
        s.cachedUsers = users
        s.cachedComments = comments
        s.cachedCommentBlockedUsers = commentBlockedUsers
        s.cachedCommentKeywordRules = commentKeywordRules
        s.cachedNovelKeywords = novelKeywords
        s.cachedNovelKeywordsLower = novelKeywordsLower
        s.cachedIllustIds = Set(illusts.map(\.illustId))
        s.cachedUserIds = Set(users.map(\.userId))
        s.cachedCommentIds = Set(comments.map(\.commentId))
        s.cachedCommentBlockedUserIds = Set(commentBlockedUsers.map(\.userId))
        s.loaded = true
    }

    private func ensureLoadedLocked(_ s: inout State) {
        if !s.loaded {
            try? reloadLocked(&s)
        }
    }

    /// Captures a single lock-free immutable snapshot for fast batch feed filtering without repeated lock/copy overhead.
    public func snapshot() -> MuteSnapshot {
        // Build regex pre-compilation outside the lock to avoid holding store lock during feed filtering.
        let captured = lock.withLock { () -> (
            illustIds: Set<String>, userIds: Set<String>, banTags: [BanTagRecord],
            commentIds: Set<String>, novelKeywordsLower: [String],
            blockedUserIds: Set<String>, keywordRules: [CommentKeywordRuleRecord]
        ) in
            ensureLoadedLocked(&state)
            return (
                state.cachedIllustIds,
                state.cachedUserIds,
                state.cachedTags,
                state.cachedCommentIds,
                state.cachedNovelKeywordsLower,
                state.cachedCommentBlockedUserIds,
                state.cachedCommentKeywordRules
            )
        }
        return MuteSnapshot(
            illustIds: captured.illustIds,
            userIds: captured.userIds,
            banTags: captured.banTags,
            commentIds: captured.commentIds,
            novelMutedKeywordsLower: captured.novelKeywordsLower,
            commentBlock: CommentBlockSnapshot(
                blockedUserIds: captured.blockedUserIds,
                legacyBlockedCommentIds: captured.commentIds,
                keywordRules: captured.keywordRules
            )
        )
    }

    public var banTags: [BanTagRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedTags
        }
    }

    public var banIllusts: [BanIllustRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedIllusts
        }
    }

    public var banUsers: [BanUserRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedUsers
        }
    }

    public var banComments: [BanCommentRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedComments
        }
    }

    public var commentBlockedUsers: [CommentBlockedUserRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedCommentBlockedUsers
        }
    }

    public var commentKeywordRules: [CommentKeywordRuleRecord] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedCommentKeywordRules
        }
    }

    public func commentBlockSnapshot(
        filterJunkContent: Bool = false,
        filterOffensiveContent: Bool = false,
        aiFilterEngineActive: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> CommentBlockSnapshot {
        let captured = lock.withLock { () -> (
            blockedUserIds: Set<String>, commentIds: Set<String>, keywordRules: [CommentKeywordRuleRecord]
        ) in
            ensureLoadedLocked(&state)
            return (
                state.cachedCommentBlockedUserIds,
                state.cachedCommentIds,
                state.cachedCommentKeywordRules
            )
        }
        return CommentBlockSnapshot(
            blockedUserIds: captured.blockedUserIds,
            legacyBlockedCommentIds: captured.commentIds,
            keywordRules: captured.keywordRules,
            filterJunkContent: filterJunkContent,
            filterOffensiveContent: filterOffensiveContent,
            aiFilterEngineActive: aiFilterEngineActive,
            canUseRemoteAI: canUseRemoteAI
        )
    }

    public func seedDemoSamplesIfNeeded(settings: AppSettingsStore) {
        guard locations.demoMode, !settings.shieldSamplesSeeded else { return }
        lock.withLock {
            ensureLoadedLocked(&state)
            if state.cachedTags.isEmpty && state.cachedUsers.isEmpty && state.cachedIllusts.isEmpty {
                _ = try? addBanTagLocked(&state, name: "演示标签", translateName: "演示标签")
                _ = try? addBanUserLocked(&state, userId: "8100", name: "演示画师")
                _ = try? addBanIllustLocked(&state, illustId: "8100", name: "演示作品")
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
        let snap = snapshot()
        return snap.isMuted(
            illustId: illustId,
            userId: userId,
            tags: tags,
            isAI: isAI,
            banAIEnabled: banAIEnabled
        )
    }

    public func isUserMuted(userId: Int) -> Bool {
        let sId = String(userId)
        return lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedUserIds.contains(sId)
        }
    }

    public func isCommentMuted(commentId: Int) -> Bool {
        let sId = String(commentId)
        return lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedCommentIds.contains(sId)
        }
    }

    public func isCommentBlocked(commentId: Int, userId: Int, commentText: String) -> Bool {
        commentBlockSnapshot().isBlocked(commentId: commentId, userId: userId, commentText: commentText)
    }

    public func isCommentUserBlocked(userId: Int) -> Bool {
        guard userId > 0 else { return false }
        let sId = String(userId)
        return lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedCommentBlockedUserIds.contains(sId)
        }
    }

    // MARK: - Local Novel Keyword Mute
    // 用户决策：本地小说关键词屏蔽统一在 MuteStore 持久化并常驻内存缓存，大小写不敏感匹配小说标题、系列名与去 HTML 后的简介，并纳入备份导出/导入。

    public func listNovelMutedKeywords() -> [String] {
        lock.withLock {
            ensureLoadedLocked(&state)
            return state.cachedNovelKeywords
        }
    }

    public func addNovelMutedKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let lower = trimmed.lowercased()
        let didInsert = lock.withLock { () -> Bool in
            ensureLoadedLocked(&state)
            guard !state.cachedNovelKeywordsLower.contains(lower) else { return false }
            guard let conn = try? openNovelKeywordDBLocked(&state) else { return false }
            do {
                try conn.execute(
                    "INSERT OR IGNORE INTO ban_novel_keyword (keyword) VALUES (?);",
                    params: [.text(trimmed)]
                )
            } catch {
                return false
            }
            state.cachedNovelKeywords.append(trimmed)
            state.cachedNovelKeywordsLower.append(lower)
            return true
        }
        if didInsert {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    public func removeNovelMutedKeyword(_ keyword: String) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let lower = trimmed.lowercased()
        let didRemove = lock.withLock { () -> Bool in
            ensureLoadedLocked(&state)
            let matched = state.cachedNovelKeywords.filter { $0.lowercased() == lower }
            guard !matched.isEmpty else { return false }
            guard let conn = try? openNovelKeywordDBLocked(&state) else { return false }
            do {
                try conn.transaction {
                    for stored in matched {
                        try conn.execute(
                            "DELETE FROM ban_novel_keyword WHERE keyword = ?;",
                            params: [.text(stored)]
                        )
                    }
                }
            } catch {
                return false
            }
            state.cachedNovelKeywords.removeAll { $0.lowercased() == lower }
            state.cachedNovelKeywordsLower.removeAll { $0 == lower }
            return true
        }
        if didRemove {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    public func isNovelMuted(title: String, seriesTitle: String?, caption: String) -> Bool {
        let keywordsLower = lock.withLock { () -> [String] in
            ensureLoadedLocked(&state)
            return state.cachedNovelKeywordsLower
        }
        return Self.matchesNovelMutedKeywords(
            keywordsLower,
            title: title,
            seriesTitle: seriesTitle,
            caption: caption
        )
    }

    fileprivate static func matchesNovelMutedKeywords(
        _ keywordsLower: [String],
        title: String,
        seriesTitle: String?,
        caption: String
    ) -> Bool {
        guard !keywordsLower.isEmpty else { return false }
        if !title.isEmpty {
            let lowerTitle = title.lowercased()
            if keywordsLower.contains(where: { lowerTitle.contains($0) }) {
                return true
            }
        }
        if let seriesTitle, !seriesTitle.isEmpty {
            let lowerSeries = seriesTitle.lowercased()
            if keywordsLower.contains(where: { lowerSeries.contains($0) }) {
                return true
            }
        }
        if !caption.isEmpty {
            let plainCaption = NovelCaptionPlainText.stripHTML(caption)
            if !plainCaption.isEmpty {
                let lowerCaption = plainCaption.lowercased()
                if keywordsLower.contains(where: { lowerCaption.contains($0) }) {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Mutations

    @discardableResult
    public func addBanTag(name: String, translateName: String = "") throws -> BanTagRecord {
        try lock.withLock {
            try addBanTagLocked(&state, name: name, translateName: translateName)
        }
    }

    private func addBanTagLocked(_ s: inout State, name: String, translateName: String = "") throws -> BanTagRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        ensureLoadedLocked(&s)
        if let existing = s.cachedTags.first(where: { $0.name == trimmed }) {
            return existing
        }
        let conn = try openTagDBLocked(&s)
        let resolvedTranslate = translateName.isEmpty ? trimmed : translateName
        let rowId = try conn.execute(
            "INSERT INTO bantag (name, translate_name) VALUES (?, ?);",
            params: [.text(trimmed), .text(resolvedTranslate)]
        )
        let record = BanTagRecord(id: Int(rowId), name: trimmed, translateName: resolvedTranslate)
        s.cachedTags.append(record)
        return record
    }

    public func deleteBanTag(id: Int) throws {
        try lock.withLock {
            try openTagDBLocked(&state).execute("DELETE FROM bantag WHERE id = ?;", params: [.int(id)])
            state.cachedTags.removeAll { $0.id == id }
        }
    }

    @discardableResult
    public func addBanIllust(illustId: String, name: String) throws -> BanIllustRecord {
        try lock.withLock {
            try addBanIllustLocked(&state, illustId: illustId, name: name)
        }
    }

    private func addBanIllustLocked(_ s: inout State, illustId: String, name: String) throws -> BanIllustRecord {
        ensureLoadedLocked(&s)
        if let existing = s.cachedIllusts.first(where: { $0.illustId == illustId }) {
            return existing
        }
        let conn = try openIllustDBLocked(&s)
        let rowId = try conn.execute(
            "INSERT INTO banillustid (illust_id, name) VALUES (?, ?);",
            params: [.text(illustId), .text(name)]
        )
        let record = BanIllustRecord(id: Int(rowId), illustId: illustId, name: name)
        s.cachedIllusts.append(record)
        s.cachedIllustIds.insert(illustId)
        return record
    }

    public func deleteBanIllust(id: Int) throws {
        try lock.withLock {
            try openIllustDBLocked(&state).execute("DELETE FROM banillustid WHERE id = ?;", params: [.int(id)])
            state.cachedIllusts.removeAll { $0.id == id }
            state.cachedIllustIds = Set(state.cachedIllusts.map(\.illustId))
        }
    }

    @discardableResult
    public func addBanUser(userId: String, name: String) throws -> BanUserRecord {
        try lock.withLock {
            try addBanUserLocked(&state, userId: userId, name: name)
        }
    }

    private func addBanUserLocked(_ s: inout State, userId: String, name: String) throws -> BanUserRecord {
        ensureLoadedLocked(&s)
        if let existing = s.cachedUsers.first(where: { $0.userId == userId }) {
            return existing
        }
        let conn = try openUserDBLocked(&s)
        let rowId = try conn.execute(
            "INSERT INTO banuserid (user_id, name) VALUES (?, ?);",
            params: [.text(userId), .text(name)]
        )
        let record = BanUserRecord(id: Int(rowId), userId: userId, name: name)
        s.cachedUsers.append(record)
        s.cachedUserIds.insert(userId)
        return record
    }

    public func deleteBanUser(id: Int) throws {
        try lock.withLock {
            try openUserDBLocked(&state).execute("DELETE FROM banuserid WHERE id = ?;", params: [.int(id)])
            state.cachedUsers.removeAll { $0.id == id }
            state.cachedUserIds = Set(state.cachedUsers.map(\.userId))
        }
    }

    @discardableResult
    public func addBanComment(commentId: String, name: String) throws -> BanCommentRecord {
        try lock.withLock {
            ensureLoadedLocked(&state)
            if let existing = state.cachedComments.first(where: { $0.commentId == commentId }) {
                return existing
            }
            let conn = try openCommentDBLocked(&state)
            let rowId = try conn.execute(
                "INSERT INTO banComment (comment_id, name) VALUES (?, ?);",
                params: [.text(commentId), .text(name)]
            )
            let record = BanCommentRecord(id: Int(rowId), commentId: commentId, name: name)
            state.cachedComments.append(record)
            state.cachedCommentIds.insert(commentId)
            return record
        }
    }

    public func deleteBanComment(id: Int) throws {
        try lock.withLock {
            try openCommentDBLocked(&state).execute("DELETE FROM banComment WHERE id = ?;", params: [.int(id)])
            state.cachedComments.removeAll { $0.id == id }
            state.cachedCommentIds = Set(state.cachedComments.map(\.commentId))
        }
    }

    // MARK: - Comment Blocking Mutations

    /// Keywords deduplicate case-insensitively; regexes compare verbatim because `\b` vs `\B` differ.
    private static func commentRuleKey(pattern: String, isRegex: Bool) -> String {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        return isRegex ? "1|\(trimmed)" : "0|\(trimmed.lowercased())"
    }

    @discardableResult
    public func addCommentBlockedUser(userId: Int, name: String) throws -> CommentBlockedUserRecord {
        guard userId > 0 else {
            throw NSError(
                domain: "PixAPCore.MuteStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Invalid comment user id: \(userId)"]
            )
        }
        let key = String(userId)
        let (record, changed) = try lock.withLock { () throws -> (CommentBlockedUserRecord, Bool) in
            ensureLoadedLocked(&state)
            if let idx = state.cachedCommentBlockedUsers.firstIndex(where: { $0.userId == key }) {
                var existing = state.cachedCommentBlockedUsers[idx]
                if !name.isEmpty, existing.name != name, let rowId = existing.id {
                    try openCommentDBLocked(&state).execute(
                        "UPDATE ban_comment_user SET name = ? WHERE id = ?;",
                        params: [.text(name), .int(rowId)]
                    )
                    existing.name = name
                    state.cachedCommentBlockedUsers[idx] = existing
                    return (existing, true)
                }
                return (existing, false)
            }
            let rowId = try openCommentDBLocked(&state).execute(
                "INSERT INTO ban_comment_user (user_id, name) VALUES (?, ?);",
                params: [.text(key), .text(name)]
            )
            let record = CommentBlockedUserRecord(id: Int(rowId), userId: key, name: name)
            state.cachedCommentBlockedUsers.append(record)
            state.cachedCommentBlockedUserIds.insert(key)
            return (record, true)
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
        return record
    }

    public func deleteCommentBlockedUser(id: Int) throws {
        let changed = try lock.withLock { () throws -> Bool in
            ensureLoadedLocked(&state)
            guard !state.loaded || state.cachedCommentBlockedUsers.contains(where: { $0.id == id }) else { return false }
            try openCommentDBLocked(&state).execute("DELETE FROM ban_comment_user WHERE id = ?;", params: [.int(id)])
            state.cachedCommentBlockedUsers.removeAll { $0.id == id }
            state.cachedCommentBlockedUserIds = Set(state.cachedCommentBlockedUsers.map(\.userId))
            return true
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    public func removeCommentBlockedUser(userId: Int) throws {
        let key = String(userId)
        let changed = try lock.withLock { () throws -> Bool in
            ensureLoadedLocked(&state)
            guard state.cachedCommentBlockedUserIds.contains(key) else { return false }
            try openCommentDBLocked(&state).execute("DELETE FROM ban_comment_user WHERE user_id = ?;", params: [.text(key)])
            state.cachedCommentBlockedUsers.removeAll { $0.userId == key }
            state.cachedCommentBlockedUserIds.remove(key)
            return true
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    @discardableResult
    public func addCommentKeywordRule(
        pattern: String,
        isRegex: Bool,
        isEnabled: Bool = true
    ) throws -> CommentKeywordRuleRecord {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if isEnabled {
            let validation = CommentKeywordRuleRecord.validate(pattern: trimmed, isRegex: isRegex)
            guard validation.isValid else { throw CommentKeywordRuleError(validation: validation) }
        } else if trimmed.isEmpty {
            throw CommentKeywordRuleError(validation: .empty)
        }
        let key = Self.commentRuleKey(pattern: trimmed, isRegex: isRegex)
        let (record, changed) = try lock.withLock { () throws -> (CommentKeywordRuleRecord, Bool) in
            ensureLoadedLocked(&state)
            if let idx = state.cachedCommentKeywordRules.firstIndex(where: {
                Self.commentRuleKey(pattern: $0.pattern, isRegex: $0.isRegex) == key
            }) {
                var existing = state.cachedCommentKeywordRules[idx]
                if !isEnabled, existing.isEnabled {
                    throw CommentKeywordRuleError(validation: .duplicate)
                }
                if isEnabled, !existing.isEnabled, let rowId = existing.id {
                    try openCommentDBLocked(&state).execute(
                        "UPDATE ban_comment_keyword SET is_enabled = 1 WHERE id = ?;",
                        params: [.int(rowId)]
                    )
                    existing.isEnabled = true
                    state.cachedCommentKeywordRules[idx] = existing
                    return (existing, true)
                }
                return (existing, false)
            }
            let rowId = try openCommentDBLocked(&state).execute(
                "INSERT INTO ban_comment_keyword (pattern, is_regex, is_enabled) VALUES (?, ?, ?);",
                params: [.text(trimmed), .bool(isRegex), .bool(isEnabled)]
            )
            let record = CommentKeywordRuleRecord(id: Int(rowId), pattern: trimmed, isRegex: isRegex, isEnabled: isEnabled)
            state.cachedCommentKeywordRules.append(record)
            return (record, true)
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
        return record
    }

    public func updateCommentKeywordRule(
        id: Int,
        pattern: String,
        isRegex: Bool,
        isEnabled: Bool
    ) throws {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if isEnabled {
            let validation = CommentKeywordRuleRecord.validate(pattern: trimmed, isRegex: isRegex)
            guard validation.isValid else { throw CommentKeywordRuleError(validation: validation) }
        } else if trimmed.isEmpty {
            throw CommentKeywordRuleError(validation: .empty)
        }
        let key = Self.commentRuleKey(pattern: trimmed, isRegex: isRegex)
        let changed = try lock.withLock { () throws -> Bool in
            ensureLoadedLocked(&state)
            guard let idx = state.cachedCommentKeywordRules.firstIndex(where: { $0.id == id }) else {
                throw NSError(
                    domain: "PixAPCore.MuteStore",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Comment keyword rule not found: \(id)"]
                )
            }
            let duplicateExists = state.cachedCommentKeywordRules.contains {
                $0.id != id && Self.commentRuleKey(pattern: $0.pattern, isRegex: $0.isRegex) == key
            }
            if duplicateExists {
                throw CommentKeywordRuleError(validation: .duplicate)
            }
            let current = state.cachedCommentKeywordRules[idx]
            guard current.pattern != trimmed || current.isRegex != isRegex || current.isEnabled != isEnabled else {
                return false
            }
            try openCommentDBLocked(&state).execute(
                "UPDATE ban_comment_keyword SET pattern = ?, is_regex = ?, is_enabled = ? WHERE id = ?;",
                params: [.text(trimmed), .bool(isRegex), .bool(isEnabled), .int(id)]
            )
            state.cachedCommentKeywordRules[idx] = CommentKeywordRuleRecord(
                id: id, pattern: trimmed, isRegex: isRegex, isEnabled: isEnabled
            )
            return true
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    public func setCommentKeywordRuleEnabled(id: Int, isEnabled: Bool) throws {
        let changed = try lock.withLock { () throws -> Bool in
            ensureLoadedLocked(&state)
            guard let idx = state.cachedCommentKeywordRules.firstIndex(where: { $0.id == id }) else {
                return false
            }
            var current = state.cachedCommentKeywordRules[idx]
            guard current.isEnabled != isEnabled else { return false }
            if isEnabled {
                let validation = CommentKeywordRuleRecord.validate(pattern: current.pattern, isRegex: current.isRegex)
                guard validation.isValid else { throw CommentKeywordRuleError(validation: validation) }
            }
            try openCommentDBLocked(&state).execute(
                "UPDATE ban_comment_keyword SET is_enabled = ? WHERE id = ?;",
                params: [.bool(isEnabled), .int(id)]
            )
            current.isEnabled = isEnabled
            state.cachedCommentKeywordRules[idx] = current
            return true
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    public func deleteCommentKeywordRule(id: Int) throws {
        let changed = try lock.withLock { () throws -> Bool in
            ensureLoadedLocked(&state)
            guard !state.loaded || state.cachedCommentKeywordRules.contains(where: { $0.id == id }) else { return false }
            try openCommentDBLocked(&state).execute("DELETE FROM ban_comment_keyword WHERE id = ?;", params: [.int(id)])
            state.cachedCommentKeywordRules.removeAll { $0.id == id }
            return true
        }
        if changed {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
        }
    }

    // MARK: - JSON Export / Import (100% compatible with Dart `MuteStore`)

    public func exportJSON() throws -> Data {
        let payload = lock.withLock { () -> MuteExportPayload in
            ensureLoadedLocked(&state)
            return MuteExportPayload(
                banillustid: state.cachedIllusts,
                banuserid: state.cachedUsers,
                bantag: state.cachedTags,
                bancomment: state.cachedComments,
                novelMutedKeywords: state.cachedNovelKeywords,
                commentBlockedUsers: state.cachedCommentBlockedUsers,
                commentKeywordRules: state.cachedCommentKeywordRules
            )
        }
        return try JSONEncoder().encode(payload)
    }

    /// Merges exported mute rules by business unique keys (`illust_id`, `user_id`, `name`, `comment_id`, `novelMutedKeywords`)
    /// rather than backup auto-increment `id`s, preserving all existing local entries without clobbering or duplicating.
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
        let novelKeywords: [String]? = {
            guard let raw = root["novelMutedKeywords"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([String].self, from: bytes)
        }()
        let commentBlockedUserItems: [CommentBlockedUserRecord]? = {
            guard let raw = root["commentBlockedUsers"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([LossyDecodable<CommentBlockedUserRecord>].self, from: bytes).compactMap(\.value)
        }()
        let commentKeywordRuleItems: [CommentKeywordRuleRecord]? = {
            guard let raw = root["commentKeywordRules"] as? [Any],
                  let bytes = try? JSONSerialization.data(withJSONObject: raw) else { return nil }
            return try? decoder.decode([LossyDecodable<CommentKeywordRuleRecord>].self, from: bytes).compactMap(\.value)
        }()

        try lock.withLock {
            if let items = illustItems {
                let conn = try openIllustDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: Int] = [:]
                    for row in try conn.query("SELECT id, illust_id FROM banillustid;") {
                        if let key = row.string("illust_id"), let rowId = row.int("id") {
                            existingByKey[key] = rowId
                        }
                    }
                    for item in items {
                        let key = item.illustId.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { continue }
                        if let existingId = existingByKey[key] {
                            if !item.name.isEmpty {
                                try conn.execute(
                                    "UPDATE banillustid SET name = ? WHERE id = ?;",
                                    params: [.text(item.name), .int(existingId)]
                                )
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO banillustid (illust_id, name) VALUES (?, ?);",
                                params: [.text(key), .text(item.name)]
                            )
                            existingByKey[key] = Int(newId)
                        }
                    }
                }
            }
            if let items = userItems {
                let conn = try openUserDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: Int] = [:]
                    for row in try conn.query("SELECT id, user_id FROM banuserid;") {
                        if let key = row.string("user_id"), let rowId = row.int("id") {
                            existingByKey[key] = rowId
                        }
                    }
                    for item in items {
                        let key = item.userId.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { continue }
                        if let existingId = existingByKey[key] {
                            if !item.name.isEmpty {
                                try conn.execute(
                                    "UPDATE banuserid SET name = ? WHERE id = ?;",
                                    params: [.text(item.name), .int(existingId)]
                                )
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO banuserid (user_id, name) VALUES (?, ?);",
                                params: [.text(key), .text(item.name)]
                            )
                            existingByKey[key] = Int(newId)
                        }
                    }
                }
            }
            if let items = tagItems {
                let conn = try openTagDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: Int] = [:]
                    for row in try conn.query("SELECT id, name FROM bantag;") {
                        if let key = row.string("name"), let rowId = row.int("id") {
                            existingByKey[key] = rowId
                        }
                    }
                    for item in items {
                        let key = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { continue }
                        let resolvedTranslate = item.translateName.isEmpty ? key : item.translateName
                        if let existingId = existingByKey[key] {
                            if !item.translateName.isEmpty {
                                try conn.execute(
                                    "UPDATE bantag SET translate_name = ? WHERE id = ?;",
                                    params: [.text(resolvedTranslate), .int(existingId)]
                                )
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO bantag (translate_name, name) VALUES (?, ?);",
                                params: [.text(resolvedTranslate), .text(key)]
                            )
                            existingByKey[key] = Int(newId)
                        }
                    }
                }
            }
            if let items = commentItems {
                let conn = try openCommentDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: Int] = [:]
                    for row in try conn.query("SELECT id, comment_id FROM banComment;") {
                        if let key = row.string("comment_id"), let rowId = row.int("id") {
                            existingByKey[key] = rowId
                        }
                    }
                    for item in items {
                        let key = item.commentId.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !key.isEmpty else { continue }
                        if let existingId = existingByKey[key] {
                            if !item.name.isEmpty {
                                try conn.execute(
                                    "UPDATE banComment SET name = ? WHERE id = ?;",
                                    params: [.text(item.name), .int(existingId)]
                                )
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO banComment (comment_id, name) VALUES (?, ?);",
                                params: [.text(key), .text(item.name)]
                            )
                            existingByKey[key] = Int(newId)
                        }
                    }
                }
            }
            if let keywords = novelKeywords {
                let conn = try openNovelKeywordDBLocked(&state)
                try conn.transaction {
                    var existingLower = Set<String>()
                    for row in try conn.query("SELECT keyword FROM ban_novel_keyword;") {
                        if let kw = row.string("keyword") {
                            let trimmed = kw.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty {
                                existingLower.insert(trimmed.lowercased())
                            }
                        }
                    }
                    for raw in keywords {
                        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { continue }
                        let lower = trimmed.lowercased()
                        guard existingLower.insert(lower).inserted else { continue }
                        try conn.execute(
                            "INSERT OR IGNORE INTO ban_novel_keyword (keyword) VALUES (?);",
                            params: [.text(trimmed)]
                        )
                    }
                }
            }
            if let items = commentBlockedUserItems {
                let conn = try openCommentDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: (rowId: Int, storedKey: String)] = [:]
                    for row in try conn.query("SELECT id, user_id FROM ban_comment_user;") {
                        guard let storedKey = row.string("user_id"), let rowId = row.int("id"),
                              let parsed = Int(storedKey.trimmingCharacters(in: .whitespacesAndNewlines)),
                              parsed > 0 else { continue }
                        let canonical = String(parsed)
                        if existingByKey[canonical] == nil || storedKey == canonical {
                            existingByKey[canonical] = (rowId, storedKey)
                        }
                    }
                    for item in items {
                        let rawKey = item.userId.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let parsed = Int(rawKey), parsed > 0 else { continue }
                        let key = String(parsed)
                        if let existing = existingByKey[key] {
                            if existing.storedKey != key {
                                try conn.execute(
                                    "UPDATE ban_comment_user SET user_id = ? WHERE id = ?;",
                                    params: [.text(key), .int(existing.rowId)]
                                )
                                existingByKey[key] = (existing.rowId, key)
                            }
                            if !item.name.isEmpty {
                                try conn.execute(
                                    "UPDATE ban_comment_user SET name = ? WHERE id = ?;",
                                    params: [.text(item.name), .int(existing.rowId)]
                                )
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO ban_comment_user (user_id, name) VALUES (?, ?);",
                                params: [.text(key), .text(item.name)]
                            )
                            existingByKey[key] = (Int(newId), key)
                        }
                    }
                }
            }
            if let items = commentKeywordRuleItems {
                let conn = try openCommentDBLocked(&state)
                try conn.transaction {
                    var existingByKey: [String: (rowId: Int, isEnabled: Bool)] = [:]
                    for row in try conn.query("SELECT id, pattern, is_regex, is_enabled FROM ban_comment_keyword;") {
                        guard let pattern = row.string("pattern"), let rowId = row.int("id") else { continue }
                        let key = Self.commentRuleKey(
                            pattern: pattern.trimmingCharacters(in: .whitespacesAndNewlines),
                            isRegex: row.bool("is_regex")
                        )
                        if existingByKey[key] == nil {
                            existingByKey[key] = (rowId, row.bool("is_enabled"))
                        }
                    }
                    for item in items {
                        let pattern = item.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pattern.isEmpty else { continue }
                        let key = Self.commentRuleKey(pattern: pattern, isRegex: item.isRegex)
                        if let existing = existingByKey[key] {
                            if item.isEnabled, !existing.isEnabled {
                                try conn.execute(
                                    "UPDATE ban_comment_keyword SET is_enabled = 1 WHERE id = ?;",
                                    params: [.int(existing.rowId)]
                                )
                                existingByKey[key] = (existing.rowId, true)
                            }
                        } else {
                            let newId = try conn.execute(
                                "INSERT INTO ban_comment_keyword (pattern, is_regex, is_enabled) VALUES (?, ?, ?);",
                                params: [.text(pattern), .bool(item.isRegex), .bool(item.isEnabled)]
                            )
                            existingByKey[key] = (Int(newId), item.isEnabled)
                        }
                    }
                }
            }
            try reloadLocked(&state)
        }
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
    }

    public func close() {
        let conns: [SQLiteConnection] = lock.withLock {
            let active = [state.tagConn, state.illustConn, state.userConn, state.commentConn, state.novelKeywordConn].compactMap { $0 }
            state.tagConn = nil
            state.illustConn = nil
            state.userConn = nil
            state.commentConn = nil
            state.novelKeywordConn = nil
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
        try conn.migrate(to: 2, onCreate: { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS bantag (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                translate_name TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
            try db.execute("CREATE INDEX IF NOT EXISTS idx_bantag_name ON bantag(name);")
        }, onUpgrade: { db, oldVersion, _ in
            if oldVersion < 2 {
                try db.execute("CREATE INDEX IF NOT EXISTS idx_bantag_name ON bantag(name);")
            }
        })
        s.tagConn = conn
        return conn
    }

    private func openIllustDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let illustConn = s.illustConn { return illustConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banillustid.db"))
        try conn.migrate(to: 2, onCreate: { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banillustid (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                illust_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
            try db.execute("CREATE INDEX IF NOT EXISTS idx_banillustid_illust_id ON banillustid(illust_id);")
        }, onUpgrade: { db, oldVersion, _ in
            if oldVersion < 2 {
                try db.execute("CREATE INDEX IF NOT EXISTS idx_banillustid_illust_id ON banillustid(illust_id);")
            }
        })
        s.illustConn = conn
        return conn
    }

    private func openUserDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let userConn = s.userConn { return userConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banuserid.db"))
        try conn.migrate(to: 2, onCreate: { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banuserid (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                user_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
            try db.execute("CREATE INDEX IF NOT EXISTS idx_banuserid_user_id ON banuserid(user_id);")
        }, onUpgrade: { db, oldVersion, _ in
            if oldVersion < 2 {
                try db.execute("CREATE INDEX IF NOT EXISTS idx_banuserid_user_id ON banuserid(user_id);")
            }
        })
        s.userConn = conn
        return conn
    }

    private func openCommentDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let commentConn = s.commentConn { return commentConn }
        // Exact legacy filename with double 'n' and camelCase table name `banComment`.
        let conn = try SQLiteConnection(path: locations.databasePath(named: "banncommentid.db"))
        try conn.migrate(to: 3, onCreate: { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS banComment (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                comment_id TEXT NOT NULL,
                name TEXT NOT NULL
            );
            """)
            try Self.createCommentBlockingTables(db)
        }, onUpgrade: { db, oldVersion, _ in
            if oldVersion < 3 {
                try Self.createCommentBlockingTables(db)
            }
        })
        // Defensive schema repair (create tables -> add missing columns -> create indexes)
        // in case a legacy/restored DB has unexpected user_version or partial schema.
        try conn.execute("""
        CREATE TABLE IF NOT EXISTS banComment (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            comment_id TEXT NOT NULL,
            name TEXT NOT NULL
        );
        """)
        try Self.createCommentBlockingTables(conn)
        try Self.repairCommentBlockingColumns(conn)
        _ = try? conn.execute("CREATE INDEX IF NOT EXISTS idx_bancomment_comment_id ON banComment(comment_id);")
        _ = try? conn.execute("CREATE INDEX IF NOT EXISTS idx_ban_comment_user_user_id ON ban_comment_user(user_id);")
        s.commentConn = conn
        return conn
    }

    private static func createCommentBlockingTables(_ db: SQLiteConnection) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS ban_comment_user (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL
        );
        """)
        try db.execute("""
        CREATE TABLE IF NOT EXISTS ban_comment_keyword (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            pattern TEXT NOT NULL,
            is_regex INTEGER NOT NULL DEFAULT 0,
            is_enabled INTEGER NOT NULL DEFAULT 1
        );
        """)
    }

    private static func repairCommentBlockingColumns(_ db: SQLiteConnection) throws {
        let required: [(table: String, column: String, definition: String)] = [
            ("banComment", "id", "INTEGER"),
            ("banComment", "comment_id", "TEXT NOT NULL DEFAULT ''"),
            ("banComment", "name", "TEXT NOT NULL DEFAULT ''"),
            ("ban_comment_user", "id", "INTEGER"),
            ("ban_comment_user", "user_id", "TEXT NOT NULL DEFAULT ''"),
            ("ban_comment_user", "name", "TEXT NOT NULL DEFAULT ''"),
            ("ban_comment_keyword", "id", "INTEGER"),
            ("ban_comment_keyword", "pattern", "TEXT NOT NULL DEFAULT ''"),
            ("ban_comment_keyword", "is_regex", "INTEGER NOT NULL DEFAULT 0"),
            ("ban_comment_keyword", "is_enabled", "INTEGER NOT NULL DEFAULT 1"),
        ]
        for item in required {
            if try !db.hasColumn(table: item.table, column: item.column) {
                try db.execute("ALTER TABLE \(item.table) ADD COLUMN \(item.column) \(item.definition);")
            }
        }
    }

    private func openNovelKeywordDBLocked(_ s: inout State) throws -> SQLiteConnection {
        if let novelKeywordConn = s.novelKeywordConn { return novelKeywordConn }
        let conn = try SQLiteConnection(path: locations.databasePath(named: "ban_novel_keyword.db"))
        try conn.migrate(to: 1, onCreate: { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS ban_novel_keyword (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                keyword TEXT NOT NULL UNIQUE
            );
            """)
        })
        s.novelKeywordConn = conn
        return conn
    }
}
