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
    private let stateLock = NSLock()
    private var tasks: [UUID: URLSessionDataTask] = [:]

    private init() {
        cache.countLimit = 200
    }

    /// Returns an already loaded image synchronously without starting a request.
    func cachedImage(path: String?, url: String?) -> UIImage? {
        cache.object(forKey: cacheKey(path: path, url: url))
    }

    @discardableResult
    func loadImage(for item: ArtworkCardItem, completion: @escaping (UIImage?) -> Void) -> UUID? {
        loadImage(path: item.imagePath, url: item.imageUrl, completion: completion)
    }

    /// Loads `path` when possible, otherwise fetches `url`. The completion is
    /// always delivered on the main queue. The returned token identifies the
    /// in-flight network task, if any, and is safe to pass to `cancel(_:)`.
    @discardableResult
    func loadImage(path: String?, url: String?, completion: @escaping (UIImage?) -> Void) -> UUID? {
        let key = cacheKey(path: path, url: url)
        if let cached = cache.object(forKey: key) {
            DispatchQueue.main.async { completion(cached) }
            return nil
        }

        if let image = localImage(at: path) {
            cache.setObject(image, forKey: key)
            DispatchQueue.main.async { completion(image) }
            return nil
        }

        guard let urlString = url, !urlString.isEmpty, let remoteURL = URL(string: urlString) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }

        let token = UUID()
        var request = URLRequest(url: remoteURL)
        request.setValue("https://app-api.pixiv.net/", forHTTPHeaderField: "Referer")
        request.cachePolicy = .returnCacheDataElseLoad

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            guard let self else { return }
            self.stateLock.lock()
            let isCurrent = self.tasks.removeValue(forKey: token) != nil
            self.stateLock.unlock()
            guard isCurrent else { return }

            guard let data, let decoded = UIImage(data: data) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let image = decoded.preparingForDisplay() ?? decoded
            self.cache.setObject(image, forKey: key)
            DispatchQueue.main.async { completion(image) }
        }

        stateLock.lock()
        tasks[token] = task
        stateLock.unlock()
        task.resume()
        return token
    }

    /// Cancels an in-flight network request. Its completion will not be called.
    func cancel(_ token: UUID?) {
        guard let token else { return }
        stateLock.lock()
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
