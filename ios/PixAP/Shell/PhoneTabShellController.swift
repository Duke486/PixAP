import PixAPCore
import SwiftUI
import UIKit

/// Pure-Swift native root shell hosting all 5 tabs (`home`, `ranking`, `quickView`,
/// `search`, `more`) and native Novel presentation directly on `PixAPCore`.
///
/// 100% Apple native — zero Flutter, zero Dart, zero Rust.
class PhoneTabShellController: UITabBarController, UITabBarControllerDelegate {
    let moreModel = MoreSettingsModel()
    private lazy var more = UIHostingController(
        rootView: MoreRootView(model: moreModel, pad: UIDevice.current.isPadOrMac)
    )
    private let homeFeed = HomeFeedViewController()
    let rankingFeed = RankingViewController()
    let quickViewFeed = QuickViewViewController()
    let searchFeed = SearchViewController()
    private lazy var searchNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: searchFeed)
        nav.navigationBar.prefersLargeTitles = true
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        return nav
    }()
    private var destinations: [UITab] = []
    private var didCheckInitialOOBE = false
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
        homeFeed.onRequestLogin = { [weak self] in
            self?.presentNativeLogin()
        }
        rankingFeed.onRequestLogin = { [weak self] in
            self?.presentNativeLogin()
        }
        quickViewFeed.onRequestLogin = { [weak self] in
            self?.presentNativeLogin()
        }
        delegate = self
        mode = .tabBar
        tabBarMinimizeBehavior = .automatic

        let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
        let labels = PixAPL10n.tabLabels(language: PixAPRuntime.shared.settings.language)
        let rootVCs: [UIViewController] = [homeFeed, rankingFeed, quickViewFeed, searchNav, more]

        for (index, symbol) in symbols.enumerated() {
            let vc = rootVCs[index]
            let title = labels.indices.contains(index) ? labels[index] : ""
            let provider: (UITab) -> UIViewController = { _ in vc }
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
        prominentTabIdentifier = destinations[3].identifier

        let initialIndex = min(max(0, PixAPRuntime.shared.settings.welcomeTabIndex), destinations.count - 1)
        selectedTab = destinations[initialIndex]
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
        if !didCheckInitialOOBE {
            didCheckInitialOOBE = true
            let runtime = PixAPRuntime.shared
            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            let hasDemoPreview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil
            #else
            let hasDemoPreview = false
            #endif
            if !runtime.isDemoMode && !hasDemoPreview && !runtime.settings.guideCompleted {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.presentNativeOOBE()
                }
            }
        }
        checkForStartupUpdateIfNeeded()
    }

    // 用户决策：启动时静默拉取最新 Release 对比版本，发现更新且未被用户跳过时弹窗提供「前往 GitHub 下载 / 跳过此版本 / 稍后」。
    func checkForStartupUpdateIfNeeded() {
        guard !didCheckStartupUpdate else { return }
        didCheckStartupUpdate = true
        let runtime = PixAPRuntime.shared
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        let hasDemoPreview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil
        #else
        let hasDemoPreview = false
        #endif
        guard !runtime.isDemoMode, !hasDemoPreview, runtime.settings.guideCompleted else { return }
        guard let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !currentVersion.isEmpty else { return }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, self.view.window != nil else { return }
            guard let info = try? await UpdateClient.check(currentVersion: currentVersion) else { return }
            guard info.hasUpdate else { return }
            guard runtime.settings.ignoreUpdateVersion != info.version else { return }
            self.moreModel.hasNewVersion = true
            self.moreModel.latestReleaseURL = info.htmlURL
            self.presentStartupUpdateAlert(info: info)
        }
    }

    private func presentStartupUpdateAlert(info: ReleaseUpdateInfo) {
        let presenter = topMostPresenter()
        guard !(presenter is UIAlertController) else { return }
        let notes = info.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let preview: String
        if notes.isEmpty {
            preview = "PixAP \(info.tagName) 已发布，可前往 GitHub 下载最新安装包。"
        } else if notes.count > 260 {
            preview = String(notes.prefix(260)) + "…"
        } else {
            preview = notes
        }
        let alert = UIAlertController(
            title: "发现新版本 \(info.tagName)",
            message: preview,
            preferredStyle: .alert
        )
        let downloadAction = UIAlertAction(title: "前往 GitHub 下载", style: .default) { _ in
            if let url = URL(string: info.htmlURL) {
                UIApplication.shared.open(url)
            }
        }
        alert.addAction(downloadAction)
        alert.addAction(UIAlertAction(title: "跳过此版本", style: .default) { [weak self] _ in
            PixAPRuntime.shared.settings.ignoreUpdateVersion = info.version
            self?.moreModel.hasNewVersion = false
        })
        alert.addAction(UIAlertAction(title: "稍后", style: .cancel))
        alert.preferredAction = downloadAction
        presenter.present(alert, animated: true)
    }

    // MARK: - Settings & Account Sync

    func applySettingsFromCore() {
        let settings = PixAPRuntime.shared.settings
        let labels = PixAPL10n.tabLabels(language: settings.language)
        for (tab, title) in zip(destinations, labels) where tab.title != title {
            tab.title = title
        }

        let rgb = UInt32(truncatingIfNeeded: settings.seedColorARGB)
        view.tintColor = UIColor(
            red: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )

        let appearance: UIUserInterfaceStyle
        switch settings.themeMode {
        case 1: appearance = .light
        case 2: appearance = .dark
        default: appearance = .unspecified
        }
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
            self?.quickViewFeed.refreshForAccountChange()
            self?.updateAccountChrome()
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
            topMostPresenter().present(nav, animated: true)

        case .artwork(let artworkId, let title, let authorName, let authorId):
            guard artworkId > 0 else { return }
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
            topMostPresenter().present(pager, animated: true)

        case .searchResult(let word):
            guard !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let fromSearchTab = (selectedTab === destinations[3]) && (presentedViewController == nil)
            presentSearchResult(word: word, fromSearchTab: fromSearchTab)

        case .spotlight(let item):
            let reader = SpotlightArticleViewController(spotlight: item)
            reader.modalPresentationStyle = .fullScreen
            topMostPresenter().present(reader, animated: true)

        case .mangaFeed:
            let vc = NativeMangaFeedViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            topMostPresenter().present(nav, animated: true)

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
            topMostPresenter().present(nav, animated: true)

        case .novel(let novelUrl):
            NovelPresenter.shared.present(from: topMostPresenter(), initialNovelURL: novelUrl)
        }
    }

    // MARK: - Presenters

    private func presentSearchResult(word: String, fromSearchTab: Bool) {
        let vc = SearchResultViewController(word: word)
        if fromSearchTab {
            vc.onEditQuery = { [weak self] currentWord in
                guard let self else { return }
                self.selectedTab = self.destinations[3]
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.searchFeed.activateSearch(prefill: currentWord)
                }
            }
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        topMostPresenter().present(nav, animated: true)
    }

    func presentNativeLogin() {
        presentWhenReady { [weak self] presenter in
            guard let self else { return }
            if presenter is NativeLoginViewController { return }
            let vc = NativeLoginViewController { [weak self, weak presenter] in
                presenter?.dismiss(animated: true)
                self?.homeFeed.refreshForAccountChange()
                self?.rankingFeed.refreshForAccountChange()
                self?.quickViewFeed.refreshForAccountChange()
                self?.updateAccountChrome()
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
        if presenter.isBeingDismissed || presenter.isBeingPresented {
            guard attempt < 20 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.presentWhenReady(attempt: attempt + 1, action)
            }
            return
        }
        action(presenter)
    }

    func presentNativeOOBE() {
        let presenter = topMostPresenter()
        let vc = NativeOOBEViewController { [weak self, weak presenter] in
            presenter?.dismiss(animated: true)
            self?.applySettingsFromCore()
        }
        presenter.present(vc, animated: true)
    }

    private func presentNativeWebView(url: URL, title: String?, isAuth: Bool) {
        let presenter = topMostPresenter()
        let usesCompat = PixAPRuntime.shared.settings.oauthNetworkMode.usesCompatibleConnection
        let webVC = NativeWebViewController(
            url: url,
            title: title,
            isAuthFlow: isAuth,
            usesCompatibleConnection: usesCompat,
            onAuthCallback: isAuth ? { [weak self] callbackUrl in
                Task { @MainActor [weak self] in
                    _ = await NativeCoreService.shared.completeOAuth(callbackURL: callbackUrl)
                    self?.homeFeed.refreshForAccountChange()
                    self?.rankingFeed.refreshForAccountChange()
                    self?.quickViewFeed.refreshForAccountChange()
                    self?.updateAccountChrome()
                }
            } : nil
        )
        let nav = UINavigationController(rootViewController: webVC)
        nav.modalPresentationStyle = .pageSheet
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        presenter.present(nav, animated: true)
    }

    func topMostPresenter() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    // MARK: - Chrome & Rail Layout

    func refreshNavigation(animated: Bool) {
        let hidden = !chromeVisible || usesFloatingRail
        if isTabBarHidden != hidden {
            setTabBarHidden(hidden, animated: animated)
        }
    }

    func reserveRailSpace(_ width: CGFloat) {
        if moreModel.wide != usesFloatingRail { moreModel.wide = usesFloatingRail }
        if moreModel.railInset != width { moreModel.railInset = width }
        if homeFeed.railInset != width { homeFeed.railInset = width }
        if rankingFeed.railInset != width { rankingFeed.railInset = width }
        if quickViewFeed.railInset != width { quickViewFeed.railInset = width }
        if searchFeed.railInset != width { searchFeed.railInset = width }
    }

    // MARK: - Tab Selection

    func select(_ index: Int) {
        guard destinations.indices.contains(index) else { return }
        let tab = destinations[index]
        if selectedTab === tab {
            handleReselect(index: index)
        } else {
            selectedTab = tab
        }
    }

    private func handleReselect(index: Int) {
        switch index {
        case 0: homeFeed.scrollToTop()
        case 1: rankingFeed.scrollToTop()
        case 2: quickViewFeed.scrollToTop()
        case 3: searchFeed.scrollToTop()
        case 4: moreModel.popToRoot()
        default: break
        }
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard let index = destinations.firstIndex(of: tab) else { return false }
        PixAPHaptics.selection()
        if selectedTab === tab {
            handleReselect(index: index)
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        // Pure-Swift tab views stay mounted natively; no Dart synchronization needed.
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
        moreModel.selected = "quality"
        moreModel.path = ["quality"]
        select(4)
    }

    @objc func refreshActiveTabCommand() {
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
    func enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: Bool = true) {
        let coordinator: PixAPEdgeSwipeBackCoordinator
        if let existing = objc_getAssociatedObject(self, &PixAPEdgeSwipeBackKeys.coordinator) as? PixAPEdgeSwipeBackCoordinator {
            coordinator = existing
        } else {
            coordinator = PixAPEdgeSwipeBackCoordinator(host: self, allowModalRootEdgeDismiss: allowModalRootEdgeDismiss)
            objc_setAssociatedObject(
                self,
                &PixAPEdgeSwipeBackKeys.coordinator,
                coordinator,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
        coordinator.allowModalRootEdgeDismiss = allowModalRootEdgeDismiss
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

    private lazy var modalEdgePan: UIScreenEdgePanGestureRecognizer = {
        let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleModalEdgePan(_:)))
        gesture.edges = .left
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delegate = self
        return gesture
    }()

    private var activeInteraction: UIPercentDrivenInteractiveTransition?
    private var didStartInteractiveTransition = false
    private weak var savedTransitioningDelegate: UIViewControllerTransitioningDelegate?

    var isInteracting: Bool {
        activeInteraction != nil
            || modalEdgePan.state == .began
            || modalEdgePan.state == .changed
    }

    init(host: UIViewController, allowModalRootEdgeDismiss: Bool) {
        self.hostViewController = host
        self.allowModalRootEdgeDismiss = allowModalRootEdgeDismiss
        super.init()
    }

    func attach(to host: UIViewController) {
        hostViewController = host
        if let nav = host as? UINavigationController,
           let pop = nav.interactivePopGestureRecognizer {
            pop.isEnabled = true
            pop.delegate = self
        }
        if allowModalRootEdgeDismiss, modalEdgePan.view !== host.view {
            modalEdgePan.view?.removeGestureRecognizer(modalEdgePan)
            host.view.addGestureRecognizer(modalEdgePan)
        } else if !allowModalRootEdgeDismiss, modalEdgePan.view != nil {
            modalEdgePan.view?.removeGestureRecognizer(modalEdgePan)
        }
    }

    private func shouldBeginNavigationPop(for nav: UINavigationController) -> Bool {
        nav.viewControllers.count > 1
            && nav.transitionCoordinator == nil
            && nav.presentedViewController == nil
            && !nav.isBeingDismissed
            && !nav.isBeingPresented
            && activeInteraction == nil
    }

    private func canBeginModalEdgeDismiss(for host: UIViewController) -> Bool {
        guard allowModalRootEdgeDismiss else { return false }
        if let nav = host as? UINavigationController {
            guard nav.viewControllers.count == 1 else { return false }
        } else {
            guard host.navigationController == nil else { return false }
        }
        guard host.presentingViewController != nil,
              host.presentedViewController == nil,
              host.transitionCoordinator == nil,
              !host.isBeingDismissed,
              !host.isBeingPresented,
              host.preferredTransition == nil,
              host.transitioningDelegate == nil || host.transitioningDelegate === self,
              activeInteraction == nil else {
            return false
        }
        return host.modalPresentationStyle == .fullScreen
            || host.modalPresentationStyle == .overFullScreen
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let host = hostViewController else { return false }
        if let nav = host as? UINavigationController,
           gestureRecognizer === nav.interactivePopGestureRecognizer {
            return shouldBeginNavigationPop(for: nav)
        }
        if gestureRecognizer === modalEdgePan {
            return canBeginModalEdgeDismiss(for: host)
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
        if gestureRecognizer === modalEdgePan {
            guard canBeginModalEdgeDismiss(for: host) else { return false }
            return otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        return false
    }

    // MARK: - Modal Root Left-Edge Interactive Dismiss

    @objc private func handleModalEdgePan(_ pan: UIScreenEdgePanGestureRecognizer) {
        guard let host = hostViewController else { return }
        let referenceView = host.view.window ?? host.view.superview ?? host.view!
        let width = max(1, host.view.bounds.width)
        let translation = pan.translation(in: referenceView)
        let velocity = pan.velocity(in: referenceView)
        let dx = max(0, translation.x)
        let progress = min(max(0, dx / width), 0.999)

        switch pan.state {
        case .began:
            guard canBeginModalEdgeDismiss(for: host) else { return }
            let interaction = UIPercentDrivenInteractiveTransition()
            interaction.completionCurve = .easeOut
            activeInteraction = interaction
            didStartInteractiveTransition = false
            savedTransitioningDelegate = host.transitioningDelegate
            host.transitioningDelegate = self
            host.dismiss(animated: true)

        case .changed:
            activeInteraction?.update(progress)

        case .ended, .cancelled, .failed:
            guard let interaction = activeInteraction else { return }
            if !didStartInteractiveTransition {
                restoreTransitioningDelegate(on: host)
                activeInteraction = nil
                return
            }
            let shouldFinish = pan.state == .ended && (dx > width * 0.28 || velocity.x > 650)
            if shouldFinish {
                let speed = velocity.x > 650 ? min(2.2, max(1.1, velocity.x / 520)) : 1.15
                interaction.completionSpeed = speed
                interaction.finish()
            } else {
                interaction.completionSpeed = max(0.7, min(1.0, 1.0 - progress * 0.25))
                interaction.cancel()
            }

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
        guard activeInteraction != nil else { return nil }
        didStartInteractiveTransition = true
        return PixAPHorizontalSlideDismissAnimator { [weak self, weak dismissed] in
            guard let self else { return }
            self.restoreTransitioningDelegate(on: dismissed ?? self.hostViewController)
            self.activeInteraction = nil
            self.didStartInteractiveTransition = false
        }
    }

    func interactionControllerForDismissal(
        using animator: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        guard let interaction = activeInteraction else { return nil }
        didStartInteractiveTransition = true
        return interaction
    }
}

private final class PixAPHorizontalSlideDismissAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let onFinished: () -> Void

    init(onFinished: @escaping () -> Void) {
        self.onFinished = onFinished
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.30
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view else {
            onFinished()
            transitionContext.completeTransition(false)
            return
        }

        let container = transitionContext.containerView
        let width = max(1, container.bounds.width)
        let toVC = transitionContext.viewController(forKey: .to)
        let toView = transitionContext.view(forKey: .to)
        let isOverFullScreen = (toView == nil)
        let didInsertToView: Bool

        if let toView {
            let targetFrame: CGRect
            if let toVC {
                let finalFrame = transitionContext.finalFrame(for: toVC)
                targetFrame = finalFrame.isEmpty ? container.bounds : finalFrame
            } else {
                targetFrame = container.bounds
            }
            toView.frame = targetFrame
            if toView.superview !== container {
                container.insertSubview(toView, belowSubview: fromView)
                didInsertToView = true
            } else {
                didInsertToView = false
            }
            toView.layoutIfNeeded()
            toView.transform = CGAffineTransform(translationX: -width * 0.25, y: 0)
        } else {
            didInsertToView = false
        }

        let dimmingView = UIView(frame: container.bounds)
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(isOverFullScreen ? 0.26 : 0.22)
        dimmingView.isUserInteractionEnabled = false
        container.insertSubview(dimmingView, belowSubview: fromView)

        let savedMasksToBounds = fromView.layer.masksToBounds
        let savedShadowColor = fromView.layer.shadowColor
        let savedShadowOpacity = fromView.layer.shadowOpacity
        let savedShadowRadius = fromView.layer.shadowRadius
        let savedShadowOffset = fromView.layer.shadowOffset
        let savedShadowPath = fromView.layer.shadowPath

        fromView.layer.masksToBounds = false
        fromView.layer.shadowColor = UIColor.black.cgColor
        fromView.layer.shadowOpacity = 0.22
        fromView.layer.shadowRadius = 18
        fromView.layer.shadowOffset = CGSize(width: -4, height: 0)
        fromView.layer.shadowPath = UIBezierPath(rect: fromView.bounds).cgPath

        let duration = transitionDuration(using: transitionContext)
        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [.curveLinear],
            animations: {
                fromView.transform = CGAffineTransform(translationX: width, y: 0)
                toView?.transform = .identity
                dimmingView.alpha = 0
            },
            completion: { _ in
                let cancelled = transitionContext.transitionWasCancelled
                dimmingView.removeFromSuperview()

                fromView.layer.masksToBounds = savedMasksToBounds
                fromView.layer.shadowColor = savedShadowColor
                fromView.layer.shadowOpacity = savedShadowOpacity
                fromView.layer.shadowRadius = savedShadowRadius
                fromView.layer.shadowOffset = savedShadowOffset
                fromView.layer.shadowPath = savedShadowPath

                toView?.transform = .identity
                if cancelled {
                    fromView.transform = .identity
                    if didInsertToView {
                        toView?.removeFromSuperview()
                    }
                }

                self.onFinished()
                transitionContext.completeTransition(!cancelled)
                if !cancelled {
                    fromView.transform = .identity
                }
            }
        )
    }
}
