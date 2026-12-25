import PixAPCore
import SwiftUI
import UIKit

// MARK: - Dynamic -> Subscriptions Native Dual-Mode Feed Controller (Illust Waterfall + Novel Grid)

@MainActor
final class SubscriptionDynamicFeedController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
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

    // Callbacks provided by parent UnifiedFeedViewController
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
    private var displayedToEngineIndex: [Int] = []
    private var illustBookmarkOverrides: [Int: Bool] = [:]
    private var novelBookmarkOverrides: [Int: Bool] = [:]
    private var emptyFilterBackfillRemaining = 0
    private var pendingRefreshContinuations: [(gen: UInt64, cont: CheckedContinuation<Void, Never>)] = []
    private var currentSnapshot: SubscriptionFeedSnapshot?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private var sessionGeneration: UInt64 = 0
    private var lastLoadedSignature: String?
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
        view.backgroundColor = .clear
        buildIllustCollectionView()
        buildNovelHost()
        buildOnboardingHost()
        buildStatusViews()
        buildFloatingListSwitcher()
        reloadDisplayConfig()
        registerObservers()
        reloadListsFromStore(restartIfNeeded: false)
        applyInsets()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
        updateListBarHorizontalAlignment()
    }

    // MARK: - Lifecycle Hooks Called by UnifiedFeedViewController

    func setActive(_ active: Bool) {
        guard isActiveTab != active else { return }
        isActiveTab = active
        if active {
            reloadDisplayConfig()
            reloadListsFromStore(restartIfNeeded: true)
            if engine == nil, let list = activeList, !list.isEmptySources {
                startFeed(for: list, force: true)
            }
        } else {
            artworkPrefetcher?.cancelAll()
            cancelEngine()
        }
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
            startFeed(for: list, force: force)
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
            onEditDefault: { [weak self] in
                guard let self, let first = self.lists.first else { return }
                SubscriptionQuickAddMenuHelper.presentEditorSheet(forListId: first.id, from: self)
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
                }
            }
        )
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))
    }

    private func invalidateAndReloadForPolicyChange() {
        lastLoadedSignature = nil
        currentSnapshot = nil
        if isActiveTab, let list = activeList, !list.isEmptySources {
            startFeed(for: list, force: true)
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
        lists.count == 1 && lists[0].isEmptySources
    }

    private func reloadListsFromStore(restartIfNeeded: Bool) {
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
                startFeed(for: active, force: true)
            }
        }
    }

    private func listContentSignature(_ list: SubscriptionList) -> String {
        let tagSig = list.tags.map(\.id).joined(separator: ",")
        let creatorSig = list.creators.map { String($0.userId) }.joined(separator: ",")
        let blockSig = list.blockedKeywords.joined(separator: ",")
        let reqSig = list.filter.mustIncludeKeywords.joined(separator: ",")
        return "\(list.id.uuidString)|\(list.mode.rawValue)|\(tagSig)|\(creatorSig)|\(blockSig)|\(reqSig)|\(list.filter.minBookmarks)|\(list.filter.aiFilterType)|\(list.filter.dateRange.rawValue)|\(list.filter.searchTarget)"
    }

    private func reloadDisplayConfig() {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size : view.window?.bounds.size
        let next = NativeCoreService.shared.currentDisplayConfig(containerSize: size)
        let isPadLayout = isViewLoaded ? UIDevice.current.isPadOrMac(for: view.bounds.size) : UIDevice.current.isPadOrMac
        let width = size?.width ?? 390
        config = next
        waterfallLayout.defaultColumns = max(1, next.columns)
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: width)
        waterfallLayout.columnSpacing = spacing
        waterfallLayout.rowSpacing = spacing
        novelState.isWideLayout = isPadLayout || width >= 680
        novelState.gridSpacing = spacing
        novelState.revision &+= 1
        if isViewLoaded {
            waterfallLayout.invalidateLayout()
            illustCollectionView.reloadData()
        }
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let showSwitcher = !isSingleEmptyDefaultList && !lists.isEmpty
        let switcherHeight: CGFloat = showSwitcher ? 54 : 0
        listBarTopConstraint?.constant = topBarBottomInset + 6
        preparingTopConstraint?.constant = topBarBottomInset + switcherHeight + 24

        let topInset = topBarBottomInset + switcherHeight + 4
        let illustInsets = UIEdgeInsets(top: topInset, left: 0, bottom: bottomSafeInset + 16, right: 0)
        if illustCollectionView.contentInset != illustInsets {
            illustCollectionView.contentInset = illustInsets
            illustCollectionView.verticalScrollIndicatorInsets = illustInsets
        }
        let sec = UIEdgeInsets(top: 0, left: horizontalLeadingInset, bottom: 12, right: horizontalTrailingInset)
        if waterfallLayout.sectionInsets != sec {
            waterfallLayout.sectionInsets = sec
            waterfallLayout.invalidateLayout()
        }

        if abs(novelState.topInset - topInset) > 0.5 { novelState.topInset = topInset }
        if abs(novelState.bottomInset - bottomSafeInset) > 0.5 { novelState.bottomInset = bottomSafeInset }
        if abs(novelState.horizontalLeadingInset - horizontalLeadingInset) > 0.5 { novelState.horizontalLeadingInset = horizontalLeadingInset }
        if abs(novelState.horizontalTrailingInset - horizontalTrailingInset) > 0.5 { novelState.horizontalTrailingInset = horizontalTrailingInset }
        novelState.isWideLayout = view.bounds.width >= 680

        if abs(onboardingState.topInset - topBarBottomInset) > 0.5 { onboardingState.topInset = topBarBottomInset }
        if abs(onboardingState.bottomInset - bottomSafeInset) > 0.5 { onboardingState.bottomInset = bottomSafeInset }
        if abs(onboardingState.horizontalLeadingInset - horizontalLeadingInset) > 0.5 { onboardingState.horizontalLeadingInset = horizontalLeadingInset }
        if abs(onboardingState.horizontalTrailingInset - horizontalTrailingInset) > 0.5 { onboardingState.horizontalTrailingInset = horizontalTrailingInset }
    }

    private func updateListBarHorizontalAlignment() {
        let isPadLayout = UIDevice.current.isPadOrMac(for: view.bounds.size)
        let intrinsicW = listSegmentedControl.intrinsicContentSize.width + 32
        let availW = max(1, view.bounds.width)
        if !isPadLayout && intrinsicW < availW {
            let pad = floor((availW - intrinsicW) * 0.5)
            listBarScrollView.contentInset = UIEdgeInsets(top: 0, left: pad, bottom: 0, right: pad)
        } else {
            let lead = max(0, horizontalLeadingInset - 16)
            listBarScrollView.contentInset = UIEdgeInsets(top: 0, left: lead, bottom: 0, right: horizontalTrailingInset)
        }
    }

    private func updateVisibleContainers() {
        let onboarding = isSingleEmptyDefaultList
        onboardingHostController?.view.isHidden = !onboarding
        listBarContainer.isHidden = onboarding || lists.isEmpty

        let mode = activeList?.mode ?? .illust
        illustCollectionView.isHidden = onboarding || mode != .illust
        novelHostController?.view.isHidden = onboarding || mode != .novel
        applyInsets()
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
                emptyMessageLabel.text = l10n("subscription_preview_empty_sources", fallback: "该清单暂未添加 Tag 或作者，请先编辑添加。")
                emptyActionButton.configuration?.title = l10n("subscription_edit_title", fallback: "编辑订阅清单")
                emptyActionButton.isHidden = false
            } else if artworks.isEmpty && !isPreparingInitial {
                emptyStateStack.isHidden = false
                emptyKaomojiLabel.text = list.emptyKaomoji
                emptyMessageLabel.text = (currentSnapshot?.isRateLimited == true)
                    ? l10n("subscription_rate_limited_hint", fallback: "请求过于频繁，请稍后再试")
                    : l10n("subscription_preview_no_results", fallback: "暂未找到符合当前筛选条件的作品")
                emptyActionButton.configuration?.title = l10n("subscription_edit_title", fallback: "编辑订阅清单")
                emptyActionButton.isHidden = false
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
        resumePendingRefreshContinuations()
        if currentSnapshot?.isPreparingContent == true || (currentSnapshot?.itemCount ?? 0) == 0 {
            currentSnapshot = nil
            lastLoadedSignature = nil
        }
        illustRefreshControl.endRefreshing()
    }

    private func refreshAndAwaitSettlement(for list: SubscriptionList) async {
        guard !list.isEmptySources else { return }
        startFeed(for: list, force: true)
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

    private func startFeed(for list: SubscriptionList, force: Bool) {
        let sig = listContentSignature(list)
        if !force, sig == lastLoadedSignature, currentSnapshot != nil, engine != nil {
            return
        }
        lastLoadedSignature = sig
        sessionGeneration &+= 1
        let expectedGen = sessionGeneration
        engine = nil
        cancellationBox.cancelAll()
        resumePendingRefreshContinuations()
        artworks = []
        displayedToEngineIndex = []
        illustBookmarkOverrides.removeAll()
        novelBookmarkOverrides.removeAll()
        emptyFilterBackfillRemaining = 3
        currentSnapshot = nil
        illustCollectionView.reloadData()

        novelState.novels = []
        novelState.allowAI = list.filter.aiFilterType == 2
        novelState.emptyKaomoji = list.emptyKaomoji
        novelState.isEmptySources = list.isEmptySources
        novelState.isPreparingContent = !list.isEmptySources
        novelState.isRateLimited = false
        novelState.hasMore = false

        guard !list.isEmptySources else {
            illustRefreshControl.endRefreshing()
            updateEmptyOrPreparingViews()
            return
        }

        let rt = PixAPRuntime.shared
        let dataSource = PixivSubscriptionFeedDataSource(api: rt.api)
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)
        let accountKey = rt.activeAccountKey

        let task = Task { [weak self] in
            guard let self else { return }
            let muteSnapshot = await rt.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, accountKey: accountKey)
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
            self.applySnapshot(initial, list: list, accountKey: accountKey)
        }
        cancellationBox.setStartTask(task)
    }

    private func applySnapshot(_ snap: SubscriptionFeedSnapshot, list: SubscriptionList, accountKey: String) {
        currentSnapshot = snap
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
            mapped.reserveCapacity(snap.illusts.count)
            indexMap.reserveCapacity(snap.illusts.count)
            for (engineIdx, item) in snap.illusts.enumerated() {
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
                        isSpoiler: item.isSpoiler
                    )
                )
                indexMap.append(engineIdx)
            }
            displayedToEngineIndex = indexMap
            artworks = mapped
            displayedCount = mapped.count
            illustCollectionView.reloadData()
            activePager?.updateItems(mapped)
        } else {
            let allowAI = list.filter.aiFilterType == 2
            var mappedNovels: [PixivNovel] = []
            mappedNovels.reserveCapacity(snap.novels.count)
            indexMap.reserveCapacity(snap.novels.count)
            for (engineIdx, novel) in snap.novels.enumerated() {
                guard NovelContentFilter.decision(for: novel, allowAI: allowAI) != .hide else { continue }
                var patched = novel
                if let override = novelBookmarkOverrides[novel.id] {
                    patched.isBookmarked = override
                }
                mappedNovels.append(patched)
                indexMap.append(engineIdx)
            }
            displayedToEngineIndex = indexMap
            novelState.novels = mappedNovels
            displayedCount = mappedNovels.count
            novelState.isPreparingContent = snap.isPreparingContent
            novelState.isRateLimited = snap.isRateLimited
            novelState.hasMore = snap.hasMore
        }

        if displayedCount > 0 {
            emptyFilterBackfillRemaining = 0
        } else if !snap.isPreparingContent,
                  !snap.isRateLimited,
                  snap.hasMore,
                  emptyFilterBackfillRemaining > 0,
                  let activeEngine = engine {
            emptyFilterBackfillRemaining -= 1
            let expectedGen = sessionGeneration
            Task { [weak self] in
                guard let self, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                _ = await activeEngine.loadMore()
            }
        }

        updateEmptyOrPreparingViews()

        // Cautiously persist up to 4 safe cover URLs for the square collage card.
        if !snap.coverCandidateURLs.isEmpty {
            let listId = list.id
            let candidates = snap.coverCandidateURLs
            Task.detached(priority: .utility) {
                _ = try? PixAPRuntime.shared.subscriptionListStore.updateCoverURLsIfEligible(
                    listId: listId,
                    forAccountKey: accountKey,
                    candidateURLs: candidates
                )
            }
        }
    }

    private func handleItemVisible(index: Int) {
        guard let engine else { return }
        let engineIndex = displayedToEngineIndex.indices.contains(index) ? displayedToEngineIndex[index] : index
        Task {
            await engine.markVisibleMaxIndex(engineIndex)
        }
        guard let snap = currentSnapshot, snap.hasMore, !snap.isPreparingContent, !snap.isRateLimited else { return }
        let displayedCount = (activeList?.mode == .novel) ? novelState.novels.count : artworks.count
        let threshold = max(0, displayedCount - 6)
        if index >= threshold {
            Task {
                _ = await engine.loadMore()
            }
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
        selectedListId = next.id
        setListBarHidden(false, animated: true)
        if next.mode == .novel {
            novelState.scrollToTopToken &+= 1
        } else {
            let topOffset = CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top)
            illustCollectionView.setContentOffset(topOffset, animated: false)
        }
        updateVisibleContainers()
        startFeed(for: next, force: true)
    }

    @objc private func handlePullToRefresh() {
        guard let list = activeList, !list.isEmptySources else {
            illustRefreshControl.endRefreshing()
            return
        }
        startFeed(for: list, force: true)
    }

    @objc private func handleEditActiveList() {
        guard let list = activeList else { return }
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
        !artworks.isEmpty && (currentSnapshot?.isPreparingContent == true || currentSnapshot?.isRateLimited == true)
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
            let rateLimited = (currentSnapshot?.isRateLimited == true) && !artworks.isEmpty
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
        guard let engine, let snap = currentSnapshot, snap.hasMore, !snap.isPreparingContent, !snap.isRateLimited else { return }
        Task {
            _ = await engine.loadMore()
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
                                    onItemAppear(idx)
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
    let onEditDefault: () -> Void

    var body: some View {
        let _ = state.revision
        ScrollView {
            SubscriptionEmptyOnboardingCard(
                language: state.language,
                onPrimaryAction: onEditDefault
            )
            .padding(.top, state.topInset + 16)
            .padding(.bottom, state.bottomInset + 20)
            .padding(.leading, state.horizontalLeadingInset)
            .padding(.trailing, state.horizontalTrailingInset)
        }
    }
}
