import Foundation
import ImageIO
import os
import UniformTypeIdentifiers
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Pure Swift replacement for Dart `LightingStore._publishWidgetSource` + `AppWidgetPlugin`.
/// Writes filtered artworks & 1024px JPEG thumbnails into `<AppGroup>/DB/glanceillustpersist.db`
/// and triggers `WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")`.
public actor WidgetTimelinePublisher {
    public typealias SeedPageFetcher = @Sendable (_ source: String, _ nextURL: String?) async throws -> PixivIllustsResponse

    private struct SeedPrecondition: Equatable {
        let publishEpoch: UInt64
        let fullPurgeEpoch: UInt64
        let sourceGeneration: UInt64
    }

    private let glanceStore: GlanceIllustStore
    private let settings: AppSettingsStore
    private let muteStore: MuteStore
    private let imagePipeline: PixAPImagePipeline
    private let auth: AuthSessionManager?
    private let api: PixivAPIClient?
    private let seedPageFetcherOverride: SeedPageFetcher?
    private let imageFileFetcherOverride: (@Sendable (String) async throws -> URL)?
    private let sharedGroupAvailabilityCheck: @Sendable () -> Bool
    private let retiredState = OSAllocatedUnfairLock<Bool>(initialState: false)
    private let observerLock = OSAllocatedUnfairLock<(settings: NSObjectProtocol?, mute: NSObjectProtocol?)>(initialState: (nil, nil))

    /// Tracks the last account scope whose personalized widget records are confirmed clean/owned in SQLite.
    /// Starts `nil` on initialization so persisted `glance_meta` ownership is verified before trusting the
    /// active login session (protecting against an app termination after an unpurged account switch).
    private var lastConfirmedAccountScope: AuthSessionManager.ActiveAccountScopeSnapshot?
    private var publishEpoch: UInt64 = 0
    private var fullPurgeEpoch: UInt64 = 0
    private var pendingFilterPurge = false
    private var isSeedingActive = false
    private var hasPendingSeedPass = false
    private var pendingSeedPreferredType: String?
    private var seedRequestSequence: UInt64 = 0
    private var lastPurgedSeedRequestSequence: UInt64 = 0
    private var activeForegroundPublishCounts: [String: Int] = [:]
    private var seedCooldownUntilByKey: [String: Date] = [:]
    private static let seedFailureCooldownSeconds: TimeInterval = 180
    private var sourcePublishGeneration: [String: UInt64] = [:]
    private var lastAppliedWidgetPolicy: WidgetNsfwPolicy
    private var lastAppliedHideSpoiler: Bool
    private var lastAppliedHideAI: Bool
    private var lastAppliedWidgetType: String
    private var lastAppliedWidgetHideText: Bool
    private var lastPurgedForPolicy: WidgetNsfwPolicy?

    public init(
        glanceStore: GlanceIllustStore,
        settings: AppSettingsStore,
        muteStore: MuteStore,
        imagePipeline: PixAPImagePipeline,
        auth: AuthSessionManager? = nil,
        api: PixivAPIClient? = nil,
        seedPageFetcher: SeedPageFetcher? = nil,
        imageFileFetcher: (@Sendable (String) async throws -> URL)? = nil,
        isSharedAppGroupAvailable: @escaping @Sendable () -> Bool = { StorageLocations.isWidgetAppGroupAvailable }
    ) {
        self.glanceStore = glanceStore
        self.settings = settings
        self.muteStore = muteStore
        self.imagePipeline = imagePipeline
        self.auth = auth
        self.api = api
        self.seedPageFetcherOverride = seedPageFetcher
        self.imageFileFetcherOverride = imageFileFetcher
        self.sharedGroupAvailabilityCheck = isSharedAppGroupAvailable
        self.lastConfirmedAccountScope = nil
        self.lastAppliedWidgetPolicy = settings.widgetNsfwPolicy
        self.lastAppliedHideSpoiler = settings.spoilerFilterRule != .show
        self.lastAppliedHideAI = settings.banAIIllust || settings.aiFilterRule != .show
        self.lastAppliedWidgetType = settings.widgetIllustType
        self.lastAppliedWidgetHideText = settings.widgetHideText
        self.lastPurgedForPolicy = nil
        #if !targetEnvironment(macCatalyst)
        let sObs = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: settings,
            queue: nil
        ) { [weak self] notification in
            let category = AppSettingsStore.changeCategory(from: notification)
            guard !category.intersection([.contentFilter, .other]).isEmpty else { return }
            guard let self, !self.isRetired else { return }
            Task {
                _ = await self.reconcileWithCurrentSettings()
            }
        }
        let mObs = NotificationCenter.default.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self, !self.isRetired else { return }
            Task {
                await self.reconcileWithCurrentMuteRules()
            }
        }
        observerLock.withLock { $0 = (sObs, mObs) }
        #endif
    }

    public nonisolated var isRetired: Bool {
        retiredState.withLock { $0 }
    }

    /// Permanently retires this publisher when `PixAPRuntime.resetShared` tears down an old runtime,
    /// blocking any in-flight network/thumbnail task from reopening `GlanceIllustStore` or reloading WidgetKit.
    public nonisolated func retire() {
        retiredState.withLock { $0 = true }
        let removed = observerLock.withLock { state -> (NSObjectProtocol?, NSObjectProtocol?) in
            let cur = state
            state = (nil, nil)
            return cur
        }
        if let s = removed.0 { NotificationCenter.default.removeObserver(s) }
        if let m = removed.1 { NotificationCenter.default.removeObserver(m) }
    }

    deinit {
        let removed = observerLock.withLock { state -> (NSObjectProtocol?, NSObjectProtocol?) in
            let cur = state
            state = (nil, nil)
            return cur
        }
        if let s = removed.0 { NotificationCenter.default.removeObserver(s) }
        if let m = removed.1 { NotificationCenter.default.removeObserver(m) }
    }

    private static func persistedOwnerKey(for snapshot: AuthSessionManager.ActiveAccountScopeSnapshot?) -> String {
        GlanceIllustStore.ownerScope(forUserId: snapshot?.userId)
    }

    private func currentOwnerScopeKey(fallback expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil) -> String? {
        if let expectedScope {
            return Self.persistedOwnerKey(for: expectedScope)
        }
        if let auth {
            return Self.persistedOwnerKey(for: auth.activeScopeSnapshot)
        }
        return nil
    }

    private func isScopeStillValid(_ expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot?) -> Bool {
        guard !isRetired else { return false }
        guard let expectedScope, let auth else { return true }
        return auth.activeScopeSnapshot.matchesActiveSession(expectedScope)
    }

    /// Ensures personalized widget rows from any previous account are purged before allowing new publishes.
    /// Returns `false` if cleanup is required and fails, blocking `publish()` from refreshing timelines
    /// while stale personalized rows remain in SQLite.
    private func ensureAccountTransitionPurgedIfNeeded() async -> Bool {
        guard !isRetired, !settings.isDemoMode, let auth else { return !isRetired }
        let live = auth.activeScopeSnapshot
        let liveOwner = Self.persistedOwnerKey(for: live)
        if let confirmed = lastConfirmedAccountScope,
           confirmed.isDemoMode == live.isDemoMode,
           confirmed.userId == live.userId,
           confirmed.epoch == live.epoch {
            return true
        }
        if lastConfirmedAccountScope == nil,
           (try? glanceStore.isPersonalizedDataClean(forOwner: liveOwner)) == true {
            lastConfirmedAccountScope = live
            return true
        }
        return await performAccountPurge(targetScope: live)
    }

    public func publish(
        sourceType: String,
        illusts: [PixivIllust],
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async {
        await publishInternal(
            sourceType: sourceType,
            illusts: illusts,
            expectedScope: expectedScope,
            seedPrecondition: nil
        )
    }

    private func isSeedPreconditionStillValid(_ pre: SeedPrecondition, sourceType: String) -> Bool {
        guard !isRetired,
              publishEpoch == pre.publishEpoch,
              fullPurgeEpoch == pre.fullPurgeEpoch,
              (activeForegroundPublishCounts[sourceType] ?? 0) == 0,
              (sourcePublishGeneration[sourceType] ?? 0) == pre.sourceGeneration,
              glanceStore.bucketThumbnailState(type: sourceType) == .empty else {
            return false
        }
        return true
    }

    private enum PublishOutcome {
        case committed
        case noThumbnails
        case writeFailed
        case cancelledOrStale
    }

    @discardableResult
    private func publishInternal(
        sourceType: String,
        illusts: [PixivIllust],
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot?,
        seedPrecondition: SeedPrecondition?
    ) async -> PublishOutcome {
        #if targetEnvironment(macCatalyst)
        return .cancelledOrStale
        #endif
        guard !isRetired, !settings.isDemoMode, isScopeStillValid(expectedScope) else { return .cancelledOrStale }

        let isForegroundPublish = (seedPrecondition == nil)
        if isForegroundPublish {
            activeForegroundPublishCounts[sourceType, default: 0] += 1
        }
        defer {
            if isForegroundPublish {
                let remaining = (activeForegroundPublishCounts[sourceType] ?? 1) - 1
                if remaining <= 0 {
                    activeForegroundPublishCounts.removeValue(forKey: sourceType)
                } else {
                    activeForegroundPublishCounts[sourceType] = remaining
                }
            }
        }

        if let seedPrecondition, !isSeedPreconditionStillValid(seedPrecondition, sourceType: sourceType) {
            return .cancelledOrStale
        }
        if pendingFilterPurge {
            guard await reconcileWithCurrentSettings() else { return .writeFailed }
        }
        guard await ensureAccountTransitionPurgedIfNeeded() else { return .writeFailed }
        guard !isRetired, !settings.isDemoMode, isScopeStillValid(expectedScope) else { return .cancelledOrStale }
        if let seedPrecondition, !isSeedPreconditionStillValid(seedPrecondition, sourceType: sourceType) {
            return .cancelledOrStale
        }

        let expectedEpoch = publishEpoch
        let expectedFullPurge = fullPurgeEpoch
        // Foreground publishes advance `sourcePublishGeneration` to supersede older foreground writes;
        // background seeds NEVER bump `sourcePublishGeneration` so they cannot preempt an in-flight foreground publish.
        let targetSourceGen: UInt64
        if isForegroundPublish {
            let nextGen = (sourcePublishGeneration[sourceType] ?? 0) &+ 1
            sourcePublishGeneration[sourceType] = nextGen
            targetSourceGen = nextGen
        } else {
            targetSourceGen = seedPrecondition!.sourceGeneration
        }
        let muteSnapshot = muteStore.snapshot()
        let banAI = settings.banAIIllust
        let widgetPolicy = settings.widgetNsfwPolicy
        let spoilerRule = settings.spoilerFilterRule
        let aiRule = settings.aiFilterRule

        let filtered = Self.filterCandidates(
            illusts,
            widgetPolicy: widgetPolicy,
            spoilerRule: spoilerRule,
            aiRule: aiRule,
            banAI: banAI,
            muteSnapshot: muteSnapshot
        )

        guard !filtered.isEmpty else {
            guard isForegroundPublish else { return .noThumbnails }
            // Clear stale/sensitive records for this source so previously published NSFW items never linger,
            // then schedule a background seed pass to probe page 2 if available.
            let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
            let committed = await executeStoreWriteWithRetry(
                expectedEpoch: expectedEpoch,
                expectedFullPurgeEpoch: expectedFullPurge,
                sourceType: sourceType,
                expectedSourceGen: targetSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                try glanceStore.replaceSource(type: sourceType, entries: [], ownerScope: ownerKey)
            }
            if committed && !isRetired && publishEpoch == expectedEpoch && sourcePublishGeneration[sourceType] == targetSourceGen && isScopeStillValid(expectedScope) {
                reloadWidgetTimelines()
                Task {
                    await self.seedMissingSourcesIfNeeded(prioritizing: sourceType)
                }
                return .committed
            }
            return committed ? .cancelledOrStale : .writeFailed
        }

        let candidates = Array(filtered.prefix(40))
        let sample = Array(candidates.shuffled().prefix(8))
        let pipeline = self.imagePipeline
        let customImageFetcher = self.imageFileFetcherOverride

        // Concurrently fetch & compress up to 8 thumbnails BEFORE touching SQLite so widgets never see an empty-thumbnail window.
        let thumbnails: [Int: Data] = await withTaskGroup(of: (Int, Data?).self) { group in
            for ill in sample {
                let illustId = ill.id
                let url = ill.imageUrls.large.isEmpty ? ill.imageUrls.medium : ill.imageUrls.large
                group.addTask(priority: .utility) {
                    guard !Task.isCancelled else { return (illustId, nil) }
                    let fileURL: URL?
                    if let customImageFetcher {
                        fileURL = try? await customImageFetcher(url)
                    } else {
                        fileURL = try? await pipeline.fetchImageFileURL(for: url)
                    }
                    guard let fileURL else {
                        return (illustId, nil)
                    }
                    let jpeg = Self.makeThumbnailJPEG(at: fileURL, maxPixelSize: 1024, quality: 0.82)
                    return (illustId, jpeg)
                }
            }
            var map: [Int: Data] = [:]
            for await (illustId, jpeg) in group {
                if let jpeg, !jpeg.isEmpty {
                    map[illustId] = jpeg
                }
            }
            return map
        }

        // Guard against actor reentrancy: abort if retired, policy tightened, cache cleared, newer same-source publish started, or account switched.
        guard !isRetired,
              publishEpoch == expectedEpoch,
              fullPurgeEpoch == expectedFullPurge,
              (sourcePublishGeneration[sourceType] ?? 0) == targetSourceGen,
              !Task.isCancelled,
              !settings.isDemoMode,
              isScopeStillValid(expectedScope) else {
            return .cancelledOrStale
        }
        if let seedPrecondition, !isSeedPreconditionStillValid(seedPrecondition, sourceType: sourceType) {
            return .cancelledOrStale
        }

        let postAwaitCandidates = Self.filterCandidates(
            candidates,
            widgetPolicy: settings.widgetNsfwPolicy,
            spoilerRule: settings.spoilerFilterRule,
            aiRule: settings.aiFilterRule,
            banAI: settings.banAIIllust,
            muteSnapshot: muteStore.snapshot()
        )
        guard !postAwaitCandidates.isEmpty else {
            guard isForegroundPublish else { return .noThumbnails }
            let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
            let committed = await executeStoreWriteWithRetry(
                expectedEpoch: expectedEpoch,
                expectedFullPurgeEpoch: expectedFullPurge,
                sourceType: sourceType,
                expectedSourceGen: targetSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                try glanceStore.replaceSource(type: sourceType, entries: [], ownerScope: ownerKey)
            }
            if committed && !isRetired && publishEpoch == expectedEpoch && (sourcePublishGeneration[sourceType] ?? 0) == targetSourceGen && isScopeStillValid(expectedScope) {
                reloadWidgetTimelines()
                Task {
                    await self.seedMissingSourcesIfNeeded(prioritizing: sourceType)
                }
                return .committed
            }
            return committed ? .cancelledOrStale : .writeFailed
        }

        // Background seeding requires at least one usable thumbnail; when every image download failed
        // (e.g. image CDN unreachable), skip writing thumbnail-less rows so the caller enters cooldown
        // instead of hammering the image host on every subsequent seed trigger.
        if !isForegroundPublish, !postAwaitCandidates.contains(where: { thumbnails[$0.id] != nil }) {
            return .noThumbnails
        }

        let nowMicros = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let records = postAwaitCandidates.map { ill in
            GlanceIllustRecord(
                illustId: ill.id,
                userId: ill.user.id,
                pictureUrl: ill.imageUrls.medium,
                type: sourceType,
                title: ill.title,
                largeUrl: ill.imageUrls.large,
                originalUrl: ill.originalImageURL(at: 0),
                userName: ill.user.name,
                time: nowMicros,
                thumbnail: thumbnails[ill.id],
                tagsJson: GlanceIllustRecord.encodeTags(ill.tags.map { ($0.name, $0.translatedName) })
            )
        }

        // Single atomic transaction write with thumbnails and personalized owner scope attached.
        let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
        let committed = await executeStoreWriteWithRetry(
            expectedEpoch: expectedEpoch,
            expectedFullPurgeEpoch: expectedFullPurge,
            sourceType: sourceType,
            expectedSourceGen: targetSourceGen,
            expectedScope: expectedScope,
            requireNoActiveForegroundForSource: !isForegroundPublish
        ) { [glanceStore] in
            try glanceStore.replaceSource(type: sourceType, entries: records, ownerScope: ownerKey)
        }
        if committed && !isRetired && publishEpoch == expectedEpoch && (sourcePublishGeneration[sourceType] ?? 0) == targetSourceGen && isScopeStillValid(expectedScope) {
            reloadWidgetTimelines()
            return .committed
        }
        if committed {
            return .cancelledOrStale
        }
        if let seedPrecondition, !isSeedPreconditionStillValid(seedPrecondition, sourceType: sourceType) {
            return .cancelledOrStale
        }
        guard !isRetired,
              !Task.isCancelled,
              publishEpoch == expectedEpoch,
              fullPurgeEpoch == expectedFullPurge,
              (sourcePublishGeneration[sourceType] ?? 0) == targetSourceGen,
              isScopeStillValid(expectedScope) else {
            return .cancelledOrStale
        }
        return .writeFailed
    }

    private static func filterCandidates(
        _ illusts: [PixivIllust],
        widgetPolicy: WidgetNsfwPolicy,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        banAI: Bool,
        muteSnapshot: MuteStore.MuteSnapshot
    ) -> [PixivIllust] {
        illusts.filter { ill in
            guard !ill.imageUrls.medium.isEmpty else { return false }
            guard Self.allowsIllust(
                ill,
                widgetPolicy: widgetPolicy,
                spoilerRule: spoilerRule,
                aiRule: aiRule,
                banAI: banAI
            ) else {
                return false
            }
            return !muteSnapshot.isMuted(
                illustId: ill.id,
                userId: ill.user.id,
                tags: ill.tags.map { ($0.name, $0.translatedName) },
                isAI: ill.isAI,
                banAIEnabled: banAI
            )
        }
    }

    private func executeStoreWriteReturningWithRetry<T: Sendable>(
        expectedEpoch: UInt64? = nil,
        expectedFullPurgeEpoch: UInt64? = nil,
        sourceType: String? = nil,
        expectedSourceGen: UInt64? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        allowInDemoMode: Bool = false,
        requireNoActiveForegroundForSource: Bool = false,
        _ op: @Sendable () throws -> T
    ) async -> T? {
        for attempt in 0..<3 {
            let sourceGenMatches: Bool
            if let sourceType, let expectedSourceGen {
                sourceGenMatches = ((sourcePublishGeneration[sourceType] ?? 0) == expectedSourceGen)
            } else {
                sourceGenMatches = true
            }
            let foregroundClear: Bool
            if requireNoActiveForegroundForSource, let sourceType {
                foregroundClear = (activeForegroundPublishCounts[sourceType] ?? 0) == 0
            } else {
                foregroundClear = true
            }
            let publishEpochMatches = expectedEpoch.map { publishEpoch == $0 } ?? true
            let fullPurgeMatches = expectedFullPurgeEpoch.map { fullPurgeEpoch == $0 } ?? true
            guard !isRetired,
                  publishEpochMatches,
                  fullPurgeMatches,
                  sourceGenMatches,
                  foregroundClear,
                  !Task.isCancelled,
                  (allowInDemoMode || !settings.isDemoMode),
                  isScopeStillValid(expectedScope) else {
                return nil
            }
            do {
                return try op()
            } catch {
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
            }
        }
        return nil
    }

    @discardableResult
    private func executeStoreWriteWithRetry(
        expectedEpoch: UInt64? = nil,
        expectedFullPurgeEpoch: UInt64? = nil,
        sourceType: String? = nil,
        expectedSourceGen: UInt64? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        allowInDemoMode: Bool = false,
        requireNoActiveForegroundForSource: Bool = false,
        _ op: @Sendable () throws -> Void
    ) async -> Bool {
        let outcome: Bool? = await executeStoreWriteReturningWithRetry(
            expectedEpoch: expectedEpoch,
            expectedFullPurgeEpoch: expectedFullPurgeEpoch,
            sourceType: sourceType,
            expectedSourceGen: expectedSourceGen,
            expectedScope: expectedScope,
            allowInDemoMode: allowInDemoMode,
            requireNoActiveForegroundForSource: requireNoActiveForegroundForSource
        ) {
            try op()
            return true
        }
        return outcome == true
    }

    private func seedCooldownKey(
        source: String,
        scope: AuthSessionManager.ActiveAccountScopeSnapshot
    ) -> String {
        let policy = settings.widgetNsfwPolicy.rawValue
        let hideSpoiler = settings.spoilerFilterRule != .show ? "1" : "0"
        let hideAI = (settings.banAIIllust || settings.aiFilterRule != .show) ? "1" : "0"
        return "\(scope.userId ?? ""):\(scope.epoch):\(policy):\(hideSpoiler):\(hideAI):\(source)"
    }

    /// Proactively seeds any empty widget source buckets (`recom`, `rank`, `follow_illust`) in the background
    /// when a logged-in session is active so widgets never stay stuck on placeholder text merely because the user
    /// hasn't manually opened the Rankings or Following tab yet (or when page 1 had all items filtered out).
    /// Coalesces concurrent requests (e.g. account switches or filter tightening mid-flight) without dropping them.
    public func seedMissingSourcesIfNeeded(prioritizing preferredType: String? = nil) async {
        #if targetEnvironment(macCatalyst)
        return
        #else
        guard !isRetired,
              !settings.isDemoMode,
              sharedGroupAvailabilityCheck(),
              (api != nil || seedPageFetcherOverride != nil),
              auth != nil else {
            return
        }

        seedRequestSequence &+= 1
        let requestSeq = seedRequestSequence

        if isSeedingActive {
            hasPendingSeedPass = true
            if let preferredType {
                pendingSeedPreferredType = preferredType
            }
            return
        }

        // Claim execution before ANY suspension point so concurrent callers coalesce cleanly into `hasPendingSeedPass`.
        isSeedingActive = true
        var nextPreferred = preferredType
        var handoffPreferred: String?
        var shouldScheduleHandoff = false

        var passCount = 0
        while !isRetired && !Task.isCancelled && !settings.isDemoMode && passCount < 4 {
            passCount += 1
            hasPendingSeedPass = false
            let currentPreferred = nextPreferred ?? pendingSeedPreferredType
            nextPreferred = nil
            pendingSeedPreferredType = nil

            await runSingleSeedPass(prioritizing: currentPreferred)

            if !hasPendingSeedPass {
                break
            }
        }

        // If a newer request arrived during the 4th pass (and wasn't superseded by `purgeAll()`),
        // hand it off cleanly to a fresh task instead of dropping it on loop cap exit.
        if hasPendingSeedPass && seedRequestSequence > lastPurgedSeedRequestSequence && requestSeq <= seedRequestSequence && !isRetired && !Task.isCancelled && !settings.isDemoMode {
            shouldScheduleHandoff = true
            handoffPreferred = pendingSeedPreferredType
        }

        isSeedingActive = false
        hasPendingSeedPass = false
        pendingSeedPreferredType = nil

        if shouldScheduleHandoff {
            let preferred = handoffPreferred
            Task {
                await self.seedMissingSourcesIfNeeded(prioritizing: preferred)
            }
        }
        #endif
    }

    private func runSingleSeedPass(prioritizing preferredType: String?) async {
        guard !isRetired,
              !settings.isDemoMode,
              sharedGroupAvailabilityCheck(),
              let auth else {
            return
        }
        let scope = auth.activeScopeSnapshot
        guard !scope.isDemoMode,
              let uid = scope.userId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty else {
            return
        }
        guard await ensureAccountTransitionPurgedIfNeeded(),
              !isRetired,
              isScopeStillValid(scope) else {
            return
        }

        let allSources = ["recom", "rank", "follow_illust"]
        var orderedSources: [String] = []
        if let preferredType, allSources.contains(preferredType) {
            orderedSources.append(preferredType)
        }
        if allSources.contains(settings.widgetIllustType), !orderedSources.contains(settings.widgetIllustType) {
            orderedSources.append(settings.widgetIllustType)
        }
        for s in allSources where !orderedSources.contains(s) {
            orderedSources.append(s)
        }

        let passStartFullPurgeEpoch = fullPurgeEpoch
        let now = Date()
        seedCooldownUntilByKey = seedCooldownUntilByKey.filter { $0.value > now }

        for source in orderedSources {
            guard !isRetired,
                  !Task.isCancelled,
                  !settings.isDemoMode,
                  fullPurgeEpoch == passStartFullPurgeEpoch,
                  isScopeStillValid(scope) else {
                break
            }
            // Yield to any in-flight foreground publish for this source.
            guard (activeForegroundPublishCounts[source] ?? 0) == 0 else {
                continue
            }
            // Only seed genuinely empty buckets; skip both `.populated` and transient `.unavailable` SQLite states.
            guard glanceStore.bucketThumbnailState(type: source) == .empty else {
                continue
            }
            let cooldownKey = seedCooldownKey(source: source, scope: scope)
            if let cooldownUntil = seedCooldownUntilByKey[cooldownKey], cooldownUntil > Date() {
                continue
            }

            let precondition = SeedPrecondition(
                publishEpoch: publishEpoch,
                fullPurgeEpoch: fullPurgeEpoch,
                sourceGeneration: sourcePublishGeneration[source] ?? 0
            )

            let illusts = await fetchEligibleCandidatesForSeeding(
                source: source,
                expectedScope: scope,
                precondition: precondition
            )
            guard !isRetired,
                  !Task.isCancelled,
                  isScopeStillValid(scope),
                  isSeedPreconditionStillValid(precondition, sourceType: source) else {
                continue
            }

            if let illusts, !illusts.isEmpty {
                let outcome = await publishInternal(
                    sourceType: source,
                    illusts: illusts,
                    expectedScope: scope,
                    seedPrecondition: precondition
                )
                if outcome == .noThumbnails || outcome == .writeFailed {
                    seedCooldownUntilByKey[cooldownKey] = Date().addingTimeInterval(Self.seedFailureCooldownSeconds)
                }
            } else {
                seedCooldownUntilByKey[cooldownKey] = Date().addingTimeInterval(Self.seedFailureCooldownSeconds)
            }
        }
    }

    private func fetchSeedPage(source: String, nextURL: String?) async throws -> PixivIllustsResponse {
        if let seedPageFetcherOverride {
            return try await seedPageFetcherOverride(source, nextURL)
        }
        guard let api else {
            throw CancellationError()
        }
        switch source {
        case "recom":
            return try await api.getRecommend(nextURL: nextURL)
        case "rank":
            return try await api.getIllustRanking(mode: "day", date: nil, nextURL: nextURL)
        case "follow_illust":
            return try await api.getFollowIllusts(restrict: "all", nextURL: nextURL)
        default:
            throw CancellationError()
        }
    }

    private func fetchEligibleCandidatesForSeeding(
        source: String,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot,
        precondition: SeedPrecondition
    ) async -> [PixivIllust]? {
        var accumulated: [PixivIllust] = []
        var cursor: String?
        // Probe up to 2 pages in case page 1 happens to be entirely filtered out by strict content/mute rules.
        for pageIndex in 0..<2 {
            guard !isRetired,
                  !Task.isCancelled,
                  !settings.isDemoMode,
                  isScopeStillValid(expectedScope),
                  isSeedPreconditionStillValid(precondition, sourceType: source) else {
                return nil
            }
            let resp: PixivIllustsResponse
            do {
                resp = try await fetchSeedPage(source: source, nextURL: pageIndex == 0 ? nil : cursor)
            } catch {
                break
            }
            guard !isRetired,
                  isScopeStillValid(expectedScope),
                  isSeedPreconditionStillValid(precondition, sourceType: source) else {
                return nil
            }
            accumulated.append(contentsOf: resp.illusts)
            let eligible = Self.filterCandidates(
                accumulated,
                widgetPolicy: settings.widgetNsfwPolicy,
                spoilerRule: settings.spoilerFilterRule,
                aiRule: settings.aiFilterRule,
                banAI: settings.banAIIllust,
                muteSnapshot: muteStore.snapshot()
            )
            if eligible.count >= 4 || resp.nextUrl == nil || resp.nextUrl?.isEmpty == true {
                return eligible.isEmpty ? nil : eligible
            }
            cursor = resp.nextUrl
        }
        let eligible = Self.filterCandidates(
            accumulated,
            widgetPolicy: settings.widgetNsfwPolicy,
            spoilerRule: settings.spoilerFilterRule,
            aiRule: settings.aiFilterRule,
            banAI: settings.banAIIllust,
            muteSnapshot: muteStore.snapshot()
        )
        return eligible.isEmpty ? nil : eligible
    }

    /// Evaluates whether an artwork may appear on the Home Screen widget under the dedicated
    /// `WidgetNsfwPolicy` (from Shield settings) while still respecting spoiler / AI hide rules.
    // 用户决策：桌面小组件 R-18 / R-18G 由屏蔽页「桌面小组件」三档策略独立控制（永不显示 NSFW / 允许 R-18 / 允许 R-18 怪诞）。
    public static func allowsIllust(
        _ ill: PixivIllust,
        widgetPolicy: WidgetNsfwPolicy,
        spoilerRule: ContentFilterRule,
        aiRule: ContentFilterRule,
        banAI: Bool
    ) -> Bool {
        switch widgetPolicy {
        case .never:
            if ill.isNsfw { return false }
        case .allowR18:
            if ill.isR18G { return false }
        case .allowR18G:
            break
        }
        if ill.isSpoiler && spoilerRule != .show {
            return false
        }
        if ill.isAI && (banAI || aiRule != .show) {
            return false
        }
        return true
    }

    private static func isPolicyTightened(from oldPolicy: WidgetNsfwPolicy, to newPolicy: WidgetNsfwPolicy) -> Bool {
        (oldPolicy == .allowR18G && newPolicy != .allowR18G)
            || (oldPolicy == .allowR18 && newPolicy == .never)
    }

    /// Centrally reconciles cached widget content whenever `AppSettingsStore` changes (manual toggle or full backup import),
    /// purging stale items immediately whenever NSFW, spoiler, or AI filtering tightens.
    @discardableResult
    public func reconcileWithCurrentSettings() async -> Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #endif
        guard !isRetired, !settings.isDemoMode else { return !isRetired }
        let newPolicy = settings.widgetNsfwPolicy
        let newHideSpoiler = settings.spoilerFilterRule != .show
        let newHideAI = settings.banAIIllust || settings.aiFilterRule != .show
        let newType = settings.widgetIllustType
        let newHideText = settings.widgetHideText

        let policyTightened = Self.isPolicyTightened(from: lastAppliedWidgetPolicy, to: newPolicy)
        let filterTightened = (!lastAppliedHideSpoiler && newHideSpoiler) || (!lastAppliedHideAI && newHideAI)
        let filterRelaxed = (!policyTightened && newPolicy != lastAppliedWidgetPolicy)
            || (lastAppliedHideSpoiler && !newHideSpoiler)
            || (lastAppliedHideAI && !newHideAI)
        let typeChanged = (newType != lastAppliedWidgetType)
        let hideTextChanged = (newHideText != lastAppliedWidgetHideText)
        let didPurgeAll = policyTightened || filterTightened || pendingFilterPurge

        if didPurgeAll {
            pendingFilterPurge = true
            publishEpoch &+= 1
            fullPurgeEpoch &+= 1
            let targetFullPurgeEpoch = fullPurgeEpoch
            let ok = await executeStoreWriteWithRetry(expectedFullPurgeEpoch: targetFullPurgeEpoch) { [glanceStore, auth] in
                let owner = auth.map { Self.persistedOwnerKey(for: $0.activeScopeSnapshot) }
                try glanceStore.deleteAll(ownerScope: owner)
            }
            guard ok else { return false }
            pendingFilterPurge = false
            if policyTightened {
                lastPurgedForPolicy = newPolicy
            }
        } else if newPolicy != lastAppliedWidgetPolicy {
            lastPurgedForPolicy = nil
        }

        if filterRelaxed {
            seedCooldownUntilByKey.removeAll()
        }

        lastAppliedWidgetPolicy = newPolicy
        lastAppliedHideSpoiler = newHideSpoiler
        lastAppliedHideAI = newHideAI
        lastAppliedWidgetType = newType
        lastAppliedWidgetHideText = newHideText

        if didPurgeAll || typeChanged || hideTextChanged {
            reloadWidgetTimelines()
        }
        if didPurgeAll || typeChanged || filterRelaxed {
            Task {
                await self.seedMissingSourcesIfNeeded(prioritizing: newType)
            }
        }
        return true
    }

    /// Removes cached widget records matching updated `MuteStore` rules (artwork, author, or persisted tags)
    /// without ever re-stamping personalized ownership metadata, and reloads the widget timeline on change.
    public func reconcileWithCurrentMuteRules() async {
        #if targetEnvironment(macCatalyst)
        return
        #endif
        guard !isRetired, !settings.isDemoMode else { return }
        seedCooldownUntilByKey.removeAll()
        // Always ensure any pending account transition purge completes first so stale personalized rows
        // from a prior account are never inspected or retained under the new account.
        let clean = await handleAccountDidChange(newScope: auth?.activeScopeSnapshot)
        guard clean, !isRetired else { return }

        let expectedScope = auth?.activeScopeSnapshot
        let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
        let muteSnapshot = muteStore.snapshot()
        let hasActiveTagMutes = !muteSnapshot.banTags.isEmpty
        let sources = Set(["recom", "rank", "follow_illust", settings.widgetIllustType])
        var didChangeAny = false

        for sourceType in sources {
            let expectedEpoch = publishEpoch
            let expectedSourceGen = sourcePublishGeneration[sourceType]
            let deletedCount = await executeStoreWriteReturningWithRetry(
                expectedEpoch: expectedEpoch,
                sourceType: sourceType,
                expectedSourceGen: expectedSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                try glanceStore.deleteRowsMatching(
                    type: sourceType,
                    expectedPersonalizedOwner: ownerKey
                ) { rec in
                    if let persistedTags = GlanceIllustRecord.decodeTags(rec.tagsJson) {
                        return muteSnapshot.isMuted(
                            illustId: rec.illustId,
                            userId: rec.userId,
                            tags: persistedTags,
                            isAI: false,
                            banAIEnabled: false
                        )
                    }
                    // Legacy row without persisted tags: if tag mutes exist, conservatively prune so
                    // unverifiable legacy records cannot bypass newly added tag mute rules.
                    if hasActiveTagMutes {
                        return true
                    }
                    return muteSnapshot.isMuted(
                        illustId: rec.illustId,
                        userId: rec.userId,
                        tags: [],
                        isAI: false,
                        banAIEnabled: false
                    )
                }
            }
            if let deletedCount, deletedCount > 0 {
                didChangeAny = true
            }
        }

        if didChangeAny {
            reloadWidgetTimelines()
            Task {
                await self.seedMissingSourcesIfNeeded()
            }
        }
    }

    /// Purges cached widget artworks immediately when the user tightens `widgetNsfwPolicy`
    /// so disallowed NSFW items vanish from the Home Screen without waiting for the next feed load.
    public func handleNsfwPolicyChanged(from oldPolicy: WidgetNsfwPolicy, to newPolicy: WidgetNsfwPolicy) async {
        #if targetEnvironment(macCatalyst)
        return
        #endif
        guard !isRetired, !settings.isDemoMode else { return }
        if Self.isPolicyTightened(from: oldPolicy, to: newPolicy) {
            if lastAppliedWidgetPolicy == newPolicy && lastPurgedForPolicy == newPolicy {
                return
            }
            lastAppliedWidgetPolicy = oldPolicy
            _ = await reconcileWithCurrentSettings()
            return
        }
        seedCooldownUntilByKey.removeAll()
        lastAppliedWidgetPolicy = newPolicy
        lastPurgedForPolicy = nil
        reloadWidgetTimelines()
    }

    /// Invalidates in-flight widget publishes and purges all cached widget feeds (called on cache clear).
    @discardableResult
    public func purgeAll() async -> Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #endif
        guard !isRetired else { return false }
        lastPurgedSeedRequestSequence = seedRequestSequence
        hasPendingSeedPass = false
        pendingSeedPreferredType = nil
        publishEpoch &+= 1
        fullPurgeEpoch &+= 1
        let targetEpoch = publishEpoch
        let targetFullPurgeEpoch = fullPurgeEpoch
        let liveScope = auth?.activeScopeSnapshot
        let ok = await executeStoreWriteWithRetry(
            expectedFullPurgeEpoch: targetFullPurgeEpoch,
            allowInDemoMode: true
        ) { [glanceStore, auth] in
            let owner = auth.map { Self.persistedOwnerKey(for: $0.activeScopeSnapshot) }
            try glanceStore.deleteAll(ownerScope: owner)
        }
        if ok && !isRetired {
            pendingFilterPurge = false
            if publishEpoch == targetEpoch {
                lastConfirmedAccountScope = liveScope
            }
            reloadWidgetTimelines()
        }
        return ok
    }

    /// Purges server-owned personalized widget feeds (`follow_illust` & `recom`) ONLY when the active
    /// account identity or session epoch actually changed (never on routine same-account token refresh).
    /// Commits `lastConfirmedAccountScope` strictly AFTER the single-transaction SQLite delete succeeds so a
    /// transient DB error, app restart, or interleaving `publish()` can never leak an old account's data.
    @discardableResult
    public func handleAccountDidChange(
        newScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil
    ) async -> Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #endif
        guard !isRetired, !settings.isDemoMode else { return !isRetired }
        if let newScope, let auth, !auth.activeScopeSnapshot.matchesActiveSession(newScope) {
            // Reject stale account-change notifications superseded by a newer switch (e.g. rapid A -> B -> C).
            return false
        }
        let resolvedScope = auth?.activeScopeSnapshot ?? newScope
        if let prev = lastConfirmedAccountScope,
           let cur = resolvedScope,
           prev.isDemoMode == cur.isDemoMode,
           prev.userId == cur.userId,
           prev.epoch == cur.epoch {
            return true
        }
        if lastConfirmedAccountScope == nil,
           let cur = resolvedScope,
           (try? glanceStore.isPersonalizedDataClean(forOwner: Self.persistedOwnerKey(for: cur))) == true {
            lastConfirmedAccountScope = cur
            return true
        }
        return await performAccountPurge(targetScope: resolvedScope)
    }

    private func performAccountPurge(
        targetScope: AuthSessionManager.ActiveAccountScopeSnapshot?
    ) async -> Bool {
        guard !isRetired else { return false }
        if let targetScope, let auth, !auth.activeScopeSnapshot.matchesActiveSession(targetScope) {
            return false
        }
        if pendingFilterPurge {
            // Drain any pending full NSFW/filter purge so disallowed public feeds (e.g. `rank`)
            // are never left behind when an account switch interleaves with a policy tightening.
            let fullOK = await reconcileWithCurrentSettings()
            if !fullOK { return false }
        }
        let resolvedTarget = auth?.activeScopeSnapshot ?? targetScope
        if let targetScope, let resolvedTarget, !resolvedTarget.matchesActiveSession(targetScope) {
            return false
        }
        publishEpoch &+= 1
        let targetEpoch = publishEpoch
        let owner = (auth != nil || resolvedTarget != nil) ? Self.persistedOwnerKey(for: resolvedTarget) : nil
        let ok = await executeStoreWriteWithRetry(
            expectedEpoch: targetEpoch,
            expectedScope: resolvedTarget
        ) { [glanceStore] in
            try glanceStore.purgePersonalizedSources(ownerScope: owner)
        }
        if ok && !isRetired {
            if publishEpoch == targetEpoch && isScopeStillValid(resolvedTarget) {
                lastConfirmedAccountScope = resolvedTarget
            }
            reloadWidgetTimelines()
        }
        return ok
    }

    /// Shared widget preferences (`widget_illust_type`, `widget_hide_text`) are exclusively mirrored
    /// by `AppSettingsStore`; this helper only notifies WidgetKit when the publisher is still live.
    private func reloadWidgetTimelines() {
        #if !targetEnvironment(macCatalyst)
        guard !isRetired, !settings.isDemoMode else { return }
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")
        #endif
        #endif
    }

    public static func makeThumbnailJPEG(at url: URL, maxPixelSize: Int, quality: Double) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCache: false,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
