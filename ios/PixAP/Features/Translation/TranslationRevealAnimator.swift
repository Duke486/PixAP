import PixAPCore
import UIKit

/// Native Apple-style transition helpers for AI translation reveals:
/// 1. `applyTitleBilingualShift`: Detail page main title shifts the original down, shrinks it,
///    and fades it to secondary gray while the translated title settles above.
/// 2. `applyMagicSweep`: Directional left-to-right luminous mask sweep (Apple Intelligence feel)
///    for captions, comments, artist bios, spotlight text, tags, and waterfall card titles.
/// 3. `makeToggleButton`: Minimal subtle `文/A` icon for spacious reading areas.
@MainActor
enum TranslationRevealAnimator {
    private static let sweepOverlayTag = 0x5452_5357 // "TRSW"
    private static let maxConcurrentMaskSweeps = 4
    private static var activeMaskSweepCount = 0

    /// Self-accounting overlay container that guarantees `activeMaskSweepCount` is always decremented
    /// on completion, explicit cancellation, or unexpected superview teardown (e.g. cell eviction).
    private final class SweepOverlayView: UIView {
        var onDeactivate: (() -> Void)?
        private var didDeactivate = false

        func deactivateIfNeeded() {
            guard !didDeactivate else { return }
            didDeactivate = true
            onDeactivate?()
            onDeactivate = nil
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            if superview == nil {
                deactivateIfNeeded()
            }
        }
    }

    /// Cancels any active shimmer sweep overlay attached to `view` (call in `prepareForReuse`).
    static func cancelAnimations(on view: UIView) {
        view.layer.removeAllAnimations()
        guard let superview = view.superview else { return }
        let key = overlayKey(for: view)
        var removedOverlay = false
        for sub in superview.subviews where sub.tag == sweepOverlayTag && sub.accessibilityIdentifier == key {
            (sub as? SweepOverlayView)?.deactivateIfNeeded()
            sub.layer.removeAllAnimations()
            sub.removeFromSuperview()
            removedOverlay = true
        }
        if removedOverlay {
            view.alpha = 1.0
        }
    }

    /// Replaces `label`'s text with an AI magic left-to-right gradient sweep when `animated == true`.
    /// When `animated == false` (e.g. local cache hit), sets text silently with zero overhead.
    /// Automatically degrades to a lightweight cross-dissolve when `>= 4` concurrent mask sweeps are
    /// already running so rapid scrolling never spawns dozens of offscreen mask render passes.
    static func applyMagicSweep(
        to label: UILabel,
        newText: String,
        animated: Bool
    ) {
        cancelAnimations(on: label)

        let oldText = label.text ?? ""
        if oldText == newText { return }

        guard animated,
              label.window != nil,
              let superview = label.superview,
              label.bounds.width > 4,
              label.bounds.height > 4 else {
            label.text = newText
            return
        }

        if UIAccessibility.isReduceMotionEnabled || activeMaskSweepCount >= maxConcurrentMaskSweeps {
            UIView.transition(with: label, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                label.text = newText
            }
            return
        }

        // 1) Snapshot current original label at its exact pre-change geometry before swapping text.
        let oldFrame = label.frame
        let oldSize = label.bounds.size
        guard let oldSnapshot = label.snapshotView(afterScreenUpdates: false) else {
            UIView.transition(with: label, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                label.text = newText
            }
            return
        }

        // 2) Update underlying label first and synchronously settle layout without animation so multi-line
        // labels whose line count changed have an accurate target frame before sizing the sweep overlay.
        label.text = newText
        label.invalidateIntrinsicContentSize()
        UIView.performWithoutAnimation {
            superview.setNeedsLayout()
            superview.layoutIfNeeded()
        }

        let newFrame = label.frame
        let overlayFrame: CGRect
        if newFrame.width > 4 && newFrame.height > 4 {
            overlayFrame = oldFrame.union(newFrame)
        } else {
            let fitted = label.sizeThatFits(CGSize(width: oldFrame.width, height: .greatestFiniteMagnitude))
            let targetHeight = max(oldFrame.height, ceil(fitted.height))
            overlayFrame = CGRect(x: oldFrame.minX, y: oldFrame.minY, width: oldFrame.width, height: targetHeight)
        }

        let overlayContainer = SweepOverlayView(frame: overlayFrame)
        overlayContainer.tag = sweepOverlayTag
        overlayContainer.accessibilityIdentifier = overlayKey(for: label)
        overlayContainer.isUserInteractionEnabled = false
        overlayContainer.backgroundColor = .clear
        overlayContainer.clipsToBounds = true

        // Keep old snapshot at its exact original size aligned to its pre-swap origin (never stretch vertically
        // when line counts differ between original and translated multi-line text).
        oldSnapshot.autoresizingMask = []
        oldSnapshot.frame = CGRect(
            x: oldFrame.minX - overlayFrame.minX,
            y: oldFrame.minY - overlayFrame.minY,
            width: oldSize.width,
            height: oldSize.height
        )
        overlayContainer.addSubview(oldSnapshot)

        // Soft wide-feather mask sweeping smoothly from left (0) to right (1) over the old snapshot bounds.
        let eraseMask = CAGradientLayer()
        eraseMask.frame = oldSnapshot.bounds
        eraseMask.startPoint = CGPoint(x: 0, y: 0.5)
        eraseMask.endPoint = CGPoint(x: 1, y: 0.5)
        eraseMask.colors = [
            UIColor.clear.cgColor,
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.55).cgColor,
            UIColor.black.cgColor,
        ]
        eraseMask.locations = [-0.55, -0.35, -0.10, 0.05]
        oldSnapshot.layer.mask = eraseMask

        // Subtle pearlescent sheen drifting gently along the reveal front across the full union frame.
        let accent = label.tintColor ?? UIColor.systemBlue
        let isDark = label.traitCollection.userInterfaceStyle == .dark
        let softTint = accent.withAlphaComponent(isDark ? 0.16 : 0.10)
        let softCore = (isDark ? UIColor.white : accent).withAlphaComponent(isDark ? 0.22 : 0.12)

        let shimmerBand = CAGradientLayer()
        shimmerBand.frame = overlayContainer.bounds
        shimmerBand.startPoint = CGPoint(x: 0, y: 0.5)
        shimmerBand.endPoint = CGPoint(x: 1, y: 0.5)
        shimmerBand.colors = [
            UIColor.clear.cgColor,
            softTint.cgColor,
            softCore.cgColor,
            softTint.cgColor,
            UIColor.clear.cgColor,
        ]
        shimmerBand.locations = [-0.55, -0.36, -0.22, -0.08, 0.08]
        overlayContainer.layer.addSublayer(shimmerBand)

        activeMaskSweepCount += 1
        overlayContainer.onDeactivate = {
            activeMaskSweepCount = max(0, activeMaskSweepCount - 1)
        }

        // 3) Present underlying translated text with a soft subtle bloom behind the sweep.
        label.alpha = 0.72
        superview.insertSubview(overlayContainer, aboveSubview: label)

        let duration: CFTimeInterval = 0.56
        let timing = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.35, 1.0)

        UIView.animate(withDuration: duration * 0.75, delay: 0.04, options: [.curveEaseOut, .allowUserInteraction]) {
            label.alpha = 1.0
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak overlayContainer] in
            overlayContainer?.deactivateIfNeeded()
            overlayContainer?.removeFromSuperview()
        }

        let maskAnim = CABasicAnimation(keyPath: "locations")
        maskAnim.fromValue = [-0.55, -0.35, -0.10, 0.05]
        maskAnim.toValue = [0.65, 1.0, 1.28, 1.48]
        maskAnim.duration = duration
        maskAnim.timingFunction = timing
        maskAnim.fillMode = .forwards
        maskAnim.isRemovedOnCompletion = false
        eraseMask.add(maskAnim, forKey: "magicSweepErase")

        let bandAnim = CABasicAnimation(keyPath: "locations")
        bandAnim.fromValue = [-0.55, -0.36, -0.22, -0.08, 0.08]
        bandAnim.toValue = [0.92, 1.10, 1.24, 1.38, 1.56]
        bandAnim.duration = duration
        bandAnim.timingFunction = timing
        bandAnim.fillMode = .forwards
        bandAnim.isRemovedOnCompletion = false
        shimmerBand.add(bandAnim, forKey: "magicSweepBand")

        let fadeAnim = CABasicAnimation(keyPath: "opacity")
        fadeAnim.fromValue = 1.0
        fadeAnim.toValue = 0.0
        fadeAnim.beginTime = CACurrentMediaTime() + duration * 0.62
        fadeAnim.duration = duration * 0.38
        fadeAnim.fillMode = .forwards
        fadeAnim.isRemovedOnCompletion = false
        shimmerBand.add(fadeAnim, forKey: "magicSweepFade")

        CATransaction.commit()
    }

    /// Detail-page exclusive title shift:
    /// Original title glides downward, shrinks, and fades into muted secondary gray,
    /// while the newly translated title settles cleanly in the primary headline slot above.
    static func applyDetailTitleShift(
        primaryLabel: UILabel,
        originalSubtitleLabel: UILabel,
        translatedText: String,
        originalText: String,
        showingOriginal: Bool,
        animated: Bool,
        layoutContainer: UIView? = nil
    ) {
        cancelAnimations(on: primaryLabel)

        let relayout = {
            primaryLabel.invalidateIntrinsicContentSize()
            originalSubtitleLabel.invalidateIntrinsicContentSize()
            (layoutContainer ?? primaryLabel.superview?.superview ?? primaryLabel.superview)?.setNeedsLayout()
            (layoutContainer ?? primaryLabel.superview?.superview ?? primaryLabel.superview)?.layoutIfNeeded()
        }

        if showingOriginal || translatedText.isEmpty || translatedText == originalText {
            let applyOriginal = {
                primaryLabel.text = originalText
                primaryLabel.alpha = 1
                primaryLabel.transform = .identity
                originalSubtitleLabel.text = nil
                originalSubtitleLabel.isHidden = true
                originalSubtitleLabel.alpha = 1
                originalSubtitleLabel.transform = .identity
                relayout()
            }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(springDuration: 0.32, bounce: 0.06, animations: applyOriginal)
            } else {
                applyOriginal()
            }
            return
        }

        guard animated, !UIAccessibility.isReduceMotionEnabled, primaryLabel.window != nil else {
            primaryLabel.text = translatedText
            primaryLabel.alpha = 1
            primaryLabel.transform = .identity
            originalSubtitleLabel.text = originalText
            originalSubtitleLabel.isHidden = false
            originalSubtitleLabel.alpha = 1
            originalSubtitleLabel.transform = .identity
            relayout()
            return
        }

        // First expand container layout to the final 2-line + subtitle height without jump,
        // then animate the smooth vertical shift + dissolve cleanly inside the allocated space.
        primaryLabel.text = translatedText
        originalSubtitleLabel.text = originalText
        originalSubtitleLabel.isHidden = false
        UIView.performWithoutAnimation {
            relayout()
        }

        primaryLabel.alpha = 0
        primaryLabel.transform = CGAffineTransform(translationX: 0, y: -6)
        originalSubtitleLabel.alpha = 0.85
        originalSubtitleLabel.transform = CGAffineTransform(translationX: 0, y: -12).scaledBy(x: 1.08, y: 1.08)

        UIView.animate(springDuration: 0.44, bounce: 0.08) {
            primaryLabel.alpha = 1
            primaryLabel.transform = .identity
            originalSubtitleLabel.alpha = 1
            originalSubtitleLabel.transform = .identity
        }
    }

    /// Subtle, compact `文/A` toggle button for spacious reading sections (detail, comments, bio, spotlight).
    static func makeToggleButton(accessibilityLabel: String = "切换原文/译文") -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = "ai-translation-toggle"
        updateToggleButton(button, showingOriginal: false)
        return button
    }

    static func updateToggleButton(_ button: UIButton, showingOriginal: Bool) {
        var config = UIButton.Configuration.plain()
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        config.image = PixAPTranslateIcon.uiImage(size: 13.5, lineWidth: 1.3)
        config.baseForegroundColor = showingOriginal ? .tintColor : .tertiaryLabel
        button.configuration = config
        button.imageView?.contentMode = .scaleAspectFit
        button.accessibilityValue = showingOriginal ? "原文" : "译文"
    }

    private static func overlayKey(for view: UIView) -> String {
        "sweep-\(Unmanaged.passUnretained(view).toOpaque())"
    }
}

// MARK: - iOS UIKit Bridge for PixAPCore.TranslationService

extension TranslationService {
    /// Bridges `UIImage` (normalizing EXIF orientation when needed) to the cross-platform
    /// `CGImage` VLM pipeline inside `PixAPCore`.
    func translateImage(
        _ image: UIImage,
        context: TranslationContext,
        anchors: [ImageTextAnchor] = []
    ) async throws -> (blocks: [ImageTranslationBlock], usage: TranslationUsageMetrics) {
        let normalizedCG: CGImage? = {
            if image.imageOrientation == .up, let cg = image.cgImage {
                return cg
            }
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1.0
            fmt.opaque = true
            let pixelSize = CGSize(
                width: max(1, (image.size.width * image.scale).rounded()),
                height: max(1, (image.size.height * image.scale).rounded())
            )
            let rendered = UIGraphicsImageRenderer(size: pixelSize, format: fmt).image { _ in
                image.draw(in: CGRect(origin: .zero, size: pixelSize))
            }
            return rendered.cgImage
        }()
        guard let cgImage = normalizedCG else {
            throw TranslationClientError.invalidConfiguration("无法解析图片像素数据")
        }
        return try await translateImage(cgImage, context: context, anchors: anchors)
    }
}
