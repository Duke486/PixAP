import Combine
import PixAPCore
import SwiftUI
import UIKit

private func novelEditorialL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

private func novelEditorialL10nFormat(_ key: String, fallback: String, _ args: CVarArg...) -> String {
    String(format: novelEditorialL10n(key, fallback: fallback), arguments: args)
}

// MARK: - Novel Book Detail Editorial Surface (iPhone / iPad Portrait / iPad Landscape Two-Column)

struct NovelBookDetailSurfaceView<TagsContent: View, SeriesNavContent: View>: View {
    @Environment(\.colorScheme) private var colorScheme

    let novel: PixivNovel
    var allowAI: Bool = false
    let displayTitle: String
    let originalTitleIfDifferent: String?
    let displaySeriesTitle: String?
    let seriesId: Int?
    let displayCaption: String
    let hasProgress: Bool
    let chapters: [NovelChapterAnchor]
    let displayChapterTitle: (NovelChapterAnchor) -> String
    let onStartReading: () -> Void
    let onJumpChapter: (NovelChapterAnchor) -> Void
    let onOpenAuthor: () -> Void
    let onOpenSeries: (Int) -> Void
    let onOpenComments: () -> Void
    var onOverviewScrollTopChanged: ((Bool) -> Void)? = nil
    @ViewBuilder let tagsContent: () -> TagsContent
    @ViewBuilder let seriesNavContent: () -> SeriesNavContent

    @State private var coverTint: Color = Color.accentColor
    @State private var coverTintToken: UInt64 = 0
    @State private var isLandscapeSplit: Bool = false

    var body: some View {
        let maskMode = NovelContentFilter.coverMaskMode(for: novel, allowAI: allowAI)
        Group {
            if isLandscapeSplit {
                landscapeSplitBody(coverMaskMode: maskMode)
            } else {
                portraitBody(coverMaskMode: maskMode)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { proxy in
            UIDevice.current.isPadOrMac
                && proxy.size.width >= 820
                && proxy.size.width > proxy.size.height
        } action: { newValue in
            if isLandscapeSplit != newValue {
                isLandscapeSplit = newValue
            }
        }
        .onAppear {
            onOverviewScrollTopChanged?(true)
            resetCoverTint(maskMode: maskMode)
        }
        .onChange(of: novel.id) { _, _ in resetCoverTint(maskMode: NovelContentFilter.coverMaskMode(for: novel, allowAI: allowAI)) }
        .onChange(of: maskMode) { _, nextMask in resetCoverTint(maskMode: nextMask) }
        .onDisappear { coverTintToken &+= 1 }
    }

    private func resetCoverTint(maskMode: String) {
        coverTintToken &+= 1
        if maskMode == "replace" {
            coverTint = Color.accentColor
        } else if let cached = NovelCoverColorCache.shared.cachedColor(for: novel.imageUrls.medium) {
            coverTint = cached
        } else {
            coverTint = Color.accentColor
        }
    }

    // MARK: iPhone & iPad Portrait (Scroll-bound centered cover halo)

    private func portraitBody(coverMaskMode: String) -> some View {
        let isPad = UIDevice.current.isPadOrMac
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Color.clear.frame(height: 54)

                // Hero block inside ScrollView so ambient cover light scrolls naturally with the cover.
                VStack(spacing: 14) {
                    NovelCoverBookView(
                        source: novel.imageUrls.medium,
                        coverMaskMode: coverMaskMode,
                        seed: novel.id,
                        width: isPad ? 152 : 140,
                        height: isPad ? 214 : 198,
                        cornerRadius: 15,
                        isR18: novel.isR18,
                        isAI: novel.isAI,
                        showBadges: true,
                        showShadow: true,
                        onImageLoaded: coverMaskMode == "replace" ? nil : handleCoverLoaded
                    )
                    .background {
                        NovelCoverAmbientHaloView(
                            tint: coverTint,
                            center: .center,
                            endRadius: 175
                        )
                        .frame(width: 380, height: 360)
                    }

                    if let sid = seriesId, let stitle = displaySeriesTitle, !stitle.isEmpty {
                        seriesPillButton(seriesId: sid, title: stitle)
                    }

                    VStack(spacing: 5) {
                        Text(displayTitle)
                            .font(.system(size: isPad ? 23 : 21, weight: .bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)

                        if let orig = originalTitleIfDifferent {
                            Text(orig)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.horizontal, 8)

                    authorAndDateRow(centered: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                statsRibbon
                primaryActionBar
                detailEditorialSections
                Color.clear.frame(height: 24)
            }
            .padding(.horizontal, isPad ? 28 : 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            (geo.contentOffset.y + geo.contentInsets.top) <= 4
        } action: { _, atTop in
            onOverviewScrollTopChanged?(atTop)
        }
    }

    // MARK: iPad / Mac Landscape Constrained Two-Column Stage (maxWidth: 820)

    private func landscapeSplitBody(coverMaskMode: String) -> some View {
        HStack(alignment: .top, spacing: 26) {
            // Left sticky showcase column with cover-anchored ambient light
            VStack(spacing: 16) {
                Color.clear.frame(height: 56)

                NovelCoverBookView(
                    source: novel.imageUrls.medium,
                    coverMaskMode: coverMaskMode,
                    seed: novel.id,
                    width: 162,
                    height: 228,
                    cornerRadius: 16,
                    isR18: novel.isR18,
                    isAI: novel.isAI,
                    showBadges: true,
                    showShadow: true,
                    onImageLoaded: coverMaskMode == "replace" ? nil : handleCoverLoaded
                )
                .padding(.vertical, 12)
                .background {
                    NovelCoverAmbientHaloView(
                        tint: coverTint,
                        center: .center,
                        endRadius: 160
                    )
                    .frame(width: 340, height: 340)
                }

                statsRibbon
                primaryActionBar
                Spacer(minLength: 12)
            }
            .frame(width: 286)

            // Right editorial scroll column
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 58)

                    if let sid = seriesId, let stitle = displaySeriesTitle, !stitle.isEmpty {
                        seriesPillButton(seriesId: sid, title: stitle)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(displayTitle)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)

                        if let orig = originalTitleIfDifferent {
                            Text(orig)
                                .font(.system(size: 13.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    authorAndDateRow(centered: false)
                    detailEditorialSections
                    Color.clear.frame(height: 28)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) <= 4
            } action: { _, atTop in
                onOverviewScrollTopChanged?(atTop)
            }
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 820)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Shared Detail Subviews

    private func handleCoverLoaded(_ img: UIImage) {
        let expectedKey = novel.imageUrls.medium
        let expectedToken = coverTintToken
        NovelCoverColorCache.shared.extractAndCache(from: img, key: expectedKey) { color in
            guard self.coverTintToken == expectedToken else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                coverTint = color
            }
        }
    }

    private func seriesPillButton(seriesId: Int, title: String) -> some View {
        Button {
            onOpenSeries(seriesId)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "books.vertical")
                    .font(.system(size: 11.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(0.65)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func authorAndDateRow(centered: Bool) -> some View {
        HStack(spacing: 8) {
            Button(action: onOpenAuthor) {
                HStack(spacing: 7) {
                    NovelAsyncImageView(source: novel.user.profileImageUrls.medium, contentMode: .fill)
                        .frame(width: 24, height: 24)
                        .clipShape(Circle())
                        .profileZoomSource(userId: novel.user.id)
                    Text(novel.user.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)

            if !novel.createDate.isEmpty {
                Text("·")
                    .foregroundStyle(.tertiary)
                Text(String(novel.createDate.prefix(10)))
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: centered ? .infinity : nil, alignment: centered ? .center : .leading)
    }

    private var statsRibbon: some View {
        let isDark = colorScheme == .dark
        let readMin = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 0) {
            statCell(
                value: NovelTextMetadataHelper.formattedCount(novel.textLength),
                label: novelEditorialL10n("novel_stats_words", fallback: "字数")
            )
            statDivider
            statCell(
                value: novelEditorialL10nFormat("novel_read_minutes_format", fallback: "%d 分钟", readMin),
                label: novelEditorialL10n("novel_stats_read_time", fallback: "预计时长")
            )
            statDivider
            statCell(
                value: NovelTextMetadataHelper.formattedCount(novel.totalBookmarks),
                label: novelEditorialL10n("novel_stats_bookmarks", fallback: "收藏")
            )
            statDivider
            statCell(
                value: NovelTextMetadataHelper.formattedCount(novel.totalView),
                label: novelEditorialL10n("novel_stats_views", fallback: "浏览")
            )
        }
        .padding(.vertical, 11)
        .background(Color.pixapCardBackground, in: shape)
        .overlay(
            shape.strokeBorder(
                isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055),
                lineWidth: 0.5
            )
        )
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 0.5, height: 24)
    }

    // 用户决策：详情页主按钮与评论按钮严格单行，禁止折行。
    private var primaryActionBar: some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 10) {
            Button(action: onStartReading) {
                HStack(spacing: 7) {
                    Image(systemName: "book.fill")
                        .font(.system(size: 14.5, weight: .semibold))
                    Text(
                        novelEditorialL10n(
                            hasProgress ? "novel_continue_reading" : "novel_start_reading",
                            fallback: hasProgress ? "继续阅读" : "开始阅读"
                        )
                    )
                    .font(.system(size: 15.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Color.accentColor, in: Capsule())
                .shadow(color: Color.accentColor.opacity(0.28), radius: 8, x: 0, y: 3)
            }
            .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.98))

            Button(action: onOpenComments) {
                HStack(spacing: 5) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(novel.totalComments)")
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                        .lineLimit(1)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(Color.pixapCardBackground, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
                        lineWidth: 0.5
                    )
                )
            }
            .buttonStyle(PixAPCardPressButtonStyle(pressedScale: 0.97))
        }
    }

    @ViewBuilder
    private var detailEditorialSections: some View {
        let isDark = colorScheme == .dark
        let cardShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        if !displayCaption.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(novelEditorialL10n("novel_synopsis_title", fallback: "简介"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(displayCaption)
                    .font(.system(size: 14.5))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(Color.pixapCardBackground, in: cardShape)
            .overlay(
                cardShape.strokeBorder(
                    isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                    lineWidth: 0.5
                )
            )
        }

        if !novel.tags.isEmpty || novel.isAI {
            tagsContent()
        }

        if !chapters.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(novelEditorialL10n("novel_chapter_toc_title", fallback: "章节目录"), systemImage: "list.bullet")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(novelEditorialL10nFormat("novel_chapters_count_format", fallback: "共 %d 章", chapters.count))
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 0) {
                    ForEach(Array(chapters.prefix(8).enumerated()), id: \.element.id) { idx, chapter in
                        Button {
                            onJumpChapter(chapter)
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 24, alignment: .leading)
                                Text(displayChapterTitle(chapter))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 10.5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if idx < min(chapters.count, 8) - 1 {
                            Divider().padding(.leading, 34)
                        }
                    }
                }
            }
            .padding(16)
            .background(Color.pixapCardBackground, in: cardShape)
            .overlay(
                cardShape.strokeBorder(
                    isDark ? Color.white.opacity(0.075) : Color.black.opacity(0.055),
                    lineWidth: 0.5
                )
            )
        }

        seriesNavContent()
    }
}

// MARK: - Translated Prev / Next Episode Navigation Card

struct NovelSeriesNavCardView: View {
    let nav: PixivNovelSeriesNavigation
    let showTranslation: Bool
    let cardSurfaceColor: Color
    let onOpenNovel: (Int) -> Void

    @State private var translatedPrevTitle: String?
    @State private var translatedNextTitle: String?
    @State private var handles: [TranslationHandle] = []
    @State private var requestToken: UInt64 = 0

    var body: some View {
        let useTr = showTranslation && TranslationService.shared.isFeatureAvailable
        HStack(spacing: 12) {
            if let prev = nav.prevNovel {
                let fallback = novelEditorialL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", prev.contentOrder)
                episodeCardButton(
                    label: (useTr ? translatedPrevTitle : nil) ?? prev.title ?? fallback,
                    isNext: false,
                    viewable: prev.viewable
                ) { onOpenNovel(prev.id) }
            }
            if let next = nav.nextNovel {
                let fallback = novelEditorialL10nFormat("novel_episode_order_format", fallback: "第 %@ 话", next.contentOrder)
                episodeCardButton(
                    label: (useTr ? translatedNextTitle : nil) ?? next.title ?? fallback,
                    isNext: true,
                    viewable: next.viewable
                ) { onOpenNovel(next.id) }
            }
        }
        .padding(.top, 8)
        .onAppear { translateTitles() }
        .onChange(of: "\(nav.prevNovel?.id ?? 0)_\(nav.nextNovel?.id ?? 0)") { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            for h in handles { h.cancel() }
            handles.removeAll()
        }
    }

    private func resetAndTranslate() {
        translatedPrevTitle = nil
        translatedNextTitle = nil
        translateTitles()
    }

    private func episodeCardButton(label: String, isNext: Bool, viewable: Bool, action: @escaping () -> Void) -> some View {
        Button { if viewable { action() } } label: {
            VStack(alignment: isNext ? .trailing : .leading, spacing: 4) {
                HStack(spacing: 4) {
                    if !isNext { Image(systemName: "chevron.left") }
                    Text(novelEditorialL10n(isNext ? "novel_next_episode" : "novel_previous_episode", fallback: isNext ? "下一话" : "上一话"))
                    if isNext { Image(systemName: "chevron.right") }
                }
                .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Text(label)
                    .font(.system(size: 13.5, weight: .medium)).foregroundStyle(.primary)
                    .lineLimit(2).multilineTextAlignment(isNext ? .trailing : .leading)
            }
            .frame(maxWidth: .infinity, alignment: isNext ? .trailing : .leading)
            .padding(12)
            .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!viewable)
        .opacity(viewable ? 1 : 0.45)
    }

    private func translateTitles() {
        requestToken &+= 1
        let expected = requestToken
        for h in handles { h.cancel() }
        handles.removeAll()
        guard TranslationService.shared.canTranslate else { return }

        if let rawPrev = nav.prevNovel?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !rawPrev.isEmpty {
            let h = TranslationService.shared.translate(text: rawPrev, priority: .normal, context: .none, debounceMs: 25) { res in
                guard self.requestToken == expected else { return }
                if case .translated(let out, _) = res, out != rawPrev {
                    translatedPrevTitle = out
                }
            }
            handles.append(h)
        }
        if let rawNext = nav.nextNovel?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNext.isEmpty {
            let h = TranslationService.shared.translate(text: rawNext, priority: .normal, context: .none, debounceMs: 25) { res in
                guard self.requestToken == expected else { return }
                if case .translated(let out, _) = res, out != rawNext {
                    translatedNextTitle = out
                }
            }
            handles.append(h)
        }
    }
}

struct NovelTOCEpisodeRowView: View {
    let indexOneBased: Int
    let episode: PixivNovel
    let isCurrent: Bool
    let showTranslation: Bool

    @State private var translatedTitle: String?
    @State private var handle: TranslationHandle?
    @State private var requestToken: UInt64 = 0

    var body: some View {
        let useTr = showTranslation && TranslationService.shared.isFeatureAvailable
        let displayTitle = (useTr ? translatedTitle : nil) ?? episode.title
        HStack(spacing: 10) {
            Text("\(indexOneBased)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
                .frame(width: 26, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(2)
                Text(novelEditorialL10nFormat("novel_word_count_format", fallback: "%d 字", episode.textLength))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isCurrent {
                Text(novelEditorialL10n("novel_toc_current_badge", fallback: "当前"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
        }
        .onAppear { translateIfNeeded() }
        .onChange(of: episode.id) { _, _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in resetAndTranslate() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in resetAndTranslate() }
        .onDisappear {
            requestToken &+= 1
            handle?.cancel()
            handle = nil
        }
    }

    private func resetAndTranslate() {
        translatedTitle = nil
        translateIfNeeded()
    }

    private func translateIfNeeded() {
        requestToken &+= 1
        let expected = requestToken
        handle?.cancel()
        handle = nil
        guard showTranslation, TranslationService.shared.canTranslate else { return }
        let raw = episode.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        handle = TranslationService.shared.translate(text: raw, priority: .normal, context: .none, debounceMs: 25) { res in
            guard self.requestToken == expected else { return }
            if case .translated(let out, _) = res, out != raw {
                translatedTitle = out
            }
        }
    }
}

/// Bridges `UIViewController.viewWillAppear` into SwiftUI `NovelSeriesRootView` so returning from
/// `NovelReaderViewController` reliably refreshes the "继续阅读" target even when `novels.count` is unchanged.
@MainActor
final class NovelSeriesRefreshCoordinator: ObservableObject {
    @Published var appearTick: UInt64 = 0

    func notifyAppear() {
        appearTick &+= 1
    }
}

// MARK: - Novel Series Detail Controller

final class NovelSeriesViewController: UIViewController {
    private let seriesId: Int
    private let allowAI: Bool
    private let refreshCoordinator = NovelSeriesRefreshCoordinator()
    var isScrolledToTopForZoomDismiss = true

    init(seriesId: Int, allowAI: Bool = false) {
        self.seriesId = seriesId
        self.allowAI = allowAI
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: navigationController?.preferredTransition == nil)

        let root = NovelSeriesRootView(
            seriesId: seriesId,
            allowAI: allowAI,
            refreshCoordinator: refreshCoordinator,
            onBack: { [weak self] in
                guard let self else { return }
                if let nav = self.navigationController, nav.viewControllers.count > 1 {
                    nav.popViewController(animated: true)
                } else {
                    (self.navigationController ?? self).dismiss(animated: true)
                }
            },
            onOpenAuthor: { [weak self] uid in
                guard let self else { return }
                PixAPProfileZoomPresenter.present(UserProfileViewController(userId: uid, entrySourceMode: .novel), userId: uid, from: self)
            },
            onOpenNovel: { [weak self] novel, startInReader in
                guard let self else { return }
                PixAPNovelZoomPresenter.present(
                    novelId: novel.id,
                    preloadedNovel: novel,
                    startInReader: startInReader,
                    allowAI: self.allowAI,
                    from: self,
                    preferNavigationPush: self.navigationController != nil
                )
            },
            onShare: { [weak self] title in
                guard let self else { return }
                let link = "https://www.pixiv.net/novel/series/\(self.seriesId)"
                let av = UIActivityViewController(activityItems: ["\(title)\n\(link)"], applicationActivities: nil)
                if let pop = av.popoverPresentationController {
                    pop.sourceView = self.view
                    pop.sourceRect = CGRect(x: self.view.bounds.midX, y: 72, width: 1, height: 1)
                }
                self.present(av, animated: true)
            },
            onScrollTopChanged: { [weak self] atTop in
                self?.isScrolledToTopForZoomDismiss = atTop
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack(allowModalRootEdgeDismiss: navigationController?.preferredTransition == nil)
        refreshCoordinator.notifyAppear()
    }
}
