#if targetEnvironment(macCatalyst)
import QuartzCore
import UIKit

/// Stores Mac Catalyst desktop controls and scroll-wheel interaction state for `ArtworkZoomViewController`.
@MainActor
final class MacZoomDesktopState {
    let zoomControlBar = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    let zoomOutButton = UIButton(type: .system)
    let zoomSlider = UISlider()
    let zoomInButton = UIButton(type: .system)
    let leftPageButton = UIButton(type: .system)
    let rightPageButton = UIButton(type: .system)
    var scrollWheelGesture: UIPanGestureRecognizer?
    var isScrubbingZoomSlider = false
    var wheelPageAccumulator: CGFloat = 0
    var lastWheelPageTurnAt: CFTimeInterval = 0
    var wheelTurnedInCurrentGesture = false
}

// MARK: - ArtworkZoomViewController Mac Desktop Controls & Mouse Wheel

extension ArtworkZoomViewController {
    // 用户决策：Mac 端大图查看器左上角提供一体化「缩小 - 滑块 - 放大」液态玻璃缩放条，
    // 鼠标滚轮直接切换上一张/下一张，`⌘ Command + 滚轮`（同时兼容 `⌃ Control + 滚轮`）以鼠标位置为锚点平滑缩放。
    func buildMacDesktopControls() {
        let state = macDesktopState

        // Unified single-layer Liquid Glass zoom capsule: [ 缩小 − 滑块 − 放大 ]
        let zoomBar = state.zoomControlBar
        zoomBar.translatesAutoresizingMaskIntoConstraints = false
        zoomBar.overrideUserInterfaceStyle = .dark
        zoomBar.cornerConfiguration = .capsule()
        topBar.addSubview(zoomBar)

        func configureInlineZoomButton(
            _ button: UIButton,
            symbol: String,
            label: String,
            action: Selector
        ) {
            button.preferredBehavioralStyle = .pad
            var cfg = UIButton.Configuration.plain()
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
            )
            cfg.baseForegroundColor = .white
            cfg.contentInsets = .zero
            button.configuration = cfg
            button.applyLiquidGlassButtonStyle()
            button.isPointerInteractionEnabled = true
            button.translatesAutoresizingMaskIntoConstraints = false
            button.addTarget(self, action: action, for: .touchUpInside)
            button.accessibilityLabel = label
        }

        configureInlineZoomButton(
            state.zoomOutButton,
            symbol: "minus.magnifyingglass",
            label: l10n("zoom_out", fallback: "缩小"),
            action: #selector(handleMacZoomOut)
        )
        configureInlineZoomButton(
            state.zoomInButton,
            symbol: "plus.magnifyingglass",
            label: l10n("zoom_in", fallback: "放大"),
            action: #selector(handleMacZoomIn)
        )

        let slider = state.zoomSlider
        // CRITICAL on Mac Catalyst ("Optimize for Mac"): must set `.pad` before tint colors to avoid
        // UIKit throwing `_throwForUnsupportedNonMacIdiomBehaviorWithReason:`.
        slider.preferredBehavioralStyle = .pad
        slider.translatesAutoresizingMaskIntoConstraints = false
        slider.minimumValue = 1.0
        slider.maximumValue = 4.0
        slider.value = 1.0
        slider.isContinuous = true
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.28)
        slider.accessibilityLabel = l10n("zoom_in", fallback: "缩放比例")
        slider.addTarget(self, action: #selector(handleMacZoomSliderTouchDown), for: .touchDown)
        slider.addTarget(self, action: #selector(handleMacZoomSliderChanged(_:)), for: .valueChanged)
        slider.addTarget(
            self,
            action: #selector(handleMacZoomSliderTouchUp(_:)),
            for: [.touchUpInside, .touchUpOutside, .touchCancel]
        )

        let zoomStack = UIStackView(arrangedSubviews: [state.zoomOutButton, slider, state.zoomInButton])
        zoomStack.axis = .horizontal
        zoomStack.alignment = .center
        zoomStack.spacing = 6
        zoomStack.translatesAutoresizingMaskIntoConstraints = false
        zoomBar.contentView.addSubview(zoomStack)

        func configureSideGlassButton(
            _ button: UIButton,
            symbol: String,
            label: String,
            action: Selector
        ) {
            button.preferredBehavioralStyle = .pad
            var cfg = UIButton.Configuration.glass()
            cfg.cornerStyle = .capsule
            cfg.image = UIImage(
                systemName: symbol,
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            )
            cfg.baseForegroundColor = .white
            cfg.contentInsets = .zero
            button.configuration = cfg
            button.applyLiquidGlassButtonStyle()
            button.isPointerInteractionEnabled = true
            button.translatesAutoresizingMaskIntoConstraints = false
            button.addTarget(self, action: action, for: .touchUpInside)
            button.accessibilityLabel = label
        }

        configureSideGlassButton(
            state.leftPageButton,
            symbol: "chevron.left",
            label: l10n("previous_page", fallback: "上一页"),
            action: #selector(handleLeftArrowKey)
        )
        configureSideGlassButton(
            state.rightPageButton,
            symbol: "chevron.right",
            label: l10n("next_page", fallback: "下一页"),
            action: #selector(handleRightArrowKey)
        )
        view.addSubview(state.leftPageButton)
        view.addSubview(state.rightPageButton)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            zoomBar.leadingAnchor.constraint(equalTo: closeButton.trailingAnchor, constant: 10),
            zoomBar.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            zoomBar.heightAnchor.constraint(equalToConstant: 38),

            zoomStack.leadingAnchor.constraint(equalTo: zoomBar.contentView.leadingAnchor, constant: 8),
            zoomStack.trailingAnchor.constraint(equalTo: zoomBar.contentView.trailingAnchor, constant: -8),
            zoomStack.topAnchor.constraint(equalTo: zoomBar.contentView.topAnchor),
            zoomStack.bottomAnchor.constraint(equalTo: zoomBar.contentView.bottomAnchor),

            state.zoomOutButton.widthAnchor.constraint(equalToConstant: 28),
            state.zoomOutButton.heightAnchor.constraint(equalToConstant: 28),

            slider.widthAnchor.constraint(equalToConstant: 108),

            state.zoomInButton.widthAnchor.constraint(equalToConstant: 28),
            state.zoomInButton.heightAnchor.constraint(equalToConstant: 28),

            state.leftPageButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 18),
            state.leftPageButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            state.leftPageButton.widthAnchor.constraint(equalToConstant: 44),
            state.leftPageButton.heightAnchor.constraint(equalToConstant: 44),

            state.rightPageButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -18),
            state.rightPageButton.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            state.rightPageButton.widthAnchor.constraint(equalToConstant: 44),
            state.rightPageButton.heightAnchor.constraint(equalToConstant: 44),
        ])

        // Prevent UIPageViewController's internal scroll view from competing with the desktop scroll wheel.
        pageScrollView?.panGestureRecognizer.allowedScrollTypesMask = []

        let wheelPan = UIPanGestureRecognizer(target: self, action: #selector(handleMacScrollWheel(_:)))
        wheelPan.allowedScrollTypesMask = .all
        wheelPan.allowedTouchTypes = []
        wheelPan.cancelsTouchesInView = false
        wheelPan.delegate = self
        view.addGestureRecognizer(wheelPan)
        state.scrollWheelGesture = wheelPan

        updateMacPageArrowVisibility()
        syncMacZoomControlFromCurrentPage()
    }

    func updateMacPageArrowVisibility() {
        let multi = pages.count > 1
        let hasLeft = multi && (isMangaRTL ? (currentIndex < pages.count - 1) : (currentIndex > 0))
        let hasRight = multi && (isMangaRTL ? (currentIndex > 0) : (currentIndex < pages.count - 1))
        macDesktopState.leftPageButton.isHidden = !hasLeft
        macDesktopState.rightPageButton.isHidden = !hasRight
    }

    func syncMacZoomControlFromCurrentPage() {
        guard let page = currentPageController else {
            syncMacZoomControl(scale: 1.0, maxScale: 4.0)
            return
        }
        syncMacZoomControl(scale: page.desktopCurrentZoomScale, maxScale: page.desktopMaximumZoomScale)
    }

    func syncMacZoomControl(scale: CGFloat, maxScale: CGFloat) {
        let state = macDesktopState
        let resolvedMax = max(4.0, maxScale)
        let clampedScale = min(resolvedMax, max(1.0, scale))
        if abs(CGFloat(state.zoomSlider.maximumValue) - resolvedMax) > 0.01 {
            state.zoomSlider.maximumValue = Float(resolvedMax)
        }
        if !state.isScrubbingZoomSlider {
            state.zoomSlider.value = Float(clampedScale)
        }
        let canZoomOut = clampedScale > 1.02
        let canZoomIn = clampedScale < resolvedMax - 0.02
        state.zoomOutButton.isEnabled = canZoomOut
        state.zoomOutButton.alpha = canZoomOut ? 1.0 : 0.42
        state.zoomInButton.isEnabled = canZoomIn
        state.zoomInButton.alpha = canZoomIn ? 1.0 : 0.42
    }

    @objc private func handleMacZoomIn() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        currentPageController?.stepDesktopZoom(factor: 1.35)
    }

    @objc private func handleMacZoomOut() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        currentPageController?.stepDesktopZoom(factor: 1.0 / 1.35)
    }

    @objc private func handleMacZoomSliderTouchDown() {
        macDesktopState.isScrubbingZoomSlider = true
    }

    @objc private func handleMacZoomSliderChanged(_ slider: UISlider) {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        let target = CGFloat(slider.value)
        currentPageController?.setDesktopZoomScale(target, animated: false)
        syncMacZoomControl(scale: target, maxScale: CGFloat(slider.maximumValue))
    }

    @objc private func handleMacZoomSliderTouchUp(_ slider: UISlider) {
        macDesktopState.isScrubbingZoomSlider = false
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        if slider.value <= 1.05 {
            currentPageController?.setDesktopZoomScale(1.0, animated: true)
        }
        syncMacZoomControlFromCurrentPage()
    }

    @objc private func handleMacScrollWheel(_ gesture: UIPanGestureRecognizer) {
        guard !isBlockingInteractionForComicTranslationGuide,
              !macDesktopState.isScrubbingZoomSlider else {
            return
        }
        let state = macDesktopState
        let delta = gesture.translation(in: view)
        gesture.setTranslation(.zero, in: view)

        if !gesture.modifierFlags.intersection([.command, .control]).isEmpty {
            state.wheelPageAccumulator = 0
            state.wheelTurnedInCurrentGesture = false
            switch gesture.state {
            case .began, .changed:
                let primaryDelta = abs(delta.y) >= abs(delta.x) ? delta.y : delta.x
                guard abs(primaryDelta) > 0.01 else { return }
                let factor = min(1.38, max(0.72, exp(primaryDelta * 0.0085)))
                currentPageController?.applyDesktopWheelZoom(
                    factor: factor,
                    anchorInWindow: gesture.location(in: nil)
                )
            case .ended, .cancelled, .failed:
                if let page = currentPageController, page.desktopCurrentZoomScale <= 1.035 {
                    page.setDesktopZoomScale(1.0, animated: true)
                }
            default:
                break
            }
            return
        }

        // Plain mouse wheel without Ctrl: previous / next artwork page.
        guard pages.count > 1 else {
            state.wheelPageAccumulator = 0
            state.wheelTurnedInCurrentGesture = false
            return
        }
        let now = CACurrentMediaTime()
        switch gesture.state {
        case .began, .changed:
            guard abs(delta.y) > 0.01 else { return }
            if (state.wheelPageAccumulator > 0 && delta.y < 0) || (state.wheelPageAccumulator < 0 && delta.y > 0) {
                state.wheelPageAccumulator = 0
            }
            state.wheelPageAccumulator += delta.y
            if abs(state.wheelPageAccumulator) >= 18, (now - state.lastWheelPageTurnAt) >= 0.22 {
                // In UIKit scroll translation, negative Y corresponds to scrolling down (next page).
                let step = state.wheelPageAccumulator < 0 ? 1 : -1
                navigateMacWheelPage(step: step)
                state.wheelPageAccumulator = 0
                state.lastWheelPageTurnAt = now
                state.wheelTurnedInCurrentGesture = true
            }
        case .ended:
            if !state.wheelTurnedInCurrentGesture,
               abs(state.wheelPageAccumulator) >= 2.5,
               (now - state.lastWheelPageTurnAt) >= 0.16 {
                let step = state.wheelPageAccumulator < 0 ? 1 : -1
                navigateMacWheelPage(step: step)
                state.lastWheelPageTurnAt = now
            }
            state.wheelPageAccumulator = 0
            state.wheelTurnedInCurrentGesture = false
        case .cancelled, .failed:
            state.wheelPageAccumulator = 0
            state.wheelTurnedInCurrentGesture = false
        default:
            break
        }
    }

    private func navigateMacWheelPage(step: Int) {
        let targetIndex = currentIndex + step
        guard pages.indices.contains(targetIndex),
              let targetVC = makePageController(at: targetIndex) else {
            return
        }
        let direction: UIPageViewController.NavigationDirection
        if step > 0 {
            direction = isMangaRTL ? .reverse : .forward
        } else {
            direction = isMangaRTL ? .forward : .reverse
        }
        currentPageController?.cancelPendingLoads()
        currentPageController?.resetZoomToMinimum()
        currentIndex = targetIndex
        pageVC.setViewControllers([targetVC], direction: direction, animated: !UIAccessibility.isReduceMotionEnabled)
        syncPageScrollEnabledForCurrentZoom()
        updatePageIndicator()
        handleDidMoveToPage(pageChanged: true)
        syncMacZoomControlFromCurrentPage()
    }
}

// MARK: - ZoomableImagePageController Desktop Zoom Helpers

extension ZoomableImagePageController {
    var desktopCurrentZoomScale: CGFloat {
        isViewLoaded ? scrollView.zoomScale : 1.0
    }

    var desktopMaximumZoomScale: CGFloat {
        guard isViewLoaded else { return 4.0 }
        return max(4.0, currentCoverScale * 2.4)
    }

    func stepDesktopZoom(factor: CGFloat) {
        guard isViewLoaded, scrollView.bounds.width > 10, scrollView.bounds.height > 10 else { return }
        let maxScale = desktopMaximumZoomScale
        scrollView.maximumZoomScale = maxScale
        let rawTarget = scrollView.zoomScale * factor
        let targetScale: CGFloat
        if factor < 1.0 && rawTarget <= 1.08 {
            targetScale = scrollView.minimumZoomScale
        } else {
            targetScale = min(maxScale, max(scrollView.minimumZoomScale, rawTarget))
        }
        setDesktopZoomScale(targetScale, animated: true)
    }

    func setDesktopZoomScale(_ requestedScale: CGFloat, animated: Bool) {
        guard isViewLoaded, scrollView.bounds.width > 10, scrollView.bounds.height > 10 else { return }
        let boundsSize = scrollView.bounds.size
        let maxScale = desktopMaximumZoomScale
        scrollView.maximumZoomScale = maxScale
        let targetScale = min(maxScale, max(scrollView.minimumZoomScale, requestedScale))

        let viewportCenterInScroll = CGPoint(
            x: scrollView.contentOffset.x + boundsSize.width * 0.5,
            y: scrollView.contentOffset.y + boundsSize.height * 0.5
        )
        let anchorInImage = imageView.convert(viewportCenterInScroll, from: scrollView)

        if targetScale > scrollView.minimumZoomScale + 0.06 {
            upgradeToFullResolutionIfNeeded()
        }

        let apply: () -> Void = {
            self.scrollView.zoomScale = targetScale
            if targetScale <= self.scrollView.minimumZoomScale + 0.001 {
                if self.needsLayoutToFitOnZoomReset {
                    self.applyPendingLayoutToFitOnZoomReset()
                } else {
                    self.centerImage()
                    self.scrollView.contentOffset = .zero
                }
            } else {
                self.centerImage()
                let newAnchorX = self.imageView.frame.origin.x + anchorInImage.x * targetScale
                let newAnchorY = self.imageView.frame.origin.y + anchorInImage.y * targetScale
                let maxOffsetX = max(0, self.scrollView.contentSize.width - boundsSize.width)
                let maxOffsetY = max(0, self.scrollView.contentSize.height - boundsSize.height)
                self.scrollView.contentOffset = CGPoint(
                    x: min(max(0, newAnchorX - boundsSize.width * 0.5), maxOffsetX),
                    y: min(max(0, newAnchorY - boundsSize.height * 0.5), maxOffsetY)
                )
            }
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(springDuration: 0.24, bounce: 0.04, animations: apply)
        } else {
            apply()
        }
        syncZoomAndPagingState()
    }

    func applyDesktopWheelZoom(factor: CGFloat, anchorInWindow: CGPoint) {
        guard isViewLoaded, scrollView.bounds.width > 10, scrollView.bounds.height > 10 else { return }
        let boundsSize = scrollView.bounds.size
        let maxScale = desktopMaximumZoomScale
        scrollView.maximumZoomScale = maxScale
        let targetScale = min(maxScale, max(scrollView.minimumZoomScale, scrollView.zoomScale * factor))
        guard abs(targetScale - scrollView.zoomScale) > 0.0005 else {
            syncZoomAndPagingState()
            return
        }

        let cursorInViewport = view.convert(anchorInWindow, from: nil)
        let anchorInImage = imageView.convert(anchorInWindow, from: nil)

        if targetScale > scrollView.minimumZoomScale + 0.06 {
            upgradeToFullResolutionIfNeeded()
        }

        scrollView.zoomScale = targetScale
        if targetScale <= scrollView.minimumZoomScale + 0.001 {
            if needsLayoutToFitOnZoomReset {
                applyPendingLayoutToFitOnZoomReset()
            } else {
                centerImage()
                scrollView.contentOffset = .zero
            }
        } else {
            centerImage()
            let newAnchorX = imageView.frame.origin.x + anchorInImage.x * targetScale
            let newAnchorY = imageView.frame.origin.y + anchorInImage.y * targetScale
            let maxOffsetX = max(0, scrollView.contentSize.width - boundsSize.width)
            let maxOffsetY = max(0, scrollView.contentSize.height - boundsSize.height)
            scrollView.contentOffset = CGPoint(
                x: min(max(0, newAnchorX - cursorInViewport.x), maxOffsetX),
                y: min(max(0, newAnchorY - cursorInViewport.y), maxOffsetY)
            )
        }
        syncZoomAndPagingState()
    }

    func installMacDragPanGesture() {
        scrollView.panGestureRecognizer.allowedScrollTypesMask = []
        let macDragPan = UIPanGestureRecognizer(target: self, action: #selector(handleMacDragPan(_:)))
        macDragPan.maximumNumberOfTouches = 1
        macDragPan.allowedScrollTypesMask = []
        macDragPan.delegate = self
        scrollView.addGestureRecognizer(macDragPan)
        macDragPanGesture = macDragPan
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        if gestureRecognizer === macDragPanGesture, event.buttonMask.contains(.secondary) {
            return false
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === macDragPanGesture {
            return !isInteractionLockedForGuide && !isAtMinimumZoom
        }
        return true
    }

    func macResolvedUnzoomedBounds() -> CGSize {
        if view.bounds.width > 20 {
            return view.bounds.size
        }
        if let winSize = view.window?.bounds.size, winSize.width > 20 {
            return winSize
        }
        if let macSize = PixAPPlatformCapabilities.macPreferredWindowSize(for: self), macSize.width > 20 {
            return macSize
        }
        return CGSize(width: 1200, height: 840)
    }

    @objc func handleMacDragPan(_ gesture: UIPanGestureRecognizer) {
        guard !isInteractionLockedForGuide, !isAtMinimumZoom else { return }
        switch gesture.state {
        case .began:
            macDragInitialOffset = scrollView.contentOffset
        case .changed:
            let translation = gesture.translation(in: view)
            let maxOffsetX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
            let maxOffsetY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
            let nextX = min(max(0, macDragInitialOffset.x - translation.x), maxOffsetX)
            let nextY = min(max(0, macDragInitialOffset.y - translation.y), maxOffsetY)
            scrollView.setContentOffset(CGPoint(x: nextX, y: nextY), animated: false)
        case .ended, .cancelled, .failed:
            onInteractiveGestureEnded?()
        default:
            break
        }
    }

    func resetZoomAnimated() {
        setDesktopZoomScale(scrollView.minimumZoomScale, animated: true)
    }
}

extension ArtworkZoomViewController {
    func appendMacKeyCommands(into commands: inout [UIKeyCommand]) {
        commands.append(contentsOf: [
            UIKeyCommand(
                title: l10n("zoom_in", fallback: "放大"),
                action: #selector(handleMacZoomInKeyCommand),
                input: "=",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: "",
                action: #selector(handleMacZoomInKeyCommand),
                input: "+",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: l10n("zoom_out", fallback: "缩小"),
                action: #selector(handleMacZoomOutKeyCommand),
                input: "-",
                modifierFlags: .command
            ),
            UIKeyCommand(
                title: l10n("reset_zoom", fallback: "重置缩放"),
                action: #selector(handleMacZoomResetKeyCommand),
                input: "0",
                modifierFlags: .command
            ),
        ])
        if isUgoira {
            commands.append(
                UIKeyCommand(
                    title: l10n("play_pause", fallback: "播放或暂停"),
                    action: #selector(handleUgoiraTogglePlay),
                    input: " ",
                    modifierFlags: []
                )
            )
        }
    }

    func configureMacBookmarkContextMenu() {
        if callbacks.onPrivateBookmark != nil {
            bookmarkButton.showsMenuAsPrimaryAction = false
            bookmarkButton.menu = UIMenu(title: "", children: [
                UIAction(
                    title: l10n("private_bookmark", fallback: "私密收藏"),
                    image: UIImage(systemName: "lock")
                ) { [weak self] _ in
                    self?.performPrivateBookmark()
                },
            ])
        }
    }

    @objc func handleMacZoomInKeyCommand() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        currentPageController?.stepDesktopZoom(factor: 1.35)
    }

    @objc func handleMacZoomOutKeyCommand() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        currentPageController?.stepDesktopZoom(factor: 1.0 / 1.35)
    }

    @objc func handleMacZoomResetKeyCommand() {
        guard !isBlockingInteractionForComicTranslationGuide else { return }
        currentPageController?.resetZoomAnimated()
    }

    func macPreviousCommand() { handleLeftArrowKey() }
    func macNextCommand() { handleRightArrowKey() }
    func macSaveCommand() { handleSave() }
    func macToggleBookmarkCommand() { handleBookmark() }
    func macDismissCommand() { handleClose() }
}
#endif
