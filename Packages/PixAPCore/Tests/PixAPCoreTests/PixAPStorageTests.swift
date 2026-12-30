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

        // Open via AccountStore with in-memory Keychain vault — must auto-create account.db.pre_p3.bak,
        // migrate plaintext tokens to Keychain, redact live SQLite, and preserve exact backup row.
        let vault = InMemoryAccountCredentialVault()
        let store = AccountStore(locations: locations, credentialVault: vault)
        let accounts = try store.allAccounts()
        XCTAssertEqual(accounts.count, 1)
        XCTAssertEqual(accounts[0].userId, "424242")
        XCTAssertEqual(accounts[0].accessToken, "tok_old")
        XCTAssertEqual(accounts[0].refreshToken, "ref_old")
        XCTAssertTrue(accounts[0].isPremiumBool)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.backupPath))
        XCTAssertEqual(vault.load(userId: "424242")?.accessToken, "tok_old")

        // Mutate live DB — Keychain gets `tok_new`, live SQLite holds sentinel, backup retains `tok_old`
        var updated = accounts[0]
        updated.accessToken = "tok_new"
        try store.update(updated)
        XCTAssertEqual(try store.allAccounts().first?.accessToken, "tok_new")
        XCTAssertEqual(vault.load(userId: "424242")?.accessToken, "tok_new")

        let liveConn = try SQLiteConnection(path: store.path, readOnly: true)
        let liveRawTok = try liveConn.query("SELECT access_token FROM account;").first?.string("access_token")
        liveConn.close()
        XCTAssertEqual(liveRawTok, AccountStore.keychainSentinel)

        let backupConn = try SQLiteConnection(path: store.backupPath, readOnly: true)
        let backupTok = try backupConn.query("SELECT access_token FROM account;").first?.string("access_token")
        backupConn.close()
        XCTAssertEqual(backupTok, "tok_old")
        store.close()
    }

    func testFourDimensionContentFilterRules() {
        let user = PixivUser(id: 1, name: "Tester")
        let imgs = PixivImageUrls(squareMedium: "a", medium: "a", large: "a")
        let normal = PixivIllust(id: 1, title: "Normal", imageUrls: imgs, user: user)
        let r18 = PixivIllust(id: 2, title: "R18", imageUrls: imgs, user: user, xRestrict: 1)
        let r18g = PixivIllust(id: 3, title: "R18G", imageUrls: imgs, user: user, xRestrict: 2)
        let spoiler = PixivIllust(id: 4, title: "Spoiler", imageUrls: imgs, user: user, tags: [PixivTag(name: "ネタバレ")])
        let ai = PixivIllust(id: 5, title: "AI", imageUrls: imgs, user: user, illustAIType: 2)

        XCTAssertEqual(r18.evaluateContentFilter(r18Rule: .mask, r18gRule: .hide, spoilerRule: .show, aiRule: .show), .mask)
        XCTAssertEqual(r18g.evaluateContentFilter(r18Rule: .mask, r18gRule: .hide, spoilerRule: .show, aiRule: .show), .hide)
        XCTAssertEqual(spoiler.evaluateContentFilter(r18Rule: .show, r18gRule: .show, spoilerRule: .mask, aiRule: .show), .mask)
        XCTAssertEqual(ai.evaluateContentFilter(r18Rule: .show, r18gRule: .show, spoilerRule: .show, aiRule: .hide), .hide)
        XCTAssertEqual(ai.evaluateContentFilter(r18Rule: .show, r18gRule: .show, spoilerRule: .show, aiRule: .hide, allowAI: true), .show)
        XCTAssertEqual(normal.evaluateContentFilter(r18Rule: .show, r18gRule: .hide, spoilerRule: .mask, aiRule: .hide), .show)

        // Legacy persisted `"only"` value normalizes cleanly to `.show`.
        XCTAssertEqual(ContentFilterRule.fromPersistedRawValue("only"), .show)
    }

    func testFourDimensionFilterSettingsAreIndependent() {
        testDefaults.set(true, forKey: "flutter.h_is_not_allow")
        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)

        // Legacy migration seeds both R-18 and R-18G to `.replace` initially.
        XCTAssertEqual(settings.r18FilterRule, .replace)
        XCTAssertEqual(settings.r18gFilterRule, .replace)
        XCTAssertEqual(settings.spoilerFilterRule, .show)
        XCTAssertEqual(settings.aiFilterRule, .show)

        // Changing R-18 must not implicitly change R-18G, Spoiler, or AI.
        settings.r18FilterRule = .show
        XCTAssertEqual(settings.r18FilterRule, .show)
        XCTAssertEqual(settings.r18gFilterRule, .replace)
        XCTAssertEqual(settings.spoilerFilterRule, .show)
        XCTAssertEqual(settings.aiFilterRule, .show)

        // Changing R-18G, Spoiler, or AI independently must not affect the others.
        settings.r18gFilterRule = .hide
        settings.spoilerFilterRule = .mask
        settings.aiFilterRule = .replace
        XCTAssertEqual(settings.r18FilterRule, .show)
        XCTAssertEqual(settings.r18gFilterRule, .hide)
        XCTAssertEqual(settings.spoilerFilterRule, .mask)
        XCTAssertEqual(settings.aiFilterRule, .replace)

        // Legacy `"only"` persisted values migrate automatically to `.show`.
        let legacySuite = "com.duke486.pixap.legacy.only.\(UUID().uuidString)"
        let legacyDefaults = UserDefaults(suiteName: legacySuite)!
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        legacyDefaults.set("only", forKey: "pixap.filter_rule_r18")
        legacyDefaults.set("only", forKey: "pixap.filter_rule_r18g")
        legacyDefaults.set("only", forKey: "pixap.filter_rule_spoiler")
        legacyDefaults.set("only", forKey: "pixap.filter_rule_ai")
        let migrated = AppSettingsStore(defaults: legacyDefaults, appGroupDefaults: legacyDefaults, isDemoMode: false)
        XCTAssertEqual(migrated.r18FilterRule, .show)
        XCTAssertEqual(migrated.r18gFilterRule, .show)
        XCTAssertEqual(migrated.spoilerFilterRule, .show)
        XCTAssertEqual(migrated.aiFilterRule, .show)
    }

    func testFreshInstallDefaultsR18ToMaskAndR18GToHide() {
        let freshSuite = "com.duke486.pixap.fresh.\(UUID().uuidString)"
        let freshDefaults = UserDefaults(suiteName: freshSuite)!
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }

        let settings = AppSettingsStore(defaults: freshDefaults, appGroupDefaults: freshDefaults, isDemoMode: false)
        XCTAssertEqual(settings.r18FilterRule, .mask)
        XCTAssertEqual(settings.r18gFilterRule, .hide)
        XCTAssertEqual(settings.spoilerFilterRule, .show)
        XCTAssertEqual(settings.aiFilterRule, .show)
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

    func testCommentBlockingUserKeywordRegexAndLegacy() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let mute = MuteStore(locations: locations)
        defer { mute.close() }

        // Commenter blacklist is independent from artist ban (`banuserid`).
        _ = try mute.addCommentBlockedUser(userId: 4242, name: "Spammy")
        XCTAssertTrue(mute.isCommentUserBlocked(userId: 4242))
        XCTAssertFalse(mute.isUserMuted(userId: 4242))
        XCTAssertTrue(mute.isCommentBlocked(commentId: 1, userId: 4242, commentText: "hello"))
        XCTAssertFalse(mute.isCommentBlocked(commentId: 2, userId: 7, commentText: "hello"))

        // Idempotent add updates display name snapshot without duplicating.
        _ = try mute.addCommentBlockedUser(userId: 4242, name: "Spammy2")
        XCTAssertEqual(mute.commentBlockedUsers.count, 1)
        XCTAssertEqual(mute.commentBlockedUsers.first?.name, "Spammy2")

        // Case-insensitive keyword + regex rules + enable/disable + delete.
        let keyword = try mute.addCommentKeywordRule(pattern: "Free Coins", isRegex: false)
        XCTAssertTrue(mute.isCommentBlocked(commentId: 3, userId: 7, commentText: "get FREE COINS now"))
        let regex = try mute.addCommentKeywordRule(pattern: #"https?://\S+\.example"#, isRegex: true)
        XCTAssertTrue(mute.isCommentBlocked(commentId: 4, userId: 7, commentText: "see https://x.example/a"))
        try mute.setCommentKeywordRuleEnabled(id: keyword.id!, isEnabled: false)
        XCTAssertFalse(mute.isCommentBlocked(commentId: 3, userId: 7, commentText: "get FREE COINS now"))
        try mute.deleteCommentKeywordRule(id: regex.id!)
        XCTAssertFalse(mute.isCommentBlocked(commentId: 4, userId: 7, commentText: "see https://x.example/a"))

        // Legacy per-comment mute remains effective.
        _ = try mute.addBanComment(commentId: "9001", name: "legacy")
        XCTAssertTrue(mute.isCommentBlocked(commentId: 9001, userId: 7, commentText: "anything"))

        let snap = mute.commentBlockSnapshot()
        let comments = [
            PixivComment(id: 1, comment: "hi", date: "", user: PixivUser(id: 4242, name: "Spammy")),
            PixivComment(id: 2, comment: "hi", date: "", user: PixivUser(id: 7, name: "Ok")),
            PixivComment(id: 9001, comment: "hi", date: "", user: PixivUser(id: 7, name: "Ok")),
        ]
        XCTAssertEqual(snap.filtering(comments).map(\.id), [2])

        try mute.removeCommentBlockedUser(userId: 4242)
        XCTAssertFalse(mute.isCommentBlocked(commentId: 1, userId: 4242, commentText: "hello"))
    }

    func testCommentKeywordRuleValidationAndICUSafety() throws {
        XCTAssertEqual(CommentKeywordRuleRecord.validate(pattern: "  ", isRegex: false), .empty)
        XCTAssertEqual(
            CommentKeywordRuleRecord.validate(pattern: String(repeating: "a", count: 101), isRegex: false),
            .tooLong(limit: CommentKeywordRuleRecord.maxKeywordLength)
        )
        XCTAssertEqual(
            CommentKeywordRuleRecord.validate(pattern: String(repeating: "a", count: 201), isRegex: true),
            .tooLong(limit: CommentKeywordRuleRecord.maxRegexLength)
        )
        if case .invalidRegex = CommentKeywordRuleRecord.validate(pattern: "([", isRegex: true) {
        } else {
            XCTFail("expected invalidRegex")
        }

        // Known ReDoS & high-risk patterns must be rejected.
        let riskyPatterns: [String] = [
            "(a+)+$",
            #"((a+))+"#,
            #"(a)\1"#,
            "a{0,100000}",
            "a{201,}",
            "(a|a)+$",
            "(a|aa)+$",
            "((a)+)+$",
            "(a{1,})+$",
            "[a-z]+[a-z]+[a-z]+$",
            "a+(?:)a+(?:)a+!",
            "(?x)a + a + a + !",
            String(repeating: "(a|aa)?", count: 12) + "!",
            String(repeating: "(?:a|a)", count: 12) + "!",
            #"[\x61]+a+[\x61]+a+!"#,
            "ß+s+s+b",
            "🇯🇵+🇵+🇵+b",
            "(a+a+)a+!",
            "(a+a+)(a+a+)!",
            "a+a+ba+a+c$",
            "a+a+(?=.*spam)",
            "(a+a+)a++a",
            "(?>a)+(?>a)+(?>a)+b",
            "a+(?>(?>a+a+c))",
            "a+a+" + String(repeating: "a", count: 30) + "c",
            "(aa){99999999999999999999}",
        ]
        for pattern in riskyPatterns {
            XCTAssertEqual(
                CommentKeywordRuleRecord.validate(pattern: pattern, isRegex: true),
                .riskyRegex,
                "Expected riskyRegex for: \(pattern)"
            )
        }

        // Practical user comment-blocking patterns must pass and run fast on real Apple ICU.
        let allowedPatterns: [String] = [
            #"^https?://\S+$"#,
            #"(?:https?|ftp)://\S+"#,
            "(foo|bar) baz",
            "(spam|广告|推广)",
            ".*hello.*",
            ".*foo.*bar",
            ".*spam.*|.*ads.*",
            #"[\d]+[\s]+[\d]+"#,
            #"\w+\s+\w+"#,
            #"\w+(?:'\w+)?"#,
            #"[a-z]+@[a-z]+\.[a-z]{2,}$"#,
            "[(a+)+]",
            #"\(\w+\)+"#,
            "a++a++a++",
            "免费.{0,20}领取",
        ]
        let adversarialInput = String(repeating: "a", count: 600) + "!"
        for pattern in allowedPatterns {
            XCTAssertEqual(
                CommentKeywordRuleRecord.validate(pattern: pattern, isRegex: true),
                .valid,
                "Expected valid for: \(pattern)"
            )
            let rule = CommentKeywordRuleRecord(pattern: pattern, isRegex: true, isEnabled: true)
            let start = CFAbsoluteTimeGetCurrent()
            _ = rule.matches(commentText: adversarialInput)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            XCTAssertLessThan(elapsedMs, 50.0, "Pattern \(pattern) took \(elapsedMs)ms on adversarial input")
        }

        // Invalid/disabled rules never match.
        XCTAssertFalse(CommentKeywordRuleRecord(pattern: "([", isRegex: true, isEnabled: true).matches(commentText: "(["))
        XCTAssertFalse(CommentKeywordRuleRecord(pattern: "spam", isRegex: false, isEnabled: false).matches(commentText: "spam"))

        // Scalar-based truncation at 512 scalars (including combining marks).
        let tailRule = CommentKeywordRuleRecord(pattern: "needle", isRegex: true, isEnabled: true)
        let longText = String(repeating: "x", count: 2000) + "needle"
        XCTAssertFalse(tailRule.matches(commentText: longText))
        XCTAssertTrue(tailRule.matches(commentText: "needle" + longText))
        let combiningText = String(repeating: "a\u{0301}", count: 300) + "needle"
        XCTAssertFalse(tailRule.matches(commentText: combiningText))

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let mute = MuteStore(locations: locations)
        defer { mute.close() }
        XCTAssertThrowsError(try mute.addCommentKeywordRule(pattern: "(a+)+", isRegex: true))
        XCTAssertTrue(mute.commentKeywordRules.isEmpty)
    }

    func testCommentBlockingExportImportMigrationAndNormalization() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)

        // Seed v2 legacy DB with only banComment table.
        let legacyPath = tempRoot.appendingPathComponent("banncommentid.db").path
        let raw = try SQLiteConnection(path: legacyPath)
        try raw.execute("CREATE TABLE banComment (id INTEGER PRIMARY KEY AUTOINCREMENT, comment_id TEXT NOT NULL, name TEXT NOT NULL);")
        try raw.execute("INSERT INTO banComment (comment_id, name) VALUES ('31337', 'legacy spam');")
        try raw.setUserVersion(2)
        raw.close()

        let mute = MuteStore(locations: locations)
        XCTAssertTrue(mute.isCommentBlocked(commentId: 31337, userId: 7, commentText: "hi"))
        _ = try mute.addCommentBlockedUser(userId: 555, name: "Blocked")
        let firstKw = try mute.addCommentKeywordRule(pattern: "Spam", isRegex: false)
        let dupKw = try mute.addCommentKeywordRule(pattern: "spam", isRegex: false)
        XCTAssertEqual(firstKw.id, dupKw.id)
        let regexRule = try mute.addCommentKeywordRule(pattern: #"a+b"#, isRegex: true)
        try mute.setCommentKeywordRuleEnabled(id: regexRule.id!, isEnabled: false)
        let exported = try mute.exportJSON()
        mute.close()

        let verify = try SQLiteConnection(path: legacyPath, readOnly: true)
        XCTAssertEqual(try verify.userVersion(), 3)
        verify.close()

        // Import into fresh store + verify idempotency and legacy backup compatibility.
        let dir2 = tempRoot.appendingPathComponent("import_comment_block", isDirectory: true)
        let mute2 = MuteStore(locations: StorageLocations(documentsDirectory: dir2, demoMode: false, appGroupDirectory: dir2, cachesDirectory: dir2))
        defer { mute2.close() }
        try mute2.importJSON(exported)
        try mute2.importJSON(exported)
        XCTAssertEqual(mute2.commentBlockedUsers.map(\.userId), ["555"])
        XCTAssertEqual(mute2.commentKeywordRules.count, 2)
        XCTAssertEqual(mute2.commentKeywordRules.first { $0.isRegex }?.isEnabled, false)

        // Duplicate / update / normalization checks.
        let other = try mute2.addCommentKeywordRule(pattern: "other", isRegex: false)
        XCTAssertThrowsError(try mute2.updateCommentKeywordRule(id: other.id!, pattern: "SPAM", isRegex: false, isEnabled: true)) { error in
            XCTAssertEqual((error as? CommentKeywordRuleError)?.validation, .duplicate)
        }
        _ = try mute2.addCommentKeywordRule(pattern: #"\bspam"#, isRegex: true)
        _ = try mute2.addCommentKeywordRule(pattern: #"\Bspam"#, isRegex: true)
        XCTAssertThrowsError(try mute2.addCommentKeywordRule(pattern: "spam", isRegex: false, isEnabled: false))

        let draft = try mute2.addCommentKeywordRule(pattern: "([", isRegex: true, isEnabled: false)
        XCTAssertFalse(draft.isEnabled)
        XCTAssertThrowsError(try mute2.setCommentKeywordRuleEnabled(id: draft.id!, isEnabled: true))

        let messyBackup = """
        {"commentBlockedUsers":[
           {"user_id":"0123","name":"Zero"},
           {"user_id":456},
           {"user_id":"not-a-number","name":"Bad"},
           {"user_id":"-9","name":"Negative"},
           "garbage"
         ],
         "commentKeywordRules":[
           {"pattern":"imported","is_regex":0,"is_enabled":1},
           {"pattern":"([","is_regex":1,"is_enabled":1},
           {"pattern":"IMPORTED","is_regex":false,"is_enabled":true}
         ]}
        """
        try mute2.importJSON(Data(messyBackup.utf8))
        XCTAssertTrue(mute2.isCommentUserBlocked(userId: 123))
        XCTAssertTrue(mute2.isCommentUserBlocked(userId: 456))
        XCTAssertTrue(mute2.isCommentBlocked(commentId: 1, userId: 7, commentText: "IMPORTED stuff"))
        XCTAssertFalse(mute2.isCommentBlocked(commentId: 2, userId: 7, commentText: "(["))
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

        // Enter DemoMode -> copies display keys into `pixap.demo.*` without mutating `pixap.*` / `flutter.*`
        AppSettingsStore.setDemoModeEnabled(true, defaults: testDefaults)
        let demo = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: true)
        XCTAssertEqual(demo.language, .zhTW)
        demo.language = .ja
        XCTAssertEqual(demo.language, .ja)
        XCTAssertEqual(live.language, .zhTW) // Live untouched!

        // Double-underscore search filter keys now persist under unified `pixap.*` prefix
        var filters = live.searchFilterPreferences
        filters.rememberSelection = true
        filters.sort = "popular_desc"
        filters.ugoiraFilter = 1
        live.searchFilterPreferences = filters
        XCTAssertEqual(testDefaults.string(forKey: "pixap.illust_search_result__search_sort"), "popular_desc")
        XCTAssertEqual(testDefaults.integer(forKey: "pixap.illust_search_result__ugoira_filter"), 1)
    }

    func testLegacyFlutterToPixAPKeyMigrationPreservesKeysForRollback() {
        let suite = "com.duke486.pixap.flutter.mig.rollback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // 1) Simulate a v2.3.7 install with legacy `flutter.*` settings (fixed, dynamic, OOBE, demo flag)
        defaults.set(3, forKey: "flutter.language_num")
        defaults.set(4, forKey: "flutter.cross_count")
        defaults.set("popular_desc", forKey: "flutter.illust_search_result__search_sort")
        defaults.set(1, forKey: "flutter.illust_search_result__ugoira_filter")
        defaults.set(true, forKey: "flutter.illust_search_result_record_remember_current_selection")
        defaults.set(false, forKey: "flutter.guide_enable")
        defaults.set(["language", "network_v2", "browsing_stats"], forKey: "flutter.oobe_completed_steps")
        defaults.set(false, forKey: "flutter.demo_mode_enabled")
        // Reserved subnamespaces must never collide with existing `pixap.demo.*` / `pixap.novel.reader.*`
        defaults.set("should_not_copy", forKey: "flutter.demo.language_num")
        defaults.set("should_not_copy", forKey: "flutter.novel.reader.theme")
        // Pre-existing `pixap.*` key must never be overwritten by older `flutter.*`
        defaults.set(2, forKey: "pixap.theme_mode")
        defaults.set(1, forKey: "flutter.theme_mode")

        // 2) First launch on new version migrates all `flutter.*` into `pixap.*` losslessly
        let live = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertEqual(live.language, .ja)
        XCTAssertEqual(live.crossCount, 4)
        XCTAssertEqual(live.themeMode, 2) // Pre-existing `pixap.theme_mode` preserved
        XCTAssertTrue(live.searchFilterPreferences.rememberSelection)
        XCTAssertEqual(live.searchFilterPreferences.sort, "popular_desc")
        XCTAssertEqual(live.searchFilterPreferences.ugoiraFilter, 1)
        XCTAssertTrue(live.pendingOOBESteps.isEmpty)
        XCTAssertNil(defaults.object(forKey: "pixap.demo.language_num"))
        XCTAssertNil(defaults.object(forKey: "pixap.novel.reader.theme"))

        // 3) Mutating settings on new version writes to `pixap.*` while keeping original `flutter.*` intact for rollback
        live.language = .ko
        live.crossCount = 5
        XCTAssertEqual(defaults.integer(forKey: "pixap.language_num"), 4)
        XCTAssertEqual(defaults.integer(forKey: "pixap.cross_count"), 5)
        XCTAssertEqual(defaults.integer(forKey: "flutter.language_num"), 3) // Original v2.3.7 setting preserved!
        XCTAssertEqual(defaults.integer(forKey: "flutter.cross_count"), 4)  // Original v2.3.7 setting preserved!

        // 4) Toggling DemoMode updates `pixap.demo_mode_enabled` and mirrors existing `flutter.demo_mode_enabled`
        AppSettingsStore.setDemoModeEnabled(true, defaults: defaults)
        XCTAssertTrue(AppSettingsStore.isDemoModeEnabled(defaults: defaults))
        XCTAssertTrue(defaults.bool(forKey: "pixap.demo_mode_enabled"))
        XCTAssertTrue(defaults.bool(forKey: "flutter.demo_mode_enabled"))

        AppSettingsStore.setDemoModeEnabled(false, defaults: defaults)
        XCTAssertFalse(AppSettingsStore.isDemoModeEnabled(defaults: defaults))
        XCTAssertFalse(defaults.bool(forKey: "pixap.demo_mode_enabled"))
        XCTAssertFalse(defaults.bool(forKey: "flutter.demo_mode_enabled"))

        // 5) Fresh install never creates any `flutter.*` keys
        let freshSuite = "com.duke486.pixap.fresh.noflutter.\(UUID().uuidString)"
        let freshDefaults = UserDefaults(suiteName: freshSuite)!
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let fresh = AppSettingsStore(defaults: freshDefaults, appGroupDefaults: freshDefaults, isDemoMode: false)
        fresh.language = .enUS
        AppSettingsStore.setDemoModeEnabled(true, defaults: freshDefaults)
        AppSettingsStore.setDemoModeEnabled(false, defaults: freshDefaults)
        XCTAssertNil(freshDefaults.object(forKey: "flutter.language_num"))
        XCTAssertNil(freshDefaults.object(forKey: "flutter.demo_mode_enabled"))
    }

    func testLegacyFlutterMigrationHardeningPrewarmStaleV1AndLiveOOBEFallback() {
        // 1) Empty first launch (simulating iOS App Prewarming before preferences are loaded)
        // must NOT prematurely lock out migration when legacy `flutter.*` keys become readable later.
        let prewarmSuite = "com.duke486.pixap.prewarm.\(UUID().uuidString)"
        let prewarmDefaults = UserDefaults(suiteName: prewarmSuite)!
        defer { prewarmDefaults.removePersistentDomain(forName: prewarmSuite) }

        _ = AppSettingsStore(defaults: prewarmDefaults, appGroupDefaults: prewarmDefaults, isDemoMode: false)
        XCTAssertFalse(prewarmDefaults.bool(forKey: "pixap.settings.migrated_from_flutter_v2"))

        // Now legacy `flutter.*` preferences become visible on foreground launch
        prewarmDefaults.set(["language", "network_v2", "browsing_stats"], forKey: "flutter.oobe_completed_steps")
        prewarmDefaults.set(false, forKey: "flutter.guide_enable")
        prewarmDefaults.set(3, forKey: "flutter.language_num")
        prewarmDefaults.set(2, forKey: "flutter.theme_mode")

        let recovered = AppSettingsStore(defaults: prewarmDefaults, appGroupDefaults: prewarmDefaults, isDemoMode: false)
        XCTAssertTrue(recovered.pendingOOBESteps.isEmpty)
        XCTAssertTrue(recovered.guideCompleted)
        XCTAssertEqual(recovered.language, .ja)
        XCTAssertEqual(recovered.themeMode, 2)
        XCTAssertTrue(prewarmDefaults.bool(forKey: "pixap.settings.migrated_from_flutter_v2"))

        // 2) Device that previously set `migrated_from_flutter_v1 = true` without migrating OOBE keys
        // gets cleanly recovered by `v2`.
        let staleV1Suite = "com.duke486.pixap.stalev1.\(UUID().uuidString)"
        let staleV1Defaults = UserDefaults(suiteName: staleV1Suite)!
        defer { staleV1Defaults.removePersistentDomain(forName: staleV1Suite) }

        staleV1Defaults.set(true, forKey: "pixap.settings.migrated_from_flutter_v1")
        staleV1Defaults.set(["language", "network_v2", "browsing_stats"], forKey: "flutter.oobe_completed_steps")
        staleV1Defaults.set(false, forKey: "flutter.guide_enable")

        let staleRecovered = AppSettingsStore(defaults: staleV1Defaults, appGroupDefaults: staleV1Defaults, isDemoMode: false)
        XCTAssertTrue(staleRecovered.pendingOOBESteps.isEmpty)
        XCTAssertEqual(
            staleV1Defaults.stringArray(forKey: "pixap.oobe_completed_steps"),
            ["language", "network_v2", "browsing_stats"]
        )

        // 3) Even if `migrated_from_flutter_v2` is already set and `pixap.oobe_completed_steps` is missing,
        // live mode falls back to `flutter.oobe_completed_steps` / `flutter.guide_enable` and backfills `pixap.*`,
        // while DemoMode stays strictly isolated and never reads `flutter.*`.
        let fallbackSuite = "com.duke486.pixap.fallback.\(UUID().uuidString)"
        let fallbackDefaults = UserDefaults(suiteName: fallbackSuite)!
        defer { fallbackDefaults.removePersistentDomain(forName: fallbackSuite) }

        fallbackDefaults.set(true, forKey: "pixap.settings.migrated_from_flutter_v2")
        fallbackDefaults.set(["language", "network_v2", "browsing_stats"], forKey: "flutter.oobe_completed_steps")
        fallbackDefaults.set(false, forKey: "flutter.guide_enable")

        let demoStore = AppSettingsStore(defaults: fallbackDefaults, appGroupDefaults: fallbackDefaults, isDemoMode: true)
        XCTAssertEqual(demoStore.pendingOOBESteps, OOBEStep.allCases)
        XCTAssertFalse(demoStore.guideCompleted)
        XCTAssertNil(fallbackDefaults.object(forKey: "pixap.oobe_completed_steps"))

        let liveFallback = AppSettingsStore(defaults: fallbackDefaults, appGroupDefaults: fallbackDefaults, isDemoMode: false)
        XCTAssertTrue(liveFallback.pendingOOBESteps.isEmpty)
        XCTAssertTrue(liveFallback.guideCompleted)
        XCTAssertEqual(
            fallbackDefaults.stringArray(forKey: "pixap.oobe_completed_steps"),
            ["language", "network_v2", "browsing_stats"]
        )
        XCTAssertEqual(fallbackDefaults.object(forKey: "pixap.guide_enable") as? Bool, false)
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
        let testVault = InMemoryAccountCredentialVault()
        let liveRuntime = PixAPRuntime(
            demoModeOverride: false,
            defaults: testDefaults,
            documentsDirectory: tempDocs,
            appGroupDirectory: tempGroup,
            cachesDirectory: tempCaches,
            credentialVault: testVault
        )
        liveRuntime.bootstrap()

        // Verify automatic one-time `account.db.pre_p3.bak` backup & intact login credentials
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDocs.appendingPathComponent("account.db.pre_p3.bak").path))
        let activeAcc = await liveRuntime.auth.activeAccount()
        XCTAssertEqual(activeAcc?.userId, "424242")
        XCTAssertEqual(activeAcc?.refreshToken, "legacy-refresh")
        XCTAssertEqual(activeAcc?.name, "LegacyArtist")

        // Verify migrated settings + preserved DB data (legacy `compat` auto-migrates to `standard`)
        XCTAssertTrue(liveRuntime.settings.guideCompleted)
        XCTAssertEqual(liveRuntime.settings.welcomeTabIndex, 1)
        XCTAssertEqual(liveRuntime.settings.networkMode, .standard)
        XCTAssertEqual(liveRuntime.settings.oauthNetworkMode, .standard)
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

    func testLocalizationSingleSourceOfTruthAllFiveLanguages() throws {
        let verifiedKeys = [
            "home",
            "network_mode_standard",
            "network_mode_standard_subtitle",
            "network_mode_ech",
            "network_mode_ech_subtitle",
            "oobe_network_standard_title",
            "oobe_network_standard_detail",
            "oobe_network_ech_title",
            "oobe_network_ech_detail",
            "update_in_sideload_tool_format",
            "copy_source_url",
            "source_url_copied",
            "more",
            "menu_navigate",
            "menu_focus_search",
            "menu_artwork",
            "menu_previous_artwork",
            "menu_next_artwork",
            "menu_toggle_bookmark",
            "menu_close",
            "photos",
            "files",
            "finder_save_folder",
            "download_added_to_queue",
            "download_all_pages_in_queue",
            "download_already_in_queue",
            "download_readded_to_queue",
            "ugoira_encoding_gif",
            "ugoira_gif_saved_photos",
            "ranking_mode_week_r18",
            "ranking_mode_week_r18g",
            // v2.0 Settings, Translation, Reverse Search, Search & Novel keys
            "general",
            "other",
            "artwork_column_count",
            "portrait_column_count",
            "landscape_column_count",
            "novel_read_minutes_format",
            "novel_stats_words",
            "novel_stats_read_time",
            "novel_stats_bookmarks",
            "novel_stats_views",
            "novel_synopsis_title",
            "novel_series_sort_asc",
            "novel_series_sort_desc",
            "novel_series_ongoing",
            "novel_series_last_read",
            "translation_title",
            "content_filter_and_shield",
            "data_and_about",
            "manga_zoom_rtl",
            "manga_zoom_rtl_tip",
            "artwork_right_edge_back",
            "app_lock_title",
            "app_lock_timeout_title",
            "app_lock_timeout_immediate",
            "app_lock_timeout_1m",
            "app_lock_timeout_5m",
            "privacy_and_security",
            "full_settings_backup",
            "full_settings_backup_detail",
            "full_settings_backup_imported",
            "settings_and_data_backup",
            "export",
            "update_available_message_format",
            "go_to_download",
            "update_detected",
            "ignore",
            "show_details",
            "ignore_update_title",
            "ignore_this_version",
            "never_check_updates",
            "ignored_version_format",
            "auto_update_check_disabled",
            "update_details_title",
            "update_release_date_format",
            "update_release_notes",
            "update_current_version_format",
            "version_up_to_date",
            "version_update_available",
            "checking_for_updates",
            "update_check_failed",
            "update_check_frequency",
            "update_frequency_every_launch",
            "update_frequency_six_hours",
            "update_frequency_one_day",
            "update_frequency_one_week",
            "update_frequency_never",
            "debug_menu_title",
            "debug_menu_section_update",
            "debug_menu_section_ui",
            "debug_simulate_update",
            "debug_launch_oobe",
            "debug_launch_alice_novel",
            "debug_reset_multi_page_jump_guide",
            "debug_reset_multi_page_jump_guide_done",
            "sync_official_mute_list",
            "regex_hint",
            "translation_enable",
            "translation_apple_offline",
            "translation_custom_ai_section",
            "translation_novel_context_title",
            "translation_clear_cache",
            "reverse_image_search",
            "reverse_search_camera",
            "reverse_search_from_photos",
            "reverse_search_from_files",
            "reverse_search_from_clipboard",
            "reverse_search_similarity_format",
            "all",
            "novel_retranslate_block",
            "novel_copy_translation",
            "novel_copy_original",
            "novel_copy_bilingual",
            "load_failed",
            "play_pause",
            "oobe_language_title",
            "oobe_language_subtitle",
            "oobe_language_name_zh_hans",
            "oobe_language_name_zh_hant",
            "oobe_language_name_en_us",
            "oobe_language_name_ja",
            "oobe_language_name_ko",
            "oobe_network_title",
            "oobe_network_subtitle",
            "oobe_network_standard_title",
            "oobe_network_standard_detail",
            "oobe_network_ech_title",
            "oobe_network_ech_detail",
            "oobe_next_step",
            "oobe_previous_step",
            // Wave N1 newly localized keys
            "ai_translation_empty_response",
            "column_adapt_label",
            "custom_host_hint",
            "custom_host_invalid",
            "home_login_card_subtitle",
            "ranking_manage_title",
            "ranking_empty_modes",
            "novel_cloud_marker_synced_page_format",
            "novel_episode_order_percent_format",
            "search_empty_illust_format",
            "search_ugoira_filter",
            "spotlight_video_tap_to_play_format",
            "translation_api_key_save_failed",
            "trend_tag_view_cover_artwork",
        ]

        for language in AppLanguage.allCases {
            for key in verifiedKeys {
                let value = PixAPL10n.text(key, language: language)
                XCTAssertFalse(value.isEmpty, "Empty localization for \(key) in \(language)")
                XCTAssertNotEqual(value, key, "Unresolved key \(key) in \(language)")
            }
        }

        // Verify distinct language-specific translations are actually loaded from Bundle.module
        XCTAssertEqual(PixAPL10n.text("home", language: .enUS), "Home")
        XCTAssertEqual(PixAPL10n.text("home", language: .zhCN), "首页")
        XCTAssertEqual(PixAPL10n.text("home", language: .zhTW), "首頁")
        XCTAssertEqual(PixAPL10n.text("home", language: .ja), "ホーム")
        XCTAssertEqual(PixAPL10n.text("home", language: .ko), "홈")

        XCTAssertEqual(PixAPL10n.text("network_mode_standard", language: .enUS), "Standard Mode")
        XCTAssertEqual(PixAPL10n.text("network_mode_standard", language: .zhCN), "普通模式")
        XCTAssertEqual(PixAPL10n.text("network_mode_standard", language: .zhTW), "普通模式")
        XCTAssertEqual(PixAPL10n.text("network_mode_standard", language: .ja), "通常モード")
        XCTAssertEqual(PixAPL10n.text("network_mode_standard", language: .ko), "일반 모드")

        XCTAssertEqual(PixAPL10n.text("network_mode_ech", language: .enUS), "Compatibility Mode")
        XCTAssertEqual(PixAPL10n.text("network_mode_ech", language: .zhCN), "兼容模式")
        XCTAssertEqual(PixAPL10n.text("network_mode_ech", language: .zhTW), "相容模式")
        XCTAssertEqual(PixAPL10n.text("network_mode_ech", language: .ja), "互換モード")
        XCTAssertEqual(PixAPL10n.text("network_mode_ech", language: .ko), "호환 모드")

        XCTAssertEqual(PixAPL10n.text("oobe_network_standard_title", language: .zhCN), "普通模式")
        XCTAssertEqual(PixAPL10n.text("oobe_network_ech_title", language: .zhCN), "兼容模式")
        XCTAssertFalse(PixAPL10n.text("custom_host_hint", language: .zhCN).contains("pixiv.re"))
        XCTAssertTrue(PixAPL10n.text("custom_host_hint", language: .zhCN).contains("cdn.example.com"))

        XCTAssertEqual(PixAPL10n.text("menu_navigate", language: .enUS), "Navigate")
        XCTAssertEqual(PixAPL10n.text("menu_navigate", language: .zhCN), "导航")
        XCTAssertEqual(PixAPL10n.text("menu_navigate", language: .zhTW), "導覽")
        XCTAssertEqual(PixAPL10n.text("menu_navigate", language: .ja), "ナビゲート")
        XCTAssertEqual(PixAPL10n.text("menu_navigate", language: .ko), "이동")

        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "week_r18", language: .enUS), "🆁18 Weekly")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "week_r18", language: .zhCN), "🆁18 周榜")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "week_r18g", language: .ja), "🆁18 グロテスク")
        XCTAssertEqual(PixAPL10n.rankingModeTitle(key: "week_r18g", language: .ko), "🆁18 그로테스크")

        // Verify distinct v2.0 5-language translations resolve cleanly without jargon
        XCTAssertEqual(PixAPL10n.text("manga_zoom_rtl", language: .enUS), "Right-Swipe Manga")
        XCTAssertEqual(PixAPL10n.text("manga_zoom_rtl", language: .zhCN), "漫画向右翻页")
        XCTAssertEqual(PixAPL10n.text("manga_zoom_rtl", language: .zhTW), "漫畫向右翻頁")
        XCTAssertEqual(PixAPL10n.text("manga_zoom_rtl", language: .ja), "マンガ右スワイプ送り")
        XCTAssertEqual(PixAPL10n.text("manga_zoom_rtl", language: .ko), "만화 오른쪽 스와이프 넘기기")

        XCTAssertEqual(PixAPL10n.text("artwork_right_edge_back", language: .enUS), "Swipe back from the right edge")
        XCTAssertEqual(PixAPL10n.text("artwork_right_edge_back", language: .zhCN), "允许从右侧滑动返回")
        XCTAssertEqual(PixAPL10n.text("artwork_right_edge_back", language: .zhTW), "允許從右側滑動返回")
        XCTAssertEqual(PixAPL10n.text("artwork_right_edge_back", language: .ja), "右端からのスワイプで戻る")
        XCTAssertEqual(PixAPL10n.text("artwork_right_edge_back", language: .ko), "오른쪽 가장자리에서 스와이프하여 뒤로 가기")

        XCTAssertEqual(PixAPL10n.text("content_filter_and_shield", language: .enUS), "Content Filters & Mute")
        XCTAssertEqual(PixAPL10n.text("content_filter_and_shield", language: .zhCN), "内容过滤与屏蔽")
        XCTAssertEqual(PixAPL10n.text("content_filter_and_shield", language: .zhTW), "內容過濾與封鎖")
        XCTAssertEqual(PixAPL10n.text("content_filter_and_shield", language: .ja), "コンテンツフィルターとミュート")
        XCTAssertEqual(PixAPL10n.text("content_filter_and_shield", language: .ko), "콘텐츠 필터 및 차단")

        XCTAssertEqual(PixAPL10n.text("reverse_search_camera", language: .enUS), "Take Photo")
        XCTAssertEqual(PixAPL10n.text("reverse_search_camera", language: .zhCN), "拍照识图")
        XCTAssertEqual(PixAPL10n.text("reverse_search_camera", language: .zhTW), "拍照識圖")
        XCTAssertEqual(PixAPL10n.text("reverse_search_camera", language: .ja), "写真を撮る")
        XCTAssertEqual(PixAPL10n.text("reverse_search_camera", language: .ko), "사진 촬영")

        XCTAssertEqual(PixAPL10n.text("novel_retranslate_block", language: .enUS), "Retranslate Paragraph")
        XCTAssertEqual(PixAPL10n.text("novel_retranslate_block", language: .zhCN), "重新翻译此段")
        XCTAssertEqual(PixAPL10n.text("novel_retranslate_block", language: .zhTW), "重新翻譯此段")
        XCTAssertEqual(PixAPL10n.text("novel_retranslate_block", language: .ja), "この段落を再翻訳")
        XCTAssertEqual(PixAPL10n.text("novel_retranslate_block", language: .ko), "이 문단 다시 번역")

        XCTAssertEqual(PixAPL10n.text("oobe_language_title", language: .enUS), "Choose Language")
        XCTAssertEqual(PixAPL10n.text("oobe_language_title", language: .zhCN), "选择语言")
        XCTAssertEqual(PixAPL10n.text("oobe_language_title", language: .zhTW), "選擇語言")
        XCTAssertEqual(PixAPL10n.text("oobe_language_title", language: .ja), "言語を選択")
        XCTAssertEqual(PixAPL10n.text("oobe_language_title", language: .ko), "언어 선택")

        XCTAssertEqual(PixAPL10n.text("oobe_next_step", language: .enUS), "Next")
        XCTAssertEqual(PixAPL10n.text("oobe_next_step", language: .zhCN), "下一步")
        XCTAssertEqual(PixAPL10n.text("oobe_next_step", language: .zhTW), "下一步")
        XCTAssertEqual(PixAPL10n.text("oobe_next_step", language: .ja), "次へ")
        XCTAssertEqual(PixAPL10n.text("oobe_next_step", language: .ko), "다음")

        XCTAssertEqual(PixAPL10n.text("oobe_network_title", language: .enUS), "Network Connection")
        XCTAssertEqual(PixAPL10n.text("oobe_network_title", language: .zhCN), "网络连接方式")
        XCTAssertEqual(PixAPL10n.text("oobe_network_title", language: .zhTW), "網路連線方式")
        XCTAssertEqual(PixAPL10n.text("oobe_network_title", language: .ja), "ネットワーク接続")
        XCTAssertEqual(PixAPL10n.text("oobe_network_title", language: .ko), "네트워크 연결 방식")

        // Verify format helpers and missing-key fallback behavior
        XCTAssertEqual(PixAPL10n.format("download_added_count_format", language: .enUS, "3"), "Added 3 download tasks")
        XCTAssertEqual(PixAPL10n.format("download_added_count_format", language: .zhCN, "3"), "已加入 3 项下载任务")
        XCTAssertEqual(PixAPL10n.text("__nonexistent_key__", language: .enUS, fallback: "Fallback"), "Fallback")
    }

    func testConcurrentMultiThreadedStoreAccess() async throws {
        let isolatedDocs = tempRoot.appendingPathComponent("ConcurrentDocs", isDirectory: true)
        let isolatedGroup = tempRoot.appendingPathComponent("ConcurrentGroup", isDirectory: true)
        let isolatedCaches = tempRoot.appendingPathComponent("ConcurrentCaches", isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedDocs, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: isolatedGroup, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: isolatedCaches, withIntermediateDirectories: true)

        let locations = StorageLocations(
            documentsDirectory: isolatedDocs,
            demoMode: false,
            appGroupDirectory: isolatedGroup,
            cachesDirectory: isolatedCaches
        )
        let settings = AppSettingsStore(
            defaults: testDefaults,
            appGroupDefaults: testDefaults,
            isDemoMode: false
        )
        let muteStore = MuteStore(locations: locations)
        let historyStore = IllustHistoryStore(locations: locations)
        let tagHistoryStore = TagHistoryStore(locations: locations)
        let accountStore = AccountStore(locations: locations)

        defer {
            muteStore.close()
            historyStore.close()
            tagHistoryStore.close()
            accountStore.close()
        }

        let workerCount = 12
        let iterationsPerWorker = 16

        try await withThrowingTaskGroup(of: Void.self) { group in
            // 1) AppSettingsStore concurrent reads, writes, compound prefs & book-tag JSON imports
            for worker in 0..<workerCount {
                group.addTask {
                    let languages = AppLanguage.allCases
                    for i in 0..<iterationsPerWorker {
                        settings.language = languages[(worker + i) % languages.count]
                        settings.crossCount = 2 + ((worker + i) % 3)
                        settings.networkMode = NetworkMode.selectableValues[(worker + i) % NetworkMode.selectableValues.count]
                        let isAlt = (worker + i) % 2 == 0
                        settings.searchFilterPreferences = SearchFilterPreferences(
                            rememberSelection: isAlt,
                            sort: isAlt ? "popular_desc" : "date_desc",
                            searchTarget: isAlt ? "exact_match_for_tags" : "partial_match_for_tags",
                            ugoiraFilter: isAlt ? 1 : 0,
                            searchAIType: isAlt ? 2 : 0
                        )
                        let snapshot = settings.searchFilterPreferences
                        // Verify searchFilterPreferences is never torn across concurrent writers
                        if snapshot.rememberSelection {
                            XCTAssertEqual(snapshot.sort, "popular_desc")
                            XCTAssertEqual(snapshot.searchTarget, "exact_match_for_tags")
                            XCTAssertEqual(snapshot.ugoiraFilter, 1)
                            XCTAssertEqual(snapshot.searchAIType, 2)
                        } else {
                            XCTAssertEqual(snapshot.sort, "date_desc")
                            XCTAssertEqual(snapshot.searchTarget, "partial_match_for_tags")
                            XCTAssertEqual(snapshot.ugoiraFilter, 0)
                            XCTAssertEqual(snapshot.searchAIType, 0)
                        }
                        if i % 4 == 0 {
                            let tag = "book_w\(worker)_i\(i)"
                            let payload = try JSONEncoder().encode(ExportTagHistoryPayload(tagHisotry: nil, bookTags: [tag]))
                            try settings.importBookTagsJSON(payload)
                        }
                        _ = settings.effectiveColumns(isLandscape: isAlt, containerWidth: 800)
                        _ = settings.nsfwDisplayMode
                    }
                }
            }

            // 2) MuteStore concurrent mutations, queries, JSON export & JSON import
            for worker in 0..<workerCount {
                group.addTask {
                    for i in 0..<iterationsPerWorker {
                        let tagName = "mute_tag_\(worker)_\(i)"
                        _ = try muteStore.addBanTag(name: tagName, translateName: "tr_\(tagName)")
                        _ = try muteStore.addBanIllust(illustId: "\(10_000 + worker * 100 + i)", name: "Illust \(worker)-\(i)")
                        _ = try muteStore.addBanUser(userId: "\(20_000 + worker * 100 + i)", name: "User \(worker)-\(i)")
                        _ = try muteStore.addBanComment(commentId: "\(30_000 + worker * 100 + i)", name: "Comment \(worker)-\(i)")

                        _ = muteStore.isMuted(
                            illustId: 10_000 + worker * 100 + i,
                            userId: 1,
                            tags: [(name: tagName, translated: nil)],
                            isAI: false,
                            banAIEnabled: false
                        )
                        _ = muteStore.isUserMuted(userId: 20_000 + worker * 100 + i)
                        _ = muteStore.isCommentMuted(commentId: 30_000 + worker * 100 + i)
                        _ = muteStore.banTags.count

                        if i % 8 == 0 {
                            let exported = try muteStore.exportJSON()
                            try muteStore.importJSON(exported)
                        }
                    }
                }
            }

            // 3) IllustHistoryStore concurrent upserts, reads & searches
            for worker in 0..<workerCount {
                group.addTask {
                    for i in 0..<iterationsPerWorker {
                        let illustId = 50_000 + (worker * 10) + (i % 10)
                        _ = try historyStore.insert(IllustHistoryRecord(
                            illustId: illustId,
                            userId: 500 + worker,
                            pictureUrl: "https://i.pximg.net/\(illustId).jpg",
                            title: "Artwork \(worker)-\(i)",
                            userName: "Artist \(worker)",
                            time: Int64(1_700_000_000_000 + worker * 1000 + i)
                        ))
                        if i % 4 == 0 {
                            _ = try historyStore.all()
                            _ = try historyStore.search("Artist \(worker)")
                        }
                    }
                }
            }

            // 4) TagHistoryStore concurrent inserts, reads & atomic JSON imports
            for worker in 0..<workerCount {
                group.addTask {
                    for i in 0..<iterationsPerWorker {
                        let name = "search_tag_w\(worker)_\(i % 6)"
                        _ = try tagHistoryStore.insert(name: name, translatedName: "tr_\(name)", type: i % 2)
                        if i % 5 == 0 {
                            _ = try tagHistoryStore.all(type: 0)
                            let importPayload = ExportTagHistoryPayload(
                                tagHisotry: [TagHistoryRecord(name: "imported_shared_\(i % 3)", translatedName: "imp", type: 0)],
                                bookTags: nil
                            )
                            try tagHistoryStore.importJSON(try JSONEncoder().encode(importPayload))
                        }
                    }
                }
            }

            // 5) AccountStore concurrent upsertByUserId (both distinct & shared userIds) + reads
            for worker in 0..<workerCount {
                group.addTask {
                    for i in 0..<iterationsPerWorker {
                        let sharedUserId = "shared_user_\(i % 4)"
                        let record = AccountRecord(
                            accessToken: "acc_w\(worker)_i\(i)",
                            refreshToken: "ref_w\(worker)_i\(i)",
                            deviceToken: "",
                            userId: sharedUserId,
                            userImage: "https://i.pximg.net/avatar.png",
                            name: "User \(sharedUserId)",
                            account: "acct_\(sharedUserId)",
                            mailAddress: "\(sharedUserId)@example.com",
                            isPremium: i % 2,
                            xRestrict: 2,
                            isMailAuthorized: 1
                        )
                        _ = try accountStore.upsertByUserId(record)
                        _ = try accountStore.account(userId: sharedUserId)
                        if i % 4 == 0 {
                            _ = try accountStore.allAccounts()
                        }
                    }
                }
            }

            try await group.waitForAll()
        }

        // Verify post-stress integrity invariants
        let expectedBookTagCount = workerCount * (iterationsPerWorker / 4)
        let savedBookTags = Set(settings.bookTagList)
        XCTAssertEqual(savedBookTags.count, expectedBookTagCount)

        let expectedMuteEntries = workerCount * iterationsPerWorker
        XCTAssertEqual(muteStore.banTags.count, expectedMuteEntries)
        XCTAssertEqual(muteStore.banIllusts.count, expectedMuteEntries)
        XCTAssertEqual(muteStore.banUsers.count, expectedMuteEntries)
        XCTAssertEqual(muteStore.banComments.count, expectedMuteEntries)

        let historyRows = try historyStore.all()
        XCTAssertEqual(historyRows.count, workerCount * 10)

        let tagRows = try tagHistoryStore.all(type: nil)
        XCTAssertFalse(tagRows.isEmpty)
        let uniqueTagKeys = Set(tagRows.map { "\($0.name)|\($0.type ?? 0)" })
        XCTAssertEqual(uniqueTagKeys.count, tagRows.count, "TagHistoryStore must not contain duplicate (name, type) rows")

        let accounts = try accountStore.allAccounts()
        XCTAssertEqual(accounts.count, 4, "AccountStore.upsertByUserId must never create duplicate rows per user_id")
        XCTAssertEqual(Set(accounts.map(\.userId)), Set(["shared_user_0", "shared_user_1", "shared_user_2", "shared_user_3"]))
    }

    func testSettingsChangeCategoryPreventsUnnecessaryFeedRefetches() {
        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        var settingsCategories: [AppSettingsChangeCategory] = []
        var muteNotifCount = 0

        let nc = NotificationCenter.default
        let sToken = nc.addObserver(forName: .pixapSettingsDidChange, object: settings, queue: nil) { note in
            settingsCategories.append(AppSettingsStore.changeCategory(from: note))
        }
        let mToken = nc.addObserver(forName: .pixapMuteDidChange, object: settings, queue: nil) { _ in
            muteNotifCount += 1
        }
        defer {
            nc.removeObserver(sToken)
            nc.removeObserver(mToken)
        }

        // Novel typography adjustments must NEVER trigger feed refetches and must suppress no-op writes
        settings.novelFontSize = 20.0
        settings.novelFontSize = 20.0 // no-op
        settings.novelLineSpacing = 1.95
        settings.novelReaderFontFamily = "serif"
        settings.novelReadingMode = "paged"
        XCTAssertEqual(settingsCategories.count, 4)
        XCTAssertTrue(settingsCategories.allSatisfy { $0 == .novelReader && !$0.requiresFeedRefetch && !$0.requiresLayoutRefresh })

        // Appearance / layout changes must NOT trigger feed refetches
        settingsCategories.removeAll()
        settings.themeMode = 2
        settings.crossCount = 4
        XCTAssertEqual(settingsCategories, [.appearance, .layout])
        XCTAssertTrue(settingsCategories.allSatisfy { !$0.requiresFeedRefetch && $0.requiresLayoutRefresh })

        // Language / network / content filter changes DO require feed refetch, and must NOT double-post `.pixapMuteDidChange`
        settingsCategories.removeAll()
        settings.language = .ja
        settings.networkMode = .ech
        settings.r18FilterRule = .hide
        XCTAssertEqual(settingsCategories.count, 3)
        XCTAssertTrue(settingsCategories.allSatisfy { $0.requiresFeedRefetch })
        XCTAssertEqual(muteNotifCount, 0, "Content filter setters must emit a single categorized settings notification rather than double-posting muteDidChange")
    }

    func testFullSettingsBackupExportImportRoundTripAndLegacyFallback() throws {
        let srcDir = tempRoot.appendingPathComponent("BackupSrc", isDirectory: true)
        let dstDir = tempRoot.appendingPathComponent("BackupDst", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dstDir, withIntermediateDirectories: true)

        let srcLoc = StorageLocations(documentsDirectory: srcDir, demoMode: false, appGroupDirectory: srcDir, cachesDirectory: srcDir)
        let dstLoc = StorageLocations(documentsDirectory: dstDir, demoMode: false, appGroupDirectory: dstDir, cachesDirectory: dstDir)

        let srcSuite = "com.duke486.pixap.backup.src.\(UUID().uuidString)"
        let dstSuite = "com.duke486.pixap.backup.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let srcSettings = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: srcDefaults, isDemoMode: false)
        let srcMute = MuteStore(locations: srcLoc)
        let srcTags = TagHistoryStore(locations: srcLoc)
        defer {
            srcMute.close()
            srcTags.close()
        }

        // Configure comprehensive preferences including newly added fields
        srcSettings.language = .ja
        srcSettings.welcomePageType = "quick_view"
        srcSettings.themeMode = 2
        srcSettings.crossCount = 3
        srcSettings.hCrossCount = 5
        srcSettings.networkMode = .ech
        XCTAssertEqual(srcSettings.oauthNetworkMode, .ech)
        srcSettings.r18FilterRule = .hide
        srcSettings.r18gFilterRule = .replace
        srcSettings.spoilerFilterRule = .mask
        srcSettings.aiFilterRule = .replace
        srcSettings.mangaZoomRTL = true
        srcSettings.novelBilingualMode = true
        srcSettings.novelFontSize = 21.5
        srcSettings.novelLineSpacing = 1.85
        srcSettings.novelReaderFontFamily = "serif"
        srcSettings.novelReadingMode = "paged"
        srcSettings.bookTagList = ["星辰", "風景", "オリジナル"]
        srcSettings.rankingModeList = ["day", "week", "month"]

        _ = try srcMute.addBanTag(name: "r'^spam_.*'", translateName: "垃圾标签")
        _ = try srcMute.addBanIllust(illustId: "123450", name: "Muted Art")
        _ = try srcMute.addBanUser(userId: "67890", name: "Muted User")
        _ = try srcMute.addBanComment(commentId: "54321", name: "Muted Comment")
        _ = try srcTags.insert(name: "星空", translatedName: "Starry Sky", type: 0)

        let exportedData = try srcSettings.exportFullBackupJSON(muteStore: srcMute, tagHistoryStore: srcTags)

        // Import into a clean destination store
        let dstSettings = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: dstDefaults, isDemoMode: false)
        let dstMute = MuteStore(locations: dstLoc)
        let dstTags = TagHistoryStore(locations: dstLoc)
        defer {
            dstMute.close()
            dstTags.close()
        }

        try dstSettings.importFullBackupJSON(exportedData, muteStore: dstMute, tagHistoryStore: dstTags)

        XCTAssertEqual(dstSettings.language, .ja)
        XCTAssertEqual(dstSettings.welcomePageType, "quick_view")
        XCTAssertEqual(dstSettings.themeMode, 2)
        XCTAssertEqual(dstSettings.crossCount, 3)
        XCTAssertEqual(dstSettings.hCrossCount, 5)
        XCTAssertEqual(dstSettings.networkMode, .ech)
        XCTAssertEqual(dstSettings.oauthNetworkMode, .ech)
        XCTAssertEqual(dstSettings.r18FilterRule, .hide)
        XCTAssertEqual(dstSettings.r18gFilterRule, .replace)
        XCTAssertEqual(dstSettings.spoilerFilterRule, .mask)
        XCTAssertEqual(dstSettings.aiFilterRule, .replace)
        XCTAssertTrue(dstSettings.mangaZoomRTL)
        XCTAssertTrue(dstSettings.novelBilingualMode)
        XCTAssertEqual(dstSettings.novelFontSize, 21.5, accuracy: 0.01)
        XCTAssertEqual(dstSettings.novelLineSpacing, 1.85, accuracy: 0.01)
        XCTAssertEqual(dstSettings.novelReaderFontFamily, "serif")
        XCTAssertEqual(dstSettings.novelReadingMode, "paged")
        XCTAssertEqual(dstSettings.bookTagList, ["星辰", "風景", "オリジナル"])
        XCTAssertEqual(dstSettings.rankingModeList, ["day", "week", "month"])

        XCTAssertEqual(dstMute.banTags.map(\.name), ["r'^spam_.*'"])
        XCTAssertEqual(dstMute.banIllusts.map(\.illustId), ["123450"])
        XCTAssertEqual(dstMute.banUsers.map(\.userId), ["67890"])
        XCTAssertEqual(dstMute.banComments.map(\.commentId), ["54321"])
        XCTAssertEqual(try dstTags.all(type: 0).map(\.name), ["星空"])

        // Legacy tag-only JSON backup must remain importable without overwriting restored settings
        let legacyPayload = ExportTagHistoryPayload(tagHisotry: nil, bookTags: ["風景", "legacy_bookmark_tag"])
        let legacyData = try JSONEncoder().encode(legacyPayload)
        try dstSettings.importFullBackupJSON(legacyData, muteStore: dstMute, tagHistoryStore: dstTags)

        XCTAssertEqual(dstSettings.bookTagList, ["星辰", "風景", "オリジナル", "legacy_bookmark_tag"])
        XCTAssertTrue(dstSettings.mangaZoomRTL, "Legacy tag-only import must not reset existing settings")
        XCTAssertEqual(dstSettings.r18FilterRule, .hide)
    }

    func testUpdateCheckFrequencySchedulingAndBackupRoundTrip() throws {
        let suite = "test.pixap.update.freq.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        // Default must be 6 hours
        XCTAssertEqual(store.updateCheckFrequency, .sixHours)
        XCTAssertNil(store.lastUpdateCheckAt)

        let base = Date(timeIntervalSince1970: 1_760_000_000)

        // Never
        XCTAssertFalse(UpdateCheckFrequency.never.shouldCheckOnLaunch(lastCheckAt: nil, now: base, isColdLaunch: true))
        XCTAssertFalse(UpdateCheckFrequency.never.shouldCheckOnLaunch(lastCheckAt: base.addingTimeInterval(-999_999), now: base, isColdLaunch: false))

        // Every launch -> cold launch only
        XCTAssertTrue(UpdateCheckFrequency.everyLaunch.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(5), isColdLaunch: true))
        XCTAssertFalse(UpdateCheckFrequency.everyLaunch.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(5), isColdLaunch: false))

        // Six hours -> first launch checks; < 6h skips; >= 6h checks
        XCTAssertTrue(UpdateCheckFrequency.sixHours.shouldCheckOnLaunch(lastCheckAt: nil, now: base, isColdLaunch: true))
        XCTAssertFalse(UpdateCheckFrequency.sixHours.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(6 * 3600 - 1), isColdLaunch: true))
        XCTAssertTrue(UpdateCheckFrequency.sixHours.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(6 * 3600), isColdLaunch: true))
        XCTAssertTrue(UpdateCheckFrequency.sixHours.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(6 * 3600 + 10), isColdLaunch: false))

        // One day & One week
        XCTAssertFalse(UpdateCheckFrequency.oneDay.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(23 * 3600), isColdLaunch: true))
        XCTAssertTrue(UpdateCheckFrequency.oneDay.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(24 * 3600), isColdLaunch: true))
        XCTAssertFalse(UpdateCheckFrequency.oneWeek.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(6 * 86400), isColdLaunch: true))
        XCTAssertTrue(UpdateCheckFrequency.oneWeek.shouldCheckOnLaunch(lastCheckAt: base, now: base.addingTimeInterval(7 * 86400), isColdLaunch: true))

        // Persistence & backup round-trip
        store.updateCheckFrequency = .oneWeek
        store.lastUpdateCheckAt = base
        XCTAssertEqual(store.updateCheckFrequency, .oneWeek)
        XCTAssertEqual(store.lastUpdateCheckAt?.timeIntervalSince1970 ?? 0, base.timeIntervalSince1970, accuracy: 0.001)

        let backupData = try store.exportFullBackupJSON()
        let dstSuite = "test.pixap.update.freq.dst.\(UUID().uuidString)"
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer { dstDefaults.removePersistentDomain(forName: dstSuite) }
        let dstStore = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: dstDefaults, isDemoMode: false)
        try dstStore.importFullBackupJSON(backupData)
        XCTAssertEqual(dstStore.updateCheckFrequency, .oneWeek)
    }

    func testNovelPageTurnStyleAndAppearanceSyncBackupRoundTrip() throws {
        let srcSuite = "test.pixap.novel.style.src.\(UUID().uuidString)"
        let dstSuite = "test.pixap.novel.style.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let src = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: srcDefaults, isDemoMode: false)
        XCTAssertEqual(src.novelPageTurnStyle, "cover")
        XCTAssertEqual(src.novelReaderTheme, "auto")
        XCTAssertEqual(src.novelMarginPreset, "standard")
        XCTAssertFalse(src.novelBoldText)
        XCTAssertFalse(src.novelFirstLineIndent)
        XCTAssertFalse(src.novelKeepScreenAwake)

        // Invalid page turn styles normalize safely to "cover"
        src.novelPageTurnStyle = "invalid_style"
        XCTAssertEqual(src.novelPageTurnStyle, "cover")

        for valid in ["curl", "cover", "slide", "fade", "none"] {
            src.novelPageTurnStyle = valid
            XCTAssertEqual(src.novelPageTurnStyle, valid)
        }

        // Setting non-night theme updates lastDayTheme; setting night preserves lastDayTheme
        src.novelReaderTheme = "sage"
        XCTAssertEqual(src.novelLastDayTheme, "sage")
        src.novelReaderTheme = "night"
        XCTAssertEqual(src.novelLastDayTheme, "sage")

        src.novelPageTurnStyle = "curl"
        src.novelMarginPreset = "wide"
        src.novelBoldText = true
        src.novelFirstLineIndent = true
        src.novelKeepScreenAwake = true
        src.novelReadingMode = "paged_two_col"
        src.novelBilingualMode = true

        // Verify legacy UserDefaults keys are used directly for seamless migration
        XCTAssertEqual(srcDefaults.string(forKey: "pixap.novel.reader.theme"), "night")
        XCTAssertEqual(srcDefaults.string(forKey: "pixap.novel.reader.margin"), "wide")
        XCTAssertTrue(srcDefaults.bool(forKey: "pixap.novel.reader.bold"))
        XCTAssertTrue(srcDefaults.bool(forKey: "pixap.novel.reader.firstLineIndent"))
        XCTAssertTrue(srcDefaults.bool(forKey: "pixap.novel.reader.keepScreenAwake"))

        let data = try src.exportFullBackupJSON()
        let dst = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: dstDefaults, isDemoMode: false)
        try dst.importFullBackupJSON(data)

        XCTAssertEqual(dst.novelPageTurnStyle, "curl")
        XCTAssertEqual(dst.novelReaderTheme, "night")
        XCTAssertEqual(dst.novelMarginPreset, "wide")
        XCTAssertTrue(dst.novelBoldText)
        XCTAssertTrue(dst.novelFirstLineIndent)
        XCTAssertTrue(dst.novelKeepScreenAwake)
        XCTAssertEqual(dst.novelReadingMode, "paged_two_col")
        XCTAssertTrue(dst.novelBilingualMode)
    }

    func testMultiPageJumpGuidePersistenceAndDemoIsolation() {
        let suite = "test.pixap.multipage.guide.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let liveStore = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let demoStore = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)

        XCTAssertFalse(liveStore.didShowMultiPageJumpGuide)
        XCTAssertFalse(demoStore.didShowMultiPageJumpGuide)

        // Marking seen in DemoMode MUST NOT pollute real user state
        demoStore.didShowMultiPageJumpGuide = true
        XCTAssertTrue(demoStore.didShowMultiPageJumpGuide)
        XCTAssertFalse(liveStore.didShowMultiPageJumpGuide)

        // Live setting persists independently
        liveStore.didShowMultiPageJumpGuide = true
        let reloadedLive = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertTrue(reloadedLive.didShowMultiPageJumpGuide)
    }

    func testComicTranslationPeekGuidePersistenceAndDemoIsolation() {
        let suite = "test.pixap.comic.peek.guide.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let liveStore = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let demoStore = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)

        XCTAssertFalse(liveStore.didShowComicTranslationPeekGuide)
        XCTAssertFalse(demoStore.didShowComicTranslationPeekGuide)

        // Marking seen in DemoMode MUST NOT pollute real user state
        demoStore.didShowComicTranslationPeekGuide = true
        XCTAssertTrue(demoStore.didShowComicTranslationPeekGuide)
        XCTAssertFalse(liveStore.didShowComicTranslationPeekGuide)

        // Live setting persists independently and can be reset (e.g. from Debug Menu)
        liveStore.didShowComicTranslationPeekGuide = true
        let reloadedLive = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertTrue(reloadedLive.didShowComicTranslationPeekGuide)
        reloadedLive.didShowComicTranslationPeekGuide = false
        let resetLive = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertFalse(resetLive.didShowComicTranslationPeekGuide)
    }

    func testNovelReaderTypographyStatusBarSettingsAndBackupRoundTrip() throws {
        let srcSuite = "test.pixap.novel.reader.new.src.\(UUID().uuidString)"
        let dstSuite = "test.pixap.novel.reader.new.dst.\(UUID().uuidString)"
        let srcDefaults = UserDefaults(suiteName: srcSuite)!
        let dstDefaults = UserDefaults(suiteName: dstSuite)!
        defer {
            srcDefaults.removePersistentDomain(forName: srcSuite)
            dstDefaults.removePersistentDomain(forName: dstSuite)
        }

        let src = AppSettingsStore(defaults: srcDefaults, appGroupDefaults: srcDefaults, isDemoMode: false)

        // Verify defaults before any keys are written
        XCTAssertFalse(src.novelJustifiedText)
        XCTAssertEqual(src.novelParagraphSpacing, 10.0, accuracy: 0.001)
        XCTAssertTrue(src.novelImmersiveStatusBar)

        var categories: [AppSettingsChangeCategory] = []
        let token = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: src,
            queue: nil
        ) { note in
            categories.append(AppSettingsStore.changeCategory(from: note))
        }
        defer { NotificationCenter.default.removeObserver(token) }

        // No-op writes must not fire notifications
        src.novelJustifiedText = false
        src.novelParagraphSpacing = 10.0
        src.novelImmersiveStatusBar = true
        XCTAssertTrue(categories.isEmpty)

        // Clamping checks for novelParagraphSpacing (`0.0...28.0`)
        src.novelParagraphSpacing = -8.5
        XCTAssertEqual(src.novelParagraphSpacing, 0.0, accuracy: 0.001)
        XCTAssertEqual(srcDefaults.double(forKey: "pixap.novel.reader.paragraphSpacing"), 0.0, accuracy: 0.001)

        src.novelParagraphSpacing = 99.0
        XCTAssertEqual(src.novelParagraphSpacing, 28.0, accuracy: 0.001)
        XCTAssertEqual(srcDefaults.double(forKey: "pixap.novel.reader.paragraphSpacing"), 28.0, accuracy: 0.001)

        // Mutate all 3 settings and verify direct `pixap.novel.reader.*` keys & `.novelReader` category
        src.novelJustifiedText = true
        src.novelParagraphSpacing = 18.5
        src.novelImmersiveStatusBar = false

        XCTAssertTrue(src.novelJustifiedText)
        XCTAssertEqual(src.novelParagraphSpacing, 18.5, accuracy: 0.001)
        XCTAssertFalse(src.novelImmersiveStatusBar)
        XCTAssertTrue(srcDefaults.bool(forKey: "pixap.novel.reader.justified"))
        XCTAssertEqual(srcDefaults.double(forKey: "pixap.novel.reader.paragraphSpacing"), 18.5, accuracy: 0.001)
        XCTAssertEqual(srcDefaults.object(forKey: "pixap.novel.reader.immersiveStatusBar") as? Bool, false)
        XCTAssertEqual(categories.count, 5)
        XCTAssertTrue(categories.allSatisfy { $0 == .novelReader })

        // Toggle novelImmersiveStatusBar back and forth, then set back to false for backup test
        src.novelImmersiveStatusBar = true
        XCTAssertTrue(src.novelImmersiveStatusBar)
        src.novelImmersiveStatusBar = false
        XCTAssertFalse(src.novelImmersiveStatusBar)

        // Backup export / import round-trip
        let backupData = try src.exportFullBackupJSON()
        let dst = AppSettingsStore(defaults: dstDefaults, appGroupDefaults: dstDefaults, isDemoMode: false)
        XCTAssertFalse(dst.novelJustifiedText)
        XCTAssertEqual(dst.novelParagraphSpacing, 10.0, accuracy: 0.001)
        XCTAssertTrue(dst.novelImmersiveStatusBar)

        try dst.importFullBackupJSON(backupData)
        XCTAssertTrue(dst.novelJustifiedText)
        XCTAssertEqual(dst.novelParagraphSpacing, 18.5, accuracy: 0.001)
        XCTAssertFalse(dst.novelImmersiveStatusBar)

        // Verify 0.0 paragraph spacing round-trips without reverting to 10.0
        src.novelParagraphSpacing = 0.0
        let zeroSpacingBackup = try src.exportFullBackupJSON()
        try dst.importFullBackupJSON(zeroSpacingBackup)
        XCTAssertEqual(dst.novelParagraphSpacing, 0.0, accuracy: 0.001)
    }

    func testNovelLocalBookmarkStoreCRUDOrderingAndRuntimeWiring() throws {
        let docsDir = tempRoot.appendingPathComponent("NovelBookmarksDocs", isDirectory: true)
        let groupDir = tempRoot.appendingPathComponent("NovelBookmarksGroup", isDirectory: true)
        let cacheDir = tempRoot.appendingPathComponent("NovelBookmarksCaches", isDirectory: true)
        try FileManager.default.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: groupDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)

        let runtime = PixAPRuntime(
            demoModeOverride: false,
            defaults: testDefaults,
            documentsDirectory: docsDir,
            appGroupDirectory: groupDir,
            cachesDirectory: cacheDir
        )
        let store = runtime.novelBookmarkStore

        // Empty state
        XCTAssertTrue(try store.bookmarks(forNovelId: 1001).isEmpty)

        // Add multiple bookmarks for novel 1001 (including same-timestamp tie-breaker) and novel 2002
        let b1 = try store.addBookmark(
            novelId: 1001,
            blockId: 5,
            relativeOffset: 0.25,
            pageHint: 2,
            chapterTitle: "第一章 启程",
            excerpt: "黎明前的海面静得像一面镜子。",
            createdAt: 1_700_000_100_000
        )
        let b2 = try store.addBookmark(
            novelId: 1001,
            blockId: 12,
            relativeOffset: 0.5,
            pageHint: 4,
            chapterTitle: "第二章 归途",
            excerpt: "远处灯塔亮起了微弱的光。",
            createdAt: 1_700_000_200_000
        )
        let b3 = try store.addBookmark(
            novelId: 1001,
            blockId: 18,
            relativeOffset: 0.75,
            pageHint: 6,
            chapterTitle: "第二章 归途",
            excerpt: "风吹过甲板，带起一阵咸味。",
            createdAt: 1_700_000_200_000
        )
        let otherNovel = try store.addBookmark(
            novelId: 2002,
            blockId: 3,
            relativeOffset: 0.1,
            pageHint: 1,
            chapterTitle: "序章",
            excerpt: "另一部小说的开篇。",
            createdAt: 1_700_000_300_000
        )

        XCTAssertTrue(b1.id > 0)
        XCTAssertTrue(b2.id > b1.id)
        XCTAssertTrue(b3.id > b2.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: docsDir.appendingPathComponent(NovelLocalBookmarkStore.filename).path))

        // Verify ordering: created_at DESC, id DESC
        let list1001 = try store.bookmarks(forNovelId: 1001)
        XCTAssertEqual(list1001, [b3, b2, b1])
        XCTAssertEqual(try store.bookmarks(forNovelId: 2002), [otherNovel])

        // Delete a single bookmark by ID
        try store.deleteBookmark(id: b2.id)
        XCTAssertEqual(try store.bookmarks(forNovelId: 1001), [b3, b1])
        XCTAssertEqual(try store.bookmarks(forNovelId: 2002), [otherNovel])

        // Verify persistence across close & reopen
        runtime.closeAllDatabases()
        let reopened = NovelLocalBookmarkStore(locations: runtime.locations)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.bookmarks(forNovelId: 1001), [b3, b1])

        // deleteAll(forNovelId:) only removes that novel's bookmarks
        try reopened.deleteAll(forNovelId: 1001)
        XCTAssertTrue(try reopened.bookmarks(forNovelId: 1001).isEmpty)
        XCTAssertEqual(try reopened.bookmarks(forNovelId: 2002), [otherNovel])
    }

    func testAllNovelReaderSettingsDemoModeIsolation() {
        let suite = "test.pixap.novel.reader.demo.isolation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let live = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let demo = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)

        // Configure distinct live values across all 15 novel reader settings
        live.novelBilingualMode = false
        live.novelFontSize = 18.0
        live.novelLineSpacing = 1.5
        live.novelReaderFontFamily = "serif"
        live.novelReadingMode = "paged"
        live.novelPageTurnStyle = "curl"
        live.novelReaderTheme = "sage"
        live.novelLastDayTheme = "paper"
        live.novelMarginPreset = "narrow"
        live.novelBoldText = false
        live.novelFirstLineIndent = false
        live.novelKeepScreenAwake = false
        live.novelJustifiedText = false
        live.novelParagraphSpacing = 6.0
        live.novelImmersiveStatusBar = true

        // Mutate ALL 15 novel reader settings on the DemoMode store backed by the same UserDefaults suite
        demo.novelBilingualMode = true
        demo.novelFontSize = 26.0
        demo.novelLineSpacing = 2.1
        demo.novelReaderFontFamily = "kaiti"
        demo.novelReadingMode = "paged_two_col"
        demo.novelPageTurnStyle = "slide"
        demo.novelReaderTheme = "night"
        demo.novelLastDayTheme = "sage"
        demo.novelMarginPreset = "wide"
        demo.novelBoldText = true
        demo.novelFirstLineIndent = true
        demo.novelKeepScreenAwake = true
        demo.novelJustifiedText = true
        demo.novelParagraphSpacing = 22.0
        demo.novelImmersiveStatusBar = false

        // Verify DemoMode store reads its own mutated values under isolated keys
        XCTAssertTrue(demo.novelBilingualMode)
        XCTAssertEqual(demo.novelFontSize, 26.0, accuracy: 0.001)
        XCTAssertEqual(demo.novelLineSpacing, 2.1, accuracy: 0.001)
        XCTAssertEqual(demo.novelReaderFontFamily, "kaiti")
        XCTAssertEqual(demo.novelReadingMode, "paged_two_col")
        XCTAssertEqual(demo.novelPageTurnStyle, "slide")
        XCTAssertEqual(demo.novelReaderTheme, "night")
        XCTAssertEqual(demo.novelLastDayTheme, "sage")
        XCTAssertEqual(demo.novelMarginPreset, "wide")
        XCTAssertTrue(demo.novelBoldText)
        XCTAssertTrue(demo.novelFirstLineIndent)
        XCTAssertTrue(demo.novelKeepScreenAwake)
        XCTAssertTrue(demo.novelJustifiedText)
        XCTAssertEqual(demo.novelParagraphSpacing, 22.0, accuracy: 0.001)
        XCTAssertFalse(demo.novelImmersiveStatusBar)

        XCTAssertEqual(defaults.string(forKey: "pixap.demo.novel.reader.theme"), "night")
        XCTAssertEqual(defaults.string(forKey: "pixap.demo.novel.reader.lastDayTheme"), "sage")
        XCTAssertEqual(defaults.string(forKey: "pixap.demo.novel.reader.margin"), "wide")
        XCTAssertTrue(defaults.bool(forKey: "pixap.demo.novel.reader.bold"))
        XCTAssertTrue(defaults.bool(forKey: "pixap.demo.novel.reader.firstLineIndent"))
        XCTAssertTrue(defaults.bool(forKey: "pixap.demo.novel.reader.keepScreenAwake"))
        XCTAssertTrue(defaults.bool(forKey: "pixap.demo.novel.reader.justified"))
        XCTAssertEqual(defaults.double(forKey: "pixap.demo.novel.reader.paragraphSpacing"), 22.0, accuracy: 0.001)
        XCTAssertEqual(defaults.object(forKey: "pixap.demo.novel.reader.immersiveStatusBar") as? Bool, false)

        // Verify ALL 15 live settings remain completely untouched
        XCTAssertFalse(live.novelBilingualMode)
        XCTAssertEqual(live.novelFontSize, 18.0, accuracy: 0.001)
        XCTAssertEqual(live.novelLineSpacing, 1.5, accuracy: 0.001)
        XCTAssertEqual(live.novelReaderFontFamily, "serif")
        XCTAssertEqual(live.novelReadingMode, "paged")
        XCTAssertEqual(live.novelPageTurnStyle, "curl")
        XCTAssertEqual(live.novelReaderTheme, "sage")
        XCTAssertEqual(live.novelLastDayTheme, "paper")
        XCTAssertEqual(live.novelMarginPreset, "narrow")
        XCTAssertFalse(live.novelBoldText)
        XCTAssertFalse(live.novelFirstLineIndent)
        XCTAssertFalse(live.novelKeepScreenAwake)
        XCTAssertFalse(live.novelJustifiedText)
        XCTAssertEqual(live.novelParagraphSpacing, 6.0, accuracy: 0.001)
        XCTAssertTrue(live.novelImmersiveStatusBar)

        // Also verify setting a non-night theme in DemoMode updates only `pixap.demo.novel.reader.lastDayTheme`
        demo.novelReaderTheme = "auto"
        XCTAssertEqual(demo.novelLastDayTheme, "auto")
        XCTAssertEqual(live.novelReaderTheme, "sage")
        XCTAssertEqual(live.novelLastDayTheme, "paper")
        XCTAssertEqual(defaults.string(forKey: "pixap.novel.reader.theme"), "sage")
        XCTAssertEqual(defaults.string(forKey: "pixap.novel.reader.lastDayTheme"), "paper")
        XCTAssertEqual(defaults.string(forKey: "pixap.demo.novel.reader.lastDayTheme"), "auto")
    }

    func testUpdateClientFallbackParsersAndSemverComparison() throws {
        // 1) Semver comparison: local 2.5.1 vs latest GitHub release v2.2.1 MUST report up-to-date (hasUpdate == false).
        XCTAssertFalse(UpdateClient.compareSemver("v2.2.1", isNewerThan: "2.5.1"))
        XCTAssertFalse(UpdateClient.compareSemver("2.2.1", isNewerThan: "2.5.1"))
        XCTAssertFalse(UpdateClient.compareSemver("2.5.1", isNewerThan: "2.5.1"))
        XCTAssertTrue(UpdateClient.compareSemver("2.5.2", isNewerThan: "2.5.1"))
        XCTAssertTrue(UpdateClient.compareSemver("v2.6.0", isNewerThan: "2.5.1"))
        XCTAssertTrue(UpdateClient.compareSemver("v3.0.0", isNewerThan: "2.5.1"))

        // 2) Atom XML fallback parser (`github.com/.../releases.atom`)
        let atomXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <title>Release notes from PixAP</title>
          <entry>
            <id>tag:github.com,2008:Repository/1465577941/v2.2.1</id>
            <updated>2026-12-04T06:04:48Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.2.1"/>
            <title>PixAP 2.2.1</title>
            <content type="html">&lt;h2&gt;稳定性修复&lt;/h2&gt;
        &lt;ul&gt;
        &lt;li&gt;&lt;strong&gt;主线程派发&lt;/strong&gt;：修复 &lt;code&gt;@MainActor&lt;/code&gt; 与泛型 &lt;code&gt;Array&amp;lt;String&amp;gt;&lt;/code&gt; 问题，详见 &lt;a href=&quot;https://github.com/Duke486/PixAP/pull/42&quot;&gt;#42&lt;/a&gt;。&lt;/li&gt;
        &lt;/ul&gt;
        &lt;blockquote&gt;&lt;p&gt;支持 iOS / iPadOS 27&lt;/p&gt;&lt;/blockquote&gt;
        &lt;pre&gt;&lt;code&gt;sha256sum PixAP-iOS.ipa&lt;/code&gt;&lt;/pre&gt;
        &lt;p&gt;&lt;code&gt;PixAP-iOS.ipa&lt;/code&gt; 适用于 iPhone 和 iPad。&lt;/p&gt;</content>
            <author><name>Duke486</name></author>
          </entry>
          <entry>
            <id>tag:github.com,2008:Repository/1465577941/v2.2.0</id>
            <updated>2026-12-03T15:27:46Z</updated>
            <link rel="alternate" type="text/html" href="https://github.com/Duke486/PixAP/releases/tag/v2.2.0"/>
            <title>PixAP 2.2.0</title>
            <content type="html">&lt;p&gt;Older release&lt;/p&gt;</content>
          </entry>
        </feed>
        """
        let atomData = Data(atomXML.utf8)

        let upToDateAtom = try UpdateClient.parseAtomFeed(atomData, currentVersion: "2.5.1")
        XCTAssertEqual(upToDateAtom.tagName, "v2.2.1")
        XCTAssertEqual(upToDateAtom.version, "2.2.1")
        XCTAssertEqual(upToDateAtom.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.2.1")
        XCTAssertFalse(upToDateAtom.hasUpdate)
        XCTAssertNotNil(upToDateAtom.publishedAt)
        XCTAssertTrue(upToDateAtom.releaseNotes.contains("## 稳定性修复"))
        XCTAssertTrue(upToDateAtom.releaseNotes.contains("- **主线程派发**：修复 `@MainActor` 与泛型 `Array<String>` 问题，详见 [#42](https://github.com/Duke486/PixAP/pull/42)。"))
        XCTAssertTrue(upToDateAtom.releaseNotes.contains("> 支持 iOS / iPadOS 27"))
        XCTAssertTrue(upToDateAtom.releaseNotes.contains("```\nsha256sum PixAP-iOS.ipa\n```"))
        XCTAssertTrue(upToDateAtom.releaseNotes.contains("`PixAP-iOS.ipa` 适用于 iPhone 和 iPad。"))

        let olderLocalAtom = try UpdateClient.parseAtomFeed(atomData, currentVersion: "2.2.0")
        XCTAssertTrue(olderLocalAtom.hasUpdate)

        // Atom entry without <link> falls back to <id> for tag extraction.
        let atomIDOnlyXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom">
          <entry>
            <id>tag:github.com,2008:Repository/1465577941/v2.6.0</id>
            <updated>2026-12-05T00:00:00Z</updated>
            <title>PixAP 2.6.0</title>
            <content type="text">Plain release notes</content>
          </entry>
        </feed>
        """
        let atomIDOnly = try UpdateClient.parseAtomFeed(Data(atomIDOnlyXML.utf8), currentVersion: "2.5.1")
        XCTAssertEqual(atomIDOnly.tagName, "v2.6.0")
        XCTAssertEqual(atomIDOnly.version, "2.6.0")
        XCTAssertEqual(atomIDOnly.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.6.0")
        XCTAssertEqual(atomIDOnly.releaseNotes, "Plain release notes")
        XCTAssertTrue(atomIDOnly.hasUpdate)

        // Empty Atom feed must throw so caller can fall back further.
        let emptyAtomXML = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Empty</title></feed>
        """.utf8)
        XCTAssertThrowsError(try UpdateClient.parseAtomFeed(emptyAtomXML, currentVersion: "2.5.1"))

        // 3) GitHub web JSON fallback (`https://github.com/Duke486/PixAP/releases/latest` with Accept: application/json)
        let webJSON = Data("""
        {"id":468755259,"tag_name":"v2.2.1","update_url":"/Duke486/PixAP/releases/tag/v2.2.1"}
        """.utf8)
        let webInfoUpToDate = try UpdateClient.parseWebLatestJSONPayload(webJSON, finalURL: nil, currentVersion: "2.5.1")
        XCTAssertEqual(webInfoUpToDate.tagName, "v2.2.1")
        XCTAssertEqual(webInfoUpToDate.version, "2.2.1")
        XCTAssertEqual(webInfoUpToDate.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.2.1")
        XCTAssertFalse(webInfoUpToDate.hasUpdate)

        let webInfoHasUpdate = try UpdateClient.parseWebLatestJSONPayload(
            webJSON,
            finalURL: URL(string: "https://github.com/Duke486/PixAP/releases/tag/v2.2.1"),
            currentVersion: "2.0.0"
        )
        XCTAssertTrue(webInfoHasUpdate.hasUpdate)

        // 4) Redirect URL fallback (`302 Location` / final URL `.../releases/tag/<tag>`)
        let redirectURL = URL(string: "https://github.com/Duke486/PixAP/releases/tag/v2.2.1")!
        let redirectUpToDate = try UpdateClient.parseReleaseRedirectURL(redirectURL, currentVersion: "2.5.1")
        XCTAssertEqual(redirectUpToDate.tagName, "v2.2.1")
        XCTAssertEqual(redirectUpToDate.version, "2.2.1")
        XCTAssertEqual(redirectUpToDate.htmlURL, "https://github.com/Duke486/PixAP/releases/tag/v2.2.1")
        XCTAssertFalse(redirectUpToDate.hasUpdate)

        let redirectHasUpdate = try UpdateClient.parseReleaseRedirectURL(redirectURL, currentVersion: "2.1.9")
        XCTAssertTrue(redirectHasUpdate.hasUpdate)

        let invalidRedirectURL = URL(string: "https://github.com/Duke486/PixAP/releases")!
        XCTAssertThrowsError(try UpdateClient.parseReleaseRedirectURL(invalidRedirectURL, currentVersion: "2.5.1"))
    }

    func testAnonymousUsageCountingSettingPeriodBucketsAndEndpointRouting() async throws {
        // 1) Setting defaults to true, persists, and survives full backup export/import.
        let suiteName = "pixap.test.anon.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertTrue(store.anonymousUsageCountingEnabled)
        XCTAssertNil(store.lastAnonymousCountDay)
        XCTAssertNil(store.lastAnonymousCountWeek)
        XCTAssertNil(store.lastAnonymousCountMonth)

        store.anonymousUsageCountingEnabled = false
        XCTAssertFalse(store.anonymousUsageCountingEnabled)
        let exportedOff = try store.exportFullBackupJSON()

        let suiteName2 = "pixap.test.anon.import.\(UUID().uuidString)"
        let defaults2 = UserDefaults(suiteName: suiteName2)!
        defer { defaults2.removePersistentDomain(forName: suiteName2) }
        let importedStore = AppSettingsStore(defaults: defaults2, appGroupDefaults: defaults2, isDemoMode: false)
        XCTAssertTrue(importedStore.anonymousUsageCountingEnabled)
        try importedStore.importFullBackupJSON(exportedOff)
        XCTAssertFalse(importedStore.anonymousUsageCountingEnabled)

        // 2) UTC day / ISO week / month period marker state transitions.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let sundayDec6 = utc.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 23, minute: 30))!
        let mondayDec7 = utc.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 0, minute: 5))!
        let tuesdayDec8 = utc.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12, minute: 0))!
        let fridayJan1 = utc.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 1, minute: 0))!

        let first = UpdateClient.pendingAnonymousPeriods(lastDay: nil, lastWeek: nil, lastMonth: nil, now: sundayDec6)
        XCTAssertEqual(first.periods, AnonymousActivePeriod([.day, .week, .month]))
        XCTAssertEqual(first.periods.queryValue, "dwm")
        XCTAssertEqual(first.bucket.dayKey, "2026-12-06")
        XCTAssertEqual(first.bucket.weekKey, "2026-W49")
        XCTAssertEqual(first.bucket.monthKey, "2026-12")
        store.recordAnonymousCountBucket(first.bucket)

        // Same UTC day: zero period flags.
        let sameDay = UpdateClient.pendingAnonymousPeriods(
            lastDay: store.lastAnonymousCountDay,
            lastWeek: store.lastAnonymousCountWeek,
            lastMonth: store.lastAnonymousCountMonth,
            now: sundayDec6.addingTimeInterval(600)
        )
        XCTAssertTrue(sameDay.periods.isEmpty)
        XCTAssertNil(sameDay.periods.queryValue)

        // Monday crosses into a new ISO week within the same month: "dw".
        let nextWeek = UpdateClient.pendingAnonymousPeriods(
            lastDay: store.lastAnonymousCountDay,
            lastWeek: store.lastAnonymousCountWeek,
            lastMonth: store.lastAnonymousCountMonth,
            now: mondayDec7
        )
        XCTAssertEqual(nextWeek.periods, AnonymousActivePeriod([.day, .week]))
        XCTAssertEqual(nextWeek.periods.queryValue, "dw")
        XCTAssertEqual(nextWeek.bucket.weekKey, "2026-W50")
        store.recordAnonymousCountBucket(nextWeek.bucket)

        // Tuesday in the same week & month: "d" only.
        let nextDayOnly = UpdateClient.pendingAnonymousPeriods(
            lastDay: store.lastAnonymousCountDay,
            lastWeek: store.lastAnonymousCountWeek,
            lastMonth: store.lastAnonymousCountMonth,
            now: tuesdayDec8
        )
        XCTAssertEqual(nextDayOnly.periods, AnonymousActivePeriod([.day]))
        XCTAssertEqual(nextDayOnly.periods.queryValue, "d")
        store.recordAnonymousCountBucket(nextDayOnly.bucket)

        // New year Friday Jan 1, 2027 (ISO week 2026-W53, new month 2027-01): "dwm".
        let newYear = UpdateClient.pendingAnonymousPeriods(
            lastDay: store.lastAnonymousCountDay,
            lastWeek: store.lastAnonymousCountWeek,
            lastMonth: store.lastAnonymousCountMonth,
            now: fridayJan1
        )
        XCTAssertEqual(newYear.periods, AnonymousActivePeriod([.day, .week, .month]))
        XCTAssertEqual(newYear.periods.queryValue, "dwm")
        XCTAssertEqual(newYear.bucket.monthKey, "2027-01")

        // 3) Request construction carries zero IDs and omits If-None-Match on first-of-period checks.
        let mockEndpoint = URL(string: "https://update.example.invalid/latest.json")!
        let reqWithFlag = UpdateClient.buildAnonymousUpdateRequest(
            endpoint: mockEndpoint,
            pendingPeriod: [.day, .week],
            etag: "\"v2.3.4\""
        )
        XCTAssertEqual(reqWithFlag.url?.absoluteString, "https://update.example.invalid/latest.json?f=dw")
        XCTAssertEqual(reqWithFlag.value(forHTTPHeaderField: "User-Agent"), "PixAP")
        XCTAssertEqual(reqWithFlag.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertNil(reqWithFlag.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(reqWithFlag.allHTTPHeaderFields?.count, 2)

        let reqNoFlag = UpdateClient.buildAnonymousUpdateRequest(
            endpoint: mockEndpoint,
            pendingPeriod: [],
            etag: "\"v2.3.4\""
        )
        XCTAssertEqual(reqNoFlag.url?.absoluteString, "https://update.example.invalid/latest.json")
        XCTAssertEqual(reqNoFlag.value(forHTTPHeaderField: "If-None-Match"), "\"v2.3.4\"")

        // 4) End-to-end routing via mock URLProtocol: enabled hits anonymous endpoint, disabled skips it, failure falls back cleanly.
        final class MockUpdateProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var requestedURLs: [String] = []
            nonisolated(unsafe) static var anonymousShouldFail = false

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url!
                Self.requestedURLs.append(url.absoluteString)
                let payload = Data("""
                {"tag_name":"v2.4.0","html_url":"https://github.com/Duke486/PixAP/releases/tag/v2.4.0","body":"Notes"}
                """.utf8)
                if url.host == "update.example.invalid" && Self.anonymousShouldFail {
                    let resp = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)!
                    client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: Data())
                    client?.urlProtocolDidFinishLoading(self)
                    return
                }
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: payload)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockUpdateProtocol.self]
        let mockSession = URLSession(configuration: config)

        // 4a) Enabled -> uses anonymous endpoint with `?f=dwm`.
        MockUpdateProtocol.requestedURLs = []
        MockUpdateProtocol.anonymousShouldFail = false
        let enabledOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.3.4",
            allowAnonymousCounting: true,
            pendingPeriod: [.day, .week, .month],
            anonymousEndpointOverride: mockEndpoint,
            platform: .ios,
            session: mockSession
        )
        XCTAssertTrue(enabledOutcome.countedViaAnonymousEndpoint)
        XCTAssertEqual(enabledOutcome.info.version, "2.4.0")
        XCTAssertEqual(MockUpdateProtocol.requestedURLs, ["https://update.example.invalid/latest.json?f=dwm"])

        // 4b) Disabled -> never touches anonymous endpoint; falls straight to GitHub API.
        MockUpdateProtocol.requestedURLs = []
        let disabledOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.3.4",
            allowAnonymousCounting: false,
            pendingPeriod: [.day, .week, .month],
            anonymousEndpointOverride: mockEndpoint,
            platform: .ios,
            session: mockSession
        )
        XCTAssertFalse(disabledOutcome.countedViaAnonymousEndpoint)
        XCTAssertEqual(MockUpdateProtocol.requestedURLs, [UpdateClient.latestReleaseAPI.absoluteString])

        // 4c) Anonymous endpoint fails -> falls back to GitHub API with countedViaAnonymousEndpoint == false.
        MockUpdateProtocol.requestedURLs = []
        MockUpdateProtocol.anonymousShouldFail = true
        let fallbackOutcome = try await UpdateClient.checkWithOutcome(
            currentVersion: "2.3.4",
            allowAnonymousCounting: true,
            pendingPeriod: [.day],
            anonymousEndpointOverride: mockEndpoint,
            platform: .ios,
            session: mockSession
        )
        XCTAssertFalse(fallbackOutcome.countedViaAnonymousEndpoint)
        XCTAssertEqual(MockUpdateProtocol.requestedURLs, [
            "https://update.example.invalid/latest.json?f=d",
            UpdateClient.latestReleaseAPI.absoluteString,
        ])

        // 4d) Debug ping hits `?debug=1` directly without GitHub fallback.
        MockUpdateProtocol.requestedURLs = []
        MockUpdateProtocol.anonymousShouldFail = false
        let debugInfo = try await UpdateClient.checkAnonymousDebugPing(
            currentVersion: "2.3.4",
            anonymousEndpointOverride: mockEndpoint,
            session: mockSession
        )
        XCTAssertEqual(debugInfo.version, "2.4.0")
        XCTAssertEqual(MockUpdateProtocol.requestedURLs, ["https://update.example.invalid/latest.json?debug=1"])

        MockUpdateProtocol.requestedURLs = []
        MockUpdateProtocol.anonymousShouldFail = true
        do {
            _ = try await UpdateClient.checkAnonymousDebugPing(
                currentVersion: "2.3.4",
                anonymousEndpointOverride: mockEndpoint,
                session: mockSession
            )
            XCTFail("Expected debug ping to throw instead of falling back to GitHub")
        } catch {
            XCTAssertEqual(MockUpdateProtocol.requestedURLs, ["https://update.example.invalid/latest.json?debug=1"])
        }
    }

    func testBrowsingStatsRecordingDedupAccountIsolationAndNoiseFiltering() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!

        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false)
        let store = BrowsingStatsStore(locations: locations)
        defer { store.close() }

        let acctA = BrowsingStatsAccountScope.key(forUserId: "100")
        let acctB = BrowsingStatsAccountScope.key(forUserId: "200")
        let guest = BrowsingStatsAccountScope.key(forUserId: nil)
        XCTAssertEqual(guest, "guest")

        let t0 = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 23, minute: 45))!
        let t10Min = t0.addingTimeInterval(10 * 60)
        let t40Min = t0.addingTimeInterval(40 * 60) // Next day 00:25!

        let recorded1 = try store.recordView(
            accountKey: acctA,
            contentType: .illust,
            workId: 5001,
            authorId: 10,
            authorName: "ArtistA",
            authorAvatarUrl: "",
            isR18: false,
            isAI: false,
            pageCount: 1,
            textLength: 0,
            tags: [
                StatsTagInput(name: "青空", translatedName: "晴空"),
                StatsTagInput(name: "10000users入り", translatedName: nil),
                StatsTagInput(name: "5000Users入り", translatedName: nil),
            ],
            viewedAt: t0,
            calendar: cal
        )
        XCTAssertTrue(recorded1)

        // Same work within 30 minutes is deduplicated.
        let recordedDup = try store.recordView(
            accountKey: acctA,
            contentType: .illust,
            workId: 5001,
            authorId: 10,
            authorName: "ArtistA",
            authorAvatarUrl: "",
            isR18: false,
            isAI: false,
            pageCount: 1,
            textLength: 0,
            tags: [StatsTagInput(name: "青空", translatedName: "晴空")],
            viewedAt: t10Min,
            calendar: cal
        )
        XCTAssertFalse(recordedDup)

        // After 30 minutes it records again (and increments totalViews while keeping uniqueWorks = 1).
        let recordedLater = try store.recordView(
            accountKey: acctA,
            contentType: .illust,
            workId: 5001,
            authorId: 10,
            authorName: "ArtistA",
            authorAvatarUrl: "",
            isR18: false,
            isAI: false,
            pageCount: 1,
            textLength: 0,
            tags: [StatsTagInput(name: "青空", translatedName: "晴空")],
            viewedAt: t40Min,
            calendar: cal
        )
        XCTAssertTrue(recordedLater)

        // Record an R-18 event for acctA and an ordinary event for acctB.
        _ = try store.recordView(
            accountKey: acctA,
            contentType: .manga,
            workId: 5002,
            authorId: 11,
            authorName: "ArtistR",
            authorAvatarUrl: "",
            isR18: true,
            isAI: true,
            pageCount: 6,
            textLength: 0,
            tags: [
                StatsTagInput(name: "R-18", translatedName: "R-18"),
                StatsTagInput(name: "SecretTag", translatedName: "SecretTag"),
            ],
            viewedAt: t40Min,
            calendar: cal
        )
        _ = try store.recordView(
            accountKey: acctB,
            contentType: .novel,
            workId: 9001,
            authorId: 22,
            authorName: "NovelistB",
            authorAvatarUrl: "",
            isR18: false,
            isAI: false,
            pageCount: 1,
            textLength: 12_500,
            tags: [StatsTagInput(name: "森林", translatedName: "森林")],
            viewedAt: t0,
            calendar: cal
        )

        // Cross-midnight session: 23:45 -> 00:20 (35 minutes = 900s in hour 23 + 1200s in hour 0 next day).
        try store.recordUsageSession(
            accountKey: acctA,
            startedAt: t0,
            endedAt: t0.addingTimeInterval(35 * 60),
            calendar: cal
        )

        let snapHidden = try store.buildSnapshot(accountKey: acctA, scope: .month, anchorDate: t0, hideR18: true, calendar: cal)
        XCTAssertEqual(snapHidden.totalUniqueWorks, 1)
        XCTAssertEqual(snapHidden.totalViews, 2)
        XCTAssertEqual(snapHidden.totalUsageSeconds, 2100)
        XCTAssertEqual(snapHidden.activeDays, 2)
        XCTAssertEqual(snapHidden.longestStreakDays, 2)
        XCTAssertEqual(snapHidden.hourlyActivity[23].usageSeconds, 900)
        XCTAssertEqual(snapHidden.hourlyActivity[0].usageSeconds, 1200)
        XCTAssertEqual(snapHidden.topTags.map(\.name), ["青空"]) // users入り filtered out, R-18 hidden!

        let snapShown = try store.buildSnapshot(accountKey: acctA, scope: .month, anchorDate: t0, hideR18: false, calendar: cal)
        XCTAssertEqual(snapShown.totalUniqueWorks, 2)
        XCTAssertEqual(snapShown.totalViews, 3)
        XCTAssertEqual(snapShown.aiBreakdown.aiCount, 1)
        XCTAssertEqual(snapShown.aiBreakdown.handDrawnCount, 2)
        XCTAssertTrue(snapShown.topTags.contains { $0.name == "SecretTag" })

        // Custom hidden tag hides only for acctA
        try store.hideTag(accountKey: acctA, tagName: "青空")
        let snapAfterHide = try store.buildSnapshot(accountKey: acctA, scope: .month, anchorDate: t0, hideR18: true, calendar: cal)
        XCTAssertTrue(snapAfterHide.topTags.isEmpty)
        try store.unhideTag(accountKey: acctA, tagName: "青空")
        let snapAfterRestore = try store.buildSnapshot(accountKey: acctA, scope: .month, anchorDate: t0, hideR18: true, calendar: cal)
        XCTAssertEqual(snapAfterRestore.topTags.map(\.name), ["青空"])

        // Per-account isolation & selective clear
        let snapB = try store.buildSnapshot(accountKey: acctB, scope: .month, anchorDate: t0, hideR18: true, calendar: cal)
        XCTAssertEqual(snapB.contentBreakdown.novelCount, 1)
        XCTAssertEqual(snapB.contentBreakdown.novelWordsRead, 12_500)

        try store.clearAccount(acctA)
        XCTAssertFalse(try store.hasAnyData(accountKey: acctA))
        XCTAssertTrue(try store.hasAnyData(accountKey: acctB))

        try store.clearAll()
        XCTAssertFalse(try store.hasAnyData(accountKey: acctB))
    }

    func testBrowsingStatsMonthlyEvolutionExportAndIdempotentImport() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false)
        let store = BrowsingStatsStore(locations: locations)
        defer { store.close() }

        let acct = BrowsingStatsAccountScope.key(forUserId: "777")
        let mar = cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 22, minute: 0))!
        let jul = cal.date(from: DateComponents(year: 2026, month: 7, day: 10, hour: 22, minute: 0))!
        let nov = cal.date(from: DateComponents(year: 2026, month: 11, day: 10, hour: 23, minute: 0))!

        for (idx, pair) in [(mar, "桜"), (jul, "海辺"), (nov, "星空")].enumerated() {
            _ = try store.recordView(
                accountKey: acct,
                contentType: idx == 1 ? .ugoira : .illust,
                workId: 8000 + idx,
                authorId: 50,
                authorName: "Painter",
                authorAvatarUrl: "",
                isR18: false,
                isAI: false,
                pageCount: 1,
                textLength: 0,
                tags: [StatsTagInput(name: pair.1, translatedName: pair.1)],
                viewedAt: pair.0,
                calendar: cal
            )
            try store.recordUsageSession(accountKey: acct, startedAt: pair.0, endedAt: pair.0.addingTimeInterval(600), calendar: cal)
        }

        let yearSnap = try store.buildSnapshot(accountKey: acct, scope: .year, anchorDate: nov, hideR18: true, calendar: cal)
        XCTAssertEqual(yearSnap.monthlyTopTags.map(\.topTagName), ["桜", "海辺", "星空"])
        XCTAssertEqual(yearSnap.chronotype, .nightOwl)
        XCTAssertEqual(yearSnap.contentBreakdown.ugoiraCount, 1)

        let exported = try store.exportJSON()
        // Importing twice must stay strictly idempotent.
        try store.importJSON(exported)
        try store.importJSON(exported)
        let afterDupImport = try store.buildSnapshot(accountKey: acct, scope: .year, anchorDate: nov, hideR18: true, calendar: cal)
        XCTAssertEqual(afterDupImport.totalViews, 3)
        XCTAssertEqual(afterDupImport.totalUsageSeconds, 1800)

        // Clear then import into empty DB restores everything cleanly.
        try store.clearAll()
        XCTAssertFalse(try store.hasAnyData(accountKey: acct))
        try store.importJSON(exported)
        let restored = try store.buildSnapshot(accountKey: acct, scope: .year, anchorDate: nov, hideR18: true, calendar: cal)
        XCTAssertEqual(restored.totalViews, 3)
        XCTAssertEqual(restored.monthlyTopTags.map(\.topTagName), ["桜", "海辺", "星空"])
    }

    func testExtensiblePerStepOOBEUpgradeMigration() {
        // 1) Fresh install: all OOBE steps pending, stats disabled by default, hideR18 enabled by default.
        let fresh = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        XCTAssertFalse(fresh.browsingStatsEnabled)
        XCTAssertTrue(fresh.browsingStatsHideR18)
        XCTAssertEqual(fresh.pendingOOBESteps, [.language, .network, .browsingStats])

        // 2) Legacy upgrade user (`guide_enable == false`, no `oobe_completed_steps` yet):
        //    both the upgraded `network_v2` step and `browsingStats` step must be pending in order!
        testDefaults.set(false, forKey: "pixap.guide_enable")
        testDefaults.removeObject(forKey: "pixap.oobe_completed_steps")
        XCTAssertEqual(fresh.completedOOBESteps, Set([.language]))
        XCTAssertEqual(fresh.pendingOOBESteps, [.network, .browsingStats])

        // 2b) v2.3.2 upgrade user who completed legacy `["language", "network", "browsing_stats"]`:
        //     only the upgraded `network_v2` step should be pending!
        testDefaults.set(["language", "network", "browsing_stats"], forKey: "pixap.oobe_completed_steps")
        XCTAssertEqual(fresh.completedOOBESteps, Set([.language, .browsingStats]))
        XCTAssertEqual(fresh.pendingOOBESteps, [.network])

        // 2c) v2.3.2 upgrade user who completed legacy `["language", "network"]` without stats:
        //     both `network_v2` and `browsingStats` must be pending in exact order!
        testDefaults.set(["language", "network"], forKey: "pixap.oobe_completed_steps")
        XCTAssertEqual(fresh.completedOOBESteps, Set([.language]))
        XCTAssertEqual(fresh.pendingOOBESteps, [.network, .browsingStats])

        // 3) Completing the missing steps marks all steps complete (persisting `network_v2`).
        fresh.markOOBEStepsCompleted([.network, .browsingStats])
        XCTAssertTrue(fresh.pendingOOBESteps.isEmpty)
        XCTAssertTrue(fresh.guideCompleted)
        XCTAssertEqual(
            testDefaults.stringArray(forKey: "pixap.oobe_completed_steps"),
            ["language", "network_v2", "browsing_stats"]
        )

        // 4) Debug "forget stats OOBE" removes only `.browsingStats` while keeping language & network completed.
        fresh.forgetOOBEStep(.browsingStats)
        XCTAssertEqual(fresh.completedOOBESteps, Set([.language, .network]))
        XCTAssertEqual(fresh.pendingOOBESteps, [.browsingStats])

        // 5) DemoMode activates demo stats in `pixap.demo.*` without modifying real `flutter.*`.
        AppSettingsStore.setDemoModeEnabled(true, defaults: testDefaults)
        let demo = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: true)
        XCTAssertTrue(demo.browsingStatsEnabled)
        XCTAssertFalse(fresh.browsingStatsEnabled)

        // 6) Debug mock stats toggle switches display store cleanly without touching real store.
        let runtime = PixAPRuntime(
            demoModeOverride: false,
            defaults: testDefaults,
            documentsDirectory: tempRoot.appendingPathComponent("mock_docs"),
            appGroupDirectory: tempRoot.appendingPathComponent("mock_group"),
            cachesDirectory: tempRoot.appendingPathComponent("mock_caches"),
            credentialVault: InMemoryAccountCredentialVault()
        )
        defer { runtime.closeAllDatabases() }
        XCTAssertFalse(runtime.settings.debugMockBrowsingStatsEnabled)
        XCTAssertTrue(runtime.activeStatsDisplayStore === runtime.browsingStatsStore)
        runtime.settings.debugMockBrowsingStatsEnabled = true
        XCTAssertTrue(runtime.activeStatsDisplayStore === runtime.mockBrowsingStatsStore)
        runtime.mockBrowsingStatsStore.seedDemoStatsIfNeeded(targetAccountKey: "user:999")
        XCTAssertTrue((try? runtime.mockBrowsingStatsStore.hasAnyData(accountKey: "user:999")) == true)
        XCTAssertFalse((try? runtime.browsingStatsStore.hasAnyData(accountKey: "user:999")) == true)
        runtime.settings.debugMockBrowsingStatsEnabled = false
        XCTAssertTrue(runtime.activeStatsDisplayStore === runtime.browsingStatsStore)
    }

    func testFullBackupMultiModeExportAndAdaptiveImport() throws {
        let locationsA = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("src"), demoMode: false)
        let locationsB = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("dst"), demoMode: false)
        let suiteA = "pixap.test.backup.src.\(UUID().uuidString)"
        let suiteB = "pixap.test.backup.dst.\(UUID().uuidString)"
        let defA = UserDefaults(suiteName: suiteA)!
        let defB = UserDefaults(suiteName: suiteB)!
        defer {
            defA.removePersistentDomain(forName: suiteA)
            defB.removePersistentDomain(forName: suiteB)
        }

        let settingsA = AppSettingsStore(defaults: defA, appGroupDefaults: defA, isDemoMode: false)
        settingsA.browsingStatsEnabled = true
        settingsA.browsingStatsHideR18 = false
        settingsA.bookTagList = ["青空"]
        settingsA.markOOBEStepsCompleted(OOBEStep.allCases)

        let muteA = MuteStore(locations: locationsA)
        let tagsA = TagHistoryStore(locations: locationsA)
        let illustA = IllustHistoryStore(locations: locationsA)
        let novelA = NovelHistoryStore(locations: locationsA)
        let statsA = BrowsingStatsStore(locations: locationsA)
        defer {
            muteA.close(); tagsA.close(); illustA.close(); novelA.close(); statsA.close()
        }

        _ = try illustA.insert(IllustHistoryRecord(illustId: 101, userId: 1, pictureUrl: "https://ex/1.jpg", title: "Ill1", userName: "U1", time: 1000))
        _ = try novelA.insert(NovelHistoryRecord(novelId: 202, userId: 2, pictureUrl: "https://ex/n.jpg", title: "Nov1", userName: "U2", time: 2000))
        _ = try statsA.recordView(
            accountKey: "user:1",
            contentType: .illust,
            workId: 101,
            authorId: 1,
            authorName: "U1",
            authorAvatarUrl: "",
            isR18: false,
            isAI: false,
            pageCount: 1,
            textLength: 0,
            tags: [StatsTagInput(name: "風景", translatedName: "风景")],
            viewedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )

        // 1) Export full backup with ALL 3 optional items included -> import into clean destination.
        let fullWithAll = try settingsA.exportFullBackupJSON(
            muteStore: muteA,
            tagHistoryStore: tagsA,
            illustHistoryStore: illustA,
            novelHistoryStore: novelA,
            browsingStatsStore: statsA,
            options: .init(includeIllustHistory: true, includeNovelHistory: true, includeBrowsingStats: true)
        )

        let settingsB = AppSettingsStore(defaults: defB, appGroupDefaults: defB, isDemoMode: false)
        let muteB = MuteStore(locations: locationsB)
        let tagsB = TagHistoryStore(locations: locationsB)
        let illustB = IllustHistoryStore(locations: locationsB)
        let novelB = NovelHistoryStore(locations: locationsB)
        let statsB = BrowsingStatsStore(locations: locationsB)
        defer {
            muteB.close(); tagsB.close(); illustB.close(); novelB.close(); statsB.close()
        }

        let summaryAll = try settingsB.importFullBackupJSON(
            fullWithAll,
            muteStore: muteB,
            tagHistoryStore: tagsB,
            illustHistoryStore: illustB,
            novelHistoryStore: novelB,
            browsingStatsStore: statsB
        )
        XCTAssertTrue(summaryAll.importedSettings)
        XCTAssertTrue(summaryAll.importedIllustHistory)
        XCTAssertTrue(summaryAll.importedNovelHistory)
        XCTAssertTrue(summaryAll.importedBrowsingStats)
        XCTAssertTrue(settingsB.browsingStatsEnabled)
        XCTAssertFalse(settingsB.browsingStatsHideR18)
        XCTAssertEqual(try illustB.all().map(\.illustId), [101])
        XCTAssertEqual(try novelB.all().map(\.novelId), [202])
        XCTAssertTrue(try statsB.hasAnyData(accountKey: "user:1"))

        // 2) Adaptive import of standalone JSON files directly through `importFullBackupJSON`.
        try illustB.deleteAll()
        try novelB.deleteAll()
        try statsB.clearAll()

        let standaloneStats = try statsA.exportJSON()
        let sumStats = try settingsB.importFullBackupJSON(standaloneStats, browsingStatsStore: statsB)
        XCTAssertTrue(sumStats.importedBrowsingStats)
        XCTAssertFalse(sumStats.importedSettings)
        XCTAssertTrue(try statsB.hasAnyData(accountKey: "user:1"))

        let standaloneIllust = try illustA.exportJSON()
        let sumIllust = try settingsB.importFullBackupJSON(standaloneIllust, illustHistoryStore: illustB)
        XCTAssertTrue(sumIllust.importedIllustHistory)
        XCTAssertEqual(try illustB.all().map(\.illustId), [101])

        let standaloneNovel = try novelA.exportJSON()
        let sumNovel = try settingsB.importFullBackupJSON(standaloneNovel, novelHistoryStore: novelB)
        XCTAssertTrue(sumNovel.importedNovelHistory)
        XCTAssertEqual(try novelB.all().map(\.novelId), [202])
    }

    func testLegacyCompatMigrationAndUnifiedOAuthAPI() throws {
        // 1) Legacy persisted `compat` in both API and OAuth keys -> must migrate to `.standard`
        let suite1 = "com.duke486.pixap.compat.mig1.\(UUID().uuidString)"
        let defaults1 = UserDefaults(suiteName: suite1)!
        defer { defaults1.removePersistentDomain(forName: suite1) }
        defaults1.set("compat", forKey: "flutter.network_mode_app_api_pixiv_net")
        defaults1.set("compat", forKey: "flutter.network_mode_oauth_secure_pixiv_net")

        let s1 = AppSettingsStore(defaults: defaults1, appGroupDefaults: defaults1, isDemoMode: false)
        XCTAssertEqual(s1.networkMode, .standard)
        XCTAssertEqual(s1.oauthNetworkMode, .standard)
        XCTAssertEqual(defaults1.string(forKey: "pixap.network_mode_app_api_pixiv_net"), "standard")
        XCTAssertEqual(defaults1.string(forKey: "pixap.network_mode_oauth_secure_pixiv_net"), "standard")

        // 2) Legacy mismatched API=`ech`, OAuth=`compat` -> must unify both to `.ech`
        let suite2 = "com.duke486.pixap.compat.mig2.\(UUID().uuidString)"
        let defaults2 = UserDefaults(suiteName: suite2)!
        defer { defaults2.removePersistentDomain(forName: suite2) }
        defaults2.set("ech", forKey: "flutter.network_mode_app_api_pixiv_net")
        defaults2.set("compat", forKey: "flutter.network_mode_oauth_secure_pixiv_net")

        let s2 = AppSettingsStore(defaults: defaults2, appGroupDefaults: defaults2, isDemoMode: false)
        XCTAssertEqual(s2.networkMode, .ech)
        XCTAssertEqual(s2.oauthNetworkMode, .ech)
        XCTAssertEqual(defaults2.string(forKey: "pixap.network_mode_oauth_secure_pixiv_net"), "ech")

        // 3) Importing a legacy backup containing `"compat"` normalizes to `.standard`
        var exported = try s2.exportFullBackupJSON()
        var jsonStr = try XCTUnwrap(String(data: exported, encoding: .utf8))
        jsonStr = jsonStr.replacingOccurrences(of: "\"networkMode\" : \"ech\"", with: "\"networkMode\" : \"compat\"")
        jsonStr = jsonStr.replacingOccurrences(of: "\"oauthNetworkMode\" : \"ech\"", with: "\"oauthNetworkMode\" : \"compat\"")
        exported = Data(jsonStr.utf8)

        let summary = try s2.importFullBackupJSON(exported)
        XCTAssertTrue(summary.importedSettings)
        XCTAssertEqual(s2.networkMode, .standard)
        XCTAssertEqual(s2.oauthNetworkMode, .standard)
    }

    func testDemoModeNSFWChangeDoesNotPolluteLiveFlutterKey() {
        // 1) Pre-populated live key must remain untouched when DemoMode mutates nsfwDisplayMode / r18FilterRule
        let live = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        live.nsfwDisplayMode = .show
        XCTAssertEqual(testDefaults.string(forKey: "pixap.nsfw_display_mode"), "show")
        XCTAssertEqual(live.r18FilterRule, .show)

        let demo = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: true)
        demo.nsfwDisplayMode = .replace
        XCTAssertEqual(demo.nsfwDisplayMode, .replace)
        XCTAssertEqual(testDefaults.string(forKey: "pixap.demo.nsfw_display_mode"), "replace")
        XCTAssertEqual(testDefaults.string(forKey: "pixap.nsfw_display_mode"), "show")
        XCTAssertEqual(live.nsfwDisplayMode, .show)

        demo.r18FilterRule = .mask
        XCTAssertEqual(demo.r18FilterRule, .mask)
        XCTAssertEqual(testDefaults.string(forKey: "pixap.demo.nsfw_display_mode"), "mask")
        XCTAssertEqual(testDefaults.string(forKey: "pixap.nsfw_display_mode"), "show")
        XCTAssertEqual(live.r18FilterRule, .show)

        demo.r18FilterRule = .hide
        XCTAssertEqual(testDefaults.string(forKey: "pixap.demo.nsfw_display_mode"), "replace")
        XCTAssertEqual(testDefaults.string(forKey: "pixap.nsfw_display_mode"), "show")
        XCTAssertEqual(live.nsfwDisplayMode, .show)

        // 2) Clean defaults with no live key: DemoMode mutations must not create `pixap.nsfw_display_mode` or `flutter.nsfw_display_mode`
        let freshSuite = "com.duke486.pixap.demo.nsfw.clean.\(UUID().uuidString)"
        let freshDefaults = UserDefaults(suiteName: freshSuite)!
        defer { freshDefaults.removePersistentDomain(forName: freshSuite) }
        let cleanDemo = AppSettingsStore(defaults: freshDefaults, appGroupDefaults: freshDefaults, isDemoMode: true)
        cleanDemo.nsfwDisplayMode = .replace
        cleanDemo.r18FilterRule = .show
        XCTAssertNil(freshDefaults.object(forKey: "pixap.nsfw_display_mode"))
        XCTAssertNil(freshDefaults.object(forKey: "flutter.nsfw_display_mode"))
    }

    func testFullSettingsBackupV1LegacyCompatAndTagHistoryImportAndEmptyArray() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("legacy_backup"), demoMode: false)
        let settings = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        let tagStore = TagHistoryStore(locations: locations)
        let illustStore = IllustHistoryStore(locations: locations)
        let novelStore = NovelHistoryStore(locations: locations)
        defer {
            tagStore.close()
            illustStore.close()
            novelStore.close()
        }

        // 1) Minimal legacy v1 JSON omitting many newer fields must still import cleanly with safe defaults
        let v1JSON = """
        {
          "schemaVersion": 1,
          "languageNum": 3,
          "welcomePageType": "rank",
          "crossCount": 3,
          "themeMode": 2,
          "networkMode": "ech",
          "r18FilterRule": "replace",
          "appLockEnabled": true,
          "bookTagList": ["風景", "青空", "風景"]
        }
        """
        let v1Summary = try settings.importFullBackupJSON(
            Data(v1JSON.utf8),
            canEnableAppLock: { false }
        )
        XCTAssertTrue(v1Summary.importedSettings)
        XCTAssertTrue(v1Summary.skippedAppLockDueToUnsupportedDevice)
        XCTAssertFalse(settings.appLockEnabled)
        XCTAssertEqual(settings.language, .ja)
        XCTAssertEqual(settings.welcomePageType, "rank")
        XCTAssertEqual(settings.crossCount, 3)
        XCTAssertEqual(settings.themeMode, 2)
        XCTAssertEqual(settings.networkMode, .ech)
        XCTAssertEqual(settings.oauthNetworkMode, .ech)
        XCTAssertEqual(settings.r18FilterRule, .replace)
        XCTAssertEqual(settings.bookTagList, ["風景", "青空"])
        XCTAssertTrue(settings.swipeChangeArtwork)
        XCTAssertEqual(settings.novelFontSize, 16.0, accuracy: 0.001)

        // 2) Legacy `ExportTagHistoryPayload` restores BOTH `bookTags` and `tagHisotry` into `tagHistoryStore`
        let legacyTagPayload = ExportTagHistoryPayload(
            tagHisotry: [
                TagHistoryRecord(name: "星空", translatedName: "starry sky", type: 0),
                TagHistoryRecord(name: "夕焼け", translatedName: "sunset", type: 1),
            ],
            bookTags: ["海辺", "青空"]
        )
        let legacyTagData = try JSONEncoder().encode(legacyTagPayload)
        let legacyTagSummary = try settings.importFullBackupJSON(legacyTagData, tagHistoryStore: tagStore)
        XCTAssertTrue(legacyTagSummary.importedLegacyTagsOnly)
        XCTAssertEqual(try tagStore.all(type: 0).map(\.name), ["星空"])
        XCTAssertEqual(try tagStore.all(type: 1).map(\.name), ["夕焼け"])
        XCTAssertEqual(settings.bookTagList, ["風景", "青空", "海辺"])

        // 3) Empty history export array `[]` must be accepted without throwing 422
        let emptySummary = try settings.importFullBackupJSON(
            Data("[]".utf8),
            illustHistoryStore: illustStore,
            novelHistoryStore: novelStore
        )
        XCTAssertEqual(emptySummary, AppSettingsStore.FullBackupImportSummary())

        // Unrecognized JSON object without core settings keys still throws 422
        XCTAssertThrowsError(try settings.importFullBackupJSON(Data(#"{"unrelated": 123}"#.utf8))) { error in
            XCTAssertEqual((error as NSError).code, 422)
        }
    }

    func testMuteStoreImportMergesWithoutOverwritingLocalIds() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("mute_merge"), demoMode: false)
        let mute = MuteStore(locations: locations)
        defer { mute.close() }

        // Local records occupy auto-increment id = 1 in each of the 4 mute tables
        let localTag = try mute.addBanTag(name: "local_tag", translateName: "本地标签")
        let localIllust = try mute.addBanIllust(illustId: "10001", name: "Local Illust")
        let localUser = try mute.addBanUser(userId: "20001", name: "Local User")
        let localComment = try mute.addBanComment(commentId: "30001", name: "Local Comment")
        XCTAssertEqual(localTag.id, 1)
        XCTAssertEqual(localIllust.id, 1)
        XCTAssertEqual(localUser.id, 1)
        XCTAssertEqual(localComment.id, 1)

        // Backup also carries id = 1 in every table, but with distinct business keys
        let backupPayload = MuteExportPayload(
            banillustid: [BanIllustRecord(id: 1, illustId: "99999", name: "Backup Illust")],
            banuserid: [BanUserRecord(id: 1, userId: "88888", name: "Backup User")],
            bantag: [BanTagRecord(id: 1, name: "backup_tag", translateName: "备份标签")],
            bancomment: [BanCommentRecord(id: 1, commentId: "77777", name: "Backup Comment")]
        )
        let backupData = try JSONEncoder().encode(backupPayload)

        try mute.importJSON(backupData)
        // Re-importing the same backup must remain idempotent without creating duplicates
        try mute.importJSON(backupData)
        try mute.reload()

        XCTAssertEqual(mute.banTags.count, 2)
        XCTAssertEqual(Set(mute.banTags.map(\.name)), ["local_tag", "backup_tag"])
        XCTAssertEqual(mute.banIllusts.count, 2)
        XCTAssertEqual(Set(mute.banIllusts.map(\.illustId)), ["10001", "99999"])
        XCTAssertEqual(mute.banUsers.count, 2)
        XCTAssertEqual(Set(mute.banUsers.map(\.userId)), ["20001", "88888"])
        XCTAssertEqual(mute.banComments.count, 2)
        XCTAssertEqual(Set(mute.banComments.map(\.commentId)), ["30001", "77777"])
    }

    func testIllustHistoryNSFWFieldsAndIllustIDSearchEscaping() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("hist_nsfw"), demoMode: false)
        let store = IllustHistoryStore(locations: locations)

        _ = try store.insert(IllustHistoryRecord(
            illustId: 98765432,
            userId: 101,
            pictureUrl: "https://i.pximg.net/98765432.jpg",
            title: "100%_pure\\art",
            userName: "Painter_A",
            time: 3000,
            xRestrict: 1,
            illustAIType: 2,
            sanityLevel: 6
        ))
        _ = try store.insert(IllustHistoryRecord(
            illustId: 11223344,
            userId: 102,
            pictureUrl: "https://i.pximg.net/11223344.jpg",
            title: "1000Xpureart",
            userName: "PainterBA",
            time: 2000,
            xRestrict: 2,
            illustAIType: 1,
            sanityLevel: 4
        ))
        _ = try store.insert(IllustHistoryRecord(
            illustId: 55667788,
            userId: 103,
            pictureUrl: "https://i.pximg.net/55667788.jpg",
            title: "Regular Landscape",
            userName: "NormalUser",
            time: 1000,
            xRestrict: 0,
            illustAIType: 0,
            sanityLevel: 2
        ))
        store.close()

        // Reopen from SQLite to verify persistence round-trip of NSFW & AI columns
        let reopened = IllustHistoryStore(locations: locations)
        defer { reopened.close() }
        let loaded = try reopened.all()
        XCTAssertEqual(loaded.count, 3)
        XCTAssertEqual(loaded[0].illustId, 98765432)
        XCTAssertEqual(loaded[0].xRestrict, 1)
        XCTAssertEqual(loaded[0].illustAIType, 2)
        XCTAssertEqual(loaded[0].sanityLevel, 6)
        XCTAssertEqual(loaded[1].illustId, 11223344)
        XCTAssertEqual(loaded[1].xRestrict, 2)
        XCTAssertEqual(loaded[1].illustAIType, 1)
        XCTAssertEqual(loaded[1].sanityLevel, 4)

        // JSON export/import round-trip preserves NSFW/AI metadata
        let exported = try reopened.exportJSON()
        try reopened.deleteAll()
        try reopened.importJSON(exported)
        let afterRoundTrip = try reopened.all()
        XCTAssertEqual(afterRoundTrip.first?.xRestrict, 1)
        XCTAssertEqual(afterRoundTrip.first?.illustAIType, 2)
        XCTAssertEqual(afterRoundTrip.first?.sanityLevel, 6)

        // Search matches `illust_id` (exact and partial)
        XCTAssertEqual(try reopened.search("98765432").map(\.illustId), [98765432])
        XCTAssertEqual(try reopened.search("556677").map(\.illustId), [55667788])

        // LIKE wildcards `%`, `_`, and `\` must be escaped literally
        XCTAssertEqual(try reopened.search("100%").map(\.illustId), [98765432])
        XCTAssertEqual(try reopened.search("Painter_").map(\.illustId), [98765432])
        XCTAssertEqual(try reopened.search("\\art").map(\.illustId), [98765432])
        XCTAssertEqual(try reopened.search("%").map(\.illustId), [98765432])
        XCTAssertEqual(try reopened.search("_").map(\.illustId), [98765432])
    }

    func testBrowsingStatsGregorianCalendarAndDSTRollbackAndSQLAggregation() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("stats_reg"), demoMode: false)
        let store = BrowsingStatsStore(locations: locations)
        defer { store.close() }

        // 1) Non-Gregorian calendars (Buddhist 2569 & Japanese Reiwa 8) normalize to Gregorian keys without hanging
        var gregUTC = Calendar(identifier: .gregorian)
        gregUTC.timeZone = TimeZone(secondsFromGMT: 0)!
        let refDate = gregUTC.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 5, minute: 30))! // 14:30 +09:00

        var buddhistCal = Calendar(identifier: .buddhist)
        buddhistCal.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!
        var japaneseCal = Calendar(identifier: .japanese)
        japaneseCal.timeZone = TimeZone(secondsFromGMT: 9 * 3600)!

        let buddhistKeys = BrowsingStatsStore.localDateKeys(for: refDate, calendar: buddhistCal)
        XCTAssertEqual(buddhistKeys.day, "2026-06-15")
        XCTAssertEqual(buddhistKeys.month, "2026-06")
        XCTAssertEqual(buddhistKeys.hour, 14)

        let japaneseKeys = BrowsingStatsStore.localDateKeys(for: refDate, calendar: japaneseCal)
        XCTAssertEqual(japaneseKeys.day, "2026-06-15")
        XCTAssertEqual(japaneseKeys.month, "2026-06")

        // Even if legacy corrupted non-Gregorian year keys (0008..2569) exist in DB, `.all` scope stays bounded & fast
        let acctNonGreg = "user:nongreg"
        let corruptPayload = BrowsingStatsExportPayload(
            events: [
                StatsViewEventRecord(
                    accountKey: acctNonGreg,
                    contentType: .illust,
                    workId: 1,
                    authorId: 1,
                    authorName: "Old",
                    authorAvatarUrl: "",
                    isR18: false,
                    isAI: false,
                    pageCount: 1,
                    textLength: 0,
                    viewedAtMs: 1_700_000_000_000,
                    localDay: "0008-01-01",
                    localMonth: "0008-01",
                    localHour: 10,
                    tags: [StatsTagInput(name: "OldTag", translatedName: nil)]
                ),
                StatsViewEventRecord(
                    accountKey: acctNonGreg,
                    contentType: .illust,
                    workId: 2,
                    authorId: 1,
                    authorName: "Future",
                    authorAvatarUrl: "",
                    isR18: false,
                    isAI: false,
                    pageCount: 1,
                    textLength: 0,
                    viewedAtMs: 1_781_501_400_000,
                    localDay: "2569-06-15",
                    localMonth: "2569-06",
                    localHour: 14,
                    tags: [StatsTagInput(name: "NewTag", translatedName: nil)]
                ),
            ],
            sessions: [],
            hiddenTags: []
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try store.importJSON(try enc.encode(corruptPayload))
        let nonGregSnap = try store.buildSnapshot(
            accountKey: acctNonGreg,
            scope: .all,
            anchorDate: refDate,
            hideR18: true,
            calendar: buddhistCal
        )
        XCTAssertLessThanOrEqual(nonGregSnap.trendPoints.count, 24)
        XCTAssertEqual(nonGregSnap.totalViews, 2)

        // 2) DST fall-back repeated hour (America/New_York: 2026-11-01 02:00 EDT -> 01:00 EST) must NOT drop duration
        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // 00:30 EDT (04:30Z) -> 02:30 EST (07:30Z) spans 3 real hours = 10,800s across the repeated 01:00 hour
        let dstStart = gregUTC.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 4, minute: 30))!
        let dstEnd = gregUTC.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 7, minute: 30))!
        let dstSegments = BrowsingStatsStore.splitSessionByHour(
            accountKey: "user:dst",
            startedAt: dstStart,
            endedAt: dstEnd,
            calendar: nyCal
        )
        let dstTotalSec = dstSegments.reduce(0) { $0 + $1.durationSec }
        XCTAssertEqual(dstTotalSec, 10_800, "DST fall-back session must preserve full 10,800s without early termination")

        // Also test starting inside first 1 AM (01:20 EDT = 05:20Z) and ending inside second 1 AM (01:40 EST = 06:40Z) = 4,800s
        let innerStart = gregUTC.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 5, minute: 20))!
        let innerEnd = gregUTC.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 6, minute: 40))!
        let innerSegments = BrowsingStatsStore.splitSessionByHour(
            accountKey: "user:dst",
            startedAt: innerStart,
            endedAt: innerEnd,
            calendar: nyCal
        )
        XCTAssertEqual(innerSegments.reduce(0) { $0 + $1.durationSec }, 4_800)

        try store.recordUsageSession(accountKey: "user:dst", startedAt: dstStart, endedAt: dstEnd, calendar: nyCal)
        let dstSnap = try store.buildSnapshot(
            accountKey: "user:dst",
            scope: .month,
            anchorDate: dstStart,
            hideR18: true,
            calendar: nyCal
        )
        XCTAssertEqual(dstSnap.totalUsageSeconds, 10_800)

        // 3) SQL `GROUP BY LOWER(tag_name)` & monthly `GROUP BY local_month, LOWER(tag_name)` tag aggregation accuracy
        let acctAgg = "user:sqlagg"
        let apr1 = gregUTC.date(from: DateComponents(year: 2026, month: 4, day: 2, hour: 12, minute: 0))!
        let apr2 = gregUTC.date(from: DateComponents(year: 2026, month: 4, day: 3, hour: 12, minute: 0))!
        let apr3 = gregUTC.date(from: DateComponents(year: 2026, month: 4, day: 4, hour: 12, minute: 0))!
        let may1 = gregUTC.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: 12, minute: 0))!
        let may2 = gregUTC.date(from: DateComponents(year: 2026, month: 5, day: 3, hour: 12, minute: 0))!

        // Case-insensitive tag variants in April (StarrySky x3, Sakura x1, noise + hidden + R18)
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 101, authorId: 1, authorName: "A", authorAvatarUrl: "",
            isR18: false, isAI: false, pageCount: 1, textLength: 0,
            tags: [
                StatsTagInput(name: "StarrySky", translatedName: nil),
                StatsTagInput(name: "10000users入り", translatedName: nil),
                StatsTagInput(name: "MutedTag", translatedName: nil),
            ],
            viewedAt: apr1, calendar: gregUTC
        )
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 102, authorId: 1, authorName: "A", authorAvatarUrl: "",
            isR18: false, isAI: false, pageCount: 1, textLength: 0,
            tags: [
                StatsTagInput(name: "starrysky", translatedName: "星空"),
                StatsTagInput(name: "Sakura", translatedName: "樱花"),
                StatsTagInput(name: "MutedTag", translatedName: nil),
            ],
            viewedAt: apr2, calendar: gregUTC
        )
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 103, authorId: 1, authorName: "A", authorAvatarUrl: "",
            isR18: false, isAI: false, pageCount: 1, textLength: 0,
            tags: [
                StatsTagInput(name: "STARRYSKY", translatedName: ""),
                StatsTagInput(name: "10000users入り", translatedName: nil),
            ],
            viewedAt: apr3, calendar: gregUTC
        )
        // R-18 work in April should be excluded when hideR18 == true
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 104, authorId: 2, authorName: "B", authorAvatarUrl: "",
            isR18: true, isAI: false, pageCount: 1, textLength: 0,
            tags: [StatsTagInput(name: "SecretR18", translatedName: nil)],
            viewedAt: apr3, calendar: gregUTC
        )
        // May: Ocean x2 beats Sakura x1
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 201, authorId: 1, authorName: "A", authorAvatarUrl: "",
            isR18: false, isAI: false, pageCount: 1, textLength: 0,
            tags: [StatsTagInput(name: "Ocean", translatedName: "大海"), StatsTagInput(name: "Sakura", translatedName: "樱花")],
            viewedAt: may1, calendar: gregUTC
        )
        _ = try store.recordView(
            accountKey: acctAgg, contentType: .illust, workId: 202, authorId: 1, authorName: "A", authorAvatarUrl: "",
            isR18: false, isAI: false, pageCount: 1, textLength: 0,
            tags: [StatsTagInput(name: "ocean", translatedName: nil)],
            viewedAt: may2, calendar: gregUTC
        )
        try store.hideTag(accountKey: acctAgg, tagName: "MutedTag")

        let aggSnap = try store.buildSnapshot(
            accountKey: acctAgg,
            scope: .year,
            anchorDate: may2,
            hideR18: true,
            calendar: gregUTC
        )
        XCTAssertEqual(aggSnap.topTags.map { $0.name.lowercased() }, ["starrysky", "ocean", "sakura"])
        XCTAssertEqual(aggSnap.topTags.map(\.count), [3, 2, 2])
        XCTAssertEqual(aggSnap.topTags[0].translatedName, "星空")
        XCTAssertEqual(aggSnap.topTags[1].translatedName, "大海")
        XCTAssertFalse(aggSnap.topTags.contains { $0.name.contains("users入り") || $0.name == "MutedTag" || $0.name == "SecretR18" })

        XCTAssertEqual(aggSnap.monthlyTopTags.count, 2)
        XCTAssertEqual(aggSnap.monthlyTopTags[0].monthKey, "2026-04")
        XCTAssertEqual(aggSnap.monthlyTopTags[0].topTagName.lowercased(), "starrysky")
        XCTAssertEqual(aggSnap.monthlyTopTags[0].topTagCount, 3)
        XCTAssertEqual(aggSnap.monthlyTopTags[0].runnerUpTagName?.lowercased(), "sakura")
        XCTAssertEqual(aggSnap.monthlyTopTags[1].monthKey, "2026-05")
        XCTAssertEqual(aggSnap.monthlyTopTags[1].topTagName.lowercased(), "ocean")
        XCTAssertEqual(aggSnap.monthlyTopTags[1].topTagCount, 2)
        XCTAssertEqual(aggSnap.monthlyTopTags[1].runnerUpTagName?.lowercased(), "sakura")
    }

    func testLocalizationNewKeysAndNonChineseEnglishFallback() throws {
        // 1) Verify newly added keys exist with accurate, distinct translations across all 5 languages
        let newKeys = [
            "home_login_card_title",
            "home_login_card_subtitle",
            "ranking_manage_title",
            "ranking_drag_hint",
            "ranking_empty_modes",
            "ai_translation_empty_response",
            "column_adapt_label",
            "custom_host_hint",
            "custom_host_invalid",
            "translation_api_key_save_failed",
            "trend_tag_view_cover_artwork",
        ]
        for key in newKeys {
            var valuesByLang: [AppLanguage: String] = [:]
            for language in AppLanguage.allCases {
                let text = PixAPL10n.text(key, language: language)
                XCTAssertFalse(text.isEmpty, "Empty value for \(key) in \(language)")
                XCTAssertNotEqual(text, key, "Unresolved key \(key) in \(language)")
                valuesByLang[language] = text
            }
            // Non-Chinese languages must not fall back to Simplified Chinese
            XCTAssertNotEqual(valuesByLang[.ja], valuesByLang[.zhCN])
            XCTAssertNotEqual(valuesByLang[.ko], valuesByLang[.zhCN])
            XCTAssertNotEqual(valuesByLang[.enUS], valuesByLang[.zhCN])
        }

        // 2) Inspect the full `Localizable.xcstrings` catalog to ensure 0 missing keys and 0 leftover untranslated ja/ko entries
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // PixAPCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // PixAPCore
        let xcstringsURL = packageRoot.appendingPathComponent("Sources/PixAPCore/Resources/Localizable.xcstrings")
        let catalogData = try Data(contentsOf: xcstringsURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: catalogData) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: [String: Any]])
        XCTAssertGreaterThanOrEqual(strings.count, 830)

        let allowedUniversalKeys: Set<String> = [
            "filter_dimension_r18",
            "filter_dimension_r18g",
            "pixivision",
            "login_token_section_title",
        ]
        let allowedUniversalTerms: Set<String> = [
            "pixiv", "pixivision", "pixap", "saucenao", "ascii2d", "trace.moe",
            "sidestore", "altstore", "feather", "oauth", "openai", "deepseek",
            "claude", "gemini", "ollama", "sqlite", "oled", "webp",
        ]
        func isUniversalTechnicalToken(_ value: String) -> Bool {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if allowedUniversalTerms.contains(trimmed.lowercased()) {
                return true
            }
            // Short uppercase technical acronyms / version or format tokens (e.g. "API", "GIF", "PDF", "URL", "ID", "AI").
            return trimmed.range(of: #"^[A-Z0-9+%@._/-]{1,12}$"#, options: .regularExpression) != nil
        }

        let langPairs: [(AppLanguage, String)] = [
            (.enUS, "en"),
            (.zhCN, "zh-Hans"),
            (.zhTW, "zh-Hant"),
            (.ja, "ja"),
            (.ko, "ko"),
        ]
        var untranslatedJa: [String] = []
        var untranslatedKo: [String] = []

        for (key, entry) in strings {
            let locs = try XCTUnwrap(entry["localizations"] as? [String: [String: Any]], "Missing localizations for \(key)")
            var resolvedByCode: [String: String] = [:]
            for (lang, code) in langPairs {
                let unit = try XCTUnwrap(locs[code]?["stringUnit"] as? [String: Any], "Missing \(code) stringUnit for \(key)")
                let expectedVal = try XCTUnwrap(unit["value"] as? String, "Missing \(code) value for \(key)")
                XCTAssertFalse(expectedVal.isEmpty, "Empty \(code) value for \(key)")
                XCTAssertEqual(PixAPL10n.text(key, language: lang), expectedVal, "Runtime lookup mismatch for \(key) in \(code)")
                resolvedByCode[code] = expectedVal
            }
            if !allowedUniversalKeys.contains(key), let enVal = resolvedByCode["en"], !isUniversalTechnicalToken(enVal) {
                if resolvedByCode["ja"] == enVal {
                    untranslatedJa.append(key)
                }
                if resolvedByCode["ko"] == enVal {
                    untranslatedKo.append(key)
                }
            }
        }
        XCTAssertTrue(untranslatedJa.isEmpty, "Found untranslated Japanese keys matching English: \(untranslatedJa.sorted())")
        XCTAssertTrue(untranslatedKo.isEmpty, "Found untranslated Korean keys matching English: \(untranslatedKo.sorted())")

        // Spot-check previously untranslated ja/ko entries & jargon polish
        XCTAssertEqual(PixAPL10n.text("custom_host", language: .ja), "カスタムホスト")
        XCTAssertEqual(PixAPL10n.text("input", language: .ja), "入力")
        XCTAssertNotEqual(PixAPL10n.text("custom_host", language: .ko), PixAPL10n.text("custom_host", language: .enUS))
        XCTAssertNotEqual(PixAPL10n.text("app_data", language: .ko), PixAPL10n.text("app_data", language: .enUS))
        XCTAssertNotEqual(PixAPL10n.text("bulletin_board", language: .ko), PixAPL10n.text("bulletin_board", language: .enUS))
        for language in AppLanguage.allCases {
            let footer = PixAPL10n.text("translation_custom_ai_footer", language: language)
            XCTAssertFalse(footer.lowercased().contains("keychain"), "Keychain jargon must not appear in \(language)")
            XCTAssertFalse(footer.contains("钥匙串") || footer.contains("鑰匙圈") || footer.contains("キーチェーン") || footer.contains("키체인"))
        }
        XCTAssertEqual(PixAPL10n.text("min_bookmarks_filter_title", language: .zhCN), "最低收藏数（本地筛选）")
        XCTAssertEqual(PixAPL10n.text("min_bookmarks_filter_title", language: .zhTW), "最低收藏數（本機篩選）")
        XCTAssertEqual(PixAPL10n.text("translation_provider_endpoint_title", language: .zhCN), "API 服务商地址")
        XCTAssertEqual(PixAPL10n.text("translation_fetch_models", language: .zhCN), "拉取")

        // 3) Behavioral missing-key fallback contract (decoupled from source file formatting):
        //    - ja / ko prefer `.enUS` over `.zhCN` when their own translation is absent;
        //    - zhTW prefers `.zhCN` over `.enUS`;
        //    - completely missing keys return explicit `fallback` or the key itself.
        for language in AppLanguage.allCases {
            XCTAssertEqual(
                PixAPL10n.text("__pixap_missing_regression_key__", language: language, fallback: "EN_FALLBACK"),
                "EN_FALLBACK"
            )
            XCTAssertEqual(
                PixAPL10n.text("__pixap_missing_regression_key__", language: language),
                "__pixap_missing_regression_key__"
            )
        }
        let enAndZhTable: [AppLanguage: String] = [.enUS: "English Value", .zhCN: "简体中文值"]
        XCTAssertEqual(
            PixAPL10n.resolve("partial_key", language: .ja) { _, lang in enAndZhTable[lang] },
            "English Value",
            "Japanese missing-key fallback must prefer .enUS before .zhCN"
        )
        XCTAssertEqual(
            PixAPL10n.resolve("partial_key", language: .ko) { _, lang in enAndZhTable[lang] },
            "English Value",
            "Korean missing-key fallback must prefer .enUS before .zhCN"
        )
        XCTAssertEqual(
            PixAPL10n.resolve("partial_key", language: .zhTW) { _, lang in enAndZhTable[lang] },
            "简体中文值",
            "Traditional Chinese missing-key fallback must prefer .zhCN before .enUS"
        )
        let zhOnlyTable: [AppLanguage: String] = [.zhCN: "简体兜底"]
        XCTAssertEqual(
            PixAPL10n.resolve("zh_only_key", language: .ja) { _, lang in zhOnlyTable[lang] },
            "简体兜底"
        )
    }

    func testWidgetNsfwPolicyDefaultsIsolationBackupAndFiltering() throws {
        let suite = "test.widget.nsfw.policy.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let live = AppSettingsStore(defaults: defaults, isDemoMode: false)
        let demo = AppSettingsStore(defaults: defaults, isDemoMode: true)

        // Default must be `.never` (永不显示 NSFW)
        XCTAssertEqual(live.widgetNsfwPolicy, .never)
        XCTAssertEqual(demo.widgetNsfwPolicy, .never)

        // DemoMode isolation
        demo.widgetNsfwPolicy = .allowR18G
        XCTAssertEqual(demo.widgetNsfwPolicy, .allowR18G)
        XCTAssertEqual(live.widgetNsfwPolicy, .never)

        // Backup export / import round-trip
        live.widgetNsfwPolicy = .allowR18
        let exported = try live.exportFullBackupJSON()
        live.widgetNsfwPolicy = .never
        XCTAssertEqual(live.widgetNsfwPolicy, .never)
        _ = try live.importFullBackupJSON(exported)
        XCTAssertEqual(live.widgetNsfwPolicy, .allowR18)

        // Filtering matrix across SFW / R-18 / R-18G
        func makeIllust(id: Int, xRestrict: Int, tags: [String] = []) -> PixivIllust {
            PixivIllust(
                id: id,
                title: "t\(id)",
                type: "illust",
                imageUrls: PixivImageUrls(squareMedium: "https://i.pximg.net/s.jpg", medium: "https://i.pximg.net/m.jpg", large: "https://i.pximg.net/l.jpg"),
                caption: "",
                restrict: 0,
                user: PixivUser(id: 1, name: "u", account: "u"),
                tags: tags.map { PixivTag(name: $0, translatedName: nil) },
                tools: [],
                createDate: "2026-12-01T00:00:00+09:00",
                pageCount: 1,
                width: 800,
                height: 1000,
                sanityLevel: xRestrict > 0 ? 6 : 2,
                xRestrict: xRestrict
            )
        }
        let sfw = makeIllust(id: 1, xRestrict: 0)
        let r18 = makeIllust(id: 2, xRestrict: 1, tags: ["R-18"])
        let r18g = makeIllust(id: 3, xRestrict: 2, tags: ["R-18G"])

        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(sfw, widgetPolicy: .never, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertFalse(WidgetTimelinePublisher.allowsIllust(r18, widgetPolicy: .never, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertFalse(WidgetTimelinePublisher.allowsIllust(r18g, widgetPolicy: .never, spoilerRule: .show, aiRule: .show, banAI: false))

        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(sfw, widgetPolicy: .allowR18, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(r18, widgetPolicy: .allowR18, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertFalse(WidgetTimelinePublisher.allowsIllust(r18g, widgetPolicy: .allowR18, spoilerRule: .show, aiRule: .show, banAI: false))

        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(sfw, widgetPolicy: .allowR18G, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(r18, widgetPolicy: .allowR18G, spoilerRule: .show, aiRule: .show, banAI: false))
        XCTAssertTrue(WidgetTimelinePublisher.allowsIllust(r18g, widgetPolicy: .allowR18G, spoilerRule: .show, aiRule: .show, banAI: false))
    }

    func testLegacyPadModeBackupCompatibilityAndPictureSourceNormalization() throws {
        // Legacy backups carrying removed runtime keys (`padMode`, `appearanceName`, `isAMOLED`, `useSauceNaoWebView`)
        // must remain 100% decodable and importable without errors.
        let legacyJSON = """
        {
          "schemaVersion": 2,
          "languageNum": 1,
          "welcomePageType": "home",
          "crossCount": 2,
          "themeMode": 2,
          "padMode": 1,
          "appearanceName": "dark",
          "isAMOLED": true,
          "useSauceNaoWebView": true,
          "networkMode": "standard",
          "r18FilterRule": "mask"
        }
        """
        let legacyData = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(AppSettingsStore.FullSettingsBackupPayload.self, from: legacyData)
        XCTAssertEqual(decoded.padMode, 1)
        XCTAssertEqual(decoded.themeMode, 2)

        let store = AppSettingsStore(defaults: testDefaults, appGroupDefaults: testDefaults, isDemoMode: false)
        let summary = try store.importFullBackupJSON(legacyData)
        XCTAssertTrue(summary.importedSettings)
        XCTAssertEqual(store.language, .zhCN)
        XCTAssertEqual(store.themeMode, 2)
        XCTAssertEqual(store.r18FilterRule, .mask)

        // Custom image host normalization & validation
        XCTAssertEqual(AppSettingsStore.normalizePictureSource("https://CDN.Example.Com/"), "cdn.example.com")
        XCTAssertEqual(AppSettingsStore.normalizePictureSource("  i.pximg.net  "), "i.pximg.net")
        XCTAssertEqual(AppSettingsStore.normalizePictureSource(""), AppSettingsStore.defaultImageHost)
        XCTAssertNil(AppSettingsStore.normalizePictureSource("bad host with spaces"))
        XCTAssertNil(AppSettingsStore.normalizePictureSource("ftp://cdn.example.com"))
        XCTAssertNil(AppSettingsStore.normalizePictureSource("user:pass@cdn.example.com"))
    }

    func testWaveN2NovelKeywordMuteAndImageCacheLimitBackupRoundTrip() throws {
        // 1) Local novel keyword mute (title / series / HTML-stripped caption + backup merge)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pixap-mute-n2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let muteStore = MuteStore(locations: StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: dir, cachesDirectory: dir))
        XCTAssertTrue(muteStore.listNovelMutedKeywords().isEmpty)
        muteStore.addNovelMutedKeyword("  NTR  ")
        muteStore.addNovelMutedKeyword("ntr") // case-insensitive dedup
        muteStore.addNovelMutedKeyword("剧透")
        XCTAssertEqual(muteStore.listNovelMutedKeywords().count, 2)

        XCTAssertTrue(muteStore.isNovelMuted(title: "Some NTR Story", seriesTitle: nil, caption: ""))
        XCTAssertTrue(muteStore.isNovelMuted(title: "Normal Title", seriesTitle: "含剧透系列", caption: ""))
        XCTAssertTrue(muteStore.isNovelMuted(title: "Normal", seriesTitle: nil, caption: "<p>Warning: &lt;<b>ntr</b>&gt; inside</p>"))
        XCTAssertFalse(muteStore.isNovelMuted(title: "Cozy Cafe", seriesTitle: "Slice of Life", caption: "<p>Sweet story</p>"))

        let exportedMute = try muteStore.exportJSON()
        muteStore.removeNovelMutedKeyword("ntr")
        XCTAssertEqual(muteStore.listNovelMutedKeywords().count, 1)
        XCTAssertFalse(muteStore.isNovelMuted(title: "Some NTR Story", seriesTitle: nil, caption: ""))

        try muteStore.importJSON(exportedMute)
        XCTAssertEqual(muteStore.listNovelMutedKeywords().count, 2)
        XCTAssertTrue(muteStore.isNovelMuted(title: "Some NTR Story", seriesTitle: nil, caption: ""))

        // 2) Configurable image disk cache limit (default 512 MB, presets, DemoMode isolation, backup round-trip)
        let suite = "test.image.cache.limit.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(AppSettingsStore.imageCacheLimitPresetsMB, [256, 512, 1024, 2048])
        let live = AppSettingsStore(defaults: defaults, isDemoMode: false)
        let demo = AppSettingsStore(defaults: defaults, isDemoMode: true)
        XCTAssertEqual(live.imageCacheLimitMB, 512)
        XCTAssertEqual(demo.imageCacheLimitMB, 512)

        demo.imageCacheLimitMB = 2048
        XCTAssertEqual(demo.imageCacheLimitMB, 2048)
        XCTAssertEqual(live.imageCacheLimitMB, 512)

        live.imageCacheLimitMB = 1024
        let backup = try live.exportFullBackupJSON()
        live.imageCacheLimitMB = 256
        XCTAssertEqual(live.imageCacheLimitMB, 256)
        _ = try live.importFullBackupJSON(backup)
        XCTAssertEqual(live.imageCacheLimitMB, 1024)
    }

    func testWelcomeSubtabSettingsBackupAndIssue3Localizations() throws {
        let suite = "test.welcome.subtabs.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        XCTAssertEqual(store.welcomePageType, "home")
        XCTAssertEqual(store.welcomeQuickViewTab, "bookmark")
        XCTAssertEqual(store.welcomeHomeFeedMode, "recommended")

        // Legacy `news` / `followed` values infer matching QuickView sub-tab before explicit override.
        defaults.set("news", forKey: "pixap.welcome_page_type")
        XCTAssertEqual(store.welcomePageType, "quick_view")
        XCTAssertEqual(store.welcomeQuickViewTab, "activity")
        defaults.set("followed", forKey: "pixap.welcome_page_type")
        XCTAssertEqual(store.welcomeQuickViewTab, "following")

        // Explicit sub-tab selection, sanitization, and full backup round-trip.
        store.welcomePageType = "quick_view"
        store.welcomeQuickViewTab = "watchlist"
        store.welcomeHomeFeedMode = "newest_manga"
        XCTAssertEqual(store.welcomeTabIndex, 2)
        XCTAssertEqual(store.welcomeQuickViewTab, "watchlist")
        XCTAssertEqual(store.welcomeHomeFeedMode, "newest_manga")

        let backup = try store.exportFullBackupJSON()
        store.welcomePageType = "home"
        store.welcomeQuickViewTab = "invalid_value"
        store.welcomeHomeFeedMode = "invalid_mode"
        XCTAssertEqual(store.welcomeQuickViewTab, "bookmark")
        XCTAssertEqual(store.welcomeHomeFeedMode, "recommended")

        _ = try store.importFullBackupJSON(backup)
        XCTAssertEqual(store.welcomePageType, "quick_view")
        XCTAssertEqual(store.welcomeQuickViewTab, "watchlist")
        XCTAssertEqual(store.welcomeHomeFeedMode, "newest_manga")

        // Verify all new Issue #3 localization keys resolve in all 5 supported languages.
        let newKeys = [
            "novel_font_download_offline_format",
            "novel_font_download_timeout_format",
            "novel_font_download_stalled_format",
            "novel_font_downloading_progress_format",
            "translation_pack_installed_success",
            "translation_pack_background_hint",
            "translation_pack_download_cancelled_hint",
            "translation_pack_download_failed_format",
            "translation_pack_preparing",
            "translation_pack_downloading",
            "translation_refresh_download_status",
            "translation_translate_images",
            "translation_translate_images_subtitle",
            "translation_vision_checking",
            "translation_retest_vision",
            "translation_vision_check_passed",
            "translation_vision_check_unsupported",
            "translation_test_success_vision_format",
            "translation_test_success_text_only_format",
            "translation_test_success_simple_format",
            "translation_error_invalid_key_short",
            "debug_pretend_unknown_ds_vision_once",
            "debug_pretend_unknown_ds_vision_once_done",
            "ocr_translating_image",
            "ocr_fallback_offline",
            "ocr_content_filtered",
            "ocr_model_vision_unsupported",
            "ocr_translate_failed",
        ]
        for key in newKeys {
            for lang in AppLanguage.allCases {
                let text = PixAPL10n.text(key, language: lang, fallback: "__MISSING__")
                XCTAssertNotEqual(text, "__MISSING__", "Missing l10n key '\(key)' for language \(lang)")
                XCTAssertFalse(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }

        // User decision: translation settings copy avoids parenthetical clutter.
        let noParenKeys = [
            "translation_custom_ai_section",
            "translation_custom_ai_footer",
            "translation_system_offline_footer",
            "translation_auto_translate_images",
            "translation_memory_retention",
            "translation_api_key_placeholder",
            "translation_translate_images_subtitle",
            "translation_test_success_vision_format",
            "translation_test_success_text_only_format",
            "translation_test_success_simple_format",
            "novel_series_sort_asc",
            "novel_series_sort_desc",
        ]
        for key in noParenKeys {
            for lang in AppLanguage.allCases {
                let text = PixAPL10n.text(key, language: lang, fallback: "")
                XCTAssertFalse(text.contains("(") || text.contains("（"), "Unexpected parenthesis in '\(key)' (\(lang)): \(text)")
            }
        }
    }

    func testKeychainVaultVersionedCachePreventsStaleReadOverwriteOnSaveDeleteAndDeleteAll() throws {
        final class MockRawKeychainBackend: KeychainRawBackend, @unchecked Sendable {
            private let lock = NSLock()
            private var store: [String: Data] = [:]

            func seed(_ payload: AccountCredentialPayload, service: String, account: String) throws {
                let data = try JSONEncoder().encode(payload)
                lock.withLock { store["\(service)|\(account)"] = data }
            }

            func readData(service: String, account: String) -> Data? {
                lock.withLock { store["\(service)|\(account)"] }
            }

            func writeData(_ data: Data, service: String, account: String) -> Bool {
                lock.withLock { store["\(service)|\(account)"] = data }
                return true
            }

            func deleteData(service: String, account: String) {
                lock.withLock { _ = store.removeValue(forKey: "\(service)|\(account)") }
            }

            func deleteAllData(service: String) {
                lock.withLock {
                    store = store.filter { !$0.key.hasPrefix("\(service)|") }
                }
            }
        }

        let oldCred = AccountCredentialPayload(accessToken: "old_access", refreshToken: "old_refresh")
        let newCred = AccountCredentialPayload(accessToken: "new_access", refreshToken: "new_refresh")

        // Case 1: Concurrent save (token refresh) interleaves while an older load is decoding.
        do {
            let backend = MockRawKeychainBackend()
            try backend.seed(oldCred, service: "svc", account: "u1")
            let startedDecode = DispatchSemaphore(value: 0)
            let allowDecodeFinish = DispatchSemaphore(value: 0)
            let vault = KeychainAccountCredentialVault(service: "svc", backend: backend) { data in
                startedDecode.signal()
                allowDecodeFinish.wait()
                return try? JSONDecoder().decode(AccountCredentialPayload.self, from: data)
            }

            var loadedBySlowReader: AccountCredentialPayload?
            let readerDone = expectation(description: "slow reader finished")
            DispatchQueue.global().async {
                loadedBySlowReader = vault.load(userId: "u1")
                readerDone.fulfill()
            }

            XCTAssertEqual(startedDecode.wait(timeout: .now() + 2), .success)
            XCTAssertTrue(vault.save(newCred, forUserId: "u1"))
            allowDecodeFinish.signal()
            wait(for: [readerDone], timeout: 2)

            XCTAssertEqual(loadedBySlowReader, newCred)
            XCTAssertEqual(vault.load(userId: "u1"), newCred)
        }

        // Case 2: Concurrent delete interleaves while an older load is decoding (must NOT resurrect).
        do {
            let backend = MockRawKeychainBackend()
            try backend.seed(oldCred, service: "svc", account: "u1")
            let startedDecode = DispatchSemaphore(value: 0)
            let allowDecodeFinish = DispatchSemaphore(value: 0)
            let vault = KeychainAccountCredentialVault(service: "svc", backend: backend) { data in
                startedDecode.signal()
                allowDecodeFinish.wait()
                return try? JSONDecoder().decode(AccountCredentialPayload.self, from: data)
            }

            var loadedBySlowReader: AccountCredentialPayload? = oldCred
            let readerDone = expectation(description: "delete reader finished")
            DispatchQueue.global().async {
                loadedBySlowReader = vault.load(userId: "u1")
                readerDone.fulfill()
            }

            XCTAssertEqual(startedDecode.wait(timeout: .now() + 2), .success)
            vault.delete(userId: "u1")
            allowDecodeFinish.signal()
            wait(for: [readerDone], timeout: 2)

            XCTAssertNil(loadedBySlowReader)
            XCTAssertNil(vault.load(userId: "u1"))
        }

        // Case 3: Concurrent deleteAll (logout all) interleaves while an older load is decoding.
        do {
            let backend = MockRawKeychainBackend()
            try backend.seed(oldCred, service: "svc", account: "u1")
            let startedDecode = DispatchSemaphore(value: 0)
            let allowDecodeFinish = DispatchSemaphore(value: 0)
            let vault = KeychainAccountCredentialVault(service: "svc", backend: backend) { data in
                startedDecode.signal()
                allowDecodeFinish.wait()
                return try? JSONDecoder().decode(AccountCredentialPayload.self, from: data)
            }

            var loadedBySlowReader: AccountCredentialPayload? = oldCred
            let readerDone = expectation(description: "deleteAll reader finished")
            DispatchQueue.global().async {
                loadedBySlowReader = vault.load(userId: "u1")
                readerDone.fulfill()
            }

            XCTAssertEqual(startedDecode.wait(timeout: .now() + 2), .success)
            vault.deleteAll()
            allowDecodeFinish.signal()
            wait(for: [readerDone], timeout: 2)

            XCTAssertNil(loadedBySlowReader)
            XCTAssertNil(vault.load(userId: "u1"))
        }
    }

    func testGlanceIllustStoreWidgetMetadataAndOnDemandThumbnailPreservesFullCandidatePool() throws {
        let dbPath = tempRoot.appendingPathComponent("glance_widget_test.db").path
        let store = GlanceIllustStore(databasePath: dbPath)
        defer { store.close() }

        let validThumb = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0xFF, 0xD9])
        var records: [GlanceIllustRecord] = []
        for idx in 1...25 {
            records.append(
                GlanceIllustRecord(
                    illustId: 1000 + idx,
                    userId: 500 + idx,
                    pictureUrl: "https://i.pximg.net/img-master/img/\(idx).jpg",
                    type: "recom",
                    title: "Work \(idx)",
                    largeUrl: nil,
                    originalUrl: nil,
                    userName: "Artist \(idx)",
                    time: Int64(1_700_000_000 + idx),
                    thumbnail: idx <= 3 ? validThumb : nil
                )
            )
        }
        GlanceIllustStore.syncSharedActiveOwner(userId: "500", glanceDatabasePath: dbPath)
        try store.replaceSource(type: "recom", entries: records, ownerScope: "u:500")

        let candidates = try store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true)
        XCTAssertEqual(candidates.count, 25, "Widget metadata query must preserve full candidate pool up to 40")
        XCTAssertTrue(candidates.allSatisfy { $0.thumbnail == nil }, "Metadata query must NOT load thumbnail BLOBs eagerly")
        let topThreeIDs = Set(candidates.prefix(3).map(\.illustId))
        XCTAssertEqual(topThreeIDs, Set([1001, 1002, 1003]), "Rows with DB thumbnails must be prioritized first")

        let loadedThumb = try store.fetchThumbnail(
            rowId: candidates[0].id,
            illustId: candidates[0].illustId,
            type: "recom",
            readOnly: true
        )
        XCTAssertEqual(loadedThumb, validThumb)

        let missingCandidate = try XCTUnwrap(candidates.first(where: { $0.illustId == 1020 }))
        let missingThumb = try store.fetchThumbnail(
            rowId: missingCandidate.id,
            illustId: missingCandidate.illustId,
            type: "recom",
            readOnly: true
        )
        XCTAssertNil(missingThumb)
    }

    func testFastHasAnyDataChecksAcrossHistoryAndBrowsingStatsStores() throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let historyStore = IllustHistoryStore(locations: locations)
        let novelHistoryStore = NovelHistoryStore(locations: locations)
        let statsStore = BrowsingStatsStore(locations: locations)
        defer {
            historyStore.close()
            novelHistoryStore.close()
            statsStore.close()
        }

        XCTAssertFalse(try historyStore.hasAnyData())
        XCTAssertFalse(try novelHistoryStore.hasAnyData())
        XCTAssertFalse(try statsStore.hasAnyData(accountKey: "acc_1"))
        XCTAssertFalse(try statsStore.hasAnyDataAcrossAllAccounts())

        _ = try historyStore.insert(
            IllustHistoryRecord(illustId: 42, userId: 7, pictureUrl: "https://i.pximg.net/42.jpg", title: "T", userName: "U", time: 1_700_000_000_000)
        )
        _ = try novelHistoryStore.insert(
            NovelHistoryRecord(novelId: 99, userId: 7, pictureUrl: "https://i.pximg.net/99.jpg", title: "N", userName: "U", time: 1_700_000_000_000)
        )
        let sampleIllust = PixivIllust(
            id: 42,
            title: "T",
            imageUrls: PixivImageUrls(squareMedium: "", medium: "", large: ""),
            user: PixivUser(id: 7, name: "U")
        )
        _ = try statsStore.recordArtworkView(accountKey: "acc_1", illust: sampleIllust)

        XCTAssertTrue(try historyStore.hasAnyData())
        XCTAssertTrue(try novelHistoryStore.hasAnyData())
        XCTAssertTrue(try statsStore.hasAnyData(accountKey: "acc_1"))
        XCTAssertFalse(try statsStore.hasAnyData(accountKey: "acc_2"))
        XCTAssertTrue(try statsStore.hasAnyDataAcrossAllAccounts())

        try historyStore.deleteAll()
        try novelHistoryStore.deleteAll()
        try statsStore.clearAccount("acc_1")

        XCTAssertFalse(try historyStore.hasAnyData())
        XCTAssertFalse(try novelHistoryStore.hasAnyData())
        XCTAssertFalse(try statsStore.hasAnyData(accountKey: "acc_1"))
        XCTAssertFalse(try statsStore.hasAnyDataAcrossAllAccounts())
    }

    func testSQLiteJournalPoliciesAndAccountStoreDurability() throws {
        // 1) Rollback-journal + FULL synchronous: classic DELETE mode with zero `-wal` sidecar
        let rollbackURL = tempRoot.appendingPathComponent("policy_rollback.db")
        let rollbackConn = try SQLiteConnection(path: rollbackURL.path, journalPolicy: .rollbackFull)
        try rollbackConn.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, val TEXT);")
        try rollbackConn.execute("INSERT INTO t (val) VALUES ('a');")
        XCTAssertEqual(rollbackConn.activeJournalMode, "delete")
        let rollbackSync = try rollbackConn.query("PRAGMA synchronous;").first?.int("synchronous")
        XCTAssertEqual(rollbackSync, 2, "rollbackFull must enforce PRAGMA synchronous = FULL (2)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: rollbackURL.path + "-wal"))
        rollbackConn.close()

        // 2) WAL + FULL synchronous (default for user data)
        let walFullURL = tempRoot.appendingPathComponent("policy_wal_full.db")
        let walFullConn = try SQLiteConnection(path: walFullURL.path, journalPolicy: .walFull)
        try walFullConn.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, val TEXT);")
        try walFullConn.execute("INSERT INTO t (val) VALUES ('b');")
        XCTAssertEqual(walFullConn.activeJournalMode, "wal")
        let walFullSync = try walFullConn.query("PRAGMA synchronous;").first?.int("synchronous")
        XCTAssertEqual(walFullSync, 2, "walFull must enforce PRAGMA synchronous = FULL (2)")
        walFullConn.close()

        // 3) WAL + NORMAL synchronous (for regenerable caches)
        let walNormalURL = tempRoot.appendingPathComponent("policy_wal_normal.db")
        let walNormalConn = try SQLiteConnection(path: walNormalURL.path, journalPolicy: .walNormal)
        try walNormalConn.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, val TEXT);")
        try walNormalConn.execute("INSERT INTO t (val) VALUES ('c');")
        XCTAssertEqual(walNormalConn.activeJournalMode, "wal")
        let walNormalSync = try walNormalConn.query("PRAGMA synchronous;").first?.int("synchronous")
        XCTAssertEqual(walNormalSync, 1, "walNormal must apply PRAGMA synchronous = NORMAL (1) when WAL is active")
        walNormalConn.close()

        // 4) AccountStore must use single-file rollbackFull durability with no WAL sidecars
        let acctDocs = tempRoot.appendingPathComponent("AccountPolicyDocs", isDirectory: true)
        try FileManager.default.createDirectory(at: acctDocs, withIntermediateDirectories: true)
        let locations = StorageLocations(documentsDirectory: acctDocs, demoMode: false, appGroupDirectory: acctDocs, cachesDirectory: acctDocs)
        let vault = InMemoryAccountCredentialVault()
        let store1 = AccountStore(locations: locations, credentialVault: vault)
        let rec = AccountRecord(
            accessToken: "tok_access",
            refreshToken: "tok_refresh",
            deviceToken: "",
            userId: "9001",
            userImage: "https://i.pximg.net/u.jpg",
            name: "DurableUser",
            account: "durable_user",
            mailAddress: "durable@example.com",
            isPremium: 1,
            xRestrict: 2,
            isMailAuthorized: 1
        )
        _ = try store1.upsertByUserId(rec)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store1.path + "-wal"))
        store1.close()

        let store2 = AccountStore(locations: locations, credentialVault: vault)
        defer { store2.close() }
        let reloaded = try XCTUnwrap(try store2.account(userId: "9001"))
        XCTAssertEqual(reloaded.name, "DurableUser")
        XCTAssertEqual(reloaded.accessToken, "tok_access")
        XCTAssertEqual(reloaded.refreshToken, "tok_refresh")
    }

    func testGlanceWidgetSingleConnectionThumbnailResolution() throws {
        let dbPath = tempRoot.appendingPathComponent("glance_single_conn.db").path
        let store = GlanceIllustStore(databasePath: dbPath)
        defer { store.close() }

        let corruptThumb = Data([0x00, 0x01, 0x02, 0x03])
        let validThumb = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0xFF, 0xD9])
        var records: [GlanceIllustRecord] = []
        for idx in 1...25 {
            let thumb: Data?
            if idx <= 2 {
                thumb = corruptThumb
            } else if idx == 3 {
                thumb = validThumb
            } else {
                thumb = nil
            }
            records.append(
                GlanceIllustRecord(
                    illustId: 2000 + idx,
                    userId: 600 + idx,
                    pictureUrl: "https://i.pximg.net/img-master/img/\(idx).jpg",
                    type: "recom",
                    title: "Work \(idx)",
                    largeUrl: nil,
                    originalUrl: nil,
                    userName: "Artist \(idx)",
                    time: Int64(1_700_000_000 + idx),
                    thumbnail: thumb
                )
            )
        }
        GlanceIllustStore.syncSharedActiveOwner(userId: "600", glanceDatabasePath: dbPath)
        try store.replaceSource(type: "recom", entries: records, ownerScope: "u:600")

        let candidates = try store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true)
        XCTAssertEqual(candidates.count, 25)

        let matchedIllustId: Int? = store.withWidgetThumbnailReader { reader in
            for cand in candidates {
                guard let data = reader.thumbnail(rowId: cand.id, illustId: cand.illustId, type: cand.type) else { continue }
                // Accept only valid JPEG magic header (skipping corrupt blobs in rows 1-2)
                if data.starts(with: [0xFF, 0xD8, 0xFF]) {
                    return cand.illustId
                }
            }
            return nil
        }
        XCTAssertEqual(matchedIllustId, 2003, "Single-connection reader must skip corrupt/nil thumbnails and resolve the valid candidate")
    }

    func testSQLiteCachedStatementReReadsColumnsAfterExternalSchemaChange() throws {
        let dbPath = tempRoot.appendingPathComponent("schema_reprepare_test.db").path
        let conn1 = try SQLiteConnection(path: dbPath, journalPolicy: .walFull)
        let conn2 = try SQLiteConnection(path: dbPath, journalPolicy: .walFull)
        defer {
            conn1.close()
            conn2.close()
        }

        try conn1.execute("CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT);")
        try conn1.execute("INSERT INTO items (id, name) VALUES (1, 'alpha');")

        // Populate `conn1`'s prepared statement cache with `SELECT *`.
        let before = try conn1.query("SELECT * FROM items;")
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(before[0].string("name"), "alpha")
        XCTAssertNil(before[0].string("extra"))

        // Alter schema from a separate connection without calling `conn1.clearStatementCache()`.
        try conn2.execute("ALTER TABLE items ADD COLUMN extra TEXT DEFAULT 'added_col';")

        // Reuse the cached `SELECT *` on `conn1`; SQLite re-prepares inside `sqlite3_step`,
        // so lazily resolving column metadata on the first row must surface the new column.
        let after = try conn1.query("SELECT * FROM items;")
        XCTAssertEqual(after.count, 1)
        XCTAssertEqual(after[0].string("name"), "alpha")
        XCTAssertEqual(after[0].string("extra"), "added_col")
    }

    func testGlanceIllustStoreReadOnlyLegacySchemasV1V2V3V4() throws {
        let validThumb = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0xFF, 0xD9])

        // v1: no large_url, original_url, or thumbnail columns (public `rank` works read-only; unattributed `recom` fails closed)
        let v1Path = tempRoot.appendingPathComponent("glance_v1.db").path
        let v1Conn = try SQLiteConnection(path: v1Path, enableWAL: false)
        try v1Conn.execute("""
            CREATE TABLE glanceillustpersist (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                illust_id INTEGER NOT NULL,
                user_id INTEGER NOT NULL,
                picture_url TEXT NOT NULL,
                type TEXT NOT NULL,
                title TEXT,
                user_name TEXT,
                time INTEGER NOT NULL
            );
        """)
        try v1Conn.execute(
            "INSERT INTO glanceillustpersist (illust_id, user_id, picture_url, type, title, user_name, time) VALUES (101, 1, 'https://i.pximg.net/v1.jpg', 'rank', 'V1', 'Artist1', 100);"
        )
        try v1Conn.execute(
            "INSERT INTO glanceillustpersist (illust_id, user_id, picture_url, type, title, user_name, time) VALUES (199, 1, 'https://i.pximg.net/v1_r.jpg', 'recom', 'V1Priv', 'Artist1', 100);"
        )
        v1Conn.close()

        let v1Store = GlanceIllustStore(databasePath: v1Path)
        XCTAssertTrue(try v1Store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true).isEmpty, "Unattributed personalized recom on legacy schema must fail closed")
        let v1Meta = try v1Store.fetchWidgetMetadata(type: "rank", limit: 40, readOnly: true)
        XCTAssertEqual(v1Meta.count, 1)
        XCTAssertEqual(v1Meta[0].illustId, 101)
        XCTAssertNil(v1Meta[0].largeUrl)
        XCTAssertNil(v1Meta[0].originalUrl)
        XCTAssertNil(try v1Store.fetchThumbnail(rowId: v1Meta[0].id, illustId: 101, type: "rank", readOnly: true))
        XCTAssertNil(v1Store.withWidgetThumbnailReader { $0.thumbnail(rowId: v1Meta[0].id, illustId: 101, type: "rank") })

        // v2: adds large_url & original_url, still no thumbnail column
        let v2Path = tempRoot.appendingPathComponent("glance_v2.db").path
        let v2Conn = try SQLiteConnection(path: v2Path, enableWAL: false)
        try v2Conn.execute("""
            CREATE TABLE glanceillustpersist (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                illust_id INTEGER NOT NULL,
                user_id INTEGER NOT NULL,
                picture_url TEXT NOT NULL,
                type TEXT NOT NULL,
                title TEXT,
                large_url TEXT,
                original_url TEXT,
                user_name TEXT,
                time INTEGER NOT NULL
            );
        """)
        try v2Conn.execute(
            "INSERT INTO glanceillustpersist (illust_id, user_id, picture_url, type, title, large_url, original_url, user_name, time) VALUES (202, 2, 'https://i.pximg.net/v2.jpg', 'rank', 'V2', 'https://i.pximg.net/v2_l.jpg', 'https://i.pximg.net/v2_o.jpg', 'Artist2', 200);"
        )
        v2Conn.close()

        let v2Store = GlanceIllustStore(databasePath: v2Path)
        let v2Meta = try v2Store.fetchWidgetMetadata(type: "rank", limit: 40, readOnly: true)
        XCTAssertEqual(v2Meta.count, 1)
        XCTAssertEqual(v2Meta[0].largeUrl, "https://i.pximg.net/v2_l.jpg")
        XCTAssertEqual(v2Meta[0].originalUrl, "https://i.pximg.net/v2_o.jpg")
        XCTAssertNil(v2Store.withWidgetThumbnailReader { $0.thumbnail(rowId: v2Meta[0].id, illustId: 202, type: "rank") })

        // v3: adds thumbnail column (without v4 indexes)
        let v3Path = tempRoot.appendingPathComponent("glance_v3.db").path
        let v3Conn = try SQLiteConnection(path: v3Path, enableWAL: false)
        try v3Conn.execute("""
            CREATE TABLE glanceillustpersist (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                illust_id INTEGER NOT NULL,
                user_id INTEGER NOT NULL,
                picture_url TEXT NOT NULL,
                type TEXT NOT NULL,
                title TEXT,
                large_url TEXT,
                original_url TEXT,
                user_name TEXT,
                time INTEGER NOT NULL,
                thumbnail BLOB
            );
        """)
        try v3Conn.execute(
            "INSERT INTO glanceillustpersist (illust_id, user_id, picture_url, type, title, user_name, time, thumbnail) VALUES (303, 3, 'https://i.pximg.net/v3.jpg', 'rank', 'V3', 'Artist3', 300, ?);",
            params: [.blob(validThumb)]
        )
        v3Conn.close()

        let v3Store = GlanceIllustStore(databasePath: v3Path)
        let v3Meta = try v3Store.fetchWidgetMetadata(type: "rank", limit: 40, readOnly: true)
        XCTAssertEqual(v3Meta.count, 1)
        XCTAssertEqual(
            v3Store.withWidgetThumbnailReader { $0.thumbnail(rowId: v3Meta[0].id, illustId: 303, type: "rank") },
            validThumb
        )

        // v4: full current migrated schema with personalized ownership confirmed
        let v4Path = tempRoot.appendingPathComponent("glance_v4.db").path
        let v4Store = GlanceIllustStore(databasePath: v4Path)
        defer { v4Store.close() }
        GlanceIllustStore.syncSharedActiveOwner(userId: "4", glanceDatabasePath: v4Path)
        try v4Store.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 404, userId: 4, pictureUrl: "https://i.pximg.net/v4.jpg", type: "recom", title: "V4", userName: "Artist4", time: 400, thumbnail: validThumb)
        ], ownerScope: "u:4")
        let v4Meta = try v4Store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true)
        XCTAssertEqual(v4Meta.count, 1)
        XCTAssertEqual(
            v4Store.withWidgetThumbnailReader { $0.thumbnail(rowId: v4Meta[0].id, illustId: 404, type: "recom") },
            validThumb
        )
    }

    func testGlanceWidgetReadSessionAndStaleRowIdFallbackAfterMainAppReplace() throws {
        let dbPath = tempRoot.appendingPathComponent("glance_drift_test.db").path
        let store = GlanceIllustStore(databasePath: dbPath)
        defer { store.close() }

        let thumb1 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x11, 0x22, 0xFF, 0xD9])
        GlanceIllustStore.syncSharedActiveOwner(userId: "7", glanceDatabasePath: dbPath)
        try store.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 7777, userId: 7, pictureUrl: "https://i.pximg.net/7777.jpg", type: "recom", title: "T1", userName: "U", time: 100, thumbnail: thumb1)
        ], ownerScope: "u:7")

        // 1) Single read transaction session resolves metadata + thumbnail consistently.
        let sessionResult: (Int, Data?) = store.withWidgetReadSession(type: "recom", limit: 40) { candidates, reader in
            guard let first = candidates.first else { return (0, nil) }
            return (first.illustId, reader.thumbnail(rowId: first.id, illustId: first.illustId, type: first.type))
        }
        XCTAssertEqual(sessionResult.0, 7777)
        XCTAssertEqual(sessionResult.1, thumb1)

        // 2) Even if a caller holds an old rowId after main-app `replaceSource` re-inserted the artwork
        // with a new AUTOINCREMENT rowId, fallback by `(type, illust_id)` still recovers the offline thumbnail.
        let oldMeta = try XCTUnwrap(try store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true).first)
        let oldRowId = try XCTUnwrap(oldMeta.id)

        let thumb2 = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x33, 0x44, 0xFF, 0xD9])
        try store.replaceSource(type: "recom", entries: [
            GlanceIllustRecord(illustId: 7777, userId: 7, pictureUrl: "https://i.pximg.net/7777.jpg", type: "recom", title: "T1", userName: "U", time: 200, thumbnail: thumb2)
        ], ownerScope: "u:7")
        let newMeta = try XCTUnwrap(try store.fetchWidgetMetadata(type: "recom", limit: 40, readOnly: true).first)
        XCTAssertNotEqual(newMeta.id, oldRowId, "replaceSource assigns a new AUTOINCREMENT id")

        let recovered = store.withWidgetThumbnailReader { reader in
            reader.thumbnail(rowId: oldRowId, illustId: oldMeta.illustId, type: oldMeta.type)
        }
        XCTAssertEqual(recovered, thumb2, "Stale positive rowId must fall back to (type, illust_id) offline")
    }

    func testDownloadJobSnapshotPropagatesSanityLevelAndMediumURL() async throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: true, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        // Seed a legacy v3 `task1.db` (without `x_restrict`) before opening `DownloadTaskStore` to verify migration.
        let legacyDBPath = locations.databasePath(named: DownloadTaskStore.filename)
        let legacyConn = try SQLiteConnection(path: legacyDBPath)
        try legacyConn.execute("""
        CREATE TABLE task (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            user_name TEXT NOT NULL,
            url TEXT NOT NULL,
            sanity_level INTEGER,
            illust_id INTEGER NOT NULL,
            user_id INTEGER NOT NULL,
            status INTEGER NOT NULL,
            file_name TEXT NOT NULL,
            medium TEXT
        );
        """)
        try legacyConn.execute("PRAGMA user_version = 3;")
        try legacyConn.execute("""
        INSERT INTO task (title, user_name, url, sanity_level, illust_id, user_id, status, file_name, medium)
        VALUES ('Legacy Mild', 'U', 'https://i.pximg.net/img-original/img/2025/01/01/00/00/00/900_p0.jpg', 4, 900, 1, 2, '900_p0.jpg', 'https://i.pximg.net/c/540x540_70/img-master/img/2025/01/01/00/00/00/900_p0_master1200.jpg');
        """)
        legacyConn.close()

        let suiteName = "pixap.test.download.snapshot.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        let hoster = HosterStore(settings: settings)
        let taskStore = DownloadTaskStore(locations: locations)
        defer { taskStore.close() }
        let network = PixivNetworkEngine(settings: settings, hoster: hoster)
        let pipeline = PixAPImagePipeline(locations: locations, settings: settings, network: network)
        let manager = DownloadManager(taskStore: taskStore, settings: settings, network: network, imagePipeline: pipeline)

        let normalIllust = PixivIllust(
            id: 1001,
            title: "Safe Art",
            imageUrls: PixivImageUrls(
                squareMedium: "https://i.pximg.net/c/360x360_70/img-master/img/2026/01/01/00/00/00/1001_p0_square1200.jpg",
                medium: "https://i.pximg.net/c/540x540_70/img-master/img/2026/01/01/00/00/00/1001_p0_master1200.jpg",
                large: "https://i.pximg.net/img-master/img/2026/01/01/00/00/00/1001_p0_master1200.jpg"
            ),
            user: PixivUser(id: 10, name: "A"),
            sanityLevel: 2,
            xRestrict: 0
        )
        let restrictedIllust = PixivIllust(
            id: 1002,
            title: "Restricted Art",
            imageUrls: PixivImageUrls(
                squareMedium: "https://i.pximg.net/c/360x360_70/img-master/img/2026/01/01/00/00/00/1002_p0_square1200.jpg",
                medium: "https://i.pximg.net/c/540x540_70/img-master/img/2026/01/01/00/00/00/1002_p0_master1200.jpg",
                large: "https://i.pximg.net/img-master/img/2026/01/01/00/00/00/1002_p0_master1200.jpg"
            ),
            user: PixivUser(id: 10, name: "A"),
            sanityLevel: 4,
            xRestrict: 1
        )
        let gIllust = PixivIllust(
            id: 1003,
            title: "Restricted G Art",
            imageUrls: PixivImageUrls(
                squareMedium: "https://i.pximg.net/c/360x360_70/img-master/img/2026/01/01/00/00/00/1003_p0_square1200.jpg",
                medium: "https://i.pximg.net/c/540x540_70/img-master/img/2026/01/01/00/00/00/1003_p0_master1200.jpg",
                large: "https://i.pximg.net/img-master/img/2026/01/01/00/00/00/1003_p0_master1200.jpg"
            ),
            user: PixivUser(id: 10, name: "A"),
            sanityLevel: 6,
            xRestrict: 2
        )

        _ = try await manager.enqueue(illust: normalIllust)
        _ = try await manager.enqueue(illust: restrictedIllust)
        _ = try await manager.enqueue(illust: gIllust)

        let jobs = await manager.jobs(asc: true)
        XCTAssertEqual(jobs.count, 4)
        // Legacy v3 row preserves raw sanity_level = 4 and leaves xRestrict == nil so UI enforces legacy fallback protection.
        XCTAssertEqual(jobs[0].illustId, 900)
        XCTAssertEqual(jobs[0].sanityLevel, 4)
        XCTAssertNil(jobs[0].xRestrict)
        // New v4 rows preserve untouched raw `sanityLevel` AND independent `xRestrict` tier (0/1/2).
        XCTAssertEqual(jobs[1].sanityLevel, 2)
        XCTAssertEqual(jobs[1].xRestrict, 0)
        XCTAssertEqual(jobs[1].mediumUrl, normalIllust.imageUrls.medium)
        XCTAssertEqual(jobs[2].sanityLevel, 4)
        XCTAssertEqual(jobs[2].xRestrict, 1)
        XCTAssertEqual(jobs[2].mediumUrl, restrictedIllust.imageUrls.medium)
        XCTAssertEqual(jobs[3].sanityLevel, 6)
        XCTAssertEqual(jobs[3].xRestrict, 2)
        XCTAssertEqual(jobs[3].mediumUrl, gIllust.imageUrls.medium)

        // Multi-page comic: saving page 1 must persist page 1's medium URL rather than page 0's cover.
        let p0Medium = "https://i.pximg.net/c/540x540_70/img-master/img/2026/01/01/00/00/00/1004_p0_master1200.jpg"
        let p1Medium = "https://i.pximg.net/c/540x540_70/img-master/img/2026/01/01/00/00/00/1004_p1_master1200.jpg"
        let comicIllust = PixivIllust(
            id: 1004,
            title: "Multi Page Comic",
            imageUrls: PixivImageUrls(squareMedium: p0Medium, medium: p0Medium, large: p0Medium),
            user: PixivUser(id: 10, name: "A"),
            pageCount: 2,
            sanityLevel: 2,
            xRestrict: 0,
            metaPages: [
                PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p0Medium, medium: p0Medium, large: p0Medium, original: "https://i.pximg.net/img-original/img/2026/01/01/00/00/00/1004_p0.jpg")),
                PixivMetaPage(imageUrls: PixivImageUrls(squareMedium: p1Medium, medium: p1Medium, large: p1Medium, original: "https://i.pximg.net/img-original/img/2026/01/01/00/00/00/1004_p1.jpg")),
            ]
        )
        _ = try await manager.enqueue(illust: comicIllust, pageIndex: 1)
        let jobsAfterComic = await manager.jobs(asc: true)
        XCTAssertEqual(jobsAfterComic.last?.illustId, 1004)
        XCTAssertEqual(jobsAfterComic.last?.mediumUrl, p1Medium)
    }

    func testAuthSessionManagerActiveScopeSnapshotTracksAccountMutations() async throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let suiteName = "pixap.test.auth.scope.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        defer { accountStore.close() }
        let hoster = HosterStore(settings: settings)
        let network = PixivNetworkEngine(settings: settings, hoster: hoster)

        let accA = try accountStore.insert(AccountRecord(
            accessToken: "ta", refreshToken: "ra", deviceToken: "",
            userId: "1001", userImage: "", name: "User A", account: "user_a", mailAddress: "a@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let accB = try accountStore.insert(AccountRecord(
            accessToken: "tb", refreshToken: "rb", deviceToken: "",
            userId: "2002", userImage: "", name: "User B", account: "user_b", mailAddress: "b@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: network)

        let snap0 = auth.activeScopeSnapshot
        XCTAssertTrue(snap0.accountStoreReadable)
        XCTAssertEqual(snap0.accountCount, 2)
        XCTAssertEqual(snap0.userId, "1001")
        XCTAssertEqual(snap0.scopeKey, "live:1001")

        await auth.selectAccount(at: 1)
        let snap1 = auth.activeScopeSnapshot
        XCTAssertEqual(snap1.userId, "2002")
        XCTAssertEqual(snap1.scopeKey, "live:2002")
        XCTAssertGreaterThan(snap1.epoch, snap0.epoch)

        try await auth.deleteAccount(id: try XCTUnwrap(accB.id))
        let snap2 = auth.activeScopeSnapshot
        XCTAssertEqual(snap2.accountCount, 1)
        XCTAssertEqual(snap2.userId, "1001")
        XCTAssertGreaterThan(snap2.epoch, snap1.epoch)

        try await auth.deleteAccount(id: try XCTUnwrap(accA.id))
        let snap3 = auth.activeScopeSnapshot
        XCTAssertEqual(snap3.accountCount, 0)
        XCTAssertNil(snap3.userId)
        XCTAssertEqual(snap3.scopeKey, "live:guest")
        XCTAssertGreaterThan(snap3.epoch, snap2.epoch)
    }

    func testAuthSessionManagerPreservesActiveEpochOnInactiveAccountDeleteAndReselect() async throws {
        let locations = StorageLocations(documentsDirectory: tempRoot, demoMode: false, appGroupDirectory: tempRoot, cachesDirectory: tempRoot)
        let suiteName = "com.duke486.pixap.authscope.preserve.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        let vault = InMemoryAccountCredentialVault()
        let accountStore = AccountStore(locations: locations, credentialVault: vault)
        defer { accountStore.close() }
        let network = PixivNetworkEngine(settings: settings, hoster: HosterStore(settings: settings))

        let accA = try accountStore.insert(AccountRecord(
            accessToken: "ta", refreshToken: "ra", deviceToken: "",
            userId: "1001", userImage: "", name: "User A", account: "user_a", mailAddress: "a@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let accB = try accountStore.insert(AccountRecord(
            accessToken: "tb", refreshToken: "rb", deviceToken: "",
            userId: "2002", userImage: "", name: "User B", account: "user_b", mailAddress: "b@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        _ = try accountStore.insert(AccountRecord(
            accessToken: "tc", refreshToken: "rc", deviceToken: "",
            userId: "3003", userImage: "", name: "User C", account: "user_c", mailAddress: "c@example.com",
            isPremium: 0, xRestrict: 0, isMailAuthorized: 1
        ))
        let auth = AuthSessionManager(accountStore: accountStore, settings: settings, network: network)

        await auth.selectAccount(at: 1)
        let snapB = auth.activeScopeSnapshot
        XCTAssertEqual(snapB.userId, "2002")
        XCTAssertEqual(snapB.accountCount, 3)

        // Re-selecting the already active account must NOT bump epoch or invalidate active sessions.
        await auth.selectAccount(at: 1)
        let snapReselect = auth.activeScopeSnapshot
        XCTAssertEqual(snapReselect.epoch, snapB.epoch)
        XCTAssertTrue(snapReselect.matchesActiveSession(snapB))

        // Deleting an earlier INACTIVE account (accA at index 0) must adjust accountSelectIndex so User B stays active without bumping epoch.
        try await auth.deleteAccount(id: try XCTUnwrap(accA.id))
        let snapAfterInactiveDelete = auth.activeScopeSnapshot
        XCTAssertEqual(snapAfterInactiveDelete.userId, "2002")
        XCTAssertEqual(snapAfterInactiveDelete.accountCount, 2)
        XCTAssertEqual(snapAfterInactiveDelete.epoch, snapB.epoch)
        XCTAssertTrue(snapAfterInactiveDelete.matchesActiveSession(snapB))

        // Deleting the ACTIVE account (accB) switches to User C and increments epoch, invalidating snapB.
        try await auth.deleteAccount(id: try XCTUnwrap(accB.id))
        let snapC = auth.activeScopeSnapshot
        XCTAssertEqual(snapC.userId, "3003")
        XCTAssertGreaterThan(snapC.epoch, snapB.epoch)
        XCTAssertFalse(snapC.matchesActiveSession(snapB))

        try await auth.logoutAll()
        let snapLoggedOut = auth.activeScopeSnapshot
        XCTAssertNil(snapLoggedOut.userId)
        XCTAssertGreaterThan(snapLoggedOut.epoch, snapC.epoch)
    }

    func testNovelSeriesResumeStoreAccountIsolationEpochDeletionAndFlushOrdering() throws {
        let suiteName = "com.duke486.pixap.novelresume.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefix = "test.novel_resume."
        let store = NovelSeriesResumeStore(defaults: defaults, keyPrefix: prefix, maxEntries: 3)

        let scopeA = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "1001", accountCount: 2, accountStoreReadable: true, epoch: 1
        )
        let scopeAUpdatedCount = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "1001", accountCount: 1, accountStoreReadable: true, epoch: 1
        )
        let scopeB = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "2002", accountCount: 2, accountStoreReadable: true, epoch: 2
        )
        let scopeDemo = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: true, userId: "1001", accountCount: 1, accountStoreReadable: true, epoch: 3
        )
        let scopeUnreadable = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: nil, accountCount: 0, accountStoreReadable: false, epoch: 4
        )

        // 1) Unreadable account store must refuse writes and reads (never falling back to guest).
        XCTAssertFalse(store.record(seriesId: 10, novelId: 101, liveScope: scopeUnreadable))
        XCTAssertNil(store.lastReadEntry(forSeriesId: 10, scope: scopeUnreadable))

        // 2) Account & DemoMode isolation + inactive-account-delete `matchesActiveSession` compatibility.
        let clearA0 = store.currentClearEpoch(for: scopeA)
        let del101_0 = store.currentNovelDeletionVersion(novelId: 101, for: scopeA)
        XCTAssertTrue(store.record(
            seriesId: 10, novelId: 101, liveScope: scopeAUpdatedCount,
            expectedScope: scopeA, expectedClearEpoch: clearA0, expectedNovelDeletionVersion: del101_0, updatedAtMs: 1_000
        ))
        XCTAssertTrue(store.record(seriesId: 10, novelId: 202, liveScope: scopeB, updatedAtMs: 1_100))
        XCTAssertTrue(store.record(seriesId: 10, novelId: 303, liveScope: scopeDemo, updatedAtMs: 1_200))

        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeA)?.novelId, 101)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeB)?.novelId, 202)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeDemo)?.novelId, 303)

        // Cross-account delayed callback from A after switching to B must be rejected.
        XCTAssertFalse(store.record(seriesId: 10, novelId: 199, liveScope: scopeB, expectedScope: scopeA, updatedAtMs: 2_000))
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeB)?.novelId, 202)

        // 3) Single-novel deletion synchronously updates disk, bumps per-novel version, and does NOT block other series!
        let del102_0 = store.currentNovelDeletionVersion(novelId: 102, for: scopeA)
        store.removeNovel(novelId: 101, scope: scopeA)
        store.flushPendingWritesForTesting()
        XCTAssertNil(store.lastReadEntry(forSeriesId: 10, scope: scopeA))
        XCTAssertFalse(store.isSessionValid(
            expectedScope: scopeA, liveScope: scopeA, expectedClearEpoch: clearA0, novelId: 101, expectedNovelDeletionVersion: del101_0
        ))
        // Delayed reader callback for deleted novel 101 is blocked even with a newer timestamp:
        XCTAssertFalse(store.record(
            seriesId: 10, novelId: 101, liveScope: scopeA,
            expectedScope: scopeA, expectedClearEpoch: clearA0, expectedNovelDeletionVersion: del101_0, updatedAtMs: 9_999
        ))
        // Unrelated series/novel captured before novel 101's deletion STILL succeeds!
        XCTAssertTrue(store.record(
            seriesId: 20, novelId: 102, liveScope: scopeA,
            expectedScope: scopeA, expectedClearEpoch: clearA0, expectedNovelDeletionVersion: del102_0, updatedAtMs: 3_000
        ))
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 20, scope: scopeA)?.novelId, 102)

        // 4) Conditional `removeSeries(expectedNovelId:)` preserves newer episode visits.
        store.removeSeries(seriesId: 20, scope: scopeA, expectedNovelId: 999)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 20, scope: scopeA)?.novelId, 102)
        store.removeSeries(seriesId: 20, scope: scopeA, expectedNovelId: 102)
        XCTAssertNil(store.lastReadEntry(forSeriesId: 20, scope: scopeA))

        // 5) Monotonic timestamp + `maxEntries = 3` pruning + cold reload from disk.
        XCTAssertTrue(store.record(seriesId: 1, novelId: 11, liveScope: scopeA, updatedAtMs: 1_000))
        XCTAssertFalse(store.record(seriesId: 1, novelId: 10, liveScope: scopeA, updatedAtMs: 900))
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 1, scope: scopeA)?.novelId, 11)
        XCTAssertTrue(store.record(seriesId: 2, novelId: 22, liveScope: scopeA, updatedAtMs: 2_000))
        XCTAssertTrue(store.record(seriesId: 3, novelId: 33, liveScope: scopeA, updatedAtMs: 3_000))
        XCTAssertTrue(store.record(seriesId: 4, novelId: 44, liveScope: scopeA, updatedAtMs: 4_000))
        store.flushPendingWritesForTesting()

        let reloaded = NovelSeriesResumeStore(defaults: defaults, keyPrefix: prefix, maxEntries: 3)
        XCTAssertNil(reloaded.lastReadEntry(forSeriesId: 1, scope: scopeA), "Oldest series must be evicted past maxEntries=3")
        XCTAssertEqual(reloaded.lastReadEntry(forSeriesId: 4, scope: scopeA)?.novelId, 44)

        // 6) `clearAll` wipes ONLY Account A (leaving Account B & Demo intact) and blocks pre-clear delayed writes.
        store.clearAll(for: scopeA)
        XCTAssertNil(store.lastReadEntry(forSeriesId: 4, scope: scopeA))
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeB)?.novelId, 202)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 10, scope: scopeDemo)?.novelId, 303)
        XCTAssertFalse(store.record(
            seriesId: 4, novelId: 44, liveScope: scopeA,
            expectedScope: scopeA, expectedClearEpoch: clearA0, updatedAtMs: 50_000
        ))
    }

    func testNovelSeriesResumeStoreFullBackupRoundTripAndMonotonicAccountMerge() throws {
        let suiteName = "com.duke486.pixap.tests.seriesBackup.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefix = "pixap.test.series_backup"
        let store = NovelSeriesResumeStore(defaults: defaults, keyPrefix: prefix, maxEntries: 5)
        let scopeA = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "1001", accountCount: 2, accountStoreReadable: true, epoch: 1
        )
        let scopeB = AuthSessionManager.ActiveAccountScopeSnapshot(
            isDemoMode: false, userId: "2002", accountCount: 2, accountStoreReadable: true, epoch: 2
        )

        XCTAssertFalse(store.hasAnyEntries(for: scopeA))
        XCTAssertTrue(store.record(seriesId: 100, novelId: 1001, liveScope: scopeA, updatedAtMs: 5_000))
        XCTAssertTrue(store.record(seriesId: 200, novelId: 2001, liveScope: scopeA, updatedAtMs: 6_000))
        XCTAssertTrue(store.record(seriesId: 900, novelId: 9001, liveScope: scopeB, updatedAtMs: 7_000))
        XCTAssertTrue(store.hasAnyEntries(for: scopeA))

        let baseBackup = try JSONSerialization.data(withJSONObject: ["version": 2, "novelHistory": []])
        // Legacy backup without `novelSeriesResume` must gracefully no-op.
        XCTAssertFalse(store.mergeFromBackupJSONIfPresent(baseBackup, scope: scopeA))

        let exportedData = store.attachToFullBackupJSON(baseBackup, scope: scopeA)
        // Simulate local changes on Account A: series 100 read further (newer timestamp), series 200 wiped.
        store.clearAll(for: scopeA)
        XCTAssertTrue(store.record(seriesId: 100, novelId: 1005, liveScope: scopeA, updatedAtMs: 8_000))
        XCTAssertTrue(store.record(seriesId: 200, novelId: 2000, liveScope: scopeA, updatedAtMs: 2_000))

        // Import backup into Account A:
        // - series 100 keeps newer local 1005 (8_000 >= 5_000)
        // - series 200 upgrades from older local 2000 (2_000) to backup 2001 (6_000)
        // - Account B remains completely untouched!
        XCTAssertTrue(store.mergeFromBackupJSONIfPresent(exportedData, scope: scopeA))
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 100, scope: scopeA)?.novelId, 1005)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 200, scope: scopeA)?.novelId, 2001)
        XCTAssertEqual(store.lastReadEntry(forSeriesId: 900, scope: scopeB)?.novelId, 9001)

        // Re-importing the exact same backup is idempotent (`didMutate == false`).
        XCTAssertFalse(store.mergeFromBackupJSONIfPresent(exportedData, scope: scopeA))
    }

    func testBrowsingStatsClearEpochRejectsStaleWritesAndDemoSeedHasNoR18Tag() throws {
        let demoLoc = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("demo_stats_seed"), demoMode: true)
        let demoStats = BrowsingStatsStore(locations: demoLoc)
        defer { demoStats.close() }

        let demoAccount = BrowsingStatsAccountScope.key(forUserId: "999999")
        demoStats.seedDemoStatsIfNeeded(targetAccountKey: demoAccount)
        let seededSnap = try demoStats.buildSnapshot(accountKey: demoAccount, scope: .all, hideR18: false)
        XCTAssertGreaterThan(seededSnap.totalUniqueWorks, 0)
        for tag in seededSnap.topTags {
            XCTAssertFalse(tag.name.uppercased().contains("R-18"), "Demo seed must never inject R-18 tag text: \(tag.name)")
            XCTAssertFalse((tag.translatedName ?? "").uppercased().contains("R-18"))
        }

        // Verify clearEpochSnapshot blocks late pre-clear tasks through real business entry points
        // (`recordArtworkView`, `recordNovelView`, `recordUsageSession`) AND isolates per-account clears.
        let liveLoc = StorageLocations(documentsDirectory: tempRoot.appendingPathComponent("epoch_guard"), demoMode: false)
        let stats = BrowsingStatsStore(locations: liveLoc)
        let history = IllustHistoryStore(locations: liveLoc)
        defer { stats.close(); history.close() }

        let sampleIllust = PixivIllust(
            id: 42,
            title: "Sample",
            imageUrls: PixivImageUrls(squareMedium: "https://i.pximg.net/42.jpg", medium: "https://i.pximg.net/42.jpg", large: ""),
            user: PixivUser(id: 7, name: "Artist")
        )
        let sampleNovel = PixivNovel(
            id: 84,
            title: "NovelSample",
            imageUrls: PixivImageUrls(squareMedium: "", medium: "", large: ""),
            textLength: 1500,
            user: PixivUser(id: 9, name: "Author")
        )

        // 1) Per-account clear (`clearAccount("user:1")`) rejects stale `user:1` artwork/novel writes
        //    while allowing concurrent `user:2` writes captured before `user:1` was cleared!
        let snapA = stats.clearEpochSnapshot(forAccountKey: "user:1")
        let snapB = stats.clearEpochSnapshot(forAccountKey: "user:2")
        try stats.clearAccount("user:1")

        XCTAssertFalse(try stats.recordArtworkView(accountKey: "user:1", illust: sampleIllust, expectedClearSnapshot: snapA))
        XCTAssertFalse(try stats.recordNovelView(accountKey: "user:1", novel: sampleNovel, expectedClearSnapshot: snapA))
        XCTAssertFalse(try stats.hasAnyData(accountKey: "user:1"))

        XCTAssertTrue(try stats.recordArtworkView(accountKey: "user:2", illust: sampleIllust, expectedClearSnapshot: snapB))
        XCTAssertTrue(try stats.recordNovelView(accountKey: "user:2", novel: sampleNovel, expectedClearSnapshot: snapB))
        XCTAssertTrue(try stats.hasAnyData(accountKey: "user:2"))

        // 2) Global `clearAll()` rejects stale writes across ALL accounts through business entry points.
        let preAllSnapB = stats.clearEpochSnapshot(forAccountKey: "user:2")
        let preHistEpoch = history.currentClearEpoch
        try stats.clearAll()
        try history.deleteAll()

        XCTAssertFalse(try stats.recordArtworkView(accountKey: "user:2", illust: sampleIllust, expectedClearSnapshot: preAllSnapB))
        XCTAssertFalse(try stats.recordNovelView(accountKey: "user:2", novel: sampleNovel, expectedClearSnapshot: preAllSnapB))
        try stats.recordUsageSession(
            accountKey: "user:2",
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: Date(timeIntervalSince1970: 1_600),
            expectedClearSnapshot: preAllSnapB
        )
        XCTAssertFalse(try stats.hasAnyDataAcrossAllAccounts())

        _ = try history.insert(
            IllustHistoryRecord(illustId: 42, userId: 7, pictureUrl: "https://i.pximg.net/42.jpg", title: "Stale", userName: "A", time: 100),
            expectedClearEpoch: preHistEpoch
        )
        XCTAssertTrue(try history.all().isEmpty)
    }

    func testLegacyCriticalKeyMigrationAndSauceNaoVaultFailureSafety() {
        let suite = "com.duke486.pixap.critkeys.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(0xFF112233, forKey: "flutter.seed_color")
        defaults.set(true, forKey: "flutter.nsfw_mask")
        defaults.set(240, forKey: "flutter.cross_adapt_width")
        defaults.set(320, forKey: "flutter.h_cross_adapt_width")
        defaults.set(true, forKey: "flutter.did_show_multi_page_jump_guide")
        defaults.set(false, forKey: "flutter.anonymous_usage_counting_enabled")
        defaults.set("  legacy_secret_key  ", forKey: "pixap.saucenao_api_key")

        let live = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: false)
        defer { live.setSauceNaoVaultOverrideForTesting(nil) }
        XCTAssertEqual(live.seedColorARGB, 0xFF112233)
        XCTAssertTrue(live.nsfwAppSwitcherMask)
        XCTAssertEqual(live.crossAdaptWidth, 240)
        XCTAssertEqual(live.hCrossAdaptWidth, 320)
        XCTAssertTrue(live.didShowMultiPageJumpGuide)
        XCTAssertFalse(live.anonymousUsageCountingEnabled)

        // Legacy plaintext `pixap.saucenao_api_key` migrates into vault and removes plaintext defaults key.
        XCTAssertEqual(live.sauceNaoApiKey, "legacy_secret_key")
        XCTAssertNil(defaults.object(forKey: "pixap.saucenao_api_key"))

        XCTAssertTrue(live.updateSauceNaoApiKey("updated_vault_key"))
        XCTAssertEqual(live.sauceNaoApiKey, "updated_vault_key")
        XCTAssertNil(defaults.object(forKey: "pixap.saucenao_api_key"))

        // Simulated Keychain failure: save & clear must return `false`, preserve existing vault key,
        // distinguish transient read failure from not-found, and NEVER downgrade to plaintext `UserDefaults`.
        final class SimulatedKeychainBox: @unchecked Sendable {
            var stored: String? = "persisted_key"
            var shouldFailReads = false
            var shouldFailWrites = true
        }
        let box = SimulatedKeychainBox()
        live.setSauceNaoVaultOverrideForTesting(.init(
            read: {
                if box.shouldFailReads { return .failure(-25308) }
                if let s = box.stored, !s.isEmpty { return .value(s) }
                return .notFound
            },
            write: { next in
                guard !box.shouldFailWrites else { return false }
                box.stored = next.isEmpty ? nil : next
                return true
            }
        ))
        XCTAssertFalse(live.updateSauceNaoApiKey("new_key_during_outage"))
        XCTAssertNil(defaults.object(forKey: "pixap.saucenao_api_key"), "Must never downgrade failed Keychain write to plaintext UserDefaults")
        XCTAssertEqual(live.sauceNaoApiKey, "persisted_key")

        // Even when Keychain temporarily fails to read (`loadSauceNaoApiKey` returns `""`),
        // an explicit delete (`""`) must STILL attempt deletion and report `false` if delete fails!
        box.shouldFailReads = true
        defaults.set("stale_legacy_should_not_migrate_on_read_error", forKey: "pixap.saucenao_api_key")
        XCTAssertEqual(live.sauceNaoApiKey, "", "Transient Keychain read failure must not resurrect stale legacy plaintext")
        XCTAssertFalse(live.updateSauceNaoApiKey(""), "Delete during Keychain outage must return false, never short-circuit to true")

        box.shouldFailReads = false
        box.shouldFailWrites = false
        XCTAssertTrue(live.updateSauceNaoApiKey(""))
        XCTAssertEqual(live.sauceNaoApiKey, "")
        XCTAssertNil(defaults.object(forKey: "pixap.saucenao_api_key"))

        let demo = AppSettingsStore(defaults: defaults, appGroupDefaults: defaults, isDemoMode: true)
        XCTAssertEqual(demo.sauceNaoApiKey, "")
        XCTAssertTrue(demo.updateSauceNaoApiKey("demo_only_key"))
        XCTAssertEqual(demo.sauceNaoApiKey, "demo_only_key")
        XCTAssertEqual(live.sauceNaoApiKey, "")
    }

    func testIllustHistoryBookmarkPersistenceAccountIsolationRaceGuardAndCleanup() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-history-bm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let locations = StorageLocations(documentsDirectory: dir, demoMode: false, appGroupDirectory: nil, cachesDirectory: dir)
        let store = IllustHistoryStore(locations: locations)

        // 1) Existing history item bookmarked directly on History card survives close + reopen (Issue #5).
        let rec101 = IllustHistoryRecord(
            illustId: 101,
            userId: 7,
            pictureUrl: "https://i.pximg.net/101.jpg",
            title: "Artwork 101",
            userName: "Artist",
            time: 1_000
        )
        _ = try store.insert(rec101, accountKey: "user:100", isBookmarked: false)
        XCTAssertEqual(try store.bookmarkStates(forAccountKey: "user:100")[101], false)

        // Toggling bookmark on a non-history artwork does not create a history row or leak bookmark state.
        try store.setBookmarkState(illustId: 999, isBookmarked: true, accountKey: "user:100")
        XCTAssertNil(try store.bookmarkStates(forAccountKey: "user:100")[999])
        XCTAssertEqual(try store.all().map(\.illustId), [101])

        // Toggling bookmark on artwork #101 persists for user:100 without leaking into user:200 or guest.
        try store.setBookmarkState(illustId: 101, isBookmarked: true, accountKey: "user:100")
        XCTAssertEqual(try store.bookmarkStates(forAccountKey: "user:100")[101], true)
        XCTAssertNil(try store.bookmarkStates(forAccountKey: "user:200")[101])
        XCTAssertNil(try store.bookmarkStates(forAccountKey: BrowsingStatsAccountScope.guestKey)[101])

        // Simulate app restart (close + fresh IllustHistoryStore instance).
        store.close()
        let reopened = IllustHistoryStore(locations: locations)
        defer { reopened.close() }
        XCTAssertEqual(try reopened.bookmarkStates(forAccountKey: "user:100")[101], true)
        XCTAssertNil(try reopened.bookmarkStates(forAccountKey: "user:200")[101])

        // 2) Race guard: user opens brand-new artwork #202 (initial isBookmarked == false, capturedSeq = s1),
        // immediately taps heart before delayed `recordHistory` runs -> delayed `insert` must NOT clobber true!
        let olderSeq = reopened.captureBookmarkMutationSequence()
        try reopened.setBookmarkState(illustId: 202, isBookmarked: true, accountKey: "user:100")
        let rec202 = IllustHistoryRecord(
            illustId: 202,
            userId: 8,
            pictureUrl: "https://i.pximg.net/202.jpg",
            title: "Artwork 202",
            userName: "Artist 2",
            time: 2_000
        )
        _ = try reopened.insert(rec202, accountKey: "user:100", isBookmarked: false, capturedMutationSeq: olderSeq)
        XCTAssertEqual(try reopened.bookmarkStates(forAccountKey: "user:100")[202], true)

        // 3) `syncBookmarkStates` updates only existing history rows and respects `capturedMutationSeq`.
        let staleSyncSeq = reopened.captureBookmarkMutationSequence()
        try reopened.setBookmarkState(illustId: 101, isBookmarked: false, accountKey: "user:100")
        try reopened.syncBookmarkStates(
            [(101, true), (202, false), (303, true)],
            accountKey: "user:100",
            capturedMutationSeq: staleSyncSeq
        )
        let afterStaleSync = try reopened.bookmarkStates(forAccountKey: "user:100")
        XCTAssertEqual(afterStaleSync[101], false, "Stale feed sync must not overwrite newer explicit unbookmark")
        XCTAssertEqual(afterStaleSync[202], false, "Non-stale sync updates existing history artwork")
        XCTAssertNil(afterStaleSync[303], "Sync must never store bookmark states for artworks outside history")

        // 4) Deleting a single history item or clearing all history purges associated bookmark states.
        try reopened.delete(illustId: 202)
        XCTAssertNil(try reopened.bookmarkStates(forAccountKey: "user:100")[202])
        try reopened.setBookmarkState(illustId: 101, isBookmarked: true, accountKey: "user:100")
        try reopened.deleteAll()
        XCTAssertTrue(try reopened.bookmarkStates(forAccountKey: "user:100").isEmpty)
    }

    func testPixivAPIClientBookmarkMutationPersistsToHistoryStoreAndNotifiesAcrossRestart() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap-rt-bm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let suite = "com.duke486.pixap.rtbm.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let runtime1 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir
        )
        let accountKey = try XCTUnwrap(runtime1.auth.activeScopeSnapshot.persistenceAccountKey)

        // Seed artwork #2 (not initially bookmarked in DemoCatalog) into browsing history.
        _ = try runtime1.historyStore.insert(
            IllustHistoryRecord(
                illustId: 2,
                userId: 1,
                pictureUrl: "demo://art-02",
                title: "Demo Artwork 2",
                userName: "Demo Artist",
                time: 5_000
            ),
            accountKey: accountKey,
            isBookmarked: false
        )

        let exp = expectation(description: "Bookmark notification posted")
        final class Box: @unchecked Sendable {
            var illustId: Int?
            var isBookmarked: Bool?
        }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .pixapIllustBookmarkDidChange,
            object: nil,
            queue: .main
        ) { note in
            if (note.userInfo?["illustId"] as? Int) == 2 {
                box.illustId = note.userInfo?["illustId"] as? Int
                box.isBookmarked = note.userInfo?["isBookmarked"] as? Bool
                exp.fulfill()
            }
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let newState = try await runtime1.toggleBookmark(illustId: 2, currentlyBookmarked: false)
        XCTAssertTrue(newState)
        await fulfillment(of: [exp], timeout: 2.0)
        XCTAssertEqual(box.illustId, 2)
        XCTAssertEqual(box.isBookmarked, true)

        // Simulate full app restart with a brand-new `PixAPRuntime` pointing at the same documents dir.
        runtime1.closeAllDatabases()
        let runtime2 = PixAPRuntime(
            demoModeOverride: true,
            defaults: defaults,
            documentsDirectory: dir,
            appGroupDirectory: nil,
            cachesDirectory: dir
        )
        defer { runtime2.closeAllDatabases() }

        let restartedKey = try XCTUnwrap(runtime2.auth.activeScopeSnapshot.persistenceAccountKey)
        XCTAssertEqual(restartedKey, accountKey)
        let persisted = try runtime2.historyStore.bookmarkStates(forAccountKey: restartedKey)
        XCTAssertEqual(persisted[2], true, "Bookmarked state toggled on history card must survive app restart")
    }

    func testNewPreferenceDefaultsAndFullBackupRoundTrip() throws {
        let suiteA = "com.duke486.pixap.newprefs.a.\(UUID().uuidString)"
        let suiteB = "com.duke486.pixap.newprefs.b.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
        }

        let storeA = AppSettingsStore(defaults: defaultsA, appGroupDefaults: defaultsA, isDemoMode: false)
        XCTAssertFalse(storeA.detailArtworkAvoidStatusBar)
        XCTAssertFalse(storeA.longPressDirectDownload)
        XCTAssertTrue(storeA.saveImageEmbedMetadata)
        XCTAssertEqual(storeA.saveImageMetadataFieldOrder, ImageMetadataField.defaultOrder)
        XCTAssertEqual(storeA.orderedEnabledImageMetadataFields, [.title, .translatedTitle, .illustId, .part])

        storeA.detailArtworkAvoidStatusBar = true
        storeA.longPressDirectDownload = true
        storeA.saveImageEmbedMetadata = false
        storeA.saveImageMetadataFieldOrder = [.artworkUrl, .userId, .title, .part, .illustId, .translatedTitle]
        storeA.saveImageMetadataEnabledFields = [.artworkUrl, .title, .userId]
        XCTAssertEqual(storeA.orderedEnabledImageMetadataFields, [.artworkUrl, .userId, .title])

        let backup = try storeA.exportFullBackupJSON()
        let storeB = AppSettingsStore(defaults: defaultsB, appGroupDefaults: defaultsB, isDemoMode: false)
        _ = try storeB.importFullBackupJSON(backup)

        XCTAssertTrue(storeB.detailArtworkAvoidStatusBar)
        XCTAssertTrue(storeB.longPressDirectDownload)
        XCTAssertFalse(storeB.saveImageEmbedMetadata)
        XCTAssertEqual(storeB.saveImageMetadataFieldOrder, [.artworkUrl, .userId, .title, .part, .illustId, .translatedTitle])
        XCTAssertEqual(storeB.orderedEnabledImageMetadataFields, [.artworkUrl, .userId, .title])
    }

    func testWidgetHideTextProvisioningExtractionAndBackupRoundTrip() throws {
        let suiteA = "com.duke486.pixap.widgetprefs.a.\(UUID().uuidString)"
        let suiteB = "com.duke486.pixap.widgetprefs.b.\(UUID().uuidString)"
        let groupSuite = "com.duke486.pixap.widgetprefs.group.\(UUID().uuidString)"
        let defaultsA = UserDefaults(suiteName: suiteA)!
        let defaultsB = UserDefaults(suiteName: suiteB)!
        let groupDefaults = UserDefaults(suiteName: groupSuite)!
        defer {
            defaultsA.removePersistentDomain(forName: suiteA)
            defaultsB.removePersistentDomain(forName: suiteB)
            groupDefaults.removePersistentDomain(forName: groupSuite)
        }

        let storeA = AppSettingsStore(defaults: defaultsA, appGroupDefaults: groupDefaults, isDemoMode: false)
        XCTAssertFalse(storeA.widgetHideText)
        XCTAssertEqual(groupDefaults.bool(forKey: "widget_hide_text"), false)
        XCTAssertEqual(groupDefaults.string(forKey: "widget_illust_type"), "recom")

        storeA.widgetHideText = true
        storeA.widgetIllustType = "rank"
        XCTAssertTrue(storeA.widgetHideText)
        XCTAssertTrue(GlanceIllustStore.isWidgetHideTextEnabled(appGroupIdentifier: groupSuite))
        XCTAssertEqual(groupDefaults.string(forKey: "widget_illust_type"), "rank")

        let backup = try storeA.exportFullBackupJSON()
        let storeB = AppSettingsStore(defaults: defaultsB, appGroupDefaults: groupDefaults, isDemoMode: false)
        _ = try storeB.importFullBackupJSON(backup)
        XCTAssertTrue(storeB.widgetHideText)
        XCTAssertEqual(storeB.widgetIllustType, "rank")

        // Explicit `false` in backup must overwrite a target store that previously had `widgetHideText == true`,
        // while a legacy backup missing `widgetHideText` leaves default / existing compatibility intact.
        storeA.widgetHideText = false
        let explicitFalseBackup = try storeA.exportFullBackupJSON()
        XCTAssertTrue(storeB.widgetHideText)
        _ = try storeB.importFullBackupJSON(explicitFalseBackup)
        XCTAssertFalse(storeB.widgetHideText, "Explicit false in V3 backup must restore widgetHideText = false")

        var rawJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        if var v3Dict = rawJSON["v3Fields"] as? [String: Any] {
            v3Dict.removeValue(forKey: "widgetHideText")
            rawJSON["v3Fields"] = v3Dict
        }
        let legacyBackupData = try JSONSerialization.data(withJSONObject: rawJSON)
        let suiteC = "com.duke486.pixap.widgetprefs.c.\(UUID().uuidString)"
        let defaultsC = UserDefaults(suiteName: suiteC)!
        defer { defaultsC.removePersistentDomain(forName: suiteC) }
        let storeC = AppSettingsStore(defaults: defaultsC, appGroupDefaults: groupDefaults, isDemoMode: false)
        _ = try storeC.importFullBackupJSON(legacyBackupData)
        XCTAssertFalse(storeC.widgetHideText)

        // Verify CMS-wrapped `embedded.mobileprovision` entitlement extraction (including leading decoy XML plist).
        let mockCMS = Data([0x30, 0x82, 0x01, 0x00])
            + Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>Decoy</key><string>ignore</string></dict></plist>
            """.utf8)
            + Data([0x12, 0x34])
            + Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0">
            <dict>
                <key>Entitlements</key>
                <dict>
                    <key>com.apple.security.application-groups</key>
                    <array>
                        <string>group.com.duke486.pixez.ipad.TEAM9988</string>
                        <string>group.custom.fallback</string>
                    </array>
                </dict>
            </dict>
            </plist>
            """.utf8)
            + Data([0x00, 0xFF])
        let extracted = StorageLocations.extractAppGroupsFromProvisioningProfileData(mockCMS)
        XCTAssertEqual(extracted, ["group.com.duke486.pixez.ipad.TEAM9988", "group.custom.fallback"])

        // Verify deterministic intersection & anti-leak App Group selection across Main App and Widget Extension.
        let appSide = ["group.pixap.mainonly", "group.other.unrelated", "group.com.duke486.pixez.ipad.TEAM1"]
        let extSideReversed = ["group.com.duke486.pixez.ipad.TEAM1", "group.pixap.widgetonly", "group.other.unrelated"]
        let pickedFromApp = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: appSide,
            extensionCandidates: extSideReversed,
            isAccessible: { _ in true }
        )
        let pickedFromExt = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: extSideReversed,
            extensionCandidates: appSide,
            isAccessible: { _ in true }
        )
        XCTAssertEqual(pickedFromApp, "group.com.duke486.pixez.ipad.TEAM1")
        XCTAssertEqual(pickedFromExt, pickedFromApp, "Both processes must converge on the exact same group regardless of order")

        // Single-sided unrelated group MUST NOT be selected to prevent leaking artwork/account data.
        let unrelatedSingleSide = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.unrelated.thirdparty"],
            extensionCandidates: [],
            isAccessible: { _ in true }
        )
        XCTAssertNil(unrelatedSingleSide)

        // Disjoint app vs extension groups MUST return nil rather than silently writing to mismatched containers.
        let disjoint = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.com.duke486.pixez.ipad.a"],
            extensionCandidates: ["group.com.duke486.pixez.ipad.b"],
            isAccessible: { _ in true }
        )
        XCTAssertNil(disjoint)

        // Two sides intersecting ONLY on an unrelated shared profile group MUST return nil (no leak into unrelated group).
        let onlyUnrelatedIntersection = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.com.duke486.pixez.ipad.a", "group.other.shared"],
            extensionCandidates: ["group.com.duke486.pixez.ipad.b", "group.other.shared"],
            isAccessible: { _ in true }
        )
        XCTAssertNil(onlyUnrelatedIntersection, "Unrelated shared profile groups must never be selected")

        // Official group present ONLY on one side while the other side lists a different group MUST return nil.
        let oneSidedOfficial = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: [StorageLocations.defaultAppGroupIdentifier],
            extensionCandidates: ["group.com.duke486.pixez.ipad.OTHERTEAM"],
            isAccessible: { $0 == StorageLocations.defaultAppGroupIdentifier }
        )
        XCTAssertNil(oneSidedOfficial, "One-sided official group must not bypass intersection check")

        // Explicit sideload ALTAppGroups present on BOTH app and extension is trusted and selected deterministically.
        let explicitAltMapped = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: .init(altAppGroups: ["group.sidestore.mapped.xyz"], profileAppGroups: ["group.unrelated.a"]),
            extensionCandidates: .init(altAppGroups: ["group.sidestore.mapped.xyz"], profileAppGroups: ["group.unrelated.b"]),
            isAccessible: { _ in true }
        )
        XCTAssertEqual(explicitAltMapped, "group.sidestore.mapped.xyz")

        // Single-sided missing metadata MUST NOT trust a non-official candidate from the other side.
        let singleSideNonOfficial = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.com.duke486.pixez.ipad.TEAM1"],
            extensionCandidates: [],
            isAccessible: { _ in true }
        )
        XCTAssertNil(singleSideNonOfficial, "Missing extension metadata must reject non-official single-sided candidates")

        // Spoofed substring containing `com.duke486.pixez` MUST be rejected even if present on both sides.
        let spoofedSubstring = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.evil.com.duke486.pixez.spoof"],
            extensionCandidates: ["group.evil.com.duke486.pixez.spoof"],
            isAccessible: { _ in true }
        )
        XCTAssertNil(spoofedSubstring, "Spoofed substring groups must be rejected")

        // Valid single-segment team-prefixed canonical variant on both sides is accepted.
        let teamPrefixedCanonical = StorageLocations.selectSharedAppGroupIdentifier(
            appCandidates: ["group.TEAM123.com.duke486.pixez.ipad"],
            extensionCandidates: ["group.TEAM123.com.duke486.pixez.ipad"],
            isAccessible: { _ in true }
        )
        XCTAssertEqual(teamPrefixedCanonical, "group.TEAM123.com.duke486.pixez.ipad")

        // Verify 8 artworks across all 5 WidgetFamily slots produce 5 distinct leading artworks at any 30-min slot,
        // and tapping manual refresh AFTER advancing to the 2nd entry (slot + 1) strictly moves away from entry #2!
        let eightIds = [101, 202, 303, 404, 505, 606, 707, 808]
        var leadingSet = Set<Int>()
        for slot in 0..<5 {
            let timelineAtSlot100 = GlanceIllustStore.rotateWidgetCandidates(
                eightIds,
                idExtractor: { $0 },
                familySlot: slot,
                familyCount: 5,
                slot30Min: 100,
                manualRefreshNonce: 0
            )
            // After 30 minutes (slot 101), the widget is displaying entry #2 of the slot-100 timeline: `timelineAtSlot100[1]`.
            let currentlyDisplayedAtSlot101 = timelineAtSlot100[1]
            let afterManualRefreshAtSlot101 = GlanceIllustStore.rotateWidgetCandidates(
                eightIds,
                idExtractor: { $0 },
                familySlot: slot,
                familyCount: 5,
                slot30Min: 101,
                manualRefreshNonce: 1
            )
            leadingSet.insert(timelineAtSlot100[0])
            XCTAssertNotEqual(
                afterManualRefreshAtSlot101[0],
                currentlyDisplayedAtSlot101,
                "Manual refresh after 30 min (when entry #2 is on screen) must strictly advance away from the displayed artwork"
            )
            XCTAssertEqual(
                afterManualRefreshAtSlot101[0],
                timelineAtSlot100[2],
                "Absolute 30-min slot + nonce must step deterministically from entry #2 to entry #3"
            )
        }
        XCTAssertEqual(leadingSet.count, 5, "All 5 WidgetFamily sizes must display distinct leading artworks when 8 thumbnails exist")

        // Cross-UTC-day boundary verification (slot 47 -> 48 and 95 -> 96):
        // Evaluating each entry at its own absolute 30-min slot keeps all 5 widget families distinct
        // and guarantees manual refresh strictly advances even right across UTC midnight.
        for boundarySlot in [Int64(48), Int64(96)] {
            var crossMidnightLeading = Set<Int>()
            for familySlot in 0..<5 {
                let atBoundary = GlanceIllustStore.rotateWidgetCandidates(
                    eightIds,
                    idExtractor: { $0 },
                    familySlot: familySlot,
                    familyCount: 5,
                    slot30Min: boundarySlot,
                    manualRefreshNonce: 0
                )
                let afterRefreshAtBoundary = GlanceIllustStore.rotateWidgetCandidates(
                    eightIds,
                    idExtractor: { $0 },
                    familySlot: familySlot,
                    familyCount: 5,
                    slot30Min: boundarySlot,
                    manualRefreshNonce: 1
                )
                crossMidnightLeading.insert(atBoundary[0])
                XCTAssertNotEqual(
                    afterRefreshAtBoundary[0],
                    atBoundary[0],
                    "Manual refresh at UTC midnight boundary slot \(boundarySlot) must strictly advance"
                )
            }
            XCTAssertEqual(
                crossMidnightLeading.count,
                5,
                "All 5 WidgetFamily sizes must remain distinct at UTC midnight boundary slot \(boundarySlot)"
            )
        }

        // Verify `BucketThumbnailState`, 0-byte BLOB rejection, settings-parity commit token, and `retire()`.
        let dbPath = tempRoot.appendingPathComponent("widget_thumb_check.db").path
        let glance = GlanceIllustStore(databasePath: dbPath, appGroupDefaults: groupDefaults)
        GlanceIllustStore.syncSharedActiveOwner(userId: "1", glanceDatabasePath: dbPath, appGroupDefaults: groupDefaults)
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty)

        // 0-byte BLOB must still count as `.empty` so seeding heals it.
        try glance.replaceSource(
            type: "rank",
            entries: [
                GlanceIllustRecord(
                    illustId: 101,
                    userId: 1,
                    pictureUrl: "https://i.pximg.net/a.jpg",
                    type: "rank",
                    title: "T",
                    thumbnail: Data()
                )
            ],
            ownerScope: "u:1"
        )
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .empty)
        XCTAssertFalse(glance.hasThumbnailRecords(type: "rank"))

        try glance.replaceSource(
            type: "rank",
            entries: [
                GlanceIllustRecord(
                    illustId: 102,
                    userId: 1,
                    pictureUrl: "https://i.pximg.net/b.jpg",
                    type: "rank",
                    title: "T2",
                    thumbnail: Data([0xFF, 0xD8, 0xFF, 0xD9])
                )
            ],
            ownerScope: "u:1"
        )
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .populated)
        XCTAssertTrue(glance.hasThumbnailRecords(type: "rank"))

        // Timeline commit token must enforce `widget_hide_text` and (when following app setting) `widget_illust_type`.
        groupDefaults.set("rank", forKey: "widget_illust_type")
        groupDefaults.set(false, forKey: "widget_hide_text")
        let followToken = glance.withWidgetReadSessionValidatingCommit(
            type: "rank",
            followsAppSource: true,
            hideText: false
        ) { _, _, token in token }
        let pinnedToken = glance.withWidgetReadSessionValidatingCommit(
            type: "rank",
            followsAppSource: false,
            hideText: false
        ) { _, _, token in token }
        XCTAssertTrue(glance.isTimelineCommitAuthorized(followToken))
        XCTAssertTrue(glance.isTimelineCommitAuthorized(pinnedToken))

        // Changing global source invalidates `followsAppSource` token, while pinned widget remains valid!
        groupDefaults.set("recom", forKey: "widget_illust_type")
        XCTAssertFalse(glance.isTimelineCommitAuthorized(followToken))
        XCTAssertTrue(glance.isTimelineCommitAuthorized(pinnedToken))

        // Changing `widget_hide_text` invalidates BOTH follow-app and pinned tokens!
        groupDefaults.set(true, forKey: "widget_hide_text")
        XCTAssertFalse(glance.isTimelineCommitAuthorized(pinnedToken))

        // Retiring `GlanceIllustStore` blocks reopening or mutating the database.
        glance.retire()
        XCTAssertEqual(glance.bucketThumbnailState(type: "rank"), .unavailable)
        XCTAssertThrowsError(try glance.replaceSource(type: "rank", entries: [], ownerScope: "u:1"))
    }
}
