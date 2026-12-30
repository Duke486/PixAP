import Foundation
import os
import LocalAuthentication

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
    public var subscriptionListsEnabled: Bool?
    public var subscriptionListsJSONBase64: String?
    public var filterJunkContentEnabled: Bool?
    public var filterOffensiveContentEnabled: Bool?
    public var aiFilterEngineEnabled: Bool?
    public var widgetHideText: Bool?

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
        welcomeLaunchDestination: String? = nil,
        subscriptionListsEnabled: Bool? = nil,
        subscriptionListsJSONBase64: String? = nil,
        filterJunkContentEnabled: Bool? = nil,
        filterOffensiveContentEnabled: Bool? = nil,
        aiFilterEngineEnabled: Bool? = nil,
        widgetHideText: Bool? = nil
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
        self.subscriptionListsEnabled = subscriptionListsEnabled
        self.subscriptionListsJSONBase64 = subscriptionListsJSONBase64
        self.filterJunkContentEnabled = filterJunkContentEnabled
        self.filterOffensiveContentEnabled = filterOffensiveContentEnabled
        self.aiFilterEngineEnabled = aiFilterEngineEnabled
        self.widgetHideText = widgetHideText
    }
}


extension AppSettingsStore {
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
        public var importedBookmarkIndex: Bool
        public var importedSubscriptionLists: Bool
        public var skippedAppLockDueToUnsupportedDevice: Bool

        public init(
            importedSettings: Bool = false,
            importedLegacyTagsOnly: Bool = false,
            importedIllustHistory: Bool = false,
            importedNovelHistory: Bool = false,
            importedBrowsingStats: Bool = false,
            importedBookmarkIndex: Bool = false,
            importedSubscriptionLists: Bool = false,
            skippedAppLockDueToUnsupportedDevice: Bool = false
        ) {
            self.importedSettings = importedSettings
            self.importedLegacyTagsOnly = importedLegacyTagsOnly
            self.importedIllustHistory = importedIllustHistory
            self.importedNovelHistory = importedNovelHistory
            self.importedBrowsingStats = importedBrowsingStats
            self.importedBookmarkIndex = importedBookmarkIndex
            self.importedSubscriptionLists = importedSubscriptionLists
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
        public var novelBilingualAutoSplitLongParagraphs: Bool?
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
            case novelBilingualAutoSplitLongParagraphs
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
            novelBilingualAutoSplitLongParagraphs: Bool? = nil,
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
            self.novelBilingualAutoSplitLongParagraphs = novelBilingualAutoSplitLongParagraphs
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
            self.novelBilingualAutoSplitLongParagraphs = try c.decodeIfPresent(Bool.self, forKey: .novelBilingualAutoSplitLongParagraphs)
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
        browsingStatsStore: BrowsingStatsStore? = nil,
        bookmarkTagIndexStore: LocalBookmarkTagIndexStore? = nil,
        subscriptionListStore: SubscriptionListStore? = nil,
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
            novelBilingualAutoSplitLongParagraphs: novelBilingualAutoSplitLongParagraphs,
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
            browsingStatsJSONBase64: statsBase64,
            v3Fields: try makeV3BackupFields(
                bookmarkTagIndexStore: bookmarkTagIndexStore,
                subscriptionListStore: subscriptionListStore
            )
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
        browsingStatsStore: BrowsingStatsStore? = nil,
        bookmarkTagIndexStore: LocalBookmarkTagIndexStore? = nil,
        subscriptionListStore: SubscriptionListStore? = nil,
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
                applyIssue67BackupFields(from: full)
                try applyV3BackupFields(
                    full.v3Fields,
                    bookmarkTagIndexStore: bookmarkTagIndexStore,
                    subscriptionListStore: subscriptionListStore
                )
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
                if let autoSplit = full.novelBilingualAutoSplitLongParagraphs { novelBilingualAutoSplitLongParagraphs = autoSplit }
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

        // 2. Standalone browsing statistics, bookmark tag index, subscription lists, or unified history payload
        if let statsPayload = try? dec.decode(BrowsingStatsExportPayload.self, from: data),
           statsPayload.backupFormat == BrowsingStatsExportPayload.formatIdentifier, let browsingStatsStore {
            try browsingStatsStore.importJSON(data)
            NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange, object: self)
            return FullBackupImportSummary(importedBrowsingStats: true)
        }
        if (try? dec.decode(LocalBookmarkTagIndexSnapshot.self, from: data)) != nil, let bookmarkTagIndexStore {
            try bookmarkTagIndexStore.importJSON(data)
            return FullBackupImportSummary(importedBookmarkIndex: true)
        }
        if let subSnap = try? dec.decode(SubscriptionListsBackupSnapshot.self, from: data),
           subSnap.backupFormat == SubscriptionListsBackupSnapshot.formatIdentifier,
           let subscriptionListStore {
            try subscriptionListStore.importJSON(data)
            return FullBackupImportSummary(importedSubscriptionLists: true)
        }
        if let combinedHistory = try? dec.decode(CombinedBrowsingHistoryPayload.self, from: data),
           combinedHistory.backupFormat == CombinedBrowsingHistoryPayload.formatIdentifier,
           (illustHistoryStore != nil || novelHistoryStore != nil) {
            guard combinedHistory.schemaVersion == 1 else {
                throw NSError(
                    domain: "BrowsingHistoryBackupCodec",
                    code: 2,
                    userInfo: [
                        NSLocalizedDescriptionKey: "Unsupported browsing history backup schemaVersion: \(combinedHistory.schemaVersion)"
                    ]
                )
            }
            if let illustHistoryStore, let novelHistoryStore {
                let outcome = try BrowsingHistoryBackupCodec.importHistoryJSON(
                    data,
                    illustStore: illustHistoryStore,
                    novelStore: novelHistoryStore
                )
                return FullBackupImportSummary(
                    importedIllustHistory: outcome.importedIllust,
                    importedNovelHistory: outcome.importedNovel
                )
            }
            var importedIllust = false
            var importedNovel = false
            if let illustHistoryStore {
                if !combinedHistory.illustHistory.isEmpty {
                    let encoded = try JSONEncoder().encode(combinedHistory.illustHistory)
                    try illustHistoryStore.importJSON(encoded)
                }
                importedIllust = true
            }
            if let novelHistoryStore {
                if !combinedHistory.novelHistory.isEmpty {
                    let encoded = try JSONEncoder().encode(combinedHistory.novelHistory)
                    try novelHistoryStore.importJSON(encoded)
                }
                importedNovel = true
            }
            return FullBackupImportSummary(
                importedIllustHistory: importedIllust,
                importedNovelHistory: importedNovel
            )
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
