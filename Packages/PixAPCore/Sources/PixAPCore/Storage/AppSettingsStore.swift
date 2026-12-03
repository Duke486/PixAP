import Foundation

public extension Notification.Name {
    static let pixapSettingsDidChange = Notification.Name("com.duke486.pixap.settingsDidChange")
    static let pixapAccountDidChange = Notification.Name("com.duke486.pixap.accountDidChange")
    static let pixapMuteDidChange = Notification.Name("com.duke486.pixap.muteDidChange")
    static let pixapDemoModeRestartRequested = Notification.Name("com.duke486.pixap.demoModeRestartRequested")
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
    public static let defaultCopyInfoText = "title:{title}\npainter:{user_name}\nillust id:{illust_id}"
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

    private func k(_ raw: String) -> String { prefix + raw }

    private func notifyChange() {
        NotificationCenter.default.post(name: .pixapSettingsDidChange, object: self)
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
        NotificationCenter.default.post(name: .pixapDemoModeRestartRequested, object: enabled)
    }

    // MARK: - Migrations (1:1 parity with `UserSetting`)

    private func runMigrationsIfNeeded() {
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
    }

    private func seedDemoDefaultsIfNeeded() {
        if !defaults.bool(forKey: k("demo_rank_seeded")) {
            defaults.set(Self.demoRankingModeKeys, forKey: k("mode_list"))
            defaults.set(true, forKey: k("demo_rank_seeded"))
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
            defaults.set(min(max(0, newValue), 4), forKey: k("language_num"))
            notifyChange()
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
        set { defaults.set(newValue, forKey: k("welcome_page_type")); notifyChange() }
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
        set { defaults.set(newValue, forKey: k("zoom_quality")); notifyChange() }
    }

    public var feedPreviewQuality: Int {
        get { defaults.object(forKey: k("feed_preview_quality")) != nil ? defaults.integer(forKey: k("feed_preview_quality")) : 1 }
        set { defaults.set(newValue, forKey: k("feed_preview_quality")); notifyChange() }
    }

    public var pictureQuality: Int {
        get { defaults.object(forKey: k("picture_quality")) != nil ? defaults.integer(forKey: k("picture_quality")) : 2 }
        set { defaults.set(newValue, forKey: k("picture_quality")); notifyChange() }
    }

    public var mangaQuality: Int {
        get { defaults.object(forKey: k("manga_quality")) != nil ? defaults.integer(forKey: k("manga_quality")) : 2 }
        set { defaults.set(newValue, forKey: k("manga_quality")); notifyChange() }
    }

    public var crossCount: Int {
        get {
            if defaults.object(forKey: k("cross_count")) != nil {
                return max(1, defaults.integer(forKey: k("cross_count")))
            }
            return isPadDevice ? 3 : 2
        }
        set { defaults.set(max(1, newValue), forKey: k("cross_count")); notifyChange() }
    }

    public var hCrossCount: Int {
        get {
            if defaults.object(forKey: k("h_cross_count")) != nil {
                return max(1, defaults.integer(forKey: k("h_cross_count")))
            }
            return isPadDevice ? 4 : 3
        }
        set { defaults.set(max(1, newValue), forKey: k("h_cross_count")); notifyChange() }
    }

    public var crossAdapt: Bool {
        get { defaults.bool(forKey: k("cross_adapt")) }
        set { defaults.set(newValue, forKey: k("cross_adapt")); notifyChange() }
    }

    public var crossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("cross_adapt_width")) != nil else { return 100 }
            return min(max(defaults.integer(forKey: k("cross_adapt_width")), 50), 2160)
        }
        set { defaults.set(min(max(newValue, 50), 2160), forKey: k("cross_adapt_width")); notifyChange() }
    }

    public var hCrossAdapt: Bool {
        get { defaults.bool(forKey: k("h_cross_adapt")) }
        set { defaults.set(newValue, forKey: k("h_cross_adapt")); notifyChange() }
    }

    public var hCrossAdaptWidth: Int {
        get {
            guard defaults.object(forKey: k("h_cross_adapt_width")) != nil else { return 100 }
            return min(max(defaults.integer(forKey: k("h_cross_adapt_width")), 50), 2160)
        }
        set { defaults.set(min(max(newValue, 50), 2160), forKey: k("h_cross_adapt_width")); notifyChange() }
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
        set { defaults.set(min(max(0, newValue), 2), forKey: k("theme_mode")); notifyChange() }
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
        set { defaults.set(newValue, forKey: k("seed_color")); notifyChange() }
    }

    public var isAMOLED: Bool {
        get { defaults.bool(forKey: k("is_amoled")) }
        set { defaults.set(newValue, forKey: k("is_amoled")); notifyChange() }
    }

    public var isTopMode: Bool {
        get { defaults.bool(forKey: k("is_top_mode")) }
        set { defaults.set(newValue, forKey: k("is_top_mode")); notifyChange() }
    }

    public var padMode: Int {
        get { defaults.integer(forKey: k("pad_mode")) }
        set { defaults.set(newValue, forKey: k("pad_mode")); notifyChange() }
    }

    // MARK: - Network Settings

    public var networkMode: NetworkMode {
        get { NetworkMode(rawValue: defaults.string(forKey: k("network_mode_app_api_pixiv_net")) ?? "") ?? .standard }
        set { defaults.set(newValue.rawValue, forKey: k("network_mode_app_api_pixiv_net")); notifyChange() }
    }

    public var oauthNetworkMode: NetworkMode {
        get { NetworkMode(rawValue: defaults.string(forKey: k("network_mode_oauth_secure_pixiv_net")) ?? "") ?? .standard }
        set { defaults.set(newValue.rawValue, forKey: k("network_mode_oauth_secure_pixiv_net")); notifyChange() }
    }

    public var rawPictureSource: String {
        get {
            let v = defaults.string(forKey: k("picture_source"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return v.isEmpty ? Self.defaultImageHost : v
        }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            defaults.set(trimmed.isEmpty ? Self.defaultImageHost : trimmed, forKey: k("picture_source"))
            notifyChange()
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
            if let raw = defaults.string(forKey: k("nsfw_display_mode")), let mode = NsfwDisplayMode(rawValue: raw) {
                return mode
            }
            if defaults.object(forKey: k("h_is_not_allow")) != nil {
                return defaults.bool(forKey: k("h_is_not_allow")) ? .replace : .show
            }
            return .mask
        }
        set {
            defaults.set(newValue.rawValue, forKey: k("nsfw_display_mode"))
            // Keep `flutter.nsfw_display_mode` synced in live mode (and also mirror when in demo so UI controllers reading `UserDefaults` see instant changes).
            defaults.set(newValue.rawValue, forKey: "flutter.nsfw_display_mode")
            notifyChange()
        }
    }

    public var nsfwAppSwitcherMask: Bool {
        get { defaults.bool(forKey: k("nsfw_mask")) }
        set {
            defaults.set(newValue, forKey: k("nsfw_mask"))
            if isDemoMode {
                // SceneDelegate checks `flutter.nsfw_mask`; keep demo isolated unless live.
            }
            notifyChange()
        }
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

    // MARK: - Interaction, Copy, Badges & Haptics

    public var copyInfoText: String {
        get { defaults.string(forKey: k("copy_info_text")) ?? Self.defaultCopyInfoText }
        set { defaults.set(newValue, forKey: k("copy_info_text")); notifyChange() }
    }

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
        set { defaults.set(newValue, forKey: k("feed_ai_badge")); notifyChange() }
    }

    public var hapticFeedback: Bool {
        get { defaults.object(forKey: k("haptic_feedback")) != nil ? defaults.bool(forKey: k("haptic_feedback")) : true }
        set { defaults.set(newValue, forKey: k("haptic_feedback")); notifyChange() }
    }

    public var useSauceNaoWebView: Bool {
        get { defaults.bool(forKey: k("use_sauce_nao_webview")) }
        set { defaults.set(newValue, forKey: k("use_sauce_nao_webview")); notifyChange() }
    }

    public var ignoreUpdateVersion: String? {
        get { defaults.string(forKey: k("ignore_update_version")) }
        set { defaults.set(newValue, forKey: k("ignore_update_version")); notifyChange() }
    }

    // MARK: - Account, Mute, Ranking Modes, Book Tags, OOBE, Widget & Search Filters

    public var accountSelectIndex: Int {
        get { max(0, defaults.integer(forKey: k("account_select_num"))) }
        set { defaults.set(max(0, newValue), forKey: k("account_select_num")); notifyChange() }
    }

    public var banAIIllust: Bool {
        get { defaults.bool(forKey: k("ban_ai_illust")) }
        set {
            defaults.set(newValue, forKey: k("ban_ai_illust"))
            NotificationCenter.default.post(name: .pixapMuteDidChange, object: self)
            notifyChange()
        }
    }

    public var shieldSamplesSeeded: Bool {
        get { defaults.bool(forKey: k("shield_samples")) }
        set { defaults.set(newValue, forKey: k("shield_samples")) }
    }

    public var bookTagList: [String] {
        get { defaults.stringArray(forKey: k("book_tag_list")) ?? [] }
        set { defaults.set(newValue, forKey: k("book_tag_list")); notifyChange() }
    }

    public func exportBookTagsJSON() throws -> Data {
        try JSONEncoder().encode(ExportTagHistoryPayload(tagHisotry: nil, bookTags: bookTagList))
    }

    public func importBookTagsJSON(_ data: Data) throws {
        let payload = try JSONDecoder().decode(ExportTagHistoryPayload.self, from: data)
        guard let imported = payload.bookTags else { return }
        var current = bookTagList
        let existing = Set(current)
        for tag in imported where !existing.contains(tag) {
            current.append(tag)
        }
        bookTagList = current
    }

    public var rankingModeList: [String] {
        get {
            let stored = defaults.stringArray(forKey: k("mode_list")) ?? []
            if !stored.isEmpty { return stored }
            return isDemoMode ? Self.demoRankingModeKeys : Self.allRankingModeKeys
        }
        set { defaults.set(newValue, forKey: k("mode_list")); notifyChange() }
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
        get { defaults.string(forKey: k("widget_illust_type")) ?? "recom" }
        set {
            defaults.set(newValue, forKey: k("widget_illust_type"))
            if !isDemoMode {
                appGroupDefaults?.set(newValue, forKey: "widget_illust_type")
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
            defaults.set(min(max(newValue, 12.0), 32.0), forKey: k("novel_font_size"))
            notifyChange()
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
            defaults.set(min(max(newValue, 1.2), 2.2), forKey: k("novel_line_spacing"))
            notifyChange()
        }
    }

    /// Novel reader font family: `"system"`, `"serif"`, or `"rounded"`.
    public var novelReaderFontFamily: String {
        get { defaults.string(forKey: k("novel_font_family")) ?? "system" }
        set { defaults.set(newValue, forKey: k("novel_font_family")); notifyChange() }
    }

    /// Novel reading layout mode: `"scroll"` or `"paged"`.
    public var novelReadingMode: String {
        get { defaults.string(forKey: k("novel_reading_mode")) ?? "scroll" }
        set { defaults.set(newValue, forKey: k("novel_reading_mode")); notifyChange() }
    }

    /// Exact double-underscore legacy keys (`illust_search_result__*`).
    public var searchFilterPreferences: SearchFilterPreferences {
        get {
            SearchFilterPreferences(
                rememberSelection: defaults.bool(forKey: k("illust_search_result_record_remember_current_selection")),
                sort: defaults.string(forKey: k("illust_search_result__search_sort")) ?? "date_desc",
                searchTarget: defaults.string(forKey: k("illust_search_result__search_target")) ?? "partial_match_for_tags",
                ugoiraFilter: defaults.integer(forKey: k("illust_search_result__ugoira_filter")),
                searchAIType: defaults.integer(forKey: k("illust_search_result__search_ai_type"))
            )
        }
        set {
            defaults.set(newValue.rememberSelection, forKey: k("illust_search_result_record_remember_current_selection"))
            defaults.set(newValue.sort, forKey: k("illust_search_result__search_sort"))
            defaults.set(newValue.searchTarget, forKey: k("illust_search_result__search_target"))
            defaults.set(newValue.ugoiraFilter, forKey: k("illust_search_result__ugoira_filter"))
            defaults.set(newValue.searchAIType, forKey: k("illust_search_result__search_ai_type"))
        }
    }
}
