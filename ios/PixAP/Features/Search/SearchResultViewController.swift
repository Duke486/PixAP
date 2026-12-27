import SwiftUI
import PixAPCore
import UIKit

// MARK: - Search Result Filter State

struct NativeSearchFilterState: Equatable {
    var sort: String = "date_desc"
    var searchTarget: String = "partial_match_for_tags"
    var ugoiraFilter: Int = 0 // 0=all, 1=only, 2=none
    var starValue: Int = 0 // Pixiv users入り tag suffix
    var minBookmarks: Int = 0 // Client-side numeric totalBookmarks threshold
    var datePreset: String = "none" // none, day1, week1, month1, month6, year1, custom
    var customStartDate: Date?
    var customEndDate: Date?
    var searchAIType: Int = 0 // 0=all (AI+human), 1=human only (hide AI), 2=AI only
    var rememberSelection: Bool = false
    var popularPreview: Bool = false

    static let starNumbers = [0, 100, 250, 500, 1000, 5000, 10000, 20000, 30000, 50000, 100000]
    static let minBookmarkNumbers = [0, 50, 100, 500, 1000, 5000, 10000]

    func sheetActiveFilterCount(includesUgoira: Bool) -> Int {
        var c = 0
        if searchTarget != "partial_match_for_tags" { c += 1 }
        if includesUgoira && ugoiraFilter != 0 { c += 1 }
        return c
    }

    func activeFilterCount(includesUgoira: Bool) -> Int {
        var c = sheetActiveFilterCount(includesUgoira: includesUgoira)
        if sort != "date_desc" || popularPreview { c += 1 }
        if searchAIType != 0 { c += 1 }
        if starValue > 0 { c += 1 }
        if minBookmarks > 0 { c += 1 }
        if datePreset != "none" { c += 1 }
        return c
    }

    var activeFilterCount: Int {
        activeFilterCount(includesUgoira: true)
    }

    func resolvedDateRange() -> (start: Date, end: Date)? {
        let now = Date()
        let cal = Calendar.current
        switch datePreset {
        case "day1":
            return (cal.date(byAdding: .day, value: -1, to: now) ?? now, now)
        case "week1":
            return (cal.date(byAdding: .day, value: -7, to: now) ?? now, now)
        case "month1":
            return (cal.date(byAdding: .day, value: -30, to: now) ?? now, now)
        case "month6":
            return (cal.date(byAdding: .day, value: -180, to: now) ?? now, now)
        case "year1":
            return (cal.date(byAdding: .day, value: -365, to: now) ?? now, now)
        case "custom":
            if let s = customStartDate, let e = customEndDate {
                return s <= e ? (s, e) : (e, s)
            }
            return nil
        default:
            return nil
        }
    }

    mutating func reset() {
        sort = "date_desc"
        searchTarget = "partial_match_for_tags"
        ugoiraFilter = 0
        starValue = 0
        minBookmarks = 0
        datePreset = "none"
        customStartDate = nil
        customEndDate = nil
        searchAIType = 0
        popularPreview = false
    }
}

// MARK: - SearchResultViewController

/// Pure Swift native Search Results screen replacing Flutter `ResultPage` +
/// `ResultIllustList` + `SearchResultChromeOverlay` on iOS & iPadOS.
///
/// Supports:
/// - Liquid Glass header (Back + editable Query Capsule + Illust/Artist segments)
/// - Scrollable Liquid Glass quick-filter pills (`UIMenu`) + SwiftUI full filter/date sheets
/// - Native `WaterfallLayout` + `ArtworkGridCell` with AI translation & 2-line titles
/// - Full native iOS Zoom Transition (`ArtworkZoomSourceProviding`) 一镜到底 to/from `ArtworkPagerViewController`
/// - Native Artist search cards (`NativeArtistPreviewCell`) with inline follow & preview zoom
final class SearchResultViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding,
    UITextFieldDelegate
{
    private var queryWord: String
    private let sessionKey = UUID().uuidString

    var onEditQuery: ((String) -> Void)?

    // State
    private var selectedTab = 0 // 0 = Illust, 1 = Manga, 2 = Novel, 3 = Artist
    private var followGenerationByUserId: [Int: UInt64] = [:]
    private var isPremium = false
    private var filterState = NativeSearchFilterState()

    private var illustArtworks: [ArtworkCardItem] = []
    private var illustNextUrl: String?
    private var isLoadingIllusts = false
    private var hasLoadedIllusts = false
    private var illustError: String?
    private var illustRequestToken = 0
    private var illustAutoFillRemaining = 1

    private var mangaArtworks: [ArtworkCardItem] = []
    private var mangaNextUrl: String?
    private var isLoadingManga = false
    private var hasLoadedManga = false
    private var mangaError: String?
    private var mangaRequestToken = 0
    private var illustDatasetResetGeneration = 0
    private var mangaDatasetResetGeneration = 0
    private var mangaAutoFillRemaining = 1

    var novels: [PixivNovel] = []
    private var novelBookmarkInFlightTokens: [Int: UUID] = [:]
    private var novelsNextUrl: String?
    private var isLoadingNovels = false
    private var hasLoadedNovels = false
    private var novelsError: String?
    private var novelRequestToken = 0
    private var novelDatasetResetGeneration = 0
    private var novelAutoFillRemaining = 1
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()

    var artists: [UserPreviewItem] = []
    private var artistsNextUrl: String?
    private var isLoadingArtists = false
    private var hasLoadedArtists = false
    private var artistsError: String?
    private var artistRequestToken = 0

    var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var pendingTranslationReload = false
    private var pendingCoreRefetch = false

    private weak var activePager: ArtworkPagerViewController?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var activeArtistZoomID: Int?

    // Header UI
    // 用户决策：搜索结果页搜索框（含右侧领域下拉）与左上返回永久置顶常驻，并配合原生软边缘渐进式模糊；
    // 筛选栏仅在上滑浏览内容时平滑收起、下滑立即浮现；下滚超半页右下角浮现稍大的磨砂液态玻璃回顶按钮，顶部搜索框无需伸缩。
    private let pinnedSearchBarRow = PassthroughContainerView()
    private let searchBarEdgeInteraction = UIScrollEdgeElementContainerInteraction()
    private let queryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let filterVisibility = ScrollDirectionBarVisibilityController()
    private let queryIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private let queryLabel = UILabel()
    private let queryButton = UIButton(type: .custom)
    private let domainDivider = UIView()
    private let domainMenuButton = UIButton(type: .system)

    // Pinned top corner Liquid Glass buttons (left: Back always pinned; right: Subscribe query + Back-to-Top)
    private let backButton = UIButton(type: .system)
    private let subscribeQueryButton = UIButton(type: .system)
    private let scrollToTopButton = UIButton(type: .system)
    private var scrollToTopVisible = false

    // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手动逐字输入时不中途劫持。
    private var lastAutoNavigatedURL: String?
    private var lastAutoNavigatedAt: CFTimeInterval = 0
    private weak var standaloneEditAlert: UIAlertController?
    weak var standaloneSearchField: UITextField?
    private var pendingStandalonePasteAutoJump = false
    private var lastLayoutSafeAreaInsets: UIEdgeInsets = .zero
    private var lastLayoutContainerWidth: CGFloat = 0

    private let filterScrollView = SearchFilterScrollView()
    private let filterStack = UIStackView()
    private var filterStackLeadingConstraint: NSLayoutConstraint?
    private var filterStackTrailingConstraint: NSLayoutConstraint?
    private var searchRowLeadingConstraint: NSLayoutConstraint?
    private var searchRowTrailingConstraint: NSLayoutConstraint?
    private var queryTrailingToSubscribeConstraint: NSLayoutConstraint?
    private var subscribeTrailingToSafeConstraint: NSLayoutConstraint?
    private let filterSheetButton = UIButton(type: .system)
    // 用户决策：搜索筛选栏中的「AI 作品筛选」采用紧凑的液态玻璃下拉胶囊（默认显示「含AI」，菜单顺序：全部（含AI）、只看手绘、只看AI），不占用三段切换条宽度。
    private let aiMenuButton = UIButton(type: .system)
    private let sortMenuButton = UIButton(type: .system)
    private let minBookmarksMenuButton = UIButton(type: .system)
    private let starMenuButton = UIButton(type: .system)
    private let dateMenuButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)

    // Lists
    let waterfallLayout = WaterfallLayout()
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let illustRefresh = UIRefreshControl()

    private let novelLayout = UICollectionViewFlowLayout()
    lazy var novelCollectionView = UICollectionView(frame: .zero, collectionViewLayout: novelLayout)
    private let novelRefresh = UIRefreshControl()

    private let artistLayout = UICollectionViewFlowLayout()
    lazy var artistCollectionView = UICollectionView(frame: .zero, collectionViewLayout: artistLayout)
    private let artistRefresh = UIRefreshControl()

    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyStateStack = UIStackView()
    private let emptyLabel = UILabel()
    private let loadMoreEmptyButton = UIButton(type: .system)
    private let errorStateView = NativeErrorStateView()

    private var displayedArtworks: [ArtworkCardItem] {
        selectedTab == 1 ? mangaArtworks : illustArtworks
    }

    private var isPad: Bool {
        UIDevice.current.isPadOrMac && view.bounds.width >= 600
    }

    init(word: String, initialDomainIndex: Int? = nil) {
        self.queryWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if let initialDomainIndex {
            self.selectedTab = min(max(0, initialDomainIndex), 3)
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(word:)")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        view.accessibilityIdentifier = "native-search-result"
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }

        buildCollectionViews()
        buildHeader()
        buildStatusViews()
        updateDomainMenuAppearance()
        updateFilterPillsAppearance()
        updateTabVisibility()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapAccountDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleNovelBookmarkDidChange(_:)), name: .pixapNovelBookmarkDidChange, object: nil)
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: illustCollectionView) { [weak self] indexPath in
            guard let self else { return nil }
            let list = self.displayedArtworks
            return list.indices.contains(indexPath.item) ? list[indexPath.item] : nil
        }

        loadInitialPreferencesAndFetch()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            pendingTranslationReload = false
            config = liveDisplayConfig()
            waterfallLayout.defaultColumns = max(1, config.columns)
            applyLayoutMetrics()
            refreshLocalizedChrome()
            resetAllTabsForNewQuery()
            return
        }
        let configChanged = syncDisplayConfigFromDefaults()
        if pendingTranslationReload {
            pendingTranslationReload = false
            if !configChanged {
                illustCollectionView.reloadData()
                novelCollectionView.reloadData()
                artistCollectionView.reloadData()
            }
            updateStatusViews()
        } else if selectedTab == 2 {
            for cell in novelCollectionView.visibleCells {
                (cell as? NativeNovelSearchResultCell)?.ensureTranslationIfNeeded()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
        for cell in novelCollectionView.visibleCells {
            (cell as? NativeNovelSearchResultCell)?.cancelTranslation()
        }
    }

    func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    @discardableResult
    private func syncDisplayConfigFromDefaults() -> Bool {
        let live = liveDisplayConfig()
        guard live != config else { return false }
        config = live
        waterfallLayout.defaultColumns = max(1, config.columns)
        applyLayoutMetrics()
        waterfallLayout.invalidateLayout()
        illustCollectionView.reloadData()
        novelCollectionView.reloadData()
        artistCollectionView.reloadData()
        return true
    }

    private func refreshLocalizedChrome() {
        let lang = PixAPRuntime.shared.settings.language
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        scrollToTopButton.accessibilityLabel = PixAPL10n.text("back_to_top", language: lang, fallback: "返回顶部")
        updateDomainMenuAppearance()
        updateFilterPillsAppearance()
        updateStatusViews()
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.contains(.other) {
                updateSubscribeQueryButton()
            }
            if category.contains(.language) {
                refreshLocalizedChrome()
            }
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                applyLayoutMetrics()
                waterfallLayout.invalidateLayout()
                if isPixAPActivelyVisible {
                    illustCollectionView.reloadData()
                    novelCollectionView.reloadData()
                    artistCollectionView.reloadData()
                } else {
                    pendingTranslationReload = true
                }
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        if notification.name == .pixapAccountDidChange {
            artworkPrefetcher?.cancelAll()
            novelBookmarkInFlightTokens.removeAll()
            invalidateInFlightRequestsForAllTabs()
        }
        config = liveDisplayConfig()
        waterfallLayout.defaultColumns = max(1, config.columns)
        refreshLocalizedChrome()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            pendingTranslationReload = false
            applyLayoutMetrics()
            resetAllTabsForNewQuery()
        } else {
            pendingCoreRefetch = true
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMetrics()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
        updateFloatingChromeForActiveScrollView(animated: false)
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            illustCollectionView.reloadData()
            novelCollectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    // MARK: - Build UI

    private func buildCollectionViews() {
        waterfallLayout.delegate = self
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.keyboardDismissMode = .onDrag
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self else { return nil }
                let list = self.displayedArtworks
                return list.indices.contains(indexPath.item) ? list[indexPath.item] : nil
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        illustCollectionView.prefetchDataSource = prefetcher
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        illustRefresh.addTarget(self, action: #selector(handleIllustRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = illustRefresh
        illustCollectionView.topEdgeEffect.style = .soft
        view.addSubview(illustCollectionView)

        novelLayout.scrollDirection = .vertical
        novelLayout.minimumLineSpacing = PixAPLayoutTokens.gridSpacingPhone
        novelLayout.minimumInteritemSpacing = PixAPLayoutTokens.gridSpacingPhone
        novelCollectionView.backgroundColor = .clear
        novelCollectionView.alwaysBounceVertical = true
        novelCollectionView.keyboardDismissMode = .onDrag
        novelCollectionView.dataSource = self
        novelCollectionView.delegate = self
        novelCollectionView.register(
            NativeNovelSearchResultCell.self,
            forCellWithReuseIdentifier: NativeNovelSearchResultCell.reuseIdentifier
        )
        novelCollectionView.translatesAutoresizingMaskIntoConstraints = false
        novelRefresh.addTarget(self, action: #selector(handleNovelRefresh), for: .valueChanged)
        novelCollectionView.refreshControl = novelRefresh
        novelCollectionView.topEdgeEffect.style = .soft
        novelCollectionView.isHidden = true
        view.addSubview(novelCollectionView)

        artistLayout.scrollDirection = .vertical
        artistLayout.minimumLineSpacing = PixAPLayoutTokens.gridSpacingPhone
        artistLayout.minimumInteritemSpacing = PixAPLayoutTokens.gridSpacingPhone
        artistCollectionView.backgroundColor = .clear
        artistCollectionView.alwaysBounceVertical = true
        artistCollectionView.keyboardDismissMode = .onDrag
        artistCollectionView.dataSource = self
        artistCollectionView.delegate = self
        artistCollectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        artistCollectionView.translatesAutoresizingMaskIntoConstraints = false
        artistRefresh.addTarget(self, action: #selector(handleArtistRefresh), for: .valueChanged)
        artistCollectionView.refreshControl = artistRefresh
        artistCollectionView.topEdgeEffect.style = .soft
        artistCollectionView.isHidden = true
        view.addSubview(artistCollectionView)

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            novelCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            novelCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            novelCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            novelCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            artistCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artistCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artistCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artistCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildHeader() {
        // Filter bar sits below the permanently pinned search row so it tucks cleanly underneath when hiding.
        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(filterScrollView)

        filterStack.axis = .horizontal
        filterStack.alignment = .center
        filterStack.spacing = 7
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.addSubview(filterStack)

        filterSheetButton.addTarget(self, action: #selector(handleOpenFilterSheet), for: .touchUpInside)
        aiMenuButton.showsMenuAsPrimaryAction = true
        aiMenuButton.accessibilityIdentifier = "search-ai-filter-button"
        sortMenuButton.showsMenuAsPrimaryAction = true
        minBookmarksMenuButton.showsMenuAsPrimaryAction = true
        starMenuButton.showsMenuAsPrimaryAction = true
        dateMenuButton.showsMenuAsPrimaryAction = true
        resetButton.addTarget(self, action: #selector(handleResetFilters), for: .touchUpInside)

        for btn in [filterSheetButton, aiMenuButton, sortMenuButton, minBookmarksMenuButton, starMenuButton, dateMenuButton, resetButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
            filterStack.addArrangedSubview(btn)
        }

        // Permanently pinned top search row with native iOS 26 progressive soft edge blur.
        pinnedSearchBarRow.backgroundColor = .clear
        pinnedSearchBarRow.translatesAutoresizingMaskIntoConstraints = false
        searchBarEdgeInteraction.edge = .top
        searchBarEdgeInteraction.scrollView = activeScrollView
        pinnedSearchBarRow.addInteraction(searchBarEdgeInteraction)
        view.addSubview(pinnedSearchBarRow)

        let lang = PixAPRuntime.shared.settings.language
        backButton.configurePixAPCircleGlass(
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        pinnedSearchBarRow.addSubview(backButton)

        queryGlass.cornerConfiguration = .capsule()
        queryGlass.translatesAutoresizingMaskIntoConstraints = false
        pinnedSearchBarRow.addSubview(queryGlass)

        queryIcon.tintColor = .secondaryLabel
        queryIcon.contentMode = .scaleAspectFit
        queryIcon.isUserInteractionEnabled = false
        queryIcon.translatesAutoresizingMaskIntoConstraints = false

        queryLabel.text = queryWord
        queryLabel.font = .systemFont(ofSize: 15, weight: .medium)
        queryLabel.textColor = .label
        queryLabel.numberOfLines = 1
        queryLabel.lineBreakMode = .byTruncatingTail
        queryLabel.isUserInteractionEnabled = false
        queryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        queryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        queryLabel.translatesAutoresizingMaskIntoConstraints = false

        queryButton.backgroundColor = .clear
        queryButton.translatesAutoresizingMaskIntoConstraints = false
        queryButton.accessibilityTraits = .button
        queryButton.accessibilityLabel = queryWord
        queryButton.addTarget(self, action: #selector(handleEditQuery), for: .touchUpInside)

        // 用户决策：将搜索领域（插画 / 漫画 / 小说 / 画师）放在搜索框内部右侧作为下拉选单，节约一行高度。
        domainDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        domainDivider.isUserInteractionEnabled = false
        domainDivider.translatesAutoresizingMaskIntoConstraints = false

        domainMenuButton.showsMenuAsPrimaryAction = true
        domainMenuButton.accessibilityIdentifier = "search-domain-dropdown"
        domainMenuButton.setContentHuggingPriority(.required, for: .horizontal)
        domainMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        domainMenuButton.translatesAutoresizingMaskIntoConstraints = false

        queryGlass.contentView.addSubview(queryIcon)
        queryGlass.contentView.addSubview(queryLabel)
        queryGlass.contentView.addSubview(queryButton)
        queryGlass.contentView.addSubview(domainDivider)
        queryGlass.contentView.addSubview(domainMenuButton)

        subscribeQueryButton.configurePixAPCircleGlass(
            image: UIImage(
                systemName: "square.stack.3d.up",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            ),
            label: PixAPL10n.text("subscription_add_to_list_menu", language: lang, fallback: "加入订阅清单")
        )
        subscribeQueryButton.showsMenuAsPrimaryAction = true
        subscribeQueryButton.accessibilityIdentifier = "search-subscribe-query"
        subscribeQueryButton.translatesAutoresizingMaskIntoConstraints = false
        pinnedSearchBarRow.addSubview(subscribeQueryButton)

        // 用户决策：右下角展示稍大的磨砂液态玻璃回顶部按钮，向下滑动超过半页后浮现，顶部搜索框保持满宽不伸缩。
        scrollToTopButton.configurePixAPCircleGlass(
            image: UIImage(systemName: "chevron.up", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)),
            label: PixAPL10n.text("back_to_top", language: lang, fallback: "返回顶部")
        )
        scrollToTopButton.accessibilityIdentifier = "search-scroll-to-top"
        scrollToTopButton.alpha = 0
        scrollToTopButton.isHidden = true
        scrollToTopButton.addTarget(self, action: #selector(handleScrollToTop), for: .touchUpInside)
        view.addSubview(scrollToTopButton)

        let safe = view.safeAreaLayoutGuide
        let stackLeading = filterStack.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone)
        let stackTrailing = filterStack.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone)
        filterStackLeadingConstraint = stackLeading
        filterStackTrailingConstraint = stackTrailing
        let rowLeading = backButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: PixAPLayoutTokens.pageSideInsetPhone)
        let rowTrailing = queryGlass.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone)
        let queryToSub = queryGlass.trailingAnchor.constraint(equalTo: subscribeQueryButton.leadingAnchor, constant: -8)
        let subToSafe = subscribeQueryButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -PixAPLayoutTokens.pageSideInsetPhone)
        searchRowLeadingConstraint = rowLeading
        searchRowTrailingConstraint = rowTrailing
        queryTrailingToSubscribeConstraint = queryToSub
        subscribeTrailingToSafeConstraint = subToSafe

        // 用户决策（新方案覆盖早期滚出搜索框/右上回顶设计）：搜索框永久置顶配渐进模糊、仅筛选栏随方向显隐、回顶按钮移至右下角 48×48 磨砂液态玻璃（因此顶部搜索框无需伸缩）。
        NSLayoutConstraint.activate([
            pinnedSearchBarRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            pinnedSearchBarRow.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pinnedSearchBarRow.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pinnedSearchBarRow.heightAnchor.constraint(equalToConstant: 40),

            backButton.topAnchor.constraint(equalTo: pinnedSearchBarRow.topAnchor),
            rowLeading,
            backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),
            backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),

            subscribeQueryButton.topAnchor.constraint(equalTo: pinnedSearchBarRow.topAnchor),
            subToSafe,
            subscribeQueryButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),
            subscribeQueryButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),

            scrollToTopButton.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -18),
            scrollToTopButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            scrollToTopButton.widthAnchor.constraint(equalToConstant: 48),
            scrollToTopButton.heightAnchor.constraint(equalToConstant: 48),

            queryGlass.topAnchor.constraint(equalTo: pinnedSearchBarRow.topAnchor),
            queryGlass.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            rowTrailing,
            queryGlass.heightAnchor.constraint(equalToConstant: 40),

            queryIcon.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor, constant: 12),
            queryIcon.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            queryIcon.widthAnchor.constraint(equalToConstant: 15),
            queryIcon.heightAnchor.constraint(equalToConstant: 15),

            queryLabel.leadingAnchor.constraint(equalTo: queryIcon.trailingAnchor, constant: 6),
            queryLabel.trailingAnchor.constraint(equalTo: domainDivider.leadingAnchor, constant: -8),
            queryLabel.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),

            queryButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            queryButton.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor),
            queryButton.trailingAnchor.constraint(equalTo: domainDivider.leadingAnchor),
            queryButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            domainDivider.trailingAnchor.constraint(equalTo: domainMenuButton.leadingAnchor, constant: -2),
            domainDivider.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            domainDivider.widthAnchor.constraint(equalToConstant: 0.5),
            domainDivider.heightAnchor.constraint(equalToConstant: 18),

            domainMenuButton.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor, constant: -4),
            domainMenuButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            domainMenuButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            filterScrollView.topAnchor.constraint(equalTo: pinnedSearchBarRow.bottomAnchor, constant: 8),
            filterScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            filterScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            filterScrollView.heightAnchor.constraint(equalToConstant: 36),

            filterStack.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterStack.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            stackLeading,
            stackTrailing,
            filterStack.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyStateStack.axis = .vertical
        emptyStateStack.alignment = .center
        emptyStateStack.spacing = 14
        emptyStateStack.isHidden = true
        emptyStateStack.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let lang = PixAPRuntime.shared.settings.language
        var loadMoreCfg = UIButton.Configuration.prominentGlass()
        loadMoreCfg.cornerStyle = .capsule
        loadMoreCfg.image = UIImage(
            systemName: "arrow.down.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        loadMoreCfg.imagePadding = 6
        loadMoreCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        loadMoreCfg.title = PixAPL10n.text("search_load_next_page", language: lang, fallback: "继续查找下一页")
        loadMoreCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14.5, weight: .semibold)
            return out
        }
        loadMoreEmptyButton.configuration = loadMoreCfg
        loadMoreEmptyButton.accessibilityIdentifier = "search-empty-load-next-page"
        loadMoreEmptyButton.isHidden = true
        loadMoreEmptyButton.addTarget(self, action: #selector(handleLoadNextPageFromEmptyState), for: .touchUpInside)
        loadMoreEmptyButton.translatesAutoresizingMaskIntoConstraints = false

        emptyStateStack.addArrangedSubview(emptyLabel)
        emptyStateStack.addArrangedSubview(loadMoreEmptyButton)
        view.addSubview(emptyStateStack)

        view.addSubview(errorStateView)

        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyStateStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyStateStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 96),
            errorStateView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    private func applyLayoutMetrics() {
        let side: CGFloat = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        let safe = view.safeAreaInsets
        let targetFilterLeading = safe.left + side
        if let leading = filterStackLeadingConstraint, abs(leading.constant - targetFilterLeading) > 0.5 {
            leading.constant = targetFilterLeading
        }
        let targetFilterTrailing = -(safe.right + side)
        if let trailing = filterStackTrailingConstraint, abs(trailing.constant - targetFilterTrailing) > 0.5 {
            trailing.constant = targetFilterTrailing
        }
        if let rowLeading = searchRowLeadingConstraint, abs(rowLeading.constant - side) > 0.5 {
            rowLeading.constant = side
        }
        if let rowTrailing = searchRowTrailingConstraint, abs(rowTrailing.constant + side) > 0.5 {
            rowTrailing.constant = -side
        }
        if let subTrailing = subscribeTrailingToSafeConstraint, abs(subTrailing.constant + side) > 0.5 {
            subTrailing.constant = -side
        }

        let wfSpacing: CGFloat = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let wfInset = illustCollectionView.adjustedContentInset
        let wfLeft = side + max(0, safe.left - wfInset.left)
        let wfRight = side + max(0, safe.right - wfInset.right) + wfInset.left + wfInset.right
        let targetWaterfallInsets = UIEdgeInsets(top: 10, left: wfLeft, bottom: 20, right: wfRight)
        if waterfallLayout.columnSpacing != wfSpacing
            || waterfallLayout.rowSpacing != wfSpacing
            || waterfallLayout.sectionInsets != targetWaterfallInsets {
            waterfallLayout.columnSpacing = wfSpacing
            waterfallLayout.rowSpacing = wfSpacing
            waterfallLayout.sectionInsets = targetWaterfallInsets
            waterfallLayout.invalidateLayout()
        }

        let topChromeWithFilters: CGFloat = 94
        let topChromeNoFilters: CGFloat = 50
        applyTopInset(topChromeWithFilters, to: illustCollectionView)
        applyTopInset(topChromeWithFilters, to: novelCollectionView)
        applyTopInset(topChromeNoFilters, to: artistCollectionView)

        let novelAdjusted = novelCollectionView.adjustedContentInset
        let targetNovelInset = UIEdgeInsets(
            top: 10,
            left: side + max(0, safe.left - novelAdjusted.left),
            bottom: 20,
            right: side + max(0, safe.right - novelAdjusted.right)
        )
        let artistAdjusted = artistCollectionView.adjustedContentInset
        let targetArtistInset = UIEdgeInsets(
            top: 10,
            left: side + max(0, safe.left - artistAdjusted.left),
            bottom: 20,
            right: side + max(0, safe.right - artistAdjusted.right)
        )
        let geometryChanged = lastLayoutSafeAreaInsets != safe || abs(lastLayoutContainerWidth - view.bounds.width) > 0.5
        if novelLayout.minimumLineSpacing != wfSpacing || artistLayout.minimumLineSpacing != wfSpacing {
            novelLayout.minimumLineSpacing = wfSpacing
            novelLayout.minimumInteritemSpacing = wfSpacing
            artistLayout.minimumLineSpacing = wfSpacing
            artistLayout.minimumInteritemSpacing = wfSpacing
            novelLayout.invalidateLayout()
            artistLayout.invalidateLayout()
        }
        if novelLayout.sectionInset != targetNovelInset || geometryChanged {
            novelLayout.sectionInset = targetNovelInset
            novelLayout.invalidateLayout()
        }
        if artistLayout.sectionInset != targetArtistInset || geometryChanged {
            artistLayout.sectionInset = targetArtistInset
            artistLayout.invalidateLayout()
        }
        lastLayoutSafeAreaInsets = safe
        lastLayoutContainerWidth = view.bounds.width
    }

    private func applyTopInset(_ targetTop: CGFloat, to scrollView: UIScrollView) {
        guard abs(scrollView.contentInset.top - targetTop) > 0.5 else { return }
        let oldAdjustedTop = scrollView.adjustedContentInset.top
        let wasAtTop = abs(scrollView.contentOffset.y + oldAdjustedTop) < 8
            || (!scrollView.isDragging && !scrollView.isDecelerating && abs(scrollView.contentOffset.y) < 1)
        scrollView.contentInset.top = targetTop
        scrollView.verticalScrollIndicatorInsets.top = targetTop
        if wasAtTop {
            scrollView.contentOffset = CGPoint(x: 0, y: -scrollView.adjustedContentInset.top)
        }
    }

    private var activeScrollView: UIScrollView {
        switch selectedTab {
        case 2: return novelCollectionView
        case 3: return artistCollectionView
        default: return illustCollectionView
        }
    }

    private func updateFloatingChromeForActiveScrollView(animated: Bool, fromUserScroll: Bool = false) {
        let scrollView = activeScrollView
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top

        if selectedTab == 3 {
            filterScrollView.isHidden = true
        } else if fromUserScroll {
            filterVisibility.update(for: scrollView, targetView: filterScrollView, isEnabled: true)
        } else if scrolled <= 24 {
            filterVisibility.syncAnchor(to: scrollView)
            filterVisibility.setHidden(false, targetView: filterScrollView, animated: animated)
        }

        // 用户决策：向下滑动超过半页时，右下角显示磨砂液态玻璃回顶部按钮。
        let halfPage = max(240, scrollView.bounds.height * 0.5)
        setScrollToTopButtonVisible(scrolled > halfPage, animated: animated)
    }

    private func setScrollToTopButtonVisible(_ visible: Bool, animated: Bool) {
        guard visible != scrollToTopVisible else { return }
        scrollToTopVisible = visible
        if visible {
            scrollToTopButton.isHidden = false
            if animated && !UIAccessibility.isReduceMotionEnabled {
                scrollToTopButton.alpha = 0
                scrollToTopButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                UIView.animate(springDuration: 0.28, bounce: 0.14) {
                    self.scrollToTopButton.alpha = 1
                    self.scrollToTopButton.transform = .identity
                }
            } else {
                scrollToTopButton.alpha = 1
                scrollToTopButton.transform = .identity
            }
        } else {
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.scrollToTopButton.alpha = 0
                    self.scrollToTopButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                } completion: { _ in
                    if !self.scrollToTopVisible {
                        self.scrollToTopButton.isHidden = true
                    }
                }
            } else {
                scrollToTopButton.alpha = 0
                scrollToTopButton.transform = .identity
                scrollToTopButton.isHidden = true
            }
        }
    }

    // MARK: - Domain Dropdown & Filter UI

    private func domainTitle(for index: Int, language: AppLanguage) -> String {
        switch index {
        case 1: return PixAPL10n.text("manga", language: language, fallback: "漫画")
        case 2: return PixAPL10n.text("novel", language: language, fallback: "小说")
        case 3: return PixAPL10n.text("painter", language: language, fallback: "画师")
        default: return PixAPL10n.text("illust", language: language, fallback: "插画")
        }
    }

    private func updateDomainMenuAppearance() {
        let lang = PixAPRuntime.shared.settings.language
        var cfg = UIButton.Configuration.plain()
        cfg.title = domainTitle(for: selectedTab, language: lang)
        cfg.image = UIImage(
            systemName: "chevron.up.chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 4
        // 用户决策：搜索框最右侧的搜索类型切换按钮使用主题色文字与图标，与搜索词条形成清晰层级区分。
        cfg.baseForegroundColor = .tintColor
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        domainMenuButton.configuration = cfg
        domainMenuButton.menu = buildDomainMenu(language: lang)
    }

    private func buildDomainMenu(language: AppLanguage) -> UIMenu {
        let entries: [(Int, String, String)] = [
            (0, domainTitle(for: 0, language: language), "photo"),
            (1, domainTitle(for: 1, language: language), "book.pages"),
            (2, domainTitle(for: 2, language: language), "text.book.closed"),
            (3, domainTitle(for: 3, language: language), "person.2"),
        ]
        let actions = entries.map { index, title, symbol in
            UIAction(
                title: title,
                image: UIImage(systemName: symbol),
                state: selectedTab == index ? .on : .off
            ) { [weak self] _ in
                self?.selectSearchDomain(index)
            }
        }
        let menuTitle = PixAPL10n.text("search_domain_menu_title", language: language, fallback: "搜索范围")
        return UIMenu(title: menuTitle, children: actions)
    }

    private func makePillConfig(title: String, symbol: String?, active: Bool) -> UIButton.Configuration {
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.buttonSize = .small
        cfg.cornerStyle = .capsule
        cfg.title = title
        cfg.titleLineBreakMode = .byTruncatingTail
        if let symbol {
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            )
            cfg.imagePadding = 4
        }
        if active {
            cfg.baseBackgroundColor = view.tintColor
            cfg.baseForegroundColor = .white
        } else {
            cfg.baseForegroundColor = .label
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: .medium)
            return out
        }
        return cfg
    }

    private func sortDisplayTitle(_ key: String) -> String {
        let lang = PixAPRuntime.shared.settings.language
        if filterState.popularPreview {
            return PixAPL10n.text("search_sort_popular_preview", language: lang, fallback: "热门预览")
        }
        switch key {
        case "date_asc":
            return PixAPL10n.text("search_sort_oldest", language: lang, fallback: "从旧到新")
        case "estimated":
            return PixAPL10n.text("search_sort_estimated", language: lang, fallback: "热度估算")
        case "popular_desc":
            return PixAPL10n.text("search_sort_popular", language: lang, fallback: "按热度")
        case "popular_male_desc":
            return PixAPL10n.text("search_sort_male_popular", language: lang, fallback: "男性热门")
        case "popular_female_desc":
            return PixAPL10n.text("search_sort_female_popular", language: lang, fallback: "女性热门")
        default:
            return PixAPL10n.text("search_sort_newest", language: lang, fallback: "最新")
        }
    }

    private func datePresetTitle(_ key: String) -> String {
        let lang = PixAPRuntime.shared.settings.language
        switch key {
        case "day1":
            return PixAPL10n.text("search_date_24h", language: lang, fallback: "24小时")
        case "week1":
            return PixAPL10n.text("search_date_week", language: lang, fallback: "1周内")
        case "month1":
            return PixAPL10n.text("search_date_month", language: lang, fallback: "1个月内")
        case "month6":
            return PixAPL10n.text("search_date_6m", language: lang, fallback: "半年内")
        case "year1":
            return PixAPL10n.text("search_date_year", language: lang, fallback: "1年内")
        case "custom":
            return PixAPL10n.text("search_date_custom", language: lang, fallback: "自定义日期")
        default:
            return PixAPL10n.text("search_date_any", language: lang, fallback: "时间不限")
        }
    }

    private func updateFilterPillsAppearance() {
        let lang = PixAPRuntime.shared.settings.language
        let includesUgoira = (selectedTab == 0)
        let sheetCount = filterState.sheetActiveFilterCount(includesUgoira: includesUgoira)
        let totalActiveCount = filterState.activeFilterCount(includesUgoira: includesUgoira)

        filterSheetButton.isHidden = false
        starMenuButton.isHidden = false

        let filterBaseTitle = PixAPL10n.text("filter", language: lang, fallback: "筛选")
        filterSheetButton.configuration = makePillConfig(
            title: sheetCount > 0 ? "\(filterBaseTitle) (\(sheetCount))" : filterBaseTitle,
            symbol: "slider.horizontal.3",
            active: sheetCount > 0
        )

        let aiActive = filterState.searchAIType != 0
        aiMenuButton.configuration = makePillConfig(
            title: aiFilterCapsuleTitle(filterState.searchAIType, language: lang),
            symbol: "sparkles",
            active: aiActive
        )
        aiMenuButton.menu = buildAIFilterMenu(language: lang)

        let sortActive = filterState.sort != "date_desc" || filterState.popularPreview
        sortMenuButton.configuration = makePillConfig(
            title: sortDisplayTitle(filterState.sort),
            symbol: "arrow.up.arrow.down",
            active: sortActive
        )
        sortMenuButton.menu = buildSortMenu()

        let minBookmarksActive = filterState.minBookmarks > 0
        let minBookmarksDefault = PixAPL10n.text("min_bookmarks_filter", language: lang, fallback: "最低收藏")
        minBookmarksMenuButton.configuration = makePillConfig(
            title: minBookmarksActive ? "≥ \(filterState.minBookmarks)" : minBookmarksDefault,
            symbol: "heart.circle",
            active: minBookmarksActive
        )
        minBookmarksMenuButton.menu = buildMinBookmarksMenu()

        // 用户决策：搜索筛选胶囊使用「人气标签」展示，下拉菜单标题与选项保留完整 `users入り` 标注。
        let starActive = filterState.starValue > 0
        starMenuButton.configuration = makePillConfig(
            title: starPillTitle(for: filterState.starValue, language: lang),
            symbol: "tag",
            active: starActive
        )
        starMenuButton.menu = buildStarMenu()

        let dateActive = filterState.datePreset != "none"
        dateMenuButton.configuration = makePillConfig(
            title: datePresetTitle(filterState.datePreset),
            symbol: "calendar",
            active: dateActive
        )
        dateMenuButton.menu = buildDateMenu()

        var resetCfg = makePillConfig(
            title: PixAPL10n.text("reset", language: lang, fallback: "重置"),
            symbol: "arrow.counterclockwise",
            active: false
        )
        resetCfg.baseForegroundColor = .secondaryLabel
        resetButton.configuration = resetCfg
        resetButton.isHidden = totalActiveCount == 0
        filterScrollView.setNeedsLayout()
        updateSubscribeQueryButton()
    }

    private func updateSubscribeQueryButton() {
        let trimmed = queryWord.trimmingCharacters(in: .whitespacesAndNewlines)
        let shouldShow = PixAPRuntime.shared.settings.subscriptionListsEnabled
            && selectedTab != 3
            && !trimmed.isEmpty
        subscribeQueryButton.isHidden = !shouldShow
        // Always deactivate the outgoing trailing constraint before activating the incoming one to prevent AutoLayout conflicts.
        if shouldShow {
            searchRowTrailingConstraint?.isActive = false
            queryTrailingToSubscribeConstraint?.isActive = true
        } else {
            queryTrailingToSubscribeConstraint?.isActive = false
            searchRowTrailingConstraint?.isActive = true
        }
        guard shouldShow else {
            subscribeQueryButton.menu = nil
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        subscribeQueryButton.accessibilityLabel = PixAPL10n.text(
            "subscription_add_to_list_menu",
            language: lang,
            fallback: "加入订阅清单"
        )
        let datePreset: SubscriptionDateRangePreset = {
            switch filterState.datePreset {
            case "day1": return .withinDay
            case "week1": return .withinWeek
            case "month1": return .withinMonth
            case "month6": return .withinHalfYear
            case "year1": return .withinYear
            default: return .all
            }
        }()
        // Snap onto supported `users入り` presets in SubscriptionListEditorView so we never emit invalid `50users入り` or unmatched Picker tags.
        let supportedThresholds = [0, 100, 500, 1000, 5000, 10000]
        let rawThreshold = max(filterState.minBookmarks, filterState.starValue)
        let snappedMinBookmarks = supportedThresholds.last(where: { $0 <= rawThreshold }) ?? 0
        let filterCfg = SubscriptionFilterConfig(
            mustIncludeKeywords: [],
            minBookmarks: snappedMinBookmarks,
            aiFilterType: filterState.searchAIType,
            dateRange: datePreset,
            searchTarget: filterState.searchTarget
        )
        let mode: SubscriptionListMode = (selectedTab == 2) ? .novel : .illust
        subscribeQueryButton.menu = SubscriptionQuickAddMenuHelper.makeSearchQueryMenu(
            query: trimmed,
            sourceMode: mode,
            filterConfig: filterCfg,
            presenterProvider: { [weak self] in self }
        )
    }

    private func normalizeSortForCurrentTab() {
        guard selectedTab == 2 else { return }
        if filterState.popularPreview {
            filterState.popularPreview = false
        }
        switch filterState.sort {
        case "date_desc", "date_asc":
            break
        case "popular_desc":
            if !isPremium {
                filterState.sort = "date_desc"
            }
        case "popular_male_desc", "popular_female_desc":
            filterState.sort = isPremium ? "popular_desc" : "date_desc"
        default:
            filterState.sort = "date_desc"
        }
    }

    private func buildSortMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let menuTitle = PixAPL10n.text("sort_order", language: lang, fallback: "排序方式")
        var actions: [UIAction] = [
            UIAction(
                title: PixAPL10n.text("search_sort_newest_menu", language: lang, fallback: "最新（从新到旧）"),
                state: (!filterState.popularPreview && filterState.sort == "date_desc") ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "date_desc"; $0.popularPreview = false }
            },
            UIAction(
                title: PixAPL10n.text("search_sort_oldest", language: lang, fallback: "从旧到新"),
                state: (!filterState.popularPreview && filterState.sort == "date_asc") ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "date_asc"; $0.popularPreview = false }
            },
        ]
        if selectedTab == 2 {
            // Novel search API only supports date_desc, date_asc, and (for premium) popular_desc.
            if isPremium {
                actions.append(UIAction(
                    title: PixAPL10n.text("search_sort_popular_menu", language: lang, fallback: "按热度排序"),
                    state: (!filterState.popularPreview && filterState.sort == "popular_desc") ? .on : .off
                ) { [weak self] _ in
                    self?.applyQuickFilter { $0.sort = "popular_desc"; $0.popularPreview = false }
                })
            }
            return UIMenu(title: menuTitle, children: actions)
        }
        actions.append(UIAction(
            title: PixAPL10n.text("search_sort_estimated_menu", language: lang, fallback: "热度估算"),
            state: (!filterState.popularPreview && filterState.sort == "estimated") ? .on : .off
        ) { [weak self] _ in
            self?.applyQuickFilter { $0.sort = "estimated"; $0.popularPreview = false }
        })
        actions.append(UIAction(
            title: isPremium
                ? PixAPL10n.text("search_sort_popular_menu", language: lang, fallback: "按热度排序")
                : PixAPL10n.text("search_sort_popular_preview_menu", language: lang, fallback: "热门预览"),
            state: (filterState.popularPreview || filterState.sort == "popular_desc") ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            if self.isPremium {
                self.applyQuickFilter { $0.sort = "popular_desc"; $0.popularPreview = false }
            } else {
                self.applyQuickFilter { $0.popularPreview = true }
            }
        })
        if isPremium {
            actions.append(UIAction(
                title: PixAPL10n.text("search_sort_male_popular", language: lang, fallback: "男性热门"),
                state: filterState.sort == "popular_male_desc" ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "popular_male_desc"; $0.popularPreview = false }
            })
            actions.append(UIAction(
                title: PixAPL10n.text("search_sort_female_popular", language: lang, fallback: "女性热门"),
                state: filterState.sort == "popular_female_desc" ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "popular_female_desc"; $0.popularPreview = false }
            })
        }
        return UIMenu(title: menuTitle, children: actions)
    }

    private func buildMinBookmarksMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let unlimited = PixAPL10n.text("filter_unlimited", language: lang, fallback: "默认不限")
        let actions = NativeSearchFilterState.minBookmarkNumbers.map { num in
            UIAction(
                title: num == 0 ? unlimited : "≥ \(num)",
                state: filterState.minBookmarks == num ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.minBookmarks = num; $0.popularPreview = false }
            }
        }
        let menuTitle = PixAPL10n.text("min_bookmarks_filter_title", language: lang, fallback: "最低收藏数（本地筛选）")
        return UIMenu(title: menuTitle, children: actions)
    }

    private func starPillTitle(for value: Int, language: AppLanguage) -> String {
        guard value > 0 else {
            return PixAPL10n.text("users_iri_tag_filter", language: language, fallback: "人气标签")
        }
        switch language {
        case .zhCN:
            return (value >= 10_000 && value % 10_000 == 0) ? "人气 \(value / 10_000)万+" : "人气 \(value)+"
        case .zhTW:
            return (value >= 10_000 && value % 10_000 == 0) ? "人氣 \(value / 10_000)萬+" : "人氣 \(value)+"
        case .enUS:
            return (value >= 10_000 && value % 1_000 == 0) ? "\(value / 1_000)k+ Tag" : "\(value)+ Tag"
        case .ko:
            return (value >= 10_000 && value % 10_000 == 0) ? "인기 \(value / 10_000)만+" : "인기 \(value)+"
        case .ja:
            return "\(value) users入り"
        }
    }

    private func buildStarMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let unlimited = PixAPL10n.text("filter_unlimited", language: lang, fallback: "默认不限")
        let actions = NativeSearchFilterState.starNumbers.map { num in
            UIAction(
                title: num == 0 ? unlimited : "\(num) users入り",
                state: filterState.starValue == num ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.starValue = num; $0.popularPreview = false }
            }
        }
        let menuTitle = PixAPL10n.text(
            "users_iri_tag_filter_menu_title",
            language: lang,
            fallback: "人气标签（users入り）"
        )
        return UIMenu(title: menuTitle, children: actions)
    }

    private func buildDateMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let presets: [(String, String)] = [
            ("none", PixAPL10n.text("search_date_any", language: lang, fallback: "时间不限")),
            ("day1", PixAPL10n.text("search_date_24h", language: lang, fallback: "24小时")),
            ("week1", PixAPL10n.text("search_date_week", language: lang, fallback: "1周内")),
            ("month1", PixAPL10n.text("search_date_month", language: lang, fallback: "1个月内")),
            ("month6", PixAPL10n.text("search_date_6m", language: lang, fallback: "半年内")),
            ("year1", PixAPL10n.text("search_date_year", language: lang, fallback: "1年内")),
            ("custom", PixAPL10n.text("search_date_custom_ellipsis", language: lang, fallback: "自定义日期范围…")),
        ]
        let actions = presets.map { key, label in
            UIAction(title: label, state: filterState.datePreset == key ? .on : .off) { [weak self] _ in
                guard let self else { return }
                if key == "custom" {
                    self.presentCustomDateSheet()
                } else {
                    self.applyQuickFilter {
                        $0.datePreset = key
                        $0.popularPreview = false
                    }
                }
            }
        }
        return UIMenu(
            title: PixAPL10n.text("search_post_date_menu_title", language: lang, fallback: "投稿时间"),
            children: actions
        )
    }

    // 用户决策：AI 筛选胶囊默认显示「含AI」，展开下拉菜单顺序为：全部（含AI）、只看手绘、只看AI。
    private func aiFilterCapsuleTitle(_ value: Int, language: AppLanguage) -> String {
        switch value {
        case 1:
            return PixAPL10n.text("search_ai_human_only", language: language, fallback: "隐藏AI")
        case 2:
            return PixAPL10n.text("search_ai_only", language: language, fallback: "仅限AI")
        default:
            return PixAPL10n.text("search_ai_capsule_all", language: language, fallback: "含AI")
        }
    }

    private func buildAIFilterMenu(language: AppLanguage) -> UIMenu {
        let entries: [(Int, String)] = [
            (0, PixAPL10n.text("search_ai_all", language: language, fallback: "全部（含AI）")),
            (1, PixAPL10n.text("search_ai_human_only", language: language, fallback: "隐藏AI")),
            (2, PixAPL10n.text("search_ai_only", language: language, fallback: "仅限AI")),
        ]
        let actions = entries.map { value, title in
            UIAction(
                title: title,
                state: filterState.searchAIType == value ? .on : .off
            ) { [weak self] _ in
                guard let self, self.filterState.searchAIType != value else { return }
                self.applyQuickFilter {
                    $0.searchAIType = value
                    $0.popularPreview = false
                }
            }
        }
        let menuTitle = PixAPL10n.text("search_ai_filter", language: language, fallback: "AI 作品筛选")
        return UIMenu(title: menuTitle, children: actions)
    }

    @objc private func handleScrollToTop() {
        PixAPHaptics.selection()
        let scrollView = activeScrollView
        let target = CGPoint(x: 0, y: -scrollView.adjustedContentInset.top)
        scrollView.setContentOffset(target, animated: !UIAccessibility.isReduceMotionEnabled)
        filterVisibility.syncAnchor(to: scrollView)
        if selectedTab != 3 {
            filterVisibility.setHidden(false, targetView: filterScrollView, animated: true)
        }
    }

    private func resetActiveScrollPositionToTop() {
        let scrollView = activeScrollView
        scrollView.setContentOffset(CGPoint(x: 0, y: -scrollView.adjustedContentInset.top), animated: false)
        updateFloatingChromeForActiveScrollView(animated: false)
    }

    private func resetAutoFillBudget(forTab tab: Int) {
        switch tab {
        case 0: illustAutoFillRemaining = 1
        case 1: mangaAutoFillRemaining = 1
        case 2: novelAutoFillRemaining = 1
        default: break
        }
    }

    private func applyQuickFilter(_ mutate: (inout NativeSearchFilterState) -> Void) {
        PixAPHaptics.selection()
        mutate(&filterState)
        updateFilterPillsAppearance()
        invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
    }

    private func invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: Bool = false) {
        artworkPrefetcher?.cancelAll()
        aiFilterTasks.cancelAll()
        illustRequestToken += 1; mangaRequestToken += 1; novelRequestToken += 1
        illustDatasetResetGeneration += 1; mangaDatasetResetGeneration += 1; novelDatasetResetGeneration += 1
        isLoadingIllusts = false; isLoadingManga = false; isLoadingNovels = false
        illustArtworks = []
        illustNextUrl = nil
        hasLoadedIllusts = false
        illustError = nil

        mangaArtworks = []
        mangaNextUrl = nil
        hasLoadedManga = false
        mangaError = nil

        novels = []
        novelsNextUrl = nil
        hasLoadedNovels = false
        novelsError = nil

        illustAutoFillRemaining = 1
        mangaAutoFillRemaining = 1
        novelAutoFillRemaining = 1

        illustCollectionView.reloadData()
        waterfallLayout.invalidateLayout()
        novelCollectionView.reloadData()
        resetActiveScrollPositionToTop()
        switch selectedTab {
        case 0:
            fetchArtworks(forTab: 0, reset: true, persistPreferences: persistPreferences)
        case 1:
            fetchArtworks(forTab: 1, reset: true, persistPreferences: persistPreferences)
        case 2:
            if persistPreferences {
                NativeCoreService.shared.persistSearchFilterPreferences(
                    rememberSelection: filterState.rememberSelection,
                    sort: filterState.sort,
                    searchTarget: filterState.searchTarget,
                    ugoiraFilter: filterState.ugoiraFilter,
                    searchAIType: filterState.searchAIType
                )
            }
            fetchNovels(reset: true)
        default:
            if persistPreferences {
                NativeCoreService.shared.persistSearchFilterPreferences(
                    rememberSelection: filterState.rememberSelection,
                    sort: filterState.sort,
                    searchTarget: filterState.searchTarget,
                    ugoiraFilter: filterState.ugoiraFilter,
                    searchAIType: filterState.searchAIType
                )
            }
        }
    }

    // MARK: - Actions

    @objc func handleBack() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleEditQuery() {
        PixAPHaptics.selection()
        if let onEditQuery {
            let word = queryWord
            if let nav = navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
                onEditQuery(word)
            } else {
                dismiss(animated: true) {
                    onEditQuery(word)
                }
            }
            return
        }
        // Standalone modal presentation (opened from ArtworkDetail / Spotlight / deep link)
        let lang = PixAPRuntime.shared.settings.language
        let alert = UIAlertController(
            title: PixAPL10n.text("search_edit_query_title", language: lang, fallback: "调整搜索词"),
            message: nil,
            preferredStyle: .alert
        )
        standaloneEditAlert = alert
        pendingStandalonePasteAutoJump = false
        alert.addTextField { [weak self] tf in
            tf.text = self?.queryWord
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .search
            if let self {
                self.standaloneSearchField = tf
                tf.delegate = self
                tf.addTarget(self, action: #selector(self.handleStandaloneSearchFieldChanged(_:)), for: .editingChanged)
            }
        }
        alert.addAction(UIAlertAction(title: PixAPL10n.text("cancel", language: lang, fallback: "取消"), style: .cancel))
        alert.addAction(UIAlertAction(title: PixAPL10n.text("search", language: lang, fallback: "搜索"), style: .default) { [weak self] _ in
            guard let self,
                  let next = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !next.isEmpty else { return }
            if self.tryHandleStandalonePixivLink(next, dismissAlert: nil, ignoreCooldown: true) {
                return
            }
            if DeepLinkRouter.handle(urlString: next) {
                return
            }
            guard next != self.queryWord else { return }
            self.queryWord = next
            self.queryLabel.text = next
            self.queryButton.accessibilityLabel = next
            self.resetAllTabsForNewQuery()
        })
        present(alert, animated: true)
    }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        if textField === standaloneSearchField,
           string.count >= 8,
           Self.containsPixivLinkHint(string) {
            pendingStandalonePasteAutoJump = true
        }
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField === standaloneSearchField else { return true }
        let next = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else { return true }
        if tryHandleStandalonePixivLink(next, dismissAlert: standaloneEditAlert, ignoreCooldown: true) {
            return true
        }
        if let alert = standaloneEditAlert, alert.presentingViewController != nil {
            alert.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                if DeepLinkRouter.handle(urlString: next) {
                    return
                }
                guard next != self.queryWord else { return }
                self.queryWord = next
                self.queryLabel.text = next
                self.resetAllTabsForNewQuery()
            }
        }
        return true
    }

    private static func containsPixivLinkHint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("pixiv")
            || lower.contains("pximg")
            || lower.contains("pixivision")
            || lower.contains("pixez://")
    }

    @objc private func handleStandaloneSearchFieldChanged(_ textField: UITextField) {
        let allowAutoJump = pendingStandalonePasteAutoJump && textField.markedTextRange == nil
        pendingStandalonePasteAutoJump = false
        guard allowAutoJump else { return }
        let text = textField.text ?? ""
        _ = tryHandleStandalonePixivLink(text, dismissAlert: standaloneEditAlert, ignoreCooldown: false)
    }

    private func tryHandleStandalonePixivLink(
        _ text: String,
        dismissAlert alert: UIAlertController?,
        ignoreCooldown: Bool
    ) -> Bool {
        // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手打输入不中途劫持。
        if let target = PixivLinkParser.parse(text) {
            let normalizedKey = PixivLinkParser.extractCandidateURLString(from: text)
                ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == normalizedKey,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            lastAutoNavigatedURL = normalizedKey
            lastAutoNavigatedAt = now

            let dispatch: () -> Void = {
                PixAPHaptics.impact(.light)
                NativeHUD.showInfo(DeepLinkRouter.openingHUDMessage(for: target))
                DeepLinkRouter.route(target)
            }
            if let alert, alert.presentingViewController != nil {
                alert.textFields?.first?.text = ""
                alert.dismiss(animated: true, completion: dispatch)
            } else {
                dispatch()
            }
            return true
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: text),
           let url = URL(string: candidate),
           let host = url.host?.lowercased(),
           host == "pixiv.me" || host == "www.pixiv.me" {
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == candidate,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            lastAutoNavigatedURL = candidate
            lastAutoNavigatedAt = now

            let dispatch: () -> Void = {
                PixAPHaptics.impact(.light)
                _ = DeepLinkRouter.handle(urlString: candidate)
            }
            if let alert, alert.presentingViewController != nil {
                alert.textFields?.first?.text = ""
                alert.dismiss(animated: true, completion: dispatch)
            } else {
                dispatch()
            }
            return true
        }
        return false
    }

    private func invalidateInFlightRequestsForAllTabs() {
        illustRequestToken += 1; mangaRequestToken += 1; novelRequestToken += 1; artistRequestToken += 1
        novelDatasetResetGeneration += 1
        isLoadingIllusts = false; isLoadingManga = false; isLoadingNovels = false; isLoadingArtists = false
    }

    private func resetAllTabsForNewQuery() {
        invalidateInFlightRequestsForAllTabs()
        illustArtworks = []; illustNextUrl = nil; hasLoadedIllusts = false; illustError = nil; illustAutoFillRemaining = 1
        mangaArtworks = []; mangaNextUrl = nil; hasLoadedManga = false; mangaError = nil; mangaAutoFillRemaining = 1
        novels = []; novelsNextUrl = nil; hasLoadedNovels = false; novelsError = nil; novelAutoFillRemaining = 1
        artists = []; artistsNextUrl = nil; hasLoadedArtists = false; artistsError = nil

        if isViewLoaded {
            updateSubscribeQueryButton()
            illustCollectionView.reloadData()
            novelCollectionView.reloadData()
            artistCollectionView.reloadData()
            resetActiveScrollPositionToTop()
        }

        retryCurrentTab()
    }

    private func selectSearchDomain(_ index: Int) {
        let clamped = min(max(0, index), 3)
        guard clamped != selectedTab else { return }
        PixAPHaptics.selection()
        selectedTab = clamped
        normalizeSortForCurrentTab()
        updateDomainMenuAppearance()
        updateFilterPillsAppearance()
        updateTabVisibility()

        switch selectedTab {
        case 0:
            if !isLoadingIllusts && illustRefresh.isRefreshing {
                illustRefresh.endRefreshing()
            }
            illustCollectionView.reloadData()
            waterfallLayout.invalidateLayout()
            illustCollectionView.setContentOffset(CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top), animated: false)
            if !hasLoadedIllusts && !isLoadingIllusts {
                fetchArtworks(forTab: 0, reset: true)
            } else {
                scheduleShortContentAutoFillIfNeeded(forTab: 0)
            }
        case 1:
            if !isLoadingManga && illustRefresh.isRefreshing {
                illustRefresh.endRefreshing()
            }
            illustCollectionView.reloadData()
            waterfallLayout.invalidateLayout()
            illustCollectionView.setContentOffset(CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top), animated: false)
            if !hasLoadedManga && !isLoadingManga {
                fetchArtworks(forTab: 1, reset: true)
            } else {
                scheduleShortContentAutoFillIfNeeded(forTab: 1)
            }
        case 2:
            if !hasLoadedNovels && !isLoadingNovels {
                novelCollectionView.setContentOffset(CGPoint(x: 0, y: -novelCollectionView.adjustedContentInset.top), animated: false)
                fetchNovels(reset: true)
            } else {
                novelCollectionView.reloadData()
                scheduleShortContentAutoFillIfNeeded(forTab: 2)
            }
        case 3:
            if !hasLoadedArtists && !isLoadingArtists {
                fetchArtists(reset: true)
            }
        default:
            break
        }
        updateFloatingChromeForActiveScrollView(animated: true)
        updateStatusViews()
    }

    private func updateTabVisibility() {
        let isArtworkTab = selectedTab == 0 || selectedTab == 1
        let isNovelTab = selectedTab == 2
        let isArtistTab = selectedTab == 3

        illustCollectionView.isHidden = !isArtworkTab
        novelCollectionView.isHidden = !isNovelTab
        artistCollectionView.isHidden = !isArtistTab
        if !isNovelTab {
            for cell in novelCollectionView.visibleCells {
                (cell as? NativeNovelSearchResultCell)?.cancelTranslation()
            }
        } else {
            for cell in novelCollectionView.visibleCells {
                (cell as? NativeNovelSearchResultCell)?.ensureTranslationIfNeeded()
            }
        }
        searchBarEdgeInteraction.scrollView = activeScrollView
        setContentScrollView(activeScrollView, for: .top)
        filterVisibility.syncAnchor(to: activeScrollView)
        if isArtistTab {
            filterScrollView.isHidden = true
        } else {
            filterVisibility.setHidden(false, targetView: filterScrollView, animated: false, force: true)
        }
        updateStatusViews()
        updateSubscribeQueryButton()
    }

    @objc private func handleOpenFilterSheet() {
        PixAPHaptics.selection()
        let showsUgoiraFilter = (selectedTab == 0)
        let isNovelDomain = (selectedTab == 2)
        let sheet = SearchResultFilterSheetView(
            initial: filterState,
            showsUgoiraFilter: showsUgoiraFilter,
            isNovelDomain: isNovelDomain,
            onApply: { [weak self] updated in
                guard let self else { return }
                self.filterState = updated
                self.updateFilterPillsAppearance()
                self.invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
            }
        )
        let host = UIHostingController(rootView: sheet)
        // 用户决策：iPad 搜索结果筛选弹窗使用实色分组底色，避免 Liquid Glass formSheet 过于透明影响可读性。
        host.view.backgroundColor = .pixapGroupedBackground
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.medium(), .large()]
            spc.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func presentCustomDateSheet() {
        let sheet = SearchCustomDateSheetView(
            start: filterState.customStartDate ?? Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date(),
            end: filterState.customEndDate ?? Date()
        ) { [weak self] start, end in
            guard let self else { return }
            self.filterState.datePreset = "custom"
            self.filterState.customStartDate = start
            self.filterState.customEndDate = end
            self.filterState.popularPreview = false
            self.updateFilterPillsAppearance()
            self.invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: false)
        }
        let host = UIHostingController(rootView: sheet)
        // 用户决策：iPad 搜索结果筛选弹窗使用实色分组底色，避免 Liquid Glass formSheet 过于透明影响可读性。
        host.view.backgroundColor = .pixapGroupedBackground
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.medium(), .large()]
            spc.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    @objc private func handleResetFilters() {
        PixAPHaptics.selection()
        filterState.reset()
        updateFilterPillsAppearance()
        filterScrollView.setContentOffset(.zero, animated: !UIAccessibility.isReduceMotionEnabled)
        invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
    }

    @objc private func handleLoadNextPageFromEmptyState() {
        PixAPHaptics.selection()
        loadMoreCurrentTab()
    }

    private func loadMoreCurrentTab() {
        switch selectedTab {
        case 0:
            resetAutoFillBudget(forTab: 0)
            fetchArtworks(forTab: 0, reset: false)
        case 1:
            resetAutoFillBudget(forTab: 1)
            fetchArtworks(forTab: 1, reset: false)
        case 2:
            resetAutoFillBudget(forTab: 2)
            fetchNovels(reset: false)
        case 3:
            fetchArtists(reset: false)
        default:
            break
        }
    }

    @objc private func handleIllustRefresh() {
        let tab = selectedTab == 1 ? 1 : 0
        fetchArtworks(forTab: tab, reset: true, force: true)
    }

    @objc private func handleNovelRefresh() {
        fetchNovels(reset: true)
    }

    @objc private func handleArtistRefresh() {
        fetchArtists(reset: true)
    }

    private func retryCurrentTab() {
        switch selectedTab {
        case 0:
            fetchArtworks(forTab: 0, reset: true, force: true)
        case 1:
            fetchArtworks(forTab: 1, reset: true, force: true)
        case 2:
            fetchNovels(reset: true)
        case 3:
            fetchArtists(reset: true)
        default:
            break
        }
    }

    // MARK: - Networking

    private func loadInitialPreferencesAndFetch() {
        loadingIndicator.startAnimating()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.fetchSearchFilterInit()
            self.isPremium = snapshot.isPremium
            self.filterState.rememberSelection = snapshot.rememberSelection
            // 用户决策：未开启「记住当前筛选条件」时，每次打开搜索页默认回到「含AI」（searchAIType = 0）与默认排序，不沿用一次性临时筛选。
            if snapshot.rememberSelection {
                if !snapshot.sort.isEmpty { self.filterState.sort = snapshot.sort }
                if !snapshot.searchTarget.isEmpty { self.filterState.searchTarget = snapshot.searchTarget }
                self.filterState.ugoiraFilter = snapshot.ugoiraFilter
                self.filterState.searchAIType = snapshot.searchAIType
            }
            self.normalizeSortForCurrentTab()
            self.updateFilterPillsAppearance()
            switch self.selectedTab {
            case 0:
                self.fetchArtworks(forTab: 0, reset: true)
            case 1:
                self.fetchArtworks(forTab: 1, reset: true)
            case 2:
                self.fetchNovels(reset: true)
            case 3:
                self.fetchArtists(reset: true)
            default:
                self.fetchArtworks(forTab: 0, reset: true)
            }
        }
    }

    private func fetchArtworks(
        forTab tab: Int,
        reset: Bool,
        force: Bool = false,
        persistPreferences: Bool = false
    ) {
        let isManga = (tab == 1)
        let currentNext = isManga ? mangaNextUrl : illustNextUrl
        let alreadyLoading = isManga ? isLoadingManga : isLoadingIllusts
        if !reset && (alreadyLoading || currentNext == nil) { return }

        if reset {
            artworkPrefetcher?.cancelAll()
            aiFilterTasks.cancelAll()
            if isManga {
                mangaDatasetResetGeneration += 1
            } else {
                illustDatasetResetGeneration += 1
            }
            resetAutoFillBudget(forTab: tab)
        }
        let expectedDatasetGen = isManga ? mangaDatasetResetGeneration : illustDatasetResetGeneration

        let token: Int
        if isManga {
            isLoadingManga = true
            hasLoadedManga = true
            mangaError = nil
            mangaRequestToken += 1
            token = mangaRequestToken
        } else {
            isLoadingIllusts = true
            hasLoadedIllusts = true
            illustError = nil
            illustRequestToken += 1
            token = illustRequestToken
        }

        let currentItemsEmpty = isManga ? mangaArtworks.isEmpty : illustArtworks.isEmpty
        if currentItemsEmpty && selectedTab == tab {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let range = filterState.resolvedDateRange()
        let contentFilter = isManga ? "manga" : "illust"
        let request = IllustSearchRequest(
            word: queryWord,
            sort: filterState.sort,
            searchTarget: filterState.searchTarget,
            ugoiraFilter: isManga ? 0 : filterState.ugoiraFilter,
            starValue: filterState.starValue,
            minBookmarks: filterState.minBookmarks,
            contentTypeFilter: contentFilter,
            searchAIType: filterState.searchAIType,
            popularPreview: filterState.popularPreview,
            force: force,
            nextUrl: reset ? nil : currentNext,
            sessionKey: "\(sessionKey)_\(contentFilter)",
            persistPreferences: persistPreferences,
            rememberSelection: filterState.rememberSelection,
            startDate: range?.start,
            endDate: range?.end
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.searchIllusts(request)
            let expectedToken = isManga ? self.mangaRequestToken : self.illustRequestToken
            guard expectedToken == token else { return }

            if isManga {
                self.isLoadingManga = false
            } else {
                self.isLoadingIllusts = false
            }
            if self.selectedTab == tab {
                self.loadingIndicator.stopAnimating()
                self.illustRefresh.endRefreshing()
            }

            self.isPremium = snapshot.isPremium
            let resolvedNsfw = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
            self.config = FeedDisplayConfig(
                columns: snapshot.config.columns,
                pureImageMode: snapshot.config.pureImageMode,
                showAIBadge: snapshot.config.showAIBadge,
                nsfwMode: resolvedNsfw
            )

            if let err = snapshot.error, !err.isEmpty {
                let isEmpty = isManga ? self.mangaArtworks.isEmpty : self.illustArtworks.isEmpty
                if reset {
                    if isManga {
                        self.mangaError = err
                        if isEmpty { self.mangaNextUrl = nil }
                    } else {
                        self.illustError = err
                        if isEmpty { self.illustNextUrl = nil }
                    }
                    if !isEmpty && self.selectedTab == tab {
                        NativeHUD.showError(err)
                    }
                } else if self.selectedTab == tab {
                    NativeHUD.showError(err)
                }
                if self.selectedTab == tab {
                    self.updateStatusViews()
                }
                return
            }

            let normalizedNext = (snapshot.nextUrl?.isEmpty == false) ? snapshot.nextUrl : nil
            let aiCandidates: [ArtworkCardItem]
            if isManga {
                self.mangaNextUrl = normalizedNext
                self.mangaError = nil
                if reset {
                    self.mangaArtworks = snapshot.artworks
                    aiCandidates = snapshot.artworks
                    if self.selectedTab == 1 {
                        self.illustCollectionView.reloadData()
                        self.waterfallLayout.invalidateLayout()
                        self.updateFloatingChromeForActiveScrollView(animated: false)
                    }
                } else if !snapshot.artworks.isEmpty {
                    let existing = Set(self.mangaArtworks.map(\.id))
                    let appended = snapshot.artworks.filter { !existing.contains($0.id) }
                    aiCandidates = appended
                    if !appended.isEmpty {
                        let start = self.mangaArtworks.count
                        self.mangaArtworks.append(contentsOf: appended)
                        if self.selectedTab == 1 {
                            if start == 0 {
                                self.illustCollectionView.reloadData()
                                self.waterfallLayout.invalidateLayout()
                            } else {
                                let paths = (start..<self.mangaArtworks.count).map { IndexPath(item: $0, section: 0) }
                                self.waterfallLayout.markNextUpdateAsPureTailAppend()
                                self.illustCollectionView.insertItems(at: paths)
                            }
                        }
                    }
                } else {
                    aiCandidates = []
                }
                if self.selectedTab == 1, self.activeArtistZoomID == nil {
                    self.activePager?.updateItems(self.mangaArtworks)
                }
            } else {
                self.illustNextUrl = normalizedNext
                self.illustError = nil
                if reset {
                    self.illustArtworks = snapshot.artworks
                    aiCandidates = snapshot.artworks
                    if self.selectedTab == 0 {
                        self.illustCollectionView.reloadData()
                        self.waterfallLayout.invalidateLayout()
                        self.updateFloatingChromeForActiveScrollView(animated: false)
                    }
                } else if !snapshot.artworks.isEmpty {
                    let existing = Set(self.illustArtworks.map(\.id))
                    let appended = snapshot.artworks.filter { !existing.contains($0.id) }
                    aiCandidates = appended
                    if !appended.isEmpty {
                        let start = self.illustArtworks.count
                        self.illustArtworks.append(contentsOf: appended)
                        if self.selectedTab == 0 {
                            if start == 0 {
                                self.illustCollectionView.reloadData()
                                self.waterfallLayout.invalidateLayout()
                            } else {
                                let paths = (start..<self.illustArtworks.count).map { IndexPath(item: $0, section: 0) }
                                self.waterfallLayout.markNextUpdateAsPureTailAppend()
                                self.illustCollectionView.insertItems(at: paths)
                            }
                        }
                    }
                } else {
                    aiCandidates = []
                }
                if self.selectedTab == 0, self.activeArtistZoomID == nil {
                    self.activePager?.updateItems(self.illustArtworks)
                }
            }
            if !aiCandidates.isEmpty {
                self.aiFilterTasks.track(
                    SmartWorkAIFilterRunner.schedule(artworks: aiCandidates) { [weak self] blockedIDs in
                        guard let self else { return }
                        if isManga {
                            guard self.mangaDatasetResetGeneration == expectedDatasetGen else { return }
                            if self.selectedTab == 1 {
                                let removed = ViewportSafeCollectionRemoval.apply(
                                    blockedIDs: blockedIDs,
                                    idOf: \.id,
                                    section: 0,
                                    currentItems: self.mangaArtworks,
                                    collectionView: self.illustCollectionView,
                                    waterfallLayout: self.waterfallLayout,
                                    commitItems: { self.mangaArtworks = $0 }
                                )
                                if !removed.isEmpty {
                                    if self.activeArtistZoomID == nil { self.activePager?.updateItems(self.mangaArtworks) }
                                    self.updateStatusViews()
                                }
                            } else {
                                self.mangaArtworks.removeAll { blockedIDs.contains($0.id) }
                            }
                        } else {
                            guard self.illustDatasetResetGeneration == expectedDatasetGen else { return }
                            if self.selectedTab == 0 {
                                let removed = ViewportSafeCollectionRemoval.apply(
                                    blockedIDs: blockedIDs,
                                    idOf: \.id,
                                    section: 0,
                                    currentItems: self.illustArtworks,
                                    collectionView: self.illustCollectionView,
                                    waterfallLayout: self.waterfallLayout,
                                    commitItems: { self.illustArtworks = $0 }
                                )
                                if !removed.isEmpty {
                                    if self.activeArtistZoomID == nil { self.activePager?.updateItems(self.illustArtworks) }
                                    self.updateStatusViews()
                                }
                            } else {
                                self.illustArtworks.removeAll { blockedIDs.contains($0.id) }
                            }
                        }
                    }
                )
            }
            self.updateStatusViews()
            self.scheduleShortContentAutoFillIfNeeded(forTab: tab)
        }
    }

    private func fetchNovels(reset: Bool) {
        if !reset && (isLoadingNovels || novelsNextUrl == nil) { return }
        if reset {
            aiFilterTasks.cancelAll()
            novelDatasetResetGeneration += 1
            resetAutoFillBudget(forTab: 2)
        }
        let expectedNovelResetGen = novelDatasetResetGeneration
        isLoadingNovels = true
        hasLoadedNovels = true
        novelsError = nil
        novelRequestToken += 1
        let token = novelRequestToken

        if novels.isEmpty && selectedTab == 2 {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let word = filterState.starValue > 0 ? "\(queryWord) \(filterState.starValue)users入り" : queryWord
        let initialCursor = reset ? nil : novelsNextUrl
        let range = filterState.resolvedDateRange()
        let novelSort: String = {
            switch filterState.sort {
            case "date_asc":
                return "date_asc"
            case "popular_desc", "popular_male_desc", "popular_female_desc":
                return isPremium ? "popular_desc" : "date_desc"
            default:
                return "date_desc"
            }
        }()
        let novelTarget: String = {
            switch filterState.searchTarget {
            case "exact_match_for_tags":
                return "exact_match_for_tags"
            case "title_and_caption":
                return "keyword"
            default:
                return "partial_match_for_tags"
            }
        }()
        let minBm = filterState.minBookmarks
        let aiFilter = filterState.searchAIType
        let muteStore = PixAPRuntime.shared.muteStore
        let muteSnap = muteStore.snapshot()
        let hasNovelMuteRules = !muteStore.listNovelMutedKeywords().isEmpty || !muteSnap.userIds.isEmpty || !muteSnap.banTags.isEmpty
        let appSettings = PixAPRuntime.shared.settings
        let isStrictFilter: (ContentFilterRule) -> Bool = { $0 == .hide }
        let hasContentFilterDrops = isStrictFilter(appSettings.r18FilterRule)
            || isStrictFilter(appSettings.r18gFilterRule)
            || isStrictFilter(appSettings.spoilerFilterRule)
            || (isStrictFilter(appSettings.aiFilterRule) && aiFilter != 2)
        let needsClientFiltering = aiFilter != 0 || minBm > 0 || hasNovelMuteRules || hasContentFilterDrops
        let maxPages = aiFilter == 2 ? 7 : (needsClientFiltering ? 4 : 1)
        let initialSeen = reset ? Set<Int>() : Set(novels.map(\.id))
        let reqBmVer = NovelBookmarkSyncRegistry.shared.currentVersion

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var cursor = initialCursor
                var collected: [PixivNovel] = []
                var seen = initialSeen
                var attempts = 0

                while attempts < maxPages {
                    attempts += 1
                    let resp: PixivNovelListResponse
                    do {
                        resp = try await PixAPRuntime.shared.api.searchNovels(
                            word: word,
                            sort: novelSort,
                            searchTarget: novelTarget,
                            searchAIType: aiFilter,
                            startDate: range?.start,
                            endDate: range?.end,
                            nextURL: cursor
                        )
                    } catch {
                        if attempts == 1 {
                            throw error
                        }
                        break
                    }
                    guard self.novelRequestToken == token else { return }

                    // Enforce full NovelContentFilter (R-18/R-18G/Spoiler/mute) while letting Search's explicit 3-state AI dropdown
                    // (`0 = 全部（含AI）`, `1 = 只看手绘`, `2 = 只看AI`) govern AI inclusion identically to `NativeCoreService.searchIllusts`.
                    var filtered = NovelContentFilter.filterDiscoveryNovels(resp.novels, allowAI: true)
                    if aiFilter == 1 {
                        filtered = filtered.filter { !$0.isAI }
                    } else if aiFilter == 2 {
                        filtered = filtered.filter(\.isAI)
                    }
                    if minBm > 0 {
                        filtered = filtered.filter { $0.totalBookmarks >= minBm }
                    }
                    for novel in filtered where seen.insert(novel.id).inserted {
                        collected.append(novel)
                    }
                    cursor = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if collected.count >= 10 || cursor == nil {
                        break
                    }
                }

                guard self.novelRequestToken == token else { return }
                self.isLoadingNovels = false
                self.novelRefresh.endRefreshing()
                if self.selectedTab == 2 {
                    self.loadingIndicator.stopAnimating()
                }
                self.novelsError = nil
                self.novelsNextUrl = cursor

                let reconciled = NovelBookmarkSyncRegistry.shared.overlay(collected, since: reqBmVer)
                let newlyAddedNovels: [PixivNovel]
                if reset {
                    self.novels = reconciled
                    newlyAddedNovels = reconciled
                } else if !reconciled.isEmpty {
                    let existing = Set(self.novels.map(\.id))
                    let fresh = reconciled.filter { !existing.contains($0.id) }
                    newlyAddedNovels = fresh
                    self.novels.append(contentsOf: fresh)
                } else {
                    newlyAddedNovels = []
                }
                self.novelCollectionView.reloadData()
                if !newlyAddedNovels.isEmpty {
                    self.aiFilterTasks.track(
                        SmartWorkAIFilterRunner.schedule(novels: newlyAddedNovels) { [weak self] blockedIDs in
                            guard let self, self.novelDatasetResetGeneration == expectedNovelResetGen else { return }
                            if self.selectedTab == 2 {
                                let removed = ViewportSafeCollectionRemoval.apply(
                                    blockedIDs: blockedIDs,
                                    idOf: \.id,
                                    section: 0,
                                    currentItems: self.novels,
                                    collectionView: self.novelCollectionView,
                                    commitItems: { self.novels = $0 }
                                )
                                if !removed.isEmpty {
                                    self.updateStatusViews()
                                }
                            } else {
                                self.novels.removeAll { blockedIDs.contains($0.id) }
                                self.novelCollectionView.reloadData()
                            }
                        }
                    )
                }
                if reset && self.selectedTab == 2 {
                    self.updateFloatingChromeForActiveScrollView(animated: false)
                }
                if self.selectedTab == 2 {
                    self.updateStatusViews()
                }
                self.scheduleShortContentAutoFillIfNeeded(forTab: 2)
            } catch {
                guard self.novelRequestToken == token else { return }
                self.isLoadingNovels = false
                self.novelRefresh.endRefreshing()
                if self.selectedTab == 2 {
                    self.loadingIndicator.stopAnimating()
                }
                if reset {
                    self.novelsError = error.localizedDescription
                    if self.novels.isEmpty {
                        self.novelsNextUrl = nil
                    } else if self.selectedTab == 2 {
                        NativeHUD.showError(error.localizedDescription)
                    }
                } else if self.selectedTab == 2 {
                    NativeHUD.showError(error.localizedDescription)
                }
                if self.selectedTab == 2 {
                    self.updateStatusViews()
                }
            }
        }
    }

    private func fetchArtists(reset: Bool) {
        if !reset && (isLoadingArtists || artistsNextUrl == nil) { return }
        isLoadingArtists = true
        hasLoadedArtists = true
        artistsError = nil
        artistRequestToken += 1
        let token = artistRequestToken
        if artists.isEmpty && selectedTab == 3 {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let word = queryWord
        let cursor = reset ? nil : artistsNextUrl

        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.searchUsers(word: word, nextUrl: cursor)
            guard self.artistRequestToken == token else { return }
            self.isLoadingArtists = false
            self.artistRefresh.endRefreshing()
            if self.selectedTab == 3 {
                self.loadingIndicator.stopAnimating()
            }

            let resolvedNsfw = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
            self.config = FeedDisplayConfig(
                columns: snapshot.config.columns,
                pureImageMode: snapshot.config.pureImageMode,
                showAIBadge: snapshot.config.showAIBadge,
                nsfwMode: resolvedNsfw
            )

            if let err = snapshot.error, !err.isEmpty {
                if reset {
                    self.artistsError = err
                    if self.artists.isEmpty {
                        self.artistsNextUrl = nil
                    } else if self.selectedTab == 3 {
                        NativeHUD.showError(err)
                    }
                } else if self.selectedTab == 3 {
                    NativeHUD.showError(err)
                }
                if self.selectedTab == 3 {
                    self.updateStatusViews()
                }
                return
            }

            self.artistsError = nil
            self.artistsNextUrl = (snapshot.nextUrl?.isEmpty == false) ? snapshot.nextUrl : nil
            if reset {
                self.artists = snapshot.users
            } else {
                let existing = Set(self.artists.map(\.id))
                self.artists.append(contentsOf: snapshot.users.filter { !existing.contains($0.id) })
            }
            self.artistCollectionView.reloadData()
            if self.selectedTab == 3 {
                self.updateStatusViews()
            }
        }
    }

    private func scheduleShortContentAutoFillIfNeeded(forTab tab: Int) {
        guard tab == selectedTab, tab == 0 || tab == 1 || tab == 2 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectedTab == tab, self.view.window != nil else { return }
            self.performShortContentAutoFillIfNeeded(forTab: tab)
        }
    }

    private func performShortContentAutoFillIfNeeded(forTab tab: Int) {
        let scrollView: UICollectionView
        let hasItems: Bool
        let hasNextPage: Bool
        let isLoading: Bool
        let budgetRemaining: Int

        switch tab {
        case 0:
            scrollView = illustCollectionView
            hasItems = !illustArtworks.isEmpty
            hasNextPage = (illustNextUrl?.isEmpty == false)
            isLoading = isLoadingIllusts
            budgetRemaining = illustAutoFillRemaining
        case 1:
            scrollView = illustCollectionView
            hasItems = !mangaArtworks.isEmpty
            hasNextPage = (mangaNextUrl?.isEmpty == false)
            isLoading = isLoadingManga
            budgetRemaining = mangaAutoFillRemaining
        case 2:
            scrollView = novelCollectionView
            hasItems = !novels.isEmpty
            hasNextPage = (novelsNextUrl?.isEmpty == false)
            isLoading = isLoadingNovels
            budgetRemaining = novelAutoFillRemaining
        default:
            return
        }

        guard hasItems, hasNextPage, !isLoading, budgetRemaining > 0 else { return }
        scrollView.layoutIfNeeded()
        guard scrollView.bounds.height > 100 else { return }

        let contentHeight = max(
            scrollView.contentSize.height,
            scrollView.collectionViewLayout.collectionViewContentSize.height
        )
        guard contentHeight <= scrollView.bounds.height else { return }

        switch tab {
        case 0:
            illustAutoFillRemaining -= 1
            fetchArtworks(forTab: 0, reset: false)
        case 1:
            mangaAutoFillRemaining -= 1
            fetchArtworks(forTab: 1, reset: false)
        case 2:
            novelAutoFillRemaining -= 1
            fetchNovels(reset: false)
        default:
            break
        }
    }

    private func updateStatusViews() {
        let lang = PixAPRuntime.shared.settings.language
        let isLoadingCurrent: Bool
        let currentIsEmpty: Bool
        let currentError: String?
        let currentHasNextPage: Bool
        let emptyMessage: String

        switch selectedTab {
        case 0:
            isLoadingCurrent = isLoadingIllusts
            currentIsEmpty = illustArtworks.isEmpty
            currentError = illustError
            currentHasNextPage = (illustNextUrl?.isEmpty == false)
            emptyMessage = String(
                format: PixAPL10n.text("search_empty_illust_format", language: lang, fallback: "没有找到与“%@”相关的插画"),
                queryWord
            )
        case 1:
            isLoadingCurrent = isLoadingManga
            currentIsEmpty = mangaArtworks.isEmpty
            currentError = mangaError
            currentHasNextPage = (mangaNextUrl?.isEmpty == false)
            emptyMessage = String(
                format: PixAPL10n.text("search_empty_manga_format", language: lang, fallback: "没有找到与“%@”相关的漫画"),
                queryWord
            )
        case 2:
            isLoadingCurrent = isLoadingNovels
            currentIsEmpty = novels.isEmpty
            currentError = novelsError
            currentHasNextPage = (novelsNextUrl?.isEmpty == false)
            emptyMessage = String(
                format: PixAPL10n.text("search_empty_novel_format", language: lang, fallback: "没有找到与“%@”相关的小说"),
                queryWord
            )
        default:
            isLoadingCurrent = isLoadingArtists
            currentIsEmpty = artists.isEmpty
            currentError = artistsError
            currentHasNextPage = (artistsNextUrl?.isEmpty == false)
            emptyMessage = String(
                format: PixAPL10n.text("search_empty_artist_format", language: lang, fallback: "没有找到与“%@”相关的画师"),
                queryWord
            )
        }

        if isLoadingCurrent && currentIsEmpty {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
            return
        }
        loadingIndicator.stopAnimating()

        if let err = currentError, currentIsEmpty {
            emptyStateStack.isHidden = true
            errorStateView.show(message: err) { [weak self] in
                self?.retryCurrentTab()
            }
            return
        }

        errorStateView.hide()
        if currentIsEmpty && currentHasNextPage {
            emptyLabel.text = selectedTab == 3
                ? PixAPL10n.text("search_current_page_no_artist_match", language: lang, fallback: "当前页暂无可显示的画师")
                : PixAPL10n.text("search_current_page_no_match", language: lang, fallback: "当前页暂无符合筛选条件的作品")
            var cfg = loadMoreEmptyButton.configuration ?? UIButton.Configuration.prominentGlass()
            cfg.title = PixAPL10n.text("search_load_next_page", language: lang, fallback: "继续查找下一页")
            loadMoreEmptyButton.configuration = cfg
            loadMoreEmptyButton.isHidden = false
            emptyStateStack.isHidden = false
        } else if currentIsEmpty {
            emptyLabel.text = emptyMessage
            loadMoreEmptyButton.isHidden = true
            emptyStateStack.isHidden = false
        } else {
            loadMoreEmptyButton.isHidden = true
            emptyStateStack.isHidden = true
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === illustCollectionView {
            return displayedArtworks.count
        }
        if collectionView === novelCollectionView {
            return novels.count
        }
        return artists.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === illustCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            )
            let list = displayedArtworks
            guard let artworkCell = cell as? ArtworkGridCell, list.indices.contains(indexPath.item) else {
                return cell
            }
            let item = list[indexPath.item]
            let itemId = item.id
            artworkCell.configure(
                with: item,
                config: config,
                onToggleBookmark: { [weak self] in
                    self?.toggleBookmark(artworkId: itemId)
                },
                onPrivateBookmark: { [weak self] in
                    self?.toggleBookmark(artworkId: itemId, isPrivate: true, showPrivateTip: true)
                }
            )
            return artworkCell
        } else if collectionView === novelCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: NativeNovelSearchResultCell.reuseIdentifier,
                for: indexPath
            )
            guard let novelCell = cell as? NativeNovelSearchResultCell, novels.indices.contains(indexPath.item) else {
                return cell
            }
            let novel = novels[indexPath.item]
            let novelId = novel.id
            novelCell.configure(with: novel, nsfwMode: NovelContentFilter.coverMaskMode(for: novel, allowAI: filterState.searchAIType != 1))
            novelCell.onToggleBookmark = { [weak self] in
                self?.toggleNovelBookmark(novelId: novelId)
            }
            return novelCell
        } else {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
                for: indexPath
            )
            guard let artistCell = cell as? NativeArtistPreviewCell, artists.indices.contains(indexPath.item) else {
                return cell
            }
            let artist = artists[indexPath.item]
            let artistId = artist.id
            artistCell.configure(with: artist, nsfwMode: config.effectiveNsfwMode)
            artistCell.onTapArtist = { [weak self] in
                guard let self,
                      self.navigationController?.isPerformingEdgeSwipeBack != true,
                      !self.isPerformingEdgeSwipeBack else { return }
                self.openArtistProfile(artist)
            }
            artistCell.onToggleFollow = { [weak self] in
                self?.toggleFollowArtist(userId: artistId, forcePrivate: false)
            }
            artistCell.onTogglePrivateFollow = { [weak self] _ in
                self?.toggleFollowArtist(userId: artistId, forcePrivate: true)
            }
            artistCell.onTapArtwork = { [weak self] artIndex, _ in
                guard let self,
                      self.navigationController?.isPerformingEdgeSwipeBack != true,
                      !self.isPerformingEdgeSwipeBack else { return }
                self.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
            }
            return artistCell
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard navigationController?.isPerformingEdgeSwipeBack != true,
              !isPerformingEdgeSwipeBack else { return }
        if collectionView === novelCollectionView {
            guard novels.indices.contains(indexPath.item) else { return }
            openNovelReader(novels[indexPath.item])
            return
        }
        let list = displayedArtworks
        guard collectionView === illustCollectionView, list.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        activeArtistZoomID = nil
        let pager = ArtworkPagerViewController(
            items: list,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.onBookmarkChanged = { [weak self] id, bookmarked in
            self?.applyExternalIllustBookmark(artworkId: id, isBookmarked: bookmarked)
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

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        (cell as? NativeNovelSearchResultCell)?.ensureTranslationIfNeeded()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
        (cell as? NativeNovelSearchResultCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let list = displayedArtworks
        guard collectionView === illustCollectionView, list.indices.contains(indexPath.item) else { return nil }
        let item = list[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleBookmark(artworkId: item.id, isPrivate: isPrivate, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteWork(id: item.id)
                }
                self?.removeArtwork(id: item.id)
            },
            onMuteAuthor: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                }
                guard let self else { return }
                self.illustArtworks.removeAll { $0.authorId == item.authorId }
                self.mangaArtworks.removeAll { $0.authorId == item.authorId }
                self.illustCollectionView.reloadData()
                self.activePager?.updateItems(self.displayedArtworks)
                self.updateStatusViews()
            }
        )
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === activeScrollView {
            filterVisibility.syncAnchor(to: scrollView)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === activeScrollView {
            updateFloatingChromeForActiveScrollView(animated: true, fromUserScroll: true)
        }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 650 else { return }

        if scrollView === illustCollectionView {
            if selectedTab == 1 {
                if !isLoadingManga && mangaNextUrl != nil {
                    fetchArtworks(forTab: 1, reset: false)
                }
            } else if !isLoadingIllusts && illustNextUrl != nil {
                fetchArtworks(forTab: 0, reset: false)
            }
        } else if scrollView === novelCollectionView, !isLoadingNovels, novelsNextUrl != nil {
            fetchNovels(reset: false)
        } else if scrollView === artistCollectionView, !isLoadingArtists, artistsNextUrl != nil {
            fetchArtists(reset: false)
        }
    }

    // MARK: - WaterfallLayoutDelegate & FlowLayout

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        let list = displayedArtworks
        guard list.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: list[indexPath.item],
            width: width,
            pureImageMode: config.pureImageMode
        )
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }

    // MARK: - ArtworkZoomSourceProviding (一镜到底)

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        if let artistID = activeArtistZoomID,
           let idx = artists.firstIndex(where: { $0.id == artistID }),
           let cell = artistCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell {
            return cell.transitionImageView(forArtworkID: id)
        }
        guard let itemIndex = displayedArtworks.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        illustCollectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        illustCollectionView.layoutIfNeeded()
        return (illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard activeArtistZoomID == nil else { return }
        if selectedTab == 1 {
            guard !isLoadingManga, mangaNextUrl != nil else { return }
            fetchArtworks(forTab: 1, reset: false)
        } else {
            guard !isLoadingIllusts, illustNextUrl != nil else { return }
            fetchArtworks(forTab: 0, reset: false)
        }
    }

    // MARK: - Helpers

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyExternalIllustBookmark(artworkId: event.illustId, isBookmarked: event.isBookmarked)
    }

    private func applyExternalIllustBookmark(artworkId: Int, isBookmarked: Bool, animatedTab: Int? = nil) {
        applyArtworkBookmarkUpdate(artworkId: artworkId, isManga: false, isBookmarked: isBookmarked, animated: animatedTab == 0)
        applyArtworkBookmarkUpdate(artworkId: artworkId, isManga: true, isBookmarked: isBookmarked, animated: animatedTab == 1)
        FeedBookmarkSyncTracker.patchArtistPreviews(&artists, id: artworkId, isBookmarked: isBookmarked)
    }

    private func toggleBookmark(artworkId: Int, isPrivate: Bool = false, showPrivateTip: Bool = false) {
        let isManga = (selectedTab == 1), list = isManga ? mangaArtworks : illustArtworks
        guard let index = list.firstIndex(where: { $0.id == artworkId }) else { return }
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot, previous = list[index].isBookmarked
        let ticket = bookmarkSync.beginLocalRequest(id: artworkId, baseline: previous)
        applyExternalIllustBookmark(artworkId: artworkId, isBookmarked: isPrivate ? true : !previous, animatedTab: selectedTab)
        PixAPHaptics.impact(.light)
        FeedBookmarkSyncTracker.commitMutation(id: artworkId, previousBookmarked: previous, isPrivate: isPrivate ? true : nil, showPrivateTip: showPrivateTip, requestScope: scope) { [weak self] actual in
            guard let self else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: actual)
            guard decision.shouldApply else { return }
            self.applyExternalIllustBookmark(artworkId: artworkId, isBookmarked: decision.targetState)
            if decision.showError { NativeHUD.showError(PixAPL10n.text("failed", language: PixAPRuntime.shared.settings.language, fallback: "操作失败")) }
        }
    }

    private func applyArtworkBookmarkUpdate(artworkId: Int, isManga: Bool, isBookmarked: Bool, animated: Bool = false) {
        if isManga {
            if FeedBookmarkSyncTracker.patch(items: &mangaArtworks, id: artworkId, isBookmarked: isBookmarked, collectionView: selectedTab == 1 ? illustCollectionView : nil, animated: animated),
               selectedTab == 1, activeArtistZoomID == nil { activePager?.updateItems(mangaArtworks) }
        } else {
            if FeedBookmarkSyncTracker.patch(items: &illustArtworks, id: artworkId, isBookmarked: isBookmarked, collectionView: selectedTab == 0 ? illustCollectionView : nil, animated: animated),
               selectedTab == 0, activeArtistZoomID == nil { activePager?.updateItems(illustArtworks) }
        }
    }

    private func toggleNovelBookmark(novelId: Int) {
        guard let index = novels.firstIndex(where: { $0.id == novelId }) else { return }
        let current = novels[index]
        guard novelBookmarkInFlightTokens[current.id] == nil else { return }
        let reqToken = UUID()
        novelBookmarkInFlightTokens[current.id] = reqToken
        let next = !current.isBookmarked
        let isPrivate = PixAPRuntime.shared.settings.defaultPrivateLike
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        let expectedResetGen = novelDatasetResetGeneration
        let allowAI = (filterState.searchAIType != 1)
        novels[index].isBookmarked = next
        novels[index].totalBookmarks = max(0, novels[index].totalBookmarks + (next ? 1 : -1))
        if let cell = novelCollectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? NativeNovelSearchResultCell {
            cell.configure(with: novels[index], nsfwMode: NovelContentFilter.coverMaskMode(for: novels[index], allowAI: allowAI))
            cell.onToggleBookmark = { [weak self] in self?.toggleNovelBookmark(novelId: novelId) }
        }
        Task { @MainActor [weak self] in
            defer {
                if self?.novelBookmarkInFlightTokens[current.id] == reqToken {
                    self?.novelBookmarkInFlightTokens.removeValue(forKey: current.id)
                }
            }
            do {
                try await PixAPRuntime.shared.api.setNovelBookmark(novelId: current.id, bookmarked: next, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope)
                guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if next {
                    NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                        novelId: current.id,
                        tags: current.tags,
                        isBookmarked: true,
                        expectedScope: expectedScope
                    )
                } else {
                    NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(
                        novelId: current.id,
                        expectedScope: expectedScope
                    )
                }
                NovelBookmarkSyncRegistry.postChange(novelId: current.id, bookmarked: next, isPrivate: isPrivate)
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showSuccess(next ? PixAPL10n.text(isPrivate ? "novel_bookmarked_private" : "novel_bookmarked_public", language: lang, fallback: isPrivate ? "已悄悄收藏" : "已收藏小说") : PixAPL10n.text("bookmark_removed", language: lang, fallback: "已取消收藏"))
            } catch {
                guard let self, self.novelDatasetResetGeneration == expectedResetGen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                if let idx = self.novels.firstIndex(where: { $0.id == current.id }), self.novels[idx].isBookmarked == next {
                    self.novels[idx].isBookmarked = !next
                    self.novels[idx].totalBookmarks = max(0, self.novels[idx].totalBookmarks + (next ? -1 : 1))
                    self.novelCollectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                }
                if !(error is CancellationError) { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }

    @objc private func handleNovelBookmarkDidChange(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int, let bookmarked = note.userInfo?["bookmarked"] as? Bool,
              let idx = novels.firstIndex(where: { $0.id == nid }), novels[idx].isBookmarked != bookmarked else { return }
        novels[idx].isBookmarked = bookmarked
        novels[idx].totalBookmarks = max(0, novels[idx].totalBookmarks + (bookmarked ? 1 : -1))
        if let cell = novelCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeNovelSearchResultCell {
            cell.configure(with: novels[idx], nsfwMode: NovelContentFilter.coverMaskMode(for: novels[idx], allowAI: filterState.searchAIType != 1))
            cell.onToggleBookmark = { [weak self] in self?.toggleNovelBookmark(novelId: nid) }
        }
    }

    func openNovelReader(_ novel: PixivNovel) {
        let nid = novel.id
        PixAPNovelZoomPresenter.present(
            novelId: nid, preloadedNovel: novel, allowAI: filterState.searchAIType != 1, from: self
        ) { [weak self] in
            guard let self, let idx = self.novels.firstIndex(where: { $0.id == nid }) else { return nil }
            return self.novelCollectionView.cellForItem(at: IndexPath(item: idx, section: 0))?.contentView
        }
    }

    private func removeArtwork(id: Int) {
        let isManga = (selectedTab == 1)
        if isManga {
            guard let idx = mangaArtworks.firstIndex(where: { $0.id == id }) else { return }
            mangaArtworks.remove(at: idx)
            illustCollectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
            if activeArtistZoomID == nil {
                activePager?.updateItems(mangaArtworks)
            }
        } else {
            guard let idx = illustArtworks.firstIndex(where: { $0.id == id }) else { return }
            illustArtworks.remove(at: idx)
            illustCollectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
            if activeArtistZoomID == nil {
                activePager?.updateItems(illustArtworks)
            }
        }
        updateStatusViews()
    }

    func openArtistProfile(_ artist: UserPreviewItem) {
        let artistId = artist.id
        let profileVC = UserProfileViewController(
            userId: artistId,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl
        )
        PixAPProfileZoomPresenter.present(profileVC, userId: artistId, from: self) { [weak self] in
            guard let self, let idx = self.artists.firstIndex(where: { $0.id == artistId }) else { return nil }
            return self.artistCollectionView.cellForItem(at: IndexPath(item: idx, section: 0))?.contentView
        }
    }

    #if targetEnvironment(simulator)
    func selectDemoTab(_ index: Int) {
        loadViewIfNeeded()
        selectSearchDomain(index)
    }

    func scrollDemo(by points: CGFloat) {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        let sv = activeScrollView
        let targetY = -sv.adjustedContentInset.top + points
        sv.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
        updateFloatingChromeForActiveScrollView(animated: false)
    }
    #endif

    private func toggleFollowArtist(userId: Int, forcePrivate: Bool = false) {
        guard let index = artists.firstIndex(where: { $0.id == userId }) else { return }
        let nextGen = (followGenerationByUserId[userId] ?? 0) &+ 1
        followGenerationByUserId[userId] = nextGen
        let previousFollowed = artists[index].isFollowed
        let nextFollowed = forcePrivate ? true : !previousFollowed
        artists[index].isFollowed = nextFollowed
        artistCollectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: userId,
                follow: nextFollowed,
                isPrivate: forcePrivate
            )
            guard self.followGenerationByUserId[userId] == nextGen else { return }
            if !ok {
                if let idx = self.artists.firstIndex(where: { $0.id == userId }) {
                    self.artists[idx].isFollowed = previousFollowed
                    self.artistCollectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                }
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func openArtistPreviewPager(artist: UserPreviewItem, initialIndex: Int) {
        guard !artist.illusts.isEmpty,
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        activeArtistZoomID = artist.id
        let pager = ArtworkPagerViewController(
            items: artist.illusts,
            initialIndex: min(max(0, initialIndex), artist.illusts.count - 1),
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }
}

extension SearchResultViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let pad = isPad
        let side: CGFloat = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let adjusted = collectionView.adjustedContentInset
        let sectionInset = (collectionViewLayout as? UICollectionViewFlowLayout)?.sectionInset
            ?? UIEdgeInsets(top: 10, left: side, bottom: 20, right: side)
        let rawWidth = max(
            160,
            collectionView.bounds.width
                - adjusted.left
                - adjusted.right
                - sectionInset.left
                - sectionInset.right
        )
        if collectionView === novelCollectionView {
            let cols: CGFloat = pad ? 2 : 1
            let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
            return CGSize(width: cardWidth, height: NativeNovelSearchResultCell.preferredHeight)
        }
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        return CGSize(width: cardWidth, height: NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth))
    }
}
