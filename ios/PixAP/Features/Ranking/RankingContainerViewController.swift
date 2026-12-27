import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Ranking root controller unifying `插画 | 漫画 | 小说` under a centered
/// `ProgressiveBlurTopTabBar`, independent per-media sub-mode lists with drag-to-reorder,
/// date picker, and full `.zoom` 一镜到底 for Illust/Manga plus native Novel ranking cards.
// 用户决策：3.0 榜单页顶部分类为「插画 / 漫画 / 小说」，子榜去除冗余前缀，支持按三类作品独立重选与拖动排序。
final class RankingContainerViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    @MainActor
    final class NovelRankModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var isLoading = false
        @Published var errorMessage: String?
        @Published var hasMore = false
        @Published var isWideLayout: Bool = false
        @Published var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var revision: Int = 0
        @Published var scrollToTopToken: Int = 0
        let viewportTracker = VerticalViewportVisibilityTracker()
    }

    private let topTabBar = ProgressiveBlurTopTabBar()
    private let trailingAccessoryStack = UIStackView()
    private let calendarButton = UIButton(type: .system)
    private let manageButton = UIButton(type: .system)

    private let subModeScrollView = UIScrollView()
    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl。
    private let subModeControl = LiquidGlassSegmentedControl()
    private var subModeScrollTopConstraint: NSLayoutConstraint?
    private var subModeScrollLeadingConstraint: NSLayoutConstraint?
    private var subModeScrollTrailingConstraint: NSLayoutConstraint?

    private let waterfallLayout = WaterfallLayout()
    private lazy var artworkCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private let artworkRefreshControl = UIRefreshControl()
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?

    private let novelRankModel = NovelRankModel()
    private var novelHostController: UIHostingController<RankingNovelListHostView>?

    private let loadingIndicator = TopDropLoadingIndicatorView()
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var selectedMedia: RankingMediaType = .illust
    private var activeModeKeysByMedia: [RankingMediaType: [String]] = [:]
    private var selectedModeIndexByMedia: [RankingMediaType: Int] = [.illust: 0, .manga: 0, .novel: 0]
    private var selectedDate: Date?

    private var artworks: [ArtworkCardItem] = []
    private var artworkNextURL: String?
    private var novelNextURL: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isFetching = false
    private var autoBackfillCount = 0
    private var fetchGeneration = 0
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()
    private var fetchTask: Task<Void, Never>?
    private var artworkCache = FeedPageSessionCache()
    private var novelCache: [String: ([PixivNovel], String?)] = [:]
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var lastSyncedBoundsSize: CGSize = .zero
    private var pendingRefetch = false
    private weak var activePager: ArtworkPagerViewController?
    private var subModeHiddenByScroll = false
    private var lastSubModeScrollY: CGFloat = 0

    var onRequestLogin: (() -> Void)?
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            if isViewLoaded { applyInsets() }
        }
    }

    init() { super.init(nibName: nil, bundle: nil) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        fetchTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        view.accessibilityIdentifier = "ranking-feed"
        additionalSafeAreaInsets.left = railInset
        config = liveDisplayConfig()

        buildArtworkCollectionView()
        buildNovelHostView()
        buildStatusViews()
        buildHeaders()

        syncAllMediaModeCatalogs()
        refreshTopBarAndSubModes()
        updateVisibleMediaCanvas()
        applyInsets()

        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            canStep: { [weak self] delta in
                guard let self else { return false }
                return RankingMediaType(rawValue: self.selectedMedia.rawValue + delta) != nil
            },
            onStep: { [weak self] delta in
                guard let self, let next = RankingMediaType(rawValue: self.selectedMedia.rawValue + delta) else { return }
                self.topTabBar.setSelectedIndex(next.rawValue, animated: true)
                self.switchMedia(to: next)
            },
            contentViewProvider: { [weak self] in
                guard let self else { return nil }
                return self.selectedMedia == .novel ? self.novelHostController?.view : self.artworkCollectionView
            },
            companionViewsProvider: { [weak self] in
                guard let self, !self.subModeScrollView.isHidden else { return [] }
                return [self.subModeScrollView]
            },
            snapshotClipMinYProvider: { [weak self] in
                guard let self else { return 0 }
                return self.view.safeAreaInsets.top + ProgressiveBlurTopTabBar.barContentHeight
            },
            onLiveDragChanged: { [weak self] _, progress in
                self?.topTabBar.setInteractiveSwipeProgress(progress)
            },
            onLiveDragEnded: { [weak self] committedDelta in
                guard let self else { return }
                if let delta = committedDelta, let next = RankingMediaType(rawValue: self.selectedMedia.rawValue + delta) {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: next.rawValue, animated: true)
                } else {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: nil, animated: true)
                }
            }
        )

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))
        nc.addObserver(self, selector: #selector(handleNovelBookmarkDidChange(_:)), name: .pixapNovelBookmarkDidChange, object: nil)

        fetchRanking(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if pendingRefetch {
            pendingRefetch = false
            syncAllMediaModeCatalogs()
            refreshTopBarAndSubModes()
            fetchRanking(reset: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
        updateSubModeScrollAlignment()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let size = view.bounds.size
        if size.width > 1, size.height > 1, size != lastSyncedBoundsSize {
            lastSyncedBoundsSize = size
            let live = liveDisplayConfig()
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                waterfallLayout.invalidateLayout()
            }
        }
        applyInsets()
        updateSubModeScrollAlignment()
    }

    // MARK: - Shell Forwarding API

    func scrollToTop() {
        guard isViewLoaded else { return }
        if selectedMedia == .novel {
            novelRankModel.scrollToTopToken &+= 1
        } else {
            let insets = artworkCollectionView.adjustedContentInset
            artworkCollectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
        }
    }

    func selectDemoMedia(_ index: Int) {
        guard let media = RankingMediaType(rawValue: index) else { return }
        topTabBar.setSelectedIndex(media.rawValue, animated: false); switchMedia(to: media)
    }

    func selectDemoModeKey(_ modeKey: String) {
        let modes = currentActiveModes(); guard let idx = modes.firstIndex(of: modeKey) else { return }
        selectedModeIndexByMedia[selectedMedia] = idx; refreshTopBarAndSubModes(); subModeScrollView.layoutIfNeeded()
        let maxX = max(0, subModeScrollView.contentSize.width - subModeScrollView.bounds.width + subModeScrollView.contentInset.right)
        if maxX > 0 && modes.count > 1 { subModeScrollView.setContentOffset(CGPoint(x: maxX * CGFloat(idx) / CGFloat(modes.count - 1), y: 0), animated: false) }
        fetchRanking(reset: true)
    }

    func fetchRanking(reset: Bool) {
        let modes = currentActiveModes()
        guard !modes.isEmpty else {
            isFetching = false
            loadingIndicator.stopAnimating()
            artworkRefreshControl.endRefreshing()
            artworks = []
            novelRankModel.novels = []
            artworkCollectionView.reloadData()
            updateEmptyState()
            return
        }
        let idx = min(max(0, selectedModeIndexByMedia[selectedMedia] ?? 0), modes.count - 1)
        let modeKey = modes[idx]
        let dateStr = formattedDate(selectedDate)
        let cacheKey = "\(selectedMedia.rawValue)|\(modeKey)|\(dateStr ?? "latest")"

        if reset {
            fetchTask?.cancel()
            aiFilterTasks.cancelAll()
            fetchGeneration += 1
            autoBackfillCount = 0
            isFetching = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if selectedMedia == .novel {
                novelRankModel.isLoading = true
                novelRankModel.errorMessage = nil
            } else if artworks.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            let cursor = selectedMedia == .novel ? novelNextURL : artworkNextURL
            guard !isFetching, let cursor, !cursor.isEmpty else { return }
            isFetching = true
            if selectedMedia == .novel { novelRankModel.isLoading = true }
        }

        let gen = fetchGeneration
        let media = selectedMedia
        let cursor = reset ? nil : (media == .novel ? novelNextURL : artworkNextURL)

        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        fetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                if media == .novel {
                    let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: modeKey, date: dateStr, nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    let visible = NovelContentFilter.filterDiscoveryNovels(resp.novels, allowAI: modeKey.contains("ai"))
                    await MainActor.run {
                        guard self.fetchGeneration == gen, self.activeSelectionCacheKey() == cacheKey else { return }
                        self.isFetching = false
                        self.novelRankModel.isLoading = false
                        self.novelNextURL = resp.nextUrl
                        self.novelRankModel.hasMore = resp.nextUrl?.isEmpty == false
                        let newlyAdded: [PixivNovel]
                        if reset {
                            self.novelRankModel.viewportTracker.reset()
                            self.novelRankModel.novels = visible
                            newlyAdded = visible
                        } else {
                            let existing = Set(self.novelRankModel.novels.map(\.id))
                            let fresh = visible.filter { !existing.contains($0.id) }
                            newlyAdded = fresh
                            self.novelRankModel.novels.append(contentsOf: fresh)
                        }
                        self.novelCache[cacheKey] = (self.novelRankModel.novels, self.novelNextURL)
                        self.updateEmptyState()
                        if !newlyAdded.isEmpty {
                            self.aiFilterTasks.track(
                                SmartWorkAIFilterRunner.schedule(novels: newlyAdded) { [weak self] blockedIDs in
                                    guard let self, self.fetchGeneration == gen, self.activeSelectionCacheKey() == cacheKey else { return }
                                    let plan = self.novelRankModel.viewportTracker.planRemoval(
                                        blockedIDs: blockedIDs,
                                        orderedIDs: self.novelRankModel.novels.map(\.id)
                                    )
                                    let removable = plan.allRemovable
                                    guard !removable.isEmpty else { return }
                                    if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            self.novelRankModel.novels.removeAll { removable.contains($0.id) }
                                        }
                                    } else {
                                        var tx = Transaction()
                                        tx.disablesAnimations = true
                                        withTransaction(tx) {
                                            self.novelRankModel.novels.removeAll { removable.contains($0.id) }
                                        }
                                    }
                                    self.novelCache[cacheKey] = (self.novelRankModel.novels, self.novelNextURL)
                                    self.updateEmptyState()
                                }
                            )
                        }
                    }
                } else {
                    let snap = try await NativeCoreService.shared.fetchRankingFeed(mode: modeKey, date: dateStr, nextURL: cursor)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.fetchGeneration == gen, self.activeSelectionCacheKey() == cacheKey else { return }
                        self.isFetching = false
                        self.loadingIndicator.stopAnimating()
                        self.artworkRefreshControl.endRefreshing()
                        self.artworkNextURL = snap.nextUrl
                        let newlyAdded: [ArtworkCardItem]
                        if reset {
                            self.artworks = snap.artworks
                            newlyAdded = snap.artworks
                            self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                            self.waterfallLayout.invalidateLayout()
                            self.artworkCollectionView.reloadData()
                        } else {
                            let oldCount = self.artworks.count
                            let existing = Set(self.artworks.map(\.id))
                            let fresh = snap.artworks.filter { !existing.contains($0.id) }
                            newlyAdded = fresh
                            self.artworks.append(contentsOf: fresh)
                            self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                            if oldCount > 0,
                               !fresh.isEmpty,
                               self.artworkCollectionView.window != nil,
                               self.artworkCollectionView.numberOfSections == 1,
                               self.artworkCollectionView.numberOfItems(inSection: 0) == oldCount {
                                let paths = (oldCount..<self.artworks.count).map { IndexPath(item: $0, section: 0) }
                                self.waterfallLayout.markNextUpdateAsPureTailAppend()
                                UIView.performWithoutAnimation {
                                    self.artworkCollectionView.performBatchUpdates {
                                        self.artworkCollectionView.insertItems(at: paths)
                                    }
                                }
                            } else if !fresh.isEmpty {
                                self.waterfallLayout.invalidateLayout()
                                self.artworkCollectionView.reloadData()
                            }
                        }
                        self.activePager?.updateItems(self.artworks)
                        self.updateEmptyState()
                        if !newlyAdded.isEmpty {
                            self.aiFilterTasks.track(
                                SmartWorkAIFilterRunner.schedule(artworks: newlyAdded) { [weak self] blockedIDs in
                                    guard let self, self.fetchGeneration == gen, self.activeSelectionCacheKey() == cacheKey else { return }
                                    let removed = ViewportSafeCollectionRemoval.apply(
                                        blockedIDs: blockedIDs,
                                        idOf: \.id,
                                        section: 0,
                                        currentItems: self.artworks,
                                        collectionView: self.artworkCollectionView,
                                        waterfallLayout: self.waterfallLayout,
                                        commitItems: { self.artworks = $0 }
                                    )
                                    if !removed.isEmpty {
                                        self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                                        self.activePager?.updateItems(self.artworks)
                                        self.updateEmptyState()
                                    }
                                }
                            )
                        }
                        // Auto-backfill up to 2 pages when content filtering leaves fewer items than a full viewport.
                        if let next = self.artworkNextURL, !next.isEmpty, self.autoBackfillCount < 2 {
                            self.artworkCollectionView.layoutIfNeeded()
                            let contentH = self.artworkCollectionView.collectionViewLayout.collectionViewContentSize.height
                            let viewportH = max(self.artworkCollectionView.bounds.height, self.view.bounds.height)
                            let minItems = max(1, self.config.columns) * 3
                            if self.artworks.count < minItems || (viewportH > 0 && contentH < viewportH + 120) {
                                self.autoBackfillCount += 1
                                self.fetchRanking(reset: false)
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.fetchGeneration == gen, self.activeSelectionCacheKey() == cacheKey else { return }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.artworkRefreshControl.endRefreshing()
                    self.novelRankModel.isLoading = false
                    if media == .novel {
                        if self.novelRankModel.novels.isEmpty {
                            self.novelRankModel.errorMessage = error.localizedDescription
                        }
                    } else if self.artworks.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchRanking(reset: true)
                        }
                    }
                }
            }
        }
    }

    @objc func presentDatePicker() {
        let lang = PixAPRuntime.shared.settings.language
        let sheet = UIHostingController(rootView: RankingDatePickerSheetView(
            selectedDate: selectedDate ?? Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date(),
            hasActiveDate: selectedDate != nil,
            language: lang,
            onApply: { [weak self] picked in
                self?.selectedDate = picked
                self?.refreshDateBadge()
                self?.fetchRanking(reset: true)
            },
            onReset: { [weak self] in
                self?.selectedDate = nil
                self?.refreshDateBadge()
                self?.fetchRanking(reset: true)
            },
            onDismiss: { [weak self] in
                self?.dismiss(animated: true)
            }
        ))
        sheet.modalPresentationStyle = .pageSheet
        if let detents = sheet.sheetPresentationController {
            detents.detents = [.medium()]
            detents.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
    }

    // MARK: - Setup

    private func buildArtworkCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        artworkCollectionView.backgroundColor = .clear
        artworkCollectionView.alwaysBounceVertical = true
        artworkCollectionView.contentInsetAdjustmentBehavior = .never
        artworkCollectionView.dataSource = self
        artworkCollectionView.delegate = self
        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, self.artworks.indices.contains(ip.item) else { return nil }
                return self.artworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = pf
        artworkCollectionView.prefetchDataSource = pf
        artworkCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        artworkCollectionView.translatesAutoresizingMaskIntoConstraints = false
        artworkRefreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        artworkCollectionView.refreshControl = artworkRefreshControl
        view.addSubview(artworkCollectionView)

        directDownloadHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: artworkCollectionView) { [weak self] ip in
            guard let self, self.artworks.indices.contains(ip.item) else { return nil }
            return self.artworks[ip.item]
        }

        NSLayoutConstraint.activate([
            artworkCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artworkCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artworkCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artworkCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildNovelHostView() {
        let root = RankingNovelListHostView(
            model: novelRankModel,
            onTapNovel: { [weak self] novel in
                guard let self else { return }
                PixAPNovelZoomPresenter.present(
                    novelId: novel.id,
                    preloadedNovel: novel,
                    allowAI: true,
                    from: self,
                    sourceGroup: "ranking_novel"
                )
            },
            onTapAuthor: { [weak self] novel in
                guard let self, novel.user.id > 0 else { return }
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(novel.user.profileImageUrls.medium)
                let profile = UserProfileViewController(
                    userId: novel.user.id, initialName: novel.user.name,
                    initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: novel.user.isFollowed,
                    entrySourceMode: .novel
                )
                PixAPProfileZoomPresenter.present(profile, userId: novel.user.id, from: self)
            },
            onTapSeries: { [weak self] seriesId in
                guard let self, seriesId > 0 else { return }
                PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: seriesId, allowAI: true, from: self)
            },
            onToggleBookmark: { [weak self] novel, isPrivate in
                self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate)
            },
            onRetry: { [weak self] in self?.fetchRanking(reset: true) },
            onLoadMore: { [weak self] in self?.fetchRanking(reset: false) },
            onScrollOffsetChanged: { [weak self] offsetPastTop in
                self?.handleSubModeAutoHideScroll(offsetPastTop: offsetPastTop)
            }
        )
        let hc = UIHostingController(rootView: root)
        hc.view.backgroundColor = .clear
        hc.view.translatesAutoresizingMaskIntoConstraints = false
        hc.view.isHidden = true
        addChild(hc)
        view.addSubview(hc.view)
        hc.didMove(toParent: self)
        novelHostController = hc

        NSLayoutConstraint.activate([
            hc.view.topAnchor.constraint(equalTo: view.topAnchor),
            hc.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hc.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hc.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildStatusViews() {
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
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 108),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 92),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func buildHeaders() {
        let lang = PixAPRuntime.shared.settings.language
        func makePlainIconConfig(symbol: String) -> UIButton.Configuration {
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium))
            cfg.baseForegroundColor = .label
            cfg.contentInsets = .zero
            return cfg
        }
        calendarButton.configuration = makePlainIconConfig(symbol: "calendar")
        calendarButton.accessibilityLabel = PixAPL10n.text("date", language: lang, fallback: "日期")
        calendarButton.translatesAutoresizingMaskIntoConstraints = false
        calendarButton.addTarget(self, action: #selector(presentDatePicker), for: .touchUpInside)

        manageButton.configuration = makePlainIconConfig(symbol: "slider.horizontal.3")
        manageButton.accessibilityLabel = PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序")
        manageButton.translatesAutoresizingMaskIntoConstraints = false
        manageButton.addTarget(self, action: #selector(presentManageModes), for: .touchUpInside)

        NSLayoutConstraint.activate([
            calendarButton.widthAnchor.constraint(equalToConstant: 32),
            calendarButton.heightAnchor.constraint(equalToConstant: 32),
            manageButton.widthAnchor.constraint(equalToConstant: 32),
            manageButton.heightAnchor.constraint(equalToConstant: 32),
        ])

        trailingAccessoryStack.axis = .horizontal
        trailingAccessoryStack.spacing = 2
        trailingAccessoryStack.alignment = .center
        trailingAccessoryStack.addArrangedSubview(calendarButton)
        trailingAccessoryStack.addArrangedSubview(manageButton)

        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.setTrailingAccessory(trailingAccessoryStack)
        topTabBar.onSelectTab = { [weak self] index in
            guard let self, let next = RankingMediaType(rawValue: index) else { return }
            self.subTabSwipeCoordinator?.cancelActiveTransition()
            self.switchMedia(to: next)
        }
        topTabBar.onReselectCurrentTab = { [weak self] _ in
            self?.scrollToTop()
        }
        view.addSubview(topTabBar)

        subModeScrollView.translatesAutoresizingMaskIntoConstraints = false
        subModeScrollView.showsHorizontalScrollIndicator = false
        subModeScrollView.showsVerticalScrollIndicator = false
        subModeScrollView.alwaysBounceHorizontal = true
        subModeScrollView.backgroundColor = .clear
        subModeScrollView.clipsToBounds = false
        view.addSubview(subModeScrollView)

        subModeControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        subModeControl.horizontalItemPadding = 12
        subModeControl.apportionsSegmentWidthsByContent = true
        subModeControl.translatesAutoresizingMaskIntoConstraints = false
        subModeControl.addTarget(self, action: #selector(handleSubModeChanged), for: .valueChanged)
        subModeScrollView.addSubview(subModeControl)

        let subTop = subModeScrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 48)
        subModeScrollTopConstraint = subTop
        let subLead = subModeScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12)
        subModeScrollLeadingConstraint = subLead
        let subTrail = subModeScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12)
        subModeScrollTrailingConstraint = subTrail

        NSLayoutConstraint.activate([
            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            subTop,
            subLead,
            subTrail,
            subModeScrollView.heightAnchor.constraint(equalToConstant: 42),

            subModeControl.leadingAnchor.constraint(equalTo: subModeScrollView.contentLayoutGuide.leadingAnchor),
            subModeControl.trailingAnchor.constraint(equalTo: subModeScrollView.contentLayoutGuide.trailingAnchor),
            subModeControl.centerYAnchor.constraint(equalTo: subModeScrollView.frameLayoutGuide.centerYAnchor),
            subModeControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            subModeScrollView.contentLayoutGuide.heightAnchor.constraint(equalTo: subModeScrollView.frameLayoutGuide.heightAnchor),
        ])

        topTabBar.attach(to: artworkCollectionView)
    }

    // MARK: - Mode Catalog & Switching

    private func syncAllMediaModeCatalogs() {
        let settings = PixAPRuntime.shared.settings
        let isDemo = PixAPRuntime.shared.isDemoMode
        for media in RankingMediaType.allCases {
            let allowed = media.allAvailableModeKeys(settings: settings, isDemoMode: isDemo)
            let saved = media.persistedActiveKeys(settings: settings)
            let active = saved.filter { allowed.contains($0) }
            activeModeKeysByMedia[media] = active
            let cur = selectedModeIndexByMedia[media] ?? 0
            selectedModeIndexByMedia[media] = active.isEmpty ? 0 : min(max(0, cur), active.count - 1)
        }
    }

    private func currentActiveModes() -> [String] {
        activeModeKeysByMedia[selectedMedia] ?? []
    }

    private func refreshTopBarAndSubModes() {
        let lang = PixAPRuntime.shared.settings.language
        let isDemo = PixAPRuntime.shared.isDemoMode
        topTabBar.configure(
            titles: RankingMediaType.allCases.map { $0.topTabTitle(language: lang) },
            selectedIndex: selectedMedia.rawValue,
            language: lang
        )
        let keys = currentActiveModes()
        let titles = keys.map { selectedMedia.cleanModeTitle(for: $0, language: lang, isDemoMode: isDemo) }
        let idx = min(max(0, selectedModeIndexByMedia[selectedMedia] ?? 0), max(0, titles.count - 1))
        subModeScrollView.isHidden = titles.isEmpty
        subModeControl.configure(titles: titles, selectedIndex: idx)
        subModeScrollView.layoutIfNeeded()
        updateSubModeScrollAlignment()
        refreshDateBadge()
    }

    // 用户决策：榜单子榜筛选器在 iPhone 上未超出屏幕宽度时居中展示，超出屏幕宽度时靠左横向滚动；iPad 保持靠左不变。
    private func updateSubModeScrollAlignment() {
        guard isViewLoaded, !subModeScrollView.isHidden else { return }
        let isPad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let visibleW = subModeScrollView.bounds.width
        let controlW = subModeControl.intrinsicContentSize.width
        if !isPad, visibleW > 1, controlW > 1, controlW < visibleW {
            let pad = floor((visibleW - controlW) * 0.5)
            let targetInset = UIEdgeInsets(top: 0, left: pad, bottom: 0, right: pad)
            if subModeScrollView.contentInset != targetInset {
                subModeScrollView.contentInset = targetInset
                subModeScrollView.setContentOffset(CGPoint(x: -pad, y: 0), animated: false)
            }
        } else if subModeScrollView.contentInset != .zero {
            subModeScrollView.contentInset = .zero
            subModeScrollView.setContentOffset(.zero, animated: false)
        }
    }

    private func refreshDateBadge() {
        let tint: UIColor = selectedDate != nil ? (view.tintColor ?? AppleThemeTokens.pixivBlue) : .label
        var cfg = calendarButton.configuration
        cfg?.baseForegroundColor = tint
        calendarButton.configuration = cfg
    }

    private func updateVisibleMediaCanvas() {
        let isNovel = selectedMedia == .novel
        artworkCollectionView.isHidden = isNovel
        novelHostController?.view.isHidden = !isNovel
        if isNovel {
            topTabBar.attach(to: nil)
        } else {
            topTabBar.attach(to: artworkCollectionView)
        }
    }

    private func switchMedia(to media: RankingMediaType) {
        guard media != selectedMedia else {
            scrollToTop()
            return
        }
        artworkPrefetcher?.cancelAll()
        selectedMedia = media
        setSubModeBarHidden(false, animated: false)
        lastSubModeScrollY = 0
        refreshTopBarAndSubModes()
        updateVisibleMediaCanvas()
        applyInsets()
        restoreOrFetchCurrentSelection()
    }

    private func activeSelectionCacheKey() -> String? {
        let modes = currentActiveModes()
        guard !modes.isEmpty else { return nil }
        let idx = min(max(0, selectedModeIndexByMedia[selectedMedia] ?? 0), modes.count - 1)
        return "\(selectedMedia.rawValue)|\(modes[idx])|\(formattedDate(selectedDate) ?? "latest")"
    }

    private func restoreOrFetchCurrentSelection() {
        fetchTask?.cancel(); fetchTask = nil; aiFilterTasks.cancelAll(); fetchGeneration += 1; isFetching = false
        loadingIndicator.stopAnimating(); artworkRefreshControl.endRefreshing(); novelRankModel.isLoading = false; errorStateView.hide()
        novelRankModel.viewportTracker.reset()

        let modes = currentActiveModes()
        guard !modes.isEmpty else {
            artworks = []; artworkNextURL = nil; novelRankModel.novels = []; novelNextURL = nil; novelRankModel.hasMore = false
            artworkCollectionView.reloadData(); updateEmptyState(); return
        }
        let idx = min(max(0, selectedModeIndexByMedia[selectedMedia] ?? 0), modes.count - 1)
        let key = "\(selectedMedia.rawValue)|\(modes[idx])|\(formattedDate(selectedDate) ?? "latest")"
        let gen = fetchGeneration
        if selectedMedia == .novel {
            if let cached = novelCache[key], !cached.0.isEmpty {
                novelRankModel.novels = cached.0
                novelNextURL = cached.1
                novelRankModel.hasMore = cached.1?.isEmpty == false
                novelRankModel.errorMessage = nil
                updateEmptyState()
                aiFilterTasks.track(
                    SmartWorkAIFilterRunner.schedule(novels: cached.0) { [weak self] blockedIDs in
                        guard let self, self.fetchGeneration == gen, self.activeSelectionCacheKey() == key else { return }
                        let plan = self.novelRankModel.viewportTracker.planRemoval(
                            blockedIDs: blockedIDs,
                            orderedIDs: self.novelRankModel.novels.map(\.id)
                        )
                        let removable = plan.allRemovable
                        guard !removable.isEmpty else { return }
                        if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                self.novelRankModel.novels.removeAll { removable.contains($0.id) }
                            }
                        } else {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                self.novelRankModel.novels.removeAll { removable.contains($0.id) }
                            }
                        }
                        self.novelCache[key] = (self.novelRankModel.novels, self.novelNextURL)
                        self.updateEmptyState()
                    }
                )
                return
            }
            novelRankModel.novels = []
            fetchRanking(reset: true)
        } else {
            if let cached = artworkCache.load(key: key), !cached.items.isEmpty {
                let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
                artworks = cached.items
                artworkNextURL = cached.nextUrl
                waterfallLayout.invalidateLayout()
                artworkCollectionView.reloadData()
                updateEmptyState()
                aiFilterTasks.track(
                    SmartWorkAIFilterRunner.schedule(artworks: cached.items) { [weak self] blockedIDs in
                        guard let self, self.fetchGeneration == gen, self.activeSelectionCacheKey() == key else { return }
                        let removed = ViewportSafeCollectionRemoval.apply(
                            blockedIDs: blockedIDs,
                            idOf: \.id,
                            section: 0,
                            currentItems: self.artworks,
                            collectionView: self.artworkCollectionView,
                            waterfallLayout: self.waterfallLayout,
                            commitItems: { self.artworks = $0 }
                        )
                        if !removed.isEmpty {
                            self.artworkCache.store(key: key, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                            self.activePager?.updateItems(self.artworks)
                            self.updateEmptyState()
                        }
                    }
                )
                return
            }
            artworks = []
            artworkCollectionView.reloadData()
            fetchRanking(reset: true)
        }
    }

    private func applyInsets() {
        guard isViewLoaded, transitionCoordinator == nil, presentedViewController == nil else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        topTabBar.updateTopSafeAreaInset(safe.top)
        let topBarBottom = safe.top + ProgressiveBlurTopTabBar.barContentHeight
        subModeScrollTopConstraint?.constant = topBarBottom + 4
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let effectiveLeft = max(systemLeft, additional.left)
        let pad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: pad)
        subModeScrollLeadingConstraint?.constant = effectiveLeft + side
        subModeScrollTrailingConstraint?.constant = -(systemRight + side)

        let subModeHeight: CGFloat = subModeScrollView.isHidden ? 6 : 50
        let contentTop = topBarBottom + subModeHeight
        let insets = UIEdgeInsets(top: contentTop, left: 0, bottom: safe.bottom + 12, right: 0)
        if artworkCollectionView.contentInset != insets {
            artworkCollectionView.contentInset = insets
            artworkCollectionView.verticalScrollIndicatorInsets = insets
        }
        novelHostController?.additionalSafeAreaInsets = UIEdgeInsets(
            top: ProgressiveBlurTopTabBar.barContentHeight + subModeHeight,
            left: 0, bottom: 0, right: 0
        )
        let wideNovel = (view.bounds.width - effectiveLeft - systemRight) >= 680
        if novelRankModel.isWideLayout != wideNovel {
            novelRankModel.isWideLayout = wideNovel
        }

        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let sec = UIEdgeInsets(top: 6, left: side + effectiveLeft, bottom: 12, right: side + systemRight)
        if abs(novelRankModel.horizontalLeadingInset - side) > 0.5 { novelRankModel.horizontalLeadingInset = side }
        if abs(novelRankModel.horizontalTrailingInset - side) > 0.5 { novelRankModel.horizontalTrailingInset = side }
        if abs(novelRankModel.gridSpacing - spacing) > 0.5 { novelRankModel.gridSpacing = spacing }
        if waterfallLayout.sectionInsets != sec || waterfallLayout.columnSpacing != spacing {
            waterfallLayout.columnSpacing = spacing
            waterfallLayout.rowSpacing = spacing
            waterfallLayout.sectionInsets = sec
            waterfallLayout.invalidateLayout()
        }
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    private func formattedDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    private func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        if currentActiveModes().isEmpty {
            emptyLabel.text = PixAPL10n.text("ranking_empty_modes", language: lang, fallback: "未选择任何榜单，可点右上角重新开启")
            emptyLabel.isHidden = false
            return
        }
        let isEmpty = selectedMedia == .novel ? novelRankModel.novels.isEmpty : artworks.isEmpty
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = !isEmpty || isFetching || !errorStateView.isHidden
    }

    // MARK: - Actions

    @objc private func handleRefresh() { fetchRanking(reset: true) }

    @objc private func handleSubModeChanged() {
        let idx = subModeControl.selectedSegmentIndex
        guard currentActiveModes().indices.contains(idx) else { return }
        selectedModeIndexByMedia[selectedMedia] = idx
        restoreOrFetchCurrentSelection()
    }

    @objc private func presentManageModes() {
        let media = selectedMedia
        let sheet = UIHostingController(rootView: RankingModeReorderSheetView(
            mediaType: media,
            onApply: { [weak self] chosen in
                guard let self else { return }
                media.saveActiveKeys(chosen, settings: PixAPRuntime.shared.settings)
                self.syncAllMediaModeCatalogs()
                self.refreshTopBarAndSubModes()
                self.applyInsets()
                self.restoreOrFetchCurrentSelection()
            },
            onDismiss: { [weak self] in self?.dismiss(animated: true) }
        ))
        // 用户决策：榜单重选弹窗采用原生液态玻璃呈现，iPhone 固定高度不可拉长防手势冲突，iPad 采用紧凑 formSheet 宽度（440pt）避免过宽。
        sheet.view.backgroundColor = .clear
        let isPad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        sheet.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if isPad {
            sheet.preferredContentSize = CGSize(width: 440, height: 370)
        }
        if let detents = sheet.sheetPresentationController {
            if !isPad {
                detents.detents = [.custom(resolver: { ctx in min(390, max(310, ctx.maximumDetentValue * 0.46)) })]
            }
            detents.prefersScrollingExpandsWhenScrolledToEdge = false
            detents.prefersGrabberVisible = false
        }
        present(sheet, animated: true)
    }

    // 用户决策：榜单页子榜切换器遵循自动显隐规则（下滑内容隐藏，上滑/回顶立即浮现）。
    private func handleSubModeAutoHideScroll(offsetPastTop: CGFloat) {
        guard !subModeScrollView.isHidden else { return }
        let delta = offsetPastTop - lastSubModeScrollY
        lastSubModeScrollY = offsetPastTop
        if offsetPastTop <= 24 {
            setSubModeBarHidden(false, animated: true)
        } else if delta > 6 {
            setSubModeBarHidden(true, animated: true)
        } else if delta < -4 {
            setSubModeBarHidden(false, animated: true)
        }
    }

    private func setSubModeBarHidden(_ hidden: Bool, animated: Bool) {
        guard subModeHiddenByScroll != hidden else { return }
        subModeHiddenByScroll = hidden
        let apply = {
            self.subModeScrollView.alpha = hidden ? 0 : 1
            self.subModeScrollView.transform = hidden ? CGAffineTransform(translationX: 0, y: -14) : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, animations: apply)
        } else {
            apply()
        }
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        novelRankModel.revision &+= 1
        artworkCollectionView.reloadData()
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) || cat.contains(.rankingModes) {
                syncAllMediaModeCatalogs()
                refreshTopBarAndSubModes()
                applyInsets()
                novelRankModel.revision &+= 1
            }
            if cat.requiresLayoutRefresh && !cat.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                artworkCollectionView.reloadData()
                return
            }
            guard cat.requiresFeedRefetch || cat.contains(.rankingModes) else { return }
        }
        artworkCache.clear()
        novelCache.removeAll()
        if view.window != nil {
            fetchRanking(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc private func handleBookmarkDidChange(_ note: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        if FeedBookmarkSyncTracker.patch(
            items: &artworks, id: event.illustId, isBookmarked: event.isBookmarked,
            collectionView: artworkCollectionView, section: 0
        ) {
            activePager?.updateItems(artworks)
        }
    }

    @objc private func handleNovelBookmarkDidChange(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        for idx in novelRankModel.novels.indices where novelRankModel.novels[idx].id == nid {
            novelRankModel.novels[idx].isBookmarked = bookmarked
        }
    }

    private func toggleArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await PixAPRuntime.shared.auth.isLoggedIn() else { self.onRequestLogin?(); return }
            guard let idx = self.artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.artworks[idx]
            let next = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            self.artworks[idx] = old.withBookmarked(next)
            (self.artworkCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell)?.updateBookmarked(next, animated: true)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
            } else {
                FeedBookmarkSyncTracker.patch(
                    items: &self.artworks, id: id, isBookmarked: decision.targetState,
                    collectionView: self.artworkCollectionView, section: 0
                )
            }
        }
    }

    private func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let expectedScope = NovelSeriesLastReadStore.currentScopeSnapshot()
        Task { [weak self] in
            guard let self else { return }
            guard await PixAPRuntime.shared.auth.isLoggedIn() else {
                await MainActor.run { self.onRequestLogin?() }
                return
            }
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await PixAPRuntime.shared.api.setNovelBookmark(
                    novelId: novel.id, bookmarked: target, restrict: isPrivate ? "private" : "public", expectedScope: expectedScope
                )
                guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
                await MainActor.run {
                    if target {
                        NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                            novelId: novel.id, tags: novel.tags, isBookmarked: true, expectedScope: expectedScope
                        )
                    } else {
                        NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(
                            novelId: novel.id, expectedScope: expectedScope
                        )
                    }
                    NotificationCenter.default.post(
                        name: .pixapNovelBookmarkDidChange, object: nil,
                        userInfo: ["novelId": novel.id, "bookmarked": target, "restrict": isPrivate ? "private" : "public"]
                    )
                    if isPrivate && target { PrivateBookmarkFeedback.showPrivateBookmarkedTip() }
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }

    // MARK: - UICollectionViewDataSource / Delegate / Waterfall

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { artworks.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let item = artworks[indexPath.item]
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath
        ) as! ArtworkGridCell
        cell.configure(
            with: item, config: config,
            onToggleBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id) },
            onPrivateBookmark: { [weak self] in self?.toggleArtworkBookmark(id: item.id, forcePrivate: true, showPrivateTip: true) }
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard artworks.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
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
              artworks.indices.contains(indexPath.item) else { return nil }
        let item = artworks[indexPath.item]
        let cacheKey = activeSelectionCacheKey()
        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleArtworkBookmark(id: item.id, forcePrivate: isPrivate ? true : nil, showPrivateTip: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    guard let self else { return }
                    self.artworks.removeAll { $0.id == item.id }
                    if let cacheKey {
                        self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                    }
                    self.waterfallLayout.invalidateLayout()
                    self.artworkCollectionView.reloadData()
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    guard let self else { return }
                    self.artworks.removeAll { $0.authorId == item.authorId }
                    if let cacheKey {
                        self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                    }
                    self.waterfallLayout.invalidateLayout()
                    self.artworkCollectionView.reloadData()
                    self.activePager?.updateItems(self.artworks)
                    self.updateEmptyState()
                }
            }
        )
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        if indexPath.item >= max(0, artworks.count - 6) { fetchRanking(reset: false) }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === artworkCollectionView else { return }
        handleSubModeAutoHideScroll(offsetPastTop: scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int { max(1, config.columns) }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        guard let idx = artworks.firstIndex(where: { $0.id == id }),
              let cell = artworkCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell else {
            return nil
        }
        return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
    }

    func requestMoreArtworksForPager() { fetchRanking(reset: false) }
}
