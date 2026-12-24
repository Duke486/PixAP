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
        .onReceive(NotificationCenter.default.publisher(for: .pixapTranslationStateDidChange)) { _ in
            resetAndTriggerTranslations()
        }
        #if DEBUG
        .onChange(of: appState.debugDemoOpenComments) { _, shouldOpen in
            if shouldOpen { showCommentsSheet = true } else { showCommentsSheet = false }
        }
        #endif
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
                    Image(systemName: isFollowed ? "checkmark" : "plus").font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                    Text(isFollowed ? appState.l10n("following", fallback: "已关注") : appState.l10n("follow", fallback: "关注"))
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(isFollowed ? Color.primary : Color.white)
                .padding(.leading, MacLayoutTokens.followHorizontalPadding).padding(.trailing, MacLayoutTokens.followSplitTrailingPadding).padding(.vertical, MacLayoutTokens.followVerticalPadding)
            }
            .buttonStyle(.plain).disabled(isUpdatingFollow)

            Divider().frame(height: MacLayoutTokens.followSplitDividerHeight).overlay(isFollowed ? Color.primary.opacity(0.20) : Color.white.opacity(0.35))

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
                Image(systemName: "chevron.down").font(.system(size: MacLayoutTokens.followSplitChevronIconSize, weight: .bold))
                    .foregroundStyle(isFollowed ? Color.primary : Color.white)
                    .padding(.horizontal, MacLayoutTokens.followSplitChevronHorizontalPadding).padding(.vertical, MacLayoutTokens.followVerticalPadding)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(isUpdatingFollow)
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
                    Label {
                        MacTranslatedText(
                            series.title,
                            priority: .high,
                            context: TranslationContext(
                                artworkTitle: illust.title,
                                knownTags: illust.tags.map(\.name),
                                isR18: illust.isNsfw
                            ),
                            enabled: showTranslatedText
                        )
                    } icon: {
                        Image(systemName: "books.vertical")
                    }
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
                        Text(Self.linkedAttributedText(fromPlainText: translatedCaption)).foregroundStyle(.primary)
                    } else {
                        Text(Self.linkedAttributedCaption(fromRawHTML: illust.caption, fallbackPlainText: caption)).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                .tint(.accentColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.openURL, OpenURLAction { url in handleCaptionURL(url) })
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
        MacFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(illust.tags.enumerated()), id: \.offset) { _, tag in
                Button {
                    appState.searchQuery = tag.name
                    appState.selectedSection = .search
                    appState.submitSearch()
                } label: {
                    HStack(spacing: 4) {
                        Text("#\(tag.name)").font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
                        let officialTranslation = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if !officialTranslation.isEmpty {
                            if officialTranslation.caseInsensitiveCompare(tag.name) != .orderedSame {
                                Text(officialTranslation).font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            MacTranslatedSecondaryHint(
                                tag.name,
                                existingTranslation: nil,
                                priority: .high,
                                context: TranslationContext(
                                    artworkTitle: illust.title,
                                    knownTags: [],
                                    isR18: illust.isNsfw
                                )
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                let items = Array(relatedIllusts.prefix(24))
                let cols = distributedRelatedColumns(items)
                HStack(alignment: .top, spacing: 8) {
                    LazyVStack(spacing: 8) {
                        ForEach(cols.left) { item in relatedWorkTile(item) }
                    }
                    .frame(maxWidth: .infinity)
                    LazyVStack(spacing: 8) {
                        ForEach(cols.right) { item in relatedWorkTile(item) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func relatedAspectRatio(for item: PixivIllust) -> CGFloat {
        guard item.width > 0, item.height > 0 else { return 0.78 }
        return min(max(CGFloat(item.width) / CGFloat(item.height), 0.52), 1.9)
    }

    private func distributedRelatedColumns(_ items: [PixivIllust]) -> (left: [PixivIllust], right: [PixivIllust]) {
        var left: [PixivIllust] = []
        var right: [PixivIllust] = []
        var leftHeight: CGFloat = 0
        var rightHeight: CGFloat = 0
        for item in items {
            let h = 1.0 / relatedAspectRatio(for: item)
            if leftHeight <= rightHeight {
                left.append(item)
                leftHeight += h
            } else {
                right.append(item)
                rightHeight += h
            }
        }
        return (left, right)
    }

    private func relatedWorkTile(_ item: PixivIllust) -> some View {
        let decision = appState.runtime.evaluateContentFilter(for: item)
        let thumbURL = item.imageUrls.medium.isEmpty ? item.imageUrls.squareMedium : item.imageUrls.medium
        let ratio = relatedAspectRatio(for: item)

        return Button { navigateToRelated(item) } label: {
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .aspectRatio(ratio, contentMode: .fit)
                    .overlay {
                        MacAsyncImageView(urlString: thumbURL, maxPixelSize: 420, contentMode: .fill)
                    }
                    .clipped()
                    .macContentFilterOverlay(decision: decision, seed: item.id)

                if decision == .show && item.pageCountNormalized() > 1 {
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
        .help(MacTranslatedText.cachedSync(item.title) ?? item.title)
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
        switch lang {
        case .zhCN, .ja: return value >= 10_000 ? String(format: "%.1f万", Double(value) / 10_000.0) : "\(value)"
        case .zhTW: return value >= 10_000 ? String(format: "%.1f萬", Double(value) / 10_000.0) : "\(value)"
        case .ko: return value >= 10_000 ? String(format: "%.1f만", Double(value) / 10_000.0) : "\(value)"
        case .enUS:
            if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000.0) }
            if value >= 1_000 { return String(format: "%.1fK", Double(value) / 1_000.0) }
            return "\(value)"
        }
    }

    // MARK: - Caption Clickable Link Parsing & In-App Pixiv Routing

    private static let captionURLRegex = try? NSRegularExpression(pattern: #"(?:https?://|pixiv://)[^\s<>\"\'\u{3000}）】』」》〉]+"#, options: [.caseInsensitive])

    private static func linkedAttributedCaption(fromRawHTML rawHTML: String, fallbackPlainText: String) -> AttributedString {
        let trimmed = rawHTML.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("<") else { return linkedAttributedText(fromPlainText: fallbackPlainText) }
        var result = AttributedString()
        appendHTMLNode(SimpleHTMLParser.parse(trimmed), activeLink: nil, into: &result)
        return result.characters.isEmpty ? linkedAttributedText(fromPlainText: fallbackPlainText) : result
    }

    private static func appendHTMLNode(_ node: HTMLNode, activeLink: URL?, into out: inout AttributedString) {
        if node.isText {
            let text = (node.text ?? "").replacingOccurrences(of: "\u{00A0}", with: " ")
            guard !text.isEmpty else { return }
            if let activeLink { var seg = AttributedString(text); seg.link = activeLink; out.append(seg) }
            else { out.append(linkedAttributedText(fromPlainText: text)) }
            return
        }
        if node.tag == "br" { out.append(AttributedString("\n")); return }
        let nextLink: URL? = (node.tag == "a"
            ? node.attr("href").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap(URL.init(string:))
            : nil) ?? activeLink
        for child in node.children { appendHTMLNode(child, activeLink: nextLink, into: &out) }
    }

    private static func linkedAttributedText(fromPlainText text: String) -> AttributedString {
        var attributed = AttributedString(text)
        guard let regex = captionURLRegex else { return attributed }
        let ns = text as NSString
        for match in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            var raw = ns.substring(with: match.range)
            while let last = raw.last, [".", ",", ";", ":", "!", "?", ")", "]"].contains(last) { raw.removeLast() }
            guard !raw.isEmpty, let url = URL(string: raw),
                  let swiftRange = Range(NSRange(location: match.range.location, length: (raw as NSString).length), in: text),
                  let lower = AttributedString.Index(swiftRange.lowerBound, within: attributed),
                  let upper = AttributedString.Index(swiftRange.upperBound, within: attributed) else { continue }
            attributed[lower..<upper].link = url
        }
        return attributed
    }

    private func handleCaptionURL(_ url: URL) -> OpenURLAction.Result {
        let scheme = url.scheme?.lowercased() ?? "", host = url.host?.lowercased() ?? "", parts = url.pathComponents.filter { $0 != "/" }
        if scheme == "pixiv" {
            if (host == "illusts" || host == "illust"), let id = parts.first.flatMap(Int.init), id > 0 { routeDestination(.illust(id: id, title: nil, initialPageIndex: 0)); return .handled }
            if (host == "users" || host == "user"), let id = parts.first.flatMap(Int.init), id > 0 { routeDestination(.artist(userId: id, name: nil)); return .handled }
            if (host == "novels" || host == "novel"), let id = parts.first.flatMap(Int.init), id > 0 { routeDestination(.novel(id: id, title: nil)); return .handled }
            return .discarded
        }
        if (scheme == "http" || scheme == "https"), host.contains("pixiv.net") {
            if let idx = parts.firstIndex(of: "artworks"), parts.indices.contains(idx + 1), let id = Int(parts[idx + 1]), id > 0 { routeDestination(.illust(id: id, title: nil, initialPageIndex: 0)); return .handled }
            if let idx = parts.firstIndex(of: "users"), parts.indices.contains(idx + 1), let id = Int(parts[idx + 1]), id > 0 { routeDestination(.artist(userId: id, name: nil)); return .handled }
            if url.path.contains("/novel/show.php"), let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value.flatMap(Int.init), id > 0 {
                routeDestination(.novel(id: id, title: nil)); return .handled
            }
        }
        return .systemAction
    }

    private func routeDestination(_ destination: MacNavigationDestination) {
        if let windowNavigator { windowNavigator(destination); return }
        switch destination {
        case let .illust(id, title, initialPageIndex): appState.openIllust(id: id, title: title, initialPageIndex: initialPageIndex)
        case let .artist(userId, name): appState.openArtist(userId: userId, name: name)
        case let .novel(id, title): appState.openNovel(id: id, title: title)
        default: appState.navigationPath.append(destination)
        }
    }
}
