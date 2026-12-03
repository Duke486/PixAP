import Foundation
import os
#if canImport(Security)
import Security
#endif

/// Sensitive OAuth & account credential bundle stored in the Apple Keychain
/// instead of plaintext SQLite columns.
public struct AccountCredentialPayload: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var deviceToken: String
    public var password: String

    public init(
        accessToken: String,
        refreshToken: String,
        deviceToken: String = "",
        password: String = "no more"
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.deviceToken = deviceToken
        self.password = password
    }
}

/// Abstract credential vault so production uses Apple Keychain while unit tests
/// can inject a deterministic in-memory vault without touching login keychains.
public protocol AccountCredentialVault: Sendable {
    func load(userId: String) -> AccountCredentialPayload?
    @discardableResult
    func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool
    func delete(userId: String)
    func deleteAll()
}

/// Production Apple Keychain-backed vault (`kSecClassGenericPassword`,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
public final class KeychainAccountCredentialVault: AccountCredentialVault, @unchecked Sendable {
    public let service: String

    public init(service: String = "com.duke486.pixap.account.credentials") {
        self.service = service
    }

    public func load(userId: String) -> AccountCredentialPayload? {
        #if canImport(Security)
        guard !userId.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: userId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AccountCredentialPayload.self, from: data)
        #else
        return nil
        #endif
    }

    @discardableResult
    public func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool {
        #if canImport(Security)
        guard !userId.isEmpty, let data = try? JSONEncoder().encode(payload) else {
            return false
        }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: userId,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            return addStatus == errSecSuccess
        }
        return false
        #else
        return false
        #endif
    }

    public func delete(userId: String) {
        #if canImport(Security)
        guard !userId.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: userId,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }

    public func deleteAll() {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}

/// Thread-safe in-memory vault for unit tests & non-persistent environments.
public final class InMemoryAccountCredentialVault: AccountCredentialVault, Sendable {
    private let storage = OSAllocatedUnfairLock<[String: AccountCredentialPayload]>(initialState: [:])

    public init() {}

    public func load(userId: String) -> AccountCredentialPayload? {
        storage.withLock { $0[userId] }
    }

    @discardableResult
    public func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool {
        guard !userId.isEmpty else { return false }
        storage.withLock { $0[userId] = payload }
        return true
    }

    public func delete(userId: String) {
        storage.withLock { _ = $0.removeValue(forKey: userId) }
    }

    public func deleteAll() {
        storage.withLock { $0.removeAll() }
    }
}
