import AppKit
import PixAPCore
import SwiftUI

// MARK: - Pixivision Spotlight Article Reader

/// Native macOS 26 editorial reader for Pixivision Spotlight articles fetched via `PixivisionClient`.
/// Renders hero cover, category & date badges, clickable tags, intro & translated description,
/// full editorial/interview blocks, featured artwork gallery cards, and collection roundups.
struct MacSpotlightArticleView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator

    let articleId: String
    let initialTitle: String?

    @State private var detail: PixivisionArticleDetail?
    @State private var isLoading = true
    @State private var showOriginal = false
    @State private var containerWidth: CGFloat = 960
    @State private var measuredAspectRatios: [Int: CGFloat] = [:]

    init(articleId: String, initialTitle: String? = nil) {
        self.articleId = articleId; self.initialTitle = initialTitle
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color { colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor) }
    private var cardBackground: Color { colorScheme == .dark ? Color(white: 0.08) : Color(nsColor: .controlBackgroundColor) }
    private var translationEnabled: Bool { !showOriginal }

    private var articleURLString: String {
        let trimmed = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return PixivisionClient.localizeArticleURL(trimmed, language: appState.language)
        }
        return "https://www.pixivision.net/\(appState.language.pixivisionPathSegment)/a/\(trimmed)"
    }

    private var rawTitle: String {
        if let t = detail?.title, !t.isEmpty { return t }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "Pixivision #\(articleId)"
    }

    private var resolvedTitle: String {
        if translationEnabled, let cached = MacTranslatedText.cachedSync(rawTitle) { return cached }
        return rawTitle
    }

    var body: some View {
        Group {
            if isLoading && detail == nil {
                VStack(spacing: MacLayoutTokens.detailStatusSpacing) {
                    ProgressView().controlSize(.large)
                    Text(initialTitle ?? "Pixivision #\(articleId)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(canvasBackground)
            } else if let detail, detail.loadFailed {
                VStack(spacing: MacLayoutTokens.detailStatusSpacing) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: MacLayoutTokens.detailStatusErrorIconSize, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(appState.l10n("load_failed", fallback: "加载失败"))
                        .font(.headline)
                    Text(appState.l10n("spotlight_load_failed_desc", fallback: "无法解析该 Pixivision 特辑，请在浏览器中查看或重试。"))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: MacLayoutTokens.detailStatusMessageMaxWidth)
                    HStack(spacing: 10) {
                        Button(appState.l10n("retry", fallback: "重试")) { Task { await loadArticle() } }.buttonStyle(.glass)
                        Button(appState.l10n("open_in_browser", fallback: "在浏览器打开"), action: openInBrowser).buttonStyle(.glass)
                    }
                }
                .padding(MacLayoutTokens.detailStatusErrorPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(canvasBackground)
            } else if let detail {
                articleScrollBody(detail)
            }
        }
        .navigationTitle(resolvedTitle)
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(articleId)") { await loadArticle() }
    }

    // MARK: - Editorial Scroll Body

    private func articleScrollBody(_ detail: PixivisionArticleDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroHeaderSection(detail)
                    .frame(maxWidth: .infinity, alignment: .center)

                if detail.isInterview && !detail.interviewBlocks.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(detail.interviewBlocks.enumerated()), id: \.offset) { _, block in
                            editorialBlockView(block)
                        }
                    }
                    .frame(maxWidth: 860, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }

                if !detail.works.isEmpty && !detail.isInterview {
                    featuredWorksGrid(detail.works)
                }

                if !detail.collectionArticles.isEmpty {
                    collectionArticlesSection(detail.collectionArticles)
                }
            }
            .frame(maxWidth: detail.isInterview ? 960 : 1360, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 100 { containerWidth = width }
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(canvasBackground)
    }

    // MARK: - iPad-Parity Layered Editorial Hero Header

    private func heroHeaderSection(_ detail: PixivisionArticleDetail) -> some View {
        let categoryStyle = MacSpotlightBadgeStyle.resolve(
            category: detail.category,
            subcategoryLabel: nil,
            title: detail.title,
            isCollection: !detail.collectionArticles.isEmpty,
            hasInterviewQA: detail.isInterview
        )
        let cardWidth = min(max(360, containerWidth - 64), 720)
        let coverWidth = min(max(cardWidth, containerWidth - 24), cardWidth + 136)
        let hasCover = detail.coverUrl?.isEmpty == false

        return VStack(spacing: 0) {
            if let cover = detail.coverUrl, !cover.isEmpty {
                ZStack(alignment: .bottom) {
                    MacAsyncImageView(urlString: cover, maxPixelSize: 1440, contentMode: .fill)
                        .frame(width: coverWidth, height: 292)
                        .clipped()
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.34)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 96)
                }
                .frame(width: coverWidth, height: 292)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                )
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(categoryStyle.brandPillText)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3.5)
                        .background(categoryStyle.color, in: Capsule())

                    if let publishDate = detail.publishDate, !publishDate.isEmpty {
                        Label(publishDate, systemImage: "calendar")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if TranslationService.shared.canTranslate {
                        Button { showOriginal.toggle() } label: {
                            Label(
                                translationEnabled ? appState.l10n("show_original", fallback: "原文") : appState.l10n("translate", fallback: "翻译"),
                                systemImage: "translate"
                            ).font(.caption.weight(.medium))
                        }.buttonStyle(.glass).controlSize(.small)
                    }
                    Button(action: openInBrowser) {
                        Label(appState.l10n("open_in_browser", fallback: "在浏览器打开"), systemImage: "safari")
                            .font(.caption.weight(.medium))
                    }.buttonStyle(.glass).controlSize(.small)
                }

                MacTranslatedText(rawTitle, priority: .critical, enabled: translationEnabled)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)

                if !detail.description.isEmpty {
                    MacTranslatedText(detail.description, priority: .high, isLongText: true, enabled: translationEnabled)
                        .font(.system(size: 14.5))
                        .lineSpacing(5)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                }

                if !detail.tags.isEmpty {
                    MacFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(detail.tags, id: \.self) { tag in
                            Button {
                                appState.searchQuery = tag; appState.selectedSection = .search; appState.submitSearch()
                            } label: {
                                MacTranslatedText(tag, prefix: "#", priority: .normal, debounceMs: 25, enabled: translationEnabled)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("#\(tag)")
                        }
                    }
                }
            }
            .padding(22)
            .frame(width: cardWidth, alignment: .leading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(categoryStyle.color)
                    .frame(height: 3.5)
                    .padding(.horizontal, 24)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(categoryStyle.color.opacity(colorScheme == .dark ? 0.30 : 0.22), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 16, y: 6)
            .padding(.top, hasCover ? -88 : 0)
        }
    }

    // MARK: - Editorial / Interview Blocks

    @ViewBuilder
    private func editorialBlockView(_ block: PixivisionInterviewBlock) -> some View {
        switch block.type {
        case "heading":
            if let text = block.text, !text.isEmpty {
                MacTranslatedText(text, priority: .high, enabled: translationEnabled)
                    .font(.title2.weight(.bold)).foregroundStyle(.primary).padding(.top, 8)
            }
        case "subheading":
            if let text = block.text, !text.isEmpty {
                MacTranslatedText(text, priority: .high, enabled: translationEnabled)
                    .font(.headline.weight(.semibold)).foregroundStyle(.primary).padding(.top, 4)
            }
        case "paragraph":
            if let text = block.text, !text.isEmpty {
                MacTranslatedText(text, priority: .high, isLongText: true, enabled: translationEnabled)
                    .font(.system(size: 15)).lineSpacing(6).foregroundStyle(.primary).textSelection(.enabled)
            }
        case "question":
            if let text = block.text, !text.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Text("Q").font(.caption.weight(.bold)).foregroundStyle(.white).frame(width: 24, height: 24).background(Color.accentColor, in: Circle())
                    MacTranslatedText(text, priority: .high, isLongText: true, enabled: translationEnabled)
                        .font(.system(size: 15, weight: .semibold)).lineSpacing(5).foregroundStyle(.primary).textSelection(.enabled)
                }.padding(.top, 6)
            }
        case "answer":
            if let text = block.text, !text.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    if let avatar = block.avatarUrl, !avatar.isEmpty {
                        MacAsyncImageView(urlString: avatar, maxPixelSize: 96, contentMode: .fill).frame(width: 34, height: 34).clipShape(Circle())
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        if let speaker = block.speakerName, !speaker.isEmpty { Text(speaker).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                        MacTranslatedText(text, priority: .high, isLongText: true, enabled: translationEnabled)
                            .font(.system(size: 15)).lineSpacing(6).foregroundStyle(.primary).textSelection(.enabled)
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

        case "profile":
            profileBlockCard(block)

        case "quote", "callout":
            VStack(alignment: .leading, spacing: 6) {
                if let title = block.title, !title.isEmpty {
                    MacTranslatedText(title, priority: .high, enabled: translationEnabled)
                        .font(.subheadline.weight(.semibold))
                }
                if let text = block.text, !text.isEmpty {
                    MacTranslatedText(text, priority: .high, isLongText: true, enabled: translationEnabled)
                        .font(.callout).lineSpacing(5).textSelection(.enabled)
                }
                if let cap = block.caption, !cap.isEmpty {
                    MacTranslatedText(cap, prefix: "— ", priority: .high, enabled: translationEnabled)
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor.opacity(0.65))
                    .frame(width: 3.5)
            }

        case "credit":
            if let text = block.text, !text.isEmpty {
                MacTranslatedText(text, priority: .normal, debounceMs: 30, enabled: translationEnabled)
                    .font(.caption).foregroundStyle(.secondary)
            }

        case "image":
            if let imageUrl = block.imageUrl, !imageUrl.isEmpty {
                let ratio = clampedAspectRatio(width: block.width, height: block.height, fallback: 16.0 / 9.0)
                VStack(spacing: 6) {
                    Color.clear
                        .aspectRatio(ratio, contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 520)
                        .overlay { MacAsyncImageView(urlString: imageUrl, maxPixelSize: 1400, contentMode: .fit) }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    if let cap = block.caption, !cap.isEmpty {
                        MacTranslatedText(cap, priority: .high, enabled: translationEnabled)
                            .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }

        case "pixiv_illust":
            if let illustId = block.illustId, illustId > 0 {
                featuredWorkCard(
                    id: illustId,
                    title: block.title ?? "",
                    authorName: block.authorName ?? "",
                    authorId: block.authorId ?? 0,
                    imageUrl: block.imageUrl,
                    avatarUrl: block.avatarUrl,
                    caption: block.caption,
                    aspectRatio: resolvedAspectRatio(id: illustId, width: block.width, height: block.height, imageUrl: block.imageUrl)
                )
                .frame(maxWidth: 520)
            }

        case "movie":
            if let videoUrl = block.videoUrl, let url = URL(string: videoUrl) {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.title)
                            .foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            if let title = block.title, !title.isEmpty {
                                MacTranslatedText(title, priority: .high, enabled: translationEnabled)
                                    .font(.subheadline.weight(.semibold))
                            } else {
                                Text("Video").font(.subheadline.weight(.semibold))
                            }
                            if let cap = block.caption, !cap.isEmpty {
                                MacTranslatedText(cap, priority: .high, enabled: translationEnabled)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            } else {
                                Text(videoUrl).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

        case "button":
            if let link = block.links?.first, let url = URL(string: link.url) {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.right")
                        MacTranslatedText(link.label, priority: .high, enabled: translationEnabled)
                    }
                    .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.glass)
            }

        case "article_card":
            if let nestedId = block.articleId, nestedId > 0 {
                collectionCardButton(
                    id: nestedId,
                    title: block.title ?? "Pixivision #\(nestedId)",
                    category: block.subcategoryLabel ?? block.category,
                    publishDate: block.publishDate,
                    thumbnailURL: block.imageUrl
                )
            }

        default:
            EmptyView()
        }
    }

    private func profileBlockCard(_ block: PixivisionInterviewBlock) -> some View {
        HStack(alignment: .top, spacing: 14) {
            if let avatar = block.avatarUrl, !avatar.isEmpty {
                MacAsyncImageView(urlString: avatar, maxPixelSize: 160, contentMode: .fill)
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(block.speakerName ?? "").font(.headline)
                    Spacer()
                    if let uid = block.userId, uid > 0 {
                        Button {
                            openArtist(userId: uid, name: block.speakerName)
                        } label: {
                            Label(appState.l10n("view_profile", fallback: "查看主页"), systemImage: "person.crop.circle")
                                .font(.caption)
                        }
                        .buttonStyle(.glass).controlSize(.small)
                    }
                }
                if let bio = block.bio, !bio.isEmpty {
                    MacTranslatedText(bio, priority: .high, isLongText: true, enabled: translationEnabled)
                        .font(.caption).foregroundStyle(.secondary).lineSpacing(4)
                }
            }
        }
        .padding(14)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Featured Works Balanced Waterfall & Collection Cards

    private func clampAspectRatio(_ ratio: CGFloat) -> CGFloat {
        min(max(ratio, 0.52), 1.85)
    }

    private func clampedAspectRatio(width: Int?, height: Int?, fallback: CGFloat = 1.0) -> CGFloat {
        guard let w = width, let h = height, w > 0, h > 0 else { return fallback }
        return clampAspectRatio(CGFloat(w) / CGFloat(h))
    }

    private func resolvedAspectRatio(id: Int, width: Int?, height: Int?, imageUrl: String?) -> CGFloat {
        if let measured = measuredAspectRatios[id] {
            return measured
        }
        if let w = width, let h = height, w > 0, h > 0 {
            return clampAspectRatio(CGFloat(w) / CGFloat(h))
        }
        if let url = imageUrl, !url.isEmpty,
           let cached = MacImageLoaderCache.shared.cachedImage(for: url, maxPixelSize: 900, isDemoMode: appState.isDemoMode),
           cached.size.width > 0, cached.size.height > 0 {
            return clampAspectRatio(cached.size.width / max(cached.size.height, 1))
        }
        return 1.0
    }

    private func recordMeasuredAspectRatio(for id: Int, size: CGSize) {
        guard id > 0, size.width > 0, size.height > 0 else { return }
        let clamped = clampAspectRatio(size.width / max(size.height, 1))
        if let existing = measuredAspectRatios[id], abs(existing - clamped) < 0.015 {
            return
        }
        measuredAspectRatios[id] = clamped
    }

    private func preseedMeasuredAspectRatios(from detail: PixivisionArticleDetail) {
        var seeded: [Int: CGFloat] = [:]
        let isDemo = appState.isDemoMode
        for work in detail.works {
            if let w = work.width, let h = work.height, w > 0, h > 0 {
                seeded[work.id] = clampAspectRatio(CGFloat(w) / CGFloat(h))
            } else if let url = work.imageUrl, !url.isEmpty,
                      let cached = MacImageLoaderCache.shared.cachedImage(for: url, maxPixelSize: 900, isDemoMode: isDemo),
                      cached.size.width > 0, cached.size.height > 0 {
                seeded[work.id] = clampAspectRatio(cached.size.width / max(cached.size.height, 1))
            }
        }
        for block in detail.interviewBlocks where block.type == "pixiv_illust" {
            guard let id = block.illustId, id > 0, seeded[id] == nil else { continue }
            if let w = block.width, let h = block.height, w > 0, h > 0 {
                seeded[id] = clampAspectRatio(CGFloat(w) / CGFloat(h))
            } else if let url = block.imageUrl, !url.isEmpty,
                      let cached = MacImageLoaderCache.shared.cachedImage(for: url, maxPixelSize: 900, isDemoMode: isDemo),
                      cached.size.width > 0, cached.size.height > 0 {
                seeded[id] = clampAspectRatio(cached.size.width / max(cached.size.height, 1))
            }
        }
        measuredAspectRatios = seeded
    }

    private func balancedWorkColumns(_ works: [PixivisionWork], columnCount: Int) -> [[PixivisionWork]] {
        let count = max(1, columnCount)
        var columns = Array(repeating: [PixivisionWork](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for work in works {
            let target = heights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let ratio = resolvedAspectRatio(id: work.id, width: work.width, height: work.height, imageUrl: work.imageUrl)
            columns[target].append(work)
            heights[target] += (1.0 / ratio) + 0.34
        }
        return columns
    }

    private func featuredWorksGrid(_ works: [PixivisionWork]) -> some View {
        let columnCount: Int = {
            if containerWidth >= 1080 { return 4 }
            if containerWidth >= 780 { return 3 }
            if containerWidth >= 480 { return 2 }
            return 1
        }()
        let distributed = balancedWorkColumns(works, columnCount: columnCount)
        return VStack(alignment: .leading, spacing: 12) {
            Text(appState.l10n("spotlight_featured_works", fallback: "精选作品"))
                .font(.title3.weight(.bold))

            HStack(alignment: .top, spacing: 16) {
                ForEach(0..<distributed.count, id: \.self) { colIdx in
                    LazyVStack(spacing: 16) {
                        ForEach(distributed[colIdx], id: \.id) { work in
                            featuredWorkCard(
                                id: work.id,
                                title: work.title,
                                authorName: work.authorName,
                                authorId: work.authorId,
                                imageUrl: work.imageUrl,
                                avatarUrl: work.avatarUrl,
                                caption: nil,
                                aspectRatio: resolvedAspectRatio(id: work.id, width: work.width, height: work.height, imageUrl: work.imageUrl)
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func featuredWorkCard(
        id: Int,
        title: String,
        authorName: String,
        authorId: Int,
        imageUrl: String?,
        avatarUrl: String?,
        caption: String?,
        aspectRatio: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { openArtwork(id: id, title: title) } label: {
                Color.clear
                    .aspectRatio(aspectRatio, contentMode: .fit)
                    .overlay {
                        if let url = imageUrl, !url.isEmpty {
                            MacAsyncImageView(urlString: url, maxPixelSize: 900, contentMode: .fill) { size in
                                recordMeasuredAspectRatio(for: id, size: size)
                            }
                        } else {
                            ZStack {
                                Rectangle().fill(cardBackground)
                                Image(systemName: "photo.artframe").font(.largeTitle).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                Button { openArtwork(id: id, title: title) } label: {
                    Group {
                        if title.isEmpty {
                            Text("#\(id)")
                        } else {
                            MacTranslatedText(title, priority: .normal, debounceMs: 30, enabled: translationEnabled)
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)

                if authorId > 0 || !authorName.isEmpty {
                    Button {
                        if authorId > 0 { openArtist(userId: authorId, name: authorName) }
                    } label: {
                        HStack(spacing: 6) {
                            if let avatar = avatarUrl, !avatar.isEmpty {
                                MacAsyncImageView(urlString: avatar, maxPixelSize: 80, contentMode: .fill)
                                    .frame(width: 22, height: 22)
                                    .clipShape(Circle())
                            }
                            Text(authorName.isEmpty ? "User #\(authorId)" : authorName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }

                if let caption, !caption.isEmpty {
                    MacTranslatedText(caption, priority: .high, enabled: translationEnabled)
                        .font(.caption).foregroundStyle(.secondary).lineSpacing(3)
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(10)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
    }

    private func collectionArticlesSection(_ entries: [PixivisionCollectionEntry]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(appState.l10n("spotlight_related_articles", fallback: "相关特辑"))
                .font(.title3.weight(.bold))

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250, maximum: 340), spacing: 14)], spacing: 14) {
                ForEach(entries, id: \.id) { entry in
                    collectionCardButton(
                        id: entry.id,
                        title: entry.title,
                        category: entry.subcategoryLabel ?? entry.category,
                        publishDate: entry.publishDate,
                        thumbnailURL: entry.thumbnailUrl
                    )
                }
            }
        }
    }

    private func collectionCardButton(
        id: Int,
        title: String,
        category: String?,
        publishDate: String?,
        thumbnailURL: String?
    ) -> some View {
        let badgeStyle = MacSpotlightBadgeStyle.resolve(category: category, subcategoryLabel: nil, title: title)
        let hasThumb = (thumbnailURL?.isEmpty == false)
        return Button {
            if let windowNavigator {
                windowNavigator(.spotlight(articleId: String(id), title: title))
            } else {
                appState.openSpotlight(articleId: String(id), title: title)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let thumb = thumbnailURL, !thumb.isEmpty {
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .frame(height: 140)
                            .frame(maxWidth: .infinity)
                            .overlay { MacAsyncImageView(urlString: thumb, maxPixelSize: 640, contentMode: .fill) }
                            .clipped()

                        Text(badgeStyle.label)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(height: 18)
                            .background(badgeStyle.color.opacity(0.92), in: Capsule())
                            .padding(8)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                if !hasThumb {
                    Text(badgeStyle.label).font(.caption2.weight(.semibold)).foregroundStyle(badgeStyle.color)
                }
                MacTranslatedText(title, priority: .high, enabled: translationEnabled)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let publishDate, !publishDate.isEmpty {
                    Text(publishDate).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loading & Navigation

    private func loadArticle() async {
        isLoading = true
        showOriginal = false
        measuredAspectRatios = [:]

        let runtime = appState.runtime
        let fetched = await PixivisionClient.fetchArticle(
            urlString: articleURLString,
            settings: runtime.settings,
            demo: runtime.demo
        )
        guard !Task.isCancelled else { return }
        preseedMeasuredAspectRatios(from: fetched)
        detail = fetched
        isLoading = false
    }

    private func openArtwork(id: Int, title: String?) {
        let forceNew = NSEvent.modifierFlags.contains(.command)
        if !forceNew, let windowNavigator {
            windowNavigator(.illust(id: id, title: title, initialPageIndex: 0))
        } else {
            appState.openIllust(id: id, title: title, forceNewWindow: forceNew)
        }
    }

    private func openArtist(userId: Int, name: String?) {
        guard userId > 0 else { return }
        if let windowNavigator {
            windowNavigator(.artist(userId: userId, name: name))
        } else {
            appState.openArtist(userId: userId, name: name)
        }
    }

    private func openInBrowser() {
        if let url = URL(string: articleURLString) {
            NSWorkspace.shared.open(url)
        }
    }
}
