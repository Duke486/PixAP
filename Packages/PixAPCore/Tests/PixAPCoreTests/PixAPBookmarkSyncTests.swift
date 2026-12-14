import Foundation
import os
import XCTest
@testable import PixAPCore

final class PixAPBookmarkSyncTests: XCTestCase {
    private actor RequestGate {
        private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
        private var releaseWaiters: [CheckedContinuation<Void, Never>] = []
        private var enteredCount = 0
        private var released = false

        func waitUntilEntered(count target: Int = 1) async {
            while enteredCount < target {
                await withCheckedContinuation { cont in
                    enteredWaiters.append(cont)
                }
            }
        }

        func arriveAndPause() async {
            enteredCount += 1
            let waiters = enteredWaiters
            enteredWaiters.removeAll()
            for w in waiters { w.resume() }
            if released { return }
            await withCheckedContinuation { cont in
                releaseWaiters.append(cont)
            }
        }

        func releaseAll() {
            released = true
            let waiters = releaseWaiters
            releaseWaiters.removeAll()
            for w in waiters { w.resume() }
        }
    }

    private func makeIllustJSON(id: Int, isBookmarked: Bool, totalBookmarks: Int = 100) -> String {
        """
        {
          "id": \(id),
          "title": "Artwork \(id)",
          "type": "illust",
          "image_urls": {
            "square_medium": "https://i.pximg.net/c/360x360_70/img-master/\(id)_square1200.jpg",
            "medium": "https://i.pximg.net/c/540x540_70/img-master/\(id)_master1200.jpg",
            "large": "https://i.pximg.net/img-master/\(id)_master1200.jpg"
          },
          "caption": "",
          "restrict": 0,
          "user": {
            "id": 42,
            "name": "Artist 42",
            "account": "artist42",
            "profile_image_urls": { "medium": "https://i.pximg.net/user/42.jpg" },
            "is_followed": false
          },
          "tags": [],
          "tools": [],
          "create_date": "2026-12-01T00:00:00+09:00",
          "page_count": 1,
          "width": 1000,
          "height": 1200,
          "sanity_level": 2,
          "x_restrict": 0,
          "meta_single_page": { "original_image_url": "https://i.pximg.net/img-original/\(id)_p0.jpg" },
          "meta_pages": [],
          "total_view": 1000,
          "total_bookmarks": \(totalBookmarks),
          "is_bookmarked": \(isBookmarked ? "true" : "false"),
          "visible": true,
          "is_muted": false,
          "illust_ai_type": 1
        }
        """
    }

    private func makeLiveRuntime(
        dir: URL,
        suite: String,
        accounts: [(userId: String, token: String)]
    ) throws -> (runtime: PixAPRuntime, defaults: UserDefaults) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let vault = InMemoryAccountCredentialVault()
        let seedLoc = StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: nil, cachesDirectory: dir)
        let seedStore = AccountStore(locations: seedLoc, credentialVault: vault)
        for (idx, acct) in accounts.enumerated() {
            _ = try seedStore.insert(AccountRecord(
                accessToken: acct.token,
                refreshToken: "ref_\(acct.userId)",
                deviceToken: "",
                userId: acct.userId,
                userImage: "",
                name: "User \(idx)",
                account: "u\(acct.userId)",
                mailAddress: "u\(acct.userId)@example.com",
                isPremium: 0,
                xRestrict: 0,
                isMailAuthorized: 1
            ))
        }
        seedStore.close()

        let runtime = PixAPRuntime(
            demoModeOverride: false,
            defaults: defaults,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir,
            credentialVault: vault
        )
        return (runtime, defaults)
    }

    // MARK: - P1-1: Delayed stale GET cannot overwrite newer confirmed bookmark (memory + SQLite)

    func testSlowRecommendAndDetailResponsesCannotOverwriteNewerConfirmedBookmarkInMemoryOrDisk() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-p1-1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.p1_1.\(UUID().uuidString)"
        let (runtime, defaults) = try makeLiveRuntime(dir: dir, suite: suite, accounts: [("1001", "tok_a")])
        defer {
            runtime.closeAllDatabases()
            defaults.removePersistentDomain(forName: suite)
        }

        let scopeA = runtime.auth.activeScopeSnapshot
        let accountKeyA = try XCTUnwrap(scopeA.persistenceAccountKey)
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 777, userId: 42, pictureUrl: "https://i.pximg.net/777.jpg", title: "777", userName: "A", time: 1_000),
            accountKey: accountKeyA,
            isBookmarked: false
        )

        let gate = RequestGate()
        let illustFalseJSON = makeIllustJSON(id: 777, isBookmarked: false)
        await runtime.api.setRequestOverrideForTesting { req in
            let path = req.url.path
            if path == "/v1/illust/recommended" {
                await gate.arriveAndPause()
                let body = #"{"illusts":[\#(illustFalseJSON)],"next_url":null}"#
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
            }
            if path == "/v1/illust/detail" {
                await gate.arriveAndPause()
                let body = #"{"illust":\#(illustFalseJSON)}"#
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
            }
            if path == "/v2/illust/bookmark/add" {
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
            }
            XCTFail("Unexpected request path: \(path)")
            return PixAPHTTPResponse(statusCode: 404, headers: [:], data: Data())
        }

        // Launch slow recommend & slow detail GETs BEFORE user bookmarks #777.
        let slowRecommendTask = Task { try await runtime.api.getRecommend() }
        let slowDetailTask = Task { try await runtime.api.getIllustDetail(id: 777, preferCache: false, expectedScope: scopeA) }
        await gate.waitUntilEntered(count: 2)

        // While both GETs are in flight, user confirms bookmarking #777.
        let confirmed = try await runtime.toggleBookmark(illustId: 777, currentlyBookmarked: false, expectedScope: scopeA)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: accountKeyA)[777], true)

        // A second recommend call coalesces onto the earlier in-flight GET (started before the toggle).
        let coalescedRecommendTask = Task { try await runtime.api.getRecommend() }
        while await runtime.api.coalescedGETJoinCountForTesting < 1 {
            await Task.yield()
        }

        // Release both slow GETs returning stale `is_bookmarked: false`.
        await gate.releaseAll()
        let recResp = try await slowRecommendTask.value
        let coalescedResp = try await coalescedRecommendTask.value
        let detailResp = try await slowDetailTask.value
        await runtime.api.drainPendingHistorySyncForTesting()

        XCTAssertEqual(recResp.illusts.first?.isBookmarked, true, "Slow recommend response must be reconciled with newer bookmark")
        XCTAssertEqual(coalescedResp.illusts.first?.isBookmarked, true, "Coalesced GET must inherit the earlier start sequence")
        XCTAssertEqual(detailResp.isBookmarked, true, "Slow detail response must be reconciled with newer bookmark")
        let cachedIllust = await runtime.api.cachedIllust(id: 777, expectedScope: scopeA)
        XCTAssertEqual(cachedIllust?.isBookmarked, true, "In-memory illustCache must not revert to false")
        let cachedStates = await runtime.api.cachedBookmarkStates(ids: [777], expectedScope: scopeA)
        XCTAssertEqual(cachedStates[777], true)

        // Simulate app restart: SQLite must still have `true`.
        runtime.closeAllDatabases()
        let reopened = IllustHistoryStore(locations: runtime.locations)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.bookmarkStates(forAccountKey: accountKeyA)[777], true)
    }

    // MARK: - P1-2: Account switch A->B and A->B->A drops stale GET responses cleanly

    func testAccountSwitchAToBAndAToBToABlocksStaleGETFromPollutingCacheOrHistory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-p1-2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.p1_2.\(UUID().uuidString)"
        let (runtime, defaults) = try makeLiveRuntime(
            dir: dir,
            suite: suite,
            accounts: [("1001", "tok_a"), ("2002", "tok_b")]
        )
        defer {
            runtime.closeAllDatabases()
            defaults.removePersistentDomain(forName: suite)
        }

        let scopeA0 = runtime.auth.activeScopeSnapshot
        let keyA = try XCTUnwrap(scopeA0.persistenceAccountKey)
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 888, userId: 42, pictureUrl: "https://i.pximg.net/888.jpg", title: "888", userName: "A", time: 1_000),
            accountKey: keyA,
            isBookmarked: true
        )

        // Phase 1: A -> B while A's GET (returning is_bookmarked: true) is in flight.
        let gateAB = RequestGate()
        let illustTrueJSON = makeIllustJSON(id: 888, isBookmarked: true)
        await runtime.api.setRequestOverrideForTesting { req in
            if req.url.path == "/v1/illust/recommended" {
                await gateAB.arriveAndPause()
                let body = #"{"illusts":[\#(illustTrueJSON)],"next_url":null}"#
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"illust":\#(illustTrueJSON)}"#.utf8))
        }

        let staleATask = Task { try await runtime.api.getRecommend() }
        await gateAB.waitUntilEntered(count: 1)

        // Switch active account from A (1001) to B (2002).
        await runtime.auth.selectAccount(at: 1)
        let scopeB1 = runtime.auth.activeScopeSnapshot
        let keyB = try XCTUnwrap(scopeB1.persistenceAccountKey)
        XCTAssertEqual(scopeB1.userId, "2002")

        await gateAB.releaseAll()
        _ = try await staleATask.value
        await runtime.api.drainPendingHistorySyncForTesting()

        let bCache = await runtime.api.cachedBookmarkStates(ids: [888], expectedScope: scopeB1)
        XCTAssertNil(bCache[888], "Account A's delayed GET must never enter Account B's memory cache")
        XCTAssertNil(try runtime.historyStore.bookmarkStates(forAccountKey: keyB)[888], "Account A's delayed GET must never persist under Account B")

        // Phase 2: A (epoch 2) starts a slow GET returning `false`, then switches A -> B (epoch 3) -> A (epoch 4).
        await runtime.auth.selectAccount(at: 0)
        let scopeA2 = runtime.auth.activeScopeSnapshot
        XCTAssertEqual(scopeA2.userId, "1001")

        let gateABA = RequestGate()
        let illustFalseJSON = makeIllustJSON(id: 888, isBookmarked: false)
        await runtime.api.setRequestOverrideForTesting { req in
            if req.url.path == "/v1/illust/detail" {
                await gateABA.arriveAndPause()
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"illust":\#(illustFalseJSON)}"#.utf8))
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        let staleAEpoch2Task = Task { try await runtime.api.getIllustDetail(id: 888, preferCache: false) }
        await gateABA.waitUntilEntered(count: 1)

        await runtime.auth.selectAccount(at: 1) // B (epoch 3)
        await runtime.auth.selectAccount(at: 0) // A (epoch 4)
        let scopeA4 = runtime.auth.activeScopeSnapshot
        XCTAssertNotEqual(scopeA2.epoch, scopeA4.epoch)

        await gateABA.releaseAll()
        _ = try await staleAEpoch2Task.value
        await runtime.api.drainPendingHistorySyncForTesting()

        let a4Cache = await runtime.api.cachedBookmarkStates(ids: [888], expectedScope: scopeA4)
        XCTAssertNil(a4Cache[888], "Pre-switch epoch A response must not populate post-switch epoch A cache")
        XCTAssertEqual(
            try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[888],
            true,
            "Pre-switch epoch A response must not overwrite Account A's persisted bookmark state"
        )
    }

    // MARK: - P1-3: Cross-account bookmark click aborts BEFORE sending HTTP request

    func testCrossAccountBookmarkWriteAbortsBeforeNetworkRequest() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-p1-3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.p1_3.\(UUID().uuidString)"
        let (runtime, defaults) = try makeLiveRuntime(
            dir: dir,
            suite: suite,
            accounts: [("1001", "tok_a"), ("2002", "tok_b")]
        )
        defer {
            runtime.closeAllDatabases()
            defaults.removePersistentDomain(forName: suite)
        }

        let networkCount = OSAllocatedUnfairLock<Int>(initialState: 0)
        await runtime.api.setRequestOverrideForTesting { _ in
            networkCount.withLock { $0 += 1 }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        let scopeA = runtime.auth.activeScopeSnapshot
        await runtime.auth.selectAccount(at: 1) // Switch to Account B before executing click from Account A's UI

        let ops: [@Sendable () async throws -> Void] = [
            { _ = try await runtime.toggleBookmark(illustId: 501, currentlyBookmarked: false, expectedScope: scopeA) },
            { _ = try await runtime.setBookmarked(illustId: 501, bookmarked: true, expectedScope: scopeA) },
            { try await runtime.api.postLikeIllust(id: 501, expectedScope: scopeA) },
            { try await runtime.api.postUnlikeIllust(id: 501, expectedScope: scopeA) },
        ]
        for op in ops {
            do {
                try await op()
                XCTFail("Expected CancellationError when session switched from A to B")
            } catch is CancellationError {
                // Expected
            }
        }
        XCTAssertEqual(networkCount.withLock { $0 }, 0, "Stale click from Account A must never hit network with Account B's token")
    }

    // MARK: - P2-3: Unknown legacy history entry verifies server state before toggling

    func testUnknownLegacyHistoryEntryVerifiesServerStateBeforeToggling() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-p2-3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.p2_3.\(UUID().uuidString)"
        let (runtime, defaults) = try makeLiveRuntime(dir: dir, suite: suite, accounts: [("1001", "tok_a")])
        defer {
            runtime.closeAllDatabases()
            defaults.removePersistentDomain(forName: suite)
        }

        let scopeA = runtime.auth.activeScopeSnapshot
        let keyA = try XCTUnwrap(scopeA.persistenceAccountKey)
        // Seed legacy history items WITHOUT bookmark_state rows (simulating v3 -> v4 upgrade).
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 909, userId: 42, pictureUrl: "https://i.pximg.net/909.jpg", title: "909", userName: "A", time: 1_000)
        )
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 910, userId: 42, pictureUrl: "https://i.pximg.net/910.jpg", title: "910", userName: "A", time: 2_000)
        )
        XCTAssertNil(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[909])
        XCTAssertNil(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[910])

        let recordedPaths = OSAllocatedUnfairLock<[String]>(initialState: [])
        let detail909True = makeIllustJSON(id: 909, isBookmarked: true)
        let detail910False = makeIllustJSON(id: 910, isBookmarked: false)
        await runtime.api.setRequestOverrideForTesting { req in
            recordedPaths.withLock { $0.append("\(req.method) \(req.url.path)") }
            if req.url.path == "/v1/illust/detail" {
                let query = req.url.query ?? ""
                let body = query.contains("909") ? #"{"illust":\#(detail909True)}"# : #"{"illust":\#(detail910False)}"#
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(body.utf8))
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        // #909 is already bookmarked on Pixiv -> first tap on unknown entry verifies detail, then unbookmarks!
        let next909 = try await runtime.toggleBookmark(illustId: 909, currentlyBookmarked: nil, expectedScope: scopeA)
        XCTAssertFalse(next909)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[909], false)

        // #910 is not bookmarked on Pixiv -> first tap on unknown entry verifies detail, then bookmarks!
        let next910 = try await runtime.toggleBookmark(illustId: 910, currentlyBookmarked: nil, expectedScope: scopeA)
        XCTAssertTrue(next910)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[910], true)

        XCTAssertEqual(
            recordedPaths.withLock { $0 },
            [
                "GET /v1/illust/detail",
                "POST /v1/illust/bookmark/delete",
                "GET /v1/illust/detail",
                "POST /v2/illust/bookmark/add",
            ]
        )
    }

    // MARK: - P2-2: DemoMode restart keeps History, Detail, and Bookmarks list 100% consistent across reshuffle

    func testDemoModeBookmarkPersistenceMatchesAcrossHistoryDetailAndBookmarksAfterRestart() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-p2-2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.p2_2.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let order1 = DemoGalleryCatalog.artworks
        let order2 = Array(DemoGalleryCatalog.artworks.reversed())
        XCTAssertGreaterThanOrEqual(order1.count, 10)

        let rt1 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir,
            demoShuffledArtworksOverride: order1
        )
        let key1 = try XCTUnwrap(rt1.auth.activeScopeSnapshot.persistenceAccountKey)
        // Slot 1 (art-01.jpg) is initially bookmarked in DemoCatalog; slot 2 (art-02.jpg) is initially unbookmarked.
        let detail1Before = try await rt1.api.getIllustDetail(id: 1, preferCache: false)
        let detail2Before = try await rt1.api.getIllustDetail(id: 2, preferCache: false)
        XCTAssertTrue(detail1Before.isBookmarked)
        XCTAssertFalse(detail2Before.isBookmarked)
        let file1 = order1[0].file
        let file2 = order1[1].file
        // Pick an unbookmarked artwork that lands at old slot #2 in `order2` to confirm slot #2 does NOT inherit art-02's bookmark.
        let residentAtSlot2AfterShuffle = order2[1]
        let residentOldSlotInOrder1 = try XCTUnwrap(order1.firstIndex(where: { $0.file == residentAtSlot2AfterShuffle.file })) + 1
        let residentWasOriginallyBookmarked = await rt1.demo.isBookmarked(residentOldSlotInOrder1)
        if residentWasOriginallyBookmarked {
            _ = try await rt1.toggleBookmark(illustId: residentOldSlotInOrder1, currentlyBookmarked: true)
        }

        _ = try rt1.historyStore.insert(
            IllustHistoryRecord(
                illustId: 1,
                userId: detail1Before.user.id,
                pictureUrl: detail1Before.imageUrls.squareMedium,
                title: detail1Before.title,
                userName: detail1Before.user.name,
                time: 1_000
            ),
            accountKey: key1,
            isBookmarked: true
        )
        _ = try rt1.historyStore.insert(
            IllustHistoryRecord(
                illustId: 2,
                userId: detail2Before.user.id,
                pictureUrl: detail2Before.imageUrls.squareMedium,
                title: detail2Before.title,
                userName: detail2Before.user.name,
                time: 2_000
            ),
            accountKey: key1,
            isBookmarked: false
        )

        // Bookmark art-02 (slot #2) and unbookmark art-01 (slot #1) in DemoMode.
        let added2 = try await rt1.toggleBookmark(illustId: 2, currentlyBookmarked: nil)
        let removed1 = try await rt1.toggleBookmark(illustId: 1, currentlyBookmarked: nil)
        XCTAssertTrue(added2)
        XCTAssertFalse(removed1)
        rt1.closeAllDatabases()

        // Cold restart DemoMode with a COMPLETELY REVERSED shuffle order (`order2`).
        let rt2 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir,
            demoShuffledArtworksOverride: order2
        )
        defer { rt2.closeAllDatabases() }

        let newSlot1 = try XCTUnwrap(order2.firstIndex(where: { $0.file == file1 })) + 1
        let newSlot2 = try XCTUnwrap(order2.firstIndex(where: { $0.file == file2 })) + 1
        XCTAssertNotEqual(newSlot1, 1)
        XCTAssertNotEqual(newSlot2, 2)

        await rt2.syncDemoHistoryToCurrentCatalog()
        let key2 = try XCTUnwrap(rt2.auth.activeScopeSnapshot.persistenceAccountKey)
        let historyRecords = try rt2.historyStore.all()
        let persisted = try rt2.historyStore.bookmarkStates(forAccountKey: key2)
        let demoSet = await rt2.demo.bookmarkedIds()
        let detail1After = try await rt2.api.getIllustDetail(id: newSlot1, preferCache: false)
        let detail2After = try await rt2.api.getIllustDetail(id: newSlot2, preferCache: false)
        let detailAtOldSlot2 = try await rt2.api.getIllustDetail(id: 2, preferCache: false)
        let bookmarksList = try await rt2.api.getUserBookmarks(userId: 1, restrict: "public")
        await rt2.api.drainPendingHistorySyncForTesting()

        // History records were rekeyed to the new shuffled slots and match the exact artworks.
        XCTAssertEqual(Set(historyRecords.map(\.illustId)), Set([newSlot1, newSlot2]))
        XCTAssertEqual(detail1After.imageUrls.squareMedium, detail1Before.imageUrls.squareMedium)
        XCTAssertEqual(detail2After.imageUrls.squareMedium, detail2Before.imageUrls.squareMedium)

        // All three entry points (History, Detail, Bookmarks list) follow the actual artwork identity, NOT raw slot #2!
        XCTAssertEqual(persisted[newSlot2], true)
        XCTAssertEqual(persisted[newSlot1], false)
        XCTAssertTrue(demoSet.contains(newSlot2))
        XCTAssertFalse(demoSet.contains(newSlot1))
        XCTAssertTrue(detail2After.isBookmarked)
        XCTAssertFalse(detail1After.isBookmarked)
        XCTAssertFalse(detailAtOldSlot2.isBookmarked, "Unrelated artwork shuffled into old slot #2 must not inherit art-02's bookmark")
        XCTAssertTrue(bookmarksList.illusts.contains { $0.id == newSlot2 && $0.imageUrls.squareMedium == detail2Before.imageUrls.squareMedium })
        XCTAssertFalse(bookmarksList.illusts.contains { $0.id == newSlot1 })
    }

    // MARK: - History toggle ignores stale disk/UI snapshots and uses live cache or server detail

    func testHistoryToggleIgnoresStaleDiskSnapshotAndUsesLiveSessionOrServerState() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-stale-snap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "test.bookmark.stalesnap.\(UUID().uuidString)"
        let (runtime, defaults) = try makeLiveRuntime(dir: dir, suite: suite, accounts: [("1001", "tok_a")])
        defer {
            runtime.closeAllDatabases()
            defaults.removePersistentDomain(forName: suite)
        }

        let scopeA = runtime.auth.activeScopeSnapshot
        let keyA = try XCTUnwrap(scopeA.persistenceAccountKey)
        // Seed cold-start stale disk snapshot: SQLite says #601 is `false`, but Pixiv Web already bookmarked it (`true`).
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 601, userId: 42, pictureUrl: "https://i.pximg.net/601.jpg", title: "601", userName: "A", time: 1_000),
            accountKey: keyA,
            isBookmarked: false
        )
        _ = try runtime.historyStore.insert(
            IllustHistoryRecord(illustId: 602, userId: 42, pictureUrl: "https://i.pximg.net/602.jpg", title: "602", userName: "A", time: 2_000),
            accountKey: keyA,
            isBookmarked: false
        )

        let recordedRequests = OSAllocatedUnfairLock<[String]>(initialState: [])
        let detail601True = makeIllustJSON(id: 601, isBookmarked: true)
        let rec602True = makeIllustJSON(id: 602, isBookmarked: true)
        await runtime.api.setRequestOverrideForTesting { req in
            recordedRequests.withLock { $0.append("\(req.method) \(req.url.path)") }
            if req.url.path == "/v1/illust/detail" {
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"illust":\#(detail601True)}"#.utf8))
            }
            if req.url.path == "/v1/illust/recommended" {
                return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data(#"{"illusts":[\#(rec602True)],"next_url":null}"#.utf8))
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        // 1) Cold-start tap on #601 (History passes currentlyBookmarked: nil): verifies server detail (true) -> deletes bookmark!
        let afterFirst601 = try await runtime.toggleBookmark(illustId: 601, currentlyBookmarked: nil, expectedScope: scopeA)
        XCTAssertFalse(afterFirst601)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[601], false)

        // 2) Second tap on #601 in the same session uses live cache (false) with ZERO extra detail GET -> adds bookmark!
        let afterSecond601 = try await runtime.toggleBookmark(illustId: 601, currentlyBookmarked: nil, expectedScope: scopeA)
        XCTAssertTrue(afterSecond601)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[601], true)

        // 3) Feed GET populates live cache for #602 (`true`); tapping #602 from History (currentlyBookmarked: nil)
        // uses live cache directly with ZERO extra detail GET -> deletes bookmark!
        _ = try await runtime.api.getRecommend()
        let after602 = try await runtime.toggleBookmark(illustId: 602, currentlyBookmarked: nil, expectedScope: scopeA)
        XCTAssertFalse(after602)
        XCTAssertEqual(try runtime.historyStore.bookmarkStates(forAccountKey: keyA)[602], false)

        XCTAssertEqual(
            recordedRequests.withLock { $0 },
            [
                "GET /v1/illust/detail",
                "POST /v1/illust/bookmark/delete",
                "POST /v2/illust/bookmark/add",
                "GET /v1/illust/recommended",
                "POST /v1/illust/bookmark/delete",
            ]
        )
    }

    // MARK: - v3 -> v4 existing DB migration + corrupted user_version belt-and-suspenders test

    func testLegacyV3IllustPersistDatabaseMigratesAndPersistsBookmarkStateAcrossRestart() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-v3-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let locations = StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: nil, cachesDirectory: dir)
        let dbPath = locations.databasePath(named: IllustHistoryStore.filename)

        // 1) Create an authentic legacy v3 `illustpersist.db` (no `illust_bookmark_state` table, user_version = 3).
        let legacyConn = try SQLiteConnection(path: dbPath)
        try legacyConn.execute("""
        CREATE TABLE illustpersist (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            illust_id INTEGER NOT NULL,
            user_id INTEGER NOT NULL,
            picture_url TEXT NOT NULL,
            title TEXT,
            user_name TEXT,
            time INTEGER NOT NULL,
            x_restrict INTEGER NOT NULL DEFAULT 0,
            illust_ai_type INTEGER NOT NULL DEFAULT 0,
            sanity_level INTEGER NOT NULL DEFAULT 0
        );
        """)
        try legacyConn.execute("""
        INSERT INTO illustpersist (illust_id, user_id, picture_url, title, user_name, time)
        VALUES (10001, 50, 'https://i.pximg.net/10001.jpg', 'Legacy Work 1', 'Artist', 1700000000000),
               (10002, 50, 'https://i.pximg.net/10002.jpg', 'Legacy Work 2', 'Artist', 1700000001000);
        """)
        try legacyConn.setUserVersion(3)
        legacyConn.close()

        // 2) Open with v4 `IllustHistoryStore`, toggle bookmark on existing row #10001, and close.
        let store1 = IllustHistoryStore(locations: locations)
        XCTAssertEqual(try store1.all().map(\.illustId), [10002, 10001])
        _ = try store1.setBookmarkState(illustId: 10001, isBookmarked: true, accountKey: "user:999")
        store1.close()

        // 3) Reopen fresh `IllustHistoryStore` (simulating cold launch after force-quit) -> must read true!
        let store2 = IllustHistoryStore(locations: locations)
        defer { store2.close() }
        let states = try store2.bookmarkStates(forAccountKey: "user:999")
        XCTAssertEqual(states[10001], true)
        XCTAssertNil(states[10002])
    }

    func testSerializedConcurrentBookmarkWritesPreventOutOfOrderCorruption() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-serial-bm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "com.duke486.pixap.test.serialbm.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let (rt, _) = try makeLiveRuntime(dir: dir, suite: suite, accounts: [("100", "tokA")])
        defer { rt.closeAllDatabases() }

        let firstGate = RequestGate()
        let order = OSAllocatedUnfairLock<[String]>(initialState: [])

        await rt.api.setRequestOverrideForTesting { req in
            let path = req.url.path
            order.withLock { $0.append("\(req.method) \(path)") }
            if path == "/v2/illust/bookmark/add" {
                await firstGate.arriveAndPause()
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        // Seed history row & cache
        try rt.historyStore.insert(IllustHistoryRecord(
            illustId: 888, userId: 1, pictureUrl: "https://i.pximg.net/888.jpg",
            title: "888", userName: "A", time: 1700000000000
        ))

        let addTask = Task { try await rt.api.postLikeIllust(id: 888) }
        await firstGate.waitUntilEntered(count: 1)

        // Rapid second tap (delete) starts while add is still in-flight: must queue AFTER add, not race ahead.
        let deleteTask = Task { try await rt.api.postUnlikeIllust(id: 888) }
        try await Task.sleep(nanoseconds: 40_000_000)
        // Only the first POST should have hit the network while gated.
        XCTAssertEqual(order.withLock { $0 }, ["POST /v2/illust/bookmark/add"])

        await firstGate.releaseAll()
        try await addTask.value
        try await deleteTask.value

        XCTAssertEqual(order.withLock { $0 }, ["POST /v2/illust/bookmark/add", "POST /v1/illust/bookmark/delete"])
        let states = try rt.historyStore.bookmarkStates(forAccountKey: "user:100")
        XCTAssertEqual(states[888], false)

        // Synchronous pre-flight scope mismatch must NOT leak a continuation or deadlock subsequent writes.
        let wrongScope = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false,
            userId: "999",
            accountCount: 1,
            accountStoreReadable: true,
            epoch: 99
        )
        do {
            try await rt.api.postLikeIllust(id: 888, expectedScope: wrongScope)
            XCTFail("Expected CancellationError on mismatched scope")
        } catch is CancellationError {}
        // Follow-up valid write on the same illustId must succeed immediately without hanging.
        try await rt.api.postLikeIllust(id: 888)
        let afterRecovery = try rt.historyStore.bookmarkStates(forAccountKey: "user:100")
        XCTAssertEqual(afterRecovery[888], true)
    }

    func testDeletingLocalHistoryPreservesExplicitBookmarkGuardAgainstSlowGET() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-del-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "com.duke486.pixap.test.delguard.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let (rt, _) = try makeLiveRuntime(dir: dir, suite: suite, accounts: [("100", "tokA")])
        defer { rt.closeAllDatabases() }

        let slowGate = RequestGate()
        let illustJSON = makeIllustJSON(id: 777, isBookmarked: false)
        await rt.api.setRequestOverrideForTesting { req in
            if req.url.path == "/v1/illust/recommended" {
                await slowGate.arriveAndPause()
                return PixAPHTTPResponse(
                    statusCode: 200,
                    headers: [:],
                    data: Data(#"{"illusts":[\#(illustJSON)],"next_url":null}"#.utf8)
                )
            }
            return PixAPHTTPResponse(statusCode: 200, headers: [:], data: Data("{}".utf8))
        }

        let slowGet = Task { try await rt.api.getRecommend() }
        await slowGate.waitUntilEntered(count: 1)

        try await rt.api.postLikeIllust(id: 777)
        try rt.historyStore.delete(illustId: 777)
        try rt.historyStore.deleteAll()

        await slowGate.releaseAll()
        let resp = try await slowGet.value
        XCTAssertEqual(resp.illusts.first?.isBookmarked, true)
        let cached = await rt.api.cachedIllust(id: 777)
        XCTAssertEqual(cached?.isBookmarked, true)
    }

    func testDemoModeColdLaunchRecordHistoryAutoRekeysBeforeInsertWithoutLosingOldHistory() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-demo-autorekey-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "com.duke486.pixap.test.demoautorekey.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let base = DemoGalleryCatalog.artworks
        let order1 = base
        let order2 = Array(base.reversed())
        let targetFile = order1[1].file // Slot #2 in session 1

        // Session 1: view & bookmark slot #2 (`targetFile`)
        let defaults1 = try XCTUnwrap(UserDefaults(suiteName: suite))
        let rt1 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults1,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir,
            credentialVault: InMemoryAccountCredentialVault(),
            demoShuffledArtworksOverride: order1
        )
        let ill1 = try await rt1.api.getIllustDetail(id: 2)
        rt1.recordHistory(illust: ill1)
        try await Task.sleep(nanoseconds: 80_000_000)
        _ = try await rt1.setBookmarked(illustId: 2, bookmarked: true)
        rt1.closeAllDatabases()

        // Session 2: reshuffled `order2` where another artwork occupies slot #2.
        // Do NOT call `syncDemoHistoryToCurrentCatalog()` manually; browse new slot #2 directly!
        let defaults2 = try XCTUnwrap(UserDefaults(suiteName: suite))
        let rt2 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults2,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir,
            credentialVault: InMemoryAccountCredentialVault(),
            demoShuffledArtworksOverride: order2
        )
        defer { rt2.closeAllDatabases() }
        let newSlot2 = try await rt2.api.getIllustDetail(id: 2)
        XCTAssertFalse(newSlot2.imageUrls.large.hasSuffix(targetFile))
        rt2.recordHistory(illust: newSlot2)
        try await Task.sleep(nanoseconds: 150_000_000)

        let history = try rt2.historyStore.all()
        XCTAssertTrue(
            history.contains(where: { $0.pictureUrl.hasSuffix(targetFile) }),
            "Session 1 artwork must be preserved at its rekeyed slot instead of overwritten by new slot #2"
        )
        XCTAssertEqual(history.count, 2)
    }

    func testTransientKeychainReadErrorThrowsInsteadOfReturningEmptyTokensAndProfileUpdatePreservesVault() async throws {
        final class TransientFailingVault: AccountCredentialVault, @unchecked Sendable {
            private let lock = OSAllocatedUnfairLock<(failReads: Bool, payload: AccountCredentialPayload?, saveCalls: Int)>(
                initialState: (false, nil, 0)
            )

            func setFailReads(_ fail: Bool) { lock.withLock { $0.failReads = fail } }
            var saveCallCount: Int { lock.withLock { $0.saveCalls } }
            var storedPayload: AccountCredentialPayload? { lock.withLock { $0.payload } }

            func load(userId: String) -> AccountCredentialPayload? {
                if case .value(let p) = loadOutcome(userId: userId) { return p }
                return nil
            }

            func loadOutcome(userId: String) -> AccountCredentialLoadResult {
                lock.withLock { state in
                    if state.failReads { return .failure(-25308) }
                    if let payload = state.payload { return .value(payload) }
                    return .notFound
                }
            }

            @discardableResult
            func save(_ payload: AccountCredentialPayload, forUserId userId: String) -> Bool {
                lock.withLock { state in
                    state.saveCalls += 1
                    state.payload = payload
                    return true
                }
            }

            func delete(userId: String) { lock.withLock { $0.payload = nil } }
            func deleteAll() { lock.withLock { $0.payload = nil } }
        }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-kc-err-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let loc = StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: nil, cachesDirectory: dir)
        let vault = TransientFailingVault()
        let store = AccountStore(locations: loc, credentialVault: vault)
        defer { store.close() }

        let saved = try store.insert(AccountRecord(
            accessToken: "real_access",
            refreshToken: "real_refresh",
            deviceToken: "dev",
            userId: "555",
            userImage: "https://i.pximg.net/old.jpg",
            name: "Old",
            account: "old_handle",
            mailAddress: "a@b.c",
            isPremium: 0,
            xRestrict: 0,
            isMailAuthorized: 1
        ))
        XCTAssertEqual(vault.saveCallCount, 1)

        // Simulate transient Keychain lock (-25308): allAccounts() must throw instead of silently returning empty tokens!
        vault.setFailReads(true)
        XCTAssertThrowsError(try store.allAccounts())

        // Profile metadata update must NOT touch Keychain or overwrite real tokens.
        let rowId = try XCTUnwrap(saved.id)
        try store.updateProfileMetadata(id: rowId, userImage: "https://i.pximg.net/new.jpg", name: "New", account: "new_handle")
        XCTAssertEqual(vault.saveCallCount, 1)

        vault.setFailReads(false)
        let reloaded = try store.allAccounts()
        XCTAssertEqual(reloaded.count, 1)
        XCTAssertEqual(reloaded[0].accessToken, "real_access")
        XCTAssertEqual(reloaded[0].refreshToken, "real_refresh")
        XCTAssertEqual(reloaded[0].name, "New")
        XCTAssertEqual(reloaded[0].userImage, "https://i.pximg.net/new.jpg")

        // Verify AuthSessionManager heals automatically once Keychain unlocks after a pre-first-unlock launch.
        vault.setFailReads(true)
        let suite = "com.duke486.pixap.test.kcheal.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettingsStore(defaults: defaults, isDemoMode: false)
        let hoster = HosterStore(settings: settings)
        let network = PixivNetworkEngine(settings: settings, hoster: hoster)
        let auth = AuthSessionManager(accountStore: store, settings: settings, network: network)
        XCTAssertFalse(auth.activeScopeSnapshot.accountStoreReadable)
        XCTAssertNil(auth.activeScopeSnapshot.persistenceAccountKey)

        vault.setFailReads(false)
        let recovered = await auth.activeAccount()
        XCTAssertEqual(recovered?.userId, "555")
        XCTAssertEqual(recovered?.accessToken, "real_access")
        XCTAssertTrue(auth.activeScopeSnapshot.accountStoreReadable)
        XCTAssertEqual(auth.activeScopeSnapshot.persistenceAccountKey, "user:555")
    }
}
