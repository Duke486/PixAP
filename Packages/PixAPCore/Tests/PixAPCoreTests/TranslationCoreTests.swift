import CoreGraphics
import Foundation
import ImageIO
import XCTest
@testable import PixAPCore

final class TranslationCoreTests: XCTestCase {
    private var isolatedSuiteNames: [String] = []

    override func tearDown() {
        for suiteName in isolatedSuiteNames {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        isolatedSuiteNames.removeAll()
        super.tearDown()
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "com.duke486.pixap.translationcoretests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        isolatedSuiteNames.append(suiteName)
        return defaults
    }

    // MARK: - 1. TranslationConfigSnapshot.resolvedModelsURL(for:)

    func testResolvedModelsURLAcrossProvidersAndEdgeCases() {
        // DeepSeek bare host -> /v1/models
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.deepseek.com")?.absoluteString,
            "https://api.deepseek.com/v1/models"
        )
        // Empty / whitespace falls back to default DeepSeek base URL
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "   ")?.absoluteString,
            "https://api.deepseek.com/v1/models"
        )
        // OpenAI /v1 -> /v1/models
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        // Gemini /v1beta/openai -> /v1beta/openai/models
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://generativelanguage.googleapis.com/v1beta/openai")?.absoluteString,
            "https://generativelanguage.googleapis.com/v1beta/openai/models"
        )
        // DeepInfra /v1/openai -> /v1/openai/models
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.deepinfra.com/v1/openai")?.absoluteString,
            "https://api.deepinfra.com/v1/openai/models"
        )
        // Volcengine /api/v3 -> /api/v3/models
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://ark.cn-beijing.volces.com/api/v3")?.absoluteString,
            "https://ark.cn-beijing.volces.com/api/v3/models"
        )
        // Full /v1/chat/completions stripping
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1/chat/completions")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://ark.cn-beijing.volces.com/api/v3/chat/completions")?.absoluteString,
            "https://ark.cn-beijing.volces.com/api/v3/models"
        )
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://example.com/chat/completions")?.absoluteString,
            "https://example.com/v1/models"
        )
        // Already-/models URL stays idempotent
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1/models")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1/models/")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        // Trailing slashes normalized cleanly
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.deepseek.com///")?.absoluteString,
            "https://api.deepseek.com/v1/models"
        )
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1///")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        XCTAssertEqual(
            TranslationConfigSnapshot.resolvedModelsURL(for: "https://api.openai.com/v1/chat/completions///")?.absoluteString,
            "https://api.openai.com/v1/models"
        )
        // Invalid URLs return nil
        XCTAssertNil(TranslationConfigSnapshot.resolvedModelsURL(for: "not-a-valid-url"))
        XCTAssertNil(TranslationConfigSnapshot.resolvedModelsURL(for: "ftp://api.example.com/v1"))
        XCTAssertNil(TranslationConfigSnapshot.resolvedModelsURL(for: "https://"))
        XCTAssertNil(TranslationConfigSnapshot.resolvedModelsURL(for: "://missing-scheme/v1"))
        XCTAssertNil(TranslationConfigSnapshot.resolvedModelsURL(for: "http://:8080/v1"))
    }

    // MARK: - 2. AIProviderEndpointPreset.matching(url:)

    func testAIProviderEndpointPresetMatchingNormalizationAndUnknown() {
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "https://api.deepseek.com")?.id,
            "deepseek"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "https://api.deepseek.com///")?.id,
            "deepseek"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "  HTTPS://API.DEEPSEEK.COM/  ")?.id,
            "deepseek"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "HTTPS://API.OPENAI.COM/v1/")?.id,
            "openai"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "https://api.deepinfra.com/v1/openai/")?.id,
            "deepinfra"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "https://GENERATIVELANGUAGE.GOOGLEAPIS.COM/v1beta/openai///")?.id,
            "gemini"
        )
        XCTAssertEqual(
            AIProviderEndpointPreset.matching(url: "https://ARK.CN-BEIJING.VOLCES.COM/api/v3/")?.id,
            "volcengine"
        )

        // Unknown / empty custom URLs return nil
        XCTAssertNil(AIProviderEndpointPreset.matching(url: "https://custom.llm.example.com/v1"))
        XCTAssertNil(AIProviderEndpointPreset.matching(url: "https://api.openai.com/v2"))
        XCTAssertNil(AIProviderEndpointPreset.matching(url: ""))
        XCTAssertNil(AIProviderEndpointPreset.matching(url: "   "))
    }

    // MARK: - 3. VLMImageCompressor

    private func makeSyntheticCGImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw NSError(domain: "TranslationCoreTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
        }

        // Fill base background + colorful geometric panels to exercise real JPEG encoding.
        ctx.setFillColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let cols = 6
        let rows = 8
        let cellW = CGFloat(width) / CGFloat(cols)
        let cellH = CGFloat(height) / CGFloat(rows)
        for row in 0..<rows {
            for col in 0..<cols {
                let r = CGFloat((row * 37 + col * 53) % 255) / 255.0
                let g = CGFloat((row * 71 + col * 29) % 255) / 255.0
                let b = CGFloat((row * 19 + col * 89) % 255) / 255.0
                ctx.setFillColor(red: r, green: g, blue: b, alpha: 1.0)
                let rect = CGRect(
                    x: CGFloat(col) * cellW + 8,
                    y: CGFloat(row) * cellH + 8,
                    width: max(4, cellW - 16),
                    height: max(4, cellH - 16)
                )
                ctx.fill(rect)
            }
        }

        guard let image = ctx.makeImage() else {
            throw NSError(domain: "TranslationCoreTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to build synthetic CGImage"])
        }
        return image
    }

    private func assertValidJPEG(_ data: Data, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThan(data.count, 2, "JPEG data must be non-empty", file: file, line: line)
        let bytes = [UInt8](data.prefix(2))
        XCTAssertEqual(bytes, [0xFF, 0xD8], "JPEG data must start with SOI marker 0xFF 0xD8", file: file, line: line)
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        XCTAssertNotNil(source, "JPEG bytes must be readable by ImageIO", file: file, line: line)
    }

    func testMakeVisionProbeJPEGData() {
        guard let data = VLMImageCompressor.makeVisionProbeJPEGData() else {
            XCTFail("Expected non-nil vision probe JPEG data")
            return
        }
        assertValidJPEG(data)
        XCTAssertLessThan(data.count, 10 * 1024, "Vision probe JPEG must stay under 10 KB")
    }

    func testCompressImageForVLMLandscape2400x1600() throws {
        let landscape = try makeSyntheticCGImage(width: 2400, height: 1600)
        let anchors = [
            ImageTextAnchor(
                id: 1,
                normalizedRect: CGRect(x: 0.12, y: 0.15, width: 0.24, height: 0.12),
                ocrText: "こんにちは",
                isVertical: false,
                angleDeg: 0
            ),
            ImageTextAnchor(
                id: 2,
                normalizedRect: CGRect(x: 0.58, y: 0.45, width: 0.22, height: 0.10),
                ocrText: "バン！",
                isVertical: false,
                angleDeg: -16.5
            ),
        ]

        guard let result = VLMImageCompressor.compressImageForVLM(landscape, anchors: anchors) else {
            XCTFail("Expected non-nil compressed VLM image for 2400x1600 landscape")
            return
        }

        assertValidJPEG(result.data)
        XCTAssertLessThanOrEqual(max(result.width, result.height), 1280)
        XCTAssertEqual(result.width, 1280)
        XCTAssertEqual(result.height, 853)
        XCTAssertLessThanOrEqual(result.data.count, 380 * 1024)
    }

    func testCompressImageForVLMTallComicStrip1200x3000WithUprightAndTiltedAnchors() throws {
        let tallStrip = try makeSyntheticCGImage(width: 1200, height: 3000)
        let anchors = [
            ImageTextAnchor(
                id: 1,
                normalizedRect: CGRect(x: 0.10, y: 0.08, width: 0.18, height: 0.14),
                ocrText: "縦書きセリフ",
                isVertical: true,
                angleDeg: 0
            ),
            ImageTextAnchor(
                id: 2,
                normalizedRect: CGRect(x: 0.48, y: 0.36, width: 0.32, height: 0.08),
                ocrText: "斜め看板テキスト",
                isVertical: false,
                angleDeg: 22.0
            ),
            ImageTextAnchor(
                id: 3,
                normalizedRect: CGRect(x: 0.25, y: 0.74, width: 0.28, height: 0.09),
                ocrText: "ドンッ",
                isVertical: false,
                angleDeg: -28.0
            ),
        ]

        guard let result = VLMImageCompressor.compressImageForVLM(tallStrip, anchors: anchors) else {
            XCTFail("Expected non-nil compressed VLM image for 1200x3000 tall comic strip")
            return
        }

        assertValidJPEG(result.data)
        XCTAssertLessThanOrEqual(max(result.width, result.height), 1440)
        XCTAssertEqual(result.height, 1440)
        XCTAssertEqual(result.width, 576)
        XCTAssertLessThanOrEqual(result.data.count, 380 * 1024)
    }

    // MARK: - 4. TranslationSettingsStore Pending-Gray Vision Verification State

    @MainActor
    func testTranslationSettingsStorePendingGrayVisionVerificationState() {
        let defaults = makeIsolatedDefaults()
        let store = TranslationSettingsStore(defaults: defaults)

        // Starts on official DeepSeek Flash where vision is natively supported.
        XCTAssertTrue(store.isOfficialDeepSeekFlash)
        XCTAssertEqual(store.effectiveVisionSupportStatus, .supported)

        store.translateImages = true
        XCTAssertTrue(store.translateImages)
        XCTAssertFalse(store.isImageTranslationPendingVerification)

        // Switch to an unverified custom endpoint/model: toggle stays ON while entering pending-gray state.
        store.baseURL = "https://custom.vlm.example.com/v1"
        store.model = "custom-vision-model"
        XCTAssertFalse(store.isOfficialDeepSeekFlash)
        XCTAssertTrue(store.translateImages)
        XCTAssertEqual(store.effectiveVisionSupportStatus, .unknown)
        XCTAssertTrue(store.isImageTranslationPendingVerification)

        // Once vision verification succeeds, pending-gray clears automatically.
        store.recordVisionSupportStatus(.supported)
        XCTAssertTrue(store.translateImages)
        XCTAssertEqual(store.effectiveVisionSupportStatus, .supported)
        XCTAssertFalse(store.isImageTranslationPendingVerification)
    }

    func testTranslationCircuitBreakerBidirectionalProviderIsolation() {
        let breaker = TranslationCircuitBreaker()
        XCTAssertFalse(breaker.isBroken(for: .primary))
        XCTAssertFalse(breaker.isBroken(for: .secondary))

        // Tripping primary must NOT block a healthy secondary provider.
        XCTAssertTrue(breaker.trip(message: "primary 401", for: .primary))
        XCTAssertFalse(breaker.trip(message: "primary 401 repeat", for: .primary))
        XCTAssertTrue(breaker.isBroken(for: .primary))
        XCTAssertFalse(breaker.isBroken(for: .secondary))

        // Resetting primary restores primary while keeping independent secondary control.
        breaker.reset(for: .primary)
        XCTAssertFalse(breaker.isBroken(for: .primary))

        // Tripping secondary must NOT block primary.
        XCTAssertTrue(breaker.trip(message: "secondary 402", for: .secondary))
        XCTAssertTrue(breaker.isBroken(for: .secondary))
        XCTAssertFalse(breaker.isBroken(for: .primary))
        XCTAssertFalse(breaker.isBroken)
    }

    func testTranslationClientErrorRateLimitedHandlesNonFiniteAndHugeRetryAfterWithoutTrapping() {
        let huge = TranslationClientError.rateLimited(retryAfter: 1e100).errorDescription
        XCTAssertNotNil(huge)
        XCTAssertFalse(huge?.isEmpty ?? true)

        let inf = TranslationClientError.rateLimited(retryAfter: .infinity).errorDescription
        XCTAssertEqual(inf, "请求过于频繁，请稍后重试")

        let nan = TranslationClientError.rateLimited(retryAfter: .nan).errorDescription
        XCTAssertEqual(nan, "请求过于频繁，请稍后重试")

        let normal = TranslationClientError.rateLimited(retryAfter: 12.2).errorDescription
        XCTAssertEqual(normal, "请求过于频繁，请约 13 秒后重试")
    }

    func testSchedulerExternalWaiterWakesAndFailsWhenExternalSubsystemTripsCircuitBreaker() async throws {
        let breaker = TranslationCircuitBreaker()
        let scheduler = TranslationScheduler(circuitBreaker: breaker)

        // Fill both concurrency slots (min clamped maxConcurrency = 2).
        try await scheduler.acquireExternalAISlot(maxConcurrency: 2, isSecondary: false)
        try await scheduler.acquireExternalAISlot(maxConcurrency: 2, isSecondary: false)

        let primaryWaiter = Task<Bool, Never> {
            do {
                try await scheduler.acquireExternalAISlot(maxConcurrency: 2, isSecondary: false)
                await scheduler.releaseExternalAISlot()
                return false
            } catch TranslationClientError.unauthorized {
                return true
            } catch {
                return false
            }
        }
        let secondaryWaiter = Task<Bool, Never> {
            do {
                try await scheduler.acquireExternalAISlot(maxConcurrency: 2, isSecondary: true)
                await scheduler.releaseExternalAISlot()
                return true
            } catch {
                return false
            }
        }

        // Allow both waiters to suspend in `externalSlotWaiters`.
        try await Task.sleep(nanoseconds: 40_000_000)

        // External subsystem (e.g., TranslationService / NovelTranslationEngine) directly trips primary breaker.
        _ = breaker.trip(message: "Image 401", for: .primary)

        // Primary waiter must reject immediately without hanging; releasing slots lets healthy secondary proceed.
        let primaryRejected = await primaryWaiter.value
        XCTAssertTrue(primaryRejected, "Suspended primary external waiter must fail promptly on external breaker trip")

        await scheduler.releaseExternalAISlot()
        await scheduler.releaseExternalAISlot()
        let secondarySucceeded = await secondaryWaiter.value
        XCTAssertTrue(secondarySucceeded, "Healthy secondary waiter must still acquire slot when only primary tripped")
    }

    // MARK: - 5. NovelTextMetadataHelper

    func testNovelTextMetadataHelperCleanSynopsis() {
        XCTAssertEqual(NovelTextMetadataHelper.cleanSynopsis(from: ""), "")

        let raw = "  <p>First&nbsp;line<br>Second <strong>bold</strong> &amp; &lt;tag&gt; &quot;quoted&quot; &#39;a&#x27;</p><br/>\r\n\r\n\r\n<br />Third line\u{20}\u{20}"
        let cleaned = NovelTextMetadataHelper.cleanSynopsis(from: raw)
        XCTAssertEqual(
            cleaned,
            "First line\nSecond bold & <tag> \"quoted\" 'a'\n\nThird line"
        )
    }

    func testNovelTextMetadataHelperCleanExcerpt() {
        XCTAssertEqual(NovelTextMetadataHelper.cleanExcerpt(from: ""), "")

        let raw = "  Line&nbsp;one<br />\n\n\t  Line   two  <em>three</em> &amp; four  "
        XCTAssertEqual(
            NovelTextMetadataHelper.cleanExcerpt(from: raw),
            "Line one Line two three & four"
        )
    }

    func testNovelTextMetadataHelperEstimatedReadMinutes() {
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: -100), 1)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 0), 1)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 200), 1)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 500), 1)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 750), 2)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 1250), 3)
        XCTAssertEqual(NovelTextMetadataHelper.estimatedReadMinutes(textLength: 2500), 5)
    }

    func testNovelTextMetadataHelperFormattedCount() {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true

        XCTAssertEqual(NovelTextMetadataHelper.formattedCount(-50), formatter.string(from: 0))
        XCTAssertEqual(NovelTextMetadataHelper.formattedCount(0), formatter.string(from: 0))
        XCTAssertEqual(NovelTextMetadataHelper.formattedCount(42), formatter.string(from: 42))
        XCTAssertEqual(NovelTextMetadataHelper.formattedCount(12_345), formatter.string(from: 12_345))
        XCTAssertEqual(NovelTextMetadataHelper.formattedCount(1_000_000), formatter.string(from: 1_000_000))
    }

    func testSanitizeTranslatedOutputStripsEchoedProtocolMarkers() {
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "[SINGLE]\n对本命 CP 真是感激不尽啊...",
                original: "推しCPありがとう..."
            ),
            "对本命 CP 真是感激不尽啊..."
        )
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "[1] 爷爷也说过，对可爱的孩子要给糖吃嘛",
                original: "可愛い子には飴をあげろとじっちゃんも言ってたし"
            ),
            "爷爷也说过，对可爱的孩子要给糖吃嘛"
        )
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "Target: Simplified Chinese\n[SINGLE]\n第一行⏎第二行",
                original: "一行目\n二行目"
            ),
            "第一行\n第二行"
        )
        // Preserve legitimate bracket prefixes when original text actually begins with brackets.
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "[1] 第一章",
                original: "[1] 第一章"
            ),
            "[1] 第一章"
        )
        // Strip echoed `[Context]` and known-language `Target:` headers.
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "Target: Simplified Chinese (简体中文)\n[Context] Title: Demo | Tags: original\n[SINGLE]\n真正的译文",
                original: "本当の翻訳"
            ),
            "真正的译文"
        )
        // Never strip legitimate translated lines that happen to start with `Target:` or `Context:`.
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "Target: Tokyo\nDeparture: Tomorrow morning",
                original: "目标：东京\n出发时间：明早"
            ),
            "Target: Tokyo\nDeparture: Tomorrow morning"
        )
        XCTAssertEqual(
            OpenAICompatibleClient.sanitizeTranslatedOutput(
                "Context: School club\nMain plot begins here.",
                original: "背景：社团活动\n主线从这里开始。"
            ),
            "Context: School club\nMain plot begins here."
        )
    }
}
