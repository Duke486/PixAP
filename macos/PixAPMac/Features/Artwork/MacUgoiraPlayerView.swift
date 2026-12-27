import AppKit
import ImageIO
import PixAPCore
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Native macOS Ugoira Player View

/// Pure native macOS 26.0+ Ugoira (animated illustration) player backed by `UgoiraEngine`
/// and a `CADisplayLink`-driven AppKit `CALayer` surface.
///
/// Honors exact per-frame millisecond delays with bounded sliding-window off-main-thread decoding,
/// auto-plays by default without manual play/pause toggles, speed controls, or MP4/Live Photo export,
/// and provides a native right-click `NSMenu` (Save Current Frame, Copy Current Frame, Reverse Image Search).
// 用户决策：动图（Ugoira）默认自动播放，不提供手动播放开关、倍速控制、导出 MP4 或 Live Photo。
struct MacUgoiraPlayerView: View {
    @EnvironmentObject private var appState: MacAppState

    let illust: PixivIllust
    let onContextAction: ((MacCanvasContextAction) -> Void)?
    let onSingleClick: (() -> Void)?

    @StateObject private var controller = MacUgoiraPlaybackController()

    init(
        illust: PixivIllust,
        onContextAction: ((MacCanvasContextAction) -> Void)? = nil,
        onSingleClick: (() -> Void)? = nil
    ) {
        self.illust = illust
        self.onContextAction = onContextAction
        self.onSingleClick = onSingleClick
    }

    var body: some View {
        ZStack {
            if !controller.hasDisplayedFirstFrame {
                MacAsyncImageView(
                    urlString: illust.imageUrls.large.isEmpty ? illust.imageUrls.medium : illust.imageUrls.large,
                    maxPixelSize: 2048,
                    contentMode: .fit
                )
            }

            MacUgoiraSurfaceRepresentable(
                controller: controller,
                language: appState.language,
                onSaveCurrentFrame: handleSaveCurrentFrame,
                onCopyCurrentFrame: handleCopyCurrentFrame,
                onReverseImageSearch: handleReverseImageSearch,
                onSingleClick: onSingleClick
            )
            .opacity(controller.hasDisplayedFirstFrame ? 1.0 : 0.0)

            if controller.isLoading {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(appState.l10n("loading_ugoira", fallback: "正在加载动图…"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 18)
                }
                .allowsHitTesting(false)
            } else if let errorMessage = controller.errorMessage {
                VStack(spacing: 10) {
                    Image(systemName: "play.slash")
                        .font(.system(size: 26, weight: .regular))
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 280)
                    Button(appState.l10n("retry", fallback: "重试")) {
                        controller.load(illust: illust, runtime: appState.runtime, forceRefresh: true)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(18)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if controller.frameCount > 1 {
                VStack {
                    HStack {
                        Spacer()
                        Text("UGOIRA · \(controller.currentFrameIndex + 1)/\(controller.frameCount)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(.black.opacity(0.52), in: Capsule())
                            .padding(14)
                    }
                    Spacer()
                }
                .allowsHitTesting(false)
            }
        }
        .clipped()
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(illust.id)") {
            controller.load(illust: illust, runtime: appState.runtime, forceRefresh: false)
        }
        .onDisappear {
            controller.stopAndRelease()
        }
    }

    // MARK: - Context Menu Handlers

    private func handleSaveCurrentFrame() {
        guard let cgImage = controller.currentFrameCGImage else {
            if let onContextAction {
                onContextAction(.saveCurrentOriginal)
            } else {
                appState.enqueueDownload(for: illust)
            }
            return
        }
        let frameIndex = controller.currentFrameIndex
        let fileName = "\(illust.id)_frame\(frameIndex).png"
        let sanityLevel = illust.sanityLevel
        let savedToast = appState.l10n("saved_to_downloads", fallback: "已保存当前帧")
        Task { @MainActor in
            let pngData = await Task.detached(priority: .userInitiated) {
                Self.encodePNG(from: cgImage)
            }.value
            guard let pngData else { return }
            do {
                _ = try MacFinderSaveManager.shared.saveImageData(
                    pngData,
                    relativeFileName: fileName,
                    sanityLevel: sanityLevel
                )
                appState.showToast(savedToast)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func handleCopyCurrentFrame() {
        guard let cgImage = controller.currentFrameCGImage else {
            onContextAction?(.copyCurrentOriginal)
            return
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([nsImage])
        appState.showToast(appState.l10n("copied", fallback: "已复制当前帧"))
    }

    private func handleReverseImageSearch() {
        if let onContextAction {
            onContextAction(.reverseImageSearch)
            return
        }
        if let url = URL(string: illust.imageUrls.medium) {
            appState.pendingReverseSearchImageURL = url
            appState.selectedSection = .reverseSearch
        }
    }

    private nonisolated static func encodePNG(from cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}

// MARK: - Playback Controller (Bounded Sliding-Window Decode + Exact Delay Timing)

@MainActor
private final class MacUgoiraPlaybackController: ObservableObject {
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var hasDisplayedFirstFrame: Bool = false
    @Published private(set) var currentFrameIndex: Int = 0
    @Published private(set) var frameCount: Int = 0

    private(set) var currentFrameCGImage: CGImage?
    var onRenderCGImage: ((CGImage?) -> Void)?

    private struct PreparedFrame: Sendable {
        let fileURL: URL?
        let delaySeconds: TimeInterval
    }

    private final class FrameBox {
        let cgImage: CGImage
        init(_ cgImage: CGImage) { self.cgImage = cgImage }
    }

    private let frameCache: NSCache<NSNumber, FrameBox> = {
        let cache = NSCache<NSNumber, FrameBox>()
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 64
        return cache
    }()

    private let forwardWindowRadius = 8
    private let maxPixelSize = 2048

    private var frames: [PreparedFrame] = []
    private var inFlightDecodes: [Int: Task<Void, Never>] = [:]
    private var corruptIndices: Set<Int> = []
    private var loadTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lastTickTimestamp: CFTimeInterval = 0
    private var accumulatedElapsed: CFTimeInterval = 0
    private var displayedIndex: Int = -1
    private var didAttemptRepair: Bool = false
    private var activeIllust: PixivIllust?
    private weak var activeRuntime: PixAPRuntime?

    func load(illust: PixivIllust, runtime: PixAPRuntime, forceRefresh: Bool) {
        stopInternal(clearIllust: false)
        activeIllust = illust
        activeRuntime = runtime
        if !forceRefresh {
            didAttemptRepair = false
        }
        generation &+= 1
        let expectedGen = generation
        isLoading = true
        errorMessage = nil
        hasDisplayedFirstFrame = false
        currentFrameIndex = 0
        frameCount = 0
        currentFrameCGImage = nil
        onRenderCGImage?(nil)

        let ugoira = runtime.ugoira
        let illustId = illust.id
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let assets = try await ugoira.loadFrames(illustId: illustId, forceRefresh: forceRefresh)
                guard !Task.isCancelled, self.generation == expectedGen else { return }
                guard !assets.isEmpty else {
                    self.isLoading = false
                    self.errorMessage = PixAPL10n.text(
                        "ugoira_empty_frames",
                        language: runtime.settings.language,
                        fallback: "动图帧为空"
                    )
                    return
                }
                self.configure(assets: assets)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.generation == expectedGen else { return }
                self.isLoading = false
                self.errorMessage = error.localizedDescription
            }
        }
    }

    func stopAndRelease() {
        stopInternal(clearIllust: true)
    }

    private func stopInternal(clearIllust: Bool) {
        generation &+= 1
        loadTask?.cancel()
        loadTask = nil
        for task in inFlightDecodes.values {
            task.cancel()
        }
        inFlightDecodes.removeAll()
        corruptIndices.removeAll()
        frameCache.removeAllObjects()
        frames.removeAll(keepingCapacity: false)
        currentFrameCGImage = nil
        displayedIndex = -1
        lastTickTimestamp = 0
        accumulatedElapsed = 0
        hasDisplayedFirstFrame = false
        currentFrameIndex = 0
        frameCount = 0
        if clearIllust {
            activeIllust = nil
            activeRuntime = nil
        }
    }

    private func configure(assets: [UgoiraFrameAsset]) {
        frames = assets.map { asset in
            let url = DemoAssetBundle.fileURL(for: asset.path) ?? URL(fileURLWithPath: asset.path)
            // Preserve true 60fps (16ms) delays; only clamp corrupt non-positive metadata to 10ms.
            let delaySec = max(0.01, TimeInterval(asset.delayMs) / 1000.0)
            return PreparedFrame(fileURL: url, delaySeconds: delaySec)
        }
        frameCount = frames.count
        currentFrameIndex = 0
        displayedIndex = -1
        lastTickTimestamp = 0
        accumulatedElapsed = 0
        isLoading = false
        errorMessage = nil
        prefetchWindow(around: 0)
    }

    /// Invoked on every display-link frame from `MacUgoiraSurfaceView`.
    func handleDisplayTick(timestamp: CFTimeInterval) {
        guard !frames.isEmpty else { return }

        if displayedIndex == -1 {
            if let first = cachedCGImage(at: currentFrameIndex) {
                present(cgImage: first, at: currentFrameIndex)
            } else {
                prefetchWindow(around: currentFrameIndex)
            }
            lastTickTimestamp = timestamp
            return
        }

        guard frames.count >= 2 else { return }

        if lastTickTimestamp <= 0 {
            lastTickTimestamp = timestamp
            return
        }

        let dt = timestamp - lastTickTimestamp
        lastTickTimestamp = timestamp
        // Clamp stalled ticks (e.g. window miniaturized or app backgrounded) so frames don't fast-forward.
        guard dt > 0, dt < 0.25 else { return }

        accumulatedElapsed += dt
        let activeDelay = frames[currentFrameIndex].delaySeconds
        guard accumulatedElapsed >= activeDelay else { return }

        var nextIndex = currentFrameIndex
        var guardSteps = 0
        while accumulatedElapsed >= frames[nextIndex].delaySeconds && guardSteps < 4 {
            accumulatedElapsed -= frames[nextIndex].delaySeconds
            nextIndex = (nextIndex + 1) % frames.count
            guardSteps += 1
        }
        if accumulatedElapsed > frames[nextIndex].delaySeconds {
            accumulatedElapsed = 0
        }

        if let nextImage = cachedCGImage(at: nextIndex) {
            currentFrameIndex = nextIndex
            present(cgImage: nextImage, at: nextIndex)
            prefetchWindow(around: nextIndex)
        } else {
            // Wait briefly for in-flight decode rather than dropping cadence permanently.
            accumulatedElapsed = min(accumulatedElapsed, activeDelay)
            prefetchWindow(around: nextIndex)
        }
    }

    private func present(cgImage: CGImage, at index: Int) {
        displayedIndex = index
        currentFrameCGImage = cgImage
        if !hasDisplayedFirstFrame {
            hasDisplayedFirstFrame = true
        }
        onRenderCGImage?(cgImage)
    }

    private func cachedCGImage(at index: Int) -> CGImage? {
        frameCache.object(forKey: NSNumber(value: index))?.cgImage
    }

    private func prefetchWindow(around baseIndex: Int) {
        guard !frames.isEmpty else { return }
        let count = frames.count
        let radius = min(forwardWindowRadius, count)
        let expectedGen = generation
        let pixelLimit = maxPixelSize

        for offset in 0..<radius {
            let idx = (baseIndex + offset) % count
            if cachedCGImage(at: idx) != nil || inFlightDecodes[idx] != nil || corruptIndices.contains(idx) {
                continue
            }
            guard let url = frames[idx].fileURL else { continue }

            let task = Task { @MainActor [weak self] in
                guard let self else { return }
                let outcome = await Self.decodeFrameOffMain(url: url, maxPixelSize: pixelLimit)
                guard !Task.isCancelled, self.generation == expectedGen else { return }
                self.inFlightDecodes.removeValue(forKey: idx)

                switch outcome {
                case .decoded(let cgImage):
                    let cost = max(1, cgImage.bytesPerRow * cgImage.height)
                    self.frameCache.setObject(FrameBox(cgImage), forKey: NSNumber(value: idx), cost: cost)
                    if self.displayedIndex == -1 && idx == self.currentFrameIndex {
                        self.present(cgImage: cgImage, at: idx)
                    }
                case .corruptOnDisk:
                    self.corruptIndices.insert(idx)
                    self.attemptLosslessRepairIfNeeded()
                case .transientFailure:
                    break
                }
            }
            inFlightDecodes[idx] = task
        }
    }

    private func attemptLosslessRepairIfNeeded() {
        guard !didAttemptRepair, let illust = activeIllust, let runtime = activeRuntime else { return }
        didAttemptRepair = true
        // UgoiraEngine extracts into a staging directory and atomically replaces only after validating every frame.
        load(illust: illust, runtime: runtime, forceRefresh: true)
    }

    private enum DecodeOutcome: @unchecked Sendable {
        case decoded(CGImage)
        case corruptOnDisk
        case transientFailure
    }

    private nonisolated static func decodeFrameOffMain(url: URL, maxPixelSize: Int) async -> DecodeOutcome {
        let detached = Task.detached(priority: .userInitiated) { () -> DecodeOutcome in
            guard !Task.isCancelled else { return .transientFailure }
            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path) else { return .corruptOnDisk }
            let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else {
                return .corruptOnDisk
            }
            let thumbOpts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: max(256, maxPixelSize),
            ]
            guard !Task.isCancelled else { return .transientFailure }
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
                return .decoded(cgImage)
            }
            return .transientFailure
        }
        return await withTaskCancellationHandler {
            await detached.value
        } onCancel: {
            detached.cancel()
        }
    }
}

// MARK: - AppKit CALayer Surface + CADisplayLink + Right-Click NSMenu

private struct MacUgoiraSurfaceRepresentable: NSViewRepresentable {
    let controller: MacUgoiraPlaybackController
    let language: AppLanguage
    let onSaveCurrentFrame: () -> Void
    let onCopyCurrentFrame: () -> Void
    let onReverseImageSearch: () -> Void
    let onSingleClick: (() -> Void)?

    func makeNSView(context: Context) -> MacUgoiraSurfaceView { let v = MacUgoiraSurfaceView(); bind(v); return v }
    func updateNSView(_ nsView: MacUgoiraSurfaceView, context: Context) { bind(nsView) }
    static func dismantleNSView(_ nsView: MacUgoiraSurfaceView, coordinator: ()) { nsView.stopDisplayLink() }

    private func bind(_ view: MacUgoiraSurfaceView) {
        view.currentLanguage = language
        view.onTick = { [weak controller] timestamp in controller?.handleDisplayTick(timestamp: timestamp) }
        view.onSaveCurrentFrame = onSaveCurrentFrame
        view.onCopyCurrentFrame = onCopyCurrentFrame
        view.onReverseImageSearch = onReverseImageSearch
        view.onSingleClick = onSingleClick
        controller.onRenderCGImage = { [weak view] cgImage in view?.render(cgImage: cgImage) }
    }
}

private final class MacUgoiraSurfaceView: NSView {
    private enum ContextMenuTag: Int {
        case saveCurrentFrame = 1
        case copyCurrentFrame = 2
        case reverseImageSearch = 3
    }

    private final class DisplayLinkTarget: NSObject {
        weak var owner: MacUgoiraSurfaceView?
        init(_ owner: MacUgoiraSurfaceView) { self.owner = owner }
        @objc func step(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                owner?.onTick?(link.timestamp)
            }
        }
    }

    private let frameLayer = CALayer()
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    nonisolated(unsafe) private var windowObservers: [NSObjectProtocol] = []

    var currentLanguage: AppLanguage = .zhCN
    var onTick: ((CFTimeInterval) -> Void)?
    var onSaveCurrentFrame: (() -> Void)?
    var onCopyCurrentFrame: (() -> Void)?
    var onReverseImageSearch: (() -> Void)?
    var onSingleClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        frameLayer.contentsGravity = .resizeAspect
        frameLayer.magnificationFilter = .trilinear
        frameLayer.minificationFilter = .trilinear
        layer?.addSublayer(frameLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        if let link = displayLink {
            link.invalidate()
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.contentsScale = window?.backingScaleFactor ?? 2.0
        frameLayer.frame = bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()
        if let win = window {
            registerWindowObservers(for: win)
            updateDisplayLinkPlaybackState()
        } else {
            stopDisplayLink()
        }
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateDisplayLinkPlaybackState()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateDisplayLinkPlaybackState()
    }

    private func registerWindowObservers(for win: NSWindow) {
        let center = NotificationCenter.default
        for name in [
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
        ] {
            let obs = center.addObserver(forName: name, object: win, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateDisplayLinkPlaybackState()
                }
            }
            windowObservers.append(obs)
        }
    }

    private func removeWindowObservers() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers.removeAll()
    }

    private func updateDisplayLinkPlaybackState() {
        guard let win = window,
              !isHiddenOrHasHiddenAncestor,
              !win.isMiniaturized,
              win.occlusionState.contains(.visible) else {
            displayLink?.isPaused = true
            return
        }
        startDisplayLinkIfNeeded()
        displayLink?.isPaused = false
    }

    func render(cgImage: CGImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameLayer.contents = cgImage
        CATransaction.commit()
    }

    func startDisplayLinkIfNeeded() {
        guard displayLink == nil else { return }
        let proxy = DisplayLinkTarget(self)
        let link = displayLink(target: proxy, selector: #selector(DisplayLinkTarget.step(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control), event.clickCount == 1, let win = window else {
            super.mouseDown(with: event)
            return
        }
        let start = event.locationInWindow
        var maxDrag: CGFloat = 0
        while let next = win.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let cur = next.locationInWindow
            maxDrag = max(maxDrag, hypot(cur.x - start.x, cur.y - start.y))
        }
        if maxDrag <= 4.0 { onSingleClick?() }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()

        func makeItem(titleKey: String, fallback: String, symbol: String, tag: ContextMenuTag) -> NSMenuItem {
            let title = PixAPL10n.text(titleKey, language: currentLanguage, fallback: fallback)
            let item = NSMenuItem(title: title, action: #selector(handleMenuAction(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag.rawValue
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            return item
        }

        menu.addItem(makeItem(
            titleKey: "save_current_frame",
            fallback: "保存当前帧",
            symbol: "square.and.arrow.down",
            tag: .saveCurrentFrame
        ))
        menu.addItem(makeItem(
            titleKey: "copy_current_frame",
            fallback: "复制当前帧",
            symbol: "doc.on.doc",
            tag: .copyCurrentFrame
        ))
        menu.addItem(.separator())
        menu.addItem(makeItem(
            titleKey: "reverse_image_search",
            fallback: "以图搜图",
            symbol: "sparkle.magnifyingglass",
            tag: .reverseImageSearch
        ))
        return menu
    }

    @objc private func handleMenuAction(_ sender: NSMenuItem) {
        guard let tag = ContextMenuTag(rawValue: sender.tag) else { return }
        switch tag {
        case .saveCurrentFrame:
            onSaveCurrentFrame?()
        case .copyCurrentFrame:
            onCopyCurrentFrame?()
        case .reverseImageSearch:
            onReverseImageSearch?()
        }
    }
}
