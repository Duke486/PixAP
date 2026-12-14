import Foundation

extension PixivAPIClient {
    struct IllustFetchContext: Sendable {
        let scope: AuthSessionManager.ActiveAccountScopeSnapshot
        let bookmarkSeq: UInt64
    }

    struct InFlightGET {
        let task: Task<Data, Error>
        let startedAtBookmarkSeq: UInt64
        let scope: AuthSessionManager.ActiveAccountScopeSnapshot
    }

    public func setRequestOverrideForTesting(
        _ override: (@Sendable (PixAPHTTPRequest) async throws -> PixAPHTTPResponse)?
    ) {
        self.requestOverride = override
    }

    /// Awaits completion of any background `historyStore.syncBookmarkStates` task scheduled by `cacheFetchedIllusts`.
    public func drainPendingHistorySyncForTesting() async {
        let pending = lastHistorySyncTask
        await pending?.value
    }

    func currentBookmarkMutationSequence() -> UInt64 {
        if let historyStore {
            return historyStore.currentBookmarkMutationSequence()
        }
        return localBookmarkMutationSeq
    }

    func captureIllustFetchContext() -> IllustFetchContext {
        IllustFetchContext(
            scope: auth.activeScopeSnapshot,
            bookmarkSeq: currentBookmarkMutationSequence()
        )
    }

    private func newerExplicitBookmarkState(
        accountKey: String?,
        illustId: Int,
        afterSeq: UInt64
    ) -> Bool? {
        guard let accountKey, !accountKey.isEmpty, illustId > 0 else { return nil }
        if let historyStore {
            return historyStore.newerExplicitBookmarkState(
                accountKey: accountKey,
                illustId: illustId,
                afterSeq: afterSeq
            )
        }
        guard let entry = localExplicitBookmarks[accountKey]?[illustId],
              entry.seq > afterSeq else {
            return nil
        }
        return entry.isBookmarked
    }

    private func reconcileItem(
        _ item: PixivIllust,
        accountKey: String?,
        afterSeq: UInt64
    ) -> PixivIllust {
        guard let newer = newerExplicitBookmarkState(
            accountKey: accountKey,
            illustId: item.id,
            afterSeq: afterSeq
        ), item.isBookmarked != newer else {
            return item
        }
        var patched = item
        patched.isBookmarked = newer
        patched.totalBookmarks = max(0, patched.totalBookmarks + (newer ? 1 : -1))
        return patched
    }

    /// Public cache entry point for callers/tests without a pre-request fetch context.
    public func cacheIllusts(_ items: [PixivIllust]) {
        _ = cacheFetchedIllusts(items, context: captureIllustFetchContext())
    }

    /// Reconciles freshly fetched illusts against the original request's session scope and pre-request
    /// bookmark mutation version before updating in-memory `illustCache` and SQLite `illust_bookmark_state`.
    /// Stale responses whose session changed (A->B or A->B->A) are dropped completely.
    @discardableResult
    func cacheFetchedIllusts(
        _ items: [PixivIllust],
        context: IllustFetchContext
    ) -> [PixivIllust] {
        ensureAccountObserverRegistered()
        guard auth.activeScopeSnapshot.matchesActiveSession(context.scope) else {
            return items
        }
        if let existingScope = illustCacheScope, !existingScope.matchesActiveSession(context.scope) {
            illustCache.removeAll()
            illustCacheOrder.removeAll()
        }
        illustCacheScope = context.scope

        let accountKey = context.scope.persistenceAccountKey
        let reconciled = items.map { reconcileItem($0, accountKey: accountKey, afterSeq: context.bookmarkSeq) }
        for item in reconciled {
            illustCache[item.id] = item
            if let idx = illustCacheOrder.firstIndex(of: item.id) {
                illustCacheOrder.remove(at: idx)
            }
            illustCacheOrder.append(item.id)
        }
        while illustCacheOrder.count > Self.maxIllustCache {
            let evicted = illustCacheOrder.removeFirst()
            illustCache.removeValue(forKey: evicted)
        }

        if let historyStore, !reconciled.isEmpty, let accountKey {
            let expectedEpoch = historyStore.currentClearEpoch
            let pairs = reconciled.map { ($0.id, $0.isBookmarked) }
            let capturedSeq = context.bookmarkSeq
            let expectedScope = context.scope
            let previousTask = lastHistorySyncTask
            lastHistorySyncTask = Task.detached(priority: .utility) { [auth, historyStore] in
                _ = await previousTask?.value
                guard auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else { return }
                try? historyStore.syncBookmarkStates(
                    pairs,
                    accountKey: accountKey,
                    capturedMutationSeq: capturedSeq,
                    expectedClearEpoch: expectedEpoch
                )
            }
        }
        return reconciled
    }

    func cacheFetchedResponse(
        _ resp: PixivIllustsResponse,
        context: IllustFetchContext
    ) -> PixivIllustsResponse {
        let reconciled = cacheFetchedIllusts(resp.illusts, context: context)
        return PixivIllustsResponse(illusts: reconciled, nextUrl: resp.nextUrl)
    }

    func cacheFetchedUserPreviews(
        _ resp: PixivUserPreviewsResponse,
        context: IllustFetchContext
    ) -> PixivUserPreviewsResponse {
        guard !resp.userPreviews.isEmpty else { return resp }
        let updated = resp.userPreviews.map { preview in
            let reconciled = cacheFetchedIllusts(preview.illusts, context: context)
            return PixivUserPreview(
                user: preview.user,
                illusts: reconciled,
                isMuted: preview.isMuted
            )
        }
        return PixivUserPreviewsResponse(userPreviews: updated, nextUrl: resp.nextUrl)
    }

    public func cachedIllust(
        id: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) -> PixivIllust? {
        let liveScope = auth.activeScopeSnapshot
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) {
            return nil
        }
        guard let cacheScope = illustCacheScope, cacheScope.matchesActiveSession(liveScope) else {
            if !illustCache.isEmpty {
                illustCache.removeAll()
                illustCacheOrder.removeAll()
                illustCacheScope = nil
            }
            return nil
        }
        return illustCache[id]
    }

    public func cachedBookmarkStates(
        ids: [Int],
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) -> [Int: Bool] {
        let liveScope = auth.activeScopeSnapshot
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) {
            return [:]
        }
        guard let cacheScope = illustCacheScope, cacheScope.matchesActiveSession(liveScope) else {
            if !illustCache.isEmpty {
                illustCache.removeAll()
                illustCacheOrder.removeAll()
                illustCacheScope = nil
            }
            return [:]
        }
        var result: [Int: Bool] = [:]
        for id in ids {
            if let item = illustCache[id] {
                result[id] = item.isBookmarked
            }
        }
        return result
    }

    public func updateCachedBookmark(illustId: Int, bookmarked: Bool) {
        let liveScope = auth.activeScopeSnapshot
        guard let cacheScope = illustCacheScope, cacheScope.matchesActiveSession(liveScope) else {
            return
        }
        guard var item = illustCache[illustId] else { return }
        if item.isBookmarked != bookmarked {
            item.isBookmarked = bookmarked
            item.totalBookmarks = max(0, item.totalBookmarks + (bookmarked ? 1 : -1))
            illustCache[illustId] = item
        }
    }

    /// Serializes concurrent bookmark writes (`postLikeIllust` / `postUnlikeIllust`) for the same
    /// `(accountScope, illustId)` so rapid double-taps cannot complete out of order and corrupt SQLite/cache.
    func runSerializedBookmarkWrite(
        illustId: Int,
        requestScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        operation: @escaping () async throws -> Void
    ) async throws {
        let scopeKey = "\(requestScope.persistenceAccountKey ?? "unreadable")|e\(requestScope.epoch)"
        let queueKey = "\(scopeKey)|\(illustId)"
        let previous = bookmarkWriteQueues[queueKey]
        let workTask = Task<Result<Void, Error>, Never> {
            if let previous {
                await previous.value
            }
            do {
                try await operation()
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        let tailTask = Task<Void, Never> {
            _ = await workTask.value
        }
        bookmarkWriteQueues[queueKey] = tailTask
        defer {
            if bookmarkWriteQueues[queueKey] == tailTask {
                bookmarkWriteQueues.removeValue(forKey: queueKey)
            }
        }
        try await workTask.value.get()
    }

    func commitConfirmedBookmarkMutation(
        illustId: Int,
        bookmarked: Bool,
        requestScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        let accountKey = requestScope.persistenceAccountKey
        let mutationSeq: UInt64
        if let historyStore, let accountKey {
            do {
                mutationSeq = try historyStore.setBookmarkState(
                    illustId: illustId,
                    isBookmarked: bookmarked,
                    accountKey: accountKey
                )
            } catch {
                IllustHistoryStore.logStoreError("setBookmarkState", error: error)
                mutationSeq = historyStore.captureBookmarkMutationSequence()
            }
        } else {
            localBookmarkMutationSeq &+= 1
            mutationSeq = localBookmarkMutationSeq
            if let accountKey {
                localExplicitBookmarks[accountKey, default: [:]][illustId] = (bookmarked, mutationSeq)
            }
        }
        guard auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
        updateCachedBookmark(illustId: illustId, bookmarked: bookmarked)
        NotificationCenter.default.postOnMain(
            name: .pixapIllustBookmarkDidChange,
            userInfo: [
                "illustId": illustId,
                "isBookmarked": bookmarked,
                "mutationSeq": mutationSeq,
                "scopeEpoch": requestScope.epoch,
            ]
        )
    }

    func getJSONWithContext<T: Decodable>(
        path: String,
        query: [String: String],
        requiresAuth: Bool = true,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> (value: T, context: IllustFetchContext) {
        guard var comps = URLComponents(string: Self.baseURL + path) else {
            throw PixAPTransportError.invalidURL(path)
        }
        if !query.isEmpty {
            comps.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps.url else { throw PixAPTransportError.invalidURL(path) }
        let (data, context) = try await sendAuthorizedWithContext(
            method: "GET",
            url: url,
            body: nil,
            contentType: nil,
            requiresAuth: requiresAuth,
            expectedScope: expectedScope
        )
        return (try decode(T.self, from: data), context)
    }

    func getNextWithContext<T: Decodable>(
        _ nextURLString: String,
        requiresAuth: Bool = true,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> (value: T, context: IllustFetchContext) {
        guard let url = Self.validatedNextURL(nextURLString) else {
            throw PixAPTransportError.invalidURL(nextURLString)
        }
        let (data, context) = try await sendAuthorizedWithContext(
            method: "GET",
            url: url,
            body: nil,
            contentType: nil,
            requiresAuth: requiresAuth,
            expectedScope: expectedScope
        )
        return (try decode(T.self, from: data), context)
    }
}
