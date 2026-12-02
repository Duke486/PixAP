import Foundation

/// Errors classified for retry, negative caching, AIMD rate limiting, and circuit-breaking.
enum TranslationClientError: Error, Equatable, Sendable {
    case invalidConfiguration(String)
    case unauthorized(statusCode: Int, message: String)   // 401 / 402 -> global circuit breaker
    case rateLimited(retryAfter: TimeInterval?)           // 429 -> AIMD backoff
    case contentFiltered(String)                          // 400 content_filter / refusal
    case transientNetwork(String)
    case invalidResponse(String)
}

struct TranslationUsageMetrics: Sendable {
    let promptTokens: Int
    let promptCacheHitTokens: Int
    let completionTokens: Int

    static let zero = TranslationUsageMetrics(promptTokens: 0, promptCacheHitTokens: 0, completionTokens: 0)
}

struct TranslationBatchResponse: Sendable {
    let translationsByID: [Int: String]
    let refusedIDs: Set<Int>
    let usage: TranslationUsageMetrics
}

struct TranslationConnectionTestResult: Sendable {
    let latencyMs: Int
    let model: String
    let sampleOutput: String
}

/// Detects common LLM refusal phrases across Chinese, English, and Japanese so refusal boilerplate
/// is never displayed in place of original Pixiv titles, captions, or comments.
enum TranslationRefusalDetector {
    /// Strictly unambiguous LLM policy refusal phrases only — never match everyday
    /// conversational words (e.g. "抱歉", "我无法", "我不能", "涉及到", "不适宜")
    /// that routinely appear in translated Pixiv artwork captions and comments.
    private static let refusalFragments: [String] = [
        "无法翻译", "不能翻译", "拒绝翻译", "无法处理该内容",
        "内容政策", "使用政策", "安全政策", "安全准则",
        "成人内容", "色情内容", "违反了",
        "as an ai", "i cannot translate", "i can't translate", "i'm unable to translate",
        "cannot translate", "can't translate", "unable to translate",
        "cannot fulfill", "content policy", "safety guidelines",
        "explicit content", "nsfw content",
        "翻訳できません", "翻訳することができません", "コンテンツポリシー"
    ]

    static func looksLikeRefusal(original: String, output: String) -> Bool {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let lowOut = trimmed.lowercased()
        let lowOrig = original.lowercased()

        for fragment in refusalFragments {
            // Only flag as refusal if the original text itself didn't already contain that phrase.
            if lowOut.contains(fragment) && !lowOrig.contains(fragment) {
                return true
            }
        }
        return false
    }
}

/// Protocol so `TranslationScheduler` can be tested deterministically without real network calls.
protocol TranslationBackend: Sendable {
    func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot
    ) async throws -> TranslationBatchResponse

    func testConnection(config: TranslationConfigSnapshot) async throws -> TranslationConnectionTestResult
}

/// OpenAI-compatible HTTP client tuned for DeepSeek API Flash (`deepseek-flash`) and prefix caching.
final class OpenAICompatibleClient: TranslationBackend, @unchecked Sendable {
    static let shared = OpenAICompatibleClient()

    /// Byte-identical static system prompt across every single request to maximize DeepSeek
    /// server-side Prefix Cache hit rate (90% input discount + lower TTFT).
    static let staticSystemPrompt = """
    You are a veteran ACGN, anime, game, Vocaloid, and Pixiv illustration-community localization translator.
    Translate into natural, idiomatic, lively target-language phrasing that feels written by a native ACGN fan or illustrator—never stiff, robotic, or word-for-word literal.

    Core ACGN & Pixiv Localization Rules:
    1. Canonical ACGN Names (CRITICAL): Always use widely accepted official or community-standard localized names for anime, manga, game, Vocaloid, and VTuber characters, franchises, and pairings—NEVER do mechanical phonetic transliteration.
       - Examples (for Chinese): Miku / Hatsune Miku / ミク -> 初音未来 (NEVER 米库), Rin / Len -> 镜音铃 / 镜音连, Luka -> 巡音流歌, GUMI -> GUMI, Frieren -> 芙莉莲, Bocchi -> 孤独摇滚 / 波奇, Blue Archive / ブルアカ -> 蔚蓝档案, Arknights / アークナイツ -> 明日方舟, Genshin / 原神 -> 原神, Honkai: Star Rail / スタレ -> 崩坏：星穹铁道, Touhou / 東方 -> 东方Project, Uma Musume / ウマ娘 -> 赛马娘, FGO -> FGO, Project Sekai / プロセカ -> 世界计划.
       - For unfamiliar artist pen names, original character names without an established localized name, or stylized English/Romaji titles where transliteration sounds awkward, keep the original name or adapt gracefully rather than forcing clunky phonetic syllables.
    2. Pixiv & Doujin Terminology: Render illustrator/fandom slang naturally (e.g. 落書き/rkgk -> 随手涂鸦/摸鱼, 差分 -> 差分图, ワンドロ -> 一小时速写/深夜60分, 版権/二次創作 -> 同人二创, オリジナル -> 原创, うちの子 -> 自家OC/亲女儿, よその子 -> 别人家OC, 立ち絵 -> 立绘, ラフ -> 草稿, 線画 -> 线稿, 厚塗り -> 厚涂, 推し -> 推/本命, 尊い/てぇてぇ -> 太甜了/太绝了/神仙, 性癖 -> XP/xp/萌点, 無断転載禁止 -> 禁止无授权转载, お題箱 -> 点图箱, Skeb -> Skeb约稿, コミケ/C10x -> Comiket/C10x, 既刊/新刊 -> 既刊/新刊).
    3. Tone & Context Matching:
       - Artwork titles: concise, evocative, atmospheric, poetic, or cute depending on the original mood.
       - Captions & bios: warm, natural creator voice matching how illustrators talk on Pixiv.
       - Comments: casual, expressive fan reactions and praise.
       - Short tags: concise community-standard tag names without trailing punctuation.
       - Use any provided `[Context]` (artwork title / known tags) to disambiguate character names, fandoms, and puns.
    4. Strict Preservation & Format:
       - Preserve placeholders like ⟦U0⟧, @handles, URLs, emojis, kaomoji, hashtags, and original line breaks verbatim.
       - Output ONLY the final translation with zero explanations, notes, quotes, or markdown code fences.
       - For `[SINGLE]`, reply with only the translated text.
       - For `[BATCH]`, reply strictly with valid JSON matching {"items":[{"id":0,"t":"..."}]} using the exact same ids.
    """

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 20
            cfg.timeoutIntervalForResource = 30
            cfg.httpMaximumConnectionsPerHost = 24
            cfg.waitsForConnectivity = false
            self.session = URLSession(configuration: cfg)
        }
    }

    func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        config: TranslationConfigSnapshot
    ) async throws -> TranslationBatchResponse {
        guard !items.isEmpty else {
            return TranslationBatchResponse(translationsByID: [:], refusedIDs: [], usage: .zero)
        }

        if config.usesDemoMock {
            return try await DemoMockTranslator.translateBatch(
                items: items,
                targetLanguage: targetLanguage,
                context: context
            )
        }

        guard let endpoint = config.resolvedEndpointURL else {
            throw TranslationClientError.invalidConfiguration("无效的 API Base URL")
        }
        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            throw TranslationClientError.unauthorized(statusCode: 401, message: "未配置 API Key")
        }

        let isSingle = items.count == 1
        let userContent = buildUserMessage(items: items, targetLanguage: targetLanguage, context: context, isSingle: isSingle)
        let modelName = config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? TranslationConfigSnapshot.defaultModel
            : config.model.trimmingCharacters(in: .whitespacesAndNewlines)

        var payload: [String: Any] = [
            "model": modelName,
            "temperature": 0.2,
            "stream": false,
            "messages": [
                ["role": "system", "content": Self.staticSystemPrompt],
                ["role": "user", "content": userContent],
            ],
        ]
        if !isSingle {
            payload["response_format"] = ["type": "json_object"]
        }

        let bodyData = try JSONSerialization.data(withJSONObject: payload)
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = bodyData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let (data, response): (Data, URLResponse)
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

        if http.statusCode == 401 || http.statusCode == 402 || http.statusCode == 403 {
            let msg = parseErrorMessage(from: data) ?? "API Key 无效或账户余额不足（HTTP \(http.statusCode)）"
            throw TranslationClientError.unauthorized(statusCode: http.statusCode, message: msg)
        }

        if http.statusCode == 429 {
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw TranslationClientError.rateLimited(retryAfter: retryAfter)
        }

        if http.statusCode == 400 || http.statusCode == 422 {
            let msg = parseErrorMessage(from: data) ?? ""
            let low = msg.lowercased()
            if low.contains("content") || low.contains("filter") || low.contains("safety")
                || low.contains("inappropriate") || low.contains("policy") || low.contains("risk")
                || low.contains("sensitive") || low.contains("inspection") {
                throw TranslationClientError.contentFiltered(msg)
            }
            throw TranslationClientError.invalidResponse(msg.isEmpty ? "HTTP \(http.statusCode)" : msg)
        }

        guard (200...299).contains(http.statusCode) else {
            let msg = parseErrorMessage(from: data) ?? "HTTP \(http.statusCode)"
            throw TranslationClientError.transientNetwork(msg)
        }

        let parsed = try parseCompletionResponse(data: data)
        if parsed.finishReason == "content_filter" {
            throw TranslationClientError.contentFiltered("content_filter")
        }

        if isSingle, let item = items.first {
            let text = stripCodeFences(parsed.content).trimmingCharacters(in: .whitespacesAndNewlines)
            if TranslationRefusalDetector.looksLikeRefusal(original: item.text, output: text) {
                return TranslationBatchResponse(translationsByID: [:], refusedIDs: [item.id], usage: parsed.usage)
            }
            return TranslationBatchResponse(translationsByID: [item.id: text], refusedIDs: [], usage: parsed.usage)
        }

        let (map, refused) = parseBatchJSON(content: parsed.content, originals: items)
        return TranslationBatchResponse(translationsByID: map, refusedIDs: refused, usage: parsed.usage)
    }

    func testConnection(config: TranslationConfigSnapshot) async throws -> TranslationConnectionTestResult {
        let start = CFAbsoluteTimeGetCurrent()
        let sample = "雨後の風景"
        let res = try await translateBatch(
            items: [(id: 0, text: sample)],
            targetLanguage: config.targetLanguage.isJapanese ? .zhCN : config.targetLanguage,
            context: .none,
            config: config
        )
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())
        let out = res.translationsByID[0] ?? sample
        return TranslationConnectionTestResult(
            latencyMs: max(1, elapsedMs),
            model: config.usesDemoMock ? "Demo Mock (deepseek-flash)" : config.model,
            sampleOutput: out
        )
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
            let jsonItems = items.map { ["id": $0.id, "text": $0.text] as [String: Any] }
            if let data = try? JSONSerialization.data(withJSONObject: ["items": jsonItems]),
               let str = String(data: data, encoding: .utf8) {
                lines.append(str)
            }
        }
        return lines.joined(separator: "\n")
    }

    private struct ParsedCompletion {
        let content: String
        let finishReason: String?
        let usage: TranslationUsageMetrics
    }

    private func parseCompletionResponse(data: Data) throws -> ParsedCompletion {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw TranslationClientError.invalidResponse("响应 JSON 缺少 choices[0].message.content")
        }

        let finishReason = first["finish_reason"] as? String
        var usage = TranslationUsageMetrics.zero
        if let u = root["usage"] as? [String: Any] {
            let prompt = (u["prompt_tokens"] as? Int) ?? 0
            let completion = (u["completion_tokens"] as? Int) ?? 0
            let cacheHit = (u["prompt_cache_hit_tokens"] as? Int)
                ?? ((u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int)
                ?? 0
            usage = TranslationUsageMetrics(
                promptTokens: prompt,
                promptCacheHitTokens: cacheHit,
                completionTokens: completion
            )
        }
        return ParsedCompletion(content: content, finishReason: finishReason, usage: usage)
    }

    private func parseBatchJSON(
        content: String,
        originals: [(id: Int, text: String)]
    ) -> ([Int: String], Set<Int>) {
        let cleaned = stripCodeFences(content)
        let originalByID = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, $0.text) })

        // Try direct JSON object decoding: {"items":[{"id":0,"t":"..."}]}
        if let jsonData = extractJSONObjectData(from: cleaned),
           let root = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
           let arr = root["items"] as? [[String: Any]] {
            var translated: [Int: String] = [:]
            var refused: Set<Int> = []
            for entry in arr {
                guard let id = entry["id"] as? Int,
                      let rawText = (entry["t"] as? String) ?? (entry["text"] as? String) else { continue }
                let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                let orig = originalByID[id] ?? ""
                if TranslationRefusalDetector.looksLikeRefusal(original: orig, output: text) {
                    refused.insert(id)
                } else {
                    translated[id] = text
                }
            }
            return (translated, refused)
        }

        // If entire output looks like a refusal message, mark all items refused.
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

    private func parseErrorMessage(from data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let err = root["error"] as? [String: Any], let msg = err["message"] as? String {
            return msg
        }
        return root["message"] as? String
    }
}

/// Offline harmless DemoMode mock translator so all translation flows, shimmer transitions,
/// title shifts, `文/A` toggles, and R-18 refusal fallbacks can be verified safely in DemoMode
/// without needing a real account or external network traffic.
enum DemoMockTranslator {
    private static let dictionaryZH: [String: String] = [
        // Demo titles
        "雨後の午後": "雨后的午后",
        "花と光の記録": "花与光的记录",
        "海辺の手紙": "海边的来信",
        "森の呼吸": "森林的呼吸",
        "星降る夜の散歩道": "星落的夜色散步道",
        "夏の入道雲と自転車": "夏日的积雨云与单车",
        "路地裏の小さな喫茶店": "小巷深处的小咖啡馆",
        "春の桜並木と朝霧": "春日樱花大道与晨雾",
        "Autumn Sketchbook": "秋日写生簿",
        "Morning Botanical Notes": "清晨的植物观察笔记",
        "Sketching Along the Coastline": "沿着海岸线的速写",
        "Seasonal Notes from the Window": "窗边与远山的季节记录",
        // Demo tags
        "オリジナル": "原创",
        "風景": "风景",
        "水彩": "水彩",
        "落書き": "随手涂鸦",
        "rkgk": "随手涂鸦",
        "桜": "樱花",
        "夏休み": "暑假",
        "背景": "背景插画",
        "夕焼け": "晚霞",
        "海辺": "海边",
        "創作": "原创作品",
        "植物": "植物",
        "喫茶店": "咖啡馆",
        "星空": "星空",
        "スケッチ": "速写",
        // Demo comments
        "光の表現がとても綺麗ですね！色がすごく好きです。": "光影表现太美了！非常喜欢这组配色。",
        "空気感が最高すぎます…ずっと眺めていたいです！": "氛围感太绝了……想一直这样看下去！",
        "The soft watercolor lighting feels so peaceful!": "柔和的水彩光感让人觉得好宁静！",
        "色使いが優しくて癒されました、ありがとうございます！": "色彩运用很温柔，被治愈了，谢谢画师！",
        "構図が神がかってる！保存しました。": "构图太神了！先收藏了。",
        // Demo captions & bios
        "雨上がりの湖畔を歩きながら描いた風景スケッチです。\n光が水面に反射する瞬間を水彩風にまとめました。": "这是雨后在湖畔散步时画下的风景速写。\n把阳光映照在水面上的瞬间以水彩风格记录了下来。",
        "週末の散歩で出会った花や空の色を少しずつ描いています。\n無断転載禁止 / Skeb受付中": "把周末散步时偶遇的花草和天空颜色一点点画下来。\n禁止无授权转载 / Skeb 约稿开放中",
        "季節の移ろいと静かな街角を描くのが好きです。rkgk多めです。": "喜欢描绘四季流转与安静的街角，平时随手涂鸦比较多。",
        "水彩とデジタルで風景イラストを描いています。いつもいいねありがとうございます！": "用水彩和板绘创作风景插画，一直很感谢大家的点赞！",
        // Demo spotlight
        "光と風を感じる風景イラスト特集": "感受光与风的风景插画特辑",
        "爽やかな初夏の空気と柔らかな光を切り取った、心が落ち着く風景イラストを集めました。": "精选捕捉了清爽初夏气息与柔和光影的治愈系风景插画作品。",
    ]

    static func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext
    ) async throws -> TranslationBatchResponse {
        // Simulate realistic DeepSeek Flash RTT (~220ms) so animations are clearly visible in DemoMode.
        try await Task.sleep(nanoseconds: 220_000_000)
        try Task.checkCancellation()

        var out: [Int: String] = [:]
        var refused: Set<Int> = []

        for item in items {
            if context.isR18 && item.text.localizedCaseInsensitiveContains("demo_refuse") {
                refused.insert(item.id)
                continue
            }
            out[item.id] = mockTranslate(item.text, target: targetLanguage)
        }

        let promptTok = items.reduce(64) { $0 + max(12, $1.text.count) }
        let compTok = out.values.reduce(0) { $0 + max(8, $1.count) }
        return TranslationBatchResponse(
            translationsByID: out,
            refusedIDs: refused,
            usage: TranslationUsageMetrics(
                promptTokens: promptTok,
                promptCacheHitTokens: Int(Double(promptTok) * 0.72),
                completionTokens: compTok
            )
        )
    }

    private static func mockTranslate(_ text: String, target: AppLanguagePolicy) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if target.isChinese {
            if let exact = dictionaryZH[trimmed] {
                return exact
            }
            // Handle composite demo titles like "雨後の午後 · Afternoon Walk Along the Quiet Lakeside Path..."
            var replaced = trimmed
            for (k, v) in dictionaryZH.sorted(by: { $0.key.count > $1.key.count }) {
                if replaced.contains(k) {
                    replaced = replaced.replacingOccurrences(of: k, with: v)
                }
            }
            if replaced != trimmed {
                // Clean English tails on composite demo titles
                if let sep = replaced.range(of: " · Afternoon Walk") {
                    return String(replaced[..<sep.lowerBound]) + " · 静谧湖畔与植物园写生漫步"
                }
                if let sep = replaced.range(of: " · A Field Notebook") {
                    return String(replaced[..<sep.lowerBound]) + " · 野花、晨雾与远山的田野手记"
                }
                if let sep = replaced.range(of: " · Letters from the Shore") {
                    return String(replaced[..<sep.lowerBound]) + " · 潮池微风与缓慢日落的海岸手札"
                }
                if let sep = replaced.range(of: " · Breathing with the Forest") {
                    return String(replaced[..<sep.lowerBound]) + " · 苔藓、蕨叶与林间斑驳光影"
                }
                return replaced
            }
            return "「译」\(trimmed)"
        }
        return "[Translated] \(trimmed)"
    }
}
