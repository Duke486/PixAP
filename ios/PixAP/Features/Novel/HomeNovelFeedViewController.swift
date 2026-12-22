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
        @Published var horizontalMargin: CGFloat = 14
        @Published var scrollToTopToken: Int = 0
    }

    private let model = FeedModel()
    private var hostController: UIHostingController<HomeNovelScrollRootView>?
    private var floatingModeSwitcher: HomeFloatingModeSwitcherOverlay?

    private var mode: FeedMode = .recommended
    private var nextURLByMode: [FeedMode: String?] = [:]
    private var cachedNovelsByMode: [FeedMode: [PixivNovel]] = [:]
    private var fetchGeneration = 0
    private var activeFetchTask: Task<Void, Never>?
    private var pendingRefetch = false
    private var lastScrollOffsetPastTop: CGFloat = 0
    private var measuredSwitcherRestY: CGFloat?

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
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset
        buildHierarchy()
        observeNotifications()
        reloadContinueReading()
        applyInsets()
        fetchNovels(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadContinueReading()
        if pendingRefetch {
            pendingRefetch = false
            fetchNovels(reset: true)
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
        reloadContinueReading()
        fetchNovels(reset: true)
    }

    // MARK: - Hierarchy

    private func buildHierarchy() {
        let root = HomeNovelScrollRootView(
            model: model,
            onTapContinueCard: { [weak self] card in self?.openNovel(novelId: card.id, preloaded: nil) },
            onTapNovel: { [weak self] novel in self?.openNovel(novelId: novel.id, preloaded: novel) },
            onTapAuthor: { [weak self] novel in self?.openAuthor(user: novel.user) },
            onTapSeries: { [weak self] sid in self?.openSeries(seriesId: sid) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onRefresh: { [weak self] in await self?.handlePullToRefresh() },
            onRetry: { [weak self] in self?.fetchNovels(reset: true) },
            onLoadMore: { [weak self] in self?.fetchNovels(reset: false) },
            onScrollOffsetChanged: { [weak self] offsetPastTop in
                guard let self else { return }
                self.lastScrollOffsetPastTop = offsetPastTop
                self.floatingModeSwitcher?.handleScroll(
                    topPinnedY: self.view.safeAreaInsets.top + 4,
                    restingOffsetY: self.switcherRestingOffsetY(),
                    scrollOffsetPastTop: offsetPastTop
                )
            },
            onSwitcherRestYChanged: { [weak self] restY in
                guard let self else { return }
                if abs((self.measuredSwitcherRestY ?? -1) - restY) > 0.5 {
                    self.measuredSwitcherRestY = restY
                    self.applyInsets()
                }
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
        if let measured = measuredSwitcherRestY { return max(4, measured) }
        return model.continueCards.isEmpty ? 4 : 242
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let additional = additionalSafeAreaInsets.left
        let systemLeft = max(0, safe.left - additional)
        let hInset = max(14, max(systemLeft, additional) + 12)
        if abs(model.topSafeInset - safe.top) > 0.5 { model.topSafeInset = safe.top }
        if abs(model.bottomSafeInset - safe.bottom) > 0.5 { model.bottomSafeInset = safe.bottom }
        if abs(model.horizontalMargin - hInset) > 0.5 { model.horizontalMargin = hInset }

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

    private func reloadContinueReading() {
        let recent = Array(((try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []).prefix(10))
        let core = NativeCoreService.shared
        let cards: [InfuseNovelShelfCard] = recent.map { item in
            let (p, u) = core.resolveLocalOrRemote(item.pictureUrl)
            return InfuseNovelShelfCard(
                id: item.novelId,
                title: item.title,
                authorName: item.userName,
                coverURL: u,
                coverPath: p,
                progress: nil,
                badgeText: nil,
                isNsfw: false
            )
        }
        if cards != model.continueCards {
            model.continueCards = cards
            applyInsets()
        }
    }

    // MARK: - Data Fetching

    private func handlePullToRefresh() async {
        reloadContinueReading()
        fetchNovels(reset: true)
        await activeFetchTask?.value
    }

    private func switchMode(to next: FeedMode) {
        guard next != mode else {
            scrollToTop()
            return
        }
        activeFetchTask?.cancel()
        cachedNovelsByMode[mode] = model.novels
        mode = next
        floatingModeSwitcher?.setSelectedIndex(next.rawValue, animated: true)
        if let cached = cachedNovelsByMode[next], !cached.isEmpty {
            model.novels = cached
            model.hasMore = (nextURLByMode[next] ?? nil)?.isEmpty == false
            model.errorMessage = nil
            model.isLoading = false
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
                reloadContinueReading()
                model.revision &+= 1
            }
            guard cat.requiresFeedRefetch else { return }
        }
        cachedNovelsByMode.removeAll()
        nextURLByMode.removeAll()
        reloadContinueReading()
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
                let visible = NovelContentFilter.filterNovels(resp.novels, allowAI: false)
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.model.isLoading = false
                    self.nextURLByMode[activeMode] = resp.nextUrl
                    self.model.hasMore = resp.nextUrl?.isEmpty == false
                    if reset {
                        self.model.novels = visible
                    } else {
                        let existing = Set(self.model.novels.map(\.id))
                        self.model.novels.append(contentsOf: visible.filter { !existing.contains($0.id) })
                    }
                    self.cachedNovelsByMode[activeMode] = self.model.novels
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

    private func openNovel(novelId: Int, preloaded: PixivNovel?) {
        PixAPNovelZoomPresenter.present(
            novelId: novelId,
            preloadedNovel: preloaded,
            from: self
        )
    }

    private func openAuthor(user: PixivUser) {
        guard user.id > 0 else { return }
        let (p, u) = NativeCoreService.shared.resolveLocalOrRemote(user.profileImageUrls.medium)
        let profile = UserProfileViewController(
            userId: user.id, initialName: user.name,
            initialAvatarPath: p, initialAvatarUrl: u, initialFollowed: user.isFollowed
        )
        let nav = UINavigationController(rootViewController: profile)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func openSeries(seriesId: Int) {
        guard seriesId > 0 else { return }
        let vc = NovelSeriesViewController(seriesId: seriesId)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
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
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRefresh: () async -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void
    let onSwitcherRestYChanged: (CGFloat) -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear
                        .frame(height: max(0, model.topSafeInset) + 4)
                        .id("home_novel_top_anchor")

                    if !model.continueCards.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读"))
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, model.horizontalMargin)

                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 12) {
                                    ForEach(model.continueCards, id: \.id) { card in
                                        HomeContinueNovelCardView(card: card) {
                                            onTapContinueCard(card)
                                        }
                                    }
                                }
                                .padding(.horizontal, model.horizontalMargin)
                                .padding(.vertical, 2)
                            }
                        }
                        .padding(.bottom, 10)
                    }

                    // Measured 40pt resting slot for floating `推荐 | 最新` switcher with symmetric 10pt bottom clearance
                    Color.clear
                        .frame(height: 40)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .named("home_novel_scroll_content")).minY
                        } action: { _, slotMinY in
                            let relativeY = max(4, slotMinY - model.topSafeInset)
                            onSwitcherRestYChanged(relativeY)
                        }

                    LazyVStack(spacing: 10) {
                        if model.novels.isEmpty && model.isLoading {
                            ProgressView().padding(.top, 48)
                        } else if let err = model.errorMessage, model.novels.isEmpty {
                            VStack(spacing: 12) {
                                Text(err)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(.top, 48)
                            .padding(.horizontal, 24)
                        } else if model.novels.isEmpty {
                            Text(PixAPL10n.text("home_novel_empty", language: lang, fallback: "暂无小说内容"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.top, 60)
                        } else {
                            ForEach(model.novels, id: \.id) { novel in
                                NovelCardRowView(
                                    novel: novel,
                                    allowAI: false,
                                    onTap: { onTapNovel(novel) },
                                    onTapAuthor: { onTapAuthor(novel) },
                                    onTapSeries: onTapSeries,
                                    onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
                                )
                                .padding(.horizontal, model.horizontalMargin)
                                .onAppear {
                                    if novel.id == model.novels.last?.id && model.hasMore && !model.isLoading {
                                        onLoadMore()
                                    }
                                }
                            }
                            if model.isLoading && !model.novels.isEmpty {
                                ProgressView().padding(.vertical, 16)
                            }
                        }
                    }
                    .padding(.top, 10)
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
}

private struct HomeContinueNovelCardView: View {
    let card: InfuseNovelShelfCard
    let onTap: () -> Void
    @State private var coverImage: UIImage?

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                    }
                }
                .frame(width: 128, height: 146)
                .clipped()

                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !card.authorName.isEmpty {
                        Text(card.authorName)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .frame(width: 128, alignment: .leading)
                .background(Color.pixapCardBackground)
            }
            .frame(width: 128)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.25), lineWidth: 0.5)
            )
            .novelZoomSource(id: card.id)
        }
        .buttonStyle(.plain)
        .task(id: card.id) {
            if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: card.coverPath, url: card.coverURL, blurred: false, maxPixelDimension: 360
            ) {
                coverImage = cached
                return
            }
            _ = NativeArtworkImageLoader.shared.loadImage(
                path: card.coverPath, url: card.coverURL, blurred: false, maxPixelDimension: 360
            ) { img in
                if let img { coverImage = img }
            }
        }
    }
}
