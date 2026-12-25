import PixAPCore
import SwiftUI
import UIKit

// MARK: - Unified Quick-Add Menus for Subscription Lists (Tag / Creator / Search)

@MainActor
enum SubscriptionQuickAddMenuHelper {
    private static func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
    }

    private static var preferredColorScheme: ColorScheme? {
        switch PixAPRuntime.shared.settings.themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    /// Presents `SubscriptionListEditorView` in a clean modal `NavigationStack` sheet from any UIKit/SwiftUI context.
    /// Pass `pendingNewList` for unsaved new-list drafts so discarding or clearing leaves zero rows in SQLite.
    static func presentEditorSheet(
        forListId listId: UUID? = nil,
        pendingNewList: SubscriptionList? = nil,
        from host: UIViewController? = nil
    ) {
        let presentBlock: @MainActor () -> Void = {
            var presenter = host ?? AppRootCoordinator.visibleViewController()
            while let presented = presenter?.presentedViewController, !presented.isBeingDismissed {
                presenter = presented
            }
            guard let presenter, presenter.presentedViewController == nil, !presenter.isBeingDismissed else { return }
            let lang = PixAPRuntime.shared.settings.language
            let scheme = preferredColorScheme
            let wrapper = SubscriptionModalEditorHost(
                listId: pendingNewList?.id ?? listId ?? UUID(),
                pendingNewList: pendingNewList,
                language: lang,
                preferredColorScheme: scheme
            )
            let hc = UIHostingController(rootView: wrapper)
            hc.modalPresentationStyle = .pageSheet
            if let sheet = hc.sheetPresentationController {
                sheet.detents = [.large()]
                sheet.prefersGrabberVisible = true
            }
            presenter.present(hc, animated: true)
        }

        let initialPresenter = host ?? AppRootCoordinator.visibleViewController()
        if let initialPresenter,
           (initialPresenter.presentedViewController != nil || initialPresenter.isBeingDismissed) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 180_000_000)
                presentBlock()
            }
        } else {
            presentBlock()
        }
    }

    private static func modeLabel(_ mode: SubscriptionListMode) -> String {
        switch mode {
        case .illust:
            return l10n("tab_illust", fallback: "插画")
        case .novel:
            return l10n("home_tab_novel", fallback: "小说")
        }
    }

    // MARK: - Actions

    static func addTag(
        _ tag: SubscriptionTagItem,
        toList list: SubscriptionList,
        sourceMode: SubscriptionListMode? = nil,
        from host: UIViewController? = nil
    ) {
        let alreadyIn = list.tags.contains { $0.id == tag.id }
        if let sourceMode, sourceMode != list.mode, !alreadyIn {
            let msg = String(
                format: l10n(
                    "subscription_cross_mode_tag_confirm",
                    fallback: "这是「%@」作品的标签，确定要添加到「%@」清单吗？"
                ),
                modeLabel(sourceMode),
                modeLabel(list.mode)
            )
            var presenter = host ?? AppRootCoordinator.visibleViewController()
            while let presented = presenter?.presentedViewController, !presented.isBeingDismissed {
                presenter = presented
            }
            // Fail closed: cross-mode tag addition must NEVER execute without explicit user confirmation.
            guard let presenter else { return }
            let alert = UIAlertController(title: nil, message: msg, preferredStyle: .alert)
            let okAction = UIAlertAction(title: l10n("ok", fallback: "好"), style: .default) { _ in
                performAddTag(tag, toList: list)
            }
            alert.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
            alert.addAction(okAction)
            alert.preferredAction = okAction
            presenter.present(alert, animated: true)
            return
        }
        performAddTag(tag, toList: list)
    }

    private static func performAddTag(_ tag: SubscriptionTagItem, toList list: SubscriptionList) {
        let rt = PixAPRuntime.shared
        do {
            let res = try rt.subscriptionListStore.addTag(tag, toListId: list.id, forAccountKey: rt.activeAccountKey)
            PixAPHaptics.notification(.success)
            if res.added {
                NativeHUD.showSuccess(
                    String(format: l10n("subscription_added_to_list_format", fallback: "已添加到「%@」"), list.name)
                )
            } else {
                NativeHUD.showInfo(
                    String(format: l10n("subscription_already_in_list_format", fallback: "已在「%@」中"), list.name)
                )
            }
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: PixAPRuntime.shared.settings.language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    static func createNewListWithTag(
        _ tag: SubscriptionTagItem,
        mode: SubscriptionListMode,
        initialFilter: SubscriptionFilterConfig? = nil,
        from host: UIViewController? = nil
    ) {
        let rt = PixAPRuntime.shared
        do {
            // Prepare an unsaved draft in memory so discarding or clearing never persists an empty/unwanted list.
            let draft = try rt.subscriptionListStore.makePendingNewList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: l10n("subscription_untitled_prefix", fallback: "未命名清单"),
                mode: mode,
                initialTags: [tag],
                initialFilter: initialFilter ?? SubscriptionFilterConfig(),
                defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
            )
            PixAPHaptics.selection()
            presentEditorSheet(pendingNewList: draft, from: host)
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: PixAPRuntime.shared.settings.language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    static func addCreator(
        _ creator: SubscriptionCreatorItem,
        toList list: SubscriptionList,
        sourceMode: SubscriptionListMode? = nil,
        from host: UIViewController? = nil
    ) {
        let alreadyIn = list.creators.contains { $0.userId == creator.userId }
        if let sourceMode, sourceMode != list.mode, !alreadyIn {
            let msg = String(
                format: l10n(
                    "subscription_cross_mode_creator_confirm",
                    fallback: "你通过「%@」作品访问作者的主页，确定要将其加入「%@」清单中吗？"
                ),
                modeLabel(sourceMode),
                modeLabel(list.mode)
            )
            var presenter = host ?? AppRootCoordinator.visibleViewController()
            while let presented = presenter?.presentedViewController, !presented.isBeingDismissed {
                presenter = presented
            }
            // Fail closed: cross-mode creator addition must NEVER execute without explicit user confirmation.
            guard let presenter else { return }
            let alert = UIAlertController(title: nil, message: msg, preferredStyle: .alert)
            let okAction = UIAlertAction(title: l10n("ok", fallback: "好"), style: .default) { _ in
                performAddCreator(creator, toList: list)
            }
            alert.addAction(UIAlertAction(title: l10n("cancel", fallback: "取消"), style: .cancel))
            alert.addAction(okAction)
            alert.preferredAction = okAction
            presenter.present(alert, animated: true)
            return
        }
        performAddCreator(creator, toList: list)
    }

    private static func performAddCreator(_ creator: SubscriptionCreatorItem, toList list: SubscriptionList) {
        let rt = PixAPRuntime.shared
        do {
            let res = try rt.subscriptionListStore.addCreator(creator, toListId: list.id, forAccountKey: rt.activeAccountKey)
            PixAPHaptics.notification(.success)
            if res.added {
                NativeHUD.showSuccess(
                    String(format: l10n("subscription_added_to_list_format", fallback: "已添加到「%@」"), list.name)
                )
            } else {
                NativeHUD.showInfo(
                    String(format: l10n("subscription_already_in_list_format", fallback: "已在「%@」中"), list.name)
                )
            }
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: PixAPRuntime.shared.settings.language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    static func createNewListWithCreator(
        _ creator: SubscriptionCreatorItem,
        mode: SubscriptionListMode,
        from host: UIViewController? = nil
    ) {
        let rt = PixAPRuntime.shared
        do {
            let draft = try rt.subscriptionListStore.makePendingNewList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: l10n("subscription_untitled_prefix", fallback: "未命名清单"),
                mode: mode,
                initialCreators: [creator],
                defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
            )
            PixAPHaptics.selection()
            presentEditorSheet(pendingNewList: draft, from: host)
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: PixAPRuntime.shared.settings.language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    // MARK: - UIKit Menus (Deferred so menu always reflects latest lists!)

    /// Unified Tag menu triggered by tap / press / long-press / right-click:
    /// 1. 搜索「XXX」
    /// 2. 添加到「默认清单」 (or all existing lists)
    /// 3. + 新建订阅清单 (creates `未命名清单 (X)` inheriting `sourceMode` & jumps to editor)
    static func makeTagMenu(
        rawTag: String,
        displayName: String?,
        menuTitle: String? = nil,
        sourceMode: SubscriptionListMode,
        onSearch: @escaping (String) -> Void,
        presenterProvider: @escaping () -> UIViewController?
    ) -> UIMenu {
        let cleanRaw = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayLabel: String = {
            if let m = menuTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty {
                return m
            }
            if let d = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !d.isEmpty {
                return d
            }
            return cleanRaw
        }()
        let tagItem = SubscriptionTagItem(rawName: cleanRaw, displayName: displayName)

        let deferred = UIDeferredMenuElement.uncached { completion in
            Task { @MainActor in
                var elements: [UIMenuElement] = []
                let searchAction = UIAction(
                    title: String(format: l10n("subscription_menu_search_tag_format", fallback: "搜索「%@」"), displayLabel),
                    image: UIImage(systemName: "magnifyingglass")
                ) { _ in
                    onSearch(cleanRaw)
                }
                elements.append(searchAction)

                let rt = PixAPRuntime.shared
                if rt.settings.subscriptionListsEnabled {
                    let lists = (try? rt.subscriptionListStore.lists(
                        forAccountKey: rt.activeAccountKey,
                        defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
                    )) ?? []

                    var subActions: [UIMenuElement] = []
                    if lists.count == 1, let single = lists.first {
                        let alreadyIn = single.tags.contains { $0.id == tagItem.id }
                        subActions.append(
                            UIAction(
                                title: String(format: l10n("subscription_menu_add_to_format", fallback: "添加到「%@」"), single.name),
                                image: UIImage(systemName: alreadyIn ? "checkmark.circle.fill" : "plus.circle")
                            ) { _ in
                                addTag(tagItem, toList: single, sourceMode: sourceMode, from: presenterProvider())
                            }
                        )
                    } else if !lists.isEmpty {
                        let listActions = lists.map { list -> UIAction in
                            let alreadyIn = list.tags.contains { $0.id == tagItem.id }
                            return UIAction(
                                title: String(format: l10n("subscription_menu_add_to_format", fallback: "添加到「%@」"), list.name),
                                image: UIImage(systemName: alreadyIn ? "checkmark.circle.fill" : "square.stack.3d.up")
                            ) { _ in
                                addTag(tagItem, toList: list, sourceMode: sourceMode, from: presenterProvider())
                            }
                        }
                        if listActions.count <= 4 {
                            subActions.append(contentsOf: listActions)
                        } else {
                            subActions.append(
                                UIMenu(
                                    title: l10n("subscription_menu_add_to_existing", fallback: "添加到订阅清单"),
                                    image: UIImage(systemName: "square.stack.3d.up"),
                                    children: listActions
                                )
                            )
                        }
                    }

                    let createAction = UIAction(
                        title: l10n("subscription_menu_create_new", fallback: "新建订阅清单"),
                        image: UIImage(systemName: "plus.rectangle.on.folder")
                    ) { _ in
                        createNewListWithTag(tagItem, mode: sourceMode, from: presenterProvider())
                    }
                    subActions.append(createAction)
                    elements.append(UIMenu(options: .displayInline, children: subActions))
                }

                completion(elements)
            }
        }
        return UIMenu(title: "", children: [deferred])
    }

    private static func makeCreatorDeferredElement(
        creator: SubscriptionCreatorItem,
        entrySourceMode: SubscriptionListMode?,
        createModeProvider: @escaping () -> SubscriptionListMode,
        presenterProvider: @escaping () -> UIViewController?
    ) -> UIDeferredMenuElement {
        UIDeferredMenuElement.uncached { completion in
            Task { @MainActor in
                let rt = PixAPRuntime.shared
                guard rt.settings.subscriptionListsEnabled else {
                    completion([])
                    return
                }
                let lists = (try? rt.subscriptionListStore.lists(
                    forAccountKey: rt.activeAccountKey,
                    defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
                )) ?? []

                var children: [UIMenuElement] = lists.map { list in
                    let alreadyIn = list.creators.contains { $0.userId == creator.userId }
                    return UIAction(
                        title: String(format: l10n("subscription_menu_add_to_format", fallback: "添加到「%@」"), list.name),
                        image: UIImage(systemName: alreadyIn ? "checkmark.circle.fill" : "square.stack.3d.up")
                    ) { _ in
                        addCreator(creator, toList: list, sourceMode: entrySourceMode, from: presenterProvider())
                    }
                }
                let createAction = UIAction(
                    title: l10n("subscription_menu_create_new", fallback: "新建订阅清单"),
                    image: UIImage(systemName: "plus.rectangle.on.folder")
                ) { _ in
                    createNewListWithCreator(creator, mode: createModeProvider(), from: presenterProvider())
                }
                children.append(UIMenu(options: .displayInline, children: [createAction]))
                completion(children)
            }
        }
    }

    /// Flat creator menu for the profile header's "加入清单" button.
    static func makeCreatorDirectMenu(
        creator: SubscriptionCreatorItem,
        entrySourceMode: SubscriptionListMode?,
        createModeProvider: @escaping () -> SubscriptionListMode,
        presenterProvider: @escaping () -> UIViewController?
    ) -> UIMenu {
        UIMenu(
            title: "",
            children: [
                makeCreatorDeferredElement(
                    creator: creator,
                    entrySourceMode: entrySourceMode,
                    createModeProvider: createModeProvider,
                    presenterProvider: presenterProvider
                )
            ]
        )
    }

    /// Creator submenu for `UserProfileViewController` three-dot menu.
    static func makeCreatorMenuElement(
        creator: SubscriptionCreatorItem,
        entrySourceMode: SubscriptionListMode?,
        createMode: SubscriptionListMode,
        presenterProvider: @escaping () -> UIViewController?
    ) -> UIMenuElement {
        UIMenu(
            title: l10n("subscription_add_to_list_menu", fallback: "加入订阅清单"),
            image: UIImage(systemName: "square.stack.3d.up"),
            children: [
                makeCreatorDeferredElement(
                    creator: creator,
                    entrySourceMode: entrySourceMode,
                    createModeProvider: { createMode },
                    presenterProvider: presenterProvider
                )
            ]
        )
    }

    /// Search Result page top-right button menu to save the current query (+ active filters on new list).
    static func makeSearchQueryMenu(
        query: String,
        sourceMode: SubscriptionListMode,
        filterConfig: SubscriptionFilterConfig,
        presenterProvider: @escaping () -> UIViewController?
    ) -> UIMenu {
        let cleanQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagItem = SubscriptionTagItem(rawName: cleanQuery, displayName: nil)
        let deferred = UIDeferredMenuElement.uncached { completion in
            Task { @MainActor in
                let rt = PixAPRuntime.shared
                guard rt.settings.subscriptionListsEnabled, !cleanQuery.isEmpty else {
                    completion([])
                    return
                }
                let lists = (try? rt.subscriptionListStore.lists(
                    forAccountKey: rt.activeAccountKey,
                    defaultListName: l10n("subscription_default_list_name", fallback: "默认清单")
                )) ?? []

                var children: [UIMenuElement] = lists.map { list in
                    let alreadyIn = list.tags.contains { $0.id == tagItem.id }
                    return UIAction(
                        title: String(format: l10n("subscription_menu_add_to_format", fallback: "添加到「%@」"), list.name),
                        image: UIImage(systemName: alreadyIn ? "checkmark.circle.fill" : "square.stack.3d.up")
                    ) { _ in
                        addTag(tagItem, toList: list, sourceMode: sourceMode, from: presenterProvider())
                    }
                }
                let createAction = UIAction(
                    title: l10n("subscription_menu_create_new", fallback: "+ 新建订阅清单"),
                    image: UIImage(systemName: "plus.rectangle.on.folder")
                ) { _ in
                    createNewListWithTag(
                        tagItem,
                        mode: sourceMode,
                        initialFilter: filterConfig,
                        from: presenterProvider()
                    )
                }
                children.append(UIMenu(options: .displayInline, children: [createAction]))
                completion(children)
            }
        }
        return UIMenu(title: cleanQuery, children: [deferred])
    }
}

// MARK: - SwiftUI Modal Host for SubscriptionListEditorView

struct SubscriptionModalEditorHost: View {
    let listId: UUID
    var pendingNewList: SubscriptionList? = nil
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SubscriptionListEditorView(
                listId: listId,
                pendingNewList: pendingNewList,
                language: language,
                preferredColorScheme: preferredColorScheme,
                isModalSheet: true,
                onDeleted: { dismiss() }
            )
        }
        .preferredColorScheme(preferredColorScheme)
    }
}

// MARK: - SwiftUI Unified Tag Menu Content (for Novel Detail / Reader Tag Chips)

struct SubscriptionSwiftUITagMenuContent: View {
    let rawTag: String
    let displayName: String?
    let sourceMode: SubscriptionListMode
    let onSearch: () -> Void
    var onCopy: (() -> Void)? = nil

    @State private var refreshTick: UInt64 = 0

    private var rt: PixAPRuntime { PixAPRuntime.shared }
    private var lang: AppLanguage { rt.settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var displayLabel: String {
        if let tr = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
            return tr
        }
        return rawTag
    }

    var body: some View {
        let _ = refreshTick
        let tagItem = SubscriptionTagItem(rawName: rawTag, displayName: displayName)
        Group {
            Button {
                onSearch()
            } label: {
                Label(
                    String(format: t("subscription_menu_search_tag_format", "搜索「%@」"), displayLabel),
                    systemImage: "magnifyingglass"
                )
            }

            if rt.settings.subscriptionListsEnabled {
                let lists = (try? rt.subscriptionListStore.lists(
                    forAccountKey: rt.activeAccountKey,
                    defaultListName: t("subscription_default_list_name", "默认清单")
                )) ?? []

                Divider()

                if lists.count <= 4 {
                    ForEach(lists) { list in
                        listAddButton(tagItem: tagItem, list: list)
                    }
                } else {
                    Menu {
                        ForEach(lists) { list in
                            listAddButton(tagItem: tagItem, list: list)
                        }
                    } label: {
                        Label(
                            t("subscription_menu_add_to_existing", "添加到订阅清单"),
                            systemImage: "square.stack.3d.up"
                        )
                    }
                }

                Button {
                    SubscriptionQuickAddMenuHelper.createNewListWithTag(tagItem, mode: sourceMode)
                } label: {
                    Label(
                        t("subscription_menu_create_new", "新建订阅清单"),
                        systemImage: "plus.rectangle.on.folder"
                    )
                }
            }

            if let onCopy {
                Divider()
                Button {
                    onCopy()
                } label: {
                    Label(t("novel_copy_tag_action", "复制标签"), systemImage: "doc.on.doc")
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            refreshTick &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            refreshTick &+= 1
        }
    }

    private func listAddButton(tagItem: SubscriptionTagItem, list: SubscriptionList) -> some View {
        let alreadyIn = list.tags.contains { $0.id == tagItem.id }
        return Button {
            SubscriptionQuickAddMenuHelper.addTag(tagItem, toList: list, sourceMode: sourceMode)
        } label: {
            Label(
                String(format: t("subscription_menu_add_to_format", "添加到「%@」"), list.name),
                systemImage: alreadyIn ? "checkmark.circle.fill" : "plus.circle"
            )
        }
    }
}
