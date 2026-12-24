import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS 26 Editorial Novel Detail Page (iPad Landscape Two-Column Fidelity)

/// Two-column editorial novel overview page displayed before entering `MacNovelReaderView`:
/// - Left sticky showcase column (`280pt`): large cover (`172 × 242`) with ambient glow & content
///   filter mask, series pill, primary `开始阅读 / 继续阅读` CTA with progress badge, and action row.
/// - Right scrollable editorial column: title (+ AI translation), author card with follow menu,
///   stats ribbon, HTML-cleaned synopsis with AI toggle, wrapping tags, chapter/series outline
///   preview, and inline `MacNovelCommentsSection`.
// 用户决策：小说入口先展示双栏编辑风详情概览页（居中 maxWidth: 960，深色模式纯黑 #000000），点击「开始阅读 / 继续阅读」或章节条目后进入阅读器。
struct MacNovelDetailView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared

    let novelId: Int
    let initialTitle: String?
    let isStandaloneWindow: Bool

    @State private var novel: PixivNovel?; @State private var chapters: [MacNovelChapterItem] = []
    @State private var seriesEpisodes: [PixivNovel] = []; @State private var totalBlocksCount = 1
    @State private var savedProgressRatio: Double?; @State private var isLoading = true; @State private var errorMessage: String?
    @State private var isBookmarked = false; @State private var isUpdatingBookmark = false
    @State private var isFollowed = false; @State private var isUpdatingFollow = false
    @State private var translatedTitle: String?; @State private var translatedSynopsis: String?
    @State private var showSynopsisTranslation = false; @State private var isTranslatingSynopsis = false
    @State private var titleHandle: TranslationHandle?; @State private var synopsisHandle: TranslationHandle?

    init(novelId: Int, initialTitle: String? = nil, isStandaloneWindow: Bool = false) {
        self.novelId = novelId
        self.initialTitle = initialTitle
        self.isStandaloneWindow = isStandaloneWindow
    }

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }
    private var subtleBorder: Color { colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07) }

    private var canTranslate: Bool {
        _ = (translationSettings.isEnabled, translationSettings.hasAPIKey, translationSettings.isDemoMode)
        return TranslationService.shared.canTranslate
    }

    private var resolvedTitle: String {
        if let title = novel?.title, !title.isEmpty { return title }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "Novel #\(novelId)"
    }

    private var cleanSynopsis: String {
        guard let raw = novel?.caption, !raw.isEmpty else { return "" }
        return SimpleHTMLParser.parse(raw).multilineText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var coverURL: String {
        guard let urls = novel?.imageUrls else { return "" }
        if !urls.large.isEmpty { return urls.large }
        if !urls.medium.isEmpty { return urls.medium }
        return urls.squareMedium
    }

    private var coverFilterDecision: ContentFilterDecision {
        guard let novel else { return .show }
        let raw = MacHomeNovelFilter.contentFilterDecision(for: novel, allowAI: true, runtime: appState.runtime)
        return raw == .hide ? .replace : raw
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            if isLoading && novel == nil {
                VStack(spacing: MacLayoutTokens.detailStatusSpacing) {
                    ProgressView().controlSize(.large)
                    Text(resolvedTitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            } else if let errorMessage, novel == nil {
                VStack(spacing: MacLayoutTokens.detailStatusSpacing) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: MacLayoutTokens.detailStatusErrorIconSize, weight: .medium)).foregroundStyle(.secondary)
                    Text(errorMessage).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: MacLayoutTokens.detailStatusMessageMaxWidth)
                    Button(l10n("retry", fallback: "重试")) { Task { await loadDetail() } }.buttonStyle(.glass)
                }
                .padding(MacLayoutTokens.detailStatusErrorPadding)
            } else if let novel {
                editorialSplitLayout(novel)
            }
        }
        .navigationTitle(resolvedTitle)
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(novelId)") { await loadDetail() }
        .onAppear { refreshSavedProgress() }
        .onChange(of: appState.refreshRevision) { _, _ in Task { await loadDetail() } }
        .onDisappear { cancelTranslationHandles() }
    }

    // MARK: - Centered Two-Column Editorial Stage (maxWidth: 960)

    private func editorialSplitLayout(_ novel: PixivNovel) -> some View {
        HStack(alignment: .top, spacing: 32) {
            leftShowcaseColumn(novel).frame(width: 280)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    titleBlock(novel)
                    authorCard(novel)
                    statsRibbon(novel)
                    if !cleanSynopsis.isEmpty { synopsisCard }
                    if !novel.tags.isEmpty { tagsSection(novel) }
                    if !chapters.isEmpty {
                        chapterOutlineCard(novel)
                    } else if seriesEpisodes.count > 1 {
                        seriesEpisodesCard(novel)
                    }
                    commentsCard(novel)
                }
                .padding(.top, 24).padding(.bottom, 36).padding(.trailing, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 960, maxHeight: .infinity)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Left Sticky Showcase Column (280pt)

    private func leftShowcaseColumn(_ novel: PixivNovel) -> some View {
        VStack(spacing: 16) {
            coverShowcase(novel)
            if novel.series.hasValidSeries, let sid = novel.series.id, let title = novel.series.title, !title.isEmpty {
                seriesPillButton(seriesId: sid, title: title, novel: novel)
            }
            primaryReadButton
            actionRow(novel)
            Spacer(minLength: 16)
        }
        .padding(.top, 26)
    }

    private func coverShowcase(_ novel: PixivNovel) -> some View {
        ZStack {
            RadialGradient(
                colors: [Color.accentColor.opacity(colorScheme == .dark ? 0.28 : 0.16), Color.accentColor.opacity(0.04), .clear],
                center: .center, startRadius: 24, endRadius: 155
            )
            .frame(width: 280, height: 280).allowsHitTesting(false)

            ZStack(alignment: .topTrailing) {
                Group {
                    if coverFilterDecision == .replace {
                        Color.clear
                    } else {
                        MacAsyncImageView(urlString: coverURL, maxPixelSize: 520, contentMode: .fill)
                    }
                }
                .frame(width: 172, height: 242)
                .clipped()
                .macContentFilterOverlay(decision: coverFilterDecision, seed: novel.id)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.35), lineWidth: 0.75))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.55 : 0.20), radius: 18, y: 8)

                if novel.isAI {
                    Text("AI").font(.system(size: 10.5, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule()).environment(\.colorScheme, .dark).padding(10)
                }
            }
        }
        .frame(height: 258)
    }

    private func seriesPillButton(seriesId: Int, title: String, novel: PixivNovel) -> some View {
        let context = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)
        return Button {
            navigate(.novelSeries(id: seriesId, title: title)) { appState.openNovelSeries(id: seriesId, title: title) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "books.vertical").font(.system(size: 11.5, weight: .semibold))
                MacTranslatedText(title, priority: .high, context: context)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var primaryReadButton: some View {
        let hasProgress = (savedProgressRatio ?? 0) > 0
        let pct = Int(((savedProgressRatio ?? 0) * 100).rounded())
        return Button(action: openReader) {
            HStack(spacing: 8) {
                Image(systemName: "book.fill").font(.system(size: 14, weight: .semibold))
                Text(hasProgress ? l10n("novel_continue_reading", fallback: "继续阅读") : l10n("novel_start_reading", fallback: "开始阅读"))
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                if hasProgress {
                    Text("\(min(max(pct, 1), 100))%")
                        .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.white.opacity(0.22), in: Capsule())
                }
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 44)
            .background(Color.accentColor, in: Capsule())
            .shadow(color: Color.accentColor.opacity(0.32), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
    }

    private func actionRow(_ novel: PixivNovel) -> some View {
        HStack(spacing: 10) {
            Button { toggleBookmark(forcePrivate: nil) } label: {
                actionIconTile(symbol: isBookmarked ? "heart.fill" : "heart", tint: isBookmarked ? .pink : .primary)
            }
            .buttonStyle(.plain).disabled(isUpdatingBookmark).help(l10n("bookmark", fallback: "收藏"))
            .contextMenu {
                Button { toggleBookmark(forcePrivate: true) } label: { Label(l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart") }
                if isBookmarked {
                    Button(role: .destructive) { toggleBookmark(forcePrivate: nil) } label: { Label(l10n("unbookmark", fallback: "取消收藏"), systemImage: "heart.slash") }
                }
            }
            Button { appState.copyNovelLink(novel) } label: { actionIconTile(symbol: "link", tint: .primary) }
                .buttonStyle(.plain).help(l10n("copy_link", fallback: "复制链接"))
            if !isStandaloneWindow {
                Button { appState.pendingNovelRequest = MacNovelWindowRequest(novelId: novel.id, title: resolvedTitle) } label: {
                    actionIconTile(symbol: "macwindow.badge.plus", tint: .primary)
                }.buttonStyle(.plain).help(l10n("mac_open_in_new_window", fallback: "在新窗口中打开"))
            }
            Button {
                if let url = URL(string: "https://www.pixiv.net/novel/show.php?id=\(novel.id)") { NSWorkspace.shared.open(url) }
            } label: { actionIconTile(symbol: "safari", tint: .primary) }
                .buttonStyle(.plain).help(l10n("open_in_browser", fallback: "在浏览器中打开"))
        }
    }

    private func actionIconTile(symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    // MARK: - Right Editorial Sections

    private func titleBlock(_ novel: PixivNovel) -> some View {
        let primaryTitle = (canTranslate ? translatedTitle : nil) ?? resolvedTitle
        let showOriginal = canTranslate && translatedTitle != nil && translatedTitle != novel.title
        return VStack(alignment: .leading, spacing: 6) {
            Text(primaryTitle).font(.system(size: 24, weight: .bold)).foregroundStyle(.primary).textSelection(.enabled)
            if showOriginal {
                Text(novel.title).font(.system(size: 13.5)).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    private func authorCard(_ novel: PixivNovel) -> some View {
        HStack(spacing: 12) {
            Button {
                guard novel.user.id > 0 else { return }
                navigate(.artist(userId: novel.user.id, name: novel.user.name)) {
                    appState.openArtist(userId: novel.user.id, name: novel.user.name)
                }
            } label: {
                HStack(spacing: 11) {
                    MacAsyncImageView(urlString: novel.user.profileImageUrls.medium, maxPixelSize: 160, contentMode: .fill)
                        .frame(width: 44, height: 44).clipShape(Circle())
                        .overlay(Circle().strokeBorder(subtleBorder, lineWidth: 0.75))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(novel.user.name.isEmpty ? "#\(novel.user.id)" : novel.user.name)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                        if !novel.user.account.isEmpty {
                            Text("@\(novel.user.account)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                Button { setFollow(followed: !isFollowed, restrict: "public") } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFollowed ? "checkmark" : "plus").font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                        Text(isFollowed ? l10n("following", fallback: "已关注") : l10n("follow", fallback: "关注"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(isFollowed ? Color.primary : Color.white)
                    .padding(.leading, MacLayoutTokens.followHorizontalPadding).padding(.trailing, MacLayoutTokens.followSplitTrailingPadding).padding(.vertical, MacLayoutTokens.followVerticalPadding)
                }
                .buttonStyle(.plain).disabled(isUpdatingFollow)

                Divider().frame(height: MacLayoutTokens.followSplitDividerHeight).overlay(isFollowed ? Color.primary.opacity(0.18) : Color.white.opacity(0.32))

                Menu {
                    Button { setFollow(followed: true, restrict: "public") } label: {
                        Label(l10n("public_follow", fallback: "公开关注"), systemImage: "person.badge.plus")
                    }
                    Button { setFollow(followed: true, restrict: "private") } label: {
                        Label(l10n("private_follow", fallback: "悄悄关注"), systemImage: "eye.slash")
                    }
                    if isFollowed {
                        Divider()
                        Button(role: .destructive) { setFollow(followed: false, restrict: "public") } label: {
                            Label(l10n("unfollow", fallback: "取消关注"), systemImage: "person.badge.minus")
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: MacLayoutTokens.followSplitChevronIconSize, weight: .bold))
                        .foregroundStyle(isFollowed ? Color.primary : Color.white)
                        .padding(.horizontal, MacLayoutTokens.followSplitChevronHorizontalPadding).padding(.vertical, MacLayoutTokens.followVerticalPadding)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(isUpdatingFollow)
            }
            .background(isFollowed ? Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08) : Color.accentColor, in: Capsule())
        }
        .padding(12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func statsRibbon(_ novel: PixivNovel) -> some View {
        let mins = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        let dateStr = novel.createDate.count >= 10 ? String(novel.createDate.prefix(10)) : "—"
        return HStack(spacing: 0) {
            statCell(value: NovelTextMetadataHelper.formattedCount(novel.textLength), label: l10n("novel_stats_words", fallback: "字数"))
            statDivider
            statCell(value: String(format: l10n("novel_read_minutes_format", fallback: "%d 分钟"), mins), label: l10n("novel_stats_read_time", fallback: "预计时长"))
            statDivider
            statCell(value: NovelTextMetadataHelper.formattedCount(novel.totalBookmarks), label: l10n("novel_stats_bookmarks", fallback: "收藏"))
            statDivider
            statCell(value: NovelTextMetadataHelper.formattedCount(novel.totalView), label: l10n("novel_stats_views", fallback: "浏览"))
            statDivider
            statCell(value: dateStr, label: l10n("publish_date", fallback: "发布日期"))
        }
        .padding(.vertical, 12)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func statCell(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 13.5, weight: .semibold).monospacedDigit()).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 4)
    }

    private var statDivider: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 0.5, height: 24)
    }

    private func editorialCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content().padding(16)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private var synopsisCard: some View {
        let displayedText = (showSynopsisTranslation ? translatedSynopsis : nil) ?? cleanSynopsis
        return editorialCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n("novel_synopsis_title", fallback: "简介")).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    if canTranslate {
                        Button(action: toggleSynopsisTranslation) {
                            HStack(spacing: 4) {
                                if isTranslatingSynopsis { ProgressView().controlSize(.mini) } else { Image(systemName: "translate").font(.caption) }
                                Text(showSynopsisTranslation ? l10n("show_original", fallback: "查看原文") : l10n("translate", fallback: "翻译")).font(.caption.weight(.medium))
                            }
                            .foregroundStyle(showSynopsisTranslation ? Color.accentColor : .secondary)
                        }.buttonStyle(.plain).disabled(isTranslatingSynopsis)
                    }
                }
                Text(displayedText).font(.system(size: 14)).foregroundStyle(.primary.opacity(0.9)).lineSpacing(5)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func tagsSection(_ novel: PixivNovel) -> some View {
        let tagContext = TranslationContext(artworkTitle: novel.title, knownTags: [], isR18: novel.isR18)
        return MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
            ForEach(Array(novel.tags.enumerated()), id: \.offset) { _, tag in
                let pixivTranslated = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    appState.searchQuery = tag.name; appState.selectedSection = .search; appState.submitSearch()
                } label: {
                    HStack(spacing: 4) {
                        if let tr = pixivTranslated, !tr.isEmpty {
                            Text("#\(tag.name)").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor)
                            if tr.caseInsensitiveCompare(tag.name) != .orderedSame {
                                Text(tr).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            MacTranslatedText(tag.name, prefix: "#", priority: .high, context: tagContext)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .lineLimit(1).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(cardSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(subtleBorder, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .help("#\(tag.name)")
            }
        }
    }

    private func chapterOutlineCard(_ novel: PixivNovel) -> some View {
        let preview = Array(chapters.prefix(10))
        let context = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)
        return editorialCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(l10n("novel_chapter_toc_title", fallback: "章节目录"), systemImage: "list.bullet").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(String(format: l10n("novel_chapters_count_format", fallback: "共 %d 章"), chapters.count)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(Array(preview.enumerated()), id: \.element.id) { idx, chapter in
                        Button { jumpToChapter(chapter) } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", idx + 1)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.tertiary).frame(width: 24, alignment: .leading)
                                MacTranslatedText(chapter.title, priority: .normal, context: context, debounceMs: 30)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }.padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if idx < preview.count - 1 { Divider().padding(.leading, 34) }
                    }
                }
            }
        }
    }

    private func seriesEpisodesCard(_ novel: PixivNovel) -> some View {
        let preview = Array(seriesEpisodes.prefix(8))
        return editorialCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(l10n("novel_series_episodes", fallback: "系列目录"), systemImage: "books.vertical").font(.subheadline.weight(.semibold))
                    Spacer()
                    if let sid = novel.series.id, sid > 0 {
                        Button(l10n("view_all", fallback: "查看全部")) {
                            navigate(.novelSeries(id: sid, title: novel.series.title)) { appState.openNovelSeries(id: sid, title: novel.series.title) }
                        }.font(.caption.weight(.medium)).foregroundStyle(Color.accentColor).buttonStyle(.plain)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(preview.enumerated()), id: \.element.id) { idx, ep in
                        let isCurrent = ep.id == novel.id
                        Button {
                            if isCurrent { openReader() }
                            else { navigate(.novelReader(id: ep.id, title: ep.title)) { appState.openNovelReader(id: ep.id, title: ep.title) } }
                        } label: {
                            HStack(spacing: 10) {
                                Text(String(format: "%02d", idx + 1)).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(isCurrent ? Color.accentColor : .secondary).frame(width: 24, alignment: .leading)
                                Group {
                                    if ep.title.isEmpty {
                                        Text("#\(ep.id)")
                                    } else {
                                        MacTranslatedText(
                                            ep.title,
                                            priority: .normal,
                                            context: TranslationContext(
                                                artworkTitle: ep.title,
                                                knownTags: ep.tags.map(\.name),
                                                isR18: ep.isR18
                                            ),
                                            debounceMs: 30
                                        )
                                    }
                                }
                                .font(.subheadline.weight(isCurrent ? .semibold : .medium))
                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                .lineLimit(1)
                                Spacer()
                                if isCurrent {
                                    Text(l10n("novel_toc_current_badge", fallback: "当前")).font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 7).padding(.vertical, 2).background(Color.accentColor.opacity(0.14), in: Capsule())
                                } else {
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }.padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if idx < preview.count - 1 { Divider().padding(.leading, 34) }
                    }
                }
            }
        }
    }

    private func commentsCard(_ novel: PixivNovel) -> some View {
        editorialCard {
            MacNovelCommentsSection(
                novelId: novel.id, novelTitle: resolvedTitle,
                cardBackground: colorScheme == .dark ? Color.white.opacity(0.05) : Color.primary.opacity(0.04)
            )
        }
    }

    // MARK: - Actions & Data Loading

    private func openReader() {
        navigate(.novelReader(id: novelId, title: resolvedTitle)) { appState.openNovelReader(id: novelId, title: resolvedTitle) }
    }

    private func jumpToChapter(_ chapter: MacNovelChapterItem) {
        let ratio = max(0.01, Double(chapter.blockId) / Double(max(1, totalBlocksCount)))
        MacNovelProgressHelper.saveProgress(novelId: novelId, ratio: ratio, blockId: chapter.blockId, runtime: appState.runtime)
        savedProgressRatio = ratio
        openReader()
    }

    private func navigate(_ destination: MacNavigationDestination, fallback: () -> Void) {
        if let windowNavigator { windowNavigator(destination) } else { fallback() }
    }

    private func refreshSavedProgress() {
        savedProgressRatio = MacNovelProgressHelper.loadProgressRatio(novelId: novelId, runtime: appState.runtime)
    }

    private func loadDetail() async {
        cancelTranslationHandles()
        isLoading = true; errorMessage = nil; translatedTitle = nil; translatedSynopsis = nil; showSynopsisTranslation = false
        refreshSavedProgress()

        let rt = appState.runtime; let targetId = novelId
        do {
            async let detailTask = rt.api.getNovelDetail(id: targetId)
            async let webTask: PixivNovelWebResponse? = try? await rt.api.getNovelWebData(id: targetId)
            let (fetched, webData) = try await (detailTask, webTask)
            guard !Task.isCancelled else { return }

            novel = fetched; isBookmarked = fetched.isBookmarked; isFollowed = fetched.user.isFollowed ?? false; isLoading = false
            if let webData {
                let parsed = MacNovelBlockParser.buildDocument(from: NovelMarkupParser.parseSegments(from: webData))
                chapters = parsed.chapters; totalBlocksCount = max(1, parsed.blocks.count)
            } else { chapters = [] }

            requestTitleTranslationIfNeeded(for: fetched)
            requestSynopsisTranslationIfNeeded(for: fetched)
            if let seriesId = fetched.series.id, seriesId > 0 {
                Task {
                    if let resp = try? await rt.api.getNovelSeries(seriesId: seriesId), !Task.isCancelled { seriesEpisodes = resp.novels }
                }
            } else { seriesEpisodes = [] }
        } catch is CancellationError { return } catch {
            isLoading = false; errorMessage = error.localizedDescription
        }
    }

    private func requestTitleTranslationIfNeeded(for fetched: PixivNovel) {
        guard canTranslate, !fetched.title.isEmpty else { return }
        let rawTitle = fetched.title
        let ctx = TranslationContext(artworkTitle: rawTitle, knownTags: fetched.tags.map(\.name), isR18: fetched.isR18)
        titleHandle = TranslationService.shared.translate(text: rawTitle, priority: .normal, context: ctx, debounceMs: 40) { result in
            if case let .translated(text, _) = result {
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty, cleaned != rawTitle { translatedTitle = cleaned }
            }
        }
    }

    private func requestSynopsisTranslationIfNeeded(for fetched: PixivNovel) {
        let synopsis = NovelTextMetadataHelper.cleanSynopsis(from: fetched.caption)
        guard canTranslate, !synopsis.isEmpty else { return }
        if let syncHit = MacTranslatedText.cachedSync(synopsis) {
            translatedSynopsis = syncHit
            showSynopsisTranslation = true
            return
        }
        isTranslatingSynopsis = true
        let targetId = fetched.id
        let ctx = TranslationContext(artworkTitle: fetched.title, knownTags: fetched.tags.map(\.name), isR18: fetched.isR18)
        synopsisHandle?.cancel()
        synopsisHandle = TranslationService.shared.translateLongText(text: synopsis, context: ctx) { output, _, isFinal in
            guard novel?.id == targetId else { return }
            if isFinal { isTranslatingSynopsis = false }
            let cleaned = OpenAICompatibleClient.sanitizeTranslatedOutput(output, original: synopsis)
            if !cleaned.isEmpty {
                translatedSynopsis = cleaned
                showSynopsisTranslation = true
            }
        }
    }

    private func toggleSynopsisTranslation() {
        if showSynopsisTranslation { showSynopsisTranslation = false; return }
        if translatedSynopsis != nil { showSynopsisTranslation = true; return }
        guard let novel else { return }
        requestSynopsisTranslationIfNeeded(for: novel)
    }

    private func cancelTranslationHandles() {
        titleHandle?.cancel(); titleHandle = nil
        synopsisHandle?.cancel(); synopsisHandle = nil
        isTranslatingSynopsis = false
    }

    private func toggleBookmark(forcePrivate: Bool?) {
        guard let current = novel, !isUpdatingBookmark else { return }
        isUpdatingBookmark = true
        Task { @MainActor in
            defer { isUpdatingBookmark = false }
            var updated = current; updated.isBookmarked = isBookmarked
            let nextState = await appState.toggleNovelBookmark(updated, forcePrivate: forcePrivate)
            isBookmarked = nextState; novel?.isBookmarked = nextState
        }
    }

    private func setFollow(followed: Bool, restrict: String) {
        guard let uid = novel?.user.id, uid > 0, !isUpdatingFollow else { return }
        isUpdatingFollow = true
        let api = appState.runtime.api
        Task { @MainActor in
            defer { isUpdatingFollow = false }
            do {
                if followed {
                    try await api.postFollowUser(userId: uid, restrict: restrict)
                    isFollowed = true; novel?.user.isFollowed = true
                    appState.showToast(restrict == "private" ? l10n("private_followed", fallback: "已悄悄关注") : l10n("followed", fallback: "已关注"))
                } else {
                    try await api.postUnfollowUser(userId: uid)
                    isFollowed = false; novel?.user.isFollowed = false
                    appState.showToast(l10n("unfollowed", fallback: "已取消关注"))
                }
            } catch { appState.showToast(error.localizedDescription, isError: true) }
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
