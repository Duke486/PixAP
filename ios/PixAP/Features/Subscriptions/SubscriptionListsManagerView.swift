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
                    VStack(spacing: 14) {
                        SubscriptionMonochromeEmptySchematicView()

                        Text(t("subscription_empty_manager_hint", "点按默认清单添加标签或作者，\n或点按右上角 + 新建"))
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
                        title: t("subscription_guide_combine_title", "组合标签与作者"),
                        detail: t("subscription_guide_combine_body", "把喜欢的标签和作者收进同一清单，在作品页点按标签即可快速加入或新建。")
                    )

                    featureRow(
                        symbol: "line.3.horizontal.decrease.circle.fill",
                        title: t("subscription_guide_or_title", "匹配与筛选"),
                        detail: t("subscription_guide_or_body", "作品命中清单中的任意标签或作者就会显示；可通过「必须包含」和屏蔽词进一步过滤。")
                    )

                    featureRow(
                        symbol: "square.grid.2x2.fill",
                        title: t("subscription_guide_engine_title", "分开浏览与按需加载"),
                        detail: t("subscription_guide_engine_body", "清单分为插画与小说两种类型，在「动态 → 订阅」随时切换；下滑时逐步加载新作品，不打乱已浏览顺序。")
                    )

                    featureRow(
                        symbol: "gearshape.fill",
                        title: t("subscription_guide_toggle_title", "实验性功能"),
                        detail: t("subscription_guide_toggle_body", "可随时在设置中关闭入口，或清空全部订阅清单。")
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
