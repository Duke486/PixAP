import Foundation

/// Splits long captions, artist bios, and Pixivision editorial descriptions into small,
/// fast-to-translate chunks (target <= 240 chars) preserving paragraph breaks so chunk 0
/// can display almost immediately (P0) while remaining chunks run concurrently (P1).
public enum TranslationChunker {
    public struct Chunk: Equatable, Sendable {
        public let index: Int
        public let text: String
        /// Separator appended after this chunk when reassembling (`"\n"`, `"\n\n"`, `""`, etc.).
        public let trailingSeparator: String

        public init(index: Int, text: String, trailingSeparator: String) {
            self.index = index
            self.text = text
            self.trailingSeparator = trailingSeparator
        }
    }

    public static let defaultMaxChunkChars = 240

    public static func split(_ rawText: String, maxChunkChars: Int = defaultMaxChunkChars) -> [Chunk] {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !normalized.isEmpty else { return [] }
        if normalized.count <= maxChunkChars {
            return [Chunk(index: 0, text: normalized, trailingSeparator: "")]
        }

        // Preserve exact newline runs between paragraphs.
        var paragraphs: [(text: String, sep: String)] = []
        var cursor = normalized.startIndex
        while cursor < normalized.endIndex {
            if let nlStart = normalized[cursor...].firstIndex(of: "\n") {
                let para = String(normalized[cursor..<nlStart])
                var nlEnd = nlStart
                while nlEnd < normalized.endIndex && normalized[nlEnd] == "\n" {
                    nlEnd = normalized.index(after: nlEnd)
                }
                let sep = String(normalized[nlStart..<nlEnd])
                paragraphs.append((para, sep))
                cursor = nlEnd
            } else {
                paragraphs.append((String(normalized[cursor...]), ""))
                break
            }
        }

        // Expand any single paragraph exceeding `maxChunkChars` along sentence boundaries.
        var atomicUnits: [(text: String, sep: String)] = []
        for (para, sep) in paragraphs {
            if para.count <= maxChunkChars {
                atomicUnits.append((para, sep))
            } else {
                let sentences = splitLongParagraph(para, maxChunkChars: maxChunkChars)
                for (i, sentence) in sentences.enumerated() {
                    let isLast = i == sentences.count - 1
                    atomicUnits.append((sentence, isLast ? sep : ""))
                }
            }
        }

        // Merge consecutive short units up to `maxChunkChars`, keeping chunk 0 small for instant P0 reveal.
        var chunks: [Chunk] = []
        var bufferText = ""
        var bufferSep = ""

        func flush() {
            guard !bufferText.isEmpty else { return }
            chunks.append(Chunk(index: chunks.count, text: bufferText, trailingSeparator: bufferSep))
            bufferText = ""
            bufferSep = ""
        }

        for (unitText, unitSep) in atomicUnits {
            if unitText.trimmingCharacters(in: .whitespaces).isEmpty {
                bufferSep += unitText + unitSep
                continue
            }
            let targetLimit = chunks.isEmpty ? min(maxChunkChars, 200) : maxChunkChars
            if bufferText.isEmpty {
                bufferText = unitText
                bufferSep = unitSep
            } else if bufferText.count + bufferSep.count + unitText.count <= targetLimit {
                bufferText += bufferSep + unitText
                bufferSep = unitSep
            } else {
                flush()
                bufferText = unitText
                bufferSep = unitSep
            }
        }
        flush()

        return chunks
    }

    public static func reassemble(chunks: [Chunk], translatedByIndex: [Int: String]) -> String {
        var result = ""
        for chunk in chunks {
            let piece = translatedByIndex[chunk.index] ?? chunk.text
            result += piece + chunk.trailingSeparator
        }
        return result
    }

    private static func splitLongParagraph(_ paragraph: String, maxChunkChars: Int) -> [String] {
        let terminators: Set<Character> = ["。", "！", "？", "!", "?", ".", "…"]
        var sentences: [String] = []
        var current = ""

        for ch in paragraph {
            current.append(ch)
            if terminators.contains(ch) && current.count >= maxChunkChars / 3 {
                sentences.append(current)
                current = ""
            } else if current.count >= maxChunkChars {
                sentences.append(current)
                current = ""
            }
        }
        if !current.isEmpty {
            sentences.append(current)
        }

        // Merge tiny consecutive sentences up to maxChunkChars
        var merged: [String] = []
        for s in sentences {
            if let last = merged.last, last.count + s.count <= maxChunkChars {
                merged[merged.count - 1] = last + s
            } else {
                merged.append(s)
            }
        }
        return merged
    }
}
