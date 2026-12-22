import AppKit
import CoreGraphics
import CoreText
import PixAPCore
import QuartzCore

/// Pure native AppKit (`NSView`) + CoreText comic bubble typesetter for macOS 26.0+.
/// Supports true vertical CJK right-to-left comic typesetting, rotated OBB banners/SFX,
/// binary-searched optimal font sizing with up to `1.44×` center expansion, inline VLM color
/// markup (`ComicColorMarkupParser`), feathered solid-bubble erasure, dual-pass stroked-over-art
/// lettering, and click-to-peek original artwork reveal.
final class MacComicTypesetBubbleView: NSView {
    let rendered: MacComicRenderedBlock
    let targetLanguage: AppLanguagePolicy

    private var canvasWidth: CGFloat = 640
    private var peekingOriginal = false
    private var cachedFontSize: CGFloat = 13
    private var mouseDownPoint: NSPoint?

    var isPeekingOriginal: Bool { peekingOriginal }
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    var visualCornerRadius: CGFloat {
        let shortSide = max(0, min(bounds.insetBy(dx: 2.5, dy: 2.5).width, bounds.insetBy(dx: 2.5, dy: 2.5).height))
        switch rendered.style {
        case .solidBubble(_, _, _, let isCaption, _):
            return isCaption ? min(8, shortSide * 0.14) : min(26, shortSide * 0.30)
        case .strokedOverArt:
            return min(16, shortSide * 0.32)
        }
    }

    init(rendered: MacComicRenderedBlock, targetLanguage: AppLanguagePolicy) {
        self.rendered = rendered
        self.targetLanguage = targetLanguage
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.masksToBounds = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(ComicColorMarkupParser.stripTags(rendered.block.translatedText))
        let originalTrimmed = rendered.block.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !originalTrimmed.isEmpty { toolTip = originalTrimmed }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateBackingScale(magnification: 1.0)
    }

    func updateBackingScale(magnification: CGFloat) {
        let baseScale = window?.backingScaleFactor ?? 2.0
        let targetScale = min(5.0, max(baseScale, 2.0) * max(1.5, magnification))
        if let layer, abs(layer.contentsScale - targetScale) > 0.15 {
            layer.contentsScale = targetScale
            needsDisplay = true
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Computes the optimal fitted frame (or rotated OBB via `frameCenterRotation` when `abs(angleDeg) >= 6`)
    /// and caches the exact binary-searched font size for crisp CoreText drawing.
    func configureForLayout(rawRect: CGRect, canvasBounds: CGRect) {
        frameCenterRotation = 0
        canvasWidth = max(120, canvasBounds.width)
        let insetCanvas = canvasBounds.insetBy(dx: 4, dy: 4)
        let isVertical = resolvedIsVertical
        let isTilted = abs(rendered.block.angleDeg) >= 6.0

        let pad: CGFloat = isTilted
            ? max(3, min(7, min(rawRect.width, rawRect.height) * 0.08))
            : max(4, min(9, min(rawRect.width, rawRect.height) * 0.08))
        var candidateFrame = rawRect.insetBy(dx: -pad * 0.45, dy: -pad * 0.45)
        if !isTilted {
            candidateFrame = clampRect(candidateFrame, inside: insetCanvas)
        } else {
            let w = min(insetCanvas.width, max(24, candidateFrame.width))
            let h = min(insetCanvas.height, max(20, candidateFrame.height))
            candidateFrame = CGRect(x: rawRect.midX - w * 0.5, y: rawRect.midY - h * 0.5, width: w, height: h)
        }

        let minFont = minimumFontSize(for: canvasWidth)
        let maxFont = maximumFontSize(for: canvasWidth, boxSize: candidateFrame.size, isVertical: isVertical)
        let textInset = textInsetForBox(candidateFrame.size)

        func applyGeometry(_ targetRect: CGRect, font: CGFloat) {
            cachedFontSize = font
            if isTilted {
                let sz = CGSize(width: ceil(targetRect.width), height: ceil(targetRect.height))
                frameCenterRotation = 0
                frame = CGRect(x: round(targetRect.midX - sz.width * 0.5), y: round(targetRect.midY - sz.height * 0.5), width: sz.width, height: sz.height)
                frameCenterRotation = CGFloat(rendered.block.angleDeg)
            } else {
                frameCenterRotation = 0
                frame = integralRect(targetRect)
            }
            window?.invalidateCursorRects(for: self)
            needsDisplay = true
        }

        if let fitted = binarySearchFontSize(
            in: candidateFrame.insetBy(dx: textInset.width, dy: textInset.height).size,
            minFont: minFont, maxFont: maxFont, isVertical: isVertical
        ) {
            applyGeometry(candidateFrame, font: fitted)
            return
        }

        // Expand slightly around center (up to 1.44x) so longer translations never clip or ellipsis-truncate.
        var bestFrame = candidateFrame
        var bestFont = max(7.5, minFont * 0.86)
        for factor in [1.14, 1.28, 1.44] as [CGFloat] {
            let expandedW = isVertical ? candidateFrame.width * factor : candidateFrame.width * min(factor * 1.08, 1.55)
            let expandedH = isVertical ? candidateFrame.height * min(factor * 1.06, 1.50) : candidateFrame.height * factor
            let rawExpanded = CGRect(
                x: rawRect.midX - expandedW * 0.5, y: rawRect.midY - expandedH * 0.5,
                width: min(insetCanvas.width, expandedW), height: min(insetCanvas.height, expandedH)
            )
            let expanded = isTilted ? rawExpanded : clampRect(rawExpanded, inside: insetCanvas)
            let expInset = textInsetForBox(expanded.size)
            let expMax = maximumFontSize(for: canvasWidth, boxSize: expanded.size, isVertical: isVertical)
            if let fitted = binarySearchFontSize(
                in: expanded.insetBy(dx: expInset.width, dy: expInset.height).size,
                minFont: max(7.5, minFont * 0.85), maxFont: expMax, isVertical: isVertical
            ) {
                bestFrame = expanded; bestFont = fitted; break
            }
            bestFrame = expanded
        }
        applyGeometry(bestFrame, font: bestFont)
    }

    // MARK: - Vertical/Horizontal Typography & Inline Color Parsing

    private var resolvedIsVertical: Bool {
        rendered.block.direction == .vertical && targetLanguage.isChinese && abs(rendered.block.angleDeg) < 6.0
    }

    private lazy var typesetSegments: [ComicTextSegment] = {
        let raw = rendered.block.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = ComicColorMarkupParser.parse(raw).segments
        let stripNewlines = resolvedIsVertical && rendered.block.kind == .bubble
        return parsed.compactMap { seg in
            var s = seg.text
            if stripNewlines && s.contains("\n") {
                s = s.replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined()
            }
            if resolvedIsVertical { s = Self.normalizeVerticalPunctuation(s) }
            return s.isEmpty ? nil : ComicTextSegment(text: s, color: seg.color)
        }
    }()

    private lazy var typesetText: String = typesetSegments.map(\.text).joined()

    private static let verticalPunctuationMap: [(String, String)] = [
        ("...", "︙"), ("…", "︙"), ("⋯", "︙"), ("‥", "︰"), ("--", "︱︱"), ("—", "︱"), ("―", "︱"),
        ("(", "︵"), ("（", "︵"), (")", "︶"), ("）", "︶"), ("[", "﹁"), ("「", "﹁"), ("“", "﹁"),
        ("]", "﹂"), ("」", "﹂"), ("”", "﹂"), ("『", "﹃"), ("』", "﹄"), ("《", "︽"), ("》", "︾"),
        ("!", "！"), ("?", "？"), ("~", "〜"), (":", "："), (",", "，"),
    ]

    private static func normalizeVerticalPunctuation(_ text: String) -> String {
        verticalPunctuationMap.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
    }

    private static let trailingPunctuationSet = CharacterSet(charactersIn: "！？。、，…︙︰—︱―～〜·!?.,︶﹂﹄︾")

    private func minimumFontSize(for width: CGFloat) -> CGFloat { max(7.8, min(10.8, width * 0.020)) }

    private func maximumFontSize(for width: CGFloat, boxSize: CGSize, isVertical: Bool) -> CGFloat {
        let scaleFactor: CGFloat = switch rendered.block.scale { case .small: 0.036; case .normal: 0.048; case .large: 0.072 }
        let shortEdge = max(12, min(boxSize.width, boxSize.height))
        let boxCap = isVertical ? shortEdge * 0.68 : shortEdge * 0.66
        return max(minimumFontSize(for: width), min(width * scaleFactor, boxCap, 34))
    }

    private func textInsetForBox(_ size: CGSize) -> CGSize {
        CGSize(width: min(7, max(2.5, size.width * 0.055)), height: min(7, max(2.5, size.height * 0.055)))
    }

    private func clampRect(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let w = min(bounds.width, max(24, rect.width)), h = min(bounds.height, max(20, rect.height))
        return CGRect(x: min(max(bounds.minX, rect.minX), bounds.maxX - w), y: min(max(bounds.minY, rect.minY), bounds.maxY - h), width: w, height: h)
    }

    private func integralRect(_ rect: CGRect) -> CGRect {
        CGRect(x: round(rect.minX), y: round(rect.minY), width: ceil(rect.width), height: ceil(rect.height))
    }

    private func resolveFont(size: CGFloat, isVertical: Bool) -> NSFont {
        let isHeavy = rendered.block.scale == .large || rendered.block.kind == .sfx
        if targetLanguage == .zhCN, let f = NSFont(name: isHeavy ? "PingFangSC-Semibold" : "PingFangSC-Medium", size: size) { return f }
        if targetLanguage == .zhTW, let f = NSFont(name: isHeavy ? "PingFangTC-Semibold" : "PingFangTC-Medium", size: size) { return f }
        if isVertical, let f = NSFont(name: "PingFangSC-Medium", size: size) { return f }
        return .systemFont(ofSize: size, weight: isHeavy ? .bold : .semibold)
    }

    private func makeAttributedString(
        fontSize: CGFloat, textColor: NSColor, strokeColor: NSColor?, strokeWidth: CGFloat, isVertical: Bool, applyInlineColors: Bool = true
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = max(1.2, fontSize * 0.14)
        paragraph.lineBreakMode = isVertical ? .byCharWrapping : .byWordWrapping

        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: resolveFont(size: fontSize, isVertical: isVertical),
            .paragraphStyle: paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor.cgColor,
        ]
        if isVertical { baseAttrs[NSAttributedString.Key(kCTVerticalFormsAttributeName as String)] = NSNumber(value: true) }
        if let strokeColor, strokeWidth > 0 {
            baseAttrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor.cgColor
            baseAttrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = strokeWidth
        }

        let segments = typesetSegments
        guard applyInlineColors, segments.contains(where: { $0.color != nil }) else {
            return NSAttributedString(string: typesetText, attributes: baseAttrs)
        }
        let onLightBg = rendered.style.backgroundLuminance > 0.50
        let result = NSMutableAttributedString()
        for seg in segments {
            var segAttrs = baseAttrs
            if let inlineColor = seg.color {
                let rgb = inlineColor.resolvedRGB(onLightBackground: onLightBg)
                segAttrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0).cgColor
            }
            result.append(NSAttributedString(string: seg.text, attributes: segAttrs))
        }
        return result
    }

    private func makeCTFrame(attributed: NSAttributedString, ctRect: CGRect, isVertical: Bool) -> CTFrame {
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let frameAttrs: CFDictionary? = isVertical
            ? ([kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue as CFNumber] as CFDictionary) : nil
        return CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), CGPath(rect: ctRect, transform: nil), frameAttrs)
    }

    private func fitsCompletely(fontSize: CGFloat, in size: CGSize, isVertical: Bool, checkOrphanPunctuation: Bool = false) -> Bool {
        guard size.width > 6, size.height > 6 else { return false }
        let attr = makeAttributedString(fontSize: fontSize, textColor: .black, strokeColor: nil, strokeWidth: 0, isVertical: isVertical)
        guard attr.length > 0 else { return true }
        let frame = makeCTFrame(attributed: attr, ctRect: CGRect(origin: .zero, size: size), isVertical: isVertical)
        guard CTFrameGetVisibleStringRange(frame).length >= attr.length else { return false }
        if checkOrphanPunctuation && isVertical {
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
            if lines.count >= 2 {
                let nsText = typesetText as NSString
                for line in lines {
                    let rng = CTLineGetStringRange(line)
                    if rng.length > 0 && rng.length <= 2 && rng.location + rng.length <= nsText.length {
                        let colText = nsText.substring(with: NSRange(location: rng.location, length: rng.length)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !colText.isEmpty && colText.unicodeScalars.allSatisfy({ Self.trailingPunctuationSet.contains($0) }) { return false }
                    }
                }
            }
        }
        return true
    }

    private func binarySearchFontSize(in size: CGSize, minFont: CGFloat, maxFont: CGFloat, isVertical: Bool) -> CGFloat? {
        guard fitsCompletely(fontSize: minFont, in: size, isVertical: isVertical) else { return nil }
        var lo = minFont, hi = max(minFont, maxFont), best = minFont
        for _ in 0..<10 {
            let mid = (lo + hi) * 0.5
            if fitsCompletely(fontSize: mid, in: size, isVertical: isVertical) { best = mid; lo = mid } else { hi = mid }
        }
        // Monotonic-safe anti-orphan-punctuation polish for vertical CJK columns.
        if isVertical && !fitsCompletely(fontSize: best, in: size, isVertical: true, checkOrphanPunctuation: true) {
            var candidate = best
            for _ in 0..<10 {
                candidate -= 0.75
                if candidate < minFont { break }
                if fitsCompletely(fontSize: candidate, in: size, isVertical: true, checkOrphanPunctuation: true) { return candidate }
            }
        }
        return best
    }

    // MARK: - CoreGraphics + CoreText Drawing

    private static func roundedRectCGPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let clamped = max(0, min(radius, min(rect.width, rect.height) * 0.5))
        return CGPath(roundedRect: rect, cornerWidth: clamped, cornerHeight: clamped, transform: nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, bounds.width > 4, bounds.height > 4 else { return }

        if peekingOriginal {
            let outlineRect = bounds.insetBy(dx: 2, dy: 2)
            let path = Self.roundedRectCGPath(outlineRect, radius: min(10, min(outlineRect.width, outlineRect.height) * 0.22))
            ctx.saveGState()
            ctx.addPath(path); ctx.setFillColor(NSColor.black.withAlphaComponent(0.14).cgColor); ctx.fillPath()
            ctx.addPath(path); ctx.setLineDash(phase: 0, lengths: [4, 3])
            ctx.setStrokeColor(NSColor.systemCyan.withAlphaComponent(0.85).cgColor); ctx.setLineWidth(1.25); ctx.strokePath()
            ctx.restoreGState()
            return
        }

        // 1. Local feathered background erasure / subtle art scrim
        let bgRect = bounds.insetBy(dx: 2.5, dy: 2.5)
        switch rendered.style {
        case .solidBubble(let fillTop, let fillBottom, _, let isCaption, let alpha):
            let topColor = fillTop.nsColor.withAlphaComponent(alpha), botColor = fillBottom.nsColor.withAlphaComponent(alpha)
            let radius = isCaption ? min(8, min(bgRect.width, bgRect.height) * 0.14) : min(26, min(bgRect.width, bgRect.height) * 0.30)
            let path = Self.roundedRectCGPath(bgRect, radius: radius)
            let isGradient = abs(fillTop.r - fillBottom.r) > 0.015 || abs(fillTop.g - fillBottom.g) > 0.015 || abs(fillTop.b - fillBottom.b) > 0.015

            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: isCaption ? 2.5 : 3.5, color: topColor.cgColor)
            ctx.addPath(path); ctx.setFillColor(topColor.cgColor); ctx.fillPath()
            ctx.restoreGState()

            if isGradient, let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [topColor.cgColor, botColor.cgColor] as CFArray, locations: [0.0, 1.0]) {
                ctx.saveGState(); ctx.addPath(path); ctx.clip()
                ctx.drawLinearGradient(grad, start: CGPoint(x: bgRect.midX, y: bgRect.minY), end: CGPoint(x: bgRect.midX, y: bgRect.maxY), options: [])
                ctx.restoreGState()
            }
        case .strokedOverArt(let scrim, _, _):
            let scrimColor = scrim.nsColor.withAlphaComponent(rendered.block.kind == .sfx ? 0.74 : 0.85)
            let path = Self.roundedRectCGPath(bgRect, radius: min(16, min(bgRect.width, bgRect.height) * 0.32))
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 5.0, color: scrimColor.cgColor)
            ctx.addPath(path); ctx.setFillColor(scrimColor.cgColor); ctx.fillPath()
            ctx.restoreGState()
        }

        // 2. CoreText vertical RTL or horizontal centered typesetting
        let isVertical = resolvedIsVertical
        let inset = textInsetForBox(bounds.size)
        let uiTextRect = bounds.insetBy(dx: inset.width, dy: inset.height)
        guard uiTextRect.width > 4, uiTextRect.height > 4 else { return }

        let ctRect = CGRect(x: uiTextRect.minX, y: bounds.height - uiTextRect.maxY, width: uiTextRect.width, height: uiTextRect.height)
        let (textColor, outlineColor): (NSColor, NSColor?) = switch rendered.style {
        case .solidBubble(_, _, let text, _, _): (text.nsColor, nil)
        case .strokedOverArt(_, let text, let stroke): (text.nsColor, stroke.nsColor)
        }

        let fillAttr = makeAttributedString(fontSize: cachedFontSize, textColor: textColor, strokeColor: nil, strokeWidth: 0, isVertical: isVertical)
        let fillFrame = makeCTFrame(attributed: fillAttr, ctRect: ctRect, isVertical: isVertical)
        let shift = centeringOffset(for: fillFrame, in: ctRect, isVertical: isVertical)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.translateBy(x: shift.x, y: shift.y)

        if let outlineColor {
            // Dual-pass outer stroke (`strokeWidth: 18.0`, `.round` join) + crisp inner fill.
            let strokeAttr = makeAttributedString(fontSize: cachedFontSize, textColor: textColor, strokeColor: outlineColor, strokeWidth: 18.0, isVertical: isVertical)
            let strokeFrame = makeCTFrame(attributed: strokeAttr, ctRect: ctRect, isVertical: isVertical)
            ctx.setLineJoin(.round)
            CTFrameDraw(strokeFrame, ctx)
        }
        CTFrameDraw(fillFrame, ctx)
        ctx.restoreGState()
    }

    private func centeringOffset(for frame: CTFrame, in ctRect: CGRect, isVertical: Bool) -> CGPoint {
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return .zero }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), &origins)

        if isVertical {
            var colMinX = CGFloat.greatestFiniteMagnitude, colMaxX = -CGFloat.greatestFiniteMagnitude
            for (idx, line) in lines.enumerated() {
                var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
                CTLineGetTypographicBounds(line, &asc, &desc, &lead)
                colMinX = min(colMinX, origins[idx].x - desc)
                colMaxX = max(colMaxX, origins[idx].x + asc)
            }
            guard colMinX.isFinite, colMaxX.isFinite else { return .zero }
            return CGPoint(x: ctRect.width * 0.5 - (colMinX + colMaxX) * 0.5, y: 0)
        } else {
            var asc: CGFloat = 0, desc: CGFloat = 0, lead: CGFloat = 0
            CTLineGetTypographicBounds(lines[0], &asc, &desc, &lead)
            let topY = origins[0].y + asc
            var lastAsc: CGFloat = 0, lastDesc: CGFloat = 0, lastLead: CGFloat = 0
            CTLineGetTypographicBounds(lines[lines.count - 1], &lastAsc, &lastDesc, &lastLead)
            let bottomY = origins[lines.count - 1].y - lastDesc
            return CGPoint(x: 0, y: ctRect.height * 0.5 - (topY + bottomY) * 0.5)
        }
    }

    // MARK: - Click-to-Peek Original Toggle

    func setPeekingOriginal(_ peeking: Bool, animated: Bool) {
        guard peekingOriginal != peeking else { return }
        peekingOriginal = peeking
        let stripped = ComicColorMarkupParser.stripTags(rendered.block.translatedText)
        setAccessibilityLabel(peekingOriginal && !rendered.block.originalText.isEmpty ? rendered.block.originalText : stripped)
        if animated && window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let fade = CATransition()
            fade.type = .fade; fade.duration = 0.16; fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer?.add(fade, forKey: "pixap.bubblePeekFade")
        }
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { super.mouseDown(with: event); return }
        // Consume directly so clicking a translated bubble ONLY toggles original/translated text and never fires canvas onSingleClick.
        mouseDownPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        if hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 5.0 { mouseDownPoint = nil }
    }

    override func mouseUp(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        mouseDownPoint = nil
        let cur = event.locationInWindow
        guard hypot(cur.x - start.x, cur.y - start.y) <= 5.0, bounds.contains(convert(cur, from: nil)) else { return }
        setPeekingOriginal(!peekingOriginal, animated: true)
    }

    override func accessibilityPerformPress() -> Bool {
        setPeekingOriginal(!peekingOriginal, animated: true); return true
    }
}
