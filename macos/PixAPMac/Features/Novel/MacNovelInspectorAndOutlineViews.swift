import AppKit
import PixAPCore
import SwiftUI

// MARK: - Left Collapsible Outline Sidebar (Chapters + Series Episodes + Local Markers + Story Bible)

struct MacNovelOutlineSidebar: View {
    @EnvironmentObject private var appState: MacAppState

    let theme: MacNovelTheme
    let chapters: [MacNovelChapterItem]
    let translatedChapters: [Int: String]
    let showTranslation: Bool
    let seriesTitle: String?
    let seriesEpisodes: [PixivNovel]
    let activeNovelId: Int
    let localBookmarks: [NovelLocalBookmark]
    let storyBible: NovelStoryBible?
    let onSelectChapterBlock: (Int) -> Void
    let onSelectEpisode: (Int, String) -> Void
    let onDeleteBookmark: (Int) -> Void

    private enum SidebarTab: String, CaseIterable, Identifiable {
        case chapters
        case series
        case markers
        var id: String { rawValue }
    }

    @State private var selectedTab: SidebarTab = .chapters

    private var availableTabs: [SidebarTab] {
        var tabs: [SidebarTab] = [.chapters]
        if !seriesEpisodes.isEmpty { tabs.append(.series) }
        tabs.append(.markers)
        return tabs
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(availableTabs) { tab in
                    Text(tabTitle(tab)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(10)

            Divider().overlay(theme.dividerColor)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    switch selectedTab {
                    case .chapters:
                        chaptersList
                    case .series:
                        seriesEpisodesList
                    case .markers:
                        localBookmarksList
                    }

                    if let bible = storyBible, !bible.isEmpty {
                        Divider().overlay(theme.dividerColor).padding(.vertical, 8)
                        storyBibleCard(bible)
                    }
                }
                .padding(10)
            }
        }
        .frame(width: 244)
        .frame(maxHeight: .infinity)
        .background(theme.chromeSurfaceColor)
        .overlay(alignment: .trailing) { Divider().overlay(theme.dividerColor) }
        .onChange(of: seriesEpisodes.isEmpty) { _, isEmpty in
            if isEmpty && selectedTab == .series {
                selectedTab = .chapters
            }
        }
    }

    private func tabTitle(_ tab: SidebarTab) -> String {
        switch tab {
        case .chapters: return appState.l10n("novel_toc", fallback: "目录")
        case .series: return appState.l10n("series", fallback: "系列")
        case .markers: return appState.l10n("novel_bookmarks", fallback: "书签")
        }
    }

    @ViewBuilder
    private var chaptersList: some View {
        if chapters.isEmpty {
            Text(appState.l10n("novel_no_chapters", fallback: "本章未设置子章节"))
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
        } else {
            ForEach(chapters) { chapter in
                let displayTitle: String = {
                    if showTranslation, let translated = translatedChapters[chapter.blockId], !translated.isEmpty {
                        return translated
                    }
                    return chapter.title
                }()
                Button {
                    onSelectChapterBlock(chapter.blockId)
                } label: {
                    HStack(spacing: 8) {
                        Text("\(chapter.id + 1)")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(theme.secondaryTextColor)
                            .frame(width: 20, alignment: .trailing)
                        Text(displayTitle)
                            .font(.subheadline)
                            .foregroundStyle(theme.primaryTextColor)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var seriesEpisodesList: some View {
        let activeEpisode = seriesEpisodes.first(where: { $0.id == activeNovelId })
        if let seriesTitle, !seriesTitle.isEmpty {
            MacTranslatedText(
                seriesTitle,
                priority: .high,
                context: TranslationContext(
                    artworkTitle: activeEpisode?.title ?? seriesTitle,
                    knownTags: activeEpisode?.tags.map(\.name) ?? [],
                    isR18: activeEpisode?.isR18 ?? false
                )
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.secondaryTextColor)
            .lineLimit(2)
            .padding(.horizontal, 4)
            .padding(.bottom, 4)
        }

        ForEach(Array(seriesEpisodes.enumerated()), id: \.element.id) { index, episode in
            let isCurrent = episode.id == activeNovelId
            Button {
                onSelectEpisode(episode.id, episode.title)
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    Text("#\(index + 1)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(isCurrent ? Color.accentColor : theme.secondaryTextColor)
                        .frame(width: 26, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Group {
                            if episode.title.isEmpty {
                                Text("#\(episode.id)")
                            } else {
                                MacTranslatedText(
                                    episode.title,
                                    priority: .normal,
                                    context: TranslationContext(
                                        artworkTitle: episode.title,
                                        knownTags: episode.tags.map(\.name),
                                        isR18: episode.isR18
                                    ),
                                    debounceMs: 30
                                )
                            }
                        }
                        .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(isCurrent ? Color.accentColor : theme.primaryTextColor)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        Text(String(
                            format: appState.l10n("novel_word_count_format", fallback: "%d 字"),
                            episode.textLength
                        ))
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    Spacer(minLength: 2)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(
                    isCurrent ? Color.accentColor.opacity(0.14) : theme.cardSurfaceColor,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var localBookmarksList: some View {
        if localBookmarks.isEmpty {
            Text(appState.l10n("novel_no_local_bookmarks", fallback: "尚未添加本地书签"))
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 24)
        } else {
            ForEach(localBookmarks) { mark in
                HStack(alignment: .top, spacing: 6) {
                    Button {
                        onSelectChapterBlock(mark.blockId)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Image(systemName: "bookmark.fill")
                                    .font(.caption2)
                                    .foregroundStyle(Color.accentColor)
                                Text(mark.chapterTitle.isEmpty ? "P\(mark.pageHint)" : mark.chapterTitle)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(theme.primaryTextColor)
                                    .lineLimit(1)
                            }
                            if !mark.excerpt.isEmpty {
                                Text(mark.excerpt)
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryTextColor)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        onDeleteBookmark(mark.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)
                    .help(appState.l10n("delete", fallback: "删除"))
                }
                .padding(8)
                .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private func storyBibleCard(_ bible: NovelStoryBible) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "book.closed.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                Text(appState.l10n("novel_story_bible_title", fallback: "术语与设定记忆"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.primaryTextColor)
                Spacer()
                Text("\(bible.glossary.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(theme.secondaryTextColor)
            }

            if !bible.settingSummary.isEmpty {
                Text(bible.settingSummary)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryTextColor)
                    .lineLimit(3)
            }

            if !bible.glossary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(bible.glossary.prefix(12).enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 4) {
                            Text(entry.source)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(theme.primaryTextColor)
                                .lineLimit(1)
                            Text("→")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryTextColor)
                            Text(entry.target)
                                .font(.caption2)
                                .foregroundStyle(Color.accentColor)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(9)
        .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Right Collapsible Novel Inspector (320pt, ⌥⌘I)

struct MacNovelInspectorView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let novel: PixivNovel
    let theme: MacNovelTheme
    let translatedTitle: String?
    let onFollowChanged: ((Bool) -> Void)?

    @State private var isFollowed: Bool
    @State private var isUpdatingFollow = false

    init(
        novel: PixivNovel,
        theme: MacNovelTheme,
        translatedTitle: String? = nil,
        onFollowChanged: ((Bool) -> Void)? = nil
    ) {
        self.novel = novel
        self.theme = theme
        self.translatedTitle = translatedTitle
        self.onFollowChanged = onFollowChanged
        _isFollowed = State(initialValue: novel.user.isFollowed ?? false)
    }

    private var coverURL: String {
        if !novel.imageUrls.medium.isEmpty { return novel.imageUrls.medium }
        if !novel.imageUrls.large.isEmpty { return novel.imageUrls.large }
        return novel.imageUrls.squareMedium
    }

    private var cleanSynopsis: String {
        NovelTextMetadataHelper.cleanSynopsis(from: novel.caption)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerCard
                authorCard
                if novel.series.hasValidSeries,
                   let seriesId = novel.series.id,
                   let seriesTitle = novel.series.title,
                   !seriesTitle.isEmpty {
                    seriesLinkButton(seriesId: seriesId, seriesTitle: seriesTitle)
                }
                statsGrid
                if !cleanSynopsis.isEmpty {
                    synopsisSection
                }
                if !novel.tags.isEmpty {
                    tagsSection
                }
                Divider().overlay(theme.dividerColor)
                MacNovelCommentsSection(
                    novelId: novel.id,
                    novelTitle: novel.title,
                    cardBackground: theme.cardSurfaceColor
                )
            }
            .padding(14)
        }
        .frame(width: 320)
        .frame(maxHeight: .infinity)
        .background(theme.chromeSurfaceColor)
        .overlay(alignment: .leading) { Divider().overlay(theme.dividerColor) }
        .onChange(of: novel.id) { _, _ in
            isFollowed = novel.user.isFollowed ?? false
        }
        .onChange(of: novel.user.isFollowed) { _, next in
            if let next { isFollowed = next }
        }
    }

    private var coverFilterDecision: ContentFilterDecision {
        let raw = MacHomeNovelFilter.contentFilterDecision(for: novel, allowAI: true, runtime: appState.runtime)
        return raw == .hide ? .replace : raw
    }

    private var headerCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if coverFilterDecision == .replace {
                    Color.clear
                } else {
                    MacAsyncImageView(urlString: coverURL, maxPixelSize: 280, contentMode: .fill)
                }
            }
            .frame(width: 66, height: 96)
            .clipped()
            .macContentFilterOverlay(decision: coverFilterDecision, seed: novel.id)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(theme.dividerColor, lineWidth: 0.75)
            )

            VStack(alignment: .leading, spacing: 4) {
                if let translatedTitle, !translatedTitle.isEmpty, translatedTitle != novel.title {
                    Text(translatedTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .textSelection(.enabled)
                    Text(novel.title)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .textSelection(.enabled)
                } else {
                    Text(novel.title.isEmpty ? "#\(novel.id)" : novel.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(theme.primaryTextColor)
                        .textSelection(.enabled)
                }

                HStack(spacing: 6) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(novel.id)", forType: .string)
                        appState.showToast(appState.l10n("copied_id", fallback: "已复制作品 ID：") + "\(novel.id)")
                    } label: {
                        Label("ID \(novel.id)", systemImage: "doc.on.doc")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        if let url = URL(string: "https://www.pixiv.net/novel/show.php?id=\(novel.id)") {
                            NSWorkspace.shared.open(url)
                        }
                    } label: {
                        Image(systemName: "safari")
                            .font(.caption)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .buttonStyle(.plain)
                    .help(appState.l10n("open_in_browser", fallback: "在浏览器中打开"))
                }
                .padding(.top, 2)
            }
        }
    }

    private var authorCard: some View {
        HStack(spacing: 10) {
            Button {
                guard novel.user.id > 0 else { return }
                if let windowNavigator {
                    windowNavigator(.artist(userId: novel.user.id, name: novel.user.name))
                } else {
                    appState.openArtist(userId: novel.user.id, name: novel.user.name)
                }
            } label: {
                HStack(spacing: 8) {
                    MacAsyncImageView(urlString: novel.user.profileImageUrls.medium, maxPixelSize: 120, contentMode: .fill)
                        .frame(width: 38, height: 38)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(novel.user.name.isEmpty ? "#\(novel.user.id)" : novel.user.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.primaryTextColor)
                            .lineLimit(1)
                        if !novel.user.account.isEmpty {
                            Text("@\(novel.user.account)")
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryTextColor)
                                .lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            HStack(spacing: 0) {
                Button { setFollow(followed: !isFollowed, restrict: "public") } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isFollowed ? "checkmark" : "plus")
                            .font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                        Text(isFollowed ? appState.l10n("following", fallback: "已关注") : appState.l10n("follow", fallback: "关注"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(isFollowed ? theme.primaryTextColor : Color.white)
                    .padding(.leading, MacLayoutTokens.followHorizontalPadding)
                    .padding(.trailing, MacLayoutTokens.followSplitTrailingPadding)
                    .padding(.vertical, MacLayoutTokens.followVerticalPadding)
                }
                .buttonStyle(.plain).disabled(isUpdatingFollow)

                Menu {
                    Button { setFollow(followed: true, restrict: "public") } label: {
                        Label(appState.l10n("public_follow", fallback: "公开关注"), systemImage: "person.badge.plus")
                    }
                    Button { setFollow(followed: true, restrict: "private") } label: {
                        Label(appState.l10n("private_follow", fallback: "悄悄关注"), systemImage: "eye.slash")
                    }
                    if isFollowed {
                        Divider()
                        Button(role: .destructive) { setFollow(followed: false, restrict: "public") } label: {
                            Label(appState.l10n("unfollow", fallback: "取消关注"), systemImage: "person.badge.minus")
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: MacLayoutTokens.followSplitChevronIconSize, weight: .bold))
                        .foregroundStyle(isFollowed ? theme.primaryTextColor : Color.white)
                        .padding(.horizontal, MacLayoutTokens.followSplitChevronHorizontalPadding)
                        .padding(.vertical, MacLayoutTokens.followVerticalPadding)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(isUpdatingFollow)
            }
            .background(isFollowed ? theme.cardSurfaceColor : Color.accentColor, in: Capsule())
        }
        .padding(9)
        .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func seriesLinkButton(seriesId: Int, seriesTitle: String) -> some View {
        let context = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)
        return Button {
            if let windowNavigator {
                windowNavigator(.novelSeries(id: seriesId, title: seriesTitle))
            } else {
                appState.openNovelSeries(id: seriesId, title: seriesTitle)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical").font(.caption)
                MacTranslatedText(seriesTitle, priority: .high, context: context)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.right").font(.caption2)
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var statsGrid: some View {
        let mins = NovelTextMetadataHelper.estimatedReadMinutes(textLength: novel.textLength)
        return HStack(spacing: 12) {
            Label(
                String(format: appState.l10n("novel_word_count_format", fallback: "%d 字"), novel.textLength),
                systemImage: "doc.text"
            )
            Label(
                String(format: appState.l10n("novel_read_minutes_format", fallback: "%d 分钟"), mins),
                systemImage: "clock"
            )
            Label("\(novel.totalBookmarks)", systemImage: "heart")
            Spacer(minLength: 0)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(theme.secondaryTextColor)
    }

    private var synopsisSection: some View {
        let ctx = TranslationContext(artworkTitle: novel.title, knownTags: novel.tags.map(\.name), isR18: novel.isR18)
        return VStack(alignment: .leading, spacing: 4) {
            Text(appState.l10n("novel_synopsis", fallback: "简介"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            MacTranslatedText(cleanSynopsis, priority: .high, context: ctx, isLongText: true)
                .font(.caption)
                .foregroundStyle(theme.primaryTextColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.cardSurfaceColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var tagsSection: some View {
        let tagContext = TranslationContext(artworkTitle: novel.title, knownTags: [], isR18: novel.isR18)
        return MacFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(novel.tags.enumerated()), id: \.offset) { _, tag in
                let pixivTranslated = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                Button {
                    appState.searchQuery = tag.name
                    appState.selectedSection = .search
                    appState.submitSearch()
                } label: {
                    HStack(spacing: 3) {
                        if let tr = pixivTranslated, !tr.isEmpty {
                            Text("#\(tag.name)").font(.caption2.weight(.medium)).foregroundStyle(Color.accentColor)
                            if tr.caseInsensitiveCompare(tag.name) != .orderedSame {
                                Text(tr).font(.caption2).foregroundStyle(theme.secondaryTextColor)
                            }
                        } else {
                            MacTranslatedText(tag.name, prefix: "#", priority: .high, context: tagContext)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(theme.cardSurfaceColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .help("#\(tag.name)")
            }
        }
    }

    private func setFollow(followed: Bool, restrict: String) {
        guard !isUpdatingFollow, novel.user.id > 0 else { return }
        isUpdatingFollow = true
        let uid = novel.user.id
        let api = appState.runtime.api
        Task { @MainActor in
            defer { isUpdatingFollow = false }
            do {
                if followed {
                    try await api.postFollowUser(userId: uid, restrict: restrict)
                    isFollowed = true
                    onFollowChanged?(true)
                    appState.showToast(restrict == "private" ? appState.l10n("private_followed", fallback: "已悄悄关注") : appState.l10n("followed", fallback: "已关注"))
                } else {
                    try await api.postUnfollowUser(userId: uid)
                    isFollowed = false
                    onFollowChanged?(false)
                    appState.showToast(appState.l10n("unfollowed", fallback: "已取消关注"))
                }
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}
