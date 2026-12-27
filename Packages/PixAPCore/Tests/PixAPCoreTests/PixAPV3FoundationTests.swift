import XCTest
@testable import PixAPCore

final class PixAPV3FoundationTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-v3-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.duke486.pixap.v3tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    // MARK: - 1. LocalBookmarkTagIndexStore

    func testBookmarkTagIndexLatestTranslationWinsAndPreservesNonEmpty() throws {
        let dir = try makeTempDirectory()
        let store = LocalBookmarkTagIndexStore(
            path: dir.appendingPathComponent(LocalBookmarkTagIndexStore.filename).path
        )
        defer { store.close() }

        try store.indexWorkTags(
            accountKey: "acct_1",
            mediaType: .illustManga,
            workId: 101,
            tags: [
                BookmarkTagInput(jp: "青空", translated: "蓝天"),
                BookmarkTagInput(jp: "透明感", translated: "透明感"),
            ],
            updatedAtMs: 1_000
        )

        // Newer artwork translates "青空" differently -> latest translation wins.
        try store.indexWorkTags(
            accountKey: "acct_1",
            mediaType: .illustManga,
            workId: 102,
            tags: [
                BookmarkTagInput(jp: "青空", translated: "晴空"),
            ],
            updatedAtMs: 2_000
        )

        // Third artwork has no translation for "青空" -> existing non-empty translation is preserved.
        try store.indexWorkTags(
            accountKey: "acct_1",
            mediaType: .illustManga,
            workId: 103,
            tags: [
                BookmarkTagInput(jp: "青空", translated: nil),
            ],
            updatedAtMs: 3_000
        )

        // Account isolation check
        try store.indexWorkTags(
            accountKey: "acct_2",
            mediaType: .illustManga,
            workId: 201,
            tags: [BookmarkTagInput(jp: "青空", translated: "账号二译文")],
            updatedAtMs: 4_000
        )

        let tags1 = try store.indexedTags(accountKey: "acct_1", mediaType: .illustManga)
        XCTAssertEqual(tags1.count, 2)
        XCTAssertEqual(tags1[0].jp, "青空")
        XCTAssertEqual(tags1[0].translated, "晴空")
        XCTAssertEqual(tags1[0].workCount, 3)

        let workIds = try store.workIds(accountKey: "acct_1", mediaType: .illustManga, tagJP: "青空")
        XCTAssertEqual(workIds, Set([101, 102, 103]))

        // Unbookmark work 101 -> "透明感" is orphaned and pruned, "青空" remains with 2 works
        try store.removeWork(accountKey: "acct_1", mediaType: .illustManga, workId: 101)
        let afterRemove = try store.indexedTags(accountKey: "acct_1", mediaType: .illustManga)
        XCTAssertEqual(afterRemove.map(\.jp), ["青空"])
        XCTAssertEqual(afterRemove[0].workCount, 2)

        // Account 2 untouched
        let tags2 = try store.indexedTags(accountKey: "acct_2", mediaType: .illustManga)
        XCTAssertEqual(tags2.first?.translated, "账号二译文")
    }

    func testBookmarkTagIndexFullBackupRoundTrip() throws {
        let dir = try makeTempDirectory()
        let srcDefaults = makeIsolatedDefaults()
        let dstDefaults = makeIsolatedDefaults()

        let srcSettings = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: nil, isDemoMode: false)
        let srcStore = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("src.db").path)
        defer { srcStore.close() }

        srcSettings.bookmarkTagFilterEnabled = true
        srcSettings.mangaRankingModeList = ["week_manga", "day_manga"]
        srcSettings.novelRankingModeList = ["week", "day"]
        srcSettings.macOpenArtworkInNewWindow = true
        srcSettings.aiAllowSensitiveTranslation = true
        srcSettings.aiRouteSensitiveToSecondary = true
        srcSettings.aiSecondaryBaseURL = "https://secondary.example.com/v1"
        srcSettings.aiSecondaryModel = "secondary-model"

        try srcStore.indexWorkTags(
            accountKey: "u1",
            mediaType: .novel,
            workId: 501,
            tags: [BookmarkTagInput(jp: "星空", translated: "星空奇幻")],
            updatedAtMs: 5_000
        )

        let backupData = try srcSettings.exportFullBackupJSON(bookmarkTagIndexStore: srcStore)

        let dstSettings = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: nil, isDemoMode: false)
        let dstStore = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("dst.db").path)
        defer { dstStore.close() }

        _ = try dstSettings.importFullBackupJSON(backupData, bookmarkTagIndexStore: dstStore)

        XCTAssertTrue(dstSettings.bookmarkTagFilterEnabled)
        XCTAssertEqual(dstSettings.mangaRankingModeList, ["week_manga", "day_manga"])
        XCTAssertEqual(dstSettings.novelRankingModeList, ["week", "day"])
        XCTAssertTrue(dstSettings.macOpenArtworkInNewWindow)
        XCTAssertTrue(dstSettings.aiAllowSensitiveTranslation)
        // Security invariant: base URLs are never exported/restored from backup JSON, so
        // `aiRouteSensitiveToSecondary` resets to false to prevent deadlocking sensitive
        // translations on `.secondaryNotConfigured` until the user re-enters the endpoint.
        XCTAssertFalse(dstSettings.aiRouteSensitiveToSecondary)
        XCTAssertEqual(dstSettings.aiSecondaryBaseURL, "")
        XCTAssertEqual(dstSettings.aiSecondaryModel, "secondary-model")

        let restoredTags = try dstStore.indexedTags(accountKey: "u1", mediaType: .novel)
        XCTAssertEqual(restoredTags.count, 1)
        XCTAssertEqual(restoredTags[0].jp, "星空")
        XCTAssertEqual(restoredTags[0].translated, "星空奇幻")
    }

    func testBookmarkTagIndexBatchWriteDoesNotResurrectWorkUnbookmarkedInFlight() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixAPBookmarkBatchRace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("idx.db").path)
        defer { store.close() }

        // 1. Capture revision before an async bookmark-list fetch starts.
        let capturedRev = store.currentMutationRevision()
        let capturedAtMs: Int64 = 10_000

        // 2. While the fetch is in flight, user unbookmarks work 101.
        try store.removeWork(accountKey: "u1", mediaType: .illustManga, workId: 101, updatedAtMs: 10_500)

        // 3. Delayed batch write from the older fetch arrives with work 101 and work 102.
        try store.indexWorksBatch(
            accountKey: "u1",
            mediaType: .illustManga,
            works: [
                (workId: 101, tags: [BookmarkTagInput(jp: "removedTag", translated: "已取消")]),
                (workId: 102, tags: [BookmarkTagInput(jp: "keptTag", translated: "保留")]),
            ],
            updatedAtMs: capturedAtMs,
            capturedRevision: capturedRev
        )

        let tags = try store.indexedTags(accountKey: "u1", mediaType: .illustManga)
        XCTAssertEqual(tags.map(\.jp), ["keptTag"])
        let workSets = try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga)
        XCTAssertNil(workSets[101])
        XCTAssertEqual(workSets[102], Set(["keptTag"]))
    }

    func testGlanceDeleteRowsMatchingNeverRestampsOwnerAndPersistsTagsAcrossReopen() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixAPGlanceMuteOwner-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let dbPath = dir.appendingPathComponent("glance.db").path
        let store1 = GlanceIllustStore(databasePath: dbPath)
        let tagsJson = GlanceIllustRecord.encodeTags([("spoilerTag", "剧透")])
        try store1.replaceSource(
            type: "recom",
            entries: [
                GlanceIllustRecord(illustId: 1, userId: 10, pictureUrl: "https://i.pximg.net/1.jpg", type: "recom", tagsJson: tagsJson),
                GlanceIllustRecord(illustId: 2, userId: 20, pictureUrl: "https://i.pximg.net/2.jpg", type: "recom", tagsJson: GlanceIllustRecord.encodeTags([("safe", nil)])),
            ],
            ownerScope: "u:A"
        )
        store1.close()

        // Re-open store (simulating app restart) and attempt deleteRowsMatching under mismatched owner u:B.
        let store2 = GlanceIllustStore(databasePath: dbPath)
        defer { store2.close() }
        let wrongOwnerDeleted = try store2.deleteRowsMatching(type: "recom", expectedPersonalizedOwner: "u:B") { _ in true }
        XCTAssertEqual(wrongOwnerDeleted, 0)
        // Crucial: personalized_owner must STILL NOT match u:B!
        XCTAssertFalse(try store2.isPersonalizedDataClean(forOwner: "u:B"))
        XCTAssertTrue(try store2.isPersonalizedDataClean(forOwner: "u:A"))

        // Under true owner u:A, persisted tags_json survives reopen and deletes only the muted tag row.
        let matchedOwnerDeleted = try store2.deleteRowsMatching(type: "recom", expectedPersonalizedOwner: "u:A") { rec in
            let tags = GlanceIllustRecord.decodeTags(rec.tagsJson) ?? []
            return tags.contains { $0.0 == "spoilerTag" }
        }
        XCTAssertEqual(matchedOwnerDeleted, 1)
        let remaining = try store2.fetch(type: "recom")
        XCTAssertEqual(remaining.map(\.illustId), [2])
    }

    func testBookmarkTagIndexRebookmarkAfterUnbookmarkBlocksOlderBatchOverwrite() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixAPBookmarkRebookmarkRace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("idx.db").path)
        defer { store.close() }

        let capturedRev = store.currentMutationRevision()
        let capturedAtMs: Int64 = 10_000

        // Unbookmark (rev + 1) then immediately re-bookmark with fresh tags (rev + 2).
        try store.removeWork(accountKey: "u1", mediaType: .illustManga, workId: 101, updatedAtMs: 10_100)
        try store.indexWorkTags(
            accountKey: "u1",
            mediaType: .illustManga,
            workId: 101,
            tags: [BookmarkTagInput(jp: "freshTag", translated: "新标签")],
            updatedAtMs: 10_200
        )

        // Delayed older batch from capturedRev arrives with stale tags -> must NOT overwrite freshTag!
        try store.indexWorksBatch(
            accountKey: "u1",
            mediaType: .illustManga,
            works: [(workId: 101, tags: [BookmarkTagInput(jp: "staleTag", translated: "旧标签")])],
            updatedAtMs: capturedAtMs,
            capturedRevision: capturedRev
        )

        let workSets = try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga)
        XCTAssertEqual(workSets[101], Set(["freshTag"]))

        // Two concurrent batches capturing the same millisecond timestamp: once newer batch commits,
        // mutationRevision advances so an older batch captured before it cannot overwrite the newer tags.
        let olderRev = store.currentMutationRevision()
        let newerRev = store.currentMutationRevision()
        let sameMs: Int64 = 20_000
        try store.indexWorksBatch(
            accountKey: "u1",
            mediaType: .illustManga,
            works: [(workId: 202, tags: [BookmarkTagInput(jp: "newerBatchTag", translated: "新批次")])],
            updatedAtMs: sameMs,
            capturedRevision: newerRev
        )
        XCTAssertGreaterThan(store.currentMutationRevision(), olderRev)
        try store.indexWorksBatch(
            accountKey: "u1",
            mediaType: .illustManga,
            works: [(workId: 202, tags: [BookmarkTagInput(jp: "olderBatchTag", translated: "旧批次")])],
            updatedAtMs: sameMs,
            capturedRevision: olderRev
        )
        let afterBatchRace = try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga)
        XCTAssertEqual(afterBatchRace[202], Set(["newerBatchTag"]))
    }

    func testGlanceTimelineCommitTokenRejectedWhenPublicRankMutedAfterRead() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PixAPGlanceRankRev-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = GlanceIllustStore(databasePath: dir.appendingPathComponent("glance.db").path)
        defer { store.close() }

        try store.replaceSource(
            type: "rank",
            entries: [
                GlanceIllustRecord(illustId: 1, userId: 10, pictureUrl: "https://i.pximg.net/1.jpg", type: "rank"),
                GlanceIllustRecord(illustId: 2, userId: 20, pictureUrl: "https://i.pximg.net/2.jpg", type: "rank"),
            ]
        )

        let token = store.withWidgetReadSessionValidatingCommit(type: "rank") { _, _, t in t }
        XCTAssertTrue(store.isTimelineCommitAuthorized(token))

        // Main app deletes muted row from public `rank` while widget timeline was decoding/downloading.
        let deleted = try store.deleteRowsMatching(type: "rank", expectedPersonalizedOwner: nil) { $0.illustId == 1 }
        XCTAssertEqual(deleted, 1)

        // Old read token must now fail commit authorization even for public `rank`!
        XCTAssertFalse(store.isTimelineCommitAuthorized(token))
    }

    func testNovelContinueReadingStoreBlocksStaleSessionResurrectionAfterClearAndDelete() {
        let defaults = makeIsolatedDefaults()
        let store = NovelContinueReadingStore(
            defaults: defaults,
            keyPrefix: "test.continue.",
            legacyClaimedKey: "test.continue.claimed"
        )
        let scope = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false,
            userId: "42",
            accountCount: 1,
            accountStoreReadable: true,
            epoch: 1
        )
        let sampleNovel = PixivNovel(
            id: 77,
            title: "Sample",
            caption: "",
            xRestrict: 0,
            imageUrls: PixivImageUrls(squareMedium: "https://i.pximg.net/s.jpg", medium: "https://i.pximg.net/m.jpg", large: "https://i.pximg.net/l.jpg"),
            tags: [],
            user: PixivUser(id: 9, name: "Author"),
            series: PixivNovelSeriesRef(id: nil, title: nil),
            isXRestricted: false,
            novelAIType: 1
        )

        let epochBefore = store.currentClearEpoch(for: scope)
        let delBefore = store.currentNovelDeletionVersion(novelId: 77, for: scope)
        XCTAssertTrue(store.upsert(
            novel: sampleNovel,
            liveScope: scope,
            expectedScope: scope,
            expectedClearEpoch: epochBefore,
            expectedNovelDeletionVersion: delBefore
        ))
        XCTAssertEqual(store.loadRecords(for: scope).map(\.novelId), [77])

        // Single delete blocks stale session upsert.
        store.remove(novelId: 77, scope: scope)
        XCTAssertTrue(store.loadRecords(for: scope).isEmpty)
        XCTAssertFalse(store.upsert(
            novel: sampleNovel,
            liveScope: scope,
            expectedScope: scope,
            expectedClearEpoch: epochBefore,
            expectedNovelDeletionVersion: delBefore
        ))
        XCTAssertTrue(store.loadRecords(for: scope).isEmpty)

        // Fresh session can record again, then global clearAll blocks stale upsert.
        let epochAfterDel = store.currentClearEpoch(for: scope)
        let delAfterDel = store.currentNovelDeletionVersion(novelId: 77, for: scope)
        XCTAssertTrue(store.upsert(
            novel: sampleNovel,
            liveScope: scope,
            expectedScope: scope,
            expectedClearEpoch: epochAfterDel,
            expectedNovelDeletionVersion: delAfterDel
        ))
        store.clearAll(scope: scope, clearAllScopes: true)
        XCTAssertTrue(store.loadRecords(for: scope).isEmpty)
        XCTAssertFalse(store.upsert(
            novel: sampleNovel,
            liveScope: scope,
            expectedScope: scope,
            expectedClearEpoch: epochAfterDel,
            expectedNovelDeletionVersion: delAfterDel
        ))
        XCTAssertTrue(store.loadRecords(for: scope).isEmpty)
    }

    // MARK: - 2. FeedArtistCacheStore

    func testFeedArtistOrderingAndSingleAuthorFloodFallback() {
        let defaults = makeIsolatedDefaults()
        let cache = FeedArtistCacheStore(defaults: defaults)
        let scope = "live:12345"

        let a1 = CachedFeedArtist(userId: 1, name: "A1", avatarURL: "u1")
        let a2 = CachedFeedArtist(userId: 2, name: "A2", avatarURL: "u2")
        let a3 = CachedFeedArtist(userId: 3, name: "A3", avatarURL: "u3")
        let a4 = CachedFeedArtist(userId: 4, name: "A4", avatarURL: "u4")

        cache.recordFollowingArtists([a1, a2, a3, a4], scopeKey: scope)
        cache.recordFeedArtists([a3, a2], scopeKey: scope, media: .illustManga)
        cache.recordFeedArtists([a4], scopeKey: scope, media: .novel)

        // Single-author flood on illust feed (only a1 appears on page 1) -> falls back to historical [a3, a2] then following [a4]
        let illustOrdered = cache.resolvedAvatars(
            liveFeedArtists: [a1, a1, a1],
            scopeKey: scope,
            media: .illustManga,
            limit: 3
        )
        XCTAssertEqual(illustOrdered.map(\.userId), [1, 3, 2])

        // Novel feed is ordered independently (a2 posted newest novel -> [a2, a4, a1, a3])
        let novelOrdered = cache.resolvedAvatars(
            liveFeedArtists: [a2],
            scopeKey: scope,
            media: .novel,
            limit: 10
        )
        XCTAssertEqual(novelOrdered.map(\.userId), [2, 4, 1, 3])

        // Removing an unfollowed artist purges across media buckets
        cache.removeArtist(userId: 3, scopeKey: scope)
        let afterUnfollow = cache.resolvedAvatars(
            liveFeedArtists: [a1],
            scopeKey: scope,
            media: .illustManga,
            limit: 10
        )
        XCTAssertFalse(afterUnfollow.map(\.userId).contains(3))
    }

    // MARK: - 3. MangaContinueReadingStore

    func testMangaContinueReadingStoreEligibilityAndEpochGuards() {
        let defaults = makeIsolatedDefaults()
        let store = MangaContinueReadingStore(defaults: defaults)
        let scope = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false,
            userId: "42",
            accountCount: 1,
            accountStoreReadable: true,
            epoch: 1
        )

        // Short standalone manga (3 pages, no series) is ignored
        let shortStandalone = MangaContinueReadingStore.Entry(
            illustId: 10,
            seriesId: nil,
            title: "Short 4-koma",
            authorName: "Author",
            pageIndex: 1,
            pageCount: 3
        )
        XCTAssertFalse(store.record(shortStandalone, liveScope: scope))

        // Serialized manga (even 3 pages) is recorded
        let seriesEp1 = MangaContinueReadingStore.Entry(
            illustId: 20,
            seriesId: 901,
            seriesTitle: "Series A",
            title: "Ep 1",
            authorName: "Author",
            pageIndex: 1,
            pageCount: 3,
            updatedAtMs: 1_000
        )
        XCTAssertTrue(store.record(seriesEp1, liveScope: scope))

        // Newer episode in same series replaces Ep 1
        let seriesEp2 = MangaContinueReadingStore.Entry(
            illustId: 21,
            seriesId: 901,
            seriesTitle: "Series A",
            title: "Ep 2",
            authorName: "Author",
            pageIndex: 0,
            pageCount: 4,
            updatedAtMs: 2_000
        )
        XCTAssertTrue(store.record(seriesEp2, liveScope: scope))
        XCTAssertEqual(store.recentEntries(for: scope).map(\.illustId), [21])

        // Long standalone manga recorded, then auto-removed once finished on last page
        let longManga = MangaContinueReadingStore.Entry(
            illustId: 30,
            seriesId: nil,
            title: "Long One-Shot",
            authorName: "Author",
            pageIndex: 4,
            pageCount: 16,
            updatedAtMs: 3_000
        )
        XCTAssertTrue(store.record(longManga, liveScope: scope))
        XCTAssertEqual(store.recentEntries(for: scope).map(\.illustId), [30, 21])

        let finishedLongManga = MangaContinueReadingStore.Entry(
            illustId: 30,
            seriesId: nil,
            title: "Long One-Shot",
            authorName: "Author",
            pageIndex: 15,
            pageCount: 16,
            updatedAtMs: 4_000
        )
        XCTAssertTrue(store.record(finishedLongManga, liveScope: scope))
        XCTAssertEqual(store.recentEntries(for: scope).map(\.illustId), [21])

        // Epoch guard blocks stale writes after clearAll
        let epochBeforeClear = store.currentClearEpoch(for: scope)
        store.clearAll(for: scope)
        XCTAssertFalse(
            store.record(seriesEp2, liveScope: scope, expectedScope: scope, expectedClearEpoch: epochBeforeClear)
        )
        XCTAssertTrue(store.recentEntries(for: scope).isEmpty)
    }

    // MARK: - 4. Fresh Install vs Existing User Defaults & Sensitive Routing

    func testSensitiveAITranslationFreshInstallVsExistingUserDefault() {
        // Brand-new installation -> default OFF
        let freshDefaults = makeIsolatedDefaults()
        let freshSettings = AppSettingsStore(defaults: freshDefaults, appGroupDefaults: nil, isDemoMode: false)
        XCTAssertFalse(freshSettings.aiAllowSensitiveTranslation)
        XCTAssertFalse(freshSettings.aiRouteSensitiveToSecondary)
        XCTAssertTrue(freshSettings.bookmarkTagFilterEnabled)

        // Existing 2.x installation (already has completed OOBE / language / network keys) -> default ON
        let existingDefaults = makeIsolatedDefaults()
        existingDefaults.set(["language", "network_v2"], forKey: "pixap.oobe_completed_steps")
        let upgradedSettings = AppSettingsStore(defaults: existingDefaults, appGroupDefaults: nil, isDemoMode: false)
        XCTAssertTrue(upgradedSettings.aiAllowSensitiveTranslation)
        XCTAssertFalse(upgradedSettings.aiRouteSensitiveToSecondary)
    }

    func testSensitiveTranslationRouterDecisions() {
        let primary = AIProviderEndpointConfig(baseURL: "https://primary.example/v1", model: "m1", apiKey: "k1")
        let secondary = AIProviderEndpointConfig(baseURL: "https://secondary.example/v1", model: "m2", apiKey: "k2")
        let incompleteSecondary = AIProviderEndpointConfig(baseURL: "https://secondary.example/v1", model: "m2", apiKey: "")

        // Non-sensitive always goes to primary
        XCTAssertEqual(
            SensitiveTranslationRouter.resolve(
                isSensitive: false,
                allowSensitiveAI: false,
                routeSensitiveToSecondary: true,
                primary: primary,
                secondary: secondary
            ),
            .usePrimary(primary)
        )

        // Sensitive + disallowed -> blockedByPolicy
        XCTAssertEqual(
            SensitiveTranslationRouter.resolve(
                isSensitive: true,
                allowSensitiveAI: false,
                routeSensitiveToSecondary: true,
                primary: primary,
                secondary: secondary
            ),
            .blockedByPolicy
        )

        // Sensitive + allowed + route secondary OFF -> primary
        XCTAssertEqual(
            SensitiveTranslationRouter.resolve(
                isSensitive: true,
                allowSensitiveAI: true,
                routeSensitiveToSecondary: false,
                primary: primary,
                secondary: secondary
            ),
            .usePrimary(primary)
        )

        // Sensitive + allowed + route secondary ON + configured -> secondary
        XCTAssertEqual(
            SensitiveTranslationRouter.resolve(
                isSensitive: true,
                allowSensitiveAI: true,
                routeSensitiveToSecondary: true,
                primary: primary,
                secondary: secondary
            ),
            .useSecondary(secondary)
        )

        // Sensitive + allowed + route secondary ON + incomplete -> secondaryNotConfigured (never leaks to primary!)
        XCTAssertEqual(
            SensitiveTranslationRouter.resolve(
                isSensitive: true,
                allowSensitiveAI: true,
                routeSensitiveToSecondary: true,
                primary: primary,
                secondary: incompleteSecondary
            ),
            .secondaryNotConfigured
        )
    }

    // MARK: - 5. DemoMode 3.0 APIs

    func testDemoModeV3NovelAndRecommendedArtistAPIs() async throws {
        let dir = try makeTempDirectory()
        let defaults = makeIsolatedDefaults()
        let runtime = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults,
            documentsDirectory: dir,
            cachesDirectory: dir.appendingPathComponent("caches")
        )
        defer { runtime.closeAllDatabases() }

        let newNovels = try await runtime.api.getNewNovels()
        XCTAssertFalse(newNovels.novels.isEmpty)

        let friendNovels = try await runtime.api.getMyPixivNovels()
        XCTAssertFalse(friendNovels.novels.isEmpty)

        let recArtists = try await runtime.api.getUserRecommended(nextURL: nil)
        XCTAssertFalse(recArtists.userPreviews.isEmpty)
    }

    // MARK: - 6. Regression Tests (Codex Audit Fixes)

    func testSecondaryAPIKeyVaultDemoModeNeverMutatesLiveKeychain() {
        var backingKeychain = "sk-live-secret-123"
        var keychainWriteCount = 0
        let vault = SecondaryTranslationKeyVault(
            loadFromKeychain: { backingKeychain },
            saveToKeychain: { newValue in
                keychainWriteCount += 1
                backingKeychain = newValue
                return true
            }
        )

        XCTAssertEqual(vault.load(isDemoMode: false), "sk-live-secret-123")
        XCTAssertEqual(vault.load(isDemoMode: true), "")

        // Edit and clear inside DemoMode -> MUST NOT touch live Keychain!
        XCTAssertTrue(vault.save("sk-demo-temp", isDemoMode: true))
        XCTAssertEqual(vault.load(isDemoMode: true), "sk-demo-temp")
        XCTAssertTrue(vault.save("", isDemoMode: true))
        XCTAssertEqual(vault.load(isDemoMode: true), "")
        XCTAssertEqual(keychainWriteCount, 0)
        XCTAssertEqual(backingKeychain, "sk-live-secret-123")
        XCTAssertEqual(vault.load(isDemoMode: false), "sk-live-secret-123")

        // Live save still persists normally
        XCTAssertTrue(vault.save("sk-live-updated", isDemoMode: false))
        XCTAssertEqual(keychainWriteCount, 1)
        XCTAssertEqual(backingKeychain, "sk-live-updated")
    }

    func testMangaContinueReadingMetadataPersistenceAndLegacyDecodeSafety() throws {
        // Legacy persisted JSON without classification keys must decode with `hasContentMetadata == false`.
        let legacyJSON = """
        [{"illustId":999,"title":"Legacy Manga","authorName":"Author","pageIndex":3,"pageCount":16,"updatedAtMs":1000}]
        """
        let decodedLegacy = try JSONDecoder().decode([MangaContinueReadingStore.Entry].self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.count, 1)
        XCTAssertFalse(decodedLegacy[0].hasContentMetadata)

        // New records persist full content-filter classification metadata.
        let defaults = makeIsolatedDefaults()
        let store = MangaContinueReadingStore(defaults: defaults, keyPrefix: "test.manga.meta.")
        let scope = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "1001", accountCount: 1, accountStoreReadable: true, epoch: 1
        )
        let entry = MangaContinueReadingStore.Entry(
            illustId: 12345,
            seriesId: 77,
            seriesTitle: "Test Series",
            title: "Chapter 2",
            authorId: 505,
            authorName: "Artist",
            coverURL: "https://i.pximg.net/test.jpg",
            pageIndex: 4,
            pageCount: 20,
            isNsfw: true,
            isR18G: false,
            isSpoiler: true,
            isAI: true,
            tags: ["spoiler", "original"],
            hasContentMetadata: true
        )
        XCTAssertTrue(store.record(entry, liveScope: scope))
        let loaded = store.recentEntries(for: scope)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertTrue(loaded[0].hasContentMetadata)
        XCTAssertTrue(loaded[0].isNsfw)
        XCTAssertTrue(loaded[0].isSpoiler)
        XCTAssertTrue(loaded[0].isAI)
        XCTAssertEqual(loaded[0].authorId, 505)
        XCTAssertEqual(loaded[0].tags, ["spoiler", "original"])
        XCTAssertEqual(loaded[0].pageIndex, 4)
    }

    func testRankingEmptySelectionPersistsAndRoundTripsInBackup() throws {
        let dir = try makeTempDirectory()
        let srcDefaults = makeIsolatedDefaults()
        let dstDefaults = makeIsolatedDefaults()

        let srcSettings = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: nil, isDemoMode: false)
        // Fresh unset keys return default lists
        XCTAssertEqual(srcSettings.illustRankingModeList, AppSettingsStore.allRankingModeKeys)
        XCTAssertEqual(srcSettings.mangaRankingModeList, AppSettingsStore.allMangaRankingModeKeys)
        XCTAssertEqual(srcSettings.novelRankingModeList, AppSettingsStore.allNovelRankingModeKeys)

        // Explicitly saving 0 items must persist `[]` instead of snapping back to defaults
        srcSettings.illustRankingModeList = []
        srcSettings.mangaRankingModeList = []
        srcSettings.novelRankingModeList = []

        let reloaded = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: nil, isDemoMode: false)
        XCTAssertEqual(reloaded.illustRankingModeList, [])
        XCTAssertEqual(reloaded.mangaRankingModeList, [])
        XCTAssertEqual(reloaded.novelRankingModeList, [])

        // Full backup export -> import must preserve explicit 0-item selections
        let tagStore = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("tags.sqlite3").path)
        defer { tagStore.close() }

        let backupData = try reloaded.exportFullBackupJSON(bookmarkTagIndexStore: tagStore)
        let dstSettings = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: nil, isDemoMode: false)
        _ = try dstSettings.importFullBackupJSON(backupData, bookmarkTagIndexStore: tagStore)
        XCTAssertEqual(dstSettings.illustRankingModeList, [])
        XCTAssertEqual(dstSettings.mangaRankingModeList, [])
        XCTAssertEqual(dstSettings.novelRankingModeList, [])
    }

    func testLocalBookmarkTagIndexLiveNetworkAlwaysOverwritesImportedConflicts() throws {
        let dir = try makeTempDirectory()
        let store = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("conflict.sqlite3").path)
        defer { store.close() }

        // 1) Import backup carrying a future timestamp and stale tag mapping/translation
        let importedSnapshot = LocalBookmarkTagIndexSnapshot(
            lexicon: [
                .init(accountKey: "live:42", jp: "風景", translated: "旧导入风景", updatedAtMs: 9_999_999_999_999),
            ],
            mappings: [
                .init(accountKey: "live:42", mediaType: BookmarkIndexMediaType.illustManga.rawValue, workId: 777, jp: "風景", updatedAtMs: 9_999_999_999_999),
                .init(accountKey: "live:42", mediaType: BookmarkIndexMediaType.illustManga.rawValue, workId: 777, jp: "旧标签", updatedAtMs: 9_999_999_999_999),
            ]
        )
        let importedData = try JSONEncoder().encode(importedSnapshot)
        try store.importJSON(importedData)

        // 2) Live network fetch (even with an earlier clock timestamp) MUST overwrite the conflicting work mappings & translation
        try store.indexWorkTags(
            accountKey: "live:42",
            mediaType: .illustManga,
            workId: 777,
            tags: [BookmarkTagInput(jp: "風景", translated: "联网最新风景"), BookmarkTagInput(jp: "空", translated: "天空")],
            updatedAtMs: 1_000
        )
        let tagsAfterLive = try store.indexedTags(accountKey: "live:42", mediaType: .illustManga)
        XCTAssertEqual(tagsAfterLive.first(where: { $0.jp == "風景" })?.translated, "联网最新风景")
        XCTAssertNil(tagsAfterLive.first(where: { $0.jp == "旧标签" }))
        XCTAssertEqual(try store.workIds(accountKey: "live:42", mediaType: .illustManga, tagJP: "空"), [777])

        // 3) Re-importing the stale backup MUST NOT overwrite the live network data
        try store.importJSON(importedData)
        let tagsAfterReimport = try store.indexedTags(accountKey: "live:42", mediaType: .illustManga)
        XCTAssertEqual(tagsAfterReimport.first(where: { $0.jp == "風景" })?.translated, "联网最新风景")
        XCTAssertNil(tagsAfterReimport.first(where: { $0.jp == "旧标签" }))
    }

    func testBookmarkTagFilterEngineThreeStateAndDynamicPruning() throws {
        let dir = try makeTempDirectory()
        let store = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("tag_filter.db").path)
        defer { store.close() }

        // w1: {A, B}, w2: {C, D}, w3: {C, B}
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 1, tags: [.init(jp: "A"), .init(jp: "B")])
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 2, tags: [.init(jp: "C"), .init(jp: "D")])
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 3, tags: [.init(jp: "C"), .init(jp: "B")])

        let allTags = try store.indexedTags(accountKey: "u1", mediaType: .illustManga)
        let workSets = try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga)
        XCTAssertEqual(workSets[1], ["A", "B"])
        XCTAssertEqual(workSets[2], ["C", "D"])
        XCTAssertEqual(workSets[3], ["C", "B"])

        // 1) In Match-All mode: tap C -> only works with C ({w2, w3}) remain; A has 0 matches so A is hidden, B=1, D=1, C=2.
        let s1 = BookmarkTagFilterEngine.cycleTap(
            tagJP: "C", allTags: allTags, workTagSets: workSets,
            included: [], excluded: [], matchAll: true
        )
        XCTAssertEqual(s1.includedTags, ["C"])
        XCTAssertEqual(s1.excludedTags, [])
        XCTAssertEqual(s1.matchingWorkCount, 2)
        XCTAssertNil(s1.visibleTags.first(where: { $0.tag.jp == "A" }))
        XCTAssertEqual(s1.visibleTags.first(where: { $0.tag.jp == "C" })?.dynamicWorkCount, 2)
        XCTAssertEqual(s1.visibleTags.first(where: { $0.tag.jp == "B" })?.dynamicWorkCount, 1)
        XCTAssertEqual(s1.visibleTags.first(where: { $0.tag.jp == "D" })?.dynamicWorkCount, 1)

        // 2) User exact scenario: only w1 has {A, B}. Select A, then tap B twice (include -> exclude).
        // Excluding B eliminates w1, leaving 0 works with A -> A MUST be automatically unchecked AND hidden!
        let selectA = BookmarkTagFilterEngine.cycleTap(
            tagJP: "A", allTags: allTags, workTagSets: workSets,
            included: [], excluded: [], matchAll: true
        )
        XCTAssertEqual(selectA.includedTags, ["A"])
        XCTAssertEqual(Set(selectA.visibleTags.map(\.tag.jp)), ["A", "B"])

        let tapB1 = BookmarkTagFilterEngine.cycleTap(
            tagJP: "B", allTags: allTags, workTagSets: workSets,
            included: selectA.includedTags, excluded: selectA.excludedTags, matchAll: true
        )
        XCTAssertEqual(tapB1.includedTags, ["A", "B"])

        let tapB2Exclude = BookmarkTagFilterEngine.cycleTap(
            tagJP: "B", allTags: allTags, workTagSets: workSets,
            included: tapB1.includedTags, excluded: tapB1.excludedTags, matchAll: true
        )
        XCTAssertEqual(tapB2Exclude.includedTags, [], "A must be auto-unchecked when excluding B removes all A works")
        XCTAssertEqual(tapB2Exclude.excludedTags, ["B"])
        XCTAssertNil(tapB2Exclude.visibleTags.first(where: { $0.tag.jp == "A" }), "A must be hidden")
        XCTAssertEqual(tapB2Exclude.visibleTags.first(where: { $0.tag.jp == "B" })?.state, .exclude)
        XCTAssertEqual(tapB2Exclude.visibleTags.first(where: { $0.tag.jp == "C" })?.dynamicWorkCount, 1)
        XCTAssertEqual(tapB2Exclude.matchingWorkCount, 1)

        // 3) Third tap on B restores B to unselected.
        let tapB3 = BookmarkTagFilterEngine.cycleTap(
            tagJP: "B", allTags: allTags, workTagSets: workSets,
            included: tapB2Exclude.includedTags, excluded: tapB2Exclude.excludedTags, matchAll: true
        )
        XCTAssertEqual(tapB3.excludedTags, [])
        XCTAssertEqual(tapB3.matchingWorkCount, 3)

        // 4) Match predicate: exclusion is ALWAYS AND even in Match-Any (OR) mode.
        XCTAssertTrue(BookmarkTagFilterEngine.matches(workTags: ["C", "D"], included: ["A", "C"], excluded: ["B"], matchAll: false))
        XCTAssertFalse(BookmarkTagFilterEngine.matches(workTags: ["C", "B"], included: ["A", "C"], excluded: ["B"], matchAll: false))
        XCTAssertTrue(BookmarkTagFilterEngine.matches(workTags: ["C", "D"], included: [], excluded: ["B"], matchAll: false))
    }

    // MARK: - 7. Codex Audit Regression Tests (Tombstone, 0-Tags, 3.0 Welcome Routing, Ad-Hoc Vault)

    func testBookmarkTagIndexTombstoneAndZeroTagsPreventBackupResurrection() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_bm_tombstone_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = LocalBookmarkTagIndexStore(path: dir.appendingPathComponent("index.sqlite").path)
        defer { store.close() }

        // 1) Bookmark work 101 (tag X) and work 102 (tag Y), then export snapshot.
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 101, tags: [.init(jp: "X", translated: "X译")])
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 102, tags: [.init(jp: "Y", translated: "Y译")])
        let oldBackup = try store.exportJSON()

        // 2) Live unbookmark work 101 (tombstone deleted=1) and live update work 102 to 0 tags (deleted=0).
        try store.removeWork(accountKey: "u1", mediaType: .illustManga, workId: 101)
        try store.indexWorkTags(accountKey: "u1", mediaType: .illustManga, workId: 102, tags: [])
        XCTAssertTrue(try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga).isEmpty)

        // 3) Re-importing the older backup MUST NOT resurrect work 101 or work 102!
        try store.importJSON(oldBackup)
        let afterImport = try store.indexedWorkTagSets(accountKey: "u1", mediaType: .illustManga)
        XCTAssertNil(afterImport[101], "Unbookmarked work must not resurrect from older backup")
        XCTAssertNil(afterImport[102], "Live zero-tag work must not recover stale tags from older backup")
    }

    func testWelcomeLaunchDestinationLegacyMigrationAndRoundTrip() {
        let cases: [(page: String?, qv: String?, homeMode: String?, expected: WelcomeLaunchDestination, expectedPhoneTab: Int)] = [
            ("home", nil, "recommended", .home(.illust), 0),
            ("home", nil, "newest_illust", .home(.illust), 0),
            ("home", nil, "newest_manga", .home(.manga), 0),
            ("home", nil, "mypixiv", .feed(.friends), 2),
            ("rank", nil, nil, .ranking, 1),
            ("quick_view", "bookmark", nil, .bookmarks, 4),
            ("quick_view", "activity", nil, .feed(.illustManga), 2),
            ("quick_view", "watchlist", nil, .feed(.watchlist), 2),
            ("quick_view", "following", nil, .following, 4),
            ("search", nil, nil, .search, 3),
            ("me", nil, nil, .me, 4),
        ]

        for entry in cases {
            let defaults = makeIsolatedDefaults()
            if let page = entry.page { defaults.set(page, forKey: "pixap.welcome_page_type") }
            if let qv = entry.qv { defaults.set(qv, forKey: "pixap.welcome_quick_view_tab") }
            if let hm = entry.homeMode { defaults.set(hm, forKey: "pixap.welcome_home_feed_mode") }

            let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: nil, isDemoMode: false)
            XCTAssertEqual(settings.welcomeLaunchDestination, entry.expected)
            XCTAssertEqual(settings.welcomeTabIndex, entry.expectedPhoneTab)
            // Legacy key must remain untouched on read.
            if let page = entry.page {
                XCTAssertEqual(defaults.string(forKey: "pixap.welcome_page_type"), page)
            }
        }

        // Direct 3.0 write round-trip
        let d = makeIsolatedDefaults()
        let s = AppSettingsStore(defaults: d, appGroupDefaults: nil, isDemoMode: false)
        for dest: WelcomeLaunchDestination in [
            .home(.illust), .home(.manga), .home(.novel), .home(.artist),
            .ranking, .feed(.illustManga), .feed(.novel), .feed(.watchlist), .feed(.friends),
            .me, .bookmarks, .following, .search,
        ] {
            s.welcomeLaunchDestination = dest
            XCTAssertEqual(s.welcomeLaunchDestination, dest)
        }
    }

    func testAdHocMacKeychainRoutesDirectlyToSandboxVault() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_adhoc_vault_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = MacCatalystSandboxVault(rootDirectoryURL: dir, bundleSalt: "test.salt")
        let payload = Data("secret-oauth-token".utf8)
        XCTAssertTrue(
            PixAPKeychainSupport.writeData(
                payload,
                service: "com.duke486.pixap.test",
                account: "acc1",
                fallbackVault: vault,
                useSandboxVaultDirectly: true
            )
        )
        XCTAssertEqual(
            PixAPKeychainSupport.readDataOutcome(
                service: "com.duke486.pixap.test",
                account: "acc1",
                fallbackVault: vault,
                useSandboxVaultDirectly: true
            ),
            .data(payload)
        )
        XCTAssertTrue(
            PixAPKeychainSupport.deleteData(
                service: "com.duke486.pixap.test",
                account: "acc1",
                fallbackVault: vault,
                useSandboxVaultDirectly: true
            )
        )
        XCTAssertEqual(
            PixAPKeychainSupport.readDataOutcome(
                service: "com.duke486.pixap.test",
                account: "acc1",
                fallbackVault: vault,
                useSandboxVaultDirectly: true
            ),
            .notFound
        )
    }

    func testMacSandboxVaultDoesNotOverwriteCorruptedMasterKey() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_vault_corrupt_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let keyURL = dir.appendingPathComponent(".vault_key")
        let corruptedBytes = Data("corrupted-short".utf8)
        try corruptedBytes.write(to: keyURL)

        let vault = MacCatalystSandboxVault(rootDirectoryURL: dir, bundleSalt: "test.salt")
        XCTAssertFalse(vault.writeData(Data("secret".utf8), service: "svc", account: "acc"))
        XCTAssertEqual(try Data(contentsOf: keyURL), corruptedBytes, "Corrupted master key must never be overwritten")
    }

    func testMacSandboxVaultDistinguishesReadFailureFromNotFound() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_vault_tristate_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let vault = MacCatalystSandboxVault(rootDirectoryURL: dir, bundleSalt: "test.salt")
        // Missing entry -> strictly `.notFound`.
        XCTAssertEqual(
            PixAPKeychainSupport.readDataOutcome(
                service: "svc",
                account: "missing",
                fallbackVault: vault,
                useSandboxVaultDirectly: true
            ),
            .notFound
        )

        // Write valid payload, then tamper with the ciphertext file -> MUST return `.failure`, NEVER `.notFound`.
        XCTAssertTrue(vault.writeData(Data("token-payload".utf8), service: "svc", account: "acc"))
        let files = try FileManager.default.subpathsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".bin") }
        XCTAssertEqual(files.count, 1)
        let entryURL = dir.appendingPathComponent(files[0])
        try Data("tampered-ciphertext-bytes".utf8).write(to: entryURL)

        let outcome = PixAPKeychainSupport.readDataOutcome(
            service: "svc",
            account: "acc",
            fallbackVault: vault,
            useSandboxVaultDirectly: true
        )
        if case .failure = outcome {
            // Expected: prevents AccountStore from treating corruption/I/O errors as empty tokens.
        } else {
            XCTFail("Expected .failure on tampered vault entry, got \(outcome)")
        }
    }

    func testNovelHistoryStoreClearEpochBlocksStaleInsert() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_novel_hist_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let locations = StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: dir, cachesDirectory: dir)
        let store = NovelHistoryStore(locations: locations)
        defer { store.close() }

        let epochBeforeClear = store.currentClearEpoch
        try store.insert(
            NovelHistoryRecord(novelId: 1001, userId: 7, pictureUrl: "", title: "Ep1", userName: "Author"),
            expectedClearEpoch: epochBeforeClear
        )
        XCTAssertEqual(try store.all().count, 1)

        try store.deleteAll()
        XCTAssertTrue(try store.all().isEmpty)
        XCTAssertNotEqual(store.currentClearEpoch, epochBeforeClear)

        // Stale detached writer captured old epoch before clearAll -> MUST be dropped!
        try store.insert(
            NovelHistoryRecord(novelId: 1002, userId: 7, pictureUrl: "", title: "StaleEp", userName: "Author"),
            expectedClearEpoch: epochBeforeClear
        )
        XCTAssertTrue(try store.all().isEmpty)

        // Fresh writer with current epoch succeeds normally.
        try store.insert(
            NovelHistoryRecord(novelId: 1003, userId: 7, pictureUrl: "", title: "FreshEp", userName: "Author"),
            expectedClearEpoch: store.currentClearEpoch
        )
        XCTAssertEqual(try store.all().map(\.novelId), [1003])
    }

    func testFullBackupPreservesV3WelcomeDestinationAndMigratesLegacyBackup() throws {
        let d1 = makeIsolatedDefaults()
        let s1 = AppSettingsStore(defaults: d1, appGroupDefaults: nil, isDemoMode: false)
        s1.welcomeLaunchDestination = .feed(.friends)

        let backupData = try s1.exportFullBackupJSON(
            muteStore: nil,
            browsingStatsStore: nil,
            bookmarkTagIndexStore: nil
        )

        // Restore into a fresh store -> preserves exact `.feed(.friends)`!
        let d2 = makeIsolatedDefaults()
        let s2 = AppSettingsStore(defaults: d2, appGroupDefaults: nil, isDemoMode: false)
        try s2.importFullBackupJSON(backupData, muteStore: nil, browsingStatsStore: nil, bookmarkTagIndexStore: nil)
        XCTAssertEqual(s2.welcomeLaunchDestination, .feed(.friends))

        // Importing a legacy backup (without v3.welcomeLaunchDestination) into a device that already
        // has a newer semantic destination MUST overwrite it from the legacy backup fields!
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: backupData) as? [String: Any])
        json["welcomePageType"] = "quick_view"
        json["welcomeQuickViewTab"] = "following"
        json.removeValue(forKey: "v3Fields")
        let legacyBackupData = try JSONSerialization.data(withJSONObject: json)

        try s2.importFullBackupJSON(legacyBackupData, muteStore: nil, browsingStatsStore: nil, bookmarkTagIndexStore: nil)
        XCTAssertEqual(s2.welcomeLaunchDestination, .following)
    }
}
