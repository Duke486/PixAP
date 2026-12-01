import UIKit

/// Content-level card. No glass effect or reflection is layered over artwork;
/// the only material is the small dark badge pill required for legibility.
final class ArtworkGridCell: UICollectionViewCell {
    static let reuseIdentifier = "ArtworkGridCell"

    private let artworkView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let infoContainer = UIView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let bookmarkButton = UIButton(type: .system)
    private let badgeEffectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let badgeStack = UIStackView()
    private let pageBadge = UIStackView()
    private let pageLabel = UILabel()
    private let ugoiraBadge = UIStackView()
    private let aiBadge = UIStackView()

    private var infoHeightConstraint: NSLayoutConstraint!
    private var imageToken: UUID?
    private var loadGeneration = 0
    private var representedID: Int?
    private var bookmarked = false
    var onToggleBookmark: (() -> Void)?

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
        loadGeneration += 1
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        artworkView.image = nil
        artworkView.isHidden = false
        nsfwOverlay.reset()
        representedID = nil
        onToggleBookmark = nil
        titleLabel.text = nil
        authorLabel.text = nil
        bookmarkButton.transform = .identity
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        badgeEffectView.layer.cornerRadius = badgeEffectView.bounds.height / 2
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: contentView.layer.cornerRadius).cgPath
        updateCardElevation()
    }

    private func updateCardElevation() {
        let dark = traitCollection.userInterfaceStyle == .dark
        layer.shadowOpacity = dark ? 0.30 : 0.09
        contentView.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    func configure(
        with item: ArtworkCardItem,
        config: FeedDisplayConfig,
        onToggleBookmark: (() -> Void)? = nil
    ) {
        configure(
            with: item,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: config.effectiveNsfwMode,
            onToggleBookmark: onToggleBookmark
        )
    }

    func configure(
        with item: ArtworkCardItem,
        pureImageMode: Bool,
        showAIBadge: Bool,
        nsfwMode: String = "mask",
        onToggleBookmark: (() -> Void)? = nil
    ) {
        representedID = item.id
        self.onToggleBookmark = onToggleBookmark
        bookmarked = item.isBookmarked
        accessibilityIdentifier = "artwork-cell-\(item.id)"

        titleLabel.text = item.title
        titleLabel.isHidden = item.title.isEmpty
        authorLabel.text = item.authorName
        authorLabel.isHidden = item.authorName.isEmpty
        updateBookmarkAppearance()

        infoContainer.isHidden = pureImageMode
        infoHeightConstraint.constant = pureImageMode ? 0 : 54

        let showsPages = item.pageCount > 1
        pageLabel.text = "\(item.pageCount)"
        pageBadge.isHidden = !showsPages
        ugoiraBadge.isHidden = !item.isUgoira
        aiBadge.isHidden = !(item.isAI && showAIBadge)
        let showsBadge = showsPages || item.isUgoira || (item.isAI && showAIBadge)
        badgeEffectView.isHidden = !showsBadge

        loadGeneration += 1
        let generation = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        artworkView.image = nil

        // NSFW handling. `show` (or a non-NSFW work) leaves the overlay fully
        // hidden, so no blur, no emitter and no extra rendering cost.
        let effectiveMode = item.nsfw ? nsfwMode : "show"
        let replacesArtwork = effectiveMode == "replace"
        artworkView.isHidden = replacesArtwork
        nsfwOverlay.apply(mode: effectiveMode)

        guard !replacesArtwork else { return }
        imageToken = NativeArtworkImageLoader.shared.loadImage(path: item.imagePath, url: item.imageUrl) { [weak self] image in
            guard let self, self.loadGeneration == generation, self.representedID == item.id else { return }
            guard let image else { return }
            self.artworkView.image = image
        }
    }

    static func preferredHeight(for item: ArtworkCardItem, width: CGFloat, pureImageMode: Bool) -> CGFloat {
        let safeWidth = max(width, 1)
        let ratio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
        let cappedRatio = min(ratio, 3)
        return safeWidth * cappedRatio + (pureImageMode ? 0 : 54)
    }

    static func contextMenuConfiguration(
        for item: ArtworkCardItem,
        onSave: @escaping () -> Void,
        onBookmark: @escaping (_ privateBookmark: Bool) -> Void,
        onMuteWork: @escaping () -> Void,
        onMuteAuthor: @escaping () -> Void,
        onMuteTag: @escaping (String) -> Void
    ) -> UIContextMenuConfiguration {
        let save = UIAction(title: "保存原图", image: UIImage(systemName: "square.and.arrow.down")) { _ in
            onSave()
        }
        let bookmark = UIAction(title: "收藏", image: UIImage(systemName: "heart")) { _ in
            onBookmark(false)
        }
        let privateBookmark = UIAction(title: "私密收藏", image: UIImage(systemName: "lock")) { _ in
            onBookmark(true)
        }

        var muteChildren: [UIMenuElement] = [
            UIAction(title: "屏蔽作品", image: UIImage(systemName: "eye.slash"), attributes: .destructive) { _ in
                onMuteWork()
            },
            UIAction(title: "屏蔽画师", image: UIImage(systemName: "person.crop.circle.badge.xmark"), attributes: .destructive) { _ in
                onMuteAuthor()
            }
        ]
        if !item.tags.isEmpty {
            let tagActions = item.tags.map { tag in
                UIAction(title: tag, image: UIImage(systemName: "number"), attributes: .destructive) { _ in
                    onMuteTag(tag)
                }
            }
            muteChildren.append(UIMenu(title: "屏蔽标签", options: .displayInline, children: tagActions))
        }
        let mute = UIMenu(title: "屏蔽", children: muteChildren)
        let menu = UIMenu(title: "", children: [save, bookmark, privateBookmark, mute])

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    private func buildView() {
        backgroundColor = .clear
        layer.masksToBounds = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)

        contentView.backgroundColor = .secondarySystemGroupedBackground
        contentView.layer.cornerRadius = UIDevice.current.userInterfaceIdiom == .pad ? 18 : 14
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateCardElevation()

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.backgroundColor = .tertiarySystemFill
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(nsfwOverlay)

        infoContainer.backgroundColor = .clear
        infoContainer.clipsToBounds = true
        infoContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(infoContainer)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = Self.titleFont
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        authorLabel.font = .preferredFont(forTextStyle: .caption1)
        authorLabel.adjustsFontForContentSizeCategory = true
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(authorLabel)
        infoContainer.addSubview(textStack)

        bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
        bookmarkButton.tintColor = .secondaryLabel
        bookmarkButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        bookmarkButton.addTarget(self, action: #selector(toggleBookmark), for: .touchUpInside)
        infoContainer.addSubview(bookmarkButton)

        buildBadges()
        contentView.addSubview(badgeEffectView)

        infoHeightConstraint = infoContainer.heightAnchor.constraint(equalToConstant: 54)
        NSLayoutConstraint.activate([
            artworkView.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: infoContainer.topAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: artworkView.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: artworkView.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: artworkView.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: artworkView.bottomAnchor),

            infoContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            infoContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            infoContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            infoHeightConstraint,

            textStack.leadingAnchor.constraint(equalTo: infoContainer.leadingAnchor, constant: 10),
            textStack.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: bookmarkButton.leadingAnchor, constant: -6),

            bookmarkButton.trailingAnchor.constraint(equalTo: infoContainer.trailingAnchor, constant: -4),
            bookmarkButton.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 44),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 44),

            badgeEffectView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            badgeEffectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8)
        ])
    }

    private func buildBadges() {
        badgeEffectView.translatesAutoresizingMaskIntoConstraints = false
        badgeEffectView.clipsToBounds = true
        badgeEffectView.overrideUserInterfaceStyle = .dark

        badgeStack.axis = .horizontal
        badgeStack.alignment = .center
        badgeStack.spacing = 6
        badgeStack.translatesAutoresizingMaskIntoConstraints = false
        badgeEffectView.contentView.addSubview(badgeStack)

        pageBadge.axis = .horizontal
        pageBadge.alignment = .center
        pageBadge.spacing = 2
        pageBadge.addArrangedSubview(badgeIcon("square.stack.fill"))
        pageLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        pageLabel.textColor = .white
        pageBadge.addArrangedSubview(pageLabel)

        ugoiraBadge.axis = .horizontal
        ugoiraBadge.alignment = .center
        ugoiraBadge.addArrangedSubview(badgeIcon("play.fill"))

        aiBadge.axis = .horizontal
        aiBadge.alignment = .center
        let aiLabel = UILabel()
        aiLabel.text = "AI"
        aiLabel.font = .systemFont(ofSize: 10, weight: .bold)
        aiLabel.textColor = .white
        aiBadge.addArrangedSubview(aiLabel)

        [pageBadge, ugoiraBadge, aiBadge].forEach { badgeStack.addArrangedSubview($0) }
        badgeEffectView.isHidden = true

        NSLayoutConstraint.activate([
            badgeStack.leadingAnchor.constraint(equalTo: badgeEffectView.leadingAnchor, constant: 7),
            badgeStack.trailingAnchor.constraint(equalTo: badgeEffectView.trailingAnchor, constant: -7),
            badgeStack.topAnchor.constraint(equalTo: badgeEffectView.topAnchor, constant: 4),
            badgeStack.bottomAnchor.constraint(equalTo: badgeEffectView.bottomAnchor, constant: -4)
        ])
    }

    private func badgeIcon(_ name: String) -> UIImageView {
        let imageView = UIImageView(image: UIImage(systemName: name))
        imageView.tintColor = .white
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        imageView.setContentHuggingPriority(.required, for: .horizontal)
        return imageView
    }

    private func updateBookmarkAppearance() {
        bookmarkButton.setImage(
            UIImage(systemName: bookmarked ? "heart.fill" : "heart"),
            for: .normal
        )
        bookmarkButton.tintColor = bookmarked ? .systemPink : .secondaryLabel
        bookmarkButton.accessibilityLabel = bookmarked ? "取消收藏" : "收藏"
    }

    @objc private func toggleBookmark() {
        bookmarked.toggle()
        updateBookmarkAppearance()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIView.animate(
            springDuration: 0.32,
            bounce: 0.25,
            initialSpringVelocity: 0,
            delay: 0,
            options: [],
            animations: {
                self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.18, y: 1.18)
            },
            completion: { _ in
                UIView.animate(
                    springDuration: 0.32,
                    bounce: 0.25,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [],
                    animations: {
                        self.bookmarkButton.transform = .identity
                    },
                    completion: nil
                )
            }
        )
        onToggleBookmark?()
    }

    private static var titleFont: UIFont {
        let descriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .subheadline)
            .addingAttributes([
                .traits: [UIFontDescriptor.TraitKey.weight: UIFont.Weight.semibold]
            ])
        return UIFont(descriptor: descriptor, size: 0)
    }
}

// MARK: - NSFW mask

/// Frosted "starry" privacy mask for NSFW artwork.
///
/// `mask` layers an ultra-thin dark material blur, a tiled `MediaSpeckle`
/// texture and a sparse stardust emitter over the artwork. `replace` covers
/// the artwork with an opaque placeholder carrying a centered eye-slash
/// symbol. Any other mode (including `show`) keeps the view hidden, which
/// means no blur, no emitter and no extra rendering cost.
private final class NsfwStarMaskView: UIView {
    private enum Mode: String {
        case show
        case mask
        case replace
    }

    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let tintView = UIView()
    private let replacementBackground = UIView()
    private let placeholderImageView = UIImageView()
    private let emitterLayer = CAEmitterLayer()
    private var currentMode: Mode = .show

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Restores the zero-cost hidden state. Called from `prepareForReuse()`.
    func reset() {
        apply(mode: Mode.show.rawValue)
    }

    func apply(mode: String) {
        let resolved = Mode(rawValue: mode) ?? .show
        currentMode = resolved
        isHidden = resolved == .show
        guard resolved != .show else {
            stopEmitter()
            return
        }

        let isReplace = resolved == .replace
        blurView.isHidden = isReplace
        tintView.isHidden = isReplace
        replacementBackground.isHidden = !isReplace
        placeholderImageView.isHidden = !isReplace

        if isReplace {
            stopEmitter()
        } else {
            startEmitter()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        blurView.frame = bounds
        tintView.frame = bounds
        replacementBackground.frame = bounds

        let symbolSide = max(24, min(bounds.width, bounds.height) * 0.28)
        placeholderImageView.frame = CGRect(
            x: (bounds.width - symbolSide) / 2,
            y: (bounds.height - symbolSide) / 2,
            width: symbolSide,
            height: symbolSide
        )

        emitterLayer.frame = bounds
        emitterLayer.emitterPosition = CGPoint(x: bounds.midX, y: bounds.midY)
        emitterLayer.emitterSize = bounds.size
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopEmitter()
        } else if currentMode == .mask {
            startEmitter()
        }
    }

    private func buildView() {
        isHidden = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear

        blurView.isUserInteractionEnabled = false
        blurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(blurView)

        tintView.isUserInteractionEnabled = false
        tintView.backgroundColor = UIColor.black.withAlphaComponent(0.06)
        tintView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(tintView)

        replacementBackground.backgroundColor = .secondarySystemGroupedBackground
        replacementBackground.isHidden = true
        replacementBackground.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(replacementBackground)

        placeholderImageView.image = UIImage(systemName: "eye.slash.fill")
        placeholderImageView.tintColor = .secondaryLabel
        placeholderImageView.contentMode = .scaleAspectFit
        placeholderImageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
            pointSize: 30,
            weight: .semibold
        )
        placeholderImageView.isHidden = true
        addSubview(placeholderImageView)

        emitterLayer.emitterShape = .rectangle
        emitterLayer.emitterMode = .volume
        emitterLayer.birthRate = 0
        emitterLayer.emitterCells = [Self.makeStarCell()]
        layer.addSublayer(emitterLayer)
    }

    private func startEmitter() {
        guard !isHidden, window != nil else { return }
        if emitterLayer.birthRate == 0 {
            emitterLayer.beginTime = CACurrentMediaTime() - 2.0
            emitterLayer.birthRate = 1
        }
    }

    private func stopEmitter() {
        emitterLayer.birthRate = 0
    }

    private static func makeStarCell() -> CAEmitterCell {
        let cell = CAEmitterCell()
        cell.contents = starContents
        cell.contentsScale = 2
        cell.birthRate = 34
        cell.lifetime = 2.4
        cell.lifetimeRange = 0.9
        cell.velocity = 3.5
        cell.velocityRange = 3.5
        cell.emissionRange = .pi * 2
        cell.scale = 0.24
        cell.scaleRange = 0.22
        cell.alphaRange = 0.65
        cell.alphaSpeed = -0.35
        return cell
    }

    /// Soft round stardust sprite drawn once into a tiny bitmap.
    private static let starContents: CGImage? = {
        let size = CGSize(width: 10, height: 10)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cgContext = context.cgContext
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let colors = [
                UIColor.white.withAlphaComponent(0.95).cgColor,
                UIColor.white.withAlphaComponent(0).cgColor
            ] as CFArray
            guard let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0, 1]
            ) else { return }
            cgContext.drawRadialGradient(
                gradient,
                startCenter: center,
                startRadius: 0,
                endCenter: center,
                endRadius: size.width / 2,
                options: []
            )
        }
        return image.cgImage
    }()
}

