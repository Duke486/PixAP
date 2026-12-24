import CoreText
import ImageIO
import PixAPCore
import UIKit
import Vision

// MARK: - CoreText Typesetting Bubble Renderer

final class ComicTypesetBubbleView: UIView {
    let rendered: ComicRenderedBlock
    let targetLanguage: AppLanguagePolicy
    private var canvasWidth: CGFloat = 390
    private var peekingOriginal = false
    private var cachedFontSize: CGFloat = 13

    var isPeekingOriginal: Bool { peekingOriginal }

    var visualCornerRadius: CGFloat {
        let bgRect = bounds.insetBy(dx: 2.5, dy: 2.5)
        let shortSide = max(0, min(bgRect.width, bgRect.height))
        switch rendered.style {
        case .solidBubble(_, _, _, let isCaption, _):
            return isCaption ? min(8, shortSide * 0.14) : min(26, shortSide * 0.30)
        case .strokedOverArt:
            return min(16, shortSide * 0.32)
        }
    }

    init(rendered: ComicRenderedBlock, targetLanguage: AppLanguagePolicy) {
        self.rendered = rendered
        self.targetLanguage = targetLanguage
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        clipsToBounds = false
        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = ComicColorMarkupParser.stripTags(rendered.block.translatedText)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let baseScale = window?.screen.scale ?? traitCollection.displayScale
        contentScaleFactor = min(4.0, max(baseScale, 2.0) * 1.5)
    }

    /// Computes the optimal fitted frame (or rotated OBB bounds+center+transform when `abs(angleDeg) >= 6`)
    /// and caches the exact binary-searched font size for crisp CoreText drawing.
    func configureForLayout(rawRect: CGRect, canvasBounds: CGRect) {
        transform = .identity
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
            candidateFrame = CGRect(
                x: rawRect.midX - max(24, candidateFrame.width) * 0.5,
                y: rawRect.midY - max(20, candidateFrame.height) * 0.5,
                width: min(insetCanvas.width, max(24, candidateFrame.width)),
                height: min(insetCanvas.height, max(20, candidateFrame.height))
            )
        }

        let minFont = minimumFontSize(for: canvasWidth)
        let maxFont = maximumFontSize(for: canvasWidth, boxSize: candidateFrame.size, isVertical: isVertical)
        let textInset = textInsetForBox(candidateFrame.size)

        func applyGeometry(_ targetRect: CGRect, font: CGFloat) {
            cachedFontSize = font
            if isTilted {
                let sz = CGSize(width: ceil(targetRect.width), height: ceil(targetRect.height))
                bounds = CGRect(origin: .zero, size: sz)
                center = CGPoint(x: round(targetRect.midX), y: round(targetRect.midY))
                transform = CGAffineTransform(rotationAngle: CGFloat(rendered.block.angleDeg * .pi / 180.0))
            } else {
                transform = .identity
                frame = integralRect(targetRect)
            }
            setNeedsDisplay()
        }

        if let fitted = binarySearchFontSize(
            in: candidateFrame.insetBy(dx: textInset.width, dy: textInset.height).size,
            minFont: minFont,
            maxFont: maxFont,
            isVertical: isVertical
        ) {
            applyGeometry(candidateFrame, font: fitted)
            return
        }

        // Expand slightly around center (up to +32%) so longer translations never clip or ellipsis-truncate.
        let expansionSteps: [CGFloat] = [1.14, 1.28, 1.44]
        var bestFrame = candidateFrame
        var bestFont = max(7.5, minFont * 0.86)
        for factor in expansionSteps {
            let expandedW = isVertical ? candidateFrame.width * factor : candidateFrame.width * min(factor * 1.08, 1.55)
            let expandedH = isVertical ? candidateFrame.height * min(factor * 1.06, 1.50) : candidateFrame.height * factor
            let rawExpanded = CGRect(
                x: rawRect.midX - expandedW * 0.5,
                y: rawRect.midY - expandedH * 0.5,
                width: min(insetCanvas.width, expandedW),
                height: min(insetCanvas.height, expandedH)
            )
            let expanded = isTilted ? rawExpanded : clampRect(rawExpanded, inside: insetCanvas)
            let expInset = textInsetForBox(expanded.size)
            let expMax = maximumFontSize(for: canvasWidth, boxSize: expanded.size, isVertical: isVertical)
            if let fitted = binarySearchFontSize(
                in: expanded.insetBy(dx: expInset.width, dy: expInset.height).size,
                minFont: max(7.5, minFont * 0.85),
                maxFont: expMax,
                isVertical: isVertical
            ) {
                bestFrame = expanded
                bestFont = fitted
                break
            }
            bestFrame = expanded
        }

        applyGeometry(bestFrame, font: bestFont)
    }

    private var resolvedIsVertical: Bool {
        rendered.block.direction == .vertical && targetLanguage.isChinese && abs(rendered.block.angleDeg) < 6.0
    }

    private lazy var typesetSegments: [ComicTextSegment] = {
        let raw = rendered.block.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = ComicColorMarkupParser.parse(raw).segments
        let stripNewlines = resolvedIsVertical && rendered.block.kind == .bubble
        var out: [ComicTextSegment] = []
        out.reserveCapacity(parsed.count)
        for seg in parsed {
            var s = seg.text
            if stripNewlines && s.contains("\n") {
                s = s
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .components(separatedBy: "\n")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined()
            }
            if resolvedIsVertical {
                s = Self.normalizeVerticalPunctuation(s)
            }
            if !s.isEmpty {
                out.append(ComicTextSegment(text: s, color: seg.color))
            }
        }
        return out
    }()

    private lazy var typesetText: String = {
        typesetSegments.map(\.text).joined()
    }()

    private static func normalizeVerticalPunctuation(_ text: String) -> String {
        text
            .replacingOccurrences(of: "...", with: "︙")
            .replacingOccurrences(of: "…", with: "︙")
            .replacingOccurrences(of: "⋯", with: "︙")
            .replacingOccurrences(of: "‥", with: "︰")
            .replacingOccurrences(of: "--", with: "︱︱")
            .replacingOccurrences(of: "—", with: "︱")
            .replacingOccurrences(of: "―", with: "︱")
            .replacingOccurrences(of: "(", with: "︵")
            .replacingOccurrences(of: "（", with: "︵")
            .replacingOccurrences(of: ")", with: "︶")
            .replacingOccurrences(of: "）", with: "︶")
            .replacingOccurrences(of: "[", with: "﹁")
            .replacingOccurrences(of: "「", with: "﹁")
            .replacingOccurrences(of: "“", with: "﹁")
            .replacingOccurrences(of: "]", with: "﹂")
            .replacingOccurrences(of: "」", with: "﹂")
            .replacingOccurrences(of: "”", with: "﹂")
            .replacingOccurrences(of: "『", with: "﹃")
            .replacingOccurrences(of: "』", with: "﹄")
            .replacingOccurrences(of: "《", with: "︽")
            .replacingOccurrences(of: "》", with: "︾")
            .replacingOccurrences(of: "!", with: "！")
            .replacingOccurrences(of: "?", with: "？")
            .replacingOccurrences(of: "~", with: "〜")
            .replacingOccurrences(of: ":", with: "：")
            .replacingOccurrences(of: ",", with: "，")
    }

    private static let trailingPunctuationSet = CharacterSet(charactersIn: "！？。、，…︙︰—︱―～〜·!?.,︶﹂﹄︾")

    private func minimumFontSize(for width: CGFloat) -> CGFloat {
        max(7.8, min(10.8, width * 0.020))
    }

    private func maximumFontSize(for width: CGFloat, boxSize: CGSize, isVertical: Bool) -> CGFloat {
        let scaleFactor: CGFloat
        switch rendered.block.scale {
        case .small: scaleFactor = 0.036
        case .normal: scaleFactor = 0.048
        case .large: scaleFactor = 0.072
        }
        let canvasCap = width * scaleFactor
        let shortEdge = max(12, min(boxSize.width, boxSize.height))
        let boxCap = isVertical ? shortEdge * 0.68 : shortEdge * 0.66
        return max(minimumFontSize(for: width), min(canvasCap, boxCap, 34))
    }

    private func textInsetForBox(_ size: CGSize) -> CGSize {
        let dx = min(7, max(2.5, size.width * 0.055))
        let dy = min(7, max(2.5, size.height * 0.055))
        return CGSize(width: dx, height: dy)
    }

    private func clampRect(_ rect: CGRect, inside bounds: CGRect) -> CGRect {
        let w = min(bounds.width, max(24, rect.width))
        let h = min(bounds.height, max(20, rect.height))
        let x = min(max(bounds.minX, rect.minX), bounds.maxX - w)
        let y = min(max(bounds.minY, rect.minY), bounds.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func integralRect(_ rect: CGRect) -> CGRect {
        CGRect(x: round(rect.minX), y: round(rect.minY), width: ceil(rect.width), height: ceil(rect.height))
    }

    private func resolveFont(size: CGFloat, isVertical: Bool) -> UIFont {
        let isHeavy = rendered.block.scale == .large || rendered.block.kind == .sfx
        if targetLanguage == .zhCN {
            let name = isHeavy ? "PingFangSC-Semibold" : "PingFangSC-Medium"
            if let f = UIFont(name: name, size: size) { return f }
        } else if targetLanguage == .zhTW {
            let name = isHeavy ? "PingFangTC-Semibold" : "PingFangTC-Medium"
            if let f = UIFont(name: name, size: size) { return f }
        } else if isVertical {
            if let f = UIFont(name: "PingFangSC-Medium", size: size) { return f }
        }
        return .systemFont(ofSize: size, weight: isHeavy ? .bold : .semibold)
    }

    private func makeAttributedString(
        fontSize: CGFloat,
        textColor: UIColor,
        strokeColor: UIColor?,
        strokeWidth: CGFloat,
        isVertical: Bool,
        applyInlineColors: Bool = true
    ) -> NSAttributedString {
        let font = resolveFont(size: fontSize, isVertical: isVertical)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = max(1.2, fontSize * 0.14)
        paragraph.lineBreakMode = isVertical ? .byCharWrapping : .byWordWrapping

        var baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .paragraphStyle: paragraph,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor.cgColor,
        ]
        if isVertical {
            baseAttrs[NSAttributedString.Key(kCTVerticalFormsAttributeName as String)] = NSNumber(value: true)
        }
        if let strokeColor, strokeWidth > 0 {
            baseAttrs[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor.cgColor
            baseAttrs[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = strokeWidth
        }

        let segments = typesetSegments
        guard applyInlineColors, segments.contains(where: { $0.color != nil }) else {
            return NSAttributedString(string: segments.map(\.text).joined(), attributes: baseAttrs)
        }

        let onLightBg = rendered.style.backgroundLuminance > 0.50
        let result = NSMutableAttributedString()
        for seg in segments {
            var segAttrs = baseAttrs
            if let inlineColor = seg.color {
                let rgb = inlineColor.resolvedRGB(onLightBackground: onLightBg)
                let segUIColor = UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
                segAttrs[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = segUIColor.cgColor
            }
            result.append(NSAttributedString(string: seg.text, attributes: segAttrs))
        }
        return result
    }

    private func makeCTFrame(
        attributed: NSAttributedString,
        ctRect: CGRect,
        isVertical: Bool
    ) -> CTFrame {
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: ctRect, transform: nil)
        let frameAttrs: CFDictionary? = isVertical
            ? ([kCTFrameProgressionAttributeName: CTFrameProgression.rightToLeft.rawValue as CFNumber] as CFDictionary)
            : nil
        return CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), path, frameAttrs)
    }

    private func fitsCompletely(
        fontSize: CGFloat,
        in size: CGSize,
        isVertical: Bool,
        checkOrphanPunctuation: Bool = false
    ) -> Bool {
        guard size.width > 6, size.height > 6 else { return false }
        let attr = makeAttributedString(
            fontSize: fontSize,
            textColor: .black,
            strokeColor: nil,
            strokeWidth: 0,
            isVertical: isVertical
        )
        guard attr.length > 0 else { return true }
        let frame = makeCTFrame(
            attributed: attr,
            ctRect: CGRect(origin: .zero, size: size),
            isVertical: isVertical
        )
        let visible = CTFrameGetVisibleStringRange(frame)
        guard visible.length >= attr.length else { return false }
        if checkOrphanPunctuation && isVertical {
            let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
            if lines.count >= 2 {
                let nsText = typesetText as NSString
                for line in lines {
                    let rng = CTLineGetStringRange(line)
                    if rng.length > 0 && rng.length <= 2 && rng.location + rng.length <= nsText.length {
                        let colText = nsText.substring(with: NSRange(location: rng.location, length: rng.length))
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if !colText.isEmpty && colText.unicodeScalars.allSatisfy({ Self.trailingPunctuationSet.contains($0) }) {
                            return false
                        }
                    }
                }
            }
        }
        return true
    }

    private func binarySearchFontSize(
        in size: CGSize,
        minFont: CGFloat,
        maxFont: CGFloat,
        isVertical: Bool
    ) -> CGFloat? {
        guard fitsCompletely(fontSize: minFont, in: size, isVertical: isVertical) else {
            return nil
        }
        var lo = minFont
        var hi = max(minFont, maxFont)
        var best = minFont
        for _ in 0..<10 {
            let mid = (lo + hi) * 0.5
            if fitsCompletely(fontSize: mid, in: size, isVertical: isVertical) {
                best = mid
                lo = mid
            } else {
                hi = mid
            }
        }
        // Monotonic-safe anti-orphan-punctuation polish: if the largest fitting vertical font pushes
        // a lone trailing `！`/`…`/`。` onto an extra column, step down gently until balanced.
        if isVertical && !fitsCompletely(fontSize: best, in: size, isVertical: true, checkOrphanPunctuation: true) {
            var candidate = best
            for _ in 0..<10 {
                candidate -= 0.75
                if candidate < minFont { break }
                if fitsCompletely(fontSize: candidate, in: size, isVertical: true, checkOrphanPunctuation: true) {
                    return candidate
                }
            }
        }
        return best
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 4, bounds.height > 4 else { return }

        if peekingOriginal {
            // Subtle dashed frame lets the user tap back to translated typesetting while viewing original art clearly.
            let outlineRect = bounds.insetBy(dx: 2, dy: 2)
            let corner = min(10, min(outlineRect.width, outlineRect.height) * 0.22)
            let path = UIBezierPath(roundedRect: outlineRect, cornerRadius: corner)
            UIColor.black.withAlphaComponent(0.14).setFill()
            path.fill()
            ctx.saveGState()
            ctx.setLineDash(phase: 0, lengths: [4, 3])
            UIColor.systemCyan.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 1.25
            path.stroke()
            ctx.restoreGState()
            return
        }

        // 1. Local feathered background erasure / subtle art scrim
        let bgInset: CGFloat = 2.5
        let bgRect = bounds.insetBy(dx: bgInset, dy: bgInset)
        switch rendered.style {
        case .solidBubble(let fillTop, let fillBottom, _, let isCaption, let alpha):
            let topColor = fillTop.uiColor.withAlphaComponent(alpha)
            let botColor = fillBottom.uiColor.withAlphaComponent(alpha)
            let radius = isCaption
                ? min(8, min(bgRect.width, bgRect.height) * 0.14)
                : min(26, min(bgRect.width, bgRect.height) * 0.30)
            let path = UIBezierPath(roundedRect: bgRect, cornerRadius: radius)
            let isGradient = abs(fillTop.r - fillBottom.r) > 0.015
                || abs(fillTop.g - fillBottom.g) > 0.015
                || abs(fillTop.b - fillBottom.b) > 0.015
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: isCaption ? 2.5 : 3.5, color: topColor.cgColor)
            topColor.setFill()
            path.fill()
            ctx.restoreGState()
            if isGradient,
               let grad = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [topColor.cgColor, botColor.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.saveGState()
                path.addClip()
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: bgRect.midX, y: bgRect.minY),
                    end: CGPoint(x: bgRect.midX, y: bgRect.maxY),
                    options: []
                )
                ctx.restoreGState()
            }
        case .strokedOverArt(let scrim, _, _):
            let scrimAlpha: CGFloat = rendered.block.kind == .sfx ? 0.74 : 0.85
            let scrimColor = scrim.uiColor.withAlphaComponent(scrimAlpha)
            let radius = min(16, min(bgRect.width, bgRect.height) * 0.32)
            let path = UIBezierPath(roundedRect: bgRect, cornerRadius: radius)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 5.0, color: scrimColor.cgColor)
            scrimColor.setFill()
            path.fill()
            ctx.restoreGState()
        }

        // 2. CoreText vertical RTL or horizontal centered typesetting
        let isVertical = resolvedIsVertical
        let inset = textInsetForBox(bounds.size)
        let uiTextRect = bounds.insetBy(dx: inset.width, dy: inset.height)
        guard uiTextRect.width > 4, uiTextRect.height > 4 else { return }

        let ctRect = CGRect(
            x: uiTextRect.minX,
            y: bounds.height - uiTextRect.maxY,
            width: uiTextRect.width,
            height: uiTextRect.height
        )

        let textColor: UIColor
        let outlineColor: UIColor?
        switch rendered.style {
        case .solidBubble(_, _, let text, _, _):
            textColor = text.uiColor
            outlineColor = nil
        case .strokedOverArt(_, let text, let stroke):
            textColor = text.uiColor
            outlineColor = stroke.uiColor
        }

        let fillAttr = makeAttributedString(
            fontSize: cachedFontSize,
            textColor: textColor,
            strokeColor: nil,
            strokeWidth: 0,
            isVertical: isVertical
        )
        let fillFrame = makeCTFrame(attributed: fillAttr, ctRect: ctRect, isVertical: isVertical)
        let shift = centeringOffset(for: fillFrame, in: ctRect, fontSize: cachedFontSize, isVertical: isVertical)

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1.0, y: -1.0)
        ctx.translateBy(x: shift.x, y: shift.y)

        if let outlineColor {
            // Dual-pass outer stroke + crisp inner fill (strokeWidth is % of font size; inner half is covered by fill)
            let strokeAttr = makeAttributedString(
                fontSize: cachedFontSize,
                textColor: textColor,
                strokeColor: outlineColor,
                strokeWidth: 18.0,
                isVertical: isVertical
            )
            let strokeFrame = makeCTFrame(attributed: strokeAttr, ctRect: ctRect, isVertical: isVertical)
            ctx.setLineJoin(.round)
            CTFrameDraw(strokeFrame, ctx)
        }

        CTFrameDraw(fillFrame, ctx)
        ctx.restoreGState()
    }

    private func centeringOffset(
        for frame: CTFrame,
        in ctRect: CGRect,
        fontSize: CGFloat,
        isVertical: Bool
    ) -> CGPoint {
        let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
        guard !lines.isEmpty else { return .zero }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), &origins)

        if isVertical {
            var colMinX = CGFloat.greatestFiniteMagnitude
            var colMaxX = -CGFloat.greatestFiniteMagnitude
            for (idx, line) in lines.enumerated() {
                var asc: CGFloat = 0
                var desc: CGFloat = 0
                var lead: CGFloat = 0
                CTLineGetTypographicBounds(line, &asc, &desc, &lead)
                // In right-to-left vertical progression, ascent extends toward +X and descent toward -X.
                colMinX = min(colMinX, origins[idx].x - desc)
                colMaxX = max(colMaxX, origins[idx].x + asc)
            }
            guard colMinX.isFinite, colMaxX.isFinite else { return .zero }
            let usedMidX = (colMinX + colMaxX) * 0.5
            let targetMidX = ctRect.width * 0.5
            return CGPoint(x: targetMidX - usedMidX, y: 0)
        } else {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[0], &ascent, &descent, &leading)
            let topY = origins[0].y + ascent

            var lastAscent: CGFloat = 0
            var lastDescent: CGFloat = 0
            var lastLeading: CGFloat = 0
            CTLineGetTypographicBounds(lines[lines.count - 1], &lastAscent, &lastDescent, &lastLeading)
            let bottomY = origins[lines.count - 1].y - lastDescent

            let usedMidY = (topY + bottomY) * 0.5
            let targetMidY = ctRect.height * 0.5
            return CGPoint(x: 0, y: targetMidY - usedMidY)
        }
    }

    func setPeekingOriginal(_ peeking: Bool, animated: Bool) {
        guard peekingOriginal != peeking else { return }
        peekingOriginal = peeking
        accessibilityLabel = peekingOriginal
            ? (rendered.block.originalText.isEmpty ? ComicColorMarkupParser.stripTags(rendered.block.translatedText) : rendered.block.originalText)
            : ComicColorMarkupParser.stripTags(rendered.block.translatedText)
        if animated && window != nil && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: self, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.setNeedsDisplay()
            }
        } else {
            setNeedsDisplay()
        }
    }

    @objc private func handleTap() {
        PixAPHaptics.selection()
        setPeekingOriginal(!peekingOriginal, animated: true)
    }
}
