import Foundation
import XCTest
@testable import PixAPCore

final class SubscriptionListTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_sub_tests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeIllust(
        id: Int,
        title: String = "Artwork",
        userId: Int = 100,
        tags: [PixivTag] = [],
        bookmarks: Int = 50,
        aiType: Int = 1,
        xRestrict: Int = 0,
        createDate: String = "2026-12-24T10:00:00+09:00",
        thumbURL: String = "https://i.pximg.net/c/360x360_70/img-master/img/1.jpg"
    ) -> PixivIllust {
        PixivIllust(
            id: id,
            title: title,
            type: "illust",
            imageUrls: PixivImageUrls(squareMedium: thumbURL, medium: thumbURL, large: thumbURL),
            caption: "",
            restrict: 0,
            user: PixivUser(id: userId, name: "Artist \(userId)"),
            tags: tags,
            tools: [],
            createDate: createDate,
            pageCount: 1,
            width: 1000,
            height: 1200,
            sanityLevel: 2,
            xRestrict: xRestrict,
            totalView: 1000,
            totalBookmarks: bookmarks,
            isBookmarked: false,
            visible: true,
            isMuted: false,
            illustAIType: aiType
        )
    }

    private func makeNovel(
        id: Int,
        title: String = "Novel",
        userId: Int = 200,
        tags: [PixivTag] = [],
        bookmarks: Int = 30,
        aiType: Int = 1,
        xRestrict: Int = 0,
        createDate: String = "2026-12-24T10:00:00+09:00",
        coverURL: String = "https://i.pximg.net/c/240x480_80/novel-cover-master/img/1.jpg"
    ) -> PixivNovel {
        PixivNovel(
            id: id,
            title: title,
            caption: "",
            restrict: 0,
            xRestrict: xRestrict,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: coverURL, medium: coverURL, large: coverURL),
            createDate: createDate,
            tags: tags,
            pageCount: 1,
            textLength: 2000,
            user: PixivUser(id: userId, name: "Author \(userId)"),
            totalBookmarks: bookmarks,
            novelAIType: aiType
        )
    }

    // MARK: - Store Invariants, Default List Lifecycle, Hard Limits & Account Isolation

    func testDefaultListAutoCreationRenameDeleteAndRecreation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("sub.db").path)
        defer { store.close() }

        let acc = "user:1001"
        XCTAssertTrue(try store.isSingleEmptyDefaultList(forAccountKey: acc))
        let initial = try store.lists(forAccountKey: acc)
        XCTAssertEqual(initial.count, 1)
        XCTAssertTrue(initial[0].isEmptySources)
        XCTAssertEqual(initial[0].coverDisplay, .emptyKaomoji(initial[0].emptyKaomoji))

        // Default list CAN be renamed and mutated.
        var renamed = initial[0]
        renamed.name = "My Renamed Default"
        renamed.tags = [SubscriptionTagItem(rawName: "風景", displayName: "风景")]
        let saved = try store.updateList(renamed, forAccountKey: acc)
        XCTAssertEqual(saved.name, "My Renamed Default")
        XCTAssertFalse(try store.isSingleEmptyDefaultList(forAccountKey: acc))

        // Deleting the last remaining list atomically recreates a fresh empty default list.
        let afterDelete = try store.deleteLists(ids: [saved.id], forAccountKey: acc)
        XCTAssertEqual(afterDelete.count, 1)
        XCTAssertNotEqual(afterDelete[0].id, saved.id)
        XCTAssertTrue(afterDelete[0].isEmptySources)
        XCTAssertTrue(try store.isSingleEmptyDefaultList(forAccountKey: acc))
    }

    func testUntitledNamingSequenceAndAccountIsolation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("sub.db").path)
        defer { store.close() }

        let u1 = try store.createList(forAccountKey: "user:1", mode: .novel, initialTags: [SubscriptionTagItem(rawName: "異世界")])
        let u2 = try store.createList(forAccountKey: "user:1", mode: .illust)
        XCTAssertEqual(u1.name, "未命名清单 (1)")
        XCTAssertEqual(u1.mode, .novel)
        XCTAssertEqual(u2.name, "未命名清单 (2)")

        // Deleting (1) reuses smallest unused slot (1) on next creation.
        _ = try store.deleteLists(ids: [u1.id], forAccountKey: "user:1")
        let u3 = try store.createList(forAccountKey: "user:1")
        XCTAssertEqual(u3.name, "未命名清单 (1)")

        // Account 2 is completely isolated from Account 1.
        let acc2Lists = try store.lists(forAccountKey: "user:2")
        XCTAssertEqual(acc2Lists.count, 1)
        XCTAssertTrue(acc2Lists[0].isEmptySources)
    }

    func testHardSourceLimitAndCrossListTagsAggregation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("sub.db").path)
        defer { store.close() }

        let acc = "user:42"
        let batchTags = (1...SubscriptionListLimits.maxSourcesPerList).map {
            SubscriptionTagItem(rawName: "tag_\($0)", displayName: "标签\($0)")
        }
        let base = try store.createList(forAccountKey: acc, name: "FullCap", initialTags: batchTags)
        // Exceeding runaway sanity ceiling MUST still throw .sourceLimitReached
        XCTAssertThrowsError(
            try store.addTag(SubscriptionTagItem(rawName: "overflow_tag"), toListId: base.id, forAccountKey: acc)
        ) { error in
            XCTAssertEqual(error as? SubscriptionListStoreError, .sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList))
        }
        XCTAssertThrowsError(
            try store.addCreator(SubscriptionCreatorItem(userId: 999, name: "Extra"), toListId: base.id, forAccountKey: acc)
        ) { error in
            XCTAssertEqual(error as? SubscriptionListStoreError, .sourceLimitReached(max: SubscriptionListLimits.maxSourcesPerList))
        }

        // Duplicate tag is idempotent and does not violate limit
        let dupOutcome = try store.addTag(SubscriptionTagItem(rawName: "TAG_1", displayName: "新译名"), toListId: base.id, forAccountKey: acc)
        XCTAssertFalse(dupOutcome.added)
        XCTAssertEqual(dupOutcome.list.tags.first?.displayName, "新译名")

        // Another list sees tags from `base` via `tagsFromOtherLists`
        let other = try store.createList(forAccountKey: acc, name: "Second")
        let otherTags = try store.tagsFromOtherLists(excludingListId: other.id, forAccountKey: acc)
        XCTAssertEqual(otherTags.count, SubscriptionListLimits.maxSourcesPerList)
    }

    func testCoverCollageRulesAndCautiousCooldown() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("sub.db").path)
        defer { store.close() }

        let acc = "user:7"
        let list = try store.createList(forAccountKey: acc, name: "Covers", initialTags: [SubscriptionTagItem(rawName: "青空")])

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        // Reject local paths; keep only valid remote/demo URLs
        let wrote2 = try store.updateCoverURLsIfEligible(
            listId: list.id,
            forAccountKey: acc,
            candidateURLs: [
                "/var/mobile/Containers/bad.jpg",
                "https://i.pximg.net/a.jpg",
                "https://i.pximg.net/b.jpg",
            ],
            now: t0
        )
        XCTAssertTrue(wrote2)
        // 2 covers -> rule says "< 4 shows single cover"
        let after2 = try XCTUnwrap(try store.list(id: list.id, forAccountKey: acc))
        XCTAssertEqual(after2.coverDisplay, .single("https://i.pximg.net/a.jpg"))

        // Upgrading from 2 -> 4 covers is allowed immediately
        let four = ["https://i.pximg.net/1.jpg", "https://i.pximg.net/2.jpg", "https://i.pximg.net/3.jpg", "https://i.pximg.net/4.jpg"]
        XCTAssertTrue(try store.updateCoverURLsIfEligible(listId: list.id, forAccountKey: acc, candidateURLs: four, now: t0.addingTimeInterval(60)))
        let after4 = try XCTUnwrap(try store.list(id: list.id, forAccountKey: acc))
        XCTAssertEqual(after4.coverDisplay, .quad(four))

        // Within 6h cooldown with 4 covers already cached -> MUST skip write
        let newerFour = ["https://i.pximg.net/5.jpg", "https://i.pximg.net/6.jpg", "https://i.pximg.net/7.jpg", "https://i.pximg.net/8.jpg"]
        XCTAssertFalse(try store.updateCoverURLsIfEligible(listId: list.id, forAccountKey: acc, candidateURLs: newerFour, now: t0.addingTimeInterval(3600)))

        // After 6h cooldown -> allowed to refresh
        XCTAssertTrue(try store.updateCoverURLsIfEligible(listId: list.id, forAccountKey: acc, candidateURLs: newerFour, now: t0.addingTimeInterval(7 * 3600)))
    }

    // MARK: - Feed Engine: Viewport Prefix Lock, Filtering, Dedup, Dual-Mode & 429 Backoff

    private final actor MockFeedDataSource: SubscriptionFeedDataSource {
        var illustTagPages: [String: [SubscriptionFeedPageResult<PixivIllust>]] = [:]
        var illustCreatorPages: [Int: [SubscriptionFeedPageResult<PixivIllust>]] = [:]
        var novelTagPages: [String: [SubscriptionFeedPageResult<PixivNovel>]] = [:]
        var novelCreatorPages: [Int: [SubscriptionFeedPageResult<PixivNovel>]] = [:]
        var delaysByTag: [String: UInt64] = [:]
        var errorByTag: [String: Error] = [:]
        private var currentConcurrent = 0
        private(set) var maxObservedConcurrency = 0
        private(set) var fetchCount = 0

        func configure(
            illustTags: [String: [SubscriptionFeedPageResult<PixivIllust>]] = [:],
            illustCreators: [Int: [SubscriptionFeedPageResult<PixivIllust>]] = [:],
            novelTags: [String: [SubscriptionFeedPageResult<PixivNovel>]] = [:],
            delays: [String: UInt64] = [:],
            errors: [String: Error] = [:]
        ) {
            self.illustTagPages = illustTags
            self.illustCreatorPages = illustCreators
            self.novelTagPages = novelTags
            self.delaysByTag = delays
            self.errorByTag = errors
        }

        private func enter() {
            currentConcurrent += 1
            maxObservedConcurrency = max(maxObservedConcurrency, currentConcurrent)
            fetchCount += 1
        }

        private func leave() {
            currentConcurrent = max(0, currentConcurrent - 1)
        }

        func fetchIllustTagPage(
            tag: SubscriptionTagItem,
            filter: SubscriptionFilterConfig,
            nextURL: String?
        ) async throws -> SubscriptionFeedPageResult<PixivIllust> {
            enter()
            defer { leave() }
            if let delay = delaysByTag[tag.rawName], delay > 0 {
                try await Task.sleep(nanoseconds: delay)
            }
            if let err = errorByTag[tag.rawName] {
                throw err
            }
            let pages = illustTagPages[tag.rawName] ?? []
            let idx = nextURL.flatMap(Int.init) ?? 0
            return pages.indices.contains(idx) ? pages[idx] : SubscriptionFeedPageResult(items: [], nextURL: nil)
        }

        func fetchIllustCreatorPage(
            creator: SubscriptionCreatorItem,
            nextURL: String?
        ) async throws -> SubscriptionFeedPageResult<PixivIllust> {
            enter()
            defer { leave() }
            let pages = illustCreatorPages[creator.userId] ?? []
            let idx = nextURL.flatMap(Int.init) ?? 0
            return pages.indices.contains(idx) ? pages[idx] : SubscriptionFeedPageResult(items: [], nextURL: nil)
        }

        func fetchNovelTagPage(
            tag: SubscriptionTagItem,
            filter: SubscriptionFilterConfig,
            nextURL: String?
        ) async throws -> SubscriptionFeedPageResult<PixivNovel> {
            enter()
            defer { leave() }
            let pages = novelTagPages[tag.rawName] ?? []
            let idx = nextURL.flatMap(Int.init) ?? 0
            return pages.indices.contains(idx) ? pages[idx] : SubscriptionFeedPageResult(items: [], nextURL: nil)
        }

        func fetchNovelCreatorPage(
            creator: SubscriptionCreatorItem,
            nextURL: String?
        ) async throws -> SubscriptionFeedPageResult<PixivNovel> {
            enter()
            defer { leave() }
            return SubscriptionFeedPageResult(items: [], nextURL: nil)
        }
    }

    func testEngineLocksViewedPrefixWhileRemixingUnlockedTailAndFiltering() async {
        let mock = MockFeedDataSource()
        let fastItems = (1...10).map { i in
            makeIllust(
                id: i,
                title: "Fast Blue \(i)",
                userId: 10 + i,
                tags: [PixivTag(name: "青空"), PixivTag(name: "少女")],
                bookmarks: 1200,
                aiType: 1,
                createDate: "2026-12-20T10:00:00+09:00"
            )
        }
        // Slow tag returns NEWER items (would outrank fastItems if prefix wasn't locked!) plus blocked/duplicate/AI items
        let slowItems = [
            makeIllust(id: 1, title: "Dup of 1", tags: [PixivTag(name: "青空"), PixivTag(name: "少女")], bookmarks: 2000, createDate: "2026-12-25T10:00:00+09:00"),
            makeIllust(id: 101, title: "Blocked spoiler", tags: [PixivTag(name: "青空"), PixivTag(name: "剧透"), PixivTag(name: "少女")], bookmarks: 2000, createDate: "2026-12-25T10:00:00+09:00"),
            makeIllust(id: 102, title: "AI work", tags: [PixivTag(name: "青空"), PixivTag(name: "少女")], bookmarks: 2000, aiType: 2, createDate: "2026-12-25T10:00:00+09:00"),
            makeIllust(id: 103, title: "Missing required keyword", tags: [PixivTag(name: "青空")], bookmarks: 2000, createDate: "2026-12-25T10:00:00+09:00"),
            makeIllust(id: 104, title: "Low bookmarks", tags: [PixivTag(name: "青空"), PixivTag(name: "少女")], bookmarks: 100, createDate: "2026-12-25T10:00:00+09:00"),
            makeIllust(id: 105, title: "Valid fresh 1", tags: [PixivTag(name: "風景"), PixivTag(name: "少女")], bookmarks: 3000, createDate: "2026-12-25T11:00:00+09:00"),
            makeIllust(id: 106, title: "Valid fresh 2", tags: [PixivTag(name: "風景"), PixivTag(name: "少女")], bookmarks: 3000, createDate: "2026-12-25T12:00:00+09:00"),
        ]
        await mock.configure(
            illustTags: [
                "fast 少女": [SubscriptionFeedPageResult(items: fastItems, nextURL: nil)],
                "slow 少女": [SubscriptionFeedPageResult(items: slowItems, nextURL: nil)],
            ],
            delays: ["slow 少女": 80_000_000] // 80ms slower than fast
        )

        let list = SubscriptionList(
            name: "Mixed",
            mode: .illust,
            tags: [SubscriptionTagItem(rawName: "fast"), SubscriptionTagItem(rawName: "slow")],
            creators: [],
            blockedKeywords: ["剧透"],
            filter: SubscriptionFilterConfig(
                mustIncludeKeywords: ["少女"],
                minBookmarks: 500,
                aiFilterType: 1
            )
        )

        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(
                maxConcurrency: 2,
                interRequestThrottleNs: 0,
                initialWaveMinSources: 2,
                initialWaveMaxSources: 2,
                firstScreenMaxItems: 8
            )
        )

        actor SnapshotCollector {
            var list: [SubscriptionFeedSnapshot] = []
            func append(_ s: SubscriptionFeedSnapshot) { list.append(s) }
        }
        let collector = SnapshotCollector()
        await engine.setUpdateHandler { snap in
            Task { await collector.append(snap) }
        }

        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        // Let fast finish first, then wait for slow
        try? await Task.sleep(nanoseconds: 25_000_000)
        let midSnap = await engine.currentSnapshot()
        XCTAssertEqual(midSnap.illusts.count, 10)
        let lockedBeforeSlow = Array(midSnap.illusts.prefix(midSnap.lockedPrefixCount)).map(\.id)
        XCTAssertGreaterThan(lockedBeforeSlow.count, 0)

        await engine.waitForIdle()
        let finalSnap = await engine.currentSnapshot()

        // 1. Already-locked prefix MUST remain 100% identical in order!
        XCTAssertEqual(Array(finalSnap.illusts.prefix(lockedBeforeSlow.count)).map(\.id), lockedBeforeSlow)

        // 2. Filtered items (dup 1, blocked 101, AI 102, missing-mustInclude 103, low-bm 104) MUST be excluded; 105 & 106 MUST appear in unlocked tail
        let finalIds = Set(finalSnap.illusts.map(\.id))
        XCTAssertEqual(finalSnap.illusts.count, 12)
        XCTAssertTrue(finalIds.contains(105))
        XCTAssertTrue(finalIds.contains(106))
        XCTAssertFalse(finalIds.contains(101))
        XCTAssertFalse(finalIds.contains(102))
        XCTAssertFalse(finalIds.contains(103))
        XCTAssertFalse(finalIds.contains(104))
        XCTAssertFalse(finalSnap.isPreparingContent)
        let maxConc = await mock.maxObservedConcurrency
        XCTAssertLessThanOrEqual(maxConc, 2)
    }

    func testEngineNovelModeAnd429RateLimitBackoff() async {
        let mock = MockFeedDataSource()
        let novel1 = makeNovel(id: 501, title: "Fantasy Tale", tags: [PixivTag(name: "ファンタジー")], bookmarks: 600)
        let novelBlocked = makeNovel(id: 502, title: "Forbidden Word Story", tags: [PixivTag(name: "ファンタジー")], bookmarks: 900)
        await mock.configure(
            novelTags: [
                "ok": [SubscriptionFeedPageResult(items: [novel1, novelBlocked], nextURL: nil)],
            ],
            errors: ["rate": PixivAPIError.apiError(statusCode: 429, message: "Rate Limited")]
        )

        let list = SubscriptionList(
            name: "Novels",
            mode: .novel,
            tags: [SubscriptionTagItem(rawName: "ok"), SubscriptionTagItem(rawName: "rate")],
            blockedKeywords: ["Forbidden"],
            filter: SubscriptionFilterConfig(minBookmarks: 100)
        )

        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 2, initialWaveMaxSources: 2, baseBackoffSeconds: 1.0)
        )
        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        await engine.waitForIdle()
        let snap = await engine.currentSnapshot()
        XCTAssertEqual(snap.mode, .novel)
        XCTAssertEqual(snap.novels.map(\.id), [501])
        XCTAssertFalse(snap.isPreparingContent)
    }

    // MARK: - Unified Browsing History Export / Import & Full Backup Integration

    func testCombinedHistoryExportImportAndLegacyBackwardCompatibility() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let locA = StorageLocations(documentsDirectory: dir.appendingPathComponent("a"), demoMode: false)
        let illustA = IllustHistoryStore(locations: locA)
        let novelA = NovelHistoryStore(locations: locA)
        defer { illustA.close(); novelA.close() }

        try illustA.insert(IllustHistoryRecord(illustId: 777, userId: 11, pictureUrl: "https://i.pximg.net/777.jpg", title: "Illust 777", userName: "U11"))
        try novelA.insert(NovelHistoryRecord(novelId: 888, userId: 22, pictureUrl: "https://i.pximg.net/888.jpg", title: "Novel 888", userName: "U22"))

        // 1. Export combined JSON & import into clean stores
        let combinedData = try BrowsingHistoryBackupCodec.exportCombinedJSON(illustStore: illustA, novelStore: novelA)
        let locB = StorageLocations(documentsDirectory: dir.appendingPathComponent("b"), demoMode: false)
        let illustB = IllustHistoryStore(locations: locB)
        let novelB = NovelHistoryStore(locations: locB)
        defer { illustB.close(); novelB.close() }

        let outcome = try BrowsingHistoryBackupCodec.importHistoryJSON(combinedData, illustStore: illustB, novelStore: novelB)
        XCTAssertTrue(outcome.importedIllust)
        XCTAssertTrue(outcome.importedNovel)
        XCTAssertEqual(try illustB.all().map(\.illustId), [777])
        XCTAssertEqual(try novelB.all().map(\.novelId), [888])

        // 2. Legacy standalone illust-only & novel-only JSON arrays remain 100% importable
        let legacyIllustJSON = try illustA.exportJSON()
        let legacyNovelJSON = try novelA.exportJSON()
        let locC = StorageLocations(documentsDirectory: dir.appendingPathComponent("c"), demoMode: false)
        let illustC = IllustHistoryStore(locations: locC)
        let novelC = NovelHistoryStore(locations: locC)
        defer { illustC.close(); novelC.close() }

        let legacyIllustRes = try BrowsingHistoryBackupCodec.importHistoryJSON(legacyIllustJSON, illustStore: illustC, novelStore: novelC)
        XCTAssertTrue(legacyIllustRes.importedIllust)
        XCTAssertFalse(legacyIllustRes.importedNovel)
        XCTAssertEqual(try illustC.all().map(\.illustId), [777])

        let legacyNovelRes = try BrowsingHistoryBackupCodec.importHistoryJSON(legacyNovelJSON, illustStore: illustC, novelStore: novelC)
        XCTAssertFalse(legacyNovelRes.importedIllust)
        XCTAssertTrue(legacyNovelRes.importedNovel)
        XCTAssertEqual(try novelC.all().map(\.novelId), [888])
    }

    func testFullBackupRoundTripsSubscriptionListsAndCombinedHistory() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suiteA = "pixap_sub_backup_a_\(UUID().uuidString)"
        let suiteB = "pixap_sub_backup_b_\(UUID().uuidString)"
        let defaultsA = try XCTUnwrap(UserDefaults(suiteName: suiteA))
        let defaultsB = try XCTUnwrap(UserDefaults(suiteName: suiteB))
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = AppSettingsStore(defaults: defaultsA, appGroupDefaults: nil)
        let settingsB = AppSettingsStore(defaults: defaultsB, appGroupDefaults: nil)
        let subA = SubscriptionListStore(path: dir.appendingPathComponent("sub_a.db").path)
        let subB = SubscriptionListStore(path: dir.appendingPathComponent("sub_b.db").path)
        defer { subA.close(); subB.close() }

        settingsA.subscriptionListsEnabled = false
        let created = try subA.createList(
            forAccountKey: "user:99",
            name: "Pinned Mac List",
            mode: .novel,
            initialTags: [SubscriptionTagItem(rawName: "SF", displayName: "科幻")],
            initialCreators: [SubscriptionCreatorItem(userId: 12345, name: "Author X")]
        )
        _ = try subA.setPinnedToMacSidebar(true, listId: created.id, forAccountKey: "user:99")

        let backup = try settingsA.exportFullBackupJSON(subscriptionListStore: subA)
        _ = try settingsB.importFullBackupJSON(backup, subscriptionListStore: subB)

        // Subscription Lists is now a permanent built-in feature and always remains enabled.
        XCTAssertTrue(settingsB.subscriptionListsEnabled)
        let restored = try subB.lists(forAccountKey: "user:99")
        let match = try XCTUnwrap(restored.first(where: { $0.id == created.id }))
        XCTAssertEqual(match.name, "Pinned Mac List")
        XCTAssertEqual(match.mode, .novel)
        XCTAssertTrue(match.isPinnedToMacSidebar)
        XCTAssertEqual(match.tags.map(\.rawName), ["SF"])
        XCTAssertEqual(match.creators.map(\.userId), [12345])

        // Also verify `importFullBackupJSON` accepts standalone `CombinedBrowsingHistoryPayload`
        let locA = StorageLocations(documentsDirectory: dir.appendingPathComponent("hist_a"), demoMode: false)
        let illustA = IllustHistoryStore(locations: locA)
        let novelA = NovelHistoryStore(locations: locA)
        let locB = StorageLocations(documentsDirectory: dir.appendingPathComponent("hist_b"), demoMode: false)
        let illustB = IllustHistoryStore(locations: locB)
        let novelB = NovelHistoryStore(locations: locB)
        defer { illustA.close(); novelA.close(); illustB.close(); novelB.close() }

        try illustA.insert(IllustHistoryRecord(illustId: 321, userId: 1, pictureUrl: "https://i.pximg.net/321.jpg"))
        try novelA.insert(NovelHistoryRecord(novelId: 654, userId: 2, pictureUrl: "https://i.pximg.net/654.jpg", title: "Novel 654", userName: "Author 2"))
        let combined = try BrowsingHistoryBackupCodec.exportCombinedJSON(illustStore: illustA, novelStore: novelA)
        let summary = try settingsB.importFullBackupJSON(combined, illustHistoryStore: illustB, novelHistoryStore: novelB)
        XCTAssertTrue(summary.importedIllustHistory)
        XCTAssertTrue(summary.importedNovelHistory)
        XCTAssertEqual(try illustB.all().map(\.illustId), [321])
        XCTAssertEqual(try novelB.all().map(\.novelId), [654])
    }

    // MARK: - Hardening Tests (429 Backoff, Bounded Backfill, Global Mute & Cover Safety, Sanitization)

    func test429BackoffBlocksLoadMoreAndConcurrent200CannotWipeRateLimit() async {
        let mock = MockFeedDataSource()
        let okItem = makeIllust(id: 901, title: "Slow 200", createDate: "2026-12-24T10:00:00+09:00")
        await mock.configure(
            illustTags: [
                "ok": [SubscriptionFeedPageResult(items: [okItem], nextURL: "1")],
                "third": [SubscriptionFeedPageResult(items: [makeIllust(id: 902)], nextURL: nil)],
            ],
            delays: [
                "rate": 10_000_000, // 429 fires first at ~10ms
                "ok": 50_000_000,   // concurrent 200 finishes later at ~50ms
            ],
            errors: ["rate": PixivAPIError.apiError(statusCode: 429, message: "Too Many Requests")]
        )

        let list = SubscriptionList(
            name: "RateLimit",
            mode: .illust,
            tags: [
                SubscriptionTagItem(rawName: "rate"),
                SubscriptionTagItem(rawName: "ok"),
                SubscriptionTagItem(rawName: "third"),
            ]
        )
        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(
                maxConcurrency: 2,
                interRequestThrottleNs: 0,
                initialWaveMinSources: 2,
                initialWaveMaxSources: 2,
                baseBackoffSeconds: 5.0
            )
        )
        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        await engine.waitForIdle()

        let snapAfterFirstWave = await engine.currentSnapshot()
        XCTAssertTrue(snapAfterFirstWave.isRateLimited, "Concurrent HTTP 200 must NOT erase a newer 429 backoff")
        XCTAssertEqual(snapAfterFirstWave.illusts.map(\.id), [901])

        let fetchesBeforeLoadMore = await mock.fetchCount
        let loadMoreSnap = await engine.loadMore()
        await engine.waitForIdle()
        let fetchesAfterLoadMore = await mock.fetchCount
        XCTAssertEqual(fetchesAfterLoadMore, fetchesBeforeLoadMore, "loadMore() must NOT dispatch during active 429 backoff")
        XCTAssertFalse(loadMoreSnap.isPreparingContent)
    }

    func testStrictFilterEmptyBackfillIsBoundedAndNeverStormsAPI() async {
        let mock = MockFeedDataSource()
        var tagPages: [String: [SubscriptionFeedPageResult<PixivIllust>]] = [:]
        for i in 1...10 {
            let page1 = (0..<5).map { j in makeIllust(id: i * 100 + j, title: "Unmatched \(i)-\(j)") }
            tagPages["t\(i)"] = [
                SubscriptionFeedPageResult(items: page1, nextURL: "1"),
                SubscriptionFeedPageResult(items: page1, nextURL: "2"),
            ]
        }
        await mock.configure(illustTags: tagPages)

        let list = SubscriptionList(
            name: "StrictEmpty",
            mode: .illust,
            tags: (1...10).map { SubscriptionTagItem(rawName: "t\($0)") },
            filter: SubscriptionFilterConfig(mustIncludeKeywords: ["IMPOSSIBLE_KEYWORD"])
        )
        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(
                maxConcurrency: 2,
                interRequestThrottleNs: 0,
                initialWaveMinSources: 2,
                initialWaveMaxSources: 2,
                maxAutoBackfillRequests: 3
            )
        )
        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        await engine.waitForIdle()

        let totalFetches = await mock.fetchCount
        // Initial wave (2) + bounded auto-backfill (3) = 5 fetches max, NOT infinite pagination across 10 sources!
        XCTAssertLessThanOrEqual(totalFetches, 5)
        let snap = await engine.currentSnapshot()
        XCTAssertTrue(snap.illusts.isEmpty)
        XCTAssertFalse(snap.isPreparingContent)
    }

    func testNovelAndIllustGlobalMuteContentFilterAndCoverSafety() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let loc = StorageLocations(documentsDirectory: dir, demoMode: false)
        let muteStore = MuteStore(locations: loc)
        defer { muteStore.close() }
        muteStore.addNovelMutedKeyword("banned_novel_kw")
        _ = try muteStore.addBanTag(name: "#comboA#comboB", translateName: "#comboA#comboB")

        let muteSnapshot = MuteFilterSnapshot(
            r18Rule: .mask,
            r18gRule: .hide,
            spoilerRule: .mask,
            aiRule: .show,
            banAIEnabled: false,
            muteSnapshot: muteStore.snapshot(),
            accountEmail: nil
        )

        let novelSafe = makeNovel(
            id: 701,
            title: "Safe Story",
            tags: [PixivTag(name: "ファンタジー")],
            coverURL: "https://i.pximg.net/novel_safe.jpg"
        )
        let novelR18GTag = makeNovel(
            id: 702,
            title: "Tagged R18G",
            tags: [PixivTag(name: "R-18G")],
            xRestrict: 0,
            coverURL: "https://i.pximg.net/novel_r18g.jpg"
        )
        let novelSpoilerMasked = makeNovel(
            id: 703,
            title: "Spoiler Story",
            tags: [PixivTag(name: "ネタバレ")],
            coverURL: "https://i.pximg.net/novel_spoiler.jpg"
        )
        let novelBannedKw = makeNovel(
            id: 704,
            title: "Has banned_novel_kw inside",
            tags: [PixivTag(name: "ファンタジー")],
            coverURL: "https://i.pximg.net/novel_kw.jpg"
        )
        let novelComboMuted = makeNovel(
            id: 705,
            title: "Combo tag muted",
            tags: [PixivTag(name: "comboA"), PixivTag(name: "comboB")],
            coverURL: "https://i.pximg.net/novel_combo.jpg"
        )
        var novelServerMuted = makeNovel(
            id: 706,
            title: "Server muted",
            tags: [PixivTag(name: "ファンタジー")],
            coverURL: "https://i.pximg.net/novel_srv.jpg"
        )
        novelServerMuted.isMuted = true

        let mock = MockFeedDataSource()
        await mock.configure(novelTags: [
            "n": [SubscriptionFeedPageResult(
                items: [novelSafe, novelR18GTag, novelSpoilerMasked, novelBannedKw, novelComboMuted, novelServerMuted],
                nextURL: nil
            )],
        ])

        let list = SubscriptionList(
            name: "FilteredNovels",
            mode: .novel,
            tags: [SubscriptionTagItem(rawName: "n")]
        )
        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 1, initialWaveMaxSources: 1)
        )
        _ = await engine.start(list: list, muteSnapshot: muteSnapshot, shuffleSources: false)
        await engine.waitForIdle()
        let snap = await engine.currentSnapshot()

        // R-18G tag, banned novel keyword, compound ban tag, and server-muted novel MUST be filtered out;
        // Spoiler novel is `.mask` so it stays in the feed, BUT MUST NOT leak into unmasked `coverCandidateURLs`!
        XCTAssertEqual(Set(snap.novels.map(\.id)), Set([701, 703]))
        XCTAssertEqual(snap.coverCandidateURLs, ["https://i.pximg.net/novel_safe.jpg"])
    }

    func testMarkVisibleMaxIndexLocksPrefixAcrossLoadMore() async {
        let mock = MockFeedDataSource()
        let page1 = (1...8).map { i in makeIllust(id: i, title: "Old \(i)", createDate: "2026-12-10T10:00:00+09:00") }
        let page2 = (201...205).map { i in makeIllust(id: i, title: "Brand New \(i)", createDate: "2026-12-25T12:00:00+09:00") }
        await mock.configure(illustTags: [
            "tagA": [
                SubscriptionFeedPageResult(items: page1, nextURL: "1"),
                SubscriptionFeedPageResult(items: page2, nextURL: nil),
            ],
        ])

        let list = SubscriptionList(name: "ScrollLock", mode: .illust, tags: [SubscriptionTagItem(rawName: "tagA")])
        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 1, initialWaveMaxSources: 1, firstScreenMaxItems: 4)
        )
        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        await engine.waitForIdle()

        // User scrolls down through index 6 (locking indices 0...6 = 7 items)
        await engine.markVisibleMaxIndex(6)
        let beforeLoadMore = await engine.currentSnapshot()
        let lockedIds = Array(beforeLoadMore.illusts.prefix(7)).map(\.id)
        XCTAssertEqual(beforeLoadMore.lockedPrefixCount, 7)

        _ = await engine.loadMore()
        await engine.waitForIdle()
        let afterLoadMore = await engine.currentSnapshot()
        XCTAssertEqual(afterLoadMore.illusts.count, 13)
        // Even though page2 works are 15 days newer, indices 0..<7 MUST stay 100% frozen!
        XCTAssertEqual(Array(afterLoadMore.illusts.prefix(7)).map(\.id), lockedIds)
    }

    func testStoreImportSanitizationClearAllCoverNonDowngradeAndDemoRace() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("sub_san.db").path)
        defer { store.close() }

        // 1. Demo seeding replaces untouched empty auto-created default once, then never overwrites user edits
        let preRead = try store.lists(forAccountKey: "user:1")
        XCTAssertEqual(preRead.count, 1)
        XCTAssertTrue(preRead[0].isEmptySources)
        store.seedDemoListsIfNeeded(accountKey: "user:1")
        let seeded = try store.lists(forAccountKey: "user:1")
        XCTAssertEqual(seeded.count, 2)
        try store.clearAllLists(forAccountKey: "user:1")
        let cleared = try store.lists(forAccountKey: "user:1")
        XCTAssertEqual(cleared.count, 1)
        XCTAssertTrue(cleared[0].isEmptySources)
        store.seedDemoListsIfNeeded(accountKey: "user:1")
        XCTAssertEqual(try store.lists(forAccountKey: "user:1").count, 1, "Must not re-seed demo lists after user cleared them")

        // 2. Cover 4-grid non-downgrade after cooldown
        let list = try store.createList(forAccountKey: "user:9", name: "Quad", initialTags: [SubscriptionTagItem(rawName: "青空")])
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let four = ["https://i.pximg.net/1.jpg", "https://i.pximg.net/2.jpg", "https://i.pximg.net/3.jpg", "https://i.pximg.net/4.jpg"]
        XCTAssertTrue(try store.updateCoverURLsIfEligible(listId: list.id, forAccountKey: "user:9", candidateURLs: four, now: t0))
        // After 7h cooldown, a partial snapshot with only 2 URLs MUST NOT downgrade an intact 4-grid collage
        XCTAssertFalse(try store.updateCoverURLsIfEligible(
            listId: list.id,
            forAccountKey: "user:9",
            candidateURLs: ["https://i.pximg.net/9.jpg", "https://i.pximg.net/10.jpg"],
            now: t0.addingTimeInterval(7 * 3600)
        ))

        // 3. `importJSON` merges duplicate normalized account keys and sanitizes invalid fields
        let dirtyJSON = """
        {
          "backupFormat": "pixap_subscription_lists_v1",
          "schemaVersion": 1,
          "accounts": [
            {
              "accountKey": "",
              "lists": [{
                "id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                "name": "   ",
                "mode": "illust",
                "tags": [{"rawName": " 風景 "}],
                "creators": [{"userId": 77, "name": "C77", "avatarURL": "/var/mobile/evil.png"}],
                "blockedKeywords": ["  "],
                "filter": {"mustIncludeKeywords": [], "minBookmarks": -50, "aiFilterType": 99, "dateRange": "all", "searchTarget": "bad_target"},
                "coverURLs": ["assets/demo/../secret.png", "https://i.pximg.net/good.jpg"],
                "coverUpdatedAtMs": 100,
                "isPinnedToMacSidebar": false,
                "sortOrder": 0,
                "isDefaultSeed": false,
                "createdAtMs": 1,
                "updatedAtMs": 1
              }]
            },
            {
              "accountKey": "guest",
              "lists": [{
                "id": "BBBBBBBB-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                "name": "Second Guest",
                "mode": "novel",
                "tags": [],
                "creators": [],
                "blockedKeywords": [],
                "filter": {"mustIncludeKeywords": [], "minBookmarks": 0, "aiFilterType": 0, "dateRange": "all", "searchTarget": "partial_match_for_tags"},
                "coverURLs": ["https://i.pximg.net/should_strip_on_empty.jpg"],
                "coverUpdatedAtMs": 100,
                "isPinnedToMacSidebar": false,
                "sortOrder": 1,
                "isDefaultSeed": false,
                "createdAtMs": 2,
                "updatedAtMs": 2
              }]
            }
          ]
        }
        """.data(using: .utf8)!
        try store.importJSON(dirtyJSON, defaultListName: "Default")
        let guestLists = try store.lists(forAccountKey: "guest")
        XCTAssertEqual(guestLists.count, 2, "Duplicate normalized account keys ('', 'guest') must merge without overwriting")
        XCTAssertEqual(guestLists[0].name, "Default")
        XCTAssertEqual(guestLists[0].tags.first?.rawName, "風景")
        XCTAssertNil(guestLists[0].creators.first?.avatarURL)
        XCTAssertEqual(guestLists[0].filter.minBookmarks, 0)
        XCTAssertEqual(guestLists[0].filter.aiFilterType, 0)
        XCTAssertEqual(guestLists[0].filter.searchTarget, "partial_match_for_tags")
        XCTAssertEqual(guestLists[0].coverURLs, ["https://i.pximg.net/good.jpg"])
        XCTAssertTrue(guestLists[1].coverURLs.isEmpty, "Empty-source list must not keep covers")

        // 4. `updateCreatorMetadataIfPresent` enriches existing creator but NEVER resurrects a removed creator
        let enrichList = try store.createList(
            forAccountKey: "user:88",
            name: "Enrich",
            initialCreators: [SubscriptionCreatorItem(userId: 555, name: "ID 555")]
        )
        let updatedExisting = try store.updateCreatorMetadataIfPresent(
            SubscriptionCreatorItem(userId: 555, name: "Real Author", avatarURL: "https://i.pximg.net/a555.jpg"),
            inListId: enrichList.id,
            forAccountKey: "user:88"
        )
        XCTAssertTrue(updatedExisting)
        let afterEnrich = try XCTUnwrap(try store.list(id: enrichList.id, forAccountKey: "user:88"))
        XCTAssertEqual(afterEnrich.creators.first?.name, "Real Author")

        var removed = afterEnrich
        removed.creators = []
        _ = try store.updateList(removed, forAccountKey: "user:88")
        let resurrected = try store.updateCreatorMetadataIfPresent(
            SubscriptionCreatorItem(userId: 555, name: "Zombie Author", avatarURL: "https://i.pximg.net/z555.jpg"),
            inListId: enrichList.id,
            forAccountKey: "user:88"
        )
        XCTAssertFalse(resurrected, "Late background enrichment must NEVER resurrect a deleted creator")
        XCTAssertTrue(try XCTUnwrap(try store.list(id: enrichList.id, forAccountKey: "user:88")).creators.isEmpty)
    }

    func testHistoryBackupCodecSupportsFullSettingsBackupEmptyAndInvalidJSON() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "pixap_hist_codec_\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: nil)
        let locA = StorageLocations(documentsDirectory: dir.appendingPathComponent("a"), demoMode: false)
        let illustA = IllustHistoryStore(locations: locA)
        let novelA = NovelHistoryStore(locations: locA)
        defer { illustA.close(); novelA.close() }
        try illustA.insert(IllustHistoryRecord(illustId: 401, userId: 1, pictureUrl: "https://i.pximg.net/401.jpg"))
        try novelA.insert(NovelHistoryRecord(novelId: 402, userId: 2, pictureUrl: "https://i.pximg.net/402.jpg", title: "N402", userName: "A2"))

        let fullBackupWithHistory = try settings.exportFullBackupJSON(
            illustHistoryStore: illustA,
            novelHistoryStore: novelA,
            options: .init(includeIllustHistory: true, includeNovelHistory: true)
        )

        let locB = StorageLocations(documentsDirectory: dir.appendingPathComponent("b"), demoMode: false)
        let illustB = IllustHistoryStore(locations: locB)
        let novelB = NovelHistoryStore(locations: locB)
        defer { illustB.close(); novelB.close() }

        let res = try BrowsingHistoryBackupCodec.importHistoryJSON(fullBackupWithHistory, illustStore: illustB, novelStore: novelB)
        XCTAssertTrue(res.importedIllust)
        XCTAssertTrue(res.importedNovel)
        XCTAssertEqual(res.importedIllustCount, 1)
        XCTAssertEqual(res.importedNovelCount, 1)
        XCTAssertEqual(try illustB.all().map(\.illustId), [401])
        XCTAssertEqual(try novelB.all().map(\.novelId), [402])

        // Valid empty array `[]` succeeds gracefully
        let emptyRes = try BrowsingHistoryBackupCodec.importHistoryJSON(Data("[]".utf8), illustStore: illustB, novelStore: novelB)
        XCTAssertEqual(emptyRes.importedIllustCount, 0)
        XCTAssertEqual(emptyRes.importedNovelCount, 0)

        // Invalid payload throws 422
        XCTAssertThrowsError(
            try BrowsingHistoryBackupCodec.importHistoryJSON(Data("{\"foo\":1}".utf8), illustStore: illustB, novelStore: novelB)
        )
    }

    // MARK: - Codex Devil Review Regression Tests (P0/P1/P2 Coverage)

    func testEngineDeallocatesCleanlyAfterCancelAndResumeFromCachedItemsPaginates() async {
        let mock = MockFeedDataSource()
        let cached1 = makeIllust(id: 1001, title: "Cached 1", createDate: "2026-12-24T12:00:00+09:00")
        let fresh2 = makeIllust(id: 1002, title: "Fresh 2", createDate: "2026-12-24T11:00:00+09:00")
        let page2Item = makeIllust(id: 1003, title: "Page 2 Item", createDate: "2026-12-24T10:00:00+09:00")
        await mock.configure(
            illustTags: [
                "sky": [
                    SubscriptionFeedPageResult(items: [cached1, fresh2], nextURL: "1"),
                    SubscriptionFeedPageResult(items: [page2Item], nextURL: nil),
                ],
            ]
        )

        let list = SubscriptionList(name: "Resume", mode: .illust, tags: [SubscriptionTagItem(rawName: "sky")])
        weak var weakEngine: SubscriptionFeedEngine?
        do {
            let engine = SubscriptionFeedEngine(
                dataSource: mock,
                configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 1, initialWaveMaxSources: 1)
            )
            weakEngine = engine
            await engine.setUpdateHandler { [weak engine] _ in
                _ = engine
            }
            _ = await engine.resumeFromCachedItems(list: list, muteSnapshot: nil, cachedIllusts: [cached1], shuffleSources: false)
            await engine.waitForIdle()
            let snap1 = await engine.currentSnapshot()
            XCTAssertEqual(snap1.illusts.map(\.id), [1001, 1002], "Cached prefix must stay locked at index 0 while new item appends")
            XCTAssertTrue(snap1.hasMore)

            // Lock viewed item 1002 before loading page 2 so prefix [1001, 1002] stays strictly frozen.
            await engine.markVisibleMaxIndex(1)
            _ = await engine.loadMore()
            await engine.waitForIdle()
            let snap2 = await engine.currentSnapshot()
            XCTAssertEqual(snap2.illusts.map(\.id), [1001, 1002, 1003], "Page 2 after cache restore must append cleanly")
            XCTAssertFalse(snap2.hasMore)
            await engine.cancel()
        }
        // Give ARC a brief moment to release detached task closures.
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertNil(weakEngine, "SubscriptionFeedEngine must deallocate with zero retain cycles after cancel()")
    }

    func test429CooldownAutoWakesAndUnlocksPagination() async {
        let mock = MockFeedDataSource()
        let p1 = makeIllust(id: 2001, title: "Wave 1", createDate: "2026-12-24T10:00:00+09:00")
        await mock.configure(
            illustTags: [
                "ok": [SubscriptionFeedPageResult(items: [p1], nextURL: "1")],
            ],
            errors: ["rate": PixivAPIError.apiError(statusCode: 429, message: "429")]
        )

        let list = SubscriptionList(
            name: "AutoWake429",
            mode: .illust,
            tags: [SubscriptionTagItem(rawName: "rate"), SubscriptionTagItem(rawName: "ok")]
        )
        let engine = SubscriptionFeedEngine(
            dataSource: mock,
            configuration: .init(
                maxConcurrency: 2,
                interRequestThrottleNs: 0,
                initialWaveMinSources: 2,
                initialWaveMaxSources: 2,
                baseBackoffSeconds: 0.12
            )
        )
        let latestRateLimited = LockedFlag(initial: false)
        await engine.setUpdateHandler { snap in
            latestRateLimited.set(snap.isRateLimited)
        }
        _ = await engine.start(list: list, muteSnapshot: nil, shuffleSources: false)
        await engine.waitForIdle()
        let beforeWake = await engine.currentSnapshot()
        XCTAssertTrue(beforeWake.isRateLimited)

        // Wait for the 0.12s backoff wakeup timer to fire automatically.
        try? await Task.sleep(nanoseconds: 250_000_000)
        let afterWake = await engine.currentSnapshot()
        XCTAssertFalse(afterWake.isRateLimited, "429 backoff wakeup timer must automatically clear isRateLimited")
        XCTAssertFalse(latestRateLimited.get(), "UI update handler must receive fresh snapshot with isRateLimited == false")
        await engine.cancel()
    }

    func testSourcePageCacheVersionGuardAndPickerCacheDemoLiveIsolation() async {
        let pageCache = SubscriptionSourcePageCache.shared
        await pageCache.invalidateAll()
        let key = "live|u1|it|sky|partial|0|0|all|"
        let oldToken = await pageCache.beginFetch(forKey: key)
        let newerToken = await pageCache.beginFetch(forKey: key)
        let freshPage = SubscriptionFeedPageResult(items: [makeIllust(id: 3002)], nextURL: nil)
        let stalePage = SubscriptionFeedPageResult(items: [makeIllust(id: 3001)], nextURL: nil)

        await pageCache.storeIllustPage(freshPage, forKey: key, token: newerToken)
        // Stale older fetch returns later and MUST NOT overwrite newer result
        await pageCache.storeIllustPage(stalePage, forKey: key, token: oldToken)
        let hit = await pageCache.illustPage(forKey: key)
        XCTAssertEqual(hit?.items.map(\.id), [3002])

        // Picker cache strictly isolates demo vs live for the same accountKey
        let picker = SubscriptionPickerCache.shared
        await picker.invalidateAll()
        let liveCreators = [SubscriptionCreatorItem(userId: 9001, name: "Private Real Artist")]
        let demoCreators = [SubscriptionCreatorItem(userId: 1001, name: "Demo Artist")]
        await picker.saveFollowedCreators(liveCreators, publicNextURL: nil, privateNextURL: "https://private", accountKey: "u1", isDemo: false)
        await picker.saveFollowedCreators(demoCreators, publicNextURL: nil, privateNextURL: nil, accountKey: "u1", isDemo: true)

        let loadedDemo = await picker.loadFollowedCreators(accountKey: "u1", isDemo: true)
        let loadedLive = await picker.loadFollowedCreators(accountKey: "u1", isDemo: false)
        XCTAssertEqual(loadedDemo?.entry.creators.map(\.userId), [1001])
        XCTAssertNil(loadedDemo?.entry.privateNextURL)
        XCTAssertEqual(loadedLive?.entry.creators.map(\.userId), [9001])
        XCTAssertEqual(loadedLive?.entry.privateNextURL, "https://private")

        // Trend tags cache strictly isolates by language so switching app language never serves stale translations
        let zhTags = [SubscriptionTagItem(rawName: "風景", displayName: "风景")]
        let enTags = [SubscriptionTagItem(rawName: "風景", displayName: "scenery")]
        await picker.saveTrendTags(zhTags, accountKey: "u1", mode: .illust, language: .zhCN, isDemo: true)
        await picker.saveTrendTags(enTags, accountKey: "u1", mode: .illust, language: .enUS, isDemo: true)
        let hitZh = await picker.loadTrendTags(accountKey: "u1", mode: .illust, language: .zhCN, isDemo: true)
        let hitEn = await picker.loadTrendTags(accountKey: "u1", mode: .illust, language: .enUS, isDemo: true)
        XCTAssertEqual(hitZh?.tags.first?.displayName, "风景")
        XCTAssertEqual(hitEn?.tags.first?.displayName, "scenery")
    }

    func testImportRejectsLossyOrUnsupportedBackupAndCoverRespectsExpectedSignature() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SubscriptionListStore(path: dir.appendingPathComponent("strict.db").path)
        defer { store.close() }

        let existing = try store.createList(
            forAccountKey: "user:1",
            name: "KeepMe",
            initialTags: [SubscriptionTagItem(rawName: "orig")]
        )
        let originalSig = existing.contentSignature

        // 1. Unsupported schemaVersion must throw and preserve existing DB intact
        let futureVersionJSON = """
        {"backupFormat":"pixap_subscription_lists_v1","schemaVersion":99,"accounts":[{"accountKey":"user:1","lists":[]}]}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try store.importJSON(futureVersionJSON))
        XCTAssertEqual(try store.lists(forAccountKey: "user:1").first(where: { $0.id == existing.id })?.name, "KeepMe")

        // 2. Over-limit sources (>maxSourcesPerList) must throw instead of silently truncating & wiping DB
        let tooManyTags = (1...(SubscriptionListLimits.maxSourcesPerList + 1)).map { SubscriptionTagItem(rawName: "tag\($0)") }
        let oversizedList = SubscriptionList(name: "TooBig", tags: tooManyTags)
        let oversizedSnap = SubscriptionListsBackupSnapshot(
            accounts: [.init(accountKey: "user:1", lists: [oversizedList])]
        )
        let oversizedData = try JSONEncoder().encode(oversizedSnap)
        XCTAssertThrowsError(try store.importJSON(oversizedData))
        XCTAssertEqual(try store.lists(forAccountKey: "user:1").first(where: { $0.id == existing.id })?.name, "KeepMe")

        // 2b. Corrupted source (creator userId == 0) & duplicate list UUID must throw without touching existing DB
        let corruptSourceJSON = """
        {"backupFormat":"pixap_subscription_lists_v1","schemaVersion":1,"accounts":[{"accountKey":"user:1","lists":[{"id":"CCCCCCCC-BBBB-CCCC-DDDD-EEEEEEEEEEEE","name":"Corrupt","mode":"illust","tags":[],"creators":[{"userId":0,"name":"Zero"}],"blockedKeywords":[],"filter":{"mustIncludeKeywords":[],"minBookmarks":0,"aiFilterType":0,"dateRange":"all","searchTarget":"partial_match_for_tags"},"coverURLs":[],"coverUpdatedAtMs":0,"isPinnedToMacSidebar":false,"sortOrder":0,"isDefaultSeed":false,"createdAtMs":1,"updatedAtMs":1}]}]}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try store.importJSON(corruptSourceJSON))
        let dupId = UUID()
        let dupSnap = SubscriptionListsBackupSnapshot(
            accounts: [.init(accountKey: "user:1", lists: [
                SubscriptionList(id: dupId, name: "A"),
                SubscriptionList(id: dupId, name: "B"),
            ])]
        )
        XCTAssertThrowsError(try store.importJSON(try JSONEncoder().encode(dupSnap)))
        XCTAssertEqual(try store.lists(forAccountKey: "user:1").first(where: { $0.id == existing.id })?.name, "KeepMe")

        // 3. Stale cover write with outdated expectedSignature OR outdated coverInvalidationEpoch must be rejected
        var modified = existing
        modified.tags = [SubscriptionTagItem(rawName: "new_tag")]
        let updated = try store.updateList(modified, forAccountKey: "user:1")
        XCTAssertNotEqual(originalSig, updated.contentSignature)
        let staleApplied = try store.updateCoverURLsIfEligible(
            listId: existing.id,
            forAccountKey: "user:1",
            candidateURLs: ["https://i.pximg.net/stale.jpg"],
            expectedSignature: originalSig
        )
        XCTAssertFalse(staleApplied, "Stale cover write with mismatched signature must be ignored")
        XCTAssertTrue(try XCTUnwrap(try store.list(id: existing.id, forAccountKey: "user:1")).coverURLs.isEmpty)

        // 4. Valid cover write succeeds; after global invalidateCachedCovers, stale coverEpoch write is rejected
        let epochBeforeMute = store.currentCoverEpoch()
        XCTAssertTrue(try store.updateCoverURLsIfEligible(
            listId: existing.id,
            forAccountKey: "user:1",
            candidateURLs: ["https://i.pximg.net/fresh.jpg"],
            expectedSignature: updated.contentSignature,
            expectedCoverEpoch: epochBeforeMute
        ))
        XCTAssertEqual(try XCTUnwrap(try store.list(id: existing.id, forAccountKey: "user:1")).coverURLs, ["https://i.pximg.net/fresh.jpg"])
        try store.invalidateCachedCovers(forAccountKey: "user:1")
        XCTAssertTrue(try XCTUnwrap(try store.list(id: existing.id, forAccountKey: "user:1")).coverURLs.isEmpty)
        XCTAssertFalse(try store.updateCoverURLsIfEligible(
            listId: existing.id,
            forAccountKey: "user:1",
            candidateURLs: ["https://i.pximg.net/zombie_muted.jpg"],
            expectedSignature: updated.contentSignature,
            expectedCoverEpoch: epochBeforeMute
        ), "Old async cover write from before invalidateCachedCovers must NOT repopulate covers")
        XCTAssertTrue(try XCTUnwrap(try store.list(id: existing.id, forAccountKey: "user:1")).coverURLs.isEmpty)
    }

    func testHistoryMergePreservesNewerTimestampAndRejectsCorruptedPartialBackup() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let loc = StorageLocations(documentsDirectory: dir, demoMode: false)
        let illustStore = IllustHistoryStore(locations: loc)
        let novelStore = NovelHistoryStore(locations: loc)
        defer { illustStore.close(); novelStore.close() }

        // Local record has newer time (2000), backup has older time (1000) -> local newer time must be preserved!
        try illustStore.insert(IllustHistoryRecord(illustId: 777, userId: 1, pictureUrl: "https://i.pximg.net/new.jpg", title: "Newer", time: 2000))
        let olderBackup = try JSONEncoder().encode([
            IllustHistoryRecord(illustId: 777, userId: 1, pictureUrl: "https://i.pximg.net/old.jpg", title: "Older", time: 1000),
            IllustHistoryRecord(illustId: 778, userId: 2, pictureUrl: "https://i.pximg.net/778.jpg", title: "Added", time: 1500),
        ])
        try illustStore.importJSON(olderBackup)
        let afterMerge = try illustStore.all()
        XCTAssertEqual(afterMerge.first(where: { $0.illustId == 777 })?.time, 2000)
        XCTAssertEqual(afterMerge.first(where: { $0.illustId == 778 })?.time, 1500)

        // Full backup with valid illust base64 + corrupted novel base64 must throw BEFORE mutating illustStore
        let validIllustB64 = try JSONEncoder().encode([
            IllustHistoryRecord(illustId: 888, userId: 3, pictureUrl: "https://i.pximg.net/888.jpg", title: "ShouldNotCommit", time: 3000),
        ]).base64EncodedString()
        let corruptFullJSON = """
        {"schemaVersion":1,"exportedAt":"2026-12-25T00:00:00Z","settings":{},"illustHistoryJSONBase64":"\(validIllustB64)","novelHistoryJSONBase64":"!!!NOT_VALID_BASE64!!!"}
        """.data(using: .utf8)!
        XCTAssertThrowsError(
            try BrowsingHistoryBackupCodec.importHistoryJSON(corruptFullJSON, illustStore: illustStore, novelStore: novelStore)
        )
        XCTAssertNil(try illustStore.all().first(where: { $0.illustId == 888 }), "Illust history must not partially commit when novel field is corrupted")

        // Second-DB write failure must roll back illustStore cleanly (no half-imported state)
        let brokenLoc = StorageLocations(documentsDirectory: dir.appendingPathComponent("broken_novel"), demoMode: false)
        try FileManager.default.createDirectory(
            at: brokenLoc.databaseDirectory.appendingPathComponent(NovelHistoryStore.filename),
            withIntermediateDirectories: true
        )
        let brokenNovelStore = NovelHistoryStore(locations: brokenLoc)
        let combinedBoth = CombinedBrowsingHistoryPayload(
            illustHistory: [IllustHistoryRecord(illustId: 999, userId: 4, pictureUrl: "https://i.pximg.net/999.jpg", title: "RollbackMe", time: 4000)],
            novelHistory: [NovelHistoryRecord(novelId: 9991, userId: 4, pictureUrl: "https://i.pximg.net/9991.jpg", title: "FailNovel", userName: "A", time: 4000)]
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        XCTAssertThrowsError(
            try BrowsingHistoryBackupCodec.importHistoryJSON(try enc.encode(combinedBoth), illustStore: illustStore, novelStore: brokenNovelStore)
        )
        let afterRollback = try illustStore.all()
        XCTAssertNil(afterRollback.first(where: { $0.illustId == 999 }), "Illust commit must roll back when novelStore fails to write")
        XCTAssertEqual(afterRollback.count, 2, "Pre-existing illust history records must stay completely intact after rollback")
        XCTAssertEqual(afterRollback.first(where: { $0.illustId == 777 })?.time, 2000)
        XCTAssertEqual(afterRollback.first(where: { $0.illustId == 778 })?.time, 1500)
    }

    func testTagMatchModeAnyAndAllQueriesAndFiltering() async throws {
        // 1. Legacy JSON without `tagMatchMode` decodes cleanly as `.any`
        let legacyFilterJSON = """
        {"mustIncludeKeywords":["水着"],"minBookmarks":100,"aiFilterType":1,"dateRange":"all","searchTarget":"partial_match_for_tags"}
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(SubscriptionFilterConfig.self, from: legacyFilterJSON)
        XCTAssertEqual(decodedLegacy.tagMatchMode, .any)
        XCTAssertEqual(decodedLegacy.mustIncludeKeywords, ["水着"])

        // 2. `.any` pushes `mustIncludeKeywords` into each tag query (AND-first, then OR across tags)
        let mockAny = MockFeedDataSource()
        let itemA = makeIllust(id: 5001, title: "Beach A", tags: [PixivTag(name: "TagA"), PixivTag(name: "水着")])
        let itemB = makeIllust(id: 5002, title: "Beach B", tags: [PixivTag(name: "TagB"), PixivTag(name: "水着")])
        await mockAny.configure(
            illustTags: [
                "TagA 水着": [SubscriptionFeedPageResult(items: [itemA], nextURL: nil)],
                "TagB 水着": [SubscriptionFeedPageResult(items: [itemB], nextURL: nil)],
            ]
        )

        let anyList = SubscriptionList(
            name: "AnyMode",
            mode: .illust,
            tags: [SubscriptionTagItem(rawName: "TagA"), SubscriptionTagItem(rawName: "TagB")],
            filter: SubscriptionFilterConfig(tagMatchMode: .any, mustIncludeKeywords: ["水着"])
        )
        let engineAny = SubscriptionFeedEngine(
            dataSource: mockAny,
            configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 2, initialWaveMaxSources: 2)
        )
        _ = await engineAny.start(list: anyList, muteSnapshot: nil, shuffleSources: false)
        await engineAny.waitForIdle()
        let anySnap = await engineAny.currentSnapshot()
        XCTAssertEqual(Set(anySnap.illusts.map(\.id)), [5001, 5002])

        // 3. `.all` merges all tags + `mustIncludeKeywords` into ONE single combined AND query & post-filter
        let mockAll = MockFeedDataSource()
        let itemBoth = makeIllust(id: 6001, title: "Both", tags: [PixivTag(name: "TagA"), PixivTag(name: "TagB"), PixivTag(name: "水着")])
        let itemMissingB = makeIllust(id: 6002, title: "OnlyA", tags: [PixivTag(name: "TagA"), PixivTag(name: "水着")])
        await mockAll.configure(
            illustTags: [
                "TagA TagB 水着": [SubscriptionFeedPageResult(items: [itemBoth, itemMissingB], nextURL: nil)],
            ]
        )

        let allList = SubscriptionList(
            name: "AllMode",
            mode: .illust,
            tags: [SubscriptionTagItem(rawName: "TagA"), SubscriptionTagItem(rawName: "TagB")],
            filter: SubscriptionFilterConfig(tagMatchMode: .all, mustIncludeKeywords: ["水着"])
        )
        let engineAll = SubscriptionFeedEngine(
            dataSource: mockAll,
            configuration: .init(maxConcurrency: 2, interRequestThrottleNs: 0, initialWaveMinSources: 2, initialWaveMaxSources: 2)
        )
        _ = await engineAll.start(list: allList, muteSnapshot: nil, shuffleSources: false)
        await engineAll.waitForIdle()
        let allSnap = await engineAll.currentSnapshot()
        XCTAssertEqual(allSnap.totalSourcesCount, 1, "`.all` mode must collapse all tags + mustIncludeKeywords into one combined AND source")
        XCTAssertEqual(allSnap.illusts.map(\.id), [6001], "Post-filter in `.all` mode must reject works missing any required tag")
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool
    init(initial: Bool) { self.value = initial }
    func set(_ next: Bool) { lock.withLock { value = next } }
    func get() -> Bool { lock.withLock { value } }
}
