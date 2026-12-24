import PixAPCore
import UIKit

// MARK: - Native User Following List ViewController

final class UserFollowingListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout,
    ArtworkZoomSourceProviding
{
    enum Mode: Equatable {
        case following
        case relatedArtists(seedUserId: Int)
    }

    private let userId: Int
    private let userName: String
    private let isMe: Bool
    private let mode: Mode

    private var showsRestrictControl: Bool {
        mode == .following && isMe
    }

    private var restrictIndex = 0 // 0: public, 1: private
    private var users: [UserPreviewItem] = []
    private var nextUrl: String?
    private var isLoading = false
    private var fetchGeneration = 0
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var activeArtistZoomID: Int?
    private weak var activePager: ArtworkPagerViewController?
    private var lastSafeAreaInsets: UIEdgeInsets = .zero
    private var lastBoundsWidth: CGFloat = 0

    private let topScrimLayer = CAGradientLayer()
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let titleLabel = UILabel()
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let restrictControl = LiquidGlassSegmentedControl()
    private var isRestrictHiddenByScroll = false
    private var lastScrollOffsetY: CGFloat = 0

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var isPad: Bool {
        UIDevice.current.isPadOrMac && view.bounds.width >= 600
    }

    init(userId: Int, userName: String, isMe: Bool, mode: Mode = .following) {
        self.userId = userId
        self.userName = userName
        self.isMe = isMe
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(userId:userName:isMe:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground

        buildCollectionView()
        buildStatusViews()
        buildTopBar()
        if let nav = navigationController {
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }
        applyLayoutMetrics()
        fetch(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let nav = navigationController {
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
        } else {
            enableModalEdgeSwipeBack()
        }
    }

    #if targetEnvironment(macCatalyst)
    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(handleBack)
            )
        ]
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if view.window != nil {
            becomeFirstResponder()
        }
    }
    #endif

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMetrics()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let scrimH = max(0, view.safeAreaInsets.top) + 64
        topScrimLayer.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: scrimH)
        CATransaction.commit()
        applyLayoutMetrics()
    }

    private func buildCollectionView() {
        flowLayout.scrollDirection = .vertical
        // Same artist-card grid spacing as search results (10 phone / 14 wide);
        // refreshed in `applyLayoutMetrics`.
        flowLayout.minimumLineSpacing = PixAPLayoutTokens.gridSpacingPhone
        flowLayout.minimumInteritemSpacing = PixAPLayoutTokens.gridSpacingPhone

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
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

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: safe.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 60),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func buildTopBar() {
        let lang = PixAPRuntime.shared.settings.language
        topScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topScrimLayer.locations = [0.0, 0.70, 0.88, 1.0]
        view.layer.addSublayer(topScrimLayer)
        updateTopScrimColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateTopScrimColors()
        }

        topBar.backgroundColor = .clear
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        backButton.configurePixAPCircleGlass(
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        topBar.addSubview(backButton)

        // 用户决策：我的关注页面顶部标题去掉液态玻璃包裹，保持清爽原生纯文本标题。
        switch mode {
        case .following:
            titleLabel.text = String(
                format: PixAPL10n.text("profile_following_list_title_format", language: lang, fallback: "%@ 的关注"),
                userName
            )
        case .relatedArtists:
            titleLabel.text = PixAPL10n.text("related_artists", language: lang, fallback: "相关画师")
        }
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(titleLabel)

        let safe = view.safeAreaLayoutGuide
        let titleCenterX = titleLabel.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        titleCenterX.priority = .defaultHigh

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),
            backButton.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.circleGlassButtonSizeList),

            titleCenterX,
            titleLabel.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: topBar.trailingAnchor, constant: -52),
        ])

        if showsRestrictControl {
            restrictControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("filter_private", language: lang, fallback: "私密"),
                ],
                selectedIndex: 0
            )
            restrictControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightPage
            restrictControl.apportionsSegmentWidthsByContent = true
            restrictControl.translatesAutoresizingMaskIntoConstraints = false
            restrictControl.addTarget(self, action: #selector(handleRestrictChanged), for: .valueChanged)
            view.addSubview(restrictControl)

            NSLayoutConstraint.activate([
                restrictControl.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
                restrictControl.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                restrictControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightPage),
            ])
        }
    }

    private func updateTopScrimColors() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let base: UIColor = isDark ? .black : .pixapGroupedBackground
        let resolved = base.resolvedColor(with: traitCollection)
        topScrimLayer.colors = [
            resolved.withAlphaComponent(1.0).cgColor,
            resolved.withAlphaComponent(isDark ? 0.92 : 0.94).cgColor,
            resolved.withAlphaComponent(isDark ? 0.48 : 0.52).cgColor,
            resolved.withAlphaComponent(0.0).cgColor,
        ]
    }

    // 用户决策：我的关注页面公开/私密筛选条在 iPhone 下滑内容隐藏、上滑/回顶即现，iPad 常显。
    private func updateRestrictBarForScroll(_ scrollView: UIScrollView) {
        guard showsRestrictControl, scrollView === collectionView else { return }
        if isPad {
            setRestrictBarHidden(false, animated: false)
            return
        }
        let offsetPastTop = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let delta = offsetPastTop - lastScrollOffsetY
        lastScrollOffsetY = offsetPastTop
        if offsetPastTop <= 20 {
            setRestrictBarHidden(false, animated: true)
        } else if delta > 6 {
            setRestrictBarHidden(true, animated: true)
        } else if delta < -4 {
            setRestrictBarHidden(false, animated: true)
        }
    }

    private func setRestrictBarHidden(_ hidden: Bool, animated: Bool) {
        guard isRestrictHiddenByScroll != hidden else { return }
        isRestrictHiddenByScroll = hidden
        let apply = {
            self.restrictControl.alpha = hidden ? 0 : 1
            self.restrictControl.transform = hidden ? CGAffineTransform(translationX: 0, y: -16) : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, animations: apply)
        } else {
            apply()
        }
    }

    private func applyLayoutMetrics() {
        let safe = view.safeAreaInsets
        let adjusted = collectionView.adjustedContentInset
        let safeLeftExtra = max(0, safe.left - adjusted.left)
        let safeRightExtra = max(0, safe.right - adjusted.right)
        let usableWidth = max(0, view.bounds.width - adjusted.left - adjusted.right - safeLeftExtra - safeRightExtra)
        // 用户决策：iPad 关注画师列表采用居中双栏卡片网格（最大内容宽 920pt），避免横屏过度铺展。
        let side: CGFloat = isPad
            ? max(PixAPLayoutTokens.pageSideInsetPad, floor((usableWidth - min(usableWidth - 32, 920)) / 2))
            : PixAPLayoutTokens.pageSideInsetPhone
        let targetInset = UIEdgeInsets(
            top: 10,
            left: side + safeLeftExtra,
            bottom: 24,
            right: side + safeRightExtra
        )
        let geometryChanged = lastSafeAreaInsets != safe || abs(lastBoundsWidth - view.bounds.width) > 0.5
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        if flowLayout.sectionInset != targetInset || geometryChanged
            || flowLayout.minimumLineSpacing != spacing {
            flowLayout.sectionInset = targetInset
            flowLayout.minimumLineSpacing = spacing
            flowLayout.minimumInteritemSpacing = spacing
            flowLayout.invalidateLayout()
        }
        lastSafeAreaInsets = safe
        lastBoundsWidth = view.bounds.width
        let topInset: CGFloat = showsRestrictControl ? 102 : 58
        if abs(collectionView.contentInset.top - topInset) > 0.5 {
            collectionView.contentInset.top = topInset
            collectionView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleRefresh() {
        fetch(reset: true)
    }

    @objc private func handleRestrictChanged() {
        let next = restrictControl.selectedSegmentIndex
        guard next != restrictIndex else { return }
        PixAPHaptics.selection()
        restrictIndex = next
        users = []
        nextUrl = nil
        collectionView.reloadData()
        fetch(reset: true)
    }

    private func fetch(reset: Bool) {
        if reset {
            fetchGeneration += 1
            isLoading = true
            errorStateView.hide()
            emptyLabel.isHidden = true
            if users.isEmpty {
                loadingIndicator.startAnimating()
            }
        } else {
            guard !isLoading, let cursor = nextUrl, !cursor.isEmpty else { return }
            isLoading = true
        }
        let gen = fetchGeneration
        let uid = userId
        let currentMode = mode
        let restrict = (showsRestrictControl && restrictIndex == 1) ? "private" : "public"
        let cursor = reset ? nil : nextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snap: UserSearchSnapshot
            switch currentMode {
            case .following:
                snap = await NativeCoreService.shared.fetchUserFollowingPage(
                    userId: uid,
                    restrict: restrict,
                    nextUrl: cursor
                )
            case .relatedArtists(let seedUserId):
                snap = await NativeCoreService.shared.fetchRelatedUsers(
                    userId: seedUserId,
                    nextURL: cursor
                )
            }
            guard self.fetchGeneration == gen else { return }
            self.isLoading = false
            self.loadingIndicator.stopAnimating()
            self.refreshControl.endRefreshing()
            if let err = snap.error {
                if self.users.isEmpty {
                    self.emptyLabel.isHidden = true
                    self.errorStateView.show(message: err) { [weak self] in
                        self?.fetch(reset: true)
                    }
                } else {
                    NativeHUD.showError(err)
                }
                return
            }
            self.errorStateView.hide()
            self.config = snap.config
            self.nextUrl = snap.nextUrl
            if reset {
                self.users = snap.users
            } else {
                let seen = Set(self.users.map(\.id))
                self.users.append(contentsOf: snap.users.filter { !seen.contains($0.id) })
            }
            let lang = PixAPRuntime.shared.settings.language
            switch currentMode {
            case .following:
                self.emptyLabel.text = PixAPL10n.text("quick_view_empty_following", language: lang, fallback: "暂无关注的画师")
            case .relatedArtists:
                self.emptyLabel.text = PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵")
            }
            self.emptyLabel.isHidden = !self.users.isEmpty
            self.collectionView.reloadData()
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        users.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
            for: indexPath
        ) as! NativeArtistPreviewCell
        guard users.indices.contains(indexPath.item) else { return cell }
        let artist = users[indexPath.item]
        cell.configure(with: artist, nsfwMode: config.effectiveNsfwMode)
        cell.onTapArtist = { [weak self] in
            guard let self,
                  self.navigationController?.isPerformingEdgeSwipeBack != true,
                  !self.isPerformingEdgeSwipeBack else { return }
            self.openArtistProfile(artist)
        }
        cell.onToggleFollow = { [weak self] in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: false)
        }
        cell.onTogglePrivateFollow = { [weak self] _ in
            self?.toggleFollowArtist(userId: artist.id, forcePrivate: true)
        }
        cell.onTapArtwork = { [weak self] artIndex, _ in
            guard let self,
                  self.navigationController?.isPerformingEdgeSwipeBack != true,
                  !self.isPerformingEdgeSwipeBack else { return }
            self.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
        }
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if !isLoading, !users.isEmpty, indexPath.item >= max(users.count - 4, 0) {
            fetch(reset: false)
        }
    }

    #if targetEnvironment(macCatalyst)
    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard users.indices.contains(indexPath.item) else { return nil }
        let artist = users[indexPath.item]
        let lang = PixAPRuntime.shared.settings.language
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let openProfile = UIAction(
                title: PixAPL10n.text("mac_view_artist_profile", language: lang, fallback: "查看画师主页"),
                image: UIImage(systemName: "person.crop.circle")
            ) { [weak self] _ in
                self?.openArtistProfile(artist)
            }
            let copyLink = UIAction(
                title: PixAPL10n.text("mac_copy_artist_link", language: lang, fallback: "复制画师链接"),
                image: UIImage(systemName: "link")
            ) { _ in
                UIPasteboard.general.string = "https://www.pixiv.net/users/\(artist.id)"
                NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
            }
            return UIMenu(title: "", children: [openProfile, copyLink])
        }
    }
    #endif

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateRestrictBarForScroll(scrollView)
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 600 { fetch(reset: false) }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let spacing = PixAPLayoutTokens.gridSpacing(containerWidth: view.bounds.width)
        let adjusted = collectionView.adjustedContentInset
        let secInset = flowLayout.sectionInset
        let rawWidth = max(
            160,
            collectionView.bounds.width
                - adjusted.left
                - adjusted.right
                - secInset.left
                - secInset.right
        )
        let cols: CGFloat = (isPad && rawWidth >= 560) ? 2 : 1
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        let height = NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth)
        return CGSize(width: cardWidth, height: height)
    }

    // MARK: - Actions & Zoom

    private func openArtistProfile(_ artist: UserPreviewItem) {
        let artistId = artist.id
        let vc = UserProfileViewController(
            userId: artistId,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl,
            initialFollowed: artist.isFollowed
        )
        PixAPProfileZoomPresenter.present(
            vc,
            userId: artistId,
            from: self,
            preferNavigationPush: navigationController != nil
        ) { [weak self] in
            guard let self, let idx = self.users.firstIndex(where: { $0.id == artistId }) else { return nil }
            return self.collectionView.cellForItem(at: IndexPath(item: idx, section: 0))?.contentView
        }
    }

    private func toggleFollowArtist(userId: Int, forcePrivate: Bool) {
        guard let index = users.firstIndex(where: { $0.id == userId }) else { return }
        PixAPHaptics.selection()
        let previousFollowed = users[index].isFollowed
        let next = forcePrivate ? true : !previousFollowed
        users[index].isFollowed = next
        collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: userId,
                follow: next,
                isPrivate: forcePrivate
            )
            if !ok {
                if let idx = self.users.firstIndex(where: { $0.id == userId }) {
                    self.users[idx].isFollowed = previousFollowed
                    self.collectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                }
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func openArtistPreviewPager(artist: UserPreviewItem, initialIndex: Int) {
        guard !artist.illusts.isEmpty else { return }
        activeArtistZoomID = artist.id
        let pager = ArtworkPagerViewController(
            items: artist.illusts,
            initialIndex: min(max(0, initialIndex), artist.illusts.count - 1),
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let artistID = activeArtistZoomID,
              let idx = users.firstIndex(where: { $0.id == artistID }),
              let cell = collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell else {
            return nil
        }
        return cell.transitionImageView(forArtworkID: id)
    }

    func requestMoreArtworksForPager() {}
}
