import AppKit
import PixAPCore
import SwiftUI

/// Scope filter for Followed Artists feed (Good Friends / MyPixiv merged as「好友」).
// 用户决策：动态筛选固定「全部 / 公开 / 私密 / 好友」，好 P 友并入「好友」，全站统一称「私密」。
enum MacFeedScopeFilter: String, CaseIterable, Identifiable, Hashable {
    case all
    case publicOnly = "public"
    case privateOnly = "private"
    case friends

    var id: String { rawValue }

    var apiRestrict: String {
        switch self {
        case .all, .friends: return "all"
        case .publicOnly: return "public"
        case .privateOnly: return "private"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .all: return PixAPL10n.text("all", language: language, fallback: "全部")
        case .publicOnly: return PixAPL10n.text("public", language: language, fallback: "公开")
        case .privateOnly: return PixAPL10n.text("private_label", language: language, fallback: "私密")
        case .friends: return PixAPL10n.text("feed_scope_friends", language: language, fallback: "好友")
        }
    }
}

enum MacWatchlistFilter: String, CaseIterable, Identifiable, Hashable {
    case all, manga, novel
    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .all: return PixAPL10n.text("all", language: language, fallback: "全部")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        }
    }
}

/// Shared pill button used by Feed scope & watchlist filters.
struct MacFeedPillButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let label = Text(title)
            .font(.system(size: MacLayoutTokens.segmentFontSize, weight: isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, MacLayoutTokens.segmentItemHorizontalPadding)
            .padding(.vertical, MacLayoutTokens.segmentItemVerticalPadding)

        if isSelected {
            Button(action: action) {
                label.background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
        } else {
            Button(action: action) {
                label.contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }
}

/// Compact banner pill shown when filtering the feed by a specific artist from the avatar strip.
struct MacFeedSelectedArtistBanner: View {
    let artist: CachedFeedArtist
    let language: AppLanguage
    let onOpenProfile: () -> Void
    let onClear: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onOpenProfile) {
                HStack(spacing: 5) {
                    Text(PixAPL10n.text("feed_view_artist_profile", language: language, fallback: "查看画师主页"))
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.accentColor.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .help(artist.name)

            Button(action: onClear) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(PixAPL10n.text("feed_all_updates", language: language, fallback: "全部动态"))
        }
    }
}

/// Horizontal followed-artist avatar strip matching mobile 1:1:
/// - Order: `全部动态` -> followed artists (newest work first + `FeedArtistCacheStore` fallback) -> borderless `全部关注`.
/// - Activation: click `全部动态` to clear filter; click unselected artist to filter feed inline; click selected artist again to open profile.
/// - Compact `84pt` height, `48pt` avatars in `54pt` ring frame, `64pt` item width, `6pt` spacing, `16pt` horizontal padding, NO green dots, `0.28s` opacity cross-fade.
// 用户决策：动态页顶部画师头像条不加绿点，首位「全部动态」，按当前分栏新作最新排序（区分插画与小说，支持单画师刷屏缓存补齐），点击未选中画师筛选动态、再次点击进主页，末尾无边框「全部关注」按钮推入关注列表支持返回。
struct MacFeedArtistStripView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    static let stripHeight: CGFloat = 84

    let artists: [CachedFeedArtist]
    let selectedArtistId: Int?
    let transitionKey: String
    let onSelectAllFeed: () -> Void
    let onSelectArtist: (CachedFeedArtist) -> Void
    let onOpenArtistProfile: (CachedFeedArtist) -> Void
    let onTapAllFollowing: () -> Void

    @State private var hoveredKey: String?

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        ZStack(alignment: .leading) {
            MacHorizontalScrollView(stepWidth: 320, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    allFeedButton
                    ForEach(artists) { artist in
                        artistAvatarButton(artist)
                    }
                    allFollowingButton
                }
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.vertical, 4)
            }
            .frame(height: Self.stripHeight)
            .id(transitionKey)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.28), value: transitionKey)
        .frame(maxWidth: .infinity, minHeight: Self.stripHeight, maxHeight: Self.stripHeight, alignment: .leading)
    }

    private var allFeedButton: some View {
        let isSelected = selectedArtistId == nil
        let isHovered = hoveredKey == "all_feed"
        return Button(action: onSelectAllFeed) {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                                : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                        )
                        .frame(width: 48, height: 48)
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                }
                .frame(width: 54, height: 54)
                .overlay(
                    Circle().strokeBorder(
                        isSelected
                            ? Color.accentColor
                            : (isHovered ? Color.accentColor.opacity(0.55) : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08)),
                        lineWidth: isSelected ? 2 : 1
                    )
                )
                .scaleEffect(isHovered ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)

                Text(PixAPL10n.text("feed_all_updates", language: lang, fallback: "全部动态"))
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : (isHovered ? .primary : .secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 62)
            }
            .frame(width: 64, height: 74)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredKey = "all_feed" }
            else if hoveredKey == "all_feed" { hoveredKey = nil }
        }
    }

    private func artistAvatarButton(_ artist: CachedFeedArtist) -> some View {
        let isSelected = selectedArtistId == artist.userId
        let key = "artist_\(artist.userId)"
        let isHovered = hoveredKey == key
        return Button {
            if NSEvent.modifierFlags.contains(.command) || isSelected {
                onOpenArtistProfile(artist)
            } else {
                onSelectArtist(artist)
            }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                    MacAsyncImageView(urlString: artist.avatarURL, maxPixelSize: 160, contentMode: .fill)
                        .clipShape(Circle())
                }
                .frame(width: 48, height: 48)
                .frame(width: 54, height: 54)
                .overlay(
                    Circle().strokeBorder(
                        isSelected
                            ? Color.accentColor
                            : (isHovered ? Color.accentColor.opacity(0.65) : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10)),
                        lineWidth: isSelected ? 2 : (isHovered ? 1.5 : 0.75)
                    )
                )
                .scaleEffect(isHovered ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)

                Text(artist.name.isEmpty ? "#\(artist.userId)" : artist.name)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.accentColor : (isHovered ? .primary : .secondary))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 62)
            }
            .frame(width: 64, height: 74)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(
            isSelected
                ? "\(artist.name) · " + PixAPL10n.text("feed_tap_again_open_profile", language: lang, fallback: "再次点击进入画师主页")
                : artist.name
        )
        .onHover { hovering in
            if hovering { hoveredKey = key }
            else if hoveredKey == key { hoveredKey = nil }
        }
        .contextMenu {
            if !isSelected {
                Button {
                    onSelectArtist(artist)
                } label: {
                    Label(PixAPL10n.text("feed_filter_by_artist", language: lang, fallback: "筛选该画师动态"), systemImage: "line.3.horizontal.decrease.circle")
                }
            }
            Button {
                onOpenArtistProfile(artist)
            } label: {
                Label(PixAPL10n.text("view_artist", language: lang, fallback: "查看画师主页"), systemImage: "person.crop.circle")
            }
            Button {
                let link = "https://www.pixiv.net/users/\(artist.userId)"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                appState.showToast(PixAPL10n.text("copied", language: lang, fallback: "已复制链接"))
            } label: {
                Label(PixAPL10n.text("copy_link", language: lang, fallback: "复制画师链接"), systemImage: "link")
            }
            Divider()
            Button(role: .destructive) {
                appState.muteUser(userId: artist.userId, name: artist.name)
            } label: {
                Label(PixAPL10n.text("mute_artist", language: lang, fallback: "屏蔽该画师"), systemImage: "hand.raised")
            }
        }
    }

    private var allFollowingButton: some View {
        let isHovered = hoveredKey == "all_following"
        return Button(action: onTapAllFollowing) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(
                        isHovered
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.12)
                            : Color.clear
                    )
                    .frame(width: 48, height: 48)
                    Image(systemName: "chevron.right.circle")
                        .font(.system(size: 21, weight: .regular))
                        .foregroundStyle(isHovered ? Color.accentColor : Color.secondary)
                }
                .frame(width: 54, height: 54)

                Text(PixAPL10n.text("feed_all_following", language: lang, fallback: "全部关注"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isHovered ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 62)
            }
            .frame(width: 64, height: 74)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { hoveredKey = "all_following" }
            else if hoveredKey == "all_following" { hoveredKey = nil }
        }
    }
}

// MARK: - Watchlist Subviews (Shared with MacFeedView)

struct MacFeedWatchlistHeaderView: View {
    @Environment(\.colorScheme) private var colorScheme
    let user: PixivUser?
    let title: String
    let updated: String
    let badge: String
    let onOpenArtist: (Int, String) -> Void
    let onOpenSeries: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if let user, user.id > 0 {
                Button { onOpenArtist(user.id, user.name) } label: {
                    MacAsyncImageView(urlString: user.profileImageUrls.medium, maxPixelSize: 120, contentMode: .fill)
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
            VStack(alignment: .leading, spacing: 2) {
                Button(action: onOpenSeries) {
                    HStack(spacing: 6) {
                        MacTranslatedText(title, priority: .normal, debounceMs: 30)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(badge).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                HStack(spacing: 8) {
                    if let user, !user.name.isEmpty {
                        Button { onOpenArtist(user.id, user.name) } label: {
                            Text(user.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.buttonStyle(.plain)
                    }
                    if !updated.isEmpty { Text(updated).font(.caption2).foregroundStyle(.tertiary) }
                }
            }
            Spacer(minLength: 8)
            Button(action: onOpenSeries) {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(6)
            }.buttonStyle(.plain)
        }
    }
}

struct MacFeedWatchlistNovelCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let novel: PixivNovel
    let language: AppLanguage
    let onAction: (MacNovelCardAction) -> Void

    @State private var isHovered = false

    var body: some View {
        Button {
            onAction(.open(novel, openInNewWindow: NSEvent.modifierFlags.contains(.command)))
        } label: {
            HStack(spacing: 10) {
                MacAsyncImageView(urlString: novel.imageUrls.medium, maxPixelSize: 320, contentMode: .fill)
                    .frame(width: 86, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    MacTranslatedText(novel.title, priority: .normal, debounceMs: 30)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    if !novel.tags.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(Array(novel.tags.prefix(3).enumerated()), id: \.offset) { _, tag in
                                let official = tag.translatedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                                if !official.isEmpty {
                                    Text("#\(official)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                } else {
                                    MacTranslatedText(tag.name, prefix: "#", priority: .normal, debounceMs: 40)
                                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 2)
                    HStack(spacing: 10) {
                        if novel.textLength > 0 { Label("\(novel.textLength)", systemImage: "doc.text") }
                        if novel.totalBookmarks > 0 {
                            Label("\(novel.totalBookmarks)", systemImage: novel.isBookmarked ? "heart.fill" : "heart")
                                .foregroundStyle(novel.isBookmarked ? Color.pink : Color.secondary)
                        }
                    }
                    .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(width: 204, alignment: .leading)
            }
            .padding(10)
            .frame(height: MacLayoutTokens.watchlistNovelCardHeight)
            .background(
                colorScheme == .dark ? Color.white.opacity(isHovered ? 0.08 : 0.05) : Color.primary.opacity(isHovered ? 0.065 : 0.04),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.45) : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                        lineWidth: isHovered ? 1 : 0.6
                    )
            )
            .offset(y: isHovered ? -2 : 0)
            .animation(.easeOut(duration: 0.16), value: isHovered)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button {
                onAction(.open(novel, openInNewWindow: false))
            } label: {
                Label(PixAPL10n.text("open", language: language, fallback: "打开"), systemImage: "book")
            }
            Button {
                onAction(.open(novel, openInNewWindow: true))
            } label: {
                Label(PixAPL10n.text("mac_open_in_new_window", language: language, fallback: "在新窗口中打开"), systemImage: "macwindow.badge.plus")
            }
            Divider()
            Button {
                onAction(.toggleBookmark(novel, forcePrivate: nil))
            } label: {
                Label(
                    novel.isBookmarked
                        ? PixAPL10n.text("unbookmark", language: language, fallback: "取消收藏")
                        : PixAPL10n.text("bookmark", language: language, fallback: "收藏"),
                    systemImage: novel.isBookmarked ? "heart.slash" : "heart"
                )
            }
            Button {
                onAction(.toggleBookmark(novel, forcePrivate: true))
            } label: {
                Label(PixAPL10n.text("private_bookmark", language: language, fallback: "私密收藏"), systemImage: "lock.heart")
            }
            if novel.user.id > 0 {
                Divider()
                Button {
                    onAction(.openArtist(userId: novel.user.id, name: novel.user.name))
                } label: {
                    Label(PixAPL10n.text("view_artist", language: language, fallback: "查看画师主页"), systemImage: "person.crop.circle")
                }
            }
            Button {
                onAction(.copyLink(novel))
            } label: {
                Label(PixAPL10n.text("copy_link", language: language, fallback: "复制作品链接"), systemImage: "link")
            }
        }
    }
}

struct MacFeedWatchlistSkeletonShelf: View {
    @Environment(\.colorScheme) private var colorScheme
    let height: CGFloat
    var cardWidth: CGFloat = 176
    var cardCornerRadius: CGFloat = MacLayoutTokens.cardCornerRadius
    var verticalInset: CGFloat = 0

    var body: some View {
        HStack(spacing: MacLayoutTokens.shelfTileSpacing) {
            ForEach(0..<4, id: \.self) { _ in
                RoundedRectangle(cornerRadius: cardCornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05))
                    .frame(width: cardWidth, height: height)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .padding(.vertical, verticalInset)
    }
}

struct MacFeedWatchlistFallbackRow: View {
    let url: String
    let language: AppLanguage
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                if !url.isEmpty {
                    MacAsyncImageView(urlString: url, maxPixelSize: 320, contentMode: .fill)
                        .frame(width: 80, height: 104).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Text(PixAPL10n.text("view_series", language: language, fallback: "查看系列详情"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.accentColor)
                Spacer()
            }
            .padding(6)
        }
        .buttonStyle(.plain)
    }
}
