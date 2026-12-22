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

    init(
        id: Int, title: String, authorName: String,
        coverURL: String? = nil, coverPath: String? = nil,
        progress: Double? = nil, badgeText: String? = nil, isNsfw: Bool = false
    ) {
        self.id = id; self.title = title; self.authorName = authorName
        self.coverURL = coverURL; self.coverPath = coverPath
        self.progress = progress; self.badgeText = badgeText; self.isNsfw = isNsfw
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

    init(
        title: String, subtitle: String? = nil,
        avatarURL: String? = nil, avatarPath: String? = nil,
        actionTitle: String? = nil, actionIsActive: Bool = false,
        showsChevron: Bool = false, supportsPrivateLongPress: Bool = false
    ) {
        self.title = title; self.subtitle = subtitle
        self.avatarURL = avatarURL; self.avatarPath = avatarPath
        self.actionTitle = actionTitle; self.actionIsActive = actionIsActive
        self.showsChevron = showsChevron; self.supportsPrivateLongPress = supportsPrivateLongPress
    }
}

// MARK: - Infuse-Style Cardless Horizontal Shelf View

// 用户决策：推荐画师、追更详情、小说/漫画「继续阅读」统一采用 Infuse 风格无边框横滑栏（非外框卡片）；
// 初始预载 3–4 张，横向滚动靠近末尾再按需继续加载至约 10 张，并完整支持 NsfwStarMaskView 与 `.zoom` 一镜到底。
@MainActor
final class InfuseHorizontalShelfView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    nonisolated static let defaultPreloadCount = 4
    nonisolated static let defaultMaxItems = 10

    private let headerContainer = UIView()
    private let headerTapButton = UIButton(type: .custom)
    private let avatarView = UIImageView()
    private let titleStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let chevronView = UIImageView()
    private let actionButton = UIButton(type: .system)
    private var actionLongPress: UILongPressGestureRecognizer?

    private let collectionLayout: UICollectionViewFlowLayout
    let collectionView: UICollectionView

    private var headerConfig: InfuseShelfHeaderConfig?
    private var items: [InfuseShelfMediaItem] = []
    private var tileSize = CGSize(width: 138, height: 186)
    private var adaptiveAspectWidth = false
    private var nsfwMode: String = "mask"
    private var showAIBadge: Bool = true
    private var hasMore: Bool = false
    private var isLoadingMore: Bool = false
    private var maxItems: Int = InfuseHorizontalShelfView.defaultMaxItems
    private var avatarToken: UUID?
    private var avatarGen: Int = 0
    private var collectionHeightConstraint: NSLayoutConstraint?
    private var avatarWidthConstraint: NSLayoutConstraint?
    private var titleLeadingToAvatarConstraint: NSLayoutConstraint?
    private var titleLeadingToEdgeConstraint: NSLayoutConstraint?

    var onTapHeader: (() -> Void)?
    var onTapAction: (() -> Void)?
    var onLongPressAction: (() -> Void)?
    var onSelectArtwork: ((ArtworkCardItem, Int) -> Void)?
    var onSelectNovel: ((InfuseNovelShelfCard, Int) -> Void)?
    var onRequestMore: (() -> Void)?

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 10
        layout.minimumInteritemSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        self.collectionLayout = layout
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        buildHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit { NativeArtworkImageLoader.shared.cancel(avatarToken) }

    func configure(
        header: InfuseShelfHeaderConfig,
        items newItems: [InfuseShelfMediaItem],
        tileSize newTileSize: CGSize = CGSize(width: 138, height: 186),
        adaptiveAspectWidth: Bool = false,
        nsfwMode: String = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue,
        showAIBadge: Bool = PixAPRuntime.shared.settings.feedAIBadge,
        hasMore: Bool = false,
        isLoadingMore: Bool = false,
        maxItems: Int = InfuseHorizontalShelfView.defaultMaxItems
    ) {
        self.nsfwMode = nsfwMode
        self.showAIBadge = showAIBadge
        self.hasMore = hasMore
        self.isLoadingMore = isLoadingMore
        self.maxItems = max(1, maxItems)
        let adaptiveChanged = self.adaptiveAspectWidth != adaptiveAspectWidth
        self.adaptiveAspectWidth = adaptiveAspectWidth

        if tileSize != newTileSize || adaptiveChanged {
            tileSize = newTileSize
            collectionHeightConstraint?.constant = newTileSize.height
            collectionLayout.invalidateLayout()
        }

        applyHeader(header)

        let bounded = Array(newItems.prefix(self.maxItems))
        let changed = bounded != items
        items = bounded
        if changed {
            collectionView.reloadData()
        } else {
            for cell in collectionView.visibleCells {
                if let artCell = cell as? InfuseArtworkTileCell,
                   let idx = collectionView.indexPath(for: cell),
                   idx.item < items.count,
                   case .artwork(let art, let progress, let caption) = items[idx.item] {
                    artCell.configure(item: art, progress: progress, caption: caption, nsfwMode: nsfwMode, showAIBadge: showAIBadge)
                }
            }
        }
    }

    func updateHorizontalInset(_ horizontalInset: CGFloat) {
        let clamped = max(12, horizontalInset)
        if abs(collectionLayout.sectionInset.left - clamped) > 0.5 {
            collectionLayout.sectionInset = UIEdgeInsets(top: 0, left: clamped, bottom: 0, right: clamped)
            collectionLayout.invalidateLayout()
        }
    }

    func resetScrollPosition() {
        collectionView.setContentOffset(CGPoint(x: -collectionView.adjustedContentInset.left, y: 0), animated: false)
    }

    func prepareForReuse() {
        avatarGen += 1
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        avatarView.image = nil
        headerConfig = nil
        items = []
        hasMore = false
        isLoadingMore = false
        onTapHeader = nil; onTapAction = nil; onLongPressAction = nil
        onSelectArtwork = nil; onSelectNovel = nil; onRequestMore = nil
        collectionView.reloadData()
        resetScrollPosition()
    }

    /// Returns the live transition media container for native `.zoom` 一镜到底 dismissal/presentation.
    func sourceImageView(forArtworkID id: Int) -> UIView? {
        guard let idx = items.firstIndex(where: { $0.artworkItem?.id == id }) else { return nil }
        let ip = IndexPath(item: idx, section: 0)
        return (collectionView.cellForItem(at: ip) as? InfuseArtworkTileCell)?.transitionImageView
    }

    func allArtworkItems() -> [ArtworkCardItem] {
        items.compactMap(\.artworkItem)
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
        avatarView.layer.cornerRadius = 17
        avatarView.backgroundColor = UIColor.secondarySystemFill
        avatarView.isUserInteractionEnabled = false
        headerContainer.addSubview(avatarView)

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .regular)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true

        titleStack.axis = .vertical
        titleStack.spacing = 1
        titleStack.alignment = .leading
        titleStack.isUserInteractionEnabled = false
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.addArrangedSubview(titleLabel)
        titleStack.addArrangedSubview(subtitleLabel)
        headerContainer.addSubview(titleStack)

        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        chevronView.tintColor = .tertiaryLabel
        chevronView.isUserInteractionEnabled = false
        chevronView.isHidden = true
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.addSubview(chevronView)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.isHidden = true
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)
        headerContainer.addSubview(actionButton)

        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.clipsToBounds = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(InfuseArtworkTileCell.self, forCellWithReuseIdentifier: InfuseArtworkTileCell.reuseID)
        collectionView.register(InfuseNovelTileCell.self, forCellWithReuseIdentifier: InfuseNovelTileCell.reuseID)
        collectionView.register(InfuseShelfLoadingCell.self, forCellWithReuseIdentifier: InfuseShelfLoadingCell.reuseID)
        addSubview(collectionView)

        let avatarW = avatarView.widthAnchor.constraint(equalToConstant: 34)
        avatarWidthConstraint = avatarW
        let leadAvatar = titleStack.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 10)
        let leadEdge = titleStack.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 16)
        titleLeadingToAvatarConstraint = leadAvatar
        titleLeadingToEdgeConstraint = leadEdge
        leadEdge.isActive = false

        let cvHeight = collectionView.heightAnchor.constraint(equalToConstant: tileSize.height)
        collectionHeightConstraint = cvHeight

        NSLayoutConstraint.activate([
            headerContainer.topAnchor.constraint(equalTo: topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            headerContainer.heightAnchor.constraint(equalToConstant: 42),

            headerTapButton.topAnchor.constraint(equalTo: headerContainer.topAnchor),
            headerTapButton.bottomAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            headerTapButton.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor),
            headerTapButton.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -8),

            avatarView.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 16),
            avatarView.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            avatarW,
            avatarView.heightAnchor.constraint(equalToConstant: 34),

            leadAvatar,
            titleStack.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -6),

            chevronView.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            chevronView.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -8),

            actionButton.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -16),
            actionButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),

            collectionView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor, constant: 6),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cvHeight,
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func applyHeader(_ config: InfuseShelfHeaderConfig) {
        let avatarChanged = headerConfig?.avatarURL != config.avatarURL || headerConfig?.avatarPath != config.avatarPath
        headerConfig = config

        titleLabel.text = config.title
        subtitleLabel.text = config.subtitle
        subtitleLabel.isHidden = (config.subtitle?.isEmpty ?? true)

        let hasAvatar = (config.avatarURL?.isEmpty == false) || (config.avatarPath?.isEmpty == false)
        avatarView.isHidden = !hasAvatar
        avatarWidthConstraint?.constant = hasAvatar ? 34 : 0
        titleLeadingToAvatarConstraint?.isActive = hasAvatar
        titleLeadingToEdgeConstraint?.isActive = !hasAvatar

        if hasAvatar && avatarChanged {
            avatarGen += 1
            let gen = avatarGen
            NativeArtworkImageLoader.shared.cancel(avatarToken)
            avatarToken = nil
            if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: config.avatarPath, url: config.avatarURL, blurred: false, maxPixelDimension: 128
            ) {
                avatarView.image = cached
            } else {
                avatarView.image = UIImage(systemName: "person.crop.circle.fill")
                avatarView.tintColor = .tertiaryLabel
                avatarToken = NativeArtworkImageLoader.shared.loadImage(
                    path: config.avatarPath, url: config.avatarURL,
                    blurred: false, maxPixelDimension: 128, associatedView: avatarView
                ) { [weak self] img in
                    guard let self, self.avatarGen == gen, let img else { return }
                    self.avatarView.image = img
                }
            }
        } else if !hasAvatar {
            avatarGen += 1
            NativeArtworkImageLoader.shared.cancel(avatarToken)
            avatarToken = nil
            avatarView.image = nil
        }

        chevronView.isHidden = !config.showsChevron

        if let actionTitle = config.actionTitle, !actionTitle.isEmpty {
            var btnCfg = UIButton.Configuration.tinted()
            btnCfg.cornerStyle = .capsule
            btnCfg.title = actionTitle
            btnCfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 11, bottom: 5, trailing: 11)
            btnCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
                return out
            }
            let accent = tintColor ?? AppleThemeTokens.pixivBlue
            btnCfg.baseForegroundColor = config.actionIsActive ? .secondaryLabel : accent
            btnCfg.baseBackgroundColor = config.actionIsActive ? UIColor.secondarySystemFill : accent.withAlphaComponent(0.14)
            actionButton.configuration = btnCfg
            actionButton.isHidden = false
            updateActionLongPress(enabled: config.supportsPrivateLongPress)
        } else {
            actionButton.isHidden = true
            updateActionLongPress(enabled: false)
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
                withReuseIdentifier: InfuseArtworkTileCell.reuseID, for: indexPath
            ) as! InfuseArtworkTileCell
            cell.configure(item: item, progress: progress, caption: caption, nsfwMode: nsfwMode, showAIBadge: showAIBadge)
            return cell
        case .novel(let novel):
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: InfuseNovelTileCell.reuseID, for: indexPath
            ) as! InfuseNovelTileCell
            cell.configure(item: novel, nsfwMode: nsfwMode)
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        guard indexPath.item < items.count else { return CGSize(width: 44, height: tileSize.height) }
        if adaptiveAspectWidth, case .artwork(let art, _, _) = items[indexPath.item] {
            // 用户决策：画师推荐横滑卡片按作品真实横纵比例自适应宽度（固定高度），避免横图/竖图被过度裁切。
            let imageHeight = max(64, tileSize.height - 22)
            let w = max(1, art.width)
            let h = max(1, art.height)
            let ratio = CGFloat(w) / CGFloat(h)
            let adaptedW = min(max(imageHeight * ratio, imageHeight * 0.62), imageHeight * 1.68)
            return CGSize(width: round(adaptedW), height: tileSize.height)
        }
        return tileSize
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard hasMore, !isLoadingMore, items.count < maxItems else { return }
        if indexPath.item >= max(0, items.count - 2) {
            onRequestMore?()
        }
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
/// (Home Artists, Home Continue Reading, Dynamic Feed Watchlist) with zero card chrome.
final class InfuseHorizontalShelfCollectionCell: UICollectionViewCell {
    static let reuseID = "InfuseHorizontalShelfCollectionCell"
    let shelfView = InfuseHorizontalShelfView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        shelfView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(shelfView)
        NSLayoutConstraint.activate([
            shelfView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            shelfView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shelfView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            shelfView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        shelfView.prepareForReuse()
    }

    static func preferredHeight(tileHeight: CGFloat) -> CGFloat { 64 + tileHeight }
}

// MARK: - Shared Thumbnail Chrome & Horizontal Tile Cells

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
        addSubview(imageView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        addSubview(nsfwOverlay)

        // 视觉铁律：角标使用实时模糊 .systemUltraThinMaterialDark
        badgeBlur.translatesAutoresizingMaskIntoConstraints = false
        badgeBlur.layer.cornerRadius = 8.5
        badgeBlur.layer.cornerCurve = .continuous
        badgeBlur.clipsToBounds = true
        badgeBlur.isHidden = true
        addSubview(badgeBlur)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = .systemFont(ofSize: 10.5, weight: .semibold)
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
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),

            badgeBlur.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            badgeBlur.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            badgeLabel.topAnchor.constraint(equalTo: badgeBlur.contentView.topAnchor, constant: 2.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeBlur.contentView.bottomAnchor, constant: -2.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeBlur.contentView.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeBlur.contentView.trailingAnchor, constant: -6),

            progressTrack.leadingAnchor.constraint(equalTo: leadingAnchor),
            progressTrack.trailingAnchor.constraint(equalTo: trailingAnchor),
            progressTrack.bottomAnchor.constraint(equalTo: bottomAnchor),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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

private final class InfuseArtworkTileCell: UICollectionViewCell {
    static let reuseID = "InfuseArtworkTileCell"

    private let mediaView = InfuseShelfMediaThumbnailView(cornerRadius: 12)
    private let titleLabel = UILabel()

    var transitionImageView: UIView { mediaView }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.addSubview(mediaView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            mediaView.topAnchor.constraint(equalTo: contentView.topAnchor),
            mediaView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mediaView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mediaView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -6),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            titleLabel.heightAnchor.constraint(equalToConstant: 18),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        mediaView.reset()
        titleLabel.text = nil
    }

    func configure(item: ArtworkCardItem, progress: Double?, caption: String?, nsfwMode: String, showAIBadge: Bool) {
        titleLabel.text = (caption?.isEmpty == false) ? caption : item.title
        var parts: [String] = []
        if item.isUgoira { parts.append("GIF") }
        if item.pageCount > 1 { parts.append("\(item.pageCount)") }
        if item.isAI && showAIBadge { parts.append("AI") }
        mediaView.configure(
            id: item.id, path: item.imagePath, url: item.imageUrl,
            effectiveOverlayMode: item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode),
            badgeText: parts.isEmpty ? nil : parts.joined(separator: " · "),
            progress: progress
        )
    }
}

private final class InfuseNovelTileCell: UICollectionViewCell {
    static let reuseID = "InfuseNovelTileCell"

    private let mediaView = InfuseShelfMediaThumbnailView(cornerRadius: 11)
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        contentView.addSubview(mediaView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 12.5, weight: .medium)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        authorLabel.translatesAutoresizingMaskIntoConstraints = false
        authorLabel.font = .systemFont(ofSize: 11, weight: .regular)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(authorLabel)

        NSLayoutConstraint.activate([
            mediaView.topAnchor.constraint(equalTo: contentView.topAnchor),
            mediaView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            mediaView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            mediaView.bottomAnchor.constraint(equalTo: titleLabel.topAnchor, constant: -6),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            titleLabel.bottomAnchor.constraint(equalTo: authorLabel.topAnchor, constant: -1),
            titleLabel.heightAnchor.constraint(equalToConstant: 16),

            authorLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            authorLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            authorLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            authorLabel.heightAnchor.constraint(equalToConstant: 14),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        mediaView.reset()
        titleLabel.text = nil
        authorLabel.text = nil
    }

    func configure(item: InfuseNovelShelfCard, nsfwMode: String) {
        titleLabel.text = item.title
        authorLabel.text = item.authorName
        authorLabel.isHidden = item.authorName.isEmpty
        mediaView.configure(
            id: item.id, path: item.coverPath, url: item.coverURL,
            effectiveOverlayMode: item.isNsfw ? nsfwMode : "show",
            badgeText: item.badgeText,
            progress: item.progress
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
