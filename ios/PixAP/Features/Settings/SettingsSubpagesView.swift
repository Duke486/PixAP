import LocalAuthentication
import PixAPCore
import SwiftUI

// MARK: - Shared Row Components

struct SettingsRowLabel: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil

    var body: some View {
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
    }
}

private struct SettingsPageStyleModifier: ViewModifier {
    let title: String
    let pageKey: String
    let preferredColorScheme: ColorScheme?

    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .accessibilityIdentifier("settings-page-\(pageKey)")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
    }
}

private extension View {
    func settingsSubpageStyle(
        title: String,
        pageKey: String,
        preferredColorScheme: ColorScheme?
    ) -> some View {
        modifier(
            SettingsPageStyleModifier(
                title: title,
                pageKey: pageKey,
                preferredColorScheme: preferredColorScheme
            )
        )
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

    private var isPhone: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    private let welcomeCodes = ["home", "rank", "quick_view", "search"]
    private let widgetTypes = ["recom", "rank", "follow_illust"]

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings

        ScrollViewReader { proxy in
        List {
            Section(header: Text(model.l10n("general", fallback: "通用"))) {
                // 用户决策：网络设置不再单独起二级页，直接在「偏好设置 → 通用」通过下拉菜单在「直接连接（推荐）」与「免代理连接（ECH）（实验性功能）」之间切换；
                // 选中 ECH 时同区展开图片站点下拉选择（支持默认、i.pixiv.re 与自定义域名）。
                Picker(
                    selection: Binding(
                        get: { s.networkMode },
                        set: { newValue in
                            model.triggerHaptic()
                            model.setNetworkMode(newValue)
                        }
                    )
                ) {
                    VStack {
                        Text(model.l10n("network_mode_standard", fallback: "直接连接"))
                        Text(model.l10n("network_mode_standard_subtitle", fallback: "推荐"))
                    }
                    .tag(NetworkMode.standard)

                    VStack {
                        Text(model.l10n("network_mode_ech", fallback: "免代理连接（ECH）"))
                        Text(model.l10n("network_mode_ech_subtitle", fallback: "实验性功能"))
                    }
                    .tag(NetworkMode.ech)
                } label: {
                    SettingsRowLabel(title: model.l10n("network"), symbol: "network")
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-network")

                if s.networkMode.allowsImageSource {
                    let picSource = s.rawPictureSource
                    let isDefaultHost = picSource == AppSettingsStore.defaultImageHost
                    let isMirrorHost = picSource == AppSettingsStore.mirrorImageHost
                    let isCustomHost = !isDefaultHost && !isMirrorHost
                    let defaultHostTitle = "\(model.l10n("default_title")) (\(AppSettingsStore.defaultImageHost))"
                    let customHostTitle = isCustomHost
                        ? "\(model.l10n("custom_host")) (\(picSource))"
                        : model.l10n("custom_host")
                    let currentHostTitle = isDefaultHost
                        ? defaultHostTitle
                        : (isMirrorHost ? AppSettingsStore.mirrorImageHost : customHostTitle)

                    // 使用内联 Menu 替代 Picker(.menu)，避免已选中自定义域名时因 tag 不变导致再次点击无法弹出编辑框。
                    Menu {
                        Button {
                            model.triggerHaptic()
                            model.setPictureSource(AppSettingsStore.defaultImageHost)
                        } label: {
                            if isDefaultHost {
                                Label(defaultHostTitle, systemImage: "checkmark")
                            } else {
                                Text(defaultHostTitle)
                            }
                        }

                        Button {
                            model.triggerHaptic()
                            model.setPictureSource(AppSettingsStore.mirrorImageHost)
                        } label: {
                            if isMirrorHost {
                                Label(AppSettingsStore.mirrorImageHost, systemImage: "checkmark")
                            } else {
                                Text(AppSettingsStore.mirrorImageHost)
                            }
                        }

                        Button {
                            model.triggerHaptic()
                            customHostInput = isCustomHost ? picSource : ""
                            showCustomHostPrompt = true
                        } label: {
                            if isCustomHost {
                                Label(customHostTitle, systemImage: "checkmark")
                            } else {
                                Text(customHostTitle)
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsRowLabel(title: model.l10n("image_site"), symbol: "photo.on.rectangle.angled")
                                .foregroundStyle(.primary)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            HStack(spacing: 5) {
                                Text(currentHostTitle)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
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

                // 用户决策：主题设置收口于「偏好设置 → 通用」网络下方；语言选项使用文A图标（translate）。
                NavigationLink(value: SettingsDestination.theme.rawValue) {
                    SettingsRowLabel(title: model.l10n("theme"), symbol: "paintbrush")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-theme")

                Picker(
                    selection: Binding(
                        get: { s.languageNum },
                        set: { model.setLanguage($0) }
                    )
                ) {
                    ForEach(Array(AppLanguage.allCases.enumerated()), id: \.offset) { idx, lang in
                        Text(lang.displayName).tag(idx)
                    }
                } label: {
                    SettingsRowLabel(title: model.l10n("select_language"), symbol: "translate")
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-language")

                // 用户决策：偏好设置允许设置检查更新频率（每次启动 / 六小时 / 一天 / 一周 / 永不），默认六小时。
                Picker(
                    selection: Binding(
                        get: { s.updateCheckFrequency },
                        set: { newValue in
                            model.triggerHaptic()
                            UpdateManager.shared.handlePreferenceFrequencyChange(to: newValue)
                            model.bumpRevision()
                        }
                    )
                ) {
                    ForEach(UpdateCheckFrequency.allCases, id: \.self) { freq in
                        Text(model.updateFrequencyTitle(freq)).tag(freq)
                    }
                } label: {
                    SettingsRowLabel(
                        title: model.l10n("update_check_frequency", fallback: "检查更新频率"),
                        symbol: "arrow.down.circle"
                    )
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-update_frequency")
            }

            Section(header: Text(model.l10n("artwork_quality"))) {
                qualityPicker(
                    id: "feed_preview_quality",
                    title: model.l10n("feed_preview_quality"),
                    options: [model.l10n("medium"), model.l10n("large"), model.l10n("source")],
                    selection: Binding(
                        get: { s.feedPreviewQuality },
                        set: { s.feedPreviewQuality = $0; model.bumpRevision() }
                    )
                )
                qualityPicker(
                    id: "picture_quality",
                    title: model.l10n("illustration_detail_page_quality"),
                    options: [model.l10n("medium"), model.l10n("large"), model.l10n("source")],
                    selection: Binding(
                        get: { s.pictureQuality },
                        set: { s.pictureQuality = $0; model.bumpRevision() }
                    )
                )
                qualityPicker(
                    id: "manga_quality",
                    title: model.l10n("manga_detail_page_quality"),
                    options: [model.l10n("medium"), model.l10n("large"), model.l10n("source")],
                    selection: Binding(
                        get: { s.mangaQuality },
                        set: { s.mangaQuality = $0; model.bumpRevision() }
                    )
                )
                qualityPicker(
                    id: "zoom_quality",
                    title: model.l10n("large_preview_zoom_quality"),
                    options: [model.l10n("large"), model.l10n("source")],
                    selection: Binding(
                        get: { s.zoomQuality },
                        set: { s.zoomQuality = $0; model.bumpRevision() }
                    )
                )
            }

            Section(header: Text(model.l10n("layout_mode"))) {
                qualityPicker(
                    id: "welcome_page",
                    title: model.l10n("welcome_page"),
                    options: [model.l10n("home"), model.l10n("rank"), model.l10n("quick_view"), model.l10n("search")],
                    selection: Binding(
                        get: { s.welcomeTabIndex },
                        set: { idx in
                            if welcomeCodes.indices.contains(idx) {
                                s.welcomePageType = welcomeCodes[idx]
                                model.bumpRevision()
                            }
                        }
                    )
                )

                if isPhone {
                    // 用户决策：iPhone 竖屏始终单栏，通过「允许横屏浏览」开关控制横屏（开启后允许横屏且横屏双栏）。
                    settingsToggle(
                        id: "allow_phone_landscape",
                        title: model.l10n("allow_landscape_browsing"),
                        get: { s.allowPhoneLandscape },
                        set: { enabled in
                            model.triggerHaptic()
                            s.allowPhoneLandscape = enabled
                            model.bumpRevision()
                            AppDelegate.refreshSupportedInterfaceOrientations(forcePortraitIfLocked: !enabled)
                        }
                    )
                } else {
                    // 用户决策：iPad 始终横屏双栏；竖屏状态作品布局提供单栏 / 双栏选项（带小字说明），默认双栏。
                    Picker(
                        selection: Binding(
                            get: { s.padPortraitTwoColumn },
                            set: { s.padPortraitTwoColumn = $0; model.bumpRevision() }
                        )
                    ) {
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

                qualityPicker(
                    id: "cross_portrait",
                    title: model.l10n("crosscount"),
                    symbol: "rectangle.portrait",
                    options: ["2", "3", "4", "Adapt"],
                    selection: Binding(
                        get: { s.crossAdapt ? 3 : min(max(0, s.crossCount - 2), 2) },
                        set: { idx in
                            if idx == 3 {
                                s.crossAdapt = true
                            } else {
                                s.crossAdapt = false
                                s.crossCount = idx + 2
                            }
                            model.bumpRevision()
                        }
                    )
                )

                if !isPhone {
                    qualityPicker(
                        id: "cross_landscape",
                        title: model.l10n("crosscount"),
                        symbol: "rectangle",
                        options: ["2", "3", "4", "Adapt"],
                        selection: Binding(
                            get: { s.hCrossAdapt ? 3 : min(max(0, s.hCrossCount - 2), 2) },
                            set: { idx in
                                if idx == 3 {
                                    s.hCrossAdapt = true
                                } else {
                                    s.hCrossAdapt = false
                                    s.hCrossCount = idx + 2
                                }
                                model.bumpRevision()
                            }
                        )
                    )
                }

                qualityPicker(
                    id: "max_running_task",
                    title: model.l10n("max_download_task_running_count"),
                    options: (1...10).map(String.init),
                    selection: Binding(
                        get: { max(0, s.maxRunningTask - 1) },
                        set: { s.maxRunningTask = $0 + 1; model.bumpRevision() }
                    )
                )

                #if targetEnvironment(macCatalyst)
                let folderLabel = MacFinderSaveManager.shared.folderDisplayName
                    ?? model.l10n("photos_library")
                Button {
                    model.presentMacSaveFolderOptions()
                } label: {
                    HStack {
                        SettingsRowLabel(
                            title: model.l10n("finder_save_folder"),
                            detail: folderLabel,
                            symbol: "folder"
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-quality-mac_save_folder")
                #endif

                qualityPicker(
                    id: "widget_type",
                    title: model.l10n("appwidget_recommend_type"),
                    options: [model.l10n("recommend"), model.l10n("rank"), model.l10n("news")],
                    selection: Binding(
                        get: { widgetTypes.firstIndex(of: s.widgetIllustType) ?? 0 },
                        set: { idx in
                            if widgetTypes.indices.contains(idx) {
                                model.setWidgetRecommendType(widgetTypes[idx])
                            }
                        }
                    )
                )
                // 用户决策：内容过滤与屏蔽统一收口于「更多 → 设置」，不在偏好设置重复放置。
            }

            Section(header: Text(model.l10n("privacy_and_security", fallback: "隐私与安全"))) {
                // 用户决策：开启应用锁前必须校验本机已设密码/面容 ID 以防永久锁死；关闭前必须验证身份防止他人一键关闭。
                settingsToggle(
                    id: "app_lock",
                    title: model.l10n("app_lock_title", fallback: "应用锁（面容 ID / 密码）"),
                    get: { s.appLockEnabled },
                    set: { enabled in
                        handleAppLockToggle(enabled)
                    }
                )
                .disabled(isAuthenticatingAppLockChange)

                if s.appLockEnabled {
                    Picker(
                        selection: Binding(
                            get: { s.appLockTimeoutSeconds },
                            set: { newValue in
                                model.triggerHaptic()
                                s.appLockTimeoutSeconds = newValue
                                model.bumpRevision()
                            }
                        )
                    ) {
                        Text(model.l10n("app_lock_timeout_immediate", fallback: "立即")).tag(0)
                        Text(model.l10n("app_lock_timeout_1m", fallback: "1 分钟")).tag(60)
                        Text(model.l10n("app_lock_timeout_5m", fallback: "5 分钟")).tag(300)
                    } label: {
                        SettingsRowLabel(
                            title: model.l10n("app_lock_timeout_title", fallback: "自动锁定时间"),
                            symbol: "timer"
                        )
                    }
                    .pickerStyle(.menu)
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-quality-app_lock_timeout")
                }

                settingsToggle(
                    id: "nsfw_mask",
                    title: model.l10n("recent_screen_mask"),
                    get: { s.nsfwAppSwitcherMask },
                    set: { model.triggerHaptic(); s.nsfwAppSwitcherMask = $0; model.bumpRevision() }
                )
            }

            Section(header: Text(model.l10n("browsing_gestures"))) {
                settingsToggle(
                    id: "long_press_save_confirm",
                    title: model.l10n("long_press_save_confirm"),
                    get: { s.longPressSaveConfirm },
                    set: { model.triggerHaptic(); s.longPressSaveConfirm = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "swipe_change_artwork",
                    title: model.l10n("swipe_to_switch_artworks"),
                    get: { s.swipeChangeArtwork },
                    set: { model.triggerHaptic(); s.swipeChangeArtwork = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "artwork_right_edge_back",
                    title: model.l10n("artwork_right_edge_back"),
                    detail: model.l10n("artwork_right_edge_back_description", fallback: "关闭滑动切换作品时生效"),
                    get: { s.artworkRightEdgeBack },
                    set: { model.triggerHaptic(); s.artworkRightEdgeBack = $0; model.bumpRevision() }
                )
                // 用户决策：默认关闭「大图查看漫画时向右翻页」开关，供漫画用户按需开启。
                settingsToggle(
                    id: "manga_zoom_rtl",
                    title: model.l10n("manga_zoom_rtl", fallback: "大图查看漫画时向右翻页"),
                    detail: model.l10n("manga_zoom_rtl_description", fallback: "日漫阅读习惯"),
                    get: { s.mangaZoomRTL },
                    set: { model.triggerHaptic(); s.mangaZoomRTL = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "haptic_feedback",
                    title: model.l10n("haptic_feedback"),
                    get: { s.hapticFeedback },
                    set: { enabled in
                        s.hapticFeedback = enabled
                        if enabled { PixAPHaptics.impact(.light) }
                        model.bumpRevision()
                    }
                )
                settingsToggle(
                    id: "illust_detail_save_skip_confirm",
                    title: model.l10n("illust_detail_save_skip_confirm"),
                    get: { s.illustDetailSaveSkipLongPress },
                    set: { model.triggerHaptic(); s.illustDetailSaveSkipLongPress = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "feed_ai_badge",
                    title: model.l10n("show_feed_ai_badge"),
                    get: { s.feedAIBadge },
                    set: { model.triggerHaptic(); s.feedAIBadge = $0; model.bumpRevision() }
                )
            }

            Section(header: Text(model.l10n("bookmark"))) {
                settingsToggle(
                    id: "follow_after_star",
                    title: model.l10n("follow_after_star"),
                    get: { s.followAfterStar },
                    set: { model.triggerHaptic(); s.followAfterStar = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "default_private_like",
                    title: model.l10n("private_like_by_default"),
                    get: { s.defaultPrivateLike },
                    set: { model.triggerHaptic(); s.defaultPrivateLike = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "save_after_star",
                    title: model.l10n("automatically_download_when_bookmarking"),
                    get: { s.saveAfterStar },
                    set: { model.triggerHaptic(); s.saveAfterStar = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "star_after_save",
                    title: model.l10n("automatically_bookmark_when_downloading"),
                    get: { s.starAfterSave },
                    set: { model.triggerHaptic(); s.starAfterSave = $0; model.bumpRevision() }
                )
                settingsToggle(
                    id: "auto_tag_when_star",
                    title: model.l10n("automatically_tag_when_bookmarking"),
                    get: { s.autoTagWhenStar },
                    set: { model.triggerHaptic(); s.autoTagWhenStar = $0; model.bumpRevision() }
                )
            }

            Section(header: Text(model.l10n("other", fallback: "其他"))) {
                // 用户决策：偏好设置 → 其他 → 演示模式上方新增默认开启的「允许将我计入APP用户量」开关；
                // 下方小字提示完全匿名计数并附蓝色问号图标，点击弹出类「安全无虞」匿名隐私说明气泡。
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.l10n("anonymous_user_count_title", fallback: "允许将我计入APP用户量"))
                            .foregroundStyle(.primary)

                        Button {
                            model.triggerHaptic()
                            showAnonymousCountPrivacyTip = true
                        } label: {
                            (
                                Text(model.l10n("anonymous_user_count_subtitle", fallback: "PixAP完全匿名计数，绝不会上传任何标识数据"))
                                    .foregroundStyle(.secondary)
                                + Text(" ")
                                + Text(Image(systemName: "questionmark.circle"))
                                    .foregroundStyle(.blue)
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

                    Toggle(
                        "",
                        isOn: Binding(
                            get: { s.anonymousUsageCountingEnabled },
                            set: { enabled in
                                model.triggerHaptic()
                                s.anonymousUsageCountingEnabled = enabled
                                model.bumpRevision()
                            }
                        )
                    )
                    .labelsHidden()
                    .accessibilityLabel(model.l10n("anonymous_user_count_title", fallback: "允许将我计入APP用户量"))
                    .accessibilityIdentifier("settings-quality-anonymous_user_count")
                }
                .id("settings-quality-anonymous_user_count-row")
                .settingsRowBackground()

                settingsToggle(
                    id: "demo_mode",
                    title: model.l10n("demo_mode_title"),
                    detail: model.l10n("demo_mode_hint", fallback: "仅展示本地示例内容"),
                    get: { s.isDemoMode },
                    set: { model.toggleDemoMode($0) }
                )
            }

            if s.crossAdapt || (!isPhone && s.hCrossAdapt) {
                Section(header: Text(model.l10n("layout_mode"))) {
                    if s.crossAdapt {
                        ColumnWidthSliderRow(
                            title: model.l10n("grid_column_width"),
                            columnCountLabel: model.l10n("crosscount"),
                            symbol: "rectangle.portrait",
                            value: s.crossAdaptWidth
                        ) { newWidth in
                            s.crossAdaptWidth = newWidth
                            model.bumpRevision()
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-quality-portraitWidth")
                    }
                    if !isPhone && s.hCrossAdapt {
                        ColumnWidthSliderRow(
                            title: model.l10n("grid_column_width"),
                            columnCountLabel: model.l10n("crosscount"),
                            symbol: "rectangle",
                            value: s.hCrossAdaptWidth
                        ) { newWidth in
                            s.hCrossAdaptWidth = newWidth
                            model.bumpRevision()
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-quality-landscapeWidth")
                    }
                }
            }
        }
        .alert(model.l10n("custom_host"), isPresented: $showCustomHostPrompt) {
            TextField(AppSettingsStore.defaultImageHost, text: $customHostInput)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button(model.l10n("ok")) {
                model.setPictureSource(customHostInput)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: {
            Text(AppSettingsStore.defaultImageHost)
        }
        .alert(
            model.l10n("app_lock_title", fallback: "应用锁（面容 ID / 密码）"),
            isPresented: $showAppLockUnavailableAlert
        ) {
            Button(model.l10n("ok", fallback: "好"), role: .cancel) {}
        } message: {
            Text(model.l10n("app_lock_unavailable", fallback: "请先在系统设置中启用设备密码或面容 ID"))
        }
        .settingsSubpageStyle(
            title: model.l10n("quality_setting"),
            pageKey: "quality",
            preferredColorScheme: model.preferredColorScheme
        )
        #if targetEnvironment(simulator) || DEBUG
        .task {
            let env = ProcessInfo.processInfo.environment
            let shouldScroll = env["PIXAP_DEMO_SCROLL_TO"] == "other"
                || env["PIXAP_DEMO_SHOW_ANONYMOUS_TIP"] == "1"
            guard shouldScroll else { return }
            try? await Task.sleep(nanoseconds: 900_000_000)
            withAnimation(nil) {
                proxy.scrollTo("settings-quality-anonymous_user_count-row", anchor: .bottom)
            }
            try? await Task.sleep(nanoseconds: 400_000_000)
            withAnimation(nil) {
                proxy.scrollTo("settings-quality-anonymous_user_count-row", anchor: .bottom)
            }
            if env["PIXAP_DEMO_SHOW_ANONYMOUS_TIP"] == "1" {
                try? await Task.sleep(nanoseconds: 500_000_000)
                showAnonymousCountPrivacyTip = true
            }
        }
        #endif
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
        case .zhCN:
            return "验证身份以关闭应用锁"
        case .zhTW:
            return "驗證身分以關閉應用程式鎖"
        case .enUS:
            return "Authenticate to turn off App Lock"
        case .ja:
            return "アプリロックをオフにするため認証してください"
        case .ko:
            return "앱 잠금을 끄려면 인증해 주세요"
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

        // Turning off App Lock: require device owner authentication when the device supports it.
        if isSimulatorDemoAuthBypass {
            model.triggerHaptic()
            s.appLockEnabled = false
            model.bumpRevision()
            return
        }

        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            model.triggerHaptic()
            s.appLockEnabled = false
            model.bumpRevision()
            return
        }

        isAuthenticatingAppLockChange = true
        // Keep the switch visually enabled until authentication succeeds.
        model.bumpRevision()
        let reason = appLockDisableAuthReason(language: s.language)
        Task { @MainActor in
            defer {
                isAuthenticatingAppLockChange = false
                model.bumpRevision()
            }
            do {
                let authenticated = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                if authenticated {
                    PixAPHaptics.notification(.success)
                    model.settings.appLockEnabled = false
                }
            } catch {
                // Keep App Lock enabled on cancellation or authentication failure.
            }
        }
    }

    private func qualityPicker(
        id: String,
        title: String,
        symbol: String? = nil,
        options: [String],
        selection: Binding<Int>
    ) -> some View {
        Picker(selection: selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                Text(option).tag(idx)
            }
        } label: {
            SettingsRowLabel(title: title, symbol: symbol)
        }
        .pickerStyle(.menu)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-\(id)")
    }

    private func settingsToggle(
        id: String,
        title: String,
        detail: String? = nil,
        get: @escaping () -> Bool,
        set: @escaping (Bool) -> Void
    ) -> some View {
        Toggle(isOn: Binding(get: get, set: set)) {
            SettingsRowLabel(title: title, detail: detail)
        }
        .settingsRowBackground()
        .accessibilityIdentifier("settings-quality-\(id)")
    }
}

// 用户决策：点击「允许将我计入APP用户量」旁蓝色问号图标后，以极简克制的类「安全无虞」气泡弹窗展示四项匿名保障承诺。
struct AnonymousCountPrivacyTipView: View {
    let language: AppLanguage

    private func l10n(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(l10n("anonymous_count_tip_title", "此选项是安全匿名的"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)

            tipRow(
                symbol: "arrow.up.circle.fill",
                tint: .blue,
                title: l10n("anonymous_count_tip_update_title", "您检查更新会使用户 +1")
            )
            tipRow(
                symbol: "hand.raised.fill",
                tint: .green,
                title: l10n("anonymous_count_tip_nodata_title", "您没有任何数据被发送")
            )
            tipRow(
                symbol: "checkmark.seal.fill",
                tint: .purple,
                title: l10n("anonymous_count_tip_oss_title", "源代码公开完全可审计"),
                detail: l10n("anonymous_count_tip_oss_detail", "计数方式与网络请求随时可供核查。")
            )
            tipRow(
                symbol: "switch.2",
                tint: .orange,
                title: l10n("anonymous_count_tip_toggle_title", "您随时可以完全关闭")
            )
        }
        .multilineTextAlignment(.leading)
        .padding(16)
        .frame(width: 288, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func tipRow(symbol: String, tint: Color, title: String, detail: String? = nil) -> some View {
        HStack(alignment: detail == nil ? .center : .top, spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ColumnWidthSliderRow: View {
    let title: String
    let columnCountLabel: String
    let symbol: String
    let value: Int
    let submit: (Int) -> Void

    @State private var draft: Double?

    var body: some View {
        let current = draft ?? Double(value)
        VStack(alignment: .leading) {
            Label(title, systemImage: symbol)
            Slider(
                value: Binding(get: { current }, set: { draft = $0 }),
                in: 50...2160,
                step: 1
            ) { editing in
                if !editing, let draft {
                    submit(Int(draft))
                    self.draft = nil
                }
            }
            .accessibilityLabel(title)
            GeometryReader { geometry in
                let count = max(1, Int(geometry.size.width / max(1, current)))
                VStack(alignment: .leading) {
                    Text("\(Int(current)) pt · \(columnCountLabel) \(count)")
                        .font(.caption)
                    HStack {
                        ForEach(0..<count, id: \.self) { _ in
                            Rectangle().fill(.quaternary)
                        }
                    }
                }
            }
            .frame(height: 52)
        }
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
            // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），统一使用单层真液态玻璃 LiquidGlassSegmentBar，禁止裸 UISegmentedControl 或双层卡片套玻璃。
            Section {
                LiquidGlassSegmentBar(
                    titles: [
                        model.l10n("system"),
                        model.l10n("light"),
                        model.l10n("dark"),
                    ],
                    selectedIndex: Binding(
                        get: { min(max(0, model.settings.themeMode), 2) },
                        set: { model.setThemeMode($0) }
                    )
                )
                .frame(height: 38)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("settings-theme-appearance")
            }

            Section {
                Button {
                    model.presentColorPicker()
                } label: {
                    HStack {
                        SettingsRowLabel(title: model.l10n("seed_color"), symbol: "eyedropper")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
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
                            Button {
                                model.setSeedColorARGB(argbInt)
                            } label: {
                                Circle()
                                    .fill(
                                        Color(
                                            red: Double((preset.argb >> 16) & 255) / 255,
                                            green: Double((preset.argb >> 8) & 255) / 255,
                                            blue: Double(preset.argb & 255) / 255
                                        )
                                    )
                                    .frame(width: 28, height: 28)
                                    .overlay {
                                        if s.seedColorARGB == argbInt {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(.white)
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
        .settingsSubpageStyle(
            title: model.l10n("theme"),
            pageKey: "theme",
            preferredColorScheme: model.preferredColorScheme
        )
    }
}

// MARK: - Shield / Mute Settings

struct ShieldSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showAddTagPrompt = false
    @State private var newTagInput = ""

    private static let orderedFilterRules: [ContentFilterRule] = [.show, .mask, .replace, .hide, .only]
    private static let orderedWidgetNsfwPolicies: [WidgetNsfwPolicy] = [.never, .allowR18, .allowR18G]

    private func widgetNsfwPolicyLabel(_ policy: WidgetNsfwPolicy) -> String {
        switch policy {
        case .never:
            return model.l10n("widget_nsfw_policy_never", fallback: "永不显示 NSFW（推荐）")
        case .allowR18:
            return model.l10n("widget_nsfw_policy_allow_r18", fallback: "允许 R-18")
        case .allowR18G:
            return model.l10n("widget_nsfw_policy_allow_r18g", fallback: "允许 R-18 怪诞")
        }
    }

    private func filterRuleLabel(_ rule: ContentFilterRule) -> String {
        switch rule {
        case .show:
            return model.l10n("content_filter_rule_show", fallback: "正常显示")
        case .mask:
            return model.l10n("content_filter_rule_mask", fallback: "星尘模糊")
        case .replace:
            return model.l10n("content_filter_rule_replace", fallback: "替换隐藏图")
        case .hide:
            return model.l10n("content_filter_rule_hide", fallback: "完全屏蔽")
        case .only:
            return model.l10n("content_filter_rule_only", fallback: "仅显示")
        }
    }

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings
        let sortedTags: [(id: Int, record: BanTagRecord)] = model.muteStore.banTags
            .compactMap { tag in tag.id.map { ($0, tag) } }
            .sorted { $0.record.name.localizedCaseInsensitiveCompare($1.record.name) == .orderedAscending }
        let banUsers: [(id: Int, record: BanUserRecord)] = model.muteStore.banUsers
            .compactMap { user in user.id.map { ($0, user) } }
        let banIllusts: [(id: Int, record: BanIllustRecord)] = model.muteStore.banIllusts
            .compactMap { work in work.id.map { ($0, work) } }
        let banComments: [(id: Int, record: BanCommentRecord)] = model.muteStore.banComments
            .compactMap { comment in comment.id.map { ($0, comment) } }

        List {
            Section(header: Text(model.l10n("content_filter_section", fallback: "内容分级与过滤"))) {
                contentFilterPicker(
                    id: "r18",
                    title: model.l10n("filter_dimension_r18", fallback: "R-18"),
                    symbol: "18.circle",
                    selection: Binding(
                        get: { s.r18FilterRule },
                        set: { model.triggerHaptic(); s.r18FilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "r18g",
                    title: model.l10n("filter_dimension_r18g", fallback: "R-18G"),
                    symbol: "exclamationmark.triangle",
                    selection: Binding(
                        get: { s.r18gFilterRule },
                        set: { model.triggerHaptic(); s.r18gFilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "spoiler",
                    title: model.l10n("filter_dimension_spoiler", fallback: "剧透"),
                    symbol: "eye.slash",
                    selection: Binding(
                        get: { s.spoilerFilterRule },
                        set: { model.triggerHaptic(); s.spoilerFilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "ai",
                    title: model.l10n("filter_dimension_ai", fallback: "AI 生成作品"),
                    symbol: "sparkles",
                    selection: Binding(
                        get: { s.aiFilterRule },
                        set: { model.triggerHaptic(); s.aiFilterRule = $0; model.bumpRevision() }
                    )
                )
                #if !targetEnvironment(macCatalyst)
                // 用户决策：屏蔽页新增「桌面小组件」独立三档策略（永不显示 NSFW（推荐）/ 允许 R-18 / 允许 R-18 怪诞）。
                Picker(
                    selection: Binding(
                        get: { s.widgetNsfwPolicy },
                        set: { newValue in
                            let oldValue = s.widgetNsfwPolicy
                            model.triggerHaptic()
                            s.widgetNsfwPolicy = newValue
                            model.bumpRevision()
                            let rt = PixAPRuntime.shared
                            Task.detached(priority: .utility) {
                                await rt.widgetPublisher.handleNsfwPolicyChanged(from: oldValue, to: newValue)
                            }
                        }
                    )
                ) {
                    ForEach(Self.orderedWidgetNsfwPolicies, id: \.self) { policy in
                        Text(widgetNsfwPolicyLabel(policy)).tag(policy)
                    }
                } label: {
                    SettingsRowLabel(
                        title: model.l10n("widget_nsfw_policy_title", fallback: "桌面小组件"),
                        symbol: "squares.below.rectangle"
                    )
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-widget_nsfw_policy")
                #endif
            }

            Section(header: Text(model.l10n("pixiv_account_shield_section", fallback: "Pixiv 账号设置"))) {
                Button {
                    model.presentAIShowSettingsSheet()
                } label: {
                    HStack {
                        SettingsRowLabel(title: model.l10n("ai_work_display_settings"), symbol: "sparkles")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-ai")

                Button {
                    model.presentRestrictedModeSettingsSheet()
                } label: {
                    HStack {
                        SettingsRowLabel(
                            title: model.l10n("restricted_mode_settings", fallback: "限制模式（安全模式）"),
                            symbol: "shield.lefthalf.filled"
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-restricted_mode")

                Button {
                    model.syncOfficialMuteList()
                } label: {
                    HStack {
                        SettingsRowLabel(
                            title: model.l10n("sync_official_mute_list", fallback: "同步 Pixiv 官方屏蔽列表"),
                            symbol: "arrow.triangle.2.circlepath"
                        )
                        Spacer()
                        if model.isSyncingOfficialMute {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSyncingOfficialMute)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-sync_official")
            }

            Section(header: Text(model.l10n("tag"))) {
                Button {
                    newTagInput = ""
                    showAddTagPrompt = true
                } label: {
                    Label(model.l10n("input"), systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-add")

                ForEach(sortedTags, id: \.id) { item in
                    Button {
                        model.confirmRemoveBanTag(id: item.id, displayName: item.record.name)
                    } label: {
                        SettingsRowLabel(title: item.record.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(model.l10n("copy")) {
                            UIPasteboard.general.string = item.record.name
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            model.removeBanTag(id: item.id)
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-tag-\(item.id)")
                }
            }

            Section(header: Text(model.l10n("painter"))) {
                ForEach(banUsers, id: \.id) { item in
                    let display = item.record.name.isEmpty ? item.record.userId : item.record.name
                    Button {
                        model.confirmRemoveBanUser(id: item.id, displayName: display)
                    } label: {
                        HStack {
                            SettingsRowLabel(title: display)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            model.removeBanUser(id: item.id)
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-user-\(item.id)")
                }
            }

            Section(header: Text(model.l10n("illust"))) {
                ForEach(banIllusts, id: \.id) { item in
                    let display = item.record.name.isEmpty ? item.record.illustId : item.record.name
                    Button {
                        model.confirmRemoveBanIllust(id: item.id, displayName: display)
                    } label: {
                        HStack {
                            SettingsRowLabel(title: display)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            model.removeBanIllust(id: item.id)
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-work-\(item.id)")
                }
            }

            Section(header: Text(model.l10n("banned_comments", fallback: "已屏蔽评论"))) {
                ForEach(banComments, id: \.id) { item in
                    let display = item.record.name.isEmpty ? "#\(item.record.commentId)" : item.record.name
                    let detail = item.record.name.isEmpty ? nil : "#\(item.record.commentId)"
                    Button {
                        model.confirmRemoveBanComment(id: item.id, displayName: display)
                    } label: {
                        HStack {
                            SettingsRowLabel(title: display, detail: detail, symbol: "bubble.left.and.exclamationmark.bubble.right")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            model.removeBanComment(id: item.id)
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-comment-\(item.id)")
                }
            }
        }
        .alert(model.l10n("input"), isPresented: $showAddTagPrompt) {
            TextField(model.l10n("input_regexp_hint"), text: $newTagInput)
            Button(model.l10n("ok")) {
                model.addBanTag(newTagInput)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: {
            Text(model.l10n("regex_hint", fallback: "支持正则，如 r'关键词'"))
        }
        .settingsSubpageStyle(
            title: model.l10n("content_filter_and_shield", fallback: "内容过滤与屏蔽"),
            pageKey: "shield",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    private func contentFilterPicker(
        id: String,
        title: String,
        symbol: String,
        selection: Binding<ContentFilterRule>
    ) -> some View {
        Picker(selection: selection) {
            ForEach(Self.orderedFilterRules, id: \.self) { rule in
                Text(filterRuleLabel(rule)).tag(rule)
            }
        } label: {
            SettingsRowLabel(title: title, symbol: symbol)
        }
        .pickerStyle(.menu)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-shield-filter-\(id)")
    }
}

// MARK: - App Data Settings

struct AppDataSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showFullExportSheet = false
    @State private var pendingFullExportOptions: AppSettingsStore.FullBackupExportOptions?

    var body: some View {
        let _ = model.settingsRevision

        List {
            // 用户决策：完整设置备份点击导出时弹窗允许勾选一并导出插画浏览历史、小说浏览历史与统计数据，
            // 完整导入自动适配完整备份与各项独立数据格式；统计数据导出入口仅置于本页。
            Section {
                HStack(spacing: 8) {
                    SettingsRowLabel(
                        title: model.l10n("full_settings_backup", fallback: "完整设置与数据备份"),
                        detail: model.l10n("full_settings_backup_detail", fallback: "偏好、标签、屏蔽与搜索历史"),
                        symbol: "externaldrive.badge.timemachine"
                    )
                    Spacer(minLength: 8)
                    Button {
                        model.importSettingsBackup()
                    } label: {
                        Text(model.l10n("import_title"))
                            .font(.footnote)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isPerformingBackupTransfer)

                    Button {
                        model.triggerHaptic()
                        showFullExportSheet = true
                    } label: {
                        Text(model.l10n("export"))
                            .font(.footnote)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isPerformingBackupTransfer)
                    .accessibilityIdentifier("settings-data-full-export")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .settingsRowBackground()
                .accessibilityIdentifier("settings-data-full-backup")
            } header: {
                Text(model.l10n("settings_and_data_backup", fallback: "设置与数据备份"))
            } footer: {
                Text(model.l10n("backup_multi_format_hint", fallback: "支持完整备份、单项记录与旧版备份导入"))
            }

            Section(header: Text(model.l10n("records_and_stats_backup", fallback: "记录与统计备份"))) {
                ForEach(DataBackupKind.allCases) { kind in
                    HStack(spacing: 8) {
                        SettingsRowLabel(
                            title: model.l10n(kind.l10nKey, fallback: kind.fallbackTitle),
                            symbol: kind.symbol
                        )
                        Spacer(minLength: 8)
                        Button {
                            model.importBackup(kind)
                        } label: {
                            Text(model.l10n("import_title"))
                                .font(.footnote)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isPerformingBackupTransfer)

                        Button {
                            model.exportBackup(kind)
                        } label: {
                            Text(model.l10n("export"))
                                .font(.footnote)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isPerformingBackupTransfer)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-data-\(kind.rawValue)")
                }
            }

            Section {
                Button(role: .destructive) {
                    model.clearCache()
                } label: {
                    HStack {
                        Image(systemName: "trash")
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.l10n("clear_all_cache"))
                            if let sizeText = model.cacheSizeText, !sizeText.isEmpty {
                                Text(sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-data-clear")
            }
        }
        .task {
            model.refreshCacheSize()
        }
        .sheet(
            isPresented: $showFullExportSheet,
            onDismiss: {
                if let options = pendingFullExportOptions {
                    pendingFullExportOptions = nil
                    model.exportSettingsBackup(options: options)
                }
            }
        ) {
            FullBackupExportOptionsSheet(model: model) { options in
                pendingFullExportOptions = options
                showFullExportSheet = false
            }
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .settingsSubpageStyle(
            title: model.l10n("app_data"),
            pageKey: "data",
            preferredColorScheme: model.preferredColorScheme
        )
    }
}

private struct FullBackupExportOptionsSheet: View {
    @ObservedObject var model: MoreSettingsModel
    let onConfirmExport: (AppSettingsStore.FullBackupExportOptions) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var includeIllustHistory = true
    @State private var includeNovelHistory = true
    @State private var includeBrowsingStats = true

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(model.l10n("backup_export_included_base", fallback: "基础内容"))) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.l10n("full_settings_backup", fallback: "完整设置与数据备份"))
                                .font(.body.weight(.medium))
                            Text(model.l10n("full_settings_backup_detail", fallback: "偏好、标签、屏蔽与搜索历史"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }

                Section(header: Text(model.l10n("backup_export_optional_items", fallback: "同时打包以下数据"))) {
                    Toggle(isOn: $includeIllustHistory) {
                        SettingsRowLabel(
                            title: model.l10n("illust_history", fallback: "插画浏览历史"),
                            symbol: DataBackupKind.illustHistory.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Toggle(isOn: $includeNovelHistory) {
                        SettingsRowLabel(
                            title: model.l10n("novel_history", fallback: "小说浏览历史"),
                            symbol: DataBackupKind.novelHistory.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Toggle(isOn: $includeBrowsingStats) {
                        SettingsRowLabel(
                            title: model.l10n("browsing_stats_data", fallback: "统计数据"),
                            symbol: DataBackupKind.browsingStats.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(model.l10n("backup_export_sheet_title", fallback: "选择导出内容"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.l10n("export")) {
                        model.triggerHaptic()
                        onConfirmExport(
                            AppSettingsStore.FullBackupExportOptions(
                                includeIllustHistory: includeIllustHistory,
                                includeNovelHistory: includeNovelHistory,
                                includeBrowsingStats: includeBrowsingStats
                            )
                        )
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("settings-data-full-export-confirm")
                }
            }
        }
    }
}

// MARK: - Favorite Tags Settings

struct FavoriteTagsSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showAddTagPrompt = false
    @State private var newTagInput = ""

    var body: some View {
        let _ = model.settingsRevision
        let tags = model.settings.bookTagList

        List {
            Section {
                Button {
                    newTagInput = ""
                    showAddTagPrompt = true
                } label: {
                    Label(model.l10n("add_favorite_tag", fallback: "添加收藏标签"), systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-tags-add")

                if tags.isEmpty {
                    SettingsRowLabel(title: model.l10n("no_more_data"), symbol: "bookmark")
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-tags-empty")
                } else {
                    ForEach(tags, id: \.self) { tag in
                        Button {
                            model.openSearchTag(tag)
                        } label: {
                            HStack {
                                SettingsRowLabel(title: "#\(tag)", symbol: "number")
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                model.removeFavoriteTag(tag)
                            } label: {
                                Label(model.l10n("delete"), systemImage: "trash")
                            }
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-tags-tag_\(tag)")
                    }
                }
            }
        }
        .alert(model.l10n("add_favorite_tag", fallback: "添加收藏标签"), isPresented: $showAddTagPrompt) {
            TextField(model.l10n("favorite_tag_placeholder", fallback: "输入标签名称"), text: $newTagInput)
            Button(model.l10n("ok")) {
                model.addFavoriteTag(newTagInput)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        }
        .settingsSubpageStyle(
            title: model.l10n("favorited_tag"),
            pageKey: "tags",
            preferredColorScheme: model.preferredColorScheme
        )
    }
}

// MARK: - About & Credits Settings

private enum AboutDebugPendingAction {
    case oobe
    case aliceNovel
}

struct AboutSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject private var updateManager = UpdateManager.shared

    @State private var brandIconTapCount = 0
    @State private var lastBrandIconTapAt: Date = .distantPast
    @State private var showDebugMenu = false
    @State private var debugMenuDismissGuardDuration: TimeInterval = 1.0
    @State private var pendingDebugAction: AboutDebugPendingAction?

    private var versionLabel: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "v\(short) (\(build))"
    }

    private func handleBrandIconTap() {
        // 用户决策：十连击打开调试菜单后 1 秒内禁止点击空白处误关菜单，同时在弹窗已展开时忽略多余连击。
        guard !showDebugMenu else { return }
        let now = Date()
        if now.timeIntervalSince(lastBrandIconTapAt) > 2.5 {
            brandIconTapCount = 0
        }
        lastBrandIconTapAt = now
        brandIconTapCount += 1
        if brandIconTapCount >= 10 {
            brandIconTapCount = 0
            debugMenuDismissGuardDuration = 1.0
            PixAPHaptics.notification(.success)
            showDebugMenu = true
        } else {
            PixAPHaptics.impact(.light)
        }
    }

    var body: some View {
        let _ = model.settingsRevision
        let status = updateManager.activeAboutStatus

        List {
            Section {
                VStack(spacing: 12) {
                    // 用户决策：关于页展示自适应亮暗色的 V4 精修版品牌图标，连续点击 10 次触发调试菜单。
                    Image("PixAPBrandIcon")
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 78, height: 78)
                        .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 19, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.16), radius: 12, y: 5)
                        .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        .onTapGesture {
                            handleBrandIconTap()
                        }
                        .accessibilityIdentifier("settings-about-brand-icon")

                    VStack(spacing: 8) {
                        Text("PixAP")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.primary)

                        // 用户决策：打开关于界面立即检查更新，在版本处显示「已是最新 / 有新版本」，有新版本点击直接打开更新详情弹窗。
                        versionStatusControl(status: status)

                        Text(model.l10n("about_tagline", fallback: "专为Apple设计的Pixiv体验 · iPhone / iPad / Mac"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-about-brand")
            }

            Section(header: Text(model.l10n("about_project_section", fallback: "项目与支持"))) {
                // 用户决策：更多、偏好设置、关于等界面中，凡是会打开浏览器的行与按钮一律使用右上角开口外链矢量图标 PixAPExternalLinkIcon，而非 >。
                aboutActionRow(id: "repo", title: "GitHub · Duke486/PixAP", symbol: "chevron.left.forwardslash.chevron.right", isExternalLink: true) {
                    model.openRepo()
                }

                // 用户决策：关于页「开放源代码许可」提供独立原生两段式列表页（项目许可 + 系统开源组件），支持离线阅读与复制完整许可正文。
                NavigationLink {
                    OpenSourceLicensesView(model: model)
                } label: {
                    SettingsRowLabel(
                        title: model.l10n("about_open_source_licenses"),
                        detail: "GNU GPL v3",
                        symbol: "doc.text"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-about-license")

                // 用户决策：关于页移除无实际信息的「签名证书」静态占位项。
                aboutActionRow(id: "share", title: model.l10n("about_share_app", fallback: "分享 PixAP"), symbol: "square.and.arrow.up") {
                    model.shareApp()
                }
            }

            Section(header: Text(model.l10n("about_acknowledgments_section", fallback: "致谢与灵感来源"))) {
                aboutActionRow(
                    id: "upstream",
                    title: "PixEz Flutter",
                    detail: model.l10n("about_credit_pixez_flutter", fallback: "Perol_Notsfsssf · 上游项目基线"),
                    symbol: "shippingbox",
                    isExternalLink: true
                ) {
                    model.openUpstream()
                }

                aboutActionRow(
                    id: "pixiv-swiftui",
                    title: "Pixiv-SwiftUI",
                    detail: model.l10n("about_credit_pixiv_swiftui", fallback: "Eslzzyl · 功能与原生体验参考"),
                    symbol: "sparkles.rectangle.stack",
                    isExternalLink: true
                ) {
                    model.openURL("https://github.com/Eslzzyl/Pixiv-SwiftUI")
                }

                aboutActionRow(
                    id: "hanairo",
                    title: "Hanairo",
                    detail: model.l10n("about_credit_hanairo", fallback: "youshen2 · 界面与交互参考"),
                    symbol: "drop.halffull",
                    isExternalLink: true
                ) {
                    model.openURL("https://github.com/youshen2/Hanairo")
                }

                aboutActionRow(
                    id: "linuxdo",
                    title: model.l10n("about_credit_linuxdo", fallback: "LINUX DO 社区"),
                    detail: "linux.do",
                    symbol: "person.3",
                    isExternalLink: true
                ) {
                    model.openURL("https://linux.do/")
                }

                NavigationLink {
                    UpstreamCreditsView(model: model)
                } label: {
                    SettingsRowLabel(
                        title: model.l10n("about_upstream_contributors", fallback: "上游贡献者名单"),
                        detail: model.l10n("about_upstream_contributors_detail", fallback: "PixEz Flutter 23 位贡献者"),
                        symbol: "person.2.circle"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-about-upstream-credits")
            }
        }
        .task {
            updateManager.checkImmediatelyForAbout()
            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            if PixAPRuntime.shared.isDemoMode,
               (ProcessInfo.processInfo.environment["PIXAP_DEMO_ABOUT_DEBUG"] == "1"
                || ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "about_debug") {
                debugMenuDismissGuardDuration = 0
                showDebugMenu = true
            }
            #endif
        }
        .sheet(
            isPresented: $showDebugMenu,
            onDismiss: {
                guard let action = pendingDebugAction else { return }
                pendingDebugAction = nil
                switch action {
                case .oobe:
                    model.presentOOBEPreviewWithoutMutatingData()
                case .aliceNovel:
                    model.presentAliceNovelSample()
                }
            }
        ) {
            AboutDebugMenuSheetView(
                model: model,
                updateManager: updateManager,
                dismissGuardDuration: debugMenuDismissGuardDuration,
                onClose: { showDebugMenu = false },
                onLaunchOOBEPreview: {
                    pendingDebugAction = .oobe
                    showDebugMenu = false
                },
                onLaunchAliceNovelSample: {
                    pendingDebugAction = .aliceNovel
                    showDebugMenu = false
                }
            )
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.fraction(0.72), .large])
            .presentationDragIndicator(.visible)
        }
        .settingsSubpageStyle(
            title: model.l10n("about"),
            pageKey: "about",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    @ViewBuilder
    private func versionStatusControl(status: AboutUpdateStatus) -> some View {
        let isUpdateAvailable: Bool = {
            if case .updateAvailable = status { return true }
            return false
        }()

        Button {
            switch status {
            case .updateAvailable(let info):
                updateManager.openDetails(for: info)
            case .upToDate, .failed, .idle:
                model.triggerHaptic()
                updateManager.checkImmediatelyForAbout()
            case .checking:
                break
            }
        } label: {
            HStack(spacing: 6) {
                Text(versionLabel)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isUpdateAvailable ? Color.accentColor : .secondary)

                Text("·")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.quaternary)

                switch status {
                case .idle, .checking:
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(model.l10n("checking_for_updates", fallback: "检查中…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                case .upToDate:
                    Text(model.l10n("version_up_to_date", fallback: "已是最新"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                case .updateAvailable:
                    HStack(spacing: 3) {
                        Text(model.l10n("version_update_available", fallback: "有新版本"))
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Color.accentColor)

                case .failed:
                    Text(model.l10n("update_check_failed", fallback: "检查失败"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(
                isUpdateAvailable ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-about-updates")
    }

    private func aboutActionRow(
        id: String,
        title: String,
        detail: String? = nil,
        symbol: String,
        isExternalLink: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                SettingsRowLabel(title: title, detail: detail, symbol: symbol)
                Spacer()
                if isExternalLink {
                    PixAPExternalLinkIcon(size: 13.5, lineWidth: 1.55)
                        .foregroundStyle(.tertiary)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-about-\(id)")
    }
}

struct UpstreamCreditsView: View {
    @ObservedObject var model: MoreSettingsModel

    private struct CreditEntry: Identifiable {
        let id: String
        let name: String
        let detail: String
        let avatarSource: String
    }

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

    private var creditEntries: [CreditEntry] {
        let isDemo = model.isDemoMode
        let meAvatar = DemoAssetBundle.filePath(for: "assets/images/me.jpg") ?? "assets/images/me.jpg"
        let rightNowAvatar = DemoAssetBundle.filePath(for: "assets/images/right_now.jpg") ?? "assets/images/right_now.jpg"
        let skimigeAvatar = isDemo
            ? (DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 32)) ?? DemoAssetBundle.canonicalAssetPath(index: 32))
            : "https://avatars.githubusercontent.com/u/9017470?s=96"

        var entries: [CreditEntry] = [
            CreditEntry(id: "Perol_Notsfsssf", name: "Perol_Notsfsssf", detail: model.l10n("perol_message"), avatarSource: meAvatar),
            CreditEntry(id: "Right now", name: "Right now", detail: model.l10n("right_now_message"), avatarSource: rightNowAvatar),
            CreditEntry(id: "Skimige", name: "Skimige", detail: model.l10n("skimige_message"), avatarSource: skimigeAvatar),
        ]
        for contributor in Self.contributors {
            let avatar: String
            if isDemo {
                let idx = 32 + ((Int(contributor.id) ?? 0) % 4)
                avatar = DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: idx)) ?? DemoAssetBundle.canonicalAssetPath(index: idx)
            } else {
                avatar = "https://avatars.githubusercontent.com/u/\(contributor.id)?s=96"
            }
            entries.append(CreditEntry(id: contributor.name, name: contributor.name, detail: contributor.detail, avatarSource: avatar))
        }
        return entries
    }

    var body: some View {
        let _ = model.settingsRevision

        List {
            Section(header: Text(model.l10n("about_original_credits"))) {
                ForEach(creditEntries) { credit in
                    HStack(spacing: 12) {
                        CreditAvatarView(source: credit.avatarSource)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(credit.name)
                            if !credit.detail.isEmpty {
                                Text(credit.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-about-\(credit.id)")
                }
            }
        }
        .settingsSubpageStyle(
            title: model.l10n("about_upstream_contributors", fallback: "上游贡献者名单"),
            pageKey: "upstream_credits",
            preferredColorScheme: model.preferredColorScheme
        )
    }
}

private struct CreditAvatarView: View {
    let source: String

    var body: some View {
        Group {
            if let localPath = DemoAssetBundle.filePath(for: source),
               let image = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: localPath, url: nil) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if !source.hasPrefix("http"),
                      let image = NativeArtworkImageLoader.shared.cachedOrLocalImage(path: source, url: nil) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AsyncImage(url: URL(string: source)) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
    }
}

// MARK: - Open Source Licenses

private struct OpenSourceLicenseEntry: Identifiable {
    let id: String
    let name: String
    let licenseName: String
    let role: String
    let symbol: String
    let urlString: String
    let fullTextProvider: () -> String
}

struct OpenSourceLicensesView: View {
    @ObservedObject var model: MoreSettingsModel

    private var projectEntries: [OpenSourceLicenseEntry] {
        [
            OpenSourceLicenseEntry(
                id: "pixap",
                name: "PixAP",
                licenseName: "GNU GPL v3.0",
                role: model.l10n(
                    "about_licenses_pixap_role",
                    fallback: "面向 Apple 平台的自由软件，由 Duke486 维护"
                ),
                symbol: "app.badge.checkmark",
                urlString: "https://github.com/Duke486/PixAP/blob/main/LICENSE",
                fullTextProvider: { OpenSourceLicenseCatalog.gplV3FullText() }
            ),
            OpenSourceLicenseEntry(
                id: "pixez-flutter",
                name: "PixEz Flutter",
                licenseName: "GNU GPL v3.0",
                role: model.l10n(
                    "about_licenses_pixez_role",
                    fallback: "上游开源项目基线（Perol_Notsfsssf）"
                ),
                symbol: "shippingbox",
                urlString: "https://github.com/Notsfsssf/pixez-flutter/blob/master/LICENSE",
                fullTextProvider: { OpenSourceLicenseCatalog.gplV3FullText() }
            ),
        ]
    }

    private var systemEntries: [OpenSourceLicenseEntry] {
        [
            OpenSourceLicenseEntry(
                id: "sqlite3",
                name: "SQLite 3",
                licenseName: "Public Domain",
                role: model.l10n(
                    "about_licenses_sqlite_role",
                    fallback: "本地数据与历史记录存储（libsqlite3）"
                ),
                symbol: "cylinder.split.1x2",
                urlString: "https://www.sqlite.org/copyright.html",
                fullTextProvider: { OpenSourceLicenseCatalog.sqlitePublicDomainNotice }
            ),
            OpenSourceLicenseEntry(
                id: "zlib",
                name: "zlib",
                licenseName: "zlib License",
                role: model.l10n(
                    "about_licenses_zlib_role",
                    fallback: "动图数据解压支持（libz）"
                ),
                symbol: "archivebox",
                urlString: "https://zlib.net/zlib_license.html",
                fullTextProvider: { OpenSourceLicenseCatalog.zlibLicenseText }
            ),
        ]
    }

    var body: some View {
        let _ = model.settingsRevision

        List {
            Section(
                header: Text(
                    model.l10n("about_licenses_project_section", fallback: "项目许可")
                )
            ) {
                ForEach(projectEntries) { entry in
                    licenseRow(entry)
                }
            }

            Section {
                ForEach(systemEntries) { entry in
                    licenseRow(entry)
                }
            } header: {
                Text(
                    model.l10n("about_licenses_system_section", fallback: "系统开源组件")
                )
            } footer: {
                Text(
                    model.l10n(
                        "about_licenses_zero_third_party_footer",
                        fallback: "PixAP 采用纯 Swift 原生构建，未引入外部第三方依赖包，仅链接上述系统内置开源组件。"
                    )
                )
            }
        }
        .settingsSubpageStyle(
            title: model.l10n("about_open_source_licenses", fallback: "开放源代码许可"),
            pageKey: "open_source_licenses",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    private func licenseRow(_ entry: OpenSourceLicenseEntry) -> some View {
        NavigationLink {
            LicenseDetailDocumentView(model: model, entry: entry)
        } label: {
            HStack(spacing: 12) {
                SettingsRowLabel(
                    title: entry.name,
                    detail: entry.role,
                    symbol: entry.symbol
                )
                Spacer(minLength: 8)
                Text(entry.licenseName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .settingsRowBackground()
        .accessibilityIdentifier("settings-license-\(entry.id)")
    }
}

private struct LicenseDetailDocumentView: View {
    @ObservedObject var model: MoreSettingsModel
    let entry: OpenSourceLicenseEntry
    @State private var fullText: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(entry.name)
                            .font(.headline)
                        Text(entry.licenseName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    Text(entry.role)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if !entry.urlString.isEmpty {
                        Button {
                            model.triggerHaptic()
                            model.openURL(entry.urlString)
                        } label: {
                            HStack(spacing: 5) {
                                Text(
                                    model.l10n("about_licenses_view_online", fallback: "在线查看原文")
                                )
                                .font(.caption.weight(.semibold))
                                PixAPExternalLinkIcon(size: 12, lineWidth: 1.55)
                            }
                            .foregroundStyle(Color.accentColor)
                            .padding(.top, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                Text(fullText)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(16)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = fullText
                    PixAPHaptics.notification(.success)
                    NativeHUD.showSuccess(model.l10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .disabled(fullText.isEmpty)
                .accessibilityLabel(model.l10n("copy", fallback: "复制"))
            }
        }
        .task {
            if fullText.isEmpty {
                fullText = entry.fullTextProvider()
            }
        }
        .accessibilityIdentifier("settings-license-detail-\(entry.id)")
    }
}
