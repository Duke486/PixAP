import AppKit
import PixAPCore
import SwiftUI

// MARK: - Series Kind

enum MacSeriesKind: Hashable, Sendable {
    case manga
    case novel
}

// MARK: - Manga & Novel Series Detail View

/// Native macOS 26 series detail view supporting both Manga (`getIllustSeries`) and Novel
/// (`getNovelSeries`) series with hero banner, clickable author header, synopsis, flash-free
/// Watchlist toggle button, continue-reading quick resume, and paginated episode grids.
// 用户决策：追更按钮仅在接口返回明确状态后再渲染着色状态，杜绝初始加载时「先蓝后白」闪烁。
struct MacSeriesDetailView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator

    let kind: MacSeriesKind
    let seriesId: Int
    let initialTitle: String?

    @State private var mangaDetail: PixivIllustSeriesDetail?
    @State private var mangaIllusts: [PixivIllust] = []

    @State private var novelDetail: PixivNovelSeriesDetail?
    @State private var novels: [PixivNovel] = []

    // Strict optional tri-state (`nil` until server confirms) to eliminate any blue -> white flash.
    @State private var watchlistAdded: Bool?
    @State private var isUpdatingWatchlist = false

    @State private var nextURL: String?
    @State private var isLoadingInitial = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration: UInt64 = 0

    init(kind: MacSeriesKind, seriesId: Int, initialTitle: String? = nil) {
        self.kind = kind
        self.seriesId = seriesId
        self.initialTitle = initialTitle
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    private var cardBackground: Color {
        colorScheme == .dark ? Color(white: 0.08) : Color(nsColor: .controlBackgroundColor)
    }

    private var resolvedTitle: String {
        switch kind {
        case .manga:
            if let t = mangaDetail?.title, !t.isEmpty { return t }
        case .novel:
            if let t = novelDetail?.title, !t.isEmpty { return t }
        }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return kind == .manga ? "Manga Series #\(seriesId)" : "Novel Series #\(seriesId)"
    }

    private var resolvedAuthor: PixivUser? {
        kind == .manga ? mangaDetail?.user : novelDetail?.user
    }

    private var resolvedCaption: String {
        let raw = kind == .manga ? (mangaDetail?.caption ?? "") : (novelDetail?.caption ?? "")
        return NovelTextMetadataHelper.cleanSynopsis(from: raw)
    }

    private var coverURL: String? {
        switch kind {
        case .manga:
            guard let first = mangaIllusts.first else { return nil }
            let url = first.imageUrls.large.isEmpty ? first.imageUrls.medium : first.imageUrls.large
            return url.isEmpty ? nil : url
        case .novel:
            guard let first = novels.first else { return nil }
            let url = first.imageUrls.large.isEmpty ? first.imageUrls.medium : first.imageUrls.large
            return url.isEmpty ? nil : url
        }
    }

    private var lastReadNovelEntry: PixivNovel? {
        guard kind == .novel, !novels.isEmpty else { return nil }
        let scope = appState.runtime.auth.activeScopeSnapshot
        guard let entry = NovelSeriesResumeStore.shared.lastReadEntry(forSeriesId: seriesId, scope: scope) else {
            return nil
        }
        return novels.first { $0.id == entry.novelId }
    }

    var body: some View {
        Group {
            if isLoadingInitial && mangaIllusts.isEmpty && novels.isEmpty {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(resolvedTitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvasBackground)
            } else if let errorMessage, mangaIllusts.isEmpty && novels.isEmpty {
                ContentUnavailableView {
                    Label(appState.l10n("load_failed", fallback: "加载失败"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button(appState.l10n("retry", fallback: "重试")) {
                        Task { await loadSeries(reset: true) }
                    }
                    .buttonStyle(.glassProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvasBackground)
            } else {
                contentBody
            }
        }
        .navigationTitle(resolvedTitle)
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(kind)-\(seriesId)") {
            await loadSeries(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterLoadedSeriesForPolicyChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            refilterLoadedSeriesForPolicyChange()
        }
    }

    // MARK: - Main Content Body

    @ViewBuilder
    private var contentBody: some View {
        switch kind {
        case .manga:
            MacWaterfallCollectionView(
                illusts: mangaIllusts,
                isLoadingMore: isLoadingMore,
                allowAI: true,
                enableAIFilter: false,
                headerView: AnyView(
                    seriesHeaderCard
                        .padding(.horizontal, 18)
                        .padding(.top, 16)
                        .padding(.bottom, 8)
                        .environmentObject(appState)
                ),
                onReachEnd: nextURL != nil ? { Task { await loadSeries(reset: false) } } : nil,
                onAction: handleMangaAction
            )
            .background(canvasBackground)

        case .novel:
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    seriesHeaderCard

                    if novels.isEmpty {
                        Text(appState.l10n("empty_meow", fallback: "这里什么也没有喵"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                    } else {
                        MacNovelCardGridView(
                            novels: novels,
                            isLoadingMore: isLoadingMore,
                            enableAIFilter: false,
                            onReachEnd: nextURL != nil ? { Task { await loadSeries(reset: false) } } : nil,
                            onAction: handleNovelAction
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .background(canvasBackground)
        }
    }

    // MARK: - Series Header Card

    private var seriesHeaderCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                if let coverURL {
                    MacAsyncImageView(urlString: coverURL, maxPixelSize: 420, contentMode: .fill)
                        .frame(width: 96, height: 132)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                        )
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                        Image(systemName: kind == .manga ? "books.vertical" : "book.closed")
                            .font(.title)
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 96, height: 132)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Label(
                            kind == .manga
                                ? appState.l10n("manga_series", fallback: "漫画系列")
                                : appState.l10n("novel_series", fallback: "小说系列"),
                            systemImage: kind == .manga ? "books.vertical" : "book.closed"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())

                        if let detail = novelDetail {
                            Text(detail.isConcluded
                                 ? appState.l10n("series_concluded", fallback: "已完结")
                                 : appState.l10n("series_ongoing", fallback: "连载中"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(detail.isConcluded ? Color.green : Color.orange)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background((detail.isConcluded ? Color.green : Color.orange).opacity(0.14), in: Capsule())
                        }

                        Spacer(minLength: 4)

                        // Watchlist button ONLY rendered once initial watchlistAdded state has resolved!
                        if let isWatched = watchlistAdded {
                            watchlistButton(isWatched: isWatched)
                        }
                    }

                    MacTranslatedText(resolvedTitle, priority: .critical)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)

                    if let author = resolvedAuthor, author.id > 0 {
                        Button { openAuthor(author) } label: {
                            HStack(spacing: 8) {
                                MacAsyncImageView(urlString: author.profileImageUrls.medium, maxPixelSize: 96, contentMode: .fill)
                                    .frame(width: 24, height: 24)
                                    .clipShape(Circle())
                                Text(author.name.isEmpty ? "#\(author.id)" : author.name)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    metadataRow

                    if let resumeNovel = lastReadNovelEntry {
                        Button { openNovel(resumeNovel, newWindow: false) } label: {
                            Label(
                                "\(appState.l10n("continue_reading", fallback: "继续阅读"))：\(resumeNovel.title)",
                                systemImage: "play.circle.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        }
                        .buttonStyle(.glassProminent)
                        .controlSize(.small)
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !resolvedCaption.isEmpty {
                Divider().opacity(0.3)
                MacTranslatedText(resolvedCaption, priority: .high, isLongText: true)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(18)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func watchlistButton(isWatched: Bool) -> some View {
        Button {
            Task { await toggleWatchlist(targetAdded: !isWatched) }
        } label: {
            HStack(spacing: 5) {
                if isUpdatingWatchlist {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: isWatched ? "checkmark.circle.fill" : "plus.circle")
                        .font(.caption.weight(.semibold))
                }
                Text(isWatched
                     ? appState.l10n("watchlist_added", fallback: "已追更")
                     : appState.l10n("watchlist_add", fallback: "加入追更"))
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(isWatched ? Color.primary : Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isWatched
                    ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08))
                    : Color.accentColor,
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .disabled(isUpdatingWatchlist)
    }

    private var metadataRow: some View {
        HStack(spacing: 14) {
            let episodeCount = kind == .manga
                ? mangaIllusts.count
                : max(novelDetail?.contentCount ?? 0, novels.count)
            Label("\(episodeCount) \(appState.l10n("episodes_unit", fallback: "话"))", systemImage: "list.number")

            if let detail = novelDetail, detail.totalCharacterCount > 0 {
                Label(
                    String(format: appState.l10n("novel_word_count_format", fallback: "%d 字"), detail.totalCharacterCount),
                    systemImage: "doc.text"
                )
            }

            Button {
                let urlString = kind == .manga
                    ? "https://www.pixiv.net/user/\(resolvedAuthor?.id ?? 0)/series/\(seriesId)"
                    : "https://www.pixiv.net/novel/series/\(seriesId)"
                if let url = URL(string: urlString) {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label(appState.l10n("open_in_browser", fallback: "在浏览器打开"), systemImage: "safari")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }

    // MARK: - Networking & Actions

    private func loadSeries(reset: Bool) async {
        if reset {
            fetchGeneration &+= 1
            isLoadingInitial = true
            isLoadingMore = false
            errorMessage = nil
            watchlistAdded = nil
        } else {
            guard !isLoadingMore, let next = nextURL, !next.isEmpty else { return }
            isLoadingMore = true
        }

        let expectedGen = fetchGeneration
        let rt = appState.runtime
        let api = rt.api

        do {
            switch kind {
            case .manga:
                let resp = try await api.getIllustSeries(seriesId: seriesId, nextURL: reset ? nil : nextURL)
                guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
                let filtered = await rt.filterMuted(resp.illusts, allowAI: true)
                guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
                mangaDetail = resp.illustSeriesDetail
                if reset {
                    mangaIllusts = filtered
                    watchlistAdded = resp.illustSeriesDetail.watchlistAdded
                } else {
                    let seen = Set(mangaIllusts.map(\.id))
                    mangaIllusts.append(contentsOf: filtered.filter { !seen.contains($0.id) })
                }
                nextURL = resp.nextUrl

            case .novel:
                let resp = try await api.getNovelSeries(seriesId: seriesId, nextURL: reset ? nil : nextURL)
                guard !Task.isCancelled, expectedGen == fetchGeneration else { return }
                let visible = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: true, runtime: rt)
                novelDetail = resp.novelSeriesDetail
                if reset {
                    novels = visible
                    watchlistAdded = resp.novelSeriesDetail.watchlistAdded
                } else {
                    let seen = Set(novels.map(\.id))
                    novels.append(contentsOf: visible.filter { !seen.contains($0.id) })
                }
                nextURL = resp.nextUrl
            }
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            guard expectedGen == fetchGeneration else { return }
            if reset { errorMessage = error.localizedDescription }
            else { appState.showToast(error.localizedDescription, isError: true) }
        }

        if expectedGen == fetchGeneration {
            isLoadingInitial = false
            isLoadingMore = false
        }
    }

    private func refilterLoadedSeriesForPolicyChange() {
        let rt = appState.runtime
        switch kind {
        case .manga:
            guard !mangaIllusts.isEmpty else { return }
            let snapshot = mangaIllusts
            let expectedGen = fetchGeneration
            Task {
                let filtered = await rt.filterMuted(snapshot, allowAI: true)
                await MainActor.run {
                    guard expectedGen == fetchGeneration else { return }
                    mangaIllusts = filtered
                }
            }
        case .novel:
            guard !novels.isEmpty else { return }
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: true, runtime: rt)
        }
    }

    private func toggleWatchlist(targetAdded: Bool) async {
        guard !isUpdatingWatchlist else { return }
        if !appState.isDemoMode && appState.activeAccount == nil {
            appState.showToast(appState.l10n("please_login_first", fallback: "请先登录 Pixiv 账号"), isError: true)
            return
        }
        isUpdatingWatchlist = true
        defer { isUpdatingWatchlist = false }
        do {
            switch kind {
            case .manga:
                try await appState.runtime.api.toggleWatchlistManga(seriesId: seriesId, add: targetAdded)
                mangaDetail?.watchlistAdded = targetAdded
            case .novel:
                try await appState.runtime.api.toggleWatchlistNovel(seriesId: seriesId, add: targetAdded)
                novelDetail?.watchlistAdded = targetAdded
            }
            watchlistAdded = targetAdded
            appState.showToast(
                targetAdded
                    ? appState.l10n("watchlist_added_toast", fallback: "已加入追更列表")
                    : appState.l10n("watchlist_removed_toast", fallback: "已移出追更列表")
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func openAuthor(_ user: PixivUser) {
        guard user.id > 0 else { return }
        let mode: SubscriptionListMode = (kind == .novel) ? .novel : .illust
        if let windowNavigator {
            windowNavigator(.artist(userId: user.id, name: user.name, sourceMode: mode))
        } else {
            appState.openArtist(userId: user.id, name: user.name, sourceMode: mode)
        }
    }

    private func openNovel(_ novel: PixivNovel, newWindow: Bool) {
        if !newWindow, let windowNavigator {
            windowNavigator(.novel(id: novel.id, title: novel.title))
        } else {
            appState.openNovel(novel, forceNewWindow: newWindow)
        }
    }

    private func handleMangaAction(_ action: MacArtworkCardAction) {
        switch action {
        case let .open(illust, openInNewWindow):
            if !openInNewWindow, let windowNavigator {
                windowNavigator(.illust(id: illust.id, title: illust.title, initialPageIndex: 0))
            } else {
                appState.openIllust(illust, forceNewWindow: openInNewWindow)
            }
        case let .openArtist(userId, name):
            if let windowNavigator {
                windowNavigator(.artist(userId: userId, name: name, sourceMode: .illust))
            } else {
                appState.openArtist(userId: userId, name: name, sourceMode: .illust)
            }
        default:
            appState.handleArtworkAction(
                action,
                onBookmarkChanged: { illustId, newState in
                    if let idx = mangaIllusts.firstIndex(where: { $0.id == illustId }) {
                        mangaIllusts[idx].isBookmarked = newState
                    }
                },
                onMuted: { removedId in
                    mangaIllusts.removeAll { $0.id == removedId || $0.user.id == removedId }
                }
            )
        }
    }

    private func handleNovelAction(_ action: MacNovelCardAction) {
        switch action {
        case let .open(novel, openInNewWindow):
            openNovel(novel, newWindow: openInNewWindow)
        case let .openArtist(userId, name):
            if let windowNavigator {
                windowNavigator(.artist(userId: userId, name: name, sourceMode: .novel))
            } else {
                appState.openArtist(userId: userId, name: name, sourceMode: .novel)
            }
        case let .openSeries(id, title):
            guard id != seriesId else { return }
            if let windowNavigator {
                windowNavigator(.novelSeries(id: id, title: title))
            } else {
                appState.openNovelSeries(id: id, title: title)
            }
        default:
            appState.handleNovelAction(action) { novelId, newState in
                if let idx = novels.firstIndex(where: { $0.id == novelId }) {
                    novels[idx].isBookmarked = newState
                }
            }
        }
    }
}
