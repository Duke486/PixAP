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
    fileprivate final class NovelRankModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var isLoading = false
        @Published var errorMessage: String?
        @Published var hasMore = false
        @Published var revision: Int = 0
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

    private let waterfallLayout = WaterfallLayout()
    private lazy var artworkCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private let artworkRefreshControl = UIRefreshControl()
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?

    private let novelRankModel = NovelRankModel()
    private var novelHostController: UIHostingController<RankingNovelListHostView>?

    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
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
    private var fetchGeneration = 0
    private var artworkCache = FeedPageSessionCache()
    private var novelCache: [String: ([PixivNovel], String?)] = [:]
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var lastSyncedBoundsSize: CGSize = .zero
    private var pendingRefetch = false
    private weak var activePager: ArtworkPagerViewController?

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

    deinit { NotificationCenter.default.removeObserver(self) }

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
        if selectedMedia != .novel {
            let insets = artworkCollectionView.adjustedContentInset
            artworkCollectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
        }
    }

    func selectDemoMedia(_ index: Int) {
        if let media = RankingMediaType(rawValue: index) {
            topTabBar.setSelectedIndex(media.rawValue, animated: false)
            switchMedia(to: media)
        }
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
            fetchGeneration += 1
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
        Task { [weak self] in
            guard let self else { return }
            do {
                if media == .novel {
                    let resp = try await PixAPRuntime.shared.api.getNovelRanking(mode: modeKey, date: dateStr, nextURL: cursor)
                    let visible = NovelContentFilter.filterNovels(resp.novels, allowAI: modeKey.contains("ai"))
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.isFetching = false
                        self.novelRankModel.isLoading = false
                        self.novelNextURL = resp.nextUrl
                        self.novelRankModel.hasMore = resp.nextUrl?.isEmpty == false
                        if reset {
                            self.novelRankModel.novels = visible
                        } else {
                            let existing = Set(self.novelRankModel.novels.map(\.id))
                            self.novelRankModel.novels.append(contentsOf: visible.filter { !existing.contains($0.id) })
                        }
                        self.novelCache[cacheKey] = (self.novelRankModel.novels, self.novelNextURL)
                        self.updateEmptyState()
                    }
                } else {
                    let snap = try await NativeCoreService.shared.fetchRankingFeed(mode: modeKey, date: dateStr, nextURL: cursor)
                    await MainActor.run {
                        guard self.fetchGeneration == gen else { return }
                        self.isFetching = false
                        self.loadingIndicator.stopAnimating()
                        self.artworkRefreshControl.endRefreshing()
                        self.artworkNextURL = snap.nextUrl
                        if reset {
                            self.artworks = snap.artworks
                        } else {
                            let existing = Set(self.artworks.map(\.id))
                            self.artworks.append(contentsOf: snap.artworks.filter { !existing.contains($0.id) })
                        }
                        self.artworkCache.store(key: cacheKey, items: self.artworks, nextUrl: self.artworkNextURL, sourceEpoch: epoch)
                        self.waterfallLayout.invalidateLayout()
                        self.artworkCollectionView.reloadData()
                        self.activePager?.updateItems(self.artworks)
                        self.updateEmptyState()
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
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
                let reader = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel, allowAI: true)
                let nav = UINavigationController(rootViewController: reader)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onTapAuthor: { [weak self] novel in
                guard let self, novel.user.id > 0 else { return }
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(novel.user.profileImageUrls.medium)
                let profile = UserProfileViewController(
                    userId: novel.user.id, initialName: novel.user.name,
                    initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: novel.user.isFollowed
                )
                let nav = UINavigationController(rootViewController: profile)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onTapSeries: { [weak self] seriesId in
                guard let self, seriesId > 0 else { return }
                let vc = NovelSeriesViewController(seriesId: seriesId)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .fullScreen
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onToggleBookmark: { [weak self] novel, isPrivate in
                self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate)
            },
            onRetry: { [weak self] in self?.fetchRanking(reset: true) },
            onLoadMore: { [weak self] in self?.fetchRanking(reset: false) }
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
        calendarButton.configurePixAPCircleGlass(
            symbol: "calendar",
            label: PixAPL10n.text("date", language: lang, fallback: "日期")
        )
        calendarButton.addTarget(self, action: #selector(presentDatePicker), for: .touchUpInside)

        manageButton.configurePixAPCircleGlass(
            symbol: "slider.horizontal.3",
            label: PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序")
        )
        manageButton.addTarget(self, action: #selector(presentManageModes), for: .touchUpInside)

        NSLayoutConstraint.activate([
            calendarButton.widthAnchor.constraint(equalToConstant: 36),
            calendarButton.heightAnchor.constraint(equalToConstant: 36),
            manageButton.widthAnchor.constraint(equalToConstant: 36),
            manageButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        trailingAccessoryStack.axis = .horizontal
        trailingAccessoryStack.spacing = 8
        trailingAccessoryStack.alignment = .center
        trailingAccessoryStack.addArrangedSubview(calendarButton)
        trailingAccessoryStack.addArrangedSubview(manageButton)

        topTabBar.translatesAutoresizingMaskIntoConstraints = false
        topTabBar.setTrailingAccessory(trailingAccessoryStack)
        topTabBar.onSelectTab = { [weak self] index in
            guard let self, let next = RankingMediaType(rawValue: index) else { return }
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

        subModeControl.preferredControlHeight = 36
        subModeControl.horizontalItemPadding = 12
        subModeControl.apportionsSegmentWidthsByContent = true
        subModeControl.translatesAutoresizingMaskIntoConstraints = false
        subModeControl.addTarget(self, action: #selector(handleSubModeChanged), for: .valueChanged)
        subModeScrollView.addSubview(subModeControl)

        let subTop = subModeScrollView.topAnchor.constraint(equalTo: view.topAnchor, constant: 48)
        subModeScrollTopConstraint = subTop
        let subLead = subModeScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12)
        subModeScrollLeadingConstraint = subLead

        NSLayoutConstraint.activate([
            topTabBar.topAnchor.constraint(equalTo: view.topAnchor),
            topTabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topTabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            subTop,
            subLead,
            subModeScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            subModeScrollView.heightAnchor.constraint(equalToConstant: 42),

            subModeControl.leadingAnchor.constraint(equalTo: subModeScrollView.contentLayoutGuide.leadingAnchor),
            subModeControl.trailingAnchor.constraint(equalTo: subModeScrollView.contentLayoutGuide.trailingAnchor),
            subModeControl.centerYAnchor.constraint(equalTo: subModeScrollView.frameLayoutGuide.centerYAnchor),
            subModeControl.heightAnchor.constraint(equalToConstant: 36),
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
        if !isNovel {
            topTabBar.attach(to: artworkCollectionView)
        }
    }

    private func switchMedia(to media: RankingMediaType) {
        guard media != selectedMedia else {
            scrollToTop()
            return
        }
        selectedMedia = media
        refreshTopBarAndSubModes()
        updateVisibleMediaCanvas()
        applyInsets()
        restoreOrFetchCurrentSelection()
    }

    private func restoreOrFetchCurrentSelection() {
        let modes = currentActiveModes()
        guard !modes.isEmpty else {
            artworks = []
            novelRankModel.novels = []
            artworkCollectionView.reloadData()
            updateEmptyState()
            return
        }
        let idx = min(max(0, selectedModeIndexByMedia[selectedMedia] ?? 0), modes.count - 1)
        let key = "\(selectedMedia.rawValue)|\(modes[idx])|\(formattedDate(selectedDate) ?? "latest")"
        if selectedMedia == .novel {
            if let cached = novelCache[key], !cached.0.isEmpty {
                novelRankModel.novels = cached.0
                novelNextURL = cached.1
                novelRankModel.hasMore = cached.1?.isEmpty == false
                novelRankModel.errorMessage = nil
                updateEmptyState()
                return
            }
            novelRankModel.novels = []
            fetchRanking(reset: true)
        } else {
            if let cached = artworkCache.load(key: key), !cached.items.isEmpty {
                artworks = cached.items
                artworkNextURL = cached.nextUrl
                waterfallLayout.invalidateLayout()
                artworkCollectionView.reloadData()
                updateEmptyState()
                return
            }
            artworks = []
            artworkCollectionView.reloadData()
            fetchRanking(reset: true)
        }
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        topTabBar.updateTopSafeAreaInset(safe.top)
        let topBarBottom = safe.top + ProgressiveBlurTopTabBar.barContentHeight
        subModeScrollTopConstraint?.constant = topBarBottom + 4
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let effectiveLeft = max(systemLeft, additional.left)
        subModeScrollLeadingConstraint?.constant = effectiveLeft + 12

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

        let pad = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = pad ? 14 : 10
        let sec = UIEdgeInsets(top: 6, left: side + effectiveLeft, bottom: 12, right: side + systemRight)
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
        sheet.modalPresentationStyle = .pageSheet
        if let detents = sheet.sheetPresentationController {
            detents.detents = [.medium(), .large()]
            detents.prefersGrabberVisible = true
        }
        present(sheet, animated: true)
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
        let epoch = PixAPRuntime.shared.auth.activeScopeSnapshot.epoch
        Task { [weak self] in
            guard let self else { return }
            guard await PixAPRuntime.shared.auth.isLoggedIn() else {
                await MainActor.run { self.onRequestLogin?() }
                return
            }
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await PixAPRuntime.shared.api.setNovelBookmark(
                    novelId: novel.id, bookmarked: target, restrict: isPrivate ? "private" : "public"
                )
                await MainActor.run {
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
        guard artworks.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: artworks, initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode, zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.item >= max(0, artworks.count - 6) { fetchRanking(reset: false) }
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int { max(1, config.columns) }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = artworks.firstIndex(where: { $0.id == id }),
              let cell = artworkCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell else {
            return nil
        }
        return cell.transitionImageView
    }

    func requestMoreArtworksForPager() { fetchRanking(reset: false) }
}

private struct RankingNovelListHostView: View {
    @ObservedObject var model: RankingContainerViewController.NovelRankModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollView {
            LazyVStack(spacing: 10) {
                if model.novels.isEmpty && model.isLoading {
                    ProgressView().padding(.top, 48)
                } else if let err = model.errorMessage, model.novels.isEmpty {
                    VStack(spacing: 12) {
                        Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                            .buttonStyle(.borderedProminent)
                    }.padding(.top, 48)
                } else {
                    ForEach(model.novels, id: \.id) { novel in
                        NovelCardRowView(
                            novel: novel, allowAI: true,
                            onTap: { onTapNovel(novel) },
                            onTapAuthor: { onTapAuthor(novel) },
                            onTapSeries: onTapSeries,
                            onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
                        )
                        .padding(.horizontal, 14)
                        .onAppear {
                            if novel.id == model.novels.last?.id && model.hasMore { onLoadMore() }
                        }
                    }
                    if model.isLoading && !model.novels.isEmpty { ProgressView().padding(.vertical, 16) }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
    }
}

private struct RankingDatePickerSheetView: View {
    @State var selectedDate: Date
    let hasActiveDate: Bool
    let language: AppLanguage
    let onApply: (Date) -> Void
    let onReset: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let maxDate = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        NavigationStack {
            VStack(spacing: 16) {
                DatePicker(
                    PixAPL10n.text("date", language: language, fallback: "日期"),
                    selection: $selectedDate,
                    in: ...maxDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                Spacer(minLength: 0)
            }
            .navigationTitle(PixAPL10n.text("date", language: language, fallback: "选择日期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if hasActiveDate {
                        Button(PixAPL10n.text("reset", language: language, fallback: "恢复最新")) {
                            onReset(); onDismiss()
                        }
                    } else {
                        Button(PixAPL10n.text("cancel", language: language, fallback: "取消")) { onDismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PixAPL10n.text("done", language: language, fallback: "完成")) {
                        onApply(selectedDate); onDismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}
