import PixAPCore
import UIKit

/// Shared artwork card context-menu factory used across native waterfall feeds
/// (`HomeFeedViewController`, `RankingViewController`, `QuickViewViewController`,
/// `SearchResultViewController`), preserving 100% parity for titles, SF Symbols,
/// destructive attributes, bookmark tag editor, and inline tag muting submenus.
@MainActor
enum ArtworkContextMenuFactory {
    static func makeConfiguration(
        for item: ArtworkCardItem,
        onSave: (() -> Void)? = nil,
        onBookmark: ((_ isPrivate: Bool) -> Void)? = nil,
        onEditBookmark: (() -> Void)? = nil,
        onMuteWork: @escaping () -> Void,
        onMuteAuthor: @escaping () -> Void,
        onMuteTag: ((String) -> Void)? = nil,
        onSetBookmark: ((_ bookmarked: Bool, _ isPrivate: Bool?) -> Void)? = nil
    ) -> UIContextMenuConfiguration {
        let lang = PixAPRuntime.shared.settings.language
        func l10n(_ key: String, fallback: String) -> String {
            PixAPL10n.text(key, language: lang, fallback: fallback)
        }

        let saveHandler = onSave ?? {
            Task {
                await NativeCoreService.shared.saveArtwork(id: item.id, page: 0)
            }
        }
        let performBookmark: (_ targetBookmarked: Bool, _ forcePrivate: Bool?, _ legacyIsPrivate: Bool) -> Void = { targetBookmarked, forcePrivate, legacyIsPrivate in
            if let onSetBookmark {
                onSetBookmark(targetBookmarked, forcePrivate)
                return
            }
            if let onBookmark {
                onBookmark(legacyIsPrivate)
                return
            }
            let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
            Task { @MainActor in
                let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
                guard loggedIn else {
                    PixAPNavigationBus.navigate(.login)
                    return
                }
                guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
                let ok = await NativeCoreService.shared.setArtworkBookmarked(
                    id: item.id,
                    bookmarked: targetBookmarked,
                    isPrivate: forcePrivate,
                    expectedScope: requestScope
                )
                guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
                if ok {
                    PixAPHaptics.notification(.success)
                } else {
                    let actionLabel = targetBookmarked
                        ? l10n("bookmark", fallback: "收藏")
                        : l10n("unbookmark", fallback: "取消收藏")
                    let failedLabel = l10n("failed", fallback: "失败")
                    let separator = (lang == .enUS || lang == .ko) ? " " : ""
                    NativeHUD.showError("\(actionLabel)\(separator)\(failedLabel)")
                }
            }
        }
        let editBookmarkHandler = onEditBookmark ?? {
            guard let presenter = topMostViewController() else { return }
            BookmarkTagEditorController.present(
                from: presenter,
                illustId: item.id,
                initialTags: item.tags,
                initiallyBookmarked: item.isBookmarked
            )
        }
        let muteTagHandler = onMuteTag ?? { tag in
            NativeCoreService.shared.muteTag(name: tag)
        }

        let save = UIAction(
            title: l10n("save_original_image", fallback: "保存原图"),
            image: UIImage(systemName: "square.and.arrow.down")
        ) { _ in
            PixAPHaptics.impact(.medium)
            saveHandler()
        }
        let primaryBookmarkTarget = !item.isBookmarked
        let bookmark = UIAction(
            title: item.isBookmarked
                ? l10n("unbookmark", fallback: "取消收藏")
                : l10n("bookmark", fallback: "收藏"),
            image: UIImage(systemName: item.isBookmarked ? "heart.slash" : "heart")
        ) { _ in
            performBookmark(primaryBookmarkTarget, nil, false)
        }
        let privateBookmark = UIAction(
            title: l10n("private_bookmark", fallback: "私密收藏"),
            image: UIImage(systemName: "lock")
        ) { _ in
            performBookmark(true, true, true)
        }
        let editBookmark = UIAction(
            title: l10n("edit_bookmark_tags", fallback: "编辑收藏与标签"),
            image: UIImage(systemName: "tag")
        ) { _ in
            PixAPHaptics.selection()
            editBookmarkHandler()
        }

        var muteChildren: [UIMenuElement] = [
            UIAction(
                title: l10n("mute_work", fallback: "屏蔽作品"),
                image: UIImage(systemName: "eye.slash"),
                attributes: .destructive
            ) { _ in
                PixAPHaptics.impact(.light)
                onMuteWork()
            },
            UIAction(
                title: l10n("mute_author", fallback: "屏蔽画师"),
                image: UIImage(systemName: "person.crop.circle.badge.xmark"),
                attributes: .destructive
            ) { _ in
                PixAPHaptics.impact(.light)
                onMuteAuthor()
            }
        ]
        if !item.tags.isEmpty {
            let tagActions = item.tags.map { tag in
                UIAction(title: tag, image: UIImage(systemName: "number"), attributes: .destructive) { _ in
                    PixAPHaptics.impact(.light)
                    muteTagHandler(tag)
                }
            }
            muteChildren.append(
                UIMenu(
                    title: l10n("mute_tag", fallback: "屏蔽标签"),
                    options: .displayInline,
                    children: tagActions
                )
            )
        }
        let mute = UIMenu(title: l10n("mute", fallback: "屏蔽"), children: muteChildren)
        let menu = UIMenu(title: "", children: [save, bookmark, privateBookmark, editBookmark, mute])

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    static func makeConfiguration(
        for item: ArtworkCardItem,
        onSave: @escaping () -> Void,
        onPrivateBookmark: @escaping () -> Void,
        onMuteWork: @escaping () -> Void,
        onMuteAuthor: @escaping () -> Void,
        onMuteTag: @escaping (String) -> Void
    ) -> UIContextMenuConfiguration {
        makeConfiguration(
            for: item,
            onSave: onSave,
            onMuteWork: onMuteWork,
            onMuteAuthor: onMuteAuthor,
            onMuteTag: onMuteTag,
            onSetBookmark: { bookmarked, isPrivate in
                if isPrivate == true {
                    onPrivateBookmark()
                } else {
                    let requestScope = PixAPRuntime.shared.auth.activeScopeSnapshot
                    Task { @MainActor in
                        let loggedIn = await PixAPRuntime.shared.auth.isLoggedIn()
                        guard loggedIn else {
                            PixAPNavigationBus.navigate(.login)
                            return
                        }
                        guard PixAPRuntime.shared.auth.activeScopeSnapshot.matchesActiveSession(requestScope) else { return }
                        _ = await NativeCoreService.shared.setArtworkBookmarked(
                            id: item.id,
                            bookmarked: bookmarked,
                            isPrivate: isPrivate,
                            expectedScope: requestScope
                        )
                    }
                }
            }
        )
    }

    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let keyWindow = activeScene?.windows.first(where: { $0.isKeyWindow && $0.windowLevel == .normal })
            ?? activeScene?.windows.first(where: \.isKeyWindow)
            ?? activeScene?.windows.first
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        var current = keyWindow?.rootViewController
        while let presented = current?.presentedViewController, !presented.isBeingDismissed {
            current = presented
        }
        return current
    }
}
