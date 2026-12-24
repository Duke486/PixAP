import Foundation
import NaturalLanguage

/// Zero-cost local text filter & link protector.
/// Avoids wasting tokens on text already in the target language, pure numbers/symbols/URLs,
/// while accurately catching Japanese-specific Shinjitai/Kokuji Kanji that `NLLanguageRecognizer`
/// commonly misclassifies as Chinese.
public enum LocalTextFilter {
    /// 197 Japanese-specific Shinjitai & Kokuji characters absent from both GB2312 (Simplified Chinese)
    /// and Big5 (Traditional Chinese), guaranteeing zero false positives on Chinese titles/tags.
    public static let japaneseSpecificKanji: Set<Character> = Set(
        "絵図黒駅広桜剣竜読売観沢気払様変雑訳楽焼暁蛍獣満滝涙渋渓瀬畳発砕稲穂穏笹粋経続絶継総緑縁縄縦繊価児処剤効労勧勲単圧県収営囲乗亜仏仮両働匂枠込辻畑峠榊樫栃凧凪躾雫麿鰯鯵鮎悪壱隠栄円塩艶応壊懐拡殻覚巻歓関陥顔帰亀戯犠拠挙郷薬駆薫恵掲軽鶏撃険検権顕験厳鉱済斎桟賛歯実舎釈従粛奨剰壌嬢浄譲醸酔髄斉摂説銭専戦荘騒増蔵臓対帯択弾団値遅鋳庁聴鉄転闘徳弐脳悩覇廃拝髪抜晩氷辺歩毎麺黙揺頼覧猟隣瑠隷霊齢暦歴錬録脇"
    )

    /// Common Pixiv non-translatable shorthand tokens (e.g. `R-18`, `1000users`, `PNG`).
    private static let nonTranslatablePureTokens: Set<String> = [
        "r-18", "r-18g", "r18", "r18g", "nsfw", "sfw", "ai", "png", "jpg", "jpeg",
        "psd", "gif", "mp4", "pixiv", "twitter", "x", "fanbox", "patreon", "skeb", "booth"
    ]

    private static let urlRegex = try! NSRegularExpression(
        pattern: #"(https?://[^\s<>]+|pixiv://[^\s<>]+|www\.[^\s<>]+)"#,
        options: [.caseInsensitive]
    )

    private static let handleOrNumericTagRegex = try! NSRegularExpression(
        pattern: #"(?:^|\s)(?:@[A-Za-z0-9_.\-]+|#[0-9]+)"#,
        options: []
    )

    /// Placeholder mapping so URLs inside captions/bios survive translation intact.
    public struct ProtectedText: Sendable {
        public let masked: String
        public let placeholders: [(token: String, original: String)]

        public init(masked: String, placeholders: [(token: String, original: String)]) {
            self.masked = masked
            self.placeholders = placeholders
        }

        public func restore(_ translated: String) -> String {
            var output = translated
            for (token, original) in placeholders {
                output = output.replacingOccurrences(of: token, with: original)
            }
            return output
        }
    }

    public static func protectLinks(in text: String) -> ProtectedText {
        let nsText = text as NSString
        let matches = urlRegex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else {
            return ProtectedText(masked: text, placeholders: [])
        }
        var result = text
        var placeholders: [(String, String)] = []
        for (idx, match) in matches.enumerated().reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let original = String(result[range])
            let token = "⟦U\(idx)⟧"
            placeholders.append((token, original))
            result.replaceSubrange(range, with: token)
        }
        return ProtectedText(masked: result, placeholders: placeholders.reversed())
    }

    /// Returns `true` when `text` should be sent to the translator for `targetLanguage`.
    public static func shouldTranslate(_ text: String, targetLanguage: AppLanguagePolicy) -> Bool {
        guard !targetLanguage.isJapanese else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Strip URLs and @handles before analyzing linguistic signal, short-circuiting regexes
        // when the input contains no URL/handle marker characters.
        var cleaned = trimmed
        if cleaned.contains("://")
            || cleaned.range(of: "www.", options: .caseInsensitive) != nil {
            cleaned = urlRegex.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(location: 0, length: (cleaned as NSString).length),
                withTemplate: " "
            )
        }
        if cleaned.contains("@") || cleaned.contains("#") {
            cleaned = handleOrNumericTagRegex.stringByReplacingMatches(
                in: cleaned,
                range: NSRange(location: 0, length: (cleaned as NSString).length),
                withTemplate: " "
            )
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return false }

        // Keep only true alphabetic scalars to verify there is actual linguistic content (skip pure numbers, emoji, kaomoji).
        let letterScalars = cleaned.unicodeScalars.filter {
            $0.properties.isAlphabetic && !$0.properties.isEmojiPresentation
        }
        guard !letterScalars.isEmpty else { return false }

        let lowered = cleaned.lowercased()
        if nonTranslatablePureTokens.contains(lowered) {
            return false
        }

        // Script inspection
        let script = TranslationScriptScan.scan(cleaned)

        // 1) Hiragana / Katakana: always translate (since targetLanguage is never .ja here).
        if script.hasKana {
            return true
        }

        // 2) Hangul: translate unless target is Korean.
        if script.hasHangul {
            return targetLanguage != .ko
        }

        // 3) Target is Chinese (zh-CN or zh-TW):
        if targetLanguage.isChinese {
            // Contains unambiguous Japanese Shinjitai / Kokuji -> definitely Japanese!
            if script.hasJapaneseSpecificKanji {
                return true
            }
            // Contains meaningful English / foreign Latin words (e.g. "Morning Walk", "rkgk", "WIP")
            if hasMeaningfulLatinWords(in: cleaned) {
                return true
            }
            // Pure CJK Han text without kana, Latin words, or Japanese-specific kanji:
            // Treat as Chinese to avoid wasting tokens on Chinese artist titles/captions.
            if script.hasHan && script.latinLetters == 0 {
                // Only double-check long paragraphs via NLLanguageRecognizer in case of Cyrillic/etc.
                let totalLetters = letterScalars.count
                if script.hanCount == totalLetters {
                    return false
                }
            }
        }

        // 4) Target is English or Korean: any CJK Han characters should be translated.
        if !targetLanguage.isChinese && script.hasHan {
            return true
        }

        // 5) Fallback to Apple's NaturalLanguage dominant language recognizer.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(cleaned)
        if let dominant = recognizer.dominantLanguage {
            switch targetLanguage {
            case .enUS:
                if dominant == .english { return false }
            case .zhCN:
                if dominant == .simplifiedChinese { return false }
            case .zhTW:
                if dominant == .traditionalChinese { return false }
            case .ko:
                if dominant == .korean { return false }
            case .ja:
                return false
            }
        }

        // If target is English and text is short ASCII/Latin where recognizer returned nil, assume English.
        if targetLanguage == .enUS && script.latinLetters == letterScalars.count {
            return false
        }

        return true
    }

    private static func hasMeaningfulLatinWords(in text: String) -> Bool {
        let words = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        for word in words {
            let low = word.lowercased()
            if nonTranslatablePureTokens.contains(low) { continue }
            // Skip Pixiv numeric milestones like `1000users`, `5000users`, `v2`, `p1`
            if low.hasSuffix("users") { continue }
            let alphaOnly = low.unicodeScalars.filter { (0x61...0x7A).contains($0.value) }
            // Translate recognizable shorthand (`rkgk`, `oc`, `wip`, `bgm`) or any word >= 3 letters
            if alphaOnly.count >= 3 || low == "oc" {
                return true
            }
        }
        return false
    }
}

internal struct TranslationScriptScan {
    var hasKana = false
    var hasHangul = false
    var hasHan = false
    var hasJapaneseSpecificKanji = false
    var latinLetters = 0
    var hanCount = 0

    var hasLatin: Bool { latinLetters > 0 }

    static func scan(_ text: String) -> TranslationScriptScan {
        var result = TranslationScriptScan()
        for ch in text {
            if LocalTextFilter.japaneseSpecificKanji.contains(ch) {
                result.hasJapaneseSpecificKanji = true
            }
            for scalar in ch.unicodeScalars {
                let v = scalar.value
                if (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) || (0xFF65...0xFF9F).contains(v) {
                    result.hasKana = true
                } else if (0xAC00...0xD7AF).contains(v) || (0x1100...0x11FF).contains(v) || (0x3130...0x318F).contains(v) {
                    result.hasHangul = true
                } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                    result.hasHan = true
                    result.hanCount += 1
                } else if (0x0041...0x005A).contains(v) || (0x0061...0x007A).contains(v) {
                    result.latinLetters += 1
                }
            }
        }
        return result
    }
}
