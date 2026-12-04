import Foundation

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

    /// True only when a setting change can alter server-returned feed payloads or visibility filters.
    public var requiresFeedRefetch: Bool {
        !isDisjoint(with: [.language, .network, .contentFilter])
    }

    /// True when local grid columns, card badges, NSFW overlay style, or theme colors changed.
    public var requiresLayoutRefresh: Bool {
        !isDisjoint(with: [.layout, .appearance])
    }
}

public enum NetworkMode: String, Codable, CaseIterable, Sendable {
    case standard = "standard"
    case compat = "compat"
    case ech = "ech"

    public static let selectableValues: [NetworkMode] = [.standard, .compat, .ech]

    public var usesCompatibleConnection: Bool { self != .standard }
    public var allowsImageSource: Bool { self != .standard }
}

public enum NsfwDisplayMode: String, Codable, CaseIterable, Sendable {
    case mask = "mask"
    case replace = "replace"
    case show = "show"
}

/// 4-dimension content display / filtering rule inspired by Pixiv-SwiftUI while
/// preserving PixAP's native `NsfwStarMaskView` (`mask` starry blur & `replace` placeholder).
public enum ContentFilterRule: String, Codable, CaseIterable, Sendable {
    case show = "show"
    case mask = "mask"
    case replace = "replace"
    case hide = "hide"
    case only = "only"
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

/// 100% `UserDefaults`-compatible settings store reading and writing exact legacy keys:
/// - Live mode: `flutter.<key>`
/// - Demo mode: `pixap.demo.<key>`
/// - Global DemoMode flag: `flutter.demo_mode_enabled`
/// - Widget source mirror: App Group `group.com.duke486.pixez.ipad` key `widget_illust_type`
public final class AppSettingsStore: @unchecked Sendable {
    public static let demoEnabledKey = "flutter.demo_mode_enabled"
    public static let defaultImageHost = "i.pximg.net"
    public static let mirrorImageHost = "i.pixiv.re"
    public static let defaultSaveFormat = "{illust_id}_p{part}"
    public static let defaultSeedColorARGB: Int = 0xFF42A5F5

    public static let allRankingModeKeys: [String] = [
        "day", "day_male", "day_female", "week_original", "week_rookie",
        "week", "month", "day_ai", "day_r18_ai", "day_r18", "week_r18", "week_r18g"
    ]
    public static let demoRankingModeKeys: [String] = [
        "day", "day_male", "day_female", "week_original", "week_rookie",
        "week", "month", "day_ai"
    ]

    public let defaults: UserDefaults
    public let appGroupDefaults: UserDefaults?
    public let isDemoMode: Bool
    public let isPadDevice: Bool
    private let prefix: String
    private let lock = NSLock()

    public init(
        defaults: UserDefaults = .standard,
        appGroupDefaults: UserDefaults? = UserDefaults(suiteName: StorageLocations.appGroupIdentifier),
        isDemoMode: Bool? = nil,
        isPadDevice: Bool = false
    ) {
        self.defaults = defaults
        self.appGroupDefaults = appGroupDefaults
        let demo = isDemoMode ?? defaults.bool(forKey: Self.demoEnabledKey)
        self.isDemoMode = demo
        self.isPadDevice = isPadDevice
        self.prefix = demo ? "pixap.demo." : "flutter."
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

    private func k(_ raw: String) -> String { prefix + raw }

    private func novelReaderKey(_ suffix: String) -> String {
        isDemoMode ? "pixap.demo.novel.reader.\(suffix)" : "pixap.novel.reader.\(suffix)"
    }

    private func notifyChange(_ category: AppSettingsChangeCategory = .other) {
        NotificationCenter.default.postOnMain(
            name: .pixapSettingsDidChange,
            object: self,
            userInfo: [Self.changeCategoryUserInfoKey: category.rawValue]
        )
    }

    // MARK: - Demo Mode Toggle & Snapshot

    public static func isDemoModeEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: demoEnabledKey)
    }

    /// Copies display preferences from `flutter.*` to `pixap.demo.*` when entering DemoMode
    /// (preserving real settings untouched) and updates `flutter.demo_mode_enabled`.
    public static func setDemoModeEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        if enabled {
            for name in ["language_num", "cross_count", "h_cross_count", "theme_mode"] {
                if let val = defaults.object(forKey: "flutter." + name) {
                    defaults.set(val, forKey: "pixap.demo." + name)
                }
            }
        }
        defaults.set(enabled, forKey: demoEnabledKey)
        NotificationCenter.default.postOnMain(name: .pixapDemoModeRestartRequested, object: enabled)
    }

    // MARK: - Migrations (1:1 parity with `UserSetting`)

    private func runMigrationsIfNeeded() {
        lock.withLock {
            // 1) Network mode migration from legacy `network_mode` / `disable_bypass_sni`
            let apiKey = k("network_mode_app_api_pixiv_net")
            let oauthKey = k("network_mode_oauth_secure_pixiv_net")
            if defaults.string(forKey: apiKey) == nil || defaults.string(forKey: oauthKey) == nil {
                let legacyMode = defaults.string(forKey: k("network_mode"))
                let migrated: NetworkMode
                if let legacyMode, let parsed = NetworkMode(rawValue: legacyMode) {
                    migrated = parsed
                } else if defaults.object(forKey: k("disable_bypass_sni")) != nil {
                    let disabled = defaults.bool(forKey: k("disable_bypass_sni"))
                    migrated = disabled ? .standard : .ech
                } else {
                    migrated = .standard
                }
                if defaults.string(forKey: apiKey) == nil {
                    defaults.set(migrated.rawValue, forKey: apiKey)
                }
                if defaults.string(forKey: oauthKey) == nil {
                    defaults.set(migrated.rawValue, forKey: oauthKey)
                }
                defaults.removeObject(forKey: k("network_mode"))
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
                    defaults.set(legacyRule.rawValue, forKey: k("filter_rule_r18g"))
                }
            }
        }
    }

    private func seedDemoDefaultsIfNeeded() {
        lock.withLock {
            if !defaults.bool(forKey: k("demo_rank_seeded")) {
                defaults.set(Self.demoRankingModeKeys, forKey: k("mode_list"))
                defaults.set(true, forKey: k("demo_rank_seeded"))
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
        get { defaults.bool(forKey: k("cross_adapt")) }
        set {
            guard newValue != crossAdapt else { return }
            defaults.set(newValue, forKey: k("cross_adapt"))
            notifyChange(.layout)
        }
    }

    public var crossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("cross_adapt_width")) != nil else { return 100 }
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
        get { defaults.bool(forKey: k("h_cross_adapt")) }
        set {
            guard newValue != hCrossAdapt else { return }
            defaults.set(newValue, forKey: k("h_cross_adapt"))
            notifyChange(.layout)
        }
    }

    public var hCrossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("h_cross_adapt_width")) != nil else { return 100 }
            return min(max(defaults.integer(forKey: k("h_cross_adapt_width")), 50), 2160)
        }
        set {
            let clamped = min(max(newValue, 50), 2160)
            guard clamped != hCrossAdaptWidth else { return }
            defaults.set(clamped, forKey: k("h_cross_adapt_width"))
            notifyChange(.layout)
        }
    }

    public func effectiveColumns(isLandscape: Bool, containerWidth: Double) -> Int {
        if isLandscape {
            if hCrossAdapt {
                return max(2, Int(floor(containerWidth / Double(max(50, hCrossAdaptWidth)))))
            }
            return max(2, hCrossCount)
        } else {
            if crossAdapt {
                return max(2, Int(floor(containerWidth / Double(max(50, crossAdaptWidth)))))
            }
            return max(2, crossCount)
        }
    }

    public var themeMode: Int {
        get { defaults.integer(forKey: k("theme_mode")) }
        set {
            let clamped = min(max(0, newValue), 2)
            guard clamped != themeMode else { return }
            defaults.set(clamped, forKey: k("theme_mode"))
            notifyChange(.appearance)
        }
    }

    public var appearanceName: String {
        switch themeMode {
        case 1: return "light"
        case 2: return "dark"
        default: return "system"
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

    public var isAMOLED: Bool {
        get { defaults.bool(forKey: k("is_amoled")) }
        set {
            guard newValue != isAMOLED else { return }
            defaults.set(newValue, forKey: k("is_amoled"))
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

    public var padMode: Int {
        get { defaults.integer(forKey: k("pad_mode")) }
        set {
            guard newValue != padMode else { return }
            defaults.set(newValue, forKey: k("pad_mode"))
            notifyChange(.layout)
        }
    }

    // MARK: - Network Settings

    public var networkMode: NetworkMode {
        get { NetworkMode(rawValue: defaults.string(forKey: k("network_mode_app_api_pixiv_net")) ?? "") ?? .standard }
        set {
            guard newValue != networkMode else { return }
            defaults.set(newValue.rawValue, forKey: k("network_mode_app_api_pixiv_net"))
            notifyChange(.network)
        }
    }

    public var oauthNetworkMode: NetworkMode {
        get { NetworkMode(rawValue: defaults.string(forKey: k("network_mode_oauth_secure_pixiv_net")) ?? "") ?? .standard }
        set {
            guard newValue != oauthNetworkMode else { return }
            defaults.set(newValue.rawValue, forKey: k("network_mode_oauth_secure_pixiv_net"))
            notifyChange(.network)
        }
    }

    public var rawPictureSource: String {
        get {
            let v = defaults.string(forKey: k("picture_source"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? Self.defaultImageHost : v
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved = trimmed.isEmpty ? Self.defaultImageHost : trimmed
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
                defaults.set(newValue.rawValue, forKey: k("nsfw_display_mode"))
                // Keep `flutter.nsfw_display_mode` synced in live mode (and also mirror when in demo so UI controllers reading `UserDefaults` see instant changes).
                defaults.set(newValue.rawValue, forKey: "flutter.nsfw_display_mode")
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
                   let rule = ContentFilterRule(rawValue: raw) {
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
            guard newValue != r18FilterRule else { return }
            lock.withLock {
                defaults.set(newValue.rawValue, forKey: k("filter_rule_r18"))
                switch newValue {
                case .mask:
                    defaults.set(NsfwDisplayMode.mask.rawValue, forKey: k("nsfw_display_mode"))
                    defaults.set(NsfwDisplayMode.mask.rawValue, forKey: "flutter.nsfw_display_mode")
                case .replace:
                    defaults.set(NsfwDisplayMode.replace.rawValue, forKey: k("nsfw_display_mode"))
                    defaults.set(NsfwDisplayMode.replace.rawValue, forKey: "flutter.nsfw_display_mode")
                case .show, .only:
                    defaults.set(NsfwDisplayMode.show.rawValue, forKey: k("nsfw_display_mode"))
                    defaults.set(NsfwDisplayMode.show.rawValue, forKey: "flutter.nsfw_display_mode")
                case .hide:
                    defaults.set(NsfwDisplayMode.replace.rawValue, forKey: k("nsfw_display_mode"))
                    defaults.set(NsfwDisplayMode.replace.rawValue, forKey: "flutter.nsfw_display_mode")
                }
            }
            notifyChange([.contentFilter, .layout])
        }
    }

    public var r18gFilterRule: ContentFilterRule {
        get {
            lock.withLock {
                if let raw = defaults.string(forKey: k("filter_rule_r18g")),
                   let rule = ContentFilterRule(rawValue: raw) {
                    return rule
                }
                return .mask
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
                   let rule = ContentFilterRule(rawValue: raw) {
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
                   let rule = ContentFilterRule(rawValue: raw) {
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

    private func nsfwDisplayModeUnlocked() -> NsfwDisplayMode {
        if let raw = defaults.string(forKey: k("nsfw_display_mode")), let mode = NsfwDisplayMode(rawValue: raw) {
            return mode
        }
        if defaults.object(forKey: k("h_is_not_allow")) != nil {
            return defaults.bool(forKey: k("h_is_not_allow")) ? .replace : .show
        }
        return .mask
    }

    // MARK: - Global App Lock (Biometrics / Passcode)

    public var appLockEnabled: Bool {
        get { defaults.bool(forKey: k("app_lock_enabled")) }
        set { defaults.set(newValue, forKey: k("app_lock_enabled")); notifyChange() }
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

    public var useSauceNaoWebView: Bool {
        get { defaults.bool(forKey: k("use_sauce_nao_webview")) }
        set { defaults.set(newValue, forKey: k("use_sauce_nao_webview")); notifyChange() }
    }

    /// Optional personal SauceNAO API key to bypass anonymous daily rate limits.
    public var sauceNaoApiKey: String {
        get { defaults.string(forKey: k("saucenao_api_key"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != sauceNaoApiKey else { return }
            defaults.set(trimmed, forKey: k("saucenao_api_key"))
            notifyChange(.other)
        }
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

    // MARK: - Account, Mute, Ranking Modes, Book Tags, OOBE, Widget & Search Filters

    public var accountSelectIndex: Int {
        get { max(0, defaults.integer(forKey: k("account_select_num"))) }
        set { defaults.set(max(0, newValue), forKey: k("account_select_num")); notifyChange() }
    }

    public var banAIIllust: Bool {
        get { aiFilterRule == .hide }
        set {
            guard newValue != banAIIllust else { return }
            defaults.set(newValue, forKey: k("ban_ai_illust"))
            defaults.set((newValue ? ContentFilterRule.hide : ContentFilterRule.show).rawValue, forKey: k("filter_rule_ai"))
            notifyChange([.contentFilter, .layout])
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

    public func exportBookTagsJSON() throws -> Data {
        try JSONEncoder().encode(ExportTagHistoryPayload(tagHisotry: nil, bookTags: bookTagList))
    }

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
            let stored = defaults.stringArray(forKey: k("mode_list")) ?? []
            if !stored.isEmpty { return stored }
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
            guard defaults.object(forKey: k("guide_enable")) != nil else { return false }
            return defaults.bool(forKey: k("guide_enable")) == false
        }
        set {
            // Legacy convention: `guide_enable == false` means OOBE is completed!
            defaults.set(!newValue, forKey: k("guide_enable"))
            notifyChange()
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

    /// Novel reader font size — exact legacy key `flutter.novel_font_size` (12...32pt, default 16pt).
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
    // 用户决策：完整设置备份导出/导入覆盖所有偏好与收藏标签，因此移除旧版单独标签导出入口。

    public struct FullSettingsBackupPayload: Codable, Equatable, Sendable {
        public var schemaVersion: Int = 2
        public var exportedAt: Date = Date()
        public var languageNum: Int
        public var welcomePageType: String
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
        public var padMode: Int
        public var networkMode: String
        public var oauthNetworkMode: String
        public var rawPictureSource: String
        public var nsfwAppSwitcherMask: Bool
        public var r18FilterRule: String
        public var r18gFilterRule: String
        public var spoilerFilterRule: String
        public var aiFilterRule: String
        public var appLockEnabled: Bool
        public var appLockTimeoutSeconds: Int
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
        public var feedAIBadge: Bool
        public var hapticFeedback: Bool
        public var rankingModeList: [String]
        public var widgetIllustType: String
        public var bookTagList: [String]
        public var novelFontSize: Double
        public var novelLineSpacing: Double
        public var novelReaderFontFamily: String
        public var novelReadingMode: String
        public var novelBilingualMode: Bool
        public var novelPageTurnStyle: String?
        public var novelReaderTheme: String?
        public var novelMarginPreset: String?
        public var novelBoldText: Bool?
        public var novelFirstLineIndent: Bool?
        public var novelKeepScreenAwake: Bool?
        public var novelJustifiedText: Bool?
        public var novelParagraphSpacing: Double?
        public var novelImmersiveStatusBar: Bool?
        public var updateCheckFrequency: String?
        public var muteDataBase64: String?
        public var tagHistoryJSONBase64: String?
    }

    public func exportFullBackupJSON(
        muteStore: MuteStore? = nil,
        tagHistoryStore: TagHistoryStore? = nil
    ) throws -> Data {
        let muteBase64 = try muteStore.map { try $0.exportJSON().base64EncodedString() }
        let tagHistBase64 = try tagHistoryStore.map { try $0.exportJSON().base64EncodedString() }
        let payload = FullSettingsBackupPayload(
            languageNum: languageNum,
            welcomePageType: welcomePageType,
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
            padMode: padMode,
            networkMode: networkMode.rawValue,
            oauthNetworkMode: oauthNetworkMode.rawValue,
            rawPictureSource: rawPictureSource,
            nsfwAppSwitcherMask: nsfwAppSwitcherMask,
            r18FilterRule: r18FilterRule.rawValue,
            r18gFilterRule: r18gFilterRule.rawValue,
            spoilerFilterRule: spoilerFilterRule.rawValue,
            aiFilterRule: aiFilterRule.rawValue,
            appLockEnabled: appLockEnabled,
            appLockTimeoutSeconds: appLockTimeoutSeconds,
            saveAfterStar: saveAfterStar,
            starAfterSave: starAfterSave,
            followAfterStar: followAfterStar,
            defaultPrivateLike: defaultPrivateLike,
            autoTagWhenStar: autoTagWhenStar,
            longPressSaveConfirm: longPressSaveConfirm,
            illustDetailSaveSkipLongPress: illustDetailSaveSkipLongPress,
            swipeChangeArtwork: swipeChangeArtwork,
            artworkRightEdgeBack: artworkRightEdgeBack,
            mangaZoomRTL: mangaZoomRTL,
            feedAIBadge: feedAIBadge,
            hapticFeedback: hapticFeedback,
            rankingModeList: rankingModeList,
            widgetIllustType: widgetIllustType,
            bookTagList: bookTagList,
            novelFontSize: novelFontSize,
            novelLineSpacing: novelLineSpacing,
            novelReaderFontFamily: novelReaderFontFamily,
            novelReadingMode: novelReadingMode,
            novelBilingualMode: novelBilingualMode,
            novelPageTurnStyle: novelPageTurnStyle,
            novelReaderTheme: novelReaderTheme,
            novelMarginPreset: novelMarginPreset,
            novelBoldText: novelBoldText,
            novelFirstLineIndent: novelFirstLineIndent,
            novelKeepScreenAwake: novelKeepScreenAwake,
            novelJustifiedText: novelJustifiedText,
            novelParagraphSpacing: novelParagraphSpacing,
            novelImmersiveStatusBar: novelImmersiveStatusBar,
            updateCheckFrequency: updateCheckFrequency.rawValue,
            muteDataBase64: muteBase64,
            tagHistoryJSONBase64: tagHistBase64
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(payload)
    }

    /// Imports either the new `FullSettingsBackupPayload` OR legacy `ExportTagHistoryPayload` seamlessly.
    public func importFullBackupJSON(
        _ data: Data,
        muteStore: MuteStore? = nil,
        tagHistoryStore: TagHistoryStore? = nil
    ) throws {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let full = try? dec.decode(FullSettingsBackupPayload.self, from: data) {
            languageNum = full.languageNum
            welcomePageType = full.welcomePageType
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
            padMode = full.padMode
            if let nm = NetworkMode(rawValue: full.networkMode) { networkMode = nm }
            if let om = NetworkMode(rawValue: full.oauthNetworkMode) { oauthNetworkMode = om }
            rawPictureSource = full.rawPictureSource
            nsfwAppSwitcherMask = full.nsfwAppSwitcherMask
            if let r = ContentFilterRule(rawValue: full.r18FilterRule) { r18FilterRule = r }
            if let r = ContentFilterRule(rawValue: full.r18gFilterRule) { r18gFilterRule = r }
            if let r = ContentFilterRule(rawValue: full.spoilerFilterRule) { spoilerFilterRule = r }
            if let r = ContentFilterRule(rawValue: full.aiFilterRule) { aiFilterRule = r }
            appLockEnabled = full.appLockEnabled
            appLockTimeoutSeconds = full.appLockTimeoutSeconds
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
            feedAIBadge = full.feedAIBadge
            hapticFeedback = full.hapticFeedback
            if !full.rankingModeList.isEmpty { rankingModeList = full.rankingModeList }
            widgetIllustType = full.widgetIllustType
            bookTagList = full.bookTagList
            novelFontSize = full.novelFontSize
            novelLineSpacing = full.novelLineSpacing
            novelReaderFontFamily = full.novelReaderFontFamily
            novelReadingMode = full.novelReadingMode
            novelBilingualMode = full.novelBilingualMode
            if let turnStyle = full.novelPageTurnStyle { novelPageTurnStyle = turnStyle }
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
            if let muteB64 = full.muteDataBase64, let muteData = Data(base64Encoded: muteB64) {
                try muteStore?.importJSON(muteData)
                NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: self)
            }
            if let tagB64 = full.tagHistoryJSONBase64, let tagData = Data(base64Encoded: tagB64) {
                _ = try tagHistoryStore?.importJSON(tagData)
            }
            notifyChange([.appearance, .layout, .language, .network, .contentFilter, .rankingModes, .novelReader])
            return
        }
        // Fallback: legacy tag-only JSON backup remains importable so old backups never break.
        try importBookTagsJSON(data)
    }
}
