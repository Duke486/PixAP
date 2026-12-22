import PixAPCore
import SwiftUI
import UIKit

// MARK: - Multi-Select Local Bookmark Tag Filter Sheet (#10)

// 用户决策：收藏页标签筛选改为「公开 / 私密」右侧的筛选按钮，点击在弹窗中浏览本机已索引标签（含对应作品数量）并支持多选与搜索。
struct BookmarkTagFilterSheetView: View {
    let tags: [IndexedBookmarkTag]
    let initialSelected: Set<String>
    let initialMatchAll: Bool
    let onApply: (Set<String>, Bool) -> Void
    let onDismiss: () -> Void

    @State private var selectedTags: Set<String>
    @State private var matchAll: Bool
    @State private var searchText: String = ""

    init(
        tags: [IndexedBookmarkTag],
        initialSelected: Set<String>,
        initialMatchAll: Bool,
        onApply: @escaping (Set<String>, Bool) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.tags = tags
        self.initialSelected = initialSelected
        self.initialMatchAll = initialMatchAll
        self.onApply = onApply
        self.onDismiss = onDismiss
        _selectedTags = State(initialValue: initialSelected)
        _matchAll = State(initialValue: initialMatchAll)
    }

    private var filteredTags: [IndexedBookmarkTag] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return tags }
        return tags.filter { tag in
            tag.jp.lowercased().contains(q)
                || (tag.translated?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        NavigationStack {
            VStack(spacing: 0) {
                if !tags.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextField(
                            PixAPL10n.text("bookmark_tag_search_placeholder", language: lang, fallback: "搜索标签..."),
                            text: $searchText
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button {
                                searchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                }

                if selectedTags.count >= 2 {
                    HStack(spacing: 8) {
                        Text(PixAPL10n.text("bookmark_tag_match_mode", language: lang, fallback: "多选匹配"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        matchModeChip(
                            title: PixAPL10n.text("bookmark_tag_match_any", language: lang, fallback: "满足任一"),
                            active: !matchAll
                        ) {
                            matchAll = false
                        }
                        matchModeChip(
                            title: PixAPL10n.text("bookmark_tag_match_all", language: lang, fallback: "满足全部"),
                            active: matchAll
                        ) {
                            matchAll = true
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                }

                if tags.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tag")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text(PixAPL10n.text("bookmark_tag_empty_hint", language: lang, fallback: "浏览或收藏作品后，标签将自动索引至此"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(32)
                } else if filteredTags.isEmpty {
                    Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(32)
                } else {
                    ScrollView {
                        PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 9) {
                            ForEach(filteredTags) { tag in
                                tagChip(tag)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(PixAPL10n.text("bookmark_tag_filter_sheet_title", language: lang, fallback: "标签筛选"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !selectedTags.isEmpty {
                        Button(PixAPL10n.text("clear", language: lang, fallback: "清空")) {
                            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
                            selectedTags.removeAll()
                        }
                    } else {
                        Button(PixAPL10n.text("cancel", language: lang, fallback: "取消")) {
                            onDismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    let doneBase = PixAPL10n.text("done", language: lang, fallback: "完成")
                    let title = selectedTags.isEmpty ? doneBase : "\(doneBase) (\(selectedTags.count))"
                    Button(title) {
                        onApply(selectedTags, matchAll)
                        onDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func matchModeChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
            action()
        } label: {
            Text(title)
                .font(.caption.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    active ? Color.accentColor : Color(uiColor: .secondarySystemFill),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }

    private func tagChip(_ tag: IndexedBookmarkTag) -> some View {
        let isSelected = selectedTags.contains(tag.jp)
        let displayName = (tag.translated?.isEmpty == false) ? tag.translated! : tag.jp
        return Button {
            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
            if isSelected {
                selectedTags.remove(tag.jp)
            } else {
                selectedTags.insert(tag.jp)
            }
        } label: {
            HStack(spacing: 5) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                }
                Text(displayName)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                    .lineLimit(1)
                Text("\(tag.workCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.white.opacity(0.86) : Color.secondary)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        isSelected ? Color.white.opacity(0.20) : Color.primary.opacity(0.06),
                        in: Capsule()
                    )
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.accentColor : Color.pixapCardBackground,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : Color(uiColor: .separator).opacity(0.35),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Bookmarks → Watchlist Cover Card Grid (#11)

// 用户决策：收藏-追更页采用美观高效的封面卡片网格（展示系列封面、实时模糊媒体角标、作者头像与名称、话数与更新时间），对齐画师推荐、动态-追更与我的关注视觉语言。
struct UnifiedBookmarksWatchlistGridView: View {
    @ObservedObject var model: UnifiedBookmarksViewController.BookmarksSwiftUIModel
    let onTapMangaSeries: (PixivWatchlistMangaSeries) -> Void
    let onTapNovelSeries: (PixivNovelWatchlistItem) -> Void
    let onLoadMoreManga: () -> Void
    let onLoadMoreNovel: () -> Void
    let onRetryManga: () -> Void
    let onRetryNovel: () -> Void

    private enum GridEntry: Identifiable {
        case manga(PixivWatchlistMangaSeries)
        case novel(PixivNovelWatchlistItem)

        var id: String {
            switch self {
            case .manga(let s): return "m_\(s.id)"
            case .novel(let s): return "n_\(s.id)"
            }
        }
    }

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        let showManga = model.watchlistFilter == 0 || model.watchlistFilter == 1
        let showNovel = model.watchlistFilter == 0 || model.watchlistFilter == 2
        let entries: [GridEntry] = {
            var list: [GridEntry] = []
            if showManga { list.append(contentsOf: model.mangaSeries.map(GridEntry.manga)) }
            if showNovel { list.append(contentsOf: model.novelSeries.map(GridEntry.novel)) }
            return list
        }()
        let activeError: String? = {
            if showManga && !showNovel { return model.mangaWatchlistError }
            if showNovel && !showManga { return model.novelWatchlistError }
            if model.mangaSeries.isEmpty && model.novelSeries.isEmpty {
                return model.mangaWatchlistError ?? model.novelWatchlistError
            }
            return nil
        }()

        GeometryReader { geo in
            let isWide = geo.size.width >= 620
            let columns = isWide
                ? [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                : [GridItem(.flexible())]
            let hPad: CGFloat = isWide ? 16 : 12

            ScrollView {
                if let err = activeError, entries.isEmpty, !model.isLoadingAnyWatchlist {
                    VStack(spacing: 12) {
                        Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) {
                            if showManga { onRetryManga() }
                            if showNovel { onRetryNovel() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 72)
                    .padding(.horizontal, 24)
                } else if entries.isEmpty && !model.isLoadingAnyWatchlist {
                    Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 72)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .manga(let series):
                                Button { onTapMangaSeries(series) } label: {
                                    WatchlistSeriesCoverCardView(
                                        coverRef: series.url,
                                        title: series.title,
                                        authorName: series.user.name,
                                        authorAvatarRef: series.user.profileImageUrls.medium,
                                        mediaBadge: PixAPL10n.text("home_tab_manga", language: lang, fallback: "漫画"),
                                        placeholderSymbol: "book.pages",
                                        episodeCount: series.publishedContentCount,
                                        updatedTimestamp: series.lastPublishedContentTimestamp,
                                        language: lang
                                    )
                                }
                                .buttonStyle(PixAPCardPressButtonStyle())
                                .onAppear {
                                    if series.id == model.mangaSeries.last?.id && model.hasMoreMangaWatchlist {
                                        onLoadMoreManga()
                                    }
                                }

                            case .novel(let series):
                                Button { onTapNovelSeries(series) } label: {
                                    WatchlistSeriesCoverCardView(
                                        coverRef: series.url,
                                        title: series.title,
                                        authorName: series.user?.name ?? "",
                                        authorAvatarRef: series.user?.profileImageUrls.medium,
                                        mediaBadge: PixAPL10n.text("home_tab_novel", language: lang, fallback: "小说"),
                                        placeholderSymbol: "text.book.closed",
                                        episodeCount: series.publishedContentCount,
                                        updatedTimestamp: series.lastPublishedContentDatetime,
                                        language: lang
                                    )
                                }
                                .buttonStyle(PixAPCardPressButtonStyle())
                                .onAppear {
                                    if series.id == model.novelSeries.last?.id && model.hasMoreNovelWatchlist {
                                        onLoadMoreNovel()
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, hPad)
                    .padding(.top, 8)
                    .padding(.bottom, 16)

                    if model.isLoadingAnyWatchlist {
                        ProgressView().padding(.vertical, 20)
                    }

                    // P2-03: In "All" mode, surface single-side errors inline with Retry instead of hiding them.
                    if showManga && showNovel {
                        if let mangaErr = model.mangaWatchlistError, !model.isLoadingMangaWatchlist {
                            inlinePartialErrorBanner(
                                label: PixAPL10n.text("watchlist_filter_manga", language: lang, fallback: "漫画系列"),
                                message: mangaErr,
                                retryTitle: PixAPL10n.text("retry", language: lang, fallback: "重试"),
                                action: onRetryManga
                            )
                            .padding(.horizontal, hPad)
                            .padding(.bottom, 12)
                        }
                        if let novelErr = model.novelWatchlistError, !model.isLoadingNovelWatchlist {
                            inlinePartialErrorBanner(
                                label: PixAPL10n.text("watchlist_filter_novel", language: lang, fallback: "小说系列"),
                                message: novelErr,
                                retryTitle: PixAPL10n.text("retry", language: lang, fallback: "重试"),
                                action: onRetryNovel
                            )
                            .padding(.horizontal, hPad)
                            .padding(.bottom, 12)
                        }
                    }
                }
            }
        }
    }

    private func inlinePartialErrorBanner(label: String, message: String, retryTitle: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(retryTitle, action: action)
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(12)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct WatchlistSeriesCoverCardView: View {
    @Environment(\.colorScheme) private var colorScheme

    let coverRef: String?
    let title: String
    let authorName: String
    let authorAvatarRef: String?
    let mediaBadge: String
    let placeholderSymbol: String
    let episodeCount: Int
    let updatedTimestamp: String
    let language: AppLanguage

    @State private var coverImage: UIImage?
    @State private var avatarImage: UIImage?
    @State private var translatedTitle: String?
    @State private var translationHandle: TranslationHandle?

    private var formattedDate: String? {
        let trimmed = updatedTimestamp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 10 else { return nil }
        return String(trimmed.prefix(10))
    }

    var body: some View {
        let isDark = colorScheme == .dark
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .topLeading) {
                if let coverImage {
                    Image(uiImage: coverImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    LinearGradient(
                        colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .overlay(
                        Image(systemName: placeholderSymbol)
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(Color.accentColor.opacity(0.75))
                    )
                }

                // 视觉铁律：角标采用实时暗色磨砂模糊
                Text(mediaBadge)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .padding(6)
            }
            .frame(width: 82, height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.28), lineWidth: 0.5)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(translatedTitle ?? title)
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !authorName.isEmpty {
                    HStack(spacing: 6) {
                        Group {
                            if let avatarImage {
                                Image(uiImage: avatarImage)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Image(systemName: "person.crop.circle.fill")
                                    .resizable()
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .clipShape(Circle())

                        Text(authorName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    if episodeCount > 0 {
                        let epText = String(
                            format: PixAPL10n.text("novel_series_episode_count_format", language: language, fallback: "%d 话"),
                            episodeCount
                        )
                        Text(epText)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.11), in: Capsule())
                    }

                    if let date = formattedDate {
                        Text(date)
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
        }
        .padding(11)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05),
                    lineWidth: 0.5
                )
        )
        .shadow(color: isDark ? .clear : Color.black.opacity(0.05), radius: 8, y: 3)
        .task(id: coverRef) {
            await loadCover()
        }
        .task(id: authorAvatarRef) {
            await loadAvatar()
        }
        .onAppear { requestTranslation() }
        .onDisappear { translationHandle?.cancel(); translationHandle = nil }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in requestTranslation() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in
            translatedTitle = nil
            requestTranslation()
        }
    }

    private func loadCover() async {
        guard let ref = coverRef, !ref.isEmpty else {
            coverImage = nil
            return
        }
        let (path, url) = NativeCoreService.shared.resolveLocalOrRemote(ref)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: path, url: url, blurred: false, maxPixelDimension: 360
        ) {
            coverImage = cached
            return
        }
        _ = NativeArtworkImageLoader.shared.loadImage(
            path: path, url: url, blurred: false, maxPixelDimension: 360
        ) { img in
            if let img { coverImage = img }
        }
    }

    private func loadAvatar() async {
        guard let ref = authorAvatarRef, !ref.isEmpty else {
            avatarImage = nil
            return
        }
        let (path, url) = NativeCoreService.shared.resolveLocalOrRemote(ref)
        if let cached = NativeArtworkImageLoader.shared.cachedImage(
            path: path, url: url, blurred: false, maxPixelDimension: 96
        ) {
            avatarImage = cached
            return
        }
        _ = NativeArtworkImageLoader.shared.loadImage(
            path: path, url: url, blurred: false, maxPixelDimension: 96
        ) { img in
            if let img { avatarImage = img }
        }
    }

    private func requestTranslation() {
        translationHandle?.cancel()
        translationHandle = nil
        guard TranslationService.shared.canTranslate, !title.isEmpty else {
            translatedTitle = nil
            return
        }
        translationHandle = TranslationService.shared.translate(
            text: title, priority: .normal, debounceMs: 180
        ) { result in
            if case .translated(let translated, _) = result, !translated.isEmpty {
                translatedTitle = translated
            }
        }
    }
}
