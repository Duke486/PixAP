import ObjectiveC.runtime
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Novel Page-Turn & Reader Mac Catalyst Support (Zero impact on iOS/iPadOS)

#if targetEnvironment(macCatalyst)
@MainActor
private enum NovelMacAssocKeys {
    static var curlCoordinatorState: UInt8 = 0
    static var committedPaginatedMetrics: UInt8 = 0
}

@MainActor
private final class NovelMacCurlCoordinatorState {
    var scrollHandler: NovelMacScrollPageTurnHandler?
    weak var scrollRecognizer: UIPanGestureRecognizer?
    var lastObservedNeighborHashes: [Int: Int] = [:]
}

private final class NovelMacMetricsBox {
    var metrics: NovelReaderViewModel.PagedLayoutMetrics?
    init(_ metrics: NovelReaderViewModel.PagedLayoutMetrics?) {
        self.metrics = metrics
    }
}
#endif

// MARK: - NovelPageCurlView & Coordinator Mac Hooks

extension NovelPageCurlView {
    func onMacScrollPageTurn(_ handler: @escaping (Int) -> Void) -> Self {
        #if targetEnvironment(macCatalyst)
        var copy = self
        copy.onMacScrollPageTurn = handler
        return copy
        #else
        return self
        #endif
    }
}

extension NovelReaderNonCurlStageView {
    func onMacScrollPageTurnIfNeeded(_ handler: @escaping (_ direction: Int) -> Void) -> Self {
        #if targetEnvironment(macCatalyst)
        return onMacScrollPageTurn(handler)
        #else
        return self
        #endif
    }
}

extension NovelPageCurlView.Coordinator {
    #if targetEnvironment(macCatalyst)
    private var macState: NovelMacCurlCoordinatorState {
        if let existing = objc_getAssociatedObject(
            self,
            &NovelMacAssocKeys.curlCoordinatorState
        ) as? NovelMacCurlCoordinatorState {
            return existing
        }
        let created = NovelMacCurlCoordinatorState()
        objc_setAssociatedObject(
            self,
            &NovelMacAssocKeys.curlCoordinatorState,
            created,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        return created
    }

    private func spreadNeighborhoodSlots(around startSlot: Int) -> [Int] {
        let step = parent.isTwoColumn ? 2 : 1
        let minSlot = max(0, startSlot - step)
        let maxSlot = min(parent.totalSlotCount - 1, startSlot + step * 2 - 1)
        guard minSlot <= maxSlot else { return [] }
        return Array(minSlot...maxSlot)
    }

    func visibleAndNeighborSlotsMatchLatest(
        on pageVC: UIPageViewController,
        expectedStart: Int
    ) -> Bool {
        let state = macState
        guard visibleControllersMatchLatest(on: pageVC, expectedStart: expectedStart),
              !state.lastObservedNeighborHashes.isEmpty else {
            return false
        }
        let slots = spreadNeighborhoodSlots(around: expectedStart)
        guard !slots.isEmpty else { return false }
        for slot in slots {
            guard state.lastObservedNeighborHashes[slot] == resolvedSlotHash(for: slot) else {
                return false
            }
        }
        return true
    }
    #endif

    func macConfigureAfterInitialSet(pageVC: UIPageViewController, start: Int) {
        #if targetEnvironment(macCatalyst)
        if parent.onMacScrollPageTurn != nil {
            let state = macState
            let handler = NovelMacScrollPageTurnHandler { [weak self] dir in
                self?.parent.onMacScrollPageTurn?(dir)
            }
            let scrollPan = handler.makeRecognizer()
            pageVC.view.addGestureRecognizer(scrollPan)
            state.scrollHandler = handler
            state.scrollRecognizer = scrollPan
        }
        macRecordNeighborHashes(around: start)
        #endif
    }

    func macRecordNeighborHashes(around startSlot: Int) {
        #if targetEnvironment(macCatalyst)
        let state = macState
        guard parent.slotContentHash != nil else {
            state.lastObservedNeighborHashes.removeAll()
            return
        }
        var snapshot: [Int: Int] = [:]
        for slot in spreadNeighborhoodSlots(around: startSlot) {
            snapshot[slot] = resolvedSlotHash(for: slot)
        }
        state.lastObservedNeighborHashes = snapshot
        #endif
    }

    func macSkipUnchangedGlobalContentUpdate(
        on pageVC: UIPageViewController,
        expectedStart: Int
    ) -> Bool {
        #if targetEnvironment(macCatalyst)
        if !isTransitionInFlight,
           pageVC.transitionCoordinator == nil,
           parent.slotContentHash != nil,
           parent.totalSlotCount == lastTotalSlotCount,
           visibleAndNeighborSlotsMatchLatest(on: pageVC, expectedStart: expectedStart) {
            // Live Mac window border dragging can re-evaluate SwiftUI without changing pagination output;
            // skip redundant dataSource resets and `setViewControllers` teardown churn.
            lastContentVersion = parent.contentVersion
            return true
        }
        return false
        #else
        return false
        #endif
    }
}

#if targetEnvironment(macCatalyst)
/// Shared state machine for Mac Catalyst indirect scroll (mouse wheel & two-finger trackpad)
/// single-page turning across all 5 novel page-turn styles without interfering with pointer clicks,
/// touch drags, or right-click paragraph context menus.
@MainActor
final class NovelMacScrollPageTurnHandler: NSObject, UIGestureRecognizerDelegate {
    var onPageTurn: (Int) -> Void
    private var didFireInCurrentGesture = false
    private var lastTurnTimestamp: CFAbsoluteTime = 0
    private let cooldownSeconds: CFAbsoluteTime = 0.26

    init(onPageTurn: @escaping (Int) -> Void) {
        self.onPageTurn = onPageTurn
        super.init()
    }

    func makeRecognizer() -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrollPan(_:)))
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = []
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.delegate = self
        return pan
    }

    func processRecognizer(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            didFireInCurrentGesture = false
            evaluateTurnIfNeeded(recognizer)
        case .changed:
            evaluateTurnIfNeeded(recognizer)
        case .ended:
            evaluateTurnIfNeeded(recognizer)
            didFireInCurrentGesture = false
        case .cancelled, .failed:
            didFireInCurrentGesture = false
        default:
            break
        }
    }

    @objc private func handleScrollPan(_ recognizer: UIPanGestureRecognizer) {
        processRecognizer(recognizer)
    }

    private func evaluateTurnIfNeeded(_ recognizer: UIPanGestureRecognizer) {
        guard !didFireInCurrentGesture, let view = recognizer.view else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTurnTimestamp >= cooldownSeconds else { return }

        let tr = recognizer.translation(in: view)
        let dx = tr.x
        let dy = tr.y

        let direction: Int
        if abs(dx) > 36 && abs(dx) > abs(dy) * 1.15 {
            // Horizontal two-finger swipe: swipe left (dx < 0) = next (+1), swipe right (dx > 0) = prev (-1).
            direction = dx < 0 ? 1 : -1
        } else if abs(dy) >= 24 && abs(dy) >= abs(dx) {
            // Vertical mouse wheel / two-finger scroll: scroll down (dy < 0) = next (+1), scroll up (dy > 0) = prev (-1).
            direction = dy < 0 ? 1 : -1
        } else {
            return
        }

        didFireInCurrentGesture = true
        lastTurnTimestamp = now
        onPageTurn(direction)
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
    }
}

/// SwiftUI `UIGestureRecognizerRepresentable` wrapper for Mac Catalyst mouse-wheel & two-finger trackpad
/// page turning in non-curl paged modes (`.cover`, `.slide`, `.fade`, `.none`).
struct NovelMacScrollPageTurnGesture: UIGestureRecognizerRepresentable {
    let onPageTurn: (Int) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> NovelMacScrollPageTurnHandler {
        NovelMacScrollPageTurnHandler(onPageTurn: onPageTurn)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = []
        pan.cancelsTouchesInView = false
        pan.delaysTouchesBegan = false
        pan.delaysTouchesEnded = false
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.onPageTurn = onPageTurn
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.processRecognizer(recognizer)
    }
}
#endif

// MARK: - NovelReaderViewModel Mac Live-Resize & Scroll Helpers

extension NovelReaderViewModel {
    #if targetEnvironment(macCatalyst)
    /// Committed layout metrics matching the currently rendered `renderedPages`, so live Mac window
    /// border dragging renders existing CoreText slices at their paginated width without bottom-line
    /// clipping or `.curl` host teardown until the debounced repagination commits.
    var macCommittedPaginatedMetrics: PagedLayoutMetrics? {
        get {
            (objc_getAssociatedObject(self, &NovelMacAssocKeys.committedPaginatedMetrics) as? NovelMacMetricsBox)?.metrics
        }
        set {
            let box = NovelMacMetricsBox(newValue)
            objc_setAssociatedObject(
                self,
                &NovelMacAssocKeys.committedPaginatedMetrics,
                box,
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
        }
    }
    #endif

    func macSetCommittedPaginatedMetrics(_ metrics: PagedLayoutMetrics?) {
        #if targetEnvironment(macCatalyst)
        macCommittedPaginatedMetrics = metrics
        #endif
    }

    func macViewportDebounceNs(hasExistingPagedOutput: Bool) -> UInt64 {
        #if targetEnvironment(macCatalyst)
        return hasExistingPagedOutput ? 120_000_000 : 32_000_000
        #else
        return 32_000_000
        #endif
    }

    func macResolvedIsTwoColumnSpread(for size: CGSize) -> Bool {
        #if targetEnvironment(macCatalyst)
        return macCommittedPaginatedMetrics?.isTwoColumn ?? isTwoColumnSpreadActive(for: size)
        #else
        return isTwoColumnSpreadActive(for: size)
        #endif
    }

    func macResolvedPagedLayoutMetrics(for size: CGSize) -> PagedLayoutMetrics {
        #if targetEnvironment(macCatalyst)
        return macCommittedPaginatedMetrics ?? pagedLayoutMetrics(for: size)
        #else
        return pagedLayoutMetrics(for: size)
        #endif
    }

    func macCombineLayoutSize(
        into hasher: inout Hasher,
        size: CGSize,
        metrics: PagedLayoutMetrics
    ) {
        #if targetEnvironment(macCatalyst)
        hasher.combine(Int(metrics.usableWidth.rounded()))
        hasher.combine(Int(metrics.usableHeight.rounded()))
        #else
        hasher.combine(Int(size.width.rounded()))
        hasher.combine(Int(size.height.rounded()))
        #endif
    }

    func macHandleScrollPageTurn(_ direction: Int) {
        #if targetEnvironment(macCatalyst)
        if direction > 0 {
            if canGoToNextPage {
                requestAnimatedPageTurn(direction: 1)
            } else if nextViewableEpisode != nil {
                triggerSeamlessEpisodeSwitch(direction: 1)
            }
        } else if direction < 0 {
            if canGoToPreviousPage {
                requestAnimatedPageTurn(direction: -1)
            } else if prevViewableEpisode != nil {
                triggerSeamlessEpisodeSwitch(direction: -1)
            }
        }
        #endif
    }
}

// MARK: - NovelReaderViewController Mac Keyboard Shortcuts

extension NovelReaderViewController {
    var macSkipsSeriesSwitchOnArrowKey: Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }

    #if targetEnvironment(macCatalyst)
    func buildMacKeyCommands() -> [UIKeyCommand] {
        var commands: [UIKeyCommand] = [
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_close_reader", fallback: "关闭阅读器"), action: #selector(handleMacEscapeKey), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_bookmark_novel", fallback: "收藏小说"), action: #selector(handleBookmarkKey), input: "l", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_sync_cloud_marker", fallback: "同步云端书签"), action: #selector(handleSavePositionKey), input: "s", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_increase_font", fallback: "增大字号"), action: #selector(handleIncreaseFontKey), input: "+", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_increase_font", fallback: "增大字号"), action: #selector(handleIncreaseFontKey), input: "=", modifierFlags: .command),
            UIKeyCommand(title: novelReaderL10n("novel_shortcut_decrease_font", fallback: "减小字号"), action: #selector(handleDecreaseFontKey), input: "-", modifierFlags: .command),
        ]
        if viewModel.isReadingModeActive && viewModel.isPagedMode {
            let pagedNavCommands: [UIKeyCommand] = [
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_prev_page_or_episode", fallback: "上一页 / 上一话"), action: #selector(handlePreviousKey), input: UIKeyCommand.inputLeftArrow, modifierFlags: []),
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_next_page_or_episode", fallback: "下一页 / 下一话"), action: #selector(handleNextKey), input: UIKeyCommand.inputRightArrow, modifierFlags: []),
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_next_page_or_episode", fallback: "下一页 / 下一话"), action: #selector(handleNextKey), input: " ", modifierFlags: []),
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_prev_page_or_episode", fallback: "上一页 / 上一话"), action: #selector(handlePreviousKey), input: " ", modifierFlags: .shift),
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_next_page_or_episode", fallback: "下一页 / 下一话"), action: #selector(handleNextKey), input: UIKeyCommand.inputPageDown, modifierFlags: []),
                UIKeyCommand(title: novelReaderL10n("novel_shortcut_prev_page_or_episode", fallback: "上一页 / 上一话"), action: #selector(handlePreviousKey), input: UIKeyCommand.inputPageUp, modifierFlags: []),
            ]
            for cmd in pagedNavCommands {
                cmd.wantsPriorityOverSystemBehavior = true
            }
            commands.append(contentsOf: pagedNavCommands)
        }
        return commands
    }

    @objc func handleMacEscapeKey() {
        if viewModel.isReadingModeActive
            && viewModel.novel != nil
            && !viewModel.isLoading
            && viewModel.errorMessage == nil {
            withAnimation(.easeInOut(duration: 0.2)) {
                readingEdgeExitState.exitCommitTick &+= 1
                viewModel.exitReadingToDetail()
            }
            return
        }
        handleClose()
    }
    #endif
}

// MARK: - Novel SwiftUI View Mac Modifiers (No-op on iOS/iPadOS)

extension View {
    @ViewBuilder
    func macFormSheetSize(width: CGFloat, height: CGFloat) -> some View {
        #if targetEnvironment(macCatalyst)
        self
            .presentationSizing(.form)
            .macSheetSize(width: width, height: height)
        #else
        self
        #endif
    }

    @ViewBuilder
    func macNovelDeleteContextMenu(action: @escaping () -> Void) -> some View {
        #if targetEnvironment(macCatalyst)
        self.contextMenu {
            Button(role: .destructive) {
                action()
            } label: {
                Label(novelReaderL10n("delete", fallback: "删除"), systemImage: "trash")
            }
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func macTextSelectionEnabled() -> some View {
        #if targetEnvironment(macCatalyst)
        self.textSelection(.enabled)
        #else
        self
        #endif
    }
}
