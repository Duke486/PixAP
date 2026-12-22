import CryptoKit
import Foundation
import SQLite3

/// Lookup outcome from the two-tier translation cache (L1 Memory LRU + L2 SQLite).
public enum TranslationCacheHit: Equatable, Sendable {
    case positive(String)
    case negative(reason: String)
    case miss
}

/// Thread-safe two-tier translation cache:
/// - L1: O(1) doubly-linked in-memory LRU (`maxMemoryEntries = 4_000`) for 0ms scrolling re-hits.
/// - L2: Persistent SQLite3 in `Library/Caches/pixap_translation.sqlite3` (`maxDiskEntries = 50_000`,
///   30-day inactivity TTL, incremental `auto_vacuum`), storing positive translations (shared across
///   models) and persistent negative entries ONLY for explicit R-18 policy refusals (5 days). Non-R-18
///   refusals use a short in-memory cooldown only and are never persisted to SQLite.
public actor TranslationCacheStore {
    public static let shared = TranslationCacheStore()

    public static let r18NegativeTTL: TimeInterval = 5 * 24 * 60 * 60       // 5 days (SQLite + memory)
    public static let transientNegativeTTL: TimeInterval = 10               // 10 seconds (memory only)
    public static let positiveInactivityTTL: TimeInterval = 30 * 24 * 60 * 60 // 30 days
    public static let maxMemoryEntries = 4_000
    public static let maxDiskEntries = 50_000

    private static func isPersistentR18RefusalReason(_ reason: String) -> Bool {
        reason == "r18_refused" || reason == "r18_content_filter"
    }

    /// Fast lock-protected O(1) doubly-linked LRU L1 memory tier accessible synchronously from any
    /// thread (including MainActor) so cached titles/tags/comments resolve in 0ms without spawning
    /// a Task, hopping actors, or sorting thousands of entries under the lock.
    private final class L1MemoryTier: @unchecked Sendable {
        private final class Node {
            let key: String
            var value: TranslationCacheHit
            var expiresAt: TimeInterval?
            var prev: Node?
            var next: Node?

            init(key: String, value: TranslationCacheHit, expiresAt: TimeInterval?) {
                self.key = key
                self.value = value
                self.expiresAt = expiresAt
            }
        }

        private let lock = NSLock()
        private var map: [String: Node] = [:]
        private var head: Node? // Most recently used
        private var tail: Node? // Least recently used

        deinit {
            unlinkAllLocked()
        }

        func get(key: String, now: TimeInterval) -> TranslationCacheHit? {
            lock.lock()
            defer { lock.unlock() }
            guard let node = map[key] else { return nil }
            if let exp = node.expiresAt, exp <= now {
                removeNodeLocked(node)
                map.removeValue(forKey: key)
                return nil
            }
            moveToHeadLocked(node)
            return node.value
        }

        func put(key: String, value: TranslationCacheHit, expiresAt: TimeInterval?) {
            lock.lock()
            defer { lock.unlock() }
            if let existing = map[key] {
                existing.value = value
                existing.expiresAt = expiresAt
                moveToHeadLocked(existing)
                return
            }
            let node = Node(key: key, value: value, expiresAt: expiresAt)
            map[key] = node
            insertAtHeadLocked(node)
            while map.count > TranslationCacheStore.maxMemoryEntries, let lru = tail {
                removeNodeLocked(lru)
                map.removeValue(forKey: lru.key)
            }
        }

        func clear() {
            lock.lock()
            unlinkAllLocked()
            map.removeAll()
            lock.unlock()
        }

        func clearNegative() {
            lock.lock()
            var cursor = head
            while let node = cursor {
                cursor = node.next
                if case .negative = node.value {
                    removeNodeLocked(node)
                    map.removeValue(forKey: node.key)
                }
            }
            lock.unlock()
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return map.count
        }

        private func insertAtHeadLocked(_ node: Node) {
            node.prev = nil
            node.next = head
            head?.prev = node
            head = node
            if tail == nil {
                tail = node
            }
        }

        private func removeNodeLocked(_ node: Node) {
            let prev = node.prev
            let next = node.next
            if let prev {
                prev.next = next
            } else {
                head = next
            }
            if let next {
                next.prev = prev
            } else {
                tail = prev
            }
            node.prev = nil
            node.next = nil
        }

        private func moveToHeadLocked(_ node: Node) {
            guard node !== head else { return }
            removeNodeLocked(node)
            insertAtHeadLocked(node)
        }

        private func unlinkAllLocked() {
            var cursor = head
            while let node = cursor {
                cursor = node.next
                node.prev = nil
                node.next = nil
            }
            head = nil
            tail = nil
        }
    }

    private let dbPath: String
    private let isDefaultSharedDatabase: Bool
    private var db: OpaquePointer?
    private let liveL1 = L1MemoryTier()
    private let demoL1 = L1MemoryTier()
    private var pendingAccessTouches: [String: Int64] = [:]
    private var writesSincePrune = 0

    public init(databasePath: String? = nil) {
        if let databasePath {
            self.dbPath = databasePath
            self.isDefaultSharedDatabase = false
        } else {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.dbPath = caches.appendingPathComponent("pixap_translation.sqlite3").path
            self.isDefaultSharedDatabase = true
        }
    }

    private nonisolated var shouldBypassLiveDiskForDemoMode: Bool {
        isDefaultSharedDatabase && AppSettingsStore.isDemoModeEnabled()
    }

    private nonisolated var activeL1: L1MemoryTier {
        shouldBypassLiveDiskForDemoMode ? demoL1 : liveL1
    }

    /// Clears the DemoMode L1 cache when switching between Live and DemoMode; Live and DemoMode use
    /// physically separate `L1MemoryTier` instances so in-flight completions never cross-contaminate.
    public nonisolated func handleModeDidChange() {
        demoL1.clear()
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    private nonisolated static let hexChars: [UInt8] = Array("0123456789abcdef".utf8)

    /// Computes a deterministic cache key scoped by target language, prompt version, optional context,
    /// and engine `sourceTier` (`ai` / `apple_offline` / `demo_memory`) so offline or demo outputs
    /// never pollute custom AI's 30-day cache.
    public nonisolated static func cacheKey(
        text: String,
        targetLanguage: AppLanguagePolicy,
        contextFingerprint: String = "",
        sourceTier: TranslationSourceTier = .legacy
    ) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw: String
        if sourceTier == .legacy {
            raw = "\(normalized)|\(targetLanguage.code)|\(TranslationConfigSnapshot.promptVersion)|\(contextFingerprint)"
        } else {
            raw = "\(normalized)|\(targetLanguage.code)|\(TranslationConfigSnapshot.promptVersion)|\(contextFingerprint)|\(sourceTier.rawValue)"
        }
        let digest = SHA256.hash(data: Data(raw.utf8))
        var out: [UInt8] = []
        out.reserveCapacity(64)
        for byte in digest {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Zero-hop synchronous L1 cache lookup safe to call directly on MainActor before scheduling async work.
    public nonisolated func lookupMemorySync(key: String, now: TimeInterval = Date().timeIntervalSince1970) -> TranslationCacheHit {
        activeL1.get(key: key, now: now) ?? .miss
    }

    public func lookup(
        key: String,
        includeDisk: Bool = true,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> TranslationCacheHit {
        let isDemoBypass = shouldBypassLiveDiskForDemoMode
        let tier = (!includeDisk || isDemoBypass) ? demoL1 : liveL1
        // 1) Mode-isolated L1 memory check
        if let hit = tier.get(key: key, now: now) {
            return hit
        }
        guard includeDisk, !isDemoBypass else { return .miss }

        // 2) L2 SQLite check (read-only on hot path; access touches batched asynchronously)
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
                pendingAccessTouches[key] = Int64(now)
                if pendingAccessTouches.count >= 64 {
                    flushPendingAccessTouches()
                }
                liveL1.put(key: key, value: .positive(text), expiresAt: nil)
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
                        liveL1.put(key: key, value: .negative(reason: reason), expiresAt: expiresAt)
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

    /// Batched positive-cache lookup resolving L1 + L2 SQLite in O(keys / 400) SQL queries
    /// instead of 1 actor hop + 2 SQL queries per novel prose chunk.
    public func lookupPositiveBatch(
        keys: [String],
        includeDisk: Bool = true,
        now: TimeInterval = Date().timeIntervalSince1970
    ) -> [String: String] {
        guard !keys.isEmpty else { return [:] }
        var resolved: [String: String] = [:]
        resolved.reserveCapacity(keys.count)
        var missing: [String] = []

        let isDemoBypass = shouldBypassLiveDiskForDemoMode
        let tier = (!includeDisk || isDemoBypass) ? demoL1 : liveL1
        for key in keys {
            if let hit = tier.get(key: key, now: now) {
                if case let .positive(text) = hit {
                    resolved[key] = text
                }
            } else if includeDisk && !isDemoBypass {
                missing.append(key)
            }
        }
        guard includeDisk, !isDemoBypass, !missing.isEmpty else { return resolved }

        openDatabaseIfNeeded()
        guard let db else { return resolved }

        let chunkSize = 400
        var offset = 0
        let nowInt = Int64(now)
        while offset < missing.count {
            let end = min(missing.count, offset + chunkSize)
            let batch = Array(missing[offset..<end])
            offset = end

            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            let sql = "SELECT cache_key, translated_text FROM translations WHERE cache_key IN (\(placeholders));"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { continue }
            defer { sqlite3_finalize(stmt) }
            for (idx, key) in batch.enumerated() {
                bindText(stmt, index: Int32(idx + 1), value: key)
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let kPtr = sqlite3_column_text(stmt, 0),
                      let vPtr = sqlite3_column_text(stmt, 1) else { continue }
                let k = String(cString: kPtr)
                let v = String(cString: vPtr)
                resolved[k] = v
                pendingAccessTouches[k] = nowInt
                liveL1.put(key: k, value: .positive(v), expiresAt: nil)
            }
        }
        if pendingAccessTouches.count >= 64 {
            flushPendingAccessTouches()
        }
        return resolved
    }

    public func storePositive(
        key: String,
        translatedText: String,
        persistToDisk: Bool = true,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        let trimmed = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let isDemoBypass = shouldBypassLiveDiskForDemoMode
        // Reject cross-mode late completions: live tasks (`persistToDisk == true`) finishing after entering
        // DemoMode must not write into either tier, and demo tasks (`persistToDisk == false`) stay in `demoL1`.
        if persistToDisk && isDemoBypass { return }
        if !persistToDisk {
            demoL1.put(key: key, value: .positive(trimmed), expiresAt: nil)
            return
        }
        liveL1.put(key: key, value: .positive(trimmed), expiresAt: nil)

        openDatabaseIfNeeded()
        guard let db else { return }

        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return }
        let sql = """
        INSERT INTO translations (cache_key, translated_text, updated_at, last_accessed_at)
        VALUES (?, ?, ?, ?)
        ON CONFLICT(cache_key) DO UPDATE SET
            translated_text = excluded.translated_text,
            updated_at = excluded.updated_at,
            last_accessed_at = excluded.last_accessed_at;
        """
        var insertOK = false
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            let ts = Int64(now)
            bindText(stmt, index: 1, value: key)
            bindText(stmt, index: 2, value: trimmed)
            sqlite3_bind_int64(stmt, 3, ts)
            sqlite3_bind_int64(stmt, 4, ts)
            insertOK = (sqlite3_step(stmt) == SQLITE_DONE)
        }
        let deleteOK = insertOK ? deleteNegative(key: key) : false
        guard insertOK && deleteOK && sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            return
        }

        writesSincePrune += 1
        if writesSincePrune >= 200 {
            writesSincePrune = 0
            flushPendingAccessTouches()
            pruneDiskIfNeeded(now: now)
        }
    }

    public func storeNegative(
        key: String,
        reason: String,
        ttl: TimeInterval,
        persistToDisk: Bool = false,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        guard ttl > 0 else { return }
        let expiresAt = now + ttl
        let isDemoBypass = shouldBypassLiveDiskForDemoMode
        if isDemoBypass {
            demoL1.put(key: key, value: .negative(reason: reason), expiresAt: expiresAt)
            return
        }
        liveL1.put(key: key, value: .negative(reason: reason), expiresAt: expiresAt)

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

    public func entryCount() -> Int {
        guard !shouldBypassLiveDiskForDemoMode else { return demoL1.count }
        openDatabaseIfNeeded()
        guard let db else { return liveL1.count }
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

    public func clearAll() {
        if shouldBypassLiveDiskForDemoMode {
            demoL1.clear()
            return
        }
        liveL1.clear()
        demoL1.clear()
        pendingAccessTouches.removeAll()
        openDatabaseIfNeeded()
        guard let db else { return }
        sqlite3_exec(db, "DELETE FROM translations; DELETE FROM negative_cache; PRAGMA incremental_vacuum(256);", nil, nil, nil)
    }

    /// Invalidates all negative refusal cache entries (both L1 and SQLite) when sensitive-content
    /// routing policy or AI provider configuration changes, without discarding positive translations.
    public func clearNegativeEntries() {
        if shouldBypassLiveDiskForDemoMode {
            demoL1.clearNegative()
            return
        }
        liveL1.clearNegative()
        demoL1.clearNegative()
        openDatabaseIfNeeded()
        guard let db else { return }
        sqlite3_exec(db, "DELETE FROM negative_cache;", nil, nil, nil)
    }

    /// Persists buffered LRU access timestamps (called when the app enters the background).
    public func flushPendingAccessTouchesNow() {
        guard !pendingAccessTouches.isEmpty else { return }
        openDatabaseIfNeeded()
        flushPendingAccessTouches()
    }

    // MARK: - Private Helpers

    private func flushPendingAccessTouches() {
        guard let db, !pendingAccessTouches.isEmpty else { return }
        guard sqlite3_exec(db, "BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK else { return }
        let batch = pendingAccessTouches
        pendingAccessTouches.removeAll()
        let sql = "UPDATE translations SET last_accessed_at = ? WHERE cache_key = ?;"
        var allOK = true
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            for (k, ts) in batch {
                sqlite3_reset(stmt)
                sqlite3_clear_bindings(stmt)
                sqlite3_bind_int64(stmt, 1, ts)
                bindText(stmt, index: 2, value: k)
                if sqlite3_step(stmt) != SQLITE_DONE {
                    allOK = false
                    break
                }
            }
        } else {
            allOK = false
        }
        guard allOK && sqlite3_exec(db, "COMMIT;", nil, nil, nil) == SQLITE_OK else {
            sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
            for (k, ts) in batch where pendingAccessTouches[k] == nil {
                pendingAccessTouches[k] = ts
            }
            return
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
        sqlite3_busy_timeout(handle, 3000)
        db = handle
        // Enable incremental auto_vacuum before schema creation so newly created DBs reclaim freed pages
        // smoothly via periodic `PRAGMA incremental_vacuum(64)`. Upgrade legacy DBs (auto_vacuum == 0) once.
        let currentAutoVacuum = querySingleInt64(handle, sql: "PRAGMA auto_vacuum;")
        let schema = """
        PRAGMA auto_vacuum = INCREMENTAL;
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
        if currentAutoVacuum == 0 {
            // Existing legacy DB had `auto_vacuum = NONE`; one-time VACUUM commits `auto_vacuum = INCREMENTAL`.
            let afterAutoVacuum = querySingleInt64(handle, sql: "PRAGMA auto_vacuum;")
            if afterAutoVacuum != 2 {
                sqlite3_exec(handle, "PRAGMA auto_vacuum = INCREMENTAL; VACUUM;", nil, nil, nil)
            }
        }
    }

    private func querySingleInt64(_ handle: OpaquePointer, sql: String) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    @discardableResult
    private func deleteNegative(key: String) -> Bool {
        guard let db else { return false }
        let sql = "DELETE FROM negative_cache WHERE cache_key = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: key)
        return sqlite3_step(stmt) == SQLITE_DONE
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
        PRAGMA incremental_vacuum(64);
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
