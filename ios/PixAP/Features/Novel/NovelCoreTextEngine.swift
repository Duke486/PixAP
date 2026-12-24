import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Pixel-Identical CoreText Paged Measurement & Direct Rendering Engine
// 用户决策：翻页模式采用 CoreText 测量与绘制完全同源渲染，杜绝段落截断省略号与上下半行裁剪（涵盖原文、译文、双语及窄视口预览）。

enum NovelCoreTextEngine {
    /// Measures the exact vertical height needed to draw `attributed` inside `width`
    /// with CoreText (`CTFramesetter` + `CTFrameGetLineOrigins` + typographic bounds).
    /// Returns the pixel-exact height (with +1pt descender anti-aliasing pad) matching `NovelCoreTextDrawView`.
    static func measureHeight(attributed: NSAttributedString, width: CGFloat) -> CGFloat {
        guard attributed.length > 0, width.isFinite, width > 1 else { return 0 }
        let safeW = floor(width)
        guard safeW > 1 else { return 0 }
        let tallHeight: CGFloat = 100_000
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: safeW, height: tallHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else {
            return 0
        }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)
        let lastIdx = lines.count - 1
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        CTLineGetTypographicBounds(lines[lastIdx], &ascent, &descent, &leading)
        let usedFromTop = tallHeight - (origins[lastIdx].y - descent)
        guard usedFromTop.isFinite else { return 0 }
        return ceil(max(0, usedFromTop)) + 1
    }

    /// Measures the exact remaining vertical height from `offset` using an already-constructed `CTFramesetter`,
    /// avoiding redundant `CTFramesetterCreateWithAttributedString` allocations during multi-page splits.
    static func measureRemainingHeight(
        framesetter: CTFramesetter,
        totalLength: Int,
        offset: Int,
        width: CGFloat
    ) -> CGFloat {
        guard offset >= 0, offset < totalLength, width.isFinite, width > 1 else { return 0 }
        let safeW = max(40, floor(width))
        let tallHeight: CGFloat = 100_000
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: safeW, height: tallHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else {
            return 0
        }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)
        let lastIdx = lines.count - 1
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        CTLineGetTypographicBounds(lines[lastIdx], &ascent, &descent, &leading)
        let usedFromTop = tallHeight - (origins[lastIdx].y - descent)
        guard usedFromTop.isFinite else { return 0 }
        return ceil(max(0, usedFromTop)) + 1
    }

    /// Convenience height measurement for plain text using exact CoreText metrics.
    static func measurePlainTextHeight(
        _ text: String,
        font: UIFont,
        extraLineSpacing: CGFloat = 0,
        paragraphSpacing: CGFloat = 0,
        justified: Bool = false,
        width: CGFloat
    ) -> CGFloat {
        guard !text.isEmpty, width.isFinite, width > 1 else { return 0 }
        let para = NSMutableParagraphStyle()
        para.lineSpacing = extraLineSpacing
        para.paragraphSpacing = paragraphSpacing
        para.alignment = justified ? .justified : .natural
        para.lineBreakMode = .byWordWrapping
        let attr = NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .paragraphStyle: para,
            ]
        )
        return measureHeight(attributed: attr, width: width)
    }

    /// Measures the exact vertical height required by the single first line starting at `offset`.
    static func firstLineMinHeight(
        framesetter: CTFramesetter,
        totalLength: Int,
        offset: Int,
        width: CGFloat,
        fallbackFont: UIFont
    ) -> CGFloat {
        guard offset < totalLength, width.isFinite, width > 1 else {
            return ceil(fallbackFont.lineHeight) + 1
        }
        let safeW = floor(width)
        let probeH: CGFloat = max(400, fallbackFont.lineHeight * 6)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: safeW, height: probeH), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
        guard let lines = CTFrameGetLines(frame) as? [CTLine], let firstLine = lines.first else {
            return ceil(fallbackFont.lineHeight) + 1
        }
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 1), &origin)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        CTLineGetTypographicBounds(firstLine, &ascent, &descent, &leading)
        let h = probeH - (origin.y - descent)
        guard h.isFinite, h > 0 else { return ceil(fallbackFont.lineHeight) + 1 }
        return ceil(h) + 1
    }

    /// Computes the exact CoreText line-boundary UTF-16 slice starting at `offset` that fits strictly inside
    /// `width × maxHeight` (verified via actual `CTFrameGetLineOrigins` + descenders so drawn pixels NEVER clip).
    /// Guarantees monotonic forward progress when `forceAtLeastOneLine == true`.
    static func nextFittedSlice(
        framesetter: CTFramesetter,
        nsText: NSString,
        offset: Int,
        width: CGFloat,
        maxHeight: CGFloat,
        fallbackFont: UIFont,
        forceAtLeastOneLine: Bool
    ) -> (length: Int, lineCount: Int, height: CGFloat)? {
        let totalLength = nsText.length
        guard offset >= 0, offset < totalLength, width.isFinite, maxHeight.isFinite else { return nil }
        let safeW = max(40, floor(width))
        let safeMaxH = floor(maxHeight)

        if safeMaxH < 1 {
            guard forceAtLeastOneLine else { return nil }
            return forceFirstLineSlice(
                framesetter: framesetter,
                nsText: nsText,
                offset: offset,
                width: safeW,
                fallbackFont: fallbackFont
            )
        }

        // Lay out into a box slightly taller than safeMaxH so we can inspect actual baseline + descent
        // of every candidate line cleanly without CoreText silently omitting a borderline line.
        let probeH = max(safeMaxH + 40, fallbackFont.lineHeight * 4)
        let boxPath = CGPath(rect: CGRect(x: 0, y: 0, width: safeW, height: probeH), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), boxPath, nil)
        let lines = (CTFrameGetLines(frame) as? [CTLine]) ?? []

        guard !lines.isEmpty else {
            guard forceAtLeastOneLine else { return nil }
            return forceFirstLineSlice(
                framesetter: framesetter,
                nsText: nsText,
                offset: offset,
                width: safeW,
                fallbackFont: fallbackFont
            )
        }

        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)

        var bestCount = 0
        var bestHeight: CGFloat = 0
        for idx in 0..<lines.count {
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[idx], &ascent, &descent, &leading)
            let usedH = ceil(max(0, probeH - (origins[idx].y - descent))) + 1
            if usedH <= safeMaxH {
                bestCount = idx + 1
                bestHeight = usedH
            } else {
                break
            }
        }

        if bestCount == 0 {
            guard forceAtLeastOneLine else { return nil }
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(lines[0], &ascent, &descent, &leading)
            let line0H = ceil(max(0, probeH - (origins[0].y - descent))) + 1
            let r = CTLineGetStringRange(lines[0])
            let len = (r.location + r.length) - offset
            if len > 0 {
                return (length: len, lineCount: 1, height: line0H)
            }
            let composed = nsText.rangeOfComposedCharacterSequence(at: offset)
            return (length: max(1, composed.length), lineCount: 1, height: ceil(fallbackFont.lineHeight) + 1)
        }

        while bestCount >= 1 {
            let lastRange = CTLineGetStringRange(lines[bestCount - 1])
            let endLoc = lastRange.location + lastRange.length
            let len = endLoc - offset
            if len > 0 {
                return (length: len, lineCount: bestCount, height: bestHeight)
            }
            bestCount -= 1
        }

        guard forceAtLeastOneLine else { return nil }
        let composed = nsText.rangeOfComposedCharacterSequence(at: offset)
        return (length: max(1, composed.length), lineCount: 1, height: ceil(fallbackFont.lineHeight) + 1)
    }

    private static func forceFirstLineSlice(
        framesetter: CTFramesetter,
        nsText: NSString,
        offset: Int,
        width: CGFloat,
        fallbackFont: UIFont
    ) -> (length: Int, lineCount: Int, height: CGFloat) {
        let probeH = max(400, fallbackFont.lineHeight * 6)
        let probePath = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: probeH), transform: nil)
        let probeFrame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), probePath, nil)
        if let lines = CTFrameGetLines(probeFrame) as? [CTLine], let firstLine = lines.first {
            var origin = CGPoint.zero
            CTFrameGetLineOrigins(probeFrame, CFRange(location: 0, length: 1), &origin)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(firstLine, &ascent, &descent, &leading)
            let h = ceil(max(0, probeH - (origin.y - descent))) + 1
            let r = CTLineGetStringRange(firstLine)
            let len = (r.location + r.length) - offset
            if len > 0 {
                return (length: len, lineCount: 1, height: h)
            }
        }
        let composed = nsText.rangeOfComposedCharacterSequence(at: offset)
        return (length: max(1, composed.length), lineCount: 1, height: ceil(fallbackFont.lineHeight) + 1)
    }

    /// Resolves dynamic `UIColor` foreground attributes against a specific `UITraitCollection`
    /// so off-screen 3D page-curl snapshots and Light/OLED Dark transitions always draw exact ink colors.
    static func resolvingDynamicColors(
        in attributed: NSAttributedString,
        traitCollection: UITraitCollection
    ) -> NSAttributedString {
        guard attributed.length > 0 else { return attributed }
        let mutable = NSMutableAttributedString(attributedString: attributed)
        let fullRange = NSRange(location: 0, length: mutable.length)
        mutable.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, range, _ in
            if let color = value as? UIColor {
                mutable.addAttribute(.foregroundColor, value: color.resolvedColor(with: traitCollection), range: range)
            }
        }
        return mutable
    }
}

/// Context menu handler for single-paragraph long-press inside `NovelCoreTextDrawView`.
/// Uses CoreText line/paragraph hit-testing and `UITargetedPreview` so only the touched paragraph
/// lifts and shrinks — never the entire page slice.
// 用户决策：小说翻页正文长按采用 UIKit `UIContextMenuInteraction` + CoreText 逐段命中与单段 `UITargetedPreview`，保留原生阻尼与液态玻璃菜单，严禁触发整页缩小或展示整页预览。
struct NovelCoreTextParagraphMenuHandler {
    let backgroundColor: () -> UIColor
    let interfaceStyle: UIUserInterfaceStyle
    let makeMenu: (_ paragraphText: String) -> UIMenu?
    let onInteractionTriggered: () -> Void
}

/// Lightweight, 120 FPS CoreText `CTFrameDraw` SwiftUI wrapper whose rendered glyphs and line breaks are
/// 100% pixel-identical to `NovelCoreTextEngine` pagination — never inserts `...` ellipsis truncation
/// and never clips half-lines vertically.
struct NovelCoreTextSliceView: UIViewRepresentable {
    let contentKey: String
    let attributedText: NSAttributedString
    let preferredWidth: CGFloat
    let premeasuredHeight: CGFloat
    var onTapLink: ((URL) -> Void)? = nil
    var paragraphMenuHandler: NovelCoreTextParagraphMenuHandler? = nil

    func makeUIView(context: Context) -> NovelCoreTextDrawView {
        let view = NovelCoreTextDrawView()
        view.configure(
            contentKey: contentKey,
            attributedText: attributedText,
            onTapLink: onTapLink,
            paragraphMenuHandler: paragraphMenuHandler
        )
        return view
    }

    func updateUIView(_ uiView: NovelCoreTextDrawView, context: Context) {
        uiView.configure(
            contentKey: contentKey,
            attributedText: attributedText,
            onTapLink: onTapLink,
            paragraphMenuHandler: paragraphMenuHandler
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: NovelCoreTextDrawView, context: Context) -> CGSize? {
        let resolvedW: CGFloat
        if let pw = proposal.width, pw.isFinite, pw > 1 {
            resolvedW = floor(pw)
        } else if preferredWidth.isFinite, preferredWidth > 1 {
            resolvedW = floor(preferredWidth)
        } else {
            return nil
        }

        if preferredWidth.isFinite,
           premeasuredHeight.isFinite,
           premeasuredHeight > 0,
           abs(resolvedW - floor(preferredWidth)) < 1.0 {
            return CGSize(width: resolvedW, height: ceil(premeasuredHeight))
        }

        let measuredH = NovelCoreTextEngine.measureHeight(attributed: attributedText, width: resolvedW)
        return CGSize(width: resolvedW, height: max(0, measuredH))
    }
}

/// Compact CoreText card rendering solely the long-pressed paragraph for `UITargetedPreview`
/// lift, highlight, and dismiss animations without shrinking surrounding page content.
private final class NovelCoreTextParagraphPreviewCard: UIView {
    private let attributedText: NSAttributedString
    private let horizontalPadding: CGFloat
    private let verticalPadding: CGFloat
    private let isVerticallyTruncated: Bool
    private let fadeOverlay = CAGradientLayer()

    init(
        attributedText: NSAttributedString,
        textWidth: CGFloat,
        displayHeight: CGFloat,
        horizontalPadding: CGFloat = 12,
        verticalPadding: CGFloat = 10,
        backgroundColor: UIColor,
        interfaceStyle: UIUserInterfaceStyle,
        isVerticallyTruncated: Bool
    ) {
        self.attributedText = attributedText
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.isVerticallyTruncated = isVerticallyTruncated
        let frameSize = CGSize(
            width: ceil(textWidth + horizontalPadding * 2),
            height: ceil(displayHeight + verticalPadding * 2)
        )
        super.init(frame: CGRect(origin: .zero, size: frameSize))
        self.backgroundColor = backgroundColor
        self.isOpaque = true
        self.overrideUserInterfaceStyle = interfaceStyle
        self.layer.cornerRadius = 14
        self.layer.cornerCurve = .continuous
        self.clipsToBounds = true

        if isVerticallyTruncated {
            let resolvedBG = backgroundColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: interfaceStyle))
            fadeOverlay.colors = [resolvedBG.withAlphaComponent(0).cgColor, resolvedBG.cgColor]
            fadeOverlay.locations = [0.0, 1.0]
            fadeOverlay.frame = CGRect(x: 0, y: max(0, frameSize.height - 34), width: frameSize.width, height: 34)
            layer.addSublayer(fadeOverlay)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), attributedText.length > 0 else { return }
        let drawW = max(1, bounds.width - horizontalPadding * 2)
        let drawH = max(1, bounds.height - verticalPadding * 2)
        let fs = CTFramesetterCreateWithAttributedString(attributedText)
        let path = CGPath(
            rect: CGRect(x: horizontalPadding, y: verticalPadding - 4, width: drawW, height: drawH + 4),
            transform: nil
        )
        let ctFrame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        CTFrameDraw(ctFrame, ctx)
        ctx.restoreGState()
    }
}

final class NovelCoreTextDrawView: UIView, UIContextMenuInteractionDelegate, UIGestureRecognizerDelegate {
    private struct ParagraphHit {
        let text: String
        let attributed: NSAttributedString
        let rect: CGRect
        let touchPoint: CGPoint
    }

    private var contentKey: String = ""
    private var attributedText: NSAttributedString = NSAttributedString()
    private var onTapLink: ((URL) -> Void)?
    private var paragraphMenuHandler: NovelCoreTextParagraphMenuHandler?
    private var hasLinks: Bool = false
    private var cachedStyle: UIUserInterfaceStyle?
    private var cachedFramesetter: CTFramesetter?
    private var cachedResolvedAttributed: NSAttributedString?
    private var cachedDrawFrame: CTFrame?
    private var cachedDrawFrameSize: CGSize = .zero
    private var linkTapRecognizer: UITapGestureRecognizer?
    private var contextMenuInteraction: UIContextMenuInteraction?
    private var activeMenuHit: ParagraphHit?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        clipsToBounds = false
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.cachedStyle = nil
            self.cachedFramesetter = nil
            self.cachedResolvedAttributed = nil
            self.cachedDrawFrame = nil
            self.cachedDrawFrameSize = .zero
            self.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func containsLinkAttribute(in text: NSAttributedString) -> Bool {
        guard text.length > 0 else { return false }
        var found = false
        text.enumerateAttribute(
            .link,
            in: NSRange(location: 0, length: text.length),
            options: []
        ) { val, _, stop in
            if val != nil {
                found = true
                stop.pointee = true
            }
        }
        return found
    }

    func configure(
        contentKey: String,
        attributedText: NSAttributedString,
        onTapLink: ((URL) -> Void)?,
        paragraphMenuHandler: NovelCoreTextParagraphMenuHandler? = nil
    ) {
        self.onTapLink = onTapLink
        self.paragraphMenuHandler = paragraphMenuHandler
        if self.contentKey != contentKey {
            self.contentKey = contentKey
            self.attributedText = attributedText
            self.cachedStyle = nil
            self.cachedFramesetter = nil
            self.cachedResolvedAttributed = nil
            self.cachedDrawFrame = nil
            self.cachedDrawFrameSize = .zero
            // Always scan links regardless of whether `onTapLink` is currently nil so delayed
            // link-handler binding activates cleanly without needing a contentKey change.
            self.hasLinks = Self.containsLinkAttribute(in: attributedText)
            setNeedsDisplay()
        } else if !hasLinks, onTapLink != nil, attributedText.length > 0 {
            // Handle links appended/updated on the same contentKey after initial layout.
            if Self.containsLinkAttribute(in: attributedText) {
                self.attributedText = attributedText
                self.cachedStyle = nil
                self.cachedFramesetter = nil
                self.cachedResolvedAttributed = nil
                self.cachedDrawFrame = nil
                self.cachedDrawFrameSize = .zero
                self.hasLinks = true
                setNeedsDisplay()
            }
        }

        let needsLinks = hasLinks && onTapLink != nil
        let needsMenu = paragraphMenuHandler != nil
        let shouldEnable = needsLinks || needsMenu
        if isUserInteractionEnabled != shouldEnable {
            isUserInteractionEnabled = shouldEnable
        }
        if needsLinks && linkTapRecognizer == nil {
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleLinkTap(_:)))
            tap.delegate = self
            addGestureRecognizer(tap)
            linkTapRecognizer = tap
        }
        if needsMenu && contextMenuInteraction == nil {
            let interaction = UIContextMenuInteraction(delegate: self)
            addInteraction(interaction)
            contextMenuInteraction = interaction
        } else if !needsMenu, let existing = contextMenuInteraction {
            removeInteraction(existing)
            contextMenuInteraction = nil
        }
    }

    private func ensureFramesetter() -> CTFramesetter? {
        guard attributedText.length > 0 else { return nil }
        let style = traitCollection.userInterfaceStyle
        if cachedStyle == style, let fs = cachedFramesetter {
            return fs
        }
        let resolved = NovelCoreTextEngine.resolvingDynamicColors(in: attributedText, traitCollection: traitCollection)
        let fs = CTFramesetterCreateWithAttributedString(resolved)
        cachedStyle = style
        cachedResolvedAttributed = resolved
        cachedFramesetter = fs
        return fs
    }

    private func makeDrawFrame(in size: CGSize) -> CTFrame? {
        guard size.width.isFinite, size.height.isFinite, size.width > 1, size.height > 1,
              let fs = ensureFramesetter() else {
            return nil
        }
        if let existing = cachedDrawFrame,
           abs(cachedDrawFrameSize.width - size.width) < 0.5,
           abs(cachedDrawFrameSize.height - size.height) < 0.5 {
            return existing
        }
        // Top of path = size.height (exact UIKit y = 0); extend bottom by 4pt so subpixel rounding
        // never drops the last line (while pagination already guarantees descenders sit inside size.height).
        let path = CGPath(
            rect: CGRect(x: 0, y: -4, width: size.width, height: size.height + 4),
            transform: nil
        )
        let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
        cachedDrawFrame = frame
        cachedDrawFrameSize = size
        return frame
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(),
              let frame = makeDrawFrame(in: bounds.size) else {
            return
        }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: 0, y: bounds.height)
        ctx.scaleBy(x: 1, y: -1)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point) else { return false }
        if paragraphMenuHandler != nil {
            return true
        }
        guard hasLinks, onTapLink != nil else { return false }
        return linkURL(at: point) != nil
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === linkTapRecognizer {
            guard hasLinks, onTapLink != nil else { return false }
            return linkURL(at: gestureRecognizer.location(in: self)) != nil
        }
        return true
    }

    private func paragraphHitTest(at point: CGPoint) -> ParagraphHit? {
        guard let frame = makeDrawFrame(in: bounds.size),
              let resolved = cachedResolvedAttributed,
              resolved.length > 0,
              let lines = CTFrameGetLines(frame) as? [CTLine],
              !lines.isEmpty else {
            return nil
        }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)

        struct LineMetrics {
            let range: NSRange
            let top: CGFloat
            let bottom: CGFloat
        }

        let ns = resolved.string as NSString
        var metrics: [LineMetrics] = []
        metrics.reserveCapacity(lines.count)
        for idx in 0..<lines.count {
            let line = lines[idx]
            let cfRange = CTLineGetStringRange(line)
            guard cfRange.length > 0 else { continue }
            let baselineY = origins[idx].y - 4
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let top = bounds.height - (baselineY + ascent)
            let bottom = bounds.height - (baselineY - descent)
            metrics.append(LineMetrics(
                range: NSRange(location: cfRange.location, length: cfRange.length),
                top: top,
                bottom: bottom
            ))
        }
        guard !metrics.isEmpty else { return nil }

        // Prefer the line directly under `point.y`, otherwise pick the closest non-empty line within 32pt.
        var matchedLine: LineMetrics?
        var bestDistance: CGFloat = .greatestFiniteMagnitude
        for item in metrics {
            let snippet = ns.substring(with: item.range).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !snippet.isEmpty else { continue }
            if point.y >= (item.top - 4) && point.y <= (item.bottom + 4) {
                matchedLine = item
                bestDistance = 0
                break
            }
            let dist = point.y < item.top ? (item.top - point.y) : (point.y - item.bottom)
            if dist < bestDistance {
                bestDistance = dist
                matchedLine = item
            }
        }
        guard let hitLine = matchedLine, bestDistance <= 32 else { return nil }

        let safeLoc = min(max(0, hitLine.range.location), max(0, ns.length - 1))
        var paraRange = ns.paragraphRange(for: NSRange(location: safeLoc, length: 0))
        while paraRange.length > 0 {
            let tail = ns.character(at: paraRange.location + paraRange.length - 1)
            if tail == 0x0A || tail == 0x0D {
                paraRange.length -= 1
            } else {
                break
            }
        }
        guard paraRange.length > 0 else { return nil }
        let paraText = ns.substring(with: paraRange).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !paraText.isEmpty else { return nil }

        let paraEnd = paraRange.location + paraRange.length
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = CGFloat.leastNormalMagnitude
        for item in metrics {
            let lineStart = item.range.location
            let lineEnd = item.range.location + item.range.length
            if lineEnd > paraRange.location && lineStart < paraEnd {
                minY = min(minY, item.top)
                maxY = max(maxY, item.bottom)
            }
        }
        guard minY.isFinite && maxY.isFinite && maxY > minY else { return nil }

        let paraRect = CGRect(
            x: 0,
            y: max(0, floor(minY)),
            width: bounds.width,
            height: max(18, ceil(maxY - minY))
        )
        let paraAttributed = resolved.attributedSubstring(from: paraRange)
        return ParagraphHit(text: paraText, attributed: paraAttributed, rect: paraRect, touchPoint: point)
    }

    private func makeParagraphTargetedPreview(for hit: ParagraphHit) -> UITargetedPreview? {
        guard window != nil, let handler = paragraphMenuHandler else { return nil }
        let maxDisplayHeight: CGFloat = 240
        let measuredH = NovelCoreTextEngine.measureHeight(attributed: hit.attributed, width: bounds.width)
        let naturalHeight = max(hit.rect.height, measuredH)
        let isTruncated = naturalHeight > maxDisplayHeight
        let displayHeight = min(naturalHeight, maxDisplayHeight)

        let bgColor = handler.backgroundColor()
        let card = NovelCoreTextParagraphPreviewCard(
            attributedText: hit.attributed,
            textWidth: bounds.width,
            displayHeight: displayHeight,
            horizontalPadding: 12,
            verticalPadding: 10,
            backgroundColor: bgColor,
            interfaceStyle: handler.interfaceStyle,
            isVerticallyTruncated: isTruncated
        )

        let targetCenterY: CGFloat
        if isTruncated {
            let halfH = displayHeight * 0.5
            targetCenterY = min(max(hit.touchPoint.y, hit.rect.minY + halfH), hit.rect.maxY - halfH)
        } else {
            targetCenterY = hit.rect.midY
        }

        let params = UIPreviewParameters()
        params.backgroundColor = bgColor
        params.visiblePath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 14)
        let target = UIPreviewTarget(
            container: self,
            center: CGPoint(x: bounds.midX, y: targetCenterY)
        )
        return UITargetedPreview(view: card, parameters: params, target: target)
    }

    // MARK: UIContextMenuInteractionDelegate

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let handler = paragraphMenuHandler,
              let hit = paragraphHitTest(at: location),
              let menu = handler.makeMenu(hit.text) else {
            return nil
        }
        activeMenuHit = hit
        handler.onInteractionTriggered()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            menu
        }
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        guard let hit = activeMenuHit else { return nil }
        return makeParagraphTargetedPreview(for: hit)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        guard let hit = activeMenuHit else { return nil }
        return makeParagraphTargetedPreview(for: hit)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        paragraphMenuHandler?.onInteractionTriggered()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        paragraphMenuHandler?.onInteractionTriggered()
        if let animator {
            animator.addCompletion { [weak self] in
                self?.activeMenuHit = nil
            }
        } else {
            activeMenuHit = nil
        }
    }

    private func linkAttribute(at utf16Index: Int) -> URL? {
        guard utf16Index >= 0, utf16Index < attributedText.length else { return nil }
        if let url = attributedText.attribute(.link, at: utf16Index, effectiveRange: nil) as? URL {
            return url
        }
        if let urlStr = attributedText.attribute(.link, at: utf16Index, effectiveRange: nil) as? String,
           let url = URL(string: urlStr) {
            return url
        }
        return nil
    }

    private func linkURL(at point: CGPoint) -> URL? {
        guard let frame = makeDrawFrame(in: bounds.size),
              let lines = CTFrameGetLines(frame) as? [CTLine],
              !lines.isEmpty else {
            return nil
        }
        var origins = Array(repeating: CGPoint.zero, count: lines.count)
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: lines.count), &origins)
        let ctY = bounds.height - point.y

        for idx in 0..<lines.count {
            let line = lines[idx]
            let origin = origins[idx]
            // Line origins from CTFrameGetLineOrigins are relative to the path's bounding-box origin (y = -4).
            let baselineY = origin.y - 4
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            var leading: CGFloat = 0
            let lineW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            if ctY >= (baselineY - descent - 4) && ctY <= (baselineY + ascent + 4) {
                let relX = point.x - origin.x
                guard relX >= -4 && relX <= lineW + 4 else { continue }
                let lineRange = CTLineGetStringRange(line)
                guard lineRange.length > 0 else { continue }
                let lineStart = lineRange.location
                let lineEnd = lineRange.location + lineRange.length
                let clampedX = min(max(0, relX), lineW)
                let strIdx = CTLineGetStringIndexForPosition(line, CGPoint(x: clampedX, y: 0))
                guard strIdx != kCFNotFound else { continue }

                if strIdx >= lineStart && strIdx < lineEnd {
                    let charStartX = CTLineGetOffsetForStringIndex(line, strIdx, nil)
                    if relX >= charStartX - 4, let url = linkAttribute(at: strIdx) {
                        return url
                    }
                }

                // CoreText returns the trailing caret index (`lineEnd` or next non-link index) when tapping
                // the right half of a character; fall back to `strIdx - 1` within that character's bounds.
                let prevIdx = strIdx - 1
                if prevIdx >= lineStart && prevIdx < lineEnd {
                    let prevStartX = CTLineGetOffsetForStringIndex(line, prevIdx, nil)
                    let prevEndX = CTLineGetOffsetForStringIndex(line, strIdx, nil)
                    let minX = min(prevStartX, prevEndX) - 4
                    let maxX = max(prevStartX, prevEndX) + 4
                    if relX >= minX && relX <= maxX, let url = linkAttribute(at: prevIdx) {
                        return url
                    }
                }
            }
        }
        return nil
    }

    @objc private func handleLinkTap(_ gesture: UITapGestureRecognizer) {
        let loc = gesture.location(in: self)
        if let url = linkURL(at: loc) {
            onTapLink?(url)
        }
    }
}
