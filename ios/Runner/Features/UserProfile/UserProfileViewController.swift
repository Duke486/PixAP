import Flutter
import UIKit

/// Native Apple-first Artist Profile screen (`UsersPage` replacement).
///
/// Uses a single `UICollectionView` with `WaterfallLayout`, real `UIGlassEffect` +
/// `UISegmentedControl` bars (`作品 | 收藏 | 详情` and `插画 | 漫画`), shared
/// `ArtworkGridCell` cards, and native `UIViewController.Transition.zoom` into
/// `ArtworkPagerViewController` — eliminating all Flutter transition flashes and
/// giving segmented controls full iOS 26/27 Liquid Glass refraction + bubble feedback.
final class UserProfileViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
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
        let bookmarks: [ArtworkCardItem]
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

    private var profile: ProfilePayload?
    private var primaryTab = 0 // 0: works, 1: bookmarks, 2: bio
    private var workTypeIndex = 0 // 0: illust, 1: manga
    private var bookmarkRestrictIndex = 0 // 0: public, 1: private
    private var worksItems: [ArtworkCardItem] = []
    private var bookmarkItems: [ArtworkCardItem] = []
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true, nsfwMode: "mask")
    private var loadingMore = false
    private weak var activePager: ArtworkPagerViewController?

    private var activeArtworks: [ArtworkCardItem] {
        primaryTab == 0 ? worksItems : (primaryTab == 1 ? bookmarkItems : [])
    }

    init(userId: Int, messenger: FlutterBinaryMessenger) {
        self.userId = userId
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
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
        fetchProfile()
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
            let name = self.profile?.name ?? ""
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

    // MARK: - Networking

    private func fetchProfile() {
        let workType = workTypeIndex == 0 ? "illust" : "manga"
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        channel.invokeMethod(
            "fetchUserProfile",
            arguments: ["id": userId, "workType": workType, "restrict": restrict]
        ) { [weak self] raw in
            guard let self else { return }
            self.refreshControl.endRefreshing()
            self.loadingMore = false
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(ProfilePayload.self, from: data) else {
                return
            }
            self.profile = decoded
            self.config = decoded.config
            self.worksItems = decoded.works
            self.bookmarkItems = decoded.bookmarks
            self.waterfallLayout.defaultColumns = max(1, decoded.config.columns)
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
            self.activePager?.updateItems(self.activeArtworks)
        }
    }

    @objc private func handleRefresh() {
        fetchProfile()
    }

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleShare() {
        let url = URL(string: "https://www.pixiv.net/users/\(userId)")!
        let vc = UIActivityViewController(activityItems: [profile?.name ?? "", url], applicationActivities: nil)
        if let pop = vc.popoverPresentationController {
            pop.sourceView = shareButton
            pop.sourceRect = shareButton.bounds
        }
        present(vc, animated: true)
    }

    @objc private func handlePinnedSegmentChanged() {
        let next = pinnedSegmented.selectedSegmentIndex
        guard next != primaryTab else { return }
        primaryTab = next
        UISelectionFeedbackGenerator().selectionChanged()
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
    }

    private func toggleFollow(isPrivate: Bool = false) {
        guard var current = profile else { return }
        current.isFollowed.toggle()
        profile = current
        UISelectionFeedbackGenerator().selectionChanged()
        collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
        channel.invokeMethod("followAuthor", arguments: [
            "id": userId,
            "follow": current.isFollowed,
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
            return profile == nil ? 0 : 1
        case .content:
            if primaryTab == 2 { return profile == nil ? 0 : 1 }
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
            if let profile {
                cell.configure(
                    profile: profile,
                    primaryTab: primaryTab,
                    workTypeIndex: workTypeIndex,
                    bookmarkRestrictIndex: bookmarkRestrictIndex,
                    onSelectPrimary: { [weak self] idx in
                        guard let self, self.primaryTab != idx else { return }
                        self.primaryTab = idx
                        self.pinnedSegmented.selectedSegmentIndex = idx
                        UISelectionFeedbackGenerator().selectionChanged()
                        self.waterfallLayout.invalidateLayout()
                        self.collectionView.reloadData()
                    },
                    onSelectSubFilter: { [weak self] subIdx in
                        guard let self else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        if self.primaryTab == 0 {
                            self.workTypeIndex = subIdx
                        } else if self.primaryTab == 1 {
                            self.bookmarkRestrictIndex = subIdx
                        }
                        self.fetchProfile()
                    },
                    onToggleFollow: { [weak self] in
                        self?.toggleFollow()
                    }
                )
            }
            return cell

        case .content:
            if primaryTab == 2 {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileBioCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileBioCell
                if let profile { cell.configure(profile: profile) }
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

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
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
            guard let profile else { return 280 }
            let showsSub = primaryTab == 0 || (primaryTab == 1 && profile.isMe)
            return ProfileHeaderCell.preferredHeight(showsSubFilter: showsSub)
        case .content:
            if primaryTab == 2 {
                return ProfileBioCell.preferredHeight(profile: profile, width: width)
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

// MARK: - Profile Header Cell

private final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileHeaderCell"

    static func preferredHeight(showsSubFilter: Bool) -> CGFloat {
        showsSubFilter ? 344 : 296
    }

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
        statsLabel.text = "ID \(profile.id)  ·  关注 \(profile.totalFollowUsers)  ·  作品 \(profile.totalIllusts + profile.totalManga)"

        followButton.isHidden = profile.isMe
        var followCfg = followButton.configuration
        followCfg?.title = profile.isFollowed ? "已关注" : "关注"
        followCfg?.baseBackgroundColor = profile.isFollowed ? .tertiarySystemFill : .tintColor
        followCfg?.baseForegroundColor = profile.isFollowed ? .label : .white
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

        if let cachedBanner = NativeArtworkImageLoader.shared.cachedImage(path: profile.bannerPath, url: profile.bannerUrl) {
            bannerImageView.image = cachedBanner
        } else {
            bannerImageView.image = nil
            bannerToken = NativeArtworkImageLoader.shared.loadImage(path: profile.bannerPath, url: profile.bannerUrl) { [weak self] img in
                guard let self, let img else { return }
                UIView.transition(with: self.bannerImageView, duration: 0.24, options: .transitionCrossDissolve) {
                    self.bannerImageView.image = img
                }
            }
        }

        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: profile.avatarUrl) {
            avatarImageView.image = cachedAvatar
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: profile.avatarPath, url: profile.avatarUrl) { [weak self] img in
                guard let self, let img else { return }
                UIView.transition(with: self.avatarImageView, duration: 0.22, options: .transitionCrossDissolve) {
                    self.avatarImageView.image = img
                }
            }
        }
    }

    private func buildView() {
        contentView.backgroundColor = .clear

        bannerImageView.translatesAutoresizingMaskIntoConstraints = false
        bannerImageView.contentMode = .scaleAspectFill
        bannerImageView.clipsToBounds = true
        bannerImageView.backgroundColor = .tertiarySystemFill
        bannerImageView.layer.cornerRadius = 18
        bannerImageView.layer.cornerCurve = .continuous
        contentView.addSubview(bannerImageView)

        avatarContainer.translatesAutoresizingMaskIntoConstraints = false
        avatarContainer.backgroundColor = .systemGroupedBackground
        avatarContainer.layer.cornerRadius = 39
        contentView.addSubview(avatarContainer)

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
        contentView.addSubview(nameLabel)

        statsLabel.translatesAutoresizingMaskIntoConstraints = false
        statsLabel.font = .preferredFont(forTextStyle: .caption1)
        statsLabel.textColor = .secondaryLabel
        statsLabel.numberOfLines = 1
        contentView.addSubview(statsLabel)

        var followCfg = UIButton.Configuration.filled()
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        followButton.configuration = followCfg
        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.addTarget(self, action: #selector(tapFollow), for: .touchUpInside)
        contentView.addSubview(followButton)

        primaryGlass.translatesAutoresizingMaskIntoConstraints = false
        primaryGlass.cornerConfiguration = .capsule()
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(changedPrimary), for: .valueChanged)
        primaryGlass.contentView.addSubview(primaryControl)
        contentView.addSubview(primaryGlass)

        subGlass.translatesAutoresizingMaskIntoConstraints = false
        subGlass.cornerConfiguration = .capsule()
        subControl.translatesAutoresizingMaskIntoConstraints = false
        subControl.apportionsSegmentWidthsByContent = true
        subControl.addTarget(self, action: #selector(changedSub), for: .valueChanged)
        subGlass.contentView.addSubview(subControl)
        contentView.addSubview(subGlass)

        NSLayoutConstraint.activate([
            bannerImageView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            bannerImageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bannerImageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bannerImageView.heightAnchor.constraint(equalToConstant: 152),

            avatarContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            avatarContainer.centerYAnchor.constraint(equalTo: bannerImageView.bottomAnchor),
            avatarContainer.widthAnchor.constraint(equalToConstant: 78),
            avatarContainer.heightAnchor.constraint(equalToConstant: 78),

            avatarImageView.centerXAnchor.constraint(equalTo: avatarContainer.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: avatarContainer.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 70),
            avatarImageView.heightAnchor.constraint(equalToConstant: 70),

            followButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            followButton.topAnchor.constraint(equalTo: bannerImageView.bottomAnchor, constant: 10),

            nameLabel.topAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),

            statsLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statsLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsLabel.trailingAnchor.constraint(equalTo: nameLabel.trailingAnchor),

            primaryGlass.topAnchor.constraint(equalTo: statsLabel.bottomAnchor, constant: 12),
            primaryGlass.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            primaryGlass.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor),
            primaryGlass.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            primaryGlass.heightAnchor.constraint(equalToConstant: 38),

            primaryControl.leadingAnchor.constraint(equalTo: primaryGlass.contentView.leadingAnchor),
            primaryControl.trailingAnchor.constraint(equalTo: primaryGlass.contentView.trailingAnchor),
            primaryControl.topAnchor.constraint(equalTo: primaryGlass.contentView.topAnchor),
            primaryControl.bottomAnchor.constraint(equalTo: primaryGlass.contentView.bottomAnchor),

            subGlass.topAnchor.constraint(equalTo: primaryGlass.bottomAnchor, constant: 8),
            subGlass.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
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

    static func preferredHeight(profile: UserProfileViewController.ProfilePayload?, width: CGFloat) -> CGFloat {
        guard let profile else { return 160 }
        let text = profile.comment.isEmpty ? "暂无个人简介" : profile.comment
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: max(120, width - 32), height: 4000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.preferredFont(forTextStyle: .body)],
            context: nil
        )
        return max(140, ceil(rect.height) + 110)
    }

    private let card = UIView()
    private let bioLabel = UILabel()
    private let metaLabel = UILabel()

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

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = .preferredFont(forTextStyle: .footnote)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 0

        card.addSubview(bioLabel)
        card.addSubview(metaLabel)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),

            bioLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            bioLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            bioLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            metaLabel.topAnchor.constraint(equalTo: bioLabel.bottomAnchor, constant: 12),
            metaLabel.leadingAnchor.constraint(equalTo: bioLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: bioLabel.trailingAnchor),
            metaLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -16),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(profile: UserProfileViewController.ProfilePayload) {
        bioLabel.text = profile.comment.isEmpty ? "暂无个人简介" : profile.comment
        var extra: [String] = ["账号 @\(profile.account)"]
        if let region = profile.region, !region.isEmpty { extra.append("地区：\(region)") }
        if let web = profile.webpage, !web.isEmpty { extra.append("主页：\(web)") }
        if let tw = profile.twitterUrl, !tw.isEmpty { extra.append("社交：\(tw)") }
        metaLabel.text = extra.joined(separator: "\n")
    }
}
