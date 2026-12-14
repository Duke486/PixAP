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
    var onLocalFrameDecodeFailed: (() -> Void)?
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
    private var transientSkipIndices: Set<Int> = []
    private var transientFailureCounts: [Int: Int] = [:]
    private var transientRetryNotBefore: [Int: CFTimeInterval] = [:]
    private let maxConsecutiveTransientFailures = 3
    private let transientRetryCooldownSeconds: CFTimeInterval = 1.2
    private var didNotifyLocalDecodeFailure = false
    private var decodeOperations: [Int: BlockOperation] = [:]
    private var remoteTokens: [Int: UUID] = [:]
    private var generation: UInt64 = 0
    private var lastDecodedFrameCost: Int = 0

    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var lastTickTimestamp: CFTimeInterval = 0
    private var accumulatedElapsed: CFTimeInterval = 0
    private var displayedIndex: Int = -1

    private let forwardWindowRadius = 6
    private let backwardWindowRadius = 1
    private let windowBudgetBytes = 56 * 1024 * 1024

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

    func configure(
        frames rawFrames: [ArtworkDetailPayload.UgoiraFrame],
        maxPixelDimension: CGFloat? = nil,
        forceReload: Bool = false
    ) {
        if let maxPixelDimension {
            self.maxPixelDimension = max(320, maxPixelDimension)
        }
        let mapped = rawFrames.map { FrameItem(path: $0.path, url: $0.url, delayMs: $0.delayMs) }
        if !forceReload && mapped == self.frames && !mapped.isEmpty {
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
        transientSkipIndices.removeAll()
        transientFailureCounts.removeAll()
        transientRetryNotBefore.removeAll()
        let hasReloadableBacking = frames.contains { ($0.path?.isEmpty == false) || ($0.url?.isEmpty == false) }
        if hasReloadableBacking {
            preloadedImages.removeAll(keepingCapacity: false)
        }
        if preloadedImages.isEmpty, isPlaying, frames.indices.contains(currentIndex) {
            prefetchWindow(around: currentIndex)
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
        transientSkipIndices.removeAll()
        transientFailureCounts.removeAll()
        transientRetryNotBefore.removeAll()
        didNotifyLocalDecodeFailure = false
        lastDecodedFrameCost = 0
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
            } else if failedIndices.contains(currentIndex)
                || transientSkipIndices.remove(currentIndex) != nil
                || CACurrentMediaTime() < (transientRetryNotBefore[currentIndex] ?? 0) {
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
            } else if failedIndices.contains(nextIndex)
                || transientSkipIndices.remove(nextIndex) != nil
                || CACurrentMediaTime() < (transientRetryNotBefore[nextIndex] ?? 0) {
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

        let maxWindowSlots: Int
        if lastDecodedFrameCost > 0 {
            maxWindowSlots = max(3, min(forwardWindowRadius + backwardWindowRadius + 1, windowBudgetBytes / lastDecodedFrameCost))
        } else {
            maxWindowSlots = forwardWindowRadius + backwardWindowRadius + 1
        }
        let dynamicForward = min(forwardWindowRadius, max(1, maxWindowSlots - 2), count - 1)
        let dynamicBackward = (maxWindowSlots >= 3 && count > 2) ? min(backwardWindowRadius, count - 1) : 0

        var ordered: [Int] = []
        var desiredSet = Set<Int>()
        var forwardSet = Set<Int>()
        ordered.reserveCapacity(min(count, maxWindowSlots))

        let appendIfNeeded: (Int, Bool) -> Void = { idx, isForward in
            if desiredSet.insert(idx).inserted {
                ordered.append(idx)
                if isForward {
                    forwardSet.insert(idx)
                }
            }
        }

        appendIfNeeded(center, true)
        if dynamicForward >= 1 {
            for offset in 1...dynamicForward {
                appendIfNeeded((center + offset) % count, true)
            }
        }
        if dynamicBackward >= 1 {
            for offset in 1...dynamicBackward {
                let idx = (center - offset + count) % count
                appendIfNeeded(idx, false)
            }
        }

        // Cancel decode work outside the active sliding window
        if !decodeOperations.isEmpty {
            let staleDecodeKeys = decodeOperations.keys.filter { !desiredSet.contains($0) }
            for idx in staleDecodeKeys {
                if let op = decodeOperations.removeValue(forKey: idx) {
                    op.cancel()
                }
                inFlightIndices.remove(idx)
            }
        }
        if !remoteTokens.isEmpty {
            let staleRemoteKeys = remoteTokens.keys.filter { !desiredSet.contains($0) }
            for idx in staleRemoteKeys {
                if let token = remoteTokens.removeValue(forKey: idx) {
                    NativeArtworkImageLoader.shared.cancel(token)
                }
                inFlightIndices.remove(idx)
            }
        }

        // Proactively evict frames outside `desiredSet` once the animation exceeds the bounded window
        // so `NSCache` never evicts upcoming forward frames to make room for older trailing frames.
        if count > maxWindowSlots && !cachedIndices.isEmpty {
            let distantIndices = cachedIndices.filter { !desiredSet.contains($0) }
            for idx in distantIndices {
                frameCache.removeObject(forKey: NSNumber(value: idx))
                cachedIndices.remove(idx)
            }
        }

        let gen = generation
        let targetMaxPx = maxPixelDimension

        let nowMedia = CACurrentMediaTime()
        for idx in ordered {
            guard cachedImage(at: idx) == nil,
                  !inFlightIndices.contains(idx),
                  !failedIndices.contains(idx),
                  !transientSkipIndices.contains(idx),
                  nowMedia >= (transientRetryNotBefore[idx] ?? 0) else {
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
                    let outcome = Self.decodeLocalFrame(path: path, maxPixelDimension: targetMaxPx)
                    guard !op.isCancelled else { return }
                    let cost = outcome.image.map { Self.imageByteCost($0) } ?? 0
                    Task { @MainActor [weak self, weak op] in
                        guard let self,
                              let op,
                              !op.isCancelled,
                              self.generation == gen,
                              self.decodeOperations[idx] === op else { return }
                        self.decodeOperations.removeValue(forKey: idx)
                        self.inFlightIndices.remove(idx)
                        if let decoded = outcome.image {
                            self.storeDecodedImage(decoded, cost: cost, at: idx)
                        } else {
                            self.handleFrameDecodeFailure(at: idx, isCorruptLocalFrame: outcome.isCorruptOrMissing)
                        }
                    }
                }
                decodeOperations[idx] = op
                decodeQueue.addOperation(op)
            } else if let url = frame.url, !url.isEmpty {
                var assignedToken: UUID?
                let token = NativeArtworkImageLoader.shared.loadImage(
                    path: nil,
                    url: url,
                    blurred: false,
                    priority: idx == center,
                    maxPixelDimension: targetMaxPx
                ) { [weak self] decoded in
                    guard let self, self.generation == gen else { return }
                    if let assignedToken, self.remoteTokens[idx] != nil, self.remoteTokens[idx] != assignedToken {
                        return
                    }
                    self.remoteTokens.removeValue(forKey: idx)
                    self.inFlightIndices.remove(idx)
                    if let decoded {
                        let cost = Self.imageByteCost(decoded)
                        self.storeDecodedImage(decoded, cost: cost, at: idx)
                    } else {
                        self.handleFrameDecodeFailure(at: idx, isCorruptLocalFrame: false)
                    }
                }
                assignedToken = token
                if let token {
                    remoteTokens[idx] = token
                } else {
                    inFlightIndices.remove(idx)
                }
            } else {
                inFlightIndices.remove(idx)
                handleFrameDecodeFailure(at: idx, isCorruptLocalFrame: true)
            }
        }
    }

    private func storeDecodedImage(_ image: UIImage, cost: Int, at idx: Int) {
        if cost > 0 {
            lastDecodedFrameCost = max(lastDecodedFrameCost, cost)
        }
        transientSkipIndices.remove(idx)
        transientFailureCounts.removeValue(forKey: idx)
        transientRetryNotBefore.removeValue(forKey: idx)
        frameCache.setObject(image, forKey: NSNumber(value: idx), cost: cost)
        cachedIndices.insert(idx)
        if idx == currentIndex && displayedIndex != idx {
            displayedIndex = idx
            onFrame?(image, idx, frames.count)
        }
    }

    private func handleFrameDecodeFailure(at idx: Int, isCorruptLocalFrame: Bool = false) {
        if isCorruptLocalFrame {
            failedIndices.insert(idx)
            if !didNotifyLocalDecodeFailure {
                didNotifyLocalDecodeFailure = true
                onLocalFrameDecodeFailed?()
            }
            if failedIndices.count >= frames.count {
                pause()
                onAllFramesFailed?()
            }
        } else {
            // Transient memory-pressure or remote decode failure: skip once for the current
            // cycle, but escalate to `failedIndices` after repeated consecutive failures so
            // persistently unplayable streams cannot spin forever at 60fps.
            let failures = (transientFailureCounts[idx] ?? 0) + 1
            transientFailureCounts[idx] = failures
            if failures >= maxConsecutiveTransientFailures {
                transientSkipIndices.remove(idx)
                transientRetryNotBefore.removeValue(forKey: idx)
                failedIndices.insert(idx)
                if failedIndices.count >= frames.count {
                    pause()
                    onAllFramesFailed?()
                }
            } else {
                transientSkipIndices.insert(idx)
                transientRetryNotBefore[idx] = CACurrentMediaTime() + transientRetryCooldownSeconds
            }
        }
    }

    private nonisolated static func decodeLocalFrame(
        path: String,
        maxPixelDimension: CGFloat
    ) -> (image: UIImage?, isCorruptOrMissing: Bool) {
        if FileManager.default.fileExists(atPath: path) {
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            if fileSize <= 0 {
                return (nil, true)
            }
            let fileURL = URL(fileURLWithPath: path)
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else {
                return (nil, true)
            }
            let maxPx = max(64, Int(ceil(maxPixelDimension)))
            var needsDownsample = true
            if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
               let pxW = props[kCGImagePropertyPixelWidth] as? Int,
               let pxH = props[kCGImagePropertyPixelHeight] as? Int,
               max(pxW, pxH) <= maxPx {
                needsDownsample = false
            }
            if needsDownsample {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPx,
                ]
                if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    let img = UIImage(cgImage: cgImage)
                    return (img.preparingForDisplay() ?? img, false)
                }
                let status = CGImageSourceGetStatusAtIndex(source, 0)
                return (nil, status != .statusComplete)
            }
            if let cgImage = CGImageSourceCreateImageAtIndex(
                source,
                0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
            ) {
                let img = UIImage(cgImage: cgImage)
                return (img.preparingForDisplay() ?? img, false)
            }
            // Distinguish real file corruption (incomplete/invalid status) from transient memory-pressure decode failures.
            let status = CGImageSourceGetStatusAtIndex(source, 0)
            return (nil, status != .statusComplete)
        }
        if let bundled = UIImage(named: path) {
            return (bundled.preparingForDisplay() ?? bundled, false)
        }
        return (nil, true)
    }

    private nonisolated static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let pixels = max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale))
        return pixels * 4
    }
}
