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
}
