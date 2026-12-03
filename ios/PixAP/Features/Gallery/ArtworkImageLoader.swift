import CoreImage
import ImageIO
import PixAPCore
import UIKit

/// Lightweight image cache used by the native waterfall feed and detail screens.
///
/// Local Flutter assets and absolute file paths are preferred. Network images
/// are fetched only when no local representation is available and can be
/// cancelled through the returned token when a cell is reused.
final class NativeArtworkImageLoader: @unchecked Sendable {
    static let shared = NativeArtworkImageLoader()

    private final class PaletteBox: NSObject {
        let palette: ArtworkDynamicPalette
        init(_ palette: ArtworkDynamicPalette) { self.palette = palette }
    }

    private let cache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let footerGlowCache = NSCache<NSString, UIImage>()
    private let edgeReflectionCache = NSCache<NSString, UIImage>()
    private let ambientBackdropCache = NSCache<NSString, UIImage>()
    private let paletteCache = NSCache<NSString, PaletteBox>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let blurQueue = DispatchQueue(label: "pixez.image.blur", qos: .utility, attributes: .concurrent)
    private let highPriorityDecodeQueue = DispatchQueue(label: "pixez.image.high", qos: .userInitiated, attributes: .concurrent)
    private let effectQueue = DispatchQueue(label: "pixez.image.effects", qos: .utility)
    private let decodeLimiter = DispatchSemaphore(value: 3)
    private let stateLock = NSLock()
    private var tasks: [UUID: URLSessionDataTask] = [:]
    private var progressObservations: [UUID: NSKeyValueObservation] = [:]
    private var swiftTasks: [UUID: Task<Void, Never>] = [:]
    private var activeTokens = Set<UUID>()

    private var memoryWarningObserver: NSObjectProtocol?
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?
    private let foregroundCacheCostLimit: Int
    private let foregroundCacheCountLimit = 300
    private let backgroundCacheCostLimit = 32 * 1024 * 1024
    private let backgroundCacheCountLimit = 40

    /// Deterministic quantization buckets for ImageIO thumbnail downsampling so
    /// feed/detail cards share high cache hit rates while never polluting the
    /// full-resolution zoom viewer cache (`nil` bucket).
    private static let downsampleBuckets: [Int] = [256, 512, 768, 1024, 1440, 1920, 2560]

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
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
        if let backgroundObserver {
            NotificationCenter.default.removeObserver(backgroundObserver)
        }
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
        }
    }

    private func handleMemoryWarning() {
        blurCache.removeAllObjects()
        footerGlowCache.removeAllObjects()
        edgeReflectionCache.removeAllObjects()
        ambientBackdropCache.removeAllObjects()
        cache.removeAllObjects()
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
            if let base = cachedBase ?? ((path != nil && !path!.isEmpty) ? localImage(at: path!, maxPixelBucket: bucket) : nil) {
                cache.setObject(base, forKey: storageKey as NSString, cost: Self.imageByteCost(base))
                if let rendered = makeGaussianBlur(from: base) {
                    blurCache.setObject(rendered, forKey: baseKey as NSString, cost: Self.imageByteCost(rendered))
                    return rendered
                }
                return base
            }
            return nil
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
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: blurred,
            priority: priority,
            maxPixelDimension: maxPixelDimension,
            completion: completion
        )
    }

    /// Loads `path` when possible, otherwise fetches `url`. The completion and
    /// optional progress callback are always delivered on the main queue. The
    /// returned token identifies the in-flight task, if any, and is safe
    /// to pass to `cancel(_:)`.
    @discardableResult
    func loadImage(
        path: String?,
        url: String?,
        blurred: Bool = false,
        priority: Bool = false,
        maxPixelDimension: CGFloat? = nil,
        onProgress: ((Double?) -> Void)? = nil,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        let baseKey = cacheKey(path: path, url: url)
        let bucket = Self.quantizedPixelBucket(for: maxPixelDimension)
        let storageKey = storageCacheKey(baseKey: baseKey, bucket: bucket)
        if blurred, let cachedBlur = blurCache.object(forKey: baseKey as NSString) {
            DispatchQueue.main.async {
                onProgress?(1.0)
                completion(cachedBlur)
            }
            return nil
        }
        if let cached = cachedImage(path: path, url: url, blurred: false, maxPixelDimension: maxPixelDimension) {
            if blurred {
                deliverBlurred(cached, forKey: baseKey, priority: priority, completion: completion)
            } else {
                DispatchQueue.main.async {
                    onProgress?(1.0)
                    completion(cached)
                }
            }
            return nil
        }

        if let localPath = path, !localPath.isEmpty {
            let token = UUID()
            registerActiveToken(token)

            let decodeQueue = priority ? highPriorityDecodeQueue : blurQueue
            decodeQueue.async { [weak self] in
                guard let self, self.isTokenActive(token) else { return }
                self.decodeLimiter.wait()
                defer { self.decodeLimiter.signal() }

                guard self.isTokenActive(token) else { return }

                guard let decoded = self.localImage(at: localPath, maxPixelBucket: bucket) else {
                    if self.consumeActiveToken(token) {
                        DispatchQueue.main.async { completion(nil) }
                    }
                    return
                }
                let prepared = decoded.preparingForDisplay() ?? decoded
                self.cache.setObject(prepared, forKey: storageKey as NSString, cost: Self.imageByteCost(prepared))
                guard self.consumeActiveToken(token) else { return }

                if blurred {
                    self.deliverBlurred(prepared, forKey: baseKey, priority: priority, completion: completion)
                } else {
                    DispatchQueue.main.async {
                        onProgress?(1.0)
                        completion(prepared)
                    }
                }
            }
            return token
        }

        guard let urlString = url, !urlString.isEmpty, let remoteURL = URL(string: urlString) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }

        let token = UUID()
        registerActiveToken(token)

        let decodeQueue = priority ? highPriorityDecodeQueue : blurQueue
        let pipelineProgress: (@Sendable (Int64, Int64?) -> Void)? = onProgress.map { progressCallback in
            { [weak self] received, expected in
                guard let self, self.isTokenActive(token) else { return }
                let fraction: Double?
                if let expected, expected > 0 {
                    fraction = min(max(Double(received) / Double(expected), 0.0), 1.0)
                } else {
                    fraction = nil
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isTokenActive(token) else { return }
                    progressCallback(fraction)
                }
            }
        }

        // Pure-Swift `PixAPCore.PixAPImagePipeline` (disk cache + `PixivImageSource` mirror +
        // `compat` SNI-less direct IP + Referer headers + zero `MethodChannel` round-trips).
        let fetchTask = Task<Void, Never> { [weak self] in
            guard let self else { return }
            do {
                let fileURL = try await PixAPRuntime.shared.imagePipeline.fetchImageFileURL(
                    for: urlString,
                    onProgress: pipelineProgress
                )
                guard self.removeSwiftTaskAndCheckActive(token) else { return }

                decodeQueue.async { [weak self] in
                    guard let self, self.isTokenActive(token) else { return }
                    self.decodeLimiter.wait()
                    defer { self.decodeLimiter.signal() }

                    guard self.isTokenActive(token) else { return }

                    if let decoded = self.localImage(at: fileURL.path, maxPixelBucket: bucket) {
                        let image = decoded.preparingForDisplay() ?? decoded
                        guard self.consumeActiveToken(token) else { return }

                        self.cache.setObject(image, forKey: storageKey as NSString, cost: Self.imageByteCost(image))
                        if blurred {
                            self.deliverBlurred(image, forKey: baseKey, priority: priority, completion: completion)
                        } else {
                            DispatchQueue.main.async { completion(image) }
                        }
                    } else {
                        if self.consumeActiveToken(token) {
                            DispatchQueue.main.async { completion(nil) }
                        }
                    }
                }
            } catch {
                guard self.removeSwiftTaskAndCheckActive(token) else { return }

                guard self.canUseURLSessionFallback(for: remoteURL) else {
                    if self.consumeActiveToken(token) {
                        DispatchQueue.main.async { completion(nil) }
                    }
                    return
                }

                self.fallbackURLSessionLoad(
                    remoteURL: remoteURL,
                    token: token,
                    baseKey: baseKey,
                    storageKey: storageKey,
                    maxPixelBucket: bucket,
                    blurred: blurred,
                    priority: priority,
                    onProgress: onProgress,
                    completion: completion
                )
            }
        }
        storeSwiftTask(fetchTask, for: token)
        return token
    }

    /// Generates a subtle ambient light/color glow strip from the bottom edge of
    /// `source` for `ArtworkGridCell`'s footer area, matching the original
    /// luminous reflection aesthetic without using `CAGradientLayer`.
    func loadAmbientFooterGlow(
        from source: UIImage,
        path: String?,
        url: String?,
        completion: @escaping (UIImage?) -> Void
    ) {
        let keyString = cacheKey(path: path, url: url)
        if let cached = footerGlowCache.object(forKey: keyString as NSString) {
            completion(cached)
            return
        }
        blurQueue.async { [weak self] in
            guard let self else { return }
            let rendered = self.makeAmbientFooterGlow(from: source)
            if let rendered {
                self.footerGlowCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            DispatchQueue.main.async { completion(rendered) }
        }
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
        effectQueue.async { [weak self] in
            guard let self else { return }
            let rendered = self.makeBottomEdgeReflection(from: source)
            if let rendered {
                self.edgeReflectionCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            DispatchQueue.main.async { completion(rendered) }
        }
    }

    private static func isPixivHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "pximg.net"
            || lower.hasSuffix(".pximg.net")
            || lower == "pixiv.net"
            || lower.hasSuffix(".pixiv.net")
            || lower == "pixiv.cat"
            || lower.hasSuffix(".pixiv.cat")
    }

    /// Network hygiene: never bypass `PixAPRuntime.shared.imagePipeline` (SNI-less direct IP
    /// and custom image mirror) with a naked `URLSession.shared` request for Pixiv/pximg hosts.
    /// Fallback is permitted only for non-Pixiv external hosts (e.g. GitHub avatars / external
    /// thumbnails), or for Pixiv hosts strictly in `.standard` mode with the default host.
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
        remoteURL: URL,
        token: UUID,
        baseKey: String,
        storageKey: String,
        maxPixelBucket: Int?,
        blurred: Bool,
        priority: Bool,
        onProgress: ((Double?) -> Void)? = nil,
        completion: @escaping (UIImage?) -> Void
    ) {
        guard canUseURLSessionFallback(for: remoteURL) else {
            if consumeActiveToken(token) {
                DispatchQueue.main.async { completion(nil) }
            }
            return
        }

        var request = URLRequest(url: remoteURL)
        if let host = remoteURL.host, Self.isPixivHost(host) {
            request.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
        }
        request.cachePolicy = .returnCacheDataElseLoad

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self else { return }
            guard self.detachURLSessionTaskIfActive(token) else { return }

            guard let data else {
                if self.consumeActiveToken(token) {
                    DispatchQueue.main.async { completion(nil) }
                }
                return
            }
            if let onProgress {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isTokenActive(token) else { return }
                    onProgress(1.0)
                }
            }
            let decodeQueue = priority ? self.highPriorityDecodeQueue : self.blurQueue
            decodeQueue.async { [weak self] in
                guard let self, self.isTokenActive(token) else { return }
                self.decodeLimiter.wait()
                defer { self.decodeLimiter.signal() }

                guard self.isTokenActive(token) else { return }
                guard let decoded = self.decodedImage(from: data, maxPixelBucket: maxPixelBucket) else {
                    if self.consumeActiveToken(token) {
                        DispatchQueue.main.async { completion(nil) }
                    }
                    return
                }
                let image = decoded.preparingForDisplay() ?? decoded
                guard self.consumeActiveToken(token) else { return }

                self.cache.setObject(image, forKey: storageKey as NSString, cost: Self.imageByteCost(image))
                if blurred {
                    self.deliverBlurred(image, forKey: baseKey, priority: priority, completion: completion)
                } else {
                    DispatchQueue.main.async { completion(image) }
                }
            }
        }
        task.priority = priority ? URLSessionTask.highPriority : URLSessionTask.defaultPriority

        let observation: NSKeyValueObservation? = onProgress.map { progressCallback in
            task.progress.observe(\.completedUnitCount, options: [.new]) { [weak self] progress, _ in
                guard let self, self.isTokenActive(token) else { return }
                let fraction: Double?
                if progress.totalUnitCount > 0 {
                    fraction = min(max(Double(progress.completedUnitCount) / Double(progress.totalUnitCount), 0.0), 1.0)
                } else {
                    fraction = nil
                }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isTokenActive(token) else { return }
                    progressCallback(fraction)
                }
            }
        }

        if storeURLSessionTaskIfActive(task, observation: observation, for: token) {
            task.resume()
        } else {
            observation?.invalidate()
        }
    }

    private func deliverBlurred(
        _ source: UIImage,
        forKey keyString: String,
        priority: Bool,
        completion: @escaping (UIImage?) -> Void
    ) {
        let queue = priority ? highPriorityDecodeQueue : blurQueue
        queue.async { [weak self] in
            guard let self else { return }
            let result = self.makeGaussianBlur(from: source) ?? source
            self.blurCache.setObject(result, forKey: keyString as NSString, cost: Self.imageByteCost(result))
            DispatchQueue.main.async { completion(result) }
        }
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
            let rendered = self.makeAmbientBackdropGlow(from: source)
            if let rendered {
                self.ambientBackdropCache.setObject(rendered, forKey: keyString as NSString, cost: Self.imageByteCost(rendered))
            }
            DispatchQueue.main.async { completion(rendered) }
        }
    }

    private func makeAmbientBackdropGlow(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage, cgImage.width > 4, cgImage.height > 4 else { return nil }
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
              let rendered = ciContext.createCGImage(output, from: extent) else {
            return nil
        }
        let img = UIImage(cgImage: rendered, scale: 1.0, orientation: .up)
        return img.preparingForDisplay() ?? img
    }

    /// Produces a deep, color-preserving Gaussian blur matching Flutter's
    /// `ui.ImageFilter.blur(sigmaX: 15.638, sigmaY: 15.638)` without the
    /// milky grey wash-out of `UIBlurEffect(.systemThinMaterial)`.
    private func makeGaussianBlur(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let maxSide = max(cgImage.width, cgImage.height)
        let targetMax: CGFloat = 200
        let scale = maxSide > Int(targetMax) ? targetMax / CGFloat(maxSide) : 1.0
        var ciImage = CIImage(cgImage: cgImage)
        if scale < 1.0 {
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let extent = ciImage.extent
        let radius = max(6.0, min(extent.width, extent.height) * 0.0845)
        let clamped = ciImage.clampedToExtent()
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(clamped, forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent),
              let rendered = ciContext.createCGImage(output, from: extent) else {
            return nil
        }
        let blurred = UIImage(cgImage: rendered, scale: image.scale, orientation: image.imageOrientation)
        return blurred.preparingForDisplay() ?? blurred
    }

    private func makeAmbientFooterGlow(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage, cgImage.width > 2, cgImage.height > 4 else { return nil }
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
              let blurredCG = ciContext.createCGImage(blurredOut, from: extent) else {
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

    /// Renders an exact per-pixel progressive bottom-edge reflection matching
    /// `shaders/artwork_reflection.frag`:
    /// - Top tuck (`2px`): unblurred exact bottom row of the artwork (`alpha = 1.0`)
    ///   placed behind the artwork container to eliminate sub-pixel hairline seams.
    /// - Visible zone (`t` from `0.0` at `container.bottomAnchor` to `1.0` at `+44pt`):
    ///   - Mirrors `uv.y = 1.0 - depth` directly from the artwork's bottom edge (`t = 0`
    ///     is the exact bottom row of the artwork, `blur = 0`, `alpha = 1.0` — zero color,
    ///     position, blur, or alpha step!).
    ///   - 2D Gaussian blur radius grows smoothly via `smoothstep(0, 1, t)` from `0` to `18px`.
    ///   - Opacity fades smoothly via `(1 - smoothstep(0, 0.94, t))^1.35`, reaching `0.0`
    ///     well before the bottom pixel so there is NEVER any visible bottom cutoff edge!
    private func makeBottomEdgeReflection(from image: UIImage) -> UIImage? {
        let imgW = image.size.width * image.scale
        let imgH = image.size.height * image.scale
        guard imgW > 4, imgH > 8 else { return nil }

        let outW = 180
        let tuckPx = 4 // 2pt at 2x scale tucked behind the artwork container
        let visPx = 84 // 42pt at 2x scale visible progressive reflection
        let outH = tuckPx + visPx

        // Normalize ANY UIImage (including `preparingForDisplay()` GPU-backed images where
        // `image.cgImage` may be nil!) via `UIGraphicsImageRenderer`, drawing the bottom
        // `sampleH` rows at 1:1 aspect scale into a standard RGBA buffer.
        let scale = CGFloat(outW) / imgW
        let scaledTotalH = max(16, Int((imgH * scale).rounded()))
        let sampleH = min(scaledTotalH, visPx + 44)

        let renderFormat = UIGraphicsImageRendererFormat()
        renderFormat.scale = 1.0
        renderFormat.opaque = true
        let bottomSliceImage = UIGraphicsImageRenderer(
            size: CGSize(width: outW, height: sampleH),
            format: renderFormat
        ).image { _ in
            // In UIKit coordinates (origin top-left), drawing the full scaled image at
            // `y = -(scaledTotalH - sampleH)` places the bottom `sampleH` rows cleanly
            // into `[0 ..< sampleH]`, where `y = sampleH - 1` is the exact bottom row!
            image.draw(in: CGRect(
                x: 0,
                y: CGFloat(sampleH - scaledTotalH),
                width: CGFloat(outW),
                height: CGFloat(scaledTotalH)
            ))
        }
        guard let sliceCG = bottomSliceImage.cgImage else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var srcBuf = [UInt8](repeating: 0, count: outW * sampleH * 4)
        let drewSource = srcBuf.withUnsafeMutableBytes { rawPtr -> Bool in
            guard let base = rawPtr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: outW,
                      height: sampleH,
                      bitsPerComponent: 8,
                      bytesPerRow: outW * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.draw(sliceCG, in: CGRect(x: 0, y: 0, width: outW, height: sampleH))
            return true
        }
        guard drewSource else { return nil }

        // Precompute 5x5 Gaussian kernel weights `exp(-0.65 * (dx^2 + dy^2))` matching `artwork_reflection.frag`.
        var kernel = [(dx: Int, dy: Int, w: Double)]()
        kernel.reserveCapacity(25)
        for ky in -2...2 {
            for kx in -2...2 {
                let w = exp(-0.65 * Double(kx * kx + ky * ky))
                kernel.append((kx, ky, w))
            }
        }

        func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
            let u = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
            return u * u * (3.0 - 2.0 * u)
        }

        var dstBuf = [UInt8](repeating: 0, count: outW * outH * 4)
        let bottomSrcRow = sampleH - 1 // Exact bottom-most row of the artwork in top-down buffer coordinates

        for y in 0..<outH {
            if y < tuckPx {
                // Exact unblurred bottom row (`alpha = 1.0`) tucked behind `container.bottomAnchor`
                let srcRowOffset = bottomSrcRow * outW * 4
                let dstRowOffset = y * outW * 4
                for i in 0..<(outW * 4) {
                    dstBuf[dstRowOffset + i] = srcBuf[srcRowOffset + i]
                }
                continue
            }

            let distPx = Double(y - tuckPx)
            let t = min(max(distPx / Double(visPx - 1), 0.0), 1.0)
            // Exact `1.0 - smoothstep(0.0, 0.96, t)` matching `shaders/artwork_reflection.frag`!
            let opacity = 1.0 - smoothstep(0.0, 0.96, t)
            if opacity <= 0.001 {
                continue
            }

            // Exact mirror depth `uv.y = 1.0 - depth` & `radius = 0.4 + 17.0 * smoothstep(0, 1, t)`
            // matching `shaders/artwork_reflection.frag`!
            let centerSrcY = Double(bottomSrcRow) - distPx
            let radiusPx = 0.4 + 17.0 * smoothstep(0.0, 1.0, t)
            let stepPx = radiusPx * 0.42
            let dstRowOffset = y * outW * 4

            for x in 0..<outW {
                var accR = 0.0
                var accG = 0.0
                var accB = 0.0
                var accA = 0.0
                var wSum = 0.0
                for k in kernel {
                    let sx = min(max(Int((Double(x) + Double(k.dx) * stepPx).rounded()), 0), outW - 1)
                    let sy = min(max(Int((centerSrcY + Double(k.dy) * stepPx).rounded()), 0), bottomSrcRow)
                    let sIdx = (sy * outW + sx) * 4
                    let w = k.w
                    accR += Double(srcBuf[sIdx + 0]) * w
                    accG += Double(srcBuf[sIdx + 1]) * w
                    accB += Double(srcBuf[sIdx + 2]) * w
                    accA += Double(srcBuf[sIdx + 3]) * w
                    wSum += w
                }
                let inv = opacity / wSum
                let dIdx = dstRowOffset + x * 4
                dstBuf[dIdx + 0] = UInt8(min(255.0, max(0.0, (accR * inv).rounded())))
                dstBuf[dIdx + 1] = UInt8(min(255.0, max(0.0, (accG * inv).rounded())))
                dstBuf[dIdx + 2] = UInt8(min(255.0, max(0.0, (accB * inv).rounded())))
                dstBuf[dIdx + 3] = UInt8(min(255.0, max(0.0, (accA * inv).rounded())))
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

    /// Cancels an in-flight network request. Its completion will not be called.
    func cancel(_ token: UUID?) {
        guard let token else { return }
        let (task, observation, sTask): (URLSessionDataTask?, NSKeyValueObservation?, Task<Void, Never>?) = stateLock.withLock {
            activeTokens.remove(token)
            return (
                tasks.removeValue(forKey: token),
                progressObservations.removeValue(forKey: token),
                swiftTasks.removeValue(forKey: token)
            )
        }
        observation?.invalidate()
        task?.cancel()
        sTask?.cancel()
    }

    private func registerActiveToken(_ token: UUID) {
        stateLock.withLock {
            _ = activeTokens.insert(token)
        }
    }

    private func isTokenActive(_ token: UUID) -> Bool {
        stateLock.withLock {
            activeTokens.contains(token)
        }
    }

    private func consumeActiveToken(_ token: UUID) -> Bool {
        stateLock.withLock {
            activeTokens.remove(token) != nil
        }
    }

    private func removeSwiftTaskAndCheckActive(_ token: UUID) -> Bool {
        stateLock.withLock {
            swiftTasks.removeValue(forKey: token)
            return activeTokens.contains(token)
        }
    }

    private func storeSwiftTask(_ task: Task<Void, Never>, for token: UUID) {
        let shouldCancel = stateLock.withLock { () -> Bool in
            guard activeTokens.contains(token) else { return true }
            swiftTasks[token] = task
            return false
        }
        if shouldCancel {
            task.cancel()
        }
    }

    /// Detaches URLSession task/progress state while keeping `token` in `activeTokens`
    /// so post-download off-main-thread decoding can still observe `cancel(_:)`.
    private func detachURLSessionTaskIfActive(_ token: UUID) -> Bool {
        let (observation, isActive): (NSKeyValueObservation?, Bool) = stateLock.withLock {
            tasks.removeValue(forKey: token)
            let obs = progressObservations.removeValue(forKey: token)
            return (obs, activeTokens.contains(token))
        }
        observation?.invalidate()
        return isActive
    }

    private func storeURLSessionTaskIfActive(
        _ task: URLSessionDataTask,
        observation: NSKeyValueObservation?,
        for token: UUID
    ) -> Bool {
        stateLock.withLock {
            guard activeTokens.contains(token) else { return false }
            tasks[token] = task
            if let observation {
                progressObservations[token] = observation
            }
            return true
        }
    }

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
               let downsampled = downsampleImageSource(source, maxPixelBucket: bucket) {
                return downsampled
            }
        }
        return UIImage(contentsOfFile: resolvedPath)
    }

    private func decodedImage(from data: Data, maxPixelBucket: Int?) -> UIImage? {
        if let bucket = maxPixelBucket {
            let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary),
               let downsampled = downsampleImageSource(source, maxPixelBucket: bucket) {
                return downsampled
            }
        }
        return UIImage(data: data)
    }

    /// True ImageIO downsampling: decodes 4000x3000 JPEGs/PNGs directly into a
    /// bounded thumbnail without ever allocating the full 48MB uncompressed bitmap.
    /// Returns `nil` when the source is already <= `maxPixelBucket` so callers fall
    /// back to native decode without upscaling.
    private func downsampleImageSource(_ source: CGImageSource, maxPixelBucket: Int) -> UIImage? {
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let pxW = props[kCGImagePropertyPixelWidth] as? Int,
           let pxH = props[kCGImagePropertyPixelHeight] as? Int,
           max(pxW, pxH) <= maxPixelBucket {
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
