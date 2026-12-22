import AppKit
import PixAPCore
import SwiftUI

/// Visual 3-up / cover series grid for Bookmarks → 追更 (`全部 / 漫画 / 小说`).
struct MacBookmarksWatchlistView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct WatchlistCoverItem: Equatable {
        let url: String
        let decision: ContentFilterDecision
        let seed: Int
    }

    @State private var watchlistFilter: MacWatchlistFilter = .all
    @State private var mangaSeries: [PixivWatchlistMangaSeries] = []
    @State private var novelSeries: [PixivNovelWatchlistItem] = []
    @State private var mangaSeriesCovers: [Int: [WatchlistCoverItem]] = [:]
    @State private var loadingSeriesPreviewIds: Set<Int> = []
    @State private var mangaWatchNextURL: String?
    @State private var novelWatchNextURL: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var hasLoaded = false
    @State private var fetchGen: UInt64 = 0
    @State private var fetchTask: Task<Void, Never>?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }

    private var visibleMangaSeries: [PixivWatchlistMangaSeries] {
        watchlistFilter == .novel ? [] : mangaSeries
    }

    private var visibleNovelSeries: [PixivNovelWatchlistItem] {
        watchlistFilter == .manga ? [] : novelSeries
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(MacWatchlistFilter.allCases) { filter in
                    MacFeedPillButton(title: filter.title(language: lang), isSelected: watchlistFilter == filter) {
                        guard watchlistFilter != filter else { return }
                        withAnimation(.easeInOut(duration: 0.18)) { watchlistFilter = filter }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            if isLoading && mangaSeries.isEmpty && novelSeries.isEmpty {
                VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, mangaSeries.isEmpty && novelSeries.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text(errorMessage).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                    Button(l10n("retry", fallback: "重试")) { fetchWatchlist(reset: true) }.buttonStyle(.glass)
                    Spacer()
                }
                .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hasLoaded && visibleMangaSeries.isEmpty && visibleNovelSeries.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "tray").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text(l10n("empty_state_meow", fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 340, maximum: 500), spacing: 16)],
                        spacing: 16
                    ) {
                        ForEach(visibleMangaSeries) { item in
                            mangaWatchlistCard(item)
                                .onAppear {
                                    loadMangaSeriesCoversIfNeeded(seriesId: item.id, fallbackURL: item.url)
                                    if item.id == visibleMangaSeries.last?.id, mangaWatchNextURL != nil {
                                        fetchWatchlist(reset: false)
                                    }
                                }
                        }
                        ForEach(visibleNovelSeries) { item in
                            novelWatchlistCard(item)
                                .onAppear {
                                    if item.id == visibleNovelSeries.last?.id, novelWatchNextURL != nil {
                                        fetchWatchlist(reset: false)
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 24)

                    if isLoadingMore {
                        ProgressView().controlSize(.small).padding(.vertical, 12)
                    }
                }
            }
        }
        .onAppear {
            if !hasLoaded && !isLoading { fetchWatchlist(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
        .onChange(of: appState.refreshRevision) { _, _ in fetchWatchlist(reset: true) }
        .onChange(of: appState.activeAccount?.userId) { _, _ in resetAndReload() }
        .onChange(of: appState.isDemoMode) { _, _ in resetAndReload() }
    }

    // MARK: - Series Cards

    private func fallbackMaskDecision(maskText: String?) -> ContentFilterDecision {
        let masked = !(maskText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard masked else { return .show }
        let raw = appState.runtime.settings.evaluateContentFilter(
            isR18: true, isR18G: false, isSpoiler: false, isAI: false, allowAI: true
        )
        return raw == .hide ? .replace : raw
    }

    private func mangaWatchlistCard(_ series: PixivWatchlistMangaSeries) -> some View {
        let fallbackDecision = fallbackMaskDecision(maskText: series.maskText)
        let thumbs: [WatchlistCoverItem] = mangaSeriesCovers[series.id] ?? (series.url.map {
            [WatchlistCoverItem(url: $0, decision: fallbackDecision, seed: series.id)]
        } ?? [])
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { idx in
                    ZStack {
                        Rectangle().fill(colorScheme == .dark ? Color(white: 0.11) : Color.primary.opacity(0.05))
                        if thumbs.indices.contains(idx), !thumbs[idx].url.isEmpty {
                            let item = thumbs[idx]
                            Group {
                                if item.decision == .replace {
                                    Color.clear
                                } else {
                                    MacAsyncImageView(urlString: item.url, maxPixelSize: 360, contentMode: .fill)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .macContentFilterOverlay(decision: item.decision, seed: item.seed)
                        } else if idx == 0 && thumbs.isEmpty {
                            Image(systemName: "books.vertical").font(.title3).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 128)
                    .clipped()
                }
            }
            seriesCardFooter(
                title: series.title,
                badge: l10n("home_tab_manga", fallback: "漫画"),
                user: series.user,
                count: series.publishedContentCount,
                updated: String(series.lastPublishedContentTimestamp.prefix(10))
            )
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.07), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { appState.openMangaSeries(id: series.id, title: series.title) }
    }

    private func novelWatchlistCard(_ series: PixivNovelWatchlistItem) -> some View {
        let cover = series.url ?? ""
        let coverDecision = fallbackMaskDecision(maskText: series.maskText)
        return VStack(spacing: 0) {
            ZStack {
                if coverDecision == .replace {
                    Color.clear
                } else if !cover.isEmpty {
                    MacAsyncImageView(urlString: cover, maxPixelSize: 480, contentMode: .fill)
                        .blur(radius: 14)
                        .scaleEffect(1.1)
                        .overlay(Color.black.opacity(0.32))
                    MacAsyncImageView(urlString: cover, maxPixelSize: 360, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.vertical, 10)
                } else {
                    Rectangle().fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
                    Image(systemName: "book.closed").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(height: 128)
            .clipped()
            .macContentFilterOverlay(decision: coverDecision, seed: series.id)

            seriesCardFooter(
                title: series.title,
                badge: l10n("home_tab_novel", fallback: "小说"),
                user: series.user,
                count: series.publishedContentCount,
                updated: String(series.lastPublishedContentDatetime.prefix(10))
            )
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.07), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { appState.openNovelSeries(id: series.id, title: series.title) }
    }

    private func seriesCardFooter(
        title: String,
        badge: String,
        user: PixivUser?,
        count: Int,
        updated: String
    ) -> some View {
        HStack(spacing: 10) {
            if let user, user.id > 0 {
                Button { appState.openArtist(userId: user.id, name: user.name) } label: {
                    MacAsyncImageView(urlString: user.profileImageUrls.medium, maxPixelSize: 120, contentMode: .fill)
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
                }
                HStack(spacing: 6) {
                    if let name = user?.name, !name.isEmpty { Text(name).lineLimit(1) }
                    if count > 0 { Text("· \(count) \(l10n("series_episodes_unit", fallback: "话"))") }
                    if !updated.isEmpty { Text("· \(updated)") }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Fetching

    private func resetAndReload() {
        fetchTask?.cancel()
        mangaSeries = []; novelSeries = []; mangaSeriesCovers = [:]; loadingSeriesPreviewIds = []
        mangaWatchNextURL = nil; novelWatchNextURL = nil; hasLoaded = false; errorMessage = nil
        fetchWatchlist(reset: true)
    }

    private func fetchWatchlist(reset: Bool) {
        if reset {
            fetchTask?.cancel(); fetchGen &+= 1; isLoading = true; isLoadingMore = false; errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, (mangaWatchNextURL != nil || novelWatchNextURL != nil) else { return }
            isLoadingMore = true
        }
        let gen = fetchGen
        let mCursor = reset ? nil : mangaWatchNextURL; let nCursor = reset ? nil : novelWatchNextURL
        let fetchM = reset || mCursor != nil; let fetchN = reset || nCursor != nil
        let rt = appState.runtime; let expected = rt.auth.activeScopeSnapshot

        fetchTask = Task {
            async let mRes: PixivWatchlistMangaResponse? = fetchM
                ? (try? await rt.api.getWatchlistManga(nextURL: mCursor, expectedScope: expected)) : nil
            async let nRes: PixivNovelWatchlistResponse? = fetchN
                ? (try? await rt.api.getWatchlistNovel(nextURL: nCursor, expectedScope: expected)) : nil
            let (mResp, nResp) = await (mRes, nRes)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard fetchGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                isLoading = false; isLoadingMore = false; hasLoaded = true
                if let mResp {
                    mangaWatchNextURL = (mResp.nextUrl?.isEmpty == false) ? mResp.nextUrl : nil
                    if reset { mangaSeries = mResp.series }
                    else { let seen = Set(mangaSeries.map(\.id)); mangaSeries.append(contentsOf: mResp.series.filter { !seen.contains($0.id) }) }
                }
                if let nResp {
                    novelWatchNextURL = (nResp.nextUrl?.isEmpty == false) ? nResp.nextUrl : nil
                    if reset { novelSeries = nResp.series }
                    else { let seen = Set(novelSeries.map(\.id)); novelSeries.append(contentsOf: nResp.series.filter { !seen.contains($0.id) }) }
                }
                if mResp == nil && nResp == nil && reset {
                    errorMessage = l10n("load_failed", fallback: "加载追更列表失败")
                }
            }
        }
    }

    private func loadMangaSeriesCoversIfNeeded(seriesId: Int, fallbackURL: String?) {
        guard mangaSeriesCovers[seriesId] == nil, !loadingSeriesPreviewIds.contains(seriesId) else { return }
        loadingSeriesPreviewIds.insert(seriesId)
        let gen = fetchGen; let rt = appState.runtime
        let fallbackMask = mangaSeries.first(where: { $0.id == seriesId })?.maskText
        Task {
            defer { Task { @MainActor in loadingSeriesPreviewIds.remove(seriesId) } }
            let resp = try? await rt.api.getIllustSeries(seriesId: seriesId)
            var items: [WatchlistCoverItem] = (resp?.illusts ?? []).prefix(3).map { illust in
                let raw = rt.evaluateContentFilter(for: illust, allowAI: true)
                let decision: ContentFilterDecision = raw == .hide ? .replace : raw
                let url = illust.imageUrls.squareMedium.isEmpty ? illust.imageUrls.medium : illust.imageUrls.squareMedium
                return WatchlistCoverItem(url: url, decision: decision, seed: illust.id)
            }
            if items.isEmpty, let fb = fallbackURL, !fb.isEmpty {
                let raw = await MainActor.run { fallbackMaskDecision(maskText: fallbackMask) }
                items = [WatchlistCoverItem(url: fb, decision: raw, seed: seriesId)]
            }
            await MainActor.run {
                guard fetchGen == gen else { return }
                mangaSeriesCovers[seriesId] = items
            }
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
