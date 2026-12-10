import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Single-Layer Liquid Glass Segmented Bar for SwiftUI
// 铁律（AGENTS.md）：全项目所有悬浮分页器与切换器统一使用单层真液态玻璃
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
        if uiView.preferredControlHeight != height {
            uiView.preferredControlHeight = height
        }
        if uiView.apportionsSegmentWidthsByContent != apportionsByContent {
            uiView.apportionsSegmentWidthsByContent = apportionsByContent
        }
        if uiView.horizontalItemPadding != horizontalItemPadding {
            uiView.horizontalItemPadding = horizontalItemPadding
        }
        if abs(uiView.titleFont.pointSize - fontSize) > 0.1 {
            uiView.titleFont = .systemFont(ofSize: fontSize, weight: .medium)
            uiView.selectedTitleFont = .systemFont(ofSize: fontSize, weight: .semibold)
        }
        syncSegments(on: uiView)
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

    private func syncSegments(on control: LiquidGlassSegmentedControl) {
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
            control.selectedSegmentIndex = clamped
        }
    }

    final class Coordinator: NSObject {
        var parent: LiquidGlassSegmentedBar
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
    @State private var image: UIImage?
    @State private var token: UUID?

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
                    .frame(maxWidth: .infinity, minHeight: 140)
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
        .onDisappear {
            if let token {
                NativeArtworkImageLoader.shared.cancel(token)
                self.token = nil
            }
        }
    }

    private func load() {
        if let token {
            NativeArtworkImageLoader.shared.cancel(token)
            self.token = nil
        }
        guard let source, !source.isEmpty else {
            image = nil
            return
        }
        let isDemoLocal = DemoAssetBundle.extractIndex(from: source) != nil
            || source.hasPrefix("assets/")
        if isDemoLocal, let filePath = DemoAssetBundle.filePath(for: source),
           let localImage = UIImage(contentsOfFile: filePath) {
            image = localImage
            return
        }
        let localPath = isDemoLocal ? source : nil
        let remoteURL = isDemoLocal ? nil : source
        token = NativeArtworkImageLoader.shared.loadImage(
            path: localPath,
            url: remoteURL
        ) { loaded in
            image = loaded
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

/// Lightweight, 120 FPS CoreText `CTFrameDraw` SwiftUI wrapper whose rendered glyphs and line breaks are
/// 100% pixel-identical to `NovelCoreTextEngine` pagination — never inserts `...` ellipsis truncation
/// and never clips half-lines vertically.
struct NovelCoreTextSliceView: UIViewRepresentable {
    let contentKey: String
    let attributedText: NSAttributedString
    let preferredWidth: CGFloat
    let premeasuredHeight: CGFloat
    var onTapLink: ((URL) -> Void)? = nil

    func makeUIView(context: Context) -> NovelCoreTextDrawView {
        let view = NovelCoreTextDrawView()
        view.configure(
            contentKey: contentKey,
            attributedText: attributedText,
            onTapLink: onTapLink
        )
        return view
    }

    func updateUIView(_ uiView: NovelCoreTextDrawView, context: Context) {
        uiView.configure(
            contentKey: contentKey,
            attributedText: attributedText,
            onTapLink: onTapLink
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

final class NovelCoreTextDrawView: UIView {
    private var contentKey: String = ""
    private var attributedText: NSAttributedString = NSAttributedString()
    private var onTapLink: ((URL) -> Void)?
    private var hasLinks: Bool = false
    private var cachedStyle: UIUserInterfaceStyle?
    private var cachedFramesetter: CTFramesetter?
    private var cachedResolvedAttributed: NSAttributedString?
    private var linkTapRecognizer: UITapGestureRecognizer?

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
            self.setNeedsDisplay()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        contentKey: String,
        attributedText: NSAttributedString,
        onTapLink: ((URL) -> Void)?
    ) {
        self.onTapLink = onTapLink
        if self.contentKey != contentKey {
            self.contentKey = contentKey
            self.attributedText = attributedText
            self.cachedStyle = nil
            self.cachedFramesetter = nil
            self.cachedResolvedAttributed = nil

            var foundLink = false
            if onTapLink != nil && attributedText.length > 0 {
                attributedText.enumerateAttribute(
                    .link,
                    in: NSRange(location: 0, length: attributedText.length),
                    options: []
                ) { val, _, stop in
                    if val != nil {
                        foundLink = true
                        stop.pointee = true
                    }
                }
            }
            self.hasLinks = foundLink
            self.isUserInteractionEnabled = foundLink
            if foundLink && linkTapRecognizer == nil {
                let tap = UITapGestureRecognizer(target: self, action: #selector(handleLinkTap(_:)))
                addGestureRecognizer(tap)
                linkTapRecognizer = tap
            }
            setNeedsDisplay()
        } else {
            let shouldEnable = hasLinks && onTapLink != nil
            if isUserInteractionEnabled != shouldEnable {
                isUserInteractionEnabled = shouldEnable
            }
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
        // Top of path = size.height (exact UIKit y = 0); extend bottom by 4pt so subpixel rounding
        // never drops the last line (while pagination already guarantees descenders sit inside size.height).
        let path = CGPath(
            rect: CGRect(x: 0, y: -4, width: size.width, height: size.height + 4),
            transform: nil
        )
        return CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), path, nil)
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
        guard hasLinks, onTapLink != nil, bounds.contains(point) else { return false }
        return linkURL(at: point) != nil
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
                let strIdx = CTLineGetStringIndexForPosition(line, CGPoint(x: max(0, relX), y: 0))
                if strIdx != kCFNotFound, strIdx >= 0, strIdx < attributedText.length {
                    if let url = attributedText.attribute(.link, at: strIdx, effectiveRange: nil) as? URL {
                        return url
                    }
                    if let urlStr = attributedText.attribute(.link, at: strIdx, effectiveRange: nil) as? String,
                       let url = URL(string: urlStr) {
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

// MARK: - Apple Books-Style Reader Theme & Typography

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
    @Published private(set) var reactivatingChoices: Set<NovelFontChoice> = []
    @Published private(set) var persistedDownloadedChoices: Set<NovelFontChoice> = []
    @Published private(set) var fontRevision: Int = 0

    private nonisolated static let coverageCacheLock = NSLock()
    private nonisolated(unsafe) static var coverageCache: [String: Bool] = [:]
    /// Simplified Chinese + CJK probe scalars absent from Japanese-only fonts like Hiragino Mincho.
    private nonisolated static let simplifiedChineseProbeScalars: [UTF32Char] = "这说们为个国学书时来".unicodeScalars.map(\.value)
    private var pendingCompletions: [NovelFontChoice: [@MainActor (Bool) -> Void]] = [:]

    /// Thread-safe mutable callback state for CoreText's background progress handler closure.
    private final class CoreTextMatchCallbackState: @unchecked Sendable {
        private let lock = NSLock()
        private var didComplete = false
        private var didActuallyDownload = false

        func markDownloaded() {
            lock.withLock {
                didActuallyDownload = true
            }
        }

        func markCompletedOnce() -> (shouldProceed: Bool, didDownload: Bool) {
            lock.withLock {
                guard !didComplete else { return (false, didActuallyDownload) }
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

    func isDownloading(_ choice: NovelFontChoice) -> Bool {
        downloadingProgress[choice] != nil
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
        let names = choice.downloadableDescriptorNames
        guard !names.isEmpty else { return }

        reactivatingChoices.insert(choice)
        let descriptors = names.map { name in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        } as CFArray

        let callbackState = CoreTextMatchCallbackState()
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            let dict = progressParameter as NSDictionary
            let percent = (dict[kCTFontDescriptorMatchingPercentage as String] as? Double) ?? 0
            switch state {
            case .downloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    self.downloadingProgress[choice] = min(0.95, max(0.12, percent / 100.0))
                }
            case .didFinishDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    if self.downloadingProgress[choice] != nil {
                        self.downloadingProgress[choice] = 0.98
                    }
                }
            case .didFailWithError:
                let (shouldProceed, _) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    if hadWaiters {
                        NativeHUD.showError("「\(choice.title)」字体下载失败，请检查网络连接")
                    }
                    self.drainPendingCompletions(for: choice, success: false)
                }
            case .didFinish:
                let (shouldProceed, downloaded) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    Self.clearCoverageCache(for: choice)
                    self.refreshInstalledChoices()
                    let ok = self.isInstalled(choice)
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    if ok {
                        self.markPersistedDownloaded(choice)
                        self.fontRevision &+= 1
                        if hadWaiters {
                            PixAPHaptics.notification(.success)
                            NativeHUD.showSuccess(downloaded ? "已下载并切换为\(choice.title)" : "已切换为\(choice.title)")
                        }
                    } else if hadWaiters {
                        NativeHUD.showError("当前系统暂不可用「\(choice.title)」字体")
                    }
                    self.drainPendingCompletions(for: choice, success: ok)
                }
            default:
                break
            }
            return true
        }
    }

    /// Downloads an Apple-hosted Simplified Chinese font on demand via CoreText if not yet present.
    /// Merges concurrent requests (including taps while `reactivateIfNeeded` is running) so callbacks never drop.
    func ensureInstalled(_ choice: NovelFontChoice, completion: @escaping @MainActor (Bool) -> Void) {
        if isInstalled(choice) {
            markPersistedDownloaded(choice)
            completion(true)
            return
        }
        let names = choice.downloadableDescriptorNames
        guard !names.isEmpty else {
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

        let descriptors = names.map { name in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        } as CFArray

        let callbackState = CoreTextMatchCallbackState()
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            let dict = progressParameter as NSDictionary
            let percent = (dict[kCTFontDescriptorMatchingPercentage as String] as? Double) ?? 0
            switch state {
            case .didBegin:
                Task { @MainActor in
                    self.downloadingProgress[choice] = max(0.08, percent / 100.0)
                }
            case .downloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    self.downloadingProgress[choice] = min(0.95, max(0.12, percent / 100.0))
                }
            case .didFinishDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    self.downloadingProgress[choice] = 0.98
                }
            case .didFailWithError:
                let (shouldProceed, _) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    NativeHUD.showError("「\(choice.title)」字体下载失败，请检查网络连接")
                    self.drainPendingCompletions(for: choice, success: false)
                }
            case .didFinish:
                let (shouldProceed, downloaded) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    Self.clearCoverageCache(for: choice)
                    self.refreshInstalledChoices()
                    let ok = self.isInstalled(choice)
                    if ok {
                        self.markPersistedDownloaded(choice)
                        self.fontRevision &+= 1
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(downloaded ? "已下载并切换为\(choice.title)" : "已切换为\(choice.title)")
                    } else {
                        NativeHUD.showError("当前系统暂不可用「\(choice.title)」字体")
                    }
                    self.drainPendingCompletions(for: choice, success: ok)
                }
            default:
                break
            }
            return true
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
        para.lineSpacing = CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15))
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
                result.append(NSAttributedString(string: " [跳转至第 \(pageNumber) 页] ", attributes: attrs))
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

// MARK: - Novel List Card Row

struct NovelCardRowView: View {
    let novel: PixivNovel
    let onTap: () -> Void
    let onTapAuthor: () -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (Bool) -> Void

    @State private var translatedTitle: String?
    @State private var translatedSeriesTitle: String?
    @State private var showingOriginal = false
    @State private var titleHandle: TranslationHandle?
    @State private var seriesHandle: TranslationHandle?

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

    private var hasAnyTranslation: Bool {
        hasTranslatedTitle || hasTranslatedSeries
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 14) {
                ZStack(alignment: .topLeading) {
                    NovelAsyncImageView(source: novel.imageUrls.medium, contentMode: .fill)
                        .frame(width: 82, height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )

                    if novel.isR18 || novel.isAI {
                        HStack(spacing: 3) {
                            if novel.isR18 {
                                Text("R-18")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.red.opacity(0.86), in: Capsule())
                            }
                            if novel.isAI {
                                Text("AI")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                            }
                        }
                        .padding(6)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text((!showingOriginal && hasTranslatedTitle ? translatedTitle : nil) ?? novel.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            if hasAnyTranslation {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.18)) {
                                        showingOriginal.toggle()
                                    }
                                } label: {
                                    Image(systemName: "translate")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(showingOriginal ? Color.accentColor : Color(uiColor: .tertiaryLabel))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(
                                            showingOriginal ? Color.accentColor.opacity(0.12) : Color.clear,
                                            in: Capsule()
                                        )
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(showingOriginal ? "显示译文" : "显示原文")
                            }
                        }

                        Spacer(minLength: 4)

                        // 用户决策：小说卡片单点心形收藏遵循「默认私密收藏」设置，长按菜单保留显式公开/私密选项。
                        Button {
                            onToggleBookmark(PixAPRuntime.shared.settings.defaultPrivateLike)
                        } label: {
                            Image(systemName: novel.isBookmarked ? "heart.fill" : "heart")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(novel.isBookmarked ? .pink : .secondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                onToggleBookmark(false)
                            } label: {
                                Label(novel.isBookmarked ? "取消收藏" : "公开收藏", systemImage: novel.isBookmarked ? "heart.slash" : "heart")
                            }
                            if !novel.isBookmarked {
                                Button {
                                    onToggleBookmark(true)
                                } label: {
                                    Label("悄悄收藏（私密）", systemImage: "lock")
                                }
                            }
                        }
                    }

                    Button(action: onTapAuthor) {
                        HStack(spacing: 6) {
                            NovelAsyncImageView(source: novel.user.profileImageUrls.medium, contentMode: .fill)
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                            Text(novel.user.name)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)

                    if let sid = novel.series.id, sid > 0, let stitle = novel.series.title, !stitle.isEmpty {
                        let displaySeries = (!showingOriginal && hasTranslatedSeries ? translatedSeriesTitle : nil) ?? stitle
                        Button {
                            onTapSeries(sid)
                        } label: {
                            Label(displaySeries, systemImage: "books.vertical")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 10) {
                        Label("\(novel.textLength) 字", systemImage: "text.alignleft")
                        Label("\(novel.totalBookmarks)", systemImage: "heart")
                        if novel.pageCount > 1 {
                            Label("\(novel.pageCount) 页", systemImage: "doc.plaintext")
                        }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)

                    if !novel.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(Array(novel.tags.prefix(5).enumerated()), id: \.offset) { _, tag in
                                    let displayTag = (TranslationService.shared.isFeatureAvailable && !(tag.translatedName?.isEmpty ?? true))
                                        ? (tag.translatedName ?? tag.name)
                                        : tag.name
                                    Text("#\(displayTag)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                                }
                            }
                        }
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.pixapCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
        .onAppear { triggerTranslations() }
        .onChange(of: novel.id) { _, _ in
            translatedTitle = nil
            translatedSeriesTitle = nil
            showingOriginal = false
            triggerTranslations()
        }
        .onDisappear {
            titleHandle?.cancel()
            titleHandle = nil
            seriesHandle?.cancel()
            seriesHandle = nil
        }
    }

    private func triggerTranslations() {
        titleHandle?.cancel()
        titleHandle = nil
        seriesHandle?.cancel()
        seriesHandle = nil
        guard TranslationService.shared.canTranslate else { return }

        let expectedID = novel.id
        let ctx = TranslationContext(artworkTitle: nil, knownTags: [], isR18: novel.isR18)

        let origTitle = novel.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !origTitle.isEmpty {
            titleHandle = TranslationService.shared.translate(
                text: origTitle,
                priority: .normal,
                context: ctx,
                debounceMs: 30
            ) { result in
                guard novel.id == expectedID else { return }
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
                guard novel.id == expectedID else { return }
                if case .translated(let out, _) = result, out != rawSeries {
                    translatedSeriesTitle = out
                }
            }
        }
    }
}

// MARK: - Series Next-Episode Bounded In-Memory Preload Cache
// 用户决策：小说系列连载读至后段自动后台轻量预载下一话，切换章节零等待。

@MainActor
final class NovelPreloadCache {
    static let shared = NovelPreloadCache()

    struct Entry {
        let novel: PixivNovel
        let webData: PixivNovelWebResponse
        let storedAt: TimeInterval
    }

    private let maxEntries = 3
    private let ttl: TimeInterval = 10 * 60
    private var entries: [Int: Entry] = [:]
    private var order: [Int] = []

    private init() {}

    func contains(novelId: Int, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        pruneExpired(now: now)
        return entries[novelId] != nil
    }

    func peekNovel(novelId: Int, now: TimeInterval = Date().timeIntervalSince1970) -> PixivNovel? {
        pruneExpired(now: now)
        return entries[novelId]?.novel
    }

    func store(
        novelId: Int,
        novel: PixivNovel,
        webData: PixivNovelWebResponse,
        now: TimeInterval = Date().timeIntervalSince1970
    ) {
        pruneExpired(now: now)
        entries[novelId] = Entry(novel: novel, webData: webData, storedAt: now)
        order.removeAll { $0 == novelId }
        order.append(novelId)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    func take(novelId: Int, now: TimeInterval = Date().timeIntervalSince1970) -> Entry? {
        pruneExpired(now: now)
        guard let entry = entries.removeValue(forKey: novelId) else { return nil }
        order.removeAll { $0 == novelId }
        return entry
    }

    func clear() {
        entries.removeAll()
        order.removeAll()
    }

    private func pruneExpired(now: TimeInterval) {
        let expiredIDs = entries.compactMap { id, entry in
            (now - entry.storedAt) > ttl ? id : nil
        }
        guard !expiredIDs.isEmpty else { return }
        for id in expiredIDs {
            entries.removeValue(forKey: id)
        }
        let expiredSet = Set(expiredIDs)
        order.removeAll { expiredSet.contains($0) }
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
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .fullScreen
        presentedNav = nav
        presenter.present(nav, animated: true)
    }

    func presentReader(novelId: Int, preloadedNovel: PixivNovel?, from presenter: UIViewController) {
        let vc = NovelReaderViewController(novelId: novelId, preloadedNovel: preloadedNovel)
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
            nav.modalPresentationStyle = .fullScreen
            presenter.present(nav, animated: true)
        }
    }

    func presentSeries(seriesId: Int, from presenter: UIViewController) {
        let vc = NovelSeriesViewController(seriesId: seriesId)
        if let nav = presenter.navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            let nav = UINavigationController(rootViewController: vc)
            nav.setNavigationBarHidden(true, animated: false)
            nav.enableSystemEdgeSwipeBack()
            nav.modalPresentationStyle = .fullScreen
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
