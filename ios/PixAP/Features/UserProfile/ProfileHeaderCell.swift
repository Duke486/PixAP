import PixAPCore
import UIKit

// MARK: - Profile Header Cell (Centered maxWidth = 720pt on iPad — #17)

private final class ProfileBioDetailButton: UIControl {
    let previewLabel = UILabel()
    let detailLabel = UILabel()
    let chevronView = UIImageView()
    private let stack = UIStackView()

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.55 : 1.0
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        previewLabel.font = .preferredFont(forTextStyle: .caption1)
        previewLabel.adjustsFontForContentSizeCategory = true
        previewLabel.textColor = .secondaryLabel
        previewLabel.numberOfLines = 1
        previewLabel.lineBreakMode = .byTruncatingTail
        previewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        previewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = .tintColor
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)
        detailLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevronView.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        )
        chevronView.tintColor = .tintColor
        chevronView.contentMode = .scaleAspectFit
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let trailingGroup = UIStackView(arrangedSubviews: [detailLabel, chevronView])
        trailingGroup.axis = .horizontal
        trailingGroup.alignment = .center
        trailingGroup.spacing = 2
        trailingGroup.isUserInteractionEnabled = false
        trailingGroup.setContentHuggingPriority(.required, for: .horizontal)
        trailingGroup.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 6
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(previewLabel)
        stack.addArrangedSubview(trailingGroup)
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

final class ProfileHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "ProfileHeaderCell"

    private static var cachedPreferredHeightKey: (isPad: Bool, category: UIContentSizeCategory)?
    private static var cachedPreferredHeightValue: CGFloat = 334

    static func preferredHeight(forWidth _: CGFloat = 0) -> CGFloat {
        let isPad = UIDevice.current.isPadOrMac
        let category = UIApplication.shared.preferredContentSizeCategory
        if let key = cachedPreferredHeightKey, key.isPad == isPad, key.category == category {
            return cachedPreferredHeightValue
        }
        let bannerHeight: CGFloat = isPad ? 172 : 154
        let nameFont = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 21, weight: .bold))
        let captionFont = UIFont.preferredFont(forTextStyle: .caption1)
        let bioDetailFont = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 12, weight: .medium))

        let nameHeight = ceil(nameFont.lineHeight)
        let statsHeight = max(22, ceil(captionFont.lineHeight) + 6)
        let bioHeight = max(24, ceil(max(captionFont.lineHeight, bioDetailFont.lineHeight)) + 4)

        let computed = 8 // banner top margin
            + bannerHeight
            + 39 // lower half of 78pt avatarContainer
            + 4 + nameHeight
            + 2 + statsHeight
            + 3 + bioHeight
            + 12 + 38 // primaryControl spacing + height
            + 8 // bottom breathing margin

        let minimumHeight: CGFloat = isPad ? 364 : 334
        let value = max(minimumHeight, computed)
        cachedPreferredHeightKey = (isPad, category)
        cachedPreferredHeightValue = value
        return value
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
    // 用户决策：画师详情以小字入口放在作者信息卡内，点击弹窗显示完整详情。
    private let bioDetailButton = ProfileBioDetailButton()
    private let addToListButton = UIButton(type: .system)
    private let followButton = UIButton(type: .system)

    // 铁律：必须使用单层真液态玻璃 LiquidGlassSegmentedControl，严禁退回平面灰底 UISegmentedControl 或双层玻璃套壳。
    // 用户决策：主 Tab 为「插画 / 漫画 / 小说 / 收藏」，消除二次嵌套胶囊。
    private let primaryControl = LiquidGlassSegmentedControl(
        items: [
            PixAPL10n.text("illust", language: PixAPRuntime.shared.settings.language, fallback: "插画"),
            PixAPL10n.text("manga", language: PixAPRuntime.shared.settings.language, fallback: "漫画"),
            PixAPL10n.text("novel", language: PixAPRuntime.shared.settings.language, fallback: "小说"),
            PixAPL10n.text("bookmark", language: PixAPRuntime.shared.settings.language, fallback: "收藏"),
        ]
    )

    private var bannerToken: UUID?
    private var avatarToken: UUID?
    private var onSelectPrimary: ((Int) -> Void)?
    private var onToggleFollow: (() -> Void)?
    private var onPrivateFollow: (() -> Void)?
    private var onTapFollowing: (() -> Void)?
    private var onTapDetail: (() -> Void)?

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
        bioPreviewText: String,
        primaryTab: Int,
        addToListMenu: UIMenu? = nil,
        onSelectPrimary: @escaping (Int) -> Void,
        onToggleFollow: @escaping () -> Void,
        onPrivateFollow: @escaping () -> Void,
        onTapFollowing: @escaping () -> Void,
        onTapDetail: @escaping () -> Void
    ) {
        self.onSelectPrimary = onSelectPrimary
        self.onToggleFollow = onToggleFollow
        self.onPrivateFollow = onPrivateFollow
        self.onTapFollowing = onTapFollowing
        self.onTapDetail = onTapDetail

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

        // Small-text bio preview + "详情 ›" inside the author info block
        let collapsedBio = bioPreviewText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        let fallbackPreviewParts = [
            profile.account.isEmpty ? nil : "@\(profile.account)",
            profile.region?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
        ].compactMap { $0 }
        let preview = !collapsedBio.isEmpty ? collapsedBio : fallbackPreviewParts.joined(separator: " · ")

        bioDetailButton.previewLabel.text = preview
        bioDetailButton.previewLabel.isHidden = preview.isEmpty
        let detailWord = preview.isEmpty
            ? PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
            : PixAPL10n.text("profile_tab_about", language: lang, fallback: "详情")
        bioDetailButton.detailLabel.text = detailWord
        bioDetailButton.accessibilityLabel = PixAPL10n.text("profile_detail_title", language: lang, fallback: "画师详情")
        bioDetailButton.accessibilityIdentifier = "profile-header-detail-button"

        let showAddToList = !profile.isMe && PixAPRuntime.shared.settings.subscriptionListsEnabled && addToListMenu != nil
        addToListButton.isHidden = !showAddToList
        if showAddToList {
            var addCfg = UIButton.Configuration.gray()
            addCfg.cornerStyle = .capsule
            addCfg.baseForegroundColor = .label
            addCfg.image = UIImage(
                systemName: "plus",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
            )
            addCfg.imagePlacement = .leading
            addCfg.imagePadding = 4
            addCfg.title = PixAPL10n.text("subscription_add_to_list_short", language: lang, fallback: "加入清单")
            addCfg.contentInsets = PixAPLayoutTokens.followCapsuleContentInsets
            addCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = .systemFont(ofSize: PixAPLayoutTokens.followCapsuleFontSize, weight: .semibold)
                return out
            }
            addToListButton.configuration = addCfg
            addToListButton.menu = addToListMenu
            addToListButton.showsMenuAsPrimaryAction = true
            addToListButton.accessibilityIdentifier = "profile-header-add-to-list-button"
        } else {
            addToListButton.menu = nil
        }

        followButton.isHidden = profile.isMe
        var followCfg: UIButton.Configuration
        if profile.isFollowed {
            followCfg = UIButton.Configuration.glass()
            followCfg.baseForegroundColor = .secondaryLabel
            followCfg.title = PixAPL10n.text("followed", language: lang, fallback: "已关注")
        } else {
            followCfg = UIButton.Configuration.prominentGlass()
            followCfg.baseBackgroundColor = .tintColor
            followCfg.baseForegroundColor = .white
            followCfg.title = PixAPL10n.text("follow", language: lang, fallback: "关注")
        }
        followCfg.cornerStyle = .capsule
        followCfg.contentInsets = PixAPLayoutTokens.followCapsuleContentInsets
        followCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: PixAPLayoutTokens.followCapsuleFontSize, weight: .semibold)
            return out
        }
        followButton.configuration = followCfg
        // 用户决策（书面批准）：画师主页关注按钮支持长按菜单进行悄悄关注（单点维持公开关注/取消关注）。
        if profile.isMe {
            followButton.menu = nil
        } else {
            let isFollowed = profile.isFollowed
            let publicAction = UIAction(
                title: isFollowed
                    ? PixAPL10n.text("unfollow", language: lang, fallback: "取消关注")
                    : PixAPL10n.text("public_follow", language: lang, fallback: "公开关注"),
                image: UIImage(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus"),
                attributes: isFollowed ? .destructive : []
            ) { [weak self] _ in
                self?.onToggleFollow?()
            }
            let privateAction = UIAction(
                title: PixAPL10n.text("profile_private_follow", language: lang, fallback: "悄悄关注"),
                image: UIImage(systemName: "lock")
            ) { [weak self] _ in
                self?.onPrivateFollow?()
            }
            followButton.menu = UIMenu(title: "", children: [publicAction, privateAction])
            followButton.showsMenuAsPrimaryAction = false
        }

        let primaryTitles = [
            PixAPL10n.text("illust", language: lang, fallback: "插画"),
            PixAPL10n.text("manga", language: lang, fallback: "漫画"),
            PixAPL10n.text("novel", language: lang, fallback: "小说"),
            PixAPL10n.text("bookmark", language: lang, fallback: "收藏"),
        ]
        if primaryControl.titles != primaryTitles {
            primaryControl.configure(titles: primaryTitles, selectedIndex: primaryTab)
        } else {
            primaryControl.setSelectedIndex(primaryTab, animated: false)
            primaryControl.setNeedsLayout()
        }

        NativeArtworkImageLoader.shared.cancel(bannerToken)
        bannerToken = nil
        if let cachedBanner = NativeArtworkImageLoader.shared.cachedImage(
            path: profile.bannerPath,
            url: profile.bannerUrl,
            maxPixelDimension: 1024
        ) {
            bannerImageView.setArtworkImage(cachedBanner, animated: false)
        } else {
            bannerImageView.image = nil
            bannerImageView.alpha = 0
            bannerToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.bannerPath,
                url: profile.bannerUrl,
                priority: true,
                maxPixelDimension: 1024
            ) { [weak self] img in
                guard let self, let img else { return }
                self.bannerImageView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        let avatarUrl = profile.avatarUrl.isEmpty ? nil : profile.avatarUrl
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: profile.avatarPath,
            url: avatarUrl,
            maxPixelDimension: 256
        ) {
            avatarImageView.setArtworkImage(cachedAvatar, animated: false)
        } else {
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: profile.avatarPath,
                url: avatarUrl,
                priority: true,
                maxPixelDimension: 256
            ) { [weak self] img in
                guard let self, let img else { return }
                self.avatarImageView.setArtworkImage(img, animated: true)
            }
        }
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
        bannerImageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bannerImageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        bannerImageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bannerImageView.setContentHuggingPriority(.defaultLow, for: .vertical)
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
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = .label
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        centeredColumn.addSubview(nameLabel)

        idLabel.font = .preferredFont(forTextStyle: .caption1)
        idLabel.adjustsFontForContentSizeCategory = true
        idLabel.textColor = .secondaryLabel
        idLabel.setContentHuggingPriority(.required, for: .horizontal)

        dot1Label.text = "·"
        dot1Label.font = .preferredFont(forTextStyle: .caption1)
        dot1Label.adjustsFontForContentSizeCategory = true
        dot1Label.textColor = .tertiaryLabel

        followingButton.addTarget(self, action: #selector(tapFollowing), for: .touchUpInside)
        followingButton.setContentHuggingPriority(.required, for: .horizontal)

        dot2Label.text = "·"
        dot2Label.font = .preferredFont(forTextStyle: .caption1)
        dot2Label.adjustsFontForContentSizeCategory = true
        dot2Label.textColor = .tertiaryLabel

        worksCountLabel.font = .preferredFont(forTextStyle: .caption1)
        worksCountLabel.adjustsFontForContentSizeCategory = true
        worksCountLabel.textColor = .secondaryLabel
        worksCountLabel.lineBreakMode = .byTruncatingTail
        worksCountLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statsStack.axis = .horizontal
        statsStack.alignment = .center
        statsStack.spacing = 6
        statsStack.translatesAutoresizingMaskIntoConstraints = false
        [idLabel, dot1Label, followingButton, dot2Label, worksCountLabel].forEach {
            statsStack.addArrangedSubview($0)
        }
        centeredColumn.addSubview(statsStack)

        bioDetailButton.translatesAutoresizingMaskIntoConstraints = false
        bioDetailButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bioDetailButton.addTarget(self, action: #selector(tapDetail), for: .touchUpInside)
        centeredColumn.addSubview(bioDetailButton)

        addToListButton.translatesAutoresizingMaskIntoConstraints = false
        addToListButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        addToListButton.setContentHuggingPriority(.required, for: .horizontal)
        centeredColumn.addSubview(addToListButton)

        followButton.translatesAutoresizingMaskIntoConstraints = false
        followButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        followButton.setContentHuggingPriority(.required, for: .horizontal)
        followButton.addTarget(self, action: #selector(tapFollow), for: .touchUpInside)
        centeredColumn.addSubview(followButton)

        primaryControl.preferredControlHeight = PixAPLayoutTokens.segmentHeightStandalone
        primaryControl.horizontalItemPadding = isPad ? 14 : 11
        primaryControl.apportionsSegmentWidthsByContent = true
        primaryControl.translatesAutoresizingMaskIntoConstraints = false
        primaryControl.addTarget(self, action: #selector(changedPrimary), for: .valueChanged)
        centeredColumn.addSubview(primaryControl)

        // Keep centeredColumn strictly bounded to contentView.width (required) and <= 720pt on iPad;
        // priority 999 ensures banner images / long bios can never expand centeredColumn past the screen width.
        let stretchWidth = centeredColumn.widthAnchor.constraint(equalTo: contentView.widthAnchor)
        stretchWidth.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            centeredColumn.topAnchor.constraint(equalTo: contentView.topAnchor),
            centeredColumn.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            centeredColumn.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            centeredColumn.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor),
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

            addToListButton.trailingAnchor.constraint(equalTo: followButton.leadingAnchor, constant: -8),
            addToListButton.centerYAnchor.constraint(equalTo: followButton.centerYAnchor),
            addToListButton.leadingAnchor.constraint(greaterThanOrEqualTo: avatarContainer.trailingAnchor, constant: 10),

            nameLabel.topAnchor.constraint(equalTo: avatarContainer.bottomAnchor, constant: 4),
            nameLabel.leadingAnchor.constraint(equalTo: centeredColumn.leadingAnchor, constant: 4),
            nameLabel.trailingAnchor.constraint(equalTo: centeredColumn.trailingAnchor, constant: -4),

            statsStack.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 2),
            statsStack.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            statsStack.trailingAnchor.constraint(lessThanOrEqualTo: nameLabel.trailingAnchor),
            statsStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),

            bioDetailButton.topAnchor.constraint(equalTo: statsStack.bottomAnchor, constant: 3),
            bioDetailButton.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            bioDetailButton.trailingAnchor.constraint(lessThanOrEqualTo: nameLabel.trailingAnchor),
            bioDetailButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),

            primaryControl.topAnchor.constraint(equalTo: bioDetailButton.bottomAnchor, constant: 12),
            primaryControl.centerXAnchor.constraint(equalTo: centeredColumn.centerXAnchor),
            primaryControl.widthAnchor.constraint(lessThanOrEqualTo: centeredColumn.widthAnchor),
            primaryControl.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.segmentHeightStandalone),
        ])
    }

    override func preferredLayoutAttributesFitting(
        _ layoutAttributes: UICollectionViewLayoutAttributes
    ) -> UICollectionViewLayoutAttributes {
        // WaterfallLayout supplies the exact deterministic frame for ProfileHeaderCell; bypass UIKit
        // auto self-sizing so banner images or bio updates never mutate cell width or invalidate layout mid-scroll.
        layoutAttributes
    }

    var swipeSegmentedControl: LiquidGlassSegmentedControl { primaryControl }

    func setSelectedPrimaryTab(_ index: Int, animated: Bool) {
        primaryControl.setSelectedIndex(index, animated: animated)
    }

    @objc private func tapFollow() {
        onToggleFollow?()
    }

    @objc private func tapFollowing() {
        onTapFollowing?()
    }

    @objc private func tapDetail() {
        onTapDetail?()
    }

    @objc private func changedPrimary() {
        onSelectPrimary?(primaryControl.selectedSegmentIndex)
    }
}

// MARK: - Profile Novel Cell

final class ProfileNovelCell: UICollectionViewCell {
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
    private let tagPillLabels: [UILabel] = (0..<3).map { _ in UILabel() }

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
        for pill in tagPillLabels {
            pill.text = nil
            pill.isHidden = true
        }
        tagsStack.isHidden = true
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
        tagsStack.isHidden = true
        for (idx, pill) in tagPillLabels.enumerated() {
            pill.font = .systemFont(ofSize: 11, weight: .medium)
            pill.textColor = .secondaryLabel
            pill.backgroundColor = .tertiarySystemFill
            pill.layer.cornerRadius = 8
            pill.layer.cornerCurve = .continuous
            pill.clipsToBounds = true
            pill.lineBreakMode = .byTruncatingTail
            pill.isHidden = true
            pill.setContentHuggingPriority(.required, for: .horizontal)
            pill.setContentCompressionResistancePriority(UILayoutPriority(750 - Float(idx)), for: .horizontal)
            pill.heightAnchor.constraint(equalToConstant: 20).isActive = true
            tagsStack.addArrangedSubview(pill)
        }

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

        let displayedTags = Array(novel.tags.prefix(tagPillLabels.count))
        for (idx, pill) in tagPillLabels.enumerated() {
            if idx < displayedTags.count {
                let tag = displayedTags[idx]
                let displayName = (tag.translatedName?.isEmpty == false) ? tag.translatedName! : tag.name
                pill.text = " #\(displayName) "
                pill.isHidden = false
            } else {
                pill.text = nil
                pill.isHidden = true
            }
        }
        tagsStack.isHidden = displayedTags.isEmpty

        let effectiveMode = (nsfwMode == "mask" || nsfwMode == "replace") ? nsfwMode : "show"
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

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
