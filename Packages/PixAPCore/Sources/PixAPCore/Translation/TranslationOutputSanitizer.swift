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

            for headerPrefix in ["Target:", "Context:"] {
                if s.hasPrefix(headerPrefix), !origTrimmed.hasPrefix(headerPrefix),
                   let nl = s.firstIndex(of: "\n") {
                    let rest = String(s[s.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !rest.isEmpty { s = rest }
                    break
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
