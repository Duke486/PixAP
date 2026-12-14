import Foundation
import os
#if canImport(Security)
import Security
#endif

extension AppSettingsStore {
    /// Returns the shared App Group `UserDefaults` on iOS/iPadOS where WidgetKit App Group sharing
    /// is entitled, and `nil` on Mac Catalyst / macOS to avoid `cfprefsd` entitlement errors.
    public static func defaultAppGroupDefaults() -> UserDefaults? {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return nil
        #else
        return UserDefaults(suiteName: StorageLocations.appGroupIdentifier)
        #endif
    }

    private static let sauceNaoKeychainService = "com.duke486.pixap.reverse_search"
    private static let sauceNaoKeychainAccount = "saucenao_api_key"
    private static let sauceNaoMutationLock = NSLock()
    private static let testSauceNaoVault = OSAllocatedUnfairLock<[ObjectIdentifier: String]>(initialState: [:])

    internal enum SauceNaoVaultReadOutcome: Equatable, Sendable {
        case value(String)
        case notFound
        case failure(Int32)
    }

    internal struct SauceNaoVaultBackendOverride: Sendable {
        let read: @Sendable () -> SauceNaoVaultReadOutcome
        let write: @Sendable (String) -> Bool
    }
    private static let testSauceNaoOverrides = OSAllocatedUnfairLock<[ObjectIdentifier: SauceNaoVaultBackendOverride]>(initialState: [:])

    internal func setSauceNaoVaultOverrideForTesting(_ override: SauceNaoVaultBackendOverride?) {
        let id = ObjectIdentifier(defaults)
        Self.testSauceNaoOverrides.withLock { map in
            if let override {
                map[id] = override
            } else {
                map.removeValue(forKey: id)
            }
        }
    }

    private static var isRunningUnderXCTestForSettings: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    private func readSauceNaoBackend() -> SauceNaoVaultReadOutcome {
        let id = ObjectIdentifier(defaults)
        if let override = Self.testSauceNaoOverrides.withLock({ $0[id] }) {
            return override.read()
        }
        if Self.isRunningUnderXCTestForSettings || defaults !== UserDefaults.standard {
            if let val = Self.testSauceNaoVault.withLock({ $0[id] }), !val.isEmpty {
                return .value(val)
            }
            return .notFound
        }
        return Self.readKeychainSauceNaoKey()
    }

    private func writeSauceNaoBackend(_ trimmed: String) -> Bool {
        let id = ObjectIdentifier(defaults)
        if let override = Self.testSauceNaoOverrides.withLock({ $0[id] }) {
            return override.write(trimmed)
        }
        if Self.isRunningUnderXCTestForSettings || defaults !== UserDefaults.standard {
            Self.testSauceNaoVault.withLock { map in
                if trimmed.isEmpty {
                    map.removeValue(forKey: id)
                } else {
                    map[id] = trimmed
                }
            }
            return true
        }
        return Self.writeKeychainSauceNaoKey(trimmed)
    }

    internal func loadSauceNaoApiKey() -> String {
        Self.sauceNaoMutationLock.withLock {
            let defaultsKey = k("saucenao_api_key")
            if isDemoMode {
                return defaults.string(forKey: defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            switch readSauceNaoBackend() {
            case .value(let stored):
                if defaults.object(forKey: defaultsKey) != nil {
                    defaults.removeObject(forKey: defaultsKey)
                }
                return stored
            case .notFound:
                // Only migrate legacy plaintext key when Keychain explicitly reports `errSecItemNotFound`.
                let legacy = defaults.string(forKey: defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !legacy.isEmpty, writeSauceNaoBackend(legacy) {
                    defaults.removeObject(forKey: defaultsKey)
                }
                return legacy
            case .failure:
                // Transient Keychain unavailability: do not trigger legacy migration or overwrite Keychain.
                return ""
            }
        }
    }

    /// Atomically updates or deletes the SauceNAO API key in Keychain (live mode) or isolated demo defaults.
    /// Serialized under `sauceNaoMutationLock` so background read-migration cannot race with manual save/delete.
    @discardableResult
    public func updateSauceNaoApiKey(_ newValue: String) -> Bool {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultsKey = k("saucenao_api_key")
        let (ok, shouldNotify): (Bool, Bool) = Self.sauceNaoMutationLock.withLock {
            if isDemoMode {
                let current = defaults.string(forKey: defaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed != current {
                    defaults.set(trimmed, forKey: defaultsKey)
                    return (true, true)
                }
                return (true, false)
            }
            let readOutcome = readSauceNaoBackend()
            let hasLegacyPlaintext = defaults.object(forKey: defaultsKey) != nil
            if trimmed.isEmpty {
                if readOutcome == .notFound && !hasLegacyPlaintext {
                    return (true, false)
                }
                guard writeSauceNaoBackend("") else {
                    return (false, false)
                }
                if hasLegacyPlaintext {
                    defaults.removeObject(forKey: defaultsKey)
                }
                return (true, true)
            }
            if case .value(let existing) = readOutcome, existing == trimmed, !hasLegacyPlaintext {
                return (true, false)
            }
            guard writeSauceNaoBackend(trimmed) else {
                return (false, false)
            }
            if hasLegacyPlaintext {
                defaults.removeObject(forKey: defaultsKey)
            }
            return (true, readOutcome != .value(trimmed))
        }
        if shouldNotify {
            notifyChange(.other)
        }
        return ok
    }

    internal func storeSauceNaoApiKey(_ newValue: String) {
        _ = updateSauceNaoApiKey(newValue)
    }

    private static func readKeychainSauceNaoKey() -> SauceNaoVaultReadOutcome {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sauceNaoKeychainService,
            kSecAttrAccount as String: sauceNaoKeychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return .notFound
        }
        guard status == errSecSuccess else {
            return .failure(status)
        }
        guard let data = item as? Data,
              let key = String(data: data, encoding: .utf8) else {
            return .failure(errSecDecode)
        }
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? .notFound : .value(trimmed)
        #else
        return .notFound
        #endif
    }

    private static func writeKeychainSauceNaoKey(_ trimmed: String) -> Bool {
        #if canImport(Security)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sauceNaoKeychainService,
            kSecAttrAccount as String: sauceNaoKeychainAccount,
        ]
        if trimmed.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(trimmed.utf8)
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var addAttrs = query
        addAttrs[kSecValueData as String] = data
        addAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addAttrs as CFDictionary, nil)
        if addStatus == errSecSuccess { return true }
        if addStatus == errSecDuplicateItem {
            return SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary) == errSecSuccess
        }
        return false
        #else
        return false
        #endif
    }

    /// 用户决策：大图查看器首次翻译成功某页（存在有效面积覆盖原图的译文）时，全屏暗化聚光高亮屏幕上面积最大的译文区域并提示「点按译文即可查看原文」；点击「我知道了」或直接点按高亮译文后永久不再显示。
    public var didShowComicTranslationPeekGuide: Bool {
        get { defaults.bool(forKey: k("did_show_comic_translation_peek_guide")) }
        set {
            guard newValue != didShowComicTranslationPeekGuide else { return }
            defaults.set(newValue, forKey: k("did_show_comic_translation_peek_guide"))
        }
    }

    /// 用户决策：内容分级与过滤中「桌面小组件」上方提供「过滤历史记录」开关（默认关闭），开启后对历史记录卡片应用上述内容过滤规则。
    public var filterHistoryEnabled: Bool {
        get { defaults.bool(forKey: k("filter_history_enabled")) }
        set {
            guard newValue != filterHistoryEnabled else { return }
            defaults.set(newValue, forKey: k("filter_history_enabled"))
            notifyChange([.contentFilter, .layout])
        }
    }
}
