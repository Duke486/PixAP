import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS Subscription Lists Manager View (With Sidebar Pin Button)

struct MacSubscriptionListsManagerView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var lists: [SubscriptionList] = []
    @State private var isSelecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showGuidePopover = false
    @State private var showBatchDeleteConfirm = false

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var isSingleEmptyDefaultList: Bool {
        lists.count == 1 && lists[0].isEmptySources
    }

    private static let cardColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 16, alignment: .top),
    ]

    var body: some View {
        let _ = appState.subscriptionListsRevision
        VStack(spacing: 0) {
            headerToolbar
            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(columns: Self.cardColumns, spacing: 16) {
                        ForEach(lists) { list in
                            subscriptionCard(list)
                        }
                    }

                    if isSingleEmptyDefaultList, let first = lists.first {
                        MacSubscriptionEmptyOnboardingCard(language: lang) {
                            appState.pushDestination(.subscriptionEditor(listId: first.id))
                        }
                        .padding(.top, 8)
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
            reloadLists()
        }
        .alert(
            String(format: t("subscription_batch_delete_title_format", "删除已选中的 %d 个清单？"), selectedIds.count),
            isPresented: $showBatchDeleteConfirm
        ) {
            Button(t("cancel", "取消"), role: .cancel) {}
            Button(t("delete", "删除"), role: .destructive) {
                performBatchDelete()
            }
        } message: {
            Text(t("subscription_delete_confirm_message", "删除后无法撤销。如果所有清单都被删除，系统会自动重建一个空的默认清单。"))
        }
    }

    // MARK: - Top Management Bar (+ New / Multi-Select / ? Guide)

    private var headerToolbar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(t("subscription_lists_title", "订阅清单"))
                        .font(.title3.weight(.bold))
                    Text(t("subscription_experimental_badge", "实验性"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                Text(t("subscription_manager_subtitle", "此处为管理与编辑入口；日常浏览请前往「动态 → 订阅」或固定到侧边栏"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            if isSelecting {
                Button(role: .destructive) {
                    showBatchDeleteConfirm = true
                } label: {
                    Label(
                        String(format: t("subscription_delete_selected_format", "删除 (%d)"), selectedIds.count),
                        systemImage: "trash"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selectedIds.isEmpty)

                Button(t("done", "完成")) {
                    isSelecting = false
                    selectedIds.removeAll()
                }
                .buttonStyle(.glass)
            } else {
                Button {
                    createNewList()
                } label: {
                    Label(t("subscription_create_new_short", "新建"), systemImage: "plus")
                }
                .buttonStyle(.glassProminent)
                .disabled(lists.count >= SubscriptionListLimits.maxListsPerAccount)

                Button {
                    isSelecting = true
                    selectedIds.removeAll()
                } label: {
                    Label(t("subscription_multi_select", "多选"), systemImage: "checklist")
                }
                .buttonStyle(.glass)

                Button {
                    showGuidePopover.toggle()
                } label: {
                    Image(systemName: "questionmark.circle")
                }
                .buttonStyle(.glass)
                .help(t("subscription_guide_title", "订阅清单使用指南"))
                .popover(isPresented: $showGuidePopover, arrowEdge: .bottom) {
                    guidePopoverContent
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Subscription Card (Square Cover + Summary + Preview & Pin Buttons)

    private func subscriptionCard(_ list: SubscriptionList) -> some View {
        let isPicked = selectedIds.contains(list.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                if isSelecting {
                    if isPicked { selectedIds.remove(list.id) } else { selectedIds.insert(list.id) }
                } else {
                    appState.pushDestination(.subscriptionEditor(listId: list.id))
                }
            } label: {
                VStack(alignment: .leading, spacing: 9) {
                    ZStack(alignment: .topTrailing) {
                        MacSubscriptionSquareCoverView(coverDisplay: list.coverDisplay, cornerRadius: 12)

                        if isSelecting {
                            Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isPicked ? Color.accentColor : Color.white)
                                .padding(8)
                                .shadow(color: .black.opacity(0.45), radius: 4)
                        } else if list.isPinnedToMacSidebar {
                            Image(systemName: "pin.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                                .environment(\.colorScheme, .dark)
                                .padding(8)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(list.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(list.mode == .novel
                            ? t("home_tab_novel", "小说")
                            : t("home_tab_illust", "插画"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    Text(sourceSummaryText(list))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(minHeight: 30, alignment: .topLeading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 用户决策：卡片下方放「预览」按钮（表明此处是管理入口），Mac 版在预览旁边加「固定到侧边栏」按钮。
            HStack(spacing: 8) {
                Button {
                    appState.pushDestination(.subscriptionPreview(listId: list.id))
                } label: {
                    Label(t("subscription_preview_button", "预览"), systemImage: "eye")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isSelecting)

                Button {
                    togglePin(list)
                } label: {
                    Label(
                        list.isPinnedToMacSidebar
                            ? t("subscription_unpin_short", "取消固定")
                            : t("subscription_pin_short", "固定侧边栏"),
                        systemImage: list.isPinnedToMacSidebar ? "pin.slash" : "pin"
                    )
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(list.isPinnedToMacSidebar ? .accentColor : nil)
                .controlSize(.small)
                .disabled(isSelecting)
            }
        }
        .padding(12)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isPicked ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08),
                    lineWidth: isPicked ? 2 : 0.75
                )
        )
    }

    private var guidePopoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("subscription_guide_title", "订阅清单使用指南"))
                .font(.headline)
            Label(t("subscription_guide_tip_sources", "在一个清单中自由混搭多个 Tag 与创作者，支持插画与小说双模式"), systemImage: "tag.fill")
            Label(t("subscription_guide_tip_filters", "支持屏蔽词、必须包含关键词、人气标签与 AI 筛选条件"), systemImage: "line.3.horizontal.decrease.circle.fill")
            Label(t("subscription_guide_tip_mac_pin", "可将常用清单固定到侧边栏，或直接在「动态 → 订阅」一键切换浏览"), systemImage: "pin.fill")
            Label(t("subscription_guide_tip_quick_add", "在作品/小说详情点击或右键任意 Tag，即可直接添加到清单或新建清单"), systemImage: "sparkles")
        }
        .font(.callout)
        .padding(16)
        .frame(width: 340, alignment: .leading)
    }

    // MARK: - Helpers

    private func sourceSummaryText(_ list: SubscriptionList) -> String {
        if list.isEmptySources {
            return t("subscription_card_empty_sources", "暂无 Tag 或作者，点击编辑添加")
        }
        let tagsPart = list.tags.prefix(3).map { "#\($0.rawName)" }
        let creatorsPart = list.creators.prefix(2).map(\.name)
        var parts = tagsPart + creatorsPart
        let extra = list.sourceCount - parts.count
        if extra > 0 {
            parts.append("+\(extra)")
        }
        return parts.joined(separator: " · ")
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
            let created = try rt.subscriptionListStore.createList(
                forAccountKey: rt.activeAccountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单"),
                mode: .illust,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            reloadLists()
            appState.pushDestination(.subscriptionEditor(listId: created.id))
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
                    : t("subscription_unpinned_toast", "已从侧边栏取消固定")
            )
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
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
