import Foundation
import NaturalLanguage
import Translation

/// Offline harmless DemoMode mock translator so all translation flows, SSE progressive reveals,
/// novel standard/advanced translation, and Story Bible learning can be verified safely in DemoMode.
public enum DemoMockTranslator {
    private static let dictionaryZH: [String: String] = [
        // Demo artwork & novel titles
        "青空のバルコニー": "青空下的阳台",
        "午後三時のティータイム": "午后三点的茶歇时光",
        "海辺の無人駅・17:30": "海边无人车站 · 17:30",
        "白銀の雪精霊": "白银雪精灵",
        "夕映えの星地図師": "暮色星图师",
        "ベレー帽のステージガール": "贝雷帽舞台少女",
        "Pop☆Spark!": "Pop☆Spark!",
        "CORAL SIGNAL // EP": "CORAL SIGNAL // EP",
        "古い石門と魔導書": "古石门与魔导书",
        "紅葉の石段": "红叶石阶",
        "夏の歩道橋": "夏日过街天桥",
        "無重力の桜": "无重力的樱花",
        "窓辺のメロンソーダ": "窗边的哈密瓜苏打",
        "古書店とラベンダー": "古书店与薰衣草",
        "雨上がりの紫陽花": "雨后紫阳花",
        "防波堤の夏": "防波堤之夏",
        "星を摘む見習い魔女": "摘星见习魔女",
        "蛍と鉄塔の夜": "萤火与铁塔之夜",
        "夕焼けと星海のグラス": "盛满晚霞与星海的高脚杯",
        "雨上がりの海辺坂": "雨后海滨坡道",
        "夏雲と水鏡": "夏云与水镜",
        "潮風の喫茶店と、夏の終わりの約束": "海风咖啡馆与夏末之约",
        // Demo novel chapters & paragraphs
        "第一章 · 午後の海辺にて": "第一章 · 午后海畔",
        "第二章 · 夕暮れの散歩道": "第二章 · 暮色散步道",
        "第三章 · 星降る夜の約束": "第三章 · 星夜之约",
        "柔らかな潮風が窓辺のカーテンを揺らした。遠くの水平線には白い雲がゆっくりと流れ、喫茶店のカウンターからは焙煎したばかりの珈琲の香りが漂っている。":
            "轻柔的海风拂动窗边的白纱帘。远方的海平线上浮云缓缓流淌，咖啡馆吧台边飘来刚烘焙好的咖啡香气。",
        "「今日もいい天気ですね」とマスターが微笑んだ。机の上に開いたスケッチブックの端には、昨日拾った小さな貝殻が文鎮のように置かれていた。":
            "“今天天气也真好啊。”店长微微一笑。桌上摊开的速写本一角，压着昨天在海滩捡到的小贝壳，权当镇纸。",
        "氷の入ったメロンソーダの中で、細かい泡が光を受けながら次々と浮かび上がっていく。通りを挟んだ向こう側の防波堤では、制服姿の学生たちが自転車を押しながら笑い合っていた。":
            "加满冰块的哈密瓜苏打里，细密的气泡折射着阳光接连升腾。隔街相望的防波堤上，穿制服的学生们推着自行车一路欢声笑语。",
        "ページをめくると、少し滲んだ水彩の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。":
            "轻轻翻开画页，微微晕染开的水彩蓝在午后的日光中显得格外通透。唯有海风的色泽，正悄悄诉说着盛夏将尽。",
        "ページをめくると、澄んだ空の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。":
            "轻轻翻开画页，澄澈天空的蔚蓝在午后的日光中显得格外通透。唯有海风的色泽，正悄悄诉说着盛夏将尽。",
        "日が傾き始める頃、石畳の小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、木々の葉擦れが静かなリズムを刻んでいる。":
            "日头渐斜时，我穿过石板小径，朝着能望见灯塔的山丘走去。天空从浅蓝渐变成温柔的琥珀色，树叶摩挲着沙沙作响，像在轻敲静谧的节拍。",
        "日が傾き始める頃、海沿いの小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、波の音が静かなリズムを刻んでいる。":
            "日头渐斜时，我沿着海岸小径，朝着能望见灯塔的山丘走去。天空从浅蓝渐变成温柔的琥珀色，海浪声在耳畔轻敲着静谧的节拍。",
        "ポケットから取り出した手紙には、次の季節にまたこの場所で再会しようと綴られていた。":
            "从口袋里掏出的信纸上写着：待到下一个季节，我们再在这里重逢吧。",
        "夜のとばりが下りると、丘の上には満天の星空が広がった。ランタンの温かな灯りを頼りに、二人は小さなノートへ今日の記憶を書き留めた。":
            "夜幕低垂，山丘上方铺展开漫天星海。借着提灯微暖的微光，两人将今天的记忆细细写进了随身的小本子里。",
        // Demo captions & comments
        "光の表現と空気感にこだわって描きました✨\nブクマ・いいね・コメントいつも励みになっています！":
            "这次特别用心刻画了光影层次和空气感✨\n大家的收藏、点赞和评论一直都是我的动力！",
        "初夏の澄んだ青空と風になびくショートヘアを意識して描きました✨ ブクマ・いいねいつも励みになります！":
            "刻意描绘了初夏澄澈的蓝天与随风轻扬的短发✨ 大家的收藏与点赞一直都是我的动力！",
        "光の使い方が本当に素敵です！夏の風を感じました✨":
            "光影运用太美了！仿佛真的感受到了夏日的海风✨",
        "構図がとても綺麗ですね。ずっと見ていたくなります。":
            "构图太美了，忍不住一直盯着看。",
    ]

    private static let dictionaryEN: [String: String] = [
        // Demo artwork & novel titles
        "青空のバルコニー": "Balcony Under Blue Skies",
        "午後三時のティータイム": "Three O'Clock Tea Time",
        "海辺の無人駅・17:30": "Seaside Unmanned Station · 17:30",
        "古い石門と魔導書": "Ancient Stone Arch & Grimoire",
        "紅葉の石段": "Autumn Maple Stone Steps",
        "夏の歩道橋": "Summer Footbridge",
        "無重力の桜": "Zero-Gravity Cherry Blossoms",
        "窓辺のメロンソーダ": "Melon Soda by the Window",
        "古書店とラベンダー": "Old Bookshop & Lavender",
        "雨上がりの紫陽花": "Hydrangeas After the Rain",
        "防波堤の夏": "Summer on the Breakwater",
        "星を摘む見習い魔女": "Apprentice Witch Gathering Stars",
        "蛍と鉄塔の夜": "Night of Fireflies and Pylons",
        "夕焼けと星海のグラス": "A Glass of Sunset and Starlight",
        "雨上がりの海辺坂": "Seaside Slope After the Rain",
        "夏雲と水鏡": "Summer Clouds & Water Mirror",
        "潮風の喫茶店と、夏の終わりの約束": "The Sea-Breeze Cafe and Our End-of-Summer Promise",
        // Demo novel chapters & paragraphs
        "第一章 · 午後の海辺にて": "Chapter 1 · By the Afternoon Sea",
        "第二章 · 夕暮れの散歩道": "Chapter 2 · The Twilight Walk",
        "第三章 · 星降る夜の約束": "Chapter 3 · Promise Beneath the Stars",
        "柔らかな潮風が窓辺のカーテンを揺らした。遠くの水平線には白い雲がゆっくりと流れ、喫茶店のカウンターからは焙煎したばかりの珈琲の香りが漂っている。":
            "A gentle sea breeze stirred the sheer curtains by the window. White clouds drifted slowly along the distant horizon while the aroma of freshly roasted coffee floated over from the cafe counter.",
        "「今日もいい天気ですね」とマスターが微笑んだ。机の上に開いたスケッチブックの端には、昨日拾った小さな貝殻が文鎮のように置かれていた。":
            "\"Lovely weather again today,\" the cafe owner smiled. On the corner of the sketchbook lying open across the table rested a tiny seashell picked up yesterday, holding the page down like a paperweight.",
        "氷の入ったメロンソーダの中で、細かい泡が光を受けながら次々と浮かび上がっていく。通りを挟んだ向こう側の防波堤では、制服姿の学生たちが自転車を押しながら笑い合っていた。":
            "Inside the iced melon soda, tiny bubbles caught the sunlight as they rose one after another. Across the road along the breakwater, students in summer uniforms laughed together as they walked their bicycles home.",
        "ページをめくると、少し滲んだ水彩の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。":
            "Turning the page, the softly bled watercolor blues glowed translucent in the afternoon sun. Even without a calendar, the tint of the wind quietly whispered that summer was drawing to a close.",
        "ページをめくると、澄んだ空の青色が午後の日差しに透けて見えた。夏の終わりが近づいていることだけは、風の色が静かに教えてくれていた。":
            "Turning the page, the clear azure of the sky glowed translucent in the afternoon sun. Even without a calendar, the tint of the wind quietly whispered that summer was drawing to a close.",
        "日が傾き始める頃、石畳の小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、木々の葉擦れが静かなリズムを刻んでいる。":
            "As the sun began to dip, I followed the cobblestone path toward the hill overlooking the lighthouse. The sky shifted from pale azure to soft amber while the rustling leaves kept a quiet rhythm.",
        "日が傾き始める頃、海沿いの小道を抜けて灯台の見える丘へと向かった。空は淡い青から優しい琥珀色へと移り変わり、波の音が静かなリズムを刻んでいる。":
            "As the sun began to dip, I followed the seaside path toward the hill overlooking the lighthouse. The sky shifted from pale azure to soft amber while the gentle waves kept a quiet rhythm.",
        "ポケットから取り出した手紙には、次の季節にまたこの場所で再会しようと綴られていた。":
            "The letter pulled from my pocket carried a simple promise: to meet here again when the next season arrives.",
        "夜のとばりが下りると、丘の上には満天の星空が広がった。ランタンの温かな灯りを頼りに、二人は小さなノートへ今日の記憶を書き留めた。":
            "When nightfall settled in, a boundless canopy of stars stretched above the hill. By the warm glow of the lantern, the two of them recorded the day's memories inside a small pocket notebook.",
        // Demo captions & comments
        "光の表現と空気感にこだわって描きました✨\nブクマ・いいね・コメントいつも励みになっています！":
            "I focused closely on the lighting and atmosphere for this piece ✨\nThank you as always for every bookmark, like, and comment!",
        "初夏の澄んだ青空と風になびくショートヘアを意識して描きました✨ ブクマ・いいねいつも励みになります！":
            "Painted to capture the crisp early-summer sky and short hair fluttering in the breeze ✨ Thank you for every bookmark and like!",
        "光の使い方が本当に素敵です！夏の風を感じました✨":
            "Your use of light is gorgeous! I can practically feel the summer breeze ✨",
        "構図がとても綺麗ですね。ずっと見ていたくなります。":
            "Such a lovely composition — I could keep gazing at it forever.",
    ]

    public static func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        context: TranslationContext,
        onPartialItem: (@Sendable (Int, String) -> Void)? = nil
    ) async throws -> TranslationBatchResponse {
        // Fast simulated streaming TTFT (~90ms) + item cascade (~25ms each)
        try await Task.sleep(nanoseconds: 90_000_000)
        try Task.checkCancellation()

        var out: [Int: String] = [:]
        var refused: Set<Int> = []

        for (offset, item) in items.enumerated() {
            if offset > 0 {
                try await Task.sleep(nanoseconds: 25_000_000)
                try Task.checkCancellation()
            }
            if context.isR18 && item.text.localizedCaseInsensitiveContains("demo_refuse") {
                refused.insert(item.id)
                continue
            }
            let translated = mockTranslate(item.text, target: targetLanguage)
            out[item.id] = translated
            onPartialItem?(item.id, translated)
        }

        let promptTok = items.reduce(48) { $0 + max(10, $1.text.count) }
        let compTok = out.values.reduce(0) { $0 + max(8, $1.count) }
        return TranslationBatchResponse(
            translationsByID: out,
            refusedIDs: refused,
            usage: TranslationUsageMetrics(
                promptTokens: promptTok,
                promptCacheHitTokens: Int(Double(promptTok) * 0.78),
                completionTokens: compTok
            )
        )
    }

    public static func mockNovelStream(
        text: String,
        targetLanguage: AppLanguagePolicy,
        advanced: Bool,
        onDelta: @Sendable (String) -> Void
    ) async throws -> (prose: String, memoryJSON: String?, usage: TranslationUsageMetrics) {
        try await Task.sleep(nanoseconds: 90_000_000)
        try Task.checkCancellation()
        let translated = mockTranslate(text, target: targetLanguage)
        // Stream in 3 smooth waves to mirror real SSE token flow
        let chars = Array(translated)
        let step = max(12, chars.count / 3)
        var pos = 0
        while pos < chars.count {
            let end = min(chars.count, pos + step)
            onDelta(String(chars[pos..<end]))
            pos = end
            if pos < chars.count {
                try await Task.sleep(nanoseconds: 45_000_000)
                try Task.checkCancellation()
            }
        }
        let memJSON: String? = advanced
            ? #"{"summary":"A gentle seaside summer short story centered on a quiet cafe and a lighthouse hill.","voice":"Lyrical and warm slice-of-life prose","add":[{"s":"凪咲ハル","t":"Haru Nagisaki","k":"char","n":"Illustrator protagonist"},{"s":"海辺の喫茶店","t":"Seaside Cafe","k":"place","n":"Main setting"}]}"#
            : nil
        let usage = TranslationUsageMetrics(
            promptTokens: max(80, text.count),
            promptCacheHitTokens: max(40, text.count / 2),
            completionTokens: max(40, translated.count)
        )
        return (translated, memJSON, usage)
    }

    public static func mockNovelBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        advanced: Bool
    ) async throws -> (formatted: String, memoryJSON: String?, usage: TranslationUsageMetrics) {
        try await Task.sleep(nanoseconds: 110_000_000)
        try Task.checkCancellation()
        var lines: [String] = []
        lines.reserveCapacity(items.count)
        var totalIn = 0
        var totalOut = 0
        for (idx, item) in items.enumerated() {
            let translated = mockTranslate(item.text, target: targetLanguage)
            lines.append("⟦P\(idx + 1)⟧\(translated)")
            totalIn += item.text.count
            totalOut += translated.count
        }
        let memJSON: String? = advanced
            ? #"{"summary":"A gentle seaside summer short story centered on a quiet cafe and a lighthouse hill.","voice":"Lyrical and warm slice-of-life prose","add":[{"s":"凪咲ハル","t":"Haru Nagisaki","k":"char","n":"Illustrator protagonist"},{"s":"海辺の喫茶店","t":"Seaside Cafe","k":"place","n":"Main setting"}]}"#
            : nil
        let usage = TranslationUsageMetrics(
            promptTokens: max(80, totalIn),
            promptCacheHitTokens: max(40, totalIn / 2),
            completionTokens: max(40, totalOut)
        )
        return (lines.joined(separator: "\n"), memJSON, usage)
    }

    private static func mockTranslate(_ text: String, target: AppLanguagePolicy) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let dict = target.isChinese ? dictionaryZH : dictionaryEN
        if let exact = dict[trimmed] {
            return exact
        }
        // Handle multi-paragraph blocks separated by blank lines cleanly without synthetic prefixes.
        if trimmed.contains("\n") {
            let lines = trimmed.components(separatedBy: "\n")
            let mapped = lines.map { line -> String in
                let part = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return dict[part] ?? line
            }
            let joined = mapped.joined(separator: "\n")
            if joined != trimmed {
                return joined
            }
        }
        return trimmed
    }
}

// MARK: - Apple Native On-Device Translation Framework (Offline Default + Local Fallback)
// 用户决策：接入 Apple 原生端侧 Translation 框架作为无远程 AI 时的离线默认源，以及远程翻译受限或失败时的端侧离线回退。

public struct AppleTranslationPair: Identifiable, Hashable, Sendable {
    public let sourceCode: String
    public let sourceDisplayName: String
    public let sourceLanguage: Locale.Language
    public let targetLanguage: Locale.Language
    public let targetDisplayName: String

    public init(
        sourceCode: String,
        sourceDisplayName: String,
        sourceLanguage: Locale.Language,
        targetLanguage: Locale.Language,
        targetDisplayName: String
    ) {
        self.sourceCode = sourceCode
        self.sourceDisplayName = sourceDisplayName
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.targetDisplayName = targetDisplayName
    }

    public var id: String { "\(sourceCode)->\(targetLanguage.minimalIdentifier)" }
    public var title: String { "\(sourceDisplayName) → \(targetDisplayName)" }

    /// Key Pixiv source languages mapped against PixAP's current target language.
    public static func keyPairs(for target: AppLanguagePolicy) -> [AppleTranslationPair] {
        let targetLang = target.localeLanguage
        let targetName = target.shortTargetDisplayName
        let candidates: [(code: String, name: String)]
        switch target {
        case .zhCN, .zhTW:
            candidates = [("ja", "日语"), ("en", "英语"), ("ko", "韩语")]
        case .enUS:
            candidates = [("ja", "日语"), ("zh-Hans", "中文"), ("ko", "韩语")]
        case .ko:
            candidates = [("ja", "日语"), ("en", "英语"), ("zh-Hans", "中文")]
        case .ja:
            candidates = [("en", "英语"), ("zh-Hans", "中文"), ("ko", "韩语")]
        }
        return candidates.map { entry in
            AppleTranslationPair(
                sourceCode: entry.code,
                sourceDisplayName: entry.name,
                sourceLanguage: Locale.Language(identifier: entry.code),
                targetLanguage: targetLang,
                targetDisplayName: targetName
            )
        }
    }
}

public enum AppleLanguagePackStatus: Equatable, Sendable {
    case installed
    case supported
    case unsupported
    case unknown
}

/// On-device Apple `Translation` framework engine (iOS 18+ / macOS 15+ / Mac Catalyst 26+).
/// Runs 100% locally with zero API cost and zero content censorship once system language packs are installed.
public actor AppleNativeTranslationEngine {
    public static let shared = AppleNativeTranslationEngine()

    private var sessionsByPairKey: [String: TranslationSession] = [:]

    public init() {}

    /// Detects the most likely source language for Pixiv titles, tags, captions, comments, or novels.
    /// Runs zero-cost script scanning (Kana / Japanese-specific Kanji / Hangul) before consulting
    /// `NLLanguageRecognizer`, preventing short Japanese titles with Kanji or ASCII from being
    /// misclassified as Chinese or English and skipped.
    // 用户决策：Apple 离线翻译源语种检测先执行零成本假名/日文新字体汉字/谚文扫描，再结合置信度与短文本保护调用 NLLanguageRecognizer，避免短日文或英日混排被误判同语种而跳过翻译。
    public nonisolated static func detectSourceLanguage(for text: String, targetLanguage: AppLanguagePolicy) -> Locale.Language {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return Locale.Language(identifier: "ja")
        }

        let script = TranslationScriptScan.scan(trimmed)

        // 1) Hiragana / Katakana or Japanese-only Shinjitai/Kokuji: unambiguously Japanese.
        if script.hasKana || script.hasJapaneseSpecificKanji {
            return Locale.Language(identifier: "ja")
        }
        // 2) Hangul: unambiguously Korean.
        if script.hasHangul {
            return Locale.Language(identifier: "ko")
        }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let dominant = recognizer.dominantLanguage
        let confidence = dominant.flatMap { recognizer.languageHypotheses(withMaximum: 3)[$0] } ?? 0
        let isShortText = trimmed.count < 12
        let isLowConfidence = confidence < 0.70

        // 3) Short or low-confidence text containing Han characters: Pixiv Kanji/ASCII mixes
        // are frequently misclassified by NLLanguageRecognizer as Chinese or English.
        if script.hasHan && (isShortText || isLowConfidence) {
            if !targetLanguage.isChinese, !isShortText, confidence >= 0.65 {
                if dominant == .simplifiedChinese {
                    return Locale.Language(identifier: "zh-Hans")
                }
                if dominant == .traditionalChinese {
                    return Locale.Language(identifier: "zh-Hant")
                }
            }
            return Locale.Language(identifier: "ja")
        }

        if let dominant {
            switch dominant {
            case .japanese:
                return Locale.Language(identifier: "ja")
            case .english:
                // Never treat CJK+ASCII mixed text as English when targeting English or confidence is uncertain.
                if script.hasHan && (targetLanguage == .enUS || isLowConfidence) {
                    return Locale.Language(identifier: "ja")
                }
                return Locale.Language(identifier: "en")
            case .korean:
                return Locale.Language(identifier: "ko")
            case .simplifiedChinese:
                // Short Pixiv Kanji titles/tags are frequently misclassified as zh-Hans even when Japanese.
                return targetLanguage == .zhCN ? Locale.Language(identifier: "ja") : Locale.Language(identifier: "zh-Hans")
            case .traditionalChinese:
                return targetLanguage == .zhTW ? Locale.Language(identifier: "ja") : Locale.Language(identifier: "zh-Hant")
            case .french:
                return Locale.Language(identifier: "fr")
            case .german:
                return Locale.Language(identifier: "de")
            case .spanish:
                return Locale.Language(identifier: "es")
            case .russian:
                return Locale.Language(identifier: "ru")
            case .italian:
                return Locale.Language(identifier: "it")
            case .portuguese:
                return Locale.Language(identifier: "pt")
            default:
                break
            }
        }

        if script.hasHan { return Locale.Language(identifier: "ja") }
        if script.hasLatin { return Locale.Language(identifier: "en") }
        return Locale.Language(identifier: "ja")
    }

    public func status(from source: Locale.Language, to target: Locale.Language) async -> AppleLanguagePackStatus {
        let availability = LanguageAvailability()
        let raw = await availability.status(from: source, to: target)
        switch raw {
        case .installed: return .installed
        case .supported: return .supported
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }

    public func checkStatuses(for targetLanguage: AppLanguagePolicy) async -> [String: AppleLanguagePackStatus] {
        let pairs = AppleTranslationPair.keyPairs(for: targetLanguage)
        var result: [String: AppleLanguagePackStatus] = [:]
        for pair in pairs {
            result[pair.id] = await status(from: pair.sourceLanguage, to: pair.targetLanguage)
        }
        return result
    }

    /// Translates a single text (including multi-paragraph captions/novel excerpts) on-device,
    /// preserving original line/paragraph structure verbatim.
    public func translateText(_ text: String, targetLanguage: AppLanguagePolicy) async -> String? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let trimmed = normalized.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let source = Self.detectSourceLanguage(for: trimmed, targetLanguage: targetLanguage)
        let target = targetLanguage.localeLanguage
        guard source.minimalIdentifier != target.minimalIdentifier else { return nil }
        guard await status(from: source, to: target) == .installed else { return nil }

        let key = pairKey(source: source, target: target)
        guard let session = sessionForInstalledPair(key: key, source: source, target: target) else { return nil }

        do {
            if !normalized.contains("\n") {
                let response = try await session.translate(trimmed)
                let out = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                return out.isEmpty ? nil : out
            }

            let lines = normalized.components(separatedBy: "\n")
            var requests: [TranslationSession.Request] = []
            for (idx, line) in lines.enumerated() {
                let stripped = line.trimmingCharacters(in: .whitespaces)
                if !stripped.isEmpty {
                    requests.append(TranslationSession.Request(sourceText: line, clientIdentifier: String(idx)))
                }
            }
            guard !requests.isEmpty else { return nil }
            let responses = try await session.translations(from: requests)
            var outputLines = lines
            for resp in responses {
                if let idStr = resp.clientIdentifier, let idx = Int(idStr), outputLines.indices.contains(idx) {
                    outputLines[idx] = resp.targetText
                }
            }
            let joined = outputLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        } catch {
            sessionsByPairKey.removeValue(forKey: key)
            return nil
        }
    }

    /// Translates a batch of heterogeneous items on-device, grouping by detected source language
    /// and emitting progressive partial callbacks as each group finishes.
    public func translateBatch(
        items: [(id: Int, text: String)],
        targetLanguage: AppLanguagePolicy,
        onPartialItem: (@Sendable (Int, String) -> Void)? = nil
    ) async -> [Int: String] {
        guard !items.isEmpty else { return [:] }
        let target = targetLanguage.localeLanguage

        var grouped: [String: (source: Locale.Language, entries: [(id: Int, text: String)])] = [:]
        for item in items {
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let source = Self.detectSourceLanguage(for: trimmed, targetLanguage: targetLanguage)
            guard source.minimalIdentifier != target.minimalIdentifier else { continue }
            let srcID = source.minimalIdentifier
            if var bucket = grouped[srcID] {
                bucket.entries.append(item)
                grouped[srcID] = bucket
            } else {
                grouped[srcID] = (source, [item])
            }
        }

        var translatedByID: [Int: String] = [:]
        for (_, group) in grouped {
            guard !Task.isCancelled else { break }
            guard await status(from: group.source, to: target) == .installed else { continue }
            let key = pairKey(source: group.source, target: target)
            guard let session = sessionForInstalledPair(key: key, source: group.source, target: target) else { continue }
            let requests = group.entries.map {
                TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id))
            }
            do {
                let responses = try await session.translations(from: requests)
                for resp in responses {
                    guard let idStr = resp.clientIdentifier, let id = Int(idStr) else { continue }
                    let cleaned = resp.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        translatedByID[id] = cleaned
                        onPartialItem?(id, cleaned)
                    }
                }
            } catch {
                sessionsByPairKey.removeValue(forKey: key)
            }
        }
        return translatedByID
    }

    private func pairKey(source: Locale.Language, target: Locale.Language) -> String {
        "\(source.minimalIdentifier)->\(target.minimalIdentifier)"
    }

    private func sessionForInstalledPair(
        key: String,
        source: Locale.Language,
        target: Locale.Language
    ) -> TranslationSession? {
        if let cached = sessionsByPairKey[key] {
            return cached
        }
        guard #available(iOS 26.0, macOS 26.0, macCatalyst 26.0, *) else {
            return nil
        }
        let created = TranslationSession(installedSource: source, target: target)
        sessionsByPairKey[key] = created
        return created
    }
}
