import Foundation
import os
#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

public extension NotificationCenter {
    /// Ensures notifications observed by `@MainActor` UIKit/SwiftUI selectors are always
    /// delivered on the main thread, preventing Swift concurrency main-actor assertion
    /// crashes when posted from background actors (e.g. `AuthSessionManager`).
    func postOnMain(
        name: Notification.Name,
        object: Any? = nil,
        userInfo: [AnyHashable: Any]? = nil
    ) {
        if Thread.isMainThread {
            post(name: name, object: object, userInfo: userInfo)
        } else {
            DispatchQueue.main.async {
                self.post(name: name, object: object, userInfo: userInfo)
            }
        }
    }
}

public extension Notification.Name {
    static let pixapSettingsDidChange = Notification.Name("com.duke486.pixap.settingsDidChange")
    static let pixapAccountDidChange = Notification.Name("com.duke486.pixap.accountDidChange")
    static let pixapMuteDidChange = Notification.Name("com.duke486.pixap.muteDidChange")
    static let pixapBrowsingStatsDidChange = Notification.Name("com.duke486.pixap.browsingStatsDidChange")
    static let pixapIllustBookmarkDidChange = Notification.Name("com.duke486.pixap.illustBookmarkDidChange")
    static let pixapDemoModeRestartRequested = Notification.Name("com.duke486.pixap.demoModeRestartRequested")
}

/// Categorizes which domain of `AppSettingsStore` changed so UI observers can update
/// local layout/appearance without triggering unnecessary Pixiv API network refetches.
public struct AppSettingsChangeCategory: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let appearance    = AppSettingsChangeCategory(rawValue: 1 << 0)
    public static let layout        = AppSettingsChangeCategory(rawValue: 1 << 1)
    public static let language      = AppSettingsChangeCategory(rawValue: 1 << 2)
    public static let network       = AppSettingsChangeCategory(rawValue: 1 << 3)
    public static let contentFilter = AppSettingsChangeCategory(rawValue: 1 << 4)
    public static let rankingModes  = AppSettingsChangeCategory(rawValue: 1 << 5)
    public static let novelReader   = AppSettingsChangeCategory(rawValue: 1 << 6)
    public static let other         = AppSettingsChangeCategory(rawValue: 1 << 7)
    public static let storage       = AppSettingsChangeCategory(rawValue: 1 << 8)

    /// True only when a setting change can alter server-returned feed payloads or visibility filters.
    public var requiresFeedRefetch: Bool {
        !isDisjoint(with: [.language, .network, .contentFilter])
    }

    /// True when local grid columns, card badges, NSFW overlay style, or theme colors changed.
    public var requiresLayoutRefresh: Bool {
        !isDisjoint(with: [.layout, .appearance])
    }
}

// 用户决策：移除已失效的旧版连接模式，仅保留「普通模式」与实验性「兼容模式」。
public enum NetworkMode: String, Codable, CaseIterable, Sendable {
    case standard = "standard"
    case ech = "ech"

    public static let selectableValues: [NetworkMode] = [.standard, .ech]

    public var usesCompatibleConnection: Bool { self == .ech }
    public var allowsImageSource: Bool { self == .ech }
}

public enum NsfwDisplayMode: String, Codable, CaseIterable, Sendable {
    case mask = "mask"
    case replace = "replace"
    case show = "show"
}

/// 用户决策：移除「仅显示」选项，老用户旧配置或旧备份中的 `"only"` 自动归一化为 `.show`。
public enum ContentFilterRule: String, Codable, CaseIterable, Sendable {
    case show = "show", mask = "mask", replace = "replace", hide = "hide"
    public static func fromPersistedRawValue(_ raw: String) -> ContentFilterRule? { raw == "only" ? .show : ContentFilterRule(rawValue: raw) }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer(); let raw = try c.decode(String.self)
        guard let mapped = Self.fromPersistedRawValue(raw) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Invalid ContentFilterRule: \(raw)")
        }
        self = mapped
    }
}

// 用户决策：屏蔽页新增「桌面小组件」独立三档 NSFW 策略，默认永不显示 NSFW（推荐），可选允许 R-18 或允许 R-18 怪诞。
public enum WidgetNsfwPolicy: String, Codable, CaseIterable, Sendable {
    case never = "never"
    case allowR18 = "allow_r18"
    case allowR18G = "allow_r18g"
}

// 用户决策：检查更新频率支持「每次启动 / 六小时 / 一天 / 一周 / 永不」，默认六小时。
public enum UpdateCheckFrequency: String, Codable, CaseIterable, Sendable {
    case everyLaunch = "every_launch"
    case sixHours = "six_hours"
    case oneDay = "one_day"
    case oneWeek = "one_week"
    case never = "never"

    public var intervalSeconds: TimeInterval? {
        switch self {
        case .everyLaunch: return 0
        case .sixHours: return 6 * 3600
        case .oneDay: return 24 * 3600
        case .oneWeek: return 7 * 24 * 3600
        case .never: return nil
        }
    }

    public func shouldCheckOnLaunch(
        lastCheckAt: Date?,
        now: Date = Date(),
        isColdLaunch: Bool
    ) -> Bool {
        switch self {
        case .never:
            return false
        case .everyLaunch:
            return isColdLaunch
        case .sixHours, .oneDay, .oneWeek:
            guard let interval = intervalSeconds else { return false }
            guard let lastCheckAt else { return true }
            let elapsed = now.timeIntervalSince(lastCheckAt)
            return elapsed < 0 || elapsed >= interval
        }
    }
}

/// Evaluated display decision for an artwork under active content filter rules.
public enum ContentFilterDecision: String, Codable, Equatable, Sendable {
    case show = "show"
    case mask = "mask"
    case replace = "replace"
    case hide = "hide"
}

public enum AppLanguage: Int, Codable, CaseIterable, Sendable {
    case enUS = 0
    case zhCN = 1
    case zhTW = 2
    case ja = 3
    case ko = 4

    public var acceptLanguage: String {
        switch self {
        case .enUS: return "en-US"
        case .zhCN: return "zh-CN"
        case .zhTW: return "zh-TW"
        case .ja: return "ja"
        case .ko: return "ko"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .enUS: return "en_US"
        case .zhCN: return "zh_Hans"
        case .zhTW: return "zh_Hant"
        case .ja: return "ja_JP"
        case .ko: return "ko_KR"
        }
    }

    public var displayName: String {
        switch self {
        case .enUS: return "English"
        case .zhCN: return "简体中文"
        case .zhTW: return "繁體中文"
        case .ja: return "日本語"
        case .ko: return "한국어"
        }
    }

    public var pixivisionPathSegment: String {
        switch self {
        case .enUS: return "en"
        case .zhCN: return "zh"
        case .zhTW: return "zh-tw"
        case .ja: return "ja"
        case .ko: return "ko"
        }
    }
}

public struct SearchFilterPreferences: Equatable, Sendable {
    public var rememberSelection: Bool
    public var sort: String
    public var searchTarget: String
    public var ugoiraFilter: Int
    public var searchAIType: Int

    public init(
        rememberSelection: Bool = false,
        sort: String = "date_desc",
        searchTarget: String = "partial_match_for_tags",
        ugoiraFilter: Int = 0,
        searchAIType: Int = 0
    ) {
        self.rememberSelection = rememberSelection
        self.sort = sort
        self.searchTarget = searchTarget
        self.ugoiraFilter = ugoiraFilter
        self.searchAIType = searchAIType
    }
}

/// Unified `UserDefaults` settings store with strict live/demo prefix isolation:
/// - Live mode: `pixap.<key>`
/// - Demo mode: `pixap.demo.<key>`
/// - Global DemoMode flag: `pixap.demo_mode_enabled`
/// - Widget source mirror: App Group `group.com.duke486.pixez.ipad` key `widget_illust_type`
///
/// Includes a temporary 5-release compatibility layer (post-v2.3.7) that losslessly migrates
/// legacy `flutter.*` keys into `pixap.*` while preserving the original `flutter.*` keys untouched
/// so users can safely roll back to `<= v2.3.7`.
public final class AppSettingsStore: @unchecked Sendable {
    public static let livePrefix = "pixap."
    public static let demoPrefix = "pixap.demo."
    public static let demoEnabledKey = "pixap.demo_mode_enabled"

    // MARK: - Legacy `flutter.*` Migration Compatibility Layer (Remove 5 releases after v2.3.7)
    // 用户决策：将真实模式 UserDefaults 设置键统一规范为 `pixap.*`（全局演示开关为 `pixap.demo_mode_enabled`），
    // 升级时自动无损迁移旧 `flutter.*` 键且暂不删除旧键以兼容回退旧版（≤ v2.3.7）；
    // 在发版 5 个版本后（待 SideStore 5 版本回退窗口不再包含 ≤ v2.3.7）移除本兼容层，届时仅支持升级并清理旧键。
    public static let legacyLivePrefix = "flutter."
    public static let legacyDemoEnabledKey = "flutter.demo_mode_enabled"
    private static let legacyFlutterMigrationDoneKey = "pixap.settings.migrated_from_flutter_v2"
    private static let legacyMigrationLock = NSLock()
    private static let reservedPixAPSubnamespaces: [String] = [
        "demo.", "novel.reader.", "ai_tr.", "settings.",
    ]
    /// Explicit critical legacy key suffixes probed directly via `defaults.object(forKey:)` in addition to
    /// `persistentDomain` / `dictionaryRepresentation` enumeration, preventing any domain-enumeration edge case
    /// from losing OOBE completion, language, theme, network, or filter preferences on upgrade.
    private static let legacyCriticalRawKeys: [String] = [
        "account_select_num",
        "oobe_completed_steps",
        "guide_enable",
        "language_num",
        "theme_mode",
        "seed_color",
        "use_dynamic_color",
        "network_mode_app_api_pixiv_net",
        "network_mode_oauth_secure_pixiv_net",
        "network_mode",
        "disable_bypass_sni",
        "picture_source",
        "app_lock_enabled",
        "nsfw_mask",
        "browsing_stats_enabled",
        "browsing_stats_hide_r18",
        "browsing_stats_muted_tags",
        "nsfw_display_mode",
        "h_is_not_allow",
        "filter_rule_r18",
        "filter_rule_r18g",
        "filter_rule_spoiler",
        "filter_rule_ai",
        "cross_count",
        "h_cross_count",
        "cross_adapt",
        "h_cross_adapt",
        "cross_adapt_width",
        "h_cross_adapt_width",
        "pad_mode",
        "pad_portrait_two_column",
        "allow_phone_landscape",
        "welcome_page_type",
        "welcome_page_num",
        "mode_list",
        "book_tag_list",
        "artwork_right_edge_back",
        "swipe_change_artwork",
        "manga_zoom_rtl",
        "did_show_multi_page_jump_guide",
        "haptic_feedback",
        "picture_quality",
        "manga_quality",
        "feed_preview_quality",
        "image_cache_limit_mb",
        "update_check_frequency",
        "anonymous_usage_counting_enabled",
        "novel_font_size",
        "novel_line_spacing",
        "novel_font_family",
        "novel_reading_mode",
        "novel_page_turn_style",
    ]
    public static let defaultImageHost = "i.pximg.net"
    public static let customImageHostPlaceholder = "cdn.example.com"
    public static let defaultSaveFormat = "{illust_id}_p{part}"
    public static let defaultSeedColorARGB: Int = 0xFF42A5F5
    public static let imageCacheLimitPresetsMB: [Int] = [256, 512, 1024, 2048]
    public static let defaultImageCacheLimitMB: Int = 512

    public static let allRankingModeKeys: [String] = [
        "day", "day_male", "day_female", "week_original", "week_rookie",
        "week", "month", "day_ai", "day_r18_ai", "day_r18", "week_r18", "week_r18g"
    ]
    // 用户决策：演示模式排行页保留 R-18 分栏（内部键 `day_r18`）用于安全演示模糊/遮罩效果，UI 标题展示为「剧透」（不得出现 R18），图片仍从无害演示图库随机抽取。
    public static let demoRankingModeKeys: [String] = [
        "day", "day_male", "day_female", "week_original", "week_rookie",
        "week", "month", "day_ai", "day_r18"
    ]

    public let defaults: UserDefaults
    public let appGroupDefaults: UserDefaults?
    public let isDemoMode: Bool
    public let isPadDevice: Bool
    private let prefix: String
    private let lock = NSLock()
    private let notifySuppressionCount = OSAllocatedUnfairLock<Int>(initialState: 0)

    public init(
        defaults: UserDefaults = .standard,
        appGroupDefaults: UserDefaults? = AppSettingsStore.defaultAppGroupDefaults(),
        isDemoMode: Bool? = nil,
        isPadDevice: Bool = false
    ) {
        self.defaults = defaults
        self.appGroupDefaults = appGroupDefaults
        let demo = isDemoMode ?? Self.isDemoModeEnabled(defaults: defaults)
        self.isDemoMode = demo
        self.isPadDevice = isPadDevice
        self.prefix = demo ? Self.demoPrefix : Self.livePrefix
        if !demo {
            Self.migrateLegacyFlutterKeysIfNeeded(defaults: defaults)
        }
        runMigrationsIfNeeded()
        if demo {
            seedDemoDefaultsIfNeeded()
        }
    }

    public static let changeCategoryUserInfoKey = "category"

    public static func changeCategory(from notification: Notification) -> AppSettingsChangeCategory {
        if let raw = notification.userInfo?[changeCategoryUserInfoKey] as? Int {
            return AppSettingsChangeCategory(rawValue: raw)
        }
        return .other
    }

    func k(_ raw: String) -> String { prefix + raw }

    private func novelReaderKey(_ suffix: String) -> String {
        isDemoMode ? "pixap.demo.novel.reader.\(suffix)" : "pixap.novel.reader.\(suffix)"
    }

    func notifyChange(_ category: AppSettingsChangeCategory = .other) {
        guard notifySuppressionCount.withLock({ $0 == 0 }) else { return }
        NotificationCenter.default.postOnMain(
            name: .pixapSettingsDidChange,
            object: self,
            userInfo: [Self.changeCategoryUserInfoKey: category.rawValue]
        )
    }

    private func notifyBrowsingStatsChange() {
        guard notifySuppressionCount.withLock({ $0 == 0 }) else { return }
        NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange, object: self)
    }

    private func performBatchUpdate(_ body: () throws -> Void) rethrows {
        notifySuppressionCount.withLock { $0 += 1 }
        defer { notifySuppressionCount.withLock { $0 = max(0, $0 - 1) } }
        try body()
    }

    private static func deviceSupportsAppLock() -> Bool {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        var authError: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
        #else
        return false
        #endif
    }

    // MARK: - Demo Mode Toggle & Snapshot

    public static func isDemoModeEnabled(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: demoEnabledKey) != nil {
            return defaults.bool(forKey: demoEnabledKey)
        }
        // Compat fallback (remove 5 releases after v2.3.7): honor legacy `flutter.demo_mode_enabled`.
        if defaults.object(forKey: legacyDemoEnabledKey) != nil {
            return defaults.bool(forKey: legacyDemoEnabledKey)
        }
        return false
    }

    /// One-time lossless migration from legacy `flutter.*` keys into unified `pixap.*` keys.
    /// Preserves original `flutter.*` keys untouched during the 5-release compatibility window
    /// (after v2.3.7) so users rolling back to `<= v2.3.7` retain their pre-upgrade settings.
    ///
    /// Hardened against iOS App Prewarming / locked-device cold launches:
    /// - Serialized with `legacyMigrationLock`.
    /// - Inspects `persistentDomain` (for `.standard`), `dictionaryRepresentation()`, and explicit
    ///   direct `object(forKey:)` probes for critical keys (OOBE, language, theme, network, filters).
    /// - Only writes `legacyFlutterMigrationDoneKey = true` when legacy `flutter.*` keys are actually
    ///   observed, so an early launch before preferences are readable never permanently locks out migration.
    public static func migrateLegacyFlutterKeysIfNeeded(defaults: UserDefaults = .standard) {
        legacyMigrationLock.withLock {
            guard !defaults.bool(forKey: legacyFlutterMigrationDoneKey) else { return }

            var legacyEntries: [String: Any] = [:]

            if defaults === UserDefaults.standard,
               let bundleID = Bundle.main.bundleIdentifier,
               let persistent = defaults.persistentDomain(forName: bundleID) {
                for (key, value) in persistent where key.hasPrefix(legacyLivePrefix) {
                    legacyEntries[key] = value
                }
            }

            for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(legacyLivePrefix) {
                if legacyEntries[key] == nil {
                    legacyEntries[key] = value
                }
            }

            if let demoVal = defaults.object(forKey: legacyDemoEnabledKey),
               legacyEntries[legacyDemoEnabledKey] == nil {
                legacyEntries[legacyDemoEnabledKey] = demoVal
            }
            for raw in legacyCriticalRawKeys {
                let legacyKey = legacyLivePrefix + raw
                if legacyEntries[legacyKey] == nil,
                   let val = defaults.object(forKey: legacyKey) {
                    legacyEntries[legacyKey] = val
                }
            }

            guard !legacyEntries.isEmpty else {
                // Do not set the permanent done marker when zero `flutter.*` keys were observed;
                // avoids locking out migration if iOS prewarmed the process before preferences loaded.
                return
            }

            for (key, value) in legacyEntries {
                guard !(value is NSNull) else { continue }
                if key == legacyDemoEnabledKey {
                    if defaults.object(forKey: demoEnabledKey) == nil {
                        defaults.set(value, forKey: demoEnabledKey)
                    }
                    continue
                }
                let suffix = String(key.dropFirst(legacyLivePrefix.count))
                guard !suffix.isEmpty,
                      !reservedPixAPSubnamespaces.contains(where: { suffix.hasPrefix($0) }) else {
                    continue
                }
                let targetKey = livePrefix + suffix
                if defaults.object(forKey: targetKey) == nil {
                    defaults.set(value, forKey: targetKey)
                }
            }
            defaults.set(true, forKey: legacyFlutterMigrationDoneKey)
        }
    }

    /// Copies display preferences from `pixap.*` (with legacy `flutter.*` fallback) to `pixap.demo.*`
    /// when entering DemoMode (preserving real settings untouched) and updates `pixap.demo_mode_enabled`.
    public static func setDemoModeEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        if enabled {
            for name in ["language_num", "cross_count", "h_cross_count", "theme_mode"] {
                if let val = defaults.object(forKey: livePrefix + name) ?? defaults.object(forKey: legacyLivePrefix + name) {
                    defaults.set(val, forKey: demoPrefix + name)
                }
            }
            // 用户决策：演示模式下自动同步启用无害本地演示统计，不影响真实模式的统计开关状态。
            if defaults.object(forKey: demoPrefix + "browsing_stats_enabled") == nil {
                defaults.set(true, forKey: demoPrefix + "browsing_stats_enabled")
            }
        }
        defaults.set(enabled, forKey: demoEnabledKey)
        // Compat rollback guard (remove 5 releases after v2.3.7): only mirror back if the legacy key
        // already exists, so rolling back to <= v2.3.7 won't trap a user in stale DemoMode.
        if defaults.object(forKey: legacyDemoEnabledKey) != nil {
            defaults.set(enabled, forKey: legacyDemoEnabledKey)
        }
        NotificationCenter.default.postOnMain(name: .pixapDemoModeRestartRequested, object: enabled)
    }

    // MARK: - Migrations (1:1 parity with `UserSetting`)

    private func runMigrationsIfNeeded() {
        lock.withLock {
            let hadPreV3 = detectPreExistingInstallationBeforeMigrationsUnlocked(legacyMigrationDoneKey: Self.legacyFlutterMigrationDoneKey)
            // 1) Network mode migration from legacy `network_mode` / `disable_bypass_sni` / removed `compat`
            // 用户决策：老版本持久化为 compat 的用户升级后自动切换为 standard（普通模式），并将 OAuth 与 API 网络模式统一为同一配置。
            let apiKey = k("network_mode_app_api_pixiv_net")
            let oauthKey = k("network_mode_oauth_secure_pixiv_net")
            let existingAPI = defaults.string(forKey: apiKey)
            let existingOAuth = defaults.string(forKey: oauthKey)
            let legacyMode = defaults.string(forKey: k("network_mode"))
            let hasLegacyDisableBypass = defaults.object(forKey: k("disable_bypass_sni")) != nil

            let resolvedMode: NetworkMode
            if let existingAPI {
                resolvedMode = NetworkMode(rawValue: existingAPI) ?? .standard
            } else if let legacyMode {
                resolvedMode = NetworkMode(rawValue: legacyMode) ?? .standard
            } else if hasLegacyDisableBypass {
                let disabled = defaults.bool(forKey: k("disable_bypass_sni"))
                resolvedMode = disabled ? .standard : .ech
            } else if let existingOAuth {
                resolvedMode = NetworkMode(rawValue: existingOAuth) ?? .standard
            } else {
                resolvedMode = .standard
            }

            if existingAPI != resolvedMode.rawValue {
                defaults.set(resolvedMode.rawValue, forKey: apiKey)
            }
            if existingOAuth != resolvedMode.rawValue {
                defaults.set(resolvedMode.rawValue, forKey: oauthKey)
            }
            if legacyMode != nil {
                defaults.removeObject(forKey: k("network_mode"))
            }
            if hasLegacyDisableBypass {
                defaults.removeObject(forKey: k("disable_bypass_sni"))
            }

            // 2) Welcome page normalization
            if let legacyNum = defaults.object(forKey: k("welcome_page_num")) as? Int,
               defaults.string(forKey: k("welcome_page_type")) == nil {
                let mapped: String
                switch legacyNum {
                case 1: mapped = "rank"
                case 2: mapped = "quick_view"
                case 3: mapped = "search"
                default: mapped = "home"
                }
                defaults.set(mapped, forKey: k("welcome_page_type"))
                defaults.removeObject(forKey: k("welcome_page_num"))
                defaults.removeObject(forKey: k("welcome_page_num_ios_migration_v2"))
            }

            // 3) Seed independent R-18 / R-18G rules once from legacy `nsfw_display_mode` / `h_is_not_allow`
            // so subsequent edits to `r18FilterRule` (which still mirror `nsfw_display_mode`) never alter `r18gFilterRule`.
            // 用户决策：全新安装默认 r18FilterRule = .mask、r18gFilterRule = .hide；老用户已有配置或旧键迁移不受影响。
            let hasLegacyNsfwSetting = defaults.string(forKey: k("nsfw_display_mode")) != nil
                || defaults.object(forKey: k("h_is_not_allow")) != nil
            if defaults.string(forKey: k("filter_rule_r18")) == nil
                || defaults.string(forKey: k("filter_rule_r18g")) == nil {
                let legacyRule: ContentFilterRule
                switch nsfwDisplayModeUnlocked() {
                case .mask: legacyRule = .mask
                case .replace: legacyRule = .replace
                case .show: legacyRule = .show
                }
                if defaults.string(forKey: k("filter_rule_r18")) == nil {
                    defaults.set(legacyRule.rawValue, forKey: k("filter_rule_r18"))
                }
                if defaults.string(forKey: k("filter_rule_r18g")) == nil {
                    let initialR18G: ContentFilterRule = hasLegacyNsfwSetting ? legacyRule : .hide
                    defaults.set(initialR18G.rawValue, forKey: k("filter_rule_r18g"))
                }
            }

            // 4) Migrate legacy `"only"` (仅显示) content-filter rules to `.show` (正常显示).
            for filterKey in ["filter_rule_r18", "filter_rule_r18g", "filter_rule_spoiler", "filter_rule_ai"] where defaults.string(forKey: k(filterKey)) == "only" {
                defaults.set(ContentFilterRule.show.rawValue, forKey: k(filterKey))
                if filterKey == "filter_rule_r18" { defaults.set(NsfwDisplayMode.show.rawValue, forKey: k("nsfw_display_mode")) }
            }
            runV3MigrationsUnlocked(hadPreExistingInstallation: hadPreV3)
        }
    }

    private func seedDemoDefaultsIfNeeded() {
        lock.withLock {
            if !defaults.bool(forKey: k("demo_rank_seeded")) {
                defaults.set(Self.demoRankingModeKeys, forKey: k("mode_list"))
                defaults.set(true, forKey: k("demo_rank_seeded"))
                defaults.set(true, forKey: k("demo_rank_spoiler_seeded"))
            } else if !defaults.bool(forKey: k("demo_rank_spoiler_seeded")) {
                var stored = defaults.stringArray(forKey: k("mode_list")) ?? []
                if stored.isEmpty {
                    stored = Self.demoRankingModeKeys
                } else if !stored.contains("day_r18") {
                    stored.append("day_r18")
                }
                defaults.set(stored, forKey: k("mode_list"))
                defaults.set(true, forKey: k("demo_rank_spoiler_seeded"))
            }
        }
    }

    // MARK: - Typed Settings Properties

    public var languageNum: Int {
        get {
            guard defaults.object(forKey: k("language_num")) != nil else { return AppLanguage.zhCN.rawValue }
            let v = defaults.integer(forKey: k("language_num"))
            return (0...4).contains(v) ? v : AppLanguage.zhCN.rawValue
        }
        set {
            let clamped = min(max(0, newValue), 4)
            guard clamped != languageNum else { return }
            defaults.set(clamped, forKey: k("language_num"))
            notifyChange(.language)
        }
    }

    public var language: AppLanguage {
        get { AppLanguage(rawValue: languageNum) ?? .zhCN }
        set { languageNum = newValue.rawValue }
    }

    public var welcomePageType: String {
        get {
            let raw = defaults.string(forKey: k("welcome_page_type")) ?? "home"
            switch raw {
            case "home", "rank", "quick_view", "search": return raw
            case "news", "bookmark", "followed": return "quick_view"
            default: return "home"
            }
        }
        set {
            guard newValue != welcomePageType else { return }
            defaults.set(newValue, forKey: k("welcome_page_type"))
            notifyChange(.other)
        }
    }

    // 用户决策：「启动时打开」通过单设置项多层级下拉菜单同时支持一级页签与速览/首页默认子页选择。
    public var welcomeQuickViewTab: String {
        get {
            if let raw = defaults.string(forKey: k("welcome_quick_view_tab")) {
                switch raw {
                case "bookmark", "activity", "watchlist", "following": return raw
                default: return "bookmark"
                }
            }
            switch defaults.string(forKey: k("welcome_page_type")) {
            case "news": return "activity"
            case "followed": return "following"
            default: return "bookmark"
            }
        }
        set {
            let normalized: String
            switch newValue {
            case "bookmark", "activity", "watchlist", "following": normalized = newValue
            default: normalized = "bookmark"
            }
            guard normalized != defaults.string(forKey: k("welcome_quick_view_tab")) else { return }
            defaults.set(normalized, forKey: k("welcome_quick_view_tab"))
            notifyChange(.other)
        }
    }

    public var welcomeHomeFeedMode: String {
        get {
            let raw = defaults.string(forKey: k("welcome_home_feed_mode")) ?? "recommended"
            switch raw {
            case "recommended", "newest_illust", "newest_manga", "mypixiv": return raw
            default: return "recommended"
            }
        }
        set {
            let normalized: String
            switch newValue {
            case "recommended", "newest_illust", "newest_manga", "mypixiv": normalized = newValue
            default: normalized = "recommended"
            }
            guard normalized != welcomeHomeFeedMode else { return }
            defaults.set(normalized, forKey: k("welcome_home_feed_mode"))
            notifyChange(.other)
        }
    }

    public var welcomeTabIndex: Int {
        switch welcomePageType {
        case "rank": return 1
        case "quick_view": return 2
        case "search": return 3
        default: return 0
        }
    }

    public var zoomQuality: Int {
        get { defaults.object(forKey: k("zoom_quality")) != nil ? defaults.integer(forKey: k("zoom_quality")) : 1 }
        set {
            guard newValue != zoomQuality else { return }
            defaults.set(newValue, forKey: k("zoom_quality"))
            notifyChange(.other)
        }
    }

    public var feedPreviewQuality: Int {
        get { defaults.object(forKey: k("feed_preview_quality")) != nil ? defaults.integer(forKey: k("feed_preview_quality")) : 1 }
        set {
            guard newValue != feedPreviewQuality else { return }
            defaults.set(newValue, forKey: k("feed_preview_quality"))
            notifyChange(.layout)
        }
    }

    public var pictureQuality: Int {
        get { defaults.object(forKey: k("picture_quality")) != nil ? defaults.integer(forKey: k("picture_quality")) : 2 }
        set {
            guard newValue != pictureQuality else { return }
            defaults.set(newValue, forKey: k("picture_quality"))
            notifyChange(.other)
        }
    }

    public var mangaQuality: Int {
        get { defaults.object(forKey: k("manga_quality")) != nil ? defaults.integer(forKey: k("manga_quality")) : 2 }
        set {
            guard newValue != mangaQuality else { return }
            defaults.set(newValue, forKey: k("manga_quality"))
            notifyChange(.other)
        }
    }

    public var crossCount: Int {
        get {
            if defaults.object(forKey: k("cross_count")) != nil {
                return max(1, defaults.integer(forKey: k("cross_count")))
            }
            return isPadDevice ? 3 : 2
        }
        set {
            let clamped = max(1, newValue)
            guard clamped != crossCount else { return }
            defaults.set(clamped, forKey: k("cross_count"))
            notifyChange(.layout)
        }
    }

    public var hCrossCount: Int {
        get {
            if defaults.object(forKey: k("h_cross_count")) != nil {
                return max(1, defaults.integer(forKey: k("h_cross_count")))
            }
            return isPadDevice ? 4 : 3
        }
        set {
            let clamped = max(1, newValue)
            guard clamped != hCrossCount else { return }
            defaults.set(clamped, forKey: k("h_cross_count"))
            notifyChange(.layout)
        }
    }

    public var crossAdapt: Bool {
        get { defaults.object(forKey: k("cross_adapt")) != nil ? defaults.bool(forKey: k("cross_adapt")) : Self.defaultCrossAdaptForPlatform }
        set {
            guard newValue != crossAdapt else { return }
            defaults.set(newValue, forKey: k("cross_adapt"))
            notifyChange(.layout)
        }
    }

    public var crossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("cross_adapt_width")) != nil else { return Self.defaultAdaptWidthForPlatform }
            return min(max(defaults.integer(forKey: k("cross_adapt_width")), 50), 2160)
        }
        set {
            let clamped = min(max(newValue, 50), 2160)
            guard clamped != crossAdaptWidth else { return }
            defaults.set(clamped, forKey: k("cross_adapt_width"))
            notifyChange(.layout)
        }
    }

    public var hCrossAdapt: Bool {
        get { defaults.object(forKey: k("h_cross_adapt")) != nil ? defaults.bool(forKey: k("h_cross_adapt")) : Self.defaultCrossAdaptForPlatform }
        set {
            guard newValue != hCrossAdapt else { return }
            defaults.set(newValue, forKey: k("h_cross_adapt"))
            notifyChange(.layout)
        }
    }

    public var hCrossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("h_cross_adapt_width")) != nil else { return Self.defaultAdaptWidthForPlatform }
            return min(max(defaults.integer(forKey: k("h_cross_adapt_width")), 50), 2160)
        }
        set {
            let clamped = min(max(newValue, 50), 2160)
            guard clamped != hCrossAdaptWidth else { return }
            defaults.set(clamped, forKey: k("h_cross_adapt_width"))
            notifyChange(.layout)
        }
    }

    public func resolvedCrossCount(preferPadDefaults: Bool? = nil) -> Int {
        defaults.object(forKey: k("cross_count")) != nil ? max(1, crossCount) : ((preferPadDefaults ?? isPadDevice) ? 3 : 2)
    }
    public func resolvedHCrossCount(preferPadDefaults: Bool? = nil) -> Int {
        defaults.object(forKey: k("h_cross_count")) != nil ? max(1, hCrossCount) : ((preferPadDefaults ?? isPadDevice) ? 4 : 3)
    }
    public func effectiveColumns(isLandscape: Bool, containerWidth: Double, preferPadDefaults: Bool? = nil) -> Int {
        let fixed = isLandscape ? resolvedHCrossCount(preferPadDefaults: preferPadDefaults) : resolvedCrossCount(preferPadDefaults: preferPadDefaults)
        return Self.resolveEffectiveColumnsForPlatform(isPad: preferPadDefaults ?? isPadDevice, isLandscape: isLandscape, containerWidth: containerWidth, adapt: isLandscape ? hCrossAdapt : crossAdapt, fixedCount: fixed)
    }

    // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），深色模式默认 OLED 纯黑（#000000），不做独立的 AMOLED 开关。
    public var themeMode: Int {
        get { defaults.integer(forKey: k("theme_mode")) }
        set {
            let clamped = min(max(0, newValue), 2)
            guard clamped != themeMode else { return }
            defaults.set(clamped, forKey: k("theme_mode"))
            notifyChange(.appearance)
        }
    }

    public var seedColorARGB: Int {
        get {
            guard defaults.object(forKey: k("seed_color")) != nil else { return Self.defaultSeedColorARGB }
            return defaults.integer(forKey: k("seed_color"))
        }
        set {
            guard newValue != seedColorARGB else { return }
            defaults.set(newValue, forKey: k("seed_color"))
            notifyChange(.appearance)
        }
    }

    public var isTopMode: Bool {
        get { defaults.bool(forKey: k("is_top_mode")) }
        set {
            guard newValue != isTopMode else { return }
            defaults.set(newValue, forKey: k("is_top_mode"))
            notifyChange(.layout)
        }
    }

    // 用户决策：iPad 横屏始终双栏，竖屏状态作品布局提供单栏 / 双栏选项，默认双栏。
    public var padPortraitTwoColumn: Bool {
        get {
            let key = k("pad_portrait_two_column")
            if defaults.object(forKey: key) == nil { return true }
            return defaults.bool(forKey: key)
        }
        set {
            guard newValue != padPortraitTwoColumn else { return }
            defaults.set(newValue, forKey: k("pad_portrait_two_column"))
            notifyChange(.layout)
        }
    }

    // 用户决策：iPhone 竖屏始终单栏，通过「允许横屏浏览」开关控制是否允许横屏（开启后横屏为双栏）。
    public var allowPhoneLandscape: Bool {
        get { defaults.bool(forKey: k("allow_phone_landscape")) }
        set {
            guard newValue != allowPhoneLandscape else { return }
            defaults.set(newValue, forKey: k("allow_phone_landscape"))
            notifyChange(.layout)
        }
    }

    // MARK: - Network Settings

    // 用户决策：OAuth 与 API 网络模式统一合并为一套选择，写入时同步持久化两键，避免用户误配导致登录 403。
    public var networkMode: NetworkMode {
        get {
            lock.withLock {
                NetworkMode(rawValue: defaults.string(forKey: k("network_mode_app_api_pixiv_net")) ?? "") ?? .standard
            }
        }
        set {
            let changed = lock.withLock { () -> Bool in
                let apiKey = k("network_mode_app_api_pixiv_net")
                let oauthKey = k("network_mode_oauth_secure_pixiv_net")
                let alreadySynced = defaults.string(forKey: apiKey) == newValue.rawValue
                    && defaults.string(forKey: oauthKey) == newValue.rawValue
                guard !alreadySynced else { return false }
                defaults.set(newValue.rawValue, forKey: apiKey)
                defaults.set(newValue.rawValue, forKey: oauthKey)
                return true
            }
            if changed {
                notifyChange(.network)
            }
        }
    }

    public var oauthNetworkMode: NetworkMode {
        get { networkMode }
        set { networkMode = newValue }
    }

    /// Normalizes a user-entered image host (stripping `https://` and trailing slashes, lowercasing the host)
    /// while rejecting inputs with whitespace, control characters, credentials, queries, or invalid hostnames.
    /// Returns `nil` when the input is non-empty and invalid.
    public static func normalizePictureSource(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Self.defaultImageHost }
        guard !trimmed.contains("\\"),
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }

        let explicitHTTP: Bool
        let candidate: String
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") {
            explicitHTTP = true
            candidate = trimmed
        } else if lower.hasPrefix("https://") {
            explicitHTTP = false
            candidate = trimmed
        } else if trimmed.contains("://") {
            return nil
        } else if trimmed.hasPrefix("//") {
            explicitHTTP = false
            candidate = "https:" + trimmed
        } else {
            explicitHTTP = false
            candidate = "https://" + trimmed
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let rawHost = components.host,
              !rawHost.isEmpty else {
            return nil
        }

        let host = rawHost.lowercased()
        guard Self.isValidPictureSourceHost(host) else {
            return nil
        }

        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let portSuffix = components.port.map { ":\($0)" } ?? ""
        let authorityAndPath = "\(host)\(portSuffix)\(path)"
        return explicitHTTP ? "http://\(authorityAndPath)" : authorityAndPath
    }

    private static func isValidPictureSourceHost(_ host: String) -> Bool {
        if host.hasPrefix("[") && host.hasSuffix("]") {
            let inner = host.dropFirst().dropLast()
            return !inner.isEmpty && inner.unicodeScalars.allSatisfy {
                ($0.value >= 0x30 && $0.value <= 0x39)
                    || ($0.value >= 0x61 && $0.value <= 0x66)
                    || $0 == ":" || $0 == "."
            }
        }
        guard !host.hasPrefix("."), !host.hasSuffix("."), !host.contains("..") else {
            return false
        }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63,
                  !label.hasPrefix("-"), !label.hasSuffix("-") else {
                return false
            }
            let validChars = label.unicodeScalars.allSatisfy {
                ($0.value >= 0x30 && $0.value <= 0x39)
                    || ($0.value >= 0x61 && $0.value <= 0x7A)
                    || $0 == "-"
            }
            guard validChars else { return false }
        }
        return true
    }

    public var rawPictureSource: String {
        get {
            let v = defaults.string(forKey: k("picture_source"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !v.isEmpty else { return Self.defaultImageHost }
            return Self.normalizePictureSource(v) ?? Self.defaultImageHost
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let resolved = trimmed.isEmpty ? Self.defaultImageHost : Self.normalizePictureSource(trimmed) else {
                return
            }
            guard resolved != rawPictureSource else { return }
            defaults.set(resolved, forKey: k("picture_source"))
            notifyChange(.network)
        }
    }

    public var effectivePictureSource: String {
        networkMode.allowsImageSource ? rawPictureSource : Self.defaultImageHost
    }

    public func hosterIP(for host: String) -> String? {
        defaults.string(forKey: k("h_hoster_\(host)"))
    }

    public func setHosterIP(_ ip: String?, for host: String) {
        if let ip, !ip.isEmpty {
            defaults.set(ip, forKey: k("h_hoster_\(host)"))
        } else {
            defaults.removeObject(forKey: k("h_hoster_\(host)"))
        }
    }

    // MARK: - NSFW & Privacy

    public var nsfwDisplayMode: NsfwDisplayMode {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("nsfw_display_mode")), let mode = NsfwDisplayMode(rawValue: raw) {
                    return mode
                }
                if defaults.object(forKey: k("h_is_not_allow")) != nil {
                    return defaults.bool(forKey: k("h_is_not_allow")) ? .replace : .show
                }
                return .mask
            }
        }
        set {
            let changed = lock.withLock { () -> Bool in
                let old = nsfwDisplayModeUnlocked()
                guard old != newValue else { return false }
                // 用户决策：演示模式严格隔离，仅写入当前模式前缀键 `k("nsfw_display_mode")`，严禁在 DemoMode 下写入真实模式键 `pixap.nsfw_display_mode`。
                defaults.set(newValue.rawValue, forKey: k("nsfw_display_mode"))
                defaults.set(newValue.rawValue, forKey: k("filter_rule_r18"))
                return true
            }
            if changed {
                notifyChange(.layout)
            }
        }
    }

    public var nsfwAppSwitcherMask: Bool {
        get { defaults.bool(forKey: k("nsfw_mask")) }
        set {
            guard newValue != nsfwAppSwitcherMask else { return }
            defaults.set(newValue, forKey: k("nsfw_mask"))
            notifyChange(.other)
        }
    }

    // MARK: - 4-Dimension Content Filtering (R-18, R-18G, Spoiler, AI)

    public var r18FilterRule: ContentFilterRule {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("filter_rule_r18")),
                   let rule = ContentFilterRule.fromPersistedRawValue(raw) {
                    return rule
                }
                // Migrate smoothly from legacy `nsfwDisplayMode`
                switch nsfwDisplayModeUnlocked() {
                case .mask: return .mask
                case .replace: return .replace
                case .show: return .show
                }
            }
        }
        set {
            let changed = lock.withLock { () -> Bool in
                let old = r18FilterRuleUnlocked()
                guard old != newValue else { return false }
                defaults.set(newValue.rawValue, forKey: k("filter_rule_r18"))
                let mirroredMode: NsfwDisplayMode
                switch newValue {
                case .mask:
                    mirroredMode = .mask
                case .replace, .hide:
                    mirroredMode = .replace
                case .show:
                    mirroredMode = .show
                }
                // 用户决策：演示模式严格隔离，仅写入当前模式前缀键 `k("nsfw_display_mode")`，严禁在 DemoMode 下写入真实模式键 `pixap.nsfw_display_mode`。
                defaults.set(mirroredMode.rawValue, forKey: k("nsfw_display_mode"))
                return true
            }
            if changed {
                notifyChange([.contentFilter, .layout])
            }
        }
    }

    public var r18gFilterRule: ContentFilterRule {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("filter_rule_r18g")),
                   let rule = ContentFilterRule.fromPersistedRawValue(raw) {
                    return rule
                }
                return .hide
            }
        }
        set {
            guard newValue != r18gFilterRule else { return }
            lock.withLock {
                defaults.set(newValue.rawValue, forKey: k("filter_rule_r18g"))
            }
            notifyChange([.contentFilter, .layout])
        }
    }

    public var spoilerFilterRule: ContentFilterRule {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("filter_rule_spoiler")),
                   let rule = ContentFilterRule.fromPersistedRawValue(raw) {
                    return rule
                }
                return .show
            }
        }
        set {
            guard newValue != spoilerFilterRule else { return }
            lock.withLock {
                defaults.set(newValue.rawValue, forKey: k("filter_rule_spoiler"))
            }
            notifyChange([.contentFilter, .layout])
        }
    }

    public var aiFilterRule: ContentFilterRule {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("filter_rule_ai")),
                   let rule = ContentFilterRule.fromPersistedRawValue(raw) {
                    return rule
                }
                return defaults.bool(forKey: k("ban_ai_illust")) ? .hide : .show
            }
        }
        set {
            guard newValue != aiFilterRule else { return }
            lock.withLock {
                defaults.set(newValue.rawValue, forKey: k("filter_rule_ai"))
                defaults.set(newValue == .hide, forKey: k("ban_ai_illust"))
            }
            notifyChange([.contentFilter, .layout])
        }
    }

    // 用户决策：桌面小组件 R-18 / R-18G 展示由屏蔽页「桌面小组件」三档策略独立控制，默认 `.never`（永不显示 NSFW）。
    public var widgetNsfwPolicy: WidgetNsfwPolicy {
        get {
            lock.withLock { widgetNsfwPolicyUnlocked() }
        }
        set {
            let changed = lock.withLock { () -> Bool in
                let old = widgetNsfwPolicyUnlocked()
                guard old != newValue else { return false }
                defaults.set(newValue.rawValue, forKey: k("widget_nsfw_policy"))
                return true
            }
            if changed {
                notifyChange([.contentFilter, .other])
            }
        }
    }

    private func widgetNsfwPolicyUnlocked() -> WidgetNsfwPolicy {
        if let raw = defaults.string(forKey: k("widget_nsfw_policy")),
           let policy = WidgetNsfwPolicy(rawValue: raw) {
            return policy
        }
        return .never
    }

    private func r18FilterRuleUnlocked() -> ContentFilterRule {
        if let raw = defaults.string(forKey: k("filter_rule_r18")),
           let rule = ContentFilterRule.fromPersistedRawValue(raw) {
            return rule
        }
        switch nsfwDisplayModeUnlocked() {
        case .mask: return .mask
        case .replace: return .replace
        case .show: return .show
        }
    }

    private func r18gFilterRuleUnlocked() -> ContentFilterRule {
        if let raw = defaults.string(forKey: k("filter_rule_r18g")),
           let rule = ContentFilterRule.fromPersistedRawValue(raw) {
            return rule
        }
        return .hide
    }

    private func spoilerFilterRuleUnlocked() -> ContentFilterRule {
        if let raw = defaults.string(forKey: k("filter_rule_spoiler")),
           let rule = ContentFilterRule.fromPersistedRawValue(raw) {
            return rule
        }
        return .show
    }

    private func aiFilterRuleUnlocked() -> ContentFilterRule {
        if let raw = defaults.string(forKey: k("filter_rule_ai")),
           let rule = ContentFilterRule.fromPersistedRawValue(raw) {
            return rule
        }
        return defaults.bool(forKey: k("ban_ai_illust")) ? .hide : .show
    }

    private func nsfwDisplayModeUnlocked() -> NsfwDisplayMode {
        if let raw = defaults.string(forKey: k("nsfw_display_mode")), let mode = NsfwDisplayMode(rawValue: raw) {
            return mode
        }
        if defaults.object(forKey: k("h_is_not_allow")) != nil {
            return defaults.bool(forKey: k("h_is_not_allow")) ? .replace : .show
        }
        return .mask
    }

    /// Evaluates the active 4-dimension content filter rules (`R-18`, `R-18G`, `Spoiler`, `AI`)
    /// atomically under the settings lock.
    public func evaluateContentFilter(
        isR18: Bool,
        isR18G: Bool,
        isSpoiler: Bool,
        isAI: Bool,
        allowAI: Bool = false
    ) -> ContentFilterDecision {
        let (r18Rule, r18gRule, spoilerRule, aiRule) = lock.withLock {
            (r18FilterRuleUnlocked(), r18gFilterRuleUnlocked(), spoilerFilterRuleUnlocked(), aiFilterRuleUnlocked())
        }
        let isR18Only = isR18 && !isR18G

        var decision: ContentFilterDecision = .show
        func escalate(_ rule: ContentFilterRule) {
            switch rule {
            case .hide:
                decision = .hide
            case .replace:
                if decision != .hide { decision = .replace }
            case .mask:
                if decision == .show { decision = .mask }
            case .show:
                break
            }
        }
        if isR18G { escalate(r18gRule) }
        if isR18Only { escalate(r18Rule) }
        if isSpoiler { escalate(spoilerRule) }
        if isAI && !allowAI { escalate(aiRule) }
        return decision
    }

    // MARK: - Global App Lock (Biometrics / Passcode)

    public var appLockEnabled: Bool {
        get { defaults.bool(forKey: k("app_lock_enabled")) }
        set { defaults.set(newValue, forKey: k("app_lock_enabled")); notifyChange() }
    }
    // 用户决策：偏好设置 → 隐私与安全 → 应用锁下方提供「历史与统计锁」，默认开启（老用户升级无感）。
    public var historyStatsLockEnabled: Bool {
        get { defaults.object(forKey: k("history_stats_lock_enabled")) == nil ? true : defaults.bool(forKey: k("history_stats_lock_enabled")) }
        set { defaults.set(newValue, forKey: k("history_stats_lock_enabled")); notifyChange() }
    }

    /// Re-lock grace period in seconds after entering background (`0` = immediate, `60` = 1m, `300` = 5m).
    public var appLockTimeoutSeconds: Int {
        get { max(0, defaults.integer(forKey: k("app_lock_timeout_seconds"))) }
        set { defaults.set(max(0, newValue), forKey: k("app_lock_timeout_seconds")); notifyChange() }
    }

    // MARK: - Save & Download Behavior

    public var saveFormat: String {
        get {
            let v = defaults.string(forKey: k("save_format")) ?? ""
            return v.isEmpty ? Self.defaultSaveFormat : v
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed.isEmpty ? Self.defaultSaveFormat : trimmed, forKey: k("save_format"))
            notifyChange()
        }
    }

    public var singleFolder: Bool {
        get { defaults.bool(forKey: k("single_folder")) }
        set { defaults.set(newValue, forKey: k("single_folder")); notifyChange() }
    }

    public var overSanityLevelFolder: Bool {
        get { defaults.bool(forKey: k("is_over_sanity_level_folder")) }
        set { defaults.set(newValue, forKey: k("is_over_sanity_level_folder")); notifyChange() }
    }

    public var maxRunningTask: Int {
        get {
            guard defaults.object(forKey: k("max_running_task")) != nil else { return 2 }
            return min(max(defaults.integer(forKey: k("max_running_task")), 1), 10)
        }
        set { defaults.set(min(max(newValue, 1), 10), forKey: k("max_running_task")); notifyChange() }
    }

    public var saveAfterStar: Bool {
        get { defaults.bool(forKey: k("save_after_star")) }
        set { defaults.set(newValue, forKey: k("save_after_star")); notifyChange() }
    }

    public var starAfterSave: Bool {
        get { defaults.bool(forKey: k("star_after_save")) }
        set { defaults.set(newValue, forKey: k("star_after_save")); notifyChange() }
    }

    public var followAfterStar: Bool {
        get { defaults.bool(forKey: k("is_follow_after_star")) }
        set { defaults.set(newValue, forKey: k("is_follow_after_star")); notifyChange() }
    }

    public var defaultPrivateLike: Bool {
        get { defaults.bool(forKey: k("default_private_like")) }
        set { defaults.set(newValue, forKey: k("default_private_like")); notifyChange() }
    }

    public var autoTagWhenStar: Bool {
        get { defaults.bool(forKey: k("auto_tag_when_star")) }
        set { defaults.set(newValue, forKey: k("auto_tag_when_star")); notifyChange() }
    }

    // Legacy backup-compatibility fields (UI toggles removed by user decision; retained solely for legacy backup decode).
    public var longPressSaveConfirm: Bool {
        get { defaults.bool(forKey: k("long_press_save_confirm")) }
        set { defaults.set(newValue, forKey: k("long_press_save_confirm")); notifyChange() }
    }
    public var illustDetailSaveSkipLongPress: Bool {
        get { defaults.bool(forKey: k("illust_detail_save_skip_long_press")) }
        set { defaults.set(newValue, forKey: k("illust_detail_save_skip_long_press")); notifyChange() }
    }

    // MARK: - Interaction, Badges & Haptics

    public var swipeChangeArtwork: Bool {
        get { defaults.object(forKey: k("swipe_change_artwork")) != nil ? defaults.bool(forKey: k("swipe_change_artwork")) : true }
        set { defaults.set(newValue, forKey: k("swipe_change_artwork")); notifyChange() }
    }

    public var artworkRightEdgeBack: Bool {
        get { defaults.object(forKey: k("artwork_right_edge_back")) != nil ? defaults.bool(forKey: k("artwork_right_edge_back")) : true }
        set { defaults.set(newValue, forKey: k("artwork_right_edge_back")); notifyChange() }
    }

    public var feedAIBadge: Bool {
        get { defaults.object(forKey: k("feed_ai_badge")) != nil ? defaults.bool(forKey: k("feed_ai_badge")) : true }
        set {
            guard newValue != feedAIBadge else { return }
            defaults.set(newValue, forKey: k("feed_ai_badge"))
            notifyChange(.layout)
        }
    }

    public var hapticFeedback: Bool {
        get { defaults.object(forKey: k("haptic_feedback")) != nil ? defaults.bool(forKey: k("haptic_feedback")) : true }
        set { defaults.set(newValue, forKey: k("haptic_feedback")); notifyChange() }
    }

    /// Optional personal SauceNAO API key stored in Keychain (live mode) for higher daily quota.
    public var sauceNaoApiKey: String {
        get { loadSauceNaoApiKey() }
        set { storeSauceNaoApiKey(newValue) }
    }

    /// 用户决策：提供默认关闭的「大图查看漫画时向右翻页」开关，开启后漫画大图采用日漫从右向左（右滑进入下一页）翻页方向。
    public var mangaZoomRTL: Bool {
        get { defaults.bool(forKey: k("manga_zoom_rtl")) }
        set {
            guard newValue != mangaZoomRTL else { return }
            defaults.set(newValue, forKey: k("manga_zoom_rtl"))
            notifyChange(.other)
        }
    }

    /// 用户决策：首次打开大于 3 张图的多图作品时，展示全屏暗化聚光引导提示点击右上角下翻按钮直达作品简介；点击「我知道了」或下翻按钮关闭后永久不再显示。
    public var didShowMultiPageJumpGuide: Bool {
        get { defaults.bool(forKey: k("did_show_multi_page_jump_guide")) }
        set {
            guard newValue != didShowMultiPageJumpGuide else { return }
            defaults.set(newValue, forKey: k("did_show_multi_page_jump_guide"))
        }
    }

    /// 小说阅读器双语对照模式（译文与原文逐段对照显示）。
    public var novelBilingualMode: Bool {
        get { defaults.bool(forKey: k("novel_bilingual_mode")) }
        set {
            guard newValue != novelBilingualMode else { return }
            defaults.set(newValue, forKey: k("novel_bilingual_mode"))
            notifyChange(.novelReader)
        }
    }

    public var ignoreUpdateVersion: String? {
        get { defaults.string(forKey: k("ignore_update_version")) }
        set { defaults.set(newValue, forKey: k("ignore_update_version")); notifyChange() }
    }

    // 用户决策：检查更新频率默认六小时，可在偏好设置切换为每次启动 / 六小时 / 一天 / 一周 / 永不。
    public var updateCheckFrequency: UpdateCheckFrequency {
        get {
            guard let raw = defaults.string(forKey: k("update_check_frequency")),
                  let freq = UpdateCheckFrequency(rawValue: raw) else {
                return .sixHours
            }
            return freq
        }
        set {
            guard newValue != updateCheckFrequency else { return }
            defaults.set(newValue.rawValue, forKey: k("update_check_frequency"))
            notifyChange(.other)
        }
    }

    public var lastUpdateCheckAt: Date? {
        get {
            let ts = defaults.double(forKey: k("last_update_check_at"))
            return ts > 0 ? Date(timeIntervalSince1970: ts) : nil
        }
        set {
            if let date = newValue {
                defaults.set(date.timeIntervalSince1970, forKey: k("last_update_check_at"))
            } else {
                defaults.removeObject(forKey: k("last_update_check_at"))
            }
        }
    }

    // 用户决策：偏好设置 → 其他 → 演示模式上方新增默认开启的「允许将我计入APP用户量」开关；
    // 开启时仅在 UTC 日/周/月首次检查更新附带零 ID 周期计数标记，关闭后彻底不参与计数且不请求计数端点。
    public var anonymousUsageCountingEnabled: Bool {
        get {
            let key = k("anonymous_usage_counting_enabled")
            if defaults.object(forKey: key) == nil { return true }
            return defaults.bool(forKey: key)
        }
        set {
            guard newValue != anonymousUsageCountingEnabled else { return }
            defaults.set(newValue, forKey: k("anonymous_usage_counting_enabled"))
            notifyChange(.other)
        }
    }

    /// Purely local UTC calendar keys tracking whether this device already contributed to the
    /// current UTC day / ISO week / month anonymous active count. Never uploaded or exported.
    public var lastAnonymousCountDay: String? {
        get { defaults.string(forKey: k("anonymous_count_last_day")) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: k("anonymous_count_last_day"))
            } else {
                defaults.removeObject(forKey: k("anonymous_count_last_day"))
            }
        }
    }

    public var lastAnonymousCountWeek: String? {
        get { defaults.string(forKey: k("anonymous_count_last_week")) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: k("anonymous_count_last_week"))
            } else {
                defaults.removeObject(forKey: k("anonymous_count_last_week"))
            }
        }
    }

    public var lastAnonymousCountMonth: String? {
        get { defaults.string(forKey: k("anonymous_count_last_month")) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: k("anonymous_count_last_month"))
            } else {
                defaults.removeObject(forKey: k("anonymous_count_last_month"))
            }
        }
    }

    public func recordAnonymousCountBucket(_ bucket: AnonymousActiveBucket) {
        lastAnonymousCountDay = bucket.dayKey
        lastAnonymousCountWeek = bucket.weekKey
        lastAnonymousCountMonth = bucket.monthKey
    }

    // MARK: - Account, Mute, Ranking Modes, Book Tags, OOBE, Widget & Search Filters

    public var accountSelectIndex: Int {
        get { max(0, defaults.integer(forKey: k("account_select_num"))) }
        set { defaults.set(max(0, newValue), forKey: k("account_select_num")); notifyChange() }
    }

    public var banAIIllust: Bool {
        get { aiFilterRule == .hide }
        set {
            let changed = lock.withLock { () -> Bool in
                let old = aiFilterRuleUnlocked() == .hide
                guard old != newValue else { return false }
                defaults.set(newValue, forKey: k("ban_ai_illust"))
                defaults.set((newValue ? ContentFilterRule.hide : ContentFilterRule.show).rawValue, forKey: k("filter_rule_ai"))
                return true
            }
            if changed {
                notifyChange([.contentFilter, .layout])
            }
        }
    }

    public var shieldSamplesSeeded: Bool {
        get { defaults.bool(forKey: k("shield_samples")) }
        set { defaults.set(newValue, forKey: k("shield_samples")) }
    }

    public var bookTagList: [String] {
        get { lock.withLock { defaults.stringArray(forKey: k("book_tag_list")) ?? [] } }
        set {
            lock.withLock { defaults.set(newValue, forKey: k("book_tag_list")) }
            notifyChange()
        }
    }

    // 用户决策：完整设置备份导出/导入落地后，移除被其覆盖的旧版单独导出书签标签入口，仅保留 `importBookTagsJSON` 兼容历史文件导入。
    public func importBookTagsJSON(_ data: Data) throws {
        let payload = try JSONDecoder().decode(ExportTagHistoryPayload.self, from: data)
        guard let imported = payload.bookTags else { return }
        lock.withLock {
            var current = defaults.stringArray(forKey: k("book_tag_list")) ?? []
            var existing = Set(current)
            for tag in imported where existing.insert(tag).inserted {
                current.append(tag)
            }
            defaults.set(current, forKey: k("book_tag_list"))
        }
        notifyChange()
    }

    public var rankingModeList: [String] {
        get {
            if let stored = defaults.stringArray(forKey: k("mode_list")) { return stored }
            return isDemoMode ? Self.demoRankingModeKeys : Self.allRankingModeKeys
        }
        set {
            guard newValue != rankingModeList else { return }
            defaults.set(newValue, forKey: k("mode_list"))
            notifyChange(.rankingModes)
        }
    }

    public var guideCompleted: Bool {
        get {
            let key = k("guide_enable")
            if defaults.object(forKey: key) != nil {
                return defaults.bool(forKey: key) == false
            }
            // Compat fallback (remove 5 releases after v2.3.7): honor legacy `flutter.guide_enable` in live mode.
            if !isDemoMode {
                let legacyKey = Self.legacyLivePrefix + "guide_enable"
                if defaults.object(forKey: legacyKey) != nil {
                    let legacyVal = defaults.bool(forKey: legacyKey)
                    defaults.set(legacyVal, forKey: key)
                    return legacyVal == false
                }
            }
            return false
        }
        set {
            // Legacy convention: `guide_enable == false` means OOBE is completed!
            defaults.set(!newValue, forKey: k("guide_enable"))
            notifyChange()
        }
    }

    private func completedOOBEStepsUnlocked() -> Set<OOBEStep> {
        let stepsKey = k("oobe_completed_steps")
        if let rawList = defaults.stringArray(forKey: stepsKey) {
            return Set(rawList.compactMap(OOBEStep.init(rawValue:)))
        }
        // Compat fallback (remove 5 releases after v2.3.7): in live mode, if `pixap.oobe_completed_steps`
        // is missing while legacy `flutter.oobe_completed_steps` exists, read and backfill it so an
        // upgrading user can never be falsely routed into full OOBE.
        if !isDemoMode,
           let legacyList = defaults.stringArray(forKey: Self.legacyLivePrefix + "oobe_completed_steps") {
            defaults.set(legacyList, forKey: stepsKey)
            return Set(legacyList.compactMap(OOBEStep.init(rawValue:)))
        }
        let guideKey = k("guide_enable")
        let legacyGuideCompleted = defaults.object(forKey: guideKey) != nil
            && defaults.bool(forKey: guideKey) == false
        if legacyGuideCompleted {
            return Set(OOBEStep.legacyBasicSteps)
        }
        if !isDemoMode {
            let legacyGuideKey = Self.legacyLivePrefix + "guide_enable"
            if defaults.object(forKey: legacyGuideKey) != nil
                && defaults.bool(forKey: legacyGuideKey) == false {
                defaults.set(false, forKey: guideKey)
                return Set(OOBEStep.legacyBasicSteps)
            }
        }
        return []
    }

    private func setCompletedOOBEStepsUnlocked(_ newValue: Set<OOBEStep>) {
        let ordered = OOBEStep.allCases.filter { newValue.contains($0) }.map(\.rawValue)
        defaults.set(ordered, forKey: k("oobe_completed_steps"))
        if Set(OOBEStep.legacyBasicSteps).isSubset(of: newValue) {
            defaults.set(false, forKey: k("guide_enable"))
        }
    }

    // 用户决策：OOBE 采用按页独立记录完成状态的可扩展机制，未来每新增或升级 OOBE 页统一沿用；
    // 本次精简网络模式后，新版网络页使用 `"network_v2"` 独立记录，所有未完成新版网络选择的老用户升级后均须补跑一次；
    // 若同时未完成统计 OOBE 页，则按「语言 → 网络 → 统计」顺序依次补跑全部未完成页。
    public var completedOOBESteps: Set<OOBEStep> {
        get { lock.withLock { completedOOBEStepsUnlocked() } }
        set {
            lock.withLock { setCompletedOOBEStepsUnlocked(newValue) }
            notifyChange()
        }
    }

    public var pendingOOBESteps: [OOBEStep] {
        let completed = completedOOBESteps
        return OOBEStep.allCases.filter { !completed.contains($0) }
    }

    public func markOOBEStepsCompleted(_ steps: [OOBEStep]) {
        guard !steps.isEmpty else { return }
        lock.withLock {
            var current = completedOOBEStepsUnlocked()
            current.formUnion(steps)
            setCompletedOOBEStepsUnlocked(current)
        }
        notifyChange()
    }

    // 用户决策：调试菜单支持忘记指定 OOBE 页完成记录（如统计 OOBE），下次冷启动立即补跑该页。
    public func forgetOOBEStep(_ step: OOBEStep) {
        lock.withLock {
            var current = completedOOBEStepsUnlocked()
            current.remove(step)
            setCompletedOOBEStepsUnlocked(current)
        }
        notifyChange()
    }

    // 用户决策：纯本地浏览统计默认关闭，可在 OOBE 最后一页或「统计」页随时开启/暂停。
    public var browsingStatsEnabled: Bool {
        get { defaults.bool(forKey: k("browsing_stats_enabled")) }
        set {
            guard newValue != browsingStatsEnabled else { return }
            defaults.set(newValue, forKey: k("browsing_stats_enabled"))
            notifyChange()
            notifyBrowsingStatsChange()
        }
    }

    // 用户决策：调试菜单提供开关「暂时替换为虚假丰富的统计数据」，仅切换至隔离模拟库，绝不污染真实统计数据。
    public var debugMockBrowsingStatsEnabled: Bool {
        get { defaults.bool(forKey: k("debug_mock_browsing_stats")) }
        set {
            guard newValue != debugMockBrowsingStatsEnabled else { return }
            defaults.set(newValue, forKey: k("debug_mock_browsing_stats"))
            notifyChange()
            notifyBrowsingStatsChange()
        }
    }

    // 用户决策：统计页与海报默认开启「隐藏限制级内容（R-18）」，防止隐私暴露。
    public var browsingStatsHideR18: Bool {
        get {
            guard defaults.object(forKey: k("browsing_stats_hide_r18")) != nil else { return true }
            return defaults.bool(forKey: k("browsing_stats_hide_r18"))
        }
        set {
            guard newValue != browsingStatsHideR18 else { return }
            defaults.set(newValue, forKey: k("browsing_stats_hide_r18"))
            notifyChange()
            notifyBrowsingStatsChange()
        }
    }

    public var widgetIllustType: String {
        get { lock.withLock { defaults.string(forKey: k("widget_illust_type")) ?? "recom" } }
        set {
            lock.withLock {
                defaults.set(newValue, forKey: k("widget_illust_type"))
                if !isDemoMode {
                    appGroupDefaults?.set(newValue, forKey: "widget_illust_type")
                }
            }
            notifyChange()
        }
    }

    public var demoCacheMB: Int {
        get { defaults.object(forKey: k("demo_cache_mb")) != nil ? defaults.integer(forKey: k("demo_cache_mb")) : 24 }
        set { defaults.set(max(0, newValue), forKey: k("demo_cache_mb")); notifyChange() }
    }

    // 用户决策：图片磁盘缓存上限支持在「应用数据」按档位（256MB / 512MB / 1GB / 2GB，默认 512MB）配置，演示模式隔离并纳入完整备份。
    public var imageCacheLimitMB: Int {
        get {
            lock.withLock {
                let key = k("image_cache_limit_mb")
                guard defaults.object(forKey: key) != nil else { return Self.defaultImageCacheLimitMB }
                return min(max(defaults.integer(forKey: key), 128), 4096)
            }
        }
        set {
            let clamped = min(max(newValue, 128), 4096)
            let changed = lock.withLock { () -> Bool in
                let key = k("image_cache_limit_mb")
                let current: Int
                if defaults.object(forKey: key) != nil {
                    current = min(max(defaults.integer(forKey: key), 128), 4096)
                } else {
                    current = Self.defaultImageCacheLimitMB
                }
                guard clamped != current else { return false }
                defaults.set(clamped, forKey: key)
                return true
            }
            if changed {
                notifyChange(.storage)
            }
        }
    }

    /// Novel reader font size — `pixap.novel_font_size` (12...32pt, default 16pt).
    public var novelFontSize: Double {
        get {
            guard defaults.object(forKey: k("novel_font_size")) != nil else { return 16.0 }
            let v = defaults.double(forKey: k("novel_font_size"))
            return min(max(v, 12.0), 32.0)
        }
        set {
            let clamped = min(max(newValue, 12.0), 32.0)
            guard abs(clamped - novelFontSize) > 0.001 else { return }
            defaults.set(clamped, forKey: k("novel_font_size"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader line spacing multiplier (`1.2...2.2`, default `1.65`).
    public var novelLineSpacing: Double {
        get {
            guard defaults.object(forKey: k("novel_line_spacing")) != nil else { return 1.65 }
            let v = defaults.double(forKey: k("novel_line_spacing"))
            return min(max(v, 1.2), 2.2)
        }
        set {
            let clamped = min(max(newValue, 1.2), 2.2)
            guard abs(clamped - novelLineSpacing) > 0.001 else { return }
            defaults.set(clamped, forKey: k("novel_line_spacing"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader font family: `"system"`, `"serif"`, `"kaiti"`, or `"rounded"`.
    public var novelReaderFontFamily: String {
        get { defaults.string(forKey: k("novel_font_family")) ?? "system" }
        set {
            guard newValue != novelReaderFontFamily else { return }
            defaults.set(newValue, forKey: k("novel_font_family"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reading layout mode: `"scroll"`, `"paged"`, or `"paged_two_col"`.
    public var novelReadingMode: String {
        get { defaults.string(forKey: k("novel_reading_mode")) ?? "scroll" }
        set {
            guard newValue != novelReadingMode else { return }
            defaults.set(newValue, forKey: k("novel_reading_mode"))
            notifyChange(.novelReader)
        }
    }

    // 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），持久化并全量同步。
    /// Novel paged-mode turn animation style: `"curl"`, `"cover"`, `"slide"`, `"fade"`, or `"none"`.
    public var novelPageTurnStyle: String {
        get {
            let raw = defaults.string(forKey: k("novel_page_turn_style")) ?? "cover"
            switch raw {
            case "curl", "cover", "slide", "fade", "none":
                return raw
            default:
                return "cover"
            }
        }
        set {
            let normalized: String
            switch newValue {
            case "curl", "cover", "slide", "fade", "none":
                normalized = newValue
            default:
                normalized = "cover"
            }
            guard normalized != novelPageTurnStyle else { return }
            defaults.set(normalized, forKey: k("novel_page_turn_style"))
            notifyChange(.novelReader)
        }
    }

    // 用户决策：偏好设置中的「小说阅读设置」与小说阅读器内部样式设置完全双向同步，沿用原有 UserDefaults 键位确保平滑兼容，并在 DemoMode 下严格隔离。
    /// Novel reader theme (`"auto"`, `"paper"`, `"sepia"`, `"sage"`, `"night"`).
    public var novelReaderTheme: String {
        get { defaults.string(forKey: novelReaderKey("theme")) ?? "auto" }
        set {
            guard newValue != novelReaderTheme else { return }
            defaults.set(newValue, forKey: novelReaderKey("theme"))
            if newValue != "night" {
                defaults.set(newValue, forKey: novelReaderKey("lastDayTheme"))
            }
            notifyChange(.novelReader)
        }
    }

    /// Remembers the last non-night reader theme for one-tap day/night switching.
    public var novelLastDayTheme: String {
        get { defaults.string(forKey: novelReaderKey("lastDayTheme")) ?? "sepia" }
        set {
            guard newValue != novelLastDayTheme else { return }
            defaults.set(newValue, forKey: novelReaderKey("lastDayTheme"))
        }
    }

    /// Novel reader margin preset (`"narrow"`, `"standard"`, `"wide"`).
    public var novelMarginPreset: String {
        get { defaults.string(forKey: novelReaderKey("margin")) ?? "standard" }
        set {
            guard newValue != novelMarginPreset else { return }
            defaults.set(newValue, forKey: novelReaderKey("margin"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader bold prose preference.
    public var novelBoldText: Bool {
        get { defaults.bool(forKey: novelReaderKey("bold")) }
        set {
            guard newValue != novelBoldText else { return }
            defaults.set(newValue, forKey: novelReaderKey("bold"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader first-line paragraph indent preference.
    public var novelFirstLineIndent: Bool {
        get { defaults.bool(forKey: novelReaderKey("firstLineIndent")) }
        set {
            guard newValue != novelFirstLineIndent else { return }
            defaults.set(newValue, forKey: novelReaderKey("firstLineIndent"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader keep-screen-awake preference.
    public var novelKeepScreenAwake: Bool {
        get { defaults.bool(forKey: novelReaderKey("keepScreenAwake")) }
        set {
            guard newValue != novelKeepScreenAwake else { return }
            defaults.set(newValue, forKey: novelReaderKey("keepScreenAwake"))
            notifyChange(.novelReader)
        }
    }

    // 用户决策：小说阅读器支持两端对齐排版与段间距调节。
    /// Novel reader justified text alignment preference.
    public var novelJustifiedText: Bool {
        get { defaults.bool(forKey: novelReaderKey("justified")) }
        set {
            guard newValue != novelJustifiedText else { return }
            defaults.set(newValue, forKey: novelReaderKey("justified"))
            notifyChange(.novelReader)
        }
    }

    /// Novel reader paragraph spacing in points (`0.0...28.0`, default `10.0`).
    public var novelParagraphSpacing: Double {
        get {
            guard defaults.object(forKey: novelReaderKey("paragraphSpacing")) != nil else { return 10.0 }
            let v = defaults.double(forKey: novelReaderKey("paragraphSpacing"))
            return min(max(v, 0.0), 28.0)
        }
        set {
            let clamped = min(max(newValue, 0.0), 28.0)
            guard abs(clamped - novelParagraphSpacing) > 0.001 else { return }
            defaults.set(clamped, forKey: novelReaderKey("paragraphSpacing"))
            notifyChange(.novelReader)
        }
    }

    // 用户决策：沉浸阅读状态栏信息（时间、电量、章节名）支持自由开关。
    /// Novel reader immersive status bar preference (time, battery, chapter title; default `true`).
    public var novelImmersiveStatusBar: Bool {
        get {
            defaults.object(forKey: novelReaderKey("immersiveStatusBar")) == nil
                ? true
                : defaults.bool(forKey: novelReaderKey("immersiveStatusBar"))
        }
        set {
            guard newValue != novelImmersiveStatusBar else { return }
            defaults.set(newValue, forKey: novelReaderKey("immersiveStatusBar"))
            notifyChange(.novelReader)
        }
    }

    /// Exact double-underscore legacy keys (`illust_search_result__*`).
    public var searchFilterPreferences: SearchFilterPreferences {
        get {
            lock.withLock {
                SearchFilterPreferences(
                    rememberSelection: defaults.bool(forKey: k("illust_search_result_record_remember_current_selection")),
                    sort: defaults.string(forKey: k("illust_search_result__search_sort")) ?? "date_desc",
                    searchTarget: defaults.string(forKey: k("illust_search_result__search_target")) ?? "partial_match_for_tags",
                    ugoiraFilter: defaults.integer(forKey: k("illust_search_result__ugoira_filter")),
                    searchAIType: defaults.integer(forKey: k("illust_search_result__search_ai_type"))
                )
            }
        }
        set {
            lock.withLock {
                defaults.set(newValue.rememberSelection, forKey: k("illust_search_result_record_remember_current_selection"))
                defaults.set(newValue.sort, forKey: k("illust_search_result__search_sort"))
                defaults.set(newValue.searchTarget, forKey: k("illust_search_result__search_target"))
                defaults.set(newValue.ugoiraFilter, forKey: k("illust_search_result__ugoira_filter"))
                defaults.set(newValue.searchAIType, forKey: k("illust_search_result__search_ai_type"))
            }
        }
    }

    // MARK: - Complete Settings Backup Export / Import (Replaces Legacy Tag-Only Export)
    // 用户决策：完整设置备份导出/导入覆盖所有偏好与收藏标签，导出时弹窗允许勾选一并导出插画浏览历史、小说浏览历史与统计数据；
    // 完整导入自动适配完整备份（v1/v2/v3）、旧版标签备份以及任意单项数据备份。

    public struct FullBackupExportOptions: Equatable, Sendable {
        public var includeIllustHistory: Bool
        public var includeNovelHistory: Bool
        public var includeBrowsingStats: Bool

        public init(
            includeIllustHistory: Bool = false,
            includeNovelHistory: Bool = false,
            includeBrowsingStats: Bool = false
        ) {
            self.includeIllustHistory = includeIllustHistory
            self.includeNovelHistory = includeNovelHistory
            self.includeBrowsingStats = includeBrowsingStats
        }
    }

    public struct FullBackupImportSummary: Equatable, Sendable {
        public var importedSettings: Bool
        public var importedLegacyTagsOnly: Bool
        public var importedIllustHistory: Bool
        public var importedNovelHistory: Bool
        public var importedBrowsingStats: Bool
        public var skippedAppLockDueToUnsupportedDevice: Bool

        public init(
            importedSettings: Bool = false,
            importedLegacyTagsOnly: Bool = false,
            importedIllustHistory: Bool = false,
            importedNovelHistory: Bool = false,
            importedBrowsingStats: Bool = false,
            skippedAppLockDueToUnsupportedDevice: Bool = false
        ) {
            self.importedSettings = importedSettings
            self.importedLegacyTagsOnly = importedLegacyTagsOnly
            self.importedIllustHistory = importedIllustHistory
            self.importedNovelHistory = importedNovelHistory
            self.importedBrowsingStats = importedBrowsingStats
            self.skippedAppLockDueToUnsupportedDevice = skippedAppLockDueToUnsupportedDevice
        }
    }

    public struct FullSettingsBackupPayload: Codable, Equatable, Sendable {
        public var schemaVersion: Int = 3
        public var exportedAt: Date = Date()
        public var languageNum: Int
        public var welcomePageType: String
        public var welcomeQuickViewTab: String?
        public var welcomeHomeFeedMode: String?
        public var zoomQuality: Int
        public var feedPreviewQuality: Int
        public var pictureQuality: Int
        public var mangaQuality: Int
        public var crossCount: Int
        public var hCrossCount: Int
        public var crossAdapt: Bool
        public var crossAdaptWidth: Int
        public var hCrossAdapt: Bool
        public var hCrossAdaptWidth: Int
        public var themeMode: Int
        public var seedColorARGB: Int
        public var padMode: Int?
        public var padPortraitTwoColumn: Bool?
        public var allowPhoneLandscape: Bool?
        public var networkMode: String
        public var oauthNetworkMode: String
        public var rawPictureSource: String
        public var nsfwAppSwitcherMask: Bool
        public var r18FilterRule, r18gFilterRule, spoilerFilterRule, aiFilterRule: String
        public var filterHistoryEnabled: Bool?
        public var appLockEnabled: Bool
        public var historyStatsLockEnabled: Bool?
        public var appLockTimeoutSeconds: Int
        public var maxRunningTask: Int?
        public var imageCacheLimitMB: Int?
        public var saveAfterStar: Bool
        public var starAfterSave: Bool
        public var followAfterStar: Bool
        public var defaultPrivateLike: Bool
        public var autoTagWhenStar: Bool
        public var longPressSaveConfirm: Bool
        public var illustDetailSaveSkipLongPress: Bool
        public var swipeChangeArtwork: Bool
        public var artworkRightEdgeBack: Bool
        public var mangaZoomRTL: Bool
        public var detailArtworkAvoidStatusBar, longPressDirectDownload, saveImageEmbedMetadata: Bool?
        public var saveImageMetadataFieldOrder, saveImageMetadataEnabledFields: [String]?
        public var feedAIBadge: Bool
        public var hapticFeedback: Bool
        public var rankingModeList: [String]
        public var widgetIllustType: String
        public var widgetNsfwPolicy: String?
        public var bookTagList: [String]
        public var novelFontSize: Double
        public var novelLineSpacing: Double
        public var novelReaderFontFamily: String
        public var novelReadingMode: String
        public var novelBilingualMode: Bool
        public var novelPageTurnStyle: String?
        public var novelReaderTheme: String?
        public var novelLastDayTheme: String?
        public var novelMarginPreset: String?
        public var novelBoldText: Bool?
        public var novelFirstLineIndent: Bool?
        public var novelKeepScreenAwake: Bool?
        public var novelJustifiedText: Bool?
        public var novelParagraphSpacing: Double?
        public var novelImmersiveStatusBar: Bool?
        public var updateCheckFrequency: String?
        public var anonymousUsageCountingEnabled: Bool?
        public var browsingStatsEnabled: Bool?
        public var browsingStatsHideR18: Bool?
        public var completedOOBESteps: [String]?
        public var muteDataBase64: String?
        public var tagHistoryJSONBase64: String?
        public var illustHistoryJSONBase64: String?
        public var novelHistoryJSONBase64: String?
        public var browsingStatsJSONBase64: String?; public var v3Fields: AppSettingsV3BackupFields?

        enum CodingKeys: String, CodingKey {
            case schemaVersion
            case exportedAt
            case languageNum
            case welcomePageType
            case welcomeQuickViewTab
            case welcomeHomeFeedMode
            case zoomQuality
            case feedPreviewQuality
            case pictureQuality
            case mangaQuality
            case crossCount
            case hCrossCount
            case crossAdapt
            case crossAdaptWidth
            case hCrossAdapt
            case hCrossAdaptWidth
            case themeMode
            case seedColorARGB
            case padMode
            case padPortraitTwoColumn
            case allowPhoneLandscape
            case networkMode
            case oauthNetworkMode
            case rawPictureSource
            case nsfwAppSwitcherMask
            case r18FilterRule, r18gFilterRule, spoilerFilterRule, aiFilterRule, filterHistoryEnabled
            case appLockEnabled, historyStatsLockEnabled
            case appLockTimeoutSeconds
            case maxRunningTask
            case imageCacheLimitMB
            case saveAfterStar
            case starAfterSave
            case followAfterStar
            case defaultPrivateLike
            case autoTagWhenStar
            case longPressSaveConfirm
            case illustDetailSaveSkipLongPress
            case swipeChangeArtwork
            case artworkRightEdgeBack
            case mangaZoomRTL, detailArtworkAvoidStatusBar, longPressDirectDownload, saveImageEmbedMetadata, saveImageMetadataFieldOrder, saveImageMetadataEnabledFields
            case feedAIBadge
            case hapticFeedback
            case rankingModeList
            case widgetIllustType
            case widgetNsfwPolicy
            case bookTagList
            case novelFontSize
            case novelLineSpacing
            case novelReaderFontFamily
            case novelReadingMode
            case novelBilingualMode
            case novelPageTurnStyle
            case novelReaderTheme
            case novelLastDayTheme
            case novelMarginPreset
            case novelBoldText
            case novelFirstLineIndent
            case novelKeepScreenAwake
            case novelJustifiedText
            case novelParagraphSpacing
            case novelImmersiveStatusBar
            case updateCheckFrequency
            case anonymousUsageCountingEnabled
            case browsingStatsEnabled
            case browsingStatsHideR18
            case completedOOBESteps
            case muteDataBase64
            case tagHistoryJSONBase64
            case illustHistoryJSONBase64
            case novelHistoryJSONBase64
            case browsingStatsJSONBase64, v3Fields
        }

        public init(
            schemaVersion: Int = 3,
            exportedAt: Date = Date(),
            languageNum: Int,
            welcomePageType: String,
            welcomeQuickViewTab: String? = nil,
            welcomeHomeFeedMode: String? = nil,
            zoomQuality: Int,
            feedPreviewQuality: Int,
            pictureQuality: Int,
            mangaQuality: Int,
            crossCount: Int,
            hCrossCount: Int,
            crossAdapt: Bool,
            crossAdaptWidth: Int,
            hCrossAdapt: Bool,
            hCrossAdaptWidth: Int,
            themeMode: Int,
            seedColorARGB: Int,
            padMode: Int? = nil,
            padPortraitTwoColumn: Bool? = nil,
            allowPhoneLandscape: Bool? = nil,
            networkMode: String,
            oauthNetworkMode: String,
            rawPictureSource: String,
            nsfwAppSwitcherMask: Bool,
            r18FilterRule: String,
            r18gFilterRule: String,
            spoilerFilterRule: String,
            aiFilterRule: String,
            filterHistoryEnabled: Bool? = nil,
            appLockEnabled: Bool,
            historyStatsLockEnabled: Bool? = nil,
            appLockTimeoutSeconds: Int,
            maxRunningTask: Int? = nil,
            imageCacheLimitMB: Int? = nil,
            saveAfterStar: Bool,
            starAfterSave: Bool,
            followAfterStar: Bool,
            defaultPrivateLike: Bool,
            autoTagWhenStar: Bool,
            longPressSaveConfirm: Bool,
            illustDetailSaveSkipLongPress: Bool,
            swipeChangeArtwork: Bool,
            artworkRightEdgeBack: Bool,
            mangaZoomRTL: Bool, detailArtworkAvoidStatusBar: Bool? = nil, longPressDirectDownload: Bool? = nil, saveImageEmbedMetadata: Bool? = nil, saveImageMetadataFieldOrder: [String]? = nil, saveImageMetadataEnabledFields: [String]? = nil,
            feedAIBadge: Bool,
            hapticFeedback: Bool,
            rankingModeList: [String],
            widgetIllustType: String,
            widgetNsfwPolicy: String? = nil,
            bookTagList: [String],
            novelFontSize: Double,
            novelLineSpacing: Double,
            novelReaderFontFamily: String,
            novelReadingMode: String,
            novelBilingualMode: Bool,
            novelPageTurnStyle: String? = nil,
            novelReaderTheme: String? = nil,
            novelLastDayTheme: String? = nil,
            novelMarginPreset: String? = nil,
            novelBoldText: Bool? = nil,
            novelFirstLineIndent: Bool? = nil,
            novelKeepScreenAwake: Bool? = nil,
            novelJustifiedText: Bool? = nil,
            novelParagraphSpacing: Double? = nil,
            novelImmersiveStatusBar: Bool? = nil,
            updateCheckFrequency: String? = nil,
            anonymousUsageCountingEnabled: Bool? = nil,
            browsingStatsEnabled: Bool? = nil,
            browsingStatsHideR18: Bool? = nil,
            completedOOBESteps: [String]? = nil,
            muteDataBase64: String? = nil,
            tagHistoryJSONBase64: String? = nil,
            illustHistoryJSONBase64: String? = nil,
            novelHistoryJSONBase64: String? = nil,
            browsingStatsJSONBase64: String? = nil, v3Fields: AppSettingsV3BackupFields? = nil
        ) {
            self.schemaVersion = schemaVersion
            self.exportedAt = exportedAt
            self.languageNum = languageNum
            self.welcomePageType = welcomePageType
            self.welcomeQuickViewTab = welcomeQuickViewTab
            self.welcomeHomeFeedMode = welcomeHomeFeedMode
            self.zoomQuality = zoomQuality
            self.feedPreviewQuality = feedPreviewQuality
            self.pictureQuality = pictureQuality
            self.mangaQuality = mangaQuality
            self.crossCount = crossCount
            self.hCrossCount = hCrossCount
            self.crossAdapt = crossAdapt
            self.crossAdaptWidth = crossAdaptWidth
            self.hCrossAdapt = hCrossAdapt
            self.hCrossAdaptWidth = hCrossAdaptWidth
            self.themeMode = themeMode
            self.seedColorARGB = seedColorARGB
            self.padMode = padMode
            self.padPortraitTwoColumn = padPortraitTwoColumn
            self.allowPhoneLandscape = allowPhoneLandscape
            self.networkMode = networkMode
            self.oauthNetworkMode = oauthNetworkMode
            self.rawPictureSource = rawPictureSource
            self.nsfwAppSwitcherMask = nsfwAppSwitcherMask
            self.r18FilterRule = r18FilterRule; self.r18gFilterRule = r18gFilterRule
            self.spoilerFilterRule = spoilerFilterRule; self.aiFilterRule = aiFilterRule
            self.filterHistoryEnabled = filterHistoryEnabled
            self.appLockEnabled = appLockEnabled
            self.historyStatsLockEnabled = historyStatsLockEnabled
            self.appLockTimeoutSeconds = appLockTimeoutSeconds
            self.maxRunningTask = maxRunningTask
            self.imageCacheLimitMB = imageCacheLimitMB
            self.saveAfterStar = saveAfterStar
            self.starAfterSave = starAfterSave
            self.followAfterStar = followAfterStar
            self.defaultPrivateLike = defaultPrivateLike
            self.autoTagWhenStar = autoTagWhenStar
            self.longPressSaveConfirm = longPressSaveConfirm
            self.illustDetailSaveSkipLongPress = illustDetailSaveSkipLongPress
            self.swipeChangeArtwork = swipeChangeArtwork
            self.artworkRightEdgeBack = artworkRightEdgeBack
            self.mangaZoomRTL = mangaZoomRTL; self.detailArtworkAvoidStatusBar = detailArtworkAvoidStatusBar; self.longPressDirectDownload = longPressDirectDownload
            self.saveImageEmbedMetadata = saveImageEmbedMetadata; self.saveImageMetadataFieldOrder = saveImageMetadataFieldOrder; self.saveImageMetadataEnabledFields = saveImageMetadataEnabledFields
            self.feedAIBadge = feedAIBadge
            self.hapticFeedback = hapticFeedback
            self.rankingModeList = rankingModeList
            self.widgetIllustType = widgetIllustType
            self.widgetNsfwPolicy = widgetNsfwPolicy
            self.bookTagList = bookTagList
            self.novelFontSize = novelFontSize
            self.novelLineSpacing = novelLineSpacing
            self.novelReaderFontFamily = novelReaderFontFamily
            self.novelReadingMode = novelReadingMode
            self.novelBilingualMode = novelBilingualMode
            self.novelPageTurnStyle = novelPageTurnStyle
            self.novelReaderTheme = novelReaderTheme
            self.novelLastDayTheme = novelLastDayTheme
            self.novelMarginPreset = novelMarginPreset
            self.novelBoldText = novelBoldText
            self.novelFirstLineIndent = novelFirstLineIndent
            self.novelKeepScreenAwake = novelKeepScreenAwake
            self.novelJustifiedText = novelJustifiedText
            self.novelParagraphSpacing = novelParagraphSpacing
            self.novelImmersiveStatusBar = novelImmersiveStatusBar
            self.updateCheckFrequency = updateCheckFrequency
            self.anonymousUsageCountingEnabled = anonymousUsageCountingEnabled
            self.browsingStatsEnabled = browsingStatsEnabled
            self.browsingStatsHideR18 = browsingStatsHideR18
            self.completedOOBESteps = completedOOBESteps
            self.muteDataBase64 = muteDataBase64
            self.tagHistoryJSONBase64 = tagHistoryJSONBase64
            self.illustHistoryJSONBase64 = illustHistoryJSONBase64
            self.novelHistoryJSONBase64 = novelHistoryJSONBase64
            self.browsingStatsJSONBase64 = browsingStatsJSONBase64; self.v3Fields = v3Fields
        }

        /// Backward-compatible decoder supporting v1 / v2 / v3 backups where newer fields may be omitted.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let hasCoreSettingsMarker = c.contains(.languageNum)
                || c.contains(.welcomePageType)
                || c.contains(.themeMode)
                || c.contains(.networkMode)
                || c.contains(.crossCount)
                || c.contains(.r18FilterRule)
            guard hasCoreSettingsMarker else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "JSON object does not match PixAP FullSettingsBackupPayload"
                    )
                )
            }

            self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            self.exportedAt = (try? c.decodeIfPresent(Date.self, forKey: .exportedAt)) ?? Date(timeIntervalSince1970: 0)
            self.languageNum = try c.decodeIfPresent(Int.self, forKey: .languageNum) ?? AppLanguage.zhCN.rawValue
            self.welcomePageType = try c.decodeIfPresent(String.self, forKey: .welcomePageType) ?? "home"
            self.welcomeQuickViewTab = try c.decodeIfPresent(String.self, forKey: .welcomeQuickViewTab)
            self.welcomeHomeFeedMode = try c.decodeIfPresent(String.self, forKey: .welcomeHomeFeedMode)
            self.zoomQuality = try c.decodeIfPresent(Int.self, forKey: .zoomQuality) ?? 1
            self.feedPreviewQuality = try c.decodeIfPresent(Int.self, forKey: .feedPreviewQuality) ?? 1
            self.pictureQuality = try c.decodeIfPresent(Int.self, forKey: .pictureQuality) ?? 2
            self.mangaQuality = try c.decodeIfPresent(Int.self, forKey: .mangaQuality) ?? 2
            self.crossCount = try c.decodeIfPresent(Int.self, forKey: .crossCount) ?? 2
            self.hCrossCount = try c.decodeIfPresent(Int.self, forKey: .hCrossCount) ?? 3
            self.crossAdapt = try c.decodeIfPresent(Bool.self, forKey: .crossAdapt) ?? false
            self.crossAdaptWidth = try c.decodeIfPresent(Int.self, forKey: .crossAdaptWidth) ?? 100
            self.hCrossAdapt = try c.decodeIfPresent(Bool.self, forKey: .hCrossAdapt) ?? false
            self.hCrossAdaptWidth = try c.decodeIfPresent(Int.self, forKey: .hCrossAdaptWidth) ?? 100
            self.themeMode = try c.decodeIfPresent(Int.self, forKey: .themeMode) ?? 0
            self.seedColorARGB = try c.decodeIfPresent(Int.self, forKey: .seedColorARGB) ?? AppSettingsStore.defaultSeedColorARGB
            self.padMode = try c.decodeIfPresent(Int.self, forKey: .padMode)
            self.padPortraitTwoColumn = try c.decodeIfPresent(Bool.self, forKey: .padPortraitTwoColumn)
            self.allowPhoneLandscape = try c.decodeIfPresent(Bool.self, forKey: .allowPhoneLandscape)
            let decodedNetMode = try c.decodeIfPresent(String.self, forKey: .networkMode) ?? NetworkMode.standard.rawValue
            self.networkMode = decodedNetMode
            self.oauthNetworkMode = try c.decodeIfPresent(String.self, forKey: .oauthNetworkMode) ?? decodedNetMode
            self.rawPictureSource = try c.decodeIfPresent(String.self, forKey: .rawPictureSource) ?? AppSettingsStore.defaultImageHost
            self.nsfwAppSwitcherMask = try c.decodeIfPresent(Bool.self, forKey: .nsfwAppSwitcherMask) ?? false
            self.r18FilterRule = try c.decodeIfPresent(String.self, forKey: .r18FilterRule) ?? ContentFilterRule.mask.rawValue
            self.r18gFilterRule = try c.decodeIfPresent(String.self, forKey: .r18gFilterRule) ?? ContentFilterRule.hide.rawValue
            self.spoilerFilterRule = try c.decodeIfPresent(String.self, forKey: .spoilerFilterRule) ?? ContentFilterRule.show.rawValue
            self.aiFilterRule = try c.decodeIfPresent(String.self, forKey: .aiFilterRule) ?? ContentFilterRule.show.rawValue
            self.filterHistoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .filterHistoryEnabled)
            self.appLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .appLockEnabled) ?? false
            self.historyStatsLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .historyStatsLockEnabled)
            self.appLockTimeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .appLockTimeoutSeconds) ?? 0
            self.maxRunningTask = try c.decodeIfPresent(Int.self, forKey: .maxRunningTask)
            self.imageCacheLimitMB = try c.decodeIfPresent(Int.self, forKey: .imageCacheLimitMB)
            self.saveAfterStar = try c.decodeIfPresent(Bool.self, forKey: .saveAfterStar) ?? false
            self.starAfterSave = try c.decodeIfPresent(Bool.self, forKey: .starAfterSave) ?? false
            self.followAfterStar = try c.decodeIfPresent(Bool.self, forKey: .followAfterStar) ?? false
            self.defaultPrivateLike = try c.decodeIfPresent(Bool.self, forKey: .defaultPrivateLike) ?? false
            self.autoTagWhenStar = try c.decodeIfPresent(Bool.self, forKey: .autoTagWhenStar) ?? false
            self.longPressSaveConfirm = try c.decodeIfPresent(Bool.self, forKey: .longPressSaveConfirm) ?? false
            self.illustDetailSaveSkipLongPress = try c.decodeIfPresent(Bool.self, forKey: .illustDetailSaveSkipLongPress) ?? false
            self.swipeChangeArtwork = try c.decodeIfPresent(Bool.self, forKey: .swipeChangeArtwork) ?? true
            self.artworkRightEdgeBack = try c.decodeIfPresent(Bool.self, forKey: .artworkRightEdgeBack) ?? true
            self.mangaZoomRTL = try c.decodeIfPresent(Bool.self, forKey: .mangaZoomRTL) ?? false
            self.detailArtworkAvoidStatusBar = try c.decodeIfPresent(Bool.self, forKey: .detailArtworkAvoidStatusBar); self.longPressDirectDownload = try c.decodeIfPresent(Bool.self, forKey: .longPressDirectDownload)
            self.saveImageEmbedMetadata = try c.decodeIfPresent(Bool.self, forKey: .saveImageEmbedMetadata); self.saveImageMetadataFieldOrder = try c.decodeIfPresent([String].self, forKey: .saveImageMetadataFieldOrder); self.saveImageMetadataEnabledFields = try c.decodeIfPresent([String].self, forKey: .saveImageMetadataEnabledFields)
            self.feedAIBadge = try c.decodeIfPresent(Bool.self, forKey: .feedAIBadge) ?? true
            self.hapticFeedback = try c.decodeIfPresent(Bool.self, forKey: .hapticFeedback) ?? true
            self.rankingModeList = try c.decodeIfPresent([String].self, forKey: .rankingModeList) ?? []
            self.widgetIllustType = try c.decodeIfPresent(String.self, forKey: .widgetIllustType) ?? "recom"
            self.widgetNsfwPolicy = try c.decodeIfPresent(String.self, forKey: .widgetNsfwPolicy)
            self.bookTagList = try c.decodeIfPresent([String].self, forKey: .bookTagList) ?? []
            self.novelFontSize = try c.decodeIfPresent(Double.self, forKey: .novelFontSize) ?? 16.0
            self.novelLineSpacing = try c.decodeIfPresent(Double.self, forKey: .novelLineSpacing) ?? 1.65
            self.novelReaderFontFamily = try c.decodeIfPresent(String.self, forKey: .novelReaderFontFamily) ?? "system"
            self.novelReadingMode = try c.decodeIfPresent(String.self, forKey: .novelReadingMode) ?? "scroll"
            self.novelBilingualMode = try c.decodeIfPresent(Bool.self, forKey: .novelBilingualMode) ?? false
            self.novelPageTurnStyle = try c.decodeIfPresent(String.self, forKey: .novelPageTurnStyle)
            self.novelReaderTheme = try c.decodeIfPresent(String.self, forKey: .novelReaderTheme)
            self.novelLastDayTheme = try c.decodeIfPresent(String.self, forKey: .novelLastDayTheme)
            self.novelMarginPreset = try c.decodeIfPresent(String.self, forKey: .novelMarginPreset)
            self.novelBoldText = try c.decodeIfPresent(Bool.self, forKey: .novelBoldText)
            self.novelFirstLineIndent = try c.decodeIfPresent(Bool.self, forKey: .novelFirstLineIndent)
            self.novelKeepScreenAwake = try c.decodeIfPresent(Bool.self, forKey: .novelKeepScreenAwake)
            self.novelJustifiedText = try c.decodeIfPresent(Bool.self, forKey: .novelJustifiedText)
            self.novelParagraphSpacing = try c.decodeIfPresent(Double.self, forKey: .novelParagraphSpacing)
            self.novelImmersiveStatusBar = try c.decodeIfPresent(Bool.self, forKey: .novelImmersiveStatusBar)
            self.updateCheckFrequency = try c.decodeIfPresent(String.self, forKey: .updateCheckFrequency)
            self.anonymousUsageCountingEnabled = try c.decodeIfPresent(Bool.self, forKey: .anonymousUsageCountingEnabled)
            self.browsingStatsEnabled = try c.decodeIfPresent(Bool.self, forKey: .browsingStatsEnabled)
            self.browsingStatsHideR18 = try c.decodeIfPresent(Bool.self, forKey: .browsingStatsHideR18)
            self.completedOOBESteps = try c.decodeIfPresent([String].self, forKey: .completedOOBESteps)
            self.muteDataBase64 = try c.decodeIfPresent(String.self, forKey: .muteDataBase64)
            self.tagHistoryJSONBase64 = try c.decodeIfPresent(String.self, forKey: .tagHistoryJSONBase64)
            self.illustHistoryJSONBase64 = try c.decodeIfPresent(String.self, forKey: .illustHistoryJSONBase64)
            self.novelHistoryJSONBase64 = try c.decodeIfPresent(String.self, forKey: .novelHistoryJSONBase64)
            self.browsingStatsJSONBase64 = try c.decodeIfPresent(String.self, forKey: .browsingStatsJSONBase64); self.v3Fields = try c.decodeIfPresent(AppSettingsV3BackupFields.self, forKey: .v3Fields)
        }
    }

    public func exportFullBackupJSON(
        muteStore: MuteStore? = nil,
        tagHistoryStore: TagHistoryStore? = nil,
        illustHistoryStore: IllustHistoryStore? = nil,
        novelHistoryStore: NovelHistoryStore? = nil,
        browsingStatsStore: BrowsingStatsStore? = nil, bookmarkTagIndexStore: LocalBookmarkTagIndexStore? = nil,
        options: FullBackupExportOptions = FullBackupExportOptions()
    ) throws -> Data {
        let muteBase64 = try muteStore.map { try $0.exportJSON().base64EncodedString() }
        let tagHistBase64 = try tagHistoryStore.map { try $0.exportJSON().base64EncodedString() }
        let illustHistBase64: String? = options.includeIllustHistory
            ? try illustHistoryStore.map { try $0.exportJSON().base64EncodedString() }
            : nil
        let novelHistBase64: String? = options.includeNovelHistory
            ? try novelHistoryStore.map { try $0.exportJSON().base64EncodedString() }
            : nil
        let statsBase64: String? = options.includeBrowsingStats
            ? try browsingStatsStore.map { try $0.exportJSON().base64EncodedString() }
            : nil

        let completedStepRaw = OOBEStep.allCases
            .filter { completedOOBESteps.contains($0) }
            .map(\.rawValue)

        let payload = FullSettingsBackupPayload(
            languageNum: languageNum,
            welcomePageType: welcomePageType,
            welcomeQuickViewTab: welcomeQuickViewTab,
            welcomeHomeFeedMode: welcomeHomeFeedMode,
            zoomQuality: zoomQuality,
            feedPreviewQuality: feedPreviewQuality,
            pictureQuality: pictureQuality,
            mangaQuality: mangaQuality,
            crossCount: crossCount,
            hCrossCount: hCrossCount,
            crossAdapt: crossAdapt,
            crossAdaptWidth: crossAdaptWidth,
            hCrossAdapt: hCrossAdapt,
            hCrossAdaptWidth: hCrossAdaptWidth,
            themeMode: themeMode,
            seedColorARGB: seedColorARGB,
            padPortraitTwoColumn: padPortraitTwoColumn,
            allowPhoneLandscape: allowPhoneLandscape,
            networkMode: networkMode.rawValue,
            oauthNetworkMode: oauthNetworkMode.rawValue,
            rawPictureSource: rawPictureSource,
            nsfwAppSwitcherMask: nsfwAppSwitcherMask,
            r18FilterRule: r18FilterRule.rawValue,
            r18gFilterRule: r18gFilterRule.rawValue,
            spoilerFilterRule: spoilerFilterRule.rawValue,
            aiFilterRule: aiFilterRule.rawValue,
            filterHistoryEnabled: filterHistoryEnabled,
            appLockEnabled: appLockEnabled,
            historyStatsLockEnabled: historyStatsLockEnabled,
            appLockTimeoutSeconds: appLockTimeoutSeconds,
            maxRunningTask: maxRunningTask,
            imageCacheLimitMB: imageCacheLimitMB,
            saveAfterStar: saveAfterStar,
            starAfterSave: starAfterSave,
            followAfterStar: followAfterStar,
            defaultPrivateLike: defaultPrivateLike,
            autoTagWhenStar: autoTagWhenStar,
            longPressSaveConfirm: longPressSaveConfirm,
            illustDetailSaveSkipLongPress: illustDetailSaveSkipLongPress,
            swipeChangeArtwork: swipeChangeArtwork,
            artworkRightEdgeBack: artworkRightEdgeBack,
            mangaZoomRTL: mangaZoomRTL, detailArtworkAvoidStatusBar: detailArtworkAvoidStatusBar, longPressDirectDownload: longPressDirectDownload, saveImageEmbedMetadata: saveImageEmbedMetadata, saveImageMetadataFieldOrder: saveImageMetadataFieldOrder.map(\.rawValue), saveImageMetadataEnabledFields: ImageMetadataField.defaultOrder.filter { saveImageMetadataEnabledFields.contains($0) }.map(\.rawValue),
            feedAIBadge: feedAIBadge,
            hapticFeedback: hapticFeedback,
            rankingModeList: rankingModeList,
            widgetIllustType: widgetIllustType,
            widgetNsfwPolicy: widgetNsfwPolicy.rawValue,
            bookTagList: bookTagList,
            novelFontSize: novelFontSize,
            novelLineSpacing: novelLineSpacing,
            novelReaderFontFamily: novelReaderFontFamily,
            novelReadingMode: novelReadingMode,
            novelBilingualMode: novelBilingualMode,
            novelPageTurnStyle: novelPageTurnStyle,
            novelReaderTheme: novelReaderTheme,
            novelLastDayTheme: novelLastDayTheme,
            novelMarginPreset: novelMarginPreset,
            novelBoldText: novelBoldText,
            novelFirstLineIndent: novelFirstLineIndent,
            novelKeepScreenAwake: novelKeepScreenAwake,
            novelJustifiedText: novelJustifiedText,
            novelParagraphSpacing: novelParagraphSpacing,
            novelImmersiveStatusBar: novelImmersiveStatusBar,
            updateCheckFrequency: updateCheckFrequency.rawValue,
            anonymousUsageCountingEnabled: anonymousUsageCountingEnabled,
            browsingStatsEnabled: browsingStatsEnabled,
            browsingStatsHideR18: browsingStatsHideR18,
            completedOOBESteps: completedStepRaw.isEmpty ? nil : completedStepRaw,
            muteDataBase64: muteBase64,
            tagHistoryJSONBase64: tagHistBase64,
            illustHistoryJSONBase64: illustHistBase64,
            novelHistoryJSONBase64: novelHistBase64,
            browsingStatsJSONBase64: statsBase64, v3Fields: try makeV3BackupFields(bookmarkTagIndexStore: bookmarkTagIndexStore)
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(payload)
    }

    /// Imports `FullSettingsBackupPayload` (v1/v2/v3 with optional histories & stats), standalone
    /// `BrowsingStatsExportPayload`, standalone illust/novel history JSON arrays, OR legacy
    /// `ExportTagHistoryPayload` seamlessly.
    @discardableResult
    public func importFullBackupJSON(
        _ data: Data,
        muteStore: MuteStore? = nil,
        tagHistoryStore: TagHistoryStore? = nil,
        illustHistoryStore: IllustHistoryStore? = nil,
        novelHistoryStore: NovelHistoryStore? = nil,
        browsingStatsStore: BrowsingStatsStore? = nil, bookmarkTagIndexStore: LocalBookmarkTagIndexStore? = nil,
        canEnableAppLock: (() -> Bool)? = nil
    ) throws -> FullBackupImportSummary {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601

        // 1. Full settings backup payload (v1 / v2 / v3)
        if let full = try? dec.decode(FullSettingsBackupPayload.self, from: data) {
            var summary = FullBackupImportSummary(importedSettings: true)
            var didMutateSettings = false
            var didImportMute = false
            var didChangeStats = false
            defer {
                if didImportMute { NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self) }
                if didChangeStats { NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange, object: self) }
                if didMutateSettings {
                    notifyChange([.appearance, .layout, .language, .network, .contentFilter, .rankingModes, .novelReader, .other, .storage])
                }
            }

            // Batch-write all properties silently, then emit a single merged notification to avoid a ~50x notification storm.
            try performBatchUpdate {
                didMutateSettings = true
                languageNum = full.languageNum
                welcomePageType = full.welcomePageType
                if let qvTab = full.welcomeQuickViewTab { welcomeQuickViewTab = qvTab }
                if let homeMode = full.welcomeHomeFeedMode { welcomeHomeFeedMode = homeMode }
                zoomQuality = full.zoomQuality
                feedPreviewQuality = full.feedPreviewQuality
                pictureQuality = full.pictureQuality
                mangaQuality = full.mangaQuality
                crossCount = full.crossCount
                hCrossCount = full.hCrossCount
                crossAdapt = full.crossAdapt
                crossAdaptWidth = full.crossAdaptWidth
                hCrossAdapt = full.hCrossAdapt
                hCrossAdaptWidth = full.hCrossAdaptWidth
                themeMode = full.themeMode
                seedColorARGB = full.seedColorARGB
                if let padPortrait = full.padPortraitTwoColumn { padPortraitTwoColumn = padPortrait }
                if let phoneLandscape = full.allowPhoneLandscape { allowPhoneLandscape = phoneLandscape }
                // 用户决策：导入旧版备份时，遗留 compat 自动归一化为 standard，且 OAuth 与 API 模式保持统一。
                networkMode = NetworkMode(rawValue: full.networkMode) ?? .standard
                rawPictureSource = full.rawPictureSource
                nsfwAppSwitcherMask = full.nsfwAppSwitcherMask
                if let r = ContentFilterRule.fromPersistedRawValue(full.r18FilterRule) { r18FilterRule = r }
                if let r = ContentFilterRule.fromPersistedRawValue(full.r18gFilterRule) { r18gFilterRule = r }
                if let r = ContentFilterRule.fromPersistedRawValue(full.spoilerFilterRule) { spoilerFilterRule = r }
                if let r = ContentFilterRule.fromPersistedRawValue(full.aiFilterRule) { aiFilterRule = r }
                if let fHist = full.filterHistoryEnabled { filterHistoryEnabled = fHist }
                if let rawPolicy = full.widgetNsfwPolicy, let p = WidgetNsfwPolicy(rawValue: rawPolicy) {
                    widgetNsfwPolicy = p
                }
                if full.appLockEnabled {
                    let supported = canEnableAppLock?() ?? Self.deviceSupportsAppLock()
                    if supported {
                        appLockEnabled = true
                    } else {
                        appLockEnabled = false
                        summary.skippedAppLockDueToUnsupportedDevice = true
                    }
                } else {
                    appLockEnabled = false
                }
                if let hLock = full.historyStatsLockEnabled { historyStatsLockEnabled = hLock }
                appLockTimeoutSeconds = full.appLockTimeoutSeconds
                if let maxTasks = full.maxRunningTask { maxRunningTask = maxTasks }
                if let cacheLimitMB = full.imageCacheLimitMB { imageCacheLimitMB = cacheLimitMB }
                saveAfterStar = full.saveAfterStar
                starAfterSave = full.starAfterSave
                followAfterStar = full.followAfterStar
                defaultPrivateLike = full.defaultPrivateLike
                autoTagWhenStar = full.autoTagWhenStar
                longPressSaveConfirm = full.longPressSaveConfirm
                illustDetailSaveSkipLongPress = full.illustDetailSaveSkipLongPress
                swipeChangeArtwork = full.swipeChangeArtwork
                artworkRightEdgeBack = full.artworkRightEdgeBack
                mangaZoomRTL = full.mangaZoomRTL
                applyIssue67BackupFields(from: full); try applyV3BackupFields(full.v3Fields, bookmarkTagIndexStore: bookmarkTagIndexStore)
                feedAIBadge = full.feedAIBadge
                hapticFeedback = full.hapticFeedback
                if !full.rankingModeList.isEmpty { rankingModeList = full.rankingModeList }
                widgetIllustType = full.widgetIllustType
                var seenBookTags = Set<String>()
                bookTagList = full.bookTagList.filter { seenBookTags.insert($0).inserted }
                novelFontSize = full.novelFontSize
                novelLineSpacing = full.novelLineSpacing
                novelReaderFontFamily = full.novelReaderFontFamily
                novelReadingMode = full.novelReadingMode
                novelBilingualMode = full.novelBilingualMode
                if let turnStyle = full.novelPageTurnStyle { novelPageTurnStyle = turnStyle }
                if let lastDay = full.novelLastDayTheme { novelLastDayTheme = lastDay }
                if let theme = full.novelReaderTheme { novelReaderTheme = theme }
                if let margin = full.novelMarginPreset { novelMarginPreset = margin }
                if let bold = full.novelBoldText { novelBoldText = bold }
                if let indent = full.novelFirstLineIndent { novelFirstLineIndent = indent }
                if let awake = full.novelKeepScreenAwake { novelKeepScreenAwake = awake }
                if let justified = full.novelJustifiedText { novelJustifiedText = justified }
                if let paragraphSpacing = full.novelParagraphSpacing { novelParagraphSpacing = paragraphSpacing }
                if let immersiveStatusBar = full.novelImmersiveStatusBar { novelImmersiveStatusBar = immersiveStatusBar }
                if let freqRaw = full.updateCheckFrequency, let freq = UpdateCheckFrequency(rawValue: freqRaw) {
                    updateCheckFrequency = freq
                }
                if let anonymousCounting = full.anonymousUsageCountingEnabled {
                    anonymousUsageCountingEnabled = anonymousCounting
                }
                if let statsEnabled = full.browsingStatsEnabled {
                    if statsEnabled != browsingStatsEnabled { didChangeStats = true }
                    browsingStatsEnabled = statsEnabled
                }
                if let hideR18 = full.browsingStatsHideR18 {
                    if hideR18 != browsingStatsHideR18 { didChangeStats = true }
                    browsingStatsHideR18 = hideR18
                }
                if let stepRaws = full.completedOOBESteps {
                    let importedSteps = stepRaws.compactMap(OOBEStep.init(rawValue:))
                    if !importedSteps.isEmpty {
                        markOOBEStepsCompleted(importedSteps)
                    }
                }
                if let muteB64 = full.muteDataBase64, let muteData = Data(base64Encoded: muteB64) {
                    try muteStore?.importJSON(muteData)
                    didImportMute = true
                }
                if let tagB64 = full.tagHistoryJSONBase64, let tagData = Data(base64Encoded: tagB64) {
                    try tagHistoryStore?.importJSON(tagData)
                }
                if let illustB64 = full.illustHistoryJSONBase64, let illustData = Data(base64Encoded: illustB64) {
                    if let illustHistoryStore {
                        try illustHistoryStore.importJSON(illustData)
                        summary.importedIllustHistory = true
                    }
                }
                if let novelB64 = full.novelHistoryJSONBase64, let novelData = Data(base64Encoded: novelB64) {
                    if let novelHistoryStore {
                        try novelHistoryStore.importJSON(novelData)
                        summary.importedNovelHistory = true
                    }
                }
                if let statsB64 = full.browsingStatsJSONBase64, let statsData = Data(base64Encoded: statsB64) {
                    if let browsingStatsStore {
                        try browsingStatsStore.importJSON(statsData)
                        summary.importedBrowsingStats = true
                        didChangeStats = true
                    }
                }
            }
            return summary
        }

        // 2. Standalone browsing statistics or local bookmark tag index backup payload
        if let statsPayload = try? dec.decode(BrowsingStatsExportPayload.self, from: data),
           statsPayload.backupFormat == BrowsingStatsExportPayload.formatIdentifier, let browsingStatsStore {
            try browsingStatsStore.importJSON(data)
            NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange, object: self)
            return FullBackupImportSummary(importedBrowsingStats: true)
        }
        if (try? dec.decode(LocalBookmarkTagIndexSnapshot.self, from: data)) != nil, let bookmarkTagIndexStore {
            try bookmarkTagIndexStore.importJSON(data); return FullBackupImportSummary()
        }

        // 3. Standalone illust / novel browsing history JSON arrays (including valid empty `[]` exports)
        if let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            if let first = rawArray.first {
                if first["illust_id"] != nil, let illustHistoryStore {
                    try illustHistoryStore.importJSON(data)
                    return FullBackupImportSummary(importedIllustHistory: true)
                }
                if first["novel_id"] != nil, let novelHistoryStore {
                    try novelHistoryStore.importJSON(data)
                    return FullBackupImportSummary(importedNovelHistory: true)
                }
            } else {
                return FullBackupImportSummary()
            }
        }

        // 4. Fallback: legacy tag-only JSON backup remains importable so old backups never break.
        if let legacy = try? JSONDecoder().decode(ExportTagHistoryPayload.self, from: data),
           (legacy.bookTags != nil || legacy.tagHisotry != nil) {
            if legacy.bookTags != nil {
                try importBookTagsJSON(data)
            }
            if legacy.tagHisotry != nil {
                try tagHistoryStore?.importJSON(data)
            }
            return FullBackupImportSummary(importedLegacyTagsOnly: true)
        }

        throw NSError(
            domain: "PixAPCore.AppSettingsStore",
            code: 422,
            userInfo: [NSLocalizedDescriptionKey: "Unrecognized backup file format"]
        )
    }
}

// 用户决策：按页记录每个 OOBE 页的完成状态，未来每新增或升级 OOBE 页统一注册到此枚举。
// 本次网络模式精简后，新版网络 OOBE 页视为拓展页（rawValue `"network_v2"`），所有未完成新版网络选择的老用户升级后均会补跑一次；
// 若同时未完成统计 OOBE，则严格按本枚举声明顺序（语言 → 网络 → 统计）依次补跑。
public enum OOBEStep: String, CaseIterable, Codable, Sendable, Identifiable {
    case language = "language"
    case network = "network_v2"
    case browsingStats = "browsing_stats"

    public var id: String { rawValue }

    /// 旧版本在引入分步记录前已包含的基础步骤（兼容旧版 `guide_enable == false` 升级迁移：仅视为已完成语言页，新版网络与统计页按顺序补跑）。
    public static let legacyBasicSteps: [OOBEStep] = [.language]
}
