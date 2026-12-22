import AppKit
import PixAPCore
import SwiftUI

/// Infuse-style horizontal artwork shelf with aspect-matched clamped cards (`148...320pt`),
/// translucent hover scroll chevrons, content-filter overlays, native right-click context menus,
/// and `⌘+Click` new-window opening.
struct MacInfuseArtworkShelf: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let illusts: [PixivIllust]
    let rowHeight: CGFloat
    let showAuthor: Bool
    let onAction: (MacArtworkCardAction) -> Void

    @State private var isShelfHovered: Bool = false
    @State private var visibleIndices: Set<Int> = []

    init(
        illusts: [PixivIllust],
        rowHeight: CGFloat = 216,
        showAuthor: Bool = false,
        onAction: @escaping (MacArtworkCardAction) -> Void
    ) {
        self.illusts = illusts
        self.rowHeight = rowHeight
        self.showAuthor = showAuthor
        self.onAction = onAction
    }

    private var visibleEntries: [(illust: PixivIllust, decision: ContentFilterDecision)] {
        _ = appState.settingsRevision
        let runtime = appState.runtime
        return illusts.compactMap { illust in
            let decision = runtime.evaluateContentFilter(for: illust)
            guard decision != .hide else { return nil }
            return (illust, decision)
        }
    }

    private var footerHeight: CGFloat {
        showAuthor ? 52 : 42
    }

    private var imageHeight: CGFloat {
        max(132, rowHeight - footerHeight)
    }

    private var canScrollLeft: Bool {
        (visibleIndices.min() ?? 0) > 0
    }

    private var canScrollRight: Bool {
        guard !visibleEntries.isEmpty else { return false }
        let maxVisible = visibleIndices.max() ?? 0
        return maxVisible < visibleEntries.count - 1
    }

    var body: some View {
        let entries = visibleEntries

        ScrollViewReader { proxy in
            ZStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(entries.enumerated()), id: \.element.illust.id) { index, entry in
                            MacInfuseArtworkCard(
                                illust: entry.illust,
                                decision: entry.decision,
                                imageHeight: imageHeight,
                                footerHeight: footerHeight,
                                showAuthor: showAuthor,
                                onAction: onAction
                            )
                            .id(entry.illust.id)
                            .onAppear {
                                visibleIndices.insert(index)
                            }
                            .onDisappear {
                                visibleIndices.remove(index)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                }

                if isShelfHovered && entries.count > 1 {
                    HStack {
                        if canScrollLeft {
                            chevronButton(systemName: "chevron.left") {
                                scrollStep(delta: -3, entries: entries, proxy: proxy)
                            }
                            .padding(.leading, 8)
                        }
                        Spacer()
                        if canScrollRight {
                            chevronButton(systemName: "chevron.right") {
                                scrollStep(delta: 3, entries: entries, proxy: proxy)
                            }
                            .padding(.trailing, 8)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: imageHeight + footerHeight + 8)
            .onHover { hovering in
                withAnimation(.easeInOut(duration: 0.16)) {
                    isShelfHovered = hovering
                }
            }
        }
    }

    private func scrollStep(
        delta: Int,
        entries: [(illust: PixivIllust, decision: ContentFilterDecision)],
        proxy: ScrollViewProxy
    ) {
        guard !entries.isEmpty else { return }
        let targetIndex: Int
        let anchor: UnitPoint
        if delta < 0 {
            let currentFirst = visibleIndices.min() ?? 0
            targetIndex = max(0, currentFirst + delta)
            anchor = .leading
        } else {
            let currentLast = visibleIndices.max() ?? 0
            targetIndex = min(entries.count - 1, currentLast + delta)
            anchor = .trailing
        }
        let targetID = entries[targetIndex].illust.id
        withAnimation(.easeInOut(duration: 0.28)) {
            proxy.scrollTo(targetID, anchor: anchor)
        }
    }

    private func chevronButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial, in: Circle())
                .environment(\.colorScheme, .dark)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.28), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shelf Card

private struct MacInfuseArtworkCard: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let illust: PixivIllust
    let decision: ContentFilterDecision
    let imageHeight: CGFloat
    let footerHeight: CGFloat
    let showAuthor: Bool
    let onAction: (MacArtworkCardAction) -> Void

    @State private var isHovered: Bool = false

    private var cardWidth: CGFloat {
        let w = CGFloat(max(1, illust.width))
        let h = CGFloat(max(1, illust.height))
        let ideal = imageHeight * (w / h)
        return min(320, max(148, ideal.rounded()))
    }

    private var lang: AppLanguage {
        appState.language
    }

    private var previewURL: String {
        illust.cardPreviewURL(feedPreviewQuality: appState.runtime.settings.feedPreviewQuality)
    }

    private var cardBackground: Color {
        colorScheme == .dark ? Color(white: 0.09) : Color(nsColor: .controlBackgroundColor)
    }

    private var borderColor: Color {
        if isHovered {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.65 : 0.55)
        }
        return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            artworkMediaArea
                .frame(width: cardWidth, height: imageHeight)
                .clipped()

            HStack(alignment: .center, spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(illust.title.isEmpty ? "#\(illust.id)" : illust.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(showAuthor ? 1 : 2)
                        .multilineTextAlignment(.leading)

                    if showAuthor {
                        Button {
                            onAction(.openArtist(userId: illust.user.id, name: illust.user.name))
                        } label: {
                            Text(illust.user.name.isEmpty ? "Pixiv" : illust.user.name)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    onAction(.toggleBookmark(illust, forcePrivate: nil))
                } label: {
                    Image(systemName: illust.isBookmarked ? "heart.fill" : "heart")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(illust.isBookmarked ? Color.pink : Color.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, 4)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(width: cardWidth, height: footerHeight, alignment: .center)
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? (isHovered ? 0.34 : 0.22) : (isHovered ? 0.14 : 0.06)),
            radius: isHovered ? 10 : 5,
            y: isHovered ? 4 : 2
        )
        .scaleEffect(isHovered ? 1.012 : 1.0)
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            let openInNewWindow = NSEvent.modifierFlags.contains(.command)
            onAction(.open(illust, openInNewWindow: openInNewWindow))
        }
        .contextMenu {
            contextMenuItems
        }
    }

    @ViewBuilder
    private var artworkMediaArea: some View {
        ZStack(alignment: .topTrailing) {
            if decision == .replace {
                Rectangle()
                    .fill(colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.90))
                    .overlay {
                        Image(systemName: "sparkles")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
            } else {
                MacAsyncImageView(urlString: previewURL, maxPixelSize: 640, contentMode: .fill)
                    .frame(width: cardWidth, height: imageHeight)

                if decision == .mask {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                        .overlay {
                            Image(systemName: "sparkles")
                                .font(.system(size: 20, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                }
            }

            HStack(spacing: 4) {
                if illust.isUgoira {
                    shelfBadge("GIF")
                }
                let pages = illust.pageCountNormalized()
                if pages > 1 {
                    shelfBadge("\(pages)P")
                }
                if illust.isAI {
                    shelfBadge("AI", tint: Color.purple.opacity(0.6))
                }
            }
            .padding(7)
        }
    }

    private func shelfBadge(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background {
                if let tint {
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tint)
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                }
            }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
        Button {
            onAction(.open(illust, openInNewWindow: false))
        } label: {
            Label(l10n("mac_open", fallback: "打开作品"), systemImage: "photo")
        }

        Button {
            onAction(.open(illust, openInNewWindow: true))
        } label: {
            Label(l10n("mac_open_in_new_window", fallback: "在新窗口打开"), systemImage: "macwindow.badge.plus")
        }

        Divider()

        Button {
            onAction(.toggleBookmark(illust, forcePrivate: nil))
        } label: {
            Label(
                illust.isBookmarked
                    ? l10n("remove_bookmark", fallback: "取消收藏")
                    : l10n("bookmark", fallback: "收藏"),
                systemImage: illust.isBookmarked ? "heart.slash" : "heart"
            )
        }

        Button {
            onAction(.toggleBookmark(illust, forcePrivate: true))
        } label: {
            Label(l10n("private_bookmark", fallback: "私密收藏"), systemImage: "lock.heart")
        }

        Button {
            onAction(.download(illust))
        } label: {
            Label(l10n("download_all_pages", fallback: "下载全部页面"), systemImage: "arrow.down.circle")
        }

        Divider()

        Button {
            onAction(.openArtist(userId: illust.user.id, name: illust.user.name))
        } label: {
            Label(l10n("history_view_artist_profile", fallback: "查看画师主页"), systemImage: "person.crop.circle")
        }

        Button {
            onAction(.copyLink(illust))
        } label: {
            Label(l10n("copy_link", fallback: "复制链接"), systemImage: "link")
        }

        Button {
            onAction(.reverseImageSearch(illust))
        } label: {
            Label(l10n("reverse_image_search", fallback: "以图搜图"), systemImage: "sparkle.magnifyingglass")
        }

        Divider()

        Button(role: .destructive) {
            onAction(.muteIllust(illust))
        } label: {
            Label(l10n("mute_work", fallback: "屏蔽作品"), systemImage: "eye.slash")
        }

        Button(role: .destructive) {
            onAction(.muteUser(userId: illust.user.id, name: illust.user.name))
        } label: {
            Label(l10n("mute_author", fallback: "屏蔽画师"), systemImage: "person.slash")
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
