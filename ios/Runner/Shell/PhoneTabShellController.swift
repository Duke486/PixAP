import PixAPCore
import SwiftUI
import UIKit

/// Pure-Swift native root shell hosting all 5 tabs (`home`, `ranking`, `quickView`,
/// `search`, `more`) and native Novel presentation directly on `PixAPCore`.
///
/// 100% Apple native — zero Flutter, zero Dart, zero Rust.
class PhoneTabShellController: UITabBarController, UITabBarControllerDelegate {
    private let moreModel = MoreSettingsModel()
    private lazy var more = UIHostingController(
        rootView: MoreRootView(model: moreModel, pad: UIDevice.current.isPadOrMac)
    )
    private let homeFeed = HomeFeedViewController()
    private let rankingFeed = RankingViewController()
    private let quickViewFeed = QuickViewViewController()
    private let searchFeed = SearchViewController()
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
    private var reportedStartup = false
    private var demoCommentsTransition: PadBottomGlassSheetTransition?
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
        Task { [weak self] in
            guard let self else { return }
            let account = await PixAPRuntime.shared.auth.activeAccount()
            var avatarLocalPath: String?
            if let img = account?.userImage, !img.isEmpty {
                if let demoPath = DemoAssetBundle.filePath(for: img) {
                    avatarLocalPath = demoPath
                } else if let cached = PixAPRuntime.shared.imagePipeline.cachedFileURLIfPresent(for: img) {
                    avatarLocalPath = cached.path
                } else if let downloaded = try? await PixAPRuntime.shared.imagePipeline.fetchImageFileURL(for: img) {
                    avatarLocalPath = downloaded.path
                }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.moreModel.avatar != avatarLocalPath {
                    self.moreModel.avatar = avatarLocalPath
                }
                self.updateAccount(name: account?.name, avatarPath: avatarLocalPath, labels: labels)
            }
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
        add(PixAPNavigationBus.accountChanged) { [weak self] _ in
            self?.quickViewFeed.refreshForAccountChange()
            self?.updateAccountChrome()
        }

        add(PixAPNavigationBus.openUserProfile) { [weak self] note in
            guard let self, let userId = note.userInfo?["id"] as? Int, userId > 0 else { return }
            let profileVC = UserProfileViewController(
                userId: userId,
                initialName: note.userInfo?["name"] as? String,
                initialAvatarPath: note.userInfo?["avatarPath"] as? String,
                initialAvatarUrl: note.userInfo?["avatarUrl"] as? String,
                initialFollowed: note.userInfo?["isFollowed"] as? Bool
            )
            let nav = UINavigationController(rootViewController: profileVC)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            self.topMostPresenter().present(nav, animated: true)
        }

        add(PixAPNavigationBus.openArtworkById) { [weak self] note in
            guard let self, let artworkId = note.userInfo?["id"] as? Int, artworkId > 0 else { return }
            let card = ArtworkCardItem(
                id: artworkId,
                title: note.userInfo?["title"] as? String ?? "",
                authorName: note.userInfo?["authorName"] as? String ?? "",
                authorId: note.userInfo?["authorId"] as? Int ?? 0,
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
            self.topMostPresenter().present(pager, animated: true)
        }

        add(PixAPNavigationBus.openSearchResult) { [weak self] note in
            guard let self,
                  let word = note.userInfo?["word"] as? String,
                  !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let fromSearchTab = (self.selectedTab === self.destinations[3]) && (self.presentedViewController == nil)
            self.presentSearchResult(word: word, fromSearchTab: fromSearchTab)
        }

        add(PixAPNavigationBus.openSpotlight) { [weak self] note in
            guard let self, let item = note.userInfo?["item"] as? SpotlightItem else { return }
            let reader = SpotlightArticleViewController(spotlight: item)
            reader.modalPresentationStyle = .fullScreen
            self.topMostPresenter().present(reader, animated: true)
        }

        add(PixAPNavigationBus.openMangaFeed) { [weak self] _ in
            guard let self else { return }
            let vc = NativeMangaFeedViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            self.topMostPresenter().present(nav, animated: true)
        }

        add(PixAPNavigationBus.openJobs) { [weak self] _ in
            guard let self else { return }
            self.moreModel.selected = "jobs"
            self.moreModel.path = ["jobs"]
            self.select(4)
        }

        add(PixAPNavigationBus.openLogin) { [weak self] _ in
            self?.presentNativeLogin()
        }

        add(PixAPNavigationBus.openOOBE) { [weak self] _ in
            self?.presentNativeOOBE()
        }

        add(PixAPNavigationBus.openWebView) { [weak self] note in
            guard let self else { return }
            let url: URL?
            if let u = note.userInfo?["url"] as? URL {
                url = u
            } else if let s = note.userInfo?["url"] as? String {
                url = URL(string: s)
            } else {
                url = nil
            }
            guard let url else { return }
            let title = note.userInfo?["title"] as? String
            let isAuth = (note.userInfo?["isAuth"] as? Bool) == true
            self.presentNativeWebView(url: url, title: title, isAuth: isAuth)
        }

        add(PixAPNavigationBus.openImageSearch) { [weak self] note in
            guard let self else { return }
            let sourceArg = note.userInfo?["source"] as? String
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
            self.topMostPresenter().present(nav, animated: true)
        }

        add(PixAPNavigationBus.openNovel) { [weak self] note in
            guard let self else { return }
            let novelUrl = note.userInfo?["url"] as? String
            NovelPresenter.shared.present(from: self.topMostPresenter(), initialNovelURL: novelUrl)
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
                NativeCoreService.shared.invokeMethod("authCompleteOAuth", arguments: ["url": callbackUrl]) { _ in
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
        UISelectionFeedbackGenerator().selectionChanged()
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

    // MARK: - Simulator & Mac Debug DemoMode Visual Preview Harness

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    private func runSimulatorDemoPreviewIfNeeded() {
        guard !reportedStartup, view.window?.rootViewController === self else { return }
        reportedStartup = true
        NSLog("PixAP pure-native shell ready (zero FlutterEngine): %@, %ld destinations", String(describing: type(of: self)), tabs.count)

        guard UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled"),
              let preview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] else {
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            if ["home", "ranking", "quick", "search", "more", "quality", "theme", "shield", "data", "about"].contains(preview) {
                let targetIndex: Int
                switch preview {
                case "home": targetIndex = 0
                case "ranking": targetIndex = 1
                case "quick": targetIndex = 2
                case "search": targetIndex = 3
                default: targetIndex = 4
                }
                if targetIndex == 4 && preview != "more" {
                    self.moreModel.selected = preview
                    self.moreModel.path = [preview]
                }
                self.select(targetIndex)
                if preview == "search", ProcessInfo.processInfo.environment["PIXAP_DEMO_FOCUS"] == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        self.searchFeed.triggerEditingForDemo()
                    }
                }
            } else if preview == "spotlight" || preview == "spotlight_interview" {
                let isInterview = preview == "spotlight_interview"
                let item = SpotlightItem(
                    id: isInterview ? 2 : 1,
                    title: isInterview ? "创作者访谈 · 光影与叙事的构图秘诀" : "小心大灰狼！ - 小红帽插画特辑 -",
                    pureTitle: isInterview ? "光影与叙事的构图秘诀" : "小红帽插画特辑",
                    publishDate: "2026-12-01",
                    category: isInterview ? "interview" : "spotlight",
                    subcategoryLabel: isInterview ? "访谈" : "插画特辑",
                    thumbnailPath: isInterview ? "assets/demo/landscape-2.png" : "assets/demo/landscape-1.png",
                    thumbnailUrl: nil,
                    articleUrl: isInterview ? "https://www.pixivision.net/zh/a/2" : "https://www.pixivision.net/zh/a/1"
                )
                let reader = SpotlightArticleViewController(spotlight: item)
                reader.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(reader, animated: false)
            } else if preview == "detail" || preview == "detail_tall" {
                let isTall = preview == "detail_tall"
                let card = ArtworkCardItem(
                    id: isTall ? 3 : 2,
                    title: isTall ? "山间散步 · 1" : "海岸日记 · 1",
                    authorName: isTall ? "山野手记" : "小舟",
                    authorId: isTall ? 3 : 2,
                    imagePath: isTall ? "assets/demo/landscape-3.png" : "assets/demo/landscape-2.png",
                    imageUrl: nil,
                    width: isTall ? 800 : 900,
                    height: isTall ? 2600 : 900,
                    pageCount: isTall ? 3 : 1,
                    isBookmarked: false,
                    isAI: false,
                    isUgoira: false,
                    isMuted: false,
                    isNsfw: false,
                    tags: ["日常", "风景", "插画"]
                )
                let pager = ArtworkPagerViewController(
                    items: [card],
                    initialIndex: 0,
                    nsfwMode: "show",
                    zoomSource: nil
                )
                pager.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(pager, animated: false)
                if let scrollYStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_SCROLL"],
                   let scrollY = Double(scrollYStr) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        if let detailVC = (pager.children.first as? UIPageViewController)?.viewControllers?.first {
                            for sub in detailVC.view.subviews {
                                if let sv = sub as? UIScrollView, !sv.isHidden {
                                    sv.setContentOffset(CGPoint(x: 0, y: scrollY), animated: false)
                                    detailVC.view.setNeedsLayout()
                                    detailVC.view.layoutIfNeeded()
                                }
                            }
                        }
                    }
                }
            } else if preview == "datepicker" {
                self.select(1)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.rankingFeed.presentDatePicker()
                }
            } else if preview == "search_detail" {
                self.select(3)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    self.searchFeed.selectTagForDemo("日常")
                }
            } else if preview == "reverse_search" || preview == "reverse_search_results" {
                let vc = ReverseImageSearchViewController(initialSource: .none)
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
                self.topMostPresenter().present(nav, animated: false)
                if preview == "reverse_search_results" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vc.triggerDemoPreviewSearch()
                    }
                }
            } else if preview == "history" || preview == "jobs" || preview == "board" {
                self.moreModel.selected = preview
                self.select(4)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.moreModel.path = [preview]
                }
            } else if preview == "manga" {
                let vc = NativeMangaFeedViewController()
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: false)
            } else if preview == "search_result" || preview == "search_artists" {
                let vc = SearchResultViewController(word: "風景")
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: false)
                if preview == "search_artists" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vc.selectDemoTab(1)
                    }
                }
            } else if preview == "quick_following" || preview == "quick_watchlist" {
                self.select(2)
                let subIndex = preview == "quick_watchlist" ? 2 : 3
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.quickViewFeed.selectDemoSubTab(subIndex)
                }
            } else if preview == "comments" {
                let commentsVC = ArtworkCommentsSheetController(
                    artworkID: 1,
                    translationContext: .none
                )
                let nav = UINavigationController(rootViewController: commentsVC)
                nav.view.backgroundColor = .clear
                if UIDevice.current.isPadOrMac {
                    let transition = PadBottomGlassSheetTransition(preferredWidth: 520)
                    self.demoCommentsTransition = transition
                    nav.modalPresentationStyle = .custom
                    nav.transitioningDelegate = transition
                } else {
                    nav.modalPresentationStyle = .pageSheet
                    if let sheet = nav.sheetPresentationController {
                        sheet.detents = [.medium(), .large()]
                        sheet.prefersGrabberVisible = true
                        sheet.prefersScrollingExpandsWhenScrolledToEdge = true
                        sheet.preferredCornerRadius = 28
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.topMostPresenter().present(nav, animated: false)
                }
            } else if preview == "profile" {
                let vc = UserProfileViewController(userId: 2)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                self.topMostPresenter().present(nav, animated: false)
            } else if preview == "login" {
                self.presentNativeLogin()
            } else if preview == "oobe" {
                self.presentNativeOOBE()
            } else if preview == "novel" {
                NovelPresenter.shared.present(from: self.topMostPresenter())
            } else if preview == "novel_reader" {
                NovelPresenter.shared.presentReader(novelId: 101, preloadedNovel: nil, from: self.topMostPresenter())
            } else if preview == "novel_series" {
                NovelPresenter.shared.presentSeries(seriesId: 201, from: self.topMostPresenter())
            }

            if ProcessInfo.processInfo.environment["PIXAP_DEMO_NARROW"] == "1",
               let limits = self.view.window?.windowScene?.sizeRestrictions {
                limits.minimumSize = CGSize(width: 320, height: 480)
                limits.maximumSize = CGSize(width: 560, height: 1200)
            }
            if let direction = ProcessInfo.processInfo.environment["PIXAP_DEMO_ORIENTATION"] {
                self.view.window?.windowScene?.requestGeometryUpdate(.iOS(
                    interfaceOrientations: direction == "landscape" ? .landscapeRight : .portrait
                ))
            }

            #if targetEnvironment(macCatalyst) && DEBUG
            if let snapshotName = ProcessInfo.processInfo.environment["PIXAP_DEMO_SNAPSHOT_NAME"],
               !snapshotName.isEmpty,
               UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                    let activeWindow = self?.view.window
                        ?? UIApplication.shared.connectedScenes
                            .compactMap { $0 as? UIWindowScene }
                            .flatMap(\.windows)
                            .first(where: \.isKeyWindow)
                        ?? UIApplication.shared.connectedScenes
                            .compactMap { $0 as? UIWindowScene }
                            .flatMap(\.windows)
                            .first
                    guard UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled"),
                          let win = activeWindow,
                          win.bounds.width > 0, win.bounds.height > 0 else {
                        exit(0)
                    }
                    let renderer = UIGraphicsImageRenderer(bounds: win.bounds)
                    let image = renderer.image { _ in
                        win.drawHierarchy(in: win.bounds, afterScreenUpdates: true)
                    }
                    if let png = image.pngData() {
                        let payload = "PIXAP_DEMO_PNG_BEGIN\n" + png.base64EncodedString() + "\nPIXAP_DEMO_PNG_END\n"
                        if let data = payload.data(using: .utf8) {
                            FileHandle.standardOutput.write(data)
                        }
                    }
                    fflush(stdout)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        exit(0)
                    }
                }
            }
            #endif
        }
    }
    #endif
}
