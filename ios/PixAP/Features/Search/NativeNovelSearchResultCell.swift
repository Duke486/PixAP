import PixAPCore
import UIKit

// MARK: - Native Novel Search Result Cell

final class NativeNovelSearchResultCell: UICollectionViewCell {
    static let reuseIdentifier = "NativeNovelSearchResultCell"
    static let preferredHeight: CGFloat = 142

    private let cardView = UIView()
    private let coverContainer = UIView()
    private let coverView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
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
        coverView.isHidden = false
        coverView.alpha = 1
        nsfwOverlay.reset()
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

        coverContainer.clipsToBounds = true
        coverContainer.layer.cornerRadius = 12
        coverContainer.layer.cornerCurve = .continuous
        coverContainer.backgroundColor = .tertiarySystemFill
        coverContainer.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(coverContainer)

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.backgroundColor = .clear
        coverView.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(coverView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        coverContainer.addSubview(nsfwOverlay)

        badgeStack.axis = .horizontal
        badgeStack.spacing = 3
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(badgeStack)

        r18Badge.text = " R-18 "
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

            coverContainer.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            coverContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            coverContainer.widthAnchor.constraint(equalToConstant: 82),
            coverContainer.heightAnchor.constraint(equalToConstant: 116),

            coverView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),

            badgeStack.topAnchor.constraint(equalTo: coverContainer.topAnchor, constant: 5),
            badgeStack.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor, constant: 5),
            r18Badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
            r18Badge.heightAnchor.constraint(equalToConstant: 15),
            aiBadge.widthAnchor.constraint(equalToConstant: 20),
            aiBadge.heightAnchor.constraint(equalToConstant: 15),

            bookmarkButton.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 8),
            bookmarkButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -8),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 34),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: coverContainer.trailingAnchor, constant: 12),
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

    func configure(with novel: PixivNovel, nsfwMode: String = "show") {
        titleLabel.text = novel.title
        authorLabel.text = novel.user.name
        let isNsfw = novel.isR18 || novel.xRestrict > 0 || novel.isXRestricted
        r18Badge.text = novel.xRestrict >= 2 ? " R-18G " : " R-18 "
        r18Badge.isHidden = !isNsfw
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

        let effectiveMode = isNsfw ? nsfwMode : "show"
        let replaces = effectiveMode == "replace"
        let blurred = effectiveMode == "mask"
        coverView.isHidden = replaces
        nsfwOverlay.apply(mode: effectiveMode, seed: novel.id)

        generation += 1
        let gen = generation

        NativeArtworkImageLoader.shared.cancel(coverToken)
        coverToken = nil
        if replaces {
            coverView.image = nil
        } else {
            let covRaw = novel.imageUrls.medium
            if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: nil,
                url: covRaw,
                blurred: blurred,
                maxPixelDimension: 512
            ) {
                coverView.setArtworkImage(cached, animated: false)
            } else {
                coverView.image = nil
                coverView.alpha = 0
                coverToken = NativeArtworkImageLoader.shared.loadImage(
                    path: nil,
                    url: covRaw,
                    blurred: blurred,
                    maxPixelDimension: 512
                ) { [weak self] img in
                    guard let self, self.generation == gen, let img else { return }
                    self.coverView.setArtworkImage(img, animated: true)
                }
            }
        }

        NativeArtworkImageLoader.shared.cancel(avatarToken)
        let avRaw = novel.user.profileImageUrls.medium
        if let cachedAv = NativeArtworkImageLoader.shared.cachedImage(
            path: nil,
            url: avRaw,
            maxPixelDimension: 128
        ) {
            avatarView.image = cachedAv
        } else {
            avatarView.image = UIImage(systemName: "person.crop.circle.fill")
            avatarToken = NativeArtworkImageLoader.shared.loadImage(
                path: nil,
                url: avRaw,
                maxPixelDimension: 128
            ) { [weak self] img in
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
