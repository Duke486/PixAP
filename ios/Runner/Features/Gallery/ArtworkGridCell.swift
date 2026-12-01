import UIKit

/// Content-level card. No glass effect or reflection is layered over artwork;
/// the only material is the small dark badge pill required for legibility.
final class ArtworkGridCell: UICollectionViewCell {
    static let reuseIdentifier = "ArtworkGridCell"

    private let artworkPlaceholder = UIView()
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
    private var loadGeneration = 0
    private var representedID: Int?
    private var bookmarked = false
    var onToggleBookmark: (() -> Void)?

    /// Exposed for Phase 4's native zoom transition source view provider.
    var transitionImageView: UIImageView { artworkView }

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

        artworkPlaceholder.backgroundColor = .tertiarySystemFill
        artworkPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkPlaceholder)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkView.backgroundColor = .clear
        artworkView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artworkView)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(nsfwOverlay)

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
        titleLabel.numberOfLines = 1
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

// MARK: - NSFW mask (1:1 port of `lib/component/nsfw_artwork.dart`)

/// Shared 30fps clock driving visible `NsfwDustCanvasView` instances with zero
/// overhead when no masked artwork is on screen.
private final class NsfwDustClock {
    static let shared = NsfwDustClock()
    private let subscribers = NSHashTable<NsfwDustCanvasView>.weakObjects()
    private var displayLink: CADisplayLink?

    func add(_ view: NsfwDustCanvasView) {
        subscribers.add(view)
        updateLink()
    }

    func remove(_ view: NsfwDustCanvasView) {
        subscribers.remove(view)
        updateLink()
    }

    private func updateLink() {
        let hasActive = subscribers.allObjects.contains { $0.window != nil && !$0.isHidden }
        if hasActive && displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 20, maximum: 60, preferred: 30)
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else if !hasActive, let link = displayLink {
            link.invalidate()
            displayLink = nil
        }
    }

    @objc private func tick() {
        let active = subscribers.allObjects.filter { $0.window != nil && !$0.isHidden }
        if active.isEmpty {
            updateLink()
            return
        }
        for view in active {
            view.setNeedsDisplay()
        }
    }
}

/// Exact CoreGraphics port of `_DustPainter` from `lib/component/nsfw_artwork.dart`.
private final class NsfwDustCanvasView: UIView {
    private struct Grain {
        let px: Double
        let py: Double
        let tx: Double
        let ty: Double
        let phase: Double
        let tone: Double
        let band: Int
    }

    private static let density = 0.023
    private static let dotSize = 1.638
    private static let spacing = 27.511
    private static let ridgeWidth = 4.230
    private static let scatter = 0.045
    private static let bend = 1.000
    private static let drift = 2.631
    private static let opacityScale = 1.240
    private static let pulse = 38.569
    private static let period = 7.191

    var seed: Int = 0 {
        didSet {
            guard seed != oldValue else { return }
            layoutSize = .zero
            setNeedsDisplay()
        }
    }

    private var layoutSize: CGSize = .zero
    private var grains: [Grain] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                NsfwDustClock.shared.remove(self)
            } else if window != nil {
                NsfwDustClock.shared.add(self)
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !isHidden {
            NsfwDustClock.shared.add(self)
            setNeedsDisplay()
        } else {
            NsfwDustClock.shared.remove(self)
        }
    }

    private func rebuildGrains(for size: CGSize) {
        layoutSize = size
        grains.removeAll(keepingCapacity: true)
        guard size.width > 4, size.height > 4 else { return }

        var state = UInt64(bitPattern: Int64(seed &* 2654435761 &+ 1013904223))
        if state == 0 { state = 0x9E3779B97F4A7C15 }
        func nextDouble() -> Double {
            state ^= state >> 12
            state ^= state << 25
            state ^= state >> 27
            let val = state &* 2685821657736338717
            return Double(val >> 11) / Double(1 << 53)
        }

        let w = Double(size.width)
        let h = Double(size.height)
        let maxCols = Int(floor(w / Self.spacing)) + 2
        let maxRows = Int(floor(h / Self.spacing)) + 2
        var centers: [(Double, Double)] = []
        centers.reserveCapacity((maxCols + 5) * (maxRows + 5))
        for y in -2...maxRows {
            for x in -2...maxCols {
                centers.append((
                    (Double(x) + nextDouble()) * Self.spacing,
                    (Double(y) + nextDouble()) * Self.spacing
                ))
            }
        }

        let count = min(3200, max(0, Int((w * h * Self.density).rounded())))
        grains.reserveCapacity(count)
        let maxAttempts = max(count * 12, 200)
        var attempts = 0
        let widthSq = Self.ridgeWidth * Self.ridgeWidth

        while grains.count < count && attempts < maxAttempts {
            attempts += 1
            let px = nextDouble() * (w + 16.0) - 8.0
            let py = nextDouble() * (h + 16.0) - 8.0
            let sx = px + 6.0 * sin(py / 18.0) * Self.bend
            let sy = py + 7.0 * sin(px / 24.0) * Self.bend

            var first = Double.greatestFiniteMagnitude
            var second = Double.greatestFiniteMagnitude
            var nearX = 0.0, nearY = 0.0
            var nextX = 0.0, nextY = 0.0

            for (cx, cy) in centers {
                let dx = sx - cx
                let dy = sy - cy
                let distSq = dx * dx + dy * dy
                if distSq < first {
                    second = first
                    nextX = nearX
                    nextY = nearY
                    first = distSq
                    nearX = cx
                    nearY = cy
                } else if distSq < second {
                    second = distSq
                    nextX = cx
                    nextY = cy
                }
            }

            let nx = nextX - nearX
            let ny = nextY - nearY
            let length = sqrt(nx * nx + ny * ny)
            guard length > 0.0001 else { continue }
            let edge = (second - first) / (2.0 * length)
            let accept = Self.scatter + (1.0 - Self.scatter) * exp(-(edge * edge) / widthSq)
            if nextDouble() > accept { continue }

            let tone = nextDouble()
            let band = min(7, max(0, Int(floor(tone * 8.0))))
            grains.append(Grain(
                px: px,
                py: py,
                tx: -ny / length,
                ty: nx / length,
                phase: nextDouble() * 2.0 * .pi,
                tone: tone,
                band: band
            ))
        }
        grains.sort { $0.tone < $1.tone }
    }

    override func draw(_ rect: CGRect) {
        guard let cg = UIGraphicsGetCurrentContext() else { return }
        if abs(layoutSize.width - bounds.width) > 0.5 || abs(layoutSize.height - bounds.height) > 0.5 {
            rebuildGrains(for: bounds.size)
        }
        guard !grains.isEmpty else { return }

        let animDisabled = UIAccessibility.isReduceMotionEnabled
        let progress = animDisabled ? 0.25 : fmod(CACurrentMediaTime(), Self.period) / Self.period
        let angle = progress * 2.0 * .pi

        var currentBand = -1
        for grain in grains {
            if grain.band != currentBand {
                currentBand = grain.band
                let rawAlpha = (55.0 + Double(currentBand) * 19.0 + Self.pulse * sin(angle + Double(currentBand))) * Self.opacityScale
                let clampedAlpha = min(255.0, max(0.0, rawAlpha.rounded())) / 255.0
                cg.setFillColor(UIColor(white: 1.0, alpha: CGFloat(clampedAlpha)).cgColor)
            }
            let flow = angle + grain.px / 36.0 + grain.py / 57.0
            let slide = 4.8 * sin(flow) + 1.4 * sin(angle + grain.phase)
            let x = grain.px + Self.drift * (grain.tx * slide + 2.8 * sin(angle + grain.py / 30.0))
            let y = grain.py + Self.drift * (grain.ty * slide + 2.8 * cos(angle + grain.px / 34.0))
            let diameter = (0.54 + Double(currentBand) * 0.064) * Self.dotSize
            let r = diameter * 0.5
            cg.fillEllipse(in: CGRect(x: x - r, y: y - r, width: diameter, height: diameter))
        }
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

