import Foundation
import XCTest
@testable import PixAPCore

final class PixAPStorageTests: XCTestCase {
    private var tempRoot: URL!
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("PixAPCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        suiteName = "com.duke486.pixap.tests.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDownWithError() throws {
        testDefaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testLegacyAccountReadAndAutomaticOneTimeBackup() throws {
        let locations = StorageLocations(
            documentsDirectory: tempRoot,
            demoMode: false,
            appGroupDirectory: tempRoot.appendingPathComponent("AppGroup", isDirectory: true),
            cachesDirectory: tempRoot.appendingPathComponent("Caches", isDirectory: true)
        )

        // Simulate legacy sqflite-created account.db at <Documents>/account.db
        let legacyPath = tempRoot.appendingPathComponent("account.db").path
        let raw = try SQLiteConnection(path: legacyPath)
        try raw.execute("""
        CREATE TABLE account (
            id integer primary key autoincrement,
            access_token text not null,
            refresh_token text not null,
            device_token text not null,
            user_id text not null,
            user_image text not null,
            name text not null,
            password text not null,
            account text not null,
            mail_address text not null,
            is_premium integer not null,
            x_restrict integer not null,
            is_mail_authorized integer not null
        );
        """)
        try raw.setUserVersion(1)
        try raw.execute("""
        INSERT INTO account (access_token, refresh_token, device_token, user_id, user_image, name, password, account, mail_address, is_premium, x_restrict, is_mail_authorized)
        VALUES ('tok_old', 'ref_old', '', '424242', 'https://i.pximg.net/u.png', 'DukeTest', 'no more', 'duketest', 'test@example.com', 1, 2, 1);
        """)
        raw.close()

        // Open via AccountStore — must auto-create account.db.pre_p3.bak and preserve exact row
        let store = AccountStore(locations: locations)
        let accounts = try store.allAccounts()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].userId, "424242")
        XCTAssertEqual(accounts[0].accessToken, "tok_old")
        XCTAssertEqual(accounts[0].refreshToken, "ref_old")
        XCTAssertTrue(accounts[0].isPremiumBool)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.backupPath))

        // Mutate live DB — backup MUST retain original `tok_old`
        var updated = accounts[0]
        updated.accessToken = "tok_new"
        try store.update(updated)
        XCTAssertEqual(try store.allAccounts().first?.accessToken, "tok_new")

        let backupConn = try SQLiteConnection(path: store.backupPath, readOnly: true)
        let backupTok = try backupConn.query("SELECT access_token FROM account;").first?.string("access_token")
        backupConn.close()
        XCTAssertEqual(backupTok, "tok_old")
        store.close()
    }

    func testMuteStoresRegexAndJsonRoundTrip() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let mute = MuteStore(locations: locations)
        _ = try mute.addBanTag(name: "r'^ai_.*'", translateName: "AI Regex")
        _ = try mute.addBanTag(name: "spoiler", translateName: "剧透")
        _ = try mute.addBanIllust(illustId: "999001", name: "Muted Work")
        _ = try mute.addBanUser(userId: "888001", name: "Muted Artist")
        _ = try mute.addBanComment(commentId: "777001", name: "Spam")

        // Verify exact legacy filename with double 'n'
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("banncommentid.db").path))
        XCTAssertTrue(mute.isMuted(illustId: 1, userId: 1, tags: [("ai_generated", nil)], isAI: false, banAIEnabled: false))
        XCTAssertTrue(mute.isMuted(illustId: 1, userId: 1, tags: [("normal", "剧透")], isAI: false, banAIEnabled: false))
        XCTAssertTrue(mute.isMuted(illustId: 999001, userId: 1, tags: [], isAI: false, banAIEnabled: false))
        XCTAssertTrue(mute.isMuted(illustId: 1, userId: 888001, tags: [], isAI: false, banAIEnabled: false))
        XCTAssertTrue(mute.isMuted(illustId: 1, userId: 1, tags: [], isAI: true, banAIEnabled: true))
        XCTAssertTrue(mute.isCommentMuted(commentId: 777001))

        let exported = try mute.exportJSON()
        mute.close()

        // Re-import into fresh location
        let dir2 = tempRoot.appendingPathComponent("import_mute", isDirectory: true)
        let mute2 = MuteStore(locations: StorageLocations(documentsDirectory: dir2, demoMode: false, appGroupDirectory: dir2, cachesDirectory: dir2))
        try mute2.importJSON(exported)
        XCTAssertEqual(mute2.banTags.count, 2)
        XCTAssertEqual(mute2.banIllusts.first?.illustId, "999001")
        XCTAssertEqual(mute2.banUsers.first?.userId, "888001")
        mute2.close()
    }

    func testSchemaUpgradesAndJsonCompatibilityForHistoryTagsTasksGlanceNovels() throws {
        let groupDir = tempRoot.appendingPathComponent("Group", isDirectory: true)
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: groupDir, cachesDirectory: tempRoot)

        // Seed v1 illustpersist.db without title/user_name and verify upgrade to v2
        let histRaw = try SQLiteConnection(path: tempRoot.appendingPathComponent("illustpersist.db").path)
        try histRaw.execute("CREATE TABLE illustpersist (id integer primary key autoincrement, illust_id integer not null, user_id integer not null, picture_url text not null, time integer not null);")
        try histRaw.setUserVersion(1)
        try histRaw.execute("INSERT INTO illustpersist (illust_id, user_id, picture_url, time) VALUES (101, 10, 'https://example.com/1.jpg', 1000);")
        histRaw.close()

        let history = IllustHistoryStore(locations: locations)
        _ = try history.insert(IllustHistoryRecord(illustId: 102, userId: 20, pictureUrl: "https://example.com/2.jpg", title: "Sunset", userName: "Alice", time: 2000))
        XCTAssertEqual(try history.all().count, 2)
        XCTAssertEqual(try history.search("Sunset").first?.illustId, 102)
        try history.delete(illustId: 101)
        XCTAssertEqual(try history.all().count, 1)
        let histJson = try history.exportJSON()
        try history.deleteAll()
        try history.importJSON(histJson)
        XCTAssertEqual(try history.all().first?.illustId, 102)
        history.close()

        // Tag history (`tag.db`, PK `_id`, `"tagHisotry"` typo key!)
        let tagStore = TagHistoryStore(locations: locations)
        _ = try tagStore.insert(name: "風景", translatedName: "风景", type: 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempRoot.appendingPathComponent("tag.db").path))
        let tagJson = try tagStore.exportJSON()
        let tagJsonStr = String(decoding: tagJson, as: UTF8.self)
        XCTAssertTrue(tagJsonStr.contains("\"tagHisotry\""))
        try tagStore.deleteAll()
        try tagStore.importJSON(tagJson)
        XCTAssertEqual(try tagStore.all().first?.name, "風景")
        tagStore.close()

        // Download task store (`task1.db` v2)
        let tasks = DownloadTaskStore(locations: locations)
        let t = try tasks.insert(DownloadTaskRecord(title: "T", userName: "U", url: "https://i.pximg.net/a.png", illustId: 5, userId: 6, status: 0, fileName: "5_p0.png"))
        XCTAssertNotNil(t.id)
        try tasks.updateStatus(id: t.id!, status: .completed)
        XCTAssertEqual(try tasks.query(status: 2).count, 1)
        tasks.close()

        // Glance Widget DB (`<AppGroup>/DB/glanceillustpersist.db` v3)
        let glance = GlanceIllustStore(locations: locations)
        XCTAssertTrue(glance.path.hasSuffix("/DB/glanceillustpersist.db"))
        let ts: Int64 = 123456789
        try glance.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 55, userId: 7, pictureUrl: "https://i.pximg.net/55.jpg", type: "recom", title: "Demo", userName: "Painter", time: ts)
        ])
        try glance.saveThumbnails(type: "recom", time: ts, thumbnails: [55: Data([0xFF, 0xD8, 0xFF])])
        let fetched = try glance.fetch(type: "recom", readOnly: true)
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched[0].thumbnail, Data([0xFF, 0xD8, 0xFF]))
        glance.close()

        // KeyValue, NovelHistory, NovelViewer
        let kv = KeyValueStore(locations: locations)
        try kv.set(KeyValueRecord(key: "k1", value: "v1", expireTime: 100, dateTime: 50))
        XCTAssertEqual(try kv.get("k1")?.value, "v1")
        kv.close()

        let novelHist = NovelHistoryStore(locations: locations)
        _ = try novelHist.insert(NovelHistoryRecord(novelId: 300, userId: 9, pictureUrl: "https://ex/n.jpg", title: "Novel", userName: "Author", time: 5000))
        XCTAssertEqual(try novelHist.all().first?.novelId, 300)
        novelHist.close()

        let novelViewer = NovelViewerStore(locations: locations)
        try novelViewer.saveOffset(128.5, forNovelId: 300)
        XCTAssertEqual(try novelViewer.offset(forNovelId: 300)?.offset, 128.5)
        novelViewer.close()
    }

    func testSettingsPrefixIsolationAndLegacyMigration() throws {
        // Seed legacy `flutter.disable_bypass_sni = false` -> must migrate to `ech`
        testDefaults.set(false, forKey: "flutter.disable_bypass_sni")
        testDefaults.set(true, forKey: "flutter.h_is_not_allow")
        testDefaults.set(2, forKey: "flutter.language_num")

        let live = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        XCTAssertEqual(live.networkMode, .ech)
        XCTAssertEqual(live.oauthNetworkMode, .ech)
        XCTAssertEqual(live.nsfwDisplayMode, .replace)
        XCTAssertEqual(live.language, .zhTW)

        // Enter DemoMode -> copies display keys into `pixap.demo.*` without mutating `flutter.*`
        AppSettingsStore.setDemoModeEnabled(true, defaults: testDefaults)
        let demo = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: true)
        XCTAssertEqual(demo.language, .zhTW)
        demo.language = .ja
        XCTAssertEqual(demo.language, .ja)
        XCTAssertEqual(live.language, .zhTW) // Live untouched!

        // Double-underscore search filter keys
        var filters = live.searchFilterPreferences
        filters.rememberSelection = true
        filters.sort = "popular_desc"
        filters.ugoiraFilter = 1
        live.searchFilterPreferences = filters
        XCTAssertEqual(testDefaults.string(forKey: "flutter.illust_search_result__search_sort"), "popular_desc")
        XCTAssertEqual(testDefaults.integer(forKey: "flutter.illust_search_result__ugoira_filter"), 1)
    }

    func testFullRuntimeUpgradeInstallAndDemoModeDataRetention() async throws {
        let tempDocs = tempRoot.appendingPathComponent("Documents", isDirectory: true)
        let tempGroup = tempRoot.appendingPathComponent("AppGroup", isDirectory: true)
        let tempCaches = tempRoot.appendingPathComponent("Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDocs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempGroup, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempCaches, withIntermediateDirectories: true)

        // 1) Simulate a pre-P3 Flutter install with real SQLite schemas + legacy `flutter.*` UserDefaults.
        let accountDB = try SQLiteConnection(path: tempDocs.appendingPathComponent("account.db").path)
        try accountDB.execute("""
            CREATE TABLE account (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                access_token TEXT NOT NULL,
                refresh_token TEXT NOT NULL,
                device_token TEXT NOT NULL,
                user_id TEXT NOT NULL,
                user_image TEXT NOT NULL,
                name TEXT NOT NULL,
                account TEXT NOT NULL,
                mail_address TEXT NOT NULL,
                is_premium INTEGER NOT NULL,
                x_restrict INTEGER NOT NULL,
                is_mail_authorized INTEGER NOT NULL,
                expires_in INTEGER NOT NULL
            );
        """)
        try accountDB.execute("""
            INSERT INTO account (access_token, refresh_token, device_token, user_id, user_image, name, account, mail_address, is_premium, x_restrict, is_mail_authorized, expires_in)
            VALUES ('legacy-access', 'legacy-refresh', '', '424242', 'https://i.pximg.net/u.jpg', 'LegacyArtist', 'legacy_user', 'legacy@example.com', 1, 2, 1, 3600);
        """)
        accountDB.close()

        let tagDB = try SQLiteConnection(path: tempDocs.appendingPathComponent("tag.db").path)
        try tagDB.execute("CREATE TABLE tag (_id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, translated_name TEXT NOT NULL);")
        try tagDB.execute("INSERT INTO tag (name, translated_name) VALUES ('風景', '风景');")
        try tagDB.execute("PRAGMA user_version = 1;")
        tagDB.close()

        let histDB = try SQLiteConnection(path: tempDocs.appendingPathComponent("illustpersist.db").path)
        try histDB.execute("CREATE TABLE illustpersist (id INTEGER PRIMARY KEY AUTOINCREMENT, illust_id INTEGER NOT NULL, user_id INTEGER NOT NULL, picture_url TEXT NOT NULL, time INTEGER NOT NULL);")
        try histDB.execute("INSERT INTO illustpersist (illust_id, user_id, picture_url, time) VALUES (88888, 999, 'https://i.pximg.net/p.jpg', 1700000000000);")
        try histDB.execute("PRAGMA user_version = 1;")
        histDB.close()

        let banTagDB = try SQLiteConnection(path: tempDocs.appendingPathComponent("bantag.db").path)
        try banTagDB.execute("CREATE TABLE bantag (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, translate_name TEXT NOT NULL);")
        try banTagDB.execute("INSERT INTO bantag (name, translate_name) VALUES ('spoiler', '剧透');")
        banTagDB.close()

        testDefaults.set(false, forKey: "flutter.guide_enable")
        testDefaults.set(1, forKey: "flutter.welcome_page_num")
        testDefaults.set("compat", forKey: "flutter.network_mode")
        testDefaults.set(["星辰", "海洋"], forKey: "flutter.book_tag_list")

        // 2) Cold-boot P3 pure-Swift PixAPRuntime over legacy container.
        let liveRuntime = PixAPRuntime(
            demoModeOverride: false,
            defaults: testDefaults,
            documentsDirectory: tempDocs,
            appGroupDirectory: tempGroup,
            cachesDirectory: tempCaches
        )
        liveRuntime.bootstrap()

        // Verify automatic one-time `account.db.pre_p3.bak` backup & intact login credentials
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDocs.appendingPathComponent("account.db.pre_p3.bak").path))
        let activeAcc = await liveRuntime.auth.activeAccount()
        XCTAssertEqual(activeAcc?.userId, "424242")
        XCTAssertEqual(activeAcc?.refreshToken, "legacy-refresh")
        XCTAssertEqual(activeAcc?.name, "LegacyArtist")

        // Verify migrated settings + preserved DB data
        XCTAssertTrue(liveRuntime.settings.guideCompleted)
        XCTAssertEqual(liveRuntime.settings.welcomeTabIndex, 1)
        XCTAssertEqual(liveRuntime.settings.networkMode, .compat)
        XCTAssertEqual(liveRuntime.settings.bookTagList, ["星辰", "海洋"])
        XCTAssertEqual(try liveRuntime.tagHistoryStore.all(type: 0).map(\.name), ["風景"])
        XCTAssertEqual(try liveRuntime.historyStore.all().map(\.illustId), [88888])
        XCTAssertEqual(liveRuntime.muteStore.banTags.map(\.name), ["spoiler"])

        liveRuntime.closeAllDatabases()

        // 3) Toggle DemoMode ON, mutate demo data/settings, then toggle DemoMode OFF -> live data MUST remain 100% untouched!
        AppSettingsStore.setDemoModeEnabled(true, defaults: testDefaults)
        let demoRuntime = PixAPRuntime(
            demoModeOverride: true,
            defaults: testDefaults,
            documentsDirectory: tempDocs,
            appGroupDirectory: tempGroup,
            cachesDirectory: tempCaches
        )
        demoRuntime.bootstrap()
        _ = try demoRuntime.tagHistoryStore.insert(name: "demo_only_tag", translatedName: "", type: 0)
        demoRuntime.settings.bookTagList = ["DEMO_TAG"]
        demoRuntime.closeAllDatabases()

        AppSettingsStore.setDemoModeEnabled(false, defaults: testDefaults)
        let restoredLive = PixAPRuntime(
            demoModeOverride: false,
            defaults: testDefaults,
            documentsDirectory: tempDocs,
            appGroupDirectory: tempGroup,
            cachesDirectory: tempCaches
        )
        restoredLive.bootstrap()
        let restoredAcc = await restoredLive.auth.activeAccount()
        XCTAssertEqual(restoredAcc?.userId, "424242")
        XCTAssertEqual(restoredLive.settings.bookTagList, ["星辰", "海洋"])
        XCTAssertEqual(try restoredLive.tagHistoryStore.all(type: 0).map(\.name), ["風景"])
        XCTAssertEqual(try restoredLive.historyStore.all().map(\.illustId), [88888])
        restoredLive.closeAllDatabases()
    }
}
