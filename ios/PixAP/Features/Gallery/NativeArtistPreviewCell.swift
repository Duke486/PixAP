import PixAPCore
import UIKit

// MARK: - Shared Artist Preview Cell (reused by Search Results, QuickView & UserProfile)

// 用户决策：画师卡片必须保留顶部 3 张无缝 1:1 方图 + 底部 60pt 圆形头像栏的双层圆角卡片框架，并完整接入 NsfwStarMaskView 的 mask 与 replace 模式。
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
        #if targetEnvironment(macCatalyst)
        footerRow.backgroundColor = .clear
        for btn in thumbButtons {
            btn.backgroundColor = .clear
        }
        #endif
    }

    private var lastShadowBounds: CGRect = .zero
    private var lastFollowState: (followed: Bool, language: AppLanguage)?

    deinit {
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        for token in thumbTokens {
            NativeArtworkImageLoader.shared.cancel(token)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastShadowBounds, bounds.width > 0, bounds.height > 0 {
            lastShadowBounds = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 22).cgPath
        }
    }

    private func updateCardBorderAndShadow() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        layer.shadowOpacity = isDark ? 0.22 : 0.08
        if bounds.width > 0, bounds.height > 0, bounds != lastShadowBounds {
            lastShadowBounds = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 22).cgPath
        }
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

        outerCard.backgroundColor = .pixapCardBackground
        outerCard.layer.cornerRadius = 22
        outerCard.layer.cornerCurve = .continuous
        outerCard.layer.borderWidth = 0.75
        outerCard.clipsToBounds = true
        outerCard.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(outerCard)

        innerClipView.backgroundColor = .pixapCardBackground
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
            #if targetEnvironment(macCatalyst)
            btn.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleMacThumbHover(_:))))
            btn.addInteraction(UIPointerInteraction(delegate: self))
            #endif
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
        #if targetEnvironment(macCatalyst)
        footerRow.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleMacFooterHover(_:))))
        footerRow.addInteraction(UIPointerInteraction(delegate: self))
        outerCard.addInteraction(UIPointerInteraction(delegate: self))
        #endif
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

    func configure(with artist: UserPreviewItem, nsfwMode: String) {
        representedArtistID = artist.id
        currentIllusts = artist.illusts
        nameLabel.text = artist.name
        updateFollowButton(isFollowed: artist.isFollowed)

        generation += 1
        let gen = generation

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        if let cachedAvatar = NativeArtworkImageLoader.shared.cachedImage(
            path: artist.avatarPath,
            url: artist.avatarUrl,
            maxPixelDimension: 256
        ) {
            avatarView.image = cachedAvatar
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: artist.avatarPath,
                url: artist.avatarUrl,
                maxPixelDimension: 256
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

                // Exact 1:1 4-dimension content filter & NSFW handling parity with `ArtworkGridCell` (`show`, `mask`, `replace`).
                let effectiveMode = art.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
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
                    blurred: needsBlur,
                    maxPixelDimension: 512
                ) {
                    iv.setArtworkImage(cached, animated: false)
                } else {
                    iv.image = nil
                    iv.alpha = 0
                    thumbTokens[idx] = NativeArtworkImageLoader.shared.loadImage(
                        path: art.imagePath,
                        url: art.imageUrl,
                        blurred: needsBlur,
                        maxPixelDimension: 512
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

    func updateFollowed(_ isFollowed: Bool) {
        updateFollowButton(isFollowed: isFollowed)
    }

    private func updateFollowButton(isFollowed: Bool) {
        let lang = PixAPRuntime.shared.settings.language
        if let last = lastFollowState, last.followed == isFollowed, last.language == lang {
            return
        }
        lastFollowState = (isFollowed, lang)
        var cfg = isFollowed ? UIButton.Configuration.tinted() : UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.title = isFollowed
            ? PixAPL10n.text("followed", language: lang, fallback: "已关注")
            : PixAPL10n.text("follow", language: lang, fallback: "关注")
        cfg.contentInsets = PixAPLayoutTokens.followCapsuleContentInsets
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: PixAPLayoutTokens.followCapsuleFontSize, weight: .semibold)
            return out
        }
        followButton.configuration = cfg

        let publicAction = UIAction(
            title: isFollowed
                ? PixAPL10n.text("unfollow", language: lang, fallback: "取消关注")
                : PixAPL10n.text("public_follow", language: lang, fallback: "公开关注"),
            image: UIImage(systemName: isFollowed ? "person.badge.minus" : "person.badge.plus")
        ) { [weak self] _ in
            self?.onToggleFollow?()
        }
        let privateAction = UIAction(
            title: PixAPL10n.text("private_follow", language: lang, fallback: "悄悄关注"),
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
        PixAPHaptics.impact(.light)
        onToggleFollow?()
    }

    @objc private func handleThumbTap(_ sender: UIButton) {
        let idx = sender.tag
        guard idx < currentIllusts.count, idx < thumbImageViews.count else { return }
        onTapArtwork?(idx, thumbImageViews[idx])
    }

    #if targetEnvironment(macCatalyst)
    @objc private func handleMacThumbHover(_ gesture: UIHoverGestureRecognizer) {
        guard let btn = gesture.view as? UIButton else { return }
        let highlighted = btn.isEnabled && (gesture.state == .began || gesture.state == .changed)
        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            btn.backgroundColor = highlighted ? UIColor.white.withAlphaComponent(0.10) : .clear
        }
    }

    @objc private func handleMacFooterHover(_ gesture: UIHoverGestureRecognizer) {
        let highlighted = (gesture.state == .began || gesture.state == .changed)
        UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.footerRow.backgroundColor = highlighted ? UIColor.quaternarySystemFill : .clear
        }
    }
    #endif
}

#if targetEnvironment(macCatalyst)
extension NativeArtistPreviewCell: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        if let btn = interaction.view as? UIButton, !btn.isEnabled {
            return nil
        }
        if let targetView = interaction.view, targetView === outerCard {
            let params = UIPreviewParameters()
            params.visiblePath = UIBezierPath(
                roundedRect: outerCard.bounds,
                cornerRadius: outerCard.layer.cornerRadius
            )
            let preview = UITargetedPreview(view: outerCard, parameters: params)
            return UIPointerStyle(effect: .hover(preview, preferredTintMode: .none, prefersShadow: true, prefersScaledContent: false))
        }
        return UIPointerStyle(effect: .automatic(UITargetedPreview(view: interaction.view ?? contentView)))
    }
}
#endif
