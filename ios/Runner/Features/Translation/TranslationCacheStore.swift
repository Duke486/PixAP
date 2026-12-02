import CryptoKit
import Foundation
import SQLite3

/// Lookup outcome from the two-tier translation cache (L1 Memory LRU + L2 SQLite).
enum TranslationCacheHit: Equatable, Sendable {
    case positive(String)
    case negative(reason: String)
    case miss
}

/// Thread-safe two-tier translation cache:
/// - L1: In-memory LRU (`maxMemoryEntries = 2_000`) for 0ms scrolling re-hits.
/// - L2: Persistent SQLite3 in `Library/Caches/pixap_translation.sqlite3` (`maxDiskEntries = 50_000`,
///   30-day inactivity TTL), storing positive translations (shared across models) and persistent
///   negative entries ONLY for explicit R-18 policy refusals (5 days). Non-R-18 refusals use a
///   short in-memory cooldown only and are never persisted to SQLite.
actor TranslationCacheStore {
    static let shared = TranslationCacheStore()

    static let r18NegativeTTL: TimeInterval = 5 * 24 * 60 * 60       // 5 days (SQLite + memory)
    static let transientNegativeTTL: TimeInterval = 10               // 10 seconds (memory only)
    static let positiveInactivityTTL: TimeInterval = 30 * 24 * 60 * 60 // 30 days
    static let maxMemoryEntries = 2_000
    static let maxDiskEntries = 50_000

    private static func isPersistentR18RefusalReason(_ reason: String) -> Bool {
        reason == "r18_refused" || reason == "r18_content_filter"
    }

    private struct MemoryEntry {
        let value: TranslationCacheHit
        let expiresAt: TimeInterval?
        var accessTick: UInt64
    }

    private let dbPath: String
    private var db: OpaquePointer?
    private var memoryCache: [String: MemoryEntry] = [:]
    private var accessCounter: UInt64 = 0
    private var writesSincePrune = 0

    init(databasePath: String? = nil) {
        if let databasePath {
            self.dbPath = databasePath
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.dbPath = caches.appendingPathComponent("pixap_translation.sqlite3").path
        }
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    /// Computes a deterministic cross-model cache key.
    nonisolated static func cacheKey(
        text: String,
        targetLanguage: AppLanguagePolicy,
        contextFingerprint: String
    ) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = "\(normalized)|\(targetLanguage.code)|\(TranslationConfigSnapshot.promptVersion)|\(contextFingerprint)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func lookup(key: String, now: TimeInterval = Date().timeIntervalSince1970) -> TranslationCacheHit {
        // 1) L1 memory check
        if var entry = memoryCache[key] {
            if let exp = entry.expiresAt, exp <= now {
                memoryCache.removeValue(forKey: key)
            } else {
                accessCounter &+= 1
                entry.accessTick = accessCounter
                memoryCache[key] = entry
                return entry.value
            }
        }

        // 2) L2 SQLite check
        openDatabaseIfNeeded()
        guard let db else { return .miss }

        // Check positive table first
        let positiveSQL = "SELECT translated_text FROM translations WHERE cache_key = ? LIMIT 1;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, positiveSQL, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
                let text = String(cString: cStr)
                touchPositiveAccess(key: key, now: Int64(now))
                putMemory(key: key, value: .positive(text), expiresAt: nil)
                return .positive(text)
            }
        }

        // Check negative cache table
        let negativeSQL = "SELECT reason, expires_at FROM negative_cache WHERE cache_key = ? LIMIT 1;"
        var negStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, negativeSQL, -1, &negStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(negStmt) }
            bindText(negStmt, index: 1, value: key)
            if sqlite3_step(negStmt) == SQLITE_ROW {
                let expiresAt = TimeInterval(sqlite3_column_int64(negStmt, 1))
                if expiresAt > now {
                    let reason = sqlite3_column_text(negStmt, 0).map { String(cString: $0) } ?? "blocked"
                    if Self.isPersistentR18RefusalReason(reason) {
                        putMemory(key: key, value: .negative(reason: reason), expiresAt: expiresAt)
                        return .negative(reason: reason)
                    } else {
                        deleteNegative(key: key)
                    }
                } else {
                    deleteNegative(key: key)
                }
            }
        }

        return .miss
    }

    func storePositive(key: String, translatedText: String, now: TimeInterval = Date().timeIntervalSince1970) {
        let trimmed = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        putMemory(key: key, value: .positive(trimmed), expiresAt: nil)

        openDatabaseIfNeeded()
        guard let db else { return }

        let sql = """
        INSERT INTO translations (cache_key, translated_text, updated_at, last_accessed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(cache_key) DO UPDATE SET
            translated_text = excluded.translated_text,
            updated_at = excluded.updated_at,
            last_accessed_at = excluded.last_accessed_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            let ts = Int64(now)
            bindText(stmt, index: 1, value: key)
            bindText(stmt, index: 2, value: trimmed)
            sqlite3_bind_int64(stmt, 3, ts)
            sqlite3_bind_int64(stmt, 4, ts)
            sqlite3_step(stmt)
        }
        deleteNegative(key: key)

        writesSincePrune += 1
        if writesSincePrune >= 200 {
            writesSincePrune = 0
            pruneDiskIfNeeded(now: now)
        }
    }

    func storeNegative(
        key: String,
        reason: String,
        ttl: TimeInterval,
        persistToDisk: Bool = false,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        guard ttl > 0 else { return }
        let expiresAt = now + ttl
        putMemory(key: key, value: .negative(reason: reason), expiresAt: expiresAt)

        guard persistToDisk, Self.isPersistentR18RefusalReason(reason) else { return }

        openDatabaseIfNeeded()
        guard let db else { return }

        let sql = """
        INSERT INTO negative_cache (cache_key, reason, expires_at)
        VALUES (?, ?, ?)
        ON CONFLICT(cache_key) DO UPDATE SET
            reason = excluded.reason,
            expires_at = excluded.expires_at;
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            bindText(stmt, index: 2, value: reason)
            sqlite3_bind_int64(stmt, 3, Int64(expiresAt))
            sqlite3_step(stmt)
        }
    }

    func entryCount() -> Int {
        openDatabaseIfNeeded()
        guard let db else { return memoryCache.count }
        let sql = "SELECT COUNT(*) FROM translations;"
        var stmt: OpaquePointer?
        var count = 0
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                count = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        return count
    }

    func clearAll() {
        memoryCache.removeAll()
        openDatabaseIfNeeded()
        guard let db else { return }
        sqlite3_exec(db, "DELETE FROM translations; DELETE FROM negative_cache; VACUUM;", nil, nil, nil)
    }

    // MARK: - Private Helpers

    private func putMemory(key: String, value: TranslationCacheHit, expiresAt: TimeInterval?) {
        accessCounter &+= 1
        memoryCache[key] = MemoryEntry(value: value, expiresAt: expiresAt, accessTick: accessCounter)
        if memoryCache.count > Self.maxMemoryEntries {
            // Evict oldest ~20% in a single sweep
            let sorted = memoryCache.sorted { $0.value.accessTick < $1.value.accessTick }
            let removeCount = max(1, Self.maxMemoryEntries / 5)
            for (evictKey, _) in sorted.prefix(removeCount) {
                memoryCache.removeValue(forKey: evictKey)
            }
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
        CREATE TABLE IF NOT EXISTS translations (
            cache_key TEXT PRIMARY KEY,
            translated_text TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            last_accessed_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_translations_accessed ON translations(last_accessed_at);
        CREATE TABLE IF NOT EXISTS negative_cache (
            cache_key TEXT PRIMARY KEY,
            reason TEXT NOT NULL,
            expires_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_negative_expires ON negative_cache(expires_at);
        DELETE FROM negative_cache WHERE reason NOT IN ('r18_refused', 'r18_content_filter');
        """
        sqlite3_exec(handle, schema, nil, nil, nil)
    }

    private func touchPositiveAccess(key: String, now: Int64) {
        guard let db else { return }
        let sql = "UPDATE translations SET last_accessed_at = ? WHERE cache_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, now)
            bindText(stmt, index: 2, value: key)
            sqlite3_step(stmt)
        }
    }

    private func deleteNegative(key: String) {
        guard let db else { return }
        let sql = "DELETE FROM negative_cache WHERE cache_key = ?;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: key)
            sqlite3_step(stmt)
        }
    }

    private func pruneDiskIfNeeded(now: TimeInterval) {
        guard let db else { return }
        let expiryCutoff = Int64(now - Self.positiveInactivityTTL)
        let nowInt = Int64(now)

        let sql = """
        DELETE FROM negative_cache WHERE expires_at <= \(nowInt) OR reason NOT IN ('r18_refused', 'r18_content_filter');
        DELETE FROM translations WHERE last_accessed_at < \(expiryCutoff);
        DELETE FROM translations WHERE cache_key IN (
            SELECT cache_key FROM translations
            ORDER BY last_accessed_at DESC
            LIMIT -1 OFFSET \(Self.maxDiskEntries)
        );
        """
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = value.withCString { cStr in
            sqlite3_bind_text(stmt, index, cStr, -1, transient)
        }
    }
}
