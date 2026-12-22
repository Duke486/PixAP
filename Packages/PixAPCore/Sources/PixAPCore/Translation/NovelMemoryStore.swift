import Foundation
import SQLite3

// MARK: - Compact Per-Work Story Bible ("小本子")

/// Single locked terminology entry inside a novel's Story Bible.
/// Once recorded on first appearance, `target` is immutable so character names and proper
/// nouns stay 100% consistent across long chapters and serialized episodes.
public struct NovelGlossaryEntry: Codable, Equatable, Sendable {
    public let source: String
    public let target: String
    /// `"char"` | `"place"` | `"term"` | `"title"`
    public let kind: String
    public var note: String?
    public let lockedAt: Int64
    public var lastUsedSeq: Int

    public init(
        source: String,
        target: String,
        kind: String,
        note: String? = nil,
        lockedAt: Int64,
        lastUsedSeq: Int
    ) {
        self.source = source
        self.target = target
        self.kind = kind
        self.note = note
        self.lockedAt = lockedAt
        self.lastUsedSeq = lastUsedSeq
    }
}

/// Strictly bounded, anti-bloat per-novel (or per-series) translation memory.
/// Hard caps ensure the injected prompt footprint always stays compact (~300–500 tokens max),
/// maximizing literary consistency while preventing context bloat or token explosion.
public struct NovelStoryBible: Codable, Equatable, Sendable {
    public static let maxSummaryChars = 220
    public static let maxVoiceChars = 60
    public static let maxGlossaryEntries = 48
    public static let maxTermChars = 24
    public static let maxNoteChars = 18

    public let scopeKey: String
    public let targetLanguageCode: String
    public var settingSummary: String
    public var styleVoice: String
    public var glossary: [NovelGlossaryEntry]
    public var updatedAt: TimeInterval
    public var lastAccessedAt: TimeInterval
    public var processedChunkCount: Int

    public init(
        scopeKey: String,
        targetLanguageCode: String,
        settingSummary: String,
        styleVoice: String,
        glossary: [NovelGlossaryEntry],
        updatedAt: TimeInterval,
        lastAccessedAt: TimeInterval,
        processedChunkCount: Int
    ) {
        self.scopeKey = scopeKey
        self.targetLanguageCode = targetLanguageCode
        self.settingSummary = settingSummary
        self.styleVoice = styleVoice
        self.glossary = glossary
        self.updatedAt = updatedAt
        self.lastAccessedAt = lastAccessedAt
        self.processedChunkCount = processedChunkCount
    }

    public static func empty(scopeKey: String, targetLanguageCode: String, now: TimeInterval = Date().timeIntervalSince1970) -> NovelStoryBible {
        NovelStoryBible(
            scopeKey: scopeKey,
            targetLanguageCode: targetLanguageCode,
            settingSummary: "",
            styleVoice: "",
            glossary: [],
            updatedAt: now,
            lastAccessedAt: now,
            processedChunkCount: 0
        )
    }

    public var isEmpty: Bool {
        settingSummary.isEmpty && styleVoice.isEmpty && glossary.isEmpty
    }

    /// Formats a tight, token-efficient `[Story Bible]` block for prompt injection.
    public func renderPromptBlock() -> String? {
        guard !isEmpty else { return nil }
        var lines: [String] = ["[Story Bible - MUST FOLLOW LOCKED TERMS]"]
        if !settingSummary.isEmpty {
            lines.append("Setting: \(settingSummary)")
        }
        if !styleVoice.isEmpty {
            lines.append("Style: \(styleVoice)")
        }
        if !glossary.isEmpty {
            let formatted = glossary.map { e -> String in
                if let n = e.note, !n.isEmpty {
                    return "\(e.source)=\(e.target)(\(n))"
                }
                return "\(e.source)=\(e.target)"
            }
            lines.append("Terms: " + formatted.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }

    /// Client-side LRU recency refresh: scans the source chunk and translated prose for any
    /// already-locked glossary entries so protagonists and recurring terms stay fresh even when
    /// the model obeys "NEVER repeat terms already in [Story Bible]".
    // 用户决策：客户端按每块原文与译文自动刷新 Story Bible 已有词条的 LRU 活跃序号，杜绝长篇连载优先淘汰主角名。
    @discardableResult
    public mutating func touchReferencedTerms(
        sourceText: String,
        translatedText: String,
        advanceSeq: Bool = true,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        if advanceSeq {
            processedChunkCount += 1
        } else if processedChunkCount == 0 {
            processedChunkCount = 1
        }
        let seq = processedChunkCount
        let touched = refreshGlossaryRecency(sourceText: sourceText, translatedText: translatedText, seq: seq)
        if touched {
            updatedAt = now
        }
        lastAccessedAt = now
        return touched
    }

    private mutating func refreshGlossaryRecency(
        sourceText: String?,
        translatedText: String?,
        seq: Int
    ) -> Bool {
        guard !glossary.isEmpty else { return false }
        let normSource = sourceText?.lowercased() ?? ""
        let normTranslated = translatedText?.lowercased() ?? ""
        guard !normSource.isEmpty || !normTranslated.isEmpty else { return false }
        var touched = false
        for idx in glossary.indices {
            let srcKey = Self.normalizeKey(glossary[idx].source)
            let dstKey = Self.normalizeKey(glossary[idx].target)
            let hitSource = !srcKey.isEmpty && !normSource.isEmpty && normSource.contains(srcKey)
            let hitTarget = !dstKey.isEmpty && !normTranslated.isEmpty && normTranslated.contains(dstKey)
            if (hitSource || hitTarget) && glossary[idx].lastUsedSeq < seq {
                glossary[idx].lastUsedSeq = seq
                touched = true
            }
        }
        return touched
    }

    /// Merges a model-emitted delta JSON into this Story Bible while strictly enforcing:
    /// 1) First-occurrence lock: existing glossary translations are NEVER overwritten.
    /// 2) Client-side LRU touch BEFORE eviction so recurring protagonists are never evicted first.
    /// 3) Anti-bloat caps: summary <= 220 chars, voice <= 60 chars, glossary <= 48 entries.
    /// 4) Noise filtering: rejects generic punctuation, stopwords, and overly long phrases.
    @discardableResult
    public mutating func mergeDelta(
        jsonString: String,
        sourceText: String? = nil,
        translatedText: String? = nil,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> Bool {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }

        var mutated = false
        processedChunkCount += 1
        let seq = processedChunkCount

        // Touch existing referenced glossary entries BEFORE adding/evicting so active protagonists stay hot.
        if refreshGlossaryRecency(sourceText: sourceText, translatedText: translatedText, seq: seq) {
            mutated = true
        }

        if let rawSummary = (root["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSummary.isEmpty {
            let clamped = String(rawSummary.prefix(Self.maxSummaryChars))
            if clamped != settingSummary {
                settingSummary = clamped
                mutated = true
            }
        }

        if let rawVoice = (root["voice"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawVoice.isEmpty {
            let clamped = String(rawVoice.prefix(Self.maxVoiceChars))
            // Keep initial established voice unless empty or noticeably richer
            if styleVoice.isEmpty {
                styleVoice = clamped
                mutated = true
            }
        }

        if let additions = root["add"] as? [[String: Any]] {
            var indexByNormalizedSource: [String: Int] = [:]
            for (idx, item) in glossary.enumerated() {
                indexByNormalizedSource[Self.normalizeKey(item.source)] = idx
            }

            for raw in additions {
                guard let rawSrc = (raw["s"] as? String) ?? (raw["source"] as? String),
                      let rawDst = (raw["t"] as? String) ?? (raw["target"] as? String) else {
                    continue
                }
                let src = rawSrc.trimmingCharacters(in: .whitespacesAndNewlines)
                let dst = rawDst.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isValidGlossaryCandidate(source: src, target: dst) else { continue }

                let normKey = Self.normalizeKey(src)
                let rawNote = ((raw["n"] as? String) ?? (raw["note"] as? String))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanNote = (rawNote?.isEmpty == false) ? String(rawNote!.prefix(Self.maxNoteChars)) : nil

                if let existingIdx = indexByNormalizedSource[normKey] {
                    // FIRST-OCCURRENCE LOCK: never alter `target`, only refresh recency & empty note.
                    glossary[existingIdx].lastUsedSeq = seq
                    if (glossary[existingIdx].note?.isEmpty ?? true), let cleanNote {
                        glossary[existingIdx].note = cleanNote
                        mutated = true
                    }
                    continue
                }

                let rawKind = ((raw["k"] as? String) ?? (raw["kind"] as? String) ?? "term").lowercased()
                let validKind: String
                switch rawKind {
                case "char", "character", "person", "name": validKind = "char"
                case "place", "location": validKind = "place"
                case "title", "honorific": validKind = "title"
                default: validKind = "term"
                }

                let entry = NovelGlossaryEntry(
                    source: String(src.prefix(Self.maxTermChars)),
                    target: String(dst.prefix(Self.maxTermChars)),
                    kind: validKind,
                    note: cleanNote,
                    lockedAt: Int64(now),
                    lastUsedSeq: seq
                )
                indexByNormalizedSource[normKey] = glossary.count
                glossary.append(entry)
                mutated = true
            }
        }

        // Enforce hard glossary ceiling (evict least-recently-used non-character terms first)
        if glossary.count > Self.maxGlossaryEntries {
            while glossary.count > Self.maxGlossaryEntries {
                let evictIdx: Int
                if let nonChar = glossary.enumerated()
                    .filter({ $0.element.kind != "char" })
                    .min(by: { $0.element.lastUsedSeq < $1.element.lastUsedSeq })?.offset {
                    evictIdx = nonChar
                } else {
                    evictIdx = glossary.enumerated()
                        .min(by: { $0.element.lastUsedSeq < $1.element.lastUsedSeq })?.offset ?? 0
                }
                glossary.remove(at: evictIdx)
            }
            mutated = true
        }

        updatedAt = now
        lastAccessedAt = now
        return mutated
    }

    private static func normalizeKey(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func isValidGlossaryCandidate(source: String, target: String) -> Bool {
        guard !source.isEmpty, !target.isEmpty else { return false }
        guard source.count <= maxTermChars, target.count <= maxTermChars else { return false }
        guard !source.contains("\n"), !target.contains("\n") else { return false }
        // Must contain at least one letter/ideograph (reject pure punctuation/digits)
        let hasAlpha = source.unicodeScalars.contains { $0.properties.isAlphabetic }
        guard hasAlpha else { return false }
        // Reject tiny single-kana grammatical particles
        if source.count == 1 {
            let scalar = source.unicodeScalars.first!.value
            if (0x3040...0x309F).contains(scalar) { return false }
        }
        return true
    }
}

// MARK: - SQLite Persistent Store with Sliding Retention TTL

/// Stores compact per-work `NovelStoryBible` records in `Library/Caches/pixap_novel_memory.sqlite3`.
/// Opening a novel resets `last_accessed_at` (sliding expiration window) and lazily prunes stale entries.
public actor NovelMemoryStore {
    public static let shared = NovelMemoryStore()

    private let dbPath: String
    private var db: OpaquePointer?
    private var memoryCache: [String: NovelStoryBible] = [:]

    public init(databasePath: String? = nil) {
        if let databasePath {
            self.dbPath = databasePath
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.dbPath = caches.appendingPathComponent("pixap_novel_memory.sqlite3").path
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    public nonisolated static func scopeKey(novelId: Int, seriesId: Int?, targetLanguage: AppLanguagePolicy) -> String {
        if let sid = seriesId, sid > 0 {
            return "series:\(sid):\(targetLanguage.code)"
        }
        return "novel:\(novelId):\(targetLanguage.code)"
    }

    /// Resets the sliding expiration timer when a novel (or episode in a series) is opened,
    /// and prunes any expired entries according to the user's configured retention days.
    public func touch(scopeKey: String, retentionDays: Int, now: TimeInterval = Date().timeIntervalSince1970) {
        pruneExpired(retentionDays: retentionDays, now: now)
        if var cached = memoryCache[scopeKey] {
            cached.lastAccessedAt = now
            memoryCache[scopeKey] = cached
        }
        openDatabaseIfNeeded()
        guard let db else { return }
        let sql = "UPDATE novel_story_bibles SET last_accessed_at = ? WHERE scope_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(now))
            bindText(stmt, index: 2, value: scopeKey)
            sqlite3_step(stmt)
        }
    }

    public func load(scopeKey: String, retentionDays: Int, now: TimeInterval = Date().timeIntervalSince1970) -> NovelStoryBible? {
        pruneExpired(retentionDays: retentionDays, now: now)
        if var cached = memoryCache[scopeKey] {
            cached.lastAccessedAt = now
            memoryCache[scopeKey] = cached
            return cached
        }
        openDatabaseIfNeeded()
        guard let db else { return nil }
        let sql = "SELECT payload_json, last_accessed_at FROM novel_story_bibles WHERE scope_key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: scopeKey)
            if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
                let jsonStr = String(cString: cStr)
                let lastAccess = TimeInterval(sqlite3_column_int64(stmt, 1))
                if retentionDays > 0, (now - lastAccess) > TimeInterval(retentionDays) * 86_400 {
                    delete(scopeKey: scopeKey)
                    return nil
                }
                if let data = jsonStr.data(using: .utf8),
                   var decoded = try? JSONDecoder().decode(NovelStoryBible.self, from: data) {
                    decoded.lastAccessedAt = now
                    memoryCache[scopeKey] = decoded
                    touchSQLOnly(scopeKey: scopeKey, now: now)
                    return decoded
                }
            }
        }
        return nil
    }

    public func save(_ bible: NovelStoryBible, retentionDays: Int, now: TimeInterval = Date().timeIntervalSince1970) {
        var copy = bible
        copy.updatedAt = now
        copy.lastAccessedAt = now
        memoryCache[copy.scopeKey] = copy

        openDatabaseIfNeeded()
        guard let db,
              let data = try? JSONEncoder().encode(copy),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        let sql = """
        INSERT INTO novel_story_bibles (scope_key, payload_json, updated_at, last_accessed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(scope_key) DO UPDATE SET
            payload_json = excluded.payload_json,
            updated_at = excluded.updated_at,
            last_accessed_at = excluded.last_accessed_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: copy.scopeKey)
            bindText(stmt, index: 2, value: jsonStr)
            sqlite3_bind_int64(stmt, 3, Int64(now))
            sqlite3_bind_int64(stmt, 4, Int64(now))
            sqlite3_step(stmt)
        }
        pruneExpired(retentionDays: retentionDays, now: now)
    }

    public func pruneExpired(retentionDays: Int, now: TimeInterval = Date().timeIntervalSince1970) {
        guard retentionDays > 0 else { return }
        let cutoff = now - TimeInterval(retentionDays) * 86_400
        memoryCache = memoryCache.filter { $0.value.lastAccessedAt >= cutoff }

        openDatabaseIfNeeded()
        guard let db else { return }
        let sql = "DELETE FROM novel_story_bibles WHERE last_accessed_at < ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(cutoff))
            sqlite3_step(stmt)
        }
    }

    public func clearAll() {
        memoryCache.removeAll()
        openDatabaseIfNeeded()
        guard let db else { return }
        sqlite3_exec(db, "DELETE FROM novel_story_bibles; VACUUM;", nil, nil, nil)
    }

    // MARK: - SQLite Helpers

    private func delete(scopeKey: String) {
        memoryCache.removeValue(forKey: scopeKey)
        guard let db else { return }
        let sql = "DELETE FROM novel_story_bibles WHERE scope_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: scopeKey)
            sqlite3_step(stmt)
        }
    }

    private func touchSQLOnly(scopeKey: String, now: TimeInterval) {
        guard let db else { return }
        let sql = "UPDATE novel_story_bibles SET last_accessed_at = ? WHERE scope_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(now))
            bindText(stmt, index: 2, value: scopeKey)
            sqlite3_step(stmt)
        }
    }

    private func openDatabaseIfNeeded() {
        guard db == nil else { return }
        let dir = URL(fileURLWithPath: dbPath).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK,
              let handle else {
            if let handle { sqlite3_close(handle) }
            return
        }
        db = handle
        let schema = """
        PRAGMA journal_mode = WAL;
        PRAGMA synchronous = NORMAL;
        CREATE TABLE IF NOT EXISTS novel_story_bibles (
            scope_key TEXT PRIMARY KEY,
            payload_json TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            last_accessed_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_novel_bible_accessed ON novel_story_bibles(last_accessed_at);
        """
        sqlite3_exec(handle, schema, nil, nil, nil)
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, index, cStr, -1, transient)
        }
    }
}
