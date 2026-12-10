import PixAPCore
import UIKit

// MARK: - Related Artworks Shimmer Skeleton Grid (GPU-Accelerated, Zero CPU Overhead)

final class RelatedSkeletonGridView: UIView {
    var columns: Int = 2 {
        didSet {
            guard columns != oldValue else { return }
            rebuildCardsIfNeeded()
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    private var skeletonCards: [UIView] = []
    private var shimmerLayers: [CAGradientLayer] = []
    private var heightConstraint: NSLayoutConstraint!
    private var lastLayoutWidth: CGFloat = -1
    private var isShimmering = false

    private static let aspectPresets: [CGFloat] = [1.32, 0.88, 1.18, 0.96, 1.42, 0.84, 1.15, 1.28, 0.92]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 360)
        // Priority 999 avoids unsatisfiable conflicts when collapsed.
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        rebuildCardsIfNeeded()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateShimmerColors()
        }
    }

    func setCollapsed(_ collapsed: Bool) {
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
        if !collapsed {
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && !isHidden && isShimmering {
            applyShimmerAnimations()
        } else if window == nil {
            shimmerLayers.forEach { $0.removeAllAnimations() }
        }
    }

    func startShimmer() {
        isShimmering = true
        if window != nil && !isHidden {
            applyShimmerAnimations()
        }
    }

    func stopShimmer() {
        isShimmering = false
        shimmerLayers.forEach { $0.removeAllAnimations() }
    }

    private func rebuildCardsIfNeeded() {
        let desiredCount = columns >= 3 ? 9 : 6
        guard skeletonCards.count != desiredCount else { return }
        skeletonCards.forEach { $0.removeFromSuperview() }
        skeletonCards.removeAll()
        shimmerLayers.removeAll()

        let radius: CGFloat = columns >= 3 ? 14 : 12
        for _ in 0..<desiredCount {
            let card = UIView()
            card.backgroundColor = .tertiarySystemFill
            card.layer.cornerRadius = radius
            card.layer.cornerCurve = .continuous
            card.clipsToBounds = true

            let shimmer = CAGradientLayer()
            shimmer.startPoint = CGPoint(x: 0.0, y: 0.28)
            shimmer.endPoint = CGPoint(x: 1.0, y: 0.72)
            shimmer.locations = [-1.5, -1.12, -0.75, -0.38, 0.0]
            card.layer.addSublayer(shimmer)

            addSubview(card)
            skeletonCards.append(card)
            shimmerLayers.append(shimmer)
        }
        updateShimmerColors()
        if isShimmering && window != nil && !isHidden {
            applyShimmerAnimations()
        }
    }

    private func updateShimmerColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let clear = UIColor.clear.cgColor
        let shoulder = (dark ? UIColor.white.withAlphaComponent(0.035) : UIColor.white.withAlphaComponent(0.11)).cgColor
        let peak = (dark ? UIColor.white.withAlphaComponent(0.085) : UIColor.white.withAlphaComponent(0.26)).cgColor
        for layer in shimmerLayers {
            layer.colors = [clear, shoulder, peak, shoulder, clear]
        }
    }

    private func applyShimmerAnimations() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for (idx, layer) in shimmerLayers.enumerated() {
            layer.removeAnimation(forKey: "skeletonShimmer")
            let anim = CABasicAnimation(keyPath: "locations")
            anim.fromValue = [-1.5, -1.12, -0.75, -0.38, 0.0]
            anim.toValue = [1.0, 1.38, 1.75, 2.12, 2.5]
            anim.duration = 1.9
            anim.beginTime = CACurrentMediaTime() + Double(idx % 3) * 0.14
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            anim.repeatCount = .infinity
            anim.isRemovedOnCompletion = false
            layer.add(anim, forKey: "skeletonShimmer")
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isHidden else { return }
        let width = bounds.width
        guard width > 20 else { return }
        if abs(width - lastLayoutWidth) < 0.5 {
            for (card, shimmer) in zip(skeletonCards, shimmerLayers) {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                shimmer.frame = card.bounds
                CATransaction.commit()
            }
            return
        }
        lastLayoutWidth = width

        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let cardW = floor((width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        var colHeights = Array(repeating: CGFloat(0), count: cols)

        for (i, card) in skeletonCards.enumerated() {
            let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let ratio = Self.aspectPresets[i % Self.aspectPresets.count]
            let cardH = round(cardW * ratio)
            let x = CGFloat(col) * (cardW + spacing)
            let y = colHeights[col]
            card.frame = CGRect(x: x, y: y, width: cardW, height: cardH)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            shimmerLayers[i].frame = card.bounds
            CATransaction.commit()
            colHeights[col] = y + cardH + spacing
        }

        let totalH = max(0, (colHeights.max() ?? 0) - spacing)
        if abs(heightConstraint.constant - totalH) > 0.5 {
            heightConstraint.constant = totalH
        }
    }
}

// MARK: - Related Artworks Subtle Empty View (`———— 暂无 ————`)

final class RelatedEmptyStateView: UIView {
    private let leftLine = UIView()
    private let rightLine = UIView()
    private let label = UILabel()
    private var heightConstraint: NSLayoutConstraint!

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        translatesAutoresizingMaskIntoConstraints = false

        leftLine.backgroundColor = .quaternaryLabel
        rightLine.backgroundColor = .quaternaryLabel
        leftLine.translatesAutoresizingMaskIntoConstraints = false
        rightLine.translatesAutoresizingMaskIntoConstraints = false

        label.text = "暂无"
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .tertiaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftLine)
        addSubview(label)
        addSubview(rightLine)

        heightConstraint = heightAnchor.constraint(equalToConstant: 72)
        heightConstraint.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            heightConstraint,

            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),

            leftLine.trailingAnchor.constraint(equalTo: label.leadingAnchor, constant: -14),
            leftLine.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            leftLine.widthAnchor.constraint(equalToConstant: 44),
            leftLine.heightAnchor.constraint(equalToConstant: 0.75),

            rightLine.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 14),
            rightLine.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            rightLine.widthAnchor.constraint(equalToConstant: 44),
            rightLine.heightAnchor.constraint(equalToConstant: 0.75),
        ])
    }

    func setCollapsed(_ collapsed: Bool) {
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Waterfall Masonry Related Artworks Grid (Viewport Card Pool, Bucket Alignment & Direct Bookmark)

final class RelatedMasonryGridView: UIView {
    enum LoadMode {
        case cacheOnly
        case leadBatch(limit: Int)
        case viewport
    }

    private final class RelatedCardView: UIView {
        let mediaContainer = UIView()
        let imageView = UIImageView()
        let nsfwMaskView = NsfwStarMaskView()
        private let pageBadge = UIView()
        private let pageBadgeLabel = UILabel()
        private let tapButton = UIButton(type: .custom)
        private let bookmarkButton = UIButton(type: .system)

        private(set) var representedId: Int = 0
        private var bookmarked: Bool = false
        var onSelect: (() -> Void)?
        var onToggleBookmark: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .secondarySystemGroupedBackground
            layer.cornerCurve = .continuous
            layer.borderWidth = 0.5
            layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
            clipsToBounds = true

            // Wrap both image and NSFW starry mask so `.zoom` dismissal retains the mask on frame 0.
            mediaContainer.frame = bounds
            mediaContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            mediaContainer.clipsToBounds = true
            mediaContainer.layer.cornerCurve = .continuous
            mediaContainer.isUserInteractionEnabled = false
            addSubview(mediaContainer)

            imageView.frame = mediaContainer.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            imageView.isUserInteractionEnabled = false
            mediaContainer.addSubview(imageView)

            nsfwMaskView.frame = mediaContainer.bounds
            nsfwMaskView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            mediaContainer.addSubview(nsfwMaskView)

            // Lightweight translucent capsule avoids per-card live UIBlurEffect compositor passes during scroll.
            pageBadge.backgroundColor = UIColor.black.withAlphaComponent(0.56)
            pageBadge.translatesAutoresizingMaskIntoConstraints = false
            pageBadge.clipsToBounds = true
            pageBadge.layer.cornerRadius = 9
            pageBadge.layer.cornerCurve = .continuous
            pageBadge.isUserInteractionEnabled = false
            pageBadge.isHidden = true

            pageBadgeLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            pageBadgeLabel.textColor = .white
            pageBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
            pageBadge.addSubview(pageBadgeLabel)
            addSubview(pageBadge)

            tapButton.frame = bounds
            tapButton.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            tapButton.backgroundColor = .clear
            tapButton.addTarget(self, action: #selector(handleCardTap), for: .touchUpInside)
            addSubview(tapButton)

            // Subtle bottom-right circular bookmark heart button (zero per-card blur passes).
            bookmarkButton.translatesAutoresizingMaskIntoConstraints = false
            bookmarkButton.backgroundColor = UIColor.black.withAlphaComponent(0.46)
            bookmarkButton.layer.cornerRadius = 15
            bookmarkButton.layer.cornerCurve = .continuous
            bookmarkButton.layer.borderWidth = 0.5
            bookmarkButton.layer.borderColor = UIColor.white.withAlphaComponent(0.20).cgColor
            bookmarkButton.clipsToBounds = true
            bookmarkButton.addTarget(self, action: #selector(handleBookmarkTap), for: .touchUpInside)
            addSubview(bookmarkButton)

            NSLayoutConstraint.activate([
                pageBadge.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                pageBadge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                pageBadgeLabel.leadingAnchor.constraint(equalTo: pageBadge.leadingAnchor, constant: 6),
                pageBadgeLabel.trailingAnchor.constraint(equalTo: pageBadge.trailingAnchor, constant: -6),
                pageBadgeLabel.topAnchor.constraint(equalTo: pageBadge.topAnchor, constant: 2),
                pageBadgeLabel.bottomAnchor.constraint(equalTo: pageBadge.bottomAnchor, constant: -2),

                bookmarkButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                bookmarkButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
                bookmarkButton.widthAnchor.constraint(equalToConstant: 30),
                bookmarkButton.heightAnchor.constraint(equalToConstant: 30),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func configure(item: ArtworkCardItem, cornerRadius: CGFloat, effectiveOverlayMode: String) {
            representedId = item.id
            layer.cornerRadius = cornerRadius
            mediaContainer.layer.cornerRadius = cornerRadius

            imageView.layer.removeAllAnimations()
            imageView.isHidden = (effectiveOverlayMode == "replace")
            nsfwMaskView.apply(mode: effectiveOverlayMode, seed: item.id)

            if item.pageCount > 1 {
                pageBadgeLabel.text = "\(item.pageCount)"
                pageBadge.isHidden = false
            } else {
                pageBadge.isHidden = true
            }

            tapButton.accessibilityLabel = item.title.isEmpty ? "相关作品 \(item.id)" : item.title
            setBookmarked(item.isBookmarked, animated: false)
        }

        func setBookmarked(_ isBookmarked: Bool, animated: Bool) {
            bookmarked = isBookmarked
            let symbolConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            let img = UIImage(
                systemName: isBookmarked ? "heart.fill" : "heart",
                withConfiguration: symbolConfig
            )
            bookmarkButton.setImage(img, for: .normal)
            bookmarkButton.tintColor = isBookmarked ? .systemPink : UIColor.white.withAlphaComponent(0.92)
            let lang = PixAPRuntime.shared.settings.language
            bookmarkButton.accessibilityLabel = isBookmarked
                ? PixAPL10n.text("unbookmark", language: lang, fallback: "取消收藏")
                : PixAPL10n.text("bookmark", language: lang, fallback: "收藏")

            bookmarkButton.layer.removeAllAnimations()
            guard animated && !UIAccessibility.isReduceMotionEnabled else {
                bookmarkButton.transform = .identity
                return
            }
            UIView.animate(
                springDuration: 0.30,
                bounce: 0.28,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.22, y: 1.22)
            } completion: { _ in
                UIView.animate(
                    springDuration: 0.28,
                    bounce: 0.20,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.beginFromCurrentState, .allowUserInteraction]
                ) {
                    self.bookmarkButton.transform = .identity
                }
            }
        }

        func prepareForReuse() {
            representedId = 0
            bookmarked = false
            onSelect = nil
            onToggleBookmark = nil
            imageView.layer.removeAllAnimations()
            imageView.image = nil
            imageView.alpha = 0
            imageView.isHidden = false
            nsfwMaskView.reset()
            pageBadge.isHidden = true
            bookmarkButton.layer.removeAllAnimations()
            bookmarkButton.transform = .identity
        }

        @objc private func handleCardTap() {
            onSelect?()
        }

        @objc private func handleBookmarkTap() {
            onToggleBookmark?()
        }
    }

    var columns: Int = 2 {
        didSet {
            guard columns != oldValue else { return }
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    var onSelectItem: (([ArtworkCardItem], Int) -> Void)?
    var onToggleBookmark: ((_ item: ArtworkCardItem, _ index: Int) -> Void)?
    var onLeadBatchSettled: (() -> Void)?

    private var items: [ArtworkCardItem] = []
    private var cardFrames: [CGRect] = []
    private var columnHeights: [CGFloat] = []
    private var mountedCards: [Int: RelatedCardView] = [:]
    private var recycledCards: [RelatedCardView] = []
    private var cardTokens: [Int: UUID] = [:]
    private var settledIndices = Set<Int>()
    private var loadGeneration = 0
    private var nsfwMode: String = "mask"
    private var expectedContainerWidth: CGFloat = 0
    private var heightConstraint: NSLayoutConstraint!
    private var lastLayoutWidth: CGFloat = -1
    private var lastItemCount: Int = -1
    private let maxRecycledPoolCount = 24

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
    }

    func setCollapsed(_ collapsed: Bool) {
        isHidden = collapsed
        heightConstraint.isActive = !collapsed
        if !collapsed {
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        cardTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
    }

    func sourceImageView(for id: Int) -> UIView? {
        for card in mountedCards.values where card.representedId == id {
            return card.mediaContainer
        }
        return nil
    }

    func areLeadCardsSettled(limit: Int) -> Bool {
        let target = min(limit, items.count)
        guard target > 0 else { return true }
        for idx in 0..<target {
            if !settledIndices.contains(idx) {
                return false
            }
        }
        return true
    }

    func updateBookmarked(id: Int, bookmarked: Bool, animated: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx] = items[idx].withBookmarked(bookmarked)
        if let card = mountedCards[idx], card.representedId == id {
            card.setBookmarked(bookmarked, animated: animated)
        }
    }

    func configure(
        items: [ArtworkCardItem],
        columns: Int,
        nsfwMode: String,
        targetWidth: CGFloat? = nil
    ) {
        if let targetWidth, targetWidth > 20 {
            expectedContainerWidth = targetWidth
        }
        let nextCols = max(1, columns)
        if self.items == items && self.columns == nextCols && self.nsfwMode == nsfwMode {
            return
        }
        loadGeneration += 1
        cardTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        cardTokens.removeAll()
        settledIndices.removeAll()
        recycleAllMountedCards()

        self.items = items
        self.columns = nextCols
        self.nsfwMode = nsfwMode
        cardFrames.removeAll(keepingCapacity: true)
        columnHeights.removeAll(keepingCapacity: true)
        lastLayoutWidth = -1
        lastItemCount = -1

        let layoutWidth = bounds.width > 20 ? bounds.width : expectedContainerWidth
        if layoutWidth > 20 {
            recalculateFrames(width: layoutWidth)
        }
        mountInitialLeadCardsIfNeeded()
    }

    func append(items newItems: [ArtworkCardItem]) {
        guard !newItems.isEmpty else { return }
        let startIndex = items.count
        items.append(contentsOf: newItems)
        let width = bounds.width > 20 ? bounds.width : expectedContainerWidth
        if width > 20, abs(width - lastLayoutWidth) < 0.5, columnHeights.count == max(1, columns), cardFrames.count == startIndex {
            appendFrames(startingAt: startIndex, width: width)
            lastItemCount = items.count
        } else {
            lastItemCount = -1
            if width > 20 {
                recalculateFrames(width: width)
            }
        }
    }

    private func recycleAllMountedCards() {
        for (_, card) in mountedCards {
            card.prepareForReuse()
            card.removeFromSuperview()
            if recycledCards.count < maxRecycledPoolCount {
                recycledCards.append(card)
            }
        }
        mountedCards.removeAll()
    }

    private func recycleCard(at index: Int) {
        guard let card = mountedCards.removeValue(forKey: index) else { return }
        card.prepareForReuse()
        card.removeFromSuperview()
        if recycledCards.count < maxRecycledPoolCount {
            recycledCards.append(card)
        }
    }

    private func mountInitialLeadCardsIfNeeded() {
        guard !items.isEmpty, mountedCards.isEmpty else { return }
        let cap = min(items.count, columns >= 3 ? 12 : 8)
        for idx in 0..<cap {
            _ = mountCardIfNeeded(at: idx)
        }
    }

    @discardableResult
    private func mountCardIfNeeded(at index: Int) -> RelatedCardView? {
        guard items.indices.contains(index) else { return nil }
        if let existing = mountedCards[index] {
            if cardFrames.indices.contains(index) && existing.frame != cardFrames[index] {
                existing.frame = cardFrames[index]
            }
            return existing
        }

        let item = items[index]
        let card = recycledCards.popLast() ?? RelatedCardView()
        let cornerRadius: CGFloat = columns >= 3 ? 14 : 12
        let effectiveMode = item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
        card.configure(item: item, cornerRadius: cornerRadius, effectiveOverlayMode: effectiveMode)
        if cardFrames.indices.contains(index) {
            card.frame = cardFrames[index]
        }
        card.onSelect = { [weak self] in
            guard let self, self.items.indices.contains(index) else { return }
            self.onSelectItem?(self.items, index)
        }
        card.onToggleBookmark = { [weak self] in
            guard let self, self.items.indices.contains(index) else { return }
            self.onToggleBookmark?(self.items[index], index)
        }
        addSubview(card)
        mountedCards[index] = card

        let needsBlur = effectiveMode == "mask"
        let maxPx = cardMaxPixelDimension(for: item)
        if effectiveMode == "replace" {
            settledIndices.insert(index)
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            maxPixelDimension: maxPx
        ) {
            card.imageView.setArtworkImage(cached, animated: false)
            settledIndices.insert(index)
        } else {
            card.imageView.image = nil
            card.imageView.alpha = 0
        }
        return card
    }

    /// Viewport-driven & staged on-demand loader with lightweight card recycling:
    /// - `.cacheOnly` (iPad Stage 1): zero network work; only applies RAM-cached hits.
    /// - `.leadBatch(limit: 6)` (iPad Stage 2): loads only the first 6 cards at high priority.
    /// - `.viewport` (iPad Stage 3 & iPhone): mounts & loads only visible cards (+ prefetch margin),
    ///   cancels offscreen in-flight downloads, and recycles far-away card views & textures so long
    ///   related feeds stay bounded in memory and locked at 120fps.
    func updateVisibleCards(in scrollView: UIScrollView, mode: LoadMode) {
        guard !isHidden, !items.isEmpty else { return }
        let count = items.count
        let visibleInSelf = convert(scrollView.bounds, from: scrollView)
        let hasValidGeometry = visibleInSelf.height > 20 && bounds.width > 20 && cardFrames.count == count
        let loadMinY = visibleInSelf.minY - 160
        let loadMaxY = visibleInSelf.maxY + 280
        let cancelMinY = visibleInSelf.minY - 320
        let cancelMaxY = visibleInSelf.maxY + 460
        let evictMinY = visibleInSelf.minY - 1050
        let evictMaxY = visibleInSelf.maxY + 1250

        var desiredLoad: [(index: Int, priority: Bool)] = []
        var keepInFlight = Set<Int>()
        var keepResident = Set<Int>()

        switch mode {
        case .cacheOnly:
            return
        case .leadBatch(let limit):
            let cap = min(limit, count)
            for idx in 0..<cap {
                desiredLoad.append((idx, true))
                keepInFlight.insert(idx)
                keepResident.insert(idx)
            }
        case .viewport:
            for idx in 0..<count {
                let frame = cardFrames.indices.contains(idx) ? cardFrames[idx] : .zero
                if !hasValidGeometry || frame.height <= 1 {
                    if idx < 8 {
                        desiredLoad.append((idx, true))
                        keepInFlight.insert(idx)
                        keepResident.insert(idx)
                    }
                    continue
                }
                if frame.maxY >= evictMinY && frame.minY <= evictMaxY {
                    keepResident.insert(idx)
                }
                if frame.maxY >= cancelMinY && frame.minY <= cancelMaxY {
                    keepInFlight.insert(idx)
                }
                if frame.maxY >= loadMinY && frame.minY <= loadMaxY {
                    let isOnScreen = frame.maxY >= visibleInSelf.minY && frame.minY <= visibleInSelf.maxY
                    desiredLoad.append((idx, isOnScreen))
                }
            }
        }

        // Cancel offscreen downloads and recycle far-away card views & bitmaps.
        for (idx, token) in cardTokens where !keepInFlight.contains(idx) {
            NativeArtworkImageLoader.shared.cancel(token)
            cardTokens.removeValue(forKey: idx)
        }
        if case .viewport = mode, hasValidGeometry {
            for idx in Array(mountedCards.keys) where !keepResident.contains(idx) {
                recycleCard(at: idx)
            }
        }

        // Mount cards in the active resident window.
        for idx in keepResident {
            _ = mountCardIfNeeded(at: idx)
        }

        // Prioritize strictly visible cards ahead of prefetch margin cards.
        desiredLoad.sort { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority }
            return lhs.index < rhs.index
        }
        for target in desiredLoad {
            ensureCardLoaded(at: target.index, priority: target.priority)
        }
    }

    /// Computes a deterministic ImageIO downsample target using the explicit container width
    /// and matching `ArtworkGridCell`'s exact pixel buckets (`512`, `768`, `1024`, `1440`) so
    /// related cards reuse main feed decoded bitmaps without duplicate decoding.
    private func cardMaxPixelDimension(for item: ArtworkCardItem) -> CGFloat {
        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let containerW: CGFloat
        if bounds.width > 20 {
            containerW = bounds.width
        } else if expectedContainerWidth > 20 {
            containerW = expectedContainerWidth
        } else {
            containerW = cols >= 3 ? 420 : 360
        }
        let cardW = max(100, floor((containerW - CGFloat(cols - 1) * spacing) / CGFloat(cols)))
        let rawRatio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
        let ratio = min(max(rawRatio, 0.4), 3.0)
        let cardH = cardW * ratio
        let scale = max(traitCollection.displayScale, 2.0)
        let rawMax = ceil(max(cardW, cardH) * scale * 1.15)
        if rawMax <= 512 { return 512 }
        if rawMax <= 768 { return 768 }
        if rawMax <= 1024 { return 1024 }
        return 1440
    }

    private func ensureCardLoaded(at index: Int, priority: Bool) {
        guard items.indices.contains(index),
              let card = mountCardIfNeeded(at: index) else { return }
        let item = items[index]
        let iv = card.imageView
        let effectiveMode = item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
        if effectiveMode == "replace" {
            settledIndices.insert(index)
            return
        }
        if iv.image != nil {
            settledIndices.insert(index)
            return
        }
        guard cardTokens[index] == nil else { return }

        let needsBlur = effectiveMode == "mask"
        let maxPx = cardMaxPixelDimension(for: item)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            maxPixelDimension: maxPx
        ) {
            iv.setArtworkImage(cached, animated: false)
            markSettled(index)
            return
        }

        let gen = loadGeneration
        let expectedId = item.id
        if let token = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            priority: priority,
            maxPixelDimension: maxPx,
            completion: { [weak self] image in
                guard let self, self.loadGeneration == gen else { return }
                self.cardTokens.removeValue(forKey: index)
                if let image,
                   let currentCard = self.mountedCards[index],
                   currentCard.representedId == expectedId {
                    currentCard.imageView.setArtworkImage(image, animated: true)
                }
                self.markSettled(index)
            }
        ) {
            cardTokens[index] = token
        } else {
            markSettled(index)
        }
    }

    private func markSettled(_ index: Int) {
        let wasSettled = settledIndices.contains(index)
        settledIndices.insert(index)
        if !wasSettled && index < 6 && areLeadCardsSettled(limit: 6) {
            onLeadBatchSettled?()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isHidden else { return }
        if bounds.width > 20 {
            expectedContainerWidth = bounds.width
        }
        recalculateFrames(width: bounds.width)
    }

    private func recalculateFrames(width: CGFloat) {
        guard width > 20 else { return }
        if abs(width - lastLayoutWidth) < 0.5 && items.count == lastItemCount && cardFrames.count == items.count {
            return
        }
        lastLayoutWidth = width
        lastItemCount = items.count

        guard !items.isEmpty else {
            cardFrames.removeAll(keepingCapacity: true)
            columnHeights.removeAll(keepingCapacity: true)
            if heightConstraint.constant != 0 {
                heightConstraint.constant = 0
            }
            return
        }

        let cols = max(1, columns)
        columnHeights = Array(repeating: CGFloat(0), count: cols)
        cardFrames.removeAll(keepingCapacity: true)
        cardFrames.reserveCapacity(items.count)
        appendFrames(startingAt: 0, width: width)

        let cornerRadius: CGFloat = cols >= 3 ? 14 : 12
        for (idx, card) in mountedCards where cardFrames.indices.contains(idx) {
            card.frame = cardFrames[idx]
            card.layer.cornerRadius = cornerRadius
            card.mediaContainer.layer.cornerRadius = cornerRadius
        }
    }

    private func appendFrames(startingAt startIndex: Int, width: CGFloat) {
        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let cardW = floor((width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        if columnHeights.count != cols {
            columnHeights = Array(repeating: CGFloat(0), count: cols)
        }

        for idx in startIndex..<items.count {
            let item = items[idx]
            let col = columnHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let rawRatio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
            let ratio = min(max(rawRatio, 0.55), 2.15)
            let cardH = round(cardW * ratio)
            let x = CGFloat(col) * (cardW + spacing)
            let y = columnHeights[col]
            let frame = CGRect(x: x, y: y, width: cardW, height: cardH)
            cardFrames.append(frame)
            if let mounted = mountedCards[idx] {
                mounted.frame = frame
            }
            columnHeights[col] = y + cardH + spacing
        }

        let totalH = max(0, (columnHeights.max() ?? 0) - spacing)
        if abs(heightConstraint.constant - totalH) > 0.5 {
            heightConstraint.constant = totalH
        }
    }
}

// MARK: - Horizontal Lazy-Loaded "More from Artist" Recent Works Strip

/// Sleek horizontal strip placed directly beneath the artist card on the detail screen.
/// Populated lazily ONLY after the primary artwork's first image finishes loading (AGENTS.md #5)
/// so it never competes with main media bandwidth.
final class AuthorRecentWorksStripView: UIView,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout {

    private final class ThumbCell: UICollectionViewCell {
        static let reuseId = "AuthorRecentThumbCell"

        let mediaContainer = UIView()
        private let imageView = UIImageView()
        private let nsfwMaskView = NsfwStarMaskView()
        private let badgeView = UIView()
        private let badgeLabel = UILabel()
        private var imageToken: UUID?
        private(set) var representedId: Int = 0
        private var loadGeneration: UInt64 = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            contentView.backgroundColor = .tertiarySystemFill
            contentView.layer.cornerRadius = 12
            contentView.layer.cornerCurve = .continuous
            contentView.layer.borderWidth = 0.5
            contentView.layer.borderColor = UIColor.separator.withAlphaComponent(0.22).cgColor
            contentView.clipsToBounds = true

            mediaContainer.frame = contentView.bounds
            mediaContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            mediaContainer.clipsToBounds = true
            mediaContainer.layer.cornerRadius = 12
            mediaContainer.layer.cornerCurve = .continuous
            contentView.addSubview(mediaContainer)

            imageView.frame = mediaContainer.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            imageView.contentMode = .scaleAspectFill
            imageView.clipsToBounds = true
            mediaContainer.addSubview(imageView)

            nsfwMaskView.frame = mediaContainer.bounds
            nsfwMaskView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            mediaContainer.addSubview(nsfwMaskView)

            badgeView.backgroundColor = UIColor.black.withAlphaComponent(0.56)
            badgeView.layer.cornerRadius = 7
            badgeView.layer.cornerCurve = .continuous
            badgeView.clipsToBounds = true
            badgeView.isUserInteractionEnabled = false
            badgeView.isHidden = true
            badgeView.translatesAutoresizingMaskIntoConstraints = false

            badgeLabel.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
            badgeLabel.textColor = .white
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            badgeView.addSubview(badgeLabel)
            contentView.addSubview(badgeView)

            NSLayoutConstraint.activate([
                badgeView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
                badgeView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
                badgeLabel.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 5),
                badgeLabel.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -5),
                badgeLabel.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 1.5),
                badgeLabel.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -1.5),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            NativeArtworkImageLoader.shared.cancel(imageToken)
        }

        override var isHighlighted: Bool {
            didSet {
                let scale: CGFloat = isHighlighted ? 0.94 : 1.0
                UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
                }
            }
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            loadGeneration &+= 1
            NativeArtworkImageLoader.shared.cancel(imageToken)
            imageToken = nil
            representedId = 0
            imageView.layer.removeAllAnimations()
            imageView.image = nil
            imageView.alpha = 0
            imageView.isHidden = false
            nsfwMaskView.reset()
            badgeView.isHidden = true
            contentView.transform = .identity
        }

        func applyBorderColor(_ color: UIColor) {
            contentView.layer.borderColor = color.cgColor
        }

        func configure(item: ArtworkCardItem, nsfwMode: String, borderColor: UIColor) {
            representedId = item.id
            loadGeneration &+= 1
            let gen = loadGeneration
            NativeArtworkImageLoader.shared.cancel(imageToken)
            imageToken = nil

            contentView.layer.borderColor = borderColor.cgColor
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = item.title.isEmpty ? "#\(item.id)" : item.title

            if item.isUgoira {
                badgeLabel.text = "GIF"
                badgeView.isHidden = false
            } else if item.pageCount > 1 {
                badgeLabel.text = "\(item.pageCount)"
                badgeView.isHidden = false
            } else {
                badgeView.isHidden = true
            }

            let effectiveMode = item.effectiveOverlayMode(fallbackNsfwMode: nsfwMode)
            let replaces = effectiveMode == "replace"
            let needsBlur = effectiveMode == "mask"
            imageView.isHidden = replaces
            nsfwMaskView.apply(mode: effectiveMode, seed: item.id)

            guard !replaces else {
                imageView.image = nil
                return
            }

            let thumbMaxPx: CGFloat = 256
            if let cached = NativeArtworkImageLoader.shared.cachedImage(
                path: item.imagePath,
                url: item.imageUrl,
                blurred: needsBlur,
                maxPixelDimension: thumbMaxPx
            ) {
                imageView.setArtworkImage(cached, animated: false)
                return
            }

            imageView.image = nil
            imageView.alpha = 0
            imageToken = NativeArtworkImageLoader.shared.loadImage(
                path: item.imagePath,
                url: item.imageUrl,
                blurred: needsBlur,
                priority: false,
                maxPixelDimension: thumbMaxPx
            ) { [weak self] img in
                guard let self, self.loadGeneration == gen, self.representedId == item.id, let img else { return }
                self.imageView.setArtworkImage(img, animated: true)
            }
        }
    }

    var onSelectItem: (([ArtworkCardItem], Int) -> Void)?
    var onTapSeeAll: (() -> Void)?

    private let headerRow = UIStackView()
    private let titleLabel = UILabel()
    private let seeAllButton = UIButton(type: .system)
    private let collectionView: UICollectionView
    private var items: [ArtworkCardItem] = []
    private var nsfwMode: String = "mask"
    private var currentBorderColor: UIColor = UIColor.separator.withAlphaComponent(0.22)
    private var itemSide: CGFloat { UIDevice.current.isPadOrMac ? 84 : 78 }

    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 8
        layout.minimumInteritemSpacing = 8
        layout.sectionInset = .zero
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        buildView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildView() {
        backgroundColor = .clear
        clipsToBounds = false

        titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .systemFont(ofSize: 12.5, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .secondaryLabel
        titleLabel.numberOfLines = 1

        var seeCfg = UIButton.Configuration.plain()
        seeCfg.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
        )
        seeCfg.baseForegroundColor = .tertiaryLabel
        seeCfg.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 2)
        seeAllButton.configuration = seeCfg
        seeAllButton.setContentHuggingPriority(.required, for: .horizontal)
        seeAllButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        seeAllButton.addTarget(self, action: #selector(handleSeeAllTap), for: .touchUpInside)

        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 6
        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.addArrangedSubview(titleLabel)
        headerRow.addArrangedSubview(seeAllButton)

        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.showsVerticalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.clipsToBounds = true
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(ThumbCell.self, forCellWithReuseIdentifier: ThumbCell.reuseId)

        addSubview(headerRow)
        addSubview(collectionView)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: topAnchor),
            headerRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            headerRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),

            collectionView.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 8),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.heightAnchor.constraint(equalToConstant: itemSide),
            collectionView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        updateLocalization()
    }

    func updateLocalization() {
        let lang = PixAPRuntime.shared.settings.language
        titleLabel.text = PixAPL10n.text("more_from_author", language: lang, fallback: "作者其他作品")
        seeAllButton.accessibilityLabel = PixAPL10n.text("more_from_author", language: lang, fallback: "作者其他作品")
    }

    func configure(
        items: [ArtworkCardItem],
        nsfwMode: String,
        palette: ArtworkDynamicPalette,
        traitCollection: UITraitCollection
    ) {
        updateLocalization()
        let nextBorder = palette.authorCardBorder.resolvedColor(with: traitCollection)
        let sameItems = (self.items == items && self.nsfwMode == nsfwMode)
        self.items = items
        self.nsfwMode = nsfwMode
        currentBorderColor = nextBorder
        if sameItems {
            applyPalette(palette, traitCollection: traitCollection)
            return
        }
        collectionView.reloadData()
    }

    func applyPalette(_ palette: ArtworkDynamicPalette, traitCollection: UITraitCollection) {
        let border = palette.authorCardBorder.resolvedColor(with: traitCollection)
        currentBorderColor = border
        for case let cell as ThumbCell in collectionView.visibleCells {
            cell.applyBorderColor(border)
        }
    }

    func sourceImageView(for id: Int) -> UIView? {
        for case let cell as ThumbCell in collectionView.visibleCells where cell.representedId == id {
            return cell.mediaContainer
        }
        return nil
    }

    @objc private func handleSeeAllTap() {
        PixAPHaptics.selection()
        onTapSeeAll?()
    }

    // MARK: - UICollectionViewDataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        guard let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: ThumbCell.reuseId,
            for: indexPath
        ) as? ThumbCell,
              items.indices.contains(indexPath.item) else {
            return UICollectionViewCell()
        }
        cell.configure(item: items[indexPath.item], nsfwMode: nsfwMode, borderColor: currentBorderColor)
        return cell
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        CGSize(width: itemSide, height: itemSide)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard items.indices.contains(indexPath.item) else { return }
        PixAPHaptics.selection()
        onSelectItem?(items, indexPath.item)
    }
}
