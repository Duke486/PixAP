import Foundation

// MARK: - Feed Artist Cache & Ordering Store

// 用户决策：3.0 动态页顶部画师头像条区分「插画·漫画」与「小说」两流，按谁的作品在下方动态列表最新来排序；
// 若当前列表尚未出现该画师则往后放，并通过缓存关注列表/历史动态画师兜底防止单人刷屏导致头像条空洞；
// iPhone / iPad / macOS 分别配置不同头像展示上限。

public enum FeedAvatarMediaKind: String, Codable, CaseIterable, Sendable {
    case illustManga = "illust_manga"
    case novel = "novel"
}

public struct CachedFeedArtist: Codable, Equatable, Sendable, Identifiable {
    public var id: Int { userId }
    public let userId: Int
    public let name: String
    public let account: String
    public let avatarURL: String
    public let lastSeenAtMs: Int64

    public init(
        userId: Int,
        name: String,
        account: String = "",
        avatarURL: String,
        lastSeenAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.userId = userId
        self.name = name
        self.account = account
        self.avatarURL = avatarURL
        self.lastSeenAtMs = lastSeenAtMs
    }
}

public final class FeedArtistCacheStore: @unchecked Sendable {
    public static let shared = FeedArtistCacheStore()

    public static let phoneAvatarLimit = 10
    public static let padAvatarLimit = 16
    public static let macAvatarLimit = 20

    private struct PersistedBucket: Codable {
        var historicalFeedArtists: [CachedFeedArtist]
        var cachedFollowingArtists: [CachedFeedArtist]
    }

    private let lock = NSLock()
    private let writeQueue = DispatchQueue(label: "pixap.feed.artist.cache", qos: .utility)
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let maxStoredPerBucket: Int

    private var memoryCache: [String: PersistedBucket] = [:]
    private var writeVersionByKey: [String: UInt64] = [:]

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "pixap.feed_artist_cache_v1.",
        maxStoredPerBucket: Int = 60
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
        self.maxStoredPerBucket = max(10, maxStoredPerBucket)
    }

    private func bucketKey(scopeKey: String, media: FeedAvatarMediaKind) -> String {
        "\(scopeKey).\(media.rawValue)"
    }

    private func defaultsKey(for bucketKey: String) -> String {
        "\(keyPrefix)\(bucketKey)"
    }

    private func loadBucketLocked(for bucketKey: String) -> PersistedBucket {
        if let cached = memoryCache[bucketKey] {
            return cached
        }
        if let data = defaults.data(forKey: defaultsKey(for: bucketKey)),
           let decoded = try? JSONDecoder().decode(PersistedBucket.self, from: data) {
            memoryCache[bucketKey] = decoded
            return decoded
        }
        let empty = PersistedBucket(historicalFeedArtists: [], cachedFollowingArtists: [])
        memoryCache[bucketKey] = empty
        return empty
    }

    private func scheduleFlushLocked(bucket: PersistedBucket, bucketKey: String) {
        let nextVersion = (writeVersionByKey[bucketKey] ?? 0) &+ 1
        writeVersionByKey[bucketKey] = nextVersion
        let storageKey = defaultsKey(for: bucketKey)
        writeQueue.async { [weak self] in
            guard let self else { return }
            let encoded = try? JSONEncoder().encode(bucket)
            self.lock.withLock {
                guard self.writeVersionByKey[bucketKey] == nextVersion else { return }
                if let encoded {
                    self.defaults.set(encoded, forKey: storageKey)
                }
            }
        }
    }

    /// Records the newest observed artists from a live feed page (newest-first) into the historical feed cache.
    public func recordFeedArtists(
        _ artists: [CachedFeedArtist],
        scopeKey: String,
        media: FeedAvatarMediaKind
    ) {
        guard !scopeKey.isEmpty, !artists.isEmpty else { return }
        let key = bucketKey(scopeKey: scopeKey, media: media)
        lock.withLock {
            var bucket = loadBucketLocked(for: key)
            var merged: [CachedFeedArtist] = []
            var seen = Set<Int>()
            for artist in artists where artist.userId > 0 {
                if seen.insert(artist.userId).inserted {
                    merged.append(artist)
                }
            }
            for old in bucket.historicalFeedArtists where old.userId > 0 {
                if seen.insert(old.userId).inserted {
                    merged.append(old)
                }
            }
            if merged.count > maxStoredPerBucket {
                merged = Array(merged.prefix(maxStoredPerBucket))
            }
            bucket.historicalFeedArtists = merged
            memoryCache[key] = bucket
            scheduleFlushLocked(bucket: bucket, bucketKey: key)
        }
    }

    /// Updates the cached following artists list used as fallback when feed page 1 is dominated by few authors.
    public func recordFollowingArtists(
        _ artists: [CachedFeedArtist],
        scopeKey: String
    ) {
        guard !scopeKey.isEmpty else { return }
        var deduped: [CachedFeedArtist] = []
        var seen = Set<Int>()
        for a in artists where a.userId > 0 {
            if seen.insert(a.userId).inserted {
                deduped.append(a)
            }
        }
        if deduped.count > maxStoredPerBucket {
            deduped = Array(deduped.prefix(maxStoredPerBucket))
        }
        lock.withLock {
            for media in FeedAvatarMediaKind.allCases {
                let key = bucketKey(scopeKey: scopeKey, media: media)
                var bucket = loadBucketLocked(for: key)
                bucket.cachedFollowingArtists = deduped
                memoryCache[key] = bucket
                scheduleFlushLocked(bucket: bucket, bucketKey: key)
            }
        }
    }

    /// Removes a specific unfollowed artist from both feed and following caches immediately.
    public func removeArtist(userId: Int, scopeKey: String) {
        guard userId > 0, !scopeKey.isEmpty else { return }
        lock.withLock {
            for media in FeedAvatarMediaKind.allCases {
                let key = bucketKey(scopeKey: scopeKey, media: media)
                var bucket = loadBucketLocked(for: key)
                bucket.historicalFeedArtists.removeAll { $0.userId == userId }
                bucket.cachedFollowingArtists.removeAll { $0.userId == userId }
                memoryCache[key] = bucket
                scheduleFlushLocked(bucket: bucket, bucketKey: key)
            }
        }
    }

    public func clear(scopeKey: String) {
        guard !scopeKey.isEmpty else { return }
        lock.withLock {
            for media in FeedAvatarMediaKind.allCases {
                let key = bucketKey(scopeKey: scopeKey, media: media)
                writeVersionByKey[key] = (writeVersionByKey[key] ?? 0) &+ 1
                memoryCache.removeValue(forKey: key)
                defaults.removeObject(forKey: defaultsKey(for: key))
            }
        }
    }

    /// Computes the ordered avatar list for a feed tab:
    /// 1. Artists appearing in `liveFeedArtists` ordered strictly by their newest work in the current feed;
    /// 2. Historical feed artists not yet seen in the current page (prevents single-author flood starvation);
    /// 3. Cached following artists not yet seen in the feed;
    /// 4. Clamped to `limit`.
    public func resolvedAvatars(
        liveFeedArtists: [CachedFeedArtist],
        scopeKey: String,
        media: FeedAvatarMediaKind,
        limit: Int
    ) -> [CachedFeedArtist] {
        guard limit > 0 else { return [] }
        let key = bucketKey(scopeKey: scopeKey, media: media)
        let bucket = lock.withLock { loadBucketLocked(for: key) }
        return Self.orderAvatars(
            liveFeedArtists: liveFeedArtists,
            historicalFeedArtists: bucket.historicalFeedArtists,
            cachedFollowingArtists: bucket.cachedFollowingArtists,
            limit: limit
        )
    }

    /// Pure deterministic ordering function shared across iPhone, iPad, and Native macOS.
    public static func orderAvatars(
        liveFeedArtists: [CachedFeedArtist],
        historicalFeedArtists: [CachedFeedArtist],
        cachedFollowingArtists: [CachedFeedArtist],
        limit: Int
    ) -> [CachedFeedArtist] {
        guard limit > 0 else { return [] }
        var result: [CachedFeedArtist] = []
        var seen = Set<Int>()

        func appendUnique(_ list: [CachedFeedArtist]) {
            for item in list where item.userId > 0 {
                if seen.insert(item.userId).inserted {
                    result.append(item)
                    if result.count >= limit { return }
                }
            }
        }

        appendUnique(liveFeedArtists)
        if result.count < limit { appendUnique(historicalFeedArtists) }
        if result.count < limit { appendUnique(cachedFollowingArtists) }
        return result
    }
}
