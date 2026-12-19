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

        let topInset: CGFloat = shouldAvoidTopSafeAreaForSingleColumn() ? view.safeAreaInsets.top : 0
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

    // MARK: - Top Safe Area Avoidance, Direct-Download Long-Press & External Bookmark Sync

    /// Single source of truth for single-column top safe-area avoidance across initial layout,
    /// post-decode layout, rotation, and spotlight guide estimation (`height / width < 0.99` avoids
    /// near-square aspect jitter between metadata and decoded bitmap dimensions).
    func shouldAvoidTopSafeAreaForSingleColumn() -> Bool {
        if PixAPRuntime.shared.settings.detailArtworkAvoidStatusBar {
            return true
        }
        if let firstRatio = measuredPageRatios[0] {
            return firstRatio < 0.99
        }
        let firstW = detail.pages.first?.width ?? detail.width
        let firstH = detail.pages.first?.height ?? detail.height
        guard firstW > 0, firstH > 0 else { return false }
        return (CGFloat(firstH) / CGFloat(firstW)) < 0.99
    }

    /// Clears the Dynamic Island / top safe area on single-column layouts:
    /// - Landscape illustrations (`height / width < 0.99`) always clear the top safe area;
    /// - Portrait artworks & manga clear the top safe area when `detailArtworkAvoidStatusBar` is enabled.
    // 用户决策：横图默认避让状态栏/灵动岛，竖图默认全屏贴顶保留氛围；开启「图片避让状态栏」后竖图与漫画顶部也避让状态栏。
    func applyTopSafeInsetIfNeeded() {
        guard !isTwoColumnActive else { return }
        let topInset: CGFloat = shouldAvoidTopSafeAreaForSingleColumn() ? view.safeAreaInsets.top : 0
        phoneScrollView.topEdgeEffect.isHidden = topInset <= 0.5
        if topInset > 0.5 {
            phoneScrollView.topEdgeEffect.style = .soft
        }
        if abs(phoneScrollView.contentInset.top - topInset) > 0.5 {
            let wasNearTop = !phoneScrollView.isDragging && !phoneScrollView.isDecelerating
                && phoneScrollView.contentOffset.y <= -phoneScrollView.contentInset.top + 4
            phoneScrollView.contentInset.top = topInset
            phoneScrollView.verticalScrollIndicatorInsets.top = topInset
            if wasNearTop {
                lastPhoneScrollY = -topInset
                phoneScrollView.contentOffset = CGPoint(x: 0, y: -topInset)
            }
        }
    }

    func attachDirectDownloadLongPress(to view: UIView) {
        let lp = UILongPressGestureRecognizer(
            target: self,
            action: #selector(handleMediaPageDirectDownloadLongPress(_:))
        )
        lp.minimumPressDuration = 0.45
        lp.delegate = DirectDownloadLongPressGate.shared
        view.addGestureRecognizer(lp)
    }

    // 用户决策：作品详情页长按某张图，默认呼出原生菜单（保存原图 / 复制原图 / 以图搜图）；
    // 开启「长按作品直接下载」后原长按菜单失效，长按直接下载当前单张图。
    @objc func handleMediaPageDirectDownloadLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              PixAPRuntime.shared.settings.longPressDirectDownload,
              !isBlockingInteractionForMultiPageJumpGuide,
              let targetView = gesture.view,
              !detail.pages.isEmpty else { return }
        let safeIndex = min(max(0, targetView.tag), detail.pages.count - 1)
        PixAPHaptics.impact(.medium)
        performSave(pageIndex: safeIndex)
    }

    func handleExternalBookmarkNotification(_ notification: Notification) {
        guard let event = bookmarkSync.acceptExternalEvent(from: notification) else { return }
        if event.illustId == artworkID, detail.isBookmarked != event.isBookmarked {
            detail.isBookmarked = event.isBookmarked
            updateBookmarkAppearance()
            activeZoomViewer?.syncBookmarkedState(event.isBookmarked)
            onBookmarkChanged(artworkID, event.isBookmarked)
        }
        if var related = detail.related {
            var changed = false
            for idx in related.indices where related[idx].id == event.illustId {
                if related[idx].isBookmarked != event.isBookmarked {
                    related[idx] = related[idx].withBookmarked(event.isBookmarked)
                    changed = true
                }
            }
            if changed {
                detail.related = related
                relatedMasonryView.updateBookmarked(id: event.illustId, bookmarked: event.isBookmarked, animated: false)
                activeRelatedPager?.updateItems(related)
            }
        }
    }

    func presentBookmarkTagEditor() {
        PixAPHaptics.impact(.light)
        BookmarkTagEditorController.present(
            from: self,
            illustId: artworkID,
            initialTags: detail.tags.map(\.name),
            initiallyBookmarked: detail.isBookmarked
        ) { [weak self] bookmarked in
            guard let self else { return }
            self.bookmarkRequestGeneration &+= 1
            self.detail.isBookmarked = bookmarked
            self.updateBookmarkAppearance()
            self.onBookmarkChanged(self.artworkID, bookmarked)
        }
    }

    func animateBookmarkBounce() {
        UIView.animate(springDuration: 0.32, bounce: 0.25) {
            self.bookmarkButton.transform = CGAffineTransform(scaleX: 1.2, y: 1.2)
        } completion: { _ in
            UIView.animate(springDuration: 0.28, bounce: 0.2) {
                self.bookmarkButton.transform = .identity
            }
        }
    }

    func setBookmarked(_ bookmarked: Bool, isPrivate: Bool, showPrivateTip: Bool = false) {
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let previous = detail.isBookmarked
        bookmarkRequestGeneration &+= 1
        let ticket = bookmarkSync.beginLocalRequest(id: artworkID, baseline: previous)
        detail.isBookmarked = bookmarked
        updateBookmarkAppearance()
        activeZoomViewer?.syncBookmarkedState(bookmarked)
        onBookmarkChanged(artworkID, bookmarked)
        if !showPrivateTip {
            PixAPHaptics.notification(.success)
        }
        animateBookmarkBounce()
        let id = artworkID
        let upstreamNotify = onBookmarkChanged
        Task { @MainActor [weak self] in
            let ok = await NativeCoreService.shared.setArtworkBookmarked(
                id: id,
                bookmarked: bookmarked,
                isPrivate: isPrivate,
                expectedScope: requestScope
            )
            let confirmed: Bool? = ok ? bookmarked : nil
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
            guard let self else {
                if confirmed == nil {
                    let rollback = IllustBookmarkSyncCoordinator.shared.confirmedState(for: id) ?? ticket.baseline
                    upstreamNotify(id, rollback)
                    IllustBookmarkSyncCoordinator.shared.postRollback(illustId: id, isBookmarked: rollback, scopeEpoch: requestScope.epoch)
                }
                return
            }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if self.detail.isBookmarked != decision.targetState {
                    self.detail.isBookmarked = decision.targetState
                    self.updateBookmarkAppearance()
                    self.activeZoomViewer?.syncBookmarkedState(decision.targetState)
                    self.onBookmarkChanged(self.artworkID, decision.targetState)
                }
                if showPrivateTip && isPrivate && decision.targetState {
                    PrivateBookmarkFeedback.showPrivateBookmarkedTip()
                }
            } else {
                self.detail.isBookmarked = decision.targetState
                self.updateBookmarkAppearance()
                self.activeZoomViewer?.syncBookmarkedState(decision.targetState)
                self.onBookmarkChanged(self.artworkID, decision.targetState)
                PixAPHaptics.notification(.error)
                NativeHUD.showError(self.l10n("failed", fallback: "失败"))
            }
        }
    }

    @discardableResult
    func toggleBookmark(
        forcePrivate: Bool? = nil,
        onResult: ((Bool) -> Void)? = nil
    ) -> Bool {
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let previous = detail.isBookmarked
        let optimistic = !previous
        let verifiedCurrent: Bool? = didCompleteDetailFetch ? previous : nil
        bookmarkRequestGeneration &+= 1
        let ticket = bookmarkSync.beginLocalRequest(id: artworkID, baseline: previous)
        detail.isBookmarked = optimistic
        updateBookmarkAppearance()
        onBookmarkChanged(artworkID, optimistic)
        PixAPHaptics.notification(.success)
        animateBookmarkBounce()
        let id = artworkID
        let upstreamNotify = onBookmarkChanged
        Task { @MainActor [weak self] in
            let confirmed = await NativeCoreService.shared.toggleArtworkBookmark(
                id: id,
                currentlyBookmarked: verifiedCurrent,
                forcePrivate: forcePrivate,
                expectedScope: requestScope
            )
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
            guard let self else {
                if confirmed == nil {
                    let rollback = IllustBookmarkSyncCoordinator.shared.confirmedState(for: id) ?? ticket.baseline
                    upstreamNotify(id, rollback)
                    IllustBookmarkSyncCoordinator.shared.postRollback(illustId: id, isBookmarked: rollback, scopeEpoch: requestScope.epoch)
                }
                return
            }
            let decision = self.bookmarkSync.finishLocalRequest(ticket, confirmed: confirmed)
            guard decision.shouldApply else { return }
            if !decision.showError {
                if self.detail.isBookmarked != decision.targetState {
                    self.detail.isBookmarked = decision.targetState
                    self.updateBookmarkAppearance()
                    self.onBookmarkChanged(self.artworkID, decision.targetState)
                }
                onResult?(decision.targetState)
            } else {
                self.detail.isBookmarked = decision.targetState
                self.updateBookmarkAppearance()
                self.onBookmarkChanged(self.artworkID, decision.targetState)
                onResult?(decision.targetState)
                PixAPHaptics.notification(.error)
                NativeHUD.showError(self.l10n("failed", fallback: "失败"))
            }
        }
        return optimistic
    }
}
