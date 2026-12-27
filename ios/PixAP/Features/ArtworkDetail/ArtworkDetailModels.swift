import Foundation
import PixAPCore
import SwiftUI
import UIKit

/// Full detail payload produced by `NativeCoreService.fetchArtworkDetail(id:)` for a single artwork.
struct ArtworkDetailPayload: Codable, Hashable, Sendable {
    struct PageImage: Codable, Hashable, Sendable {
        let lowPreviewPath: String?
        let lowPreviewUrl: String?
        let previewPath: String?
        let previewUrl: String?
        let canonicalPreviewUrl: String?
        let originalPath: String?
        let originalUrl: String?
        let width: Int
        let height: Int

        init(
            lowPreviewPath: String? = nil,
            lowPreviewUrl: String? = nil,
            previewPath: String?,
            previewUrl: String?,
            canonicalPreviewUrl: String? = nil,
            originalPath: String?,
            originalUrl: String?,
            width: Int,
            height: Int
        ) {
            self.lowPreviewPath = lowPreviewPath
            self.lowPreviewUrl = lowPreviewUrl
            self.previewPath = previewPath
            self.previewUrl = previewUrl
            self.canonicalPreviewUrl = canonicalPreviewUrl
            self.originalPath = originalPath
            self.originalUrl = originalUrl
            self.width = width
            self.height = height
        }
    }

    struct TagItem: Codable, Hashable, Sendable {
        let name: String
        let translatedName: String?
    }

    struct UgoiraFrame: Codable, Hashable, Sendable {
        let path: String?
        let url: String?
        let delayMs: Int
    }

    let id: Int
    let title: String
    let caption: String
    let authorId: Int
    let authorName: String
    let authorAvatarPath: String?
    let authorAvatarUrl: String?
    var isFollowed: Bool
    var isBookmarked: Bool
    var totalBookmarks: Int
    let totalView: Int
    var totalComments: Int?
    let createDate: String
    let width: Int
    let height: Int
    let expectedPageCount: Int?
    let isAI: Bool
    let isUgoira: Bool
    let isNsfw: Bool
    let nsfwMode: String
    let zoomIsOriginal: Bool?
    let pages: [PageImage]
    let tags: [TagItem]
    let tools: [String]?
    let seriesId: Int?
    let seriesTitle: String?
    let ugoiraFrames: [UgoiraFrame]?
    var related: [ArtworkCardItem]?

    /// Lightweight initial placeholder constructed directly from a feed card so
    /// the detail screen can render frame 0 immediately before full detail finishes loading.
    static func fromCard(_ card: ArtworkCardItem, nsfwMode: String) -> ArtworkDetailPayload {
        // Resolve real aspect ratio from RAM-cached card image if the card only carried
        // generic placeholder dimensions (e.g., History or Spotlight entries).
        var resolvedW = max(card.width, 1)
        var resolvedH = max(card.height, 1)
        let looksLikePlaceholder = (resolvedW == 1000 && (resolvedH == 1000 || resolvedH == 1080))
        if looksLikePlaceholder,
           !Self.isCroppedSquareThumbnail(path: card.imagePath, url: card.imageUrl),
           let cached = NativeArtworkImageLoader.shared.cachedImage(
               path: card.imagePath,
               url: card.imageUrl,
               blurred: false
           ),
           cached.size.width > 1, cached.size.height > 1 {
            resolvedW = max(1, Int(round(cached.size.width * cached.scale)))
            resolvedH = max(1, Int(round(cached.size.height * cached.scale)))
        }
        return ArtworkDetailPayload(
            id: card.id,
            title: card.title,
            caption: "",
            authorId: card.authorId,
            authorName: card.authorName,
            authorAvatarPath: nil,
            authorAvatarUrl: nil,
            isFollowed: false,
            isBookmarked: card.isBookmarked,
            totalBookmarks: 0,
            totalView: 0,
            totalComments: nil,
            createDate: "",
            width: resolvedW,
            height: resolvedH,
            expectedPageCount: max(1, card.pageCount),
            isAI: card.isAI,
            isUgoira: card.isUgoira,
            isNsfw: card.nsfw,
            nsfwMode: nsfwMode,
            zoomIsOriginal: nil,
            pages: [
                PageImage(
                    lowPreviewPath: nil,
                    lowPreviewUrl: nil,
                    previewPath: card.imagePath,
                    previewUrl: card.imageUrl,
                    originalPath: card.imagePath,
                    originalUrl: card.imageUrl,
                    width: resolvedW,
                    height: resolvedH
                )
            ],
            tags: card.tags.map { TagItem(name: $0, translatedName: nil) },
            tools: nil,
            seriesId: nil,
            seriesTitle: nil,
            ugoiraFrames: nil,
            related: nil
        )
    }
    /// Returns `true` when the thumbnail URL/path appears to be a center-cropped Pixiv square
    /// preview (`_square1200`, `c/360x360`, `c/240x240`, etc.) whose aspect ratio is 1:1
    /// regardless of the artwork's true dimensions.
    static func isCroppedSquareThumbnail(path: String?, url: String?) -> Bool {
        let candidate = (url ?? path ?? "").lowercased()
        guard !candidate.isEmpty else { return false }
        return candidate.contains("_square")
            || candidate.contains("/c/360x360")
            || candidate.contains("/c/240x240")
            || candidate.contains("/c/128x128")
    }
}

/// Pure scroll-anchor helper used when an artwork detail page adjusts its aspect ratio
/// after loading its real bitmap.
enum ArtworkDetailScrollAnchor {
    /// Compensates `scrollView.contentOffset.y` ONLY when the user has already scrolled
    /// away from the top AND the resized page begins strictly above the current viewport top.
    /// Returns the newly applied `contentOffset.y` if an adjustment was made, or `nil` otherwise.
    @MainActor
    @discardableResult
    static func applyPageResizeCompensation(
        in scrollView: UIScrollView,
        pageMinYInScroll: CGFloat,
        oldHeight: CGFloat,
        newHeight: CGFloat
    ) -> CGFloat? {
        guard oldHeight > 1 else { return nil }
        let delta = newHeight - oldHeight
        guard abs(delta) > 0.5 else { return nil }

        let minOffsetY = -scrollView.contentInset.top
        let currentY = scrollView.contentOffset.y
        // Never push the viewport away from the top while resting at the top
        // (e.g., page 0 resolving from a placeholder/square thumbnail to its real portrait ratio).
        guard currentY > minOffsetY + 4 else { return nil }
        // Only compensate pages whose top edge sits strictly above the current viewport top.
        guard pageMinYInScroll < currentY - 1 else { return nil }

        scrollView.layoutIfNeeded()
        let maxOffsetY = max(
            minOffsetY,
            scrollView.contentSize.height - scrollView.bounds.height + scrollView.contentInset.bottom
        )
        let targetY = min(max(minOffsetY, currentY + delta), maxOffsetY)
        guard abs(targetY - currentY) > 0.5 else { return nil }
        scrollView.contentOffset.y = targetY
        return targetY
    }
}

/// Protocol implemented by feed view controllers (`HomeFeedViewController`,
/// `RankingViewController`, etc.) that can present `ArtworkPagerViewController`
/// with a live, dynamic zoom transition source view.
protocol ArtworkZoomSourceProviding: AnyObject {
    func sourceImageView(forArtworkID id: Int) -> UIView?
    func requestMoreArtworksForPager()
}

/// Validates a candidate `.zoom` transition source view before handing it to UIKit.
/// Returning a detached, hidden, zero-sized, or cross-window view causes UIKit's
/// `-[UIView(UIMorphableInternal) _morphPreviewFromCurrentState:]` assertion crash on iOS 26+.
@MainActor
enum PixAPZoomTransitionValidator {
    static func validSourceView(_ candidate: UIView?, in expectedWindow: UIWindow? = nil) -> UIView? {
        guard let view = candidate,
              let win = view.window,
              !win.isHidden else {
            return nil
        }
        if let expectedWindow, win !== expectedWindow {
            return nil
        }
        guard view.bounds.width >= 1, view.bounds.height >= 1 else {
            return nil
        }
        var cursor: UIView? = view
        while let current = cursor {
            if current.isHidden || current.alpha <= 0.01 || current.bounds.width < 1 || current.bounds.height < 1 {
                return nil
            }
            cursor = current.superview
        }
        let rectInWindow = view.convert(view.bounds, to: win)
        guard !rectInWindow.isNull,
              !rectInWindow.isInfinite,
              rectInWindow.width >= 1,
              rectInWindow.height >= 1,
              rectInWindow.origin.x.isFinite,
              rectInWindow.origin.y.isFinite else {
            return nil
        }
        return view
    }
}

// MARK: - Native Novel `.zoom` 一镜到底 Transition Registry & Presenter

/// Tracks live UIView anchors attached to SwiftUI novel cards (`NovelCardRowView`,
/// `HomeContinueNovelCardView`, `NovelHistoryEditorialRowView`, etc.) so opening
/// `NovelReaderViewController` gets native iOS `.zoom` 一镜到底 transitions safely.
// 用户决策：小说打开与返回统一支持原生 `.zoom` 一镜到底转场，且所有 sourceView 经严格可见性校验杜绝 UIKit 断言闪退。
@MainActor
final class NovelZoomSourceRegistry {
    static let shared = NovelZoomSourceRegistry()

    private final class WeakViewBox {
        weak var view: UIView?
        let group: String
        init(_ view: UIView, group: String) { self.view = view; self.group = group }
    }

    private var anchors: [Int: [WeakViewBox]] = [:]

    private init() {}

    func register(_ view: UIView, forNovelID id: Int, group: String = "default") {
        guard id > 0 else { return }
        var list = (anchors[id] ?? []).filter { $0.view != nil && $0.view !== view }
        list.append(WeakViewBox(view, group: group))
        anchors[id] = list
    }

    func unregister(_ view: UIView, forNovelID id: Int) {
        guard var list = anchors[id] else { return }
        list.removeAll { $0.view == nil || $0.view === view }
        if list.isEmpty {
            anchors.removeValue(forKey: id)
        } else {
            anchors[id] = list
        }
    }

    func validSourceView(
        forNovelID id: Int,
        in window: UIWindow,
        preferredContainer: UIView? = nil,
        preferredGroup: String? = nil
    ) -> UIView? {
        guard var list = anchors[id] else { return nil }
        list.removeAll { $0.view == nil }
        anchors[id] = list.isEmpty ? nil : list

        func pick(matchingGroup targetGroup: String?) -> UIView? {
            var fallback: UIView?
            for box in list.reversed() {
                if let targetGroup, box.group != targetGroup { continue }
                guard let candidate = PixAPZoomTransitionValidator.validSourceView(box.view, in: window) else {
                    continue
                }
                let frameInWindow = candidate.convert(candidate.bounds, to: window)
                guard frameInWindow.intersects(window.bounds) else { continue }
                if let container = preferredContainer, candidate.isDescendant(of: container) {
                    return candidate
                }
                if fallback == nil { fallback = candidate }
            }
            return fallback
        }

        if let preferredGroup, let exact = pick(matchingGroup: preferredGroup) {
            return exact
        }
        return pick(matchingGroup: nil)
    }
}

private final class NovelZoomAnchorUIView: UIView {
    var registeredNovelID: Int = 0
    var registeredGroup: String = "default"

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func bind(novelID: Int, group: String) {
        guard registeredNovelID != novelID || registeredGroup != group else {
            if window != nil && novelID > 0 {
                NovelZoomSourceRegistry.shared.register(self, forNovelID: novelID, group: group)
            }
            return
        }
        if registeredNovelID > 0 {
            NovelZoomSourceRegistry.shared.unregister(self, forNovelID: registeredNovelID)
        }
        registeredNovelID = novelID
        registeredGroup = group
        if window != nil && novelID > 0 {
            NovelZoomSourceRegistry.shared.register(self, forNovelID: novelID, group: group)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard registeredNovelID > 0 else { return }
        if window != nil {
            NovelZoomSourceRegistry.shared.register(self, forNovelID: registeredNovelID, group: registeredGroup)
        } else {
            NovelZoomSourceRegistry.shared.unregister(self, forNovelID: registeredNovelID)
        }
    }
}

private struct NovelZoomAnchorRepresentable: UIViewRepresentable {
    let novelID: Int
    let group: String

    func makeUIView(context: Context) -> NovelZoomAnchorUIView {
        let view = NovelZoomAnchorUIView()
        view.bind(novelID: novelID, group: group)
        return view
    }

    func updateUIView(_ uiView: NovelZoomAnchorUIView, context: Context) {
        uiView.bind(novelID: novelID, group: group)
    }

    static func dismantleUIView(_ uiView: NovelZoomAnchorUIView, coordinator: ()) {
        if uiView.registeredNovelID > 0 {
            NovelZoomSourceRegistry.shared.unregister(uiView, forNovelID: uiView.registeredNovelID)
            uiView.registeredNovelID = 0
        }
    }
}

extension View {
    /// Registers this SwiftUI novel cover's bounds as a live `.zoom` 一镜到底 transition anchor.
    func novelZoomSource(id: Int, group: String = "default") -> some View {
        background(NovelZoomAnchorRepresentable(novelID: id, group: group))
    }

    /// Registers this SwiftUI author avatar's bounds as a live `.zoom` 一镜到底 anchor for `UserProfileViewController`.
    func profileZoomSource(userId: Int) -> some View {
        background(ProfileZoomAnchorRepresentable(userId: userId))
    }
}

@MainActor
enum NovelReadingProgressRatioStore {
    private static let keyPrefix = "pixap.novel_progress_ratio."
    private static let maxEntries = 100

    private static func storageKey() -> String {
        let s = PixAPRuntime.shared.auth.activeScopeSnapshot
        return "\(keyPrefix)\(s.isDemoMode ? "demo" : "live").\(s.userId ?? "guest")"
    }

    private static func orderStorageKey(for baseKey: String) -> String {
        "\(baseKey).order"
    }

    static func progress(forNovelId novelId: Int) -> Double? {
        guard novelId > 0 else { return nil }
        guard let dict = UserDefaults.standard.dictionary(forKey: storageKey()) as? [String: Double],
              let val = dict["\(novelId)"], val.isFinite, val > 0 else { return nil }
        return min(max(val, 0.01), 1.0)
    }

    static func save(ratio: Double, forNovelId novelId: Int) {
        guard novelId > 0, ratio.isFinite, ratio > 0 else { return }
        let clamped = min(max(ratio, 0.01), 1.0)
        let key = storageKey()
        let orderKey = orderStorageKey(for: key)
        let idKey = "\(novelId)"
        var dict = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        var order = (UserDefaults.standard.stringArray(forKey: orderKey) ?? []).filter { dict[$0] != nil }
        if order.count < dict.count {
            let known = Set(order)
            let legacyKeys = dict.keys.filter { !known.contains($0) }.sorted()
            order.insert(contentsOf: legacyKeys, at: 0)
        }
        dict[idKey] = clamped
        order.removeAll { $0 == idKey }
        order.append(idKey)
        if order.count > maxEntries {
            let overflow = order.count - maxEntries
            let evicted = order.prefix(overflow)
            for oldKey in evicted {
                dict.removeValue(forKey: oldKey)
            }
            order.removeFirst(overflow)
        }
        UserDefaults.standard.set(dict, forKey: key)
        UserDefaults.standard.set(order, forKey: orderKey)
    }
}

@MainActor
enum PixAPNovelZoomPresenter {
    private static var lastPresentUptime: TimeInterval = 0

    static func present(
        novelId: Int,
        preloadedNovel: PixivNovel?,
        startInReader: Bool = false,
        allowAI: Bool = false,
        from presenter: UIViewController,
        preferNavigationPush: Bool = false,
        sourceGroup: String? = nil,
        explicitSourceProvider: (() -> UIView?)? = nil
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPresentUptime >= 0.35 else { return }
        if !preferNavigationPush {
            guard presenter.presentedViewController == nil,
                  !presenter.isBeingDismissed,
                  presenter.transitionCoordinator == nil else { return }
        }
        lastPresentUptime = now

        let reader = NovelReaderViewController(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            startInReader: startInReader,
            allowAI: allowAI
        )
        let resolveSource: () -> UIView? = { [weak presenter] in
            guard let presenter, let win = presenter.viewIfLoaded?.window else { return nil }
            if let explicit = explicitSourceProvider?(),
               let valid = PixAPZoomTransitionValidator.validSourceView(explicit, in: win) {
                let rect = valid.convert(valid.bounds, to: win)
                if rect.intersects(win.bounds) { return valid }
            }
            return NovelZoomSourceRegistry.shared.validSourceView(
                forNovelID: novelId,
                in: win,
                preferredContainer: presenter.viewIfLoaded,
                preferredGroup: sourceGroup
            )
        }
        reader.zoomSourceProvider = resolveSource

        if preferNavigationPush, let nav = presenter.navigationController {
            let options = makeZoomOptions(for: reader, nav: nil)
            reader.preferredTransition = .zoom(options: options) { _ in resolveSource() }
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil)
            nav.pushViewController(reader, animated: true)
            return
        }

        let nav = UINavigationController(rootViewController: reader)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        // 用户决策：采用原生 `.zoom` 一镜到底呈现小说详情时，禁止叠加 modal 根部旧侧滑协调器（仅保留子页 push 边缘返回），避免与 `.zoom` 退场冲突导致返回失灵。
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        let options = makeZoomOptions(for: reader, nav: nav)
        nav.preferredTransition = .zoom(options: options) { _ in resolveSource() }
        presenter.present(nav, animated: true)
    }

    // 用户决策：小说详情页与插画详情页保持一致的交互返回机制（到顶下滑返回、左侧边缘返回、右侧边缘返回），且正文阅读态不抢占翻页/滚动手势。
    private static func makeZoomOptions(
        for reader: NovelReaderViewController,
        nav: UINavigationController?
    ) -> UIViewController.Transition.ZoomOptions {
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak reader, weak nav] context in
            if let nav {
                if nav.viewControllers.count > 1 || nav.presentedViewController != nil { return false }
            }
            // Resolve live top reader so `switchToNovel` episode replacement keeps `.zoom` dismiss intact.
            guard let activeReader = (nav?.topViewController as? NovelReaderViewController) ?? reader else {
                return false
            }
            guard !activeReader.viewModel.isReadingModeActive,
                  !activeReader.readingEdgeExitState.hasPresentedSheet,
                  activeReader.presentedViewController == nil else {
                return false
            }
            // Never steal touches on the top floating chrome bar (back/bookmark/share buttons).
            if context.location.y <= activeReader.view.safeAreaInsets.top + 64 {
                return false
            }
            let dx = context.velocity.dx
            let dy = context.velocity.dy
            let absDx = abs(dx)
            let absDy = abs(dy)
            let nativeLeftWidth = PixAPZoomEdgeHotZoneGateGesture.nativeSystemLeftEdgeWidth

            if activeReader.zoomEdgeGate?.activeEdge == .right || (dx < 0 && absDx >= absDy * 0.6) {
                return false
            }
            let isNativeLeftEdge = (activeReader.zoomEdgeGate?.activeEdge == .left
                && (activeReader.zoomEdgeGate?.touchDownLocation.x ?? 999) <= nativeLeftWidth)
                || context.location.x <= nativeLeftWidth
            if isNativeLeftEdge && ((dx > 0 && dx >= absDy * 0.6) || (context.willBegin && dx >= 0 && absDy < 1)) {
                return true
            }
            if activeReader.zoomEdgeGate?.activeEdge == .left {
                return false
            }
            guard context.willBegin else { return false }
            let isDownward = (dy > 0 && dy >= absDx * 0.5) || (dy >= 0 && absDx < 1)
            return isDownward && activeReader.isOverviewCurrentlyScrolledToTop(at: context.location)
        }
        return options
    }
}

extension NovelReaderViewController {
    func installOverviewZoomEdgeGateIfNeeded() {
        guard zoomEdgeGate == nil else { return }
        let gate = PixAPZoomEdgeHotZoneGateGesture(target: self, action: #selector(handleOverviewZoomEdgeGate(_:)))
        gate.delegate = self
        gate.isLeftEdgeEnabled = { [weak self] in self?.canUseOverviewZoomEdgeDismiss() == true }
        gate.isRightEdgeEnabled = { [weak self] in
            guard let self, self.canUseOverviewZoomEdgeDismiss() else { return false }
            return PixAPRuntime.shared.settings.artworkRightEdgeBack
        }
        gate.isLocationBlocked = { [weak self] loc in
            guard let self else { return false }
            return loc.y <= self.view.safeAreaInsets.top + 64
        }
        view.addGestureRecognizer(gate)
        zoomEdgeGate = gate
    }

    func canUseOverviewZoomEdgeDismiss() -> Bool {
        guard let nav = navigationController, nav.preferredTransition != nil, nav.viewControllers.count <= 1 else { return false }
        guard nav.presentedViewController == nil, !zoomEdgeDismissDriver.isTransitioning else { return false }
        return !viewModel.isReadingModeActive && !readingEdgeExitState.hasPresentedSheet && presentedViewController == nil
    }

    /// Queries the live SwiftUI `ScrollView`'s underlying `UIScrollView` so pull-down dismiss
    /// never stalls on stale SwiftUI state after returning from reading mode.
    func isOverviewCurrentlyScrolledToTop(at pointInView: CGPoint? = nil) -> Bool {
        var verticalScrollViews: [UIScrollView] = []
        func collect(from root: UIView) {
            for sub in root.subviews {
                guard !sub.isHidden, sub.alpha > 0.01 else { continue }
                if let sv = sub as? UIScrollView,
                   sv.isScrollEnabled,
                   sv.bounds.height > 100,
                   sv.contentSize.height > sv.bounds.height + 1 {
                    verticalScrollViews.append(sv)
                }
                collect(from: sub)
            }
        }
        collect(from: view)
        guard !verticalScrollViews.isEmpty else {
            return true
        }
        if let point = pointInView {
            for sv in verticalScrollViews.reversed() {
                let pt = sv.convert(point, from: view)
                if sv.bounds.contains(pt) {
                    return (sv.contentOffset.y + sv.adjustedContentInset.top) <= 6
                }
            }
        }
        return verticalScrollViews.allSatisfy { ($0.contentOffset.y + $0.adjustedContentInset.top) <= 6 }
    }

    @objc func handleOverviewZoomEdgeGate(_ gate: PixAPZoomEdgeHotZoneGateGesture) {
        guard let host = navigationController else { return }
        // `zoomEdgeDismissDriver.handleGate` clears `host.preferredTransition` during `.began`
        // to run the interactive dismissal; `.changed`/`.ended`/`.cancelled` MUST still reach it.
        guard host.preferredTransition != nil || zoomEdgeDismissDriver.isTransitioning else { return }
        zoomEdgeDismissDriver.handleGate(
            gate, in: host, heroAlignment: .top,
            sourceViewProvider: { [weak self] in self?.zoomSourceProvider?() }
        )
    }

    func installFloatingBackButton() {
        var config = UIButton.Configuration.glass()
        config.cornerStyle = .capsule
        config.image = UIImage(
            systemName: "chevron.backward",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        config.baseForegroundColor = .label
        config.contentInsets = .zero
        floatingBackButton.configuration = config
        floatingBackButton.translatesAutoresizingMaskIntoConstraints = false
        floatingBackButton.accessibilityLabel = PixAPL10n.text("back", language: PixAPRuntime.shared.settings.language, fallback: "返回")
        floatingBackButton.addTarget(self, action: #selector(handleFloatingBackTapped), for: .touchUpInside)
        view.addSubview(floatingBackButton)
        NSLayoutConstraint.activate([
            floatingBackButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            floatingBackButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            floatingBackButton.widthAnchor.constraint(equalToConstant: 40),
            floatingBackButton.heightAnchor.constraint(equalToConstant: 40),
        ])
        syncFloatingBackButton(chromeHidden: startWithChromeHidden, animated: false)
    }

    func syncFloatingBackButton(chromeHidden: Bool, animated: Bool) {
        isReaderChromeHidden = chromeHidden
        let shouldShow = !viewModel.isReadingModeActive || !chromeHidden
        let targetStyle: UIUserInterfaceStyle = viewModel.isReadingModeActive
            ? viewModel.readerTheme.uiUserInterfaceStyle
            : .unspecified
        if floatingBackButton.overrideUserInterfaceStyle != targetStyle {
            floatingBackButton.overrideUserInterfaceStyle = targetStyle
        }
        let dragOffsetX: CGFloat = (viewModel.isReadingModeActive && readingEdgeExitState.isDragging)
            ? readingEdgeExitState.offsetX
            : 0
        let targetTransform: CGAffineTransform = shouldShow
            ? (dragOffsetX > 0 ? CGAffineTransform(translationX: dragOffsetX, y: 0) : .identity)
            : CGAffineTransform(translationX: dragOffsetX, y: -24)
        floatingBackButton.isUserInteractionEnabled = shouldShow
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBackButton.alpha = shouldShow ? 1 : 0
                self.floatingBackButton.transform = targetTransform
            }
        } else {
            floatingBackButton.alpha = shouldShow ? 1 : 0
            floatingBackButton.transform = targetTransform
        }
    }

    @objc func handleFloatingBackTapped() {
        if viewModel.isReadingModeActive {
            isOverviewScrolledToTop = true
            readingEdgeExitState.exitCommitTick &+= 1
            syncFloatingBackButton(chromeHidden: false, animated: true)
        } else {
            handleClose()
        }
    }

    func isTouchInsideControl(_ touch: UITouch) -> Bool {
        var cursor = touch.view
        while let current = cursor {
            if current is UIControl { return true }
            cursor = current.superview
        }
        return false
    }
}

// MARK: - Profile & Series `.zoom` 一镜到底 + Left/Right/Pull-Down Interactive Dismiss

@MainActor
final class ProfileZoomSourceRegistry {
    static let shared = ProfileZoomSourceRegistry()
    private final class Box { weak var view: UIView?; init(_ v: UIView) { view = v } }
    private var anchors: [Int: [Box]] = [:]
    private init() {}

    func register(_ view: UIView, forUserId id: Int) {
        guard id > 0 else { return }
        var list = (anchors[id] ?? []).filter { $0.view != nil && $0.view !== view }
        list.append(Box(view))
        anchors[id] = list
    }

    func unregister(_ view: UIView, forUserId id: Int) {
        guard var list = anchors[id] else { return }
        list.removeAll { $0.view == nil || $0.view === view }
        anchors[id] = list.isEmpty ? nil : list
    }

    func validSourceView(forUserId id: Int, in window: UIWindow, preferredContainer: UIView? = nil) -> UIView? {
        guard var list = anchors[id] else { return nil }
        list.removeAll { $0.view == nil }
        anchors[id] = list.isEmpty ? nil : list
        var fallback: UIView?
        for box in list.reversed() {
            guard let v = PixAPZoomTransitionValidator.validSourceView(box.view, in: window) else { continue }
            guard v.convert(v.bounds, to: window).intersects(window.bounds) else { continue }
            if let container = preferredContainer, v.isDescendant(of: container) { return v }
            if fallback == nil { fallback = v }
        }
        return fallback
    }
}

private final class ProfileZoomAnchorUIView: UIView {
    var userId: Int = 0
    override init(frame: CGRect) { super.init(frame: frame); backgroundColor = .clear; isUserInteractionEnabled = false }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    func bind(userId id: Int) {
        guard userId != id else { if window != nil && id > 0 { ProfileZoomSourceRegistry.shared.register(self, forUserId: id) }; return }
        if userId > 0 { ProfileZoomSourceRegistry.shared.unregister(self, forUserId: userId) }
        userId = id
        if window != nil && id > 0 { ProfileZoomSourceRegistry.shared.register(self, forUserId: id) }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard userId > 0 else { return }
        if window != nil { ProfileZoomSourceRegistry.shared.register(self, forUserId: userId) }
        else { ProfileZoomSourceRegistry.shared.unregister(self, forUserId: userId) }
    }
}

private struct ProfileZoomAnchorRepresentable: UIViewRepresentable {
    let userId: Int
    func makeUIView(context: Context) -> ProfileZoomAnchorUIView { let v = ProfileZoomAnchorUIView(); v.bind(userId: userId); return v }
    func updateUIView(_ uiView: ProfileZoomAnchorUIView, context: Context) { uiView.bind(userId: userId) }
    static func dismantleUIView(_ uiView: ProfileZoomAnchorUIView, coordinator: ()) {
        if uiView.userId > 0 { ProfileZoomSourceRegistry.shared.unregister(uiView, forUserId: uiView.userId); uiView.userId = 0 }
    }
}

private enum PixAPModalZoomBridgeKey { nonisolated(unsafe) static var key: UInt8 = 0 }

/// Reusable `.zoom` interactive dismiss bridge for modal `UINavigationController`s (Author Profiles,
/// Manga Series, Novel Series): supports top-of-scroll pull-down, native left-edge, wide left-edge,
/// and right-edge swipe-back matching `ArtworkPagerViewController`.
// 用户决策：作者主页与追更系列详情页统一采用原生 `.zoom` 一镜到底转场，并支持与作品详情页一致的到顶下拉返回及左右边缘滑返。
@MainActor
final class PixAPInteractiveZoomModalBridge: NSObject, UIGestureRecognizerDelegate {
    private weak var nav: UINavigationController?
    private let isScrolledToTop: () -> Bool
    private let sourceProvider: () -> UIView?
    private let gate: PixAPZoomEdgeHotZoneGateGesture
    private let driver = PixAPZoomEdgeDismissDriver()

    private init(nav: UINavigationController, isScrolledToTop: @escaping () -> Bool, sourceProvider: @escaping () -> UIView?) {
        self.nav = nav
        self.isScrolledToTop = isScrolledToTop
        self.sourceProvider = sourceProvider
        self.gate = PixAPZoomEdgeHotZoneGateGesture()
        super.init()
        gate.addTarget(self, action: #selector(handleGate(_:)))
        gate.delegate = self
        gate.isLeftEdgeEnabled = { [weak self] in self?.canEdgeDismiss() == true }
        gate.isRightEdgeEnabled = { [weak self] in
            guard let self, self.canEdgeDismiss() else { return false }
            return PixAPRuntime.shared.settings.artworkRightEdgeBack
        }
        gate.isLocationBlocked = { [weak nav] loc in
            guard let nav else { return false }
            return loc.y <= nav.view.safeAreaInsets.top + 56
        }
        nav.view.addGestureRecognizer(gate)
    }

    static func attach(
        to nav: UINavigationController,
        isScrolledToTop: @escaping () -> Bool,
        sourceProvider: @escaping () -> UIView?
    ) -> UIViewController.Transition.ZoomOptions {
        let bridge = PixAPInteractiveZoomModalBridge(nav: nav, isScrolledToTop: isScrolledToTop, sourceProvider: sourceProvider)
        objc_setAssociatedObject(nav, &PixAPModalZoomBridgeKey.key, bridge, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let options = UIViewController.Transition.ZoomOptions()
        options.interactiveDismissShouldBegin = { [weak bridge, weak nav] context in
            guard let bridge, let nav, nav.viewControllers.count <= 1, nav.presentedViewController == nil else { return false }
            if context.location.y <= nav.view.safeAreaInsets.top + 56 { return false }
            let dx = context.velocity.dx, dy = context.velocity.dy
            let absDx = abs(dx), absDy = abs(dy)
            let nativeLeft = PixAPZoomEdgeHotZoneGateGesture.nativeSystemLeftEdgeWidth
            if bridge.gate.activeEdge == .right || (dx < 0 && absDx >= absDy * 0.6) { return false }
            let isNativeLeft = (bridge.gate.activeEdge == .left && bridge.gate.touchDownLocation.x <= nativeLeft) || context.location.x <= nativeLeft
            if isNativeLeft && ((dx > 0 && dx >= absDy * 0.6) || (context.willBegin && dx >= 0 && absDy < 1)) { return true }
            if bridge.gate.activeEdge == .left { return false }
            guard context.willBegin else { return false }
            return dy > 0 && dy >= absDx && bridge.isScrolledToTop()
        }
        return options
    }

    private func canEdgeDismiss() -> Bool {
        guard let nav, nav.viewControllers.count <= 1, nav.presentedViewController == nil else { return false }
        return true
    }

    @objc private func handleGate(_ gesture: PixAPZoomEdgeHotZoneGateGesture) {
        guard let nav else { return }
        driver.handleGate(gesture, in: nav, heroAlignment: .top, sourceViewProvider: sourceProvider)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        gestureRecognizer === gate ? gate.evaluateTouch(touch) : true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === gate, let v = nav?.view else { return true }
        return gate.matchesInwardDirection(in: v)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === gate
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === gate, other !== gate, let nav, other.view?.isDescendant(of: nav.view) == true else { return false }
        return other is UIPanGestureRecognizer
    }
}

@MainActor
enum PixAPProfileZoomPresenter {
    private static var lastPresentUptime: TimeInterval = 0

    static func present(
        _ profileVC: UserProfileViewController,
        userId: Int,
        from presenter: UIViewController,
        preferNavigationPush: Bool = false,
        explicitSourceProvider: (() -> UIView?)? = nil
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPresentUptime >= 0.35 else { return }
        if !preferNavigationPush {
            guard presenter.presentedViewController == nil, !presenter.isBeingDismissed, presenter.transitionCoordinator == nil else { return }
        }
        lastPresentUptime = now

        let resolveSource: () -> UIView? = { [weak presenter] in
            guard let presenter, let win = presenter.viewIfLoaded?.window else { return nil }
            if let explicit = explicitSourceProvider?(),
               let valid = PixAPZoomTransitionValidator.validSourceView(explicit, in: win),
               valid.convert(valid.bounds, to: win).intersects(win.bounds) {
                return valid
            }
            return ProfileZoomSourceRegistry.shared.validSourceView(
                forUserId: userId, in: win, preferredContainer: presenter.viewIfLoaded
            )
        }

        if preferNavigationPush, let nav = presenter.navigationController {
            let options = UIViewController.Transition.ZoomOptions()
            options.interactiveDismissShouldBegin = { [weak profileVC] ctx in
                guard ctx.willBegin, let profileVC else { return false }
                let dx = ctx.velocity.dx, dy = ctx.velocity.dy
                if ctx.location.x <= 44 && dx > 0 && dx >= abs(dy) * 0.6 { return true }
                return dy > 0 && dy >= abs(dx) && profileVC.isScrolledToTopForZoomDismiss
            }
            profileVC.preferredTransition = .zoom(options: options) { _ in resolveSource() }
            nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: nav.preferredTransition == nil)
            nav.pushViewController(profileVC, animated: true)
            return
        }

        let nav = UINavigationController(rootViewController: profileVC)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.modalPresentationCapturesStatusBarAppearance = true
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        let options = PixAPInteractiveZoomModalBridge.attach(
            to: nav,
            isScrolledToTop: { [weak profileVC] in profileVC?.isScrolledToTopForZoomDismiss ?? true },
            sourceProvider: resolveSource
        )
        nav.preferredTransition = .zoom(options: options) { _ in resolveSource() }
        presenter.present(nav, animated: true)
    }
}

@MainActor
enum PixAPSeriesZoomPresenter {
    private static var lastPresentUptime: TimeInterval = 0

    static func presentMangaSeries(
        seriesId: Int,
        title: String,
        initialWatchlisted: Bool? = nil,
        from presenter: UIViewController,
        sourceViewProvider: (() -> UIView?)? = nil
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPresentUptime >= 0.35,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed, presenter.transitionCoordinator == nil else { return }
        lastPresentUptime = now

        let vc = NativeSeriesDetailViewController(seriesId: seriesId, initialTitle: title, initialWatchlisted: initialWatchlisted)
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        let resolveSource: () -> UIView? = { [weak presenter] in
            guard let presenter, let win = presenter.viewIfLoaded?.window, let v = sourceViewProvider?() else { return nil }
            guard let valid = PixAPZoomTransitionValidator.validSourceView(v, in: win),
                  valid.convert(valid.bounds, to: win).intersects(win.bounds) else { return nil }
            return valid
        }
        let options = PixAPInteractiveZoomModalBridge.attach(
            to: nav,
            isScrolledToTop: { [weak vc] in vc?.isScrolledToTopForZoomDismiss ?? true },
            sourceProvider: resolveSource
        )
        nav.preferredTransition = .zoom(options: options) { _ in resolveSource() }
        presenter.present(nav, animated: true)
    }

    static func presentNovelSeries(
        seriesId: Int,
        allowAI: Bool = false,
        from presenter: UIViewController,
        sourceViewProvider: (() -> UIView?)? = nil
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPresentUptime >= 0.35,
              presenter.presentedViewController == nil, !presenter.isBeingDismissed, presenter.transitionCoordinator == nil else { return }
        lastPresentUptime = now

        let vc = NovelSeriesViewController(seriesId: seriesId, allowAI: allowAI)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: false)
        let resolveSource: () -> UIView? = { [weak presenter] in
            guard let presenter, let win = presenter.viewIfLoaded?.window, let v = sourceViewProvider?() else { return nil }
            guard let valid = PixAPZoomTransitionValidator.validSourceView(v, in: win),
                  valid.convert(valid.bounds, to: win).intersects(win.bounds) else { return nil }
            return valid
        }
        let options = PixAPInteractiveZoomModalBridge.attach(
            to: nav,
            isScrolledToTop: { [weak vc] in vc?.isScrolledToTopForZoomDismiss ?? true },
            sourceProvider: resolveSource
        )
        nav.preferredTransition = .zoom(options: options) { _ in resolveSource() }
        presenter.present(nav, animated: true)
    }
}
