import UIKit

/// Content-level card. No glass effect or reflection is layered over artwork;
/// the only material is the small dark badge pill required for legibility.
final class ArtworkGridCell: UICollectionViewCell {
    static let reuseIdentifier = "ArtworkGridCell"

    private let artworkPlaceholder = UIView()
    private let artworkMediaContainer = UIView()
    private let artworkView = UIImageView()
    private let nsfwOverlay = NsfwStarMaskView()
    private let infoContainer = UIView()
    private let footerGlowView = UIImageView()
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
    private var titleTranslationHandle: TranslationHandle?
    private var loadGeneration = 0
    private var representedID: Int?
    private var bookmarked = false
    var onToggleBookmark: (() -> Void)?

    /// Exposed for Phase 4's native zoom transition source view provider.
    /// Wraps both `artworkView` and `nsfwOverlay` so masked NSFW cards retain
    /// their starry privacy mask seamlessly on frame 0 when dismissing back.
    var transitionImageView: UIView { artworkMediaContainer }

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
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        artworkView.image = nil
        artworkView.alpha = 1
        artworkView.isHidden = false
        footerGlowView.image = nil
        nsfwOverlay.reset()
        representedID = nil
        onToggleBookmark = nil
        titleLabel.text = nil
        authorLabel.text = nil
        bookmarkButton.transform = .identity
    }

    func cancelTranslation() {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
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
        footerGlowView.alpha = dark ? 0.28 : 0.21
        contentView.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    func configure(
        with item: ArtworkCardItem,
        config: FeedDisplayConfig,
        translationPriority: TranslationPriority = .normal,
        translationDebounceMs: Int = 200,
        onToggleBookmark: (() -> Void)? = nil
    ) {
        configure(
            with: item,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: config.effectiveNsfwMode,
            translationPriority: translationPriority,
            translationDebounceMs: translationDebounceMs,
            onToggleBookmark: onToggleBookmark
        )
    }

    func configure(
        with item: ArtworkCardItem,
        pureImageMode: Bool,
        showAIBadge: Bool,
        nsfwMode: String = "mask",
        translationPriority: TranslationPriority = .normal,
        translationDebounceMs: Int = 200,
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
        let cardW = bounds.width > 20 ? bounds.width : 175
        infoHeightConstraint.constant = Self.footerHeight(for: item.title, cardWidth: cardW, pureImageMode: pureImageMode)

        cancelTranslation()
        if !pureImageMode && !item.title.isEmpty && TranslationService.shared.canTranslate {
            let expectedID = item.id
            let originalTitle = item.title
            let ctx = TranslationContext(artworkTitle: nil, knownTags: item.tags, isR18: item.isNsfw ?? false)
            titleTranslationHandle = TranslationService.shared.translate(
                text: originalTitle,
                priority: translationPriority,
                context: ctx,
                debounceMs: translationDebounceMs
            ) { [weak self] result in
                guard let self, self.representedID == expectedID else { return }
                if case .translated(let translated, let fromCache) = result, translated != originalTitle {
                    let w = self.bounds.width > 20 ? self.bounds.width : 175
                    self.infoHeightConstraint.constant = Self.footerHeight(
                        for: translated,
                        cardWidth: w,
                        pureImageMode: self.infoContainer.isHidden
                    )
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.titleLabel,
                        newText: translated,
                        animated: !fromCache
                    )
                }
            }
        }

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

        // NSFW handling. `show` (or a non-NSFW work) leaves the overlay fully
        // hidden, so no blur, no emitter and no extra rendering cost.
        let effectiveMode = item.nsfw ? nsfwMode : "show"
        let replacesArtwork = effectiveMode == "replace"
        let needsBlur = effectiveMode == "mask"
        artworkView.isHidden = replacesArtwork
        nsfwOverlay.apply(mode: effectiveMode, seed: item.id)

        guard !replacesArtwork else {
            artworkView.image = nil
            footerGlowView.image = nil
            return
        }

        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) {
            artworkView.setArtworkImage(cached, animated: false)
            applyFooterGlow(from: cached, item: item, generation: generation, animated: false)
            return
        }

        artworkView.image = nil
        artworkView.alpha = 0
        footerGlowView.image = nil
        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur
        ) { [weak self] image in
            guard let self, self.loadGeneration == generation, self.representedID == item.id else { return }
            guard let image else { return }
            self.artworkView.setArtworkImage(image, animated: true)
            self.applyFooterGlow(from: image, item: item, generation: generation, animated: true)
        }
    }

    private func applyFooterGlow(from image: UIImage, item: ArtworkCardItem, generation: Int, animated: Bool) {
        guard !infoContainer.isHidden else { return }
        if let cachedGlow = NativeArtworkImageLoader.shared.cachedFooterGlow(path: item.imagePath, url: item.imageUrl) {
            footerGlowView.image = cachedGlow
            return
        }
        NativeArtworkImageLoader.shared.loadAmbientFooterGlow(
            from: image,
            path: item.imagePath,
            url: item.imageUrl
        ) { [weak self] glow in
            guard let self, self.loadGeneration == generation, self.representedID == item.id, let glow else { return }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                let targetAlpha = self.traitCollection.userInterfaceStyle == .dark ? 0.28 : 0.21
                self.footerGlowView.alpha = 0
                self.footerGlowView.image = glow
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                    self.footerGlowView.alpha = targetAlpha
                }
            } else {
                self.footerGlowView.image = glow
            }
        }
    }

    static func footerHeight(for title: String, cardWidth: CGFloat, pureImageMode: Bool) -> CGFloat {
        guard !pureImageMode else { return 0 }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 54 }
        let textWidth = max(60, cardWidth - 54)
        let singleLineWidth = ceil((trimmed as NSString).size(withAttributes: [.font: Self.titleFont]).width)
        return singleLineWidth > textWidth ? 72 : 54
    }

    static func preferredHeight(for item: ArtworkCardItem, width: CGFloat, pureImageMode: Bool) -> CGFloat {
        let safeWidth = max(width, 1)
        let ratio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
        let cappedRatio = min(ratio, 3)
        return safeWidth * cappedRatio + footerHeight(for: item.title, cardWidth: safeWidth, pureImageMode: pureImageMode)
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
        contentView.layer.cornerRadius = UIDevice.current.isPadOrMac ? 18 : 14
        contentView.layer.cornerCurve = .continuous
        contentView.layer.borderWidth = 0.5
        contentView.clipsToBounds = true
        updateCardElevation()
        addInteraction(UIPointerInteraction(delegate: self))

        artworkPlaceholder.backgroundColor = .tertiarySystemFill
        artworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkPlaceholder)

        artworkMediaContainer.backgroundColor = .clear
        artworkMediaContainer.clipsToBounds = true
        artworkMediaContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkMediaContainer)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.backgroundColor = .clear
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        artworkMediaContainer.addSubview(artworkView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        artworkMediaContainer.addSubview(nsfwOverlay)

        infoContainer.backgroundColor = .secondarySystemGroupedBackground
        infoContainer.clipsToBounds = true
        infoContainer.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(infoContainer)

        footerGlowView.contentMode = .scaleToFill
        footerGlowView.isUserInteractionEnabled = false
        footerGlowView.translatesAutoresizingMaskIntoConstraints = false
        infoContainer.addSubview(footerGlowView)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.distribution = .fill
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = Self.titleFont
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        authorLabel.font = .preferredFont(forTextStyle: .caption1)
        authorLabel.adjustsFontForContentSizeCategory = true
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1
        authorLabel.lineBreakMode = .byTruncatingTail
        authorLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        authorLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        authorLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(authorLabel)
        infoContainer.addSubview(textStack)

        bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
        bookmarkButton.tintColor = .secondaryLabel
        bookmarkButton.setContentHuggingPriority(.required, for: .horizontal)
        bookmarkButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        bookmarkButton.addTarget(self, action: #selector(toggleBookmark), for: .touchUpInside)
        infoContainer.addSubview(bookmarkButton)

        buildBadges()
        contentView.addSubview(badgeEffectView)

        infoHeightConstraint = infoContainer.heightAnchor.constraint(equalToConstant: 54)
        NSLayoutConstraint.activate([
            artworkPlaceholder.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkPlaceholder.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkPlaceholder.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkPlaceholder.bottomAnchor.constraint(equalTo: infoContainer.topAnchor),

            artworkMediaContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            artworkMediaContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artworkMediaContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            artworkMediaContainer.bottomAnchor.constraint(equalTo: infoContainer.topAnchor),

            artworkView.topAnchor.constraint(equalTo: artworkMediaContainer.topAnchor),
            artworkView.leadingAnchor.constraint(equalTo: artworkMediaContainer.leadingAnchor),
            artworkView.trailingAnchor.constraint(equalTo: artworkMediaContainer.trailingAnchor),
            artworkView.bottomAnchor.constraint(equalTo: artworkMediaContainer.bottomAnchor),

            nsfwOverlay.topAnchor.constraint(equalTo: artworkMediaContainer.topAnchor),
            nsfwOverlay.leadingAnchor.constraint(equalTo: artworkMediaContainer.leadingAnchor),
            nsfwOverlay.trailingAnchor.constraint(equalTo: artworkMediaContainer.trailingAnchor),
            nsfwOverlay.bottomAnchor.constraint(equalTo: artworkMediaContainer.bottomAnchor),

            infoContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            infoContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            infoContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            infoHeightConstraint,

            footerGlowView.topAnchor.constraint(equalTo: infoContainer.topAnchor),
            footerGlowView.leadingAnchor.constraint(equalTo: infoContainer.leadingAnchor),
            footerGlowView.trailingAnchor.constraint(equalTo: infoContainer.trailingAnchor),
            footerGlowView.bottomAnchor.constraint(equalTo: infoContainer.bottomAnchor),

            textStack.leadingAnchor.constraint(equalTo: infoContainer.leadingAnchor, constant: 10),
            textStack.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            textStack.trailingAnchor.constraint(equalTo: bookmarkButton.leadingAnchor, constant: -2),

            bookmarkButton.trailingAnchor.constraint(equalTo: infoContainer.trailingAnchor, constant: -4),
            bookmarkButton.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 38),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 40),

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

// MARK: - NSFW mask (GPU-composited tileable starry dust matching `lib/component/nsfw_artwork.dart`)

/// Pre-bakes seamless periodic Voronoi-ridge starry dust textures once per app
/// session so every visible `NsfwStarMaskView` shares the exact same GPU
/// texture via `CAReplicatorLayer` with zero `CADisplayLink`, zero `draw(_:)`,
/// and zero main-thread CPU cost per frame.
private final class NsfwStarTileLibrary {
    static let shared = NsfwStarTileLibrary()

    struct TilePair {
        let near: CGImage
        let far: CGImage
    }

    /// Periodic tile side in points (9 × 27.555pt = 248pt for seamless toroidal Voronoi wrap).
    static let tileSide: CGFloat = 248
    private static let gridCount = 9
    private static let tileScale: CGFloat = 2.0

    private let lock = NSLock()
    private var variants: [TilePair] = []

    func tilePair(forSeed seed: Int) -> TilePair {
        lock.lock()
        if !variants.isEmpty {
            let idx = abs(seed) % variants.count
            let pair = variants[idx]
            lock.unlock()
            return pair
        }
        lock.unlock()

        // Generate the primary seamless pair synchronously once (~2ms with 3x3
        // periodic neighborhood lookup) so frame 0 on first presentation / zoom
        // dismiss renders the starry mask with zero delay, then prewarm variant 2
        // in the background.
        let primary = Self.renderTilePair(seed: 1337)
        lock.lock()
        if variants.isEmpty {
            variants.append(primary)
        }
        let result = variants[0]
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let secondary = Self.renderTilePair(seed: 7919)
            guard let self else { return }
            self.lock.lock()
            if self.variants.count < 2 {
                self.variants.append(secondary)
            }
            self.lock.unlock()
        }
        return result
    }

    private static func renderTilePair(seed: Int) -> TilePair {
        let side = Double(tileSide)
        let cellCount = gridCount
        let spacing = side / Double(cellCount)
        let ridgeWidth = 4.230
        let widthSq = ridgeWidth * ridgeWidth
        let scatter = 0.045
        let dotSize = 1.638
        let opacityScale = 1.240

        var state = UInt64(bitPattern: Int64(seed &* 2654435761 &+ 1013904223))
        if state == 0 { state = 0x9E3779B97F4A7C15 }
        func nextDouble() -> Double {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let val = state &* 2685821657736338717
            return Double(val >> 11) / Double(1 << 53)
        }

        // One Voronoi center per grid cell, wrapped toroidally across [0, side).
        var centersX = [Double](repeating: 0, count: cellCount * cellCount)
        var centersY = [Double](repeating: 0, count: cellCount * cellCount)
        for gy in 0..<cellCount {
            for gx in 0..<cellCount {
                let i = gy * cellCount + gx
                centersX[i] = (Double(gx) + nextDouble()) * spacing
                centersY[i] = (Double(gy) + nextDouble()) * spacing
            }
        }

        struct BakedGrain {
            let x: Double
            let y: Double
            let diameter: Double
            let alpha: Double
            let isNear: Bool
        }

        // Match Flutter density (~0.023 grains / pt^2 -> ~1415 grains per 248x248 tile).
        let targetCount = 1380
        var grains: [BakedGrain] = []
        grains.reserveCapacity(targetCount)

        let maxAttempts = targetCount * 8
        var attempts = 0
        let twoPiOverSide = (2.0 * Double.pi) / side

        while grains.count < targetCount && attempts < maxAttempts {
            attempts += 1
            let px = nextDouble() * side
            let py = nextDouble() * side
            // Periodic sinusoidal bend so ridge curvature wraps seamlessly at tile boundaries.
            var sx = px + 6.0 * sin(py * twoPiOverSide * 2.0)
            var sy = py + 7.0 * sin(px * twoPiOverSide * 2.0)
            if sx < 0 { sx += side } else if sx >= side { sx -= side }
            if sy < 0 { sy += side } else if sy >= side { sy -= side }

            let baseGX = min(cellCount - 1, max(0, Int(sx / spacing)))
            let baseGY = min(cellCount - 1, max(0, Int(sy / spacing)))

            var first = Double.greatestFiniteMagnitude
            var second = Double.greatestFiniteMagnitude
            var nearDX = 0.0, nearDY = 0.0
            var nextDX = 0.0, nextDY = 0.0

            // 3x3 periodic neighborhood search: exact nearest two centers in O(9).
            for oy in -1...1 {
                var nyCell = baseGY + oy
                var wrapY = 0.0
                if nyCell < 0 { nyCell += cellCount; wrapY = -side }
                else if nyCell >= cellCount { nyCell -= cellCount; wrapY = side }

                for ox in -1...1 {
                    var nxCell = baseGX + ox
                    var wrapX = 0.0
                    if nxCell < 0 { nxCell += cellCount; wrapX = -side }
                    else if nxCell >= cellCount { nxCell -= cellCount; wrapX = side }

                    let idx = nyCell * cellCount + nxCell
                    let dx = (centersX[idx] + wrapX) - sx
                    let dy = (centersY[idx] + wrapY) - sy
                    let distSq = dx * dx + dy * dy
                    if distSq < first {
                        second = first
                        nextDX = nearDX
                        nextDY = nearDY
                        first = distSq
                        nearDX = dx
                        nearDY = dy
                    } else if distSq < second {
                        second = distSq
                        nextDX = dx
                        nextDY = dy
                    }
                }
            }

            let nx = nextDX - nearDX
            let ny = nextDY - nearDY
            let length = sqrt(nx * nx + ny * ny)
            guard length > 0.0001 else { continue }
            let edge = (second - first) / (2.0 * length)
            let accept = scatter + (1.0 - scatter) * exp(-(edge * edge) / widthSq)
            if nextDouble() > accept { continue }

            let tone = nextDouble()
            let band = min(7, max(0, Int(floor(tone * 8.0))))
            let rawAlpha = (58.0 + Double(band) * 20.0) * opacityScale
            let alpha = min(255.0, max(0.0, rawAlpha)) / 255.0
            let diameter = (0.56 + Double(band) * 0.066) * dotSize
            grains.append(BakedGrain(x: px, y: py, diameter: diameter, alpha: alpha, isNear: band >= 4))
        }

        func renderPlane(isNear: Bool) -> CGImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = tileScale
            format.opaque = false
            let img = UIGraphicsImageRenderer(size: CGSize(width: tileSide, height: tileSide), format: format).image { ctx in
                let cg = ctx.cgContext
                for g in grains where g.isNear == isNear {
                    cg.setFillColor(UIColor(white: 1.0, alpha: CGFloat(g.alpha)).cgColor)
                    let r = g.diameter * 0.5
                    let rect = CGRect(x: g.x - r, y: g.y - r, width: g.diameter, height: g.diameter)
                    cg.fillEllipse(in: rect)
                    // Wrap edge grains across opposite tile borders for 100% seamless tiling.
                    if g.x - r < 0 {
                        cg.fillEllipse(in: rect.offsetBy(dx: side, dy: 0))
                    } else if g.x + r > side {
                        cg.fillEllipse(in: rect.offsetBy(dx: -side, dy: 0))
                    }
                    if g.y - r < 0 {
                        cg.fillEllipse(in: rect.offsetBy(dx: 0, dy: side))
                    } else if g.y + r > side {
                        cg.fillEllipse(in: rect.offsetBy(dx: 0, dy: -side))
                    }
                }
            }
            return img.cgImage!
        }

        return TilePair(near: renderPlane(isNear: true), far: renderPlane(isNear: false))
    }
}

/// Pure-GPU tiled starry dust overlay driven entirely by CoreAnimation render-server
/// animations on shared `CAReplicatorLayer` instances (zero main-thread CPU per frame).
private final class NsfwDustCanvasView: UIView {
    private let nearPlane = TiledStarPlaneLayer()
    private let farPlane = TiledStarPlaneLayer()
    private var appliedSeed: Int = Int.min
    private var lastLayoutSize: CGSize = .zero
    private var animationsActive = false

    var seed: Int = 0 {
        didSet {
            guard seed != oldValue else { return }
            applySeedTexturesAndOffsets()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.addSublayer(farPlane)
        layer.addSublayer(nearPlane)
        applySeedTexturesAndOffsets()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHidden: Bool {
        didSet {
            updateAnimationState()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateAnimationState()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        if abs(size.width - lastLayoutSize.width) > 0.5 || abs(size.height - lastLayoutSize.height) > 0.5 {
            lastLayoutSize = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let pad = NsfwStarTileLibrary.tileSide
            let expanded = CGRect(x: -pad, y: -pad, width: size.width + pad * 2, height: size.height + pad * 2)
            nearPlane.configureLayout(bounds: expanded)
            farPlane.configureLayout(bounds: expanded)
            applyPlaneBasePositions()
            CATransaction.commit()
        }
        updateAnimationState()
    }

    private func applySeedTexturesAndOffsets() {
        appliedSeed = seed
        let pair = NsfwStarTileLibrary.shared.tilePair(forSeed: seed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        nearPlane.setTileImage(pair.near)
        farPlane.setTileImage(pair.far)
        applyPlaneBasePositions()
        CATransaction.commit()
    }

    private func applyPlaneBasePositions() {
        let side = NsfwStarTileLibrary.tileSide
        let u = abs(seed &* 2654435761)
        let offX1 = CGFloat(u % 199) / 199.0 * (side * 0.72)
        let offY1 = CGFloat((u / 199) % 197) / 197.0 * (side * 0.72)
        let offX2 = CGFloat((u / 39203) % 193) / 193.0 * (side * 0.72)
        let offY2 = CGFloat((u / 7) % 191) / 191.0 * (side * 0.72)
        nearPlane.frame.origin = CGPoint(x: -side + offX1, y: -side + offY1)
        farPlane.frame.origin = CGPoint(x: -side + offX2, y: -side + offY2)
    }

    private func updateAnimationState() {
        let shouldAnimate = window != nil && !isHidden && !UIAccessibility.isReduceMotionEnabled && bounds.width > 1
        if shouldAnimate {
            guard !animationsActive else { return }
            animationsActive = true
            let phase = Double(abs(seed) % 37) * 0.19

            nearPlane.startDrift(
                dx: 8.5,
                dy: 6.2,
                driftDuration: 7.2,
                minOpacity: 0.74,
                maxOpacity: 1.0,
                pulseDuration: 3.6,
                phaseOffset: phase
            )
            farPlane.startDrift(
                dx: -6.4,
                dy: 7.4,
                driftDuration: 9.6,
                minOpacity: 0.48,
                maxOpacity: 0.86,
                pulseDuration: 4.8,
                phaseOffset: phase + 1.4
            )
        } else if animationsActive {
            animationsActive = false
            nearPlane.stopDrift()
            farPlane.stopDrift()
        }
    }
}

/// Nested horizontal + vertical `CAReplicatorLayer` tiling a single shared
/// 248×248pt `CGImage` on the GPU with zero per-cell bitmap allocation.
private final class TiledStarPlaneLayer: CALayer {
    private let colReplicator = CAReplicatorLayer()
    private let rowReplicator = CAReplicatorLayer()
    private let tileLayer = CALayer()

    override init() {
        super.init()
        let side = NsfwStarTileLibrary.tileSide
        tileLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        tileLayer.anchorPoint = .zero
        tileLayer.position = .zero
        tileLayer.contentsScale = 2.0
        tileLayer.contentsGravity = .resize

        rowReplicator.anchorPoint = .zero
        rowReplicator.position = .zero
        rowReplicator.instanceTransform = CATransform3DMakeTranslation(side, 0, 0)
        rowReplicator.addSublayer(tileLayer)

        colReplicator.anchorPoint = .zero
        colReplicator.position = .zero
        colReplicator.instanceTransform = CATransform3DMakeTranslation(0, side, 0)
        colReplicator.addSublayer(rowReplicator)

        addSublayer(colReplicator)
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setTileImage(_ image: CGImage) {
        tileLayer.contents = image
    }

    func configureLayout(bounds expanded: CGRect) {
        let side = NsfwStarTileLibrary.tileSide
        self.bounds = CGRect(origin: .zero, size: expanded.size)
        let cols = max(1, Int(ceil(expanded.width / side)))
        let rows = max(1, Int(ceil(expanded.height / side)))
        rowReplicator.instanceCount = cols
        colReplicator.instanceCount = rows
    }

    func startDrift(
        dx: CGFloat,
        dy: CGFloat,
        driftDuration: CFTimeInterval,
        minOpacity: Float,
        maxOpacity: Float,
        pulseDuration: CFTimeInterval,
        phaseOffset: CFTimeInterval
    ) {
        let pathAnim = CAKeyframeAnimation(keyPath: "transform.translation")
        pathAnim.values = [
            NSValue(cgSize: CGSize(width: 0, height: 0)),
            NSValue(cgSize: CGSize(width: dx, height: dy * 0.45)),
            NSValue(cgSize: CGSize(width: dx * 0.3, height: dy)),
            NSValue(cgSize: CGSize(width: -dx * 0.75, height: dy * 0.4)),
            NSValue(cgSize: CGSize(width: -dx * 0.4, height: -dy * 0.8)),
            NSValue(cgSize: CGSize(width: 0, height: 0))
        ]
        pathAnim.calculationMode = .cubicPaced
        pathAnim.duration = driftDuration
        pathAnim.timeOffset = phaseOffset
        pathAnim.repeatCount = .infinity
        pathAnim.isRemovedOnCompletion = false
        add(pathAnim, forKey: "nsfwStarDrift")

        let pulseAnim = CABasicAnimation(keyPath: "opacity")
        pulseAnim.fromValue = minOpacity
        pulseAnim.toValue = maxOpacity
        pulseAnim.duration = pulseDuration
        pulseAnim.timeOffset = phaseOffset
        pulseAnim.autoreverses = true
        pulseAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulseAnim.repeatCount = .infinity
        pulseAnim.isRemovedOnCompletion = false
        add(pulseAnim, forKey: "nsfwStarPulse")
    }

    func stopDrift() {
        removeAnimation(forKey: "nsfwStarDrift")
        removeAnimation(forKey: "nsfwStarPulse")
    }
}

/// Starry privacy mask for NSFW artwork, 1:1 matching `lib/component/nsfw_artwork.dart`.
final class NsfwStarMaskView: UIView {
    private enum Mode: String {
        case show
        case mask
        case replace
    }

    private let tintView = UIView()
    private let dustCanvas = NsfwDustCanvasView()
    private let replacementBackground = UIView()
    private let placeholderImageView = UIImageView()
    private var currentMode: Mode = .show

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reset() {
        apply(mode: Mode.show.rawValue, seed: 0)
    }

    func apply(mode: String, seed: Int = 0) {
        let resolved = Mode(rawValue: mode) ?? .show
        currentMode = resolved
        isHidden = resolved == .show
        guard resolved != .show else {
            dustCanvas.isHidden = true
            return
        }

        let isReplace = resolved == .replace
        tintView.isHidden = isReplace
        dustCanvas.seed = seed
        dustCanvas.isHidden = isReplace
        replacementBackground.isHidden = !isReplace
        placeholderImageView.isHidden = !isReplace
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        tintView.frame = bounds
        dustCanvas.frame = bounds
        replacementBackground.frame = bounds

        let symbolSide = max(24, min(bounds.width, bounds.height) * 0.28)
        placeholderImageView.frame = CGRect(
            x: (bounds.width - symbolSide) / 2,
            y: (bounds.height - symbolSide) / 2,
            width: symbolSide,
            height: symbolSide
        )
    }

    private func buildView() {
        isHidden = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear

        tintView.isUserInteractionEnabled = false
        tintView.backgroundColor = UIColor(
            red: 0x28 / 255.0,
            green: 0x28 / 255.0,
            blue: 0x30 / 255.0,
            alpha: 0.056
        )
        tintView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(tintView)

        dustCanvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(dustCanvas)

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
    }
}

extension ArtworkGridCell: UIPointerInteractionDelegate {
    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        let params = UIPreviewParameters()
        params.visiblePath = UIBezierPath(
            roundedRect: contentView.bounds,
            cornerRadius: contentView.layer.cornerRadius
        )
        let preview = UITargetedPreview(view: contentView, parameters: params)
        return UIPointerStyle(effect: .hover(preview, preferredTintMode: .none, prefersShadow: true, prefersScaledContent: false))
    }
}

