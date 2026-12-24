import Foundation

extension DemoCatalog {
    struct PersistedBookmarkState: Codable {
        var version: Int = 2
        var bookmarkKeys: [String]
        var restrictByKey: [String: String]
        var tagsByKey: [String: [String]]
    }

    static func isFixedNonShuffledDemoId(_ id: Int) -> Bool {
        if id == 9008 || id == 9009 || id == 9050 { return true }
        if Self.mangaCatalog.contains(where: { $0.id == id }) { return true }
        if id >= 2001 && id < 2001 + DemoGalleryCatalog.novels.count { return true }
        if id >= 2101 && id < 2101 + DemoGalleryCatalog.banners.count { return true }
        return false
    }

    func stableBookmarkKey(for id: Int) -> String {
        if Self.isFixedNonShuffledDemoId(id) {
            return "id:\(id)"
        }
        let clampedId = max(1, id)
        let count = max(1, shuffledArtworks.count)
        let art = artwork(for: clampedId - 1)
        let cycle = (clampedId - 1) / count
        return cycle == 0 ? "art:\(art.file)" : "art:\(art.file)#\(cycle)"
    }

    static func resolveIllustId(forStableKey key: String, shuffledArtworks: [DemoGalleryItem]) -> Int? {
        if key.hasPrefix("id:") {
            return Int(key.dropFirst(3))
        }
        guard key.hasPrefix("art:") else { return nil }
        let body = String(key.dropFirst(4))
        let parts = body.split(separator: "#", maxSplits: 1)
        let file = String(parts[0])
        let cycle = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        guard let idx = shuffledArtworks.firstIndex(where: { $0.file == file }) else {
            return nil
        }
        return idx + 1 + max(0, cycle) * max(1, shuffledArtworks.count)
    }

    static func loadResolvedBookmarkState(
        from url: URL?,
        shuffledArtworks: [DemoGalleryItem]
    ) -> (bookmarks: Set<Int>, restrict: [Int: String], tags: [Int: [String]])? {
        guard let saved = loadPersistedBookmarkState(from: url) else { return nil }
        var restoredBookmarks: Set<Int> = []
        for key in saved.bookmarkKeys {
            if let id = resolveIllustId(forStableKey: key, shuffledArtworks: shuffledArtworks) {
                restoredBookmarks.insert(id)
            }
        }
        var restoredRestrict: [Int: String] = [:]
        for (key, value) in saved.restrictByKey {
            if let id = resolveIllustId(forStableKey: key, shuffledArtworks: shuffledArtworks) {
                restoredRestrict[id] = value
            }
        }
        var restoredTags: [Int: [String]] = [:]
        for (key, value) in saved.tagsByKey {
            if let id = resolveIllustId(forStableKey: key, shuffledArtworks: shuffledArtworks) {
                restoredTags[id] = value
            }
        }
        return (restoredBookmarks, restoredRestrict, restoredTags)
    }

    /// Maps a persisted demo history record's `pictureUrl` (e.g. `.../art-17.jpg`) to its current
    /// session slot ID after `shuffledArtworks` is reshuffled on cold launch.
    public func resolvedSessionIllustId(forPictureUrl pictureUrl: String, fallbackId: Int) -> Int {
        if Self.isFixedNonShuffledDemoId(fallbackId) {
            return fallbackId
        }
        let candidateFile: String
        if let url = URL(string: pictureUrl), !url.lastPathComponent.isEmpty {
            candidateFile = url.lastPathComponent
        } else {
            candidateFile = (pictureUrl as NSString).lastPathComponent
        }
        guard let idx = shuffledArtworks.firstIndex(where: { $0.file == candidateFile }) else {
            return fallbackId
        }
        let count = max(1, shuffledArtworks.count)
        let cycle = max(0, fallbackId - 1) / count
        return idx + 1 + cycle * count
    }

    static func loadPersistedBookmarkState(from url: URL?) -> PersistedBookmarkState? {
        guard let url,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(PersistedBookmarkState.self, from: data),
              decoded.version >= 2 else {
            return nil
        }
        return decoded
    }

    func persistBookmarkStateIfConfigured() {
        guard let url = bookmarkPersistenceURL else { return }
        var keys: [String] = []
        keys.reserveCapacity(bookmarks.count)
        for id in bookmarks.sorted() {
            keys.append(stableBookmarkKey(for: id))
        }
        var restrictByKey: [String: String] = [:]
        for (id, value) in bookmarkRestrictByIllust {
            restrictByKey[stableBookmarkKey(for: id)] = value
        }
        var tagsByKey: [String: [String]] = [:]
        for (id, value) in bookmarkTagsByIllust {
            tagsByKey[stableBookmarkKey(for: id)] = value
        }
        let snapshot = PersistedBookmarkState(
            version: 2,
            bookmarkKeys: keys,
            restrictByKey: restrictByKey,
            tagsByKey: tagsByKey
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - DemoCatalog 3.0 Unified Novel & Artist Discovery Fixtures

extension DemoCatalog {
    public func newNovels() -> PixivNovelListResponse {
        PixivNovelListResponse(novels: (101...118).reversed().map { buildNovel(id: $0) }, nextUrl: nil)
    }

    public func myPixivNovels() -> PixivNovelListResponse {
        let items = (101...118).map { buildNovel(id: $0) }.filter { $0.user.id == 1 || $0.user.id == 3 }
        return PixivNovelListResponse(novels: items, nextUrl: nil)
    }
}
