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
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(
                    isSelected
                        ? AnyShapeStyle(Color.accentColor)
                        : AnyShapeStyle(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.06)),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

/// Horizontal followed-artist avatar strip shared across Illust/Manga and Novel feed tabs.
/// Maintains a fixed uniform height (`88pt`) so switching feed tabs never causes layout jumps.
///
/// - NO unread green dots.
/// - Displays circular `48pt` avatars + single-line names + trailing borderless「全部关注」button.
/// - Smooth `0.28s` opacity cross-fade whenever tab or scope filter changes.
// 用户决策：动态页顶部画师头像条不加绿点，按当前分栏新作最新排序（区分插画与小说，支持单画师刷屏缓存补齐），切换作品类型或筛选器时采用 0.28s 淡入淡出过渡，末尾无边框「全部关注」按钮。
struct MacFeedArtistStripView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    static let stripHeight: CGFloat = 88

    let artists: [CachedFeedArtist]
    let transitionKey: String
    let onTapArtist: (CachedFeedArtist) -> Void

    @State private var hoveredArtistId: Int?
    @State private var isHoveringAllFollowing = false

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some View {
        ZStack(alignment: .leading) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(artists) { artist in
                        artistAvatarButton(artist)
                    }
                    allFollowingButton
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }
            .frame(height: Self.stripHeight)
            .id(transitionKey)
            .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.28), value: transitionKey)
        .frame(maxWidth: .infinity, minHeight: Self.stripHeight, maxHeight: Self.stripHeight, alignment: .leading)
    }

    private func artistAvatarButton(_ artist: CachedFeedArtist) -> some View {
        let isHovered = hoveredArtistId == artist.userId
        return Button {
            onTapArtist(artist)
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                    MacAsyncImageView(urlString: artist.avatarURL, maxPixelSize: 160, contentMode: .fill)
                        .clipShape(Circle())
                }
                .frame(width: 48, height: 48)
                .overlay(
                    Circle().strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.85) : Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10),
                        lineWidth: isHovered ? 1.8 : 0.75
                    )
                )
                .scaleEffect(isHovered ? 1.04 : 1.0)
                .animation(.easeOut(duration: 0.14), value: isHovered)

                Text(artist.name.isEmpty ? "#\(artist.userId)" : artist.name)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isHovered ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: 64)
            }
            .frame(width: 68, height: 74)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(artist.name)
        .onHover { hovering in
            if hovering {
                hoveredArtistId = artist.userId
            } else if hoveredArtistId == artist.userId {
                hoveredArtistId = nil
            }
        }
    }

    private var allFollowingButton: some View {
        Button {
            appState.selectedSection = .following
        } label: {
            VStack(spacing: 5) {
                ZStack {
                    Circle().fill(
                        isHoveringAllFollowing
                            ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                            : Color.clear
                    )
                    Image(systemName: "person.2")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(isHoveringAllFollowing ? Color.accentColor : Color.secondary)
                }
                .frame(width: 48, height: 48)

                Text(PixAPL10n.text("feed_all_following", language: lang, fallback: "全部关注"))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isHoveringAllFollowing ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                    .frame(width: 64)
            }
            .frame(width: 68, height: 74)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHoveringAllFollowing = $0 }
    }
}
