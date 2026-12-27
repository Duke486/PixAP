import PixAPCore
import SwiftUI
import UIKit

// MARK: - Multi-Select Local Bookmark Tag Filter Sheet (#10)

// 用户决策：收藏页标签筛选支持三态点击（主题色对勾包含 → 淡红色叉号排除 → 恢复）；多选匹配栏始终显示；满足全部模式下动态重算作品数并立即隐藏 0 匹配标签；排除始终为与关系且清空按钮为红字。
struct BookmarkTagFilterSheetView: View {
    let tags: [IndexedBookmarkTag]
    let workTagSets: [Int: Set<String>]
    let initialIncluded: Set<String>
    let initialExcluded: Set<String>
    let initialMatchAll: Bool
    let onApply: (Set<String>, Set<String>, Bool) -> Void
    let onDismiss: () -> Void

    @State private var includedTags: Set<String>
    @State private var excludedTags: Set<String>
    @State private var matchAll: Bool
    @State private var searchText: String = ""

    init(
        tags: [IndexedBookmarkTag],
        workTagSets: [Int: Set<String>],
        initialIncluded: Set<String>,
        initialExcluded: Set<String>,
        initialMatchAll: Bool,
        onApply: @escaping (Set<String>, Set<String>, Bool) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.tags = tags
        self.workTagSets = workTagSets
        self.initialIncluded = initialIncluded
        self.initialExcluded = initialExcluded
        self.initialMatchAll = initialMatchAll
        self.onApply = onApply
        self.onDismiss = onDismiss
        let snap = BookmarkTagFilterEngine.reconcile(
            allTags: tags,
            workTagSets: workTagSets,
            included: initialIncluded,
            excluded: initialExcluded,
            matchAll: initialMatchAll
        )
        _includedTags = State(initialValue: snap.includedTags)
        _excludedTags = State(initialValue: snap.excludedTags)
        _matchAll = State(initialValue: initialMatchAll)
    }

    private var currentSnapshot: BookmarkTagFilterSnapshot {
        BookmarkTagFilterEngine.reconcile(
            allTags: tags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
    }

    private func displayedTags(from snapshot: BookmarkTagFilterSnapshot) -> [VisibleBookmarkTag] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return snapshot.visibleTags }
        return snapshot.visibleTags.filter { entry in
            entry.tag.jp.lowercased().contains(q)
                || (entry.tag.translated?.lowercased().contains(q) ?? false)
        }
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        let snapshot = currentSnapshot
        let visibleTags = displayedTags(from: snapshot)
        let activeCount = snapshot.includedTags.count + snapshot.excludedTags.count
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

                    HStack(spacing: 8) {
                        Text(PixAPL10n.text("bookmark_tag_match_mode", language: lang, fallback: "多选匹配"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        matchModeChip(
                            title: PixAPL10n.text("bookmark_tag_match_any", language: lang, fallback: "满足任一"),
                            active: !matchAll
                        ) {
                            withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                                matchAll = false
                                reconcileState()
                            }
                        }
                        matchModeChip(
                            title: PixAPL10n.text("bookmark_tag_match_all", language: lang, fallback: "满足全部"),
                            active: matchAll
                        ) {
                            withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                                matchAll = true
                                reconcileState()
                            }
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
                } else if visibleTags.isEmpty {
                    Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(32)
                } else {
                    ScrollView {
                        PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 9) {
                            ForEach(visibleTags) { entry in
                                tagChip(entry)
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
                    if activeCount > 0 {
                        Button(role: .destructive) {
                            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
                            withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
                                includedTags.removeAll()
                                excludedTags.removeAll()
                            }
                        } label: {
                            Text(PixAPL10n.text("clear", language: lang, fallback: "清空"))
                                .foregroundStyle(Color.red)
                        }
                        .tint(.red)
                    } else {
                        Button(PixAPL10n.text("cancel", language: lang, fallback: "取消")) {
                            onDismiss()
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    let doneBase = PixAPL10n.text("done", language: lang, fallback: "完成")
                    let title = activeCount == 0 ? doneBase : "\(doneBase) (\(activeCount))"
                    Button(title) {
                        let finalSnap = currentSnapshot
                        onApply(finalSnap.includedTags, finalSnap.excludedTags, matchAll)
                        onDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func reconcileState() {
        let next = BookmarkTagFilterEngine.reconcile(
            allTags: tags,
            workTagSets: workTagSets,
            included: includedTags,
            excluded: excludedTags,
            matchAll: matchAll
        )
        includedTags = next.includedTags
        excludedTags = next.excludedTags
    }

    private func handleTapTag(_ tagJP: String) {
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        withAnimation(.spring(duration: 0.22, bounce: 0.08)) {
            let next = BookmarkTagFilterEngine.cycleTap(
                tagJP: tagJP,
                allTags: tags,
                workTagSets: workTagSets,
                included: includedTags,
                excluded: excludedTags,
                matchAll: matchAll
            )
            includedTags = next.includedTags
            excludedTags = next.excludedTags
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

    private func tagChip(_ entry: VisibleBookmarkTag) -> some View {
        let tag = entry.tag
        let displayName = (tag.translated?.isEmpty == false) ? tag.translated! : tag.jp
        let softRed = Color(red: 0.90, green: 0.28, blue: 0.30)
        let fgColor: Color = {
            switch entry.state {
            case .include: return .white
            case .exclude: return softRed
            case .none: return .primary
            }
        }()
        let bgColor: Color = {
            switch entry.state {
            case .include: return Color.accentColor
            case .exclude: return softRed.opacity(0.14)
            case .none: return Color.pixapCardBackground
            }
        }()
        let borderColor: Color = {
            switch entry.state {
            case .include: return .clear
            case .exclude: return softRed.opacity(0.45)
            case .none: return Color(uiColor: .separator).opacity(0.35)
            }
        }()
        let badgeFg: Color = {
            switch entry.state {
            case .include: return Color.white.opacity(0.86)
            case .exclude: return softRed.opacity(0.85)
            case .none: return .secondary
            }
        }()
        let badgeBg: Color = {
            switch entry.state {
            case .include: return Color.white.opacity(0.20)
            case .exclude: return softRed.opacity(0.14)
            case .none: return Color.primary.opacity(0.06)
            }
        }()
        return Button {
            handleTapTag(tag.jp)
        } label: {
            HStack(spacing: 5) {
                if entry.state == .include {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                } else if entry.state == .exclude {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                }
                Text(displayName)
                    .font(.system(size: 13.5, weight: entry.state == .none ? .medium : .semibold))
                    .lineLimit(1)
                Text("\(entry.dynamicWorkCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(badgeFg)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(badgeBg, in: Capsule())
            }
            .foregroundStyle(fgColor)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(bgColor, in: Capsule())
            .overlay(Capsule().strokeBorder(borderColor, lineWidth: entry.state == .exclude ? 0.8 : 0.5))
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
    let onRefresh: () async -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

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

        let isWide = model.isWatchlistWideLayout
        let gridSpacing = model.gridSpacing
        let columns = isWide
            ? [GridItem(.flexible(), spacing: gridSpacing), GridItem(.flexible(), spacing: gridSpacing)]
            : [GridItem(.flexible())]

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
                LazyVGrid(columns: columns, spacing: gridSpacing) {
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
                .padding(.leading, model.horizontalLeadingInset)
                .padding(.trailing, model.horizontalTrailingInset)
                .padding(.top, 6)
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
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                        .padding(.bottom, 12)
                    }
                    if let novelErr = model.novelWatchlistError, !model.isLoadingNovelWatchlist {
                        inlinePartialErrorBanner(
                            label: PixAPL10n.text("watchlist_filter_novel", language: lang, fallback: "小说系列"),
                            message: novelErr,
                            retryTitle: PixAPL10n.text("retry", language: lang, fallback: "重试"),
                            action: onRetryNovel
                        )
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                        .padding(.bottom, 12)
                    }
                }
            }
        }
        .refreshable {
            await onRefresh()
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, newY in
            onScrollOffsetChanged(newY)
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
    @State private var coverLoadToken: UUID?
    @State private var avatarLoadToken: UUID?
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
        .onDisappear {
            translationHandle?.cancel()
            translationHandle = nil
            if let token = coverLoadToken {
                NativeArtworkImageLoader.shared.cancel(token)
                coverLoadToken = nil
            }
            if let token = avatarLoadToken {
                NativeArtworkImageLoader.shared.cancel(token)
                avatarLoadToken = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in requestTranslation() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationCacheDidClear)) { _ in
            translatedTitle = nil
            requestTranslation()
        }
    }

    private func loadCover() async {
        if let token = coverLoadToken {
            NativeArtworkImageLoader.shared.cancel(token)
            coverLoadToken = nil
        }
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
        coverImage = nil
        coverLoadToken = NativeArtworkImageLoader.shared.loadImage(
            path: path, url: url, blurred: false, maxPixelDimension: 360
        ) { img in
            guard coverRef == ref else { return }
            coverLoadToken = nil
            if let img { coverImage = img }
        }
    }

    private func loadAvatar() async {
        if let token = avatarLoadToken {
            NativeArtworkImageLoader.shared.cancel(token)
            avatarLoadToken = nil
        }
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
        avatarImage = nil
        avatarLoadToken = NativeArtworkImageLoader.shared.loadImage(
            path: path, url: url, blurred: false, maxPixelDimension: 96
        ) { img in
            guard authorAvatarRef == ref else { return }
            avatarLoadToken = nil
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

// MARK: - SwiftUI Bridge & Sub-Views

struct NativeBookmarksContainerView: View {
    let title: String

    var body: some View {
        // 用户决策：仅垂直方向忽略安全区，水平边界严格留在 iPad 分栏二级页面内，确保顶部切换器与筛选器在二级页内居中。
        BookmarksControllerRepresentable()
            .ignoresSafeArea(edges: [.top, .bottom])
            .toolbar(.hidden, for: .navigationBar)
            .pixapDisableInteractiveContentPop()
            .accessibilityIdentifier("settings-page-bookmarks")
    }
}

private struct BookmarksControllerRepresentable: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UnifiedBookmarksViewController {
        UnifiedBookmarksViewController()
    }
    func updateUIViewController(_ uiViewController: UnifiedBookmarksViewController, context: Context) {}
}

struct UnifiedBookmarksNovelView: View {
    @ObservedObject var model: UnifiedBookmarksViewController.BookmarksSwiftUIModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapMarker: (PixivMarkedNovel) -> Void
    let onTapAuthor: (PixivUser) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onLoadMore: () -> Void
    let onContinueTagSearch: () -> Void
    let onRetry: () -> Void
    let onRefresh: () async -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    private struct NovelPair<Item>: Identifiable {
        let id: Int
        let left: Item
        let right: Item?
    }

    private func chunkedPairs<Item>(_ items: [Item], idFor: (Item) -> Int) -> [NovelPair<Item>] {
        var result: [NovelPair<Item>] = []
        result.reserveCapacity((items.count + 1) / 2)
        var i = 0
        while i < items.count {
            let left = items[i]
            let right = (i + 1 < items.count) ? items[i + 1] : nil
            result.append(NovelPair(id: idFor(left), left: left, right: right))
            i += 2
        }
        return result
    }

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        let isWide = model.isWideLayout
        let novelSpacing = model.gridSpacing
        ScrollView {
            Group {
                if let err = model.novelErrorMessage,
                   (model.isNovelMarkersMode ? model.markedNovels.isEmpty : model.novels.isEmpty),
                   !model.isLoadingNovels {
                    VStack(spacing: 12) {
                        Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 72)
                    .padding(.horizontal, 24)
                } else if model.isNovelMarkersMode {
                    if model.markedNovels.isEmpty && !model.isLoadingNovels {
                        Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                            .font(.callout)
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 72)
                    } else if isWide {
                        let pairs = chunkedPairs(model.markedNovels, idFor: { $0.novel.id })
                        LazyVStack(spacing: novelSpacing) {
                            ForEach(pairs) { pair in
                                HStack(alignment: .top, spacing: novelSpacing) {
                                    markerCard(pair.left, isWide: true)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    if let right = pair.right {
                                        markerCard(right, isWide: true)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    } else {
                        LazyVStack(spacing: novelSpacing) {
                            ForEach(model.markedNovels, id: \.novel.id) { item in
                                markerCard(item, isWide: false)
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    }
                } else {
                    if model.novels.isEmpty && !model.isLoadingNovels {
                        VStack(spacing: 12) {
                            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            if model.hasActiveNovelTagFilter && model.hasMoreNovels {
                                Button(PixAPL10n.text("bookmark_tag_continue_search", language: lang, fallback: "继续查找更多匹配"), action: onContinueTagSearch)
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 72)
                    } else if isWide {
                        let pairs = chunkedPairs(model.novels, idFor: { $0.id })
                        LazyVStack(spacing: novelSpacing) {
                            ForEach(pairs) { pair in
                                HStack(alignment: .top, spacing: novelSpacing) {
                                    novelCard(pair.left, isWide: true)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    if let right = pair.right {
                                        novelCard(right, isWide: true)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                    } else {
                                        Color.clear.frame(maxWidth: .infinity)
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    } else {
                        LazyVStack(spacing: novelSpacing) {
                            ForEach(model.novels, id: \.id) { novel in
                                novelCard(novel, isWide: false)
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)
                    }
                }
                if model.isLoadingNovels { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 20) }
            }
            .padding(.top, 6)
            .padding(.bottom, 16)
        }
        .refreshable {
            await onRefresh()
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top
        } action: { _, newY in
            onScrollOffsetChanged(newY)
        }
    }

    @ViewBuilder
    private func markerCard(_ item: PixivMarkedNovel, isWide: Bool) -> some View {
        NovelCardRowView(
            novel: item.novel, allowAI: true, isLargeCover: isWide, zoomSourceGroup: "bookmarks_novel",
            onTap: { onTapMarker(item) },
            onTapAuthor: { onTapAuthor(item.novel.user) },
            onTapSeries: onTapSeries,
            onToggleBookmark: { isPrivate in onToggleBookmark(item.novel, isPrivate) }
        )
        .onAppear {
            if item.novel.id == model.markedNovels.last?.novel.id && model.hasMoreNovels {
                onLoadMore()
            }
        }
    }

    @ViewBuilder
    private func novelCard(_ novel: PixivNovel, isWide: Bool) -> some View {
        NovelCardRowView(
            novel: novel, allowAI: true, isLargeCover: isWide, zoomSourceGroup: "bookmarks_novel",
            onTap: { onTapNovel(novel) },
            onTapAuthor: { onTapAuthor(novel.user) },
            onTapSeries: onTapSeries,
            onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
        )
        .onAppear {
            if novel.id == model.novels.last?.id && model.hasMoreNovels {
                onLoadMore()
            }
        }
    }
}

// MARK: - Unified Feed Novel SwiftUI Sub-Views

private struct FeedAvatarStripHostRepresentable: UIViewRepresentable {
    let stripView: FeedArtistAvatarStripView
    func makeUIView(context: Context) -> FeedArtistAvatarStripView { stripView }
    func updateUIView(_ uiView: FeedArtistAvatarStripView, context: Context) {}
}

struct UnifiedNovelFeedListView: View {
    @ObservedObject var model: UnifiedFeedViewController.NovelFeedModel
    let avatarStrip: FeedArtistAvatarStripView
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRefresh: () async -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void
    let onScrollOffsetChanged: (CGFloat) -> Void

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: max(0, model.topInset))
                        .id("feed_novel_top_anchor")

                    FeedAvatarStripHostRepresentable(stripView: avatarStrip)
                        .frame(height: FeedArtistAvatarStripView.preferredHeight)

                    // 10pt top gap + 44pt floating filter bar + 10pt bottom gap
                    Color.clear.frame(height: 64)

                    Group {
                        if model.novels.isEmpty && model.isLoading {
                            ProgressView().frame(maxWidth: .infinity).padding(.top, 44)
                        } else if let err = model.errorMessage, model.novels.isEmpty {
                            VStack(spacing: 12) {
                                Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry).buttonStyle(.borderedProminent)
                            }.frame(maxWidth: .infinity).padding(.top, 48).padding(.horizontal, 24)
                        } else if model.novels.isEmpty {
                            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                                .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 64)
                        } else {
                            let novelSpacing = model.gridSpacing
                            let cols = model.isWideLayout
                                ? [GridItem(.flexible(), spacing: novelSpacing, alignment: .top), GridItem(.flexible(), spacing: novelSpacing, alignment: .top)]
                                : [GridItem(.flexible())]
                            LazyVGrid(columns: cols, spacing: novelSpacing) {
                                ForEach(model.novels, id: \.id) { novel in
                                    NovelCardRowView(
                                        novel: novel, allowAI: false, isLargeCover: model.isWideLayout, zoomSourceGroup: "feed_novel",
                                        onTap: { onTapNovel(novel) }, onTapAuthor: { onTapAuthor(novel) },
                                        onTapSeries: onTapSeries, onToggleBookmark: { onToggleBookmark(novel, $0) }
                                    )
                                    .onAppear {
                                        model.viewportTracker.didAppear(novel.id)
                                        if novel.id == model.novels.last?.id && model.hasMore && !model.isLoading { onLoadMore() }
                                    }
                                    .onDisappear {
                                        model.viewportTracker.didDisappear(novel.id)
                                    }
                                }
                            }
                            .padding(.leading, model.horizontalLeadingInset)
                            .padding(.trailing, model.horizontalTrailingInset)
                            if model.isLoading && !model.novels.isEmpty { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16) }
                        }
                    }
                    .padding(.bottom, max(20, model.bottomInset + 12))
                }
            }
            .refreshable { await onRefresh() }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                onScrollOffsetChanged(newOffset)
            }
            .onChange(of: model.scrollToTopToken) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("feed_novel_top_anchor", anchor: .top)
                }
            }
        }
    }
}
