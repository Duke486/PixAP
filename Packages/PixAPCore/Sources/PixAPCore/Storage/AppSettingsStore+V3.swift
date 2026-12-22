import Foundation

// MARK: - AppSettingsStore 3.0 Extensions (Independent 3-Media Ranking, Bookmark Tag Filter, Sensitive AI Policy)

public struct AppSettingsV3BackupFields: Codable, Equatable, Sendable {
    public var illustRankingModeList: [String]?
    public var mangaRankingModeList: [String]?
    public var novelRankingModeList: [String]?
    public var bookmarkTagFilterEnabled: Bool?
    public var mangaContinueReadingEnabled: Bool?
    public var macOpenArtworkInNewWindow: Bool?
    public var aiAllowSensitiveTranslation: Bool?
    public var aiRouteSensitiveToSecondary: Bool?
    public var aiSecondaryBaseURL: String?
    public var aiSecondaryModel: String?
    public var bookmarkTagIndexJSONBase64: String?
    public var welcomeLaunchDestination: String?

    public init(
        illustRankingModeList: [String]? = nil,
        mangaRankingModeList: [String]? = nil,
        novelRankingModeList: [String]? = nil,
        bookmarkTagFilterEnabled: Bool? = nil,
        mangaContinueReadingEnabled: Bool? = nil,
        macOpenArtworkInNewWindow: Bool? = nil,
        aiAllowSensitiveTranslation: Bool? = nil,
        aiRouteSensitiveToSecondary: Bool? = nil,
        aiSecondaryBaseURL: String? = nil,
        aiSecondaryModel: String? = nil,
        bookmarkTagIndexJSONBase64: String? = nil,
        welcomeLaunchDestination: String? = nil
    ) {
        self.illustRankingModeList = illustRankingModeList
        self.mangaRankingModeList = mangaRankingModeList
        self.novelRankingModeList = novelRankingModeList
        self.bookmarkTagFilterEnabled = bookmarkTagFilterEnabled
        self.mangaContinueReadingEnabled = mangaContinueReadingEnabled
        self.macOpenArtworkInNewWindow = macOpenArtworkInNewWindow
        self.aiAllowSensitiveTranslation = aiAllowSensitiveTranslation
        self.aiRouteSensitiveToSecondary = aiRouteSensitiveToSecondary
        self.aiSecondaryBaseURL = aiSecondaryBaseURL
        self.aiSecondaryModel = aiSecondaryModel
        self.bookmarkTagIndexJSONBase64 = bookmarkTagIndexJSONBase64
        self.welcomeLaunchDestination = welcomeLaunchDestination
    }
}

extension AppSettingsStore {
    public static let allMangaRankingModeKeys: [String] = [
        "day_manga",
        "week_manga",
        "month_manga",
        "week_rookie_manga",
        "day_r18_manga",
        "week_r18_manga",
    ]

    public static let demoMangaRankingModeKeys: [String] = [
        "day_manga",
        "week_manga",
        "month_manga",
        "week_rookie_manga",
    ]

    public static let allNovelRankingModeKeys: [String] = [
        "day",
        "day_male",
        "day_female",
        "week",
        "week_ai",
        "day_r18",
        "week_r18",
        "week_ai_r18",
        "week_r18g",
    ]

    public static let demoNovelRankingModeKeys: [String] = [
        "day",
        "day_male",
        "day_female",
        "week",
        "week_ai",
    ]

    // 用户决策：3.0 榜单重选与拖动排序对插画、漫画、小说三类作品分开独立保存。
    public var illustRankingModeList: [String] {
        get { rankingModeList }
        set { rankingModeList = newValue }
    }

    public var mangaRankingModeList: [String] {
        get {
            if let stored = defaults.stringArray(forKey: k("manga_mode_list")) { return stored }
            return isDemoMode ? Self.demoMangaRankingModeKeys : Self.allMangaRankingModeKeys
        }
        set {
            guard newValue != mangaRankingModeList else { return }
            defaults.set(newValue, forKey: k("manga_mode_list"))
            notifyChange(.rankingModes)
        }
    }

    public var novelRankingModeList: [String] {
        get {
            if let stored = defaults.stringArray(forKey: k("novel_mode_list")) { return stored }
            return isDemoMode ? Self.demoNovelRankingModeKeys : Self.allNovelRankingModeKeys
        }
        set {
            guard newValue != novelRankingModeList else { return }
            defaults.set(newValue, forKey: k("novel_mode_list"))
            notifyChange(.rankingModes)
        }
    }

    // 用户决策：3.0 偏好设置「使用标签筛选收藏」（小字：仅对本机浏览过的作品生效），默认开启。
    public var bookmarkTagFilterEnabled: Bool {
        get {
            let key = k("bookmark_tag_filter_enabled")
            if defaults.object(forKey: key) != nil {
                return defaults.bool(forKey: key)
            }
            return true
        }
        set {
            guard newValue != bookmarkTagFilterEnabled else { return }
            defaults.set(newValue, forKey: k("bookmark_tag_filter_enabled"))
            notifyChange(.other)
        }
    }

    /// Optional Infuse-style "Continue Reading" shelf on the 3.0 Manga Home tab.
    public var mangaContinueReadingEnabled: Bool {
        get {
            let key = k("manga_continue_reading_enabled")
            if defaults.object(forKey: key) != nil {
                return defaults.bool(forKey: key)
            }
            return true
        }
        set {
            guard newValue != mangaContinueReadingEnabled else { return }
            defaults.set(newValue, forKey: k("manga_continue_reading_enabled"))
            notifyChange(.layout)
        }
    }

    // 用户决策：3.0 原生 macOS 允许用户选择是否默认在新窗口浏览作品。
    public var macOpenArtworkInNewWindow: Bool {
        get { defaults.bool(forKey: k("mac_open_artwork_in_new_window")) }
        set {
            guard newValue != macOpenArtworkInNewWindow else { return }
            defaults.set(newValue, forKey: k("mac_open_artwork_in_new_window"))
            notifyChange(.other)
        }
    }

    // 用户决策：翻译设置「允许 AI 翻译敏感内容」（老用户默认开启，新安装默认关闭；小字提示服务商风险）。
    public var aiAllowSensitiveTranslation: Bool {
        get { defaults.bool(forKey: k("ai_allow_sensitive_translation")) }
        set {
            guard newValue != aiAllowSensitiveTranslation else { return }
            defaults.set(newValue, forKey: k("ai_allow_sensitive_translation"))
            notifyChange(.other)
        }
    }

    // 用户决策：翻译设置「敏感内容发至另一个 AI 服务」，开启后在下方展开独立折叠项「敏感内容 AI 服务商」。
    public var aiRouteSensitiveToSecondary: Bool {
        get { defaults.bool(forKey: k("ai_route_sensitive_to_secondary")) }
        set {
            guard newValue != aiRouteSensitiveToSecondary else { return }
            defaults.set(newValue, forKey: k("ai_route_sensitive_to_secondary"))
            notifyChange(.other)
        }
    }

    public var aiSecondaryBaseURL: String {
        get { defaults.string(forKey: k("ai_secondary_base_url")) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != aiSecondaryBaseURL else { return }
            defaults.set(trimmed, forKey: k("ai_secondary_base_url"))
            notifyChange(.other)
        }
    }

    public var aiSecondaryModel: String {
        get { defaults.string(forKey: k("ai_secondary_model")) ?? "" }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed != aiSecondaryModel else { return }
            defaults.set(trimmed, forKey: k("ai_secondary_model"))
            notifyChange(.other)
        }
    }

    internal func detectPreExistingInstallationBeforeMigrationsUnlocked(legacyMigrationDoneKey: String) -> Bool {
        defaults.string(forKey: k("network_mode_app_api_pixiv_net")) != nil
            || defaults.string(forKey: k("network_mode")) != nil
            || defaults.object(forKey: k("guide_enable")) != nil
            || defaults.stringArray(forKey: k("oobe_completed_steps")) != nil
            || defaults.object(forKey: k("language_num")) != nil
            || defaults.object(forKey: isDemoMode ? "pixap.demo.ai_tr.enabled" : "pixap.ai_tr.enabled") != nil
            || (!isDemoMode && defaults.bool(forKey: legacyMigrationDoneKey))
    }

    internal func runV3MigrationsUnlocked(hadPreExistingInstallation: Bool) {
        let sensitiveAIKey = k("ai_allow_sensitive_translation")
        if defaults.object(forKey: sensitiveAIKey) == nil {
            defaults.set(hadPreExistingInstallation, forKey: sensitiveAIKey)
        }
    }

    internal func makeV3BackupFields(bookmarkTagIndexStore: LocalBookmarkTagIndexStore?) throws -> AppSettingsV3BackupFields {
        // Security invariant: never export `aiSecondaryBaseURL` so importing a third-party backup
        // can never redirect a local Keychain API key to an untrusted host.
        let bmIdxB64 = try bookmarkTagIndexStore.map { try $0.exportJSON().base64EncodedString() }
        return AppSettingsV3BackupFields(
            illustRankingModeList: illustRankingModeList,
            mangaRankingModeList: mangaRankingModeList,
            novelRankingModeList: novelRankingModeList,
            bookmarkTagFilterEnabled: bookmarkTagFilterEnabled,
            mangaContinueReadingEnabled: mangaContinueReadingEnabled,
            macOpenArtworkInNewWindow: macOpenArtworkInNewWindow,
            aiAllowSensitiveTranslation: aiAllowSensitiveTranslation,
            aiRouteSensitiveToSecondary: aiRouteSensitiveToSecondary,
            aiSecondaryBaseURL: nil,
            aiSecondaryModel: aiSecondaryModel.isEmpty ? nil : aiSecondaryModel,
            bookmarkTagIndexJSONBase64: bmIdxB64,
            welcomeLaunchDestination: welcomeLaunchDestination.rawCode
        )
    }

    internal func applyV3BackupFields(
        _ v3: AppSettingsV3BackupFields?,
        bookmarkTagIndexStore: LocalBookmarkTagIndexStore?
    ) throws {
        if let rawLaunch = v3?.welcomeLaunchDestination,
           let parsed = WelcomeLaunchDestination(rawCode: rawLaunch) {
            welcomeLaunchDestination = parsed
        } else {
            // Importing an older (2.x) backup without semantic `welcomeLaunchDestination`:
            // re-resolve from the backup's legacy fields so any pre-existing 3.0 key is overwritten.
            welcomeLaunchDestination = WelcomeLaunchDestination.resolveFromLegacy(
                pageType: welcomePageType,
                quickViewTab: welcomeQuickViewTab,
                homeFeedMode: welcomeHomeFeedMode
            )
        }
        guard let v3 else { return }
        if let illustModes = v3.illustRankingModeList { illustRankingModeList = illustModes }
        if let mangaModes = v3.mangaRankingModeList { mangaRankingModeList = mangaModes }
        if let novelModes = v3.novelRankingModeList { novelRankingModeList = novelModes }
        if let bmTagFilter = v3.bookmarkTagFilterEnabled { bookmarkTagFilterEnabled = bmTagFilter }
        if let mangaContinue = v3.mangaContinueReadingEnabled { mangaContinueReadingEnabled = mangaContinue }
        if let macNewWin = v3.macOpenArtworkInNewWindow { macOpenArtworkInNewWindow = macNewWin }
        if let allowSensitiveAI = v3.aiAllowSensitiveTranslation { aiAllowSensitiveTranslation = allowSensitiveAI }
        if let routeSecondaryAI = v3.aiRouteSensitiveToSecondary { aiRouteSensitiveToSecondary = routeSecondaryAI }
        // Security invariant: intentionally ignore any imported `aiSecondaryBaseURL`.
        if let secModel = v3.aiSecondaryModel { aiSecondaryModel = secModel }
        if let bmIdxB64 = v3.bookmarkTagIndexJSONBase64, let bmIdxData = Data(base64Encoded: bmIdxB64) {
            try bookmarkTagIndexStore?.importJSON(bmIdxData)
        }
    }
}
