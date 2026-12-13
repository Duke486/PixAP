import CoreImage
import ImageIO
import PixAPCore
import UIKit

/// Native image cache and decoding pipeline used by waterfall feeds, detail screens,
/// and zoom viewers.
///
/// Local bundle/disk paths are decoded via ImageIO downsampling when available;
/// remote URLs flow through `PixAPRuntime.shared.imagePipeline` with bounded
/// concurrency (`OperationQueue`), per-request in-flight coalescing, and full
/// cancellation across download, decode, blur, and effect stages.
final class NativeArtworkImageLoader: @unchecked Sendable {
    static let shared = NativeArtworkImageLoader()

    private final class PaletteBox: NSObject {
        let palette: ArtworkDynamicPalette
        init(_ palette: ArtworkDynamicPalette) { self.palette = palette }
    }

    private struct RequestCoalescingKey: Hashable, Sendable {
        let storageKey: String
        let blurred: Bool
        let maxPixelBucket: Int?
    }

    private final class SubscriberCancellationFlag: @unchecked Sendable {
        var isCancelled = false
    }

    private final class WeakImageViewBox: @unchecked Sendable {
        weak var view: UIImageView?
        let viewID: ObjectIdentifier

        init(_ view: UIImageView) {
            self.view = view
            self.viewID = ObjectIdentifier(view)
        }
    }

    private struct RemoteRequestSpec: Sendable {
        let urlString: String
        let remoteURL: URL
        let baseKey: String
        let storageKey: String
        let maxPixelBucket: Int?
        let blurred: Bool
    }

    private struct FailedRemoteLoadSlot: @unchecked Sendable {
        let token: UUID
        let flag: SubscriberCancellationFlag
        let spec: RemoteRequestSpec
        let priority: Bool
        let maxPixelDimension: CGFloat?
        let associatedViewBox: WeakImageViewBox?
        let onProgress: ((Double?) -> Void)?
        let completion: (UIImage?) -> Void
        let failedAt: TimeInterval
    }

    private struct NetworkImageSignature: Equatable {
        let networkMode: NetworkMode
        let effectivePictureSource: String
    }

    private struct ImageSubscriber: @unchecked Sendable {
        let token: UUID
        let flag: SubscriberCancellationFlag
        let priority: Bool
        let maxPixelDimension: CGFloat?
        let associatedViewBox: WeakImageViewBox?
        let onProgress: ((Double?) -> Void)?
        let completion: (UIImage?) -> Void
    }

    private final class InFlightImageRequest: @unchecked Sendable {
        let key: RequestCoalescingKey
        var remoteSpec: RemoteRequestSpec?
        var subscribers: [UUID: ImageSubscriber] = [:]
        var swiftTask: Task<Void, Never>?
        var urlSessionTask: URLSessionDataTask?
        var progressObservation: NSKeyValueObservation?
        var decodeOperation: BlockOperation?
        var blurOperation: BlockOperation?
        var isCancelled = false
        var isFinished = false

        init(key: RequestCoalescingKey) {
            self.key = key
        }

        func detachAllWorkForCancel() -> (
            Task<Void, Never>?,
            URLSessionDataTask?,
            NSKeyValueObservation?,
            BlockOperation?,
            BlockOperation?
        ) {
            isCancelled = true
            isFinished = true
            let sTask = swiftTask
            swiftTask = nil
            let uTask = urlSessionTask
            urlSessionTask = nil
            let obs = progressObservation
            progressObservation = nil
            let dOp = decodeOperation
            decodeOperation = nil
            let bOp = blurOperation
            blurOperation = nil
            return (sTask, uTask, obs, dOp, bOp)
        }
    }

    private struct EffectOperationEntry {
        let operation: BlockOperation
        let flag: SubscriberCancellationFlag
    }

    private let cache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let footerGlowCache = NSCache<NSString, UIImage>()
    private let edgeReflectionCache = NSCache<NSString, UIImage>()
    private let ambientBackdropCache = NSCache<NSString, UIImage>()
    private let paletteCache = NSCache<NSString, PaletteBox>()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let softwareCIContext = CIContext(options: [.useSoftwareRenderer: true])

    /// Bounded queues replacing concurrent `DispatchQueue` + `DispatchSemaphore` to
    /// prevent thread explosion and QoS priority inversion under rapid scrolling.
    private let decodeOperationQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.duke486.pixap.image.decode"
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .userInitiated
        return q
    }()

    private let blurOperationQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.duke486.pixap.image.blur"
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .utility
        return q
    }()

    /// Fast visual effects (`extractArtworkPalette`, `loadAmbientBackdropGlow`).
    private let effectQueue = DispatchQueue(label: "com.duke486.pixap.image.effects", qos: .userInitiated)

    /// Dedicated low-priority queue for `makeBottomEdgeReflection` so edge reflections
    /// never block palette extraction or ambient backdrop generation.
    private let reflectionOperationQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.duke486.pixap.image.reflection"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return q
    }()

    private static let maxTrackedFailedLoads = 200
    private static let maxAutoRetriesPerNetworkChange = 60

    private let stateLock = NSLock()
    private var inFlightRequests: [RequestCoalescingKey: InFlightImageRequest] = [:]
    private var tokenToRequestKey: [UUID: RequestCoalescingKey] = [:]
    private var activeCancellationFlags: [UUID: SubscriberCancellationFlag] = [:]
    private var effectOperations: [UUID: EffectOperationEntry] = [:]
    private var failedRemoteLoads: [UUID: FailedRemoteLoadSlot] = [:]
    private var failedLoadOrder: [UUID] = []
    private var viewToFailedToken: [ObjectIdentifier: UUID] = [:]
    private var failedURLs: Set<String> = []

    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var lastNetworkSignature: NetworkImageSignature
    private var networkRetryTask: Task<Void, Never>?
    private let foregroundCacheCostLimit: Int
    private let foregroundCacheCountLimit = 300
    private let backgroundCacheCostLimit = 32 * 1024 * 1024
    private let backgroundCacheCountLimit = 40

    /// Deterministic quantization buckets for ImageIO thumbnail downsampling so
    /// feed/detail cards and unzoomed viewer display share high cache hit rates
    /// while never polluting the full-resolution zoomed cache (`nil` bucket).
    private static let downsampleBuckets: [Int] = [256, 512, 768, 1024, 1440, 1920, 2560, 3072, 4096]

    static func quantizedPixelBucket(for maxPixelDimension: CGFloat?) -> Int? {
        guard let raw = maxPixelDimension, raw.isFinite, raw > 0 else { return nil }
        let requested = Int(ceil(raw))
        for bucket in downsampleBuckets where requested <= bucket {
            return bucket
        }
        return nil
    }

    private init() {
        let isLargeRAM = ProcessInfo.processInfo.physicalMemory >= 6 * 1024 * 1024 * 1024
        foregroundCacheCostLimit = (isLargeRAM ? 256 : 144) * 1024 * 1024
        let settings = PixAPRuntime.shared.settings
        lastNetworkSignature = NetworkImageSignature(
            networkMode: settings.networkMode,
            effectivePictureSource: settings.effectivePictureSource
        )
        cache.countLimit = foregroundCacheCountLimit
        cache.totalCostLimit = foregroundCacheCostLimit
        blurCache.countLimit = 150
        blurCache.totalCostLimit = 48 * 1024 * 1024
        footerGlowCache.countLimit = 260
        footerGlowCache.totalCostLimit = 24 * 1024 * 1024
        edgeReflectionCache.countLimit = 80
        edgeReflectionCache.totalCostLimit = 24 * 1024 * 1024
        ambientBackdropCache.countLimit = 48
        ambientBackdropCache.totalCostLimit = 32 * 1024 * 1024
        paletteCache.countLimit = 160

        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleMemoryWarning()
        }
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleDidEnterBackground()
        }
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.handleWillEnterForeground()
        }
        // 用户决策：切换网络模式或图片站点后自动重拉此前因非取消网络错误加载失败的在屏图片。
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            self?.handleSettingsDidChange(notification)
        }
    }

    deinit {
        networkRetryTask?.cancel()
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    private func handleMemoryWarning() {
        blurCache.removeAllObjects()
        footerGlowCache.removeAllObjects()
        edgeReflectionCache.removeAllObjects()
        ambientBackdropCache.removeAllObjects()
        cache.removeAllObjects()
        clearFailedRemoteLoads()
    }

    private func handleDidEnterBackground() {
        // Trim secondary effect caches immediately and cap the primary image cache
        // on background entry to minimize iOS Jetsam pressure while keeping visible
        // cards warm on resume.
        blurCache.removeAllObjects()
        footerGlowCache.removeAllObjects()
        edgeReflectionCache.removeAllObjects()
        ambientBackdropCache.removeAllObjects()
        cache.countLimit = backgroundCacheCountLimit
        cache.totalCostLimit = backgroundCacheCostLimit
    }

    private func handleWillEnterForeground() {
        cache.countLimit = foregroundCacheCountLimit
        cache.totalCostLimit = foregroundCacheCostLimit
    }

    private static func imageByteCost(_ image: UIImage) -> Int {
        if let cg = image.cgImage {
            return max(1, cg.bytesPerRow * cg.height)
        }
        let pixels = max(1, Int(image.size.width * image.scale) * Int(image.size.height * image.scale))
        return pixels * 4
    }

    func clearMemoryCache() {
        cache.removeAllObjects()
        blurCache.removeAllObjects()
        footerGlowCache.removeAllObjects()
        edgeReflectionCache.removeAllObjects()
        ambientBackdropCache.removeAllObjects()
        paletteCache.removeAllObjects()
        clearFailedRemoteLoads()
    }

    /// Returns an already loaded image synchronously without starting a request.
    /// When `maxPixelDimension` is specified, a full-resolution cached image can satisfy
    /// the lookup directly; when `maxPixelDimension` is `nil`, downsampled thumbnails
    /// are never returned so full-res viewers always receive full resolution.
    func cachedImage(
        path: String?,
        url: String?,
        blurred: Bool = false,
        maxPixelDimension: CGFloat? = nil
    ) -> UIImage? {
        let baseKey = cacheKey(path: path, url: url)
        if blurred {
            return blurCache.object(forKey: baseKey as NSString)
        }
        if let full = cache.object(forKey: baseKey as NSString) {
            return full
        }
        if let bucket = Self.quantizedPixelBucket(for: maxPixelDimension) {
            let dsKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
            return cache.object(forKey: dsKey as NSString)
        }
        return nil
    }

    /// Strictly reads ONLY the quantized downsampled RAM bucket without substituting a full-resolution
    /// entry, so memory-warning downgrades genuinely drop from full-res to the screen-native bucket.
    func cachedExactDownsampledImage(
        path: String?,
        url: String?,
        maxPixelDimension: CGFloat
    ) -> UIImage? {
        guard let bucket = Self.quantizedPixelBucket(for: maxPixelDimension) else { return nil }
        let baseKey = cacheKey(path: path, url: url)
        let dsKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
        return cache.object(forKey: dsKey as NSString)
    }

    /// Reads only the image header (zero pixel decoding) from a local or disk-cached asset
    /// to obtain the exact source long-edge pixel dimension for accurate full-resolution checks.
    func localSourceLongPixelDimension(path: String?, url: String?) -> Int? {
        let resolvedPath: String? = {
            if let path, !path.isEmpty {
                if FileManager.default.fileExists(atPath: path) {
                    return path
                }
                if let demoPath = DemoAssetBundle.filePath(for: path) {
                    return demoPath
                }
            }
            if let url, !url.isEmpty {
                if let demoPath = DemoAssetBundle.filePath(for: url) {
                    return demoPath
                }
                if let diskURL = PixAPRuntime.shared.imagePipeline.cachedFileURLIfPresent(for: url) {
                    return diskURL.path
                }
            }
            return nil
        }()
        guard let resolvedPath else { return nil }
        let fileURL = URL(fileURLWithPath: resolvedPath)
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0 else {
            return nil
        }
        return max(w, h)
    }

    /// Resolves a strictly downsampled bitmap from RAM or local disk cache ONLY (zero network)
    /// without substituting an already-resident full-resolution image.
    @discardableResult
    func loadLocalDownsampledImage(
        path: String?,
        url: String?,
        maxPixelDimension: CGFloat,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        guard let bucket = Self.quantizedPixelBucket(for: maxPixelDimension) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }
        if let exact = cachedExactDownsampledImage(path: path, url: url, maxPixelDimension: maxPixelDimension) {
            DispatchQueue.main.async { completion(exact) }
            return nil
        }
        let resolvedLocalPath: String? = {
            if let path, !path.isEmpty {
                if FileManager.default.fileExists(atPath: path) {
                    return path
                }
                if let demoPath = DemoAssetBundle.filePath(for: path) {
                    return demoPath
                }
            }
            if let url, !url.isEmpty {
                if let demoPath = DemoAssetBundle.filePath(for: url) {
                    return demoPath
                }
                if let diskURL = PixAPRuntime.shared.imagePipeline.cachedFileURLIfPresent(for: url) {
                    return diskURL.path
                }
                if let fallback = DemoGalleryCatalog.fallbackBundledURL(for: url) {
                    return fallback.path
                }
            }
            return nil
        }()
        guard let localPath = resolvedLocalPath else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }
        let baseKey = cacheKey(path: path, url: url)
        let storageKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
        let coalescingKey = RequestCoalescingKey(
            storageKey: storageKey,
            blurred: false,
            maxPixelBucket: bucket
        )
        let (token, request, shouldStart) = enrollSubscriber(
            for: coalescingKey,
            priority: false,
            maxPixelDimension: maxPixelDimension,
            associatedViewBox: nil,
            onProgress: nil,
            completion: completion
        )
        if shouldStart {
            enqueueLocalDecode(
                for: request,
                localPath: localPath,
                baseKey: baseKey,
                storageKey: storageKey,
                maxPixelBucket: bucket,
                blurred: false,
                priority: false
            )
        }
        return token
    }

    /// Returns the highest-resolution representation already resident in RAM
    /// (full-resolution first, then descending downsample buckets). Strictly intended
    /// for frame-0 placeholder/transition seeds, never as a final full-res target.
    func cachedBestAvailableImage(path: String?, url: String?) -> UIImage? {
        let baseKey = cacheKey(path: path, url: url)
        if let full = cache.object(forKey: baseKey as NSString) {
            return full
        }
        for bucket in Self.downsampleBuckets.reversed() {
            let dsKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
            if let img = cache.object(forKey: dsKey as NSString) {
                return img
            }
        }
        return nil
    }

    /// Returns an in-memory cached image or decodes a local file/asset synchronously once
    /// (used by zoom-transition anchors so frame 0 renders the exact artwork immediately).
    ///
    /// Safety invariant: when `blurred == true`, NEVER returns an unblurred original image
    /// or writes an unblurred image into `blurCache` if blur rendering fails.
    func cachedOrLocalImage(
        path: String?,
        url: String?,
        blurred: Bool = false,
        maxPixelDimension: CGFloat? = nil
    ) -> UIImage? {
        let baseKey = cacheKey(path: path, url: url)
        let bucket = Self.quantizedPixelBucket(for: maxPixelDimension)
        let storageKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
        if blurred {
            if let existingBlur = blurCache.object(forKey: baseKey as NSString) {
                return existingBlur
            }
            let cachedBase = cache.object(forKey: baseKey as NSString)
                ?? (bucket != nil ? cache.object(forKey: storageKey as NSString) : nil)
            let localDecoded = cachedBase == nil && path != nil && !path!.isEmpty
                ? localImage(at: path!, maxPixelBucket: bucket)
                : nil
            guard let base = cachedBase ?? localDecoded else {
                return nil
            }
            // P0 safety invariant: blur directly from `base` BEFORE calling
            // `preparingForDisplay()` so bitmap `CGImage` is preserved intact.
            guard let rendered = makeGaussianBlur(from: base) else {
                if localDecoded != nil {
                    let prepared = base.preparingForDisplay() ?? base
                    cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
                }
                return nil
            }
            if localDecoded != nil {
                let prepared = base.preparingForDisplay() ?? base
                cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
            }
            blurCache.setObject(rendered, forKey: baseKey as NSString, cost: Self.imageByteCost(rendered))
            return rendered
        }
        if let existing = cachedImage(path: path, url: url, blurred: false, maxPixelDimension: maxPixelDimension) {
            return existing
        }
        guard let path, !path.isEmpty, let decoded = localImage(at: path, maxPixelBucket: bucket) else {
            return nil
        }
        cache.setObject(decoded, forKey: storageKey as NSString, cost: Self.imageByteCost(decoded))
        return decoded
    }

    func cachedFooterGlow(path: String?, url: String?) -> UIImage? {
        footerGlowCache.object(forKey: cacheKey(path: path, url: url) as NSString)
    }

    @discardableResult
    func loadImage(
        for item: ArtworkCardItem,
        blurred: Bool = false,
        priority: Bool = false,
        maxPixelDimension: CGFloat? = nil,
        associatedView: UIImageView? = nil,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: blurred,
            priority: priority,
            maxPixelDimension: maxPixelDimension,
            associatedView: associatedView,
            completion: completion
        )
    }

    /// Loads `path` when possible, otherwise fetches `url`. The completion and
    /// optional progress callback are always delivered on the main queue. The
    /// returned token identifies the subscriber's handle on the coalesced in-flight
    /// task (including asynchronous blur work) and is safe to pass to `cancel(_:)`.
    @discardableResult
    func loadImage(
        path: String?,
        url: String?,
        blurred: Bool = false,
        priority: Bool = false,
        maxPixelDimension: CGFloat? = nil,
        associatedView: UIImageView? = nil,
        onProgress: ((Double?) -> Void)? = nil,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        let viewBox = associatedView.map(WeakImageViewBox.init)
        if let viewBox {
            clearFailedSlot(forViewID: viewBox.viewID)
        }

        let baseKey = cacheKey(path: path, url: url)
        let bucket = Self.quantizedPixelBucket(for: maxPixelDimension)
        let storageKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
        let coalescingKey = RequestCoalescingKey(
            storageKey: storageKey,
            blurred: blurred,
            maxPixelBucket: bucket
        )

        if blurred, let cachedBlur = blurCache.object(forKey: baseKey as NSString) {
            DispatchQueue.main.async {
                onProgress?(1.0)
                completion(cachedBlur)
            }
            return nil
        }

        if let cached = cachedImage(path: path, url: url, blurred: false, maxPixelDimension: maxPixelDimension) {
            if blurred {
                let (token, request, shouldStart) = enrollSubscriber(
                    for: coalescingKey,
                    priority: priority,
                    maxPixelDimension: maxPixelDimension,
                    associatedViewBox: viewBox,
                    onProgress: onProgress,
                    completion: completion
                )
                if shouldStart {
                    enqueueBlur(for: request, source: cached, baseKey: baseKey, priority: priority)
                }
                return token
            } else {
                DispatchQueue.main.async {
                    onProgress?(1.0)
                    completion(cached)
                }
                return nil
            }
        }

        if let localPath = path, !localPath.isEmpty {
            let (token, request, shouldStart) = enrollSubscriber(
                for: coalescingKey,
                priority: priority,
                maxPixelDimension: maxPixelDimension,
                associatedViewBox: viewBox,
                onProgress: onProgress,
                completion: completion
            )
            if shouldStart {
                enqueueLocalDecode(
                    for: request,
                    localPath: localPath,
                    baseKey: baseKey,
                    storageKey: storageKey,
                    maxPixelBucket: bucket,
                    blurred: blurred,
                    priority: priority
                )
            }
            return token
        }

        guard let urlString = url, !urlString.isEmpty, let remoteURL = URL(string: urlString) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }

        let (token, request, shouldStart) = enrollSubscriber(
            for: coalescingKey,
            priority: priority,
            maxPixelDimension: maxPixelDimension,
            associatedViewBox: viewBox,
            onProgress: onProgress,
            completion: completion
        )
        if shouldStart {
            startRemoteFetch(
                for: request,
                urlString: urlString,
                remoteURL: remoteURL,
                baseKey: baseKey,
                storageKey: storageKey,
                maxPixelBucket: bucket,
                blurred: blurred,
                priority: priority
            )
        }
        return token
    }

    /// Generates a subtle ambient light/color glow strip from the bottom edge of
    /// `source` for `ArtworkGridCell`'s footer area, matching the original
    /// luminous reflection aesthetic without using `CAGradientLayer`.
    /// Returns a cancellable token (`@discardableResult`) that can be passed to `cancel(_:)`.
    @discardableResult
    func loadAmbientFooterGlow(
        from source: UIImage,
        path: String?,
        url: String?,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        let keyString = cacheKey(path: path, url: url)
        if let cached = footerGlowCache.object(forKey: keyString as NSString) {
            completion(cached)
            return nil
        }

        let token = UUID()
        let flag = SubscriberCancellationFlag()
        let op = BlockOperation()
        op.queuePriority = .low
        op.qualityOfService = .utility
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op, !op.isCancelled else {
                self?.removeEffectEntry(for: token)
                return
            }
            if self.isFlagCancelled(flag) {
                self.removeEffectEntry(for: token)
                return
            }
            if let cached = self.footerGlowCache.object(forKey: keyString as NSString) {
                self.finishEffectOperation(token: token, flag: flag) {
                    completion(cached)
                }
                return
            }
            let rendered = self.makeAmbientFooterGlow(from: source)
            if let rendered {
                self.footerGlowCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            guard !op.isCancelled else {
                self.removeEffectEntry(for: token)
                return
            }
            self.finishEffectOperation(token: token, flag: flag) {
                completion(rendered)
            }
        }

        stateLock.withLock {
            effectOperations[token] = EffectOperationEntry(operation: op, flag: flag)
            activeCancellationFlags[token] = flag
        }
        blurOperationQueue.addOperation(op)
        return token
    }

    func cachedArtworkPalette(cacheIdentifier: String) -> ArtworkDynamicPalette? {
        paletteCache.object(forKey: ("pal:" + cacheIdentifier) as NSString)?.palette
    }

    func extractArtworkPalette(
        from source: UIImage,
        cacheIdentifier: String,
        completion: @escaping (ArtworkDynamicPalette) -> Void
    ) {
        let keyString = "pal:" + cacheIdentifier
        if let cached = paletteCache.object(forKey: keyString as NSString) {
            completion(cached.palette)
            return
        }
        effectQueue.async { [weak self] in
            guard let self else { return }
            if let cached = self.paletteCache.object(forKey: keyString as NSString) {
                DispatchQueue.main.async { completion(cached.palette) }
                return
            }
            let extracted = ArtworkDynamicPalette.extract(from: source)
            self.paletteCache.setObject(PaletteBox(extracted), forKey: keyString as NSString)
            DispatchQueue.main.async { completion(extracted) }
        }
    }

    /// Generates a seamless progressive blurred bottom-edge extension of `source`
    /// for iPhone `ArtworkDetailViewController` (`height ~ 48pt`), keeping the top
    /// overlap row 100% opaque so zero sub-pixel seam ever appears during scroll
    /// or low-res preview transitions.
    func loadBottomEdgeReflection(
        from source: UIImage,
        cacheIdentifier: String,
        completion: @escaping (UIImage?) -> Void
    ) {
        let keyString = "edge:" + cacheIdentifier
        if let cached = edgeReflectionCache.object(forKey: keyString as NSString) {
            completion(cached)
            return
        }
        let op = BlockOperation { [weak self] in
            guard let self else { return }
            if let cached = self.edgeReflectionCache.object(forKey: keyString as NSString) {
                DispatchQueue.main.async { completion(cached) }
                return
            }
            let rendered = self.makeBottomEdgeReflection(from: source)
            if let rendered {
                self.edgeReflectionCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            DispatchQueue.main.async { completion(rendered) }
        }
        op.qualityOfService = .utility
        reflectionOperationQueue.addOperation(op)
    }

    /// Generates a heavily diffused, slightly saturated YouTube-Ambient-Mode-style
    /// backdrop glow texture from `source` for iPad vertically-centered artworks.
    func cachedAmbientBackdropGlow(cacheIdentifier: String) -> UIImage? {
        ambientBackdropCache.object(forKey: ("amb:" + cacheIdentifier) as NSString)
    }

    func loadAmbientBackdropGlow(
        from source: UIImage,
        cacheIdentifier: String,
        completion: @escaping (UIImage?) -> Void
    ) {
        let keyString = "amb:" + cacheIdentifier
        if let cached = ambientBackdropCache.object(forKey: keyString as NSString) {
            completion(cached)
            return
        }
        effectQueue.async { [weak self] in
            guard let self else { return }
            if let cached = self.ambientBackdropCache.object(forKey: keyString as NSString) {
                DispatchQueue.main.async { completion(cached) }
                return
            }
            let rendered = self.makeAmbientBackdropGlow(from: source)
            if let rendered {
                self.ambientBackdropCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            DispatchQueue.main.async { completion(rendered) }
        }
    }

    /// Cancels an in-flight image load, blur, or footer-glow token.
    /// For coalesced requests, only the caller's subscription is removed; the
    /// underlying network/decode/blur task is cancelled once all subscribers cancel.
    func cancel(_ token: UUID?) {
        guard let token else { return }

        var cancelledSwiftTask: Task<Void, Never>?
        var cancelledURLTask: URLSessionDataTask?
        var invalidatedObservation: NSKeyValueObservation?
        var cancelledDecodeOp: BlockOperation?
        var cancelledBlurOp: BlockOperation?
        var cancelledEffectOp: BlockOperation?

        stateLock.withLock {
            if let flag = activeCancellationFlags.removeValue(forKey: token) {
                flag.isCancelled = true
            }

            if let failedSlot = failedRemoteLoads.removeValue(forKey: token) {
                failedSlot.flag.isCancelled = true
                if let viewID = failedSlot.associatedViewBox?.viewID,
                   viewToFailedToken[viewID] == token {
                    viewToFailedToken.removeValue(forKey: viewID)
                }
            }

            if let effectEntry = effectOperations.removeValue(forKey: token) {
                effectEntry.flag.isCancelled = true
                cancelledEffectOp = effectEntry.operation
            }

            if let key = tokenToRequestKey.removeValue(forKey: token),
               let request = inFlightRequests[key] {
                if let sub = request.subscribers.removeValue(forKey: token) {
                    sub.flag.isCancelled = true
                }
                if request.subscribers.isEmpty && !request.isFinished {
                    inFlightRequests.removeValue(forKey: key)
                    let detached = request.detachAllWorkForCancel()
                    cancelledSwiftTask = detached.0
                    cancelledURLTask = detached.1
                    invalidatedObservation = detached.2
                    cancelledDecodeOp = detached.3
                    cancelledBlurOp = detached.4
                }
            }
        }

        invalidatedObservation?.invalidate()
        cancelledURLTask?.cancel()
        cancelledSwiftTask?.cancel()
        cancelledDecodeOp?.cancel()
        cancelledBlurOp?.cancel()
        cancelledEffectOp?.cancel()
    }

    // MARK: - Network-Change Auto-Retry for Failed Remote Images

    private static func isCancellationError(_ error: Error?) -> Bool {
        guard let error else { return false }
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private func clearFailedSlot(forViewID viewID: ObjectIdentifier) {
        stateLock.withLock {
            if let oldToken = viewToFailedToken.removeValue(forKey: viewID) {
                if let oldSlot = failedRemoteLoads.removeValue(forKey: oldToken) {
                    oldSlot.flag.isCancelled = true
                }
                if tokenToRequestKey[oldToken] == nil {
                    activeCancellationFlags.removeValue(forKey: oldToken)
                }
            }
        }
    }

    private func clearFailedRemoteLoads() {
        stateLock.withLock {
            for (token, slot) in failedRemoteLoads {
                slot.flag.isCancelled = true
                if tokenToRequestKey[token] == nil {
                    activeCancellationFlags.removeValue(forKey: token)
                }
            }
            failedRemoteLoads.removeAll()
            failedLoadOrder.removeAll()
            viewToFailedToken.removeAll()
            failedURLs.removeAll()
        }
    }

    private func handleSettingsDidChange(_ notification: Notification) {
        let category = AppSettingsStore.changeCategory(from: notification)
        guard category.contains(.network) else { return }
        let settings = PixAPRuntime.shared.settings
        let nextSignature = NetworkImageSignature(
            networkMode: settings.networkMode,
            effectivePictureSource: settings.effectivePictureSource
        )
        guard nextSignature != lastNetworkSignature else { return }
        lastNetworkSignature = nextSignature

        networkRetryTask?.cancel()
        networkRetryTask = Task { @MainActor [weak self] in
            // Brief debounce so `refreshNetworkHosts()` / `setNetworkMode` finishes invalidating
            // old HTTP sessions before failed remote images are re-fetched on the new route.
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled, let self else { return }
            await PixAPRuntime.shared.network.invalidateConnections()
            guard !Task.isCancelled else { return }
            self.retryFailedRemoteLoadsAfterNetworkChange()
        }
    }

    @MainActor
    private static func isViewEligibleForAutoRetry(_ view: UIImageView) -> Bool {
        guard view.superview != nil else { return false }
        if view.image != nil && view.alpha >= 0.95 {
            return false
        }
        var ancestor: UIView? = view
        while let current = ancestor {
            if (current is UICollectionViewCell || current is UITableViewCell),
               (current.isHidden || current.alpha < 0.01) {
                return false
            }
            ancestor = current.superview
        }
        return true
    }

    @MainActor
    private func retryFailedRemoteLoadsAfterNetworkChange() {
        let drained: [FailedRemoteLoadSlot] = stateLock.withLock {
            let slots = failedLoadOrder.compactMap { failedRemoteLoads[$0] }
            failedRemoteLoads.removeAll()
            failedLoadOrder.removeAll()
            viewToFailedToken.removeAll()
            failedURLs.removeAll()
            return slots
        }
        guard !drained.isEmpty else { return }

        let now = ProcessInfo.processInfo.systemUptime
        var eligible: [(slot: FailedRemoteLoadSlot, onScreen: Bool)] = []
        var skippedTokens: [UUID] = []

        for slot in drained {
            if isFlagCancelled(slot.flag) || (now - slot.failedAt) > 900 {
                skippedTokens.append(slot.token)
                continue
            }
            if let viewBox = slot.associatedViewBox {
                guard let imageView = viewBox.view, Self.isViewEligibleForAutoRetry(imageView) else {
                    skippedTokens.append(slot.token)
                    continue
                }
                eligible.append((slot, imageView.window != nil))
            } else {
                eligible.append((slot, false))
            }
        }

        // Prioritize currently visible views first, then high-priority requests, then most recent failures.
        eligible.sort { lhs, rhs in
            if lhs.onScreen != rhs.onScreen { return lhs.onScreen && !rhs.onScreen }
            if lhs.slot.priority != rhs.slot.priority { return lhs.slot.priority && !rhs.slot.priority }
            return lhs.slot.failedAt > rhs.slot.failedAt
        }

        if eligible.count > Self.maxAutoRetriesPerNetworkChange {
            for overflow in eligible.dropFirst(Self.maxAutoRetriesPerNetworkChange) {
                skippedTokens.append(overflow.slot.token)
            }
            eligible = Array(eligible.prefix(Self.maxAutoRetriesPerNetworkChange))
        }

        if !skippedTokens.isEmpty {
            stateLock.withLock {
                for token in skippedTokens where tokenToRequestKey[token] == nil {
                    activeCancellationFlags.removeValue(forKey: token)
                }
            }
        }

        for entry in eligible {
            retryFailedSlot(entry.slot)
        }
    }

    @MainActor
    private func retryFailedSlot(_ slot: FailedRemoteLoadSlot) {
        let spec = slot.spec
        if spec.blurred, let cachedBlur = blurCache.object(forKey: spec.baseKey as NSString) {
            let stillActive = stateLock.withLock { () -> Bool in
                activeCancellationFlags.removeValue(forKey: slot.token)
                return !slot.flag.isCancelled
            }
            if stillActive {
                slot.onProgress?(1.0)
                slot.completion(cachedBlur)
            }
            return
        }

        if let cached = cachedImage(
            path: nil,
            url: spec.urlString,
            blurred: false,
            maxPixelDimension: slot.maxPixelDimension
        ) {
            if spec.blurred {
                let coalescingKey = RequestCoalescingKey(
                    storageKey: spec.storageKey,
                    blurred: true,
                    maxPixelBucket: spec.maxPixelBucket
                )
                guard let (_, request, shouldStart) = enrollExistingSubscriber(
                    token: slot.token,
                    flag: slot.flag,
                    for: coalescingKey,
                    priority: slot.priority,
                    maxPixelDimension: slot.maxPixelDimension,
                    associatedViewBox: slot.associatedViewBox,
                    onProgress: slot.onProgress,
                    completion: slot.completion
                ) else { return }
                if shouldStart {
                    enqueueBlur(for: request, source: cached, baseKey: spec.baseKey, priority: slot.priority)
                }
            } else {
                let stillActive = stateLock.withLock { () -> Bool in
                    activeCancellationFlags.removeValue(forKey: slot.token)
                    return !slot.flag.isCancelled
                }
                if stillActive {
                    slot.onProgress?(1.0)
                    slot.completion(cached)
                }
            }
            return
        }

        let coalescingKey = RequestCoalescingKey(
            storageKey: spec.storageKey,
            blurred: spec.blurred,
            maxPixelBucket: spec.maxPixelBucket
        )
        guard let (_, request, shouldStart) = enrollExistingSubscriber(
            token: slot.token,
            flag: slot.flag,
            for: coalescingKey,
            priority: slot.priority,
            maxPixelDimension: slot.maxPixelDimension,
            associatedViewBox: slot.associatedViewBox,
            onProgress: slot.onProgress,
            completion: slot.completion
        ) else { return }

        if shouldStart {
            startRemoteFetch(
                for: request,
                urlString: spec.urlString,
                remoteURL: spec.remoteURL,
                baseKey: spec.baseKey,
                storageKey: spec.storageKey,
                maxPixelBucket: spec.maxPixelBucket,
                blurred: spec.blurred,
                priority: slot.priority
            )
        }
    }

    // MARK: - Coalescing & Task Orchestration

    private func enrollSubscriber(
        for key: RequestCoalescingKey,
        priority: Bool,
        maxPixelDimension: CGFloat?,
        associatedViewBox: WeakImageViewBox?,
        onProgress: ((Double?) -> Void)?,
        completion: @escaping (UIImage?) -> Void
    ) -> (token: UUID, request: InFlightImageRequest, shouldStart: Bool) {
        let token = UUID()
        let flag = SubscriberCancellationFlag()
        let subscriber = ImageSubscriber(
            token: token,
            flag: flag,
            priority: priority,
            maxPixelDimension: maxPixelDimension,
            associatedViewBox: associatedViewBox,
            onProgress: onProgress,
            completion: completion
        )

        return stateLock.withLock {
            activeCancellationFlags[token] = flag
            tokenToRequestKey[token] = key
            if let existing = inFlightRequests[key], !existing.isCancelled, !existing.isFinished {
                existing.subscribers[token] = subscriber
                if priority {
                    existing.decodeOperation?.queuePriority = .high
                    existing.blurOperation?.queuePriority = .high
                    existing.urlSessionTask?.priority = URLSessionTask.highPriority
                }
                return (token, existing, false)
            }
            let created = InFlightImageRequest(key: key)
            created.subscribers[token] = subscriber
            inFlightRequests[key] = created
            return (token, created, true)
        }
    }

    private func enrollExistingSubscriber(
        token: UUID,
        flag: SubscriberCancellationFlag,
        for key: RequestCoalescingKey,
        priority: Bool,
        maxPixelDimension: CGFloat?,
        associatedViewBox: WeakImageViewBox?,
        onProgress: ((Double?) -> Void)?,
        completion: @escaping (UIImage?) -> Void
    ) -> (token: UUID, request: InFlightImageRequest, shouldStart: Bool)? {
        let subscriber = ImageSubscriber(
            token: token,
            flag: flag,
            priority: priority,
            maxPixelDimension: maxPixelDimension,
            associatedViewBox: associatedViewBox,
            onProgress: onProgress,
            completion: completion
        )

        return stateLock.withLock {
            guard !flag.isCancelled else {
                activeCancellationFlags.removeValue(forKey: token)
                return nil
            }
            activeCancellationFlags[token] = flag
            tokenToRequestKey[token] = key
            if let existing = inFlightRequests[key], !existing.isCancelled, !existing.isFinished {
                existing.subscribers[token] = subscriber
                if priority {
                    existing.decodeOperation?.queuePriority = .high
                    existing.blurOperation?.queuePriority = .high
                    existing.urlSessionTask?.priority = URLSessionTask.highPriority
                }
                return (token, existing, false)
            }
            let created = InFlightImageRequest(key: key)
            created.subscribers[token] = subscriber
            inFlightRequests[key] = created
            return (token, created, true)
        }
    }

    private func isRequestActive(_ request: InFlightImageRequest) -> Bool {
        stateLock.withLock {
            !request.isCancelled && !request.isFinished && !request.subscribers.isEmpty
        }
    }

    private func isFlagCancelled(_ flag: SubscriberCancellationFlag) -> Bool {
        stateLock.withLock { flag.isCancelled }
    }

    private func removeEffectEntry(for token: UUID) {
        stateLock.withLock {
            effectOperations.removeValue(forKey: token)
            activeCancellationFlags.removeValue(forKey: token)
        }
    }

    private func finishEffectOperation(
        token: UUID,
        flag: SubscriberCancellationFlag,
        deliver: @escaping () -> Void
    ) {
        let shouldDispatch: Bool = stateLock.withLock {
            effectOperations.removeValue(forKey: token)
            return !flag.isCancelled
        }
        guard shouldDispatch else {
            stateLock.withLock { _ = activeCancellationFlags.removeValue(forKey: token) }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let stillActive: Bool = self.stateLock.withLock {
                self.activeCancellationFlags.removeValue(forKey: token)
                return !flag.isCancelled
            }
            if stillActive {
                deliver()
            }
        }
    }

    private func broadcastProgress(_ fraction: Double?, for request: InFlightImageRequest) {
        let targets: [(SubscriberCancellationFlag, (Double?) -> Void)] = stateLock.withLock {
            guard !request.isCancelled, !request.isFinished else { return [] }
            return request.subscribers.values.compactMap { sub in
                guard let cb = sub.onProgress, !sub.flag.isCancelled else { return nil }
                return (sub.flag, cb)
            }
        }
        guard !targets.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for (flag, callback) in targets {
                let active = self.stateLock.withLock { !flag.isCancelled }
                if active {
                    callback(fraction)
                }
            }
        }
    }

    private func completeRequest(
        _ request: InFlightImageRequest,
        image: UIImage?,
        emitFullProgress: Bool = false,
        recordNetworkFailure: Bool = false
    ) {
        let now = ProcessInfo.processInfo.systemUptime
        let (subscribers, observation): ([ImageSubscriber], NSKeyValueObservation?) = stateLock.withLock {
            guard !request.isFinished else { return ([], nil) }
            request.isFinished = true
            if inFlightRequests[request.key] === request {
                inFlightRequests.removeValue(forKey: request.key)
            }
            let subs = Array(request.subscribers.values)
            for sub in subs {
                tokenToRequestKey.removeValue(forKey: sub.token)
            }
            let remoteSpec = request.remoteSpec
            if image != nil, let remoteSpec {
                failedURLs.remove(remoteSpec.urlString)
                for sub in subs {
                    if let removed = failedRemoteLoads.removeValue(forKey: sub.token),
                       let viewID = removed.associatedViewBox?.viewID,
                       viewToFailedToken[viewID] == sub.token {
                        viewToFailedToken.removeValue(forKey: viewID)
                    }
                }
            } else if image == nil && recordNetworkFailure, let remoteSpec {
                var recordedAny = false
                for sub in subs where !sub.flag.isCancelled {
                    if let viewID = sub.associatedViewBox?.viewID,
                       let previousToken = viewToFailedToken[viewID],
                       previousToken != sub.token {
                        if let previousSlot = failedRemoteLoads.removeValue(forKey: previousToken) {
                            previousSlot.flag.isCancelled = true
                        }
                        if tokenToRequestKey[previousToken] == nil {
                            activeCancellationFlags.removeValue(forKey: previousToken)
                        }
                    }
                    let slot = FailedRemoteLoadSlot(
                        token: sub.token,
                        flag: sub.flag,
                        spec: remoteSpec,
                        priority: sub.priority,
                        maxPixelDimension: sub.maxPixelDimension,
                        associatedViewBox: sub.associatedViewBox,
                        onProgress: sub.onProgress,
                        completion: sub.completion,
                        failedAt: now
                    )
                    failedRemoteLoads[sub.token] = slot
                    failedLoadOrder.append(sub.token)
                    if let viewID = sub.associatedViewBox?.viewID {
                        viewToFailedToken[viewID] = sub.token
                    }
                    recordedAny = true
                }
                if recordedAny {
                    failedURLs.insert(remoteSpec.urlString)
                    trimFailedLoadsLocked()
                }
            }
            request.subscribers.removeAll()
            request.swiftTask = nil
            request.urlSessionTask = nil
            let obs = request.progressObservation
            request.progressObservation = nil
            request.decodeOperation = nil
            request.blurOperation = nil
            return (subs, obs)
        }
        observation?.invalidate()
        guard !subscribers.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            for sub in subscribers {
                let active: Bool = self.stateLock.withLock {
                    if self.failedRemoteLoads[sub.token] == nil {
                        self.activeCancellationFlags.removeValue(forKey: sub.token)
                    }
                    return !sub.flag.isCancelled
                }
                guard active else { continue }
                if emitFullProgress, image != nil {
                    sub.onProgress?(1.0)
                }
                sub.completion(image)
            }
        }
    }

    private func trimFailedLoadsLocked() {
        guard failedLoadOrder.count > Self.maxTrackedFailedLoads else { return }
        var kept: [UUID] = []
        kept.reserveCapacity(Self.maxTrackedFailedLoads)
        for token in failedLoadOrder {
            if let slot = failedRemoteLoads[token], !slot.flag.isCancelled {
                kept.append(token)
            }
        }
        while kept.count > Self.maxTrackedFailedLoads {
            let evicted = kept.removeFirst()
            if let slot = failedRemoteLoads.removeValue(forKey: evicted) {
                slot.flag.isCancelled = true
                if let viewID = slot.associatedViewBox?.viewID,
                   viewToFailedToken[viewID] == evicted {
                    viewToFailedToken.removeValue(forKey: viewID)
                }
            }
            if tokenToRequestKey[evicted] == nil {
                activeCancellationFlags.removeValue(forKey: evicted)
            }
        }
        failedLoadOrder = kept
    }

    private func enqueueLocalDecode(
        for request: InFlightImageRequest,
        localPath: String,
        baseKey: String,
        storageKey: String,
        maxPixelBucket: Int?,
        blurred: Bool,
        priority: Bool
    ) {
        let op = BlockOperation()
        op.queuePriority = priority ? .high : .normal
        op.qualityOfService = priority ? .userInitiated : .utility
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op, !op.isCancelled, self.isRequestActive(request) else { return }

            guard let decoded = self.localImage(at: localPath, maxPixelBucket: maxPixelBucket) else {
                let isRemote = self.stateLock.withLock { request.remoteSpec != nil }
                self.completeRequest(request, image: nil, recordNetworkFailure: isRemote)
                return
            }
            guard !op.isCancelled, self.isRequestActive(request) else { return }

            // P0 safety invariant: when `blurred == true`, dispatch blur directly on
            // the raw bitmap-backed `decoded` BEFORE calling `preparingForDisplay()`.
            if blurred {
                self.enqueueBlur(for: request, source: decoded, baseKey: baseKey, priority: priority)
                let prepared = decoded.preparingForDisplay() ?? decoded
                self.cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
            } else {
                let prepared = decoded.preparingForDisplay() ?? decoded
                self.cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
                self.completeRequest(request, image: prepared, emitFullProgress: true)
            }
        }

        let attached: Bool = stateLock.withLock {
            guard !request.isCancelled, !request.isFinished else { return false }
            request.decodeOperation = op
            return true
        }
        if attached {
            decodeOperationQueue.addOperation(op)
        }
    }

    private func startRemoteFetch(
        for request: InFlightImageRequest,
        urlString: String,
        remoteURL: URL,
        baseKey: String,
        storageKey: String,
        maxPixelBucket: Int?,
        blurred: Bool,
        priority: Bool
    ) {
        let remoteSpec = RemoteRequestSpec(
            urlString: urlString,
            remoteURL: remoteURL,
            baseKey: baseKey,
            storageKey: storageKey,
            maxPixelBucket: maxPixelBucket,
            blurred: blurred
        )
        stateLock.withLock {
            request.remoteSpec = remoteSpec
        }

        let pipelineProgress: (@Sendable (Int64, Int64?) -> Void) = { [weak self] received, expected in
            guard let self else { return }
            let fraction: Double?
            if let expected, expected > 0 {
                fraction = min(max(Double(received) / Double(expected), 0.0), 1.0)
            } else {
                fraction = nil
            }
            self.broadcastProgress(fraction, for: request)
        }

        // Pure-Swift `PixAPCore.PixAPImagePipeline` (disk cache + `PixivImageSource` mirror +
        // ECH image host handling + Referer headers).
        let fetchTask = Task<Void, Never>(priority: priority ? .userInitiated : .utility) { [weak self] in
            guard let self else { return }
            do {
                let fileURL = try await PixAPRuntime.shared.imagePipeline.fetchImageFileURL(
                    for: urlString,
                    onProgress: pipelineProgress
                )
                let stillActive: Bool = self.stateLock.withLock {
                    request.swiftTask = nil
                    return !request.isCancelled && !request.isFinished && !request.subscribers.isEmpty
                }
                guard stillActive else { return }

                self.enqueueLocalDecode(
                    for: request,
                    localPath: fileURL.path,
                    baseKey: baseKey,
                    storageKey: storageKey,
                    maxPixelBucket: maxPixelBucket,
                    blurred: blurred,
                    priority: priority
                )
            } catch {
                let stillActive: Bool = self.stateLock.withLock {
                    request.swiftTask = nil
                    return !request.isCancelled && !request.isFinished && !request.subscribers.isEmpty
                }
                guard stillActive else { return }

                let isNonCancellationError = !Task.isCancelled && !Self.isCancellationError(error)
                guard isNonCancellationError else {
                    self.completeRequest(request, image: nil, recordNetworkFailure: false)
                    return
                }

                guard self.canUseURLSessionFallback(for: remoteURL) else {
                    self.completeRequest(request, image: nil, recordNetworkFailure: true)
                    return
                }

                self.fallbackURLSessionLoad(
                    for: request,
                    remoteURL: remoteURL,
                    baseKey: baseKey,
                    storageKey: storageKey,
                    maxPixelBucket: maxPixelBucket,
                    blurred: blurred,
                    priority: priority
                )
            }
        }

        let shouldCancel: Bool = stateLock.withLock {
            guard !request.isCancelled, !request.isFinished else { return true }
            request.swiftTask = fetchTask
            return false
        }
        if shouldCancel {
            fetchTask.cancel()
        }
    }

    private func enqueueBlur(
        for request: InFlightImageRequest,
        source: UIImage,
        baseKey: String,
        priority: Bool
    ) {
        if let cachedBlur = blurCache.object(forKey: baseKey as NSString) {
            completeRequest(request, image: cachedBlur, emitFullProgress: true)
            return
        }

        let op = BlockOperation()
        op.queuePriority = priority ? .high : .normal
        op.qualityOfService = priority ? .userInitiated : .utility
        op.addExecutionBlock { [weak self, weak op] in
            guard let self, let op, !op.isCancelled, self.isRequestActive(request) else { return }

            if let cachedBlur = self.blurCache.object(forKey: baseKey as NSString) {
                self.completeRequest(request, image: cachedBlur, emitFullProgress: true)
                return
            }

            // P0 safety invariant: NEVER fall back to unblurred `source` and NEVER write
            // an unblurred image into `blurCache`. If blurring fails even after rasterization
            // and software CoreImage fallback, deliver `nil`.
            guard let rendered = self.makeGaussianBlur(from: source) else {
                self.completeRequest(request, image: nil)
                return
            }
            self.blurCache.setObject(rendered, forKey: baseKey as NSString, cost: Self.imageByteCost(rendered))

            guard !op.isCancelled, self.isRequestActive(request) else { return }
            self.completeRequest(request, image: rendered, emitFullProgress: true)
        }

        let attached: Bool = stateLock.withLock {
            guard !request.isCancelled, !request.isFinished else { return false }
            request.decodeOperation = nil
            request.blurOperation = op
            return true
        }
        if attached {
            blurOperationQueue.addOperation(op)
        }
    }

    private static func isPixivHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "pximg.net"
            || lower.hasSuffix(".pximg.net")
            || lower == "pixiv.net"
            || lower.hasSuffix(".pixiv.net")
    }

    /// Network hygiene: never bypass `PixAPRuntime.shared.imagePipeline` (ECH image
    /// host & custom image mirror) with a naked `URLSession.shared` request for
    /// Pixiv/pximg hosts. Fallback is permitted only for non-Pixiv external hosts
    /// (e.g. GitHub avatars / external thumbnails), or for Pixiv hosts strictly in
    /// `.standard` mode with the default host.
    private func canUseURLSessionFallback(for url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        guard Self.isPixivHost(host) else {
            return true
        }
        let settings = PixAPRuntime.shared.settings
        let effectiveHost = settings.effectivePictureSource
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return settings.networkMode == .standard && effectiveHost == AppSettingsStore.defaultImageHost
    }

    private func fallbackURLSessionLoad(
        for request: InFlightImageRequest,
        remoteURL: URL,
        baseKey: String,
        storageKey: String,
        maxPixelBucket: Int?,
        blurred: Bool,
        priority: Bool
    ) {
        guard canUseURLSessionFallback(for: remoteURL) else {
            completeRequest(request, image: nil, recordNetworkFailure: true)
            return
        }

        var urlRequest = URLRequest(url: remoteURL)
        if let host = remoteURL.host, Self.isPixivHost(host) {
            urlRequest.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
        }
        urlRequest.cachePolicy = .returnCacheDataElseLoad

        let task = URLSession.shared.dataTask(with: urlRequest) { [weak self] data, _, error in
            guard let self else { return }
            let (obs, stillActive): (NSKeyValueObservation?, Bool) = self.stateLock.withLock {
                request.urlSessionTask = nil
                let o = request.progressObservation
                request.progressObservation = nil
                return (o, !request.isCancelled && !request.isFinished && !request.subscribers.isEmpty)
            }
            obs?.invalidate()
            guard stillActive else { return }

            guard let data, error == nil else {
                let recordFailure = !Self.isCancellationError(error)
                self.completeRequest(request, image: nil, recordNetworkFailure: recordFailure)
                return
            }
            self.broadcastProgress(1.0, for: request)

            let op = BlockOperation()
            op.queuePriority = priority ? .high : .normal
            op.qualityOfService = priority ? .userInitiated : .utility
            op.addExecutionBlock { [weak self, weak op] in
                guard let self, let op, !op.isCancelled, self.isRequestActive(request) else { return }
                guard let decoded = self.decodedImage(from: data, maxPixelBucket: maxPixelBucket) else {
                    self.completeRequest(request, image: nil, recordNetworkFailure: true)
                    return
                }
                guard !op.isCancelled, self.isRequestActive(request) else { return }

                if blurred {
                    // P0 safety invariant: dispatch blur on pre-`preparingForDisplay()` `decoded` first.
                    self.enqueueBlur(for: request, source: decoded, baseKey: baseKey, priority: priority)
                    let prepared = decoded.preparingForDisplay() ?? decoded
                    self.cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
                } else {
                    let prepared = decoded.preparingForDisplay() ?? decoded
                    self.cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
                    self.completeRequest(request, image: prepared)
                }
            }

            let attached: Bool = self.stateLock.withLock {
                guard !request.isCancelled, !request.isFinished else { return false }
                request.decodeOperation = op
                return true
            }
            if attached {
                self.decodeOperationQueue.addOperation(op)
            }
        }
        task.priority = priority ? URLSessionTask.highPriority : URLSessionTask.defaultPriority

        let observation = task.progress.observe(\.completedUnitCount, options: [.new]) { [weak self] progress, _ in
            guard let self else { return }
            let fraction: Double?
            if progress.totalUnitCount > 0 {
                fraction = min(max(Double(progress.completedUnitCount) / Double(progress.totalUnitCount), 0.0), 1.0)
            } else {
                fraction = nil
            }
            self.broadcastProgress(fraction, for: request)
        }

        let stored: Bool = stateLock.withLock {
            guard !request.isCancelled, !request.isFinished else { return false }
            request.urlSessionTask = task
            request.progressObservation = observation
            return true
        }
        if stored {
            task.resume()
        } else {
            observation.invalidate()
        }
    }

    // MARK: - CoreImage Rendering & Safe CGImage Extraction

    /// Renders a `CIImage` to a `CGImage`, automatically falling back to the CPU software
    /// `CIContext` when GPU Metal execution is unavailable (e.g. background transition or
    /// memory pressure).
    private func renderCGImage(_ output: CIImage, from extent: CGRect) -> CGImage? {
        if let gpuImage = ciContext.createCGImage(output, from: extent) {
            return gpuImage
        }
        return softwareCIContext.createCGImage(output, from: extent)
    }

    /// Safely extracts a bitmap-backed `CGImage` from any `UIImage`, including GPU/IOSurface
    /// images created by `preparingForDisplay()` whose `.cgImage` property may be `nil`.
    private func extractCGImage(from image: UIImage, maxPixelSide: CGFloat? = nil) -> CGImage? {
        if let cg = image.cgImage, cg.width > 0, cg.height > 0 {
            return cg
        }
        if let ci = image.ciImage {
            let extent = ci.extent
            if !extent.isEmpty, extent.width > 0, extent.height > 0,
               let rendered = renderCGImage(ci, from: extent) {
                return rendered
            }
        }
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        guard pixelW > 0, pixelH > 0, pixelW.isFinite, pixelH.isFinite else { return nil }

        var targetW = pixelW
        var targetH = pixelH
        if let maxPixelSide, maxPixelSide > 0 {
            let longest = max(targetW, targetH)
            if longest > maxPixelSide {
                let ratio = maxPixelSide / longest
                targetW = max(1, (targetW * ratio).rounded())
                targetH = max(1, (targetH * ratio).rounded())
            }
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let rasterized = UIGraphicsImageRenderer(
            size: CGSize(width: targetW, height: targetH),
            format: format
        ).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        }
        return rasterized.cgImage
    }

    private func makeAmbientBackdropGlow(from image: UIImage) -> UIImage? {
        guard let cgImage = extractCGImage(from: image, maxPixelSide: 256),
              cgImage.width > 4, cgImage.height > 4 else { return nil }
        let targetSide: CGFloat = 128
        let extent = CGRect(x: 0, y: 0, width: targetSide, height: targetSide)
        var ci = CIImage(cgImage: cgImage)
        let sx = targetSide / max(1, ci.extent.width)
        let sy = targetSide / max(1, ci.extent.height)
        ci = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))

        if let colorControls = CIFilter(name: "CIColorControls") {
            colorControls.setValue(ci, forKey: kCIInputImageKey)
            colorControls.setValue(1.38, forKey: kCIInputSaturationKey)
            colorControls.setValue(1.04, forKey: kCIInputContrastKey)
            if let vivid = colorControls.outputImage {
                ci = vivid
            }
        }

        guard let blur = CIFilter(name: "CIGaussianBlur") else { return nil }
        blur.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        blur.setValue(24.0, forKey: kCIInputRadiusKey)
        guard let output = blur.outputImage?.cropped(to: extent),
              let rendered = renderCGImage(output, from: extent) else {
            return nil
        }
        let img = UIImage(cgImage: rendered, scale: 1.0, orientation: .up)
        return img.preparingForDisplay() ?? img
    }

    /// Produces a deep, color-preserving Gaussian blur matching Flutter's
    /// `ui.ImageFilter.blur(sigmaX: 15.638, sigmaY: 15.638)` without the
    /// milky grey wash-out of `UIBlurEffect(.systemThinMaterial)`.
    private func makeGaussianBlur(from image: UIImage) -> UIImage? {
        let hadDirectCGImage = (image.cgImage != nil)
        guard let cgImage = extractCGImage(from: image, maxPixelSide: 200),
              cgImage.width > 0, cgImage.height > 0 else { return nil }
        let maxSide = max(cgImage.width, cgImage.height)
        let targetMax: CGFloat = 200
        let scale = maxSide > Int(targetMax) ? targetMax / CGFloat(maxSide) : 1.0
        var ciImage = CIImage(cgImage: cgImage)
        if scale < 1.0 {
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let extent = ciImage.extent
        guard !extent.isEmpty, extent.width > 0, extent.height > 0 else { return nil }
        let radius = max(6.0, min(extent.width, extent.height) * 0.0845)
        let clamped = ciImage.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let rendered = renderCGImage(output, from: extent) else {
            return nil
        }
        // Rasterization via `UIImage.draw` already bakes `imageOrientation` upright.
        let resolvedOrientation: UIImage.Orientation = hadDirectCGImage ? image.imageOrientation : .up
        let blurred = UIImage(cgImage: rendered, scale: image.scale, orientation: resolvedOrientation)
        return blurred.preparingForDisplay() ?? blurred
    }

    private func makeAmbientFooterGlow(from image: UIImage) -> UIImage? {
        guard let cgImage = extractCGImage(from: image, maxPixelSide: 512),
              cgImage.width > 2, cgImage.height > 4 else { return nil }
        let sampleH = max(4, Int((Double(cgImage.height) * 0.08).rounded()))
        let cropRect = CGRect(
            x: 0,
            y: max(0, cgImage.height - sampleH),
            width: cgImage.width,
            height: min(sampleH, cgImage.height)
        )
        guard let slice = cgImage.cropping(to: cropRect) else { return nil }

        let targetSize = CGSize(width: 96, height: 36)
        var ci = CIImage(cgImage: slice)
        let sx = targetSize.width / max(1, ci.extent.width)
        let sy = targetSize.height / max(1, ci.extent.height)
        ci = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let extent = CGRect(origin: .zero, size: targetSize)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(9.0, forKey: kCIInputRadiusKey)
        guard let blurredOut = filter.outputImage?.cropped(to: extent),
              let blurredCG = renderCGImage(blurredOut, from: extent) else {
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
            let cg = ctx.cgContext
            // Flip vertically so the artwork's bottom edge sits at y = 0 of the footer.
            cg.saveGState()
            cg.translateBy(x: 0, y: targetSize.height)
            cg.scaleBy(x: 1, y: -1)
            UIImage(cgImage: blurredCG).draw(in: extent)
            cg.restoreGState()

            // Smooth vertical alpha fade (1.0 -> 0.0 at 94% height) via destinationIn.
            cg.setBlendMode(.destinationIn)
            let colors = [
                UIColor(white: 1, alpha: 1.0).cgColor,
                UIColor(white: 1, alpha: 0.0).cgColor,
            ] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0.0, 0.94]
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: 0, y: targetSize.height),
                    options: [.drawsAfterEndLocation]
                )
            }
        }
    }

    /// Renders a seamless progressive blurred bottom-edge reflection matching
    /// `shaders/artwork_reflection.frag`, accelerated via CoreImage Gaussian mip
    /// levels (avoiding a 378,000-iteration pure-Swift 5×5 convolution loop) while
    /// preserving:
    /// - Top tuck (`4px` / `2pt@2x`): unblurred exact bottom row (`alpha = 1.0`).
    /// - Visible zone (`84px` / `42pt@2x`): mirrored bottom strip with progressive
    ///   blur radius (`0.4 -> 17.4px` via `smoothstep`) and opacity fade
    ///   `1.0 - smoothstep(0.0, 0.96, t)` reaching `0.0` before the bottom edge.
    private func makeBottomEdgeReflection(from image: UIImage) -> UIImage? {
        let imgW = image.size.width * image.scale
        let imgH = image.size.height * image.scale
        guard imgW > 4, imgH > 8 else { return nil }

        let outW = 180
        let tuckPx = 4 // 2pt at 2x scale tucked behind the artwork container
        let visPx = 84 // 42pt at 2x scale visible progressive reflection
        let outH = tuckPx + visPx

        // Normalize ANY UIImage (including `preparingForDisplay()` GPU-backed images)
        // by drawing the bottom `mirroredH` rows vertically flipped so row `0` is the
        // exact bottom row of the artwork and row `k` mirrors `bottomRow - k`.
        let scale = CGFloat(outW) / imgW
        let scaledTotalH = max(16, Int((imgH * scale).rounded()))
        let mirroredH = max(1, min(scaledTotalH, visPx))

        let renderFormat = UIGraphicsImageRendererFormat()
        renderFormat.scale = 1.0
        renderFormat.opaque = true
        let mirroredSliceImage = UIGraphicsImageRenderer(
            size: CGSize(width: outW, height: mirroredH),
            format: renderFormat
        ).image { ctx in
            let cg = ctx.cgContext
            cg.saveGState()
            cg.translateBy(x: 0, y: CGFloat(mirroredH))
            cg.scaleBy(x: 1, y: -1)
            image.draw(in: CGRect(
                x: 0,
                y: CGFloat(mirroredH - scaledTotalH),
                width: CGFloat(outW),
                height: CGFloat(scaledTotalH)
            ))
            cg.restoreGState()
        }
        guard let mirroredCG = mirroredSliceImage.cgImage else { return nil }

        let extent = CGRect(x: 0, y: 0, width: outW, height: mirroredH)
        let baseCI = CIImage(cgImage: mirroredCG)

        // Generate 4 CoreImage Gaussian blur levels (`0, 3.5, 9.0, 17.4`) on GPU (with CPU fallback).
        let radii: [CGFloat] = [0.0, 3.5, 9.0, 17.4]
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let bytesPerImage = outW * mirroredH * 4

        var levelBuffers: [[UInt8]] = []
        levelBuffers.reserveCapacity(radii.count)
        for radius in radii {
            let levelCG: CGImage
            if radius <= 0.01 {
                levelCG = mirroredCG
            } else {
                guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
                filter.setValue(baseCI.clampedToExtent(), forKey: kCIInputImageKey)
                filter.setValue(radius, forKey: kCIInputRadiusKey)
                guard let blurredOut = filter.outputImage?.cropped(to: extent),
                      let rendered = renderCGImage(blurredOut, from: extent) else {
                    return nil
                }
                levelCG = rendered
            }
            var buf = [UInt8](repeating: 0, count: bytesPerImage)
            let ok = buf.withUnsafeMutableBytes { rawPtr -> Bool in
                guard let base = rawPtr.baseAddress,
                      let ctx = CGContext(
                          data: base,
                          width: outW,
                          height: mirroredH,
                          bitsPerComponent: 8,
                          bytesPerRow: outW * 4,
                          space: colorSpace,
                          bitmapInfo: bitmapInfo
                      ) else { return false }
                ctx.draw(levelCG, in: extent)
                return true
            }
            guard ok else { return nil }
            levelBuffers.append(buf)
        }

        func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
            let u = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
            return u * u * (3.0 - 2.0 * u)
        }

        var dstBuf = [UInt8](repeating: 0, count: outW * outH * 4)
        let sharpBuf = levelBuffers[0]
        let maxLevelIdx = Double(levelBuffers.count - 1)

        // Top tuck (`0..<tuckPx`): unblurred exact bottom row (`row 0` of mirrored strip).
        for y in 0..<tuckPx {
            let dstRowOffset = y * outW * 4
            for i in 0..<(outW * 4) {
                dstBuf[dstRowOffset + i] = sharpBuf[i]
            }
        }

        // Visible zone (`tuckPx..<outH`): continuous interpolation across CoreImage blur levels.
        for distPx in 0..<visPx {
            let t = min(max(Double(distPx) / Double(visPx - 1), 0.0), 1.0)
            let opacity = 1.0 - smoothstep(0.0, 0.96, t)
            if opacity <= 0.001 { continue }

            let blurPos = smoothstep(0.0, 1.0, t) * maxLevelIdx
            let loIdx = min(levelBuffers.count - 1, max(0, Int(floor(blurPos))))
            let hiIdx = min(levelBuffers.count - 1, loIdx + 1)
            let frac = blurPos - Double(loIdx)
            let invFrac = 1.0 - frac

            let loBuf = levelBuffers[loIdx]
            let hiBuf = levelBuffers[hiIdx]
            let srcRow = min(distPx, mirroredH - 1)
            let srcRowOffset = srcRow * outW * 4
            let dstRowOffset = (tuckPx + distPx) * outW * 4

            for x in 0..<outW {
                let sIdx = srcRowOffset + x * 4
                let dIdx = dstRowOffset + x * 4
                let r = (Double(loBuf[sIdx + 0]) * invFrac + Double(hiBuf[sIdx + 0]) * frac) * opacity
                let g = (Double(loBuf[sIdx + 1]) * invFrac + Double(hiBuf[sIdx + 1]) * frac) * opacity
                let b = (Double(loBuf[sIdx + 2]) * invFrac + Double(hiBuf[sIdx + 2]) * frac) * opacity
                let a = (Double(loBuf[sIdx + 3]) * invFrac + Double(hiBuf[sIdx + 3]) * frac) * opacity
                dstBuf[dIdx + 0] = UInt8(min(255.0, max(0.0, r.rounded())))
                dstBuf[dIdx + 1] = UInt8(min(255.0, max(0.0, g.rounded())))
                dstBuf[dIdx + 2] = UInt8(min(255.0, max(0.0, b.rounded())))
                dstBuf[dIdx + 3] = UInt8(min(255.0, max(0.0, a.rounded())))
            }
        }

        let outCG: CGImage? = dstBuf.withUnsafeMutableBytes { rawPtr in
            guard let base = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: outW,
                      height: outH,
                      bitsPerComponent: 8,
                      bytesPerRow: outW * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return nil }
            return ctx.makeImage()
        }
        guard let outCG else { return nil }
        let uiImage = UIImage(cgImage: outCG, scale: 2.0, orientation: .up)
        return uiImage.preparingForDisplay() ?? uiImage
    }

    // MARK: - Keys & ImageIO Decoding

    private func cacheKey(path: String?, url: String?) -> String {
        if let path, !path.isEmpty {
            return "path:" + path
        }
        return "url:" + (url ?? "")
    }

    private func storageCacheKey(baseKey: String, bucket: Int?) -> String {
        if let bucket {
            return "ds:\(bucket):\(baseKey)"
        }
        return baseKey
    }

    private func localImage(at path: String?, maxPixelBucket: Int? = nil) -> UIImage? {
        guard let path, !path.isEmpty else { return nil }
        let resolvedPath = DemoAssetBundle.filePath(for: path) ?? path
        if let bucket = maxPixelBucket {
            let fileURL = URL(fileURLWithPath: resolvedPath)
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary),
               let img = decodeOrDownsampleImageSource(source, maxPixelBucket: bucket) {
                return img
            }
        }
        return UIImage(contentsOfFile: resolvedPath)
    }

    private func decodedImage(from data: Data, maxPixelBucket: Int?) -> UIImage? {
        if let bucket = maxPixelBucket {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
               let img = decodeOrDownsampleImageSource(source, maxPixelBucket: bucket) {
                return img
            }
        }
        return UIImage(data: data)
    }

    /// True ImageIO downsampling: decodes 4000x3000 JPEGs/PNGs directly into a
    /// bounded thumbnail without ever allocating the full 48MB uncompressed bitmap.
    /// When the source already fits `maxPixelBucket` with standard `.up` orientation,
    /// decodes directly from the already-opened `CGImageSource` without re-opening the file.
    private func decodeOrDownsampleImageSource(_ source: CGImageSource, maxPixelBucket: Int) -> UIImage? {
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let pxW = props[kCGImagePropertyPixelWidth] as? Int,
           let pxH = props[kCGImagePropertyPixelHeight] as? Int,
           max(pxW, pxH) <= maxPixelBucket {
            let rawOrientation = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
            if rawOrientation == 1,
               let cgImage = CGImageSourceCreateImageAtIndex(
                   source,
                   0,
                   [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
               ) {
                return UIImage(cgImage: cgImage)
            }
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelBucket,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
