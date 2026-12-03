import PixAPCore
import SwiftUI
import UIKit

// MARK: - Single-Layer Liquid Glass Segmented Bar for SwiftUI
// 铁律（AGENTS.md）：全项目所有悬浮分页器与切换器统一使用单层真液态玻璃
// `LiquidGlassSegmentedControl`，严禁退回裸 `Picker(.segmented)` 或双层套壳。

struct LiquidGlassSegmentedBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int
    var height: CGFloat = 38

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl()
        control.preferredControlHeight = height
        control.apportionsSegmentWidthsByContent = true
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
        syncSegments(on: uiView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LiquidGlassSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let width: CGFloat
        if let proposedWidth = proposal.width, proposedWidth.isFinite {
            width = min(max(intrinsic.width, 120), proposedWidth)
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
        let clamped = titles.isEmpty ? UISegmentedControl.noSegment : min(max(0, selectedIndex), titles.count - 1)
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
            UISelectionFeedbackGenerator().selectionChanged()
            parent.selectedIndex = idx
        }
    }
}

// MARK: - Async Novel Image Loader View (Demo Local Assets + Live Pixiv Pipeline)

struct NovelAsyncImageView: View {
    let source: String?
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?
    @State private var token: UUID?

    var body: some View {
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
        tv.adjustsFontForContentSizeCategory = true
        tv.delegate = context.coordinator
        tv.linkTextAttributes = [
            .foregroundColor: UIColor.tintColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ]
        tv.attributedText = attributedText
        return tv
    }

    func updateUIView(_ uiView: SelfSizingTextKit2TextView, context: Context) {
        context.coordinator.onTapLink = onTapLink
        if !uiView.attributedText.isEqual(to: attributedText) {
            uiView.attributedText = attributedText
            uiView.invalidateIntrinsicContentSize()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SelfSizingTextKit2TextView, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        guard width > 1 else { return nil }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitting.height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onTapLink: ((URL) -> Void)?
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
        let width = bounds.width > 0 ? bounds.width : UIScreen.main.bounds.width
        return sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
    }
}

// MARK: - Novel Typography Builder

enum NovelTypography {
    static func font(size: Double, family: String, weight: UIFont.Weight = .regular) -> UIFont {
        let pt = CGFloat(min(max(size, 12.0), 32.0))
        let base = UIFont.systemFont(ofSize: pt, weight: weight)
        switch family {
        case "serif":
            if let desc = base.fontDescriptor.withDesign(.serif) {
                return UIFont(descriptor: desc, size: pt)
            }
            return UIFont(name: "Songti SC", size: pt) ?? base
        case "rounded":
            if let desc = base.fontDescriptor.withDesign(.rounded) {
                return UIFont(descriptor: desc, size: pt)
            }
            return base
        default:
            return base
        }
    }

    static func buildAttributedProse(
        segments: [NovelParsedSegment],
        fontSize: Double,
        lineSpacing: Double,
        fontFamily: String,
        translatedOverride: String? = nil
    ) -> NSAttributedString {
        let bodyFont = font(size: fontSize, family: fontFamily, weight: .regular)
        let rubyFont = font(size: max(10, fontSize * 0.72), family: fontFamily, weight: .regular)
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = CGFloat(min(max(lineSpacing, 1.2), 2.2))
        para.paragraphSpacing = CGFloat(fontSize * 0.55)
        para.lineBreakMode = .byWordWrapping

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: UIColor.label,
            .paragraphStyle: para,
        ]

        if let translatedOverride, !translatedOverride.isEmpty {
            return NSAttributedString(string: translatedOverride, attributes: baseAttrs)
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
                        .foregroundColor: UIColor.secondaryLabel,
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
        return result
    }
}

// MARK: - Novel List Card Row

struct NovelCardRowView: View {
    let novel: PixivNovel
    let onTap: () -> Void
    let onTapAuthor: () -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (Bool) -> Void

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
                        Text(novel.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 4)

                        Button {
                            onToggleBookmark(false)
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
                        Button {
                            onTapSeries(sid)
                        } label: {
                            Label(stitle, systemImage: "books.vertical")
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
                                    Text("#\(tag.name)")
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
                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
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
