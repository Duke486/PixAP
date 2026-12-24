import Foundation
import PixAPCore
import UIKit

/// Native home feed powered directly by `PixAPCore` (`NativeCoreService.shared`):
/// spotlight carousel + recommended artists strip + masonry artwork waterfall.
/// ZERO `Flutter` dependency.
final class HomeFeedViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    // MARK: - Models

    private enum HomeFeedMode: Int, CaseIterable {
        case recommended = 0
        case newestIllust = 1
        case newestManga = 2
        case myPixiv = 3

        func title(language: AppLanguage) -> String {
            switch self {
            case .recommended:
                return PixAPL10n.text("recommend_for_you", language: language, fallback: "为你推荐")
            case .newestIllust:
                return PixAPL10n.text("home_mode_newest_illust", language: language, fallback: "全站最新插画")
            case .newestManga:
                return PixAPL10n.text("home_mode_newest_manga", language: language, fallback: "全站最新漫画")
            case .myPixiv:
                return PixAPL10n.text("home_mode_mypixiv", language: language, fallback: "好 P 友")
            }
        }

        static func fromSettingKey(_ key: String) -> HomeFeedMode {
            switch key {
            case "newest_illust": return .newestIllust
            case "newest_manga": return .newestManga
            case "mypixiv": return .myPixiv
            default: return .recommended
            }
        }

        var symbolName: String {
            switch self {
            case .recommended: return "sparkles"
            case .newestIllust: return "paintbrush"
            case .newestManga: return "book.pages"
            case .myPixiv: return "person.2"
            }
        }
    }

    private enum FeedSection: Int, CaseIterable {
        case highlights
        case artworks
    }

    private enum HighlightRow {
        case loginPrompt
        case spotlights
        case feedHeader
    }

    private struct UpdatePayload: Codable, Sendable, FeedSnapshotFilterable {
        let spotlights: [SpotlightItem]?
        let users: [RecommendedUserItem]?
        var artworks: [ArtworkCardItem]?
        let config: FeedDisplayConfig?
        let spotlightTitle: String?
        let moreTitle: String?
        let recommendTitle: String?

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            if let artworks {
                self.artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
            }
        }
    }

    private static let baseSectionInsets = UIEdgeInsets(top: 8, left: PixAPLayoutTokens.pageSideInsetPhone, bottom: 8, right: PixAPLayoutTokens.pageSideInsetPhone)
    private static let loadMoreThreshold = 6

    // MARK: - Stored properties

    private let waterfallLayout: WaterfallLayout
    private let collectionView: UICollectionView
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var statusBarSoftEdge: StatusBarSoftEdgeHelper?
    private var floatingModeSwitcher: HomeFloatingModeSwitcherOverlay?
    private var bookmarkSync = FeedBookmarkSyncTracker()
    let refreshControl = UIRefreshControl()
    let loadingIndicator = TopDropLoadingIndicatorView()
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()
    private weak var activePager: ArtworkPagerViewController?

    private var feedMode: HomeFeedMode = .recommended
    private var isLoggedIn = true
    private var fetchGeneration = 0
    private var spotlights: [SpotlightItem] = []
    private var users: [RecommendedUserItem] = []
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var spotlightTitle = "亮点"
    private var moreTitle = "更多"
    private var recommendTitle = "为你推荐"
    private var isWaitingForLoadMore = false
    private var isFetching = false
    private var didApplyInitialOffset = false
    private var lastSyncedBoundsSize: CGSize = .zero

    /// Extra leading inset used by the iPad floating glass rail. The content
    /// avoids it while the grouped background still reaches the screen edge.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
        }
    }

    private var isPad: Bool {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : (viewIfLoaded?.window?.bounds.size ?? .zero)
        return UIDevice.current.isPadOrMac(for: size)
    }
    private var liveContainerWidth: CGFloat {
        if isViewLoaded && view.bounds.width > 1 {
            return view.bounds.width
        }
        return viewIfLoaded?.window?.bounds.width ?? (isPad ? 1024 : 390)
    }
    private var isWideCanvas: Bool { liveContainerWidth >= 600 }
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?
    var onRequestLogin: (() -> Void)?; var embeddedInHomeContainer = false; var primaryScrollView: UIScrollView { collectionView }

    // 用户决策：首页顶部未登录状态下显示建议登录小卡片。
    private var highlightRows: [HighlightRow] {
        Self.computeHighlightRows(
            isLoggedIn: isLoggedIn,
            spotlights: spotlights,
            users: users,
            artworks: artworks,
            feedMode: feedMode
        )
    }

    private static func computeHighlightRows(
        isLoggedIn: Bool,
        spotlights: [SpotlightItem],
        users: [RecommendedUserItem],
        artworks: [ArtworkCardItem],
        feedMode: HomeFeedMode
    ) -> [HighlightRow] {
        var rows: [HighlightRow] = []
        if !isLoggedIn {
            rows.append(.loginPrompt)
        }
        if !spotlights.isEmpty {
            rows.append(.spotlights)
        }
        if feedMode != .recommended || !users.isEmpty || !artworks.isEmpty {
            rows.append(.feedHeader)
        }
        return rows
    }

    // MARK: - Lifecycle

    init(embeddedInHomeContainer: Bool = false) {
        self.embeddedInHomeContainer = embeddedInHomeContainer
        let layout = WaterfallLayout()
        waterfallLayout = layout
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        let settings = PixAPRuntime.shared.settings
        if embeddedInHomeContainer {
            // In 3.0 HomeContainer, Manga and Friends live in dedicated tabs; only honor Illust sub-modes here.
            if case .home(.illust) = settings.welcomeLaunchDestination,
               settings.welcomeHomeFeedMode == "newest_illust" {
                self.feedMode = .newestIllust
            } else {
                self.feedMode = .recommended
            }
        } else if settings.welcomePageType == "home" {
            // 用户决策：启动页设为首页指定子分类时，冷启直接按目标分类拉取，不错误水合「为你推荐」快照。
            self.feedMode = HomeFeedMode.fromSettingKey(settings.welcomeHomeFeedMode)
        }
        super.init(nibName: nil, bundle: nil)
        if feedMode == .recommended {
            restoreSnapshotIfAvailable()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset
        // 用户决策：首页启动（含横屏与 OOBE 完成后）始终直接按当前方向与用户设置的列数排布，杜绝先按旧缓存列数再跳变。
        config = liveDisplayConfig()
        configureCollectionView()
        configureStatusViews()
        applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleOOBEDidComplete), name: .pixapOOBEDidComplete, object: nil)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _) in
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
        }
        // 用户决策：存在未完成强制 OOBE 时暂缓冷启首屏请求，待用户选定语言与网络连接模式完成后再发请求。
        if SceneDelegate.isAwaitingMandatoryOOBE {
            pendingCoreRefetch = true
        } else {
            fetchFeed(reset: true)
        }
    }

    private var pendingCoreRefetch = false
    private var activeResetFetchTask: Task<Void, Never>?

    @objc private func handleOOBEDidComplete() {
        guard isViewLoaded else { return }
        pendingCoreRefetch = false
        pendingTranslationReload = false
        // 用户决策：iPad/Mac `.formSheet` 关闭 OOBE 不会触发底层 `viewDidAppear`，
        // 必须在收到 `.pixapOOBEDidComplete` 后立即按实时列数/语言/网络配置刷新首页。
        (tabBarController as? PhoneTabShellController)?.applySettingsFromCore()
        config = liveDisplayConfig()
        let lang = PixAPRuntime.shared.settings.language
        spotlightTitle = PixAPL10n.text("spotlight", language: lang, fallback: "亮点")
        moreTitle = PixAPL10n.text("more", language: lang, fallback: "更多")
        recommendTitle = PixAPL10n.text("recommend_for_you", language: lang, fallback: "为你推荐")
        waterfallLayout.defaultColumns = max(1, config.columns)
        applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
        fetchFeed(reset: true)
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if SceneDelegate.isAwaitingMandatoryOOBE {
            pendingCoreRefetch = true
            return
        }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                if isPixAPActivelyVisible {
                    collectionView.reloadData()
                } else {
                    pendingTranslationReload = true
                }
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        if notification.name == .pixapMuteDidChange {
            if isPixAPActivelyVisible {
                filterArtworksInPlaceForLiveMutes()
            } else {
                pendingCoreRefetch = true
            }
            return
        }
        if notification.name == .pixapAccountDidChange {
            artworkPrefetcher?.cancelAll()
            bookmarkSync.reset()
            if view.window != nil {
                pendingCoreRefetch = false
                fetchFeed(reset: true)
            } else {
                pendingCoreRefetch = true
            }
            return
        }
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetchFeed(reset: true)
        } else {
            pendingCoreRefetch = true
        }
    }

    private func filterArtworksInPlaceForLiveMutes() {
        let filtered = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: false)
        guard filtered != artworks else { return }
        artworks = filtered
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
        activePager?.updateItems(artworks)
        updateEmptyState()
    }

    private func removeArtworksInPlace(where predicate: (ArtworkCardItem) -> Bool) {
        guard artworks.contains(where: predicate) else { return }
        artworks.removeAll(where: predicate)
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
        activePager?.updateItems(artworks)
        updateEmptyState()
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            for cell in collectionView.visibleCells {
                (cell as? SpotlightCarouselCell)?.refreshTranslations()
            }
            waterfallLayout.invalidateLayout()
            collectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    private var pendingTranslationReload = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !SceneDelegate.isAwaitingMandatoryOOBE {
            if pendingCoreRefetch {
                pendingCoreRefetch = false
                pendingTranslationReload = false
                fetchFeed(reset: true)
            } else if pendingTranslationReload {
                pendingTranslationReload = false
                for cell in collectionView.visibleCells {
                    (cell as? SpotlightCarouselCell)?.refreshTranslations()
                }
                waterfallLayout.invalidateLayout()
                collectionView.reloadData()
            } else {
                for cell in collectionView.visibleCells {
                    (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
                    (cell as? SpotlightCarouselCell)?.ensureVisibleTranslationsIfNeeded()
                }
            }
        }
        // Keep navigation/tab bars observing this scroll view so the native
        // iPhone tab bar minimizes and re-expands in sync with the feed.
        setContentScrollView(collectionView, for: .all)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pauseBackgroundLoading()
    }

    func pauseBackgroundLoading() {
        artworkPrefetcher?.cancelAll()
        for cell in collectionView.visibleCells { (cell as? ArtworkGridCell)?.cancelTranslation() }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = view.bounds.size
        if currentSize.width > 1, currentSize.height > 1, currentSize != lastSyncedBoundsSize {
            lastSyncedBoundsSize = currentSize
            let live = liveDisplayConfig()
            let targetSpacing: CGFloat = PixAPLayoutTokens.gridSpacing(isPadLayout: currentSize.width >= 600)
            var needsLayoutInvalidate = false
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                needsLayoutInvalidate = true
            }
            if waterfallLayout.columnSpacing != targetSpacing || waterfallLayout.rowSpacing != targetSpacing {
                waterfallLayout.columnSpacing = targetSpacing
                waterfallLayout.rowSpacing = targetSpacing
                needsLayoutInvalidate = true
            }
            if needsLayoutInvalidate {
                waterfallLayout.invalidateLayout()
            }
        }
        applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }

        // With `.never` adjustment the scroll view keeps a zero offset until it
        // is told otherwise, so place the first row below the top safe area.
        guard !didApplyInitialOffset else { return }
        // On Mac Catalyst (hidden titlebar + wide floating rail), initial insets can stay 0
        // until the user shrinks the window below 600pt. Never bounce back to top once scrolled.
        if collectionView.contentOffset.y > 0.5 {
            didApplyInitialOffset = true
            return
        }
        let insets = collectionView.adjustedContentInset
        guard insets.top > 0 || insets.bottom > 0 else { return }
        didApplyInitialOffset = true
        collectionView.contentOffset = CGPoint(x: -insets.left, y: -insets.top)
        if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : viewIfLoaded?.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    // MARK: - Setup

    private func configureCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        waterfallLayout.columnSpacing = PixAPLayoutTokens.gridSpacing(isPadLayout: isWideCanvas)
        waterfallLayout.rowSpacing = PixAPLayoutTokens.gridSpacing(isPadLayout: isWideCanvas)
        waterfallLayout.sectionInsets = Self.baseSectionInsets

        collectionView.dataSource = self
        collectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self,
                      FeedSection(rawValue: indexPath.section) == .artworks,
                      self.artworks.indices.contains(indexPath.item) else { return nil }
                return self.artworks[indexPath.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        collectionView.prefetchDataSource = prefetcher
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.alwaysBounceHorizontal = false
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // 用户决策：首页顶部状态栏添加 iOS 26 原生渐进模糊，确保画作滚动经过状态栏时清晰可读。
        collectionView.bottomEdgeEffect.style = .soft
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.register(HomeLoginPromptCell.self, forCellWithReuseIdentifier: HomeLoginPromptCell.reuseIdentifier)
        collectionView.register(SpotlightCarouselCell.self, forCellWithReuseIdentifier: SpotlightCarouselCell.reuseIdentifier)
        collectionView.register(RecommendedUserStripCell.self, forCellWithReuseIdentifier: RecommendedUserStripCell.reuseIdentifier); collectionView.register(HomeSubModeSwitcherCell.self, forCellWithReuseIdentifier: HomeSubModeSwitcherCell.reuseID)
        view.addSubview(collectionView)
        if !embeddedInHomeContainer { statusBarSoftEdge = StatusBarSoftEdgeHelper(hostView: view, scrollView: collectionView) } else {
            let lang = PixAPRuntime.shared.settings.language
            floatingModeSwitcher = HomeFloatingModeSwitcherOverlay(hostView: view)
            floatingModeSwitcher?.configure(titles: [PixAPL10n.text("recommend", language: lang, fallback: "推荐"), PixAPL10n.text("manga_tab_newest", language: lang, fallback: "最新")], selectedIndex: feedMode == .newestIllust ? 1 : 0)
            floatingModeSwitcher?.onChange = { [weak self] idx in self?.switchFeedMode(to: idx == 1 ? .newestIllust : .recommended) }
        }
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: collectionView) { [weak self] indexPath in
            guard let self, FeedSection(rawValue: indexPath.section) == .artworks, self.artworks.indices.contains(indexPath.item) else { return nil }
            return self.artworks[indexPath.item]
        }
        setContentScrollView(collectionView, for: .all)
    }

    private func configureStatusViews() {
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: PixAPLayoutTokens.homeLoadingIndicatorTopOffset),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func makeFeedModeMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let actions = (embeddedInHomeContainer ? [HomeFeedMode.recommended, .newestIllust] : HomeFeedMode.allCases).map { mode in
            UIAction(
                title: mode.title(language: lang),
                image: UIImage(systemName: mode.symbolName),
                state: mode == feedMode ? .on : .off
            ) { [weak self] _ in
                self?.switchFeedMode(to: mode)
            }
        }
        return UIMenu(
            title: PixAPL10n.text("home_feed_mode_menu", language: lang, fallback: "浏览内容"),
            children: actions
        )
    }

    private func switchFeedMode(to mode: HomeFeedMode) {
        guard mode != feedMode else {
            scrollToTop()
            return
        }
        PixAPHaptics.selection()
        feedMode = mode
        fetchGeneration += 1
        isFetching = false
        isWaitingForLoadMore = false
        nextUrl = nil
        errorStateView.hide()
        emptyLabel.isHidden = true

        if mode == .recommended,
           let cached = loadFilteredDiskSnapshot() {
            applyDecodedPayload(cached, fromCache: true)
        } else {
            artworks = []
            waterfallLayout.invalidateLayout()
            collectionView.reloadData()
        }
        fetchFeed(reset: true)
    }

    /// Applies the current safe area (which already includes `railInset`) to
    /// the scroll view's content inset and to the waterfall's horizontal
    /// padding. The collection view itself stays full-bleed so the grouped
    /// background runs edge to edge.
    private func applyContentInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let topOffset = safe.top
        statusBarSoftEdge?.updateTopInset(topOffset)
        let contentInsets = UIEdgeInsets(top: topOffset, left: 0, bottom: safe.bottom, right: 0)
        if collectionView.contentInset != contentInsets {
            collectionView.contentInset = contentInsets
        }
        let systemRight = max(0, safe.right - additional.right)
        collectionView.verticalScrollIndicatorInsets = UIEdgeInsets(
            top: topOffset,
            left: 0,
            bottom: safe.bottom,
            right: systemRight
        )

        // `railInset` is measured from the physical screen edge, so it already
        // includes the system safe area. Avoid double-counting it.
        let systemLeft = max(0, safe.left - additional.left)
        var sectionInsets = Self.baseSectionInsets
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        sectionInsets.left = side + max(systemLeft, additional.left)
        sectionInsets.right = side + systemRight
        if waterfallLayout.sectionInsets != sectionInsets {
            waterfallLayout.sectionInsets = sectionInsets
            waterfallLayout.invalidateLayout()
            for cell in collectionView.visibleCells {
                if let prompt = cell as? HomeLoginPromptCell {
                    prompt.updateHorizontalMargins(leading: sectionInsets.left, trailing: sectionInsets.right)
                } else if let spot = cell as? SpotlightCarouselCell {
                    spot.updateHorizontalMargins(leading: sectionInsets.left, trailing: sectionInsets.right)
                } else if let strip = cell as? RecommendedUserStripCell {
                    strip.updateHorizontalMargins(leading: sectionInsets.left, trailing: sectionInsets.right)
                }
            }
        }
    }

    // MARK: - Data Fetching (Pure Swift `PixAPCore`)

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        artworkPrefetcher?.cancelAll()
        pendingCoreRefetch = false
        fetchFeed(reset: true)
    }

    func fetchFeed(reset: Bool) {
        if reset {
            artworkPrefetcher?.cancelAll()
            activeResetFetchTask?.cancel()
            fetchGeneration += 1
            isFetching = true
            isWaitingForLoadMore = false
            errorStateView.hide()
            emptyLabel.isHidden = true
            if artworks.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            guard !isFetching, !isWaitingForLoadMore, let cursor = nextUrl, !cursor.isEmpty else { return }
            isWaitingForLoadMore = true
            isFetching = true
        }
        let gen = fetchGeneration
        let mode = feedMode
        let cursor = reset ? nil : nextUrl
        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            if reset {
                let loggedInNow = await PixAPRuntime.shared.auth.isLoggedIn()
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    if self.isLoggedIn != loggedInNow {
                        self.isLoggedIn = loggedInNow
                        self.waterfallLayout.invalidateLayout()
                        self.collectionView.reloadData()
                    }
                }
            }
            switch mode {
            case .recommended:
                do {
                    let snap = try await NativeCoreService.shared.fetchHomeFeed(nextURL: cursor)
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.isFetching = false
                        self.loadingIndicator.stopAnimating()
                        self.refreshControl.endRefreshing()
                        self.errorStateView.hide()
                        self.nextUrl = snap.nextUrl
                        let mergedArtworks: [ArtworkCardItem]
                        if reset {
                            mergedArtworks = snap.artworks
                        } else {
                            let existing = Set(self.artworks.map(\.id))
                            mergedArtworks = self.artworks + snap.artworks.filter { !existing.contains($0.id) }
                        }
                        let payload = UpdatePayload(
                            spotlights: reset ? snap.spotlights : self.spotlights,
                            users: reset ? snap.users : self.users,
                            artworks: mergedArtworks,
                            config: snap.config,
                            spotlightTitle: snap.spotlightTitle,
                            moreTitle: snap.moreTitle,
                            recommendTitle: snap.recommendTitle
                        )
                        if reset, !mergedArtworks.isEmpty {
                            NativeFeedDiskCache.save(payload, slot: "home")
                        }
                        self.applyDecodedPayload(payload, fromCache: false, isAppendOnly: !reset)
                        self.updateEmptyState()
                    }
                } catch {
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.handleFetchFailure(message: error.localizedDescription)
                    }
                }

            case .newestIllust, .newestManga, .myPixiv:
                let snap: RecommendedMangaSnapshot
                switch mode {
                case .newestIllust:
                    snap = await NativeCoreService.shared.fetchNewIllusts(contentType: "illust", nextUrl: cursor)
                case .newestManga:
                    snap = await NativeCoreService.shared.fetchNewIllusts(contentType: "manga", nextUrl: cursor)
                case .myPixiv:
                    snap = await NativeCoreService.shared.fetchMyPixivIllusts(nextUrl: cursor)
                case .recommended:
                    return
                }
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    if let err = snap.error {
                        self.handleFetchFailure(message: err)
                        return
                    }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.errorStateView.hide()
                    self.nextUrl = snap.nextUrl
                    let mergedArtworks: [ArtworkCardItem]
                    if reset {
                        mergedArtworks = snap.artworks
                    } else {
                        let existing = Set(self.artworks.map(\.id))
                        mergedArtworks = self.artworks + snap.artworks.filter { !existing.contains($0.id) }
                    }
                    // 用户决策：切换首页插画「最新」时保留已加载的亮点横滑栏，不隐藏亮点。
                    let payload = UpdatePayload(
                        spotlights: self.spotlights,
                        users: [],
                        artworks: mergedArtworks,
                        config: snap.config,
                        spotlightTitle: self.spotlightTitle,
                        moreTitle: self.moreTitle,
                        recommendTitle: self.recommendTitle
                    )
                    self.applyDecodedPayload(payload, fromCache: false, isAppendOnly: !reset)
                    self.updateEmptyState()
                }
            }
        }
        if reset {
            activeResetFetchTask = task
        }
    }

    private func handleFetchFailure(message: String) {
        isFetching = false
        isWaitingForLoadMore = false
        loadingIndicator.stopAnimating()
        refreshControl.endRefreshing()
        emptyLabel.isHidden = true
        if artworks.isEmpty {
            errorStateView.show(message: message) { [weak self] in
                self?.fetchFeed(reset: true)
            }
        } else {
            NativeHUD.showError(message)
        }
    }

    private func updateEmptyState() {
        guard errorStateView.isHidden else {
            emptyLabel.isHidden = true
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("empty_feed", language: lang, fallback: "暂无内容")
        emptyLabel.isHidden = isFetching || !artworks.isEmpty
    }

    private func loadFilteredDiskSnapshot() -> UpdatePayload? {
        guard let payload = NativeFeedDiskCache.load(
            UpdatePayload.self,
            slot: "home",
            reapplyContentFilter: true,
            allowAI: false
        ) else {
            return nil
        }
        let filteredArtworks = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(
            on: NativeFeedDiskCache.reapplyLiveContentFilter(
                to: payload.artworks ?? [],
                allowAI: false
            )
        )
        guard !filteredArtworks.isEmpty else {
            return nil
        }
        return UpdatePayload(
            spotlights: payload.spotlights,
            users: payload.users,
            artworks: filteredArtworks,
            config: payload.config,
            spotlightTitle: payload.spotlightTitle,
            moreTitle: payload.moreTitle,
            recommendTitle: payload.recommendTitle
        )
    }

    private func restoreSnapshotIfAvailable() {
        guard let payload = loadFilteredDiskSnapshot() else {
            return
        }
        applyDecodedPayload(payload, fromCache: true)
    }

    private func applyDecodedPayload(_ payload: UpdatePayload, fromCache: Bool, isAppendOnly: Bool = false) {
        let oldHighlightRows = highlightRows
        let oldSpotlights = spotlights
        let oldUsers = users
        let oldArtworks = artworks
        let oldArtworkIDs = oldArtworks.map(\.id)
        let oldConfig = config
        let oldSpotlightTitle = spotlightTitle
        let oldMoreTitle = moreTitle
        let oldRecommendTitle = recommendTitle
        let hadPreviousItems = !oldArtworkIDs.isEmpty

        let nextSpotlights = payload.spotlights ?? []
        let nextUsers = payload.users ?? []
        let nextArtworks = payload.artworks ?? []
        // Always derive column count & display flags from live user settings + live viewport geometry
        // (never allow a stale portrait/old-language disk cache snapshot to override current columns or language).
        let nextConfig = liveDisplayConfig()
        let lang = PixAPRuntime.shared.settings.language
        let nextSpotlightTitle = PixAPL10n.text("spotlight", language: lang, fallback: "亮点")
        let nextMoreTitle = PixAPL10n.text("more", language: lang, fallback: "更多")
        let nextRecommendTitle = PixAPL10n.text("recommend_for_you", language: lang, fallback: "为你推荐")
        let newHighlightRows = Self.computeHighlightRows(
            isLoggedIn: isLoggedIn,
            spotlights: nextSpotlights,
            users: nextUsers,
            artworks: nextArtworks,
            feedMode: feedMode
        )

        isWaitingForLoadMore = false
        let newArtworkIDs = nextArtworks.map(\.id)
        let isPaginationAppend = isAppendOnly
            && hadPreviousItems
            && nextArtworks.count > oldArtworks.count
            && Array(nextArtworks.prefix(oldArtworks.count)) == oldArtworks

        let topSectionUnchanged = oldHighlightRows == newHighlightRows
            && oldSpotlights == nextSpotlights
            && oldUsers == nextUsers
            && oldConfig == nextConfig
            && oldSpotlightTitle == nextSpotlightTitle
            && oldMoreTitle == nextMoreTitle
            && oldRecommendTitle == nextRecommendTitle

        let canIncrementalInsert = isViewLoaded
            && isPaginationAppend
            && topSectionUnchanged
            && waterfallLayout.defaultColumns == max(1, nextConfig.columns)
            && collectionView.window != nil
            && collectionView.numberOfSections == FeedSection.allCases.count
            && collectionView.numberOfItems(inSection: FeedSection.highlights.rawValue) == oldHighlightRows.count
            && collectionView.numberOfItems(inSection: FeedSection.artworks.rawValue) == oldArtworkIDs.count

        if canIncrementalInsert {
            spotlights = nextSpotlights
            users = nextUsers
            config = nextConfig
            spotlightTitle = nextSpotlightTitle
            moreTitle = nextMoreTitle
            recommendTitle = nextRecommendTitle
            let newIndexPaths = (oldArtworkIDs.count..<nextArtworks.count).map {
                IndexPath(item: $0, section: FeedSection.artworks.rawValue)
            }
            UIView.performWithoutAnimation {
                waterfallLayout.markNextUpdateAsPureTailAppend()
                collectionView.performBatchUpdates {
                    self.artworks = nextArtworks
                    self.collectionView.insertItems(at: newIndexPaths)
                }
            }
        } else {
            spotlights = nextSpotlights
            users = nextUsers
            artworks = nextArtworks
            config = nextConfig
            spotlightTitle = nextSpotlightTitle
            moreTitle = nextMoreTitle
            recommendTitle = nextRecommendTitle

            waterfallLayout.defaultColumns = max(1, config.columns)
            waterfallLayout.columnSpacing = PixAPLayoutTokens.gridSpacing(isPadLayout: isWideCanvas)
            waterfallLayout.rowSpacing = PixAPLayoutTokens.gridSpacing(isPadLayout: isWideCanvas)

            let nothingChanged = !fromCache && topSectionUnchanged && oldArtworks == nextArtworks
            if isViewLoaded && !nothingChanged {
                waterfallLayout.invalidateLayout()
                if !fromCache && hadPreviousItems && !isPaginationAppend && newArtworkIDs != oldArtworkIDs && collectionView.window != nil && !UIAccessibility.isReduceMotionEnabled {
                    UIView.transition(
                        with: collectionView,
                        duration: 0.26,
                        options: [.transitionCrossDissolve, .allowUserInteraction]
                    ) {
                        self.collectionView.reloadData()
                    }
                } else {
                    collectionView.reloadData()
                }
                if !isPaginationAppend {
                    applyContentInsets(); if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: false) }
                }
            }
        }

        activePager?.updateItems(artworks)
        if !hasContent && !artworks.isEmpty {
            hasContent = true
            onContentReady?()
        }
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = collectionView.adjustedContentInset
        let offset = CGPoint(x: -insets.left, y: -insets.top)
        collectionView.setContentOffset(offset, animated: true)
    }

    @objc func handleRefresh() {
        fetchFeed(reset: true)
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyExternalBookmarkState(id: event.illustId, isBookmarked: event.isBookmarked)
    }

    private func applyExternalBookmarkState(id: Int, isBookmarked: Bool) {
        if FeedBookmarkSyncTracker.patch(items: &artworks, id: id, isBookmarked: isBookmarked, collectionView: collectionView, section: FeedSection.artworks.rawValue) {
            activePager?.updateItems(artworks)
        }
    }

    private func handleBookmarkAction(id: Int, explicitTarget: Bool?, forcePrivate: Bool?, showPrivateTip: Bool = false) {
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
            guard loggedIn else {
                if self.isLoggedIn { self.isLoggedIn = false; self.waterfallLayout.invalidateLayout(); self.collectionView.reloadData() }
                if let onRequestLogin = self.onRequestLogin { onRequestLogin() } else { PixAPNavigationBus.navigate(.login) }
                return
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope),
                  let idx = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.artworks[idx], previousBookmarked = old.isBookmarked
            let nextState = explicitTarget ?? (forcePrivate == true ? true : !previousBookmarked)
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: previousBookmarked)

            self.artworks[idx] = old.withBookmarked(nextState)
            let indexPath = IndexPath(item: idx, section: FeedSection.artworks.rawValue)
            (self.collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.updateBookmarked(nextState, animated: true)
            PixAPHaptics.impact(.light)
            self.activePager?.updateItems(self.artworks)

            let confirmed: Bool?
            if let explicitTarget {
                let ok = await NativeCoreService.shared.setArtworkBookmarked(id: id, bookmarked: explicitTarget, isPrivate: forcePrivate, expectedScope: requestScope)
                confirmed = ok ? explicitTarget : nil
            } else {
                confirmed = await NativeCoreService.shared.toggleArtworkBookmark(id: id, currentlyBookmarked: previousBookmarked, forcePrivate: forcePrivate, expectedScope: requestScope)
            }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
                self.applyExternalBookmarkState(id: id, isBookmarked: decision.targetState)
            } else {
                self.applyExternalBookmarkState(id: id, isBookmarked: decision.targetState)
                let lang = PixAPRuntime.shared.settings.language
                let actionLabel = nextState ? PixAPL10n.text("bookmark", language: lang, fallback: "收藏") : PixAPL10n.text("unbookmark", language: lang, fallback: "取消收藏")
                let failedLabel = PixAPL10n.text("failed", language: lang, fallback: "失败")
                NativeHUD.showError("\(actionLabel)\((lang == .enUS || lang == .ko) ? " " : "")\(failedLabel)")
            }
        }
    }

    // MARK: - UICollectionViewDataSource

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        FeedSection.allCases.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let feedSection = FeedSection(rawValue: section) else { return 0 }
        switch feedSection {
        case .highlights:
            return highlightRows.count
        case .artworks:
            return artworks.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let feedSection = FeedSection(rawValue: indexPath.section) else {
            return UICollectionViewCell()
        }
        switch feedSection {
        case .highlights:
            return makeHighlightCell(at: indexPath)
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else {
                return UICollectionViewCell()
            }
            let item = artworks[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            ) as! ArtworkGridCell
            cell.configure(
                with: item,
                config: config,
                onToggleBookmark: { [weak self] in
                    self?.handleBookmarkAction(id: item.id, explicitTarget: nil, forcePrivate: nil)
                },
                onPrivateBookmark: { [weak self] in
                    self?.handleBookmarkAction(id: item.id, explicitTarget: true, forcePrivate: true, showPrivateTip: true)
                }
            )
            return cell
        }
    }

    private func makeHighlightCell(at indexPath: IndexPath) -> UICollectionViewCell {
        let leadPad = waterfallLayout.sectionInsets.left
        let trailPad = waterfallLayout.sectionInsets.right
        let rows = highlightRows
        guard rows.indices.contains(indexPath.item) else {
            return UICollectionViewCell()
        }
        switch rows[indexPath.item] {
        case .loginPrompt:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: HomeLoginPromptCell.reuseIdentifier,
                for: indexPath
            ) as! HomeLoginPromptCell
            cell.updateHorizontalMargins(leading: leadPad, trailing: trailPad)
            cell.configure(language: PixAPRuntime.shared.settings.language)
            cell.onTapLogin = { [weak self] in
                if let onRequestLogin = self?.onRequestLogin {
                    onRequestLogin()
                } else {
                    PixAPNavigationBus.navigate(.login)
                }
            }
            return cell

        case .spotlights:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SpotlightCarouselCell.reuseIdentifier,
                for: indexPath
            ) as! SpotlightCarouselCell
            cell.updateHorizontalMargins(leading: leadPad, trailing: trailPad)
            cell.configure(spotlights: spotlights, title: spotlightTitle, moreTitle: moreTitle)
            cell.onOpenMore = { [weak self] in
                guard let self else { return }
                let listVC = SpotlightListViewController(initialArticles: self.spotlights)
                let nav = UINavigationController(rootViewController: listVC)
                nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
                if self.isPad {
                    // Requirement #6: Slightly narrower iPad Spotlight "更多" modal sheet, always 2 columns.
                    nav.modalPresentationStyle = .formSheet
                    nav.preferredContentSize = CGSize(width: 620, height: 700)
                } else {
                    nav.modalPresentationStyle = .pageSheet
                }
                self.present(nav, animated: true)
            }
            cell.onSelectSpotlight = { [weak self] spotlight, sourceView in
                guard let self else { return }
                let reader = SpotlightArticleViewController(spotlight: spotlight)
                reader.modalPresentationStyle = .fullScreen
                if let sourceView {
                    let options = reader.makeZoomOptions()
                    reader.preferredTransition = .zoom(options: options) { [weak sourceView] _ in
                        sourceView
                    }
                }
                self.present(reader, animated: true)
            }
            return cell

        case .feedHeader:
            let lang = PixAPRuntime.shared.settings.language
            if embeddedInHomeContainer {
                let sw = collectionView.dequeueReusableCell(withReuseIdentifier: HomeSubModeSwitcherCell.reuseID, for: indexPath) as! HomeSubModeSwitcherCell
                floatingModeSwitcher?.configure(titles: [PixAPL10n.text("recommend", language: lang, fallback: "推荐"), PixAPL10n.text("manga_tab_newest", language: lang, fallback: "最新")], selectedIndex: feedMode == .newestIllust ? 1 : 0)
                syncHomeFloatingSwitcher(fromScroll: false)
                return sw
            }
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: RecommendedUserStripCell.reuseIdentifier, for: indexPath) as! RecommendedUserStripCell
            cell.updateHorizontalMargins(leading: leadPad, trailing: trailPad)
            let headerTitle = feedMode == .recommended ? recommendTitle : feedMode.title(language: lang)
            cell.configure(users: feedMode == .recommended ? users : [], title: headerTitle, modeMenu: makeFeedModeMenu())
            cell.macSetOnRefresh { [weak self] in self?.macTriggerRefresh() }
            cell.onSelectUser = { [weak self] user in
                guard let self else { return }
                let profileVC = UserProfileViewController(userId: user.id, initialName: user.name, initialAvatarPath: user.avatarPath, initialAvatarUrl: user.avatarUrl)
                PixAPProfileZoomPresenter.present(profileVC, userId: user.id, from: self)
            }
            return cell
        }
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else {
            return
        }
        let pager = ArtworkPagerViewController(
            items: artworks,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.onBookmarkChanged = { [weak self] id, bookmarked in
            self?.applyExternalBookmarkState(id: id, isBookmarked: bookmarked)
        }
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let itemIndex = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: FeedSection.artworks.rawValue)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        fetchFeed(reset: false)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else {
            return nil
        }
        let item = artworks[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    self?.removeArtworksInPlace { $0.id == item.id }
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    self?.removeArtworksInPlace { $0.authorId == item.authorId }
                }
            },
            onSetBookmark: { [weak self] bookmarked, isPrivate in
                self?.handleBookmarkAction(
                    id: item.id,
                    explicitTarget: bookmarked,
                    forcePrivate: isPrivate,
                    showPrivateTip: isPrivate == true && bookmarked
                )
            }
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        (cell as? SpotlightCarouselCell)?.ensureVisibleTranslationsIfNeeded()
        guard FeedSection(rawValue: indexPath.section) == .artworks,
              !isFetching,
              !isWaitingForLoadMore,
              nextUrl != nil,
              !artworks.isEmpty else {
            return
        }
        let prefetchCount = isWideCanvas ? 12 : Self.loadMoreThreshold
        let threshold = max(artworks.count - prefetchCount, 0)
        guard indexPath.item >= threshold else { return }
        fetchFeed(reset: false)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        didApplyInitialOffset = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if !didApplyInitialOffset && scrollView.contentOffset.y > 0.5 { didApplyInitialOffset = true }
        if embeddedInHomeContainer { syncHomeFloatingSwitcher(fromScroll: true) }
        guard !isFetching, !isWaitingForLoadMore, let cursor = nextUrl, !cursor.isEmpty else { return }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 700 { fetchFeed(reset: false) }
    }

    private func syncHomeFloatingSwitcher(fromScroll: Bool) {
        guard let sw = floatingModeSwitcher else { return }
        let baseRestY: CGFloat
        if let idx = highlightRows.firstIndex(of: .feedHeader), let attrs = collectionView.layoutAttributesForItem(at: IndexPath(item: idx, section: FeedSection.highlights.rawValue)) {
            baseRestY = attrs.frame.minY
        } else {
            baseRestY = waterfallLayout.sectionInsets.top + (highlightRows.contains(.spotlights) ? SpotlightCarouselCell.preferredHeight(containerWidth: max(200, view.bounds.width)) + waterfallLayout.rowSpacing : 0)
        }
        let restY = max(4, baseRestY - (highlightRows.contains(.spotlights) ? 4 : 0))
        let offY = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        let dragging = collectionView.isTracking || collectionView.isDragging || collectionView.isDecelerating
        fromScroll ? sw.handleScroll(topPinnedY: view.safeAreaInsets.top + 4, restingOffsetY: restY, scrollOffsetPastTop: offY, isUserScrolling: dragging) : sw.syncLayout(topPinnedY: view.safeAreaInsets.top + 4, restingOffsetY: restY, scrollOffsetPastTop: offY, alignLeading: view.bounds.width >= 600, leadingInset: waterfallLayout.sectionInsets.left)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard let feedSection = FeedSection(rawValue: indexPath.section) else { return max(1, width * 1.25) }
        switch feedSection {
        case .highlights:
            let rows = highlightRows
            guard rows.indices.contains(indexPath.item) else { return RecommendedUserStripCell.preferredHeight }
            switch rows[indexPath.item] {
            case .loginPrompt: return HomeLoginPromptCell.preferredHeight
            case .spotlights: return SpotlightCarouselCell.preferredHeight(containerWidth: width)
            case .feedHeader: return embeddedInHomeContainer ? HomeSubModeSwitcherCell.preferredHeight : RecommendedUserStripCell.preferredHeight
            }
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
            return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        guard let feedSection = FeedSection(rawValue: section) else { return 0 }
        if feedSection == .highlights { return 1 }
        // 用户决策：每次瀑布流布局直接基于实时容器宽高计算列数，确保横屏启动与 OOBE 结束后第 1 帧即为目标列数。
        let cvSize = collectionView.bounds.size
        let liveSize = (cvSize.width > 1 && cvSize.height > 1)
            ? cvSize
            : ((view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size)
        let liveCols = max(1, NativeCoreService.shared.currentDisplayConfig(containerSize: liveSize).columns)
        if config.columns != liveCols {
            config = NativeCoreService.shared.currentDisplayConfig(containerSize: liveSize)
        }
        return liveCols
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        FeedSection(rawValue: section) == .highlights
    }
}

// MARK: - Spotlight header

/// Compact horizontal spotlight carousel with a title / "more" bar.
private final class SpotlightCarouselCell: UICollectionViewCell,
    UICollectionViewDataSource,
    UICollectionViewDelegate {

    static let reuseIdentifier = "SpotlightCarouselCell"

    private static let topInset: CGFloat = 2
    private static let gap: CGFloat = 6
    private static let bottomInset: CGFloat = 2

    private static func titleFont() -> UIFont {
        UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: .systemFont(ofSize: 24, weight: .bold))
    }

    private static func dynamicTitleHeight() -> CGFloat {
        max(32, ceil(titleFont().lineHeight) + 4)
    }

    static func preferredHeight(containerWidth: CGFloat) -> CGFloat {
        topInset + dynamicTitleHeight() + gap + cardHeight(containerWidth: containerWidth) + bottomInset
    }

    private static func cardHeight(containerWidth: CGFloat) -> CGFloat {
        containerWidth >= 600 ? 168 : 144
    }

    private static func cardWidth(containerWidth: CGFloat) -> CGFloat {
        if containerWidth >= 600 {
            return 276
        }
        let available = max(200, containerWidth - 52)
        return min(236, available)
    }

    var onOpenMore: (() -> Void)?
    var onSelectSpotlight: ((SpotlightItem, UIView?) -> Void)?

    private let titleLabel = UILabel()
    private let moreButton = UIButton(type: .system)
    private let carouselLayout = UICollectionViewFlowLayout()
    private lazy var carousel = UICollectionView(frame: .zero, collectionViewLayout: carouselLayout)
    private var spotlights: [SpotlightItem] = []
    private var titleLeadingConstraint: NSLayoutConstraint?
    private var moreTrailingConstraint: NSLayoutConstraint?

    func updateHorizontalMargins(leading: CGFloat, trailing: CGFloat) {
        titleLeadingConstraint?.constant = leading
        moreTrailingConstraint?.constant = -trailing
        let targetInset = UIEdgeInsets(top: 0, left: leading, bottom: 0, right: trailing)
        if carouselLayout.sectionInset != targetInset {
            carouselLayout.sectionInset = targetInset
            carouselLayout.invalidateLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {}

    override func prepareForReuse() {
        super.prepareForReuse()
        onOpenMore = nil
        onSelectSpotlight = nil
        // Preserve `spotlights` and `carousel` scroll offset across reloads so
        // unchanged Spotlight payloads never jump back to the leading edge.
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let containerW = contentView.bounds.width > 1
            ? contentView.bounds.width
            : (UIDevice.current.isPadOrMac ? 1024 : 390)
        let isWide = containerW >= 600
        let targetSpacing: CGFloat = PixAPLayoutTokens.gridSpacing(isPadLayout: isWide)
        if carouselLayout.minimumLineSpacing != targetSpacing {
            carouselLayout.minimumLineSpacing = targetSpacing
            // Spacing alone does not relayout the carousel; without this a
            // split-view resize crossing 600 kept the stale gutter whenever
            // the card size happened not to change.
            carouselLayout.invalidateLayout()
        }
        let headerHeight = Self.topInset + Self.dynamicTitleHeight() + Self.gap + Self.bottomInset
        let cardHeight = carousel.bounds.height > 1
            ? carousel.bounds.height
            : max(1, contentView.bounds.height - headerHeight)
        let size = CGSize(width: Self.cardWidth(containerWidth: containerW), height: cardHeight)
        if carouselLayout.itemSize != size {
            carouselLayout.itemSize = size
            carouselLayout.invalidateLayout()
        }
    }

    func configure(spotlights: [SpotlightItem], title: String, moreTitle: String) {
        if titleLabel.text != title {
            titleLabel.text = title
        }
        if moreButton.configuration?.title != moreTitle {
            var configuration = moreButton.configuration
            configuration?.title = moreTitle
            moreButton.configuration = configuration
        }
        if self.spotlights == spotlights {
            ensureVisibleTranslationsIfNeeded()
            return
        }
        let previousIDs = self.spotlights.map(\.id)
        let nextIDs = spotlights.map(\.id)
        self.spotlights = spotlights
        carousel.reloadData()
        if previousIDs != nextIDs {
            carousel.setContentOffset(.zero, animated: false)
        }
    }

    private func buildView() {
        contentView.backgroundColor = .clear

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = Self.titleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        var moreConfiguration = UIButton.Configuration.filled()
        moreConfiguration.cornerStyle = .capsule
        moreConfiguration.baseBackgroundColor = .tertiarySystemFill
        moreConfiguration.baseForegroundColor = .secondaryLabel
        moreConfiguration.image = UIImage(
            systemName: "chevron.forward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        )
        moreConfiguration.imagePlacement = .trailing
        moreConfiguration.imagePadding = 3
        moreConfiguration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 9)
        let moreFont = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13, weight: .medium))
        moreConfiguration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = moreFont
            return outgoing
        }
        moreButton.configuration = moreConfiguration
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        moreButton.setContentHuggingPriority(.required, for: .horizontal)
        moreButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        moreButton.addTarget(self, action: #selector(handleMore), for: .touchUpInside)

        carouselLayout.scrollDirection = .horizontal
        carouselLayout.minimumLineSpacing = PixAPLayoutTokens.gridSpacingPhone
        carouselLayout.minimumInteritemSpacing = 0
        carouselLayout.sectionInset = UIEdgeInsets(top: 0, left: PixAPLayoutTokens.pageSideInsetPad, bottom: 0, right: PixAPLayoutTokens.pageSideInsetPad)

        carousel.translatesAutoresizingMaskIntoConstraints = false
        carousel.backgroundColor = .clear
        carousel.showsHorizontalScrollIndicator = false
        carousel.alwaysBounceHorizontal = true
        carousel.contentInsetAdjustmentBehavior = .never
        carousel.dataSource = self
        carousel.delegate = self
        carousel.register(
            SpotlightCardCell.self,
            forCellWithReuseIdentifier: SpotlightCardCell.reuseIdentifier
        )

        contentView.addSubview(titleLabel)
        contentView.addSubview(moreButton)
        contentView.addSubview(carousel)

        let titleLead = titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPad)
        let moreTrail = moreButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPad)
        titleLeadingConstraint = titleLead
        moreTrailingConstraint = moreTrail

        NSLayoutConstraint.activate([
            titleLead,
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.topInset),
            titleLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -8),

            moreTrail,
            moreButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),

            carousel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            carousel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            carousel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: Self.gap),
            carousel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.bottomInset)
        ])
    }

    @objc private func handleMore() {
        onOpenMore?()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        spotlights.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SpotlightCardCell.reuseIdentifier,
            for: indexPath
        ) as! SpotlightCardCell
        cell.configure(with: spotlights[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard spotlights.indices.contains(indexPath.item) else { return }
        let sourceView = collectionView.cellForItem(at: indexPath)?.contentView
        onSelectSpotlight?(spotlights[indexPath.item], sourceView)
    }

    func ensureVisibleTranslationsIfNeeded() {
        for cell in carousel.visibleCells {
            (cell as? SpotlightCardCell)?.ensureTranslationIfNeeded()
        }
    }

    func refreshTranslations() {
        carousel.reloadData()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? SpotlightCardCell)?.ensureTranslationIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? SpotlightCardCell)?.cancelTranslation()
    }
}

/// Rounded spotlight card showing the thumbnail with a legible title overlay.
private final class SpotlightCardCell: UICollectionViewCell {
    static let reuseIdentifier = "SpotlightCardCell"

    private let imageView = UIImageView()
    private let categoryBadge = UILabel()
    private let captionGradientView = UIImageView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var imageToken: UUID?
    private var headlineTranslationHandle: TranslationHandle?
    private var subtitleTranslationHandle: TranslationHandle?
    private var hasResolvedHeadline = false
    private var hasResolvedSubtitle = false
    private var representedItem: SpotlightItem?

    /// Static, softly fading scrim rendered once into a bitmap. Preferring a
    /// rendered gradient over a live blur keeps the caption crisp and avoids
    /// the hard cut-off line a backdrop blur leaves behind.
    private static let captionGradientImage: UIImage = {
        let size = CGSize(width: 1, height: 148)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cgContext = context.cgContext
            let colors = [
                UIColor.black.withAlphaComponent(0).cgColor,
                UIColor.black.withAlphaComponent(0.32).cgColor,
                UIColor.black.withAlphaComponent(0.80).cgColor
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0.0, 0.42, 1.0]
            ) else { return }
            cgContext.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: 0, y: size.height),
                options: []
            )
        }
    }()

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        headlineTranslationHandle?.cancel()
        subtitleTranslationHandle?.cancel()
        NativeArtworkImageLoader.shared.cancel(imageToken)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        hasResolvedHeadline = false
        hasResolvedSubtitle = false
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedItem = nil
        imageView.image = nil
        titleLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
    }

    func cancelTranslation() {
        headlineTranslationHandle?.cancel()
        headlineTranslationHandle = nil
        subtitleTranslationHandle?.cancel()
        subtitleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
        TranslationRevealAnimator.cancelAnimations(on: subtitleLabel)
    }

    func ensureTranslationIfNeeded() {
        guard let item = representedItem, TranslationService.shared.canTranslate else { return }
        let parsed = item.parsedTitles
        if !hasResolvedHeadline && headlineTranslationHandle == nil && !parsed.headline.isEmpty {
            var completedSync = false
            let h = TranslationService.shared.translate(
                text: parsed.headline,
                priority: .high,
                debounceMs: 180
            ) { [weak self] result in
                completedSync = true
                guard let self, self.representedItem == item else { return }
                self.headlineTranslationHandle = nil
                switch result {
                case .translated(let out, let fromCache):
                    self.hasResolvedHeadline = true
                    if out != parsed.headline {
                        TranslationRevealAnimator.applyMagicSweep(to: self.titleLabel, newText: out, animated: !fromCache)
                    }
                case .skipped:
                    self.hasResolvedHeadline = true
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync { headlineTranslationHandle = h }
        }
        if !hasResolvedSubtitle && subtitleTranslationHandle == nil, let sub = parsed.subtitle, !sub.isEmpty {
            var completedSync = false
            let h = TranslationService.shared.translate(
                text: sub,
                priority: .high,
                debounceMs: 180
            ) { [weak self] result in
                completedSync = true
                guard let self, self.representedItem == item else { return }
                self.subtitleTranslationHandle = nil
                switch result {
                case .translated(let out, let fromCache):
                    self.hasResolvedSubtitle = true
                    if out != sub {
                        TranslationRevealAnimator.applyMagicSweep(to: self.subtitleLabel, newText: out, animated: !fromCache)
                    }
                case .skipped:
                    self.hasResolvedSubtitle = true
                case .fallbackOriginal:
                    break
                }
            }
            if !completedSync { subtitleTranslationHandle = h }
        }
    }

    func configure(with item: SpotlightItem) {
        representedItem = item
        let style = SpotlightCategoryStyle.resolve(for: item)
        categoryBadge.text = "  \(style.displayLabel)  "
        categoryBadge.backgroundColor = style.accentColor.withAlphaComponent(0.92)
        let parsed = item.parsedTitles
        titleLabel.text = parsed.headline
        if let sub = parsed.subtitle, !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
            accessibilityLabel = "\(parsed.headline)，\(sub)"
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
            accessibilityLabel = parsed.headline
        }

        cancelTranslation()
        hasResolvedHeadline = false
        hasResolvedSubtitle = false
        ensureTranslationIfNeeded()

        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.thumbnailPath,
            url: item.thumbnailUrl,
            maxPixelDimension: 768
        ) {
            imageView.setArtworkImage(cached, animated: false)
            return
        }
        imageView.image = nil
        imageView.alpha = 0
        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.thumbnailPath,
            url: item.thumbnailUrl,
            maxPixelDimension: 768,
            associatedView: imageView
        ) { [weak self] image in
            guard let self, self.representedItem == item, let image else { return }
            self.imageView.setArtworkImage(image, animated: true)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let targetCornerRadius: CGFloat = PixAPLayoutTokens.spotlightCardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        if contentView.layer.cornerRadius != targetCornerRadius {
            contentView.layer.cornerRadius = targetCornerRadius
        }
    }

    private func buildView() {
        contentView.backgroundColor = .pixapCardBackground
        contentView.clipsToBounds = true
        contentView.layer.cornerRadius = PixAPLayoutTokens.spotlightCardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        contentView.layer.cornerCurve = .continuous

        isAccessibilityElement = true
        accessibilityTraits = .button

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.backgroundColor = .tertiarySystemFill
        contentView.addSubview(imageView)

        categoryBadge.translatesAutoresizingMaskIntoConstraints = false
        categoryBadge.font = .systemFont(ofSize: 10.5, weight: .bold)
        categoryBadge.textColor = .white
        categoryBadge.backgroundColor = tintColor
        categoryBadge.layer.cornerRadius = 9
        categoryBadge.layer.cornerCurve = .continuous
        categoryBadge.clipsToBounds = true
        contentView.addSubview(categoryBadge)

        captionGradientView.translatesAutoresizingMaskIntoConstraints = false
        captionGradientView.image = Self.captionGradientImage
        captionGradientView.contentMode = .scaleToFill
        captionGradientView.isUserInteractionEnabled = false
        contentView.addSubview(captionGradientView)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)
        contentView.addSubview(textStack)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            categoryBadge.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardBadgeInset),
            categoryBadge.heightAnchor.constraint(equalToConstant: 20),

            captionGradientView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            captionGradientView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            captionGradientView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            captionGradientView.heightAnchor.constraint(equalTo: contentView.heightAnchor, multiplier: 0.68),

            textStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: PixAPLayoutTokens.spotlightCardTextInset),
            textStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.spotlightCardTextInset),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 12)
        ])
    }
}

// MARK: - Recommended author strip

/// Compact row with the recommendation title on the leading edge and a
/// horizontally scrolling list of circular author avatars.
final class RecommendedUserStripCell: UICollectionViewCell {
    static let reuseIdentifier = "RecommendedUserStripCell"

    private static func titleFont() -> UIFont {
        UIFontMetrics(forTextStyle: .title2)
            .scaledFont(for: .systemFont(ofSize: 22, weight: .bold))
    }

    static var preferredHeight: CGFloat {
        max(56, ceil(titleFont().lineHeight) + 22)
    }

    var onSelectUser: ((RecommendedUserItem) -> Void)?

    let titleButton = UIButton(type: .system)
    let scrollView = UIScrollView()
    let stackView = UIStackView()
    private var users: [RecommendedUserItem] = []
    private var lastTitle: String?
    private var lastContentSizeCategory: UIContentSizeCategory?
    private var avatarTokens: [UUID] = []
    private var titleLeadingConstraint: NSLayoutConstraint?
    var titleTrailingConstraint: NSLayoutConstraint?

    func updateHorizontalMargins(leading: CGFloat, trailing: CGFloat) {
        titleLeadingConstraint?.constant = leading; if macUpdateHorizontalMargins(trailing: trailing) { return }
        titleTrailingConstraint?.constant = -trailing
        let targetInset = UIEdgeInsets(top: 0, left: 0, bottom: 0, right: trailing)
        if scrollView.contentInset != targetInset {
            scrollView.contentInset = targetInset
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        avatarTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onSelectUser = nil; macSetOnRefresh(nil)
        titleButton.menu = nil
        // Preserve `users` and avatar subviews across reloads so unchanged author
        // lists never tear down and flicker during pagination or metadata refreshes.
    }

    func configure(users: [RecommendedUserItem], title: String, modeMenu: UIMenu) {
        let currentCategory = traitCollection.preferredContentSizeCategory
        if lastTitle != title || lastContentSizeCategory != currentCategory {
            lastTitle = title
            lastContentSizeCategory = currentCategory
            var cfg = UIButton.Configuration.plain()
            cfg.title = title
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.image = UIImage(
                systemName: "chevron.down",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)
            )
            cfg.imagePlacement = .trailing
            cfg.imagePadding = 5
            cfg.baseForegroundColor = .label
            cfg.contentInsets = .zero
            let font = Self.titleFont()
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = font
                out.foregroundColor = UIColor.label
                return out
            }
            cfg.imageColorTransformer = UIConfigurationColorTransformer { _ in .secondaryLabel }
            titleButton.configuration = cfg
        }
        titleButton.menu = modeMenu
        titleButton.showsMenuAsPrimaryAction = true
        scrollView.isHidden = users.isEmpty; macSyncRefreshAccessibilityLabel()

        let needsRebuild = (self.users != users) || (stackView.arrangedSubviews.count != users.count)
        guard needsRebuild else { return }
        self.users = users
        rebuildUsers()
    }

    private func buildView() {
        contentView.backgroundColor = .clear

        titleButton.translatesAutoresizingMaskIntoConstraints = false
        titleButton.contentHorizontalAlignment = .leading
        titleButton.titleLabel?.adjustsFontForContentSizeCategory = true
        titleButton.titleLabel?.numberOfLines = 1
        titleButton.titleLabel?.lineBreakMode = .byTruncatingTail
        titleButton.setContentHuggingPriority(.required, for: .horizontal)
        titleButton.setContentCompressionResistancePriority(UILayoutPriority(760), for: .horizontal)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInsetAdjustmentBehavior = .never

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .fill
        stackView.distribution = .fill
        stackView.spacing = 8

        scrollView.addSubview(stackView)
        contentView.addSubview(titleButton)
        contentView.addSubview(scrollView)

        let titleLead = titleButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        titleLeadingConstraint = titleLead
        if macBuildRefreshButtonLayout(titleLead: titleLead) { return }
        let titleTrail = titleButton.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12)
        titleTrailingConstraint = titleTrail

        NSLayoutConstraint.activate([
            titleLead,
            titleTrail,
            titleButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            scrollView.leadingAnchor.constraint(equalTo: titleButton.trailingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            scrollView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            scrollView.heightAnchor.constraint(equalToConstant: 38),

            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor)
        ])
    }

    private func rebuildUsers() {
        avatarTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        avatarTokens.removeAll()

        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for (index, user) in users.enumerated() {
            stackView.addArrangedSubview(makeUserItem(user, index: index))
        }
        scrollView.setContentOffset(.zero, animated: false)
    }

    private func makeUserItem(_ user: RecommendedUserItem, index: Int) -> UIView {
        let container = UIControl()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.tag = index
        container.isAccessibilityElement = true
        container.accessibilityLabel = user.name
        container.accessibilityTraits = .button
        container.addTarget(self, action: #selector(handleUserTap(_:)), for: .touchUpInside)

        let avatarView = UIImageView()
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .center
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.tintColor = .tertiaryLabel
        avatarView.image = UIImage(systemName: "person.fill")
        avatarView.layer.cornerRadius = 19
        avatarView.layer.cornerCurve = .continuous
        avatarView.clipsToBounds = true

        container.addSubview(avatarView)

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 38),

            avatarView.widthAnchor.constraint(equalToConstant: 38),
            avatarView.heightAnchor.constraint(equalToConstant: 38),
            avatarView.topAnchor.constraint(equalTo: container.topAnchor),
            avatarView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            avatarView.centerXAnchor.constraint(equalTo: container.centerXAnchor)
        ])

        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: user.avatarPath,
            url: user.avatarUrl,
            maxPixelDimension: 256
        ) {
            avatarView.image = cached
            avatarView.tintColor = nil
            avatarView.contentMode = .scaleAspectFill
        } else if let token = NativeArtworkImageLoader.shared.loadImage(
            path: user.avatarPath,
            url: user.avatarUrl,
            maxPixelDimension: 256,
            associatedView: avatarView,
            completion: { [weak avatarView] image in
                guard let avatarView, let image else { return }
                UIView.transition(
                    with: avatarView,
                    duration: 0.22,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: {
                        avatarView.image = image
                        avatarView.tintColor = nil
                        avatarView.contentMode = .scaleAspectFill
                    },
                    completion: nil
                )
            }
        ) {
            avatarTokens.append(token)
        }

        return container
    }

    @objc private func handleUserTap(_ sender: UIControl) {
        guard users.indices.contains(sender.tag) else { return }
        onSelectUser?(users[sender.tag])
    }
}

// MARK: - Home Logged-Out Login Suggestion Card

/// Compact native card displayed at the top of the Home feed when the user is logged out.
private final class HomeLoginPromptCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeLoginPromptCell"

    private static func titleFont() -> UIFont {
        UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
    }

    private static func subtitleFont() -> UIFont {
        UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: .systemFont(ofSize: 12.5))
    }

    static var preferredHeight: CGFloat {
        let contentH = ceil(titleFont().lineHeight) + ceil(subtitleFont().lineHeight) * 2 + 30
        return max(78, contentH)
    }

    var onTapLogin: (() -> Void)?

    private let cardView = UIView()
    private let iconBadge = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let loginButton = UIButton(type: .system)
    private var cardLeadingConstraint: NSLayoutConstraint?
    private var cardTrailingConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateCardBorderColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTapLogin = nil
    }

    func updateHorizontalMargins(leading: CGFloat, trailing: CGFloat) {
        cardLeadingConstraint?.constant = leading
        cardTrailingConstraint?.constant = -trailing
    }

    func configure(language: AppLanguage) {
        titleLabel.text = PixAPL10n.text("home_login_card_title", language: language, fallback: "登录 Pixiv 账号")
        subtitleLabel.text = PixAPL10n.text(
            "home_login_card_subtitle",
            language: language,
            fallback: "获取个性化推荐、排行榜与收藏同步"
        )
        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        var attrs = AttributeContainer()
        attrs.font = .systemFont(ofSize: 13, weight: .semibold)
        cfg.attributedTitle = AttributedString(
            PixAPL10n.text("login", language: language, fallback: "登录"),
            attributes: attrs
        )
        loginButton.configuration = cfg
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        accessibilityIdentifier = "home-login-prompt-card"

        cardView.backgroundColor = .pixapCardBackground
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.5
        updateCardBorderColor()
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleLoginTap))
        cardView.addGestureRecognizer(tap)

        iconBadge.backgroundColor = tintColor.withAlphaComponent(0.14)
        iconBadge.layer.cornerRadius = 19
        iconBadge.layer.cornerCurve = .continuous
        iconBadge.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = UIImage(systemName: "person.crop.circle.badge.plus")
        iconView.tintColor = tintColor
        iconView.contentMode = .scaleAspectFit
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.addSubview(iconView)

        titleLabel.font = Self.titleFont()
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1

        subtitleLabel.font = Self.subtitleFont()
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        loginButton.setContentHuggingPriority(.required, for: .horizontal)
        loginButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        loginButton.addTarget(self, action: #selector(handleLoginTap), for: .touchUpInside)
        loginButton.accessibilityIdentifier = "home-login-prompt-button"

        let rowStack = UIStackView(arrangedSubviews: [iconBadge, textStack, loginButton])
        rowStack.axis = .horizontal
        rowStack.alignment = .center
        rowStack.spacing = 12
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(rowStack)

        let lead = cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        let trail = cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        cardLeadingConstraint = lead
        cardTrailingConstraint = trail

        NSLayoutConstraint.activate([
            lead,
            trail,
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),

            iconBadge.widthAnchor.constraint(equalToConstant: 38),
            iconBadge.heightAnchor.constraint(equalToConstant: 38),
            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            rowStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 14),
            rowStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -14),
            rowStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 10),
            rowStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
        ])
    }

    private func updateCardBorderColor() {
        cardView.layer.borderColor = UIColor.separator
            .resolvedColor(with: traitCollection)
            .withAlphaComponent(0.22)
            .cgColor
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        iconBadge.backgroundColor = tintColor.withAlphaComponent(0.14)
        iconView.tintColor = tintColor
    }

    @objc private func handleLoginTap() {
        onTapLogin?()
    }
}
