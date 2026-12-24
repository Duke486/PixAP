import PixAPCore
import UIKit

// MARK: - Crisp Outlined 20pt Festive Bookmark Icon Bridge (iOS / iPadOS)

enum HolidayBookmarkIconRenderer {
    @MainActor
    static func icon(
        for festival: HolidayFestival,
        bookmarked: Bool,
        darkMode: Bool,
        displayScale: CGFloat
    ) -> (image: UIImage, isTemplate: Bool) {
        if !bookmarked,
           let sfName = HolidayBookmarkIconFactory.unbookmarkedSystemSymbol(for: festival),
           let sf = UIImage(
               systemName: sfName,
               withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
           ) {
            return (sf.withRenderingMode(.alwaysTemplate), true)
        }
        let scale = max(2.0, min(3.0, displayScale))
        if let cg = HolidayBookmarkIconFactory.makeCGImage(
            festival: festival,
            bookmarked: bookmarked,
            darkMode: darkMode,
            pointSize: 21.0,
            scale: scale
        ) {
            return (UIImage(cgImage: cg, scale: scale, orientation: .up).withRenderingMode(.alwaysOriginal), false)
        }
        let fallback = UIImage(systemName: bookmarked ? "heart.fill" : "heart") ?? UIImage()
        return (fallback.withRenderingMode(.alwaysTemplate), true)
    }
}

// MARK: - Card-Only Festive Overlay View (100% Opaque Stickers + Seasonal Particles)

/// Renders Holiday Atmosphere overlays strictly inside an `ArtworkGridCell`'s media container:
/// - Subtle seasonal `CAEmitterLayer` particles (snowflakes / petals / sparkles);
/// - 100% opaque high-craft festive stickers anchored cleanly to verified character regions
///   with exact crown-pivot rotation math.
final class HolidayCardOverlayView: UIView {
    private let stickerLayerView = UIView()
    private var emitterLayer: CAEmitterLayer?

    private var activeTask: Task<Void, Never>?
    private var activeGeneration: Int = 0
    private var currentPlacements: [HolidayStickerPlacement] = []
    private var currentFestival: HolidayFestival?
    private var currentIllustId: Int?
    private var currentIsR18Artwork: Bool = false
    private var currentIsDemoMode: Bool = false
    private var hasResolvedCurrentConfig: Bool = false
    private var currentImageAspect: CGFloat = 1.0
    private var lastLayoutSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear
        isHidden = true

        stickerLayerView.backgroundColor = .clear
        stickerLayerView.isUserInteractionEnabled = false
        addSubview(stickerLayerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        activeTask?.cancel()
    }

    func reset() {
        activeGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        currentFestival = nil
        currentIllustId = nil
        currentIsR18Artwork = false
        currentIsDemoMode = false
        hasResolvedCurrentConfig = false
        currentPlacements = []
        lastLayoutSize = .zero
        stickerLayerView.subviews.forEach { $0.removeFromSuperview() }
        emitterLayer?.removeFromSuperlayer()
        emitterLayer = nil
        isHidden = true
    }

    func configure(
        image: UIImage,
        illustId: Int,
        isR18Artwork: Bool,
        festival: HolidayFestival?,
        isDemoMode: Bool
    ) {
        guard let festival, let cgImage = image.cgImage else {
            reset()
            return
        }

        let aspect = CGFloat(max(1, cgImage.width)) / CGFloat(max(1, cgImage.height))
        if currentFestival == festival,
           currentIllustId == illustId,
           currentIsR18Artwork == isR18Artwork,
           currentIsDemoMode == isDemoMode,
           abs(currentImageAspect - aspect) < 0.01,
           (hasResolvedCurrentConfig || activeTask != nil) {
            isHidden = false
            return
        }

        activeGeneration &+= 1
        let gen = activeGeneration
        activeTask?.cancel()
        let festivalChanged = (currentFestival != festival)
        let illustChanged = (currentIllustId != illustId)
        currentFestival = festival
        currentIllustId = illustId
        currentIsR18Artwork = isR18Artwork
        currentIsDemoMode = isDemoMode
        hasResolvedCurrentConfig = false
        currentImageAspect = aspect
        isHidden = false

        if festivalChanged || illustChanged {
            currentPlacements = []
            stickerLayerView.subviews.forEach { $0.removeFromSuperview() }
        }
        if festivalChanged || emitterLayer == nil {
            configureSeasonalParticles(for: festival)
        }

        activeTask = Task(priority: .utility) { [weak self] in
            let anchors = await HolidayCardVisionEngine.shared.analyze(
                cgImage: cgImage,
                illustId: illustId,
                isDemo: isDemoMode
            )
            guard !Task.isCancelled else { return }
            let resolvedAnchors = anchors ?? HolidayCardAnchors(detections: [])
            let placements = HolidayStickerPlanner.plan(
                festival: festival,
                anchors: resolvedAnchors,
                illustId: illustId,
                isR18Artwork: isR18Artwork,
                isDemoMode: isDemoMode,
                imageAspect: aspect
            )
            await MainActor.run { [weak self] in
                guard let self, self.activeGeneration == gen, self.currentFestival == festival else { return }
                self.activeTask = nil
                self.hasResolvedCurrentConfig = true
                self.currentPlacements = placements
                self.lastLayoutSize = self.bounds.size
                self.rebuildStickerSubviews(animated: !UIAccessibility.isReduceMotionEnabled)
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stickerLayerView.frame = bounds
        if let emitter = emitterLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            emitter.frame = bounds
            emitter.emitterPosition = CGPoint(x: bounds.width * 0.5, y: -4)
            emitter.emitterSize = CGSize(width: max(1, bounds.width), height: 2)
            CATransaction.commit()
        }
        if abs(bounds.width - lastLayoutSize.width) > 0.5 || abs(bounds.height - lastLayoutSize.height) > 0.5 {
            lastLayoutSize = bounds.size
            rebuildStickerSubviews(animated: false)
        }
    }

    private func configureSeasonalParticles(for festival: HolidayFestival) {
        emitterLayer?.removeFromSuperlayer()
        emitterLayer = nil
        guard !UIAccessibility.isReduceMotionEnabled else { return }

        let emitter = CAEmitterLayer()
        emitter.frame = bounds
        emitter.emitterShape = .line
        emitter.emitterPosition = CGPoint(x: bounds.width * 0.5, y: -4)
        emitter.emitterSize = CGSize(width: max(40, bounds.width), height: 2)

        let cell = CAEmitterCell()
        cell.contents = Self.particleDotImage(for: festival)?.cgImage
        cell.birthRate = festival == .christmas ? 3.2 : 2.0
        cell.lifetime = 4.6
        cell.lifetimeRange = 1.4
        cell.velocity = festival == .christmas ? 28 : 22
        cell.velocityRange = 14
        // In UIKit Top-Left coordinates (+Y downward), pi/2 emits downward.
        cell.emissionLongitude = .pi * 0.5
        cell.emissionRange = 0.35
        cell.xAcceleration = festival == .christmas ? 4 : 0
        cell.yAcceleration = 6
        cell.scale = festival == .christmas ? 0.42 : 0.36
        cell.scaleRange = 0.22
        cell.alphaSpeed = -0.14
        cell.spin = 0.8
        cell.spinRange = 1.4
        emitter.emitterCells = [cell]

        layer.addSublayer(emitter)
        emitterLayer = emitter
    }

    private func rebuildStickerSubviews(animated: Bool) {
        stickerLayerView.subviews.forEach { $0.removeFromSuperview() }
        guard bounds.width > 12, bounds.height > 12, !currentPlacements.isEmpty else { return }

        let imageFrame = Self.aspectFillImageFrame(imageAspect: currentImageAspect, in: bounds)

        for placement in currentPlacements {
            guard case .asset(let asset) = placement.style,
                  let cg = asset.loadCGImage() else {
                continue
            }
            let aspect = CGFloat(max(1, cg.width)) / CGFloat(max(1, cg.height))
            var stickerW = max(16, min(bounds.width * 0.66, imageFrame.width * placement.normalizedWidth))
            var stickerH = stickerW / max(0.35, aspect)

            let anchorX = imageFrame.minX + imageFrame.width * placement.normalizedCenter.x
            let anchorY = imageFrame.minY + imageFrame.height * placement.normalizedCenter.y

            // If headwear is very close to the top card edge, gently scale down (never shove down into eyes!).
            if placement.anchorYFraction > 0.65 {
                let headroom = anchorY - 2
                let neededAbove = stickerH * placement.anchorYFraction
                if headroom > 10 && neededAbove > headroom {
                    let shrink = max(0.72, headroom / neededAbove)
                    stickerW *= shrink
                    stickerH *= shrink
                }
            }

            // Exact rotation around `(anchorXFraction, anchorYFraction)` so asymmetric hats stay dead-center on the skull.
            let theta = placement.rotationRadians
            let dx = (0.5 - placement.anchorXFraction) * stickerW
            let dy = (0.5 - placement.anchorYFraction) * stickerH
            let center = CGPoint(
                x: anchorX + cos(theta) * dx - sin(theta) * dy,
                y: anchorY + sin(theta) * dx + cos(theta) * dy
            )
            guard bounds.insetBy(dx: -stickerW * 0.25, dy: -stickerH * 0.25).contains(center) else { continue }

            let view = UIImageView(image: UIImage(cgImage: cg))
            view.contentMode = .scaleAspectFit
            view.isUserInteractionEnabled = false
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.30
            view.layer.shadowRadius = 3.5
            view.layer.shadowOffset = CGSize(width: 0, height: 2.0)
            view.bounds = CGRect(x: 0, y: 0, width: stickerW, height: stickerH)
            view.center = center
            let targetTransform = CGAffineTransform(rotationAngle: theta)
            stickerLayerView.addSubview(view)

            if animated {
                view.alpha = 0
                view.transform = targetTransform.scaledBy(x: 0.72, y: 0.72)
                UIView.animate(
                    springDuration: 0.28,
                    bounce: 0.24,
                    initialSpringVelocity: 0,
                    delay: 0,
                    options: [.allowUserInteraction, .beginFromCurrentState]
                ) {
                    view.alpha = 1
                    view.transform = targetTransform
                }
            } else {
                view.alpha = 1
                view.transform = targetTransform
            }
        }
    }

    private static func aspectFillImageFrame(imageAspect: CGFloat, in container: CGRect) -> CGRect {
        let safeAspect = max(0.1, imageAspect)
        let containerAspect = container.width / max(1, container.height)
        if safeAspect > containerAspect {
            let h = container.height
            let w = h * safeAspect
            return CGRect(x: (container.width - w) * 0.5, y: 0, width: w, height: h)
        } else {
            let w = container.width
            let h = w / safeAspect
            return CGRect(x: 0, y: (container.height - h) * 0.5, width: w, height: h)
        }
    }

    // MARK: - Cached Particle Sprite

    private static let particleCache = NSCache<NSString, UIImage>()

    private static func particleDotImage(for festival: HolidayFestival) -> UIImage? {
        let key = "pt_\(festival.rawValue)" as NSString
        if let hit = particleCache.object(forKey: key) { return hit }
        let size = CGSize(width: 14, height: 14)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        format.opaque = false
        let tint = UIColor(pixapARGB: festival.particleTintARGB)
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let center = CGPoint(x: 7, y: 7)
            let colors = [tint.withAlphaComponent(0.95).cgColor, tint.withAlphaComponent(0.0).cgColor] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
                cg.drawRadialGradient(grad, startCenter: center, startRadius: 1.0, endCenter: center, endRadius: 6.8, options: [])
            }
        }
        particleCache.setObject(img, forKey: key)
        return img
    }
}

private extension UIColor {
    convenience init(pixapARGB argb: Int) {
        let u = UInt32(truncatingIfNeeded: argb)
        self.init(
            red: CGFloat((u >> 16) & 255) / 255.0,
            green: CGFloat((u >> 8) & 255) / 255.0,
            blue: CGFloat(u & 255) / 255.0,
            alpha: 1.0
        )
    }
}
