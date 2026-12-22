import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Me → 收藏 (Bookmarks) controller strictly following Structure 1:
/// - Top `ProgressiveBlurTopTabBar`: `插画·漫画 | 小说 | 追更`
/// - `插画·漫画`: `公开 | 私密` `LiquidGlassSegmentedControl` + optional local tag filter strip
///   (only visible when `bookmarkTagFilterEnabled` is ON, powered by `LocalBookmarkTagIndexStore`),
///   plus full `WaterfallLayout` & `.zoom` 一镜到底.
/// - `小说`: `公开 | 私密 | 书签` (`NovelCardRowView` + `NovelReaderViewController`).
/// - `追更`: compact small-card list (`全部 | 漫画系列 | 小说系列`).
// 用户决策：3.0 收藏页严格采用结构 1（插画·漫画 / 小说 / 追更）；小说含「公开 / 私密 / 书签」；追更以紧凑小卡形式展示；取消旧「收藏标签」，改为开启「使用标签筛选收藏」后按本机静默索引标签筛选。
final class UnifiedBookmarksViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    enum PrimaryTab: Int, CaseIterable {
        case illustManga = 0
        case novel = 1
        case watchlist = 2
    }

    @MainActor
    fileprivate final class BookmarksSwiftUIModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var markedNovels: [PixivMarkedNovel] = []
        @Published var isNovelMarkersMode = false
        @Published var isLoadingNovels = false
        @Published var hasMoreNovels = false
        @Published var mangaSeries: [PixivWatchlistMangaSeries] = []
        @Published var novelSeries: [PixivNovelWatchlistItem] = []
        @Published var watchlistFilter = 0 // 0=全部, 1=漫画系列, 2=小说系列
        @Published var isLoadingWatchlist = false
        @Published var revision: Int = 0
    }

    private let topTabBar = ProgressiveBlurTopTabBar()
    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl。
    private let subControl = LiquidGlassSegmentedControl()
    private let tagStripScroll = UIScrollView()
    private let tagStripStack = UIStackView()
    private var tagStripHeightConstraint: NSLayoutConstraint?

    private let waterfall = WaterfallLayout()
    private lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private let refreshControl = UIRefreshControl()
    private var prefetcher: ArtworkFeedPrefetcher?
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()

    private let swiftUIModel = BookmarksSwiftUIModel()
    private var novelHost: UIHostingController<UnifiedBookmarksNovelView>?
    private var watchlistHost: UIHostingController<UnifiedBookmarksWatchlistCompactView>?

    private var selectedTab: PrimaryTab = .illustManga
    private var illustRestrict = 0 // 0=public, 1=private
    private var novelSubTab = 0 // 0=public, 1=private, 2=markers
    private var selectedTagJP: String?
    private var indexedTags: [IndexedBookmarkTag] = []

    private var allLoadedArtworks: [ArtworkCardItem] = []
    private var displayedArtworks: [ArtworkCardItem] = []
    private var illustNextURL: String?
    private var novelNextURL: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isFetching = false
    private var fetchGeneration = 0
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private weak var activePager: ArtworkPagerViewController?

    init() { super.init(nibName: nil, bundle: nil) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        config = liveDisplayConfig()

        buildIllustCollectionView()
        buildNovelAndWatchlistHosts()
        buildStatusViews()
        buildTopBars()
        refreshChrome()
        updateVisibleCanvas()
        applyInsets()

        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            canStep: { [weak self] delta in
                guard let self else { return false }
                return PrimaryTab(rawValue: self.selectedTab.rawValue + delta) != nil
            },
            onStep: { [weak self] delta in
                guard let self, let next = PrimaryTab(rawValue: self.selectedTab.rawValue + delta) else { return }
                self.topTabBar.setSelectedIndex(next.rawValue, animated: true)
                self.switchTab(to: next)
            },
            contentViewProvider: { [weak self] in
                guard let self else { return nil }
                switch self.selectedTab {
                case .illustManga: return self.illustCollectionView
                case .novel: return self.novelHost?.view
                case .watchlist: return self.watchlistHost?.view
                }
            },
            onLiveDragChanged: { [weak self] _, progress in
                self?.topTabBar.setInteractiveSwipeProgress(progress)
            },
            onLiveDragEnded: { [weak self] committedDelta in
                guard let self else { return }
                if let delta = committedDelta, let next = PrimaryTab(rawValue: self.selectedTab.rawValue + delta) {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: next.rawValue, animated: true)
                } else {
                    self.topTabBar.endInteractiveSwipe(commitToIndex: nil, animated: true)
                }
            }
        )

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleSettingsChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkChanged(_:)))
        nc.addObserver(self, selector: #selector(handleNovelBookmarkChanged(_:)), name: .pixapNovelBookmarkDidChange, object: nil)

        reloadLocalTagStrip()
        fetchIllustBookmarks(reset: true)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
    }

    // MARK: - Build Views

    private func buildIllustCollectionView() {
        waterfall.delegate = self
        waterfall.defaultColumns = max(1, config.columns)
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.contentInsetAdjustmentBehavior = .never
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, self.displayedArtworks.indices.contains(ip.item) else { return nil }
                return self.displayedArtworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        prefetcher = pf
        illustCollectionView.prefetchDataSource = pf
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = refreshControl
        view.addSubview(illustCollectionView)

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildNovelAndWatchlistHosts() {
        let novelHC = UIHostingController(rootView: UnifiedBookmarksNovelView(
            model: swiftUIModel,
            onTapNovel: { [weak self] novel in self?.openNovel(novelId: novel.id, preloaded: novel) },
            onTapMarker: { [weak self] marked in self?.openNovel(novelId: marked.novel.id, preloaded: marked.novel) },
            onTapAuthor: { [weak self] user in self?.openAuthor(user: user) },
            onTapSeries: { [weak self] sid in self?.openNovelSeries(sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onLoadMore: { [weak self] in self?.fetchNovelBookmarks(reset: false) }
        ))
        novelHC.view.backgroundColor = .clear
        novelHC.view.translatesAutoresizingMaskIntoConstraints = false
        novelHC.view.isHidden = true
        addChild(novelHC)
        view.addSubview(novelHC.view)
        novelHC.didMove(toParent: self)
        novelHost = novelHC

        let watchHC = UIHostingController(rootView: UnifiedBookmarksWatchlistCompactView(
            model: swiftUIModel,
            onTapMangaSeries: { [weak self] s in self?.openMangaSeries(seriesId: s.id, title: s.title) },
            onTapNovelSeries: { [weak self] s in self?.openNovelSeries(s.id) }
        ))
        watchHC.view.backgroundColor = .clear
        watchHC.view.translatesAutoresizingMaskIntoConstraints = false
        watchHC.view.isHidden = true
        addChild(watchHC)
        view.addSubview(watchHC.view)
        watchHC.didMove(toParent: self)
        watchlistHost = watchHC

        for v in [novelHC.view!, watchHC.view!] {
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: view.topAnchor),
                v.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                v.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyLabel)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 120),
            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
        ])
    }

    private func buildTopBars() {
        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.onSelectTab = { [weak self] idx in
            guard let self, let next = PrimaryTab(rawValue: idx) else { return }
            self.switchTab(to: next)
        }
        view.addSubview(topTabBar)

        subControl.preferredControlHeight = 36
        subControl.horizontalItemPadding = 14
        subControl.translatesAutoresizingMaskIntoConstraints = false
        subControl.addTarget(self, action: #selector(handleSubControlChanged), for: .valueChanged)
        view.addSubview(subControl)

        tagStripScroll.translatesAutoresizingMaskIntoConstraints = false
        tagStripScroll.showsHorizontalScrollIndicator = false
        tagStripScroll.alwaysBounceHorizontal = true
        tagStripScroll.isHidden = true
        view.addSubview(tagStripScroll)

        tagStripStack.axis = .horizontal
        tagStripStack.spacing = 8
        tagStripStack.alignment = .center
        tagStripStack.translatesAutoresizingMaskIntoConstraints = false
        tagStripScroll.addSubview(tagStripStack)

        let tagH = tagStripScroll.heightAnchor.constraint(equalToConstant: 0)
        tagStripHeightConstraint = tagH

        NSLayoutConstraint.activate([
            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            subControl.topAnchor.constraint(equalTo: topTabBar.bottomAnchor, constant: -8),
            subControl.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            subControl.heightAnchor.constraint(equalToConstant: 36),

            tagStripScroll.topAnchor.constraint(equalTo: subControl.bottomAnchor, constant: 6),
            tagStripScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tagStripScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tagH,

            tagStripStack.topAnchor.constraint(equalTo: tagStripScroll.contentLayoutGuide.topAnchor),
            tagStripStack.bottomAnchor.constraint(equalTo: tagStripScroll.contentLayoutGuide.bottomAnchor),
            tagStripStack.leadingAnchor.constraint(equalTo: tagStripScroll.contentLayoutGuide.leadingAnchor, constant: 14),
            tagStripStack.trailingAnchor.constraint(equalTo: tagStripScroll.contentLayoutGuide.trailingAnchor, constant: -14),
            tagStripStack.heightAnchor.constraint(equalTo: tagStripScroll.frameLayoutGuide.heightAnchor),
        ])

        topTabBar.attach(to: illustCollectionView)
    }

    // MARK: - Chrome & Tag Strip

    private func refreshChrome() {
        let lang = PixAPRuntime.shared.settings.language
        topTabBar.configure(
            titles: [
                PixAPL10n.text("tab_illust_manga", language: lang, fallback: "插画·漫画"),
                PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                PixAPL10n.text("tab_watchlist", language: lang, fallback: "追更"),
            ],
            selectedIndex: selectedTab.rawValue,
            language: lang
        )
        switch selectedTab {
        case .illustManga:
            subControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                ],
                selectedIndex: illustRestrict
            )
        case .novel:
            subControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                    PixAPL10n.text("bookmark_novel_markers", language: lang, fallback: "书签"),
                ],
                selectedIndex: novelSubTab
            )
        case .watchlist:
            subControl.configure(
                titles: [
                    PixAPL10n.text("all", language: lang, fallback: "全部"),
                    PixAPL10n.text("watchlist_filter_manga", language: lang, fallback: "漫画系列"),
                    PixAPL10n.text("watchlist_filter_novel", language: lang, fallback: "小说系列"),
                ],
                selectedIndex: swiftUIModel.watchlistFilter
            )
        }
    }

    private func activeAccountKey() -> String {
        let s = PixAPRuntime.shared.auth.activeScopeSnapshot
        return "\(s.isDemoMode ? "demo" : "live"):\(s.userId ?? "guest")"
    }

    private func reloadLocalTagStrip() {
        let enabled = PixAPRuntime.shared.settings.bookmarkTagFilterEnabled
        guard selectedTab == .illustManga, enabled else {
            tagStripScroll.isHidden = true
            tagStripHeightConstraint?.constant = 0
            selectedTagJP = nil
            applyLocalTagFilter()
            applyInsets()
            return
        }
        let tags = Array(((try? PixAPRuntime.shared.bookmarkTagIndexStore.indexedTags(
            accountKey: activeAccountKey(), mediaType: .illustManga
        )) ?? []).prefix(40))
        indexedTags = tags
        for v in tagStripStack.arrangedSubviews {
            tagStripStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
        guard !tags.isEmpty else {
            tagStripScroll.isHidden = true
            tagStripHeightConstraint?.constant = 0
            applyInsets()
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        tagStripStack.addArrangedSubview(makeTagChip(title: PixAPL10n.text("all", language: lang, fallback: "全部"), tagJP: nil))
        for t in tags {
            let label = (t.translated?.isEmpty == false) ? t.translated! : t.jp
            tagStripStack.addArrangedSubview(makeTagChip(title: label, tagJP: t.jp))
        }
        tagStripScroll.isHidden = false
        tagStripHeightConstraint?.constant = 34
        applyInsets()
    }

    private func makeTagChip(title: String, tagJP: String?) -> UIButton {
        let isSelected = selectedTagJP == tagJP
        let btn = UIButton(type: .system)
        var cfg = UIButton.Configuration.tinted()
        cfg.cornerStyle = .capsule
        cfg.title = title
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: isSelected ? .semibold : .medium)
            return out
        }
        let accent = view.tintColor ?? AppleThemeTokens.pixivBlue
        cfg.baseForegroundColor = isSelected ? .white : .label
        cfg.baseBackgroundColor = isSelected ? accent : UIColor.secondarySystemFill
        btn.configuration = cfg
        btn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.selectedTagJP = tagJP
            self.reloadLocalTagStrip()
            self.applyLocalTagFilter()
        }, for: .touchUpInside)
        return btn
    }

    private func applyLocalTagFilter() {
        guard let tagJP = selectedTagJP else {
            displayedArtworks = allLoadedArtworks
            waterfall.invalidateLayout()
            illustCollectionView.reloadData()
            updateEmptyState()
            return
        }
        let matchedIds = (try? PixAPRuntime.shared.bookmarkTagIndexStore.workIds(
            accountKey: activeAccountKey(), mediaType: .illustManga, tagJP: tagJP
        )) ?? []
        displayedArtworks = allLoadedArtworks.filter { matchedIds.contains($0.id) || $0.tags.contains(tagJP) }
        waterfall.invalidateLayout()
        illustCollectionView.reloadData()
        updateEmptyState()
    }

    private func updateVisibleCanvas() {
        illustCollectionView.isHidden = selectedTab != .illustManga
        novelHost?.view.isHidden = selectedTab != .novel
        watchlistHost?.view.isHidden = selectedTab != .watchlist
        if selectedTab == .illustManga {
            topTabBar.attach(to: illustCollectionView)
        }
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        topTabBar.updateTopSafeAreaInset(safe.top)
        let tagExtra: CGFloat = tagStripScroll.isHidden ? 0 : 40
        let topPad = safe.top + ProgressiveBlurTopTabBar.barContentHeight + 48 + tagExtra
        let insets = UIEdgeInsets(top: topPad, left: 0, bottom: safe.bottom + 12, right: 0)
        if illustCollectionView.contentInset != insets {
            illustCollectionView.contentInset = insets
            illustCollectionView.verticalScrollIndicatorInsets = insets
        }
        let swiftUITop = ProgressiveBlurTopTabBar.barContentHeight + 48
        novelHost?.additionalSafeAreaInsets = UIEdgeInsets(top: swiftUITop, left: 0, bottom: 0, right: 0)
        watchlistHost?.additionalSafeAreaInsets = UIEdgeInsets(top: swiftUITop, left: 0, bottom: 0, right: 0)

        let pad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side: CGFloat = pad ? 16 : 12
        let sec = UIEdgeInsets(top: 6, left: side, bottom: 12, right: side)
        if waterfall.sectionInsets != sec {
            waterfall.sectionInsets = sec
            waterfall.invalidateLayout()
        }
    }

    // MARK: - Actions & Fetching

    private func switchTab(to tab: PrimaryTab) {
        guard tab != selectedTab else { return }
        selectedTab = tab
        refreshChrome()
        updateVisibleCanvas()
        reloadLocalTagStrip()
        applyInsets()
        switch tab {
        case .illustManga:
            if allLoadedArtworks.isEmpty { fetchIllustBookmarks(reset: true) } else { updateEmptyState() }
        case .novel:
            if swiftUIModel.novels.isEmpty && swiftUIModel.markedNovels.isEmpty { fetchNovelBookmarks(reset: true) }
        case .watchlist:
            if swiftUIModel.mangaSeries.isEmpty && swiftUIModel.novelSeries.isEmpty { fetchWatchlist() }
        }
    }

    @objc private func handleRefresh() {
        switch selectedTab {
        case .illustManga: fetchIllustBookmarks(reset: true)
        case .novel: fetchNovelBookmarks(reset: true)
        case .watchlist: fetchWatchlist()
        }
    }

    @objc private func handleSubControlChanged() {
        let idx = subControl.selectedSegmentIndex
        switch selectedTab {
        case .illustManga:
            guard idx != illustRestrict else { return }
            illustRestrict = idx
            fetchIllustBookmarks(reset: true)
        case .novel:
            guard idx != novelSubTab else { return }
            novelSubTab = idx
            fetchNovelBookmarks(reset: true)
        case .watchlist:
            swiftUIModel.watchlistFilter = idx
        }
    }

    @objc private func handleSettingsChanged(_ note: Notification) {
        let cat = AppSettingsStore.changeCategory(from: note)
        if cat.contains(.language) {
            refreshChrome()
            swiftUIModel.revision &+= 1
        }
        reloadLocalTagStrip()
    }

    @objc private func handleBookmarkChanged(_ note: Notification) {
        guard let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        if !event.isBookmarked {
            try? PixAPRuntime.shared.bookmarkTagIndexStore.removeWork(
                accountKey: activeAccountKey(), mediaType: .illustManga, workId: event.illustId
            )
            allLoadedArtworks.removeAll { $0.id == event.illustId }
            applyLocalTagFilter()
            reloadLocalTagStrip()
        }
    }

    @objc private func handleNovelBookmarkChanged(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        if !bookmarked {
            swiftUIModel.novels.removeAll { $0.id == nid }
        }
    }

    private func fetchIllustBookmarks(reset: Bool) {
        if reset {
            fetchGeneration += 1
            isFetching = true
            emptyLabel.isHidden = true
            if allLoadedArtworks.isEmpty { loadingIndicator.startAnimating() }
        } else {
            guard !isFetching, let next = illustNextURL, !next.isEmpty else { return }
            isFetching = true
        }
        let gen = fetchGeneration
        let restrict = illustRestrict == 1 ? "private" : "public"
        let cursor = reset ? nil : illustNextURL
        let acctKey = activeAccountKey()

        Task { [weak self] in
            guard let self else { return }
            guard let uid = PixAPRuntime.shared.auth.activeScopeSnapshot.userId.flatMap(Int.init), uid > 0 else {
                await MainActor.run {
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.updateEmptyState()
                }
                return
            }
            do {
                let resp = try await PixAPRuntime.shared.api.getUserBookmarks(
                    userId: uid, restrict: restrict, tag: nil, nextURL: cursor
                )
                // Silently index tags for local bookmark tag filtering (latest non-empty translation wins)
                for ill in resp.illusts {
                    let tagInputs = ill.tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
                    try? PixAPRuntime.shared.bookmarkTagIndexStore.indexWorkTags(
                        accountKey: acctKey, mediaType: .illustManga, workId: ill.id, tags: tagInputs
                    )
                }
                let core = NativeCoreService.shared
                let mapped = resp.illusts.map { core.cardItem(from: $0, allowAI: true) }
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.illustNextURL = resp.nextUrl
                    if reset {
                        self.allLoadedArtworks = mapped
                    } else {
                        let existing = Set(self.allLoadedArtworks.map(\.id))
                        self.allLoadedArtworks.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                    }
                    self.reloadLocalTagStrip()
                    self.applyLocalTagFilter()
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.updateEmptyState()
                }
            }
        }
    }

    private func fetchNovelBookmarks(reset: Bool) {
        if reset {
            fetchGeneration += 1
            swiftUIModel.isLoadingNovels = true
            swiftUIModel.isNovelMarkersMode = (novelSubTab == 2)
        } else {
            guard !swiftUIModel.isLoadingNovels, let next = novelNextURL, !next.isEmpty else { return }
            swiftUIModel.isLoadingNovels = true
        }
        let gen = fetchGeneration
        let sub = novelSubTab
        let cursor = reset ? nil : novelNextURL
        Task { [weak self] in
            guard let self else { return }
            guard let uid = PixAPRuntime.shared.auth.activeScopeSnapshot.userId.flatMap(Int.init), uid > 0 else {
                await MainActor.run { self.swiftUIModel.isLoadingNovels = false }
                return
            }
            do {
                if sub == 2 {
                    let resp = try await PixAPRuntime.shared.api.getNovelMarkers(nextURL: cursor)
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.swiftUIModel.isLoadingNovels = false
                        self.novelNextURL = resp.nextUrl
                        self.swiftUIModel.hasMoreNovels = resp.nextUrl?.isEmpty == false
                        if reset {
                            self.swiftUIModel.markedNovels = resp.markedNovels
                        } else {
                            let existing = Set(self.swiftUIModel.markedNovels.map(\.novel.id))
                            self.swiftUIModel.markedNovels.append(contentsOf: resp.markedNovels.filter { !existing.contains($0.novel.id) })
                        }
                    }
                } else {
                    let resp = try await PixAPRuntime.shared.api.getUserBookmarkNovels(
                        userId: uid, restrict: sub == 1 ? "private" : "public", nextURL: cursor
                    )
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.swiftUIModel.isLoadingNovels = false
                        self.novelNextURL = resp.nextUrl
                        self.swiftUIModel.hasMoreNovels = resp.nextUrl?.isEmpty == false
                        if reset {
                            self.swiftUIModel.novels = resp.novels
                        } else {
                            let existing = Set(self.swiftUIModel.novels.map(\.id))
                            self.swiftUIModel.novels.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.swiftUIModel.isLoadingNovels = false
                }
            }
        }
    }

    private func fetchWatchlist() {
        fetchGeneration += 1
        let gen = fetchGeneration
        swiftUIModel.isLoadingWatchlist = true
        Task { [weak self] in
            guard let self else { return }
            let api = PixAPRuntime.shared.api
            async let mTask = try? api.getWatchlistManga(nextURL: nil)
            async let nTask = try? api.getWatchlistNovel(nextURL: nil)
            let (mResp, nResp) = await (mTask, nTask)
            await MainActor.run {
                guard self.fetchGeneration == gen else { return }
                self.swiftUIModel.isLoadingWatchlist = false
                self.swiftUIModel.mangaSeries = mResp?.series ?? []
                self.swiftUIModel.novelSeries = nResp?.series ?? []
            }
        }
    }

    private func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵")
        emptyLabel.isHidden = selectedTab != .illustManga || !displayedArtworks.isEmpty || isFetching
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    private func openNovel(novelId: Int, preloaded: PixivNovel?) {
        let reader = NovelReaderViewController(novelId: novelId, preloadedNovel: preloaded)
        let nav = UINavigationController(rootViewController: reader)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func openAuthor(user: PixivUser) {
        guard user.id > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
        let vc = UserProfileViewController(userId: user.id, initialName: user.name, initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: user.isFollowed)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func openNovelSeries(_ seriesId: Int) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func openMangaSeries(seriesId: Int, title: String) {
        let vc = NativeSeriesDetailViewController(seriesId: seriesId, initialTitle: title)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            try? await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id, bookmarked: target, restrict: isPrivate ? "private" : "public"
            )
            await MainActor.run {
                NotificationCenter.default.post(
                    name: .pixapNovelBookmarkDidChange, object: nil,
                    userInfo: ["novelId": novel.id, "bookmarked": target]
                )
            }
        }
    }

    // MARK: - UICollectionViewDataSource / Delegate / Waterfall / Zoom

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { displayedArtworks.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let item = displayedArtworks[indexPath.item]
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath) as! ArtworkGridCell
        cell.configure(with: item, config: config, onToggleBookmark: {
            Task {
                _ = await NativeCoreService.shared.toggleArtworkBookmark(id: item.id, currentlyBookmarked: item.isBookmarked)
            }
        })
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard displayedArtworks.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: displayedArtworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.item >= max(0, displayedArtworks.count - 6) { fetchIllustBookmarks(reset: false) }
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard displayedArtworks.indices.contains(indexPath.item) else { return width * 1.25 }
        return ArtworkGridCell.preferredHeight(for: displayedArtworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int { max(1, config.columns) }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = displayedArtworks.firstIndex(where: { $0.id == id }),
              let cell = illustCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell else { return nil }
        return cell.transitionImageView
    }

    func requestMoreArtworksForPager() { fetchIllustBookmarks(reset: false) }
}

// MARK: - SwiftUI Bridge for Me → Bookmarks (iPhone Push & iPad Split Detail)

struct NativeBookmarksContainerView: View {
    let title: String

    var body: some View {
        BookmarksControllerRepresentable()
            .ignoresSafeArea()
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .accessibilityIdentifier("settings-page-bookmarks")
    }
}

private struct BookmarksControllerRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UnifiedBookmarksViewController {
        UnifiedBookmarksViewController()
    }
    func updateUIViewController(_ uiViewController: UnifiedBookmarksViewController, context: Context) {}
}

private struct UnifiedBookmarksNovelView: View {
    @ObservedObject var model: UnifiedBookmarksViewController.BookmarksSwiftUIModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapMarker: (PixivMarkedNovel) -> Void
    let onTapAuthor: (PixivUser) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onLoadMore: () -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollView {
            LazyVStack(spacing: 10) {
                if model.isNovelMarkersMode {
                    if model.markedNovels.isEmpty && !model.isLoadingNovels {
                        Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                            .foregroundStyle(.secondary).padding(.top, 72)
                    } else {
                        ForEach(model.markedNovels, id: \.novel.id) { item in
                            NovelCardRowView(
                                novel: item.novel, allowAI: true,
                                onTap: { onTapMarker(item) },
                                onTapAuthor: { onTapAuthor(item.novel.user) },
                                onTapSeries: onTapSeries,
                                onToggleBookmark: { isPrivate in onToggleBookmark(item.novel, isPrivate) }
                            )
                            .padding(.horizontal, 14)
                        }
                    }
                } else {
                    if model.novels.isEmpty && !model.isLoadingNovels {
                        Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                            .foregroundStyle(.secondary).padding(.top, 72)
                    } else {
                        ForEach(model.novels, id: \.id) { novel in
                            NovelCardRowView(
                                novel: novel, allowAI: true,
                                onTap: { onTapNovel(novel) },
                                onTapAuthor: { onTapAuthor(novel.user) },
                                onTapSeries: onTapSeries,
                                onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
                            )
                            .padding(.horizontal, 14)
                            .onAppear {
                                if novel.id == model.novels.last?.id && model.hasMoreNovels { onLoadMore() }
                            }
                        }
                    }
                }
                if model.isLoadingNovels { ProgressView().padding(.vertical, 20) }
            }
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }
}

private struct UnifiedBookmarksWatchlistCompactView: View {
    @ObservedObject var model: UnifiedBookmarksViewController.BookmarksSwiftUIModel
    let onTapMangaSeries: (PixivWatchlistMangaSeries) -> Void
    let onTapNovelSeries: (PixivNovelWatchlistItem) -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        let showManga = model.watchlistFilter == 0 || model.watchlistFilter == 1
        let showNovel = model.watchlistFilter == 0 || model.watchlistFilter == 2
        let isEmpty = (!showManga || model.mangaSeries.isEmpty) && (!showNovel || model.novelSeries.isEmpty)

        ScrollView {
            LazyVStack(spacing: 10) {
                if isEmpty && !model.isLoadingWatchlist {
                    Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                        .foregroundStyle(.secondary).padding(.top, 72)
                } else {
                    if showManga {
                        ForEach(model.mangaSeries) { series in
                            Button { onTapMangaSeries(series) } label: {
                                compactSeriesCard(
                                    title: series.title,
                                    subtitle: series.user.name,
                                    badge: "\(series.publishedContentCount)",
                                    symbol: "book.pages"
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if showNovel {
                        ForEach(model.novelSeries, id: \.id) { series in
                            Button { onTapNovelSeries(series) } label: {
                                compactSeriesCard(
                                    title: series.title,
                                    subtitle: series.user?.name ?? "",
                                    badge: "\(series.publishedContentCount)",
                                    symbol: "text.book.closed"
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if model.isLoadingWatchlist { ProgressView().padding(.vertical, 20) }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 16)
        }
    }

    private func compactSeriesCard(title: String, subtitle: String, badge: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(badge)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(12)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
