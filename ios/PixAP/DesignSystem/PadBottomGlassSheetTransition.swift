import UIKit

// MARK: - iPad Bottom-Edge-Attached Liquid Glass Sheet Presentation

/// Presents a phone-style bottom-edge-attached Liquid Glass sheet on iPad:
/// emerges directly from the bottom screen edge, slightly wider than a narrow
/// form sheet (`520pt`), with top 28pt continuous corners, grabber pill,
/// tap-outside dismissal, and interactive medium/large detent dragging.
final class PadBottomGlassSheetTransition: NSObject, UIViewControllerTransitioningDelegate {
    private let preferredWidth: CGFloat

    init(preferredWidth: CGFloat = 520) {
        self.preferredWidth = preferredWidth
        super.init()
    }

    func presentationController(
        forPresented presented: UIViewController,
        presenting: UIViewController?,
        source: UIViewController
    ) -> UIPresentationController? {
        PadBottomGlassSheetPresentationController(
            presentedViewController: presented,
            presenting: presenting,
            preferredWidth: preferredWidth
        )
    }

    func animationController(
        forPresented presented: UIViewController,
        presenting: UIViewController,
        source: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        PadBottomSheetAnimator(isPresenting: true)
    }

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        PadBottomSheetAnimator(isPresenting: false)
    }
}

final class PadBottomGlassSheetPresentationController: UIPresentationController, UIGestureRecognizerDelegate {
    private enum Detent {
        case medium
        case large
    }

    private let preferredWidth: CGFloat
    private var currentDetent: Detent = .medium
    private let dimmingView = UIView()
    private let grabberView = UIView()
    private var panGesture: UIPanGestureRecognizer?
    private var dragStartHeight: CGFloat = 0

    init(
        presentedViewController: UIViewController,
        presenting: UIViewController?,
        preferredWidth: CGFloat
    ) {
        self.preferredWidth = preferredWidth
        super.init(presentedViewController: presentedViewController, presenting: presenting)
    }

    private func sheetWidth(in bounds: CGRect) -> CGFloat {
        min(max(bounds.width - 32, 320), preferredWidth)
    }

    private func height(for detent: Detent, in bounds: CGRect) -> CGFloat {
        let maxH = max(360, bounds.height - (containerView?.safeAreaInsets.top ?? 24) - 24)
        switch detent {
        case .medium:
            return min(maxH, max(540, round(bounds.height * 0.62)))
        case .large:
            return min(maxH, round(bounds.height * 0.90))
        }
    }

    override var frameOfPresentedViewInContainerView: CGRect {
        guard let container = containerView else { return .zero }
        let bounds = container.bounds
        let width = sheetWidth(in: bounds)
        let h = height(for: currentDetent, in: bounds)
        let x = floor((bounds.width - width) / 2.0)
        return CGRect(x: x, y: bounds.height - h, width: width, height: h)
    }

    override func presentationTransitionWillBegin() {
        guard let container = containerView, let presentedView = presentedView else { return }

        dimmingView.backgroundColor = UIColor.black.withAlphaComponent(0.24)
        dimmingView.alpha = 0
        dimmingView.frame = container.bounds
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        dimmingView.addGestureRecognizer(tap)
        container.insertSubview(dimmingView, at: 0)

        presentedView.clipsToBounds = true
        presentedView.layer.cornerRadius = 28
        presentedView.layer.cornerCurve = .continuous
        presentedView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        presentedView.layer.borderWidth = 0.5
        presentedView.layer.borderColor = UIColor.separator.withAlphaComponent(0.28).cgColor

        presentedViewController.additionalSafeAreaInsets.top = 14

        grabberView.backgroundColor = UIColor.label.withAlphaComponent(0.24)
        grabberView.layer.cornerRadius = 2.5
        grabberView.isUserInteractionEnabled = false
        grabberView.translatesAutoresizingMaskIntoConstraints = false
        presentedView.addSubview(grabberView)
        NSLayoutConstraint.activate([
            grabberView.topAnchor.constraint(equalTo: presentedView.topAnchor, constant: 8),
            grabberView.centerXAnchor.constraint(equalTo: presentedView.centerXAnchor),
            grabberView.widthAnchor.constraint(equalToConstant: 38),
            grabberView.heightAnchor.constraint(equalToConstant: 5),
        ])

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSheetPan(_:)))
        pan.delegate = self
        presentedView.addGestureRecognizer(pan)
        panGesture = pan

        if let coordinator = presentedViewController.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                self.dimmingView.alpha = 1
            })
        } else {
            dimmingView.alpha = 1
        }
    }

    override func presentationTransitionDidEnd(_ completed: Bool) {
        if !completed {
            dimmingView.removeFromSuperview()
        }
    }

    override func dismissalTransitionWillBegin() {
        if let coordinator = presentedViewController.transitionCoordinator {
            coordinator.animate(alongsideTransition: { _ in
                self.dimmingView.alpha = 0
            })
        } else {
            dimmingView.alpha = 0
        }
    }

    override func containerViewWillLayoutSubviews() {
        super.containerViewWillLayoutSubviews()
        guard let container = containerView, let presentedView = presentedView else { return }
        dimmingView.frame = container.bounds
        if panGesture?.state != .began && panGesture?.state != .changed {
            presentedView.frame = frameOfPresentedViewInContainerView
        }
    }

    private var isDismissBlockedByModalState: Bool {
        if presentedViewController.isModalInPresentation {
            return true
        }
        if let nav = presentedViewController as? UINavigationController,
           nav.topViewController?.isModalInPresentation == true {
            return true
        }
        return false
    }

    @objc private func handleBackdropTap() {
        if isDismissBlockedByModalState {
            PixAPHaptics.selection()
            return
        }
        presentedViewController.dismiss(animated: true)
    }

    func expandToLargeDetentIfNeeded(animated: Bool = true) {
        guard currentDetent != .large else { return }
        currentDetent = .large
        guard let presentedView else { return }
        let targetFrame = frameOfPresentedViewInContainerView
        guard targetFrame.height > 1 else { return }
        let apply = {
            presentedView.transform = .identity
            presentedView.frame = targetFrame
            presentedView.layoutIfNeeded()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.34, bounce: 0.06, animations: apply)
        } else {
            apply()
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let presentedView = presentedView else { return true }
        let location = pan.location(in: presentedView)
        if let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController,
           commentsVC.isPointInsideStampTray(location, in: presentedView) {
            return false
        }
        let vel = pan.velocity(in: presentedView)
        let tr = pan.translation(in: presentedView)
        let dy = abs(vel.y) > 1 ? vel.y : tr.y
        let dx = abs(vel.x) > 1 ? vel.x : tr.x
        guard abs(dy) > abs(dx) else { return false }

        // Always allow dragging from the top grabber/navigation bar area.
        if location.y <= 76 {
            return true
        }
        // Elsewhere, when the comment table is at the top (or hasn't scrolled down),
        // pulling downward immediately shrinks/dismisses the sheet instead of bouncing the list.
        if dy > 0,
           let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController {
            return commentsVC.isTableAtTop
        }
        return false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === panGesture else { return false }
        if let nav = presentedViewController as? UINavigationController,
           let commentsVC = nav.topViewController as? ArtworkCommentsSheetController,
           commentsVC.isGestureInsideStampTray(otherGestureRecognizer) {
            return false
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
            && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
    }

    @objc private func handleSheetPan(_ pan: UIPanGestureRecognizer) {
        guard let container = containerView, let presentedView = presentedView else { return }
        let bounds = container.bounds
        let mediumH = height(for: .medium, in: bounds)
        let largeH = height(for: .large, in: bounds)
        let translationY = pan.translation(in: container).y
        let velocityY = pan.velocity(in: container).y

        switch pan.state {
        case .began:
            dragStartHeight = presentedView.frame.height
        case .changed:
            let proposedH = dragStartHeight - translationY
            if proposedH >= mediumH {
                // Smoothly stretch between medium and large detents with rubber-band above large.
                let clampedH: CGFloat
                if proposedH <= largeH {
                    clampedH = proposedH
                } else {
                    clampedH = largeH + (proposedH - largeH) * 0.22
                }
                if presentedView.transform != .identity {
                    presentedView.transform = .identity
                }
                presentedView.frame = CGRect(
                    x: presentedView.frame.minX,
                    y: bounds.height - clampedH,
                    width: presentedView.frame.width,
                    height: clampedH
                )
            } else {
                // Keep medium height and slide downward toward bottom edge to dismiss.
                // Reset frame only once before applying non-identity transform to avoid UIKit geometry jitter.
                let drop = mediumH - proposedH
                if abs(presentedView.bounds.height - mediumH) > 0.5 {
                    presentedView.transform = .identity
                    presentedView.frame = CGRect(
                        x: presentedView.frame.minX,
                        y: bounds.height - mediumH,
                        width: presentedView.frame.width,
                        height: mediumH
                    )
                }
                presentedView.transform = CGAffineTransform(translationX: 0, y: max(0, drop))
                let fadeProgress = min(1, max(0, drop / (mediumH * 0.65)))
                dimmingView.alpha = 1 - fadeProgress * 0.8
            }
        case .ended, .cancelled, .failed:
            let currentDrop = presentedView.transform.ty
            let currentH = presentedView.frame.height
            let shouldDismiss = pan.state == .ended
                && !isDismissBlockedByModalState
                && (currentDrop > 100 || (currentDrop > 16 && velocityY > 550) || (currentDetent == .medium && velocityY > 900))
            if shouldDismiss {
                presentedViewController.dismiss(animated: true)
                return
            }
            if pan.state == .ended {
                if velocityY > 420 && currentDetent == .large {
                    currentDetent = .medium
                } else if velocityY < -420 || currentH > (mediumH + largeH) * 0.5 {
                    currentDetent = .large
                } else {
                    currentDetent = .medium
                }
            }
            let targetFrame = frameOfPresentedViewInContainerView
            UIView.animate(springDuration: 0.36, bounce: 0.08) {
                presentedView.transform = .identity
                presentedView.frame = targetFrame
                self.dimmingView.alpha = 1
            }
        default:
            break
        }
    }
}

private final class PadBottomSheetAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    private let isPresenting: Bool

    init(isPresenting: Bool) {
        self.isPresenting = isPresenting
        super.init()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        isPresenting ? 0.42 : 0.30
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        let container = transitionContext.containerView
        if isPresenting {
            guard let toVC = transitionContext.viewController(forKey: .to),
                  let toView = transitionContext.view(forKey: .to) else {
                transitionContext.completeTransition(false)
                return
            }
            let finalFrame = transitionContext.finalFrame(for: toVC)
            toView.frame = finalFrame
            toView.transform = CGAffineTransform(translationX: 0, y: finalFrame.height + 24)
            container.addSubview(toView)

            UIView.animate(
                springDuration: 0.42,
                bounce: 0.08,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.allowUserInteraction],
                animations: {
                    toView.transform = .identity
                },
                completion: { finished in
                    transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
                }
            )
        } else {
            guard let fromView = transitionContext.view(forKey: .from) else {
                transitionContext.completeTransition(false)
                return
            }
            let offscreenY = fromView.frame.height + 24
            UIView.animate(
                springDuration: 0.30,
                bounce: 0.0,
                initialSpringVelocity: 0,
                delay: 0,
                options: [.curveEaseIn],
                animations: {
                    fromView.transform = CGAffineTransform(translationX: 0, y: offscreenY)
                },
                completion: { finished in
                    if !transitionContext.transitionWasCancelled {
                        fromView.removeFromSuperview()
                    }
                    transitionContext.completeTransition(finished && !transitionContext.transitionWasCancelled)
                }
            )
        }
    }
}
