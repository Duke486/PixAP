import Flutter
import SwiftUI
import UIKit

// MARK: - Shared Artist Preview Models & Cell (reused by Search Results & QuickView)

struct NativeArtistPreviewItem: Decodable, Hashable {
    let id: Int
    let name: String
    let account: String?
    let avatarPath: String?
    let avatarUrl: String?
    var isFollowed: Bool
    let illusts: [ArtworkCardItem]
}

final class NativeArtistPreviewCell: UICollectionViewCell {
    static let reuseIdentifier = "NativeArtistPreviewCell"

    /// Exact card height matching original Flutter `PainterCard` inside `IPadGalleryCard(radius: 22, inset: 3)`:
    /// top 3 seamless 1:1 square artwork previews + bottom 76pt author row (`60pt` circular avatar + `8pt` top/bottom padding).
    static func preferredHeight(forWidth cardWidth: CGFloat) -> CGFloat {
        let innerWidth = max(90, cardWidth - 6)
        let tileSide = floor(innerWidth / 3.0)
        return 3 + tileSide + 76 + 3
    }

    private let outerCard = UIView()
    private let innerClipView = UIView()
    private let thumbsStack = UIStackView()
    private let footerRow = UIView()
    private let avatarView = UIImageView()
    private let nameLabel = UILabel()
    private let followButton = UIButton(type: .system)
    private var thumbSlots: [UIView] = []
    private var thumbImageViews: [UIImageView] = []
    private var thumbButtons: [UIButton] = []
    private var thumbNsfwOverlays: [NsfwStarMaskView] = []

    private var avatarToken: UUID?
    private var thumbTokens: [UUID?] = [nil, nil, nil]
    private var generation = 0
    private var representedArtistID: Int = 0
    private var currentIllusts: [ArtworkCardItem] = []

    var onTapArtist: (() -> Void)?
    var onToggleFollow: (() -> Void)?
    var onTogglePrivateFollow: ((Bool) -> Void)?
    var onTapArtwork: ((Int, UIView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateCardBorderAndShadow()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        generation += 1
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        for i in 0..<thumbTokens.count {
            NativeArtworkImageLoader.shared.cancel(thumbTokens[i])
            thumbTokens[i] = nil
        }
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        for iv in thumbImageViews {
            iv.image = nil
            iv.isHidden = false
            iv.alpha = 1
        }
        for ov in thumbNsfwOverlays {
            ov.reset()
        }
        currentIllusts = []
        onTapArtist = nil
        onToggleFollow = nil
        onTogglePrivateFollow = nil
        onTapArtwork = nil
    }

    private func updateCardBorderAndShadow() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        layer.shadowOpacity = isDark ? 0.22 : 0.08
        outerCard.layer.borderColor = UIColor.separator.withAlphaComponent(isDark ? 0.42 : 0.30).cgColor
        avatarView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        layer.masksToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 1.5)

        outerCard.backgroundColor = .secondarySystemGroupedBackground
        outerCard.layer.cornerRadius = 22
        outerCard.layer.cornerCurve = .continuous
        outerCard.layer.borderWidth = 0.75
        outerCard.clipsToBounds = true
        outerCard.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(outerCard)

        innerClipView.backgroundColor = .secondarySystemGroupedBackground
        innerClipView.layer.cornerRadius = 18
        innerClipView.layer.cornerCurve = .continuous
        innerClipView.clipsToBounds = true
        innerClipView.translatesAutoresizingMaskIntoConstraints = false
        outerCard.addSubview(innerClipView)

        // Top: 3 seamless edge-to-edge 1:1 square artwork previews
        thumbsStack.axis = .horizontal
        thumbsStack.distribution = .fillEqually
        thumbsStack.spacing = 0
        thumbsStack.translatesAutoresizingMaskIntoConstraints = false
        innerClipView.addSubview(thumbsStack)

        for idx in 0..<3 {
            let slot = UIView()
            slot.backgroundColor = .tertiarySystemFill
            slot.clipsToBounds = true
            slot.translatesAutoresizingMaskIntoConstraints = false

            let iv = UIImageView()
            iv.contentMode = .scaleAspectFill
            iv.clipsToBounds = true
            iv.backgroundColor = .clear
            iv.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(iv)

            let nsfw = NsfwStarMaskView()
            nsfw.translatesAutoresizingMaskIntoConstraints = false
            nsfw.isHidden = true
            nsfw.isUserInteractionEnabled = false
            slot.addSubview(nsfw)

            let btn = UIButton(type: .custom)
            btn.tag = idx
            btn.backgroundColor = .clear
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.addTarget(self, action: #selector(handleThumbTap(_:)), for: .touchUpInside)
            slot.addSubview(btn)

            NSLayoutConstraint.activate([
                iv.topAnchor.constraint(equalTo: slot.topAnchor),
                iv.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                iv.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
                iv.bottomAnchor.constraint(equalTo: slot.bottomAnchor),

                nsfw.topAnchor.constraint(equalTo: slot.topAnchor),
                nsfw.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                nsfw.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
                nsfw.bottomAnchor.constraint(equalTo: slot.bottomAnchor),

                btn.topAnchor.constraint(equalTo: slot.topAnchor),
                btn.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
                btn.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
                btn.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            ])

            thumbSlots.append(slot)
            thumbImageViews.append(iv)
            thumbButtons.append(btn)
            thumbNsfwOverlays.append(nsfw)
            thumbsStack.addArrangedSubview(slot)
        }

        // Bottom: 60pt circular avatar + author name + follow button (8pt padding)
        let footerTap = UITapGestureRecognizer(target: self, action: #selector(handleArtistTap))
        footerRow.backgroundColor = .clear
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        footerRow.addGestureRecognizer(footerTap)
        innerClipView.addSubview(footerRow)

        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 30
        avatarView.layer.borderWidth = 0.5
        avatarView.tintColor = .tertiaryLabel
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.translatesAutoresizingMaskIntoConstraints = false
        footerRow.addSubview(avatarView)

        nameLabel.font = .systemFont(ofSize: 15.5, weight: .medium)
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        footerRow.addSubview(nameLabel)

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.addTarget(self, action: #selector(handleFollowTap), for: .touchUpInside)
        footerRow.addSubview(followButton)

        NSLayoutConstraint.activate([
            outerCard.topAnchor.constraint(equalTo: contentView.topAnchor),
            outerCard.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            outerCard.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            outerCard.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            innerClipView.topAnchor.constraint(equalTo: outerCard.topAnchor, constant: 3),
            innerClipView.leadingAnchor.constraint(equalTo: outerCard.leadingAnchor, constant: 3),
            innerClipView.trailingAnchor.constraint(equalTo: outerCard.trailingAnchor, constant: -3),
            innerClipView.bottomAnchor.constraint(equalTo: outerCard.bottomAnchor, constant: -3),

            thumbsStack.topAnchor.constraint(equalTo: innerClipView.topAnchor),
            thumbsStack.leadingAnchor.constraint(equalTo: innerClipView.leadingAnchor),
            thumbsStack.trailingAnchor.constraint(equalTo: innerClipView.trailingAnchor),
            thumbsStack.bottomAnchor.constraint(equalTo: footerRow.topAnchor),

            footerRow.leadingAnchor.constraint(equalTo: innerClipView.leadingAnchor),
            footerRow.trailingAnchor.constraint(equalTo: innerClipView.trailingAnchor),
            footerRow.bottomAnchor.constraint(equalTo: innerClipView.bottomAnchor),
            footerRow.heightAnchor.constraint(equalToConstant: 76),

            avatarView.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor, constant: 8),
            avatarView.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 60),
            avatarView.heightAnchor.constraint(equalToConstant: 60),

            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10),
            nameLabel.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: followButton.leadingAnchor, constant: -10),

            followButton.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor, constant: -8),
            followButton.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
        ])

        updateCardBorderAndShadow()
    }

    func configure(with artist: NativeArtistPreviewItem, nsfwMode: String) {
        representedArtistID = artist.id
        currentIllusts = artist.illusts
        nameLabel.text = artist.name
        updateFollowButton(isFollowed: artist.isFollowed)

        generation += 1
        let gen = generation

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: artist.avatarPath,
            url: artist.avatarUrl
        ) {
            avatarView.image = cachedAvatar
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: artist.avatarPath,
                url: artist.avatarUrl
            ) { [weak self] image in
                guard let self, self.generation == gen, let image else { return }
                self.avatarView.image = image
            }
        }

        for idx in 0..<3 {
            NativeArtworkImageLoader.shared.cancel(thumbTokens[idx])
            thumbTokens[idx] = nil
            let slot = thumbSlots[idx]
            let iv = thumbImageViews[idx]
            let btn = thumbButtons[idx]
            let nsfw = thumbNsfwOverlays[idx]
            if idx < artist.illusts.count {
                let art = artist.illusts[idx]
                slot.backgroundColor = .tertiarySystemFill
                btn.isEnabled = true

                // Exact 1:1 NSFW handling parity with `ArtworkGridCell` (`show`, `mask` + blurred + starry dust, `replace` + no image load).
                let effectiveMode = art.nsfw ? nsfwMode : "show"
                let replacesArtwork = effectiveMode == "replace"
                let needsBlur = effectiveMode == "mask"
                iv.isHidden = replacesArtwork
                nsfw.apply(mode: effectiveMode, seed: art.id)

                guard !replacesArtwork else {
                    iv.image = nil
                    continue
                }

                if let cached = NativeArtworkImageLoader.shared.cachedImage(
                    path: art.imagePath,
                    url: art.imageUrl,
                    blurred: needsBlur
                ) {
                    iv.setArtworkImage(cached, animated: false)
                } else {
                    iv.image = nil
                    iv.alpha = 0
                    thumbTokens[idx] = NativeArtworkImageLoader.shared.loadImage(
                        path: art.imagePath,
                        url: art.imageUrl,
                        blurred: needsBlur
                    ) { [weak self] image in
                        guard let self, self.generation == gen, let image else { return }
                        iv.setArtworkImage(image, animated: true)
                    }
                }
            } else {
                slot.backgroundColor = .clear
                iv.image = nil
                iv.isHidden = false
                iv.alpha = 1
                nsfw.reset()
                btn.isEnabled = false
            }
        }
    }

    func transitionImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = currentIllusts.firstIndex(where: { $0.id == id }),
              idx < thumbImageViews.count else { return nil }
        return thumbImageViews[idx]
    }

    private func updateFollowButton(isFollowed: Bool) {
        var cfg = isFollowed ? UIButton.Configuration.tinted() : UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.title = isFollowed ? "已关注" : "关注"
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 16, bottom: 7, trailing: 16)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        followButton.configuration = cfg

        let publicAction = UIAction(
            title: isFollowed ? "取消关注" : "公开关注",
            image: UIImage(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus")
        ) { [weak self] _ in
            self?.onToggleFollow?()
        }
        let privateAction = UIAction(
            title: "悄悄关注",
            image: UIImage(systemName: "lock")
        ) { [weak self] _ in
            self?.onTogglePrivateFollow?(true)
        }
        followButton.menu = UIMenu(title: "", children: [publicAction, privateAction])
        followButton.showsMenuAsPrimaryAction = false
    }

    @objc private func handleArtistTap() {
        onTapArtist?()
    }

    @objc private func handleFollowTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onToggleFollow?()
    }

    @objc private func handleThumbTap(_ sender: UIButton) {
        let idx = sender.tag
        guard idx < currentIllusts.count, idx < thumbImageViews.count else { return }
        onTapArtwork?(idx, thumbImageViews[idx])
    }
}

// MARK: - Search Result Filter State

struct NativeSearchFilterState: Equatable {
    var sort: String = "date_desc"
    var searchTarget: String = "partial_match_for_tags"
    var ugoiraFilter: Int = 0 // 0=all, 1=only, 2=none
    var starValue: Int = 0
    var datePreset: String = "none" // none, day1, week1, month1, month6, year1, custom
    var customStartDate: Date?
    var customEndDate: Date?
    var searchAIType: Int = 0 // 0=include/default, 1=hide AI
    var rememberSelection: Bool = false
    var popularPreview: Bool = false

    static let starNumbers = [0, 100, 250, 500, 1000, 5000, 10000, 20000, 30000, 50000, 100000]

    var activeFilterCount: Int {
        var c = 0
        if sort != "date_desc" || popularPreview { c += 1 }
        if searchTarget != "partial_match_for_tags" { c += 1 }
        if ugoiraFilter != 0 { c += 1 }
        if searchAIType != 0 { c += 1 }
        if starValue > 0 { c += 1 }
        if datePreset != "none" { c += 1 }
        return c
    }

    func resolvedDateRange() -> (start: Date, end: Date)? {
        let now = Date()
        let cal = Calendar.current
        switch datePreset {
        case "day1":
            return (cal.date(byAdding: .day, value: -1, to: now) ?? now, now)
        case "week1":
            return (cal.date(byAdding: .day, value: -7, to: now) ?? now, now)
        case "month1":
            return (cal.date(byAdding: .day, value: -30, to: now) ?? now, now)
        case "month6":
            return (cal.date(byAdding: .day, value: -180, to: now) ?? now, now)
        case "year1":
            return (cal.date(byAdding: .day, value: -365, to: now) ?? now, now)
        case "custom":
            if let s = customStartDate, let e = customEndDate {
                return s <= e ? (s, e) : (e, s)
            }
            return nil
        default:
            return nil
        }
    }

    mutating func reset() {
        sort = "date_desc"
        searchTarget = "partial_match_for_tags"
        ugoiraFilter = 0
        starValue = 0
        datePreset = "none"
        customStartDate = nil
        customEndDate = nil
        searchAIType = 0
        popularPreview = false
    }
}

// MARK: - SearchResultViewController

/// Pure Swift native Search Results screen replacing Flutter `ResultPage` +
/// `ResultIllustList` + `SearchResultChromeOverlay` on iOS & iPadOS.
///
/// Supports:
/// - Liquid Glass header (Back + editable Query Capsule + Illust/Artist segments)
/// - Scrollable Liquid Glass quick-filter pills (`UIMenu`) + SwiftUI full filter/date sheets
/// - Native `WaterfallLayout` + `ArtworkGridCell` with AI translation & 2-line titles
/// - Full native iOS Zoom Transition (`ArtworkZoomSourceProviding`) 一镜到底 to/from `ArtworkPagerViewController`
/// - Native Artist search cards (`NativeArtistPreviewCell`) with inline follow & preview zoom
final class SearchResultViewController: UIViewController,
    UICollectionViewDataSource,
    UICollectionViewDelegate,
    WaterfallLayoutDelegate,
    ArtworkZoomSourceProviding
{
    private struct IllustSearchResponse: Decodable {
        let artworks: [ArtworkCardItem]
        let nextUrl: String?
        let config: FeedDisplayConfig?
        let isPremium: Bool?
        let error: String?
    }

    private struct UserSearchResponse: Decodable {
        let users: [NativeArtistPreviewItem]
        let nextUrl: String?
        let config: FeedDisplayConfig?
        let error: String?
    }

    private struct FilterInitResponse: Decodable {
        let isPremium: Bool?
        let rememberSelection: Bool?
        let sort: String?
        let searchTarget: String?
        let ugoiraFilter: Int?
        let searchAIType: Int?
    }

    private let messenger: FlutterBinaryMessenger
    private let channel: FlutterMethodChannel
    private var queryWord: String
    private let sessionKey = UUID().uuidString

    var onEditQuery: ((String) -> Void)?

    // State
    private var selectedTab = 0 // 0 = Illust, 1 = Artist
    private var isPremium = false
    private var filterState = NativeSearchFilterState()
    private var artworks: [ArtworkCardItem] = []
    private var artworksNextUrl: String?
    private var artists: [NativeArtistPreviewItem] = []
    private var artistsNextUrl: String?
    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var isLoadingIllusts = false
    private var isLoadingArtists = false
    private var hasLoadedArtists = false
    private var illustRequestToken = 0
    private var artistRequestToken = 0
    private var pendingTranslationReload = false

    private weak var activePager: ArtworkPagerViewController?
    private var activeArtistZoomID: Int?

    // Header UI
    private let headerContainer = UIView()
    private let topRow = UIView()
    private let backButton = UIButton(type: .system)
    private let queryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let queryIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private let queryLabel = UILabel()
    private let queryButton = UIButton(type: .custom)
    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    private let tabControl = LiquidGlassSegmentedControl(items: ["插画", "画师"])

    private let filterScrollView = UIScrollView()
    private let filterStack = UIStackView()
    private let filterSheetButton = UIButton(type: .system)
    private let sortMenuButton = UIButton(type: .system)
    private let starMenuButton = UIButton(type: .system)
    private let dateMenuButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)

    // Lists
    private let waterfallLayout = WaterfallLayout()
    private lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let illustRefresh = UIRefreshControl()

    private let artistLayout = UICollectionViewFlowLayout()
    private lazy var artistCollectionView = UICollectionView(frame: .zero, collectionViewLayout: artistLayout)
    private let artistRefresh = UIRefreshControl()

    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyLabel = UILabel()

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && view.bounds.width >= 600
    }

    init(word: String, messenger: FlutterBinaryMessenger) {
        self.queryWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        self.messenger = messenger
        self.channel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(word:messenger:)")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.accessibilityIdentifier = "native-search-result"
        navigationController?.setNavigationBarHidden(true, animated: false)

        buildCollectionViews()
        buildHeader()
        buildStatusViews()
        updateFilterPillsAppearance()
        updateTabVisibility()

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

        loadInitialPreferencesAndFetch()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        syncNsfwModeFromDefaults()
        if pendingTranslationReload {
            pendingTranslationReload = false
            illustCollectionView.reloadData()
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
        illustCollectionView.reloadData()
        artistCollectionView.reloadData()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            illustCollectionView.reloadData()
        } else {
            pendingTranslationReload = true
        }
    }

    // MARK: - Build UI

    private func buildCollectionViews() {
        waterfallLayout.delegate = self
        illustCollectionView.backgroundColor = .clear
        illustCollectionView.alwaysBounceVertical = true
        illustCollectionView.keyboardDismissMode = .onDrag
        illustCollectionView.dataSource = self
        illustCollectionView.delegate = self
        illustCollectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        illustCollectionView.translatesAutoresizingMaskIntoConstraints = false
        illustRefresh.addTarget(self, action: #selector(handleIllustRefresh), for: .valueChanged)
        illustCollectionView.refreshControl = illustRefresh
        view.addSubview(illustCollectionView)

        artistLayout.scrollDirection = .vertical
        artistLayout.minimumLineSpacing = 12
        artistLayout.minimumInteritemSpacing = 12
        artistCollectionView.backgroundColor = .clear
        artistCollectionView.alwaysBounceVertical = true
        artistCollectionView.keyboardDismissMode = .onDrag
        artistCollectionView.dataSource = self
        artistCollectionView.delegate = self
        artistCollectionView.register(
            NativeArtistPreviewCell.self,
            forCellWithReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier
        )
        artistCollectionView.translatesAutoresizingMaskIntoConstraints = false
        artistRefresh.addTarget(self, action: #selector(handleArtistRefresh), for: .valueChanged)
        artistCollectionView.refreshControl = artistRefresh
        artistCollectionView.isHidden = true
        view.addSubview(artistCollectionView)

        NSLayoutConstraint.activate([
            illustCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            illustCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            illustCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            illustCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            artistCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artistCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artistCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artistCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildHeader() {
        headerContainer.backgroundColor = .clear
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerContainer)

        topRow.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(topRow)

        var backCfg = UIButton.Configuration.glass()
        backCfg.cornerStyle = .capsule
        backCfg.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        )
        backCfg.baseForegroundColor = .label
        backCfg.contentInsets = .zero
        backButton.configuration = backCfg
        backButton.accessibilityLabel = "返回"
        backButton.translatesAutoresizingMaskIntoConstraints = false
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        topRow.addSubview(backButton)

        queryGlass.cornerConfiguration = .capsule()
        queryGlass.translatesAutoresizingMaskIntoConstraints = false
        topRow.addSubview(queryGlass)

        queryIcon.tintColor = .secondaryLabel
        queryIcon.contentMode = .scaleAspectFit
        queryIcon.isUserInteractionEnabled = false
        queryIcon.translatesAutoresizingMaskIntoConstraints = false

        queryLabel.text = queryWord
        queryLabel.font = .systemFont(ofSize: 15, weight: .medium)
        queryLabel.textColor = .label
        queryLabel.numberOfLines = 1
        queryLabel.lineBreakMode = .byTruncatingTail
        queryLabel.isUserInteractionEnabled = false
        queryLabel.translatesAutoresizingMaskIntoConstraints = false

        queryButton.backgroundColor = .clear
        queryButton.translatesAutoresizingMaskIntoConstraints = false
        queryButton.addTarget(self, action: #selector(handleEditQuery), for: .touchUpInside)

        queryGlass.contentView.addSubview(queryIcon)
        queryGlass.contentView.addSubview(queryLabel)
        queryGlass.contentView.addSubview(queryButton)

        tabControl.preferredControlHeight = 40
        tabControl.selectedSegmentIndex = 0
        tabControl.apportionsSegmentWidthsByContent = false
        tabControl.translatesAutoresizingMaskIntoConstraints = false
        tabControl.addTarget(self, action: #selector(handleTabChanged), for: .valueChanged)
        topRow.addSubview(tabControl)

        filterScrollView.showsHorizontalScrollIndicator = false
        filterScrollView.alwaysBounceHorizontal = true
        filterScrollView.clipsToBounds = false
        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(filterScrollView)

        filterStack.axis = .horizontal
        filterStack.alignment = .center
        filterStack.spacing = 8
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.addSubview(filterStack)

        filterSheetButton.addTarget(self, action: #selector(handleOpenFilterSheet), for: .touchUpInside)
        sortMenuButton.showsMenuAsPrimaryAction = true
        starMenuButton.showsMenuAsPrimaryAction = true
        dateMenuButton.showsMenuAsPrimaryAction = true
        resetButton.addTarget(self, action: #selector(handleResetFilters), for: .touchUpInside)

        for btn in [filterSheetButton, sortMenuButton, starMenuButton, dateMenuButton, resetButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            btn.heightAnchor.constraint(equalToConstant: 34).isActive = true
            filterStack.addArrangedSubview(btn)
        }

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            headerContainer.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: safe.trailingAnchor),

            topRow.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            topRow.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 12),
            topRow.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -12),
            topRow.heightAnchor.constraint(equalToConstant: 42),

            backButton.leadingAnchor.constraint(equalTo: topRow.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),

            queryGlass.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 8),
            queryGlass.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            queryGlass.heightAnchor.constraint(equalToConstant: 40),
            queryGlass.trailingAnchor.constraint(equalTo: tabControl.leadingAnchor, constant: -8),

            queryIcon.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor, constant: 12),
            queryIcon.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            queryIcon.widthAnchor.constraint(equalToConstant: 15),
            queryIcon.heightAnchor.constraint(equalToConstant: 15),

            queryLabel.leadingAnchor.constraint(equalTo: queryIcon.trailingAnchor, constant: 6),
            queryLabel.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor, constant: -12),
            queryLabel.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),

            queryButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            queryButton.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor),
            queryButton.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor),
            queryButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            tabControl.trailingAnchor.constraint(equalTo: topRow.trailingAnchor),
            tabControl.centerYAnchor.constraint(equalTo: topRow.centerYAnchor),
            tabControl.heightAnchor.constraint(equalToConstant: 40),
            tabControl.widthAnchor.constraint(equalToConstant: 116),

            filterScrollView.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 8),
            filterScrollView.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            filterScrollView.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            filterScrollView.heightAnchor.constraint(equalToConstant: 36),
            filterScrollView.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),

            filterStack.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterStack.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            filterStack.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: 12),
            filterStack.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor, constant: -12),
            filterStack.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),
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

        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }

    private func applyLayoutMetrics() {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        waterfallLayout.columnSpacing = pad ? 14 : 10
        waterfallLayout.rowSpacing = pad ? 14 : 10
        waterfallLayout.sectionInsets = UIEdgeInsets(top: 10, left: side, bottom: 20, right: side)

        let topChromeIllust: CGFloat = 94
        let topChromeArtist: CGFloat = 54
        if abs(illustCollectionView.contentInset.top - topChromeIllust) > 0.5 {
            illustCollectionView.contentInset.top = topChromeIllust
            illustCollectionView.verticalScrollIndicatorInsets.top = topChromeIllust
        }
        if abs(artistCollectionView.contentInset.top - topChromeArtist) > 0.5 {
            artistCollectionView.contentInset.top = topChromeArtist
            artistCollectionView.verticalScrollIndicatorInsets.top = topChromeArtist
        }
        artistLayout.sectionInset = UIEdgeInsets(top: 10, left: side, bottom: 20, right: side)
    }

    // MARK: - Filter UI

    private func makePillConfig(title: String, symbol: String?, active: Bool) -> UIButton.Configuration {
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.title = title
        if let symbol {
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
            )
            cfg.imagePadding = 5
        }
        if active {
            cfg.baseBackgroundColor = view.tintColor
            cfg.baseForegroundColor = .white
        } else {
            cfg.baseForegroundColor = .label
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        return cfg
    }

    private func sortDisplayTitle(_ key: String) -> String {
        if filterState.popularPreview { return "热门预览" }
        switch key {
        case "date_asc": return "从旧到新"
        case "estimated": return "热度估算"
        case "popular_desc": return "按热度"
        case "popular_male_desc": return "男性热门"
        case "popular_female_desc": return "女性热门"
        default: return "最新"
        }
    }

    private func datePresetTitle(_ key: String) -> String {
        switch key {
        case "day1": return "24小时"
        case "week1": return "1周内"
        case "month1": return "1个月内"
        case "month6": return "半年内"
        case "year1": return "1年内"
        case "custom": return "自定义日期"
        default: return "时间不限"
        }
    }

    private func updateFilterPillsAppearance() {
        let count = filterState.activeFilterCount
        filterSheetButton.configuration = makePillConfig(
            title: count > 0 ? "筛选 (\(count))" : "筛选",
            symbol: "slider.horizontal.3",
            active: count > 0
        )

        let sortActive = filterState.sort != "date_desc" || filterState.popularPreview
        sortMenuButton.configuration = makePillConfig(
            title: sortDisplayTitle(filterState.sort),
            symbol: "arrow.up.arrow.down",
            active: sortActive
        )
        sortMenuButton.menu = buildSortMenu()

        let starActive = filterState.starValue > 0
        starMenuButton.configuration = makePillConfig(
            title: starActive ? "\(filterState.starValue) users入り" : "收藏数",
            symbol: "heart",
            active: starActive
        )
        starMenuButton.menu = buildStarMenu()

        let dateActive = filterState.datePreset != "none"
        dateMenuButton.configuration = makePillConfig(
            title: datePresetTitle(filterState.datePreset),
            symbol: "calendar",
            active: dateActive
        )
        dateMenuButton.menu = buildDateMenu()

        var resetCfg = UIButton.Configuration.glass()
        resetCfg.cornerStyle = .capsule
        resetCfg.image = UIImage(systemName: "arrow.counterclockwise")
        resetCfg.title = "重置"
        resetCfg.imagePadding = 4
        resetCfg.baseForegroundColor = .secondaryLabel
        resetCfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10)
        resetCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .medium)
            return out
        }
        resetButton.configuration = resetCfg
        resetButton.isHidden = count == 0
    }

    private func buildSortMenu() -> UIMenu {
        var actions: [UIAction] = [
            UIAction(
                title: "最新（从新到旧）",
                state: (!filterState.popularPreview && filterState.sort == "date_desc") ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "date_desc"; $0.popularPreview = false }
            },
            UIAction(
                title: "从旧到新",
                state: (!filterState.popularPreview && filterState.sort == "date_asc") ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "date_asc"; $0.popularPreview = false }
            },
            UIAction(
                title: "热度估算（免会员）",
                state: (!filterState.popularPreview && filterState.sort == "estimated") ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "estimated"; $0.popularPreview = false }
            },
            UIAction(
                title: isPremium ? "按热度排序" : "热门预览（非会员）",
                state: (filterState.popularPreview || filterState.sort == "popular_desc") ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                if self.isPremium {
                    self.applyQuickFilter { $0.sort = "popular_desc"; $0.popularPreview = false }
                } else {
                    self.applyQuickFilter { $0.popularPreview = true }
                }
            },
        ]
        if isPremium {
            actions.append(UIAction(
                title: "男性热门",
                state: filterState.sort == "popular_male_desc" ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "popular_male_desc"; $0.popularPreview = false }
            })
            actions.append(UIAction(
                title: "女性热门",
                state: filterState.sort == "popular_female_desc" ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.sort = "popular_female_desc"; $0.popularPreview = false }
            })
        }
        return UIMenu(title: "排序方式", children: actions)
    }

    private func buildStarMenu() -> UIMenu {
        let actions = NativeSearchFilterState.starNumbers.map { num in
            UIAction(
                title: num == 0 ? "默认不限" : "\(num) users入り",
                state: filterState.starValue == num ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.starValue = num; $0.popularPreview = false }
            }
        }
        return UIMenu(title: "收藏数筛选", children: actions)
    }

    private func buildDateMenu() -> UIMenu {
        let presets: [(String, String)] = [
            ("none", "不限时间"),
            ("day1", "最近 24 小时"),
            ("week1", "最近 1 周"),
            ("month1", "最近 1 个月"),
            ("month6", "最近半年"),
            ("year1", "最近 1 年"),
            ("custom", "自定义日期范围…"),
        ]
        let actions = presets.map { key, label in
            UIAction(title: label, state: filterState.datePreset == key ? .on : .off) { [weak self] _ in
                guard let self else { return }
                if key == "custom" {
                    self.presentCustomDateSheet()
                } else {
                    self.applyQuickFilter {
                        $0.datePreset = key
                        $0.popularPreview = false
                    }
                }
            }
        }
        return UIMenu(title: "投稿时间", children: actions)
    }

    private func applyQuickFilter(_ mutate: (inout NativeSearchFilterState) -> Void) {
        UISelectionFeedbackGenerator().selectionChanged()
        mutate(&filterState)
        updateFilterPillsAppearance()
        fetchIllusts(reset: true, persistPreferences: true)
    }

    // MARK: - Actions

    @objc private func handleBack() {
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handleEditQuery() {
        UISelectionFeedbackGenerator().selectionChanged()
        if let onEditQuery {
            let word = queryWord
            if let nav = navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
                onEditQuery(word)
            } else {
                dismiss(animated: true) {
                    onEditQuery(word)
                }
            }
            return
        }
        // Standalone modal presentation (opened from ArtworkDetail / Spotlight / deep link)
        let alert = UIAlertController(title: "调整搜索词", message: nil, preferredStyle: .alert)
        alert.addTextField { [weak self] tf in
            tf.text = self?.queryWord
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .search
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "搜索", style: .default) { [weak self] _ in
            guard let self,
                  let next = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !next.isEmpty,
                  next != self.queryWord else { return }
            self.queryWord = next
            self.queryLabel.text = next
            self.hasLoadedArtists = false
            self.artists = []
            self.artistsNextUrl = nil
            self.fetchIllusts(reset: true)
            if self.selectedTab == 1 {
                self.fetchArtists(reset: true)
            }
        })
        present(alert, animated: true)
    }

    @objc private func handleTabChanged() {
        UISelectionFeedbackGenerator().selectionChanged()
        selectedTab = tabControl.selectedSegmentIndex
        updateTabVisibility()
        if selectedTab == 1 && !hasLoadedArtists {
            fetchArtists(reset: true)
        }
    }

    private func updateTabVisibility() {
        let isIllust = selectedTab == 0
        illustCollectionView.isHidden = !isIllust
        artistCollectionView.isHidden = isIllust
        filterScrollView.isHidden = !isIllust
        updateEmptyState()
    }

    @objc private func handleOpenFilterSheet() {
        UISelectionFeedbackGenerator().selectionChanged()
        let sheet = SearchResultFilterSheetView(
            initial: filterState,
            isPremium: isPremium,
            onApply: { [weak self] updated in
                guard let self else { return }
                self.filterState = updated
                self.updateFilterPillsAppearance()
                self.fetchIllusts(reset: true, persistPreferences: true)
            },
            onPopularPreview: { [weak self] in
                guard let self else { return }
                self.filterState.popularPreview = true
                self.updateFilterPillsAppearance()
                self.fetchIllusts(reset: true)
            }
        )
        let host = UIHostingController(rootView: sheet)
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.large()]
            spc.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    private func presentCustomDateSheet() {
        let sheet = SearchCustomDateSheetView(
            start: filterState.customStartDate ?? Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date(),
            end: filterState.customEndDate ?? Date()
        ) { [weak self] start, end in
            guard let self else { return }
            self.filterState.datePreset = "custom"
            self.filterState.customStartDate = start
            self.filterState.customEndDate = end
            self.filterState.popularPreview = false
            self.updateFilterPillsAppearance()
            self.fetchIllusts(reset: true)
        }
        let host = UIHostingController(rootView: sheet)
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.medium(), .large()]
            spc.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    @objc private func handleResetFilters() {
        UISelectionFeedbackGenerator().selectionChanged()
        filterState.reset()
        updateFilterPillsAppearance()
        fetchIllusts(reset: true, persistPreferences: true)
    }

    @objc private func handleIllustRefresh() {
        fetchIllusts(reset: true, force: true)
    }

    @objc private func handleArtistRefresh() {
        fetchArtists(reset: true)
    }

    // MARK: - Networking via Unified Bridge

    private func loadInitialPreferencesAndFetch() {
        loadingIndicator.startAnimating()
        channel.invokeMethod("searchFilterInit", arguments: nil) { [weak self] raw in
            guard let self else { return }
            if let dict = raw as? [String: Any],
               JSONSerialization.isValidJSONObject(dict),
               let data = try? JSONSerialization.data(withJSONObject: dict),
               let decoded = try? JSONDecoder().decode(FilterInitResponse.self, from: data) {
                self.isPremium = decoded.isPremium ?? false
                self.filterState.rememberSelection = decoded.rememberSelection ?? false
                if let s = decoded.sort, !s.isEmpty { self.filterState.sort = s }
                if let t = decoded.searchTarget, !t.isEmpty { self.filterState.searchTarget = t }
                if let u = decoded.ugoiraFilter { self.filterState.ugoiraFilter = u }
                if let ai = decoded.searchAIType { self.filterState.searchAIType = ai }
            }
            self.updateFilterPillsAppearance()
            self.fetchIllusts(reset: true)
        }
    }

    private func fetchIllusts(
        reset: Bool,
        force: Bool = false,
        persistPreferences: Bool = false
    ) {
        if !reset && (isLoadingIllusts || artworksNextUrl == nil) { return }
        isLoadingIllusts = true
        illustRequestToken += 1
        let token = illustRequestToken
        if reset && artworks.isEmpty {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
        }

        var args: [String: Any] = [
            "word": queryWord,
            "sessionKey": sessionKey,
            "sort": filterState.sort,
            "searchTarget": filterState.searchTarget,
            "ugoiraFilter": filterState.ugoiraFilter,
            "starValue": filterState.starValue,
            "searchAIType": filterState.searchAIType,
            "rememberSelection": filterState.rememberSelection,
            "persistPreferences": persistPreferences,
            "popularPreview": filterState.popularPreview,
            "force": force,
        ]
        if let range = filterState.resolvedDateRange() {
            args["startDateMs"] = Int64(range.start.timeIntervalSince1970 * 1000)
            args["endDateMs"] = Int64(range.end.timeIntervalSince1970 * 1000)
        }
        if !reset, let nextUrl = artworksNextUrl {
            args["nextUrl"] = nextUrl
        }

        channel.invokeMethod("searchIllusts", arguments: args) { [weak self] raw in
            guard let self, self.illustRequestToken == token else { return }
            self.isLoadingIllusts = false
            self.loadingIndicator.stopAnimating()
            self.illustRefresh.endRefreshing()

            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(IllustSearchResponse.self, from: data) else {
                self.updateEmptyState()
                return
            }
            if let prem = decoded.isPremium { self.isPremium = prem }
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
            self.artworksNextUrl = decoded.nextUrl

            if reset {
                self.artworks = decoded.artworks
                self.illustCollectionView.reloadData()
                self.waterfallLayout.invalidateLayout()
            } else if !decoded.artworks.isEmpty {
                let existing = Set(self.artworks.map(\.id))
                let appended = decoded.artworks.filter { !existing.contains($0.id) }
                if !appended.isEmpty {
                    let start = self.artworks.count
                    self.artworks.append(contentsOf: appended)
                    let paths = (start..<self.artworks.count).map { IndexPath(item: $0, section: 0) }
                    self.illustCollectionView.insertItems(at: paths)
                }
            }
            self.activePager?.updateItems(self.artworks)
            self.updateEmptyState()
        }
    }

    private func fetchArtists(reset: Bool) {
        if !reset && (isLoadingArtists || artistsNextUrl == nil) { return }
        isLoadingArtists = true
        hasLoadedArtists = true
        artistRequestToken += 1
        let token = artistRequestToken
        if reset && artists.isEmpty {
            loadingIndicator.startAnimating()
            emptyLabel.isHidden = true
        }

        var args: [String: Any] = ["word": queryWord]
        if !reset, let nextUrl = artistsNextUrl {
            args["nextUrl"] = nextUrl
        }

        channel.invokeMethod("searchUsers", arguments: args) { [weak self] raw in
            guard let self, self.artistRequestToken == token else { return }
            self.isLoadingArtists = false
            self.loadingIndicator.stopAnimating()
            self.artistRefresh.endRefreshing()

            guard let dict = raw as? [String: Any],
                  JSONSerialization.isValidJSONObject(dict),
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let decoded = try? JSONDecoder().decode(UserSearchResponse.self, from: data) else {
                self.updateEmptyState()
                return
            }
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
            self.artistsNextUrl = decoded.nextUrl

            if reset {
                self.artists = decoded.users
            } else {
                let existing = Set(self.artists.map(\.id))
                self.artists.append(contentsOf: decoded.users.filter { !existing.contains($0.id) })
            }
            self.artistCollectionView.reloadData()
            self.updateEmptyState()
        }
    }

    private func updateEmptyState() {
        if selectedTab == 0 {
            let empty = artworks.isEmpty && !isLoadingIllusts
            emptyLabel.text = "没有找到与“\(queryWord)”相关的作品"
            emptyLabel.isHidden = !empty
        } else {
            let empty = artists.isEmpty && !isLoadingArtists
            emptyLabel.text = "没有找到与“\(queryWord)”相关的画师"
            emptyLabel.isHidden = !empty
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        collectionView === illustCollectionView ? artworks.count : artists.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === illustCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            )
            guard let artworkCell = cell as? ArtworkGridCell, artworks.indices.contains(indexPath.item) else {
                return cell
            }
            let item = artworks[indexPath.item]
            artworkCell.configure(with: item, config: config) { [weak self] in
                self?.toggleBookmark(at: indexPath.item)
            }
            return artworkCell
        } else {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: NativeArtistPreviewCell.reuseIdentifier,
                for: indexPath
            )
            guard let artistCell = cell as? NativeArtistPreviewCell, artists.indices.contains(indexPath.item) else {
                return cell
            }
            let artist = artists[indexPath.item]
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
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard collectionView === illustCollectionView, artworks.indices.contains(indexPath.item) else { return }
        activeArtistZoomID = nil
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
        guard collectionView === illustCollectionView, artworks.indices.contains(indexPath.item) else { return nil }
        let item = artworks[indexPath.item]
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
                self?.artworks.removeAll { $0.authorId == item.authorId }
                self?.illustCollectionView.reloadData()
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

        if scrollView === illustCollectionView, !isLoadingIllusts, artworksNextUrl != nil {
            fetchIllusts(reset: false)
        } else if scrollView === artistCollectionView, !isLoadingArtists, artistsNextUrl != nil {
            fetchArtists(reset: false)
        }
    }

    // MARK: - WaterfallLayoutDelegate & FlowLayout

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        guard artworks.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: artworks[indexPath.item],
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
           let idx = artists.firstIndex(where: { $0.id == artistID }),
           let cell = artistCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? NativeArtistPreviewCell {
            return cell.transitionImageView(forArtworkID: id)
        }
        guard let itemIndex = artworks.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        illustCollectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        illustCollectionView.layoutIfNeeded()
        return (illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard activeArtistZoomID == nil, !isLoadingIllusts, artworksNextUrl != nil else { return }
        fetchIllusts(reset: false)
    }

    // MARK: - Helpers

    private func toggleBookmark(at index: Int) {
        guard artworks.indices.contains(index) else { return }
        let current = artworks[index]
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
        artworks[index] = updated
        if let cell = illustCollectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? ArtworkGridCell {
            cell.configure(with: updated, config: config) { [weak self] in
                self?.toggleBookmark(at: index)
            }
        }
        channel.invokeMethod("bookmark", arguments: ["id": current.id, "private": false])
    }

    private func removeArtwork(id: Int) {
        guard let idx = artworks.firstIndex(where: { $0.id == id }) else { return }
        artworks.remove(at: idx)
        illustCollectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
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
    func selectDemoTab(_ index: Int) {
        tabControl.selectedSegmentIndex = index
        handleTabChanged()
    }
    #endif

    private func toggleFollowArtist(at index: Int, forcePrivate: Bool = false) {
        guard artists.indices.contains(index) else { return }
        let nextFollowed = forcePrivate ? true : !artists[index].isFollowed
        artists[index].isFollowed = nextFollowed
        artistCollectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        channel.invokeMethod("followAuthor", arguments: [
            "userId": artists[index].id,
            "follow": nextFollowed,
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

extension SearchResultViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        let spacing: CGFloat = 12
        let rawWidth = max(200, collectionView.bounds.width - side * 2)
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        return CGSize(width: cardWidth, height: NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth))
    }
}

// MARK: - SwiftUI Native Filter & Custom Date Sheets

private struct SearchResultFilterSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NativeSearchFilterState
    @State private var customStart: Date
    @State private var customEnd: Date
    let isPremium: Bool
    let onApply: (NativeSearchFilterState) -> Void
    let onPopularPreview: () -> Void

    init(
        initial: NativeSearchFilterState,
        isPremium: Bool,
        onApply: @escaping (NativeSearchFilterState) -> Void,
        onPopularPreview: @escaping () -> Void
    ) {
        _draft = State(initialValue: initial)
        _customStart = State(initialValue: initial.customStartDate ?? Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date())
        _customEnd = State(initialValue: initial.customEndDate ?? Date())
        self.isPremium = isPremium
        self.onApply = onApply
        self.onPopularPreview = onPopularPreview
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("排序方式") {
                    Picker("排序", selection: $draft.sort) {
                        Text("最新（从新到旧）").tag("date_desc")
                        Text("从旧到新").tag("date_asc")
                        Text("热度估算").tag("estimated")
                        if isPremium {
                            Text("按热度").tag("popular_desc")
                            Text("男性热门").tag("popular_male_desc")
                            Text("女性热门").tag("popular_female_desc")
                        }
                    }
                    if !isPremium {
                        Button {
                            dismiss()
                            onPopularPreview()
                        } label: {
                            Label("查看热门预览（非会员）", systemImage: "flame")
                        }
                    }
                }

                Section("匹配范围") {
                    Picker("匹配", selection: $draft.searchTarget) {
                        Text("标签部分一致").tag("partial_match_for_tags")
                        Text("标签完全一致").tag("exact_match_for_tags")
                        Text("标题与简介").tag("title_and_caption")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }

                Section("收藏数与动图") {
                    Picker("收藏数", selection: $draft.starValue) {
                        ForEach(NativeSearchFilterState.starNumbers, id: \.self) { num in
                            Text(num == 0 ? "默认不限" : "\(num) users入り").tag(num)
                        }
                    }
                    Picker("动图筛选", selection: $draft.ugoiraFilter) {
                        Text("全部").tag(0)
                        Text("仅动图").tag(1)
                        Text("排除动图").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                Section("投稿时间") {
                    Picker("时间范围", selection: $draft.datePreset) {
                        Text("不限").tag("none")
                        Text("24小时").tag("day1")
                        Text("1周内").tag("week1")
                        Text("1个月内").tag("month1")
                        Text("半年内").tag("month6")
                        Text("1年内").tag("year1")
                        Text("自定义").tag("custom")
                    }
                    if draft.datePreset == "custom" {
                        DatePicker("开始日期", selection: $customStart, in: ...Date(), displayedComponents: .date)
                        DatePicker("结束日期", selection: $customEnd, in: ...Date(), displayedComponents: .date)
                    }
                }

                Section("偏好设置") {
                    Toggle("排除 AI 生成作品", isOn: Binding(
                        get: { draft.searchAIType == 1 },
                        set: { draft.searchAIType = $0 ? 1 : 0 }
                    ))
                    Toggle("记住当前筛选条件", isOn: $draft.rememberSelection)
                }

                Section {
                    Button("恢复默认筛选", role: .destructive) {
                        draft.reset()
                    }
                }
            }
            .navigationTitle("筛选与排序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        draft.popularPreview = false
                        if draft.datePreset == "custom" {
                            draft.customStartDate = customStart
                            draft.customEndDate = customEnd
                        }
                        dismiss()
                        onApply(draft)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

private struct SearchCustomDateSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State var start: Date
    @State var end: Date
    let onApply: (Date, Date) -> Void

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("开始日期", selection: $start, in: ...Date(), displayedComponents: .date)
                DatePicker("结束日期", selection: $end, in: ...Date(), displayedComponents: .date)
            }
            .navigationTitle("自定义日期范围")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        dismiss()
                        onApply(start, end)
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
