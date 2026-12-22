import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Home root view switching cleanly across the 4 media tabs:
/// Illust (`插画`), Manga (`漫画`), Novel (`小说`), and Artist (`画师`).
struct MacHomeView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立 AMOLED 开关。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        Group {
            switch appState.homeTab {
            case .illust:
                MacHomeIllustTabView()
            case .manga:
                MacHomeMangaTabView()
            case .novel:
                MacHomeNovelTabView()
            case .artist:
                MacHomeArtistsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground)
    }
}

// MARK: - Shared Home Helpers

enum MacHomeFeedMode: Int, CaseIterable, Identifiable {
    case recommended = 0
    case newest = 1
    var id: Int { rawValue }
}

/// Single-layer Liquid Glass segmented capsule toggle (`推荐 | 最新`).
struct MacHomeModeToggleBar: View {
    @Binding var mode: MacHomeFeedMode
    let recommendedTitle: String
    let newestTitle: String
    let onSelect: (MacHomeFeedMode) -> Void

    var body: some View {
        HStack(spacing: 4) {
            modeButton(.recommended, title: recommendedTitle)
            modeButton(.newest, title: newestTitle)
        }
        .padding(3)
        .glassEffect(.regular, in: .capsule)
    }

    private func modeButton(_ target: MacHomeFeedMode, title: String) -> some View {
        let active = mode == target
        return Button {
            guard mode != target else { return }
            withAnimation(.spring(duration: 0.24, bounce: 0.12)) {
                mode = target
            }
            onSelect(target)
        } label: {
            Text(title)
                .font(.system(size: 13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .padding(.vertical, 5.5)
                .background(
                    active ? Color.accentColor : Color.clear,
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

struct MacHomeStatusCanvas: View {
    let isLoading: Bool
    let errorMessage: String?
    let language: AppLanguage
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView()
                Text(PixAPL10n.text("loading", language: language, fallback: "加载中…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let errorMessage {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button(PixAPL10n.text("retry", language: language, fallback: "重试"), action: onRetry)
                    .buttonStyle(.glassProminent)
            } else {
                Text(PixAPL10n.text("empty_state_generic", language: language, fallback: "这里什么也没有喵"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button(PixAPL10n.text("refresh", language: language, fallback: "刷新"), action: onRetry)
                    .buttonStyle(.glass)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shared pure-Swift novel content & mute filter reused across Home and Ranking views.
enum MacHomeNovelFilter {
    private static let spoilerKeywords = [
        "ネタバレ", "spoiler", "剧透", "劇透", "スポイラー", "스포일러", "バレ注意", "ネタバレ注意",
    ]

    static func filterNovels(_ novels: [PixivNovel], allowAI: Bool, runtime: PixAPRuntime) -> [PixivNovel] {
        let settings = runtime.settings
        let mute = runtime.muteStore.snapshot()
        return novels.filter { novel in
            guard !novel.isMuted, !mute.isUserMuted(userId: novel.user.id) else { return false }
            if mute.isNovelMuted(title: novel.title, seriesTitle: novel.series.title, caption: novel.caption) {
                return false
            }
            if novel.tags.contains(where: { mute.isTagMuted(name: $0.name, translatedName: $0.translatedName) }) {
                return false
            }
            let isR18G = novel.xRestrict >= 2 || novel.tags.contains { tag in
                let lower = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return lower.hasPrefix("r-18g") || lower.hasPrefix("r18g")
            }
            let isR18 = isR18G || novel.isR18 || novel.tags.contains { tag in
                let lower = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return lower.hasPrefix("r-18") || lower.hasPrefix("r18")
            }
            let isSpoiler = novel.tags.contains { tag in
                let n = tag.name.lowercased()
                let t = tag.translatedName?.lowercased() ?? ""
                return spoilerKeywords.contains { n.contains($0) || t.contains($0) }
            }
            let decision = settings.evaluateContentFilter(
                isR18: isR18,
                isR18G: isR18G,
                isSpoiler: isSpoiler,
                isAI: novel.isAI,
                allowAI: allowAI
            )
            return decision != .hide
        }
    }
}

// MARK: - Home → Illust Tab

private struct MacHomeIllustTabView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var mode: MacHomeFeedMode = .recommended
    @State private var spotlights: [PixivSpotlightArticle] = []
    @State private var illusts: [PixivIllust] = []
    @State private var nextURLByMode: [MacHomeFeedMode: String?] = [:]
    @State private var cachedByMode: [MacHomeFeedMode: [PixivIllust]] = [:]
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?
    @State private var spotlightTask: Task<Void, Never>?

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        Group {
            if illusts.isEmpty {
                VStack(spacing: 0) {
                    illustHeaderView
                    MacHomeStatusCanvas(
                        isLoading: isLoading,
                        errorMessage: errorMessage,
                        language: lang,
                        onRetry: { loadFeed(reset: true) }
                    )
                }
            } else {
                MacWaterfallCollectionView(
                    illusts: illusts,
                    rankOffset: nil,
                    isLoadingMore: isLoadingMore,
                    allowAI: false,
                    headerView: AnyView(illustHeaderView),
                    onReachEnd: { loadFeed(reset: false) },
                    onAction: handleArtworkAction
                )
            }
        }
        .onAppear {
            if spotlights.isEmpty { loadSpotlights() }
            if illusts.isEmpty && !isLoading { loadFeed(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
            spotlightTask?.cancel()
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            cachedByMode.removeAll()
            loadSpotlights()
            loadFeed(reset: true)
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            refilterCachedIllusts()
            loadSpotlights()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            cachedByMode.removeAll()
            nextURLByMode.removeAll()
            loadSpotlights()
            loadFeed(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterCachedIllusts()
        }
    }

    private var illustHeaderView: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !spotlights.isEmpty {
                spotlightStrip
            }

            HStack {
                MacHomeModeToggleBar(
                    mode: $mode,
                    recommendedTitle: PixAPL10n.text("recommend", language: lang, fallback: "推荐"),
                    newestTitle: PixAPL10n.text("home_tab_newest", language: lang, fallback: "最新")
                ) { next in
                    switchMode(to: next)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // 用户决策：切换推荐/最新时保留顶部 Pixivision 亮点特辑条常驻显示，避免页面跳动丢失入口。
    private var spotlightStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(PixAPL10n.text("spotlight", language: lang, fallback: "亮点"))
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(spotlights) { article in
                        spotlightCard(article)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func spotlightCard(_ article: PixivSpotlightArticle) -> some View {
        Button {
            appState.openSpotlight(articleId: String(article.id), title: article.title)
        } label: {
            ZStack(alignment: .bottomLeading) {
                MacAsyncImageView(urlString: article.thumbnail, maxPixelSize: 640, contentMode: .fill)
                    .frame(width: 260, height: 148)
                    .clipped()

                LinearGradient(
                    colors: [.clear, .black.opacity(0.28), .black.opacity(0.82)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    if let badge = article.subcategoryLabel ?? article.category, !badge.isEmpty {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    Text(article.pureTitle ?? article.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(11)
            }
            .frame(width: 260, height: 148)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
            )
        }
        .buttonStyle(.plain)
    }

    private func switchMode(to next: MacHomeFeedMode) {
        fetchTask?.cancel()
        if let cached = cachedByMode[next], !cached.isEmpty {
            illusts = cached
            isLoading = false
            isLoadingMore = false
            errorMessage = nil
            return
        }
        illusts = []
        loadFeed(reset: true)
    }

    private func loadSpotlights() {
        spotlightTask?.cancel()
        let runtime = appState.runtime
        spotlightTask = Task { @MainActor in
            if let resp = try? await runtime.api.getSpotlightArticles(), !Task.isCancelled {
                spotlights = resp.spotlightArticles
            }
        }
    }

    private func loadFeed(reset: Bool) {
        let activeMode = mode
        if reset {
            fetchTask?.cancel()
            fetchGeneration &+= 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURLByMode[activeMode] ?? nil, !cursor.isEmpty else {
                return
            }
            isLoadingMore = true
        }

        let gen = fetchGeneration
        let cursor = reset ? nil : (nextURLByMode[activeMode] ?? nil)
        let runtime = appState.runtime

        fetchTask = Task { @MainActor in
            do {
                let resp: PixivIllustsResponse = activeMode == .recommended
                    ? try await runtime.api.getRecommend(nextURL: cursor)
                    : try await runtime.api.getNewIllusts(contentType: "illust", nextURL: cursor)
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                let visible = await runtime.filterMuted(resp.illusts, allowAI: false)
                guard !Task.isCancelled, gen == fetchGeneration else { return }

                isLoading = false
                isLoadingMore = false
                nextURLByMode[activeMode] = resp.nextUrl
                if reset {
                    illusts = visible
                } else {
                    let seen = Set(illusts.map(\.id))
                    illusts.append(contentsOf: visible.filter { !seen.contains($0.id) })
                }
                cachedByMode[activeMode] = illusts
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                if illusts.isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func refilterCachedIllusts() {
        let runtime = appState.runtime
        Task { @MainActor in
            let filtered = await runtime.filterMuted(illusts, allowAI: false)
            if filtered != illusts {
                illusts = filtered
                cachedByMode[mode] = filtered
            }
        }
    }

    private func handleArtworkAction(_ action: MacArtworkCardAction) {
        appState.handleArtworkAction(
            action,
            onBookmarkChanged: { illustId, bookmarked in
                for idx in illusts.indices where illusts[idx].id == illustId {
                    illusts[idx].isBookmarked = bookmarked
                }
                cachedByMode[mode] = illusts
            },
            onMuted: { mutedId in
                illusts.removeAll { $0.id == mutedId || $0.user.id == mutedId }
                cachedByMode[mode] = illusts
            }
        )
    }
}
