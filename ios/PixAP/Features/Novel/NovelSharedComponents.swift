import CoreText
import PixAPCore
import SwiftUI
import UIKit

func novelSharedL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

func novelSharedL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelSharedL10n(key, fallback: fallback), arguments: args)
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
        let rt = PixAPRuntime.shared
        let muteStore = rt.muteStore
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

    /// Discovery-feed novel filter: applies standard `shouldDisplay` PLUS local Smart Junk filtering
    /// & statistics recording (never invoked inside Novel Reader, Series TOC, or Profile views).
    static func filterDiscoveryNovels(_ novels: [PixivNovel], allowAI: Bool = false) -> [PixivNovel] {
        let rt = PixAPRuntime.shared
        let filterJunk = rt.settings.filterJunkContentEnabled
        let transSnap = filterJunk ? TranslationSnapshotBridge.current : nil
        let aiActive = filterJunk && (transSnap.map { rt.settings.isAIFilterEngineEffectivelyEnabled(translationSnapshot: $0) } ?? false)
        return novels.filter { novel in
            guard shouldDisplay(novel, allowAI: allowAI) else { return false }
            if filterJunk {
                let canRemote: Bool
                if aiActive, let transSnap {
                    switch transSnap.routeDecision(isSensitive: novel.isR18) {
                    case .usePrimary, .useSecondary: canRemote = true
                    case .blockedByPolicy, .secondaryNotConfigured: canRemote = false
                    }
                } else {
                    canRemote = false
                }
                let eval = JunkContentScorer.evaluate(
                    novel: novel,
                    aiEngineEnabled: aiActive,
                    canUseRemoteAI: canRemote
                )
                if eval.disposition == .blockLocal {
                    SmartFilterStatsStore.shared.record(reviewed: 1, junkBlocked: 1)
                    SmartFilterStatsStore.shared.recordBlockedWork(
                        kind: .novel,
                        id: novel.id,
                        title: novel.title,
                        caption: novel.caption,
                        category: .junk
                    )
                    return false
                }
                if eval.disposition == .allow {
                    SmartFilterStatsStore.shared.record(reviewed: 1)
                }
            }
            return true
        }
    }
}

// MARK: - Novel List Card Row

struct NovelCardRowView: View {
    let novel: PixivNovel
    var allowAI: Bool = false
    var isLargeCover: Bool = false
    var zoomSourceGroup: String = "default"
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
    @State private var hasTriggeredForNovelID: Int?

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
            isLargeCover: isLargeCover,
            zoomSourceGroup: zoomSourceGroup,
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
        .onAppear {
            if hasTriggeredForNovelID != novel.id {
                triggerTranslations()
            }
        }
        .onChange(of: novel.id) { _, _ in resetAndRetranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndRetranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndRetranslate() }
        .onDisappear {
            cancelAllTranslations()
        }
    }

    private func resetAndRetranslate() {
        hasTriggeredForNovelID = nil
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
        hasTriggeredForNovelID = novel.id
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

    /// Routes a novel URL directly to the native Novel Reader or Series view, or switches to 3.0 Home → 小说.
    func present(from presenter: UIViewController, initialNovelURL: String? = nil, bypassContentFilter: Bool = false) {
        if let urlStr = initialNovelURL, !urlStr.isEmpty {
            if let seriesId = extractInt(from: urlStr, pattern: #"/novel/series/(\d+)"#) {
                presentSeries(seriesId: seriesId, from: presenter)
                return
            }
            if let novelId = extractInt(from: urlStr, pattern: #"(?:/novel/show\.php\?[^#]*\bid=|/novels/)(\d+)"#) {
                presentReader(
                    novelId: novelId,
                    preloadedNovel: nil,
                    from: presenter,
                    bypassContentFilter: bypassContentFilter
                )
                return
            }
        }
        PixAPNavigationBus.navigate(.novel(url: nil))
    }

    func presentReader(
        novelId: Int,
        preloadedNovel: PixivNovel?,
        from presenter: UIViewController,
        bypassContentFilter: Bool = false
    ) {
        PixAPNovelZoomPresenter.present(
            novelId: novelId,
            preloadedNovel: preloadedNovel,
            bypassContentFilter: bypassContentFilter,
            from: presenter,
            preferNavigationPush: presenter.navigationController != nil
        )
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
