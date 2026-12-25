import AppKit
import LocalAuthentication
import PixAPCore
import SwiftUI

// MARK: - General Settings Tab

struct MacGeneralSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState

    @State private var localRevision = 0
    @State private var showCustomHostSheet = false
    @State private var customHostInput = ""
    @State private var showAppLockUnavailableAlert = false
    @State private var isAuthenticatingLock = false
    @State private var showAnonymousCountPopover = false
    @State private var showDisableSubscriptionsAlert = false

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var language: AppLanguage { settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private func bump() {
        localRevision &+= 1
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = localRevision

        Form {
            appearanceAndLanguageSection
            networkSection
            browsingAndLayoutSection
            qualitySection
            downloadsAndBookmarkSection
            privacyAndSecuritySection
            otherSection
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showCustomHostSheet) {
            customImageHostSheet
        }
        .alert(t("app_lock_title", "应用锁"), isPresented: $showAppLockUnavailableAlert) {
            Button(t("ok", "好"), role: .cancel) {}
        } message: {
            Text(t("app_lock_unavailable_mac", "请先在系统设置中启用触控 ID 或登录密码"))
        }
        .alert(
            t("subscription_disable_confirm_title", "关闭订阅清单？"),
            isPresented: $showDisableSubscriptionsAlert
        ) {
            Button(t("subscription_disable_hide_only", "仅隐藏入口")) {
                settings.subscriptionListsEnabled = false
                bump()
            }
            Button(t("subscription_disable_hide_and_clear", "隐藏并清空订阅清单"), role: .destructive) {
                let rt = appState.runtime
                do {
                    try rt.subscriptionListStore.clearAllLists(forAccountKey: rt.activeAccountKey)
                    settings.subscriptionListsEnabled = false
                    bump()
                } catch {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        } message: {
            Text(t("subscription_disable_confirm_message", "仅隐藏入口会保留你已创建的订阅清单，随时重新开启即可恢复；清空操作无法撤销。"))
        }
    }

    // MARK: - Appearance & Language

    private struct AccentPreset: Identifiable {
        let argb: Int
        let en: String; let zhCN: String; let zhTW: String; let ja: String; let ko: String
        var id: Int { argb }
        var swatch: Color {
            if argb == AppSettingsStore.defaultSeedColorARGB { return Color(nsColor: .systemBlue) }
            return Color(pixapARGB: argb)
        }
        func label(_ lang: AppLanguage) -> String { lang.pick(en: en, zhCN: zhCN, zhTW: zhTW, ja: ja, ko: ko) }
    }

    private static let accentPresets: [AccentPreset] = [
        .init(argb: AppSettingsStore.defaultSeedColorARGB, en: "System Blue", zhCN: "系统蓝", zhTW: "系統藍", ja: "システムブルー", ko: "시스템 블루"),
        .init(argb: 0xFF0096FA, en: "Pixiv Blue", zhCN: "Pixiv 蓝", zhTW: "Pixiv 藍", ja: "Pixiv ブルー", ko: "Pixiv 블루"),
        .init(argb: 0xFF5856D6, en: "Indigo", zhCN: "靛蓝", zhTW: "靛藍", ja: "インディゴ", ko: "인디고"),
        .init(argb: 0xFF8E63CE, en: "Purple", zhCN: "紫色", zhTW: "紫色", ja: "パープル", ko: "퍼플"),
        .init(argb: 0xFFFB7299, en: "Pink", zhCN: "粉色", zhTW: "粉色", ja: "ピンク", ko: "핑크"),
        .init(argb: 0xFFE53935, en: "Red", zhCN: "红色", zhTW: "紅色", ja: "レッド", ko: "레드"),
        .init(argb: 0xFFFF9800, en: "Orange", zhCN: "橙色", zhTW: "橙色", ja: "オレンジ", ko: "오렌지"),
        .init(argb: 0xFF00C7BE, en: "Mint", zhCN: "薄荷青", zhTW: "薄荷青", ja: "ミント", ko: "민트"),
        .init(argb: 0xFF00ACC1, en: "Teal", zhCN: "青蓝", zhTW: "青藍", ja: "ティール", ko: "틸"),
        .init(argb: 0xFF43A047, en: "Green", zhCN: "绿色", zhTW: "綠色", ja: "グリーン", ko: "그린"),
    ]

    private var welcomePageSelection: Binding<WelcomeLaunchDestination> {
        Binding(
            get: {
                let current = settings.welcomeLaunchDestination
                return current == .me ? .bookmarks : current
            },
            set: { value in
                settings.welcomeLaunchDestination = value
                bump()
            }
        )
    }

    private var appearanceAndLanguageSection: some View {
        Section(t("general", "通用")) {
            Picker(t("select_language", "语言"), selection: Binding(get: { settings.languageNum }, set: { settings.languageNum = $0; bump() })) {
                ForEach(AppLanguage.allCases, id: \.rawValue) { lang in Text(lang.displayName).tag(lang.rawValue) }
            }

            // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），深色即 OLED 纯黑（#000000），不做独立 AMOLED 开关。
            Picker(t("theme", "外观主题"), selection: Binding(get: { settings.themeMode }, set: { settings.themeMode = $0; bump() })) {
                Text(t("theme_mode_system", "跟随系统")).tag(0)
                Text(t("theme_mode_light", "浅色")).tag(1)
                Text(t("theme_mode_dark", "深色")).tag(2)
            }

            LabeledContent(t("seed_color", "主题色")) {
                HStack(spacing: 6) {
                    ForEach(Self.accentPresets) { preset in
                        let selected = settings.seedColorARGB == preset.argb
                        Button {
                            settings.seedColorARGB = preset.argb
                            bump()
                        } label: {
                            Circle()
                                .fill(preset.swatch)
                                .frame(width: 18, height: 18)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.35 : 0.14), lineWidth: selected ? 1.5 : 0.6))
                        }
                        .buttonStyle(.plain)
                        .help(preset.label(language))
                    }
                    if settings.seedColorARGB != AppSettingsStore.defaultSeedColorARGB {
                        Button(t("reset", "重置")) {
                            settings.seedColorARGB = AppSettingsStore.defaultSeedColorARGB
                            bump()
                        }
                        .controlSize(.small)
                    }
                }
            }

            Picker(t("welcome_page", "启动时打开"), selection: welcomePageSelection) {
                Text("\(t("home", "首页")) · \(t("home_tab_illust", "插画"))").tag(WelcomeLaunchDestination.home(.illust))
                Text("\(t("home", "首页")) · \(t("home_tab_manga", "漫画"))").tag(WelcomeLaunchDestination.home(.manga))
                Text("\(t("home", "首页")) · \(t("home_tab_novel", "小说"))").tag(WelcomeLaunchDestination.home(.novel))
                Text("\(t("home", "首页")) · \(t("home_tab_artist", "画师"))").tag(WelcomeLaunchDestination.home(.artist))
                Divider()
                Text(t("tab_ranking", "榜单")).tag(WelcomeLaunchDestination.ranking)
                Divider()
                Text("\(t("tab_feed", "动态")) · \(t("tab_illust", "插画"))").tag(WelcomeLaunchDestination.feed(.illustManga))
                Text("\(t("tab_feed", "动态")) · \(t("home_tab_novel", "小说"))").tag(WelcomeLaunchDestination.feed(.novel))
                Text("\(t("tab_feed", "动态")) · \(t("quick_view_watchlist", "追更"))").tag(WelcomeLaunchDestination.feed(.watchlist))
                Text("\(t("tab_feed", "动态")) · \(t("feed_filter_friends", "好友"))").tag(WelcomeLaunchDestination.feed(.friends))
                Divider()
                Text(t("bookmark", "收藏")).tag(WelcomeLaunchDestination.bookmarks)
                Text(t("quick_view_following", "关注")).tag(WelcomeLaunchDestination.following)
                Text(t("search", "搜索")).tag(WelcomeLaunchDestination.search)
            }

            Picker(t("update_check_frequency", "检查更新"), selection: Binding(get: { settings.updateCheckFrequency }, set: { settings.updateCheckFrequency = $0; bump() })) {
                ForEach(UpdateCheckFrequency.allCases, id: \.self) { freq in Text(updateFrequencyTitle(freq)).tag(freq) }
            }
        }
    }

    // MARK: - Network

    private var networkSection: some View {
        Section(t("network", "网络")) {
            // 用户决策：网络设置仅保留「普通模式（推荐）」与「兼容模式（实验性功能）」，OAuth 与 API 模式保持统一。
            Picker(
                t("network", "网络模式"),
                selection: Binding(
                    get: { settings.networkMode },
                    set: { newMode in
                        settings.networkMode = newMode
                        let rt = appState.runtime
                        Task.detached(priority: .utility) {
                            await rt.network.closeSessions()
                        }
                        bump()
                    }
                )
            ) {
                Text("\(t("network_mode_standard", "普通模式"))（\(t("network_mode_standard_subtitle", "推荐"))）")
                    .tag(NetworkMode.standard)
                Text("\(t("network_mode_ech", "兼容模式"))（\(t("network_mode_ech_subtitle", "实验性功能"))）")
                    .tag(NetworkMode.ech)
            }

            // 用户决策：图片站点仅保留官方默认（i.pximg.net）与纯用户自定义域名（占位符 cdn.example.com），严禁内置第三方镜像域名。
            if settings.networkMode.allowsImageSource {
                let currentHost = settings.rawPictureSource
                let isDefault = currentHost == AppSettingsStore.defaultImageHost

                LabeledContent(t("image_site", "图片站点")) {
                    HStack(spacing: 8) {
                        Text(isDefault ? "\(t("default_title", "默认")) (\(AppSettingsStore.defaultImageHost))" : currentHost)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Menu(t("edit", "修改")) {
                            Button {
                                settings.rawPictureSource = AppSettingsStore.defaultImageHost
                                bump()
                            } label: {
                                if isDefault {
                                    Label("\(t("default_title", "默认")) (\(AppSettingsStore.defaultImageHost))", systemImage: "checkmark")
                                } else {
                                    Text("\(t("default_title", "默认")) (\(AppSettingsStore.defaultImageHost))")
                                }
                            }

                            Button {
                                customHostInput = isDefault ? "" : currentHost
                                showCustomHostSheet = true
                            } label: {
                                if !isDefault {
                                    Label("\(t("custom_host", "自定义"))…", systemImage: "checkmark")
                                } else {
                                    Text("\(t("custom_host", "自定义"))…")
                                }
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
            }
        }
    }

    // MARK: - Browsing & Layout

    private var browsingAndLayoutSection: some View {
        let adaptiveLabel = t("column_adapt_label", "自适应")
        let maxCols = AppSettingsStore.macMaxArtworkColumns
        let currentCols = min(max(2, settings.resolvedHCrossCount(preferPadDefaults: true)), maxCols)

        return Section(t("layout_mode", "浏览与布局")) {
            // 用户决策：Mac 端画流列数统一为 2~6 列或自适应（默认自适应），无列宽滑块。
            Picker(
                t("artwork_column_count", "瀑布流列数"),
                selection: Binding<Int>(
                    get: { settings.hCrossAdapt ? 0 : currentCols },
                    set: { value in
                        let isAdaptive = (value == 0)
                        settings.crossAdapt = isAdaptive
                        settings.hCrossAdapt = isAdaptive
                        if !isAdaptive {
                            settings.crossCount = value
                            settings.hCrossCount = value
                        }
                        bump()
                    }
                )
            ) {
                Text(adaptiveLabel).tag(0)
                ForEach(2...maxCols, id: \.self) { count in
                    Text("\(count)").tag(count)
                }
            }

            // 用户决策：3.0 原生 macOS 允许用户选择是否默认在新窗口打开作品，默认关闭。
            Toggle(
                t("mac_open_artwork_new_window", "默认在新窗口打开作品"),
                isOn: Binding(
                    get: { settings.macOpenArtworkInNewWindow },
                    set: {
                        settings.macOpenArtworkInNewWindow = $0
                        bump()
                    }
                )
            )

            // 用户决策：3.0 偏好设置「使用标签筛选收藏」（小字：仅对本机浏览过的作品生效），默认开启。
            Toggle(
                isOn: Binding(
                    get: { settings.bookmarkTagFilterEnabled },
                    set: {
                        settings.bookmarkTagFilterEnabled = $0
                        bump()
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("bookmark_tag_filter_toggle", "使用标签筛选收藏"))
                    Text(t("bookmark_tag_filter_subtitle", "仅对本机浏览过的作品生效"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(
                t("show_feed_ai_badge", "画流显示 AI 标记"),
                isOn: Binding(
                    get: { settings.feedAIBadge },
                    set: {
                        settings.feedAIBadge = $0
                        bump()
                    }
                )
            )
        }
    }

    // MARK: - Image & Manga Quality

    private var qualitySection: some View {
        let qualityLabels = [
            t("medium", "中"),
            t("large", "大"),
            t("source", "原图"),
        ]

        return Section(t("artwork_quality", "图片画质")) {
            Picker(
                t("feed_preview_quality", "画流预览画质"),
                selection: Binding(
                    get: { min(max(0, settings.feedPreviewQuality), 2) },
                    set: { settings.feedPreviewQuality = $0; bump() }
                )
            ) {
                ForEach(0..<3, id: \.self) { idx in
                    Text(qualityLabels[idx]).tag(idx)
                }
            }

            Picker(
                t("illustration_detail_page_quality", "插画详情画质"),
                selection: Binding(
                    get: { min(max(0, settings.pictureQuality), 2) },
                    set: { settings.pictureQuality = $0; bump() }
                )
            ) {
                ForEach(0..<3, id: \.self) { idx in
                    Text(qualityLabels[idx]).tag(idx)
                }
            }

            Picker(
                t("manga_detail_page_quality", "漫画详情画质"),
                selection: Binding(
                    get: { min(max(0, settings.mangaQuality), 2) },
                    set: { settings.mangaQuality = $0; bump() }
                )
            ) {
                ForEach(0..<3, id: \.self) { idx in
                    Text(qualityLabels[idx]).tag(idx)
                }
            }
        }
    }

    // MARK: - Downloads & Bookmarks

    private var downloadsAndBookmarkSection: some View {
        Section(t("download_and_save", "下载与保存")) {
            LabeledContent(t("finder_save_folder", "下载文件夹")) {
                HStack(spacing: 8) {
                    Text(appState.selectedFolderDisplayName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Button(t("mac_choose_folder", "选择文件夹…")) {
                        appState.chooseDownloadFolder()
                    }
                    .controlSize(.small)

                    Button(t("mac_reveal_in_finder", "在访达中显示")) {
                        appState.revealDownloadFolder()
                    }
                    .controlSize(.small)
                }
            }

            // 用户决策：偏好设置提供「保存图片时写入作品信息」开关（默认开启），无损写入作品元数据。
            Toggle(
                t("save_image_embed_metadata", "保存图片时写入作品信息"),
                isOn: Binding(
                    get: { settings.saveImageEmbedMetadata },
                    set: {
                        settings.saveImageEmbedMetadata = $0
                        bump()
                    }
                )
            )

            Picker(
                t("max_download_task_running_count", "最大同时下载数"),
                selection: Binding(
                    get: { settings.maxRunningTask },
                    set: { settings.maxRunningTask = $0; bump() }
                )
            ) {
                ForEach(1...10, id: \.self) { count in
                    Text("\(count)").tag(count)
                }
            }

            Toggle(
                t("private_like_by_default", "默认私密收藏"),
                isOn: Binding(
                    get: { settings.defaultPrivateLike },
                    set: { settings.defaultPrivateLike = $0; bump() }
                )
            )

            Toggle(
                t("automatically_download_when_bookmarking", "收藏时自动下载"),
                isOn: Binding(
                    get: { settings.saveAfterStar },
                    set: { settings.saveAfterStar = $0; bump() }
                )
            )
        }
    }

    // MARK: - Privacy & Security

    private var privacyAndSecuritySection: some View {
        Section(t("privacy_and_security", "隐私与安全")) {
            // 用户决策：开启应用锁前校验本机支持触控 ID 或登录密码，关闭前验证身份防止误关。
            Toggle(
                t("app_lock_title", "触控 ID / Mac 密码应用锁"),
                isOn: Binding(
                    get: { settings.appLockEnabled },
                    set: { handleAppLockToggle($0) }
                )
            )
            .disabled(isAuthenticatingLock)

            if settings.appLockEnabled {
                Picker(
                    t("app_lock_timeout_title", "自动锁定时间"),
                    selection: Binding(
                        get: { settings.appLockTimeoutSeconds },
                        set: { settings.appLockTimeoutSeconds = $0; bump() }
                    )
                ) {
                    Text(t("app_lock_timeout_immediate", "立即")).tag(0)
                    Text(t("app_lock_timeout_1m", "1 分钟")).tag(60)
                    Text(t("app_lock_timeout_5m", "5 分钟")).tag(300)
                }
            }

            // 用户决策：偏好设置 → 隐私与安全 → 应用锁下方提供「历史与统计锁」，默认开启，关闭前验证身份。
            Toggle(
                t("history_stats_lock_title", "历史与统计锁"),
                isOn: Binding(
                    get: { settings.historyStatsLockEnabled },
                    set: { handleHistoryStatsLockToggle($0) }
                )
            )
            .disabled(isAuthenticatingLock)
        }
    }

    // MARK: - Other

    private var otherSection: some View {
        Section(t("other", "其他")) {
            // 用户决策：设置 → 其他 新增「节日氛围」选择项（自动 / 禁用 / 各具体节日）。
            Picker(
                t("holiday_atmosphere_title", "节日氛围"),
                selection: Binding(
                    get: { settings.holidayAtmospherePreference },
                    set: {
                        settings.holidayAtmospherePreference = $0
                        bump()
                    }
                )
            ) {
                ForEach(HolidayAtmospherePreference.allOptions, id: \.self) { option in
                    Text(option.displayTitle(language: settings.language)).tag(option)
                }
            }

            // 用户决策：默认开启「允许匿名计入用户数」，零 ID、零数据上传，可随时关闭。
            Toggle(
                isOn: Binding(
                    get: { settings.anonymousUsageCountingEnabled },
                    set: {
                        settings.anonymousUsageCountingEnabled = $0
                        bump()
                    }
                )
            ) {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("anonymous_user_count_title", "允许匿名计入用户数"))
                        Text(t("anonymous_user_count_subtitle", "不会上传任何数据"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        showAnonymousCountPopover = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showAnonymousCountPopover, arrowEdge: .trailing) {
                        anonymousCountInfoPopover
                    }
                }
            }

            Toggle(
                isOn: Binding(
                    get: { settings.subscriptionListsEnabled },
                    set: { enabled in
                        if enabled {
                            settings.subscriptionListsEnabled = true
                            bump()
                        } else {
                            showDisableSubscriptionsAlert = true
                        }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("subscription_lists_experimental_title", "订阅清单（实验性）"))
                    Text(t("subscription_lists_experimental_subtitle", "在动态页与侧边栏中显示自定义订阅清单"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(
                t("demo_mode_title", "演示模式"),
                isOn: Binding(
                    get: { appState.isDemoMode },
                    set: { appState.toggleDemoMode($0) }
                )
            )
        }
    }

    // MARK: - Sheets & Popovers

    private var customImageHostSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("custom_host", "自定义图片站点"))
                .font(.headline)

            Text(t("custom_host_hint", "仅输入域名，例如 cdn.example.com"))
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField("", text: $customHostInput, prompt: Text(AppSettingsStore.customImageHostPlaceholder))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())

            HStack {
                Spacer()
                Button(t("cancel", "取消")) {
                    showCustomHostSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button(t("ok", "确定")) {
                    let trimmed = customHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty {
                        settings.rawPictureSource = AppSettingsStore.defaultImageHost
                        bump()
                        showCustomHostSheet = false
                    } else if let normalized = AppSettingsStore.normalizePictureSource(trimmed) {
                        settings.rawPictureSource = normalized
                        bump()
                        showCustomHostSheet = false
                    } else {
                        appState.showToast(
                            t("custom_host_invalid", "请输入有效的域名，例如 cdn.example.com"),
                            isError: true
                        )
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private var anonymousCountInfoPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("anonymous_count_tip_title", "此选项是安全匿名的"))
                .font(.headline)
            Label(t("anonymous_count_tip_update_title", "您检查更新会使用户 +1"), systemImage: "arrow.up.circle.fill")
            Label(t("anonymous_count_tip_nodata_title", "您没有任何数据被发送"), systemImage: "hand.raised.fill")
            Label(t("anonymous_count_tip_oss_title", "源代码公开完全可审计"), systemImage: "checkmark.seal.fill")
            Label(t("anonymous_count_tip_toggle_title", "您随时可以完全关闭"), systemImage: "switch.2")
        }
        .font(.callout)
        .padding(16)
        .frame(width: 280, alignment: .leading)
    }

    // MARK: - Auth & Formatting Helpers

    private func handleAppLockToggle(_ enabled: Bool) {
        guard enabled != settings.appLockEnabled, !isAuthenticatingLock else { return }
        if enabled {
            guard MacAppLockManager.canEvaluateDeviceOwnerAuth() else {
                settings.appLockEnabled = false
                bump()
                showAppLockUnavailableAlert = true
                return
            }
            settings.appLockEnabled = true
            bump()
            return
        }
        authenticateToDisableLock(reason: t("app_lock_disable_reason", "验证身份以关闭应用锁")) {
            settings.appLockEnabled = false
        }
    }

    private func handleHistoryStatsLockToggle(_ enabled: Bool) {
        guard enabled != settings.historyStatsLockEnabled, !isAuthenticatingLock else { return }
        if enabled {
            settings.historyStatsLockEnabled = true
            bump()
            return
        }
        authenticateToDisableLock(reason: t("history_stats_lock_disable_reason", "验证身份以关闭历史与统计锁")) {
            settings.historyStatsLockEnabled = false
        }
    }

    private func authenticateToDisableLock(reason: String, onVerified: @escaping @MainActor () -> Void) {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            onVerified()
            bump()
            return
        }
        isAuthenticatingLock = true
        Task { @MainActor in
            defer {
                isAuthenticatingLock = false
                bump()
            }
            if let ok = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason), ok {
                onVerified()
            }
        }
    }

    private func updateFrequencyTitle(_ frequency: UpdateCheckFrequency) -> String {
        switch frequency {
        case .everyLaunch: return t("update_frequency_every_launch", "每次启动")
        case .sixHours: return t("update_frequency_six_hours", "每 6 小时")
        case .oneDay: return t("update_frequency_one_day", "一天")
        case .oneWeek: return t("update_frequency_one_week", "一周")
        case .never: return t("update_frequency_never", "永不")
        }
    }
}
