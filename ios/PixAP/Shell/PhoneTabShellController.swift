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
        return nav
    }()
    private var destinations: [UITab] = []
    private var didCheckInitialOOBE = false
    private var navObservers: [NSObjectProtocol] = []
    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    var reportedStartup = false
    var demoCommentsTransition: PadBottomGlassSheetTransition?
    #endif
    private(set) var chromeVisible = true
    var usesFloatingRail: Bool { false }

    init() {
        super.init(nibName: nil, bundle: nil)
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
        topMostPresenter().present(nav, animated: true)
    }

    func presentNativeLogin() {
        let presenter = topMostPresenter()
        let vc = NativeLoginViewController { [weak self, weak presenter] in
            presenter?.dismiss(animated: true)
            self?.quickViewFeed.refreshForAccountChange()
            self?.updateAccountChrome()
        }
        presenter.present(vc, animated: true)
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
                    self?.quickViewFeed.refreshForAccountChange()
                    self?.updateAccountChrome()
                }
            } : nil
        )
        let nav = UINavigationController(rootViewController: webVC)
        nav.modalPresentationStyle = .pageSheet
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
