import Flutter
import UIKit

/// Native Apple-first Artist Profile screen (`UsersPage` replacement).
///
/// - Renders `ProfileHeaderCell` immediately on Frame 0 (`0ms`) using initial
///   metadata passed from the caller so opening an artist profile NEVER stalls
///   on a blank screen (#13).
/// - Fetches user profile + artworks in parallel and lazy-loads bookmarks only
///   when the user switches to the `收藏` tab.
/// - On iPad, constrains the cover banner, artist header, and bio card to a
///   centered `maxWidth = 720pt` column (#17), matching the pre-refactor layout.
final class UserProfileViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UIGestureRecognizerDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    struct ProfilePayload: Decodable {
        let id: Int
        let name: String
        let account: String
        let avatarPath: String?
        let avatarUrl: String?
        let bannerPath: String?
        let bannerUrl: String?
        var isFollowed: Bool
        let isMe: Bool
        let comment: String
        let totalFollowUsers: Int
        let totalIllusts: Int
        let totalManga: Int
        let webpage: String?
        let twitterUrl: String?
        let region: String?
        let config: FeedDisplayConfig
        let works: [ArtworkCardItem]
        let bookmarks: [ArtworkCardItem]?
    }

    private enum Section: Int, CaseIterable {
        case header
        case content
    }

    private let userId: Int
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private let waterfallLayout = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let refreshControl = UIRefreshControl()

    // Floating top bar (3 uniform 44x44 circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    // Pinned floating Liquid Glass segmented bar when scrolled past header
    private let pinnedSegmentContainer = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let pinnedSegmented = UISegmentedControl(items: ["作品", "收藏", "详情"])

    private var profile: ProfilePayload
    private var primaryTab = 0 // 0: works, 1: bookmarks, 2: bio
    private var workTypeIndex = 0 // 0: illust, 1: manga
    private var bookmarkRestrictIndex = 0 // 0: public, 1: private
    private var worksItems: [ArtworkCardItem] = []
    private var bookmarkItems: [ArtworkCardItem] = []
    private var bookmarksLoaded = false
    private var config: FeedDisplayConfig
    private weak var activePager: ArtworkPagerViewController?
    private var translatedBio: String?
    private var showingOriginalBio = false
    private var bioTranslationHandle: TranslationHandle?
    private var lastTranslatedBioSource = ""

    // Left-edge swipe-back gesture for modal root presentation (Issue #1)
    private lazy var leftEdgePan: UIScreenEdgePanGestureRecognizer = {
        let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleLeftEdgePan(_:)))
        gesture.edges = .left
        gesture.cancelsTouchesInView = true
        gesture.delaysTouchesBegan = false
        gesture.delegate = self
        return gesture
    }()
    private var isDismissingViaEdgePan = false
    private var edgeDismissDimmingView: UIView?

    private var activeArtworks: [ArtworkCardItem] {
        primaryTab == 0 ? worksItems : (primaryTab == 1 ? bookmarkItems : [])
    }

    init(
        userId: Int,
        messenger: FlutterBinaryMessenger,
        initialName: String? = nil,
        initialAvatarPath: String? = nil,
        initialAvatarUrl: String? = nil,
        initialFollowed: Bool? = nil
    ) {
        self.userId = userId
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let initialConfig = FeedDisplayConfig(
            columns: isPad ? 3 : 2,
            pureImageMode: false,
            showAIBadge: true,
            nsfwMode: "mask"
        )
        self.config = initialConfig
        let displayName = (initialName?.isEmpty == false) ? initialName! : "画师 #\(userId)"
        self.profile = ProfilePayload(
            id: userId,
            name: displayName,
            account: "",
            avatarPath: initialAvatarPath,
            avatarUrl: initialAvatarUrl,
            bannerPath: nil,
            bannerUrl: nil,
            isFollowed: initialFollowed ?? false,
            isMe: false,
            comment: "",
            totalFollowUsers: 0,
            totalIllusts: 0,
            totalManga: 0,
            webpage: nil,
            twitterUrl: nil,
            region: nil,
            config: initialConfig,
            works: [],
            bookmarks: nil
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        buildCollectionView()
        buildFloatingTopBar()
        installLeftEdgeBackGesture()
        fetchProfile()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let nav = navigationController, nav.viewControllers.count > 1,
           let pop = nav.interactivePopGestureRecognizer {
            pop.isEnabled = true
            pop.delegate = self
        }
    }

    private func installLeftEdgeBackGesture() {
        view.addGestureRecognizer(leftEdgePan)
        collectionView.panGestureRecognizer.require(toFail: leftEdgePan)
    }

    private func buildCollectionView() {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        waterfallLayout.delegate = self
        waterfallLayout.defaultColumns = pad ? 3 : 2
        waterfallLayout.columnSpacing = pad ? 14 : 10
        waterfallLayout.rowSpacing = pad ? 14 : 10
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 0, left: pad ? 16 : 12, bottom: 28, right: pad ? 16 : 12)

        collectionView.frame = view.bounds
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.dataSource = self
        collectionView.delegate = self

        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refreshControl

        collectionView.register(ProfileHeaderCell.self, forCellWithReuseIdentifier: ProfileHeaderCell.reuseIdentifier)
        collectionView.register(ProfileBioCell.self, forCellWithReuseIdentifier: ProfileBioCell.reuseIdentifier)
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        view.addSubview(collectionView)
    }

    private func buildFloatingTopBar() {
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureCircleGlassButton(backButton, symbol: "chevron.backward", label: "返回")
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)

        configureCircleGlassButton(shareButton, symbol: "square.and.arrow.up", label: "分享")
        shareButton.addTarget(self, action: #selector(handleShare), for: .touchUpInside)

        configureCircleGlassButton(moreButton, symbol: "ellipsis", label: "更多")
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        pinnedSegmentContainer.translatesAutoresizingMaskIntoConstraints = false
        pinnedSegmentContainer.cornerConfiguration = .capsule()
        pinnedSegmentContainer.alpha = 0
        pinnedSegmentContainer.isHidden = true

        pinnedSegmented.translatesAutoresizingMaskIntoConstraints = false
        pinnedSegmented.selectedSegmentIndex = 0
        pinnedSegmented.addTarget(self, action: #selector(handlePinnedSegmentChanged), for: .valueChanged)
        pinnedSegmentContainer.contentView.addSubview(pinnedSegmented)

        topBar.addSubview(backButton)
        topBar.addSubview(pinnedSegmentContainer)
        topBar.addSubview(shareButton)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            moreButton.trailingAnchor.constraint(equalTo: topBar.trailingAnchor),
            moreButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 44),
            moreButton.heightAnchor.constraint(equalToConstant: 44),

            shareButton.trailingAnchor.constraint(equalTo: moreButton.leadingAnchor, constant: -8),
            shareButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            shareButton.widthAnchor.constraint(equalToConstant: 44),
            shareButton.heightAnchor.constraint(equalToConstant: 44),

            pinnedSegmentContainer.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pinnedSegmentContainer.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 8),
            pinnedSegmentContainer.trailingAnchor.constraint(lessThanOrEqualTo: shareButton.leadingAnchor, constant: -8),
            pinnedSegmentContainer.centerXAnchor.constraint(equalTo: topBar.centerXAnchor),
            pinnedSegmentContainer.heightAnchor.constraint(equalToConstant: 38),

            pinnedSegmented.leadingAnchor.constraint(equalTo: pinnedSegmentContainer.contentView.leadingAnchor),
            pinnedSegmented.trailingAnchor.constraint(equalTo: pinnedSegmentContainer.contentView.trailingAnchor),
            pinnedSegmented.topAnchor.constraint(equalTo: pinnedSegmentContainer.contentView.topAnchor),
            pinnedSegmented.bottomAnchor.constraint(equalTo: pinnedSegmentContainer.contentView.bottomAnchor),
        ])
        pinnedSegmentContainer.centerXAnchor.constraint(equalTo: topBar.centerXAnchor).priority = .defaultLow
    }

    private func configureCircleGlassButton(_ button: UIButton, symbol: String, label: String) {
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: symbol,
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        cfg.baseForegroundColor = .label
        cfg.contentInsets = .zero
        button.configuration = cfg
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    private func rebuildMoreMenu() {
        let privateFollow = UIAction(title: "悄悄关注", image: UIImage(systemName: "lock")) { [weak self] _ in
            guard let self else { return }
            self.toggleFollow(isPrivate: true)
        }
        let copyInfo = UIAction(title: "复制画师信息", image: UIImage(systemName: "doc.on.doc")) { [weak self] _ in
            guard let self else { return }
            let name = self.profile.name
            UIPasteboard.general.string = "\(name) (https://www.pixiv.net/users/\(self.userId))"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        let muteAuthor = UIAction(title: "屏蔽画师", image: UIImage(systemName: "person.crop.circle.badge.xmark"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            self.channel.invokeMethod("muteAuthor", arguments: self.userId)
            self.handleBack()
        }
        let danger = UIMenu(options: .displayInline, children: [muteAuthor])
        moreButton.menu = UIMenu(title: "", children: [privateFollow, copyInfo, danger])
    }

    // MARK: - Parallel & Lazy Networking (#13)

    private func fetchProfile() {
        let workType = workTypeIndex == 0 ? "illust" : "manga"
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let includeBookmarks = primaryTab == 1
        channel.invokeMethod(
            "fetchUserProfile",
            arguments: [
                "id": userId,
                "workType": workType,
                "restrict": restrict,
                "includeBookmarks": includeBookmarks,
            ]
        ) { [weak self] raw in
            guard let self else { return }
            self.refreshControl.endRefreshing()
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ProfilePayload.self, from: data) else {
                return
            }
            self.profile = decoded
            self.config = decoded.config
            self.worksItems = decoded.works
            if let books = decoded.bookmarks {
                self.bookmarkItems = books
                self.bookmarksLoaded = true
            }
            self.triggerBioTranslationIfNeeded()
            self.waterfallLayout.defaultColumns = max(1, decoded.config.columns)
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
            self.activePager?.updateItems(self.activeArtworks)
        }
    }

    deinit {
        bioTranslationHandle?.cancel()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        bioTranslationHandle?.cancel()
        bioTranslationHandle = nil
        if navigationController?.interactivePopGestureRecognizer?.delegate === self {
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }

    private func triggerBioTranslationIfNeeded() {
        let rawBio = profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawBio.isEmpty, TranslationService.shared.canTranslate else { return }
        guard rawBio != lastTranslatedBioSource else { return }
        lastTranslatedBioSource = rawBio
        bioTranslationHandle?.cancel()
        bioTranslationHandle = TranslationService.shared.translateLongText(
            text: rawBio,
            context: .none
        ) { [weak self] translated, fromCache, _ in
            guard let self, self.profile.comment.trimmingCharacters(in: .whitespacesAndNewlines) == rawBio else { return }
            self.translatedBio = translated
            if self.primaryTab == 2 {
                let bioPath = IndexPath(item: 0, section: Section.content.rawValue)
                if let cell = self.collectionView.cellForItem(at: bioPath) as? ProfileBioCell {
                    cell.updateTranslation(translated: translated, original: rawBio, showingOriginal: self.showingOriginalBio, animated: !fromCache)
                }
                UIView.animate(springDuration: 0.34, bounce: 0.0) {
                    self.waterfallLayout.invalidateLayout()
                    self.collectionView.layoutIfNeeded()
                }
            }
        }
    }

    private func fetchBookmarksIfNeeded(force: Bool = false) {
        guard force || !bookmarksLoaded else { return }
        bookmarksLoaded = true
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        channel.invokeMethod(
            "fetchUserBookmarks",
            arguments: ["id": userId, "restrict": restrict]
        ) { [weak self] raw in
            guard let self,
                  let list = raw as? [[String: Any]],
                  JSONSerialization.isValidJSONObject(list),
                  let data = try? JSONSerialization.data(withJSONObject: list),
                  let decoded = try? JSONDecoder().decode([ArtworkCardItem].self, from: data) else {
                return
            }
            self.bookmarkItems = decoded
            if self.primaryTab == 1 {
                self.waterfallLayout.invalidateLayout()
                self.collectionView.reloadData()
                self.activePager?.updateItems(self.activeArtworks)
            }
        }
    }

    @objc private func handleRefresh() {
        if primaryTab == 1 {
            bookmarksLoaded = false
        }
        fetchProfile()
    }

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    // MARK: - Left-Edge Interactive Dismiss (Issue #1)

    @objc private func handleLeftEdgePan(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard (navigationController?.viewControllers.count ?? 1) <= 1 else { return }
        let targetView: UIView = navigationController?.view ?? view
        let containerView = targetView.superview ?? targetView
        let translation = gesture.translation(in: containerView)
        let velocity = gesture.velocity(in: containerView)
        let dx = max(0, translation.x)
        let width = max(1, targetView.bounds.width)
        let progress = min(1, dx / width)

        switch gesture.state {
        case .began:
            isDismissingViaEdgePan = false
            // Cancel any highlighted cells so left-edge swipe never triggers artwork tap
            if let selected = collectionView.indexPathsForSelectedItems {
                for indexPath in selected {
                    collectionView.deselectItem(at: indexPath, animated: false)
                }
            }
            prepareEdgeDismissAppearance(on: targetView)

        case .changed:
            targetView.transform = CGAffineTransform(translationX: dx, y: 0)
            edgeDismissDimmingView?.alpha = max(0, 1 - progress)
            targetView.layer.shadowOpacity = Float(0.22 * (1 - progress * 0.6))

        case .ended, .cancelled, .failed:
            let shouldDismiss = gesture.state == .ended && (dx > width * 0.28 || velocity.x > 650)
            if shouldDismiss {
                isDismissingViaEdgePan = true
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    options: [.curveEaseOut]
                ) {
                    targetView.transform = CGAffineTransform(translationX: width, y: 0)
                    self.edgeDismissDimmingView?.alpha = 0
                    targetView.layer.shadowOpacity = 0
                } completion: { [weak self, weak targetView] _ in
                    guard let self else {
                        targetView?.transform = .identity
                        return
                    }
                    let cleanup = {
                        self.resetEdgeDismissAppearance(on: targetView)
                        self.isDismissingViaEdgePan = false
                    }
                    if self.presentingViewController != nil || self.navigationController?.presentingViewController != nil {
                        self.dismiss(animated: false, completion: cleanup)
                    } else {
                        cleanup()
                    }
                }
            } else {
                UIView.animate(
                    withDuration: 0.34,
                    delay: 0,
                    usingSpringWithDamping: 0.88,
                    initialSpringVelocity: 0.4,
                    options: [.curveEaseOut, .allowUserInteraction]
                ) {
                    targetView.transform = .identity
                    self.edgeDismissDimmingView?.alpha = 0
                    targetView.layer.shadowOpacity = 0
                } completion: { [weak self, weak targetView] _ in
                    self?.resetEdgeDismissAppearance(on: targetView)
                    self?.isDismissingViaEdgePan = false
                }
            }

        default:
            break
        }
    }

    private func prepareEdgeDismissAppearance(on targetView: UIView) {
        if edgeDismissDimmingView == nil, let superview = targetView.superview {
            let dim = UIView(frame: superview.bounds)
            dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            dim.backgroundColor = UIColor.black.withAlphaComponent(0.28)
            dim.isUserInteractionEnabled = false
            superview.insertSubview(dim, belowSubview: targetView)
            edgeDismissDimmingView = dim
        }
        edgeDismissDimmingView?.alpha = 1

        view.layer.cornerRadius = 20
        view.layer.cornerCurve = .continuous
        view.clipsToBounds = true

        targetView.backgroundColor = .clear
        targetView.layer.masksToBounds = false
        targetView.layer.shadowColor = UIColor.black.cgColor
        targetView.layer.shadowOpacity = 0.22
        targetView.layer.shadowRadius = 18
        targetView.layer.shadowOffset = CGSize(width: -4, height: 0)
        targetView.layer.shadowPath = UIBezierPath(roundedRect: targetView.bounds, cornerRadius: 20).cgPath
    }

    private func resetEdgeDismissAppearance(on targetView: UIView?) {
        edgeDismissDimmingView?.removeFromSuperview()
        edgeDismissDimmingView = nil

        view.layer.cornerRadius = 0
        view.clipsToBounds = false

        targetView?.transform = .identity
        targetView?.layer.shadowOpacity = 0
        targetView?.layer.shadowRadius = 0
        targetView?.layer.shadowPath = nil
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === leftEdgePan {
            return (navigationController?.viewControllers.count ?? 1) <= 1
                && presentedViewController == nil
                && !isDismissingViaEdgePan
        }
        if gestureRecognizer === navigationController?.interactivePopGestureRecognizer {
            return (navigationController?.viewControllers.count ?? 1) > 1
        }
        return true
    }

    @objc private func handleShare() {
        let url = URL(string: "https://www.pixiv.net/users/\(userId)")!
        let vc = UIActivityViewController(activityItems: [profile.name, url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = shareButton
            pop.sourceRect = shareButton.bounds
        }
        present(vc, animated: true)
    }

    @objc private func handlePinnedSegmentChanged() {
        switchPrimaryTab(to: pinnedSegmented.selectedSegmentIndex)
    }

    private func switchPrimaryTab(to idx: Int) {
        guard idx != primaryTab else { return }
        primaryTab = idx
        pinnedSegmented.selectedSegmentIndex = idx
        UISelectionFeedbackGenerator().selectionChanged()
        if idx == 1 {
            fetchBookmarksIfNeeded()
        }
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
    }

    private func toggleFollow(isPrivate: Bool = false) {
        profile.isFollowed.toggle()
        UISelectionFeedbackGenerator().selectionChanged()
        collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
        channel.invokeMethod("followAuthor", arguments: [
            "id": userId,
            "follow": profile.isFollowed,
            "private": isPrivate,
        ])
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        Section.allCases.count
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else { return 0 }
        switch sec {
        case .header:
            return 1
        case .content:
            if primaryTab == 2 { return 1 }
            return activeArtworks.count
        }
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let sec = Section(rawValue: indexPath.section) else { return UICollectionViewCell() }
        switch sec {
        case .header:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ProfileHeaderCell.reuseIdentifier,
                for: indexPath
            ) as! ProfileHeaderCell
            cell.configure(
                profile: profile,
                primaryTab: primaryTab,
                workTypeIndex: workTypeIndex,
                bookmarkRestrictIndex: bookmarkRestrictIndex,
                onSelectPrimary: { [weak self] idx in
                    self?.switchPrimaryTab(to: idx)
                },
                onSelectSubFilter: { [weak self] subIdx in
                    guard let self else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    if self.primaryTab == 0 {
                        self.workTypeIndex = subIdx
                        self.fetchProfile()
                    } else if self.primaryTab == 1 {
                        self.bookmarkRestrictIndex = subIdx
                        self.fetchBookmarksIfNeeded(force: true)
                    }
                },
                onToggleFollow: { [weak self] in
                    self?.toggleFollow()
                }
            )
            return cell

        case .content:
            if primaryTab == 2 {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileBioCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileBioCell
                cell.configure(
                    profile: profile,
                    translatedBio: translatedBio,
                    showingOriginal: showingOriginalBio,
                    onToggleTranslation: { [weak self, weak cell] in
                        guard let self else { return }
                        self.showingOriginalBio.toggle()
                        let raw = self.profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
                        cell?.updateTranslation(
                            translated: self.translatedBio,
                            original: raw.isEmpty ? "暂无个人简介" : raw,
                            showingOriginal: self.showingOriginalBio,
                            animated: true
                        )
                        self.waterfallLayout.invalidateLayout()
                    }
                )
                return cell
            }
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            ) as! ArtworkGridCell
            let items = activeArtworks
            if items.indices.contains(indexPath.item) {
                let item = items[indexPath.item]
                cell.configure(with: item, config: config) { [weak self] in
                    self?.channel.invokeMethod("bookmark", arguments: ["id": item.id, "private": false])
                }
            }
            return cell
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if isDismissingViaEdgePan || leftEdgePan.state == .began || leftEdgePan.state == .changed {
            return false
        }
        return true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard !isDismissingViaEdgePan,
              leftEdgePan.state != .began,
              leftEdgePan.state != .changed else { return }
        guard Section(rawValue: indexPath.section) == .content, primaryTab != 2 else { return }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: items,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            messenger: messenger,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = UIViewController.Transition.ZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let shouldShowPinned = scrollView.contentOffset.y > 230
        if shouldShowPinned == pinnedSegmentContainer.isHidden {
            pinnedSegmentContainer.isHidden = false
            UIView.animate(springDuration: 0.28, bounce: 0.1) {
                self.pinnedSegmentContainer.alpha = shouldShowPinned ? 1 : 0
            } completion: { _ in
                if !shouldShowPinned {
                    self.pinnedSegmentContainer.isHidden = true
                }
            }
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else { return 1 }
        if sec == .header || primaryTab == 2 { return 1 }
        return max(1, config.columns)
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard let sec = Section(rawValue: indexPath.section) else { return 200 }
        switch sec {
        case .header:
            let showsSub = primaryTab == 0 || (primaryTab == 1 && profile.isMe)
            return ProfileHeaderCell.preferredHeight(showsSubFilter: showsSub)
        case .content:
            if primaryTab == 2 {
                let effectiveBio: String = {
                    if !showingOriginalBio,
                       TranslationService.shared.isFeatureAvailable,
                       let tr = translatedBio, !tr.isEmpty {
                        return tr
                    }
                    return profile.comment
                }()
                return ProfileBioCell.preferredHeight(profile: profile, bioText: effectiveBio, width: min(width, 720))
            }
            let items = activeArtworks
            guard items.indices.contains(indexPath.item) else { return width }
            return ArtworkGridCell.preferredHeight(for: items[indexPath.item], width: width, pureImageMode: config.pureImageMode)
        }
    }

    // MARK: - ArtworkZoomSourceProviding

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        let items = activeArtworks
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: idx, section: Section.content.rawValue)
        if let cell = collectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {}
}

// MARK: - Profile Header Cell (Centered maxWidth = 720pt on iPad — #17)

private final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileHeaderCell"

    static func preferredHeight(showsSubFilter: Bool) -> CGFloat {
        let padExtra: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 20 : 0
        return (showsSubFilter ? 348 : 300) + padExtra
    }

    private let centeredColumn = UIView()
    private let bannerPlaceholder = UIView()
    private let bannerImageView = UIImageView()
    private let avatarContainer = UIView()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private let statsLabel = UILabel()
    private let followButton = UIButton(type: .system)

    private let primaryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let primaryControl = UISegmentedControl(items: ["作品", "收藏", "详情"])

    private let subGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let subControl = UISegmentedControl()

    private var bannerToken: UUID?
    private var avatarToken: UUID?
    private var onSelectPrimary: ((Int) -> Void)?
    private var onSelectSub: ((Int) -> Void)?
    private var onToggleFollow: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        NativeArtworkImageLoader.shared.cancel(bannerToken)
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        bannerToken = nil
        avatarToken = nil
    }

    func configure(
        profile: UserProfileViewController.ProfilePayload,
        primaryTab: Int,
        workTypeIndex: Int,
        bookmarkRestrictIndex: Int,
        onSelectPrimary: @escaping (Int) -> Void,
        onSelectSubFilter: @escaping (Int) -> Void,
        onToggleFollow: @escaping () -> Void
    ) {
        self.onSelectPrimary = onSelectPrimary
        self.onSelectSub = onSelectSubFilter
        self.onToggleFollow = onToggleFollow

        nameLabel.text = profile.name
        let totalWorks = profile.totalIllusts + profile.totalManga
        if totalWorks > 0 || profile.totalFollowUsers > 0 {
            statsLabel.text = "ID \(profile.id)  ·  关注 \(profile.totalFollowUsers)  ·  作品 \(totalWorks)"
        } else {
            statsLabel.text = "ID \(profile.id)"
        }

        followButton.isHidden = profile.isMe
        var followCfg: UIButton.Configuration
        if profile.isFollowed {
            followCfg = UIButton.Configuration.glass()
            followCfg.baseForegroundColor = .secondaryLabel
            followCfg.title = "已关注"
        } else {
            followCfg = UIButton.Configuration.prominentGlass()
            followCfg.baseBackgroundColor = .systemBlue
            followCfg.baseForegroundColor = .white
            followCfg.title = "关注"
        }
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        followCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        followButton.configuration = followCfg

        primaryControl.selectedSegmentIndex = primaryTab

        subControl.removeAllSegments()
        if primaryTab == 0 {
            subGlass.isHidden = false
            subControl.insertSegment(withTitle: "插画", at: 0, animated: false)
            subControl.insertSegment(withTitle: "漫画", at: 1, animated: false)
            subControl.selectedSegmentIndex = workTypeIndex
        } else if primaryTab == 1 && profile.isMe {
            subGlass.isHidden = false
            subControl.insertSegment(withTitle: "公开", at: 0, animated: false)
            subControl.insertSegment(withTitle: "非公开", at: 1, animated: false)
            subControl.selectedSegmentIndex = bookmarkRestrictIndex
        } else {
            subGlass.isHidden = true
        }

        NativeArtworkImageLoader.shared.cancel(bannerToken)
        bannerToken = nil
        if let cachedBanner = NativeArtworkImageLoader.shared.cachedImage(path: profile.bannerPath, url: profile.bannerUrl) {
            bannerImageView.setArtworkImage(cachedBanner, animated: false)
        } else {
            bannerImageView.image = nil
            bannerImageView.alpha = 0
            bannerToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.bannerPath,
                url: profile.bannerUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.bannerImageView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: profile.avatarUrl) {
            avatarImageView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.avatarPath,
                url: profile.avatarUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.avatarImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    private func buildView() {
        contentView.backgroundColor = .clear
        let isPad = UIDevice.current.userInterfaceIdiom == .pad

        centeredColumn.backgroundColor = .clear
        centeredColumn.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(centeredColumn)

        bannerPlaceholder.backgroundColor = .tertiarySystemFill
        bannerPlaceholder.layer.cornerRadius = isPad ? 22 : 18
        bannerPlaceholder.layer.cornerCurve = .continuous
        bannerPlaceholder.clipsToBounds = true
        bannerPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        centeredColumn.addSubview(bannerPlaceholder)

        bannerImageView.translatesAutoresizingMaskIntoConstraints = false
        bannerImageView.contentMode = .scaleAspectFill
        bannerImageView.clipsToBounds = true
        bannerImageView.backgroundColor = .clear
        bannerPlaceholder.addSubview(bannerImageView)

        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarContainer.backgroundColor = .systemGroupedBackground
        avatarContainer.layer.cornerRadius = 39
        centeredColumn.addSubview(avatarContainer)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.backgroundColor = .tertiarySystemFill
        avatarImageView.tintColor = .tertiaryLabel
        avatarImageView.image = UIImage(systemName: "person.crop.circle.fill")
        avatarImageView.layer.cornerRadius = 35
        avatarImageView.clipsToBounds = true
        avatarContainer.addSubview(avatarImageView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 21, weight: .bold))
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        centeredColumn.addSubview(nameLabel)

        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        statsLabel.font = .preferredFont(forTextStyle: .caption1)
        statsLabel.textColor = .secondaryLabel
        statsLabel.numberOfLines = 1
        centeredColumn.addSubview(statsLabel)

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.addTarget(self, action: #selector(tapFollow), for: .touchUpInside)
        centeredColumn.addSubview(followButton)

        primaryGlass.translatesAutoresizingMaskIntoConstraints = false
        primaryGlass.cornerConfiguration = .capsule()
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(changedPrimary), for: .valueChanged)
        primaryGlass.contentView.addSubview(primaryControl)
        centeredColumn.addSubview(primaryGlass)

        subGlass.translatesAutoresizingMaskIntoConstraints = false
        subGlass.cornerConfiguration = .capsule()
        subControl.translatesAutoresizingMaskIntoConstraints = false
        subControl.apportionsSegmentWidthsByContent = true
        subControl.addTarget(self, action: #selector(changedSub), for: .valueChanged)
        subGlass.contentView.addSubview(subControl)
        centeredColumn.addSubview(subGlass)

        let stretchWidth = centeredColumn.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        stretchWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            centeredColumn.topAnchor.constraint(equalTo: contentView.topAnchor),
            centeredColumn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            centeredColumn.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            centeredColumn.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            stretchWidth,

            bannerPlaceholder.topAnchor.constraint(equalTo: centeredColumn.topAnchor, constant: 8),
            bannerPlaceholder.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor),
            bannerPlaceholder.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor),
            bannerPlaceholder.heightAnchor.constraint(equalToConstant: isPad ? 172 : 154),

            bannerImageView.topAnchor.constraint(equalTo: bannerPlaceholder.topAnchor),
            bannerImageView.leadingAnchor.constraint(equalTo: bannerPlaceholder.leadingAnchor),
            bannerImageView.trailingAnchor.constraint(equalTo: bannerPlaceholder.trailingAnchor),
            bannerImageView.bottomAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor),

            avatarContainer.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor, constant: 12),
            avatarContainer.centerYAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor),
            avatarContainer.widthAnchor.constraint(equalToConstant: 78),
            avatarContainer.heightAnchor.constraint(equalToConstant: 78),

            avatarImageView.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 70),
            avatarImageView.heightAnchor.constraint(equalToConstant: 70),

            followButton.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor, constant: -4),
            followButton.topAnchor.constraint(equalTo: bannerPlaceholder.bottomAnchor, constant: 10),

            nameLabel.topAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor, constant: -4),

            statsLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statsLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),

            primaryGlass.topAnchor.constraint(equalTo: statsLabel.bottomAnchor, constant: 12),
            primaryGlass.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            primaryGlass.widthAnchor.constraint(lessThanOrEqualTo: centeredColumn.widthAnchor),
            primaryGlass.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            primaryGlass.heightAnchor.constraint(equalToConstant: 38),

            primaryControl.leadingAnchor.constraint(equalTo: primaryGlass.contentView.leadingAnchor),
            primaryControl.trailingAnchor.constraint(equalTo: primaryGlass.contentView.trailingAnchor),
            primaryControl.topAnchor.constraint(equalTo: primaryGlass.contentView.topAnchor),
            primaryControl.bottomAnchor.constraint(equalTo: primaryGlass.contentView.bottomAnchor),

            subGlass.topAnchor.constraint(equalTo: primaryGlass.bottomAnchor, constant: 8),
            subGlass.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            subGlass.heightAnchor.constraint(equalToConstant: 36),

            subControl.leadingAnchor.constraint(equalTo: subGlass.contentView.leadingAnchor),
            subControl.trailingAnchor.constraint(equalTo: subGlass.contentView.trailingAnchor),
            subControl.topAnchor.constraint(equalTo: subGlass.contentView.topAnchor),
            subControl.bottomAnchor.constraint(equalTo: subGlass.contentView.bottomAnchor),
        ])
    }

    @objc private func tapFollow() {
        onToggleFollow?()
    }

    @objc private func changedPrimary() {
        onSelectPrimary?(primaryControl.selectedSegmentIndex)
    }

    @objc private func changedSub() {
        onSelectSub?(subControl.selectedSegmentIndex)
    }
}

// MARK: - Profile Bio Cell

private final class ProfileBioCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileBioCell"

    static func metaText(for profile: UserProfileViewController.ProfilePayload) -> String {
        var extra: [String] = profile.account.isEmpty ? ["ID \(profile.id)"] : ["账号 @\(profile.account)"]
        if let region = profile.region, !region.isEmpty { extra.append("地区：\(region)") }
        if let web = profile.webpage, !web.isEmpty { extra.append("主页：\(web)") }
        if let tw = profile.twitterUrl, !tw.isEmpty { extra.append("社交：\(tw)") }
        return extra.joined(separator: "\n")
    }

    static func preferredHeight(
        profile: UserProfileViewController.ProfilePayload,
        bioText: String,
        width: CGFloat
    ) -> CGFloat {
        let text = bioText.isEmpty ? "暂无个人简介" : bioText
        let bioWidth = max(120, width - 64)
        let bioRect = (text as NSString).boundingRect(
            with: CGSize(width: bioWidth, height: 6000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.preferredFont(forTextStyle: .body)],
            context: nil
        )
        let meta = metaText(for: profile)
        let metaRect = (meta as NSString).boundingRect(
            with: CGSize(width: max(120, width - 32), height: 2000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.preferredFont(forTextStyle: .footnote)],
            context: nil
        )
        // Top/bottom card insets (12) + inner padding (32) + spacing (14) + safety margin (12)
        return max(140, ceil(bioRect.height) + ceil(metaRect.height) + 70)
    }

    private let card = UIView()
    private let bioLabel = UILabel()
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(accessibilityLabel: "切换简介原文与译文")
    private let metaLabel = UILabel()
    private var onToggleTranslation: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        contentView.addSubview(card)

        bioLabel.translatesAutoresizingMaskIntoConstraints = false
        bioLabel.font = .preferredFont(forTextStyle: .body)
        bioLabel.textColor = .label
        bioLabel.numberOfLines = 0
        bioLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        bioLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        translateToggleButton.isHidden = true
        translateToggleButton.setContentHuggingPriority(.required, for: .horizontal)
        translateToggleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        translateToggleButton.addTarget(self, action: #selector(handleToggleTranslation), for: .touchUpInside)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0
        metaLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        card.addSubview(bioLabel)
        card.addSubview(translateToggleButton)
        card.addSubview(metaLabel)

        let stretch = card.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        stretch.priority = .defaultHigh

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 720),
            stretch,
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),

            translateToggleButton.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            translateToggleButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            translateToggleButton.widthAnchor.constraint(equalToConstant: 30),
            translateToggleButton.heightAnchor.constraint(equalToConstant: 30),

            bioLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            bioLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            bioLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -48),

            metaLabel.topAnchor.constraint(equalTo: bioLabel.bottomAnchor, constant: 14),
            metaLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            metaLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        TranslationRevealAnimator.cancelAnimations(on: bioLabel)
        onToggleTranslation = nil
    }

    func configure(
        profile: UserProfileViewController.ProfilePayload,
        translatedBio: String?,
        showingOriginal: Bool,
        onToggleTranslation: @escaping () -> Void
    ) {
        self.onToggleTranslation = onToggleTranslation
        let rawBio = profile.comment.isEmpty ? "暂无个人简介" : profile.comment
        updateTranslation(translated: translatedBio, original: rawBio, showingOriginal: showingOriginal, animated: false)
        metaLabel.text = Self.metaText(for: profile)
    }

    func updateTranslation(translated: String?, original: String, showingOriginal: Bool, animated: Bool) {
        let hasTranslation = TranslationService.shared.isFeatureAvailable
            && (translated?.isEmpty == false)
            && translated != original
        translateToggleButton.isHidden = !hasTranslation
        TranslationRevealAnimator.updateToggleButton(translateToggleButton, showingOriginal: showingOriginal)
        let targetText = (hasTranslation && !showingOriginal) ? (translated ?? original) : original
        TranslationRevealAnimator.applyMagicSweep(to: bioLabel, newText: targetText, animated: animated)
    }

    @objc private func handleToggleTranslation() {
        onToggleTranslation?()
    }
}
