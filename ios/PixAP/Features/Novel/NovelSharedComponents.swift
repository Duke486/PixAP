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
        tv.adjustsFontForContentSizeCategory = true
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
        let width = proposal.width ?? uiView.bounds.width
        guard width > 1 else { return nil }
        let roundedW = floor(width)
        if let cached = context.coordinator.cachedSize,
           cached.key == contentKey,
           abs(cached.width - roundedW) < 0.5 {
            return cached.size
        }
        let fitting = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let result = CGSize(width: width, height: ceil(fitting.height))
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
        let width = bounds.width > 0 ? bounds.width : fallbackWidth
        return sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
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

    nonisolated static func hasFullCJKCoverage(postScriptName: String) -> Bool {
        coverageCacheLock.lock()
        if let cached = coverageCache[postScriptName] {
            coverageCacheLock.unlock()
            return cached
        }
        coverageCacheLock.unlock()

        // Verify the font is actually registered/installed (not a synthetic fallback descriptor).
        let attrs = [kCTFontNameAttribute: postScriptName] as CFDictionary
        let desc = CTFontDescriptorCreateWithAttributes(attrs)
        let ctFont: CTFont
        if let matched = CTFontDescriptorCreateMatchingFontDescriptor(desc, nil) {
            ctFont = CTFontCreateWithFontDescriptor(matched, 16, nil)
        } else if let uiFont = UIFont(name: postScriptName, size: 16) {
            ctFont = uiFont as CTFont
        } else {
            return false
        }
        let actualName = CTFontCopyPostScriptName(ctFont) as String
        let normalizedExpected = postScriptName.lowercased().replacingOccurrences(of: "-", with: "")
        let normalizedActual = actualName.lowercased().replacingOccurrences(of: "-", with: "")
        guard actualName.caseInsensitiveCompare(postScriptName) == .orderedSame
                || normalizedActual == normalizedExpected
                || normalizedActual.contains(normalizedExpected) else {
            return false
        }
        let charset = CTFontCopyCharacterSet(ctFont)
        let covered = simplifiedChineseProbeScalars.allSatisfy { CFCharacterSetIsLongCharacterMember(charset, $0) }

        if covered {
            coverageCacheLock.lock()
            coverageCache[postScriptName] = true
            coverageCacheLock.unlock()
        }
        return covered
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

    func refreshInstalledChoices() {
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

        var didComplete = false
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            let dict = progressParameter as NSDictionary
            let percent = (dict[kCTFontDescriptorMatchingPercentage as String] as? Double) ?? 0
            switch state {
            case .downloading:
                Task { @MainActor in
                    self.downloadingProgress[choice] = min(0.95, max(0.12, percent / 100.0))
                }
            case .didFinishDownloading:
                Task { @MainActor in
                    if self.downloadingProgress[choice] != nil {
                        self.downloadingProgress[choice] = 0.98
                    }
                }
            case .didFailWithError:
                guard !didComplete else { return true }
                didComplete = true
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                }
            case .didFinish:
                guard !didComplete else { return true }
                didComplete = true
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    Self.clearCoverageCache(for: choice)
                    self.refreshInstalledChoices()
                    if self.isInstalled(choice) {
                        self.markPersistedDownloaded(choice)
                        self.fontRevision &+= 1
                    }
                }
            default:
                break
            }
            return true
        }
    }

    /// Downloads an Apple-hosted Simplified Chinese font on demand via CoreText if not yet present.
    func ensureInstalled(_ choice: NovelFontChoice, completion: @escaping @MainActor (Bool) -> Void) {
        refreshInstalledChoices()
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
        guard downloadingProgress[choice] == nil else { return }
        downloadingProgress[choice] = 0.05

        let descriptors = names.map { name in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        } as CFArray

        var didComplete = false
        var didActuallyDownload = false
        CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            let dict = progressParameter as NSDictionary
            let percent = (dict[kCTFontDescriptorMatchingPercentage as String] as? Double) ?? 0
            switch state {
            case .didBegin:
                Task { @MainActor in
                    self.downloadingProgress[choice] = max(0.08, percent / 100.0)
                }
            case .downloading:
                didActuallyDownload = true
                Task { @MainActor in
                    self.downloadingProgress[choice] = min(0.95, max(0.12, percent / 100.0))
                }
            case .didFinishDownloading:
                didActuallyDownload = true
                Task { @MainActor in
                    self.downloadingProgress[choice] = 0.98
                }
            case .didFailWithError:
                guard !didComplete else { return true }
                didComplete = true
                Task { @MainActor in
                    self.reactivatingChoices.remove(choice)
                    self.downloadingProgress.removeValue(forKey: choice)
                    NativeHUD.showError("「\(choice.title)」字体下载失败，请检查网络连接")
                    completion(false)
                }
            case .didFinish:
                guard !didComplete else { return true }
                didComplete = true
                let downloaded = didActuallyDownload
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
                    completion(ok)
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
        let pt = CGFloat(min(max(size, 12.0), 32.0))
        let name = resolvedFontName(for: family, bold: bold)
        return .custom(name, size: pt)
    }

    static func font(size: Double, family: String, weight: UIFont.Weight = .regular) -> UIFont {
        let pt = CGFloat(min(max(size, 12.0), 32.0))
        let isBold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        let name = resolvedFontName(for: family, bold: isBold)
        if let custom = UIFont(name: name, size: pt) {
            return custom
        }
        return UIFont.systemFont(ofSize: pt, weight: weight)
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
            if trimmedLead.hasPrefix("\u{3000}") || trimmedLead.hasPrefix("「") || trimmedLead.hasPrefix("『") || trimmedLead.hasPrefix("“") {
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
        if firstLineIndent {
            para.firstLineHeadIndent = CGFloat(fontSize * 2.0)
        }

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: para,
        ]

        if let translatedOverride, !translatedOverride.isEmpty {
            let formatted = formatProse(translatedOverride, firstLineIndent: false)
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
