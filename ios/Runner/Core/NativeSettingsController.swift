import Foundation
import PixAPCore
import SafariServices
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Pure-Swift controller replacing all 12 Flutter `SettingsForm` pages (`more`, `quality`, `theme`,
/// `shield`, `data`, `network`, `copy_text`, `tags`, `about`, `history`, `jobs`, `board`)
/// directly on `PixAPRuntime.shared` — ZERO `Flutter` dependency.
@MainActor
final class NativeSettingsController: NSObject, UIDocumentPickerDelegate {
    private var runtime: PixAPRuntime { PixAPRuntime.shared }
    private var hideEmail = true
    private var hasBoardNotices = true
    private var hasNewVersion = false
    private var latestReleaseURL: String = UpdateClient.latestReleaseWebURL
    private var pendingImportCompletion: ((Data) -> Void)?
    private var activeColorPicker: ThemeColorPicker?

    weak var model: MoreSettingsModel?

    private static let contributors: [(name: String, id: String, detail: String)] = [
        ("Tragic Life", "16817202", "🌍 繁體中文"),
        ("Xian", "34748039", "🌍 English"),
        ("karin722", "54385201", "🌍 日本語"),
        ("Romani-Archman", "68731023", "📖"),
        ("Henry-ZHR", "51886614", "💻"),
        ("Takase", "20792268", "🌍"),
        ("ChsBuffer", "33744752", "💻"),
        ("媛天徵", "64569368", "🌍"),
        ("Scighost", "61003590", "💻"),
        ("sheason2019", "73812146", "💻"),
        ("frg2089", "42184238", "💻 Windows"),
        ("arrow2nd", "44780846", "🌍 日本語"),
        ("San Kang", "40086827", "🌍 한국어"),
        ("Vlad Afonin", "20505643", "🌍 Русский"),
        ("SugarBlank", "64178604", "🌍 Español"),
        ("KYOYA", "63583961", "🌍 Türkçe"),
        ("ReikiAigawara", "66962815", "🌍 Bahasa Indonesia"),
        ("searingmoonlight", "114207889", "🌍 Filipino"),
        ("PanChi", "140990709", "🌍 Deutsch"),
        ("aliafshany", "40741745", "🌍 فارسی"),
    ]

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateDidChange), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateDidChange), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateDidChange), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateDidChange), name: PixAPNavigationBus.accountChanged, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleStateDidChange() {
        rebuildAllPages()
    }

    func start() {
        rebuildAllPages()
        Task {
            let (_, notices) = await runtime.board.fetchNotices(forceRefresh: false)
            self.hasBoardNotices = !notices.isEmpty
            if !runtime.isDemoMode,
               let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
               let info = try? await UpdateClient.check(currentVersion: version) {
                self.hasNewVersion = info.hasUpdate
                self.latestReleaseURL = info.htmlURL
            }
            self.rebuildAllPages()
        }
    }

    func rebuildAllPages() {
        Task {
            let account = await runtime.auth.activeAccount()
            var avatarLocalPath: String?
            if let img = account?.userImage, !img.isEmpty {
                if let demoPath = DemoAssetBundle.filePath(for: img) {
                    avatarLocalPath = demoPath
                } else if let cached = runtime.imagePipeline.cachedFileURLIfPresent(for: img) {
                    avatarLocalPath = cached.path
                } else if let downloaded = try? await runtime.imagePipeline.fetchImageFileURL(for: img) {
                    avatarLocalPath = downloaded.path
                }
            }
            self.model?.avatar = avatarLocalPath
            self.applyPages(account: account)
        }
    }

    private func t(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: runtime.settings.language, fallback: fallback)
    }

    private func applyPages(account: AccountRecord?) {
        guard let model else { return }
        var pages: [String: SettingsPageModel] = [:]
        pages["more"] = buildMorePage(account: account)
        pages["quality"] = buildQualityPage()
        pages["theme"] = buildThemePage()
        pages["shield"] = buildShieldPage()
        pages["data"] = buildDataPage()
        pages["network"] = buildNetworkPage()
        pages["copy_text"] = buildCopyTextPage()
        pages["tags"] = buildTagsPage()
        pages["about"] = buildAboutPage()
        pages["history"] = SettingsPageModel(page: "history", title: t("history_record"), groups: [])
        pages["jobs"] = SettingsPageModel(page: "jobs", title: t("task_progress"), groups: [])
        pages["board"] = SettingsPageModel(page: "board", title: t("bulletin_board"), groups: [])
        model.pages = pages
    }

    // MARK: - Page Builders (1:1 parity with Dart `SettingsForm`)

    private func buildMorePage(account: AccountRecord?) -> SettingsPageModel {
        var groups: [SettingsSectionModel] = []

        if let account {
            let detailEmail: String?
            if account.mailAddress.isEmpty {
                detailEmail = nil
            } else {
                detailEmail = hideEmail ? Self.maskedEmail(account.mailAddress) : account.mailAddress
            }
            groups.append(SettingsSectionModel(title: "", rows: [
                SettingEntry(
                    id: "profile",
                    title: account.name,
                    kind: "profile",
                    detail: detailEmail,
                    symbol: nil,
                    target: nil,
                    options: nil,
                    value: .flag(hideEmail)
                ),
                SettingEntry(
                    id: "accounts",
                    title: t("account_change"),
                    kind: "action",
                    symbol: "arrow.left.arrow.right"
                ),
            ]))
        }

        groups.append(SettingsSectionModel(title: t("my"), rows: [
            SettingEntry(id: "history", title: t("history_record"), kind: "action", symbol: "clock", target: "history"),
            SettingEntry(id: "tags", title: t("favorited_tag"), kind: "action", symbol: "bookmark", target: "tags"),
            SettingEntry(id: "jobs", title: t("task_progress"), kind: "action", symbol: "tray.and.arrow.down", target: "jobs"),
        ]))

        groups.append(SettingsSectionModel(title: t("setting"), rows: [
            SettingEntry(id: "quality", title: t("quality_setting"), kind: "action", symbol: "slider.horizontal.3", target: "quality"),
            SettingEntry(id: "theme", title: t("theme"), kind: "action", symbol: "paintbrush", target: "theme"),
        ]))

        groups.append(SettingsSectionModel(title: t("app_data"), rows: [
            SettingEntry(id: "shield", title: t("shielding_settings"), kind: "action", symbol: "nosign", target: "shield"),
            SettingEntry(id: "data", title: t("app_data"), kind: "action", symbol: "folder", target: "data"),
        ]))

        groups.append(SettingsSectionModel(title: "\(t("manga")) / \(t("novel"))", rows: [
            SettingEntry(id: "manga", title: t("manga"), kind: "action", symbol: "book"),
            SettingEntry(id: "novel", title: t("novel"), kind: "action", symbol: "text.book.closed"),
        ]))

        var aboutRows: [SettingEntry] = [
            SettingEntry(
                id: "about",
                title: t("about"),
                kind: "action",
                detail: hasNewVersion ? t("new_version_update_information") : nil,
                symbol: "info.circle",
                target: "about"
            ),
        ]
        if hasBoardNotices {
            aboutRows.append(SettingEntry(id: "board", title: t("bulletin_board"), kind: "action", symbol: "doc.text", target: "board"))
        }
        if account != nil {
            aboutRows.append(SettingEntry(id: "logout", title: t("logout"), kind: "destructive", symbol: "rectangle.portrait.and.arrow.right"))
        } else {
            aboutRows.append(SettingEntry(id: "login", title: t("login"), kind: "action", symbol: "person.crop.circle"))
        }
        groups.append(SettingsSectionModel(title: t("about"), rows: aboutRows))

        return SettingsPageModel(page: "more", title: t("more"), groups: groups)
    }

    private func buildQualityPage() -> SettingsPageModel {
        let s = runtime.settings
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let widgetTypes = ["recom", "rank", "follow_illust"]
        let widgetIdx = widgetTypes.firstIndex(of: s.widgetIllustType) ?? 0
        let nsfwIdx = NsfwDisplayMode.allCases.firstIndex(of: s.nsfwDisplayMode) ?? 0
        let portraitVal = s.crossAdapt ? 3 : min(max(0, s.crossCount - 2), 2)
        let landscapeVal = s.hCrossAdapt ? 3 : min(max(0, s.hCrossCount - 2), 2)

        var groups: [SettingsSectionModel] = [
            SettingsSectionModel(title: t("more"), rows: [
                SettingEntry(id: "network", title: t("network"), kind: "action", symbol: "network", target: "network"),
                SettingEntry(id: "copy_text", title: t("share_info_format"), kind: "action", symbol: "square.and.arrow.up.on.square", target: "copy_text"),
                SettingEntry(
                    id: "language",
                    title: t("select_language"),
                    kind: "menu",
                    options: AppLanguage.allCases.map(\.displayName),
                    value: .number(s.languageNum)
                ),
            ]),
            SettingsSectionModel(title: t("artwork_quality"), rows: [
                SettingEntry(id: "feed_preview_quality", title: t("feed_preview_quality"), kind: "menu", options: [t("medium"), t("large"), t("source")], value: .number(s.feedPreviewQuality)),
                SettingEntry(id: "picture_quality", title: t("illustration_detail_page_quality"), kind: "menu", options: [t("medium"), t("large"), t("source")], value: .number(s.pictureQuality)),
                SettingEntry(id: "manga_quality", title: t("manga_detail_page_quality"), kind: "menu", options: [t("medium"), t("large"), t("source")], value: .number(s.mangaQuality)),
                SettingEntry(id: "zoom_quality", title: t("large_preview_zoom_quality"), kind: "menu", options: [t("large"), t("source")], value: .number(s.zoomQuality)),
            ]),
        ]

        var layoutRows: [SettingEntry] = [
            SettingEntry(id: "welcome_page", title: t("welcome_page"), kind: "menu", options: [t("home"), t("rank"), t("quick_view"), t("search")], value: .number(s.welcomeTabIndex)),
            SettingEntry(id: "pad_mode", title: t("layout_mode"), kind: "menu", options: ["V:H", "V:V", "H:H"], value: .number(s.padMode)),
            SettingEntry(id: "cross_portrait", title: t("crosscount"), kind: "menu", symbol: "rectangle.portrait", options: ["2", "3", "4", "Adapt"], value: .number(portraitVal)),
        ]
        if !isPhone {
            layoutRows.append(SettingEntry(id: "cross_landscape", title: t("crosscount"), kind: "menu", symbol: "rectangle", options: ["2", "3", "4", "Adapt"], value: .number(landscapeVal)))
        }
        layoutRows.append(SettingEntry(id: "max_running_task", title: t("max_download_task_running_count"), kind: "menu", options: (1...10).map(String.init), value: .number(max(0, s.maxRunningTask - 1))))
        #if targetEnvironment(macCatalyst)
        let folderLabel = MacFinderSaveManager.shared.folderDisplayName ?? (s.language == .enUS ? "Photos Library" : "系统照片图库")
        layoutRows.append(SettingEntry(
            id: "mac_save_folder",
            title: s.language == .enUS ? "Finder Save Folder" : "访达保存目录",
            kind: "action",
            detail: folderLabel,
            symbol: "folder"
        ))
        #endif
        layoutRows.append(SettingEntry(id: "widget_type", title: t("appwidget_recommend_type"), kind: "menu", options: [t("recommend"), t("rank"), t("news")], value: .number(widgetIdx)))
        layoutRows.append(SettingEntry(id: "nsfw_display_mode", title: t("nsfw_display_mode"), kind: "menu", options: [t("nsfw_mask_media"), t("nsfw_replace"), t("nsfw_show")], value: .number(nsfwIdx)))
        groups.append(SettingsSectionModel(title: t("layout_mode"), rows: layoutRows))

        groups.append(SettingsSectionModel(title: t("browsing_gestures"), rows: [
            SettingEntry(id: "long_press_save_confirm", title: t("long_press_save_confirm"), kind: "toggle", value: .flag(s.longPressSaveConfirm)),
            SettingEntry(id: "swipe_change_artwork", title: t("swipe_to_switch_artworks"), kind: "toggle", value: .flag(s.swipeChangeArtwork)),
            SettingEntry(id: "artwork_right_edge_back", title: t("artwork_right_edge_back"), kind: "toggle", detail: t("artwork_right_edge_back_description"), value: .flag(s.artworkRightEdgeBack)),
            SettingEntry(id: "haptic_feedback", title: t("haptic_feedback"), kind: "toggle", value: .flag(s.hapticFeedback)),
            SettingEntry(id: "nsfw_mask", title: t("recent_screen_mask"), kind: "toggle", value: .flag(s.nsfwAppSwitcherMask)),
            SettingEntry(id: "illust_detail_save_skip_confirm", title: t("illust_detail_save_skip_confirm"), kind: "toggle", value: .flag(s.illustDetailSaveSkipLongPress)),
            SettingEntry(id: "feed_ai_badge", title: t("show_feed_ai_badge"), kind: "toggle", value: .flag(s.feedAIBadge)),
        ]))

        groups.append(SettingsSectionModel(title: t("bookmark"), rows: [
            SettingEntry(id: "follow_after_star", title: t("follow_after_star"), kind: "toggle", value: .flag(s.followAfterStar)),
            SettingEntry(id: "default_private_like", title: t("private_like_by_default"), kind: "toggle", value: .flag(s.defaultPrivateLike)),
            SettingEntry(id: "save_after_star", title: t("automatically_download_when_bookmarking"), kind: "toggle", value: .flag(s.saveAfterStar)),
            SettingEntry(id: "star_after_save", title: t("automatically_bookmark_when_downloading"), kind: "toggle", value: .flag(s.starAfterSave)),
            SettingEntry(id: "auto_tag_when_star", title: t("automatically_tag_when_bookmarking"), kind: "toggle", value: .flag(s.autoTagWhenStar)),
        ]))

        groups.append(SettingsSectionModel(title: t("more"), rows: [
            SettingEntry(id: "demo_mode", title: t("demo_mode_title"), kind: "toggle", detail: t("demo_mode_hint"), value: .flag(s.isDemoMode)),
        ]))

        var adaptRows: [SettingEntry] = []
        if s.crossAdapt {
            adaptRows.append(SettingEntry(id: "portraitWidth", title: t("grid_column_width"), kind: "gridWidth", detail: t("crosscount"), symbol: "rectangle.portrait", value: .number(s.crossAdaptWidth)))
        }
        if !isPhone && s.hCrossAdapt {
            adaptRows.append(SettingEntry(id: "landscapeWidth", title: t("grid_column_width"), kind: "gridWidth", detail: t("crosscount"), symbol: "rectangle", value: .number(s.hCrossAdaptWidth)))
        }
        if !adaptRows.isEmpty {
            groups.append(SettingsSectionModel(title: t("layout_mode"), rows: adaptRows))
        }

        return SettingsPageModel(page: "quality", title: t("quality_setting"), groups: groups)
    }

    private func buildThemePage() -> SettingsPageModel {
        let s = runtime.settings
        let presets = ["FF0096FA", "FF00ACC1", "FF43A047", "FFFF9800", "FFFB7299", "FF8E63CE"]
        let rows: [SettingEntry] = [
            SettingEntry(id: "appearance", title: t("theme"), kind: "segments", options: [t("system"), t("light"), t("dark")], value: .number(s.themeMode)),
            SettingEntry(id: "amoled", title: "AMOLED", kind: "toggle", value: .flag(s.isAMOLED)),
            SettingEntry(id: "picker", title: t("seed_color"), kind: "action", symbol: "eyedropper"),
            SettingEntry(id: "presets", title: t("seed_color"), kind: "colors", options: presets, value: .number(s.seedColorARGB)),
        ]
        return SettingsPageModel(page: "theme", title: t("theme"), groups: [SettingsSectionModel(title: "", rows: rows)])
    }

    private func buildShieldPage() -> SettingsPageModel {
        let s = runtime.settings
        let sortedTags = runtime.muteStore.banTags.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let tagRows: [SettingEntry] = [
            SettingEntry(id: "add", title: t("input"), kind: "prompt", detail: t("input_regexp_hint"), symbol: "plus", options: [t("ok"), t("cancel"), "regex example: r'pattern'"]),
        ] + sortedTags.compactMap { tag in
            guard let id = tag.id else { return nil }
            return SettingEntry(id: "tag-\(id)", title: tag.name, kind: "copyable", options: [t("copy")])
        }

        let userRows: [SettingEntry] = runtime.muteStore.banUsers.compactMap { u in
            guard let id = u.id else { return nil }
            return SettingEntry(id: "user-\(id)", title: u.name.isEmpty ? u.userId : u.name, kind: "action")
        }

        let workRows: [SettingEntry] = runtime.muteStore.banIllusts.compactMap { w in
            guard let id = w.id else { return nil }
            return SettingEntry(id: "work-\(id)", title: w.name.isEmpty ? w.illustId : w.name, kind: "action")
        }

        return SettingsPageModel(page: "shield", title: t("shielding_settings"), groups: [
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "ai", title: t("ai_work_display_settings"), kind: "action", symbol: "sparkles"),
                SettingEntry(id: "hideAI", title: t("make_works_with_ai_generated_flags_invisible"), kind: "toggle", value: .flag(s.banAIIllust)),
            ]),
            SettingsSectionModel(title: t("tag"), rows: tagRows),
            SettingsSectionModel(title: t("painter"), rows: userRows),
            SettingsSectionModel(title: t("illust"), rows: workRows),
        ])
    }

    private func buildDataPage() -> SettingsPageModel {
        let opts = [t("import_title"), t("export")]
        let clearDetail = runtime.isDemoMode ? "\(runtime.settings.demoCacheMB) MB" : nil
        return SettingsPageModel(page: "data", title: t("app_data"), groups: [
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "data_0", title: t("search_history"), kind: "importExport", symbol: "magnifyingglass", options: opts),
                SettingEntry(id: "data_1", title: t("bookmark_tag"), kind: "importExport", symbol: "star", options: opts),
                SettingEntry(id: "data_2", title: t("illust_history"), kind: "importExport", symbol: "photo.on.rectangle", options: opts),
                SettingEntry(id: "data_3", title: t("novel_history"), kind: "importExport", symbol: "book", options: opts),
                SettingEntry(id: "data_4", title: t("mute_data"), kind: "importExport", symbol: "nosign", options: opts),
            ]),
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "clear", title: t("clear_all_cache"), kind: "destructive", detail: clearDetail, symbol: "trash"),
            ]),
        ])
    }

    private func buildNetworkPage() -> SettingsPageModel {
        let s = runtime.settings
        let oauthMode = s.oauthNetworkMode
        let apiMode = s.networkMode
        let picSource = s.rawPictureSource

        var groups: [SettingsSectionModel] = [
            SettingsSectionModel(title: t("network_mode_oauth"), rows: [
                SettingEntry(id: "oauth_standard", title: t("network_mode_standard"), kind: "check", value: .flag(oauthMode == .standard)),
                SettingEntry(id: "oauth_compat", title: t("network_mode_compat"), kind: "check", value: .flag(oauthMode == .compat)),
                SettingEntry(id: "oauth_ech", title: t("network_mode_ech"), kind: "check", value: .flag(oauthMode == .ech)),
            ]),
            SettingsSectionModel(title: t("network_mode_api_service"), rows: [
                SettingEntry(id: "api_standard", title: t("network_mode_standard"), kind: "check", value: .flag(apiMode == .standard)),
                SettingEntry(id: "api_compat", title: t("network_mode_compat"), kind: "check", value: .flag(apiMode == .compat)),
                SettingEntry(id: "api_ech", title: t("network_mode_ech"), kind: "check", value: .flag(apiMode == .ech)),
            ]),
        ]

        if apiMode.allowsImageSource {
            let isCustom = picSource != AppSettingsStore.defaultImageHost && picSource != AppSettingsStore.mirrorImageHost
            groups.append(SettingsSectionModel(title: t("image_site"), rows: [
                SettingEntry(id: "host_default", title: "\(t("default_title")) (\(AppSettingsStore.defaultImageHost))", kind: "check", value: .flag(picSource == AppSettingsStore.defaultImageHost)),
                SettingEntry(id: "host_cat", title: AppSettingsStore.mirrorImageHost, kind: "check", value: .flag(picSource == AppSettingsStore.mirrorImageHost)),
                SettingEntry(id: "host_custom", title: t("custom_host"), kind: "prompt", detail: isCustom ? picSource : nil, options: [t("ok"), t("cancel"), "i.pximg.net"], value: .text(picSource)),
            ]))
        }
        return SettingsPageModel(page: "network", title: t("network"), groups: groups)
    }

    private func buildCopyTextPage() -> SettingsPageModel {
        let s = runtime.settings
        return SettingsPageModel(page: "copy_text", title: t("share_info_format"), groups: [
            SettingsSectionModel(title: t("share_info_format"), rows: [
                SettingEntry(id: "format_input", title: t("share_info_format"), kind: "multilineText", value: .text(s.copyInfoText)),
                SettingEntry(id: "insert_tokens", title: "", kind: "tokens", options: ["{illust_id}", "{title}", "{user_id}", "{user_name}", "{url}", "{tags}"]),
            ]),
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "reset_default", title: t("default_title"), kind: "action", symbol: "arrow.counterclockwise"),
            ]),
        ])
    }

    private func buildTagsPage() -> SettingsPageModel {
        let tags = runtime.settings.bookTagList
        let rows: [SettingEntry]
        if tags.isEmpty {
            rows = [SettingEntry(id: "empty", title: t("no_more_data"), kind: "text", symbol: "bookmark")]
        } else {
            rows = tags.map { SettingEntry(id: "tag_\($0)", title: "#\($0)", kind: "action", symbol: "number") }
        }
        return SettingsPageModel(page: "tags", title: t("favorited_tag"), groups: [SettingsSectionModel(title: "", rows: rows)])
    }

    private func buildAboutPage() -> SettingsPageModel {
        let isDemo = runtime.isDemoMode
        let meAvatar = DemoAssetBundle.filePath(for: "assets/images/me.jpg") ?? "assets/images/me.jpg"
        let rightNowAvatar = DemoAssetBundle.filePath(for: "assets/images/right_now.jpg") ?? "assets/images/right_now.jpg"
        let skimigeAvatar = isDemo
            ? (DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 32)) ?? DemoAssetBundle.canonicalAssetPath(index: 32))
            : "https://avatars.githubusercontent.com/u/9017470?s=96"

        var creditRows: [SettingEntry] = [
            SettingEntry(id: "Perol_Notsfsssf", title: "Perol_Notsfsssf", kind: "credit", detail: t("perol_message"), value: .text(meAvatar)),
            SettingEntry(id: "Right now", title: "Right now", kind: "credit", detail: t("right_now_message"), value: .text(rightNowAvatar)),
            SettingEntry(id: "Skimige", title: "Skimige", kind: "credit", detail: t("skimige_message"), value: .text(skimigeAvatar)),
        ]
        for c in Self.contributors {
            let av: String
            if isDemo {
                let idx = 32 + ((Int(c.id) ?? 0) % 4)
                av = DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: idx)) ?? DemoAssetBundle.canonicalAssetPath(index: idx)
            } else {
                av = "https://avatars.githubusercontent.com/u/\(c.id)?s=96"
            }
            creditRows.append(SettingEntry(id: c.name, title: c.name, kind: "credit", detail: c.detail, value: .text(av)))
        }

        return SettingsPageModel(page: "about", title: t("about"), groups: [
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "brand", title: "PixAP", kind: "text", detail: "果味的PixEz"),
                SettingEntry(id: "repo", title: "GitHub · Duke486/PixAP", kind: "action", symbol: "link"),
                SettingEntry(id: "origin", title: t("about_origin"), kind: "text"),
                SettingEntry(id: "upstream", title: t("about_original_project"), kind: "action", symbol: "link"),
                SettingEntry(id: "updates", title: t("check_for_updates"), kind: "action", detail: hasNewVersion ? t("new_version_update_information") : nil, symbol: "arrow.down.circle"),
            ]),
            SettingsSectionModel(title: "", rows: [
                SettingEntry(id: "license", title: t("about_open_source_licenses"), kind: "action", detail: "GNU GPL v3", symbol: "doc.text"),
                SettingEntry(id: "signing", title: t("about_signing_certificate"), kind: "text", detail: t("about_signing_certificate_summary"), symbol: "checkmark.seal"),
                SettingEntry(id: "share", title: t("share"), kind: "action", symbol: "square.and.arrow.up"),
            ]),
            SettingsSectionModel(title: t("about_original_credits"), rows: creditRows),
        ])
    }

    // MARK: - Interaction Handler

    func handleChange(page: String, section: Int, row: SettingEntry, value: Any?) {
        switch page {
        case "more": handleMore(row: row, value: value)
        case "quality": handleQuality(row: row, value: value)
        case "theme": handleTheme(row: row, value: value)
        case "shield": handleShield(row: row, value: value)
        case "data": handleData(row: row, value: value)
        case "network": handleNetwork(row: row, value: value)
        case "copy_text": handleCopyText(row: row, value: value)
        case "tags": handleTags(row: row)
        case "about": handleAbout(row: row)
        default: break
        }
    }

    private func handleMore(row: SettingEntry, value: Any?) {
        switch row.id {
        case "profile":
            if value as? String == "toggleEmail" {
                hideEmail.toggle()
                rebuildAllPages()
            } else {
                Task {
                    if let uid = await runtime.auth.activeAccount()?.userIdInt {
                        PixAPNavigationBus.post(PixAPNavigationBus.openUserProfile, userInfo: ["id": uid])
                    }
                }
            }
        case "accounts":
            presentAccountsSheet()
        case "manga":
            PixAPNavigationBus.post(PixAPNavigationBus.openMangaFeed)
        case "novel":
            PixAPNavigationBus.post(PixAPNavigationBus.openNovel)
        case "login":
            PixAPNavigationBus.post(PixAPNavigationBus.openLogin)
        case "logout":
            confirmDestructive(title: t("logout"), message: t("logout_message"), actionTitle: t("logout")) {
                Task {
                    try? await self.runtime.auth.logoutAll()
                    PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
                    self.rebuildAllPages()
                }
            }
        default:
            break
        }
    }

    private func handleQuality(row: SettingEntry, value: Any?) {
        let s = runtime.settings
        switch row.id {
        case "language":
            if let i = value as? Int {
                s.languageNum = i
                PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
            }
        case "feed_preview_quality":
            if let i = value as? Int { s.feedPreviewQuality = i }
        case "picture_quality":
            if let i = value as? Int { s.pictureQuality = i }
        case "manga_quality":
            if let i = value as? Int { s.mangaQuality = i }
        case "zoom_quality":
            if let i = value as? Int { s.zoomQuality = i }
        case "welcome_page":
            let codes = ["home", "rank", "quick_view", "search"]
            if let i = value as? Int, codes.indices.contains(i) { s.welcomePageType = codes[i] }
        case "pad_mode":
            if let i = value as? Int { s.padMode = i }
        case "cross_portrait":
            if let i = value as? Int {
                if i == 3 {
                    s.crossAdapt = true
                } else {
                    s.crossAdapt = false
                    s.crossCount = i + 2
                }
            }
        case "cross_landscape":
            if let i = value as? Int {
                if i == 3 {
                    s.hCrossAdapt = true
                } else {
                    s.hCrossAdapt = false
                    s.hCrossCount = i + 2
                }
            }
        case "portraitWidth":
            if let w = value as? Int { s.crossAdaptWidth = w }
        case "landscapeWidth":
            if let w = value as? Int { s.hCrossAdaptWidth = w }
        case "max_running_task":
            if let i = value as? Int { s.maxRunningTask = i + 1 }
        case "mac_save_folder":
            presentMacSaveFolderOptions()
            return
        case "widget_type":
            let types = ["recom", "rank", "follow_illust"]
            if let i = value as? Int, types.indices.contains(i) {
                let type = types[i]
                Task { await self.runtime.widgetPublisher.setRecommendType(type) }
            }
        case "nsfw_display_mode":
            if let i = value as? Int, NsfwDisplayMode.allCases.indices.contains(i) {
                s.nsfwDisplayMode = NsfwDisplayMode.allCases[i]
            }
        case "long_press_save_confirm":
            if let b = value as? Bool { haptic(); s.longPressSaveConfirm = b }
        case "swipe_change_artwork":
            if let b = value as? Bool { haptic(); s.swipeChangeArtwork = b }
        case "artwork_right_edge_back":
            if let b = value as? Bool { haptic(); s.artworkRightEdgeBack = b }
        case "haptic_feedback":
            if let b = value as? Bool { if b { UIImpactFeedbackGenerator(style: .light).impactOccurred() }; s.hapticFeedback = b }
        case "nsfw_mask":
            if let b = value as? Bool { haptic(); s.nsfwAppSwitcherMask = b }
        case "illust_detail_save_skip_confirm":
            if let b = value as? Bool { haptic(); s.illustDetailSaveSkipLongPress = b }
        case "feed_ai_badge":
            if let b = value as? Bool { haptic(); s.feedAIBadge = b }
        case "follow_after_star":
            if let b = value as? Bool { haptic(); s.followAfterStar = b }
        case "default_private_like":
            if let b = value as? Bool { haptic(); s.defaultPrivateLike = b }
        case "save_after_star":
            if let b = value as? Bool { haptic(); s.saveAfterStar = b }
        case "star_after_save":
            if let b = value as? Bool { haptic(); s.starAfterSave = b }
        case "auto_tag_when_star":
            if let b = value as? Bool { haptic(); s.autoTagWhenStar = b }
        case "demo_mode":
            if let b = value as? Bool {
                AppSettingsStore.setDemoModeEnabled(b)
            }
        default: break
        }
        rebuildAllPages()
    }

    private func handleTheme(row: SettingEntry, value: Any?) {
        let s = runtime.settings
        switch row.id {
        case "appearance":
            if let i = value as? Int {
                s.themeMode = i
                PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
            }
        case "amoled":
            if let b = value as? Bool {
                s.isAMOLED = b
                PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
            }
        case "presets":
            if let rgb = value as? Int {
                s.seedColorARGB = rgb
                PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
            }
        case "picker":
            presentColorPicker(currentARGB: s.seedColorARGB)
        default: break
        }
        rebuildAllPages()
    }

    private func handleShield(row: SettingEntry, value: Any?) {
        switch row.id {
        case "ai":
            presentAIShowSettingsSheet()
        case "hideAI":
            if let b = value as? Bool {
                haptic()
                runtime.settings.banAIIllust = b
                rebuildAllPages()
            }
        case "add":
            if let text = value as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = try? runtime.muteStore.addBanTag(name: text, translateName: "")
                NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
                rebuildAllPages()
            }
        default:
            if row.id.hasPrefix("tag-"), let id = Int(row.id.dropFirst(4)) {
                confirmDestructive(title: t("delete"), message: row.title, actionTitle: t("delete")) {
                    try? self.runtime.muteStore.deleteBanTag(id: id)
                    NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
                    self.rebuildAllPages()
                }
            } else if row.id.hasPrefix("user-"), let id = Int(row.id.dropFirst(5)) {
                confirmDestructive(title: t("delete"), message: row.title, actionTitle: t("delete")) {
                    try? self.runtime.muteStore.deleteBanUser(id: id)
                    NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
                    self.rebuildAllPages()
                }
            } else if row.id.hasPrefix("work-"), let id = Int(row.id.dropFirst(5)) {
                confirmDestructive(title: t("delete"), message: row.title, actionTitle: t("delete")) {
                    try? self.runtime.muteStore.deleteBanIllust(id: id)
                    NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
                    self.rebuildAllPages()
                }
            }
        }
    }

    private func handleData(row: SettingEntry, value: Any?) {
        if row.id == "clear" {
            confirmDestructive(title: t("clear_all_cache"), message: nil, actionTitle: t("clear")) {
                Task {
                    await self.runtime.imagePipeline.clearCache()
                    if !self.runtime.isDemoMode {
                        try? self.runtime.glanceStore.deleteAll()
                    }
                    await MainActor.run {
                        NativeArtworkImageLoader.shared.clearMemoryCache()
                        NativeHUD.showSuccess(self.t("clear_all_cache"))
                        self.rebuildAllPages()
                    }
                }
            }
            return
        }

        let action = value as? String ?? ""
        if action == "export" {
            do {
                let (data, fileName): (Data, String)
                switch row.id {
                case "data_0":
                    data = try runtime.tagHistoryStore.exportJSON(); fileName = "search_history.json"
                case "data_1":
                    data = try runtime.settings.exportBookTagsJSON(); fileName = "book_tags.json"
                case "data_2":
                    data = try runtime.historyStore.exportJSON(); fileName = "illustpersist.json"
                case "data_3":
                    data = try runtime.novelHistoryStore.exportJSON(); fileName = "novelpersist.json"
                case "data_4":
                    let iso = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                    data = try runtime.muteStore.exportJSON(); fileName = "pixez_mute_\(iso).json"
                default: return
                }
                shareExportedData(data, fileName: fileName)
            } catch {
                NativeHUD.showError(error.localizedDescription)
            }
        } else if action == "import" {
            pickJSONFile { [weak self] data in
                guard let self else { return }
                do {
                    switch row.id {
                    case "data_0": try self.runtime.tagHistoryStore.importJSON(data)
                    case "data_1": try self.runtime.settings.importBookTagsJSON(data)
                    case "data_2": try self.runtime.historyStore.importJSON(data)
                    case "data_3": try self.runtime.novelHistoryStore.importJSON(data)
                    case "data_4":
                        try self.runtime.muteStore.importJSON(data)
                        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
                    default: return
                    }
                    NativeHUD.showSuccess(self.t("import_title"))
                    self.rebuildAllPages()
                } catch {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    private func handleNetwork(row: SettingEntry, value: Any?) {
        let s = runtime.settings
        switch row.id {
        case "oauth_standard": s.oauthNetworkMode = .standard
        case "oauth_compat": s.oauthNetworkMode = .compat
        case "oauth_ech": s.oauthNetworkMode = .ech
        case "api_standard": s.networkMode = .standard
        case "api_compat": s.networkMode = .compat
        case "api_ech": s.networkMode = .ech
        case "host_default": s.rawPictureSource = AppSettingsStore.defaultImageHost
        case "host_cat": s.rawPictureSource = AppSettingsStore.mirrorImageHost
        case "host_custom":
            if let host = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
                s.rawPictureSource = host
            }
        default: break
        }
        Task {
            await runtime.network.invalidateConnections()
            await runtime.hoster.refreshImageHostsIfNeeded(using: runtime.network)
        }
        rebuildAllPages()
    }

    private func handleCopyText(row: SettingEntry, value: Any?) {
        let s = runtime.settings
        switch row.id {
        case "format_input":
            if let text = value as? String { s.copyInfoText = text }
        case "insert_tokens":
            if let token = value as? String {
                let current = s.copyInfoText
                s.copyInfoText = current.isEmpty ? token : "\(current)\n\(token)"
            }
        case "reset_default":
            s.copyInfoText = AppSettingsStore.defaultCopyInfoText
        default: break
        }
        rebuildAllPages()
    }

    private func handleTags(row: SettingEntry) {
        guard row.id.hasPrefix("tag_") else { return }
        let tag = String(row.id.dropFirst(4))
        guard !tag.isEmpty else { return }
        PixAPNavigationBus.post(PixAPNavigationBus.openSearchResult, userInfo: ["word": tag])
    }

    private func handleAbout(row: SettingEntry) {
        switch row.id {
        case "repo": openExternalURL("https://github.com/Duke486/PixAP")
        case "upstream": openExternalURL("https://github.com/Notsfsssf/pixez-flutter")
        case "updates": openExternalURL(latestReleaseURL)
        case "license":
            guard let presenter = AppRootCoordinator.visibleViewController() else { return }
            let alert = UIAlertController(
                title: "PixAP · GNU GPL v3",
                message: "PixAP is free software released under the GNU General Public License v3.0. Maintained by Duke486 for Apple platforms.",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: t("ok"), style: .default))
            presenter.present(alert, animated: true)
        case "share":
            guard let presenter = AppRootCoordinator.visibleViewController() else { return }
            let vc = UIActivityViewController(activityItems: ["PixAP · https://github.com/Duke486/PixAP"], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = presenter.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            presenter.present(vc, animated: true)
        default: break
        }
    }

    // MARK: - Sheets, Alerts & Pickers

    private func presentAccountsSheet() {
        Task {
            let accounts = await runtime.auth.allAccounts()
            let activeIdx = await runtime.auth.activeIndex()
            let entries = accounts.enumerated().map { idx, acc in
                AccountSheetEntry(
                    id: acc.id ?? idx,
                    userId: acc.userId,
                    name: acc.name,
                    email: acc.mailAddress,
                    active: idx == activeIdx
                )
            }
            self.model?.accountsSheet = AccountsSheetModel(
                title: t("account_change"),
                loginTitle: t("login"),
                cancelTitle: t("cancel"),
                accounts: entries,
                onFinish: { [weak self] outcome in
                    guard let self, let dict = outcome as? [String: Any], let action = dict["action"] as? String else { return }
                    self.hideEmail = true
                    switch action {
                    case "select":
                        if let index = dict["index"] as? Int {
                            Task {
                                await self.runtime.auth.selectAccount(at: index)
                                PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
                                self.rebuildAllPages()
                            }
                        }
                    case "delete":
                        if let id = dict["id"] as? Int {
                            Task {
                                try? await self.runtime.auth.deleteAccount(id: id)
                                PixAPNavigationBus.post(PixAPNavigationBus.accountChanged)
                                self.rebuildAllPages()
                            }
                        }
                    case "login":
                        PixAPNavigationBus.post(PixAPNavigationBus.openLogin)
                    default: break
                    }
                }
            )
        }
    }

    private func presentMacSaveFolderOptions() {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let isEn = runtime.settings.language == .enUS
        let sheet = UIAlertController(
            title: isEn ? "Save Destination" : "作品保存位置",
            message: MacFinderSaveManager.shared.folderDisplayName.map {
                isEn ? "Current Finder folder: \($0)" : "当前访达目录：\($0)"
            } ?? (isEn ? "Currently saving to Photos Library." : "当前保存到系统照片图库。"),
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: isEn ? "Choose Finder Folder…" : "选择访达目录…", style: .default) { [weak self] _ in
            guard let self, let host = AppRootCoordinator.visibleViewController() else { return }
            MacFinderSaveManager.shared.presentFolderPicker(from: host) { url in
                if let url {
                    NativeHUD.showSuccess(isEn ? "Saving to \(url.lastPathComponent)" : "已设置保存目录：\(url.lastPathComponent)")
                }
                self.rebuildAllPages()
            }
        })
        if MacFinderSaveManager.shared.hasConfiguredFolder {
            sheet.addAction(UIAlertAction(title: isEn ? "Use Photos Library" : "恢复保存到系统照片图库", style: .destructive) { [weak self] _ in
                MacFinderSaveManager.shared.clearFolderBookmark()
                NativeHUD.showSuccess(isEn ? "Restored Photos Library" : "已恢复保存到系统照片图库")
                self?.rebuildAllPages()
            })
        }
        sheet.addAction(UIAlertAction(title: t("cancel"), style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        }
        presenter.present(sheet, animated: true)
    }

    private func presentAIShowSettingsSheet() {
        Task {
            do {
                let current = try await runtime.api.getUserAIShowSettings()
                guard let presenter = AppRootCoordinator.visibleViewController() else { return }
                let sheet = UIAlertController(title: t("ai_work_display_settings"), message: nil, preferredStyle: .actionSheet)
                let showTitle = (current ? "✓ " : "") + t("show")
                let hideTitle = (!current ? "✓ " : "") + t("partially_hidden")
                sheet.addAction(UIAlertAction(title: showTitle, style: .default) { _ in
                    Task {
                        try? await PixAPRuntime.shared.api.postUserAIShowSettings(showAI: true)
                        await MainActor.run { NativeHUD.showSuccess(self.t("show")) }
                    }
                })
                sheet.addAction(UIAlertAction(title: hideTitle, style: .default) { _ in
                    Task {
                        try? await PixAPRuntime.shared.api.postUserAIShowSettings(showAI: false)
                        await MainActor.run { NativeHUD.showSuccess(self.t("partially_hidden")) }
                    }
                })
                sheet.addAction(UIAlertAction(title: t("cancel"), style: .cancel))
                sheet.popoverPresentationController?.sourceView = presenter.view
                sheet.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
                presenter.present(sheet, animated: true)
            } catch {
                NativeHUD.showError(t("loading_failed_retry_message"))
            }
        }
    }

    private func presentColorPicker(currentARGB: Int) {
        guard let presenter = AppRootCoordinator.visibleViewController(),
              !(presenter is UIColorPickerViewController) else { return }
        let picker = ThemeColorPicker()
        picker.onSelectARGB = { [weak self] rgb in
            guard let self else { return }
            self.activeColorPicker = nil
            if let rgb {
                self.runtime.settings.seedColorARGB = rgb
                PixAPNavigationBus.post(PixAPNavigationBus.refreshShellAppearance)
                self.rebuildAllPages()
            }
        }
        picker.delegate = picker
        picker.supportsAlpha = false
        let u = UInt32(bitPattern: Int32(truncatingIfNeeded: currentARGB))
        picker.selectedColor = UIColor(
            red: CGFloat((u >> 16) & 255) / 255,
            green: CGFloat((u >> 8) & 255) / 255,
            blue: CGFloat(u & 255) / 255,
            alpha: 1
        )
        picker.modalPresentationStyle = .pageSheet
        picker.presentationController?.delegate = picker
        activeColorPicker = picker
        presenter.present(picker, animated: true)
    }

    private func confirmDestructive(title: String, message: String?, actionTitle: String, onConfirm: @escaping () -> Void) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: t("cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: actionTitle, style: .destructive) { _ in onConfirm() })
        presenter.present(alert, animated: true)
    }

    private func openExternalURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        if url.scheme == "http" || url.scheme == "https",
           let presenter = AppRootCoordinator.visibleViewController() {
            let safari = SFSafariViewController(url: url)
            presenter.present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func shareExportedData(_ data: Data, fileName: String) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: fileURL, options: .atomic)
            let vc = UIActivityViewController(activityItems: [fileURL], applicationActivities: nil)
            vc.popoverPresentationController?.sourceView = presenter.view
            vc.popoverPresentationController?.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            presenter.present(vc, animated: true)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func pickJSONFile(completion: @escaping (Data) -> Void) {
        guard let presenter = AppRootCoordinator.visibleViewController() else { return }
        pendingImportCompletion = completion
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.json, .plainText, .data], asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        presenter.present(picker, animated: true)
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try? Data(contentsOf: url)
        Task { @MainActor in
            let cb = self.pendingImportCompletion
            self.pendingImportCompletion = nil
            if let data { cb?(data) }
        }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in
            self.pendingImportCompletion = nil
        }
    }

    private func haptic() {
        if runtime.settings.hapticFeedback {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private static func maskedEmail(_ email: String) -> String {
        guard let at = email.firstIndex(of: "@") else { return "••••••" }
        let local = email[..<at]
        let domain = email[at...]
        let head = local.prefix(2)
        return "\(head)***\(domain)"
    }
}
