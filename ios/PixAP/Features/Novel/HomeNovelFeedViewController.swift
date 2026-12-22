import PixAPCore
import SwiftUI
import UIKit

/// 3.0 Home → 小说 (Novel) tab embedded inside `HomeContainerViewController`.
///
/// Built on a native self-sizing `UICollectionView` (`UICollectionViewCompositionalLayout` +
/// `UIHostingConfiguration`) so novel feeds never suffer from `UIHostingController` intrinsic-height
/// collapse inside `UIScrollView`, while delivering 120Hz cell reuse and identical `推荐 / 最新`
/// single-layer Liquid Glass switcher chrome across Home Illust / Manga / Novel.
// 用户决策：3.0 首页「小说」Tab 顶部内置 Infuse 风格「继续阅读」横滑栏，下接「推荐 / 最新」（含 /v1/novel/new）与原生小说卡片列表。
@MainActor
final class HomeNovelFeedViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private enum FeedMode: Int, CaseIterable {
        case recommended = 0
        case newest = 1
    }

    private enum Section: Int, CaseIterable {
        case header
        case novels
    }

    private enum HeaderRow {
        case continueReading
        case modeSwitcher
    }

    private static let novelCellReuseID = "HomeNovelCardHostingCell"

    let collectionView: UICollectionView
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var mode: FeedMode = .recommended
    private var novels: [PixivNovel] = []
    private var nextURLByMode: [FeedMode: String?] = [:]
    private var cachedNovelsByMode: [FeedMode: [PixivNovel]] = [:]
    private var continueCards: [InfuseNovelShelfCard] = []
    private var isLoading = false
    private var fetchGeneration = 0
    private var pendingRefetch = false
    private var translationRevision = 0

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyInsets()
        }
    }

    var onRequestLogin: (() -> Void)?
    var primaryScrollView: UIScrollView { collectionView }

    private var headerRows: [HeaderRow] {
        var rows: [HeaderRow] = []
        if !continueCards.isEmpty { rows.append(.continueReading) }
        rows.append(.modeSwitcher)
        return rows
    }

    init() {
        let layout = Self.makeLayout()
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit { NotificationCenter.default.removeObserver(self) }

    private static func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { sectionIndex, _ in
            guard let section = Section(rawValue: sectionIndex) else { return nil }
            switch section {
            case .header:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0),
                    heightDimension: .estimated(120)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 6
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 4, trailing: 0)
                return sec
            case .novels:
                let itemSize = NSCollectionLayoutSize(
                    widthDimension: .fractionalWidth(1.0),
                    heightDimension: .estimated(176)
                )
                let item = NSCollectionLayoutItem(layoutSize: itemSize)
                let group = NSCollectionLayoutGroup.vertical(layoutSize: itemSize, subitems: [item])
                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 10
                sec.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 0, bottom: 16, trailing: 0)
                return sec
            }
        }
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
        let insets = collectionView.adjustedContentInset
        collectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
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
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            InfuseHorizontalShelfCollectionCell.self,
            forCellWithReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID
        )
        collectionView.register(
            HomeSubModeSwitcherCell.self,
            forCellWithReuseIdentifier: HomeSubModeSwitcherCell.reuseID
        )
        collectionView.register(UICollectionViewCell.self, forCellWithReuseIdentifier: Self.novelCellReuseID)
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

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
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 64),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func horizontalMargin() -> CGFloat {
        let additional = additionalSafeAreaInsets.left
        let systemLeft = max(0, view.safeAreaInsets.left - additional)
        return max(14, max(systemLeft, additional) + 12)
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let insets = UIEdgeInsets(top: safe.top, left: 0, bottom: safe.bottom + 8, right: 0)
        if collectionView.contentInset != insets {
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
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
        if cards != continueCards {
            continueCards = cards
            if isViewLoaded {
                collectionView.reloadData()
            }
        }
    }

    // MARK: - Data Fetching

    @objc private func handleRefresh() {
        reloadContinueReading()
        fetchNovels(reset: true)
    }

    private func switchMode(to next: FeedMode) {
        guard next != mode else {
            scrollToTop()
            return
        }
        cachedNovelsByMode[mode] = novels
        mode = next
        if let cached = cachedNovelsByMode[next], !cached.isEmpty {
            novels = cached
            errorStateView.hide()
            collectionView.reloadData()
            updateEmptyState()
            return
        }
        novels = []
        collectionView.reloadData()
        fetchNovels(reset: true)
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        translationRevision &+= 1
        collectionView.reloadData()
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.contains(.language) {
                translationRevision &+= 1
                reloadContinueReading()
                collectionView.reloadData()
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
        var modifiedIndexPaths: [IndexPath] = []
        for idx in novels.indices where novels[idx].id == nid {
            novels[idx].isBookmarked = bookmarked
            modifiedIndexPaths.append(IndexPath(item: idx, section: Section.novels.rawValue))
        }
        if !modifiedIndexPaths.isEmpty {
            collectionView.reloadItems(at: modifiedIndexPaths)
        }
    }

    private func fetchNovels(reset: Bool) {
        if reset {
            fetchGeneration += 1
            isLoading = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if novels.isEmpty { loadingIndicator.startAnimating() }
        } else {
            guard !isLoading, let next = nextURLByMode[mode] ?? nil, !next.isEmpty else { return }
            isLoading = true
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
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.nextURLByMode[activeMode] = resp.nextUrl
                    if reset {
                        self.novels = visible
                    } else {
                        let existing = Set(self.novels.map(\.id))
                        self.novels.append(contentsOf: visible.filter { !existing.contains($0.id) })
                    }
                    self.cachedNovelsByMode[activeMode] = self.novels
                    self.collectionView.reloadData()
                    self.updateEmptyState()
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    if self.novels.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchNovels(reset: true)
                        }
                    }
                }
            }
        }
    }

    private func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("home_novel_empty", language: lang, fallback: "暂无小说内容")
        emptyLabel.isHidden = !novels.isEmpty || isLoading || !errorStateView.isHidden
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int { Section.allCases.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .header: return headerRows.count
        case .novels: return novels.count
        case .none: return 0
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let hInset = horizontalMargin()
        switch Section(rawValue: indexPath.section) {
        case .header:
            switch headerRows[indexPath.item] {
            case .continueReading:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID, for: indexPath
                ) as! InfuseHorizontalShelfCollectionCell
                let lang = PixAPRuntime.shared.settings.language
                cell.shelfView.updateHorizontalInset(hInset)
                cell.shelfView.configure(
                    header: InfuseShelfHeaderConfig(
                        title: PixAPL10n.text("continue_reading", language: lang, fallback: "继续阅读")
                    ),
                    items: continueCards.map { .novel($0) },
                    tileSize: CGSize(width: 126, height: 196),
                    nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
                    hasMore: false
                )
                cell.shelfView.onSelectNovel = { [weak self] card, _ in
                    self?.openNovel(novelId: card.id, preloaded: nil)
                }
                return cell

            case .modeSwitcher:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeSubModeSwitcherCell.reuseID, for: indexPath
                ) as! HomeSubModeSwitcherCell
                let lang = PixAPRuntime.shared.settings.language
                let titles = [
                    PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                    PixAPL10n.text("home_novel_tab_newest", language: lang, fallback: "最新"),
                ]
                cell.configure(
                    titles: titles,
                    selectedIndex: mode.rawValue,
                    alignLeading: view.bounds.width >= 600,
                    leadingInset: hInset
                )
                cell.onChange = { [weak self] idx in
                    if let target = FeedMode(rawValue: idx) {
                        self?.switchMode(to: target)
                    }
                }
                return cell
            }

        case .novels:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Self.novelCellReuseID, for: indexPath)
            let novel = novels[indexPath.item]
            let rev = translationRevision
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = UIHostingConfiguration {
                NovelCardRowView(
                    novel: novel,
                    allowAI: false,
                    onTap: { [weak self] in self?.openNovel(novelId: novel.id, preloaded: novel) },
                    onTapAuthor: { [weak self] in self?.openAuthor(user: novel.user) },
                    onTapSeries: { [weak self] sid in self?.openSeries(seriesId: sid) },
                    onToggleBookmark: { [weak self] isPrivate in self?.toggleNovelBookmark(novel: novel, isPrivate: isPrivate) }
                )
                .id("\(novel.id)_\(novel.isBookmarked)_\(rev)")
            }
            .margins(.leading, hInset)
            .margins(.trailing, max(14, view.safeAreaInsets.right + 12))
            .margins(.vertical, 0)
            return cell

        case .none:
            return UICollectionViewCell()
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if Section(rawValue: indexPath.section) == .novels,
           indexPath.item >= max(0, novels.count - 5) {
            fetchNovels(reset: false)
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
