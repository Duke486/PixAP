import CoreGraphics
import ImageIO
import PixAPCore
import UIKit
import Vision

enum ComicVisionOCR {
    struct TextBlock: Sendable {
        let id: Int
        /// Normalized bounding box in UIKit coordinate space (origin top-left, 0...1).
        let normalizedRect: CGRect
        let originalText: String
        let isVertical: Bool
    }

    private struct LineCandidate {
        let text: String
        let rect: CGRect
        let isVertical: Bool
        let angleDeg: Double
        let isPunctuationOnly: Bool

        init(
            text: String,
            rect: CGRect,
            isVertical: Bool,
            angleDeg: Double = 0,
            isPunctuationOnly: Bool = false
        ) {
            self.text = text
            self.rect = rect
            self.isVertical = isVertical
            self.angleDeg = angleDeg
            self.isPunctuationOnly = isPunctuationOnly
        }
    }

    // 用户决策：iOS 26+ 主路径采用 RecognizeDocumentsRequest 提取像素级日漫竖排/横排/倾斜定向锚框供 VLM 融合定位，吸收孤立竖排标点列并预过滤水印，零偏移且防止连体气泡合并露字。
    nonisolated static func extractAnchors(in image: UIImage) async -> [ImageTextAnchor] {
        guard let (cgImage, orientation) = extractBitmap(from: image) else {
            return []
        }

        let imgW = max(1, image.size.width * image.scale)
        let imgH = max(1, image.size.height * image.scale)
        let rawCandidates: [LineCandidate]
        if #available(iOS 26.0, *) {
            let docCandidates = await recognizeWithDocumentsRequest(
                cgImage: cgImage,
                orientation: orientation,
                uprightPixelSize: CGSize(width: imgW, height: imgH),
                includePunctuationOnly: true
            )
            rawCandidates = docCandidates.isEmpty
                ? recognizeWithLegacyTextRequest(cgImage: cgImage, orientation: orientation)
                : docCandidates
        } else {
            rawCandidates = recognizeWithLegacyTextRequest(cgImage: cgImage, orientation: orientation)
        }
        guard !rawCandidates.isEmpty else { return [] }

        // 1. Absorb isolated vertical punctuation columns (e.g. lone `！`, `？`, `。`, `！？`) into their adjacent text column.
        var mainCandidates = rawCandidates.filter { !$0.isPunctuationOnly }
        let punctCandidates = rawCandidates.filter(\.isPunctuationOnly)
        for punct in punctCandidates {
            var bestIdx: Int?
            var bestDist = CGFloat.greatestFiniteMagnitude
            for (i, cand) in mainCandidates.enumerated() where abs(cand.angleDeg) < 6.0 {
                // Vertical manga trailing punctuation sits immediately left (or rarely right) of a vertical text column, near top/within vertical span.
                let horizGapLeft = cand.rect.minX - punct.rect.maxX
                let horizGapRight = punct.rect.minX - cand.rect.maxX
                let dx = max(0, max(horizGapLeft, horizGapRight))
                let maxDx = max(0.055, min(0.095, cand.rect.width * 1.45))
                let yOverlap = min(cand.rect.maxY, punct.rect.maxY) - max(cand.rect.minY, punct.rect.minY)
                let nearTop = abs(punct.rect.minY - cand.rect.minY) <= 0.045
                if dx <= maxDx && (yOverlap > -0.025 || nearTop) && dx < bestDist {
                    bestDist = dx
                    bestIdx = i
                }
            }
            if let idx = bestIdx {
                let target = mainCandidates[idx]
                let mergedRect = target.rect.union(punct.rect)
                let mergedText = target.text.hasSuffix(punct.text) ? target.text : (target.text + punct.text)
                mainCandidates[idx] = LineCandidate(
                    text: mergedText,
                    rect: mergedRect,
                    isVertical: target.isVertical,
                    angleDeg: target.angleDeg,
                    isPunctuationOnly: false
                )
            } else if punct.text.contains("！") || punct.text.contains("？") || punct.text.contains("!") || punct.text.contains("?") || punct.text.contains("…") {
                mainCandidates.append(
                    LineCandidate(
                        text: punct.text,
                        rect: punct.rect,
                        isVertical: punct.isVertical,
                        angleDeg: punct.angleDeg,
                        isPunctuationOnly: false
                    )
                )
            }
        }

        // 2. Pre-filter obvious watermarks, handles, URLs, and repeated tiled preview stamps before VLM dispatch.
        let filtered = filterWatermarkCandidates(mainCandidates)
        guard !filtered.isEmpty else { return [] }

        let ordered = filtered.sorted { a, b in
            if abs(a.rect.minY - b.rect.minY) > 0.06 {
                return a.rect.minY < b.rect.minY
            }
            return a.rect.maxX > b.rect.maxX
        }

        var anchors: [ImageTextAnchor] = []
        anchors.reserveCapacity(min(ordered.count, 64))
        for (idx, item) in ordered.prefix(64).enumerated() {
            let pixelVert = abs(item.angleDeg) < 6.0
                && ((item.rect.height * imgH) > (item.rect.width * imgW) * 1.15 && item.text.count >= 2 || item.isVertical)
            anchors.append(
                ImageTextAnchor(
                    id: idx + 1,
                    normalizedRect: item.rect,
                    ocrText: item.text,
                    isVertical: pixelVert,
                    angleDeg: item.angleDeg
                )
            )
        }
        return anchors
    }

    private nonisolated static func filterWatermarkCandidates(_ candidates: [LineCandidate]) -> [LineCandidate] {
        guard !candidates.isEmpty else { return [] }
        let normalizedKeys: [String] = candidates.map {
            $0.text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var freq: [String: Int] = [:]
        for key in normalizedKeys where key.count <= 20 {
            freq[key, default: 0] += 1
        }

        func isExplicitWatermark(_ raw: String, angleDeg: Double) -> Bool {
            let low = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !low.isEmpty else { return true }
            let exactOrSubMarkers = [
                "sample", "do not repost", "no repost", "watermark", "preview only",
                "pixiv.net", "fanbox.cc", "twitter.com", "x.com/", "http://", "https://",
                "pixiv id", "illustrated by", "無断転載", "転載禁止", "無断使用", "禁止转载", "禁止无授权转载",
            ]
            if exactOrSubMarkers.contains(where: { low.contains($0) }) {
                return true
            }
            if low == "見本" || low == "みほん" || low == "样张" || low == "do not" {
                return true
            }
            if low.hasPrefix("@") && low.count <= 28 && !low.contains(" ") {
                return true
            }
            return false
        }

        var flaggedWatermarkStrings: [String] = []
        var kept: [LineCandidate] = []
        for (idx, item) in candidates.enumerated() {
            let key = normalizedKeys[idx]
            let isRepeatedStamp = (freq[key] ?? 0) >= 2 && key.count <= 16 && (abs(item.angleDeg) >= 8.0 || key.unicodeScalars.allSatisfy(\.isASCII))
            if isExplicitWatermark(item.text, angleDeg: item.angleDeg) || isRepeatedStamp {
                flaggedWatermarkStrings.append(key)
                continue
            }
            kept.append(item)
        }

        // Second pass: drop stray short ASCII/tilted fragments that are substrings of an already-flagged watermark (e.g. "udio" / "dio_kaze").
        if !flaggedWatermarkStrings.isEmpty {
            kept = kept.filter { item in
                let key = item.text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                guard key.count >= 2 && key.count <= 12 else { return true }
                let isASCII = key.unicodeScalars.allSatisfy(\.isASCII)
                guard isASCII else { return true }
                return !flaggedWatermarkStrings.contains { $0.contains(key) }
            }
        }
        return kept
    }

    // 用户决策：iOS 26+ 主路径采用 RecognizeDocumentsRequest 原生识别日漫竖排（纵书）与横排文字，若无结果再回退至 VNRecognizeTextRequest。
    nonisolated static func recognizeBlocks(in image: UIImage) async -> [TextBlock] {
        guard let (cgImage, orientation) = extractBitmap(from: image) else {
            return []
        }

        if #available(iOS 26.0, *) {
            let docLines = await recognizeWithDocumentsRequest(
                cgImage: cgImage,
                orientation: orientation,
                uprightPixelSize: CGSize(width: max(1, image.size.width * image.scale), height: max(1, image.size.height * image.scale))
            )
            if !docLines.isEmpty {
                return cluster(docLines)
            }
        }

        let fallbackLines = recognizeWithLegacyTextRequest(cgImage: cgImage, orientation: orientation)
        guard !fallbackLines.isEmpty else { return [] }
        return cluster(fallbackLines)
    }

    @available(iOS 26.0, *)
    private nonisolated static func recognizeWithDocumentsRequest(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation,
        uprightPixelSize: CGSize = .zero,
        includePunctuationOnly: Bool = false
    ) async -> [LineCandidate] {
        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [
            Locale.Language(identifier: "ja-JP"),
            Locale.Language(identifier: "zh-Hans"),
            Locale.Language(identifier: "zh-Hant"),
            Locale.Language(identifier: "en-US"),
            Locale.Language(identifier: "ko-KR"),
        ]
        request.textRecognitionOptions.useLanguageCorrection = true
        request.textRecognitionOptions.minimumTextHeightFraction = 0.008

        guard let documents = try? await request.perform(on: cgImage, orientation: orientation),
              !documents.isEmpty else {
            return []
        }

        let pxW = uprightPixelSize.width > 1 ? uprightPixelSize.width : CGFloat(max(1, cgImage.width))
        let pxH = uprightPixelSize.height > 1 ? uprightPixelSize.height : CGFloat(max(1, cgImage.height))

        var lines: [LineCandidate] = []
        for observation in documents {
            let paragraphs = observation.document.paragraphs
            if !paragraphs.isEmpty {
                for para in paragraphs {
                    let b = para.boundingRegion.boundingBox
                    var uiRect = CGRect(
                        x: min(max(0, b.origin.x), 1),
                        y: min(max(0, 1.0 - (b.origin.y + b.height)), 1),
                        width: min(max(0.004, b.width), 1),
                        height: min(max(0.004, b.height), 1)
                    )
                    let childLines = para.lines
                    let verticalChildren = childLines.filter { line in
                        let lb = line.boundingBox
                        let textCount = line.topCandidates(1).first?.string.count ?? 0
                        return (lb.height * pxH) > (lb.width * pxW) * 1.20 && textCount >= 2
                    }.count
                    let rectIsVertical = (uiRect.height * pxH) > (uiRect.width * pxW) * 1.20
                    var isVertical: Bool
                    if !childLines.isEmpty {
                        isVertical = (verticalChildren * 2 >= childLines.count && verticalChildren > 0) || rectIsVertical
                    } else {
                        isVertical = rectIsVertical
                    }

                    // Extract pixel-space rotation angle & tight oriented bounding box (OBB) for tilted text!
                    var resolvedAngleDeg: Double = 0
                    if !childLines.isEmpty {
                        var weightedSin: CGFloat = 0
                        var weightedCos: CGFloat = 0
                        var totalWeight: CGFloat = 0
                        var cornerPixels: [CGPoint] = []
                        cornerPixels.reserveCapacity(childLines.count * 4)

                        for line in childLines {
                            let tl = CGPoint(x: line.topLeft.x * pxW, y: (1.0 - line.topLeft.y) * pxH)
                            let tr = CGPoint(x: line.topRight.x * pxW, y: (1.0 - line.topRight.y) * pxH)
                            let bl = CGPoint(x: line.bottomLeft.x * pxW, y: (1.0 - line.bottomLeft.y) * pxH)
                            let br = CGPoint(x: line.bottomRight.x * pxW, y: (1.0 - line.bottomRight.y) * pxH)
                            cornerPixels.append(contentsOf: [tl, tr, bl, br])

                            let dx = tr.x - tl.x
                            let dy = tr.y - tl.y
                            let edgeLen = hypot(dx, dy)
                            let heightLen = hypot(bl.x - tl.x, bl.y - tl.y)
                            // Only measure horizontal baseline rotation when line top edge is wider than its height
                            if edgeLen > heightLen * 1.05 && edgeLen > 8 {
                                let rad = atan2(dy, dx)
                                weightedSin += sin(rad) * edgeLen
                                weightedCos += cos(rad) * edgeLen
                                totalWeight += edgeLen
                            }
                        }

                        if totalWeight > 0 {
                            let avgRad = atan2(weightedSin, weightedCos)
                            let avgDeg = Double(avgRad * 180.0 / .pi)
                            if abs(avgDeg) >= 6.0 && abs(avgDeg) <= 55.0 {
                                // Project all corners onto rotated basis (u along baseline, v perpendicular)
                                let cosA = cos(avgRad)
                                let sinA = sin(avgRad)
                                var minU = CGFloat.greatestFiniteMagnitude
                                var maxU = -CGFloat.greatestFiniteMagnitude
                                var minV = CGFloat.greatestFiniteMagnitude
                                var maxV = -CGFloat.greatestFiniteMagnitude
                                for pt in cornerPixels {
                                    let u = pt.x * cosA + pt.y * sinA
                                    let v = -pt.x * sinA + pt.y * cosA
                                    minU = min(minU, u)
                                    maxU = max(maxU, u)
                                    minV = min(minV, v)
                                    maxV = max(maxV, v)
                                }
                                let obbW = max(12, maxU - minU)
                                let obbH = max(10, maxV - minV)
                                let midU = (minU + maxU) * 0.5
                                let midV = (minV + maxV) * 0.5
                                let centerPxX = midU * cosA - midV * sinA
                                let centerPxY = midU * sinA + midV * cosA
                                let normW = min(0.95, obbW / pxW)
                                let normH = min(0.95, obbH / pxH)
                                let cx = min(max(0, centerPxX / pxW), 1)
                                let cy = min(max(0, centerPxY / pxH), 1)
                                uiRect = CGRect(
                                    x: max(0, cx - normW * 0.5),
                                    y: max(0, cy - normH * 0.5),
                                    width: normW,
                                    height: normH
                                )
                                resolvedAngleDeg = avgDeg
                                isVertical = false
                            }
                        }
                    }

                    let normalizedText = normalizeTranscript(para.transcript, isVertical: isVertical)
                    guard !normalizedText.isEmpty else { continue }
                    let readable = containsReadableLanguage(normalizedText)
                    let punctOnly = !readable && includePunctuationOnly && isMangaPunctuationOnly(normalizedText)
                    guard readable || punctOnly else { continue }
                    lines.append(
                        LineCandidate(
                            text: normalizedText,
                            rect: uiRect,
                            isVertical: isVertical,
                            angleDeg: resolvedAngleDeg,
                            isPunctuationOnly: punctOnly
                        )
                    )
                }
            } else {
                for line in observation.document.text.lines {
                    guard let candidate = line.topCandidates(1).first,
                          candidate.confidence >= 0.25 else { continue }
                    let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { continue }
                    let readable = containsReadableLanguage(trimmed)
                    let punctOnly = !readable && includePunctuationOnly && isMangaPunctuationOnly(trimmed)
                    guard readable || punctOnly else { continue }
                    let b = line.boundingBox
                    let uiRect = CGRect(
                        x: min(max(0, b.origin.x), 1),
                        y: min(max(0, 1.0 - (b.origin.y + b.height)), 1),
                        width: min(max(0.004, b.width), 1),
                        height: min(max(0.004, b.height), 1)
                    )
                    let isVertical = (uiRect.height * pxH) > (uiRect.width * pxW) * 1.25 && trimmed.count >= 2
                    lines.append(LineCandidate(text: trimmed, rect: uiRect, isVertical: isVertical, isPunctuationOnly: punctOnly))
                }
            }
        }
        return lines
    }

    private nonisolated static let mangaPunctuationScalars = CharacterSet(charactersIn: "！？。、…・!?.,—―～〜ー「」『』（）")

    private nonisolated static func isMangaPunctuationOnly(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4 else { return false }
        return trimmed.unicodeScalars.allSatisfy { mangaPunctuationScalars.contains($0) }
    }

    private nonisolated static func recognizeWithLegacyTextRequest(
        cgImage: CGImage,
        orientation: CGImagePropertyOrientation
    ) -> [LineCandidate] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ja-JP", "zh-Hans", "zh-Hant", "en-US", "ko-KR"]
        request.minimumTextHeight = 0.012

        let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }

        let observations = request.results ?? []
        var lines: [LineCandidate] = []
        lines.reserveCapacity(observations.count)
        for obs in observations {
            guard let candidate = obs.topCandidates(1).first,
                  candidate.confidence >= 0.25 else { continue }
            let trimmed = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, containsReadableLanguage(trimmed) else { continue }
            let bb = obs.boundingBox
            let uiRect = CGRect(
                x: min(max(0, bb.minX), 1),
                y: min(max(0, 1.0 - bb.maxY), 1),
                width: min(max(0.004, bb.width), 1),
                height: min(max(0.004, bb.height), 1)
            )
            let isVertical = uiRect.height > uiRect.width * 1.25 && trimmed.count >= 2
            lines.append(LineCandidate(text: trimmed, rect: uiRect, isVertical: isVertical))
        }
        return lines
    }

    private nonisolated static func normalizeTranscript(_ raw: String, isVertical: Bool) -> String {
        let pieces = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = pieces.first else { return "" }
        var out = first
        for next in pieces.dropFirst() {
            if isVertical {
                out.append(next)
            } else {
                let prevIsASCII = out.last?.isASCII ?? false
                let nextIsASCII = next.first?.isASCII ?? false
                if prevIsASCII && nextIsASCII {
                    out.append(" ")
                }
                out.append(next)
            }
        }
        return out
    }

    private nonisolated static func extractBitmap(from image: UIImage) -> (CGImage, CGImagePropertyOrientation)? {
        if let cg = image.cgImage, cg.width > 0, cg.height > 0 {
            return (cg, cgImagePropertyOrientation(from: image.imageOrientation))
        }
        let pixelW = image.size.width * image.scale
        let pixelH = image.size.height * image.scale
        guard pixelW > 2, pixelH > 2, pixelW.isFinite, pixelH.isFinite else { return nil }
        let maxSide: CGFloat = 2400
        let ratio = min(1.0, maxSide / max(pixelW, pixelH))
        let targetW = max(1, (pixelW * ratio).rounded())
        let targetH = max(1, (pixelH * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let rasterized = UIGraphicsImageRenderer(
            size: CGSize(width: targetW, height: targetH),
            format: format
        ).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        }
        guard let cg = rasterized.cgImage else { return nil }
        return (cg, .up)
    }

    private nonisolated static func cgImagePropertyOrientation(from orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private nonisolated static func containsReadableLanguage(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            if scalar.properties.isAlphabetic && !scalar.properties.isEmojiPresentation {
                return true
            }
        }
        return false
    }

    private nonisolated static func cluster(_ lines: [LineCandidate]) -> [TextBlock] {
        let n = lines.count
        var parent = Array(0..<n)

        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }

        func unite(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[ra] = rb }
        }

        for i in 0..<n {
            for j in (i + 1)..<n {
                if shouldMerge(lines[i], lines[j]) {
                    unite(i, j)
                }
            }
        }

        var groups: [Int: [LineCandidate]] = [:]
        for idx in 0..<n {
            groups[find(idx), default: []].append(lines[idx])
        }

        var blocks: [TextBlock] = []
        blocks.reserveCapacity(groups.count)
        let sortedGroups = groups.values.sorted { lhs, rhs in
            let lBox = unionRect(of: lhs)
            let rBox = unionRect(of: rhs)
            if abs(lBox.minY - rBox.minY) > 0.08 {
                return lBox.minY < rBox.minY
            }
            return lBox.maxX > rBox.maxX
        }

        for (idx, group) in sortedGroups.prefix(24).enumerated() {
            let rect = unionRect(of: group)
            let verticalCount = group.filter(\.isVertical).count
            let isVerticalBlock = verticalCount * 2 >= group.count && group.count > 0 && (
                verticalCount > 0 || rect.height > rect.width * 1.45
            )
            let ordered: [LineCandidate]
            if isVerticalBlock {
                // Manga vertical speech bubble reading order: right-to-left columns, top-to-bottom within a column.
                ordered = group.sorted { a, b in
                    let colTol = max(min(a.rect.width, b.rect.width) * 0.75, 0.015)
                    if abs(a.rect.midX - b.rect.midX) > colTol {
                        return a.rect.midX > b.rect.midX
                    }
                    return a.rect.minY < b.rect.minY
                }
            } else {
                // Standard horizontal speech bubble reading order: top-to-bottom rows, left-to-right.
                ordered = group.sorted { a, b in
                    let rowTol = max(min(a.rect.height, b.rect.height) * 0.65, 0.014)
                    if abs(a.rect.midY - b.rect.midY) > rowTol {
                        return a.rect.midY < b.rect.midY
                    }
                    return a.rect.minX < b.rect.minX
                }
            }
            let joined = joinLines(ordered, isVertical: isVerticalBlock)
            guard !joined.isEmpty else { continue }
            blocks.append(
                TextBlock(
                    id: idx,
                    normalizedRect: rect,
                    originalText: joined,
                    isVertical: isVerticalBlock
                )
            )
        }
        return blocks
    }

    private nonisolated static func shouldMerge(_ a: LineCandidate, _ b: LineCandidate) -> Bool {
        let dx = max(0, max(a.rect.minX - b.rect.maxX, b.rect.minX - a.rect.maxX))
        let dy = max(0, max(a.rect.minY - b.rect.maxY, b.rect.minY - a.rect.maxY))
        let unitA = a.isVertical ? a.rect.width : a.rect.height
        let unitB = b.isVertical ? b.rect.width : b.rect.height
        let unit = max(min(unitA, unitB), 0.014)

        if a.isVertical || b.isVertical {
            let yOverlap = min(a.rect.maxY, b.rect.maxY) - max(a.rect.minY, b.rect.minY)
            let xOverlap = min(a.rect.maxX, b.rect.maxX) - max(a.rect.minX, b.rect.minX)
            let adjacentColumns = dx <= unit * 1.55 && (yOverlap > -unit * 0.65 || dy <= unit * 0.75)
            let sameColumnContinuation = xOverlap > 0 && dy <= unit * 1.25
            let union = a.rect.union(b.rect)
            return (adjacentColumns || sameColumnContinuation) && union.width <= 0.42 && union.height <= 0.55
        } else {
            let xOverlap = min(a.rect.maxX, b.rect.maxX) - max(a.rect.minX, b.rect.minX)
            let yOverlap = min(a.rect.maxY, b.rect.maxY) - max(a.rect.minY, b.rect.minY)
            let stackedLines = dy <= unit * 1.35 && (xOverlap > -unit * 0.8 || dx <= unit * 1.1)
            let sameLineSplit = yOverlap > 0 && dx <= unit * 1.35
            let union = a.rect.union(b.rect)
            return (stackedLines || sameLineSplit) && union.width <= 0.68 && union.height <= 0.42
        }
    }

    private nonisolated static func unionRect(of lines: [LineCandidate]) -> CGRect {
        guard var rect = lines.first?.rect else { return .zero }
        for line in lines.dropFirst() {
            rect = rect.union(line.rect)
        }
        return rect
    }

    private nonisolated static func joinLines(_ lines: [LineCandidate], isVertical: Bool) -> String {
        guard let first = lines.first else { return "" }
        var out = first.text
        for line in lines.dropFirst() {
            let next = line.text
            guard !next.isEmpty else { continue }
            if isVertical {
                out.append(next)
            } else {
                let prevIsASCII = out.last?.isASCII ?? false
                let nextIsASCII = next.first?.isASCII ?? false
                if prevIsASCII && nextIsASCII {
                    out.append(" ")
                }
                out.append(next)
            }
        }
        return out
    }
}
