import AppKit
import ImageIO
import PixAPCore
import QuartzCore
import SwiftUI

// MARK: - Public Contracts

enum MacZoomCommand: Equatable, Sendable { case zoomIn, zoomOut, reset }
enum MacCanvasContextAction: Sendable { case saveCurrentOriginal, copyCurrentOriginal, reverseImageSearch }

// MARK: - SwiftUI Entrypoint

/// Pure native AppKit-backed zoomable artwork canvas for macOS 26.0+.
/// Supports trackpad pinch-to-zoom, `⌘/⌃+Scroll` cursor-anchored zoom, scroll-wheel page flipping,
/// drag-to-pan, animated 3-step double-click zoom, live zoom scale reporting, on-demand full-resolution
/// original decode when zoomed (`> 1.08x`), native right-click `NSMenu`, and CoreText comic translation overlays.
struct MacZoomableImageCanvas: View {
    @EnvironmentObject private var appState: MacAppState

    let displayURL: String
    let originalURL: String?
    @Binding var zoomCommand: MacZoomCommand?
    let renderedBlocks: [MacComicRenderedBlock]
    let targetLanguage: AppLanguagePolicy
    let showTranslationOverlay: Bool
    let isMangaRTL: Bool
    let onLoadedCGImage: ((CGImage) -> Void)?
    let onContextAction: ((MacCanvasContextAction) -> Void)?
    let onSingleClick: (() -> Void)?
    let onScrollWheelPageTurn: ((Int) -> Void)?
    let onZoomScaleChanged: ((CGFloat) -> Void)?

    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var isPromotingOriginal = false
    @State private var retryNonce = 0

    init(
        displayURL: String, originalURL: String?, zoomCommand: Binding<MacZoomCommand?>,
        renderedBlocks: [MacComicRenderedBlock], targetLanguage: AppLanguagePolicy, showTranslationOverlay: Bool,
        isMangaRTL: Bool = false, onLoadedCGImage: ((CGImage) -> Void)? = nil,
        onContextAction: ((MacCanvasContextAction) -> Void)? = nil, onSingleClick: (() -> Void)? = nil,
        onScrollWheelPageTurn: ((Int) -> Void)? = nil, onZoomScaleChanged: ((CGFloat) -> Void)? = nil
    ) {
        self.displayURL = displayURL; self.originalURL = originalURL; self._zoomCommand = zoomCommand
        self.renderedBlocks = renderedBlocks; self.targetLanguage = targetLanguage
        self.showTranslationOverlay = showTranslationOverlay; self.isMangaRTL = isMangaRTL
        self.onLoadedCGImage = onLoadedCGImage; self.onContextAction = onContextAction
        self.onSingleClick = onSingleClick; self.onScrollWheelPageTurn = onScrollWheelPageTurn
        self.onZoomScaleChanged = onZoomScaleChanged
    }

    var body: some View {
        ZStack {
            MacZoomCanvasRepresentable(
                displayURL: displayURL, originalURL: originalURL, retryNonce: retryNonce,
                language: appState.language, runtime: appState.runtime, zoomCommand: $zoomCommand,
                renderedBlocks: renderedBlocks, targetLanguage: targetLanguage,
                showTranslationOverlay: showTranslationOverlay, isMangaRTL: isMangaRTL,
                onLoadedCGImage: onLoadedCGImage, onContextAction: onContextAction,
                onSingleClick: onSingleClick, onScrollWheelPageTurn: onScrollWheelPageTurn,
                onZoomScaleChanged: onZoomScaleChanged,
                onStateChange: { isLoading = $0; loadFailed = $1; isPromotingOriginal = $2 }
            )

            if isLoading {
                ProgressView().padding(14).background(.ultraThinMaterial, in: Circle()).allowsHitTesting(false)
            } else if loadFailed {
                VStack(spacing: 10) {
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text(appState.l10n("image_load_failed", fallback: "图片加载失败")).font(.callout).foregroundStyle(.secondary)
                    Button(appState.l10n("retry", fallback: "重试")) { retryNonce &+= 1 }.buttonStyle(.bordered).controlSize(.small)
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if isPromotingOriginal && !isLoading && !loadFailed {
                VStack {
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(appState.l10n("loading_original_image", fallback: "正在加载原图…"))
                                .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule()).padding(14)
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .clipped()
    }
}

// MARK: - NSViewRepresentable Bridge & On-Demand High-Res Coordinator

private struct MacZoomCanvasRepresentable: NSViewRepresentable {
    let displayURL: String
    let originalURL: String?
    let retryNonce: Int
    let language: AppLanguage
    let runtime: PixAPRuntime
    @Binding var zoomCommand: MacZoomCommand?
    let renderedBlocks: [MacComicRenderedBlock]
    let targetLanguage: AppLanguagePolicy
    let showTranslationOverlay: Bool
    let isMangaRTL: Bool
    let onLoadedCGImage: ((CGImage) -> Void)?
    let onContextAction: ((MacCanvasContextAction) -> Void)?
    let onSingleClick: (() -> Void)?
    let onScrollWheelPageTurn: ((Int) -> Void)?
    let onZoomScaleChanged: ((CGFloat) -> Void)?
    let onStateChange: (Bool, Bool, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> MacZoomCanvasScrollView {
        let scrollView = MacZoomCanvasScrollView()
        context.coordinator.attach(scrollView: scrollView)
        sync(coordinator: context.coordinator, scrollView: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: MacZoomCanvasScrollView, context: Context) {
        sync(coordinator: context.coordinator, scrollView: scrollView)
        if let command = zoomCommand {
            scrollView.executeZoomCommand(command)
            DispatchQueue.main.async { zoomCommand = nil }
        }
    }

    static func dismantleNSView(_ nsView: MacZoomCanvasScrollView, coordinator: Coordinator) { coordinator.teardown() }

    private func sync(coordinator: Coordinator, scrollView: MacZoomCanvasScrollView) {
        coordinator.onLoadedCGImage = onLoadedCGImage
        coordinator.onContextAction = onContextAction
        coordinator.onSingleClick = onSingleClick
        coordinator.onScrollWheelPageTurn = onScrollWheelPageTurn
        coordinator.onZoomScaleChanged = onZoomScaleChanged
        coordinator.onStateChange = onStateChange
        scrollView.currentLanguage = language
        scrollView.isMangaRTL = isMangaRTL
        scrollView.onScrollWheelPageTurn = onScrollWheelPageTurn
        coordinator.updateSourceIfNeeded(displayURL: displayURL, originalURL: originalURL, retryNonce: retryNonce, runtime: runtime)
        scrollView.updateRenderedBlocks(renderedBlocks, targetLanguage: targetLanguage, visible: showTranslationOverlay)
    }

    @MainActor
    final class Coordinator {
        // 用户决策：未放大保证 >= 屏幕原生分辨率（最高 3840px），放大后按需整图加载完整原分辨率，严禁瓦片分块流式渲染。
        private static let displayMaxPixelSize = 3840
        private static let promotionThreshold: CGFloat = 1.08
        private static let cancelThreshold: CGFloat = 1.05

        weak var scrollView: MacZoomCanvasScrollView?
        var onLoadedCGImage: ((CGImage) -> Void)?
        var onContextAction: ((MacCanvasContextAction) -> Void)?
        var onSingleClick: (() -> Void)?
        var onScrollWheelPageTurn: ((Int) -> Void)?
        var onZoomScaleChanged: ((CGFloat) -> Void)?
        var onStateChange: ((Bool, Bool, Bool) -> Void)?

        private var activeSourceKey = "", currentDisplayURL = "", currentOriginalURL: String?
        private var currentRuntime: PixAPRuntime?
        private var loadGeneration: UInt64 = 0
        private var displayLoadTask: Task<Void, Never>?, originalPromotionTask: Task<Void, Never>?
        private var isOriginalPromoted = false, displayWasDownsampled = false, isLoadingDisplay = true, didFailDisplay = false
        private var lastReportedZoomScale: CGFloat = 1.0

        func attach(scrollView: MacZoomCanvasScrollView) {
            self.scrollView = scrollView
            scrollView.onMagnificationChanged = { [weak self] mag in self?.handleMagnificationChanged(mag) }
            scrollView.onContextAction = { [weak self] action in self?.onContextAction?(action) }
            scrollView.onSingleClick = { [weak self] in self?.onSingleClick?() }
        }

        func updateSourceIfNeeded(displayURL: String, originalURL: String?, retryNonce: Int, runtime: PixAPRuntime) {
            let trimmedDisplay = displayURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedOrig = originalURL?.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalizedOrig = (trimmedOrig?.isEmpty == false) ? trimmedOrig : nil
            let key = "\(runtime.runtimeInstanceID)|\(retryNonce)|\(trimmedDisplay)|\(normalizedOrig ?? "")"
            guard key != activeSourceKey else { return }
            activeSourceKey = key; currentDisplayURL = trimmedDisplay; currentOriginalURL = normalizedOrig; currentRuntime = runtime
            startDisplayLoad()
        }

        func teardown() {
            loadGeneration &+= 1
            displayLoadTask?.cancel(); displayLoadTask = nil
            originalPromotionTask?.cancel(); originalPromotionTask = nil
        }

        private func emitState() { onStateChange?(isLoadingDisplay, didFailDisplay, originalPromotionTask != nil) }

        private func reportZoomScaleIfChanged(_ scale: CGFloat) {
            let clamped = max(1.0, scale)
            if abs(clamped - lastReportedZoomScale) >= 0.004 || (clamped <= 1.001 && lastReportedZoomScale > 1.001) {
                lastReportedZoomScale = clamped <= 1.001 ? 1.0 : clamped
                onZoomScaleChanged?(lastReportedZoomScale)
            }
        }

        private func startDisplayLoad() {
            loadGeneration &+= 1
            let expectedGen = loadGeneration
            displayLoadTask?.cancel(); displayLoadTask = nil
            originalPromotionTask?.cancel(); originalPromotionTask = nil
            isOriginalPromoted = false; displayWasDownsampled = false; didFailDisplay = false; isLoadingDisplay = true
            scrollView?.resetZoomImmediately(); reportZoomScaleIfChanged(1.0)

            guard !currentDisplayURL.isEmpty, let runtime = currentRuntime else {
                isLoadingDisplay = false; didFailDisplay = true
                scrollView?.setCGImage(nil, resetZoom: true); emitState(); return
            }

            let preview = MacImageLoaderCache.shared.cachedImage(for: currentDisplayURL, maxPixelSize: 720, isDemoMode: runtime.isDemoMode)?
                .cgImage(forProposedRect: nil, context: nil, hints: nil)
            scrollView?.setCGImage(preview, resetZoom: true); emitState()

            let targetURL = currentDisplayURL, pipeline = runtime.imagePipeline
            displayLoadTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let data = try await pipeline.fetchImageData(for: targetURL)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    let decoded = await Self.decodeOffMain(data: data, maxPixelSize: Self.displayMaxPixelSize)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    guard let decoded else { self.isLoadingDisplay = false; self.didFailDisplay = true; self.emitState(); return }
                    self.displayWasDownsampled = decoded.wasDownsampled; self.isLoadingDisplay = false; self.didFailDisplay = false
                    self.scrollView?.setCGImage(decoded.cgImage, resetZoom: false)
                    self.onLoadedCGImage?(decoded.cgImage); self.emitState()
                    if (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold { self.triggerOriginalPromotionIfNeeded() }
                } catch {
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    self.isLoadingDisplay = false; self.didFailDisplay = true; self.emitState()
                }
            }
        }

        private func handleMagnificationChanged(_ mag: CGFloat) {
            reportZoomScaleIfChanged(mag)
            if mag > Self.promotionThreshold { triggerOriginalPromotionIfNeeded() }
            else if mag <= Self.cancelThreshold, originalPromotionTask != nil {
                originalPromotionTask?.cancel(); originalPromotionTask = nil; emitState()
            }
        }

        private func triggerOriginalPromotionIfNeeded() {
            guard !isLoadingDisplay, !didFailDisplay, !isOriginalPromoted, originalPromotionTask == nil, let runtime = currentRuntime else { return }
            let candidateURL: String
            if let orig = currentOriginalURL, !orig.isEmpty, orig != currentDisplayURL { candidateURL = orig }
            else if displayWasDownsampled { candidateURL = currentDisplayURL }
            else { isOriginalPromoted = true; return }

            let expectedGen = loadGeneration, pipeline = runtime.imagePipeline
            originalPromotionTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if self.loadGeneration == expectedGen { self.originalPromotionTask = nil; self.emitState() } }
                do {
                    let data = try await pipeline.fetchImageData(for: candidateURL)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen, (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold else { return }
                    let decoded = await Self.decodeOffMain(data: data, maxPixelSize: nil)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen,
                          (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold, let cgImage = decoded?.cgImage else { return }
                    self.isOriginalPromoted = true; self.scrollView?.swapPromotedCGImage(cgImage)
                } catch {}
            }
            emitState()
        }

        private struct DecodedBitmap: @unchecked Sendable { let cgImage: CGImage; let wasDownsampled: Bool }

        private nonisolated static func decodeOffMain(data: Data, maxPixelSize: Int?) async -> DecodedBitmap? {
            let detached = Task.detached(priority: .userInitiated) { () -> DecodedBitmap? in
                guard !Task.isCancelled, !data.isEmpty,
                      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let rawMax = max((props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0, (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0)
                let limit = maxPixelSize.map { rawMax > 0 ? min(rawMax, $0) : $0 } ?? (rawMax > 0 ? rawMax : nil)
                if let limit {
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(64, limit),
                    ]
                    if !Task.isCancelled, let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                        return DecodedBitmap(cgImage: cg, wasDownsampled: maxPixelSize.map { rawMax > $0 } ?? false)
                    }
                }
                guard !Task.isCancelled, let full = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
                return DecodedBitmap(cgImage: full, wasDownsampled: false)
            }
            return await withTaskCancellationHandler { await detached.value } onCancel: { detached.cancel() }
        }
    }
}

// MARK: - Centering ClipView & Document Surface with CoreText Comic Bubbles

private final class MacCenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let docFrame = documentView?.frame else { return rect }
        if rect.width > docFrame.width { rect.origin.x = floor((docFrame.width - rect.width) * 0.5) }
        if rect.height > docFrame.height { rect.origin.y = floor((docFrame.height - rect.height) * 0.5) }
        return rect
    }
}

private final class MacCanvasDocumentView: NSView {
    private let imageLayer = CALayer()
    private var bubbleViews: [MacComicTypesetBubbleView] = []
    private var currentBlocks: [MacComicRenderedBlock] = []
    private var currentTargetLanguage: AppLanguagePolicy = .zhCN
    private var currentMagnification: CGFloat = 1.0
    private var lastLaidOutSize: NSSize = .zero
    private var lastBubbleLayoutAt: CFTimeInterval = 0
    nonisolated(unsafe) private var pendingBubbleLayoutWorkItem: DispatchWorkItem?
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        imageLayer.contentsGravity = .resizeAspect; imageLayer.magnificationFilter = .trilinear; imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        pendingBubbleLayoutWorkItem?.cancel()
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2.0; imageLayer.frame = bounds
        CATransaction.commit()
        if abs(bounds.width - lastLaidOutSize.width) > 0.5 || abs(bounds.height - lastLaidOutSize.height) > 0.5 {
            scheduleBubbleLayout(immediate: false)
        }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        scheduleBubbleLayout(immediate: true)
    }

    func setCGImage(_ cgImage: CGImage?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage
        CATransaction.commit()
    }

    func updateRenderedBlocks(_ blocks: [MacComicRenderedBlock], targetLanguage: AppLanguagePolicy, visible: Bool) {
        let needsRebuild = currentBlocks != blocks || currentTargetLanguage != targetLanguage
        if needsRebuild {
            currentBlocks = blocks; currentTargetLanguage = targetLanguage
            bubbleViews.forEach { $0.removeFromSuperview() }
            bubbleViews = blocks.map { let v = MacComicTypesetBubbleView(rendered: $0, targetLanguage: targetLanguage); addSubview(v); return v }
            lastLaidOutSize = .zero
        }
        bubbleViews.forEach { $0.isHidden = !visible }
        if needsRebuild || abs(bounds.width - lastLaidOutSize.width) > 0.5 || abs(bounds.height - lastLaidOutSize.height) > 0.5 {
            scheduleBubbleLayout(immediate: needsRebuild)
        }
    }

    func updateBubbleBackingScale(magnification: CGFloat) {
        currentMagnification = magnification
        bubbleViews.forEach { $0.updateBackingScale(magnification: magnification) }
    }

    private func scheduleBubbleLayout(immediate: Bool) {
        guard !bubbleViews.isEmpty else {
            lastLaidOutSize = bounds.size
            return
        }
        pendingBubbleLayoutWorkItem?.cancel()
        pendingBubbleLayoutWorkItem = nil

        if inLiveResize && !immediate {
            return
        }
        let now = CACurrentMediaTime()
        if immediate || lastLaidOutSize == .zero || (now - lastBubbleLayoutAt) >= 0.09 {
            layoutBubbleViews()
            return
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.pendingBubbleLayoutWorkItem = nil
                self?.layoutBubbleViews()
            }
        }
        pendingBubbleLayoutWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private func layoutBubbleViews() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        lastLaidOutSize = bounds.size
        lastBubbleLayoutAt = CACurrentMediaTime()
        for (idx, view) in bubbleViews.enumerated() where currentBlocks.indices.contains(idx) {
            let n = currentBlocks[idx].block.normalizedRect
            let rawRect = CGRect(x: n.minX * bounds.width, y: n.minY * bounds.height, width: n.width * bounds.width, height: n.height * bounds.height)
            view.configureForLayout(rawRect: rawRect, canvasBounds: bounds)
            view.updateBackingScale(magnification: currentMagnification)
        }
    }
}

// MARK: - Interactive Zoomable NSScrollView

private final class MacZoomCanvasScrollView: NSScrollView {
    private enum ContextMenuTag: Int { case saveOriginal = 1, copyOriginal, reverseSearch }

    private let canvasDocumentView = MacCanvasDocumentView(frame: .zero)
    private var imagePixelSize: NSSize = .zero, lastViewportSize: NSSize = .zero
    private var wheelPageAccumulator: CGFloat = 0, lastWheelPageTurnAt: CFTimeInterval = 0, wheelTurnedInCurrentGesture = false
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    var currentLanguage: AppLanguage = .zhCN
    var isMangaRTL: Bool = false
    var onMagnificationChanged: ((CGFloat) -> Void)?
    var onContextAction: ((MacCanvasContextAction) -> Void)?
    var onSingleClick: (() -> Void)?
    var onScrollWheelPageTurn: ((Int) -> Void)?
    nonisolated(unsafe) private var pendingSingleClickWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let clip = MacCenteringClipView(); clip.drawsBackground = false; clip.postsBoundsChangedNotifications = true
        contentView = clip; documentView = canvasDocumentView
        drawsBackground = false; borderType = .noBorder
        hasHorizontalScroller = false; hasVerticalScroller = false; automaticallyAdjustsContentInsets = false
        allowsMagnification = true; minMagnification = 1.0; maxMagnification = 6.0; magnification = 1.0
        registerObservers()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { pendingSingleClickWorkItem?.cancel(); observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func cancelPendingSingleClick() { pendingSingleClickWorkItem?.cancel(); pendingSingleClickWorkItem = nil }

    private func registerObservers() {
        let center = NotificationCenter.default
        let bObs = center.addObserver(forName: NSView.boundsDidChangeNotification, object: contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { guard let self else { return }; self.onMagnificationChanged?(self.magnification) }
        }
        let mObs = center.addObserver(forName: NSScrollView.didEndLiveMagnifyNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cancelPendingSingleClick()
                if self.magnification < 1.02 { self.magnification = 1.0 }
                self.canvasDocumentView.updateBubbleBackingScale(magnification: self.magnification)
                self.onMagnificationChanged?(self.magnification)
            }
        }
        observers = [bObs, mObs]
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastViewportSize.width) > 0.5 || abs(bounds.height - lastViewportSize.height) > 0.5 {
            lastViewportSize = bounds.size; relayoutDocumentToFit(preserveCenterIfZoomed: true)
        }
    }

    func setCGImage(_ cgImage: CGImage?, resetZoom: Bool) {
        imagePixelSize = cgImage.map { NSSize(width: $0.width, height: $0.height) } ?? .zero
        canvasDocumentView.setCGImage(cgImage)
        if resetZoom {
            magnification = 1.0; canvasDocumentView.updateBubbleBackingScale(magnification: 1.0); onMagnificationChanged?(1.0)
        }
        relayoutDocumentToFit(preserveCenterIfZoomed: !resetZoom)
    }

    func swapPromotedCGImage(_ cgImage: CGImage) { canvasDocumentView.setCGImage(cgImage) }

    func resetZoomImmediately() {
        magnification = 1.0; wheelPageAccumulator = 0; wheelTurnedInCurrentGesture = false
        canvasDocumentView.updateBubbleBackingScale(magnification: 1.0)
        relayoutDocumentToFit(preserveCenterIfZoomed: false); onMagnificationChanged?(1.0)
    }

    func updateRenderedBlocks(_ blocks: [MacComicRenderedBlock], targetLanguage: AppLanguagePolicy, visible: Bool) {
        canvasDocumentView.updateRenderedBlocks(blocks, targetLanguage: targetLanguage, visible: visible)
    }

    func executeZoomCommand(_ command: MacZoomCommand) {
        let center = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        let target: CGFloat = switch command {
        case .zoomIn: min(maxMagnification, magnification * 1.35)
        case .zoomOut: (magnification / 1.35) < 1.06 ? 1.0 : (magnification / 1.35)
        case .reset: 1.0
        }
        animateMagnification(to: target, centeredAt: center)
    }

    override func scrollWheel(with event: NSEvent) {
        cancelPendingSingleClick()
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) {
            wheelPageAccumulator = 0; wheelTurnedInCurrentGesture = false
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.008 : event.scrollingDeltaY * 0.08
            guard abs(delta) > 0.0001 else { return }
            let clamped = min(maxMagnification, max(minMagnification, magnification * (1.0 + delta)))
            setMagnification(clamped, centeredAt: canvasDocumentView.convert(event.locationInWindow, from: nil))
            canvasDocumentView.updateBubbleBackingScale(magnification: magnification); onMagnificationChanged?(magnification)
            return
        }

        // Plain scroll wheel / trackpad swipe at 1.0x flips pages when multi-page navigation is bound.
        if magnification <= 1.04, let onScrollWheelPageTurn {
            guard event.momentumPhase.isEmpty else { return }
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let isHorizontal = abs(dx) > abs(dy)
            let rawDelta = isHorizontal ? dx : dy
            let directedDelta = (isHorizontal && isMangaRTL) ? -rawDelta : rawDelta
            let now = CACurrentMediaTime()

            if !event.hasPreciseScrollingDeltas {
                if abs(directedDelta) >= 0.1, (now - lastWheelPageTurnAt) >= 0.26 {
                    lastWheelPageTurnAt = now; wheelPageAccumulator = 0
                    onScrollWheelPageTurn(directedDelta < 0 ? 1 : -1)
                }
                return
            }

            if event.phase == .began {
                wheelPageAccumulator = 0; wheelTurnedInCurrentGesture = false
            } else if event.phase == .ended {
                if !wheelTurnedInCurrentGesture, abs(wheelPageAccumulator) >= 8, (now - lastWheelPageTurnAt) >= 0.26 {
                    onScrollWheelPageTurn(wheelPageAccumulator < 0 ? 1 : -1); lastWheelPageTurnAt = now
                }
                wheelPageAccumulator = 0; wheelTurnedInCurrentGesture = false; return
            } else if event.phase == .cancelled {
                wheelPageAccumulator = 0; wheelTurnedInCurrentGesture = false; return
            }

            guard abs(directedDelta) > 0.05 else { return }
            if (wheelPageAccumulator > 0 && directedDelta < 0) || (wheelPageAccumulator < 0 && directedDelta > 0) { wheelPageAccumulator = 0 }
            wheelPageAccumulator += directedDelta
            if !wheelTurnedInCurrentGesture, abs(wheelPageAccumulator) >= 22, (now - lastWheelPageTurnAt) >= 0.26 {
                let step = wheelPageAccumulator < 0 ? 1 : -1
                wheelPageAccumulator = 0; lastWheelPageTurnAt = now; wheelTurnedInCurrentGesture = true
                onScrollWheelPageTurn(step)
            }
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        cancelPendingSingleClick()
        if event.modifierFlags.contains(.control) { super.mouseDown(with: event); return }
        let docPoint = canvasDocumentView.convert(event.locationInWindow, from: nil)
        if let hitView = canvasDocumentView.hitTest(docPoint), hitView is MacComicTypesetBubbleView, !hitView.isHidden {
            super.mouseDown(with: event); return
        }
        if event.clickCount >= 2 {
            if event.clickCount == 2 { handleThreeStepDoubleClick(at: docPoint) }
            return
        }
        guard let win = window else { super.mouseDown(with: event); return }
        let startPoint = event.locationInWindow; var lastPoint = startPoint; var maxDrag: CGFloat = 0
        let canPan = magnification > 1.01; var cursorPushed = false
        defer { if cursorPushed { NSCursor.pop() } }

        while let next = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let cur = next.locationInWindow
            maxDrag = max(maxDrag, hypot(cur.x - startPoint.x, cur.y - startPoint.y))
            if canPan {
                if !cursorPushed { NSCursor.closedHand.push(); cursorPushed = true }
                let scale = max(1.0, magnification); var proposed = contentView.bounds
                proposed.origin.x -= (cur.x - lastPoint.x) / scale; proposed.origin.y += (cur.y - lastPoint.y) / scale
                contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin); reflectScrolledClipView(contentView)
            }
            lastPoint = cur
        }
        guard maxDrag <= 4.0, onSingleClick != nil else { return }
        let work = DispatchWorkItem { [weak self] in guard let self else { return }; self.pendingSingleClickWorkItem = nil; self.onSingleClick?() }
        pendingSingleClickWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    // 用户决策：三段式双击缩放（适配 1.0x → 充满 cover → 继续放大 → 还原适配）。
    private func handleThreeStepDoubleClick(at docPoint: NSPoint) {
        let docSize = canvasDocumentView.frame.size
        guard docSize.width > 1, docSize.height > 1, bounds.width > 1, bounds.height > 1 else {
            animateMagnification(to: 1.0, centeredAt: docPoint); return
        }
        let step1 = min(maxMagnification, max(max(bounds.width / docSize.width, bounds.height / docSize.height), 1.85))
        let step2 = min(maxMagnification, max(step1 * 1.85, 3.2))
        animateMagnification(to: magnification < step1 - 0.08 ? step1 : (magnification < step2 - 0.08 ? step2 : 1.0), centeredAt: docPoint)
    }

    private func animateMagnification(to target: CGFloat, centeredAt docPoint: NSPoint) {
        let clamped = min(maxMagnification, max(minMagnification, target))
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24; ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut); ctx.allowsImplicitAnimation = true
            if clamped <= 1.001 { self.animator().magnification = 1.0 } else { self.animator().setMagnification(clamped, centeredAt: docPoint) }
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.canvasDocumentView.updateBubbleBackingScale(magnification: self.magnification)
                self.onMagnificationChanged?(self.magnification)
            }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard imagePixelSize.width > 0 else { return nil }
        let menu = NSMenu()
        func add(_ key: String, _ fallback: String, symbol: String, tag: ContextMenuTag) {
            let title = PixAPL10n.text(key, language: currentLanguage, fallback: fallback)
            let item = NSMenuItem(title: title, action: #selector(handleContextMenu(_:)), keyEquivalent: "")
            item.target = self; item.tag = tag.rawValue
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            menu.addItem(item)
        }
        add("save_original", "保存原图", symbol: "square.and.arrow.down", tag: .saveOriginal)
        add("copy_original", "复制原图", symbol: "doc.on.doc", tag: .copyOriginal)
        menu.addItem(.separator())
        add("reverse_image_search", "以图搜图", symbol: "sparkle.magnifyingglass", tag: .reverseSearch)
        return menu
    }

    @objc private func handleContextMenu(_ sender: NSMenuItem) {
        switch ContextMenuTag(rawValue: sender.tag) {
        case .saveOriginal: onContextAction?(.saveCurrentOriginal)
        case .copyOriginal: onContextAction?(.copyCurrentOriginal)
        case .reverseSearch: onContextAction?(.reverseImageSearch)
        case nil: break
        }
    }

    private func relayoutDocumentToFit(preserveCenterIfZoomed: Bool) {
        let viewport = bounds.size
        guard viewport.width > 1, viewport.height > 1 else { return }
        let oldSize = canvasDocumentView.frame.size
        let normCenter: NSPoint? = (preserveCenterIfZoomed && magnification > 1.01 && oldSize.width > 1 && oldSize.height > 1)
            ? NSPoint(x: contentView.bounds.midX / oldSize.width, y: contentView.bounds.midY / oldSize.height) : nil
        let fitted: NSSize = (imagePixelSize.width > 0 && imagePixelSize.height > 0) ? {
            let s = min(viewport.width / imagePixelSize.width, viewport.height / imagePixelSize.height)
            return NSSize(width: max(1, floor(imagePixelSize.width * s)), height: max(1, floor(imagePixelSize.height * s)))
        }() : viewport
        canvasDocumentView.frame = NSRect(origin: .zero, size: fitted)
        canvasDocumentView.needsLayout = true
        var proposed = contentView.bounds
        if let normCenter {
            proposed.origin = NSPoint(x: normCenter.x * fitted.width - proposed.width * 0.5, y: normCenter.y * fitted.height - proposed.height * 0.5)
        }
        contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin); reflectScrolledClipView(contentView)
    }
}
