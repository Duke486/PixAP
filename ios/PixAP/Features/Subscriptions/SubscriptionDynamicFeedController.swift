import PixAPCore
import SwiftUI
import UIKit

// MARK: - Shared Per-List Immutable Session Cache (Zero-Blank Instant Restore, Zero Shared Engine Ownership)

@MainActor
final class SubscriptionFeedSessionCache {
    struct Entry {
        let signature: SubscriptionListContentSignature
        let artworks: [ArtworkCardItem]
        let rawIllusts: [PixivIllust]
        let novels: [PixivNovel]
        let hasMore: Bool
        let isRateLimited: Bool
        let rateLimitedUntil: Date?
        let scrollOffsetY: CGFloat?
        let savedAt: Date
    }

    static let shared = SubscriptionFeedSessionCache()

    private let ttl: TimeInterval = 10 * 60
    private let maxEntries = 16
    private var storage: [String: Entry] = [:]

    private init() {
        NotificationCenter.default.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearAll()
            }
            Task {
                await SubscriptionSourcePageCache.shared.invalidateAll()
                await SubscriptionPickerCache.shared.invalidateAll()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearAll()
            }
            Task {
                await SubscriptionSourcePageCache.shared.invalidateAll()
                await SubscriptionPickerCache.shared.invalidateAll()
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clearAll()
                let rt = PixAPRuntime.shared
                let store = rt.subscriptionListStore
                let acc = rt.activeAccountKey
                Task.detached(priority: .utility) {
                    try? store.invalidateCachedCovers(forAccountKey: acc)
                }
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            Task { @MainActor [weak self] in
                self?.clearAll()
                let rt = PixAPRuntime.shared
                let store = rt.subscriptionListStore
                let acc = rt.activeAccountKey
                Task.detached(priority: .utility) {
                    try? store.invalidateCachedCovers(forAccountKey: acc)
                }
            }
        }
    }

    func cacheKey(accountKey: String, isDemo: Bool, listId: UUID) -> String {
        "\(isDemo ? "demo" : "live")|\(accountKey)|\(listId.uuidString)"
    }

    func get(accountKey: String, isDemo: Bool, listId: UUID, signature: SubscriptionListContentSignature) -> Entry? {
        let key = cacheKey(accountKey: accountKey, isDemo: isDemo, listId: listId)
        guard let entry = storage[key] else { return nil }
        guard entry.signature == signature else {
            storage.removeValue(forKey: key)
            return nil
        }
        if Date().timeIntervalSince(entry.savedAt) > ttl {
            storage.removeValue(forKey: key)
            return nil
        }
        return entry
    }

    func store(accountKey: String, isDemo: Bool, listId: UUID, entry: Entry) {
        let key = cacheKey(accountKey: accountKey, isDemo: isDemo, listId: listId)
        if storage.count >= maxEntries, storage[key] == nil {
            if let oldestKey = storage.min(by: { $0.value.savedAt < $1.value.savedAt })?.key {
                storage.removeValue(forKey: oldestKey)
            }
        }
        storage[key] = entry
    }

    func remove(accountKey: String, isDemo: Bool, listId: UUID) {
        storage.removeValue(forKey: cacheKey(accountKey: accountKey, isDemo: isDemo, listId: listId))
    }

    func clearAll() {
        storage.removeAll()
    }
}

// MARK: - Dynamic -> Subscriptions Native Dual-Mode Feed Controller (Illust Waterfall + Novel Grid)

@MainActor
final class SubscriptionDynamicFeedController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    @preconcurrency WaterfallLayoutDelegate,
    @preconcurrency ArtworkZoomSourceProviding
{
    private final class CancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var startTask: Task<Void, Never>?
        private var engine: SubscriptionFeedEngine?

        func replace(startTask: Task<Void, Never>?, engine: SubscriptionFeedEngine?) {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = startTask
                self.engine = engine
                return prev
            }
            oldTask?.cancel()
            if let oldEngine, oldEngine !== engine {
                Task { await oldEngine.cancel() }
            }
        }

        func setStartTask(_ task: Task<Void, Never>?) {
            let old: Task<Void, Never>? = lock.withLock {
                let prev = self.startTask
                self.startTask = task
                return prev
            }
            old?.cancel()
        }

        func cancelAll() {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = nil
                self.engine = nil
                return prev
            }
            oldTask?.cancel()
            if let oldEngine {
                Task { await oldEngine.cancel() }
            }
        }
    }

    @MainActor
    final class NovelListStateModel: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var isPreparingContent = false
        @Published var isRateLimited = false
        @Published var hasMore = false
        @Published var allowAI = false
        @Published var emptyKaomoji = "(・ω・)"
        @Published var isEmptySources = false
        @Published var topInset: CGFloat = 0
        @Published var bottomInset: CGFloat = 0
        @Published var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var isWideLayout: Bool = false
        @Published var scrollToTopToken: Int = 0
        @Published var revision: Int = 0
        let viewportTracker = VerticalViewportVisibilityTracker()
    }

    @MainActor
    final class OnboardingHostStateModel: ObservableObject {
        @Published var language: AppLanguage = PixAPRuntime.shared.settings.language
        @Published var topInset: CGFloat = 96
        @Published var bottomInset: CGFloat = 12
        @Published var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var revision: UInt64 = 0
    }

    // Optional single-list preview mode (reuses full Waterfall/Novel/Zoom/Translation/Cache)
    private var fixedPreviewList: SubscriptionList?
    private var isPreviewMode: Bool { fixedPreviewList != nil }

    // Per-list disk snapshot cache payloads (structured collision-free signature + live filter replay)
    private struct SubIllustDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var signature: SubscriptionListContentSignature
        var artworks: [ArtworkCardItem]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    private struct SubNovelDiskSnapshot: Codable, Sendable, FeedSnapshotFilterable {
        var signature: SubscriptionListContentSignature
        var novels: [PixivNovel]

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            novels = NovelContentFilter.filterDiscoveryNovels(novels, allowAI: allowAI)
        }
    }

    init(previewList: SubscriptionList? = nil) {
        self.fixedPreviewList = previewList
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(previewList:)") }

    private enum FeedLoadMode {
        /// Restore instantaneously from in-memory session cache or disk snapshot; only fetch when needed.
        case restoreOrLoad
        /// User-triggered pull-to-refresh or policy invalidation; bypasses source page cache while keeping screen populated.
        case explicitRefresh
    }

    func updatePreviewList(_ list: SubscriptionList) {
        guard isPreviewMode else { return }
        let changed = fixedPreviewList != list
        fixedPreviewList = list
        lists = [list]
        selectedListId = list.id
        if isViewLoaded && changed {
            updateVisibleContainers(deferSwiftUIState: true)
            startFeed(for: list, loadMode: .restoreOrLoad)
        }
    }

    func triggerPreviewRefresh() {
        guard isPreviewMode, let list = activeList, !list.isEmptySources else { return }
        startFeed(for: list, loadMode: .explicitRefresh)
    }

    // Callbacks provided by parent UnifiedFeedViewController (or handled internally in preview mode)
    var activeListMode: SubscriptionListMode? { activeList?.mode }
    var onOpenNovel: ((PixivNovel, Bool) -> Void)?
    var onOpenAuthor: ((PixivUser) -> Void)?
    var onOpenNovelSeries: ((Int) -> Void)?
    var onToggleNovelBookmark: ((PixivNovel, Bool) -> Void)?
    var onActiveScrollViewChanged: (() -> Void)?

    // Layout insets forwarded from parent UnifiedFeedViewController
    var topBarBottomInset: CGFloat = 96 { didSet { if isViewLoaded { applyInsets() } } }
    var bottomSafeInset: CGFloat = 12 { didSet { if isViewLoaded { applyInsets() } } }
    var horizontalLeadingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone { didSet { if isViewLoaded { applyInsets() } } }
    var horizontalTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPhone { didSet { if isViewLoaded { applyInsets() } } }

    // Floating single-layer Liquid Glass horizontal switcher bar for multiple lists
    private let listBarContainer = PassthroughContainerView()
    private let listBarScrollView = UIScrollView()
    private let listSegmentedControl = LiquidGlassSegmentedControl()
    private var listBarTopConstraint: NSLayoutConstraint?
    private var listBarHiddenByScroll = false
    private var lastScrollOffsetY: CGFloat = 0

    // Illust mode: full-featured native WaterfallLayout + ArtworkGridCell
    private let waterfallLayout = WaterfallLayout()
    private lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let illustRefreshControl = UIRefreshControl()
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private var directDownloadHandler: ArtworkCardDirectDownloadLongPressHandler?

    // Novel mode: double-column equal-height NovelCardRowView SwiftUI host (zero outer GeometryReader)
    private let novelState = NovelListStateModel()
    private var novelHostController: UIHostingController<SubscriptionNovelFeedSwiftUIView>?

    // Onboarding empty guide host (when user has only 1 empty default list)
    private let onboardingState = OnboardingHostStateModel()
    private var onboardingHostController: UIHostingController<SubscriptionDynamicOnboardingHostView>?

    // Endless spotlight-style horizontal progress bar overlay (for initial wave & fast-scroll footer)
    private let preparingOverlay = UIView()
    private let preparingProgressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let preparingLabel = UILabel()
    private var preparingTopConstraint: NSLayoutConstraint?

    private let emptyStateStack = UIStackView()
    private let emptyKaomojiLabel = UILabel()
    private let emptyMessageLabel = UILabel()
    private let emptyActionButton = UIButton(type: .system)

    // State
    private var lists: [SubscriptionList] = []
    private var selectedListId: UUID?
    private var activeList: SubscriptionList? {
        if let selectedListId, let hit = lists.first(where: { $0.id == selectedListId }) {
            return hit
        }
        return lists.first
    }
    private var isActiveTab = false
    private var artworks: [ArtworkCardItem] = []
    private var rawLoadedIllusts: [PixivIllust] = []
    private var displayedToEngineIndex: [Int] = []
    private var illustBookmarkOverrides: [Int: Bool] = [:]
    private var novelBookmarkOverrides: [Int: Bool] = [:]
    private var emptyFilterBackfillRemaining = 0
    private var isLoadingMoreInFlight = false
    private var lastLoadMoreDisplayedCount = -1
    private var consecutiveZeroGrowthLoads = 0
    private var pendingRefreshContinuations: [(gen: UInt64, cont: CheckedContinuation<Void, Never>)] = []
    private var currentSnapshot: SubscriptionFeedSnapshot?
    private var cachedHasMore = false
    private var cachedIsRateLimited = false
    private var cachedRateLimitedUntil: Date?
    private var cachedRateLimitWakeTask: Task<Void, Never>?
    private var isExplicitRefreshSession = false
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()
    private var aiSubmittedIllustIDs: Set<Int> = []
    private var aiSubmittedNovelIDs: Set<Int> = []
    private var aiBlockedIllustIDs: Set<Int> = []
    private var aiBlockedNovelIDs: Set<Int> = []
    private var sessionGeneration: UInt64 = 0
    private var lastLoadedSignature: SubscriptionListContentSignature?
    /// True while cached items (from disk or pre-refresh state) are displayed on screen waiting for fresh wave.
    /// Prevents early empty `isPreparingContent == true` snapshots from flashing the grid blank.
    private var isShowingCachedSnapshot = false
    private weak var activePager: ArtworkPagerViewController?
    private var observers: [NSObjectProtocol] = []

    deinit {
        cancellationBox.cancelAll()
        for entry in pendingRefreshContinuations {
            entry.cont.resume()
        }
        pendingRefreshContinuations.removeAll()
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = isPreviewMode ? .pixapGroupedBackground : .clear
        if isPreviewMode {
            onOpenNovel = { [weak self] novel, allowAI in
                guard let self else { return }
                PixAPNovelZoomPresenter.present(
                    novelId: novel.id,
                    preloadedNovel: novel,
                    allowAI: allowAI,
                    from: self,
                    sourceGroup: "sub_feed_novel"
                )
            }
            onOpenAuthor = { [weak self] user in
                guard let self, user.id > 0 else { return }
                let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
                let vc = UserProfileViewController(
                    userId: user.id,
                    initialName: user.name,
                    initialAvatarPath: p,
                    initialAvatarUrl: u,
                    initialFollowed: user.isFollowed ?? false,
                    entrySourceMode: self.activeList?.mode ?? .novel
                )
                PixAPProfileZoomPresenter.present(vc, userId: user.id, from: self)
            }
            onOpenNovelSeries = { [weak self] sid in
                guard let self, sid > 0 else { return }
                PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: sid, from: self)
            }
            onToggleNovelBookmark = { [weak self] novel, isPrivate in
                self?.togglePreviewNovelBookmark(novel: novel, isPrivate: isPrivate)
            }
        }
        buildIllustCollectionView()
        buildNovelHost()
        buildOnboardingHost()
        buildStatusViews()
        buildFloatingListSwitcher()
        reloadDisplayConfig()
        registerObservers()
        reloadListsFromStore(restartIfNeeded: isPreviewMode)
        if isPreviewMode {
            isActiveTab = true
            if let list = activeList, !list.isEmptySources {
                startFeed(for: list, loadMode: .restoreOrLoad)
            }
        }
        applyInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets(deferSwiftUIState: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Re-trigger AI title translation on visible cells after push/pop or initial layout transition.
        for cell in illustCollectionView.visibleCells {
            (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        saveCurrentListToSessionCache()
        artworkPrefetcher?.cancelAll()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets(deferSwiftUIState: true)
        updateListBarHorizontalAlignment()
    }

    // MARK: - Lifecycle Hooks Called by UnifiedFeedViewController

    func setActive(_ active: Bool) {
        guard isActiveTab != active else { return }
        isActiveTab = active
        if active {
            reloadDisplayConfig()
            reloadListsFromStore(restartIfNeeded: true)
            if let list = activeList, !list.isEmptySources {
                let sig = listContentSignature(list)
                let hasRenderedContent = (list.mode == .novel) ? !novelState.novels.isEmpty : !artworks.isEmpty
                if lastLoadedSignature != sig || (!hasRenderedContent && engine == nil) {
                    startFeed(for: list, loadMode: .restoreOrLoad)
                }
            }
        } else {
            saveCurrentListToSessionCache()
            artworkPrefetcher?.cancelAll()
            // Preserve live loaded feed & engine so switching back to `订阅` is 0ms instant with zero API calls.
            if artworks.isEmpty && novelState.novels.isEmpty {
                cancelEngine()
            }
        }
        updateVisibleContainers()
    }

    func scrollToTop() {
        setListBarHidden(false, animated: true)
        if activeList?.mode == .novel {
            novelState.scrollToTopToken &+= 1
        } else {
            let topOffset = CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top)
            illustCollectionView.setContentOffset(topOffset, animated: true)
        }
    }

    func refreshLocalizedChrome() {
        reloadDisplayConfig()
        onboardingState.language = PixAPRuntime.shared.settings.language
        onboardingState.revision &+= 1
        reloadListsFromStore(restartIfNeeded: false)
        preparingLabel.text = l10n("subscription_preparing_content", fallback: "准备清单内容…")
        updateEmptyOrPreparingViews()
    }

    func refreshFromParent(force: Bool) {
        reloadDisplayConfig()
        reloadListsFromStore(restartIfNeeded: false)
        guard isActiveTab else { return }
        if isSingleEmptyDefaultList {
            cancelEngine()
            artworks = []
            novelState.novels = []
            currentSnapshot = nil
            lastLoadedSignature = nil
            illustCollectionView.reloadData()
            return
        }
        if let list = activeList {
            startFeed(for: list, loadMode: force ? .explicitRefresh : .restoreOrLoad)
        }
    }

    func activeScrollViewForTopBar() -> UIScrollView? {
        guard let list = activeList, !isSingleEmptyDefaultList else { return nil }
        return list.mode == .illust ? illustCollectionView : nil
    }

    // MARK: - Build Subviews

    private func buildIllustCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.contentInsetAdjustmentBehavior = .never
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.register(
            SubscriptionEndlessFooterCell.self,
            forCellWithReuseIdentifier: SubscriptionEndlessFooterCell.reuseID
        )
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        illustRefreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = illustRefreshControl
        view.addSubview(illustCollectionView)

        let pf = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] ip in
                guard let self, ip.section == 0, self.artworks.indices.contains(ip.item) else { return nil }
                return self.artworks[ip.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = pf
        illustCollectionView.prefetchDataSource = pf

        directDownloadHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: illustCollectionView) { [weak self] ip in
            guard let self, ip.section == 0, self.artworks.indices.contains(ip.item) else { return nil }
            return self.artworks[ip.item]
        }

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildNovelHost() {
        let root = SubscriptionNovelFeedSwiftUIView(
            state: novelState,
            onTapNovel: { [weak self] novel in
                guard let self else { return }
                let allowAI = (self.activeList?.filter.aiFilterType == 2)
                self.onOpenNovel?(novel, allowAI)
            },
            onTapAuthor: { [weak self] novel in self?.onOpenAuthor?(novel.user) },
            onTapSeries: { [weak self] sid in self?.onOpenNovelSeries?(sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.onToggleNovelBookmark?(novel, isPrivate) },
            onRefresh: { [weak self] in
                guard let self, let list = self.activeList else { return }
                await self.refreshAndAwaitSettlement(for: list)
            },
            onItemAppear: { [weak self] idx in
                self?.handleItemVisible(index: idx)
            },
            onScrollOffsetChanged: { [weak self] offsetPastTop in
                self?.handleScrollOffset(offsetPastTop)
            }
        )
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        novelHostController = host

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildOnboardingHost() {
        let root = SubscriptionDynamicOnboardingHostView(
            state: onboardingState,
            onOpenManager: {
                PixAPNavigationBus.navigate(.subscriptionLists)
            }
        )
        let host = UIHostingController(rootView: root)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        onboardingHostController = host

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildStatusViews() {
        // Initial first-screen endless spotlight progress bar
        preparingOverlay.translatesAutoresizingMaskIntoConstraints = false
        preparingOverlay.isUserInteractionEnabled = false
        preparingOverlay.isHidden = true
        view.addSubview(preparingOverlay)

        preparingProgressBar.translatesAutoresizingMaskIntoConstraints = false
        preparingLabel.translatesAutoresizingMaskIntoConstraints = false
        preparingLabel.font = .systemFont(ofSize: 13, weight: .medium)
        preparingLabel.textColor = .secondaryLabel
        preparingLabel.textAlignment = .center
        preparingLabel.text = l10n("subscription_preparing_content", fallback: "准备清单内容…")
        preparingOverlay.addSubview(preparingProgressBar)
        preparingOverlay.addSubview(preparingLabel)

        let topC = preparingOverlay.topAnchor.constraint(equalTo: view.topAnchor, constant: 156)
        preparingTopConstraint = topC

        NSLayoutConstraint.activate([
            topC,
            preparingOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            preparingOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            preparingProgressBar.topAnchor.constraint(equalTo: preparingOverlay.topAnchor),
            preparingProgressBar.leadingAnchor.constraint(equalTo: preparingOverlay.leadingAnchor),
            preparingProgressBar.trailingAnchor.constraint(equalTo: preparingOverlay.trailingAnchor),
            preparingProgressBar.heightAnchor.constraint(equalToConstant: 4),

            preparingLabel.topAnchor.constraint(equalTo: preparingProgressBar.bottomAnchor, constant: 10),
            preparingLabel.leadingAnchor.constraint(equalTo: preparingOverlay.leadingAnchor),
            preparingLabel.trailingAnchor.constraint(equalTo: preparingOverlay.trailingAnchor),
            preparingLabel.bottomAnchor.constraint(equalTo: preparingOverlay.bottomAnchor),
        ])

        // Empty list / zero results state
        emptyStateStack.axis = .vertical
        emptyStateStack.alignment = .center
        emptyStateStack.spacing = 10
        emptyStateStack.translatesAutoresizingMaskIntoConstraints = false
        emptyStateStack.isHidden = true
        view.addSubview(emptyStateStack)

        emptyKaomojiLabel.font = .systemFont(ofSize: 30, weight: .medium)
        emptyKaomojiLabel.textColor = .secondaryLabel
        emptyMessageLabel.font = .systemFont(ofSize: 14)
        emptyMessageLabel.textColor = .secondaryLabel
        emptyMessageLabel.textAlignment = .center
        emptyMessageLabel.numberOfLines = 0
        var btnCfg = UIButton.Configuration.bordered()
        btnCfg.cornerStyle = .capsule
        emptyActionButton.configuration = btnCfg
        emptyActionButton.addTarget(self, action: #selector(handleEditActiveList), for: .touchUpInside)

        [emptyKaomojiLabel, emptyMessageLabel, emptyActionButton].forEach {
            emptyStateStack.addArrangedSubview($0)
        }

        NSLayoutConstraint.activate([
            emptyStateStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateStack.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: 24),
            emptyStateStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func buildFloatingListSwitcher() {
        listBarContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(listBarContainer)

        listBarScrollView.showsHorizontalScrollIndicator = false
        listBarScrollView.showsVerticalScrollIndicator = false
        listBarScrollView.scrollsToTop = false
        listBarScrollView.alwaysBounceHorizontal = true
        listBarScrollView.clipsToBounds = false
        listBarScrollView.translatesAutoresizingMaskIntoConstraints = false
        listBarContainer.addSubview(listBarScrollView)

        listSegmentedControl.translatesAutoresizingMaskIntoConstraints = false
        listSegmentedControl.apportionsSegmentWidthsByContent = true
        listSegmentedControl.horizontalItemPadding = 14
        listSegmentedControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
        listSegmentedControl.addTarget(self, action: #selector(handleListSegmentChanged), for: .valueChanged)
        listBarScrollView.addSubview(listSegmentedControl)

        let topC = listBarContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 102)
        listBarTopConstraint = topC

        NSLayoutConstraint.activate([
            topC,
            listBarContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listBarContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            listBarContainer.heightAnchor.constraint(equalToConstant: 44),

            listBarScrollView.topAnchor.constraint(equalTo: listBarContainer.topAnchor),
            listBarScrollView.leadingAnchor.constraint(equalTo: listBarContainer.leadingAnchor),
            listBarScrollView.trailingAnchor.constraint(equalTo: listBarContainer.trailingAnchor),
            listBarScrollView.bottomAnchor.constraint(equalTo: listBarContainer.bottomAnchor),

            listSegmentedControl.topAnchor.constraint(equalTo: listBarScrollView.contentLayoutGuide.topAnchor, constant: 3),
            listSegmentedControl.bottomAnchor.constraint(equalTo: listBarScrollView.contentLayoutGuide.bottomAnchor, constant: -3),
            listSegmentedControl.leadingAnchor.constraint(equalTo: listBarScrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            listSegmentedControl.trailingAnchor.constraint(equalTo: listBarScrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            listSegmentedControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
        ])
    }

    private func registerObservers() {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: .pixapSubscriptionListsDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reloadListsFromStore(restartIfNeeded: true)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.selectedListId = nil
                    self.lastLoadedSignature = nil
                    self.illustBookmarkOverrides.removeAll()
                    self.novelBookmarkOverrides.removeAll()
                    self.displayedToEngineIndex.removeAll()
                    self.cancelEngine()
                    self.artworks = []
                    self.novelState.novels = []
                    self.currentSnapshot = nil
                    self.illustCollectionView.reloadData()
                    self.reloadListsFromStore(restartIfNeeded: self.isActiveTab)
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapMuteDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.invalidateAndReloadForPolicyChange()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapSettingsDidChange, object: nil, queue: .main) { [weak self] note in
                let cat = AppSettingsStore.changeCategory(from: note)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if cat.contains(.language) {
                        self.onboardingState.language = PixAPRuntime.shared.settings.language
                        self.onboardingState.revision &+= 1
                    }
                    self.reloadDisplayConfig()
                    if cat.requiresFeedRefetch {
                        self.invalidateAndReloadForPolicyChange()
                    }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapTranslationStateDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isViewLoaded else { return }
                    self.novelState.revision &+= 1
                    self.illustCollectionView.reloadData()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapTranslationCacheDidClear, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isViewLoaded else { return }
                    self.novelState.revision &+= 1
                    self.illustCollectionView.reloadData()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapNovelBookmarkDidChange, object: nil, queue: .main) { [weak self] note in
                guard let nid = note.userInfo?["novelId"] as? Int,
                      let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.novelBookmarkOverrides[nid] = bookmarked
                    for idx in self.novelState.novels.indices where self.novelState.novels[idx].id == nid {
                        self.novelState.novels[idx].isBookmarked = bookmarked
                    }
                    self.saveCurrentListToSessionCache()
                }
            }
        )
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))
    }

    private func invalidateAndReloadForPolicyChange() {
        SubscriptionFeedSessionCache.shared.clearAll()
        lastLoadedSignature = nil
        currentSnapshot = nil
        if isActiveTab, let list = activeList, !list.isEmptySources {
            startFeed(for: list, loadMode: .explicitRefresh)
        } else {
            cancelEngine()
            artworks = []
            displayedToEngineIndex = []
            novelState.novels = []
            illustCollectionView.reloadData()
            updateEmptyOrPreparingViews()
        }
    }

    @objc private func handleBookmarkDidChange(_ note: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        illustBookmarkOverrides[event.illustId] = event.isBookmarked
        if FeedBookmarkSyncTracker.patch(
            items: &artworks,
            id: event.illustId,
            isBookmarked: event.isBookmarked,
            collectionView: illustCollectionView,
            section: 0
        ) {
            activePager?.updateItems(artworks)
        }
    }

    // MARK: - Store & Layout Sync

    private var isSingleEmptyDefaultList: Bool {
        !isPreviewMode && lists.count == 1 && lists[0].isEmptySources
    }

    private func reloadListsFromStore(restartIfNeeded: Bool) {
        if let preview = fixedPreviewList {
            lists = [preview]
            selectedListId = preview.id
            updateVisibleContainers()
            return
        }
        let rt = PixAPRuntime.shared
        let loaded = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
        )) ?? []
        lists = loaded

        if let sel = selectedListId, !lists.contains(where: { $0.id == sel }) {
            selectedListId = lists.first?.id
        } else if selectedListId == nil {
            selectedListId = lists.first?.id
        }

        let titles = lists.map(\.name)
        let activeIdx = lists.firstIndex(where: { $0.id == selectedListId }) ?? 0
        listSegmentedControl.configure(titles: titles, selectedIndex: titles.isEmpty ? UISegmentedControl.noSegment : activeIdx)
        updateListBarHorizontalAlignment()
        updateVisibleContainers()

        guard isActiveTab, restartIfNeeded else { return }
        if isSingleEmptyDefaultList {
            cancelEngine()
            artworks = []
            novelState.novels = []
            currentSnapshot = nil
            lastLoadedSignature = nil
            illustCollectionView.reloadData()
            return
        }
        if let active = activeList {
            let sig = listContentSignature(active)
            if sig != lastLoadedSignature {
                startFeed(for: active, loadMode: .restoreOrLoad)
            }
        }
    }

    private func listContentSignature(_ list: SubscriptionList) -> SubscriptionListContentSignature {
        list.contentSignature
    }

    private func reloadDisplayConfig() {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        let next = NativeCoreService.shared.currentDisplayConfig(containerSize: size)
        let width = size?.width ?? 390
        config = next
        waterfallLayout.defaultColumns = max(1, next.columns)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: width)
        waterfallLayout.columnSpacing = spacing
        waterfallLayout.rowSpacing = spacing
        novelState.isWideLayout = width >= 680
        novelState.gridSpacing = spacing
        novelState.revision &+= 1
        if isViewLoaded {
            waterfallLayout.invalidateLayout()
            illustCollectionView.reloadData()
        }
    }

    private func applyInsets(deferSwiftUIState: Bool = false) {
        guard isViewLoaded else { return }
        let effectiveTop: CGFloat
        let effectiveBottom: CGFloat
        let effectiveLeading: CGFloat
        let effectiveTrailing: CGFloat
        if isPreviewMode {
            let isPadLayout = UIDevice.current.isPadOrMac(for: view.bounds.size)
            let side = PixAPLayoutTokens.pageSideInset(isPadLayout: isPadLayout)
            effectiveTop = view.safeAreaInsets.top
            effectiveBottom = view.safeAreaInsets.bottom + 12
            effectiveLeading = view.safeAreaInsets.left + side
            effectiveTrailing = view.safeAreaInsets.right + side
        } else {
            effectiveTop = topBarBottomInset
            effectiveBottom = bottomSafeInset
            effectiveLeading = horizontalLeadingInset
            effectiveTrailing = horizontalTrailingInset
        }
        let showSwitcher = !isPreviewMode && !isSingleEmptyDefaultList && !lists.isEmpty
        let switcherHeight: CGFloat = showSwitcher ? 54 : 0
        let nextListBarTop = effectiveTop + 6
        if let c = listBarTopConstraint, abs(c.constant - nextListBarTop) > 0.5 {
            c.constant = nextListBarTop
        }
        let nextPreparingTop = effectiveTop + switcherHeight + 24
        if let c = preparingTopConstraint, abs(c.constant - nextPreparingTop) > 0.5 {
            c.constant = nextPreparingTop
        }

        let topInset = effectiveTop + switcherHeight + (isPreviewMode ? 8 : 4)
        let illustInsets = UIEdgeInsets(top: topInset, left: 0, bottom: effectiveBottom + 16, right: 0)
        if illustCollectionView.contentInset != illustInsets {
            illustCollectionView.contentInset = illustInsets
            illustCollectionView.verticalScrollIndicatorInsets = illustInsets
        }
        let sec = UIEdgeInsets(top: 0, left: effectiveLeading, bottom: 12, right: effectiveTrailing)
        if waterfallLayout.sectionInsets != sec {
            waterfallLayout.sectionInsets = sec
            waterfallLayout.invalidateLayout()
        }

        let nextWide = view.bounds.width >= 680
        let novelChanged = abs(novelState.topInset - topInset) > 0.5
            || abs(novelState.bottomInset - effectiveBottom) > 0.5
            || abs(novelState.horizontalLeadingInset - effectiveLeading) > 0.5
            || abs(novelState.horizontalTrailingInset - effectiveTrailing) > 0.5
            || novelState.isWideLayout != nextWide
        let onboardingChanged = abs(onboardingState.topInset - effectiveTop) > 0.5
            || abs(onboardingState.bottomInset - effectiveBottom) > 0.5
            || abs(onboardingState.horizontalLeadingInset - effectiveLeading) > 0.5
            || abs(onboardingState.horizontalTrailingInset - effectiveTrailing) > 0.5

        if novelChanged || onboardingChanged {
            let applySwiftUIStates = { [weak self] in
                guard let self else { return }
                if abs(self.novelState.topInset - topInset) > 0.5 { self.novelState.topInset = topInset }
                if abs(self.novelState.bottomInset - effectiveBottom) > 0.5 { self.novelState.bottomInset = effectiveBottom }
                if abs(self.novelState.horizontalLeadingInset - effectiveLeading) > 0.5 { self.novelState.horizontalLeadingInset = effectiveLeading }
                if abs(self.novelState.horizontalTrailingInset - effectiveTrailing) > 0.5 { self.novelState.horizontalTrailingInset = effectiveTrailing }
                if self.novelState.isWideLayout != nextWide { self.novelState.isWideLayout = nextWide }

                if abs(self.onboardingState.topInset - effectiveTop) > 0.5 { self.onboardingState.topInset = effectiveTop }
                if abs(self.onboardingState.bottomInset - effectiveBottom) > 0.5 { self.onboardingState.bottomInset = effectiveBottom }
                if abs(self.onboardingState.horizontalLeadingInset - effectiveLeading) > 0.5 { self.onboardingState.horizontalLeadingInset = effectiveLeading }
                if abs(self.onboardingState.horizontalTrailingInset - effectiveTrailing) > 0.5 { self.onboardingState.horizontalTrailingInset = effectiveTrailing }
            }
            if deferSwiftUIState {
                DispatchQueue.main.async(execute: applySwiftUIStates)
            } else {
                applySwiftUIStates()
            }
        }
    }

    private func updateListBarHorizontalAlignment() {
        let isPadLayout = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let intrinsicW = listSegmentedControl.intrinsicContentSize.width + 32
        let availW = max(1, view.bounds.width)
        let targetInset: UIEdgeInsets
        if !isPadLayout && intrinsicW < availW {
            let pad = floor((availW - intrinsicW) * 0.5)
            targetInset = UIEdgeInsets(top: 0, left: pad, bottom: 0, right: pad)
        } else {
            let lead = max(0, horizontalLeadingInset - 16)
            targetInset = UIEdgeInsets(top: 0, left: lead, bottom: 0, right: horizontalTrailingInset)
        }
        if listBarScrollView.contentInset != targetInset {
            listBarScrollView.contentInset = targetInset
        }
    }

    private func updateVisibleContainers(deferSwiftUIState: Bool = false) {
        let onboarding = isSingleEmptyDefaultList
        onboardingHostController?.view.isHidden = !onboarding
        listBarContainer.isHidden = isPreviewMode || onboarding || lists.isEmpty

        let mode = activeList?.mode ?? .illust
        illustCollectionView.isHidden = onboarding || mode != .illust
        illustCollectionView.scrollsToTop = isActiveTab && !onboarding && mode == .illust
        novelHostController?.view.isHidden = onboarding || mode != .novel
        applyInsets(deferSwiftUIState: deferSwiftUIState)
        updateEmptyOrPreparingViews()
        onActiveScrollViewChanged?()
    }

    private func updateEmptyOrPreparingViews() {
        guard !isSingleEmptyDefaultList, let list = activeList else {
            preparingOverlay.isHidden = true
            preparingProgressBar.stopAnimating(animated: false)
            emptyStateStack.isHidden = true
            return
        }
        let isPreparingInitial = (currentSnapshot?.isPreparingContent ?? false) && artworks.isEmpty
        if isPreparingInitial && list.mode == .illust {
            preparingOverlay.isHidden = false
            preparingProgressBar.startAnimating()
        } else {
            preparingOverlay.isHidden = true
            preparingProgressBar.stopAnimating(animated: true)
        }

        if list.mode == .illust {
            if list.isEmptySources {
                emptyStateStack.isHidden = false
                emptyKaomojiLabel.text = list.emptyKaomoji
                emptyMessageLabel.text = l10n("subscription_preview_empty_sources", fallback: "暂未添加标签或作者")
                emptyActionButton.configuration?.title = l10n("edit", fallback: "编辑")
                emptyActionButton.isHidden = isPreviewMode
            } else if artworks.isEmpty && !isPreparingInitial {
                emptyStateStack.isHidden = false
                emptyKaomojiLabel.text = list.emptyKaomoji
                emptyMessageLabel.text = (currentSnapshot?.isRateLimited == true || cachedIsRateLimited)
                    ? l10n("subscription_rate_limited_hint", fallback: "请求过于频繁，请稍后再试")
                    : l10n("subscription_preview_no_results", fallback: "这里什么也没有喵")
                emptyActionButton.configuration?.title = l10n("edit", fallback: "编辑")
                emptyActionButton.isHidden = isPreviewMode
            } else {
                emptyStateStack.isHidden = true
            }
        } else {
            emptyStateStack.isHidden = true
        }
    }

    // MARK: - Feed Engine Lifecycle

    private func resumePendingRefreshContinuations(matchingGen gen: UInt64? = nil) {
        if let gen {
            let matching = pendingRefreshContinuations.filter { $0.gen == gen }
            pendingRefreshContinuations.removeAll { $0.gen == gen }
            for entry in matching {
                entry.cont.resume()
            }
        } else {
            let all = pendingRefreshContinuations
            pendingRefreshContinuations.removeAll()
            for entry in all {
                entry.cont.resume()
            }
        }
    }

    private func cancelEngine() {
        sessionGeneration &+= 1
        engine = nil
        cancellationBox.cancelAll()
        cachedRateLimitWakeTask?.cancel()
        cachedRateLimitWakeTask = nil
        aiFilterTasks.cancelAll()
        aiSubmittedIllustIDs.removeAll()
        aiSubmittedNovelIDs.removeAll()
        aiBlockedIllustIDs.removeAll()
        aiBlockedNovelIDs.removeAll()
        novelState.viewportTracker.reset()
        isLoadingMoreInFlight = false
        lastLoadMoreDisplayedCount = -1
        consecutiveZeroGrowthLoads = 0
        emptyFilterBackfillRemaining = 3
        resumePendingRefreshContinuations()
        if currentSnapshot?.isPreparingContent == true || (currentSnapshot?.itemCount ?? 0) == 0 {
            currentSnapshot = nil
            lastLoadedSignature = nil
        }
        illustRefreshControl.endRefreshing()
    }

    private func refreshAndAwaitSettlement(for list: SubscriptionList) async {
        guard !list.isEmptySources else { return }
        startFeed(for: list, loadMode: .explicitRefresh)
        let targetGen = sessionGeneration
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                if Task.isCancelled || self.sessionGeneration != targetGen || (self.currentSnapshot != nil && self.currentSnapshot?.isPreparingContent == false) {
                    cont.resume()
                    return
                }
                self.pendingRefreshContinuations.append((gen: targetGen, cont: cont))
            }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in
                self?.resumePendingRefreshContinuations(matchingGen: targetGen)
            }
        }
    }

    private func illustDiskSlot(for listId: UUID) -> String {
        "v3_sub_illust_\(listId.uuidString)"
    }

    private func novelDiskSlot(for listId: UUID) -> String {
        "v3_sub_novel_\(listId.uuidString)"
    }

    @discardableResult
    private func hydrateDiskSnapshotIfAvailable(for list: SubscriptionList, signature: SubscriptionListContentSignature) -> Bool {
        let allowAI = list.filter.aiFilterType == 2
        if list.mode == .illust {
            if let snap = NativeFeedDiskCache.load(
                SubIllustDiskSnapshot.self,
                slot: illustDiskSlot(for: list.id),
                reapplyContentFilter: true,
                allowAI: allowAI
            ), snap.signature == signature, !snap.artworks.isEmpty {
                artworks = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: snap.artworks)
                illustCollectionView.reloadData()
                return true
            }
        } else {
            if let snap = NativeFeedDiskCache.load(
                SubNovelDiskSnapshot.self,
                slot: novelDiskSlot(for: list.id),
                reapplyContentFilter: true,
                allowAI: allowAI
            ), snap.signature == signature, !snap.novels.isEmpty {
                // Replay full mute rules (author/tag/novel/keyword) BEFORE exposing novels to UI
                // so muted novels never briefly flash on screen, and commit only if fresh network
                // results have not already settled for this session generation.
                let rt = PixAPRuntime.shared
                let expectedGen = sessionGeneration
                let initialNovels = snap.novels
                Task { [weak self] in
                    let mute = await rt.makeMuteFilterSnapshot()
                    let filtered = initialNovels.filter { !mute.isMuted($0, allowAI: allowAI) }
                    await MainActor.run {
                        guard let self,
                              self.sessionGeneration == expectedGen,
                              self.novelState.novels.isEmpty,
                              self.currentSnapshot == nil || self.currentSnapshot?.isPreparingContent == true,
                              !filtered.isEmpty else { return }
                        let synced = NovelBookmarkSyncRegistry.shared.overlay(filtered, since: 0).map { item -> PixivNovel in
                            var patched = item
                            if let override = self.novelBookmarkOverrides[item.id] {
                                patched.isBookmarked = override
                            }
                            return patched
                        }
                        self.isShowingCachedSnapshot = true
                        self.novelState.novels = synced
                        self.novelState.isPreparingContent = false
                    }
                }
                return false
            }
        }
        return false
    }

    private func saveCurrentListToSessionCache() {
        guard let list = activeList, let sig = lastLoadedSignature else { return }
        let hasItems = (list.mode == .novel) ? !novelState.novels.isEmpty : !artworks.isEmpty
        guard hasItems else { return }
        let offsetY: CGFloat? = (list.mode == .illust && isViewLoaded)
            ? illustCollectionView.contentOffset.y
            : nil
        let rt = PixAPRuntime.shared
        SubscriptionFeedSessionCache.shared.store(
            accountKey: rt.activeAccountKey,
            isDemo: rt.settings.isDemoMode,
            listId: list.id,
            entry: SubscriptionFeedSessionCache.Entry(
                signature: sig,
                artworks: artworks,
                rawIllusts: rawLoadedIllusts,
                novels: novelState.novels,
                hasMore: currentSnapshot?.hasMore ?? cachedHasMore,
                isRateLimited: currentSnapshot?.isRateLimited ?? cachedIsRateLimited,
                rateLimitedUntil: currentSnapshot?.rateLimitedUntil ?? cachedRateLimitedUntil,
                scrollOffsetY: offsetY,
                savedAt: Date()
            )
        )
    }

    private func togglePreviewNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task {
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id,
                    bookmarked: target,
                    restrict: isPrivate ? "private" : "public",
                    expectedScope: expectedScope
                )
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .pixapNovelBookmarkDidChange,
                        object: nil,
                        userInfo: ["novelId": novel.id, "bookmarked": target, "restrict": isPrivate ? "private" : "public"]
                    )
                }
            } catch {
                await MainActor.run {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    private func startFeed(for list: SubscriptionList, loadMode: FeedLoadMode) {
        let rt = PixAPRuntime.shared
        let accountKey = rt.activeAccountKey
        let isDemo = rt.settings.isDemoMode
        let sig = listContentSignature(list)

        if loadMode == .restoreOrLoad {
            // Fast path 0: already showing this exact list with live data.
            let alreadyHasItems = (list.mode == .novel) ? !novelState.novels.isEmpty : !artworks.isEmpty
            if sig == lastLoadedSignature, (currentSnapshot != nil || alreadyHasItems) {
                return
            }

            // Fast path 1: fresh immutable session cache (shared across Dynamic <-> Preview <-> list switching).
            // Never shares a mutable `SubscriptionFeedEngine`; pagination lazily spawns a dedicated owned engine.
            if let cached = SubscriptionFeedSessionCache.shared.get(
                accountKey: accountKey,
                isDemo: isDemo,
                listId: list.id,
                signature: sig
            ) {
                let allowAI = list.filter.aiFilterType == 2
                let restoredArtworks = list.mode == .illust
                    ? NativeFeedDiskCache.reapplyLiveContentFilter(to: cached.artworks, allowAI: allowAI)
                    : cached.artworks
                let restoredNovels = list.mode == .novel
                    ? NovelContentFilter.filterDiscoveryNovels(cached.novels, allowAI: allowAI)
                    : cached.novels
                let hasCachedItems = (list.mode == .novel) ? !restoredNovels.isEmpty : !restoredArtworks.isEmpty
                if hasCachedItems {
                    lastLoadedSignature = sig
                    sessionGeneration &+= 1
                    let expectedGen = sessionGeneration
                    engine = nil
                    cancellationBox.cancelAll()
                    aiFilterTasks.cancelAll()
                    aiSubmittedIllustIDs.removeAll()
                    aiSubmittedNovelIDs.removeAll()
                    aiBlockedIllustIDs.removeAll()
                    aiBlockedNovelIDs.removeAll()
                    novelState.viewportTracker.reset()
                    isLoadingMoreInFlight = false
                    lastLoadMoreDisplayedCount = -1
                    consecutiveZeroGrowthLoads = 0
                    emptyFilterBackfillRemaining = 3
                    resumePendingRefreshContinuations()
                    isShowingCachedSnapshot = false
                    artworks = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: restoredArtworks)
                    let restoredArtIDs = Set(artworks.map(\.id))
                    rawLoadedIllusts = cached.rawIllusts.filter { restoredArtIDs.contains($0.id) }
                    displayedToEngineIndex = Array(0..<artworks.count)
                    currentSnapshot = nil
                    cachedHasMore = cached.hasMore
                    let now = Date()
                    if let until = cached.rateLimitedUntil, until > now {
                        cachedIsRateLimited = true
                        cachedRateLimitedUntil = until
                        scheduleCachedRateLimitWakeup(until: until, expectedGen: sessionGeneration)
                    } else {
                        cachedIsRateLimited = false
                        cachedRateLimitedUntil = nil
                        cachedRateLimitWakeTask?.cancel()
                        cachedRateLimitWakeTask = nil
                    }
                    illustCollectionView.reloadData()
                    if list.mode == .illust, let savedOffset = cached.scrollOffsetY {
                        illustCollectionView.layoutIfNeeded()
                        illustCollectionView.setContentOffset(CGPoint(x: 0, y: savedOffset), animated: false)
                    }
                    novelState.novels = NovelBookmarkSyncRegistry.shared.overlay(restoredNovels, since: 0).map { item -> PixivNovel in
                        var patched = item
                        if let override = novelBookmarkOverrides[item.id] {
                            patched.isBookmarked = override
                        }
                        return patched
                    }
                    novelState.allowAI = allowAI
                    novelState.emptyKaomoji = list.emptyKaomoji
                    novelState.isEmptySources = list.isEmptySources
                    novelState.isPreparingContent = false
                    novelState.isRateLimited = cachedIsRateLimited
                    novelState.hasMore = cached.hasMore
                    illustRefreshControl.endRefreshing()
                    updateEmptyOrPreparingViews()
                    if list.mode == .illust, !artworks.isEmpty {
                        if let task = SmartWorkAIFilterRunner.schedule(artworks: artworks) { [weak self] blockedIDs in
                            guard let self, self.sessionGeneration == expectedGen else { return }
                            let removed = ViewportSafeCollectionRemoval.apply(
                                blockedIDs: blockedIDs,
                                idOf: \.id,
                                section: 0,
                                currentItems: self.artworks,
                                collectionView: self.illustCollectionView,
                                waterfallLayout: self.waterfallLayout,
                                commitItems: { nextItems in
                                    self.artworks = nextItems
                                    let keep = Set(nextItems.map(\.id))
                                    self.rawLoadedIllusts.removeAll { !keep.contains($0.id) }
                                }
                            )
                            if !removed.isEmpty {
                                self.aiBlockedIllustIDs.formUnion(removed)
                                self.displayedToEngineIndex = Array(0..<self.artworks.count)
                                self.updateEmptyOrPreparingViews()
                                self.saveCurrentListToSessionCache()
                            }
                        } {
                            for item in artworks { aiSubmittedIllustIDs.insert(item.id) }
                            aiFilterTasks.track(task)
                        }
                    } else if list.mode == .novel, !novelState.novels.isEmpty {
                        if let task = SmartWorkAIFilterRunner.schedule(novels: novelState.novels) { [weak self] blockedIDs in
                            guard let self, self.sessionGeneration == expectedGen else { return }
                            let plan = self.novelState.viewportTracker.planRemoval(
                                blockedIDs: blockedIDs,
                                orderedIDs: self.novelState.novels.map(\.id)
                            )
                            let removable = plan.allRemovable
                            guard !removable.isEmpty else { return }
                            self.aiBlockedNovelIDs.formUnion(removable)
                            if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                                withAnimation(.easeInOut(duration: 0.24)) {
                                    self.novelState.novels.removeAll { removable.contains($0.id) }
                                }
                            } else {
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    self.novelState.novels.removeAll { removable.contains($0.id) }
                                }
                            }
                            self.displayedToEngineIndex = Array(0..<self.novelState.novels.count)
                            self.updateEmptyOrPreparingViews()
                            self.saveCurrentListToSessionCache()
                        } {
                            for item in novelState.novels { aiSubmittedNovelIDs.insert(item.id) }
                            aiFilterTasks.track(task)
                        }
                    }
                    if list.coverURLs.count < SubscriptionListLimits.maxCoverURLs {
                        let allowAI = list.filter.aiFilterType == 2
                        var candidates: [String] = []
                        var seen = Set<String>()
                        if list.mode == .illust {
                            for item in cached.rawIllusts {
                                guard rt.evaluateContentFilter(for: item, allowAI: allowAI) == .show else { continue }
                                let raw = item.imageUrls.squareMedium.isEmpty ? item.imageUrls.medium : item.imageUrls.squareMedium
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty, SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed), seen.insert(trimmed).inserted else { continue }
                                candidates.append(trimmed)
                                if candidates.count >= SubscriptionListLimits.maxCoverURLs { break }
                            }
                        } else {
                            for item in cached.novels {
                                guard NovelContentFilter.decision(for: item, allowAI: allowAI) == .show else { continue }
                                let raw = item.imageUrls.medium.isEmpty ? item.imageUrls.squareMedium : item.imageUrls.medium
                                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty, SubscriptionCreatorItem.isAllowedRemoteCoverURL(trimmed), seen.insert(trimmed).inserted else { continue }
                                candidates.append(trimmed)
                                if candidates.count >= SubscriptionListLimits.maxCoverURLs { break }
                            }
                        }
                        if !candidates.isEmpty {
                            let capturedStore = rt.subscriptionListStore
                            let capturedCoverEpoch = capturedStore.currentCoverEpoch()
                            let listId = list.id
                            let expectedSig = list.contentSignature
                            Task.detached(priority: .utility) {
                                _ = try? capturedStore.updateCoverURLsIfEligible(
                                    listId: listId,
                                    forAccountKey: accountKey,
                                    candidateURLs: candidates,
                                    expectedSignature: expectedSig,
                                    expectedCoverEpoch: capturedCoverEpoch
                                )
                            }
                        }
                    }
                    return
                }
            }
        }

        let keepExistingForRefresh = (loadMode == .explicitRefresh)
            && (sig == lastLoadedSignature)
            && ((list.mode == .novel && !novelState.novels.isEmpty) || (list.mode == .illust && !artworks.isEmpty))

        lastLoadedSignature = sig
        sessionGeneration &+= 1
        let expectedGen = sessionGeneration
        engine = nil
        cancellationBox.cancelAll()
        resumePendingRefreshContinuations()
        cachedRateLimitWakeTask?.cancel()
        cachedRateLimitWakeTask = nil
        aiFilterTasks.cancelAll()
        aiSubmittedIllustIDs.removeAll()
        aiSubmittedNovelIDs.removeAll()
        aiBlockedIllustIDs.removeAll()
        aiBlockedNovelIDs.removeAll()
        novelState.viewportTracker.reset()
        illustBookmarkOverrides.removeAll()
        novelBookmarkOverrides.removeAll()
        emptyFilterBackfillRemaining = 3
        isLoadingMoreInFlight = false
        lastLoadMoreDisplayedCount = -1
        consecutiveZeroGrowthLoads = 0
        currentSnapshot = nil
        cachedHasMore = false
        cachedIsRateLimited = false
        isExplicitRefreshSession = (loadMode == .explicitRefresh)

        if !keepExistingForRefresh {
            artworks = []
            rawLoadedIllusts = []
            displayedToEngineIndex = []
            novelState.novels = []
            illustCollectionView.reloadData()
        }

        novelState.allowAI = list.filter.aiFilterType == 2
        novelState.emptyKaomoji = list.emptyKaomoji
        novelState.isEmptySources = list.isEmptySources
        novelState.isRateLimited = false
        novelState.hasMore = false

        guard !list.isEmptySources else {
            isShowingCachedSnapshot = false
            novelState.isPreparingContent = false
            illustRefreshControl.endRefreshing()
            updateEmptyOrPreparingViews()
            return
        }

        // Fast path 2: disk snapshot cache (zero-blank cold start & instant list switch).
        var hydratedFromDisk = false
        if !keepExistingForRefresh {
            hydratedFromDisk = hydrateDiskSnapshotIfAvailable(for: list, signature: sig)
        }
        isShowingCachedSnapshot = keepExistingForRefresh || hydratedFromDisk
        novelState.isPreparingContent = !isShowingCachedSnapshot
        updateEmptyOrPreparingViews()

        let dataSource = PixivSubscriptionFeedDataSource(
            api: rt.api,
            accountKey: accountKey,
            isDemo: isDemo,
            bypassCache: loadMode == .explicitRefresh
        )
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)
        let capturedStore = rt.subscriptionListStore
        let capturedCoverEpoch = capturedStore.currentCoverEpoch()

        let task = Task { [weak self, weak newEngine] in
            guard let self, let newEngine else { return }
            let muteSnapshot = await rt.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self, weak newEngine] snap in
                Task { @MainActor [weak self, weak newEngine] in
                    guard let self, let newEngine, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch)
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.start(list: list, muteSnapshot: muteSnapshot)
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.applySnapshot(initial, list: list, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch)
        }
        cancellationBox.setStartTask(task)
    }

    /// Spawns a dedicated owned engine seeded with immutable cached items when the user scrolls
    /// to the bottom of a cache-restored list, preserving the viewed prefix without jumping.
    private func resumePaginationFromCachedItems(for list: SubscriptionList) {
        guard engine == nil, !list.isEmptySources else { return }
        let rt = PixAPRuntime.shared
        let accountKey = rt.activeAccountKey
        let isDemo = rt.settings.isDemoMode
        let capturedStore = rt.subscriptionListStore
        let capturedCoverEpoch = capturedStore.currentCoverEpoch()
        let expectedGen = sessionGeneration
        let seedIllusts = rawLoadedIllusts
        let seedNovels = novelState.novels

        let dataSource = PixivSubscriptionFeedDataSource(
            api: rt.api,
            accountKey: accountKey,
            isDemo: isDemo,
            bypassCache: false
        )
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)
        isShowingCachedSnapshot = true

        let task = Task { [weak self, weak newEngine] in
            guard let self, let newEngine else { return }
            let muteSnapshot = await rt.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self, weak newEngine] snap in
                Task { @MainActor [weak self, weak newEngine] in
                    guard let self, let newEngine, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch)
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.resumeFromCachedItems(
                list: list,
                muteSnapshot: muteSnapshot,
                cachedIllusts: seedIllusts,
                cachedNovels: seedNovels
            )
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.applySnapshot(initial, list: list, accountKey: accountKey, store: capturedStore, coverEpoch: capturedCoverEpoch)
        }
        cancellationBox.setStartTask(task)
    }

    private func applySnapshot(
        _ snap: SubscriptionFeedSnapshot,
        list: SubscriptionList,
        accountKey: String,
        store: SubscriptionListStore,
        coverEpoch: UInt64
    ) {
        // Snapshot the ACTUAL committed UICollectionView section counts BEFORE mutating `currentSnapshot`
        // or `artworks`, so Section 1 footer visibility changes can never desync `performBatchUpdates`.
        let priorSections = illustCollectionView.numberOfSections
        let priorItemCount = priorSections == 2 ? illustCollectionView.numberOfItems(inSection: 0) : -1
        let priorFooterCount = priorSections == 2 ? illustCollectionView.numberOfItems(inSection: 1) : -1

        currentSnapshot = snap
        cachedHasMore = snap.hasMore
        cachedIsRateLimited = snap.isRateLimited
        cachedRateLimitedUntil = snap.rateLimitedUntil
        cachedRateLimitWakeTask?.cancel()
        cachedRateLimitWakeTask = nil
        if !snap.isPreparingContent {
            illustRefreshControl.endRefreshing()
            resumePendingRefreshContinuations(matchingGen: sessionGeneration)
        }

        var indexMap: [Int] = []
        let displayedCount: Int

        if list.mode == .illust {
            let rt = PixAPRuntime.shared
            let allowAI = list.filter.aiFilterType == 2
            var mapped: [ArtworkCardItem] = []
            var keptRaw: [PixivIllust] = []
            mapped.reserveCapacity(snap.illusts.count)
            keptRaw.reserveCapacity(snap.illusts.count)
            indexMap.reserveCapacity(snap.illusts.count)
            for (engineIdx, item) in snap.illusts.enumerated() {
                guard !aiBlockedIllustIDs.contains(item.id) else { continue }
                let decision = rt.evaluateContentFilter(for: item, allowAI: allowAI)
                guard decision != .hide else { continue }
                let previewURL = item.feedPreviewURL(quality: rt.settings.feedPreviewQuality)
                let isDemoAsset = previewURL.hasPrefix("assets/demo/")
                let maskMode = decision == .show ? "show" : (decision == .mask ? "mask" : "replace")
                let resolvedBookmarked = illustBookmarkOverrides[item.id] ?? item.isBookmarked
                mapped.append(
                    ArtworkCardItem(
                        id: item.id,
                        title: item.title,
                        authorName: item.user.name,
                        authorId: item.user.id,
                        imagePath: isDemoAsset ? previewURL : nil,
                        imageUrl: isDemoAsset ? nil : previewURL,
                        width: max(1, item.width),
                        height: max(1, item.height),
                        pageCount: max(1, item.pageCount),
                        isBookmarked: resolvedBookmarked,
                        isAI: item.isAI,
                        isUgoira: item.isUgoira,
                        isMuted: item.isMuted,
                        isNsfw: item.xRestrict > 0 || item.isR18Only || item.isR18G,
                        tags: item.tags.map(\.name),
                        maskMode: maskMode,
                        totalBookmarks: item.totalBookmarks,
                        isManga: item.type == "manga",
                        isR18G: item.isR18G,
                        isSpoiler: item.isSpoiler,
                        caption: item.caption,
                        authorFollowed: item.user.isFollowed
                    )
                )
                keptRaw.append(item)
                indexMap.append(engineIdx)
            }
            // Keep cached items on screen while fresh wave is still preparing (or if rate-limited with 0 results).
            if mapped.isEmpty && isShowingCachedSnapshot && !artworks.isEmpty && (snap.isPreparingContent || snap.isRateLimited) {
                let targetFooterCount = shouldShowIllustFooter ? 1 : 0
                if priorFooterCount != targetFooterCount {
                    illustCollectionView.reloadData()
                }
                updateEmptyOrPreparingViews()
                return
            }
            if !mapped.isEmpty || !snap.isPreparingContent {
                isShowingCachedSnapshot = false
            }
            let oldArtworks = artworks
            displayedToEngineIndex = indexMap
            artworks = mapped
            rawLoadedIllusts = keptRaw
            displayedCount = mapped.count
            let newFooterCount = shouldShowIllustFooter ? 1 : 0

            // Prefix-preserving incremental append keeps already-displayed cells intact so their
            // images and in-flight AI title translations are never cancelled by subsequent waves.
            let isPureAppend = illustCollectionView.window != nil
                && priorSections == 2
                && priorItemCount == oldArtworks.count
                && !oldArtworks.isEmpty
                && mapped.count > oldArtworks.count
                && zip(oldArtworks, mapped).allSatisfy {
                    $0.id == $1.id && $0.isBookmarked == $1.isBookmarked && $0.maskMode == $1.maskMode
                }
            if isPureAppend {
                let inserted = (oldArtworks.count..<mapped.count).map { IndexPath(item: $0, section: 0) }
                illustCollectionView.performBatchUpdates {
                    illustCollectionView.insertItems(at: inserted)
                    if priorFooterCount == 0 && newFooterCount == 1 {
                        illustCollectionView.insertItems(at: [IndexPath(item: 0, section: 1)])
                    } else if priorFooterCount == 1 && newFooterCount == 0 {
                        illustCollectionView.deleteItems(at: [IndexPath(item: 0, section: 1)])
                    }
                }
            } else {
                illustCollectionView.reloadData()
            }
            for cell in illustCollectionView.visibleCells {
                (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
            }
            activePager?.updateItems(mapped)
            if !mapped.isEmpty {
                NativeFeedDiskCache.save(
                    SubIllustDiskSnapshot(signature: listContentSignature(list), artworks: Array(mapped.prefix(60))),
                    slot: illustDiskSlot(for: list.id)
                )
                saveCurrentListToSessionCache()
                let freshForAI = mapped.filter { !aiSubmittedIllustIDs.contains($0.id) && !aiBlockedIllustIDs.contains($0.id) }
                if !freshForAI.isEmpty {
                    let expectedGen = sessionGeneration
                    if let task = SmartWorkAIFilterRunner.schedule(artworks: freshForAI) { [weak self] blockedIDs in
                        guard let self, self.sessionGeneration == expectedGen else { return }
                        let previousArtworks = self.artworks
                        let removed = ViewportSafeCollectionRemoval.apply(
                            blockedIDs: blockedIDs,
                            idOf: \.id,
                            section: 0,
                            currentItems: previousArtworks,
                            collectionView: self.illustCollectionView,
                            waterfallLayout: self.waterfallLayout,
                            commitItems: { self.artworks = $0 }
                        )
                        if !removed.isEmpty {
                            self.aiBlockedIllustIDs.formUnion(removed)
                            self.rawLoadedIllusts.removeAll { removed.contains($0.id) }
                            if self.displayedToEngineIndex.count == previousArtworks.count {
                                var compacted: [Int] = []
                                compacted.reserveCapacity(self.artworks.count)
                                for (idx, item) in previousArtworks.enumerated() where !removed.contains(item.id) {
                                    compacted.append(self.displayedToEngineIndex[idx])
                                }
                                self.displayedToEngineIndex = compacted
                            } else if self.displayedToEngineIndex.count != self.artworks.count {
                                self.displayedToEngineIndex = Array(0..<self.artworks.count)
                            }
                            self.activePager?.updateItems(self.artworks)
                            self.updateEmptyOrPreparingViews()
                            self.saveCurrentListToSessionCache()
                        }
                    } {
                        for item in freshForAI { aiSubmittedIllustIDs.insert(item.id) }
                        aiFilterTasks.track(task)
                    }
                }
            }
        } else {
            let allowAI = list.filter.aiFilterType == 2
            var mappedNovels: [PixivNovel] = []
            mappedNovels.reserveCapacity(snap.novels.count)
            indexMap.reserveCapacity(snap.novels.count)
            for (engineIdx, novel) in snap.novels.enumerated() {
                guard !aiBlockedNovelIDs.contains(novel.id) else { continue }
                guard NovelContentFilter.decision(for: novel, allowAI: allowAI) != .hide else { continue }
                var patched = novel
                if let override = novelBookmarkOverrides[novel.id] {
                    patched.isBookmarked = override
                }
                mappedNovels.append(patched)
                indexMap.append(engineIdx)
            }
            if mappedNovels.isEmpty && isShowingCachedSnapshot && !novelState.novels.isEmpty && (snap.isPreparingContent || snap.isRateLimited) {
                novelState.isRateLimited = snap.isRateLimited
                return
            }
            if !mappedNovels.isEmpty || !snap.isPreparingContent {
                isShowingCachedSnapshot = false
            }
            displayedToEngineIndex = indexMap
            novelState.novels = mappedNovels
            displayedCount = mappedNovels.count
            novelState.isPreparingContent = snap.isPreparingContent
            novelState.isRateLimited = snap.isRateLimited
            novelState.hasMore = snap.hasMore
            if !mappedNovels.isEmpty {
                NativeFeedDiskCache.save(
                    SubNovelDiskSnapshot(signature: listContentSignature(list), novels: Array(mappedNovels.prefix(60))),
                    slot: novelDiskSlot(for: list.id)
                )
                saveCurrentListToSessionCache()
                let freshNovels = mappedNovels.filter { !aiSubmittedNovelIDs.contains($0.id) && !aiBlockedNovelIDs.contains($0.id) }
                if !freshNovels.isEmpty {
                    let expectedGen = sessionGeneration
                    if let task = SmartWorkAIFilterRunner.schedule(novels: freshNovels) { [weak self] blockedIDs in
                        guard let self, self.sessionGeneration == expectedGen else { return }
                        let previousNovels = self.novelState.novels
                        let orderedIDs = previousNovels.map(\.id)
                        let plan = self.novelState.viewportTracker.planRemoval(
                            blockedIDs: blockedIDs,
                            orderedIDs: orderedIDs
                        )
                        let removable = plan.allRemovable
                        guard !removable.isEmpty else { return }
                        self.aiBlockedNovelIDs.formUnion(removable)
                        if self.displayedToEngineIndex.count == previousNovels.count {
                            var compacted: [Int] = []
                            compacted.reserveCapacity(previousNovels.count - removable.count)
                            for (idx, item) in previousNovels.enumerated() where !removable.contains(item.id) {
                                compacted.append(self.displayedToEngineIndex[idx])
                            }
                            self.displayedToEngineIndex = compacted
                        }
                        if plan.shouldAnimate {
                            withAnimation(.easeInOut(duration: 0.24)) {
                                self.novelState.novels.removeAll { removable.contains($0.id) }
                            }
                        } else {
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                self.novelState.novels.removeAll { removable.contains($0.id) }
                            }
                        }
                        if self.displayedToEngineIndex.count != self.novelState.novels.count {
                            self.displayedToEngineIndex = Array(0..<self.novelState.novels.count)
                        }
                        self.updateEmptyOrPreparingViews()
                        self.saveCurrentListToSessionCache()
                    } {
                        for n in freshNovels { aiSubmittedNovelIDs.insert(n.id) }
                        aiFilterTasks.track(task)
                    }
                }
            }
        }

        if !snap.isPreparingContent {
            isLoadingMoreInFlight = false
        }
        if displayedCount > 0 {
            emptyFilterBackfillRemaining = 0
        } else if !snap.isPreparingContent,
                  !snap.isRateLimited,
                  snap.hasMore,
                  emptyFilterBackfillRemaining > 0,
                  let activeEngine = engine {
            let expectedGen = sessionGeneration
            Task { [weak self, weak activeEngine] in
                guard let self, let activeEngine, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                let nextSnap = await activeEngine.loadMore()
                if nextSnap.isPreparingContent, self.sessionGeneration == expectedGen, self.emptyFilterBackfillRemaining > 0 {
                    self.emptyFilterBackfillRemaining -= 1
                }
            }
        }

        updateEmptyOrPreparingViews()

        // Cautiously persist up to 4 safe cover URLs with signature version guard (never pollutes modified lists).
        let allowClearEmptyCovers = !snap.isPreparingContent && !snap.isRateLimited && snap.coverCandidateURLs.isEmpty
        if !snap.coverCandidateURLs.isEmpty || allowClearEmptyCovers {
            let listId = list.id
            let expectedSig = list.contentSignature
            let candidates = snap.coverCandidateURLs
            let forceCover = isExplicitRefreshSession && !snap.coverCandidateURLs.isEmpty
            Task.detached(priority: .utility) {
                _ = try? store.updateCoverURLsIfEligible(
                    listId: listId,
                    forAccountKey: accountKey,
                    candidateURLs: candidates,
                    expectedSignature: expectedSig,
                    expectedCoverEpoch: coverEpoch,
                    allowClearWhenEmpty: allowClearEmptyCovers,
                    force: forceCover
                )
            }
        }
    }

    private func handleItemVisible(index: Int) {
        let displayedCount = (activeList?.mode == .novel) ? novelState.novels.count : artworks.count
        guard displayedCount > 0 else { return }
        let threshold = max(0, displayedCount - 4)

        if let engine {
            let engineIndex = displayedToEngineIndex.indices.contains(index) ? displayedToEngineIndex[index] : index
            Task { [weak engine] in
                await engine?.markVisibleMaxIndex(engineIndex)
            }
            guard let snap = currentSnapshot, snap.hasMore, !snap.isPreparingContent, !snap.isRateLimited, !isLoadingMoreInFlight else { return }
            guard index >= threshold else { return }
            if displayedCount == lastLoadMoreDisplayedCount && consecutiveZeroGrowthLoads >= 2 {
                return
            }
            isLoadingMoreInFlight = true
            if displayedCount == lastLoadMoreDisplayedCount {
                consecutiveZeroGrowthLoads += 1
            } else {
                lastLoadMoreDisplayedCount = displayedCount
                consecutiveZeroGrowthLoads = 0
            }
            let expectedGen = sessionGeneration
            Task { [weak self, weak engine] in
                guard let self, let engine, self.sessionGeneration == expectedGen, self.engine === engine else { return }
                let nextSnap = await engine.loadMore()
                if !nextSnap.isPreparingContent, self.sessionGeneration == expectedGen {
                    self.isLoadingMoreInFlight = false
                }
            }
        } else if index >= threshold, !isLoadingMoreInFlight, cachedHasMore, let list = activeList {
            if cachedIsRateLimited {
                if let until = cachedRateLimitedUntil, until > Date() {
                    return
                }
                cachedIsRateLimited = false
                cachedRateLimitedUntil = nil
                novelState.isRateLimited = false
            }
            isLoadingMoreInFlight = true
            lastLoadMoreDisplayedCount = displayedCount
            consecutiveZeroGrowthLoads = 0
            // Cache-restored list reached bottom: lazily spin up a dedicated engine seeded with cached items.
            resumePaginationFromCachedItems(for: list)
        }
    }

    private func scheduleCachedRateLimitWakeup(until: Date, expectedGen: UInt64) {
        cachedRateLimitWakeTask?.cancel()
        let delay = max(0.05, until.timeIntervalSinceNow)
        cachedRateLimitWakeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.sessionGeneration == expectedGen else { return }
            self.cachedIsRateLimited = false
            self.cachedRateLimitedUntil = nil
            self.novelState.isRateLimited = false
            self.illustCollectionView.reloadData()
        }
    }

    // MARK: - Actions & Scroll Bar Visibility

    @objc private func handleListSegmentChanged() {
        let idx = listSegmentedControl.selectedSegmentIndex
        guard lists.indices.contains(idx) else { return }
        let next = lists[idx]
        guard next.id != selectedListId else {
            scrollToTop()
            return
        }
        saveCurrentListToSessionCache()
        selectedListId = next.id
        setListBarHidden(false, animated: true)
        if next.mode == .novel {
            novelState.scrollToTopToken &+= 1
        } else {
            let topOffset = CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top)
            illustCollectionView.setContentOffset(topOffset, animated: false)
        }
        updateVisibleContainers()
        startFeed(for: next, loadMode: .restoreOrLoad)
    }

    @objc private func handlePullToRefresh() {
        guard let list = activeList, !list.isEmptySources else {
            illustRefreshControl.endRefreshing()
            return
        }
        startFeed(for: list, loadMode: .explicitRefresh)
    }

    @objc private func handleEditActiveList() {
        guard !isPreviewMode, let list = activeList else { return }
        SubscriptionQuickAddMenuHelper.presentEditorSheet(forListId: list.id, from: self)
    }

    private func handleScrollOffset(_ offsetPastTop: CGFloat) {
        let delta = offsetPastTop - lastScrollOffsetY
        lastScrollOffsetY = offsetPastTop
        if offsetPastTop <= 18 {
            setListBarHidden(false, animated: true)
        } else if delta > 6 {
            setListBarHidden(true, animated: true)
        } else if delta < -4 {
            setListBarHidden(false, animated: true)
        }
    }

    private func setListBarHidden(_ hidden: Bool, animated: Bool) {
        guard listBarHiddenByScroll != hidden else { return }
        listBarHiddenByScroll = hidden
        let apply = {
            self.listBarContainer.alpha = hidden ? 0 : 1
            self.listBarContainer.transform = hidden ? CGAffineTransform(translationX: 0, y: -14) : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, animations: apply)
        } else {
            apply()
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate (Illust Waterfall)

    private var shouldShowIllustFooter: Bool {
        !artworks.isEmpty && (
            currentSnapshot?.isPreparingContent == true
                || currentSnapshot?.isRateLimited == true
                || cachedIsRateLimited
        )
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        2
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        section == 0 ? artworks.count : (shouldShowIllustFooter ? 1 : 0)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.section == 1 {
            guard let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: SubscriptionEndlessFooterCell.reuseID,
                for: indexPath
            ) as? SubscriptionEndlessFooterCell else {
                return UICollectionViewCell()
            }
            let preparingMore = (currentSnapshot?.isPreparingContent == true) && !artworks.isEmpty
            let rateLimited = (currentSnapshot?.isRateLimited == true || cachedIsRateLimited) && !artworks.isEmpty
            cell.configure(
                isPreparing: preparingMore,
                isRateLimited: rateLimited,
                preparingText: l10n("subscription_preparing_content", fallback: "准备清单内容…"),
                rateLimitedText: l10n("subscription_rate_limited_hint", fallback: "请求过于频繁，已自动放慢加载速度")
            )
            return cell
        }
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        ) as? ArtworkGridCell,
              artworks.indices.contains(indexPath.item) else {
            return UICollectionViewCell()
        }
        let item = artworks[indexPath.item]
        cell.configure(
            with: item,
            config: config,
            onToggleBookmark: { [weak self] in self?.toggleIllustBookmark(id: item.id) },
            onPrivateBookmark: { [weak self] in self?.toggleIllustBookmark(id: item.id, forcePrivate: true, showPrivateTip: true) }
        )
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath.section == 0 else { return }
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        handleItemVisible(index: indexPath.item)
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.section == 0,
              artworks.indices.contains(indexPath.item),
              presentedViewController == nil, !isBeingDismissed, transitionCoordinator == nil else { return }
        let pager = ArtworkPagerViewController(
            items: artworks,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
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

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === illustCollectionView else { return }
        handleScrollOffset(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        if indexPath.section == 1 {
            return 56
        }
        guard artworks.indices.contains(indexPath.item) else { return width * 1.25 }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        section == 1 ? 1 : max(1, config.columns)
    }

    func waterfallLayout(_ layout: WaterfallLayout, spansFullWidthInSection section: Int) -> Bool {
        section == 1
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window,
              let idx = artworks.firstIndex(where: { $0.id == id }),
              let cell = illustCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell else {
            return nil
        }
        return PixAPZoomTransitionValidator.validSourceView(cell.transitionImageView, in: win)
    }

    func requestMoreArtworksForPager() {
        if let engine, let snap = currentSnapshot, snap.hasMore, !snap.isPreparingContent, !snap.isRateLimited {
            Task { [weak engine] in
                _ = await engine?.loadMore()
            }
        } else if engine == nil, cachedHasMore, !cachedIsRateLimited, let list = activeList {
            resumePaginationFromCachedItems(for: list)
        }
    }

    // MARK: - Bookmark Sync

    private func toggleIllustBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return }
        let old = artworks[idx]
        let next = forcePrivate == true ? true : !old.isBookmarked
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let ticket = bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
        illustBookmarkOverrides[id] = next
        artworks[idx] = old.withBookmarked(next)
        let ip = IndexPath(item: idx, section: 0)
        (illustCollectionView.cellForItem(at: ip) as? ArtworkGridCell)?.updateBookmarked(next, animated: true)
        PixAPHaptics.impact(.light)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id,
                currentlyBookmarked: old.isBookmarked,
                forcePrivate: forcePrivate,
                expectedScope: scope
            )
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            self.illustBookmarkOverrides[id] = decision.targetState
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
            } else {
                _ = FeedBookmarkSyncTracker.patch(
                    items: &self.artworks,
                    id: id,
                    isBookmarked: decision.targetState,
                    collectionView: self.illustCollectionView,
                    section: 0
                )
                NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
            }
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }
}

// MARK: - Waterfall Footer with Spotlight-Style Endless Progress Bar

private final class SubscriptionEndlessFooterCell: UICollectionViewCell {
    static let reuseID = "SubscriptionEndlessFooterCell"

    private let progressBar = NonLinearHorizontalProgressBar(style: .spotlight)
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        contentView.addSubview(progressBar)
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            progressBar.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            progressBar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 28),
            progressBar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -28),
            progressBar.heightAnchor.constraint(equalToConstant: 4),

            label.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(isPreparing: Bool, isRateLimited: Bool, preparingText: String, rateLimitedText: String) {
        if isPreparing {
            progressBar.isHidden = false
            progressBar.startAnimating()
            label.text = preparingText
            label.textColor = .secondaryLabel
        } else if isRateLimited {
            progressBar.isHidden = true
            progressBar.stopAnimating(animated: false)
            label.text = rateLimitedText
            label.textColor = .systemOrange
        } else {
            progressBar.isHidden = true
            progressBar.stopAnimating(animated: false)
            label.text = nil
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        progressBar.stopAnimating(animated: false)
    }
}

// MARK: - SwiftUI Novel List View for Dynamic -> Subscriptions

private struct SubscriptionNovelFeedSwiftUIView: View {
    @ObservedObject var state: SubscriptionDynamicFeedController.NovelListStateModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRefresh: () async -> Void
    let onItemAppear: (Int) -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    private var lang: AppLanguage { PixAPRuntime.shared.settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = state.revision
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: max(0, state.topInset))
                        .id("sub_novel_top_anchor")

                    if state.isPreparingContent && state.novels.isEmpty {
                        VStack(spacing: 10) {
                            SpotlightEndlessProgressBarView(isAnimating: true)
                                .frame(height: 4)
                            Text(t("subscription_preparing_content", "准备清单内容…"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 28)
                        .padding(.top, 24)
                    } else if state.isEmptySources {
                        emptyPrompt(t("subscription_preview_empty_sources", "该清单暂未添加 Tag 或作者，请先编辑添加。"))
                    } else if state.novels.isEmpty {
                        emptyPrompt(
                            state.isRateLimited
                                ? t("subscription_rate_limited_hint", "请求过于频繁，请稍后再试")
                                : t("subscription_preview_no_results", "暂未找到符合当前筛选条件的作品")
                        )
                    } else {
                        let spacing = state.gridSpacing
                        let cols = state.isWideLayout
                            ? [GridItem(.flexible(), spacing: spacing, alignment: .top), GridItem(.flexible(), spacing: spacing, alignment: .top)]
                            : [GridItem(.flexible())]
                        LazyVGrid(columns: cols, spacing: spacing) {
                            ForEach(Array(state.novels.enumerated()), id: \.element.id) { idx, novel in
                                NovelCardRowView(
                                    novel: novel,
                                    allowAI: state.allowAI,
                                    isLargeCover: state.isWideLayout,
                                    zoomSourceGroup: "sub_feed_novel",
                                    onTap: { onTapNovel(novel) },
                                    onTapAuthor: { onTapAuthor(novel) },
                                    onTapSeries: onTapSeries,
                                    onToggleBookmark: { onToggleBookmark(novel, $0) }
                                )
                                .onAppear {
                                    state.viewportTracker.didAppear(novel.id)
                                    onItemAppear(idx)
                                }
                                .onDisappear {
                                    state.viewportTracker.didDisappear(novel.id)
                                }
                            }
                        }
                        .padding(.leading, state.horizontalLeadingInset)
                        .padding(.trailing, state.horizontalTrailingInset)

                        if state.isPreparingContent {
                            VStack(spacing: 8) {
                                SpotlightEndlessProgressBarView(isAnimating: true)
                                    .frame(height: 4)
                                Text(t("subscription_preparing_content", "准备清单内容…"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 16)
                        } else if state.isRateLimited {
                            Text(t("subscription_rate_limited_hint", "请求过于频繁，已自动放慢加载速度"))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.vertical, 14)
                        }
                    }
                }
                .padding(.bottom, max(20, state.bottomInset + 16))
            }
            .refreshable {
                await onRefresh()
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                onScrollOffsetChanged(newOffset)
            }
            .onChange(of: state.scrollToTopToken) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("sub_novel_top_anchor", anchor: .top)
                }
            }
        }
    }

    private func emptyPrompt(_ text: String) -> some View {
        VStack(spacing: 10) {
            Text(state.emptyKaomoji)
                .font(.system(size: 30, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
        .padding(.horizontal, 28)
    }
}

// MARK: - SwiftUI Empty Onboarding Host for Dynamic -> Subscriptions

private struct SubscriptionDynamicOnboardingHostView: View {
    @ObservedObject var state: SubscriptionDynamicFeedController.OnboardingHostStateModel
    let onOpenManager: () -> Void

    var body: some View {
        let _ = state.revision
        let btnTitle = PixAPL10n.text(
            "subscription_go_to_manager",
            language: state.language,
            fallback: "前往订阅清单"
        )
        GeometryReader { proxy in
            let safeHeight = max(0, proxy.size.height - state.topInset - state.bottomInset)
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 16)
                    SubscriptionDynamicEmptyHeroView(
                        language: state.language,
                        primaryActionTitle: btnTitle,
                        onPrimaryAction: onOpenManager
                    )
                    .frame(maxWidth: 460)
                    Spacer(minLength: 24)
                }
                .frame(maxWidth: .infinity, minHeight: safeHeight)
                .padding(.top, state.topInset)
                .padding(.bottom, state.bottomInset)
                .padding(.leading, state.horizontalLeadingInset)
                .padding(.trailing, state.horizontalTrailingInset)
            }
        }
    }
}
