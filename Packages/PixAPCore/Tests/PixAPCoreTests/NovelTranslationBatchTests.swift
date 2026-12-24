import Foundation
import XCTest
@testable import PixAPCore

final class NovelTranslationBatchTests: XCTestCase {
    func testLongParagraphSplitterPreservesShortParagraphAndSplitsMonolithAtSentences() {
        let shortPara = "「今日もいい天気ですね」とマスターが微笑んだ。"
        XCTAssertEqual(NovelParagraphSplitter.splitLongParagraph(shortPara, maxChars: 280), [shortPara])

        let sentence = "柔らかな潮風が窓辺のカーテンを揺らしながら、遠くの水平線へと白い雲を運んでいった。"
        let monolith = Array(repeating: sentence, count: 12).joined()
        let split = NovelParagraphSplitter.splitLongParagraph(monolith, maxChars: 220)
        XCTAssertGreaterThanOrEqual(split.count, 3)
        for piece in split {
            XCTAssertLessThanOrEqual(piece.count, 220)
            XCTAssertTrue(piece.hasSuffix("。"))
        }
        XCTAssertEqual(split.joined(), monolith)
    }

    func testLongParagraphSplitterPreservesEllipsesDecimalsAndEnglishSpaces() {
        let jpWithEllipsis = Array(repeating: "「本当に……そうなの！？」と彼女は静かに尋ねた。", count: 8).joined()
        let jpSplit = NovelParagraphSplitter.splitLongParagraph(jpWithEllipsis, maxChars: 110)
        XCTAssertGreaterThanOrEqual(jpSplit.count, 2)
        XCTAssertEqual(jpSplit.joined(), jpWithEllipsis)
        for piece in jpSplit {
            XCTAssertFalse(piece.hasPrefix("…」"))
            XCTAssertFalse(piece.hasPrefix("？"))
        }

        let enWithDecimals = Array(repeating: "Version 2.5 ran 1.5x faster on example.com today. ", count: 6).joined().trimmingCharacters(in: .whitespaces)
        let enSplit = NovelParagraphSplitter.splitLongParagraph(enWithDecimals, maxChars: 120)
        XCTAssertGreaterThanOrEqual(enSplit.count, 2)
        XCTAssertEqual(enSplit.joined(), enWithDecimals)
        for piece in enSplit {
            XCTAssertFalse(piece.hasSuffix("2."))
            XCTAssertFalse(piece.hasSuffix("1."))
            XCTAssertFalse(piece.contains("today.Version"))
        }
    }

    func testBatchPackerGroupsSmallParagraphsWithoutExceedingLimits() {
        let items = (1...14).map { idx in
            (id: idx, text: "Paragraph \(idx) — " + String(repeating: "あ", count: 80))
        }
        let batches = NovelBatchParagraphProtocol.packBatches(items, maxChars: 450, maxItems: 6)
        XCTAssertGreaterThanOrEqual(batches.count, 3)
        XCTAssertEqual(batches.flatMap { $0.map(\.id) }, Array(1...14))
        for batch in batches {
            XCTAssertLessThanOrEqual(batch.count, 6)
        }
    }

    func testBatchOutputParserMapsStrictAndFallbackMarkersAccurately() {
        let raw = """
        ⟦P1⟧轻柔的海风拂动窗边的白纱帘。
        ⟦P2⟧“今天天气也真好啊。”店长微微一笑。
        ⟦P3⟧加满冰块的哈密瓜苏打里，细密的气泡接连升腾。
        """
        let parsed = NovelBatchParagraphProtocol.parseBatchOutput(raw, expectedCount: 3)
        XCTAssertEqual(parsed.count, 3)
        XCTAssertEqual(parsed[1], "轻柔的海风拂动窗边的白纱帘。")
        XCTAssertEqual(parsed[2], "“今天天气也真好啊。”店长微微一笑。")
        XCTAssertEqual(parsed[3], "加满冰块的哈密瓜苏打里，细密的气泡接连升腾。")

        // Missing slot 2 should be reported as absent (nil) rather than shifting slot 3 into slot 2!
        let partial = """
        ⟦P1⟧第一段译文。
        ⟦P3⟧第三段译文。
        """
        let partialParsed = NovelBatchParagraphProtocol.parseBatchOutput(partial, expectedCount: 3)
        XCTAssertEqual(partialParsed[1], "第一段译文。")
        XCTAssertNil(partialParsed[2])
        XCTAssertEqual(partialParsed[3], "第三段译文。")

        // Fallback [P1] bracket format
        let fallbackRaw = """
        [P1] 第一段
        [P2] 第二段
        """
        let fallbackParsed = NovelBatchParagraphProtocol.parseBatchOutput(fallbackRaw, expectedCount: 2)
        XCTAssertEqual(fallbackParsed[1], "第一段")
        XCTAssertEqual(fallbackParsed[2], "第二段")
    }

    func testSplitProseAndMemoryWithBatchMarkers() {
        let combined = """
        ⟦P1⟧轻柔的海风拂动窗边的白纱帘。
        ⟦P2⟧“今天天气也真好啊。”
        ⟦MEM⟧{"summary":"海边咖啡馆的夏日故事","add":[{"s":"マスター","t":"店长","k":"char","n":"店主"}]}⟦/MEM⟧
        """
        let (prose, memJSON) = NovelTranslationEngine.splitProseAndMemory(from: combined)
        XCTAssertNotNil(memJSON)
        let parsed = NovelBatchParagraphProtocol.parseBatchOutput(prose, expectedCount: 2)
        XCTAssertEqual(parsed[1], "轻柔的海风拂动窗边的白纱帘。")
        XCTAssertEqual(parsed[2], "“今天天气也真好啊。”")
    }
}
