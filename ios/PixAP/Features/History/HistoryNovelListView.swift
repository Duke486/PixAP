import Combine
import PixAPCore
import SwiftUI
import UIKit

/// Backing state for the Novel tab inside `HistoryViewController`, keeping novel browsing
/// history strictly locked & wiped from memory whenever History re-locks or enters background.
@MainActor
final class HistoryNovelListModel: ObservableObject {
    @Published var records: [NovelHistoryRecord] = []
    @Published var topInset: CGFloat = 98
    @Published var searchQuery: String = ""
    @Published var isUnlocked: Bool = false
    @Published var language: AppLanguage = PixAPRuntime.shared.settings.language
}

/// Pure-Swift novel browsing history list embedded in the unified History screen
/// (`插画 / 小说` switcher), reusing `NovelHistoryEditorialRowView` from the Novel module.
struct HistoryNovelListView: View {
    @ObservedObject var model: HistoryNovelListModel
    let onOpenNovel: (Int) -> Void
    let onDeleteNovel: (Int) -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: model.language, fallback: fallback)
    }

    var body: some View {
        Group {
            if !model.isUnlocked {
                Color.clear
            } else if model.records.isEmpty {
                if model.searchQuery.isEmpty {
                    ContentUnavailableView(
                        l10n("novel_empty_history", fallback: "暂无小说阅读记录"),
                        systemImage: "clock"
                    )
                } else {
                    ContentUnavailableView {
                        Label(
                            l10n("history_search_empty_title", fallback: "未找到匹配的历史记录"),
                            systemImage: "magnifyingglass"
                        )
                    } description: {
                        Text(l10n("history_search_empty_subtitle", fallback: "请尝试更换关键词搜索"))
                    }
                }
            } else {
                List {
                    ForEach(model.records) { rec in
                        NovelHistoryEditorialRowView(record: rec) {
                            onOpenNovel(rec.novelId)
                        }
                        .novelZoomSource(id: rec.novelId)
                        .listRowBackground(Color.pixapCardBackground)
                        .swipeActions {
                            Button(l10n("delete", fallback: "删除"), role: .destructive) { onDeleteNovel(rec.novelId) }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.top, model.topInset, for: .scrollContent)
                .contentMargins(.top, model.topInset, for: .scrollIndicators)
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    geo.contentOffset.y + geo.contentInsets.top
                } action: { _, newY in
                    onScrollOffsetChanged(newY)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.clear)
    }
}

// MARK: - History Clear Actions, Scroll Capsule & Novel History Integration

extension HistoryViewController {
    func installHistoryGestures() {
        directDownloadLongPressHandler = ArtworkCardDirectDownloadLongPressHandler(
            collectionView: collectionView
        ) { [weak self] indexPath in
            guard let self,
                  self.isUnlocked,
                  self.selectedCategory == .illust,
                  self.groups.indices.contains(indexPath.section),
                  self.groups[indexPath.section].cards.indices.contains(indexPath.item) else {
                return nil
            }
            return self.groups[indexPath.section].cards[indexPath.item]
        }
        // 用户决策：历史记录 1 级细分页（插画 / 小说）默认支持左右滑动切换。
        subTabSwipeCoordinator = SubTabHorizontalSwipeCoordinator(
            hostView: view,
            isEnabled: { [weak self] in
                self?.isUnlocked ?? false
            },
            canStep: { [weak self] delta in
                guard let self else { return false }
                return HistoryCategory(rawValue: self.selectedCategory.rawValue + delta) != nil
            },
            onStep: { [weak self] delta in
                guard let self,
                      let next = HistoryCategory(rawValue: self.selectedCategory.rawValue + delta) else { return }
                self.categorySegmented.setSelectedIndex(next.rawValue, animated: true)
                self.categorySegmented.sendActions(for: .valueChanged)
            },
            contentViewProvider: { [weak self] in
                guard let self else { return nil }
                return self.selectedCategory == .illust ? self.collectionView : self.novelHostingController.view
            },
            segmentedControlsProvider: { [weak self] in self.map { [$0.categorySegmented] } ?? [] }
        )
    }

    func registerBookmarkAndAccountObservers() {
        FeedBookmarkSyncTracker.observe(target: self, selector: #selector(handleIllustBookmarkDidChange(_:)))
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccountDidChangeForHistory),
            name: .pixapAccountDidChange,
            object: nil
        )
    }

    func currentSessionVerifiedBookmarkedState(for artworkId: Int) -> Bool? {
        if let override = bookmarkedOverrides[artworkId] {
            return override
        }
        if let confirmed = confirmedBookmarkEvents[artworkId] {
            return confirmed.isBookmarked
        }
        if let entry = lastHistoryItems.first(where: { $0.id == artworkId }),
           entry.isBookmarkVerifiedInSession {
            return entry.bookmarkState
        }
        return nil
    }

    func mergeConfirmedBookmarkEvents(
        into items: [HistoryEntry],
        capturedBookmarkSeq: UInt64
    ) -> [HistoryEntry] {
        guard !confirmedBookmarkEvents.isEmpty else { return items }
        let merged = items.map { item -> HistoryEntry in
            if let event = confirmedBookmarkEvents[item.id], event.seq > capturedBookmarkSeq {
                return item.withBookmarked(event.isBookmarked)
            }
            return item
        }
        confirmedBookmarkEvents = confirmedBookmarkEvents.filter { $0.value.seq > capturedBookmarkSeq }
        return merged
    }

    @objc private func handleIllustBookmarkDidChange(_ notification: Notification) {
        guard isViewLoaded, isUnlocked,
              let illustId = notification.userInfo?["illustId"] as? Int,
              let isBookmarked = notification.userInfo?["isBookmarked"] as? Bool else {
            return
        }
        if let scopeEpoch = notification.userInfo?["scopeEpoch"] as? UInt64,
           scopeEpoch != PixAPRuntime.shared.auth.activeScopeSnapshot.epoch {
            return
        }
        if notification.name == .pixapIllustBookmarkDidRollback {
            guard pendingBookmarkTokens[illustId] == nil else { return }
            applyBookmarkedState(artworkId: illustId, isBookmarked: isBookmarked, commitToEntries: false)
            bookmarkedOverrides.removeValue(forKey: illustId)
            return
        }
        let mutationSeq = (notification.userInfo?["mutationSeq"] as? UInt64)
            ?? PixAPRuntime.shared.historyStore.currentBookmarkMutationSequence()
        if let existing = confirmedBookmarkEvents[illustId], existing.seq > mutationSeq {
            return
        }
        confirmedBookmarkEvents[illustId] = (isBookmarked, mutationSeq)
        applyBookmarkedState(artworkId: illustId, isBookmarked: isBookmarked, commitToEntries: true)
    }

    @objc private func handleAccountDidChangeForHistory() {
        guard isViewLoaded else { return }
        let liveScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        if let lastScope = lastLoadedAccountScope, liveScope.matchesActiveSession(lastScope) {
            // Routine OAuth token refresh or profile metadata sync within the same active account session:
            // keep displayed history, in-flight bookmark ops, and background backfill intact.
            return
        }
        invalidateDisplayedIllustHistoryForAccountSwitch()
        Task { await HistoryBookmarkBackfillCoordinator.shared.cancelInactiveSessions() }
        if isUnlocked {
            fetchHistory(word: searchQuery)
        }
    }

    func triggerBookmarkBackfillIfNeeded(
        items: [HistoryEntry],
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) {
        let rt = PixAPRuntime.shared
        guard !rt.isDemoMode,
              !items.isEmpty,
              scope.accountStoreReadable,
              let uidStr = scope.userId,
              !uidStr.isEmpty else {
            return
        }
        let unverifiedIds = Set(items.filter { !$0.isBookmarkVerifiedInSession }.map(\.id))
        guard !unverifiedIds.isEmpty else { return }
        let listenerId = bookmarkBackfillListenerId ?? {
            let created = UUID()
            bookmarkBackfillListenerId = created
            return created
        }()
        Task { @MainActor [weak self] in
            await NativeCoreService.shared.syncRecentBookmarksForHistoryIfNeeded(
                listenerId: listenerId,
                historyIds: unverifiedIds,
                expectedScope: scope
            ) { [weak self] bookmarkedIds in
                guard let self,
                      self.isUnlocked,
                      PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(scope) else {
                    return
                }
                let unverifiedSet = Set(self.lastHistoryItems.filter { !$0.isBookmarkVerifiedInSession }.map(\.id))
                for id in bookmarkedIds where unverifiedSet.contains(id)
                    && self.pendingBookmarkTokens[id] == nil
                    && self.confirmedBookmarkEvents[id] == nil {
                    self.applyBookmarkedState(artworkId: id, isBookmarked: true, commitToEntries: true)
                }
            }
        }
    }

    func handlePrivateBookmark(artworkId: Int) {
        guard pendingBookmarkTokens[artworkId] == nil else { return }
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let opToken = UUID()
        pendingBookmarkTokens[artworkId] = opToken
        let verifiedPrevious = currentSessionVerifiedBookmarkedState(for: artworkId)
        let displayedPrevious = flatCards.first(where: { $0.id == artworkId })?.isBookmarked ?? false
        applyBookmarkedState(artworkId: artworkId, isBookmarked: true, commitToEntries: false)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.pendingBookmarkTokens[artworkId] == opToken {
                    self.pendingBookmarkTokens.removeValue(forKey: artworkId)
                }
            }
            let ok = await NativeCoreService.shared.setArtworkBookmarked(
                id: artworkId,
                bookmarked: true,
                isPrivate: true,
                expectedScope: requestScope
            )
            guard self.pendingBookmarkTokens[artworkId] == opToken,
                  PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else {
                return
            }
            if ok {
                let seq = PixAPRuntime.shared.historyStore.currentBookmarkMutationSequence()
                if self.confirmedBookmarkEvents[artworkId]?.seq ?? 0 <= seq {
                    self.confirmedBookmarkEvents[artworkId] = (true, seq)
                }
                self.applyBookmarkedState(artworkId: artworkId, isBookmarked: true, commitToEntries: true)
                PrivateBookmarkFeedback.showPrivateBookmarkedTip()
            } else {
                let rollbackTarget = self.confirmedBookmarkEvents[artworkId]?.isBookmarked
                    ?? IllustBookmarkSyncCoordinator.shared.confirmedState(for: artworkId)
                    ?? verifiedPrevious
                    ?? displayedPrevious
                self.applyBookmarkedState(artworkId: artworkId, isBookmarked: rollbackTarget, commitToEntries: false)
                self.bookmarkedOverrides.removeValue(forKey: artworkId)
                NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
            }
        }
    }

    func handleToggleBookmark(artworkId: Int) {
        guard pendingBookmarkTokens[artworkId] == nil else { return }
        let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        let opToken = UUID()
        pendingBookmarkTokens[artworkId] = opToken
        // Only animate optimistically when the card's state is already verified in the current session;
        // always pass `currentlyBookmarked: nil` so `PixAPRuntime.toggleBookmark` decides add vs. delete
        // from live session cache / confirmed session mutations / server detail, never a stale snapshot.
        let verifiedPrevious = currentSessionVerifiedBookmarkedState(for: artworkId)
        if let previous = verifiedPrevious {
            applyBookmarkedState(artworkId: artworkId, isBookmarked: !previous, commitToEntries: false)
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.pendingBookmarkTokens[artworkId] == opToken {
                    self.pendingBookmarkTokens.removeValue(forKey: artworkId)
                }
            }
            let result = await NativeCoreService.shared.toggleArtworkBookmark(
                id: artworkId,
                currentlyBookmarked: nil,
                expectedScope: requestScope
            )
            guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else {
                return
            }
            if let actual = result {
                let seq = PixAPRuntime.shared.historyStore.currentBookmarkMutationSequence()
                if self.confirmedBookmarkEvents[artworkId]?.seq ?? 0 <= seq {
                    self.confirmedBookmarkEvents[artworkId] = (actual, seq)
                }
                self.applyBookmarkedState(artworkId: artworkId, isBookmarked: actual, commitToEntries: true)
                PixAPHaptics.impact(.light)
            } else {
                if let previous = verifiedPrevious {
                    self.applyBookmarkedState(artworkId: artworkId, isBookmarked: previous, commitToEntries: false)
                }
                self.bookmarkedOverrides.removeValue(forKey: artworkId)
                NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
            }
        }
    }

    func resetCategoryCapsuleVisibility() {
        scrollTrackingY = 0
        scrollDirectionAnchorY = 0
        setCategoryCapsuleHidden(false, animated: false)
    }

    func handleContentScroll(normalizedY: CGFloat) {
        guard isUnlocked else { return }
        let clamped = max(0, normalizedY)
        if clamped <= 16 {
            scrollTrackingY = clamped
            scrollDirectionAnchorY = clamped
            if isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(false, animated: true)
            }
            return
        }
        let step = clamped - scrollTrackingY
        scrollTrackingY = clamped
        if step > 0 {
            if clamped - scrollDirectionAnchorY > 22 && !isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(true, animated: true)
                scrollDirectionAnchorY = clamped
            } else if isCategoryCapsuleHidden {
                scrollDirectionAnchorY = clamped
            }
        } else if step < 0 {
            if scrollDirectionAnchorY - clamped > 4 && isCategoryCapsuleHidden {
                setCategoryCapsuleHidden(false, animated: true)
                scrollDirectionAnchorY = clamped
            } else if !isCategoryCapsuleHidden {
                scrollDirectionAnchorY = clamped
            }
        }
    }

    func setCategoryCapsuleHidden(_ hidden: Bool, animated: Bool) {
        isCategoryCapsuleHidden = hidden
        categorySegmented.isUserInteractionEnabled = !hidden
        let changes = {
            self.categorySegmented.alpha = hidden ? 0 : 1
            self.categorySegmented.transform = hidden
                ? CGAffineTransform(translationX: 0, y: -12).scaledBy(x: 0.94, y: 0.94)
                : .identity
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: hidden ? 0.22 : 0.20,
                delay: 0,
                options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState],
                animations: changes
            )
        } else {
            changes()
        }
    }

    func performClearIllustHistory() {
        do {
            try NativeCoreService.shared.clearHistory()
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func performClearNovelHistory() {
        do {
            try PixAPRuntime.shared.novelHistoryStore.deleteAll()
            NovelSeriesLastReadStore.clearAllForCurrentAccount()
            NovelContinueReadingStore.shared.clearAll(
                scope: PixAPRuntime.shared.auth.activeScopeSnapshot,
                clearAllScopes: true
            )
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func performClearAllHistory() {
        var firstError: Error?
        do {
            try NativeCoreService.shared.clearHistory()
        } catch {
            firstError = error
        }
        do {
            try PixAPRuntime.shared.novelHistoryStore.deleteAll()
            NovelSeriesLastReadStore.clearAllForCurrentAccount()
            NovelContinueReadingStore.shared.clearAll(
                scope: PixAPRuntime.shared.auth.activeScopeSnapshot,
                clearAllScopes: true
            )
        } catch {
            if firstError == nil { firstError = error }
        }
        if let firstError {
            NativeHUD.showError(firstError.localizedDescription)
        } else {
            PixAPHaptics.notification(.success)
        }
        fetchHistory(word: searchQuery)
    }

    func openNovelHistoryItem(novelId: Int) {
        PixAPNovelZoomPresenter.present(
            novelId: novelId,
            preloadedNovel: nil,
            from: self
        )
    }

    func deleteNovelHistoryItem(novelId: Int) {
        do {
            try PixAPRuntime.shared.novelHistoryStore.delete(novelId: novelId)
            NovelSeriesLastReadStore.removeNovel(novelId: novelId)
            NovelContinueReadingStore.shared.remove(
                novelId: novelId,
                scope: PixAPRuntime.shared.auth.activeScopeSnapshot,
                legacyHistoryProvider: { try PixAPRuntime.shared.novelHistoryStore.all() }
            )
            PixAPHaptics.notification(.success)
            fetchHistory(word: searchQuery)
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func loadFilteredNovelHistory(word: String) async -> (allRecords: [NovelHistoryRecord], filteredRecords: [NovelHistoryRecord]) {
        let records = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
        let settings = PixAPRuntime.shared.settings
        let hideSpoilerNovels = settings.filterHistoryEnabled && settings.spoilerFilterRule == .hide
        let baseRecords = hideSpoilerNovels ? records.filter { !HistoryEntry.hasSpoilerKeyword($0.title) } : records
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (records, baseRecords)
        }
        let needle = trimmed.lowercased()
        let translatedByTitle = await TranslationService.shared.lookupCachedTranslationsBatch(
            for: baseRecords.map(\.title)
        )
        let filtered = baseRecords.filter { rec in
            if rec.title.lowercased().contains(needle) { return true }
            let cleanTitle = rec.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if let translated = translatedByTitle[cleanTitle], translated.lowercased().contains(needle) {
                return true
            }
            if rec.userName.lowercased().contains(needle) { return true }
            if String(rec.novelId).contains(needle) { return true }
            return false
        }
        return (records, filtered)
    }
}

actor HistoryBookmarkBackfillCoordinator {
    static let shared = HistoryBookmarkBackfillCoordinator()

    struct Listener {
        let sessionKey: String
        var historyIds: Set<Int>
        let callback: @MainActor @Sendable ([Int]) -> Void
    }

    private var completedFullSweepSessions: Set<String> = []
    private var discoveredBySession: [String: Set<Int>] = [:]
    private var inFlightTasks: [String: Task<Void, Never>] = [:]
    private var listeners: [UUID: Listener] = [:]
    private var observersInstalled = false

    private func ensureObserversInstalled() {
        guard !observersInstalled else { return }
        observersInstalled = true
        NotificationCenter.default.addObserver(
            forName: .pixapIllustBookmarkDidChange,
            object: nil,
            queue: nil
        ) { notification in
            guard let illustId = notification.userInfo?["illustId"] as? Int,
                  let isBookmarked = notification.userInfo?["isBookmarked"] as? Bool else {
                return
            }
            Task {
                await HistoryBookmarkBackfillCoordinator.shared.recordExplicitBookmarkChange(
                    illustId: illustId,
                    isBookmarked: isBookmarked
                )
            }
        }
        NotificationCenter.default.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: nil
        ) { _ in
            Task {
                await HistoryBookmarkBackfillCoordinator.shared.cancelInactiveSessions()
            }
        }
    }

    func recordExplicitBookmarkChange(illustId: Int, isBookmarked: Bool) {
        guard !isBookmarked else { return }
        // Remove unbookmarked artworks immediately from cached discovery sets so later replays
        // can never resurrect a hollow heart back to red.
        for key in Array(discoveredBySession.keys) {
            discoveredBySession[key]?.remove(illustId)
        }
    }

    nonisolated static func sessionKey(
        for runtime: PixAPRuntime,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> String? {
        guard !runtime.isDemoMode,
              scope.accountStoreReadable,
              let uidStr = scope.userId,
              let uid = Int(uidStr),
              uid > 0 else {
            return nil
        }
        return "r\(runtime.runtimeInstanceID)|u\(uid)|e\(scope.epoch)"
    }

    func removeListener(id: UUID) {
        listeners.removeValue(forKey: id)
    }

    func cancelInactiveSessions() {
        let rt = PixAPRuntime.shared
        let liveKey = Self.sessionKey(for: rt, scope: rt.auth.activeScopeSnapshot)
        cancelOtherSessions(keeping: liveKey)
    }

    func cancelOtherSessions(keeping activeSessionKey: String?) {
        for (key, task) in inFlightTasks where key != activeSessionKey {
            task.cancel()
            inFlightTasks.removeValue(forKey: key)
        }
        if let activeSessionKey {
            completedFullSweepSessions = completedFullSweepSessions.filter { $0 == activeSessionKey }
            discoveredBySession = discoveredBySession.filter { $0.key == activeSessionKey }
            listeners = listeners.filter { $0.value.sessionKey == activeSessionKey }
        } else {
            completedFullSweepSessions.removeAll()
            discoveredBySession.removeAll()
            listeners.removeAll()
        }
    }

    func registerAndEnsureRunning(
        listenerId: UUID,
        historyIds: Set<Int>,
        runtime: PixAPRuntime,
        userId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        callback: @MainActor @Sendable @escaping ([Int]) -> Void
    ) async {
        ensureObserversInstalled()
        guard !runtime.isRetired,
              runtime.auth.activeScopeSnapshot.matchesActiveSession(expectedScope),
              let sessionKey = Self.sessionKey(for: runtime, scope: expectedScope) else {
            return
        }
        cancelOtherSessions(keeping: sessionKey)
        listeners[listenerId] = Listener(sessionKey: sessionKey, historyIds: historyIds, callback: callback)

        // Immediately replay any bookmarks already discovered during this session (e.g. after clearing search
        // or importing history backups), excluding any item explicitly unbookmarked in this session.
        if let known = discoveredBySession[sessionKey], !known.isEmpty {
            let accountKey = expectedScope.persistenceAccountKey
            let matched = historyIds.intersection(known).filter { id in
                guard let accountKey else { return true }
                return runtime.historyStore.latestSessionExplicitBookmarkState(accountKey: accountKey, illustId: id) != false
            }
            if !matched.isEmpty {
                await callback(Array(matched))
            }
        }

        guard !runtime.isRetired,
              runtime.auth.activeScopeSnapshot.matchesActiveSession(expectedScope),
              !completedFullSweepSessions.contains(sessionKey),
              inFlightTasks[sessionKey] == nil else {
            return
        }
        let task = Task<Void, Never> {
            await self.runFullSweep(
                sessionKey: sessionKey,
                runtime: runtime,
                userId: userId,
                expectedScope: expectedScope
            )
        }
        inFlightTasks[sessionKey] = task
    }

    private func runFullSweep(
        sessionKey: String,
        runtime: PixAPRuntime,
        userId: Int,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) async {
        var completedAll = true
        let passes: [(restrict: String, maxPages: Int)] = [("public", 5), ("private", 3)]
        outer: for pass in passes {
            var nextUrl: String?
            for _ in 0..<pass.maxPages {
                if Task.isCancelled || runtime.isRetired || !runtime.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) {
                    completedAll = false
                    break outer
                }
                do {
                    let resp = try await runtime.api.getUserBookmarks(
                        userId: userId,
                        restrict: pass.restrict,
                        nextURL: nextUrl,
                        expectedScope: expectedScope
                    )
                    guard !Task.isCancelled, !runtime.isRetired,
                          runtime.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) else {
                        completedAll = false
                        break outer
                    }
                    var newlyDiscovered: [Int] = []
                    let accountKey = expectedScope.persistenceAccountKey
                    for ill in resp.illusts where ill.isBookmarked {
                        if let accountKey,
                           runtime.historyStore.latestSessionExplicitBookmarkState(accountKey: accountKey, illustId: ill.id) == false {
                            discoveredBySession[sessionKey]?.remove(ill.id)
                            continue
                        }
                        if discoveredBySession[sessionKey, default: []].insert(ill.id).inserted {
                            newlyDiscovered.append(ill.id)
                        }
                    }
                    if !newlyDiscovered.isEmpty {
                        let newlySet = Set(newlyDiscovered)
                        let activeListeners = listeners.values.filter { $0.sessionKey == sessionKey }
                        for listener in activeListeners {
                            let matched = listener.historyIds.intersection(newlySet)
                            if !matched.isEmpty {
                                await listener.callback(Array(matched))
                            }
                        }
                    }
                    if let next = resp.nextUrl, !next.isEmpty {
                        nextUrl = next
                    } else {
                        break
                    }
                } catch {
                    completedAll = false
                    break
                }
            }
        }
        inFlightTasks.removeValue(forKey: sessionKey)
        if completedAll && !runtime.isRetired && runtime.auth.activeScopeSnapshot.matchesActiveSession(expectedScope) {
            completedFullSweepSessions.insert(sessionKey)
        }
    }
}

extension NativeCoreService {
    /// Background-syncs the signed-in user's recent Pixiv bookmarks (public + private) into `illust_bookmark_state`
    /// once per account session so artworks already bookmarked before v4 (or on another device) light up in History.
    func syncRecentBookmarksForHistoryIfNeeded(
        listenerId: UUID,
        historyIds: Set<Int>,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        onDiscoveredBookmarked: @MainActor @Sendable @escaping ([Int]) -> Void
    ) async {
        let rt = self.runtime
        guard !rt.isDemoMode,
              !historyIds.isEmpty,
              rt.auth.activeScopeSnapshot.matchesActiveSession(expectedScope),
              let uidStr = expectedScope.userId,
              let uid = Int(uidStr),
              uid > 0 else {
            return
        }
        await HistoryBookmarkBackfillCoordinator.shared.registerAndEnsureRunning(
            listenerId: listenerId,
            historyIds: historyIds,
            runtime: rt,
            userId: uid,
            expectedScope: expectedScope,
            callback: onDiscoveredBookmarked
        )
    }

    func fetchHistory(query: String = "") async -> HistorySnapshot {
        let rt = self.runtime
        if rt.isDemoMode {
            await rt.ensureDemoHistorySyncedIfNeeded()
        }
        let scope = rt.auth.activeScopeSnapshot
        let capturedBookmarkSeq = rt.historyStore.currentBookmarkMutationSequence()
        let records = await Self.filteredIllustHistoryRecords(query: query, store: rt.historyStore)
        let persistedBookmarks: [Int: Bool]
        if let accountKey = scope.persistenceAccountKey {
            persistedBookmarks = (try? rt.historyStore.bookmarkStates(forAccountKey: accountKey)) ?? [:]
        } else {
            persistedBookmarks = [:]
        }
        let cachedBookmarks = await rt.api.cachedBookmarkStates(
            ids: records.map(\.illustId),
            expectedScope: scope
        )
        let demoBookmarks: Set<Int> = rt.isDemoMode ? await rt.demo.bookmarkedIds() : []
        let items: [HistoryEntry] = records.map { rec in
            let (p, u) = resolveLocalOrRemote(rec.pictureUrl, runtime: rt)
            let bookmarkState: Bool?
            let verifiedInSession: Bool
            if rt.isDemoMode {
                bookmarkState = demoBookmarks.contains(rec.illustId)
                verifiedInSession = true
            } else if let cached = cachedBookmarks[rec.illustId] {
                bookmarkState = cached
                verifiedInSession = true
            } else if let accountKey = scope.persistenceAccountKey,
                      let explicit = rt.historyStore.latestSessionExplicitBookmarkState(
                          accountKey: accountKey,
                          illustId: rec.illustId
                      ) {
                bookmarkState = explicit
                verifiedInSession = true
            } else if let persisted = persistedBookmarks[rec.illustId] {
                bookmarkState = persisted
                verifiedInSession = false
            } else {
                bookmarkState = nil
                verifiedInSession = false
            }
            return HistoryEntry(
                id: rec.illustId,
                title: rec.title ?? "#\(rec.illustId)",
                authorName: rec.userName ?? "",
                authorId: rec.userId,
                imagePath: p,
                imageUrl: u ?? "",
                visitedAtMs: Int(rec.time),
                xRestrict: rec.xRestrict,
                illustAIType: rec.illustAIType,
                sanityLevel: rec.sanityLevel,
                bookmarkState: bookmarkState,
                isBookmarkVerifiedInSession: verifiedInSession
            )
        }
        let cfg = await MainActor.run { self.currentDisplayConfig() }
        return HistorySnapshot(
            config: cfg,
            items: items,
            scope: scope,
            capturedBookmarkSeq: capturedBookmarkSeq
        )
    }

    /// Filters illustration browsing history by original title, locally cached translated title,
    /// author name, or artwork ID without triggering any network requests.
    static func filteredIllustHistoryRecords(query: String, store: IllustHistoryStore) async -> [IllustHistoryRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let allRecords = (try? store.all(newestFirst: true)) ?? []
        guard !trimmed.isEmpty else { return allRecords }
        let needle = trimmed.lowercased()
        let translatedByTitle = await TranslationService.shared.lookupCachedTranslationsBatch(
            for: allRecords.compactMap(\.title)
        )
        return allRecords.filter { rec in
            if let rawTitle = rec.title {
                if rawTitle.lowercased().contains(needle) { return true }
                let clean = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                if let translated = translatedByTitle[clean], translated.lowercased().contains(needle) {
                    return true
                }
            }
            if let author = rec.userName, author.lowercased().contains(needle) { return true }
            if String(rec.illustId).contains(needle) { return true }
            return false
        }
    }
}

extension HistoryEntry {
    static func hasSpoilerKeyword(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("ネタバレ")
            || lower.contains("spoiler")
            || lower.contains("剧透")
            || lower.contains("劇透")
            || lower.contains("스포일러")
    }

    var asCardItem: ArtworkCardItem {
        asCardItem(isBookmarked: isBookmarked, maskMode: "show")
    }

    func asCardItem(isBookmarked: Bool, maskMode: String = "show") -> ArtworkCardItem {
        let isNsfw = xRestrict > 0
        let isR18G = xRestrict >= 2
        let isAI = illustAIType == 2
        return ArtworkCardItem(
            id: id,
            title: title.isEmpty ? "#\(id)" : title,
            authorName: authorName,
            authorId: authorId,
            imagePath: imagePath,
            imageUrl: imageUrl.isEmpty ? nil : imageUrl,
            width: 1000,
            height: 1080,
            pageCount: 1,
            isBookmarked: isBookmarked,
            isAI: isAI,
            isUgoira: false,
            isMuted: false,
            isNsfw: isNsfw,
            tags: [],
            maskMode: maskMode,
            isR18G: isR18G
        )
    }
}

final class HistorySectionHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "HistorySectionHeaderView"
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textColor = .secondaryLabel
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String) {
        label.text = title
    }
}

/// SwiftUI wrapper so `HistoryViewController` mounts natively inside
/// `MoreRootView`'s `NavigationStack` (on iPhone) and `NavigationSplitView`
/// secondary column (on iPad) with a clean toolbar Clear button.
struct NativeHistoryContainerView: View {
    private enum PendingClearAction: Identifiable {
        case illust
        case novel
        case all

        var id: Int {
            switch self {
            case .illust: return 0
            case .novel: return 1
            case .all: return 2
            }
        }
    }

    let title: String
    @State private var controllerRef = WeakBox<HistoryViewController>()
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var toolbarState = HistoryViewController.ToolbarState(
        isUnlocked: false,
        hasIllustHistory: false,
        hasNovelHistory: false
    )
    @State private var pendingClearAction: PendingClearAction?

    private func clearTitle(for action: PendingClearAction) -> String {
        switch action {
        case .illust:
            return PixAPL10n.text("history_clear_illusts", language: language, fallback: "清空插画")
        case .novel:
            return PixAPL10n.text("history_clear_novels", language: language, fallback: "清空小说")
        case .all:
            return PixAPL10n.text("history_clear_all_option", language: language, fallback: "清空全部历史")
        }
    }

    private func clearMessage(for action: PendingClearAction) -> String {
        switch action {
        case .illust:
            return PixAPL10n.text("history_clear_illusts_confirm", language: language, fallback: "确定要清空全部插画与漫画浏览记录吗？此操作无法撤销。")
        case .novel:
            return PixAPL10n.text("history_clear_novels_confirm", language: language, fallback: "确定要清空全部小说浏览记录吗？此操作无法撤销。")
        case .all:
            return PixAPL10n.text("history_clear_all_confirm", language: language, fallback: "确定要清空全部浏览记录吗？此操作无法撤销。")
        }
    }

    var body: some View {
        HistoryControllerRepresentable(box: controllerRef, toolbarState: $toolbarState)
            .ignoresSafeArea()
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar {
                // 用户决策：历史记录右上角放无字圆形图标按钮（搜索 + 更多三点），更多展开三项清空选项；未解锁时隐藏/禁用。
                if toolbarState.isUnlocked {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            controllerRef.value?.toggleSearchBar()
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel(PixAPL10n.text("search", language: language, fallback: "搜索"))

                        Menu {
                            Button(role: .destructive) { pendingClearAction = .illust } label: {
                                Label(PixAPL10n.text("history_clear_illusts", language: language, fallback: "清空插画"), systemImage: "photo")
                            }
                            .disabled(!toolbarState.hasIllustHistory)

                            Button(role: .destructive) { pendingClearAction = .novel } label: {
                                Label(PixAPL10n.text("history_clear_novels", language: language, fallback: "清空小说"), systemImage: "book")
                            }
                            .disabled(!toolbarState.hasNovelHistory)

                            Button(role: .destructive) { pendingClearAction = .all } label: {
                                Label(PixAPL10n.text("history_clear_all_option", language: language, fallback: "清空全部历史"), systemImage: "trash")
                            }
                            .disabled(!toolbarState.canClearHistory)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .disabled(!toolbarState.canClearHistory)
                        .accessibilityLabel(PixAPL10n.text("history_clear_title", language: language, fallback: "清空历史记录"))
                    }
                }
            }
            .alert(
                pendingClearAction.map { clearTitle(for: $0) } ?? "",
                isPresented: Binding(
                    get: { pendingClearAction != nil },
                    set: { if !$0 { pendingClearAction = nil } }
                ),
                presenting: pendingClearAction
            ) { action in
                Button(PixAPL10n.text("cancel", language: language, fallback: "取消"), role: .cancel) {
                    pendingClearAction = nil
                }
                Button(clearTitle(for: action), role: .destructive) {
                    switch action {
                    case .illust:
                        controllerRef.value?.performClearIllustHistory()
                    case .novel:
                        controllerRef.value?.performClearNovelHistory()
                    case .all:
                        controllerRef.value?.performClearAllHistory()
                    }
                    pendingClearAction = nil
                }
            } message: { action in
                Text(clearMessage(for: action))
            }
            .onAppear {
                language = PixAPRuntime.shared.settings.language
                if let vc = controllerRef.value {
                    toolbarState = vc.toolbarState
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
                language = PixAPRuntime.shared.settings.language
            }
            .environment(\.locale, Locale(identifier: language.localeIdentifier))
    }
}

private final class WeakBox<T: AnyObject> {
    weak var value: T?
}

private struct HistoryControllerRepresentable: UIViewControllerRepresentable {
    let box: WeakBox<HistoryViewController>
    @Binding var toolbarState: HistoryViewController.ToolbarState

    func makeUIViewController(context: Context) -> HistoryViewController {
        let vc = HistoryViewController()
        box.value = vc
        vc.onToolbarStateChanged = { state in
            DispatchQueue.main.async {
                if toolbarState != state {
                    toolbarState = state
                }
            }
        }
        return vc
    }

    func updateUIViewController(_ uiViewController: HistoryViewController, context: Context) {
        box.value = uiViewController
        uiViewController.onToolbarStateChanged = { state in
            DispatchQueue.main.async {
                if toolbarState != state {
                    toolbarState = state
                }
            }
        }
    }
}
