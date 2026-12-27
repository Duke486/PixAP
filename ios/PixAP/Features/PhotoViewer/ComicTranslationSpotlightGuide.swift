import PixAPCore
import UIKit

/// Full-screen dimmed spotlight overlay highlighting the single largest rendered comic translation
/// bubble on screen the first time a page translates successfully with meaningful coverage,
/// paired with a native UIKit popover (`UIPopoverPresentationController`) whose arrow protrudes
/// organically from the Liquid Glass bubble toward the highlighted region.
///
/// 用户决策：大图查看器首次翻译成功某页（当且仅当有译文且有面积不是特别小的译文成功覆盖原图）时，
/// 全屏暗化仅聚焦高亮屏幕上面积最大的译文区域并配动效，使用原生气泡弹窗提示「点按译文即可查看原文」；
/// 引导预锁定与展示期间阻止缩放、翻页与关闭手势防跳过；点按高亮译文（直接查看原文）或「我知道了」后永久不再显示。
/// 用户决策：聚光框仅保留外围细描边与轻柔外扩波纹，严禁设置白色填充阴影（避免聚焦区域发白）；提示卡采用原生 UIPopoverPresentationController 气泡原生凸起箭头。
final class ComicTranslationCoachMarkView: UIView {
    var onTapSpotlight: (() -> Void)?
    weak var presentedPopover: ComicTranslationGuidePopoverViewController?

    private let dimLayer = CAShapeLayer()
    private let haloRingLayer = CAShapeLayer()
    private let pulseRingLayer = CAShapeLayer()
    let spotlightButton = UIButton(type: .custom)

    private var spotlightCandidate: ComicSpotlightCandidate?
    private(set) var spotlightAnchorRect: CGRect = .zero
    private var lastPulseKeySize: CGSize = .zero
    private var lastPulseCornerRadius: CGFloat = 0
    private var isPresented = false
    private var isDismissing = false

    init(spotlightLabel: String) {
        super.init(frame: .zero)
        overrideUserInterfaceStyle = .dark
        buildView(spotlightLabel: spotlightLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func buildView(spotlightLabel: String) {
        backgroundColor = .clear
        isUserInteractionEnabled = true
        accessibilityIdentifier = "comic-translation-peek-coach-mark"

        dimLayer.fillRule = .evenOdd
        dimLayer.fillColor = UIColor.black.withAlphaComponent(0.64).cgColor
        layer.addSublayer(dimLayer)

        // Crisp outer-only highlight stroke — deliberately NO `shadowPath` or white drop shadow,
        // because CALayer `shadowPath` fills the interior of the cutout and washes out the artwork.
        haloRingLayer.fillColor = UIColor.clear.cgColor
        haloRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.80).cgColor
        haloRingLayer.lineWidth = 1.75
        layer.addSublayer(haloRingLayer)

        pulseRingLayer.fillColor = UIColor.clear.cgColor
        pulseRingLayer.strokeColor = UIColor.white.withAlphaComponent(0.55).cgColor
        pulseRingLayer.lineWidth = 1.75
        pulseRingLayer.opacity = 0
        layer.addSublayer(pulseRingLayer)

        spotlightButton.backgroundColor = .clear
        spotlightButton.accessibilityLabel = spotlightLabel
        spotlightButton.accessibilityIdentifier = "comic-translation-peek-coach-spotlight"
        spotlightButton.addTarget(self, action: #selector(handleSpotlightTap), for: .touchUpInside)
        addSubview(spotlightButton)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && isPresented && !isDismissing {
            restartPulseAnimationIfNeeded()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCutoutGeometry()
    }

    func updateSpotlight(candidate: ComicSpotlightCandidate) {
        spotlightCandidate = candidate
        updateCutoutGeometry()
    }

    func presentAnimated() {
        isPresented = true
        isDismissing = false
        updateCutoutGeometry()
        if UIAccessibility.isReduceMotionEnabled {
            alpha = 1
            pulseRingLayer.isHidden = true
            return
        }

        alpha = 0

        // Focus lock-on ring animation: smoothly tightens around the largest translated bubble.
        if let candidate = spotlightCandidate {
            let rot = CATransform3DMakeRotation(candidate.rotationRadians, 0, 0, 1)
            let lockOn = CABasicAnimation(keyPath: "transform")
            lockOn.fromValue = NSValue(caTransform3D: CATransform3DScale(rot, 1.14, 1.14, 1.0))
            lockOn.toValue = NSValue(caTransform3D: rot)
            lockOn.duration = 0.36
            lockOn.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.90, 0.25, 1.0)
            haloRingLayer.add(lockOn, forKey: "spotlightFocusLockOn")
        }

        UIView.animate(
            withDuration: 0.26,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction]
        ) {
            self.alpha = 1
        }

        startPulseAnimationIfAllowed(forceRestart: true)
    }

    func restartPulseAnimationIfNeeded() {
        guard isPresented, !isDismissing else { return }
        startPulseAnimationIfAllowed(forceRestart: false)
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        isDismissing = true
        isUserInteractionEnabled = false
        haloRingLayer.removeAllAnimations()
        pulseRingLayer.removeAllAnimations()
        if UIAccessibility.isReduceMotionEnabled {
            removeFromSuperview()
            completion()
            return
        }
        UIView.animate(
            withDuration: 0.22,
            delay: 0,
            options: [.curveEaseOut, .beginFromCurrentState]
        ) {
            self.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    private func updateCutoutGeometry() {
        guard bounds.width > 1, bounds.height > 1, let candidate = spotlightCandidate else { return }
        let holePad: CGFloat = 4.0
        let holeW = max(28, candidate.size.width + holePad * 2)
        let holeH = max(28, candidate.size.height + holePad * 2)
        let holeCorner = min(max(10, candidate.cornerRadius + 3), min(holeW, holeH) * 0.34)
        let rotAngle = candidate.rotationRadians
        let center = candidate.center

        let localHole = CGRect(x: -holeW * 0.5, y: -holeH * 0.5, width: holeW, height: holeH)
        var holeTransform = CGAffineTransform(translationX: center.x, y: center.y)
        if abs(rotAngle) > 0.001 {
            holeTransform = holeTransform.rotated(by: rotAngle)
        }

        let outerPath = UIBezierPath(rect: bounds)
        let holePath = UIBezierPath(roundedRect: localHole, cornerRadius: holeCorner)
        holePath.apply(holeTransform)
        outerPath.append(holePath)
        outerPath.usesEvenOddFillRule = true

        let haloW = holeW + 4
        let haloH = holeH + 4
        let haloCorner = min(holeCorner + 2, min(haloW, haloH) * 0.36)
        let localHaloRect = CGRect(x: -haloW * 0.5, y: -haloH * 0.5, width: haloW, height: haloH)
        let haloPath = UIBezierPath(roundedRect: localHaloRect, cornerRadius: haloCorner).cgPath
        let rot3D = CATransform3DMakeRotation(rotAngle, 0, 0, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        dimLayer.frame = bounds
        dimLayer.path = outerPath.cgPath

        haloRingLayer.transform = CATransform3DIdentity
        haloRingLayer.bounds = localHaloRect
        haloRingLayer.position = center
        haloRingLayer.path = haloPath
        haloRingLayer.transform = rot3D

        pulseRingLayer.transform = CATransform3DIdentity
        pulseRingLayer.bounds = localHaloRect
        pulseRingLayer.position = center
        pulseRingLayer.path = haloPath
        pulseRingLayer.transform = rot3D

        CATransaction.commit()

        spotlightButton.transform = .identity
        spotlightButton.bounds = CGRect(
            x: 0,
            y: 0,
            width: max(44, holeW + 8),
            height: max(44, holeH + 8)
        )
        spotlightButton.center = center
        spotlightButton.transform = CGAffineTransform(rotationAngle: rotAngle)

        // Anchor rect for the native UIPopoverPresentationController arrow (just outside the halo ring).
        let rawAnchor = holePath.bounds.insetBy(dx: -4, dy: -4)
        let clampedAnchor = rawAnchor.intersection(bounds.insetBy(dx: 2, dy: 2))
        spotlightAnchorRect = clampedAnchor.isNull || clampedAnchor.isEmpty ? rawAnchor : clampedAnchor

        if let popover = presentedPopover?.popoverPresentationController {
            popover.sourceView = self
            popover.sourceRect = spotlightAnchorRect
        }

        let sizeChanged = abs(lastPulseKeySize.width - haloW) > 0.5
            || abs(lastPulseKeySize.height - haloH) > 0.5
            || abs(lastPulseCornerRadius - haloCorner) > 0.5
        lastPulseKeySize = CGSize(width: haloW, height: haloH)
        lastPulseCornerRadius = haloCorner
        if isPresented && !isDismissing && sizeChanged {
            startPulseAnimationIfAllowed(forceRestart: true)
        }
    }

    private func startPulseAnimationIfAllowed(forceRestart: Bool) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            pulseRingLayer.removeAllAnimations()
            pulseRingLayer.isHidden = true
            return
        }
        guard lastPulseKeySize.width > 1, lastPulseKeySize.height > 1 else { return }
        if !forceRestart, pulseRingLayer.animation(forKey: "spotlightPulse") != nil {
            return
        }
        pulseRingLayer.removeAllAnimations()
        pulseRingLayer.isHidden = false

        let w = lastPulseKeySize.width
        let h = lastPulseKeySize.height
        let baseRect = CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h)
        let expandedRect = baseRect.insetBy(dx: -12, dy: -12)
        let baseCorner = lastPulseCornerRadius
        let expandedCorner = min(baseCorner + 6, min(expandedRect.width, expandedRect.height) * 0.40)

        let fromPath = UIBezierPath(roundedRect: baseRect, cornerRadius: baseCorner).cgPath
        let toPath = UIBezierPath(roundedRect: expandedRect, cornerRadius: expandedCorner).cgPath

        let pathAnim = CABasicAnimation(keyPath: "path")
        pathAnim.fromValue = fromPath
        pathAnim.toValue = toPath

        let opacityAnim = CABasicAnimation(keyPath: "opacity")
        opacityAnim.fromValue = 0.62
        opacityAnim.toValue = 0.0

        let widthAnim = CABasicAnimation(keyPath: "lineWidth")
        widthAnim.fromValue = 1.75
        widthAnim.toValue = 0.8

        let group = CAAnimationGroup()
        group.animations = [pathAnim, opacityAnim, widthAnim]
        group.duration = 1.65
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulseRingLayer.add(group, forKey: "spotlightPulse")
    }

    @objc private func handleSpotlightTap() {
        PixAPHaptics.selection()
        onTapSpotlight?()
    }
}

/// Native UIKit popover bubble with a seamlessly protruding system arrow (`UIPopoverPresentationController`),
/// kept in popover form on both iPhone and iPad (`adaptivePresentationStyle -> .none`) and non-dismissible
/// by tapping empty dimmed space (`presentationControllerShouldDismiss -> false`) while passing taps
/// on the spotlighted bubble straight through via `passthroughViews`.
final class ComicTranslationGuidePopoverViewController: UIViewController, UIPopoverPresentationControllerDelegate {
    var onAcknowledge: (() -> Void)?

    private let guideTitle: String
    private let guideMessage: String
    private let acknowledgeTitle: String

    private let contentStack = UIStackView()
    private let titleRow = UIStackView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let acknowledgeButton = UIButton(type: .system)

    init(title: String, message: String, acknowledgeTitle: String) {
        self.guideTitle = title
        self.guideMessage = message
        self.acknowledgeTitle = acknowledgeTitle
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .dark
        modalPresentationStyle = .popover
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "comic-translation-peek-popover"

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 10
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentStack)

        iconView.image = UIImage(
            systemName: "hand.tap.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        )
        iconView.tintColor = view.tintColor
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        titleLabel.text = guideTitle
        titleLabel.font = UIFontMetrics(forTextStyle: .headline).scaledFont(for: .systemFont(ofSize: 16, weight: .semibold))
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2

        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 8
        titleRow.addArrangedSubview(iconView)
        titleRow.addArrangedSubview(titleLabel)

        messageLabel.text = guideMessage
        messageLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: .systemFont(ofSize: 14, weight: .regular))
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = .secondaryLabel
        messageLabel.numberOfLines = 0

        var ackCfg = UIButton.Configuration.filled()
        ackCfg.cornerStyle = .capsule
        ackCfg.title = acknowledgeTitle
        ackCfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 18, bottom: 8, trailing: 18)
        ackCfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        acknowledgeButton.configuration = ackCfg
        acknowledgeButton.accessibilityIdentifier = "comic-translation-peek-coach-ack"
        acknowledgeButton.addTarget(self, action: #selector(handleAcknowledgeTap), for: .touchUpInside)

        let footerRow = UIStackView()
        footerRow.axis = .horizontal
        footerRow.alignment = .center
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        footerRow.addArrangedSubview(spacer)
        footerRow.addArrangedSubview(acknowledgeButton)

        contentStack.addArrangedSubview(titleRow)
        contentStack.addArrangedSubview(messageLabel)
        contentStack.addArrangedSubview(footerRow)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            contentStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        iconView.tintColor = view.tintColor
    }

    func updatePreferredContentSize(maxWidth: CGFloat) {
        loadViewIfNeeded()
        let targetW = max(210, min(292, floor(maxWidth)))
        let innerW = max(140, targetW - 32)
        titleLabel.preferredMaxLayoutWidth = innerW - 28
        messageLabel.preferredMaxLayoutWidth = innerW
        view.layoutIfNeeded()
        let measured = contentStack.systemLayoutSizeFitting(
            CGSize(width: innerW, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        preferredContentSize = CGSize(width: targetW, height: ceil(measured.height) + 30)
    }

    func adaptivePresentationStyle(
        for controller: UIPresentationController,
        traitCollection: UITraitCollection
    ) -> UIModalPresentationStyle {
        .none
    }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        false
    }

    @objc private func handleAcknowledgeTap() {
        PixAPHaptics.selection()
        onAcknowledge?()
    }
}

// MARK: - ArtworkZoomViewController Comic Translation Peek Spotlight Guide

extension ArtworkZoomViewController {
    var isEligibleForComicTranslationPeekGuide: Bool {
        !isUgoira && !PixAPRuntime.shared.settings.didShowComicTranslationPeekGuide
    }

    private var isUserActivelyInteractingWithCanvas: Bool {
        let pageActive = currentPageController?.isUserActivelyInteracting ?? false
        let pagerScroll = pageScrollView
        let pagerActive = (pagerScroll?.isTracking == true)
            || (pagerScroll?.isDragging == true)
            || (pagerScroll?.isDecelerating == true)
        return pageActive || pagerActive
    }

    func setComicTranslationGuideInteractionLocked(_ locked: Bool) {
        topBar.isUserInteractionEnabled = !locked
        bottomBar.isUserInteractionEnabled = !locked
        ugoiraBar.isUserInteractionEnabled = !locked
        if locked {
            currentPageController?.setInteractionLockedForGuide(true)
            if let pagerScroll = pageScrollView {
                pagerScroll.isScrollEnabled = false
                if pagerScroll.isDecelerating {
                    pagerScroll.setContentOffset(pagerScroll.contentOffset, animated: false)
                }
            }
        } else {
            for child in pageVC.viewControllers ?? [] {
                (child as? ZoomableImagePageController)?.setInteractionLockedForGuide(false)
            }
            syncPageScrollEnabledForCurrentZoom()
        }
    }

    private func releaseComicTranslationGuidePreLockIfNeeded() {
        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuidePresentWorkItem = nil
        comicTranslationGuideSafetyUnlockWorkItem?.cancel()
        comicTranslationGuideSafetyUnlockWorkItem = nil
        if comicTranslationGuideView == nil && isComicTranslationGuidePreLocked {
            isComicTranslationGuidePreLocked = false
            setComicTranslationGuideInteractionLocked(false)
        }
    }

    /// Evaluates whether the currently displayed translated page qualifies for the one-time
    /// spotlight guide ("when and only when translated bubbles with non-trivial area cover the artwork")
    /// and schedules or presents the guide with anti-skip & anti-zoom locking.
    func scheduleComicTranslationGuideIfNeeded(afterFadeIn: Bool) {
        guard isEligibleForComicTranslationPeekGuide,
              isOCROverlayActive,
              isViewCurrentlyVisible,
              view.window != nil,
              comicTranslationGuideView == nil else {
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        // Never mount the spotlight coach mark behind an active share sheet / context alert / reverse-search modal.
        if presentedViewController != nil {
            pendingComicTranslationGuideAfterModal = true
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        // Wait cleanly if the user's fingers are currently pinching, panning, or swiping a page.
        if isUserActivelyInteractingWithCanvas {
            pendingComicTranslationGuideAfterGesture = true
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        pendingComicTranslationGuideAfterModal = false
        pendingComicTranslationGuideAfterGesture = false

        view.layoutIfNeeded()
        currentPageController?.view.layoutIfNeeded()

        // If a prefetched translated overlay mounted slightly before the page's display bitmap finished
        // decoding, defer once until the image arrives (`onOCROverlayLayoutDidUpdate`).
        if currentPageController?.currentDisplayedImage == nil {
            pendingComicTranslationGuideAfterImageLoad = true
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }
        pendingComicTranslationGuideAfterImageLoad = false

        guard resolveLargestSpotlightTargetForCurrentPage() != nil else {
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuidePresentWorkItem = nil

        if afterFadeIn && !UIAccessibility.isReduceMotionEnabled {
            // Engage pre-lock immediately while the translated overlay fades in (0.24s) so a fast
            // pinch/swipe/pull-down cannot skip the guide before the spotlight appears.
            isComicTranslationGuidePreLocked = true
            setComicTranslationGuideInteractionLocked(true)

            comicTranslationGuideSafetyUnlockWorkItem?.cancel()
            let safety = DispatchWorkItem { [weak self] in
                guard let self, self.comicTranslationGuideView == nil else { return }
                self.releaseComicTranslationGuidePreLockIfNeeded()
            }
            comicTranslationGuideSafetyUnlockWorkItem = safety
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: safety)

            let presentItem = DispatchWorkItem { [weak self] in
                self?.presentComicTranslationGuideNow()
            }
            comicTranslationGuidePresentWorkItem = presentItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: presentItem)
        } else {
            presentComicTranslationGuideNow()
        }
    }

    private func presentComicTranslationGuideNow() {
        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuidePresentWorkItem = nil
        comicTranslationGuideSafetyUnlockWorkItem?.cancel()
        comicTranslationGuideSafetyUnlockWorkItem = nil

        guard isEligibleForComicTranslationPeekGuide,
              isOCROverlayActive,
              isViewCurrentlyVisible,
              view.window != nil,
              comicTranslationGuideView == nil else {
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }
        if presentedViewController != nil {
            pendingComicTranslationGuideAfterModal = true
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }
        if isUserActivelyInteractingWithCanvas {
            pendingComicTranslationGuideAfterGesture = true
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        view.layoutIfNeeded()
        currentPageController?.view.layoutIfNeeded()

        guard let target = resolveLargestSpotlightTargetForCurrentPage() else {
            releaseComicTranslationGuidePreLockIfNeeded()
            return
        }

        dismissMangaTip(animated: true)
        NativeHUD.dismiss()

        let guide = ComicTranslationCoachMarkView(
            spotlightLabel: l10n("comic_translation_peek_guide_spotlight_label", fallback: "点按高亮译文查看原文")
        )
        guide.frame = view.bounds
        guide.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        guide.updateSpotlight(candidate: target.selection.candidate)
        guide.onTapSpotlight = { [weak self] in
            self?.dismissComicTranslationGuide(markSeen: true, triggerPeekOriginal: true)
        }

        let popoverVC = ComicTranslationGuidePopoverViewController(
            title: l10n("comic_translation_peek_guide_title", fallback: "点按译文即可查看原文"),
            message: l10n(
                "comic_translation_peek_guide_message",
                fallback: "轻点任意译文区域可切换查看原图文字，再次点按即可恢复译文。"
            ),
            acknowledgeTitle: l10n("got_it", fallback: "我知道了")
        )
        popoverVC.updatePreferredContentSize(maxWidth: max(210, view.bounds.width - 32))
        popoverVC.onAcknowledge = { [weak self] in
            self?.dismissComicTranslationGuide(markSeen: true, triggerPeekOriginal: false)
        }

        view.addSubview(guide)
        view.bringSubviewToFront(guide)
        guide.layoutIfNeeded()
        comicTranslationGuideView = guide
        comicTranslationGuideBubble = target.bubble
        guide.presentedPopover = popoverVC
        isComicTranslationGuidePreLocked = false
        setComicTranslationGuideInteractionLocked(true)

        if let popover = popoverVC.popoverPresentationController {
            popover.delegate = popoverVC
            popover.sourceView = guide
            popover.sourceRect = guide.spotlightAnchorRect
            popover.permittedArrowDirections = .any
            popover.popoverLayoutMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
            popover.passthroughViews = [guide.spotlightButton]

            // Only permit overlapping the spotlight rect on extreme giant bubbles where no flanking edge fits.
            let safeRect = view.bounds.inset(by: view.safeAreaInsets).insetBy(dx: 16, dy: 16)
            let placement = ComicSpotlightGeometryEvaluator.computeCardPlacement(
                spotlightBoundingRect: guide.spotlightAnchorRect,
                spotlightCenter: target.selection.candidate.center,
                safeRect: safeRect,
                measureCardSize: { _ in popoverVC.preferredContentSize }
            )
            popover.canOverlapSourceViewRect = (placement.pointerDirection == .none)
        }

        // Temporarily fade chrome bars out so top/bottom glass controls never overlap a top/bottom spotlighted bubble.
        if UIAccessibility.isReduceMotionEnabled {
            topBar.alpha = 0
            bottomBar.alpha = 0
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.topBar.alpha = 0
                self.bottomBar.alpha = 0
            }
        }

        guide.presentAnimated()
        present(popoverVC, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func resolveLargestSpotlightTargetForCurrentPage() -> (bubble: ComicTypesetBubbleView, selection: ComicSpotlightSelection)? {
        guard let pageController = currentPageController,
              pageController.isViewLoaded,
              pageController.currentDisplayedImage != nil else {
            return nil
        }
        let entries = pageController.spotlightCandidates(in: view)
        guard !entries.isEmpty else { return nil }
        let candidates = entries.map(\.candidate)
        guard let selection = ComicSpotlightGeometryEvaluator.selectLargestEligible(
            from: candidates,
            in: view.bounds
        ) else {
            return nil
        }
        guard entries.indices.contains(selection.candidate.index) else { return nil }
        return (entries[selection.candidate.index].bubble, selection)
    }

    func syncComicTranslationGuideLayout() {
        guard let guide = comicTranslationGuideView else { return }
        guard isOCROverlayActive, let pageController = currentPageController else {
            tearDownComicTranslationGuideWithoutMarkingSeen()
            return
        }
        guide.presentedPopover?.updatePreferredContentSize(maxWidth: max(210, view.bounds.width - 32))
        if let bubble = comicTranslationGuideBubble,
           let liveCandidate = pageController.spotlightCandidate(for: bubble, in: view) {
            let screenClip = view.bounds.insetBy(dx: 4, dy: 4)
            let visible = liveCandidate.boundingRect.intersection(screenClip)
            let boxArea = max(1, liveCandidate.boundingRect.width * liveCandidate.boundingRect.height)
            let visibleFraction = visible.isNull ? 0 : (visible.width * visible.height) / boxArea
            if visibleFraction >= 0.35 {
                guide.updateSpotlight(candidate: liveCandidate)
                return
            }
        }
        if let fallbackTarget = resolveLargestSpotlightTargetForCurrentPage() {
            comicTranslationGuideBubble = fallbackTarget.bubble
            guide.updateSpotlight(candidate: fallbackTarget.selection.candidate)
        } else {
            tearDownComicTranslationGuideWithoutMarkingSeen()
        }
    }

    func recheckComicTranslationGuideAfterModalDismissal() {
        guard pendingComicTranslationGuideAfterModal, presentedViewController == nil else { return }
        pendingComicTranslationGuideAfterModal = false
        DispatchQueue.main.async { [weak self] in
            self?.scheduleComicTranslationGuideIfNeeded(afterFadeIn: false)
        }
    }

    func recheckComicTranslationGuideAfterGestureEnded() {
        guard pendingComicTranslationGuideAfterGesture else { return }
        guard !isUserActivelyInteractingWithCanvas else { return }
        pendingComicTranslationGuideAfterGesture = false
        scheduleComicTranslationGuideIfNeeded(afterFadeIn: false)
    }

    func recheckComicTranslationGuideAfterImageLoad() {
        guard pendingComicTranslationGuideAfterImageLoad,
              comicTranslationGuideView == nil,
              isOCROverlayActive,
              currentPageController?.currentDisplayedImage != nil else {
            return
        }
        pendingComicTranslationGuideAfterImageLoad = false
        scheduleComicTranslationGuideIfNeeded(afterFadeIn: false)
    }

    func dismissComicTranslationGuide(markSeen: Bool, triggerPeekOriginal: Bool) {
        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuidePresentWorkItem = nil
        comicTranslationGuideSafetyUnlockWorkItem?.cancel()
        comicTranslationGuideSafetyUnlockWorkItem = nil
        pendingComicTranslationGuideAfterModal = false
        pendingComicTranslationGuideAfterGesture = false
        pendingComicTranslationGuideAfterImageLoad = false

        if markSeen {
            PixAPRuntime.shared.settings.didShowComicTranslationPeekGuide = true
        }
        let guide = comicTranslationGuideView
        let popover = guide?.presentedPopover
        let targetBubble = comicTranslationGuideBubble
        comicTranslationGuideView = nil
        comicTranslationGuideBubble = nil
        guide?.presentedPopover = nil
        isComicTranslationGuidePreLocked = false
        setComicTranslationGuideInteractionLocked(false)

        let targetChromeAlpha: CGFloat = chromeVisible ? 1 : 0
        if UIAccessibility.isReduceMotionEnabled {
            topBar.alpha = targetChromeAlpha
            bottomBar.alpha = targetChromeAlpha
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
                self.topBar.alpha = targetChromeAlpha
                self.bottomBar.alpha = targetChromeAlpha
            }
        }

        if let popover, popover.presentingViewController != nil {
            popover.dismiss(animated: !UIAccessibility.isReduceMotionEnabled)
        }
        guide?.dismissAnimated {}
        if triggerPeekOriginal {
            targetBubble?.setPeekingOriginal(true, animated: true)
        }
    }

    func tearDownComicTranslationGuideWithoutMarkingSeen() {
        comicTranslationGuidePresentWorkItem?.cancel()
        comicTranslationGuidePresentWorkItem = nil
        comicTranslationGuideSafetyUnlockWorkItem?.cancel()
        comicTranslationGuideSafetyUnlockWorkItem = nil
        pendingComicTranslationGuideAfterModal = false
        pendingComicTranslationGuideAfterGesture = false
        pendingComicTranslationGuideAfterImageLoad = false

        if let guide = comicTranslationGuideView {
            let popover = guide.presentedPopover
            guide.presentedPopover = nil
            comicTranslationGuideView = nil
            if let popover, popover.presentingViewController != nil {
                popover.dismiss(animated: false)
            }
            guide.removeFromSuperview()
        }
        comicTranslationGuideBubble = nil
        isComicTranslationGuidePreLocked = false
        setComicTranslationGuideInteractionLocked(false)

        let targetChromeAlpha: CGFloat = chromeVisible ? 1 : 0
        topBar.alpha = targetChromeAlpha
        bottomBar.alpha = targetChromeAlpha
    }

    #if targetEnvironment(simulator)
    /// Simulator/DemoMode-only helper to inject synthetic translated comic blocks through the exact
    /// production overlay + spotlight guide path without touching real accounts or network APIs.
    func injectDemoTranslatedBlocksForSpotlightPreview(
        _ blocks: [ImageTranslationBlock],
        targetLanguage: AppLanguagePolicy = .zhCN
    ) {
        guard PixAPRuntime.shared.isDemoMode,
              let pageController = currentPageController else {
            return
        }
        let sourceImage = pageController.currentDisplayedImage
        let rendered: [ComicRenderedBlock]
        if let sourceImage {
            rendered = ComicBubbleSurfaceAnalyzer.analyze(blocks: blocks, in: sourceImage)
        } else {
            let white = ComicRGBColor(r: 0.99, g: 0.99, b: 0.99)
            let dark = ComicRGBColor(r: 0.07, g: 0.07, b: 0.08)
            rendered = blocks.map {
                ComicRenderedBlock(
                    block: $0,
                    style: .solidBubble(fillTop: white, fillBottom: white, text: dark, isCaption: $0.kind == .caption, alpha: 1.0)
                )
            }
        }
        isOCROverlayActive = true
        pageTranslationCache[currentIndex] = .translated(blocks: rendered, targetLanguage: targetLanguage)
        pageController.setTranslatedBlocks(rendered, targetLanguage: targetLanguage, animated: false)
        scheduleComicTranslationGuideIfNeeded(afterFadeIn: false)
    }
    #endif
}
