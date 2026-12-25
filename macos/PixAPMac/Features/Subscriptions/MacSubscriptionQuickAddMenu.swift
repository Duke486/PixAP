import AppKit
import PixAPCore
import SwiftUI

// MARK: - Unified macOS Quick-Add Helpers (Tag / Creator / Search Query)

@MainActor
enum MacSubscriptionQuickAddActions {
    private static func t(_ key: String, _ fallback: String, lang: AppLanguage) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    static func currentLists(appState: MacAppState) -> [SubscriptionList] {
        let rt = appState.runtime
        return (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单", lang: appState.language)
        )) ?? []
    }

    private static func modeLabel(_ mode: SubscriptionListMode, lang: AppLanguage) -> String {
        switch mode {
        case .illust: return t("tab_illust", "插画", lang: lang)
        case .novel: return t("home_tab_novel", "小说", lang: lang)
        }
    }

    static func addTag(
        _ tag: SubscriptionTagItem,
        toList list: SubscriptionList,
        sourceMode: SubscriptionListMode? = nil,
        appState: MacAppState
    ) {
        let lang = appState.language
        let alreadyIn = list.tags.contains { $0.id == tag.id }
        if let sourceMode, sourceMode != list.mode, !alreadyIn {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = String(
                format: t(
                    "subscription_cross_mode_tag_confirm",
                    "这是「%@」作品的标签，确定要添加到「%@」清单吗？",
                    lang: lang
                ),
                modeLabel(sourceMode, lang: lang),
                modeLabel(list.mode, lang: lang)
            )
            alert.addButton(withTitle: t("ok", "好", lang: lang))
            alert.addButton(withTitle: t("cancel", "取消", lang: lang))
            if let win = NSApp.keyWindow {
                alert.beginSheetModal(for: win) { response in
                    if response == .alertFirstButtonReturn {
                        Task { @MainActor in
                            performAddTag(tag, toList: list, appState: appState)
                        }
                    }
                }
            } else if alert.runModal() == .alertFirstButtonReturn {
                performAddTag(tag, toList: list, appState: appState)
            }
            return
        }
        performAddTag(tag, toList: list, appState: appState)
    }

    private static func performAddTag(_ tag: SubscriptionTagItem, toList list: SubscriptionList, appState: MacAppState) {
        let rt = appState.runtime
        let lang = appState.language
        do {
            let res = try rt.subscriptionListStore.addTag(tag, toListId: list.id, forAccountKey: rt.activeAccountKey)
            if res.added {
                appState.showToast(String(format: t("subscription_added_to_list_format", "已添加到「%@」", lang: lang), list.name))
            } else {
                appState.showToast(String(format: t("subscription_already_in_list_format", "已在「%@」中", lang: lang), list.name))
            }
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    static func createNewListWithTag(
        _ tag: SubscriptionTagItem,
        mode: SubscriptionListMode,
        initialFilter: SubscriptionFilterConfig? = nil,
        appState: MacAppState,
        windowNavigator: ((MacNavigationDestination) -> Void)? = nil
    ) {
        let rt = appState.runtime
        let lang = appState.language
        do {
            // Unsaved in-memory draft: discarding or emptying never leaves an orphan list in SQLite.
            let draft = try rt.subscriptionListStore.makePendingNewList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单", lang: lang),
                mode: mode,
                initialTags: [tag],
                initialFilter: initialFilter ?? SubscriptionFilterConfig(),
                defaultListName: t("subscription_default_list_name", "默认清单", lang: lang)
            )
            if let windowNavigator {
                windowNavigator(.subscriptionNewEditor(draft: draft))
            } else {
                appState.presentModalSubscriptionEditor(listId: draft.id, pendingNewList: draft)
            }
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    static func addCreator(
        _ creator: SubscriptionCreatorItem,
        toList list: SubscriptionList,
        sourceMode: SubscriptionListMode? = nil,
        appState: MacAppState
    ) {
        let lang = appState.language
        let alreadyIn = list.creators.contains { $0.userId == creator.userId }
        if let sourceMode, sourceMode != list.mode, !alreadyIn {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = String(
                format: t(
                    "subscription_cross_mode_creator_confirm",
                    "你通过「%@」作品访问作者的主页，确定要将其加入「%@」清单中吗？",
                    lang: lang
                ),
                modeLabel(sourceMode, lang: lang),
                modeLabel(list.mode, lang: lang)
            )
            alert.addButton(withTitle: t("ok", "好", lang: lang))
            alert.addButton(withTitle: t("cancel", "取消", lang: lang))
            if let win = NSApp.keyWindow {
                alert.beginSheetModal(for: win) { response in
                    if response == .alertFirstButtonReturn {
                        Task { @MainActor in
                            performAddCreator(creator, toList: list, appState: appState)
                        }
                    }
                }
            } else if alert.runModal() == .alertFirstButtonReturn {
                performAddCreator(creator, toList: list, appState: appState)
            }
            return
        }
        performAddCreator(creator, toList: list, appState: appState)
    }

    private static func performAddCreator(_ creator: SubscriptionCreatorItem, toList list: SubscriptionList, appState: MacAppState) {
        let rt = appState.runtime
        let lang = appState.language
        do {
            let res = try rt.subscriptionListStore.addCreator(creator, toListId: list.id, forAccountKey: rt.activeAccountKey)
            if res.added {
                appState.showToast(String(format: t("subscription_added_to_list_format", "已添加到「%@」", lang: lang), list.name))
            } else {
                appState.showToast(String(format: t("subscription_already_in_list_format", "已在「%@」中", lang: lang), list.name))
            }
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    static func createNewListWithCreator(
        _ creator: SubscriptionCreatorItem,
        mode: SubscriptionListMode,
        appState: MacAppState,
        windowNavigator: ((MacNavigationDestination) -> Void)? = nil
    ) {
        let rt = appState.runtime
        let lang = appState.language
        do {
            let draft = try rt.subscriptionListStore.makePendingNewList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单", lang: lang),
                mode: mode,
                initialCreators: [creator],
                defaultListName: t("subscription_default_list_name", "默认清单", lang: lang)
            )
            if let windowNavigator {
                windowNavigator(.subscriptionNewEditor(draft: draft))
            } else {
                appState.presentModalSubscriptionEditor(listId: draft.id, pendingNewList: draft)
            }
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}

// MARK: - Unified Tag Chip Wrapper (Click & Right-Click Trigger Unified Menu)

struct MacSubscriptionTagChipMenu<LabelContent: View>: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let rawTag: String
    let displayName: String?
    let sourceMode: SubscriptionListMode
    let onSearch: () -> Void
    @ViewBuilder let label: () -> LabelContent

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var resolvedDisplayName: String? {
        if let tr = displayName?.trimmingCharacters(in: .whitespacesAndNewlines), !tr.isEmpty {
            return tr
        }
        return MacTranslatedText.cachedSync(rawTag)
    }

    private var searchDisplayLabel: String {
        if let tr = resolvedDisplayName, !tr.isEmpty {
            return tr
        }
        return rawTag
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        let _ = appState.settingsRevision
        if appState.runtime.settings.subscriptionListsEnabled {
            Menu {
                menuItems
            } label: {
                label()
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .contextMenu {
                menuItems
            }
        } else {
            Button(action: onSearch) {
                label()
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        let tagItem = SubscriptionTagItem(rawName: rawTag, displayName: resolvedDisplayName)
        let lists = MacSubscriptionQuickAddActions.currentLists(appState: appState)

        Button {
            onSearch()
        } label: {
            Label(
                String(format: t("subscription_menu_search_tag_format", "搜索「%@」"), searchDisplayLabel),
                systemImage: "magnifyingglass"
            )
        }

        Divider()

        if lists.count <= 4 {
            ForEach(lists) { list in
                addButton(tagItem: tagItem, list: list)
            }
        } else {
            Menu {
                ForEach(lists) { list in
                    addButton(tagItem: tagItem, list: list)
                }
            } label: {
                Label(
                    t("subscription_menu_add_to_existing", "添加到订阅清单"),
                    systemImage: "square.stack.3d.up"
                )
            }
        }

        Button {
            MacSubscriptionQuickAddActions.createNewListWithTag(
                tagItem,
                mode: sourceMode,
                appState: appState,
                windowNavigator: windowNavigator
            )
        } label: {
            Label(
                t("subscription_menu_create_new", "新建订阅清单"),
                systemImage: "plus.rectangle.on.folder"
            )
        }

        Divider()

        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(rawTag, forType: .string)
            appState.showToast(t("copied_to_clipboard", "已复制到剪贴板"))
        } label: {
            Label(t("novel_copy_tag_action", "复制标签"), systemImage: "doc.on.doc")
        }
    }

    private func addButton(tagItem: SubscriptionTagItem, list: SubscriptionList) -> some View {
        let alreadyIn = list.tags.contains { $0.id == tagItem.id }
        return Button {
            MacSubscriptionQuickAddActions.addTag(tagItem, toList: list, sourceMode: sourceMode, appState: appState)
        } label: {
            Label(
                String(format: t("subscription_menu_add_to_format", "添加到「%@」"), list.name),
                systemImage: alreadyIn ? "checkmark.circle.fill" : "plus.circle"
            )
        }
    }
}

// MARK: - Creator Quick-Add Menu Items & Submenu (For `MacUserProfileView`)

struct MacSubscriptionCreatorDirectMenuItems: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.macWindowNavigator) private var windowNavigator

    let creator: SubscriptionCreatorItem
    let entrySourceMode: SubscriptionListMode?
    let createMode: SubscriptionListMode

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        let _ = appState.settingsRevision
        let lists = MacSubscriptionQuickAddActions.currentLists(appState: appState)
        ForEach(lists) { list in
            let alreadyIn = list.creators.contains { $0.userId == creator.userId }
            Button {
                MacSubscriptionQuickAddActions.addCreator(creator, toList: list, sourceMode: entrySourceMode, appState: appState)
            } label: {
                Label(
                    String(format: t("subscription_menu_add_to_format", "添加到「%@」"), list.name),
                    systemImage: alreadyIn ? "checkmark.circle.fill" : "square.stack.3d.up"
                )
            }
        }
        Divider()
        Button {
            MacSubscriptionQuickAddActions.createNewListWithCreator(
                creator,
                mode: createMode,
                appState: appState,
                windowNavigator: windowNavigator
            )
        } label: {
            Label(
                t("subscription_menu_create_new", "新建订阅清单"),
                systemImage: "plus.rectangle.on.folder"
            )
        }
    }
}

struct MacSubscriptionCreatorMenuContent: View {
    @EnvironmentObject private var appState: MacAppState

    let creator: SubscriptionCreatorItem
    let entrySourceMode: SubscriptionListMode?
    let createMode: SubscriptionListMode

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        let _ = appState.settingsRevision
        if appState.runtime.settings.subscriptionListsEnabled {
            Menu {
                MacSubscriptionCreatorDirectMenuItems(
                    creator: creator,
                    entrySourceMode: entrySourceMode,
                    createMode: createMode
                )
            } label: {
                Label(
                    t("subscription_add_to_list_menu", "加入订阅清单"),
                    systemImage: "square.stack.3d.up"
                )
            }
        }
    }
}

// MARK: - Search Query Quick-Add Button (For `MacSearchView`)

struct MacSubscriptionSearchQueryButton: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let query: String
    let scope: MacSearchScope
    let filter: MacSearchFilterState

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        let _ = appState.settingsRevision
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if appState.runtime.settings.subscriptionListsEnabled, scope != .artist, !trimmed.isEmpty {
            let tagItem = SubscriptionTagItem(rawName: trimmed, displayName: nil)
            let lists = MacSubscriptionQuickAddActions.currentLists(appState: appState)
            let mode: SubscriptionListMode = (scope == .novel) ? .novel : .illust
            let supportedThresholds = [0, 100, 500, 1000, 5000, 10000]
            let snappedStars = supportedThresholds.last(where: { $0 <= filter.starValue }) ?? 0
            let filterCfg = SubscriptionFilterConfig(
                mustIncludeKeywords: [],
                minBookmarks: snappedStars,
                aiFilterType: filter.searchAIType,
                dateRange: .all,
                searchTarget: filter.searchTarget
            )

            Menu {
                ForEach(lists) { list in
                    let alreadyIn = list.tags.contains { $0.id == tagItem.id }
                    Button {
                        MacSubscriptionQuickAddActions.addTag(tagItem, toList: list, sourceMode: mode, appState: appState)
                    } label: {
                        Label(
                            String(format: t("subscription_menu_add_to_format", "添加到「%@」"), list.name),
                            systemImage: alreadyIn ? "checkmark.circle.fill" : "square.stack.3d.up"
                        )
                    }
                }
                Divider()
                Button {
                    MacSubscriptionQuickAddActions.createNewListWithTag(
                        tagItem,
                        mode: mode,
                        initialFilter: filterCfg,
                        appState: appState
                    )
                } label: {
                    Label(
                        t("subscription_menu_create_new", "新建订阅清单"),
                        systemImage: "plus.rectangle.on.folder"
                    )
                }
            } label: {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(
                        colorScheme == .dark ? Color.white.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
                        in: Circle()
                    )
                    .overlay(
                        Circle().strokeBorder(
                            Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10),
                            lineWidth: 0.85
                        )
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(t("subscription_add_to_list_menu", "加入订阅清单"))
        }
    }
}

// MARK: - Modal Sheet Host for Creating / Editing from Anywhere on macOS

struct MacModalSubscriptionEditorSheet: View {
    let listId: UUID
    var pendingNewList: SubscriptionList? = nil

    var body: some View {
        NavigationStack {
            MacSubscriptionListEditorView(listId: listId, pendingNewList: pendingNewList, isModalSheet: true)
        }
        .frame(minWidth: 660, idealWidth: 740, minHeight: 580, idealHeight: 680)
    }
}
