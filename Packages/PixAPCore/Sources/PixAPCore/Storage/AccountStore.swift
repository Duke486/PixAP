import Foundation

/// 1:1 schema-compatible record for `account.db` (`table: account`).
public struct AccountRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: Int?
    public var accessToken: String
    public var refreshToken: String
    public var deviceToken: String
    public var userId: String
    public var userImage: String
    public var name: String
    public var password: String
    public var account: String
    public var mailAddress: String
    public var isPremium: Int
    public var xRestrict: Int
    public var isMailAuthorized: Int

    public var isPremiumBool: Bool { isPremium != 0 }
    public var isMailAuthorizedBool: Bool { isMailAuthorized != 0 }
    public var userIdInt: Int? { Int(userId) }

    public init(
        id: Int? = nil,
        accessToken: String,
        refreshToken: String,
        deviceToken: String = "",
        userId: String,
        userImage: String,
        name: String,
        password: String = "no more",
        account: String,
        mailAddress: String,
        isPremium: Int,
        xRestrict: Int,
        isMailAuthorized: Int
    ) {
        self.id = id
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.deviceToken = deviceToken
        self.userId = userId
        self.userImage = userImage
        self.name = name
        self.password = password
        self.account = account
        self.mailAddress = mailAddress
        self.isPremium = isPremium
        self.xRestrict = xRestrict
        self.isMailAuthorized = isMailAuthorized
    }
}

/// Manages `<Documents>/account.db` (or `<Documents>/demo/account.db`).
///
/// Safety guarantee: before performing any write in live mode, automatically creates a one-time
/// backup `account.db.pre_p3.bak` if an existing `account.db` is found and no backup exists yet.
public final class AccountStore: @unchecked Sendable {
    public static let filename = "account.db"
    public static let backupFilename = "account.db.pre_p3.bak"
    private static let table = "account"

    public let path: String
    public let backupPath: String
    private let isDemo: Bool
    private let lock = NSRecursiveLock()
    private var connection: SQLiteConnection?
    private var didCheckBackup = false

    public init(locations: StorageLocations) {
        self.path = locations.databasePath(named: Self.filename)
        self.backupPath = locations.databaseDirectory.appendingPathComponent(Self.backupFilename).path
        self.isDemo = locations.demoMode
    }

    @discardableResult
    public func ensurePreMigrationBackupIfNeeded() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !didCheckBackup else { return false }
        didCheckBackup = true
        guard !isDemo else { return false }
        let fm = FileManager.default
        guard fm.fileExists(atPath: path), !fm.fileExists(atPath: backupPath) else {
            return false
        }
        do {
            try fm.copyItem(atPath: path, toPath: backupPath)
            for suffix in ["-wal", "-shm"] {
                let sidecar = path + suffix
                let dstSidecar = backupPath + suffix
                if fm.fileExists(atPath: sidecar), !fm.fileExists(atPath: dstSidecar) {
                    try? fm.copyItem(atPath: sidecar, toPath: dstSidecar)
                }
            }
            return true
        } catch {
            return false
        }
    }

    private func db(forWrite: Bool = false) throws -> SQLiteConnection {
        lock.lock()
        defer { lock.unlock() }
        if forWrite {
            ensurePreMigrationBackupIfNeeded()
        }
        if let connection {
            return connection
        }
        if !isDemo {
            ensurePreMigrationBackupIfNeeded()
        }
        let conn = try SQLiteConnection(path: path)
        try conn.migrate(to: 1) { db in
            try db.execute("""
            CREATE TABLE IF NOT EXISTS \(Self.table) (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                access_token TEXT NOT NULL,
                refresh_token TEXT NOT NULL,
                device_token TEXT NOT NULL,
                user_id TEXT NOT NULL,
                user_image TEXT NOT NULL,
                name TEXT NOT NULL,
                password TEXT NOT NULL,
                account TEXT NOT NULL,
                mail_address TEXT NOT NULL,
                is_premium INTEGER NOT NULL,
                x_restrict INTEGER NOT NULL,
                is_mail_authorized INTEGER NOT NULL
            );
            """)
        }
        self.connection = conn
        return conn
    }

    public func allAccounts() throws -> [AccountRecord] {
        let rows = try db().query("SELECT * FROM \(Self.table) ORDER BY id ASC;")
        return rows.map(Self.decodeRow)
    }

    public func account(id: Int) throws -> AccountRecord? {
        let rows = try db().query("SELECT * FROM \(Self.table) WHERE id = ? LIMIT 1;", params: [.int(id)])
        return rows.first.map(Self.decodeRow)
    }

    public func account(userId: String) throws -> AccountRecord? {
        let rows = try db().query("SELECT * FROM \(Self.table) WHERE user_id = ? LIMIT 1;", params: [.text(userId)])
        return rows.first.map(Self.decodeRow)
    }

    @discardableResult
    public func insert(_ record: AccountRecord) throws -> AccountRecord {
        let conn = try db(forWrite: true)
        var saved = record
        if let existingId = record.id {
            try conn.execute("""
            INSERT OR REPLACE INTO \(Self.table)
            (id, access_token, refresh_token, device_token, user_id, user_image, name, password, account, mail_address, is_premium, x_restrict, is_mail_authorized)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(existingId),
                .text(record.accessToken),
                .text(record.refreshToken),
                .text(record.deviceToken),
                .text(record.userId),
                .text(record.userImage),
                .text(record.name),
                .text(record.password),
                .text(record.account),
                .text(record.mailAddress),
                .int(record.isPremium),
                .int(record.xRestrict),
                .int(record.isMailAuthorized),
            ])
        } else {
            let rowId = try conn.execute("""
            INSERT OR REPLACE INTO \(Self.table)
            (access_token, refresh_token, device_token, user_id, user_image, name, password, account, mail_address, is_premium, x_restrict, is_mail_authorized)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .text(record.accessToken),
                .text(record.refreshToken),
                .text(record.deviceToken),
                .text(record.userId),
                .text(record.userImage),
                .text(record.name),
                .text(record.password),
                .text(record.account),
                .text(record.mailAddress),
                .int(record.isPremium),
                .int(record.xRestrict),
                .int(record.isMailAuthorized),
            ])
            saved.id = Int(rowId)
        }
        return saved
    }

    /// Upserts by `user_id` without creating duplicate account rows for the same Pixiv user.
    @discardableResult
    public func upsertByUserId(_ record: AccountRecord) throws -> AccountRecord {
        let conn = try db(forWrite: true)
        return try conn.transaction {
            if let existing = try account(userId: record.userId), let existingId = existing.id {
                var updated = record
                updated.id = existingId
                try update(updated)
                return updated
            }
            return try insert(record)
        }
    }

    public func update(_ record: AccountRecord) throws {
        guard let id = record.id else {
            _ = try insert(record)
            return
        }
        try db(forWrite: true).execute("""
        UPDATE \(Self.table)
        SET access_token = ?, refresh_token = ?, device_token = ?, user_id = ?, user_image = ?,
            name = ?, password = ?, account = ?, mail_address = ?,
            is_premium = ?, x_restrict = ?, is_mail_authorized = ?
        WHERE id = ?;
        """, params: [
            .text(record.accessToken),
            .text(record.refreshToken),
            .text(record.deviceToken),
            .text(record.userId),
            .text(record.userImage),
            .text(record.name),
            .text(record.password),
            .text(record.account),
            .text(record.mailAddress),
            .int(record.isPremium),
            .int(record.xRestrict),
            .int(record.isMailAuthorized),
            .int(id),
        ])
    }

    public func delete(id: Int) throws {
        try db(forWrite: true).execute("DELETE FROM \(Self.table) WHERE id = ?;", params: [.int(id)])
    }

    public func deleteByUserId(_ userId: String) throws {
        try db(forWrite: true).execute("DELETE FROM \(Self.table) WHERE user_id = ?;", params: [.text(userId)])
    }

    public func deleteAll() throws {
        try db(forWrite: true).execute("DELETE FROM \(Self.table);")
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        connection?.close()
        connection = nil
    }

    private static func decodeRow(_ row: SQLiteRow) -> AccountRecord {
        AccountRecord(
            id: row.int("id"),
            accessToken: row.string("access_token") ?? "",
            refreshToken: row.string("refresh_token") ?? "",
            deviceToken: row.string("device_token") ?? "",
            userId: row.string("user_id") ?? "",
            userImage: row.string("user_image") ?? "",
            name: row.string("name") ?? "",
            password: row.string("password") ?? "",
            account: row.string("account") ?? "",
            mailAddress: row.string("mail_address") ?? "",
            isPremium: row.int("is_premium") ?? 0,
            xRestrict: row.int("x_restrict") ?? 0,
            isMailAuthorized: row.int("is_mail_authorized") ?? 0
        )
    }
}
