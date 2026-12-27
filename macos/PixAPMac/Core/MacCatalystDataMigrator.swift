import Foundation
import PixAPCore

/// Performs a one-time idempotent verification and container migration check on first launch
/// of the pure native macOS build. Because `CFBundleIdentifier` stays `com.duke486.pixez.mac`,
/// the sandbox container (`Documents/`, `Library/Preferences/`, and
/// `Library/Application Support/PixAP/SandboxVault/`) is preserved seamlessly without deleting
/// or rewriting user data.
enum MacCatalystDataMigrator {
    static let migrationVersionKey = "pixap.macos_native_migration_v1"
    static let migrationTimestampKey = "pixap.macos_native_migration_v1_timestamp"
    static let migrationStatusKey = "pixap.macos_native_migration_v1_status"

    struct MigrationReport: Equatable, Sendable {
        let alreadyCompleted: Bool
        let hadExistingAccountDB: Bool
        let hadExistingSandboxVault: Bool
        let databaseDirectoryExists: Bool
        let accountCountVerified: Int
        let completedAt: Date
    }

    @discardableResult
    static func runIfNeeded(defaults: UserDefaults = .standard) -> MigrationReport {
        if defaults.bool(forKey: migrationVersionKey) {
            let ts = defaults.double(forKey: migrationTimestampKey)
            let completedAt = ts > 0 ? Date(timeIntervalSince1970: ts) : Date()
            return MigrationReport(
                alreadyCompleted: true,
                hadExistingAccountDB: false,
                hadExistingSandboxVault: false,
                databaseDirectoryExists: true,
                accountCountVerified: 0,
                completedAt: completedAt
            )
        }

        let fm = FileManager.default
        let locations = StorageLocations(demoMode: false)

        // 1. Ensure database and avatar directories exist without disturbing existing SQLite files.
        let dbDir = locations.databaseDirectory
        try? fm.createDirectory(at: dbDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: locations.accountAvatarsDirectory, withIntermediateDirectories: true)
        let dbDirExists = fm.fileExists(atPath: dbDir.path)

        let accountDBPath = locations.databasePath(named: AccountStore.filename)
        let hadAccountDB = fm.fileExists(atPath: accountDBPath)

        let vaultDir = MacCatalystSandboxVault.defaultRootDirectoryURL()
        let hadSandboxVault = fm.fileExists(atPath: vaultDir.path)

        // 2. Run idempotent AppSettingsStore migrations (legacy keys, network mode normalization, v3 flags).
        AppSettingsStore.migrateLegacyFlutterKeysIfNeeded(defaults: defaults)
        _ = AppSettingsStore(defaults: defaults, isDemoMode: false, isPadDevice: true)

        // 3. Verify AccountStore readability and trigger pre-migration backup + Keychain vault migration safely.
        let accountStore = AccountStore(locations: locations)
        accountStore.ensurePreMigrationBackupIfNeeded()
        var verifiedAccountCount = 0
        var migrationSucceeded = false
        var errorSummary: String?
        do {
            verifiedAccountCount = try accountStore.allAccounts().count
            migrationSucceeded = true
        } catch {
            errorSummary = error.localizedDescription
        }
        accountStore.close()

        let now = Date()
        var statusParts = [
            "db_dir=\(dbDirExists ? "ok" : "missing")",
            "existing_account_db=\(hadAccountDB ? "yes" : "no")",
            "existing_sandbox_vault=\(hadSandboxVault ? "yes" : "no")",
            "accounts=\(verifiedAccountCount)",
        ]
        if let errorSummary {
            statusParts.append("error=\(errorSummary)")
        }
        let status = statusParts.joined(separator: ";")

        defaults.set(now.timeIntervalSince1970, forKey: migrationTimestampKey)
        defaults.set(status, forKey: migrationStatusKey)
        if migrationSucceeded {
            defaults.set(true, forKey: migrationVersionKey)
        }

        return MigrationReport(
            alreadyCompleted: false,
            hadExistingAccountDB: hadAccountDB,
            hadExistingSandboxVault: hadSandboxVault,
            databaseDirectoryExists: dbDirExists,
            accountCountVerified: verifiedAccountCount,
            completedAt: now
        )
    }
}
