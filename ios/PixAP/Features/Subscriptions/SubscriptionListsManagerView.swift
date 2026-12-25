import PixAPCore
import SwiftUI

// MARK: - Subscription Lists Management Page (Me -> Below Preferences)

struct SubscriptionListsManagerView: View {
    @ObservedObject var model: MoreSettingsModel

    @State private var lists: [SubscriptionList] = []
    @State private var isMultiSelecting = false
    @State private var selectedIds = Set<UUID>()
    @State private var editingListId: UUID?
    @State private var pendingNewList: SubscriptionList?
    @State private var previewingList: SubscriptionList?
    @State private var showGuideSheet = false
    @State private var showBatchDeleteConfirm = false
    @State private var deletingList: SubscriptionList?
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var language: AppLanguage { model.settings.language }
    private var accountKey: String { PixAPRuntime.shared.activeAccountKey }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var isSingleEmptyDefault: Bool {
        lists.count == 1 && lists[0].isEmptySources
    }

    var body: some View {
        let _ = model.settingsRevision
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                let columns = Array(
                    repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                    count: sizeClass == .regular ? 3 : 2
                )

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(lists) { list in
                        SubscriptionListCardView(
                            list: list,
                            hideFooterActions: isSingleEmptyDefault,
                            isMultiSelecting: isMultiSelecting,
                            isSelected: selectedIds.contains(list.id),
                            language: language,
                            onTapCard: {
                                if isMultiSelecting {
                                    toggleSelection(list.id)
                                } else {
                                    editingListId = list.id
                                }
                            },
                            onTapPreview: {
                                model.triggerHaptic()
                                previewingList = list
                            },
                            onTapDelete: {
                                model.triggerHaptic()
                                deletingList = list
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if isSingleEmptyDefault && !isMultiSelecting {
                    HStack {
                        Spacer(minLength: 0)
                        SubscriptionEmptyOnboardingCard(language: language)
                            .frame(maxWidth: 460)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.bottom, 28)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .pixapEnableRightEdgePop(enabled: !isMultiSelecting)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if isMultiSelecting {
                    Button(t("cancel", "取消")) {
                        isMultiSelecting = false
                        selectedIds.removeAll()
                    }
                    Button(role: .destructive) {
                        showBatchDeleteConfirm = true
                    } label: {
                        Text(
                            selectedIds.isEmpty
                                ? t("delete", "删除")
                                : "\(t("delete", "删除")) (\(selectedIds.count))"
                        )
                    }
                    .disabled(selectedIds.isEmpty)
                } else {
                    Button {
                        createNewListAndEdit()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(t("subscription_create_new", "新建"))

                    if !isSingleEmptyDefault {
                        Button {
                            isMultiSelecting = true
                            selectedIds.removeAll()
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .accessibilityLabel(t("subscription_multi_select", "多选"))
                    }

                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel(t("subscription_guide_title", "使用说明"))
                }
            }
        }
        .navigationDestination(item: $editingListId) { targetId in
            SubscriptionListEditorView(
                listId: targetId,
                language: language,
                preferredColorScheme: model.preferredColorScheme
            ) {
                reloadLists()
            }
        }
        .navigationDestination(item: $pendingNewList) { draft in
            SubscriptionListEditorView(
                listId: draft.id,
                pendingNewList: draft,
                language: language,
                preferredColorScheme: model.preferredColorScheme
            ) {
                reloadLists()
            }
        }
        .navigationDestination(item: $previewingList) { list in
            SubscriptionPreviewContainerView(
                list: list,
                language: language,
                preferredColorScheme: model.preferredColorScheme
            )
        }
        .sheet(isPresented: $showGuideSheet) {
            SubscriptionGuideSheetView(
                language: language,
                preferredColorScheme: model.preferredColorScheme
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .alert(
            t("subscription_batch_delete_title", "删除所选清单"),
            isPresented: $showBatchDeleteConfirm
        ) {
            Button(t("delete", "删除"), role: .destructive) {
                performBatchDelete()
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        } message: {
            Text(
                String(
                    format: t("subscription_batch_delete_message", "确定删除已选的 %d 个清单吗？若已没有剩余清单，将自动创建一个空白的默认清单。"),
                    selectedIds.count
                )
            )
        }
        .alert(
            t("subscription_delete_confirm_title", "删除清单"),
            isPresented: Binding(
                get: { deletingList != nil },
                set: { if !$0 { deletingList = nil } }
            )
        ) {
            Button(t("delete", "删除"), role: .destructive) {
                if let target = deletingList {
                    deletingList = nil
                    performSingleDelete(target)
                }
            }
            Button(t("cancel", "取消"), role: .cancel) {
                deletingList = nil
            }
        } message: {
            Text(t("subscription_delete_confirm_message", "确定删除这个清单吗？若已没有剩余清单，将自动创建一个空白的默认清单。"))
        }
        .onAppear { reloadLists() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            reloadLists()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            editingListId = nil
            pendingNewList = nil
            previewingList = nil
            deletingList = nil
            isMultiSelecting = false
            selectedIds.removeAll()
            reloadLists()
        }
        .settingsSubpageStyle(
            title: t("subscription_lists", "订阅清单"),
            pageKey: "subscriptions",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    private func reloadLists() {
        do {
            lists = try PixAPRuntime.shared.subscriptionListStore.lists(
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            let validIds = Set(lists.map(\.id))
            selectedIds = selectedIds.intersection(validIds)
            if let preview = previewingList, !validIds.contains(preview.id) {
                previewingList = nil
            }
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
        PixAPHaptics.selection()
    }

    private func createNewListAndEdit() {
        model.triggerHaptic()
        do {
            pendingNewList = try PixAPRuntime.shared.subscriptionListStore.makePendingNewList(
                forAccountKey: accountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单"),
                mode: .illust,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func performSingleDelete(_ list: SubscriptionList) {
        do {
            _ = try PixAPRuntime.shared.subscriptionListStore.deleteLists(
                ids: [list.id],
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            reloadLists()
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func performBatchDelete() {
        guard !selectedIds.isEmpty else { return }
        do {
            _ = try PixAPRuntime.shared.subscriptionListStore.deleteLists(
                ids: selectedIds,
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            selectedIds.removeAll()
            isMultiSelecting = false
            reloadLists()
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }
}

// MARK: - Clean Minimalist List Card

private struct SubscriptionListCardView: View {
    let list: SubscriptionList
    let hideFooterActions: Bool
    let isMultiSelecting: Bool
    let isSelected: Bool
    let language: AppLanguage
    let onTapCard: () -> Void
    let onTapPreview: () -> Void
    let onTapDelete: () -> Void

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var summaryText: String {
        var tokens: [String] = []
        for tag in list.tags.prefix(3) {
            let label = tag.displayName ?? tag.rawName
            tokens.append("#\(label)")
        }
        for creator in list.creators.prefix(max(0, 4 - tokens.count)) {
            tokens.append(creator.name)
        }
        if tokens.isEmpty {
            return t("subscription_empty_card_summary", "暂未添加内容")
        }
        return tokens.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onTapCard) {
                VStack(alignment: .leading, spacing: 8) {
                    ZStack(alignment: .topTrailing) {
                        SubscriptionSquareCoverView(coverDisplay: list.coverDisplay, cornerRadius: 12)

                        if isMultiSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : .white)
                                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                .padding(8)
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(list.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Image(systemName: list.mode == .novel ? "book.closed" : "photo")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.tertiary)
                        }

                        Text(summaryText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isMultiSelecting && !hideFooterActions {
                HStack(spacing: 8) {
                    Button(role: .destructive, action: onTapDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 12.5, weight: .medium))
                            .frame(width: 28, height: 26)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .controlSize(.small)
                    .accessibilityLabel(t("delete", "删除"))

                    Button(action: onTapPreview) {
                        Text(t("subscription_preview_action", "预览"))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, minHeight: 26)
                    }
                    .buttonStyle(.bordered)
                    .tint(.accentColor)
                    .controlSize(.small)
                    .disabled(list.isEmptySources)
                }
            }
        }
        .padding(10)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.18),
                    lineWidth: isSelected ? 2 : 0.5
                )
        )
    }
}

// MARK: - Clean & Concise Guide Sheet (3 Landscape Cards + 4 Plain-Text Notes, Zero Clutter)

struct SubscriptionGuideSheetView: View {
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Spacer(minLength: 4)
                        SubscriptionMinimalGuideDiagramsView(language: language, compact: true)

                        VStack(alignment: .leading, spacing: 0) {
                            guideNote(
                                title: t("subscription_guide_or_title", "匹配方式"),
                                detail: t("subscription_guide_or_body", "作品命中清单中的任意标签或作者就会显示；如需同时包含特定词，可在「筛选」中填写。")
                            )
                            Divider().padding(.leading, 16)

                            guideNote(
                                title: t("subscription_guide_engine_title", "加载方式"),
                                detail: t("subscription_guide_engine_body", "首屏会先从部分标签和作者加载作品，继续下滑时再逐步补充，已浏览的作品顺序不会跳动。")
                            )
                            Divider().padding(.leading, 16)

                            guideNote(
                                title: t("subscription_guide_mode_title", "类型与屏蔽"),
                                detail: t("subscription_guide_mode_body", "清单分为插画和小说两种类型，各自独立浏览；屏蔽词会同时过滤作品标题与标签。")
                            )
                            Divider().padding(.leading, 16)

                            guideNote(
                                title: t("subscription_guide_toggle_title", "实验性功能"),
                                detail: t("subscription_guide_toggle_body", "可随时在「偏好设置」中关闭入口或清空全部清单。")
                            )
                        }
                        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(
                                    Color(uiColor: .separator).opacity(colorScheme == .dark ? 0.36 : 0.28),
                                    lineWidth: 0.75
                                )
                        )
                        Spacer(minLength: 12)
                    }
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity, minHeight: max(0, proxy.size.height - 24))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_guide_title", "使用说明"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("done", "完成")) { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
    }

    private func guideNote(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
