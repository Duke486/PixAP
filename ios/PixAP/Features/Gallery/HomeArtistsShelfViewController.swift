import PixAPCore
import UIKit

/// 3.0 Home → 画师 (Recommended Artists) tab built on cardless Infuse-style horizontal shelves.
///
/// Each artist occupies one borderless horizontal shelf preloading 3–4 recent artworks and
/// lazily fetching up to ~10 artworks on horizontal scroll, with full native `.zoom` 一镜到底.
// 用户决策：首页「画师」Tab 采用 Infuse 风格无外框横滑栏，一位画师占一行，初始预载 3–4 张、横滑按需加载至约 10 张，支持关注与长按悄悄关注。
final class HomeArtistsShelfViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout,
    ArtworkZoomSourceProviding
{
    private struct ArtistShelfRow: Equatable {
        let userId: Int
        let name: String
        let account: String
        let bio: String?
        let avatarPath: String?
        let avatarURL: String?
        var isFollowed: Bool
        var artworks: [ArtworkCardItem]
        var nextWorkURL: String?
        var didAttemptFullFetch: Bool
        var isLoadingMoreWorks: Bool

        var hasMoreWorks: Bool {
            guard artworks.count < InfuseHorizontalShelfView.defaultMaxItems else { return false }
            if !didAttemptFullFetch { return true }
            return nextWorkURL?.isEmpty == false
        }

        func formattedSubtitle(language: AppLanguage) -> String? {
            if let bio = bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                return bio
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleanAccount.isEmpty ? "ID \(userId)" : "@\(cleanAccount)"
        }
    }

    private let layout: UICollectionViewFlowLayout
    let collectionView: UICollectionView
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var rows: [ArtistShelfRow] = []
    private var nextPageURL: String?
    private var isLoading = false
    private var fetchGeneration = 0
    private var lastSyncedWidth: CGFloat = 0
    private var pendingRefetch = false
    private weak var activePager: ArtworkPagerViewController?
    private var activeZoomRowUserId: Int?
    private var inFlightWorkFetchUserIds: Set<Int> = []
    private var followGenerationByUserId: [Int: UInt64] = [:]
    private var bookmarkSync = FeedBookmarkSyncTracker()

    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue, isViewLoaded else { return }
            additionalSafeAreaInsets.left = railInset
            applyInsets()
        }
    }

    var onRequestLogin: (() -> Void)?
    var primaryScrollView: UIScrollView { collectionView }

    init() {
        let fl = UICollectionViewFlowLayout()
        fl.scrollDirection = .vertical
        fl.minimumLineSpacing = 4
        self.layout = fl
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: fl)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init()") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        additionalSafeAreaInsets.left = railInset

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            InfuseHorizontalShelfCollectionCell.self,
            forCellWithReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID
        )
        collectionView.translatesAutoresizingMaskIntoConstraints = false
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
            loadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: PixAPLayoutTokens.homeLoadingIndicatorTopOffset),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreChanged(_:)), name: .pixapAccountDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationChanged), name: .pixapTranslationCacheDidClear, object: nil)
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleBookmarkDidChange(_:)))

        applyInsets()
        fetchArtists(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if pendingRefetch {
            pendingRefetch = false
            fetchArtists(reset: true)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pauseBackgroundLoading()
    }

    func pauseBackgroundLoading() {
        for cell in collectionView.visibleCells {
            (cell as? InfuseHorizontalShelfCollectionCell)?.shelfView.cancelInFlightImageLoads()
        }
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyInsets()
        if abs(view.bounds.width - lastSyncedWidth) > 1 {
            lastSyncedWidth = view.bounds.width
            layout.invalidateLayout()
        }
    }

    func scrollToTop() {
        guard isViewLoaded else { return }
        let insets = collectionView.adjustedContentInset
        collectionView.setContentOffset(CGPoint(x: -insets.left, y: -insets.top), animated: true)
    }

    func refreshForAccountChange() {
        guard isViewLoaded else { return }
        fetchArtists(reset: true)
    }

    @objc private func handleRefresh() {
        fetchArtists(reset: true)
    }

    @objc private func handleTranslationChanged() {
        guard isViewLoaded else { return }
        for cell in collectionView.visibleCells {
            (cell as? InfuseHorizontalShelfCollectionCell)?.shelfView.refreshVisibleCells()
        }
    }

    @objc private func handleCoreChanged(_ note: Notification) {
        guard isViewLoaded else { return }
        if note.name == .pixapSettingsDidChange {
            let cat = AppSettingsStore.changeCategory(from: note)
            if cat.requiresLayoutRefresh && !cat.requiresFeedRefetch {
                collectionView.reloadData()
                return
            }
            guard cat.requiresFeedRefetch else { return }
        }
        if view.window != nil {
            fetchArtists(reset: true)
        } else {
            pendingRefetch = true
        }
    }

    @objc private func handleBookmarkDidChange(_ note: Notification) {
        guard let event = bookmarkSync.acceptExternalEvent(from: note) else { return }
        var changed = false
        for rIdx in rows.indices {
            for aIdx in rows[rIdx].artworks.indices where rows[rIdx].artworks[aIdx].id == event.illustId {
                rows[rIdx].artworks[aIdx] = rows[rIdx].artworks[aIdx].withBookmarked(event.isBookmarked)
                changed = true
            }
        }
        if changed {
            collectionView.reloadData()
            if let activeId = activeZoomRowUserId,
               let row = rows.first(where: { $0.userId == activeId }) {
                activePager?.updateItems(row.artworks)
            }
        }
    }

    private func applyInsets() {
        guard isViewLoaded else { return }
        let safe = view.safeAreaInsets
        let insets = UIEdgeInsets(top: safe.top + 8, left: 0, bottom: safe.bottom + 12, right: 0)
        if collectionView.contentInset != insets {
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
    }

    private func tileSizeForCurrentWidth() -> CGSize {
        view.bounds.width >= 600 ? PixAPLayoutTokens.shelfTileSizeWide : PixAPLayoutTokens.shelfTileSizePhone
    }

    private func horizontalMargin() -> CGFloat {
        let additionalLeft = additionalSafeAreaInsets.left
        let systemLeft = max(0, view.safeAreaInsets.left - additionalLeft)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        return side + max(systemLeft, additionalLeft)
    }

    private func horizontalTrailingMargin() -> CGFloat {
        let systemRight = max(0, view.safeAreaInsets.right - additionalSafeAreaInsets.right)
        let side = PixAPLayoutTokens.pageSideInset(isPadLayout: UIDevice.current.isPadOrMac(for: view.bounds.size))
        return side + systemRight
    }

    // MARK: - Data Fetching

    private func fetchArtists(reset: Bool) {
        if reset {
            fetchGeneration += 1
            isLoading = true
            inFlightWorkFetchUserIds.removeAll()
            errorStateView.hide()
            emptyLabel.isHidden = true
            if rows.isEmpty { loadingIndicator.startAnimating() }
        } else {
            guard !isLoading, let next = nextPageURL, !next.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let cursor = reset ? nil : nextPageURL
        Task { [weak self] in
            guard let self else { return }
            do {
                let response = try await PixAPRuntime.shared.api.getUserRecommended(nextURL: cursor)
                let core = NativeCoreService.shared
                let mapped: [ArtistShelfRow] = response.userPreviews.compactMap { preview in
                    guard preview.user.id > 0 else { return nil }
                    let avatarRef = preview.user.profileImageUrls.medium
                    let (avatarPath, avatarURL) = core.resolveLocalOrRemote(avatarRef)
                    let initialIllusts = Array(preview.illusts.prefix(InfuseHorizontalShelfView.defaultPreloadCount))
                        .map { core.cardItem(from: $0) }
                        .filter { !$0.isMuted }
                    return ArtistShelfRow(
                        userId: preview.user.id,
                        name: preview.user.name,
                        account: preview.user.account,
                        bio: preview.user.comment,
                        avatarPath: avatarPath,
                        avatarURL: avatarURL,
                        isFollowed: preview.user.isFollowed ?? false,
                        artworks: initialIllusts,
                        nextWorkURL: nil,
                        didAttemptFullFetch: false,
                        isLoadingMoreWorks: false
                    )
                }
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    self.nextPageURL = response.nextUrl
                    if reset {
                        self.rows = mapped
                    } else {
                        let existing = Set(self.rows.map(\.userId))
                        self.rows.append(contentsOf: mapped.filter { !existing.contains($0.userId) })
                    }
                    self.collectionView.reloadData()
                    self.updateEmptyState()
                }
            } catch {
                await MainActor.run {
                    guard self.fetchGeneration == gen else { return }
                    self.isLoading = false
                    self.loadingIndicator.stopAnimating()
                    self.refreshControl.endRefreshing()
                    if self.rows.isEmpty {
                        self.errorStateView.show(message: error.localizedDescription) { [weak self] in
                            self?.fetchArtists(reset: true)
                        }
                    }
                }
            }
        }
    }

    /// Lazily loads additional works (up to ~10) when the user horizontally scrolls an artist shelf.
    private func loadMoreWorksIfNeeded(for userId: Int) {
        guard !inFlightWorkFetchUserIds.contains(userId),
              let rowIdx = rows.firstIndex(where: { $0.userId == userId }),
              rows[rowIdx].hasMoreWorks else { return }

        let gen = fetchGeneration
        let cursor = rows[rowIdx].didAttemptFullFetch ? rows[rowIdx].nextWorkURL : nil
        inFlightWorkFetchUserIds.insert(userId)
        rows[rowIdx].isLoadingMoreWorks = true
        refreshRowCell(at: rowIdx)

        Task { [weak self] in
            guard let self else { return }
            let page = await NativeCoreService.shared.fetchUserWorksPage(
                userId: userId,
                workType: "illust",
                nextUrl: cursor
            )
            await MainActor.run {
                self.inFlightWorkFetchUserIds.remove(userId)
                guard self.fetchGeneration == gen,
                      let idx = self.rows.firstIndex(where: { $0.userId == userId }) else { return }
                self.rows[idx].didAttemptFullFetch = true
                self.rows[idx].isLoadingMoreWorks = false
                self.rows[idx].nextWorkURL = page.nextUrl
                let existingIDs = Set(self.rows[idx].artworks.map(\.id))
                let fresh = page.items.filter { !existingIDs.contains($0.id) && !$0.isMuted }
                let remaining = max(0, InfuseHorizontalShelfView.defaultMaxItems - self.rows[idx].artworks.count)
                if remaining > 0 && !fresh.isEmpty {
                    self.rows[idx].artworks.append(contentsOf: fresh.prefix(remaining))
                }
                self.refreshRowCell(at: idx)
                if self.activeZoomRowUserId == userId {
                    self.activePager?.updateItems(self.rows[idx].artworks)
                }
            }
        }
    }

    private func refreshRowCell(at idx: Int) {
        guard rows.indices.contains(idx) else { return }
        let ip = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: ip) as? InfuseHorizontalShelfCollectionCell {
            configure(cell: cell, at: idx)
        }
    }

    private func toggleFollow(userId: Int, isPrivate: Bool) {
        guard let idx = rows.firstIndex(where: { $0.userId == userId }) else { return }
        let nextGen = (followGenerationByUserId[userId] ?? 0) &+ 1
        followGenerationByUserId[userId] = nextGen
        let currentlyFollowed = rows[idx].isFollowed
        let targetFollow = isPrivate ? true : !currentlyFollowed
        rows[idx].isFollowed = targetFollow
        refreshRowCell(at: idx)

        Task { [weak self] in
            guard let self else { return }
            let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
            guard loggedIn else {
                await MainActor.run {
                    guard self.followGenerationByUserId[userId] == nextGen else { return }
                    if let cur = self.rows.firstIndex(where: { $0.userId == userId }) {
                        self.rows[cur].isFollowed = currentlyFollowed
                        self.refreshRowCell(at: cur)
                    }
                    self.onRequestLogin?()
                }
                return
            }
            do {
                if targetFollow {
                    try await PixAPRuntime.shared.api.postFollowUser(userId: userId, restrict: isPrivate ? "private" : "public")
                } else {
                    try await PixAPRuntime.shared.api.postUnfollowUser(userId: userId)
                }
                if isPrivate && targetFollow {
                    await MainActor.run {
                        guard self.followGenerationByUserId[userId] == nextGen else { return }
                        let lang = PixAPRuntime.shared.settings.language
                        NativeHUD.showSuccess(PixAPL10n.text("quietly_followed", language: lang, fallback: "已悄悄关注"))
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.followGenerationByUserId[userId] == nextGen else { return }
                    if let cur = self.rows.firstIndex(where: { $0.userId == userId }) {
                        self.rows[cur].isFollowed = currentlyFollowed
                        self.refreshRowCell(at: cur)
                    }
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    private func updateEmptyState() {
        let lang = PixAPRuntime.shared.settings.language
        emptyLabel.text = PixAPL10n.text("home_artists_empty", language: lang, fallback: "暂无推荐画师")
        emptyLabel.isHidden = !rows.isEmpty || isLoading || !errorStateView.isHidden
    }

    private func toggleArtworkBookmark(id: Int, forcePrivate: Bool? = nil, showPrivateTip: Bool = false) {
        let scope = PixAPRuntime.shared.auth.activeScopeSnapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await PixAPRuntime.shared.auth.isLoggedIn() else {
                self.onRequestLogin?()
                return
            }
            guard let rIdx = self.rows.firstIndex(where: { $0.artworks.contains(where: { $0.id == id }) }),
                  let aIdx = self.rows[rIdx].artworks.firstIndex(where: { $0.id == id }) else { return }
            let old = self.rows[rIdx].artworks[aIdx]
            let nextState = forcePrivate == true ? true : !old.isBookmarked
            let ticket = self.bookmarkSync.beginLocalRequest(id: id, baseline: old.isBookmarked)
            self.rows[rIdx].artworks[aIdx] = old.withBookmarked(nextState)
            self.refreshRowCell(at: rIdx)
            PixAPHaptics.impact(.light)
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id, currentlyBookmarked: old.isBookmarked, forcePrivate: forcePrivate, expectedScope: scope
            )
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if showPrivateTip && forcePrivate == true && decision.targetState {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
            } else if let curR = self.rows.firstIndex(where: { $0.artworks.contains(where: { $0.id == id }) }),
                      let curA = self.rows[curR].artworks.firstIndex(where: { $0.id == id }) {
                self.rows[curR].artworks[curA] = self.rows[curR].artworks[curA].withBookmarked(decision.targetState)
                self.refreshRowCell(at: curR)
            }
        }
    }

    private func configure(cell: InfuseHorizontalShelfCollectionCell, at index: Int) {
        let row = rows[index]
        let lang = PixAPRuntime.shared.settings.language
        let followTitle = row.isFollowed
            ? PixAPL10n.text("followed", language: lang, fallback: "已关注")
            : PixAPL10n.text("follow", language: lang, fallback: "关注")
        let settings = PixAPRuntime.shared.settings
        cell.shelfView.updateHorizontalInset(horizontalMargin(), trailing: horizontalTrailingMargin())
        let hasBio = !(row.bio?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        cell.shelfView.configure(
            header: InfuseShelfHeaderConfig(
                title: row.name,
                subtitle: row.formattedSubtitle(language: lang),
                avatarURL: row.avatarURL,
                avatarPath: row.avatarPath,
                actionTitle: followTitle,
                actionIsActive: row.isFollowed,
                showsChevron: true,
                supportsPrivateLongPress: true,
                translatableSubtitle: hasBio
            ),
            items: row.artworks.map { .artwork($0) },
            tileSize: tileSizeForCurrentWidth(),
            adaptiveAspectWidth: true,
            nsfwMode: settings.nsfwDisplayMode.rawValue,
            showAIBadge: settings.feedAIBadge,
            pureImageMode: NativeCoreService.shared.currentDisplayConfig(containerSize: view.bounds.size).pureImageMode,
            hideCardAuthorName: true,
            hasMore: row.hasMoreWorks,
            isLoadingMore: row.isLoadingMoreWorks,
            maxItems: InfuseHorizontalShelfView.defaultMaxItems
        )
        cell.shelfView.onTapHeader = { [weak self, weak cell] in
            self?.openUserProfile(row: row, sourceViewProvider: { cell?.shelfView.avatarTransitionView })
        }
        cell.shelfView.onTapAction = { [weak self] in
            self?.toggleFollow(userId: row.userId, isPrivate: false)
        }
        cell.shelfView.onLongPressAction = { [weak self] in
            self?.toggleFollow(userId: row.userId, isPrivate: true)
        }
        cell.shelfView.onRequestMore = { [weak self] in
            self?.loadMoreWorksIfNeeded(for: row.userId)
        }
        cell.shelfView.onToggleArtworkBookmark = { [weak self] art in
            self?.toggleArtworkBookmark(id: art.id)
        }
        cell.shelfView.onPrivateArtworkBookmark = { [weak self] art in
            self?.toggleArtworkBookmark(id: art.id, forcePrivate: true, showPrivateTip: true)
        }
        cell.shelfView.onSelectArtwork = { [weak self] _, artIndex in
            self?.presentArtwork(userId: row.userId, initialIndex: artIndex)
        }
    }

    private func openUserProfile(row: ArtistShelfRow, sourceViewProvider: (() -> UIView?)? = nil) {
        let profileVC = UserProfileViewController(
            userId: row.userId,
            initialName: row.name,
            initialAvatarPath: row.avatarPath,
            initialAvatarUrl: row.avatarURL,
            initialFollowed: row.isFollowed,
            entrySourceMode: .illust
        )
        PixAPProfileZoomPresenter.present(profileVC, userId: row.userId, from: self, explicitSourceProvider: sourceViewProvider)
    }

    private func presentArtwork(userId: Int, initialIndex: Int) {
        guard let row = rows.first(where: { $0.userId == userId }),
              row.artworks.indices.contains(initialIndex) else { return }
        activeZoomRowUserId = userId
        let pager = ArtworkPagerViewController(
            items: row.artworks,
            initialIndex: initialIndex,
            nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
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

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: InfuseHorizontalShelfCollectionCell.reuseID,
            for: indexPath
        ) as! InfuseHorizontalShelfCollectionCell
        configure(cell: cell, at: indexPath.item)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        CGSize(
            width: max(200, collectionView.bounds.width),
            height: InfuseHorizontalShelfCollectionCell.preferredHeight(tileHeight: tileSizeForCurrentWidth().height)
        )
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if indexPath.item >= max(0, rows.count - 3) {
            fetchArtists(reset: false)
        }
    }

    // MARK: - ArtworkZoomSourceProviding (一镜到底)

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard isViewLoaded, let win = view.window else { return nil }
        for cell in collectionView.visibleCells {
            if let shelfCell = cell as? InfuseHorizontalShelfCollectionCell,
               let target = PixAPZoomTransitionValidator.validSourceView(
                   shelfCell.shelfView.sourceImageView(forArtworkID: id),
                   in: win
               ) {
                return target
            }
        }
        return nil
    }

    func requestMoreArtworksForPager() {
        if let userId = activeZoomRowUserId {
            loadMoreWorksIfNeeded(for: userId)
        }
    }
}
