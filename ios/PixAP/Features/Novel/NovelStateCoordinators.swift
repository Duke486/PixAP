import SwiftUI
import UIKit
import PixAPCore

private func novelCoordL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelCoordL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    let format = novelCoordL10n(key, fallback: fallback)
    return String(format: format, locale: Locale.current, arguments: args)
}

extension Notification.Name {
    static let pixapNovelBookmarkDidChange = Notification.Name("pixap.novel.bookmarkDidChange")
    static let pixapNovelWatchlistDidChange = Notification.Name("pixap.novel.watchlistDidChange")
}

// MARK: - Confirmed Bookmark Sync Registry

/// Tracks confirmed novel bookmark mutations (with `public`/`private` restrict visibility and monotonic version)
/// for the active account session so older in-flight list refreshes cannot overwrite newer bookmark actions.
@MainActor
final class NovelBookmarkSyncRegistry {
    static let shared = NovelBookmarkSyncRegistry()

    struct Mutation {
        let bookmarked: Bool
        let restrict: String?
        let version: UInt64
        let updatedAt: TimeInterval
    }

    private let maxEntries = 128
    private let ttl: TimeInterval = 10 * 60
    private(set) var currentVersion: UInt64 = 0
    private var mutations: [Int: Mutation] = [:]
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        let acctObs = nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reset() }
        }
        let demoObs = nc.addObserver(forName: .pixapDemoModeRestartRequested, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reset() }
        }
        observers = [acctObs, demoObs]
    }

    static func postChange(novelId: Int, bookmarked: Bool, isPrivate: Bool) {
        let restrict = isPrivate ? "private" : "public"
        shared.record(novelId: novelId, bookmarked: bookmarked, restrict: restrict)
        NotificationCenter.default.post(
            name: .pixapNovelBookmarkDidChange,
            object: nil,
            userInfo: ["novelId": novelId, "bookmarked": bookmarked, "restrict": restrict]
        )
    }

    private func record(novelId: Int, bookmarked: Bool, restrict: String?, now: TimeInterval = Date().timeIntervalSince1970) {
        pruneExpired(now: now)
        currentVersion &+= 1
        mutations[novelId] = Mutation(bookmarked: bookmarked, restrict: restrict, version: currentVersion, updatedAt: now)
        if mutations.count > maxEntries,
           let oldest = mutations.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            mutations.removeValue(forKey: oldest)
        }
    }

    func overlay(_ novels: [PixivNovel], since requestStartVersion: UInt64) -> [PixivNovel] {
        guard currentVersion > requestStartVersion, !mutations.isEmpty else { return novels }
        return novels.map { item in
            guard let m = mutations[item.id], m.version > requestStartVersion, item.isBookmarked != m.bookmarked else {
                return item
            }
            var copy = item
            copy.isBookmarked = m.bookmarked
            copy.totalBookmarks = max(0, copy.totalBookmarks + (m.bookmarked ? 1 : -1))
            return copy
        }
    }

    func shouldExcludeFromBookmarkList(novelId: Int, isPrivateList: Bool, since requestStartVersion: UInt64) -> Bool {
        guard currentVersion > requestStartVersion, let m = mutations[novelId], m.version > requestStartVersion else {
            return false
        }
        if !m.bookmarked { return true }
        if let r = m.restrict { return r != (isPrivateList ? "private" : "public") }
        return false
    }

    private func reset() {
        currentVersion &+= 1
        mutations.removeAll()
    }

    private func pruneExpired(now: TimeInterval) {
        guard !mutations.isEmpty else { return }
        mutations = mutations.filter { (now - $0.value.updatedAt) <= ttl }
    }
}

// MARK: - Filter-Safe Pagination Controls

struct NovelPaginationFooterView: View {
    let hasMore: Bool
    let isLoading: Bool
    var isRetry: Bool = false
    var customContinueTitle: String? = nil
    let onContinue: () -> Void

    var body: some View {
        if hasMore {
            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                Button(action: onContinue) {
                    HStack(spacing: 6) {
                        Image(systemName: isRetry ? "arrow.clockwise" : "arrow.down.circle")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(
                            customContinueTitle ?? (
                                isRetry
                                    ? novelCoordL10n("retry", fallback: "重试")
                                    : novelCoordL10n("novel_continue_loading", fallback: "继续加载")
                            )
                        )
                        .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
    }
}

struct NovelFilteredPageContinueView: View {
    var errorMessage: String? = nil
    let onContinue: () -> Void

    var body: some View {
        let isError = (errorMessage?.isEmpty == false)
        VStack(spacing: 12) {
            Image(systemName: isError ? "exclamationmark.triangle" : "line.3.horizontal.decrease.circle")
                .font(.system(size: 30, weight: .regular))
                .foregroundStyle(.secondary)
            Text(
                errorMessage
                    ?? novelCoordL10n("novel_filtered_page_continue_hint", fallback: "当前已加载范围均已按过滤规则隐藏")
            )
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)

            Button(action: onContinue) {
                HStack(spacing: 6) {
                    Image(systemName: isError ? "arrow.clockwise" : "arrow.down.circle")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(
                        isError
                            ? novelCoordL10n("retry", fallback: "重试")
                            : novelCoordL10n("novel_continue_loading", fallback: "继续加载")
                    )
                    .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .padding(.vertical, 24)
    }
}

// MARK: - Series Last-Read Store Facade

/// App-layer facade bridging `PixAPRuntime.shared.auth.activeScopeSnapshot` into `PixAPCore.NovelSeriesResumeStore.shared`.
enum NovelSeriesLastReadStore {
    typealias Entry = NovelSeriesResumeStore.Entry

    static func currentScopeSnapshot() -> AuthSessionManager.ActiveAccountScopeSnapshot {
        PixAPRuntime.shared.auth.activeScopeSnapshot
    }

    static func currentClearEpoch(for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        NovelSeriesResumeStore.shared.currentClearEpoch(for: scope)
    }

    static func currentNovelDeletionVersion(novelId: Int, for scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> UInt64 {
        NovelSeriesResumeStore.shared.currentNovelDeletionVersion(novelId: novelId, for: scope)
    }

    static func isSessionValid(
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        expectedClearEpoch: UInt64,
        novelId: Int,
        expectedNovelDeletionVersion: UInt64
    ) -> Bool {
        NovelSeriesResumeStore.shared.isSessionValid(
            expectedScope: expectedScope,
            liveScope: currentScopeSnapshot(),
            expectedClearEpoch: expectedClearEpoch,
            novelId: novelId,
            expectedNovelDeletionVersion: expectedNovelDeletionVersion
        )
    }

    @discardableResult
    static func record(
        seriesId: Int,
        novelId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        expectedClearEpoch: UInt64? = nil,
        expectedNovelDeletionVersion: UInt64? = nil
    ) -> Bool {
        NovelSeriesResumeStore.shared.record(
            seriesId: seriesId,
            novelId: novelId,
            liveScope: currentScopeSnapshot(),
            expectedScope: expectedScope,
            expectedClearEpoch: expectedClearEpoch,
            expectedNovelDeletionVersion: expectedNovelDeletionVersion
        )
    }

    static func removeNovel(novelId: Int) {
        NovelSeriesResumeStore.shared.removeNovel(novelId: novelId, scope: currentScopeSnapshot())
    }

    static func removeSeries(seriesId: Int, scope: AuthSessionManager.ActiveAccountScopeSnapshot, expectedNovelId: Int? = nil) {
        NovelSeriesResumeStore.shared.removeSeries(seriesId: seriesId, scope: scope, expectedNovelId: expectedNovelId)
    }

    static func clearAllForCurrentAccount() {
        NovelSeriesResumeStore.shared.clearAll(for: currentScopeSnapshot())
    }

    static func lastReadEntry(forSeriesId seriesId: Int, scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> Entry? {
        NovelSeriesResumeStore.shared.lastReadEntry(forSeriesId: seriesId, scope: scope)
    }
}

// MARK: - Reader Episode Attribution, Cloud Markers, Bookmarks & Series TOC

extension NovelReaderViewModel {
    /// Resolves the currently visible episode's `novelId` across both Paged mode and continuous Scroll mode.
    var effectiveActiveNovelId: Int {
        if !isPagedMode,
           activeScrollEpisodeID > 0,
           activeScrollEpisodeID != novelId,
           scrollAppendedEpisodes.contains(where: { $0.id == activeScrollEpisodeID }) {
            return activeScrollEpisodeID
        }
        return novelId
    }

    /// Resolves the currently visible episode's `PixivNovel` metadata across both Paged and Scroll modes.
    var effectiveActiveNovel: PixivNovel? {
        let activeId = effectiveActiveNovelId
        if activeId != novelId,
           let appended = scrollAppendedEpisodes.first(where: { $0.id == activeId }) {
            return appended.novel
        }
        return novel
    }

    /// Resolves the total 1-based Pixiv `[newpage]` count for the currently visible episode.
    var effectiveTotalPixivPages: Int {
        let activeId = effectiveActiveNovelId
        if activeId != novelId,
           let appended = scrollAppendedEpisodes.first(where: { $0.id == activeId }) {
            var maxExplicit = max(1, appended.novel.pageCount)
            for block in appended.blocks {
                if case let .pageBreak(_, pageNum) = block {
                    maxExplicit = max(maxExplicit, pageNum)
                }
            }
            return maxExplicit
        }
        return totalPixivPages
    }

    func isEpisodeCurrentlyLoaded(_ targetNovelId: Int) -> Bool {
        novelId == targetNovelId || scrollAppendedEpisodes.contains(where: { $0.id == targetNovelId })
    }

    func currentOneBasedPage() -> Int {
        if isPagedMode {
            return min(max(1, currentLeftPage?.pixivPageNumber ?? 1), totalPixivPages)
        }
        let activeId = effectiveActiveNovelId
        let targetBlocks: [NovelRenderBlock]
        if activeId != novelId,
           let appended = scrollAppendedEpisodes.first(where: { $0.id == activeId }) {
            targetBlocks = appended.blocks
        } else {
            targetBlocks = allBlocks
        }
        var page = 1
        for block in targetBlocks {
            if case let .pageBreak(id, pageNum) = block, id <= lastVisibleBlockID {
                page = max(page, pageNum)
            }
        }
        return min(max(1, page), effectiveTotalPixivPages)
    }

    func patchEpisodeBookmark(novelId targetId: Int, bookmarked: Bool, onlyIfEquals expectedCurrent: Bool? = nil) {
        if var root = novel,
           root.id == targetId,
           (expectedCurrent == nil || root.isBookmarked == expectedCurrent),
           root.isBookmarked != bookmarked {
            root.isBookmarked = bookmarked
            root.totalBookmarks = max(0, root.totalBookmarks + (bookmarked ? 1 : -1))
            novel = root
        }
        if let idx = scrollAppendedEpisodes.firstIndex(where: { $0.id == targetId }),
           (expectedCurrent == nil || scrollAppendedEpisodes[idx].novel.isBookmarked == expectedCurrent),
           scrollAppendedEpisodes[idx].novel.isBookmarked != bookmarked {
            scrollAppendedEpisodes[idx].novel.isBookmarked = bookmarked
            let prevCount = scrollAppendedEpisodes[idx].novel.totalBookmarks
            scrollAppendedEpisodes[idx].novel.totalBookmarks = max(0, prevCount + (bookmarked ? 1 : -1))
        }
    }

    // 用户决策：小说单点收藏遵循偏好设置中的「默认私密收藏」开关，长按菜单保留显式公开/私密选项。
    func toggleBookmark(isPrivate: Bool? = nil) async {
        guard let current = effectiveActiveNovel else { return }
        let targetId = current.id
        guard inFlightConfirmedBookmarks[targetId] == nil else { return }
        let expectedScope = sessionAccountScope
        guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }

        inFlightConfirmedBookmarks[targetId] = (current.isBookmarked, current.totalBookmarks)
        defer { inFlightConfirmedBookmarks.removeValue(forKey: targetId) }

        let resolvedPrivate = isPrivate ?? PixAPRuntime.shared.settings.defaultPrivateLike
        let nextState = !current.isBookmarked
        patchEpisodeBookmark(novelId: targetId, bookmarked: nextState)

        let bookmarkSuccessToast = nextState
            ? novelCoordL10n(
                resolvedPrivate ? "novel_bookmarked_private" : "novel_bookmarked_public",
                fallback: resolvedPrivate ? "已悄悄收藏" : "已收藏小说"
            )
            : novelCoordL10n("bookmark_removed", fallback: "已取消收藏")
        if isEphemeralPreview {
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(bookmarkSuccessToast)
            return
        }
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: targetId,
                bookmarked: nextState,
                restrict: resolvedPrivate ? "private" : "public",
                expectedScope: expectedScope
            )
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            if nextState {
                NativeCoreService.shared.silentlyIndexBookmarkedNovelTags(
                    novelId: targetId, tags: current.tags, isBookmarked: true, expectedScope: expectedScope
                )
            } else {
                NativeCoreService.shared.silentlyRemoveNovelBookmarkIndex(novelId: targetId, expectedScope: expectedScope)
            }
            NovelBookmarkSyncRegistry.postChange(novelId: targetId, bookmarked: nextState, isPrivate: resolvedPrivate)
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(bookmarkSuccessToast)
        } catch {
            guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            patchEpisodeBookmark(novelId: targetId, bookmarked: !nextState, onlyIfEquals: nextState)
            if !(error is CancellationError) {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func checkCloudMarkerInBackground(forNovelId targetId: Int? = nil, alignViewportOnMatch: Bool = true) {
        cloudMarkerTask?.cancel()
        let resolvedTargetId = targetId ?? novelId
        let expectedScope = sessionAccountScope
        let expectedMarkerGen = cloudMarkerMutationGeneration
        cloudMarkerTask = Task { [weak self] in
            guard let self else { return }
            var cursor: String? = nil
            var pagesChecked = 0
            while pagesChecked < 2 {
                pagesChecked += 1
                guard !Task.isCancelled else { return }
                guard let resp = try? await PixAPRuntime.shared.api.getNovelMarkers(nextURL: cursor) else { return }
                if let match = resp.markedNovels.first(where: { $0.novel.id == resolvedTargetId }) {
                    guard !Task.isCancelled,
                          self.isEpisodeCurrentlyLoaded(resolvedTargetId),
                          self.cloudMarkerMutationGeneration == expectedMarkerGen,
                          NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                        return
                    }
                    self.cloudMarkedPagesByNovelId[resolvedTargetId] = match.novelMarker.page
                    if alignViewportOnMatch,
                       resolvedTargetId == self.novelId,
                       self.initialPageOverride == nil,
                       !self.hasLocalProgress,
                       !self.didEnterReadingSession,
                       match.novelMarker.page > 1 {
                        self.hasLocalProgress = true
                        self.jumpToPixivPageNumber(match.novelMarker.page)
                    }
                    return
                }
                guard let next = resp.nextUrl, !next.isEmpty else { return }
                cursor = next
            }
        }
    }

    /// Toggles or syncs the official Pixiv cloud novel marker for the currently active episode and page.
    func toggleCloudMarker() async {
        guard !isUpdatingCloudMarker else { return }
        let targetNovelId = effectiveActiveNovelId
        let page = currentOneBasedPage()
        if let existing = cloudMarkedPagesByNovelId[targetNovelId], existing == page {
            await removeCloudMarker()
        } else {
            await syncCloudMarker(page: page)
        }
    }

    func syncCloudMarker(page: Int) async {
        guard !isUpdatingCloudMarker else { return }
        let targetNovelId = effectiveActiveNovelId
        let maxPages = effectiveTotalPixivPages
        let expectedScope = sessionAccountScope
        guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }

        cloudMarkerMutationGeneration &+= 1
        cloudMarkerTask?.cancel()
        cloudMarkerTask = nil
        isUpdatingCloudMarker = true
        defer { isUpdatingCloudMarker = false }

        let clampedPage = min(max(1, page), maxPages)
        if isEphemeralPreview {
            cloudMarkedPagesByNovelId[targetNovelId] = clampedPage
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelCoordL10nFormat("novel_cloud_marker_saved", fallback: "已同步云端书签（第 %d 页）", clampedPage))
            return
        }
        do {
            try await PixAPRuntime.shared.api.addNovelMarker(
                novelId: targetNovelId,
                page: clampedPage,
                expectedScope: expectedScope
            )
            guard isEpisodeCurrentlyLoaded(targetNovelId),
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            cloudMarkedPagesByNovelId[targetNovelId] = clampedPage
            saveLocalReadingProgress()
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelCoordL10nFormat("novel_cloud_marker_saved", fallback: "已同步云端书签（第 %d 页）", clampedPage))
        } catch {
            guard !(error is CancellationError),
                  isEpisodeCurrentlyLoaded(targetNovelId),
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            PixAPHaptics.notification(.error)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func removeCloudMarker() async {
        guard !isUpdatingCloudMarker else { return }
        let targetNovelId = effectiveActiveNovelId
        let expectedScope = sessionAccountScope
        guard NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }

        cloudMarkerMutationGeneration &+= 1
        cloudMarkerTask?.cancel()
        cloudMarkerTask = nil
        isUpdatingCloudMarker = true
        defer { isUpdatingCloudMarker = false }

        if isEphemeralPreview {
            cloudMarkedPagesByNovelId[targetNovelId] = nil
            PixAPHaptics.impact(.light)
            NativeHUD.showInfo(novelCoordL10n("novel_cloud_marker_removed", fallback: "已移除云端书签"))
            return
        }
        do {
            try await PixAPRuntime.shared.api.deleteNovelMarker(novelId: targetNovelId, expectedScope: expectedScope)
            guard isEpisodeCurrentlyLoaded(targetNovelId),
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            cloudMarkedPagesByNovelId[targetNovelId] = nil
            PixAPHaptics.impact(.light)
            NativeHUD.showInfo(novelCoordL10n("novel_cloud_marker_removed", fallback: "已移除云端书签"))
        } catch {
            guard !(error is CancellationError),
                  isEpisodeCurrentlyLoaded(targetNovelId),
                  NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else { return }
            PixAPHaptics.notification(.error)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    // MARK: - Local Multi-Bookmarks

    // 用户决策：小说阅读器支持本地多书签持久化与快捷增删跳转。
    func reloadLocalBookmarks() {
        if isEphemeralPreview {
            localBookmarks = ephemeralBookmarksByNovel[novelId] ?? []
            return
        }
        localBookmarks = (try? PixAPRuntime.shared.novelBookmarkStore.bookmarks(forNovelId: novelId)) ?? []
    }

    var currentLocalBookmark: NovelLocalBookmark? {
        if isPagedMode {
            let visiblePages = [currentLeftPage, currentRightPage].compactMap { $0 }
            for page in visiblePages {
                let pageIDs = Set(page.sourceBlockIDs)
                if let match = localBookmarks.first(where: { bm in
                    guard bm.novelId == novelId else { return false }
                    if bm.pageHint == page.id + 1 && pageIDs.contains(bm.blockId) { return true }
                    return page.slices.contains(where: { slice in
                        slice.sourceBlockID == bm.blockId && abs(slice.relativeOffset - bm.relativeOffset) < 0.08
                    })
                }) {
                    return match
                }
            }
            return nil
        }
        let loc = resolveScrollBlockLocation(max(1, lastVisibleBlockID))
        return localBookmarks.first(where: { $0.novelId == loc.novelId && $0.blockId == loc.localBlockID })
    }

    func toggleCurrentPageLocalBookmark() {
        if let existing = currentLocalBookmark {
            deleteLocalBookmark(existing)
            PixAPHaptics.impact(.light)
            NativeHUD.showInfo(novelCoordL10n("novel_local_bookmark_removed", fallback: "已移除此页书签"))
        } else {
            addCurrentPageLocalBookmark()
        }
    }

    func addCurrentPageLocalBookmark() {
        let targetNovelId: Int
        let blockId: Int
        let relOffset: Double
        let pageHint: Int
        let chapterTitle: String
        let excerpt: String

        if isPagedMode, let page = currentLeftPage {
            let firstSlice = page.slices.first
            targetNovelId = novelId
            blockId = firstSlice?.sourceBlockID ?? max(1, lastVisibleBlockID)
            relOffset = firstSlice?.relativeOffset ?? 0
            pageHint = page.id + 1
            chapterTitle = currentChapterTitle(forPageIndex: page.id) ?? (novel?.title ?? "")
            excerpt = pageSnippet(for: page)
        } else {
            let rawBlockID = max(allBlocks.first?.id ?? 1, lastVisibleBlockID)
            let loc = resolveScrollBlockLocation(rawBlockID)
            targetNovelId = loc.novelId
            blockId = loc.localBlockID
            relOffset = 0
            if let ep = loc.episode {
                pageHint = 0
                var epChapter: String?
                for b in ep.blocks {
                    if b.id > rawBlockID { break }
                    if case let .chapter(cid, title, _) = b {
                        let disp = (showTranslation ? translatedChapters[cid] : nil) ?? title
                        if !disp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            epChapter = disp
                        }
                    }
                }
                chapterTitle = epChapter ?? ep.novel.title
            } else {
                if let renderedIdx = bestRenderedPageIndex(forBlockID: loc.localBlockID, relativeOffset: 0) {
                    pageHint = renderedIdx + 1
                } else {
                    pageHint = currentOneBasedPage()
                }
                chapterTitle = currentScrollChapterTitle ?? (novel?.title ?? "")
            }
            if let block = blocksByID[rawBlockID] {
                switch block {
                case let .chapter(_, title, _):
                    excerpt = String(title.prefix(52))
                case let .prose(id, _, plain):
                    let raw = (showTranslation ? translatedBlocks[id] : nil) ?? plain
                    let cleaned = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    excerpt = String(cleaned.prefix(52))
                default:
                    excerpt = chapterTitle
                }
            } else {
                excerpt = chapterTitle
            }
        }

        if isEphemeralPreview {
            let item = NovelLocalBookmark(
                id: nextEphemeralBookmarkID,
                novelId: targetNovelId,
                blockId: blockId,
                relativeOffset: relOffset,
                pageHint: pageHint,
                chapterTitle: chapterTitle,
                excerpt: excerpt
            )
            nextEphemeralBookmarkID -= 1
            var list = ephemeralBookmarksByNovel[targetNovelId] ?? []
            list.insert(item, at: 0)
            ephemeralBookmarksByNovel[targetNovelId] = list
            localBookmarks.insert(item, at: 0)
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelCoordL10n("novel_local_bookmark_added", fallback: "已添加本地书签"))
            return
        }

        if let saved = try? PixAPRuntime.shared.novelBookmarkStore.addBookmark(
            novelId: targetNovelId,
            blockId: blockId,
            relativeOffset: relOffset,
            pageHint: pageHint,
            chapterTitle: chapterTitle,
            excerpt: excerpt
        ) {
            localBookmarks.insert(saved, at: 0)
            PixAPHaptics.notification(.success)
            NativeHUD.showSuccess(novelCoordL10n("novel_local_bookmark_added", fallback: "已添加本地书签"))
        }
    }

    func deleteLocalBookmark(_ bookmark: NovelLocalBookmark) {
        if isEphemeralPreview {
            var list = ephemeralBookmarksByNovel[bookmark.novelId] ?? []
            list.removeAll { $0.id == bookmark.id }
            ephemeralBookmarksByNovel[bookmark.novelId] = list
            localBookmarks.removeAll { $0.id == bookmark.id }
            return
        }
        try? PixAPRuntime.shared.novelBookmarkStore.deleteBookmark(id: bookmark.id)
        localBookmarks.removeAll { $0.id == bookmark.id }
    }

    func jumpToLocalBookmark(_ bookmark: NovelLocalBookmark) {
        captureJumpOriginIfNeeded()
        if bookmark.novelId != novelId,
           !isPagedMode,
           let ep = scrollAppendedEpisodes.first(where: { $0.id == bookmark.novelId }) {
            let syntheticID = ep.idOffset + bookmark.blockId
            lastVisibleBlockID = syntheticID
            targetScrollBlockID = syntheticID
            updateActiveScrollEpisodeForVisibleBlock(syntheticID)
            saveLocalReadingProgress()
            return
        }
        if isPagedMode {
            guard bookmark.novelId == novelId else { return }
            if let exactIdx = bestRenderedPageIndex(forBlockID: bookmark.blockId, relativeOffset: bookmark.relativeOffset) {
                jumpToRenderedPageIndex(exactIdx)
            } else {
                jumpToRenderedPageIndex(max(0, bookmark.pageHint - 1))
            }
        } else {
            lastVisibleBlockID = bookmark.blockId
            targetScrollBlockID = bookmark.blockId
            updateActiveScrollEpisodeForVisibleBlock(bookmark.blockId)
            saveLocalReadingProgress()
        }
    }

    func bookmarkLocationLabel(for bookmark: NovelLocalBookmark) -> String {
        if bookmark.novelId != novelId,
           let ep = scrollAppendedEpisodes.first(where: { $0.id == bookmark.novelId }) {
            let syntheticID = ep.idOffset + bookmark.blockId
            let idx = ep.blocks.firstIndex(where: { $0.id >= syntheticID }) ?? max(0, ep.blocks.count - 1)
            let pct = ep.blocks.count > 1
                ? Int(((Double(idx) / Double(ep.blocks.count - 1)) * 100.0).rounded())
                : 0
            if let order = ep.episodeOrder, order > 0 {
                return novelCoordL10nFormat("novel_episode_order_percent_format", fallback: "第 %d 话 · %d%%", order, pct)
            }
            return "\(pct)%"
        }
        if isPagedMode {
            let resolvedPage = bestRenderedPageIndex(forBlockID: bookmark.blockId, relativeOffset: bookmark.relativeOffset)
                .map { $0 + 1 } ?? max(1, bookmark.pageHint)
            return novelCoordL10nFormat("novel_page_number_format", fallback: "第 %d 页", resolvedPage)
        }
        let pct: Int = {
            guard allBlocks.count > 1 else { return 0 }
            let idx = allBlocks.firstIndex(where: { $0.id >= bookmark.blockId }) ?? (allBlocks.count - 1)
            return Int(((Double(idx) / Double(allBlocks.count - 1)) * 100.0).rounded())
        }()
        if bookmark.pageHint > 1 {
            return novelCoordL10nFormat("novel_page_percent_format", fallback: "第 %d 页 · %d%%", bookmark.pageHint, pct)
        }
        return "\(pct)%"
    }

    // MARK: - Series TOC Pagination & Filtering

    func appendTOCRawPage(_ raw: [PixivNovel], replace: Bool) -> Int {
        if replace {
            rawSeriesEpisodes = []
            seriesEpisodes = []
            seriesEpisodeOrderById = [:]
            seriesRawCount = 0
            consumedTOCCursors = []
        }
        for ep in raw where seriesEpisodeOrderById[ep.id] == nil {
            seriesRawCount += 1
            seriesEpisodeOrderById[ep.id] = seriesRawCount
            rawSeriesEpisodes.append(ep)
        }
        let before = seriesEpisodes.count
        seriesEpisodes = NovelContentFilter.filterNovels(rawSeriesEpisodes, allowAI: allowAI)
        return max(0, seriesEpisodes.count - before)
    }

    func reapplySeriesTOCFilter() {
        failedScrollAppendIDs.removeAll()
        guard !rawSeriesEpisodes.isEmpty else { return }
        seriesEpisodes = NovelContentFilter.filterNovels(rawSeriesEpisodes, allowAI: allowAI)
    }

    func loadSeriesTOCIfNeeded() async {
        guard let sid = resolvedSeriesId, !didLoadSeriesTOC, !isLoadingSeriesTOC else { return }
        if let debugEpisodes = DebugNovelSamples.ephemeralSeriesEpisodes(forSeriesId: sid) {
            _ = appendTOCRawPage(debugEpisodes, replace: true)
            seriesNextURL = nil
            seriesTOCError = nil
            didLoadSeriesTOC = true
            return
        }
        seriesTOCGeneration &+= 1
        let gen = seriesTOCGeneration
        let expectedScope = sessionAccountScope
        isLoadingSeriesTOC = true
        seriesTOCError = nil
        defer {
            if seriesTOCGeneration == gen {
                isLoadingSeriesTOC = false
            }
        }
        var cursor: String? = nil
        var pages = 0
        while pages < 4, !Task.isCancelled {
            if let next = cursor, consumedTOCCursors.contains(next) {
                seriesNextURL = nil
                break
            }
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: sid, nextURL: cursor)
                guard !Task.isCancelled,
                      seriesTOCGeneration == gen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                    return
                }
                if let used = cursor {
                    consumedTOCCursors.insert(used)
                }
                let added = appendTOCRawPage(resp.novels, replace: pages == 0)
                let rawNext = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                cursor = (rawNext != nil && !consumedTOCCursors.contains(rawNext!)) ? rawNext : nil
                seriesNextURL = cursor
                didLoadSeriesTOC = true
                pages += 1
                guard added == 0, cursor != nil else { break }
            } catch {
                guard !Task.isCancelled, seriesTOCGeneration == gen, !(error is CancellationError) else { return }
                seriesTOCError = error.localizedDescription
                break
            }
        }
    }

    func loadMoreSeriesTOC() async {
        if !didLoadSeriesTOC {
            await loadSeriesTOCIfNeeded()
            return
        }
        guard let sid = resolvedSeriesId,
              let initialNext = seriesNextURL,
              !initialNext.isEmpty,
              !isLoadingSeriesTOC else { return }
        guard !consumedTOCCursors.contains(initialNext) else {
            seriesNextURL = nil
            return
        }
        seriesTOCGeneration &+= 1
        let gen = seriesTOCGeneration
        let expectedScope = sessionAccountScope
        isLoadingSeriesTOC = true
        seriesTOCError = nil
        defer {
            if seriesTOCGeneration == gen {
                isLoadingSeriesTOC = false
            }
        }
        var cursor: String? = initialNext
        var pages = 0
        while pages < 4, !Task.isCancelled, let next = cursor, !next.isEmpty {
            guard !consumedTOCCursors.contains(next) else {
                seriesNextURL = nil
                break
            }
            do {
                let resp = try await PixAPRuntime.shared.api.getNovelSeries(seriesId: sid, nextURL: next)
                guard !Task.isCancelled,
                      seriesTOCGeneration == gen,
                      NovelSeriesLastReadStore.currentScopeSnapshot().matchesActiveSession(expectedScope) else {
                    return
                }
                consumedTOCCursors.insert(next)
                let added = appendTOCRawPage(resp.novels, replace: false)
                let rawNext = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                cursor = (rawNext != nil && !consumedTOCCursors.contains(rawNext!)) ? rawNext : nil
                seriesNextURL = cursor
                pages += 1
                if added > 0 { break }
            } catch {
                guard !Task.isCancelled, seriesTOCGeneration == gen, !(error is CancellationError) else { return }
                seriesTOCError = error.localizedDescription
                break
            }
        }
    }
}
