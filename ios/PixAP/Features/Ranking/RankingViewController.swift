import Foundation
import PixAPCore
import UIKit

/// Pure-Swift native ranking feed powered directly by `PixAPCore` (`NativeCoreService.shared`).
/// Renders the shared waterfall layout and single-layer Liquid Glass header (`RankingHeaderBar`).
/// ZERO `Flutter` dependency.
final class RankingViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    // MARK: - Snapshot payload (for instant 0ms disk cache hydration)

    private struct FeedPayload: Codable, Sendable, FeedSnapshotFilterable {
        let titles: [String]
        let selectedIndex: Int
        let dateMenuTitle: String
        let editModesMenuTitle: String
        let allModeKeys: [String]?
        let allModeTitles: [String]?
        let activeModeKeys: [String]?
        var artworks: [ArtworkCardItem]
        let config: FeedDisplayConfig

        mutating func reapplyLiveContentFilter(allowAI: Bool) {
            artworks = NativeFeedDiskCache.reapplyLiveContentFilter(to: artworks, allowAI: allowAI)
        }
    }

    // MARK: - State

    private weak var activePager: ArtworkPagerViewController?
    private var artworkPrefetcher: ArtworkFeedPrefetcher?
    private var directDownloadLongPressHandler: ArtworkCardDirectDownloadLongPressHandler?
    private var subTabSwipeCoordinator: SubTabHorizontalSwipeCoordinator?
    private var bookmarkSync = FeedBookmarkSyncTracker()
    private var modeCache = FeedPageSessionCache()

    private let headerBar = RankingHeaderBar()
    private let waterfallLayout = WaterfallLayout()
    private let refreshControl = UIRefreshControl()
    private lazy var collectionView = UICollectionView(
        frame: .zero,
        collectionViewLayout: waterfallLayout
    )
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyStateLabel = UILabel()
    private let errorStateView = NativeErrorStateView()
    private let guestContainer = UIStackView()
    private let guestTitleLabel = UILabel()
    private let guestSubtitleLabel = UILabel()
    private let guestLoginButton = UIButton(type: .system)

    private var loggedIn = true
    private var items: [ArtworkCardItem] = []
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var allModeKeys: [String] = []
    private var allModeTitles: [String] = []
    private var activeModeKeys: [String] = []
    private var selectedModeIndex = 0
    private var selectedDate: Date?
    private var nextUrl: String?
    private var isFetching = false
    private var fetchGeneration = 0
    private var editModesTitle = "重选榜单"
    private var loadMoreArmed = true
    private var lastSyncedBoundsSize: CGSize = .zero
    private(set) var hasContent = false
    var onContentReady: (() -> Void)?
    var onRequestLogin: (() -> Void)?

    /// Extra leading space reserved by the floating iPad navigation rail.
    ///
    /// The header bar is pinned to the safe-area guide, which already absorbs
    /// this inset, so `leadingContentInset` is deliberately kept at zero: adding
    /// the rail again would double-indent the capsule on iPad.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            headerBar.leadingContentInset = 0
            if isViewLoaded {
                applyRailLayoutInsets()
            }
        }
    }

    private func applyRailLayoutInsets() {
        guard isViewLoaded else { return }
        let pad = UIDevice.current.isPadOrMac
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = pad ? 14 : 10
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets
        // `railInset` is already reflected in `additionalSafeAreaInsets.left` and measured
        // from the physical screen edge, so avoid double-counting it on iPad.
        let systemLeft = max(0, safe.left - additional.left)
        let systemRight = max(0, safe.right - additional.right)
        let leftInset = side + max(systemLeft, additional.left)
        let rightInset = side + systemRight
        let targetInsets = UIEdgeInsets(top: 10, left: leftInset, bottom: 16, right: rightInset)
        if waterfallLayout.columnSpacing != spacing
            || waterfallLayout.rowSpacing != spacing
            || waterfallLayout.sectionInsets != targetInsets {
            waterfallLayout.columnSpacing = spacing
            waterfallLayout.rowSpacing = spacing
            waterfallLayout.sectionInsets = targetInsets
            waterfallLayout.invalidateLayout()
        }
    }

    // MARK: - Init

    init() {
        super.init(nibName: nil, bundle: nil)
        syncModeCatalogFromSettings()
        restoreSnapshotIfAvailable()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init()")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle

    private var pendingTranslationReload = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        view.accessibilityIdentifier = "ranking-feed"
        config = liveDisplayConfig()
        buildCollectionView()
        buildStatusViews()
        buildHeaderBar()
        syncModeCatalogFromSettings()
        refreshHeaderChrome()
        if let pending = cachedInitialPayload {
            cachedInitialPayload = nil
            apply(pending, fromCache: true)
        }
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(collectionView: collectionView) { [weak self] indexPath in
            guard let self, self.items.indices.contains(indexPath.item) else { return nil }
            return self.items[indexPath.item]
        }
        // 用户决策：排行榜相邻榜单默认支持左右滑动切换（不设开关），边缘返回与顶部横向胶囊栏严格优先让位。
        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            isEnabled: { [weak self] in (self?.loggedIn ?? false) && (self?.activeModeKeys.count ?? 0) > 1 },
            canStep: { [weak self] delta in self.map { $0.activeModeKeys.indices.contains($0.selectedModeIndex + delta) } ?? false },
            onStep: { [weak self] delta in
                self?.switchMode(to: (self?.selectedModeIndex ?? 0) + delta, animatedHeader: true)
            },
            contentViewProvider: { [weak self] in self?.collectionView },
            segmentedControlsProvider: { [weak self] in self.map { [$0.headerBar.swipeSegmentedControl] } ?? [] }
        )
        fetchRanking(reset: true)
    }

    private var pendingCoreRefetch = false

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            pendingTranslationReload = false
            syncModeCatalogFromSettings()
            refreshHeaderChrome()
            fetchRanking(reset: true)
        } else if pendingTranslationReload {
            pendingTranslationReload = false
            collectionView.reloadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        artworkPrefetcher?.cancelAll()
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.contains(.rankingModes) {
                let prevKey = activeModeKeys.indices.contains(selectedModeIndex) ? activeModeKeys[selectedModeIndex] : nil
                syncModeCatalogFromSettings()
                refreshHeaderChrome()
                let nextKey = activeModeKeys.indices.contains(selectedModeIndex) ? activeModeKeys[selectedModeIndex] : nil
                if prevKey != nextKey {
                    if isPixAPActivelyVisible {
                        fetchRanking(reset: true)
                    } else {
                        pendingCoreRefetch = true
                    }
                }
                if !category.requiresFeedRefetch { return }
            }
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = liveDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                if isPixAPActivelyVisible {
                    collectionView.reloadData()
                } else {
                    pendingTranslationReload = true
                }
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        if notification.name == .pixapMuteDidChange { modeCache.clear() }
        if notification.name == .pixapAccountDidChange {
            artworkPrefetcher?.cancelAll(); modeCache.clear(); fetchGeneration += 1; items = []; nextUrl = nil
            collectionView.reloadData(); syncModeCatalogFromSettings()
            refreshHeaderChrome()
            updateGuestCopy()
            if view.window != nil {
                pendingCoreRefetch = false
                fetchRanking(reset: true)
            } else {
                pendingCoreRefetch = true
            }
            return
        }
        syncModeCatalogFromSettings()
        refreshHeaderChrome()
        updateGuestCopy()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetchRanking(reset: true)
        } else {
            pendingCoreRefetch = true
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            collectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    private var cachedInitialPayload: FeedPayload?

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyRailLayoutInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let currentSize = view.bounds.size
        if currentSize.width > 1, currentSize.height > 1, currentSize != lastSyncedBoundsSize {
            lastSyncedBoundsSize = currentSize
            let live = liveDisplayConfig()
            if live.columns != waterfallLayout.defaultColumns || live.columns != config.columns {
                config = live
                waterfallLayout.defaultColumns = max(1, live.columns)
                waterfallLayout.invalidateLayout()
            }
        }
        applyRailLayoutInsets()
    }

    private func liveDisplayConfig() -> FeedDisplayConfig {
        let size = (isViewLoaded && view.bounds.width > 1 && view.bounds.height > 1)
            ? view.bounds.size
            : view.window?.bounds.size
        return NativeCoreService.shared.currentDisplayConfig(containerSize: size)
    }

    // 用户决策：排行磁盘快照恢复仅用于冷启防白屏，严禁覆盖当前语言实时生成的菜单标题与配置。
    private func restoreSnapshotIfAvailable() {
        guard let payload = NativeFeedDiskCache.load(FeedPayload.self, slot: "ranking"),
              !payload.artworks.isEmpty else {
            return
        }
        items = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(on: payload.artworks)
        config = liveDisplayConfig()
        hasContent = true
        cachedInitialPayload = payload
    }

    private func buildCollectionView() {
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = max(1, config.columns)
        applyRailLayoutInsets()

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .automatic
        collectionView.dataSource = self
        collectionView.delegate = self
        let prefetcher = ArtworkFeedPrefetcher(
            itemProvider: { [weak self] indexPath in
                guard let self, self.items.indices.contains(indexPath.item) else { return nil }
                return self.items[indexPath.item]
            },
            nsfwModeProvider: { [weak self] in self?.config.effectiveNsfwMode ?? "mask" },
            columnsProvider: { [weak self] in self?.config.columns ?? 2 }
        )
        artworkPrefetcher = prefetcher
        collectionView.prefetchDataSource = prefetcher
        collectionView.register(
            ArtworkGridCell.self,
            forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier
        )
        // Leave room for the floating header while letting cards slide beneath it.
        collectionView.contentInset.top = RankingHeaderBar.preferredHeight + 4

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.topEdgeEffect.style = .soft
        collectionView.bottomEdgeEffect.style = .soft
        setContentScrollView(collectionView, for: .all)

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true; loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        let bg = UIView(); bg.backgroundColor = .clear; bg.addSubview(loadingIndicator); collectionView.backgroundView = bg
        NSLayoutConstraint.activate([loadingIndicator.centerXAnchor.constraint(equalTo: bg.centerXAnchor), loadingIndicator.centerYAnchor.constraint(equalTo: bg.centerYAnchor)])

        emptyStateLabel.font = .systemFont(ofSize: 15, weight: .medium)
        emptyStateLabel.textColor = .secondaryLabel
        emptyStateLabel.textAlignment = .center
        emptyStateLabel.numberOfLines = 0
        emptyStateLabel.isHidden = true
        emptyStateLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyStateLabel)

        // 用户决策：排行榜界面未登录状态下提示登录而非显示加载错误，样式与速览界面保持一致。
        let guestIcon = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.exclamationmark"))
        guestIcon.tintColor = .secondaryLabel
        guestIcon.contentMode = .scaleAspectFit
        guestIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .light)

        guestTitleLabel.font = .systemFont(ofSize: 18, weight: .semibold)
        guestTitleLabel.textColor = .label
        guestTitleLabel.textAlignment = .center

        guestSubtitleLabel.font = .systemFont(ofSize: 14)
        guestSubtitleLabel.textColor = .secondaryLabel
        guestSubtitleLabel.textAlignment = .center
        guestSubtitleLabel.numberOfLines = 0

        guestLoginButton.addTarget(self, action: #selector(handleLoginTap), for: .touchUpInside)
        guestLoginButton.accessibilityIdentifier = "ranking-guest-login-button"

        guestContainer.axis = .vertical
        guestContainer.alignment = .center
        guestContainer.spacing = 12
        guestContainer.isHidden = true
        guestContainer.translatesAutoresizingMaskIntoConstraints = false
        guestContainer.accessibilityIdentifier = "ranking-guest-prompt"
        guestContainer.addArrangedSubview(guestIcon)
        guestContainer.addArrangedSubview(guestTitleLabel)
        guestContainer.addArrangedSubview(guestSubtitleLabel)
        guestContainer.setCustomSpacing(20, after: guestSubtitleLabel)
        guestContainer.addArrangedSubview(guestLoginButton)
        view.addSubview(guestContainer)

        updateGuestCopy()

        view.addSubview(errorStateView)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            emptyStateLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyStateLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyStateLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyStateLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            guestContainer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            guestContainer.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            guestContainer.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            guestContainer.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: RankingHeaderBar.preferredHeight),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func updateGuestCopy() {
        let lang = PixAPRuntime.shared.settings.language
        guestTitleLabel.text = PixAPL10n.text("ranking_guest_title", language: lang, fallback: "登录后查看排行榜")
        guestSubtitleLabel.text = PixAPL10n.text(
            "ranking_guest_subtitle",
            language: lang,
            fallback: "登录 Pixiv 账号即可浏览每日、每周与各类热门榜单"
        )
        var loginCfg = UIButton.Configuration.prominentGlass()
        loginCfg.cornerStyle = .capsule
        loginCfg.title = PixAPL10n.text("quick_view_login_button", language: lang, fallback: "登录 Pixiv")
        loginCfg.image = UIImage(systemName: "person.fill")
        loginCfg.imagePadding = 8
        loginCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)
        guestLoginButton.configuration = loginCfg
        emptyStateLabel.text = PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵")
    }

    private func updateEmptyState() {
        let shouldShowEmpty = loggedIn && !isFetching && items.isEmpty && errorStateView.isHidden
        if shouldShowEmpty {
            let lang = PixAPRuntime.shared.settings.language
            emptyStateLabel.text = PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵")
        }
        emptyStateLabel.isHidden = !shouldShowEmpty
    }

    private func updateLoginVisibility() {
        headerBar.isHidden = !loggedIn
        collectionView.isHidden = !loggedIn
        guestContainer.isHidden = loggedIn
        if !loggedIn {
            errorStateView.hide()
            emptyStateLabel.isHidden = true
            loadingIndicator.stopAnimating()
            refreshControl.endRefreshing()
        } else {
            updateEmptyState()
        }
    }

    @objc private func handleLoginTap() {
        if let onRequestLogin {
            onRequestLogin()
        } else {
            PixAPNavigationBus.navigate(.login)
        }
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        artworkPrefetcher?.cancelAll(); modeCache.clear(); bookmarkSync.reset()
        pendingCoreRefetch = false; syncModeCatalogFromSettings()
        refreshHeaderChrome(); updateGuestCopy(); fetchRanking(reset: true)
    }

    private func buildHeaderBar() {
        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.accessibilityIdentifier = "ranking-header"
        headerBar.onSelectIndex = { [weak self] index in self?.switchMode(to: index, animatedHeader: false) }
        headerBar.onPickDate = { [weak self] in
            self?.presentDatePicker()
        }
        headerBar.onResetDate = { [weak self] in
            self?.resetToLatestDate()
        }
        headerBar.onEditModes = { [weak self] in
            self?.presentModeEditor()
        }

        view.addSubview(headerBar)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerBar.topAnchor.constraint(equalTo: safe.topAnchor),
            headerBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            headerBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            headerBar.heightAnchor.constraint(equalToConstant: RankingHeaderBar.preferredHeight)
        ])
    }

    // MARK: - Mode & Date Helpers

    private func syncModeCatalogFromSettings() {
        let runtime = PixAPRuntime.shared
        let lang = runtime.settings.language
        let keys = runtime.isDemoMode ? AppSettingsStore.demoRankingModeKeys : AppSettingsStore.allRankingModeKeys
        allModeKeys = keys
        allModeTitles = keys.map { PixAPL10n.rankingModeTitle(key: $0, language: lang, isDemoMode: runtime.isDemoMode) }

        let saved = runtime.settings.rankingModeList.filter { keys.contains($0) }
        activeModeKeys = saved.isEmpty ? keys : saved
        if !activeModeKeys.indices.contains(selectedModeIndex) {
            selectedModeIndex = 0
        }
        editModesTitle = PixAPL10n.text("rank_reselect", language: lang, fallback: "重选榜单")
    }

    private var activeTitles: [String] {
        let runtime = PixAPRuntime.shared
        let lang = runtime.settings.language
        return activeModeKeys.map { PixAPL10n.rankingModeTitle(key: $0, language: lang, isDemoMode: runtime.isDemoMode) }
    }

    private static let pixivJSTTimeZone = TimeZone(identifier: "Asia/Tokyo") ?? TimeZone(secondsFromGMT: 9 * 3600)!

    private static let rankingDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.timeZone = pixivJSTTimeZone
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    /// Pixiv generates the previous day's ranking around 12:00 JST.
    /// Restricting selection to JST D-1 (after 12:00 JST) or D-2 (before 12:00 JST)
    /// prevents users from selecting an unpublished local "today" date that returns empty/400.
    private static func latestAvailableRankingDateJST(now: Date = Date()) -> Date {
        var jstCal = Calendar(identifier: .gregorian)
        jstCal.timeZone = pixivJSTTimeZone
        let hour = jstCal.component(.hour, from: now)
        let daysBack = hour >= 12 ? -1 : -2
        let startOfTodayJST = jstCal.startOfDay(for: now)
        return jstCal.date(byAdding: .day, value: daysBack, to: startOfTodayJST) ?? now.addingTimeInterval(-86_400)
    }

    private var formattedSelectedDate: String? {
        guard let selectedDate else { return nil }
        return Self.rankingDateFormatter.string(from: selectedDate)
    }

    private var currentDateMenuTitle: String {
        if let formatted = formattedSelectedDate {
            return formatted
        }
        let lang = PixAPRuntime.shared.settings.language
        return PixAPL10n.text("select_date", language: lang, fallback: "选择日期")
    }

    private var currentResetDateMenuTitle: String? {
        guard selectedDate != nil else { return nil }
        let lang = PixAPRuntime.shared.settings.language
        return PixAPL10n.text("rank_restore_latest", language: lang, fallback: "恢复最新")
    }

    private func modeCacheKey(mode: String? = nil, date: String? = nil) -> String {
        "\(mode ?? (activeModeKeys.indices.contains(selectedModeIndex) ? activeModeKeys[selectedModeIndex] : "day"))|\(date ?? formattedSelectedDate ?? "")"
    }

    private func switchMode(to newIndex: Int, animatedHeader: Bool) {
        guard activeModeKeys.indices.contains(newIndex), newIndex != selectedModeIndex else { return }
        modeCache.store(key: modeCacheKey(), items: items, nextUrl: nextUrl, sourceEpoch: modeCache.currentContentEpoch); selectedModeIndex = newIndex
        if animatedHeader { headerBar.setSelectedIndex(newIndex, animated: true) } else { refreshHeaderChrome() }
        let modeKey = activeModeKeys[selectedModeIndex]
        if let cached = modeCache.load(key: modeCacheKey(), allowAI: modeKey.contains("ai")) {
            artworkPrefetcher?.cancelAll(); refreshControl.endRefreshing(); fetchGeneration += 1; isFetching = false; loadingIndicator.stopAnimating(); errorStateView.hide()
            items = cached.items; nextUrl = cached.nextUrl; loadMoreArmed = true; waterfallLayout.invalidateLayout(); collectionView.reloadData()
            collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false); updateEmptyState(); activePager?.updateItems(items)
        } else { resetListAndScrollToTop(); fetchRanking(reset: true) }
    }

    private func resetToLatestDate() {
        guard selectedDate != nil else { return }
        PixAPHaptics.selection(); selectedDate = nil; modeCache.clear()
        refreshHeaderChrome(); resetListAndScrollToTop(); fetchRanking(reset: true)
    }

    private func resetListAndScrollToTop() {
        guard isViewLoaded else { return }
        items = []
        nextUrl = nil
        collectionView.reloadData()
        waterfallLayout.invalidateLayout()
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        updateEmptyState()
    }

    private func refreshHeaderChrome() {
        guard isViewLoaded else { return }
        headerBar.configure(
            titles: activeTitles,
            selectedIndex: selectedModeIndex,
            dateMenuTitle: currentDateMenuTitle,
            editModesMenuTitle: editModesTitle,
            resetDateMenuTitle: currentResetDateMenuTitle
        )
    }

    // MARK: - Pure-Swift Data Fetching

    func fetchRanking(reset: Bool) {
        if reset {
            artworkPrefetcher?.cancelAll()
            fetchGeneration += 1
            isFetching = true
            loadMoreArmed = false
            nextUrl = nil
            errorStateView.hide()
            emptyStateLabel.isHidden = true
            if items.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            guard !isFetching, let cursor = nextUrl, !cursor.isEmpty else { return }
            isFetching = true
            loadMoreArmed = false
        }
        let gen = fetchGeneration
        let modeKey = activeModeKeys.indices.contains(selectedModeIndex) ? activeModeKeys[selectedModeIndex] : "day"
        let dateStr = formattedSelectedDate
        let cursor = reset ? nil : nextUrl

        Task { [weak self] in
            guard let self else { return }
            let isLoggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
            if !isLoggedIn {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isFetching = false
                    self.nextUrl = nil
                    self.items = []
                    self.loggedIn = false
                    self.collectionView.reloadData()
                    self.updateLoginVisibility()
                }
                return
            }
            await MainActor.run {
                guard self.fetchGeneration == gen else { return }
                if !self.loggedIn {
                    self.loggedIn = true
                    self.updateLoginVisibility()
                }
            }
            let (fetchStartSeq, fetchEpoch) = await MainActor.run { (IllustBookmarkSyncCoordinator.shared.currentSeq, PixAPRuntime.shared.auth.activeScopeSnapshot.epoch) }
            do {
                let snap = try await NativeCoreService.shared.fetchRankingFeed(
                    mode: modeKey,
                    date: dateStr,
                    nextURL: cursor
                )
                await MainActor.run {
                    guard self.fetchGeneration == gen, PixAPRuntime.shared.auth.activeScopeSnapshot.epoch == fetchEpoch else { return }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.errorStateView.hide()
                    self.nextUrl = snap.nextUrl
                    let merged: [ArtworkCardItem]
                    if reset {
                        merged = snap.artworks
                    } else {
                        let existing = Set(self.items.map(\.id))
                        merged = self.items + snap.artworks.filter { !existing.contains($0.id) }
                    }
                    let payload = FeedPayload(
                        titles: self.activeTitles,
                        selectedIndex: self.selectedModeIndex,
                        dateMenuTitle: self.currentDateMenuTitle,
                        editModesMenuTitle: self.editModesTitle,
                        allModeKeys: self.allModeKeys,
                        allModeTitles: self.allModeTitles,
                        activeModeKeys: self.activeModeKeys,
                        artworks: merged,
                        config: snap.config
                    )
                    if reset { self.modeCache.markContentLoaded(epoch: fetchEpoch); self.modeCache.store(key: self.modeCacheKey(mode: modeKey, date: dateStr ?? ""), items: merged, nextUrl: snap.nextUrl, sourceEpoch: fetchEpoch) }
                    if reset && self.selectedModeIndex == 0 && self.selectedDate == nil && !merged.isEmpty {
                        NativeFeedDiskCache.save(payload, slot: "ranking")
                    }
                    self.apply(payload, fromCache: false, isAppendOnly: !reset, fetchStartSeq: fetchStartSeq)
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isFetching = false
                    self.loadingIndicator.stopAnimating()
                    self.loadMoreArmed = true
                    self.refreshControl.endRefreshing()
                    if self.items.isEmpty {
                        self.emptyStateLabel.isHidden = true
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchRanking(reset: true)
                        }
                    } else {
                        NativeHUD.showError(error.localizedDescription)
                    }
                    self.updateEmptyState()
                }
            }
        }
    }

    private func apply(_ payload: FeedPayload, fromCache: Bool, isAppendOnly: Bool = false, fetchStartSeq: UInt64 = 0) {
        let oldItems = items
        let oldCount = oldItems.count

        items = IllustBookmarkSyncCoordinator.shared.overlayConfirmedStates(
            on: payload.artworks,
            sinceSeq: fromCache ? 0 : fetchStartSeq
        )
        // Always derive display columns and localized header chrome live from current settings
        // so stale disk snapshots from another language/orientation never poison `rank_reselect` or columns.
        config = liveDisplayConfig()
        syncModeCatalogFromSettings()
        loadMoreArmed = true

        guard isViewLoaded else {
            cachedInitialPayload = payload
            if !hasContent && !items.isEmpty {
                hasContent = true
                onContentReady?()
            }
            return
        }

        headerBar.configure(
            titles: activeTitles,
            selectedIndex: selectedModeIndex,
            dateMenuTitle: currentDateMenuTitle,
            editModesMenuTitle: editModesTitle,
            resetDateMenuTitle: currentResetDateMenuTitle
        )

        // Only take the incremental insert fast path on explicit next-page appends where every
        // existing prefix card (bookmark state, mask mode, URL, dimensions) is byte-for-byte unchanged.
        let isPureAppend = isAppendOnly
            && oldCount > 0
            && items.count > oldCount
            && Array(items.prefix(oldCount)) == oldItems
        let targetColumns = max(1, config.columns)
        let columnsChanged = waterfallLayout.defaultColumns != targetColumns
        waterfallLayout.defaultColumns = targetColumns

        if isPureAppend && !columnsChanged && collectionView.numberOfItems(inSection: 0) == oldCount {
            let newPaths = (oldCount..<items.count).map { IndexPath(item: $0, section: 0) }
            UIView.performWithoutAnimation {
                self.waterfallLayout.markNextUpdateAsPureTailAppend()
                self.collectionView.performBatchUpdates {
                    self.collectionView.insertItems(at: newPaths)
                }
            }
        } else {
            collectionView.collectionViewLayout.invalidateLayout()
            let hadPrevious = oldCount > 0
            let oldIDs = oldItems.map(\.id)
            let newIDs = items.map(\.id)
            if !fromCache && hadPrevious && !isPureAppend && newIDs != oldIDs && collectionView.window != nil && !UIAccessibility.isReduceMotionEnabled {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.22
                collectionView.layer.add(fade, forKey: "pixapRankReloadFade")
                collectionView.reloadData()
            } else {
                collectionView.reloadData()
            }
        }
        refreshControl.endRefreshing()
        updateEmptyState()
        if !hasContent && !items.isEmpty {
            hasContent = true
            onContentReady?()
        }
        activePager?.updateItems(items)
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let top = CGPoint(x: 0, y: -collectionView.adjustedContentInset.top)
        collectionView.setContentOffset(top, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func presentDatePicker() {
        var jstCalendar = Calendar(identifier: .gregorian)
        jstCalendar.timeZone = Self.pixivJSTTimeZone
        let minDate = jstCalendar.date(from: DateComponents(year: 2007, month: 8, day: 13)) ?? Date(timeIntervalSince1970: 1186963200)
        let maxDate = Self.latestAvailableRankingDateJST()
        let initial = min(maxDate, max(minDate, selectedDate ?? maxDate))
        let lang = PixAPRuntime.shared.settings.language
        let pickerTitle = PixAPL10n.text("select_date", language: lang, fallback: "选择日期")
        guard let picker = RankDatePickerController(
            initial: initial,
            minimum: minDate,
            maximum: maxDate,
            title: pickerTitle,
            cancel: PixAPL10n.text("cancel", language: lang, fallback: "取消"),
            done: PixAPL10n.text("ok", language: lang, fallback: "确定"),
            localeIdentifier: lang.localeIdentifier,
            timeZone: Self.pixivJSTTimeZone,
            resetTitle: currentResetDateMenuTitle,
            onReset: selectedDate != nil ? { [weak self] in
                self?.resetToLatestDate()
            } : nil,
            onSelect: { [weak self] parts in
                guard let self, let parts, parts.count == 3 else { return }
                var comps = DateComponents()
                comps.timeZone = Self.pixivJSTTimeZone
                comps.year = parts[0]
                comps.month = parts[1]
                comps.day = parts[2]
                if let picked = jstCalendar.date(from: comps) {
                    self.selectedDate = min(maxDate, max(minDate, picked)); self.modeCache.clear()
                    self.refreshHeaderChrome(); self.resetListAndScrollToTop(); self.fetchRanking(reset: true)
                }
            }
        ) else { return }
        picker.configureSheetIfNeeded()
        presentWhenMenuCleared(picker)
    }

    @objc private func handleRefresh() {
        loadMoreArmed = true; modeCache.clear(); fetchRanking(reset: true)
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        applyExternalBookmarkState(id: event.illustId, isBookmarked: event.isBookmarked)
    }

    private func applyExternalBookmarkState(id: Int, isBookmarked: Bool) {
        if FeedBookmarkSyncTracker.patch(items: &items, id: id, isBookmarked: isBookmarked, collectionView: collectionView) {
            activePager?.updateItems(items)
        }
    }

    private func toggleBookmark(id: Int, isPrivate: Bool? = nil, showPrivateTip: Bool = false) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot, previous = items[idx].isBookmarked
        let ticket = bookmarkSync.beginLocalRequest(id: id, baseline: previous)
        _ = FeedBookmarkSyncTracker.patch(items: &items, id: id, isBookmarked: isPrivate != nil ? true : !previous, collectionView: collectionView, animated: true)
        PixAPHaptics.impact(.light)
        activePager?.updateItems(items)
        FeedBookmarkSyncTracker.commitMutation(id: id, previousBookmarked: previous, isPrivate: isPrivate, showPrivateTip: showPrivateTip, requestScope: scope) { [weak self] actual in
            guard let self else { return }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: actual)
            guard decision.shouldApply else { return }
            self.applyExternalBookmarkState(id: id, isBookmarked: decision.targetState)
            if decision.showError { NativeHUD.showError(PixAPL10n.text("failed", language: PixAPRuntime.shared.settings.language, fallback: "操作失败")) }
        }
    }

    // MARK: - UICollectionViewDataSource

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        )
        guard let artworkCell = cell as? ArtworkGridCell, items.indices.contains(indexPath.item) else {
            return cell
        }
        let item = items[indexPath.item]
        artworkCell.configure(
            with: item,
            config: config,
            onToggleBookmark: { [weak self] in
                self?.toggleBookmark(id: item.id)
            },
            onPrivateBookmark: { [weak self] in
                self?.toggleBookmark(id: item.id, isPrivate: true, showPrivateTip: true)
            }
        )
        return artworkCell
    }

    // MARK: - UICollectionViewDelegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard items.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: items,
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
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let itemIndex = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard loadMoreArmed, !items.isEmpty else { return }
        fetchRanking(reset: false)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] privateBookmark in
                self?.toggleBookmark(id: item.id, isPrivate: privateBookmark, showPrivateTip: privateBookmark)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    self?.items.removeAll { $0.id == item.id }
                    self?.collectionView.reloadData()
                    self?.updateEmptyState()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    self?.items.removeAll { $0.authorId == item.authorId }
                    self?.collectionView.reloadData()
                    self?.updateEmptyState()
                }
            }
        )
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView, loadMoreArmed, !items.isEmpty else { return }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 600 else { return }
        fetchRanking(reset: false)
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(
        _ layout: WaterfallLayout,
        heightForItemAt indexPath: IndexPath,
        width: CGFloat
    ) -> CGFloat {
        guard items.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: items[indexPath.item],
            width: width,
            pureImageMode: config.pureImageMode
        )
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        let cvSize = collectionView.bounds.size
        let liveSize = (cvSize.width > 1 && cvSize.height > 1)
            ? cvSize
            : ((view.bounds.width > 1 && view.bounds.height > 1) ? view.bounds.size : view.window?.bounds.size)
        return max(1, NativeCoreService.shared.currentDisplayConfig(containerSize: liveSize).columns)
    }

    private func presentWhenMenuCleared(_ vc: UIViewController, attemptsLeft: Int = 18) {
        var presenter: UIViewController = self
        while let p = presenter.presentedViewController {
            let typeName = String(describing: type(of: p))
            if p.isBeingDismissed || typeName.hasPrefix("_UIContextMenu") || typeName.contains("ContextMenu") {
                if attemptsLeft > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                        self?.presentWhenMenuCleared(vc, attemptsLeft: attemptsLeft - 1)
                    }
                }
                return
            }
            presenter = p
        }
        presenter.present(vc, animated: true)
    }

    private func presentModeEditor() {
        syncModeCatalogFromSettings()
        guard !allModeKeys.isEmpty, allModeKeys.count == allModeTitles.count else { return }
        // Requirement #16: Present as a rock-solid native formSheet/pageSheet modal
        // once `UIMenu` finishes dismissing so it never collides with context-menu dismissal!
        let editor = RankModeSelectionController(
            title: editModesTitle,
            modeKeys: allModeKeys,
            modeTitles: allModeTitles,
            selectedKeys: Set(activeModeKeys)
        ) { [weak self] chosen in
            guard let self else { return }
            // 用户决策：排行「重选」允许一个都不选，确认后恢复初始默认全部榜单状态。
            let resolved = chosen.isEmpty ? self.allModeKeys : chosen
            self.activeModeKeys = resolved
            if chosen.isEmpty || !self.activeModeKeys.indices.contains(self.selectedModeIndex) {
                self.selectedModeIndex = 0
            }
            PixAPRuntime.shared.settings.rankingModeList = resolved
            self.refreshHeaderChrome()
            self.resetListAndScrollToTop()
            self.fetchRanking(reset: true)
        }
        editor.configureSheetIfNeeded()
        presentWhenMenuCleared(editor)
    }
}

// MARK: - Native Sheet Ranking Mode Reselection

private final class RankModeSelectionController: UIViewController {
    private let headerTitle: String
    private let modeKeys: [String]
    private let modeTitles: [String]
    private var selected: Set<String>
    private let onSave: ([String]) -> Void

    private var pillButtons: [UIButton] = []
    private let saveBtn = UIButton(type: .system)

    init(
        title: String,
        modeKeys: [String],
        modeTitles: [String],
        selectedKeys: Set<String>,
        onSave: @escaping ([String]) -> Void
    ) {
        let lang = PixAPRuntime.shared.settings.language
        self.headerTitle = title.isEmpty ? PixAPL10n.text("ranking_select_categories", language: lang, fallback: "选择排行分类") : title
        self.modeKeys = modeKeys
        self.modeTitles = modeTitles
        self.selected = selectedKeys
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
        let rowCount = max(1, (modeKeys.count + 2) / 3)
        let targetH = CGFloat(92 + rowCount * 52)
        if UIDevice.current.isPadOrMac {
            modalPresentationStyle = .formSheet
            preferredContentSize = CGSize(width: 460, height: targetH)
        } else {
            modalPresentationStyle = .pageSheet
            preferredContentSize = CGSize(width: 392, height: targetH + 16)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureSheetIfNeeded() {
        let rowCount = max(1, (modeKeys.count + 2) / 3)
        let targetH = CGFloat(108 + rowCount * 52)
        if let sheet = sheetPresentationController {
            sheet.detents = [
                .custom(identifier: .init("rankModesDetent")) { context in
                    min(targetH, context.maximumDetentValue)
                }
            ]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        buildContent(in: view, inset: 20)
    }

    private func buildContent(in host: UIView, inset: CGFloat) {
        let lang = PixAPRuntime.shared.settings.language
        let topRow = UIView()
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let cancelBtn = UIButton(type: .system)
        var cancelCfg = UIButton.Configuration.glass()
        cancelCfg.cornerStyle = .capsule
        cancelCfg.title = PixAPL10n.text("cancel", language: lang, fallback: "取消")
        cancelCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        cancelBtn.configuration = cancelCfg
        cancelBtn.applyLiquidGlassButtonStyle()
        cancelBtn.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)
        cancelBtn.translatesAutoresizingMaskIntoConstraints = false

        let titleLbl = UILabel()
        titleLbl.text = headerTitle
        titleLbl.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLbl.textColor = .label
        titleLbl.translatesAutoresizingMaskIntoConstraints = false

        saveBtn.addTarget(self, action: #selector(handleSave), for: .touchUpInside)
        saveBtn.translatesAutoresizingMaskIntoConstraints = false
        refreshSaveButtonTitle()

        topRow.addSubview(cancelBtn)
        topRow.addSubview(titleLbl)
        topRow.addSubview(saveBtn)

        let gridStack = UIStackView()
        gridStack.axis = .vertical
        gridStack.spacing = 10
        gridStack.translatesAutoresizingMaskIntoConstraints = false

        let cols = 3
        var idx = 0
        while idx < modeKeys.count {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false
            row.heightAnchor.constraint(equalToConstant: 42).isActive = true

            for offset in 0..<cols {
                let i = idx + offset
                if i < modeKeys.count {
                    let btn = UIButton(type: .system)
                    btn.tag = i
                    btn.addTarget(self, action: #selector(toggleMode(_:)), for: .touchUpInside)
                    pillButtons.append(btn)
                    row.addArrangedSubview(btn)
                } else {
                    row.addArrangedSubview(UIView())
                }
            }
            gridStack.addArrangedSubview(row)
            idx += cols
        }
        refreshPillStyles()

        let scrollView = UIScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.addSubview(gridStack)

        host.addSubview(topRow)
        host.addSubview(scrollView)

        let safe = host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            topRow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: inset),
            topRow.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -inset),
            topRow.heightAnchor.constraint(equalToConstant: 38),

            cancelBtn.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            cancelBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            titleLbl.centerXAnchor.constraint(equalTo: topRow.centerXAnchor),
            titleLbl.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            saveBtn.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            saveBtn.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),

            scrollView.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 14),
            scrollView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),

            gridStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 4),
            gridStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: inset),
            gridStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -inset),
            gridStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -inset),
            gridStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -inset * 2),
        ])
    }

    private func refreshSaveButtonTitle() {
        let lang = PixAPRuntime.shared.settings.language
        var saveCfg = UIButton.Configuration.prominentGlass()
        saveCfg.cornerStyle = .capsule
        saveCfg.title = selected.isEmpty
            ? PixAPL10n.text("reset", language: lang, fallback: "重置")
            : PixAPL10n.text("done", language: lang, fallback: "完成")
        saveCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16)
        saveBtn.configuration = saveCfg
        saveBtn.applyLiquidGlassButtonStyle()
    }

    private func refreshPillStyles() {
        for btn in pillButtons {
            let key = modeKeys[btn.tag]
            let isOn = selected.contains(key)
            var cfg = isOn ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
            cfg.cornerStyle = .capsule
            if !isOn {
                cfg.baseForegroundColor = .label
            }
            cfg.title = modeTitles[btn.tag]
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 14, weight: isOn ? .semibold : .medium)
                return out
            }
            btn.configuration = cfg
            btn.applyLiquidGlassButtonStyle()
        }
        refreshSaveButtonTitle()
    }

    @objc private func toggleMode(_ sender: UIButton) {
        let key = modeKeys[sender.tag]
        // 用户决策：排行重选允许全部取消选中（选 0 项确认后恢复初始默认全部榜单）。
        if selected.contains(key) {
            selected.remove(key)
        } else {
            selected.insert(key)
        }
        PixAPHaptics.selection()
        refreshPillStyles()
    }

    @objc private func handleCancel() {
        dismissAnimated(completion: nil)
    }

    @objc private func handleSave() {
        let ordered = modeKeys.filter { selected.contains($0) }
        dismissAnimated { [onSave] in
            onSave(ordered)
        }
    }

    private func dismissAnimated(completion: (() -> Void)?) {
        dismiss(animated: true, completion: completion)
    }
}
