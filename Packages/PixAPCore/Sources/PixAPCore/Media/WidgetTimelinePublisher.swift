import Foundation
import ImageIO
import UniformTypeIdentifiers
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Pure Swift replacement for Dart `LightingStore._publishWidgetSource` + `AppWidgetPlugin`.
/// Writes filtered artworks & 1024px JPEG thumbnails into `<AppGroup>/DB/glanceillustpersist.db`
/// and triggers `WidgetCenter.shared.reloadTimelines(ofKind: "Tinker")`.
public actor WidgetTimelinePublisher {
    private let glanceStore: GlanceIllustStore
    private let settings: AppSettingsStore
    private let muteStore: MuteStore
    private let imagePipeline: PixAPImagePipeline
    private let auth: AuthSessionManager?
    /// Tracks the last account scope whose personalized widget records are confirmed clean/owned in SQLite.
    /// Starts `nil` on initialization so persisted `glance_meta` ownership is verified before trusting the
    /// active login session (protecting against an app termination after an unpurged account switch).
    private var lastConfirmedAccountScope: AuthSessionManager.ActiveAccountScopeSnapshot?
    private var publishEpoch: UInt64 = 0
    private var fullPurgeEpoch: UInt64 = 0
    private var pendingFilterPurge = false
    private var sourcePublishGeneration: [String: UInt64] = [:]
    private var lastAppliedWidgetPolicy: WidgetNsfwPolicy
    private var lastAppliedHideSpoiler: Bool
    private var lastAppliedHideAI: Bool
    private var lastAppliedWidgetType: String
    private var lastPurgedForPolicy: WidgetNsfwPolicy?
    nonisolated(unsafe) private var settingsObserver: NSObjectProtocol?
    nonisolated(unsafe) private var muteObserver: NSObjectProtocol?

    public init(
        glanceStore: GlanceIllustStore,
        settings: AppSettingsStore,
        muteStore: MuteStore,
        imagePipeline: PixAPImagePipeline,
        auth: AuthSessionManager? = nil
    ) {
        self.glanceStore = glanceStore
        self.settings = settings
        self.muteStore = muteStore
        self.imagePipeline = imagePipeline
        self.auth = auth
        self.lastConfirmedAccountScope = nil
        self.lastAppliedWidgetPolicy = settings.widgetNsfwPolicy
        self.lastAppliedHideSpoiler = settings.spoilerFilterRule != .show
        self.lastAppliedHideAI = settings.banAIIllust || settings.aiFilterRule != .show
        self.lastAppliedWidgetType = settings.widgetIllustType
        self.lastPurgedForPolicy = nil
        #if !targetEnvironment(macCatalyst)
        self.settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: settings,
            queue: nil
        ) { [weak self] notification in
            let category = AppSettingsStore.changeCategory(from: notification)
            guard !category.intersection([.contentFilter, .other]).isEmpty else { return }
            guard let self else { return }
            Task {
                _ = await self.reconcileWithCurrentSettings()
            }
        }
        self.muteObserver = NotificationCenter.default.addObserver(
            forName: .pixapMuteDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            Task {
                await self.reconcileWithCurrentMuteRules()
            }
        }
        #endif
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        if let muteObserver {
            NotificationCenter.default.removeObserver(muteObserver)
        }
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
        guard let expectedScope, let auth else { return true }
        return auth.activeScopeSnapshot.matchesActiveSession(expectedScope)
    }

    /// Ensures personalized widget rows from any previous account are purged before allowing new publishes.
    /// Returns `false` if cleanup is required and fails, blocking `publish()` from refreshing timelines
    /// while stale personalized rows remain in SQLite.
    private func ensureAccountTransitionPurgedIfNeeded() async -> Bool {
        guard !settings.isDemoMode, let auth else { return true }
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
        #if targetEnvironment(macCatalyst)
        return
        #endif
        guard !settings.isDemoMode, isScopeStillValid(expectedScope) else { return }
        if pendingFilterPurge {
            guard await reconcileWithCurrentSettings() else { return }
        }
        guard await ensureAccountTransitionPurgedIfNeeded() else { return }
        guard !settings.isDemoMode, isScopeStillValid(expectedScope) else { return }
        let expectedEpoch = publishEpoch
        let nextSourceGen = (sourcePublishGeneration[sourceType] ?? 0) &+ 1
        sourcePublishGeneration[sourceType] = nextSourceGen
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
            // Clear stale/sensitive records for this source so previously published NSFW items never linger.
            let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
            let committed = await executeStoreWriteWithRetry(
                expectedEpoch: expectedEpoch,
                sourceType: sourceType,
                expectedSourceGen: nextSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                try glanceStore.replaceSource(type: sourceType, entries: [], ownerScope: ownerKey)
            }
            if committed && publishEpoch == expectedEpoch && sourcePublishGeneration[sourceType] == nextSourceGen && isScopeStillValid(expectedScope) {
                reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
            }
            return
        }

        let candidates = Array(filtered.prefix(40))
        let sample = Array(candidates.shuffled().prefix(6))
        let pipeline = self.imagePipeline

        // Concurrently fetch & compress up to 6 thumbnails BEFORE touching SQLite so widgets never see an empty-thumbnail window.
        let thumbnails: [Int: Data] = await withTaskGroup(of: (Int, Data?).self) { group in
            for ill in sample {
                let illustId = ill.id
                let url = ill.imageUrls.large.isEmpty ? ill.imageUrls.medium : ill.imageUrls.large
                group.addTask(priority: .utility) {
                    guard let fileURL = try? await pipeline.fetchImageFileURL(for: url) else {
                        return (illustId, nil)
                    }
                    let jpeg = Self.makeThumbnailJPEG(at: fileURL, maxPixelSize: 1024, quality: 0.82)
                    return (illustId, jpeg)
                }
            }
            var map: [Int: Data] = [:]
            for await (illustId, jpeg) in group {
                if let jpeg {
                    map[illustId] = jpeg
                }
            }
            return map
        }

        // Guard against actor reentrancy: abort if policy tightened, cache cleared, newer same-source publish started, or account switched.
        guard publishEpoch == expectedEpoch,
              sourcePublishGeneration[sourceType] == nextSourceGen,
              !Task.isCancelled,
              !settings.isDemoMode,
              isScopeStillValid(expectedScope) else {
            return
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
            let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
            let committed = await executeStoreWriteWithRetry(
                expectedEpoch: expectedEpoch,
                sourceType: sourceType,
                expectedSourceGen: nextSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                try glanceStore.replaceSource(type: sourceType, entries: [], ownerScope: ownerKey)
            }
            if committed && publishEpoch == expectedEpoch && sourcePublishGeneration[sourceType] == nextSourceGen && isScopeStillValid(expectedScope) {
                reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
            }
            return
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
            sourceType: sourceType,
            expectedSourceGen: nextSourceGen,
            expectedScope: expectedScope
        ) { [glanceStore] in
            try glanceStore.replaceSource(type: sourceType, entries: records, ownerScope: ownerKey)
        }
        if committed && publishEpoch == expectedEpoch && sourcePublishGeneration[sourceType] == nextSourceGen && isScopeStillValid(expectedScope) {
            reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
        }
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

    @discardableResult
    private func executeStoreWriteWithRetry(
        expectedEpoch: UInt64? = nil,
        expectedFullPurgeEpoch: UInt64? = nil,
        sourceType: String? = nil,
        expectedSourceGen: UInt64? = nil,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        allowInDemoMode: Bool = false,
        _ op: @Sendable () throws -> Void
    ) async -> Bool {
        for attempt in 0..<3 {
            let sourceGenMatches: Bool
            if let sourceType, let expectedSourceGen {
                sourceGenMatches = (sourcePublishGeneration[sourceType] == expectedSourceGen)
            } else {
                sourceGenMatches = true
            }
            let publishEpochMatches = expectedEpoch.map { publishEpoch == $0 } ?? true
            let fullPurgeMatches = expectedFullPurgeEpoch.map { fullPurgeEpoch == $0 } ?? true
            guard publishEpochMatches,
                  fullPurgeMatches,
                  sourceGenMatches,
                  !Task.isCancelled,
                  (allowInDemoMode || !settings.isDemoMode),
                  isScopeStillValid(expectedScope) else {
                return false
            }
            do {
                try op()
                return true
            } catch {
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: 60_000_000)
                }
            }
        }
        return false
    }

    public func setRecommendType(_ type: String) {
        lastAppliedWidgetType = type
        settings.widgetIllustType = type
        reloadWidgetTimelines(selectedSourceType: type)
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
        guard !settings.isDemoMode else { return true }
        let newPolicy = settings.widgetNsfwPolicy
        let newHideSpoiler = settings.spoilerFilterRule != .show
        let newHideAI = settings.banAIIllust || settings.aiFilterRule != .show
        let newType = settings.widgetIllustType

        let policyTightened = Self.isPolicyTightened(from: lastAppliedWidgetPolicy, to: newPolicy)
        let filterTightened = (!lastAppliedHideSpoiler && newHideSpoiler) || (!lastAppliedHideAI && newHideAI)
        let typeChanged = (newType != lastAppliedWidgetType)

        if policyTightened || filterTightened || pendingFilterPurge {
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

        lastAppliedWidgetPolicy = newPolicy
        lastAppliedHideSpoiler = newHideSpoiler
        lastAppliedHideAI = newHideAI
        lastAppliedWidgetType = newType

        if policyTightened || filterTightened || typeChanged {
            reloadWidgetTimelines(selectedSourceType: newType)
        }
        return true
    }

    /// Removes cached widget records matching updated `MuteStore` rules (artwork, author, or persisted tags)
    /// without ever re-stamping personalized ownership metadata, and reloads the widget timeline on change.
    public func reconcileWithCurrentMuteRules() async {
        #if targetEnvironment(macCatalyst)
        return
        #endif
        guard !settings.isDemoMode else { return }
        // Always ensure any pending account transition purge completes first so stale personalized rows
        // from a prior account are never inspected or retained under the new account.
        let clean = await handleAccountDidChange(newScope: auth?.activeScopeSnapshot)
        guard clean else { return }

        let expectedScope = auth?.activeScopeSnapshot
        let ownerKey = currentOwnerScopeKey(fallback: expectedScope)
        let muteSnapshot = muteStore.snapshot()
        let hasActiveTagMutes = !muteSnapshot.banTags.isEmpty
        let sources = Set(["recom", "rank", "follow_illust", settings.widgetIllustType])
        var didChangeAny = false

        for sourceType in sources {
            let expectedEpoch = publishEpoch
            let expectedSourceGen = sourcePublishGeneration[sourceType]
            var deletedInSource = 0
            let committed = await executeStoreWriteWithRetry(
                expectedEpoch: expectedEpoch,
                sourceType: sourceType,
                expectedSourceGen: expectedSourceGen,
                expectedScope: expectedScope
            ) { [glanceStore] in
                deletedInSource = try glanceStore.deleteRowsMatching(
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
            if committed && deletedInSource > 0 {
                didChangeAny = true
            }
        }

        if didChangeAny {
            reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
        }
    }

    /// Purges cached widget artworks immediately when the user tightens `widgetNsfwPolicy`
    /// so disallowed NSFW items vanish from the Home Screen without waiting for the next feed load.
    public func handleNsfwPolicyChanged(from oldPolicy: WidgetNsfwPolicy, to newPolicy: WidgetNsfwPolicy) async {
        #if targetEnvironment(macCatalyst)
        return
        #endif
        guard !settings.isDemoMode else { return }
        if Self.isPolicyTightened(from: oldPolicy, to: newPolicy) {
            if lastAppliedWidgetPolicy == newPolicy && lastPurgedForPolicy == newPolicy {
                return
            }
            lastAppliedWidgetPolicy = oldPolicy
            _ = await reconcileWithCurrentSettings()
            return
        }
        lastAppliedWidgetPolicy = newPolicy
        lastPurgedForPolicy = nil
        reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
    }

    /// Invalidates in-flight widget publishes and purges all cached widget feeds (called on cache clear).
    @discardableResult
    public func purgeAll() async -> Bool {
        #if targetEnvironment(macCatalyst)
        return true
        #endif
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
        if ok {
            pendingFilterPurge = false
            if publishEpoch == targetEpoch {
                lastConfirmedAccountScope = liveScope
            }
            reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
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
        guard !settings.isDemoMode else { return true }
        let resolvedScope = newScope ?? auth?.activeScopeSnapshot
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
        if pendingFilterPurge {
            // Drain any pending full NSFW/filter purge so disallowed public feeds (e.g. `rank`)
            // are never left behind when an account switch interleaves with a policy tightening.
            let fullOK = await reconcileWithCurrentSettings()
            if !fullOK { return false }
        }
        publishEpoch &+= 1
        let targetEpoch = publishEpoch
        let resolvedTarget = targetScope ?? auth?.activeScopeSnapshot
        let owner = (auth != nil || targetScope != nil) ? Self.persistedOwnerKey(for: resolvedTarget) : nil
        let ok = await executeStoreWriteWithRetry(expectedEpoch: targetEpoch) { [glanceStore] in
            try glanceStore.purgePersonalizedSources(ownerScope: owner)
        }
        if ok {
            if publishEpoch == targetEpoch {
                lastConfirmedAccountScope = resolvedTarget
            }
            reloadWidgetTimelines(selectedSourceType: settings.widgetIllustType)
        }
        return ok
    }

    private func reloadWidgetTimelines(selectedSourceType: String) {
        #if !targetEnvironment(macCatalyst)
        guard !settings.isDemoMode else { return }
        settings.appGroupDefaults?.set(selectedSourceType, forKey: "widget_illust_type")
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
