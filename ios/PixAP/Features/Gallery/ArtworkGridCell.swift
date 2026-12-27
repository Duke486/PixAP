import PixAPCore
import UIKit

/// Content-level card. No glass effect or reflection is layered over artwork;
/// the only material is the small dark badge pill required for legibility.
final class ArtworkGridCell: UICollectionViewCell {
    static let reuseIdentifier = "ArtworkGridCell"

    private let artworkPlaceholder = UIView()
    private let artworkMediaContainer = UIView()
    private let artworkView = UIImageView()
    private let holidayOverlay = HolidayCardOverlayView()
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
    private let shelfProgressTrack = UIView()
    private let shelfProgressFill = UIView()
    private var shelfProgressFillWidth: NSLayoutConstraint?

    private var infoHeightConstraint: NSLayoutConstraint!
    private var imageToken: UUID?
    private var footerGlowToken: UUID?
    private var titleTranslationHandle: TranslationHandle?
    private var pendingTranslationParams: (id: Int, title: String, isR18: Bool, priority: TranslationPriority, debounceMs: Int)?
    private var hasResolvedTranslation = false
    private var loadGeneration = 0
    private var representedID: Int?
    private var representedTitle: String = ""
    private var hideAuthorName = false
    private var bookmarked = false
    private var lastShadowBounds: CGRect = .zero
    private var lastBadgeHeight: CGFloat = -1
    var onToggleBookmark: (() -> Void)?
    // 用户决策：长按爱心直接执行私密收藏，并弹出底部轻提示「已私密收藏」。
    var onPrivateBookmark: (() -> Void)?

    /// Exposed so card-level direct-download long-press gesture excludes the heart button region.
    var bookmarkHitTargetView: UIView { bookmarkButton }

    /// Exposed for Phase 4's native zoom transition source view provider.
    /// Wraps both `artworkView` and `nsfwOverlay` so masked NSFW cards retain
    /// their starry privacy mask seamlessly on frame 0 when dismissing back.
    var transitionImageView: UIView { artworkMediaContainer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildView()
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (self: Self, previousTraits) in
            if self.traitCollection.userInterfaceStyle != previousTraits.userInterfaceStyle {
                self.updateCardElevation()
                self.updateBookmarkAppearance()
            }
            if self.traitCollection.preferredContentSizeCategory != previousTraits.preferredContentSizeCategory {
                self.refreshTypographyForContentSizeCategory()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        titleTranslationHandle?.cancel()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        NativeArtworkImageLoader.shared.cancel(footerGlowToken)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadGeneration += 1
        pendingTranslationParams = nil
        hasResolvedTranslation = false
        cancelTranslation()
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        NativeArtworkImageLoader.shared.cancel(footerGlowToken)
        footerGlowToken = nil
        artworkView.layer.removeAllAnimations()
        artworkView.image = nil
        artworkView.alpha = 1
        artworkView.isHidden = false
        footerGlowView.layer.removeAllAnimations()
        footerGlowView.image = nil
        footerGlowView.alpha = traitCollection.userInterfaceStyle == .dark ? 0.28 : 0.21
        holidayOverlay.reset()
        nsfwOverlay.reset()
        representedID = nil
        representedTitle = ""
        hideAuthorName = false
        onToggleBookmark = nil
        onPrivateBookmark = nil
        titleLabel.text = nil
        authorLabel.text = nil
        bookmarkButton.layer.removeAllAnimations()
        bookmarkButton.transform = .identity
        shelfProgressTrack.isHidden = true
    }

    func cancelTranslation() {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        TranslationRevealAnimator.cancelAnimations(on: titleLabel)
    }

    /// Re-triggers title translation if a previous request was cancelled by `didEndDisplaying`
    /// (e.g. during prefetching, initial offset adjustment, or bounce scrolling) and the cell
    /// is now displayed without a fresh `cellForItemAt` call.
    func ensureTranslationIfNeeded() {
        guard !infoContainer.isHidden,
              !hasResolvedTranslation,
              titleTranslationHandle == nil,
              let params = pendingTranslationParams,
              representedID == params.id,
              !params.title.isEmpty,
              TranslationService.shared.canTranslate else {
            return
        }

        let expectedID = params.id
        let originalTitle = params.title
        // Share batch key & cache across feed cards so visible titles pack into 1-2 SSE-streamed calls.
        let ctx = TranslationContext(artworkTitle: nil, knownTags: [], isR18: params.isR18)
        var completedSynchronously = false
        let handle = TranslationService.shared.translate(
            text: originalTitle,
            priority: params.priority,
            context: ctx,
            debounceMs: params.debounceMs
        ) { [weak self] result in
            completedSynchronously = true
            guard let self, self.representedID == expectedID else { return }
            self.titleTranslationHandle = nil
            switch result {
            case .translated(let translated, let fromCache):
                self.hasResolvedTranslation = true
                if translated != originalTitle {
                    let w = self.bounds.width > 20 ? self.bounds.width : 175
                    let nextFooterH = Self.footerHeight(
                        for: translated,
                        cardWidth: w,
                        pureImageMode: self.infoContainer.isHidden,
                        hideAuthorName: self.hideAuthorName
                    )
                    if abs(self.infoHeightConstraint.constant - nextFooterH) > 0.5 {
                        self.infoHeightConstraint.constant = nextFooterH
                    }
                    TranslationRevealAnimator.applyMagicSweep(
                        to: self.titleLabel,
                        newText: translated,
                        animated: !fromCache
                    )
                }
            case .skipped:
                self.hasResolvedTranslation = true
            case .fallbackOriginal:
                // Leave `hasResolvedTranslation = false` so returning from detail or retrying later can recover.
                break
            }
        }
        if !completedSynchronously {
            titleTranslationHandle = handle
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !infoContainer.isHidden, bounds.width > 20, let displayedTitle = titleLabel.text, !displayedTitle.isEmpty {
            let measured = Self.footerHeight(
                for: displayedTitle, cardWidth: bounds.width,
                pureImageMode: false, hideAuthorName: hideAuthorName
            )
            if abs(infoHeightConstraint.constant - measured) > 0.5 {
                infoHeightConstraint.constant = measured
            }
        }
        let containerWidth = superview?.bounds.width ?? window?.bounds.width ?? 0
        let isWideLayout = containerWidth > 0 ? (containerWidth >= 600) : UIDevice.current.isPadOrMac
        let targetCornerRadius: CGFloat = PixAPLayoutTokens.cardCornerRadius(isPadLayout: isWideLayout)
        if contentView.layer.cornerRadius != targetCornerRadius {
            contentView.layer.cornerRadius = targetCornerRadius
            lastShadowBounds = .zero
        }
        let badgeH = badgeEffectView.bounds.height
        if abs(badgeH - lastBadgeHeight) > 0.5 {
            lastBadgeHeight = badgeH
            badgeEffectView.layer.cornerRadius = badgeH / 2
        }
        if traitCollection.userInterfaceStyle == .dark {
            if layer.shadowPath != nil {
                layer.shadowPath = nil
            }
            lastShadowBounds = .zero
        } else if bounds != lastShadowBounds {
            lastShadowBounds = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: contentView.layer.cornerRadius).cgPath
        }
    }

    private func updateCardElevation() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // 用户决策：OLED 纯黑深色模式下关闭不可见的黑色投影以减少每张卡片的 GPU 阴影合成开销。
        layer.shadowOpacity = dark ? 0 : PixAPLayoutTokens.cardShadowOpacityLight
        if dark {
            layer.shadowPath = nil
            lastShadowBounds = .zero
        } else if !bounds.isEmpty {
            lastShadowBounds = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: contentView.layer.cornerRadius).cgPath
        }
        footerGlowView.alpha = dark ? 0.28 : 0.21
        contentView.layer.borderColor = (dark ? UIColor.white.withAlphaComponent(0.08) : UIColor.black.withAlphaComponent(0.05)).cgColor
    }

    private func refreshTypographyForContentSizeCategory() {
        titleLabel.font = Self.titleFont
        authorLabel.font = Self.authorFont
        if !infoContainer.isHidden {
            let cardW = bounds.width > 20 ? bounds.width : 175
            infoHeightConstraint.constant = Self.footerHeight(
                for: representedTitle,
                cardWidth: cardW,
                pureImageMode: false,
                hideAuthorName: hideAuthorName
            )
        }
    }

    func configure(
        with item: ArtworkCardItem,
        config: FeedDisplayConfig,
        translationPriority: TranslationPriority = .normal,
        translationDebounceMs: Int = 200,
        hideAuthorName: Bool = false,
        displayTitle: String? = nil,
        shelfProgress: Double? = nil,
        onToggleBookmark: (() -> Void)? = nil,
        onPrivateBookmark: (() -> Void)? = nil
    ) {
        configure(
            with: item,
            pureImageMode: config.pureImageMode,
            showAIBadge: config.showAIBadge,
            nsfwMode: config.effectiveNsfwMode,
            translationPriority: translationPriority,
            translationDebounceMs: translationDebounceMs,
            hideAuthorName: hideAuthorName,
            displayTitle: displayTitle,
            shelfProgress: shelfProgress,
            onToggleBookmark: onToggleBookmark,
            onPrivateBookmark: onPrivateBookmark
        )
    }

    func configure(
        with item: ArtworkCardItem,
        pureImageMode: Bool,
        showAIBadge: Bool,
        nsfwMode: String = "mask",
        translationPriority: TranslationPriority = .normal,
        translationDebounceMs: Int = 200,
        hideAuthorName: Bool = false,
        displayTitle: String? = nil,
        shelfProgress: Double? = nil,
        onToggleBookmark: (() -> Void)? = nil,
        onPrivateBookmark: (() -> Void)? = nil
    ) {
        let resolvedTitle = (displayTitle?.isEmpty == false) ? displayTitle! : item.title
        representedID = item.id
        representedTitle = resolvedTitle
        self.hideAuthorName = hideAuthorName
        self.onToggleBookmark = onToggleBookmark
        self.onPrivateBookmark = onPrivateBookmark
        bookmarked = item.isBookmarked
        accessibilityIdentifier = "artwork-cell-\(item.id)"

        titleLabel.font = Self.titleFont
        authorLabel.font = Self.authorFont
        titleLabel.text = resolvedTitle
        titleLabel.isHidden = resolvedTitle.isEmpty
        authorLabel.text = hideAuthorName ? nil : item.authorName
        authorLabel.isHidden = hideAuthorName || item.authorName.isEmpty
        updateBookmarkAppearance()

        infoContainer.isHidden = pureImageMode
        let cardW = bounds.width > 20 ? bounds.width : 175
        infoHeightConstraint.constant = Self.footerHeight(
            for: resolvedTitle, cardWidth: cardW, pureImageMode: pureImageMode, hideAuthorName: hideAuthorName
        )
        applyShelfProgress(shelfProgress)

        cancelTranslation()
        hasResolvedTranslation = false
        pendingTranslationParams = (!pureImageMode && !resolvedTitle.isEmpty)
            ? (id: item.id, title: resolvedTitle, isR18: item.isNsfw ?? false, priority: translationPriority, debounceMs: translationDebounceMs)
            : nil
        ensureTranslationIfNeeded()

        let showsPages = item.pageCount > 1
        pageLabel.text = "\(item.pageCount)"
        pageBadge.isHidden = !showsPages
        ugoiraBadge.isHidden = !item.isUgoira
        aiBadge.isHidden = !(item.isAI && showAIBadge)
        let showsBadge = showsPages || item.isUgoira || (item.isAI && showAIBadge)
        badgeEffectView.isHidden = !showsBadge
        if showsBadge {
            setNeedsLayout()
        }

        loadGeneration += 1
        let generation = loadGeneration
        NativeArtworkImageLoader.shared.cancel(imageToken)
        imageToken = nil
        NativeArtworkImageLoader.shared.cancel(footerGlowToken)
        footerGlowToken = nil

        // 4-dimension content masking (R-18, R-18G, Spoiler, AI) with legacy NSFW fallback.
        // `show` leaves the overlay fully hidden, so no blur, no emitter, and no extra cost.
        let effectiveMode = item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
        let replacesArtwork = effectiveMode == "replace"
        let needsBlur = effectiveMode == "mask"
        artworkView.isHidden = replacesArtwork
        nsfwOverlay.apply(mode: effectiveMode, seed: item.id)

        guard !replacesArtwork else {
            artworkView.image = nil
            footerGlowView.image = nil
            holidayOverlay.reset()
            return
        }

        let activeHoliday = needsBlur ? nil : PixAPRuntime.shared.settings.activeHoliday()
        let isDemoMode = PixAPRuntime.shared.isDemoMode
        let maxPixelDim = targetMaxPixelDimension(for: item)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            maxPixelDimension: maxPixelDim
        ) {
            artworkView.setArtworkImage(cached, animated: false)
            applyFooterGlow(from: cached, item: item, generation: generation, animated: false)
            holidayOverlay.configure(
                image: cached,
                illustId: item.id,
                isR18Artwork: item.isNsfw ?? false,
                festival: activeHoliday,
                isDemoMode: isDemoMode
            )
            return
        }

        artworkView.image = nil
        artworkView.alpha = 0
        footerGlowView.image = nil
        holidayOverlay.reset()
        imageToken = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            maxPixelDimension: maxPixelDim,
            associatedView: artworkView
        ) { [weak self] image in
            guard let self, self.loadGeneration == generation, self.representedID == item.id else { return }
            guard let image else { return }
            self.artworkView.setArtworkImage(image, animated: true)
            self.applyFooterGlow(from: image, item: item, generation: generation, animated: true)
            self.holidayOverlay.configure(
                image: image,
                illustId: item.id,
                isR18Artwork: item.isNsfw ?? false,
                festival: needsBlur ? nil : PixAPRuntime.shared.settings.activeHoliday(),
                isDemoMode: PixAPRuntime.shared.isDemoMode
            )
        }
    }

    /// Computes a deterministic ImageIO downsample target for this waterfall card so
    /// 4K source previews decode into a ~2MB Retina thumbnail instead of a 48MB RGBA bitmap.
    static func targetMaxPixelDimension(
        for item: ArtworkCardItem,
        cardWidth: CGFloat,
        displayScale: CGFloat
    ) -> CGFloat {
        let ratio = min(max(CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1)), 0.4), 3.0)
        let cardHeight = cardWidth * ratio
        let scale = max(displayScale, 2.0)
        let rawMax = ceil(max(cardWidth, cardHeight) * scale * 1.15)
        // Quantize to clean buckets so pre-layout, prefetch, and post-layout configures hit the exact same cache key.
        if rawMax <= 512 { return 512 }
        if rawMax <= 768 { return 768 }
        if rawMax <= 1024 { return 1024 }
        return 1440
    }

    private func targetMaxPixelDimension(for item: ArtworkCardItem) -> CGFloat {
        let cardWidth = bounds.width > 20 ? bounds.width : (UIDevice.current.isPadOrMac ? 240 : 185)
        return Self.targetMaxPixelDimension(
            for: item,
            cardWidth: cardWidth,
            displayScale: traitCollection.displayScale
        )
    }

    private func applyFooterGlow(from image: UIImage, item: ArtworkCardItem, generation: Int, animated: Bool) {
        guard !infoContainer.isHidden else { return }
        if let cachedGlow = NativeArtworkImageLoader.shared.cachedFooterGlow(path: item.imagePath, url: item.imageUrl) {
            footerGlowView.image = cachedGlow
            return
        }
        footerGlowToken = NativeArtworkImageLoader.shared.loadAmbientFooterGlow(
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

    private static var cachedFontCategory: UIContentSizeCategory?
    private static var cachedTitleFontValue: UIFont?
    private static var cachedAuthorFontValue: UIFont?
    private static let footerHeightCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 2000
        return cache
    }()

    private static func dynamicFooterHeights(hideAuthorName: Bool = false) -> (singleLine: CGFloat, twoLine: CGFloat) {
        let titleLine = ceil(titleFont.lineHeight)
        if hideAuthorName {
            // 用户决策：画师推荐与追更作品卡隐藏作者名时，页脚按实际标题行数紧凑留白（约 6pt 上下边距），避免两行标题时上下白边过厚。
            let verticalPadding: CGFloat = 12
            let singleLine = max(PixAPLayoutTokens.cardFooterHeightSingleLineWithoutAuthor, ceil(titleLine + verticalPadding))
            let twoLine = max(PixAPLayoutTokens.cardFooterHeightTwoLineWithoutAuthor, ceil(titleLine * 2 + verticalPadding))
            return (singleLine, twoLine)
        }
        let authorLine = ceil(authorFont.lineHeight)
        let stackSpacing: CGFloat = 2
        // 9.5pt top & bottom padding preserves exact 54pt / 72pt height at default Dynamic Type
        // while expanding cleanly for larger Accessibility text sizes.
        let verticalPadding: CGFloat = 19
        let singleLine = max(PixAPLayoutTokens.cardFooterHeightSingleLineWithAuthor, ceil(titleLine + stackSpacing + authorLine + verticalPadding))
        let twoLine = max(PixAPLayoutTokens.cardFooterHeightTwoLineWithAuthor, ceil(titleLine * 2 + stackSpacing + authorLine + verticalPadding))
        return (singleLine, twoLine)
    }

    private func applyShelfProgress(_ progress: Double?) {
        guard let progress, progress > 0 else {
            shelfProgressTrack.isHidden = true
            return
        }
        shelfProgressTrack.isHidden = false
        let clamped = CGFloat(min(max(progress, 0.04), 1.0))
        shelfProgressFillWidth?.isActive = false
        let width = shelfProgressFill.widthAnchor.constraint(
            equalTo: shelfProgressTrack.widthAnchor, multiplier: clamped
        )
        shelfProgressFillWidth = width
        width.isActive = true
    }

    static func footerHeight(
        for title: String,
        cardWidth: CGFloat,
        pureImageMode: Bool,
        hideAuthorName: Bool = false
    ) -> CGFloat {
        guard !pureImageMode else { return 0 }
        let heights = dynamicFooterHeights(hideAuthorName: hideAuthorName)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return heights.singleLine }
        // 用户决策：作品卡片页脚按实际标题宽度紧凑测算（单行 54pt / 两行 72pt），不为外语短标题强制预留两行空白。
        let font = Self.titleFont // Also refreshes cache if Dynamic Type category changed
        let quantizedWidth = Int(cardWidth.rounded())
        let cacheKey = "\(quantizedWidth)|\(hideAuthorName ? 1 : 0)|\(trimmed)" as NSString
        if let cached = footerHeightCache.object(forKey: cacheKey) {
            return CGFloat(cached.doubleValue)
        }
        let textWidth = max(60, cardWidth - 45)
        let singleLineWidth = ceil((trimmed as NSString).size(withAttributes: [.font: font]).width)
        let height: CGFloat = singleLineWidth > textWidth ? heights.twoLine : heights.singleLine
        footerHeightCache.setObject(NSNumber(value: Double(height)), forKey: cacheKey)
        return height
    }

    static func preferredHeight(for item: ArtworkCardItem, width: CGFloat, pureImageMode: Bool) -> CGFloat {
        let safeWidth = max(width, 1)
        let ratio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
        let cappedRatio = min(ratio, 3)
        return safeWidth * cappedRatio + footerHeight(for: item.title, cardWidth: safeWidth, pureImageMode: pureImageMode)
    }

    private func buildView() {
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

        holidayOverlay.translatesAutoresizingMaskIntoConstraints = false
        artworkMediaContainer.addSubview(holidayOverlay)

        nsfwOverlay.translatesAutoresizingMaskIntoConstraints = false
        artworkMediaContainer.addSubview(nsfwOverlay)

        infoContainer.backgroundColor = .pixapCardBackground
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

        authorLabel.font = Self.authorFont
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
        bookmarkButton.imageView?.contentMode = .scaleAspectFit
        bookmarkButton.contentHorizontalAlignment = .center
        bookmarkButton.contentVerticalAlignment = .center
        bookmarkButton.setContentHuggingPriority(.required, for: .horizontal)
        bookmarkButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        bookmarkButton.addTarget(self, action: #selector(toggleBookmark), for: .touchUpInside)
        // 用户决策：长按爱心直接执行私密收藏，并弹出底部轻提示「已私密收藏」。
        let heartLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleBookmarkLongPress(_:)))
        heartLongPress.minimumPressDuration = 0.4
        bookmarkButton.addGestureRecognizer(heartLongPress)
        infoContainer.addSubview(bookmarkButton)

        buildBadges()
        contentView.addSubview(badgeEffectView)

        shelfProgressTrack.translatesAutoresizingMaskIntoConstraints = false
        shelfProgressTrack.backgroundColor = UIColor.black.withAlphaComponent(0.35)
        shelfProgressTrack.isHidden = true
        shelfProgressTrack.isUserInteractionEnabled = false
        artworkMediaContainer.addSubview(shelfProgressTrack)
        shelfProgressFill.translatesAutoresizingMaskIntoConstraints = false
        shelfProgressFill.backgroundColor = AppleThemeTokens.pixivBlue
        shelfProgressFill.isUserInteractionEnabled = false
        shelfProgressTrack.addSubview(shelfProgressFill)

        infoHeightConstraint = infoContainer.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.cardFooterHeightSingleLineWithAuthor)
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

            holidayOverlay.topAnchor.constraint(equalTo: artworkMediaContainer.topAnchor),
            holidayOverlay.leadingAnchor.constraint(equalTo: artworkMediaContainer.leadingAnchor),
            holidayOverlay.trailingAnchor.constraint(equalTo: artworkMediaContainer.trailingAnchor),
            holidayOverlay.bottomAnchor.constraint(equalTo: artworkMediaContainer.bottomAnchor),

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

            textStack.leadingAnchor.constraint(equalTo: infoContainer.leadingAnchor, constant: PixAPLayoutTokens.cardFooterTextLeadingInset),
            textStack.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            textStack.trailingAnchor.constraint(equalTo: bookmarkButton.leadingAnchor, constant: -1),

            bookmarkButton.trailingAnchor.constraint(equalTo: infoContainer.trailingAnchor, constant: -5),
            bookmarkButton.centerYAnchor.constraint(equalTo: infoContainer.centerYAnchor),
            bookmarkButton.widthAnchor.constraint(equalToConstant: 30),
            bookmarkButton.heightAnchor.constraint(equalToConstant: 40),

            badgeEffectView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: PixAPLayoutTokens.badgeTopInset),
            badgeEffectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -PixAPLayoutTokens.badgeTrailingInset),

            shelfProgressTrack.leadingAnchor.constraint(equalTo: artworkMediaContainer.leadingAnchor),
            shelfProgressTrack.trailingAnchor.constraint(equalTo: artworkMediaContainer.trailingAnchor),
            shelfProgressTrack.bottomAnchor.constraint(equalTo: artworkMediaContainer.bottomAnchor),
            shelfProgressTrack.heightAnchor.constraint(equalToConstant: PixAPLayoutTokens.progressBarHeight),
            shelfProgressFill.topAnchor.constraint(equalTo: shelfProgressTrack.topAnchor),
            shelfProgressFill.leadingAnchor.constraint(equalTo: shelfProgressTrack.leadingAnchor),
            shelfProgressFill.bottomAnchor.constraint(equalTo: shelfProgressTrack.bottomAnchor)
        ])
    }

    private func buildBadges() {
        badgeEffectView.translatesAutoresizingMaskIntoConstraints = false
        badgeEffectView.clipsToBounds = true
        badgeEffectView.layer.cornerCurve = .continuous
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
        pageLabel.font = .systemFont(ofSize: PixAPLayoutTokens.badgeFontSize, weight: .semibold)
        pageLabel.textColor = .white
        pageBadge.addArrangedSubview(pageLabel)

        // 用户决策：Ugoira 动图固定自动播放，不在设置加手动播放开关；在动图作品卡片右上角展示 GIF 小标志。
        ugoiraBadge.axis = .horizontal
        ugoiraBadge.alignment = .center
        let gifLabel = UILabel()
        gifLabel.text = "GIF"
        gifLabel.font = .systemFont(ofSize: 10, weight: .bold)
        gifLabel.textColor = .white
        gifLabel.accessibilityIdentifier = "artwork-gif-badge"
        ugoiraBadge.addArrangedSubview(gifLabel)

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
            badgeStack.leadingAnchor.constraint(equalTo: badgeEffectView.contentView.leadingAnchor, constant: PixAPLayoutTokens.badgeHorizontalPadding),
            badgeStack.trailingAnchor.constraint(equalTo: badgeEffectView.contentView.trailingAnchor, constant: -PixAPLayoutTokens.badgeHorizontalPadding),
            badgeStack.topAnchor.constraint(equalTo: badgeEffectView.contentView.topAnchor, constant: PixAPLayoutTokens.badgeVerticalPadding),
            badgeStack.bottomAnchor.constraint(equalTo: badgeEffectView.contentView.bottomAnchor, constant: -PixAPLayoutTokens.badgeVerticalPadding)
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
        let settings = PixAPRuntime.shared.settings
        if let festival = settings.activeHoliday() {
            let dark = traitCollection.userInterfaceStyle == .dark
            let resolved = HolidayBookmarkIconRenderer.icon(
                for: festival,
                bookmarked: bookmarked,
                darkMode: dark,
                displayScale: traitCollection.displayScale
            )
            bookmarkButton.setImage(resolved.image, for: .normal)
            bookmarkButton.tintColor = resolved.isTemplate ? .secondaryLabel : .clear
        } else {
            bookmarkButton.setImage(
                UIImage(systemName: bookmarked ? "heart.fill" : "heart"),
                for: .normal
            )
            bookmarkButton.tintColor = bookmarked ? .systemPink : .secondaryLabel
        }
        let lang = settings.language
        bookmarkButton.accessibilityLabel = bookmarked
            ? PixAPL10n.text("unbookmark", language: lang, fallback: "取消收藏")
            : PixAPL10n.text("bookmark", language: lang, fallback: "收藏")
    }


    /// Lightweight in-place bookmark state update that avoids triggering
    /// `prepareForReuse()`, image reloading, or title translation cancellation.
    func updateBookmarked(_ bookmarked: Bool, animated: Bool) {
        self.bookmarked = bookmarked
        updateBookmarkAppearance()
        bookmarkButton.layer.removeAllAnimations()
        guard animated && !UIAccessibility.isReduceMotionEnabled else {
            bookmarkButton.transform = .identity
            return
        }
        UIView.animate(
            springDuration: 0.32,
            bounce: 0.25,
            initialSpringVelocity: 0,
            delay: 0,
            options: [.beginFromCurrentState, .allowUserInteraction],
            animations: {
                self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.18, y: 1.18)
            },
            completion: { _ in
                UIView.animate(
                    springDuration: 0.32,
                    bounce: 0.25,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction],
                    animations: {
                        self.bookmarkButton.transform = .identity
                    },
                    completion: nil
                )
            }
        )
    }

    @objc private func toggleBookmark() {
        // Defer visual state mutation & haptics to the owning feed controller so guests
        // are routed to login first and failed requests roll back cleanly.
        onToggleBookmark?()
    }

    @objc private func handleBookmarkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        onPrivateBookmark?()
    }

    private static func refreshCachedFontsIfNeeded() {
        let category = UIApplication.shared.preferredContentSizeCategory
        if category == cachedFontCategory, cachedTitleFontValue != nil, cachedAuthorFontValue != nil {
            return
        }
        if cachedFontCategory != nil {
            footerHeightCache.removeAllObjects()
        }
        cachedTitleFontValue = UIFontMetrics(forTextStyle: .subheadline)
            .scaledFont(for: .systemFont(ofSize: 15, weight: .semibold))
        cachedAuthorFontValue = UIFontMetrics(forTextStyle: .caption1)
            .scaledFont(for: .systemFont(ofSize: 12, weight: .regular))
        cachedFontCategory = category
    }

    static var titleFont: UIFont {
        refreshCachedFontsIfNeeded()
        return cachedTitleFontValue ?? UIFont.systemFont(ofSize: 15, weight: .semibold)
    }

    static var authorFont: UIFont {
        refreshCachedFontsIfNeeded()
        return cachedAuthorFontValue ?? UIFont.systemFont(ofSize: 12, weight: .regular)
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

