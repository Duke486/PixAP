import AppKit
import Combine
import Foundation
import PixAPCore
import SwiftUI

struct MacModalSubscriptionEditorTarget: Identifiable, Equatable, Sendable {
    let id: UUID
    var pendingNewList: SubscriptionList? = nil
}

/// Central `@MainActor` application state for native macOS 26 PixAP.
/// Shared across the main window, secondary artwork/novel windows, and Settings scene.
@MainActor
final class MacAppState: ObservableObject {
    @Published private(set) var runtime: PixAPRuntime
    @Published var settingsRevision: Int = 0
    @Published var selectedSection: MacSidebarSection = .home {
        didSet {
            let wasPinned = (selectedPinnedSubscriptionId != nil)
            if wasPinned {
                selectedPinnedSubscriptionId = nil
            }
            if oldValue != selectedSection || wasPinned {
                navigationPath = NavigationPath()
                activeToolbarSharePayload = nil
                activeToolbarSupportsInspector = false
            }
            appLockManager.handleSectionChange(to: selectedSection)
        }
    }
    @Published var selectedPinnedSubscriptionId: UUID? = nil
    @Published var pinnedSubscriptionRefreshRevision: Int = 0
    @Published var subscriptionListsRevision: Int = 0
    @Published var modalSubscriptionEditorTarget: MacModalSubscriptionEditorTarget? = nil
    @Published var navigationPath = NavigationPath()
    @Published var sessionIdentity: UUID = UUID()
    @Published var sectionResetRevision: Int = 0
    @Published var pendingReverseSearchImageURL: URL?
    @Published var activeToolbarSharePayload: MacToolbarSharePayload?
    @Published var activeToolbarSupportsInspector: Bool = false
    @Published var homeTab: MacHomeTab = .illust
    @Published var rankingTab: MacRankingTab = .illust
    @Published var feedTab: MacFeedTab = .illustManga
    @Published var bookmarksTab: MacBookmarksTab = .illustManga
    @Published var searchQuery: String = ""
    @Published var searchTriggerRevision: Int = 0
    @Published var searchFocusRevision: Int = 0
    @Published var tokenLoginRequestRevision: Int = 0
    @Published var refreshRevision: Int = 0
    @Published var inspectorVisible: Bool = true
    @Published var isLoggingIn: Bool = false
    @Published var activeAccount: AccountRecord?
    @Published var allAccounts: [AccountRecord] = []
    @Published var accountAvatarImage: NSImage?
    @Published var isPresentingOOBE: Bool = false
    @Published var isOOBEDryRun: Bool = false
    @Published var toast: MacToastItem?
    @Published var selectedFolderDisplayName: String
    @Published var pendingArtworkRequest: MacArtworkWindowRequest?
    @Published var pendingNovelRequest: MacNovelWindowRequest?
    @Published var reopenMainWindowRevision: Int = 0
    #if DEBUG
    @Published var debugDemoSettingsTab: String?
    #endif

    let appLockManager: MacAppLockManager

    private let finderSaveManager: MacFinderSaveManager
    private let oauthService = MacOAuthLoginService()
    private var cancellables: Set<AnyCancellable> = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var toastDismissTask: Task<Void, Never>?
    private var avatarLoadTask: Task<Void, Never>?
    private var lastPushedDestination: MacNavigationDestination?
    private var lastPushUptime: TimeInterval = 0
    private var lastPushPathCount: Int = 0
    private var lastKnownSubscriptionsEnabled: Bool = true

    init(
        runtime: PixAPRuntime = .shared,
        finderSaveManager: MacFinderSaveManager? = nil
    ) {
        let resolvedFinderSaveManager = finderSaveManager ?? .shared
        self.runtime = runtime
        self.finderSaveManager = resolvedFinderSaveManager
        self.selectedFolderDisplayName = resolvedFinderSaveManager.selectedFolderDisplayName
        self.appLockManager = MacAppLockManager(settingsProvider: { PixAPRuntime.shared.settings })
        self.lastKnownSubscriptionsEnabled = runtime.settings.subscriptionListsEnabled

        runtime.bootstrapBackground()
        configureDownloadSaveHandler(for: runtime)
        configureTranslationNotices()
        bindFinderFolderUpdates()
        observeCoreNotifications()
        applyInitialWelcomeSection()

        appLockManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        Task { [weak self] in
            await self?.reloadAccounts()
        }

        if !runtime.settings.isDemoMode && !runtime.settings.pendingOOBESteps.isEmpty {
            isOOBEDryRun = false
            isPresentingOOBE = true
        }
    }

    deinit {
        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），深色模式默认 OLED 纯黑（#000000）。
    var preferredColorScheme: ColorScheme? {
        switch runtime.settings.themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    var accentTintColor: Color? {
        _ = settingsRevision
        let argb = runtime.settings.effectiveSeedColorARGB
        guard argb != AppSettingsStore.defaultSeedColorARGB else { return nil }
        return Color(pixapARGB: argb)
    }

    var isDemoMode: Bool {
        runtime.settings.isDemoMode
    }

    var language: AppLanguage {
        runtime.settings.language
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: runtime.settings.language, fallback: fallback)
    }

    // MARK: - User Actions

    func showToast(_ message: String, isError: Bool = false) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        toastDismissTask?.cancel()
        let item = MacToastItem(message: trimmed, isError: isError)
        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
            toast = item
        }
        toastDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast?.id == item.id {
                withAnimation(.easeOut(duration: 0.22)) {
                    self?.toast = nil
                }
            }
        }
    }

    func chooseDownloadFolder() {
        if finderSaveManager.chooseDownloadFolder() != nil {
            selectedFolderDisplayName = finderSaveManager.selectedFolderDisplayName
            showToast(
                l10n("mac_download_folder_updated", fallback: "已更新下载目录：") + selectedFolderDisplayName
            )
        }
    }

    func revealDownloadFolder() {
        finderSaveManager.revealDownloadFolder()
    }

    func toggleDemoMode(_ enabled: Bool) {
        guard enabled != runtime.settings.isDemoMode else { return }
        AppSettingsStore.setDemoModeEnabled(enabled)
        let nextRuntime = PixAPRuntime.resetShared(demoMode: enabled)
        runtime = nextRuntime
        configureDownloadSaveHandler(for: nextRuntime)
        appLockManager.syncWithSettings(nextRuntime.settings)
        resetAfterAccountMutation()
        reconcileSubscriptionNavigationState()
        settingsRevision &+= 1
        refreshRevision &+= 1
        Task { [weak self] in
            await self?.reloadAccounts()
        }
        let message = enabled
            ? l10n("demo_mode_enabled_toast", fallback: "已开启演示模式")
            : l10n("demo_mode_disabled_toast", fallback: "已退出演示模式")
        showToast(message)
    }

    func startOAuthLogin() {
        guard !isLoggingIn else { return }
        if isDemoMode {
            showToast(l10n("demo_mode_login_disabled", fallback: "演示模式下无需真实登录"))
            return
        }
        isLoggingIn = true
        let auth = runtime.auth
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoggingIn = false }
            do {
                let record = try await self.oauthService.signIn(using: auth, createAccount: false)
                self.resetAfterAccountMutation()
                await self.reloadAccounts()
                self.refreshRevision &+= 1
                let welcome = self.l10n("login_success", fallback: "登录成功")
                self.showToast(record.name.isEmpty ? welcome : "\(welcome) · \(record.name)")
            } catch MacOAuthLoginService.LoginServiceError.cancelled {
                return
            } catch {
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func generateManualOAuthURL() async -> String {
        await runtime.auth.generateLoginURL(create: false)
    }

    func completeManualOAuth(callbackURL: String) async -> Bool {
        let trimmed = callbackURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLoggingIn else { return false }
        if isDemoMode {
            showToast(l10n("demo_mode_login_disabled", fallback: "演示模式下无需真实登录"))
            return false
        }
        isLoggingIn = true
        defer { isLoggingIn = false }
        do {
            let record = try await runtime.auth.completeOAuth(callbackURLString: trimmed)
            resetAfterAccountMutation()
            await reloadAccounts()
            refreshRevision &+= 1
            let welcome = l10n("login_success", fallback: "登录成功")
            showToast(record.name.isEmpty ? welcome : "\(welcome) · \(record.name)")
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func loginWithRefreshToken(_ token: String) async -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLoggingIn else { return false }
        if isDemoMode {
            showToast(l10n("demo_mode_login_disabled", fallback: "演示模式下无需真实登录"))
            return false
        }
        isLoggingIn = true
        defer { isLoggingIn = false }
        do {
            let record = try await oauthService.signInWithRefreshToken(trimmed, using: runtime.auth)
            resetAfterAccountMutation()
            await reloadAccounts()
            refreshRevision &+= 1
            let welcome = l10n("login_success", fallback: "登录成功")
            showToast(record.name.isEmpty ? welcome : "\(welcome) · \(record.name)")
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }

    func switchAccount(to account: AccountRecord) {
        let auth = runtime.auth
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.oauthService.switchAccount(to: account, using: auth)
            self.resetAfterAccountMutation()
            await self.reloadAccounts()
            self.refreshRevision &+= 1
            let switched = self.l10n("mac_account_switched", fallback: "已切换账号")
            let label = account.name.isEmpty ? account.account : account.name
            self.showToast(label.isEmpty ? switched : "\(switched) · \(label)")
        }
    }

    func removeAccount(_ account: AccountRecord) {
        let auth = runtime.auth
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.oauthService.removeAccount(account, using: auth)
                self.resetAfterAccountMutation()
                await self.reloadAccounts()
                self.refreshRevision &+= 1
                self.showToast(self.l10n("mac_account_removed", fallback: "已移除账号"))
            } catch {
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func signOutActiveAccount() {
        guard let active = activeAccount else { return }
        let auth = runtime.auth
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.oauthService.removeAccount(active, using: auth)
                self.resetAfterAccountMutation()
                await self.reloadAccounts()
                self.refreshRevision &+= 1
                self.showToast(self.l10n("logout", fallback: "已退出登录"))
            } catch {
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func requestRefresh() {
        refreshRevision &+= 1
    }

    func pushDestination(_ destination: MacNavigationDestination) {
        let now = ProcessInfo.processInfo.systemUptime
        if lastPushedDestination == destination,
           navigationPath.count == lastPushPathCount,
           navigationPath.count > 0,
           now - lastPushUptime < 0.45 {
            return
        }
        navigationPath.append(destination)
        lastPushedDestination = destination
        lastPushUptime = now
        lastPushPathCount = navigationPath.count
    }

    func consumePendingArtworkRequest() -> MacArtworkWindowRequest? {
        guard let request = pendingArtworkRequest else { return nil }
        pendingArtworkRequest = nil
        return request
    }

    func consumePendingNovelRequest() -> MacNovelWindowRequest? {
        guard let request = pendingNovelRequest else { return nil }
        pendingNovelRequest = nil
        return request
    }

    func isSectionVisiblyActive(_ section: MacSidebarSection) -> Bool {
        selectedPinnedSubscriptionId == nil && selectedSection == section
    }

    func requestFocusSearch() {
        let wasPinned = selectedPinnedSubscriptionId != nil
        if wasPinned {
            selectedPinnedSubscriptionId = nil
        }
        if selectedSection != .search {
            selectedSection = .search
        } else if wasPinned || !navigationPath.isEmpty {
            navigationPath = NavigationPath()
            activeToolbarSharePayload = nil
            activeToolbarSupportsInspector = false
        }
        reopenMainWindowRevision &+= 1
        NSApp.activate(ignoringOtherApps: true)
        searchFocusRevision &+= 1
    }

    func requestTokenLoginSheet() {
        tokenLoginRequestRevision &+= 1
    }

    func cachedAvatarImage(for account: AccountRecord) -> NSImage? {
        if account.userId == activeAccount?.userId, let activeImage = accountAvatarImage {
            return activeImage
        }
        let safeUserId = account.userId.isEmpty ? "current" : account.userId
        let cachedFileURL = runtime.locations.accountAvatarsDirectory
            .appendingPathComponent("avatar_\(safeUserId).img")
        guard let data = try? Data(contentsOf: cachedFileURL) else { return nil }
        return NSImage(data: data)
    }

    func selectOrResetSection(_ section: MacSidebarSection) {
        if selectedPinnedSubscriptionId != nil {
            selectedPinnedSubscriptionId = nil
            navigationPath = NavigationPath()
            activeToolbarSharePayload = nil
            activeToolbarSupportsInspector = false
            if selectedSection != section {
                selectedSection = section
                return
            }
            appLockManager.handleSectionChange(to: section)
            return
        }
        if selectedSection != section {
            selectedSection = section
            return
        }
        // 用户决策：重复点击当前导航栏项目时，立即退回该栏的根页与默认首页签。
        if !navigationPath.isEmpty {
            navigationPath = NavigationPath()
        }
        activeToolbarSharePayload = nil
        activeToolbarSupportsInspector = false
        switch section {
        case .home:
            homeTab = .illust
        case .ranking:
            rankingTab = .illust
        case .feed:
            feedTab = .illustManga
        case .bookmarks:
            bookmarksTab = .illustManga
        default:
            break
        }
        sectionResetRevision &+= 1
    }

    func selectPinnedSubscription(_ listId: UUID, allowRefresh: Bool = true) {
        let same = selectedPinnedSubscriptionId == listId
        let hadPushedViews = !navigationPath.isEmpty
        selectedPinnedSubscriptionId = listId
        navigationPath = NavigationPath()
        activeToolbarSharePayload = nil
        activeToolbarSupportsInspector = false
        // Leave history/stats lock scope immediately when switching to a pinned list.
        appLockManager.handleSectionChange(to: .subscriptions)
        if same && !hadPushedViews && allowRefresh {
            pinnedSubscriptionRefreshRevision &+= 1
        }
    }

    func presentModalSubscriptionEditor(listId: UUID, pendingNewList: SubscriptionList? = nil) {
        modalSubscriptionEditorTarget = MacModalSubscriptionEditorTarget(
            id: pendingNewList?.id ?? listId,
            pendingNewList: pendingNewList
        )
    }

    func pinnedSubscriptionLists() -> [SubscriptionList] {
        _ = subscriptionListsRevision
        _ = settingsRevision
        guard runtime.settings.subscriptionListsEnabled else { return [] }
        let lists = (try? runtime.subscriptionListStore.lists(
            forAccountKey: runtime.activeAccountKey,
            defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
        )) ?? []
        return lists.filter(\.isPinnedToMacSidebar)
    }

    private func reconcileSubscriptionNavigationState() {
        let enabled = runtime.settings.subscriptionListsEnabled
        let justDisabled = lastKnownSubscriptionsEnabled && !enabled
        lastKnownSubscriptionsEnabled = enabled
        if !enabled {
            let hadSubscriptionUI = selectedPinnedSubscriptionId != nil
                || selectedSection == .subscriptions
                || modalSubscriptionEditorTarget != nil
            selectedPinnedSubscriptionId = nil
            modalSubscriptionEditorTarget = nil
            if justDisabled || hadSubscriptionUI {
                navigationPath = NavigationPath()
                activeToolbarSharePayload = nil
                activeToolbarSupportsInspector = false
            }
            if selectedSection == .subscriptions {
                selectedSection = .home
            }
            if feedTab == .subscriptions {
                feedTab = .illustManga
            }
            return
        }
        if let pinnedId = selectedPinnedSubscriptionId {
            let pinned = pinnedSubscriptionLists()
            if !pinned.contains(where: { $0.id == pinnedId }) {
                selectedPinnedSubscriptionId = nil
                // Avoid slamming the history/stats lock screen over an open editor/detail view
                // if the user previously navigated here from History or Stats.
                if selectedSection == .history || selectedSection == .stats {
                    selectedSection = .subscriptions
                }
            }
        }
    }

    private func resetAfterAccountMutation() {
        selectedPinnedSubscriptionId = nil
        modalSubscriptionEditorTarget = nil
        navigationPath = NavigationPath()
        sessionIdentity = UUID()
        subscriptionListsRevision &+= 1
        activeToolbarSharePayload = nil
        activeToolbarSupportsInspector = false
        MacImageLoaderCache.shared.clearMemoryCache()
    }

    func submitSearch() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if selectedPinnedSubscriptionId != nil {
            selectedPinnedSubscriptionId = nil
            navigationPath = NavigationPath()
            activeToolbarSharePayload = nil
            activeToolbarSupportsInspector = false
        }
        if selectedSection != .search {
            selectedSection = .search
        }
        reopenMainWindowRevision &+= 1
        NSApp.activate(ignoringOtherApps: true)
        searchTriggerRevision &+= 1
    }

    func openOOBE() {
        isOOBEDryRun = runtime.settings.pendingOOBESteps.isEmpty
        isPresentingOOBE = true
    }

    func handleOpenURL(_ url: URL) {
        guard !appLockManager.isAppLocked else { return }
        if let target = PixivLinkParser.parse(url: url) {
            switch target {
            case let .artwork(id):
                pendingArtworkRequest = MacArtworkWindowRequest(illustId: id)
            case let .novel(id, _):
                pendingNovelRequest = MacNovelWindowRequest(novelId: id)
            case let .user(id):
                reopenMainWindowRevision &+= 1
                openArtist(userId: id)
            case let .illustSeries(_, seriesId):
                reopenMainWindowRevision &+= 1
                openMangaSeries(id: seriesId)
            case let .novelSeries(id, _):
                reopenMainWindowRevision &+= 1
                openNovelSeries(id: id)
            case let .spotlight(articleId, _):
                reopenMainWindowRevision &+= 1
                openSpotlight(articleId: String(articleId))
            case let .tag(name):
                reopenMainWindowRevision &+= 1
                searchQuery = name
                selectedSection = .search
                searchTriggerRevision &+= 1
            }
            return
        }

        // Handle custom `pixap://` app-section & singular aliases not covered by PixivLinkParser
        guard url.scheme?.lowercased() == "pixap" else { return }
        let host = url.host?.lowercased() ?? ""
        let pathComponents = url.pathComponents.filter { $0 != "/" }
        switch host {
        case "illust", "artwork":
            if let rawId = pathComponents.first, let illustId = Int(rawId), illustId > 0 {
                pendingArtworkRequest = MacArtworkWindowRequest(illustId: illustId)
            }
        case "search":
            reopenMainWindowRevision &+= 1
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if let query = components?.queryItems?.first(where: { $0.name == "q" || $0.name == "word" })?.value {
                searchQuery = query
                selectedSection = .search
                searchTriggerRevision &+= 1
            } else {
                selectedSection = .search
            }
        case "home": reopenMainWindowRevision &+= 1; selectedSection = .home
        case "ranking", "rank": reopenMainWindowRevision &+= 1; selectedSection = .ranking
        case "feed": reopenMainWindowRevision &+= 1; selectedSection = .feed
        case "bookmarks", "bookmark": reopenMainWindowRevision &+= 1; selectedSection = .bookmarks
        case "following": reopenMainWindowRevision &+= 1; selectedSection = .following
        case "history": reopenMainWindowRevision &+= 1; selectedSection = .history
        case "downloads", "download": reopenMainWindowRevision &+= 1; selectedSection = .downloads
        case "stats": reopenMainWindowRevision &+= 1; selectedSection = .stats
        default:
            break
        }
    }

    // MARK: - Account & Avatar Loading

    func reloadAccounts() async {
        let auth = runtime.auth
        let accounts = await auth.allAccounts()
        let active = await auth.activeAccount()
        allAccounts = accounts
        activeAccount = active
        loadActiveAccountAvatar(for: active)
    }

    private func loadActiveAccountAvatar(for account: AccountRecord?) {
        avatarLoadTask?.cancel()
        guard let account, !account.userImage.isEmpty else {
            accountAvatarImage = nil
            return
        }

        let avatarDir = runtime.locations.accountAvatarsDirectory
        let safeUserId = account.userId.isEmpty ? "current" : account.userId
        let cachedFileURL = avatarDir.appendingPathComponent("avatar_\(safeUserId).img")
        if let localData = try? Data(contentsOf: cachedFileURL),
           let image = NSImage(data: localData) {
            accountAvatarImage = image
        }

        let imageURLString = account.userImage
        let pipeline = runtime.imagePipeline
        avatarLoadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let data = try await pipeline.fetchImageData(for: imageURLString)
                guard !Task.isCancelled else { return }
                if let image = NSImage(data: data) {
                    self.accountAvatarImage = image
                    try? FileManager.default.createDirectory(at: avatarDir, withIntermediateDirectories: true)
                    try? data.write(to: cachedFileURL, options: [.atomic])
                }
            } catch {
                // Keep cached avatar or placeholder silhouette on transient network error.
            }
        }
    }

    // MARK: - Wiring Helpers

    private func configureDownloadSaveHandler(for targetRuntime: PixAPRuntime) {
        let saveManager = finderSaveManager
        Task {
            await targetRuntime.downloads.setCustomSaveHandler { data, fileName, sanityLevel in
                try await MainActor.run {
                    _ = try saveManager.saveImageData(data, relativeFileName: fileName, sanityLevel: sanityLevel)
                }
            }
        }
    }

    private func configureTranslationNotices() {
        TranslationService.shared.onCircuitBreakNotice = { [weak self] message in
            self?.showToast(message, isError: true)
        }
    }

    private func bindFinderFolderUpdates() {
        finderSaveManager.$selectedFolderDisplayName
            .receive(on: DispatchQueue.main)
            .sink { [weak self] name in
                self?.selectedFolderDisplayName = name
            }
            .store(in: &cancellables)
    }

    private func observeCoreNotifications() {
        let center = NotificationCenter.default

        let settingsObs = center.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.settingsRevision &+= 1
                self.appLockManager.syncWithSettings(self.runtime.settings)
                self.reconcileSubscriptionNavigationState()
            }
        }
        notificationObservers.append(settingsObs)

        let subListsObs = center.addObserver(
            forName: .pixapSubscriptionListsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.subscriptionListsRevision &+= 1
                self.reconcileSubscriptionNavigationState()
            }
        }
        notificationObservers.append(subListsObs)

        let accountObs = center.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.reloadAccounts()
            }
        }
        notificationObservers.append(accountObs)
    }

    private func applyInitialWelcomeSection() {
        switch runtime.settings.welcomeLaunchDestination {
        case .home(let section):
            selectedSection = .home
            switch section {
            case .illust: homeTab = .illust
            case .manga: homeTab = .manga
            case .novel: homeTab = .novel
            case .artist: homeTab = .artist
            }
        case .ranking:
            selectedSection = .ranking
        case .feed(let section):
            selectedSection = .feed
            switch section {
            case .illustManga, .friends: feedTab = .illustManga
            case .novel: feedTab = .novel
            case .watchlist: feedTab = .watchlist
            }
        case .bookmarks, .me:
            selectedSection = .bookmarks
        case .following:
            selectedSection = .following
        case .search:
            selectedSection = .search
        }
    }
}
