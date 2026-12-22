import Foundation

extension OpenAICompatibleClient {
    /// Sanitizes echoed prompt protocol markers (`[SINGLE]`, `[BATCH]`, leading `[0]`/`[1]`
    /// index prefixes, echoed `Target:`/`Context:` headers, stray `⏎` batch newline sentinels,
    /// and markdown code fences) without touching text that genuinely started with those markers.
    public static func sanitizeTranslatedOutput(_ raw: String, original: String) -> String {
        var s = stripThinkBlocks(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("```") {
            if let nl = s.firstIndex(of: "\n") {
                s = String(s[s.index(after: nl)...])
            }
            if s.hasSuffix("```") {
                s = String(s.dropLast(3))
            }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let origTrimmed = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let origUpper = origTrimmed.uppercased()
        let origStartsWithBracket = origTrimmed.hasPrefix("[") || origTrimmed.hasPrefix("⟦")

        // Repeatedly peel off echoed protocol headers (e.g. `Target: ...\n[SINGLE]\n[1] text`).
        for _ in 0..<4 {
            let before = s
            let upper = s.uppercased()

            for marker in ["[SINGLE]", "[BATCH]", "⟦SINGLE⟧", "⟦BATCH⟧"] {
                if upper.hasPrefix(marker), !origUpper.hasPrefix(marker) {
                    var rest = String(s.dropFirst(marker.count))
                    while let first = rest.first,
                          first == ":" || first == "：" || first == "-" || first.isWhitespace || first.isNewline {
                        rest.removeFirst()
                    }
                    if !rest.isEmpty { s = rest }
                    break
                }
            }

            if let nl = s.firstIndex(of: "\n") {
                let firstLine = String(s[..<nl]).trimmingCharacters(in: .whitespaces)
                let rest = String(s[s.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty {
                    let restUpper = rest.uppercased()
                    let followedByProtocolMarker =
                        restUpper.hasPrefix("[SINGLE]") ||
                        restUpper.hasPrefix("[BATCH]") ||
                        restUpper.hasPrefix("⟦SINGLE⟧") ||
                        restUpper.hasPrefix("⟦BATCH⟧") ||
                        restUpper.hasPrefix("[CONTEXT]")

                    if firstLine.hasPrefix("[Context]"), !origTrimmed.hasPrefix("[Context]") {
                        s = rest
                    } else if firstLine.hasPrefix("Target:"), !origTrimmed.hasPrefix("Target:") {
                        let targetValue = firstLine.dropFirst("Target:".count)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased()
                        let knownTargetLanguages: Set<String> = [
                            "natural english", "english", "en", "en-us",
                            "simplified chinese (简体中文)", "simplified chinese", "chinese", "zh-cn", "zh-hans", "简体中文", "中文",
                            "traditional chinese (繁體中文)", "traditional chinese", "zh-tw", "zh-hant", "繁體中文",
                            "japanese", "ja", "ja-jp", "日本語",
                            "korean (한국어)", "korean", "ko", "ko-kr", "한국어",
                        ]
                        if knownTargetLanguages.contains(targetValue) || followedByProtocolMarker {
                            s = rest
                        }
                    }
                }
            }

            if !origStartsWithBracket {
                if s.hasPrefix("["), let close = s.firstIndex(of: "]") {
                    let numStr = String(s[s.index(after: s.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
                    if !numStr.isEmpty, numStr.count <= 3, Int(numStr) != nil {
                        let rest = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rest.isEmpty { s = rest }
                    }
                } else if s.hasPrefix("⟦"), let close = s.firstIndex(of: "⟧") {
                    let numStr = String(s[s.index(after: s.startIndex)..<close]).trimmingCharacters(in: .whitespaces)
                    if !numStr.isEmpty, numStr.count <= 3, Int(numStr) != nil {
                        let rest = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !rest.isEmpty { s = rest }
                    }
                }
            }

            if s == before { break }
        }

        if !origTrimmed.contains("⏎"), s.contains("⏎") {
            s = s.replacingOccurrences(of: "⏎", with: "\n")
        }

        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
