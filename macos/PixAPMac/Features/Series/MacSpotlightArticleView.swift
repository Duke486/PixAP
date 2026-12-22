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
    @State private var translatedTitle: String?
    @State private var translatedDescription: String?
    @State private var showTranslation = false
    @State private var translationHandles: [TranslationHandle] = []
    @State private var containerWidth: CGFloat = 860

    init(articleId: String, initialTitle: String? = nil) {
        self.articleId = articleId; self.initialTitle = initialTitle
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color { colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor) }
    private var cardBackground: Color { colorScheme == .dark ? Color(white: 0.08) : Color(nsColor: .controlBackgroundColor) }

    private var articleURLString: String {
        let trimmed = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return PixivisionClient.localizeArticleURL(trimmed, language: appState.language)
        }
        return "https://www.pixivision.net/\(appState.language.pixivisionPathSegment)/a/\(trimmed)"
    }

    private var resolvedTitle: String {
        if showTranslation, let translatedTitle, !translatedTitle.isEmpty { return translatedTitle }
        if let t = detail?.title, !t.isEmpty { return t }
        if let initialTitle, !initialTitle.isEmpty { return initialTitle }
        return "Pixivision #\(articleId)"
    }

    var body: some View {
        Group {
            if isLoading && detail == nil {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.large)
                    Text(initialTitle ?? "Pixivision #\(articleId)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(canvasBackground)
            } else if let detail, detail.loadFailed {
                ContentUnavailableView {
                    Label(appState.l10n("load_failed", fallback: "加载失败"), systemImage: "exclamationmark.triangle")
                } description: {
                    Text(appState.l10n("spotlight_load_failed_desc", fallback: "无法解析该 Pixivision 特辑，请在浏览器中查看或重试。"))
                } actions: {
                    HStack(spacing: 10) {
                        Button(appState.l10n("retry", fallback: "重试")) { Task { await loadArticle() } }.buttonStyle(.glassProminent)
                        Button(appState.l10n("open_in_browser", fallback: "在浏览器打开"), action: openInBrowser).buttonStyle(.glass)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(canvasBackground)
            } else if let detail {
                articleScrollBody(detail)
            }
        }
        .navigationTitle(resolvedTitle)
        .task(id: "\(appState.runtime.runtimeInstanceID)-\(articleId)") { await loadArticle() }
        .onDisappear { cancelTranslations() }
    }

    // MARK: - Editorial Scroll Body

    private func articleScrollBody(_ detail: PixivisionArticleDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                heroHeaderSection(detail)

                if !detail.description.isEmpty {
                    let bodyText = (showTranslation && translatedDescription != nil)
                        ? (translatedDescription ?? detail.description)
                        : detail.description
                    Text(bodyText)
                        .font(.system(size: 15.5))
                        .lineSpacing(6)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .padding(18)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if detail.isInterview && !detail.interviewBlocks.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(Array(detail.interviewBlocks.enumerated()), id: \.offset) { _, block in
                            editorialBlockView(block)
                        }
                    }
                }

                if !detail.works.isEmpty && !detail.isInterview {
                    featuredWorksGrid(detail.works)
                }

                if !detail.collectionArticles.isEmpty {
                    collectionArticlesSection(detail.collectionArticles)
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > 100 { containerWidth = width }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(canvasBackground)
    }

    // MARK: - Hero Header

    private func heroHeaderSection(_ detail: PixivisionArticleDetail) -> some View {
        let categoryStyle = MacSpotlightBadgeStyle.resolve(
            category: detail.category,
            subcategoryLabel: nil,
            title: detail.title,
            isCollection: !detail.collectionArticles.isEmpty,
            hasInterviewQA: detail.isInterview
        )
        return VStack(alignment: .leading, spacing: 14) {
            if let cover = detail.coverUrl, !cover.isEmpty {
                Color.clear
                    .frame(height: 300)
                    .frame(maxWidth: .infinity)
                    .overlay { MacAsyncImageView(urlString: cover, maxPixelSize: 1400, contentMode: .fill) }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                    )
            }

            HStack(spacing: 10) {
                Text(categoryStyle.brandPillText)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(categoryStyle.color)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(categoryStyle.color.opacity(colorScheme == .dark ? 0.22 : 0.14), in: Capsule())

                if let publishDate = detail.publishDate, !publishDate.isEmpty {
                    Label(publishDate, systemImage: "calendar").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if TranslationService.shared.canTranslate {
                    Button(action: toggleArticleTranslation) {
                        Label(
                            showTranslation ? appState.l10n("show_original", fallback: "原文") : appState.l10n("translate", fallback: "翻译"),
                            systemImage: "translate"
                        ).font(.caption.weight(.medium))
                    }.buttonStyle(.glass).controlSize(.small)
                }
                Button(action: openInBrowser) {
                    Label(appState.l10n("open_in_browser", fallback: "在浏览器打开"), systemImage: "safari").font(.caption.weight(.medium))
                }.buttonStyle(.glass).controlSize(.small)
            }

            Text(resolvedTitle).font(.system(size: 26, weight: .bold)).foregroundStyle(.primary).textSelection(.enabled)

            if !detail.tags.isEmpty {
                MacFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(detail.tags, id: \.self) { tag in
                        Button {
                            appState.searchQuery = tag; appState.selectedSection = .search; appState.submitSearch()
                        } label: {
                            Text("#\(tag)").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 10).padding(.vertical, 4).background(cardBackground, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Editorial / Interview Blocks

    @ViewBuilder
    private func editorialBlockView(_ block: PixivisionInterviewBlock) -> some View {
        switch block.type {
        case "heading":
            if let text = block.text, !text.isEmpty {
                Text(text).font(.title2.weight(.bold)).foregroundStyle(.primary).padding(.top, 8)
            }
        case "subheading":
            if let text = block.text, !text.isEmpty {
                Text(text).font(.headline.weight(.semibold)).foregroundStyle(.primary).padding(.top, 4)
            }
        case "paragraph":
            if let text = block.text, !text.isEmpty {
                Text(text).font(.system(size: 15)).lineSpacing(6).foregroundStyle(.primary).textSelection(.enabled)
            }
        case "question":
            if let text = block.text, !text.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Text("Q").font(.caption.weight(.bold)).foregroundStyle(.white).frame(width: 24, height: 24).background(Color.accentColor, in: Circle())
                    Text(text).font(.system(size: 15, weight: .semibold)).lineSpacing(5).foregroundStyle(.primary).textSelection(.enabled)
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
                        Text(text).font(.system(size: 15)).lineSpacing(6).foregroundStyle(.primary).textSelection(.enabled)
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
                    Text(title).font(.subheadline.weight(.semibold))
                }
                if let text = block.text, !text.isEmpty {
                    Text(text).font(.callout).lineSpacing(5).textSelection(.enabled)
                }
                if let cap = block.caption, !cap.isEmpty {
                    Text("— \(cap)").font(.caption).foregroundStyle(.secondary)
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
                Text(text).font(.caption).foregroundStyle(.secondary)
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
                        Text(cap).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }

        case "pixiv_illust":
            if let illustId = block.illustId, illustId > 0 {
                featuredWorkCard(
                    id: illustId,
                    title: block.title ?? "#\(illustId)",
                    authorName: block.authorName ?? "",
                    authorId: block.authorId ?? 0,
                    imageUrl: block.imageUrl,
                    avatarUrl: block.avatarUrl,
                    caption: block.caption,
                    aspectRatio: clampedAspectRatio(width: block.width, height: block.height)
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
                            Text(block.title ?? "Video").font(.subheadline.weight(.semibold))
                            Text(block.caption ?? videoUrl).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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
                    Label(link.label, systemImage: "arrow.up.right")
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
                    Text(bio).font(.caption).foregroundStyle(.secondary).lineSpacing(4)
                }
            }
        }
        .padding(14)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Featured Works Balanced Waterfall & Collection Cards

    private func clampedAspectRatio(width: Int?, height: Int?, fallback: CGFloat = 1.0) -> CGFloat {
        guard let w = width, let h = height, w > 0, h > 0 else { return fallback }
        return min(max(CGFloat(w) / CGFloat(h), 0.55), 1.9)
    }

    private func balancedWorkColumns(_ works: [PixivisionWork], columnCount: Int) -> [[PixivisionWork]] {
        let count = max(1, columnCount)
        var columns = Array(repeating: [PixivisionWork](), count: count)
        var heights = Array(repeating: CGFloat(0), count: count)
        for work in works {
            let target = heights.enumerated().min(by: { $0.element < $1.element })?.offset ?? 0
            let ratio = clampedAspectRatio(width: work.width, height: work.height)
            columns[target].append(work)
            heights[target] += (1.0 / ratio) + 0.34
        }
        return columns
    }

    private func featuredWorksGrid(_ works: [PixivisionWork]) -> some View {
        let columnCount = containerWidth >= 620 ? 3 : 2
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
                                aspectRatio: clampedAspectRatio(width: work.width, height: work.height)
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
                            MacAsyncImageView(urlString: url, maxPixelSize: 900, contentMode: .fill)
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
                    Text(title.isEmpty ? "#\(id)" : title)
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
                    Text(caption).font(.caption).foregroundStyle(.secondary).lineSpacing(3)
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

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 14)], spacing: 14) {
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
                Text(badgeStyle.label).font(.caption2.weight(.semibold)).foregroundStyle(badgeStyle.color)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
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

    // MARK: - Loading, Navigation & Translation

    private func loadArticle() async {
        cancelTranslations()
        isLoading = true
        translatedTitle = nil
        translatedDescription = nil
        showTranslation = false

        let runtime = appState.runtime
        let fetched = await PixivisionClient.fetchArticle(
            urlString: articleURLString,
            settings: runtime.settings,
            demo: runtime.demo
        )
        guard !Task.isCancelled else { return }
        detail = fetched
        isLoading = false
    }

    private func toggleArticleTranslation() {
        if showTranslation {
            showTranslation = false
            return
        }
        showTranslation = true
        guard let detail else { return }
        if translatedTitle == nil, let t = detail.title, !t.isEmpty {
            let h = TranslationService.shared.translate(text: t, priority: .critical) { result in
                if case let .translated(text, _) = result { translatedTitle = text }
            }
            translationHandles.append(h)
        }
        if translatedDescription == nil, !detail.description.isEmpty {
            let h = TranslationService.shared.translateLongText(text: detail.description) { text, _, _ in
                translatedDescription = text
            }
            translationHandles.append(h)
        }
    }

    private func cancelTranslations() {
        translationHandles.forEach { $0.cancel() }
        translationHandles.removeAll()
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
