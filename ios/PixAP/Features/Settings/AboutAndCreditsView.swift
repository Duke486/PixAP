import PixAPCore
import SwiftUI

// MARK: - Anonymous Usage Count Privacy Tip

// 用户决策：点击「允许将我计入APP用户量」旁蓝色问号图标后，以极简克制的类「安全无虞」气泡弹窗展示四项匿名保障承诺。
struct AnonymousCountPrivacyTipView: View {
    let language: AppLanguage

    private func l10n(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        PrivacyPromisePopoverView(
            title: l10n("anonymous_count_tip_title", "此选项是安全匿名的"),
            items: [
                PrivacyPromisePopoverItem(
                    icon: "arrow.up.circle.fill",
                    tint: .blue,
                    title: l10n("anonymous_count_tip_update_title", "您检查更新会使用户 +1")
                ),
                PrivacyPromisePopoverItem(
                    icon: "hand.raised.fill",
                    tint: .green,
                    title: l10n("anonymous_count_tip_nodata_title", "您没有任何数据被发送")
                ),
                PrivacyPromisePopoverItem(
                    icon: "checkmark.seal.fill",
                    tint: .purple,
                    title: l10n("anonymous_count_tip_oss_title", "源代码公开完全可审计"),
                    detail: l10n("anonymous_count_tip_oss_detail", "计数方式与网络请求随时可供核查。")
                ),
                PrivacyPromisePopoverItem(
                    icon: "switch.2",
                    tint: .orange,
                    title: l10n("anonymous_count_tip_toggle_title", "您随时可以完全关闭")
                ),
            ],
            fixedWidth: 288,
            spacing: 12,
            padding: 16
        )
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
                .macPlainButtonIfNeeded()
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
                            Button(role: .destructive) { model.removeFavoriteTag(tag) } label: { Label(model.l10n("delete"), systemImage: "trash") }
                        }
                        #if targetEnvironment(macCatalyst)
                        .contextMenu {
                            Button(role: .destructive) { model.removeFavoriteTag(tag) } label: { Label(model.l10n("delete"), systemImage: "trash") }
                        }
                        #endif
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
    @State private var showChangelogSheet = false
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
                        HStack(spacing: 8) {
                            Text("PixAP")
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.primary)
                            #if targetEnvironment(macCatalyst)
                            MacBetaBadgeView(l10n: { key, fallback in model.l10n(key, fallback: fallback) })
                            #endif
                        }

                        // 用户决策：打开关于界面立即检查更新，在版本处显示「已是最新 / 有新版本」，有新版本点击直接打开更新详情弹窗。
                        versionStatusControl(status: status)

                        Text(model.l10n("about_tagline", fallback: "专为 Apple 设计的 Pixiv 体验"))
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

            #if targetEnvironment(macCatalyst)
            MacBetaAboutNoticeSection(l10n: { key, fallback in model.l10n(key, fallback: fallback) })
            #endif

            Section(header: Text(model.l10n("about_project_section", fallback: "项目与支持"))) {
                // 用户决策：更多、偏好设置、关于等界面中，凡是会打开浏览器的行与按钮一律使用右上角开口外链矢量图标 PixAPExternalLinkIcon，而非 >。
                aboutActionRow(id: "repo", title: "GitHub · Duke486/PixAP", symbol: "chevron.left.forwardslash.chevron.right", isExternalLink: true) {
                    model.openRepo()
                }

                // 用户决策：关于页提供「更新日志」入口，点开即可查看最近 5 个版本的多语言更新日志。
                aboutActionRow(
                    id: "changelog",
                    title: model.l10n("about_release_notes", fallback: "更新日志"),
                    symbol: "list.bullet.rectangle"
                ) {
                    model.triggerHaptic()
                    showChangelogSheet = true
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

            Section {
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
                    detail: model.l10n("about_credit_pixiv_swiftui", fallback: "Eslzzyl · 产品思路与体验启发"),
                    symbol: "sparkles.rectangle.stack",
                    isExternalLink: true
                ) {
                    model.openURL("https://github.com/Eslzzyl/Pixiv-SwiftUI")
                }

                aboutActionRow(
                    id: "hanairo",
                    title: "Hanairo",
                    detail: model.l10n("about_credit_hanairo", fallback: "youshen2 · 视觉风格与交互启发"),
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
            } header: {
                Text(model.l10n("about_acknowledgments_section", fallback: "致谢与灵感来源"))
            } footer: {
                Text(
                    model.l10n(
                        "about_acknowledgments_footer",
                        fallback: "对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品思路与体验启发，PixAP 未复制或引用上述项目的任何源代码，全部功能均独立实现。"
                    )
                )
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
            .macSettingsPolish()
            .macSheetSize(width: 520, height: 600)
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.fraction(0.72), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showChangelogSheet) {
            ReleaseChangelogSheetView(
                model: model,
                updateManager: updateManager,
                onClose: { showChangelogSheet = false }
            )
            .macSheetSize(width: 580, height: 660)
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.large])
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
                    PixAPExternalLinkIcon(size: 13, lineWidth: 1.35)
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
        let perolAvatar = isDemo
            ? (DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 33)) ?? DemoAssetBundle.canonicalAssetPath(index: 33))
            : "https://avatars.githubusercontent.com/u/16934707?s=96"
        let rightNowAvatar = "sf:person.crop.circle.fill"
        let skimigeAvatar = isDemo
            ? (DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 32)) ?? DemoAssetBundle.canonicalAssetPath(index: 32))
            : "https://avatars.githubusercontent.com/u/9017470?s=96"

        var entries: [CreditEntry] = [
            CreditEntry(id: "Perol_Notsfsssf", name: "Perol_Notsfsssf", detail: model.l10n("perol_message"), avatarSource: perolAvatar),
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
    @State private var localImage: UIImage?
    @State private var loadedSource: String = ""

    private var resolvedLocalPath: String? {
        guard !source.hasPrefix("sf:"), !source.hasPrefix("http") else { return nil }
        return DemoAssetBundle.filePath(for: source) ?? source
    }

    var body: some View {
        Group {
            if source.hasPrefix("sf:") {
                let symbol = String(source.dropFirst(3))
                ZStack {
                    Color.secondary.opacity(0.14)
                    Image(systemName: symbol)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            } else if let localPath = resolvedLocalPath {
                if let img = (loadedSource == source ? localImage : nil)
                    ?? NativeArtworkImageLoader.shared.cachedImage(path: localPath, url: nil, maxPixelDimension: 120) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "person.crop.circle")
                        .foregroundStyle(.secondary)
                }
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
        .task(id: source) {
            guard let localPath = resolvedLocalPath else { return }
            if let hit = NativeArtworkImageLoader.shared.cachedImage(path: localPath, url: nil, maxPixelDimension: 120) {
                localImage = hit
                loadedSource = source
                return
            }
            let decoded: UIImage? = await Task.detached(priority: .utility) {
                NativeArtworkImageLoader.shared.cachedOrLocalImage(path: localPath, url: nil, maxPixelDimension: 120)
            }.value
            guard !Task.isCancelled else { return }
            localImage = decoded
            loadedSource = source
        }
    }
}

// MARK: - Recent Releases Loader & Changelog Views

extension UpdateManager {
    /// Returns up to 5 recent releases for the About "Release Notes" sheet.
    var activeChangelogEntries: [ReleaseHistoryEntry] {
        if PixAPRuntime.shared.isDemoMode {
            return Array(
                ReleaseNotesLocalizer.simulatedRecentReleases(
                    latestVersion: currentVersion,
                    latestDate: Date(),
                    count: ReleaseNotesLocalizer.defaultRecentLimit
                ).prefix(ReleaseNotesLocalizer.defaultRecentLimit)
            )
        }
        if !recentReleases.isEmpty {
            return Array(recentReleases.prefix(ReleaseNotesLocalizer.defaultRecentLimit))
        }
        if let latest = latestRelease {
            return latest.recentHistoryReleases(excludingLatest: false, limit: ReleaseNotesLocalizer.defaultRecentLimit)
        }
        if debugSimulateUpdate {
            return Array(
                ReleaseNotesLocalizer.simulatedRecentReleases(
                    latestVersion: fallbackSimulatedReleaseInfo.version,
                    latestDate: simulatedPublishedAt,
                    count: ReleaseNotesLocalizer.defaultRecentLimit
                ).prefix(ReleaseNotesLocalizer.defaultRecentLimit)
            )
        }
        return []
    }

    func loadRecentReleasesIfNeeded(force: Bool = false) {
        if PixAPRuntime.shared.isDemoMode {
            return
        }
        if !force && recentReleases.count >= 2 && (recentReleases.first?.hasUsableReleaseNotes ?? false) {
            return
        }
        guard !isLoadingRecentReleases else { return }

        isLoadingRecentReleases = true
        recentReleasesLoadFailed = false
        let allowAnonymous = PixAPRuntime.shared.settings.anonymousUsageCountingEnabled
        recentReleasesGeneration &+= 1
        let generation = recentReleasesGeneration
        recentReleasesTask?.cancel()
        recentReleasesTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.recentReleasesGeneration == generation {
                    self.isLoadingRecentReleases = false
                    self.recentReleasesTask = nil
                }
            }
            do {
                let fetched = try await ReleaseNotesLocalizer.fetchRecentReleases(
                    allowAnonymousEndpoint: allowAnonymous,
                    limit: 6
                )
                guard !Task.isCancelled, self.recentReleasesGeneration == generation else { return }
                if !fetched.isEmpty {
                    let isDegradedSameTop = fetched.first?.hasUsableReleaseNotes != true
                        && self.recentReleases.first?.hasUsableReleaseNotes == true
                        && self.recentReleases.first?.tagName == fetched.first?.tagName
                    if !isDegradedSameTop {
                        self.recentReleases = fetched
                    }
                    self.recentReleasesLoadFailed = false
                    self.backfillReleaseNotesIfNeeded(from: fetched)
                } else if self.recentReleases.isEmpty {
                    self.recentReleasesLoadFailed = true
                }
            } catch {
                guard !Task.isCancelled, self.recentReleasesGeneration == generation else { return }
                if self.recentReleases.isEmpty {
                    self.recentReleasesLoadFailed = true
                }
            }
        }
    }
}

/// Distinct external divider band + independent muted history cards rendered inside `UpdateDetailSheetView`
/// below the latest version's primary release notes card.
// 用户决策：更新详情页将近期历史版本置于主卡片之外，通过带分割线的独立过渡区与降噪次级卡片呈现，与上方最新版本泾渭分明。
struct RecentReleasesDividerSection: View {
    let entries: [ReleaseHistoryEntry]
    var currentVersion: String? = nil
    let language: AppLanguage
    let l10n: (String, String?) -> String
    @Environment(\.colorScheme) private var colorScheme

    private func formattedDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.localeIdentifier)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private var historyCardFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.045) : Color.pixapCardBackground.opacity(0.76)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(minWidth: 16, maxWidth: .infinity)
                    .frame(height: 0.75)

                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2.weight(.semibold))
                    Text(l10n("update_recent_versions_header", "以下为近期的版本更新："))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(.secondary)
                .layoutPriority(1)

                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(minWidth: 16, maxWidth: .infinity)
                    .frame(height: 0.75)
            }
            .padding(.top, 6)
            .padding(.bottom, 2)

            ForEach(entries) { entry in
                let isInstalledCurrent = currentVersion.map { entry.version == $0 } ?? false
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(entry.tagName)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(isInstalledCurrent ? Color.primary.opacity(0.88) : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.primary.opacity(isInstalledCurrent ? 0.11 : 0.07), in: Capsule())

                        if isInstalledCurrent {
                            Text(l10n("changelog_current_version_badge", "当前版本"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .overlay(
                                    Capsule()
                                        .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
                                )
                        }

                        Spacer(minLength: 8)

                        if let dateText = formattedDate(entry.publishedAt) {
                            Text(dateText)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    let bodyText = entry.resolvedReleaseNotes(for: language)
                    if !bodyText.isEmpty {
                        Divider()
                            .opacity(0.45)
                        SimpleMarkdownView(markdown: bodyText, emphasis: .muted)
                    }
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(historyCardFill, in: cardShape)
                .overlay(
                    cardShape.strokeBorder(
                        Color.primary.opacity(isInstalledCurrent ? 0.14 : 0.06),
                        lineWidth: 0.75
                    )
                )
            }
        }
    }
}

/// Dedicated sheet opened from About → "更新日志" showing the recent 5 versions' localized release notes.
struct ReleaseChangelogSheetView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject var updateManager: UpdateManager
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var language: AppLanguage {
        model.settings.language
    }

    private var entries: [ReleaseHistoryEntry] {
        updateManager.activeChangelogEntries
    }

    private func formattedDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.localeIdentifier)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    var body: some View {
        let _ = model.settingsRevision
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        NavigationStack {
            Group {
                if entries.isEmpty && updateManager.isLoadingRecentReleases {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(model.l10n("changelog_loading", fallback: "加载中…"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entries.isEmpty && updateManager.recentReleasesLoadFailed {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(model.l10n("changelog_load_failed", fallback: "无法加载更新日志"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button {
                            model.triggerHaptic()
                            updateManager.loadRecentReleasesIfNeeded(force: true)
                        } label: {
                            Text(model.l10n("retry", fallback: "重试"))
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(24)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                let isCurrent = entry.version == updateManager.currentVersion
                                let isHighlighted = isCurrent || (index == 0 && !entries.contains { $0.version == updateManager.currentVersion })
                                let fill: Color = isHighlighted
                                    ? Color.pixapCardBackground
                                    : (colorScheme == .dark ? Color.white.opacity(0.045) : Color.pixapCardBackground.opacity(0.76))
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(alignment: .center, spacing: 8) {
                                        Text(entry.tagName)
                                            .font(.subheadline.weight(.bold).monospacedDigit())
                                            .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 3)
                                            .background(
                                                isHighlighted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07),
                                                in: Capsule()
                                            )

                                        if isCurrent {
                                            Text(model.l10n("changelog_current_version_badge", fallback: "当前版本"))
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(Color.accentColor)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .overlay(
                                                    Capsule()
                                                        .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 0.75)
                                                )
                                        }

                                        Spacer(minLength: 8)

                                        if let dateText = formattedDate(entry.publishedAt) {
                                            Text(dateText)
                                                .font(.caption)
                                                .foregroundStyle(isHighlighted ? .secondary : .tertiary)
                                        }
                                    }

                                    let bodyText = entry.resolvedReleaseNotes(for: language)
                                    if !bodyText.isEmpty {
                                        Divider()
                                            .opacity(0.45)
                                        SimpleMarkdownView(
                                            markdown: bodyText,
                                            emphasis: isHighlighted ? .primary : .muted
                                        )
                                    } else if updateManager.isLoadingRecentReleases {
                                        Divider()
                                            .opacity(0.45)
                                        HStack(spacing: 8) {
                                            ProgressView()
                                                .controlSize(.small)
                                            Text(model.l10n("changelog_loading", fallback: "加载中…"))
                                                .font(.footnote)
                                                .foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Divider()
                                            .opacity(0.45)
                                        Text(
                                            String(
                                                format: model.l10n(
                                                    "update_available_message_format",
                                                    fallback: "PixAP %@ 已发布，可前往 GitHub 下载最新安装包。"
                                                ),
                                                entry.tagName
                                            )
                                        )
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(16)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(fill, in: cardShape)
                                .overlay(
                                    cardShape.strokeBorder(
                                        isHighlighted ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.06),
                                        lineWidth: isHighlighted ? 1 : 0.75
                                    )
                                )
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(model.l10n("about_release_notes", fallback: "更新日志"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("close", fallback: "关闭")) {
                        onClose()
                    }
                }
            }
            .task {
                let needsNotesRefresh = entries.first.map { !$0.hasUsableReleaseNotes } ?? false
                updateManager.loadRecentReleasesIfNeeded(force: needsNotesRefresh)
            }
        }
        .accessibilityIdentifier("settings-about-changelog-sheet")
    }
}
