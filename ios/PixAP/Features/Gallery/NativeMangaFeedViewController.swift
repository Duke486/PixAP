import PixAPCore
import UIKit

/// Pure UIKit Manga hub feed (`推荐 / 最新 / 排行`) replacing Flutter `RecomMangaPage`.
///
/// Reuses `WaterfallLayout`, `ArtworkGridCell`, `NsfwStarMaskView`, AI translation,
/// single-layer `LiquidGlassSegmentedControl`, and full native iOS Zoom Transitions
/// (`ArtworkZoomSourceProviding`) to/from `ArtworkPagerViewController`.
final class NativeMangaFeedViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private enum FeedTab: Int, CaseIterable {
        case recommended = 0
        case newest = 1
        case ranking = 2

        func title(language: AppLanguage) -> String {
            switch self {
            case .recommended:
                return PixAPL10n.text("recommend", language: language, fallback: "推荐")
            case .newest:
                return PixAPL10n.text("manga_tab_newest", language: language, fallback: "最新")
            case .ranking:
                return PixAPL10n.text("rank", language: language, fallback: "排行")
            }
        }

        func emptyMessage(language: AppLanguage) -> String {
            switch self {
            case .recommended:
                return PixAPL10n.text("manga_empty_recommended", language: language, fallback: "暂无推荐漫画")
            case .newest:
                return PixAPL10n.text("manga_empty_newest", language: language, fallback: "暂无最新漫画")
            case .ranking:
                return PixAPL10n.text("manga_empty_ranking", language: language, fallback: "暂无漫画排行")
            }
        }
    }

    private struct RankModeOption: Equatable {
        let key: String
        let l10nKey: String
        let fallback: String
        let isR18: Bool

        func title(language: AppLanguage) -> String {
            PixAPL10n.text(l10nKey, language: language, fallback: fallback)
        }

        static let all: [RankModeOption] = [
            RankModeOption(key: "day_manga", l10nKey: "manga_rank_day", fallback: "日榜", isR18: false),
            RankModeOption(key: "week_manga", l10nKey: "manga_rank_week", fallback: "周榜", isR18: false),
            RankModeOption(key: "month_manga", l10nKey: "manga_rank_month", fallback: "月榜", isR18: false),
            RankModeOption(key: "week_rookie_manga", l10nKey: "manga_rank_rookie", fallback: "新人", isR18: false),
            RankModeOption(key: "day_r18_manga", l10nKey: "manga_rank_day_r18", fallback: "R-18 日榜", isR18: true),
            RankModeOption(key: "week_r18_manga", l10nKey: "manga_rank_week_r18", fallback: "R-18 周榜", isR18: true),
        ]

        static var available: [RankModeOption] {
            if PixAPRuntime.shared.isDemoMode {
                return all.filter { !$0.isR18 }
            }
            return all
        }
    }

    private var currentTab: FeedTab = .recommended
    private var selectedRankModeKey: String = "day_manga"
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isLoading = false
    private var fetchGeneration = 0
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var tabCache = FeedPageSessionCache()
    private var lastSyncedBoundsSize: CGSize = .zero
    private weak var activePager: ArtworkPagerViewController?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let segmentedControl = LiquidGlassSegmentedControl()
    private let rankModeButton = UIButton(type: .system)
    private var segmentTrailingToBar: NSLayoutConstraint!
    private var segmentTrailingToRankButton: NSLayoutConstraint!

    private let waterfall = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init()")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        config = liveDisplayConfig()

        waterfall.delegate = self
        waterfall.defaultColumns = max(1, config.columns)
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self, self.artworks.indices.contains(indexPath.item) else { return nil }
                return self.artworks[indexPath.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        collectionView.prefetchDataSource = prefetcher
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        buildStatusViews()
        buildTopBar()

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapAccountDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)

        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(
            collectionView: collectionView
        ) { [weak self] indexPath in
            guard let self, self.artworks.indices.contains(indexPath.item) else { return nil }
            return self.artworks[indexPath.item]
        }
        // 用户决策：漫画 1 级细分页（推荐 / 最新 / 排行）默认支持左右滑动切换。
        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            canStep: { [weak self] delta in
                guard let self else { return false }
                let nextRaw = self.currentTab.rawValue + delta
                return FeedTab(rawValue: nextRaw) != nil
            },
            onStep: { [weak self] delta in
                guard let self,
                      let next = FeedTab(rawValue: self.currentTab.rawValue + delta) else { return }
                self.segmentedControl.setSelectedIndex(next.rawValue, animated: true)
                self.segmentedControl.sendActions(for: .valueChanged)
            },
            contentViewProvider: { [weak self] in self?.collectionView },
            segmentedControlsProvider: { [weak self] in self.map { [$0.segmentedControl] } ?? [] }
        )

        applyLayoutMetrics()
        syncNsfwModeFromDefaults()
        navigationController?.enableSystemEdgeSwipeBack()
        fetch(reset: true)
    }

    private var pendingCoreRefetch = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
        syncNsfwModeFromDefaults()
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            rebuildHeaderTitles()
            rebuildRankModeMenu()
            fetch(reset: true)
        }
    }

    #if targetEnvironment(macCatalyst)
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(handleClose)
            )
        ]
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if view.window != nil {
            becomeFirstResponder()
        }
    }
    #endif

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMetrics()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = view.bounds.size
        if currentSize.width > 1, currentSize.height > 1, currentSize != lastSyncedBoundsSize {
            lastSyncedBoundsSize = currentSize
            let live = liveDisplayConfig()
            if live.columns != waterfall.defaultColumns || live.columns != config.columns {
                config = live
                waterfall.defaultColumns = max(1, live.columns)
                waterfall.invalidateLayout()
            }
        }
        applyLayoutMetrics()
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfall.defaultColumns = max(1, config.columns)
                applyLayoutMetrics()
                waterfall.invalidateLayout()
                syncNsfwModeFromDefaults()
                collectionView.reloadData()
                return
            }
            guard category.requiresFeedRefetch else { return }
            tabCache.clear()
        }
        if notification.name == .pixapMuteDidChange {
            tabCache.clear()
            if isPixAPActivelyVisible {
                filterArtworksInPlaceForLiveMutes()
            } else {
                pendingCoreRefetch = true
            }
            return
        }
        if notification.name == .pixapAccountDidChange {
            artworkPrefetcher?.cancelAll()
            tabCache.clear()
            fetchGeneration += 1
            artworks = []
            nextUrl = nil
            collectionView.reloadData()
        }
        if !RankModeOption.available.contains(where: { $0.key == selectedRankModeKey }) {
            selectedRankModeKey = RankModeOption.available.first?.key ?? "day_manga"
        }
        rebuildHeaderTitles()
        rebuildRankModeMenu()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetch(reset: true)
        } else {
            pendingCoreRefetch = true
        }
    }

    private func filterArtworksInPlaceForLiveMutes() {
        let allowAI = currentTab == .ranking && selectedRankModeKey.contains("ai")
        let filtered = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        guard filtered != artworks else { return }
        artworks = filtered
        waterfall.invalidateLayout()
        collectionView.reloadData()
        activePager?.updateItems(artworks)
        if errorStateView.isHidden {
            let lang = PixAPRuntime.shared.settings.language
            emptyLabel.text = currentTab.emptyMessage(language: lang)
            emptyLabel.isHidden = isLoading || !artworks.isEmpty
        }
    }

    private func removeArtworksInPlace(where predicate: (ArtworkCardItem) -> Bool) {
        guard artworks.contains(where: predicate) else { return }
        artworks.removeAll(where: predicate)
        waterfall.invalidateLayout()
        collectionView.reloadData()
        activePager?.updateItems(artworks)
        if errorStateView.isHidden {
            let lang = PixAPRuntime.shared.settings.language
            emptyLabel.text = currentTab.emptyMessage(language: lang)
            emptyLabel.isHidden = isLoading || !artworks.isEmpty
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        collectionView.reloadData()
    }

    private func buildTopBar() {
        let lang = PixAPRuntime.shared.settings.language
        topBar.backgroundColor = .clear
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.applyLiquidGlassButtonStyle()
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        topBar.addSubview(backButton)

        segmentedControl.preferredControlHeight = 38
        segmentedControl.horizontalItemPadding = 12
        segmentedControl.apportionsSegmentWidthsByContent = true
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.addTarget(self, action: #selector(handleTabChanged), for: .valueChanged)
        rebuildHeaderTitles()
        topBar.addSubview(segmentedControl)

        rankModeButton.showsMenuAsPrimaryAction = true
        rankModeButton.translatesAutoresizingMaskIntoConstraints = false
        rankModeButton.setContentHuggingPriority(.required, for: .horizontal)
        rankModeButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        rebuildRankModeMenu()
        rankModeButton.isHidden = currentTab != .ranking
        topBar.addSubview(rankModeButton)

        let safe = view.safeAreaLayoutGuide
        let centerX = segmentedControl.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        centerX.priority = .defaultLow

        segmentTrailingToBar = segmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: topBar.trailingAnchor)
        segmentTrailingToRankButton = segmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: rankModeButton.leadingAnchor, constant: -8)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),

            centerX,
            segmentedControl.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            segmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 8),
            segmentedControl.heightAnchor.constraint(equalToConstant: 38),

            rankModeButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            rankModeButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            rankModeButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        updateRankModeButtonVisibility()
    }

    private func rebuildHeaderTitles() {
        let lang = PixAPRuntime.shared.settings.language
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        let titles = FeedTab.allCases.map { $0.title(language: lang) }
        segmentedControl.configure(titles: titles, selectedIndex: currentTab.rawValue)
    }

    private func rebuildRankModeMenu() {
        let lang = PixAPRuntime.shared.settings.language
        let options = RankModeOption.available
        let activeOption = options.first(where: { $0.key == selectedRankModeKey }) ?? options[0]
        selectedRankModeKey = activeOption.key

        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.title = activeOption.title(language: lang)
        cfg.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 4
        cfg.baseForegroundColor = .label
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 9)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .semibold)
            return out
        }
        rankModeButton.configuration = cfg
        rankModeButton.applyLiquidGlassButtonStyle()

        let actions = options.map { option in
            UIAction(
                title: option.title(language: lang),
                state: option.key == selectedRankModeKey ? .on : .off
            ) { [weak self] _ in
                guard let self, self.selectedRankModeKey != option.key else { return }
                PixAPHaptics.selection()
                self.selectedRankModeKey = option.key
                self.rebuildRankModeMenu()
                self.artworks = []
                self.nextUrl = nil
                self.waterfall.invalidateLayout()
                self.collectionView.reloadData()
                self.fetch(reset: true)
            }
        }
        rankModeButton.menu = UIMenu(
            title: PixAPL10n.text("manga_rank_mode_menu", language: lang, fallback: "漫画榜单"),
            children: actions
        )
    }

    private func updateRankModeButtonVisibility() {
        let showRank = currentTab == .ranking
        rankModeButton.isHidden = !showRank
        segmentTrailingToBar.isActive = !showRank
        segmentTrailingToRankButton.isActive = showRank
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        let bg = UIView()
        bg.backgroundColor = .clear
        bg.addSubview(loadingIndicator)
        collectionView.backgroundView = bg
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: bg.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: bg.centerYAnchor),
        ])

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
            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func applyLayoutMetrics() {
        guard isViewLoaded else { return }
        let pad = UIDevice.current.isPadOrMac && view.bounds.width >= 600
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = pad ? 14 : 10
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let leftInset = side + max(systemLeft, additional.left)
        let rightInset = side + systemRight
        let targetCols = max(1, config.columns)
        let targetInsets = UIEdgeInsets(top: 10, left: leftInset, bottom: 20, right: rightInset)
        if waterfall.defaultColumns != targetCols
            || waterfall.columnSpacing != spacing
            || waterfall.rowSpacing != spacing
            || waterfall.sectionInsets != targetInsets {
            waterfall.defaultColumns = targetCols
            waterfall.columnSpacing = spacing
            waterfall.rowSpacing = spacing
            waterfall.sectionInsets = targetInsets
            waterfall.invalidateLayout()
        }
        let topInset: CGFloat = 56
        if abs(collectionView.contentInset.top - topInset) > 0.5 {
            collectionView.contentInset.top = topInset
            collectionView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    private func syncNsfwModeFromDefaults() {
        let saved = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        guard saved != config.effectiveNsfwMode else { return }
        config = FeedDisplayConfig(
            columns: config.columns,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: saved
        )
        collectionView.reloadData()
    }

    @objc private func handleClose() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleTabChanged() {
        guard let nextTab = FeedTab(rawValue: segmentedControl.selectedSegmentIndex) else { return }
        PixAPHaptics.selection()
        if nextTab == currentTab {
            let top = CGPoint(x: 0, y: -collectionView.adjustedContentInset.top)
            collectionView.setContentOffset(top, animated: !UIAccessibility.isReduceMotionEnabled)
            return
        }
        tabCache.store(key: "\(currentTab.rawValue)|\(selectedRankModeKey)", items: artworks, nextUrl: nextUrl, sourceEpoch: tabCache.currentContentEpoch)
        currentTab = nextTab
        updateRankModeButtonVisibility()
        let allowAI = currentTab == .ranking && selectedRankModeKey.contains("ai")
        if let cached = tabCache.load(key: "\(currentTab.rawValue)|\(selectedRankModeKey)", allowAI: allowAI) {
            artworkPrefetcher?.cancelAll(); refreshControl.endRefreshing()
            fetchGeneration += 1; isLoading = false; loadingIndicator.stopAnimating(); errorStateView.hide()
            artworks = cached.items; nextUrl = cached.nextUrl; emptyLabel.isHidden = !artworks.isEmpty
            waterfall.invalidateLayout(); collectionView.reloadData()
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
            activePager?.updateItems(artworks)
            return
        }
        artworks = []
        nextUrl = nil
        errorStateView.hide()
        emptyLabel.isHidden = true
        waterfall.invalidateLayout()
        collectionView.reloadData()
        fetch(reset: true)
    }

    @objc private func handleRefresh() {
        tabCache.clear()
        fetch(reset: true)
    }

    private func fetch(reset: Bool) {
        if reset {
            artworkPrefetcher?.cancelAll()
            fetchGeneration += 1
            isLoading = true
            errorStateView.hide()
            if artworks.isEmpty {
                loadingIndicator.startAnimating()
                emptyLabel.isHidden = true
            }
        } else {
            guard !isLoading, let cursor = nextUrl, !cursor.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let fetchEpoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        let tab = currentTab
        let rankKey = selectedRankModeKey
        let cursor = reset ? nil : nextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot: RecommendedMangaSnapshot
            switch tab {
            case .recommended:
                snapshot = await NativeCoreService.shared.fetchRecommendedManga(nextUrl: cursor)
            case .newest:
                snapshot = await NativeCoreService.shared.fetchNewIllusts(contentType: "manga", nextUrl: cursor)
            case .ranking:
                snapshot = await NativeCoreService.shared.fetchMangaRanking(mode: rankKey, date: nil, nextUrl: cursor)
            }
            guard self.fetchGeneration == gen,
                  PixAPRuntime.shared.auth.activeScopeSnapshot.epoch == fetchEpoch else { return }
            self.isLoading = false
            self.loadingIndicator.stopAnimating()
            self.refreshControl.endRefreshing()
            if let err = snapshot.error {
                if self.artworks.isEmpty {
                    self.emptyLabel.isHidden = true
                    self.errorStateView.show(message: err) { [weak self] in
                        self?.fetch(reset: true)
                    }
                } else {
                    NativeHUD.showError(err)
                }
                return
            }
            self.errorStateView.hide()
            let previousColumns = self.waterfall.defaultColumns
            self.config = self.liveDisplayConfig()
            let targetColumns = max(1, self.config.columns)
            self.nextUrl = snapshot.nextUrl
            let lang = PixAPRuntime.shared.settings.language
            self.emptyLabel.text = tab.emptyMessage(language: lang)
            if reset {
                self.tabCache.markContentLoaded(epoch: fetchEpoch)
                self.tabCache.store(key: "\(tab.rawValue)|\(rankKey)", items: snapshot.artworks, nextUrl: snapshot.nextUrl, sourceEpoch: fetchEpoch)
                self.artworks = snapshot.artworks
                self.emptyLabel.isHidden = !self.artworks.isEmpty
                self.waterfall.defaultColumns = targetColumns
                self.waterfall.invalidateLayout()
                self.collectionView.reloadData()
            } else {
                let seen = Set(self.artworks.map(\.id))
                let appended = snapshot.artworks.filter { !seen.contains($0.id) }
                guard !appended.isEmpty else {
                    self.emptyLabel.isHidden = !self.artworks.isEmpty
                    return
                }
                let canIncrementalInsert = !self.artworks.isEmpty
                    && previousColumns == targetColumns
                    && self.collectionView.window != nil
                    && self.collectionView.numberOfSections > 0
                    && self.collectionView.numberOfItems(inSection: 0) == self.artworks.count
                if canIncrementalInsert {
                    let startIndex = self.artworks.count
                    let newIndexPaths = (startIndex..<(startIndex + appended.count)).map {
                        IndexPath(item: $0, section: 0)
                    }
                    UIView.performWithoutAnimation {
                        self.waterfall.markNextUpdateAsPureTailAppend()
                        self.collectionView.performBatchUpdates {
                            self.artworks.append(contentsOf: appended)
                            self.collectionView.insertItems(at: newIndexPaths)
                        }
                    }
                } else {
                    self.artworks.append(contentsOf: appended)
                    self.waterfall.defaultColumns = targetColumns
                    self.waterfall.invalidateLayout()
                    self.collectionView.reloadData()
                }
                self.emptyLabel.isHidden = !self.artworks.isEmpty
            }
            self.activePager?.updateItems(self.artworks)
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        artworks.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        )
        if let artworkCell = cell as? ArtworkGridCell, artworks.indices.contains(indexPath.item) {
            let item = artworks[indexPath.item]
            artworkCell.configure(
                with: item,
                config: config,
                onToggleBookmark: { [weak self] in
                    self?.handleBookmarkAction(id: item.id, explicitTarget: nil, forcePrivate: nil)
                },
                onPrivateBookmark: { [weak self] in
                    self?.handleBookmarkAction(id: item.id, explicitTarget: true, forcePrivate: true, showPrivateTip: true)
                }
            )
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard artworks.indices.contains(indexPath.item) else { return }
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

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if !isLoading, !artworks.isEmpty, indexPath.item >= max(artworks.count - 6, 0) {
            fetch(reset: false)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard artworks.indices.contains(indexPath.item) else { return nil }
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

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !isLoading, let cursor = nextUrl, !cursor.isEmpty else { return }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 650 { fetch(reset: false) }
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyExternalBookmarkState(id: event.illustId, isBookmarked: event.isBookmarked)
    }

    private func applyExternalBookmarkState(id: Int, isBookmarked: Bool) {
        if FeedBookmarkSyncTracker.patch(items: &artworks, id: id, isBookmarked: isBookmarked, collectionView: collectionView) {
            activePager?.updateItems(artworks)
        }
    }

    private func handleBookmarkAction(
        id: Int,
        explicitTarget: Bool?,
        forcePrivate: Bool?,
        showPrivateTip: Bool = false
    ) {
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
            guard loggedIn else {
                PixAPNavigationBus.navigate(.login)
                return
            }
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope),
                  let index = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let current = self.artworks[index]
            let previousBookmarked = current.isBookmarked
            let nextBookmarked = explicitTarget ?? (forcePrivate == true ? true : !previousBookmarked)
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: previousBookmarked)

            self.artworks[index] = current.withBookmarked(nextBookmarked)
            if let cell = self.collectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ArtworkGridCell {
                cell.updateBookmarked(nextBookmarked, animated: true)
            }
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
                if showPrivateTip && forcePrivate == true && decision.targetState {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
                self.applyExternalBookmarkState(id: id, isBookmarked: decision.targetState)
            } else {
                self.applyExternalBookmarkState(id: id, isBookmarked: decision.targetState)
                let lang = PixAPRuntime.shared.settings.language
                let actionLabel = nextBookmarked
                    ? PixAPL10n.text("bookmark", language: lang, fallback: "收藏")
                    : PixAPL10n.text("unbookmark", language: lang, fallback: "取消收藏")
                let failedLabel = PixAPL10n.text("failed", language: lang, fallback: "失败")
                let separator = (lang == .enUS || lang == .ko) ? " " : ""
                NativeHUD.showError("\(actionLabel)\(separator)\(failedLabel)")
            }
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        let cvSize = collectionView.bounds.size
        let liveSize = (cvSize.width > 1 && cvSize.height > 1)
            ? cvSize
            : ((view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size)
        let live = NativeCoreService.shared.currentDisplayConfig(containerSize: liveSize)
        if config.columns != live.columns {
            config = live
        }
        return max(1, live.columns)
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let path = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: path) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: path) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        fetch(reset: false)
    }
}

#if targetEnvironment(macCatalyst)
extension NativeMangaFeedViewController: MacRefreshable {
    @discardableResult
    func performMacRefresh() -> Bool {
        guard isViewLoaded else { return false }
        if !refreshControl.isRefreshing {
            refreshControl.beginRefreshing()
        }
        handleRefresh()
        return true
    }
}
#endif
