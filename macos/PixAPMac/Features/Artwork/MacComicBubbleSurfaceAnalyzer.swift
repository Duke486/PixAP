import AppKit
import CoreGraphics
import PixAPCore

// MARK: - Native macOS Bubble Surface Analyzer & Color Palette Helpers

struct MacComicRGBColor: Equatable, Sendable {
    let r: CGFloat
    let g: CGFloat
    let b: CGFloat

    var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0) }
    var cgColor: CGColor { nsColor.cgColor }
    var luminance: CGFloat { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    var chroma: CGFloat { max(r, max(g, b)) - min(r, min(g, b)) }

    var wcagLuminance: CGFloat {
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    func contrastRatio(with other: MacComicRGBColor) -> CGFloat {
        let l1 = max(wcagLuminance, other.wcagLuminance)
        let l2 = min(wcagLuminance, other.wcagLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

enum MacComicBubbleSurfaceStyle: Equatable, Sendable {
    case solidBubble(fillTop: MacComicRGBColor, fillBottom: MacComicRGBColor, text: MacComicRGBColor, isCaption: Bool, alpha: CGFloat)
    case strokedOverArt(scrim: MacComicRGBColor, text: MacComicRGBColor, stroke: MacComicRGBColor)

    var backgroundLuminance: CGFloat {
        switch self {
        case .solidBubble(let top, let bottom, _, _, _): return (top.luminance + bottom.luminance) * 0.5
        case .strokedOverArt(let scrim, _, _): return scrim.luminance
        }
    }
}

struct MacComicRenderedBlock: Equatable, Sendable {
    let block: ImageTranslationBlock
    let style: MacComicBubbleSurfaceStyle
}

enum MacComicBubbleSurfaceAnalyzer {
    /// Samples perimeter & interior pixels around each text box from an upright downscaled RGBA bitmap
    /// using trimmed percentile spread (immune to speech-bubble outline strokes) to distinguish
    /// solid speech bubbles (`alpha = 1.0` zero-ghosting erasure) from complex artwork (stroked text),
    /// and locally sweeps inside uniform vertical bubble cavities to catch stray dropped 1-2 char columns.
    nonisolated static func analyze(blocks: [ImageTranslationBlock], in cgImage: CGImage) -> [MacComicRenderedBlock] {
        guard !blocks.isEmpty else { return [] }
        let bitmap = makeUprightRGBA(from: cgImage, maxSide: 640)
        var rendered: [MacComicRenderedBlock] = []
        rendered.reserveCapacity(blocks.count)
        for (idx, block) in blocks.enumerated() {
            let otherBlocks = blocks.enumerated().compactMap { $0.offset == idx ? nil : $0.element }
            let style = classifyStyle(for: block, otherBlocks: otherBlocks, bitmap: bitmap)
            var adjustedBlock = block
            if let bitmap,
               case .solidBubble(let fillTop, let fillBottom, _, false, _) = style,
               block.direction == .vertical,
               abs(block.angleDeg) < 6.0 {
                let fill = MacComicRGBColor(
                    r: (fillTop.r + fillBottom.r) * 0.5,
                    g: (fillTop.g + fillBottom.g) * 0.5,
                    b: (fillTop.b + fillBottom.b) * 0.5
                )
                let sweptRect = expandVerticalSolidBubbleForStrayInk(
                    rect: block.normalizedRect, fill: fill, bitmap: bitmap, otherRects: otherBlocks.map(\.normalizedRect)
                )
                if sweptRect != block.normalizedRect {
                    adjustedBlock = ImageTranslationBlock(
                        id: block.id, normalizedRect: sweptRect, translatedText: block.translatedText,
                        originalText: block.originalText, direction: block.direction,
                        kind: block.kind, scale: block.scale, angleDeg: block.angleDeg
                    )
                }
            }
            rendered.append(MacComicRenderedBlock(block: adjustedBlock, style: style))
        }
        return rendered
    }

    private struct RGBABitmap {
        let width: Int
        let height: Int
        let pixels: [UInt8]

        func sample(normX: CGFloat, normY: CGFloat) -> MacComicRGBColor {
            let x = min(max(0, Int((normX * CGFloat(width - 1)).rounded())), width - 1)
            let y = min(max(0, Int((normY * CGFloat(height - 1)).rounded())), height - 1)
            return samplePixel(x: x, y: y)
        }

        func samplePixel(x: Int, y: Int) -> MacComicRGBColor {
            let cx = min(max(0, x), width - 1)
            let cy = min(max(0, y), height - 1)
            let offset = (cy * width + cx) * 4
            return MacComicRGBColor(
                r: CGFloat(pixels[offset]) / 255.0,
                g: CGFloat(pixels[offset + 1]) / 255.0,
                b: CGFloat(pixels[offset + 2]) / 255.0
            )
        }
    }

    private nonisolated static func colorDistance(_ a: MacComicRGBColor, _ b: MacComicRGBColor) -> CGFloat {
        let dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b
        return sqrt((dr * dr + dg * dg + db * db) / 3.0)
    }

    /// Scans slightly left/right inside a uniform vertical speech bubble cavity to absorb dropped
    /// 1-2 character trailing columns (especially top-aligned lone `！`, `？`, `。`, `！？`) while
    /// stopping safely before any continuous bubble outline wall or neighboring translated block.
    private nonisolated static func expandVerticalSolidBubbleForStrayInk(
        rect: CGRect, fill: MacComicRGBColor, bitmap: RGBABitmap, otherRects: [CGRect]
    ) -> CGRect {
        let w = CGFloat(bitmap.width), h = CGFloat(bitmap.height)
        // Start at 3% from top because trailing Japanese vertical punctuation (`！`/`？`/`。`) sits at the top of the leftmost column.
        let yStart = min(max(0, Int((rect.minY + rect.height * 0.03) * h)), bitmap.height - 1)
        let yEnd = min(max(yStart + 1, Int((rect.maxY - rect.height * 0.06) * h)), bitmap.height - 1)
        let spanY = max(1, yEnd - yStart)
        let upperEnd = min(yEnd, yStart + max(4, Int(CGFloat(spanY) * 0.36)))
        let maxScanPx = max(8, Int(min(0.085, max(0.045, rect.width * 0.65)) * w))

        func inkRatios(atPixelX px: Int) -> (full: CGFloat, upper: CGFloat, topClear: Bool) {
            let strideY = max(1, spanY / 32)
            var fullInk = 0, fullTotal = 0, upperInk = 0, upperTotal = 0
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
            let ceilY = max(0, yStart - 2)
            let topClear = colorDistance(bitmap.samplePixel(x: px, y: ceilY), fill) <= 0.22
            return (CGFloat(fullInk) / CGFloat(max(1, fullTotal)), CGFloat(upperInk) / CGFloat(max(1, upperTotal)), topClear)
        }

        func sweep(from startX: Int, step: Int) -> Int {
            var cur = startX, lastStrayInkX: Int?, cleanAfterInk = 0
            for _ in 0..<maxScanPx {
                cur += step
                if cur <= 1 || cur >= bitmap.width - 2 { break }
                let normX = CGFloat(cur) / w
                let hitsOther = otherRects.contains {
                    $0.minY < rect.maxY && $0.maxY > rect.minY && normX >= $0.minX - 0.008 && normX <= $0.maxX + 0.008
                }
                if hitsOther { break }
                let stats = inkRatios(atPixelX: cur)
                if stats.full > 0.58 { break } // Continuous bubble border wall
                let foundStray = stats.full >= 0.035 || (stats.topClear && stats.upper >= 0.075 && stats.upper < 0.55)
                if foundStray {
                    lastStrayInkX = cur; cleanAfterInk = 0
                } else if lastStrayInkX != nil {
                    cleanAfterInk += 1
                    if cleanAfterInk >= 4 { break }
                }
            }
            return (lastStrayInkX != nil && cleanAfterInk >= 2) ? (lastStrayInkX! + step * 3) : startX
        }

        let startLeftPx = Int((rect.minX * w).rounded()), startRightPx = Int((rect.maxX * w).rounded())
        let newLeftPx = min(startLeftPx, sweep(from: startLeftPx, step: -1))
        let newRightPx = max(startRightPx, sweep(from: startRightPx, step: 1))
        let nx1 = max(0, CGFloat(newLeftPx) / w), nx2 = min(1, CGFloat(newRightPx) / w)
        return CGRect(x: nx1, y: rect.minY, width: max(rect.width, nx2 - nx1), height: rect.height)
    }

    private nonisolated static func makeUprightRGBA(from cgImage: CGImage, maxSide: CGFloat) -> RGBABitmap? {
        let srcW = CGFloat(cgImage.width), srcH = CGFloat(cgImage.height)
        guard srcW > 1, srcH > 1 else { return nil }
        let scale = min(1.0, maxSide / max(srcW, srcH))
        let w = max(16, Int((srcW * scale).rounded())), h = max(16, Int((srcH * scale).rounded()))
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
                return false
            }
            let rect = CGRect(x: 0, y: 0, width: w, height: h)
            ctx.setFillColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
            ctx.fill(rect)
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: rect)
            return true
        }
        return drawn ? RGBABitmap(width: w, height: h, pixels: bytes) : nil
    }

    private nonisolated static func medianColor(of colors: [MacComicRGBColor]) -> MacComicRGBColor {
        guard !colors.isEmpty else { return MacComicRGBColor(r: 0.99, g: 0.99, b: 0.99) }
        let sr = colors.map(\.r).sorted(), sg = colors.map(\.g).sorted(), sb = colors.map(\.b).sorted()
        let m = colors.count / 2
        return MacComicRGBColor(r: sr[m], g: sg[m], b: sb[m])
    }

    private nonisolated static func dominantInteriorBackground(from interior: [MacComicRGBColor]) -> (color: MacComicRGBColor, coverage: CGFloat)? {
        guard interior.count >= 12 else { return nil }
        var buckets: [Int: [MacComicRGBColor]] = [:]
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
        interior: [MacComicRGBColor], background: MacComicRGBColor, isSolidSurface: Bool
    ) -> MacComicRGBColor? {
        let darkInk = MacComicRGBColor(r: 0.07, g: 0.07, b: 0.08)
        let lightInk = MacComicRGBColor(r: 0.98, g: 0.98, b: 0.99)

        if isSolidSurface {
            let candidates = interior.map { (px: $0, dist: colorDistance($0, background)) }
                .filter { $0.dist >= 0.16 }.sorted { $0.dist > $1.dist }
            guard candidates.count >= 4 else { return nil }
            let rawInk = medianColor(of: candidates.prefix(max(3, Int(Double(candidates.count) * 0.45))).map(\.px))
            // Neutral grayscale text: preserve polarity (e.g. white on pastel pink or dark navy pill) and snap cleanly.
            if rawInk.chroma < 0.10 {
                if rawInk.luminance > background.luminance + 0.15 { return lightInk }
                if background.luminance > rawInk.luminance + 0.15 { return darkInk }
                return nil
            }
            // Vivid chromatic text: preserve original ink color when WCAG contrast or RGB distance is legible.
            return (rawInk.contrastRatio(with: background) >= 2.2 || colorDistance(rawInk, background) >= 0.34) ? rawInk : nil
        } else {
            let vivid = interior.filter { $0.chroma >= 0.22 && colorDistance($0, background) >= 0.18 }
                .sorted { $0.chroma > $1.chroma }
            guard vivid.count >= 5 else { return nil }
            return medianColor(of: Array(vivid.prefix(max(4, vivid.count / 2))))
        }
    }

    private nonisolated static func classifyStyle(
        for block: ImageTranslationBlock, otherBlocks: [ImageTranslationBlock], bitmap: RGBABitmap?
    ) -> MacComicBubbleSurfaceStyle {
        let fallbackWhite = MacComicRGBColor(r: 0.99, g: 0.99, b: 0.99)
        let darkInk = MacComicRGBColor(r: 0.07, g: 0.07, b: 0.08)
        let lightInk = MacComicRGBColor(r: 0.98, g: 0.98, b: 0.99)

        guard let bitmap else {
            return .solidBubble(fillTop: fallbackWhite, fillBottom: fallbackWhite, text: darkInk, isCaption: block.kind == .caption, alpha: 1.0)
        }

        let r = block.normalizedRect
        let isThinBadge = block.kind == .caption && r.height < 0.055 && r.width < 0.45
        let padX = isThinBadge ? max(0.002, min(0.006, r.width * 0.02)) : max(0.004, min(0.015, r.width * 0.05))
        let padY = isThinBadge ? max(0.001, min(0.004, r.height * 0.04)) : max(0.004, min(0.015, r.height * 0.05))
        let ox = max(0.002, r.minX - padX), oy = max(0.002, r.minY - padY)
        let outer = CGRect(x: ox, y: oy, width: min(0.996 - ox, r.width + padX * 2), height: min(0.996 - oy, r.height + padY * 2))

        let bmpW = CGFloat(bitmap.width), bmpH = CGFloat(bitmap.height)
        let isTilted = abs(block.angleDeg) >= 6.0
        let rad = CGFloat(block.angleDeg * .pi / 180.0), cosA = cos(rad), sinA = sin(rad)
        let cxPx = r.midX * bmpW, cyPx = r.midY * bmpH

        func sampleAtBoxCoord(normX: CGFloat, normY: CGFloat) -> MacComicRGBColor {
            guard isTilted else { return bitmap.sample(normX: normX, normY: normY) }
            let lx = (normX - r.midX) * bmpW, ly = (normY - r.midY) * bmpH
            return bitmap.samplePixel(x: Int((cxPx + lx * cosA - ly * sinA).rounded()), y: Int((cyPx + lx * sinA + ly * cosA).rounded()))
        }

        var topSamples: [MacComicRGBColor] = [], botSamples: [MacComicRGBColor] = [], samples: [MacComicRGBColor] = []
        samples.reserveCapacity(64)
        for i in 0..<10 {
            let t = (CGFloat(i) + 0.5) / 10.0
            let tp = sampleAtBoxCoord(normX: outer.minX + outer.width * t, normY: outer.minY)
            let bp = sampleAtBoxCoord(normX: outer.minX + outer.width * t, normY: outer.maxY)
            topSamples.append(tp); botSamples.append(bp)
            samples.append(contentsOf: [
                tp, bp,
                sampleAtBoxCoord(normX: outer.minX, normY: outer.minY + outer.height * t),
                sampleAtBoxCoord(normX: outer.maxX, normY: outer.minY + outer.height * t),
            ])
        }
        for i in 0..<6 {
            let t = (CGFloat(i) + 0.5) / 6.0
            samples.append(contentsOf: [
                sampleAtBoxCoord(normX: r.minX + r.width * t, normY: r.minY),
                sampleAtBoxCoord(normX: r.minX + r.width * t, normY: r.maxY),
                sampleAtBoxCoord(normX: r.minX, normY: r.minY + r.height * t),
                sampleAtBoxCoord(normX: r.maxX, normY: r.minY + r.height * t),
            ])
        }

        // Dense rotated interior grid (10x8 = 80 samples) for true primary ink & thin-badge background extraction.
        var interior: [MacComicRGBColor] = []
        interior.reserveCapacity(80)
        for iy in 0..<8 {
            let ny = r.minY + r.height * ((CGFloat(iy) + 0.5) / 8.0)
            for ix in 0..<10 {
                interior.append(sampleAtBoxCoord(normX: r.minX + r.width * ((CGFloat(ix) + 0.5) / 10.0), normY: ny))
            }
        }

        var median = medianColor(of: samples)
        let domInterior = isThinBadge ? dominantInteriorBackground(from: interior) : nil
        if let dom = domInterior, dom.coverage >= 0.42 { median = dom.color }

        let dists = samples.map { colorDistance($0, median) }.sorted()
        let p55 = dists[min(dists.count - 1, Int(Double(dists.count) * 0.55))]
        let p70 = dists[min(dists.count - 1, Int(Double(dists.count) * 0.70))]
        let badgeInteriorUniform = isThinBadge && (domInterior?.coverage ?? 0) >= 0.45

        // Floating manga SFX (`kind == .sfx`) ALWAYS uses soft stroked rendering over artwork.
        let isUniformBubble = (block.kind == .bubble && p55 < 0.16)
            || (block.kind == .caption && (p70 < 0.21 || badgeInteriorUniform))

        if isUniformBubble {
            func snapFill(_ c: MacComicRGBColor) -> MacComicRGBColor {
                if c.luminance > 0.91 && c.chroma < 0.07 {
                    return MacComicRGBColor(r: min(1.0, c.r + 0.02), g: min(1.0, c.g + 0.02), b: min(1.0, c.b + 0.02))
                } else if c.luminance < 0.14 && c.chroma < 0.07 {
                    return MacComicRGBColor(r: max(0.03, c.r), g: max(0.03, c.g), b: max(0.03, c.b))
                }
                return c
            }

            let baseFill = snapFill(median)
            var fillTop = baseFill, fillBottom = baseFill
            if !isThinBadge {
                let tMed = medianColor(of: topSamples), bMed = medianColor(of: botSamples)
                let tDists = topSamples.map { colorDistance($0, tMed) }.sorted()
                let bDists = botSamples.map { colorDistance($0, bMed) }.sorted()
                let tP60 = tDists[min(tDists.count - 1, Int(Double(tDists.count) * 0.60))]
                let bP60 = bDists[min(bDists.count - 1, Int(Double(bDists.count) * 0.60))]
                let edgeDiff = colorDistance(tMed, bMed)
                if edgeDiff > 0.025 && edgeDiff < 0.26 && tP60 < 0.10 && bP60 < 0.10 {
                    fillTop = snapFill(tMed); fillBottom = snapFill(bMed)
                }
            }

            let sampledInk = sampleOriginalInkColor(interior: interior, background: baseFill, isSolidSurface: true)
            let textColor = sampledInk ?? (baseFill.luminance > 0.50 ? darkInk : lightInk)
            return .solidBubble(fillTop: fillTop, fillBottom: fillBottom, text: textColor, isCaption: block.kind == .caption, alpha: 1.0)
        } else {
            if let vividInk = sampleOriginalInkColor(interior: interior, background: median, isSolidSurface: false) {
                let strokeColor = vividInk.luminance >= 0.42 ? MacComicRGBColor(r: 0.05, g: 0.07, b: 0.16) : lightInk
                return .strokedOverArt(scrim: median, text: vividInk, stroke: strokeColor)
            }
            let isBrightArt = median.luminance >= 0.58
            return .strokedOverArt(
                scrim: median,
                text: isBrightArt ? darkInk : lightInk,
                stroke: isBrightArt ? lightInk : MacComicRGBColor(r: 0.05, g: 0.05, b: 0.07)
            )
        }
    }
}
