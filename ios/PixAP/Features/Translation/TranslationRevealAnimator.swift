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

    /// Cancels any active shimmer sweep overlay attached to `view` (call in `prepareForReuse`).
    static func cancelAnimations(on view: UIView) {
        view.layer.removeAllAnimations()
        guard let superview = view.superview else { return }
        for sub in superview.subviews where sub.tag == sweepOverlayTag && sub.accessibilityIdentifier == overlayKey(for: view) {
            sub.layer.removeAllAnimations()
            sub.removeFromSuperview()
        }
    }

    /// Replaces `label`'s text with an AI magic left-to-right gradient sweep when `animated == true`.
    /// When `animated == false` (e.g. local cache hit), sets text silently with zero overhead.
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

        if UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: label, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                label.text = newText
            }
            return
        }

        // 1) Snapshot current original label before swapping text.
        guard let oldSnapshot = label.snapshotView(afterScreenUpdates: false) else {
            UIView.transition(with: label, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                label.text = newText
            }
            return
        }

        let overlayContainer = UIView(frame: label.frame)
        overlayContainer.tag = sweepOverlayTag
        overlayContainer.accessibilityIdentifier = overlayKey(for: label)
        overlayContainer.isUserInteractionEnabled = false
        overlayContainer.backgroundColor = .clear
        overlayContainer.clipsToBounds = true

        oldSnapshot.frame = overlayContainer.bounds
        oldSnapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlayContainer.addSubview(oldSnapshot)

        // Soft wide-feather mask sweeping smoothly from left (0) to right (1).
        let eraseMask = CAGradientLayer()
        eraseMask.frame = overlayContainer.bounds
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

        // Subtle pearlescent sheen drifting gently along the reveal front (never harsh).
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

        // 2) Update underlying label to translated text with a soft subtle bloom behind the sweep.
        label.text = newText
        label.alpha = 0.72
        superview.insertSubview(overlayContainer, aboveSubview: label)

        let duration: CFTimeInterval = 0.56
        let timing = CAMediaTimingFunction(controlPoints: 0.25, 0.9, 0.35, 1.0)

        UIView.animate(withDuration: duration * 0.75, delay: 0.04, options: [.curveEaseOut, .allowUserInteraction]) {
            label.alpha = 1.0
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak overlayContainer] in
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
        config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        let symConfig = UIImage.SymbolConfiguration(pointSize: 12.5, weight: .medium)
        let symbolName = "translate"
        let fallbackName = "character.book.closed"
        config.image = UIImage(systemName: symbolName, withConfiguration: symConfig)
            ?? UIImage(systemName: fallbackName, withConfiguration: symConfig)
        config.baseForegroundColor = showingOriginal ? .tintColor : .tertiaryLabel
        button.configuration = config
        button.accessibilityValue = showingOriginal ? "原文" : "译文"
    }

    private static func overlayKey(for view: UIView) -> String {
        "sweep-\(Unmanaged.passUnretained(view).toOpaque())"
    }
}
