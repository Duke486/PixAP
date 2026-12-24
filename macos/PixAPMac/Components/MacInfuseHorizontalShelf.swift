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
    /// Leading/trailing inset of the card row. Defaults to the page edge;
    /// pass 0 when the shelf already sits inside a padded card so cards
    /// align with the card's header instead of double-insetting.
    let horizontalInset: CGFloat
    let onAction: (MacArtworkCardAction) -> Void

    init(
        illusts: [PixivIllust],
        rowHeight: CGFloat = MacLayoutTokens.artworkShelfRowHeight,
        showAuthor: Bool = false,
        horizontalInset: CGFloat = MacLayoutTokens.pageSideInset,
        onAction: @escaping (MacArtworkCardAction) -> Void
    ) {
        self.illusts = illusts
        self.rowHeight = rowHeight
        self.showAuthor = showAuthor
        self.horizontalInset = horizontalInset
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

    var body: some View {
        let entries = visibleEntries

        MacHorizontalScrollView(stepWidth: 420, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: MacLayoutTokens.shelfTileSpacing) {
                ForEach(entries, id: \.illust.id) { entry in
                    MacInfuseArtworkCard(
                        illust: entry.illust,
                        decision: entry.decision,
                        imageHeight: imageHeight,
                        footerHeight: footerHeight,
                        showAuthor: showAuthor,
                        onAction: onAction
                    )
                }
            }
            .padding(.horizontal, horizontalInset)
            .padding(.vertical, 4)
        }
        .frame(height: imageHeight + footerHeight + 8)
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
        return min(360, max(176, ideal.rounded()))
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
                    if illust.title.isEmpty {
                        Text("#\(illust.id)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(showAuthor ? 1 : 2)
                            .multilineTextAlignment(.leading)
                    } else {
                        MacTranslatedText(
                            illust.title,
                            priority: .normal,
                            context: TranslationContext(
                                artworkTitle: nil,
                                knownTags: illust.tags.map(\.name),
                                isR18: illust.isNsfw
                            ),
                            debounceMs: 30
                        )
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(showAuthor ? 1 : 2)
                        .multilineTextAlignment(.leading)
                    }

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
        .clipShape(RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark
                ? (isHovered ? MacLayoutTokens.cardHoverShadowOpacityDark : MacLayoutTokens.cardShadowOpacityDark)
                : (isHovered ? MacLayoutTokens.cardHoverShadowOpacityLight : MacLayoutTokens.cardShadowOpacityLight)),
            radius: isHovered ? MacLayoutTokens.cardHoverShadowRadius : MacLayoutTokens.cardShadowRadius,
            y: isHovered ? MacLayoutTokens.cardHoverShadowYOffset : MacLayoutTokens.cardShadowYOffset
        )
        .scaleEffect(isHovered ? 1.012 : 1.0)
        .animation(.easeOut(duration: 0.16), value: isHovered)
        .contentShape(RoundedRectangle(cornerRadius: MacLayoutTokens.cardCornerRadius, style: .continuous))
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
        let _ = appState.settingsRevision
        ZStack(alignment: .topTrailing) {
            if decision == .replace {
                MacNsfwStarMaskOverlay(decision: .replace, seed: illust.id)
                    .frame(width: cardWidth, height: imageHeight)
                    .allowsHitTesting(false)
            } else {
                MacAsyncImageView(urlString: previewURL, maxPixelSize: 640, contentMode: .fill)
                    .frame(width: cardWidth, height: imageHeight)
                    .blur(radius: decision == .mask ? 20 : 0)
                    .clipped()
                    .overlay {
                        if decision == .mask {
                            MacNsfwStarMaskOverlay(decision: .mask, seed: illust.id)
                                .allowsHitTesting(false)
                        }
                    }
            }

            HStack(spacing: MacLayoutTokens.badgeSpacing) {
                if illust.isUgoira {
                    shelfBadge("GIF")
                }
                let pages = illust.pageCountNormalized()
                if pages > 1 {
                    shelfBadge("\(pages)P")
                }
                if illust.isAI && appState.runtime.settings.feedAIBadge {
                    shelfBadge("AI", tint: Color.purple.opacity(0.55))
                }
            }
            .padding(MacLayoutTokens.badgeInset)
        }
    }

    private func shelfBadge(_ text: String, tint: Color? = nil) -> some View {
        Text(text)
            .font(.system(size: MacLayoutTokens.badgeFontSize, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, MacLayoutTokens.badgeHorizontalPadding)
            .padding(.vertical, MacLayoutTokens.badgeVerticalPadding)
            .background {
                if let tint {
                    RoundedRectangle(cornerRadius: MacLayoutTokens.badgeCornerRadius, style: .continuous).fill(tint)
                } else {
                    RoundedRectangle(cornerRadius: MacLayoutTokens.badgeCornerRadius, style: .continuous)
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
