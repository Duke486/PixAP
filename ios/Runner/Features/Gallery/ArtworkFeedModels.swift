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
    let thumbnailPath: String?
    let thumbnailUrl: String?
    let articleUrl: String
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

/// Lightweight image cache used by the native waterfall feed.
///
/// Local Flutter assets and absolute file paths are preferred. Network images
/// are fetched only when no local representation is available and can be
/// cancelled through the returned token when a cell is reused.
final class NativeArtworkImageLoader {
    static let shared = NativeArtworkImageLoader()

    private let cache = NSCache<NSString, UIImage>()
    private let blurCache = NSCache<NSString, UIImage>()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let blurQueue = DispatchQueue(label: "pixez.image.blur", qos: .userInitiated, attributes: .concurrent)
    private let stateLock = NSLock()
    private var tasks: [UUID: URLSessionDataTask] = [:]
    private var activeTokens = Set<UUID>()
    private var imageChannel: FlutterMethodChannel?

    private init() {
        cache.countLimit = 260
        blurCache.countLimit = 140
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

    @discardableResult
    func loadImage(for item: ArtworkCardItem, blurred: Bool = false, completion: @escaping (UIImage?) -> Void) -> UUID? {
        loadImage(path: item.imagePath, url: item.imageUrl, blurred: blurred, completion: completion)
    }

    /// Loads `path` when possible, otherwise fetches `url`. The completion is
    /// always delivered on the main queue. The returned token identifies the
    /// in-flight network task, if any, and is safe to pass to `cancel(_:)`.
    @discardableResult
    func loadImage(path: String?, url: String?, blurred: Bool = false, completion: @escaping (UIImage?) -> Void) -> UUID? {
        let key = cacheKey(path: path, url: url)
        if blurred, let cachedBlur = blurCache.object(forKey: key) {
            DispatchQueue.main.async { completion(cachedBlur) }
            return nil
        }
        if let cached = cache.object(forKey: key) {
            if blurred {
                deliverBlurred(cached, forKey: key, completion: completion)
            } else {
                DispatchQueue.main.async { completion(cached) }
            }
            return nil
        }

        if let image = localImage(at: path) {
            let prepared = image.preparingForDisplay() ?? image
            cache.setObject(prepared, forKey: key)
            if blurred {
                deliverBlurred(prepared, forKey: key, completion: completion)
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

        // Prefer Flutter's rhttp-backed `pixivCacheManager` so SNI bypass,
        // mirror hosts (`pictureSource`), and disk cache match Flutter 100%.
        if let channel = imageChannel {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                channel.invokeMethod("resolveImage", arguments: urlString) { [weak self] raw in
                    guard let self else { return }
                    self.stateLock.lock()
                    let stillActive = self.activeTokens.contains(token)
                    self.stateLock.unlock()
                    guard stillActive else { return }

                    if let resolvedPath = raw as? String, !resolvedPath.isEmpty {
                        self.blurQueue.async { [weak self] in
                            guard let self else { return }
                            if let decoded = self.localImage(at: resolvedPath) {
                                self.stateLock.lock()
                                let valid = self.activeTokens.remove(token) != nil
                                self.stateLock.unlock()
                                guard valid else { return }

                                let image = decoded.preparingForDisplay() ?? decoded
                                self.cache.setObject(image, forKey: key)
                                if blurred {
                                    self.deliverBlurred(image, forKey: key, completion: completion)
                                } else {
                                    DispatchQueue.main.async { completion(image) }
                                }
                            } else {
                                self.fallbackURLSessionLoad(remoteURL: remoteURL, token: token, key: key, blurred: blurred, completion: completion)
                            }
                        }
                    } else {
                        self.fallbackURLSessionLoad(remoteURL: remoteURL, token: token, key: key, blurred: blurred, completion: completion)
                    }
                }
            }
            return token
        }

        fallbackURLSessionLoad(remoteURL: remoteURL, token: token, key: key, blurred: blurred, completion: completion)
        return token
    }

    private func fallbackURLSessionLoad(
        remoteURL: URL,
        token: UUID,
        key: NSString,
        blurred: Bool,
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
                self.deliverBlurred(image, forKey: key, completion: completion)
            } else {
                DispatchQueue.main.async { completion(image) }
            }
        }

        stateLock.lock()
        if activeTokens.contains(token) {
            tasks[token] = task
            stateLock.unlock()
            task.resume()
        } else {
            stateLock.unlock()
        }
    }

    private func deliverBlurred(_ source: UIImage, forKey key: NSString, completion: @escaping (UIImage?) -> Void) {
        blurQueue.async { [weak self] in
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
        // Match Flutter's exact `ui.ImageFilter.blur(sigmaX: 15.638, sigmaY: 15.638)`
        // on a ~185pt wide card (15.638 / 185 = 0.0845 of short edge) so darks,
        // bright highlights, and rich colors remain distinct under the stardust.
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
