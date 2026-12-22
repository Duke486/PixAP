import Foundation
import PixAPCore

// MARK: - Silent Local Bookmark Tag Indexing & Manga Continue Reading Sync (3.0)

extension NativeCoreService {
    static func bookmarkAccountKey(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> String {
        "\(scope.isDemoMode ? "demo" : "live"):\(scope.userId ?? "guest")"
    }

    private func verifyBookmarkIndexScope(
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        runtime rt: PixAPRuntime
    ) -> Bool {
        guard rt === PixAPRuntime.shared else { return false }
        let live = rt.auth.activeScopeSnapshot
        return live.accountStoreReadable
            && live.matchesActiveSession(expectedScope)
            && rt.isDemoMode == expectedScope.isDemoMode
    }

    /// Silently indexes a bookmarked artwork's JP + translated tags into `LocalBookmarkTagIndexStore`
    /// strictly bound to the captured `(runtime, expectedScope)` so cross-account contamination is impossible.
    func silentlyIndexBookmarkedArtworkTags(
        workId: Int,
        tags: [PixivTag],
        isBookmarked: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        runtime rt: PixAPRuntime? = nil
    ) {
        let targetRuntime = rt ?? self.runtime
        let scope = expectedScope ?? targetRuntime.auth.activeScopeSnapshot
        guard workId > 0, isBookmarked, verifyBookmarkIndexScope(expectedScope: scope, runtime: targetRuntime) else {
            return
        }
        let inputs = tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
        guard !inputs.isEmpty else { return }
        try? targetRuntime.bookmarkTagIndexStore.indexWorkTags(
            accountKey: Self.bookmarkAccountKey(for: scope),
            mediaType: .illustManga,
            workId: workId,
            tags: inputs
        )
    }

    func silentlyRemoveBookmarkIndex(
        workId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        runtime rt: PixAPRuntime? = nil
    ) {
        let targetRuntime = rt ?? self.runtime
        let scope = expectedScope ?? targetRuntime.auth.activeScopeSnapshot
        guard workId > 0, verifyBookmarkIndexScope(expectedScope: scope, runtime: targetRuntime) else { return }
        try? targetRuntime.bookmarkTagIndexStore.removeWork(
            accountKey: Self.bookmarkAccountKey(for: scope),
            mediaType: .illustManga,
            workId: workId
        )
    }

    func silentlyIndexBookmarkedNovelTags(
        novelId: Int,
        tags: [PixivTag],
        isBookmarked: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        runtime rt: PixAPRuntime? = nil
    ) {
        let targetRuntime = rt ?? self.runtime
        let scope = expectedScope ?? targetRuntime.auth.activeScopeSnapshot
        guard novelId > 0, isBookmarked, verifyBookmarkIndexScope(expectedScope: scope, runtime: targetRuntime) else {
            return
        }
        let inputs = tags.map { BookmarkTagInput(jp: $0.name, translated: $0.translatedName) }
        guard !inputs.isEmpty else { return }
        try? targetRuntime.bookmarkTagIndexStore.indexWorkTags(
            accountKey: Self.bookmarkAccountKey(for: scope),
            mediaType: .novel,
            workId: novelId,
            tags: inputs
        )
    }

    func silentlyRemoveNovelBookmarkIndex(
        novelId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        runtime rt: PixAPRuntime? = nil
    ) {
        let targetRuntime = rt ?? self.runtime
        let scope = expectedScope ?? targetRuntime.auth.activeScopeSnapshot
        guard novelId > 0, verifyBookmarkIndexScope(expectedScope: scope, runtime: targetRuntime) else { return }
        try? targetRuntime.bookmarkTagIndexStore.removeWork(
            accountKey: Self.bookmarkAccountKey(for: scope),
            mediaType: .novel,
            workId: novelId
        )
    }

    func silentlySyncBookmarkTagIndexAfterToggle(
        workId: Int,
        bookmarked: Bool,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        runtime rt: PixAPRuntime
    ) async {
        guard verifyBookmarkIndexScope(expectedScope: expectedScope, runtime: rt) else { return }
        if bookmarked {
            if let cached = await rt.api.cachedIllust(id: workId) {
                silentlyIndexBookmarkedArtworkTags(
                    workId: workId,
                    tags: cached.tags,
                    isBookmarked: true,
                    expectedScope: expectedScope,
                    runtime: rt
                )
            }
        } else {
            silentlyRemoveBookmarkIndex(
                workId: workId,
                expectedScope: expectedScope,
                runtime: rt
            )
        }
    }

    func removeMangaContinueReading(illustId: Int) {
        let rt = self.runtime
        let scope = rt.auth.activeScopeSnapshot
        rt.mangaContinueReadingStore.remove(illustId: illustId, for: scope)
        NotificationCenter.default.post(name: .pixapMangaContinueReadingDidChange, object: nil)
    }

    func clearMangaContinueReading() {
        let rt = self.runtime
        let scope = rt.auth.activeScopeSnapshot
        rt.mangaContinueReadingStore.clearAll(for: scope)
        NotificationCenter.default.post(name: .pixapMangaContinueReadingDidChange, object: nil)
    }
}

extension Notification.Name {
    static let pixapMangaContinueReadingDidChange = Notification.Name("pixap.mangaContinueReadingDidChange")
}
