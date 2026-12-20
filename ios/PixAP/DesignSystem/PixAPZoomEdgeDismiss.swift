import UIKit

/// Passive screen-edge hot-zone gate paired with UIKit's native `.zoom` interactive dismiss.
///
/// - Evaluates hot-zone membership inside `evaluateTouch(_:)` (called from `gestureRecognizer(_:shouldReceive:)`),
///   so touches outside active edge hot zones are completely excluded from UIKit's gesture dependency graph
///   with zero delay or wake-up order perturbation on inner scroll views.
/// - Requires descendant pan gestures inside a paging container (`_UIQueuingScrollView`,
///   `ZoomableImageScrollView`, `DetailScrollView`) to fail on inward edge swipes while recognizing
///   simultaneously with UIKit's native `.zoom` dismiss recognizers on the host view.
final class PixAPZoomEdgeHotZoneGateGesture: UIPanGestureRecognizer {
    enum Edge {
        case left
        case right
    }

    /// System left-edge width handled directly by UIKit's native `_UIParallaxTransitionPanGestureRecognizer`.
    static let nativeSystemLeftEdgeWidth: CGFloat = 24
    /// Full comfortable thumb edge hot-zone width on each screen side.
    static let hotZoneWidth: CGFloat = 48

    private(set) var activeEdge: Edge?
    private(set) var touchDownLocation: CGPoint = .zero

    var isLeftEdgeEnabled: (() -> Bool)?
    var isRightEdgeEnabled: (() -> Bool)?
    var isLocationBlocked: ((CGPoint) -> Bool)?
    var dynamicHotZoneWidth: (() -> CGFloat)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        maximumNumberOfTouches = 1
    }

    /// Called from `UIGestureRecognizerDelegate.gestureRecognizer(_:shouldReceive:)` so touches outside
    /// active edge hot zones never enter this recognizer or its failure-dependency graph.
    func evaluateTouch(_ touch: UITouch) -> Bool {
        #if targetEnvironment(macCatalyst)
        activeEdge = nil
        return false
        #else
        // Ignore secondary fingers while already tracking a single-finger edge gesture so
        // `activeEdge` and `touchDownLocation` of an in-flight drag can never be overwritten.
        guard state == .possible, numberOfTouches == 0, let view else { return false }
        let loc = touch.location(in: view)
        if isLocationBlocked?(loc) == true {
            activeEdge = nil
            return false
        }
        let width = view.bounds.width
        let hotZone = dynamicHotZoneWidth?() ?? Self.hotZoneWidth
        if loc.x <= hotZone, isLeftEdgeEnabled?() == true {
            activeEdge = .left
            touchDownLocation = loc
            return true
        }
        if width > 0, loc.x >= width - hotZone, isRightEdgeEnabled?() == true {
            activeEdge = .right
            touchDownLocation = loc
            return true
        }
        activeEdge = nil
        return false
        #endif
    }

    override func reset() {
        super.reset()
        activeEdge = nil
        touchDownLocation = .zero
    }

    func matchesInwardDirection(in view: UIView) -> Bool {
        guard let edge = activeEdge else { return false }
        let tr = translation(in: view)
        let vel = velocity(in: view)
        let useTr = abs(tr.x) > 1 || abs(tr.y) > 1
        let dx = useTr ? tr.x : vel.x
        let dy = useTr ? tr.y : vel.y
        switch edge {
        case .left:
            return dx > 0 && dx >= abs(dy) * 0.6
        case .right:
            return dx < 0 && abs(dx) >= abs(dy) * 0.6
        }
    }
}

/// Interactive zoom-back dismiss driver for edge hot zones not tracked by UIKit's native
/// `_UIParallaxTransitionPanGestureRecognizer` (right-edge swipe-left and the wider `24..48pt`
/// left-edge band).
///
/// Mirrors Apple's native `.zoom` left-edge return frame-for-frame using a real
/// `UIViewControllerInteractiveTransitioning` transition over the live presenting view controller:
/// - During drag: translates and scales the full opaque presented screen with continuous rounded
///   corners and a soft drop shadow while revealing the live underlying screen with `sourceView`
///   hidden (clean empty slot) and a subtle fading scrim.
/// - On commit: morphs continuously with velocity-matched spring physics from the exact released
///   frame straight into `sourceView`'s live frame (cropping letterbox / detail chrome cleanly
///   while crossfading into a crisp portal of `sourceView`).
/// - On cancel: springs smoothly back to full screen and restores `preferredTransition` so UIKit
///   re-attaches its native `.zoom` gestures intact.
@MainActor
final class PixAPZoomEdgeDismissDriver: NSObject, UIViewControllerTransitioningDelegate {
    enum HeroAlignment {
        /// Hero artwork sits at the top of the dismissing screen (e.g. `ArtworkPagerViewController`).
        case top
        /// Hero artwork sits centered inside the dismissing screen (e.g. `ArtworkZoomViewController`).
        case center
    }

    private var activeTransition: PixAPInteractiveZoomDismissController?
    private weak var activeHostVC: UIViewController?
    private var savedPreferredTransition: UIViewController.Transition?
    private weak var savedTransitioningDelegate: UIViewControllerTransitioningDelegate?

    var isTransitioning: Bool { activeTransition != nil }

    func handleGate(
        _ gate: PixAPZoomEdgeHotZoneGateGesture,
        in hostVC: UIViewController,
        heroAlignment: HeroAlignment,
        sourceViewProvider: @escaping () -> UIView?,
        initialSourceView: UIView? = nil,
        onWillBeginDismiss: (() -> Void)? = nil
    ) {
        guard let hostView = hostVC.view else { return }
        let referenceView = hostView.window ?? hostView.superview ?? hostView
        let tr = gate.translation(in: referenceView)
        let vel = gate.velocity(in: referenceView)

        // If an interactive zoom-back transition is already active, route all updates and endings
        // directly to it (even though `hostVC.isBeingDismissed` is now true).
        if let controller = activeTransition {
            switch gate.state {
            case .changed:
                controller.update(translation: tr)
            case .ended, .cancelled, .failed:
                let width = max(1, referenceView.bounds.width)
                let inwardDx = max(0, controller.edge == .left ? tr.x : -tr.x)
                let inwardVel = controller.edge == .left ? vel.x : -vel.x
                let shouldFinish: Bool
                if gate.state == .ended {
                    if inwardVel < -250 {
                        shouldFinish = false
                    } else {
                        shouldFinish = inwardDx > max(72, width * 0.22) || (inwardDx > 16 && inwardVel > 340)
                    }
                } else {
                    shouldFinish = false
                }
                controller.finishOrCancel(shouldFinish: shouldFinish, velocity: vel)
            default:
                break
            }
            return
        }

        guard let edge = gate.activeEdge else { return }

        // Disjoint partition: `0..24pt` on the left edge belongs exclusively to UIKit's native
        // `_UIParallaxTransitionPanGestureRecognizer` (only safety-dismissing on `.ended` if UIKit
        // did not begin an interactive transition at all).
        if edge == .left && gate.touchDownLocation.x <= PixAPZoomEdgeHotZoneGateGesture.nativeSystemLeftEdgeWidth {
            if gate.state == .ended,
               hostVC.presentedViewController == nil,
               !hostVC.isBeingDismissed,
               hostVC.transitionCoordinator == nil {
                let inwardDx = max(0, tr.x)
                let inwardVel = vel.x
                if inwardDx > 44 || inwardVel > 340 {
                    onWillBeginDismiss?()
                    hostVC.dismiss(animated: true)
                }
            }
            return
        }

        guard gate.state == .began else { return }
        guard hostVC.presentedViewController == nil,
              !hostVC.isBeingDismissed,
              !(hostVC.transitionCoordinator?.isInteractive == true) else {
            return
        }

        onWillBeginDismiss?()

        let controller = PixAPInteractiveZoomDismissController(
            edge: edge,
            heroAlignment: heroAlignment,
            initialTranslation: tr,
            sourceViewProvider: sourceViewProvider,
            initialSourceView: initialSourceView
        ) { [weak self, weak hostVC] completed in
            guard let self else { return }
            self.finishCleanup(for: hostVC ?? self.activeHostVC, completed: completed)
        }

        activeTransition = controller
        activeHostVC = hostVC
        savedPreferredTransition = hostVC.preferredTransition
        savedTransitioningDelegate = hostVC.transitioningDelegate

        // Temporarily hand dismissal to our interactive zoom-back controller. On iOS 18+, this also
        // cleanly interrupts a settling `.zoom` presentation spring tail with zero dead window.
        hostVC.preferredTransition = nil
        hostVC.transitioningDelegate = self
        hostVC.dismiss(animated: true)

        if hostVC.transitionCoordinator == nil && !controller.hasStartedTransition {
            controller.abortUnstarted()
        }
    }

    private func finishCleanup(for hostVC: UIViewController?, completed: Bool) {
        let savedTransition = savedPreferredTransition
        let savedDelegate = savedTransitioningDelegate
        activeTransition = nil
        activeHostVC = nil
        savedPreferredTransition = nil
        savedTransitioningDelegate = nil

        guard let hostVC else { return }
        if hostVC.transitioningDelegate === self {
            hostVC.transitioningDelegate = savedDelegate
        }
        if !completed {
            // Restoring `preferredTransition` after `completeTransition(false)` prompts UIKit to
            // re-attach all native `.zoom` recognizers so left-edge & pull-down dismiss stay intact.
            hostVC.preferredTransition = savedTransition
        }
    }

    // MARK: - UIViewControllerTransitioningDelegate

    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        activeTransition
    }

    func interactionControllerForDismissal(
        using animator: UIViewControllerAnimatedTransitioning
    ) -> UIViewControllerInteractiveTransitioning? {
        guard let controller = activeTransition, animator === controller else { return nil }
        return controller
    }
}

@MainActor
private final class PixAPInteractiveZoomDismissController: NSObject,
    UIViewControllerAnimatedTransitioning,
    UIViewControllerInteractiveTransitioning
{
    let edge: PixAPZoomEdgeHotZoneGateGesture.Edge
    private let heroAlignment: PixAPZoomEdgeDismissDriver.HeroAlignment
    private let sourceViewProvider: () -> UIView?
    private weak var initialSourceView: UIView?
    private let onCompleted: (Bool) -> Void

    private var transitionContext: UIViewControllerContextTransitioning?
    private weak var fromView: UIView?
    private weak var toView: UIView?
    private weak var hiddenSourceView: UIView?
    private var initialSourceCoverView: UIView?
    private var savedSourceHidden = false
    private var didInsertToView = false
    private var containerBounds: CGRect = .zero

    private var dimmingView: UIView?
    private var shadowBackdropView: UIView?
    private var morphContainer: UIView?

    private var currentTranslation: CGPoint
    private var currentCornerRadius: CGFloat = 0
    private var currentScale: CGFloat = 1
    private var currentTx: CGFloat = 0
    private var currentTy: CGFloat = 0

    private(set) var hasStartedTransition = false
    private var isFinishing = false
    private var didComplete = false
    private var pendingDecision: (shouldFinish: Bool, velocity: CGPoint)?
    private var unstartedWatchdog: DispatchWorkItem?
    private var settleAnimator: UIViewPropertyAnimator?
    private var fadeAnimator: UIViewPropertyAnimator?

    var wantsInteractiveStart: Bool { true }

    init(
        edge: PixAPZoomEdgeHotZoneGateGesture.Edge,
        heroAlignment: PixAPZoomEdgeDismissDriver.HeroAlignment,
        initialTranslation: CGPoint,
        sourceViewProvider: @escaping () -> UIView?,
        initialSourceView: UIView?,
        onCompleted: @escaping (Bool) -> Void
    ) {
        self.edge = edge
        self.heroAlignment = heroAlignment
        self.currentTranslation = initialTranslation
        self.sourceViewProvider = sourceViewProvider
        self.initialSourceView = initialSourceView
        self.onCompleted = onCompleted
        super.init()
    }

    deinit {
        unstartedWatchdog?.cancel()
    }

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        0.36
    }

    // MARK: - Interactive Transition Lifecycle

    func startInteractiveTransition(_ transitionContext: UIViewControllerContextTransitioning) {
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        hasStartedTransition = true
        self.transitionContext = transitionContext

        guard prepareHierarchy(using: transitionContext) else {
            finalize(completed: false)
            return
        }

        applyDragVisualState(translation: currentTranslation)
        let initialProgress = dragProgress(for: currentTranslation)
        if initialProgress > 0 {
            transitionContext.updateInteractiveTransition(initialProgress)
        }

        if let pending = pendingDecision {
            pendingDecision = nil
            settleInteraction(shouldFinish: pending.shouldFinish, velocity: pending.velocity)
        }
    }

    func update(translation: CGPoint) {
        guard !isFinishing, !didComplete else { return }
        currentTranslation = translation
        guard let context = transitionContext else { return }
        applyDragVisualState(translation: translation)
        context.updateInteractiveTransition(dragProgress(for: translation))
    }

    func finishOrCancel(shouldFinish: Bool, velocity: CGPoint) {
        guard !isFinishing, !didComplete else { return }
        guard transitionContext != nil else {
            pendingDecision = (shouldFinish, velocity)
            scheduleUnstartedWatchdog()
            return
        }
        settleInteraction(shouldFinish: shouldFinish, velocity: velocity)
    }

    func abortUnstarted() {
        guard !hasStartedTransition, !didComplete else { return }
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        didComplete = true
        onCompleted(false)
    }

    private func scheduleUnstartedWatchdog() {
        unstartedWatchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.abortUnstarted()
        }
        unstartedWatchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: - Non-Interactive Fallback

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        hasStartedTransition = true
        self.transitionContext = transitionContext

        guard prepareHierarchy(using: transitionContext) else {
            finalize(completed: false)
            return
        }
        applyDragVisualState(translation: .zero)
        settleInteraction(shouldFinish: true, velocity: .zero)
    }

    // MARK: - Hierarchy & Drag Kinematics

    private func prepareHierarchy(using transitionContext: UIViewControllerContextTransitioning) -> Bool {
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view else {
            return false
        }

        let container = transitionContext.containerView
        let toVC = transitionContext.viewController(forKey: .to)
        let toView = transitionContext.view(forKey: .to)

        self.fromView = fromView
        self.toView = toView
        self.containerBounds = container.bounds

        if let toView {
            let targetFrame: CGRect
            if let toVC {
                let finalFrame = transitionContext.finalFrame(for: toVC)
                targetFrame = finalFrame.isEmpty ? container.bounds : finalFrame
            } else {
                targetFrame = container.bounds
            }
            toView.transform = .identity
            toView.frame = targetFrame
            if toView.superview !== container {
                container.insertSubview(toView, belowSubview: fromView)
                didInsertToView = true
            } else {
                didInsertToView = false
            }
            toView.layoutIfNeeded()
        } else {
            didInsertToView = false
        }

        if let sourceView = sourceViewProvider() {
            hiddenSourceView = sourceView
            savedSourceHidden = sourceView.isHidden
            sourceView.isHidden = true
        }

        // On iOS 18+, UIKit's `.zoom` presentation keeps a CoreAnimation `CAPortalLayer`
        // (`hidesSourceLayer = true`) attached to the originally tapped `initialSourceView` until
        // dismissal completes. When the user swiped to a different artwork/page before right-edge
        // dismissing, that original card would otherwise render as an empty gray hole and pop back
        // in abruptly at `completeTransition(true)`. Place a pixel-matched sibling cover directly
        // above `initialSourceView` (fresh CALayer, properly clipped by its card/collectionView)
        // so it remains continuously visible from frame 0 through completion with zero flicker.
        if let initView = initialSourceView,
           initView !== hiddenSourceView,
           initView.window != nil,
           let superview = initView.superview,
           initView.convert(initView.bounds, to: container).intersects(container.bounds),
           let cover = makePortalView(for: initView) {
            cover.frame = initView.frame
            cover.autoresizingMask = initView.autoresizingMask
            cover.layer.cornerRadius = initView.layer.cornerRadius
            cover.layer.cornerCurve = initView.layer.cornerCurve
            cover.isUserInteractionEnabled = false
            superview.insertSubview(cover, aboveSubview: initView)
            initialSourceCoverView = cover
        }

        let dim = UIView(frame: container.bounds)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.backgroundColor = .black
        dim.alpha = 0.16
        dim.isUserInteractionEnabled = false
        container.insertSubview(dim, belowSubview: fromView)
        dimmingView = dim

        let shadow = UIView(frame: fromView.frame)
        shadow.backgroundColor = .clear
        shadow.alpha = 0
        shadow.isUserInteractionEnabled = false
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.shadowOpacity = 0.22
        shadow.layer.shadowRadius = 26
        shadow.layer.shadowOffset = CGSize(width: 0, height: 10)
        shadow.layer.shadowPath = UIBezierPath(roundedRect: shadow.bounds, cornerRadius: 38).cgPath
        container.insertSubview(shadow, belowSubview: fromView)
        shadowBackdropView = shadow

        fromView.layer.cornerCurve = .continuous
        fromView.clipsToBounds = true
        return true
    }

    private func dragProgress(for translation: CGPoint) -> CGFloat {
        let width = max(1, containerBounds.width)
        let inwardDx = max(0, edge == .left ? translation.x : -translation.x)
        return min(1.0, inwardDx / max(180, width * 0.55))
    }

    private func applyDragVisualState(translation: CGPoint) {
        guard let fromView else { return }
        let width = max(1, containerBounds.width)
        let inwardDx = max(0, edge == .left ? translation.x : -translation.x)
        let progress = dragProgress(for: translation)

        // Smooth asymptotic scale (`1.0 -> ~0.78`) and generous 1:1-feeling lateral tracking
        // matching Apple's native `.zoom` left-edge interactive drag.
        let scale = 1.0 - 0.22 * (1.0 - exp(-inwardDx / (width * 0.45)))
        let rawTx: CGFloat
        if edge == .right {
            rawTx = translation.x <= 0 ? translation.x * 0.78 : translation.x * 0.14
        } else {
            rawTx = translation.x >= 0 ? translation.x * 0.78 : translation.x * 0.14
        }
        let tx = rawTx
        let ty = translation.y * 0.52
        let cornerRadius: CGFloat = inwardDx > 0.5 ? min(38, 12 + progress * 92) : 0

        currentScale = scale
        currentTx = tx
        currentTy = ty
        currentCornerRadius = cornerRadius

        let transform = CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
        fromView.transform = transform
        fromView.layer.cornerRadius = cornerRadius
        shadowBackdropView?.transform = transform
        shadowBackdropView?.alpha = min(1.0, progress * 3.0)
        dimmingView?.alpha = 0.16 * max(0, 1.0 - progress * 1.15)
    }

    // MARK: - Settle (Commit Morph vs Cancel Spring)

    private func settleInteraction(shouldFinish: Bool, velocity: CGPoint) {
        guard !isFinishing, !didComplete, let context = transitionContext, let fromView else { return }
        isFinishing = true

        if shouldFinish {
            context.finishInteractiveTransition()
        } else {
            context.cancelInteractiveTransition()
        }

        if UIAccessibility.isReduceMotionEnabled {
            if shouldFinish {
                let animator = UIViewPropertyAnimator(duration: 0.18, curve: .easeOut) {
                    fromView.alpha = 0
                    self.shadowBackdropView?.alpha = 0
                    self.dimmingView?.alpha = 0
                }
                animator.addCompletion { [weak self] _ in
                    self?.finalize(completed: true)
                }
                settleAnimator = animator
                animator.startAnimation()
            } else {
                applyDragVisualState(translation: .zero)
                finalize(completed: false)
            }
            return
        }

        if !shouldFinish {
            let spring = UISpringTimingParameters(mass: 1.0, stiffness: 360.0, damping: 36.0, initialVelocity: .zero)
            let animator = UIViewPropertyAnimator(duration: 0, timingParameters: spring)
            animator.addAnimations { [weak self] in
                guard let self, let fromView = self.fromView else { return }
                fromView.transform = .identity
                fromView.layer.cornerRadius = 0
                self.shadowBackdropView?.transform = .identity
                self.shadowBackdropView?.alpha = 0
                self.dimmingView?.alpha = 0.16
            }
            animator.addCompletion { [weak self] _ in
                self?.finalize(completed: false)
            }
            settleAnimator = animator
            animator.startAnimation()
            return
        }

        let container = context.containerView
        let w = max(1, containerBounds.width)
        let h = max(1, containerBounds.height)

        // Resolve target source frame in `container` coordinates.
        let resolvedTarget: (sourceView: UIView, frame: CGRect, cornerRadius: CGFloat)? = {
            guard let sourceView = hiddenSourceView,
                  sourceView.window != nil else {
                return nil
            }
            let frame = sourceView.convert(sourceView.bounds, to: container)
            guard frame.width > 4, frame.height > 4, frame.intersects(container.bounds) else {
                return nil
            }
            return (sourceView, frame, resolvedCornerRadius(for: sourceView))
        }()

        guard let target = resolvedTarget else {
            // Clean velocity-matched slide+fade fallback if source card is offscreen or unavailable.
            let direction: CGFloat = edge == .right ? -1 : 1
            let exitTx = direction * w * 0.65
            let exitScale: CGFloat = 0.78
            let spring = UISpringTimingParameters(mass: 1.0, stiffness: 320.0, damping: 32.0, initialVelocity: .zero)
            let animator = UIViewPropertyAnimator(duration: 0, timingParameters: spring)
            animator.addAnimations { [weak self] in
                guard let self, let fromView = self.fromView else { return }
                let t = CGAffineTransform(translationX: exitTx, y: self.currentTy).scaledBy(x: exitScale, y: exitScale)
                fromView.transform = t
                fromView.alpha = 0
                self.shadowBackdropView?.transform = t
                self.shadowBackdropView?.alpha = 0
                self.dimmingView?.alpha = 0
            }
            animator.addCompletion { [weak self] _ in
                self?.finalize(completed: true)
            }
            settleAnimator = animator
            animator.startAnimation()
            return
        }

        // Exact screen-space frame of `fromView` at the moment the finger lifts -> zero frame-0 jump.
        let startScale = currentScale
        let startFrame = CGRect(
            x: containerBounds.midX + currentTx - (w * startScale) * 0.5,
            y: containerBounds.midY + currentTy - (h * startScale) * 0.5,
            width: w * startScale,
            height: h * startScale
        )

        let portalView = makePortalView(for: target.sourceView)

        let morph = UIView(frame: startFrame)
        morph.backgroundColor = .clear
        // Critical: `fromView` carries `.flexibleWidth/.flexibleHeight` autoresizing masks; disabling
        // `autoresizesSubviews` prevents animating `morph.frame` from mutating `fromView.bounds`
        // while `fromView.transform != .identity` and triggering mid-flight layout reflows.
        morph.autoresizesSubviews = false
        morph.clipsToBounds = true
        morph.layer.cornerCurve = .continuous
        morph.layer.cornerRadius = currentCornerRadius
        container.insertSubview(morph, aboveSubview: shadowBackdropView ?? dimmingView ?? container.subviews.last ?? fromView)
        morphContainer = morph

        // Transfer `fromView` into `morph` preserving pixel-identical visual geometry on frame 0.
        fromView.clipsToBounds = false
        fromView.layer.cornerRadius = 0
        fromView.transform = .identity
        fromView.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        fromView.center = CGPoint(x: startFrame.width * 0.5, y: startFrame.height * 0.5)
        fromView.transform = CGAffineTransform(scaleX: startScale, y: startScale)
        morph.addSubview(fromView)

        if let portalView {
            let startPortalRect: CGRect
            switch heroAlignment {
            case .top:
                let targetAspect = target.frame.height / max(1, target.frame.width)
                startPortalRect = CGRect(
                    x: 0,
                    y: 0,
                    width: startFrame.width,
                    height: startFrame.width * targetAspect
                )
            case .center:
                let fitScale = min(
                    startFrame.width / max(1, target.frame.width),
                    startFrame.height / max(1, target.frame.height)
                )
                let portalW = target.frame.width * fitScale
                let portalH = target.frame.height * fitScale
                startPortalRect = CGRect(
                    x: (startFrame.width - portalW) * 0.5,
                    y: (startFrame.height - portalH) * 0.5,
                    width: portalW,
                    height: portalH
                )
            }
            portalView.frame = startPortalRect
            portalView.alpha = 0
            morph.addSubview(portalView)
        }

        let endScale: CGFloat
        let endFromCenter: CGPoint
        switch heroAlignment {
        case .top:
            endScale = target.frame.width / w
            endFromCenter = CGPoint(x: target.frame.width * 0.5, y: (h * endScale) * 0.5)
        case .center:
            endScale = max(target.frame.width / w, target.frame.height / h)
            endFromCenter = CGPoint(x: target.frame.width * 0.5, y: target.frame.height * 0.5)
        }

        let shadowScaleX = target.frame.width / max(1, startFrame.width)
        let shadowScaleY = target.frame.height / max(1, startFrame.height)
        if let shadow = shadowBackdropView {
            shadow.transform = .identity
            shadow.bounds = CGRect(origin: .zero, size: startFrame.size)
            shadow.center = CGPoint(x: startFrame.midX, y: startFrame.midY)
            shadow.layer.shadowPath = UIBezierPath(
                roundedRect: shadow.bounds,
                cornerRadius: currentCornerRadius
            ).cgPath
        }

        // Use a critically-damped zero-initial-velocity spring so `morph.frame` (origin + size),
        // `fromView.center`, `fromView.transform`, `portalView.frame`, and `cornerRadius` all
        // advance along one identical monotonic curve without accordion width collapse or rip-apart.
        let animator = UIViewPropertyAnimator(duration: 0.30, dampingRatio: 0.96) { [weak self] in
            guard let self, let fromView = self.fromView else { return }
            morph.frame = target.frame
            morph.layer.cornerRadius = target.cornerRadius

            fromView.center = endFromCenter
            fromView.transform = CGAffineTransform(scaleX: endScale, y: endScale)

            if let portalView {
                portalView.frame = CGRect(origin: .zero, size: target.frame.size)
            }

            self.shadowBackdropView?.center = CGPoint(x: target.frame.midX, y: target.frame.midY)
            self.shadowBackdropView?.transform = CGAffineTransform(scaleX: shadowScaleX, y: shadowScaleY)
            self.dimmingView?.alpha = 0
        }

        // Keep `fromView` opaque while `morph` crops away detail info / black letterbox bars so no
        // semi-transparent ghosting appears; smoothly reveal `portalView` on top of the artwork and
        // only retire `fromView` at the tail once `portalView` fully covers `morph`.
        let crossfade = UIViewPropertyAnimator(duration: 0.24, curve: .easeInOut) { [weak self] in
            if let portalView {
                portalView.alpha = 1
            } else {
                self?.fromView?.alpha = 0
            }
            self?.shadowBackdropView?.alpha = 0
        }
        if portalView != nil {
            crossfade.addAnimations({ [weak self] in
                self?.fromView?.alpha = 0
            }, delayFactor: 0.72)
        }
        fadeAnimator = crossfade

        animator.addCompletion { [weak self] _ in
            self?.finalize(completed: true)
        }
        settleAnimator = animator
        animator.startAnimation()
        crossfade.startAnimation()
    }

    private func makePortalView(for sourceView: UIView) -> UIView? {
        if let imageView = sourceView as? UIImageView,
           let image = imageView.image,
           imageView.subviews.allSatisfy({ $0.isHidden || $0.alpha < 0.01 }) {
            let clone = UIImageView(image: image)
            clone.contentMode = imageView.contentMode
            clone.backgroundColor = imageView.backgroundColor
            clone.tintColor = imageView.tintColor
            clone.clipsToBounds = true
            return clone
        }

        // For composite media containers (e.g. `ArtworkGridCell.artworkMediaContainer`), check whether
        // a full-coverage overlay such as `NsfwStarMaskView` is active. If unmasked, clone the primary
        // `UIImageView` directly for instant zero-distortion morphing; if masked, render the container
        // layer so the mask/shield is preserved faithfully without ever revealing masked imagery.
        let primaryImageView = sourceView.subviews.first(where: { $0 is UIImageView }) as? UIImageView
        let hasFullOverlay = sourceView.subviews.contains { sub in
            sub !== primaryImageView
                && !sub.isHidden
                && sub.alpha > 0.01
                && sub.bounds.width >= sourceView.bounds.width * 0.5
                && sub.bounds.height >= sourceView.bounds.height * 0.5
        }
        if !hasFullOverlay, let iv = primaryImageView, let image = iv.image {
            let clone = UIImageView(image: image)
            clone.contentMode = iv.contentMode
            clone.backgroundColor = iv.backgroundColor ?? sourceView.backgroundColor
            clone.clipsToBounds = true
            return clone
        }

        guard sourceView.bounds.width > 1, sourceView.bounds.height > 1 else { return nil }
        let wasHidden = sourceView.isHidden
        sourceView.isHidden = false
        let renderer = UIGraphicsImageRenderer(bounds: sourceView.bounds)
        let image = renderer.image { ctx in
            sourceView.layer.render(in: ctx.cgContext)
        }
        sourceView.isHidden = wasHidden
        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        return iv
    }

    private func resolvedCornerRadius(for sourceView: UIView) -> CGFloat {
        if sourceView.layer.cornerRadius > 0 {
            return sourceView.layer.cornerRadius
        }
        var ancestor = sourceView.superview
        for _ in 0..<2 {
            guard let view = ancestor else { break }
            if view.clipsToBounds && view.layer.cornerRadius > 0 {
                return view.layer.cornerRadius
            }
            ancestor = view.superview
        }
        return 0
    }

    private func finalize(completed: Bool) {
        guard !didComplete else { return }
        didComplete = true
        unstartedWatchdog?.cancel()
        unstartedWatchdog = nil
        fadeAnimator?.stopAnimation(true)
        fadeAnimator = nil
        settleAnimator = nil

        if let sourceView = hiddenSourceView {
            sourceView.isHidden = savedSourceHidden
        }
        hiddenSourceView = nil

        let context = transitionContext
        transitionContext = nil

        if let fromView, let container = context?.containerView {
            if fromView.superview !== container {
                if completed {
                    fromView.isHidden = true
                }
                fromView.transform = .identity
                fromView.frame = containerBounds.isEmpty ? container.bounds : containerBounds
                container.addSubview(fromView)
            } else {
                fromView.transform = .identity
            }
            fromView.clipsToBounds = false
            fromView.layer.cornerRadius = 0
        }

        morphContainer?.removeFromSuperview()
        morphContainer = nil
        shadowBackdropView?.removeFromSuperview()
        shadowBackdropView = nil
        dimmingView?.removeFromSuperview()
        dimmingView = nil

        if !completed {
            fromView?.alpha = 1
            fromView?.isHidden = false
            if didInsertToView {
                toView?.removeFromSuperview()
            }
        }

        context?.completeTransition(completed)
        if let cover = initialSourceCoverView {
            initialSourceCoverView = nil
            if completed {
                // Keep the pixel-matched cover through the immediate CA commit while UIKit tears
                // down its `.zoom` presentation `CAPortalLayer` so the original card never flashes.
                DispatchQueue.main.async {
                    cover.removeFromSuperview()
                }
            } else {
                cover.removeFromSuperview()
            }
        }
        if completed {
            fromView?.isHidden = false
            fromView?.alpha = 1
        }
        onCompleted(completed)
    }
}
