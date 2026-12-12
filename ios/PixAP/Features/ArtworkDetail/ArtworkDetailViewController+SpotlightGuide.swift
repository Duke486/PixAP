import PixAPCore
import UIKit

// MARK: - Multi-Page (>3 Pages) Quick-Jump Spotlight Guide

extension ArtworkDetailViewController {
    var effectivePageCount: Int {
        max(detail.pages.count, detail.expectedPageCount ?? 1, initialCard.pageCount)
    }

    private var isEligibleForMultiPageJumpGuide: Bool {
        !PixAPRuntime.shared.settings.didShowMultiPageJumpGuide
            && !isTwoColumnActive
            && effectivePageCount > 3
    }

    /// Estimates whether the multi-page media stack extends below one viewport so that
    /// short wide multi-page strips (where the caption is already visible without scrolling)
    /// never trigger a spurious 1.2s scroll lock or spotlight guide.
    func estimatedMultiPageMediaHeightExceedsViewport() -> Bool {
        let containerSize = resolvedContainerSize()
        let viewportW = phoneScrollView.bounds.width > 20 ? phoneScrollView.bounds.width : containerSize.width
        let viewportH = phoneScrollView.bounds.height > 20 ? phoneScrollView.bounds.height : containerSize.height
        guard viewportW > 20, viewportH > 100 else { return true }

        if didCompleteDetailFetch && mediaStack.bounds.height > 20 && infoGlassCard.bounds.height > 1 && view.bounds.height > 100 {
            let infoTopInView = infoGlassCard.convert(CGPoint.zero, to: view).y
            return infoTopInView > view.bounds.height - 44
        }

        let pages = detail.pages
        var estimatedMediaH: CGFloat = 0
        if pages.count > 1 {
            for (idx, page) in pages.enumerated() {
                estimatedMediaH += viewportW * resolvedRatioForPage(at: idx, page: page)
            }
        } else if let first = pages.first {
            estimatedMediaH = CGFloat(effectivePageCount) * viewportW * resolvedRatioForPage(at: 0, page: first)
        } else {
            let ratio = min(max(CGFloat(max(detail.height, 1)) / CGFloat(max(detail.width, 1)), 0.22), 5.0)
            estimatedMediaH = CGFloat(effectivePageCount) * viewportW * ratio
        }

        let firstRatio: CGFloat = pages.first.map { resolvedRatioForPage(at: 0, page: $0) } ?? 1.0
        let topInset: CGFloat = firstRatio < 0.99 ? view.safeAreaInsets.top : 0
        let estimatedInfoTop = topInset + estimatedMediaH - 30
        return estimatedInfoTop > viewportH - 44
    }

    private func setScrollLockedForMultiPageGuide(_ locked: Bool) {
        guard scrollLockedForMultiPageGuide != locked else { return }
        scrollLockedForMultiPageGuide = locked
        phoneScrollView.isScrollEnabled = !locked
        if !locked {
            scrollUnlockSafetyWorkItem?.cancel()
            scrollUnlockSafetyWorkItem = nil
        }
        onMultiPageJumpGuideVisibilityChanged?(isBlockingInteractionForMultiPageJumpGuide)
    }

    private var activePresentedModal: UIViewController? {
        presentedViewController
            ?? parent?.presentedViewController
            ?? parent?.parent?.presentedViewController
            ?? navigationController?.presentedViewController
    }

    var hasActiveModalPresentation: Bool {
        activePresentedModal != nil
    }

    /// Prevents a fast user from scrolling away from the top of a >3-page artwork before the
    /// one-time spotlight guide appears (which would flip the top-right jump button into "to top").
    func lockTopScrollBeforeMultiPageGuideIfNeeded() {
        guard isEligibleForMultiPageJumpGuide,
              multiPageJumpGuideView == nil,
              !hasActiveModalPresentation,
              estimatedMultiPageMediaHeightExceedsViewport() else {
            releaseScrollLockIfMultiPageGuideUnavailable()
            return
        }
        let atTop = phoneScrollView.contentOffset.y <= -phoneScrollView.contentInset.top + 8
        guard atTop else { return }
        setScrollLockedForMultiPageGuide(true)

        // Safety valve: never keep scrolling locked indefinitely if full detail fetch stalls offline.
        scrollUnlockSafetyWorkItem?.cancel()
        let safety = DispatchWorkItem { [weak self] in
            guard let self, self.multiPageJumpGuideView == nil else { return }
            self.setScrollLockedForMultiPageGuide(false)
        }
        scrollUnlockSafetyWorkItem = safety
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: safety)
    }

    func releaseScrollLockIfMultiPageGuideUnavailable() {
        if multiPageJumpGuideView == nil {
            setScrollLockedForMultiPageGuide(false)
        }
    }

    func recheckMultiPageJumpGuideAfterModalDismissal() {
        guard !hasActiveModalPresentation, isViewCurrentlyVisible else { return }
        let shouldRecheck = pendingMultiPageGuideRecheckAfterModal
            || (multiPageJumpGuideView == nil && isEligibleForMultiPageJumpGuide)
        guard shouldRecheck else { return }
        pendingMultiPageGuideRecheckAfterModal = false
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  !self.hasActiveModalPresentation,
                  self.isViewCurrentlyVisible else { return }
            self.view.layoutIfNeeded()
            self.updateJumpButtonState(animated: false)
            self.presentMultiPageJumpGuideIfNeeded()
        }
    }

    private func spotlightCenterInView() -> CGPoint {
        jumpButton.convert(CGPoint(x: jumpButton.bounds.midX, y: jumpButton.bounds.midY), to: view)
    }

    func presentMultiPageJumpGuideIfNeeded() {
        guard isViewCurrentlyVisible,
              multiPageJumpGuideView == nil,
              view.window != nil else { return }

        // Never mount the spotlight coach mark behind an active sheet/overFullScreen/alert modal.
        guard !hasActiveModalPresentation else {
            pendingMultiPageGuideRecheckAfterModal = true
            releaseScrollLockIfMultiPageGuideUnavailable()
            if let modal = activePresentedModal,
               modal.isBeingDismissed,
               let tc = modal.transitionCoordinator {
                tc.animate(alongsideTransition: nil) { [weak self] _ in
                    self?.recheckMultiPageJumpGuideAfterModalDismissal()
                }
            }
            return
        }

        guard isEligibleForMultiPageJumpGuide,
              estimatedMultiPageMediaHeightExceedsViewport() else {
            releaseScrollLockIfMultiPageGuideUnavailable()
            return
        }

        // Wait briefly for `fetchFullDetail()` if initial placeholder had only 1 short page.
        guard jumpButtonMode == .toInfo, !jumpButton.isHidden, jumpButton.bounds.width > 1 else {
            if didCompleteDetailFetch {
                releaseScrollLockIfMultiPageGuideUnavailable()
            }
            return
        }

        // Cancel safety timer once the guide itself is presented and dismissible by the user.
        pendingMultiPageGuideRecheckAfterModal = false
        scrollUnlockSafetyWorkItem?.cancel()
        scrollUnlockSafetyWorkItem = nil
        setScrollLockedForMultiPageGuide(true)

        let guide = MultiPageJumpCoachMarkView(
            title: l10n("multi_page_jump_guide_title", fallback: "直达作品简介"),
            message: l10n(
                "multi_page_jump_guide_message",
                fallback: "多图作品在顶部时，点击右上角下翻按钮即可一键直达作品简介与相关推荐。"
            ),
            acknowledgeTitle: l10n("got_it", fallback: "我知道了"),
            spotlightLabel: l10n("artwork_info", fallback: "作品简介")
        )
        guide.frame = view.bounds
        guide.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        guide.updateSpotlight(center: spotlightCenterInView())
        guide.onAcknowledge = { [weak self] in
            self?.dismissMultiPageJumpGuide(markSeen: true, triggerJump: false)
        }
        guide.onTapSpotlight = { [weak self] in
            self?.dismissMultiPageJumpGuide(markSeen: true, triggerJump: true)
        }
        view.addSubview(guide)
        view.bringSubviewToFront(guide)
        multiPageJumpGuideView = guide
        onMultiPageJumpGuideVisibilityChanged?(true)
        guide.presentAnimated()
    }

    func syncMultiPageJumpGuideLayout() {
        guard let guide = multiPageJumpGuideView else { return }
        let scrolledAway = phoneScrollView.contentOffset.y > -phoneScrollView.contentInset.top + 16
        let confirmedTooShort = didCompleteDetailFetch
            && view.bounds.height > 100
            && mediaStack.bounds.height > 20
            && !estimatedMultiPageMediaHeightExceedsViewport()
        if isTwoColumnActive || scrolledAway || confirmedTooShort {
            dismissMultiPageJumpGuide(markSeen: false, triggerJump: false)
            return
        }
        if jumpButton.bounds.width > 1 && jumpButton.bounds.height > 1 {
            guide.updateSpotlight(center: spotlightCenterInView())
        }
    }

    func dismissMultiPageJumpGuide(markSeen: Bool, triggerJump: Bool) {
        if markSeen {
            PixAPRuntime.shared.settings.didShowMultiPageJumpGuide = true
        }
        let wasShowing = multiPageJumpGuideView != nil
        let guide = multiPageJumpGuideView
        multiPageJumpGuideView = nil
        setScrollLockedForMultiPageGuide(false)
        if wasShowing {
            onMultiPageJumpGuideVisibilityChanged?(false)
        }
        guide?.dismissAnimated {}
        if triggerJump {
            performQuickJump(emitHaptic: false)
        }
    }

    func tearDownMultiPageJumpGuideWithoutMarkingSeen() {
        scrollUnlockSafetyWorkItem?.cancel()
        scrollUnlockSafetyWorkItem = nil
        let wasShowing = multiPageJumpGuideView != nil
        if let guide = multiPageJumpGuideView {
            multiPageJumpGuideView = nil
            guide.removeFromSuperview()
        }
        setScrollLockedForMultiPageGuide(false)
        if wasShowing {
            onMultiPageJumpGuideVisibilityChanged?(false)
        }
    }
}
