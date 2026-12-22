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

    private static let baseSectionInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

    private let waterfall = WaterfallLayout()
    let collectionView: UICollectionView
    private var prefetcher: ArtworkFeedPrefetcher?
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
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
    private var activeZoomOrigin: ZoomOrigin = .waterfall
    private var activeZoomInitialArtworkID: Int?
    private weak var activeContinueZoomSourceView: UIView?
    private var nextURL: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isLoading = false
    private var fetchGeneration = 0
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var tabCache = FeedPageSessionCache()
    private var lastSyncedBoundsSize: CGSize = .zero
    private var pendingRefetch = false
    private weak var activePager: ArtworkPagerViewController?
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?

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

    deinit { NotificationCenter.default.removeObserver(self) }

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
        collectionView.register(InfuseHorizontalShelfCollectionCell.self, forCellWithReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID)
        collectionView.register(HomeSubModeSwitcherCell.self, forCellWithReuseIdentifier: HomeSubModeSwitcherCell.reuseID)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        loadingIndicator.hidesWhenStopped = true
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

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),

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
        reloadContinueReading()
        if pendingRefetch {
            pendingRefetch = false
            fetchFeed(reset: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        prefetcher?.cancelAll()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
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
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = collectionView.adjustedContentInset
        collectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        tabCache.clear()
        reloadContinueReading()
        fetchFeed(reset: true)
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : view.window?.bounds.size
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
        sec.left += max(systemLeft, additional.left)
        sec.right += systemRight
        if waterfall.sectionInsets != sec {
            waterfall.sectionInsets = sec
            waterfall.invalidateLayout()
        }
    }

    private func reloadContinueReading() {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let raw = PixAPRuntime.shared.mangaContinueReadingStore.recentEntries(for: scope, limit: 12)
        let core = NativeCoreService.shared
        // P0-02: Never render raw covers for legacy entries lacking authoritative content-filter metadata,
        // and re-evaluate live 4-dimension content-filter & mute rules before surfacing on the shelf.
        let metadataVerified = raw.filter(\.hasContentMetadata)
        let entryByID = Dictionary(uniqueKeysWithValues: metadataVerified.map { ($0.illustId, $0) })
        let candidates: [ArtworkCardItem] = metadataVerified.map { entry in
            let (p, u) = core.resolveLocalOrRemote(entry.coverURL)
            return ArtworkCardItem(
                id: entry.illustId,
                title: entry.title,
                authorName: entry.authorName,
                authorId: entry.authorId,
                imagePath: p,
                imageUrl: u,
                width: 800,
                height: 1120,
                pageCount: entry.pageCount,
                isBookmarked: false,
                isAI: entry.isAI,
                isUgoira: false,
                isMuted: false,
                isNsfw: entry.isNsfw,
                tags: entry.tags,
                maskMode: nil,
                totalBookmarks: nil,
                isManga: true,
                isR18G: entry.isR18G,
                isSpoiler: entry.isSpoiler
            )
        }
        let filteredCards = NativeFeedDiskCache.reapplyLiveContentFilter(to: candidates, allowAI: false)
        let fresh: [ContinueShelfRecord] = filteredCards.compactMap { card in
            guard let entry = entryByID[card.id] else { return nil }
            return ContinueShelfRecord(entry: entry, card: card)
        }
        if fresh != continueRecords {
            continueRecords = fresh
            if isViewLoaded {
                waterfall.invalidateLayout()
                collectionView.reloadData()
            }
        }
    }

    @objc private func handleContinueReadingChanged() {
        guard isViewLoaded else { return }
        reloadContinueReading()
    }

    @objc private func handleRefresh() {
        reloadContinueReading()
        fetchFeed(reset: true)
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        collectionView.reloadData()
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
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
        tabCache.store(key: "\(mode.rawValue)", items: artworks, nextUrl: nextURL, sourceEpoch: epoch)
        mode = newMode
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
            fetchGeneration += 1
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
        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivIllustsResponse = activeMode == .recommended
                    ? try await api.getMangaRecommend(nextURL: cursor)
                    : try await api.getNewIllusts(contentType: "manga", nextURL: cursor)
                let core = NativeCoreService.shared
                let filtered = await core.filterMuted(resp.illusts, allowAI: false)
                let mapped = filtered.map { core.cardItem(from: $0) }
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.nextURL = resp.nextUrl
                    if reset {
                        self.artworks = mapped
                    } else {
                        let existing = Set(self.artworks.map(\.id))
                        self.artworks.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                    }
                    self.tabCache.store(key: "\(activeMode.rawValue)", items: self.artworks, nextUrl: self.nextURL, sourceEpoch: epoch)
                    self.waterfall.invalidateLayout()
                    self.collectionView.reloadData()
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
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
        emptyLabel.text = mode == .recommended
            ? PixAPL10n.text("manga_empty_recommended", language: lang, fallback: "暂无推荐漫画")
            : PixAPL10n.text("manga_empty_newest", language: lang, fallback: "暂无最新漫画")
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
                    withReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID, for: indexPath
                ) as! InfuseHorizontalShelfCollectionCell
                let lang = PixAPRuntime.shared.settings.language
                let shelfItems: [InfuseShelfMediaItem] = continueRecords.map { rec in
                    let caption = rec.entry.seriesTitle?.isEmpty == false ? rec.entry.seriesTitle : rec.entry.title
                    return .artwork(rec.card, progress: rec.entry.progress, caption: caption)
                }
                cell.shelfView.updateHorizontalInset(max(12, waterfall.sectionInsets.left))
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读")
                    ),
                    items: shelfItems,
                    tileSize: CGSize(width: 152, height: 224),
                    adaptiveAspectWidth: true,
                    nsfwMode: config.effectiveNsfwMode,
                    showAIBadge: config.showAIBadge,
                    pureImageMode: config.pureImageMode,
                    hasMore: false
                )
                cell.shelfView.onSelectArtwork = { [weak self, weak cell] art, _ in
                    guard let self else { return }
                    let savedPage = self.continueRecords.first(where: { $0.entry.illustId == art.id })?.entry.pageIndex ?? 0
                    self.activeZoomOrigin = .continueReading
                    self.activeZoomInitialArtworkID = art.id
                    self.activeContinueZoomSourceView = cell?.shelfView.sourceImageView(forArtworkID: art.id)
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
                    self.activePager = pager
                    self.present(pager, animated: true)
                }
                return cell

            case .modeSwitcher:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeSubModeSwitcherCell.reuseID, for: indexPath
                ) as! HomeSubModeSwitcherCell
                let lang = PixAPRuntime.shared.settings.language
                let titles = [
                    PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                    PixAPL10n.text("manga_tab_newest", language: lang, fallback: "最新"),
                ]
                cell.configure(
                    titles: titles,
                    selectedIndex: mode.rawValue,
                    alignLeading: view.bounds.width >= 600,
                    leadingInset: waterfall.sectionInsets.left
                )
                cell.onChange = { [weak self] idx in
                    if let target = FeedMode(rawValue: idx) {
                        self?.switchMode(to: target)
                    }
                }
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
        activeContinueZoomSourceView = nil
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

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        switch Section(rawValue: indexPath.section) {
        case .header:
            switch headerRows[indexPath.item] {
            case .continueReading:
                return InfuseHorizontalShelfCollectionCell.preferredHeight(tileHeight: 224, hasAvatar: false)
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
        func findInWaterfall() -> UIView? {
            if let idx = artworks.firstIndex(where: { $0.id == id }),
               let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: Section.artworks.rawValue)) as? ArtworkGridCell {
                return cell.transitionImageView
            }
            return nil
        }
        func findInContinueShelf() -> UIView? {
            if id == activeZoomInitialArtworkID,
               let direct = activeContinueZoomSourceView,
               direct.window != nil {
                return direct
            }
            for cell in collectionView.visibleCells {
                if let shelfCell = cell as? InfuseHorizontalShelfCollectionCell,
                   let target = shelfCell.shelfView.sourceImageView(forArtworkID: id) {
                    return target
                }
            }
            return nil
        }

        switch activeZoomOrigin {
        case .continueReading:
            return findInContinueShelf() ?? findInWaterfall()
        case .waterfall:
            return findInWaterfall() ?? findInContinueShelf()
        }
    }

    func requestMoreArtworksForPager() {
        fetchFeed(reset: false)
    }
}

/// Compact single-layer Liquid Glass sub-mode switcher (`推荐 | 最新`) shared by 3.0 Home sub-tabs.
final class HomeSubModeSwitcherCell: UICollectionViewCell {
    static let reuseID = "HomeSubModeSwitcherCell"
    static let preferredHeight: CGFloat = 46

    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl。
    private let segmentedControl = LiquidGlassSegmentedControl()
    private var centerXConstraint: NSLayoutConstraint!
    private var leadingConstraint: NSLayoutConstraint!
    var onChange: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        // 用户决策：首页「推荐 / 最新」切换器适度拉宽并降低液态玻璃反光与高光，同时保持单层真液态玻璃。
        segmentedControl.preferredControlHeight = 36
        segmentedControl.horizontalItemPadding = 24
        segmentedControl.apportionsSegmentWidthsByContent = false
        segmentedControl.subtleGlassStyle = true
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.addTarget(self, action: #selector(handleValueChanged), for: .valueChanged)
        contentView.addSubview(segmentedControl)

        centerXConstraint = segmentedControl.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
        leadingConstraint = segmentedControl.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14)
        leadingConstraint.isActive = false

        NSLayoutConstraint.activate([
            centerXConstraint,
            segmentedControl.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(titles: [String], selectedIndex: Int, alignLeading: Bool, leadingInset: CGFloat) {
        segmentedControl.configure(titles: titles, selectedIndex: selectedIndex)
        leadingConstraint.constant = max(12, leadingInset)
        centerXConstraint.isActive = !alignLeading
        leadingConstraint.isActive = alignLeading
    }

    @objc private func handleValueChanged() {
        onChange?(segmentedControl.selectedSegmentIndex)
    }
}
