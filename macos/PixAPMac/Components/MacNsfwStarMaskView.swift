import AppKit
import PixAPCore
import QuartzCore
import SwiftUI

// MARK: - Starry Privacy Mask (1:1 GPU-composited Voronoi starry dust port of iOS NsfwStarMaskView)

/// Pre-bakes seamless periodic Voronoi-ridge starry dust textures lazily on first
/// `.mask` presentation so every visible `MacNsfwStarMaskNSView` shares the exact same
/// GPU texture via `CAReplicatorLayer` with zero main-thread CPU cost per frame.
private final class MacNsfwStarTileLibrary: @unchecked Sendable {
    static let shared = MacNsfwStarTileLibrary()
    struct TilePair { let near: CGImage; let far: CGImage }

    /// Periodic tile side in points (9 × 27.555pt = 248pt for seamless toroidal Voronoi wrap).
    static let tileSide: CGFloat = 248
    private static let gridCount = 9
    private static let tileScale: CGFloat = 2.0

    private let lock = NSLock()
    private var variants: [TilePair] = []

    func tilePair(forSeed seed: Int) -> TilePair {
        lock.lock()
        if !variants.isEmpty {
            let pair = variants[Int(seed.magnitude % UInt(variants.count))]
            lock.unlock()
            return pair
        }
        lock.unlock()

        let primary = Self.renderTilePair(seed: 1337)
        lock.lock()
        if variants.isEmpty { variants.append(primary) }
        let result = variants[0]
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let secondary = Self.renderTilePair(seed: 7919)
            guard let self else { return }
            self.lock.lock()
            if self.variants.count < 2 { self.variants.append(secondary) }
            self.lock.unlock()
        }
        return result
    }

    private static func renderTilePair(seed: Int) -> TilePair {
        let side = Double(tileSide), cellCount = gridCount, spacing = side / Double(cellCount)
        let ridgeWidth = 4.230, widthSq = ridgeWidth * ridgeWidth
        let scatter = 0.045, dotSize = 1.638, opacityScale = 1.240

        var state = UInt64(bitPattern: Int64(seed &* 2654435761 &+ 1013904223))
        if state == 0 { state = 0x9E3779B97F4A7C15 }
        func nextDouble() -> Double {
            state ^= state >> 12; state ^= state << 25; state ^= state >> 27
            return Double((state &* 2685821657736338717) >> 11) / Double(1 << 53)
        }

        var centersX = [Double](repeating: 0, count: cellCount * cellCount)
        var centersY = [Double](repeating: 0, count: cellCount * cellCount)
        for gy in 0..<cellCount {
            for gx in 0..<cellCount {
                let i = gy * cellCount + gx
                centersX[i] = (Double(gx) + nextDouble()) * spacing
                centersY[i] = (Double(gy) + nextDouble()) * spacing
            }
        }

        struct BakedGrain { let x, y, diameter, alpha: Double; let isNear: Bool }
        let targetCount = 1380, maxAttempts = targetCount * 8
        let twoPiOverSide = (2.0 * Double.pi) / side
        var grains: [BakedGrain] = []
        grains.reserveCapacity(targetCount)
        var attempts = 0

        while grains.count < targetCount && attempts < maxAttempts {
            attempts += 1
            let px = nextDouble() * side, py = nextDouble() * side
            var sx = px + 6.0 * sin(py * twoPiOverSide * 2.0)
            var sy = py + 7.0 * sin(px * twoPiOverSide * 2.0)
            if sx < 0 { sx += side } else if sx >= side { sx -= side }
            if sy < 0 { sy += side } else if sy >= side { sy -= side }

            let baseGX = min(cellCount - 1, max(0, Int(sx / spacing)))
            let baseGY = min(cellCount - 1, max(0, Int(sy / spacing)))
            var first = Double.greatestFiniteMagnitude, second = Double.greatestFiniteMagnitude
            var nearDX = 0.0, nearDY = 0.0, nextDX = 0.0, nextDY = 0.0

            // 3x3 periodic neighborhood search: exact nearest two centers in O(9).
            for oy in -1...1 {
                var nyCell = baseGY + oy, wrapY = 0.0
                if nyCell < 0 { nyCell += cellCount; wrapY = -side }
                else if nyCell >= cellCount { nyCell -= cellCount; wrapY = side }

                for ox in -1...1 {
                    var nxCell = baseGX + ox, wrapX = 0.0
                    if nxCell < 0 { nxCell += cellCount; wrapX = -side }
                    else if nxCell >= cellCount { nxCell -= cellCount; wrapX = side }

                    let idx = nyCell * cellCount + nxCell
                    let dx = (centersX[idx] + wrapX) - sx, dy = (centersY[idx] + wrapY) - sy
                    let distSq = dx * dx + dy * dy
                    if distSq < first {
                        second = first; nextDX = nearDX; nextDY = nearDY
                        first = distSq; nearDX = dx; nearDY = dy
                    } else if distSq < second {
                        second = distSq; nextDX = dx; nextDY = dy
                    }
                }
            }

            let nx = nextDX - nearDX, ny = nextDY - nearDY
            let length = sqrt(nx * nx + ny * ny)
            guard length > 0.0001 else { continue }
            let edge = (second - first) / (2.0 * length)
            let accept = scatter + (1.0 - scatter) * exp(-(edge * edge) / widthSq)
            if nextDouble() > accept { continue }

            let band = min(7, max(0, Int(floor(nextDouble() * 8.0))))
            let alpha = min(255.0, max(0.0, (58.0 + Double(band) * 20.0) * opacityScale)) / 255.0
            let diameter = (0.56 + Double(band) * 0.066) * dotSize
            grains.append(BakedGrain(x: px, y: py, diameter: diameter, alpha: alpha, isNear: band >= 4))
        }

        func renderPlane(isNear: Bool) -> CGImage {
            let pixelSide = Int(tileSide * tileScale)
            guard let cg = CGContext(
                data: nil, width: pixelSide, height: pixelSide, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { fatalError("Failed to allocate starry mask tile CGContext") }

            cg.clear(CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide))
            cg.scaleBy(x: tileScale, y: tileScale)
            cg.translateBy(x: 0, y: tileSide)
            cg.scaleBy(x: 1, y: -1)

            var byAlpha: [Int: [BakedGrain]] = [:]
            byAlpha.reserveCapacity(8)
            for g in grains where g.isNear == isNear {
                byAlpha[Int((g.alpha * 255.0).rounded()), default: []].append(g)
            }

            for alphaKey in byAlpha.keys.sorted() {
                guard let bandGrains = byAlpha[alphaKey] else { continue }
                cg.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: CGFloat(alphaKey) / 255.0)
                cg.beginPath()
                for g in bandGrains {
                    let r = g.diameter * 0.5
                    let rect = CGRect(x: g.x - r, y: g.y - r, width: g.diameter, height: g.diameter)
                    cg.addEllipse(in: rect)
                    if g.x - r < 0 { cg.addEllipse(in: rect.offsetBy(dx: side, dy: 0)) }
                    else if g.x + r > side { cg.addEllipse(in: rect.offsetBy(dx: -side, dy: 0)) }
                    if g.y - r < 0 { cg.addEllipse(in: rect.offsetBy(dx: 0, dy: side)) }
                    else if g.y + r > side { cg.addEllipse(in: rect.offsetBy(dx: 0, dy: -side)) }
                }
                cg.fillPath()
            }
            return cg.makeImage()!
        }

        return TilePair(near: renderPlane(isNear: true), far: renderPlane(isNear: false))
    }
}

// MARK: - GPU Replicated Star Plane Layer

/// Nested horizontal + vertical `CAReplicatorLayer` tiling a single shared
/// 248×248pt `CGImage` on the GPU with zero per-cell bitmap allocation.
private final class MacTiledStarPlaneLayer: CALayer {
    private let colReplicator = CAReplicatorLayer()
    private let rowReplicator = CAReplicatorLayer()
    private let tileLayer = CALayer()

    override init() {
        super.init()
        anchorPoint = .zero
        allowsGroupOpacity = false
        let side = MacNsfwStarTileLibrary.tileSide
        tileLayer.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        tileLayer.anchorPoint = .zero; tileLayer.position = .zero
        tileLayer.contentsScale = 2.0; tileLayer.contentsGravity = .resize

        rowReplicator.anchorPoint = .zero; rowReplicator.position = .zero
        rowReplicator.allowsGroupOpacity = false
        rowReplicator.instanceTransform = CATransform3DMakeTranslation(side, 0, 0)
        rowReplicator.addSublayer(tileLayer)

        colReplicator.anchorPoint = .zero; colReplicator.position = .zero
        colReplicator.allowsGroupOpacity = false
        colReplicator.instanceTransform = CATransform3DMakeTranslation(0, side, 0)
        colReplicator.addSublayer(rowReplicator)
        addSublayer(colReplicator)
    }

    override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setTileImage(_ image: CGImage) { tileLayer.contents = image }

    func configureLayout(bounds expanded: CGRect) {
        let side = MacNsfwStarTileLibrary.tileSide
        self.bounds = CGRect(origin: .zero, size: expanded.size)
        rowReplicator.instanceCount = max(1, Int(ceil(expanded.width / side)))
        colReplicator.instanceCount = max(1, Int(ceil(expanded.height / side)))
    }

    func startDrift(
        dx: CGFloat, dy: CGFloat, driftDuration: CFTimeInterval,
        minOpacity: Float, maxOpacity: Float, pulseDuration: CFTimeInterval, phaseOffset: CFTimeInterval
    ) {
        let ambientFrameRate = CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
        let pathAnim = CAKeyframeAnimation(keyPath: "transform.translation")
        pathAnim.values = [
            NSValue(size: NSSize(width: 0, height: 0)),
            NSValue(size: NSSize(width: dx, height: dy * 0.45)),
            NSValue(size: NSSize(width: dx * 0.3, height: dy)),
            NSValue(size: NSSize(width: -dx * 0.75, height: dy * 0.4)),
            NSValue(size: NSSize(width: -dx * 0.4, height: -dy * 0.8)),
            NSValue(size: NSSize(width: 0, height: 0)),
        ]
        pathAnim.calculationMode = .cubicPaced; pathAnim.duration = driftDuration
        pathAnim.timeOffset = phaseOffset; pathAnim.repeatCount = .infinity
        pathAnim.isRemovedOnCompletion = false; pathAnim.preferredFrameRateRange = ambientFrameRate
        add(pathAnim, forKey: "nsfwStarDrift")

        let pulseAnim = CABasicAnimation(keyPath: "opacity")
        pulseAnim.fromValue = minOpacity; pulseAnim.toValue = maxOpacity
        pulseAnim.duration = pulseDuration; pulseAnim.timeOffset = phaseOffset
        pulseAnim.autoreverses = true; pulseAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulseAnim.repeatCount = .infinity; pulseAnim.isRemovedOnCompletion = false
        pulseAnim.preferredFrameRateRange = ambientFrameRate
        tileLayer.add(pulseAnim, forKey: "nsfwStarPulse")
    }

    func stopDrift() {
        removeAnimation(forKey: "nsfwStarDrift")
        tileLayer.removeAnimation(forKey: "nsfwStarPulse")
    }
}

// MARK: - Animated Starry Dust Canvas (AppKit)

private final class MacNsfwDustCanvasNSView: NSView {
    private let nearPlane = MacTiledStarPlaneLayer()
    private let farPlane = MacTiledStarPlaneLayer()
    private var lastLayoutSize: CGSize = .zero
    private var animationsActive = false
    private var isAppActive = true

    var seed: Int {
        didSet { guard seed != oldValue else { return }; applySeedTexturesAndOffsets() }
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(seed: Int) {
        self.seed = seed
        super.init(frame: .zero)
        wantsLayer = true; layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.clear.cgColor
        isAppActive = NSApp?.isActive ?? true
        layer?.addSublayer(farPlane); layer?.addSublayer(nearPlane)
        applySeedTexturesAndOffsets()
        registerLifecycleObservers()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    override var isHidden: Bool { didSet { updateAnimationState() } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); updateAnimationState() }

    override func layout() {
        super.layout()
        let size = bounds.size
        guard size.width > 1, size.height > 1 else { return }
        if abs(size.width - lastLayoutSize.width) > 0.5 || abs(size.height - lastLayoutSize.height) > 0.5 {
            lastLayoutSize = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let pad = MacNsfwStarTileLibrary.tileSide
            let expanded = CGRect(x: -pad, y: -pad, width: size.width + pad + 24, height: size.height + pad + 24)
            nearPlane.configureLayout(bounds: expanded)
            farPlane.configureLayout(bounds: expanded)
            applyPlaneBasePositions()
            CATransaction.commit()
        }
        updateAnimationState()
    }

    func refreshAnimationState() { updateAnimationState() }

    private func registerLifecycleObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleWillResignActive), name: NSApplication.willResignActiveNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleDidBecomeActive), name: NSApplication.didBecomeActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(handleReduceMotionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
    }

    @objc private func handleWillResignActive() { isAppActive = false; updateAnimationState() }
    @objc private func handleDidBecomeActive() { isAppActive = true; updateAnimationState() }
    @objc private func handleReduceMotionChanged() { updateAnimationState() }

    private func applySeedTexturesAndOffsets() {
        let pair = MacNsfwStarTileLibrary.shared.tilePair(forSeed: seed)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        nearPlane.setTileImage(pair.near)
        farPlane.setTileImage(pair.far)
        applyPlaneBasePositions()
        CATransaction.commit()
    }

    private func applyPlaneBasePositions() {
        let side = MacNsfwStarTileLibrary.tileSide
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
        let shouldAnimate = isAppActive && window != nil && !isHidden && !parentHidden
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && bounds.width > 1
        if shouldAnimate {
            guard !animationsActive else { return }
            animationsActive = true
            let phase = Double(seed.magnitude % 37) * 0.19
            nearPlane.startDrift(
                dx: 8.5, dy: 6.2, driftDuration: 7.2,
                minOpacity: 0.74, maxOpacity: 1.0, pulseDuration: 3.6, phaseOffset: phase
            )
            farPlane.startDrift(
                dx: -6.4, dy: 7.4, driftDuration: 9.6,
                minOpacity: 0.48, maxOpacity: 0.86, pulseDuration: 4.8, phaseOffset: phase + 1.4
            )
        } else if animationsActive {
            animationsActive = false
            nearPlane.stopDrift()
            farPlane.stopDrift()
        }
    }
}

// MARK: - MacNsfwStarMaskNSView

// 用户决策：1:1 忠于原视觉（NsfwStarMaskView mask/replace 星空遮罩与替代卡）
/// Starry privacy mask for filtered artwork on macOS, matching iOS `NsfwStarMaskView` 1:1.
/// Lazily materializes subviews and GPU Voronoi textures only on `.mask` / `.replace`.
final class MacNsfwStarMaskNSView: NSView {
    private var blurView: NSVisualEffectView?
    private var tintView: NSView?
    private var dustCanvas: MacNsfwDustCanvasNSView?
    private var replacementBackground: NSView?
    private var placeholderImageView: NSImageView?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isHidden = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var isHidden: Bool { didSet { dustCanvas?.refreshAnimationState() } }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); updateReplacementBackgroundColor() }

    func reset() { apply(decision: .show, seed: 0) }

    func apply(decision: ContentFilterDecision, seed: Int = 0) {
        switch decision {
        case .show, .hide:
            isHidden = true
            blurView?.isHidden = true; tintView?.isHidden = true; dustCanvas?.isHidden = true
            replacementBackground?.isHidden = true; placeholderImageView?.isHidden = true
        case .mask:
            wantsLayer = true; layer?.masksToBounds = true; isHidden = false
            let blur = ensureBlurView()
            let tint = ensureTintView(above: blur)
            let dust = ensureDustCanvas(initialSeed: seed, above: tint)
            blur.isHidden = false; tint.isHidden = false
            dust.seed = seed; dust.isHidden = false
            replacementBackground?.isHidden = true; placeholderImageView?.isHidden = true
            needsLayout = true
        case .replace:
            wantsLayer = true; layer?.masksToBounds = true; isHidden = false
            blurView?.isHidden = true; tintView?.isHidden = true; dustCanvas?.isHidden = true
            let (bg, icon) = ensureReplacementViews()
            bg.isHidden = false; icon.isHidden = false
            updateReplacementBackgroundColor()
            needsLayout = true
        }
    }

    override func layout() {
        super.layout()
        blurView?.frame = bounds; tintView?.frame = bounds
        dustCanvas?.frame = bounds; replacementBackground?.frame = bounds
        if let placeholderImageView {
            let symbolSide = max(24, min(bounds.width, bounds.height) * 0.28)
            placeholderImageView.frame = CGRect(
                x: (bounds.width - symbolSide) / 2, y: (bounds.height - symbolSide) / 2,
                width: symbolSide, height: symbolSide
            )
        }
    }

    private func updateReplacementBackgroundColor() {
        guard let replacementBackground else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color: NSColor = isDark
            ? NSColor(srgbRed: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
            : .controlBackgroundColor
        replacementBackground.layer?.backgroundColor = color.cgColor
    }

    private func ensureBlurView() -> NSVisualEffectView {
        if let blurView { return blurView }
        let view = NSVisualEffectView(frame: bounds)
        view.material = .hudWindow; view.blendingMode = .withinWindow; view.state = .active
        view.appearance = NSAppearance(named: .darkAqua); view.autoresizingMask = [.width, .height]
        addSubview(view); blurView = view
        return view
    }

    private func ensureTintView(above blur: NSView) -> NSView {
        if let tintView { return tintView }
        let view = NSView(frame: bounds)
        view.wantsLayer = true; view.autoresizingMask = [.width, .height]
        view.layer?.backgroundColor = NSColor(srgbRed: 28 / 255, green: 30 / 255, blue: 44 / 255, alpha: 0.22).cgColor
        addSubview(view, positioned: .above, relativeTo: blur); tintView = view
        return view
    }

    private func ensureDustCanvas(initialSeed: Int, above tint: NSView) -> MacNsfwDustCanvasNSView {
        if let dustCanvas { return dustCanvas }
        let canvas = MacNsfwDustCanvasNSView(seed: initialSeed)
        canvas.frame = bounds; canvas.autoresizingMask = [.width, .height]
        addSubview(canvas, positioned: .above, relativeTo: tint); dustCanvas = canvas
        return canvas
    }

    private func ensureReplacementViews() -> (NSView, NSImageView) {
        if let replacementBackground, let placeholderImageView { return (replacementBackground, placeholderImageView) }
        let bg = NSView(frame: bounds)
        bg.wantsLayer = true; bg.autoresizingMask = [.width, .height]
        addSubview(bg)

        let icon = NSImageView()
        let config = NSImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
        icon.image = NSImage(systemSymbolName: "eye.slash.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        icon.contentTintColor = .secondaryLabelColor; icon.imageScaling = .scaleProportionallyUpOrDown
        addSubview(icon)

        replacementBackground = bg; placeholderImageView = icon
        updateReplacementBackgroundColor()
        return (bg, icon)
    }
}

// MARK: - SwiftUI Bridge

/// SwiftUI wrapper around `MacNsfwStarMaskNSView` for artwork thumbnails, novel covers,
/// and horizontal shelves.
struct MacNsfwStarMaskOverlay: NSViewRepresentable {
    let decision: ContentFilterDecision
    let seed: Int

    init(decision: ContentFilterDecision, seed: Int = 0) {
        self.decision = decision
        self.seed = seed
    }

    func makeNSView(context: Context) -> MacNsfwStarMaskNSView {
        let view = MacNsfwStarMaskNSView()
        view.apply(decision: decision, seed: seed)
        return view
    }

    func updateNSView(_ nsView: MacNsfwStarMaskNSView, context: Context) {
        nsView.apply(decision: decision, seed: seed)
    }
}

extension View {
    /// Applies 1:1 blurred + animated GPU Voronoi starry-dust masking (or opaque
    /// replacement card) matching iOS `NsfwStarMaskView`.
    func macContentFilterOverlay(decision: ContentFilterDecision, seed: Int = 0) -> some View {
        self
            .blur(radius: decision == .mask ? 22 : 0)
            .clipped()
            .overlay {
                if decision == .mask || decision == .replace {
                    MacNsfwStarMaskOverlay(decision: decision, seed: seed)
                        .allowsHitTesting(false)
                }
            }
    }
}
