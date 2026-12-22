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
        let originalPath: String?
        let originalUrl: String?
        let width: Int
        let height: Int

        init(
            lowPreviewPath: String? = nil,
            lowPreviewUrl: String? = nil,
            previewPath: String?,
            previewUrl: String?,
            originalPath: String?,
            originalUrl: String?,
            width: Int,
            height: Int
        ) {
            self.lowPreviewPath = lowPreviewPath
            self.lowPreviewUrl = lowPreviewUrl
            self.previewPath = previewPath
            self.previewUrl = previewUrl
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
        init(_ view: UIView) { self.view = view }
    }

    private var anchors: [Int: [WeakViewBox]] = [:]

    private init() {}

    func register(_ view: UIView, forNovelID id: Int) {
        guard id > 0 else { return }
        var list = (anchors[id] ?? []).filter { $0.view != nil && $0.view !== view }
        list.append(WeakViewBox(view))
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
        preferredContainer: UIView? = nil
    ) -> UIView? {
        guard var list = anchors[id] else { return nil }
        list.removeAll { $0.view == nil }
        anchors[id] = list.isEmpty ? nil : list

        var fallback: UIView?
        for box in list.reversed() {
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
}

private final class NovelZoomAnchorUIView: UIView {
    var registeredNovelID: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func bind(novelID: Int) {
        guard registeredNovelID != novelID else {
            if window != nil && novelID > 0 {
                NovelZoomSourceRegistry.shared.register(self, forNovelID: novelID)
            }
            return
        }
        if registeredNovelID > 0 {
            NovelZoomSourceRegistry.shared.unregister(self, forNovelID: registeredNovelID)
        }
        registeredNovelID = novelID
        if window != nil && novelID > 0 {
            NovelZoomSourceRegistry.shared.register(self, forNovelID: novelID)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard registeredNovelID > 0 else { return }
        if window != nil {
            NovelZoomSourceRegistry.shared.register(self, forNovelID: registeredNovelID)
        } else {
            NovelZoomSourceRegistry.shared.unregister(self, forNovelID: registeredNovelID)
        }
    }
}

private struct NovelZoomAnchorRepresentable: UIViewRepresentable {
    let novelID: Int

    func makeUIView(context: Context) -> NovelZoomAnchorUIView {
        let view = NovelZoomAnchorUIView()
        view.bind(novelID: novelID)
        return view
    }

    func updateUIView(_ uiView: NovelZoomAnchorUIView, context: Context) {
        uiView.bind(novelID: novelID)
    }

    static func dismantleUIView(_ uiView: NovelZoomAnchorUIView, coordinator: ()) {
        if uiView.registeredNovelID > 0 {
            NovelZoomSourceRegistry.shared.unregister(uiView, forNovelID: uiView.registeredNovelID)
            uiView.registeredNovelID = 0
        }
    }
}

extension View {
    /// Registers this SwiftUI novel card's bounds as a live `.zoom` 一镜到底 transition anchor.
    func novelZoomSource(id: Int) -> some View {
        background(NovelZoomAnchorRepresentable(novelID: id))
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
        var dict = (UserDefaults.standard.dictionary(forKey: key) as? [String: Double]) ?? [:]
        dict["\(novelId)"] = clamped
        if dict.count > maxEntries {
            let trimmed = Dictionary(uniqueKeysWithValues: dict.prefix(maxEntries).map { ($0.key, $0.value) })
            UserDefaults.standard.set(trimmed, forKey: key)
        } else {
            UserDefaults.standard.set(dict, forKey: key)
        }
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
                preferredContainer: presenter.viewIfLoaded
            )
        }
        reader.zoomSourceProvider = resolveSource

        if preferNavigationPush, let nav = presenter.navigationController {
            let options = makeZoomOptions(for: reader, nav: nil)
            reader.preferredTransition = .zoom(options: options) { _ in resolveSource() }
            nav.enableSystemEdgeSwipeBack()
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
            if let nav, nav.viewControllers.count > 1 { return false }
            guard let reader, !reader.viewModel.isReadingModeActive else { return false }
            let dx = context.velocity.dx
            let dy = context.velocity.dy
            let absDx = abs(dx)
            let absDy = abs(dy)
            let nativeLeftWidth = PixAPZoomEdgeHotZoneGateGesture.nativeSystemLeftEdgeWidth

            if reader.zoomEdgeGate?.activeEdge == .right || (dx < 0 && absDx >= absDy * 0.6) {
                return false
            }
            let isNativeLeftEdge = (reader.zoomEdgeGate?.activeEdge == .left
                && (reader.zoomEdgeGate?.touchDownLocation.x ?? 999) <= nativeLeftWidth)
                || context.location.x <= nativeLeftWidth
            if isNativeLeftEdge && ((dx > 0 && dx >= absDy * 0.6) || (context.willBegin && dx >= 0 && absDy < 1)) {
                return true
            }
            if reader.zoomEdgeGate?.activeEdge == .left {
                return false
            }
            guard context.willBegin else { return false }
            return dy > 0 && dy >= absDx && reader.isOverviewScrolledToTop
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
            return loc.y <= self.view.safeAreaInsets.top + 60
        }
        view.addGestureRecognizer(gate)
        zoomEdgeGate = gate
    }

    func canUseOverviewZoomEdgeDismiss() -> Bool {
        guard let nav = navigationController, nav.preferredTransition != nil, nav.viewControllers.count <= 1 else { return false }
        return !viewModel.isReadingModeActive && !readingEdgeExitState.hasPresentedSheet && presentedViewController == nil
    }

    @objc func handleOverviewZoomEdgeGate(_ gate: PixAPZoomEdgeHotZoneGateGesture) {
        guard let host = navigationController, host.preferredTransition != nil else { return }
        zoomEdgeDismissDriver.handleGate(
            gate, in: host, heroAlignment: .top,
            sourceViewProvider: { [weak self] in self?.zoomSourceProvider?() }
        )
    }
}
