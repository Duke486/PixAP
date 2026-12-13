import UIKit

// MARK: - NSFW mask (GPU-composited tileable starry dust matching `lib/component/nsfw_artwork.dart`)

/// Pre-bakes seamless periodic Voronoi-ridge starry dust textures lazily on first
/// `"mask"` presentation so every visible `NsfwStarMaskView` shares the exact same
/// GPU texture via `CAReplicatorLayer` with zero `CADisplayLink`, zero `draw(_:)`,
/// and zero main-thread CPU cost per frame. Pure SFW (`"show"`) and `"replace"`
/// cards never instantiate the library or allocate GPU textures.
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
            let idx = Int(seed.magnitude % UInt(variants.count))
            let pair = variants[idx]
            lock.unlock()
            return pair
        }
        lock.unlock()

        // Generate the primary seamless pair once (~2ms with 3x3 periodic neighborhood
        // lookup) so frame 0 on first `"mask"` presentation renders with zero delay,
        // then prewarm variant 2 in the background.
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
            // Group grains by discrete alpha band (sorted for deterministic cross-launch output) so
            // CoreGraphics batches ellipses into one fillPath() per band with zero per-grain UIColor
            // allocations; microscopic sub-pixel overlap inside 1–2pt blur grains is visually identical.
            var byAlpha: [Int: [BakedGrain]] = [:]
            byAlpha.reserveCapacity(8)
            for g in grains where g.isNear == isNear {
                let key = Int((g.alpha * 255.0).rounded())
                byAlpha[key, default: []].append(g)
            }
            let sortedAlphaKeys = byAlpha.keys.sorted()
            let img = UIGraphicsImageRenderer(size: CGSize(width: tileSide, height: tileSide), format: format).image { ctx in
                let cg = ctx.cgContext
                for alphaKey in sortedAlphaKeys {
                    guard let bandGrains = byAlpha[alphaKey] else { continue }
                    cg.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: CGFloat(alphaKey) / 255.0)
                    cg.beginPath()
                    for g in bandGrains {
                        let r = g.diameter * 0.5
                        let rect = CGRect(x: g.x - r, y: g.y - r, width: g.diameter, height: g.diameter)
                        cg.addEllipse(in: rect)
                        // Wrap edge grains across opposite tile borders for 100% seamless tiling.
                        if g.x - r < 0 {
                            cg.addEllipse(in: rect.offsetBy(dx: side, dy: 0))
                        } else if g.x + r > side {
                            cg.addEllipse(in: rect.offsetBy(dx: -side, dy: 0))
                        }
                        if g.y - r < 0 {
                            cg.addEllipse(in: rect.offsetBy(dx: 0, dy: side))
                        } else if g.y + r > side {
                            cg.addEllipse(in: rect.offsetBy(dx: 0, dy: -side))
                        }
                    }
                    cg.fillPath()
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
    private var lastLayoutSize: CGSize = .zero
    private var animationsActive = false
    private var isAppActive = true

    var seed: Int {
        didSet {
            guard seed != oldValue else { return }
            applySeedTexturesAndOffsets()
        }
    }

    init(seed: Int) {
        self.seed = seed
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        clipsToBounds = true
        isAppActive = UIApplication.shared.applicationState != .background
        layer.addSublayer(farPlane)
        layer.addSublayer(nearPlane)
        applySeedTexturesAndOffsets()
        registerLifecycleObservers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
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
            // Base origin starts in [-pad, -0.28 * pad) and drifts by at most ±8.5pt,
            // so `size + pad + 24` guarantees zero exposed edges on all four borders while
            // eliminating >50% clipped overdraw tiles on the right and bottom.
            let expanded = CGRect(
                x: -pad,
                y: -pad,
                width: size.width + pad + 24,
                height: size.height + pad + 24
            )
            nearPlane.configureLayout(bounds: expanded)
            farPlane.configureLayout(bounds: expanded)
            applyPlaneBasePositions()
            CATransaction.commit()
        }
        updateAnimationState()
    }

    func refreshAnimationState() {
        updateAnimationState()
    }

    private func registerLifecycleObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleReduceMotionChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification,
            object: nil
        )
    }

    @objc private func handleWillResignActive() {
        isAppActive = false
        updateAnimationState()
    }

    @objc private func handleDidBecomeActive() {
        isAppActive = true
        updateAnimationState()
    }

    @objc private func handleReduceMotionChanged() {
        updateAnimationState()
    }

    private func applySeedTexturesAndOffsets() {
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
        let u = Int((seed &* 2654435761).magnitude & 0x7FFF_FFFF)
        let offX1 = CGFloat(u % 199) / 199.0 * (side * 0.72)
        let offY1 = CGFloat((u / 199) % 197) / 197.0 * (side * 0.72)
        let offX2 = CGFloat((u / 39203) % 193) / 193.0 * (side * 0.72)
        let offY2 = CGFloat((u / 7) % 191) / 191.0 * (side * 0.72)
        nearPlane.position = CGPoint(x: -side + offX1, y: -side + offY1)
        farPlane.position = CGPoint(x: -side + offX2, y: -side + offY2)
    }

    private func updateAnimationState() {
        let parentHidden = superview?.isHidden ?? false
        let shouldAnimate = isAppActive
            && window != nil
            && !isHidden
            && !parentHidden
            && !UIAccessibility.isReduceMotionEnabled
            && bounds.width > 1
        if shouldAnimate {
            guard !animationsActive else { return }
            animationsActive = true
            let phase = Double(seed.magnitude % 37) * 0.19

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
        anchorPoint = .zero
        // Non-overlapping 248x248pt tiles at stride 248pt render identically without
        // group-opacity offscreen flattening, eliminating 2 offscreen passes per masked card.
        allowsGroupOpacity = false
        let side = NsfwStarTileLibrary.tileSide
        tileLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        tileLayer.anchorPoint = .zero
        tileLayer.position = .zero
        tileLayer.contentsScale = 2.0
        tileLayer.contentsGravity = .resize

        rowReplicator.anchorPoint = .zero
        rowReplicator.position = .zero
        rowReplicator.allowsGroupOpacity = false
        rowReplicator.instanceTransform = CATransform3DMakeTranslation(side, 0, 0)
        rowReplicator.addSublayer(tileLayer)

        colReplicator.anchorPoint = .zero
        colReplicator.position = .zero
        colReplicator.allowsGroupOpacity = false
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
        // Slow ambient starfield drift & pulse are visually identical at 30Hz and avoid
        // pinning ProMotion displays at 120Hz continuously while idle.
        let ambientFrameRate = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)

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
        pathAnim.preferredFrameRateRange = ambientFrameRate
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
        pulseAnim.preferredFrameRateRange = ambientFrameRate
        tileLayer.add(pulseAnim, forKey: "nsfwStarPulse")
    }

    func stopDrift() {
        removeAnimation(forKey: "nsfwStarDrift")
        tileLayer.removeAnimation(forKey: "nsfwStarPulse")
    }
}

/// Starry privacy mask for NSFW artwork, 1:1 matching `lib/component/nsfw_artwork.dart`.
///
/// Subviews and starry Voronoi GPU textures are lazily materialized on first entry into
/// `"mask"` or `"replace"`, keeping ordinary SFW (`"show"`) cells at 0 extra layers,
/// 0 Voronoi math, and 0 texture memory.
final class NsfwStarMaskView: UIView {
    private enum Mode: String {
        case show
        case mask
        case replace
    }

    private var tintView: UIView?
    private var dustCanvas: NsfwDustCanvasView?
    private var replacementBackground: UIView?
    private var placeholderImageView: UIImageView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isHidden: Bool {
        didSet {
            dustCanvas?.refreshAnimationState()
        }
    }

    func reset() {
        apply(mode: Mode.show.rawValue, seed: 0)
    }

    func apply(mode: String, seed: Int = 0) {
        let resolved = Mode(rawValue: mode) ?? .show
        isHidden = resolved == .show
        switch resolved {
        case .show:
            tintView?.isHidden = true
            dustCanvas?.isHidden = true
            replacementBackground?.isHidden = true
            placeholderImageView?.isHidden = true
        case .mask:
            let tint = ensureTintView()
            let dust = ensureDustCanvas(initialSeed: seed)
            tint.isHidden = false
            dust.seed = seed
            dust.isHidden = false
            replacementBackground?.isHidden = true
            placeholderImageView?.isHidden = true
            setNeedsLayout()
        case .replace:
            tintView?.isHidden = true
            dustCanvas?.isHidden = true
            let (bg, icon) = ensureReplacementViews()
            bg.isHidden = false
            icon.isHidden = false
            setNeedsLayout()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        tintView?.frame = bounds
        dustCanvas?.frame = bounds
        replacementBackground?.frame = bounds

        if let placeholderImageView {
            let symbolSide = max(24, min(bounds.width, bounds.height) * 0.28)
            placeholderImageView.frame = CGRect(
                x: (bounds.width - symbolSide) / 2,
                y: (bounds.height - symbolSide) / 2,
                width: symbolSide,
                height: symbolSide
            )
        }
    }

    private func ensureTintView() -> UIView {
        if let tintView {
            return tintView
        }
        let view = UIView(frame: bounds)
        view.isUserInteractionEnabled = false
        view.backgroundColor = UIColor(
            red: 0x28 / 255.0,
            green: 0x28 / 255.0,
            blue: 0x30 / 255.0,
            alpha: 0.056
        )
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        insertSubview(view, at: 0)
        tintView = view
        return view
    }

    private func ensureDustCanvas(initialSeed: Int) -> NsfwDustCanvasView {
        if let dustCanvas {
            return dustCanvas
        }
        let canvas = NsfwDustCanvasView(seed: initialSeed)
        canvas.frame = bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if let tintView {
            insertSubview(canvas, aboveSubview: tintView)
        } else {
            addSubview(canvas)
        }
        dustCanvas = canvas
        return canvas
    }

    private func ensureReplacementViews() -> (UIView, UIImageView) {
        if let replacementBackground, let placeholderImageView {
            return (replacementBackground, placeholderImageView)
        }
        let bg = UIView(frame: bounds)
        bg.isUserInteractionEnabled = false
        bg.backgroundColor = .pixapCardBackground
        bg.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(bg)

        let icon = UIImageView()
        icon.isUserInteractionEnabled = false
        icon.image = UIImage(systemName: "eye.slash.fill")
        icon.tintColor = .secondaryLabel
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(
            pointSize: 30,
            weight: .semibold
        )
        addSubview(icon)

        replacementBackground = bg
        placeholderImageView = icon
        return (bg, icon)
    }
}
