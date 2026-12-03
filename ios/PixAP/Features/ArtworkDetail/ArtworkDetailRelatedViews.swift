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
    private var isCollapsed = false

    private static let aspectPresets: [CGFloat] = [1.32, 0.88, 1.18, 0.96, 1.42, 0.84, 1.15, 1.28, 0.92]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 360)
        // Priority 999 avoids unsatisfiable conflicts with UIStackView's `UISV-hiding` (height == 0 @ 1000).
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
        rebuildCardsIfNeeded()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.updateShimmerColors()
        }
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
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
        guard !isCollapsed, !isHidden else { return }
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

// MARK: - Waterfall Masonry Related Artworks Grid (Zero Nested Scroll Bounce, Staged & Viewport On-Demand Loading)

final class RelatedMasonryGridView: UIView {
    enum LoadMode {
        case cacheOnly
        case leadBatch(limit: Int)
        case viewport
    }

    var columns: Int = 2 {
        didSet {
            guard columns != oldValue else { return }
            lastLayoutWidth = -1
            setNeedsLayout()
        }
    }

    var onSelectItem: (([ArtworkCardItem], Int) -> Void)?
    var onLeadBatchSettled: (() -> Void)?

    private var items: [ArtworkCardItem] = []
    private var cardViews: [UIView] = []
    private var cardImageViews: [UIImageView] = []
    private var thumbViews: [Int: UIView] = [:]
    private var cardTokens: [Int: UUID] = [:]
    private var settledIndices = Set<Int>()
    private var loadGeneration = 0
    private var nsfwMode: String = "mask"
    private var heightConstraint: NSLayoutConstraint!
    private var lastLayoutWidth: CGFloat = -1
    private var lastItemCount: Int = -1
    private var isCollapsed = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        clipsToBounds = false
        heightConstraint = heightAnchor.constraint(equalToConstant: 0)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.isActive = true
    }

    func setCollapsed(_ collapsed: Bool) {
        isCollapsed = collapsed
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
        thumbViews[id]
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

    func configure(items: [ArtworkCardItem], columns: Int, nsfwMode: String) {
        if self.items == items && self.columns == columns && self.nsfwMode == nsfwMode {
            return
        }
        loadGeneration += 1
        cardTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        cardTokens.removeAll()
        settledIndices.removeAll()
        thumbViews.removeAll()
        cardImageViews.removeAll()
        cardViews.forEach { $0.removeFromSuperview() }
        cardViews.removeAll()

        self.items = items
        self.columns = max(1, columns)
        self.nsfwMode = nsfwMode
        lastLayoutWidth = -1
        lastItemCount = -1

        for (idx, item) in items.enumerated() {
            let (card, iv) = buildCard(for: item, index: idx)
            addSubview(card)
            cardViews.append(card)
            cardImageViews.append(iv)
        }
        recalculateFrames(width: bounds.width)
    }

    func append(items newItems: [ArtworkCardItem]) {
        guard !newItems.isEmpty else { return }
        let startIndex = items.count
        items.append(contentsOf: newItems)
        for (offset, item) in newItems.enumerated() {
            let (card, iv) = buildCard(for: item, index: startIndex + offset)
            addSubview(card)
            cardViews.append(card)
            cardImageViews.append(iv)
        }
        lastItemCount = -1
        recalculateFrames(width: bounds.width)
    }

    /// Viewport-driven & staged on-demand loader for related artwork thumbnails:
    /// - `.cacheOnly` (iPad Stage 1): zero network work; only applies RAM-cached hits.
    /// - `.leadBatch(limit: 6)` (iPad Stage 2): loads only the first 6 cards at high priority.
    /// - `.viewport` (iPad Stage 3 & iPhone): loads only visible cards (+ prefetch margin),
    ///   cancels offscreen in-flight downloads, and evicts distant bitmaps so large NSFW
    ///   related feeds never starve artwork scrolling or blow up memory.
    func updateVisibleCards(in scrollView: UIScrollView, mode: LoadMode) {
        guard !isCollapsed, !isHidden, !items.isEmpty else { return }
        let count = items.count
        let visibleInSelf = convert(scrollView.bounds, from: scrollView)
        let hasValidGeometry = visibleInSelf.height > 20 && bounds.width > 20
        let loadMinY = visibleInSelf.minY - 160
        let loadMaxY = visibleInSelf.maxY + 280
        let cancelMinY = visibleInSelf.minY - 320
        let cancelMaxY = visibleInSelf.maxY + 460
        let evictMinY = visibleInSelf.minY - 1100
        let evictMaxY = visibleInSelf.maxY + 1300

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
            for idx in 0..<count where cardViews.indices.contains(idx) {
                let frame = cardViews[idx].frame
                if !hasValidGeometry || frame.height <= 1 {
                    if idx < 6 {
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

        // Cancel offscreen downloads and evict far-away decoded textures.
        for (idx, token) in cardTokens where !keepInFlight.contains(idx) {
            NativeArtworkImageLoader.shared.cancel(token)
            cardTokens.removeValue(forKey: idx)
        }
        if case .viewport = mode, hasValidGeometry {
            for idx in 0..<count where !keepResident.contains(idx) && cardImageViews.indices.contains(idx) {
                let iv = cardImageViews[idx]
                if iv.image != nil {
                    iv.image = nil
                    iv.alpha = 0
                }
            }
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

    private func cardMaxPixelDimension(for item: ArtworkCardItem) -> CGFloat {
        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let containerW = bounds.width > 20 ? bounds.width : (cols >= 3 ? 420 : 360)
        let cardW = max(100, floor((containerW - CGFloat(cols - 1) * spacing) / CGFloat(cols)))
        let rawRatio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
        let ratio = min(max(rawRatio, 0.55), 2.15)
        let cardH = cardW * ratio
        let scale = max(traitCollection.displayScale, 2.0)
        let rawMax = ceil(max(cardW, cardH) * scale * 1.15)
        if rawMax <= 512 { return 512 }
        if rawMax <= 768 { return 768 }
        return 1024
    }

    private func ensureCardLoaded(at index: Int, priority: Bool) {
        guard items.indices.contains(index), cardImageViews.indices.contains(index) else { return }
        let item = items[index]
        let iv = cardImageViews[index]
        let effectiveMode = item.nsfw ? nsfwMode : "show"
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
        if let token = NativeArtworkImageLoader.shared.loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            priority: priority,
            maxPixelDimension: maxPx,
            completion: { [weak self, weak iv] image in
                guard let self, self.loadGeneration == gen else { return }
                self.cardTokens.removeValue(forKey: index)
                if let iv, let image {
                    iv.setArtworkImage(image, animated: true)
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
        guard !isCollapsed, !isHidden else { return }
        recalculateFrames(width: bounds.width)
    }

    private func recalculateFrames(width: CGFloat) {
        guard width > 20 else { return }
        if abs(width - lastLayoutWidth) < 0.5 && items.count == lastItemCount {
            return
        }
        lastLayoutWidth = width
        lastItemCount = items.count

        guard !items.isEmpty else {
            if heightConstraint.constant != 0 {
                heightConstraint.constant = 0
            }
            return
        }

        let cols = max(1, columns)
        let spacing: CGFloat = cols >= 3 ? 10 : 8
        let cardW = floor((width - CGFloat(cols - 1) * spacing) / CGFloat(cols))
        var colHeights = Array(repeating: CGFloat(0), count: cols)

        for (i, item) in items.enumerated() where cardViews.indices.contains(i) {
            let col = colHeights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let rawRatio = CGFloat(max(item.height, 1)) / CGFloat(max(item.width, 1))
            let ratio = min(max(rawRatio, 0.55), 2.15)
            let cardH = round(cardW * ratio)
            let x = CGFloat(col) * (cardW + spacing)
            let y = colHeights[col]
            cardViews[i].frame = CGRect(x: x, y: y, width: cardW, height: cardH)
            colHeights[col] = y + cardH + spacing
        }

        let totalH = max(0, (colHeights.max() ?? 0) - spacing)
        if abs(heightConstraint.constant - totalH) > 0.5 {
            heightConstraint.constant = totalH
        }
    }

    private func buildCard(for item: ArtworkCardItem, index: Int) -> (UIView, UIImageView) {
        let radius: CGFloat = columns >= 3 ? 14 : 12
        let card = UIView()
        card.backgroundColor = .secondarySystemGroupedBackground
        card.layer.cornerRadius = radius
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 0.5
        card.layer.borderColor = UIColor.separator.withAlphaComponent(0.18).cgColor
        card.clipsToBounds = true

        // Wrap both image and NSFW starry mask so `.zoom` dismissal retains the mask on frame 0.
        let mediaContainer = UIView()
        mediaContainer.frame = card.bounds
        mediaContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mediaContainer.clipsToBounds = true
        mediaContainer.layer.cornerRadius = radius
        mediaContainer.layer.cornerCurve = .continuous
        mediaContainer.isUserInteractionEnabled = false
        card.addSubview(mediaContainer)
        thumbViews[item.id] = mediaContainer

        let iv = UIImageView()
        iv.frame = mediaContainer.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        iv.isUserInteractionEnabled = false
        mediaContainer.addSubview(iv)

        let maskView = NsfwStarMaskView()
        maskView.frame = mediaContainer.bounds
        maskView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let effectiveMode = item.nsfw ? nsfwMode : "show"
        maskView.apply(mode: effectiveMode, seed: item.id)
        mediaContainer.addSubview(maskView)

        if item.pageCount > 1 {
            // Lightweight translucent capsule avoids per-card live UIBlurEffect compositor passes during scroll.
            let badge = UIView()
            badge.backgroundColor = UIColor.black.withAlphaComponent(0.56)
            badge.translatesAutoresizingMaskIntoConstraints = false
            badge.clipsToBounds = true
            badge.layer.cornerRadius = 9
            badge.layer.cornerCurve = .continuous
            badge.isUserInteractionEnabled = false
            let lbl = UILabel()
            lbl.text = "\(item.pageCount)"
            lbl.font = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            lbl.textColor = .white
            lbl.translatesAutoresizingMaskIntoConstraints = false
            badge.addSubview(lbl)
            card.addSubview(badge)
            NSLayoutConstraint.activate([
                badge.topAnchor.constraint(equalTo: card.topAnchor, constant: 6),
                badge.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -6),
                lbl.leadingAnchor.constraint(equalTo: badge.leadingAnchor, constant: 6),
                lbl.trailingAnchor.constraint(equalTo: badge.trailingAnchor, constant: -6),
                lbl.topAnchor.constraint(equalTo: badge.topAnchor, constant: 2),
                lbl.bottomAnchor.constraint(equalTo: badge.bottomAnchor, constant: -2),
            ])
        }

        let tapBtn = UIButton(type: .custom)
        tapBtn.frame = card.bounds
        tapBtn.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tapBtn.backgroundColor = .clear
        tapBtn.accessibilityLabel = item.title.isEmpty ? "相关作品 \(item.id)" : item.title
        tapBtn.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onSelectItem?(self.items, index)
        }, for: .touchUpInside)
        card.addSubview(tapBtn)

        let needsBlur = effectiveMode == "mask"
        let maxPx = cardMaxPixelDimension(for: item)
        if effectiveMode == "replace" {
            iv.isHidden = true
            settledIndices.insert(index)
        } else if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: needsBlur,
            maxPixelDimension: maxPx
        ) {
            // Synchronous RAM cache hit is free; network loads are deferred to `updateVisibleCards`.
            iv.setArtworkImage(cached, animated: false)
            settledIndices.insert(index)
        } else {
            iv.image = nil
            iv.alpha = 0
        }
        return (card, iv)
    }
}
