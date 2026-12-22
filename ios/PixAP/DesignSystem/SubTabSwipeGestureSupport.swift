import PixAPCore
import SwiftUI
import UIKit

// MARK: - 1st-Level Sub-Tab Horizontal Swipe Gesture (Default-On, Edge-Back Safe)

/// Reusable horizontal pan recognizer for switching 1st-level sub-tabs across multi-tab screens
/// (QuickView, UserProfile, Manga, History, NovelHub, Ranking).
///
/// 用户决策：1 级细分页面默认支持左右滑动切换（不设开关，对齐主流 APP 惯例），绝不切换 2 级公开/非公开筛选；
/// 左/右边缘返回热区、分段胶囊与内部横向滚动容器严格优先让位。
@MainActor
final class SubTabHorizontalSwipeCoordinator: NSObject, UIGestureRecognizerDelegate {
    private static let edgeBackExclusionWidth: CGFloat = 48
    private static let commitTranslationThreshold: CGFloat = 44
    private static let commitVelocityThreshold: CGFloat = 420

    private weak var hostView: UIView?
    private weak var hitAreaView: UIView?
    private let isEnabled: () -> Bool
    private let canStep: (_ delta: Int) -> Bool
    private let onStep: (_ delta: Int) -> Void
    private let contentViewProvider: (() -> UIView?)?
    private let contentElementsProvider: (() -> [UIView])?
    private let companionViewsProvider: (() -> [UIView])?
    private let snapshotClipMinYProvider: (() -> CGFloat)?
    private let segmentedControlsProvider: (() -> [LiquidGlassSegmentedControl])?
    private let onLiveDragChanged: ((_ translationX: CGFloat, _ progress: CGFloat) -> Void)?
    private let onLiveDragEnded: ((_ committedDelta: Int?) -> Void)?

    private var didConsumeCurrentGesture = false
    private var transitionGen: UInt64 = 0
    private weak var activeContentView: UIView?
    private var activeContentElements: [UIView] = []
    private var activeCompanionViews: [UIView] = []
    private weak var activeOutgoingSnapshot: UIView?
    private var activeDragControls: [LiquidGlassSegmentedControl] = []
    private nonisolated(unsafe) var panGesture: UIPanGestureRecognizer?

    init(
        hostView: UIView,
        hitAreaView: UIView? = nil,
        isEnabled: @escaping () -> Bool = { true },
        canStep: @escaping (_ delta: Int) -> Bool,
        onStep: @escaping (_ delta: Int) -> Void,
        contentViewProvider: (() -> UIView?)? = nil,
        contentElementsProvider: (() -> [UIView])? = nil,
        companionViewsProvider: (() -> [UIView])? = nil,
        snapshotClipMinYProvider: (() -> CGFloat)? = nil,
        segmentedControlsProvider: (() -> [LiquidGlassSegmentedControl])? = nil,
        onLiveDragChanged: ((_ translationX: CGFloat, _ progress: CGFloat) -> Void)? = nil,
        onLiveDragEnded: ((_ committedDelta: Int?) -> Void)? = nil
    ) {
        self.hostView = hostView
        self.hitAreaView = hitAreaView
        self.isEnabled = isEnabled
        self.canStep = canStep
        self.onStep = onStep
        self.contentViewProvider = contentViewProvider
        self.contentElementsProvider = contentElementsProvider
        self.companionViewsProvider = companionViewsProvider
        self.snapshotClipMinYProvider = snapshotClipMinYProvider
        self.segmentedControlsProvider = segmentedControlsProvider
        self.onLiveDragChanged = onLiveDragChanged
        self.onLiveDragEnded = onLiveDragEnded
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.delaysTouchesEnded = true
        pan.delegate = self
        self.panGesture = pan
        hostView.addGestureRecognizer(pan)
    }

    func cancelActiveTransition() {
        cleanupInFlightTransition()
    }

    func detach() {
        cleanupInFlightTransition()
        if let pan = panGesture, let view = pan.view {
            view.removeGestureRecognizer(pan)
        }
        panGesture = nil
        hostView = nil
        hitAreaView = nil
    }

    private func clearHighlightedCells(in view: UIView?) {
        guard let cv = view as? UICollectionView else { return }
        for cell in cv.visibleCells where cell.isHighlighted {
            cell.isHighlighted = false
        }
    }

    private func cleanupInFlightTransition() {
        transitionGen &+= 1
        activeOutgoingSnapshot?.layer.removeAllAnimations()
        activeOutgoingSnapshot?.removeFromSuperview()
        activeOutgoingSnapshot = nil
        if let content = activeContentView {
            content.layer.removeAllAnimations()
            content.transform = .identity
        }
        for element in activeContentElements {
            element.layer.removeAllAnimations()
            element.transform = .identity
        }
        activeContentElements = []
        for companion in activeCompanionViews {
            companion.layer.removeAllAnimations()
            companion.transform = .identity
        }
        activeCompanionViews = []
    }

    deinit {
        if let gesture = panGesture {
            Task { @MainActor in
                gesture.view?.removeGestureRecognizer(gesture)
            }
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard isEnabled(), let hostView else { return false }
        disableInteractiveContentPopIfNeeded(from: hostView)
        if let hitAreaView {
            let localAnchorPt = touch.location(in: hitAreaView)
            guard hitAreaView.bounds.contains(localAnchorPt) else { return false }
        }
        let hostPt = touch.location(in: hostView)
        let hostWidth = hostView.bounds.width
        let windowX = touch.location(in: hostView.window ?? hostView).x
        let windowWidth = (hostView.window ?? hostView).bounds.width
        // Yield left edge (in both container-local and window coordinates) to system interactive pop / split-view drag.
        if hostPt.x < Self.edgeBackExclusionWidth || windowX < Self.edgeBackExclusionWidth {
            return false
        }
        // Yield right edge when right-edge-back is active on pushed/modal screens.
        if PixAPRuntime.shared.settings.artworkRightEdgeBack {
            if hostWidth > Self.edgeBackExclusionWidth * 2 && hostPt.x > hostWidth - Self.edgeBackExclusionWidth {
                return false
            }
            if windowWidth > Self.edgeBackExclusionWidth * 2 && windowX > windowWidth - Self.edgeBackExclusionWidth {
                return false
            }
        }
        // Yield touches originating inside segmented controls, sliders, text inputs, or horizontally scrollable strips.
        var cursor: UIView? = touch.view
        while let current = cursor, current !== hostView {
            if current is ProgressiveBlurTopTabBar || current is LiquidGlassSegmentedControl || current is UISlider || current is UITextInput {
                return false
            }
            if let sv = current as? UIScrollView, sv.isScrollEnabled {
                let effectiveContentW = sv.contentSize.width + sv.adjustedContentInset.left + sv.adjustedContentInset.right
                if effectiveContentW > sv.bounds.width + 2 || sv.alwaysBounceHorizontal {
                    return false
                }
            }
            cursor = current.superview
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        guard isEnabled(),
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let hostView else {
            return false
        }
        let velocity = pan.velocity(in: hostView)
        let translation = pan.translation(in: hostView)
        let absVx = abs(velocity.x)
        let absVy = abs(velocity.y)
        let absDx = abs(translation.x)
        let absDy = abs(translation.y)
        // Require clearly horizontal intent (velocity + non-trivial horizontal travel) so vertical scrolling and taps never stall.
        guard (absVx > 45 && absVx > absVy * 1.55) || (absDx > 12 && absDx > absDy * 1.55) else { return false }
        // Swiping left (`vx < 0`) moves forward (+1); swiping right (`vx > 0`) moves backward (-1).
        let dominantX = absDx >= 6 ? translation.x : velocity.x
        let delta = dominantX < 0 ? 1 : -1
        return canStep(delta)
        #endif
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // Yield strictly to system screen-edge pop gestures and any horizontally scrollable inner scroll view pan.
        if otherGestureRecognizer is UIScreenEdgePanGestureRecognizer {
            return true
        }
        if let sv = otherGestureRecognizer.view as? UIScrollView,
           otherGestureRecognizer === sv.panGestureRecognizer,
           sv.isScrollEnabled {
            let effectiveContentW = sv.contentSize.width + sv.adjustedContentInset.left + sv.adjustedContentInset.right
            if effectiveContentW > sv.bounds.width + 2 || sv.alwaysBounceHorizontal {
                return true
            }
        }
        return false
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let hostView else { return }
        let width = max(hostView.bounds.width, 200)
        switch pan.state {
        case .began:
            cleanupInFlightTransition()
            didConsumeCurrentGesture = false
            activeContentView = contentViewProvider?()
            activeContentElements = contentElementsProvider?() ?? []
            activeCompanionViews = companionViewsProvider?() ?? []
            activeDragControls = segmentedControlsProvider?() ?? []
            clearHighlightedCells(in: activeContentView)
            for element in activeContentElements {
                clearHighlightedCells(in: element)
            }

        case .changed:
            guard isEnabled() else { return }
            let tx = pan.translation(in: hostView).x
            let delta = tx < 0 ? 1 : -1
            let allowed = canStep(delta)
            let effectiveTx: CGFloat = allowed ? min(max(tx, -width * 0.88), width * 0.88) : tx * 0.16
            let progress: CGFloat = allowed ? min(max(-tx / (width * 0.55), -1), 1) : 0
            if !UIAccessibility.isReduceMotionEnabled {
                let shift = CGAffineTransform(translationX: effectiveTx, y: 0)
                if contentElementsProvider != nil {
                    for el in activeContentElements { el.transform = shift }
                } else {
                    activeContentView?.transform = shift
                }
                for companion in activeCompanionViews { companion.transform = shift }
            }
            for control in activeDragControls {
                control.setInteractiveSwipeProgress(progress)
            }
            onLiveDragChanged?(effectiveTx, progress)

        case .ended:
            let translation = pan.translation(in: hostView)
            let velocity = pan.velocity(in: hostView)
            let absDx = abs(translation.x)
            let absDy = abs(translation.y)
            let passedDistance = absDx >= Self.commitTranslationThreshold
            let passedVelocity = abs(velocity.x) >= Self.commitVelocityThreshold && absDx >= 18
            let delta = translation.x < 0 ? 1 : -1
            let shouldCommit = !didConsumeCurrentGesture
                && isEnabled()
                && absDx > absDy * 1.15
                && (passedDistance || passedVelocity)
                && canStep(delta)

            if shouldCommit {
                didConsumeCurrentGesture = true
                PixAPHaptics.selection()
                if contentViewProvider == nil && contentElementsProvider == nil, let onLiveDragEnded {
                    onLiveDragEnded(delta)
                    onStep(delta)
                    activeDragControls = []
                    activeContentElements = []
                    return
                }
                onLiveDragEnded?(delta)
                performUIKitAnimatedCommit(delta: delta, width: width)
            } else {
                snapBackCancelledDrag()
            }

        case .cancelled, .failed:
            didConsumeCurrentGesture = false
            snapBackCancelledDrag()

        default:
            break
        }
    }

    private func performUIKitAnimatedCommit(delta: Int, width: CGFloat) {
        let currentTx = activeContentElements.first?.transform.tx ?? activeContentView?.transform.tx ?? 0
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let outgoingView = activeContentView
        let outgoingElements = activeContentElements
        let outgoingCompanions = activeCompanionViews
        var snapshot: UIView?

        for companion in outgoingCompanions {
            companion.layer.removeAllAnimations()
            companion.transform = .identity
        }

        if !reduceMotion,
           let outgoing = outgoingView,
           let superview = outgoing.superview,
           outgoing.bounds.width > 1,
           outgoing.bounds.height > 1 {
            outgoing.transform = .identity
            for el in outgoingElements { el.transform = .identity }
            let clipMinY = max(0, min(outgoing.bounds.height, snapshotClipMinYProvider?() ?? 0))
            let cropRect = CGRect(
                x: outgoing.bounds.origin.x,
                y: outgoing.bounds.origin.y + clipMinY,
                width: outgoing.bounds.width,
                height: outgoing.bounds.height - clipMinY
            )
            if cropRect.height > 1,
               let snap = outgoing.resizableSnapshotView(from: cropRect, afterScreenUpdates: false, withCapInsets: .zero) {
                snap.frame = CGRect(x: outgoing.frame.minX, y: outgoing.frame.minY + clipMinY, width: cropRect.width, height: cropRect.height)
                snap.backgroundColor = hostView?.backgroundColor ?? outgoing.superview?.backgroundColor ?? .pixapGroupedBackground
                snap.isUserInteractionEnabled = false
                snap.transform = CGAffineTransform(translationX: currentTx, y: 0)
                superview.insertSubview(snap, aboveSubview: outgoing)
                activeOutgoingSnapshot = snap
                snapshot = snap
            }
        } else {
            outgoingView?.transform = .identity
            for el in outgoingElements { el.transform = .identity }
        }

        // Calling `onStep` updates the segmented control via `setSelectedIndex(_, animated: true)`,
        // smoothly gliding from the finger-dragged pill position to the destination segment.
        onStep(delta)

        var incomingViews: [UIView]
        if let elementsProvider = contentElementsProvider {
            outgoingView?.layoutIfNeeded()
            incomingViews = elementsProvider()
        } else {
            let incoming = contentViewProvider?() ?? outgoingView
            outgoingView?.layer.removeAllAnimations()
            outgoingView?.transform = .identity
            incomingViews = incoming.map { [$0] } ?? []
        }

        let incomingCompanions = companionViewsProvider?() ?? []
        for companion in incomingCompanions where !incomingViews.contains(where: { $0 === companion }) {
            incomingViews.append(companion)
        }

        activeContentElements = incomingViews
        activeCompanionViews = incomingCompanions
        activeDragControls = []

        if !reduceMotion {
            transitionGen &+= 1
            let gen = transitionGen
            let startOffset = currentTx + CGFloat(delta) * width
            for v in incomingViews {
                v.layer.removeAllAnimations()
                v.transform = CGAffineTransform(translationX: startOffset, y: 0)
            }
            let exitOffset = -CGFloat(delta) * width
            UIView.animate(
                springDuration: 0.34,
                bounce: 0.0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                snapshot?.transform = CGAffineTransform(translationX: exitOffset, y: 0)
                for v in incomingViews { v.transform = .identity }
            } completion: { [weak self, weak snapshot] _ in
                if let self, self.activeOutgoingSnapshot === snapshot {
                    self.activeOutgoingSnapshot = nil
                }
                snapshot?.removeFromSuperview()
                if let self, self.transitionGen == gen {
                    self.activeContentElements = []
                    self.activeCompanionViews = []
                }
            }
        } else {
            for v in incomingViews { v.transform = .identity }
            snapshot?.removeFromSuperview()
            activeOutgoingSnapshot = nil
            activeContentElements = []
            activeCompanionViews = []
        }
    }

    private func disableInteractiveContentPopIfNeeded(from view: UIView) {
        guard #available(iOS 26.0, *) else { return }
        var responder: UIResponder? = view.next
        var depth = 0
        while let current = responder, depth < 24 {
            if let nav = (current as? UINavigationController) ?? (current as? UIViewController)?.navigationController {
                if nav.interactiveContentPopGestureRecognizer?.isEnabled == true {
                    nav.interactiveContentPopGestureRecognizer?.isEnabled = false
                }
                return
            }
            responder = current.next
            depth += 1
        }
    }

    private func snapBackCancelledDrag() {
        let viewToReset = activeContentView
        let elementsToReset = activeContentElements
        let companionsToReset = activeCompanionViews
        let controls = activeDragControls
        activeContentElements = []
        activeCompanionViews = []
        activeDragControls = []
        if UIAccessibility.isReduceMotionEnabled {
            viewToReset?.transform = .identity
            for el in elementsToReset { el.transform = .identity }
            for c in companionsToReset { c.transform = .identity }
        } else {
            UIView.animate(
                springDuration: 0.28,
                bounce: 0.08,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                viewToReset?.transform = .identity
                for el in elementsToReset { el.transform = .identity }
                for c in companionsToReset { c.transform = .identity }
            }
        }
        for control in controls {
            control.endInteractiveSwipe(commitToIndex: nil, animated: true)
        }
        onLiveDragEnded?(nil)
    }
}

/// Lightweight SwiftUI overlay bridge attaching `SubTabHorizontalSwipeCoordinator` to a SwiftUI
/// multi-tab container (e.g., `NovelHubView`) without interfering with ScrollView vertical scrolling.
extension View {
    /// Disables iOS 26+ full-screen `interactiveContentPopGestureRecognizer` on the enclosing
    /// `UINavigationController` (preserving standard left-edge `interactivePopGestureRecognizer`)
    /// so horizontal swipes in Bookmarks, History, Downloads, Stats, etc. never accidentally pop.
    func pixapDisableInteractiveContentPop() -> some View {
        background(PixAPDisableInteractiveContentPopBridge().frame(width: 0, height: 0))
    }
}

private struct PixAPDisableInteractiveContentPopBridge: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> BridgeVC { BridgeVC() }
    func updateUIViewController(_ uiViewController: BridgeVC, context: Context) {
        uiViewController.disableContentPopIfNeeded()
    }

    final class BridgeVC: UIViewController {
        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            disableContentPopIfNeeded()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            disableContentPopIfNeeded()
        }

        func disableContentPopIfNeeded() {
            guard #available(iOS 26.0, *) else { return }
            if let nav = navigationController {
                nav.interactiveContentPopGestureRecognizer?.isEnabled = false
            }
        }
    }
}

struct SubTabHorizontalSwipeModifier: ViewModifier {
    let isEnabled: Bool
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void
    let onDragChanged: ((CGFloat, CGFloat) -> Void)?
    let onDragEnded: ((Int?) -> Void)?

    func body(content: Content) -> some View {
        content.background(
            SubTabSwipeHostRepresentable(
                isEnabled: isEnabled,
                canStep: canStep,
                onStep: onStep,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
            )
            .allowsHitTesting(false)
        )
    }
}

private struct SubTabSwipeHostRepresentable: UIViewRepresentable {
    let isEnabled: Bool
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void
    let onDragChanged: ((CGFloat, CGFloat) -> Void)?
    let onDragEnded: ((Int?) -> Void)?

    func makeCoordinator() -> Holder {
        Holder(
            isEnabled: isEnabled,
            canStep: canStep,
            onStep: onStep,
            onDragChanged: onDragChanged,
            onDragEnded: onDragEnded
        )
    }

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onMovedToWindow = { [weak holder = context.coordinator] anchor in
            holder?.attachIfNeeded(from: anchor)
        }
        return view
    }

    func updateUIView(_ uiView: AnchorView, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.canStep = canStep
        context.coordinator.onStep = onStep
        context.coordinator.onDragChanged = onDragChanged
        context.coordinator.onDragEnded = onDragEnded
        context.coordinator.attachIfNeeded(from: uiView)
    }

    final class AnchorView: UIView {
        var onMovedToWindow: ((UIView) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                onMovedToWindow?(self)
            }
        }
    }

    @MainActor
    final class Holder {
        var isEnabled: Bool
        var canStep: (Int) -> Bool
        var onStep: (Int) -> Void
        var onDragChanged: ((CGFloat, CGFloat) -> Void)?
        var onDragEnded: ((Int?) -> Void)?
        private weak var attachedHost: UIView?
        private var swipeCoordinator: SubTabHorizontalSwipeCoordinator?

        init(
            isEnabled: Bool,
            canStep: @escaping (Int) -> Bool,
            onStep: @escaping (Int) -> Void,
            onDragChanged: ((CGFloat, CGFloat) -> Void)?,
            onDragEnded: ((Int?) -> Void)?
        ) {
            self.isEnabled = isEnabled
            self.canStep = canStep
            self.onStep = onStep
            self.onDragChanged = onDragChanged
            self.onDragEnded = onDragEnded
        }

        func attachIfNeeded(from anchor: UIView) {
            // Walk up to the owning UIViewController's root view so pan gestures anywhere on the
            // SwiftUI sub-tab body are observed consistently.
            var responder: UIResponder? = anchor
            var hostVC: UIViewController?
            while let current = responder {
                if let vc = current as? UIViewController {
                    hostVC = vc
                    break
                }
                responder = current.next
            }
            guard let targetView = hostVC?.view, attachedHost !== targetView else { return }
            attachedHost = targetView
            swipeCoordinator = SubTabHorizontalSwipeCoordinator(
                hostView: targetView,
                hitAreaView: anchor,
                isEnabled: { [weak self] in self?.isEnabled ?? false },
                canStep: { [weak self] delta in self?.canStep(delta) ?? false },
                onStep: { [weak self] delta in self?.onStep(delta) },
                onLiveDragChanged: { [weak self] tx, progress in self?.onDragChanged?(tx, progress) },
                onLiveDragEnded: { [weak self] committedDelta in self?.onDragEnded?(committedDelta) }
            )
        }
    }
}

extension View {
    func subTabHorizontalSwipe(
        isEnabled: Bool = true,
        canStep: @escaping (Int) -> Bool,
        onStep: @escaping (Int) -> Void,
        onDragChanged: ((CGFloat, CGFloat) -> Void)? = nil,
        onDragEnded: ((Int?) -> Void)? = nil
    ) -> some View {
        modifier(
            SubTabHorizontalSwipeModifier(
                isEnabled: isEnabled,
                canStep: canStep,
                onStep: onStep,
                onDragChanged: onDragChanged,
                onDragEnded: onDragEnded
            )
        )
    }
}
