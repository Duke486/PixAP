import CoreText
import PixAPCore
import SwiftUI
import UIKit

private func novelSharedL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelSharedL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelSharedL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Single-Layer Liquid Glass Segmented Bar for SwiftUI
// 铁律：全项目所有悬浮分页器与切换器统一使用单层真液态玻璃
// `LiquidGlassSegmentedControl`，严禁退回裸 `Picker(.segmented)` 或双层套壳。
// 用户决策：小说收藏公开/私密切换保持单层液态玻璃胶囊。

struct LiquidGlassSegmentedBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int
    var height: CGFloat = 38
    var apportionsByContent: Bool = true
    var horizontalItemPadding: CGFloat = 14
    var fillsProposedWidth: Bool = false
    var fontSize: CGFloat = 14
    var interactiveSwipeProgress: CGFloat? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl()
        control.preferredControlHeight = height
        control.apportionsSegmentWidthsByContent = apportionsByContent
        control.horizontalItemPadding = horizontalItemPadding
        control.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
        control.selectedTitleFont = .systemFont(ofSize: fontSize, weight: .semibold)
        control.addTarget(
            context.coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        syncSegments(on: control)
        return control
    }

    func updateUIView(_ uiView: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if uiView.preferredControlHeight != height { uiView.preferredControlHeight = height }
        if uiView.apportionsSegmentWidthsByContent != apportionsByContent { uiView.apportionsSegmentWidthsByContent = apportionsByContent }
        if uiView.horizontalItemPadding != horizontalItemPadding { uiView.horizontalItemPadding = horizontalItemPadding }
        if abs(uiView.titleFont.pointSize - fontSize) > 0.1 {
            uiView.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
            uiView.selectedTitleFont = .systemFont(ofSize: fontSize, weight: .semibold)
        }
        let rebuilt = syncSegments(on: uiView)
        if let progress = interactiveSwipeProgress {
            context.coordinator.wasSwiping = true; uiView.setInteractiveSwipeProgress(progress)
        } else if context.coordinator.wasSwiping {
            context.coordinator.wasSwiping = false
            if !rebuilt { uiView.endInteractiveSwipe(commitToIndex: nil, animated: true) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LiquidGlassSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            if fillsProposedWidth {
                width = max(proposedWidth, 120)
            } else {
                width = min(max(intrinsic.width, 120), proposedWidth)
            }
        } else {
            width = max(intrinsic.width, 120)
        }
        return CGSize(width: width, height: height)
    }

    @discardableResult
    private func syncSegments(on control: LiquidGlassSegmentedControl) -> Bool {
        var needsRebuild = control.numberOfSegments != titles.count
        if !needsRebuild {
            for (idx, title) in titles.enumerated() where control.titleForSegment(at: idx) != title {
                needsRebuild = true
                break
            }
        }
        if needsRebuild {
            control.removeAllSegments()
            for (idx, title) in titles.enumerated() {
                control.insertSegment(withTitle: title, at: idx, animated: false)
            }
        }
        let clamped: Int
        if titles.isEmpty || selectedIndex == UISegmentedControl.noSegment {
            clamped = UISegmentedControl.noSegment
        } else {
            clamped = min(max(0, selectedIndex), titles.count - 1)
        }
        if control.selectedSegmentIndex != clamped {
            control.setSelectedIndex(clamped, animated: !needsRebuild && control.window != nil)
        }
        return needsRebuild
    }

    final class Coordinator: NSObject {
        var parent: LiquidGlassSegmentedBar
        var wasSwiping = false
        init(_ parent: LiquidGlassSegmentedBar) {
            self.parent = parent
        }

        @objc func valueChanged(_ sender: LiquidGlassSegmentedControl) {
            let idx = sender.selectedSegmentIndex
            guard idx >= 0, idx != parent.selectedIndex else { return }
            PixAPHaptics.selection()
            parent.selectedIndex = idx
        }
    }
}

// MARK: - Async Novel Image Loader View (Demo Local Assets + Live Pixiv Pipeline)

struct NovelAsyncImageView: View {
    let source: String?
    var contentMode: ContentMode = .fill
    var cornerRadius: CGFloat = 0
    var placeholderMinHeight: CGFloat = 140
    var blurred: Bool = false
    var onImageLoaded: ((UIImage) -> Void)? = nil
    @State private var image: UIImage?
    @State private var loadedSource: String?
    @State private var loadedBlurred = false
    @State private var token: UUID?
    @State private var loadToken: UInt64 = 0
    @State private var demoDecodeTask: Task<Void, Never>?

    var body: some View {
        Group {
            if contentMode == .fit {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(Color(uiColor: .secondarySystemFill))
                        Image(systemName: "book.closed")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: max(48, placeholderMinHeight))
                }
            } else {
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    } else {
                        Image(systemName: "book.closed")
                            .font(.system(size: 18, weight: .light))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .onAppear { load() }
        .onChange(of: source) { _, _ in load() }
        .onChange(of: blurred) { _, _ in load() }
        .onDisappear {
            loadToken &+= 1
            demoDecodeTask?.cancel()
            demoDecodeTask = nil
            if let token {
                NativeArtworkImageLoader.shared.cancel(token)
                self.token = nil
            }
        }
    }

    private func load() {
        if loadedSource == source, loadedBlurred == blurred, let existing = image, source != nil {
            onImageLoaded?(existing)
            return
        }
        loadToken &+= 1
        let expectedToken = loadToken
        let wantBlurred = blurred
        demoDecodeTask?.cancel()
        demoDecodeTask = nil
        if let token { NativeArtworkImageLoader.shared.cancel(token); self.token = nil }
        if loadedSource != source || loadedBlurred != wantBlurred {
            image = nil
            loadedSource = nil
        }
        guard let source, !source.isEmpty else { image = nil; loadedSource = nil; return }
        let isDemoLocal = DemoAssetBundle.extractIndex(from: source) != nil || source.hasPrefix("assets/")
        if isDemoLocal, let filePath = DemoAssetBundle.filePath(for: source) {
            let capturedSource = source
            if wantBlurred {
                token = NativeArtworkImageLoader.shared.loadImage(path: filePath, url: nil, blurred: true) { loaded in
                    guard self.loadToken == expectedToken else { return }
                    self.image = loaded; self.loadedSource = capturedSource; self.loadedBlurred = true
                    if let loaded { self.onImageLoaded?(loaded) }
                }
            } else {
                // Hold the detached task directly so `demoDecodeTask?.cancel()` propagates immediately to image decoding.
                demoDecodeTask = Task.detached(priority: .userInitiated) {
                    guard !Task.isCancelled else { return }
                    let decoded = UIImage(contentsOfFile: filePath)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard self.loadToken == expectedToken else { return }
                        self.image = decoded; self.loadedSource = capturedSource; self.loadedBlurred = false
                        if let decoded { self.onImageLoaded?(decoded) }
                    }
                }
            }
            return
        }
        let capturedSource = source
        token = NativeArtworkImageLoader.shared.loadImage(path: isDemoLocal ? source : nil, url: isDemoLocal ? nil : source, blurred: wantBlurred) { loaded in
            guard self.loadToken == expectedToken else { return }
            self.image = loaded; self.loadedSource = capturedSource; self.loadedBlurred = wantBlurred
            if let loaded { self.onImageLoaded?(loaded) }
        }
    }
}

// MARK: - TextKit 2 Native Novel Prose View

/// High-typography selectable TextKit 2 text view (`UITextView(usingTextLayoutManager: true)`)
/// rendering novel prose, inline ruby annotations, and clickable links smoothly across iPhone, iPad, and Mac.
struct NovelTextKit2View: UIViewRepresentable {
    let contentKey: String
    let attributedText: NSAttributedString
    var onTapLink: ((URL) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onTapLink: onTapLink)
    }

    func makeUIView(context: Context) -> SelfSizingTextKit2TextView {
        let tv = SelfSizingTextKit2TextView(usingTextLayoutManager: true)
        tv.backgroundColor = .clear
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.adjustsFontForContentSizeCategory = false
        tv.delegate = context.coordinator
        tv.linkTextAttributes = [
            .foregroundColor: UIColor.tintColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        context.coordinator.lastContentKey = contentKey
        tv.attributedText = attributedText
        return tv
    }

    func updateUIView(_ uiView: SelfSizingTextKit2TextView, context: Context) {
        context.coordinator.onTapLink = onTapLink
        if context.coordinator.lastContentKey != contentKey {
            context.coordinator.lastContentKey = contentKey
            context.coordinator.cachedSize = nil
            uiView.attributedText = attributedText
            uiView.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelfSizingTextKit2TextView, context: Context) -> CGSize? {
        let proposedW: CGFloat? = {
            if let pw = proposal.width, pw.isFinite, pw > 1 {
                return pw
            }
            if uiView.bounds.width.isFinite, uiView.bounds.width > 1 {
                return uiView.bounds.width
            }
            return nil
        }()
        guard let width = proposedW else { return nil }
        let roundedW = floor(width)
        if let cached = context.coordinator.cachedSize,
           cached.key == contentKey,
           abs(cached.width - roundedW) < 0.5 {
            return cached.size
        }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let safeHeight = (fitting.height.isFinite && fitting.height >= 0) ? ceil(fitting.height) : 0
        let result = CGSize(width: width, height: safeHeight)
        context.coordinator.cachedSize = (key: contentKey, width: roundedW, size: result)
        return result
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onTapLink: ((URL) -> Void)?
        var lastContentKey: String = ""
        var cachedSize: (key: String, width: CGFloat, size: CGSize)?

        init(onTapLink: ((URL) -> Void)?) {
            self.onTapLink = onTapLink
        }

        func textView(
            _ textView: UITextView,
            primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            if case let .link(url) = textItem.content {
                return UIAction { [weak self] _ in
                    self?.onTapLink?(url)
                }
            }
            return defaultAction
        }
    }
}

final class SelfSizingTextKit2TextView: UITextView {
    override var intrinsicContentSize: CGSize {
        let fallbackWidth = window?.bounds.width
            ?? window?.windowScene?.effectiveGeometry.coordinateSpace.bounds.width
            ?? 390
        let rawWidth = (bounds.width.isFinite && bounds.width > 1) ? bounds.width : fallbackWidth
        let width = (rawWidth.isFinite && rawWidth > 1) ? rawWidth : 390
        let fitting = sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let safeHeight = (fitting.height.isFinite && fitting.height >= 0) ? ceil(fitting.height) : 0
        return CGSize(width: width, height: safeHeight)
    }
}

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

// MARK: - Reader Theme & Typography

enum NovelReaderTheme: String, CaseIterable, Identifiable {
    case auto
    case paper
    case sepia
    case sage
    case night

    var id: String { rawValue }

    /// Backward-compatible initializer mapping legacy `"calm"` to `.sage`.
    init(persistedRawValue: String?) {
        switch persistedRawValue {
        case "paper": self = .paper
        case "sepia": self = .sepia
        case "sage", "calm": self = .sage
        case "night": self = .night
        default: self = .auto
        }
    }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .auto: return PixAPL10n.text("novel_theme_auto", language: lang, fallback: "跟随")
        case .paper: return PixAPL10n.text("novel_theme_paper", language: lang, fallback: "纸白")
        case .sepia: return PixAPL10n.text("novel_theme_sepia", language: lang, fallback: "羊皮纸")
        case .sage: return PixAPL10n.text("novel_theme_sage", language: lang, fallback: "护眼绿")
        case .night: return PixAPL10n.text("novel_theme_night", language: lang, fallback: "纯黑")
        }
    }

    var backgroundColor: Color {
        switch self {
        case .auto: return Color.pixapGroupedBackground
        case .paper: return Color(red: 0.992, green: 0.992, blue: 0.985)
        case .sepia: return Color(red: 0.961, green: 0.933, blue: 0.875)
        case .sage: return Color(red: 0.886, green: 0.937, blue: 0.894)
        case .night: return Color.black // OLED pure black
        }
    }

    var surfaceColor: Color {
        switch self {
        case .auto: return Color.pixapCardBackground
        case .paper: return Color(red: 0.955, green: 0.955, blue: 0.962)
        case .sepia: return Color(red: 0.922, green: 0.886, blue: 0.816)
        case .sage: return Color(red: 0.835, green: 0.898, blue: 0.847)
        case .night: return Color(red: 0.075, green: 0.075, blue: 0.086)
        }
    }

    var primaryTextColor: Color {
        switch self {
        case .auto: return .primary
        case .paper: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .sepia: return Color(red: 0.23, green: 0.18, blue: 0.13)
        case .sage: return Color(red: 0.13, green: 0.20, blue: 0.15)
        case .night: return Color(red: 0.82, green: 0.82, blue: 0.85)
        }
    }

    var secondaryTextColor: Color {
        switch self {
        case .auto: return .secondary
        case .paper: return Color(red: 0.42, green: 0.42, blue: 0.46)
        case .sepia: return Color(red: 0.47, green: 0.40, blue: 0.32)
        case .sage: return Color(red: 0.34, green: 0.44, blue: 0.37)
        case .night: return Color(red: 0.54, green: 0.54, blue: 0.58)
        }
    }

    var primaryUITextColor: UIColor {
        switch self {
        case .auto: return .label
        case .paper: return UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        case .sepia: return UIColor(red: 0.23, green: 0.18, blue: 0.13, alpha: 1)
        case .sage: return UIColor(red: 0.13, green: 0.20, blue: 0.15, alpha: 1)
        case .night: return UIColor(red: 0.82, green: 0.82, blue: 0.85, alpha: 1)
        }
    }

    var secondaryUITextColor: UIColor {
        switch self {
        case .auto: return .secondaryLabel
        case .paper: return UIColor(red: 0.42, green: 0.42, blue: 0.46, alpha: 1)
        case .sepia: return UIColor(red: 0.47, green: 0.40, blue: 0.32, alpha: 1)
        case .sage: return UIColor(red: 0.34, green: 0.44, blue: 0.37, alpha: 1)
        case .night: return UIColor(red: 0.54, green: 0.54, blue: 0.58, alpha: 1)
        }
    }

    var backgroundUIColor: UIColor {
        switch self {
        case .auto: return .pixapGroupedBackground
        case .paper: return UIColor(red: 0.992, green: 0.992, blue: 0.985, alpha: 1)
        case .sepia: return UIColor(red: 0.961, green: 0.933, blue: 0.875, alpha: 1)
        case .sage: return UIColor(red: 0.886, green: 0.937, blue: 0.894, alpha: 1)
        case .night: return .black
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .paper, .sepia, .sage: return .light
        case .night: return .dark
        }
    }

    var uiUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .auto: return .unspecified
        case .paper, .sepia, .sage: return .light
        case .night: return .dark
        }
    }
}

enum NovelFontChoice: String, CaseIterable, Identifiable {
    case system
    case serif
    case kaiti
    case fangsong
    case rounded

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .system: return PixAPL10n.text("novel_font_system", language: lang, fallback: "苹方")
        case .serif: return PixAPL10n.text("novel_font_serif", language: lang, fallback: "宋体")
        case .kaiti: return PixAPL10n.text("novel_font_kaiti", language: lang, fallback: "楷体")
        case .fangsong: return PixAPL10n.text("novel_font_fangsong", language: lang, fallback: "仿宋")
        case .rounded: return PixAPL10n.text("novel_font_rounded", language: lang, fallback: "圆体")
        }
    }

    var previewGlyph: String {
        switch self {
        case .system: return "永"
        case .serif: return "宋"
        case .kaiti: return "楷"
        case .fangsong: return "仿"
        case .rounded: return "圆"
        }
    }

    /// Official Apple Simplified Chinese PostScript font names (preinstalled on macOS,
    /// downloadable on-demand via CoreText on iOS/iPadOS). Never includes Japanese-only
    /// Hiragino fallbacks so Simplified Chinese never splits into 2-3 mixed fonts.
    var regularCandidates: [String] {
        switch self {
        case .system:
            return ["PingFangSC-Regular"]
        case .serif:
            return ["STSongti-SC-Regular", "SongtiSC-Regular", "STSongti-SC-Light"]
        case .kaiti:
            return ["STKaitiSC-Regular", "KaitiSC-Regular"]
        case .fangsong:
            return ["STFangsong", "STFangsong-Regular", "FangSong"]
        case .rounded:
            return ["STYuanti-SC-Regular", "YuantiSC-Regular"]
        }
    }

    var boldCandidates: [String] {
        switch self {
        case .system:
            return ["PingFangSC-Semibold", "PingFangSC-Medium"]
        case .serif:
            return ["STSongti-SC-Bold", "SongtiSC-Bold", "STSongti-SC-Regular"]
        case .kaiti:
            return ["STKaitiSC-Bold", "KaitiSC-Bold", "STKaitiSC-Regular"]
        case .fangsong:
            return ["STFangsong", "STFangsong-Regular", "FangSong"]
        case .rounded:
            return ["STYuanti-SC-Bold", "YuantiSC-Bold", "STYuanti-SC-Regular"]
        }
    }

    /// Primary PostScript descriptors requested from Apple's official on-demand CoreText font catalog.
    var downloadableDescriptorNames: [String] {
        switch self {
        case .system:
            return []
        case .serif:
            return ["STSongti-SC-Regular", "STSongti-SC-Bold"]
        case .kaiti:
            return ["STKaitiSC-Regular", "STKaitiSC-Bold"]
        case .fangsong:
            return ["STFangsong"]
        case .rounded:
            return ["STYuanti-SC-Regular", "STYuanti-SC-Bold"]
        }
    }
}

/// Manages genuine full-coverage CJK fonts and Apple CoreText on-demand font downloads on iOS/iPadOS.
/// Strictly verifies Simplified Chinese glyph coverage so a font is NEVER enabled partially or
/// substituted with a Japanese-only font that creates mixed-typeface sentences.
@MainActor
final class NovelFontManager: ObservableObject {
    static let shared = NovelFontManager()

    private static let persistedDownloadedKey = "pixap.novel.downloaded_font_choices"

    @Published private(set) var installedChoices: Set<NovelFontChoice> = [.system]
    @Published private(set) var downloadingProgress: [NovelFontChoice: Double] = [:]
    @Published private(set) var stalledChoices: Set<NovelFontChoice> = []
    @Published private(set) var reactivatingChoices: Set<NovelFontChoice> = []
    @Published private(set) var persistedDownloadedChoices: Set<NovelFontChoice> = []
    @Published private(set) var lastDownloadErrorChoice: NovelFontChoice?
    @Published private(set) var lastDownloadErrorMessage: String?
    @Published private(set) var fontRevision: Int = 0

    private nonisolated static let coverageCacheLock = NSLock()
    private nonisolated(unsafe) static var coverageCache: [String: Bool] = [:]
    /// Simplified Chinese + CJK probe scalars absent from Japanese-only fonts like Hiragino Mincho.
    private nonisolated static let simplifiedChineseProbeScalars: [UTF32Char] = "这说们为个国学书时来".unicodeScalars.map(\.value)
    private var pendingCompletions: [NovelFontChoice: [@MainActor (Bool) -> Void]] = [:]
    private var activeMatchStates: [NovelFontChoice: CoreTextMatchCallbackState] = [:]
    private var watchdogTasks: [NovelFontChoice: Task<Void, Never>] = [:]

    /// Thread-safe mutable callback state for CoreText's background progress handler closure.
    // 用户决策：阅读器字体下载支持实时百分比进度、停滞检测、超时取消与明确错误提示，避免 CoreText 挂起时无限转圈。
    private final class CoreTextMatchCallbackState: @unchecked Sendable {
        private let lock = NSLock()
        private var didComplete = false
        private var didActuallyDownload = false
        private var isCancelled = false
        private var isStalled = false
        private var hasReceivedByteProgress = false
        private var lastActivityAt: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

        func markDownloaded() {
            lock.withLock {
                didActuallyDownload = true
                hasReceivedByteProgress = true
                isStalled = false
                lastActivityAt = CFAbsoluteTimeGetCurrent()
            }
        }

        func recordActivity(stalled: Bool = false) {
            lock.withLock {
                isStalled = stalled
                if !stalled {
                    lastActivityAt = CFAbsoluteTimeGetCurrent()
                }
            }
        }

        func shouldContinue() -> Bool {
            lock.withLock { !didComplete && !isCancelled }
        }

        func snapshotStatus() -> (completed: Bool, stalled: Bool, hasProgress: Bool, idleSeconds: CFAbsoluteTime) {
            lock.withLock {
                (didComplete || isCancelled, isStalled, hasReceivedByteProgress, CFAbsoluteTimeGetCurrent() - lastActivityAt)
            }
        }

        func cancelOnce() -> Bool {
            lock.withLock {
                guard !didComplete && !isCancelled else { return false }
                isCancelled = true
                didComplete = true
                return true
            }
        }

        func markCompletedOnce() -> (shouldProceed: Bool, didDownload: Bool) {
            lock.withLock {
                guard !didComplete && !isCancelled else { return (false, didActuallyDownload) }
                didComplete = true
                return (true, didActuallyDownload)
            }
        }
    }

    private init() {
        persistedDownloadedChoices = loadPersistedDownloadedChoices()
        refreshInstalledChoices()
        reactivatePersistedFontsIfNeeded()
    }

    private func loadPersistedDownloadedChoices() -> Set<NovelFontChoice> {
        let rawValues = UserDefaults.standard.stringArray(forKey: Self.persistedDownloadedKey) ?? []
        return Set(rawValues.compactMap { NovelFontChoice(rawValue: $0) }.filter { $0 != .system })
    }

    private func markPersistedDownloaded(_ choice: NovelFontChoice) {
        guard choice != .system else { return }
        if persistedDownloadedChoices.insert(choice).inserted {
            let sorted = persistedDownloadedChoices.map(\.rawValue).sorted()
            UserDefaults.standard.set(sorted, forKey: Self.persistedDownloadedKey)
        }
    }

    private func drainPendingCompletions(for choice: NovelFontChoice, success: Bool) {
        let callbacks = pendingCompletions.removeValue(forKey: choice) ?? []
        for cb in callbacks {
            cb(success)
        }
    }

    private func cleanupTransferTracking(for choice: NovelFontChoice) {
        watchdogTasks.removeValue(forKey: choice)?.cancel()
        activeMatchStates.removeValue(forKey: choice)
        reactivatingChoices.remove(choice)
        downloadingProgress.removeValue(forKey: choice)
        stalledChoices.remove(choice)
    }

    func clearDownloadError(for choice: NovelFontChoice? = nil) {
        if choice == nil || lastDownloadErrorChoice == choice {
            lastDownloadErrorChoice = nil
            lastDownloadErrorMessage = nil
        }
    }

    func isStalled(_ choice: NovelFontChoice) -> Bool {
        stalledChoices.contains(choice)
    }

    func cancelDownload(_ choice: NovelFontChoice) {
        guard let state = activeMatchStates[choice] else {
            cleanupTransferTracking(for: choice)
            drainPendingCompletions(for: choice, success: false)
            return
        }
        _ = state.cancelOnce()
        cleanupTransferTracking(for: choice)
        clearDownloadError(for: choice)
        drainPendingCompletions(for: choice, success: false)
    }

    private nonisolated static func resolvedProgressFraction(
        from dict: NSDictionary,
        previous: Double
    ) -> Double {
        var fraction: Double = 0
        if let pct = dict[kCTFontDescriptorMatchingPercentage as String] as? Double, pct.isFinite, pct > 0 {
            fraction = pct / 100.0
        }
        if let downloaded = dict[kCTFontDescriptorMatchingTotalDownloadedSize as String] as? Double,
           let total = dict[kCTFontDescriptorMatchingTotalAssetSize as String] as? Double,
           downloaded.isFinite, total.isFinite, total > 0, downloaded >= 0 {
            fraction = max(fraction, downloaded / total)
        }
        if fraction <= 0 {
            return max(previous, 0.08)
        }
        return min(0.96, max(previous, fraction))
    }

    private nonisolated static func userFacingErrorMessage(
        for error: NSError?,
        choice: NovelFontChoice
    ) -> String {
        if let error {
            if error.domain == NSURLErrorDomain {
                switch error.code {
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                    return novelSharedL10nFormat(
                        "novel_font_download_offline_format",
                        fallback: "当前无网络连接，无法下载「%@」字体",
                        choice.title
                    )
                case NSURLErrorTimedOut:
                    return novelSharedL10nFormat(
                        "novel_font_download_timeout_format",
                        fallback: "「%@」字体下载超时，请检查网络连接后重试",
                        choice.title
                    )
                default:
                    break
                }
            }
        }
        return novelSharedL10nFormat(
            "novel_font_download_failed_format",
            fallback: "「%@」字体下载失败，请检查网络连接",
            choice.title
        )
    }

    private func startWatchdog(
        for choice: NovelFontChoice,
        state: CoreTextMatchCallbackState,
        isSilentReactivation: Bool
    ) {
        watchdogTasks[choice]?.cancel()
        watchdogTasks[choice] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.activeMatchStates[choice] === state else { return }
                let status = state.snapshotStatus()
                if status.completed { return }
                let timeoutThreshold: CFAbsoluteTime = (status.stalled || !status.hasProgress) ? 20.0 : 35.0
                if status.idleSeconds >= timeoutThreshold {
                    guard state.cancelOnce() else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    if !isSilentReactivation || hadWaiters {
                        let msg = novelSharedL10nFormat(
                            "novel_font_download_timeout_format",
                            fallback: "「%@」字体下载超时，请检查网络连接后重试",
                            choice.title
                        )
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = msg
                        NativeHUD.showError(msg)
                    }
                    self.drainPendingCompletions(for: choice, success: false)
                    return
                }
            }
        }
    }

    // 用户决策：同步缓存正/负 CJK 字体覆盖探测结果（在刷新或下载完成时失效负缓存），消除未安装字体导致的主线程高频 CoreText 查询。
    nonisolated static func hasFullCJKCoverage(postScriptName: String) -> Bool {
        coverageCacheLock.lock()
        if let cached = coverageCache[postScriptName] {
            coverageCacheLock.unlock()
            return cached
        }
        coverageCacheLock.unlock()

        func storeAndReturn(_ value: Bool) -> Bool {
            coverageCacheLock.lock()
            coverageCache[postScriptName] = value
            coverageCacheLock.unlock()
            return value
        }

        // Verify the font is actually registered/installed (not a synthetic fallback descriptor).
        let attrs = [kCTFontNameAttribute: postScriptName] as CFDictionary
        let desc = CTFontDescriptorCreateWithAttributes(attrs)
        let ctFont: CTFont
        if let matched = CTFontDescriptorCreateMatchingFontDescriptor(desc, nil) {
            ctFont = CTFontCreateWithFontDescriptor(matched, 16, nil)
        } else if let uiFont = UIFont(name: postScriptName, size: 16) {
            ctFont = uiFont as CTFont
        } else {
            return storeAndReturn(false)
        }
        let actualName = CTFontCopyPostScriptName(ctFont) as String
        let normalizedExpected = postScriptName.lowercased().replacingOccurrences(of: "-", with: "")
        let normalizedActual = actualName.lowercased().replacingOccurrences(of: "-", with: "")
        guard actualName.caseInsensitiveCompare(postScriptName) == .orderedSame
                || normalizedActual == normalizedExpected
                || normalizedActual.contains(normalizedExpected) else {
            return storeAndReturn(false)
        }
        let charset = CTFontCopyCharacterSet(ctFont)
        let covered = simplifiedChineseProbeScalars.allSatisfy { CFCharacterSetIsLongCharacterMember(charset, $0) }
        return storeAndReturn(covered)
    }

    nonisolated static func resolveInstalledFontName(for choice: NovelFontChoice, bold: Bool) -> String? {
        let list = bold ? choice.boldCandidates : choice.regularCandidates
        for name in list where hasFullCJKCoverage(postScriptName: name) {
            return name
        }
        return nil
    }

    private nonisolated static func clearCoverageCache(for choice: NovelFontChoice) {
        coverageCacheLock.withLock {
            for n in choice.regularCandidates + choice.boldCandidates {
                coverageCache.removeValue(forKey: n)
            }
        }
    }

    private nonisolated static func clearNegativeCoverageCache() {
        coverageCacheLock.withLock {
            coverageCache = coverageCache.filter { $0.value }
        }
    }

    func refreshInstalledChoices() {
        Self.clearNegativeCoverageCache()
        var next: Set<NovelFontChoice> = [.system]
        for choice in NovelFontChoice.allCases where choice != .system {
            if Self.resolveInstalledFontName(for: choice, bold: false) != nil {
                next.insert(choice)
                markPersistedDownloaded(choice)
            }
        }
        installedChoices = next
    }

    func isInstalled(_ choice: NovelFontChoice) -> Bool {
        installedChoices.contains(choice)
    }

    func isReactivating(_ choice: NovelFontChoice) -> Bool {
        reactivatingChoices.contains(choice)
    }

    /// Re-registers CoreText on-demand fonts cached on disk by iOS MobileAsset into the current app process
    /// so cold launches never lose previously downloaded fonts or flash cloud download icons.
    func reactivatePersistedFontsIfNeeded() {
        var targets = persistedDownloadedChoices
        let savedFamily = PixAPRuntime.shared.settings.novelReaderFontFamily
        if let savedChoice = NovelFontChoice(rawValue: savedFamily), savedChoice != .system {
            targets.insert(savedChoice)
        }
        for choice in targets {
            reactivateIfNeeded(choice)
        }
    }

    /// Silently reactivates a single CoreText on-demand font from local MobileAsset storage if not yet
    /// registered in this process. Only surfaces download progress if iOS actually purged the asset cache.
    func reactivateIfNeeded(_ choice: NovelFontChoice) {
        guard choice != .system,
              !isInstalled(choice),
              !reactivatingChoices.contains(choice),
              downloadingProgress[choice] == nil else {
            return
        }
        guard !choice.downloadableDescriptorNames.isEmpty else { return }
        reactivatingChoices.insert(choice)
        startCoreTextMatch(for: choice, isSilentReactivation: true)
    }

    /// Downloads an Apple-hosted Simplified Chinese font on demand via CoreText if not yet present.
    /// Merges concurrent requests (including taps while `reactivateIfNeeded` is running) so callbacks never drop.
    func ensureInstalled(_ choice: NovelFontChoice, completion: @escaping @MainActor (Bool) -> Void) {
        clearDownloadError()
        if isInstalled(choice) {
            markPersistedDownloaded(choice)
            completion(true)
            return
        }
        guard !choice.downloadableDescriptorNames.isEmpty else {
            completion(false)
            return
        }
        // Merge with any already in-flight download or cold-start reactivation instead of dropping the callback.
        if downloadingProgress[choice] != nil || reactivatingChoices.contains(choice) {
            pendingCompletions[choice, default: []].append(completion)
            if downloadingProgress[choice] == nil {
                downloadingProgress[choice] = 0.05
            }
            return
        }

        refreshInstalledChoices()
        if isInstalled(choice) {
            markPersistedDownloaded(choice)
            completion(true)
            return
        }

        pendingCompletions[choice, default: []].append(completion)
        downloadingProgress[choice] = 0.05
        startCoreTextMatch(for: choice, isSilentReactivation: false)
    }

    private func startCoreTextMatch(for choice: NovelFontChoice, isSilentReactivation: Bool) {
        let names = choice.downloadableDescriptorNames
        let descriptors = names.map { name in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        } as CFArray

        let callbackState = CoreTextMatchCallbackState()
        activeMatchStates[choice] = callbackState
        startWatchdog(for: choice, state: callbackState, isSilentReactivation: isSilentReactivation)

        let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            guard callbackState.shouldContinue() else { return false }
            let dict = progressParameter as NSDictionary
            switch state {
            case .didBegin:
                callbackState.recordActivity()
                if !isSilentReactivation {
                    Task { @MainActor in
                        guard self.activeMatchStates[choice] === callbackState else { return }
                        let current = self.downloadingProgress[choice] ?? 0.05
                        self.downloadingProgress[choice] = max(current, 0.06)
                    }
                }
            case .willBeginQuerying:
                callbackState.recordActivity()
                if !isSilentReactivation {
                    Task { @MainActor in
                        guard self.activeMatchStates[choice] === callbackState else { return }
                        let current = self.downloadingProgress[choice] ?? 0.06
                        self.downloadingProgress[choice] = max(current, 0.08)
                    }
                }
            case .willBeginDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    let current = self.downloadingProgress[choice] ?? 0.08
                    self.downloadingProgress[choice] = max(current, 0.10)
                }
            case .downloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    let current = self.downloadingProgress[choice] ?? 0.10
                    self.downloadingProgress[choice] = Self.resolvedProgressFraction(from: dict, previous: current)
                }
            case .stalled:
                callbackState.recordActivity(stalled: true)
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.insert(choice)
                }
            case .didFinishDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    if !isSilentReactivation || self.downloadingProgress[choice] != nil {
                        self.downloadingProgress[choice] = 0.98
                    }
                }
            case .didFailWithError:
                let (shouldProceed, _) = callbackState.markCompletedOnce()
                guard shouldProceed else { return false }
                let nsError = dict[kCTFontDescriptorMatchingError as String] as? NSError
                let message = Self.userFacingErrorMessage(for: nsError, choice: choice)
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    if !isSilentReactivation || hadWaiters {
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = message
                        NativeHUD.showError(message)
                    }
                    self.drainPendingCompletions(for: choice, success: false)
                }
                return false
            case .didFinish:
                let (shouldProceed, downloaded) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    Self.clearCoverageCache(for: choice)
                    self.refreshInstalledChoices()
                    let ok = self.isInstalled(choice)
                    if ok {
                        self.clearDownloadError(for: choice)
                        self.markPersistedDownloaded(choice)
                        self.fontRevision &+= 1
                        if !isSilentReactivation || hadWaiters {
                            PixAPHaptics.notification(.success)
                            NativeHUD.showSuccess(
                                downloaded
                                    ? novelSharedL10nFormat("novel_font_downloaded_switched_format", fallback: "已下载并切换为%@", choice.title)
                                    : novelSharedL10nFormat("novel_font_switched_format", fallback: "已切换为%@", choice.title)
                            )
                        }
                    } else if !isSilentReactivation || hadWaiters {
                        let unavailableMsg = novelSharedL10nFormat(
                            "novel_font_unavailable_format",
                            fallback: "当前系统暂不可用「%@」字体",
                            choice.title
                        )
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = unavailableMsg
                        NativeHUD.showError(unavailableMsg)
                    }
                    self.drainPendingCompletions(for: choice, success: ok)
                }
            default:
                break
            }
            return callbackState.shouldContinue()
        }

        if !started {
            _ = callbackState.cancelOnce()
            let hadWaiters = !(pendingCompletions[choice]?.isEmpty ?? true)
            cleanupTransferTracking(for: choice)
            if !isSilentReactivation || hadWaiters {
                let msg = novelSharedL10nFormat(
                    "novel_font_download_failed_format",
                    fallback: "「%@」字体下载失败，请检查网络连接",
                    choice.title
                )
                lastDownloadErrorChoice = choice
                lastDownloadErrorMessage = msg
                NativeHUD.showError(msg)
            }
            drainPendingCompletions(for: choice, success: false)
        }
    }
}

enum NovelMarginPreset: String, CaseIterable, Identifiable {
    case narrow
    case standard
    case wide

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .narrow: return PixAPL10n.text("novel_margin_narrow", language: lang, fallback: "窄")
        case .standard: return PixAPL10n.text("novel_margin_standard", language: lang, fallback: "标准")
        case .wide: return PixAPL10n.text("novel_margin_wide", language: lang, fallback: "宽")
        }
    }

    func horizontalPadding(isPadOrMac: Bool) -> CGFloat {
        switch self {
        case .narrow: return isPadOrMac ? 22 : 14
        case .standard: return isPadOrMac ? 38 : 22
        case .wide: return isPadOrMac ? 60 : 34
        }
    }
}

enum NovelParagraphSpacingPreset: String, CaseIterable, Identifiable {
    case compact
    case standard
    case wide

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .compact: return PixAPL10n.text("novel_spacing_compact", language: lang, fallback: "紧凑")
        case .standard: return PixAPL10n.text("novel_spacing_standard", language: lang, fallback: "标准")
        case .wide: return PixAPL10n.text("novel_spacing_wide", language: lang, fallback: "宽松")
        }
    }

    var points: CGFloat {
        switch self {
        case .compact: return 4.0
        case .standard: return 10.0
        case .wide: return 20.0
        }
    }

    init(points: Double) {
        if points < 7 {
            self = .compact
        } else if points > 15 {
            self = .wide
        } else {
            self = .standard
        }
    }
}

// 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），并精细调校动效质感与速率。
enum NovelPageTurnStyle: String, CaseIterable, Identifiable {
    case curl
    case cover
    case slide
    case fade
    case none

    var id: String { rawValue }

    init(persistedRawValue: String?) {
        switch persistedRawValue {
        case "curl": self = .curl
        case "cover": self = .cover
        case "slide": self = .slide
        case "fade": self = .fade
        case "none": self = .none
        default: self = .cover
        }
    }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .curl: return PixAPL10n.text("novel_page_turn_curl", language: lang, fallback: "仿真")
        case .cover: return PixAPL10n.text("novel_page_turn_cover", language: lang, fallback: "覆盖")
        case .slide: return PixAPL10n.text("novel_page_turn_slide", language: lang, fallback: "平移")
        case .fade: return PixAPL10n.text("novel_page_turn_fade", language: lang, fallback: "淡入")
        case .none: return PixAPL10n.text("novel_page_turn_none", language: lang, fallback: "无")
        }
    }

    var segmentIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 1
    }
}

// MARK: - Novel Typography Builder (100% Unified Single-Font Rendering)

enum NovelTypography {
    /// Fast deterministic 64-bit FNV-1a fingerprint combined with UTF-16 length for `NovelTextKit2View` cache keys.
    static func stableTextFingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        var utf16Count = 0
        for unit in text.utf16 {
            hash ^= UInt64(unit & 0xFF)
            hash &*= prime
            hash ^= UInt64(unit >> 8)
            hash &*= prime
            utf16Count &+= 1
        }
        return "\(utf16Count)-\(String(hash, radix: 36))"
    }

    /// Resolves a guaranteed full-CJK-coverage PostScript font name.
    /// NEVER falls back to Japanese-only fonts for Simplified Chinese; if the requested font
    /// is not yet installed on this device, cleanly falls back to unified `PingFangSC`.
    static func resolvedFontName(for family: String, bold: Bool = false) -> String {
        let choice = NovelFontChoice(rawValue: family) ?? .system
        if choice != .system,
           let installed = NovelFontManager.resolveInstalledFontName(for: choice, bold: bold) {
            return installed
        }
        return bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
    }

    static func swiftUIFont(size: Double, family: String, bold: Bool = false) -> Font {
        let pt = CGFloat(min(max(size, 9.0), 36.0))
        let name = resolvedFontName(for: family, bold: bold)
        // 用户决策：阅读器采用固定点值字体（fixedSize），与 CoreText 排版测量保持 1:1 像素一致，避免系统动态字号造成分页溢出。
        return .custom(name, fixedSize: pt)
    }

    static func font(size: Double, family: String, weight: UIFont.Weight = .regular) -> UIFont {
        let pt = CGFloat(min(max(size, 9.0), 36.0))
        let isBold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        let name = resolvedFontName(for: family, bold: isBold)
        if let custom = UIFont(name: name, size: pt) {
            return custom
        }
        return UIFont.systemFont(ofSize: pt, weight: weight)
    }

    /// Returns `true` when a paragraph line should receive 2em CJK first-line indentation,
    /// skipping lines that already start with full-width space (`\u{3000}`) or CJK dialogue quotes (`「`, `『`, `“`).
    private static func shouldApplyFirstLineIndent(toParagraph line: Substring) -> Bool {
        let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
        guard !trimmedLead.isEmpty else { return false }
        if trimmedLead.hasPrefix("\u{3000}")
            || trimmedLead.hasPrefix("「")
            || trimmedLead.hasPrefix("『")
            || trimmedLead.hasPrefix("“") {
            return false
        }
        return true
    }

    /// Formats paragraphs consistently with optional two-em CJK first-line indentation (`　　`).
    static func formatProse(_ raw: String, firstLineIndent: Bool) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
        guard firstLineIndent else { return normalized }
        let lines = normalized.components(separatedBy: "\n")
        return lines.map { line in
            let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
            guard !trimmedLead.isEmpty else { return "" }
            if !shouldApplyFirstLineIndent(toParagraph: trimmedLead) {
                return String(trimmedLead)
            }
            return "\u{3000}\u{3000}" + String(trimmedLead)
        }.joined(separator: "\n")
    }

    static func buildAttributedProse(
        segments: [NovelParsedSegment],
        fontSize: Double,
        lineSpacing: Double,
        extraLineSpacingOverride: CGFloat? = nil,
        paragraphSpacing: CGFloat = 0,
        fontFamily: String,
        bold: Bool = false,
        firstLineIndent: Bool = false,
        justified: Bool = false,
        textColor: UIColor = .label,
        secondaryColor: UIColor = .secondaryLabel,
        translatedOverride: String? = nil
    ) -> NSAttributedString {
        let bodyFont = font(size: fontSize, family: fontFamily, weight: bold ? .semibold : .regular)
        let rubyFont = font(size: max(10, fontSize * 0.72), family: fontFamily, weight: .regular)
        let para = NSMutableParagraphStyle()
        // Align exact line spacing metric with SwiftUI's `.lineSpacing(...)` so plain and rich blocks match 1:1.
        para.lineSpacing = extraLineSpacingOverride ?? (CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15)))
        para.paragraphSpacing = paragraphSpacing
        para.lineBreakMode = .byWordWrapping
        para.alignment = justified ? .justified : .natural

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: para,
        ]

        if let translatedOverride, !translatedOverride.isEmpty {
            let formatted = formatProse(translatedOverride, firstLineIndent: firstLineIndent)
            return NSAttributedString(string: formatted, attributes: baseAttrs)
        }

        let result = NSMutableAttributedString()
        for seg in segments {
            switch seg {
            case let .text(str):
                result.append(NSAttributedString(string: str, attributes: baseAttrs))
            case let .ruby(base, reading):
                result.append(NSAttributedString(string: base, attributes: baseAttrs))
                if !reading.isEmpty {
                    let rubyAttrs: [NSAttributedString.Key: Any] = [
                        .font: rubyFont,
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: para,
                    ]
                    result.append(NSAttributedString(string: "（\(reading)）", attributes: rubyAttrs))
                }
            case let .link(title, urlStr):
                var attrs = baseAttrs
                attrs[.foregroundColor] = UIColor.tintColor
                if let url = URL(string: urlStr) {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: title, attributes: attrs))
            case let .pageJump(pageNumber):
                var attrs = baseAttrs
                attrs[.foregroundColor] = UIColor.tintColor
                if let url = URL(string: "pixap-novel://jump/\(pageNumber)") {
                    attrs[.link] = url
                }
                let badge = novelSharedL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", pageNumber)
                result.append(NSAttributedString(string: " \(badge) ", attributes: attrs))
            default:
                break
            }
        }

        // 用户决策：含注音/链接的富文本段落与纯文本 formatProse 统一首行缩进规则，逐段跳过已含 \u{3000} 与对话引号（「『“）的行，消除 3em 双重缩进与对话误缩进。
        if firstLineIndent && result.length > 0 {
            let indentedPara = (para.mutableCopy() as? NSMutableParagraphStyle) ?? para
            indentedPara.firstLineHeadIndent = CGFloat(fontSize * 2.0)
            let ns = result.string as NSString
            var cursor = 0
            while cursor < ns.length {
                let paraRange = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
                let lineText = ns.substring(with: paraRange).trimmingCharacters(in: .newlines)
                if shouldApplyFirstLineIndent(toParagraph: Substring(lineText)) {
                    result.addAttribute(.paragraphStyle, value: indentedPara, range: paraRange)
                }
                cursor = NSMaxRange(paraRange)
            }
        }
        return result
    }

    static func buildPlainAttributedProse(
        text: String,
        fontSize: Double,
        lineSpacing: Double,
        extraLineSpacingOverride: CGFloat? = nil,
        paragraphSpacing: CGFloat = 0,
        fontFamily: String,
        bold: Bool = false,
        justified: Bool = false,
        textColor: UIColor = .label
    ) -> NSAttributedString {
        let bodyFont = font(size: fontSize, family: fontFamily, weight: bold ? .semibold : .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = extraLineSpacingOverride ?? (CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15)))
        para.paragraphSpacing = paragraphSpacing
        para.lineBreakMode = .byWordWrapping
        para.alignment = justified ? .justified : .natural
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: para,
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }
}

// MARK: - Novel NSFW Mask Bridge & Shared Content/Mute Filter

/// SwiftUI wrapper around `NsfwStarMaskView` so novel cover thumbnails honor the exact same
/// starry privacy mask and replacement card treatment as illustration and manga feeds.
struct NovelNsfwStarMaskOverlay: UIViewRepresentable {
    let mode: String
    let seed: Int

    func makeUIView(context: Context) -> NsfwStarMaskView {
        let view = NsfwStarMaskView()
        view.apply(mode: mode, seed: seed)
        return view
    }

    func updateUIView(_ uiView: NsfwStarMaskView, context: Context) {
        uiView.apply(mode: mode, seed: seed)
    }
}

/// Shared NSFW and keyword/user/tag mute policy evaluator for all novel feeds and cover cards.
enum NovelContentFilter {
    private static let spoilerTagKeywords: [String] = [
        "ネタバレ", "spoiler", "剧透", "劇透", "スポイラー", "스포일러", "バレ注意", "ネタバレ注意",
    ]

    private static func normalizedRestrictionTag(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(trimmed.unicodeScalars.count)
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v >= 0xFF01 && v <= 0xFF5E, let ascii = UnicodeScalar(v - 0xFEE0) {
                scalars.append(ascii)
            } else {
                scalars.append(scalar)
            }
        }
        var s = String(scalars).lowercased()
        while s.hasPrefix("#") {
            s.removeFirst()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isR18G(_ novel: PixivNovel) -> Bool {
        novel.xRestrict >= 2 || novel.tags.contains { tag in
            let norm = normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18g") || norm.hasPrefix("r18g")
        }
    }

    static func isR18Only(_ novel: PixivNovel) -> Bool {
        !isR18G(novel) && (novel.xRestrict == 1 || novel.isXRestricted || novel.tags.contains { tag in
            let norm = normalizedRestrictionTag(tag.name)
            return norm.hasPrefix("r-18") || norm.hasPrefix("r18")
        })
    }

    static func isSpoiler(_ novel: PixivNovel) -> Bool {
        novel.tags.contains { tag in
            let name = tag.name.lowercased()
            let tr = tag.translatedName?.lowercased() ?? ""
            return spoilerTagKeywords.contains { kw in
                name.contains(kw) || tr.contains(kw)
            }
        }
    }

    static func decision(for novel: PixivNovel, allowAI: Bool = false) -> ContentFilterDecision {
        let r18G = isR18G(novel)
        let r18 = r18G || isR18Only(novel)
        return PixAPRuntime.shared.settings.evaluateContentFilter(
            isR18: r18,
            isR18G: r18G,
            isSpoiler: isSpoiler(novel),
            isAI: novel.isAI,
            allowAI: allowAI
        )
    }

    static func coverMaskMode(for novel: PixivNovel, allowAI: Bool = false) -> String {
        switch decision(for: novel, allowAI: allowAI) {
        case .show:
            return "show"
        case .mask:
            return "mask"
        case .replace, .hide:
            return "replace"
        }
    }

    static func isMuted(_ novel: PixivNovel) -> Bool {
        let muteStore = PixAPRuntime.shared.muteStore
        if muteStore.isNovelMuted(
            title: novel.title,
            seriesTitle: novel.series.title,
            caption: novel.caption
        ) {
            return true
        }
        let snap = muteStore.snapshot()
        if snap.isUserMuted(userId: novel.user.id) {
            return true
        }
        for tag in novel.tags {
            if snap.isTagMuted(name: tag.name, translatedName: tag.translatedName) {
                return true
            }
        }
        return false
    }

    static func shouldDisplay(_ novel: PixivNovel, allowAI: Bool = false) -> Bool {
        guard !isMuted(novel) else { return false }
        return decision(for: novel, allowAI: allowAI) != .hide
    }

    static func filterNovels(_ novels: [PixivNovel], allowAI: Bool = false) -> [PixivNovel] {
        novels.filter { shouldDisplay($0, allowAI: allowAI) }
    }
}

// MARK: - Novel List Card Row

struct NovelCardRowView: View {
    let novel: PixivNovel
    var allowAI: Bool = false
    let onTap: () -> Void
    let onTapAuthor: () -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (Bool) -> Void

    @State private var translatedTitle: String?
    @State private var translatedSeriesTitle: String?
    @State private var translatedExcerpt: String?
    @State private var translatedTags: [String: String] = [:]
    @State private var showingOriginal = false
    @State private var titleHandle: TranslationHandle?
    @State private var seriesHandle: TranslationHandle?
    @State private var excerptHandle: TranslationHandle?
    @State private var tagHandles: [TranslationHandle] = []
    @State private var translationRequestToken: UInt64 = 0

    private var hasTranslatedTitle: Bool {
        guard TranslationService.shared.isFeatureAvailable,
              let tr = translatedTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return false
        }
        return tr != novel.title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasTranslatedSeries: Bool {
        guard TranslationService.shared.isFeatureAvailable,
              let orig = novel.series.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !orig.isEmpty,
              let tr = translatedSeriesTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return false
        }
        return tr != orig
    }

    private var hasTranslatedExcerpt: Bool {
        guard TranslationService.shared.isFeatureAvailable,
              let tr = translatedExcerpt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tr.isEmpty else {
            return false
        }
        let orig = NovelTextMetadataHelper.cleanExcerpt(from: novel.caption)
        return !orig.isEmpty && tr != orig
    }

    private var hasAnyTranslation: Bool {
        hasTranslatedTitle || hasTranslatedSeries || hasTranslatedExcerpt || !translatedTags.isEmpty
    }

    var body: some View {
        let coverMaskMode = NovelContentFilter.coverMaskMode(for: novel, allowAI: allowAI)
        let resolvedTitle = (!showingOriginal && hasTranslatedTitle ? translatedTitle : nil) ?? novel.title
        let resolvedSeries: String? = {
            guard let stitle = novel.series.title, !stitle.isEmpty else { return nil }
            return (!showingOriginal && hasTranslatedSeries ? translatedSeriesTitle : nil) ?? stitle
        }()
        let origExcerpt = NovelTextMetadataHelper.cleanExcerpt(from: novel.caption)
        let resolvedExcerpt = (!showingOriginal && hasTranslatedExcerpt ? translatedExcerpt : nil) ?? origExcerpt

        // Avoid wrapping nested interactive `Button`s inside an outer `Button` (preserves VoiceOver & `.contextMenu`).
        NovelEditorialCardContent(
            novel: novel,
            coverMaskMode: coverMaskMode,
            displayTitle: resolvedTitle,
            displaySeriesTitle: resolvedSeries,
            displayExcerpt: resolvedExcerpt,
            translatedTags: translatedTags,
            hasAnyTranslation: hasAnyTranslation,
            showingOriginal: showingOriginal,
            onToggleOriginal: {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showingOriginal.toggle()
                }
            },
            onTapAuthor: onTapAuthor,
            onTapSeries: onTapSeries,
            onToggleBookmark: onToggleBookmark
        )
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: onTap)
        .onAppear { triggerTranslations() }
        .onChange(of: novel.id) { _, _ in resetAndRetranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndRetranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndRetranslate() }
        .onDisappear {
            cancelAllTranslations()
        }
    }

    private func resetAndRetranslate() {
        translatedTitle = nil
        translatedSeriesTitle = nil
        translatedExcerpt = nil
        translatedTags = [:]
        showingOriginal = false
        triggerTranslations()
    }

    private func cancelAllTranslations() {
        translationRequestToken &+= 1
        titleHandle?.cancel()
        titleHandle = nil
        seriesHandle?.cancel()
        seriesHandle = nil
        excerptHandle?.cancel()
        excerptHandle = nil
        for h in tagHandles { h.cancel() }
        tagHandles.removeAll()
    }

    private func triggerTranslations() {
        cancelAllTranslations()
        let requestToken = translationRequestToken
        guard TranslationService.shared.canTranslate else { return }

        let targetLang = TranslationSettingsStore.shared.snapshot.targetLanguage
        let origTitle = novel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ctx = TranslationContext(
            artworkTitle: origTitle.isEmpty ? nil : origTitle,
            knownTags: novel.tags.map(\.name),
            isR18: novel.isR18
        )

        if !origTitle.isEmpty {
            titleHandle = TranslationService.shared.translate(
                text: origTitle,
                priority: .normal,
                context: ctx,
                debounceMs: 30
            ) { result in
                guard self.translationRequestToken == requestToken else { return }
                if case .translated(let out, _) = result, out != origTitle {
                    translatedTitle = out
                }
            }
        }

        if let sid = novel.series.id, sid > 0,
           let rawSeries = novel.series.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawSeries.isEmpty {
            seriesHandle = TranslationService.shared.translate(
                text: rawSeries,
                priority: .normal,
                context: ctx,
                debounceMs: 30
            ) { result in
                guard self.translationRequestToken == requestToken else { return }
                if case .translated(let out, _) = result, out != rawSeries {
                    translatedSeriesTitle = out
                }
            }
        }

        // 用户决策：小说卡片简介与标签同步接入翻译并走 TranslationService L1/L2 缓存；简介仅截取前 260 字节省 Token。
        let origExcerpt = NovelTextMetadataHelper.cleanExcerpt(from: novel.caption)
        if !origExcerpt.isEmpty {
            let excerptSnippet = String(origExcerpt.prefix(260))
            excerptHandle = TranslationService.shared.translate(
                text: excerptSnippet,
                priority: .normal,
                context: ctx,
                debounceMs: 40
            ) { result in
                guard self.translationRequestToken == requestToken else { return }
                if case .translated(let out, _) = result, out != excerptSnippet {
                    translatedExcerpt = out
                }
            }
        }

        var seenTagNames = Set<String>()
        for tag in novel.tags.prefix(10) {
            let rawName = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawName.isEmpty, seenTagNames.insert(rawName).inserted else { continue }
            if let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines),
               !official.isEmpty,
               !LocalTextFilter.shouldTranslate(official, targetLanguage: targetLang) {
                continue
            }
            let handle = TranslationService.shared.translate(
                text: rawName,
                priority: .normal,
                context: ctx,
                debounceMs: 40
            ) { result in
                guard self.translationRequestToken == requestToken else { return }
                if case .translated(let out, _) = result, out != rawName {
                    translatedTags[rawName] = out
                }
            }
            tagHandles.append(handle)
        }
    }
}

// MARK: - Series Next-Episode Bounded In-Memory Preload Cache
// 用户决策：小说系列连载读至后段自动后台轻量预载下一话，切换章节零等待。

@MainActor
final class NovelPreloadCache {
    static let shared = NovelPreloadCache()

    struct Entry {
        var novel: PixivNovel
        let webData: PixivNovelWebResponse
        let storedAt: TimeInterval
    }
    struct MutationToken: Equatable { let generation: UInt64; let version: UInt64 }
    private struct CacheKey: Hashable { let scopeKey: String; let novelId: Int }
    private struct BookmarkMutation { let bookmarked: Bool; let version: UInt64; let updatedAt: TimeInterval }

    private let maxEntries = 3
    private let maxMutationEntries = 64
    private let ttl: TimeInterval = 10 * 60
    private var cacheGeneration: UInt64 = 0
    private var entries: [CacheKey: Entry] = [:]
    private var order: [CacheKey] = []
    private var bookmarkMutations: [CacheKey: BookmarkMutation] = [:]
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    private init() {
        let nc = NotificationCenter.default
        let acctObs = nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
        let demoObs = nc.addObserver(forName: .pixapDemoModeRestartRequested, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
        let bookmarkObs = nc.addObserver(forName: .pixapNovelBookmarkDidChange, object: nil, queue: .main) { [weak self] note in
            guard let nid = note.userInfo?["novelId"] as? Int, let bookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            MainActor.assumeIsolated { self?.syncBookmark(novelId: nid, bookmarked: bookmarked) }
        }
        let filterObs = nc.addObserver(forName: .pixapSettingsDidChange, object: nil, queue: .main) { [weak self] note in
            guard AppSettingsStore.changeCategory(from: note).contains(.contentFilter) else { return }
            MainActor.assumeIsolated { self?.clear() }
        }
        let muteObs = nc.addObserver(forName: .pixapMuteDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
        observers = [acctObs, demoObs, bookmarkObs, filterObs, muteObs]
    }

    private func syncBookmark(novelId: Int, bookmarked: Bool, now: TimeInterval = Date().timeIntervalSince1970) {
        guard let scopeKey = activeScopeKey() else { return }
        let key = CacheKey(scopeKey: scopeKey, novelId: novelId)
        let nextVer = (bookmarkMutations[key]?.version ?? 0) &+ 1
        bookmarkMutations[key] = BookmarkMutation(bookmarked: bookmarked, version: nextVer, updatedAt: now)
        if bookmarkMutations.count > maxMutationEntries,
           let oldestKey = bookmarkMutations.min(by: { $0.value.updatedAt < $1.value.updatedAt })?.key {
            bookmarkMutations.removeValue(forKey: oldestKey)
        }
        guard var entry = entries[key], entry.novel.isBookmarked != bookmarked else { return }
        entry.novel.isBookmarked = bookmarked
        entry.novel.totalBookmarks = max(0, entry.novel.totalBookmarks + (bookmarked ? 1 : -1))
        entries[key] = entry
    }

    func currentMutationToken(for novelId: Int, scope: AuthSessionManager.ActiveAccountScopeSnapshot) -> MutationToken {
        guard scope.accountStoreReadable else { return MutationToken(generation: cacheGeneration, version: 0) }
        let ver = bookmarkMutations[CacheKey(scopeKey: scope.scopeKey, novelId: novelId)]?.version ?? 0
        return MutationToken(generation: cacheGeneration, version: ver)
    }

    private func activeScopeKey() -> String? {
        let snap = PixAPRuntime.shared.auth.activeScopeSnapshot
        guard snap.accountStoreReadable else { return nil }
        return snap.scopeKey
    }

    func contains(novelId: Int, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        pruneExpired(now: now)
        guard let scopeKey = activeScopeKey() else { return false }
        return entries[CacheKey(scopeKey: scopeKey, novelId: novelId)] != nil
    }

    func store(
        novelId: Int,
        novel: PixivNovel,
        webData: PixivNovelWebResponse,
        expectedScope: AuthSessionManager.ActiveAccountScopeSnapshot? = nil,
        expectedMutationToken: MutationToken? = nil,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        pruneExpired(now: now)
        let liveScope = PixAPRuntime.shared.auth.activeScopeSnapshot
        guard liveScope.accountStoreReadable else { return }
        if let expectedScope, !liveScope.matchesActiveSession(expectedScope) { return }
        let key = CacheKey(scopeKey: liveScope.scopeKey, novelId: novelId)
        if let token = expectedMutationToken,
           (cacheGeneration != token.generation || (bookmarkMutations[key]?.version ?? 0) != token.version) {
            return
        }
        var reconciled = novel
        if expectedMutationToken == nil, let latest = bookmarkMutations[key], reconciled.isBookmarked != latest.bookmarked {
            reconciled.isBookmarked = latest.bookmarked
            reconciled.totalBookmarks = max(0, reconciled.totalBookmarks + (latest.bookmarked ? 1 : -1))
        }
        entries[key] = Entry(novel: reconciled, webData: webData, storedAt: now)
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    func take(novelId: Int, now: TimeInterval = Date().timeIntervalSince1970) -> Entry? {
        pruneExpired(now: now)
        guard let scopeKey = activeScopeKey() else { return nil }
        let key = CacheKey(scopeKey: scopeKey, novelId: novelId)
        guard let entry = entries.removeValue(forKey: key) else { return nil }
        order.removeAll { $0 == key }
        return entry
    }

    func clear() {
        cacheGeneration &+= 1
        entries.removeAll()
        order.removeAll()
        bookmarkMutations.removeAll()
    }

    private func pruneExpired(now: TimeInterval) {
        let expiredKeys = entries.compactMap { (now - $0.value.storedAt) > ttl ? $0.key : nil }
        if !expiredKeys.isEmpty {
            for key in expiredKeys { entries.removeValue(forKey: key) }
            let expiredSet = Set(expiredKeys)
            order.removeAll { expiredSet.contains($0) }
        }
        bookmarkMutations = bookmarkMutations.filter { (now - $0.value.updatedAt) <= ttl }
    }
}

// MARK: - Pure-Swift Native Novel Presenter (Replaces LazyFlutterNovelPresenter on iPhone, iPad & Mac)

@MainActor
final class NovelPresenter {
    static let shared = NovelPresenter()
    private weak var presentedNav: UINavigationController?

    private init() {}

    /// Presents the pure-Swift Novel Hub (or routes directly to a Novel Reader / Series when a URL is supplied).
    func present(from presenter: UIViewController, initialNovelURL: String? = nil) {
        if let urlStr = initialNovelURL, !urlStr.isEmpty {
            if let seriesId = extractInt(from: urlStr, pattern: #"/novel/series/(\d+)"#) {
                presentSeries(seriesId: seriesId, from: presenter)
                return
            }
            if let novelId = extractInt(from: urlStr, pattern: #"(?:/novel/show\.php\?[^#]*\bid=|/novels/)(\d+)"#) {
                presentReader(novelId: novelId, preloadedNovel: nil, from: presenter)
                return
            }
        }

        if let existing = presentedNav, existing.presentingViewController != nil {
            existing.popToRootViewController(animated: true)
            return
        }

        let hub = NovelHubViewController()
        let nav = UINavigationController(rootViewController: hub)
        nav.setNavigationBarHidden(true, animated: false)
        nav.modalPresentationStyle = .fullScreen
        nav.enableSystemEdgeSwipeBack()
        presentedNav = nav
        presenter.present(nav, animated: true)
    }

    func presentReader(novelId: Int, preloadedNovel: PixivNovel?, from presenter: UIViewController) {
        let vc = NovelReaderViewController(novelId: novelId, preloadedNovel: preloadedNovel)
        if let nav = presenter.navigationController {
            nav.enableSystemEdgeSwipeBack()
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            presenter.present(nav, animated: true)
        }
    }

    func presentSeries(seriesId: Int, from presenter: UIViewController) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        if let nav = presenter.navigationController {
            nav.enableSystemEdgeSwipeBack()
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.modalPresentationStyle = .fullScreen
            nav.enableSystemEdgeSwipeBack()
            presenter.present(nav, animated: true)
        }
    }

    func dismissIfPresented() {
        presentedNav?.dismiss(animated: true)
        presentedNav = nil
    }

    private func extractInt(from text: String, pattern: String) -> Int? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }
}
