import PixAPCore
import UIKit

// MARK: - Infuse-Style Cardless Horizontal Shelf Models

/// Novel card model for Infuse-style horizontal shelves (Continue Reading & Novel Watchlist).
struct InfuseNovelShelfCard: Equatable, Sendable {
    let id: Int
    let title: String
    let authorName: String
    let coverURL: String?
    let coverPath: String?
    let progress: Double?
    let badgeText: String?
    let isNsfw: Bool
    let coverMaskMode: String?

    init(
        id: Int, title: String, authorName: String,
        coverURL: String? = nil, coverPath: String? = nil,
        progress: Double? = nil, badgeText: String? = nil, isNsfw: Bool = false,
        coverMaskMode: String? = nil
    ) {
        self.id = id; self.title = title; self.authorName = authorName
        self.coverURL = coverURL; self.coverPath = coverPath
        self.progress = progress; self.badgeText = badgeText; self.isNsfw = isNsfw
        self.coverMaskMode = coverMaskMode
    }
}

enum InfuseShelfMediaItem: Equatable {
    case artwork(ArtworkCardItem, progress: Double? = nil, caption: String? = nil)
    case novel(InfuseNovelShelfCard)

    var stableID: String {
        switch self {
        case .artwork(let item, _, _): return "art_\(item.id)"
        case .novel(let item): return "nov_\(item.id)"
        }
    }

    var artworkItem: ArtworkCardItem? {
        if case .artwork(let item, _, _) = self { return item }
        return nil
    }
}

struct InfuseShelfHeaderConfig: Equatable {
    let title: String
    let subtitle: String?
    let avatarURL: String?
    let avatarPath: String?
    let actionTitle: String?
    let actionIsActive: Bool
    let showsChevron: Bool
    /// Only enable on follow buttons where long-press quiet-follow has explicit user approval.
    let supportsPrivateLongPress: Bool
    let translatableTitle: Bool
    let translatableSubtitle: Bool

    var hasAvatar: Bool {
        (avatarURL?.isEmpty == false) || (avatarPath?.isEmpty == false)
    }

    init(
        title: String, subtitle: String? = nil,
        avatarURL: String? = nil, avatarPath: String? = nil,
        actionTitle: String? = nil, actionIsActive: Bool = false,
        showsChevron: Bool = false, supportsPrivateLongPress: Bool = false,
        translatableTitle: Bool = false, translatableSubtitle: Bool = false
    ) {
        self.title = title; self.subtitle = subtitle
        self.avatarURL = avatarURL; self.avatarPath = avatarPath
        self.actionTitle = actionTitle; self.actionIsActive = actionIsActive
        self.showsChevron = showsChevron; self.supportsPrivateLongPress = supportsPrivateLongPress
        self.translatableTitle = translatableTitle; self.translatableSubtitle = translatableSubtitle
    }
}

// MARK: - Infuse-Style Cardless Horizontal Shelf View

// 用户决策：推荐画师、追更详情、小说/漫画「继续阅读」统一采用 Infuse 风格无外框横滑栏；
// 画师/系列头采用 46pt 大头像 + 两行信息（标题后紧跟 `>` 与精巧关注胶囊，不靠右孤立），
// 插画/漫画卡片直接复用首页同款 `ArtworkGridCell`（含投影、环境光晕、毛玻璃角标、收藏心形、标题翻译与 `.zoom` 一镜到底）。
@MainActor
final class InfuseHorizontalShelfView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    nonisolated static let defaultPreloadCount = 4
    nonisolated static let defaultMaxItems = 10
    nonisolated static let avatarHeaderHeight: CGFloat = PixAPLayoutTokens.shelfAvatarHeaderHeight
    nonisolated static let plainHeaderHeight: CGFloat = PixAPLayoutTokens.shelfPlainHeaderHeight

    private let headerContainer = UIView()
    private let headerTapButton = UIButton(type: .custom)
    private let avatarTapButton = UIButton(type: .custom)
    private let avatarView = UIImageView()
    private let textColumnStack = UIStackView()
    private let titleRowStack = UIStackView()
    private let titleLabel = UILabel()
    private let chevronView = UIImageView()
    private let actionButton = UIButton(type: .system)
    private let subtitleLabel = UILabel()
    private var actionLongPress: UILongPressGestureRecognizer?

    private let collectionLayout: UICollectionViewFlowLayout
    let collectionView: UICollectionView

    private var headerConfig: InfuseShelfHeaderConfig?
    private var items: [InfuseShelfMediaItem] = []
    private var tileSize = PixAPLayoutTokens.continueReadingTileSize
    private var adaptiveAspectWidth = false
    private var nsfwMode: String = "mask"
    private var showAIBadge: Bool = true
    private var pureImageMode: Bool = false
    private var hideCardAuthorName: Bool = false
    private var hasMore: Bool = false
    private var isLoadingMore: Bool = false
    private var maxItems: Int = InfuseHorizontalShelfView.defaultMaxItems
    private var avatarToken: UUID?
    private var avatarGen: Int = 0
    private var headerTitleTranslationHandle: TranslationHandle?
    private var headerSubtitleTranslationHandle: TranslationHandle?
    private var headerTranslationGen: Int = 0
    private var headerHeightConstraint: NSLayoutConstraint?
    private var collectionHeightConstraint: NSLayoutConstraint?
    private var avatarWidthConstraint: NSLayoutConstraint?
    private var avatarLeadingConstraint: NSLayoutConstraint?
    private var textLeadingToAvatarConstraint: NSLayoutConstraint?
    private var textLeadingToEdgeConstraint: NSLayoutConstraint?
    private var textTrailingConstraint: NSLayoutConstraint?
    private var titleRowTrailingConstraint: NSLayoutConstraint?
    private var currentHorizontalInset: CGFloat = PixAPLayoutTokens.pageSideInsetPad
    private var currentTrailingInset: CGFloat = PixAPLayoutTokens.pageSideInsetPad

    var onTapHeader: (() -> Void)?
    var onTapAvatar: (() -> Void)?
    var onTapAction: (() -> Void)?
    var onLongPressAction: (() -> Void)?
    var onSelectArtwork: ((ArtworkCardItem, Int) -> Void)?
    var onSelectNovel: ((InfuseNovelShelfCard, Int) -> Void)?
    var onToggleArtworkBookmark: ((ArtworkCardItem) -> Void)?
    var onPrivateArtworkBookmark: ((ArtworkCardItem) -> Void)?
    var onRequestMore: (() -> Void)?

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = PixAPLayoutTokens.shelfTileSpacing
        layout.minimumInteritemSpacing = PixAPLayoutTokens.shelfTileSpacing
        layout.sectionInset = UIEdgeInsets(top: PixAPLayoutTokens.shelfRowTopInset, left: PixAPLayoutTokens.pageSideInsetPad, bottom: PixAPLayoutTokens.shelfRowBottomInset, right: PixAPLayoutTokens.pageSideInsetPad)
        self.collectionLayout = layout
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        buildHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        headerTitleTranslationHandle?.cancel()
        headerSubtitleTranslationHandle?.cancel()
        NativeArtworkImageLoader.shared.cancel(avatarToken)
    }

    func configure(
        header: InfuseShelfHeaderConfig,
        items newItems: [InfuseShelfMediaItem],
        tileSize newTileSize: CGSize = PixAPLayoutTokens.continueReadingTileSize,
        adaptiveAspectWidth: Bool = false,
        nsfwMode: String = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
        showAIBadge: Bool = PixAPRuntime.shared.settings.feedAIBadge,
        pureImageMode: Bool = false,
        hideCardAuthorName: Bool = false,
        hasMore: Bool = false,
        isLoadingMore: Bool = false,
        maxItems: Int = InfuseHorizontalShelfView.defaultMaxItems,
        animateReorder: Bool = false
    ) {
        self.nsfwMode = nsfwMode; self.showAIBadge = showAIBadge; self.pureImageMode = pureImageMode
        self.hideCardAuthorName = hideCardAuthorName; self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore; self.maxItems = max(1, maxItems)
        let adaptiveChanged = self.adaptiveAspectWidth != adaptiveAspectWidth
        self.adaptiveAspectWidth = adaptiveAspectWidth
        if tileSize != newTileSize || adaptiveChanged {
            tileSize = newTileSize; collectionHeightConstraint?.constant = newTileSize.height + PixAPLayoutTokens.shelfRowTopInset + PixAPLayoutTokens.shelfRowBottomInset
            collectionLayout.invalidateLayout()
        }
        applyHeader(header)
        let bounded = Array(newItems.prefix(self.maxItems))
        let oldItems = items; let changed = bounded != oldItems; items = bounded
        if changed {
            if animateReorder && window != nil && !UIAccessibility.isReduceMotionEnabled && applyAnimatedOrderDiff(from: oldItems, to: bounded) {
                refreshVisibleCells()
            } else { collectionView.reloadData() }
        } else { refreshVisibleCells() }
    }

    // 用户决策：继续阅读返回后等待片刻以流畅动画互换卡片顺序，避免关闭瞬间位置突跳。
    private func applyAnimatedOrderDiff(from oldItems: [InfuseShelfMediaItem], to newItems: [InfuseShelfMediaItem]) -> Bool {
        let oldIDs = oldItems.map(\.stableID), newIDs = newItems.map(\.stableID)
        guard Set(oldIDs).count == oldIDs.count, Set(newIDs).count == newIDs.count, !oldIDs.isEmpty else { return false }
        let oldIdxMap = Dictionary(uniqueKeysWithValues: oldIDs.enumerated().map { ($1, $0) })
        let newIdxMap = Dictionary(uniqueKeysWithValues: newIDs.enumerated().map { ($1, $0) })
        let deletes = oldIDs.enumerated().compactMap { newIdxMap[$1] == nil ? IndexPath(item: $0, section: 0) : nil }
        let inserts = newIDs.enumerated().compactMap { oldIdxMap[$1] == nil ? IndexPath(item: $0, section: 0) : nil }
        let moves = newIDs.enumerated().compactMap { newIdx, id -> (IndexPath, IndexPath)? in
            guard let oldIdx = oldIdxMap[id], oldIdx != newIdx else { return nil }
            return (IndexPath(item: oldIdx, section: 0), IndexPath(item: newIdx, section: 0))
        }
        guard !deletes.isEmpty || !inserts.isEmpty || !moves.isEmpty else { return false }
        UIView.animate(springDuration: 0.44, bounce: 0.14) {
            self.collectionView.performBatchUpdates {
                if !deletes.isEmpty { self.collectionView.deleteItems(at: deletes) }
                if !inserts.isEmpty { self.collectionView.insertItems(at: inserts) }
                for (from, to) in moves { self.collectionView.moveItem(at: from, to: to) }
            }
        }
        return true
    }

    func refreshVisibleCells() {
        if let cfg = headerConfig { triggerHeaderTranslations(for: cfg) }
        let cfg = currentFeedConfig()
        for cell in collectionView.visibleCells {
            guard let idx = collectionView.indexPath(for: cell), idx.item < items.count else { continue }
            switch items[idx.item] {
            case .artwork(let art, let progress, let caption):
                if let artCell = cell as? ArtworkGridCell {
                    artCell.configure(with: art, config: cfg, hideAuthorName: hideCardAuthorName,
                                      displayTitle: caption, shelfProgress: progress,
                                      onToggleBookmark: { [weak self] in self?.onToggleArtworkBookmark?(art) },
                                      onPrivateBookmark: { [weak self] in self?.onPrivateArtworkBookmark?(art) })
                    artCell.ensureTranslationIfNeeded()
                }
            case .novel(let nov):
                if let novCell = cell as? InfuseNovelTileCell {
                    novCell.configure(item: nov, nsfwMode: nsfwMode, hideAuthorName: hideCardAuthorName, tileWidth: tileSize.width)
                    novCell.ensureTranslationIfNeeded()
                }
            }
        }
    }

    /// Leading and trailing page edges are separate values: the leading edge
    /// includes the rail / notch safe area, the trailing edge usually does
    /// not. Mirroring the leading value onto the trailing side (the old
    /// single-parameter form) truncated long shelf titles a rail-width early
    /// on iPad and padded the scroll end by the same amount.
    func updateHorizontalInset(_ horizontalInset: CGFloat, trailing trailingInset: CGFloat? = nil) {
        let clamped = max(PixAPLayoutTokens.pageSideInsetPhone, horizontalInset)
        let clampedTrailing = max(PixAPLayoutTokens.pageSideInsetPhone, trailingInset ?? horizontalInset)
        currentHorizontalInset = clamped
        currentTrailingInset = clampedTrailing
        avatarLeadingConstraint?.constant = clamped; textLeadingToEdgeConstraint?.constant = clamped
        textTrailingConstraint?.constant = -clampedTrailing; titleRowTrailingConstraint?.constant = -clampedTrailing
        if abs(collectionLayout.sectionInset.left - clamped) > 0.5
            || abs(collectionLayout.sectionInset.right - clampedTrailing) > 0.5 {
            collectionLayout.sectionInset = UIEdgeInsets(top: PixAPLayoutTokens.shelfRowTopInset, left: clamped, bottom: PixAPLayoutTokens.shelfRowBottomInset, right: clampedTrailing)
            collectionLayout.invalidateLayout()
        }
    }

    func cancelInFlightImageLoads() {
        headerTitleTranslationHandle?.cancel(); headerTitleTranslationHandle = nil
        headerSubtitleTranslationHandle?.cancel(); headerSubtitleTranslationHandle = nil
        for cell in collectionView.visibleCells { (cell as? ArtworkGridCell)?.cancelTranslation(); (cell as? InfuseNovelTileCell)?.cancelTranslation() }
    }
    func resetScrollPosition() { collectionView.setContentOffset(CGPoint(x: -collectionView.adjustedContentInset.left, y: 0), animated: false) }

    func prepareForReuse() {
        avatarGen += 1; headerTranslationGen += 1
        headerTitleTranslationHandle?.cancel(); headerTitleTranslationHandle = nil
        headerSubtitleTranslationHandle?.cancel(); headerSubtitleTranslationHandle = nil
        NativeArtworkImageLoader.shared.cancel(avatarToken); avatarToken = nil; avatarView.image = nil
        headerConfig = nil; items = []; hasMore = false; isLoadingMore = false
        onTapHeader = nil; onTapAvatar = nil; onTapAction = nil; onLongPressAction = nil
        onSelectArtwork = nil; onSelectNovel = nil; onToggleArtworkBookmark = nil; onPrivateArtworkBookmark = nil; onRequestMore = nil
        collectionView.reloadData(); resetScrollPosition()
    }

    /// Returns the live transition media container for native `.zoom` 一镜到底 dismissal/presentation.
    var avatarTransitionView: UIView { avatarView }
    var headerTransitionView: UIView { headerContainer }

    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = items.firstIndex(where: { $0.artworkItem?.id == id }) else { return nil }
        return (collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell)?.transitionImageView
    }

    func sourceNovelView(forNovelID id: Int) -> UIView? {
        guard let idx = items.firstIndex(where: {
            if case .novel(let n) = $0 { return n.id == id }
            return false
        }) else { return nil }
        return (collectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? InfuseNovelTileCell)?.transitionSourceView
    }

    func allArtworkItems() -> [ArtworkCardItem] {
        items.compactMap(\.artworkItem)
    }

    private func currentFeedConfig() -> FeedDisplayConfig {
        FeedDisplayConfig(
            columns: 2,
            pureImageMode: pureImageMode,
            showAIBadge: showAIBadge,
            nsfwMode: nsfwMode
        )
    }

    // MARK: - Hierarchy

    private func buildHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false

        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.backgroundColor = .clear
        addSubview(headerContainer)

        headerTapButton.translatesAutoresizingMaskIntoConstraints = false
        headerTapButton.backgroundColor = .clear
        headerTapButton.addTarget(self, action: #selector(handleHeaderTap), for: .touchUpInside)
        headerContainer.addSubview(headerTapButton)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = PixAPLayoutTokens.shelfAvatarSize / 2
        avatarView.layer.borderWidth = 0.5
        avatarView.layer.borderColor = UIColor.separator.withAlphaComponent(0.45).cgColor
        avatarView.backgroundColor = UIColor.secondarySystemFill
        avatarView.isUserInteractionEnabled = false
        headerContainer.addSubview(avatarView)

        avatarTapButton.translatesAutoresizingMaskIntoConstraints = false
        avatarTapButton.backgroundColor = .clear
        avatarTapButton.addTarget(self, action: #selector(handleAvatarTap), for: .touchUpInside)
        headerContainer.addSubview(avatarTapButton)

        titleLabel.font = .systemFont(ofSize: 16.5, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.isUserInteractionEnabled = false

        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .bold)
        )
        chevronView.tintColor = .tertiaryLabel
        chevronView.isUserInteractionEnabled = false
        chevronView.isHidden = true
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.isHidden = true
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)

        // Row 1: Name + inline `>` + inline Follow button (right after name, NOT pushed to far right)
        titleRowStack.axis = .horizontal
        titleRowStack.alignment = .center
        titleRowStack.spacing = 6
        titleRowStack.isUserInteractionEnabled = false
        titleRowStack.translatesAutoresizingMaskIntoConstraints = false
        titleRowStack.addArrangedSubview(titleLabel)
        titleRowStack.addArrangedSubview(chevronView)
        titleRowStack.setCustomSpacing(10, after: chevronView)
        titleRowStack.addArrangedSubview(actionButton)

        subtitleLabel.font = .systemFont(ofSize: 12.5, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true
        subtitleLabel.isUserInteractionEnabled = false

        textColumnStack.axis = .vertical
        textColumnStack.spacing = 3
        textColumnStack.alignment = .leading
        textColumnStack.isUserInteractionEnabled = false
        textColumnStack.translatesAutoresizingMaskIntoConstraints = false
        textColumnStack.addArrangedSubview(titleRowStack)
        textColumnStack.addArrangedSubview(subtitleLabel)
        headerContainer.addSubview(textColumnStack)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.clipsToBounds = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ArtworkGridCell.self, forCellWithReuseIdentifier: ArtworkGridCell.reuseIdentifier)
        collectionView.register(InfuseNovelTileCell.self, forCellWithReuseIdentifier: InfuseNovelTileCell.reuseID)
        collectionView.register(InfuseShelfLoadingCell.self, forCellWithReuseIdentifier: InfuseShelfLoadingCell.reuseID)
        addSubview(collectionView)

        let hHeight = headerContainer.heightAnchor.constraint(equalToConstant: Self.avatarHeaderHeight)
        headerHeightConstraint = hHeight

        let avatarW = avatarView.widthAnchor.constraint(equalToConstant: PixAPLayoutTokens.shelfAvatarSize)
        avatarWidthConstraint = avatarW
        let avatarLead = avatarView.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: currentHorizontalInset)
        avatarLeadingConstraint = avatarLead

        let leadAvatar = textColumnStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12)
        let leadEdge = textColumnStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: currentHorizontalInset)
        textLeadingToAvatarConstraint = leadAvatar
        textLeadingToEdgeConstraint = leadEdge
        leadEdge.isActive = false

        let trailText = textColumnStack.trailingAnchor.constraint(lessThanOrEqualTo: headerContainer.trailingAnchor, constant: -currentTrailingInset)
        textTrailingConstraint = trailText
        let trailTitleRow = titleRowStack.trailingAnchor.constraint(lessThanOrEqualTo: headerContainer.trailingAnchor, constant: -currentTrailingInset)
        titleRowTrailingConstraint = trailTitleRow

        let cvHeight = collectionView.heightAnchor.constraint(equalToConstant: tileSize.height + PixAPLayoutTokens.shelfRowTopInset + PixAPLayoutTokens.shelfRowBottomInset)
        collectionHeightConstraint = cvHeight

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: topAnchor), headerContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: trailingAnchor), hHeight,
            headerTapButton.topAnchor.constraint(equalTo: headerContainer.topAnchor), headerTapButton.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            headerTapButton.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor), headerTapButton.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            avatarLead, avatarView.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            avatarW, avatarView.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.shelfAvatarSize),
            avatarTapButton.topAnchor.constraint(equalTo: avatarView.topAnchor), avatarTapButton.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor),
            avatarTapButton.leadingAnchor.constraint(equalTo: avatarView.leadingAnchor), avatarTapButton.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor),
            leadAvatar, trailText, textColumnStack.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            trailTitleRow,
            collectionView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: PixAPLayoutTokens.shelfHeaderToCardsSpacing),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor), collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cvHeight, collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.avatarView.layer.borderColor = UIColor.separator.withAlphaComponent(0.45).cgColor
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if !actionButton.isHidden && actionButton.isUserInteractionEnabled {
            let ptInBtn = actionButton.convert(point, from: self)
            if actionButton.bounds.insetBy(dx: -8, dy: -8).contains(ptInBtn) { return actionButton }
        }
        if !avatarView.isHidden && onTapAvatar != nil {
            let ptInAvatar = avatarTapButton.convert(point, from: self)
            if avatarTapButton.bounds.insetBy(dx: -4, dy: -4).contains(ptInAvatar) { return avatarTapButton }
        }
        return super.hitTest(point, with: event)
    }

    private func applyHeader(_ config: InfuseShelfHeaderConfig) {
        let avatarChanged = headerConfig?.avatarURL != config.avatarURL || headerConfig?.avatarPath != config.avatarPath
        headerConfig = config

        let hasAvatar = config.hasAvatar
        headerHeightConstraint?.constant = hasAvatar ? Self.avatarHeaderHeight : Self.plainHeaderHeight
        titleLabel.font = hasAvatar
            ? .systemFont(ofSize: 16.5, weight: .bold)
            : .systemFont(ofSize: 17, weight: .bold)
        titleLabel.text = config.title
        subtitleLabel.text = config.subtitle
        subtitleLabel.isHidden = (config.subtitle?.isEmpty ?? true)
        triggerHeaderTranslations(for: config)

        avatarView.isHidden = !hasAvatar
        avatarWidthConstraint?.constant = hasAvatar ? PixAPLayoutTokens.shelfAvatarSize : 0
        textLeadingToAvatarConstraint?.isActive = hasAvatar
        textLeadingToEdgeConstraint?.isActive = !hasAvatar

        if hasAvatar && avatarChanged {
            avatarGen += 1; let gen = avatarGen
            NativeArtworkImageLoader.shared.cancel(avatarToken); avatarToken = nil
            if let cached = NativeArtworkImageLoader.shared.cachedImage(path: config.avatarPath, url: config.avatarURL, blurred: false, maxPixelDimension: 144) {
                avatarView.image = cached
            } else {
                avatarView.image = UIImage(systemName: "person.crop.circle.fill")
                avatarView.tintColor = .tertiaryLabel
                avatarToken = NativeArtworkImageLoader.shared.loadImage(
                    path: config.avatarPath, url: config.avatarURL, blurred: false, maxPixelDimension: 144, associatedView: avatarView
                ) { [weak self] img in
                    guard let self, self.avatarGen == gen, let img else { return }
                    self.avatarView.image = img
                }
            }
        } else if !hasAvatar {
            avatarGen += 1; NativeArtworkImageLoader.shared.cancel(avatarToken); avatarToken = nil; avatarView.image = nil
        }

        chevronView.isHidden = !config.showsChevron
        titleRowStack.setCustomSpacing(config.showsChevron ? 10 : 8, after: config.showsChevron ? chevronView : titleLabel)

        if let actionTitle = config.actionTitle, !actionTitle.isEmpty {
            var btnCfg = UIButton.Configuration.filled()
            btnCfg.cornerStyle = .capsule
            btnCfg.title = actionTitle
            let symCfg = UIImage.SymbolConfiguration(pointSize: 9.5, weight: .bold)
            btnCfg.image = UIImage(systemName: config.actionIsActive ? "checkmark" : "plus", withConfiguration: symCfg)
            btnCfg.imagePadding = 3.5
            btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 4.5, leading: 10, bottom: 4.5, trailing: 10)
            btnCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
                return out
            }
            let accent = tintColor ?? AppleThemeTokens.pixivBlue
            if config.actionIsActive {
                btnCfg.baseForegroundColor = .secondaryLabel
                btnCfg.baseBackgroundColor = UIColor.tertiarySystemFill
                btnCfg.background.strokeWidth = 0
            } else {
                btnCfg.baseForegroundColor = accent
                btnCfg.baseBackgroundColor = accent.withAlphaComponent(0.11)
                btnCfg.background.strokeColor = accent.withAlphaComponent(0.28)
                btnCfg.background.strokeWidth = 0.75
            }
            actionButton.configuration = btnCfg
            actionButton.isHidden = false
            updateActionLongPress(enabled: config.supportsPrivateLongPress)
        } else {
            actionButton.isHidden = true
            updateActionLongPress(enabled: false)
        }
    }

    private func triggerHeaderTranslations(for config: InfuseShelfHeaderConfig) {
        headerTranslationGen += 1; let gen = headerTranslationGen
        headerTitleTranslationHandle?.cancel(); headerTitleTranslationHandle = nil
        headerSubtitleTranslationHandle?.cancel(); headerSubtitleTranslationHandle = nil
        guard TranslationService.shared.canTranslate else {
            titleLabel.text = config.title; subtitleLabel.text = config.subtitle; return
        }
        if config.translatableTitle && !config.title.isEmpty {
            headerTitleTranslationHandle = TranslationService.shared.translate(text: config.title, priority: .normal, debounceMs: 180) { [weak self] result in
                guard let self, self.headerTranslationGen == gen else { return }
                if case .translated(let translated, _) = result, !translated.isEmpty { self.titleLabel.text = translated }
            }
        }
        if config.translatableSubtitle, let sub = config.subtitle, !sub.isEmpty {
            headerSubtitleTranslationHandle = TranslationService.shared.translate(text: sub, priority: .normal, debounceMs: 220) { [weak self] result in
                guard let self, self.headerTranslationGen == gen else { return }
                if case .translated(let translated, _) = result, !translated.isEmpty { self.subtitleLabel.text = translated }
            }
        }
    }

    private func updateActionLongPress(enabled: Bool) {
        if enabled {
            if actionLongPress == nil {
                let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleActionLongPress(_:)))
                lp.minimumPressDuration = 0.45
                actionButton.addGestureRecognizer(lp)
                actionLongPress = lp
            }
        } else if let lp = actionLongPress {
            actionButton.removeGestureRecognizer(lp)
            actionLongPress = nil
        }
    }

    @objc private func handleHeaderTap() { onTapHeader?() }
    @objc private func handleAvatarTap() { (onTapAvatar ?? onTapHeader)?() }

    @objc private func handleActionTap() {
        if PixAPHaptics.isEnabled { PixAPHaptics.impact(.light) }
        onTapAction?()
    }

    @objc private func handleActionLongPress(_ gr: UILongPressGestureRecognizer) {
        guard gr.state == .began else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.impact(.medium) }
        onLongPressAction?()
    }

    // MARK: - UICollectionViewDataSource & Delegate

    private var showsLoadingTail: Bool {
        hasMore && isLoadingMore && items.count < maxItems
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count + (showsLoadingTail ? 1 : 0)
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if indexPath.item >= items.count {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: InfuseShelfLoadingCell.reuseID, for: indexPath
            ) as! InfuseShelfLoadingCell
            cell.startAnimating()
            return cell
        }
        switch items[indexPath.item] {
        case .artwork(let item, let progress, let caption):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier, for: indexPath
            ) as! ArtworkGridCell
            cell.configure(
                with: item,
                config: currentFeedConfig(),
                hideAuthorName: hideCardAuthorName,
                displayTitle: caption,
                shelfProgress: progress,
                onToggleBookmark: { [weak self] in self?.onToggleArtworkBookmark?(item) },
                onPrivateBookmark: { [weak self] in self?.onPrivateArtworkBookmark?(item) }
            )
            return cell
        case .novel(let novel):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: InfuseNovelTileCell.reuseID, for: indexPath
            ) as! InfuseNovelTileCell
            cell.configure(item: novel, nsfwMode: nsfwMode, hideAuthorName: hideCardAuthorName, tileWidth: tileSize.width)
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard indexPath.item < items.count else { return CGSize(width: 44, height: tileSize.height) }
        if adaptiveAspectWidth, case .artwork(let art, _, let caption) = items[indexPath.item] {
            // 用户决策：画师推荐与追更横滑卡片与首页 `ArtworkGridCell` 对齐，并按作品真实横纵比例自适应宽度（固定高度）。
            // Footer height follows the same single/two-line rule the cell
            // itself applies (series caption when present), measured at the
            // *adapted* width the cell will actually render at — not the
            // nominal tile width. Footer and width depend on each other, so
            // solve the fixed point: try the compact footer first, and only
            // fall back to the two-line footer if the title still wraps at
            // the resulting width.
            let footerTitle = (caption?.isEmpty == false) ? caption! : art.title
            let w = max(1, art.width)
            let h = max(1, art.height)
            let ratio = CGFloat(w) / CGFloat(h)
            func adaptedWidth(footerH: CGFloat) -> CGFloat {
                let imageHeight = max(84, tileSize.height - footerH)
                return round(min(max(imageHeight * ratio, max(152, imageHeight * 0.80)), imageHeight * 1.56))
            }
            let compactFooterH = ArtworkGridCell.footerHeight(
                for: footerTitle, cardWidth: 100_000,
                pureImageMode: pureImageMode, hideAuthorName: hideCardAuthorName
            )
            let compactW = adaptedWidth(footerH: compactFooterH)
            let footerAtCompactW = ArtworkGridCell.footerHeight(
                for: footerTitle, cardWidth: compactW,
                pureImageMode: pureImageMode, hideAuthorName: hideCardAuthorName
            )
            if footerAtCompactW <= compactFooterH {
                return CGSize(width: compactW, height: tileSize.height)
            }
            let twoLineW = adaptedWidth(footerH: footerAtCompactW)
            return CGSize(width: twoLineW, height: tileSize.height)
        }
        return tileSize
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
        (cell as? InfuseNovelTileCell)?.ensureTranslationIfNeeded()
        guard hasMore, !isLoadingMore, items.count < maxItems else { return }
        if indexPath.item >= max(0, items.count - 2) {
            onRequestMore?()
        }
    }

    func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        (cell as? ArtworkGridCell)?.cancelTranslation()
        (cell as? InfuseNovelTileCell)?.cancelTranslation()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < items.count else { return }
        switch items[indexPath.item] {
        case .artwork(let item, _, _): onSelectArtwork?(item, indexPath.item)
        case .novel(let novel): onSelectNovel?(novel, indexPath.item)
        }
    }
}

// MARK: - Collection Cell Wrapper for Vertical Feeds

/// Drops an `InfuseHorizontalShelfView` directly into a vertical `UICollectionView`
/// (Home Artists, Home Continue Reading, Dynamic Feed Watchlist) with zero outer card chrome.
final class InfuseHorizontalShelfCollectionCell: UICollectionViewCell {
    static let reuseID = "InfuseHorizontalShelfCollectionCell"
    let shelfView = InfuseHorizontalShelfView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        clipsToBounds = false
        contentView.clipsToBounds = false
        shelfView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(shelfView)
        NSLayoutConstraint.activate([
            shelfView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PixAPLayoutTokens.shelfHostTopPadding),
            shelfView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shelfView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shelfView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -PixAPLayoutTokens.shelfHostBottomPadding),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        shelfView.prepareForReuse()
    }

    static func preferredHeight(tileHeight: CGFloat, hasAvatar: Bool = true) -> CGFloat {
        let headerH = hasAvatar ? InfuseHorizontalShelfView.avatarHeaderHeight : InfuseHorizontalShelfView.plainHeaderHeight
        return PixAPLayoutTokens.shelfHostTopPadding + headerH + PixAPLayoutTokens.shelfHeaderToCardsSpacing
            + PixAPLayoutTokens.shelfRowTopInset + tileHeight + PixAPLayoutTokens.shelfRowBottomInset
            + PixAPLayoutTokens.shelfHostBottomPadding
    }
}

// MARK: - Shared Novel Thumbnail Chrome & Horizontal Tile Cell

private final class InfuseShelfMediaThumbnailView: UIView {
    private let imageView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let badgeBlur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let badgeLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()

    private var progressFillWidth: NSLayoutConstraint?
    private var imageToken: UUID?
    private var loadGen: Int = 0
    private var representedID: Int?

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = UIColor.secondarySystemFill
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        addSubview(imageView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nsfwOverlay)

        // 视觉铁律：角标使用实时模糊 .systemUltraThinMaterialDark
        badgeBlur.translatesAutoresizingMaskIntoConstraints = false
        badgeBlur.layer.cornerRadius = 10
        badgeBlur.layer.cornerCurve = .continuous
        badgeBlur.clipsToBounds = true
        badgeBlur.isHidden = true
        addSubview(badgeBlur)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: PixAPLayoutTokens.badgeFontSize, weight: .semibold)
        badgeLabel.textColor = .white
        badgeBlur.contentView.addSubview(badgeLabel)

        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        progressTrack.isHidden = true
        addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = AppleThemeTokens.pixivBlue
        progressTrack.addSubview(progressFill)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor), imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor), imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            nsfwOverlay.topAnchor.constraint(equalTo: topAnchor), nsfwOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: trailingAnchor), nsfwOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            badgeBlur.topAnchor.constraint(equalTo: topAnchor, constant: PixAPLayoutTokens.badgeTopInset), badgeBlur.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -PixAPLayoutTokens.badgeTrailingInset),
            badgeLabel.topAnchor.constraint(equalTo: badgeBlur.contentView.topAnchor, constant: PixAPLayoutTokens.badgeVerticalPadding), badgeLabel.bottomAnchor.constraint(equalTo: badgeBlur.contentView.bottomAnchor, constant: -PixAPLayoutTokens.badgeVerticalPadding),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeBlur.contentView.leadingAnchor, constant: PixAPLayoutTokens.badgeHorizontalPadding), badgeLabel.trailingAnchor.constraint(equalTo: badgeBlur.contentView.trailingAnchor, constant: -PixAPLayoutTokens.badgeHorizontalPadding),
            progressTrack.leadingAnchor.constraint(equalTo: leadingAnchor), progressTrack.trailingAnchor.constraint(equalTo: trailingAnchor),
            progressTrack.bottomAnchor.constraint(equalTo: bottomAnchor), progressTrack.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.progressBarHeight),
            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor), progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Capsule badge, matching `ArtworkGridCell`'s badge pill exactly.
        let badgeH = badgeBlur.bounds.height
        if badgeH > 0, abs(badgeBlur.layer.cornerRadius - badgeH / 2) > 0.5 {
            badgeBlur.layer.cornerRadius = badgeH / 2
        }
    }

    deinit { NativeArtworkImageLoader.shared.cancel(imageToken) }

    func reset() {
        loadGen += 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        representedID = nil
        imageView.image = nil
        imageView.isHidden = false
        imageView.alpha = 1
        nsfwOverlay.reset()
        badgeBlur.isHidden = true
        progressTrack.isHidden = true
    }

    func configure(
        id: Int, path: String?, url: String?,
        effectiveOverlayMode: String, badgeText: String?, progress: Double?
    ) {
        representedID = id
        badgeLabel.text = badgeText
        badgeBlur.isHidden = (badgeText?.isEmpty ?? true)

        if let progress, progress > 0 {
            let clamped = CGFloat(min(max(progress, 0.04), 1.0))
            progressTrack.isHidden = false
            progressFillWidth?.isActive = false
            let w = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: clamped)
            progressFillWidth = w
            w.isActive = true
        } else {
            progressTrack.isHidden = true
        }

        loadGen += 1
        let gen = loadGen
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil

        let replaces = effectiveOverlayMode == "replace"
        let needsBlur = effectiveOverlayMode == "mask"
        imageView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveOverlayMode, seed: id)
        guard !replaces else {
            imageView.image = nil
            return
        }

        let maxDim: CGFloat = 512
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: path, url: url, blurred: needsBlur, maxPixelDimension: maxDim
        ) {
            imageView.setArtworkImage(cached, animated: false)
            return
        }
        imageView.image = nil
        imageView.alpha = 0
        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: path, url: url, blurred: needsBlur, maxPixelDimension: maxDim, associatedView: imageView
        ) { [weak self] img in
            guard let self, self.loadGen == gen, self.representedID == id, let img else { return }
            self.imageView.setArtworkImage(img, animated: true)
        }
    }
}

private final class InfuseNovelTileCell: UICollectionViewCell {
    static let reuseID = "InfuseNovelTileCell"

    private let mediaView = InfuseShelfMediaThumbnailView(cornerRadius: 0)
    private let infoContainer = UIView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private var infoHeightConstraint: NSLayoutConstraint!
    private var translationHandle: TranslationHandle?
    private var representedID: Int?
    private var representedTitle: String = ""
    private var representedIsR18: Bool = false
    private var hasResolvedTranslation = false
    private var hideAuthorName = false
    private var tileWidth: CGFloat = 0
    private var displayedTitle: String = ""

    var transitionSourceView: UIView { mediaView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.masksToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = PixAPLayoutTokens.cardShadowRadius
        layer.shadowOffset = CGSize(width: 0, height: PixAPLayoutTokens.cardShadowYOffset)

        contentView.backgroundColor = .pixapCardBackground
        contentView.layer.cornerRadius = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = PixAPLayoutTokens.cardBorderWidth
        contentView.clipsToBounds = true

        contentView.addSubview(mediaView)

        infoContainer.translatesAutoresizingMaskIntoConstraints = false
        infoContainer.backgroundColor = .pixapCardBackground
        infoContainer.clipsToBounds = true
        contentView.addSubview(infoContainer)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = ArtworkGridCell.titleFont
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        authorLabel.font = ArtworkGridCell.authorFont
        authorLabel.adjustsFontForContentSizeCategory = true
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(authorLabel)
        infoContainer.addSubview(textStack)

        infoHeightConstraint = infoContainer.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.cardFooterHeightTwoLineWithAuthor)
        NSLayoutConstraint.activate([
            mediaView.topAnchor.constraint(equalTo: contentView.topAnchor),
            mediaView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mediaView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mediaView.bottomAnchor.constraint(equalTo: infoContainer.topAnchor),

            infoContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            infoContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            infoContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            infoHeightConstraint,

            textStack.leadingAnchor.constraint(equalTo: infoContainer.leadingAnchor, constant: PixAPLayoutTokens.cardFooterTextLeadingInset),
            textStack.trailingAnchor.constraint(equalTo: infoContainer.trailingAnchor, constant: -PixAPLayoutTokens.cardFooterTextLeadingInset),
            textStack.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
        ])

        updateCardAppearance()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (self: Self, previousTraits) in
            self.updateCardAppearance()
            if self.traitCollection.preferredContentSizeCategory != previousTraits.preferredContentSizeCategory {
                self.titleLabel.font = ArtworkGridCell.titleFont
                self.authorLabel.font = ArtworkGridCell.authorFont
                self.updateFooterHeight()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Re-measure the footer against the real width (tile size can change
        // on rotation / split-view resize after `configure`), matching
        // `ArtworkGridCell` so reused cells never keep a stale-width footer.
        if bounds.width > 20, !displayedTitle.isEmpty {
            let measured = ArtworkGridCell.footerHeight(
                for: displayedTitle, cardWidth: bounds.width + 27,
                pureImageMode: false, hideAuthorName: hideAuthorName
            )
            if abs(infoHeightConstraint.constant - measured) > 0.5 {
                infoHeightConstraint.constant = measured
            }
        }
        let targetCornerRadius = PixAPLayoutTokens.cardCornerRadius(isPadLayout: UIDevice.current.isPadOrMac)
        if contentView.layer.cornerRadius != targetCornerRadius {
            contentView.layer.cornerRadius = targetCornerRadius
        }
    }

    deinit { translationHandle?.cancel() }

    private func updateCardAppearance() {
        let dark = traitCollection.userInterfaceStyle == .dark
        layer.shadowOpacity = dark ? 0 : PixAPLayoutTokens.cardShadowOpacityLight
        contentView.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cancelTranslation()
        representedID = nil
        representedTitle = ""
        representedIsR18 = false
        hasResolvedTranslation = false
        displayedTitle = ""
        mediaView.reset()
        titleLabel.text = nil
        authorLabel.text = nil
    }

    func cancelTranslation() {
        translationHandle?.cancel()
        translationHandle = nil
    }

    func ensureTranslationIfNeeded() {
        guard !hasResolvedTranslation, translationHandle == nil,
              let id = representedID, !representedTitle.isEmpty,
              TranslationService.shared.canTranslate else { return }
        let original = representedTitle
        let ctx = TranslationContext(artworkTitle: nil, knownTags: [], isR18: representedIsR18)
        translationHandle = TranslationService.shared.translate(
            text: original, priority: .normal, context: ctx, debounceMs: 220
        ) { [weak self] result in
            guard let self, self.representedID == id else { return }
            self.translationHandle = nil
            if case .translated(let translated, _) = result, !translated.isEmpty {
                self.hasResolvedTranslation = true
                self.displayedTitle = translated
                self.titleLabel.text = translated
                self.updateFooterHeight()
            }
        }
    }

    func configure(item: InfuseNovelShelfCard, nsfwMode: String, hideAuthorName: Bool = false, tileWidth: CGFloat = 0) {
        cancelTranslation()
        representedID = item.id
        representedTitle = item.title
        representedIsR18 = item.isNsfw
        hasResolvedTranslation = false
        self.hideAuthorName = hideAuthorName
        self.tileWidth = tileWidth
        displayedTitle = item.title
        titleLabel.text = item.title
        let showAuthor = !hideAuthorName && !item.authorName.isEmpty
        authorLabel.text = showAuthor ? item.authorName : nil
        authorLabel.isHidden = !showAuthor
        updateFooterHeight()
        mediaView.configure(
            id: item.id, path: item.coverPath, url: item.coverURL,
            effectiveOverlayMode: item.coverMaskMode ?? (item.isNsfw ? nsfwMode : "show"),
            badgeText: item.badgeText,
            progress: item.progress
        )
    }

    /// Same compact single/two-line footer rule as `ArtworkGridCell`, so manga
    /// and novel shelf cards share the cover/footer boundary behavior.
    /// `footerHeight` measures against `cardWidth - 45` (artwork title column
    /// beside the bookmark heart); the novel title column is `tileWidth - 18`
    /// (9pt insets, no heart), hence the +27 compensation.
    private func updateFooterHeight() {
        let width = tileWidth > 20 ? tileWidth : (bounds.width > 20 ? bounds.width : 168)
        infoHeightConstraint.constant = ArtworkGridCell.footerHeight(
            for: displayedTitle, cardWidth: width + 27,
            pureImageMode: false, hideAuthorName: hideAuthorName
        )
    }
}

private final class InfuseShelfLoadingCell: UICollectionViewCell {
    static let reuseID = "InfuseShelfLoadingCell"
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        spinner.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func startAnimating() { spinner.startAnimating() }
}
