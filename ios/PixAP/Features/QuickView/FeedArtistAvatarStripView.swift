import PixAPCore
import UIKit

/// Bilibili-style horizontal followed-artist avatar strip for 3.0 Dynamic Feed.
///
/// Design rules (confirmed by user):
/// - NO unread green dots.
/// - Ordered dynamically by newest work in the active media feed (illust vs novel separated),
///   falling back to cached history + following list via `FeedArtistCacheStore` when a single
///   author floods page 1.
/// - Per-device caps: up to 15 artists on iPhone, 25 on iPad.
/// - Trailing borderless 「全部关注」 button opening the full Following list.
// 用户决策：动态页顶部画师头像条不加绿点，按当前分栏新作最新排序（区分插画与小说，支持单画师刷屏缓存补齐），iPhone 最多 15 位、iPad 最多 25 位，末尾无边框「全部关注」按钮。
final class FeedArtistAvatarStripView: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    static let preferredHeight: CGFloat = 84

    private enum StripItem: Equatable {
        case allFeed
        case artist(CachedFeedArtist)
        case allFollowing
    }

    private let layout: UICollectionViewFlowLayout
    let collectionView: UICollectionView

    private var items: [StripItem] = [.allFeed, .allFollowing]
    private var selectedArtistId: Int?
    private var language: AppLanguage = PixAPRuntime.shared.settings.language
    private var activeCrossfadeSnapshot: UIView?
    private var crossfadeGen: UInt64 = 0

    var onSelectAllFeed: (() -> Void)?
    var onSelectArtist: ((CachedFeedArtist) -> Void)?
    var onOpenArtistProfile: ((CachedFeedArtist) -> Void)?
    var onTapAllFollowing: (() -> Void)?

    override init(frame: CGRect) {
        let fl = UICollectionViewFlowLayout()
        fl.scrollDirection = .horizontal
        fl.minimumLineSpacing = 4
        fl.minimumInteritemSpacing = 4
        fl.sectionInset = UIEdgeInsets(top: 2, left: PixAPLayoutTokens.pageSideInsetPhone, bottom: 2, right: PixAPLayoutTokens.pageSideInsetPhone)
        self.layout = fl
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: fl)
        super.init(frame: frame)
        buildHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.preferredHeight)
    }

    func updateHorizontalInset(_ leading: CGFloat, trailing: CGFloat? = nil) {
        let pad = max(PixAPLayoutTokens.pageSideInsetPhone, leading)
        let trailPad = max(PixAPLayoutTokens.pageSideInsetPhone, trailing ?? leading)
        if abs(layout.sectionInset.left - pad) > 0.5 || abs(layout.sectionInset.right - trailPad) > 0.5
            || abs(layout.sectionInset.top - 2) > 0.5 {
            layout.sectionInset = UIEdgeInsets(top: 2, left: pad, bottom: 2, right: trailPad)
            layout.invalidateLayout()
        }
    }

    func sourceAvatarView(forUserId userId: Int) -> UIView? {
        guard let idx = items.firstIndex(where: {
            if case .artist(let a) = $0 { return a.userId == userId }
            return false
        }) else { return nil }
        return collectionView.cellForItem(at: IndexPath(item: idx, section: 0))?.contentView
    }

    func configure(
        artists: [CachedFeedArtist],
        selectedArtistId: Int?,
        language: AppLanguage = PixAPRuntime.shared.settings.language,
        animated: Bool = true
    ) {
        self.language = language
        let nextItems: [StripItem] = [.allFeed] + artists.map { .artist($0) } + [.allFollowing]
        let listChanged = nextItems != items
        let selectionChanged = self.selectedArtistId != selectedArtistId
        let hadPopulatedItems = items.count > 2
        self.selectedArtistId = selectedArtistId
        guard listChanged || selectionChanged else { return }

        // 用户决策：动态页顶部画师头像条因切换作品类型或筛选器发生列表变化时，采用淡入淡出平滑过渡。
        if animated && listChanged && hadPopulatedItems && window != nil && !UIAccessibility.isReduceMotionEnabled {
            activeCrossfadeSnapshot?.layer.removeAllAnimations()
            activeCrossfadeSnapshot?.removeFromSuperview()
            activeCrossfadeSnapshot = nil
            collectionView.layer.removeAllAnimations()
            collectionView.alpha = 1
            let snapshot = collectionView.snapshotView(afterScreenUpdates: false)

            items = nextItems
            collectionView.reloadData()
            collectionView.layoutIfNeeded()

            if let snapshot {
                snapshot.frame = collectionView.frame
                snapshot.isUserInteractionEnabled = false
                addSubview(snapshot)
                activeCrossfadeSnapshot = snapshot
                crossfadeGen &+= 1
                let gen = crossfadeGen
                collectionView.alpha = 0
                UIView.animate(
                    withDuration: 0.28,
                    delay: 0,
                    options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]
                ) {
                    snapshot.alpha = 0
                    self.collectionView.alpha = 1
                } completion: { [weak self] _ in
                    snapshot.removeFromSuperview()
                    if let self, self.crossfadeGen == gen {
                        self.activeCrossfadeSnapshot = nil
                        self.collectionView.alpha = 1
                    }
                }
            }
        } else {
            items = nextItems
            collectionView.reloadData()
        }
    }

    private func buildHierarchy() {
        backgroundColor = .clear
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(AvatarStripCell.self, forCellWithReuseIdentifier: AvatarStripCell.reuseID)
        collectionView.register(AllFollowingBorderlessCell.self, forCellWithReuseIdentifier: AllFollowingBorderlessCell.reuseID)
        addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightAnchor.constraint(equalToConstant: Self.preferredHeight),
        ])
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { items.count }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        switch items[indexPath.item] {
        case .allFeed:
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AvatarStripCell.reuseID, for: indexPath) as! AvatarStripCell
            cell.configureAllFeed(
                title: PixAPL10n.text("feed_all_updates", language: language, fallback: "全部动态"),
                isSelected: selectedArtistId == nil
            )
            return cell

        case .artist(let artist):
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AvatarStripCell.reuseID, for: indexPath) as! AvatarStripCell
            cell.configureArtist(artist, isSelected: selectedArtistId == artist.userId)
            return cell

        case .allFollowing:
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: AllFollowingBorderlessCell.reuseID, for: indexPath
            ) as! AllFollowingBorderlessCell
            cell.configure(title: PixAPL10n.text("feed_all_following", language: language, fallback: "全部关注"))
            return cell
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        switch items[indexPath.item] {
        case .allFeed, .artist: return CGSize(width: 62, height: 80)
        case .allFollowing: return CGSize(width: 66, height: 80)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch items[indexPath.item] {
        case .allFeed:
            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
            onSelectAllFeed?()
        case .artist(let artist):
            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
            if selectedArtistId == artist.userId {
                onOpenArtistProfile?(artist)
            } else {
                onSelectArtist?(artist)
            }
        case .allFollowing:
            if PixAPHaptics.isEnabled { PixAPHaptics.impact(.light) }
            onTapAllFollowing?()
        }
    }
}

/// Collection cell wrapper so the avatar strip sits inside the vertical scroll view
/// and scrolls away naturally as the user scrolls down.
final class FeedArtistAvatarStripCollectionCell: UICollectionViewCell {
    static let reuseID = "FeedArtistAvatarStripCollectionCell"
    let stripView = FeedArtistAvatarStripView()
    private weak var hostedExternalStrip: FeedArtistAvatarStripView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        stripView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stripView)
        NSLayoutConstraint.activate([
            stripView.topAnchor.constraint(equalTo: contentView.topAnchor),
            stripView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stripView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stripView.heightAnchor.constraint(equalToConstant: FeedArtistAvatarStripView.preferredHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Hosts a persistent controller-owned `FeedArtistAvatarStripView` so outer `reloadData()`
    /// never destroys or cancels in-flight avatar cross-fade transitions.
    func host(_ externalStrip: FeedArtistAvatarStripView) {
        stripView.isHidden = true
        guard hostedExternalStrip !== externalStrip || externalStrip.superview !== contentView else { return }
        hostedExternalStrip = externalStrip
        externalStrip.removeFromSuperview()
        externalStrip.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(externalStrip)
        NSLayoutConstraint.activate([
            externalStrip.topAnchor.constraint(equalTo: contentView.topAnchor),
            externalStrip.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            externalStrip.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            externalStrip.heightAnchor.constraint(equalToConstant: FeedArtistAvatarStripView.preferredHeight),
        ])
    }
}

private final class AvatarStripCell: UICollectionViewCell {
    static let reuseID = "FeedAvatarStripItemCell"

    private let ringView = UIView()
    private let avatarView = UIImageView()
    private let symbolView = UIImageView()
    private let nameLabel = UILabel()
    private var imageToken: UUID?
    private var loadGen: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.layer.cornerRadius = 29
        ringView.clipsToBounds = true
        contentView.addSubview(ringView)

        avatarView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 26
        avatarView.backgroundColor = UIColor.secondarySystemFill
        ringView.addSubview(avatarView)

        symbolView.translatesAutoresizingMaskIntoConstraints = false
        symbolView.contentMode = .center
        symbolView.isHidden = true
        ringView.addSubview(symbolView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = .systemFont(ofSize: 11, weight: .medium)
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(nameLabel)

        NSLayoutConstraint.activate([
            ringView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            ringView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 58),
            ringView.heightAnchor.constraint(equalToConstant: 58),

            avatarView.centerXAnchor.constraint(equalTo: ringView.centerXAnchor),
            avatarView.centerYAnchor.constraint(equalTo: ringView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 52),
            avatarView.heightAnchor.constraint(equalToConstant: 52),

            symbolView.centerXAnchor.constraint(equalTo: ringView.centerXAnchor),
            symbolView.centerYAnchor.constraint(equalTo: ringView.centerYAnchor),

            nameLabel.topAnchor.constraint(equalTo: ringView.bottomAnchor, constant: 3),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit { NativeArtworkImageLoader.shared.cancel(imageToken) }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGen += 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        avatarView.image = nil
        avatarView.isHidden = false
        symbolView.isHidden = true
    }

    func configureAllFeed(title: String, isSelected: Bool) {
        loadGen += 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        let accent = tintColor ?? AppleThemeTokens.pixivBlue
        avatarView.isHidden = true
        symbolView.isHidden = false
        symbolView.image = UIImage(
            systemName: "person.2.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        )
        symbolView.tintColor = isSelected ? .white : .secondaryLabel
        ringView.backgroundColor = isSelected ? accent : UIColor.secondarySystemFill
        ringView.layer.borderWidth = 0
        nameLabel.text = title
        nameLabel.textColor = isSelected ? accent : .secondaryLabel
        nameLabel.font = .systemFont(ofSize: 11, weight: isSelected ? .semibold : .medium)
    }

    func configureArtist(_ artist: CachedFeedArtist, isSelected: Bool) {
        let accent = tintColor ?? AppleThemeTokens.pixivBlue
        symbolView.isHidden = true
        avatarView.isHidden = false
        ringView.backgroundColor = .clear
        ringView.layer.borderWidth = isSelected ? 2.2 : 1.0
        ringView.layer.borderColor = (isSelected ? accent : UIColor.separator.withAlphaComponent(0.35)).cgColor
        nameLabel.text = artist.name
        nameLabel.textColor = isSelected ? accent : .secondaryLabel
        nameLabel.font = .systemFont(ofSize: 11, weight: isSelected ? .semibold : .medium)

        loadGen += 1
        let gen = loadGen
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        let (path, url) = NativeCoreService.shared.resolveLocalOrRemote(artist.avatarURL)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: path, url: url, blurred: false, maxPixelDimension: 128) {
            avatarView.image = cached
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarView.tintColor = .tertiaryLabel
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: path, url: url, blurred: false, maxPixelDimension: 128, associatedView: avatarView
            ) { [weak self] img in
                guard let self, self.loadGen == gen, let img else { return }
                self.avatarView.image = img
            }
        }
    }
}

private final class AllFollowingBorderlessCell: UICollectionViewCell {
    static let reuseID = "AllFollowingBorderlessCell"

    private let iconView = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(
            systemName: "chevron.right.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        )
        iconView.tintColor = .secondaryLabel
        iconView.contentMode = .center
        contentView.addSubview(iconView)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.numberOfLines = 1
        contentView.addSubview(label)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36),

            label.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(title: String) {
        label.text = title
    }
}
