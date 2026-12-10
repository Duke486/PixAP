import SwiftUI
import PixAPCore
import UIKit

// MARK: - Shared Artist Preview Cell (reused by Search Results & QuickView)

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
        PixAPHaptics.impact(.light)
        onToggleFollow?()
    }

    @objc private func handleThumbTap(_ sender: UIButton) {
        let idx = sender.tag
        guard idx < currentIllusts.count, idx < thumbImageViews.count else { return }
        onTapArtwork?(idx, thumbImageViews[idx])
    }
}

// MARK: - Native Novel Search Result Cell

private final class NativeNovelSearchResultCell: UICollectionViewCell {
    static let reuseIdentifier = "NativeNovelSearchResultCell"
    static let preferredHeight: CGFloat = 142

    private let cardView = UIView()
    private let coverView = UIImageView()
    private let badgeStack = UIStackView()
    private let r18Badge = UILabel()
    private let aiBadge = UILabel()
    private let titleLabel = UILabel()
    private let bookmarkButton = UIButton(type: .system)
    private let authorRow = UIStackView()
    private let avatarView = UIImageView()
    private let authorLabel = UILabel()
    private let metaLabel = UILabel()
    private let tagsLabel = UILabel()

    private var coverToken: UUID?
    private var avatarToken: UUID?
    private var generation = 0

    var onToggleBookmark: (() -> Void)?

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
        NativeArtworkImageLoader.shared.cancel(avatarToken)
        avatarToken = nil
        coverView.image = nil
        avatarView.image = UIImage(systemName: "person.crop.circle.fill")
        onToggleBookmark = nil
    }

    private func updateBorder() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        cardView.layer.borderColor = UIColor.separator.withAlphaComponent(isDark ? 0.36 : 0.22).cgColor
    }

    private func buildView() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardView.backgroundColor = .pixapCardBackground
        cardView.layer.cornerRadius = 18
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 0.5
        cardView.clipsToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(cardView)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 12
        coverView.layer.cornerCurve = .continuous
        coverView.backgroundColor = .tertiarySystemFill
        coverView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(coverView)

        badgeStack.axis = .horizontal
        badgeStack.spacing = 3
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(badgeStack)

        r18Badge.text = "R-18"
        r18Badge.font = .systemFont(ofSize: 9, weight: .bold)
        r18Badge.textColor = .white
        r18Badge.textAlignment = .center
        r18Badge.backgroundColor = UIColor.systemRed.withAlphaComponent(0.88)
        r18Badge.layer.cornerRadius = 6
        r18Badge.clipsToBounds = true
        r18Badge.isHidden = true
        r18Badge.translatesAutoresizingMaskIntoConstraints = false

        aiBadge.text = "AI"
        aiBadge.font = .systemFont(ofSize: 9, weight: .bold)
        aiBadge.textColor = .white
        aiBadge.textAlignment = .center
        aiBadge.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        aiBadge.layer.cornerRadius = 6
        aiBadge.clipsToBounds = true
        aiBadge.isHidden = true
        aiBadge.translatesAutoresizingMaskIntoConstraints = false

        badgeStack.addArrangedSubview(r18Badge)
        badgeStack.addArrangedSubview(aiBadge)

        titleLabel.font = .systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(titleLabel)

        bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
        bookmarkButton.addTarget(self, action: #selector(handleBookmarkTap), for: .touchUpInside)
        cardView.addSubview(bookmarkButton)

        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.layer.cornerRadius = 9
        avatarView.tintColor = .tertiaryLabel
        avatarView.backgroundColor = .tertiarySystemFill
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        authorLabel.font = .systemFont(ofSize: 13, weight: .medium)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.translatesAutoresizingMaskIntoConstraints = false

        authorRow.axis = .horizontal
        authorRow.alignment = .center
        authorRow.spacing = 6
        authorRow.translatesAutoresizingMaskIntoConstraints = false
        authorRow.addArrangedSubview(avatarView)
        authorRow.addArrangedSubview(authorLabel)
        cardView.addSubview(authorRow)

        metaLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        metaLabel.textColor = .tertiaryLabel
        metaLabel.numberOfLines = 1
        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(metaLabel)

        tagsLabel.font = .systemFont(ofSize: 11, weight: .regular)
        tagsLabel.textColor = .secondaryLabel
        tagsLabel.numberOfLines = 1
        tagsLabel.lineBreakMode = .byTruncatingTail
        tagsLabel.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(tagsLabel)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            coverView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            coverView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            coverView.widthAnchor.constraint(equalToConstant: 82),
            coverView.heightAnchor.constraint(equalToConstant: 116),

            badgeStack.topAnchor.constraint(equalTo: coverView.topAnchor, constant: 5),
            badgeStack.leadingAnchor.constraint(equalTo: coverView.leadingAnchor, constant: 5),
            r18Badge.widthAnchor.constraint(equalToConstant: 32),
            r18Badge.heightAnchor.constraint(equalToConstant: 15),
            aiBadge.widthAnchor.constraint(equalToConstant: 20),
            aiBadge.heightAnchor.constraint(equalToConstant: 15),

            bookmarkButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            bookmarkButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 34),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: bookmarkButton.leadingAnchor, constant: -4),

            avatarView.widthAnchor.constraint(equalToConstant: 18),
            avatarView.heightAnchor.constraint(equalToConstant: 18),

            authorRow.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            authorRow.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            authorRow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            metaLabel.topAnchor.constraint(equalTo: authorRow.bottomAnchor, constant: 6),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            tagsLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 6),
            tagsLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            tagsLabel.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            tagsLabel.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -10),
        ])

        updateBorder()
    }

    func configure(with novel: PixivNovel) {
        titleLabel.text = novel.title
        authorLabel.text = novel.user.name
        r18Badge.isHidden = !novel.isR18
        aiBadge.isHidden = !novel.isAI

        let lang = PixAPRuntime.shared.settings.language
        let wordsText = "\(novel.textLength) \(PixAPL10n.text("novel_word_unit", language: lang, fallback: "字"))"
        let likesText = "♥ \(novel.totalBookmarks)"
        if novel.pageCount > 1 {
            let pagesText = "\(novel.pageCount) \(PixAPL10n.text("novel_page_unit", language: lang, fallback: "页"))"
            metaLabel.text = "\(wordsText)  \(likesText)  \(pagesText)"
        } else {
            metaLabel.text = "\(wordsText)  \(likesText)"
        }

        let showTranslated = TranslationService.shared.isFeatureAvailable
        let tagStrings = novel.tags.prefix(5).map { tag -> String in
            if showTranslated, let tr = tag.translatedName, !tr.isEmpty {
                return "#\(tr)"
            }
            return "#\(tag.name)"
        }
        tagsLabel.text = tagStrings.joined(separator: "  ")
        tagsLabel.isHidden = tagStrings.isEmpty

        let heartSymbol = novel.isBookmarked ? "heart.fill" : "heart"
        bookmarkButton.setImage(
            UIImage(systemName: heartSymbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)),
            for: .normal
        )
        bookmarkButton.tintColor = novel.isBookmarked ? .systemPink : .secondaryLabel

        generation += 1
        let gen = generation

        NativeArtworkImageLoader.shared.cancel(coverToken)
        let (covPath, covUrl) = NativeCoreService.shared.resolveLocalOrRemote(novel.imageUrls.medium)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: covPath, url: covUrl) {
            coverView.setArtworkImage(cached, animated: false)
        } else {
            coverView.image = nil
            coverView.alpha = 0
            coverToken = NativeArtworkImageLoader.shared.loadImage(path: covPath, url: covUrl) { [weak self] img in
                guard let self, self.generation == gen, let img else { return }
                self.coverView.setArtworkImage(img, animated: true)
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        let (avPath, avUrl) = NativeCoreService.shared.resolveLocalOrRemote(novel.user.profileImageUrls.medium)
        if let cachedAv = NativeArtworkImageLoader.shared.cachedImage(path: avPath, url: avUrl) {
            avatarView.image = cachedAv
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarToken = NativeArtworkImageLoader.shared.loadImage(path: avPath, url: avUrl) { [weak self] img in
                guard let self, self.generation == gen, let img else { return }
                self.avatarView.image = img
            }
        }
    }

    @objc private func handleBookmarkTap() {
        PixAPHaptics.impact(.light)
        onToggleBookmark?()
    }
}

// MARK: - Search Result Filter State

struct NativeSearchFilterState: Equatable {
    var sort: String = "date_desc"
    var searchTarget: String = "partial_match_for_tags"
    var ugoiraFilter: Int = 0 // 0=all, 1=only, 2=none
    var starValue: Int = 0 // Pixiv users入り tag suffix
    var minBookmarks: Int = 0 // Client-side numeric totalBookmarks threshold
    var datePreset: String = "none" // none, day1, week1, month1, month6, year1, custom
    var customStartDate: Date?
    var customEndDate: Date?
    var searchAIType: Int = 0 // 0=all (AI+human), 1=human only (hide AI), 2=AI only
    var rememberSelection: Bool = false
    var popularPreview: Bool = false

    static let starNumbers = [0, 100, 250, 500, 1000, 5000, 10000, 20000, 30000, 50000, 100000]
    static let minBookmarkNumbers = [0, 50, 100, 500, 1000, 5000, 10000]

    func sheetActiveFilterCount(includesUgoira: Bool) -> Int {
        var c = 0
        if searchTarget != "partial_match_for_tags" { c += 1 }
        if includesUgoira && ugoiraFilter != 0 { c += 1 }
        return c
    }

    func activeFilterCount(includesUgoira: Bool) -> Int {
        var c = sheetActiveFilterCount(includesUgoira: includesUgoira)
        if sort != "date_desc" || popularPreview { c += 1 }
        if searchAIType != 0 { c += 1 }
        if starValue > 0 { c += 1 }
        if minBookmarks > 0 { c += 1 }
        if datePreset != "none" { c += 1 }
        return c
    }

    var activeFilterCount: Int {
        activeFilterCount(includesUgoira: true)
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
        minBookmarks = 0
        datePreset = "none"
        customStartDate = nil
        customEndDate = nil
        searchAIType = 0
        popularPreview = false
    }
}

// MARK: - Passthrough Header Container

private final class SearchResultHeaderPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// 用户决策：搜索结果页顶部筛选胶囊栏超出屏幕宽度时必须支持流畅左右滑动（即使从按钮/下拉胶囊上起手拖拽也需取消控件跟踪并横向滚动）。
private final class SearchFilterScrollView: UIScrollView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isScrollEnabled = true
        isDirectionalLockEnabled = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        alwaysBounceVertical = false
        canCancelContentTouches = true
        delaysContentTouches = true
        contentInsetAdjustmentBehavior = .never
        clipsToBounds = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        true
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
    ArtworkZoomSourceProviding,
    UITextFieldDelegate
{
    private var queryWord: String
    private let sessionKey = UUID().uuidString

    var onEditQuery: ((String) -> Void)?

    // State
    private var selectedTab = 0 // 0 = Illust, 1 = Manga, 2 = Novel, 3 = Artist
    private var isPremium = false
    private var filterState = NativeSearchFilterState()

    private var illustArtworks: [ArtworkCardItem] = []
    private var illustNextUrl: String?
    private var isLoadingIllusts = false
    private var hasLoadedIllusts = false
    private var illustError: String?
    private var illustRequestToken = 0
    private var illustAutoFillRemaining = 1

    private var mangaArtworks: [ArtworkCardItem] = []
    private var mangaNextUrl: String?
    private var isLoadingManga = false
    private var hasLoadedManga = false
    private var mangaError: String?
    private var mangaRequestToken = 0
    private var mangaAutoFillRemaining = 1

    private var novels: [PixivNovel] = []
    private var novelsNextUrl: String?
    private var isLoadingNovels = false
    private var hasLoadedNovels = false
    private var novelsError: String?
    private var novelRequestToken = 0
    private var novelAutoFillRemaining = 1

    private var artists: [UserPreviewItem] = []
    private var artistsNextUrl: String?
    private var isLoadingArtists = false
    private var hasLoadedArtists = false
    private var artistsError: String?
    private var artistRequestToken = 0

    private var config = FeedDisplayConfig(columns: 2, pureImageMode: false, showAIBadge: true)
    private var pendingTranslationReload = false

    private weak var activePager: ArtworkPagerViewController?
    private var activeArtistZoomID: Int?

    // Header UI
    // 用户决策：搜索结果页取消独立收藏数门槛排（users入り 改回筛选选项），将「插画 / 漫画 / 小说 / 画师」领域切换内置到搜索框右侧作为下拉选单，顶部压缩为两行；
    // 向上滑动时除左上角返回按钮外，其余顶部控件均随页面内容向上滚走不再置顶；向下滑动超过半页时在右上角显示圆形液态玻璃回顶部按钮。
    private let scrollableHeaderContainer = SearchResultHeaderPassthroughView()
    private let queryGlass = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let queryIcon = UIImageView(image: UIImage(systemName: "magnifyingglass"))
    private let queryLabel = UILabel()
    private let queryButton = UIButton(type: .custom)
    private let domainDivider = UIView()
    private let domainMenuButton = UIButton(type: .system)

    // Pinned top corner Liquid Glass buttons (left: Back always pinned; right: Back-to-Top appears past half a page)
    private let backButton = UIButton(type: .system)
    private let scrollToTopButton = UIButton(type: .system)
    private var scrollToTopVisible = false

    // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手动逐字输入时不中途劫持。
    private var lastAutoNavigatedURL: String?
    private var lastAutoNavigatedAt: CFTimeInterval = 0
    private weak var standaloneEditAlert: UIAlertController?
    private weak var standaloneSearchField: UITextField?
    private var pendingStandalonePasteAutoJump = false
    private var lastLayoutSafeAreaInsets: UIEdgeInsets = .zero
    private var lastLayoutContainerWidth: CGFloat = 0

    private let filterScrollView = SearchFilterScrollView()
    private let filterStack = UIStackView()
    private var filterStackLeadingConstraint: NSLayoutConstraint?
    private var filterStackTrailingConstraint: NSLayoutConstraint?
    private let filterSheetButton = UIButton(type: .system)
    // 用户决策：搜索筛选栏中的「AI 作品筛选」采用紧凑的液态玻璃下拉胶囊（默认显示「含AI」，菜单顺序：全部（含AI）、只看手绘、只看AI），不占用三段切换条宽度。
    private let aiMenuButton = UIButton(type: .system)
    private let sortMenuButton = UIButton(type: .system)
    private let minBookmarksMenuButton = UIButton(type: .system)
    private let starMenuButton = UIButton(type: .system)
    private let dateMenuButton = UIButton(type: .system)
    private let resetButton = UIButton(type: .system)

    // Lists
    private let waterfallLayout = WaterfallLayout()
    private lazy var illustCollectionView = UICollectionView(frame: .zero, collectionViewLayout: waterfallLayout)
    private let illustRefresh = UIRefreshControl()

    private let novelLayout = UICollectionViewFlowLayout()
    private lazy var novelCollectionView = UICollectionView(frame: .zero, collectionViewLayout: novelLayout)
    private let novelRefresh = UIRefreshControl()

    private let artistLayout = UICollectionViewFlowLayout()
    private lazy var artistCollectionView = UICollectionView(frame: .zero, collectionViewLayout: artistLayout)
    private let artistRefresh = UIRefreshControl()

    private let loadingIndicator = UIActivityIndicatorView(style: .large)
    private let emptyStateStack = UIStackView()
    private let emptyLabel = UILabel()
    private let loadMoreEmptyButton = UIButton(type: .system)
    private let errorStateView = NativeErrorStateView()

    private var displayedArtworks: [ArtworkCardItem] {
        selectedTab == 1 ? mangaArtworks : illustArtworks
    }

    private var isPad: Bool {
        UIDevice.current.isPadOrMac && view.bounds.width >= 600
    }

    init(word: String) {
        self.queryWord = word.trimmingCharacters(in: .whitespacesAndNewlines)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Use init(word:)")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        view.accessibilityIdentifier = "native-search-result"
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()

        buildCollectionViews()
        buildHeader()
        buildStatusViews()
        updateDomainMenuAppearance()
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
        navigationController?.enableSystemEdgeSwipeBack()
        syncNsfwModeFromDefaults()
        if pendingTranslationReload {
            pendingTranslationReload = false
            illustCollectionView.reloadData()
            novelCollectionView.reloadData()
        }
    }

    private func syncNsfwModeFromDefaults() {
        let saved = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
        guard saved != config.effectiveNsfwMode else { return }
        config = FeedDisplayConfig(
            columns: config.columns,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: saved
        )
        illustCollectionView.reloadData()
        artistCollectionView.reloadData()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMetrics()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMetrics()
        updateFloatingChromeForActiveScrollView(animated: false)
    }

    @objc private func handleTranslationStateChanged() {
        guard isViewLoaded else { return }
        if view.window != nil {
            illustCollectionView.reloadData()
            novelCollectionView.reloadData()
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

        novelLayout.scrollDirection = .vertical
        novelLayout.minimumLineSpacing = 12
        novelLayout.minimumInteritemSpacing = 12
        novelCollectionView.backgroundColor = .clear
        novelCollectionView.alwaysBounceVertical = true
        novelCollectionView.keyboardDismissMode = .onDrag
        novelCollectionView.dataSource = self
        novelCollectionView.delegate = self
        novelCollectionView.register(
            NativeNovelSearchResultCell.self,
            forCellWithReuseIdentifier: NativeNovelSearchResultCell.reuseIdentifier
        )
        novelCollectionView.translatesAutoresizingMaskIntoConstraints = false
        novelRefresh.addTarget(self, action: #selector(handleNovelRefresh), for: .valueChanged)
        novelCollectionView.refreshControl = novelRefresh
        novelCollectionView.isHidden = true
        view.addSubview(novelCollectionView)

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

            novelCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            novelCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            novelCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            novelCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            artistCollectionView.topAnchor.constraint(equalTo: view.topAnchor),
            artistCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            artistCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            artistCollectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func buildHeader() {
        // Scrollable header container: query pill (with inline domain dropdown) + filter bar.
        // Scrolls naturally upward off-screen with the page; only the top-left Back button stays pinned.
        scrollableHeaderContainer.backgroundColor = .clear
        scrollableHeaderContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollableHeaderContainer)

        queryGlass.cornerConfiguration = .capsule()
        queryGlass.translatesAutoresizingMaskIntoConstraints = false
        scrollableHeaderContainer.addSubview(queryGlass)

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
        queryLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        queryLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        queryLabel.translatesAutoresizingMaskIntoConstraints = false

        queryButton.backgroundColor = .clear
        queryButton.translatesAutoresizingMaskIntoConstraints = false
        queryButton.addTarget(self, action: #selector(handleEditQuery), for: .touchUpInside)

        // 用户决策：将搜索领域（插画 / 漫画 / 小说 / 画师）放在搜索框内部右侧作为下拉选单，节约一行高度。
        domainDivider.backgroundColor = UIColor.separator.withAlphaComponent(0.35)
        domainDivider.isUserInteractionEnabled = false
        domainDivider.translatesAutoresizingMaskIntoConstraints = false

        domainMenuButton.showsMenuAsPrimaryAction = true
        domainMenuButton.accessibilityIdentifier = "search-domain-dropdown"
        domainMenuButton.setContentHuggingPriority(.required, for: .horizontal)
        domainMenuButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        domainMenuButton.translatesAutoresizingMaskIntoConstraints = false

        queryGlass.contentView.addSubview(queryIcon)
        queryGlass.contentView.addSubview(queryLabel)
        queryGlass.contentView.addSubview(queryButton)
        queryGlass.contentView.addSubview(domainDivider)
        queryGlass.contentView.addSubview(domainMenuButton)

        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollableHeaderContainer.addSubview(filterScrollView)

        filterStack.axis = .horizontal
        filterStack.alignment = .center
        filterStack.spacing = 7
        filterStack.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.addSubview(filterStack)

        filterSheetButton.addTarget(self, action: #selector(handleOpenFilterSheet), for: .touchUpInside)
        aiMenuButton.showsMenuAsPrimaryAction = true
        aiMenuButton.accessibilityIdentifier = "search-ai-filter-button"
        sortMenuButton.showsMenuAsPrimaryAction = true
        minBookmarksMenuButton.showsMenuAsPrimaryAction = true
        starMenuButton.showsMenuAsPrimaryAction = true
        dateMenuButton.showsMenuAsPrimaryAction = true
        resetButton.addTarget(self, action: #selector(handleResetFilters), for: .touchUpInside)

        for btn in [filterSheetButton, aiMenuButton, sortMenuButton, minBookmarksMenuButton, starMenuButton, dateMenuButton, resetButton] {
            btn.translatesAutoresizingMaskIntoConstraints = false
            // Prevent UIStackView's `UISV-text-width-disambiguation` (priority 951-955) inside
            // an unbounded horizontal UIScrollView from equalizing every pill to the widest sibling.
            btn.setContentHuggingPriority(.required, for: .horizontal)
            btn.setContentCompressionResistancePriority(.required, for: .horizontal)
            btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
            filterStack.addArrangedSubview(btn)
        }

        // Fixed top-left Back button (stays pinned when scrolling)
        let lang = PixAPRuntime.shared.settings.language
        configureCircleGlassButton(
            backButton,
            symbol: "chevron.backward",
            label: PixAPL10n.text("back", language: lang, fallback: "返回")
        )
        backButton.addTarget(self, action: #selector(handleBack), for: .touchUpInside)
        view.addSubview(backButton)

        // 用户决策：右上角新增圆形液态玻璃回顶部按钮，向下滑动超过半页后显示，点击平滑回到顶部。
        configureCircleGlassButton(
            scrollToTopButton,
            symbol: "chevron.up",
            label: PixAPL10n.text("back_to_top", language: lang, fallback: "返回顶部")
        )
        scrollToTopButton.accessibilityIdentifier = "search-scroll-to-top"
        scrollToTopButton.alpha = 0
        scrollToTopButton.isHidden = true
        scrollToTopButton.addTarget(self, action: #selector(handleScrollToTop), for: .touchUpInside)
        view.addSubview(scrollToTopButton)

        let safe = view.safeAreaLayoutGuide
        let stackLeading = filterStack.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor, constant: 12)
        let stackTrailing = filterStack.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor, constant: -12)
        filterStackLeadingConstraint = stackLeading
        filterStackTrailingConstraint = stackTrailing

        NSLayoutConstraint.activate([
            backButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            backButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 12),
            backButton.widthAnchor.constraint(equalToConstant: 40),
            backButton.heightAnchor.constraint(equalToConstant: 40),

            scrollToTopButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            scrollToTopButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -12),
            scrollToTopButton.widthAnchor.constraint(equalToConstant: 40),
            scrollToTopButton.heightAnchor.constraint(equalToConstant: 40),

            scrollableHeaderContainer.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            scrollableHeaderContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollableHeaderContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            queryGlass.topAnchor.constraint(equalTo: scrollableHeaderContainer.topAnchor),
            queryGlass.leadingAnchor.constraint(equalTo: scrollableHeaderContainer.safeAreaLayoutGuide.leadingAnchor, constant: 60),
            queryGlass.trailingAnchor.constraint(equalTo: scrollableHeaderContainer.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            queryGlass.heightAnchor.constraint(equalToConstant: 40),

            queryIcon.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor, constant: 12),
            queryIcon.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            queryIcon.widthAnchor.constraint(equalToConstant: 15),
            queryIcon.heightAnchor.constraint(equalToConstant: 15),

            queryLabel.leadingAnchor.constraint(equalTo: queryIcon.trailingAnchor, constant: 6),
            queryLabel.trailingAnchor.constraint(equalTo: domainDivider.leadingAnchor, constant: -8),
            queryLabel.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),

            queryButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            queryButton.leadingAnchor.constraint(equalTo: queryGlass.contentView.leadingAnchor),
            queryButton.trailingAnchor.constraint(equalTo: domainDivider.leadingAnchor),
            queryButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            domainDivider.trailingAnchor.constraint(equalTo: domainMenuButton.leadingAnchor, constant: -2),
            domainDivider.centerYAnchor.constraint(equalTo: queryGlass.contentView.centerYAnchor),
            domainDivider.widthAnchor.constraint(equalToConstant: 0.5),
            domainDivider.heightAnchor.constraint(equalToConstant: 18),

            domainMenuButton.trailingAnchor.constraint(equalTo: queryGlass.contentView.trailingAnchor, constant: -4),
            domainMenuButton.topAnchor.constraint(equalTo: queryGlass.contentView.topAnchor),
            domainMenuButton.bottomAnchor.constraint(equalTo: queryGlass.contentView.bottomAnchor),

            filterScrollView.topAnchor.constraint(equalTo: queryGlass.bottomAnchor, constant: 8),
            filterScrollView.leadingAnchor.constraint(equalTo: scrollableHeaderContainer.leadingAnchor),
            filterScrollView.trailingAnchor.constraint(equalTo: scrollableHeaderContainer.trailingAnchor),
            filterScrollView.heightAnchor.constraint(equalToConstant: 36),
            filterScrollView.bottomAnchor.constraint(equalTo: scrollableHeaderContainer.bottomAnchor),

            filterStack.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterStack.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            stackLeading,
            stackTrailing,
            filterStack.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),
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
        button.accessibilityLabel = label
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func buildStatusViews() {
        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(loadingIndicator)

        emptyStateStack.axis = .vertical
        emptyStateStack.alignment = .center
        emptyStateStack.spacing = 14
        emptyStateStack.isHidden = true
        emptyStateStack.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = .preferredFont(forTextStyle: .callout)
        emptyLabel.textColor = .secondaryLabel
        emptyLabel.textAlignment = .center
        emptyLabel.numberOfLines = 0
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        let lang = PixAPRuntime.shared.settings.language
        var loadMoreCfg = UIButton.Configuration.prominentGlass()
        loadMoreCfg.cornerStyle = .capsule
        loadMoreCfg.image = UIImage(
            systemName: "arrow.down.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        loadMoreCfg.imagePadding = 6
        loadMoreCfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 20)
        loadMoreCfg.title = PixAPL10n.text("search_load_next_page", language: lang, fallback: "继续查找下一页")
        loadMoreCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14.5, weight: .semibold)
            return out
        }
        loadMoreEmptyButton.configuration = loadMoreCfg
        loadMoreEmptyButton.applyLiquidGlassButtonStyle()
        loadMoreEmptyButton.accessibilityIdentifier = "search-empty-load-next-page"
        loadMoreEmptyButton.isHidden = true
        loadMoreEmptyButton.addTarget(self, action: #selector(handleLoadNextPageFromEmptyState), for: .touchUpInside)
        loadMoreEmptyButton.translatesAutoresizingMaskIntoConstraints = false

        emptyStateStack.addArrangedSubview(emptyLabel)
        emptyStateStack.addArrangedSubview(loadMoreEmptyButton)
        view.addSubview(emptyStateStack)

        view.addSubview(errorStateView)

        NSLayoutConstraint.activate([
            loadingIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            loadingIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor),

            emptyStateStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateStack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            emptyStateStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),

            errorStateView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 96),
            errorStateView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            errorStateView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            errorStateView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    private func applyLayoutMetrics() {
        let pad = isPad
        let side: CGFloat = pad ? 16 : 12
        let safe = view.safeAreaInsets
        let targetFilterLeading = safe.left + side
        if let leading = filterStackLeadingConstraint, abs(leading.constant - targetFilterLeading) > 0.5 {
            leading.constant = targetFilterLeading
        }
        let targetFilterTrailing = -(safe.right + side)
        if let trailing = filterStackTrailingConstraint, abs(trailing.constant - targetFilterTrailing) > 0.5 {
            trailing.constant = targetFilterTrailing
        }

        let wfSpacing: CGFloat = pad ? 14 : 10
        let wfInset = illustCollectionView.adjustedContentInset
        let wfLeft = side + max(0, safe.left - wfInset.left)
        let wfRight = side + max(0, safe.right - wfInset.right) + wfInset.left + wfInset.right
        let targetWaterfallInsets = UIEdgeInsets(top: 10, left: wfLeft, bottom: 20, right: wfRight)
        if waterfallLayout.columnSpacing != wfSpacing
            || waterfallLayout.rowSpacing != wfSpacing
            || waterfallLayout.sectionInsets != targetWaterfallInsets {
            waterfallLayout.columnSpacing = wfSpacing
            waterfallLayout.rowSpacing = wfSpacing
            waterfallLayout.sectionInsets = targetWaterfallInsets
            waterfallLayout.invalidateLayout()
        }

        let topChromeWithFilters: CGFloat = 94
        let topChromeNoFilters: CGFloat = 50
        applyTopInset(topChromeWithFilters, to: illustCollectionView)
        applyTopInset(topChromeWithFilters, to: novelCollectionView)
        applyTopInset(topChromeNoFilters, to: artistCollectionView)

        let novelAdjusted = novelCollectionView.adjustedContentInset
        let targetNovelInset = UIEdgeInsets(
            top: 10,
            left: side + max(0, safe.left - novelAdjusted.left),
            bottom: 20,
            right: side + max(0, safe.right - novelAdjusted.right)
        )
        let artistAdjusted = artistCollectionView.adjustedContentInset
        let targetArtistInset = UIEdgeInsets(
            top: 10,
            left: side + max(0, safe.left - artistAdjusted.left),
            bottom: 20,
            right: side + max(0, safe.right - artistAdjusted.right)
        )
        let geometryChanged = lastLayoutSafeAreaInsets != safe || abs(lastLayoutContainerWidth - view.bounds.width) > 0.5
        if novelLayout.sectionInset != targetNovelInset || geometryChanged {
            novelLayout.sectionInset = targetNovelInset
            novelLayout.invalidateLayout()
        }
        if artistLayout.sectionInset != targetArtistInset || geometryChanged {
            artistLayout.sectionInset = targetArtistInset
            artistLayout.invalidateLayout()
        }
        lastLayoutSafeAreaInsets = safe
        lastLayoutContainerWidth = view.bounds.width
    }

    private func applyTopInset(_ targetTop: CGFloat, to scrollView: UIScrollView) {
        guard abs(scrollView.contentInset.top - targetTop) > 0.5 else { return }
        let oldAdjustedTop = scrollView.adjustedContentInset.top
        let wasAtTop = abs(scrollView.contentOffset.y + oldAdjustedTop) < 8
            || (!scrollView.isDragging && !scrollView.isDecelerating && abs(scrollView.contentOffset.y) < 1)
        scrollView.contentInset.top = targetTop
        scrollView.verticalScrollIndicatorInsets.top = targetTop
        if wasAtTop {
            scrollView.contentOffset = CGPoint(x: 0, y: -scrollView.adjustedContentInset.top)
        }
    }

    private var activeScrollView: UIScrollView {
        switch selectedTab {
        case 2: return novelCollectionView
        case 3: return artistCollectionView
        default: return illustCollectionView
        }
    }

    private func updateFloatingChromeForActiveScrollView(animated: Bool) {
        let scrollView = activeScrollView
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let clampedUp = max(0, scrolled)
        let headerHeight: CGFloat = selectedTab == 3 ? 40 : max(84, scrollableHeaderContainer.bounds.height)
        let maxTravel = view.safeAreaInsets.top + headerHeight + 20
        let translateY = -min(clampedUp, maxTravel)
        let fadeStart = headerHeight * 0.35
        let fadeSpan = max(1, headerHeight * 0.70)
        let headerAlpha = max(0, min(1, 1 - max(0, clampedUp - fadeStart) / fadeSpan))

        scrollableHeaderContainer.transform = CGAffineTransform(translationX: 0, y: translateY)
        scrollableHeaderContainer.alpha = headerAlpha
        scrollableHeaderContainer.isUserInteractionEnabled = headerAlpha > 0.15

        // 用户决策：向下滑动超过半页时，右上角显示回顶部按钮。
        let halfPage = max(240, scrollView.bounds.height * 0.5)
        setScrollToTopButtonVisible(scrolled > halfPage, animated: animated)
    }

    private func setScrollToTopButtonVisible(_ visible: Bool, animated: Bool) {
        guard visible != scrollToTopVisible else { return }
        scrollToTopVisible = visible
        if visible {
            scrollToTopButton.isHidden = false
            if animated && !UIAccessibility.isReduceMotionEnabled {
                scrollToTopButton.alpha = 0
                scrollToTopButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                UIView.animate(springDuration: 0.28, bounce: 0.14) {
                    self.scrollToTopButton.alpha = 1
                    self.scrollToTopButton.transform = .identity
                }
            } else {
                scrollToTopButton.alpha = 1
                scrollToTopButton.transform = .identity
            }
        } else {
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.scrollToTopButton.alpha = 0
                    self.scrollToTopButton.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
                } completion: { _ in
                    if !self.scrollToTopVisible {
                        self.scrollToTopButton.isHidden = true
                    }
                }
            } else {
                scrollToTopButton.alpha = 0
                scrollToTopButton.transform = .identity
                scrollToTopButton.isHidden = true
            }
        }
    }

    // MARK: - Domain Dropdown & Filter UI

    private func domainTitle(for index: Int, language: AppLanguage) -> String {
        switch index {
        case 1: return PixAPL10n.text("manga", language: language, fallback: "漫画")
        case 2: return PixAPL10n.text("novel", language: language, fallback: "小说")
        case 3: return PixAPL10n.text("painter", language: language, fallback: "画师")
        default: return PixAPL10n.text("illust", language: language, fallback: "插画")
        }
    }

    private func updateDomainMenuAppearance() {
        let lang = PixAPRuntime.shared.settings.language
        var cfg = UIButton.Configuration.plain()
        cfg.title = domainTitle(for: selectedTab, language: lang)
        cfg.image = UIImage(
            systemName: "chevron.up.chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        )
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 4
        // 用户决策：搜索框最右侧的搜索类型切换按钮使用主题色文字与图标，与搜索词条形成清晰层级区分。
        cfg.baseForegroundColor = .tintColor
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13.5, weight: .semibold)
            return out
        }
        domainMenuButton.configuration = cfg
        domainMenuButton.menu = buildDomainMenu(language: lang)
    }

    private func buildDomainMenu(language: AppLanguage) -> UIMenu {
        let entries: [(Int, String, String)] = [
            (0, domainTitle(for: 0, language: language), "photo"),
            (1, domainTitle(for: 1, language: language), "book.pages"),
            (2, domainTitle(for: 2, language: language), "text.book.closed"),
            (3, domainTitle(for: 3, language: language), "person.2"),
        ]
        let actions = entries.map { index, title, symbol in
            UIAction(
                title: title,
                image: UIImage(systemName: symbol),
                state: selectedTab == index ? .on : .off
            ) { [weak self] _ in
                self?.selectSearchDomain(index)
            }
        }
        let menuTitle = PixAPL10n.text("search_domain_menu_title", language: language, fallback: "搜索范围")
        return UIMenu(title: menuTitle, children: actions)
    }

    private func makePillConfig(title: String, symbol: String?, active: Bool) -> UIButton.Configuration {
        var cfg = active ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
        cfg.buttonSize = .small
        cfg.cornerStyle = .capsule
        cfg.title = title
        cfg.titleLineBreakMode = .byTruncatingTail
        if let symbol {
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
            )
            cfg.imagePadding = 4
        }
        if active {
            cfg.baseBackgroundColor = view.tintColor
            cfg.baseForegroundColor = .white
        } else {
            cfg.baseForegroundColor = .label
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 12.5, weight: .medium)
            return out
        }
        return cfg
    }

    private func sortDisplayTitle(_ key: String) -> String {
        let lang = PixAPRuntime.shared.settings.language
        if filterState.popularPreview {
            switch lang {
            case .enUS: return "Popular Preview"
            case .ja: return "人気プレビュー"
            case .ko: return "인기 미리보기"
            case .zhTW: return "熱門預覽"
            case .zhCN: return "热门预览"
            }
        }
        switch (key, lang) {
        case ("date_asc", .enUS): return "Oldest"
        case ("date_asc", .ja): return "古い順"
        case ("date_asc", .ko): return "오래된순"
        case ("date_asc", .zhTW): return "由舊到新"
        case ("date_asc", .zhCN): return "从旧到新"
        case ("estimated", .enUS): return "Est. Popular"
        case ("estimated", .ja): return "人気推定"
        case ("estimated", .ko): return "인기 추정"
        case ("estimated", .zhTW): return "熱度估算"
        case ("estimated", .zhCN): return "热度估算"
        case ("popular_desc", .enUS): return "Popular"
        case ("popular_desc", .ja): return "人気順"
        case ("popular_desc", .ko): return "인기순"
        case ("popular_desc", .zhTW): return "按熱度"
        case ("popular_desc", .zhCN): return "按热度"
        case ("popular_male_desc", .enUS): return "Male Popular"
        case ("popular_male_desc", .ja): return "男性人気"
        case ("popular_male_desc", .ko): return "남성 인기"
        case ("popular_male_desc", .zhTW): return "男性熱門"
        case ("popular_male_desc", .zhCN): return "男性热门"
        case ("popular_female_desc", .enUS): return "Female Popular"
        case ("popular_female_desc", .ja): return "女性人気"
        case ("popular_female_desc", .ko): return "여성 인기"
        case ("popular_female_desc", .zhTW): return "女性熱門"
        case ("popular_female_desc", .zhCN): return "女性热门"
        case (_, .enUS): return "Newest"
        case (_, .ja): return "新着順"
        case (_, .ko): return "최신순"
        case (_, .zhTW): return "最新"
        case (_, .zhCN): return "最新"
        }
    }

    private func datePresetTitle(_ key: String) -> String {
        let lang = PixAPRuntime.shared.settings.language
        switch (key, lang) {
        case ("day1", .enUS): return "24 Hours"
        case ("day1", .ja): return "24時間"
        case ("day1", .ko): return "24시간"
        case ("day1", .zhTW): return "24小時"
        case ("day1", .zhCN): return "24小时"
        case ("week1", .enUS): return "Past Week"
        case ("week1", .ja): return "1週間"
        case ("week1", .ko): return "1주일"
        case ("week1", .zhTW): return "1週內"
        case ("week1", .zhCN): return "1周内"
        case ("month1", .enUS): return "Past Month"
        case ("month1", .ja): return "1ヶ月"
        case ("month1", .ko): return "1개월"
        case ("month1", .zhTW): return "1個月內"
        case ("month1", .zhCN): return "1个月内"
        case ("month6", .enUS): return "6 Months"
        case ("month6", .ja): return "半年以内"
        case ("month6", .ko): return "6개월"
        case ("month6", .zhTW): return "半年內"
        case ("month6", .zhCN): return "半年内"
        case ("year1", .enUS): return "Past Year"
        case ("year1", .ja): return "1年以内"
        case ("year1", .ko): return "1년"
        case ("year1", .zhTW): return "1年內"
        case ("year1", .zhCN): return "1年内"
        case ("custom", .enUS): return "Custom Date"
        case ("custom", .ja): return "期間指定"
        case ("custom", .ko): return "직접 지정"
        case ("custom", .zhTW): return "自訂日期"
        case ("custom", .zhCN): return "自定义日期"
        case (_, .enUS): return "Any Time"
        case (_, .ja): return "期間指定なし"
        case (_, .ko): return "전체 기간"
        case (_, .zhTW): return "時間不限"
        case (_, .zhCN): return "时间不限"
        }
    }

    private func updateFilterPillsAppearance() {
        let lang = PixAPRuntime.shared.settings.language
        let includesUgoira = (selectedTab == 0)
        let sheetCount = filterState.sheetActiveFilterCount(includesUgoira: includesUgoira)
        let totalActiveCount = filterState.activeFilterCount(includesUgoira: includesUgoira)

        filterSheetButton.isHidden = false
        starMenuButton.isHidden = false

        let filterBaseTitle = PixAPL10n.text("filter", language: lang, fallback: "筛选")
        filterSheetButton.configuration = makePillConfig(
            title: sheetCount > 0 ? "\(filterBaseTitle) (\(sheetCount))" : filterBaseTitle,
            symbol: "slider.horizontal.3",
            active: sheetCount > 0
        )
        filterSheetButton.applyLiquidGlassButtonStyle()

        let aiActive = filterState.searchAIType != 0
        aiMenuButton.configuration = makePillConfig(
            title: aiFilterCapsuleTitle(filterState.searchAIType, language: lang),
            symbol: "sparkles",
            active: aiActive
        )
        aiMenuButton.applyLiquidGlassButtonStyle()
        aiMenuButton.menu = buildAIFilterMenu(language: lang)

        let sortActive = filterState.sort != "date_desc" || filterState.popularPreview
        sortMenuButton.configuration = makePillConfig(
            title: sortDisplayTitle(filterState.sort),
            symbol: "arrow.up.arrow.down",
            active: sortActive
        )
        sortMenuButton.applyLiquidGlassButtonStyle()
        sortMenuButton.menu = buildSortMenu()

        let minBookmarksActive = filterState.minBookmarks > 0
        let minBookmarksDefault = PixAPL10n.text("min_bookmarks_filter", language: lang, fallback: "最低收藏")
        minBookmarksMenuButton.configuration = makePillConfig(
            title: minBookmarksActive ? "≥ \(filterState.minBookmarks)" : minBookmarksDefault,
            symbol: "heart.circle",
            active: minBookmarksActive
        )
        minBookmarksMenuButton.applyLiquidGlassButtonStyle()
        minBookmarksMenuButton.menu = buildMinBookmarksMenu()

        // 用户决策：搜索筛选胶囊使用「人气标签」展示，下拉菜单标题与选项保留完整 `users入り` 标注。
        let starActive = filterState.starValue > 0
        starMenuButton.configuration = makePillConfig(
            title: starPillTitle(for: filterState.starValue, language: lang),
            symbol: "tag",
            active: starActive
        )
        starMenuButton.applyLiquidGlassButtonStyle()
        starMenuButton.menu = buildStarMenu()

        let dateActive = filterState.datePreset != "none"
        dateMenuButton.configuration = makePillConfig(
            title: datePresetTitle(filterState.datePreset),
            symbol: "calendar",
            active: dateActive
        )
        dateMenuButton.applyLiquidGlassButtonStyle()
        dateMenuButton.menu = buildDateMenu()

        var resetCfg = makePillConfig(
            title: PixAPL10n.text("reset", language: lang, fallback: "重置"),
            symbol: "arrow.counterclockwise",
            active: false
        )
        resetCfg.baseForegroundColor = .secondaryLabel
        resetButton.configuration = resetCfg
        resetButton.applyLiquidGlassButtonStyle()
        resetButton.isHidden = totalActiveCount == 0
        filterScrollView.setNeedsLayout()
    }

    private func normalizeSortForCurrentTab() {
        guard selectedTab == 2 else { return }
        if filterState.popularPreview {
            filterState.popularPreview = false
        }
        switch filterState.sort {
        case "date_desc", "date_asc":
            break
        case "popular_desc":
            if !isPremium {
                filterState.sort = "date_desc"
            }
        case "popular_male_desc", "popular_female_desc":
            filterState.sort = isPremium ? "popular_desc" : "date_desc"
        default:
            filterState.sort = "date_desc"
        }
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
        ]
        if selectedTab == 2 {
            // Novel search API only supports date_desc, date_asc, and (for premium) popular_desc.
            if isPremium {
                actions.append(UIAction(
                    title: "按热度排序",
                    state: (!filterState.popularPreview && filterState.sort == "popular_desc") ? .on : .off
                ) { [weak self] _ in
                    self?.applyQuickFilter { $0.sort = "popular_desc"; $0.popularPreview = false }
                })
            }
            return UIMenu(title: "排序方式", children: actions)
        }
        actions.append(UIAction(
            title: "热度估算（免会员）",
            state: (!filterState.popularPreview && filterState.sort == "estimated") ? .on : .off
        ) { [weak self] _ in
            self?.applyQuickFilter { $0.sort = "estimated"; $0.popularPreview = false }
        })
        actions.append(UIAction(
            title: isPremium ? "按热度排序" : "热门预览（非会员）",
            state: (filterState.popularPreview || filterState.sort == "popular_desc") ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            if self.isPremium {
                self.applyQuickFilter { $0.sort = "popular_desc"; $0.popularPreview = false }
            } else {
                self.applyQuickFilter { $0.popularPreview = true }
            }
        })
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

    private func buildMinBookmarksMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let unlimited = PixAPL10n.text("filter_unlimited", language: lang, fallback: "默认不限")
        let actions = NativeSearchFilterState.minBookmarkNumbers.map { num in
            UIAction(
                title: num == 0 ? unlimited : "≥ \(num)",
                state: filterState.minBookmarks == num ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.minBookmarks = num; $0.popularPreview = false }
            }
        }
        let menuTitle = PixAPL10n.text("min_bookmarks_filter_title", language: lang, fallback: "最低收藏数（客户端筛选）")
        return UIMenu(title: menuTitle, children: actions)
    }

    private func starPillTitle(for value: Int, language: AppLanguage) -> String {
        guard value > 0 else {
            return PixAPL10n.text("users_iri_tag_filter", language: language, fallback: "人气标签")
        }
        switch language {
        case .zhCN:
            return (value >= 10_000 && value % 10_000 == 0) ? "人气 \(value / 10_000)万+" : "人气 \(value)+"
        case .zhTW:
            return (value >= 10_000 && value % 10_000 == 0) ? "人氣 \(value / 10_000)萬+" : "人氣 \(value)+"
        case .enUS:
            return (value >= 10_000 && value % 1_000 == 0) ? "\(value / 1_000)k+ Tag" : "\(value)+ Tag"
        case .ko:
            return (value >= 10_000 && value % 10_000 == 0) ? "인기 \(value / 10_000)만+" : "인기 \(value)+"
        case .ja:
            return "\(value) users入り"
        }
    }

    private func buildStarMenu() -> UIMenu {
        let lang = PixAPRuntime.shared.settings.language
        let unlimited = PixAPL10n.text("filter_unlimited", language: lang, fallback: "默认不限")
        let actions = NativeSearchFilterState.starNumbers.map { num in
            UIAction(
                title: num == 0 ? unlimited : "\(num) users入り",
                state: filterState.starValue == num ? .on : .off
            ) { [weak self] _ in
                self?.applyQuickFilter { $0.starValue = num; $0.popularPreview = false }
            }
        }
        let menuTitle = PixAPL10n.text(
            "users_iri_tag_filter_menu_title",
            language: lang,
            fallback: "人气标签（users入り）"
        )
        return UIMenu(title: menuTitle, children: actions)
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

    // 用户决策：AI 筛选胶囊默认显示「含AI」，展开下拉菜单顺序为：全部（含AI）、只看手绘、只看AI。
    private func aiFilterCapsuleTitle(_ value: Int, language: AppLanguage) -> String {
        switch value {
        case 1:
            return PixAPL10n.text("search_ai_human_only", language: language, fallback: "只看手绘")
        case 2:
            return PixAPL10n.text("search_ai_only", language: language, fallback: "只看AI")
        default:
            return PixAPL10n.text("search_ai_capsule_all", language: language, fallback: "含AI")
        }
    }

    private func buildAIFilterMenu(language: AppLanguage) -> UIMenu {
        let entries: [(Int, String)] = [
            (0, PixAPL10n.text("search_ai_all", language: language, fallback: "全部（含AI）")),
            (1, PixAPL10n.text("search_ai_human_only", language: language, fallback: "只看手绘")),
            (2, PixAPL10n.text("search_ai_only", language: language, fallback: "只看AI")),
        ]
        let actions = entries.map { value, title in
            UIAction(
                title: title,
                state: filterState.searchAIType == value ? .on : .off
            ) { [weak self] _ in
                guard let self, self.filterState.searchAIType != value else { return }
                self.applyQuickFilter {
                    $0.searchAIType = value
                    $0.popularPreview = false
                }
            }
        }
        let menuTitle = PixAPL10n.text("search_ai_filter", language: language, fallback: "AI 作品筛选")
        return UIMenu(title: menuTitle, children: actions)
    }

    @objc private func handleScrollToTop() {
        PixAPHaptics.selection()
        let scrollView = activeScrollView
        let target = CGPoint(x: 0, y: -scrollView.adjustedContentInset.top)
        scrollView.setContentOffset(target, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    private func resetActiveScrollPositionToTop() {
        let scrollView = activeScrollView
        scrollView.setContentOffset(
            CGPoint(x: 0, y: -scrollView.adjustedContentInset.top),
            animated: false
        )
        updateFloatingChromeForActiveScrollView(animated: false)
    }

    private func resetAutoFillBudget(forTab tab: Int) {
        switch tab {
        case 0: illustAutoFillRemaining = 1
        case 1: mangaAutoFillRemaining = 1
        case 2: novelAutoFillRemaining = 1
        default: break
        }
    }

    private func applyQuickFilter(_ mutate: (inout NativeSearchFilterState) -> Void) {
        PixAPHaptics.selection()
        mutate(&filterState)
        updateFilterPillsAppearance()
        invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
    }

    private func invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: Bool = false) {
        illustArtworks = []
        illustNextUrl = nil
        hasLoadedIllusts = false
        illustError = nil

        mangaArtworks = []
        mangaNextUrl = nil
        hasLoadedManga = false
        mangaError = nil

        novels = []
        novelsNextUrl = nil
        hasLoadedNovels = false
        novelsError = nil

        illustAutoFillRemaining = 1
        mangaAutoFillRemaining = 1
        novelAutoFillRemaining = 1

        illustCollectionView.reloadData()
        waterfallLayout.invalidateLayout()
        novelCollectionView.reloadData()
        resetActiveScrollPositionToTop()
        switch selectedTab {
        case 0:
            fetchArtworks(forTab: 0, reset: true, persistPreferences: persistPreferences)
        case 1:
            fetchArtworks(forTab: 1, reset: true, persistPreferences: persistPreferences)
        case 2:
            if persistPreferences {
                NativeCoreService.shared.persistSearchFilterPreferences(
                    rememberSelection: filterState.rememberSelection,
                    sort: filterState.sort,
                    searchTarget: filterState.searchTarget,
                    ugoiraFilter: filterState.ugoiraFilter,
                    searchAIType: filterState.searchAIType
                )
            }
            fetchNovels(reset: true)
        default:
            if persistPreferences {
                NativeCoreService.shared.persistSearchFilterPreferences(
                    rememberSelection: filterState.rememberSelection,
                    sort: filterState.sort,
                    searchTarget: filterState.searchTarget,
                    ugoiraFilter: filterState.ugoiraFilter,
                    searchAIType: filterState.searchAIType
                )
            }
        }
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
        PixAPHaptics.selection()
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
        standaloneEditAlert = alert
        pendingStandalonePasteAutoJump = false
        alert.addTextField { [weak self] tf in
            tf.text = self?.queryWord
            tf.clearButtonMode = .whileEditing
            tf.returnKeyType = .search
            if let self {
                self.standaloneSearchField = tf
                tf.delegate = self
                tf.addTarget(self, action: #selector(self.handleStandaloneSearchFieldChanged(_:)), for: .editingChanged)
            }
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "搜索", style: .default) { [weak self] _ in
            guard let self,
                  let next = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !next.isEmpty else { return }
            if self.tryHandleStandalonePixivLink(next, dismissAlert: nil, ignoreCooldown: true) {
                return
            }
            if DeepLinkRouter.handle(urlString: next) {
                return
            }
            guard next != self.queryWord else { return }
            self.queryWord = next
            self.queryLabel.text = next
            self.resetAllTabsForNewQuery()
        })
        present(alert, animated: true)
    }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        if textField === standaloneSearchField,
           string.count >= 8,
           Self.containsPixivLinkHint(string) {
            pendingStandalonePasteAutoJump = true
        }
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        guard textField === standaloneSearchField else { return true }
        let next = (textField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty else { return true }
        if tryHandleStandalonePixivLink(next, dismissAlert: standaloneEditAlert, ignoreCooldown: true) {
            return true
        }
        if let alert = standaloneEditAlert, alert.presentingViewController != nil {
            alert.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                if DeepLinkRouter.handle(urlString: next) {
                    return
                }
                guard next != self.queryWord else { return }
                self.queryWord = next
                self.queryLabel.text = next
                self.resetAllTabsForNewQuery()
            }
        }
        return true
    }

    private static func containsPixivLinkHint(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("pixiv")
            || lower.contains("pximg")
            || lower.contains("pixivision")
            || lower.contains("pixez://")
    }

    @objc private func handleStandaloneSearchFieldChanged(_ textField: UITextField) {
        let allowAutoJump = pendingStandalonePasteAutoJump && textField.markedTextRange == nil
        pendingStandalonePasteAutoJump = false
        guard allowAutoJump else { return }
        let text = textField.text ?? ""
        _ = tryHandleStandalonePixivLink(text, dismissAlert: standaloneEditAlert, ignoreCooldown: false)
    }

    private func tryHandleStandalonePixivLink(
        _ text: String,
        dismissAlert alert: UIAlertController?,
        ignoreCooldown: Bool
    ) -> Bool {
        // 用户决策：搜索栏粘贴 Pixiv 链接后自动识别并立即跳转至对应页面；手打输入不中途劫持。
        if let target = PixivLinkParser.parse(text) {
            let normalizedKey = PixivLinkParser.extractCandidateURLString(from: text)
                ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == normalizedKey,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            lastAutoNavigatedURL = normalizedKey
            lastAutoNavigatedAt = now

            let dispatch: () -> Void = {
                PixAPHaptics.impact(.light)
                NativeHUD.showInfo(DeepLinkRouter.openingHUDMessage(for: target))
                DeepLinkRouter.route(target)
            }
            if let alert, alert.presentingViewController != nil {
                alert.textFields?.first?.text = ""
                alert.dismiss(animated: true, completion: dispatch)
            } else {
                dispatch()
            }
            return true
        }
        if let candidate = PixivLinkParser.extractCandidateURLString(from: text),
           let url = URL(string: candidate),
           let host = url.host?.lowercased(),
           host == "pixiv.me" || host == "www.pixiv.me" {
            let now = CACurrentMediaTime()
            if !ignoreCooldown,
               lastAutoNavigatedURL == candidate,
               now - lastAutoNavigatedAt < 1.2 {
                return true
            }
            lastAutoNavigatedURL = candidate
            lastAutoNavigatedAt = now

            let dispatch: () -> Void = {
                PixAPHaptics.impact(.light)
                _ = DeepLinkRouter.handle(urlString: candidate)
            }
            if let alert, alert.presentingViewController != nil {
                alert.textFields?.first?.text = ""
                alert.dismiss(animated: true, completion: dispatch)
            } else {
                dispatch()
            }
            return true
        }
        return false
    }

    private func resetAllTabsForNewQuery() {
        illustArtworks = []
        illustNextUrl = nil
        hasLoadedIllusts = false
        illustError = nil
        illustAutoFillRemaining = 1

        mangaArtworks = []
        mangaNextUrl = nil
        hasLoadedManga = false
        mangaError = nil
        mangaAutoFillRemaining = 1

        novels = []
        novelsNextUrl = nil
        hasLoadedNovels = false
        novelsError = nil
        novelAutoFillRemaining = 1

        artists = []
        artistsNextUrl = nil
        hasLoadedArtists = false
        artistsError = nil

        illustCollectionView.reloadData()
        novelCollectionView.reloadData()
        artistCollectionView.reloadData()
        resetActiveScrollPositionToTop()

        retryCurrentTab()
    }

    private func selectSearchDomain(_ index: Int) {
        let clamped = min(max(0, index), 3)
        guard clamped != selectedTab else { return }
        PixAPHaptics.selection()
        selectedTab = clamped
        normalizeSortForCurrentTab()
        updateDomainMenuAppearance()
        updateFilterPillsAppearance()
        updateTabVisibility()

        switch selectedTab {
        case 0:
            if !isLoadingIllusts && illustRefresh.isRefreshing {
                illustRefresh.endRefreshing()
            }
            illustCollectionView.reloadData()
            waterfallLayout.invalidateLayout()
            illustCollectionView.setContentOffset(CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top), animated: false)
            if !hasLoadedIllusts && !isLoadingIllusts {
                fetchArtworks(forTab: 0, reset: true)
            } else {
                scheduleShortContentAutoFillIfNeeded(forTab: 0)
            }
        case 1:
            if !isLoadingManga && illustRefresh.isRefreshing {
                illustRefresh.endRefreshing()
            }
            illustCollectionView.reloadData()
            waterfallLayout.invalidateLayout()
            illustCollectionView.setContentOffset(CGPoint(x: 0, y: -illustCollectionView.adjustedContentInset.top), animated: false)
            if !hasLoadedManga && !isLoadingManga {
                fetchArtworks(forTab: 1, reset: true)
            } else {
                scheduleShortContentAutoFillIfNeeded(forTab: 1)
            }
        case 2:
            if !hasLoadedNovels && !isLoadingNovels {
                novelCollectionView.setContentOffset(CGPoint(x: 0, y: -novelCollectionView.adjustedContentInset.top), animated: false)
                fetchNovels(reset: true)
            } else {
                scheduleShortContentAutoFillIfNeeded(forTab: 2)
            }
        case 3:
            if !hasLoadedArtists && !isLoadingArtists {
                fetchArtists(reset: true)
            }
        default:
            break
        }
        updateFloatingChromeForActiveScrollView(animated: true)
        updateStatusViews()
    }

    private func updateTabVisibility() {
        let isArtworkTab = selectedTab == 0 || selectedTab == 1
        let isNovelTab = selectedTab == 2
        let isArtistTab = selectedTab == 3

        illustCollectionView.isHidden = !isArtworkTab
        novelCollectionView.isHidden = !isNovelTab
        artistCollectionView.isHidden = !isArtistTab
        filterScrollView.isHidden = isArtistTab
        updateStatusViews()
    }

    @objc private func handleOpenFilterSheet() {
        PixAPHaptics.selection()
        let showsUgoiraFilter = (selectedTab == 0)
        let isNovelDomain = (selectedTab == 2)
        let sheet = SearchResultFilterSheetView(
            initial: filterState,
            showsUgoiraFilter: showsUgoiraFilter,
            isNovelDomain: isNovelDomain,
            onApply: { [weak self] updated in
                guard let self else { return }
                self.filterState = updated
                self.updateFilterPillsAppearance()
                self.invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
            }
        )
        let host = UIHostingController(rootView: sheet)
        // 用户决策：iPad 搜索结果筛选弹窗使用实色分组底色，避免 Liquid Glass formSheet 过于透明影响可读性。
        host.view.backgroundColor = .pixapGroupedBackground
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.medium(), .large()]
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
            self.invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: false)
        }
        let host = UIHostingController(rootView: sheet)
        // 用户决策：iPad 搜索结果筛选弹窗使用实色分组底色，避免 Liquid Glass formSheet 过于透明影响可读性。
        host.view.backgroundColor = .pixapGroupedBackground
        host.modalPresentationStyle = isPad ? .formSheet : .pageSheet
        if let spc = host.sheetPresentationController {
            spc.detents = [.medium(), .large()]
            spc.prefersGrabberVisible = true
        }
        present(host, animated: true)
    }

    @objc private func handleResetFilters() {
        PixAPHaptics.selection()
        filterState.reset()
        updateFilterPillsAppearance()
        filterScrollView.setContentOffset(.zero, animated: !UIAccessibility.isReduceMotionEnabled)
        invalidateFilterDependentTabsAndFetchCurrent(persistPreferences: true)
    }

    @objc private func handleLoadNextPageFromEmptyState() {
        PixAPHaptics.selection()
        loadMoreCurrentTab()
    }

    private func loadMoreCurrentTab() {
        switch selectedTab {
        case 0:
            resetAutoFillBudget(forTab: 0)
            fetchArtworks(forTab: 0, reset: false)
        case 1:
            resetAutoFillBudget(forTab: 1)
            fetchArtworks(forTab: 1, reset: false)
        case 2:
            resetAutoFillBudget(forTab: 2)
            fetchNovels(reset: false)
        case 3:
            fetchArtists(reset: false)
        default:
            break
        }
    }

    @objc private func handleIllustRefresh() {
        let tab = selectedTab == 1 ? 1 : 0
        fetchArtworks(forTab: tab, reset: true, force: true)
    }

    @objc private func handleNovelRefresh() {
        fetchNovels(reset: true)
    }

    @objc private func handleArtistRefresh() {
        fetchArtists(reset: true)
    }

    private func retryCurrentTab() {
        switch selectedTab {
        case 0:
            fetchArtworks(forTab: 0, reset: true, force: true)
        case 1:
            fetchArtworks(forTab: 1, reset: true, force: true)
        case 2:
            fetchNovels(reset: true)
        case 3:
            fetchArtists(reset: true)
        default:
            break
        }
    }

    // MARK: - Networking

    private func loadInitialPreferencesAndFetch() {
        loadingIndicator.startAnimating()
        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.fetchSearchFilterInit()
            self.isPremium = snapshot.isPremium
            self.filterState.rememberSelection = snapshot.rememberSelection
            // 用户决策：未开启「记住当前筛选条件」时，每次打开搜索页默认回到「含AI」（searchAIType = 0）与默认排序，不沿用一次性临时筛选。
            if snapshot.rememberSelection {
                if !snapshot.sort.isEmpty { self.filterState.sort = snapshot.sort }
                if !snapshot.searchTarget.isEmpty { self.filterState.searchTarget = snapshot.searchTarget }
                self.filterState.ugoiraFilter = snapshot.ugoiraFilter
                self.filterState.searchAIType = snapshot.searchAIType
            }
            self.normalizeSortForCurrentTab()
            self.updateFilterPillsAppearance()
            switch self.selectedTab {
            case 0:
                self.fetchArtworks(forTab: 0, reset: true)
            case 1:
                self.fetchArtworks(forTab: 1, reset: true)
            case 2:
                self.fetchNovels(reset: true)
            case 3:
                self.fetchArtists(reset: true)
            default:
                self.fetchArtworks(forTab: 0, reset: true)
            }
        }
    }

    private func fetchArtworks(
        forTab tab: Int,
        reset: Bool,
        force: Bool = false,
        persistPreferences: Bool = false
    ) {
        let isManga = (tab == 1)
        let currentNext = isManga ? mangaNextUrl : illustNextUrl
        let alreadyLoading = isManga ? isLoadingManga : isLoadingIllusts
        if !reset && (alreadyLoading || currentNext == nil) { return }

        if reset {
            resetAutoFillBudget(forTab: tab)
        }

        let token: Int
        if isManga {
            isLoadingManga = true
            hasLoadedManga = true
            mangaError = nil
            mangaRequestToken += 1
            token = mangaRequestToken
        } else {
            isLoadingIllusts = true
            hasLoadedIllusts = true
            illustError = nil
            illustRequestToken += 1
            token = illustRequestToken
        }

        let currentItemsEmpty = isManga ? mangaArtworks.isEmpty : illustArtworks.isEmpty
        if currentItemsEmpty && selectedTab == tab {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let range = filterState.resolvedDateRange()
        let contentFilter = isManga ? "manga" : "illust"
        let request = IllustSearchRequest(
            word: queryWord,
            sort: filterState.sort,
            searchTarget: filterState.searchTarget,
            ugoiraFilter: isManga ? 0 : filterState.ugoiraFilter,
            starValue: filterState.starValue,
            minBookmarks: filterState.minBookmarks,
            contentTypeFilter: contentFilter,
            searchAIType: filterState.searchAIType,
            popularPreview: filterState.popularPreview,
            force: force,
            nextUrl: reset ? nil : currentNext,
            sessionKey: "\(sessionKey)_\(contentFilter)",
            persistPreferences: persistPreferences,
            rememberSelection: filterState.rememberSelection,
            startDate: range?.start,
            endDate: range?.end
        )

        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.searchIllusts(request)
            let expectedToken = isManga ? self.mangaRequestToken : self.illustRequestToken
            guard expectedToken == token else { return }

            if isManga {
                self.isLoadingManga = false
            } else {
                self.isLoadingIllusts = false
            }
            if self.selectedTab == tab {
                self.loadingIndicator.stopAnimating()
                self.illustRefresh.endRefreshing()
            }

            self.isPremium = snapshot.isPremium
            let resolvedNsfw = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
            self.config = FeedDisplayConfig(
                columns: snapshot.config.columns,
                pureImageMode: snapshot.config.pureImageMode,
                showAIBadge: snapshot.config.showAIBadge,
                nsfwMode: resolvedNsfw
            )

            if let err = snapshot.error, !err.isEmpty {
                let isEmpty = isManga ? self.mangaArtworks.isEmpty : self.illustArtworks.isEmpty
                if reset {
                    if isManga {
                        self.mangaError = err
                        if isEmpty { self.mangaNextUrl = nil }
                    } else {
                        self.illustError = err
                        if isEmpty { self.illustNextUrl = nil }
                    }
                    if !isEmpty && self.selectedTab == tab {
                        NativeHUD.showError(err)
                    }
                } else if self.selectedTab == tab {
                    NativeHUD.showError(err)
                }
                if self.selectedTab == tab {
                    self.updateStatusViews()
                }
                return
            }

            let normalizedNext = (snapshot.nextUrl?.isEmpty == false) ? snapshot.nextUrl : nil
            if isManga {
                self.mangaNextUrl = normalizedNext
                self.mangaError = nil
                if reset {
                    self.mangaArtworks = snapshot.artworks
                    if self.selectedTab == 1 {
                        self.illustCollectionView.reloadData()
                        self.waterfallLayout.invalidateLayout()
                        self.updateFloatingChromeForActiveScrollView(animated: false)
                    }
                } else if !snapshot.artworks.isEmpty {
                    let existing = Set(self.mangaArtworks.map(\.id))
                    let appended = snapshot.artworks.filter { !existing.contains($0.id) }
                    if !appended.isEmpty {
                        let start = self.mangaArtworks.count
                        self.mangaArtworks.append(contentsOf: appended)
                        if self.selectedTab == 1 {
                            if start == 0 {
                                self.illustCollectionView.reloadData()
                                self.waterfallLayout.invalidateLayout()
                            } else {
                                let paths = (start..<self.mangaArtworks.count).map { IndexPath(item: $0, section: 0) }
                                self.illustCollectionView.insertItems(at: paths)
                            }
                        }
                    }
                }
                if self.selectedTab == 1 {
                    self.activePager?.updateItems(self.mangaArtworks)
                }
            } else {
                self.illustNextUrl = normalizedNext
                self.illustError = nil
                if reset {
                    self.illustArtworks = snapshot.artworks
                    if self.selectedTab == 0 {
                        self.illustCollectionView.reloadData()
                        self.waterfallLayout.invalidateLayout()
                        self.updateFloatingChromeForActiveScrollView(animated: false)
                    }
                } else if !snapshot.artworks.isEmpty {
                    let existing = Set(self.illustArtworks.map(\.id))
                    let appended = snapshot.artworks.filter { !existing.contains($0.id) }
                    if !appended.isEmpty {
                        let start = self.illustArtworks.count
                        self.illustArtworks.append(contentsOf: appended)
                        if self.selectedTab == 0 {
                            if start == 0 {
                                self.illustCollectionView.reloadData()
                                self.waterfallLayout.invalidateLayout()
                            } else {
                                let paths = (start..<self.illustArtworks.count).map { IndexPath(item: $0, section: 0) }
                                self.illustCollectionView.insertItems(at: paths)
                            }
                        }
                    }
                }
                if self.selectedTab == 0 {
                    self.activePager?.updateItems(self.illustArtworks)
                }
            }
            self.updateStatusViews()
            self.scheduleShortContentAutoFillIfNeeded(forTab: tab)
        }
    }

    private func fetchNovels(reset: Bool) {
        if !reset && (isLoadingNovels || novelsNextUrl == nil) { return }
        if reset {
            resetAutoFillBudget(forTab: 2)
        }
        isLoadingNovels = true
        hasLoadedNovels = true
        novelsError = nil
        novelRequestToken += 1
        let token = novelRequestToken

        if novels.isEmpty && selectedTab == 2 {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let word = filterState.starValue > 0 ? "\(queryWord) \(filterState.starValue)users入り" : queryWord
        let initialCursor = reset ? nil : novelsNextUrl
        let range = filterState.resolvedDateRange()
        let novelSort: String = {
            switch filterState.sort {
            case "date_asc":
                return "date_asc"
            case "popular_desc", "popular_male_desc", "popular_female_desc":
                return isPremium ? "popular_desc" : "date_desc"
            default:
                return "date_desc"
            }
        }()
        let novelTarget: String = {
            switch filterState.searchTarget {
            case "exact_match_for_tags":
                return "exact_match_for_tags"
            case "title_and_caption":
                return "keyword"
            default:
                return "partial_match_for_tags"
            }
        }()
        let minBm = filterState.minBookmarks
        let aiFilter = filterState.searchAIType
        let needsClientFiltering = aiFilter != 0 || minBm > 0
        let maxPages = aiFilter == 2 ? 7 : (needsClientFiltering ? 4 : 1)
        let initialSeen = reset ? Set<Int>() : Set(novels.map(\.id))

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var cursor = initialCursor
                var collected: [PixivNovel] = []
                var seen = initialSeen
                var attempts = 0

                while attempts < maxPages {
                    attempts += 1
                    let resp: PixivNovelListResponse
                    do {
                        resp = try await PixAPRuntime.shared.api.searchNovels(
                            word: word,
                            sort: novelSort,
                            searchTarget: novelTarget,
                            searchAIType: aiFilter,
                            startDate: range?.start,
                            endDate: range?.end,
                            nextURL: cursor
                        )
                    } catch {
                        if attempts == 1 {
                            throw error
                        }
                        break
                    }
                    guard self.novelRequestToken == token else { return }

                    var filtered = resp.novels
                    if aiFilter == 1 {
                        filtered = filtered.filter { !$0.isAI }
                    } else if aiFilter == 2 {
                        filtered = filtered.filter(\.isAI)
                    }
                    if minBm > 0 {
                        filtered = filtered.filter { $0.totalBookmarks >= minBm }
                    }
                    for novel in filtered where seen.insert(novel.id).inserted {
                        collected.append(novel)
                    }
                    cursor = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if collected.count >= 10 || cursor == nil {
                        break
                    }
                }

                guard self.novelRequestToken == token else { return }
                self.isLoadingNovels = false
                self.novelRefresh.endRefreshing()
                if self.selectedTab == 2 {
                    self.loadingIndicator.stopAnimating()
                }
                self.novelsError = nil
                self.novelsNextUrl = cursor

                if reset {
                    self.novels = collected
                } else if !collected.isEmpty {
                    let existing = Set(self.novels.map(\.id))
                    self.novels.append(contentsOf: collected.filter { !existing.contains($0.id) })
                }
                self.novelCollectionView.reloadData()
                if reset && self.selectedTab == 2 {
                    self.updateFloatingChromeForActiveScrollView(animated: false)
                }
                if self.selectedTab == 2 {
                    self.updateStatusViews()
                }
                self.scheduleShortContentAutoFillIfNeeded(forTab: 2)
            } catch {
                guard self.novelRequestToken == token else { return }
                self.isLoadingNovels = false
                self.novelRefresh.endRefreshing()
                if self.selectedTab == 2 {
                    self.loadingIndicator.stopAnimating()
                }
                if reset {
                    self.novelsError = error.localizedDescription
                    if self.novels.isEmpty {
                        self.novelsNextUrl = nil
                    } else if self.selectedTab == 2 {
                        NativeHUD.showError(error.localizedDescription)
                    }
                } else if self.selectedTab == 2 {
                    NativeHUD.showError(error.localizedDescription)
                }
                if self.selectedTab == 2 {
                    self.updateStatusViews()
                }
            }
        }
    }

    private func fetchArtists(reset: Bool) {
        if !reset && (isLoadingArtists || artistsNextUrl == nil) { return }
        isLoadingArtists = true
        hasLoadedArtists = true
        artistsError = nil
        artistRequestToken += 1
        let token = artistRequestToken
        if artists.isEmpty && selectedTab == 3 {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
        }

        let word = queryWord
        let cursor = reset ? nil : artistsNextUrl

        Task { @MainActor [weak self] in
            guard let self else { return }
            let snapshot = await NativeCoreService.shared.searchUsers(word: word, nextUrl: cursor)
            guard self.artistRequestToken == token else { return }
            self.isLoadingArtists = false
            self.artistRefresh.endRefreshing()
            if self.selectedTab == 3 {
                self.loadingIndicator.stopAnimating()
            }

            let resolvedNsfw = PixAPRuntime.shared.settings.nsfwDisplayMode.rawValue
            self.config = FeedDisplayConfig(
                columns: snapshot.config.columns,
                pureImageMode: snapshot.config.pureImageMode,
                showAIBadge: snapshot.config.showAIBadge,
                nsfwMode: resolvedNsfw
            )

            if let err = snapshot.error, !err.isEmpty {
                if reset {
                    self.artistsError = err
                    if self.artists.isEmpty {
                        self.artistsNextUrl = nil
                    } else if self.selectedTab == 3 {
                        NativeHUD.showError(err)
                    }
                } else if self.selectedTab == 3 {
                    NativeHUD.showError(err)
                }
                if self.selectedTab == 3 {
                    self.updateStatusViews()
                }
                return
            }

            self.artistsError = nil
            self.artistsNextUrl = (snapshot.nextUrl?.isEmpty == false) ? snapshot.nextUrl : nil
            if reset {
                self.artists = snapshot.users
            } else {
                let existing = Set(self.artists.map(\.id))
                self.artists.append(contentsOf: snapshot.users.filter { !existing.contains($0.id) })
            }
            self.artistCollectionView.reloadData()
            if self.selectedTab == 3 {
                self.updateStatusViews()
            }
        }
    }

    private func scheduleShortContentAutoFillIfNeeded(forTab tab: Int) {
        guard tab == selectedTab, tab == 0 || tab == 1 || tab == 2 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.selectedTab == tab, self.view.window != nil else { return }
            self.performShortContentAutoFillIfNeeded(forTab: tab)
        }
    }

    private func performShortContentAutoFillIfNeeded(forTab tab: Int) {
        let scrollView: UICollectionView
        let hasItems: Bool
        let hasNextPage: Bool
        let isLoading: Bool
        let budgetRemaining: Int

        switch tab {
        case 0:
            scrollView = illustCollectionView
            hasItems = !illustArtworks.isEmpty
            hasNextPage = (illustNextUrl?.isEmpty == false)
            isLoading = isLoadingIllusts
            budgetRemaining = illustAutoFillRemaining
        case 1:
            scrollView = illustCollectionView
            hasItems = !mangaArtworks.isEmpty
            hasNextPage = (mangaNextUrl?.isEmpty == false)
            isLoading = isLoadingManga
            budgetRemaining = mangaAutoFillRemaining
        case 2:
            scrollView = novelCollectionView
            hasItems = !novels.isEmpty
            hasNextPage = (novelsNextUrl?.isEmpty == false)
            isLoading = isLoadingNovels
            budgetRemaining = novelAutoFillRemaining
        default:
            return
        }

        guard hasItems, hasNextPage, !isLoading, budgetRemaining > 0 else { return }
        scrollView.layoutIfNeeded()
        guard scrollView.bounds.height > 100 else { return }

        let contentHeight = max(
            scrollView.contentSize.height,
            scrollView.collectionViewLayout.collectionViewContentSize.height
        )
        guard contentHeight <= scrollView.bounds.height else { return }

        switch tab {
        case 0:
            illustAutoFillRemaining -= 1
            fetchArtworks(forTab: 0, reset: false)
        case 1:
            mangaAutoFillRemaining -= 1
            fetchArtworks(forTab: 1, reset: false)
        case 2:
            novelAutoFillRemaining -= 1
            fetchNovels(reset: false)
        default:
            break
        }
    }

    private func updateStatusViews() {
        let lang = PixAPRuntime.shared.settings.language
        let isLoadingCurrent: Bool
        let currentIsEmpty: Bool
        let currentError: String?
        let currentHasNextPage: Bool
        let emptyMessage: String

        switch selectedTab {
        case 0:
            isLoadingCurrent = isLoadingIllusts
            currentIsEmpty = illustArtworks.isEmpty
            currentError = illustError
            currentHasNextPage = (illustNextUrl?.isEmpty == false)
            emptyMessage = "没有找到与“\(queryWord)”相关的插画"
        case 1:
            isLoadingCurrent = isLoadingManga
            currentIsEmpty = mangaArtworks.isEmpty
            currentError = mangaError
            currentHasNextPage = (mangaNextUrl?.isEmpty == false)
            emptyMessage = "没有找到与“\(queryWord)”相关的漫画"
        case 2:
            isLoadingCurrent = isLoadingNovels
            currentIsEmpty = novels.isEmpty
            currentError = novelsError
            currentHasNextPage = (novelsNextUrl?.isEmpty == false)
            emptyMessage = "没有找到与“\(queryWord)”相关的小说"
        default:
            isLoadingCurrent = isLoadingArtists
            currentIsEmpty = artists.isEmpty
            currentError = artistsError
            currentHasNextPage = (artistsNextUrl?.isEmpty == false)
            emptyMessage = "没有找到与“\(queryWord)”相关的画师"
        }

        if isLoadingCurrent && currentIsEmpty {
            loadingIndicator.startAnimating()
            emptyStateStack.isHidden = true
            errorStateView.hide()
            return
        }
        loadingIndicator.stopAnimating()

        if let err = currentError, currentIsEmpty {
            emptyStateStack.isHidden = true
            errorStateView.show(message: err) { [weak self] in
                self?.retryCurrentTab()
            }
            return
        }

        errorStateView.hide()
        if currentIsEmpty && currentHasNextPage {
            emptyLabel.text = selectedTab == 3
                ? PixAPL10n.text("search_current_page_no_artist_match", language: lang, fallback: "当前页暂无可显示的画师")
                : PixAPL10n.text("search_current_page_no_match", language: lang, fallback: "当前页暂无符合筛选条件的作品")
            var cfg = loadMoreEmptyButton.configuration ?? UIButton.Configuration.prominentGlass()
            cfg.title = PixAPL10n.text("search_load_next_page", language: lang, fallback: "继续查找下一页")
            loadMoreEmptyButton.configuration = cfg
            loadMoreEmptyButton.isHidden = false
            emptyStateStack.isHidden = false
        } else if currentIsEmpty {
            emptyLabel.text = emptyMessage
            loadMoreEmptyButton.isHidden = true
            emptyStateStack.isHidden = false
        } else {
            loadMoreEmptyButton.isHidden = true
            emptyStateStack.isHidden = true
        }
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        if collectionView === illustCollectionView {
            return displayedArtworks.count
        }
        if collectionView === novelCollectionView {
            return novels.count
        }
        return artists.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        if collectionView === illustCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: ArtworkGridCell.reuseIdentifier,
                for: indexPath
            )
            let list = displayedArtworks
            guard let artworkCell = cell as? ArtworkGridCell, list.indices.contains(indexPath.item) else {
                return cell
            }
            let item = list[indexPath.item]
            artworkCell.configure(with: item, config: config) { [weak self] in
                self?.toggleBookmark(at: indexPath.item)
            }
            return artworkCell
        } else if collectionView === novelCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: NativeNovelSearchResultCell.reuseIdentifier,
                for: indexPath
            )
            guard let novelCell = cell as? NativeNovelSearchResultCell, novels.indices.contains(indexPath.item) else {
                return cell
            }
            let novel = novels[indexPath.item]
            novelCell.configure(with: novel)
            novelCell.onToggleBookmark = { [weak self] in
                self?.toggleNovelBookmark(at: indexPath.item)
            }
            return novelCell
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
        if collectionView === novelCollectionView {
            guard novels.indices.contains(indexPath.item) else { return }
            openNovelReader(novels[indexPath.item])
            return
        }
        let list = displayedArtworks
        guard collectionView === illustCollectionView, list.indices.contains(indexPath.item) else { return }
        activeArtistZoomID = nil
        let pager = ArtworkPagerViewController(
            items: list,
            initialIndex: indexPath.item,
            nsfwMode: config.effectiveNsfwMode,
            zoomSource: self
        )
        pager.modalPresentationStyle = .fullScreen
        let options = pager.makeZoomOptions()
        pager.preferredTransition = .zoom(options: options) { [weak self, weak pager] _ in
            guard let self, let pager else { return nil }
            return self.sourceImageView(forArtworkID: pager.currentArtworkID)
        }
        activePager = pager
        present(pager, animated: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        (cell as? ArtworkGridCell)?.ensureTranslationIfNeeded()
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
        let list = displayedArtworks
        guard collectionView === illustCollectionView, list.indices.contains(indexPath.item) else { return nil }
        let item = list[indexPath.item]
        return ArtworkContextMenuFactory.makeConfiguration(
            for: item,
            onMuteWork: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteWork(id: item.id)
                }
                self?.removeArtwork(id: item.id)
            },
            onMuteAuthor: { [weak self] in
                Task {
                    await NativeCoreService.shared.muteAuthor(id: item.authorId)
                }
                guard let self else { return }
                self.illustArtworks.removeAll { $0.authorId == item.authorId }
                self.mangaArtworks.removeAll { $0.authorId == item.authorId }
                self.illustCollectionView.reloadData()
                self.activePager?.updateItems(self.displayedArtworks)
                self.updateStatusViews()
            }
        )
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === activeScrollView {
            updateFloatingChromeForActiveScrollView(animated: true)
        }
        let scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        guard scrolled > 0 else { return }
        let remaining = scrollView.contentSize.height - (scrolled + scrollView.bounds.height)
        guard remaining < 650 else { return }

        if scrollView === illustCollectionView {
            if selectedTab == 1 {
                if !isLoadingManga && mangaNextUrl != nil {
                    fetchArtworks(forTab: 1, reset: false)
                }
            } else if !isLoadingIllusts && illustNextUrl != nil {
                fetchArtworks(forTab: 0, reset: false)
            }
        } else if scrollView === novelCollectionView, !isLoadingNovels, novelsNextUrl != nil {
            fetchNovels(reset: false)
        } else if scrollView === artistCollectionView, !isLoadingArtists, artistsNextUrl != nil {
            fetchArtists(reset: false)
        }
    }

    // MARK: - WaterfallLayoutDelegate & FlowLayout

    func waterfallLayout(_ layout: WaterfallLayout, heightForItemAt indexPath: IndexPath, width: CGFloat) -> CGFloat {
        let list = displayedArtworks
        guard list.indices.contains(indexPath.item) else { return max(1, width * 1.25) }
        return ArtworkGridCell.preferredHeight(
            for: list[indexPath.item],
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
        guard let itemIndex = displayedArtworks.firstIndex(where: { $0.id == id }) else { return nil }
        let indexPath = IndexPath(item: itemIndex, section: 0)
        if let cell = illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell {
            return cell.transitionImageView
        }
        illustCollectionView.scrollToItem(at: indexPath, at: .centeredVertically, animated: false)
        illustCollectionView.layoutIfNeeded()
        return (illustCollectionView.cellForItem(at: indexPath) as? ArtworkGridCell)?.transitionImageView
    }

    func requestMoreArtworksForPager() {
        guard activeArtistZoomID == nil else { return }
        if selectedTab == 1 {
            guard !isLoadingManga, mangaNextUrl != nil else { return }
            fetchArtworks(forTab: 1, reset: false)
        } else {
            guard !isLoadingIllusts, illustNextUrl != nil else { return }
            fetchArtworks(forTab: 0, reset: false)
        }
    }

    // MARK: - Helpers

    private func toggleBookmark(at index: Int) {
        let isManga = (selectedTab == 1)
        let list = isManga ? mangaArtworks : illustArtworks
        guard list.indices.contains(index) else { return }
        let current = list[index]
        let artworkId = current.id
        let previousBookmarked = current.isBookmarked
        let optimistic = current.withBookmarked(!previousBookmarked)
        applyArtworkBookmarkUpdate(artworkId: artworkId, isManga: isManga, isBookmarked: optimistic.isBookmarked)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await NativeCoreService.shared.toggleArtworkBookmark(
                id: artworkId,
                currentlyBookmarked: previousBookmarked
            )
            if let actual = result {
                self.applyArtworkBookmarkUpdate(artworkId: artworkId, isManga: isManga, isBookmarked: actual)
            } else {
                self.applyArtworkBookmarkUpdate(artworkId: artworkId, isManga: isManga, isBookmarked: previousBookmarked)
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
        }
    }

    private func applyArtworkBookmarkUpdate(artworkId: Int, isManga: Bool, isBookmarked: Bool) {
        if isManga {
            guard let idx = mangaArtworks.firstIndex(where: { $0.id == artworkId }) else { return }
            let updated = mangaArtworks[idx].withBookmarked(isBookmarked)
            mangaArtworks[idx] = updated
            if selectedTab == 1 {
                if let cell = illustCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell {
                    cell.configure(with: updated, config: config) { [weak self] in
                        self?.toggleBookmark(at: idx)
                    }
                }
                activePager?.updateItems(mangaArtworks)
            }
        } else {
            guard let idx = illustArtworks.firstIndex(where: { $0.id == artworkId }) else { return }
            let updated = illustArtworks[idx].withBookmarked(isBookmarked)
            illustArtworks[idx] = updated
            if selectedTab == 0 {
                if let cell = illustCollectionView.cellForItem(at: IndexPath(item: idx, section: 0)) as? ArtworkGridCell {
                    cell.configure(with: updated, config: config) { [weak self] in
                        self?.toggleBookmark(at: idx)
                    }
                }
                activePager?.updateItems(illustArtworks)
            }
        }
    }

    private func toggleNovelBookmark(at index: Int) {
        guard novels.indices.contains(index) else { return }
        let current = novels[index]
        let next = !current.isBookmarked
        novels[index].isBookmarked = next
        novels[index].totalBookmarks = max(0, novels[index].totalBookmarks + (next ? 1 : -1))
        if let cell = novelCollectionView.cellForItem(at: IndexPath(item: index, section: 0)) as? NativeNovelSearchResultCell {
            cell.configure(with: novels[index])
            cell.onToggleBookmark = { [weak self] in
                self?.toggleNovelBookmark(at: index)
            }
        }
        Task {
            do {
                try await PixAPRuntime.shared.api.setNovelBookmark(
                    novelId: current.id,
                    bookmarked: next,
                    restrict: "public"
                )
                await MainActor.run {
                    NativeHUD.showSuccess(next ? "已收藏小说" : "已取消收藏")
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self, let idx = self.novels.firstIndex(where: { $0.id == current.id }) else { return }
                    self.novels[idx].isBookmarked = !next
                    self.novels[idx].totalBookmarks = max(0, self.novels[idx].totalBookmarks + (next ? -1 : 1))
                    self.novelCollectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    private func openNovelReader(_ novel: PixivNovel) {
        let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    private func removeArtwork(id: Int) {
        let isManga = (selectedTab == 1)
        if isManga {
            guard let idx = mangaArtworks.firstIndex(where: { $0.id == id }) else { return }
            mangaArtworks.remove(at: idx)
            illustCollectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
            activePager?.updateItems(mangaArtworks)
        } else {
            guard let idx = illustArtworks.firstIndex(where: { $0.id == id }) else { return }
            illustArtworks.remove(at: idx)
            illustCollectionView.deleteItems(at: [IndexPath(item: idx, section: 0)])
            activePager?.updateItems(illustArtworks)
        }
        updateStatusViews()
    }

    private func openArtistProfile(_ artist: UserPreviewItem) {
        let profileVC = UserProfileViewController(
            userId: artist.id,
            initialName: artist.name,
            initialAvatarPath: artist.avatarPath,
            initialAvatarUrl: artist.avatarUrl
        )
        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .overFullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack()
        present(nav, animated: true)
    }

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    func selectDemoTab(_ index: Int) {
        loadViewIfNeeded()
        selectSearchDomain(index)
    }

    func scrollDemo(by points: CGFloat) {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        let sv = activeScrollView
        let targetY = -sv.adjustedContentInset.top + points
        sv.setContentOffset(CGPoint(x: 0, y: targetY), animated: false)
        updateFloatingChromeForActiveScrollView(animated: false)
    }
    #endif

    private func toggleFollowArtist(at index: Int, forcePrivate: Bool = false) {
        guard artists.indices.contains(index) else { return }
        let previousFollowed = artists[index].isFollowed
        let nextFollowed = forcePrivate ? true : !previousFollowed
        let userId = artists[index].id
        artists[index].isFollowed = nextFollowed
        artistCollectionView.reloadItems(at: [IndexPath(item: index, section: 0)])
        Task { @MainActor [weak self] in
            guard let self else { return }
            let ok = await NativeCoreService.shared.followAuthorWithResult(
                id: userId,
                follow: nextFollowed,
                isPrivate: forcePrivate
            )
            if !ok {
                if let idx = self.artists.firstIndex(where: { $0.id == userId }) {
                    self.artists[idx].isFollowed = previousFollowed
                    self.artistCollectionView.reloadItems(at: [IndexPath(item: idx, section: 0)])
                }
                let lang = PixAPRuntime.shared.settings.language
                NativeHUD.showError(PixAPL10n.text("failed", language: lang, fallback: "操作失败"))
            }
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
        let options = pager.makeZoomOptions()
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
        let adjusted = collectionView.adjustedContentInset
        let sectionInset = (collectionViewLayout as? UICollectionViewFlowLayout)?.sectionInset
            ?? UIEdgeInsets(top: 10, left: side, bottom: 20, right: side)
        let rawWidth = max(
            160,
            collectionView.bounds.width
                - adjusted.left
                - adjusted.right
                - sectionInset.left
                - sectionInset.right
        )
        if collectionView === novelCollectionView {
            let cols: CGFloat = pad ? 2 : 1
            let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
            return CGSize(width: cardWidth, height: NativeNovelSearchResultCell.preferredHeight)
        }
        let cols = CGFloat(max(1, Int(ceil(rawWidth / 600.0))))
        let cardWidth = floor((rawWidth - spacing * (cols - 1)) / cols)
        return CGSize(width: cardWidth, height: NativeArtistPreviewCell.preferredHeight(forWidth: cardWidth))
    }
}

// MARK: - SwiftUI Native Filter & Custom Date Sheets

// 用户决策：搜索结果页筛选菜单移除已在顶部胶囊筛选栏提供的选项（AI、排序、最低收藏、users入り、投稿时间），避免重复，仅保留匹配范围、动图筛选（仅插画）、记住条件与恢复默认。
private struct SearchResultFilterSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: NativeSearchFilterState
    let showsUgoiraFilter: Bool
    let isNovelDomain: Bool
    let onApply: (NativeSearchFilterState) -> Void

    init(
        initial: NativeSearchFilterState,
        showsUgoiraFilter: Bool,
        isNovelDomain: Bool,
        onApply: @escaping (NativeSearchFilterState) -> Void
    ) {
        _draft = State(initialValue: initial)
        self.showsUgoiraFilter = showsUgoiraFilter
        self.isNovelDomain = isNovelDomain
        self.onApply = onApply
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        NavigationStack {
            Form {
                Section("匹配范围") {
                    Picker("匹配", selection: $draft.searchTarget) {
                        Text("标签部分一致").tag("partial_match_for_tags")
                        Text("标签完全一致").tag("exact_match_for_tags")
                        Text(isNovelDomain ? "标题、简介与正文" : "标题与简介").tag("title_and_caption")
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .listRowBackground(Color.pixapCardBackground)

                if showsUgoiraFilter {
                    Section("动图筛选") {
                        // 用户决策：所有分段切换器统一采用单层真液态玻璃 `LiquidGlassSegmentedControl`（此处复用 `LiquidGlassSegmentBar` 桥接），严禁使用裸 SwiftUI 分段样式 Picker。
                        LiquidGlassSegmentBar(
                            titles: ["全部", "仅动图", "排除动图"],
                            selectedIndex: $draft.ugoiraFilter
                        )
                        .frame(height: 38)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }

                Section("偏好设置") {
                    Toggle("记住当前筛选条件", isOn: $draft.rememberSelection)
                }
                .listRowBackground(Color.pixapCardBackground)

                Section {
                    Button("恢复默认筛选", role: .destructive) {
                        draft.reset()
                    }
                }
                .listRowBackground(Color.pixapCardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(PixAPL10n.text("filter", language: lang, fallback: "筛选"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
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
                    .listRowBackground(Color.pixapCardBackground)
                DatePicker("结束日期", selection: $end, in: ...Date(), displayedComponents: .date)
                    .listRowBackground(Color.pixapCardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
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
