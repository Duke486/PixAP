import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS Subscription Lists Manager (Clean Cards, Minimalist Diagrams, Pin & Preview)

struct MacSubscriptionListsManagerView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var lists: [SubscriptionList] = []
    @State private var isSelecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showGuidePopover = false
    @State private var showBatchDeleteConfirm = false
    @State private var deletingList: SubscriptionList?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var isSingleEmptyDefaultList: Bool {
        lists.count == 1 && lists[0].isEmptySources
    }

    private static let cardColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 16, alignment: .top),
    ]

    var body: some View {
        let _ = appState.subscriptionListsRevision
        VStack(spacing: 0) {
            headerToolbar
            Divider().opacity(0.30)

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    LazyVGrid(columns: Self.cardColumns, spacing: 16) {
                        ForEach(lists) { list in
                            subscriptionCard(list)
                        }
                    }

                    if isSingleEmptyDefaultList {
                        VStack(spacing: 14) {
                            MacSubscriptionMonochromeEmptySchematicView()

                            Text(t("subscription_empty_manager_hint", "在作品页点按标签即可直接加入，\n也可点按默认清单或右上角 + 整理"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: 320)

                            Button {
                                showGuidePopover = true
                            } label: {
                                Text(t("subscription_learn_more", "了解使用方式"))
                                    .font(.footnote.weight(.medium))
                            }
                            .buttonStyle(.link)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 28)
                    }
                }
                .padding(20)
            }
        }
        .onAppear { reloadLists() }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in reloadLists() }
        .onChange(of: appState.sessionIdentity) { _, _ in
            isSelecting = false
            selectedIds.removeAll()
            deletingList = nil
            reloadLists()
        }
        .alert(
            t("subscription_delete_confirm_title", "删除清单"),
            isPresented: Binding(
                get: { deletingList != nil },
                set: { if !$0 { deletingList = nil } }
            )
        ) {
            Button(t("cancel", "取消"), role: .cancel) {
                deletingList = nil
            }
            Button(t("delete", "删除"), role: .destructive) {
                if let target = deletingList {
                    deletingList = nil
                    performSingleDelete(target)
                }
            }
        } message: {
            Text(t("subscription_delete_confirm_message", "确定删除这个清单吗？若已没有剩余清单，将自动创建一个空白的默认清单。"))
        }
        .alert(
            t("subscription_batch_delete_title", "删除所选清单"),
            isPresented: $showBatchDeleteConfirm
        ) {
            Button(t("cancel", "取消"), role: .cancel) {}
            Button(t("delete", "删除"), role: .destructive) {
                performBatchDelete()
            }
        } message: {
            Text(
                String(
                    format: t("subscription_batch_delete_message", "确定删除已选的 %d 个清单吗？若已没有剩余清单，将自动创建一个空白的默认清单。"),
                    selectedIds.count
                )
            )
        }
    }

    // MARK: - Minimal Top Bar (+ / Select checkmark.circle / ? Guide)

    private var headerToolbar: some View {
        HStack(spacing: 8) {
            Text(t("subscription_lists", "订阅清单"))
                .font(.title3.weight(.semibold))

            Spacer(minLength: 12)

            if isSelecting {
                Button(t("cancel", "取消")) {
                    isSelecting = false
                    selectedIds.removeAll()
                }
                .buttonStyle(.glass)

                Button(role: .destructive) {
                    showBatchDeleteConfirm = true
                } label: {
                    Text(
                        selectedIds.isEmpty
                            ? t("delete", "删除")
                            : "\(t("delete", "删除")) (\(selectedIds.count))"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selectedIds.isEmpty)
            } else {
                Button {
                    createNewList()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.glass)
                .help(t("subscription_create_new", "新建"))
                .disabled(lists.count >= SubscriptionListLimits.maxListsPerAccount)

                if !isSingleEmptyDefaultList {
                    Button {
                        isSelecting = true
                        selectedIds.removeAll()
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .buttonStyle(.glass)
                    .help(t("subscription_multi_select", "多选"))
                }

                Button {
                    showGuidePopover.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.glass)
                .help(t("subscription_guide_title", "使用说明"))
                .popover(isPresented: $showGuidePopover, arrowEdge: .bottom) {
                    MacSubscriptionGuidePopoverView(language: lang)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Clean Card (Square Cover + Title/Mode Icon + 1-Line Summary + Preview & Pin)

    private func subscriptionCard(_ list: SubscriptionList) -> some View {
        let isPicked = selectedIds.contains(list.id)
        return VStack(alignment: .leading, spacing: 9) {
            Button {
                if isSelecting {
                    if isPicked { selectedIds.remove(list.id) } else { selectedIds.insert(list.id) }
                } else {
                    appState.pushDestination(.subscriptionEditor(listId: list.id))
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        MacSubscriptionSquareCoverView(coverDisplay: list.coverDisplay, cornerRadius: 12)

                        if isSelecting {
                            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isPicked ? Color.accentColor : Color.white)
                                .padding(8)
                                .shadow(color: .black.opacity(0.4), radius: 3)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(list.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Image(systemName: list.mode == .novel ? "book.closed" : "photo")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }

                        Text(sourceSummaryText(list))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isSingleEmptyDefaultList {
                HStack(spacing: 6) {
                    Button(role: .destructive) {
                        deletingList = list
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                    .help(t("delete", "删除"))
                    .disabled(isSelecting)

                    Button {
                        appState.pushDestination(.subscriptionPreview(listId: list.id))
                    } label: {
                        Text(t("subscription_preview_action", "预览"))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isSelecting || list.isEmptySources)

                    Button {
                        togglePin(list)
                    } label: {
                        Label(
                            list.isPinnedToMacSidebar
                                ? t("subscription_unpin_short", "取消固定")
                                : t("subscription_pin_short", "固定"),
                            systemImage: list.isPinnedToMacSidebar ? "pin.fill" : "pin"
                        )
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(list.isPinnedToMacSidebar ? .accentColor : nil)
                    .controlSize(.small)
                    .disabled(isSelecting)
                }
            }
        }
        .padding(10)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isPicked ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07),
                    lineWidth: isPicked ? 2 : 0.75
                )
        )
    }

    // MARK: - Helpers

    private func sourceSummaryText(_ list: SubscriptionList) -> String {
        if list.isEmptySources {
            return t("subscription_empty_card_summary", "暂未添加内容")
        }
        let tagsPart = list.tags.prefix(3).map { "#\($0.displayName ?? $0.rawName)" }
        let creatorsPart = list.creators.prefix(max(0, 4 - tagsPart.count)).map(\.name)
        return (tagsPart + creatorsPart).joined(separator: " · ")
    }

    private func reloadLists() {
        let rt = appState.runtime
        lists = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        selectedIds = selectedIds.intersection(Set(lists.map(\.id)))
    }

    private func createNewList() {
        let rt = appState.runtime
        do {
            let draft = try rt.subscriptionListStore.makePendingNewList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单"),
                mode: .illust,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            appState.pushDestination(.subscriptionNewEditor(draft: draft))
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func togglePin(_ list: SubscriptionList) {
        let rt = appState.runtime
        let target = !list.isPinnedToMacSidebar
        do {
            _ = try rt.subscriptionListStore.setPinnedToMacSidebar(
                target,
                listId: list.id,
                forAccountKey: rt.activeAccountKey
            )
            reloadLists()
            appState.showToast(
                target
                    ? t("subscription_pinned_toast", "已固定到侧边栏")
                    : t("subscription_unpinned_toast", "已取消固定")
            )
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func performSingleDelete(_ list: SubscriptionList) {
        let rt = appState.runtime
        do {
            try rt.subscriptionListStore.deleteLists(
                ids: [list.id],
                forAccountKey: rt.activeAccountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            reloadLists()
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func performBatchDelete() {
        let ids = selectedIds
        guard !ids.isEmpty else { return }
        let rt = appState.runtime
        do {
            try rt.subscriptionListStore.deleteLists(
                ids: ids,
                forAccountKey: rt.activeAccountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            selectedIds.removeAll()
            isSelecting = false
            reloadLists()
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
