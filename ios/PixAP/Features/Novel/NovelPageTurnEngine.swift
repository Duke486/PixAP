import PixAPCore
import SwiftUI
import UIKit

// MARK: - Mature Reader Page-Turn Physics & Timing
// 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），并精细调校动效质感与速率。

enum NovelPageTurnTiming {
    /// Tap-triggered Cover / Slide curve: brisk peel-off with velvety zero-overshoot settle (240ms, no long spring tail).
    static let tapSlideCurve: Animation = .timingCurve(0.20, 0.94, 0.32, 1.0, duration: 0.24)

    /// Tap-triggered asymmetric Fade curve (200ms fast cross-dissolve).
    static let tapFadeCurve: Animation = .timingCurve(0.25, 0.10, 0.25, 1.0, duration: 0.20)

    /// Velocity-preserving commit curve after interactive horizontal drag release.
    // 用户决策：iPad/大屏端左右滑动翻页需按人手滑动跨度归一化速度，杜绝宽屏下拖拽松手翻页动画过慢。
    static func releaseCommitAnimation(
        style: NovelPageTurnStyle,
        remainingProgress: CGFloat,
        pageWidth: CGFloat,
        velocityX: CGFloat
    ) -> Animation {
        let rem = min(max(remainingProgress, 0), 1)
        switch style {
        case .fade:
            let duration = Double(min(max(rem * 0.19, 0.07), 0.19))
            return .timingCurve(0.25, 0.10, 0.25, 1.0, duration: duration)
        case .cover, .slide, .curl, .none:
            let w = max(pageWidth, 1)
            let isWideViewport = w > 500
            let gestureSpan = min(w, 460)
            let baseProgressPerSec: CGFloat = isWideViewport ? 5.6 : 3.9
            let velocityProgressPerSec = (abs(velocityX) / max(gestureSpan, 1)) * (isWideViewport ? 1.35 : 1.05)
            let progressPerSec = max(velocityProgressPerSec, baseProgressPerSec)
            let maxDuration: CGFloat = isWideViewport ? 0.19 : 0.23
            let duration = Double(min(max(rem / progressPerSec, 0.08), maxDuration))
            return .timingCurve(0.18, 0.88, 0.30, 1.0, duration: duration)
        }
    }

    /// Crisp magnetic settle back to resting page when a drag is cancelled.
    static func snapBackAnimation(currentProgress: CGFloat) -> Animation {
        let duration = Double(min(max(abs(currentProgress) * 0.20, 0.10), 0.19))
        return .timingCurve(0.20, 0.90, 0.32, 1.0, duration: duration)
    }

    /// Smooth asymptotic rubber-band resistance at first / last page boundaries.
    static func rubberBandProgress(dx: CGFloat, pageWidth: CGFloat) -> CGFloat {
        let w = max(pageWidth, 1)
        let damped = (dx * 0.22) / (1.0 + abs(dx) / (w * 1.1))
        return damped / w
    }

    /// Evaluates whether a finished drag should turn forward (+1), backward (-1), or snap back (0).
    /// Respects opposite-direction flick cancellation (e.g. peeking forward then flicking back).
    static func evaluateDragCommit(
        dx: CGFloat,
        velocityX: CGFloat,
        pageWidth: CGFloat,
        canGoNext: Bool,
        canGoPrev: Bool
    ) -> Int {
        let w = max(pageWidth, 1)
        let isWideViewport = w > 500
        let commitDistance = isWideViewport ? min(w * 0.14, 88) : min(w * 0.20, 108)
        let flickVelocity: CGFloat = isWideViewport ? 280 : 360

        if canGoNext && ((dx < -commitDistance && velocityX <= 260) || (velocityX < -flickVelocity && dx < -10)) {
            return 1
        }
        if canGoPrev && ((dx > commitDistance && velocityX >= -260) || (velocityX > flickVelocity && dx > 10)) {
            return -1
        }
        return 0
    }
}

// MARK: - Asymmetric Cross-Dissolve Modifier (Fast Fade)

/// Evaluates an asymmetric two-phase cross-dissolve on every animation frame so outgoing text clears
/// swiftly before incoming text reaches full ink density — avoiding muddy overlapping double-text.
struct NovelFadePhaseModifier: ViewModifier, Animatable {
    var progress: CGFloat
    let isIncoming: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let clamped = min(max(progress, 0), 1)
        let alpha: Double
        if isIncoming {
            alpha = Double(min(max((clamped - 0.22) / 0.78, 0), 1))
        } else {
            alpha = Double(min(max(1.0 - (clamped / 0.56), 0), 1))
        }
        return content.opacity(alpha)
    }
}

// MARK: - GPU-Friendly Directional Page-Edge Cast Shadow

/// Lightweight linear-gradient paper-edge shadow for Cover and Slide animations.
/// Uses a smooth progress envelope (0 -> 1 -> 0) to eliminate shadow popping and maintain locked 120 FPS.
struct NovelPageEdgeShadow: View {
    let progress: CGFloat
    let width: CGFloat
    let isDarkTheme: Bool
    let isCoverStyle: Bool

    private var envelope: Double {
        let p = min(max(Double(progress), 0), 1)
        guard p > 0.001, p < 0.999 else { return 0 }
        let fadeIn = min(1.0, p * 14.0)
        let fadeOut = min(1.0, (1.0 - p) * 14.0)
        return fadeIn * fadeOut
    }

    var body: some View {
        let alpha = envelope
        let leadOpacity: Double = {
            if isDarkTheme {
                return isCoverStyle ? 0.52 : 0.34
            }
            return isCoverStyle ? 0.22 : 0.13
        }()
        let midOpacity = leadOpacity * 0.30

        return HStack(spacing: 0) {
            if isDarkTheme {
                Rectangle()
                    .fill(Color.white.opacity(0.085 * alpha))
                    .frame(width: 0.75)
            }
            LinearGradient(
                stops: [
                    .init(color: Color.black.opacity(leadOpacity * alpha), location: 0.0),
                    .init(color: Color.black.opacity(midOpacity * alpha), location: 0.38),
                    .init(color: Color.clear, location: 1.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: width)
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Native Hardware-Accelerated 3D Page Curl Container

struct NovelCurlTurnRequest: Equatable {
    var token: UInt64 = 0
    var direction: Int = 0 // +1 forward, -1 backward
}

private final class NovelCurlPageViewController: UIPageViewController {
    var onLayoutReady: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.clipsToBounds = true
        view.insetsLayoutMarginsFromSafeArea = false
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        if parent != nil && isViewLoaded {
            configureEdgeSwipeBackCoexistence()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        configureEdgeSwipeBackCoexistence()
        onLayoutReady?()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if view.bounds.width >= 1 && view.bounds.height >= 1 {
            onLayoutReady?()
        }
    }

    func configureEdgeSwipeBackCoexistence() {
        guard isViewLoaded else { return }
        var edgeRecognizers: [UIGestureRecognizer] = []
        if let popGR = navigationController?.interactivePopGestureRecognizer {
            edgeRecognizers.append(popGR)
        }
        var cursor: UIView? = view.superview
        while let ancestor = cursor {
            for gr in ancestor.gestureRecognizers ?? [] where gr is UIScreenEdgePanGestureRecognizer {
                if !edgeRecognizers.contains(where: { $0 === gr }) {
                    edgeRecognizers.append(gr)
                }
            }
            cursor = ancestor.superview
        }
        guard !edgeRecognizers.isEmpty else { return }
        let localPans = (gestureRecognizers + (view.gestureRecognizers ?? [])).filter { gr in
            gr is UIPanGestureRecognizer && !(gr is UIScreenEdgePanGestureRecognizer)
        }
        for pan in localPans {
            for edgeGR in edgeRecognizers where pan !== edgeGR {
                pan.require(toFail: edgeGR)
            }
        }
    }
}

/// Coordinates single-paragraph long-press context menus with surrounding page-turn / chrome-toggle tap zones
/// so releasing a long-press never triggers an accidental page turn or toolbar toggle.
// 用户决策：小说段落长按采用单段级原生上下文菜单，严禁触发整页缩小预览，且释放手势不得误触发翻页或工具栏切换。
@MainActor
enum NovelProseMenuCoordinator {
    private static var lastLongPressTimestamp: CFAbsoluteTime = 0

    static func markLongPressTriggered() {
        lastLongPressTimestamp = CFAbsoluteTimeGetCurrent()
    }

    static var wasRecentlyTriggered: Bool {
        CFAbsoluteTimeGetCurrent() - lastLongPressTimestamp < 0.45
    }
}

private struct NovelCurlSlotTapWrapper<Content: View>: View {
    let slotIndex: Int
    let isTwoColumn: Bool
    let allowsTapZones: Bool
    let leftTapRatio: CGFloat
    let rightTapRatio: CGFloat
    let onTurnDirection: (Int) -> Void
    let onCenterTap: () -> Void
    let content: Content

    var body: some View {
        GeometryReader { geo in
            let safeW = (geo.size.width.isFinite && geo.size.width > 0) ? geo.size.width : 0
            let safeH = (geo.size.height.isFinite && geo.size.height > 0) ? geo.size.height : 0
            content
                .frame(width: safeW, height: safeH)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard allowsTapZones, !NovelProseMenuCoordinator.wasRecentlyTriggered else { return }
                    let width = max(safeW, 1)
                    let fullRatio: CGFloat
                    if isTwoColumn {
                        let halfRatio = min(max(location.x / width, 0), 1)
                        fullRatio = (slotIndex % 2 == 0) ? (halfRatio * 0.5) : (0.5 + halfRatio * 0.5)
                    } else {
                        fullRatio = location.x / width
                    }
                    if fullRatio < leftTapRatio {
                        onTurnDirection(-1)
                    } else if fullRatio > rightTapRatio {
                        onTurnDirection(1)
                    } else {
                        onCenterTap()
                    }
                }
        }
        .ignoresSafeArea()
    }
}

private final class NovelCurlSlotHostController<Content: View>: UIHostingController<NovelCurlSlotTapWrapper<Content>> {
    let slotIndex: Int
    let contentHash: Int
    private var pendingTheme: NovelReaderTheme

    init(
        slotIndex: Int,
        contentHash: Int,
        isTwoColumn: Bool,
        allowsTapZones: Bool,
        leftTapRatio: CGFloat,
        rightTapRatio: CGFloat,
        theme: NovelReaderTheme,
        onTurnDirection: @escaping (Int) -> Void,
        onCenterTap: @escaping () -> Void,
        content: Content
    ) {
        self.slotIndex = slotIndex
        self.contentHash = contentHash
        self.pendingTheme = theme
        let wrapped = NovelCurlSlotTapWrapper(
            slotIndex: slotIndex,
            isTwoColumn: isTwoColumn,
            allowsTapZones: allowsTapZones,
            leftTapRatio: leftTapRatio,
            rightTapRatio: rightTapRatio,
            onTurnDirection: onTurnDirection,
            onCenterTap: onCenterTap,
            content: content
        )
        super.init(rootView: wrapped)
        if #available(iOS 16.4, *) {
            safeAreaRegions = []
        }
        // Do NOT access `self.view` in `init` — avoids forcing nested UIHostingController
        // ViewGraph load synchronously inside the parent SwiftUI update transaction.
        overrideUserInterfaceStyle = theme.uiUserInterfaceStyle
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = pendingTheme.backgroundUIColor
        view.insetsLayoutMarginsFromSafeArea = false
        overrideUserInterfaceStyle = pendingTheme.uiUserInterfaceStyle
    }

    func applyTheme(_ theme: NovelReaderTheme) {
        pendingTheme = theme
        overrideUserInterfaceStyle = theme.uiUserInterfaceStyle
        if isViewLoaded {
            view.backgroundColor = theme.backgroundUIColor
        }
    }
}

/// 3D paper-curl container backed by UIKit's hardware-accelerated
/// `UIPageViewController(transitionStyle: .pageCurl)`.
/// Supports single-page curl (`spineLocation: .min`) and iPad/Mac landscape open-book spread curl
/// (`spineLocation: .mid`, `isDoubleSided: true`), with full-bleed opaque page backing,
/// deferred async UIKit sync (zero nested-UIHostingController re-entrancy crashes), and
/// crash-proof rapid-tap transition queueing.
// 用户决策：仿真翻页必须覆盖全屏/全视口，并彻底杜绝嵌套 UIHostingController 同步重入更新与 UIPageViewController 过渡竞争导致的闪退。
struct NovelPageCurlView<PageContent: View>: UIViewControllerRepresentable {
    let currentPageIndex: Int
    let totalPages: Int
    let isTwoColumn: Bool
    let theme: NovelReaderTheme
    let contentVersion: Int
    let turnRequest: NovelCurlTurnRequest
    var allowsTapZones: Bool = true
    var leftTapRatio: CGFloat = 0.24
    var rightTapRatio: CGFloat = 0.76
    let onCommitPageIndex: (Int) -> Void
    let onCenterTap: () -> Void
    var onBoundaryTurn: ((Int) -> Void)? = nil; var onMacScrollPageTurn: ((Int) -> Void)? = nil
    var slotContentHash: ((Int) -> Int)? = nil
    let pageBuilder: (Int) -> PageContent

    var totalSlotCount: Int {
        let pages = max(1, totalPages)
        if isTwoColumn {
            return max(2, ((pages + 1) / 2) * 2)
        }
        return pages
    }

    private var normalizedCurrentStart: Int {
        let clamped = min(max(0, currentPageIndex), max(0, totalSlotCount - (isTwoColumn ? 2 : 1)))
        return isTwoColumn ? (clamped - (clamped % 2)) : clamped
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let spine: UIPageViewController.SpineLocation = isTwoColumn ? .mid : .min
        let pageVC = NovelCurlPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: spine.rawValue)]
        )
        pageVC.isDoubleSided = isTwoColumn
        pageVC.dataSource = context.coordinator
        pageVC.delegate = context.coordinator
        pageVC.view.backgroundColor = theme.backgroundUIColor
        pageVC.overrideUserInterfaceStyle = theme.uiUserInterfaceStyle

        // Disable UIPageViewController's built-in narrow edge tap recognizers so our SwiftUI
        // tap zones (left/center/right) handle taps while yielding natively to Buttons, Links & context menus.
        for gr in pageVC.gestureRecognizers where gr is UITapGestureRecognizer {
            gr.isEnabled = false
        }

        // Lightweight boundary-only pan recognizer for seamless episode switching on first/last page in 3D curl mode.
        if onBoundaryTurn != nil {
            let boundaryPan = UIPanGestureRecognizer(
                target: context.coordinator,
                action: #selector(Coordinator.handleBoundaryPan(_:))
            )
            boundaryPan.delegate = context.coordinator
            boundaryPan.cancelsTouchesInView = false
            boundaryPan.delaysTouchesBegan = false
            boundaryPan.delaysTouchesEnded = false
            pageVC.view.addGestureRecognizer(boundaryPan)
            context.coordinator.boundaryPanRecognizer = boundaryPan
        }

        context.coordinator.pageVC = pageVC
        let coord = context.coordinator
        pageVC.onLayoutReady = { [weak coord] in
            coord?.flushPendingWorkIfReady()
        }

        let start = normalizedCurrentStart
        let initialVCs = coord.makeSpreadControllers(startSlot: start)
        pageVC.setViewControllers(initialVCs, direction: .forward, animated: false)
        coord.lastSyncedStartSlot = start
        coord.lastContentVersion = contentVersion
        coord.lastTotalSlotCount = totalSlotCount
        coord.lastTheme = theme
        coord.lastTurnToken = turnRequest.token; coord.macConfigureAfterInitialSet(pageVC: pageVC, start: start)
        return pageVC
    }

    func updateUIViewController(_ pageVC: UIPageViewController, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.pageVC = pageVC

        if pageVC.view.backgroundColor != theme.backgroundUIColor {
            pageVC.view.backgroundColor = theme.backgroundUIColor
        }
        if pageVC.overrideUserInterfaceStyle != theme.uiUserInterfaceStyle {
            pageVC.overrideUserInterfaceStyle = theme.uiUserInterfaceStyle
        }

        let targetStart = normalizedCurrentStart
        if let overrideSlot = coord.deferredStartSlotOverride {
            if targetStart == overrideSlot {
                // SwiftUI caught up to our committed curl destination.
                coord.deferredStartSlotOverride = nil
            } else if targetStart != coord.lastSyncedStartSlot {
                // An external jump/chapter change arrived before the deferred sync flushed; honor external target.
                coord.deferredStartSlotOverride = nil
            }
        }
        let expectedStart = coord.deferredStartSlotOverride ?? targetStart
        let startOrThemeChanged = targetStart != coord.lastSyncedStartSlot || theme != coord.lastTheme
        let globalContentChanged = contentVersion != coord.lastContentVersion
            || totalSlotCount != coord.lastTotalSlotCount

        let hasNewTurnRequest = turnRequest.token != coord.lastTurnToken
        if hasNewTurnRequest {
            coord.lastTurnToken = turnRequest.token
        }

        if startOrThemeChanged {
            if let visible = pageVC.viewControllers as? [NovelCurlSlotHostController<PageContent>] {
                for host in visible {
                    host.applyTheme(theme)
                }
            }
            coord.needsDeferredSync = true
            coord.scheduleAsyncFlush()
        } else if globalContentChanged {
            coord.clearStaleTransitionFlagIfNeeded(on: pageVC)
            // 用户决策：后台预译仅影响屏幕外后续书页时，严禁销毁重建当前可见页控制器造成闪烁；仅刷新 dataSource 邻居缓存。
            if coord.macSkipUnchangedGlobalContentUpdate(on: pageVC, expectedStart: expectedStart) { } else if !coord.isTransitionInFlight,
               pageVC.transitionCoordinator == nil,
               slotContentHash != nil,
               coord.visibleControllersMatchLatest(on: pageVC, expectedStart: expectedStart) {
                coord.needsDataSourceRefresh = true
                coord.scheduleAsyncFlush()
            } else if coord.isTransitionInFlight || pageVC.transitionCoordinator != nil,
                      slotContentHash != nil {
                // Defer decision until the curl finishes so we can inspect the actually landed spread
                // without tearing it down if only off-screen pages changed mid-curl.
                coord.needsDataSourceRefresh = true
                coord.scheduleAsyncFlush()
            } else {
                if let visible = pageVC.viewControllers as? [NovelCurlSlotHostController<PageContent>] {
                    for host in visible {
                        host.applyTheme(theme)
                    }
                }
                coord.needsDeferredSync = true
                coord.scheduleAsyncFlush()
            }
        }

        if hasNewTurnRequest, turnRequest.direction != 0 {
            coord.pendingTurnDirection = turnRequest.direction
            coord.scheduleAsyncFlush()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate, UIGestureRecognizerDelegate {
        var parent: NovelPageCurlView
        weak var pageVC: UIPageViewController?
        weak var boundaryPanRecognizer: UIPanGestureRecognizer?

        var isTransitionInFlight = false
        var transitionStartedAt: CFAbsoluteTime = 0
        var transitionGeneration: UInt64 = 0
        var pendingTurnDirection: Int = 0
        var needsDeferredSync = false
        var needsDataSourceRefresh = false
        var deferredStartSlotOverride: Int?
        var hasScheduledAsyncFlush = false
        private var isSyncingControllers = false
        var lastSyncedStartSlot: Int = 0
        var lastContentVersion: Int = 0
        var lastTotalSlotCount: Int = 1
        var lastTheme: NovelReaderTheme = .auto
        var lastTurnToken: UInt64 = 0

        init(parent: NovelPageCurlView) {
            self.parent = parent
            self.lastTheme = parent.theme
        }

        func resolvedSlotHash(for slotIndex: Int) -> Int {
            parent.slotContentHash?(slotIndex) ?? parent.contentVersion
        }

        func visibleControllersMatchLatest(
            on pageVC: UIPageViewController,
            expectedStart: Int
        ) -> Bool {
            guard let hosts = pageVC.viewControllers as? [NovelCurlSlotHostController<PageContent>] else {
                return false
            }
            let expectedCount = parent.isTwoColumn ? 2 : 1
            guard hosts.count == expectedCount else { return false }
            let expectedSlots = parent.isTwoColumn ? [expectedStart, expectedStart + 1] : [expectedStart]
            for (host, expectedSlot) in zip(hosts, expectedSlots) {
                guard host.slotIndex == expectedSlot,
                      host.contentHash == resolvedSlotHash(for: expectedSlot) else {
                    return false
                }
            }
            return true
        }

        private func refreshDataSourceNeighbors(on pageVC: UIPageViewController) {
            guard !isSyncingControllers,
                  !isTransitionInFlight,
                  pageVC.transitionCoordinator == nil else {
                needsDataSourceRefresh = true
                scheduleAsyncFlush()
                return
            }
            lastContentVersion = parent.contentVersion
            lastTotalSlotCount = parent.totalSlotCount
            needsDataSourceRefresh = false
            // Clearing & re-assigning dataSource invalidates UIPageViewController's cached neighbor pages
            // without destroying or flashing the currently visible spread controllers.
            pageVC.dataSource = nil
            pageVC.dataSource = self; macRecordNeighborHashes(around: currentAlignedStartSlot())
        }

        private func alignedStartSlot(for rawSlot: Int) -> Int {
            let expectedCount = parent.isTwoColumn ? 2 : 1
            let maxStart = max(0, parent.totalSlotCount - expectedCount)
            let safeStart = min(max(0, rawSlot), maxStart)
            return parent.isTwoColumn ? (safeStart - (safeStart % 2)) : safeStart
        }

        private func currentAlignedStartSlot() -> Int {
            let currentStart = (pageVC?.viewControllers?.first as? NovelCurlSlotHostController<PageContent>)?.slotIndex
                ?? lastSyncedStartSlot
            return parent.isTwoColumn ? (currentStart - (currentStart % 2)) : currentStart
        }

        func clearStaleTransitionFlagIfNeeded(on pageVC: UIPageViewController) {
            if isTransitionInFlight,
               pageVC.transitionCoordinator == nil,
               (CFAbsoluteTimeGetCurrent() - transitionStartedAt) > 0.9 {
                isTransitionInFlight = false
            }
        }

        func scheduleAsyncFlush() {
            guard !hasScheduledAsyncFlush else { return }
            hasScheduledAsyncFlush = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.hasScheduledAsyncFlush = false
                self.flushPendingWorkIfReady()
            }
        }

        func flushPendingWorkIfReady() {
            guard let pageVC else { return }
            clearStaleTransitionFlagIfNeeded(on: pageVC)
            guard !isSyncingControllers, !isTransitionInFlight, pageVC.transitionCoordinator == nil else { return }

            if needsDeferredSync {
                let targetStart = deferredStartSlotOverride ?? parent.normalizedCurrentStart
                let alignedTarget = alignedStartSlot(for: targetStart)
                if parent.theme == lastTheme,
                   parent.slotContentHash != nil,
                   visibleControllersMatchLatest(on: pageVC, expectedStart: alignedTarget) {
                    lastSyncedStartSlot = alignedTarget
                    needsDeferredSync = false
                    deferredStartSlotOverride = nil
                    refreshDataSourceNeighbors(on: pageVC)
                } else {
                    syncControllersWithoutAnimation(
                        startSlot: targetStart,
                        on: pageVC,
                        preserveStartSlotIfDeferred: deferredStartSlotOverride != nil
                    )
                }
            } else if needsDataSourceRefresh {
                let targetStart = deferredStartSlotOverride ?? parent.normalizedCurrentStart
                let alignedTarget = alignedStartSlot(for: targetStart)
                if parent.slotContentHash != nil,
                   !visibleControllersMatchLatest(on: pageVC, expectedStart: alignedTarget) {
                    syncControllersWithoutAnimation(
                        startSlot: alignedTarget,
                        on: pageVC,
                        preserveStartSlotIfDeferred: deferredStartSlotOverride != nil
                    )
                } else {
                    refreshDataSourceNeighbors(on: pageVC)
                }
            }

            if pendingTurnDirection != 0 {
                let queued = pendingTurnDirection
                pendingTurnDirection = 0
                performAnimatedTurn(direction: queued, on: pageVC)
            }
        }

        fileprivate func makeHost(slotIndex: Int) -> NovelCurlSlotHostController<PageContent> {
            NovelCurlSlotHostController(
                slotIndex: slotIndex,
                contentHash: resolvedSlotHash(for: slotIndex),
                isTwoColumn: parent.isTwoColumn,
                allowsTapZones: parent.allowsTapZones,
                leftTapRatio: parent.leftTapRatio,
                rightTapRatio: parent.rightTapRatio,
                theme: parent.theme,
                onTurnDirection: { [weak self] dir in
                    guard let self, let pageVC = self.pageVC else { return }
                    self.performAnimatedTurn(direction: dir, on: pageVC)
                },
                onCenterTap: { [weak self] in
                    self?.parent.onCenterTap()
                },
                content: parent.pageBuilder(slotIndex)
            )
        }

        func makeSpreadControllers(startSlot: Int) -> [UIViewController] {
            let maxStart = max(0, parent.totalSlotCount - (parent.isTwoColumn ? 2 : 1))
            let safeStart = min(max(0, startSlot), maxStart)
            let alignedStart = parent.isTwoColumn ? (safeStart - (safeStart % 2)) : safeStart
            if parent.isTwoColumn {
                return [makeHost(slotIndex: alignedStart), makeHost(slotIndex: alignedStart + 1)]
            }
            return [makeHost(slotIndex: alignedStart)]
        }

        func syncControllersWithoutAnimation(
            startSlot: Int,
            on pageVC: UIPageViewController,
            preserveStartSlotIfDeferred: Bool = false
        ) {
            let alignedStart = alignedStartSlot(for: startSlot)
            guard !isSyncingControllers, pageVC.transitionCoordinator == nil else {
                needsDeferredSync = true
                if preserveStartSlotIfDeferred {
                    deferredStartSlotOverride = alignedStart
                }
                scheduleAsyncFlush()
                return
            }
            let expectedCount = parent.isTwoColumn ? 2 : 1
            let vcs = makeSpreadControllers(startSlot: alignedStart)
            guard vcs.count == expectedCount else { return }
            isSyncingControllers = true
            defer { isSyncingControllers = false }
            if pageVC.isDoubleSided != parent.isTwoColumn {
                pageVC.isDoubleSided = parent.isTwoColumn
            }
            // Clear deferred-sync flags before calling `setViewControllers` so any synchronous
            // `viewDidLayoutSubviews -> onLayoutReady -> flushPendingWorkIfReady` cannot re-enter.
            lastSyncedStartSlot = alignedStart
            lastContentVersion = parent.contentVersion
            lastTotalSlotCount = parent.totalSlotCount
            lastTheme = parent.theme
            needsDeferredSync = false
            needsDataSourceRefresh = false
            deferredStartSlotOverride = nil
            pageVC.setViewControllers(vcs, direction: .forward, animated: false); macRecordNeighborHashes(around: alignedStart)
        }

        // 用户决策：后台译文/内容刷新在 3D 仿真翻页动画期间触发延后同步时，不得吞掉已完成的翻页并弹回旧页；
        // 若落地页本身内容未变动（仅屏幕外后续页预译完成），直接刷新 dataSource 邻居缓存而不销毁重建当前页，杜绝落地闪烁。
        private func finishTransition(
            completed: Bool,
            destinationRawSlot: Int?,
            on pageVC: UIPageViewController?
        ) {
            if needsDeferredSync || needsDataSourceRefresh {
                let previousSyncedStart = lastSyncedStartSlot
                let hasExternalJump = parent.normalizedCurrentStart != previousSyncedStart
                if completed, !hasExternalJump, let rawSlot = destinationRawSlot {
                    let aligned = alignedStartSlot(for: rawSlot)
                    let committed = min(aligned, max(0, parent.totalPages - 1))
                    parent.onCommitPageIndex(committed)
                    if let pageVC {
                        if parent.theme == lastTheme,
                           parent.slotContentHash != nil,
                           visibleControllersMatchLatest(on: pageVC, expectedStart: aligned) {
                            lastSyncedStartSlot = aligned
                            needsDeferredSync = false
                            deferredStartSlotOverride = nil
                            refreshDataSourceNeighbors(on: pageVC)
                        } else {
                            syncControllersWithoutAnimation(
                                startSlot: aligned,
                                on: pageVC,
                                preserveStartSlotIfDeferred: true
                            )
                        }
                    } else {
                        lastSyncedStartSlot = aligned
                        lastContentVersion = parent.contentVersion
                        lastTotalSlotCount = parent.totalSlotCount
                        lastTheme = parent.theme
                        needsDeferredSync = false
                        needsDataSourceRefresh = false
                        deferredStartSlotOverride = nil
                    }
                    if aligned != previousSyncedStart, pendingTurnDirection != 0 {
                        scheduleAsyncFlush()
                    } else {
                        pendingTurnDirection = 0
                    }
                } else {
                    pendingTurnDirection = 0
                    deferredStartSlotOverride = nil
                    if let pageVC {
                        let fallbackStart = alignedStartSlot(for: parent.normalizedCurrentStart)
                        if !hasExternalJump,
                           parent.theme == lastTheme,
                           parent.slotContentHash != nil,
                           visibleControllersMatchLatest(on: pageVC, expectedStart: fallbackStart) {
                            lastSyncedStartSlot = fallbackStart
                            needsDeferredSync = false
                            refreshDataSourceNeighbors(on: pageVC)
                        } else {
                            syncControllersWithoutAnimation(startSlot: parent.normalizedCurrentStart, on: pageVC)
                        }
                    } else {
                        needsDeferredSync = false
                        needsDataSourceRefresh = false
                    }
                }
                return
            }

            if completed, let rawSlot = destinationRawSlot {
                let aligned = alignedStartSlot(for: rawSlot)
                lastSyncedStartSlot = aligned
                lastContentVersion = parent.contentVersion
                lastTotalSlotCount = parent.totalSlotCount
                lastTheme = parent.theme; macRecordNeighborHashes(around: aligned)
                let committed = min(aligned, max(0, parent.totalPages - 1))
                parent.onCommitPageIndex(committed)
            }
            guard let pageVC else { return }
            if pendingTurnDirection != 0 {
                let queued = pendingTurnDirection
                pendingTurnDirection = 0
                performAnimatedTurn(direction: queued, on: pageVC)
            }
        }

        func performAnimatedTurn(direction: Int, on pageVC: UIPageViewController) {
            guard direction != 0 else { return }
            clearStaleTransitionFlagIfNeeded(on: pageVC)
            if isTransitionInFlight || pageVC.transitionCoordinator != nil {
                // Coalesce a rapid follow-up tap so the next curl launches cleanly once the current curl settles.
                pendingTurnDirection = direction
                return
            }

            let step = parent.isTwoColumn ? 2 : 1
            let currentStart = (pageVC.viewControllers?.first as? NovelCurlSlotHostController<PageContent>)?.slotIndex
                ?? lastSyncedStartSlot
            let alignedCurrent = parent.isTwoColumn ? (currentStart - (currentStart % 2)) : currentStart
            let targetStart = alignedCurrent + (direction > 0 ? step : -step)
            let maxStart = max(0, parent.totalSlotCount - step)
            if targetStart < 0 {
                pendingTurnDirection = 0
                Task { @MainActor [weak self] in
                    self?.parent.onBoundaryTurn?(-1)
                }
                return
            }
            if targetStart > maxStart {
                pendingTurnDirection = 0
                Task { @MainActor [weak self] in
                    self?.parent.onBoundaryTurn?(1)
                }
                return
            }

            let targets = makeSpreadControllers(startSlot: targetStart)
            guard targets.count == step else { return }

            // Avoid animated UIPageViewController curl if not yet attached to a window or bounds are zero.
            let canAnimate = pageVC.view.window != nil
                && pageVC.view.bounds.width >= 1
                && pageVC.view.bounds.height >= 1
            if !canAnimate {
                isSyncingControllers = true
                defer { isSyncingControllers = false }
                lastSyncedStartSlot = targetStart
                lastContentVersion = parent.contentVersion
                lastTotalSlotCount = parent.totalSlotCount
                lastTheme = parent.theme
                needsDeferredSync = false
                needsDataSourceRefresh = false
                deferredStartSlotOverride = nil
                pageVC.setViewControllers(targets, direction: .forward, animated: false)
                let committed = min(targetStart, max(0, parent.totalPages - 1))
                DispatchQueue.main.async { [weak self] in
                    self?.parent.onCommitPageIndex(committed)
                }
                return
            }

            let navDir: UIPageViewController.NavigationDirection = direction > 0 ? .forward : .reverse
            isTransitionInFlight = true
            transitionStartedAt = CFAbsoluteTimeGetCurrent()
            transitionGeneration &+= 1
            let gen = transitionGeneration

            pageVC.setViewControllers(targets, direction: navDir, animated: true) { [weak self, weak pageVC] completed in
                guard let self, self.transitionGeneration == gen else { return }
                self.isTransitionInFlight = false
                self.finishTransition(
                    completed: completed,
                    destinationRawSlot: completed ? targetStart : nil,
                    on: pageVC
                )
            }
        }

        // MARK: - UIPageViewControllerDataSource

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? NovelCurlSlotHostController<PageContent> else { return nil }
            let prev = host.slotIndex - 1
            guard prev >= 0, prev < parent.totalSlotCount else { return nil }
            return makeHost(slotIndex: prev)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? NovelCurlSlotHostController<PageContent> else { return nil }
            let next = host.slotIndex + 1
            guard next >= 0, next < parent.totalSlotCount else { return nil }
            return makeHost(slotIndex: next)
        }

        // MARK: - UIPageViewControllerDelegate

        func pageViewController(
            _ pageViewController: UIPageViewController,
            spineLocationFor orientation: UIInterfaceOrientation
        ) -> UIPageViewController.SpineLocation {
            let expectedDoubleSided = parent.isTwoColumn
            let expectedCount = expectedDoubleSided ? 2 : 1
            if pageViewController.isDoubleSided != expectedDoubleSided {
                pageViewController.isDoubleSided = expectedDoubleSided
            }
            if (pageViewController.viewControllers?.count ?? 0) != expectedCount {
                let start = parent.normalizedCurrentStart
                let vcs = makeSpreadControllers(startSlot: start)
                if vcs.count == expectedCount {
                    pageViewController.setViewControllers(vcs, direction: .forward, animated: false)
                    lastSyncedStartSlot = start
                    lastContentVersion = parent.contentVersion
                    lastTotalSlotCount = parent.totalSlotCount
                    lastTheme = parent.theme
                }
            }
            return expectedDoubleSided ? .mid : .min
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            willTransitionTo pendingViewControllers: [UIViewController]
        ) {
            isTransitionInFlight = true
            transitionStartedAt = CFAbsoluteTimeGetCurrent()
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            isTransitionInFlight = false
            let destinationRawSlot: Int? = completed
                ? (pageViewController.viewControllers?.first as? NovelCurlSlotHostController<PageContent>)?.slotIndex
                : nil
            finishTransition(
                completed: completed,
                destinationRawSlot: destinationRawSlot,
                on: pageViewController
            )
        }

        // MARK: - Boundary Episode Drag Switching (.curl)

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if let pageVC {
                clearStaleTransitionFlagIfNeeded(on: pageVC)
            }
            guard gestureRecognizer === boundaryPanRecognizer,
                  let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view,
                  parent.onBoundaryTurn != nil,
                  !isTransitionInFlight else {
                return false
            }
            let loc = pan.location(in: view)
            // Yield left-edge swipe back to the navigation controller.
            guard loc.x >= 28 else { return false }
            let vel = pan.velocity(in: view)
            guard abs(vel.x) > abs(vel.y) * 1.15 else { return false }

            let currentStart = currentAlignedStartSlot()
            let maxStart = max(0, parent.totalSlotCount - (parent.isTwoColumn ? 2 : 1))
            if vel.x > 0 && currentStart <= 0 {
                return true
            }
            if vel.x < 0 && currentStart >= maxStart {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            guard gestureRecognizer === boundaryPanRecognizer else { return false }
            if otherGestureRecognizer is UIScreenEdgePanGestureRecognizer {
                return false
            }
            return true
        }

        @objc func handleBoundaryPan(_ pan: UIPanGestureRecognizer) {
            if let pageVC {
                clearStaleTransitionFlagIfNeeded(on: pageVC)
            }
            guard pan.state == .ended,
                  !isTransitionInFlight,
                  let view = pan.view else {
                return
            }
            let dx = pan.translation(in: view).x
            let vx = pan.velocity(in: view).x
            let currentStart = currentAlignedStartSlot()
            let maxStart = max(0, parent.totalSlotCount - (parent.isTwoColumn ? 2 : 1))
            if currentStart <= 0 && ((dx > 68 && vx >= -120) || (vx > 420 && dx > 16)) {
                parent.onBoundaryTurn?(-1)
            } else if currentStart >= maxStart && ((dx < -68 && vx <= 120) || (vx < -420 && dx < -16)) {
                parent.onBoundaryTurn?(1)
            }
        }
    }
}

/// UIKit-backed horizontal page-turn pan gesture for SwiftUI paged novel stages & previews.
///
/// Unlike SwiftUI's `DragGesture` (whose private recognizer is not a `UIPanGestureRecognizer` and
/// therefore bypasses `PixAPEdgeSwipeBackCoordinator.shouldBeRequiredToFailBy`), this native
/// `UIPanGestureRecognizer` rejects touches inside the physical left screen edge (`window.x < 28`)
/// at `shouldReceive(touch:)` and explicitly yields to every `UIScreenEdgePanGestureRecognizer`.
struct NovelHorizontalPagePanGesture: UIGestureRecognizerRepresentable {
    var leftEdgeExclusionWidth: CGFloat = 28
    var horizontalBias: CGFloat = 1.15
    let onChanged: (_ dx: CGFloat, _ dy: CGFloat) -> Void
    let onEnded: (_ dx: CGFloat, _ velocityX: CGFloat) -> Void
    let onCancelled: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var leftEdgeExclusionWidth: CGFloat
        var horizontalBias: CGFloat

        init(leftEdgeExclusionWidth: CGFloat, horizontalBias: CGFloat) {
            self.leftEdgeExclusionWidth = leftEdgeExclusionWidth
            self.horizontalBias = horizontalBias
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = touch.window else { return true }
            return touch.location(in: window).x >= leftEdgeExclusionWidth
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view else {
                return false
            }
            if let window = view.window, pan.location(in: window).x < leftEdgeExclusionWidth {
                return false
            }
            let vel = pan.velocity(in: view)
            let tr = pan.translation(in: view)
            let useVel = abs(vel.x) > 1 || abs(vel.y) > 1
            let dx = useVel ? vel.x : tr.x
            let dy = useVel ? vel.y : tr.y
            return abs(dx) > abs(dy) * horizontalBias
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer is UIScreenEdgePanGestureRecognizer
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(
            leftEdgeExclusionWidth: leftEdgeExclusionWidth,
            horizontalBias: horizontalBias
        )
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.leftEdgeExclusionWidth = leftEdgeExclusionWidth
        context.coordinator.horizontalBias = horizontalBias
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let view = recognizer.view
        let translation = recognizer.translation(in: view)
        let velocity = recognizer.velocity(in: view)
        switch recognizer.state {
        case .began, .changed:
            onChanged(translation.x, translation.y)
        case .ended:
            onEnded(translation.x, velocity.x)
        case .cancelled, .failed:
            onCancelled()
        default:
            break
        }
    }
}
