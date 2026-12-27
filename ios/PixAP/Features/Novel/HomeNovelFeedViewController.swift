import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Home → 小说 (Novel) tab embedded inside `HomeContainerViewController`.
///
/// Uses a pure full-frame SwiftUI `ScrollView` + `LazyVStack` (zero `UICollectionViewCompositionalLayout`
/// self-sizing invalidation crashes, zero `UIHostingController(.intrinsicContentSize)` collapse, zero
/// giant vertical padding), paired with the shared `HomeFloatingModeSwitcherOverlay` (`推荐 | 最新`).
// 用户决策：3.0 首页「小说」Tab 顶部内置 Infuse 风格「继续阅读」横滑栏，下接悬浮自动显隐「推荐 / 最新」（含 /v1/novel/new）与原生小说卡片列表。
@MainActor
final class HomeNovelFeedViewController: UIViewController {
    private enum FeedMode: Int, CaseIterable {
        case recommended = 0
        case newest = 1
    }

    @MainActor
    final class FeedModel: ObservableObject {
        @Published var continueCards: [InfuseNovelShelfCard] = []
        @Published var novels: [PixivNovel] = []
        @Published var isLoading = false
        @Published var errorMessage: String?
        @Published var hasMore = false
        @Published var revision: Int = 0
        @Published var topSafeInset: CGFloat = 0
        @Published var bottomSafeInset: CGFloat = 0
        @Published var horizontalMargin: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var trailingMargin: CGFloat = PixAPLayoutTokens.pageSideInsetPhone
        @Published var gridSpacing: CGFloat = PixAPLayoutTokens.gridSpacingPhone
        @Published var isWideLayout: Bool = false
        @Published var scrollToTopToken: Int = 0
        let viewportTracker = VerticalViewportVisibilityTracker()
    }

    private let model = FeedModel()
    private var hostController: UIHostingController<HomeNovelScrollRootView>?
    private var floatingModeSwitcher: HomeFloatingModeSwitcherOverlay?

    private var mode: FeedMode = .recommended
    private var nextURLByMode: [FeedMode: String?] = [:]
    private var cachedNovelsByMode: [FeedMode: [PixivNovel]] = [:]
    private var fetchGeneration = 0
    private var activeFetchTask: Task<Void, Never>?
    private let aiFilterTasks = SmartWorkAIFilterTaskBag()
    private var pendingRefetch = false
    private var hasLoadedContinueSession = false
    private var hasPendingContinueRefresh = false
    private var isViewCurrentlyVisible = false
    private var pendingContinueReorderTask: Task<Void, Never>?
    private var continueHealTask: Task<Void, Never>?
    private var attemptedHealNovelIDs: Set<Int> = []
    private var lastScrollOffsetPastTop: CGFloat = 0

    private var isCoveringModalPresented: Bool {
        presentedViewController != nil
            || navigationController?.presentedViewController != nil
            || tabBarController?.presentedViewController != nil
            || view.window?.rootViewController?.presentedViewController != nil
    }

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyInsets()
        }
    }

    var onRequestLogin: (() -> Void)?
    var primaryScrollView: UIScrollView? { nil }

    init() { super.init(nibName: nil, bundle: nil) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit {
        activeFetchTask?.cancel()
        pendingContinueReorderTask?.cancel()
        continueHealTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset
        buildHierarchy()
        observeNotifications()
        reloadContinueReading(preserveSessionOrder: false)
        applyInsets()
        fetchNovels(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Defer continue-reading SQLite read & reorder until after `.zoom` dismissal settles to avoid frame drops.
        if hasLoadedContinueSession {
            hasPendingContinueRefresh = true
        }
        if pendingRefetch {
            pendingRefetch = false
            fetchNovels(reset: true)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isViewCurrentlyVisible = true
        if hasPendingContinueRefresh {
            scheduleDelayedContinueReadingReorder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isViewCurrentlyVisible = false
        pendingContinueReorderTask?.cancel()
        pendingContinueReorderTask = nil
        // Avoid mutating `@Published` state during `.zoom` modal presentation (causes SwiftUI relayout frame drops).
        if !isCoveringModalPresented && transitionCoordinator == nil {
            pauseBackgroundLoading()
        }
    }

    func pauseBackgroundLoading() {
        if model.isLoading {
            activeFetchTask?.cancel()
            activeFetchTask = nil
            model.isLoading = false
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        model.scrollToTopToken &+= 1
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        cachedNovelsByMode.removeAll()
        nextURLByMode.removeAll()
        hasLoadedContinueSession = false
        continueHealTask?.cancel()
        continueHealTask = nil
        attemptedHealNovelIDs.removeAll()
        reloadContinueReading(preserveSessionOrder: false)
        fetchNovels(reset: true)
    }

    // MARK: - Hierarchy

    private func buildHierarchy() {
        let root = HomeNovelScrollRootView(
            model: model,
            onTapContinueCard: { [weak self] card in self?.openNovel(novelId: card.id, preloaded: nil, startInReader: false, sourceGroup: "home_novel_continue") },
            onStartContinueCard: { [weak self] card in self?.openNovel(novelId: card.id, preloaded: nil, startInReader: true, sourceGroup: "home_novel_continue") },
            onTapNovel: { [weak self] novel in self?.openNovel(novelId: novel.id, preloaded: novel, startInReader: false, sourceGroup: "home_novel_feed") },
            onTapAuthor: { [weak self] novel in self?.openAuthor(user: novel.user) },
            onTapSeries: { [weak self] sid in self?.openSeries(seriesId: sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onRefresh: { [weak self] in await self?.handlePullToRefresh() },
            onRetry: { [weak self] in self?.fetchNovels(reset: true) },
            onLoadMore: { [weak self] in self?.fetchNovels(reset: false) },
            onScrollOffsetChanged: { [weak self] offsetPastTop in
                guard let self, self.transitionCoordinator == nil, self.presentedViewController == nil else { return }
                self.lastScrollOffsetPastTop = offsetPastTop
                self.floatingModeSwitcher?.handleScroll(
                    topPinnedY: self.view.safeAreaInsets.top + 4,
                    restingOffsetY: self.switcherRestingOffsetY(),
                    scrollOffsetPastTop: offsetPastTop
                )
            }
        )
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.safeAreaRegions = []
        addChild(host)
        view.addSubview(host.view)
        host.didMove(toParent: self)
        hostController = host

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let switcher = HomeFloatingModeSwitcherOverlay(hostView: view)
        switcher.onChange = { [weak self] idx in
            if let target = FeedMode(rawValue: idx) { self?.switchMode(to: target) }
        }
        floatingModeSwitcher = switcher
        refreshSwitcherTitles()
    }

    private func refreshSwitcherTitles() {
        let lang = PixAPRuntime.shared.settings.language
        floatingModeSwitcher?.configure(
            titles: [
                PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                PixAPL10n.text("home_novel_tab_newest", language: lang, fallback: "最新"),
            ],
            selectedIndex: mode.rawValue
        )
    }

    private func switcherRestingOffsetY() -> CGFloat {
        PixAPLayoutTokens.homeModeSwitcherRestingOffsetY(
            hasContinueReading: !model.continueCards.isEmpty,
            rowSpacing: model.gridSpacing
        )
    }

    private func applyInsets() {
        guard isViewLoaded, transitionCoordinator == nil, !isCoveringModalPresented else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets.left
        let systemLeft = max(0, safe.left - additional)
        let systemRight = max(0, safe.right - additionalSafeAreaInsets.right)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        let hInset = side + max(systemLeft, additional)
        let tInset = side + systemRight
        let wide = view.bounds.width >= 680
        let spacing = PixAPLayoutTokens.gridSpacing(isPadLayout: view.bounds.width >= 600)
        if abs(model.gridSpacing - spacing) > 0.5 { model.gridSpacing = spacing }
        if abs(model.topSafeInset - safe.top) > 0.5 { model.topSafeInset = safe.top }
        if abs(model.bottomSafeInset - safe.bottom) > 0.5 { model.bottomSafeInset = safe.bottom }
        if abs(model.horizontalMargin - hInset) > 0.5 { model.horizontalMargin = hInset }
        if abs(model.trailingMargin - tInset) > 0.5 { model.trailingMargin = tInset }
        if model.isWideLayout != wide { model.isWideLayout = wide }

        floatingModeSwitcher?.syncLayout(
            topPinnedY: safe.top + 4,
            restingOffsetY: switcherRestingOffsetY(),
            scrollOffsetPastTop: lastScrollOffsetPastTop,
            alignLeading: view.bounds.width >= 600,
            leadingInset: hInset
        )
    }

    private func observeNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleNovelBookmarkChanged(_:)), name: .pixapNovelBookmarkDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
    }

    // MARK: - Continue Reading Shelf

    // 用户决策：小说继续阅读按账号作用域隔离，接入分级/屏蔽过滤，仅存规范远端封面并在失效时后台自愈；
    // 打开返回先保持原位完成一镜到底，返回约 0.38s 后再以弹簧动画顺滑互换顺序并更新进度。
    private func reloadContinueReading(preserveSessionOrder: Bool = false, animated: Bool = false) {
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        let records = HomeNovelContinueMetadataStore.loadRecords(for: scope)

        var healTargets: [Int] = []
        var fresh: [InfuseNovelShelfCard] = []
        fresh.reserveCapacity(min(records.count, 10))

        for rec in records {
            if rec.requiresCoverOrMetadataHeal && !attemptedHealNovelIDs.contains(rec.novelId) {
                healTargets.append(rec.novelId)
            }
            let filterNovel = rec.asFilterNovel()
            guard !NovelContentFilter.isMuted(filterNovel) else { continue }
            let decision = NovelContentFilter.decision(for: filterNovel, allowAI: false)
            guard decision != ContentFilterDecision.hide else { continue }
            let maskMode = NovelContentFilter.coverMaskMode(for: filterNovel, allowAI: false)
            let isNsfw = NovelContentFilter.isR18Only(filterNovel) || NovelContentFilter.isR18G(filterNovel)

            let savedRatio = NovelReadingProgressRatioStore.progress(forNovelId: rec.novelId)
            let fallbackProgress: Double? = {
                if let r = savedRatio { return r }
                if let off = try? rt.novelViewerStore.offset(forNovelId: rec.novelId), off.offset > 0 { return 0.05 }
                return nil
            }()
            let badge: String? = fallbackProgress.map { "\(max(1, min(100, Int(round($0 * 100)))))%" }
            fresh.append(
                InfuseNovelShelfCard(
                    id: rec.novelId,
                    title: rec.title,
                    authorName: rec.userName,
                    coverURL: rec.coverURL.isEmpty ? nil : rec.coverURL,
                    coverPath: nil,
                    progress: fallbackProgress,
                    badgeText: badge,
                    isNsfw: isNsfw,
                    coverMaskMode: maskMode
                )
            )
            if fresh.count >= 10 { break }
        }

        let resolved: [InfuseNovelShelfCard]
        if preserveSessionOrder && hasLoadedContinueSession {
            let freshByID = Dictionary(uniqueKeysWithValues: fresh.map { ($0.id, $0) })
            resolved = model.continueCards.compactMap { freshByID[$0.id] }
        } else {
            hasLoadedContinueSession = true
            resolved = fresh
        }
        if resolved != model.continueCards {
            if animated && !UIAccessibility.isReduceMotionEnabled {
                withAnimation(.spring(duration: 0.44, bounce: 0.14)) {
                    model.continueCards = resolved
                }
            } else {
                model.continueCards = resolved
            }
            applyInsets()
        }

        if !healTargets.isEmpty {
            scheduleContinueReadingHeal(novelIDs: Array(healTargets.prefix(10)), expectedScope: scope)
        }
    }

    private func scheduleContinueReadingHeal(novelIDs: [Int], expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot) {
        let pending = novelIDs.filter { !attemptedHealNovelIDs.contains($0) }
        guard !pending.isEmpty else { return }
        for id in pending {
            attemptedHealNovelIDs.insert(id)
        }
        continueHealTask?.cancel()
        continueHealTask = Task { [weak self] in
            var didHealAny = false
            for nid in pending {
                guard !Task.isCancelled else { return }
                guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                if let detail = try? await PixAPRuntime.shared.api.getNovelDetail(id: nid) {
                    guard !Task.isCancelled else { return }
                    let updated = await MainActor.run {
                        HomeNovelContinueMetadataStore.applyHealedNovel(detail, expectedScope: expectedScope)
                    }
                    if updated { didHealAny = true }
                }
            }
            guard didHealAny, !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self,
                      self.isViewLoaded,
                      PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                self.reloadContinueReading(preserveSessionOrder: true, animated: false)
            }
        }
    }

    private func scheduleDelayedContinueReadingReorder() {
        pendingContinueReorderTask?.cancel()
        pendingContinueReorderTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled, let self, self.isViewLoaded, self.isViewCurrentlyVisible,
                  self.view.window != nil, !self.isCoveringModalPresented,
                  self.transitionCoordinator == nil else { return }
            self.hasPendingContinueRefresh = false
            self.reloadContinueReading(preserveSessionOrder: false, animated: true)
        }
    }

    // MARK: - Data Fetching

    private func handlePullToRefresh() async {
        hasLoadedContinueSession = false
        reloadContinueReading(preserveSessionOrder: false)
        fetchNovels(reset: true)
        await activeFetchTask?.value
    }

    private func switchMode(to next: FeedMode) {
        guard next != mode else {
            scrollToTop()
            return
        }
        activeFetchTask?.cancel()
        aiFilterTasks.cancelAll()
        cachedNovelsByMode[mode] = model.novels
        mode = next
        floatingModeSwitcher?.setSelectedIndex(next.rawValue, animated: true)
        model.viewportTracker.reset()
        if let cached = cachedNovelsByMode[next], !cached.isEmpty {
            model.novels = cached
            model.hasMore = (nextURLByMode[next] ?? nil)?.isEmpty == false
            model.errorMessage = nil
            model.isLoading = false
            let gen = fetchGeneration
            aiFilterTasks.track(
                SmartWorkAIFilterRunner.schedule(novels: cached) { [weak self] blockedIDs in
                    guard let self, self.fetchGeneration == gen, self.mode == next else { return }
                    let plan = self.model.viewportTracker.planRemoval(
                        blockedIDs: blockedIDs,
                        orderedIDs: self.model.novels.map(\.id)
                    )
                    let removable = plan.allRemovable
                    guard !removable.isEmpty else { return }
                    if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            self.model.novels.removeAll { removable.contains($0.id) }
                        }
                    } else {
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            self.model.novels.removeAll { removable.contains($0.id) }
                        }
                    }
                    self.cachedNovelsByMode[next] = self.model.novels
                }
            )
            return
        }
        model.novels = []
        fetchNovels(reset: true)
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        model.revision &+= 1
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) {
                refreshSwitcherTitles()
                reloadContinueReading(preserveSessionOrder: true)
                model.revision &+= 1
            }
            guard cat.requiresFeedRefetch else { return }
        }
        if note.name == .pixapAccountDidChange {
            continueHealTask?.cancel()
            continueHealTask = nil
            attemptedHealNovelIDs.removeAll()
        }
        cachedNovelsByMode.removeAll()
        nextURLByMode.removeAll()
        hasLoadedContinueSession = false
        reloadContinueReading(preserveSessionOrder: false)
        if view.window != nil {
            fetchNovels(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc private func handleNovelBookmarkChanged(_ note: Notification) {
        guard let nid = note.userInfo?["novelId"] as? Int,
              let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
        for idx in model.novels.indices where model.novels[idx].id == nid {
            model.novels[idx].isBookmarked = bookmarked
        }
    }

    private func fetchNovels(reset: Bool) {
        if reset {
            activeFetchTask?.cancel()
            aiFilterTasks.cancelAll()
            fetchGeneration += 1
            model.isLoading = true
            model.errorMessage = nil
        } else {
            guard !model.isLoading, let next = nextURLByMode[mode] ?? nil, !next.isEmpty else { return }
            model.isLoading = true
        }
        let gen = fetchGeneration
        let activeMode = mode
        let cursor = reset ? nil : (nextURLByMode[activeMode] ?? nil)
        activeFetchTask = Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivNovelListResponse = activeMode == .recommended
                    ? try await api.getNovelRecommended(nextURL: cursor)
                    : try await api.getNewNovels(nextURL: cursor)
                guard !Task.isCancelled else { return }
                let visible = NovelContentFilter.filterDiscoveryNovels(resp.novels, allowAI: false)
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.model.isLoading = false
                    self.nextURLByMode[activeMode] = resp.nextUrl
                    self.model.hasMore = resp.nextUrl?.isEmpty == false
                    let newlyAdded: [PixivNovel]
                    if reset {
                        self.model.viewportTracker.reset()
                        self.model.novels = visible
                        newlyAdded = visible
                    } else {
                        let existing = Set(self.model.novels.map(\.id))
                        let fresh = visible.filter { !existing.contains($0.id) }
                        newlyAdded = fresh
                        self.model.novels.append(contentsOf: fresh)
                    }
                    self.cachedNovelsByMode[activeMode] = self.model.novels
                    if !newlyAdded.isEmpty {
                        self.aiFilterTasks.track(
                            SmartWorkAIFilterRunner.schedule(novels: newlyAdded) { [weak self] blockedIDs in
                                guard let self, self.fetchGeneration == gen, self.mode == activeMode else { return }
                                let plan = self.model.viewportTracker.planRemoval(
                                    blockedIDs: blockedIDs,
                                    orderedIDs: self.model.novels.map(\.id)
                                )
                                let removable = plan.allRemovable
                                guard !removable.isEmpty else { return }
                                if plan.shouldAnimate && !UIAccessibility.isReduceMotionEnabled {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        self.model.novels.removeAll { removable.contains($0.id) }
                                    }
                                } else {
                                    var tx = Transaction()
                                    tx.disablesAnimations = true
                                    withTransaction(tx) {
                                        self.model.novels.removeAll { removable.contains($0.id) }
                                    }
                                }
                                self.cachedNovelsByMode[activeMode] = self.model.novels
                            }
                        )
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.model.isLoading = false
                    if self.model.novels.isEmpty {
                        self.model.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    // MARK: - Actions & Navigation

    private func openNovel(novelId: Int, preloaded: PixivNovel?, startInReader: Bool = false, sourceGroup: String? = nil) {
        PixAPNovelZoomPresenter.present(
            novelId: novelId,
            preloadedNovel: preloaded,
            startInReader: startInReader,
            from: self,
            sourceGroup: sourceGroup
        )
    }

    private func openAuthor(user: PixivUser) {
        guard user.id > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
        let profile = UserProfileViewController(
            userId: user.id, initialName: user.name,
            initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: user.isFollowed,
            entrySourceMode: .novel
        )
        PixAPProfileZoomPresenter.present(profile, userId: user.id, from: self)
    }

    private func openSeries(seriesId: Int) {
        guard seriesId > 0 else { return }
        PixAPSeriesZoomPresenter.presentNovelSeries(seriesId: seriesId, from: self)
    }

    private func toggleNovelBookmark(novel: PixivNovel, isPrivate: Bool) {
        let rt = PixAPRuntime.shared
        let expectedScope = rt.auth.activeScopeSnapshot
        Task { [weak self] in
            guard let self else { return }
            guard await rt.auth.isLoggedIn() else {
                await MainActor.run { self.onRequestLogin?() }
                return
            }
            let target = isPrivate ? true : !novel.isBookmarked
            do {
                try await rt.api.setNovelBookmark(
                    novelId: novel.id,
                    bookmarked: target,
                    restrict: isPrivate ? "private" : "public",
                    expectedScope: expectedScope
                )
                if target {
                    NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                        novelId: novel.id, tags: novel.tags, isBookmarked: true, expectedScope: expectedScope, runtime: rt
                    )
                } else {
                    NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(
                        novelId: novel.id, expectedScope: expectedScope, runtime: rt
                    )
                }
                await MainActor.run {
                    NotificationCenter.default.post(
                        name: .pixapNovelBookmarkDidChange,
                        object: nil,
                        userInfo: ["novelId": novel.id, "bookmarked": target, "restrict": isPrivate ? "private" : "public"]
                    )
                    if isPrivate && target {
                        PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                    }
                }
            } catch {
                await MainActor.run { NativeHUD.showError(error.localizedDescription) }
            }
        }
    }
}

private struct HomeNovelScrollRootView: View {
    @ObservedObject var model: HomeNovelFeedViewController.FeedModel
    let onTapContinueCard: (InfuseNovelShelfCard) -> Void
    let onStartContinueCard: (InfuseNovelShelfCard) -> Void
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRefresh: () async -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: max(0, model.topSafeInset) + 8)
                        .id("home_novel_top_anchor")

                    if !model.continueCards.isEmpty {
                        VStack(alignment: .leading, spacing: PixAPLayoutTokens.shelfHeaderToCardsSpacing) {
                            Text(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"))
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(height: PixAPLayoutTokens.shelfPlainHeaderHeight, alignment: .leading)
                                .padding(.leading, model.horizontalMargin)
                                .padding(.trailing, model.trailingMargin)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: PixAPLayoutTokens.shelfTileSpacing) {
                                    ForEach(model.continueCards, id: \.id) { card in
                                        if model.isWideLayout {
                                            HomeContinueNovelPadCardView(
                                                card: card,
                                                language: lang,
                                                onTapCard: { onTapContinueCard(card) },
                                                onTapStart: { onStartContinueCard(card) }
                                            )
                                        } else {
                                            HomeContinueNovelCardView(card: card) {
                                                onTapContinueCard(card)
                                            }
                                        }
                                    }
                                }
                                .padding(.leading, model.horizontalMargin)
                                .padding(.trailing, model.trailingMargin)
                                .padding(.top, PixAPLayoutTokens.shelfRowTopInset)
                                .padding(.bottom, PixAPLayoutTokens.shelfRowBottomInset)
                            }
                        }
                        .padding(.top, PixAPLayoutTokens.shelfHostTopPadding)
                        .padding(.bottom, PixAPLayoutTokens.shelfHostBottomPadding + model.gridSpacing)
                    }

                    // Fixed 40pt resting slot for floating `推荐 | 最新` switcher (zero GeometryReader / onGeometryChange feedback during .zoom)
                    Color.clear
                        .frame(height: PixAPLayoutTokens.homeModeSwitcherSlotHeight)

                    Group {
                        if model.novels.isEmpty && model.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, PixAPLayoutTokens.homeLoadingIndicatorBelowSwitcherGap - PixAPLayoutTokens.homeContentGapBelowSwitcher)
                        } else if let err = model.errorMessage, model.novels.isEmpty {
                            VStack(spacing: 12) {
                                Text(err)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                                    .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                            .padding(.horizontal, 24)
                        } else if model.novels.isEmpty {
                            Text(PixAPL10n.text("empty_meow", language: lang, fallback: "这里什么也没有喵"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 48)
                        } else {
                            // 用户决策：iPad 首页小说列表采用双列同行严格等高卡片铺展（零外层 GeometryReader，末尾落单占左半列宽）；iPhone 保持单列。
                            if model.isWideLayout {
                                let pairs = Self.makeNovelPairs(model.novels)
                                LazyVStack(spacing: model.gridSpacing) {
                                    ForEach(pairs) { pair in
                                        HStack(alignment: .top, spacing: model.gridSpacing) {
                                            novelFeedCard(pair.left, isWide: true)
                                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                            if let right = pair.right {
                                                novelFeedCard(right, isWide: true)
                                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                            } else {
                                                Color.clear
                                                    .frame(maxWidth: .infinity)
                                            }
                                        }
                                        .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(.leading, model.horizontalMargin)
                                .padding(.trailing, model.trailingMargin)
                            } else {
                                LazyVStack(spacing: model.gridSpacing) {
                                    ForEach(model.novels, id: \.id) { novel in
                                        novelFeedCard(novel, isWide: false)
                                    }
                                }
                                .padding(.leading, model.horizontalMargin)
                                .padding(.trailing, model.trailingMargin)
                            }

                            if model.isLoading && !model.novels.isEmpty {
                                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
                            }
                        }
                    }
                    .padding(.top, PixAPLayoutTokens.homeContentGapBelowSwitcher)
                    .padding(.bottom, max(20, model.bottomSafeInset + 16))
                }
                .coordinateSpace(name: "home_novel_scroll_content")
            }
            .refreshable { await onRefresh() }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                onScrollOffsetChanged(newOffset)
            }
            .onChange(of: model.scrollToTopToken) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("home_novel_top_anchor", anchor: .top)
                }
            }
        }
    }

    private struct NovelRowPair: Identifiable {
        let left: PixivNovel
        let right: PixivNovel?
        var id: Int { left.id }
    }

    private static func makeNovelPairs(_ items: [PixivNovel]) -> [NovelRowPair] {
        var result: [NovelRowPair] = []
        result.reserveCapacity((items.count + 1) / 2)
        var idx = 0
        while idx < items.count {
            let left = items[idx]
            let right = (idx + 1 < items.count) ? items[idx + 1] : nil
            result.append(NovelRowPair(left: left, right: right))
            idx += 2
        }
        return result
    }

    @ViewBuilder
    private func novelFeedCard(_ novel: PixivNovel, isWide: Bool) -> some View {
        NovelCardRowView(
            novel: novel,
            allowAI: false,
            isLargeCover: isWide,
            zoomSourceGroup: "home_novel_feed",
            onTap: { onTapNovel(novel) },
            onTapAuthor: { onTapAuthor(novel) },
            onTapSeries: onTapSeries,
            onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
        )
        .onAppear {
            model.viewportTracker.didAppear(novel.id)
            if novel.id == model.novels.last?.id && model.hasMore && !model.isLoading {
                onLoadMore()
            }
        }
        .onDisappear {
            model.viewportTracker.didDisappear(novel.id)
        }
    }
}

// 用户决策：iPhone「继续阅读」小说卡采用全出血封面 + 右上角暗色磨砂进度角标 + 底部进度条，并接入标题翻译（零 GeometryReader 杜绝转场掉帧）。
private struct HomeContinueNovelCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let card: InfuseNovelShelfCard
    let onTap: () -> Void

    @State private var translatedTitle: String?
    @State private var titleHandle: TranslationHandle?
    @State private var translatedForID: Int?
    @State private var requestToken: UInt64 = 0

    private var displayTitle: String {
        guard TranslationService.shared.isFeatureAvailable,
              let tr = translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return card.title
        }
        return tr
    }

    var body: some View {
        let tile = PixAPLayoutTokens.continueReadingTileSize
        let _ = dynamicTypeSize
        let footerHeight = ArtworkGridCell.footerHeight(
            for: displayTitle, cardWidth: tile.width + 27,
            pureImageMode: false, hideAuthorName: false
        )
        let coverHeight = tile.height - footerHeight
        let corner = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        let isDark = colorScheme == .dark
        let coverMaskMode = card.coverMaskMode ?? "show"
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    NovelAsyncImageView(
                        source: coverMaskMode == "replace" ? nil : (card.coverPath ?? card.coverURL),
                        contentMode: .fill,
                        blurred: coverMaskMode == "mask"
                    )
                    .frame(width: tile.width, height: coverHeight)
                    .clipped()
                    .overlay {
                        if coverMaskMode != "show" {
                            NovelNsfwStarMaskOverlay(mode: coverMaskMode, seed: card.id)
                                .allowsHitTesting(false)
                        }
                    }
                    .novelZoomSource(id: card.id, group: "home_novel_continue")

                    if let badge = card.badgeText, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: PixAPLayoutTokens.badgeFontSize, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, PixAPLayoutTokens.badgeHorizontalPadding)
                            .padding(.vertical, PixAPLayoutTokens.badgeVerticalPadding)
                            .background(.ultraThinMaterial, in: Capsule())
                            .environment(\.colorScheme, .dark)
                            .padding(.top, PixAPLayoutTokens.badgeTopInset)
                            .padding(.trailing, PixAPLayoutTokens.badgeTrailingInset)
                    }

                    if let progress = card.progress, progress > 0 {
                        VStack {
                            Spacer()
                            ZStack(alignment: .leading) {
                                Color.black.opacity(0.35)
                                Color(uiColor: AppleThemeTokens.pixivBlue)
                                    .scaleEffect(x: min(max(progress, 0.04), 1.0), y: 1, anchor: .leading)
                            }
                            .frame(height: PixAPLayoutTokens.progressBarHeight)
                        }
                    }
                }
                .frame(width: tile.width, height: coverHeight)
                .clipped()

                VStack(alignment: .leading, spacing: 2) {
                    Text(displayTitle)
                        .font(Font(ArtworkGridCell.titleFont))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !card.authorName.isEmpty {
                        Text(card.authorName)
                            .font(Font(ArtworkGridCell.authorFont))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, PixAPLayoutTokens.cardFooterTextLeadingInset)
                .frame(width: tile.width, height: footerHeight, alignment: .leading)
                .background(Color.pixapCardBackground)
            }
            .frame(width: tile.width, height: tile.height)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                        lineWidth: PixAPLayoutTokens.cardBorderWidth
                    )
            )
            .shadow(
                color: Color.black.opacity(isDark ? 0 : Double(PixAPLayoutTokens.cardShadowOpacityLight)),
                radius: PixAPLayoutTokens.cardShadowRadius,
                y: PixAPLayoutTokens.cardShadowYOffset
            )
        }
        .buttonStyle(.plain)
        .onAppear {
            if translatedForID != card.id { triggerTitleTranslation() }
        }
        .onChange(of: card.id) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            titleHandle?.cancel()
            titleHandle = nil
        }
    }

    private func resetAndTranslate() {
        translatedForID = nil
        translatedTitle = nil
        triggerTitleTranslation()
    }

    private func triggerTitleTranslation() {
        requestToken &+= 1
        titleHandle?.cancel()
        titleHandle = nil
        translatedForID = card.id
        guard TranslationService.shared.canTranslate else { return }
        let raw = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let expected = requestToken
        titleHandle = TranslationService.shared.translate(
            text: raw,
            priority: .normal,
            context: TranslationContext(artworkTitle: raw, knownTags: [], isR18: card.isNsfw),
            debounceMs: 30
        ) { result in
            guard requestToken == expected else { return }
            if case .translated(let out, _) = result, out != raw {
                translatedTitle = out
            }
        }
    }
}

// 用户决策：iPad 小说「继续阅读」采用横版信息卡（左全高封面、右标题/作者/进度条与百分比/直达阅读按钮），接入标题翻译并消除 GeometryReader。
private struct HomeContinueNovelPadCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let card: InfuseNovelShelfCard
    let language: AppLanguage
    let onTapCard: () -> Void
    let onTapStart: () -> Void

    @State private var translatedTitle: String?
    @State private var titleHandle: TranslationHandle?
    @State private var translatedForID: Int?
    @State private var requestToken: UInt64 = 0

    private var displayTitle: String {
        guard TranslationService.shared.isFeatureAvailable,
              let tr = translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return card.title
        }
        return tr
    }

    var body: some View {
        let _ = dynamicTypeSize
        let corner = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        let coverMaskMode = card.coverMaskMode ?? "show"
        HStack(spacing: 14) {
            NovelAsyncImageView(
                source: coverMaskMode == "replace" ? nil : (card.coverPath ?? card.coverURL),
                contentMode: .fill,
                blurred: coverMaskMode == "mask"
            )
            .frame(width: 140, height: 204)
            .overlay {
                if coverMaskMode != "show" {
                    NovelNsfwStarMaskOverlay(mode: coverMaskMode, seed: card.id)
                        .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .novelZoomSource(id: card.id, group: "home_novel_continue")

            VStack(alignment: .leading, spacing: 5) {
                Text(displayTitle)
                    .font(Font(ArtworkGridCell.titleFont))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !card.authorName.isEmpty {
                    Text(card.authorName)
                        .font(Font(ArtworkGridCell.authorFont))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if let progress = card.progress, progress > 0 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(uiColor: .tertiarySystemFill))
                        Capsule()
                            .fill(Color(uiColor: AppleThemeTokens.pixivBlue))
                            .scaleEffect(x: min(max(progress, 0.04), 1.0), y: 1, anchor: .leading)
                    }
                    .clipShape(Capsule())
                    .frame(height: PixAPLayoutTokens.progressBarHeight)
                }

                HStack(spacing: 8) {
                    if let badge = card.badgeText, !badge.isEmpty {
                        Text(badge)
                            .font(.system(size: PixAPLayoutTokens.badgeFontSize, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Button(action: onTapStart) {
                        HStack(spacing: 4) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text(PixAPL10n.text("novel_continue_reading", language: language, fallback: "继续阅读"))
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(Color.accentColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.vertical, 2)
        }
        .padding(10)
        .frame(width: 360, height: PixAPLayoutTokens.continueReadingTileSize.height)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                    lineWidth: PixAPLayoutTokens.cardBorderWidth
                )
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0 : Double(PixAPLayoutTokens.cardShadowOpacityLight)),
            radius: PixAPLayoutTokens.cardShadowRadius,
            y: PixAPLayoutTokens.cardShadowYOffset
        )
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onTapGesture(perform: onTapCard)
        .onAppear {
            if translatedForID != card.id { triggerTitleTranslation() }
        }
        .onChange(of: card.id) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            titleHandle?.cancel()
            titleHandle = nil
        }
    }

    private func resetAndTranslate() {
        translatedForID = nil
        translatedTitle = nil
        triggerTitleTranslation()
    }

    private func triggerTitleTranslation() {
        requestToken &+= 1
        titleHandle?.cancel()
        titleHandle = nil
        translatedForID = card.id
        guard TranslationService.shared.canTranslate else { return }
        let raw = card.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let expected = requestToken
        titleHandle = TranslationService.shared.translate(
            text: raw,
            priority: .normal,
            context: TranslationContext(artworkTitle: raw, knownTags: [], isR18: card.isNsfw),
            debounceMs: 30
        ) { result in
            guard requestToken == expected else { return }
            if case .translated(let out, _) = result, out != raw {
                translatedTitle = out
            }
        }
    }
}


// MARK: - Account-Scoped Continue Reading Metadata Store

@MainActor
enum HomeNovelContinueMetadataStore {
    struct Record: Codable, Equatable, Sendable {
        struct Tag: Codable, Equatable, Sendable {
            let name: String
            let translatedName: String?
        }

        let novelId: Int
        var userId: Int
        var title: String
        var userName: String
        var coverURL: String
        var seriesTitle: String
        var caption: String
        var xRestrict: Int
        var isAI: Bool
        var tags: [Tag]
        var updatedAtMs: Int64
        var needsDetailHeal: Bool

        var requiresCoverOrMetadataHeal: Bool {
            coverURL.isEmpty || coverURL.hasPrefix("/") || needsDetailHeal
        }

        static func canonicalRemoteCoverURL(from raw: String?) -> String {
            let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty,
                  !trimmed.hasPrefix("/"),
                  !trimmed.lowercased().hasPrefix("file://") else {
                return ""
            }
            return trimmed
        }

        func asFilterNovel() -> PixivNovel {
            PixivNovel(
                id: novelId,
                title: title,
                caption: caption,
                xRestrict: xRestrict,
                imageUrls: PixivImageUrls(squareMedium: coverURL, medium: coverURL, large: coverURL),
                tags: tags.map { PixivTag(name: $0.name, translatedName: $0.translatedName) },
                user: PixivUser(id: userId, name: userName),
                series: PixivNovelSeriesRef(id: nil, title: seriesTitle.isEmpty ? nil : seriesTitle),
                isXRestricted: xRestrict >= 1,
                novelAIType: isAI ? 2 : 1
            )
        }
    }

    private static let keyPrefix = "pixap.home_novel_continue_meta."
    private static let legacyClaimedKey = "pixap.home_novel_continue_meta.legacy_history_claimed"
    private static let maxStoredEntries = 24

    private static func storageKey(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> String {
        "\(keyPrefix)\(scope.isDemoMode ? "demo" : "live").\(scope.userId ?? "guest")"
    }

    static func loadRecords(for scope: AuthSessionManager.ActiveAccountScopeSnapshot = PixAPRuntime.shared.auth.activeScopeSnapshot) -> [Record] {
        let key = storageKey(for: scope)
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([Record].self, from: data) {
            return decoded
        }

        // First-time smooth migration: only the active logged-in real account claims legacy novel history once;
        // switching accounts, guest mode, and demo mode stay strictly isolated.
        if !scope.isDemoMode,
           let uid = scope.userId, !uid.isEmpty,
           !UserDefaults.standard.bool(forKey: legacyClaimedKey) {
            UserDefaults.standard.set(true, forKey: legacyClaimedKey)
            let legacy = Array(((try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []).prefix(10))
            let migrated: [Record] = legacy.map { item in
                Record(
                    novelId: item.novelId,
                    userId: item.userId,
                    title: item.title,
                    userName: item.userName,
                    coverURL: Record.canonicalRemoteCoverURL(from: item.pictureUrl),
                    seriesTitle: "",
                    caption: "",
                    xRestrict: 0,
                    isAI: false,
                    tags: [],
                    updatedAtMs: item.time,
                    needsDetailHeal: true
                )
            }
            saveRecords(migrated, forKey: key)
            return migrated
        }

        return []
    }

    static func upsert(novel: PixivNovel, expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil) {
        let liveScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) {
            return
        }
        guard novel.id > 0 else { return }
        let key = storageKey(for: liveScope)
        var records = loadRecords(for: liveScope)
        let remoteMedium = Record.canonicalRemoteCoverURL(from: novel.imageUrls.medium)
        let remoteCover = remoteMedium.isEmpty
            ? Record.canonicalRemoteCoverURL(from: novel.imageUrls.large)
            : remoteMedium
        let record = Record(
            novelId: novel.id,
            userId: novel.user.id,
            title: novel.title,
            userName: novel.user.name,
            coverURL: remoteCover,
            seriesTitle: novel.series.title ?? "",
            caption: novel.caption,
            xRestrict: novel.xRestrict,
            isAI: novel.isAI,
            tags: novel.tags.map { Record.Tag(name: $0.name, translatedName: $0.translatedName) },
            updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            needsDetailHeal: remoteCover.isEmpty
        )
        records.removeAll { $0.novelId == novel.id }
        records.insert(record, at: 0)
        if records.count > maxStoredEntries {
            records = Array(records.prefix(maxStoredEntries))
        }
        saveRecords(records, forKey: key)
    }

    @discardableResult
    static func applyHealedNovel(_ novel: PixivNovel, expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot) -> Bool {
        let liveScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        guard liveScope.matchesActiveSession(expectedScope) else { return false }
        let key = storageKey(for: liveScope)
        var records = loadRecords(for: liveScope)
        guard let idx = records.firstIndex(where: { $0.novelId == novel.id }) else { return false }
        let remoteMedium = Record.canonicalRemoteCoverURL(from: novel.imageUrls.medium)
        let remoteCover = remoteMedium.isEmpty
            ? Record.canonicalRemoteCoverURL(from: novel.imageUrls.large)
            : remoteMedium
        records[idx].userId = novel.user.id
        records[idx].title = novel.title
        records[idx].userName = novel.user.name
        if !remoteCover.isEmpty {
            records[idx].coverURL = remoteCover
        }
        records[idx].seriesTitle = novel.series.title ?? ""
        records[idx].caption = novel.caption
        records[idx].xRestrict = novel.xRestrict
        records[idx].isAI = novel.isAI
        records[idx].tags = novel.tags.map { Record.Tag(name: $0.name, translatedName: $0.translatedName) }
        records[idx].needsDetailHeal = false
        saveRecords(records, forKey: key)
        return true
    }

    private static func saveRecords(_ records: [Record], forKey key: String) {
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}
