import Foundation
import PixAPCore

// MARK: - Silent Local Bookmark Tag Indexing (3.0)

extension NativeCoreService {
    /// Silently indexes a bookmarked artwork's JP + translated tags into `LocalBookmarkTagIndexStore`
    /// so「使用标签筛选收藏」works instantaneously on locally browsed/bookmarked works.
    func silentlyIndexBookmarkedArtworkTags(workId: Int, tags: [PixivTag], isBookmarked: Bool) {
        guard workId > 0, isBookmarked else { return }
        let scope = runtime.auth.activeScopeSnapshot
        let acctKey = "\(scope.isDemoMode ? "demo" : "live"):\(scope.userId ?? "guest")"
        let inputs = tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
        guard !inputs.isEmpty else { return }
        try? runtime.bookmarkTagIndexStore.indexWorkTags(
            accountKey: acctKey,
            mediaType: .illustManga,
            workId: workId,
            tags: inputs
        )
    }

    func silentlyRemoveBookmarkIndex(workId: Int) {
        guard workId > 0 else { return }
        let scope = runtime.auth.activeScopeSnapshot
        let acctKey = "\(scope.isDemoMode ? "demo" : "live"):\(scope.userId ?? "guest")"
        try? runtime.bookmarkTagIndexStore.removeWork(
            accountKey: acctKey,
            mediaType: .illustManga,
            workId: workId
        )
    }
}
