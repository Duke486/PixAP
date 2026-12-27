import AppKit
import Foundation
import PixAPCore
import SwiftUI

extension Notification.Name {
    static let pixapMacNovelBookmarkDidChange = Notification.Name("com.duke486.pixap.macNovelBookmarkDidChange")
}

/// Typed navigation destinations pushed inside the main window's `NavigationStack`.
enum MacNavigationDestination: Hashable, Sendable {
    case illust(id: Int, title: String?, initialPageIndex: Int = 0)
    case novel(id: Int, title: String?)
    case novelReader(id: Int, title: String?)
    case artist(userId: Int, name: String?, sourceMode: SubscriptionListMode? = nil)
    case following
    case userFollowing(userId: Int, name: String?)
    case mangaSeries(id: Int, title: String?)
    case novelSeries(id: Int, title: String?)
    case spotlight(articleId: String, title: String?)
    case spotlightList
    case subscriptionEditor(listId: UUID)
    case subscriptionNewEditor(draft: SubscriptionList)
    case subscriptionPreview(listId: UUID)
}

/// Active share payload exposed by the top-most detail view to the main window's top-right toolbar.
struct MacToolbarSharePayload: Equatable, Sendable {
    let title: String
    let url: URL
}

/// Unified user actions emitted by artwork waterfall cards and Infuse shelves.
enum MacArtworkCardAction: Sendable {
    case open(PixivIllust, openInNewWindow: Bool)
    case toggleBookmark(PixivIllust, forcePrivate: Bool?)
    case download(PixivIllust)
    case openArtist(userId: Int, name: String)
    case copyLink(PixivIllust)
    case muteUser(userId: Int, name: String)
    case muteIllust(PixivIllust)
    case reverseImageSearch(PixivIllust)
}

/// Unified user actions emitted by novel grid cards and shelves.
enum MacNovelCardAction: Sendable {
    case open(PixivNovel, openInNewWindow: Bool)
    case toggleBookmark(PixivNovel, forcePrivate: Bool?)
    case openArtist(userId: Int, name: String)
    case openSeries(id: Int, title: String)
    case copyLink(PixivNovel)
}

/// Ranking media category helpers shared across Ranking views and Mode Reorder popover.
enum MacRankingCategory: String, CaseIterable, Identifiable, Sendable {
    case illust
    case manga
    case novel

    var id: String { rawValue }

    init(from tab: MacRankingTab) {
        switch tab {
        case .illust: self = .illust
        case .manga: self = .manga
        case .novel: self = .novel
        }
    }
}

@MainActor
extension MacAppState {
    /// Opens an illustration either in a secondary window (`macOpenArtworkInNewWindow` or `⌘+Click`)
    /// or inline inside the main window's `NavigationStack`.
    // 用户决策：macOS 默认在主窗口内打开作品，设置中提供「默认在新窗口打开作品」（默认关闭），且始终支持 ⌘+点击 / 右键新窗口打开。
    func openIllust(_ illust: PixivIllust, initialPageIndex: Int = 0, forceNewWindow: Bool = false) {
        openIllust(id: illust.id, title: illust.title, initialPageIndex: initialPageIndex, forceNewWindow: forceNewWindow)
    }

    func openIllust(id: Int, title: String? = nil, initialPageIndex: Int = 0, forceNewWindow: Bool = false) {
        let shouldUseNewWindow = forceNewWindow
            || NSEvent.modifierFlags.contains(.command)
            || runtime.settings.macOpenArtworkInNewWindow
        if shouldUseNewWindow {
            pendingArtworkRequest = MacArtworkWindowRequest(
                illustId: id,
                title: title,
                initialPageIndex: initialPageIndex
            )
        } else {
            pushDestination(
                MacNavigationDestination.illust(
                    id: id,
                    title: title,
                    initialPageIndex: initialPageIndex
                )
            )
        }
    }

    func openNovel(_ novel: PixivNovel, forceNewWindow: Bool = false) {
        openNovel(id: novel.id, title: novel.title, forceNewWindow: forceNewWindow)
    }

    func openNovel(id: Int, title: String? = nil, forceNewWindow: Bool = false) {
        let shouldUseNewWindow = forceNewWindow
            || NSEvent.modifierFlags.contains(.command)
            || runtime.settings.macOpenArtworkInNewWindow
        if shouldUseNewWindow {
            pendingNovelRequest = MacNovelWindowRequest(novelId: id, title: title)
        } else {
            pushDestination(MacNavigationDestination.novel(id: id, title: title))
        }
    }

    func openNovelReader(id: Int, title: String? = nil, forceNewWindow: Bool = false) {
        if forceNewWindow || NSEvent.modifierFlags.contains(.command) {
            pendingNovelRequest = MacNovelWindowRequest(novelId: id, title: title)
        } else {
            pushDestination(MacNavigationDestination.novelReader(id: id, title: title))
        }
    }

    func openFollowing() {
        pushDestination(MacNavigationDestination.following)
    }

    func openUserFollowing(userId: Int, name: String? = nil) {
        guard userId > 0 else { return }
        pushDestination(MacNavigationDestination.userFollowing(userId: userId, name: name))
    }

    func openSpotlightList() {
        pushDestination(MacNavigationDestination.spotlightList)
    }

    func openArtist(userId: Int, name: String? = nil, sourceMode: SubscriptionListMode? = nil) {
        guard userId > 0 else { return }
        pushDestination(MacNavigationDestination.artist(userId: userId, name: name, sourceMode: sourceMode))
    }

    func openMangaSeries(id: Int, title: String? = nil) {
        guard id > 0 else { return }
        pushDestination(MacNavigationDestination.mangaSeries(id: id, title: title))
    }

    func openNovelSeries(id: Int, title: String? = nil) {
        guard id > 0 else { return }
        pushDestination(MacNavigationDestination.novelSeries(id: id, title: title))
    }

    func openSpotlight(articleId: String, title: String? = nil) {
        guard !articleId.isEmpty else { return }
        pushDestination(MacNavigationDestination.spotlight(articleId: articleId, title: title))
    }

    @discardableResult
    func toggleIllustBookmark(_ illust: PixivIllust, forcePrivate: Bool? = nil) async -> Bool {
        let lang = runtime.settings.language
        do {
            let newState = try await runtime.toggleBookmark(
                illustId: illust.id,
                currentlyBookmarked: illust.isBookmarked,
                forcePrivate: forcePrivate
            )
            if let accountKey = runtime.auth.activeScopeSnapshot.persistenceAccountKey {
                if newState {
                    let inputs = illust.tags.map {
                        BookmarkTagInput(jp: $0.name, translated: $0.translatedName)
                    }
                    try? runtime.bookmarkTagIndexStore.indexWorkTags(
                        accountKey: accountKey,
                        mediaType: .illustManga,
                        workId: illust.id,
                        tags: inputs
                    )
                } else {
                    try? runtime.bookmarkTagIndexStore.removeWork(
                        accountKey: accountKey,
                        mediaType: .illustManga,
                        workId: illust.id
                    )
                }
            }
            let message = newState
                ? PixAPL10n.text("bookmarked", language: lang, fallback: "已收藏")
                : PixAPL10n.text("unbookmarked", language: lang, fallback: "已取消收藏")
            showToast(message)
            return newState
        } catch {
            showToast(error.localizedDescription, isError: true)
            return illust.isBookmarked
        }
    }

    @discardableResult
    func toggleNovelBookmark(_ novel: PixivNovel, forcePrivate: Bool? = nil) async -> Bool {
        let lang = runtime.settings.language
        let targetState = forcePrivate != nil ? true : !novel.isBookmarked
        let restrict = (forcePrivate ?? runtime.settings.defaultPrivateLike) ? "private" : "public"
        do {
            try await runtime.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: targetState,
                restrict: restrict
            )
            if let accountKey = runtime.auth.activeScopeSnapshot.persistenceAccountKey {
                if targetState {
                    let inputs = novel.tags.map {
                        BookmarkTagInput(jp: $0.name, translated: $0.translatedName)
                    }
                    try? runtime.bookmarkTagIndexStore.indexWorkTags(
                        accountKey: accountKey,
                        mediaType: .novel,
                        workId: novel.id,
                        tags: inputs
                    )
                } else {
                    try? runtime.bookmarkTagIndexStore.removeWork(
                        accountKey: accountKey,
                        mediaType: .novel,
                        workId: novel.id
                    )
                }
            }
            NotificationCenter.default.post(
                name: .pixapMacNovelBookmarkDidChange,
                object: nil,
                userInfo: ["novelId": novel.id, "bookmarked": targetState]
            )
            let message = targetState
                ? PixAPL10n.text("bookmarked", language: lang, fallback: "已收藏")
                : PixAPL10n.text("unbookmarked", language: lang, fallback: "已取消收藏")
            showToast(message)
            return targetState
        } catch {
            showToast(error.localizedDescription, isError: true)
            return novel.isBookmarked
        }
    }

    func enqueueDownload(for illust: PixivIllust) {
        let lang = runtime.settings.language
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let count = try await self.runtime.saveAllPages(illustId: illust.id)
                let msg = count > 1
                    ? String(
                        format: PixAPL10n.text("queued_n_pages_download", language: lang, fallback: "已加入下载队列（%d 页）"),
                        count
                    )
                    : PixAPL10n.text("queued_download", language: lang, fallback: "已加入下载队列")
                self.showToast(msg)
            } catch {
                self.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    func copyIllustLink(_ illust: PixivIllust) {
        let urlString = "https://www.pixiv.net/artworks/\(illust.id)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        showToast(PixAPL10n.text("copied", language: runtime.settings.language, fallback: "已复制链接"))
    }

    func copyNovelLink(_ novel: PixivNovel) {
        let urlString = "https://www.pixiv.net/novel/show.php?id=\(novel.id)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
        showToast(PixAPL10n.text("copied", language: runtime.settings.language, fallback: "已复制链接"))
    }

    func muteUser(userId: Int, name: String) {
        do {
            _ = try runtime.muteStore.addBanUser(userId: String(userId), name: name)
            showToast(PixAPL10n.text("muted_user", language: runtime.settings.language, fallback: "已屏蔽该画师"))
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func muteIllust(_ illust: PixivIllust) {
        do {
            _ = try runtime.muteStore.addBanIllust(illustId: String(illust.id), name: illust.title)
            showToast(PixAPL10n.text("muted_artwork", language: runtime.settings.language, fallback: "已屏蔽该作品"))
        } catch {
            showToast(error.localizedDescription, isError: true)
        }
    }

    func handleArtworkAction(
        _ action: MacArtworkCardAction,
        onBookmarkChanged: ((Int, Bool) -> Void)? = nil,
        onMuted: ((Int) -> Void)? = nil
    ) {
        switch action {
        case let .open(illust, openInNewWindow):
            openIllust(illust, forceNewWindow: openInNewWindow)
        case let .toggleBookmark(illust, forcePrivate):
            Task { @MainActor [weak self] in
                guard let self else { return }
                let state = await self.toggleIllustBookmark(illust, forcePrivate: forcePrivate)
                onBookmarkChanged?(illust.id, state)
            }
        case let .download(illust):
            enqueueDownload(for: illust)
        case let .openArtist(userId, name):
            openArtist(userId: userId, name: name, sourceMode: .illust)
        case let .copyLink(illust):
            copyIllustLink(illust)
        case let .muteUser(userId, name):
            muteUser(userId: userId, name: name)
            onMuted?(userId)
        case let .muteIllust(illust):
            muteIllust(illust)
            onMuted?(illust.id)
        case let .reverseImageSearch(illust):
            if let url = URL(string: illust.imageUrls.medium) {
                pendingReverseSearchImageURL = url
                if selectedPinnedSubscriptionId != nil {
                    selectedPinnedSubscriptionId = nil
                }
                selectedSection = .reverseSearch
                reopenMainWindowRevision &+= 1
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func handleNovelAction(
        _ action: MacNovelCardAction,
        onBookmarkChanged: ((Int, Bool) -> Void)? = nil
    ) {
        switch action {
        case let .open(novel, openInNewWindow):
            openNovel(novel, forceNewWindow: openInNewWindow)
        case let .toggleBookmark(novel, forcePrivate):
            Task { @MainActor [weak self] in
                guard let self else { return }
                let state = await self.toggleNovelBookmark(novel, forcePrivate: forcePrivate)
                onBookmarkChanged?(novel.id, state)
            }
        case let .openArtist(userId, name):
            openArtist(userId: userId, name: name, sourceMode: .novel)
        case let .openSeries(id, title):
            openNovelSeries(id: id, title: title)
        case let .copyLink(novel):
            copyNovelLink(novel)
        }
    }

    @discardableResult
    func setUserFollow(
        userId: Int,
        followed: Bool,
        restrict: String = "public",
        clearFeedCacheOnUnfollow: Bool = false
    ) async -> Bool {
        guard userId > 0 else { return false }
        let lang = runtime.settings.language
        let scopeKey = runtime.auth.activeScopeSnapshot.scopeKey
        do {
            if followed {
                try await runtime.api.postFollowUser(userId: userId, restrict: restrict)
                let msg = restrict == "private"
                    ? macL10n("private_followed", language: lang, fallback: "已悄悄关注")
                    : macL10n("followed", language: lang, fallback: "已关注")
                showToast(msg)
            } else {
                try await runtime.api.postUnfollowUser(userId: userId)
                if clearFeedCacheOnUnfollow {
                    runtime.feedArtistCacheStore.removeArtist(userId: userId, scopeKey: scopeKey)
                }
                showToast(macL10n("unfollowed", language: lang, fallback: "已取消关注"))
            }
            return true
        } catch {
            showToast(error.localizedDescription, isError: true)
            return false
        }
    }
}

// MARK: - Shared Color, Language & Localization Helpers

extension Color {
    init(pixapARGB argb: Int) {
        let rgb = UInt32(truncatingIfNeeded: argb)
        self.init(
            red: Double((rgb >> 16) & 255) / 255.0,
            green: Double((rgb >> 8) & 255) / 255.0,
            blue: Double(rgb & 255) / 255.0
        )
    }
}

extension AppLanguage {
    func pick(en: String, zhCN: String, zhTW: String, ja: String, ko: String) -> String {
        switch self {
        case .enUS: return en
        case .zhCN: return zhCN
        case .zhTW: return zhTW
        case .ja: return ja
        case .ko: return ko
        }
    }
}

func macL10n(_ key: String, language: AppLanguage, fallback: String) -> String {
    PixAPL10n.text(key, language: language, fallback: fallback)
}

// MARK: - Shared Public / Private Scope & Glass Segmented Capsule

/// Unified `公开 / 私密` visibility scope shared across Following, Bookmarks, and Artist Profile.
// 用户决策：全站私密收藏与私密关注统一称「私密」。
enum MacPublicPrivateScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case publicOnly = "public"
    case privateOnly = "private"

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .publicOnly: return macL10n("public", language: language, fallback: "公开")
        case .privateOnly: return macL10n("private_label", language: language, fallback: "私密")
        }
    }
}

/// Single-layer Liquid Glass segmented capsule control shared across feed/library/profile tabs.
struct MacGlassSegmentedCapsule<Option: Identifiable & Hashable>: View {
    @Environment(\.colorScheme) private var colorScheme

    let options: [Option]
    @Binding var selection: Option
    var spacing: CGFloat = MacLayoutTokens.segmentItemSpacing
    var font: Font = .system(size: MacLayoutTokens.segmentFontSize)
    var horizontalPadding: CGFloat = MacLayoutTokens.segmentItemHorizontalPadding
    var verticalPadding: CGFloat = MacLayoutTokens.segmentItemVerticalPadding
    var animation: Animation = .easeInOut(duration: 0.18)
    var useSolidFallback: Bool = false
    let title: (Option) -> String
    var onSelect: ((Option) -> Void)? = nil

    var body: some View {
        let bar = HStack(spacing: spacing) {
            ForEach(options) { option in
                let selected = selection == option
                Button {
                    guard selection != option else { return }
                    withAnimation(animation) {
                        selection = option
                    }
                    onSelect?(option)
                } label: {
                    Text(title(option))
                        .font(font.weight(selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .padding(.horizontal, horizontalPadding)
                        .padding(.vertical, verticalPadding)
                        .background(selected ? Color.accentColor : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(MacLayoutTokens.segmentTrackPadding)

        if useSolidFallback {
            bar
                .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.055), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
        } else {
            bar.glassEffect(.regular, in: .capsule)
        }
    }
}

// MARK: - Shared Split Follow Control & 3-Up Artist Preview Card

/// Split follow capsule (`[ + 关注 | ▾ ]`) with Public / Private / Unfollow menu.
struct MacFollowSplitControl: View {
    @Environment(\.colorScheme) private var colorScheme

    let isFollowed: Bool
    let isUpdating: Bool
    let language: AppLanguage
    var showLeadingIcon: Bool = true
    var showDivider: Bool = true
    var followedForeground: Color = .primary
    var followedBackground: Color? = nil
    var leadingPadding: CGFloat = MacLayoutTokens.followHorizontalPadding
    var trailingPadding: CGFloat = MacLayoutTokens.followSplitTrailingPadding
    var verticalPadding: CGFloat = MacLayoutTokens.followVerticalPadding
    var menuHorizontalPadding: CGFloat = MacLayoutTokens.followSplitChevronHorizontalPadding
    var chevronSize: CGFloat = MacLayoutTokens.followSplitChevronIconSize
    let onSelect: (_ followed: Bool, _ restrict: String) -> Void

    private var resolvedFollowedBackground: Color {
        if let followedBackground { return followedBackground }
        return colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.08)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { onSelect(!isFollowed, "public") } label: {
                HStack(spacing: 4) {
                    if showLeadingIcon {
                        Image(systemName: isFollowed ? "checkmark" : "plus")
                            .font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                    }
                    Text(
                        isFollowed
                            ? macL10n("following", language: language, fallback: "已关注")
                            : macL10n("follow", language: language, fallback: "关注")
                    )
                    .font(.caption.weight(.semibold))
                }
                .foregroundStyle(isFollowed ? followedForeground : Color.white)
                .padding(.leading, leadingPadding)
                .padding(.trailing, trailingPadding)
                .padding(.vertical, verticalPadding)
            }
            .buttonStyle(.plain)
            .disabled(isUpdating)

            if showDivider {
                Divider()
                    .frame(height: MacLayoutTokens.followSplitDividerHeight)
                    .overlay(isFollowed ? Color.primary.opacity(0.20) : Color.white.opacity(0.35))
            }

            Menu {
                Button { onSelect(true, "public") } label: {
                    Label(macL10n("public_follow", language: language, fallback: "公开关注"), systemImage: "person.badge.plus")
                }
                Button { onSelect(true, "private") } label: {
                    Label(macL10n("private_follow", language: language, fallback: "悄悄关注"), systemImage: "eye.slash")
                }
                if isFollowed {
                    Divider()
                    Button(role: .destructive) { onSelect(false, "public") } label: {
                        Label(macL10n("unfollow", language: language, fallback: "取消关注"), systemImage: "person.badge.minus")
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: chevronSize, weight: .bold))
                    .foregroundStyle(isFollowed ? followedForeground : Color.white)
                    .padding(.horizontal, menuHorizontalPadding)
                    .padding(.vertical, verticalPadding)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(isUpdating)
        }
        .background(isFollowed ? resolvedFollowedBackground : Color.accentColor, in: Capsule())
    }
}

/// Authentic 3-up artist preview card: 3 seamless 1:1 square thumbnails + 60pt avatar/name/action bar + dark shadow 0.22.
// 用户决策：画师卡顶 3 张无缝 1:1 方图 + 底 60pt 头像栏，深色画师卡阴影 0.22。
struct MacArtistPreviewCard<TrailingControl: View>: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let user: PixivUser
    let illusts: [PixivIllust]
    let language: AppLanguage
    var cornerRadius: CGFloat = 14
    var avatarSize: CGFloat = 38
    var thumbnailMaxPixelSize: Int = 420
    var includeArtworkContextMenu: Bool = false
    let onOpenArtist: () -> Void
    let onOpenIllust: (PixivIllust, Bool) -> Void
    @ViewBuilder let trailingControl: () -> TrailingControl

    private var cardSurface: Color {
        colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor)
    }

    var body: some View {
        let previewIllusts = Array(illusts.prefix(3))
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    if previewIllusts.indices.contains(index) {
                        artworkSquareTile(previewIllusts[index])
                    } else {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(
                                Rectangle()
                                    .fill(colorScheme == .dark ? Color(white: 0.11) : Color.primary.opacity(0.04))
                            )
                    }
                }
            }

            HStack(spacing: 11) {
                Button(action: onOpenArtist) {
                    HStack(spacing: 10) {
                        MacAsyncImageView(
                            urlString: user.profileImageUrls.medium,
                            maxPixelSize: 160,
                            contentMode: .fill
                        )
                        .frame(width: avatarSize, height: avatarSize)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75)
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name.isEmpty ? "#\(user.id)" : user.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(user.account.isEmpty ? "ID \(user.id)" : "@\(user.account)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                trailingControl()
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .background(cardSurface)
        }
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08), radius: 10, y: 4)
    }

    @ViewBuilder
    private func artworkSquareTile(_ illust: PixivIllust) -> some View {
        let rawDecision = appState.runtime.evaluateContentFilter(for: illust, allowAI: true)
        let coverDecision: ContentFilterDecision = rawDecision == .hide ? .replace : rawDecision
        let previewURL = illust.imageUrls.squareMedium.isEmpty ? illust.imageUrls.medium : illust.imageUrls.squareMedium

        let tile = Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if coverDecision != .replace {
                    MacAsyncImageView(urlString: previewURL, maxPixelSize: thumbnailMaxPixelSize, contentMode: .fill)
                }
            }
            .clipped()
            .macContentFilterOverlay(decision: coverDecision, seed: illust.id)
            .contentShape(Rectangle())
            .onTapGesture {
                onOpenIllust(illust, NSEvent.modifierFlags.contains(.command))
            }

        if includeArtworkContextMenu {
            tile.contextMenu {
                Button { onOpenIllust(illust, false) } label: {
                    Label(macL10n("mac_open", language: language, fallback: "打开作品"), systemImage: "photo")
                }
                Button { onOpenIllust(illust, true) } label: {
                    Label(macL10n("mac_open_in_new_window", language: language, fallback: "在新窗口打开"), systemImage: "macwindow.badge.plus")
                }
                Divider()
                Button { appState.enqueueDownload(for: illust) } label: {
                    Label(macL10n("download", language: language, fallback: "下载原图"), systemImage: "arrow.down.circle")
                }
                Button { appState.copyIllustLink(illust) } label: {
                    Label(macL10n("copy_link", language: language, fallback: "复制链接"), systemImage: "link")
                }
                Divider()
                Button(action: onOpenArtist) {
                    Label(macL10n("artist_profile", language: language, fallback: "查看画师主页"), systemImage: "person.crop.circle")
                }
            }
        } else {
            tile
        }
    }
}

// MARK: - Shared Status & Login Placeholders

enum MacPlaceholderState {
    case loading(message: String? = nil)
    case error(message: String, onRetry: () -> Void, prominent: Bool = false)
    case empty(symbol: String? = "tray", message: String? = nil, onRefresh: (() -> Void)? = nil)
}

struct MacStatusPlaceholderView: View {
    let state: MacPlaceholderState
    let language: AppLanguage

    var body: some View {
        VStack(spacing: MacLayoutTokens.statusErrorSpacing) {
            switch state {
            case let .loading(message):
                ProgressView()
                if let message {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            case let .error(message, onRetry, prominent):
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: MacLayoutTokens.statusErrorIconSize, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: MacLayoutTokens.statusErrorMessageMaxWidth)
                if prominent {
                    Button(macL10n("retry", language: language, fallback: "重试"), action: onRetry)
                        .buttonStyle(.glassProminent)
                } else {
                    Button(macL10n("retry", language: language, fallback: "重试"), action: onRetry)
                        .buttonStyle(.glass)
                }
            case let .empty(symbol, message, onRefresh):
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light))
                        .foregroundStyle(.secondary)
                }
                Text(message ?? macL10n("empty_state_meow", language: language, fallback: "这里什么也没有喵"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let onRefresh {
                    Button(macL10n("refresh", language: language, fallback: "刷新"), action: onRefresh)
                        .buttonStyle(.glass)
                }
            }
        }
        .padding(MacLayoutTokens.statusErrorPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MacLoginRequiredView: View {
    let symbol: String
    let messageKey: String
    let fallbackMessage: String
    let language: AppLanguage
    let onLogin: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 38))
                .foregroundStyle(.secondary)
            Text(macL10n(messageKey, language: language, fallback: fallbackMessage))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(action: onLogin) {
                Label(
                    macL10n("quick_view_login_button", language: language, fallback: "登录 Pixiv"),
                    systemImage: "person.crop.circle.badge.plus"
                )
            }
            .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shared zero-`GeometryReader` wrapping chip flow layout for native macOS popovers and inspectors.
struct MacFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedWidth = proposal.width
        let maxWidth = proposedWidth.map { max(120, $0) } ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0
        let itemProposal = maxWidth.isFinite ? ProposedViewSize(width: maxWidth, height: nil) : .unspecified

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            maxUsedWidth = max(maxUsedWidth, currentX + size.width)
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        let resolvedWidth = maxWidth.isFinite ? maxWidth : maxUsedWidth
        return CGSize(width: resolvedWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = max(120, bounds.width)
        let itemProposal = ProposedViewSize(width: maxWidth, height: nil)
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(itemProposal)
            if currentX > bounds.minX, (currentX - bounds.minX) + size.width > maxWidth {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
