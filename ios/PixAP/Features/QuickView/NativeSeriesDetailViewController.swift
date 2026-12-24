import PixAPCore
import UIKit

// MARK: - Native Series Detail ViewController (launched from Watchlist)

final class NativeSeriesDetailViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private let seriesId: Int
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var watchlistAdded: Bool?
    private var watchlistMutationVersion: UInt64 = 0
    private var isLoading = false
    private var fetchGeneration = 0
    private var lastSyncedBoundsSize: CGSize = .zero
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private weak var activePager: ArtworkPagerViewController?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var bookmarkSync = FeedBookmarkSyncTracker()

    private let waterfall = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private let refresh = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()
    private var pendingCoreRefetch = false
    private var rawSeriesTitle: String = ""
    private var translatedSeriesTitle: String?
    private var lastTranslatedSeriesTitleSource: String = ""
    private var seriesTitleTranslationHandle: TranslationHandle?

    init(seriesId: Int, initialTitle: String, initialWatchlisted: Bool? = nil) {
        self.seriesId = seriesId
        self.rawSeriesTitle = initialTitle
        self.watchlistAdded = initialWatchlisted
        super.init(nibName: nil, bundle: nil)
        self.title = initialTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(seriesId:initialTitle:)")
    }

    deinit {
        seriesTitleTranslationHandle?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    var isScrolledToTopForZoomDismiss: Bool {
        !isViewLoaded || collectionView.contentOffset.y <= -collectionView.adjustedContentInset.top + 2
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        config = liveDisplayConfig()
        if navigationController == nil || navigationController?.viewControllers.first === self {
            navigationItem.leftBarButtonItem = UIBarButtonItem(
                barButtonSystemItem: .close,
                target: self,
                action: #selector(handleClose)
            )
        }
        navigationController?.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: navigationController?.preferredTransition == nil)
        updateWatchlistButton()

        waterfall.delegate = self
        applyLayoutMetrics()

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
        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refresh
        view.addSubview(collectionView)

        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(
            collectionView: collectionView
        ) { [weak self] indexPath in
            guard let self, self.artworks.indices.contains(indexPath.item) else { return nil }
            return self.artworks[indexPath.item]
        }
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))

        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)

        translateSeriesTitleIfNeeded()
        fetch(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: navigationController?.preferredTransition == nil)
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            updateWatchlistButton()
            fetch(reset: true)
        }
        translateSeriesTitleIfNeeded()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
        seriesTitleTranslationHandle?.cancel()
        seriesTitleTranslationHandle = nil
        if translatedSeriesTitle == nil {
            lastTranslatedSeriesTitleSource = ""
        }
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

    private func applyLayoutMetrics() {
        guard isViewLoaded else { return }
        let side: CGFloat = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        let spacing: CGFloat = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let leftInset = side + max(systemLeft, additional.left)
        let rightInset = side + systemRight
        let targetCols = max(1, config.columns)
        let targetInsets = UIEdgeInsets(top: 12, left: leftInset, bottom: 20, right: rightInset)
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
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfall.defaultColumns = max(1, config.columns)
                waterfall.invalidateLayout()
                collectionView.reloadData()
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        updateWatchlistButton()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetch(reset: true)
        } else {
            pendingCoreRefetch = true
        }
    }

    @objc private func handleTranslationStateChanged() {
        lastTranslatedSeriesTitleSource = ""
        if !TranslationService.shared.canTranslate {
            seriesTitleTranslationHandle?.cancel()
            seriesTitleTranslationHandle = nil
            translatedSeriesTitle = nil
            title = rawSeriesTitle
        } else {
            translateSeriesTitleIfNeeded()
        }
        collectionView.reloadData()
    }

    private func translateSeriesTitleIfNeeded() {
        let trimmed = rawSeriesTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !TranslationService.shared.isFeatureAvailable {
            title = trimmed
            return
        }
        if let tr = translatedSeriesTitle, !tr.isEmpty, lastTranslatedSeriesTitleSource == trimmed {
            title = tr
            return
        }
        guard TranslationService.shared.canTranslate, trimmed != lastTranslatedSeriesTitleSource else { return }
        lastTranslatedSeriesTitleSource = trimmed
        seriesTitleTranslationHandle?.cancel()
        seriesTitleTranslationHandle = TranslationService.shared.translate(
            text: trimmed,
            priority: .high,
            context: TranslationContext(artworkTitle: trimmed, knownTags: [], isR18: false)
        ) { [weak self] result in
            guard let self, self.rawSeriesTitle.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed else { return }
            if case .translated(let out, _) = result, !out.isEmpty {
                self.translatedSeriesTitle = out
                self.title = out
            }
        }
    }

    private func updateWatchlistButton() {
        guard let added = watchlistAdded else {
            navigationItem.rightBarButtonItem = nil
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: added
                ? PixAPL10n.text("watchlist_added", language: lang, fallback: "已追更")
                : PixAPL10n.text("watchlist_add", language: lang, fallback: "加入追更"),
            style: added ? .plain : .prominent,
            target: self,
            action: #selector(handleToggleWatchlist)
        )
    }

    @objc private func handleClose() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleRefresh() {
        fetch(reset: true)
    }

    @objc private func handleToggleWatchlist() {
        guard let previous = watchlistAdded else { return }
        PixAPHaptics.selection()
        let next = !previous
        watchlistMutationVersion &+= 1
        let opVer = watchlistMutationVersion
        watchlistAdded = next
        updateWatchlistButton()
        let sid = seriesId
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.toggleWatchlist(seriesId: sid, add: next)
            if !ok, self.watchlistMutationVersion == opVer {
                self.watchlistAdded = previous
                self.updateWatchlistButton()
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func fetch(reset: Bool) {
        if reset {
            artworkPrefetcher?.cancelAll()
            fetchGeneration += 1
            isLoading = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if artworks.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            guard !isLoading, let cursor = nextUrl, !cursor.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let sid = seriesId
        let cursor = reset ? nil : nextUrl
        let startWatchlistVer = watchlistMutationVersion
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.fetchSeriesIllusts(seriesId: sid, nextUrl: cursor)
            guard self.fetchGeneration == gen else { return }
            self.isLoading = false
            self.loadingIndicator.stopAnimating()
            self.refresh.endRefreshing()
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
            if !snapshot.title.isEmpty {
                if snapshot.title != self.rawSeriesTitle {
                    self.rawSeriesTitle = snapshot.title
                    self.translatedSeriesTitle = nil
                    self.lastTranslatedSeriesTitleSource = ""
                    self.title = snapshot.title
                }
                self.translateSeriesTitleIfNeeded()
            }
            if self.watchlistMutationVersion == startWatchlistVer {
                self.watchlistAdded = snapshot.watchlistAdded
                self.updateWatchlistButton()
            }
            self.config = self.liveDisplayConfig()
            self.nextUrl = snapshot.nextUrl
            if reset {
                self.artworks = snapshot.artworks
            } else {
                let seen = Set(self.artworks.map(\.id))
                self.artworks.append(contentsOf: snapshot.artworks.filter { !seen.contains($0.id) })
            }
            let lang = PixAPRuntime.shared.settings.language
            self.emptyLabel.text = PixAPL10n.text("empty_feed", language: lang, fallback: "暂无内容")
            self.emptyLabel.isHidden = !self.artworks.isEmpty
            self.waterfall.defaultColumns = max(1, self.config.columns)
            self.waterfall.invalidateLayout()
            self.collectionView.reloadData()
            self.activePager?.updateItems(self.artworks)
        }
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applySeriesArtworkBookmark(id: event.illustId, isBookmarked: event.isBookmarked, animated: false)
    }

    private func toggleBookmark(id: Int, isPrivate: Bool, showPrivateTip: Bool = false) {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return }
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let previousBookmarked = artworks[idx].isBookmarked
        let nextState = isPrivate ? true : !previousBookmarked
        let ticket = bookmarkSync.beginLocalRequest(id: id, baseline: previousBookmarked)
        applySeriesArtworkBookmark(id: id, isBookmarked: nextState, animated: true)
        PixAPHaptics.impact(.light)

        FeedBookmarkSyncTracker.commitMutation(id: id, previousBookmarked: previousBookmarked, isPrivate: isPrivate ? true : nil, showPrivateTip: showPrivateTip, requestScope: requestScope) { [weak self] actual in
            guard let self else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: actual)
            guard decision.shouldApply else { return }
            self.applySeriesArtworkBookmark(id: id, isBookmarked: decision.targetState, animated: false)
            if decision.showError {
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func applySeriesArtworkBookmark(id: Int, isBookmarked: Bool, animated: Bool = false) {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return }
        let updated = artworks[idx].withBookmarked(isBookmarked)
        artworks[idx] = updated
        if let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell {
            cell.updateBookmarked(isBookmarked, animated: animated)
        }
        activePager?.updateItems(artworks)
    }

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
                    self?.toggleBookmark(id: item.id, isPrivate: false)
                },
                onPrivateBookmark: { [weak self] in
                    self?.toggleBookmark(id: item.id, isPrivate: true, showPrivateTip: true)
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
            self?.applySeriesArtworkBookmark(id: id, isBookmarked: bookmarked, animated: false)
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
            onBookmark: { [weak self] isPrivate in
                self?.toggleBookmark(id: item.id, isPrivate: isPrivate, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    self?.artworks.removeAll { $0.id == item.id }
                    self?.waterfall.invalidateLayout()
                    self?.collectionView.reloadData()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    self?.artworks.removeAll { $0.authorId == item.authorId }
                    self?.waterfall.invalidateLayout()
                    self?.collectionView.reloadData()
                }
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

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window, collectionView.window === win else { return nil }
        guard let idx = artworks.firstIndex(where: { $0.id == id }),
              idx < collectionView.numberOfItems(inSection: 0) else { return nil }
        let path = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: path) as? ArtworkGridCell,
           let valid = PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win) {
            return valid
        }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return PixAPZoomTransitionValidator.validSourceView(
            (collectionView.cellForItem(at: path) as? ArtworkGridCell)?.transitionImageView,
            in: win
        )
    }

    func requestMoreArtworksForPager() {
        fetch(reset: false)
    }
}
