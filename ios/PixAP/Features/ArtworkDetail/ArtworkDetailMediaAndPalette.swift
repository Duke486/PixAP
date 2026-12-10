import ImageIO
import PixAPCore
import UIKit

/// Shared 60fps `CADisplayLink`-driven Ugoira player with bounded sliding-window downsampled caching.
///
/// Design invariants:
/// - True 60fps+ playback via monotonic `CADisplayLink.timestamp` accumulator (supports 16ms delays; no 33fps clamp).
/// - Strict 1:1 pairing between each frame and its original `delayMs` so a failed frame never misaligns subsequent delays.
/// - Bounded `NSCache` (72 MB cost limit) + ±8 frame sliding-window decode on a dedicated single-lane background queue
///   with ImageIO downsampling, avoiding 600-900 MB full-array RAM spikes and never starving同屏 avatars/related cards.
/// - Weak `DisplayLinkProxy` prevents retain cycles; memory warnings clear the frame cache immediately.
@MainActor
final class UgoiraFramePlayer {
    struct FrameItem: Sendable, Equatable {
        let path: String?
        let url: String?
        let delay: TimeInterval

        init(path: String?, url: String?, delayMs: Int) {
            self.path = path
            self.url = url
            // Preserve true 60fps (16ms) and high-rate delays; only clamp corrupt non-positive metadata to 10ms.
            self.delay = max(0.01, TimeInterval(delayMs) / 1000.0)
        }

        init(path: String?, url: String?, delay: TimeInterval) {
            self.path = path
            self.url = url
            self.delay = max(0.01, delay)
        }
    }

    private final class DisplayLinkProxy: NSObject {
        weak var target: UgoiraFramePlayer?
        init(_ target: UgoiraFramePlayer) {
            self.target = target
        }
        @objc func handleTick(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                target?.handleDisplayLinkTick(link)
            }
        }
    }

    private(set) var frames: [FrameItem] = []
    private(set) var currentIndex: Int = 0
    private(set) var isPlaying: Bool = false
    var maxPixelDimension: CGFloat

    var onFrame: ((_ image: UIImage, _ index: Int, _ total: Int) -> Void)?
    var onAllFramesFailed: (() -> Void)?
    var shouldContinuePlaying: (() -> Bool)?

    private let frameCache: NSCache<NSNumber, UIImage> = {
        let cache = NSCache<NSNumber, UIImage>()
        cache.totalCostLimit = 72 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()

    private let decodeQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "pixap.ugoira.frame.decode"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private var cachedIndices: Set<Int> = []
    private var preloadedImages: [Int: UIImage] = [:]
    private var inFlightIndices: Set<Int> = []
    private var failedIndices: Set<Int> = []
    private var decodeOperations: [Int: BlockOperation] = [:]
    private var remoteTokens: [Int: UUID] = [:]
    private var generation: UInt64 = 0

    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var lastTickTimestamp: CFTimeInterval = 0
    private var accumulatedElapsed: CFTimeInterval = 0
    private var displayedIndex: Int = -1

    private let windowRadius = 8
    private let evictionRadius = 10

    var frameCount: Int { frames.count }
    var hasFrames: Bool { frames.count >= 2 }
    var currentFrameImage: UIImage? { cachedImage(at: currentIndex) }

    init(maxPixelDimension: CGFloat = 1440) {
        self.maxPixelDimension = max(320, maxPixelDimension)
    }

    deinit {
        decodeQueue.cancelAllOperations()
        if let dl = displayLink {
            if Thread.isMainThread {
                dl.invalidate()
            } else {
                DispatchQueue.main.async {
                    dl.invalidate()
                }
            }
        }
    }

    func configure(frames rawFrames: [ArtworkDetailPayload.UgoiraFrame], maxPixelDimension: CGFloat? = nil) {
        if let maxPixelDimension {
            self.maxPixelDimension = max(320, maxPixelDimension)
        }
        let mapped = rawFrames.map { FrameItem(path: $0.path, url: $0.url, delayMs: $0.delayMs) }
        if mapped == self.frames && !mapped.isEmpty {
            return
        }
        resetState()
        self.frames = mapped
        guard !mapped.isEmpty else { return }
        prefetchWindow(around: 0)
    }

    /// Backwards-compatible seeding when callers supply pre-decoded `(images, delays)` pairs.
    func configure(predecodedImages images: [UIImage], delays: [TimeInterval]) {
        resetState()
        guard images.count >= 2 else { return }
        let pairedFrames: [FrameItem] = images.enumerated().map { idx, _ in
            let delay = delays.indices.contains(idx) ? delays[idx] : 0.1
            return FrameItem(path: nil, url: nil, delay: delay)
        }
        self.frames = pairedFrames
        for (idx, img) in images.enumerated() {
            let cost = Self.imageByteCost(img)
            frameCache.setObject(img, forKey: NSNumber(value: idx), cost: cost)
            cachedIndices.insert(idx)
            preloadedImages[idx] = img
        }
        if let first = images.first {
            displayedIndex = 0
            onFrame?(first, 0, images.count)
        }
    }

    func updateMaxPixelDimension(_ nextMaxPx: CGFloat) {
        let clamped = max(320, nextMaxPx)
        guard abs(clamped - maxPixelDimension) > 120 else { return }
        maxPixelDimension = clamped
    }

    func play() {
        guard frames.count >= 2 else { return }
        if let shouldContinue = shouldContinuePlaying, !shouldContinue() {
            pause()
            return
        }
        isPlaying = true
        lastTickTimestamp = 0
        accumulatedElapsed = 0

        if displayLink == nil {
            let proxy = DisplayLinkProxy(self)
            let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.handleTick(_:)))
            let minDelay = frames.map(\.delay).min() ?? 0.033
            if minDelay < 0.015 {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 120, preferred: 120)
            } else {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        if displayedIndex != currentIndex, let img = cachedImage(at: currentIndex) {
            displayedIndex = currentIndex
            onFrame?(img, currentIndex, frames.count)
        }
        prefetchWindow(around: currentIndex)
    }

    func pause() {
        isPlaying = false
        displayLink?.invalidate()
        displayLink = nil
        lastTickTimestamp = 0
        accumulatedElapsed = 0
    }

    func seek(to index: Int) {
        guard frames.indices.contains(index) else { return }
        currentIndex = index
        accumulatedElapsed = 0
        lastTickTimestamp = 0
        if let img = cachedImage(at: index) {
            displayedIndex = index
            onFrame?(img, index, frames.count)
        } else {
            displayedIndex = -1
        }
        prefetchWindow(around: index)
    }

    func handleMemoryWarning() {
        frameCache.removeAllObjects()
        cachedIndices.removeAll()
        if preloadedImages.isEmpty {
            if isPlaying && frames.indices.contains(currentIndex) {
                prefetchWindow(around: currentIndex)
            }
        }
    }

    func stopAndRelease() {
        resetState()
        frames.removeAll(keepingCapacity: false)
    }

    private func resetState() {
        pause()
        generation &+= 1
        decodeQueue.cancelAllOperations()
        decodeOperations.removeAll()
        remoteTokens.values.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        remoteTokens.removeAll()
        inFlightIndices.removeAll()
        failedIndices.removeAll()
        frameCache.removeAllObjects()
        cachedIndices.removeAll()
        preloadedImages.removeAll(keepingCapacity: false)
        currentIndex = 0
        displayedIndex = -1
    }

    private func cachedImage(at index: Int) -> UIImage? {
        if let cached = frameCache.object(forKey: NSNumber(value: index)) {
            return cached
        }
        return preloadedImages[index]
    }

    private func circularDistance(from a: Int, to b: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let direct = abs(a - b)
        return min(direct, count - direct)
    }

    private func nextNonFailedIndex(after start: Int) -> Int? {
        let count = frames.count
        guard count > 0 else { return nil }
        for offset in 1...count {
            let candidate = (start + offset) % count
            if !failedIndices.contains(candidate) {
                return candidate
            }
        }
        return nil
    }

    private func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard isPlaying, frames.count >= 2 else {
            pause()
            return
        }
        if let shouldContinue = shouldContinuePlaying, !shouldContinue() {
            pause()
            return
        }

        if displayedIndex != currentIndex {
            if let img = cachedImage(at: currentIndex) {
                displayedIndex = currentIndex
                onFrame?(img, currentIndex, frames.count)
                prefetchWindow(around: currentIndex)
            } else if failedIndices.contains(currentIndex) {
                if let nextValid = nextNonFailedIndex(after: currentIndex) {
                    currentIndex = nextValid
                    prefetchWindow(around: currentIndex)
                } else {
                    pause()
                    onAllFramesFailed?()
                    return
                }
            } else {
                prefetchWindow(around: currentIndex)
                lastTickTimestamp = link.timestamp
                return
            }
        }

        if lastTickTimestamp <= 0 {
            lastTickTimestamp = link.timestamp
            accumulatedElapsed = 0
            return
        }

        let dt = min(max(0, link.timestamp - lastTickTimestamp), 0.25)
        lastTickTimestamp = link.timestamp
        accumulatedElapsed += dt

        var steps = 0
        let maxSteps = min(frames.count, 8)
        while steps < maxSteps {
            let currentDelay = frames[currentIndex].delay
            guard accumulatedElapsed >= currentDelay else { break }

            let nextIndex = (currentIndex + 1) % frames.count
            if let nextImage = cachedImage(at: nextIndex) {
                accumulatedElapsed -= currentDelay
                currentIndex = nextIndex
                displayedIndex = nextIndex
                onFrame?(nextImage, nextIndex, frames.count)
                prefetchWindow(around: nextIndex)
                steps += 1
            } else if failedIndices.contains(nextIndex) {
                // Keep previous valid visual frame on screen while consuming the failed frame's
                // own exact delay so all subsequent frames stay 100% aligned with their delays.
                accumulatedElapsed -= currentDelay
                currentIndex = nextIndex
                displayedIndex = nextIndex
                prefetchWindow(around: nextIndex)
                steps += 1
                if failedIndices.count >= frames.count {
                    pause()
                    onAllFramesFailed?()
                    return
                }
            } else {
                // Frame still decoding: cap accumulator and wait for decode completion.
                accumulatedElapsed = min(accumulatedElapsed, currentDelay)
                prefetchWindow(around: currentIndex)
                break
            }
        }
    }

    private func prefetchWindow(around center: Int) {
        let count = frames.count
        guard count > 0, preloadedImages.isEmpty else { return }

        var ordered: [Int] = []
        var desiredSet = Set<Int>()
        var forwardSet = Set<Int>()
        ordered.reserveCapacity(min(count, windowRadius * 2 + 1))

        let appendIfNeeded: (Int, Bool) -> Void = { idx, isForward in
            if desiredSet.insert(idx).inserted {
                ordered.append(idx)
                if isForward {
                    forwardSet.insert(idx)
                }
            }
        }

        appendIfNeeded(center, true)
        let maxForward = min(windowRadius, count - 1)
        if maxForward >= 1 {
            for offset in 1...maxForward {
                appendIfNeeded((center + offset) % count, true)
            }
        }
        let maxBackward = min(windowRadius, count - 1)
        if maxBackward >= 1 {
            for offset in 1...maxBackward {
                let idx = (center - offset + count) % count
                appendIfNeeded(idx, false)
            }
        }

        // Cancel decode work outside the active sliding window
        for (idx, op) in Array(decodeOperations) where !desiredSet.contains(idx) {
            op.cancel()
            decodeOperations.removeValue(forKey: idx)
            inFlightIndices.remove(idx)
        }
        for (idx, token) in Array(remoteTokens) where !desiredSet.contains(idx) {
            NativeArtworkImageLoader.shared.cancel(token)
            remoteTokens.removeValue(forKey: idx)
            inFlightIndices.remove(idx)
        }

        // Evict distant frames on long animations so NSCache never thrashes upcoming frames
        if count > 24 {
            for idx in Array(cachedIndices) where circularDistance(from: center, to: idx, count: count) > evictionRadius {
                frameCache.removeObject(forKey: NSNumber(value: idx))
                cachedIndices.remove(idx)
            }
        }

        let gen = generation
        let targetMaxPx = maxPixelDimension

        for idx in ordered {
            guard cachedImage(at: idx) == nil,
                  !inFlightIndices.contains(idx),
                  !failedIndices.contains(idx) else {
                continue
            }
            let frame = frames[idx]
            inFlightIndices.insert(idx)

            if let path = frame.path, !path.isEmpty {
                let op = BlockOperation()
                if idx == center {
                    op.queuePriority = .veryHigh
                } else if forwardSet.contains(idx) {
                    op.queuePriority = .high
                } else {
                    op.queuePriority = .normal
                }
                op.addExecutionBlock { [weak self, weak op] in
                    guard let op, !op.isCancelled else { return }
                    let decoded = Self.decodeLocalFrame(path: path, maxPixelDimension: targetMaxPx)
                    guard !op.isCancelled else { return }
                    let cost = decoded.map { Self.imageByteCost($0) } ?? 0
                    Task { @MainActor [weak self] in
                        guard let self, self.generation == gen else { return }
                        self.decodeOperations.removeValue(forKey: idx)
                        self.inFlightIndices.remove(idx)
                        if let decoded {
                            self.storeDecodedImage(decoded, cost: cost, at: idx)
                        } else {
                            self.handleFrameDecodeFailure(at: idx)
                        }
                    }
                }
                decodeOperations[idx] = op
                decodeQueue.addOperation(op)
            } else if let url = frame.url, !url.isEmpty {
                let token = NativeArtworkImageLoader.shared.loadImage(
                    path: nil,
                    url: url,
                    blurred: false,
                    priority: idx == center,
                    maxPixelDimension: targetMaxPx
                ) { [weak self] decoded in
                    guard let self, self.generation == gen else { return }
                    self.remoteTokens.removeValue(forKey: idx)
                    self.inFlightIndices.remove(idx)
                    if let decoded {
                        let cost = Self.imageByteCost(decoded)
                        self.storeDecodedImage(decoded, cost: cost, at: idx)
                    } else {
                        self.handleFrameDecodeFailure(at: idx)
                    }
                }
                if let token {
                    remoteTokens[idx] = token
                } else {
                    inFlightIndices.remove(idx)
                }
            } else {
                inFlightIndices.remove(idx)
                handleFrameDecodeFailure(at: idx)
            }
        }
    }

    private func storeDecodedImage(_ image: UIImage, cost: Int, at idx: Int) {
        frameCache.setObject(image, forKey: NSNumber(value: idx), cost: cost)
        cachedIndices.insert(idx)
        if idx == currentIndex && displayedIndex != idx {
            displayedIndex = idx
            onFrame?(image, idx, frames.count)
        }
    }

    private func handleFrameDecodeFailure(at idx: Int) {
        failedIndices.insert(idx)
        if failedIndices.count >= frames.count {
            pause()
            onAllFramesFailed?()
        }
    }

    private nonisolated static func decodeLocalFrame(path: String, maxPixelDimension: CGFloat) -> UIImage? {
        if FileManager.default.fileExists(atPath: path) {
            let fileURL = URL(fileURLWithPath: path)
            if let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) {
                let maxPx = max(64, Int(ceil(maxPixelDimension)))
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPx,
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    let img = UIImage(cgImage: cgImage)
                    return img.preparingForDisplay() ?? img
                }
                if let cgImage = CGImageSourceCreateImageAtIndex(
                    source,
                    0,
                    [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                ) {
                    let img = UIImage(cgImage: cgImage)
                    return img.preparingForDisplay() ?? img
                }
            }
        }
        if let bundled = UIImage(named: path) {
            return bundled.preparingForDisplay() ?? bundled
        }
        return nil
    }

    private nonisolated static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let pixels = max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale))
        return pixels * 4
    }
}

extension ArtworkDetailViewController {

    // MARK: - Media Pages, Dynamic Per-Page Aspect Ratios, Progressive Tiers & Ugoira

    private func pagesSignature(for pages: [ArtworkDetailPayload.PageImage]) -> String {
        pages.map { "\($0.lowPreviewUrl ?? $0.lowPreviewPath ?? "")|\($0.previewUrl ?? $0.previewPath ?? "")" }
            .joined(separator: ";")
    }

    func renderMediaPages() {
        let pages = detail.pages.isEmpty
            ? [ArtworkDetailPayload.PageImage(previewPath: nil, previewUrl: nil, originalPath: nil, originalUrl: nil, width: detail.width, height: detail.height)]
            : detail.pages

        let newSig = pagesSignature(for: pages) + (detail.isUgoira ? "|u1" : "|u0")
        if newSig == renderedPagesKey && pageImageViews.count == pages.count {
            return
        }
        renderedPagesKey = newSig
        isPrimaryMediaIdle = false

        pauseUgoiraForLifecycle()
        var preservedImages: [Int: UIImage] = [:]
        for (i, iv) in pageImageViews.enumerated() {
            if let img = iv.image {
                preservedImages[i] = img
            }
        }

        mediaImageTokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        mediaImageTokens.removeAll()
        pageLoadTokens.values.flatMap { $0 }.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        pageLoadTokens.removeAll()
        pageFailedIndices.removeAll()
        pageRetryButtons.removeAll()
        renderedPages = pages
        lastViewportWindowY = -.greatestFiniteMagnitude
        wasInDetailsZone = false
        pageImageViews.removeAll()
        pageContainers.removeAll()
        pageAspectConstraints.removeAll()
        pageLoadingBars.removeAll()
        pageLoadedTiers.removeAll()
        bottomEdgeReflectionView = nil
        bottomEdgeVisibleHeightConstraint = nil
        bottomEdgeReflectionAppliedKey = nil
        mediaStack.arrangedSubviews.forEach {
            mediaStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        for (index, page) in pages.enumerated() {
            let isLastPage = index == pages.count - 1
            let container = UIView()
            container.backgroundColor = .tertiarySystemFill
            container.clipsToBounds = true
            container.layer.cornerRadius = 0
            container.isUserInteractionEnabled = true
            container.tag = index
            container.translatesAutoresizingMaskIntoConstraints = false

            // Only peek RAM cache for ratio estimation; NEVER trigger eager network loads for all pages!
            let pageMaxPx = detailMaxPixelDimension(for: page, at: index)
            let targetCached = NativeArtworkImageLoader.shared.cachedImage(
                path: page.previewPath,
                url: page.previewUrl,
                blurred: false,
                maxPixelDimension: pageMaxPx
            )
            let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
            let lowerCached = hasLowerTier
                ? NativeArtworkImageLoader.shared.cachedImage(
                    path: page.lowPreviewPath,
                    url: page.lowPreviewUrl,
                    blurred: false,
                    maxPixelDimension: 1024
                )
                : nil
            let cardThumbCached: UIImage? = index == 0
                ? (preservedImages[0] ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl
                ))
                : preservedImages[index]

            if let immediateImg = targetCached ?? lowerCached ?? cardThumbCached,
               immediateImg.size.width > 1, immediateImg.size.height > 1 {
                let realRatio = min(max(immediateImg.size.height / immediateImg.size.width, 0.22), 5.0)
                measuredPageRatios[index] = realRatio
            }
            let clampedRatio = resolvedRatioForPage(at: index, page: page)

            let imageView = UIImageView()
            imageView.contentMode = .scaleAspectFit
            imageView.clipsToBounds = true
            imageView.backgroundColor = .clear
            imageView.isUserInteractionEnabled = false
            imageView.tag = index
            imageView.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(imageView)

            let loadingBar = NonLinearHorizontalProgressBar(style: .spotlight)
            loadingBar.translatesAutoresizingMaskIntoConstraints = false
            loadingBar.isHidden = true
            container.addSubview(loadingBar)

            let aspectConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: clampedRatio)
            NSLayoutConstraint.activate([
                imageView.topAnchor.constraint(equalTo: container.topAnchor),
                imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                aspectConstraint,

                loadingBar.centerXAnchor.constraint(equalTo: container.centerXAnchor),
                loadingBar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                loadingBar.widthAnchor.constraint(equalToConstant: 96),
                loadingBar.heightAnchor.constraint(equalToConstant: 3.5),
            ])

            pageContainers[index] = container
            pageAspectConstraints[index] = aspectConstraint
            pageLoadingBars[index] = loadingBar

            // Lightweight translucent capsule (avoids 30-50 live UIBlurEffect compositor passes during scroll!)
            if pages.count > 1 {
                let pill = UIView()
                pill.backgroundColor = UIColor.black.withAlphaComponent(0.56)
                pill.translatesAutoresizingMaskIntoConstraints = false
                pill.clipsToBounds = true
                pill.layer.cornerRadius = 11
                pill.layer.cornerCurve = .continuous
                pill.isUserInteractionEnabled = false
                let label = UILabel()
                label.text = "\(index + 1) / \(pages.count)"
                label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
                label.textColor = .white
                label.translatesAutoresizingMaskIntoConstraints = false
                pill.addSubview(label)
                container.addSubview(pill)
                NSLayoutConstraint.activate([
                    pill.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    pill.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
                    label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
                    label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
                    label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 4),
                    label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -4),
                ])
            }

            if detail.isUgoira && index == 0 {
                let playBtn = UIButton(type: .system)
                var cfg = UIButton.Configuration.glass()
                cfg.cornerStyle = .capsule
                cfg.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
                cfg.baseForegroundColor = .white
                playBtn.configuration = cfg
                playBtn.applyLiquidGlassButtonStyle()
                playBtn.translatesAutoresizingMaskIntoConstraints = false
                playBtn.addTarget(self, action: #selector(toggleUgoiraPlayback), for: .touchUpInside)
                container.addSubview(playBtn)
                NSLayoutConstraint.activate([
                    playBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
                    playBtn.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -12),
                    playBtn.widthAnchor.constraint(equalToConstant: 40),
                    playBtn.heightAnchor.constraint(equalToConstant: 40),
                ])
                ugoiraPlayBadge = playBtn
            }

            let tap = UITapGestureRecognizer(target: self, action: #selector(handleImageTap(_:)))
            container.addGestureRecognizer(tap)
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleMediaPageLongPress(_:)))
            container.addGestureRecognizer(longPress)
            pageImageViews.append(imageView)

            if isLastPage {
                let wrapper = UIView()
                wrapper.backgroundColor = .clear
                wrapper.clipsToBounds = false
                wrapper.translatesAutoresizingMaskIntoConstraints = false

                let reflectionView = UIImageView()
                reflectionView.contentMode = .scaleToFill
                reflectionView.clipsToBounds = false
                reflectionView.isUserInteractionEnabled = false
                reflectionView.isHidden = isTwoColumnActive
                reflectionView.translatesAutoresizingMaskIntoConstraints = false

                wrapper.addSubview(reflectionView)
                wrapper.addSubview(container)

                let visibleHeight = wrapper.bottomAnchor.constraint(
                    equalTo: container.bottomAnchor,
                    constant: isTwoColumnActive ? 0 : 42
                )
                NSLayoutConstraint.activate([
                    container.topAnchor.constraint(equalTo: wrapper.topAnchor),
                    container.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    container.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),

                    reflectionView.topAnchor.constraint(equalTo: container.bottomAnchor, constant: -2),
                    reflectionView.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor),
                    reflectionView.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor),
                    reflectionView.heightAnchor.constraint(equalToConstant: 44),

                    visibleHeight,
                ])
                bottomEdgeReflectionView = reflectionView
                bottomEdgeVisibleHeightConstraint = visibleHeight
                mediaStack.addArrangedSubview(wrapper)
            } else {
                mediaStack.addArrangedSubview(container)
            }

            // Seed page 0 immediately from RAM cache for 0ms zoom-in frame fidelity.
            if index == 0, let seed = targetCached ?? lowerCached ?? cardThumbCached {
                let seedTier = targetCached != nil ? 3 : (lowerCached != nil ? 2 : 1)
                applyLoadedImage(seed, at: 0, tier: seedTier, tag: "seed", animated: false)
            }
        }

        if detail.isUgoira {
            if !loadedUgoiraFrames.isEmpty {
                configureUgoiraPlayer(with: loadedUgoiraFrames)
            } else if let frames = detail.ugoiraFrames, !frames.isEmpty {
                loadedUgoiraFrames = frames
                configureUgoiraPlayer(with: frames)
            }
        }
        padLoadStage = isTwoColumnActive ? .stage1PrimaryPages : .stage3FullViewport
        schedulePadStageFallbackIfNeeded()
        updatePadLeftVerticalAlignment()
        updateJumpButtonState(animated: false)
        updateVisibleMediaPages(force: true)
        advancePadLoadStageIfReady()
        evaluatePrimaryMediaIdleIfNeeded()
    }

    /// Schedules a bounded safety transition for iPad's 3-stage pipeline so slow network
    /// on page 1/2 or the first 6 related works never stalls subsequent stages indefinitely.
    private func schedulePadStageFallbackIfNeeded() {
        padStageFallbackWorkItem?.cancel()
        padStageFallbackWorkItem = nil
        guard isTwoColumnActive, padLoadStage != .stage3FullViewport else { return }

        let delay: TimeInterval = padLoadStage == .stage1PrimaryPages ? 0.45 : 0.55
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isTwoColumnActive else { return }
            if self.padLoadStage == .stage1PrimaryPages {
                self.transitionPadLoadStage(to: .stage2LeadRelated)
            } else if self.padLoadStage == .stage2LeadRelated {
                self.transitionPadLoadStage(to: .stage3FullViewport)
            }
        }
        padStageFallbackWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    func advancePadLoadStageIfReady() {
        guard isTwoColumnActive else { return }
        switch padLoadStage {
        case .stage1PrimaryPages:
            let primaryCount = min(2, renderedPages.count)
            guard primaryCount > 0 else {
                transitionPadLoadStage(to: .stage2LeadRelated)
                return
            }
            let ready = (0..<primaryCount).allSatisfy { idx in
                (pageLoadedTiers[idx] ?? 0) >= 2 || pageFailedIndices.contains(idx)
            }
            if ready {
                transitionPadLoadStage(to: .stage2LeadRelated)
            }
        case .stage2LeadRelated:
            if relatedState == .empty {
                transitionPadLoadStage(to: .stage3FullViewport)
            } else if relatedState == .loaded && relatedMasonryView.areLeadCardsSettled(limit: 6) {
                transitionPadLoadStage(to: .stage3FullViewport)
            }
        case .stage3FullViewport:
            break
        }
    }

    private func transitionPadLoadStage(to next: PadLoadStage) {
        guard next.rawValue > padLoadStage.rawValue else { return }
        padLoadStage = next
        schedulePadStageFallbackIfNeeded()
        updateVisibleRelatedCards(force: true)
        if next == .stage3FullViewport {
            updateVisibleMediaPages(force: true)
        } else {
            advancePadLoadStageIfReady()
        }
    }

    /// Viewport-windowed multi-page loader & offscreen memory evictor:
    /// - On iPad Stage 1 & Stage 2: strictly prioritizes ONLY pages `0..<min(2, count)`
    ///   until the first 2 pages and lead 6 related cards settle (or the user actively
    ///   scrolls past page 1, which immediately promotes to Stage 3).
    /// - On iPad Stage 3: strictly loads ONLY `[firstVis ... lastVis + 1]` (plus `firstVis - 1`)
    ///   and evicts bitmaps > 2 pages away so multi-page NSFW browsing stays locked at 120fps.
    /// - On iPhone: loads `[firstVis - 1 ... lastVis + 2]`, cancels intermediate pages on
    ///   jump-to-info, and skips redundant rescans once inside the details/related zone.
    func updateVisibleMediaPages(force: Bool = false, prioritizeLastPage: Bool = false) {
        let count = renderedPages.count
        guard count > 0, pageImageViews.count == count else { return }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let offsetY = activeScroll.contentOffset.y

        // Once scrolled completely past all artwork pages into the caption/related zone on
        // single-column layout, keep the last 2 pages resident and skip redundant per-80pt
        // scans/evictions so scrolling inside the details & related area stays locked at 120fps.
        let mediaHeight = mediaStack.bounds.height
        let inDetailsZone = !isTwoColumnActive && !isJumpingToDetails && mediaHeight > 20 && offsetY > mediaHeight + 120
        if inDetailsZone && wasInDetailsZone && !force {
            return
        }
        if !force && abs(offsetY - lastViewportWindowY) < 80 {
            return
        }
        lastViewportWindowY = offsetY
        wasInDetailsZone = inDetailsZone

        let viewportH = max(activeScroll.bounds.height, view.bounds.height, 600)
        let visMinY = offsetY
        let visMaxY = offsetY + viewportH
        let useLongMangaWindow = count > 8
        let loadMinY = visMinY - viewportH * 1.8
        let loadMaxY = visMaxY + viewportH * 1.8
        let evictMinY = visMinY - viewportH * 3.5
        let evictMaxY = visMaxY + viewportH * 3.5

        var desiredLoad = Set<Int>()
        var keepResident = Set<Int>()
        var visibleNow = Set<Int>()

        if isJumpingToDetails {
            // Cancel every intermediate page; keep ONLY last page!
            let lastIdx = count - 1
            desiredLoad.insert(lastIdx)
            keepResident.insert(lastIdx)
            visibleNow.insert(lastIdx)
        } else {
            var firstVis: Int?
            var lastVis: Int?
            var windowLoadIndices = Set<Int>()
            var windowResidentIndices = Set<Int>()

            for idx in 0..<count {
                guard let container = pageContainers[idx] else { continue }
                let hostView = (idx == count - 1) ? (container.superview ?? container) : container
                let frame = hostView.frame
                // Before first layout pass, frames are zero -> default to page 0..1.
                if frame.height <= 1 {
                    if idx <= 1 {
                        firstVis = firstVis ?? 0
                        lastVis = max(lastVis ?? 0, idx)
                        windowLoadIndices.insert(idx)
                        windowResidentIndices.insert(idx)
                    }
                    continue
                }
                if frame.maxY >= visMinY && frame.minY <= visMaxY {
                    firstVis = firstVis ?? idx
                    lastVis = idx
                    visibleNow.insert(idx)
                }
                if useLongMangaWindow {
                    if frame.maxY >= evictMinY && frame.minY <= evictMaxY {
                        windowResidentIndices.insert(idx)
                    }
                    if frame.maxY >= loadMinY && frame.minY <= loadMaxY {
                        windowLoadIndices.insert(idx)
                    }
                }
            }

            // If the user actively scrolls past page 1 on iPad, promote to Stage 3 immediately
            // so scrolling is never starved waiting for related cards.
            if isTwoColumnActive && padLoadStage != .stage3FullViewport, let lv = lastVis, lv >= 2 {
                padLoadStage = .stage3FullViewport
                padStageFallbackWorkItem?.cancel()
                padStageFallbackWorkItem = nil
                updateVisibleRelatedCards(force: true)
            }

            if isTwoColumnActive && padLoadStage != .stage3FullViewport {
                // Stage 1 / Stage 2 on iPad: strictly first 2 artwork pages only!
                let cap = min(count - 1, 1)
                for i in 0...cap {
                    desiredLoad.insert(i)
                    keepResident.insert(i)
                    visibleNow.insert(i)
                }
            } else if let fv = firstVis, let lv = lastVis {
                if useLongMangaWindow {
                    // Long multi-page manga (> 8 pages): strict viewport-distance sliding window.
                    // Load within ±1.8x viewport height (bounded to at most fv-2...lv+3 to prevent
                    // concurrent bursts on tiny panels) and evict bitmaps outside ±3.5x viewport height,
                    // preserving exact measured aspect constraints so scroll position never jumps.
                    let clampedLow = max(0, fv - 2)
                    let clampedHigh = min(count - 1, lv + 3)
                    for idx in windowLoadIndices where idx >= clampedLow && idx <= clampedHigh {
                        desiredLoad.insert(idx)
                    }
                    for idx in fv...lv {
                        desiredLoad.insert(idx)
                    }
                    keepResident.formUnion(windowResidentIndices)
                    keepResident.formUnion(desiredLoad)
                } else {
                    let loadLow = max(0, fv - 1)
                    let loadHigh = min(count - 1, lv + (isTwoColumnActive ? 1 : 2))
                    for i in loadLow...loadHigh { desiredLoad.insert(i) }

                    let evictRadius = isTwoColumnActive ? 2 : 3
                    let residentLow = max(0, fv - evictRadius)
                    let residentHigh = min(count - 1, lv + evictRadius)
                    for i in residentLow...residentHigh { keepResident.insert(i) }
                }
            } else {
                // Scrolled into details/related section below all media pages -> keep last page only!
                let lastIdx = count - 1
                desiredLoad.insert(lastIdx)
                keepResident.insert(lastIdx)
                if lastIdx > 0 { keepResident.insert(lastIdx - 1) }
            }

            if prioritizeLastPage {
                desiredLoad.insert(count - 1)
                keepResident.insert(count - 1)
            }
        }

        // 1) Cancel in-flight loads outside `desiredLoad`, and evict bitmaps outside `keepResident`.
        for idx in 0..<count {
            if !desiredLoad.contains(idx) {
                cancelPageLoads(at: idx)
                pageLoadingBars[idx]?.stopAnimating(animated: false)
                pageLoadingBars[idx]?.isHidden = true
            }
            if !keepResident.contains(idx) {
                pageFailedIndices.remove(idx)
                hidePageRetryButton(at: idx)
                let iv = pageImageViews[idx]
                if iv.image != nil {
                    iv.image = nil
                    iv.alpha = 0
                    pageContainers[idx]?.backgroundColor = .tertiarySystemFill
                    pageLoadedTiers[idx] = 0
                }
            }
        }

        // 2) Ensure pages in `desiredLoad` are populated (from RAM cache or network).
        // Load currently visible pages first, then lookahead neighbors.
        let orderedTargets = desiredLoad.sorted { lhs, rhs in
            let lVis = visibleNow.contains(lhs)
            let rVis = visibleNow.contains(rhs)
            if lVis != rVis { return lVis }
            if prioritizeLastPage {
                if lhs == count - 1 { return true }
                if rhs == count - 1 { return false }
            }
            return lhs < rhs
        }

        for idx in orderedTargets {
            ensurePageLoaded(at: idx, highPriority: visibleNow.contains(idx) || (prioritizeLastPage && idx == count - 1))
        }
        evaluatePrimaryMediaIdleIfNeeded()
    }

    private func cancelPageLoads(at index: Int) {
        if let tokens = pageLoadTokens.removeValue(forKey: index) {
            tokens.forEach { NativeArtworkImageLoader.shared.cancel($0) }
        }
    }

    /// Caps detail-column decoded bitmap dimensions to ~1.5x the column pixel width
    /// (preserving full original resolution for `ArtworkZoomViewController` while keeping
    /// 100-page manga memory footprint bounded). Ultra-tall vertical strips (`ratio > 2.4`)
    /// opt out of downsampling so small horizontal text stays razor sharp.
    private func detailMaxPixelDimension(for page: ArtworkDetailPayload.PageImage, at index: Int) -> CGFloat? {
        let ratio = resolvedRatioForPage(at: index, page: page)
        guard ratio <= 2.4 else { return nil }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let fallbackColW: CGFloat = isTwoColumnActive
            ? max(360, view.bounds.width * 0.56)
            : max(360, view.bounds.width)
        let columnWidthPt = activeScroll.bounds.width > 20 ? activeScroll.bounds.width : fallbackColW
        let scale = max(traitCollection.displayScale, 2.0)
        let targetWidthPx = columnWidthPt * scale * 1.5
        let targetMaxSide = ceil(targetWidthPx * max(1.0, min(ratio, 1.5)))
        return min(2560, max(1440, targetMaxSide))
    }

    private func ensurePageLoaded(at index: Int, highPriority: Bool) {
        guard renderedPages.indices.contains(index),
              pageImageViews.indices.contains(index) else { return }

        let imageView = pageImageViews[index]
        let currentTier = pageLoadedTiers[index] ?? 0
        if currentTier >= 3 && imageView.image != nil {
            return
        }
        // Already fetching this page (regardless of whether a preview image is visible yet)
        if !(pageLoadTokens[index]?.isEmpty ?? true) {
            return
        }
        // Wait for explicit user retry tap if target load failed on this page
        if pageFailedIndices.contains(index) {
            return
        }

        let page = renderedPages[index]
        let loadingBar = pageLoadingBars[index]
        let pageMaxPx = detailMaxPixelDimension(for: page, at: index)

        let targetCached = NativeArtworkImageLoader.shared.cachedImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            maxPixelDimension: pageMaxPx
        )
        if let targetCached {
            cancelPageLoads(at: index)
            pageFailedIndices.remove(index)
            hidePageRetryButton(at: index)
            applyLoadedImage(targetCached, at: index, tier: 3, tag: "target", animated: false)
            return
        }

        let hasLowerTier = (page.lowPreviewPath?.isEmpty == false) || (page.lowPreviewUrl?.isEmpty == false)
        let lowerCached = hasLowerTier
            ? NativeArtworkImageLoader.shared.cachedImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                maxPixelDimension: 1024
            )
            : nil

        if let lowerCached, currentTier < 2 {
            hidePageRetryButton(at: index)
            applyLoadedImage(lowerCached, at: index, tier: 2, tag: "low", animated: false)
        } else if index == 0, currentTier < 1,
                  let thumb = NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                    path: initialCard.imagePath,
                    url: initialCard.imageUrl
                  ) {
            hidePageRetryButton(at: index)
            applyLoadedImage(thumb, at: index, tier: 1, tag: "thumb", animated: false)
        } else if imageView.image == nil {
            hidePageRetryButton(at: index)
            loadingBar?.isHidden = false
            loadingBar?.startAnimating()
        }

        guard pageLoadTokens[index]?.isEmpty ?? true else { return }
        var tokens: [UUID] = []
        var lowTokenRef: UUID?
        var targetCompletedSynchronously = false

        let targetEqualsLower = (page.lowPreviewPath == page.previewPath && page.lowPreviewUrl == page.previewUrl)
        if hasLowerTier && !targetEqualsLower && (pageLoadedTiers[index] ?? 0) < 2 {
            if let lowToken = NativeArtworkImageLoader.shared.loadImage(
                path: page.lowPreviewPath,
                url: page.lowPreviewUrl,
                blurred: false,
                priority: highPriority,
                maxPixelDimension: 1024,
                completion: { [weak self] image in
                    guard let self, let image else { return }
                    self.hidePageRetryButton(at: index)
                    self.applyLoadedImage(image, at: index, tier: 2, tag: "low", animated: true)
                }
            ) {
                lowTokenRef = lowToken
                tokens.append(lowToken)
            }
        }

        var isSyncCall = true
        if let targetToken = NativeArtworkImageLoader.shared.loadImage(
            path: page.previewPath,
            url: page.previewUrl,
            blurred: false,
            priority: highPriority,
            maxPixelDimension: pageMaxPx,
            completion: { [weak self] image in
                if isSyncCall {
                    targetCompletedSynchronously = true
                }
                guard let self else { return }
                // Cancel any residual lower-tier load token before applying final result.
                self.cancelPageLoads(at: index)
                if let image {
                    self.pageFailedIndices.remove(index)
                    self.hidePageRetryButton(at: index)
                    self.applyLoadedImage(image, at: index, tier: 3, tag: "target", animated: true)
                } else {
                    self.pageLoadingBars[index]?.stopAnimating(animated: false)
                    self.pageLoadingBars[index]?.isHidden = true
                    self.pageFailedIndices.insert(index)
                    if self.pageImageViews.indices.contains(index),
                       self.pageImageViews[index].image == nil {
                        self.showPageRetryButton(at: index)
                    } else if index == self.renderedPages.count - 1 {
                        self.refreshBottomEdgeReflectionIfNeeded(animated: true)
                    }
                    if self.isTwoColumnActive && index < 2 && self.padLoadStage == .stage1PrimaryPages {
                        self.advancePadLoadStageIfReady()
                    }
                }
                self.evaluatePrimaryMediaIdleIfNeeded()
            }
        ) {
            tokens.append(targetToken)
        }
        isSyncCall = false

        if targetCompletedSynchronously {
            if let lowTokenRef {
                NativeArtworkImageLoader.shared.cancel(lowTokenRef)
            }
            pageLoadTokens.removeValue(forKey: index)
        } else if !tokens.isEmpty {
            isPrimaryMediaIdle = false
            pageLoadTokens[index] = tokens
        }
    }

    private func showPageRetryButton(at index: Int) {
        guard let container = pageContainers[index] else { return }
        if let existing = pageRetryButtons[index] {
            existing.isHidden = false
            container.bringSubviewToFront(existing)
            return
        }
        let button = UIButton(type: .system)
        var cfg = UIButton.Configuration.glass()
        cfg.cornerStyle = .capsule
        cfg.image = UIImage(
            systemName: "arrow.clockwise",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        )
        cfg.title = PixAPL10n.text(
            "retry",
            language: PixAPRuntime.shared.settings.language,
            fallback: "重试"
        )
        cfg.imagePadding = 6
        cfg.baseForegroundColor = .label
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16)
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 13, weight: .semibold)
            return out
        }
        button.configuration = cfg
        button.applyLiquidGlassButtonStyle()
        button.tag = index
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addTarget(self, action: #selector(handleRetryMediaPage(_:)), for: .touchUpInside)
        container.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])
        pageRetryButtons[index] = button
    }

    private func hidePageRetryButton(at index: Int) {
        pageRetryButtons[index]?.isHidden = true
    }

    @objc private func handleRetryMediaPage(_ sender: UIButton) {
        let index = sender.tag
        guard renderedPages.indices.contains(index) else { return }
        PixAPHaptics.selection()
        pageFailedIndices.remove(index)
        hidePageRetryButton(at: index)
        ensurePageLoaded(at: index, highPriority: true)
    }

    // 用户决策：详情页邻页预取严格让位于本页（尤其多图作品），仅在本页首屏/可见图片加载空闲后轻量预取 1 个邻页的首图预览，禁止过度预载。
    func evaluatePrimaryMediaIdleIfNeeded() {
        let count = renderedPages.count
        let expectedCount = max(1, detail.expectedPageCount ?? count)
        guard count > 0,
              count >= expectedCount,
              pageImageViews.count == count,
              pageLoadTokens.isEmpty,
              mediaImageTokens.isEmpty,
              !isFetchingUgoiraFrames else {
            isPrimaryMediaIdle = false
            return
        }

        let settled: Bool
        if count == 1 {
            settled = ((pageLoadedTiers[0] ?? 0) >= 3 && pageImageViews[0].image != nil)
                || pageFailedIndices.contains(0)
        } else {
            let visibleIndices = currentVisibleMediaPageIndices()
            let requiredIndices = visibleIndices.isEmpty ? [count - 1] : visibleIndices
            settled = requiredIndices.allSatisfy { idx in
                guard pageImageViews.indices.contains(idx) else { return false }
                return ((pageLoadedTiers[idx] ?? 0) >= 3 && pageImageViews[idx].image != nil)
                    || pageFailedIndices.contains(idx)
            }
        }

        if settled {
            if !isPrimaryMediaIdle {
                isPrimaryMediaIdle = true
                onPrimaryMediaIdle?()
                scheduleAuthorRecentWorksFetchIfReady()
            }
        } else {
            isPrimaryMediaIdle = false
        }
    }

    private func currentVisibleMediaPageIndices() -> [Int] {
        let count = renderedPages.count
        guard count > 0 else { return [] }
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let offsetY = activeScroll.contentOffset.y
        let viewportH = max(activeScroll.bounds.height, view.bounds.height, 600)
        let visMinY = offsetY
        let visMaxY = offsetY + viewportH

        var visible: [Int] = []
        var anyLaidOut = false
        for idx in 0..<count {
            guard let container = pageContainers[idx] else { continue }
            let hostView = (idx == count - 1) ? (container.superview ?? container) : container
            let frame = hostView.frame
            guard frame.height > 1 else { continue }
            anyLaidOut = true
            if frame.maxY >= visMinY && frame.minY <= visMaxY {
                visible.append(idx)
            }
        }
        if !anyLaidOut {
            let cap = min(count - 1, 1)
            return Array(0...cap)
        }
        return visible
    }

    private func applyLoadedImage(_ img: UIImage, at index: Int, tier: Int, tag: String, animated: Bool) {
        guard pageImageViews.indices.contains(index) else { return }
        let currentTier = pageLoadedTiers[index] ?? 0
        guard tier >= currentTier else { return }
        pageLoadedTiers[index] = tier

        let imageView = pageImageViews[index]
        let container = pageContainers[index]
        let loadingBar = pageLoadingBars[index]

        loadingBar?.stopAnimating(animated: animated)
        loadingBar?.isHidden = true
        container?.backgroundColor = .clear
        imageView.setArtworkImage(img, animated: animated, duration: 0.20)
        updatePageAspectRatioIfNeeded(at: index, for: img)

        if index == renderedPages.count - 1, tier >= 3 {
            refreshBottomEdgeReflectionIfNeeded(animated: animated)
        }
        if index == 0 {
            extractPaletteIfNeeded(from: img)
            updatePadAmbientGlow(from: img, animated: animated)
            if tier >= 3 {
                scheduleAuthorRecentWorksFetchIfReady()
            }
        }
        if isTwoColumnActive && index < 2 && padLoadStage == .stage1PrimaryPages {
            advancePadLoadStageIfReady()
        }
    }

    /// Computes the bottom-edge reflection bitmap at most once for the final-resolution
    /// last page (or on 2-column -> 1-column rotation when previously skipped), using a
    /// tier-independent cache key so progressive swaps never repeat convolution work.
    func refreshBottomEdgeReflectionIfNeeded(animated: Bool) {
        guard !isTwoColumnActive,
              let edgeView = bottomEdgeReflectionView,
              let lastIndex = renderedPages.indices.last,
              pageImageViews.indices.contains(lastIndex) else {
            return
        }
        let lastTier = pageLoadedTiers[lastIndex] ?? 0
        guard lastTier >= 3 || pageFailedIndices.contains(lastIndex) else {
            return
        }
        guard let sourceImage = pageImageViews[lastIndex].image else {
            return
        }
        let cacheKey = "prog4-\(artworkID)-\(lastIndex)"
        if bottomEdgeReflectionAppliedKey == cacheKey && edgeView.image != nil {
            return
        }
        bottomEdgeReflectionAppliedKey = cacheKey
        NativeArtworkImageLoader.shared.loadBottomEdgeReflection(
            from: sourceImage,
            cacheIdentifier: cacheKey
        ) { [weak self] reflected in
            guard let self,
                  !self.isTwoColumnActive,
                  self.bottomEdgeReflectionAppliedKey == cacheKey,
                  let currentEdgeView = self.bottomEdgeReflectionView,
                  let reflected else {
                return
            }
            currentEdgeView.setArtworkImage(reflected, animated: animated, duration: 0.20)
        }
    }

    /// Synchronizes the 2-column ambient backdrop glow when rotating or switching
    /// from single-column to two-column layout after page 0 has already loaded.
    func refreshPadAmbientGlowIfNeeded(animated: Bool) {
        guard isTwoColumnActive else { return }
        if padAmbientGlowView.image != nil {
            updatePadAmbientGlowVisibility(animated: animated)
            return
        }
        let page0 = renderedPages.first
        if let source = pageImageViews.first?.image
            ?? NativeArtworkImageLoader.shared.cachedBestAvailableImage(
                path: page0?.previewPath ?? initialCard.imagePath,
                url: page0?.previewUrl ?? initialCard.imageUrl
            ) {
            updatePadAmbientGlow(from: source, animated: animated)
        } else {
            updatePadAmbientGlowVisibility(animated: animated)
        }
    }

    /// Dynamically adapts each page's height constraint to its actual loaded image aspect
    /// ratio WITHOUT causing vertical scroll jumps when pages above/at the top edge settle.
    private func updatePageAspectRatioIfNeeded(at index: Int, for image: UIImage) {
        guard image.size.width > 1, image.size.height > 1,
              let container = pageContainers[index] else { return }

        let actualRatio = min(max(image.size.height / image.size.width, 0.22), 5.0)
        let hadMeasuredRatio = measuredPageRatios[index] != nil
        let previousRatio = measuredPageRatios[index] ?? pageAspectConstraints[index]?.multiplier ?? actualRatio
        let threshold: CGFloat = hadMeasuredRatio ? 0.025 : 0.01
        guard abs(actualRatio - previousRatio) > threshold || pageAspectConstraints[index] == nil else {
            return
        }

        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let oldHeight = container.bounds.height
        let hostView = (index == renderedPages.count - 1) ? (container.superview ?? container) : container
        let hostMinY = hostView.frame.minY
        let shouldCompensateOffset = oldHeight > 1 && hostMinY < activeScroll.contentOffset.y + 4

        measuredPageRatios[index] = actualRatio
        UIView.performWithoutAnimation {
            if let oldConstraint = pageAspectConstraints[index] {
                oldConstraint.isActive = false
            }
            let nextConstraint = container.heightAnchor.constraint(equalTo: container.widthAnchor, multiplier: actualRatio)
            nextConstraint.isActive = true
            pageAspectConstraints[index] = nextConstraint

            if shouldCompensateOffset && container.bounds.width > 1 {
                let newHeight = container.bounds.width * actualRatio
                let delta = newHeight - oldHeight
                if abs(delta) > 0.5 {
                    activeScroll.layoutIfNeeded()
                    activeScroll.contentOffset.y += delta
                }
            }
        }

        if index == 0 {
            applyLandscapeTopSafeInsetIfNeeded()
        }
        if isTwoColumnActive {
            updatePadLeftVerticalAlignment()
        }
        updateJumpButtonState(animated: false)
    }

    // MARK: - Dynamic Theme Palette (Extracted from First Page)

    private func extractPaletteIfNeeded(from image: UIImage) {
        guard !didExtractPalette else { return }
        didExtractPalette = true
        NativeArtworkImageLoader.shared.extractArtworkPalette(
            from: image,
            cacheIdentifier: "\(artworkID)"
        ) { [weak self] palette in
            guard let self else { return }
            guard palette != self.currentPalette else { return }
            self.currentPalette = palette
            self.applyDynamicPalette(animated: true)
        }
    }

    func applyDynamicPalette(animated: Bool) {
        let palette = currentPalette
        let applyBlock = {
            self.infoCardTintView.backgroundColor = palette.infoCardTintOverlay
            self.authorCard.backgroundColor = palette.authorCardBackground
            self.authorCard.layer.borderColor = palette.authorCardBorder.resolvedColor(with: self.traitCollection).cgColor
            self.authorRecentStripView.applyPalette(palette, traitCollection: self.traitCollection)
            self.seriesBannerView.applyPalette(palette, traitCollection: self.traitCollection)
            self.metadataBadgesView.applyPalette(palette, traitCollection: self.traitCollection)
            self.tagsContainer.applyPalette(palette, traitCollection: self.traitCollection)
            self.updateCaptionLinkColors()
            self.updateFollowAppearance()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled && view.window != nil {
            UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                applyBlock()
            }
        } else {
            applyBlock()
        }
    }

    // MARK: - Ugoira Async Loading & 60fps Sliding-Window Playback

    var isUgoiraPlaybackAllowed: Bool {
        isViewCurrentlyVisible
            && view.window != nil
            && !hasActiveModalPresentation
            && UIApplication.shared.applicationState == .active
    }

    func ugoiraDetailMaxPixelDimension() -> CGFloat {
        let activeScroll = isTwoColumnActive ? padLeftScroll : phoneScrollView
        let fallbackColW: CGFloat = isTwoColumnActive
            ? max(360, view.bounds.width * 0.56)
            : max(360, view.bounds.width)
        let colW = activeScroll.bounds.width > 20 ? activeScroll.bounds.width : fallbackColW
        let scale = max(traitCollection.displayScale, 2.0)
        let firstPage = renderedPages.first ?? ArtworkDetailPayload.PageImage(
            previewPath: nil,
            previewUrl: nil,
            originalPath: nil,
            originalUrl: nil,
            width: detail.width,
            height: detail.height
        )
        let ratio = resolvedRatioForPage(at: 0, page: firstPage)
        let maxSidePt = max(colW, colW * min(ratio, 1.5))
        return min(1440, max(720, ceil(maxSidePt * scale)))
    }

    /// Asynchronously fetches Ugoira ZIP frames without blocking initial detail metadata or cover image.
    func fetchUgoiraFramesAsyncIfNeeded() {
        guard detail.isUgoira || initialCard.isUgoira else { return }
        guard loadedUgoiraFrames.isEmpty, ugoiraFetchTask == nil else { return }
        let id = artworkID
        isFetchingUgoiraFrames = true
        ugoiraFetchTask = Task { @MainActor [weak self] in
            let frames = await NativeCoreService.shared.fetchUgoiraFrames(illustId: id)
            guard let self, !Task.isCancelled else { return }
            self.ugoiraFetchTask = nil
            self.isFetchingUgoiraFrames = false
            guard frames.count >= 2 else {
                self.evaluatePrimaryMediaIdleIfNeeded()
                return
            }
            self.loadedUgoiraFrames = frames
            self.configureUgoiraPlayer(with: frames)
            self.evaluatePrimaryMediaIdleIfNeeded()
        }
    }

    func configureUgoiraPlayer(with frames: [ArtworkDetailPayload.UgoiraFrame]) {
        guard frames.count >= 2 else { return }
        let maxPx = ugoiraDetailMaxPixelDimension()
        let player: UgoiraFramePlayer
        if let existing = ugoiraPlayer {
            player = existing
        } else {
            player = UgoiraFramePlayer(maxPixelDimension: maxPx)
            player.onFrame = { [weak self] image, _, _ in
                guard let self, let firstImageView = self.pageImageViews.first else { return }
                firstImageView.image = image
                firstImageView.alpha = 1
                self.pageContainers[0]?.backgroundColor = .clear
                self.pageLoadingBars[0]?.stopAnimating(animated: false)
                self.pageLoadingBars[0]?.isHidden = true
                self.hidePageRetryButton(at: 0)
            }
            player.shouldContinuePlaying = { [weak self] in
                guard let self else { return false }
                return self.ugoiraPlaying && self.isUgoiraPlaybackAllowed
            }
            ugoiraPlayer = player
        }
        player.configure(frames: frames, maxPixelDimension: maxPx)
        syncUgoiraPlaybackState()
    }

    // 用户决策：动图默认自动播放（无手动播放偏好开关），退后台、失活或被 .overFullScreen 画师主页遮盖时立即停播，回到前景可见时自动续播。
    func syncUgoiraPlaybackState() {
        guard detail.isUgoira, let player = ugoiraPlayer, player.hasFrames else { return }
        player.updateMaxPixelDimension(ugoiraDetailMaxPixelDimension())
        if ugoiraPlaying && isUgoiraPlaybackAllowed {
            if !player.isPlaying {
                player.play()
            }
        } else {
            player.pause()
        }
    }

    func pauseUgoiraForLifecycle() {
        ugoiraPlayer?.pause()
    }

    func stopAndReleaseUgoira() {
        ugoiraFetchTask?.cancel()
        ugoiraFetchTask = nil
        isFetchingUgoiraFrames = false
        ugoiraPlayer?.stopAndRelease()
        ugoiraPlayer = nil
        loadedUgoiraFrames.removeAll(keepingCapacity: false)
    }

    @objc private func toggleUgoiraPlayback() {
        ugoiraPlaying.toggle()
        var cfg = ugoiraPlayBadge?.configuration
        cfg?.image = UIImage(systemName: ugoiraPlaying ? "pause.fill" : "play.fill")
        ugoiraPlayBadge?.configuration = cfg
        syncUgoiraPlaybackState()
    }
}
