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
                UIView.transition(
                    with: self,
                    duration: duration,
                    options: [.transitionCrossDissolve, .allowUserInteraction],
                    animations: { self.image = newImage },
                    completion: nil
                )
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

    private let cache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let footerGlowCache = NSCache<NSString, UIImage>()
    private let edgeReflectionCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let blurQueue = DispatchQueue(label: "pixez.image.blur", qos: .userInitiated, attributes: .concurrent)
    private let highPriorityDecodeQueue = DispatchQueue(label: "pixez.image.high", qos: .userInteractive, attributes: .concurrent)
    private let stateLock = NSLock()
    private var tasks: [UUID: URLSessionDataTask] = [:]
    private var activeTokens = Set<UUID>()
    private var imageChannel: FlutterMethodChannel?

    private init() {
        cache.countLimit = 300
        blurCache.countLimit = 150
        footerGlowCache.countLimit = 260
        edgeReflectionCache.countLimit = 80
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

        if let image = localImage(at: path) {
            let prepared = image.preparingForDisplay() ?? image
            cache.setObject(prepared, forKey: key)
            if blurred {
                deliverBlurred(prepared, forKey: key, priority: priority, completion: completion)
            } else {
                DispatchQueue.main.async { completion(prepared) }
            }
            return nil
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
                            if let decoded = self.localImage(at: resolvedPath) {
                                self.stateLock.lock()
                                let valid = self.activeTokens.remove(token) != nil
                                self.stateLock.unlock()
                                guard valid else { return }

                                let image = decoded.preparingForDisplay() ?? decoded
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
        highPriorityDecodeQueue.async { [weak self] in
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

            guard let data, let decoded = UIImage(data: data) else {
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

    /// Produces a deep, color-preserving Gaussian blur matching Flutter's
    /// `ui.ImageFilter.blur(sigmaX: 15.638, sigmaY: 15.638)` without the
    /// milky grey wash-out of `UIBlurEffect(.systemThinMaterial)`.
    private func makeGaussianBlur(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let maxSide = max(cgImage.width, cgImage.height)
        let targetMax: CGFloat = 380
        let scale = maxSide > Int(targetMax) ? targetMax / CGFloat(maxSide) : 1.0
        var ciImage = CIImage(cgImage: cgImage)
        if scale < 1.0 {
            ciImage = ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let extent = ciImage.extent
        let radius = max(8.0, min(extent.width, extent.height) * 0.0845)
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

    private func makeBottomEdgeReflection(from image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage, cgImage.width > 4, cgImage.height > 8 else { return nil }
        // Sample the bottom 12%, inset by 1px from the raw bottom edge to avoid
        // JPEG block ringing on low-res previews.
        let insetBottom = cgImage.height > 20 ? 1 : 0
        let sampleH = max(6, Int((Double(cgImage.height) * 0.12).rounded()))
        let cropY = max(0, cgImage.height - sampleH - insetBottom)
        let cropRect = CGRect(
            x: 0,
            y: cropY,
            width: cgImage.width,
            height: min(sampleH, cgImage.height - cropY)
        )
        guard let slice = cgImage.cropping(to: cropRect) else { return nil }

        let targetSize = CGSize(width: 240, height: 52)
        var ci = CIImage(cgImage: slice)
        // In CoreImage (bottom-up coords), flipping Y puts the artwork's bottom edge at top in UIKit.
        let sx = targetSize.width / max(1, ci.extent.width)
        let sy = targetSize.height / max(1, ci.extent.height)
        ci = ci.transformed(by: CGAffineTransform(scaleX: sx, y: sy))
        let extent = CGRect(origin: .zero, size: targetSize)

        guard let softBlur = CIFilter(name: "CIGaussianBlur"),
              let deepBlur = CIFilter(name: "CIGaussianBlur") else { return nil }
        softBlur.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        softBlur.setValue(3.0, forKey: kCIInputRadiusKey)
        deepBlur.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        deepBlur.setValue(16.0, forKey: kCIInputRadiusKey)

        guard let softOut = softBlur.outputImage?.cropped(to: extent),
              let deepOut = deepBlur.outputImage?.cropped(to: extent),
              let softCG = ciContext.createCGImage(softOut, from: extent),
              let deepCG = ciContext.createCGImage(deepOut, from: extent) else {
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { ctx in
            let cg = ctx.cgContext
            let colorSpace = CGColorSpaceCreateDeviceRGB()

            // Base layer: deep blur flipped vertically so artwork's bottom edge is at y = 0.
            cg.saveGState()
            cg.translateBy(x: 0, y: targetSize.height)
            cg.scaleBy(x: 1, y: -1)
            UIImage(cgImage: deepCG).draw(in: extent)
            cg.restoreGState()

            // Top seam blend: crisp/softly-blurred strip over the top 36% so the
            // boundary with the artwork has zero sudden blur step.
            cg.saveGState()
            let topSub = CGRect(x: 0, y: 0, width: targetSize.width, height: targetSize.height * 0.42)
            cg.clip(to: topSub)
            if let topMask = CGGradient(
                colorsSpace: colorSpace,
                colors: [UIColor.white.cgColor, UIColor.clear.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                // Render softCG into a transparency layer then mask it.
                cg.beginTransparencyLayer(auxiliaryInfo: nil)
                cg.saveGState()
                cg.translateBy(x: 0, y: targetSize.height)
                cg.scaleBy(x: 1, y: -1)
                UIImage(cgImage: softCG).draw(in: extent)
                cg.restoreGState()
                cg.setBlendMode(.destinationIn)
                cg.drawLinearGradient(topMask, start: .zero, end: CGPoint(x: 0, y: topSub.height), options: [])
                cg.endTransparencyLayer()
            }
            cg.restoreGState()

            // Overall vertical opacity ramp: 100% opaque across the 6pt overlap zone
            // at the top so zero sub-pixel seam can ever show through, then smooth
            // cubic-like fade to 0% at the bottom.
            cg.setBlendMode(.destinationIn)
            let fadeColors = [
                UIColor(white: 1, alpha: 1.0).cgColor,
                UIColor(white: 1, alpha: 0.96).cgColor,
                UIColor(white: 1, alpha: 0.52).cgColor,
                UIColor(white: 1, alpha: 0.14).cgColor,
                UIColor(white: 1, alpha: 0.0).cgColor,
            ] as CFArray
            if let fade = CGGradient(
                colorsSpace: colorSpace,
                colors: fadeColors,
                locations: [0.0, 0.13, 0.45, 0.78, 1.0]
            ) {
                cg.drawLinearGradient(
                    fade,
                    start: .zero,
                    end: CGPoint(x: 0, y: targetSize.height),
                    options: [.drawsAfterEndLocation]
                )
            }
        }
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
