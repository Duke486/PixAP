import CryptoKit
import Foundation
#if canImport(Security)
import Security
#endif

/// Result of a generic-password Keychain lookup across iOS, iPadOS, and Mac Catalyst.
public enum PixAPKeychainReadResult: Equatable, Sendable {
    case data(Data)
    case notFound
    case failure(Int32)
}

/// Encrypted per-container sandbox fallback vault used ONLY on Mac Catalyst when the Apple
/// Data Protection Keychain is unavailable (for example `errSecMissingEntitlement` / `-34018`
/// in ad-hoc, Sign-to-Run-Locally, or unsigned CI builds without a provisioning profile).
///
/// iOS / iPadOS builds never use this fallback; signed Mac Catalyst builds with a valid
/// provisioning profile continue using the system Apple Keychain and transparently migrate
/// any legacy sandbox-vault entries back into Keychain on read.
public final class MacCatalystSandboxVault: @unchecked Sendable {
    public static let shared = MacCatalystSandboxVault()

    private let lock = NSLock()
    private let rootDirectoryURL: URL
    private let bundleSalt: String
    private var cachedMasterKey: SymmetricKey?

    public init(
        rootDirectoryURL: URL = MacCatalystSandboxVault.defaultRootDirectoryURL(),
        bundleSalt: String = Bundle.main.bundleIdentifier ?? "com.duke486.pixez.mac"
    ) {
        self.rootDirectoryURL = rootDirectoryURL
        self.bundleSalt = bundleSalt
    }

    public static func defaultRootDirectoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("PixAP", isDirectory: true)
            .appendingPathComponent("SandboxVault", isDirectory: true)
    }

    /// Returns true only for Keychain statuses indicating the host environment lacks Keychain
    /// entitlement/availability (never for user cancellation or bad data).
    public static func shouldUseFallback(forKeychainStatus status: Int32) -> Bool {
        #if canImport(Security)
        return status == Int32(errSecMissingEntitlement) // -34018
            || status == Int32(errSecNotAvailable)        // -25291
            || status == Int32(errSecNoSuchKeychain)      // -25294
        #else
        return false
        #endif
    }

    public func readDataOutcome(service: String, account: String) -> PixAPKeychainReadResult {
        guard !service.isEmpty, !account.isEmpty else { return .notFound }
        return lock.withLock {
            let fileURL = entryFileURL(service: service, account: account)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return .notFound
            }
            let sealed: Data
            do {
                sealed = try Data(contentsOf: fileURL)
            } catch {
                let nsError = error as NSError
                if (nsError.domain == NSCocoaErrorDomain && nsError.code == CocoaError.fileReadNoSuchFile.rawValue)
                    || (nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT)) {
                    return .notFound
                }
                #if canImport(Security)
                return .failure(Int32(errSecIO))
                #else
                return .failure(-36)
                #endif
            }
            guard let masterKey = loadMasterKeyLocked(createIfMissing: false) else {
                #if canImport(Security)
                return .failure(Int32(errSecDecode))
                #else
                return .failure(-26275)
                #endif
            }
            let itemKey = deriveItemKey(masterKey: masterKey, service: service, account: account)
            let aad = authenticatedData(service: service, account: account)
            guard let box = try? AES.GCM.SealedBox(combined: sealed),
                  let plaintext = try? AES.GCM.open(box, using: itemKey, authenticating: aad) else {
                #if canImport(Security)
                return .failure(Int32(errSecAuthFailed))
                #else
                return .failure(-25293)
                #endif
            }
            return .data(plaintext)
        }
    }

    public func readData(service: String, account: String) -> Data? {
        if case .data(let plaintext) = readDataOutcome(service: service, account: account) {
            return plaintext
        }
        return nil
    }

    @discardableResult
    public func writeData(_ data: Data, service: String, account: String) -> Bool {
        guard !service.isEmpty, !account.isEmpty else { return false }
        return lock.withLock {
            guard ensureDirectoryLocked(rootDirectoryURL),
                  let masterKey = loadMasterKeyLocked(createIfMissing: true) else {
                return false
            }
            let serviceDir = serviceDirectoryURL(service: service)
            guard ensureDirectoryLocked(serviceDir) else { return false }

            let itemKey = deriveItemKey(masterKey: masterKey, service: service, account: account)
            let aad = authenticatedData(service: service, account: account)
            guard let sealed = try? AES.GCM.seal(data, using: itemKey, authenticating: aad),
                  let combined = sealed.combined else {
                return false
            }

            let fileURL = entryFileURL(service: service, account: account)
            do {
                try combined.write(to: fileURL, options: [.atomic])
                protectFileLocked(fileURL)
                return true
            } catch {
                return false
            }
        }
    }

    @discardableResult
    public func deleteData(service: String, account: String) -> Bool {
        guard !service.isEmpty, !account.isEmpty else { return false }
        return lock.withLock {
            let fileURL = entryFileURL(service: service, account: account)
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return true
            }
            do {
                try FileManager.default.removeItem(at: fileURL)
                return true
            } catch {
                return false
            }
        }
    }

    @discardableResult
    public func deleteAllData(service: String) -> Bool {
        guard !service.isEmpty else { return false }
        return lock.withLock {
            let serviceDir = serviceDirectoryURL(service: service)
            guard FileManager.default.fileExists(atPath: serviceDir.path) else {
                return true
            }
            do {
                try FileManager.default.removeItem(at: serviceDir)
                return true
            } catch {
                return false
            }
        }
    }

    // MARK: - Private Helpers

    private var masterKeyFileURL: URL {
        rootDirectoryURL.appendingPathComponent(".vault_key", isDirectory: false)
    }

    private func serviceDirectoryURL(service: String) -> URL {
        rootDirectoryURL.appendingPathComponent(Self.sha256Hex("svc:\(service)"), isDirectory: true)
    }

    private func entryFileURL(service: String, account: String) -> URL {
        serviceDirectoryURL(service: service)
            .appendingPathComponent("\(Self.sha256Hex("acc:\(service)\0\(account)")).bin", isDirectory: false)
    }

    private func authenticatedData(service: String, account: String) -> Data {
        Data("\(bundleSalt)|\(service)|\(account)".utf8)
    }

    private func deriveItemKey(masterKey: SymmetricKey, service: String, account: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            salt: Data("\(bundleSalt)|\(service)".utf8),
            info: Data(account.utf8),
            outputByteCount: 32
        )
    }

    private func loadMasterKeyLocked(createIfMissing: Bool) -> SymmetricKey? {
        if let cachedMasterKey {
            return cachedMasterKey
        }
        let url = masterKeyFileURL
        // Security invariant: distinguish "file truly does not exist" from "file exists but is
        // temporarily unreadable or corrupted". NEVER overwrite an existing master key file with a
        // freshly generated key, which would permanently render all existing vault items unreadable.
        if FileManager.default.fileExists(atPath: url.path) {
            guard let existing = try? Data(contentsOf: url), existing.count == 32 else {
                return nil
            }
            let key = SymmetricKey(data: existing)
            cachedMasterKey = key
            return key
        }
        guard createIfMissing, ensureDirectoryLocked(rootDirectoryURL) else {
            return nil
        }
        let generated = SymmetricKey(size: .bits256)
        let rawBytes = generated.withUnsafeBytes { Data($0) }
        do {
            try rawBytes.write(to: url, options: [.withoutOverwriting])
            protectFileLocked(url)
            cachedMasterKey = generated
            return generated
        } catch {
            // If another thread/process created it concurrently, attempt a safe read without overwriting.
            if let existing = try? Data(contentsOf: url), existing.count == 32 {
                let key = SymmetricKey(data: existing)
                cachedMasterKey = key
                return key
            }
            return nil
        }
    }

    private func ensureDirectoryLocked(_ dir: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            var mutableURL = dir
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutableURL.setResourceValues(values)
            return true
        } catch {
            return false
        }
    }

    private func protectFileLocked(_ fileURL: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        var mutableURL = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Shared Keychain helper used by account credentials, AI translation API keys, and SauceNAO API keys.
/// - On iOS / iPadOS: strictly accesses the system Apple Keychain with zero behavioral change.
/// - On Mac Catalyst: tries system Apple Keychain first, and falls back transparently to
///   `MacCatalystSandboxVault` only when Keychain lacks entitlements (e.g. `-34018` on local/CI builds).
public enum PixAPKeychainSupport {
    /// On native macOS (`!macCatalyst`), ad-hoc signed builds (`codesign --sign -`, no Apple
    /// Developer ID Team Identifier) cause macOS's legacy Login Keychain to bind ACLs to the exact
    /// binary CDHash—triggering repeated system password prompts on every rebuild or version update.
    /// When no Team Identifier is present, route directly to `MacCatalystSandboxVault` (AES-256-GCM,
    /// `0600` user-only permissions, excluded from backups) so upgrades and cold launches stay 100%
    /// prompt-free. Official Developer ID signed builds automatically use Apple Keychain.
    public static let prefersSandboxVaultOnNativeMacOS: Bool = {
        #if os(macOS) && !targetEnvironment(macCatalyst) && canImport(Security)
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess,
              let code = selfCode else {
            return true
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
              let sCode = staticCode else {
            return true
        }
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(
            sCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &infoCF
        )
        guard status == errSecSuccess,
              let info = infoCF as? [String: Any],
              let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String,
              !teamID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        return false
        #else
        return false
        #endif
    }()

    #if os(macOS) && !targetEnvironment(macCatalyst)
    private static let sessionDeferredMigrationLock = NSLock()
    private nonisolated(unsafe) static var sessionDeferredMigrationKeys: Set<String> = []

    /// Clears transient in-process legacy migration deferrals (e.g. when the macOS session/screen unlocks)
    /// so previously locked Keychain credentials can be migrated without requiring an app restart.
    public static func clearSessionDeferredMigrationCache() {
        sessionDeferredMigrationLock.withLock {
            sessionDeferredMigrationKeys.removeAll()
        }
    }

    private static func legacyMigrationMarkerKey(service: String, account: String) -> String {
        let digest = SHA256.hash(data: Data("\(service)\0\(account)".utf8))
        let hex = digest.prefix(12).map { String(format: "%02x", $0) }.joined()
        return "pixap.mac.vault_migrated_v1.\(hex)"
    }
    #endif

    public static func readDataOutcome(
        service: String,
        account: String,
        fallbackVault: MacCatalystSandboxVault = .shared,
        useSandboxVaultDirectly: Bool? = nil
    ) -> PixAPKeychainReadResult {
        #if os(macOS) && !targetEnvironment(macCatalyst)
        let directOverride = useSandboxVaultDirectly
        if directOverride ?? prefersSandboxVaultOnNativeMacOS {
            switch fallbackVault.readDataOutcome(service: service, account: account) {
            case .data(let data):
                return .data(data)
            case .failure(let code):
                return .failure(code)
            case .notFound:
                break
            }
            // One-time lossless migration from legacy Login Keychain -> SandboxVault for upgrading
            // users (skipped when unit tests explicitly inject `useSandboxVaultDirectly: true`).
            // New users have no Login Keychain entry, so `SecItemCopyMatching` returns
            // `errSecItemNotFound` silently with 0 prompts and permanently sets the migration flag.
            #if canImport(Security)
            if directOverride == nil {
                let markerKey = legacyMigrationMarkerKey(service: service, account: account)
                let isDeferredThisSession = sessionDeferredMigrationLock.withLock {
                    sessionDeferredMigrationKeys.contains(markerKey)
                }
                if !UserDefaults.standard.bool(forKey: markerKey) && !isDeferredThisSession {
                    let query: [String: Any] = [
                        kSecClass as String: kSecClassGenericPassword,
                        kSecAttrService as String: service,
                        kSecAttrAccount as String: account,
                        kSecReturnData as String: true,
                        kSecMatchLimit as String: kSecMatchLimitOne,
                        kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
                    ]
                    var result: AnyObject?
                    let status = SecItemCopyMatching(query as CFDictionary, &result)
                    if status == errSecSuccess, let legacyData = result as? Data {
                        if fallbackVault.writeData(legacyData, service: service, account: account),
                           fallbackVault.readData(service: service, account: account) == legacyData {
                            let delQuery: [String: Any] = [
                                kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
                            ]
                            _ = SecItemDelete(delQuery as CFDictionary)
                            UserDefaults.standard.set(true, forKey: markerKey)
                        }
                        return .data(legacyData)
                    } else if status == errSecItemNotFound {
                        UserDefaults.standard.set(true, forKey: markerKey)
                        return .notFound
                    } else if status == errSecInteractionNotAllowed || status == errSecAuthFailed {
                        // Defer only within this process session; never persist a permanent migrated flag
                        // when Keychain is transiently locked/inaccessible so future launches can still migrate.
                        sessionDeferredMigrationLock.withLock {
                            sessionDeferredMigrationKeys.insert(markerKey)
                        }
                        return .notFound
                    } else {
                        return .failure(Int32(status))
                    }
                }
            }
            #endif
            return .notFound
        }
        #endif
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            if let data = result as? Data {
                return .data(data)
            }
            return .notFound
        }
        #if targetEnvironment(macCatalyst) || os(macOS)
        if status == errSecItemNotFound {
            // Migrate any previous ad-hoc fallback entry back into Keychain if entitlements are now present.
            switch fallbackVault.readDataOutcome(service: service, account: account) {
            case .data(let fallbackData):
                if writeKeychainDirect(fallbackData, service: service, account: account) == errSecSuccess {
                    fallbackVault.deleteData(service: service, account: account)
                }
                return .data(fallbackData)
            case .failure(let code):
                return .failure(code)
            case .notFound:
                return .notFound
            }
        }
        if MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: Int32(status)) {
            return fallbackVault.readDataOutcome(service: service, account: account)
        }
        #endif
        if status == errSecItemNotFound {
            return .notFound
        }
        return .failure(Int32(status))
        #else
        return .notFound
        #endif
    }

    @discardableResult
    public static func writeData(
        _ data: Data,
        service: String,
        account: String,
        fallbackVault: MacCatalystSandboxVault = .shared,
        useSandboxVaultDirectly: Bool? = nil
    ) -> Bool {
        #if os(macOS) && !targetEnvironment(macCatalyst)
        let directOverride = useSandboxVaultDirectly
        if directOverride ?? prefersSandboxVaultOnNativeMacOS {
            let ok = fallbackVault.writeData(data, service: service, account: account)
            if ok && directOverride == nil {
                UserDefaults.standard.set(true, forKey: legacyMigrationMarkerKey(service: service, account: account))
            }
            return ok
        }
        #endif
        #if canImport(Security)
        let status = writeKeychainDirect(data, service: service, account: account)
        if status == errSecSuccess {
            #if targetEnvironment(macCatalyst) || os(macOS)
            fallbackVault.deleteData(service: service, account: account)
            #endif
            return true
        }
        #if targetEnvironment(macCatalyst) || os(macOS)
        if MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: Int32(status)) {
            return fallbackVault.writeData(data, service: service, account: account)
        }
        #endif
        return false
        #else
        return false
        #endif
    }

    @discardableResult
    public static func deleteData(
        service: String,
        account: String,
        fallbackVault: MacCatalystSandboxVault = .shared,
        useSandboxVaultDirectly: Bool? = nil
    ) -> Bool {
        #if os(macOS) && !targetEnvironment(macCatalyst)
        let directOverride = useSandboxVaultDirectly
        if directOverride ?? prefersSandboxVaultOnNativeMacOS {
            let vaultDeleted = fallbackVault.deleteData(service: service, account: account)
            #if canImport(Security)
            if directOverride == nil {
                // Best-effort cleanup of any legacy Login Keychain entry so a future Developer-ID
                // build can never resurrect a signed-out credential.
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecAttrAccount as String: account,
                    kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
                ]
                _ = SecItemDelete(query as CFDictionary)
                UserDefaults.standard.set(true, forKey: legacyMigrationMarkerKey(service: service, account: account))
            }
            #endif
            return vaultDeleted
        }
        #endif
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        #if targetEnvironment(macCatalyst) || os(macOS)
        fallbackVault.deleteData(service: service, account: account)
        if MacCatalystSandboxVault.shouldUseFallback(forKeychainStatus: Int32(status)) {
            return true
        }
        #endif
        return status == errSecSuccess || status == errSecItemNotFound
        #else
        return false
        #endif
    }

    public static func deleteAllData(
        service: String,
        fallbackVault: MacCatalystSandboxVault = .shared,
        useSandboxVaultDirectly: Bool? = nil
    ) {
        #if os(macOS) && !targetEnvironment(macCatalyst)
        let directOverride = useSandboxVaultDirectly
        if directOverride ?? prefersSandboxVaultOnNativeMacOS {
            _ = fallbackVault.deleteAllData(service: service)
            #if canImport(Security)
            if directOverride == nil {
                let query: [String: Any] = [
                    kSecClass as String: kSecClassGenericPassword,
                    kSecAttrService as String: service,
                    kSecMatchLimit as String: kSecMatchLimitAll,
                    kSecUseAuthenticationUI as String: kSecUseAuthenticationUISkip,
                ]
                _ = SecItemDelete(query as CFDictionary)
            }
            #endif
            return
        }
        #endif
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        #if targetEnvironment(macCatalyst) || os(macOS)
        fallbackVault.deleteAllData(service: service)
        #endif
        #endif
    }

    #if canImport(Security)
    private static func writeKeychainDirect(_ data: Data, service: String, account: String) -> OSStatus {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return errSecSuccess
            }
            if addStatus == errSecDuplicateItem {
                let retryUpdate = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
                if retryUpdate == errSecSuccess {
                    return errSecSuccess
                }
                SecItemDelete(baseQuery as CFDictionary)
                return SecItemAdd(addQuery as CFDictionary, nil)
            }
            return addStatus
        }
        if updateStatus == errSecDuplicateItem {
            SecItemDelete(baseQuery as CFDictionary)
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil)
        }
        return updateStatus
    }
    #endif
}
