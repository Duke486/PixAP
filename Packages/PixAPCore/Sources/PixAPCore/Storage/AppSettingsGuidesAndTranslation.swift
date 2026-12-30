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
        guard let groupId = StorageLocations.resolvedSharedAppGroupIdentifier else { return nil }
        return UserDefaults(suiteName: groupId)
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
        switch PixAPKeychainSupport.readDataOutcome(
            service: sauceNaoKeychainService,
            account: sauceNaoKeychainAccount
        ) {
        case .notFound:
            return .notFound
        case .failure(let status):
            return .failure(OSStatus(status))
        case .data(let data):
            guard let key = String(data: data, encoding: .utf8) else {
                return .failure(errSecDecode)
            }
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? .notFound : .value(trimmed)
        }
        #else
        return .notFound
        #endif
    }

    private static func writeKeychainSauceNaoKey(_ trimmed: String) -> Bool {
        #if canImport(Security)
        if trimmed.isEmpty {
            return PixAPKeychainSupport.deleteData(
                service: sauceNaoKeychainService,
                account: sauceNaoKeychainAccount
            )
        }
        return PixAPKeychainSupport.writeData(
            Data(trimmed.utf8),
            service: sauceNaoKeychainService,
            account: sauceNaoKeychainAccount
        )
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

    // 用户决策：移除全平台画流列宽滑块与预览条；Mac 默认自适应（内置 250pt 卡片参考宽，可选 2~6 或自适应，上限 6 列）；
    // iPad 自适应内置 220pt 卡片参考宽（竖屏上限 4 列，横屏上限 6 列）；手机禁用自适应（仅可选数字 2~4 列）。
    public static var defaultCrossAdaptForPlatform: Bool {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return true
        #else
        return false
        #endif
    }

    public static var defaultAdaptWidthForPlatform: Int {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return Int(macAdaptiveColumnWidth)
        #else
        return Int(padAdaptiveColumnWidth)
        #endif
    }

    public static let macAdaptiveColumnWidth: Double = 250
    public static let padAdaptiveColumnWidth: Double = 220
    public static let macMaxArtworkColumns = 6
    public static let padPortraitMaxArtworkColumns = 4
    public static let padLandscapeMaxArtworkColumns = 6

    public static func resolveEffectiveColumnsForPlatform(
        isPad: Bool,
        isLandscape: Bool,
        containerWidth: Double,
        adapt: Bool,
        fixedCount: Int
    ) -> Int {
        #if targetEnvironment(macCatalyst) || os(macOS)
        return resolveEffectiveColumns(
            isMac: true,
            isPad: true,
            isLandscape: isLandscape,
            containerWidth: containerWidth,
            adapt: adapt,
            fixedCount: fixedCount
        )
        #else
        return resolveEffectiveColumns(
            isMac: false,
            isPad: isPad,
            isLandscape: isLandscape,
            containerWidth: containerWidth,
            adapt: adapt,
            fixedCount: fixedCount
        )
        #endif
    }

    public static func resolveEffectiveColumns(
        isMac: Bool,
        isPad: Bool,
        isLandscape: Bool,
        containerWidth: Double,
        adapt: Bool,
        fixedCount: Int
    ) -> Int {
        if !isMac && !isPad {
            // 手机禁用自适应，仅按数字列数渲染。
            return min(4, max(2, fixedCount))
        }
        let maxCols = isMac ? macMaxArtworkColumns : (isLandscape ? padLandscapeMaxArtworkColumns : padPortraitMaxArtworkColumns)
        if adapt {
            let presetWidth = isMac ? macAdaptiveColumnWidth : padAdaptiveColumnWidth
            let raw = Int(floor(containerWidth / max(50, presetWidth)))
            return min(maxCols, max(2, raw))
        }
        return min(maxCols, max(2, fixedCount))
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

    /// 用户决策：屏蔽设置新增「过滤垃圾内容」（默认关闭），作用于作品流与评论区。
    public var filterJunkContentEnabled: Bool {
        get { defaults.bool(forKey: k("filter_junk_content_enabled")) }
        set {
            guard newValue != filterJunkContentEnabled else { return }
            defaults.set(newValue, forKey: k("filter_junk_content_enabled"))
            notifyChange([.contentFilter, .layout])
        }
    }

    /// 用户决策：屏蔽设置新增「过滤攻击内容」（默认关闭），仅作用于评论区。
    public var filterOffensiveContentEnabled: Bool {
        get { defaults.bool(forKey: k("filter_offensive_content_enabled")) }
        set {
            guard newValue != filterOffensiveContentEnabled else { return }
            defaults.set(newValue, forKey: k("filter_offensive_content_enabled"))
            notifyChange([.contentFilter, .layout])
        }
    }

    /// 用户决策：屏蔽设置新增「使用 AI 过滤引擎」（默认关闭）。
    /// 当 AI 翻译未开启/未配置完整，或上面两个过滤开关都未开启时，UI 呈灰态且运行时强制视为禁用（保留存储值）。
    public var aiFilterEngineEnabled: Bool {
        get { defaults.bool(forKey: k("ai_filter_engine_enabled")) }
        set {
            guard newValue != aiFilterEngineEnabled else { return }
            defaults.set(newValue, forKey: k("ai_filter_engine_enabled"))
            notifyChange([.contentFilter, .layout])
        }
    }

    public func isAIFilterEngineAvailable(
        translationSnapshot: TranslationConfigSnapshot
    ) -> Bool {
        translationSnapshot.isRemoteAIConfiguredForFilter
            && (filterJunkContentEnabled || filterOffensiveContentEnabled)
    }

    /// Runtime effective state: grayed-out / unavailable ALWAYS evaluates to `false` regardless of stored Bool.
    public func isAIFilterEngineEffectivelyEnabled(
        translationSnapshot: TranslationConfigSnapshot
    ) -> Bool {
        aiFilterEngineEnabled && isAIFilterEngineAvailable(translationSnapshot: translationSnapshot)
    }

    /// 用户决策：偏好设置新增「图片避让状态栏」开关（默认关闭，同时适用于 iPhone 与 iPad）；
    /// 关闭时保持横图避让、竖图全屏贴顶以保留氛围感，开启后竖图与漫画顶部也保留状态栏安全区。
    public var detailArtworkAvoidStatusBar: Bool {
        get { defaults.bool(forKey: k("detail_artwork_avoid_status_bar")) }
        set {
            guard newValue != detailArtworkAvoidStatusBar else { return }
            defaults.set(newValue, forKey: k("detail_artwork_avoid_status_bar"))
            notifyChange(.layout)
        }
    }

    /// 用户决策：偏好设置新增单个「长按作品直接下载」开关（默认关闭）；开启后作品卡片长按下载全部图片，
    /// 作品详情页作品图与大图查看器长按下载当前单张图片，同时停用原有长按菜单。
    public var longPressDirectDownload: Bool {
        get {
            #if targetEnvironment(macCatalyst)
            // Mac Catalyst 端复用 UIKit 长按菜单且偏好设置隐藏该开关，避免导入 iOS 备份时禁用鼠标右键菜单。
            return false
            #else
            return defaults.bool(forKey: k("long_press_direct_download"))
            #endif
        }
        set {
            #if targetEnvironment(macCatalyst)
            guard newValue != defaults.bool(forKey: k("long_press_direct_download")) else { return }
            defaults.set(newValue, forKey: k("long_press_direct_download"))
            #else
            guard newValue != longPressDirectDownload else { return }
            defaults.set(newValue, forKey: k("long_press_direct_download"))
            notifyChange(.other)
            #endif
        }
    }

    /// 用户决策：偏好设置新增「保存图片时写入作品信息」开关（默认开启），开启后将勾选并排序后的作品信息无损写入相册说明元数据。
    public var saveImageEmbedMetadata: Bool {
        get {
            let key = k("save_image_embed_metadata")
            guard defaults.object(forKey: key) != nil else { return true }
            return defaults.bool(forKey: key)
        }
        set {
            let key = k("save_image_embed_metadata")
            if defaults.object(forKey: key) != nil && defaults.bool(forKey: key) == newValue { return }
            defaults.set(newValue, forKey: key)
            notifyChange(.other)
        }
    }

    public var saveImageMetadataFieldOrder: [ImageMetadataField] {
        get {
            ImageMetadataField.normalizedOrder(
                from: defaults.stringArray(forKey: k("save_image_metadata_order"))
            )
        }
        set {
            let normalized = ImageMetadataField.normalizedOrder(from: newValue.map(\.rawValue))
            let raw = normalized.map(\.rawValue)
            if defaults.stringArray(forKey: k("save_image_metadata_order")) == raw { return }
            defaults.set(raw, forKey: k("save_image_metadata_order"))
            notifyChange(.other)
        }
    }

    public var saveImageMetadataEnabledFields: Set<ImageMetadataField> {
        get {
            guard let stored = defaults.stringArray(forKey: k("save_image_metadata_enabled")) else {
                return Set(ImageMetadataField.defaultEnabled)
            }
            return Set(stored.compactMap(ImageMetadataField.init(rawValue:)))
        }
        set {
            let orderedRaw = ImageMetadataField.defaultOrder
                .filter { newValue.contains($0) }
                .map(\.rawValue)
            if defaults.stringArray(forKey: k("save_image_metadata_enabled")) == orderedRaw { return }
            defaults.set(orderedRaw, forKey: k("save_image_metadata_enabled"))
            notifyChange(.other)
        }
    }

    public var orderedEnabledImageMetadataFields: [ImageMetadataField] {
        let enabled = saveImageMetadataEnabledFields
        return saveImageMetadataFieldOrder.filter { enabled.contains($0) }
    }

    internal func applyIssue67BackupFields(from full: FullSettingsBackupPayload) {
        if let avoidStatusBar = full.detailArtworkAvoidStatusBar { detailArtworkAvoidStatusBar = avoidStatusBar }
        if let directDownload = full.longPressDirectDownload { longPressDirectDownload = directDownload }
        if let embedMeta = full.saveImageEmbedMetadata { saveImageEmbedMetadata = embedMeta }
        if let metaOrder = full.saveImageMetadataFieldOrder {
            saveImageMetadataFieldOrder = ImageMetadataField.normalizedOrder(from: metaOrder)
        }
        if let metaEnabled = full.saveImageMetadataEnabledFields {
            saveImageMetadataEnabledFields = Set(metaEnabled.compactMap(ImageMetadataField.init(rawValue:)))
        }
    }
}
