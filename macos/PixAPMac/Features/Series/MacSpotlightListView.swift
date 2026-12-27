import AppKit
import PixAPCore
import SwiftUI

// MARK: - Pixivision Spotlight Paginated Issue List ("更多 ›" from Home Spotlight)

/// Clean 2-column / adaptive paginated Pixivision Spotlight catalog matching iOS `SpotlightListViewController`.
/// Displays semantic category badges pinned top-leading over 16:9 covers, `Category · Date` accent meta,
/// parsed headline/subtitle, infinite pagination, refresh, and direct navigation to `MacSpotlightArticleView`.
struct MacSpotlightListView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator

    @State private var articles: [PixivSpotlightArticle] = []
    @State private var nextURL: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var fetchGeneration: UInt64 = 0
    @State private var fetchTask: Task<Void, Never>?
    @State private var hoveredArticleId: Int?

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    private var cardSurface: Color {
        colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor)
    }

    private let gridColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 250, maximum: 320), spacing: 16),
    ]

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            contentBody
        }
        .navigationTitle(PixAPL10n.text("spotlight", language: lang, fallback: "亮点特辑"))
        .onAppear {
            if !hasLoaded && !isLoading {
                loadArticles(reset: true)
            }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            loadArticles(reset: true)
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            loadArticles(reset: true)
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading && articles.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text(PixAPL10n.text("loading", language: lang, fallback: "加载中…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, articles.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(errorMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) {
                    loadArticles(reset: true)
                }
                .buttonStyle(.glassProminent)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if hasLoaded && articles.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.system(size: 32, weight: .light))
                    .foregroundStyle(.secondary)
                Text(PixAPL10n.text("profile_empty_section_meow", language: lang, fallback: "这里什么也没有喵"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(PixAPL10n.text("refresh", language: lang, fallback: "刷新")) {
                    loadArticles(reset: true)
                }
                .buttonStyle(.glass)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(articles) { article in
                        spotlightListCard(article)
                            .onAppear {
                                if article.id == articles.last?.id,
                                   let nextURL, !nextURL.isEmpty,
                                   !isLoading, !isLoadingMore {
                                    loadArticles(reset: false)
                                }
                            }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)

                if isLoadingMore {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.bottom, 22)
                }
            }
        }
    }

    private func spotlightListCard(_ article: PixivSpotlightArticle) -> some View {
        let style = MacSpotlightBadgeStyle.resolve(for: article)
        let parsed = MacSpotlightBadgeStyle.parseTitles(for: article)
        let pub = article.shortPublishDate
        let isHovered = hoveredArticleId == article.id
        let articleURL = article.articleUrl.isEmpty ? "https://www.pixivision.net/a/\(article.id)" : article.articleUrl

        return Button {
            if NSEvent.modifierFlags.contains(.command), let url = URL(string: articleURL) {
                NSWorkspace.shared.open(url)
            } else {
                openArticle(article)
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .aspectRatio(1.0 / 0.56, contentMode: .fit)
                        .overlay {
                            MacAsyncImageView(urlString: article.thumbnail, maxPixelSize: 720, contentMode: .fill)
                        }
                        .clipped()

                    MacTranslatedText(style.label, priority: .normal, debounceMs: 30)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .frame(height: 20)
                        .background(style.color.opacity(0.92), in: Capsule())
                        .padding(.top, 10)
                        .padding(.leading, 10)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if !pub.isEmpty {
                        Text(pub)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    MacTranslatedText(parsed.headline, priority: .normal, debounceMs: 30)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let subtitle = parsed.subtitle, !subtitle.isEmpty {
                        MacTranslatedText(subtitle, priority: .normal, debounceMs: 30)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 82, alignment: .topLeading)
            }
            .background(cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.65) : style.color.opacity(colorScheme == .dark ? 0.28 : 0.22),
                        lineWidth: isHovered ? 1.2 : 0.85
                    )
            )
            .shadow(color: .black.opacity(isHovered ? (colorScheme == .dark ? 0.38 : 0.14) : (colorScheme == .dark ? 0.22 : 0.06)), radius: isHovered ? 11 : 8, y: isHovered ? 5 : 3)
            .offset(y: isHovered ? -2 : 0)
            .animation(.easeOut(duration: 0.16), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredArticleId = article.id }
            else if hoveredArticleId == article.id { hoveredArticleId = nil }
        }
        .contextMenu {
            Button {
                openArticle(article)
            } label: {
                Label(PixAPL10n.text("open", language: lang, fallback: "打开"), systemImage: "sparkles.rectangle.stack")
            }
            if let url = URL(string: articleURL) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label(PixAPL10n.text("open_in_browser", language: lang, fallback: "在浏览器中打开"), systemImage: "safari")
                }
            }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(articleURL, forType: .string)
                appState.showToast(PixAPL10n.text("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(PixAPL10n.text("copy_link", language: lang, fallback: "复制链接"), systemImage: "link")
            }
        }
    }

    private func openArticle(_ article: PixivSpotlightArticle) {
        let articleId = String(article.id)
        if let windowNavigator {
            windowNavigator(.spotlight(articleId: articleId, title: article.title))
        } else {
            appState.openSpotlight(articleId: articleId, title: article.title)
        }
    }

    private func loadArticles(reset: Bool) {
        if reset {
            fetchTask?.cancel()
            fetchGeneration &+= 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURL, !cursor.isEmpty else { return }
            isLoadingMore = true
        }

        let gen = fetchGeneration
        let cursor = reset ? nil : nextURL
        let runtime = appState.runtime

        fetchTask = Task { @MainActor in
            do {
                let resp = try await runtime.api.getSpotlightArticles(nextURL: cursor)
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                hasLoaded = true
                nextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil

                if reset {
                    var seen = Set<Int>()
                    articles = resp.spotlightArticles.filter { seen.insert($0.id).inserted }
                } else {
                    var seen = Set(articles.map(\.id))
                    let appended = resp.spotlightArticles.filter { seen.insert($0.id).inserted }
                    if !appended.isEmpty {
                        articles.append(contentsOf: appended)
                    }
                }
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                hasLoaded = true
                if articles.isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }
}
