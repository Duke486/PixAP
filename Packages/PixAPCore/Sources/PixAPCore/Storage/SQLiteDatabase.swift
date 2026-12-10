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

/// Thread-safe, zero-dependency `libsqlite3` connection compatible with legacy `sqflite` databases.
public final class SQLiteConnection: @unchecked Sendable {
    public let path: String
    private let lock = NSRecursiveLock()
    private var handle: OpaquePointer?
    private var transactionDepth: Int = 0

    public init(path: String, readOnly: Bool = false) throws {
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
        sqlite3_busy_timeout(opened, 5000)
    }

    deinit {
        close()
    }

    public func close() {
        lock.withLock {
            if let handle {
                sqlite3_close_v2(handle)
                self.handle = nil
            }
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
            } else if current < targetVersion {
                try conn.transaction {
                    try onUpgrade(conn, current, targetVersion)
                    try conn.setUserVersion(targetVersion)
                }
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
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw SQLiteError.prepareFailed(sql: sql, message: lastErrorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }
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
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                throw SQLiteError.prepareFailed(sql: sql, message: lastErrorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }
            try bind(params: params, to: stmt, sql: sql, db: db)

            var rows: [SQLiteRow] = []
            let colCount = Int(sqlite3_column_count(stmt))
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW {
                    var dict: [String: SQLiteValue] = [:]
                    dict.reserveCapacity(colCount)
                    for idx in 0..<colCount {
                        let i = Int32(idx)
                        guard let namePtr = sqlite3_column_name(stmt, i) else { continue }
                        let name = String(cString: namePtr)
                        let colType = sqlite3_column_type(stmt, i)
                        switch colType {
                        case SQLITE_INTEGER:
                            dict[name] = .int(sqlite3_column_int64(stmt, i))
                        case SQLITE_FLOAT:
                            dict[name] = .double(sqlite3_column_double(stmt, i))
                        case SQLITE_TEXT:
                            if let ptr = sqlite3_column_text(stmt, i) {
                                let len = Int(sqlite3_column_bytes(stmt, i))
                                let data = Data(bytes: ptr, count: len)
                                dict[name] = .text(String(decoding: data, as: UTF8.self))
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
                let utf8 = Data(s.utf8)
                if utf8.isEmpty {
                    rc = sqlite3_bind_text(stmt, pos, "", 0, sqliteTransient)
                } else {
                    rc = utf8.withUnsafeBytes { raw in
                        sqlite3_bind_text(
                            stmt,
                            pos,
                            raw.baseAddress?.assumingMemoryBound(to: CChar.self),
                            Int32(utf8.count),
                            sqliteTransient
                        )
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
