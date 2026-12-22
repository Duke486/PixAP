import AppKit
import PixAPCore
import SwiftUI

/// Collapsible 340pt desktop right Inspector panel (`⌥⌘I`) for an artwork.
/// Displays author header + follow/private-follow actions, title & caption with optional
/// AI translation, copyable metadata, clickable tag chips, quick actions, and Related Works.
// 用户决策：详情页不展示「作者其他作品」，仅展示「相关作品」；关注按钮支持公开关注与悄悄关注。
struct MacArtworkInspectorView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.macWindowNavigator) private var windowNavigator

    let illust: PixivIllust
    let onCopyOriginal: () -> Void
    let onFollowChanged: ((Bool) -> Void)?

    @State private var isFollowed: Bool
    @State private var isUpdatingFollow = false
    @State private var showCommentsSheet = false

    @State private var translatedTitle: String?
    @State private var translatedCaption: String?
    @State private var showTranslatedText = true
    @State private var isTranslatingCaption = false
    @State private var titleTranslationHandle: TranslationHandle?
    @State private var captionTranslationHandle: TranslationHandle?

    @State private var relatedIllusts: [PixivIllust] = []
    @State private var isLoadingRelated = false
    @State private var relatedError: String?

    init(
        illust: PixivIllust,
        onCopyOriginal: @escaping () -> Void,
        onFollowChanged: ((Bool) -> Void)? = nil
    ) {
        self.illust = illust
        self.onCopyOriginal = onCopyOriginal
        self.onFollowChanged = onFollowChanged
        _isFollowed = State(initialValue: illust.user.isFollowed ?? false)
    }

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }

    private var cleanCaption: String {
        let raw = illust.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "" : SimpleHTMLParser.parse(raw).multilineText
    }

    private var panelBackground: Color {
        colorScheme == .dark ? Color(white: 0.05) : Color(nsColor: .controlBackgroundColor)
    }

    private var cardBackground: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.primary.opacity(0.04)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                authorHeaderCard
                titleAndCaptionSection
                metadataSection
                if !illust.tags.isEmpty { tagsSection }
                actionStripSection
                Divider().opacity(0.35)
                relatedWorksSection
            }
            .padding(16)
        }
        .frame(width: 340)
        .frame(maxHeight: .infinity)
        .background(panelBackground)
        .overlay(alignment: .leading) { Divider().opacity(colorScheme == .dark ? 0.25 : 0.45) }
        .sheet(isPresented: $showCommentsSheet) {
            MacArtworkCommentsSheet(illustId: illust.id, illustTitle: illust.title)
                .environmentObject(appState)
        }
        .onChange(of: illust.id) { _, _ in
            isFollowed = illust.user.isFollowed ?? false
            relatedIllusts = []
            resetAndTriggerTranslations()
        }
        .onChange(of: illust.user.isFollowed) { _, next in
            if let next { isFollowed = next }
        }
        .task(id: illust.id) {
            resetAndTriggerTranslations()
            await loadRelatedWorks()
        }
        .onDisappear { cancelTranslations() }
    }

    // MARK: - Author Header Card

    private var authorHeaderCard: some View {
        HStack(spacing: 12) {
            Button(action: navigateToArtist) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(Color.accentColor.opacity(0.14))
                        if !illust.user.profileImageUrls.medium.isEmpty {
                            MacAsyncImageView(urlString: illust.user.profileImageUrls.medium, maxPixelSize: 160, contentMode: .fill)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "person.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 48, height: 48)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(illust.user.name.isEmpty ? "#\(illust.user.id)" : illust.user.name)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                        if !illust.user.account.isEmpty {
                            Text("@\(illust.user.account)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)
            followControl
        }
        .padding(10)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
    }

    private var followControl: some View {
        HStack(spacing: 0) {
            Button { setFollow(followed: !isFollowed, restrict: "public") } label: {
                HStack(spacing: 4) {
                    Image(systemName: isFollowed ? "checkmark" : "plus").font(.system(size: 10, weight: .bold))
                    Text(isFollowed ? appState.l10n("following", fallback: "已关注") : appState.l10n("follow", fallback: "关注"))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(isFollowed ? Color.primary : Color.white)
                .padding(.leading, 10).padding(.trailing, 7).padding(.vertical, 6)
            }
            .buttonStyle(.plain).disabled(isUpdatingFollow)

            Divider().frame(height: 14).overlay(isFollowed ? Color.primary.opacity(0.20) : Color.white.opacity(0.35))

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
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    .foregroundStyle(isFollowed ? Color.primary : Color.white)
                    .padding(.horizontal, 7).padding(.vertical, 6)
            }
            .menuStyle(.borderlessButton).fixedSize().disabled(isUpdatingFollow)
        }
        .background(
            isFollowed
                ? (colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08))
                : Color.accentColor,
            in: Capsule()
        )
    }

    // MARK: - Title & Caption

    private var titleAndCaptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    if showTranslatedText, let translatedTitle, !translatedTitle.isEmpty, translatedTitle != illust.title {
                        Text(translatedTitle).font(.headline.weight(.semibold)).textSelection(.enabled)
                        Text(illust.title).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    } else {
                        Text(illust.title.isEmpty ? "#\(illust.id)" : illust.title)
                            .font(.headline.weight(.semibold)).textSelection(.enabled)
                    }
                }

                Spacer(minLength: 4)

                if TranslationService.shared.canTranslate && (!illust.title.isEmpty || !cleanCaption.isEmpty) {
                    let active = showTranslatedText && (translatedTitle != nil || translatedCaption != nil)
                    Button(action: handleCaptionTranslationToggle) {
                        Group {
                            if isTranslatingCaption {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "translate").font(.caption)
                            }
                        }
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(active ? Color.accentColor.opacity(0.18) : cardBackground, in: Capsule())
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(appState.l10n("translate", fallback: "翻译标题与简介"))
                }
            }

            if let series = illust.series, series.id > 0, !series.title.isEmpty {
                Button { navigateToSeries(series) } label: {
                    Label(series.title, systemImage: "books.vertical")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            let caption = cleanCaption
            if !caption.isEmpty {
                Group {
                    if showTranslatedText, let translatedCaption, !translatedCaption.isEmpty {
                        Text(translatedCaption).foregroundStyle(.primary)
                    } else {
                        Text(caption).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Metadata Row

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(illust.id)", forType: .string)
                    appState.showToast(appState.l10n("copied_id", fallback: "已复制作品 ID：") + "\(illust.id)")
                } label: {
                    HStack(spacing: 4) {
                        Text("ID \(illust.id)").font(.caption.monospacedDigit().weight(.medium))
                        Image(systemName: "doc.on.doc").font(.system(size: 9))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(cardBackground, in: Capsule())
                }
                .buttonStyle(.plain)
                .help(appState.l10n("copy_id", fallback: "复制作品 ID"))

                if illust.width > 0 && illust.height > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "aspectratio").font(.system(size: 10))
                        Text("\(illust.width) × \(illust.height)").font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(cardBackground, in: Capsule())
                }

                if illust.isAI {
                    Text("AI")
                        .font(.caption2.weight(.bold)).foregroundStyle(Color.purple)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.purple.opacity(0.16), in: Capsule())
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 14) {
                if !illust.shortCreateDate.isEmpty { Label(illust.shortCreateDate, systemImage: "calendar") }
                Label(formatCompactCount(illust.totalView), systemImage: "eye")
                Label(formatCompactCount(illust.totalBookmarks), systemImage: "heart")
                if illust.pageCountNormalized() > 1 { Label("\(illust.pageCountNormalized())P", systemImage: "square.stack") }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Tag Chips Wrap Grid

    private var tagsSection: some View {
        MacInspectorTagFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(illust.tags.enumerated()), id: \.offset) { _, tag in
                Button {
                    appState.searchQuery = tag.name
                    appState.selectedSection = .search
                    appState.submitSearch()
                } label: {
                    HStack(spacing: 4) {
                        Text("#\(tag.name)").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                        if let translated = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !translated.isEmpty,
                           translated.caseInsensitiveCompare(tag.name) != .orderedSame {
                            Text(translated).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(cardBackground, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Action Strip

    private var actionStripSection: some View {
        HStack(spacing: 8) {
            Button { showCommentsSheet = true } label: {
                Label(
                    illust.totalComments.map { "\($0)" } ?? appState.l10n("comments", fallback: "评论"),
                    systemImage: "bubble.left"
                )
                .font(.caption.weight(.medium)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass).controlSize(.small)

            Button(action: onCopyOriginal) {
                Label(appState.l10n("copy_original_image", fallback: "复制原图"), systemImage: "doc.on.doc")
                    .font(.caption.weight(.medium)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass).controlSize(.small)

            Button {
                if let url = URL(string: "https://www.pixiv.net/artworks/\(illust.id)") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Image(systemName: "safari").font(.caption.weight(.medium))
            }
            .buttonStyle(.glass).controlSize(.small)
            .help(appState.l10n("open_in_browser", fallback: "在浏览器中打开"))
        }
    }

    // MARK: - Related Works (NO "Author's Other Works" per user decision)

    private var relatedWorksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(appState.l10n("related_works", fallback: "相关作品")).font(.subheadline.weight(.semibold))
                Spacer()
                if isLoadingRelated { ProgressView().controlSize(.mini) }
            }

            if let relatedError, relatedIllusts.isEmpty {
                VStack(spacing: 8) {
                    Text(relatedError).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button(appState.l10n("retry", fallback: "重试")) { Task { await loadRelatedWorks() } }
                        .buttonStyle(.glass).controlSize(.small)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            } else if !isLoadingRelated && relatedIllusts.isEmpty {
                Text(appState.l10n("empty_meow", fallback: "这里什么也没有喵"))
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
            } else {
                let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(relatedIllusts.prefix(24)) { item in relatedWorkTile(item) }
                }
            }
        }
    }

    private func relatedWorkTile(_ item: PixivIllust) -> some View {
        let decision = appState.runtime.evaluateContentFilter(for: item)
        let thumbURL = item.imageUrls.squareMedium.isEmpty ? item.imageUrls.medium : item.imageUrls.squareMedium

        return Button { navigateToRelated(item) } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if decision == .replace {
                        ZStack {
                            Rectangle().fill(cardBackground)
                            Image(systemName: "eye.slash").font(.title3).foregroundStyle(.secondary)
                        }
                    } else {
                        MacAsyncImageView(urlString: thumbURL, maxPixelSize: 360, contentMode: .fill)
                            .blur(radius: decision == .mask ? 18 : 0)
                    }
                }
                .frame(height: 146).frame(maxWidth: .infinity).clipped()

                if decision == .mask {
                    Image(systemName: "sparkles").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                        .padding(6).background(.ultraThinMaterial, in: Circle()).padding(6)
                } else if item.pageCountNormalized() > 1 {
                    Text("\(item.pageCountNormalized())")
                        .font(.caption2.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.black.opacity(0.55), in: Capsule()).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.title)
    }

    // MARK: - Actions & Networking

    private func navigateToArtist() {
        guard illust.user.id > 0 else { return }
        if let windowNavigator {
            windowNavigator(.artist(userId: illust.user.id, name: illust.user.name))
        } else {
            appState.openArtist(userId: illust.user.id, name: illust.user.name)
        }
    }

    private func navigateToSeries(_ series: PixivIllustSeriesSummary) {
        if let windowNavigator {
            windowNavigator(.mangaSeries(id: series.id, title: series.title))
        } else {
            appState.openMangaSeries(id: series.id, title: series.title)
        }
    }

    private func navigateToRelated(_ item: PixivIllust) {
        let forceNew = NSEvent.modifierFlags.contains(.command)
        if !forceNew, let windowNavigator {
            windowNavigator(.illust(id: item.id, title: item.title, initialPageIndex: 0))
        } else {
            appState.openIllust(item, forceNewWindow: forceNew)
        }
    }

    private func setFollow(followed: Bool, restrict: String) {
        guard !isUpdatingFollow, illust.user.id > 0 else { return }
        isUpdatingFollow = true
        let userId = illust.user.id
        let api = appState.runtime.api

        Task { @MainActor in
            defer { isUpdatingFollow = false }
            do {
                if followed {
                    try await api.postFollowUser(userId: userId, restrict: restrict)
                    isFollowed = true
                    onFollowChanged?(true)
                    let msg = restrict == "private"
                        ? appState.l10n("private_followed", fallback: "已悄悄关注")
                        : appState.l10n("followed", fallback: "已关注")
                    appState.showToast(msg)
                } else {
                    try await api.postUnfollowUser(userId: userId)
                    isFollowed = false
                    onFollowChanged?(false)
                    appState.showToast(appState.l10n("unfollowed", fallback: "已取消关注"))
                }
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func loadRelatedWorks() async {
        isLoadingRelated = true
        relatedError = nil
        defer { isLoadingRelated = false }
        let runtime = appState.runtime
        do {
            let response = try await runtime.api.getIllustRelated(id: illust.id)
            guard !Task.isCancelled else { return }
            let filtered = await runtime.filterMuted(response.illusts, allowAI: false)
            guard !Task.isCancelled else { return }
            relatedIllusts = filtered.filter { $0.id != illust.id }
        } catch {
            guard !Task.isCancelled else { return }
            relatedError = error.localizedDescription
        }
    }

    // MARK: - Translation Helpers

    private func cancelTranslations() {
        titleTranslationHandle?.cancel()
        titleTranslationHandle = nil
        captionTranslationHandle?.cancel()
        captionTranslationHandle = nil
        isTranslatingCaption = false
    }

    private func resetAndTriggerTranslations() {
        cancelTranslations()
        translatedTitle = nil
        translatedCaption = nil
        showTranslatedText = true

        guard TranslationService.shared.canTranslate else { return }
        let ctx = TranslationContext(artworkTitle: illust.title, knownTags: illust.tags.map(\.name), isR18: illust.isNsfw)
        let targetId = illust.id

        if !illust.title.isEmpty {
            titleTranslationHandle = TranslationService.shared.translate(text: illust.title, priority: .critical, context: ctx) { result in
                guard illust.id == targetId else { return }
                if case let .translated(text, _) = result { translatedTitle = text }
            }
        }

        let caption = cleanCaption
        if !caption.isEmpty {
            isTranslatingCaption = true
            captionTranslationHandle = TranslationService.shared.translateLongText(text: caption, context: ctx) { text, _, isFinal in
                guard illust.id == targetId else { return }
                translatedCaption = text
                if isFinal { isTranslatingCaption = false }
            }
        }
    }

    private func handleCaptionTranslationToggle() {
        if translatedTitle != nil || translatedCaption != nil {
            showTranslatedText.toggle()
        } else {
            resetAndTriggerTranslations()
        }
    }

    private func formatCompactCount(_ value: Int) -> String {
        value >= 10_000 ? String(format: "%.1f万", Double(value) / 10_000.0) : "\(value)"
    }
}

// MARK: - Tag Chips Flow Layout (Zero GeometryReader)

private struct MacInspectorTagFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = max(120, proposal.width ?? 308)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0 && x + size.width > maxWidth {
                x = 0; y += rowHeight + verticalSpacing; rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = max(120, bounds.width)
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > bounds.minX && (x - bounds.minX) + size.width > maxWidth {
                x = bounds.minX; y += rowHeight + verticalSpacing; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + horizontalSpacing
        }
    }
}
