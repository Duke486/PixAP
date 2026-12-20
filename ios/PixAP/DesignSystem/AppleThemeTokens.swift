import PixAPCore
import SwiftUI
import UIKit

enum AppleThemeTokens {
    static let pixivBlue = UIColor(red: 0, green: 150.0 / 255, blue: 250.0 / 255, alpha: 1)
}

// MARK: - Global Haptic Feedback Helper (honors `AppSettingsStore.hapticFeedback`)

enum PixAPHaptics {
    @MainActor private static var impactGenerators: [Int: UIImpactFeedbackGenerator] = [:]
    @MainActor private static let notificationGenerator = UINotificationFeedbackGenerator()
    @MainActor private static let selectionGenerator = UISelectionFeedbackGenerator()

    @MainActor
    private static func impactGenerator(for style: UIImpactFeedbackGenerator.FeedbackStyle) -> UIImpactFeedbackGenerator {
        if let existing = impactGenerators[style.rawValue] {
            return existing
        }
        let gen = UIImpactFeedbackGenerator(style: style)
        impactGenerators[style.rawValue] = gen
        return gen
    }

    static var isEnabled: Bool {
        PixAPRuntime.shared.settings.hapticFeedback
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                impactGenerator(for: style).impactOccurred()
            }
        } else {
            DispatchQueue.main.async {
                impactGenerator(for: style).impactOccurred()
            }
        }
    }

    static func notification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                notificationGenerator.notificationOccurred(type)
            }
        } else {
            DispatchQueue.main.async {
                notificationGenerator.notificationOccurred(type)
            }
        }
    }

    static func selection() {
        guard isEnabled else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                selectionGenerator.selectionChanged()
            }
        } else {
            DispatchQueue.main.async {
                selectionGenerator.selectionChanged()
            }
        }
    }
}

// MARK: - OLED Dark Dynamic Surface Colors

// 用户决策：色彩模式固定三档，深色模式默认为 OLED 纯黑（#000000），不做独立 AMOLED 开关。
extension UIColor {
    /// Primary canvas background: pure OLED `#000000` in Dark mode,
    /// native `.systemGroupedBackground` in Light mode.
    static let pixapGroupedBackground: UIColor = UIColor { trait in
        if trait.userInterfaceStyle == .dark {
            return .black
        }
        #if targetEnvironment(macCatalyst)
        return UIColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1) // #F2F2F7 clear grouped canvas contrast on Mac
        #else
        return UIColor.systemGroupedBackground.resolvedColor(with: trait)
        #endif
    }

    /// Elevated card / grouped list row background: deep charcoal `#131315` in OLED Dark mode,
    /// native `.secondarySystemGroupedBackground` in Light mode.
    static let pixapCardBackground: UIColor = UIColor { trait in
        if trait.userInterfaceStyle == .dark {
            return UIColor(red: 0.075, green: 0.075, blue: 0.082, alpha: 1)
        }
        #if targetEnvironment(macCatalyst)
        return .white
        #else
        return UIColor.secondarySystemGroupedBackground.resolvedColor(with: trait)
        #endif
    }
}

extension Color {
    static let pixapGroupedBackground = Color(uiColor: .pixapGroupedBackground)
    static let pixapCardBackground = Color(uiColor: .pixapCardBackground)
}

// MARK: - Elegant Non-Linear Horizontal Loading Bar

/// Sleek GPU-composited non-linear horizontal progress bar (zero main-thread CPU
/// overhead during scrolling; no percentage text). Used in Spotlight Detail
/// loading states and the full-screen Artwork Zoom Viewer.
final class NonLinearHorizontalProgressBar: UIView {
    enum Style {
        case spotlight
        case viewer
    }

    private enum Mode: Equatable {
        case idle
        case indeterminate
        case determinate(Double)
    }

    private let style: Style
    private let trackLayer = CALayer()
    private let primaryBarLayer = CAGradientLayer()
    private let secondaryBarLayer = CAGradientLayer()
    private var mode: Mode = .idle
    private var lastLayoutSize: CGSize = .zero

    init(style: Style = .spotlight) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        backgroundColor = .clear

        layer.addSublayer(trackLayer)
        trackLayer.masksToBounds = true
        trackLayer.addSublayer(primaryBarLayer)
        trackLayer.addSublayer(secondaryBarLayer)

        primaryBarLayer.startPoint = CGPoint(x: 0, y: 0.5)
        primaryBarLayer.endPoint = CGPoint(x: 1, y: 0.5)
        secondaryBarLayer.startPoint = CGPoint(x: 0, y: 0.5)
        secondaryBarLayer.endPoint = CGPoint(x: 1, y: 0.5)

        applyColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        switch style {
        case .spotlight:
            return CGSize(width: UIView.noIntrinsicMetric, height: 3.5)
        case .viewer:
            return CGSize(width: 112, height: 3.5)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard abs(size.width - lastLayoutSize.width) > 0.5
            || abs(size.height - lastLayoutSize.height) > 0.5 else {
            return
        }
        lastLayoutSize = size

        let h = max(2, size.height)
        let r = h * 0.5
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        trackLayer.frame = bounds
        trackLayer.cornerRadius = r
        primaryBarLayer.cornerRadius = r
        secondaryBarLayer.cornerRadius = r
        CATransaction.commit()

        guard size.width > 4 else { return }
        switch mode {
        case .idle:
            break
        case .indeterminate:
            if window != nil {
                restartLayerAnimations()
            }
        case .determinate(let fraction):
            updateDeterminateBar(fraction: fraction, animated: false)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && bounds.width > 4 {
            switch mode {
            case .idle:
                break
            case .indeterminate:
                restartLayerAnimations()
            case .determinate(let fraction):
                updateDeterminateBar(fraction: fraction, animated: false)
            }
        } else if window == nil {
            primaryBarLayer.removeAllAnimations()
            secondaryBarLayer.removeAllAnimations()
        }
    }

    /// Updates the progress bar to display real download progress (`0.0...1.0`) when
    /// `fraction` is non-nil, or falls back to a subtle indeterminate sweep while waiting
    /// for response headers / chunked transfers without `Content-Length`.
    func setProgress(_ fraction: Double?, animated: Bool = true) {
        guard let rawFraction = fraction else {
            startAnimating()
            return
        }
        let clamped = min(max(rawFraction, 0.0), 1.0)
        let wasDeterminate: Bool
        if case .determinate = mode {
            wasDeterminate = true
        } else {
            wasDeterminate = false
        }

        mode = .determinate(clamped)
        layer.removeAllAnimations()
        isHidden = false
        alpha = 1

        if !wasDeterminate {
            primaryBarLayer.removeAllAnimations()
            secondaryBarLayer.removeAllAnimations()
            primaryBarLayer.opacity = 1
            secondaryBarLayer.isHidden = true
            applyColors()
        }

        if bounds.width > 4 {
            // Snap cleanly from the left edge when leaving indeterminate sweep,
            // then smoothly interpolate all subsequent byte-level updates.
            updateDeterminateBar(fraction: clamped, animated: animated && wasDeterminate)
        }
    }

    func startAnimating() {
        if mode == .indeterminate && !isHidden && alpha > 0.99 {
            return
        }
        mode = .indeterminate
        layer.removeAllAnimations()
        isHidden = false
        alpha = 1
        secondaryBarLayer.isHidden = false
        primaryBarLayer.opacity = 1
        applyColors()
        if window != nil && bounds.width > 4 {
            restartLayerAnimations()
        }
    }

    func stopAnimating(animated: Bool = true) {
        guard mode != .idle || !isHidden else { return }
        mode = .idle
        let cleanup = {
            self.primaryBarLayer.removeAllAnimations()
            self.secondaryBarLayer.removeAllAnimations()
            self.isHidden = true
            self.alpha = 1
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && window != nil {
            UIView.animate(
                withDuration: 0.22,
                delay: 0,
                options: [.curveEaseOut, .beginFromCurrentState]
            ) {
                self.alpha = 0
            } completion: { _ in
                if self.mode == .idle {
                    cleanup()
                }
            }
        } else {
            cleanup()
        }
    }

    private func updateDeterminateBar(fraction: Double, animated: Bool) {
        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 0 else { return }

        let clamped = min(max(fraction, 0.0), 1.0)
        let targetW: CGFloat
        if clamped <= 0.001 {
            targetW = 0
        } else {
            targetW = min(w, max(h, w * CGFloat(clamped)))
        }

        CATransaction.begin()
        if animated && !UIAccessibility.isReduceMotionEnabled && window != nil {
            CATransaction.setDisableActions(false)
            CATransaction.setAnimationDuration(0.14)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        primaryBarLayer.bounds = CGRect(x: 0, y: 0, width: targetW, height: h)
        primaryBarLayer.position = CGPoint(x: targetW * 0.5, y: h * 0.5)
        secondaryBarLayer.frame = .zero
        CATransaction.commit()
    }

    private func applyColors() {
        let isDeterminate: Bool
        if case .determinate = mode {
            isDeterminate = true
        } else {
            isDeterminate = false
        }

        switch style {
        case .spotlight:
            let accent = AppleThemeTokens.pixivBlue
            let resolvedCyan = UIColor.systemCyan.resolvedColor(with: traitCollection)
            let softTrack = UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.12)
                    : accent.withAlphaComponent(0.14)
            }
            trackLayer.backgroundColor = softTrack.resolvedColor(with: traitCollection).cgColor
            if isDeterminate {
                primaryBarLayer.colors = [
                    accent.cgColor,
                    resolvedCyan.cgColor,
                ]
            } else {
                primaryBarLayer.colors = [
                    accent.withAlphaComponent(0.35).cgColor,
                    accent.cgColor,
                    resolvedCyan.cgColor,
                    accent.withAlphaComponent(0.55).cgColor,
                ]
            }
            secondaryBarLayer.colors = [
                accent.withAlphaComponent(0.25).cgColor,
                accent.withAlphaComponent(0.92).cgColor,
                accent.withAlphaComponent(0.35).cgColor,
            ]
        case .viewer:
            trackLayer.backgroundColor = UIColor.white.withAlphaComponent(isDeterminate ? 0.22 : 0.20).cgColor
            if isDeterminate {
                primaryBarLayer.colors = [
                    UIColor.white.withAlphaComponent(0.86).cgColor,
                    UIColor.white.withAlphaComponent(0.98).cgColor,
                    UIColor.white.cgColor,
                ]
            } else {
                primaryBarLayer.colors = [
                    UIColor.white.withAlphaComponent(0.35).cgColor,
                    UIColor.white.withAlphaComponent(0.96).cgColor,
                    UIColor.white.withAlphaComponent(0.45).cgColor,
                ]
            }
            secondaryBarLayer.colors = [
                UIColor.white.withAlphaComponent(0.20).cgColor,
                UIColor.white.withAlphaComponent(0.85).cgColor,
                UIColor.white.withAlphaComponent(0.25).cgColor,
            ]
        }
    }

    private func restartLayerAnimations() {
        primaryBarLayer.removeAllAnimations()
        secondaryBarLayer.removeAllAnimations()

        let w = bounds.width
        let h = bounds.height
        guard w > 4, h > 0 else { return }

        if UIAccessibility.isReduceMotionEnabled {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            primaryBarLayer.frame = CGRect(x: 0, y: 0, width: w, height: h)
            secondaryBarLayer.frame = .zero
            CATransaction.commit()
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.35
            pulse.toValue = 0.95
            pulse.duration = 0.9
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            primaryBarLayer.add(pulse, forKey: "reduceMotionPulse")
            return
        }

        // Primary non-linear sweep: stretches gracefully as it accelerates across the track
        // and tapers smoothly on exit using asymmetric cubic Bezier curves.
        let cycle: CFTimeInterval = 1.65
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        primaryBarLayer.bounds = CGRect(x: 0, y: 0, width: w * 0.36, height: h)
        primaryBarLayer.position = CGPoint(x: -w * 0.25, y: h * 0.5)
        secondaryBarLayer.bounds = CGRect(x: 0, y: 0, width: w * 0.22, height: h)
        secondaryBarLayer.position = CGPoint(x: -w * 0.25, y: h * 0.5)
        CATransaction.commit()

        let easeSweep = CAMediaTimingFunction(controlPoints: 0.65, 0.0, 0.35, 1.0)
        let easeFastOut = CAMediaTimingFunction(controlPoints: 0.22, 0.95, 0.36, 1.0)

        let pPos = CAKeyframeAnimation(keyPath: "position.x")
        pPos.values = [-w * 0.28, w * 0.42, w * 1.32, w * 1.32]
        pPos.keyTimes = [0.0, 0.46, 0.78, 1.0]
        pPos.timingFunctions = [easeSweep, easeFastOut, CAMediaTimingFunction(name: .linear)]

        let pWidth = CAKeyframeAnimation(keyPath: "bounds.size.width")
        pWidth.values = [w * 0.16, w * 0.54, w * 0.18, w * 0.16]
        pWidth.keyTimes = [0.0, 0.44, 0.78, 1.0]
        pWidth.timingFunctions = [easeSweep, easeFastOut, CAMediaTimingFunction(name: .linear)]

        let pGroup = CAAnimationGroup()
        pGroup.animations = [pPos, pWidth]
        pGroup.duration = cycle
        pGroup.repeatCount = .infinity
        pGroup.isRemovedOnCompletion = false
        primaryBarLayer.add(pGroup, forKey: "nonlinearPrimary")

        // Secondary trailing wave offset in phase for fluid continuous cadence.
        let sPos = CAKeyframeAnimation(keyPath: "position.x")
        sPos.values = [-w * 0.24, -w * 0.24, w * 0.52, w * 1.28]
        sPos.keyTimes = [0.0, 0.42, 0.76, 1.0]
        sPos.timingFunctions = [CAMediaTimingFunction(name: .linear), easeSweep, easeFastOut]

        let sWidth = CAKeyframeAnimation(keyPath: "bounds.size.width")
        sWidth.values = [w * 0.12, w * 0.14, w * 0.38, w * 0.12]
        sWidth.keyTimes = [0.0, 0.42, 0.74, 1.0]
        sWidth.timingFunctions = [CAMediaTimingFunction(name: .linear), easeSweep, easeFastOut]

        let sGroup = CAAnimationGroup()
        sGroup.animations = [sPos, sWidth]
        sGroup.duration = cycle
        sGroup.repeatCount = .infinity
        sGroup.isRemovedOnCompletion = false
        secondaryBarLayer.add(sGroup, forKey: "nonlinearSecondary")
    }
}

// MARK: - Dynamic Artwork Accent Palette

/// Harmonious Light/Dark palette derived from the artwork's first page.
/// - Light mode: soft pastel theme tint blended with luminous white surfaces and deep theme ink.
/// - Dark mode: soft theme tint blended with deep charcoal surfaces and luminous pale ink.
struct ArtworkDynamicPalette: Equatable {
    let hue: CGFloat
    let saturation: CGFloat
    let isMonochrome: Bool

    static let neutralDefault = ArtworkDynamicPalette(
        hue: 204.0 / 360.0, // Pixiv Blue hue
        saturation: 0.42,
        isMonochrome: true
    )

    var infoCardTintOverlay: UIColor {
        let h = hue
        let s = isMonochrome ? 0.04 : min(max(saturation, 0.18), 0.44)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.45, brightness: 0.24, alpha: 0.14)
            } else {
                return UIColor(hue: h, saturation: s * 0.24, brightness: 0.99, alpha: 0.15)
            }
        }
    }

    var authorCardBackground: UIColor {
        let h = hue
        let s = isMonochrome ? 0.05 : min(max(saturation, 0.24), 0.55)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.58, brightness: 0.20, alpha: 0.78)
            } else {
                return UIColor(hue: h, saturation: s * 0.26, brightness: 0.99, alpha: 0.86)
            }
        }
    }

    var authorCardBorder: UIColor {
        let h = hue
        let s = isMonochrome ? 0.06 : min(max(saturation, 0.28), 0.60)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.50, brightness: 0.72, alpha: 0.20)
            } else {
                return UIColor(hue: h, saturation: s * 0.48, brightness: 0.80, alpha: 0.28)
            }
        }
    }

    var tagBackground: UIColor {
        let h = hue
        let s = isMonochrome ? 0.06 : min(max(saturation, 0.25), 0.58)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.62, brightness: 0.25, alpha: 0.84)
            } else {
                return UIColor(hue: h, saturation: s * 0.30, brightness: 0.985, alpha: 0.90)
            }
        }
    }

    var tagBorder: UIColor {
        let h = hue
        let s = isMonochrome ? 0.06 : min(max(saturation, 0.30), 0.62)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.55, brightness: 0.72, alpha: 0.24)
            } else {
                return UIColor(hue: h, saturation: s * 0.52, brightness: 0.76, alpha: 0.28)
            }
        }
    }

    var tagForeground: UIColor {
        let h = hue
        let s = isMonochrome ? 0.08 : min(max(saturation, 0.35), 0.74)
        return UIColor { trait in
            if trait.userInterfaceStyle == .dark {
                return UIColor(hue: h, saturation: s * 0.34, brightness: 0.96, alpha: 1.0)
            } else {
                return UIColor(hue: h, saturation: s * 0.88, brightness: 0.34, alpha: 1.0)
            }
        }
    }

    var followAccentBackground: UIColor {
        UIColor { trait in
            self.resolvedFollowAccent(isDark: trait.userInterfaceStyle == .dark).background
        }
    }

    var followAccentForeground: UIColor {
        UIColor { trait in
            self.resolvedFollowAccent(isDark: trait.userInterfaceStyle == .dark).foreground
        }
    }

    // MARK: - WCAG 2.1 sRGB Luminance & Contrast Self-Correction

    private static func linearizeSRGBChannel(_ channel: CGFloat) -> CGFloat {
        let clamped = min(max(channel, 0), 1)
        if clamped <= 0.04045 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }

    static func relativeLuminance(r: CGFloat, g: CGFloat, b: CGFloat) -> CGFloat {
        0.2126 * linearizeSRGBChannel(r)
            + 0.7152 * linearizeSRGBChannel(g)
            + 0.0722 * linearizeSRGBChannel(b)
    }

    static func relativeLuminance(of color: UIColor) -> CGFloat {
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return relativeLuminance(r: r, g: g, b: b)
        }
        var white: CGFloat = 0
        if color.getWhite(&white, alpha: &a) {
            return relativeLuminance(r: white, g: white, b: white)
        }
        return 0
    }

    static func contrastRatio(between first: UIColor, and second: UIColor) -> CGFloat {
        let l1 = relativeLuminance(of: first)
        let l2 = relativeLuminance(of: second)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    /// Resolves a WCAG AA (>= 4.5:1) background/foreground pair for the Follow CTA.
    /// Prefers smoothly lowering perceived background brightness until white text
    /// clears 4.5:1; for ultra-bright hues (e.g. yellow/lime in Dark mode) where
    /// darkening would turn muddy, preserves a luminous accent with deep dark ink.
    private func resolvedFollowAccent(isDark: Bool) -> (background: UIColor, foreground: UIColor) {
        let targetContrast: CGFloat = 4.55
        let h: CGFloat
        let s: CGFloat
        let initialBri: CGFloat

        if isMonochrome {
            var mh: CGFloat = 204.0 / 360.0
            var ms: CGFloat = 1.0
            var mb: CGFloat = 250.0 / 255.0
            var ma: CGFloat = 1.0
            _ = AppleThemeTokens.pixivBlue.getHue(&mh, saturation: &ms, brightness: &mb, alpha: &ma)
            h = mh
            s = ms
            initialBri = mb
        } else {
            h = hue
            let baseSat = min(max(saturation, 0.50), 0.76)
            s = isDark ? baseSat * 0.88 : baseSat * 0.92
            initialBri = isDark ? 0.76 : 0.68
        }

        let initialColor = UIColor(hue: h, saturation: s, brightness: initialBri, alpha: 1.0)
        if Self.contrastRatio(between: initialColor, and: .white) >= targetContrast {
            return (initialColor, .white)
        }

        // Binary-search brightness downward to smoothly meet >= 4.55:1 against white.
        let adjustedSat = isMonochrome ? s : min(0.92, s * 1.06)
        var lo: CGFloat = 0.22
        var hi: CGFloat = initialBri
        for _ in 0..<18 {
            let mid = (lo + hi) * 0.5
            let probe = UIColor(hue: h, saturation: adjustedSat, brightness: mid, alpha: 1.0)
            if Self.contrastRatio(between: probe, and: .white) >= targetContrast {
                lo = mid
            } else {
                hi = mid
            }
        }
        let darkenedColor = UIColor(hue: h, saturation: adjustedSat, brightness: lo, alpha: 1.0)
        let minHealthyBrightness: CGFloat = isDark ? 0.48 : 0.44
        if lo >= minHealthyBrightness && Self.contrastRatio(between: darkenedColor, and: .white) >= 4.5 {
            return (darkenedColor, .white)
        }

        // Ultra-bright hue fallback: keep vibrant bright surface with high-contrast dark ink.
        let luminousBri = max(initialBri, isDark ? 0.80 : 0.76)
        let luminousBg = UIColor(hue: h, saturation: s, brightness: luminousBri, alpha: 1.0)
        let darkInk = UIColor(hue: h, saturation: min(0.35, s * 0.40), brightness: 0.10, alpha: 1.0)
        if Self.contrastRatio(between: luminousBg, and: darkInk) >= 4.5 {
            return (luminousBg, darkInk)
        }
        return (darkenedColor, .white)
    }

    /// Extracts a harmonious dominant theme hue from `image` off the main thread.
    static func extract(from image: UIImage) -> ArtworkDynamicPalette {
        let sampleSide = 24
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let small = UIGraphicsImageRenderer(
            size: CGSize(width: sampleSide, height: sampleSide),
            format: format
        ).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
        }
        guard let cg = small.cgImage else { return .neutralDefault }

        var pixels = [UInt8](repeating: 0, count: sampleSide * sampleSide * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let drawn = pixels.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: sampleSide,
                      height: sampleSide,
                      bitsPerComponent: 8,
                      bytesPerRow: sampleSide * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))
            return true
        }
        guard drawn else { return .neutralDefault }

        let binCount = 24
        var binWeights = Array(repeating: 0.0, count: binCount)
        var binHueSin = Array(repeating: 0.0, count: binCount)
        var binHueCos = Array(repeating: 0.0, count: binCount)
        var binSatSum = Array(repeating: 0.0, count: binCount)
        var totalVibrantWeight = 0.0
        var highSatPixelCount = 0
        let totalPixels = sampleSide * sampleSide

        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255.0
            let g = Double(pixels[i + 1]) / 255.0
            let b = Double(pixels[i + 2]) / 255.0

            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let brightness = maxC
            let saturation = maxC > 0.001 ? (delta / maxC) : 0.0

            // Skip washed-out whites, pure blacks, and near-neutral grays
            guard saturation > 0.14, brightness > 0.14, brightness < 0.97 else { continue }
            if saturation >= 0.20 {
                highSatPixelCount += 1
            }

            var hue = 0.0
            if delta > 0.0001 {
                if maxC == r {
                    hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
                } else if maxC == g {
                    hue = (b - r) / delta + 2.0
                } else {
                    hue = (r - g) / delta + 4.0
                }
                hue /= 6.0
                if hue < 0 { hue += 1.0 }
            }

            // Favor moderately saturated, mid-to-bright tones over muddy shadows
            let brightScore = 1.0 - abs(brightness - 0.65) * 0.75
            let weight = pow(saturation, 1.25) * max(0.2, brightScore)
            let bin = min(binCount - 1, max(0, Int(floor(hue * Double(binCount)))))
            let angle = hue * 2.0 * .pi
            binWeights[bin] += weight
            binHueSin[bin] += sin(angle) * weight
            binHueCos[bin] += cos(angle) * weight
            binSatSum[bin] += saturation * weight
            totalVibrantWeight += weight
        }

        // Monochrome / grayscale manga fallback: require both meaningful total chromatic
        // weight (>= 18.0) and >= 3% high-saturation pixels so a tiny red stamp or logo
        // on a B&W manga page never tints the entire card.
        let highSatRatio = Double(highSatPixelCount) / Double(max(1, totalPixels))
        guard totalVibrantWeight >= 18.0,
              highSatRatio >= 0.03,
              let bestBin = binWeights.enumerated().max(by: { $0.element < $1.element })?.offset else {
            return .neutralDefault
        }

        // Blend winning bin with its immediate circular neighbors for stability
        let prevBin = (bestBin + binCount - 1) % binCount
        let nextBin = (bestBin + 1) % binCount
        let wSum = binWeights[bestBin] + binWeights[prevBin] * 0.5 + binWeights[nextBin] * 0.5
        guard wSum > 0.001 else { return .neutralDefault }

        let sinSum = binHueSin[bestBin] + binHueSin[prevBin] * 0.5 + binHueSin[nextBin] * 0.5
        let cosSum = binHueCos[bestBin] + binHueCos[prevBin] * 0.5 + binHueCos[nextBin] * 0.5
        let satSum = binSatSum[bestBin] + binSatSum[prevBin] * 0.5 + binSatSum[nextBin] * 0.5

        var avgAngle = atan2(sinSum, cosSum)
        if avgAngle < 0 { avgAngle += 2.0 * .pi }
        let finalHue = CGFloat(avgAngle / (2.0 * .pi))
        let finalSat = CGFloat(min(max(satSum / wSum, 0.26), 0.72))

        return ArtworkDynamicPalette(hue: finalHue, saturation: finalSat, isMonochrome: false)
    }
}

extension UIViewController {
    /// True when the controller is attached to a window and not covered by a presented modal
    /// (such as Settings or the Novel Reader). Offscreen controllers defer network refetches
    /// until `viewWillAppear` / `viewDidAppear` so background tabs never stampede Pixiv APIs.
    var isPixAPActivelyVisible: Bool {
        guard isViewLoaded, view.window != nil else { return false }
        var cursor: UIViewController? = self
        while let current = cursor {
            if let presented = current.presentedViewController, !presented.isBeingDismissed {
                return false
            }
            cursor = current.parent
        }
        return true
    }
}

// MARK: - Open-Corner External Link Vector Icon

// 用户决策：外链图标采用右上角开口圆角方框 + 斜向外射出的箭头（视觉尺度与线宽对齐系统 chevron.right，告别局促的封闭小方框）。
struct PixAPExternalLinkIcon: View {
    var size: CGFloat = 13
    var lineWidth: CGFloat = 1.35

    var body: some View {
        PixAPExternalLinkShape()
            .stroke(
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Renders the exact same open-corner external link vector path as a template `UIImage`
    /// for UIKit navigation bar items and buttons.
    @MainActor
    static func uiImage(size: CGFloat = 19, lineWidth: CGFloat = 1.75) -> UIImage {
        let extraInset = max(0, ceil(lineWidth * 0.5 - size * 0.12))
        let canvas = CGSize(width: size + extraInset * 2, height: size + extraInset * 2)
        let drawRect = CGRect(x: extraInset, y: extraInset, width: size, height: size)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        let image = renderer.image { ctx in
            let cgPath = PixAPExternalLinkShape().path(in: drawRect).cgPath
            ctx.cgContext.addPath(cgPath)
            ctx.cgContext.setStrokeColor(UIColor.black.cgColor)
            ctx.cgContext.setLineWidth(lineWidth)
            ctx.cgContext.setLineCap(.round)
            ctx.cgContext.setLineJoin(.round)
            ctx.cgContext.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
}

private struct PixAPExternalLinkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s * 0.5
        let oy = rect.midY - s * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }
        let r = s * 0.16

        var path = Path()
        // Open-top-right rounded square frame (0.12...0.88), collinear with the arrowhead
        // wings and separated by a generous 0.21s cutout so caps never collide at small sizes.
        path.move(to: pt(0.42, 0.12))
        path.addArc(tangent1End: pt(0.12, 0.12), tangent2End: pt(0.12, 0.88), radius: r)
        path.addArc(tangent1End: pt(0.12, 0.88), tangent2End: pt(0.88, 0.88), radius: r)
        path.addArc(tangent1End: pt(0.88, 0.88), tangent2End: pt(0.88, 0.58), radius: r)
        path.addLine(to: pt(0.88, 0.58))

        // Crisp 45° diagonal arrow shooting outward through the open top-right corner
        path.move(to: pt(0.45, 0.55))
        path.addLine(to: pt(0.88, 0.12))

        path.move(to: pt(0.63, 0.12))
        path.addLine(to: pt(0.88, 0.12))
        path.addLine(to: pt(0.88, 0.37))
        return path
    }
}

// MARK: - Bubbleless Typographic `文A` Translation Icon

// 用户决策：大图查看页、评论区、小说卡片与阅读器内的翻译按钮统一采用不带对话气泡的纯净「文A」矢量图标，避免气泡造型显得局促冗余。
struct PixAPTranslateIcon: View {
    var size: CGFloat = 14
    var lineWidth: CGFloat = 1.35

    var body: some View {
        PixAPTranslateGlyphShape()
            .stroke(
                style: StrokeStyle(
                    lineWidth: lineWidth,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @MainActor
    static func uiImage(size: CGFloat = 18, lineWidth: CGFloat = 1.65) -> UIImage {
        let pad = max(1, ceil(lineWidth * 0.55))
        let canvas = CGSize(width: size + pad * 2, height: size + pad * 2)
        let drawRect = CGRect(x: pad, y: pad, width: size, height: size)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        let image = renderer.image { ctx in
            let cgPath = PixAPTranslateGlyphShape().path(in: drawRect).cgPath
            ctx.cgContext.addPath(cgPath)
            ctx.cgContext.setStrokeColor(UIColor.black.cgColor)
            ctx.cgContext.setLineWidth(lineWidth)
            ctx.cgContext.setLineCap(.round)
            ctx.cgContext.setLineJoin(.round)
            ctx.cgContext.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }

    @MainActor
    private static var inlineSpacerCache: [Int: UIImage] = [:]

    /// Transparent 1pt-tall spacer image for exact first-line character-like indent in SwiftUI `Text`,
    /// keeping line 2 flush-left at `x = 0` while reserving an exact leading slot for the inline icon button.
    @MainActor
    static func inlineIndentSpacer(width: CGFloat) -> UIImage {
        let key = max(1, Int(width.rounded()))
        if let cached = inlineSpacerCache[key] {
            return cached
        }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(key), height: 1), format: format).image { _ in }
        inlineSpacerCache[key] = img
        return img
    }
}

private struct PixAPTranslateGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let ox = rect.midX - s * 0.5
        let oy = rect.midY - s * 0.5
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * s, y: oy + y * s)
        }

        var path = Path()
        // 「文」in top-left quadrant (fuller optical footprint matching SF Symbols weight, zero bubbles)
        path.move(to: pt(0.31, 0.04))
        path.addLine(to: pt(0.31, 0.19))

        path.move(to: pt(0.04, 0.21))
        path.addLine(to: pt(0.58, 0.21))

        path.move(to: pt(0.46, 0.22))
        path.addQuadCurve(to: pt(0.08, 0.65), control: pt(0.38, 0.49))

        path.move(to: pt(0.18, 0.28))
        path.addQuadCurve(to: pt(0.52, 0.61), control: pt(0.31, 0.47))

        // 「A」in bottom-right quadrant (bolder balanced height, clean separation from 「文」)
        path.move(to: pt(0.46, 0.95))
        path.addLine(to: pt(0.70, 0.37))
        path.addLine(to: pt(0.95, 0.95))

        path.move(to: pt(0.54, 0.77))
        path.addLine(to: pt(0.86, 0.77))

        return path
    }
}
