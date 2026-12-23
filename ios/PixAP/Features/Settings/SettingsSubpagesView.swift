import LocalAuthentication
import PixAPCore
import SwiftUI

// MARK: - Shared Row Components

struct SettingsRowLabel: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil

    var body: some View {
        #if targetEnvironment(macCatalyst)
        HStack(spacing: 11) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22, alignment: .center)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14.5))
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        #else
        HStack {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        #endif
    }
}

/// Disclosure chevron for hand-rolled settings rows — one spec everywhere
/// (root list, subpages, account sheet), matching the system NavigationLink
/// chevron weight so pushed pages never show a different arrow.
struct SettingsRowChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
    }
}

struct SettingsPageStyleModifier: ViewModifier {
    let title: String
    let pageKey: String
    let preferredColorScheme: ColorScheme?

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .listSectionSpacing(PixAPLayoutTokens.settingsSectionSpacing)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .macSettingsPolish()
            .macSettingsDetailContainer()
            .accessibilityIdentifier("settings-page-\(pageKey)")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
    }
}

extension View {
    func settingsSubpageStyle(title: String, pageKey: String, preferredColorScheme: ColorScheme?) -> some View {
        modifier(SettingsPageStyleModifier(title: title, pageKey: pageKey, preferredColorScheme: preferredColorScheme))
    }

    func settingsRowBackground() -> some View {
        listRowBackground(Color.pixapCardBackground)
    }
}

// MARK: - Quality & General Settings

struct QualitySettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showCustomHostPrompt = false
    @State private var customHostInput = ""
    @State private var showAnonymousCountPrivacyTip = false
    @State private var showAppLockUnavailableAlert = false
    @State private var isAuthenticatingAppLockChange = false

    // 用户决策：iPhone Duo 全屏内屏直接按 iPad 处理，偏好设置同步展示 iPad 的竖屏布局与横/竖屏双列数配置。
    private var isPhone: Bool { !(model.wide || UIDevice.current.isPadOrMac) }
    private let widgetTypes = ["recom", "rank", "follow_illust"]

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings
        let qualityOptions = [model.l10n("medium"), model.l10n("large"), model.l10n("source")]
        let adaptiveColumnTitle = model.l10n("column_adapt_label", fallback: "自适应")

        ScrollViewReader { proxy in
            List {
                generalSection(s: s)
                layoutSection(s: s, adaptiveColumnTitle: adaptiveColumnTitle)

                Section(header: Text(model.l10n("artwork_quality"))) {
                    qualityPicker(id: "feed_preview_quality", title: model.l10n("feed_preview_quality"), options: qualityOptions, keyPath: \.feedPreviewQuality)
                    qualityPicker(id: "picture_quality", title: model.l10n("illustration_detail_page_quality"), options: qualityOptions, keyPath: \.pictureQuality)
                    qualityPicker(id: "manga_quality", title: model.l10n("manga_detail_page_quality"), options: qualityOptions, keyPath: \.mangaQuality)
                    qualityPicker(id: "zoom_quality", title: model.l10n("large_preview_zoom_quality"), options: [model.l10n("large"), model.l10n("source")], keyPath: \.zoomQuality)
                }

                Section(header: Text(model.l10n("browsing_gestures", fallback: "手势与交互"))) {
                    // 用户决策：移除冗余的「长按保存时确认」与「详情页保存无需确认」开关，保存直接执行，多图全部保存与导出 PDF 统一收口至详情页右上角三点菜单。
                    // 用户决策：左右滑动切换作品与允许从右侧滑动返回通过边缘热区与中间安全区共存，互不冲突。
                    #if !targetEnvironment(macCatalyst)
                    settingsToggle(id: "swipe_change_artwork", title: model.l10n("swipe_to_switch_artworks"), keyPath: \.swipeChangeArtwork)
                    settingsToggle(id: "artwork_right_edge_back", title: model.l10n("artwork_right_edge_back"), keyPath: \.artworkRightEdgeBack)
                    #endif
                    // 用户决策：默认关闭「漫画向右翻页」开关，文案极简无副标题。
                    settingsToggle(id: "manga_zoom_rtl", title: model.l10n("manga_zoom_rtl", fallback: "漫画向右翻页"), keyPath: \.mangaZoomRTL)
                    #if !targetEnvironment(macCatalyst)
                    // 用户决策：新增单个「长按作品直接下载」开关（默认关闭）；开启后卡片下载全部图片、详情图与大图查看器下载当前单张图，并使原长按菜单失效。
                    Toggle(isOn: Binding(get: { s.longPressDirectDownload }, set: {
                        model.triggerHaptic()
                        s.longPressDirectDownload = $0
                        model.bumpRevision()
                    })) {
                        SettingsRowLabel(
                            title: model.l10n("long_press_direct_download", fallback: "长按作品直接下载"),
                            detail: model.l10n("long_press_direct_download_subtitle", fallback: "开启后将停用原有长按菜单")
                        )
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-quality-long_press_direct_download")
                    settingsToggle(id: "haptic_feedback", title: model.l10n("haptic_feedback"), get: { s.hapticFeedback }) { enabled in
                        s.hapticFeedback = enabled
                        if enabled { PixAPHaptics.impact(.light) }
                        model.bumpRevision()
                    }
                    #endif
                }

                downloadAndSaveSection(s: s)

                Section(header: Text(model.l10n("bookmark"))) {
                    // 用户决策：3.0 废除旧版「收藏标签」，改为默认关闭的「使用标签筛选收藏」开关（小字：仅对本机浏览过的作品生效）。
                    Toggle(
                        isOn: Binding(
                            get: { s.bookmarkTagFilterEnabled },
                            set: { s.bookmarkTagFilterEnabled = $0; model.bumpRevision() }
                        )
                    ) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.l10n("bookmark_tag_filter_toggle", fallback: "使用标签筛选收藏"))
                            Text(model.l10n("bookmark_tag_filter_subtitle", fallback: "仅对本机浏览过的作品生效"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-quality-bookmark_tag_filter")
                    settingsToggle(id: "default_private_like", title: model.l10n("private_like_by_default"), keyPath: \.defaultPrivateLike)
                    settingsToggle(id: "follow_after_star", title: model.l10n("follow_after_star"), keyPath: \.followAfterStar)
                    settingsToggle(id: "auto_tag_when_star", title: model.l10n("automatically_tag_when_bookmarking"), keyPath: \.autoTagWhenStar)
                    settingsToggle(id: "save_after_star", title: model.l10n("automatically_download_when_bookmarking"), keyPath: \.saveAfterStar)
                    settingsToggle(id: "star_after_save", title: model.l10n("automatically_bookmark_when_downloading"), keyPath: \.starAfterSave)
                }

                privacySection(s: s)
                otherSection(s: s)
            }
            .alert(model.l10n("custom_host"), isPresented: $showCustomHostPrompt) {
                TextField(AppSettingsStore.customImageHostPlaceholder, text: $customHostInput)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button(model.l10n("ok")) {
                    let raw = customHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { return }
                    if let sanitized = Self.sanitizeCustomImageHost(raw) {
                        model.setPictureSource(sanitized)
                    } else {
                        NativeHUD.showError(model.l10n("custom_host_invalid", fallback: "请输入有效的域名，例如 cdn.example.com"))
                    }
                }
                Button(model.l10n("cancel"), role: .cancel) {}
            } message: {
                Text(model.l10n("custom_host_hint", fallback: "仅输入域名，例如 cdn.example.com"))
            }
            .alert(model.l10n("app_lock_title", fallback: "应用锁"), isPresented: $showAppLockUnavailableAlert) {
                Button(model.l10n("ok", fallback: "好"), role: .cancel) {}
            } message: {
                #if targetEnvironment(macCatalyst)
                Text(model.l10n("app_lock_unavailable_mac", fallback: "请先在系统设置中启用触控 ID 或登录密码"))
                #else
                Text(model.l10n("app_lock_unavailable", fallback: "请先在系统设置中启用设备密码或面容 ID"))
                #endif
            }
            .settingsSubpageStyle(title: model.l10n("quality_setting"), pageKey: "quality", preferredColorScheme: model.preferredColorScheme)
            #if targetEnvironment(simulator) || DEBUG
            .task {
                let env = ProcessInfo.processInfo.environment
                guard env["PIXAP_DEMO_SCROLL_TO"] == "other" || env["PIXAP_DEMO_SHOW_ANONYMOUS_TIP"] == "1" else { return }
                try? await Task.sleep(nanoseconds: 900_000_000)
                withAnimation(nil) { proxy.scrollTo("settings-quality-anonymous_user_count-row", anchor: .bottom) }
                try? await Task.sleep(nanoseconds: 400_000_000)
                withAnimation(nil) { proxy.scrollTo("settings-quality-anonymous_user_count-row", anchor: .bottom) }
                if env["PIXAP_DEMO_SHOW_ANONYMOUS_TIP"] == "1" {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    showAnonymousCountPrivacyTip = true
                }
            }
            #endif
        }
    }

    @ViewBuilder
    private func generalSection(s: AppSettingsStore) -> some View {
        Section(header: Text(model.l10n("general", fallback: "通用"))) {
            // 用户决策：网络设置不再单独起二级页，直接在「偏好设置 → 通用」通过下拉菜单在「普通模式（推荐）」与「兼容模式（实验性功能）」之间切换；
            // 选中兼容模式时同区展开图片站点下拉选择（仅内置官方默认与用户自定义域名，不预设第三方镜像域名）。
            MacCleanMenuPickerRow(
                title: model.l10n("network"),
                symbol: "network",
                detailedOptions: [
                    (NetworkMode.standard, model.l10n("network_mode_standard", fallback: "普通模式"), model.l10n("network_mode_standard_subtitle", fallback: "推荐")),
                    (NetworkMode.ech, model.l10n("network_mode_ech", fallback: "兼容模式"), model.l10n("network_mode_ech_subtitle", fallback: "实验性功能")),
                ],
                selection: Binding(get: { s.networkMode }, set: { model.triggerHaptic(); model.setNetworkMode($0) })
            )
            .settingsRowBackground()
            .accessibilityIdentifier("settings-quality-network")

            if s.networkMode.allowsImageSource {
                imageSiteMenuRow(s: s)
            }

            // 用户决策：主题设置收口于「偏好设置 → 通用」网络下方；语言选项使用文A图标（translate）。
            NavigationLink(value: SettingsDestination.theme.rawValue) {
                SettingsRowLabel(title: model.l10n("theme"), symbol: "paintbrush")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .settingsRowBackground()
            .accessibilityIdentifier("settings-quality-theme")

            MacCleanMenuPickerRow(
                title: model.l10n("select_language"),
                symbol: "translate",
                options: Array(AppLanguage.allCases.enumerated()).map { ($0.offset, $0.element.displayName) },
                selection: Binding(get: { s.languageNum }, set: { model.setLanguage($0) })
            )
            .settingsRowBackground()
            .accessibilityIdentifier("settings-quality-language")

            welcomePageMenuRow(s: s)

            // 用户决策：偏好设置允许设置检查更新频率（每次启动 / 六小时 / 一天 / 一周 / 永不），默认六小时。
            MacCleanMenuPickerRow(
                title: model.l10n("update_check_frequency", fallback: "检查更新"),
                symbol: "arrow.down.circle",
                options: UpdateCheckFrequency.allCases.map { ($0, model.updateFrequencyTitle($0)) },
                selection: Binding(get: { s.updateCheckFrequency }, set: {
                    model.triggerHaptic()
                    UpdateManager.shared.handlePreferenceFrequencyChange(to: $0)
                    model.bumpRevision()
                })
            )
            .settingsRowBackground()
            .accessibilityIdentifier("settings-quality-update_frequency")
        }
    }

    private func imageSiteMenuRow(s: AppSettingsStore) -> some View {
        let picSource = s.rawPictureSource
        let isDefaultHost = picSource == AppSettingsStore.defaultImageHost
        let isCustomHost = !isDefaultHost
        let defaultHostTitle = "\(model.l10n("default_title")) (\(AppSettingsStore.defaultImageHost))"
        let customHostTitle = isCustomHost ? "\(model.l10n("custom_host")) (\(picSource))" : model.l10n("custom_host")
        let currentHostTitle = isDefaultHost ? defaultHostTitle : customHostTitle

        // 使用内联 Menu 替代 Picker(.menu)，避免已选中自定义域名时因 tag 不变导致再次点击无法弹出编辑框。
        // 用户决策：仅保留官方默认与纯用户自定义域名（老用户已有自定义域名自动归入自定义项继续生效）。
        return Menu {
            hostMenuButton(title: defaultHostTitle, selected: isDefaultHost) { model.setPictureSource(AppSettingsStore.defaultImageHost) }
            hostMenuButton(title: customHostTitle, selected: isCustomHost) {
                customHostInput = isCustomHost ? picSource : ""
                showCustomHostPrompt = true
            }
        } label: {
            HStack(spacing: 12) {
                SettingsRowLabel(title: model.l10n("image_site"), symbol: "photo.on.rectangle.angled")
                    .foregroundStyle(.primary)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Text(currentHostTitle).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-image_site")
    }

    private func hostMenuButton(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { model.triggerHaptic(); action() } label: {
            if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    // 用户决策：「启动时打开」使用单个多层级下拉菜单直接覆盖 3.0 一级入口与子页，不额外拆分多个设置项。
    private func welcomePageMenuRow(s: AppSettingsStore) -> some View {
        let dest = s.welcomeLaunchDestination

        let homeOptions: [(section: WelcomeHomeSection, title: String)] = [
            (.illust, model.l10n("home_tab_illust", fallback: "插画")),
            (.manga, model.l10n("home_tab_manga", fallback: "漫画")),
            (.novel, model.l10n("home_tab_novel", fallback: "小说")),
            (.artist, model.l10n("home_tab_artist", fallback: "画师")),
        ]
        let feedOptions: [(section: WelcomeFeedSection, title: String)] = [
            (.illustManga, model.l10n("feed_tab_illust_manga", fallback: "插画·漫画")),
            (.novel, model.l10n("home_tab_novel", fallback: "小说")),
            (.watchlist, model.l10n("quick_view_watchlist", fallback: "追更")),
            (.friends, model.l10n("feed_filter_friends", fallback: "好友")),
        ]
        let meOptions: [(dest: WelcomeLaunchDestination, title: String)] = [
            (.me, model.l10n("tab_me", fallback: "我的")),
            (.bookmarks, model.l10n("bookmark", fallback: "收藏")),
            (.following, model.l10n("me_my_following", fallback: "我的关注")),
        ]

        let isHome: Bool = { if case .home = dest { return true }; return false }()
        let isFeed: Bool = { if case .feed = dest { return true }; return false }()
        let isMeGroup: Bool = (dest == .me || dest == .bookmarks || dest == .following)

        let currentTitle: String = {
            switch dest {
            case .home(let sec):
                let sub = homeOptions.first(where: { $0.section == sec })?.title ?? homeOptions[0].title
                return "\(model.l10n("home")) · \(sub)"
            case .ranking:
                return model.l10n("tab_ranking", fallback: model.l10n("rank"))
            case .feed(let sec):
                let sub = feedOptions.first(where: { $0.section == sec })?.title ?? feedOptions[0].title
                return "\(model.l10n("tab_feed", fallback: "动态")) · \(sub)"
            case .me:
                return model.l10n("tab_me", fallback: "我的")
            case .bookmarks:
                return "\(model.l10n("tab_me", fallback: "我的")) · \(model.l10n("bookmark", fallback: "收藏"))"
            case .following:
                return "\(model.l10n("tab_me", fallback: "我的")) · \(model.l10n("me_my_following", fallback: "我的关注"))"
            case .search:
                return model.l10n("search")
            }
        }()

        return Menu {
            Menu {
                ForEach(homeOptions, id: \.section) { item in
                    hostMenuButton(title: item.title, selected: dest == .home(item.section)) {
                        s.welcomeLaunchDestination = .home(item.section)
                        model.bumpRevision()
                    }
                }
            } label: {
                if isHome { Label(model.l10n("home"), systemImage: "checkmark") } else { Text(model.l10n("home")) }
            }

            hostMenuButton(title: model.l10n("tab_ranking", fallback: model.l10n("rank")), selected: dest == .ranking) {
                s.welcomeLaunchDestination = .ranking
                model.bumpRevision()
            }

            Menu {
                ForEach(feedOptions, id: \.section) { item in
                    hostMenuButton(title: item.title, selected: dest == .feed(item.section)) {
                        s.welcomeLaunchDestination = .feed(item.section)
                        model.bumpRevision()
                    }
                }
            } label: {
                if isFeed {
                    Label(model.l10n("tab_feed", fallback: "动态"), systemImage: "checkmark")
                } else {
                    Text(model.l10n("tab_feed", fallback: "动态"))
                }
            }

            Menu {
                ForEach(meOptions, id: \.dest) { item in
                    hostMenuButton(title: item.title, selected: dest == item.dest) {
                        s.welcomeLaunchDestination = item.dest
                        model.bumpRevision()
                    }
                }
            } label: {
                if isMeGroup {
                    Label(model.l10n("tab_me", fallback: "我的"), systemImage: "checkmark")
                } else {
                    Text(model.l10n("tab_me", fallback: "我的"))
                }
            }

            hostMenuButton(title: model.l10n("search"), selected: dest == .search) {
                s.welcomeLaunchDestination = .search
                model.bumpRevision()
            }
        } label: {
            HStack(spacing: 12) {
                SettingsRowLabel(title: model.l10n("welcome_page"), symbol: "house")
                    .foregroundStyle(.primary)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Text(currentTitle).lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .foregroundStyle(Color.accentColor)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-welcome_page")
    }

    @ViewBuilder
    private func layoutSection(s: AppSettingsStore, adaptiveColumnTitle: String) -> some View {
        Section(header: Text(model.l10n("layout_mode", fallback: "显示与布局"))) {
            #if !targetEnvironment(macCatalyst)
            if isPhone {
                // 用户决策：iPhone 竖屏始终单栏，通过「允许横屏浏览」开关控制横屏（开启后允许横屏且横屏双栏）。
                settingsToggle(id: "allow_phone_landscape", title: model.l10n("allow_landscape_browsing"), get: { s.allowPhoneLandscape }) { enabled in
                    model.triggerHaptic()
                    s.allowPhoneLandscape = enabled
                    model.bumpRevision()
                    AppDelegate.refreshSupportedInterfaceOrientations(forcePortraitIfLocked: !enabled)
                }
            } else {
                // 用户决策：iPad 始终横屏双栏；竖屏状态作品布局提供单栏 / 双栏选项（带小字说明），默认双栏。
                Picker(selection: Binding(get: { s.padPortraitTwoColumn }, set: { s.padPortraitTwoColumn = $0; model.bumpRevision() })) {
                    VStack(alignment: .leading) {
                        Text(model.l10n("portrait_layout_single"))
                        Text(model.l10n("portrait_layout_single_desc"))
                    }
                    .tag(false)

                    VStack(alignment: .leading) {
                        Text(model.l10n("portrait_layout_double"))
                        Text(model.l10n("portrait_layout_double_desc"))
                    }
                    .tag(true)
                } label: {
                    SettingsRowLabel(title: model.l10n("portrait_artwork_layout"))
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-pad_portrait_layout")
            }

            // 用户决策：偏好设置新增「图片避让状态栏」开关（默认关闭，同时适用于 iPhone 与 iPad），横图默认已避让，开启后竖图与漫画也避让状态栏。
            settingsToggle(
                id: "detail_artwork_avoid_status_bar",
                title: model.l10n("detail_artwork_avoid_status_bar", fallback: "图片避让状态栏"),
                keyPath: \.detailArtworkAvoidStatusBar
            )
            #endif

            // 用户决策：移除全平台自适应列宽滑块与预览条；Mac 单一「作品列数」（2~6 + 自适应，默认自适应）；
            // iPad 分别显示「竖屏列数」（2~4 + 自适应）与「横屏列数」（2~6 + 自适应）；手机仅显示数字列数（2~4，无法选择自适应）。
            #if targetEnvironment(macCatalyst)
            macColumnCountPicker(s: s, adaptiveTitle: adaptiveColumnTitle)
            #else
            if isPhone {
                columnCountPicker(
                    pickerId: "cross_portrait",
                    title: model.l10n("artwork_column_count", fallback: "作品列数"),
                    maxColumns: 4,
                    allowAdaptive: false,
                    adaptiveTitle: adaptiveColumnTitle,
                    adaptKeyPath: \.crossAdapt,
                    currentCount: s.resolvedCrossCount(preferPadDefaults: false),
                    countKeyPath: \.crossCount
                )
            } else {
                columnCountPicker(
                    pickerId: "cross_portrait",
                    title: model.l10n("portrait_column_count", fallback: "竖屏列数"),
                    maxColumns: AppSettingsStore.padPortraitMaxArtworkColumns,
                    allowAdaptive: true,
                    adaptiveTitle: adaptiveColumnTitle,
                    adaptKeyPath: \.crossAdapt,
                    currentCount: s.resolvedCrossCount(preferPadDefaults: true),
                    countKeyPath: \.crossCount
                )

                columnCountPicker(
                    pickerId: "cross_landscape",
                    title: model.l10n("landscape_column_count", fallback: "横屏列数"),
                    maxColumns: AppSettingsStore.padLandscapeMaxArtworkColumns,
                    allowAdaptive: true,
                    adaptiveTitle: adaptiveColumnTitle,
                    adaptKeyPath: \.hCrossAdapt,
                    currentCount: s.resolvedHCrossCount(preferPadDefaults: true),
                    countKeyPath: \.hCrossCount
                )
            }
            #endif

            settingsToggle(id: "feed_ai_badge", title: model.l10n("show_feed_ai_badge"), keyPath: \.feedAIBadge)
            // 用户决策：内容过滤与屏蔽统一收口于「更多 → 设置」，不在偏好设置重复放置。
        }
    }

    @ViewBuilder
    private func downloadAndSaveSection(s: AppSettingsStore) -> some View {
        Section(header: Text(model.l10n("download_and_save", fallback: "下载与保存"))) {
            SaveImageMetadataSettingRow(model: model)

            qualityPicker(
                id: "max_running_task",
                title: model.l10n("max_download_task_running_count"),
                options: (1...10).map(String.init),
                selection: Binding(get: { max(0, s.maxRunningTask - 1) }, set: { s.maxRunningTask = $0 + 1; model.bumpRevision() })
            )

            #if targetEnvironment(macCatalyst)
            let folderLabel = MacFinderSaveManager.shared.folderDisplayName ?? model.l10n("photos_library")
            Button { model.presentMacSaveFolderOptions() } label: {
                HStack {
                    SettingsRowLabel(title: model.l10n("finder_save_folder"), detail: folderLabel)
                    Spacer()
                    SettingsRowChevron()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .settingsRowBackground()
            .accessibilityIdentifier("settings-quality-mac_save_folder")
            #endif
        }
    }

    #if targetEnvironment(macCatalyst)
    @ViewBuilder
    private func macColumnCountPicker(s: AppSettingsStore, adaptiveTitle: String) -> some View {
        let numbers = Array(2...AppSettingsStore.macMaxArtworkColumns)
        let options = numbers.map(String.init) + [adaptiveTitle]
        let adaptiveIndex = numbers.count
        let currentNumber = min(max(2, s.resolvedHCrossCount(preferPadDefaults: true)), AppSettingsStore.macMaxArtworkColumns)
        qualityPicker(
            id: "cross_landscape",
            title: model.l10n("artwork_column_count", fallback: "作品列数"),
            options: options,
            selection: Binding(
                get: { s.hCrossAdapt ? adaptiveIndex : (currentNumber - 2) },
                set: { idx in
                    let isAdaptive = (idx == adaptiveIndex)
                    s.crossAdapt = isAdaptive
                    s.hCrossAdapt = isAdaptive
                    if !isAdaptive {
                        let count = idx + 2
                        s.crossCount = count
                        s.hCrossCount = count
                    }
                    model.bumpRevision()
                }
            )
        )
    }
    #endif

    @ViewBuilder
    private func columnCountPicker(
        pickerId: String,
        title: String,
        maxColumns: Int,
        allowAdaptive: Bool,
        adaptiveTitle: String,
        adaptKeyPath: ReferenceWritableKeyPath<AppSettingsStore, Bool>,
        currentCount: Int,
        countKeyPath: ReferenceWritableKeyPath<AppSettingsStore, Int>
    ) -> some View {
        let s = model.settings
        let numbers = Array(2...max(2, maxColumns))
        let options = allowAdaptive ? (numbers.map(String.init) + [adaptiveTitle]) : numbers.map(String.init)
        let adaptiveIndex = numbers.count
        let clampedCurrent = min(max(2, currentCount), max(2, maxColumns))
        qualityPicker(
            id: pickerId,
            title: title,
            options: options,
            selection: Binding(
                get: { (allowAdaptive && s[keyPath: adaptKeyPath]) ? adaptiveIndex : (clampedCurrent - 2) },
                set: { idx in
                    if allowAdaptive && idx == adaptiveIndex {
                        s[keyPath: adaptKeyPath] = true
                    } else {
                        s[keyPath: adaptKeyPath] = false
                        s[keyPath: countKeyPath] = idx + 2
                    }
                    model.bumpRevision()
                }
            )
        )
    }

    @ViewBuilder
    private func privacySection(s: AppSettingsStore) -> some View {
        Section(header: Text(model.l10n("privacy_and_security", fallback: "隐私与安全"))) {
            // 用户决策：开启应用锁前必须校验本机已设密码/面容 ID 以防永久锁死；关闭前必须验证身份防止他人一键关闭。
            settingsToggle(id: "app_lock", title: model.l10n("app_lock_title", fallback: "应用锁"), get: { s.appLockEnabled }, set: handleAppLockToggle)
                .disabled(isAuthenticatingAppLockChange)

            if s.appLockEnabled {
                MacCleanMenuPickerRow(
                    title: model.l10n("app_lock_timeout_title", fallback: "自动锁定时间"),
                    options: [
                        (0, model.l10n("app_lock_timeout_immediate", fallback: "立即")),
                        (60, model.l10n("app_lock_timeout_1m", fallback: "1 分钟")),
                        (300, model.l10n("app_lock_timeout_5m", fallback: "5 分钟")),
                    ],
                    selection: Binding(get: { s.appLockTimeoutSeconds }, set: {
                        model.triggerHaptic()
                        s.appLockTimeoutSeconds = $0
                        model.bumpRevision()
                    })
                )
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-app_lock_timeout")
            }

            // 用户决策：偏好设置 → 隐私与安全 → 应用锁下方提供「历史与统计锁」，默认开启（老用户升级无感），关闭前若设备支持锁屏验证则先验证身份。
            settingsToggle(id: "history_stats_lock", title: model.l10n("history_stats_lock_title", fallback: "历史与统计锁"), get: { s.historyStatsLockEnabled }, set: handleHistoryStatsLockToggle)
                .disabled(isAuthenticatingAppLockChange)

            #if !targetEnvironment(macCatalyst)
            settingsToggle(id: "nsfw_mask", title: model.l10n("recent_screen_mask"), keyPath: \.nsfwAppSwitcherMask)
            #endif
        }
    }

    @ViewBuilder
    private func otherSection(s: AppSettingsStore) -> some View {
        Section(header: Text(model.l10n("other", fallback: "其他"))) {
            if PixAPPlatformCapabilities.supportsAppGroupWidgets {
                // 用户决策：偏好设置 → 小组件推荐内容增加小字提示：iOS 开启「需要 Face ID」会禁用小组件。
                qualityPicker(
                    id: "widget_type",
                    title: model.l10n("appwidget_recommend_type"),
                    detail: model.l10n("appwidget_face_id_note", fallback: "iOS开启'需要Face ID'会禁用小组件"),
                    options: [model.l10n("recommend"), model.l10n("rank"), model.l10n("news")],
                    selection: Binding(get: { widgetTypes.firstIndex(of: s.widgetIllustType) ?? 0 }, set: { idx in
                        if widgetTypes.indices.contains(idx) { model.setWidgetRecommendType(widgetTypes[idx]) }
                    })
                )
            }

            // 用户决策：偏好设置 → 其他 → 演示模式上方新增默认开启的「允许将我计入APP用户量」开关；
            // 下方小字提示完全匿名计数并附蓝色问号图标，点击弹出类「安全无虞」匿名隐私说明气泡。
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.l10n("anonymous_user_count_title", fallback: "允许匿名计入用户数"))
                        .foregroundStyle(.primary)

                    Button {
                        model.triggerHaptic()
                        showAnonymousCountPrivacyTip = true
                    } label: {
                        (
                            Text(model.l10n("anonymous_user_count_subtitle", fallback: "不会上传任何数据")).foregroundStyle(.secondary)
                            + Text(" ")
                            + Text(Image(systemName: "questionmark.circle")).foregroundStyle(.blue)
                        )
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-quality-anonymous_count_tip_button")
                    .popover(isPresented: $showAnonymousCountPrivacyTip, arrowEdge: .bottom) {
                        AnonymousCountPrivacyTipView(language: s.language)
                            .presentationCompactAdaptation(.popover)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Toggle("", isOn: Binding(get: { s.anonymousUsageCountingEnabled }, set: {
                    model.triggerHaptic()
                    s.anonymousUsageCountingEnabled = $0
                    model.bumpRevision()
                }))
                .labelsHidden()
                .accessibilityLabel(model.l10n("anonymous_user_count_title", fallback: "允许匿名计入用户数"))
                .accessibilityIdentifier("settings-quality-anonymous_user_count")
            }
            .id("settings-quality-anonymous_user_count-row")
            .settingsRowBackground()

            settingsToggle(id: "demo_mode", title: model.l10n("demo_mode_title"), get: { s.isDemoMode }, set: { model.toggleDemoMode($0) })
        }
    }

    private var isSimulatorDemoAuthBypass: Bool {
        #if targetEnvironment(simulator)
        return model.isDemoMode
        #else
        return false
        #endif
    }

    private func appLockDisableAuthReason(language: AppLanguage) -> String {
        switch language {
        case .zhCN: return "验证身份以关闭应用锁"
        case .zhTW: return "驗證身分以關閉應用程式鎖"
        case .enUS: return "Authenticate to turn off App Lock"
        case .ja: return "アプリロックをオフにするため認証してください"
        case .ko: return "앱 잠금을 끄려면 인증해 주세요"
        }
    }

    private func historyStatsLockDisableAuthReason(language: AppLanguage) -> String {
        switch language {
        case .zhCN: return "验证身份以关闭历史与统计锁"
        case .zhTW: return "驗證身分以關閉歷史與統計鎖"
        case .enUS: return "Authenticate to turn off History & Stats Lock"
        case .ja: return "履歴と統計ロックをオフにするため認証してください"
        case .ko: return "기록 및 통계 잠금을 끄려면 인증해 주세요"
        }
    }

    private func handleHistoryStatsLockToggle(_ enabled: Bool) {
        let s = model.settings
        guard enabled != s.historyStatsLockEnabled else { return }
        guard !isAuthenticatingAppLockChange else {
            model.bumpRevision()
            return
        }
        if enabled {
            model.triggerHaptic()
            s.historyStatsLockEnabled = true
            model.bumpRevision()
            return
        }
        let context = LAContext()
        var authError: NSError?
        if isSimulatorDemoAuthBypass || !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            model.triggerHaptic()
            s.historyStatsLockEnabled = false
            model.bumpRevision()
            return
        }
        isAuthenticatingAppLockChange = true
        model.bumpRevision()
        let reason = historyStatsLockDisableAuthReason(language: s.language)
        Task { @MainActor in
            defer {
                isAuthenticatingAppLockChange = false
                model.bumpRevision()
            }
            if let authenticated = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason), authenticated {
                PixAPHaptics.notification(.success)
                model.settings.historyStatsLockEnabled = false
            }
        }
    }

    private func handleAppLockToggle(_ enabled: Bool) {
        let s = model.settings
        guard enabled != s.appLockEnabled else { return }
        guard !isAuthenticatingAppLockChange else {
            model.bumpRevision()
            return
        }

        if enabled {
            if !isSimulatorDemoAuthBypass {
                let context = LAContext()
                var authError: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
                    PixAPHaptics.notification(.warning)
                    s.appLockEnabled = false
                    model.bumpRevision()
                    showAppLockUnavailableAlert = true
                    return
                }
            }
            model.triggerHaptic()
            s.appLockEnabled = true
            model.bumpRevision()
            return
        }

        let context = LAContext()
        var authError: NSError?
        if isSimulatorDemoAuthBypass || !context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) {
            model.triggerHaptic()
            s.appLockEnabled = false
            model.bumpRevision()
            return
        }

        isAuthenticatingAppLockChange = true
        model.bumpRevision()
        let reason = appLockDisableAuthReason(language: s.language)
        Task { @MainActor in
            defer {
                isAuthenticatingAppLockChange = false
                model.bumpRevision()
            }
            if let authenticated = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason), authenticated {
                PixAPHaptics.notification(.success)
                model.settings.appLockEnabled = false
            }
        }
    }

    private func qualityPicker(id: String, title: String, symbol: String? = nil, options: [String], keyPath: ReferenceWritableKeyPath<AppSettingsStore, Int>) -> some View {
        qualityPicker(
            id: id,
            title: title,
            symbol: symbol,
            options: options,
            selection: Binding(get: { model.settings[keyPath: keyPath] }, set: { model.settings[keyPath: keyPath] = $0; model.bumpRevision() })
        )
    }

    private func qualityPicker(id: String, title: String, detail: String? = nil, symbol: String? = nil, options: [String], selection: Binding<Int>) -> some View {
        MacCleanMenuPickerRow(
            title: title,
            detail: detail,
            symbol: symbol,
            options: Array(options.enumerated()).map { ($0.offset, $0.element) },
            selection: selection
        )
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-\(id)")
    }

    /// Normalizes a user-entered image host by stripping whitespace, `http(s)://` scheme,
    /// path components, and trailing slashes while rejecting malformed or whitespace-containing input.
    private static func sanitizeCustomImageHost(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }

        let candidateURLString: String
        if let schemeSep = trimmed.range(of: "://") {
            let scheme = trimmed[..<schemeSep.lowerBound].lowercased()
            guard scheme == "http" || scheme == "https" else { return nil }
            candidateURLString = trimmed
        } else {
            let cleaned = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleaned.isEmpty else { return nil }
            candidateURLString = "https://" + cleaned
        }

        guard let components = URLComponents(string: candidateURLString),
              let rawHost = components.host?.lowercased(),
              !rawHost.isEmpty else { return nil }
        guard rawHost.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":") }),
              !rawHost.hasPrefix("."), !rawHost.hasSuffix("."),
              !rawHost.hasPrefix("-"), !rawHost.hasSuffix("-"),
              !rawHost.contains(".."),
              (rawHost.contains(".") || rawHost == "localhost") else { return nil }
        if let port = components.port {
            guard (1...65535).contains(port) else { return nil }
            return rawHost.contains(":") ? "[\(rawHost)]:\(port)" : "\(rawHost):\(port)"
        }
        return rawHost
    }

    private func settingsToggle(id: String, title: String, detail: String? = nil, keyPath: ReferenceWritableKeyPath<AppSettingsStore, Bool>) -> some View {
        settingsToggle(id: id, title: title, detail: detail, get: { model.settings[keyPath: keyPath] }) {
            model.triggerHaptic()
            model.settings[keyPath: keyPath] = $0
            model.bumpRevision()
        }
    }

    private func settingsToggle(id: String, title: String, detail: String? = nil, get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: get, set: set)) {
            SettingsRowLabel(title: title, detail: detail)
        }
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-\(id)")
    }
}

// MARK: - Theme Settings

struct ThemeSettingsView: View {
    @ObservedObject var model: MoreSettingsModel

    private static let presetColors: [(hex: String, argb: UInt32)] = [
        ("FF0096FA", 0xFF0096FA),
        ("FF00ACC1", 0xFF00ACC1),
        ("FF43A047", 0xFF43A047),
        ("FFFF9800", 0xFFFF9800),
        ("FFFB7299", 0xFFFB7299),
        ("FF8E63CE", 0xFF8E63CE),
    ]

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings

        List {
            // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），统一使用单层真液态玻璃 LiquidGlassSegmentedBar，禁止裸 UISegmentedControl 或双层卡片套玻璃。
            Section {
                LiquidGlassSegmentedBar(
                    titles: [model.l10n("system"), model.l10n("light"), model.l10n("dark")],
                    selectedIndex: Binding(get: { min(max(0, model.settings.themeMode), 2) }, set: { model.setThemeMode($0) }),
                    height: PixAPLayoutTokens.segmentHeightStandalone,
                    apportionsByContent: false,
                    fillsProposedWidth: true
                )
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("settings-theme-appearance")
            }

            Section {
                Button { model.presentColorPicker() } label: {
                    HStack {
                        SettingsRowLabel(title: model.l10n("seed_color"), symbol: "eyedropper")
                        Spacer()
                        SettingsRowChevron()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-theme-picker")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Self.presetColors, id: \.hex) { preset in
                            let argbInt = Int(preset.argb)
                            Button { model.setSeedColorARGB(argbInt) } label: {
                                Circle()
                                    .fill(Color(red: Double((preset.argb >> 16) & 255) / 255, green: Double((preset.argb >> 8) & 255) / 255, blue: Double(preset.argb & 255) / 255))
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if s.seedColorARGB == argbInt {
                                            Image(systemName: "checkmark").foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("#" + String(preset.hex.suffix(6)))
                            .buttonStyle(.plain)
                        }
                    }
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-theme-presets")
            }
        }
        .settingsSubpageStyle(title: model.l10n("theme"), pageKey: "theme", preferredColorScheme: model.preferredColorScheme)
    }
}
