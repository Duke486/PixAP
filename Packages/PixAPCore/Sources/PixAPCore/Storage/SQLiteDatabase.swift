import Foundation
import SQLite3

private var sqliteTransient: sqlite3_destructor_type {
    unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}

public enum SQLiteError: Error, LocalizedError, Sendable {
    case openFailed(path: String, message: String)
    case executeFailed(sql: String, message: String)
    case prepareFailed(sql: String, message: String)
    case stepFailed(sql: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let path, let message):
            return "SQLite open failed (\(path)): \(message)"
        case .executeFailed(let sql, let message):
            return "SQLite execute failed (\(sql)): \(message)"
        case .prepareFailed(let sql, let message):
            return "SQLite prepare failed (\(sql)): \(message)"
        case .stepFailed(let sql, let message):
            return "SQLite step failed (\(sql)): \(message)"
        }
    }
}

public enum SQLiteValue: Sendable, Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public static func int(_ value: Int) -> SQLiteValue { .int(Int64(value)) }
    public static func bool(_ value: Bool) -> SQLiteValue { .int(value ? 1 : 0) }
    public static func optionalText(_ value: String?) -> SQLiteValue {
        if let value { return .text(value) }
        return .null
    }
    public static func optionalInt(_ value: Int?) -> SQLiteValue {
        if let value { return .int(Int64(value)) }
        return .null
    }
    public static func optionalBlob(_ value: Data?) -> SQLiteValue {
        if let value { return .blob(value) }
        return .null
    }
}

public struct SQLiteRow: Sendable {
    private let values: [String: SQLiteValue]

    init(values: [String: SQLiteValue]) {
        self.values = values
    }

    public func int(_ column: String) -> Int? {
        guard let v = values[column] else { return nil }
        switch v {
        case .int(let n): return Int(n)
        case .double(let d): return Int(d)
        case .text(let s): return Int(s)
        default: return nil
        }
    }

    public func int64(_ column: String) -> Int64? {
        guard let v = values[column] else { return nil }
        switch v {
        case .int(let n): return n
        case .double(let d): return Int64(d)
        case .text(let s): return Int64(s)
        default: return nil
        }
    }

    public func double(_ column: String) -> Double? {
        guard let v = values[column] else { return nil }
        switch v {
        case .double(let d): return d
        case .int(let n): return Double(n)
        case .text(let s): return Double(s)
        default: return nil
        }
    }

    public func string(_ column: String) -> String? {
        guard let v = values[column] else { return nil }
        switch v {
        case .text(let s): return s
        case .int(let n): return String(n)
        case .double(let d): return String(d)
        default: return nil
        }
    }

    public func blob(_ column: String) -> Data? {
        guard case .blob(let data) = values[column] else { return nil }
        return data
    }

    public func bool(_ column: String) -> Bool {
        (int64(column) ?? 0) != 0
    }
}

/// Journal & durability policy selected per database criticality.
public enum SQLiteJournalPolicy: Sendable, Equatable {
    /// Classic rollback journal (`DELETE`) + `synchronous = FULL`.
    /// Single-file simplicity (no `-wal`/`-shm` sidecars) and maximum durability for critical
    /// small stores (`AccountStore`) and read-only cross-process Widget databases (`GlanceIllustStore`).
    case rollbackFull
    /// Write-Ahead Logging (`WAL`) + `synchronous = FULL`.
    /// Concurrent reader/writer throughput with full crash durability for persistent user data.
    case walFull
    /// Write-Ahead Logging (`WAL`) + `synchronous = NORMAL`.
    /// Maximum write throughput reserved strictly for regenerable caches.
    case walNormal
}

/// Thread-safe, zero-dependency `libsqlite3` connection compatible with legacy `sqflite` databases.
public final class SQLiteConnection: @unchecked Sendable {
    public let path: String
    public private(set) var activeJournalMode: String = "delete"
    private let lock = NSRecursiveLock()
    private var handle: OpaquePointer?
    private var transactionDepth: Int = 0
    private var stmtCache: [String: OpaquePointer] = [:]
    private var stmtCacheOrder: [String] = []
    private static let maxCachedStatements = 64

    public init(
        path: String,
        readOnly: Bool = false,
        journalPolicy: SQLiteJournalPolicy = .walFull,
        busyTimeoutMs: Int32? = nil
    ) throws {
        self.path = path
        if !readOnly {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        var db: OpaquePointer?
        let flags = readOnly
            ? (SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX)
            : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX)
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let opened = db else {
            let msg = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "rc=\(rc)"
            if let db { sqlite3_close(db) }
            throw SQLiteError.openFailed(path: path, message: msg)
        }
        self.handle = opened
        let timeout = busyTimeoutMs ?? (readOnly ? 1000 : 5000)
        sqlite3_busy_timeout(opened, timeout)
        if !readOnly {
            switch journalPolicy {
            case .rollbackFull:
                self.activeJournalMode = Self.queryScalarText(db: opened, sql: "PRAGMA journal_mode = DELETE;") ?? "delete"
                _ = sqlite3_exec(opened, "PRAGMA synchronous = FULL;", nil, nil, nil)
            case .walFull:
                let mode = Self.queryScalarText(db: opened, sql: "PRAGMA journal_mode = WAL;") ?? "delete"
                self.activeJournalMode = mode
                _ = sqlite3_exec(opened, "PRAGMA synchronous = FULL;", nil, nil, nil)
            case .walNormal:
                let mode = Self.queryScalarText(db: opened, sql: "PRAGMA journal_mode = WAL;") ?? "delete"
                self.activeJournalMode = mode
                if mode.lowercased() == "wal" {
                    _ = sqlite3_exec(opened, "PRAGMA synchronous = NORMAL;", nil, nil, nil)
                } else {
                    _ = sqlite3_exec(opened, "PRAGMA synchronous = FULL;", nil, nil, nil)
                }
            }
            _ = sqlite3_exec(opened, "PRAGMA temp_store = MEMORY;", nil, nil, nil)
        } else {
            self.activeJournalMode = Self.queryScalarText(db: opened, sql: "PRAGMA journal_mode;") ?? "delete"
        }
    }

    /// Backwards-compatible convenience initializer mapping `enableWAL` to `.walFull` / `.rollbackFull`.
    public convenience init(
        path: String,
        readOnly: Bool = false,
        enableWAL: Bool,
        busyTimeoutMs: Int32? = nil
    ) throws {
        try self.init(
            path: path,
            readOnly: readOnly,
            journalPolicy: enableWAL ? .walFull : .rollbackFull,
            busyTimeoutMs: busyTimeoutMs
        )
    }

    private static func queryScalarText(db: OpaquePointer, sql: String) -> String? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            return nil
        }
        defer { sqlite3_finalize(prepared) }
        guard sqlite3_step(prepared) == SQLITE_ROW, let cStr = sqlite3_column_text(prepared, 0) else {
            return nil
        }
        return String(cString: cStr)
    }

    deinit {
        close()
    }

    public func close() {
        lock.withLock {
            clearStatementCacheLocked()
            if let handle {
                sqlite3_close_v2(handle)
                self.handle = nil
            }
        }
    }

    private func clearStatementCacheLocked() {
        for stmt in stmtCache.values {
            sqlite3_finalize(stmt)
        }
        stmtCache.removeAll(keepingCapacity: false)
        stmtCacheOrder.removeAll(keepingCapacity: false)
    }

    private func isCacheableSQL(_ sql: String) -> Bool {
        // Cache standard DML/SELECT statements; exclude DDL/PRAGMA/transaction control so schema changes never hold stale plans.
        let trimmed = sql.drop(while: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" })
        guard trimmed.count >= 6 else { return false }
        let prefix = trimmed.prefix(6).uppercased()
        return prefix == "SELECT" || prefix == "INSERT" || prefix == "UPDATE" || prefix == "DELETE"
    }

    private func checkoutStatementLocked(sql: String, db: OpaquePointer) throws -> (stmt: OpaquePointer, cached: Bool) {
        if let existing = stmtCache[sql] {
            if let idx = stmtCacheOrder.firstIndex(of: sql) {
                stmtCacheOrder.remove(at: idx)
                stmtCacheOrder.append(sql)
            }
            sqlite3_reset(existing)
            sqlite3_clear_bindings(existing)
            return (existing, true)
        }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let prepared = stmt else {
            throw SQLiteError.prepareFailed(sql: sql, message: lastErrorMessage(db))
        }
        if isCacheableSQL(sql) {
            if stmtCache.count >= Self.maxCachedStatements, let evictedKey = stmtCacheOrder.first {
                stmtCacheOrder.removeFirst()
                if let evictedStmt = stmtCache.removeValue(forKey: evictedKey) {
                    sqlite3_finalize(evictedStmt)
                }
            }
            stmtCache[sql] = prepared
            stmtCacheOrder.append(sql)
            return (prepared, true)
        }
        return (prepared, false)
    }

    private func checkinStatementLocked(_ stmt: OpaquePointer, cached: Bool) {
        if cached {
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        } else {
            sqlite3_finalize(stmt)
        }
    }

    public func withLock<T>(_ body: (SQLiteConnection) throws -> T) rethrows -> T {
        try lock.withLock {
            try body(self)
        }
    }

    public func userVersion() throws -> Int {
        let rows = try query("PRAGMA user_version;")
        return rows.first?.int("user_version") ?? 0
    }

    public func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version);")
    }

    public func hasColumn(table: String, column: String) throws -> Bool {
        let rows = try query("PRAGMA table_info(\(table));")
        return rows.contains { ($0.string("name") ?? "").caseInsensitiveCompare(column) == .orderedSame }
    }

    public func migrate(
        to targetVersion: Int,
        onCreate: (SQLiteConnection) throws -> Void,
        onUpgrade: (SQLiteConnection, Int, Int) throws -> Void = { _, _, _ in }
    ) throws {
        try withLock { conn in
            let current = try conn.userVersion()
            if current == 0 {
                try conn.transaction {
                    try onCreate(conn)
                    try onUpgrade(conn, 0, targetVersion)
                    try conn.setUserVersion(targetVersion)
                }
                conn.clearStatementCacheLocked()
            } else if current < targetVersion {
                try conn.transaction {
                    try onUpgrade(conn, current, targetVersion)
                    try conn.setUserVersion(targetVersion)
                }
                conn.clearStatementCacheLocked()
            }
        }
    }

    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try lock.withLock {
            let depth = transactionDepth
            let savepointName = "sp_\(depth)"
            if depth == 0 {
                try execute("BEGIN IMMEDIATE TRANSACTION;")
            } else {
                try execute("SAVEPOINT \(savepointName);")
            }
            transactionDepth = depth + 1
            defer { transactionDepth = depth }
            do {
                let result = try body()
                if depth == 0 {
                    try execute("COMMIT;")
                } else {
                    try execute("RELEASE SAVEPOINT \(savepointName);")
                }
                return result
            } catch {
                if depth == 0 {
                    _ = try? execute("ROLLBACK;")
                } else {
                    _ = try? execute("ROLLBACK TO SAVEPOINT \(savepointName);")
                    _ = try? execute("RELEASE SAVEPOINT \(savepointName);")
                }
                throw error
            }
        }
    }

    @discardableResult
    public func execute(_ sql: String, params: [SQLiteValue] = []) throws -> Int64 {
        try lock.withLock {
            guard let db = handle else {
                throw SQLiteError.executeFailed(sql: sql, message: "Database is closed")
            }
            let (stmt, cached) = try checkoutStatementLocked(sql: sql, db: db)
            defer { checkinStatementLocked(stmt, cached: cached) }
            try bind(params: params, to: stmt, sql: sql, db: db)
            let rc = sqlite3_step(stmt)
            guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
                throw SQLiteError.stepFailed(sql: sql, message: lastErrorMessage(db))
            }
            return sqlite3_last_insert_rowid(db)
        }
    }

    public func query(_ sql: String, params: [SQLiteValue] = []) throws -> [SQLiteRow] {
        try lock.withLock {
            guard let db = handle else {
                throw SQLiteError.prepareFailed(sql: sql, message: "Database is closed")
            }
            let (stmt, cached) = try checkoutStatementLocked(sql: sql, db: db)
            defer { checkinStatementLocked(stmt, cached: cached) }
            try bind(params: params, to: stmt, sql: sql, db: db)

            var rows: [SQLiteRow] = []
            var colCount = 0
            var colNames: [String?] = []
            var columnsResolved = false
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    if !columnsResolved {
                        // Resolve column metadata lazily after the first `sqlite3_step` succeeds:
                        // skips allocations on 0-row queries and stays exact if SQLite auto-reprepared
                        // a cached statement following an external schema change.
                        colCount = Int(sqlite3_column_count(stmt))
                        colNames.reserveCapacity(colCount)
                        for idx in 0..<colCount {
                            if let namePtr = sqlite3_column_name(stmt, Int32(idx)) {
                                colNames.append(String(cString: namePtr))
                            } else {
                                colNames.append(nil)
                            }
                        }
                        columnsResolved = true
                    }
                    var dict: [String: SQLiteValue] = [:]
                    dict.reserveCapacity(colCount)
                    for idx in 0..<colCount {
                        guard let name = colNames[idx] else { continue }
                        let i = Int32(idx)
                        let colType = sqlite3_column_type(stmt, i)
                        switch colType {
                        case SQLITE_INTEGER:
                            dict[name] = .int(sqlite3_column_int64(stmt, i))
                        case SQLITE_FLOAT:
                            dict[name] = .double(sqlite3_column_double(stmt, i))
                        case SQLITE_TEXT:
                            if let ptr = sqlite3_column_text(stmt, i) {
                                let len = Int(sqlite3_column_bytes(stmt, i))
                                if len > 0 {
                                    let buf = UnsafeBufferPointer(start: ptr, count: len)
                                    dict[name] = .text(String(decoding: buf, as: UTF8.self))
                                } else {
                                    dict[name] = .text("")
                                }
                            } else {
                                dict[name] = .text("")
                            }
                        case SQLITE_BLOB:
                            let len = Int(sqlite3_column_bytes(stmt, i))
                            if let ptr = sqlite3_column_blob(stmt, i), len > 0 {
                                dict[name] = .blob(Data(bytes: ptr, count: len))
                            } else {
                                dict[name] = .blob(Data())
                            }
                        default:
                            dict[name] = .null
                        }
                    }
                    rows.append(SQLiteRow(values: dict))
                } else if rc == SQLITE_DONE {
                    break
                } else {
                    throw SQLiteError.stepFailed(sql: sql, message: lastErrorMessage(db))
                }
            }
            return rows
        }
    }

    private func bind(params: [SQLiteValue], to stmt: OpaquePointer, sql: String, db: OpaquePointer) throws {
        for (idx, param) in params.enumerated() {
            let pos = Int32(idx + 1)
            let rc: Int32
            switch param {
            case .null:
                rc = sqlite3_bind_null(stmt, pos)
            case .int(let n):
                rc = sqlite3_bind_int64(stmt, pos, n)
            case .double(let d):
                rc = sqlite3_bind_double(stmt, pos, d)
            case .text(let s):
                if s.isEmpty {
                    rc = sqlite3_bind_text(stmt, pos, "", 0, sqliteTransient)
                } else {
                    var copy = s
                    rc = copy.withUTF8 { utf8 in
                        utf8.withMemoryRebound(to: CChar.self) { chars in
                            sqlite3_bind_text(
                                stmt,
                                pos,
                                chars.baseAddress,
                                Int32(chars.count),
                                sqliteTransient
                            )
                        }
                    }
                }
            case .blob(let data):
                if data.isEmpty {
                    rc = sqlite3_bind_blob(stmt, pos, "", 0, sqliteTransient)
                } else {
                    rc = data.withUnsafeBytes { raw in
                        sqlite3_bind_blob(stmt, pos, raw.baseAddress, Int32(data.count), sqliteTransient)
                    }
                }
            }
            guard rc == SQLITE_OK else {
                throw SQLiteError.executeFailed(sql: sql, message: lastErrorMessage(db))
            }
        }
    }

    private func lastErrorMessage(_ db: OpaquePointer) -> String {
        sqlite3_errmsg(db).map { String(cString: $0) } ?? "unknown sqlite error"
    }
}
