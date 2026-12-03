import SwiftUI
import Flutter
import UIKit

/// Each tab owns its navigation controller. The selected tab hosts the same
/// Flutter controller, including the engine, raster surface and Dart state.
class PhoneTabShellController: UITabBarController, UITabBarControllerDelegate {
    let flutter: FlutterViewController
    let channel: FlutterMethodChannel
    private let moreModel: MoreSettingsModel
    private lazy var more = UIHostingController(rootView: MoreRootView(model: moreModel, pad: UIDevice.current.userInterfaceIdiom == .pad))
    private let homeFeed: HomeFeedViewController
    private let rankingFeed: RankingViewController
    private let quickViewFeed: QuickViewViewController
    private let searchFeed: SearchViewController
    private var lastAccountKey: String?
    private lazy var searchNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: searchFeed)
        nav.navigationBar.prefersLargeTitles = true
        return nav
    }()
    private var destinations: [UITab] = []
    private var hosts: [FlutterContentViewController] = []
    private var routeID: Int?
    private weak var activeChromeNav: UINavigationController?
    #if targetEnvironment(simulator)
    private var reportedStartup = false
    private var demoCommentsTransition: PadBottomGlassSheetTransition?
    #endif
    private(set) var chromeVisible = false
    var usesFloatingRail: Bool { false }

    init(flutter: FlutterViewController) {
        self.flutter = flutter
        flutter.isViewOpaque = false
        NativeArtworkImageLoader.shared.configure(messenger: flutter.binaryMessenger)
        moreModel = MoreSettingsModel(flutter.binaryMessenger)
        homeFeed = HomeFeedViewController(messenger: flutter.binaryMessenger)
        rankingFeed = RankingViewController(messenger: flutter.binaryMessenger)
        quickViewFeed = QuickViewViewController(messenger: flutter.binaryMessenger)
        searchFeed = SearchViewController(messenger: flutter.binaryMessenger)
        channel = FlutterMethodChannel(name: "pixez/rootShell", binaryMessenger: flutter.binaryMessenger)
        super.init(nibName: nil, bundle: nil)
        homeFeed.onContentReady = { [weak self] in self?.updateNativeTabs() }
        rankingFeed.onContentReady = { [weak self] in self?.updateNativeTabs() }
        searchFeed.onContentReady = { [weak self] in self?.updateNativeTabs() }
        quickViewFeed.onRequestLogin = { [weak self] in
            self?.presentNativeLogin()
        }
        delegate = self
        mode = .tabBar
        tabBarMinimizeBehavior = .automatic
        let symbols = ["house", "chart.bar", "heart", "magnifyingglass", "ellipsis"]
        for (index, symbol) in symbols.enumerated() {
            let host = FlutterContentViewController()
            hosts.append(host)
            let nav = UINavigationController(rootViewController: host)
            nav.setNavigationBarHidden(true, animated: false)
            let provider: (UITab) -> UIViewController = { _ in nav }
            let tab: UITab
            if index == 3 {
                let search = UISearchTab(viewControllerProvider: provider)
                search.automaticallyActivatesSearch = false
                tab = search
            } else {
                tab = UITab(title: "", image: UIImage(systemName: symbol), identifier: symbol,
                            viewControllerProvider: provider)
            }
            destinations.append(tab)
        }
        tabs = [0, 1, 2, 4, 3].map { destinations[$0] }
        prominentTabIdentifier = destinations[3].identifier
        selectedTab = destinations[0]
        setTabBarHidden(true, animated: false)
        let toolbar = FlutterMethodChannel(name: "pixez/contentChrome", binaryMessenger: flutter.binaryMessenger)
        toolbar.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            if call.method == "clear" {
                if self.routeID == call.arguments as? Int {
                    self.routeID = nil
                    let nav = self.activeChromeNav ?? (self.selectedViewController as? UINavigationController)
                    self.activeChromeNav = nil
                    nav?.setNavigationBarHidden(true, animated: true)
                }
            } else if call.method == "set", let args = call.arguments as? [String: Any],
                      let id = args["id"] as? Int,
                      let nav = self.selectedViewController as? UINavigationController,
                      let host = nav.topViewController as? FlutterContentViewController {
                if let previousNav = self.activeChromeNav, previousNav !== nav {
                    previousNav.setNavigationBarHidden(true, animated: false)
                }
                self.routeID = id
                self.activeChromeNav = nav
                let events = FlutterMethodChannel(name: "pixez/contentChrome/\(id)", binaryMessenger: self.flutter.binaryMessenger)
                let back = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"),
                    primaryAction: UIAction { _ in events.invokeMethod("back", arguments: nil) })
                back.accessibilityLabel = args["back"] as? String
                let item = host.navigationItem
                item.title = args["title"] as? String
                item.leftBarButtonItem = back
                let actions = args["actions"] as? [[String: String]] ?? []
                item.rightBarButtonItems = actions.enumerated().reversed().map { index, spec in
                    let bar = UIBarButtonItem(image: UIImage(systemName: spec["symbol"] ?? "ellipsis"),
                        primaryAction: UIAction { _ in events.invokeMethod("action", arguments: index) })
                    bar.accessibilityLabel = spec["label"]
                    if let alternate = spec["alternate"] {
                        bar.menu = UIMenu(children: [UIAction(title: alternate) { _ in
                            events.invokeMethod("alternate", arguments: index)
                        }])
                    }
                    return bar
                }
                nav.setNavigationBarHidden(false, animated: true)
            } else { result(FlutterMethodNotImplemented); return }
            result(nil)
        }
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(nil); return }
            switch call.method {
            case "configure":
                guard let args = call.arguments as? [String: Any],
                      let titles = args["labels"] as? [String], titles.count == self.destinations.count,
                      let index = args["index"] as? Int, self.hosts.indices.contains(index)
                else { result(FlutterError(code: "invalid_shell_state", message: nil, details: nil)); return }
                for (tab, title) in zip(self.destinations, titles) where tab.title != title { tab.title = title }
                if let tint = args["tint"] as? NSNumber {
                    let rgb = tint.uint32Value
                    self.view.tintColor = UIColor(red: CGFloat(rgb >> 16 & 255) / 255,
                        green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
                }
                let appearance: UIUserInterfaceStyle
                switch args["appearance"] as? String {
                case "dark": appearance = .dark
                case "light": appearance = .light
                default: appearance = .unspecified
                }
                self.view.window?.overrideUserInterfaceStyle = appearance
                self.select(index)
                self.setChromeVisible(args["visible"] as? Bool == true)
                self.updateAccount(args)
                let nextAccountKey = args["account"] as? String ?? ""
                if self.lastAccountKey != nil && self.lastAccountKey != nextAccountKey {
                    self.quickViewFeed.refreshForAccountChange()
                }
                self.lastAccountKey = nextAccountKey
                if self.moreModel.avatar != args["avatar"] as? String { self.moreModel.avatar = args["avatar"] as? String }
                self.updateNativeTabs()
                #if targetEnvironment(simulator)
                if !self.reportedStartup, self.chromeVisible, self.view.window?.rootViewController === self,
                   self.flutter.parent === self.hosts[index] {
                    self.reportedStartup = true
                    if UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled"),
                       let preview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] {
                        DispatchQueue.main.async {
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
                                self.channel.invokeMethod("select", arguments: targetIndex)
                                if preview == "search", ProcessInfo.processInfo.environment["PIXAP_DEMO_FOCUS"] == "1" {
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                        self.searchFeed.perform(NSSelectorFromString("handleEditingDidBegin"))
                                    }
                                }
                            } else if preview == "spotlight" {
                                let item = SpotlightItem(
                                    id: 1,
                                    title: "小心大灰狼！ - 小红帽插画特辑 -",
                                    pureTitle: "小红帽插画特辑",
                                    publishDate: "2026-12-01",
                                    category: "spotlight",
                                    subcategoryLabel: "插画特辑",
                                    thumbnailPath: "assets/demo/landscape-1.png",
                                    thumbnailUrl: nil,
                                    articleUrl: "https://www.pixivision.net/zh/a/1"
                                )
                                let reader = SpotlightArticleViewController(
                                    spotlight: item,
                                    messenger: self.flutter.binaryMessenger
                                )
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
                                    messenger: self.flutter.binaryMessenger,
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
                                self.channel.invokeMethod("select", arguments: 1)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                                    self.rankingFeed.channel.invokeMethod("pickDate", arguments: nil)
                                }
                            } else if preview == "search_detail" {
                                let ch = FlutterMethodChannel(name: "pixez/searchFeed", binaryMessenger: self.flutter.binaryMessenger)
                                self.select(3)
                                self.channel.invokeMethod("select", arguments: 3)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                    ch.invokeMethod("selectTag", arguments: "日常")
                                }
                            } else if preview == "reverse_search" || preview == "reverse_search_results" {
                                let vc = ReverseImageSearchViewController(
                                    messenger: self.flutter.binaryMessenger,
                                    initialSource: .none
                                )
                                let nav = UINavigationController(rootViewController: vc)
                                if UIDevice.current.userInterfaceIdiom == .pad {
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
                                self.channel.invokeMethod("select", arguments: 4)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    self.moreModel.path = [preview]
                                }
                            } else if preview == "manga" {
                                let vc = NativeMangaFeedViewController(messenger: self.flutter.binaryMessenger)
                                let nav = UINavigationController(rootViewController: vc)
                                nav.setNavigationBarHidden(true, animated: false)
                                nav.modalPresentationStyle = .fullScreen
                                self.topMostPresenter().present(nav, animated: false)
                            } else if preview == "search_result" || preview == "search_artists" {
                                let vc = SearchResultViewController(word: "風景", messenger: self.flutter.binaryMessenger)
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
                                self.channel.invokeMethod("select", arguments: 2)
                                let subIndex = preview == "quick_watchlist" ? 2 : 3
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    self.quickViewFeed.selectDemoSubTab(subIndex)
                                }
                            } else if preview == "comments" {
                                let detailChannel = FlutterMethodChannel(
                                    name: "pixez/artworkDetail",
                                    binaryMessenger: self.flutter.binaryMessenger
                                )
                                let commentsVC = ArtworkCommentsSheetController(
                                    artworkID: 1,
                                    channel: detailChannel,
                                    translationContext: .none
                                )
                                let nav = UINavigationController(rootViewController: commentsVC)
                                nav.view.backgroundColor = .clear
                                if UIDevice.current.userInterfaceIdiom == .pad {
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
                                let vc = UserProfileViewController(
                                    userId: 2,
                                    messenger: self.flutter.binaryMessenger
                                )
                                let nav = UINavigationController(rootViewController: vc)
                                nav.setNavigationBarHidden(true, animated: false)
                                nav.modalPresentationStyle = .overFullScreen
                                self.topMostPresenter().present(nav, animated: false)
                            } else if preview == "login" {
                                self.presentNativeLogin()
                            } else if preview == "oobe" {
                                self.presentNativeOOBE()
                            }
                            if ProcessInfo.processInfo.environment["PIXAP_DEMO_NARROW"] == "1",
                               let limits = self.view.window?.windowScene?.sizeRestrictions {
                                limits.minimumSize = CGSize(width: 320, height: 480)
                                limits.maximumSize = CGSize(width: 560, height: 1200)
                            }
                            if let direction = ProcessInfo.processInfo.environment["PIXAP_DEMO_ORIENTATION"] {
                                self.view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations:
                                    direction == "landscape" ? .landscapeRight : .portrait))
                            }
                        }
                    }
                    NSLog("PixAP shell ready: %@, %ld destinations", String(describing: type(of: self)), self.tabs.count)
                }
                #endif
                result(nil)
            case "visibility":
                self.setChromeVisible(call.arguments as? Bool == true)
                result(nil)
            case "openUserProfile":
                if let userId = call.arguments as? Int {
                    let profileVC = UserProfileViewController(userId: userId, messenger: self.flutter.binaryMessenger)
                    let nav = UINavigationController(rootViewController: profileVC)
                    nav.setNavigationBarHidden(true, animated: false)
                    nav.modalPresentationStyle = .overFullScreen
                    nav.modalPresentationCapturesStatusBarAppearance = true
                    self.topMostPresenter().present(nav, animated: true)
                } else if let dict = call.arguments as? [String: Any],
                          let userId = dict["id"] as? Int {
                    let profileVC = UserProfileViewController(
                        userId: userId,
                        messenger: self.flutter.binaryMessenger,
                        initialName: dict["name"] as? String,
                        initialAvatarPath: dict["avatarPath"] as? String,
                        initialAvatarUrl: dict["avatarUrl"] as? String
                    )
                    let nav = UINavigationController(rootViewController: profileVC)
                    nav.setNavigationBarHidden(true, animated: false)
                    nav.modalPresentationStyle = .overFullScreen
                    nav.modalPresentationCapturesStatusBarAppearance = true
                    self.topMostPresenter().present(nav, animated: true)
                }
                result(nil)
            case "openArtworkPager":
                if let dict = call.arguments as? [String: Any],
                   let rawItems = dict["items"],
                   JSONSerialization.isValidJSONObject(rawItems),
                   let data = try? JSONSerialization.data(withJSONObject: rawItems),
                   let items = try? JSONDecoder().decode([ArtworkCardItem].self, from: data),
                   !items.isEmpty {
                    let initialIndex = min(max(0, dict["initialIndex"] as? Int ?? 0), items.count - 1)
                    let nsfwMode = dict["nsfwMode"] as? String ?? "mask"
                    let pager = ArtworkPagerViewController(
                        items: items,
                        initialIndex: initialIndex,
                        nsfwMode: nsfwMode,
                        messenger: self.flutter.binaryMessenger,
                        zoomSource: nil
                    )
                    pager.modalPresentationStyle = .fullScreen

                    let presenter = self.topMostPresenter()
                    if presenter === self,
                       self.flutter.view.window != nil,
                       let rawRects = dict["sourceRects"] as? [String: [String: Any]] {
                        var parsedRects: [Int: CGRect] = [:]
                        for (idKey, rectDict) in rawRects {
                            guard let id = Int(idKey),
                                  let x = (rectDict["x"] as? NSNumber)?.doubleValue,
                                  let y = (rectDict["y"] as? NSNumber)?.doubleValue,
                                  let w = (rectDict["w"] as? NSNumber)?.doubleValue,
                                  let h = (rectDict["h"] as? NSNumber)?.doubleValue,
                                  w >= 8, h >= 8 else { continue }
                            parsedRects[id] = CGRect(x: x, y: y, width: w, height: h)
                        }
                        let initialID = items[initialIndex].id
                        if parsedRects[initialID] != nil {
                            let radius = CGFloat((dict["sourceCornerRadius"] as? NSNumber)?.doubleValue ?? 22.0)
                            let coordinator = FlutterZoomAnchorCoordinator(
                                hostView: self.flutter.view,
                                initialID: initialID,
                                items: items,
                                sourceRects: parsedRects,
                                cornerRadius: radius,
                                nsfwMode: nsfwMode
                            )
                            let options = UIViewController.Transition.ZoomOptions()
                            pager.preferredTransition = .zoom(options: options) { [weak pager] _ in
                                guard let pager else { return nil }
                                return coordinator.sourceView(for: pager.currentArtworkID)
                            }
                            pager.zoomAnchorCoordinator = coordinator
                        }
                    }

                    presenter.present(pager, animated: true)
                }
                result(nil)
            case "openSpotlight":
                if let dict = call.arguments as? [String: Any],
                   JSONSerialization.isValidJSONObject(dict),
                   let data = try? JSONSerialization.data(withJSONObject: dict),
                   let item = try? JSONDecoder().decode(SpotlightItem.self, from: data) {
                    let reader = SpotlightArticleViewController(
                        spotlight: item,
                        messenger: self.flutter.binaryMessenger
                    )
                    reader.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(reader, animated: true)
                }
                result(nil)
            case "openSearchResult":
                let word: String?
                if let str = call.arguments as? String {
                    word = str
                } else if let dict = call.arguments as? [String: Any] {
                    word = dict["word"] as? String
                } else {
                    word = nil
                }
                if let word, !word.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let fromSearchTab = (self.selectedTab === self.destinations[3]) && (self.presentedViewController == nil)
                    self.presentSearchResult(word: word, fromSearchTab: fromSearchTab)
                }
                result(nil)
            case "openLogin":
                self.presentNativeLogin()
                result(nil)
            case "openOOBE":
                self.presentNativeOOBE()
                result(nil)
            case "openMangaFeed":
                let vc = NativeMangaFeedViewController(messenger: self.flutter.binaryMessenger)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                self.topMostPresenter().present(nav, animated: true)
                result(nil)
            case "openJobs":
                self.moreModel.selected = "jobs"
                self.moreModel.path = ["jobs"]
                self.select(4)
                self.channel.invokeMethod("select", arguments: 4)
                result(nil)
            case "openArtworkById":
                if let dict = call.arguments as? [String: Any],
                   let artworkId = dict["id"] as? Int, artworkId > 0 {
                    let card = ArtworkCardItem(
                        id: artworkId,
                        title: dict["title"] as? String ?? "",
                        authorName: dict["authorName"] as? String ?? "",
                        authorId: dict["authorId"] as? Int ?? 0,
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
                    let nsfwMode = UserDefaults.standard.string(forKey: "flutter.nsfw_display_mode") ?? "mask"
                    let pager = ArtworkPagerViewController(
                        items: [card],
                        initialIndex: 0,
                        nsfwMode: nsfwMode,
                        messenger: self.flutter.binaryMessenger,
                        zoomSource: nil
                    )
                    pager.modalPresentationStyle = .fullScreen
                    self.topMostPresenter().present(pager, animated: true)
                }
                result(nil)
            case "openWebView":
                if let dict = call.arguments as? [String: Any],
                   let urlString = dict["url"] as? String,
                   let url = URL(string: urlString) {
                    let title = dict["title"] as? String
                    let isAuth = dict["isAuth"] as? Bool == true
                    self.presentNativeWebView(url: url, title: title, isAuth: isAuth)
                }
                result(nil)
            case "openImageSearch":
                let sourceArg = call.arguments as? String
                let initialSource: ReverseImageSearchViewController.InitialSource
                switch sourceArg {
                case "photos": initialSource = .photos
                case "files": initialSource = .files
                case "pasteboard": initialSource = .pasteboard
                default: initialSource = .none
                }
                let vc = ReverseImageSearchViewController(
                    messenger: self.flutter.binaryMessenger,
                    initialSource: initialSource
                )
                let nav = UINavigationController(rootViewController: vc)
                if UIDevice.current.userInterfaceIdiom == .pad {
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
                result(nil)
            case "scroll":
                result(nil)
            default: result(FlutterMethodNotImplemented)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(flutter:)") }

    func mountContent() {
        flutter.view.isOpaque = false
        flutter.view.backgroundColor = .clear
        hosts[0].attach(flutter)
    }

    private func presentSearchResult(word: String, fromSearchTab: Bool) {
        let vc = SearchResultViewController(word: word, messenger: flutter.binaryMessenger)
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

    private func presentNativeLogin() {
        let presenter = topMostPresenter()
        let vc = NativeLoginViewController(messenger: flutter.binaryMessenger) { [weak self, weak presenter] in
            presenter?.dismiss(animated: true)
            self?.quickViewFeed.refreshForAccountChange()
        }
        presenter.present(vc, animated: true)
    }

    private func presentNativeOOBE() {
        let presenter = topMostPresenter()
        let vc = NativeOOBEViewController(messenger: flutter.binaryMessenger) { [weak presenter] in
            presenter?.dismiss(animated: true)
        }
        presenter.present(vc, animated: true)
    }

    private func presentNativeWebView(url: URL, title: String?, isAuth: Bool) {
        let presenter = topMostPresenter()
        let detailChannel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: flutter.binaryMessenger)
        let webVC = NativeWebViewController(
            url: url,
            title: title,
            isAuthFlow: isAuth,
            usesCompatibleConnection: false,
            onAuthCallback: isAuth ? { [weak self] callbackUrl in
                detailChannel.invokeMethod("authCompleteOAuth", arguments: ["url": callbackUrl]) { _ in
                    self?.quickViewFeed.refreshForAccountChange()
                }
            } : nil
        )
        let nav = UINavigationController(rootViewController: webVC)
        nav.modalPresentationStyle = .pageSheet
        presenter.present(nav, animated: true)
    }

    func updateAccount(_ args: [String: Any]) {}

    private func topMostPresenter() -> UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private func setChromeVisible(_ visible: Bool) {
        guard visible != chromeVisible else { return }
        chromeVisible = visible
        updateNativeTabs()
        refreshNavigation(animated: view.window != nil)
    }

    func refreshNavigation(animated: Bool) {
        let hidden = !chromeVisible || usesFloatingRail
        if isTabBarHidden != hidden { setTabBarHidden(hidden, animated: animated) }

    }

    func reserveRailSpace(_ width: CGFloat) {
        if moreModel.wide != usesFloatingRail { moreModel.wide = usesFloatingRail }
        if moreModel.railInset != width { moreModel.railInset = width }
        if homeFeed.railInset != width { homeFeed.railInset = width }
        if rankingFeed.railInset != width { rankingFeed.railInset = width }
        if quickViewFeed.railInset != width { quickViewFeed.railInset = width }
        if searchFeed.railInset != width { searchFeed.railInset = width }
    }

    private func mountNativeTab(
        _ child: UIViewController,
        in host: FlutterContentViewController,
        active: Bool,
        interactive: Bool
    ) {
        if active && child.parent == nil {
            host.addChild(child)
            host.fullBleedChild = child
            child.view.frame = host.view.bounds
            child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.view.addSubview(child.view)
            child.didMove(toParent: host)
        }
        if child.parent != nil {
            // Keep the native parent tab visible behind the transparent Flutter
            // surface while a Flutter sub-route animates in/out so the parent
            // page never flashes or mutates typography/background mid-transition.
            child.view.isHidden = !active
            child.view.isUserInteractionEnabled = active && interactive
            host.nativeChildInteractive = active && interactive
            if active {
                if interactive {
                    host.view.bringSubviewToFront(child.view)
                } else if flutter.viewIfLoaded?.superview === host.view {
                    host.view.bringSubviewToFront(flutter.view)
                }
            }
            setNeedsStatusBarAppearanceUpdate()
        }
    }

    private func updateNativeTabs() {
        mountNativeTab(
            homeFeed,
            in: hosts[0],
            active: selectedTab === destinations[0] && homeFeed.hasContent,
            interactive: chromeVisible
        )
        mountNativeTab(
            rankingFeed,
            in: hosts[1],
            active: selectedTab === destinations[1] && rankingFeed.hasContent,
            interactive: chromeVisible
        )
        mountNativeTab(
            quickViewFeed,
            in: hosts[2],
            active: selectedTab === destinations[2],
            interactive: chromeVisible
        )
        mountNativeTab(
            searchNav,
            in: hosts[3],
            active: selectedTab === destinations[3] && searchFeed.hasContent,
            interactive: chromeVisible
        )
        mountNativeTab(
            more,
            in: hosts[4],
            active: selectedTab === destinations[4],
            interactive: chromeVisible
        )
    }

    func select(_ index: Int) {
        let tab = destinations[index]
        if selectedTab === tab && index == 2 {
            quickViewFeed.scrollToTop()
        }
        if selectedTab !== tab { selectedTab = tab }
        hosts[index].attach(flutter)
        updateNativeTabs()
    }

    func tabBarController(_ tabBarController: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        guard let index = destinations.firstIndex(of: tab) else { return false }
        UISelectionFeedbackGenerator().selectionChanged()
        if selectedTab === tab {
            hosts[index].attach(flutter)
            channel.invokeMethod("select", arguments: index)
        }
        return true
    }

    func tabBarController(_ tabBarController: UITabBarController, didSelectTab selectedTab: UITab, previousTab: UITab?) {
        guard let index = destinations.firstIndex(of: selectedTab) else { return }
        hosts[index].attach(flutter)
        updateNativeTabs()
        channel.invokeMethod("select", arguments: index)
    }
}

final class FlutterContentViewController: UIViewController {
    var railInset: CGFloat = 0 {
        didSet {
            guard isViewLoaded else { return }
            layoutContent()
        }
    }
    var contentFrame: CGRect {
        view.bounds.inset(by: UIEdgeInsets(top: 0, left: min(railInset, view.bounds.width), bottom: 0, right: 0))
    }
    weak var fullBleedChild: UIViewController?
    var nativeChildInteractive = false
    private func layoutContent() {
        for child in children where child.viewIfLoaded?.superview === view {
            let target = view.bounds
            if child.view.frame != target { child.view.frame = target }
        }
    }

    override func loadView() {
        view = UIView()
        view.backgroundColor = .systemGroupedBackground
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutContent()
    }

    func attach(_ content: FlutterViewController) {
        loadViewIfNeeded()
        if content.parent === self {
            if content.view.superview !== view {
                view.addSubview(content.view)
            }
            content.view.frame = contentFrame
            return
        }
        if content.parent != nil {
            content.willMove(toParent: nil)
            content.view.removeFromSuperview()
            content.removeFromParent()
        }
        addChild(content)
        content.view.translatesAutoresizingMaskIntoConstraints = true
        content.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.view.frame = contentFrame
        view.addSubview(content.view)
        content.didMove(toParent: self)
    }

    private var showingNativeChild: Bool {
        nativeChildInteractive && fullBleedChild?.viewIfLoaded?.isHidden == false
    }

    override var childForStatusBarHidden: UIViewController? { showingNativeChild ? nil : children.first }
    override var childForStatusBarStyle: UIViewController? { showingNativeChild ? nil : children.first }
}
