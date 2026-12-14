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

/// Distinguishes an absent Keychain item (`errSecItemNotFound`) from transient/security
/// errors (e.g. `errSecInteractionNotAllowed` during pre-first-unlock prewarming).
public enum AccountCredentialLoadResult: Equatable, Sendable {
    case value(AccountCredentialPayload)
    case notFound
    case failure(Int32)
}

/// Abstract credential vault so production uses Apple Keychain while unit tests
/// can inject a deterministic in-memory vault without touching login keychains.
public protocol AccountCredentialVault: Sendable {
    func load(userId: String) -> AccountCredentialPayload?
    func loadOutcome(userId: String) -> AccountCredentialLoadResult
    @discardableResult
    func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool
    func delete(userId: String)
    func deleteAll()
}

public extension AccountCredentialVault {
    func loadOutcome(userId: String) -> AccountCredentialLoadResult {
        if let value = load(userId: userId) {
            return .value(value)
        }
        return .notFound
    }
}

enum KeychainRawReadResult: Equatable, Sendable {
    case data(Data)
    case notFound
    case failure(Int32)
}

/// Storage backend abstraction for `KeychainAccountCredentialVault` so unit tests
/// can deterministically exercise concurrent read/save/delete interleavings.
protocol KeychainRawBackend: Sendable {
    func readData(service: String, account: String) -> Data?
    func readDataOutcome(service: String, account: String) -> KeychainRawReadResult
    func writeData(_ data: Data, service: String, account: String) -> Bool
    func deleteData(service: String, account: String)
    func deleteAllData(service: String)
}

extension KeychainRawBackend {
    func readDataOutcome(service: String, account: String) -> KeychainRawReadResult {
        if let data = readData(service: service, account: account) {
            return .data(data)
        }
        return .notFound
    }
}

private struct AppleSecurityKeychainBackend: KeychainRawBackend {
    func readData(service: String, account: String) -> Data? {
        if case .data(let data) = readDataOutcome(service: service, account: account) {
            return data
        }
        return nil
    }

    func readDataOutcome(service: String, account: String) -> KeychainRawReadResult {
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
        if status == errSecItemNotFound { return .notFound }
        guard status == errSecSuccess else { return .failure(Int32(status)) }
        guard let data = result as? Data else { return .notFound }
        return .data(data)
        #else
        return .notFound
        #endif
    }

    func writeData(_ data: Data, service: String, account: String) -> Bool {
        #if canImport(Security)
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
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return true
            }
            if addStatus == errSecDuplicateItem {
                // Concurrent writer raced between update and add: retry update, then replace once if needed.
                if SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary) == errSecSuccess {
                    return true
                }
                SecItemDelete(baseQuery as CFDictionary)
                return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
            }
            return false
        }
        if updateStatus == errSecDuplicateItem {
            SecItemDelete(baseQuery as CFDictionary)
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return false
        #else
        return false
        #endif
    }

    func deleteData(service: String, account: String) {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }

    func deleteAllData(service: String) {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
        #endif
    }
}

/// Production Apple Keychain-backed vault (`kSecClassGenericPassword`,
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
public final class KeychainAccountCredentialVault: AccountCredentialVault, @unchecked Sendable {
    public let service: String
    private let backend: any KeychainRawBackend
    private let decodePayload: @Sendable (Data) -> AccountCredentialPayload?
    private let lock = NSLock()
    private var memoryCache: [String: AccountCredentialPayload] = [:]
    private var accountVersions: [String: UInt64] = [:]
    private var globalEpoch: UInt64 = 0

    public init(service: String = "com.duke486.pixap.account.credentials") {
        self.service = service
        self.backend = AppleSecurityKeychainBackend()
        self.decodePayload = { try? JSONDecoder().decode(AccountCredentialPayload.self, from: $0) }
    }

    init(
        service: String = "com.duke486.pixap.account.credentials",
        backend: any KeychainRawBackend,
        decodePayload: @escaping @Sendable (Data) -> AccountCredentialPayload? = {
            try? JSONDecoder().decode(AccountCredentialPayload.self, from: $0)
        }
    ) {
        self.service = service
        self.backend = backend
        self.decodePayload = decodePayload
    }

    public func load(userId: String) -> AccountCredentialPayload? {
        if case .value(let payload) = loadOutcome(userId: userId) {
            return payload
        }
        return nil
    }

    public func loadOutcome(userId: String) -> AccountCredentialLoadResult {
        guard !userId.isEmpty else { return .notFound }
        enum InitialLookup {
            case hit(AccountCredentialPayload)
            case miss(result: KeychainRawReadResult, epoch: UInt64, accountVersion: UInt64)
        }
        let lookup: InitialLookup = lock.withLock {
            if let cached = memoryCache[userId] {
                return .hit(cached)
            }
            let epoch = globalEpoch
            let ver = accountVersions[userId] ?? 0
            let result = backend.readDataOutcome(service: service, account: userId)
            return .miss(result: result, epoch: epoch, accountVersion: ver)
        }
        switch lookup {
        case .hit(let cached):
            return .value(cached)
        case let .miss(result, expectedEpoch, expectedAccountVersion):
            switch result {
            case .notFound:
                return .notFound
            case .failure(let status):
                return .failure(status)
            case .data(let data):
                guard let decoded = decodePayload(data) else {
                    return .notFound
                }
                let published = lock.withLock { () -> AccountCredentialPayload? in
                    // Only publish `decoded` into `memoryCache` if no concurrent `save`/`delete`/`deleteAll`
                    // occurred while decoding; otherwise return the current authoritative cache entry.
                    if globalEpoch == expectedEpoch && (accountVersions[userId] ?? 0) == expectedAccountVersion {
                        memoryCache[userId] = decoded
                        return decoded
                    }
                    return memoryCache[userId]
                }
                return published.map(AccountCredentialLoadResult.value) ?? .notFound
            }
        }
    }

    @discardableResult
    public func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool {
        guard !userId.isEmpty, let data = try? JSONEncoder().encode(payload) else {
            return false
        }
        return lock.withLock {
            let saved = backend.writeData(data, service: service, account: userId)
            if saved {
                accountVersions[userId, default: 0] &+= 1
                memoryCache[userId] = payload
            }
            return saved
        }
    }

    public func delete(userId: String) {
        guard !userId.isEmpty else { return }
        lock.withLock {
            accountVersions[userId, default: 0] &+= 1
            memoryCache.removeValue(forKey: userId)
            backend.deleteData(service: service, account: userId)
        }
    }

    public func deleteAll() {
        lock.withLock {
            globalEpoch &+= 1
            accountVersions.removeAll()
            memoryCache.removeAll()
            backend.deleteAllData(service: service)
        }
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
