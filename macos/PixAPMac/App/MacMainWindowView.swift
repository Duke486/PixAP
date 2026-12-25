import AppKit
import PixAPCore
import SwiftUI

/// Primary macOS 26 window featuring native `NavigationSplitView`, unified Liquid Glass toolbar,
/// concise sidebar navigation, account popover, downloads popover, and OLED `#000000` dark canvas.
struct MacMainWindowView: View {
    @EnvironmentObject private var appState: MacAppState
    @ObservedObject private var updateManager = MacUpdateManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var showAccountPopover = false
    @State private var showDownloadsPopover = false
    @State private var showTokenLoginSheet = false
    @State private var showManualOAuthSheet = false
    @State private var isHoveringAccountCard = false
    @State private var isHoveringSettingsButton = false
    @State private var hoveredSidebarSection: MacSidebarSection?
    @State private var hoveredPinnedListId: UUID?
    @State private var mountedSections: Set<MacSidebarSection> = [.home]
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
            .navigationTitle(activeWindowTitle)
            .toolbar { toolbarContent }
            #if DEBUG
            .toolbar(removing: ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil ? .sidebarToggle : nil)
            #endif

            if let toast = appState.toast {
                MacToastBannerView(item: toast)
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
        .sheet(item: $appState.modalSubscriptionEditorTarget) { target in
            MacModalSubscriptionEditorSheet(listId: target.id, pendingNewList: target.pendingNewList)
                .environmentObject(appState)
        }
        .sheet(item: $updateManager.detailSheetInfo) { info in
            MacUpdateDetailsSheet(
                info: info,
                language: lang,
                currentVersion: updateManager.currentVersion,
                onIgnore: {
                    updateManager.ignoreVersion(info.version)
                }
            )
        }
        .onAppear {
            mountedSections.insert(appState.selectedSection)
            updateManager.scheduleLaunchCheckIfNeeded()
            #if DEBUG
            runDebugDemoSnapshotSequenceIfRequested()
            #endif
        }
        .onChange(of: appState.selectedSection) { _, next in
            mountedSections.insert(next)
        }
        .onChange(of: appState.sessionIdentity) { _, _ in
            mountedSections = [appState.selectedSection]
        }
        .onChange(of: appState.tokenLoginRequestRevision) { _, _ in
            tokenInput = ""
            showTokenLoginSheet = true
        }
        .onChange(of: appState.pendingArtworkRequest) { _, _ in
            guard let request = appState.consumePendingArtworkRequest() else { return }
            openWindow(id: "artwork-window", value: request)
        }
        .onChange(of: appState.pendingNovelRequest) { _, _ in
            guard let request = appState.consumePendingNovelRequest() else { return }
            openWindow(id: "novel-window", value: request)
        }
        .task(id: showDownloadsPopover) {
            guard showDownloadsPopover else { return }
            await refreshDownloadJobs()
            while !Task.isCancelled && showDownloadsPopover {
                let hasActive = downloadJobs.contains {
                    $0.status == DownloadTaskStatus.running.rawValue || $0.status == DownloadTaskStatus.queued.rawValue
                }
                guard hasActive else { break }
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled && showDownloadsPopover else { break }
                await refreshDownloadJobs()
            }
        }
        .environment(\.locale, Locale(identifier: lang.localeIdentifier))
    }

    // MARK: - Sidebar

    private var activeWindowTitle: String {
        if let pinnedId = appState.selectedPinnedSubscriptionId,
           let pinned = appState.pinnedSubscriptionLists().first(where: { $0.id == pinnedId }) {
            return pinned.name
        }
        return appState.selectedSection.title(language: lang)
    }

    private var sidebarNavItemsStack: some View {
        let subscriptionsEnabled = appState.runtime.settings.subscriptionListsEnabled
        let pinnedLists = appState.pinnedSubscriptionLists()
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(MacSidebarGroup.allCases) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title(language: lang))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 3)

                    ForEach(MacSidebarSection.sections(in: group, subscriptionsEnabled: subscriptionsEnabled)) { section in
                        sidebarNavRow(section)
                    }
                }

                if group == .library && subscriptionsEnabled && !pinnedLists.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.l10n("subscription_pinned_sidebar_header", fallback: "固定订阅"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 3)

                        ForEach(pinnedLists) { list in
                            sidebarPinnedSubscriptionRow(list)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var sidebarView: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        return VStack(spacing: 0) {
            if isSnapshotRun {
                sidebarNavItemsStack
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    sidebarNavItemsStack
                }
            }

            if let updateInfo = updateManager.visibleBannerInfo {
                sidebarUpdateBannerCard(updateInfo)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            sidebarSettingsRow
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            Divider().opacity(0.35)

            sidebarAccountCard
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
    }

    private func sidebarNavRow(_ section: MacSidebarSection) -> some View {
        let isSelected = appState.selectedPinnedSubscriptionId == nil && appState.selectedSection == section
        let isHovered = hoveredSidebarSection == section
        return Button {
            appState.selectOrResetSection(section)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22, alignment: .center)
                Text(section.title(language: lang))
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor
                            : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredSidebarSection = section
            } else if hoveredSidebarSection == section {
                hoveredSidebarSection = nil
            }
        }
    }

    private func sidebarPinnedSubscriptionRow(_ list: SubscriptionList) -> some View {
        let isSelected = appState.selectedPinnedSubscriptionId == list.id
        let isHovered = hoveredPinnedListId == list.id
        return Button {
            appState.selectPinnedSubscription(list.id)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: list.mode == .novel ? "text.book.closed" : "pin")
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 22, alignment: .center)
                Text(list.name)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor
                            : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredPinnedListId = list.id
            } else if hoveredPinnedListId == list.id {
                hoveredPinnedListId = nil
            }
        }
        .contextMenu {
            Button {
                appState.selectPinnedSubscription(list.id, allowRefresh: false)
                appState.pushDestination(.subscriptionEditor(listId: list.id))
            } label: {
                Label(appState.l10n("edit", fallback: "编辑"), systemImage: "slider.horizontal.3")
            }
            Button {
                let rt = appState.runtime
                do {
                    _ = try rt.subscriptionListStore.setPinnedToMacSidebar(
                        false,
                        listId: list.id,
                        forAccountKey: rt.activeAccountKey
                    )
                    appState.showToast(appState.l10n("subscription_unpinned_toast", fallback: "已从侧边栏取消固定"))
                } catch {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            } label: {
                Label(appState.l10n("subscription_unpin_sidebar", fallback: "取消固定"), systemImage: "pin.slash")
            }
        }
    }

    private func sidebarUpdateBannerCard(_ info: ReleaseUpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(appState.l10n("update_available_title", fallback: "发现新版本"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(info.tagName)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 2)
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        updateManager.dismissBannerForSession()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
            }

            Button {
                updateManager.detailSheetInfo = info
            } label: {
                Text(appState.l10n("view_update_details", fallback: "查看更新"))
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.14 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 0.75)
        )
    }

    private var sidebarSettingsRow: some View {
        SettingsLink {
            HStack(spacing: 9) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22, alignment: .center)
                Text(appState.l10n("setting", fallback: "设置"))
                    .font(.system(size: 13.5, weight: .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isHoveringSettingsButton
                            ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
                            : Color.clear
                    )
            )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isHoveringAccountCard || showAccountPopover
                            ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
                            : Color.clear
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
            && (appState.selectedPinnedSubscriptionId != nil
                || [.home, .ranking, .feed, .bookmarks, .following].contains(appState.selectedSection))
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
        if !appState.navigationPath.isEmpty || appState.selectedPinnedSubscriptionId != nil {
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
                let feedTabs = MacFeedTab.visibleTabs(subscriptionsEnabled: appState.runtime.settings.subscriptionListsEnabled)
                Picker("", selection: $appState.feedTab) {
                    ForEach(feedTabs) { tab in
                        Text(tab.title(language: lang)).tag(tab)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: feedTabs.count > 3 ? 340 : 280)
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
        appState.l10n(
            "mac_view_all_downloads",
            fallback: lang.pick(
                en: "View All Downloads",
                zhCN: "查看全部下载",
                zhTW: "檢視全部下載",
                ja: "すべてのダウンロードを表示",
                ko: "모든 다운로드 보기"
            )
        )
    }

    // MARK: - Detail Workspace

    @ViewBuilder
    private var detailWorkspace: some View {
        if appState.selectedPinnedSubscriptionId == nil
            && appState.appLockManager.requiresHistoryStatsUnlock(
                for: appState.selectedSection,
                settings: appState.runtime.settings
            ) {
            historyStatsLockGate
        } else {
            NavigationStack(path: $appState.navigationPath) {
                activeSectionRootView
                    .navigationDestination(for: MacNavigationDestination.self) { destination in
                        MacNavigationDestinationView(destination: destination, isStandaloneWindow: false)
                    }
            }
        }
    }

    @ViewBuilder
    private var activeSectionRootView: some View {
        let isPinnedActive = appState.selectedPinnedSubscriptionId != nil
        ZStack {
            if mountedSections.contains(.home) {
                let show = !isPinnedActive && appState.selectedSection == .home
                MacHomeView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if mountedSections.contains(.ranking) {
                let show = !isPinnedActive && appState.selectedSection == .ranking
                MacRankingView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if mountedSections.contains(.feed) {
                let show = !isPinnedActive && appState.selectedSection == .feed
                MacFeedView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if mountedSections.contains(.search) {
                let show = !isPinnedActive && appState.selectedSection == .search
                MacSearchView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if mountedSections.contains(.bookmarks) {
                let show = !isPinnedActive && appState.selectedSection == .bookmarks
                MacBookmarksView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if mountedSections.contains(.following) {
                let show = !isPinnedActive && appState.selectedSection == .following
                MacFollowingView()
                    .opacity(show ? 1 : 0)
                    .allowsHitTesting(show)
                    .disabled(!show)
                    .accessibilityHidden(!show)
                    .zIndex(show ? 1 : 0)
            }
            if let pinnedId = appState.selectedPinnedSubscriptionId {
                MacSubscriptionSingleListFeedView(listId: pinnedId, isPreviewMode: false)
                    .id(pinnedId)
                    .zIndex(3)
            } else if appState.selectedSection == .subscriptions {
                MacSubscriptionListsManagerView().zIndex(2)
            } else if appState.selectedSection == .history {
                MacHistoryView().zIndex(2)
            } else if appState.selectedSection == .downloads {
                MacDownloadsView().zIndex(2)
            } else if appState.selectedSection == .stats {
                MacStatsDashboardView().zIndex(2)
            } else if appState.selectedSection == .reverseSearch {
                MacReverseImageSearchView().zIndex(2)
            }
        }
        .id(appState.sessionIdentity)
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

    #if DEBUG
    private func runDebugDemoSnapshotSequenceIfRequested() {
        guard appState.isDemoMode,
              let outDir = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"],
              !outDir.isEmpty else { return }
        struct Once { @MainActor static var started = false }
        guard !Once.started else { return }
        Once.started = true

        Task { @MainActor in
            let fm = FileManager.default
            let dirURL = URL(fileURLWithPath: outDir, isDirectory: true)
            try? fm.createDirectory(at: dirURL, withIntermediateDirectories: true)

            let rt = appState.runtime
            rt.settings.language = .zhCN
            rt.settings.themeMode = 1 // crisp light mode
            rt.settings.r18FilterRule = .mask
            rt.settings.browsingStatsEnabled = true
            rt.settings.browsingStatsHideR18 = true
            rt.settings.novelReadingMode = "paged_two_col"
            rt.settings.novelBilingualMode = true
            try? rt.browsingStatsStore.clearAll()
            rt.browsingStatsStore.seedDemoStatsIfNeeded()
            appState.isPresentingOOBE = false
            appState.settingsRevision &+= 1
            NSApp.appearance = NSAppearance(named: .aqua)

            func saveWindow(_ window: NSWindow?, name: String) {
                guard let window, let targetView = window.contentView?.superview ?? window.contentView else { return }
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
                targetView.layoutSubtreeIfNeeded()
                let bounds = targetView.bounds
                guard bounds.width > 10, bounds.height > 10,
                      let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
                targetView.cacheDisplay(in: bounds, to: rep)

                if let sheet = window.attachedSheet,
                   let sheetView = sheet.contentView?.superview ?? sheet.contentView {
                    sheetView.layoutSubtreeIfNeeded()
                    let sBounds = sheetView.bounds
                    if sBounds.width > 10, sBounds.height > 10,
                       let sheetRep = sheetView.bitmapImageRepForCachingDisplay(in: sBounds),
                       let parentCG = rep.cgImage {
                        sheetView.cacheDisplay(in: sBounds, to: sheetRep)
                        if let sheetCG = sheetRep.cgImage,
                           let compRep = NSBitmapImageRep(
                               bitmapDataPlanes: nil,
                               pixelsWide: parentCG.width,
                               pixelsHigh: parentCG.height,
                               bitsPerSample: 8,
                               samplesPerPixel: 4,
                               hasAlpha: true,
                               isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0,
                               bitsPerPixel: 0
                           ) {
                            let scale = CGFloat(parentCG.width) / bounds.width
                            let ctx = NSGraphicsContext(bitmapImageRep: compRep)!.cgContext
                            ctx.draw(parentCG, in: CGRect(x: 0, y: 0, width: parentCG.width, height: parentCG.height))
                            ctx.setFillColor(NSColor.black.withAlphaComponent(0.18).cgColor)
                            ctx.fill(CGRect(x: 0, y: 0, width: parentCG.width, height: parentCG.height))
                            let sw = CGFloat(sheetCG.width)
                            let sh = CGFloat(sheetCG.height)
                            let sx = (CGFloat(parentCG.width) - sw) * 0.5
                            let sy = (CGFloat(parentCG.height) - sh) * 0.5
                            let sRect = CGRect(x: sx, y: sy, width: sw, height: sh)
                            let cornerR = 16.0 * scale
                            let clipPath = CGPath(roundedRect: sRect, cornerWidth: cornerR, cornerHeight: cornerR, transform: nil)
                            ctx.saveGState()
                            ctx.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 36 * scale, color: NSColor.black.withAlphaComponent(0.32).cgColor)
                            ctx.setFillColor(NSColor.white.cgColor)
                            ctx.addPath(clipPath)
                            ctx.fillPath()
                            ctx.restoreGState()
                            ctx.saveGState()
                            ctx.addPath(clipPath)
                            ctx.clip()
                            ctx.draw(sheetCG, in: sRect)
                            ctx.restoreGState()
                            if let png = compRep.representation(using: .png, properties: [:]) {
                                try? png.write(to: dirURL.appendingPathComponent(name))
                                return
                            }
                        }
                    }
                }

                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: dirURL.appendingPathComponent(name))
                }
            }

            try? await Task.sleep(nanoseconds: 1_000_000_000)
            NSApp.activate(ignoringOtherApps: true)
            let mainWin = NSApp.windows.first { $0.isVisible && $0.frame.width >= 700 }
            mainWin?.setContentSize(NSSize(width: 1280, height: 860))
            mainWin?.center()
            mainWin?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 1_600_000_000)

            // 1. Home Illust (Light Mode, full unobstructed sidebar)
            columnVisibility = .all
            appState.navigationPath = NavigationPath()
            appState.selectedSection = .home
            appState.homeTab = .illust
            mainWin?.title = "首页"
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            saveWindow(mainWin, name: "mac-01-home.png")

            // 2. Live Translated Artwork Workspace (for v2-06: full-bleed art-01.jpg + translated Chinese title & caption!)
            let ts = TranslationSettingsStore.shared
            ts.isEnabled = true
            ts.appleNativeFallbackEnabled = true
            ts.updateAPIKey("")
            ts.circuitBrokenMessage = nil
            ts.translateComments = true
            ts.translateImages = true
            await ts.refreshAppleOfflineAvailability()
            _ = await rt.demo.illust(forArtworkFile: "art-01.jpg")
            columnVisibility = .detailOnly
            appState.inspectorVisible = true
            appState.navigationPath = NavigationPath()
            appState.selectedSection = .home
            appState.navigationPath.append(MacNavigationDestination.illust(id: 1, title: "青空のバルコニー", initialPageIndex: 0))
            mainWin?.title = "青空のバルコニー"
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            saveWindow(mainWin, name: "mac-06-live-translate.png")

            // 3. Artist Profile (Light Mode, sidebar expanded + userId 2 小鳥遊みお -> real ✓ 已关注 button + crisp 4-tab capsule)
            columnVisibility = .all
            appState.navigationPath = NavigationPath()
            appState.selectedSection = .following
            appState.navigationPath.append(MacNavigationDestination.artist(userId: 2, name: "小鳥遊みお"))
            mainWin?.title = "小鳥遊みお"
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            saveWindow(mainWin, name: "mac-07-profile.png")

            // 4. Settings -> General (Light Mode bare floating window for v2-09)
            let settingsHost = NSHostingController(
                rootView: MacSettingsView()
                    .environmentObject(appState)
                    .preferredColorScheme(.light)
                    .tint(appState.accentTintColor)
            )
            let settingsWin = NSWindow(contentViewController: settingsHost)
            settingsWin.styleMask = [.titled, .closable, .miniaturizable]
            settingsWin.title = "设置"
            settingsWin.appearance = NSAppearance(named: .aqua)
            settingsWin.setContentSize(NSSize(width: 820, height: 610))
            settingsWin.center()
            appState.debugDemoSettingsTab = MacSettingsTab.general.rawValue
            settingsWin.makeKeyAndOrderFront(nil)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            saveWindow(settingsWin, name: "mac-09-settings.png")
            settingsWin.close()

            // 5. Switch to OLED DARK MODE (#000000) for v2-03 Search & v2-11 Local Stats!
            rt.settings.themeMode = 2
            appState.settingsRevision &+= 1
            NSApp.appearance = NSAppearance(named: .darkAqua)
            mainWin?.appearance = NSAppearance(named: .darkAqua)

            // 5a. Dark Mode Search Page (sidebar expanded for native macOS identity + glowing trend tag grid)
            columnVisibility = .all
            appState.navigationPath = NavigationPath()
            appState.selectedSection = .search
            mainWin?.title = "搜索"
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            mainWin?.title = "搜索"
            saveWindow(mainWin, name: "mac-03-search-dark.png")

            // 5b. Dark Mode Local Stats Dashboard (sidebar expanded, re-seeded right before capture, glowing blue charts on OLED black!)
            try? rt.browsingStatsStore.clearAll()
            rt.browsingStatsStore.seedDemoStatsIfNeeded()
            columnVisibility = .all
            appState.navigationPath = NavigationPath()
            appState.selectedSection = .stats
            appState.settingsRevision &+= 1
            appState.refreshRevision &+= 1
            mainWin?.title = "统计"
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            mainWin?.title = "统计"
            saveWindow(mainWin, name: "mac-11-stats-dark.png")

            NSApp.terminate(nil)
        }
    }
    #endif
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
