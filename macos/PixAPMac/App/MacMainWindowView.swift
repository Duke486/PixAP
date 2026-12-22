import AppKit
import PixAPCore
import SwiftUI

/// Primary macOS 26 window featuring native `NavigationSplitView`, unified Liquid Glass toolbar,
/// concise sidebar navigation, account popover, downloads popover, and OLED `#000000` dark canvas.
struct MacMainWindowView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showAccountPopover = false
    @State private var showDownloadsPopover = false
    @State private var showTokenLoginSheet = false
    @State private var tokenInput = ""
    @State private var downloadJobs: [DownloadJobSnapshot] = []
    @FocusState private var isSearchFieldFocused: Bool

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立的 AMOLED 开关。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebarView
                    .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            } detail: {
                detailWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(canvasBackground)
            }
            .navigationTitle(appState.selectedSection.title(language: lang))
            .toolbar { toolbarContent }

            if let toast = appState.toast {
                toastBanner(toast)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }

            if appState.appLockManager.isAppLocked {
                appLockOverlay
                    .transition(.opacity)
                    .zIndex(50)
            }
        }
        .sheet(isPresented: $appState.isPresentingOOBE) {
            MacOOBEView(dryRun: appState.isOOBEDryRun).environmentObject(appState)
        }
        .sheet(isPresented: $showTokenLoginSheet) {
            tokenLoginSheet
        }
        .onChange(of: appState.searchFocusRevision) { _, _ in
            isSearchFieldFocused = true
        }
        .onChange(of: appState.pendingArtworkRequest) { _, request in
            guard let request else { return }
            openWindow(id: "artwork-window", value: request)
            appState.pendingArtworkRequest = nil
        }
        .onChange(of: appState.pendingNovelRequest) { _, request in
            guard let request else { return }
            openWindow(id: "novel-window", value: request)
            appState.pendingNovelRequest = nil
        }
        .task(id: showDownloadsPopover) {
            if showDownloadsPopover {
                await refreshDownloadJobs()
            }
        }
        .environment(\.locale, Locale(identifier: lang.localeIdentifier))
    }

    // MARK: - Sidebar

    private var sidebarView: some View {
        VStack(spacing: 0) {
            List(selection: $appState.selectedSection) {
                ForEach(MacSidebarGroup.allCases) { group in
                    Section(group.title(language: lang)) {
                        ForEach(MacSidebarSection.sections(in: group)) { section in
                            Label(section.title(language: lang), systemImage: section.systemImage)
                                .tag(section)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider().opacity(0.35)

            sidebarAccountCard
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
    }

    private var sidebarAccountCard: some View {
        Button {
            showAccountPopover = true
        } label: {
            HStack(spacing: 10) {
                accountAvatarView(size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(activeAccountTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(activeAccountSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showAccountPopover, arrowEdge: .trailing) {
            accountPopoverContent
        }
    }

    private var activeAccountTitle: String {
        if let account = appState.activeAccount, !account.name.isEmpty {
            return account.name
        }
        return appState.l10n("quick_view_login_button", fallback: "登录 Pixiv")
    }

    private var activeAccountSubtitle: String {
        if appState.isDemoMode {
            return appState.l10n("demo_mode_title", fallback: "演示模式")
        }
        if let account = appState.activeAccount {
            return account.account.isEmpty ? "ID \(account.userId)" : "@\(account.account)"
        }
        return appState.l10n("mac_account_guest", fallback: "未登录")
    }

    @ViewBuilder
    private func accountAvatarView(size: CGFloat) -> some View {
        if let image = appState.accountAvatarImage {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.16))
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: size, height: size)
        }
    }

    private var accountPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                accountAvatarView(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeAccountTitle).font(.headline)
                    Text(activeAccountSubtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if appState.isDemoMode {
                    Text(appState.l10n("demo_mode_title", fallback: "演示模式"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.16), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }

            if !appState.allAccounts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(appState.allAccounts, id: \.userId) { account in
                        let isCurrent = account.userId == appState.activeAccount?.userId
                        Button {
                            appState.switchAccount(to: account)
                            showAccountPopover = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(account.name.isEmpty ? account.account : account.name)
                                        .font(.subheadline.weight(.medium))
                                    Text("@\(account.account)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isCurrent {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            VStack(spacing: 8) {
                Button {
                    showAccountPopover = false
                    appState.startOAuthLogin()
                } label: {
                    HStack {
                        if appState.isLoggingIn {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "person.badge.plus")
                        }
                        Text(appState.activeAccount == nil
                             ? appState.l10n("quick_view_login_button", fallback: "登录 Pixiv")
                             : appState.l10n("mac_add_account", fallback: "添加账号"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(appState.isLoggingIn || appState.isDemoMode)

                Button {
                    showAccountPopover = false
                    tokenInput = ""
                    showTokenLoginSheet = true
                } label: {
                    Label(appState.l10n("login_with_refresh_token", fallback: "使用 Refresh Token 登录"), systemImage: "key")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(appState.isLoggingIn || appState.isDemoMode)

                if appState.activeAccount != nil && !appState.isDemoMode {
                    Button(role: .destructive) {
                        showAccountPopover = false
                        appState.signOutActiveAccount()
                    } label: {
                        Text(appState.l10n("logout", fallback: "退出当前账号"))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(width: 280)
    }

    // MARK: - Unified Native Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            sectionSubTabPicker
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if appState.selectedSection != .search {
                toolbarSearchField
            }

            Button {
                showDownloadsPopover.toggle()
            } label: {
                Image(systemName: "arrow.down.circle")
            }
            .help(appState.l10n("me_tile_downloads", fallback: "下载"))
            .popover(isPresented: $showDownloadsPopover, arrowEdge: .bottom) {
                downloadsPopoverContent
            }

            Button {
                appState.requestRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(appState.l10n("refresh", fallback: "刷新"))

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .help(appState.l10n("setting", fallback: "设置"))
        }
    }

    @ViewBuilder
    private var sectionSubTabPicker: some View {
        switch appState.selectedSection {
        case .home:
            Picker("", selection: $appState.homeTab) {
                ForEach(MacHomeTab.allCases) { tab in
                    Text(tab.title(language: lang)).tag(tab)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 320)
        case .ranking:
            Picker("", selection: $appState.rankingTab) {
                ForEach(MacRankingTab.allCases) { tab in
                    Text(tab.title(language: lang)).tag(tab)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 260)
        case .feed:
            Picker("", selection: $appState.feedTab) {
                ForEach(MacFeedTab.allCases) { tab in
                    Text(tab.title(language: lang)).tag(tab)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
        case .bookmarks:
            Picker("", selection: $appState.bookmarksTab) {
                ForEach(MacBookmarksTab.allCases) { tab in
                    Text(tab.title(language: lang)).tag(tab)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 280)
        default:
            EmptyView()
        }
    }

    private var toolbarSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(appState.l10n("search", fallback: "搜索"), text: $appState.searchQuery)
                .textFieldStyle(.plain)
                .focused($isSearchFieldFocused)
                .onSubmit { appState.submitSearch() }
            if !appState.searchQuery.isEmpty {
                Button { appState.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(width: 210)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
    }

    // MARK: - Downloads Popover

    private var downloadsPopoverContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(appState.l10n("me_tile_downloads", fallback: "下载")).font(.headline)
                Spacer()
                Button { appState.revealDownloadFolder() } label: {
                    Label(appState.selectedFolderDisplayName, systemImage: "folder").font(.caption)
                }
                .buttonStyle(.borderless)
            }

            Divider()

            if downloadJobs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle").font(.title2).foregroundStyle(.secondary)
                    Text(appState.l10n("mac_downloads_empty", fallback: "暂无下载任务"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(downloadJobs.prefix(20)) { job in
                            HStack(spacing: 10) {
                                Image(systemName: downloadStatusSymbol(job.status))
                                    .foregroundStyle(downloadStatusColor(job.status))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(job.title.isEmpty ? job.fileName : job.title)
                                        .font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(job.userName)
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if let progress = job.progress, job.status == DownloadTaskStatus.running.rawValue {
                                    ProgressView(value: progress).frame(width: 56)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .frame(maxHeight: 240)
            }

            Divider()

            HStack {
                Button(appState.l10n("mac_retry_failed", fallback: "重试失败")) {
                    Task {
                        await appState.runtime.downloads.retryAllFailed()
                        await refreshDownloadJobs()
                    }
                }
                .buttonStyle(.borderless)
                .disabled(!downloadJobs.contains { $0.status == DownloadTaskStatus.failed.rawValue })

                Spacer()

                Button(appState.l10n("mac_clear_completed", fallback: "清空已完成")) {
                    Task {
                        await appState.runtime.downloads.clear(onlyCompleted: true)
                        await refreshDownloadJobs()
                    }
                }
                .buttonStyle(.borderless)
                .disabled(!downloadJobs.contains { $0.status == DownloadTaskStatus.completed.rawValue })
            }
            .font(.caption)
        }
        .padding(14)
        .frame(width: 320)
    }

    // MARK: - Detail Workspace

    @ViewBuilder
    private var detailWorkspace: some View {
        if appState.appLockManager.requiresHistoryStatsUnlock(
            for: appState.selectedSection,
            settings: appState.runtime.settings
        ) {
            historyStatsLockGate
        } else {
            NavigationStack(path: $appState.navigationPath) {
                activeSectionRootView
                    .navigationDestination(for: MacNavigationDestination.self) { destination in
                        switch destination {
                        case let .artist(userId, name):
                            MacUserProfileView(userId: userId, initialName: name)
                        case let .illust(id, title, initialPageIndex):
                            MacArtworkWorkspaceView(
                                illustId: id,
                                initialTitle: title,
                                initialPageIndex: initialPageIndex,
                                isStandaloneWindow: false
                            )
                        case let .novel(id, title):
                            MacNovelDestinationPlaceholderView(novelId: id, title: title)
                        case let .mangaSeries(id, title):
                            MacGenericDestinationPlaceholderView(
                                icon: "books.vertical",
                                title: title ?? "Manga Series #\(id)",
                                subtitle: "ID \(id)"
                            )
                        case let .novelSeries(id, title):
                            MacGenericDestinationPlaceholderView(
                                icon: "book.closed",
                                title: title ?? "Novel Series #\(id)",
                                subtitle: "ID \(id)"
                            )
                        case let .spotlight(articleId, title):
                            MacGenericDestinationPlaceholderView(
                                icon: "sparkles.rectangle.stack",
                                title: title ?? "Pixivision #\(articleId)",
                                subtitle: "Article \(articleId)"
                            )
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private var activeSectionRootView: some View {
        switch appState.selectedSection {
        case .home:
            MacHomeView()
        case .ranking:
            MacRankingView()
        case .feed:
            MacFeedView()
        case .search:
            MacSearchView()
        default:
            sectionPlaceholderWorkspace
        }
    }

    private var sectionPlaceholderWorkspace: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10))
                    .frame(width: 68, height: 68)
                Image(systemName: appState.selectedSection.systemImage)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(spacing: 6) {
                Text(appState.selectedSection.title(language: lang)).font(.title2.weight(.bold))
                Text(currentWorkspaceSummary).font(.subheadline).foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                statusPill(
                    icon: appState.isDemoMode ? "sparkles" : "person.crop.circle",
                    text: appState.isDemoMode ? appState.l10n("demo_mode_title", fallback: "演示模式") : activeAccountTitle
                )
                statusPill(icon: "folder", text: appState.selectedFolderDisplayName)
                statusPill(
                    icon: appState.runtime.settings.networkMode == .standard ? "network" : "lock.shield",
                    text: appState.runtime.settings.networkMode == .standard
                        ? appState.l10n("oobe_network_standard_title", fallback: "普通模式")
                        : appState.l10n("oobe_network_ech_title", fallback: "兼容模式")
                )
            }

            if appState.activeAccount == nil && !appState.isDemoMode {
                Button { appState.startOAuthLogin() } label: {
                    Label(appState.l10n("quick_view_login_button", fallback: "登录 Pixiv"), systemImage: "person.crop.circle.badge.plus")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var currentWorkspaceSummary: String {
        switch appState.selectedSection {
        case .home: return appState.homeTab.title(language: lang)
        case .ranking: return appState.rankingTab.title(language: lang)
        case .feed: return appState.feedTab.title(language: lang)
        case .bookmarks: return appState.bookmarksTab.title(language: lang)
        case .search: return appState.searchQuery.isEmpty ? appState.l10n("search", fallback: "搜索") : appState.searchQuery
        default: return appState.selectedSection.title(language: lang)
        }
    }

    private func statusPill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.caption).foregroundStyle(.secondary)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05), in: Capsule())
    }

    // MARK: - Lock Overlays & Toast

    // 用户决策：开启「历史与统计锁」时走无背景卡片屏锁验证且离开/退后台立即重锁。
    private var historyStatsLockGate: some View {
        lockPromptView(
            symbol: "lock.shield",
            title: appState.l10n("history_stats_lock_title", fallback: "历史与统计锁"),
            action: { appState.appLockManager.unlockHistoryStats(language: lang) }
        )
    }

    private var appLockOverlay: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            lockPromptView(
                symbol: "lock.fill",
                title: appState.l10n("app_lock_title", fallback: "应用锁"),
                action: { appState.appLockManager.unlockApp(language: lang) }
            )
        }
    }

    private func lockPromptView(symbol: String, title: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(title).font(.title3.weight(.semibold))
            if let error = appState.appLockManager.lastAuthError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
            Button(action: action) {
                Label(appState.l10n("unlock", fallback: "解锁"), systemImage: "touchid")
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(appState.appLockManager.isAuthenticating)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground)
    }

    private func toastBanner(_ item: MacToastItem) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? .red : Color.accentColor)
            Text(item.message).font(.subheadline.weight(.medium)).lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private var tokenLoginSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(appState.l10n("login_token_sheet_title", fallback: "Token 登录")).font(.headline)
            SecureField(appState.l10n("login_token_placeholder", fallback: "粘贴 Refresh Token"), text: $tokenInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(appState.l10n("cancel", fallback: "取消")) { showTokenLoginSheet = false }
                    .buttonStyle(.bordered)
                Button(appState.l10n("login", fallback: "登录")) {
                    let token = tokenInput
                    Task {
                        if await appState.loginWithRefreshToken(token) {
                            showTokenLoginSheet = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isLoggingIn)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    // MARK: - Download Helpers

    private func refreshDownloadJobs() async {
        downloadJobs = await appState.runtime.downloads.jobs()
    }

    private func downloadStatusSymbol(_ status: Int) -> String {
        switch DownloadTaskStatus(rawValue: status) {
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        case .running: return "arrow.down.circle.fill"
        default: return "clock.fill"
        }
    }

    private func downloadStatusColor(_ status: Int) -> Color {
        switch DownloadTaskStatus(rawValue: status) {
        case .completed: return .green
        case .failed: return .red
        case .running: return .accentColor
        default: return .secondary
        }
    }
}
