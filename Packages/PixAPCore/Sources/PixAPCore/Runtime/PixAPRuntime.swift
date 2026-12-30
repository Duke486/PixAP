import Foundation
import os
#if canImport(Darwin)
import Darwin
#endif
#if canImport(UIKit)
import UIKit
#endif

/// Immutable, thread-safe snapshot of active mute rules, 4-dimension content filters, and account email
/// for zero-hop batch filtering of feed pages (eliminating N+1 `AuthSessionManager` actor hops).
public struct MuteFilterSnapshot: Sendable {
    public let r18Rule: ContentFilterRule
    public let r18gRule: ContentFilterRule
    public let spoilerRule: ContentFilterRule
    public let aiRule: ContentFilterRule
    public let banAIEnabled: Bool
    public let muteSnapshot: MuteStore.MuteSnapshot
    public let accountEmail: String?
    public let filterJunkContent: Bool
    public let aiFilterEngineActive: Bool
    public let translationSnapshot: TranslationConfigSnapshot?

    public init(
        r18Rule: ContentFilterRule,
        r18gRule: ContentFilterRule,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        banAIEnabled: Bool,
        muteSnapshot: MuteStore.MuteSnapshot,
        accountEmail: String?,
        filterJunkContent: Bool = false,
        aiFilterEngineActive: Bool = false,
        translationSnapshot: TranslationConfigSnapshot? = nil
    ) {
        self.r18Rule = r18Rule
        self.r18gRule = r18gRule
        self.spoilerRule = spoilerRule
        self.aiRule = aiRule
        self.banAIEnabled = banAIEnabled
        self.muteSnapshot = muteSnapshot
        self.accountEmail = accountEmail
        self.filterJunkContent = filterJunkContent
        self.aiFilterEngineActive = aiFilterEngineActive
        self.translationSnapshot = translationSnapshot
    }

    private func canUseRemoteAI(isSensitive: Bool) -> Bool {
        guard aiFilterEngineActive, let translationSnapshot, translationSnapshot.isRemoteAIConfiguredForFilter else {
            return false
        }
        switch translationSnapshot.routeDecision(isSensitive: isSensitive) {
        case .usePrimary, .useSecondary:
            return true
        case .blockedByPolicy, .secondaryNotConfigured:
            return false
        }
    }

    public func evaluateContentFilter(for illust: PixivIllust, allowAI: Bool = false) -> ContentFilterDecision {
        illust.evaluateContentFilter(
            r18Rule: r18Rule,
            r18gRule: r18gRule,
            spoilerRule: spoilerRule,
            aiRule: aiRule,
            allowAI: allowAI
        )
    }

    public func isMuted(_ illust: PixivIllust, allowAI: Bool = false) -> Bool {
        if illust.isMuted { return true }
        if evaluateContentFilter(for: illust, allowAI: allowAI) == .hide {
            return true
        }
        if filterJunkContent {
            let canRemote = canUseRemoteAI(isSensitive: illust.isNsfw)
            let eval = JunkContentScorer.evaluate(
                illust: illust,
                aiEngineEnabled: aiFilterEngineActive,
                canUseRemoteAI: canRemote
            )
            if eval.disposition == .blockLocal {
                SmartFilterStatsStore.shared.record(reviewed: 1, junkBlocked: 1)
                SmartFilterStatsStore.shared.recordBlockedWork(
                    kind: .illust,
                    id: illust.id,
                    title: illust.title,
                    caption: illust.caption,
                    category: .junk
                )
                return true
            }
            if eval.disposition == .allow {
                SmartFilterStatsStore.shared.record(reviewed: 1)
            }
        }
        return muteSnapshot.isMuted(
            illustId: illust.id,
            userId: illust.user.id,
            tags: illust.tags.map { ($0.name, $0.translatedName) },
            isAI: illust.isAI,
            banAIEnabled: banAIEnabled && !allowAI
        )
    }

    public func evaluateContentFilter(for novel: PixivNovel, allowAI: Bool = false) -> ContentFilterDecision {
        novel.evaluateContentFilter(
            r18Rule: r18Rule,
            r18gRule: r18gRule,
            spoilerRule: spoilerRule,
            aiRule: aiRule,
            allowAI: allowAI
        )
    }

    public func isMuted(_ novel: PixivNovel, allowAI: Bool = false) -> Bool {
        if novel.isMuted { return true }
        if evaluateContentFilter(for: novel, allowAI: allowAI) == .hide {
            return true
        }
        if muteSnapshot.isNovelMuted(title: novel.title, seriesTitle: novel.series.title, caption: novel.caption) {
            return true
        }
        if filterJunkContent {
            let canRemote = canUseRemoteAI(isSensitive: novel.isR18)
            let eval = JunkContentScorer.evaluate(
                novel: novel,
                aiEngineEnabled: aiFilterEngineActive,
                canUseRemoteAI: canRemote
            )
            if eval.disposition == .blockLocal {
                SmartFilterStatsStore.shared.record(reviewed: 1, junkBlocked: 1)
                SmartFilterStatsStore.shared.recordBlockedWork(
                    kind: .novel,
                    id: novel.id,
                    title: novel.title,
                    caption: novel.caption,
                    category: .junk
                )
                return true
            }
            if eval.disposition == .allow {
                SmartFilterStatsStore.shared.record(reviewed: 1)
            }
        }
        return muteSnapshot.isMuted(
            illustId: -1,
            userId: novel.user.id,
            tags: novel.tags.map { ($0.name, $0.translatedName) },
            isAI: novel.isAI,
            banAIEnabled: banAIEnabled && !allowAI
        )
    }

    public func isUserMuted(userId: Int) -> Bool {
        muteSnapshot.isUserMuted(userId: userId)
    }

    public func isTagMuted(name: String, translatedName: String? = nil) -> Bool {
        muteSnapshot.isTagMuted(name: name, translatedName: translatedName)
    }

    public func filterMuted(_ illusts: [PixivIllust], allowAI: Bool = false) -> [PixivIllust] {
        illusts.filter { !isMuted($0, allowAI: allowAI) }
    }
}

/// Central pure-Swift application runtime coordinating storage, network, auth, API,
/// image pipeline, downloads, Ugoira, Widget publishing, and DemoMode isolation.
public final class PixAPRuntime: @unchecked Sendable {
    // Use `NSLock` instead of `OSAllocatedUnfairLock` because runtime initialization performs
    // directory setup, SQLite/UserDefaults migrations, and Keychain/network wiring.
    private static let sharedLock = NSLock()
    nonisolated(unsafe) private static var _shared: PixAPRuntime?

    private static let deviceIdiomLock = NSLock()
    nonisolated(unsafe) private static var cachedIsPadDevice: Bool?

    private static func resolveIsPadDevice() -> Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #elseif canImport(UIKit)
        if let cached = deviceIdiomLock.withLock({ cachedIsPadDevice }) {
            return cached
        }
        if Thread.isMainThread {
            let isPad = MainActor.assumeIsolated {
                let idiom = UIDevice.current.userInterfaceIdiom
                return idiom == .pad || idiom == .mac
            }
            deviceIdiomLock.withLock { cachedIsPadDevice = isPad }
            return isPad
        }
        // Safe non-MainActor fallback (avoids calling @MainActor `UIDevice.current` off-main or deadlocking on `DispatchQueue.main.sync`).
        if let simModel = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simModel.hasPrefix("iPad") || simModel.hasPrefix("Mac")
        }
        #if canImport(Darwin)
        var size: size_t = 0
        if sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 {
            var machine = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 {
                let model = String(cString: machine)
                return model.hasPrefix("iPad") || model.hasPrefix("Mac")
            }
        }
        #endif
        return false
        #else
        return true
        #endif
    }

    public static var shared: PixAPRuntime {
        sharedLock.withLock {
            if let existing = _shared { return existing }
            let instance = PixAPRuntime()
            _shared = instance
            return instance
        }
    }

    /// Rebuilds the shared runtime after toggling DemoMode (switches seamlessly between
    /// `<Documents>/` + `pixap.*` and `<Documents>/demo/` + `pixap.demo.*`).
    @discardableResult
    public static func resetShared(demoMode: Bool? = nil) -> PixAPRuntime {
        let replacement = PixAPRuntime(demoModeOverride: demoMode)
        let old: PixAPRuntime? = sharedLock.withLock {
            let previous = _shared
            _shared = replacement
            return previous
        }
        if let old {
            old.retiredState.withLock { $0 = true }
            old.historyStore.retire()
            old.subscriptionListStore.retire()
            old.glanceStore.retire()
            old.widgetPublisher.retire()
            old.closeAllDatabases()
            Task.detached(priority: .utility) {
                await old.downloads.cancelAllActive()
                await old.network.closeSessions()
            }
        }
        replacement.bootstrap()
        return replacement
    }

    private static let nextRuntimeInstanceIDLock = OSAllocatedUnfairLock<UInt64>(initialState: 0)
    public let runtimeInstanceID: UInt64
    private let demoHistorySyncState = OSAllocatedUnfairLock<(synced: Bool, task: Task<Void, Never>?)>(initialState: (false, nil))
    private let retiredState = OSAllocatedUnfairLock<Bool>(initialState: false)
    public var isRetired: Bool { retiredState.withLock { $0 } }

    public let locations: StorageLocations
    public let settings: AppSettingsStore
    public let accountStore: AccountStore
    public let muteStore: MuteStore
    public let historyStore: IllustHistoryStore
    public let tagHistoryStore: TagHistoryStore
    public let kvStore: KeyValueStore
    public let taskStore: DownloadTaskStore
    public let glanceStore: GlanceIllustStore
    public let novelHistoryStore: NovelHistoryStore
    public let novelViewerStore: NovelViewerStore
    public let novelBookmarkStore: NovelLocalBookmarkStore
    public let bookmarkTagIndexStore: LocalBookmarkTagIndexStore
    public let subscriptionListStore: SubscriptionListStore
    public let feedArtistCacheStore: FeedArtistCacheStore
    public let mangaContinueReadingStore: MangaContinueReadingStore
    public let browsingStatsStore: BrowsingStatsStore
    /// Physically isolated mock statistics database used only when Debug Menu's
    /// "Temporarily replace with rich mock statistics" toggle is active (never touches real user stats).
    public let mockBrowsingStatsStore: BrowsingStatsStore

    public let hoster: HosterStore
    public let network: PixivNetworkEngine
    public let auth: AuthSessionManager
    public let demo: DemoCatalog
    public let api: PixivAPIClient
    public let board: BoardClient
    public let imagePipeline: PixAPImagePipeline
    public let downloads: DownloadManager
    public let ugoira: UgoiraEngine
    public let widgetPublisher: WidgetTimelinePublisher

    public var isDemoMode: Bool { settings.isDemoMode }

    public init(
        demoModeOverride: Bool? = nil,
        defaults: UserDefaults = .standard,
        documentsDirectory: URL? = nil,
        appGroupDirectory: URL? = nil,
        cachesDirectory: URL? = nil,
        credentialVault: (any AccountCredentialVault)? = nil,
        isPadDevice: Bool? = nil,
        demoShuffledArtworksOverride: [DemoGalleryItem]? = nil
    ) {
        self.runtimeInstanceID = Self.nextRuntimeInstanceIDLock.withLock { id in
            id &+= 1
            return id
        }
        let isPad = isPadDevice ?? Self.resolveIsPadDevice()
        let demoActive = demoModeOverride ?? AppSettingsStore.isDemoModeEnabled(defaults: defaults)
        self.locations = StorageLocations(
            documentsDirectory: documentsDirectory,
            demoMode: demoActive,
            appGroupDirectory: appGroupDirectory,
            cachesDirectory: cachesDirectory
        )
        self.settings = AppSettingsStore(
            defaults: defaults,
            appGroupDefaults: AppSettingsStore.defaultAppGroupDefaults(),
            isDemoMode: demoActive,
            isPadDevice: isPad
        )
        self.accountStore = AccountStore(locations: locations, credentialVault: credentialVault)
        self.muteStore = MuteStore(locations: locations)
        self.historyStore = IllustHistoryStore(locations: locations)
        self.tagHistoryStore = TagHistoryStore(locations: locations)
        self.kvStore = KeyValueStore(locations: locations)
        self.taskStore = DownloadTaskStore(locations: locations)
        self.glanceStore = GlanceIllustStore(locations: locations, appGroupDefaults: settings.appGroupDefaults)
        self.novelHistoryStore = NovelHistoryStore(locations: locations)
        self.novelViewerStore = NovelViewerStore(locations: locations)
        self.novelBookmarkStore = NovelLocalBookmarkStore(locations: locations)
        self.bookmarkTagIndexStore = LocalBookmarkTagIndexStore(locations: locations)
        self.subscriptionListStore = SubscriptionListStore(locations: locations)
        self.feedArtistCacheStore = FeedArtistCacheStore(defaults: defaults)
        self.mangaContinueReadingStore = MangaContinueReadingStore(defaults: defaults)
        self.browsingStatsStore = BrowsingStatsStore(locations: locations)
        let mockStatsPath = locations.cachesDirectory
            .appendingPathComponent("browsing_stats_debug_mock.db")
            .path
        self.mockBrowsingStatsStore = BrowsingStatsStore(path: mockStatsPath)

        self.hoster = HosterStore(settings: settings)
        self.network = PixivNetworkEngine(settings: settings, hoster: hoster)
        self.auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: network)
        self.demo = DemoCatalog(
            shuffledArtworks: demoShuffledArtworksOverride,
            bookmarkPersistenceURL: demoActive
                ? locations.databaseDirectory.appendingPathComponent("demo_bookmarks.json")
                : nil
        )
        self.api = PixivAPIClient(
            network: network,
            auth: auth,
            settings: settings,
            demo: demo,
            historyStore: historyStore
        )
        self.board = BoardClient(settings: settings)
        self.imagePipeline = PixAPImagePipeline(locations: locations, settings: settings, network: network)
        self.downloads = DownloadManager(
            taskStore: taskStore,
            settings: settings,
            network: network,
            imagePipeline: imagePipeline
        )
        self.ugoira = UgoiraEngine(
            locations: locations,
            settings: settings,
            api: api,
            network: network,
            imagePipeline: imagePipeline
        )
        self.widgetPublisher = WidgetTimelinePublisher(
            glanceStore: glanceStore,
            settings: settings,
            muteStore: muteStore,
            imagePipeline: imagePipeline,
            auth: auth,
            api: api
        )
    }

    /// Non-blocking launch bootstrap for `AppDelegate`: offloads SQLite mute loads,
    /// pre-migration account backups, and DemoMode seeding off the main thread so Frame 0 renders immediately.
    /// (`MuteStore` still lazily loads synchronously on demand if queried before the background task completes.)
    public func bootstrapBackground() {
        let accountStore = self.accountStore
        let muteStore = self.muteStore
        let settings = self.settings
        let browsingStatsStore = self.browsingStatsStore
        let imagePipeline = self.imagePipeline
        let hoster = self.hoster
        let network = self.network
        let downloads = self.downloads
        let isDemo = settings.isDemoMode
        Task.detached(priority: .userInitiated) { [weak self] in
            accountStore.ensurePreMigrationBackupIfNeeded()
            try? muteStore.reload()
            if isDemo {
                await self?.ensureDemoHistorySyncedIfNeeded()
                guard let self, !self.isRetired else { return }
                muteStore.seedDemoSamplesIfNeeded(settings: settings)
                browsingStatsStore.seedDemoStatsIfNeeded()
                browsingStatsStore.seedDemoStatsIfNeeded(targetAccountKey: BrowsingStatsAccountScope.guestKey)
                guard !self.isRetired else { return }
                self.subscriptionListStore.seedDemoListsIfNeeded(accountKey: BrowsingStatsAccountScope.key(forUserId: "1"))
                self.subscriptionListStore.seedDemoListsIfNeeded(accountKey: BrowsingStatsAccountScope.guestKey)
                await imagePipeline.pruneDemoGalleryCacheIfNeeded()
            } else {
                Task.detached(priority: .utility) {
                    await hoster.refreshImageHostsIfNeeded(using: network)
                }
                Task.detached(priority: .utility) {
                    await downloads.restorePersistedQueueIfNeeded()
                }
                Task.detached(priority: .background) {
                    await imagePipeline.pruneDiskCacheIfNeeded()
                }
                Task.detached(priority: .utility) { [weak self] in
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard let self, !self.isRetired else { return }
                    await self.widgetPublisher.seedMissingSourcesIfNeeded()
                }
            }
        }
    }

    public func bootstrap() {
        accountStore.ensurePreMigrationBackupIfNeeded()
        try? muteStore.reload()
        if settings.isDemoMode {
            muteStore.seedDemoSamplesIfNeeded(settings: settings)
            Task.detached(priority: .utility) { [weak self, browsingStatsStore, imagePipeline] in
                guard self?.isRetired != true else { return }
                await self?.ensureDemoHistorySyncedIfNeeded()
                guard self?.isRetired != true else { return }
                browsingStatsStore.seedDemoStatsIfNeeded()
                guard self?.isRetired != true else { return }
                browsingStatsStore.seedDemoStatsIfNeeded(targetAccountKey: BrowsingStatsAccountScope.guestKey)
                guard let self, !self.isRetired else { return }
                self.subscriptionListStore.seedDemoListsIfNeeded(accountKey: BrowsingStatsAccountScope.key(forUserId: "1"))
                self.subscriptionListStore.seedDemoListsIfNeeded(accountKey: BrowsingStatsAccountScope.guestKey)
                await imagePipeline.pruneDemoGalleryCacheIfNeeded()
            }
        } else {
            Task.detached(priority: .utility) { [hoster, network] in
                await hoster.refreshImageHostsIfNeeded(using: network)
            }
            Task.detached(priority: .utility) { [downloads] in
                await downloads.restorePersistedQueueIfNeeded()
            }
            Task.detached(priority: .background) { [imagePipeline] in
                await imagePipeline.pruneDiskCacheIfNeeded()
            }
            Task.detached(priority: .utility) { [weak self] in
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                guard let self, !self.isRetired else { return }
                await self.widgetPublisher.seedMissingSourcesIfNeeded()
            }
        }
    }

    public func closeAllDatabases() {
        accountStore.close()
        muteStore.close()
        historyStore.close()
        tagHistoryStore.close()
        kvStore.close()
        taskStore.close()
        glanceStore.close()
        novelHistoryStore.close()
        novelViewerStore.close()
        bookmarkTagIndexStore.close()
        subscriptionListStore.close()
        novelBookmarkStore.close()
        browsingStatsStore.close()
        mockBrowsingStatsStore.close()
    }

    /// Store presented by the Statistics UI (transparently switches to isolated mock DB when Debug toggle is ON).
    public var activeStatsDisplayStore: BrowsingStatsStore {
        settings.debugMockBrowsingStatsEnabled ? mockBrowsingStatsStore : browsingStatsStore
    }

    /// Canonical account scope key for account-isolated stores (logged-in user ID or guest key).
    public var activeAccountKey: String {
        BrowsingStatsAccountScope.key(forUserId: auth.activeScopeSnapshot.userId)
    }

    // MARK: - High-Level Actions Used Across All Native Screens

    /// Explicitly sets bookmark state for an artwork.
    /// When `bookmarked == true`:
    /// - `forcePrivate == true` strictly bookmarks privately;
    /// - `forcePrivate == false` strictly bookmarks publicly (never falls back to `settings.defaultPrivateLike`);
    /// - `forcePrivate == nil` follows `settings.defaultPrivateLike`.
    @discardableResult
    public func setBookmarked(
        illustId: Int,
        bookmarked: Bool,
        forcePrivate: Bool? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> Bool {
        let effectiveScope = expectedScope ?? auth.activeScopeSnapshot
        if let expectedScope, !auth.activeScopeSnapshot.matchesActiveSession(expectedScope) {
            throw CancellationError()
        }
        if !bookmarked {
            try await api.postUnlikeIllust(id: illustId, expectedScope: effectiveScope)
            return false
        }
        let cached = await api.cachedIllust(id: illustId, expectedScope: effectiveScope)
        let isPrivate = forcePrivate ?? settings.defaultPrivateLike
        let restrict = isPrivate ? "private" : "public"
        let tags: [String]? = settings.autoTagWhenStar ? cached?.tags.map(\.name) : nil
        try await api.postLikeIllust(
            id: illustId,
            restrict: restrict,
            tags: tags,
            expectedScope: effectiveScope
        )
        guard auth.activeScopeSnapshot.matchesActiveSession(effectiveScope) else {
            return true
        }
        if settings.followAfterStar, let authorId = cached?.user.id, authorId > 0 {
            try? await api.postFollowUser(userId: authorId, restrict: restrict)
        }
        if settings.saveAfterStar {
            _ = try? await saveArtwork(illustId: illustId, pageIndex: 0)
        }
        return true
    }

    /// Toggles bookmark state for an artwork (respecting `defaultPrivateLike`, `autoTagWhenStar`,
    /// `saveAfterStar`, and `followAfterStar`). Returns the new `isBookmarked` state.
    /// Passing `currentlyBookmarked == nil` when the artwork is not in the live session cache
    /// verifies the authoritative server state via `getIllustDetail` before mutating.
    @discardableResult
    public func toggleBookmark(
        illustId: Int,
        currentlyBookmarked: Bool? = nil,
        forcePrivate: Bool? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async throws -> Bool {
        let effectiveScope = expectedScope ?? auth.activeScopeSnapshot
        if let expectedScope, !auth.activeScopeSnapshot.matchesActiveSession(expectedScope) {
            throw CancellationError()
        }
        if let forcePrivate {
            return try await setBookmarked(
                illustId: illustId,
                bookmarked: true,
                forcePrivate: forcePrivate,
                expectedScope: effectiveScope
            )
        }
        let wasBookmarked: Bool
        if let currentlyBookmarked {
            wasBookmarked = currentlyBookmarked
        } else if settings.isDemoMode {
            wasBookmarked = await demo.isBookmarked(illustId)
        } else if let cached = await api.cachedIllust(id: illustId, expectedScope: effectiveScope) {
            wasBookmarked = cached.isBookmarked
        } else if let accountKey = effectiveScope.persistenceAccountKey,
                  let explicit = historyStore.latestSessionExplicitBookmarkState(accountKey: accountKey, illustId: illustId) {
            wasBookmarked = explicit
        } else {
            let detail = try await api.getIllustDetail(
                id: illustId,
                preferCache: false,
                expectedScope: effectiveScope
            )
            wasBookmarked = detail.isBookmarked
        }

        return try await setBookmarked(
            illustId: illustId,
            bookmarked: !wasBookmarked,
            forcePrivate: nil,
            expectedScope: effectiveScope
        )
    }

    public func saveArtwork(illustId: Int, pageIndex: Int = 0, forceRetry: Bool = false) async throws -> EnqueueSaveOutcome {
        let requestScope = auth.activeScopeSnapshot
        let illust = try await api.getIllustDetail(id: illustId, preferCache: true, expectedScope: requestScope)
        let outcome = try await downloads.enqueue(illust: illust, pageIndex: pageIndex, forceRetry: forceRetry)
        if settings.starAfterSave && !illust.isBookmarked {
            let restrict = settings.defaultPrivateLike ? "private" : "public"
            try? await api.postLikeIllust(id: illustId, restrict: restrict, expectedScope: requestScope)
        }
        return outcome
    }

    public func saveAllPages(illustId: Int) async throws -> Int {
        let requestScope = auth.activeScopeSnapshot
        let illust = try await api.getIllustDetail(id: illustId, preferCache: true, expectedScope: requestScope)
        let added = try await downloads.enqueueAllPages(illust: illust)
        if settings.starAfterSave && !illust.isBookmarked {
            let restrict = settings.defaultPrivateLike ? "private" : "public"
            try? await api.postLikeIllust(id: illustId, restrict: restrict, expectedScope: requestScope)
        }
        return added
    }

    /// Runs `syncDemoHistoryToCurrentCatalog()` at most once per DemoMode session (single-flight),
    /// ensuring persisted history rows are rekeyed to the new shuffled slots BEFORE any new
    /// `recordHistory` write can overwrite an old slot's `illust_id`.
    public func ensureDemoHistorySyncedIfNeeded() async {
        guard settings.isDemoMode, !isRetired else { return }
        let existingOrNew: Task<Void, Never>? = demoHistorySyncState.withLock { state in
            if state.synced { return nil }
            if let existing = state.task { return existing }
            let task = Task<Void, Never> { [weak self] in
                guard let self else { return }
                await self.syncDemoHistoryToCurrentCatalog()
                self.demoHistorySyncState.withLock { s in
                    s.synced = true
                    s.task = nil
                }
            }
            state.task = task
            return task
        }
        await existingOrNew?.value
    }

    /// Rekeys persisted DemoMode history records to match this session's shuffled artwork slot IDs
    /// so History cards, Detail, and Bookmarks list stay aligned with the exact same artwork across restarts.
    public func syncDemoHistoryToCurrentCatalog() async {
        guard settings.isDemoMode, !isRetired else { return }
        let expectedEpoch = historyStore.currentClearEpoch
        let accountKey = auth.activeScopeSnapshot.persistenceAccountKey
        let bookmarkedIds = await demo.bookmarkedIds()
        let sequence = await demo.currentArtworkSequence()
        let count = max(1, sequence.count)
        var slotByFile: [String: Int] = [:]
        slotByFile.reserveCapacity(sequence.count)
        for (idx, item) in sequence.enumerated() {
            slotByFile[item.file] = idx + 1
        }
        try? historyStore.rekeyDemoRecords(
            accountKey: accountKey,
            bookmarkedIds: bookmarkedIds,
            expectedClearEpoch: expectedEpoch
        ) { rec in
            if DemoCatalog.isFixedNonShuffledDemoId(rec.illustId) {
                return rec.illustId
            }
            let file: String
            if let url = URL(string: rec.pictureUrl), !url.lastPathComponent.isEmpty {
                file = url.lastPathComponent
            } else {
                file = (rec.pictureUrl as NSString).lastPathComponent
            }
            guard let baseSlot = slotByFile[file] else { return rec.illustId }
            let cycle = max(0, rec.illustId - 1) / count
            return baseSlot + cycle * count
        }
        demoHistorySyncState.withLock { $0.synced = true }
    }

    public func recordHistory(
        illust: PixivIllust,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        capturedBookmarkSeq: UInt64? = nil
    ) {
        guard !isRetired else { return }
        let scope = expectedScope ?? auth.activeScopeSnapshot
        guard auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
        let expectedEpoch = historyStore.currentClearEpoch
        let capturedSeq = capturedBookmarkSeq ?? historyStore.currentBookmarkMutationSequence()
        let accountKey = scope.persistenceAccountKey
        let record = IllustHistoryRecord(
            illustId: illust.id,
            userId: illust.user.id,
            pictureUrl: illust.imageUrls.squareMedium.isEmpty ? illust.imageUrls.medium : illust.imageUrls.squareMedium,
            title: illust.title,
            userName: illust.user.name,
            time: Int64(Date().timeIntervalSince1970 * 1000),
            xRestrict: illust.xRestrict,
            illustAIType: illust.illustAIType,
            sanityLevel: illust.sanityLevel
        )
        let isBookmarked = illust.isBookmarked
        let isDemo = settings.isDemoMode
        Task.detached(priority: .userInitiated) { [weak self, historyStore, auth] in
            guard let self, !self.isRetired else { return }
            if isDemo {
                await self.ensureDemoHistorySyncedIfNeeded()
                guard !self.isRetired else { return }
            }
            guard auth.activeScopeSnapshot.matchesActiveSession(scope) else { return }
            _ = try? historyStore.insert(
                record,
                accountKey: accountKey,
                isBookmarked: isBookmarked,
                capturedMutationSeq: capturedSeq,
                expectedClearEpoch: expectedEpoch
            )
        }
    }

    // MARK: - Local Browsing Statistics Recording (Strictly Opt-In, Per-Account Isolated)

    public func currentStatsAccountKey() async -> String {
        BrowsingStatsAccountScope.key(forUserId: auth.activeScopeSnapshot.userId)
    }

    public func recordStatsArtworkView(illust: PixivIllust, viewedAt: Date = Date()) {
        guard settings.browsingStatsEnabled, !isRetired else { return }
        let key = BrowsingStatsAccountScope.key(forUserId: auth.activeScopeSnapshot.userId)
        let expectedSnapshot = browsingStatsStore.clearEpochSnapshot(forAccountKey: key)
        Task.detached(priority: .utility) { [weak self, browsingStatsStore] in
            guard let self, !self.isRetired else { return }
            if (try? browsingStatsStore.recordArtworkView(
                accountKey: key,
                illust: illust,
                viewedAt: viewedAt,
                expectedClearSnapshot: expectedSnapshot
            )) == true {
                NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
            }
        }
    }

    public func recordStatsNovelView(novel: PixivNovel, viewedAt: Date = Date()) {
        guard settings.browsingStatsEnabled, !isRetired else { return }
        let key = BrowsingStatsAccountScope.key(forUserId: auth.activeScopeSnapshot.userId)
        let expectedSnapshot = browsingStatsStore.clearEpochSnapshot(forAccountKey: key)
        Task.detached(priority: .utility) { [weak self, browsingStatsStore] in
            guard let self, !self.isRetired else { return }
            if (try? browsingStatsStore.recordNovelView(
                accountKey: key,
                novel: novel,
                viewedAt: viewedAt,
                expectedClearSnapshot: expectedSnapshot
            )) == true {
                NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
            }
        }
    }

    public func recordStatsUsageSession(startedAt: Date, endedAt: Date, accountKeyOverride: String? = nil) {
        guard settings.browsingStatsEnabled, !isRetired else { return }
        guard endedAt.timeIntervalSince(startedAt) >= Double(BrowsingStatsStore.minSessionSeconds) else { return }
        let key = accountKeyOverride ?? BrowsingStatsAccountScope.key(forUserId: auth.activeScopeSnapshot.userId)
        let expectedSnapshot = browsingStatsStore.clearEpochSnapshot(forAccountKey: key)
        Task.detached(priority: .utility) { [weak self, browsingStatsStore] in
            guard let self, !self.isRetired else { return }
            try? browsingStatsStore.recordUsageSession(
                accountKey: key,
                startedAt: startedAt,
                endedAt: endedAt,
                expectedClearSnapshot: expectedSnapshot
            )
            NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
        }
    }

    public func muteWork(illustId: Int, title: String? = nil) async {
        let resolvedTitle: String
        if let title, !title.isEmpty {
            resolvedTitle = title
        } else {
            resolvedTitle = await api.cachedIllust(id: illustId)?.title ?? "#\(illustId)"
        }
        _ = try? muteStore.addBanIllust(illustId: String(illustId), name: resolvedTitle)
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
    }

    public func muteAuthor(userId: Int, name: String? = nil) async {
        let resolvedName = (name?.isEmpty == false) ? name! : "User \(userId)"
        _ = try? muteStore.addBanUser(userId: String(userId), name: resolvedName)
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
    }

    public func muteTag(name: String, translatedName: String? = nil) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? muteStore.addBanTag(name: trimmed, translateName: translatedName ?? trimmed)
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
    }

    public func muteComment(commentId: Int, summary: String) {
        _ = try? muteStore.addBanComment(commentId: String(commentId), name: summary)
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
    }

    public func evaluateContentFilter(for illust: PixivIllust, allowAI: Bool = false) -> ContentFilterDecision {
        illust.evaluateContentFilter(
            r18Rule: settings.r18FilterRule,
            r18gRule: settings.r18gFilterRule,
            spoilerRule: settings.spoilerFilterRule,
            aiRule: settings.aiFilterRule,
            allowAI: allowAI
        )
    }

    /// Captures active account email, 4-dimension content filter rules, smart junk filter state,
    /// and `MuteStore` hash-set snapshot once so callers can synchronously filter entire feed pages
    /// without N+1 actor hops.
    public func makeMuteFilterSnapshot() async -> MuteFilterSnapshot {
        let email = await auth.activeAccount()?.mailAddress
        let muteSnap = muteStore.snapshot()
        let transSnap = await MainActor.run { TranslationSettingsStore.shared.snapshot }
        let aiFilterActive = settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap)
        return MuteFilterSnapshot(
            r18Rule: settings.r18FilterRule,
            r18gRule: settings.r18gFilterRule,
            spoilerRule: settings.spoilerFilterRule,
            aiRule: settings.aiFilterRule,
            banAIEnabled: settings.banAIIllust,
            muteSnapshot: muteSnap,
            accountEmail: email,
            filterJunkContent: settings.filterJunkContentEnabled,
            aiFilterEngineActive: aiFilterActive,
            translationSnapshot: transSnap
        )
    }

    /// Captures comment-blocking rules together with smart junk/offensive comment filter settings
    /// and sensitive-content AI routing eligibility for the current work.
    @MainActor
    public func makeCommentBlockSnapshot(isSensitiveWork: Bool = false) -> CommentBlockSnapshot {
        makeCommentBlockSnapshot(
            isSensitiveWork: isSensitiveWork,
            translationSnapshot: TranslationSettingsStore.shared.snapshot
        )
    }

    public func makeCommentBlockSnapshot(
        isSensitiveWork: Bool = false,
        translationSnapshot transSnap: TranslationConfigSnapshot
    ) -> CommentBlockSnapshot {
        let aiActive = settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: transSnap)
        let canRemote: Bool
        if aiActive {
            switch transSnap.routeDecision(isSensitive: isSensitiveWork) {
            case .usePrimary, .useSecondary:
                canRemote = true
            case .blockedByPolicy, .secondaryNotConfigured:
                canRemote = false
            }
        } else {
            canRemote = false
        }
        return muteStore.commentBlockSnapshot(
            filterJunkContent: settings.filterJunkContentEnabled,
            filterOffensiveContent: settings.filterOffensiveContentEnabled,
            aiFilterEngineActive: aiActive,
            canUseRemoteAI: canRemote
        )
    }

    public func filterMuted(_ illusts: [PixivIllust], allowAI: Bool = false) async -> [PixivIllust] {
        guard !illusts.isEmpty else { return [] }
        let snapshot = await makeMuteFilterSnapshot()
        return snapshot.filterMuted(illusts, allowAI: allowAI)
    }

    /// Syncs Pixiv official mute list (`/v1/mute/list`) into local `MuteStore` (additive, never destroys local rules).
    public func syncOfficialMuteListToLocal() async throws -> (tagsAdded: Int, usersAdded: Int) {
        let official = try await api.getOfficialMuteList()
        var tagsAdded = 0
        var usersAdded = 0
        let existingTags = Set(muteStore.banTags.map { $0.name.lowercased() })
        for t in official.mutedTags where !t.name.isEmpty && !existingTags.contains(t.name.lowercased()) {
            _ = try? muteStore.addBanTag(name: t.name, translateName: t.name)
            tagsAdded += 1
        }
        let existingUsers = Set(muteStore.banUsers.map(\.userId))
        for u in official.mutedUsers where !existingUsers.contains(String(u.user.id)) {
            _ = try? muteStore.addBanUser(userId: String(u.user.id), name: u.user.name)
            usersAdded += 1
        }
        if tagsAdded > 0 || usersAdded > 0 {
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
        }
        return (tagsAdded, usersAdded)
    }
}
