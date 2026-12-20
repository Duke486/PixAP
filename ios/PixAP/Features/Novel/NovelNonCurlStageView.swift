import PixAPCore
import SwiftUI
import UIKit

/// Lightweight standalone full-bleed spread wrapper (1 or 2 `NovelReaderCurlPageSnapshotView` pages)
/// creating a clean SwiftUI graph boundary so Cover / Slide / Fade / None modes stay tiny on the stack.
struct NovelReaderBookSpreadView: View {
    let spreadStartIndex: Int
    let isTwoColumn: Bool
    let size: CGSize
    let isLive: Bool
    let makeSlotView: (Int, Bool) -> NovelReaderCurlPageSnapshotView

    var body: some View {
        if isTwoColumn {
            HStack(spacing: 0) {
                makeSlotView(spreadStartIndex, isLive)
                    .frame(width: max(1, size.width * 0.5), height: max(1, size.height))
                makeSlotView(spreadStartIndex + 1, isLive)
                    .frame(width: max(1, size.width * 0.5), height: max(1, size.height))
            }
            .frame(width: max(1, size.width), height: max(1, size.height))
        } else {
            makeSlotView(spreadStartIndex, isLive)
                .frame(width: max(1, size.width), height: max(1, size.height))
        }
    }
}

/// Isolated SwiftUI stage for Cover, Slide, Fade, and None page-turn animations.
/// Owns `pageTurnProgress` locally (so 120Hz interactive swipes on iPad never trigger root view re-evaluation)
/// and uses a single 3-slot GPU-composited spread stack (`prev`, `current`, `next`).
struct NovelReaderNonCurlStageView: View {
    let size: CGSize
    let pageWidth: CGFloat
    let isTwoColumn: Bool
    let pageTurnStyle: NovelPageTurnStyle
    let theme: NovelReaderTheme
    let isDark: Bool
    let currentPageIndex: Int
    let prevIndex: Int
    let nextIndex: Int
    let canPrev: Bool
    let canNext: Bool
    let hasPrevEpisode: Bool
    let hasNextEpisode: Bool
    let turnRequest: NovelCurlTurnRequest
    let resetToken: UInt64

    let makeSlotView: (Int, Bool) -> NovelReaderCurlPageSnapshotView
    let canMoveInDirection: (_ direction: Int) -> Bool
    let onCommitTurn: (_ direction: Int) -> Void
    let onToggleChrome: () -> Void
    let onSwitchEpisode: (_ direction: Int) -> Void
    #if targetEnvironment(macCatalyst)
    var onMacScrollPageTurn: ((_ direction: Int) -> Void)? = nil
    #endif

    @State private var pageTurnProgress: CGFloat = 0 // -1 (to next) ... 0 (rest) ... +1 (to prev)
    @State private var isDraggingPage = false
    @State private var inFlightTurnDirection: Int = 0
    @State private var isSnapBackAnimating = false
    /// Preserves the dragged neighbor direction (`1` = next, `-1` = prev) throughout a cancel snap-back
    /// animation where `pageTurnProgress` transitions immediately to `0` in SwiftUI state.
    @State private var snapBackDirection: Int = 0
    @State private var pageTurnAnimationToken: UInt64 = 0

    private var isActivelyTurning: Bool {
        pageTurnStyle != .none
            && (isDraggingPage || inFlightTurnDirection != 0 || isSnapBackAnimating || abs(pageTurnProgress) > 0.0005)
    }

    // Keep a single unconditional view type (no `if composited { ... } else { ... }`) so
    // SwiftUI never tears down and recreates `NovelCoreTextDrawView` at page-turn start/end.
    private func spreadView(startIndex: Int, isLive: Bool, composited _: Bool) -> some View {
        NovelReaderBookSpreadView(
            spreadStartIndex: startIndex,
            isTwoColumn: isTwoColumn,
            size: size,
            isLive: isLive,
            makeSlotView: makeSlotView
        )
        .compositingGroup()
    }

    private func triggerSnapBackAnimation() {
        guard abs(pageTurnProgress) > 0.0005 else {
            isSnapBackAnimating = false
            snapBackDirection = 0
            pageTurnProgress = 0
            return
        }
        pageTurnAnimationToken &+= 1
        let token = pageTurnAnimationToken
        snapBackDirection = pageTurnProgress < 0 ? 1 : -1
        isSnapBackAnimating = true
        withAnimation(NovelPageTurnTiming.snapBackAnimation(currentProgress: pageTurnProgress)) {
            pageTurnProgress = 0
        } completion: {
            if pageTurnAnimationToken == token {
                isSnapBackAnimating = false
                snapBackDirection = 0
            }
        }
    }

    private func flushInFlightTurnIfNeeded() {
        isSnapBackAnimating = false
        snapBackDirection = 0
        guard inFlightTurnDirection != 0 else { return }
        let dir = inFlightTurnDirection
        inFlightTurnDirection = 0
        pageTurnAnimationToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            onCommitTurn(dir)
            pageTurnProgress = 0
        }
    }

    private func resetLocalDragState() {
        inFlightTurnDirection = 0
        isDraggingPage = false
        isSnapBackAnimating = false
        snapBackDirection = 0
        pageTurnAnimationToken &+= 1
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            pageTurnProgress = 0
        }
    }

    private func performLocalAnimatedTurn(
        direction: Int,
        velocityX: CGFloat = 0,
        fromDrag: Bool = false
    ) {
        guard direction != 0 else { return }
        flushInFlightTurnIfNeeded()
        // 用户决策：冲刷在途翻页后必须通过闭包实时查询最新边界，避免读取旧帧快照 canNext/canPrev 引发末页空翻回弹。
        let canMove = canMoveInDirection(direction)
        guard canMove else {
            let canSeamless = direction > 0 ? hasNextEpisode : hasPrevEpisode
            triggerSnapBackAnimation()
            if canSeamless {
                onSwitchEpisode(direction)
            }
            return
        }

        if pageTurnStyle == .none {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                onCommitTurn(direction)
                pageTurnProgress = 0
            }
            return
        }

        pageTurnAnimationToken &+= 1
        let token = pageTurnAnimationToken
        let wasAlreadyActive = isActivelyTurning
        inFlightTurnDirection = direction
        let target: CGFloat = direction > 0 ? -1.0 : 1.0
        let remaining = max(0, 1.0 - abs(pageTurnProgress))
        let animation: Animation = fromDrag
            ? NovelPageTurnTiming.releaseCommitAnimation(
                style: pageTurnStyle,
                remainingProgress: remaining,
                pageWidth: pageWidth,
                velocityX: velocityX
            )
            : (pageTurnStyle == .fade ? NovelPageTurnTiming.tapFadeCurve : NovelPageTurnTiming.tapSlideCurve)

        let startAnimation: () -> Void = {
            guard pageTurnAnimationToken == token else { return }
            withAnimation(animation) {
                pageTurnProgress = target
            } completion: {
                guard pageTurnAnimationToken == token else { return }
                inFlightTurnDirection = 0
                isSnapBackAnimating = false
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    onCommitTurn(direction)
                    pageTurnProgress = 0
                }
            }
        }

        if fromDrag || wasAlreadyActive {
            startAnimation()
        } else {
            // Mount neighbor spread & activate compositingGroup on frame 0 before running the turn curve
            // so idle reading stays at 0 offscreen GPU backing stores without skipping the animation.
            DispatchQueue.main.async {
                startAnimation()
            }
        }
    }

    private var stageContent: some View {
        let p = pageTurnProgress
        let active = isActivelyTurning
        let showNextNeighbor = active && canNext && (p < 0 || inFlightTurnDirection > 0 || snapBackDirection > 0)
        let showPrevNeighbor = active && canPrev && (p > 0 || inFlightTurnDirection < 0 || snapBackDirection < 0)
        return ZStack {
            switch pageTurnStyle {
            case .cover:
                if showNextNeighbor {
                    let f = p < 0 ? min(1, -p) : 0
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(
                            Color.black.opacity(p < 0 ? (1.0 - Double(f)) * (isDark ? 0.22 : 0.09) : 0)
                                .allowsHitTesting(false)
                        )
                        .allowsHitTesting(false)
                        .zIndex(0)
                }

                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .overlay(
                        Color.black.opacity(p > 0 && canPrev ? Double(min(1, p)) * (isDark ? 0.22 : 0.09) : 0)
                            .allowsHitTesting(false)
                    )
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 24,
                                isDarkTheme: isDark,
                                isCoverStyle: true
                            )
                            .offset(x: 24)
                        }
                    }
                    .offset(x: (p < 0 || !canPrev) ? p * pageWidth : 0)
                    .zIndex(1)

                if showPrevNeighbor {
                    let b = p > 0 ? min(1, p) : 0
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: b,
                                    width: 24,
                                    isDarkTheme: isDark,
                                    isCoverStyle: true
                                )
                                .offset(x: 24)
                            }
                        }
                        .offset(x: p > 0 ? (-1.0 + b) * pageWidth : -pageWidth)
                        .allowsHitTesting(false)
                        .zIndex(2)
                }

            case .slide:
                if showPrevNeighbor {
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .overlay(alignment: .trailing) {
                            if p > 0 {
                                NovelPageEdgeShadow(
                                    progress: min(1, p),
                                    width: 14,
                                    isDarkTheme: isDark,
                                    isCoverStyle: false
                                )
                                .offset(x: 14)
                            }
                        }
                        .offset(x: (-1.0 + p) * pageWidth)
                        .allowsHitTesting(false)
                }

                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .overlay(alignment: .trailing) {
                        if p < 0 && canNext {
                            NovelPageEdgeShadow(
                                progress: min(1, -p),
                                width: 14,
                                isDarkTheme: isDark,
                                isCoverStyle: false
                            )
                            .offset(x: 14)
                        }
                    }
                    .offset(x: p * pageWidth)
                    .zIndex(1)

                if showNextNeighbor {
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .offset(x: (1.0 + p) * pageWidth)
                        .allowsHitTesting(false)
                }

            case .fade:
                let validFade = (p < 0 && canNext) || (p > 0 && canPrev)
                if showPrevNeighbor {
                    spreadView(startIndex: prevIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p > 0 ? min(1, p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                }
                if showNextNeighbor {
                    spreadView(startIndex: nextIndex, isLive: false, composited: true)
                        .background(theme.backgroundColor)
                        .modifier(NovelFadePhaseModifier(progress: p < 0 ? min(1, -p) : 0, isIncoming: true))
                        .allowsHitTesting(false)
                }
                spreadView(startIndex: currentPageIndex, isLive: true, composited: active)
                    .background(theme.backgroundColor)
                    .modifier(NovelFadePhaseModifier(progress: validFade ? min(1, abs(p)) : 0, isIncoming: false))
                    .offset(x: validFade ? 0 : p * 20)

            case .none, .curl:
                spreadView(startIndex: currentPageIndex, isLive: true, composited: false)
                    .background(theme.backgroundColor)
            }
        }
    }

    var body: some View {
        stageContent
            .frame(width: size.width, height: size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard !NovelProseMenuCoordinator.wasRecentlyTriggered else { return }
                let ratio = location.x / pageWidth
                if ratio < 0.24 {
                    performLocalAnimatedTurn(direction: -1, fromDrag: false)
                } else if ratio > 0.76 {
                    performLocalAnimatedTurn(direction: 1, fromDrag: false)
                } else {
                    onToggleChrome()
                }
            }
            .gesture(
                NovelHorizontalPagePanGesture(
                    leftEdgeExclusionWidth: 28,
                    horizontalBias: 1.15,
                    onChanged: { dx, _ in
                        if inFlightTurnDirection != 0 {
                            flushInFlightTurnIfNeeded()
                        }
                        if !isDraggingPage {
                            isDraggingPage = true
                        }
                        let liveCanPrev = canMoveInDirection(-1)
                        let liveCanNext = canMoveInDirection(1)
                        if (dx > 0 && !liveCanPrev) || (dx < 0 && !liveCanNext) {
                            pageTurnProgress = NovelPageTurnTiming.rubberBandProgress(dx: dx, pageWidth: pageWidth)
                        } else if pageTurnStyle == .none {
                            pageTurnProgress = 0
                        } else if pageTurnStyle == .fade {
                            let fadeSpan = min(pageWidth * 0.50, 260)
                            pageTurnProgress = max(-1, min(1, dx / max(fadeSpan, 1)))
                        } else {
                            // Gently boost wide-screen (iPad/Mac) horizontal drag responsiveness so thumb swipes feel effortless.
                            let dragScale: CGFloat = pageWidth > 500 ? 1.35 : 1.0
                            pageTurnProgress = max(-1, min(1, (dx * dragScale) / max(pageWidth, 1)))
                        }
                    },
                    onEnded: { dx, vx in
                        guard isDraggingPage else { return }
                        isDraggingPage = false
                        let liveCanPrev = canMoveInDirection(-1)
                        let liveCanNext = canMoveInDirection(1)
                        let decision = NovelPageTurnTiming.evaluateDragCommit(
                            dx: dx,
                            velocityX: vx,
                            pageWidth: pageWidth,
                            canGoNext: liveCanNext,
                            canGoPrev: liveCanPrev
                        )
                        if decision != 0 {
                            performLocalAnimatedTurn(direction: decision, velocityX: vx, fromDrag: true)
                        } else {
                            triggerSnapBackAnimation()
                            if !liveCanNext && hasNextEpisode && (dx < -54 || vx < -320) {
                                onSwitchEpisode(1)
                            } else if !liveCanPrev && hasPrevEpisode && (dx > 54 || vx > 320) {
                                onSwitchEpisode(-1)
                            }
                        }
                    },
                    onCancelled: {
                        guard isDraggingPage else { return }
                        isDraggingPage = false
                        if inFlightTurnDirection == 0 && abs(pageTurnProgress) > 0.001 {
                            triggerSnapBackAnimation()
                        }
                    }
                )
            )
            #if targetEnvironment(macCatalyst)
            .gesture(
                NovelMacScrollPageTurnGesture { direction in
                    if let onMacScrollPageTurn {
                        onMacScrollPageTurn(direction)
                    } else {
                        performLocalAnimatedTurn(direction: direction, fromDrag: false)
                    }
                }
            )
            #endif
            .onChange(of: turnRequest) { _, req in
                guard req.direction != 0 else { return }
                performLocalAnimatedTurn(direction: req.direction, fromDrag: false)
            }
            .onChange(of: resetToken) { _, _ in
                resetLocalDragState()
            }
    }
}

#if targetEnvironment(macCatalyst)
extension NovelReaderNonCurlStageView {
    func onMacScrollPageTurn(_ handler: @escaping (_ direction: Int) -> Void) -> Self {
        var copy = self
        copy.onMacScrollPageTurn = handler
        return copy
    }
}
#endif
