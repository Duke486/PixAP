import Foundation
import NaturalLanguage

/// Result of evaluating a Pixiv comment for explicit personal attacks, harassment, or hostility.
public struct OffensiveCommentEvaluation: Equatable, Sendable {
    public let disposition: ContentFilterDisposition
    public let tier: Int // 0 = clean, 1 = severe direct attack (Tier A), 2 = contextual attack (Tier B)

    public init(disposition: ContentFilterDisposition, tier: Int) {
        self.disposition = disposition
        self.tier = tier
    }
}

/// Multilingual (zh-Hans, zh-Hant, ja, en, ko) offensive comment filter using Apple's native
/// `NLTokenizer(unit: .word)` word-boundary segmentation and protected compound masking so
/// innocent substring overlaps (e.g. `学习平板`, `classic`, `必死`, `ゴミ箱`, `시발점`) never false-positive.
///
/// Scope invariant: **comments only** (never applied to artwork/novel titles, captions, or tags).
public enum OffensiveCommentFilter {
    // MARK: - Base64-Encoded Multilingual Lexicons (Zero Plaintext Profanity in Repository)

    private static let tierACJKB64 =
        "5YK76YC8CueFnueslArlgrvlsYQK5byx5pm6CuiEkeauiwrmmbrpmpwK6ISR55irCuWmiOatu+S6hgrmrbvlpogK5q275YWo5a62CuWOu+atuwrljrvmrbvlkKcK5pON5L2g5aaICuiNieazpemprArml6XkvaDlpogK5aaI5Y2W5om5Cui0seS6ugrotLHotKcK5amK5a2QCuadguenjQrnlZznlJ8K54uX5aiY5YW7Cua7muWHuuWOuwrmu5rom4sK5a2k5YS/Cuatu+WtpOWEvwrlj7jpqaznjqnmhI8K5Z6D5Zy+546p5oSPCuW6n+eJqeeOqeaEjwrmioTooq3ni5cK5o+P5Zu+54uXCuW8leaImOeLlwrlrZ3lrZDotKTlrZkK5YK76YC85Lic6KW/CuiEkeaui+eOqeaEjwrlvLHmmbrkuJzopb8K6LW257Sn6YCA572RCuWIq+eUu+S6hgrnlLvlvpflg4/lsY4K55S755qE5YOP5bGOCueUu+eahOS7gOS5iOWeg+WcvgrkuIDlnajnrZTovqkK6IWm5q6YCuaZuumanArohabnmbEK5aq95q275LqGCuatu+WqvQrlubnkvaDlqJgK5pON5L2g5aq9CuizpOS6ugros6TosqgK6Zuc56iuCua7vuWHuuWOuwrmu77om4sK5oqE6KWy54uXCuaPj+WclueLlwrmrbvjga0K44GX44GtCuawj+OBrQrmrrrjgZkK44GT44KN44GZCua2iOOBiOOCjQrjgY3jgYjjgo0K5aSx44Gb44KNCuOBj+OBn+OBsOOCjArjgq3jg4HjgqzjgqQK5Z+65Zyw5aSWCuOCrOOCpOOCuArmsaDmsrwK44OW44K5CuODluOCteOCpOOCrwrjgq3jg6LjgZnjgY4K44GN44KC44GZ44GOCuaPj+OBj+OBqgrntbXjgYzkuIvmiYvjgZnjgY4K5LiL5omL44GP44GdCuODmOOCv+OCr+OCvQrjgrTjg5/ntbUK44Kv44K957W1CuyUqOuwnArsi5zrsJwK44WF44WCCuOFhuOFggrrs5Hsi6AK44WC44WFCuqwnOyDiOuBvArslLnsg4jrgbwK7Zi466Gc7IOI64G8CuuvuOy5nOuGiArrr7jsuZzrhYQK7KeA656ECuOFiOOEuQrqurzsoLgK65Kk7KC4CuyjveyWtArri6Xss5AK7JWg66+4CuuKkOq4iOuniArssL3rhYAK6rG466CICuywkOuUsArtlZzrgqjstqkK6rmA7LmY64WA"
    private static let tierAAsciiWordsB64 =
        "bm1zbApjbm0Kcm5tYgpzYgpzaGFiaQpjYW9uaW1hCmt5cwpyZXRhcmQKcmV0YXJkZWQKZmFnZ290Cm5pZ2dlcgpuaWdnYQpjdW50Cm1vdGhlcmZ1Y2tlcgpkaXBzaGl0CnN0ZnUKZHVtYmFzcwpmdWNrdGFyZApzaGl0aGVhZA=="
    private static let tierAAsciiPhrasesB64 =
        "a2lsbCB5b3Vyc2VsZgpnbyBkaWUKaG9wZSB5b3UgZGllCnBpZWNlIG9mIHNoaXQKZHVtYiBmdWNrCnN0dXBpZCBmdWNrCnNodXQgdGhlIGZ1Y2sgdXAKZnVjayB5b3UKZnVjayBvZmYKdHJhc2ggYXJ0aXN0CnN0b3AgZHJhd2luZwpxdWl0IGRyYXdpbmc="
    private static let tierBCJKB64 =
        "5Z6D5Zy+CuW6n+eJqQrlu6LniakK6KCi6LSnCuigouiyqArnmb3nl7QK55m955mhCuaBtuW/gwrlmYHlv4MK5ruaCua7vgrmnInnl4UK6ISR5a2Q5pyJ55eFCuiFpuWtkOacieeXhQrkuIDlnagK562U6L6pCuetlOi+rwrlsY4K5L2O6IO9CuS4kemAvArphpzpgLwK44K044OfCuOCr+OCugrjgYvjgZkK44Kt44Oi44GECuOBjeOCguOBhArmsJfmjIHjgaHmgqrjgYQK54Sh6IO9CuW6lei+ugrjgqLjg5sK44OQ44KrCummrOm5vwrjg5zjgrEK44GG44GW44GECuOCpuOCtuOBhArjgZbjgb7jgYEK44Kv44K9Cuezngrovp7jgoHjgo0K7JOw66CI6riwCuuwlOuztArrqY3ssq3snbQK7Jet6rKo7JuMCuyerOyImOyXhuyWtArrs5Hrp5s="
    private static let tierBAsciiWordsB64 =
        "dHJhc2gKZ2FyYmFnZQpkaXNndXN0aW5nCnBhdGhldGljCmlkaW90Cm1vcm9uCmxvc2VyCmJpdGNoCmFzc2hvbGUKYmFzdGFyZAp3b3J0aGxlc3MKdWdseQpzdHVwaWQKdG1k"
    private static let targetCuesB64 =
        "5L2gCuS9oOS7rArkvaDlgJEK5L2c6ICFCueUu+W4iArnlavluKsK57uY5biICue5quW4qwrnlLvnmoQK55S75b6XCueVq+eahArnlavlvpcK5YaZ55qECuWGmeW+lwrlr6vnmoQK5a+r5b6XCuS9nOWTgQrov5nlnagK6YCZ5Z2oCuS7gOS5iOeOqeaEjwrku4DpurznjqnmhI8K5Yir55S7CuWIpeeVqwrpgIDnvZEK6YCA57ayCuOBiuWJjQrjgYLjgpPjgZ8K6LK05qeYCue1teW4qwrmj4/jgYTjgZ8K5LiL5omLCuOBpuOCgeOBiAp5b3UKeW91cgphcnRpc3QKYXV0aG9yCmRyYXdpbmcKYXJ0CndvcmsKY3JlYXRvcgrrhIgK64uI6rCACuuEpOqwgArsnpHqsIAK6re466a8Cuyeke2SiA=="
    private static let protectedCompoundsB64 =
        "5Z6D5Zy+5qG2CuWeg+WcvuWIhuexuwrlnoPlnL7liIbpoZ4K5Z6D5Zy+566xCuWeg+WcvuiiiwrlnoPlnL7pgq7ku7YK5Z6D5Zy+6YO15Lu2CuWeg+WcvuWbnuaUtgrlnoPlnL7ovaYK5Z6D5Zy+6LuKCueUteWtkOWeg+Wcvgrlup/nianliKnnlKgK5bui54mp5Yip55SoCuW/heatuwrmsbrmrbsK54CV5q27Cuatu+elngrkuI3mrbsK55Sf5q27Cuatu+mXmArmrbvlrogK6LW35q275Zue55SfCuOCtOODn+eusQrjgrTjg5/mjajjgaYK44K044Of5Ye644GXCuOCtOODn+iiiwrjgq/jgr3jgrLjg7wK44Kv44K944Kz44OpCuODkOOCq+ODs+OCuQrppqzpub/lipsK6aas6bm/5q2j55u0CuaEm+OBiuOBl+OBhArsi5zrsJzsoJAK7JOw66CI6riw7Ya1Cuu2hOumrOyImOqxsApnYXJiYWdlIGNvbGxlY3Rpb24KZ2FyYmFnZSBjb2xsZWN0b3IKdHJhc2ggY2FuCnRyYXNoIGJpbgp0cmFzaCBiYWcKaWRpb3QgcHJvb2Y="
    private static let evasionTargetsB64 =
        "5YK76YC8CueFnueslArlvLHmmboK6ISR5q6LCuaZuumanArljrvmrbsK5q275aaICuaTjeS9oOWmiArojYnms6XpqawK5q2744GtCuOBl+OBrQrmrrrjgZkK5raI44GI44KNCuyUqOuwnArsi5zrsJwK67OR7IugCm5tc2wKa3lz"

    private static let tierACJKSet: Set<String> = Set(decodeBase64Lines(tierACJKB64))
    private static let tierAAsciiWords: Set<String> = Set(decodeBase64Lines(tierAAsciiWordsB64))
    private static let tierAAsciiPhrases: [String] = decodeBase64Lines(tierAAsciiPhrasesB64)
    private static let tierBCJKSet: Set<String> = Set(decodeBase64Lines(tierBCJKB64))
    private static let tierBAsciiWords: Set<String> = Set(decodeBase64Lines(tierBAsciiWordsB64))
    private static let targetCueSet: Set<String> = Set(decodeBase64Lines(targetCuesB64))
    private static let protectedCompounds: [String] = decodeBase64Lines(protectedCompoundsB64)
    private static let evasionTargets: [String] = decodeBase64Lines(evasionTargetsB64)

    /// Pre-compiled separated-character anti-evasion regexes (only trigger when explicit separators
    /// like `.`, `*`, `-`, `_`, or spaces were inserted between characters, e.g. `去*死`, `s.b`, `死 ね`).
    private static let evasionRegexes: [NSRegularExpression] = evasionTargets.compactMap { target in
        let chars = Array(target)
        guard chars.count >= 2 else { return nil }
        let escaped = chars.map { NSRegularExpression.escapedPattern(for: String($0)) }
        let sep = #"[\s\.\*\-_/·•|]+"#
        let pattern: String
        if target.unicodeScalars.allSatisfy(\.isASCII) {
            pattern = #"(?<![a-z0-9])"# + escaped.joined(separator: sep) + #"(?![a-z0-9])"#
        } else {
            pattern = escaped.joined(separator: sep)
        }
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // MARK: - Public Evaluation

    public static func evaluate(
        commentText: String,
        aiEngineEnabled: Bool = false,
        canUseRemoteAI: Bool = false
    ) -> OffensiveCommentEvaluation {
        let trimmed = commentText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return OffensiveCommentEvaluation(disposition: .allow, tier: 0)
        }

        // Skip pure emoji / punctuation comments (no linguistic letters)
        let hasLetters = trimmed.unicodeScalars.contains {
            $0.properties.isAlphabetic && !$0.properties.isEmojiPresentation
        }
        guard hasLetters else {
            return OffensiveCommentEvaluation(disposition: .allow, tier: 0)
        }

        let normalized = normalize(trimmed)
        let masked = maskProtectedCompounds(in: normalized)

        // Tokenize using Apple's native word segmenter (handles zh / ja / ko / en word boundaries).
        // `学习平板` -> ["学习", "平板"] so cross-word substring collisions never occur.
        let locatedTokens = tokenizeWordsWithRanges(masked)
        let tokens = locatedTokens.map(\.text)
        let tokenSet = Set(tokens)
        let contiguousSpans = buildContiguousTokenSpans(locatedTokens, in: masked, maxWindow: 4)

        // 1) Tier A: Unmistakable severe attacks / slurs / threats (direct local kill even when AI is ON)
        if matchesTierA(maskedText: masked, tokens: tokens, tokenSet: tokenSet, contiguousSpans: contiguousSpans) {
            return OffensiveCommentEvaluation(disposition: .blockLocal, tier: 1)
        }

        // 2) Tier B: Context-sensitive insults paired with directional target context
        let hasTierB = !tokenSet.isDisjoint(with: tierBCJKSet)
            || !tokenSet.isDisjoint(with: tierBAsciiWords)
            || !contiguousSpans.isDisjoint(with: tierBCJKSet)
        if hasTierB && hasDirectionalTargetContext(tokens: tokens, tokenSet: tokenSet, contiguousSpans: contiguousSpans) {
            if aiEngineEnabled && canUseRemoteAI {
                // With AI engine active, escalate contextual Tier B to AI for nuanced verification.
                return OffensiveCommentEvaluation(disposition: .needsAI, tier: 2)
            }
            return OffensiveCommentEvaluation(disposition: .blockLocal, tier: 2)
        }

        if aiEngineEnabled && canUseRemoteAI {
            if !hasTierB && isObviouslyBenignShortComment(trimmed) {
                return OffensiveCommentEvaluation(disposition: .allow, tier: 0)
            }
            return OffensiveCommentEvaluation(disposition: .needsAI, tier: 0)
        }
        return OffensiveCommentEvaluation(disposition: .allow, tier: 0)
    }

    // MARK: - Zero-Suspicion Fast-Allow for Benign Short Comments

    private static let benignShortPraiseSet: Set<String> = [
        // zh-Hans / zh-Hant
        "好看", "好美", "好可爱", "好可愛", "可爱", "可愛", "太强了", "太強了", "太好看了", "太美了",
        "太棒了", "太赞了", "太讚了", "好棒", "好赞", "好讚", "神", "神作", "神仙", "神仙画画", "神仙畫畫",
        "绝美", "絕美", "绝了", "絕了", "爱了", "愛了", "喜欢", "喜歡", "好喜欢", "好喜歡", "超喜欢", "超喜歡",
        "超可爱", "超可愛", "超好看", "超美", "超棒", "好帅", "好帥", "帅", "帥", "美", "赞", "讚", "棒",
        "强", "強", "厉害", "厲害", "牛", "好耶", "贴贴", "貼貼", "香", "真香", "好香",
        "谢谢", "謝謝", "感谢", "感謝", "谢谢分享", "謝謝分享", "感谢分享", "感謝分享", "辛苦了",
        "老师好强", "老師好強", "大佬", "大触", "大觸", "awsl", "tql", "yyds", "草",
        // ja
        "かわいい", "可愛い", "カワイイ", "かわよい", "かわいすぎる", "可愛すぎる", "かわいいです", "可愛いです",
        "すき", "好き", "大好き", "だいすき", "好きです", "大好きです", "好きすぎる", "すきすぎる",
        "素敵", "すてき", "素敵です", "最高", "さいこう", "最高です", "神絵", "神絵師",
        "うまい", "上手い", "上手", "きれい", "綺麗", "綺麗です", "美しい",
        "かっこいい", "カッコいい", "格好いい", "かっこいいです",
        "尊い", "とうとい", "尊いです", "てぇてぇ", "エモい", "すごい", "凄い", "素晴らしい", "すばらしい", "素晴らしいです", "天才",
        "ありがとう", "ありがとうございます", "ありがとうございました", "お疲れ様", "お疲れ様です", "おつかれさま",
        "応援してます", "応援しています", "いい", "良い", "良き", "よき", "いいね", "ナイス", "グッド", "サイコー",
        // en
        "nice", "cute", "beautiful", "gorgeous", "amazing", "awesome", "great", "good",
        "love", "love it", "love this", "loved it", "lovely", "pretty", "cool", "wow",
        "peak", "masterpiece", "stunning", "wonderful", "fantastic", "brilliant", "incredible", "adorable",
        "so cute", "very cute", "so pretty", "so good", "very nice", "nice art", "nice work",
        "great work", "great art", "good job", "well done", "thank you", "thanks", "thx", "ty", "tyvm", "tysm",
        "bless", "kawaii", "subarashii",
        // ko
        "귀여워", "귀여워요", "귀엽다", "예쁘다", "예뻐요", "예뻐", "이쁘다", "이뻐요",
        "좋아", "좋아요", "최고", "최고예요", "멋져요", "멋있다", "대박",
        "감사합니다", "감사해요", "고마워요", "사랑해요", "잘 그렸다", "금손", "갓",
    ]

    private static let benignKaomojiOrInterjectionSet: Set<String> = [
        "qaq", "qwq", "awa", "ovo", "uwu", "tvt", "orz", "xd", "lol", "lmao", "39",
    ]

    private static let fastAllowForbiddenSubstrings: [String] = [
        "http", "www.", ".com", ".cn", ".net", ".org", ".xyz", ".cc", ".me", ".top", ".vip", ".io",
        "vx", "wx", "qq", "tg", "line", "微信", "加群", "私信", "链接", "地址", "入口", "提取码", "邀请码",
    ]

    private static let fiveDigitRunRegex = try! NSRegularExpression(pattern: #"\d{5,}"#)
    private static let benignRepeatInterjectionRegex = try! NSRegularExpression(pattern: #"^(w+|8{3,}|6{3,}|23{2,})$"#)

    /// Returns true only for zero-suspicion pure emoji, kaomoji, or very short conventional praise/thanks
    /// comments that contain no URLs, invite/contact cues, or sarcastic/questioning punctuation.
    internal static func isObviouslyBenignShortComment(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let compactLen = trimmed.unicodeScalars.reduce(into: 0) { count, scalar in
            if !CharacterSet.whitespacesAndNewlines.contains(scalar) { count += 1 }
        }
        guard compactLen <= 28 else { return false }

        // Reject sarcastic/questioning/quoted punctuation and URL/handle delimiters.
        for scalar in trimmed.unicodeScalars {
            switch scalar {
            case "?", "？", "¿", "\"", "“", "”", "「", "」", "『", "』", "'", "‘", "’", "@", "/", "\\", ":", "：":
                return false
            default:
                break
            }
        }

        let normalized = normalize(trimmed)
        let nsNorm = normalized as NSString
        if fiveDigitRunRegex.firstMatch(in: normalized, range: NSRange(location: 0, length: nsNorm.length)) != nil {
            return false
        }
        for forbidden in fastAllowForbiddenSubstrings where normalized.contains(forbidden) {
            return false
        }

        // 1) Pure emoji / symbols / benign punctuation (no alphabetic or numeric characters).
        let hasAlphaNumeric = normalized.unicodeScalars.contains { scalar in
            (scalar.properties.isAlphabetic && !scalar.properties.isEmojiPresentation)
                || CharacterSet.decimalDigits.contains(scalar)
        }
        if !hasAlphaNumeric {
            return true
        }

        // 2) Short kaomoji or standard harmless interjections (e.g. `(*≧ω≦)`, `(・ω・)`, `QAQ`, `www`, `8888`).
        let noWhitespace = String(normalized.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) })
        if benignKaomojiOrInterjectionSet.contains(noWhitespace) {
            return true
        }
        if benignRepeatInterjectionRegex.firstMatch(
            in: noWhitespace,
            range: NSRange(location: 0, length: (noWhitespace as NSString).length)
        ) != nil {
            return true
        }
        if compactLen <= 20, (trimmed.contains("(") && trimmed.contains(")")) || (trimmed.contains("（") && trimmed.contains("）")) {
            let alphaNumCount = normalized.unicodeScalars.reduce(into: 0) { count, scalar in
                if (scalar.properties.isAlphabetic && !scalar.properties.isEmojiPresentation)
                    || CharacterSet.decimalDigits.contains(scalar) {
                    count += 1
                }
            }
            if alphaNumCount <= 2 {
                return true
            }
        }

        // 3) Very short conventional praise / thanks (1-2 benign segments after stripping decorative punctuation & emoji).
        let segments = extractBenignPraiseSegments(from: normalized)
        guard !segments.isEmpty, segments.count <= 2 else { return false }
        return segments.allSatisfy { benignShortPraiseSet.contains($0) }
    }

    private static func extractBenignPraiseSegments(from normalized: String) -> [String] {
        // Split on friendly exclamation/wave/pause separators while keeping spaces inside multi-word English praise (e.g. `thank you`).
        let separatorScalars: Set<Unicode.Scalar> = [
            "!", "！", "~", "～", "〜", "、", ",", "，", "。", ".", "♡", "♥", "❤", "★", "☆", "♪", "♫", "\n", "\r",
        ]
        var rawSegments: [String] = []
        var current = ""
        for scalar in normalized.unicodeScalars {
            if separatorScalars.contains(scalar) || scalar.properties.isEmojiPresentation {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { rawSegments.append(piece) }
                current = ""
            } else if CharacterSet.symbols.contains(scalar) || CharacterSet.punctuationCharacters.contains(scalar) {
                continue
            } else {
                current.unicodeScalars.append(scalar)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { rawSegments.append(tail) }

        // If a single space-separated segment isn't in the set as a whole (e.g. `"好看 太强了"`), try splitting by whitespace.
        if rawSegments.count == 1, !benignShortPraiseSet.contains(rawSegments[0]) {
            let parts = rawSegments[0]
                .components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }
            if parts.count == 2 {
                return parts
            }
        }
        return rawSegments
    }

    // MARK: - Word-Boundary Matching Helpers

    private static func matchesTierA(
        maskedText: String,
        tokens: [String],
        tokenSet: Set<String>,
        contiguousSpans: Set<String>
    ) -> Bool {
        if !tokenSet.isDisjoint(with: tierACJKSet) { return true }
        if !tokenSet.isDisjoint(with: tierAAsciiWords) { return true }
        if !contiguousSpans.isDisjoint(with: tierACJKSet) { return true }

        // Multi-word ASCII phrases matched strictly on token sequence boundaries
        if !tokens.isEmpty {
            let joinedASCII = " " + tokens.joined(separator: " ") + " "
            for phrase in tierAAsciiPhrases {
                if joinedASCII.contains(" " + phrase + " ") {
                    return true
                }
            }
        }

        // Korean agglutinative prefix matching on whole space-delimited eojeol (e.g. `씨발놈`, `병신아`),
        // only on tokens >= 2 Hangul chars while respecting protected words already masked above.
        for token in tokens where token.count >= 2 && containsHangul(token) {
            for root in tierACJKSet where root.count >= 2 && containsHangul(root) {
                if token.hasPrefix(root) {
                    return true
                }
            }
        }

        // Separated-character evasion check (e.g. `去*死`, `死 ね`, `n.m.s.l`)
        let ns = maskedText as NSString
        let range = NSRange(location: 0, length: ns.length)
        for regex in evasionRegexes {
            if regex.firstMatch(in: maskedText, range: range) != nil {
                return true
            }
        }
        return false
    }

    private static func hasDirectionalTargetContext(
        tokens: [String],
        tokenSet: Set<String>,
        contiguousSpans: Set<String>
    ) -> Bool {
        if !tokenSet.isDisjoint(with: targetCueSet) { return true }
        if !contiguousSpans.isDisjoint(with: targetCueSet) { return true }
        // Korean eojeol prefix for 2nd-person/artist cues (`너는`, `작가가`)
        for token in tokens where containsHangul(token) {
            for cue in targetCueSet where containsHangul(cue) && token.hasPrefix(cue) {
                return true
            }
        }
        return false
    }

    private struct LocatedToken {
        let text: String
        let range: Range<String.Index>
    }

    private static func tokenizeWordsWithRanges(_ text: String) -> [LocatedToken] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var tokens: [LocatedToken] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let token = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty {
                tokens.append(LocatedToken(text: token, range: range))
            }
            return true
        }
        return tokens
    }

    /// Concatenates truly adjacent whole tokens (`2...maxWindow`) WITHOUT splitting inside a token
    /// or bridging across punctuation, whitespace, newlines, or masked protected compounds.
    /// Thus `["学习", "平板"]` yields `"学习平板"` (never `"习平"`), while `["你", "妈", "死", "了"]`
    /// properly reconstructs `"妈死了"`.
    private static func buildContiguousTokenSpans(
        _ tokens: [LocatedToken],
        in source: String,
        maxWindow: Int
    ) -> Set<String> {
        guard tokens.count >= 2 else { return [] }
        var spans: Set<String> = []
        let upper = tokens.count
        for i in 0..<(upper - 1) {
            var acc = tokens[i].text
            let end = min(upper, i + maxWindow)
            for j in (i + 1)..<end {
                let prev = tokens[j - 1]
                let cur = tokens[j]
                // Break immediately if any gap (punctuation, space, newline, masked compound) separates tokens.
                if prev.range.upperBound != cur.range.lowerBound { break }
                // Never fuse two ASCII words together without spaces
                let prevIsASCII = prev.text.unicodeScalars.allSatisfy(\.isASCII)
                let nextIsASCII = cur.text.unicodeScalars.allSatisfy(\.isASCII)
                if prevIsASCII && nextIsASCII { break }
                acc += cur.text
                spans.insert(acc)
            }
        }
        return spans
    }

    private static func maskProtectedCompounds(in text: String) -> String {
        var result = text
        for compound in protectedCompounds where result.contains(compound) {
            result = result.replacingOccurrences(of: compound, with: " ")
        }
        return result
    }

    private static func containsHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { scalar in
            (0xAC00...0xD7A3).contains(scalar.value)
                || (0x3131...0x318E).contains(scalar.value)
        }
    }

    private static func normalize(_ text: String) -> String {
        let stripped = String(text.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0x00AD:
                return false
            default:
                return true
            }
        })
        return stripped
            .precomposedStringWithCompatibilityMapping
            .lowercased()
    }

    private static func decodeBase64Lines(_ b64: String) -> [String] {
        guard let data = Data(base64Encoded: b64),
              let decoded = String(data: data, encoding: .utf8) else {
            return []
        }
        return decoded
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
