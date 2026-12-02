import CoreImage
import Flutter
import UIKit

struct ArtworkCardItem: Codable, Hashable {
    let id: Int
    let title: String
    let authorName: String
    let authorId: Int
    let imagePath: String?
    let imageUrl: String?
    let width: Int
    let height: Int
    let pageCount: Int
    let isBookmarked: Bool
    let isAI: Bool
    let isUgoira: Bool
    let isMuted: Bool
    /// Whether the artwork is NSFW. Optional so older payloads keep decoding.
    let isNsfw: Bool?
    let tags: [String]

    var nsfw: Bool { isNsfw ?? false }
}

struct SpotlightItem: Codable, Hashable {
    let id: Int
    let title: String
    let pureTitle: String?
    let publishDate: String?
    let category: String?
    let subcategoryLabel: String?
    let thumbnailPath: String?
    let thumbnailUrl: String?
    let articleUrl: String

    init(
        id: Int,
        title: String,
        pureTitle: String? = nil,
        publishDate: String? = nil,
        category: String? = nil,
        subcategoryLabel: String? = nil,
        thumbnailPath: String?,
        thumbnailUrl: String?,
        articleUrl: String
    ) {
        self.id = id
        self.title = title
        self.pureTitle = pureTitle
        self.publishDate = publishDate
        self.category = category
        self.subcategoryLabel = subcategoryLabel
        self.thumbnailPath = thumbnailPath
        self.thumbnailUrl = thumbnailUrl
        self.articleUrl = articleUrl
    }

    /// Parses Pixivision's raw `title` + `pureTitle` into a clean `(headline, subtitle)`
    /// pair with all connecting dashes (`-`, `—`, `–`, `―`, `〜`, `~`, `|`) and
    /// surrounding spaces stripped.
    ///
    /// Example:
    /// - `title`: `"小心大灰狼！ - 小红帽插画特辑 -"`
    /// - `pureTitle`: `"小红帽插画特辑"`
    /// → `headline = "小心大灰狼！"`, `subtitle = "小红帽插画特辑"`
    var parsedTitles: (headline: String, subtitle: String?) {
        let connectorSet = CharacterSet.whitespacesAndNewlines.union(
            CharacterSet(charactersIn: "-—–―~〜|｜·•:：")
        )
        func clean(_ raw: String) -> String {
            raw.trimmingCharacters(in: connectorSet)
        }

        let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPure = (pureTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPure = clean(rawPure)

        if !cleanPure.isEmpty, !rawTitle.isEmpty, rawTitle != rawPure {
            if let range = rawTitle.range(of: cleanPure) {
                let prefix = clean(String(rawTitle[..<range.lowerBound]))
                let suffix = clean(String(rawTitle[range.upperBound...]))
                if !prefix.isEmpty {
                    return (prefix, cleanPure)
                } else if !suffix.isEmpty {
                    return (cleanPure, suffix)
                }
            }
        }

        // Fallback: split on ` - ` or ` — ` or ` – `
        let separators = [" - ", " — ", " – ", " ― ", "- "]
        for sep in separators where rawTitle.contains(sep) {
            let parts = rawTitle
                .components(separatedBy: sep)
                .map { clean($0) }
                .filter { !$0.isEmpty }
            if parts.count >= 2 {
                return (parts[0], parts[1])
            } else if let first = parts.first {
                return (first, nil)
            }
        }

        let single = clean(rawTitle.isEmpty ? rawPure : rawTitle)
        return (single.isEmpty ? "Pixivision #\(id)" : single, nil)
    }
}

struct RecommendedUserItem: Codable, Hashable {
    let id: Int
    let name: String
    let avatarPath: String?
    let avatarUrl: String?
}

struct TrendTagItem: Codable, Hashable {
    let tag: String
    let translatedName: String?
    let imagePath: String?
    let imageUrl: String?
}

struct FeedDisplayConfig: Codable, Hashable {
    let columns: Int
    let pureImageMode: Bool
    let showAIBadge: Bool
    /// NSFW display mode: `"show"`, `"mask"` or `"replace"`. Optional so
    /// payloads from older Flutter builds keep decoding.
    let nsfwMode: String?

    init(columns: Int, pureImageMode: Bool, showAIBadge: Bool, nsfwMode: String? = nil) {
        self.columns = columns
        self.pureImageMode = pureImageMode
        self.showAIBadge = showAIBadge
        self.nsfwMode = nsfwMode
    }

    var effectiveNsfwMode: String { nsfwMode ?? "mask" }
}

/// Lightweight local JSON disk cache for native feed tabs (`HomeFeedViewController`,
/// `RankingViewController`, `SearchViewController`) so launching the app or switching
/// tabs hydrates frame 0 synchronously in <2ms (zero 1–2s white/blank screen) and
/// smoothly crossfades when fresh network data arrives!
enum NativeFeedDiskCache {
    private static func currentModePrefix() -> String {
        let isDemo = UserDefaults.standard.bool(forKey: "flutter.demo_mode_enabled")
        return isDemo ? "demo" : "live"
    }

    private static func cacheURL(for slot: String) -> URL? {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return nil
        }
        let filename = "pixez_native_feed_v2_\(currentModePrefix())_\(slot).json"
        return dir.appendingPathComponent(filename, isDirectory: false)
    }

    static func loadData(slot: String) -> Data? {
        guard let url = cacheURL(for: slot) else { return nil }
        return try? Data(contentsOf: url)
    }

    static func saveJSONObject(_ object: Any, slot: String) {
        guard let url = cacheURL(for: slot),
              JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object) else {
            return
        }
        DispatchQueue.global(qos: .utility).async {
            try? data.write(to: url, options: [.atomic])
        }
    }
}

extension UIImageView {
    /// Applies a loaded artwork image with a reliable GPU opacity fade-in (`0.22s`)
    /// when transitioning from empty, or a smooth cross-dissolve when upgrading
    /// from a lower-resolution preview.
    func setArtworkImage(_ newImage: UIImage?, animated: Bool, duration: TimeInterval = 0.22) {
        guard let newImage else {
            self.image = nil
            self.alpha = 1
            return
        }
        guard animated && !UIAccessibility.isReduceMotionEnabled else {
            self.image = newImage
            self.alpha = 1
            return
        }
        if self.image == nil || self.alpha < 0.05 {
            self.alpha = 0
            self.image = newImage
            UIView.animate(
                withDuration: duration,
                delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                self.alpha = 1
            }
        } else if self.image !== newImage {
            if self.window != nil && self.bounds.width > 1 && self.bounds.height > 1 {
                // Lightweight CoreAnimation fade executed in the render server so upgrading
                // an image mid-scroll never forces a synchronous main-thread UIView snapshot.
                let fade = CATransition()
                fade.type = .fade
                fade.duration = duration
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.isRemovedOnCompletion = true
                self.layer.add(fade, forKey: "pixez.artworkCrossfade")
                self.image = newImage
                self.alpha = 1
            } else {
                self.image = newImage
                self.alpha = 1
            }
        }
    }
}

/// Lightweight image cache used by the native waterfall feed and detail screens.
///
/// Local Flutter assets and absolute file paths are preferred. Network images
/// are fetched only when no local representation is available and can be
/// cancelled through the returned token when a cell is reused.
final class NativeArtworkImageLoader {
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
    private var activeTokens = Set<UUID>()
    private var imageChannel: FlutterMethodChannel?

    private init() {
        cache.countLimit = 300
        blurCache.countLimit = 150
        footerGlowCache.countLimit = 260
        edgeReflectionCache.countLimit = 80
        ambientBackdropCache.countLimit = 48
        paletteCache.countLimit = 160
    }

    func configure(messenger: FlutterBinaryMessenger) {
        if imageChannel == nil {
            imageChannel = FlutterMethodChannel(name: "pixez/artworkDetail", binaryMessenger: messenger)
        }
    }

    /// Returns an already loaded image synchronously without starting a request.
    func cachedImage(path: String?, url: String?, blurred: Bool = false) -> UIImage? {
        let key = cacheKey(path: path, url: url)
        return blurred ? blurCache.object(forKey: key) : cache.object(forKey: key)
    }

    /// Returns an in-memory cached image or decodes a local file/asset synchronously once
    /// (used by Flutter zoom-transition anchors so frame 0 renders the exact artwork immediately).
    func cachedOrLocalImage(path: String?, url: String?, blurred: Bool = false) -> UIImage? {
        let key = cacheKey(path: path, url: url)
        if blurred {
            if let existingBlur = blurCache.object(forKey: key) {
                return existingBlur
            }
            if let base = cache.object(forKey: key) ?? ((path != nil && !path!.isEmpty) ? localImage(at: path!) : nil) {
                cache.setObject(base, forKey: key)
                if let rendered = makeGaussianBlur(from: base) {
                    blurCache.setObject(rendered, forKey: key)
                    return rendered
                }
                return base
            }
            return nil
        }
        if let existing = cache.object(forKey: key) {
            return existing
        }
        guard let path, !path.isEmpty, let decoded = localImage(at: path) else {
            return nil
        }
        cache.setObject(decoded, forKey: key)
        return decoded
    }

    func cachedFooterGlow(path: String?, url: String?) -> UIImage? {
        footerGlowCache.object(forKey: cacheKey(path: path, url: url))
    }

    @discardableResult
    func loadImage(
        for item: ArtworkCardItem,
        blurred: Bool = false,
        priority: Bool = false,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        loadImage(
            path: item.imagePath,
            url: item.imageUrl,
            blurred: blurred,
            priority: priority,
            completion: completion
        )
    }

    /// Loads `path` when possible, otherwise fetches `url`. The completion is
    /// always delivered on the main queue. The returned token identifies the
    /// in-flight network task, if any, and is safe to pass to `cancel(_:)`.
    @discardableResult
    func loadImage(
        path: String?,
        url: String?,
        blurred: Bool = false,
        priority: Bool = false,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        let key = cacheKey(path: path, url: url)
        if blurred, let cachedBlur = blurCache.object(forKey: key) {
            DispatchQueue.main.async { completion(cachedBlur) }
            return nil
        }
        if let cached = cache.object(forKey: key) {
            if blurred {
                deliverBlurred(cached, forKey: key, priority: priority, completion: completion)
            } else {
                DispatchQueue.main.async { completion(cached) }
            }
            return nil
        }

        if let localPath = path, !localPath.isEmpty {
            let token = UUID()
            stateLock.lock()
            activeTokens.insert(token)
            stateLock.unlock()

            let decodeQueue = priority ? highPriorityDecodeQueue : blurQueue
            decodeQueue.async { [weak self] in
                guard let self else { return }
                self.decodeLimiter.wait()
                defer { self.decodeLimiter.signal() }

                self.stateLock.lock()
                let stillActive = self.activeTokens.contains(token)
                self.stateLock.unlock()
                guard stillActive else { return }

                guard let decoded = self.localImage(at: localPath) else {
                    self.stateLock.lock()
                    let valid = self.activeTokens.remove(token) != nil
                    self.stateLock.unlock()
                    if valid {
                        DispatchQueue.main.async { completion(nil) }
                    }
                    return
                }
                let prepared = decoded.preparingForDisplay() ?? decoded
                self.cache.setObject(prepared, forKey: key)
                self.stateLock.lock()
                let valid = self.activeTokens.remove(token) != nil
                self.stateLock.unlock()
                guard valid else { return }

                if blurred {
                    self.deliverBlurred(prepared, forKey: key, priority: priority, completion: completion)
                } else {
                    DispatchQueue.main.async { completion(prepared) }
                }
            }
            return token
        }

        guard let urlString = url, !urlString.isEmpty, let remoteURL = URL(string: urlString) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }

        let token = UUID()
        stateLock.lock()
        activeTokens.insert(token)
        stateLock.unlock()

        let decodeQueue = priority ? highPriorityDecodeQueue : blurQueue

        // Prefer Flutter's rhttp-backed `pixivCacheManager` so SNI bypass,
        // mirror hosts (`pictureSource`), and disk cache match Flutter 100%.
        if let channel = imageChannel {
            let invokeBlock = { [weak self] in
                guard let self else { return }
                channel.invokeMethod("resolveImage", arguments: urlString) { [weak self] raw in
                    guard let self else { return }
                    self.stateLock.lock()
                    let stillActive = self.activeTokens.contains(token)
                    self.stateLock.unlock()
                    guard stillActive else { return }

                    if let resolvedPath = raw as? String, !resolvedPath.isEmpty {
                        decodeQueue.async { [weak self] in
                            guard let self else { return }
                            self.decodeLimiter.wait()
                            defer { self.decodeLimiter.signal() }

                            self.stateLock.lock()
                            let stillRunning = self.activeTokens.contains(token)
                            self.stateLock.unlock()
                            guard stillRunning else { return }

                            if let decoded = self.localImage(at: resolvedPath) {
                                let image = decoded.preparingForDisplay() ?? decoded
                                self.stateLock.lock()
                                let valid = self.activeTokens.remove(token) != nil
                                self.stateLock.unlock()
                                guard valid else { return }

                                self.cache.setObject(image, forKey: key)
                                if blurred {
                                    self.deliverBlurred(image, forKey: key, priority: priority, completion: completion)
                                } else {
                                    DispatchQueue.main.async { completion(image) }
                                }
                            } else {
                                self.fallbackURLSessionLoad(
                                    remoteURL: remoteURL,
                                    token: token,
                                    key: key,
                                    blurred: blurred,
                                    priority: priority,
                                    completion: completion
                                )
                            }
                        }
                    } else {
                        self.fallbackURLSessionLoad(
                            remoteURL: remoteURL,
                            token: token,
                            key: key,
                            blurred: blurred,
                            priority: priority,
                            completion: completion
                        )
                    }
                }
            }
            if Thread.isMainThread {
                invokeBlock()
            } else {
                DispatchQueue.main.async(execute: invokeBlock)
            }
            return token
        }

        fallbackURLSessionLoad(
            remoteURL: remoteURL,
            token: token,
            key: key,
            blurred: blurred,
            priority: priority,
            completion: completion
        )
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
        let key = cacheKey(path: path, url: url)
        if let cached = footerGlowCache.object(forKey: key) {
            completion(cached)
            return
        }
        blurQueue.async { [weak self] in
            guard let self else { return }
            let rendered = self.makeAmbientFooterGlow(from: source)
            if let rendered {
                self.footerGlowCache.setObject(rendered, forKey: key)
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
        let key = ("pal:" + cacheIdentifier) as NSString
        if let cached = paletteCache.object(forKey: key) {
            completion(cached.palette)
            return
        }
        effectQueue.async { [weak self] in
            guard let self else { return }
            let extracted = ArtworkDynamicPalette.extract(from: source)
            self.paletteCache.setObject(PaletteBox(extracted), forKey: key)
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
        let key = ("edge:" + cacheIdentifier) as NSString
        if let cached = edgeReflectionCache.object(forKey: key) {
            completion(cached)
            return
        }
        effectQueue.async { [weak self] in
            guard let self else { return }
            let rendered = self.makeBottomEdgeReflection(from: source)
            if let rendered {
                self.edgeReflectionCache.setObject(rendered, forKey: key)
            }
            DispatchQueue.main.async { completion(rendered) }
        }
    }

    private func fallbackURLSessionLoad(
        remoteURL: URL,
        token: UUID,
        key: NSString,
        blurred: Bool,
        priority: Bool,
        completion: @escaping (UIImage?) -> Void
    ) {
        var request = URLRequest(url: remoteURL)
        request.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
        request.cachePolicy = .returnCacheDataElseLoad

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self else { return }
            self.stateLock.lock()
            self.tasks.removeValue(forKey: token)
            let isCurrent = self.activeTokens.remove(token) != nil
            self.stateLock.unlock()
            guard isCurrent else { return }

            guard let data else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let decodeQueue = priority ? self.highPriorityDecodeQueue : self.blurQueue
            decodeQueue.async { [weak self] in
                guard let self else { return }
                self.decodeLimiter.wait()
                defer { self.decodeLimiter.signal() }
                guard let decoded = UIImage(data: data) else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                let image = decoded.preparingForDisplay() ?? decoded
                self.cache.setObject(image, forKey: key)
                if blurred {
                    self.deliverBlurred(image, forKey: key, priority: priority, completion: completion)
                } else {
                    DispatchQueue.main.async { completion(image) }
                }
            }
        }
        task.priority = priority ? URLSessionTask.highPriority : URLSessionTask.defaultPriority

        stateLock.lock()
        if activeTokens.contains(token) {
            tasks[token] = task
            stateLock.unlock()
            task.resume()
        } else {
            stateLock.unlock()
        }
    }

    private func deliverBlurred(
        _ source: UIImage,
        forKey key: NSString,
        priority: Bool,
        completion: @escaping (UIImage?) -> Void
    ) {
        let queue = priority ? highPriorityDecodeQueue : blurQueue
        queue.async { [weak self] in
            guard let self else { return }
            let result = self.makeGaussianBlur(from: source) ?? source
            self.blurCache.setObject(result, forKey: key)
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
        let key = ("amb:" + cacheIdentifier) as NSString
        if let cached = ambientBackdropCache.object(forKey: key) {
            completion(cached)
            return
        }
        effectQueue.async { [weak self] in
            guard let self else { return }
            let rendered = self.makeAmbientBackdropGlow(from: source)
            if let rendered {
                self.ambientBackdropCache.setObject(rendered, forKey: key)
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
        stateLock.lock()
        activeTokens.remove(token)
        let task = tasks.removeValue(forKey: token)
        stateLock.unlock()
        task?.cancel()
    }

    private func cacheKey(path: String?, url: String?) -> NSString {
        if let path, !path.isEmpty {
            return ("path:" + path) as NSString
        }
        return ("url:" + (url ?? "")) as NSString
    }

    private func localImage(at path: String?) -> UIImage? {
        guard let path, !path.isEmpty else { return nil }
        if path.hasPrefix("assets/") {
            let key = FlutterDartProject.lookupKey(forAsset: path)
            guard let resource = Bundle.main.path(forResource: key, ofType: nil) else { return nil }
            return UIImage(contentsOfFile: resource)
        }
        return UIImage(contentsOfFile: path)
    }
}
