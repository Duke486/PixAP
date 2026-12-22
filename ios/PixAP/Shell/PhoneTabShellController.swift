import PixAPCore
import SwiftUI
import UIKit

/// Pure-Swift native root shell hosting all 5 tabs (`home`, `ranking`, `quickView`,
/// `search`, `more`) and native Novel presentation directly on `PixAPCore`.
///
/// 100% Apple native — zero Flutter, zero Dart, zero Rust.
class PhoneTabShellController: UITabBarController, UITabBarControllerDelegate {
    private var isMoreLoaded = false
    private var isHomeLoaded = false
    private var isRankingLoaded = false
    private var isQuickViewLoaded = false
    private var isSearchLoaded = false
    private var currentRailInset: CGFloat = 0
    private var lastAppliedAppearanceSignature: (seedARGB: Int, themeMode: Int, language: AppLanguage)?

    let moreModel = MoreSettingsModel()
    private lazy var more: UIHostingController<MoreRootView> = {
        isMoreLoaded = true
        let hc = UIHostingController(rootView: MoreRootView(model: moreModel))
        hc.overrideUserInterfaceStyle = Self.resolvedInterfaceStyle(for: PixAPRuntime.shared.settings.themeMode)
        hc.view.backgroundColor = .pixapGroupedBackground
        return hc
    }()
    lazy var homeFeed: HomeContainerViewController = {
        isHomeLoaded = true
        let vc = HomeContainerViewController()
        vc.railInset = currentRailInset
        vc.onRequestLogin = { [weak self] in self?.presentNativeLogin() }
        return vc
    }()
    lazy var rankingFeed: RankingContainerViewController = {
        isRankingLoaded = true
        let vc = RankingContainerViewController()
        vc.railInset = currentRailInset
        vc.onRequestLogin = { [weak self] in self?.presentNativeLogin() }
        return vc
    }()
    lazy var quickViewFeed: UnifiedFeedViewController = {
        isQuickViewLoaded = true
        let vc = UnifiedFeedViewController()
        vc.railInset = currentRailInset
        vc.onRequestLogin = { [weak self] in self?.presentNativeLogin() }
        return vc
    }()
    lazy var searchFeed: SearchViewController = {
        isSearchLoaded = true
        let vc = SearchViewController()
        vc.railInset = currentRailInset
        return vc
    }()
    lazy var searchNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: searchFeed)
        nav.navigationBar.prefersLargeTitles = true
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        return nav
    }()
    var destinations: [UITab] = []
    private var didCheckStartupUpdate = false
    private var navObservers: [NSObjectProtocol] = []
    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    var reportedStartup = false
    var demoCommentsTransition: PadBottomGlassSheetTransition?
    #endif
    private(set) var chromeVisible = true
    var usesFloatingRail: Bool { false }

    init() {
        super.init(nibName: nil, bundle: nil)
        delegate = self
        mode = .tabBar
        tabBarMinimizeBehavior = .automatic

        // 用户决策：3.0 底部 4+1 主导航图标与标签统一为「首页 / 榜单 / 动态 / 我的」+ 独立尾部「搜索」。
        let symbols = ["house", "chart.bar", "safari", "magnifyingglass", "person.crop.circle"]
        let labels = PixAPL10n.tabLabels(language: PixAPRuntime.shared.settings.language)

        // Genuinely lazy viewControllerProvider per tab so cold launch constructs ONLY
        // the initial tab rather than eagerly decoding all 5 tabs + SwiftUI MoreRootView.
        for (index, symbol) in symbols.enumerated() {
            let title = labels.indices.contains(index) ? labels[index] : ""
            let provider: (UITab) -> UIViewController = { [unowned self] _ in
                switch index {
                case 0: return self.homeFeed
                case 1: return self.rankingFeed
                case 2: return self.quickViewFeed
                case 3: return self.searchNav
                default: return self.more
                }
            }
            let tab: UITab
            if index == 3 {
                let search = UISearchTab(viewControllerProvider: provider)
                search.title = title
                search.automaticallyActivatesSearch = false
                tab = search
            } else {
                tab = UITab(
                    title: title,
                    image: UIImage(systemName: symbol),
                    identifier: symbol,
                    viewControllerProvider: provider
                )
            }
            destinations.append(tab)
        }
        // Keep iOS 26/27 detached trailing Search tab layout: [Home, Rank, QuickView, More] + [Search]
        tabs = [0, 1, 2, 4, 3].map { destinations[$0] }
        if #available(iOS 27.0, *) {
            prominentTabIdentifier = destinations[3].identifier
        }

        let initialIndex = min(max(0, PixAPRuntime.shared.settings.welcomeTabIndex), destinations.count - 1)
        selectedTab = destinations[initialIndex]
        moreModel.onNavigationPathChanged = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshNavigation(animated: self.view.window != nil)
            }
        }
        bindNavigationBus()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init()")
    }

    deinit {
        for token in navObservers {
            NotificationCenter.default.removeObserver(token)
        }
        navObservers.removeAll()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        applySettingsFromCore()
        updateAccountChrome()
        refreshNavigation(animated: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applySettingsFromCore()
        refreshNavigation(animated: false)
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        runSimulatorDemoPreviewIfNeeded()
        #endif
        // 用户决策：首次启动 OOBE 由 SceneDelegate 直接作为根控制器展示，壳层不再在首页出现后延迟弹出 OOBE。
        checkForStartupUpdateIfNeeded()
    }

    // 用户决策：按偏好设置频率（默认距离上次检查满 6 小时）启动静默检查更新，有更新时在「更多」界面漫画/小说卡片下方展示更新长卡片，不再打断式弹窗。
    func checkForStartupUpdateIfNeeded() {
        guard !didCheckStartupUpdate else { return }
        didCheckStartupUpdate = true
        UpdateManager.shared.checkOnAppLaunchIfNeeded(isColdLaunch: true)
    }

    // MARK: - Settings & Account Sync

    private static func resolvedInterfaceStyle(for themeMode: Int) -> UIUserInterfaceStyle {
        switch themeMode {
        case 1: return .light
        case 2: return .dark
        default: return .unspecified
        }
    }

    private func syncMoreTabAppearance(style: UIUserInterfaceStyle? = nil) {
        guard isMoreLoaded else { return }
        let resolved = style ?? Self.resolvedInterfaceStyle(for: PixAPRuntime.shared.settings.themeMode)
        if more.overrideUserInterfaceStyle != resolved {
            more.overrideUserInterfaceStyle = resolved
        }
        more.viewIfLoaded?.backgroundColor = .pixapGroupedBackground
    }

    func applySettingsFromCore() {
        let settings = PixAPRuntime.shared.settings
        let lang = settings.language
        let seedARGB = settings.seedColorARGB
        let themeMode = settings.themeMode
        let sig = (seedARGB: seedARGB, themeMode: themeMode, language: lang)
        if let last = lastAppliedAppearanceSignature,
           last.seedARGB == sig.seedARGB,
           last.themeMode == sig.themeMode,
           last.language == sig.language {
            if let window = view.window {
                let appearance = Self.resolvedInterfaceStyle(for: themeMode)
                if window.overrideUserInterfaceStyle != appearance {
                    window.overrideUserInterfaceStyle = appearance
                }
            }
            return
        }
        lastAppliedAppearanceSignature = sig

        let labels = PixAPL10n.tabLabels(language: lang)
        for (tab, title) in zip(destinations, labels) where tab.title != title {
            tab.title = title
        }

        let rgb = UInt32(truncatingIfNeeded: seedARGB)
        view.tintColor = UIColor(
            red: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )

        let appearance = Self.resolvedInterfaceStyle(for: themeMode)
        overrideUserInterfaceStyle = appearance
        syncMoreTabAppearance(style: appearance)
        view.window?.overrideUserInterfaceStyle = appearance
    }

    func updateAccountChrome() {
        let labels = PixAPL10n.tabLabels(language: PixAPRuntime.shared.settings.language)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let (account, avatarLocalPath) = await AccountAvatarLoader.loadActiveAccountAndAvatarPath()
            if self.moreModel.avatar != avatarLocalPath {
                self.moreModel.avatar = avatarLocalPath
            }
            self.updateAccount(name: account?.name, avatarPath: avatarLocalPath, labels: labels)
        }
    }

    func updateAccount(name: String?, avatarPath: String?, labels: [String]) {}

    // MARK: - Navigation Bus

    private func bindNavigationBus() {
        let nc = NotificationCenter.default
        let add: (Notification.Name, @escaping (Notification) -> Void) -> Void = { [weak self] name, handler in
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { note in
                handler(note)
            }
            self?.navObservers.append(token)
        }

        add(PixAPNavigationBus.refreshShellAppearance) { [weak self] _ in
            self?.applySettingsFromCore()
            self?.updateAccountChrome()
        }
        add(.pixapSettingsDidChange) { [weak self] _ in
            self?.applySettingsFromCore()
        }
        add(.pixapAccountDidChange) { [weak self] _ in
            guard let self else { return }
            if self.isQuickViewLoaded {
                self.quickViewFeed.refreshForAccountChange()
            }
            self.updateAccountChrome()
        }
        add(PixAPNavigationBus.routeRequested) { [weak self] note in
            guard let self,
                  let route = note.userInfo?[PixAPNavigationBus.routeUserInfoKey] as? AppRoute else { return }
            self.handleRoute(route)
        }
    }

    private func handleRoute(_ route: AppRoute) {
        switch route {
        case .userProfile(let userId, let name, let avatarPath, let avatarUrl, let isFollowed):
            guard userId > 0 else { return }
            presentWhenReady { presenter in
                let profileVC = UserProfileViewController(
                    userId: userId,
                    initialName: name,
                    initialAvatarPath: avatarPath,
                    initialAvatarUrl: avatarUrl,
                    initialFollowed: isFollowed
                )
                let nav = UINavigationController(rootViewController: profileVC)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                presenter.present(nav, animated: true)
            }

        case .artwork(let artworkId, let title, let authorName, let authorId):
            guard artworkId > 0 else { return }
            presentWhenReady { presenter in
                let card = ArtworkCardItem(
                    id: artworkId,
                    title: title ?? "",
                    authorName: authorName ?? "",
                    authorId: authorId ?? 0,
                    imagePath: nil,
                    imageUrl: nil,
                    width: 800,
                    height: 1000,
                    pageCount: 1,
                    isBookmarked: false,
                    isAI: false,
                    isUgoira: false,
                    isMuted: false,
                    isNsfw: false,
                    tags: []
                )
                let nsfwMode = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
                let pager = ArtworkPagerViewController(
                    items: [card],
                    initialIndex: 0,
                    nsfwMode: nsfwMode,
                    zoomSource: nil
                )
                pager.modalPresentationStyle = .fullScreen
                presenter.present(pager, animated: true)
            }

        case .searchResult(let word):
            guard !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            presentSearchResult(word: word)

        case .spotlight(let item):
            presentWhenReady { presenter in
                let reader = SpotlightArticleViewController(spotlight: item)
                reader.modalPresentationStyle = .fullScreen
                reader.enableModalEdgeSwipeBack()
                presenter.present(reader, animated: true)
            }

        case .mangaFeed:
            if presentedViewController != nil { dismiss(animated: true) }
            select(0); homeFeed.selectCategory(.manga, animated: false)

        case .jobs:
            moreModel.selected = "jobs"
            moreModel.path = ["jobs"]
            select(4)

        case .login:
            presentNativeLogin()

        case .oobe:
            presentNativeOOBE()

        case .webView(let urlString):
            guard let url = URL(string: urlString) else { return }
            presentNativeWebView(url: url, title: nil, isAuth: false)

        case .imageSearch(let sourceArg):
            presentWhenReady { presenter in
                let initialSource: ReverseImageSearchViewController.InitialSource
                switch sourceArg {
                case "photos": initialSource = .photos
                case "files": initialSource = .files
                case "pasteboard": initialSource = .pasteboard
                default: initialSource = .none
                }
                let vc = ReverseImageSearchViewController(initialSource: initialSource)
                let nav = UINavigationController(rootViewController: vc)
                nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
                if UIDevice.current.isPadOrMac {
                    nav.modalPresentationStyle = .formSheet
                    nav.preferredContentSize = CGSize(width: 860, height: 680)
                } else {
                    nav.modalPresentationStyle = .pageSheet
                    if let sheet = nav.sheetPresentationController {
                        sheet.detents = [.large()]
                        sheet.prefersGrabberVisible = true
                    }
                }
                presenter.present(nav, animated: true)
            }

        case .novel(let novelUrl):
            if let url = novelUrl, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                presentWhenReady { NovelPresenter.shared.present(from: $0, initialNovelURL: url) }
            } else {
                if presentedViewController != nil { dismiss(animated: true) }
                select(0); homeFeed.selectCategory(.novel, animated: false)
            }
        }
    }

    // MARK: - Presenters

    private func presentSearchResult(word: String) {
        presentWhenReady { [weak self] presenter in
            guard let self else { return }
            let fromSearchTab = (self.selectedTab === self.destinations[3]) && (presenter === self)
            let vc = SearchResultViewController(word: word)
            if fromSearchTab {
                vc.onEditQuery = { [weak self] currentWord in
                    guard let self else { return }
                    if self.selectedTab !== self.destinations[3] {
                        self.select(3)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                        self?.searchFeed.activateSearch(prefill: currentWord)
                    }
                }
            }
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            presenter.present(nav, animated: true)
        }
    }

    func presentNativeLogin() {
        presentWhenReady { presenter in
            if presenter is NativeLoginViewController { return }
            let vc = NativeLoginViewController { [weak presenter] in
                // All feed & account chrome refreshes are driven by `AuthSessionManager`'s
                // single-point `.pixapAccountDidChange` broadcast; avoid triggering duplicate
                // concurrent refetches from the shell callback.
                presenter?.dismiss(animated: true)
            }
            presenter.present(vc, animated: true)
        }
    }

    private func presentWhenReady(
        attempt: Int = 0,
        _ action: @escaping (UIViewController) -> Void
    ) {
        let presenter = topMostPresenter()
        if let dismissing = presenter.presentedViewController, dismissing.isBeingDismissed {
            guard attempt < 20 else { return }
            if let coordinator = dismissing.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.presentWhenReady(attempt: attempt + 1, action)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.presentWhenReady(attempt: attempt + 1, action)
                }
            }
            return
        }
        if presenter.isBeingDismissed || presenter.isBeingPresented || presenter.transitionCoordinator != nil {
            guard attempt < 25 else { return }
            if let coordinator = presenter.transitionCoordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.presentWhenReady(attempt: attempt + 1, action)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.presentWhenReady(attempt: attempt + 1, action)
                }
            }
            return
        }
        action(presenter)
    }

    func presentNativeOOBE() {
        presentWhenReady { [weak self] presenter in
            guard let self else { return }
            let vc = NativeOOBEViewController { [weak self, weak presenter] in
                presenter?.dismiss(animated: true) {
                    self?.applySettingsFromCore()
                    NotificationCenter.default.post(name: .pixapOOBEDidComplete, object: nil)
                }
            }
            presenter.present(vc, animated: true)
        }
    }

    private func presentNativeWebView(url: URL, title: String?, isAuth: Bool) {
        presentWhenReady { presenter in
            let webVC = NativeWebViewController(
                url: url,
                title: title,
                isAuthFlow: isAuth,
                onAuthCallback: isAuth ? { callbackUrl in
                    Task { @MainActor in
                        _ = await NativeCoreService.shared.completeOAuth(callbackURL: callbackUrl)
                    }
                } : nil
            )
            let nav = UINavigationController(rootViewController: webVC)
            nav.modalPresentationStyle = .pageSheet
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
            presenter.present(nav, animated: true)
        }
    }

    func topMostPresenter() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    // MARK: - Chrome & Rail Layout

    // 用户决策：紧凑模式（iPhone / iPad 窄分屏）下进入「更多」任意二级及深层子页面时自动隐藏底部 Tab 栏，返回一级页时平滑恢复，避免悬浮底栏遮挡页面内容。
    func refreshNavigation(animated: Bool) {
        moreModel.syncWideMode(usesFloatingRail)
        let isOnMoreSubpage = !usesFloatingRail
            && destinations.indices.contains(4)
            && selectedTab === destinations[4]
            && !moreModel.path.isEmpty
        let hidden = !chromeVisible || usesFloatingRail || isOnMoreSubpage
        if isTabBarHidden != hidden {
            setTabBarHidden(hidden, animated: animated)
        }
    }

    func reserveRailSpace(_ width: CGFloat) {
        currentRailInset = width
        moreModel.syncWideMode(usesFloatingRail)
        if moreModel.railInset != width { moreModel.railInset = width }
        if isHomeLoaded, homeFeed.railInset != width { homeFeed.railInset = width }
        if isRankingLoaded, rankingFeed.railInset != width { rankingFeed.railInset = width }
        if isQuickViewLoaded, quickViewFeed.railInset != width { quickViewFeed.railInset = width }
        if isSearchLoaded, searchFeed.railInset != width { searchFeed.railInset = width }
    }

    // MARK: - Tab Selection

    func destinationIndex(for tab: UITab?) -> Int? {
        guard let tab else { return nil }
        return destinations.firstIndex(of: tab)
    }

    func select(_ index: Int) {
        guard destinations.indices.contains(index) else { return }
        let tab = destinations[index]
        if index == 4 {
            syncMoreTabAppearance()
        }
        if selectedTab === tab {
            handleReselect(index: index)
        } else {
            selectedTab = tab
        }
        refreshNavigation(animated: false)
    }

    private func handleReselect(index: Int) {
        switch index {
        case 0: homeFeed.scrollToTop()
        case 1: rankingFeed.scrollToTop()
        case 2: quickViewFeed.scrollToTop()
        case 3:
            // 用户决策：双击或再次点击「搜索」Tab 时直接聚焦搜索框并弹出键盘（iPhone 底部 Tab 与 iPad 侧栏共用）。
            if searchNav.viewControllers.count > 1 {
                searchNav.popToRootViewController(animated: true)
            }
            searchFeed.handleSearchTabReselect()
        case 4: moreModel.popToRoot()
        default: break
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard let index = destinations.firstIndex(of: tab) else { return false }
        PixAPHaptics.selection()
        if index == 4 {
            syncMoreTabAppearance()
        }
        if selectedTab === tab {
            handleReselect(index: index)
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        if destinations.indices.contains(4), selectedTab === destinations[4] {
            syncMoreTabAppearance()
        }
        refreshNavigation(animated: false)
    }

    // MARK: - macOS Menu Bar & Hardware Keyboard Commands

    @objc func selectHomeTabCommand() { select(0) }
    @objc func selectRankingTabCommand() { select(1) }
    @objc func selectQuickViewTabCommand() { select(2) }
    @objc func selectSearchTabCommand() { select(3) }
    @objc func selectMoreTabCommand() { select(4) }

    @objc func focusSearchCommand() {
        select(3)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.searchFeed.focusSearch()
        }
    }

    @objc func openPreferencesCommand() {
        if macOpenPreferencesCommand() { return }
        moreModel.selected = "quality"; moreModel.path = ["quality"]; select(4)
    }

    @objc func openAboutAndCheckUpdatesCommand() {
        if macOpenAboutAndCheckUpdatesCommand() { return }
        moreModel.selected = "about"; moreModel.path = ["about"]; select(4)
        UpdateManager.shared.checkImmediatelyForAbout()
        if case .updateAvailable(let info) = UpdateManager.shared.activeAboutStatus { UpdateManager.shared.openDetails(for: info) }
    }

    @objc func refreshActiveTabCommand() {
        if macRefreshActiveTabCommand() { return }
        guard let currentTab = selectedTab, let index = destinations.firstIndex(of: currentTab) else { return }
        switch index {
        case 0: homeFeed.fetchFeed(reset: true)
        case 1: rankingFeed.fetchRanking(reset: true)
        case 2: quickViewFeed.refreshForAccountChange()
        case 3: searchFeed.fetchLanding()
        case 4: moreModel.reload()
        default: break
        }
    }
}

// MARK: - Unified System Left-Edge Interactive Swipe-Back Coordinator

/// Optional protocol allowing a view controller to dynamically gate left-edge interactive
/// swipe-back (for example while a blocking onboarding spotlight guide is visible).
@MainActor
protocol PixAPEdgeSwipeBackControlling: AnyObject {
    var allowsEdgeSwipeBack: Bool { get }
}

@MainActor
private enum PixAPEdgeSwipeBackKeys {
    static var coordinator: UInt8 = 0
}

extension UINavigationController {
    /// Enables reliable iOS system left-edge swipe-back on this navigation stack:
    /// 1. When `viewControllers.count > 1`: keeps UIKit's native `interactivePopGestureRecognizer`
    ///    enabled even when `navigationBar` is hidden or a custom `leftBarButtonItem` is set, and
    ///    prioritizes it over horizontal scroll views / carousels / paging containers.
    /// 2. When `viewControllers.count == 1` on a `.fullScreen` / `.overFullScreen` modal navigation
    ///    controller (and `allowModalRootEdgeDismiss == true`): installs a left-edge interactive
    ///    horizontal slide-to-dismiss transition with live underlying-screen parallax.
    ///    Never interferes with `.pageSheet` / `.formSheet` modals, `.zoom` transitions, or root tabs.
    func enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: Bool? = nil) {
        let coordinator: PixAPEdgeSwipeBackCoordinator
        if let existing = objc_getAssociatedObject(self, &PixAPEdgeSwipeBackKeys.coordinator) as? PixAPEdgeSwipeBackCoordinator {
            coordinator = existing
            if let allowModalRootEdgeDismiss {
                coordinator.allowModalRootEdgeDismiss = allowModalRootEdgeDismiss
            }
        } else {
            let resolvedAllow = allowModalRootEdgeDismiss ?? true
            coordinator = PixAPEdgeSwipeBackCoordinator(host: self, allowModalRootEdgeDismiss: resolvedAllow)
            objc_setAssociatedObject(
                self,
                &PixAPEdgeSwipeBackKeys.coordinator,
                coordinator,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
        coordinator.attach(to: self)
    }
}

extension UIViewController {
    /// Enables left-edge interactive swipe-back dismissal on a standalone `.fullScreen` /
    /// `.overFullScreen` modal view controller (when not hosted inside a `UINavigationController`
    /// and not using a `.zoom` transition or custom `transitioningDelegate`).
    func enableModalEdgeSwipeBack() {
        if let nav = self as? UINavigationController {
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: true)
            return
        }
        let coordinator: PixAPEdgeSwipeBackCoordinator
        if let existing = objc_getAssociatedObject(self, &PixAPEdgeSwipeBackKeys.coordinator) as? PixAPEdgeSwipeBackCoordinator {
            coordinator = existing
        } else {
            coordinator = PixAPEdgeSwipeBackCoordinator(host: self, allowModalRootEdgeDismiss: true)
            objc_setAssociatedObject(
                self,
                &PixAPEdgeSwipeBackKeys.coordinator,
                coordinator,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
        coordinator.allowModalRootEdgeDismiss = true
        coordinator.attach(to: self)
    }

    /// True while a left-edge interactive pop or modal edge dismiss is actively tracking or settling.
    var isPerformingEdgeSwipeBack: Bool {
        if let nav = self as? UINavigationController,
           let pop = nav.interactivePopGestureRecognizer,
           pop.state == .began || pop.state == .changed {
            return true
        }
        if let coordinator = objc_getAssociatedObject(self, &PixAPEdgeSwipeBackKeys.coordinator) as? PixAPEdgeSwipeBackCoordinator,
           coordinator.isInteracting {
            return true
        }
        return false
    }
}

private final class PixAPEdgeSwipeBackCoordinator: NSObject,
    UIGestureRecognizerDelegate,
    UIViewControllerTransitioningDelegate
{
    private weak var hostViewController: UIViewController?
    var allowModalRootEdgeDismiss: Bool

    private var modalEdgePan: UIScreenEdgePanGestureRecognizer?

    private func ensureModalEdgePan() -> UIScreenEdgePanGestureRecognizer {
        if let existing = modalEdgePan {
            return existing
        }
        let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleModalEdgePan(_:)))
        gesture.edges = .left
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delegate = self
        modalEdgePan = gesture
        return gesture
    }

    private var activeTransition: PixAPInteractiveSlideDismissController?
    private weak var savedTransitioningDelegate: UIViewControllerTransitioningDelegate?

    var isInteracting: Bool {
        activeTransition != nil
            || modalEdgePan?.state == .began
            || modalEdgePan?.state == .changed
    }

    init(host: UIViewController, allowModalRootEdgeDismiss: Bool) {
        self.hostViewController = host
        self.allowModalRootEdgeDismiss = allowModalRootEdgeDismiss
        super.init()
    }

    func attach(to host: UIViewController) {
        hostViewController = host
        if let nav = host as? UINavigationController {
            if let pop = nav.interactivePopGestureRecognizer { pop.isEnabled = true; pop.delegate = self }
            // 用户决策：禁用 iOS 26+ 全屏任意位置右滑返回，仅保留标准左边缘滑动返回，避免各横滑页误触发返回。
            if #available(iOS 26.0, *) { nav.interactiveContentPopGestureRecognizer?.isEnabled = false }
        }
        if allowModalRootEdgeDismiss {
            let edgePan = ensureModalEdgePan()
            if edgePan.view !== host.view {
                edgePan.view?.removeGestureRecognizer(edgePan)
                host.view.addGestureRecognizer(edgePan)
            }
        } else if let edgePan = modalEdgePan, edgePan.view != nil {
            edgePan.view?.removeGestureRecognizer(edgePan)
        }
    }

    private func shouldBeginNavigationPop(for nav: UINavigationController) -> Bool {
        guard nav.viewControllers.count > 1,
              nav.transitionCoordinator == nil,
              nav.presentedViewController == nil,
              !nav.isBeingDismissed,
              !nav.isBeingPresented,
              activeTransition == nil else {
            return false
        }
        if let controlling = nav.topViewController as? PixAPEdgeSwipeBackControlling,
           !controlling.allowsEdgeSwipeBack {
            return false
        }
        return true
    }

    private func canBeginModalEdgeDismiss(for host: UIViewController) -> Bool {
        guard allowModalRootEdgeDismiss else { return false }
        if let nav = host as? UINavigationController {
            guard nav.viewControllers.count == 1 else { return false }
            if let controlling = nav.topViewController as? PixAPEdgeSwipeBackControlling,
               !controlling.allowsEdgeSwipeBack {
                return false
            }
        } else {
            guard host.navigationController == nil else { return false }
            if let controlling = host as? PixAPEdgeSwipeBackControlling,
               !controlling.allowsEdgeSwipeBack {
                return false
            }
        }
        guard let presenter = host.presentingViewController,
              !presenter.isBeingDismissed,
              presenter.transitionCoordinator == nil,
              host.presentedViewController == nil,
              host.transitionCoordinator == nil,
              !host.isBeingDismissed,
              !host.isBeingPresented,
              host.preferredTransition == nil,
              host.transitioningDelegate == nil || host.transitioningDelegate === self,
              activeTransition == nil else {
            return false
        }
        return host.modalPresentationStyle == .fullScreen
            || host.modalPresentationStyle == .overFullScreen
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let host = hostViewController else { return false }
        if let nav = host as? UINavigationController,
           gestureRecognizer === nav.interactivePopGestureRecognizer {
            return shouldBeginNavigationPop(for: nav)
        }
        if let edgePan = modalEdgePan, gestureRecognizer === edgePan {
            return canBeginModalEdgeDismiss(for: host)
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let host = hostViewController else { return false }
        if let nav = host as? UINavigationController,
           gestureRecognizer === nav.interactivePopGestureRecognizer {
            return shouldBeginNavigationPop(for: nav)
        }
        if let edgePan = modalEdgePan, gestureRecognizer === edgePan {
            guard canBeginModalEdgeDismiss(for: host),
                  let hostView = host.view else { return false }
            let referenceView = hostView.window ?? hostView.superview ?? hostView
            let vel = edgePan.velocity(in: referenceView)
            let trans = edgePan.translation(in: referenceView)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : trans.x
            let dy = useVel ? vel.y : trans.y
            guard dx > 0, dx >= abs(dy) * 0.8 else { return false }
            return true
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard otherGestureRecognizer !== gestureRecognizer,
              let host = hostViewController else {
            return false
        }
        if let nav = host as? UINavigationController,
           gestureRecognizer === nav.interactivePopGestureRecognizer {
            guard shouldBeginNavigationPop(for: nav) else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        if let edgePan = modalEdgePan, gestureRecognizer === edgePan {
            guard canBeginModalEdgeDismiss(for: host) else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        return false
    }

    // MARK: - Modal Root Left-Edge Interactive Dismiss

    @objc private func handleModalEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let host = hostViewController, let hostView = host.view else { return }
        let referenceView = hostView.window ?? hostView.superview ?? hostView
        let width = max(1, hostView.bounds.width)
        let translation = pan.translation(in: referenceView)
        let velocity = pan.velocity(in: referenceView)
        let dx = max(0, translation.x)
        let progress = min(max(0, dx / width), 1.0)

        switch pan.state {
        case .began:
            guard canBeginModalEdgeDismiss(for: host) else { return }
            let controller = PixAPInteractiveSlideDismissController(initialProgress: progress) { [weak self, weak host] in
                guard let self else { return }
                self.restoreTransitioningDelegate(on: host ?? self.hostViewController)
                self.activeTransition = nil
            }
            activeTransition = controller
            savedTransitioningDelegate = host.transitioningDelegate
            host.transitioningDelegate = self
            host.dismiss(animated: true)
            // Defensive guard: if UIKit declined to begin a dismissal transition at all
            // (for example due to a concurrent presentation state), unwind cleanly.
            if host.transitionCoordinator == nil && !controller.hasStartedTransition {
                controller.abortUnstarted()
            }

        case .changed:
            activeTransition?.update(progress: progress)

        case .ended, .cancelled, .failed:
            guard let controller = activeTransition else { return }
            let shouldFinish = pan.state == .ended && (dx > width * 0.28 || velocity.x > 650)
            controller.finishOrCancel(shouldFinish: shouldFinish, velocityX: velocity.x)

        default:
            break
        }
    }

    private func restoreTransitioningDelegate(on host: UIViewController?) {
        guard let host else { return }
        if host.transitioningDelegate === self {
            host.transitioningDelegate = savedTransitioningDelegate
        }
        savedTransitioningDelegate = nil
    }

    // MARK: - UIViewControllerTransitioningDelegate

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        activeTransition
    }

    func interactionControllerForDismissal(
        using animator: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        guard let controller = activeTransition, animator === controller else { return nil }
        return controller
    }
}

/// Property-animator-driven interactive horizontal slide-to-dismiss controller.
///
/// Unlike legacy `UIPercentDrivenInteractiveTransition` + `UIView.animate`, this never pauses
/// `containerView.layer.speed = 0`, handles same-tick `.began -> .ended/.cancelled` races
/// before `startInteractiveTransition(_:)`, guards zero-distance completion, and guarantees
/// `transitionContext.completeTransition(_:)` executes exactly once so modal edge swipe-back
/// can never freeze the window.
@MainActor
private final class PixAPInteractiveSlideDismissController: NSObject,
    UIViewControllerAnimatedTransitioning,
    UIViewControllerInteractiveTransitioning
{
    private struct SavedShadow {
        let masksToBounds: Bool
        let color: CGColor?
        let opacity: Float
        let radius: CGFloat
        let offset: CGSize
        let path: CGPath?
    }

    private let onCompleted: () -> Void
    private var transitionContext: UIViewControllerContextTransitioning?
    private weak var fromView: UIView?
    private weak var toView: UIView?
    private var dimmingView: UIView?
    private var didInsertToView = false
    private var savedShadow: SavedShadow?
    private var containerWidth: CGFloat = 1
    private var currentProgress: CGFloat
    private var isOverFullScreen = false

    private(set) var hasStartedTransition = false
    private var isFinishing = false
    private var didComplete = false
    private var pendingDecision: (shouldFinish: Bool, velocityX: CGFloat)?
    private var unstartedWatchdog: DispatchWorkItem?
    private var settleAnimator: UIViewPropertyAnimator?

    var wantsInteractiveStart: Bool { true }

    init(initialProgress: CGFloat, onCompleted: @escaping () -> Void) {
        self.currentProgress = min(max(0, initialProgress), 1.0)
        self.onCompleted = onCompleted
        super.init()
    }

    deinit {
        unstartedWatchdog?.cancel()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.28
    }

    // MARK: - Interactive Transition Lifecycle

    func startInteractiveTransition(_ transitionContext: UIViewControllerContextTransitioning) {
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        hasStartedTransition = true
        self.transitionContext = transitionContext

        guard prepareHierarchy(using: transitionContext) else {
            finalize(completed: false)
            return
        }

        applyVisualState(progress: currentProgress)
        if currentProgress > 0 {
            transitionContext.updateInteractiveTransition(currentProgress)
        }

        // If the gesture already ended/cancelled before UIKit entered `startInteractiveTransition`,
        // settle immediately so the transition can never remain stranded in an interactive state.
        if let pending = pendingDecision {
            pendingDecision = nil
            settleInteraction(shouldFinish: pending.shouldFinish, velocityX: pending.velocityX)
        }
    }

    func update(progress: CGFloat) {
        guard !isFinishing, !didComplete else { return }
        let clamped = min(max(0, progress), 1.0)
        currentProgress = clamped
        guard let context = transitionContext else { return }
        applyVisualState(progress: clamped)
        context.updateInteractiveTransition(clamped)
    }

    func finishOrCancel(shouldFinish: Bool, velocityX: CGFloat) {
        guard !isFinishing, !didComplete else { return }
        guard transitionContext != nil else {
            pendingDecision = (shouldFinish, velocityX)
            scheduleUnstartedWatchdog()
            return
        }
        settleInteraction(shouldFinish: shouldFinish, velocityX: velocityX)
    }

    func abortUnstarted() {
        guard !hasStartedTransition, !didComplete else { return }
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        didComplete = true
        onCompleted()
    }

    private func scheduleUnstartedWatchdog() {
        unstartedWatchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.abortUnstarted()
        }
        unstartedWatchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: - Non-Interactive Fallback

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        hasStartedTransition = true
        self.transitionContext = transitionContext

        guard prepareHierarchy(using: transitionContext) else {
            finalize(completed: false)
            return
        }
        applyVisualState(progress: 0)
        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.22, y: 1.0),
            controlPoint2: CGPoint(x: 0.36, y: 1.0)
        )
        let animator = UIViewPropertyAnimator(
            duration: transitionDuration(using: transitionContext),
            timingParameters: timing
        )
        animator.addAnimations { [weak self] in
            self?.applyVisualState(progress: 1.0)
        }
        animator.addCompletion { [weak self] _ in
            guard let self else { return }
            let completed = !(self.transitionContext?.transitionWasCancelled ?? false)
            self.finalize(completed: completed)
        }
        settleAnimator = animator
        animator.startAnimation()
    }

    // MARK: - Visual Setup & Settlement

    private func prepareHierarchy(using transitionContext: UIViewControllerContextTransitioning) -> Bool {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view else {
            return false
        }

        let container = transitionContext.containerView
        let width = max(1, container.bounds.width)
        let toVC = transitionContext.viewController(forKey: .to)
        let toView = transitionContext.view(forKey: .to)

        self.fromView = fromView
        self.toView = toView
        self.containerWidth = width
        self.isOverFullScreen = (toView == nil)

        if let toView {
            let targetFrame: CGRect
            if let toVC {
                let finalFrame = transitionContext.finalFrame(for: toVC)
                targetFrame = finalFrame.isEmpty ? container.bounds : finalFrame
            } else {
                targetFrame = container.bounds
            }
            toView.transform = .identity
            toView.frame = targetFrame
            if toView.superview !== container {
                container.insertSubview(toView, belowSubview: fromView)
                didInsertToView = true
            } else {
                didInsertToView = false
            }
        } else {
            didInsertToView = false
        }

        let dim = UIView(frame: container.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = UIColor.black.withAlphaComponent(isOverFullScreen ? 0.26 : 0.22)
        dim.isUserInteractionEnabled = false
        container.insertSubview(dim, belowSubview: fromView)
        dimmingView = dim

        savedShadow = SavedShadow(
            masksToBounds: fromView.layer.masksToBounds,
            color: fromView.layer.shadowColor,
            opacity: fromView.layer.shadowOpacity,
            radius: fromView.layer.shadowRadius,
            offset: fromView.layer.shadowOffset,
            path: fromView.layer.shadowPath
        )

        fromView.layer.masksToBounds = false
        fromView.layer.shadowColor = UIColor.black.cgColor
        fromView.layer.shadowOpacity = 0.22
        fromView.layer.shadowRadius = 18
        fromView.layer.shadowOffset = CGSize(width: -4, height: 0)
        fromView.layer.shadowPath = UIBezierPath(rect: fromView.bounds).cgPath
        return true
    }

    private func applyVisualState(progress: CGFloat) {
        let p = min(max(0, progress), 1.0)
        fromView?.transform = CGAffineTransform(translationX: containerWidth * p, y: 0)
        toView?.transform = CGAffineTransform(translationX: -containerWidth * 0.25 * (1 - p), y: 0)
        dimmingView?.alpha = 1 - p
    }

    private func settleInteraction(shouldFinish: Bool, velocityX: CGFloat) {
        guard !isFinishing, !didComplete, let context = transitionContext else { return }
        isFinishing = true

        if shouldFinish {
            context.finishInteractiveTransition()
        } else {
            context.cancelInteractiveTransition()
        }

        let targetProgress: CGFloat = shouldFinish ? 1.0 : 0.0
        let remaining = abs(targetProgress - currentProgress)
        if remaining < 0.002 || UIAccessibility.isReduceMotionEnabled {
            applyVisualState(progress: targetProgress)
            finalize(completed: shouldFinish)
            return
        }

        let remainingPoints = remaining * containerWidth
        let duration: TimeInterval
        if shouldFinish && velocityX > 650 {
            duration = min(0.24, max(0.12, TimeInterval(remainingPoints / max(velocityX, 900))))
        } else {
            duration = min(0.28, max(0.15, TimeInterval(remaining) * 0.30))
        }

        let timing = UICubicTimingParameters(
            controlPoint1: CGPoint(x: 0.22, y: 1.0),
            controlPoint2: CGPoint(x: 0.36, y: 1.0)
        )
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
        animator.addAnimations { [weak self] in
            self?.applyVisualState(progress: targetProgress)
        }
        animator.addCompletion { [weak self] _ in
            self?.finalize(completed: shouldFinish)
        }
        settleAnimator = animator
        animator.startAnimation()
    }

    private func finalize(completed: Bool) {
        guard !didComplete else { return }
        didComplete = true
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        settleAnimator = nil

        dimmingView?.removeFromSuperview()
        dimmingView = nil

        if let fromView, let saved = savedShadow {
            fromView.layer.masksToBounds = saved.masksToBounds
            fromView.layer.shadowColor = saved.color
            fromView.layer.shadowOpacity = saved.opacity
            fromView.layer.shadowRadius = saved.radius
            fromView.layer.shadowOffset = saved.offset
            fromView.layer.shadowPath = saved.path
        }
        savedShadow = nil

        toView?.transform = .identity
        if !completed {
            fromView?.transform = .identity
            if didInsertToView {
                toView?.removeFromSuperview()
            }
        }

        let context = transitionContext
        transitionContext = nil
        onCompleted()
        context?.completeTransition(completed)
        if completed {
            fromView?.transform = .identity
        }
    }
}
