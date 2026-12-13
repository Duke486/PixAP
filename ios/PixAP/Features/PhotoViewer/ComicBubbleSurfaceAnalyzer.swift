import PixAPCore
import UIKit

// MARK: - Local Bubble Surface Analyzer & Color Palette Helpers

struct ComicRGBColor: Sendable {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    var uiColor: UIColor {
        UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    var luminance: CGFloat {
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    var chroma: CGFloat {
        max(r, max(g, b)) - min(r, min(g, b))
    }

    var wcagLuminance: CGFloat {
        func linear(_ c: CGFloat) -> CGFloat {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrastRatio(with other: ComicRGBColor) -> CGFloat {
        let l1 = max(wcagLuminance, other.wcagLuminance)
        let l2 = min(wcagLuminance, other.wcagLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

enum ComicBubbleSurfaceStyle: Sendable {
    case solidBubble(fillTop: ComicRGBColor, fillBottom: ComicRGBColor, text: ComicRGBColor, isCaption: Bool, alpha: CGFloat)
    case strokedOverArt(scrim: ComicRGBColor, text: ComicRGBColor, stroke: ComicRGBColor)

    var backgroundLuminance: CGFloat {
        switch self {
        case .solidBubble(let top, let bottom, _, _, _):
            return (top.luminance + bottom.luminance) * 0.5
        case .strokedOverArt(let scrim, _, _):
            return scrim.luminance
        }
    }
}

struct ComicRenderedBlock: Sendable {
    let block: ImageTranslationBlock
    let style: ComicBubbleSurfaceStyle
}

enum ComicBubbleSurfaceAnalyzer {
    /// Samples perimeter pixels around each text box from an upright downscaled RGBA bitmap
    /// using trimmed percentile spread (immune to speech-bubble outline strokes) to distinguish
    /// solid speech bubbles (`alpha = 1.0` zero-ghosting erasure) from complex artwork (stroked text),
    /// and locally sweeps inside uniform vertical bubble cavities to catch stray dropped 1-2 char columns.
    nonisolated static func analyze(
        blocks: [ImageTranslationBlock],
        in image: UIImage
    ) -> [ComicRenderedBlock] {
        guard !blocks.isEmpty else { return [] }
        let bitmap = makeUprightRGBA(from: image, maxSide: 640)
        var rendered: [ComicRenderedBlock] = []
        rendered.reserveCapacity(blocks.count)
        for (idx, block) in blocks.enumerated() {
            let otherBlocks = blocks.enumerated().compactMap { $0.offset == idx ? nil : $0.element }
            let style = classifyStyle(for: block, otherBlocks: otherBlocks, bitmap: bitmap)
            var adjustedBlock = block
            if let bitmap,
               case .solidBubble(let fillTop, let fillBottom, _, false, _) = style,
               block.direction == .vertical,
               abs(block.angleDeg) < 6.0 {
                let fill = ComicRGBColor(
                    r: (fillTop.r + fillBottom.r) * 0.5,
                    g: (fillTop.g + fillBottom.g) * 0.5,
                    b: (fillTop.b + fillBottom.b) * 0.5
                )
                let otherRects = otherBlocks.map(\.normalizedRect)
                let sweptRect = expandVerticalSolidBubbleForStrayInk(
                    rect: block.normalizedRect,
                    fill: fill,
                    bitmap: bitmap,
                    otherRects: otherRects
                )
                if sweptRect != block.normalizedRect {
                    adjustedBlock = ImageTranslationBlock(
                        id: block.id,
                        normalizedRect: sweptRect,
                        translatedText: block.translatedText,
                        originalText: block.originalText,
                        direction: block.direction,
                        kind: block.kind,
                        scale: block.scale,
                        angleDeg: block.angleDeg
                    )
                }
            }
            rendered.append(ComicRenderedBlock(block: adjustedBlock, style: style))
        }
        return rendered
    }

    private struct RGBABitmap {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func sample(normX: CGFloat, normY: CGFloat) -> ComicRGBColor {
            let x = min(max(0, Int((normX * CGFloat(width - 1)).rounded())), width - 1)
            let y = min(max(0, Int((normY * CGFloat(height - 1)).rounded())), height - 1)
            return samplePixel(x: x, y: y)
        }

        func samplePixel(x: Int, y: Int) -> ComicRGBColor {
            let cx = min(max(0, x), width - 1)
            let cy = min(max(0, y), height - 1)
            let offset = (cy * width + cx) * 4
            return ComicRGBColor(
                r: CGFloat(pixels[offset]) / 255.0,
                g: CGFloat(pixels[offset + 1]) / 255.0,
                b: CGFloat(pixels[offset + 2]) / 255.0
            )
        }
    }

    private nonisolated static func colorDistance(_ a: ComicRGBColor, _ b: ComicRGBColor) -> CGFloat {
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return sqrt((dr * dr + dg * dg + db * db) / 3.0)
    }

    /// Scans slightly left/right inside a uniform vertical speech bubble cavity to absorb dropped
    /// 1-2 character trailing columns (especially top-aligned lone `！`, `？`, `。`, `！？`) while
    /// stopping safely before any continuous bubble outline wall or neighboring translated block.
    private nonisolated static func expandVerticalSolidBubbleForStrayInk(
        rect: CGRect,
        fill: ComicRGBColor,
        bitmap: RGBABitmap,
        otherRects: [CGRect]
    ) -> CGRect {
        let w = CGFloat(bitmap.width)
        let h = CGFloat(bitmap.height)
        // Start at 3% from top (not 14%!) because trailing Japanese vertical punctuation (`！`/`？`/`。`) always sits at the top of the leftmost column.
        let yStart = min(max(0, Int((rect.minY + rect.height * 0.03) * h)), bitmap.height - 1)
        let yEnd = min(max(yStart + 1, Int((rect.maxY - rect.height * 0.06) * h)), bitmap.height - 1)
        let spanY = max(1, yEnd - yStart)
        let upperEnd = min(yEnd, yStart + max(4, Int(CGFloat(spanY) * 0.36)))
        let maxScanPx = max(8, Int(min(0.085, max(0.045, rect.width * 0.65)) * w))

        func inkRatios(atPixelX px: Int) -> (full: CGFloat, upper: CGFloat, topClear: Bool) {
            let strideY = max(1, spanY / 32)
            var fullInk = 0
            var fullTotal = 0
            var upperInk = 0
            var upperTotal = 0
            var y = yStart
            while y <= yEnd {
                let isInk = colorDistance(bitmap.samplePixel(x: px, y: y), fill) > 0.20
                if isInk { fullInk += 1 }
                fullTotal += 1
                if y <= upperEnd {
                    if isInk { upperInk += 1 }
                    upperTotal += 1
                }
                y += strideY
            }
            // Verify the ceiling just above the column is still bubble interior fill (so a curved oval/spiky border never mimics stray ink).
            let ceilY = max(0, yStart - 2)
            let topClear = colorDistance(bitmap.samplePixel(x: px, y: ceilY), fill) <= 0.22
            return (
                CGFloat(fullInk) / CGFloat(max(1, fullTotal)),
                CGFloat(upperInk) / CGFloat(max(1, upperTotal)),
                topClear
            )
        }

        func sweep(from startX: Int, step: Int) -> Int {
            var cur = startX
            var lastStrayInkX: Int?
            var cleanAfterInk = 0
            for _ in 0..<maxScanPx {
                cur += step
                if cur <= 1 || cur >= bitmap.width - 2 { break }
                let normX = CGFloat(cur) / w
                let hitsOther = otherRects.contains { other in
                    other.minY < rect.maxY && other.maxY > rect.minY
                        && normX >= other.minX - 0.008 && normX <= other.maxX + 0.008
                }
                if hitsOther { break }
                let stats = inkRatios(atPixelX: cur)
                // Continuous bubble border wall (> 58% non-fill across band): stop immediately!
                if stats.full > 0.58 { break }
                let foundStray = stats.full >= 0.035 || (stats.topClear && stats.upper >= 0.075 && stats.upper < 0.55)
                if foundStray {
                    lastStrayInkX = cur
                    cleanAfterInk = 0
                } else if lastStrayInkX != nil {
                    cleanAfterInk += 1
                    if cleanAfterInk >= 4 { break }
                }
            }
            if let strayX = lastStrayInkX, cleanAfterInk >= 2 {
                return strayX + step * 3
            }
            return startX
        }

        let startLeftPx = Int((rect.minX * w).rounded())
        let startRightPx = Int((rect.maxX * w).rounded())
        let newLeftPx = min(startLeftPx, sweep(from: startLeftPx, step: -1))
        let newRightPx = max(startRightPx, sweep(from: startRightPx, step: 1))
        let nx1 = max(0, CGFloat(newLeftPx) / w)
        let nx2 = min(1, CGFloat(newRightPx) / w)
        return CGRect(x: nx1, y: rect.minY, width: max(rect.width, nx2 - nx1), height: rect.height)
    }

    private nonisolated static func makeUprightRGBA(from image: UIImage, maxSide: CGFloat) -> RGBABitmap? {
        let size = image.size
        guard size.width > 1, size.height > 1 else { return nil }
        let scale = min(1.0, maxSide / max(size.width, size.height))
        let w = max(16, Int((size.width * scale).rounded()))
        let h = max(16, Int((size.height * scale).rounded()))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let upright = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: w, height: h))
            image.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        guard let cg = upright.cgImage else { return nil }
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: w * 4,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? RGBABitmap(width: w, height: h, pixels: bytes) : nil
    }

    private nonisolated static func medianColor(of colors: [ComicRGBColor]) -> ComicRGBColor {
        guard !colors.isEmpty else { return ComicRGBColor(r: 0.99, g: 0.99, b: 0.99) }
        let sr = colors.map(\.r).sorted()
        let sg = colors.map(\.g).sorted()
        let sb = colors.map(\.b).sorted()
        let m = colors.count / 2
        return ComicRGBColor(r: sr[m], g: sg[m], b: sb[m])
    }

    private nonisolated static func dominantInteriorBackground(from interior: [ComicRGBColor]) -> (color: ComicRGBColor, coverage: CGFloat)? {
        guard interior.count >= 12 else { return nil }
        var buckets: [Int: [ComicRGBColor]] = [:]
        for px in interior {
            let key = (Int((px.r * 7).rounded()) << 8) | (Int((px.g * 7).rounded()) << 4) | Int((px.b * 7).rounded())
            buckets[key, default: []].append(px)
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }), !best.isEmpty else { return nil }
        let seed = medianColor(of: best)
        let cluster = interior.filter { colorDistance($0, seed) <= 0.16 }
        guard !cluster.isEmpty else { return nil }
        return (medianColor(of: cluster), CGFloat(cluster.count) / CGFloat(interior.count))
    }

    private nonisolated static func sampleOriginalInkColor(
        interior: [ComicRGBColor],
        background: ComicRGBColor,
        isSolidSurface: Bool
    ) -> ComicRGBColor? {
        let darkInk = ComicRGBColor(r: 0.07, g: 0.07, b: 0.08)
        let lightInk = ComicRGBColor(r: 0.98, g: 0.98, b: 0.99)

        if isSolidSurface {
            let candidates = interior
                .map { (px: $0, dist: colorDistance($0, background)) }
                .filter { $0.dist >= 0.16 }
                .sorted { $0.dist > $1.dist }
            guard candidates.count >= 4 else { return nil }
            let coreCount = max(3, Int(Double(candidates.count) * 0.45))
            let core = candidates.prefix(coreCount).map(\.px)
            let rawInk = medianColor(of: core)

            // Neutral grayscale text: preserve polarity (e.g. white text on pastel pink or dark navy pill) and snap cleanly.
            if rawInk.chroma < 0.10 {
                if rawInk.luminance > background.luminance + 0.15 {
                    return lightInk
                }
                if background.luminance > rawInk.luminance + 0.15 {
                    return darkInk
                }
                return nil
            }
            // Vivid chromatic text (crimson red, neon cyan, hot pink, gold, lime, dark brown): preserve original color when legible!
            if rawInk.contrastRatio(with: background) >= 2.2 || colorDistance(rawInk, background) >= 0.34 {
                return rawInk
            }
            return nil
        } else {
            // Over complex artwork (posters / SFX): preserve vivid chromatic lettering (e.g. yellow festival title, red/orange SFX) with automatic contrasting stroke!
            let vivid = interior
                .filter { $0.chroma >= 0.22 && colorDistance($0, background) >= 0.18 }
                .sorted { $0.chroma > $1.chroma }
            guard vivid.count >= 5 else { return nil }
            let topCore = vivid.prefix(max(4, vivid.count / 2))
            return medianColor(of: Array(topCore))
        }
    }

    private nonisolated static func classifyStyle(
        for block: ImageTranslationBlock,
        otherBlocks: [ImageTranslationBlock],
        bitmap: RGBABitmap?
    ) -> ComicBubbleSurfaceStyle {
        let fallbackWhite = ComicRGBColor(r: 0.99, g: 0.99, b: 0.99)
        let darkInk = ComicRGBColor(r: 0.07, g: 0.07, b: 0.08)
        let lightInk = ComicRGBColor(r: 0.98, g: 0.98, b: 0.99)

        guard let bitmap else {
            return .solidBubble(fillTop: fallbackWhite, fillBottom: fallbackWhite, text: darkInk, isCaption: block.kind == .caption, alpha: 1.0)
        }

        let r = block.normalizedRect
        let isThinBadge = block.kind == .caption && r.height < 0.055 && r.width < 0.45
        let padX = isThinBadge ? max(0.002, min(0.006, r.width * 0.02)) : max(0.004, min(0.015, r.width * 0.05))
        let padY = isThinBadge ? max(0.001, min(0.004, r.height * 0.04)) : max(0.004, min(0.015, r.height * 0.05))
        let outer = CGRect(
            x: max(0.002, r.minX - padX),
            y: max(0.002, r.minY - padY),
            width: min(0.996 - max(0.002, r.minX - padX), r.width + padX * 2),
            height: min(0.996 - max(0.002, r.minY - padY), r.height + padY * 2)
        )

        let bmpW = CGFloat(bitmap.width)
        let bmpH = CGFloat(bitmap.height)
        let isTilted = abs(block.angleDeg) >= 6.0
        let rad = CGFloat(block.angleDeg * .pi / 180.0)
        let cosA = cos(rad)
        let sinA = sin(rad)
        let cxPx = r.midX * bmpW
        let cyPx = r.midY * bmpH

        func sampleAtBoxCoord(normX: CGFloat, normY: CGFloat) -> ComicRGBColor {
            guard isTilted else {
                return bitmap.sample(normX: normX, normY: normY)
            }
            let lx = (normX - r.midX) * bmpW
            let ly = (normY - r.midY) * bmpH
            let gx = cxPx + lx * cosA - ly * sinA
            let gy = cyPx + lx * sinA + ly * cosA
            return bitmap.samplePixel(x: Int(gx.rounded()), y: Int(gy.rounded()))
        }

        var topSamples: [ComicRGBColor] = []
        var botSamples: [ComicRGBColor] = []
        var samples: [ComicRGBColor] = []
        samples.reserveCapacity(64)
        for i in 0..<10 {
            let t = (CGFloat(i) + 0.5) / 10.0
            let tp = sampleAtBoxCoord(normX: outer.minX + outer.width * t, normY: outer.minY)
            let bp = sampleAtBoxCoord(normX: outer.minX + outer.width * t, normY: outer.maxY)
            topSamples.append(tp)
            botSamples.append(bp)
            samples.append(tp)
            samples.append(bp)
            samples.append(sampleAtBoxCoord(normX: outer.minX, normY: outer.minY + outer.height * t))
            samples.append(sampleAtBoxCoord(normX: outer.maxX, normY: outer.minY + outer.height * t))
        }
        for i in 0..<6 {
            let t = (CGFloat(i) + 0.5) / 6.0
            samples.append(sampleAtBoxCoord(normX: r.minX + r.width * t, normY: r.minY))
            samples.append(sampleAtBoxCoord(normX: r.minX + r.width * t, normY: r.maxY))
            samples.append(sampleAtBoxCoord(normX: r.minX, normY: r.minY + r.height * t))
            samples.append(sampleAtBoxCoord(normX: r.maxX, normY: r.minY + r.height * t))
        }

        // Dense rotated interior grid (10x8 = 80 samples) for true primary ink & thin-badge background extraction.
        var interior: [ComicRGBColor] = []
        interior.reserveCapacity(80)
        for iy in 0..<8 {
            let ty = (CGFloat(iy) + 0.5) / 8.0
            let ny = r.minY + r.height * ty
            for ix in 0..<10 {
                let tx = (CGFloat(ix) + 0.5) / 10.0
                interior.append(sampleAtBoxCoord(normX: r.minX + r.width * tx, normY: ny))
            }
        }

        var median = medianColor(of: samples)
        if isThinBadge, let dom = dominantInteriorBackground(from: interior), dom.coverage >= 0.42 {
            // Thin pill badges (e.g. dark stat pill on cream page) lock directly onto their true interior fill!
            median = dom.color
        }

        let dists = samples.map { colorDistance($0, median) }.sorted()
        let p55 = dists[min(dists.count - 1, Int(Double(dists.count) * 0.55))]
        let p70 = dists[min(dists.count - 1, Int(Double(dists.count) * 0.70))]
        let badgeInteriorUniform = isThinBadge && (dominantInteriorBackground(from: interior)?.coverage ?? 0) >= 0.45

        // Floating manga SFX (`kind == .sfx`) ALWAYS uses soft stroked rendering so it never paints a hard opaque white box over artwork or speech bubble borders.
        let isUniformBubble = (block.kind == .bubble && p55 < 0.16)
            || (block.kind == .caption && (p70 < 0.21 || badgeInteriorUniform))

        if isUniformBubble {
            func snapFill(_ c: ComicRGBColor) -> ComicRGBColor {
                if c.luminance > 0.91 && c.chroma < 0.07 {
                    return ComicRGBColor(r: min(1.0, c.r + 0.02), g: min(1.0, c.g + 0.02), b: min(1.0, c.b + 0.02))
                } else if c.luminance < 0.14 && c.chroma < 0.07 {
                    return ComicRGBColor(r: max(0.03, c.r), g: max(0.03, c.g), b: max(0.03, c.b))
                }
                return c
            }

            let baseFill = snapFill(median)
            var fillTop = baseFill
            var fillBottom = baseFill
            if !isThinBadge {
                let tMed = medianColor(of: topSamples)
                let bMed = medianColor(of: botSamples)
                let tDists = topSamples.map { colorDistance($0, tMed) }.sorted()
                let bDists = botSamples.map { colorDistance($0, bMed) }.sorted()
                let tP60 = tDists[min(tDists.count - 1, Int(Double(tDists.count) * 0.60))]
                let bP60 = bDists[min(bDists.count - 1, Int(Double(bDists.count) * 0.60))]
                let edgeDiff = colorDistance(tMed, bMed)
                if edgeDiff > 0.025 && edgeDiff < 0.26 && tP60 < 0.10 && bP60 < 0.10 {
                    fillTop = snapFill(tMed)
                    fillBottom = snapFill(bMed)
                }
            }

            let sampledInk = sampleOriginalInkColor(interior: interior, background: baseFill, isSolidSurface: true)
            let textColor = sampledInk ?? (baseFill.luminance > 0.50 ? darkInk : lightInk)
            return .solidBubble(
                fillTop: fillTop,
                fillBottom: fillBottom,
                text: textColor,
                isCaption: block.kind == .caption,
                alpha: 1.0
            )
        } else {
            if let vividInk = sampleOriginalInkColor(interior: interior, background: median, isSolidSurface: false) {
                let strokeColor = vividInk.luminance >= 0.42
                    ? ComicRGBColor(r: 0.05, g: 0.07, b: 0.16)
                    : lightInk
                return .strokedOverArt(scrim: median, text: vividInk, stroke: strokeColor)
            }
            let isBrightArt = median.luminance >= 0.58
            let textColor = isBrightArt ? darkInk : lightInk
            let strokeColor = isBrightArt ? lightInk : ComicRGBColor(r: 0.05, g: 0.05, b: 0.07)
            return .strokedOverArt(scrim: median, text: textColor, stroke: strokeColor)
        }
    }
}
