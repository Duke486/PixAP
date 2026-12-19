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

    private var didConsumeCurrentGesture = false
    private nonisolated(unsafe) var panGesture: UIPanGestureRecognizer?

    init(
        hostView: UIView,
        hitAreaView: UIView? = nil,
        isEnabled: @escaping () -> Bool = { true },
        canStep: @escaping (_ delta: Int) -> Bool,
        onStep: @escaping (_ delta: Int) -> Void
    ) {
        self.hostView = hostView
        self.hitAreaView = hitAreaView
        self.isEnabled = isEnabled
        self.canStep = canStep
        self.onStep = onStep
        super.init()
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = self
        self.panGesture = pan
        hostView.addGestureRecognizer(pan)
    }

    func detach() {
        if let pan = panGesture, let view = pan.view {
            view.removeGestureRecognizer(pan)
        }
        panGesture = nil
        hostView = nil
        hitAreaView = nil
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
            if current is LiquidGlassSegmentedControl || current is UISlider || current is UITextInput {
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
        switch pan.state {
        case .began:
            didConsumeCurrentGesture = false
        case .ended:
            guard !didConsumeCurrentGesture, isEnabled() else { return }
            let translation = pan.translation(in: hostView)
            let velocity = pan.velocity(in: hostView)
            let absDx = abs(translation.x)
            let absDy = abs(translation.y)
            guard absDx > absDy * 1.15 else { return }

            let passedDistance = absDx >= Self.commitTranslationThreshold
            let passedVelocity = abs(velocity.x) >= Self.commitVelocityThreshold && absDx >= 18
            guard passedDistance || passedVelocity else { return }

            let delta = translation.x < 0 ? 1 : -1
            guard canStep(delta) else { return }
            didConsumeCurrentGesture = true
            PixAPHaptics.selection()
            onStep(delta)
        case .cancelled, .failed:
            didConsumeCurrentGesture = false
        default:
            break
        }
    }
}

/// Lightweight SwiftUI overlay bridge attaching `SubTabHorizontalSwipeCoordinator` to a SwiftUI
/// multi-tab container (e.g., `NovelHubView`) without interfering with ScrollView vertical scrolling.
struct SubTabHorizontalSwipeModifier: ViewModifier {
    let isEnabled: Bool
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void

    func body(content: Content) -> some View {
        content.background(
            SubTabSwipeHostRepresentable(
                isEnabled: isEnabled,
                canStep: canStep,
                onStep: onStep
            )
            .allowsHitTesting(false)
        )
    }
}

private struct SubTabSwipeHostRepresentable: UIViewRepresentable {
    let isEnabled: Bool
    let canStep: (Int) -> Bool
    let onStep: (Int) -> Void

    func makeCoordinator() -> Holder {
        Holder(isEnabled: isEnabled, canStep: canStep, onStep: onStep)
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
        private weak var attachedHost: UIView?
        private var swipeCoordinator: SubTabHorizontalSwipeCoordinator?

        init(isEnabled: Bool, canStep: @escaping (Int) -> Bool, onStep: @escaping (Int) -> Void) {
            self.isEnabled = isEnabled
            self.canStep = canStep
            self.onStep = onStep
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
                onStep: { [weak self] delta in self?.onStep(delta) }
            )
        }
    }
}

extension View {
    func subTabHorizontalSwipe(
        isEnabled: Bool = true,
        canStep: @escaping (Int) -> Bool,
        onStep: @escaping (Int) -> Void
    ) -> some View {
        modifier(SubTabHorizontalSwipeModifier(isEnabled: isEnabled, canStep: canStep, onStep: onStep))
    }
}
