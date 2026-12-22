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
    @State private var showManualOAuthSheet = false
    @State private var isHoveringAccountCard = false
    @State private var isHoveringSettingsButton = false
    @State private var tokenInput = ""
    @State private var downloadJobs: [DownloadJobSnapshot] = []
    @State private var toolbarShareTrigger = 0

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
            MacTokenLoginSheet(tokenInput: $tokenInput) {
                showTokenLoginSheet = false
            }
            .environmentObject(appState)
        }
        .sheet(isPresented: $showManualOAuthSheet) {
            MacManualOAuthSheet {
                showManualOAuthSheet = false
            }
            .environmentObject(appState)
        }
        .onChange(of: appState.tokenLoginRequestRevision) { _, _ in
            tokenInput = ""
            showTokenLoginSheet = true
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
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .simultaneousGesture(
                                    TapGesture().onEnded {
                                        if appState.selectedSection == section && !appState.navigationPath.isEmpty {
                                            appState.navigationPath = NavigationPath()
                                        }
                                    }
                                )
                                .tag(section)
                        }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider().opacity(0.35)

            HStack(spacing: 8) {
                sidebarAccountCard
                sidebarSettingsButton
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var sidebarSettingsButton: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isHoveringSettingsButton ? Color.primary : Color.secondary)
                .frame(width: 38, height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            isHoveringSettingsButton
                                ? Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08)
                                : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            Color.primary.opacity(isHoveringSettingsButton ? 0.16 : 0.08),
                            lineWidth: 0.75
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringSettingsButton = $0 }
        .help(appState.l10n("setting", fallback: "设置"))
    }

    private var sidebarAccountCard: some View {
        Button {
            showAccountPopover = true
        } label: {
            HStack(spacing: 10) {
                MacAccountAvatarCircle(
                    cachedImage: appState.accountAvatarImage,
                    urlString: appState.activeAccount?.userImage ?? "",
                    size: 32
                )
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
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isHoveringAccountCard || showAccountPopover
                            ? Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.08)
                            : Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.035)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        Color.primary.opacity(isHoveringAccountCard || showAccountPopover ? 0.16 : 0.08),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHoveringAccountCard = $0 }
        .help(appState.l10n("mac_switch_account_tooltip", fallback: "切换账号"))
        .popover(isPresented: $showAccountPopover, arrowEdge: .trailing) {
            MacAccountPopoverView(
                activeTitle: activeAccountTitle,
                activeSubtitle: activeAccountSubtitle,
                onDismiss: { showAccountPopover = false },
                onOpenTokenSheet: {
                    tokenInput = ""
                    showTokenLoginSheet = true
                },
                onOpenManualOAuthSheet: {
                    showManualOAuthSheet = true
                }
            )
            .environmentObject(appState)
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

    // MARK: - Unified Native Toolbar

    private var isRefreshablePage: Bool {
        appState.navigationPath.isEmpty
            && [.home, .ranking, .feed, .bookmarks, .following].contains(appState.selectedSection)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            sectionSubTabPicker
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                showDownloadsPopover.toggle()
            } label: {
                Image(systemName: "arrow.down.circle")
            }
            .help(appState.l10n("me_tile_downloads", fallback: "下载"))
            .popover(isPresented: $showDownloadsPopover, arrowEdge: .bottom) {
                downloadsPopoverContent
            }

            if let sharePayload = appState.activeToolbarSharePayload {
                Button {
                    toolbarShareTrigger &+= 1
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .help(appState.l10n("share", fallback: "分享"))
                .background(
                    MacToolbarShareAnchorView(
                        payload: sharePayload,
                        triggerToken: toolbarShareTrigger,
                        onFallbackCopy: {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(sharePayload.url.absoluteString, forType: .string)
                            appState.showToast(appState.l10n("copied", fallback: "已复制链接"))
                        }
                    )
                )
            }

            if appState.activeToolbarSupportsInspector {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        appState.inspectorVisible.toggle()
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .foregroundStyle(appState.inspectorVisible ? Color.accentColor : Color.primary)
                }
                .help(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器"))
            }

            if isRefreshablePage {
                Button {
                    appState.requestRefresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(appState.l10n("refresh", fallback: "刷新"))
            }
        }
    }

    @ViewBuilder
    private var sectionSubTabPicker: some View {
        if !appState.navigationPath.isEmpty {
            EmptyView()
        } else {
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

            Button {
                showDownloadsPopover = false
                appState.selectedSection = .downloads
            } label: {
                Text(viewAllDownloadsLabel)
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
    }

    private var viewAllDownloadsLabel: String {
        let fallback: String
        switch lang {
        case .enUS: fallback = "View All Downloads"
        case .zhCN: fallback = "查看全部下载"
        case .zhTW: fallback = "檢視全部下載"
        case .ja: fallback = "すべてのダウンロードを表示"
        case .ko: fallback = "모든 다운로드 보기"
        }
        return appState.l10n("mac_view_all_downloads", fallback: fallback)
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
                            MacNovelDetailView(novelId: id, initialTitle: title, isStandaloneWindow: false)
                        case let .novelReader(id, title):
                            MacNovelReaderView(novelId: id, initialTitle: title, isStandaloneWindow: false)
                        case .following:
                            MacFollowingView()
                        case let .userFollowing(userId, name):
                            MacFollowingView(targetUserId: userId, targetUserName: name)
                        case let .mangaSeries(id, title):
                            MacSeriesDetailView(kind: .manga, seriesId: id, initialTitle: title)
                        case let .novelSeries(id, title):
                            MacSeriesDetailView(kind: .novel, seriesId: id, initialTitle: title)
                        case let .spotlight(articleId, title):
                            MacSpotlightArticleView(articleId: articleId, initialTitle: title)
                        case .spotlightList:
                            MacSpotlightListView()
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
        case .bookmarks:
            MacBookmarksView()
        case .following:
            MacFollowingView()
        case .history:
            MacHistoryView()
        case .downloads:
            MacDownloadsView()
        case .stats:
            MacStatsDashboardView()
        case .reverseSearch:
            MacReverseImageSearchView()
        }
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

private struct MacToolbarShareAnchorView: NSViewRepresentable {
    let payload: MacToolbarSharePayload
    let triggerToken: Int
    let onFallbackCopy: () -> Void

    final class Coordinator {
        var lastHandledToken: Int = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.lastHandledToken = triggerToken
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard triggerToken != context.coordinator.lastHandledToken else { return }
        context.coordinator.lastHandledToken = triggerToken
        let items: [Any] = payload.title.isEmpty ? [payload.url] : [payload.title, payload.url]
        let fallback = onFallbackCopy
        DispatchQueue.main.async {
            guard nsView.window != nil else {
                fallback()
                return
            }
            let picker = NSSharingServicePicker(items: items)
            let edge: NSRectEdge = nsView.isFlipped ? .maxY : .minY
            picker.show(relativeTo: nsView.bounds, of: nsView, preferredEdge: edge)
        }
    }
}
