import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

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
    @State private var draggedListId: UUID?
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
                        .opacity(draggedListId == list.id ? 0.55 : 1)
                        .onDrag {
                            guard !isMultiSelecting, lists.count > 1 else {
                                return NSItemProvider()
                            }
                            draggedListId = list.id
                            PixAPHaptics.selection()
                            return NSItemProvider(object: list.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: SubscriptionListReorderDropDelegate(
                                targetId: list.id,
                                lists: $lists,
                                draggedId: $draggedListId,
                                onCommitOrder: { orderedIds in
                                    commitReorder(orderedIds)
                                }
                            )
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if isSingleEmptyDefault && !isMultiSelecting {
                    VStack(spacing: 14) {
                        SubscriptionMonochromeEmptySchematicView()

                        Text(t("subscription_empty_manager_hint", "在作品页点按标签即可直接加入，\n也可点按默认清单或右上角 + 整理"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 320)

                        Button {
                            showGuideSheet = true
                        } label: {
                            Text(t("subscription_learn_more", "了解使用方式"))
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, -8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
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
            .presentationSizing(.form)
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
                    format: t("subscription_batch_delete_message", "确定删除已选的 %d 个清单吗？"),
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
            Text(t("subscription_delete_confirm_message", "确定删除这个清单吗？"))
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

    private func commitReorder(_ orderedIds: [UUID]) {
        guard !orderedIds.isEmpty else { return }
        do {
            try PixAPRuntime.shared.subscriptionListStore.reorderLists(
                orderedIds: orderedIds,
                forAccountKey: accountKey
            )
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
            reloadLists()
        } catch {
            NativeHUD.showError(error.localizedDescription)
            reloadLists()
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
                            .font(.system(size: 13, weight: .medium))
                            .frame(minWidth: 36, minHeight: 30)
                            .contentShape(Rectangle())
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
                            .frame(maxWidth: .infinity, minHeight: 30)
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

// MARK: - Drag-to-Reorder Drop Delegate

private struct SubscriptionListReorderDropDelegate: DropDelegate {
    let targetId: UUID
    @Binding var lists: [SubscriptionList]
    @Binding var draggedId: UUID?
    let onCommitOrder: ([UUID]) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggedId != nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        guard let draggedId,
              draggedId != targetId,
              let fromIndex = lists.firstIndex(where: { $0.id == draggedId }),
              let toIndex = lists.firstIndex(where: { $0.id == targetId }) else {
            return
        }
        withAnimation(.snappy(duration: 0.22)) {
            lists.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
        PixAPHaptics.selection()
    }

    func performDrop(info: DropInfo) -> Bool {
        guard draggedId != nil else { return false }
        draggedId = nil
        onCommitOrder(lists.map(\.id))
        return true
    }
}

// MARK: - Native Apple Welcome-Style Guide Sheet (Pure Canvas, Zero Cards, Bare SF Symbols)

struct SubscriptionGuideSheetView: View {
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    @Environment(\.dismiss) private var dismiss

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 14) {
                        Image(systemName: "square.stack.3d.up.fill")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)

                        Text(t("subscription_lists", "订阅清单"))
                            .font(.title.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 6)

                    featureRow(
                        symbol: "number.circle.fill",
                        title: t("subscription_guide_tag_title", "点按标签，直接订阅"),
                        detail: t("subscription_guide_tag_body", "在作品页点按任意标签，即可直接加入订阅清单或新建清单，刷图时随手追角色、作品与题材。")
                    )

                    featureRow(
                        symbol: "person.crop.circle.badge.plus",
                        title: t("subscription_guide_creator_title", "作者主页一键加入"),
                        detail: t("subscription_guide_creator_body", "在作者主页点按「加入清单」，把喜欢的作者放进同一个订阅清单里一起追更。")
                    )

                    featureRow(
                        symbol: "square.grid.2x2.fill",
                        title: t("subscription_guide_feed_title", "打造专属动态"),
                        detail: t("subscription_guide_feed_body", "在动态中随时切换不同订阅主题，插画与小说分开浏览，还支持筛选与屏蔽词。")
                    )
                }
                .frame(maxWidth: 440, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }

            VStack(spacing: 0) {
                Button {
                    dismiss()
                } label: {
                    Text(t("done", "完成"))
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: 440)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(preferredColorScheme)
    }

    private func featureRow(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: 34, alignment: .center)
                .padding(.top, 2)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
