import AppKit
import CoreText
import PixAPCore
import SwiftUI

// MARK: - CoreText Exact Two-Column Paginated Book Spread Engine (macOS 26)

/// Cohesive AppKit + CoreText exact pagination engine for macOS Two-Column Book Spread reading.
/// Guarantees zero in-page vertical scrolling, zero ellipsis truncation, and zero half-line clipping:
/// every column fits cleanly inside the live window geometry and splits oversized paragraphs along
/// exact CoreText line boundaries onto the next column/page.
enum MacNovelPageSlice: Identifiable, @unchecked Sendable {
    case header(id: String, title: String, subtitle: String?, author: String?, meta: String?, measuredHeight: CGFloat)
    case chapter(id: String, sourceBlockID: Int, title: String, originalTitle: String?, measuredHeight: CGFloat)
    case prose(
        id: String,
        sourceBlockID: Int,
        attributed: NSAttributedString,
        measuredHeight: CGFloat,
        plainOriginal: String,
        translatedText: String?
    )
    case pixivImage(id: String, sourceBlockID: Int, illustId: Int, pageIndex: Int, previewURL: String?, displayHeight: CGFloat)
    case uploadedImage(id: String, sourceBlockID: Int, imageId: String, url: String, displayHeight: CGFloat)
    case episodeFooter(id: String)

    var id: String {
        switch self {
        case let .header(id, _, _, _, _, _): return id
        case let .chapter(id, _, _, _, _): return id
        case let .prose(id, _, _, _, _, _): return id
        case let .pixivImage(id, _, _, _, _, _): return id
        case let .uploadedImage(id, _, _, _, _): return id
        case let .episodeFooter(id): return id
        }
    }

    var sourceBlockID: Int? {
        switch self {
        case let .chapter(_, bid, _, _, _): return bid
        case let .prose(_, bid, _, _, _, _): return bid
        case let .pixivImage(_, bid, _, _, _, _): return bid
        case let .uploadedImage(_, bid, _, _, _): return bid
        case .header, .episodeFooter: return nil
        }
    }
}

struct MacNovelRenderedPage: Identifiable, @unchecked Sendable {
    let id: Int
    let slices: [MacNovelPageSlice]

    var sourceBlockIDs: [Int] {
        var seen = Set<Int>()
        var out: [Int] = []
        for slice in slices {
            if let bid = slice.sourceBlockID, seen.insert(bid).inserted {
                out.append(bid)
            }
        }
        return out
    }
}

enum MacNovelCoreTextPaginator {
    struct Config {
        let columnWidth: CGFloat
        let columnHeight: CGFloat
        let fontFamily: String
        let fontSize: Double
        let isBold: Bool
        let lineSpacingMultiplier: Double
        let paragraphSpacing: CGFloat
        let firstLineIndent: Bool
        let theme: MacNovelTheme
        let showTranslation: Bool
    }

    static func paginate(
        document: MacNovelParsedDocument,
        title: String,
        translatedTitle: String?,
        author: String?,
        metaLine: String?,
        translatedChapters: [Int: String],
        translatedBlocks: [Int: String],
        hasEpisodeNav: Bool,
        config: Config
    ) -> [MacNovelRenderedPage] {
        let colW = max(180, floor(config.columnWidth))
        let colH = max(180, floor(config.columnHeight))
        let sliceGap = max(8, config.paragraphSpacing)

        let bodyFont = MacNovelFontResolver.nsFont(family: config.fontFamily, size: config.fontSize, bold: config.isBold)
        let extraLineSpacing = CGFloat(max(2, (config.lineSpacingMultiplier - 1.0) * config.fontSize))
        let headingFont = MacNovelFontResolver.nsFont(family: config.fontFamily, size: config.fontSize + 4, bold: true)
        let captionFont = NSFont.systemFont(ofSize: 12)

        var pages: [MacNovelRenderedPage] = []
        var currentSlices: [MacNovelPageSlice] = []
        var usedHeight: CGFloat = 0
        var serial = 0

        func commitPage() {
            guard !currentSlices.isEmpty else { return }
            pages.append(MacNovelRenderedPage(id: pages.count, slices: currentSlices))
            currentSlices.removeAll(keepingCapacity: true)
            usedHeight = 0
        }

        func appendSlice(_ slice: MacNovelPageSlice, height: CGFloat) {
            let gap: CGFloat = currentSlices.isEmpty ? 0 : sliceGap
            currentSlices.append(slice)
            usedHeight += gap + height
        }

        // Page 0 header banner — budget exact measured height so nothing is ever clipped.
        let primaryTitle = (config.showTranslation ? translatedTitle : nil) ?? title
        let subtitle: String? = (config.showTranslation && translatedTitle != nil && translatedTitle != title) ? title : nil
        let headerH = measureHeaderHeight(
            primaryTitle: primaryTitle,
            subtitle: subtitle,
            author: author,
            metaLine: metaLine,
            fontFamily: config.fontFamily,
            fontSize: config.fontSize,
            width: colW
        )
        let budgetedHeaderH = min(headerH, colH)
        appendSlice(
            .header(id: "header-0", title: primaryTitle, subtitle: subtitle, author: author, meta: metaLine, measuredHeight: budgetedHeaderH),
            height: budgetedHeaderH
        )
        if budgetedHeaderH >= colH * 0.85 {
            commitPage()
        }

        for block in document.blocks {
            switch block {
            case let .chapter(id, chapTitle, _, _):
                let displayChap = (config.showTranslation ? translatedChapters[id] : nil) ?? chapTitle
                let origSub = (config.showTranslation && translatedChapters[id] != nil && translatedChapters[id] != chapTitle) ? chapTitle : nil
                let subH: CGFloat = origSub.map { 4 + measurePlainHeight($0, font: captionFont, lineSpacing: 2, width: colW) } ?? 0
                let chapH = ceil(measurePlainHeight(displayChap, font: headingFont, lineSpacing: 4, width: colW) + subH + 14)
                let needed = (currentSlices.isEmpty ? 0 : sliceGap) + chapH
                if !currentSlices.isEmpty && usedHeight + needed > colH {
                    commitPage()
                }
                serial += 1
                appendSlice(
                    .chapter(id: "ch-\(id)-\(serial)", sourceBlockID: id, title: displayChap, originalTitle: origSub, measuredHeight: chapH),
                    height: chapH
                )

            case .pageBreak:
                if usedHeight > colH * 0.82 {
                    commitPage()
                }

            case let .paragraph(id, lines, plainText, segments, _):
                let translated = config.showTranslation
                    ? MacNovelParsedDocument.resolvedTranslation(for: segments, translatedBlocks: translatedBlocks)
                    : nil
                let fullAttr: NSAttributedString
                if let translated, !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    fullAttr = buildPlainNSAttributed(
                        text: translated.trimmingCharacters(in: .whitespacesAndNewlines),
                        font: bodyFont,
                        color: config.theme.primaryNSColor,
                        extraLineSpacing: extraLineSpacing,
                        firstLineIndent: config.firstLineIndent
                    )
                } else {
                    fullAttr = buildRunsNSAttributed(
                        runs: lines.flatMap { $0 },
                        font: bodyFont,
                        color: config.theme.primaryNSColor,
                        secondaryColor: config.theme.secondaryNSColor,
                        extraLineSpacing: extraLineSpacing,
                        firstLineIndent: config.firstLineIndent
                    )
                }

                // Pre-build an un-indented version once so continuation slices are measured with the
                // EXACT un-indented framesetter before committing (zero post-measure height overflow).
                let unindentedAttr: NSAttributedString = config.firstLineIndent
                    ? strippingFirstLineIndent(from: fullAttr)
                    : fullAttr

                let nsText = fullAttr.string as NSString
                let totalLen = nsText.length
                guard totalLen > 0 else { continue }
                let firstFramesetter = CTFramesetterCreateWithAttributedString(fullAttr)
                let contFramesetter = config.firstLineIndent
                    ? CTFramesetterCreateWithAttributedString(unindentedAttr)
                    : firstFramesetter
                var offset = 0

                while offset < totalLen {
                    let topGap: CGFloat = currentSlices.isEmpty ? 0 : sliceGap
                    let remaining = colH - usedHeight - topGap
                    let isContinuation = offset > 0
                    let activeAttr = isContinuation ? unindentedAttr : fullAttr
                    let activeFS = isContinuation ? contFramesetter : firstFramesetter

                    guard let fitted = nextFittedSlice(
                        framesetter: activeFS,
                        nsText: nsText,
                        totalLength: totalLen,
                        offset: offset,
                        width: colW,
                        maxHeight: remaining,
                        forceAtLeastOneLine: currentSlices.isEmpty
                    ) else {
                        if !currentSlices.isEmpty {
                            commitPage()
                            continue
                        } else {
                            // Emergency UTF-16 grapheme-safe single-sequence advance so no text is ever dropped.
                            let safeRange = nsText.rangeOfComposedCharacterSequence(at: offset)
                            let sliceAttr = activeAttr.attributedSubstring(from: safeRange)
                            let sliceH = exactRenderedHeight(for: sliceAttr, width: colW)
                            serial += 1
                            appendSlice(
                                .prose(
                                    id: "p-\(id)-\(serial)",
                                    sourceBlockID: id,
                                    attributed: sliceAttr,
                                    measuredHeight: sliceH,
                                    plainOriginal: plainText,
                                    translatedText: translated
                                ),
                                height: sliceH
                            )
                            offset = safeRange.location + safeRange.length
                            if offset < totalLen { commitPage() }
                            continue
                        }
                    }

                    let sliceStart = offset
                    let sliceEnd = min(totalLen, offset + fitted.length)
                    let subRange = NSRange(location: sliceStart, length: max(1, sliceEnd - sliceStart))
                    let sliceAttr = activeAttr.attributedSubstring(from: subRange)
                    // Use exact suggest-size height (+2pt safety) so `MacCoreTextSliceNSView` never drops the last line.
                    let sliceH = exactRenderedHeight(for: sliceAttr, width: colW)

                    if !currentSlices.isEmpty && usedHeight + topGap + sliceH > colH + 0.5 {
                        commitPage()
                        continue
                    }

                    serial += 1
                    appendSlice(
                        .prose(
                            id: "p-\(id)-\(serial)",
                            sourceBlockID: id,
                            attributed: sliceAttr,
                            measuredHeight: sliceH,
                            plainOriginal: plainText,
                            translatedText: translated
                        ),
                        height: sliceH
                    )

                    let safeNextStep = nsText.rangeOfComposedCharacterSequence(at: sliceStart)
                    offset = max(sliceEnd, safeNextStep.location + safeNextStep.length)
                    while offset < totalLen && nsText.character(at: offset) == 0x0A {
                        offset += 1
                    }
                    if offset < totalLen {
                        commitPage()
                    }
                }

            case let .pixivImage(id, illustId, pageIndex, previewURL):
                let displayH = floor(min(220, max(120, colH * 0.42)))
                let totalSliceH = displayH + 22
                let needed = (currentSlices.isEmpty ? 0 : sliceGap) + totalSliceH
                if !currentSlices.isEmpty && usedHeight + needed > colH {
                    commitPage()
                }
                serial += 1
                appendSlice(
                    .pixivImage(
                        id: "img-\(id)-\(serial)",
                        sourceBlockID: id,
                        illustId: illustId,
                        pageIndex: pageIndex,
                        previewURL: previewURL,
                        displayHeight: displayH
                    ),
                    height: totalSliceH
                )

            case let .uploadedImage(id, imageId, url):
                let displayH = floor(min(230, max(120, colH * 0.44)))
                let needed = (currentSlices.isEmpty ? 0 : sliceGap) + displayH
                if !currentSlices.isEmpty && usedHeight + needed > colH {
                    commitPage()
                }
                serial += 1
                appendSlice(
                    .uploadedImage(
                        id: "uimg-\(id)-\(serial)",
                        sourceBlockID: id,
                        imageId: imageId,
                        url: url,
                        displayHeight: displayH
                    ),
                    height: displayH
                )
            }
        }

        if hasEpisodeNav {
            let footerH: CGFloat = 64
            if !currentSlices.isEmpty && usedHeight + sliceGap + footerH > colH {
                commitPage()
            }
            appendSlice(.episodeFooter(id: "episode-footer"), height: footerH)
        }

        commitPage()
        if pages.isEmpty {
            pages.append(MacNovelRenderedPage(id: 0, slices: []))
        }
        return pages
    }

    // MARK: - CoreText Helpers

    private static func strippingFirstLineIndent(from attr: NSAttributedString) -> NSAttributedString {
        guard attr.length > 0 else { return attr }
        let mutable = NSMutableAttributedString(attributedString: attr)
        mutable.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: mutable.length)) { value, range, _ in
            if let existing = value as? NSParagraphStyle,
               existing.firstLineHeadIndent > 0,
               let copied = existing.mutableCopy() as? NSMutableParagraphStyle {
                copied.firstLineHeadIndent = 0
                mutable.addAttribute(.paragraphStyle, value: copied, range: range)
            }
        }
        return mutable
    }

    private static func nextFittedSlice(
        framesetter: CTFramesetter,
        nsText: NSString,
        totalLength: Int,
        offset: Int,
        width: CGFloat,
        maxHeight: CGFloat,
        forceAtLeastOneLine: Bool
    ) -> (length: Int, height: CGFloat)? {
        guard offset < totalLength else { return nil }
        // Reserve 2pt margin so exactRenderedHeight (+2pt) always fits inside `maxHeight`.
        let safeMaxH = floor(maxHeight - 2)
        if safeMaxH <= 4 && !forceAtLeastOneLine { return nil }

        let probeH = max(safeMaxH, forceAtLeastOneLine ? 240 : 1)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: probeH), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
        let visibleRange = CTFrameGetVisibleStringRange(frame)
        guard visibleRange.length > 0 else { return nil }

        let lines = CTFrameGetLines(frame) as NSArray
        let lineCount = lines.count
        guard lineCount > 0 else { return nil }

        if safeMaxH <= 4 && forceAtLeastOneLine {
            let firstLine = lines.object(at: 0) as! CTLine
            let r = CTLineGetStringRange(firstLine)
            let len = max(1, r.length)
            let h = exactFrameHeight(for: framesetter, range: CFRange(location: offset, length: len), width: width)
            return (len, h)
        }

        // Verify with CTFramesetterSuggestFrameSizeWithConstraints so measurement & render agree 100%.
        let fullVisibleH = exactFrameHeight(for: framesetter, range: CFRange(location: offset, length: visibleRange.length), width: width)
        if fullVisibleH <= safeMaxH {
            return (visibleRange.length, fullVisibleH)
        }

        // Binary-trim line count until exact suggest-size fits inside `safeMaxH`.
        var lo = 1
        var hi = lineCount
        var bestCount = 0
        var bestLen = 0
        var bestH: CGFloat = 0
        while lo <= hi {
            let mid = (lo + hi) / 2
            let line = lines.object(at: mid - 1) as! CTLine
            let r = CTLineGetStringRange(line)
            let candidateLen = (r.location + r.length) - offset
            guard candidateLen > 0 else { break }
            let h = exactFrameHeight(for: framesetter, range: CFRange(location: offset, length: candidateLen), width: width)
            if h <= safeMaxH {
                bestCount = mid
                bestLen = candidateLen
                bestH = h
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }

        if bestCount == 0 {
            if !forceAtLeastOneLine { return nil }
            let firstLine = lines.object(at: 0) as! CTLine
            let r = CTLineGetStringRange(firstLine)
            let len = max(1, r.length)
            let h = exactFrameHeight(for: framesetter, range: CFRange(location: offset, length: len), width: width)
            return (len, h)
        }
        return (bestLen, bestH)
    }

    private static func exactFrameHeight(for framesetter: CTFramesetter, range: CFRange, width: CGFloat) -> CGFloat {
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            range,
            nil,
            CGSize(width: width, height: 100_000),
            nil
        )
        return ceil(max(1, size.height))
    }

    private static func exactRenderedHeight(for attr: NSAttributedString, width: CGFloat) -> CGFloat {
        let fs = CTFramesetterCreateWithAttributedString(attr)
        // +2pt buffer guarantees CTFramesetterCreateFrame at render time always includes every single line.
        return exactFrameHeight(for: fs, range: CFRange(location: 0, length: attr.length), width: width) + 2
    }

    private static func measurePlainHeight(_ text: String, font: NSFont, lineSpacing: CGFloat, width: CGFloat) -> CGFloat {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        let attr = NSAttributedString(string: text, attributes: [.font: font, .paragraphStyle: para])
        return exactRenderedHeight(for: attr, width: width)
    }

    private static func measureHeaderHeight(
        primaryTitle: String,
        subtitle: String?,
        author: String?,
        metaLine: String?,
        fontFamily: String,
        fontSize: Double,
        width: CGFloat
    ) -> CGFloat {
        let titleFont = MacNovelFontResolver.nsFont(family: fontFamily, size: min(30, fontSize + 7), bold: true)
        var h = measurePlainHeight(primaryTitle, font: titleFont, lineSpacing: 4, width: width)
        if let subtitle, !subtitle.isEmpty {
            h += 8 + measurePlainHeight(subtitle, font: NSFont.systemFont(ofSize: 13), lineSpacing: 2, width: width)
        }
        if author != nil || metaLine != nil {
            h += 24
        }
        h += 24
        return ceil(h)
    }

    private static func buildPlainNSAttributed(
        text: String,
        font: NSFont,
        color: NSColor,
        extraLineSpacing: CGFloat,
        firstLineIndent: Bool
    ) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = extraLineSpacing
        para.lineBreakMode = .byWordWrapping
        if firstLineIndent {
            para.firstLineHeadIndent = font.pointSize * 2.0
        }
        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: para,
            ]
        )
    }

    private static func buildRunsNSAttributed(
        runs: [MacNovelInlineRun],
        font: NSFont,
        color: NSColor,
        secondaryColor: NSColor,
        extraLineSpacing: CGFloat,
        firstLineIndent: Bool
    ) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = extraLineSpacing
        para.lineBreakMode = .byWordWrapping
        if firstLineIndent {
            para.firstLineHeadIndent = font.pointSize * 2.0
        }
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para,
        ]
        let rubyFont = NSFont.systemFont(ofSize: max(10, font.pointSize * 0.68))
        let result = NSMutableAttributedString()
        for run in runs {
            switch run {
            case let .text(s):
                result.append(NSAttributedString(string: s, attributes: baseAttrs))
            case let .ruby(base, reading):
                result.append(NSAttributedString(string: base, attributes: baseAttrs))
                if !reading.isEmpty {
                    result.append(NSAttributedString(string: "（\(reading)）", attributes: [
                        .font: rubyFont,
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: para,
                    ]))
                }
            case let .link(title, _):
                result.append(NSAttributedString(string: title, attributes: [
                    .font: font,
                    .foregroundColor: NSColor.controlAccentColor,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .paragraphStyle: para,
                ]))
            case let .pageJump(page):
                result.append(NSAttributedString(string: " [P\(page)] ", attributes: [
                    .font: font,
                    .foregroundColor: NSColor.controlAccentColor,
                    .paragraphStyle: para,
                ]))
            }
        }
        return result
    }
}

// MARK: - CoreText NSView Renderer (Zero Truncation / Exact Line Fit)

private final class MacCoreTextSliceNSView: NSView {
    var attributedText: NSAttributedString = NSAttributedString() {
        didSet {
            cachedFrame = nil
            needsDisplay = true
        }
    }
    private var cachedFrame: CTFrame?
    private var cachedSize: CGSize = .zero

    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, attributedText.length > 0 else { return }
        if cachedFrame == nil || cachedSize != bounds.size {
            cachedSize = bounds.size
            let fs = CTFramesetterCreateWithAttributedString(attributedText)
            let path = CGPath(rect: CGRect(origin: .zero, size: bounds.size), transform: nil)
            cachedFrame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: attributedText.length), path, nil)
        }
        guard let frame = cachedFrame else { return }
        ctx.saveGState()
        ctx.textMatrix = .identity
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}

private struct MacNovelCoreTextSliceView: NSViewRepresentable {
    let attributedText: NSAttributedString

    func makeNSView(context: Context) -> MacCoreTextSliceNSView {
        let view = MacCoreTextSliceNSView()
        view.attributedText = attributedText
        return view
    }

    func updateNSView(_ nsView: MacCoreTextSliceNSView, context: Context) {
        if !nsView.attributedText.isEqual(to: attributedText) {
            nsView.attributedText = attributedText
        }
    }
}

// MARK: - Scoped Spread-Only Wheel / Trackpad Paging Catcher

/// Anchors a scroll-wheel monitor STRICTLY to this view's own `NSWindow` and bounds so scrolling
/// the TOC sidebar, right Inspector, main NavigationSplitView sidebar, Popovers, Sheets, or other
/// open novel windows is NEVER hijacked, and ignores inertial momentum events to prevent multi-skip.
private struct MacNovelScopedWheelCatcher: NSViewRepresentable {
    let onTurnPage: (Int) -> Void

    func makeNSView(context: Context) -> ScopedWheelHostNSView {
        let v = ScopedWheelHostNSView()
        v.onTurnPage = onTurnPage
        return v
    }

    func updateNSView(_ nsView: ScopedWheelHostNSView, context: Context) {
        nsView.onTurnPage = onTurnPage
    }

    final class ScopedWheelHostNSView: NSView {
        var onTurnPage: ((Int) -> Void)?
        private var monitor: Any?
        private var lastTurnTime: CFAbsoluteTime = 0
        private var didTurnInCurrentGesture = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                installMonitorIfNeeded()
            } else {
                removeMonitor()
            }
        }

        deinit {
            removeMonitor()
        }

        private func installMonitorIfNeeded() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let myWindow = self.window, myWindow.isKeyWindow, event.window === myWindow else {
                    return event
                }
                // Strictly verify pointer is inside this spread canvas's own bounds (excludes sidebar, TOC, inspector, bars).
                let localPt = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(localPt) else {
                    return event
                }
                // Ignore inertial momentum phase completely so a brisk trackpad flick never skips multiple spreads.
                if !event.momentumPhase.isEmpty {
                    return nil
                }
                if event.phase == .began || event.phase == .mayBegin {
                    self.didTurnInCurrentGesture = false
                }
                if event.phase == .ended || event.phase == .cancelled {
                    self.didTurnInCurrentGesture = false
                    return nil
                }
                if self.didTurnInCurrentGesture && event.hasPreciseScrollingDeltas {
                    return nil
                }

                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                let dominantDelta = abs(dx) >= abs(dy) ? -dx : -dy
                let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 22 : 1.5
                guard abs(dominantDelta) >= threshold else { return nil }

                let now = CFAbsoluteTimeGetCurrent()
                guard now - self.lastTurnTime >= 0.34 else { return nil }
                self.lastTurnTime = now
                if event.hasPreciseScrollingDeltas {
                    self.didTurnInCurrentGesture = true
                }
                let delta = dominantDelta > 0 ? 1 : -1
                DispatchQueue.main.async { [weak self] in
                    self?.onTurnPage?(delta)
                }
                return nil
            }
        }

        private func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }
    }
}

// MARK: - Two-Column Paginated Book Spread View

struct MacNovelPaginatedSpreadView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let novelId: Int
    let theme: MacNovelTheme
    let settings: AppSettingsStore
    let novel: PixivNovel?
    let webData: PixivNovelWebResponse?
    let document: MacNovelParsedDocument
    let resolvedTitle: String
    let showTranslation: Bool
    let canTranslate: Bool
    let translatedTitle: String?
    let translatedChapters: [Int: String]
    let translatedBlocks: [Int: String]
    let translationRevision: Int
    let prevEpisode: (id: Int, title: String)?
    let nextEpisode: (id: Int, title: String)?
    @Binding var pendingJumpBlockId: Int?
    @Binding var pageTurnCommand: (id: UUID, delta: Int)?
    let onVisibleWindowChanged: (_ visibleBlockIDs: Set<Int>, _ anchorBlockID: Int, _ progressRatio: Double) -> Void
    let onSelectEpisode: (Int) -> Void
    let onRetranslateBlock: (Int, String) -> Void

    @State private var pages: [MacNovelRenderedPage] = []
    @State private var currentSpreadIndex: Int = 0
    @State private var anchorBlockId: Int = 1
    @State private var isSpreadTwoColumns: Bool = true
    @State private var lastLayoutSignature: String = ""
    @State private var lastSizeSignature: String = ""
    @State private var lastTypographySignature: String = ""
    @State private var resizeDebounceTask: Task<Void, Never>?
    @State private var hoverLeftEdge: Bool = false
    @State private var hoverRightEdge: Bool = false

    private var pagesPerSpread: Int { isSpreadTwoColumns ? 2 : 1 }
    private var totalSpreads: Int {
        max(1, Int(ceil(Double(max(1, pages.count)) / Double(pagesPerSpread))))
    }

    var body: some View {
        GeometryReader { geo in
            let safeW = max(320, geo.size.width)
            let safeH = max(320, geo.size.height)
            let hPad = MacNovelFontResolver.horizontalPadding(for: settings.novelMarginPreset)
            let footerBarH: CGFloat = 44
            let topPad: CGFloat = 24
            let bottomPad: CGFloat = 14
            let edgeButtonGutter: CGFloat = 44
            let usableW = max(240, safeW - (hPad + edgeButtonGutter) * 2)
            let twoCols = usableW >= 680
            let centerGutter: CGFloat = twoCols ? 48 : 0
            let colW = twoCols ? floor((usableW - centerGutter) / 2) : min(680, usableW)
            let colH = max(200, floor(safeH - topPad - bottomPad - footerBarH))
            let sizeSig = "\(Int(colW))x\(Int(colH))x\(twoCols ? 2 : 1)"
            let typographySig = "\(Int(settings.novelFontSize * 10))|\(Int(settings.novelLineSpacing * 100))|\(Int(settings.novelParagraphSpacing))"
            let layoutSig = "\(novelId)|\(document.blocks.count)|\(sizeSig)|\(settings.novelReaderFontFamily)|\(typographySig)|\(settings.novelBoldText ? 1 : 0)|\(settings.novelFirstLineIndent ? 1 : 0)|\(showTranslation ? 1 : 0)|\(translationRevision)|\(theme.rawValue)|\(prevEpisode?.id ?? 0)|\(nextEpisode?.id ?? 0)"

            VStack(spacing: 0) {
                ZStack {
                    // Scoped wheel catcher covers ONLY the book spread area (never TOC/Inspector/sidebars/bars).
                    MacNovelScopedWheelCatcher { delta in
                        turnSpread(by: delta, allowEpisodeSwitch: false)
                    }

                    // Book spread canvas (strictly non-scrolling, exact CoreText fit)
                    HStack(alignment: .top, spacing: 0) {
                        if pages.isEmpty {
                            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            let leftIdx = currentSpreadIndex * pagesPerSpread
                            let rightIdx = leftIdx + 1

                            if pages.indices.contains(leftIdx) {
                                pageColumnView(pages[leftIdx], width: colW, height: colH)
                            } else {
                                Color.clear.frame(width: colW, height: colH)
                            }

                            if twoCols {
                                ZStack {
                                    Rectangle()
                                        .fill(theme.dividerColor.opacity(0.7))
                                        .frame(width: 1)
                                }
                                .frame(width: centerGutter, height: colH)

                                if pages.indices.contains(rightIdx) {
                                    pageColumnView(pages[rightIdx], width: colW, height: colH)
                                } else {
                                    Color.clear.frame(width: colW, height: colH)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .padding(.top, topPad)
                    .padding(.bottom, bottomPad)

                    // Left / Right edge page-turn hit zones
                    HStack {
                        edgeTurnButton(direction: -1, hovered: $hoverLeftEdge)
                        Spacer()
                        edgeTurnButton(direction: 1, hovered: $hoverRightEdge)
                    }
                    .padding(.horizontal, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomPaginationBar
                    .frame(height: footerBarH)
            }
            .onAppear {
                if let initialJump = pendingJumpBlockId {
                    anchorBlockId = initialJump
                    pendingJumpBlockId = nil
                }
                lastSizeSignature = sizeSig
                lastTypographySignature = typographySig
                recomputePages(colW: colW, colH: colH, twoCols: twoCols, signature: layoutSig)
            }
            .onDisappear {
                resizeDebounceTask?.cancel()
                resizeDebounceTask = nil
            }
            .onChange(of: layoutSig) { _, nextSig in
                let shouldDebounce = (sizeSig != lastSizeSignature || typographySig != lastTypographySignature) && !pages.isEmpty
                lastSizeSignature = sizeSig
                lastTypographySignature = typographySig
                resizeDebounceTask?.cancel()
                if shouldDebounce {
                    resizeDebounceTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 90_000_000)
                        guard !Task.isCancelled else { return }
                        recomputePages(colW: colW, colH: colH, twoCols: twoCols, signature: nextSig)
                    }
                } else {
                    recomputePages(colW: colW, colH: colH, twoCols: twoCols, signature: nextSig)
                }
            }
            .onChange(of: pendingJumpBlockId) { _, targetBlockId in
                guard let targetBlockId else { return }
                jumpToBlock(targetBlockId)
                pendingJumpBlockId = nil
            }
            .onChange(of: pageTurnCommand?.id) { _, _ in
                guard let cmd = pageTurnCommand else { return }
                turnSpread(by: cmd.delta, allowEpisodeSwitch: true)
                pageTurnCommand = nil
            }
        }
    }

    // MARK: - Single Page Column Renderer

    @ViewBuilder
    private func pageColumnView(_ page: MacNovelRenderedPage, width: CGFloat, height: CGFloat) -> some View {
        let sliceGap = CGFloat(max(8, settings.novelParagraphSpacing + 6))
        VStack(alignment: .leading, spacing: sliceGap) {
            ForEach(page.slices) { slice in
                sliceView(slice, width: width)
            }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private func sliceView(_ slice: MacNovelPageSlice, width: CGFloat) -> some View {
        switch slice {
        case let .header(_, title, subtitle, author, meta, measuredHeight):
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(
                        size: min(30, settings.novelFontSize + 7),
                        weight: .bold,
                        design: settings.novelReaderFontFamily == "serif" ? .serif : .default
                    ))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if author != nil || meta != nil {
                    HStack(spacing: 8) {
                        if let author {
                            Text(author).font(.caption.weight(.medium)).foregroundStyle(theme.secondaryTextColor)
                        }
                        if let meta {
                            Text("·").foregroundStyle(theme.secondaryTextColor)
                            Text(meta).font(.caption.monospacedDigit()).foregroundStyle(theme.secondaryTextColor)
                        }
                    }
                }
                Divider().overlay(theme.dividerColor).padding(.top, 4)
            }
            .frame(maxHeight: measuredHeight, alignment: .topLeading)
            .clipped()

        case let .chapter(_, _, title, origTitle, _):
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(MacNovelFontResolver.headingFont(family: settings.novelReaderFontFamily, size: settings.novelFontSize))
                    .foregroundStyle(theme.primaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                if let origTitle {
                    Text(origTitle)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 6)

        case let .prose(_, bid, attributed, measuredHeight, plainOriginal, translatedText):
            MacNovelCoreTextSliceView(attributedText: attributed)
                .frame(width: width, height: max(1, measuredHeight), alignment: .topLeading)
                .contextMenu {
                    if canTranslate {
                        Button {
                            onRetranslateBlock(bid, plainOriginal)
                        } label: {
                            Label(appState.l10n("retranslate_paragraph", fallback: "重新翻译此段"), systemImage: "arrow.clockwise")
                        }
                    }
                    Button {
                        copyText(plainOriginal)
                    } label: {
                        Label(appState.l10n("copy_original", fallback: "复制原文"), systemImage: "doc.on.doc")
                    }
                    if let translatedText, !translatedText.isEmpty {
                        Button {
                            copyText(translatedText)
                        } label: {
                            Label(appState.l10n("copy_translation", fallback: "复制译文"), systemImage: "doc.on.doc.fill")
                        }
                        Button {
                            copyText("\(plainOriginal)\n\n\(translatedText)")
                        } label: {
                            Label(appState.l10n("copy_bilingual", fallback: "复制双语"), systemImage: "rectangle.split.2x1")
                        }
                    }
                }

        case let .pixivImage(_, _, illustId, pageIndex, previewURL, displayHeight):
            Button {
                if let windowNavigator {
                    windowNavigator(.illust(id: illustId, title: nil, initialPageIndex: pageIndex))
                } else {
                    appState.openIllust(id: illustId, title: nil, initialPageIndex: pageIndex)
                }
            } label: {
                VStack(spacing: 4) {
                    if let previewURL, !previewURL.isEmpty {
                        MacAsyncImageView(urlString: previewURL, maxPixelSize: 900, contentMode: .fit)
                            .frame(maxWidth: width, maxHeight: displayHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Label("Pixiv Artwork #\(illustId)", systemImage: "photo.artframe")
                            .font(.caption.weight(.medium))
                            .padding(12)
                            .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    Text("pixiv #\(illustId) · P\(pageIndex + 1)")
                        .font(.caption2)
                        .foregroundStyle(theme.secondaryTextColor)
                }
                .frame(maxWidth: .infinity, maxHeight: displayHeight + 22)
            }
            .buttonStyle(.plain)

        case let .uploadedImage(_, _, _, url, displayHeight):
            MacAsyncImageView(urlString: url, maxPixelSize: 900, contentMode: .fit)
                .frame(maxWidth: width, maxHeight: displayHeight)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: displayHeight)

        case .episodeFooter:
            HStack(spacing: 10) {
                if let prev = prevEpisode {
                    Button { onSelectEpisode(prev.id) } label: {
                        Label(appState.l10n("prev_chapter", fallback: "上一章"), systemImage: "chevron.left")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
                if let next = nextEpisode {
                    Button { onSelectEpisode(next.id) } label: {
                        HStack(spacing: 4) {
                            Text(appState.l10n("next_chapter", fallback: "下一章"))
                            Image(systemName: "chevron.right")
                        }
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(.top, 12)
        }
    }

    // MARK: - Edge Turn Controls & Bottom Bar

    @ViewBuilder
    private func edgeTurnButton(direction: Int, hovered: Binding<Bool>) -> some View {
        let canTurn = direction < 0
            ? (currentSpreadIndex > 0 || prevEpisode != nil)
            : (currentSpreadIndex + 1 < totalSpreads || nextEpisode != nil)
        Button {
            turnSpread(by: direction, allowEpisodeSwitch: true)
        } label: {
            ZStack {
                Color.clear
                Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(width: 32, height: 52)
                    .background(theme.cardSurfaceColor.opacity(hovered.wrappedValue ? 1.0 : 0.45), in: Capsule())
                    .opacity(canTurn ? (hovered.wrappedValue ? 0.95 : 0.4) : 0.0)
            }
            .frame(width: 38, height: 140)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canTurn)
        .onHover { hovered.wrappedValue = $0 }
    }

    private var bottomPaginationBar: some View {
        let leftPageNum = min(pages.count, currentSpreadIndex * pagesPerSpread + 1)
        let rightPageNum = min(pages.count, leftPageNum + pagesPerSpread - 1)
        let pageLabel = (isSpreadTwoColumns && rightPageNum > leftPageNum)
            ? "\(leftPageNum)–\(rightPageNum) / \(max(1, pages.count))"
            : "\(leftPageNum) / \(max(1, pages.count))"
        let pct = Int((Double(rightPageNum) / Double(max(1, pages.count)) * 100).rounded())
        let canStepBack = currentSpreadIndex > 0 || prevEpisode != nil
        let canStepForward = currentSpreadIndex + 1 < totalSpreads || nextEpisode != nil

        return HStack(spacing: 12) {
            Button {
                turnSpread(by: -1, allowEpisodeSwitch: true)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(canStepBack ? theme.primaryTextColor : theme.secondaryTextColor.opacity(0.35))
            .disabled(!canStepBack)

            if totalSpreads > 1 {
                Slider(
                    value: Binding(
                        get: { Double(currentSpreadIndex) },
                        set: { next in
                            let idx = min(max(0, Int(next.rounded())), totalSpreads - 1)
                            if idx != currentSpreadIndex {
                                currentSpreadIndex = idx
                                publishSpreadState()
                            }
                        }
                    ),
                    in: 0...Double(max(1, totalSpreads - 1)),
                    step: 1
                )
                .frame(maxWidth: 260)
                .controlSize(.small)
            }

            Text("\(pageLabel) · \(pct)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(theme.secondaryTextColor)
                .frame(minWidth: 96)

            Button {
                turnSpread(by: 1, allowEpisodeSwitch: true)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(canStepForward ? theme.primaryTextColor : theme.secondaryTextColor.opacity(0.35))
            .disabled(!canStepForward)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            Rectangle().fill(theme.dividerColor.opacity(0.45)).frame(height: 0.5)
        }
    }

    // MARK: - Pagination & Anchor Maintenance

    private func recomputePages(colW: CGFloat, colH: CGFloat, twoCols: Bool, signature: String) {
        guard signature != lastLayoutSignature else { return }
        lastLayoutSignature = signature
        isSpreadTwoColumns = twoCols

        let metaLine: String? = novel.map { n in
            let words = String(format: appState.l10n("novel_word_count_format", fallback: "%d 字"), n.textLength)
            let mins = String(
                format: appState.l10n("novel_read_minutes_format", fallback: "%d 分钟"),
                NovelTextMetadataHelper.estimatedReadMinutes(textLength: n.textLength)
            )
            return "\(words) · \(mins)"
        }

        let newPages = MacNovelCoreTextPaginator.paginate(
            document: document,
            title: resolvedTitle,
            translatedTitle: translatedTitle,
            author: novel?.user.name,
            metaLine: metaLine,
            translatedChapters: translatedChapters,
            translatedBlocks: translatedBlocks,
            hasEpisodeNav: prevEpisode != nil || nextEpisode != nil,
            config: MacNovelCoreTextPaginator.Config(
                columnWidth: colW,
                columnHeight: colH,
                fontFamily: settings.novelReaderFontFamily,
                fontSize: settings.novelFontSize,
                isBold: settings.novelBoldText,
                lineSpacingMultiplier: settings.novelLineSpacing,
                paragraphSpacing: CGFloat(max(8, settings.novelParagraphSpacing + 6)),
                firstLineIndent: settings.novelFirstLineIndent,
                theme: theme,
                showTranslation: showTranslation
            )
        )
        pages = newPages
        let perSpread = twoCols ? 2 : 1
        let maxSpread = max(0, Int(ceil(Double(max(1, newPages.count)) / Double(perSpread))) - 1)
        if let targetPageIdx = pageIndex(containingBlock: anchorBlockId, in: newPages) {
            currentSpreadIndex = min(targetPageIdx / perSpread, maxSpread)
        } else {
            currentSpreadIndex = min(currentSpreadIndex, maxSpread)
        }
        publishSpreadState()
    }

    private func turnSpread(by delta: Int, allowEpisodeSwitch: Bool) {
        let next = currentSpreadIndex + delta
        if next >= 0 && next < totalSpreads {
            currentSpreadIndex = next
            publishSpreadState()
        } else if allowEpisodeSwitch && delta < 0, let prev = prevEpisode {
            onSelectEpisode(prev.id)
        } else if allowEpisodeSwitch && delta > 0, let nextEp = nextEpisode {
            onSelectEpisode(nextEp.id)
        }
    }

    private func jumpToBlock(_ blockId: Int) {
        anchorBlockId = blockId
        if let pageIdx = pageIndex(containingBlock: blockId, in: pages) {
            let maxSpread = max(0, totalSpreads - 1)
            currentSpreadIndex = min(pageIdx / pagesPerSpread, maxSpread)
            publishSpreadState()
        }
    }

    private func pageIndex(containingBlock blockId: Int, in list: [MacNovelRenderedPage]) -> Int? {
        if let exact = list.firstIndex(where: { $0.sourceBlockIDs.contains(blockId) }) {
            return exact
        }
        return list.firstIndex(where: { page in
            page.sourceBlockIDs.contains(where: { $0 >= blockId })
        })
    }

    private func publishSpreadState() {
        guard !pages.isEmpty else { return }
        let startIdx = currentSpreadIndex * pagesPerSpread
        let endIdx = min(pages.count - 1, startIdx + pagesPerSpread - 1)
        var visibleIDs = Set<Int>()
        if startIdx <= endIdx {
            for idx in startIdx...endIdx {
                visibleIDs.formUnion(pages[idx].sourceBlockIDs)
            }
        }
        if let minVisible = visibleIDs.min() {
            anchorBlockId = minVisible
        }
        let ratio = Double(endIdx + 1) / Double(max(1, pages.count))
        onVisibleWindowChanged(visibleIDs, anchorBlockId, min(max(ratio, 0.01), 1.0))
    }

    private func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        appState.showToast(appState.l10n("copied", fallback: "已复制"))
    }
}
