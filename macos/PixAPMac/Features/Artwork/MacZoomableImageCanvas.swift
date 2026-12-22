import AppKit
import ImageIO
import PixAPCore
import QuartzCore
import SwiftUI

// MARK: - Public Contracts

struct MacTranslatedBubbleBox: Identifiable, Equatable, Sendable {
    let id: String
    let normalizedRect: CGRect
    let translatedText: String
    let originalText: String?

    init(id: String, normalizedRect: CGRect, translatedText: String, originalText: String? = nil) {
        self.id = id; self.normalizedRect = normalizedRect
        self.translatedText = translatedText; self.originalText = originalText
    }
}

enum MacZoomCommand: Equatable, Sendable { case zoomIn, zoomOut, reset }
enum MacCanvasContextAction: Sendable { case saveCurrentOriginal, copyCurrentOriginal, reverseImageSearch }

// MARK: - SwiftUI Entrypoint

/// Pure native AppKit-backed zoomable artwork canvas for macOS 26.0+.
/// Supports trackpad pinch-to-zoom, `⌘+Scroll` zoom, drag-to-pan, animated 3-step double-click zoom,
/// on-demand full-resolution original decode when zoomed (`> 1.08x`), native right-click `NSMenu`,
/// and zoom-locked comic/image translation bubble overlays.
struct MacZoomableImageCanvas: View {
    @EnvironmentObject private var appState: MacAppState

    let displayURL: String
    let originalURL: String?
    @Binding var zoomCommand: MacZoomCommand?
    let translationBoxes: [MacTranslatedBubbleBox]
    let showTranslationOverlay: Bool
    let onLoadedCGImage: ((CGImage) -> Void)?
    let onContextAction: ((MacCanvasContextAction) -> Void)?
    let onSingleClick: (() -> Void)?

    @State private var isLoading = true
    @State private var loadFailed = false
    @State private var isPromotingOriginal = false
    @State private var retryNonce = 0

    init(
        displayURL: String, originalURL: String?, zoomCommand: Binding<MacZoomCommand?>,
        translationBoxes: [MacTranslatedBubbleBox], showTranslationOverlay: Bool,
        onLoadedCGImage: ((CGImage) -> Void)? = nil,
        onContextAction: ((MacCanvasContextAction) -> Void)? = nil,
        onSingleClick: (() -> Void)? = nil
    ) {
        self.displayURL = displayURL; self.originalURL = originalURL; self._zoomCommand = zoomCommand
        self.translationBoxes = translationBoxes; self.showTranslationOverlay = showTranslationOverlay
        self.onLoadedCGImage = onLoadedCGImage; self.onContextAction = onContextAction; self.onSingleClick = onSingleClick
    }

    var body: some View {
        ZStack {
            MacZoomCanvasRepresentable(
                displayURL: displayURL,
                originalURL: originalURL,
                retryNonce: retryNonce,
                language: appState.language,
                runtime: appState.runtime,
                zoomCommand: $zoomCommand,
                translationBoxes: translationBoxes,
                showTranslationOverlay: showTranslationOverlay,
                onLoadedCGImage: onLoadedCGImage,
                onContextAction: onContextAction,
                onSingleClick: onSingleClick,
                onStateChange: { loading, failed, promoting in
                    isLoading = loading
                    loadFailed = failed
                    isPromotingOriginal = promoting
                }
            )

            if isLoading {
                ProgressView()
                    .padding(14)
                    .background(.ultraThinMaterial, in: Circle())
                    .allowsHitTesting(false)
            } else if loadFailed {
                VStack(spacing: 10) {
                    Image(systemName: "photo.badge.exclamationmark").font(.system(size: 28)).foregroundStyle(.secondary)
                    Text(appState.l10n("image_load_failed", fallback: "图片加载失败")).font(.callout).foregroundStyle(.secondary)
                    Button(appState.l10n("retry", fallback: "重试")) { retryNonce &+= 1 }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if isPromotingOriginal && !isLoading && !loadFailed {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(appState.l10n("loading_original_image", fallback: "正在加载原图…"))
                                .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(14)
                    }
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
    let translationBoxes: [MacTranslatedBubbleBox]
    let showTranslationOverlay: Bool
    let onLoadedCGImage: ((CGImage) -> Void)?
    let onContextAction: ((MacCanvasContextAction) -> Void)?
    let onSingleClick: (() -> Void)?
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
        coordinator.onStateChange = onStateChange
        scrollView.currentLanguage = language
        coordinator.updateSourceIfNeeded(displayURL: displayURL, originalURL: originalURL, retryNonce: retryNonce, runtime: runtime)
        scrollView.updateTranslationBoxes(translationBoxes, visible: showTranslationOverlay)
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
        var onStateChange: ((Bool, Bool, Bool) -> Void)?

        private var activeSourceKey = ""
        private var currentDisplayURL = ""
        private var currentOriginalURL: String?
        private var currentRuntime: PixAPRuntime?
        private var loadGeneration: UInt64 = 0
        private var displayLoadTask: Task<Void, Never>?
        private var originalPromotionTask: Task<Void, Never>?
        private var isOriginalPromoted = false
        private var displayWasDownsampled = false
        private var isLoadingDisplay = true
        private var didFailDisplay = false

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

        private func startDisplayLoad() {
            loadGeneration &+= 1
            let expectedGen = loadGeneration
            displayLoadTask?.cancel(); displayLoadTask = nil
            originalPromotionTask?.cancel(); originalPromotionTask = nil
            isOriginalPromoted = false; displayWasDownsampled = false; didFailDisplay = false; isLoadingDisplay = true
            scrollView?.resetZoomImmediately()

            guard !currentDisplayURL.isEmpty, let runtime = currentRuntime else {
                isLoadingDisplay = false; didFailDisplay = true
                scrollView?.setCGImage(nil, resetZoom: true)
                emitState(); return
            }

            let preview = MacImageLoaderCache.shared.cachedImage(for: currentDisplayURL, maxPixelSize: 720, isDemoMode: runtime.isDemoMode)?
                .cgImage(forProposedRect: nil, context: nil, hints: nil)
            scrollView?.setCGImage(preview, resetZoom: true)
            emitState()

            let targetURL = currentDisplayURL
            let pipeline = runtime.imagePipeline
            displayLoadTask = Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let data = try await pipeline.fetchImageData(for: targetURL)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    let decoded = await Self.decodeOffMain(data: data, maxPixelSize: Self.displayMaxPixelSize)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    guard let decoded else {
                        self.isLoadingDisplay = false; self.didFailDisplay = true; self.emitState(); return
                    }
                    self.displayWasDownsampled = decoded.wasDownsampled
                    self.isLoadingDisplay = false
                    self.didFailDisplay = false
                    self.scrollView?.setCGImage(decoded.cgImage, resetZoom: false)
                    self.onLoadedCGImage?(decoded.cgImage)
                    self.emitState()
                    if (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold {
                        self.triggerOriginalPromotionIfNeeded()
                    }
                } catch {
                    guard !Task.isCancelled, self.loadGeneration == expectedGen else { return }
                    self.isLoadingDisplay = false; self.didFailDisplay = true; self.emitState()
                }
            }
        }

        private func handleMagnificationChanged(_ mag: CGFloat) {
            if mag > Self.promotionThreshold {
                triggerOriginalPromotionIfNeeded()
            } else if mag <= Self.cancelThreshold, originalPromotionTask != nil {
                originalPromotionTask?.cancel(); originalPromotionTask = nil; emitState()
            }
        }

        private func triggerOriginalPromotionIfNeeded() {
            guard !isLoadingDisplay, !didFailDisplay, !isOriginalPromoted, originalPromotionTask == nil,
                  let runtime = currentRuntime else { return }
            let candidateURL: String
            if let orig = currentOriginalURL, !orig.isEmpty, orig != currentDisplayURL {
                candidateURL = orig
            } else if displayWasDownsampled {
                candidateURL = currentDisplayURL
            } else {
                isOriginalPromoted = true; return
            }

            let expectedGen = loadGeneration
            let pipeline = runtime.imagePipeline
            originalPromotionTask = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { if self.loadGeneration == expectedGen { self.originalPromotionTask = nil; self.emitState() } }
                do {
                    let data = try await pipeline.fetchImageData(for: candidateURL)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen,
                          (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold else { return }
                    let decoded = await Self.decodeOffMain(data: data, maxPixelSize: nil)
                    guard !Task.isCancelled, self.loadGeneration == expectedGen,
                          (self.scrollView?.magnification ?? 1.0) > Self.promotionThreshold,
                          let cgImage = decoded?.cgImage else { return }
                    self.isOriginalPromoted = true
                    self.scrollView?.swapPromotedCGImage(cgImage)
                } catch {}
            }
            emitState()
        }

        private struct DecodedBitmap: @unchecked Sendable { let cgImage: CGImage; let wasDownsampled: Bool }

        private nonisolated static func decodeOffMain(data: Data, maxPixelSize: Int?) async -> DecodedBitmap? {
            let detached = Task.detached(priority: .userInitiated) { () -> DecodedBitmap? in
                guard !Task.isCancelled, !data.isEmpty,
                      let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                    return nil
                }
                let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let rawMax = max(
                    (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0,
                    (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
                )
                let limit = maxPixelSize.map { rawMax > 0 ? min(rawMax, $0) : $0 } ?? (rawMax > 0 ? rawMax : nil)
                if let limit {
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: max(64, limit),
                    ]
                    if !Task.isCancelled, let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                        return DecodedBitmap(cgImage: cg, wasDownsampled: maxPixelSize.map { rawMax > $0 } ?? false)
                    }
                }
                guard !Task.isCancelled,
                      let full = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                    return nil
                }
                return DecodedBitmap(cgImage: full, wasDownsampled: false)
            }
            return await withTaskCancellationHandler { await detached.value } onCancel: { detached.cancel() }
        }
    }
}

// MARK: - Centering ClipView, Document Surface & Translation Bubbles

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
    private var bubbleViews: [MacTranslationBubbleView] = []
    private var currentBoxes: [MacTranslatedBubbleBox] = []
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        imageLayer.contentsGravity = .resizeAspect; imageLayer.magnificationFilter = .trilinear; imageLayer.minificationFilter = .trilinear
        layer?.addSublayer(imageLayer)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.contentsScale = window?.backingScaleFactor ?? 2.0; imageLayer.frame = bounds
        CATransaction.commit()
        layoutBubbleViews()
    }

    func setCGImage(_ cgImage: CGImage?) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.contents = cgImage
        CATransaction.commit()
    }

    func updateTranslationBoxes(_ boxes: [MacTranslatedBubbleBox], visible: Bool) {
        if currentBoxes != boxes {
            currentBoxes = boxes
            bubbleViews.forEach { $0.removeFromSuperview() }
            bubbleViews = boxes.map { let v = MacTranslationBubbleView(box: $0); addSubview(v); return v }
        }
        bubbleViews.forEach { $0.isHidden = !visible }
        layoutBubbleViews()
    }

    private func layoutBubbleViews() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        for (idx, view) in bubbleViews.enumerated() where currentBoxes.indices.contains(idx) {
            let n = currentBoxes[idx].normalizedRect
            let x = max(0, min(1, n.minX)) * bounds.width
            let y = max(0, min(1, n.minY)) * bounds.height
            let w = max(0.04, min(1 - max(0, n.minX), n.width)) * bounds.width
            let h = max(0.03, min(1 - max(0, n.minY), n.height)) * bounds.height
            let frame = NSRect(x: x, y: y, width: max(36, w), height: max(22, h)).intersection(bounds)
            view.frame = frame
            view.updateTypography(for: frame.size)
        }
    }
}

private final class MacTranslationBubbleView: NSView {
    private let box: MacTranslatedBubbleBox
    private let textField = NSTextField(wrappingLabelWithString: "")

    init(box: MacTranslatedBubbleBox) {
        self.box = box
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8; layer?.masksToBounds = true; layer?.borderWidth = 0.75
        textField.alignment = .center; textField.maximumNumberOfLines = 0
        textField.lineBreakMode = .byWordWrapping; textField.isSelectable = false
        textField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(textField)
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            textField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor),
            textField.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 3),
            textField.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -3),
        ])
        if let orig = box.originalText?.trimmingCharacters(in: .whitespacesAndNewlines), !orig.isEmpty { toolTip = orig }
        applyAppearanceStyling()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyAppearanceStyling() }

    private func applyAppearanceStyling() {
        let isLight = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) != .darkAqua
        layer?.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.92).cgColor
        layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.55).cgColor
        let attributed = NSMutableAttributedString()
        for segment in ComicColorMarkupParser.parse(box.translatedText).segments {
            let color: NSColor = segment.color.map {
                let rgb = $0.resolvedRGB(onLightBackground: isLight)
                return NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
            } ?? .labelColor
            attributed.append(NSAttributedString(string: segment.text, attributes: [.foregroundColor: color]))
        }
        textField.attributedStringValue = attributed
    }

    func updateTypography(for size: NSSize) {
        let estimated = sqrt(max(32, (size.width * size.height) / CGFloat(max(1, textField.stringValue.count)))) * 0.62
        textField.font = NSFont.systemFont(ofSize: min(max(9.5, estimated), min(20, max(10, size.height * 0.42))), weight: .semibold)
    }
}

// MARK: - Interactive Zoomable NSScrollView

private final class MacZoomCanvasScrollView: NSScrollView {
    private enum ContextMenuTag: Int { case saveOriginal = 1, copyOriginal, reverseSearch }

    private let canvasDocumentView = MacCanvasDocumentView(frame: .zero)
    private var imagePixelSize: NSSize = .zero
    private var lastViewportSize: NSSize = .zero
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

    var currentLanguage: AppLanguage = .zhCN
    var onMagnificationChanged: ((CGFloat) -> Void)?
    var onContextAction: ((MacCanvasContextAction) -> Void)?
    var onSingleClick: (() -> Void)?
    nonisolated(unsafe) private var pendingSingleClickWorkItem: DispatchWorkItem?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let clip = MacCenteringClipView(); clip.drawsBackground = false; clip.postsBoundsChangedNotifications = true
        contentView = clip; documentView = canvasDocumentView
        drawsBackground = false; borderType = .noBorder
        hasHorizontalScroller = false; hasVerticalScroller = false
        automaticallyAdjustsContentInsets = false
        allowsMagnification = true; minMagnification = 1.0; maxMagnification = 6.0; magnification = 1.0
        registerObservers()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        pendingSingleClickWorkItem?.cancel()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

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
                self.onMagnificationChanged?(self.magnification)
            }
        }
        observers = [bObs, mObs]
    }

    override func layout() {
        super.layout()
        if abs(bounds.width - lastViewportSize.width) > 0.5 || abs(bounds.height - lastViewportSize.height) > 0.5 {
            lastViewportSize = bounds.size
            relayoutDocumentToFit(preserveCenterIfZoomed: true)
        }
    }

    func setCGImage(_ cgImage: CGImage?, resetZoom: Bool) {
        imagePixelSize = cgImage.map { NSSize(width: $0.width, height: $0.height) } ?? .zero
        canvasDocumentView.setCGImage(cgImage)
        if resetZoom { magnification = 1.0 }
        relayoutDocumentToFit(preserveCenterIfZoomed: !resetZoom)
    }

    func swapPromotedCGImage(_ cgImage: CGImage) { canvasDocumentView.setCGImage(cgImage) }
    func resetZoomImmediately() { magnification = 1.0; relayoutDocumentToFit(preserveCenterIfZoomed: false) }
    func updateTranslationBoxes(_ boxes: [MacTranslatedBubbleBox], visible: Bool) { canvasDocumentView.updateTranslationBoxes(boxes, visible: visible) }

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
            let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.008 : event.scrollingDeltaY * 0.08
            guard abs(delta) > 0.0001 else { return }
            let clamped = min(maxMagnification, max(minMagnification, magnification * (1.0 + delta)))
            setMagnification(clamped, centeredAt: canvasDocumentView.convert(event.locationInWindow, from: nil))
            onMagnificationChanged?(magnification)
            return
        }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        cancelPendingSingleClick()
        if event.modifierFlags.contains(.control) { super.mouseDown(with: event); return }
        if event.clickCount >= 2 {
            if event.clickCount == 2 {
                handleThreeStepDoubleClick(at: canvasDocumentView.convert(event.locationInWindow, from: nil))
            }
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
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }; self.pendingSingleClickWorkItem = nil; self.onSingleClick?()
        }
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
            if clamped <= 1.001 { self.animator().magnification = 1.0 }
            else { self.animator().setMagnification(clamped, centeredAt: docPoint) }
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in guard let self else { return }; self.onMagnificationChanged?(self.magnification) }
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
        contentView.scroll(to: contentView.constrainBoundsRect(proposed).origin)
        reflectScrolledClipView(contentView)
    }
}
