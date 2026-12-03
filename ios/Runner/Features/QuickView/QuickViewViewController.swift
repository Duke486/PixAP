import Flutter
import UIKit

// MARK: - Watchlist Series Model & Cell

struct NativeWatchlistSeriesItem: Decodable, Hashable {
    let id: Int
    let title: String
    let latestContentId: Int?
    let count: Int?
    let updatedAt: String?
    let userId: Int?
    let authorName: String?
    let coverPath: String?
    let coverUrl: String?
    let avatarPath: String?
    let avatarUrl: String?
}

private final class WatchlistSeriesCell: UICollectionViewCell {
    static let reuseIdentifier = "WatchlistSeriesCell"

    private let card = UIView()
    private let coverView = UIImageView()
    private let countPill = UILabel()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let updatedLabel = UILabel()
    private let viewLatestButton = UIButton(type: .system)
    private var coverToken: UUID?
    private var translationHandle: TranslationHandle?
    private var generation = 0

    var onViewLatest: (() -> Void)?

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
        generation += 1
        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        translationHandle?.cancel()
        translationHandle = nil
        coverView.image = nil
        onViewLatest = nil
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = 18
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 12
        coverView.layer.cornerCurve = .continuous
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(coverView)

        countPill.font = .systemFont(ofSize: 11, weight: .semibold)
        countPill.textColor = .white
        countPill.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        countPill.textAlignment = .center
        countPill.layer.cornerRadius = 9
        countPill.clipsToBounds = true
        countPill.translatesAutoresizingMaskIntoConstraints = false
        coverView.addSubview(countPill)

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        authorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.translatesAutoresizingMaskIntoConstraints = false

        updatedLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        updatedLabel.textColor = .tertiaryLabel
        updatedLabel.numberOfLines = 1
        updatedLabel.translatesAutoresizingMaskIntoConstraints = false

        var latestCfg = UIButton.Configuration.filled()
        latestCfg.cornerStyle = .capsule
        latestCfg.title = "查看最新"
        latestCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        latestCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: .semibold)
            return out
        }
        viewLatestButton.configuration = latestCfg
        viewLatestButton.translatesAutoresizingMaskIntoConstraints = false
        viewLatestButton.addTarget(self, action: #selector(handleViewLatest), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, authorLabel, updatedLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        card.addSubview(viewLatestButton)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            coverView.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            coverView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            coverView.widthAnchor.constraint(equalToConstant: 96),

            countPill.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 5),
            countPill.trailingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: -5),
            countPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),
            countPill.heightAnchor.constraint(equalToConstant: 18),

            stack.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 12),
            stack.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            viewLatestButton.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            viewLatestButton.bottomAnchor.constraint(equalTo: coverView.bottomAnchor),
        ])
    }

    func configure(with item: NativeWatchlistSeriesItem) {
        generation += 1
        let gen = generation
        titleLabel.text = item.title
        authorLabel.text = item.authorName ?? ""
        authorLabel.isHidden = (item.authorName ?? "").isEmpty
        if let updated = item.updatedAt, !updated.isEmpty {
            updatedLabel.text = String(updated.prefix(10))
            updatedLabel.isHidden = false
        } else {
            updatedLabel.isHidden = true
        }
        if let count = item.count, count > 0 {
            countPill.text = " \(count) "
            countPill.isHidden = false
        } else {
            countPill.isHidden = true
        }
        viewLatestButton.isHidden = (item.latestContentId ?? 0) <= 0

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.coverPath,
            url: item.coverUrl
        ) { [weak self] image in
            guard let self, self.generation == gen else { return }
            self.coverView.image = image
        }

        translationHandle?.cancel()
        if !item.title.isEmpty && TranslationService.shared.canTranslate {
            let orig = item.title
            translationHandle = TranslationService.shared.translate(
                text: orig,
                priority: .normal,
                context: .none,
                debounceMs: 200
            ) { [weak self] result in
                guard let self, self.generation == gen else { return }
                if case .translated(let translated, let fromCache) = result, translated != orig {
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.titleLabel,
                        newText: translated,
                        animated: !fromCache
                    )
                }
            }
        }
    }

    @objc private func handleViewLatest() {
        onViewLatest?()
    }
}

// MARK: - QuickViewViewController

/// Pure Swift native QuickView / Library tab (`收藏 / 动态 / 追更 / 关注`) replacing
/// Flutter `NewPage` + `BookmarkPage` + `NewIllustPage` + `WatchlistPage` + `FollowList`
/// and retiring the hybrid `QuickViewTopBar` overlay.
final class QuickViewViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private enum SubTab: Int, CaseIterable {
        case bookmark = 0
        case activity = 1
        case watchlist = 2
        case following = 3

        var wireKey: String {
            switch self {
            case .bookmark: return "bookmark"
            case .activity: return "activity"
            case .watchlist: return "watchlist"
            case .following: return "following"
            }
        }

        var title: String {
            switch self {
            case .bookmark: return "收藏"
            case .activity: return "动态"
            case .watchlist: return "追更"
            case .following: return "关注"
            }
        }

        var filterTitles: [String] {
            switch self {
            case .bookmark, .following: return ["公开", "私密"]
            case .activity: return ["全部", "公开", "私密"]
            case .watchlist: return []
            }
        }

        func restrictKey(for filterIndex: Int) -> String {
            switch self {
            case .activity:
                let list = ["all", "public", "private"]
                return list[min(max(0, filterIndex), list.count - 1)]
            default:
                return filterIndex == 1 ? "private" : "public"
            }
        }
    }

    private struct QuickViewResponse: Decodable {
        let loggedIn: Bool
        let artworks: [ArtworkCardItem]?
        let users: [NativeArtistPreviewItem]?
        let series: [NativeWatchlistSeriesItem]?
        let nextUrl: String?
        let config: FeedDisplayConfig?
        let error: String?
    }

    private struct BookmarkTagItem: Decodable {
        let name: String
        let count: Int
    }

    private struct BookmarkTagsResponse: Decodable {
        let tags: [BookmarkTagItem]
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel

    var onRequestLogin: (() -> Void)?

    /// Extra leading inset reserved for the floating iPad Liquid Glass navigation rail.
    var railInset: CGFloat = 0 {
        didSet {
            guard railInset != oldValue else { return }
            additionalSafeAreaInsets.left = railInset
            applyLayoutMetrics()
        }
    }

    // Tab & Filter state
    private var currentTab: SubTab = .bookmark
    private var filterIndices: [SubTab: Int] = [.bookmark: 0, .activity: 0, .watchlist: 0, .following: 0]
    private var selectedBookmarkTag: String?
    private var bookmarkTags: [BookmarkTagItem] = []

    // Per-tab data caches
    private var loggedIn = true
    private var bookmarkItems: [ArtworkCardItem] = []
    private var bookmarkNextUrl: String?
    private var activityItems: [ArtworkCardItem] = []
    private var activityNextUrl: String?
    private var watchlistItems: [NativeWatchlistSeriesItem] = []
    private var watchlistNextUrl: String?
    private var followingItems: [NativeArtistPreviewItem] = []
    private var followingNextUrl: String?
    private var loadedTabs: Set<SubTab> = []
    private var loadingTabs: Set<SubTab> = []
    private var requestTokens: [SubTab: Int] = [:]
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var pendingTranslationReload = false

    private weak var activePager: ArtworkPagerViewController?
    private var activeArtistZoomID: Int?

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let headerStack = UIStackView()
    private let primaryControl = LiquidGlassSegmentedControl(items: SubTab.allCases.map(\.title))
    private let filterRow = UIStackView()
    private let filterControl = LiquidGlassSegmentedControl()
    private let tagFilterButton = UIButton(type: .system)
    private var suppressControlEvents = false

    // Lists
    private let waterfallLayout = WaterfallLayout()
    private lazy var artworkCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let artworkRefresh = UIRefreshControl()

    private let listLayout = UICollectionViewFlowLayout()
    private lazy var listCollectionView = UICollectionView(frame: .zero, collectionViewLayout: listLayout)
    private let listRefresh = UIRefreshControl()

    // Status & Guest UI
    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()
    private let guestContainer = UIStackView()

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && view.bounds.width >= 600
    }

    private var activeArtworks: [ArtworkCardItem] {
        currentTab == .activity ? activityItems : bookmarkItems
    }

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(messenger:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.accessibilityIdentifier = "native-quick-view"

        buildCollectionViews()
        buildHeader()
        buildStatusViews()
        syncFilterControls()
        updateActiveListVisibility()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTranslationStateChanged),
            name: .pixapTranslationCacheDidClear,
            object: nil
        )
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        syncNsfwModeFromDefaults()
        if !loadedTabs.contains(currentTab) && !loadingTabs.contains(currentTab) {
            fetch(tab: currentTab, reset: true)
            if currentTab == .bookmark {
                fetchBookmarkTags()
            }
        }
        if pendingTranslationReload {
            pendingTranslationReload = false
            artworkCollectionView.reloadData()
            listCollectionView.reloadData()
        }
    }

    private func syncNsfwModeFromDefaults() {
        guard let saved = UserDefaults.standard.string(forKey: "flutter.nsfw_display_mode"),
              ["show", "mask", "replace"].contains(saved),
              saved != config.effectiveNsfwMode else { return }
        config = FeedDisplayConfig(
            columns: config.columns,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: saved
        )
        artworkCollectionView.reloadData()
        listCollectionView.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeaderAxis()
        applyLayoutMetrics()
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            artworkCollectionView.reloadData()
            listCollectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    // MARK: - Public Shell Triggers

    func scrollToTop() {
        guard isViewLoaded else { return }
        let target: UIScrollView = (currentTab == .bookmark || currentTab == .activity)
            ? artworkCollectionView
            : listCollectionView
        let top = CGPoint(x: 0, y: -target.adjustedContentInset.top)
        target.setContentOffset(top, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func refreshForAccountChange() {
        loadedTabs.removeAll()
        bookmarkItems = []
        activityItems = []
        watchlistItems = []
        followingItems = []
        selectedBookmarkTag = nil
        bookmarkTags = []
        guard isViewLoaded else { return }
        syncFilterControls()
        fetch(tab: currentTab, reset: true, force: true)
        if currentTab == .bookmark {
            fetchBookmarkTags()
        }
    }

    // MARK: - Build UI

    private func buildCollectionViews() {
        waterfallLayout.delegate = self
        artworkCollectionView.backgroundColor = .clear
        artworkCollectionView.alwaysBounceVertical = true
        artworkCollectionView.dataSource = self
        artworkCollectionView.delegate = self
        artworkCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        artworkCollectionView.translatesAutoresizingMaskIntoConstraints = false
        artworkRefresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        artworkCollectionView.refreshControl = artworkRefresh
        view.addSubview(artworkCollectionView)

        listLayout.scrollDirection = .vertical
        listLayout.minimumLineSpacing = 12
        listLayout.minimumInteritemSpacing = 12
        listCollectionView.backgroundColor = .clear
        listCollectionView.alwaysBounceVertical = true
        listCollectionView.dataSource = self
        listCollectionView.delegate = self
        listCollectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        listCollectionView.register(
            WatchlistSeriesCell.self,
            forCellWithReuseIdentifier: WatchlistSeriesCell.reuseIdentifier
        )
        listCollectionView.translatesAutoresizingMaskIntoConstraints = false
        listRefresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        listCollectionView.refreshControl = listRefresh
        listCollectionView.isHidden = true
        view.addSubview(listCollectionView)

        NSLayoutConstraint.activate([
            artworkCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artworkCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artworkCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artworkCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            listCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            listCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            listCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildHeader() {
        primaryControl.preferredControlHeight = 40
        primaryControl.selectedSegmentIndex = 0
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(handlePrimaryChanged), for: .valueChanged)

        filterControl.preferredControlHeight = 36
        filterControl.apportionsSegmentWidthsByContent = true
        filterControl.translatesAutoresizingMaskIntoConstraints = false
        filterControl.addTarget(self, action: #selector(handleFilterChanged), for: .valueChanged)

        tagFilterButton.showsMenuAsPrimaryAction = true
        tagFilterButton.translatesAutoresizingMaskIntoConstraints = false

        filterRow.axis = .horizontal
        filterRow.alignment = .center
        filterRow.spacing = 8
        filterRow.translatesAutoresizingMaskIntoConstraints = false
        filterRow.addArrangedSubview(filterControl)
        filterRow.addArrangedSubview(tagFilterButton)

        headerStack.alignment = .center
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.addArrangedSubview(primaryControl)
        headerStack.addArrangedSubview(filterRow)
        view.addSubview(headerStack)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            primaryControl.heightAnchor.constraint(equalToConstant: 40),
            filterControl.heightAnchor.constraint(equalToConstant: 36),
            tagFilterButton.heightAnchor.constraint(equalToConstant: 36),

            headerStack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            headerStack.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            headerStack.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 12),
            headerStack.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -12),
        ])
        updateHeaderAxis()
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

        let guestIcon = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.exclamationmark"))
        guestIcon.tintColor = .secondaryLabel
        guestIcon.contentMode = .scaleAspectFit
        guestIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 44, weight: .light)

        let guestTitle = UILabel()
        guestTitle.text = "登录后查看收藏与动态"
        guestTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        guestTitle.textColor = .label
        guestTitle.textAlignment = .center

        let guestSub = UILabel()
        guestSub.text = "同步你的 Pixiv 收藏、关注画师新作与追更系列"
        guestSub.font = .systemFont(ofSize: 14)
        guestSub.textColor = .secondaryLabel
        guestSub.textAlignment = .center
        guestSub.numberOfLines = 0

        let loginBtn = UIButton(type: .system)
        var loginCfg = UIButton.Configuration.prominentGlass()
        loginCfg.cornerStyle = .capsule
        loginCfg.title = "登录 Pixiv"
        loginCfg.image = UIImage(systemName: "person.fill")
        loginCfg.imagePadding = 8
        loginCfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)
        loginBtn.configuration = loginCfg
        loginBtn.addTarget(self, action: #selector(handleLoginTap), for: .touchUpInside)

        guestContainer.axis = .vertical
        guestContainer.alignment = .center
        guestContainer.spacing = 12
        guestContainer.isHidden = true
        guestContainer.translatesAutoresizingMaskIntoConstraints = false
        guestContainer.addArrangedSubview(guestIcon)
        guestContainer.addArrangedSubview(guestTitle)
        guestContainer.addArrangedSubview(guestSub)
        guestContainer.setCustomSpacing(20, after: guestSub)
        guestContainer.addArrangedSubview(loginBtn)
        view.addSubview(guestContainer)

        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            guestContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            guestContainer.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            guestContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            guestContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func updateHeaderAxis() {
        let compact = !isPad
        let axis: NSLayoutConstraint.Axis = compact ? .vertical : .horizontal
        if headerStack.axis != axis {
            headerStack.axis = axis
            headerStack.spacing = compact ? 6 : 10
        }
    }

    private func applyLayoutMetrics() {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        waterfallLayout.columnSpacing = pad ? 14 : 10
        waterfallLayout.rowSpacing = pad ? 14 : 10
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 10, left: side + railInset, bottom: 20, right: side)
        waterfallLayout.invalidateLayout()

        listLayout.sectionInset = UIEdgeInsets(top: 10, left: side + railInset, bottom: 20, right: side)

        let hasSecondRow = !pad && !currentTab.filterTitles.isEmpty
        let topInset: CGFloat = hasSecondRow ? 94 : 52
        if abs(artworkCollectionView.contentInset.top - topInset) > 0.5 {
            artworkCollectionView.contentInset.top = topInset
            artworkCollectionView.verticalScrollIndicatorInsets.top = topInset
        }
        if abs(listCollectionView.contentInset.top - topInset) > 0.5 {
            listCollectionView.contentInset.top = topInset
            listCollectionView.verticalScrollIndicatorInsets.top = topInset
        }
    }

    private func syncFilterControls() {
        suppressControlEvents = true
        defer { suppressControlEvents = false }

        let titles = currentTab.filterTitles
        if titles.isEmpty {
            filterRow.isHidden = true
        } else {
            filterRow.isHidden = false
            let existing = (0..<filterControl.numberOfSegments).compactMap { filterControl.titleForSegment(at: $0) }
            if existing != titles {
                filterControl.removeAllSegments()
                for (i, t) in titles.enumerated() {
                    filterControl.insertSegment(withTitle: t, at: i, animated: false)
                }
            }
            let idx = min(max(0, filterIndices[currentTab] ?? 0), titles.count - 1)
            filterControl.selectedSegmentIndex = idx
        }

        tagFilterButton.isHidden = currentTab != .bookmark
        if currentTab == .bookmark {
            updateTagFilterButton()
        }
        applyLayoutMetrics()
    }

    private func updateTagFilterButton() {
        let active = selectedBookmarkTag != nil
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "tag",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        cfg.title = selectedBookmarkTag ?? "标签"
        cfg.imagePadding = 5
        cfg.baseForegroundColor = active ? .white : .label
        if active { cfg.baseBackgroundColor = view.tintColor }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 11)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        tagFilterButton.configuration = cfg

        var actions: [UIAction] = [
            UIAction(title: "全部标签", state: selectedBookmarkTag == nil ? .on : .off) { [weak self] _ in
                guard let self, self.selectedBookmarkTag != nil else { return }
                self.selectedBookmarkTag = nil
                self.updateTagFilterButton()
                self.fetch(tab: .bookmark, reset: true)
            },
        ]
        for tag in bookmarkTags.prefix(40) {
            actions.append(
                UIAction(
                    title: "#\(tag.name) (\(tag.count))",
                    state: selectedBookmarkTag == tag.name ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    self.selectedBookmarkTag = tag.name
                    self.updateTagFilterButton()
                    self.fetch(tab: .bookmark, reset: true)
                }
            )
        }
        tagFilterButton.menu = UIMenu(title: "按收藏标签筛选", children: actions)
    }

    private func updateActiveListVisibility() {
        headerStack.isHidden = !loggedIn
        guestContainer.isHidden = loggedIn
        if !loggedIn {
            artworkCollectionView.isHidden = true
            listCollectionView.isHidden = true
            emptyLabel.isHidden = true
            loadingIndicator.stopAnimating()
            return
        }
        let isArtworkTab = (currentTab == .bookmark || currentTab == .activity)
        artworkCollectionView.isHidden = !isArtworkTab
        listCollectionView.isHidden = isArtworkTab
        if isArtworkTab {
            artworkCollectionView.reloadData()
            waterfallLayout.invalidateLayout()
        } else {
            listCollectionView.reloadData()
        }
        updateEmptyState()
    }

    private func updateEmptyState() {
        guard loggedIn else {
            emptyLabel.isHidden = true
            return
        }
        let isLoading = loadingTabs.contains(currentTab)
        let isEmpty: Bool
        let message: String
        switch currentTab {
        case .bookmark:
            isEmpty = bookmarkItems.isEmpty
            message = selectedBookmarkTag == nil ? "暂无收藏作品" : "标签 #\(selectedBookmarkTag!) 下暂无收藏"
        case .activity:
            isEmpty = activityItems.isEmpty
            message = "关注的画师还没有新动态"
        case .watchlist:
            isEmpty = watchlistItems.isEmpty
            message = "还没有追更中的漫画系列"
        case .following:
            isEmpty = followingItems.isEmpty
            message = "暂无关注的画师"
        }
        emptyLabel.text = message
        emptyLabel.isHidden = isLoading || !isEmpty
    }

    // MARK: - Actions

    @objc private func handlePrimaryChanged() {
        guard !suppressControlEvents else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        guard let next = SubTab(rawValue: primaryControl.selectedSegmentIndex) else { return }
        if next == currentTab {
            scrollToTop()
            return
        }
        currentTab = next
        syncFilterControls()
        updateActiveListVisibility()
        if !loadedTabs.contains(next) && !loadingTabs.contains(next) {
            fetch(tab: next, reset: true)
            if next == .bookmark { fetchBookmarkTags() }
        }
    }

    @objc private func handleFilterChanged() {
        guard !suppressControlEvents else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        filterIndices[currentTab] = filterControl.selectedSegmentIndex
        if currentTab == .bookmark {
            selectedBookmarkTag = nil
            updateTagFilterButton()
            fetchBookmarkTags()
        }
        fetch(tab: currentTab, reset: true, force: true)
    }

    @objc private func handleRefresh() {
        fetch(tab: currentTab, reset: true, force: true)
        if currentTab == .bookmark {
            fetchBookmarkTags()
        }
    }

    @objc private func handleLoginTap() {
        onRequestLogin?()
    }

    // MARK: - Networking

    private func fetchBookmarkTags() {
        let restrict = SubTab.bookmark.restrictKey(for: filterIndices[.bookmark] ?? 0)
        channel.invokeMethod("fetchQuickViewBookmarkTags", arguments: ["restrict": restrict]) { [weak self] raw in
            guard let self,
                  let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(BookmarkTagsResponse.self, from: data) else {
                return
            }
            self.bookmarkTags = decoded.tags
            if self.currentTab == .bookmark {
                self.updateTagFilterButton()
            }
        }
    }

    private func fetch(tab: SubTab, reset: Bool, force: Bool = false) {
        let nextCursor: String? = {
            switch tab {
            case .bookmark: return bookmarkNextUrl
            case .activity: return activityNextUrl
            case .watchlist: return watchlistNextUrl
            case .following: return followingNextUrl
            }
        }()
        if !reset && (loadingTabs.contains(tab) || nextCursor == nil) { return }

        loadingTabs.insert(tab)
        let token = (requestTokens[tab] ?? 0) + 1
        requestTokens[tab] = token

        if reset && tab == currentTab && isCurrentTabEmpty() {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
        }

        var args: [String: Any] = [
            "tab": tab.wireKey,
            "restrict": tab.restrictKey(for: filterIndices[tab] ?? 0),
            "force": force,
        ]
        if tab == .bookmark, let tag = selectedBookmarkTag {
            args["tag"] = tag
        }
        if !reset, let nextCursor {
            args["nextUrl"] = nextCursor
        }

        channel.invokeMethod("fetchQuickView", arguments: args) { [weak self] raw in
            guard let self, self.requestTokens[tab] == token else { return }
            self.loadingTabs.remove(tab)
            self.loadedTabs.insert(tab)
            if self.currentTab == tab {
                self.loadingIndicator.stopAnimating()
                self.artworkRefresh.endRefreshing()
                self.listRefresh.endRefreshing()
            }

            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(QuickViewResponse.self, from: data) else {
                self.updateEmptyState()
                return
            }

            self.loggedIn = decoded.loggedIn
            if let cfg = decoded.config {
                let liveNsfw = UserDefaults.standard.string(forKey: "flutter.nsfw_display_mode")
                let resolvedNsfw = (liveNsfw != nil && ["show", "mask", "replace"].contains(liveNsfw!))
                    ? liveNsfw
                    : cfg.nsfwMode
                self.config = FeedDisplayConfig(
                    columns: cfg.columns,
                    pureImageMode: cfg.pureImageMode,
                    showAIBadge: cfg.showAIBadge,
                    nsfwMode: resolvedNsfw
                )
            }
            guard decoded.loggedIn else {
                self.updateActiveListVisibility()
                return
            }

            switch tab {
            case .bookmark:
                self.bookmarkNextUrl = decoded.nextUrl
                let incoming = decoded.artworks ?? []
                if reset {
                    self.bookmarkItems = incoming
                } else {
                    let seen = Set(self.bookmarkItems.map(\.id))
                    self.bookmarkItems.append(contentsOf: incoming.filter { !seen.contains($0.id) })
                }
            case .activity:
                self.activityNextUrl = decoded.nextUrl
                let incoming = decoded.artworks ?? []
                if reset {
                    self.activityItems = incoming
                } else {
                    let seen = Set(self.activityItems.map(\.id))
                    self.activityItems.append(contentsOf: incoming.filter { !seen.contains($0.id) })
                }
            case .watchlist:
                self.watchlistNextUrl = decoded.nextUrl
                let incoming = decoded.series ?? []
                if reset {
                    self.watchlistItems = incoming
                } else {
                    let seen = Set(self.watchlistItems.map(\.id))
                    self.watchlistItems.append(contentsOf: incoming.filter { !seen.contains($0.id) })
                }
            case .following:
                self.followingNextUrl = decoded.nextUrl
                let incoming = decoded.users ?? []
                if reset {
                    self.followingItems = incoming
                } else {
                    let seen = Set(self.followingItems.map(\.id))
                    self.followingItems.append(contentsOf: incoming.filter { !seen.contains($0.id) })
                }
            }

            if self.currentTab == tab {
                self.updateActiveListVisibility()
                if tab == .bookmark || tab == .activity {
                    self.activePager?.updateItems(self.activeArtworks)
                }
            }
        }
    }

    private func isCurrentTabEmpty() -> Bool {
        switch currentTab {
        case .bookmark: return bookmarkItems.isEmpty
        case .activity: return activityItems.isEmpty
        case .watchlist: return watchlistItems.isEmpty
        case .following: return followingItems.isEmpty
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === artworkCollectionView {
            return activeArtworks.count
        }
        return currentTab == .watchlist ? watchlistItems.count : followingItems.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === artworkCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            )
            let items = activeArtworks
            guard let artworkCell = cell as? ArtworkGridCell, items.indices.contains(indexPath.item) else {
                return cell
            }
            let item = items[indexPath.item]
            artworkCell.configure(with: item, config: config) { [weak self] in
                self?.toggleBookmark(at: indexPath.item)
            }
            return artworkCell
        }

        if currentTab == .watchlist {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: WatchlistSeriesCell.reuseIdentifier,
                for: indexPath
            )
            if let seriesCell = cell as? WatchlistSeriesCell, watchlistItems.indices.contains(indexPath.item) {
                let series = watchlistItems[indexPath.item]
                seriesCell.configure(with: series)
                seriesCell.onViewLatest = { [weak self] in
                    guard let self, let latestId = series.latestContentId, latestId > 0 else { return }
                    self.openLatestArtwork(id: latestId, fallbackSeries: series)
                }
            }
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
            for: indexPath
        )
        guard let artistCell = cell as? NativeArtistPreviewCell, followingItems.indices.contains(indexPath.item) else {
            return cell
        }
        let artist = followingItems[indexPath.item]
        artistCell.configure(with: artist, nsfwMode: config.effectiveNsfwMode)
        artistCell.onTapArtist = { [weak self] in
            self?.openArtistProfile(artist)
        }
        artistCell.onToggleFollow = { [weak self] in
            self?.toggleFollowArtist(at: indexPath.item, forcePrivate: false)
        }
        artistCell.onTogglePrivateFollow = { [weak self] _ in
            self?.toggleFollowArtist(at: indexPath.item, forcePrivate: true)
        }
        artistCell.onTapArtwork = { [weak self] artIndex, _ in
            self?.openArtistPreviewPager(artist: artist, initialIndex: artIndex)
        }
        return artistCell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        if collectionView === artworkCollectionView {
            let items = activeArtworks
            guard items.indices.contains(indexPath.item) else { return }
            activeArtistZoomID = nil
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
        } else if currentTab == .watchlist, watchlistItems.indices.contains(indexPath.item) {
            let series = watchlistItems[indexPath.item]
            let detail = NativeSeriesDetailViewController(
                seriesId: series.id,
                initialTitle: series.title,
                messenger: messenger
            )
            let nav = UINavigationController(rootViewController: detail)
            nav.modalPresentationStyle = .fullScreen
            present(nav, animated: true)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard collectionView === artworkCollectionView else { return nil }
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return nil }
        let item = items[indexPath.item]
        return ArtworkGridCell.contextMenuConfiguration(
            for: item,
            onSave: { [weak self] in
                self?.channel.invokeMethod("save", arguments: ["id": item.id, "pageIndex": 0])
            },
            onBookmark: { [weak self] isPrivate in
                self?.channel.invokeMethod("bookmark", arguments: ["id": item.id, "private": isPrivate])
            },
            onMuteWork: { [weak self] in
                self?.channel.invokeMethod("muteWork", arguments: item.id)
                self?.removeArtwork(id: item.id)
            },
            onMuteAuthor: { [weak self] in
                self?.channel.invokeMethod("muteAuthor", arguments: item.authorId)
                self?.activityItems.removeAll { $0.authorId == item.authorId }
                self?.bookmarkItems.removeAll { $0.authorId == item.authorId }
                self?.artworkCollectionView.reloadData()
            },
            onMuteTag: { [weak self] tag in
                self?.channel.invokeMethod("muteTag", arguments: tag)
            }
        )
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 650 else { return }
        fetch(tab: currentTab, reset: false)
    }

    // MARK: - WaterfallLayoutDelegate

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        let items = activeArtworks
        guard items.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: items[indexPath.item],
            width: width,
            pureImageMode: config.pureImageMode
        )
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }

    // MARK: - ArtworkZoomSourceProviding (一镜到底)

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        if let artistID = activeArtistZoomID,
           let idx = followingItems.firstIndex(where: { $0.id == artistID }),
           let cell = listCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell {
            return cell.transitionImageView(forArtworkID: id)
        }
        let items = activeArtworks
        guard let itemIndex = items.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = artworkCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        artworkCollectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        artworkCollectionView.layoutIfNeeded()
        return (artworkCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard activeArtistZoomID == nil else { return }
        if currentTab == .bookmark || currentTab == .activity {
            fetch(tab: currentTab, reset: false)
        }
    }

    // MARK: - Helpers

    private func toggleBookmark(at index: Int) {
        var items = activeArtworks
        guard items.indices.contains(index) else { return }
        let current = items[index]
        let updated = ArtworkCardItem(
            id: current.id,
            title: current.title,
            authorName: current.authorName,
            authorId: current.authorId,
            imagePath: current.imagePath,
            imageUrl: current.imageUrl,
            width: current.width,
            height: current.height,
            pageCount: current.pageCount,
            isBookmarked: !current.isBookmarked,
            isAI: current.isAI,
            isUgoira: current.isUgoira,
            isMuted: current.isMuted,
            isNsfw: current.isNsfw,
            tags: current.tags
        )
        if currentTab == .activity {
            activityItems[index] = updated
        } else {
            bookmarkItems[index] = updated
        }
        if let cell = artworkCollectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ArtworkGridCell {
            cell.configure(with: updated, config: config) { [weak self] in
                self?.toggleBookmark(at: index)
            }
        }
        channel.invokeMethod("bookmark", arguments: ["id": current.id, "private": false])
    }

    private func removeArtwork(id: Int) {
        if currentTab == .activity {
            activityItems.removeAll { $0.id == id }
        } else {
            bookmarkItems.removeAll { $0.id == id }
        }
        artworkCollectionView.reloadData()
    }

    private func openArtistProfile(_ artist: NativeArtistPreviewItem) {
        let profileVC = UserProfileViewController(
            userId: artist.id,
            messenger: messenger,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        present(nav, animated: true)
    }

    #if targetEnvironment(simulator)
    func selectDemoSubTab(_ index: Int) {
        guard let next = SubTab(rawValue: index) else { return }
        primaryControl.selectedSegmentIndex = index
        currentTab = next
        syncFilterControls()
        updateActiveListVisibility()
        fetch(tab: next, reset: true, force: true)
    }
    #endif

    private func openLatestArtwork(id: Int, fallbackSeries: NativeWatchlistSeriesItem) {
        let card = ArtworkCardItem(
            id: id,
            title: fallbackSeries.title,
            authorName: fallbackSeries.authorName ?? "",
            authorId: fallbackSeries.userId ?? 0,
            imagePath: fallbackSeries.coverPath,
            imageUrl: fallbackSeries.coverUrl,
            width: 800,
            height: 1000,
            pageCount: 1,
            isBookmarked: false,
            isAI: false,
            isUgoira: false,
            isMuted: false,
            isNsfw: false,
            tags: []
        )
        let pager = ArtworkPagerViewController(
            items: [card],
            initialIndex: 0,
            nsfwMode: config.effectiveNsfwMode,
            messenger: messenger,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        activePager = pager
        present(pager, animated: true)
    }

    private func toggleFollowArtist(at index: Int, forcePrivate: Bool = false) {
        guard followingItems.indices.contains(index) else { return }
        let next = forcePrivate ? true : !followingItems[index].isFollowed
        followingItems[index].isFollowed = next
        listCollectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        channel.invokeMethod("followAuthor", arguments: [
            "userId": followingItems[index].id,
            "follow": next,
            "private": forcePrivate,
        ])
    }

    private func openArtistPreviewPager(artist: NativeArtistPreviewItem, initialIndex: Int) {
        guard !artist.illusts.isEmpty else { return }
        activeArtistZoomID = artist.id
        let pager = ArtworkPagerViewController(
            items: artist.illusts,
            initialIndex: min(max(0, initialIndex), artist.illusts.count - 1),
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
}

extension QuickViewViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = 12
        let rawWidth = max(200, collectionView.bounds.width - side * 2 - railInset)
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        let height: CGFloat = currentTab == .watchlist
            ? 136
            : NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth)
        return CGSize(width: cardWidth, height: height)
    }
}

// MARK: - Native Series Detail ViewController (launched from Watchlist)

final class NativeSeriesDetailViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private struct SeriesResponse: Decodable {
        let title: String?
        let caption: String?
        let watchlistAdded: Bool?
        let authorId: Int?
        let authorName: String?
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig?
    }

    private let seriesId: Int
    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var artworks: [ArtworkCardItem] = []
    private var nextUrl: String?
    private var watchlistAdded = false
    private var isLoading = false
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private weak var activePager: ArtworkPagerViewController?

    private let waterfall = WaterfallLayout()
    private lazy var collectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfall)
    private let refresh = UIRefreshControl()

    init(seriesId: Int, initialTitle: String, messenger: FlutterBinaryMessenger) {
        self.seriesId = seriesId
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
        self.title = initialTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(seriesId:initialTitle:messenger:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(handleClose)
        )
        updateWatchlistButton()

        waterfall.delegate = self
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let side: CGFloat = pad ? 16 : 12
        waterfall.columnSpacing = pad ? 14 : 10
        waterfall.rowSpacing = pad ? 14 : 10
        waterfall.sectionInsets = UIEdgeInsets(top: 12, left: side, bottom: 20, right: side)

        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        refresh.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        collectionView.refreshControl = refresh
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        fetch(reset: true)
    }

    private func updateWatchlistButton() {
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: watchlistAdded ? "已追更" : "加入追更",
            style: watchlistAdded ? .plain : .prominent,
            target: self,
            action: #selector(handleToggleWatchlist)
        )
    }

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleRefresh() {
        fetch(reset: true)
    }

    @objc private func handleToggleWatchlist() {
        let next = !watchlistAdded
        watchlistAdded = next
        updateWatchlistButton()
        channel.invokeMethod("toggleWatchlist", arguments: ["seriesId": seriesId, "add": next])
    }

    private func fetch(reset: Bool) {
        if !reset && (isLoading || nextUrl == nil) { return }
        isLoading = true
        var args: [String: Any] = ["seriesId": seriesId]
        if !reset, let nextUrl { args["nextUrl"] = nextUrl }
        channel.invokeMethod("fetchSeriesIllusts", arguments: args) { [weak self] raw in
            guard let self else { return }
            self.isLoading = false
            self.refresh.endRefreshing()
            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(SeriesResponse.self, from: data) else {
                return
            }
            if let t = decoded.title, !t.isEmpty { self.title = t }
            if let added = decoded.watchlistAdded {
                self.watchlistAdded = added
                self.updateWatchlistButton()
            }
            if let cfg = decoded.config { self.config = cfg }
            self.nextUrl = decoded.nextUrl
            if reset {
                self.artworks = decoded.artworks
            } else {
                let seen = Set(self.artworks.map(\.id))
                self.artworks.append(contentsOf: decoded.artworks.filter { !seen.contains($0.id) })
            }
            self.collectionView.reloadData()
            self.activePager?.updateItems(self.artworks)
        }
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        artworks.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
            for: indexPath
        )
        if let artworkCell = cell as? ArtworkGridCell, artworks.indices.contains(indexPath.item) {
            let item = artworks[indexPath.item]
            artworkCell.configure(with: item, config: config) { [weak self] in
                self?.channel.invokeMethod("bookmark", arguments: ["id": item.id, "private": false])
            }
        }
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard artworks.indices.contains(indexPath.item) else { return }
        let pager = ArtworkPagerViewController(
            items: artworks,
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
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        if remaining < 600 { fetch(reset: false) }
    }

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(for: artworks[indexPath.item], width: width, pureImageMode: config.pureImageMode)
    }

    func waterfallLayout(_ layout: WaterfallLayout, columnCountForSection section: Int) -> Int {
        max(1, config.columns)
    }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let path = IndexPath(item: idx, section: 0)
        if let cell = collectionView.cellForItem(at: path) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        return (collectionView.cellForItem(at: path) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        fetch(reset: false)
    }
}
