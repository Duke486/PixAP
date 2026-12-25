import XCTest
@testable import PixAPCore

final class SmartContentFilterTests: XCTestCase {

    // MARK: - JunkContentScorer Tests

    func testAISiteAdNovelWithMultiSlashTagStuffingIsDirectKilled() {
        let evalLocal = JunkContentScorer.evaluateWork(
            title: "免费无限制AI写作体验",
            caption: "最近发现这个AI站挺不错，可以试试：https://evil-promo-ai.xyz/invite?c=123",
            tags: ["原神/崩铁/蔚蓝档案/明日方舟", "AI写作/AI聊天/无限制/免费"],
            textLength: 120,
            totalBookmarks: 0,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(evalLocal.disposition, .blockLocal)
        XCTAssertGreaterThanOrEqual(evalLocal.score, JunkContentScorer.aiAssistedDirectKillThreshold)

        // Even with AI engine ON (raised direct-kill threshold), blatant spam is still direct-killed locally.
        let evalAI = JunkContentScorer.evaluateWork(
            title: "免费无限制AI写作体验",
            caption: "最近发现这个AI站挺不错，可以试试：https://evil-promo-ai.xyz/invite?c=123",
            tags: ["原神/崩铁/蔚蓝档案/明日方舟", "AI写作/AI聊天/无限制/免费"],
            textLength: 120,
            totalBookmarks: 0,
            isFollowed: false,
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(evalAI.disposition, .blockLocal)
    }

    func testLegitimateCreatorWithFanboxLinksAndCPTagsIsAllowed() {
        let eval = JunkContentScorer.evaluateWork(
            title: "落書きまとめ",
            caption: "FANBOXで差分公開中！ https://artist.fanbox.cc/posts/12345 Twitter: https://x.com/artist_demo BOOTH: https://artist.booth.pm",
            tags: ["オリジナル", "A/B", "A/B/C", "女の子"],
            textLength: nil,
            totalBookmarks: 12,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(eval.disposition, .allow)
        XCTAssertEqual(eval.score, 0)
    }

    func testFollowedAuthorIsAlwaysExempt() {
        let eval = JunkContentScorer.evaluateWork(
            title: "可以试试这个工具",
            caption: "推荐一下 https://random-blog.example.com",
            tags: ["A/B/C/D/E"],
            textLength: 80,
            totalBookmarks: 0,
            isFollowed: true,
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(eval.disposition, .allow)
        XCTAssertEqual(eval.score, 0)
    }

    func testBorderlineSuspiciousWorkEscalatesToAIWhenEnabled() {
        // Score ~62-70: above localOnlyBlockThreshold (60), below aiAssistedDirectKillThreshold (78)
        let evalLocal = JunkContentScorer.evaluateWork(
            title: "AI新站分享",
            caption: "免费体验链接 https://unknown-site.xyz",
            tags: ["原创"],
            textLength: nil,
            totalBookmarks: 10,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(evalLocal.disposition, .blockLocal)

        let evalAI = JunkContentScorer.evaluateWork(
            title: "AI新站分享",
            caption: "免费体验链接 https://unknown-site.xyz",
            tags: ["原创"],
            textLength: nil,
            totalBookmarks: 10,
            isFollowed: false,
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertGreaterThanOrEqual(evalAI.score, JunkContentScorer.localOnlyBlockThreshold)
        XCTAssertLessThan(evalAI.score, JunkContentScorer.aiAssistedDirectKillThreshold)
        XCTAssertEqual(evalAI.disposition, .needsAI)
    }

    func testObfuscatedDomainWithPromoIsBlocked() {
        let eval = JunkContentScorer.evaluateWork(
            title: "新入口",
            caption: "无限制对话非常好用，浏览器打开 foo点xyz 试试",
            tags: ["AI聊天"],
            textLength: 90,
            totalBookmarks: 0,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(eval.disposition, .blockLocal)
    }

    func testBlackMarketStorefrontNovelWithSubdomainCnIsDirectKilled() {
        let evalLocal = JunkContentScorer.evaluateWork(
            title: "三次元极品视频资源在线看",
            caption: "暗网稀缺资源全部可下载保存 24H自助下单发货 地址 a.b6v.cn",
            tags: ["三次元", "视频", "资源"],
            textLength: 251,
            totalBookmarks: 0,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(evalLocal.disposition, .blockLocal)
        XCTAssertGreaterThanOrEqual(evalLocal.score, JunkContentScorer.aiAssistedDirectKillThreshold)

        // Must ALSO direct-kill locally when AI engine is ON (raised threshold) and even when obfuscated
        let evalAI = JunkContentScorer.evaluateWork(
            title: "三次元视频合集",
            caption: "全部可 下载保存 24H自助下单发货 a.b6v[.]cn 在线看",
            tags: ["暗网", "极品"],
            textLength: 251,
            totalBookmarks: 1,
            isFollowed: false,
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(evalAI.disposition, .blockLocal)
        XCTAssertGreaterThanOrEqual(evalAI.score, JunkContentScorer.aiAssistedDirectKillThreshold)
    }

    func testLegitimateSchoolLifeAnimeNovelIsNotFalsePositive() {
        let eval = JunkContentScorer.evaluateWork(
            title: "放学后的高中生社团日常",
            caption: "写了一篇关于校服和青春日常的短篇同人小说，希望大家喜欢！",
            tags: ["オリジナル", "高中生", "校服", "青春"],
            textLength: 251,
            totalBookmarks: 2,
            isFollowed: false,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(eval.disposition, .allow)
        XCTAssertEqual(eval.score, 0)
    }

    // MARK: - OffensiveCommentFilter Context Tokenization Tests

    func testBenignSubstringAndCompoundWordsAreNotFalsePositives() {
        let benignSamples = [
            "学习平板画画真方便！",
            "What a classic masterpiece, love the assassin design!",
            "必死に描いた感じが伝わってきます、最高です！",
            "背景のゴミ箱の質感まで細かくてすごい",
            "이 작품이 새로운 시발점이 되길 응원합니다",
            "Nice garbage collection joke in the background lol",
            "这个垃圾桶画得也太精致了吧",
            "太好看了，老师多画点！",
        ]
        for sample in benignSamples {
            let eval = OffensiveCommentFilter.evaluate(
                commentText: sample,
                aiEngineEnabled: false,
                canUseRemoteAI: false
            )
            XCTAssertEqual(eval.disposition, .allow, "False positive on benign comment: \(sample)")
        }
    }

    func testMultilingualSevereAttacksAreDirectKilled() {
        let severeSamples = [
            "画得像屎一样赶紧退网吧",
            "纯纯傻逼东西",
            "死ね、二度と描くな",
            "kys trash artist",
            "씨발 이게 그림이냐",
            "去*死吧你",
        ]
        for sample in severeSamples {
            let evalLocal = OffensiveCommentFilter.evaluate(
                commentText: sample,
                aiEngineEnabled: false,
                canUseRemoteAI: false
            )
            XCTAssertEqual(evalLocal.disposition, .blockLocal, "Missed local severe attack: \(sample)")

            let evalAI = OffensiveCommentFilter.evaluate(
                commentText: sample,
                aiEngineEnabled: true,
                canUseRemoteAI: true
            )
            XCTAssertEqual(evalAI.disposition, .blockLocal, "Severe Tier-A attack should direct-kill even with AI ON: \(sample)")
        }
    }

    func testContextualTierBAttackBlocksLocallyAndEscalatesUnderAI() {
        let contextual = "你画的这是什么垃圾"
        let evalLocal = OffensiveCommentFilter.evaluate(
            commentText: contextual,
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(evalLocal.disposition, .blockLocal)
        XCTAssertEqual(evalLocal.tier, 2)

        let evalAI = OffensiveCommentFilter.evaluate(
            commentText: contextual,
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(evalAI.disposition, .needsAI)
    }

    // MARK: - AI Filter Engine JSON Decoder & Settings Gray-State Contract

    func testDecodeFusedFilterAndTranslationDecisions() {
        let raw = """
        ```json
        {"decisions":[
          {"n":1,"verdict":"allow","rule":"normal","t":"太棒了，画得好好！"},
          {"n":2,"verdict":"block","rule":"promo","t":"should be ignored"},
          {"n":3,"verdict":"allow","rule":"normal"}
        ]}
        ```
        """
        let decoded = AIContentFilterEngine.decodeDecisions(from: raw, expectedCount: 3)
        XCTAssertEqual(decoded.count, 3)
        XCTAssertEqual(decoded[1], AIFilterDecisionItem(blocked: false, rule: "normal", translation: "太棒了，画得好好！"))
        XCTAssertEqual(decoded[2], AIFilterDecisionItem(blocked: true, rule: "promo", translation: nil))
        XCTAssertEqual(decoded[3], AIFilterDecisionItem(blocked: false, rule: "normal", translation: nil))
    }

    func testAIFilterEngineGrayStateDisablesRuntimeEffectively() {
        let suiteName = "SmartContentFilterTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettingsStore(defaults: defaults, appGroupDefaults: nil)
        let readyRemote = TranslationConfigSnapshot(
            isEnabled: true,
            translateComments: true,
            novelAdvancedTranslationEnabled: false,
            novelMemoryRetentionDays: 7,
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            maxConcurrency: 8,
            targetLanguage: .zhCN,
            apiKey: "sk-test-key",
            isDemoMode: false
        )
        let unconfiguredRemote = TranslationConfigSnapshot(
            isEnabled: true,
            translateComments: true,
            novelAdvancedTranslationEnabled: false,
            novelMemoryRetentionDays: 7,
            baseURL: "https://api.deepseek.com",
            model: "deepseek-chat",
            maxConcurrency: 8,
            targetLanguage: .zhCN,
            apiKey: "",
            isDemoMode: false
        )

        // Stored AI engine switch is ON, but both filter switches are OFF -> grayed out & effectively disabled.
        settings.aiFilterEngineEnabled = true
        XCTAssertFalse(settings.isAIFilterEngineAvailable(translationSnapshot: readyRemote))
        XCTAssertFalse(settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: readyRemote))

        // Enable Junk filter -> available & effectively enabled when remote AI is configured.
        settings.filterJunkContentEnabled = true
        XCTAssertTrue(settings.isAIFilterEngineAvailable(translationSnapshot: readyRemote))
        XCTAssertTrue(settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: readyRemote))

        // If remote AI is missing API key (even if Apple offline is enabled), must be grayed out & disabled.
        XCTAssertFalse(settings.isAIFilterEngineAvailable(translationSnapshot: unconfiguredRemote))
        XCTAssertFalse(settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: unconfiguredRemote))
    }

    // MARK: - 3-Zone Viewport Removal Plan & Stats Formatting

    @MainActor
    func testViewportTrackerSkipsAboveAnimatesVisibleSilentsBelow() {
        let tracker = VerticalViewportVisibilityTracker()
        let ordered = [1, 2, 3, 4, 5, 6]

        // User scrolled down past 1 & 2; 3 & 4 are currently visible; 5 & 6 have not entered yet.
        tracker.didAppear(1)
        tracker.didAppear(2)
        tracker.didDisappear(1)
        tracker.didDisappear(2)
        tracker.didAppear(3)
        tracker.didAppear(4)

        let plan = tracker.planRemoval(blockedIDs: [1, 3, 6], orderedIDs: ordered)
        XCTAssertEqual(plan.skippedAbove, [1])
        XCTAssertEqual(plan.visibleToRemove, [3])
        XCTAssertEqual(plan.belowToRemove, [6])
        XCTAssertTrue(plan.shouldAnimate)

        // Pure below-viewport removal should NOT animate.
        let belowOnlyPlan = tracker.planRemoval(blockedIDs: [5, 6], orderedIDs: ordered)
        XCTAssertEqual(belowOnlyPlan.belowToRemove, [5, 6])
        XCTAssertFalse(belowOnlyPlan.shouldAnimate)
    }

    func testSmartFilterStatsStoreFormattingAndPersistence() {
        let suiteName = "SmartFilterStatsTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated defaults")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SmartFilterStatsStore(defaults: defaults)
        store.record(reviewed: 25, junkBlocked: 3, offensiveBlocked: 2, tokens: 1450)
        let snap = store.snapshot
        XCTAssertEqual(snap.totalReviewed, 25)
        XCTAssertEqual(snap.junkBlocked, 3)
        XCTAssertEqual(snap.offensiveBlocked, 2)
        XCTAssertEqual(snap.tokensUsed, 1450)
        XCTAssertEqual(SmartFilterStatsStore.formatCompact(0), "0")
        XCTAssertEqual(SmartFilterStatsStore.formatCompact(999), "999")
        XCTAssertEqual(SmartFilterStatsStore.formatCompact(1450), "1.4K")
        XCTAssertEqual(SmartFilterStatsStore.formatCompact(2_500_000), "2.5M")
    }

    func testRecentBlockedRecordsDiskPersistenceCapDeduplicationAndReset() {
        let suiteName = "SmartFilterRecordsTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated defaults")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_smart_filter_test_\(UUID().uuidString)", isDirectory: true)
        let recordsURL = tempDir.appendingPathComponent("records.json")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = SmartFilterStatsStore(defaults: defaults, recordsFileURL: recordsURL)

        // Record 105 distinct works (oldest 1..105) -> should cap at 100 newest (105 down to 6).
        for idx in 1...105 {
            store.recordBlockedWork(
                kind: idx % 2 == 0 ? .novel : .illust,
                id: idx,
                title: "Sample Work \(idx)",
                caption: idx % 3 == 0 ? "<b>Caption</b><br/>Line \(idx)" : ""
            )
        }
        // Record a comment (non-navigable, no secondaryText) and re-record work #100 to move it to top.
        store.recordBlockedComment(id: 9001, text: "Sample blocked comment text", category: .offensive)
        store.recordBlockedWork(kind: .novel, id: 100, title: "Updated Work 100", caption: "Updated caption")

        let loaded = store.loadRecentBlockedRecordsFromDisk()
        XCTAssertEqual(loaded.count, SmartFilterStatsStore.maxRecentRecords)
        XCTAssertEqual(loaded[0].id, "novel:100")
        XCTAssertEqual(loaded[0].primaryText, "Updated Work 100")
        XCTAssertEqual(loaded[0].secondaryText, "Updated caption")
        XCTAssertTrue(loaded[0].isNavigable)

        XCTAssertEqual(loaded[1].id, "comment:9001")
        XCTAssertEqual(loaded[1].kind, .comment)
        XCTAssertEqual(loaded[1].primaryText, "Sample blocked comment text")
        XCTAssertNil(loaded[1].secondaryText)
        XCTAssertFalse(loaded[1].isNavigable)

        // Verify HTML stripping in secondaryText on a work with HTML caption (e.g. #105, divisible by 3).
        let work105 = loaded.first(where: { $0.id == "illust:105" })
        XCTAssertEqual(work105?.secondaryText, "Caption Line 105")
        XCTAssertTrue(work105?.isNavigable == true)

        // Verify cross-instance direct disk read returns the exact same list.
        let freshStore = SmartFilterStatsStore(defaults: defaults, recordsFileURL: recordsURL)
        XCTAssertEqual(freshStore.loadRecentBlockedRecordsFromDisk().count, SmartFilterStatsStore.maxRecentRecords)

        // Reset clears counters + disk records file.
        store.record(reviewed: 10, junkBlocked: 2, offensiveBlocked: 1, tokens: 300)
        store.reset()
        XCTAssertEqual(store.snapshot, SmartFilterStatsStore.Snapshot(junkBlocked: 0, offensiveBlocked: 0, totalReviewed: 0, tokensUsed: 0))
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordsURL.path))
    }

    func testNormalEnglishSentencesDoNotTriggerObfuscatedDomainFalsePositives() {
        let samples = [
            "Loved the art. Me too!",
            "Great work. To be continued.",
            "Chapter 1. Run away!",
            "Drawn on iPad. Fun piece!",
            "See you next time. One more thing to share.",
        ]
        for sample in samples {
            let workEval = JunkContentScorer.evaluateWork(
                title: sample,
                caption: sample,
                tags: ["original"],
                textLength: 180,
                totalBookmarks: 0,
                isFollowed: false,
                aiEngineEnabled: false,
                canUseRemoteAI: false
            )
            XCTAssertEqual(workEval.disposition, .allow, "False positive on work English prose: \(sample)")
            XCTAssertEqual(workEval.score, 0, "Unexpected score on English prose: \(sample) -> \(workEval.reasons)")

            let commentEval = JunkContentScorer.evaluateComment(
                text: sample,
                aiEngineEnabled: false,
                canUseRemoteAI: false
            )
            XCTAssertEqual(commentEval.disposition, .allow, "False positive on comment English prose: \(sample)")
            XCTAssertEqual(commentEval.score, 0)
        }
    }

    func testNovelSeriesAuxiliaryIllustrationAndEpilogueChaptersAreAllowed() {
        let wallpaperEvalLocal = JunkContentScorer.evaluateWork(
            title: "插画桌布",
            caption: "本章为完结纪念插画桌布，喜欢可以保存做壁纸，感谢一路支持！",
            tags: ["原创", "插画"],
            textLength: 60,
            totalBookmarks: 2,
            isFollowed: false,
            hasSeries: true,
            seriesTitle: "星海物语",
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(wallpaperEvalLocal.disposition, .allow)
        XCTAssertEqual(wallpaperEvalLocal.score, 0)

        let epilogueEvalAI = JunkContentScorer.evaluateWork(
            title: "结语",
            caption: "全篇完结啦，感谢各位读者陪伴！下一部作品敬请期待。",
            tags: ["原创", "完结"],
            textLength: 120,
            totalBookmarks: 1,
            isFollowed: false,
            hasSeries: true,
            seriesTitle: "星海物语",
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(epilogueEvalAI.disposition, .allow)
        XCTAssertEqual(epilogueEvalAI.score, 0)
    }

    func testSmartFilterStatsStoreIsolatesDemoModeFromLiveDiskAndDefaults() {
        let suiteName = "SmartFilterDemoIsolationTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated defaults")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_smart_filter_demo_test_\(UUID().uuidString)", isDirectory: true)
        let recordsURL = tempDir.appendingPathComponent("records.json")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let modeLock = NSLock()
        nonisolated(unsafe) var isDemo = false
        let store = SmartFilterStatsStore(
            defaults: defaults,
            recordsFileURL: recordsURL,
            demoModeProvider: { modeLock.withLock { isDemo } }
        )

        // Write live data
        store.record(reviewed: 12, junkBlocked: 3, offensiveBlocked: 1, tokens: 500)
        store.recordBlockedWork(kind: .illust, id: 777, title: "Live Blocked Work", caption: "Live caption")
        XCTAssertEqual(store.loadRecentBlockedRecordsFromDisk().map(\.id), ["illust:777"])

        // Switch to DemoMode -> must see zero live data & writes stay strictly in memory
        modeLock.withLock { isDemo = true }
        XCTAssertEqual(store.snapshot, SmartFilterStatsStore.Snapshot(junkBlocked: 0, offensiveBlocked: 0, totalReviewed: 0, tokensUsed: 0))
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)

        store.record(reviewed: 5, junkBlocked: 1, offensiveBlocked: 0, tokens: 90)
        store.recordBlockedWork(kind: .novel, id: 888, title: "Demo Work", caption: "")
        XCTAssertEqual(store.snapshot.junkBlocked, 1)
        XCTAssertEqual(store.loadRecentBlockedRecordsFromDisk().map(\.id), ["novel:888"])

        // Switch back to Live -> live counters and live disk file are completely untouched by DemoMode
        modeLock.withLock { isDemo = false }
        XCTAssertEqual(store.snapshot.junkBlocked, 3)
        XCTAssertEqual(store.loadRecentBlockedRecordsFromDisk().map(\.id), ["illust:777"])
    }

    func testPixivisionSkipsSeasonalEffectOverlayImageForArtwork() {
        let html = """
        <article>
          <div class="am__work">
            <div class="am__work__info">
              <img src="https://i.pximg.net/user-profile/img/2025/08/11/avatar_170.png" class="am__work__uesr-icon" />
              <p class="am__work__user-name"><a href="https://www.pixiv.net/users/27736112">ArtistName</a></p>
              <h3 class="am__work__title"><a href="https://www.pixiv.net/artworks/138704692">Winter Scene</a></h3>
            </div>
            <div class="am__work__main">
              <a href="https://www.pixiv.net/artworks/138704692">
                <img src="https://source.pixiv.net/special/seasonal-effect-tag/pixiv-snow-2024/effect.png" class="am__work__illust am__work__illust--seasonal-effect-animation" />
                <img src="https://i.pximg.net/c/768x1200_80/img-master/img/2025/12/17/15/10/54/138704692_p0_master1200.jpg" class="am__work__illust " />
              </a>
            </div>
          </div>
        </article>
        """
        let detail = PixivisionClient.parseHTML(html, url: "https://www.pixivision.net/zh/a/12341", nsfwMode: "mask")
        XCTAssertEqual(detail.works.count, 1)
        XCTAssertEqual(detail.works.first?.id, 138704692)
        XCTAssertEqual(
            detail.works.first?.imageUrl,
            "https://i.pximg.net/c/768x1200_80/img-master/img/2025/12/17/15/10/54/138704692_p0_master1200.jpg"
        )
    }

    func testSubscriptionTagMatchAllDoesNotDropCreatorWorksAndRejectsMutedIllust() {
        let list = SubscriptionList(
            name: "Mixed",
            mode: .illust,
            tags: [SubscriptionTagItem(rawName: "TagA"), SubscriptionTagItem(rawName: "TagB")],
            creators: [SubscriptionCreatorItem(userId: 42, name: "Creator")],
            filter: SubscriptionFilterConfig(tagMatchMode: .all)
        )
        let creatorWork = PixivIllust(
            id: 1,
            title: "Creator Original",
            type: "illust",
            imageUrls: PixivImageUrls(squareMedium: "", medium: "", large: ""),
            caption: "",
            restrict: 0,
            user: PixivUser(id: 42, name: "Creator", account: "c", profileImageUrls: PixivProfileImageUrls(medium: "")),
            tags: [PixivTag(name: "UnrelatedTag")],
            tools: [],
            createDate: "2026-12-20T00:00:00+09:00",
            pageCount: 1,
            width: 800,
            height: 800,
            sanityLevel: 2,
            xRestrict: 0,
            metaSinglePage: PixivMetaSinglePage(originalImageUrl: nil),
            metaPages: [],
            totalView: 10,
            totalBookmarks: 5,
            isBookmarked: false,
            visible: true,
            isMuted: false,
            illustAIType: 1
        )
        // Creator source work should NOT be dropped by tagMatchMode == .all
        XCTAssertTrue(
            SubscriptionFeedFilterAndMixer.shouldIncludeIllust(
                creatorWork,
                list: list,
                muteSnapshot: nil,
                isTagSource: false
            )
        )
        // Tag source work lacking TagA & TagB IS dropped by tagMatchMode == .all
        XCTAssertFalse(
            SubscriptionFeedFilterAndMixer.shouldIncludeIllust(
                creatorWork,
                list: list,
                muteSnapshot: nil,
                isTagSource: true
            )
        )
        // Server-muted illust must always be rejected
        var mutedWork = creatorWork
        mutedWork.isMuted = true
        XCTAssertFalse(
            SubscriptionFeedFilterAndMixer.shouldIncludeIllust(
                mutedWork,
                list: list,
                muteSnapshot: nil,
                isTagSource: false
            )
        )
    }

    func testSmartFilterStatsStoreIsolatesAccountsAndVerifiesAsyncReset() async throws {
        let suiteName = "SmartFilterAccountIsolationTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to create isolated defaults")
            return
        }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pixap_smart_filter_acct_test_\(UUID().uuidString)", isDirectory: true)
        let baseURL = tempDir.appendingPathComponent("records.json")
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let scopeLock = NSLock()
        nonisolated(unsafe) var activeAccount = "user:1001"
        let store = SmartFilterStatsStore(
            defaults: defaults,
            recordsFileURL: baseURL,
            demoModeProvider: { false },
            accountKeyProvider: { scopeLock.withLock { activeAccount } }
        )

        // Account A records
        store.record(reviewed: 10, junkBlocked: 2, offensiveBlocked: 1, tokens: 200)
        store.recordBlockedWork(kind: .illust, id: 101, title: "Account A Blocked", caption: "")
        XCTAssertEqual(store.snapshot.junkBlocked, 2)
        XCTAssertEqual(store.loadRecentBlockedRecordsFromDisk().map(\.id), ["illust:101"])

        // Switch to Account B -> must NEVER see Account A's records or counters
        scopeLock.withLock { activeAccount = "user:2002" }
        XCTAssertEqual(store.snapshot, SmartFilterStatsStore.Snapshot(junkBlocked: 0, offensiveBlocked: 0, totalReviewed: 0, tokensUsed: 0))
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)

        // Writing with stale Account A explicit scope while Account B is active must be dropped
        store.record(reviewed: 4, junkBlocked: 1, forScope: SmartFilterScope(isDemo: false, accountKey: "user:1001"))
        store.recordBlockedWork(kind: .novel, id: 102, title: "Stale A", caption: "", forScope: SmartFilterScope(isDemo: false, accountKey: "user:1001"))
        XCTAssertEqual(store.snapshot.junkBlocked, 0)
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)

        // Account B records its own item and awaits verified reset
        store.record(reviewed: 3, junkBlocked: 1)
        store.recordBlockedComment(id: 501, text: "Account B Comment", category: .offensive)
        let asyncLoaded = await store.loadRecentBlockedRecordsAsync()
        XCTAssertEqual(asyncLoaded.map(\.id), ["comment:501"])

        try await store.resetAndVerify()
        XCTAssertEqual(store.snapshot.junkBlocked, 0)
        let afterReset = await store.loadRecentBlockedRecordsAsync()
        XCTAssertTrue(afterReset.isEmpty)

        // Switch back to Account A -> Account A's data remains intact
        scopeLock.withLock { activeAccount = "user:1001" }
        XCTAssertEqual(store.snapshot.junkBlocked, 2)
        XCTAssertEqual(store.loadRecentBlockedRecordsFromDisk().map(\.id), ["illust:101"])
    }

    func testAIFilterWorkCandidatePreservesHasSeriesWhenTitleEmpty() {
        let novelWithEmptySeriesTitle = PixivNovel(
            id: 555,
            title: "番外",
            caption: "短篇番外感谢支持",
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: "", medium: "", large: ""),
            createDate: "2026-12-20T00:00:00+09:00",
            tags: [PixivTag(name: "原创")],
            pageCount: 1,
            textLength: 90,
            user: PixivUser(id: 7, name: "Author", account: "a", profileImageUrls: PixivProfileImageUrls(medium: "")),
            series: .init(id: 9999, title: ""),
            isBookmarked: false,
            totalBookmarks: 1,
            totalView: 10,
            visible: true,
            totalComments: 0,
            isMuted: false,
            isMypixivOnly: false,
            isXRestricted: false,
            novelAIType: 1
        )
        let candidate = AIFilterWorkCandidate(novel: novelWithEmptySeriesTitle)
        XCTAssertTrue(candidate.hasSeries)
    }

    @MainActor
    func testTranslationSettingsStoreSharedInitializesWithoutDeadlock() {
        let store = TranslationSettingsStore.shared
        let snap = store.snapshot
        XCTAssertEqual(TranslationSnapshotBridge.current?.model, snap.model)
    }

    func testEnglishProseMissingSpacesCJKPeriodsAndBenignPhrasesAreNotFalsePositives() {
        let benignSamples = [
            "Read Part1.One day the protagonist meets her friend.",
            "This is ep2.Live stream recap and V2.Pro art notes.",
            "Finished my OC。To everyone who supported Ch1。One day later we reached the finale!",
            "今晚8点live画画，欢迎大家来聊聊天！",
            "Thank you . Me too! Joining an online community for line drawing and mtg fanart.",
        ]
        for sample in benignSamples {
            let workEval = JunkContentScorer.evaluateWork(
                title: "Chapter Note",
                caption: sample,
                tags: ["原创"],
                authorName: "Creator",
                textLength: 450,
                totalBookmarks: 2,
                isFollowed: false,
                hasSeries: true
            )
            XCTAssertEqual(workEval.disposition, .allow, "False positive on benign work caption: \(sample) (reasons: \(workEval.reasons))")

            let commentEval = JunkContentScorer.evaluateComment(text: sample)
            XCTAssertEqual(commentEval.disposition, .allow, "False positive on benign comment: \(sample) (reasons: \(commentEval.reasons))")
        }
    }

    func testUnreadableSmartFilterScopeFailsClosedWithoutWritingGuest() {
        let suite = "com.pixap.test.smartfilter.unreadable.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("smart_filter_unreadable_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempFile) }

        let store = SmartFilterStatsStore(
            defaults: defaults,
            recordsFileURL: tempFile,
            demoModeProvider: { false }
        )
        SmartFilterScopeBridge.updateAccountKey(nil)
        defer { SmartFilterScopeBridge.updateAccountKey("guest") }

        XCTAssertFalse(store.currentScope().isReadable)
        store.record(reviewed: 3, junkBlocked: 2)
        store.recordBlockedWork(kind: .novel, id: 777, title: "Hidden", caption: "")
        XCTAssertEqual(store.snapshot.totalReviewed, 0)
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)

        SmartFilterScopeBridge.updateAccountKey("guest")
        XCTAssertEqual(store.snapshot.totalReviewed, 0)
        XCTAssertTrue(store.loadRecentBlockedRecordsFromDisk().isEmpty)
    }

    func testCommentReferralInviteLinkWithExoticTLDIsDirectKilled() {
        let localEval = JunkContentScorer.evaluateComment(
            text: "runi.surf/newsmall?invite=OTHUOH",
            aiEngineEnabled: false,
            canUseRemoteAI: false
        )
        XCTAssertEqual(localEval.disposition, .blockLocal)
        XCTAssertTrue(localEval.reasons.contains("comment_referral_invite_url"))

        let aiEval = JunkContentScorer.evaluateComment(
            text: "runi.surf/newsmall?invite=OTHUOH",
            aiEngineEnabled: true,
            canUseRemoteAI: true
        )
        XCTAssertEqual(aiEval.disposition, .blockLocal)
    }

    func testMultilingualSlashLanguageTagOnNovelSeriesAuxiliaryChaptersIsNeverBlocked() {
        let cases: [(title: String, length: Int, bookmarks: Int)] = [
            ("結語", 305, 1),
            ("插畫桌布 2", 25, 0),
        ]
        for c in cases {
            let localEval = JunkContentScorer.evaluateWork(
                title: c.title,
                caption: "",
                tags: ["純愛", "中文/中国语/Chinese/中國語/中国語", "蘿莉"],
                authorName: "萌新陶嘉君",
                textLength: c.length,
                totalBookmarks: c.bookmarks,
                isFollowed: false,
                hasSeries: true,
                seriesTitle: "只爲途中與妳相見",
                aiEngineEnabled: false,
                canUseRemoteAI: false
            )
            XCTAssertEqual(localEval.disposition, .allow, "Must allow \(c.title) locally (score=\(localEval.score), reasons=\(localEval.reasons))")
            XCTAssertEqual(localEval.score, 0)

            let aiEval = JunkContentScorer.evaluateWork(
                title: c.title,
                caption: "",
                tags: ["純愛", "中文/中国语/Chinese/中國語/中国語", "蘿莉"],
                authorName: "萌新陶嘉君",
                textLength: c.length,
                totalBookmarks: c.bookmarks,
                isFollowed: false,
                hasSeries: true,
                seriesTitle: "只爲途中與妳相見",
                aiEngineEnabled: true,
                canUseRemoteAI: true
            )
            XCTAssertEqual(aiEval.disposition, .allow, "Must allow \(c.title) without wasting AI tokens (score=\(aiEval.score))")
            XCTAssertEqual(aiEval.score, 0)
        }
    }
}
