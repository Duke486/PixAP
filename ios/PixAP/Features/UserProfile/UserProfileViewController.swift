import PixAPCore
import SafariServices
import UIKit

/// Native Apple-first Artist Profile screen (`UsersPage` replacement).
///
/// - Renders `ProfileHeaderCell` immediately on Frame 0 (`0ms`) using initial
///   metadata passed from the caller so opening an artist profile NEVER stalls
///   on a blank screen (#13).
/// - 4-tab single-layer `LiquidGlassSegmentedControl`: 作品 / 收藏 / 小说 / 详情.
/// - Full pagination across works, bookmarks (with tag & restrict filters), and novels,
///   plus `requestMoreArtworksForPager()` for seamless paging inside `ArtworkPagerViewController`.
/// - On iPad, constrains the cover banner, artist header, and bio card to a
///   centered `maxWidth = 720pt` column (#17), matching the pre-refactor layout.
final class UserProfileViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UIGestureRecognizerDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding {

    private enum Section: Int, CaseIterable {
        case header
        case content
    }

    private enum PrimaryTab: Int, CaseIterable {
        case works = 0
        case bookmarks = 1
        case novels = 2
        case about = 3

        static func titles(language: AppLanguage) -> [String] {
            [
                PixAPL10n.text("menu_artwork", language: language, fallback: "作品"),
                PixAPL10n.text("bookmark", language: language, fallback: "收藏"),
                PixAPL10n.text("novel", language: language, fallback: "小说"),
                PixAPL10n.text("profile_tab_about", language: language, fallback: "详情"),
            ]
        }
    }

    private let userId: Int
    private let waterfallLayout = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let refreshControl = UIRefreshControl()
    private let errorStateView = NativeErrorStateView()
    private let contentEmptyLabel = UILabel()
    private let contentLoadingIndicator = UIActivityIndicatorView(style: .medium)

    // Floating top bar (3 uniform 44x44 circular Liquid Glass buttons)
    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let moreButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let pinnedSegmented = LiquidGlassSegmentedControl(
        items: PrimaryTab.titles(language: PixAPRuntime.shared.settings.language)
    )

    private var profile: UserProfileSnapshot
    private var hasLoadedProfile = false
    private var primaryTab = 0 // 0: works, 1: bookmarks, 2: novels, 3: about/bio
    private var workTypeIndex = 0 // 0: illust, 1: manga
    private var bookmarkRestrictIndex = 0 // 0: public, 1: private

    // Works state & pagination
    private var worksItems: [ArtworkCardItem] = []
    private var worksNextUrl: String?
    private var isLoadingMoreWorks = false
    private var worksLoaded = false
    private var worksGeneration = 0

    // Bookmarks state, tag filter & pagination
    private var bookmarkItems: [ArtworkCardItem] = []
    private var bookmarksNextUrl: String?
    private var isLoadingMoreBookmarks = false
    private var bookmarksLoaded = false
    private var bookmarksGeneration = 0
    private var bookmarkTags: [PixivBookmarkTag] = []
    private var selectedBookmarkTag: String?
    private var bookmarkTagsRestrictLoaded: String?

    // Novels state & pagination
    private var novelsItems: [PixivNovel] = []
    private var novelsNextUrl: String?
    private var isLoadingMoreNovels = false
    private var novelsLoaded = false
    private var novelsGeneration = 0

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
        initialName: String? = nil,
        initialAvatarPath: String? = nil,
        initialAvatarUrl: String? = nil,
        initialFollowed: Bool? = nil
    ) {
        self.userId = userId
        let isPad = UIDevice.current.isPadOrMac
        let initialConfig = FeedDisplayConfig(
            columns: isPad ? 3 : 2,
            pureImageMode: false,
            showAIBadge: true,
            nsfwMode: PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        )
        self.config = initialConfig
        let lang = PixAPRuntime.shared.settings.language
        let fallbackArtist = String(
            format: PixAPL10n.text("profile_default_artist_format", language: lang, fallback: "画师 #%d"),
            userId
        )
        let displayName = (initialName?.isEmpty == false) ? initialName! : fallbackArtist
        self.profile = UserProfileSnapshot(
            id: userId,
            name: displayName,
            account: "",
            avatarPath: initialAvatarPath,
            avatarUrl: initialAvatarUrl ?? "",
            bannerPath: nil,
            bannerUrl: nil,
            isFollowed: initialFollowed ?? false,
            isMe: false,
            comment: "",
            webpage: nil,
            twitterUrl: nil,
            region: nil,
            totalFollowUsers: 0,
            totalIllusts: 0,
            totalManga: 0,
            totalNovels: 0,
            config: initialConfig,
            works: [],
            worksNextUrl: nil,
            bookmarks: nil,
            bookmarksNextUrl: nil
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        bioTranslationHandle?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        buildCollectionView()
        buildStatusViews()
        buildFloatingTopBar()
        installLeftEdgeBackGesture()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapMuteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleCoreStateDidChange(_:)), name: .pixapSettingsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleTranslationStateChanged), name: .pixapTranslationCacheDidClear, object: nil)

        fetchProfile()
    }

    private var pendingCoreRefetch = false

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let nav = navigationController, nav.viewControllers.count > 1,
           let pop = nav.interactivePopGestureRecognizer {
            pop.isEnabled = true
            pop.delegate = self
        }
        if pendingCoreRefetch {
            pendingCoreRefetch = false
            let lang = PixAPRuntime.shared.settings.language
            pinnedSegmented.configure(titles: PrimaryTab.titles(language: lang), selectedIndex: primaryTab)
            rebuildMoreMenu()
            fetchProfile()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        bioTranslationHandle?.cancel()
        bioTranslationHandle = nil
        if navigationController?.interactivePopGestureRecognizer?.delegate === self {
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }

    @objc private func handleCoreStateDidChange(_ notification: Notification) {
        guard isViewLoaded else { return }
        if notification.name == .pixapSettingsDidChange {
            let category = AppSettingsStore.changeCategory(from: notification)
            if category.requiresLayoutRefresh && !category.requiresFeedRefetch {
                config = NativeCoreService.shared.currentDisplayConfig()
                waterfallLayout.defaultColumns = max(1, config.columns)
                waterfallLayout.invalidateLayout()
                collectionView.reloadData()
                return
            }
            guard category.requiresFeedRefetch else { return }
        }
        let lang = PixAPRuntime.shared.settings.language
        pinnedSegmented.configure(titles: PrimaryTab.titles(language: lang), selectedIndex: primaryTab)
        rebuildMoreMenu()
        if isPixAPActivelyVisible {
            pendingCoreRefetch = false
            fetchProfile()
        } else {
            pendingCoreRefetch = true
        }
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        collectionView.reloadData()
    }

    private func installLeftEdgeBackGesture() {
        view.addGestureRecognizer(leftEdgePan)
        collectionView.panGestureRecognizer.require(toFail: leftEdgePan)
    }

    private func buildCollectionView() {
        let pad = UIDevice.current.isPadOrMac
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
        collectionView.register(ProfileNovelCell.self, forCellWithReuseIdentifier: ProfileNovelCell.reuseIdentifier)
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        view.addSubview(collectionView)
    }

    private func buildStatusViews() {
        contentEmptyLabel.font = .preferredFont(forTextStyle: .callout)
        contentEmptyLabel.textColor = .secondaryLabel
        contentEmptyLabel.textAlignment = .center
        contentEmptyLabel.numberOfLines = 0
        contentEmptyLabel.isHidden = true
        contentEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentEmptyLabel)

        contentLoadingIndicator.hidesWhenStopped = true
        contentLoadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentLoadingIndicator)

        view.addSubview(errorStateView)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            contentEmptyLabel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            contentEmptyLabel.topAnchor.constraint(equalTo: safe.topAnchor, constant: 410),
            contentEmptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 32),
            contentEmptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -32),

            contentLoadingIndicator.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            contentLoadingIndicator.topAnchor.constraint(equalTo: safe.topAnchor, constant: 410),

            errorStateView.topAnchor.constraint(equalTo: safe.topAnchor, constant: 56),
            errorStateView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: safe.bottomAnchor),
        ])
    }

    private func buildFloatingTopBar() {
        let lang = PixAPRuntime.shared.settings.language
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = .clear
        view.addSubview(topBar)

        configureCircleGlassButton(
            backButton,
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)

        configureCircleGlassButton(
            shareButton,
            symbol: "square.and.arrow.up",
            label: PixAPL10n.text("share", language: lang, fallback: "分享")
        )
        shareButton.addTarget(self, action: #selector(handleShare), for: .touchUpInside)

        configureCircleGlassButton(
            moreButton,
            symbol: "ellipsis",
            label: PixAPL10n.text("more", language: lang, fallback: "更多")
        )
        moreButton.showsMenuAsPrimaryAction = true
        rebuildMoreMenu()

        pinnedSegmented.translatesAutoresizingMaskIntoConstraints = false
        pinnedSegmented.preferredControlHeight = 38
        pinnedSegmented.horizontalItemPadding = UIDevice.current.isPadOrMac ? 12 : 9
        pinnedSegmented.titleFont = .systemFont(ofSize: 13, weight: .medium)
        pinnedSegmented.selectedTitleFont = .systemFont(ofSize: 13, weight: .semibold)
        pinnedSegmented.apportionsSegmentWidthsByContent = true
        pinnedSegmented.selectedSegmentIndex = 0
        pinnedSegmented.alpha = 0
        pinnedSegmented.isHidden = true
        pinnedSegmented.addTarget(self, action: #selector(handlePinnedSegmentChanged), for: .valueChanged)

        topBar.addSubview(backButton)
        topBar.addSubview(pinnedSegmented)
        topBar.addSubview(shareButton)
        topBar.addSubview(moreButton)

        let safe = view.safeAreaLayoutGuide
        let pinnedCenterX = pinnedSegmented.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        pinnedCenterX.priority = .defaultLow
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

            pinnedSegmented.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            pinnedSegmented.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 6),
            pinnedSegmented.trailingAnchor.constraint(lessThanOrEqualTo: shareButton.leadingAnchor, constant: -6),
            pinnedCenterX,
            pinnedSegmented.heightAnchor.constraint(equalToConstant: 38),
        ])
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
        button.applyLiquidGlassButtonStyle()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = label
    }

    private func rebuildMoreMenu() {
        let lang = PixAPRuntime.shared.settings.language
        let privateFollow = UIAction(
            title: PixAPL10n.text("profile_private_follow", language: lang, fallback: "悄悄关注"),
            image: UIImage(systemName: "lock")
        ) { [weak self] _ in
            guard let self else { return }
            self.toggleFollow(isPrivate: true)
        }
        let copyInfo = UIAction(
            title: PixAPL10n.text("profile_copy_info", language: lang, fallback: "复制画师信息"),
            image: UIImage(systemName: "doc.on.doc")
        ) { [weak self] _ in
            guard let self else { return }
            let name = self.profile.name
            UIPasteboard.general.string = "\(name) (https://www.pixiv.net/users/\(self.userId))"
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(PixAPL10n.text("copied", language: lang, fallback: "已复制"))
        }
        let muteAuthor = UIAction(
            title: PixAPL10n.text("profile_mute_artist", language: lang, fallback: "屏蔽画师"),
            image: UIImage(systemName: "person.crop.circle.badge.xmark"),
            attributes: .destructive
        ) { [weak self] _ in
            guard let self else { return }
            let uid = self.userId
            Task {
                await NativeCoreService.shared.muteAuthor(id: uid)
            }
            self.handleBack()
        }
        let danger = UIMenu(options: .displayInline, children: [muteAuthor])
        moreButton.menu = UIMenu(title: "", children: [privateFollow, copyInfo, danger])
    }

    // MARK: - Parallel, Lazy & Paginated Networking (#13)

    private func fetchProfile() {
        errorStateView.hide()
        let workType = workTypeIndex == 0 ? "illust" : "manga"
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let tag = selectedBookmarkTag
        let includeBookmarks = primaryTab == 1
        let uid = userId
        worksGeneration += 1
        let wGen = worksGeneration
        if includeBookmarks {
            bookmarksGeneration += 1
        }
        let bGen = bookmarksGeneration

        Task { @MainActor [weak self] in
            let decoded = await NativeCoreService.shared.fetchUserProfile(
                id: uid,
                workType: workType,
                restrict: restrict,
                bookmarkTag: tag,
                includeBookmarks: includeBookmarks
            )
            guard let self else { return }
            self.refreshControl.endRefreshing()
            guard let decoded else {
                let lang = PixAPRuntime.shared.settings.language
                if !self.hasLoadedProfile {
                    self.contentEmptyLabel.isHidden = true
                    self.errorStateView.show(message: nil) { [weak self] in
                        self?.fetchProfile()
                    }
                } else {
                    NativeHUD.showError(PixAPL10n.text("loading_failed_retry_message", language: lang, fallback: "加载失败，点击重试"))
                }
                return
            }
            self.hasLoadedProfile = true
            self.errorStateView.hide()
            self.profile = decoded
            self.config = decoded.config
            if self.worksGeneration == wGen {
                self.worksItems = decoded.works
                self.worksNextUrl = decoded.worksNextUrl
                self.worksLoaded = true
                self.isLoadingMoreWorks = false
            }
            if let books = decoded.bookmarks, self.bookmarksGeneration == bGen {
                self.bookmarkItems = books
                self.bookmarksNextUrl = decoded.bookmarksNextUrl
                self.bookmarksLoaded = true
                self.isLoadingMoreBookmarks = false
            }
            self.triggerBioTranslationIfNeeded()
            self.waterfallLayout.defaultColumns = max(1, decoded.config.columns)
            self.waterfallLayout.invalidateLayout()
            self.collectionView.reloadData()
            self.activePager?.updateItems(self.activeArtworks)
            self.updateContentStatusViews()
        }
    }

    private func fetchWorks(reset: Bool) {
        let workType = workTypeIndex == 0 ? "illust" : "manga"
        let uid = userId
        if reset {
            worksGeneration += 1
            isLoadingMoreWorks = true
            worksNextUrl = nil
            worksLoaded = false
            worksItems = []
            collectionView.reloadData()
            updateContentStatusViews()
        } else {
            guard !isLoadingMoreWorks, let cursor = worksNextUrl, !cursor.isEmpty else { return }
            isLoadingMoreWorks = true
        }
        let gen = worksGeneration
        let cursor = reset ? nil : worksNextUrl
        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchUserWorksPage(
                userId: uid,
                workType: workType,
                nextUrl: cursor
            )
            guard let self, self.worksGeneration == gen else { return }
            self.isLoadingMoreWorks = false
            self.worksLoaded = true
            self.worksNextUrl = page.nextUrl
            if reset {
                self.worksItems = page.items
            } else {
                let seen = Set(self.worksItems.map(\.id))
                self.worksItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            }
            if self.primaryTab == 0 {
                self.waterfallLayout.invalidateLayout()
                self.collectionView.reloadData()
                self.activePager?.updateItems(self.activeArtworks)
                self.updateContentStatusViews()
            }
        }
    }

    private func fetchBookmarks(reset: Bool) {
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        let tag = selectedBookmarkTag
        let uid = userId
        if reset {
            bookmarksGeneration += 1
            isLoadingMoreBookmarks = true
            bookmarksNextUrl = nil
            bookmarksLoaded = false
            if primaryTab == 1 {
                updateContentStatusViews()
            }
        } else {
            guard !isLoadingMoreBookmarks, let cursor = bookmarksNextUrl, !cursor.isEmpty else { return }
            isLoadingMoreBookmarks = true
        }
        let gen = bookmarksGeneration
        let cursor = reset ? nil : bookmarksNextUrl
        Task { @MainActor [weak self] in
            let page = await NativeCoreService.shared.fetchUserBookmarksPage(
                userId: uid,
                restrict: restrict,
                tag: tag,
                nextUrl: cursor
            )
            guard let self, self.bookmarksGeneration == gen else { return }
            self.isLoadingMoreBookmarks = false
            self.bookmarksLoaded = true
            self.bookmarksNextUrl = page.nextUrl
            if reset {
                self.bookmarkItems = page.items
            } else {
                let seen = Set(self.bookmarkItems.map(\.id))
                self.bookmarkItems.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            }
            if self.primaryTab == 1 {
                self.waterfallLayout.invalidateLayout()
                self.collectionView.reloadData()
                self.activePager?.updateItems(self.activeArtworks)
                self.updateContentStatusViews()
            }
        }
    }

    private func fetchBookmarkTagsIfNeeded(force: Bool = false) {
        let restrict = bookmarkRestrictIndex == 0 ? "public" : "private"
        guard force || bookmarkTagsRestrictLoaded != restrict else { return }
        bookmarkTagsRestrictLoaded = restrict
        let uid = userId
        Task { @MainActor [weak self] in
            let tags = await NativeCoreService.shared.fetchUserBookmarkTags(userId: uid, restrict: restrict)
            guard let self else { return }
            let currentRestrict = self.bookmarkRestrictIndex == 0 ? "public" : "private"
            guard currentRestrict == restrict else { return }
            self.bookmarkTags = tags
            if self.primaryTab == 1 {
                self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
            }
        }
    }

    private func fetchNovels(reset: Bool) {
        let uid = userId
        if reset {
            novelsGeneration += 1
            isLoadingMoreNovels = true
            novelsNextUrl = nil
            novelsLoaded = false
            if primaryTab == 2 {
                updateContentStatusViews()
            }
        } else {
            guard !isLoadingMoreNovels, let cursor = novelsNextUrl, !cursor.isEmpty else { return }
            isLoadingMoreNovels = true
        }
        let gen = novelsGeneration
        let cursor = reset ? nil : novelsNextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resp = try await PixAPRuntime.shared.api.getUserNovels(userId: uid, nextURL: cursor)
                guard self.novelsGeneration == gen else { return }
                self.isLoadingMoreNovels = false
                self.novelsLoaded = true
                self.novelsNextUrl = resp.nextUrl
                if reset {
                    self.novelsItems = resp.novels
                } else {
                    let seen = Set(self.novelsItems.map(\.id))
                    self.novelsItems.append(contentsOf: resp.novels.filter { !seen.contains($0.id) })
                }
                if self.primaryTab == 2 {
                    self.waterfallLayout.invalidateLayout()
                    self.collectionView.reloadData()
                    self.updateContentStatusViews()
                }
            } catch {
                guard self.novelsGeneration == gen else { return }
                self.isLoadingMoreNovels = false
                self.novelsLoaded = true
                if self.primaryTab == 2 {
                    NativeHUD.showError(error.localizedDescription)
                    self.updateContentStatusViews()
                }
            }
        }
    }

    private func updateContentStatusViews() {
        guard errorStateView.isHidden else {
            contentEmptyLabel.isHidden = true
            contentLoadingIndicator.stopAnimating()
            return
        }
        let lang = PixAPRuntime.shared.settings.language
        switch primaryTab {
        case 0:
            let loading = isLoadingMoreWorks && worksItems.isEmpty
            loading ? contentLoadingIndicator.startAnimating() : contentLoadingIndicator.stopAnimating()
            contentEmptyLabel.text = PixAPL10n.text("profile_empty_works", language: lang, fallback: "暂无作品")
            contentEmptyLabel.isHidden = loading || !worksLoaded || !worksItems.isEmpty
        case 1:
            let loading = isLoadingMoreBookmarks && bookmarkItems.isEmpty
            loading ? contentLoadingIndicator.startAnimating() : contentLoadingIndicator.stopAnimating()
            contentEmptyLabel.text = PixAPL10n.text("profile_empty_bookmarks", language: lang, fallback: "暂无收藏")
            contentEmptyLabel.isHidden = loading || !bookmarksLoaded || !bookmarkItems.isEmpty
        case 2:
            let loading = isLoadingMoreNovels && novelsItems.isEmpty
            loading ? contentLoadingIndicator.startAnimating() : contentLoadingIndicator.stopAnimating()
            contentEmptyLabel.text = PixAPL10n.text("profile_empty_novels", language: lang, fallback: "暂无小说")
            contentEmptyLabel.isHidden = loading || !novelsLoaded || !novelsItems.isEmpty
        default:
            contentLoadingIndicator.stopAnimating()
            contentEmptyLabel.isHidden = true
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
            if self.primaryTab == 3 {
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

    @objc private func handleRefresh() {
        if primaryTab == 1 {
            bookmarksLoaded = false
            fetchBookmarkTagsIfNeeded(force: true)
        } else if primaryTab == 2 {
            fetchNovels(reset: true)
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
        PixAPHaptics.selection()
        if idx == 1 {
            if !bookmarksLoaded && !isLoadingMoreBookmarks {
                fetchBookmarks(reset: true)
            }
            fetchBookmarkTagsIfNeeded()
        } else if idx == 2 {
            if !novelsLoaded && !isLoadingMoreNovels {
                fetchNovels(reset: true)
            }
        }
        waterfallLayout.invalidateLayout()
        collectionView.reloadData()
        updateContentStatusViews()
    }

    private func toggleFollow(isPrivate: Bool = false) {
        let nextFollowed = isPrivate ? true : !profile.isFollowed
        profile = profile.withFollowed(nextFollowed)
        PixAPHaptics.selection()
        collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
        let uid = userId
        Task {
            await NativeCoreService.shared.followAuthor(userId: uid, follow: nextFollowed, isPrivate: isPrivate)
        }
    }

    private func toggleArtworkBookmark(id: Int, isPrivate: Bool) {
        func patch(_ list: inout [ArtworkCardItem]) -> Bool {
            guard let idx = list.firstIndex(where: { $0.id == id }) else { return false }
            let old = list[idx]
            let nextState = isPrivate ? true : !old.isBookmarked
            list[idx] = ArtworkCardItem(
                id: old.id,
                title: old.title,
                authorName: old.authorName,
                authorId: old.authorId,
                imagePath: old.imagePath,
                imageUrl: old.imageUrl,
                width: old.width,
                height: old.height,
                pageCount: old.pageCount,
                isBookmarked: nextState,
                isAI: old.isAI,
                isUgoira: old.isUgoira,
                isMuted: old.isMuted,
                isNsfw: old.isNsfw,
                tags: old.tags,
                maskMode: old.maskMode,
                totalBookmarks: old.totalBookmarks
            )
            return true
        }
        let changedWorks = patch(&worksItems)
        let changedBookmarks = patch(&bookmarkItems)
        if (primaryTab == 0 && changedWorks) || (primaryTab == 1 && changedBookmarks) {
            collectionView.reloadData()
            activePager?.updateItems(activeArtworks)
        }
        Task {
            await NativeCoreService.shared.bookmarkArtwork(id: id, isPrivate: isPrivate)
        }
    }

    private func openExternalLink(_ rawURL: String) {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized) else { return }
        PixAPHaptics.impact(.light)
        let scheme = url.scheme?.lowercased()
        if scheme == "http" || scheme == "https" {
            let safari = SFSafariViewController(url: url)
            safari.modalPresentationStyle = .pageSheet
            present(safari, animated: true)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func openFollowingList() {
        PixAPHaptics.selection()
        let vc = UserFollowingListViewController(
            userId: userId,
            userName: profile.name,
            isMe: profile.isMe
        )
        if let nav = navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            present(nav, animated: true)
        }
    }

    private func openNovel(_ novel: PixivNovel) {
        let reader = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
        if let nav = navigationController {
            nav.pushViewController(reader, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: reader)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            present(nav, animated: true)
        }
    }

    private func triggerPaginationIfNeeded() {
        switch primaryTab {
        case 0:
            fetchWorks(reset: false)
        case 1:
            fetchBookmarks(reset: false)
        case 2:
            fetchNovels(reset: false)
        default:
            break
        }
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
            switch primaryTab {
            case 0: return worksItems.count
            case 1: return bookmarkItems.count
            case 2: return novelsItems.count
            case 3: return 1
            default: return 0
            }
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
                bookmarkTags: bookmarkTags,
                selectedBookmarkTag: selectedBookmarkTag,
                onSelectPrimary: { [weak self] idx in
                    self?.switchPrimaryTab(to: idx)
                },
                onSelectSubFilter: { [weak self] subIdx in
                    guard let self else { return }
                    PixAPHaptics.selection()
                    if self.primaryTab == 0 {
                        guard self.workTypeIndex != subIdx else { return }
                        self.workTypeIndex = subIdx
                        self.fetchWorks(reset: true)
                    } else if self.primaryTab == 1 {
                        guard self.bookmarkRestrictIndex != subIdx else { return }
                        self.bookmarkRestrictIndex = subIdx
                        self.selectedBookmarkTag = nil
                        self.bookmarkTags = []
                        self.bookmarkTagsRestrictLoaded = nil
                        self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
                        self.fetchBookmarkTagsIfNeeded(force: true)
                        self.fetchBookmarks(reset: true)
                    }
                },
                onSelectBookmarkTag: { [weak self] tag in
                    guard let self, self.selectedBookmarkTag != tag else { return }
                    PixAPHaptics.selection()
                    self.selectedBookmarkTag = tag
                    self.collectionView.reloadSections(IndexSet(integer: Section.header.rawValue))
                    self.fetchBookmarks(reset: true)
                },
                onToggleFollow: { [weak self] in
                    self?.toggleFollow()
                },
                onTapFollowing: { [weak self] in
                    self?.openFollowingList()
                }
            )
            return cell

        case .content:
            if primaryTab == 3 {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileBioCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileBioCell
                let lang = PixAPRuntime.shared.settings.language
                cell.configure(
                    profile: profile,
                    translatedBio: translatedBio,
                    showingOriginal: showingOriginalBio,
                    onToggleTranslation: { [weak self, weak cell] in
                        guard let self else { return }
                        self.showingOriginalBio.toggle()
                        let raw = self.profile.comment.trimmingCharacters(in: .whitespacesAndNewlines)
                        let fallback = PixAPL10n.text("profile_empty_bio", language: lang, fallback: "暂无个人简介")
                        cell?.updateTranslation(
                            translated: self.translatedBio,
                            original: raw.isEmpty ? fallback : raw,
                            showingOriginal: self.showingOriginalBio,
                            animated: true
                        )
                        self.waterfallLayout.invalidateLayout()
                    },
                    onOpenURL: { [weak self] urlString in
                        self?.openExternalLink(urlString)
                    }
                )
                return cell
            }

            if primaryTab == 2 {
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: ProfileNovelCell.reuseIdentifier,
                    for: indexPath
                ) as! ProfileNovelCell
                if novelsItems.indices.contains(indexPath.item) {
                    cell.configure(with: novelsItems[indexPath.item], nsfwMode: config.effectiveNsfwMode)
                }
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
                    self?.toggleArtworkBookmark(id: item.id, isPrivate: false)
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
        guard Section(rawValue: indexPath.section) == .content else { return }

        if primaryTab == 2 {
            guard novelsItems.indices.contains(indexPath.item) else { return }
            openNovel(novelsItems[indexPath.item])
            return
        }

        guard primaryTab == 0 || primaryTab == 1 else { return }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: items,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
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
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard Section(rawValue: indexPath.section) == .content,
              primaryTab == 0 || primaryTab == 1 else {
            return nil
        }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onBookmark: { [weak self] isPrivate in
                self?.toggleArtworkBookmark(id: item.id, isPrivate: isPrivate)
            },
            onMuteWork: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteWork(id: item.id)
                    self?.worksItems.removeAll { $0.id == item.id }
                    self?.bookmarkItems.removeAll { $0.id == item.id }
                    self?.waterfallLayout.invalidateLayout()
                    self?.collectionView.reloadData()
                }
            },
            onMuteAuthor: { [weak self] in
                Task { @MainActor [weak self] in
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                    guard let self else { return }
                    if item.authorId == self.userId {
                        self.handleBack()
                    } else {
                        self.worksItems.removeAll { $0.authorId == item.authorId }
                        self.bookmarkItems.removeAll { $0.authorId == item.authorId }
                        self.waterfallLayout.invalidateLayout()
                        self.collectionView.reloadData()
                    }
                }
            }
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        guard Section(rawValue: indexPath.section) == .content else { return }
        switch primaryTab {
        case 0 where !worksItems.isEmpty && indexPath.item >= max(worksItems.count - 6, 0):
            fetchWorks(reset: false)
        case 1 where !bookmarkItems.isEmpty && indexPath.item >= max(bookmarkItems.count - 6, 0):
            fetchBookmarks(reset: false)
        case 2 where !novelsItems.isEmpty && indexPath.item >= max(novelsItems.count - 4, 0):
            fetchNovels(reset: false)
        default:
            break
        }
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
        if shouldShowPinned == pinnedSegmented.isHidden {
            pinnedSegmented.isHidden = false
            UIView.animate(springDuration: 0.28, bounce: 0.1) {
                self.pinnedSegmented.alpha = shouldShowPinned ? 1 : 0
            } completion: { _ in
                if !shouldShowPinned {
                    self.pinnedSegmented.isHidden = true
                }
            }
        }

        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        if scrolled > 0 {
            let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
            if remaining < 600 {
                triggerPaginationIfNeeded()
            }
        }
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        guard let sec = Section(rawValue: section) else { return 1 }
        if sec == .header || primaryTab == 3 { return 1 }
        if primaryTab == 2 {
            return (UIDevice.current.isPadOrMac && collectionView.bounds.width >= 680) ? 2 : 1
        }
        return max(1, config.columns)
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard let sec = Section(rawValue: indexPath.section) else { return 200 }
        switch sec {
        case .header:
            let showsSub = primaryTab == 0 || primaryTab == 1
            return ProfileHeaderCell.preferredHeight(showsSubFilter: showsSub)
        case .content:
            if primaryTab == 3 {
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
            if primaryTab == 2 {
                return ProfileNovelCell.preferredHeight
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

    func requestMoreArtworksForPager() {
        if primaryTab == 0 {
            fetchWorks(reset: false)
        } else if primaryTab == 1 {
            fetchBookmarks(reset: false)
        }
    }
}

// MARK: - Profile Header Cell (Centered maxWidth = 720pt on iPad — #17)

private final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileHeaderCell"

    static func preferredHeight(showsSubFilter: Bool) -> CGFloat {
        let padExtra: CGFloat = UIDevice.current.isPadOrMac ? 20 : 0
        return (showsSubFilter ? 352 : 304) + padExtra
    }

    private let centeredColumn = UIView()
    private let bannerPlaceholder = UIView()
    private let bannerImageView = UIImageView()
    private let avatarContainer = UIView()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private let statsStack = UIStackView()
    private let idLabel = UILabel()
    private let dot1Label = UILabel()
    private let followingButton = UIButton(type: .system)
    private let dot2Label = UILabel()
    private let worksCountLabel = UILabel()
    private let followButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let primaryControl = LiquidGlassSegmentedControl(
        items: [
            PixAPL10n.text("menu_artwork", language: PixAPRuntime.shared.settings.language, fallback: "作品"),
            PixAPL10n.text("bookmark", language: PixAPRuntime.shared.settings.language, fallback: "收藏"),
            PixAPL10n.text("novel", language: PixAPRuntime.shared.settings.language, fallback: "小说"),
            PixAPL10n.text("profile_tab_about", language: PixAPRuntime.shared.settings.language, fallback: "详情"),
        ]
    )
    private let subFilterRow = UIStackView()
    private let subControl = LiquidGlassSegmentedControl()
    private let tagFilterButton = UIButton(type: .system)

    private var bannerToken: UUID?
    private var avatarToken: UUID?
    private var onSelectPrimary: ((Int) -> Void)?
    private var onSelectSub: ((Int) -> Void)?
    private var onSelectBookmarkTag: ((String?) -> Void)?
    private var onToggleFollow: (() -> Void)?
    private var onTapFollowing: (() -> Void)?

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
        profile: UserProfileSnapshot,
        primaryTab: Int,
        workTypeIndex: Int,
        bookmarkRestrictIndex: Int,
        bookmarkTags: [PixivBookmarkTag],
        selectedBookmarkTag: String?,
        onSelectPrimary: @escaping (Int) -> Void,
        onSelectSubFilter: @escaping (Int) -> Void,
        onSelectBookmarkTag: @escaping (String?) -> Void,
        onToggleFollow: @escaping () -> Void,
        onTapFollowing: @escaping () -> Void
    ) {
        self.onSelectPrimary = onSelectPrimary
        self.onSelectSub = onSelectSubFilter
        self.onSelectBookmarkTag = onSelectBookmarkTag
        self.onToggleFollow = onToggleFollow
        self.onTapFollowing = onTapFollowing

        let lang = PixAPRuntime.shared.settings.language
        nameLabel.text = profile.name

        idLabel.text = "ID \(profile.id)"
        let totalWorks = profile.totalIllusts + profile.totalManga
        let hasStats = totalWorks > 0 || profile.totalFollowUsers > 0 || profile.totalNovels > 0
        dot1Label.isHidden = !hasStats
        followingButton.isHidden = !hasStats
        dot2Label.isHidden = !hasStats
        worksCountLabel.isHidden = !hasStats

        if hasStats {
            let followText = String(
                format: PixAPL10n.text("profile_stat_following_format", language: lang, fallback: "关注 %d"),
                profile.totalFollowUsers
            )
            var fCfg = UIButton.Configuration.plain()
            fCfg.title = followText
            fCfg.image = UIImage(
                systemName: "chevron.right",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            )
            fCfg.imagePlacement = .trailing
            fCfg.imagePadding = 2
            fCfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 2)
            fCfg.baseForegroundColor = .tintColor
            fCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .preferredFont(forTextStyle: .caption1)
                return out
            }
            followingButton.configuration = fCfg

            var worksSummary = String(
                format: PixAPL10n.text("profile_stat_works_format", language: lang, fallback: "作品 %d"),
                totalWorks
            )
            if profile.totalNovels > 0 {
                let novelPart = String(
                    format: PixAPL10n.text("profile_stat_novels_format", language: lang, fallback: "小说 %d"),
                    profile.totalNovels
                )
                worksSummary += " · " + novelPart
            }
            worksCountLabel.text = worksSummary
        }

        followButton.isHidden = profile.isMe
        var followCfg: UIButton.Configuration
        if profile.isFollowed {
            followCfg = UIButton.Configuration.glass()
            followCfg.baseForegroundColor = .secondaryLabel
            followCfg.title = PixAPL10n.text("followed", language: lang, fallback: "已关注")
        } else {
            followCfg = UIButton.Configuration.prominentGlass()
            followCfg.baseBackgroundColor = .systemBlue
            followCfg.baseForegroundColor = .white
            followCfg.title = PixAPL10n.text("follow", language: lang, fallback: "关注")
        }
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        followCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        followButton.configuration = followCfg

        let primaryTitles = [
            PixAPL10n.text("menu_artwork", language: lang, fallback: "作品"),
            PixAPL10n.text("bookmark", language: lang, fallback: "收藏"),
            PixAPL10n.text("novel", language: lang, fallback: "小说"),
            PixAPL10n.text("profile_tab_about", language: lang, fallback: "详情"),
        ]
        if primaryControl.titles != primaryTitles {
            primaryControl.configure(titles: primaryTitles, selectedIndex: primaryTab)
        } else {
            primaryControl.selectedSegmentIndex = primaryTab
        }

        subControl.removeAllSegments()
        if primaryTab == 0 {
            subFilterRow.isHidden = false
            subControl.isHidden = false
            tagFilterButton.isHidden = true
            subControl.insertSegment(
                withTitle: PixAPL10n.text("illust", language: lang, fallback: "插画"),
                at: 0,
                animated: false
            )
            subControl.insertSegment(
                withTitle: PixAPL10n.text("manga", language: lang, fallback: "漫画"),
                at: 1,
                animated: false
            )
            subControl.selectedSegmentIndex = workTypeIndex
        } else if primaryTab == 1 {
            subFilterRow.isHidden = false
            if profile.isMe {
                subControl.isHidden = false
                subControl.insertSegment(
                    withTitle: PixAPL10n.text("public", language: lang, fallback: "公开"),
                    at: 0,
                    animated: false
                )
                subControl.insertSegment(
                    withTitle: PixAPL10n.text("private", language: lang, fallback: "私密"),
                    at: 1,
                    animated: false
                )
                subControl.selectedSegmentIndex = bookmarkRestrictIndex
            } else {
                subControl.isHidden = true
            }
            tagFilterButton.isHidden = false
            configureTagFilterButton(tags: bookmarkTags, selectedTag: selectedBookmarkTag, language: lang)
        } else {
            subFilterRow.isHidden = true
            subControl.isHidden = true
            tagFilterButton.isHidden = true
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
        let avatarUrl = profile.avatarUrl.isEmpty ? nil : profile.avatarUrl
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(path: profile.avatarPath, url: avatarUrl) {
            avatarImageView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.avatarPath,
                url: avatarUrl,
                priority: true
            ) { [weak self] img in
                guard let self, let img else { return }
                self.avatarImageView.setArtworkImage(img, animated: true)
            }
        }
    }

    private func configureTagFilterButton(tags: [PixivBookmarkTag], selectedTag: String?, language: AppLanguage) {
        let active = selectedTag != nil
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "tag",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        cfg.title = selectedTag ?? PixAPL10n.text("tag", language: language, fallback: "标签")
        cfg.imagePadding = 5
        cfg.baseForegroundColor = active ? .white : .label
        if active { cfg.baseBackgroundColor = tintColor }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 11)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        tagFilterButton.configuration = cfg
        tagFilterButton.applyLiquidGlassButtonStyle()

        var actions: [UIAction] = [
            UIAction(
                title: PixAPL10n.text("all_tags", language: language, fallback: "全部标签"),
                state: selectedTag == nil ? .on : .off
            ) { [weak self] _ in
                self?.onSelectBookmarkTag?(nil)
            }
        ]
        for tag in tags.prefix(40) {
            actions.append(
                UIAction(
                    title: "#\(tag.name) (\(tag.count))",
                    state: selectedTag == tag.name ? .on : .off
                ) { [weak self] _ in
                    self?.onSelectBookmarkTag?(tag.name)
                }
            )
        }
        tagFilterButton.menu = UIMenu(
            title: PixAPL10n.text("bookmark_tag_filter_title", language: language, fallback: "按收藏标签筛选"),
            children: actions
        )
    }

    private func buildView() {
        contentView.backgroundColor = .clear
        let isPad = UIDevice.current.isPadOrMac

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
        avatarContainer.backgroundColor = .pixapGroupedBackground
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

        idLabel.font = .preferredFont(forTextStyle: .caption1)
        idLabel.textColor = .secondaryLabel
        idLabel.setContentHuggingPriority(.required, for: .horizontal)

        dot1Label.text = "·"
        dot1Label.font = .preferredFont(forTextStyle: .caption1)
        dot1Label.textColor = .tertiaryLabel

        followingButton.addTarget(self, action: #selector(tapFollowing), for: .touchUpInside)
        followingButton.setContentHuggingPriority(.required, for: .horizontal)

        dot2Label.text = "·"
        dot2Label.font = .preferredFont(forTextStyle: .caption1)
        dot2Label.textColor = .tertiaryLabel

        worksCountLabel.font = .preferredFont(forTextStyle: .caption1)
        worksCountLabel.textColor = .secondaryLabel
        worksCountLabel.lineBreakMode = .byTruncatingTail

        statsStack.axis = .horizontal
        statsStack.alignment = .center
        statsStack.spacing = 6
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        [idLabel, dot1Label, followingButton, dot2Label, worksCountLabel].forEach {
            statsStack.addArrangedSubview($0)
        }
        centeredColumn.addSubview(statsStack)

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.addTarget(self, action: #selector(tapFollow), for: .touchUpInside)
        centeredColumn.addSubview(followButton)

        primaryControl.preferredControlHeight = 38
        primaryControl.horizontalItemPadding = isPad ? 14 : 11
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(changedPrimary), for: .valueChanged)
        centeredColumn.addSubview(primaryControl)

        subControl.preferredControlHeight = 36
        subControl.translatesAutoresizingMaskIntoConstraints = false
        subControl.apportionsSegmentWidthsByContent = true
        subControl.addTarget(self, action: #selector(changedSub), for: .valueChanged)

        tagFilterButton.showsMenuAsPrimaryAction = true
        tagFilterButton.translatesAutoresizingMaskIntoConstraints = false

        subFilterRow.axis = .horizontal
        subFilterRow.alignment = .center
        subFilterRow.spacing = 8
        subFilterRow.translatesAutoresizingMaskIntoConstraints = false
        subFilterRow.addArrangedSubview(subControl)
        subFilterRow.addArrangedSubview(tagFilterButton)
        centeredColumn.addSubview(subFilterRow)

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

            statsStack.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statsStack.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsStack.trailingAnchor.constraint(lessThanOrEqualTo: nameLabel.trailingAnchor),
            statsStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),

            primaryControl.topAnchor.constraint(equalTo: statsStack.bottomAnchor, constant: 12),
            primaryControl.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            primaryControl.widthAnchor.constraint(lessThanOrEqualTo: centeredColumn.widthAnchor),
            primaryControl.heightAnchor.constraint(equalToConstant: 38),

            subFilterRow.topAnchor.constraint(equalTo: primaryControl.bottomAnchor, constant: 8),
            subFilterRow.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            subFilterRow.leadingAnchor.constraint(greaterThanOrEqualTo: centeredColumn.leadingAnchor),
            subFilterRow.trailingAnchor.constraint(lessThanOrEqualTo: centeredColumn.trailingAnchor),
            subControl.heightAnchor.constraint(equalToConstant: 36),
            tagFilterButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    @objc private func tapFollow() {
        onToggleFollow?()
    }

    @objc private func tapFollowing() {
        onTapFollowing?()
    }

    @objc private func changedPrimary() {
        onSelectPrimary?(primaryControl.selectedSegmentIndex)
    }

    @objc private func changedSub() {
        onSelectSub?(subControl.selectedSegmentIndex)
    }
}

// MARK: - Profile Novel Cell

private final class ProfileNovelCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileNovelCell"
    static let preferredHeight: CGFloat = 138

    private let card = UIView()
    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let r18Badge = UILabel()
    private let contentStack = UIStackView()
    private let seriesPill = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let tagsStack = UIStackView()

    private var coverToken: UUID?
    private var generation = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateBorder()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        coverImageView.image = nil
        coverImageView.isHidden = false
        coverImageView.alpha = 1
        nsfwOverlay.reset()
        seriesPill.isHidden = true
        r18Badge.isHidden = true
        for view in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }

    private func updateBorder() {
        let dark = traitCollection.userInterfaceStyle == .dark
        card.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        card.backgroundColor = .pixapCardBackground
        card.layer.cornerRadius = 16
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)
        updateBorder()

        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.layer.cornerRadius = 10
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.clipsToBounds = true
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(coverContainer)

        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverImageView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverImageView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(nsfwOverlay)

        r18Badge.text = " R-18 "
        r18Badge.font = .systemFont(ofSize: 9.5, weight: .bold)
        r18Badge.textColor = .white
        r18Badge.backgroundColor = UIColor.systemRed.withAlphaComponent(0.88)
        r18Badge.layer.cornerRadius = 6
        r18Badge.clipsToBounds = true
        r18Badge.isHidden = true
        r18Badge.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(r18Badge)

        seriesPill.font = .systemFont(ofSize: 11, weight: .semibold)
        seriesPill.textColor = .tintColor
        seriesPill.backgroundColor = UIColor.tintColor.withAlphaComponent(0.12)
        seriesPill.layer.cornerRadius = 7
        seriesPill.layer.cornerCurve = .continuous
        seriesPill.clipsToBounds = true
        seriesPill.lineBreakMode = .byTruncatingTail
        seriesPill.isHidden = true

        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = .systemFont(ofSize: 12, weight: .medium)
        metaLabel.textColor = .secondaryLabel
        metaLabel.numberOfLines = 1

        tagsStack.axis = .horizontal
        tagsStack.alignment = .center
        tagsStack.spacing = 5
        tagsStack.distribution = .fill

        contentStack.axis = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 5
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(seriesPill)
        contentStack.addArrangedSubview(titleLabel)
        contentStack.addArrangedSubview(metaLabel)
        contentStack.addArrangedSubview(tagsStack)
        card.addSubview(contentStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverContainer.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            coverContainer.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            coverContainer.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            coverContainer.widthAnchor.constraint(equalToConstant: 80),

            coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            r18Badge.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 5),
            r18Badge.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor, constant: 5),
            r18Badge.heightAnchor.constraint(equalToConstant: 16),

            contentStack.leadingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: 12),
            contentStack.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 1),
            contentStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            contentStack.bottomAnchor.constraint(lessThanOrEqualTo: coverContainer.bottomAnchor),

            seriesPill.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    func configure(with novel: PixivNovel, nsfwMode: String) {
        generation += 1
        let gen = generation
        let lang = PixAPRuntime.shared.settings.language

        if novel.series.hasValidSeries, let sTitle = novel.series.title, !sTitle.isEmpty {
            seriesPill.text = "  \(sTitle)  "
            seriesPill.isHidden = false
        } else {
            seriesPill.isHidden = true
        }

        titleLabel.text = novel.title
        r18Badge.isHidden = !novel.isR18

        let charsText: String = {
            if novel.textLength >= 10_000 {
                let formatted = String(format: "%.1f", Double(novel.textLength) / 10_000.0)
                return String(
                    format: PixAPL10n.text("novel_word_count_ten_thousand_format", language: lang, fallback: "%@万字"),
                    formatted
                )
            }
            return String(
                format: PixAPL10n.text("novel_word_count_format", language: lang, fallback: "%d 字"),
                novel.textLength
            )
        }()
        var metaParts: [String] = [charsText, "♥ \(novel.totalBookmarks)"]
        if novel.isAI {
            metaParts.append("AI")
        }
        metaLabel.text = metaParts.joined(separator: "  ·  ")

        for view in tagsStack.arrangedSubviews {
            tagsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for tag in novel.tags.prefix(3) {
            let pill = UILabel()
            pill.text = " #\(tag.translatedName ?? tag.name) "
            pill.font = .systemFont(ofSize: 11, weight: .medium)
            pill.textColor = .secondaryLabel
            pill.backgroundColor = .tertiarySystemFill
            pill.layer.cornerRadius = 8
            pill.layer.cornerCurve = .continuous
            pill.clipsToBounds = true
            pill.lineBreakMode = .byTruncatingTail
            pill.heightAnchor.constraint(equalToConstant: 20).isActive = true
            tagsStack.addArrangedSubview(pill)
        }
        tagsStack.isHidden = tagsStack.arrangedSubviews.isEmpty

        let effectiveMode = novel.isR18 ? nsfwMode : "show"
        let replaces = effectiveMode == "replace"
        let blurred = effectiveMode == "mask"
        coverImageView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveMode, seed: novel.id)

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        guard !replaces else {
            coverImageView.image = nil
            return
        }
        let coverRaw = novel.imageUrls.medium.isEmpty ? novel.imageUrls.squareMedium : novel.imageUrls.medium
        let (path, url) = NativeCoreService.shared.resolveLocalOrRemote(coverRaw)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: path, url: url, blurred: blurred) {
            coverImageView.setArtworkImage(cached, animated: false)
        } else {
            coverImageView.image = nil
            coverImageView.alpha = 0
            coverToken = NativeArtworkImageLoader.shared.loadImage(
                path: path,
                url: url,
                blurred: blurred
            ) { [weak self] img in
                guard let self, self.generation == gen, let img else { return }
                self.coverImageView.setArtworkImage(img, animated: true)
            }
        }
    }
}

// MARK: - Profile Bio Cell

private final class ProfileBioCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileBioCell"

    private struct BioLinkItem {
        let symbol: String
        let title: String
        let url: String
    }

    private static func linkItems(for profile: UserProfileSnapshot) -> [BioLinkItem] {
        var result: [BioLinkItem] = []
        if let web = profile.webpage?.trimmingCharacters(in: .whitespacesAndNewlines), !web.isEmpty {
            let display = web
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .replacingOccurrences(of: "www.", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "globe", title: display.isEmpty ? web : display, url: web))
        }
        if let tw = profile.twitterUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !tw.isEmpty {
            let display = tw
                .replacingOccurrences(of: "https://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://x.com/", with: "@")
                .replacingOccurrences(of: "http://twitter.com/", with: "@")
                .replacingOccurrences(of: "https://", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            result.append(BioLinkItem(symbol: "at", title: display.isEmpty ? tw : display, url: tw))
        }
        return result
    }

    static func metaText(for profile: UserProfileSnapshot) -> String {
        let lang = PixAPRuntime.shared.settings.language
        let accountLine: String = profile.account.isEmpty
            ? "ID \(profile.id)"
            : String(
                format: PixAPL10n.text("profile_meta_account_format", language: lang, fallback: "账号 @%@"),
                profile.account
            )
        var extra: [String] = [accountLine]
        if let region = profile.region, !region.isEmpty {
            extra.append(
                String(
                    format: PixAPL10n.text("profile_meta_region_format", language: lang, fallback: "地区：%@"),
                    region
                )
            )
        }
        return extra.joined(separator: "\n")
    }

    static func preferredHeight(
        profile: UserProfileSnapshot,
        bioText: String,
        width: CGFloat
    ) -> CGFloat {
        let lang = PixAPRuntime.shared.settings.language
        let emptyBio = PixAPL10n.text("profile_empty_bio", language: lang, fallback: "暂无个人简介")
        let text = bioText.isEmpty ? emptyBio : bioText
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
        let linksCount = linkItems(for: profile).count
        let linksExtra: CGFloat = linksCount > 0 ? (CGFloat(linksCount) * 38 + CGFloat(max(0, linksCount - 1)) * 8 + 14) : 0
        // Top/bottom card insets (12) + inner padding (32) + spacing (14) + safety margin (14)
        return max(140, ceil(bioRect.height) + ceil(metaRect.height) + linksExtra + 72)
    }

    private let card = UIView()
    private let bioLabel = UILabel()
    private let translateToggleButton = TranslationRevealAnimator.makeToggleButton(
        accessibilityLabel: PixAPL10n.text("profile_toggle_bio_translation", language: PixAPRuntime.shared.settings.language, fallback: "切换简介原文与译文")
    )
    private let metaLabel = UILabel()
    private let linksStack = UIStackView()
    private var onToggleTranslation: (() -> Void)?
    private var onOpenURL: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .pixapCardBackground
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

        linksStack.axis = .vertical
        linksStack.alignment = .leading
        linksStack.spacing = 8
        linksStack.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(bioLabel)
        card.addSubview(translateToggleButton)
        card.addSubview(metaLabel)
        card.addSubview(linksStack)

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

            linksStack.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 12),
            linksStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            linksStack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -16),
            linksStack.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -16),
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
        onOpenURL = nil
    }

    func configure(
        profile: UserProfileSnapshot,
        translatedBio: String?,
        showingOriginal: Bool,
        onToggleTranslation: @escaping () -> Void,
        onOpenURL: @escaping (String) -> Void
    ) {
        self.onToggleTranslation = onToggleTranslation
        self.onOpenURL = onOpenURL
        let lang = PixAPRuntime.shared.settings.language
        let emptyBio = PixAPL10n.text("profile_empty_bio", language: lang, fallback: "暂无个人简介")
        let rawBio = profile.comment.isEmpty ? emptyBio : profile.comment
        updateTranslation(translated: translatedBio, original: rawBio, showingOriginal: showingOriginal, animated: false)
        metaLabel.text = Self.metaText(for: profile)

        for view in linksStack.arrangedSubviews {
            linksStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        let items = Self.linkItems(for: profile)
        linksStack.isHidden = items.isEmpty
        for item in items {
            let btn = UIButton(type: .system)
            var cfg = UIButton.Configuration.glass()
            cfg.cornerStyle = .capsule
            cfg.image = UIImage(
                systemName: item.symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            )
            cfg.title = item.title
            cfg.titleLineBreakMode = .byTruncatingTail
            cfg.imagePadding = 6
            cfg.baseForegroundColor = .tintColor
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: 13.5, weight: .medium)
                return out
            }
            btn.configuration = cfg
            btn.applyLiquidGlassButtonStyle()
            btn.heightAnchor.constraint(equalToConstant: 36).isActive = true
            let targetURL = item.url
            btn.addAction(UIAction { [weak self] _ in
                self?.onOpenURL?(targetURL)
            }, for: .touchUpInside)
            linksStack.addArrangedSubview(btn)
        }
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

// MARK: - Native User Following List ViewController

final class UserFollowingListViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout,
    UIGestureRecognizerDelegate,
    ArtworkZoomSourceProviding
{
    private let userId: Int
    private let userName: String
    private let isMe: Bool

    private var restrictIndex = 0 // 0: public, 1: private
    private var users: [UserPreviewItem] = []
    private var nextUrl: String?
    private var isLoading = false
    private var fetchGeneration = 0
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var activeArtistZoomID: Int?
    private weak var activePager: ArtworkPagerViewController?

    private let topBar = UIView()
    private let backButton = UIButton(type: .system)
    private let titleGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let titleLabel = UILabel()
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let restrictControl = LiquidGlassSegmentedControl()

    private let flowLayout = UICollectionViewFlowLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: flowLayout)
    private let refreshControl = UIRefreshControl()
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let errorStateView = NativeErrorStateView()

    private var isPad: Bool {
        UIDevice.current.isPadOrMac && view.bounds.width >= 600
    }

    init(userId: Int, userName: String, isMe: Bool) {
        self.userId = userId
        self.userName = userName
        self.isMe = isMe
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
        applyLayoutMetrics()
        fetch(reset: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let nav = navigationController, nav.viewControllers.count > 1,
           let pop = nav.interactivePopGestureRecognizer {
            pop.isEnabled = true
            pop.delegate = self
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if navigationController?.interactivePopGestureRecognizer?.delegate === self {
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        (navigationController?.viewControllers.count ?? 1) > 1
    }

    private func buildCollectionView() {
        flowLayout.scrollDirection = .vertical
        flowLayout.minimumLineSpacing = 12
        flowLayout.minimumInteritemSpacing = 12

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
        topBar.backgroundColor = .clear
        topBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topBar)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.applyLiquidGlassButtonStyle()
        backButton.accessibilityLabel = PixAPL10n.text("back", language: lang, fallback: "返回")
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        topBar.addSubview(backButton)

        titleGlass.cornerConfiguration = .capsule()
        titleGlass.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = String(
            format: PixAPL10n.text("profile_following_list_title_format", language: lang, fallback: "%@ 的关注"),
            userName
        )
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleGlass.contentView.addSubview(titleLabel)
        topBar.addSubview(titleGlass)

        let safe = view.safeAreaLayoutGuide
        let titleCenterX = titleGlass.centerXAnchor.constraint(equalTo: topBar.centerXAnchor)
        titleCenterX.priority = .defaultLow

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),
            topBar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            topBar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            topBar.heightAnchor.constraint(equalToConstant: 44),

            backButton.leadingAnchor.constraint(equalTo: topBar.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 44),
            backButton.heightAnchor.constraint(equalToConstant: 44),

            titleCenterX,
            titleGlass.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            titleGlass.leadingAnchor.constraint(greaterThanOrEqualTo: backButton.trailingAnchor, constant: 10),
            titleGlass.trailingAnchor.constraint(lessThanOrEqualTo: topBar.trailingAnchor, constant: -10),
            titleGlass.heightAnchor.constraint(equalToConstant: 38),

            titleLabel.leadingAnchor.constraint(equalTo: titleGlass.contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: titleGlass.contentView.trailingAnchor, constant: -16),
            titleLabel.centerYAnchor.constraint(equalTo: titleGlass.contentView.centerYAnchor),
        ])

        if isMe {
            restrictControl.configure(
                titles: [
                    PixAPL10n.text("public", language: lang, fallback: "公开"),
                    PixAPL10n.text("private", language: lang, fallback: "私密"),
                ],
                selectedIndex: 0
            )
            restrictControl.preferredControlHeight = 36
            restrictControl.apportionsSegmentWidthsByContent = true
            restrictControl.translatesAutoresizingMaskIntoConstraints = false
            restrictControl.addTarget(self, action: #selector(handleRestrictChanged), for: .valueChanged)
            view.addSubview(restrictControl)

            NSLayoutConstraint.activate([
                restrictControl.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 8),
                restrictControl.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                restrictControl.heightAnchor.constraint(equalToConstant: 36),
            ])
        }
    }

    private func applyLayoutMetrics() {
        let side: CGFloat = isPad ? 16 : 12
        flowLayout.sectionInset = UIEdgeInsets(top: 10, left: side, bottom: 24, right: side)
        let topInset: CGFloat = isMe ? 102 : 58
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
        let restrict = (isMe && restrictIndex == 1) ? "private" : "public"
        let cursor = reset ? nil : nextUrl
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snap = await NativeCoreService.shared.fetchUserFollowingPage(
                userId: uid,
                restrict: restrict,
                nextUrl: cursor
            )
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
            self.emptyLabel.text = PixAPL10n.text("quick_view_empty_following", language: lang, fallback: "暂无关注的画师")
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
            self?.openArtistProfile(artist)
        }
        cell.onToggleFollow = { [weak self] in
            self?.toggleFollowArtist(at: indexPath.item, forcePrivate: false)
        }
        cell.onTogglePrivateFollow = { [weak self] _ in
            self?.toggleFollowArtist(at: indexPath.item, forcePrivate: true)
        }
        cell.onTapArtwork = { [weak self] artIndex, _ in
            self?.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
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

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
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
        let side: CGFloat = isPad ? 16 : 12
        let spacing: CGFloat = 12
        let rawWidth = max(200, collectionView.bounds.width - side * 2)
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        let height = NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth)
        return CGSize(width: cardWidth, height: height)
    }

    // MARK: - Actions & Zoom

    private func openArtistProfile(_ artist: UserPreviewItem) {
        let vc = UserProfileViewController(
            userId: artist.id,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl,
            initialFollowed: artist.isFollowed
        )
        if let nav = navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .overFullScreen
            nav.modalPresentationCapturesStatusBarAppearance = true
            present(nav, animated: true)
        }
    }

    private func toggleFollowArtist(at index: Int, forcePrivate: Bool) {
        guard users.indices.contains(index) else { return }
        PixAPHaptics.selection()
        let next = forcePrivate ? true : !users[index].isFollowed
        let uid = users[index].id
        users[index].isFollowed = next
        collectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task {
            await NativeCoreService.shared.followAuthor(userId: uid, follow: next, isPrivate: forcePrivate)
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
        let options = UIViewController.Transition.ZoomOptions()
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

private extension UserProfileSnapshot {
    func withFollowed(_ followed: Bool) -> UserProfileSnapshot {
        UserProfileSnapshot(
            id: id,
            name: name,
            account: account,
            avatarPath: avatarPath,
            avatarUrl: avatarUrl,
            bannerPath: bannerPath,
            bannerUrl: bannerUrl,
            isFollowed: followed,
            isMe: isMe,
            comment: comment,
            webpage: webpage,
            twitterUrl: twitterUrl,
            region: region,
            totalFollowUsers: totalFollowUsers,
            totalIllusts: totalIllusts,
            totalManga: totalManga,
            totalNovels: totalNovels,
            config: config,
            works: works,
            worksNextUrl: worksNextUrl,
            bookmarks: bookmarks,
            bookmarksNextUrl: bookmarksNextUrl
        )
    }
}
