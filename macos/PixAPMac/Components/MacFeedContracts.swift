import AppKit
import Foundation
import PixAPCore
import SwiftUI

/// Typed navigation destinations pushed inside the main window's `NavigationStack`.
enum MacNavigationDestination: Hashable, Sendable {
    case illust(id: Int, title: String?, initialPageIndex: Int = 0)
    case novel(id: Int, title: String?)
    case novelReader(id: Int, title: String?)
    case artist(userId: Int, name: String?)
    case following
    case userFollowing(userId: Int, name: String?)
    case mangaSeries(id: Int, title: String?)
    case novelSeries(id: Int, title: String?)
    case spotlight(articleId: String, title: String?)
    case spotlightList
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
        let shouldUseNewWindow = forceNewWindow
            || NSEvent.modifierFlags.contains(.command)
            || runtime.settings.macOpenArtworkInNewWindow
        if shouldUseNewWindow {
            pendingArtworkRequest = MacArtworkWindowRequest(
                illustId: illust.id,
                title: illust.title,
                initialPageIndex: initialPageIndex
            )
        } else {
            navigationPath.append(
                MacNavigationDestination.illust(
                    id: illust.id,
                    title: illust.title,
                    initialPageIndex: initialPageIndex
                )
            )
        }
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
            navigationPath.append(
                MacNavigationDestination.illust(
                    id: id,
                    title: title,
                    initialPageIndex: initialPageIndex
                )
            )
        }
    }

    func openNovel(_ novel: PixivNovel, forceNewWindow: Bool = false) {
        let shouldUseNewWindow = forceNewWindow
            || NSEvent.modifierFlags.contains(.command)
            || runtime.settings.macOpenArtworkInNewWindow
        if shouldUseNewWindow {
            pendingNovelRequest = MacNovelWindowRequest(novelId: novel.id, title: novel.title)
        } else {
            navigationPath.append(MacNavigationDestination.novel(id: novel.id, title: novel.title))
        }
    }

    func openNovel(id: Int, title: String? = nil, forceNewWindow: Bool = false) {
        let shouldUseNewWindow = forceNewWindow
            || NSEvent.modifierFlags.contains(.command)
            || runtime.settings.macOpenArtworkInNewWindow
        if shouldUseNewWindow {
            pendingNovelRequest = MacNovelWindowRequest(novelId: id, title: title)
        } else {
            navigationPath.append(MacNavigationDestination.novel(id: id, title: title))
        }
    }

    func openNovelReader(id: Int, title: String? = nil, forceNewWindow: Bool = false) {
        if forceNewWindow || NSEvent.modifierFlags.contains(.command) {
            pendingNovelRequest = MacNovelWindowRequest(novelId: id, title: title)
        } else {
            navigationPath.append(MacNavigationDestination.novelReader(id: id, title: title))
        }
    }

    func openFollowing() {
        navigationPath.append(MacNavigationDestination.following)
    }

    func openUserFollowing(userId: Int, name: String? = nil) {
        guard userId > 0 else { return }
        navigationPath.append(MacNavigationDestination.userFollowing(userId: userId, name: name))
    }

    func openSpotlightList() {
        navigationPath.append(MacNavigationDestination.spotlightList)
    }

    func openArtist(userId: Int, name: String? = nil) {
        guard userId > 0 else { return }
        navigationPath.append(MacNavigationDestination.artist(userId: userId, name: name))
    }

    func openMangaSeries(id: Int, title: String? = nil) {
        guard id > 0 else { return }
        navigationPath.append(MacNavigationDestination.mangaSeries(id: id, title: title))
    }

    func openNovelSeries(id: Int, title: String? = nil) {
        guard id > 0 else { return }
        navigationPath.append(MacNavigationDestination.novelSeries(id: id, title: title))
    }

    func openSpotlight(articleId: String, title: String? = nil) {
        guard !articleId.isEmpty else { return }
        navigationPath.append(MacNavigationDestination.spotlight(articleId: articleId, title: title))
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
            openArtist(userId: userId, name: name)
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
                selectedSection = .reverseSearch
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
            openArtist(userId: userId, name: name)
        case let .openSeries(id, title):
            openNovelSeries(id: id, title: title)
        case let .copyLink(novel):
            copyNovelLink(novel)
        }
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
