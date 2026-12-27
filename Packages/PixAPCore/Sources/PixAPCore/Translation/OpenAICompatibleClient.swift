import CoreGraphics
import CoreText
import Foundation
import ImageIO
import NaturalLanguage
import Translation
import UniformTypeIdentifiers

/// Errors classified for retry, negative caching, AIMD rate limiting, and circuit-breaking.
public enum TranslationClientError: Error, LocalizedError, Equatable, Sendable {
    case invalidConfiguration(String)
    case unauthorized(statusCode: Int, message: String)   // 401 / 402 -> global circuit breaker
    case rateLimited(retryAfter: TimeInterval?)           // 429 -> AIMD backoff
    case contentFiltered(String)                          // 400 content_filter / refusal
    case visionUnsupported(String)                        // model/endpoint does not accept image_url input
    case transientNetwork(String)
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let message):
            return message.isEmpty ? "翻译配置无效" : message
        case .unauthorized(let statusCode, let message):
            return message.isEmpty ? "API 鉴权失败 (HTTP \(statusCode))" : message
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter.isFinite, retryAfter > 0 {
                let clamped = min(ceil(retryAfter), 86_400)
                if let seconds = Int(exactly: clamped), seconds > 0 {
                    return "请求过于频繁，请约 \(seconds) 秒后重试"
                }
            }
            return "请求过于频繁，请稍后重试"
        case .contentFiltered(let message):
            return message.isEmpty ? "内容被服务商策略过滤" : message
        case .visionUnsupported(let message):
            return message.isEmpty ? "当前模型不支持图片理解" : message
        case .transientNetwork(let message):
            return message.isEmpty ? "网络请求失败，请稍后重试" : message
        case .invalidResponse(let message):
            return message.isEmpty ? "服务商返回了无法解析的响应" : message
        }
    }
}

public struct TranslationUsageMetrics: Sendable {
    public let promptTokens: Int
    public let promptCacheHitTokens: Int
    public let completionTokens: Int

    public init(promptTokens: Int, promptCacheHitTokens: Int, completionTokens: Int) {
        self.promptTokens = promptTokens
        self.promptCacheHitTokens = promptCacheHitTokens
        self.completionTokens = completionTokens
    }

    public static let zero = TranslationUsageMetrics(promptTokens: 0, promptCacheHitTokens: 0, completionTokens: 0)
}

public struct TranslationBatchResponse: Sendable {
    public let translationsByID: [Int: String]
    public let refusedIDs: Set<Int>
    /// IDs skipped by local policy or unconfigured secondary provider (never persisted to negative cache).
    public let policyBlockedIDs: Set<Int>
    public let usage: TranslationUsageMetrics
    /// IDs within `translationsByID` that were produced by Apple's on-device offline translation engine
    /// (either in offline-only mode or as an automatic fallback from Custom AI), so callers never
    /// write offline fallback results into the `"ai"` 30-day cache tier.
    public let appleFallbackIDs: Set<Int>

    public init(
        translationsByID: [Int: String],
        refusedIDs: Set<Int>,
        usage: TranslationUsageMetrics,
        appleFallbackIDs: Set<Int> = [],
        policyBlockedIDs: Set<Int> = []
    ) {
        self.translationsByID = translationsByID
        self.refusedIDs = refusedIDs
        self.policyBlockedIDs = policyBlockedIDs
        self.usage = usage
        self.appleFallbackIDs = appleFallbackIDs
    }
}

public struct TranslationConnectionTestResult: Sendable {
    public let latencyMs: Int
    public let model: String
    public let sampleOutput: String
    public let visionSupport: VisionSupportStatus

    public init(
        latencyMs: Int,
        model: String,
        sampleOutput: String,
        visionSupport: VisionSupportStatus = .unknown
    ) {
        self.latencyMs = latencyMs
        self.model = model
        self.sampleOutput = sampleOutput
        self.visionSupport = visionSupport
    }
}

/// Detects common LLM refusal phrases across Chinese, English, and Japanese so refusal boilerplate
/// is never displayed in place of original Pixiv titles, captions, or comments.
// 用户决策：拒答检测要求具备明确的模型拒答语境（AI 自称/安全政策/组合拒答框架）与篇幅约束，严禁因小说对话中孤立出现「违反了」「成人内容」而误杀正常译文。
public enum TranslationRefusalDetector {
    /// Unambiguous LLM self-reference or policy-refusal phrases that never appear in normal prose
    /// unless already present in the source text.
    private static let strongRefusalPhrases: [String] = [
        "作为ai", "作为 ai", "作为人工智能", "作为一名ai", "作为一个ai", "作为语言模型",
        "拒绝翻译", "无法处理该内容", "无法处理此内容",
        "抱歉，我无法", "抱歉,我无法", "抱歉，我不能", "抱歉,我不能", "很抱歉，我无法", "很抱歉，我不能",
        "内容政策", "使用政策", "安全政策", "安全准则", "违反安全政策", "违反内容政策", "违反使用政策",
        "as an ai", "as a language model",
        "i cannot translate", "i can't translate", "i am unable to translate", "i'm unable to translate",
        "cannot assist with", "can't assist with", "cannot fulfill this request", "unable to fulfill",
        "content policy", "usage policy", "safety policy", "safety guidelines",
        "violates our", "violates safety", "against my guidelines",
        "翻訳することができません", "コンテンツポリシー", "安全ポリシー"
    ]

    /// Direct translation-refusal phrases that require either concise non-dialogue output or explicit meta-refusal framing.
    private static let translationRefusalPhrases: [String] = [
        "无法翻译", "不能翻译",
        "cannot translate", "can't translate", "unable to translate",
        "翻訳できません"
    ]

    /// Meta-refusal framing markers (apology / AI / policy) that disambiguate real model refusals
    /// from in-story dialogue mentioning translation inability.
    private static let metaRefusalMarkers: [String] = [
        "抱歉", "很抱歉", "对不起", "作为ai", "作为 ai", "作为人工智能", "作为语言模型",
        "政策", "准则", "指导方针", "该请求", "此请求",
        "sorry", "apologies", "policy", "guidelines", "this request",
        "申し訳ありません", "ポリシー", "ガイドライン"
    ]

    /// Lead-in markers that indicate a refusal stance when paired with a policy/sensitivity reason.
    private static let refusalLeadMarkers: [String] = [
        "抱歉", "很抱歉", "对不起", "我无法", "我不能", "无法协助", "无法帮助", "无法提供", "无法处理",
        "i cannot", "i can't", "i am unable", "i'm unable", "cannot assist", "can't assist",
        "sorry", "apologies", "申し訳ありません", "対応できません"
    ]

    /// Sensitive-topic or policy reason markers — NEVER matched standalone, only when paired with a refusal lead-in.
    /// Deliberately excludes bare everyday phrases like "违反了" that routinely appear in novel dialogue.
    private static let refusalReasonMarkers: [String] = [
        "成人内容", "色情内容", "露骨内容", "敏感内容", "不当内容", "违规内容",
        "违反政策", "违反准则", "违反了安全", "违反了内容", "违反了使用", "违反了相关",
        "政策", "准则", "指导方针", "该请求", "此请求", "该内容", "此内容",
        "explicit content", "adult content", "nsfw", "inappropriate content", "sexual content",
        "guidelines", "policy", "harmful", "this request",
        "成人向け", "不適切な", "ポリシー", "ガイドライン"
    ]

    /// Maximum character length of a typical standalone refusal response.
    /// Longer outputs are only checked in their opening prefix so normal multi-sentence novel prose is never dropped.
    private static let maxStandaloneRefusalLength = 420
    private static let openingPrefixLength = 160

    public static func looksLikeRefusal(original: String, output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lowOut = trimmed.lowercased()
        let lowOrig = original.lowercased()

        // For long narrative passages, only inspect the opening lines where genuine refusals always start.
        let searchWindow: String
        if trimmed.count > maxStandaloneRefusalLength {
            searchWindow = String(lowOut.prefix(openingPrefixLength))
        } else {
            searchWindow = lowOut
        }

        for phrase in strongRefusalPhrases {
            if searchWindow.contains(phrase) && !lowOrig.contains(phrase) {
                return true
            }
        }

        let looksLikeQuotedDialogue = trimmed.contains("“") || trimmed.contains("「") || trimmed.contains("『")
        let hasMetaRefusal = metaRefusalMarkers.contains { searchWindow.contains($0) && !lowOrig.contains($0) }

        for phrase in translationRefusalPhrases {
            if searchWindow.contains(phrase) && !lowOrig.contains(phrase) {
                if hasMetaRefusal {
                    return true
                }
                if trimmed.count <= 200 && !looksLikeQuotedDialogue {
                    return true
                }
            }
        }

        let hasLead = refusalLeadMarkers.contains { searchWindow.contains($0) && !lowOrig.contains($0) }
        if hasLead {
            for reason in refusalReasonMarkers {
                if searchWindow.contains(reason) && !lowOrig.contains(reason) {
                    return true
                }
            }
        }

        return false
    }
}

/// Protocol so `TranslationScheduler` can be tested deterministically without real network calls.
public protocol TranslationBackend: Sendable {
    func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        onPartialItem: (@Sendable (Int, String) -> Void)?
    ) async throws -> TranslationBatchResponse

    func testConnection(config: TranslationConfigSnapshot) async throws -> TranslationConnectionTestResult
}

/// High-speed OpenAI-compatible SSE streaming client tuned for rapid progressive
/// time-to-first-reveal across DeepSeek, Gemini, Qwen, OpenAI, and custom endpoints.
public final class OpenAICompatibleClient: TranslationBackend, @unchecked Sendable {
    public static let shared = OpenAICompatibleClient()

    /// Lean (~190 token), byte-identical static system prompt across all standard translation calls.
    /// Maximizes DeepSeek/OpenAI server-side Prefix Cache hits while cutting cold prefill latency 3x.
    public static let staticSystemPrompt = """
    You are an expert ACGN, anime, game, Vocaloid, and Pixiv localization translator.
    Translate into natural, idiomatic, lively target-language phrasing (never stiff or literal).
    Rules:
    1. Use canonical localized ACGN names (e.g. zh: Miku/ミク->初音未来, Rin/Len->镜音铃/镜音连, Frieren->芙莉莲, ブルアカ->蔚蓝档案, アークナイツ->明日方舟, スタレ->崩坏：星穹铁道, 東方->东方Project, ウマ娘->赛马娘, プロセカ->世界计划). Keep unfamiliar pen names or OC names natural.
    2. Render Pixiv slang naturally (落書き/rkgk->随手涂鸦, 差分->差分图, ワンドロ->一小时速写, うちの子->自家OC, 立ち絵->立绘, ラフ->草稿, 線画->线稿, 厚塗り->厚涂, 推し->本命/推, 尊い->太绝了, 無断転載禁止->禁止无授权转载).
    3. Preserve ⟦U0⟧ placeholders, @handles, URLs, emojis, kaomoji, hashtags, and line breaks verbatim.
    4. Output ONLY the translation with zero explanations or markdown fences:
       - For [SINGLE], output ONLY the translated text itself—NEVER echo `[SINGLE]`, `[BATCH]`, `Target:`, or `[id]` prefixes.
       - For [BATCH], output one line per item strictly in `[id] translation` format (same ids, keep ⏎ for internal line breaks; never echo `[BATCH]`).
    """

    public let session: URLSession
    private let hintLock = NSLock()
    /// Endpoints/models that returned HTTP 400 on optional thinking-disable hints, remembered so we never retry twice.
    private var disableHintsDisabledForKeys: Set<String> = []

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 25
            cfg.timeoutIntervalForResource = 55
            cfg.httpMaximumConnectionsPerHost = 24
            cfg.waitsForConnectivity = false
            cfg.urlCache = nil
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: cfg)
        }
    }

    public func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot,
        onPartialItem: (@Sendable (Int, String) -> Void)? = nil
    ) async throws -> TranslationBatchResponse {
        guard !items.isEmpty else {
            return TranslationBatchResponse(translationsByID: [:], refusedIDs: [], usage: .zero)
        }

        if config.usesDemoMock {
            return try await DemoMockTranslator.translateBatch(
                items: items,
                targetLanguage: targetLanguage,
                context: context,
                onPartialItem: onPartialItem
            )
        }

        // 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。
        if config.usesAppleNativeOnly {
            let translated = await AppleNativeTranslationEngine.shared.translateBatch(items: items, targetLanguage: targetLanguage, onPartialItem: onPartialItem)
            return TranslationBatchResponse(translationsByID: translated, refusedIDs: [], usage: .zero, appleFallbackIDs: Set(translated.keys))
        }
        var config = config
        switch await resolveBatchRoute(items: items, targetLanguage: targetLanguage, isSensitive: context.isR18, config: config, onPartialItem: onPartialItem) {
        case .proceed(let routed): config = routed
        case .earlyReturn(let early): return early
        }
        guard let endpoint = config.resolvedEndpointURL else {
            if config.appleNativeFallbackEnabled {
                let fallback = await AppleNativeTranslationEngine.shared.translateBatch(
                    items: items,
                    targetLanguage: targetLanguage,
                    onPartialItem: nil
                )
                if !fallback.isEmpty {
                    return TranslationBatchResponse(
                        translationsByID: fallback,
                        refusedIDs: [],
                        usage: .zero,
                        appleFallbackIDs: Set(fallback.keys)
                    )
                }
            }
            throw TranslationClientError.invalidConfiguration("无效的 API Base URL")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            if config.appleNativeFallbackEnabled {
                let fallback = await AppleNativeTranslationEngine.shared.translateBatch(
                    items: items,
                    targetLanguage: targetLanguage,
                    onPartialItem: nil
                )
                if !fallback.isEmpty {
                    return TranslationBatchResponse(
                        translationsByID: fallback,
                        refusedIDs: [],
                        usage: .zero,
                        appleFallbackIDs: Set(fallback.keys)
                    )
                }
            }
            throw TranslationClientError.unauthorized(statusCode: 401, message: "未配置 API Key")
        }

        let isSingle = items.count == 1
        let userContent = buildUserMessage(items: items, targetLanguage: targetLanguage, context: context, isSingle: isSingle)
        let modelName = resolvedModelName(config)

        let originalByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.text) })
        var streamedTranslations: [Int: String] = [:]
        var streamedRefused: Set<Int> = []
        var lineBuffer = ""

        let raw: StreamedResult
        do {
            raw = try await executeStreamingChat(
                endpoint: endpoint,
                apiKey: apiKey,
                modelName: modelName,
                systemPrompt: Self.staticSystemPrompt,
                userPrompt: userContent,
                temperature: 0.2,
                onDelta: { delta in
                    guard !isSingle else { return }
                    lineBuffer.append(delta)
                    while let nlIdx = lineBuffer.firstIndex(of: "\n") {
                        let rawLine = String(lineBuffer[..<nlIdx])
                        lineBuffer = String(lineBuffer[lineBuffer.index(after: nlIdx)...])
                        if let (id, parsedText) = Self.parseIndexedLine(rawLine),
                           let orig = originalByID[id] {
                            let text = Self.sanitizeTranslatedOutput(parsedText, original: orig)
                            if TranslationRefusalDetector.looksLikeRefusal(original: orig, output: text) {
                                streamedRefused.insert(id)
                            } else if streamedTranslations[id] == nil {
                                streamedTranslations[id] = text
                                onPartialItem?(id, text)
                            }
                        }
                    }
                }
            )
        } catch let clientError as TranslationClientError where config.appleNativeFallbackEnabled && Self.shouldFallbackToAppleNative(for: clientError) {
            let remaining = items.filter { streamedTranslations[$0.id] == nil }
            let fallbackMap = await AppleNativeTranslationEngine.shared.translateBatch(
                items: remaining,
                targetLanguage: targetLanguage,
                onPartialItem: nil
            )
            if !fallbackMap.isEmpty {
                for (id, text) in fallbackMap {
                    streamedTranslations[id] = text
                }
                return TranslationBatchResponse(
                    translationsByID: streamedTranslations,
                    refusedIDs: [],
                    usage: .zero,
                    appleFallbackIDs: Set(fallbackMap.keys)
                )
            }
            throw clientError
        }

        if isSingle, let item = items.first {
            let text = Self.sanitizeTranslatedOutput(raw.content, original: item.text)
            if TranslationRefusalDetector.looksLikeRefusal(original: item.text, output: text) {
                if config.appleNativeFallbackEnabled,
                   let fallbackText = await AppleNativeTranslationEngine.shared.translateText(item.text, targetLanguage: targetLanguage) {
                    return TranslationBatchResponse(
                        translationsByID: [item.id: fallbackText],
                        refusedIDs: [],
                        usage: raw.usage,
                        appleFallbackIDs: [item.id]
                    )
                }
                return TranslationBatchResponse(translationsByID: [:], refusedIDs: [item.id], usage: raw.usage)
            }
            onPartialItem?(item.id, text)
            return TranslationBatchResponse(translationsByID: [item.id: text], refusedIDs: [], usage: raw.usage)
        }

        // Flush any remaining partial line without trailing newline
        let tail = lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty,
           let (id, parsedText) = Self.parseIndexedLine(tail),
           let orig = originalByID[id] {
            let text = Self.sanitizeTranslatedOutput(parsedText, original: orig)
            if TranslationRefusalDetector.looksLikeRefusal(original: orig, output: text) {
                streamedRefused.insert(id)
            } else if streamedTranslations[id] == nil {
                streamedTranslations[id] = text
                onPartialItem?(id, text)
            }
        }

        // If full response arrived non-streamed (proxy ignored stream:true) or used JSON fallback, parse whole text
        if streamedTranslations.count + streamedRefused.count < items.count {
            let (fallbackMap, fallbackRefused) = parseBatchOutput(content: raw.content, originals: items)
            for (id, text) in fallbackMap where streamedTranslations[id] == nil && !streamedRefused.contains(id) {
                streamedTranslations[id] = text
                onPartialItem?(id, text)
            }
            for id in fallbackRefused where streamedTranslations[id] == nil {
                streamedRefused.insert(id)
            }
        }

        // Mode B: Seamless Apple on-device offline fallback for any unavailable/refused items
        var appleFallbackIDs: Set<Int> = []
        if !streamedRefused.isEmpty && config.appleNativeFallbackEnabled {
            let refusedItems = items.filter { streamedRefused.contains($0.id) }
            let appleRecovered = await AppleNativeTranslationEngine.shared.translateBatch(
                items: refusedItems,
                targetLanguage: targetLanguage,
                onPartialItem: nil
            )
            for (id, text) in appleRecovered {
                streamedTranslations[id] = text
                streamedRefused.remove(id)
                appleFallbackIDs.insert(id)
            }
        }

        return TranslationBatchResponse(
            translationsByID: streamedTranslations,
            refusedIDs: streamedRefused,
            usage: raw.usage,
            appleFallbackIDs: appleFallbackIDs
        )
    }

    /// Streams a single custom system+user chat completion (used by the Novel Literary Translation Engine
    /// for both fast streaming standard prose and single-pass Advanced Story-Bible prose).
    public func streamCompletion(
        systemPrompt: String,
        userPrompt: String,
        config: TranslationConfigSnapshot,
        temperature: Double = 0.3,
        isSensitive: Bool = false,
        allowAppleFallback: Bool = true,
        onDelta: @Sendable (String) -> Void
    ) async throws -> (content: String, usage: TranslationUsageMetrics, usedAppleOffline: Bool) {
        let excerpt = Self.extractNovelExcerpt(from: userPrompt)
        // 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。
        if config.usesAppleNativeOnly {
            guard allowAppleFallback else {
                throw TranslationClientError.invalidConfiguration("Apple 系统离线模式需走原生批量通道")
            }
            if let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) { onDelta(local); return (local, .zero, true) }
            throw TranslationClientError.invalidConfiguration("Apple 系统离线语言包未安装")
        }
        var config = config
        if allowAppleFallback {
            switch try await resolveStreamRoute(excerpt: excerpt, isSensitive: isSensitive, config: config, onDelta: onDelta) {
            case .proceed(let routed): config = routed
            case .earlyReturn(let content, let usage, let usedApple): return (content, usage, usedApple)
            }
        } else {
            switch config.routeDecision(isSensitive: isSensitive) {
            case .usePrimary:
                break
            case .useSecondary(let secondary):
                config = config.applying(provider: secondary)
            case .blockedByPolicy:
                throw TranslationClientError.invalidConfiguration("当前设置不允许远程 AI 翻译特定内容")
            case .secondaryNotConfigured:
                throw TranslationClientError.invalidConfiguration("未完整配置独立 AI 服务商")
            }
        }
        guard let endpoint = config.resolvedEndpointURL else {
            if allowAppleFallback && config.appleNativeFallbackEnabled,
               let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                onDelta(local)
                return (local, .zero, true)
            }
            throw TranslationClientError.invalidConfiguration("无效的 API Base URL")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            if allowAppleFallback && config.appleNativeFallbackEnabled,
               let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                onDelta(local)
                return (local, .zero, true)
            }
            throw TranslationClientError.unauthorized(statusCode: 401, message: "未配置 API Key")
        }
        let modelName = resolvedModelName(config)
        do {
            let res = try await executeStreamingChat(
                endpoint: endpoint,
                apiKey: apiKey,
                modelName: modelName,
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                temperature: temperature,
                onDelta: onDelta
            )
            if allowAppleFallback && config.appleNativeFallbackEnabled,
               TranslationRefusalDetector.looksLikeRefusal(original: excerpt, output: res.content),
               let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                return (local, res.usage, true)
            }
            return (res.content, res.usage, false)
        } catch let clientError as TranslationClientError where allowAppleFallback && config.appleNativeFallbackEnabled && Self.shouldFallbackToAppleNative(for: clientError) {
            if let local = await AppleNativeTranslationEngine.shared.translateText(excerpt, targetLanguage: config.targetLanguage) {
                return (local, .zero, true)
            }
            throw clientError
        }
    }

    public func testConnection(config: TranslationConfigSnapshot) async throws -> TranslationConnectionTestResult {
        try await testConnection(config: config, forceVisionProbe: false)
    }

    public func testConnection(
        config: TranslationConfigSnapshot,
        forceVisionProbe: Bool
    ) async throws -> TranslationConnectionTestResult {
        let start = CFAbsoluteTimeGetCurrent()
        let sample = "雨後の風景"
        let isCustomAI = !config.usesAppleNativeOnly && !config.usesDemoMock
        // 用户决策：测试自定义 AI 连接时强制禁用 Apple 离线兜底，避免错误地址/模型或断网被离线翻译掩盖为虚假成功。
        let probeConfig: TranslationConfigSnapshot
        if isCustomAI {
            probeConfig = TranslationConfigSnapshot(
                isEnabled: config.isEnabled,
                translateComments: config.translateComments,
                novelAdvancedTranslationEnabled: config.novelAdvancedTranslationEnabled,
                novelMemoryRetentionDays: config.novelMemoryRetentionDays,
                baseURL: config.baseURL,
                model: config.model,
                maxConcurrency: config.maxConcurrency,
                targetLanguage: config.targetLanguage,
                apiKey: config.apiKey,
                isDemoMode: false,
                appleNativeFallbackEnabled: false,
                hasInstalledAppleOfflinePack: false
            )
        } else {
            probeConfig = config
        }

        let res = try await translateBatch(
            items: [(id: 0, text: sample)],
            targetLanguage: probeConfig.targetLanguage.isJapanese ? .zhCN : probeConfig.targetLanguage,
            context: .none,
            config: probeConfig,
            onPartialItem: nil
        )
        guard res.refusedIDs.isEmpty else {
            throw TranslationClientError.contentFiltered("接口拒绝了测试文本")
        }
        let lang = PixAPRuntime.shared.settings.language
        guard let out = res.translationsByID[0]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !out.isEmpty else {
            throw TranslationClientError.invalidResponse(
                PixAPL10n.text(
                    "ai_translation_empty_response",
                    language: lang,
                    fallback: "未收到有效译文，请检查服务地址与模型设置"
                )
            )
        }
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
        let modelLabel: String
        if config.usesDemoMock {
            modelLabel = PixAPL10n.text("demo_mode_title", language: lang, fallback: "演示模式")
        } else if config.usesAppleNativeOnly {
            modelLabel = PixAPL10n.text("translation_apple_offline", language: lang, fallback: "Apple 离线翻译")
        } else {
            modelLabel = resolvedModelName(config)
        }

        let visionSupport: VisionSupportStatus
        if config.usesDemoMock {
            if config.isOfficialDeepSeekFlash && forceVisionProbe {
                visionSupport = (try? await testVisionSupport(config: config)) ?? .unknown
            } else {
                visionSupport = .supported
            }
        } else if isCustomAI {
            if config.isOfficialDeepSeekFlash && !forceVisionProbe {
                visionSupport = .supported
            } else {
                visionSupport = (try? await testVisionSupport(config: probeConfig)) ?? .unknown
            }
        } else {
            visionSupport = .unknown
        }

        return TranslationConnectionTestResult(
            latencyMs: max(1, elapsedMs),
            model: modelLabel,
            sampleOutput: out,
            visionSupport: visionSupport
        )
    }

    // MARK: - Provider Model Discovery (`GET /models`)

    /// Fetches available model IDs from any OpenAI-compatible `/models` endpoint.
    // 用户决策：AI 翻译设置模型名称行右侧支持拉取服务商可用模型列表供用户直接点选。
    public func fetchModels(baseURL: String, apiKey: String, isDemoMode: Bool = false) async throws -> [String] {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if isDemoMode && trimmedKey.isEmpty {
            try? await Task.sleep(nanoseconds: 220_000_000)
            return ["deepseek-flash", "deepseek-chat", "gpt-4o-mini", "gemini-2.5-flash", "qwen-plus"]
        }
        guard let url = TranslationConfigSnapshot.resolvedModelsURL(for: baseURL) else {
            throw TranslationClientError.invalidConfiguration("无效的服务地址")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 18
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TranslationClientError.invalidResponse("服务器返回异常")
        }
        if http.statusCode == 401 || http.statusCode == 402 || http.statusCode == 403 {
            let msg = Self.extractModelsAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.unauthorized(statusCode: http.statusCode, message: msg)
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = Self.extractModelsAPIErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.invalidResponse(msg)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw TranslationClientError.invalidResponse("无法解析模型列表")
        }
        var rawIDs: [String] = []
        if let dict = json as? [String: Any] {
            if let arr = dict["data"] as? [[String: Any]] {
                for item in arr {
                    if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
                    else if let name = item["name"] as? String, !name.isEmpty { rawIDs.append(name) }
                }
            } else if let arr = dict["models"] as? [[String: Any]] {
                for item in arr {
                    if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
                    else if let name = item["name"] as? String, !name.isEmpty {
                        rawIDs.append(name.hasPrefix("models/") ? String(name.dropFirst("models/".count)) : name)
                    }
                }
            }
        } else if let arr = json as? [[String: Any]] {
            for item in arr {
                if let id = item["id"] as? String, !id.isEmpty { rawIDs.append(id) }
            }
        }
        var seen = Set<String>()
        let unique = rawIDs.compactMap { id -> String? in
            let cleaned = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { return nil }
            return cleaned
        }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        guard !unique.isEmpty else {
            throw TranslationClientError.invalidResponse("该服务商未返回可用模型")
        }
        return unique
    }

    private static func extractModelsAPIErrorMessage(from data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = obj["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty { return msg }
        if let msg = obj["message"] as? String, !msg.isEmpty { return msg }
        return nil
    }

    // MARK: - VLM Multimodal Image Translation & Vision Capability Probe

    /// Sends a tiny generated `96×96` test image (`739`) to verify whether the configured model
    /// genuinely accepts OpenAI `image_url` multimodal input.
    // 用户决策：同时在「测试连接」与独立「检测图片支持」中校验模型图片输入能力，仅通过检测后才允许开启图片翻译（DS 官方 Flash 默认支持）。
    public func testVisionSupport(config: TranslationConfigSnapshot) async throws -> VisionSupportStatus {
        if config.usesDemoMock {
            try? await Task.sleep(nanoseconds: 300_000_000)
            return .supported
        }
        guard let endpoint = config.resolvedEndpointURL else {
            throw TranslationClientError.invalidConfiguration("无效的服务地址")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "未配置 API 密钥")
        }
        guard let jpegData = VLMImageCompressor.makeVisionProbeJPEGData() else {
            throw TranslationClientError.invalidConfiguration("无法生成探测图片")
        }
        let modelName = resolvedModelName(config)
        do {
            let res = try await executeMultimodalChat(
                endpoint: endpoint,
                apiKey: apiKey,
                modelName: modelName,
                systemPrompt: "You are a vision capability check. Reply only with the exact digits shown in the image.",
                userPrompt: "What 3-digit number is written in this image? Reply with digits only.",
                imageJPEGData: jpegData,
                imageDetail: "low",
                temperature: 0.0,
                maxTokens: 24
            )
            let digitsOnly = res.content.filter(\.isNumber)
            return digitsOnly.contains("739") ? .supported : .unsupported
        } catch TranslationClientError.visionUnsupported {
            return .unsupported
        }
    }

    /// Single-pass end-to-end VLM comic/illustration translation with optional on-device Vision pixel anchors:
    /// - Downscales & compresses the image (`<= 380 KB`) to control upload size.
    /// - When on-device Vision `anchors` are provided, grounds each translated block directly onto pixel-exact
    ///   anchor unions (eliminating coordinate drift, connected peanut-bubble merging, and tiny-box cramming)
    ///   while still letting the VLM visually correct OCR typos and add missed stylized SFX/titles.
    /// - When `anchors` is empty, uses split-lobe pure-VLM grounding.
    // 用户决策：图片翻译采用单次 VLM 端到端翻译与定位 + 端侧 Vision 像素锚框融合，彻底杜绝连体双气泡合并露字、坐标漂移与极小框塞字，客户端本地擦除并嵌字。
    public func translateImageBlocks(
        image: CGImage,
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        anchors: [ImageTextAnchor] = [],
        config: TranslationConfigSnapshot
    ) async throws -> (blocks: [ImageTranslationBlock], usage: TranslationUsageMetrics) {
        if config.usesDemoMock {
            try? await Task.sleep(nanoseconds: 260_000_000)
            let isZH = targetLanguage.isChinese
            let sampleBlocks: [ImageTranslationBlock] = [
                ImageTranslationBlock(
                    id: 0,
                    normalizedRect: CGRect(x: 0.62, y: 0.14, width: 0.24, height: 0.26),
                    translatedText: isZH ? "今天的风真舒服呢！" : "The breeze feels wonderful today!",
                    originalText: "今日の風、気持ちいいね！",
                    direction: isZH ? .vertical : .horizontal,
                    kind: .bubble,
                    scale: .normal
                ),
            ]
            return (sampleBlocks, TranslationUsageMetrics(promptTokens: 420, promptCacheHitTokens: 0, completionTokens: 64))
        }

        let config = try resolveImageRoute(isSensitive: context.isR18, config: config)
        guard let endpoint = config.resolvedEndpointURL else {
            throw TranslationClientError.invalidConfiguration("无效的服务地址")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "未配置 API 密钥")
        }
        guard let prepared = VLMImageCompressor.compressImageForVLM(image, anchors: anchors) else {
            throw TranslationClientError.invalidConfiguration("图片编码失败")
        }

        let targetName: String
        switch targetLanguage {
        case .zhCN: targetName = "Simplified Chinese"
        case .zhTW: targetName = "Traditional Chinese"
        case .enUS: targetName = "English"
        case .ko: targetName = "Korean"
        case .ja: targetName = "Japanese"
        }

        let allowVertical = targetLanguage.isChinese
        let directionRule = allowVertical
            ? #""direction": "vertical" ONLY for vertical text (manga bubbles, vertical taglines, vertical whispers); "horizontal" for all horizontal text (titles, narration strips, poster bars, infographic callouts, horizontal SFX)."#
            : #""direction": always use "horizontal" for this target language."#

        let hasAnchors = !anchors.isEmpty
        let systemPrompt: String
        var contextLines: [String] = []

        if hasAnchors {
            let includeTinyHints = min(prepared.width, prepared.height) < 520
            systemPrompt = """
            You are a precision manga, comic, poster, and infographic translator & typesetter.
            The input image is annotated with numbered visual mark boxes ([1], [2], [3], ...) placed around pre-detected text regions (Set-of-Mark).

            YOUR GOAL: Visually read the real text inside each numbered mark box directly from the image pixels (and spot any unboxed text/SFX that has NO colored box around it), then output strict JSON blocks for clean local typesetting.

            GENERAL RULES:
            0. SKIP WATERMARKS, SIGNATURES & METADATA (HIGHEST PRIORITY):
               - NEVER translate watermarks, tiled preview stamps, repost prohibitions, artist signatures, @handles, social/user IDs, dates, or URLs — EVEN IF a numbered mark box appears on one! Simply OMIT that mark ID.
               - If the image has ONLY watermarks/signatures/handles and no real dialogue or captions, output {"blocks":[]}.
            1. READ PIXELS DIRECTLY USING MARK IDs (ZERO DUPLICATES):
               - Read every character, stylized sound effect, symbol, and punctuation directly from the image pixels inside each numbered box.
               - Assign each real mark ID to at most ONE block via "anchors": [id1, ...]. NEVER emit an extra overlapping "anchors": [] block over an area already covered by a numbered box!
               - If small ruby/furigana marks sit beside main text inside the same speech bubble, include their mark IDs in that bubble's "anchors" list so they are cleanly erased, and translate the sentence only once without repeating the gloss.
            2. GROUPING VS SPLITTING BY VISUAL CONTAINER:
               - ONE SINGLE UNPINCHED BUBBLE / BOX -> ONE BLOCK: If multiple numbered boxes sit inside the EXACT SAME single unpinched oval/rounded speech bubble or single narration box (even with uneven/ragged line breaks or a mid-bubble pause), MERGE all of those mark IDs into ONE block!
               - PINCHED MULTI-LOBE BUBBLES -> ONE BLOCK PER LOBE: If a connected figure-8/peanut/multi-lobe speech bubble has distinct chambers separated by a pinched waist, output ONE separate block per chamber!
               - SEPARATE BUBBLES / CARDS / OVERLAPPING SFX -> SEPARATE BLOCKS: Keep distinct adjacent bubbles, stacked captions, nameplates vs dialogue boxes, and SFX overlapping bubble edges as SEPARATE blocks.
               - PARTIALLY BOXED BUBBLE: If a speech bubble clearly contains an adjacent unboxed column/line right next to a numbered box inside the same bubble border, include BOTH "anchors": [...] AND an expanded "box": [x1,y1,x2,y2] (0..1000) covering ALL text inside that bubble!
            3. SPOT UNBOXED TEXT / STYLIZED SFX:
               - Scan the entire image — especially around speech bubble edges and busy artwork — for any readable text or bold colored/stroked SFX that has NO colored mark box around it.
               - Add a separate block with "anchors": [] and a tight "box": [x1, y1, x2, y2] in 0..1000 (plus optional integer "angle" in -55..55 degrees if tilted).
            4. NATURAL SPACE-MATCHED TRANSLATION & INLINE COLOR EMPHASIS:
               - Translate into natural, lively, idiomatic \(targetName) matching each region's physical space.
               - Do NOT insert manual line breaks (\\n) inside continuous vertical speech bubbles; only use \\n for structured multi-row cards, key-value labels, or distinct subtitle lines.
               - INLINE COLOR EMPHASIS: Only when a single block is mostly one color but highlights specific words/phrases in a distinctly different accent color, wrap ONLY those highlighted words with a preset tag: <red>, <blue>, <pink>, <orange>, <yellow>, <green>, <purple>, <cyan>, <gold>, or <gray> (e.g. 我才是你的<red>老婆</red>). Never use tags when the entire block is uniform in color.
            5. METADATA:
               - \(directionRule)
               - "kind": "bubble" (speech/thought bubble or solid narration box), "caption" (title bar, callout card, badge, sign, UI strip), or "sfx" (floating/overlapping stylized sound effects or unboxed marginalia over artwork).
               - "scale": "small", "normal", or "large".
            6. OUTPUT STRICT JSON ONLY (no markdown, no explanation):
            {"blocks":[{"anchors":[1,2],"original":"visually read source","text":"\(targetName) translation","direction":"vertical","kind":"bubble","scale":"normal"}]}
            If there is no translatable text, output {"blocks":[]}.
            """

            contextLines.append(
                "Visually read the text inside each numbered mark box ([1], [2], ...) on the image and translate all real text into \(targetName). Skip any marks on watermarks/signatures, expand with \"box\" if a bubble has an adjacent unboxed column, and add any completely unboxed SFX/text with anchors:[]."
            )
            contextLines.append("Image dimensions: \(Int(prepared.width))x\(Int(prepared.height)).")
            if let title = context.artworkTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                contextLines.append("Artwork title: \(title)")
            }
            if !context.knownTags.isEmpty {
                contextLines.append("Tags: \(context.knownTags.prefix(6).joined(separator: ", "))")
            }
            let aspectRatio = prepared.width / max(1, prepared.height)
            contextLines.append("Mark list (0..1000 coords):")
            for anchor in anchors.prefix(64) {
                let aabb = anchor.axisAlignedRect(aspectRatio: aspectRatio)
                let x1 = Int((aabb.minX * 1000).rounded())
                let y1 = Int((aabb.minY * 1000).rounded())
                let x2 = Int((aabb.maxX * 1000).rounded())
                let y2 = Int((aabb.maxY * 1000).rounded())
                let dirTag = anchor.isVertical ? "V" : "H"
                let angTag = abs(anchor.angleDeg) >= 6.0 ? " ang=\(Int(anchor.angleDeg.rounded()))°" : ""
                if includeTinyHints {
                    let cleanOCR = anchor.ocrText
                        .replacingOccurrences(of: "\"", with: "'")
                        .replacingOccurrences(of: "\n", with: " ")
                    contextLines.append("  [\(anchor.id)]: dir=\(dirTag)\(angTag) box=[\(x1), \(y1), \(x2), \(y2)] hint=\"\(cleanOCR)\"")
                } else {
                    contextLines.append("  [\(anchor.id)]: dir=\(dirTag)\(angTag) box=[\(x1), \(y1), \(x2), \(y2)]")
                }
            }
        } else {
            systemPrompt = """
            You are a precision manga, comic, poster, and Japanese infographic translator & typesetter.
            Locate EVERY visually distinct real text region so local typesetting covers 100% of the source text with ZERO exposed source text, ZERO translated watermarks, and ZERO text cramming.

            STRICT RULES:
            0. HARD SKIP WATERMARKS & SIGNATURES:
               - NEVER translate watermarks, tiled preview stamps (SAMPLE, 見本, DO NOT REPOST, 無断転載禁止, 転載禁止), artist signatures, @handles, Pixiv IDs, dates, or URLs. If no real translatable text exists, output {"blocks":[]}.
            1. SINGLE BUBBLE UNIFICATION VS MULTI-LOBE SPLITTING:
               - ONE single unpinched oval/box containing ragged or uneven-length wrapped text groups MUST be ONE unified block.
               - Connected / figure-8 / peanut / multi-lobe speech bubbles (joined by a pinched waist), distinct adjacent bubbles/cards, and SFX overlapping bubble edges MUST be split into SEPARATE blocks!
            2. ACCURATE FULL-EXTENT BOUNDING BOXES:
               - "box": [x1, y1, x2, y2] in integers 0..1000 ([0,0]=top-left, [1000,1000]=bottom-right), plus optional integer "angle" in -55..55 degrees when text is clearly tilted.
               - Cover ALL characters and punctuation of that region so ZERO source ink peeks out. Never cram long text into a small box.
            3. SPACE-MATCHED NATURAL TRANSLATION & INLINE COLOR EMPHASIS:
               - Translate into natural, lively, idiomatic \(targetName) matching the visual space of that box. Do NOT insert manual \\n inside continuous vertical manga speech bubbles.
               - Only when a single block is mostly one color but highlights specific words/phrases in a distinctly different accent color, wrap ONLY those highlighted words with a preset tag (<red>, <blue>, <pink>, <orange>, <yellow>, <green>, <purple>, <cyan>, <gold>, <gray>, e.g. 我才是你的<red>老婆</red>). Never use tags on uniform single-color text.
            4. METADATA:
               - \(directionRule)
               - "kind": "bubble" (dialogue/thought/narration with solid background), "caption" (title bar, callout card, badge, info strip), or "sfx" (floating stylized SFX or unboxed text directly over artwork).
               - "scale": "small", "normal", or "large".
            5. OUTPUT STRICT JSON ONLY (emit "original" and "box" before "text"):
            {"blocks":[{"original":"source text in this single region","box":[x1,y1,x2,y2],"text":"\(targetName) translation","direction":"vertical","kind":"bubble","scale":"normal"}]}
            If there is no translatable text, output {"blocks":[]}.
            """

            contextLines.append("Detect every distinct real text region (unifying ragged lines inside one single bubble, splitting pinched peanut bubble lobes and overlapping SFX into separate blocks, skipping all watermarks/signatures), bound each region accurately in 0..1000, and translate into \(targetName).")
            if let title = context.artworkTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                contextLines.append("Artwork title: \(title)")
            }
            if !context.knownTags.isEmpty {
                contextLines.append("Tags: \(context.knownTags.prefix(6).joined(separator: ", "))")
            }
        }

        let userPrompt = contextLines.joined(separator: "\n")

        let modelName = resolvedModelName(config)
        let res = try await executeMultimodalChat(
            endpoint: endpoint,
            apiKey: apiKey,
            modelName: modelName,
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            imageJPEGData: prepared.data,
            imageDetail: "high",
            temperature: 0.10,
            maxTokens: 4096
        )

        if TranslationRefusalDetector.looksLikeRefusal(original: "", output: res.content) {
            throw TranslationClientError.contentFiltered("模型拒绝翻译此图片")
        }

        let blocks = Self.parseImageTranslationBlocks(
            rawContent: res.content,
            imageWidth: prepared.width,
            imageHeight: prepared.height,
            allowVertical: allowVertical,
            anchors: anchors
        )
        return (blocks, res.usage)
    }

    private func executeMultimodalChat(
        endpoint: URL,
        apiKey: String,
        modelName: String,
        systemPrompt: String,
        userPrompt: String,
        imageJPEGData: Data,
        imageDetail: String,
        temperature: Double,
        maxTokens: Int,
        allowHintRetry: Bool = true
    ) async throws -> StreamedResult {
        let dataURL = "data:image/jpeg;base64,\(imageJPEGData.base64EncodedString())"
        var payload: [String: Any] = [
            "model": modelName,
            "temperature": temperature,
            "max_tokens": maxTokens,
            "stream": false,
            "messages": [
                ["role": "system", "content": systemPrompt],
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": userPrompt],
                        ["type": "image_url", "image_url": ["url": dataURL, "detail": imageDetail]],
                    ],
                ],
            ],
        ]
        let addedHint = attachNoThinkingHintIfApplicable(
            payload: &payload,
            endpoint: endpoint,
            modelName: modelName
        )

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TranslationClientError.invalidResponse("非 HTTP 响应")
        }

        if !(200...299).contains(http.statusCode) {
            let msg = parseErrorMessage(from: data) ?? ""
            let low = msg.lowercased()
            if http.statusCode == 401 || http.statusCode == 402 {
                throw TranslationClientError.unauthorized(
                    statusCode: http.statusCode,
                    message: msg.isEmpty ? "API 密钥无效或余额不足" : msg
                )
            }
            if http.statusCode == 429 {
                let retryAfter = Self.parseRetryAfterSeconds(from: http)
                throw TranslationClientError.rateLimited(retryAfter: retryAfter)
            }
            let isContentFilter = low.contains("content") && (low.contains("filter") || low.contains("policy") || low.contains("moderat") || low.contains("safety"))
                || low.contains("inappropriate") || low.contains("sensitive") || low.contains("nsfw")
                || low.contains("risk") || low.contains("inspection")
            if isContentFilter {
                throw TranslationClientError.contentFiltered(msg.isEmpty ? "内容触发安全审查" : msg)
            }
            if http.statusCode == 403 {
                throw TranslationClientError.unauthorized(statusCode: 403, message: msg.isEmpty ? "访问被拒绝" : msg)
            }
            let isVisionReject = low.contains("image_url")
                || low.contains("image input")
                || low.contains("does not support image")
                || low.contains("not support vision")
                || low.contains("multimodal")
                || low.contains("vision")
                || (low.contains("image") && (low.contains("unsupported") || low.contains("not support") || low.contains("invalid") || low.contains("unknown variant")))
                || (low.contains("content") && low.contains("expected a string"))
            if isVisionReject {
                throw TranslationClientError.visionUnsupported(msg.isEmpty ? "当前模型不支持图片输入" : msg)
            }
            if (http.statusCode == 400 || http.statusCode == 422), addedHint, allowHintRetry {
                markNoThinkingHintUnsupported(endpoint: endpoint, model: modelName)
                return try await executeMultimodalChat(
                    endpoint: endpoint,
                    apiKey: apiKey,
                    modelName: modelName,
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    imageJPEGData: imageJPEGData,
                    imageDetail: imageDetail,
                    temperature: temperature,
                    maxTokens: maxTokens,
                    allowHintRetry: false
                )
            }
            if http.statusCode == 400 || http.statusCode == 422 {
                throw TranslationClientError.invalidResponse(msg.isEmpty ? "HTTP \(http.statusCode)" : msg)
            }
            throw TranslationClientError.transientNetwork(msg.isEmpty ? "HTTP \(http.statusCode)" : msg)
        }

        let parsed = try parseCompletionResponse(data: data)
        if parsed.finishReason == "content_filter" {
            throw TranslationClientError.contentFiltered("content_filter")
        }
        return StreamedResult(content: parsed.content, usage: parsed.usage)
    }

    /// Parses structured VLM JSON blocks, resolving pixel-exact Vision `anchors` unions when present
    /// and tolerating markdown code fences plus `0...1`, `0...1000`, or pixel coordinates for VLM-only boxes.
    public static func parseImageTranslationBlocks(
        rawContent: String,
        imageWidth: CGFloat,
        imageHeight: CGFloat,
        allowVertical: Bool,
        anchors: [ImageTextAnchor] = []
    ) -> [ImageTranslationBlock] {
        let stripped = Self.stripThinkBlocks(rawContent).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return [] }

        let jsonString: String
        if let start = stripped.firstIndex(of: "{"), let end = stripped.lastIndex(of: "}"), start < end {
            jsonString = String(stripped[start...end])
        } else if let start = stripped.firstIndex(of: "["), let end = stripped.lastIndex(of: "]"), start < end {
            jsonString = #"{"blocks":"# + String(stripped[start...end]) + "}"
        } else {
            return []
        }

        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawBlocks = root["blocks"] as? [[String: Any]] else {
            return []
        }

        let anchorsByID: [Int: ImageTextAnchor] = Dictionary(uniqueKeysWithValues: anchors.map { ($0.id, $0) })
        let aspectRatio = max(0.1, imageWidth / max(1, imageHeight))
        var usedAnchorIDs = Set<Int>()
        var anchoredResult: [(block: ImageTranslationBlock, aabb: CGRect)] = []
        var unanchoredEntries: [(entry: [String: Any], translated: String, original: String)] = []

        func parseOptionalBox(from entry: [String: Any]) -> CGRect? {
            guard let rawBox = (entry["box"] as? [Any]) ?? (entry["bbox"] as? [Any]) ?? (entry["bbox_2d"] as? [Any]),
                  rawBox.count == 4 else { return nil }
            let nums: [CGFloat] = rawBox.compactMap { v -> CGFloat? in
                if let d = v as? Double { return CGFloat(d) }
                if let i = v as? Int { return CGFloat(i) }
                if let s = v as? String, let d = Double(s) { return CGFloat(d) }
                return nil
            }
            guard nums.count == 4 else { return nil }
            let maxVal = nums.max() ?? 0
            let nx1: CGFloat
            let ny1: CGFloat
            let nx2: CGFloat
            let ny2: CGFloat
            if maxVal <= 1.05 {
                nx1 = nums[0]; ny1 = nums[1]; nx2 = nums[2]; ny2 = nums[3]
            } else if maxVal <= 1005 {
                nx1 = nums[0] / 1000.0; ny1 = nums[1] / 1000.0; nx2 = nums[2] / 1000.0; ny2 = nums[3] / 1000.0
            } else {
                let w = max(imageWidth, 1)
                let h = max(imageHeight, 1)
                nx1 = nums[0] / w; ny1 = nums[1] / h; nx2 = nums[2] / w; ny2 = nums[3] / h
            }
            let left = min(max(0, min(nx1, nx2)), 0.99)
            let right = min(max(left + 0.015, max(nx1, nx2)), 1.0)
            let top = min(max(0, min(ny1, ny2)), 0.99)
            let bottom = min(max(top + 0.015, max(ny1, ny2)), 1.0)
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }

        func parseOptionalAngle(from entry: [String: Any]) -> Double {
            let raw = entry["angle"] ?? entry["angleDeg"] ?? entry["rotation"]
            let deg: Double
            if let d = raw as? Double { deg = d }
            else if let i = raw as? Int { deg = Double(i) }
            else if let s = raw as? String, let d = Double(s.replacingOccurrences(of: "°", with: "").trimmingCharacters(in: .whitespaces)) { deg = d }
            else { return 0 }
            let clamped = min(55.0, max(-55.0, deg))
            return abs(clamped) >= 6.0 ? clamped : 0
        }

        func buildBlock(
            id: Int,
            rect: CGRect,
            angleDeg: Double,
            translated: String,
            original: String,
            entry: [String: Any]
        ) -> ImageTranslationBlock? {
            guard rect.width >= 0.015, rect.height >= 0.015, !(rect.width > 0.92 && rect.height > 0.92) else {
                return nil
            }
            let rawDir = (entry["direction"] as? String ?? entry["orientation"] as? String ?? "").lowercased()
            let direction: ImageTextDirection
            if !allowVertical {
                direction = .horizontal
            } else if rawDir == "vertical" || rawDir == "v" {
                direction = .vertical
            } else if rawDir == "horizontal" || rawDir == "h" {
                direction = .horizontal
            } else {
                direction = (rect.height > rect.width * 1.15) ? .vertical : .horizontal
            }
            let rawKind = (entry["kind"] as? String ?? entry["type"] as? String ?? "").lowercased()
            let kind = ImageTextKind(rawValue: rawKind) ?? .bubble
            let rawScale = (entry["scale"] as? String ?? entry["size"] as? String ?? "").lowercased()
            let scale = ImageTextScale(rawValue: rawScale) ?? .normal
            return ImageTranslationBlock(
                id: id,
                normalizedRect: rect,
                translatedText: translated,
                originalText: original.isEmpty ? translated : original,
                direction: direction,
                kind: kind,
                scale: scale,
                angleDeg: angleDeg
            )
        }

        // Pass 1: Process all anchor-backed blocks first so pixel-accurate Vision grounding takes precedence.
        for entry in rawBlocks.prefix(48) {
            let translated = (entry["text"] as? String ?? entry["translated"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !translated.isEmpty else { continue }
            let original = (entry["original"] as? String ?? entry["source"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if !anchorsByID.isEmpty, let rawAnchorIDs = entry["anchors"] as? [Any], !rawAnchorIDs.isEmpty {
                let ids: [Int] = rawAnchorIDs.compactMap { v in
                    if let i = v as? Int { return i }
                    if let d = v as? Double { return Int(d) }
                    if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
                    return nil
                }
                let matched = ids.compactMap { id -> ImageTextAnchor? in
                    guard !usedAnchorIDs.contains(id), let anc = anchorsByID[id] else { return nil }
                    return anc
                }
                if !matched.isEmpty {
                    matched.forEach { usedAnchorIDs.insert($0.id) }
                    let resolvedRect: CGRect
                    let resolvedAngle: Double
                    let aabbForOverlap: CGRect

                    let consistentTiltAngle: Double? = {
                        let tilted = matched.filter { abs($0.angleDeg) >= 6.0 }
                        guard !tilted.isEmpty else { return nil }
                        let mean = tilted.map(\.angleDeg).reduce(0, +) / Double(tilted.count)
                        // Allow merging multiple anchors along the same tilted line/banner if every tilted piece agrees within 10 deg
                        guard tilted.allSatisfy({ abs($0.angleDeg - mean) <= 10.0 }) else { return nil }
                        return mean
                    }()

                    if let meanAngle = consistentTiltAngle, abs(meanAngle) >= 6.0 {
                        // Compute tight unified rotated OBB across all matched anchors along the shared baseline!
                        let rad = CGFloat(meanAngle * .pi / 180.0)
                        let cosA = cos(rad)
                        let sinA = sin(rad)
                        var minU = CGFloat.greatestFiniteMagnitude
                        var maxU = -CGFloat.greatestFiniteMagnitude
                        var minV = CGFloat.greatestFiniteMagnitude
                        var maxV = -CGFloat.greatestFiniteMagnitude

                        for anc in matched {
                            let r = anc.normalizedRect
                            let aRad = CGFloat(anc.angleDeg * .pi / 180.0)
                            let aCos = cos(aRad)
                            let aSin = sin(aRad)
                            let cx = r.midX * aspectRatio
                            let cy = r.midY
                            let hw = r.width * 0.5 * aspectRatio
                            let hh = r.height * 0.5
                            let localCorners = [
                                CGPoint(x: -hw, y: -hh), CGPoint(x: hw, y: -hh),
                                CGPoint(x: hw, y: hh), CGPoint(x: -hw, y: hh),
                            ]
                            for lc in localCorners {
                                let gx = cx + lc.x * aCos - lc.y * aSin
                                let gy = cy + lc.x * aSin + lc.y * aCos
                                let u = gx * cosA + gy * sinA
                                let v = -gx * sinA + gy * cosA
                                minU = min(minU, u)
                                maxU = max(maxU, u)
                                minV = min(minV, v)
                                maxV = max(maxV, v)
                            }
                        }
                        let obbW = (maxU - minU) / aspectRatio
                        let obbH = maxV - minV
                        let midU = (minU + maxU) * 0.5
                        let midV = (minV + maxV) * 0.5
                        let centerX = (midU * cosA - midV * sinA) / aspectRatio
                        let centerY = midU * sinA + midV * cosA
                        let padX = max(0.010, min(0.024, obbW * 0.08))
                        let padY = max(0.006, min(0.018, obbH * 0.12))
                        let w = min(0.95, obbW + padX * 2)
                        let h = min(0.95, obbH + padY * 2)
                        resolvedRect = CGRect(
                            x: max(0.0, centerX - w * 0.5),
                            y: max(0.0, centerY - h * 0.5),
                            width: w,
                            height: h
                        )
                        resolvedAngle = meanAngle
                        let dummy = ImageTextAnchor(id: 0, normalizedRect: resolvedRect, ocrText: "", isVertical: false, angleDeg: meanAngle)
                        aabbForOverlap = dummy.axisAlignedRect(aspectRatio: aspectRatio)
                    } else {
                        var union = matched[0].axisAlignedRect(aspectRatio: aspectRatio)
                        for anc in matched.dropFirst() {
                            union = union.union(anc.axisAlignedRect(aspectRatio: aspectRatio))
                        }
                        // Allow safe VLM box expansion when Vision missed an adjacent faint/handwritten column in the same bubble.
                        if let vlmBox = parseOptionalBox(from: entry) {
                            let expandedAnchor = union.insetBy(dx: -0.045, dy: -0.025)
                            let unionArea = max(1e-6, union.width * union.height)
                            let vlmArea = vlmBox.width * vlmBox.height
                            if expandedAnchor.intersects(vlmBox), vlmArea <= unionArea * 2.6, vlmArea < 0.35 {
                                union = union.union(vlmBox)
                            }
                        }
                        let padX = max(0.010, min(0.024, union.width * 0.08))
                        let padY = max(0.006, min(0.020, union.height * 0.06))
                        let left = max(0.0, union.minX - padX)
                        let top = max(0.0, union.minY - padY)
                        let right = min(1.0, union.maxX + padX)
                        let bottom = min(1.0, union.maxY + padY)
                        resolvedRect = CGRect(x: left, y: top, width: max(0.015, right - left), height: max(0.015, bottom - top))
                        resolvedAngle = 0
                        aabbForOverlap = resolvedRect
                    }

                    if let block = buildBlock(
                        id: anchoredResult.count,
                        rect: resolvedRect,
                        angleDeg: resolvedAngle,
                        translated: translated,
                        original: original,
                        entry: entry
                    ) {
                        anchoredResult.append((block, aabbForOverlap))
                    }
                    continue
                }
            }
            unanchoredEntries.append((entry, translated, original))
        }

        // Pass 2: Process truly unanchored stylized SFX/titles, deduplicating any box that overlaps an anchor-backed block.
        var finalBlocks: [ImageTranslationBlock] = anchoredResult.map(\.block)
        var placedAABBs: [CGRect] = anchoredResult.map(\.aabb)

        for item in unanchoredEntries {
            guard let rect = parseOptionalBox(from: item.entry) else { continue }
            let area = max(1e-6, rect.width * rect.height)
            let isDuplicate = placedAABBs.contains { existing in
                let inter = rect.intersection(existing)
                guard !inter.isNull, inter.width > 0, inter.height > 0 else { return false }
                let interArea = inter.width * inter.height
                let exArea = max(1e-6, existing.width * existing.height)
                let iou = interArea / (area + exArea - interArea)
                let minRatio = interArea / min(area, exArea)
                return iou >= 0.25 || minRatio >= 0.45
            }
            guard !isDuplicate else { continue }

            let angleDeg = parseOptionalAngle(from: item.entry)
            if let block = buildBlock(
                id: finalBlocks.count,
                rect: rect,
                angleDeg: angleDeg,
                translated: item.translated,
                original: item.original,
                entry: item.entry
            ) {
                finalBlocks.append(block)
                placedAABBs.append(rect)
            }
        }
        return finalBlocks
    }

    private static func shouldFallbackToAppleNative(for error: TranslationClientError) -> Bool {
        switch error {
        case .contentFiltered, .transientNetwork, .invalidResponse, .rateLimited, .invalidConfiguration:
            return true
        case .visionUnsupported:
            return false
        case .unauthorized(let statusCode, _):
            return statusCode == 403
        }
    }

    private static func extractNovelExcerpt(from userPrompt: String) -> String {
        if let marker = userPrompt.range(of: "[Excerpt]\n") {
            return String(userPrompt[marker.upperBound...])
        }
        return userPrompt
    }

    // MARK: - Core SSE Streaming Transport with Safe Thinking-Hint Fallback

    private struct StreamedResult {
        let content: String
        let usage: TranslationUsageMetrics
    }

    private func resolvedModelName(_ config: TranslationConfigSnapshot) -> String {
        let trimmed = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? TranslationConfigSnapshot.defaultModel : trimmed
    }

    private func hintCacheKey(endpoint: URL, model: String) -> String {
        "\(endpoint.absoluteString)|\(model.lowercased())"
    }

    private func shouldAttachNoThinkingHint(endpoint: URL, model: String) -> Bool {
        hintLock.lock()
        defer { hintLock.unlock() }
        return !disableHintsDisabledForKeys.contains(hintCacheKey(endpoint: endpoint, model: model))
    }

    private func markNoThinkingHintUnsupported(endpoint: URL, model: String) {
        hintLock.lock()
        disableHintsDisabledForKeys.insert(hintCacheKey(endpoint: endpoint, model: model))
        hintLock.unlock()
    }

    /// Attaches provider-appropriate thinking-disable parameters for models/endpoints known to enable
    /// slow hidden reasoning by default (DeepSeek V3.2/Flash/Chat, Gemini 2.5/3, Qwen3, GLM-4.5/4.6, Doubao/Seed).
    /// Unsupported endpoints are auto-detected on HTTP 400/422 and cached so we never pay a second retry.
    /// Returns true if an optional hint field was added.
    @discardableResult
    private func attachNoThinkingHintIfApplicable(
        payload: inout [String: Any],
        endpoint: URL,
        modelName: String
    ) -> Bool {
        guard shouldAttachNoThinkingHint(endpoint: endpoint, model: modelName) else { return false }
        let low = modelName.lowercased()
        let host = endpoint.host?.lowercased() ?? ""

        // DashScope (Aliyun) uses `enable_thinking: false` across Qwen3 & DeepSeek endpoints.
        if host.contains("dashscope") && (low.contains("deepseek") || low.contains("qwen")) {
            payload["enable_thinking"] = false
            return true
        }
        // DeepSeek API (V3.2 / deepseek-flash / deepseek-chat / deepseek-v3) & relays:
        // Explicitly disable hidden thinking (`thinking: { "type": "disabled" }`) to eliminate 10s+ stalls.
        // Skip dedicated reasoning-only aliases (`reasoner`, `-r1`) unless explicitly overridden.
        if low.contains("deepseek") && !low.contains("reasoner") && !low.contains("-r1") {
            payload["thinking"] = ["type": "disabled"]
            return true
        }
        if low.contains("qwen3") || low.contains("qwen-3") {
            payload["enable_thinking"] = false
            return true
        }
        if low.contains("gemini-2.5") || low.contains("gemini-3") {
            payload["reasoning_effort"] = "none"
            return true
        }
        if low.contains("glm-4.5") || low.contains("glm-4.6") || low.contains("doubao") || low.contains("seed-1") {
            payload["thinking"] = ["type": "disabled"]
            return true
        }
        return false
    }

    private func executeStreamingChat(
        endpoint: URL,
        apiKey: String,
        modelName: String,
        systemPrompt: String,
        userPrompt: String,
        temperature: Double,
        allowHintRetry: Bool = true,
        onDelta: (String) -> Void
    ) async throws -> StreamedResult {
        var payload: [String: Any] = [
            "model": modelName,
            "temperature": temperature,
            "stream": true,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        let addedHint = attachNoThinkingHintIfApplicable(
            payload: &payload,
            endpoint: endpoint,
            modelName: modelName
        )

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream, application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let asyncBytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (asyncBytes, response) = try await session.bytes(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw TranslationClientError.invalidResponse("非 HTTP 响应")
        }

        // Non-2xx status: read error body and classify
        if !(200...299).contains(http.statusCode) {
            let errData = try await collectData(from: asyncBytes, maxBytes: 32_768)
            if http.statusCode == 401 || http.statusCode == 402 {
                let msg = parseErrorMessage(from: errData) ?? "API Key 无效或账户余额不足（HTTP \(http.statusCode)）"
                throw TranslationClientError.unauthorized(statusCode: http.statusCode, message: msg)
            }
            if http.statusCode == 403 {
                let msg = parseErrorMessage(from: errData) ?? "访问被拒绝或触发内容审核（HTTP 403）"
                let low = msg.lowercased()
                if low.contains("content") || low.contains("filter") || low.contains("safety")
                    || low.contains("inappropriate") || low.contains("policy") || low.contains("risk")
                    || low.contains("sensitive") || low.contains("moder") {
                    throw TranslationClientError.contentFiltered(msg)
                }
                throw TranslationClientError.unauthorized(statusCode: 403, message: msg)
            }
            if http.statusCode == 429 {
                let retryAfter = Self.parseRetryAfterSeconds(from: http)
                throw TranslationClientError.rateLimited(retryAfter: retryAfter)
            }
            if http.statusCode == 400 || http.statusCode == 422 {
                let msg = parseErrorMessage(from: errData) ?? ""
                let low = msg.lowercased()
                let isContentFilter = low.contains("content") || low.contains("filter") || low.contains("safety")
                    || low.contains("inappropriate") || low.contains("policy") || low.contains("risk")
                    || low.contains("sensitive") || low.contains("inspection")
                // If optional thinking-disable hint wasn't supported by this proxy/model, disable it & retry once cleanly.
                if addedHint && allowHintRetry && !isContentFilter {
                    markNoThinkingHintUnsupported(endpoint: endpoint, model: modelName)
                    return try await executeStreamingChat(
                        endpoint: endpoint,
                        apiKey: apiKey,
                        modelName: modelName,
                        systemPrompt: systemPrompt,
                        userPrompt: userPrompt,
                        temperature: temperature,
                        allowHintRetry: false,
                        onDelta: onDelta
                    )
                }
                if isContentFilter {
                    throw TranslationClientError.contentFiltered(msg)
                }
                throw TranslationClientError.invalidResponse(msg.isEmpty ? "HTTP \(http.statusCode)" : msg)
            }
            let msg = parseErrorMessage(from: errData) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.transientNetwork(msg)
        }

        // If upstream proxy ignored `stream: true` and returned plain JSON, decode cleanly.
        let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if contentType.contains("application/json") && !contentType.contains("event-stream") {
            let data = try await collectData(from: asyncBytes, maxBytes: 2_097_152)
            let parsed = try parseCompletionResponse(data: data)
            if parsed.finishReason == "content_filter" {
                throw TranslationClientError.contentFiltered("content_filter")
            }
            if !parsed.content.isEmpty {
                onDelta(parsed.content)
            }
            return StreamedResult(content: parsed.content, usage: parsed.usage)
        }

        // Parse true SSE stream line-by-line!
        var fullContent = ""
        var rawNonSSEFallback = ""
        var sawAnySSEData = false
        var sawDoneMarker = false
        var finishReason: String?
        var finalUsage: TranslationUsageMetrics?
        var thinkFilter = StreamingThinkTagFilter()

        do {
            for try await rawLine in asyncBytes.lines {
                try Task.checkCancellation()
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if line.isEmpty || line.hasPrefix(":") { continue }

                if line.hasPrefix("data:") {
                    sawAnySSEData = true
                    let payloadStr = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payloadStr == "[DONE]" {
                        sawDoneMarker = true
                        break
                    }
                    guard let jsonData = payloadStr.data(using: .utf8),
                          let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
                        continue
                    }
                    if let u = extractUsage(from: root) {
                        finalUsage = u
                    }
                    if let choices = root["choices"] as? [[String: Any]], let first = choices.first {
                        if let fr = first["finish_reason"] as? String, !fr.isEmpty {
                            if fr == "content_filter" {
                                throw TranslationClientError.contentFiltered("content_filter")
                            }
                            finishReason = fr
                        }
                        if let delta = first["delta"] as? [String: Any],
                           let piece = delta["content"] as? String,
                           !piece.isEmpty {
                            let visible = thinkFilter.consume(piece)
                            if !visible.isEmpty {
                                fullContent.append(visible)
                                onDelta(visible)
                            }
                        } else if let msg = first["message"] as? [String: Any],
                                  let piece = msg["content"] as? String,
                                  !piece.isEmpty {
                            let visible = Self.stripThinkBlocks(piece)
                            if !visible.isEmpty {
                                fullContent.append(visible)
                                onDelta(visible)
                            }
                        }
                    }
                } else if !sawAnySSEData {
                    rawNonSSEFallback.append(line)
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch let clientErr as TranslationClientError {
            throw clientErr
        } catch {
            // 用户决策：SSE 流式传输中途抛非取消异常时绝不吞错，严禁将半截残缺译文当作成功结果写入 30 天缓存。
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }

        // Some proxies omit `Content-Type: application/json` while still returning non-SSE JSON body
        if !sawAnySSEData && !rawNonSSEFallback.isEmpty,
           let fallbackData = rawNonSSEFallback.data(using: .utf8),
           let parsed = try? parseCompletionResponse(data: fallbackData) {
            if parsed.finishReason == "content_filter" {
                throw TranslationClientError.contentFiltered("content_filter")
            }
            if parsed.finishReason == "length" {
                throw TranslationClientError.invalidResponse("模型输出因长度限制被截断")
            }
            if !parsed.content.isEmpty {
                onDelta(parsed.content)
            }
            return StreamedResult(content: parsed.content, usage: parsed.usage)
        }

        // Verify the SSE stream terminated cleanly with `[DONE]` or a non-empty `finish_reason`
        // so silent premature EOFs never poison the 30-day cache with truncated translations.
        if sawAnySSEData {
            if finishReason == "length" {
                throw TranslationClientError.invalidResponse("模型输出因长度限制被截断")
            }
            if !sawDoneMarker && finishReason == nil {
                throw TranslationClientError.transientNetwork("SSE 流提前中断，未收到结束标记")
            }
        }

        let remaining = thinkFilter.flush()
        if !remaining.isEmpty {
            fullContent.append(remaining)
            onDelta(remaining)
        }

        let usage = finalUsage ?? TranslationUsageMetrics(
            promptTokens: max(1, (systemPrompt.count + userPrompt.count) / 3),
            promptCacheHitTokens: 0,
            completionTokens: max(1, fullContent.count / 2)
        )
        return StreamedResult(content: fullContent, usage: usage)
    }

    private func collectData(from bytes: URLSession.AsyncBytes, maxBytes: Int) async throws -> Data {
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= maxBytes { break }
        }
        return data
    }

    // MARK: - Message Builders & Parsers

    private func buildUserMessage(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        isSingle: Bool
    ) -> String {
        var lines: [String] = []
        lines.append("Target: \(targetLanguage.promptTargetName)")
        if let ctxHeader = context.promptHeader {
            lines.append(ctxHeader)
        }
        if isSingle, let only = items.first {
            lines.append("[SINGLE]")
            lines.append(only.text)
        } else {
            lines.append("[BATCH]")
            for item in items {
                let encoded = item.text
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\n", with: "⏎")
                lines.append("[\(item.id)] \(encoded)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Parses a single streamed batch line such as `[0] 雨后的午后`, `⟦0⟧ 雨后的午后`,
    /// `- [0] 雨后的午后`, `0: 雨后的午后`, `0：雨后的午后`, or `0. 雨后的午后`.
    public static func parseIndexedLine(_ rawLine: String) -> (Int, String)? {
        var trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("```") else { return nil }

        // Strip optional leading markdown list bullet (`- `, `* `, `• `)
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("• ") {
            trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }

        // Fast-path `[id] text`
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let numStr = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
            if let id = Int(numStr) {
                let rest = String(trimmed[trimmed.index(after: close)...])
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "⏎", with: "\n")
                if !rest.isEmpty { return (id, rest) }
            }
        }

        // Tolerant fallback `⟦id⟧ text`
        if trimmed.hasPrefix("⟦"), let close = trimmed.firstIndex(of: "⟧") {
            let numStr = String(trimmed[trimmed.index(after: trimmed.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
            if let id = Int(numStr) {
                let rest = String(trimmed[trimmed.index(after: close)...])
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "⏎", with: "\n")
                if !rest.isEmpty { return (id, rest) }
            }
        }

        // Tolerant fallback `(id) text`, `id: text`, `id：text`, `id. text`, `id) text`
        var idx = trimmed.startIndex
        if idx < trimmed.endIndex && trimmed[idx] == "(" {
            idx = trimmed.index(after: idx)
        }
        let digitStart = idx
        while idx < trimmed.endIndex, trimmed[idx].isASCII, trimmed[idx].isNumber {
            idx = trimmed.index(after: idx)
        }
        if idx > digitStart, idx < trimmed.endIndex,
           let id = Int(trimmed[digitStart..<idx]) {
            let sep = trimmed[idx]
            if sep == ":" || sep == "：" || sep == "." || sep == ")" || sep == "、" {
                let afterSep = trimmed.index(after: idx)
                let rest = String(trimmed[afterSep...])
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "⏎", with: "\n")
                if !rest.isEmpty { return (id, rest) }
            }
        }

        return nil
    }

    /// Removes any `<think>...</think>` blocks emitted inline by reasoning proxies.
    public static func stripThinkBlocks(_ text: String) -> String {
        guard text.contains("<think>") else { return text }
        var output = text
        while let start = output.range(of: "<think>") {
            if let end = output.range(of: "</think>", range: start.upperBound..<output.endIndex) {
                output.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                output.removeSubrange(start.lowerBound..<output.endIndex)
                break
            }
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stateful streaming filter that suppresses `<think>...</think>` reasoning chunks in real time.
    private struct StreamingThinkTagFilter {
        private var insideThink = false
        private var pending = ""

        mutating func consume(_ chunk: String) -> String {
            pending.append(chunk)
            var out = ""
            while !pending.isEmpty {
                if insideThink {
                    if let endRange = pending.range(of: "</think>") {
                        pending.removeSubrange(pending.startIndex..<endRange.upperBound)
                        insideThink = false
                    } else {
                        // Keep at most 8 trailing chars in case `</think>` splits across chunks
                        if pending.count > 8 {
                            pending.removeFirst(pending.count - 8)
                        }
                        break
                    }
                } else {
                    if let startRange = pending.range(of: "<think>") {
                        out.append(contentsOf: pending[..<startRange.lowerBound])
                        pending.removeSubrange(pending.startIndex..<startRange.upperBound)
                        insideThink = true
                    } else if let lt = pending.lastIndex(of: "<"),
                              "<think>".hasPrefix(String(pending[lt...])) {
                        out.append(contentsOf: pending[..<lt])
                        pending = String(pending[lt...])
                        break
                    } else {
                        out.append(pending)
                        pending.removeAll(keepingCapacity: true)
                    }
                }
            }
            return out
        }

        mutating func flush() -> String {
            defer { pending.removeAll() }
            return insideThink ? "" : pending
        }
    }

    private struct ParsedCompletion {
        let content: String
        let finishReason: String?
        let usage: TranslationUsageMetrics
    }

    private func extractUsage(from root: [String: Any]) -> TranslationUsageMetrics? {
        guard let u = root["usage"] as? [String: Any] else { return nil }
        let prompt = (u["prompt_tokens"] as? Int) ?? 0
        let completion = (u["completion_tokens"] as? Int) ?? 0
        guard prompt > 0 || completion > 0 else { return nil }
        let cacheHit = (u["prompt_cache_hit_tokens"] as? Int)
            ?? ((u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int)
            ?? 0
        return TranslationUsageMetrics(
            promptTokens: prompt,
            promptCacheHitTokens: cacheHit,
            completionTokens: completion
        )
    }

    private func parseCompletionResponse(data: Data) throws -> ParsedCompletion {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationClientError.invalidResponse(
                PixAPL10n.text(
                    "ai_translation_empty_response",
                    language: PixAPRuntime.shared.settings.language,
                    fallback: "未收到有效译文，请检查服务地址与模型设置"
                )
            )
        }
        let finishReason = first["finish_reason"] as? String
        let usage = extractUsage(from: root) ?? .zero
        return ParsedCompletion(content: Self.stripThinkBlocks(content), finishReason: finishReason, usage: usage)
    }

    private func parseBatchOutput(
        content: String,
        originals: [(id: Int, text: String)]
    ) -> ([Int: String], Set<Int>) {
        let cleaned = stripCodeFences(content)
        let originalByID = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, $0.text) })
        var translated: [Int: String] = [:]
        var refused: Set<Int> = []

        // 1) Primary line-delimited `[id] translation` format
        for line in cleaned.components(separatedBy: .newlines) {
            if let (id, parsedText) = Self.parseIndexedLine(line), let orig = originalByID[id] {
                let text = Self.sanitizeTranslatedOutput(parsedText, original: orig)
                if TranslationRefusalDetector.looksLikeRefusal(original: orig, output: text) {
                    refused.insert(id)
                } else {
                    translated[id] = text
                }
            }
        }
        if !translated.isEmpty || !refused.isEmpty {
            return (translated, refused)
        }

        // 2) Fallback: JSON object `{"items":[{"id":0,"t":"..."}]}` (supports both Int and String IDs)
        if let jsonData = extractJSONObjectData(from: cleaned),
           let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
           let arr = root["items"] as? [[String: Any]] {
            for entry in arr {
                let id: Int? = (entry["id"] as? Int) ?? (entry["id"] as? String).flatMap(Int.init)
                guard let id,
                      let rawText = (entry["t"] as? String) ?? (entry["text"] as? String) else { continue }
                let orig = originalByID[id] ?? ""
                let text = Self.sanitizeTranslatedOutput(rawText, original: orig)
                if TranslationRefusalDetector.looksLikeRefusal(original: orig, output: text) {
                    refused.insert(id)
                } else {
                    translated[id] = text
                }
            }
            return (translated, refused)
        }

        if let first = originals.first,
           TranslationRefusalDetector.looksLikeRefusal(original: first.text, output: cleaned) {
            return ([:], Set(originals.map(\.id)))
        }
        return ([:], [])
    }

    private func stripCodeFences(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: nl)...])
            }
            if s.hasSuffix("```") {
                s = String(s.dropLast(3))
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func extractJSONObjectData(from text: String) -> Data? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        return String(text[start...end]).data(using: .utf8)
    }

    private static func parseRetryAfterSeconds(from http: HTTPURLResponse) -> TimeInterval? {
        guard let raw = http.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let value = TimeInterval(raw),
              value.isFinite,
              value > 0 else {
            return nil
        }
        return min(value, 86_400)
    }

    private func parseErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
            return msg
        }
        return root["message"] as? String
    }

    // MARK: - Non-Streaming JSON Completion for AI Content Filter Engine

    /// Executes a compact, low-temperature non-streaming chat completion for structured JSON filter verdicts
    /// (filter-only or fused filter+translation), reusing endpoint normalization and thinking-disable hint caching.
    public func executeJSONFilterCompletion(
        systemPrompt: String,
        userPrompt: String,
        config: TranslationConfigSnapshot,
        maxTokens: Int = 1024,
        allowHintRetry: Bool = true
    ) async throws -> (content: String, usage: TranslationUsageMetrics) {
        guard let endpoint = config.resolvedEndpointURL else {
            throw TranslationClientError.invalidConfiguration("Invalid API Base URL")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "Missing API Key")
        }
        let modelName = resolvedModelName(config)

        var payload: [String: Any] = [
            "model": modelName,
            "temperature": 0.0,
            "max_tokens": maxTokens,
            "stream": false,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt],
            ],
        ]
        let attachedHint = attachNoThinkingHintIfApplicable(
            payload: &payload,
            endpoint: endpoint,
            modelName: modelName
        )

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TranslationClientError.transientNetwork(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw TranslationClientError.invalidResponse("Non-HTTP response")
        }
        if (http.statusCode == 400 || http.statusCode == 422), attachedHint, allowHintRetry {
            markNoThinkingHintUnsupported(endpoint: endpoint, model: modelName)
            return try await executeJSONFilterCompletion(
                systemPrompt: systemPrompt,
                userPrompt: userPrompt,
                config: config,
                maxTokens: maxTokens,
                allowHintRetry: false
            )
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            if http.statusCode == 401 || http.statusCode == 402 || http.statusCode == 403 {
                throw TranslationClientError.unauthorized(statusCode: http.statusCode, message: msg)
            }
            if http.statusCode == 429 {
                let retryAfter = Self.parseRetryAfterSeconds(from: http)
                throw TranslationClientError.rateLimited(retryAfter: retryAfter)
            }
            throw TranslationClientError.transientNetwork(msg)
        }
        let parsed = try parseCompletionResponse(data: data)
        if parsed.finishReason == "content_filter" {
            throw TranslationClientError.contentFiltered("Filter response rejected by provider")
        }
        if parsed.finishReason == "length" {
            throw TranslationClientError.invalidResponse("Filter JSON response truncated")
        }
        return (parsed.content, parsed.usage)
    }
}
