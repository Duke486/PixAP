import PixAPCore
import UIKit

/// 3.0 Home → 漫画 (Manga) tab embedded inside `HomeContainerViewController`.
///
/// Features:
/// - Conditional Infuse-style 「继续阅读」 horizontal shelf (方案 A: automatically shown only when
///   unfinished serialized or long manga exist in `MangaContinueReadingStore`, zero footprint when empty).
/// - Single-layer `LiquidGlassSegmentedControl` (`推荐 | 最新`).
/// - Full `WaterfallLayout`, `ArtworkGridCell`, `NsfwStarMaskView`, and `.zoom` 一镜到底.
// 用户决策：3.0 首页「漫画」Tab 顶部仅在存在未读完连载/长篇漫画时自动浮现 Infuse 风格「继续阅读」横滑栏，无记录零占位；下接单层液态玻璃「推荐 / 最新」切换与瀑布流。
final class HomeMangaTabViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private enum FeedMode: Int, CaseIterable {
        case recommended = 0
        case newest = 1
    }

    private enum Section: Int, CaseIterable {
        case header
        case artworks
    }

    private enum HeaderRow {
        case continueReading
        case modeSwitcher
    }

    private static let baseSectionInsets = UIEdgeInsets(top: 8, left: PixAPLayoutTokens.pageSideInsetPhone, bottom: 8, right: PixAPLayoutTokens.pageSideInsetPhone)

    private let waterfall = WaterfallLayout()
    let collectionView: UICollectionView
    private var prefetcher: ArtworkFeedPrefetcher?
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = TopDropLoadingIndicatorView()
    private var loadingIndicatorTopConstraint: NSLayoutConstraint?
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private enum ZoomOrigin {
        case waterfall
        case continueReading
    }

    private struct ContinueShelfRecord: Equatable {
        let entry: MangaContinueReadingStore.Entry
        let card: ArtworkCardItem
    }

    private var mode: FeedMode = .recommended
    private var artworks: [ArtworkCardItem] = []
    private var continueRecords: [ContinueShelfRecord] = []
    private var hasLoadedContinueSession = false
    private var hasPendingContinueReorder = false
    private var isViewCurrentlyVisible = false
    private var pendingContinueReorderTask: Task<Void, Never>?
    private var coverRepairTask: Task<Void, Never>?
    private var repairedCoverIDsInSession: Set<Int> = []
    private let continueShelfView = InfuseHorizontalShelfView()
    private var activeZoomOrigin: ZoomOrigin = .waterfall
    private var activeZoomInitialArtworkID: Int?
    private var nextURL: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isLoading = false
    private var autoBackfillCount = 0
    private var fetchGeneration = 0
    private var activeFetchTask: Task<Void, Never>?
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var tabCache = FeedPageSessionCache()
    private var lastSyncedBoundsSize: CGSize = .zero
    private var pendingRefetch = false
    private weak var activePager: ArtworkPagerViewController?
    private weak var activeContinuePager: ArtworkPagerViewController?
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var floatingModeSwitcher: HomeFloatingModeSwitcherOverlay?

    private var isCoveringModalPresented: Bool {
        presentedViewController != nil
            || navigationController?.presentedViewController != nil
            || tabBarController?.presentedViewController != nil
            || view.window?.rootViewController?.presentedViewController != nil
            || activeContinuePager != nil
            || activePager != nil
    }

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyInsets()
        }
    }

    var onRequestLogin: (() -> Void)?
    var primaryScrollView: UIScrollView { collectionView }

    private var headerRows: [HeaderRow] {
        var rows: [HeaderRow] = []
        if PixAPRuntime.shared.settings.mangaContinueReadingEnabled && !continueRecords.isEmpty {
            rows.append(.continueReading)
        }
        rows.append(.modeSwitcher)
        return rows
    }

    init() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        activeFetchTask?.cancel()
        pendingContinueReorderTask?.cancel()
        coverRepairTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset
        config = liveDisplayConfig()

        waterfall.delegate = self
        waterfall.defaultColumns = max(1, config.columns)
        waterfall.sectionInsets = Self.baseSectionInsets

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, Section(rawValue: ip.section) == .artworks, self.artworks.indices.contains(ip.item) else { return nil }
                return self.artworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        prefetcher = pf
        collectionView.prefetchDataSource = pf
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.register(ContinueShelfHostCell.self, forCellWithReuseIdentifier: ContinueShelfHostCell.reuseID)
        collectionView.register(HomeSubModeSwitcherCell.self, forCellWithReuseIdentifier: HomeSubModeSwitcherCell.reuseID)
        bindContinueShelfCallbacks()
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        errorStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(errorStateView)

        let switcher = HomeFloatingModeSwitcherOverlay(hostView: view)
        switcher.onChange = { [weak self] idx in
            if let target = FeedMode(rawValue: idx) { self?.switchMode(to: target) }
        }
        floatingModeSwitcher = switcher
        refreshSwitcherTitles()

        let safe = view.safeAreaLayoutGuide
        let loadingTop = loadingIndicator.topAnchor.constraint(
            equalTo: safe.topAnchor,
            constant: PixAPLayoutTokens.homeLoadingIndicatorTopOffset(switcherRestingOffsetY: switcherRestingOffsetY())
        )
        loadingIndicatorTopConstraint = loadingTop
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingTop,

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])

        directDownloadHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: collectionView) { [weak self] ip in
            guard let self, Section(rawValue: ip.section) == .artworks, self.artworks.indices.contains(ip.item) else { return nil }
            return self.artworks[ip.item]
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleContinueReadingChanged), name: .pixapMangaContinueReadingDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))

        reloadContinueReading()
        applyInsets()
        fetchFeed(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Keep session order intact while `.zoom` dismissal lands on the exact original card.
        if pendingRefetch {
            pendingRefetch = false
            fetchFeed(reset: true)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewCurrentlyVisible = true
        if hasPendingContinueReorder {
            scheduleDelayedContinueReadingReorder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewCurrentlyVisible = false
        pendingContinueReorderTask?.cancel()
        pendingContinueReorderTask = nil
        pauseBackgroundLoading()
    }

    func pauseBackgroundLoading() {
        prefetcher?.cancelAll()
        for cell in collectionView.visibleCells { (cell as? ArtworkGridCell)?.cancelTranslation() }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
        updateFloatingSwitcherLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size.width > 1, size.height > 1, size != lastSyncedBoundsSize {
            lastSyncedBoundsSize = size
            let live = liveDisplayConfig()
            if live.columns != waterfall.defaultColumns || live.columns != config.columns {
                config = live
                waterfall.defaultColumns = max(1, live.columns)
                waterfall.invalidateLayout()
            }
        }
        applyInsets()
        updateFloatingSwitcherLayout()
    }

    private func refreshSwitcherTitles() {
        let lang = PixAPRuntime.shared.settings.language
        floatingModeSwitcher?.configure(
            titles: [
                PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                PixAPL10n.text("manga_tab_newest", language: lang, fallback: "最新"),
            ],
            selectedIndex: mode.rawValue
        )
    }

    private func switcherRestingOffsetY() -> CGFloat {
        PixAPLayoutTokens.homeModeSwitcherRestingOffsetY(
            hasContinueReading: headerRows.contains(.continueReading),
            rowSpacing: waterfall.rowSpacing
        )
    }

    private func updateFloatingSwitcherLayout() {
        guard isViewLoaded else { return }
        let loadingTop = PixAPLayoutTokens.homeLoadingIndicatorTopOffset(
            switcherRestingOffsetY: switcherRestingOffsetY()
        )
        if loadingIndicatorTopConstraint?.constant != loadingTop {
            loadingIndicatorTopConstraint?.constant = loadingTop
        }
        floatingModeSwitcher?.syncLayout(
            topPinnedY: view.safeAreaInsets.top + 4,
            restingOffsetY: switcherRestingOffsetY(),
            scrollOffsetPastTop: collectionView.contentOffset.y + collectionView.adjustedContentInset.top,
            alignLeading: view.bounds.width >= 600,
            leadingInset: waterfall.sectionInsets.left
        )
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = collectionView.adjustedContentInset
        collectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        tabCache.clear()
        hasLoadedContinueSession = false
        hasPendingContinueReorder = false
        repairedCoverIDsInSession.removeAll()
        coverRepairTask?.cancel()
        coverRepairTask = nil
        reloadContinueReading(preserveSessionOrder: false)
        fetchFeed(reset: true)
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : viewIfLoaded?.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let insets = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom, right: 0)
        if collectionView.contentInset != insets {
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        var sec = Self.baseSectionInsets
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        sec.left = side + max(systemLeft, additional.left)
        sec.right = side + systemRight
        let spacing = PixAPLayoutTokens.gridSpacing(isPadLayout: view.bounds.width >= 600)
        if waterfall.sectionInsets != sec || waterfall.columnSpacing != spacing || waterfall.rowSpacing != spacing {
            waterfall.columnSpacing = spacing
            waterfall.rowSpacing = spacing
            waterfall.sectionInsets = sec
            waterfall.invalidateLayout()
        }
    }

    // 用户决策：漫画继续阅读打开返回时先保持原位完成一镜到底，返回约 0.38s 后再以流畅动画互换卡片顺序。
    private func reloadContinueReading(preserveSessionOrder: Bool = false, animateShelfReorder: Bool = false) {
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        let raw = rt.mangaContinueReadingStore.recentEntries(for: scope, limit: 12)
        let core = NativeCoreService.shared
        // P0-02: Never render raw covers for legacy entries lacking authoritative content-filter metadata,
        // and re-evaluate live 4-dimension content-filter & mute rules before surfacing on the shelf.
        let metadataVerified = raw.filter(\.hasContentMetadata)

        // Self-heal entries whose coverURL was previously stored as a stale local sandbox `/var/...` path or nil.
        let brokenIDs = metadataVerified.compactMap { entry -> Int? in
            guard let rawURL = entry.coverURL, !rawURL.isEmpty, !rawURL.hasPrefix("/") else { return entry.illustId }
            return nil
        }
        var repairedURLByID: [Int: String] = [:]
        if !brokenIDs.isEmpty {
            let brokenSet = Set(brokenIDs)
            if let historyRows = try? rt.historyStore.all() {
                for row in historyRows where brokenSet.contains(row.illustId) {
                    let pic = row.pictureUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !pic.isEmpty && !pic.hasPrefix("/") {
                        repairedURLByID[row.illustId] = pic
                        rt.mangaContinueReadingStore.updateCoverURL(pic, forIllustId: row.illustId, liveScope: scope)
                    }
                }
            }
            let stillMissing = brokenIDs.filter { repairedURLByID[$0] == nil && !repairedCoverIDsInSession.contains($0) }
            if !stillMissing.isEmpty {
                repairMissingContinueCoversInBackground(illustIDs: stillMissing, expectedScope: scope)
            }
        }

        let entryByID = Dictionary(uniqueKeysWithValues: metadataVerified.map { ($0.illustId, $0) })
        let candidates: [ArtworkCardItem] = metadataVerified.map { entry in
            let (p, u) = core.resolveLocalOrRemote(repairedURLByID[entry.illustId] ?? entry.coverURL)
            return ArtworkCardItem(
                id: entry.illustId, title: entry.title, authorName: entry.authorName, authorId: entry.authorId,
                imagePath: p, imageUrl: u, width: 800, height: 1120, pageCount: entry.pageCount,
                isBookmarked: false, isAI: entry.isAI, isUgoira: false, isMuted: false, isNsfw: entry.isNsfw,
                tags: entry.tags, maskMode: nil, totalBookmarks: nil, isManga: true,
                isR18G: entry.isR18G, isSpoiler: entry.isSpoiler
            )
        }
        let filteredCards = NativeFeedDiskCache.reapplyLiveContentFilter(to: candidates, allowAI: false)
        let fresh: [ContinueShelfRecord] = filteredCards.compactMap { card in
            guard let entry = entryByID[card.id] else { return nil }
            return ContinueShelfRecord(entry: entry, card: card)
        }
        let resolved: [ContinueShelfRecord]
        if preserveSessionOrder && hasLoadedContinueSession {
            let freshByID = Dictionary(uniqueKeysWithValues: fresh.map { ($0.entry.illustId, $0) })
            resolved = continueRecords.compactMap { freshByID[$0.entry.illustId] }
        } else {
            hasLoadedContinueSession = true
            resolved = fresh
        }
        if resolved != continueRecords {
            let hadShelf = rt.settings.mangaContinueReadingEnabled && !continueRecords.isEmpty
            continueRecords = resolved
            let hasShelf = rt.settings.mangaContinueReadingEnabled && !continueRecords.isEmpty
            guard isViewLoaded else { return }
            syncContinueShelfView(animateReorder: animateShelfReorder && hadShelf && hasShelf)
            if hadShelf != hasShelf {
                waterfall.invalidateLayout()
                collectionView.reloadData()
            }
        }
    }

    private func repairMissingContinueCoversInBackground(
        illustIDs: [Int],
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        for id in illustIDs { repairedCoverIDsInSession.insert(id) }
        coverRepairTask?.cancel()
        coverRepairTask = Task { [weak self] in
            let rt = PixAPRuntime.shared
            var anyRepaired = false
            for id in illustIDs.prefix(8) {
                guard !Task.isCancelled else { return }
                if let ill = try? await rt.api.getIllustDetail(id: id, preferCache: true, expectedScope: expectedScope) {
                    let remote = ill.cardPreviewURL(feedPreviewQuality: rt.settings.feedPreviewQuality)
                    if !remote.isEmpty && !remote.hasPrefix("/") {
                        rt.mangaContinueReadingStore.updateCoverURL(remote, forIllustId: id, liveScope: expectedScope)
                        anyRepaired = true
                    }
                }
            }
            guard anyRepaired, !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                self.reloadContinueReading(preserveSessionOrder: true, animateShelfReorder: false)
            }
        }
    }

    private func bindContinueShelfCallbacks() {
        continueShelfView.onSelectArtwork = { [weak self] art, _ in
            guard let self else { return }
            let savedPage = self.continueRecords.first(where: { $0.entry.illustId == art.id })?.entry.pageIndex ?? 0
            self.activeZoomOrigin = .continueReading
            self.activeZoomInitialArtworkID = art.id
            let pager = ArtworkPagerViewController(
                items: [art], initialIndex: 0,
                nsfwMode: self.config.effectiveNsfwMode, zoomSource: self,
                initialMangaPageIndex: savedPage
            )
            pager.modalPresentationStyle = .fullScreen
            let zoomOptions = pager.makeZoomOptions()
            pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
                guard let self, let pager else { return nil }
                return self.sourceImageView(forArtworkID: pager.currentArtworkID)
            }
            // Keep Continue Reading pager separate from `activePager` so waterfall updates never overwrite its items.
            self.activeContinuePager = pager
            self.present(pager, animated: true)
        }
    }

    private func syncContinueShelfView(animateReorder: Bool) {
        let lang = PixAPRuntime.shared.settings.language
        let shelfItems: [InfuseShelfMediaItem] = continueRecords.map { rec in
            let caption = rec.entry.seriesTitle?.isEmpty == false ? rec.entry.seriesTitle : rec.entry.title
            return .artwork(rec.card, progress: rec.entry.progress, caption: caption)
        }
        continueShelfView.updateHorizontalInset(waterfall.sectionInsets.left, trailing: waterfall.sectionInsets.right)
        continueShelfView.configure(
            header: InfuseShelfHeaderConfig(
                title: PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读")
            ),
            items: shelfItems,
            tileSize: PixAPLayoutTokens.continueReadingTileSize,
            adaptiveAspectWidth: true,
            nsfwMode: config.effectiveNsfwMode,
            showAIBadge: config.showAIBadge,
            pureImageMode: config.pureImageMode,
            hasMore: false,
            animateReorder: animateReorder
        )
    }

    private func scheduleDelayedContinueReadingReorder() {
        pendingContinueReorderTask?.cancel()
        pendingContinueReorderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled, let self, self.isViewLoaded, self.isViewCurrentlyVisible,
                  self.view.window != nil, !self.isCoveringModalPresented,
                  self.transitionCoordinator == nil else { return }
            self.hasPendingContinueReorder = false
            self.reloadContinueReading(preserveSessionOrder: false, animateShelfReorder: true)
        }
    }

    @objc private func handleContinueReadingChanged() {
        guard isViewLoaded else { return }
        hasPendingContinueReorder = true
        if isViewCurrentlyVisible && view.window != nil && !isCoveringModalPresented && transitionCoordinator == nil {
            scheduleDelayedContinueReadingReorder()
        }
    }

    @objc private func handleRefresh() {
        hasLoadedContinueSession = false
        reloadContinueReading(preserveSessionOrder: false)
        fetchFeed(reset: true)
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        collectionView.reloadData()
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        refreshSwitcherTitles()
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.requiresLayoutRefresh && !cat.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfall.defaultColumns = max(1, config.columns)
                reloadContinueReading()
                waterfall.invalidateLayout()
                collectionView.reloadData()
                return
            }
            guard cat.requiresFeedRefetch else { return }
        }
        tabCache.clear()
        reloadContinueReading()
        if view.window != nil {
            fetchFeed(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc private func handleBookmarkDidChange(_ note: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        if FeedBookmarkSyncTracker.patch(
            items: &artworks, id: event.illustId, isBookmarked: event.isBookmarked,
            collectionView: collectionView, section: Section.artworks.rawValue
        ) {
            activePager?.updateItems(artworks)
        }
    }

    private func switchMode(to newMode: FeedMode) {
        guard newMode != mode else {
            scrollToTop()
            return
        }
        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        if !artworks.isEmpty {
            tabCache.store(key: "\(mode.rawValue)", items: artworks, nextUrl: nextURL, sourceEpoch: epoch)
        }
        activeFetchTask?.cancel()
        activeFetchTask = nil
        aiFilterTasks.cancelAll()
        fetchGeneration += 1
        isLoading = false
        loadingIndicator.stopAnimating()
        refreshControl.endRefreshing()
        errorStateView.hide()

        mode = newMode
        floatingModeSwitcher?.setSelectedIndex(newMode.rawValue, animated: true)
        if let cached = tabCache.load(key: "\(newMode.rawValue)") {
            artworks = cached.items
            nextURL = cached.nextUrl
            waterfall.invalidateLayout()
            collectionView.reloadData()
            updateEmptyState()
            return
        }
        artworks = []
        nextURL = nil
        waterfall.invalidateLayout()
        collectionView.reloadData()
        fetchFeed(reset: true)
    }

    private func fetchFeed(reset: Bool) {
        if reset {
            activeFetchTask?.cancel()
            aiFilterTasks.cancelAll()
            fetchGeneration += 1
            autoBackfillCount = 0
            isLoading = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if artworks.isEmpty { loadingIndicator.startAnimating() }
        } else {
            guard !isLoading, let next = nextURL, !next.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let activeMode = mode
        let cursor = reset ? nil : nextURL
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let epoch = scope.epoch
        activeFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivIllustsResponse = activeMode == .recommended
                    ? try await api.getMangaRecommend(nextURL: cursor)
                    : try await api.getNewIllusts(contentType: "manga", nextURL: cursor)
                guard !Task.isCancelled else { return }
                let core = NativeCoreService.shared
                let filtered = await core.filterMuted(resp.illusts, allowAI: false)
                let mapped = filtered.map { core.cardItem(from: $0) }
                await MainActor.run {
                    guard self.fetchGeneration == gen,
                          self.mode == activeMode,
                          PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.nextURL = resp.nextUrl
                    let newlyAdded: [ArtworkCardItem]
                    if reset {
                        self.artworks = mapped
                        newlyAdded = mapped
                        self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                        self.waterfall.invalidateLayout()
                        self.collectionView.reloadData()
                    } else {
                        let oldCount = self.artworks.count
                        let existing = Set(self.artworks.map(\.id))
                        let fresh = mapped.filter { !existing.contains($0.id) }
                        newlyAdded = fresh
                        self.artworks.append(contentsOf: fresh)
                        self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                        if oldCount > 0,
                           !fresh.isEmpty,
                           self.collectionView.window != nil,
                           self.collectionView.numberOfSections == Section.allCases.count,
                           self.collectionView.numberOfItems(inSection: Section.artworks.rawValue) == oldCount {
                            let paths = (oldCount..<self.artworks.count).map { IndexPath(item: $0, section: Section.artworks.rawValue) }
                            self.waterfall.markNextUpdateAsPureTailAppend()
                            UIView.performWithoutAnimation {
                                self.collectionView.performBatchUpdates {
                                    self.collectionView.insertItems(at: paths)
                                }
                            }
                        } else if !fresh.isEmpty {
                            self.waterfall.invalidateLayout()
                            self.collectionView.reloadData()
                        }
                    }
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                    if !newlyAdded.isEmpty {
                        self.aiFilterTasks.track(
                            SmartWorkAIFilterRunner.schedule(artworks: newlyAdded) { [weak self] blockedIDs in
                                guard let self, self.fetchGeneration == gen, self.mode == activeMode else { return }
                                let removed = ViewportSafeCollectionRemoval.apply(
                                    blockedIDs: blockedIDs,
                                    idOf: \.id,
                                    section: Section.artworks.rawValue,
                                    currentItems: self.artworks,
                                    collectionView: self.collectionView,
                                    waterfallLayout: self.waterfall,
                                    commitItems: { self.artworks = $0 }
                                )
                                if !removed.isEmpty {
                                    self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                                    self.activePager?.updateItems(self.artworks)
                                    self.updateEmptyState()
                                }
                            }
                        )
                    }
                    // Auto-backfill up to 2 pages when content filtering leaves fewer items than a full viewport.
                    if let next = self.nextURL, !next.isEmpty, self.autoBackfillCount < 2 {
                        self.collectionView.layoutIfNeeded()
                        let contentH = self.collectionView.collectionViewLayout.collectionViewContentSize.height
                        let viewportH = max(self.collectionView.bounds.height, self.view.bounds.height)
                        let minItems = max(1, self.config.columns) * 3
                        if self.artworks.count < minItems || (viewportH > 0 && contentH < viewportH + 120) {
                            self.autoBackfillCount += 1
                            self.fetchFeed(reset: false)
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.fetchGeneration == gen, self.mode == activeMode else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    if self.artworks.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchFeed(reset: true)
                        }
                    }
                }
            }
        }
    }

    private func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("empty_meow", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !artworks.isEmpty || isLoading || !errorStateView.isHidden
    }

    private func toggleBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await PixAPRuntime.shared.auth.isLoggedIn() else {
                self.onRequestLogin?()
                return
            }
            guard let idx = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.artworks[idx]
            let nextState = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            self.artworks[idx] = old.withBookmarked(nextState)
            let ip = IndexPath(item: idx, section: Section.artworks.rawValue)
            (self.collectionView.cellForItem(at: ip) as? ArtworkGridCell)?.updateBookmarked(nextState, animated: true)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
            } else {
                FeedBookmarkSyncTracker.patch(
                    items: &self.artworks, id: id, isBookmarked: decision.targetState,
                    collectionView: self.collectionView, section: Section.artworks.rawValue
                )
            }
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { Section.allCases.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .header: return headerRows.count
        case .artworks: return artworks.count
        case .none: return 0
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch Section(rawValue: indexPath.section) {
        case .header:
            switch headerRows[indexPath.item] {
            case .continueReading:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ContinueShelfHostCell.reuseID, for: indexPath
                ) as! ContinueShelfHostCell
                cell.host(continueShelfView)
                syncContinueShelfView(animateReorder: false)
                return cell

            case .modeSwitcher:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeSubModeSwitcherCell.reuseID, for: indexPath
                ) as! HomeSubModeSwitcherCell
                cell.configureAsSpacer()
                return cell
            }

        case .artworks:
            let item = artworks[indexPath.item]
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath
            ) as! ArtworkGridCell
            cell.configure(
                with: item, config: config,
                onToggleBookmark: { [weak self] in self?.toggleBookmark(id: item.id) },
                onPrivateBookmark: { [weak self] in self?.toggleBookmark(id: item.id, forcePrivate: true, showPrivateTip: true) }
            )
            return cell

        case .none:
            return UICollectionViewCell()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard Section(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else { return }
        let selected = artworks[indexPath.item]
        activeZoomOrigin = .waterfall
        activeZoomInitialArtworkID = selected.id
        let pager = ArtworkPagerViewController(
            items: artworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let zoomOptions = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: zoomOptions) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !PixAPRuntime.shared.settings.longPressDirectDownload,
              Section(rawValue: indexPath.section) == .artworks,
              artworks.indices.contains(indexPath.item) else { return nil }
        let item = artworks[indexPath.item]
        let activeMode = mode
        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleBookmark(id: item.id, forcePrivate: isPrivate ? true : nil, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    guard let self else { return }
                    self.artworks.removeAll { $0.id == item.id }
                    self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                    self.waterfall.invalidateLayout()
                    self.collectionView.reloadData()
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    guard let self else { return }
                    self.artworks.removeAll { $0.authorId == item.authorId }
                    self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                    self.waterfall.invalidateLayout()
                    self.collectionView.reloadData()
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            }
        )
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if Section(rawValue: indexPath.section) == .artworks,
           indexPath.item >= max(0, artworks.count - 6) {
            fetchFeed(reset: false)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        floatingModeSwitcher?.handleScroll(
            topPinnedY: view.safeAreaInsets.top + 4,
            restingOffsetY: switcherRestingOffsetY(),
            scrollOffsetPastTop: scrollView.contentOffset.y + scrollView.adjustedContentInset.top,
            isUserScrolling: scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        )
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        switch Section(rawValue: indexPath.section) {
        case .header:
            switch headerRows[indexPath.item] {
            case .continueReading:
                return InfuseHorizontalShelfCollectionCell.preferredHeight(tileHeight: PixAPLayoutTokens.continueReadingTileSize.height, hasAvatar: false)
            case .modeSwitcher:
                return HomeSubModeSwitcherCell.preferredHeight
            }
        case .artworks:
            guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
            return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        case .none:
            return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .header: return 1
        case .artworks: return max(1, config.columns)
        case .none: return 1
        }
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        Section(rawValue: section) == .header
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        func findInWaterfall() -> UIView? {
            if let idx = artworks.firstIndex(where: { $0.id == id }),
               let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: Section.artworks.rawValue)) as? ArtworkGridCell {
                return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
            }
            return nil
        }
        func findInContinueShelf() -> UIView? {
            return PixAPZoomTransitionValidator.validSourceView(
                continueShelfView.sourceImageView(forArtworkID: id),
                in: win
            )
        }

        switch activeZoomOrigin {
        case .continueReading:
            return findInContinueShelf()
        case .waterfall:
            return findInWaterfall()
        }
    }

    func requestMoreArtworksForPager() {
        fetchFeed(reset: false)
    }
}

/// Lightweight host cell pinning the persistent `continueShelfView` so waterfall `reloadData()`
/// never resets the Continue Reading horizontal scroll offset or breaks `.zoom` return anchors.
private final class ContinueShelfHostCell: UICollectionViewCell {
    static let reuseID = "HomeMangaContinueShelfHostCell"
    private weak var hostedShelf: InfuseHorizontalShelfView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        clipsToBounds = false
        contentView.clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func host(_ shelf: InfuseHorizontalShelfView) {
        guard hostedShelf !== shelf || shelf.superview !== contentView else { return }
        hostedShelf = shelf
        shelf.removeFromSuperview()
        shelf.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(shelf)
        NSLayoutConstraint.activate([
            shelf.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PixAPLayoutTokens.shelfHostTopPadding),
            shelf.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shelf.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shelf.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -PixAPLayoutTokens.shelfHostBottomPadding),
        ])
    }
}

/// Transparent layout spacer cell reserving resting vertical room for `HomeFloatingModeSwitcherOverlay`.
final class HomeSubModeSwitcherCell: UICollectionViewCell {
    static let reuseID = "HomeSubModeSwitcherCell"
    static let preferredHeight: CGFloat = PixAPLayoutTokens.homeModeSwitcherSlotHeight

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configureAsSpacer() {}
}

/// Shared floating single-layer Liquid Glass switcher (`推荐 | 最新`) for all 3.0 Home tabs,
/// plus an optional ultra-compact translucent Holiday Atmosphere checkbox (`☑️ 圣诞？` / `Santa?`)
/// to its right whenever a festival is active (auto or forced in Settings).
// 用户决策：首页各分类「推荐 / 最新」切换器适度拉宽并降低液态玻璃高光；下滑内容触顶后自动隐藏，一旦回拉/上滑一下立即浮现；
// 命中节日时右侧展示极简带问号的半透明复选框（严禁挤压推荐/最新切换器）。
@MainActor
final class HomeFloatingModeSwitcherOverlay {
    private let container = PassthroughContainerView()
    private let segmentedControl = LiquidGlassSegmentedControl()
    private let holidayGlassContainer: UIVisualEffectView
    private let holidayButton = UIButton(type: .system)
    private let holidayCheckIcon = UIImageView()
    private let holidayTitleLabel = UILabel()
    private let topConstraint: NSLayoutConstraint
    private let centerXConstraint: NSLayoutConstraint
    private let leadingConstraint: NSLayoutConstraint
    private var settingsObserver: NSObjectProtocol?
    private var lastOffsetY: CGFloat = 0
    private var isHiddenByScroll = false
    var onChange: ((Int) -> Void)?

    init(hostView: UIView) {
        let glassEffect: UIVisualEffect
        if #available(iOS 26.0, *) {
            let g = UIGlassEffect(style: .regular)
            g.isInteractive = true
            glassEffect = g
        } else {
            glassEffect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        holidayGlassContainer = UIVisualEffectView(effect: glassEffect)

        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear
        hostView.addSubview(container)

        segmentedControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        segmentedControl.horizontalItemPadding = 24
        segmentedControl.apportionsSegmentWidthsByContent = false
        segmentedControl.subtleGlassStyle = true
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        // 用户决策：绝不能让节日复选框挤压「推荐 / 最新」切换器宽度，且切换器始终保持居中对齐。
        segmentedControl.setContentHuggingPriority(.required, for: .horizontal)
        segmentedControl.setContentCompressionResistancePriority(.required, for: .horizontal)
        container.addSubview(segmentedControl)

        holidayGlassContainer.translatesAutoresizingMaskIntoConstraints = false
        holidayGlassContainer.clipsToBounds = true
        holidayGlassContainer.layer.cornerRadius = PixAPLayoutTokens.segmentHeightPage * 0.5
        holidayGlassContainer.layer.cornerCurve = .continuous
        holidayGlassContainer.setContentHuggingPriority(.required, for: .horizontal)
        holidayGlassContainer.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        container.addSubview(holidayGlassContainer)

        holidayButton.translatesAutoresizingMaskIntoConstraints = false
        holidayButton.backgroundColor = .clear
        holidayButton.accessibilityIdentifier = "home-holiday-atmosphere-checkbox"
        holidayGlassContainer.contentView.addSubview(holidayButton)

        holidayCheckIcon.translatesAutoresizingMaskIntoConstraints = false
        holidayCheckIcon.contentMode = .scaleAspectFit
        holidayCheckIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .semibold)
        holidayCheckIcon.setContentHuggingPriority(.required, for: .horizontal)
        holidayCheckIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        holidayCheckIcon.isUserInteractionEnabled = false

        holidayTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        holidayTitleLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        holidayTitleLabel.numberOfLines = 1
        holidayTitleLabel.lineBreakMode = .byTruncatingTail
        holidayTitleLabel.textAlignment = .left
        holidayTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        holidayTitleLabel.isUserInteractionEnabled = false

        let innerStack = UIStackView(arrangedSubviews: [holidayCheckIcon, holidayTitleLabel])
        innerStack.axis = .horizontal
        innerStack.alignment = .center
        innerStack.spacing = 4
        innerStack.isUserInteractionEnabled = false
        innerStack.translatesAutoresizingMaskIntoConstraints = false
        holidayButton.addSubview(innerStack)

        topConstraint = container.topAnchor.constraint(equalTo: hostView.topAnchor, constant: 60)
        // Prefer exact center alignment for `segmentedControl`; yield gracefully leftward only if a long
        // English prompt pill (e.g. "New Year?") would otherwise clip on compact iPhone widths.
        centerXConstraint = segmentedControl.centerXAnchor.constraint(equalTo: container.centerXAnchor)
        centerXConstraint.priority = .defaultHigh
        leadingConstraint = segmentedControl.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14)
        leadingConstraint.isActive = false
        segmentedControl.addTarget(self, action: #selector(handleValueChanged), for: .valueChanged)
        holidayButton.addTarget(self, action: #selector(handleHolidayToggle), for: .touchUpInside)

        NSLayoutConstraint.activate([
            topConstraint,
            container.leadingAnchor.constraint(equalTo: hostView.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: hostView.trailingAnchor),
            container.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.homeModeSwitcherSlotHeight),
            centerXConstraint,
            segmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 10),
            segmentedControl.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            holidayGlassContainer.leadingAnchor.constraint(equalTo: segmentedControl.trailingAnchor, constant: 8),
            holidayGlassContainer.centerYAnchor.constraint(equalTo: segmentedControl.centerYAnchor),
            holidayGlassContainer.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -10),
            holidayGlassContainer.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            holidayGlassContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 112),
            holidayButton.topAnchor.constraint(equalTo: holidayGlassContainer.contentView.topAnchor),
            holidayButton.leadingAnchor.constraint(equalTo: holidayGlassContainer.contentView.leadingAnchor),
            holidayButton.trailingAnchor.constraint(equalTo: holidayGlassContainer.contentView.trailingAnchor),
            holidayButton.bottomAnchor.constraint(equalTo: holidayGlassContainer.contentView.bottomAnchor),
            innerStack.leadingAnchor.constraint(equalTo: holidayButton.leadingAnchor, constant: 9),
            innerStack.trailingAnchor.constraint(equalTo: holidayButton.trailingAnchor, constant: -9),
            innerStack.centerYAnchor.constraint(equalTo: holidayButton.centerYAnchor),
        ])

        refreshHolidayCheckbox()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshHolidayCheckbox()
            }
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    func configure(titles: [String], selectedIndex: Int) {
        segmentedControl.configure(titles: titles, selectedIndex: selectedIndex)
        refreshHolidayCheckbox()
    }

    func setSelectedIndex(_ index: Int, animated: Bool) {
        segmentedControl.setSelectedIndex(index, animated: animated)
    }

    func refreshHolidayCheckbox() {
        let settings = PixAPRuntime.shared.settings
        guard let window = settings.resolvedPromptHoliday() else {
            holidayGlassContainer.isHidden = true
            return
        }
        let checked = settings.isHolidayAtmosphereChecked()
        let prompt = window.festival.shortPromptTitle(language: settings.language)
        holidayGlassContainer.isHidden = false
        holidayTitleLabel.text = prompt
        holidayCheckIcon.image = UIImage(systemName: checked ? "checkmark.square.fill" : "square")
        let rgb = UInt32(truncatingIfNeeded: settings.effectiveSeedColorARGB)
        let accent = UIColor(
            red: CGFloat((rgb >> 16) & 255) / 255.0,
            green: CGFloat((rgb >> 8) & 255) / 255.0,
            blue: CGFloat(rgb & 255) / 255.0,
            alpha: 1.0
        )
        holidayCheckIcon.tintColor = checked ? accent : .secondaryLabel
        holidayTitleLabel.textColor = checked ? .label : .secondaryLabel
        holidayButton.alpha = checked ? 1.0 : 0.78
        holidayButton.accessibilityLabel = window.festival.displayTitle(language: settings.language)
        holidayButton.accessibilityValue = checked ? "1" : "0"
    }

    @objc private func handleHolidayToggle() {
        let settings = PixAPRuntime.shared.settings
        let next = !settings.isHolidayAtmosphereChecked()
        PixAPHaptics.selection()
        settings.setHolidayAtmosphereChecked(next)
        refreshHolidayCheckbox()
    }

    func syncLayout(topPinnedY: CGFloat, restingOffsetY: CGFloat, scrollOffsetPastTop: CGFloat, alignLeading: Bool, leadingInset: CGFloat) {
        container.superview?.bringSubviewToFront(container)
        leadingConstraint.constant = max(12, leadingInset)
        centerXConstraint.isActive = !alignLeading
        leadingConstraint.isActive = alignLeading
        let contentOriginY = topPinnedY - 4
        let naturalTop = contentOriginY + restingOffsetY - scrollOffsetPastTop
        topConstraint.constant = max(topPinnedY, naturalTop)
        lastOffsetY = scrollOffsetPastTop
        if scrollOffsetPastTop <= restingOffsetY + 6 {
            setHidden(false, animated: false)
        }
        refreshHolidayCheckbox()
    }

    func handleScroll(topPinnedY: CGFloat, restingOffsetY: CGFloat, scrollOffsetPastTop: CGFloat, isUserScrolling: Bool = true) {
        container.superview?.bringSubviewToFront(container)
        let contentOriginY = topPinnedY - 4
        let naturalTop = contentOriginY + restingOffsetY - scrollOffsetPastTop
        topConstraint.constant = max(topPinnedY, naturalTop)
        let delta = scrollOffsetPastTop - lastOffsetY
        lastOffsetY = scrollOffsetPastTop
        if scrollOffsetPastTop <= restingOffsetY + 6 {
            setHidden(false, animated: isUserScrolling)
        } else if isUserScrolling && delta > 6 {
            setHidden(true, animated: true)
        } else if delta < -4 {
            setHidden(false, animated: true)
        }
    }

    private func setHidden(_ hidden: Bool, animated: Bool) {
        guard isHiddenByScroll != hidden else { return }
        isHiddenByScroll = hidden
        let apply = {
            self.container.alpha = hidden ? 0 : 1
            self.container.transform = hidden ? CGAffineTransform(translationX: 0, y: -14) : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, options: [.allowUserInteraction, .beginFromCurrentState], animations: apply)
        } else {
            apply()
        }
    }

    @objc private func handleValueChanged() {
        onChange?(segmentedControl.selectedSegmentIndex)
    }
}
