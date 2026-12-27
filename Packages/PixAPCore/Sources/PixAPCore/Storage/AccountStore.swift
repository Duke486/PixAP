import Foundation
import os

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

public enum AccountStoreError: Error, LocalizedError, Sendable {
    case credentialVaultSaveFailed(userId: String)
    case credentialVaultReadFailed(userId: String, status: Int32)

    public var errorDescription: String? {
        switch self {
        case .credentialVaultSaveFailed(let userId):
            return "Failed to persist credentials securely in Keychain for user \(userId)"
        case .credentialVaultReadFailed(let userId, let status):
            return "Failed to read credentials from Keychain for user \(userId) (status=\(status))"
        }
    }
}

/// Manages `<Documents>/account.db` (or `<Documents>/demo/account.db`).
///
/// Safety guarantee: before performing any write in live mode, automatically creates a one-time
/// backup `account.db.pre_p3.bak` (excluded from iCloud/iTunes backup) if an existing `account.db`
/// is found and no backup exists yet, and safely purges the backup once all live rows are verified
/// migrated into the Apple Keychain.
public final class AccountStore: @unchecked Sendable {
    public static let filename = "account.db"
    public static let backupFilename = "account.db.pre_p3.bak"
    public static let keychainSentinel = "__keychain__"
    private static let table = "account"

    private static let testVaultsByPath = OSAllocatedUnfairLock<[String: InMemoryAccountCredentialVault]>(initialState: [:])

    private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private static func testVault(forPath path: String) -> InMemoryAccountCredentialVault {
        testVaultsByPath.withLock { map in
            if let existing = map[path] {
                return existing
            }
            let created = InMemoryAccountCredentialVault()
            map[path] = created
            return created
        }
    }

    public let path: String
    public let backupPath: String
    public let glanceDatabasePath: String?
    private let isDemo: Bool
    private let credentialVault: (any AccountCredentialVault)?
    private let shouldPurgeBackupAfterMigration: Bool
    private let lock = NSLock()
    private var connection: SQLiteConnection?
    private var didCheckBackup = false

    public init(
        locations: StorageLocations,
        credentialVault: (any AccountCredentialVault)? = nil,
        purgeBackupAfterKeychainMigration: Bool? = nil
    ) {
        let resolvedPath = locations.databasePath(named: Self.filename)
        self.path = resolvedPath
        self.backupPath = locations.databaseDirectory.appendingPathComponent(Self.backupFilename).path
        self.glanceDatabasePath = locations.demoMode ? nil : locations.glanceDatabasePath
        self.isDemo = locations.demoMode
        if locations.demoMode {
            self.credentialVault = nil
            self.shouldPurgeBackupAfterMigration = false
        } else if let injectedVault = credentialVault {
            self.credentialVault = injectedVault
            // Default to retaining `.bak` for caller-injected vaults (e.g. legacy migration unit tests)
            // unless the caller explicitly requests post-migration purge.
            self.shouldPurgeBackupAfterMigration = purgeBackupAfterKeychainMigration ?? false
        } else {
            self.credentialVault = Self.isRunningUnderXCTest
                ? Self.testVault(forPath: resolvedPath)
                : KeychainAccountCredentialVault()
            self.shouldPurgeBackupAfterMigration = purgeBackupAfterKeychainMigration ?? true
        }
    }

    @discardableResult
    public func ensurePreMigrationBackupIfNeeded() -> Bool {
        lock.withLock { ensurePreMigrationBackupLocked() }
    }

    private static func excludeFromBackup(atPath filePath: String) {
        guard FileManager.default.fileExists(atPath: filePath) else { return }
        var url = URL(fileURLWithPath: filePath)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func ensurePreMigrationBackupLocked() -> Bool {
        guard !didCheckBackup else { return false }
        didCheckBackup = true
        guard !isDemo else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: backupPath) {
            // Ensure any pre-existing backup from earlier app versions is excluded from cloud/iTunes backup.
            Self.excludeFromBackup(atPath: backupPath)
            for suffix in ["-wal", "-shm"] {
                Self.excludeFromBackup(atPath: backupPath + suffix)
            }
            return false
        }
        guard fm.fileExists(atPath: path) else {
            return false
        }
        do {
            try fm.copyItem(atPath: path, toPath: backupPath)
            Self.excludeFromBackup(atPath: backupPath)
            for suffix in ["-wal", "-shm"] {
                let sidecar = path + suffix
                let dstSidecar = backupPath + suffix
                if fm.fileExists(atPath: sidecar), !fm.fileExists(atPath: dstSidecar) {
                    try? fm.copyItem(atPath: sidecar, toPath: dstSidecar)
                    Self.excludeFromBackup(atPath: dstSidecar)
                }
            }
            return true
        } catch {
            return false
        }
    }

    /// Securely deletes `account.db.pre_p3.bak` (and any `-wal`/`-shm` sidecars) once every live account
    /// row has been verified redacted in SQLite and safely readable from the credential vault.
    @discardableResult
    public func purgePreMigrationBackupIfMigrated() -> Bool {
        lock.withLock {
            guard !isDemo, credentialVault != nil else { return false }
            guard let conn = try? dbLocked() else { return false }
            return purgePreMigrationBackupIfMigrated(on: conn)
        }
    }

    @discardableResult
    private func purgePreMigrationBackupIfMigrated(on conn: SQLiteConnection) -> Bool {
        guard !isDemo, let vault = credentialVault else { return false }
        let fm = FileManager.default
        let backupCandidates = [backupPath, backupPath + "-wal", backupPath + "-shm"]
        guard backupCandidates.contains(where: { fm.fileExists(atPath: $0) }) else {
            return false
        }
        guard let rows = try? conn.query("SELECT user_id, access_token, refresh_token FROM \(Self.table);") else {
            return false
        }
        for row in rows {
            let userId = row.string("user_id") ?? ""
            guard !userId.isEmpty else { continue }
            let access = row.string("access_token") ?? ""
            let refresh = row.string("refresh_token") ?? ""
            let accessSafe = access.isEmpty || access == Self.keychainSentinel
            let refreshSafe = refresh.isEmpty || refresh == Self.keychainSentinel
            guard accessSafe && refreshSafe else {
                // Plaintext token still exists in SQLite -> keep backup excluded from iCloud until migrated.
                return false
            }
            if access == Self.keychainSentinel || refresh == Self.keychainSentinel {
                guard vault.load(userId: userId) != nil else {
                    // Vault does not yet hold credentials for this redacted row -> do not delete backup.
                    return false
                }
            }
        }
        var removedAny = false
        for candidate in backupCandidates where fm.fileExists(atPath: candidate) {
            if (try? fm.removeItem(atPath: candidate)) != nil {
                removedAny = true
            }
        }
        return removedAny
    }

    private func dbLocked(forWrite: Bool = false) throws -> SQLiteConnection {
        if forWrite {
            _ = ensurePreMigrationBackupLocked()
        }
        if let existing = connection {
            return existing
        }
        if !isDemo {
            _ = ensurePreMigrationBackupLocked()
        }
        // Critical account store keeps classic rollback journal + FULL durability so single-file
        // pre-migration backups and crash recovery never depend on `-wal`/`-shm` sidecars.
        let conn = try SQLiteConnection(path: path, journalPolicy: .rollbackFull)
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
        connection = conn
        return conn
    }

    public func allAccounts() throws -> [AccountRecord] {
        try lock.withLock {
            let conn = try dbLocked()
            let rows = try conn.query("SELECT * FROM \(Self.table) ORDER BY id ASC;")
            let accounts = try rows.map { try decodeAndMigrateRow($0, on: conn) }
            if shouldPurgeBackupAfterMigration {
                _ = purgePreMigrationBackupIfMigrated(on: conn)
            }
            return accounts
        }
    }

    public func account(id: Int) throws -> AccountRecord? {
        try lock.withLock {
            let conn = try dbLocked()
            let rows = try conn.query("SELECT * FROM \(Self.table) WHERE id = ? LIMIT 1;", params: [.int(id)])
            return try rows.first.map { try decodeAndMigrateRow($0, on: conn) }
        }
    }

    public func account(userId: String) throws -> AccountRecord? {
        try lock.withLock {
            let conn = try dbLocked()
            let rows = try conn.query("SELECT * FROM \(Self.table) WHERE user_id = ? LIMIT 1;", params: [.text(userId)])
            return try rows.first.map { try decodeAndMigrateRow($0, on: conn) }
        }
    }

    @discardableResult
    public func insert(_ record: AccountRecord) throws -> AccountRecord {
        try lock.withLock {
            let conn = try dbLocked(forWrite: true)
            return try insert(record, on: conn)
        }
    }

    private func saveToVaultWithRetry(_ payload: AccountCredentialPayload, forUserId userId: String, vault: any AccountCredentialVault) -> Bool {
        for attempt in 0..<2 {
            if vault.save(payload, forUserId: userId) {
                return true
            }
            if attempt == 0 {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        return false
    }

    private func storedTokensForSQLite(_ record: AccountRecord) throws -> (access: String, refresh: String, device: String, password: String) {
        guard let vault = credentialVault, !record.userId.isEmpty else {
            return (record.accessToken, record.refreshToken, record.deviceToken, record.password)
        }
        // Never allow an empty-token record (e.g. stale/degraded memory state) to wipe valid
        // credentials already persisted in Keychain.
        if record.accessToken.isEmpty && record.refreshToken.isEmpty {
            switch vault.loadOutcome(userId: record.userId) {
            case .value(let existing) where !existing.accessToken.isEmpty || !existing.refreshToken.isEmpty:
                return (Self.keychainSentinel, Self.keychainSentinel, Self.keychainSentinel, Self.keychainSentinel)
            case .failure(let status):
                throw AccountStoreError.credentialVaultReadFailed(userId: record.userId, status: status)
            case .value, .notFound:
                break
            }
        }
        let payload = AccountCredentialPayload(
            accessToken: record.accessToken,
            refreshToken: record.refreshToken,
            deviceToken: record.deviceToken,
            password: record.password
        )
        if saveToVaultWithRetry(payload, forUserId: record.userId, vault: vault) {
            return (Self.keychainSentinel, Self.keychainSentinel, Self.keychainSentinel, Self.keychainSentinel)
        }
        throw AccountStoreError.credentialVaultSaveFailed(userId: record.userId)
    }

    private func insert(_ record: AccountRecord, on conn: SQLiteConnection) throws -> AccountRecord {
        let stored = try storedTokensForSQLite(record)
        var saved = record
        if let existingId = record.id {
            try conn.execute("""
            INSERT OR REPLACE INTO \(Self.table)
            (id, access_token, refresh_token, device_token, user_id, user_image, name, password, account, mail_address, is_premium, x_restrict, is_mail_authorized)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """, params: [
                .int(existingId),
                .text(stored.access),
                .text(stored.refresh),
                .text(stored.device),
                .text(record.userId),
                .text(record.userImage),
                .text(record.name),
                .text(stored.password),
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
                .text(stored.access),
                .text(stored.refresh),
                .text(stored.device),
                .text(record.userId),
                .text(record.userImage),
                .text(record.name),
                .text(stored.password),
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
        try lock.withLock {
            let conn = try dbLocked(forWrite: true)
            return try conn.transaction {
                let rows = try conn.query(
                    "SELECT id FROM \(Self.table) WHERE user_id = ? LIMIT 1;",
                    params: [.text(record.userId)]
                )
                if let existingId = rows.first?.int("id") {
                    var updated = record
                    updated.id = existingId
                    try update(updated, on: conn)
                    return updated
                }
                return try insert(record, on: conn)
            }
        }
    }

    public func update(_ record: AccountRecord) throws {
        try lock.withLock {
            let conn = try dbLocked(forWrite: true)
            try update(record, on: conn)
        }
    }

    /// Updates non-credential profile fields (`user_image`, `name`, `account`) directly in SQLite
    /// without touching the Keychain credential vault.
    public func updateProfileMetadata(id: Int, userImage: String, name: String, account: String) throws {
        try lock.withLock {
            let conn = try dbLocked(forWrite: true)
            try conn.execute("""
            UPDATE \(Self.table)
            SET user_image = ?, name = ?, account = ?
            WHERE id = ?;
            """, params: [
                .text(userImage),
                .text(name),
                .text(account),
                .int(id),
            ])
        }
    }

    private func update(_ record: AccountRecord, on conn: SQLiteConnection) throws {
        guard let id = record.id else {
            _ = try insert(record, on: conn)
            return
        }
        guard try !conn.query("SELECT 1 FROM \(Self.table) WHERE id = ? LIMIT 1;", params: [.int(id)]).isEmpty else {
            return
        }
        let stored = try storedTokensForSQLite(record)
        try conn.execute("""
        UPDATE \(Self.table)
        SET access_token = ?, refresh_token = ?, device_token = ?, user_id = ?, user_image = ?,
            name = ?, password = ?, account = ?, mail_address = ?,
            is_premium = ?, x_restrict = ?, is_mail_authorized = ?
        WHERE id = ?;
        """, params: [
            .text(stored.access),
            .text(stored.refresh),
            .text(stored.device),
            .text(record.userId),
            .text(record.userImage),
            .text(record.name),
            .text(stored.password),
            .text(record.account),
            .text(record.mailAddress),
            .int(record.isPremium),
            .int(record.xRestrict),
            .int(record.isMailAuthorized),
            .int(id),
        ])
    }

    public func delete(id: Int) throws {
        try lock.withLock {
            let conn = try dbLocked(forWrite: true)
            let userId = try conn.query("SELECT user_id FROM \(Self.table) WHERE id = ? LIMIT 1;", params: [.int(id)]).first?.string("user_id")
            try conn.execute("DELETE FROM \(Self.table) WHERE id = ?;", params: [.int(id)])
            if let userId, !userId.isEmpty {
                let remaining = try conn.query("SELECT 1 FROM \(Self.table) WHERE user_id = ? LIMIT 1;", params: [.text(userId)])
                if remaining.isEmpty {
                    credentialVault?.delete(userId: userId)
                }
            }
        }
    }

    public func deleteAll() throws {
        try lock.withLock {
            try dbLocked(forWrite: true).execute("DELETE FROM \(Self.table);")
            credentialVault?.deleteAll()
        }
    }

    public func close() {
        let old: SQLiteConnection? = lock.withLock {
            let existing = connection
            connection = nil
            return existing
        }
        old?.close()
    }

    private func decodeAndMigrateRow(_ row: SQLiteRow, on conn: SQLiteConnection) throws -> AccountRecord {
        var record = Self.decodeRow(row)
        guard let vault = credentialVault, !record.userId.isEmpty else {
            return record
        }
        let isRedacted = record.accessToken == Self.keychainSentinel || record.refreshToken == Self.keychainSentinel
        if isRedacted {
            switch vault.loadOutcome(userId: record.userId) {
            case .value(let secret):
                record.accessToken = secret.accessToken
                record.refreshToken = secret.refreshToken
                record.deviceToken = secret.deviceToken
                record.password = secret.password
            case .notFound:
                record.accessToken = ""
                record.refreshToken = ""
                record.deviceToken = ""
            case .failure(let status):
                throw AccountStoreError.credentialVaultReadFailed(userId: record.userId, status: status)
            }
            return record
        }

        // Legacy plaintext SQLite row -> transparently migrate secrets into Keychain
        // (after `account.db.pre_p3.bak` was safely captured) and redact live SQLite row.
        if !record.accessToken.isEmpty || !record.refreshToken.isEmpty {
            let payload = AccountCredentialPayload(
                accessToken: record.accessToken,
                refreshToken: record.refreshToken,
                deviceToken: record.deviceToken,
                password: record.password
            )
            if saveToVaultWithRetry(payload, forUserId: record.userId, vault: vault), let rowId = record.id {
                _ = try? conn.execute("""
                UPDATE \(Self.table)
                SET access_token = ?, refresh_token = ?, device_token = ?, password = ?
                WHERE id = ?;
                """, params: [
                    .text(Self.keychainSentinel),
                    .text(Self.keychainSentinel),
                    .text(Self.keychainSentinel),
                    .text(Self.keychainSentinel),
                    .int(rowId),
                ])
            }
        }
        return record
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
