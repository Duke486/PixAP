import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Home → 小说 (Novel) tab embedded inside `HomeContainerViewController`.
///
/// Features:
/// - Infuse-style 「继续阅读」 horizontal shelf at the top (driven by local `NovelHistoryStore`,
///   hidden cleanly when empty).
/// - Single-layer `LiquidGlassSegmentedControl` (`推荐 | 最新`, backed by `/v1/novel/recommended` and `/v1/novel/new`).
/// - Reuses `NovelCardRowView` and opens `NovelReaderViewController` directly.
// 用户决策：3.0 首页「小说」Tab 顶部内置 Infuse 风格「继续阅读」横滑栏，下接「推荐 / 最新」（含 /v1/novel/new）与原生小说卡片列表。
@MainActor
final class HomeNovelFeedViewController: UIViewController {
    private enum FeedMode: Int, CaseIterable {
        case recommended = 0
        case newest = 1
    }

    @MainActor
    fileprivate final class Model: ObservableObject {
        @Published var novels: [PixivNovel] = []
        @Published var isLoading = false
        @Published var errorMessage: String?
        @Published var hasMore = false
        @Published var revision: Int = 0
    }

    private let model = Model()
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private let continueShelf = InfuseHorizontalShelfView()
    private let switcherContainer = UIView()
    // 用户决策：全项目悬浮分段切换器统一采用单层真液态玻璃 LiquidGlassSegmentedControl。
    private let segmentedControl = LiquidGlassSegmentedControl()
    private var switcherCenterX: NSLayoutConstraint!
    private var switcherLeading: NSLayoutConstraint!
    private let refreshControl = UIRefreshControl()
    private var listHostController: UIHostingController<HomeNovelListHostView>?
    private var listHeightConstraint: NSLayoutConstraint?

    private var mode: FeedMode = .recommended
    private var nextURLByMode: [FeedMode: String?] = [:]
    private var cachedNovelsByMode: [FeedMode: [PixivNovel]] = [:]
    private var continueCards: [InfuseNovelShelfCard] = []
    private var fetchGeneration = 0
    private var pendingRefetch = false

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyInsets()
        }
    }

    var onRequestLogin: (() -> Void)?
    var primaryScrollView: UIScrollView { scrollView }

    init() { super.init(nibName: nil, bundle: nil) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit { NotificationCenter.default.removeObserver(self) }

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
        updateSwitcherAlignment()
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = scrollView.adjustedContentInset
        scrollView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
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
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.backgroundColor = .clear
        scrollView.alwaysBounceVertical = true
        scrollView.contentInsetAdjustmentBehavior = .never
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        scrollView.refreshControl = refreshControl
        view.addSubview(scrollView)

        stackView.axis = .vertical
        stackView.spacing = 8
        stackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stackView)

        continueShelf.isHidden = true
        continueShelf.onSelectNovel = { [weak self] card, _ in
            self?.openNovel(novelId: card.id, preloaded: nil)
        }
        stackView.addArrangedSubview(continueShelf)

        switcherContainer.translatesAutoresizingMaskIntoConstraints = false
        switcherContainer.backgroundColor = .clear
        segmentedControl.preferredControlHeight = 36
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.addTarget(self, action: #selector(handleModeChange), for: .valueChanged)
        switcherContainer.addSubview(segmentedControl)

        switcherCenterX = segmentedControl.centerXAnchor.constraint(equalTo: switcherContainer.centerXAnchor)
        switcherLeading = segmentedControl.leadingAnchor.constraint(equalTo: switcherContainer.leadingAnchor, constant: 16)
        switcherLeading.isActive = false

        NSLayoutConstraint.activate([
            switcherContainer.heightAnchor.constraint(equalToConstant: 46),
            switcherCenterX,
            segmentedControl.centerYAnchor.constraint(equalTo: switcherContainer.centerYAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: 36),
        ])
        stackView.addArrangedSubview(switcherContainer)
        rebuildModeTitles()

        let listView = HomeNovelListHostView(
            model: model,
            onTapNovel: { [weak self] novel in self?.openNovel(novelId: novel.id, preloaded: novel) },
            onTapAuthor: { [weak self] novel in self?.openAuthor(user: novel.user) },
            onTapSeries: { [weak self] seriesId in self?.openSeries(seriesId: seriesId) },
            onToggleBookmark: { [weak self] novel, isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) },
            onRetry: { [weak self] in self?.fetchNovels(reset: true) },
            onLoadMore: { [weak self] in self?.fetchNovels(reset: false) }
        )
        let host = UIHostingController(rootView: listView)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.sizingOptions = [.intrinsicContentSize]
        addChild(host)
        stackView.addArrangedSubview(host.view)
        host.didMove(toParent: self)
        listHostController = host

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 6),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -16),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    private func rebuildModeTitles() {
        let lang = PixAPRuntime.shared.settings.language
        segmentedControl.configure(
            titles: [
                PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                PixAPL10n.text("home_novel_tab_newest", language: lang, fallback: "最新"),
            ],
            selectedIndex: mode.rawValue
        )
    }

    private func updateSwitcherAlignment() {
        let isWide = view.bounds.width >= 600
        let leftInset = max(16, view.safeAreaInsets.left + 12)
        switcherLeading.constant = leftInset
        switcherCenterX.isActive = !isWide
        switcherLeading.isActive = isWide
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let insets = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom, right: 0)
        if scrollView.contentInset != insets {
            scrollView.contentInset = insets
            scrollView.verticalScrollIndicatorInsets = insets
        }
        let hInset = max(16, safe.left + 12)
        continueShelf.updateHorizontalInset(hInset)
    }

    private func observeNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleNovelBookmarkChanged(_:)), name: .pixapNovelBookmarkDidChange, object: nil)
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
        continueCards = cards
        guard isViewLoaded else { return }
        continueShelf.isHidden = cards.isEmpty
        if !cards.isEmpty {
            let lang = PixAPRuntime.shared.settings.language
            continueShelf.configure(
                header: InfuseShelfHeaderConfig(
                    title: PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读")
                ),
                items: cards.map { .novel($0) },
                tileSize: CGSize(width: 118, height: 184),
                nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
                hasMore: false
            )
        }
    }

    // MARK: - Data Fetching

    @objc private func handleRefresh() {
        reloadContinueReading()
        fetchNovels(reset: true)
    }

    @objc private func handleModeChange() {
        guard let next = FeedMode(rawValue: segmentedControl.selectedSegmentIndex), next != mode else {
            scrollToTop()
            return
        }
        cachedNovelsByMode[mode] = model.novels
        mode = next
        if let cached = cachedNovelsByMode[next], !cached.isEmpty {
            model.novels = cached
            model.hasMore = (nextURLByMode[next] ?? nil)?.isEmpty == false
            model.errorMessage = nil
            return
        }
        model.novels = []
        fetchNovels(reset: true)
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) {
                rebuildModeTitles()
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
        Task { [weak self] in
            guard let self else { return }
            do {
                let api = PixAPRuntime.shared.api
                let resp: PixivNovelListResponse = activeMode == .recommended
                    ? try await api.getNovelRecommended(nextURL: cursor)
                    : try await api.getNewNovels(nextURL: cursor)
                let visible = NovelContentFilter.filterNovels(resp.novels, allowAI: false)
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.model.isLoading = false
                    self.refreshControl.endRefreshing()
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
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.model.isLoading = false
                    self.refreshControl.endRefreshing()
                    if self.model.novels.isEmpty {
                        self.model.errorMessage = error.localizedDescription
                    }
                }
            }
        }
    }

    // MARK: - Actions & Navigation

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

private struct HomeNovelListHostView: View {
    @ObservedObject var model: HomeNovelFeedViewController.Model
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        LazyVStack(spacing: 10) {
            if model.novels.isEmpty && model.isLoading {
                ProgressView()
                    .padding(.top, 44)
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
                    .padding(.horizontal, 14)
                    .onAppear {
                        if novel.id == model.novels.last?.id && model.hasMore {
                            onLoadMore()
                        }
                    }
                }
                if model.isLoading && !model.novels.isEmpty {
                    ProgressView().padding(.vertical, 16)
                }
            }
        }
        .padding(.bottom, 16)
    }
}
