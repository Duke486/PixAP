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
            VStack(alignment: .leading, spacing: 20) {
                let columns = Array(
                    repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                    count: sizeClass == .regular ? 3 : 2
                )

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(lists) { list in
                        SubscriptionListCardView(
                            list: list,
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
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if isSingleEmptyDefault && !isMultiSelecting {
                    SubscriptionEmptyOnboardingCard(language: language)
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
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

                    Button {
                        isMultiSelecting = true
                        selectedIds.removeAll()
                    } label: {
                        Image(systemName: "checkmark.circle")
                    }
                    .accessibilityLabel(t("subscription_multi_select", "多选"))

                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel(t("subscription_guide_title", "说明"))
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
                    format: t("subscription_batch_delete_message", "确定删除已选的 %d 个订阅清单吗？若删空将自动新建一个空的默认清单。"),
                    selectedIds.count
                )
            )
        }
        .onAppear { reloadLists() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            reloadLists()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            editingListId = nil
            pendingNewList = nil
            previewingList = nil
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
    let isMultiSelecting: Bool
    let isSelected: Bool
    let language: AppLanguage
    let onTapCard: () -> Void
    let onTapPreview: () -> Void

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
            return t("subscription_section_empty", "空")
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

            if !isMultiSelecting {
                Button(action: onTapPreview) {
                    Text(t("subscription_preview_action", "预览"))
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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

// MARK: - Detailed Yet Concise Guide Sheet (3 Landscape Cards + Structured Logic Rules)

struct SubscriptionGuideSheetView: View {
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    @Environment(\.dismiss) private var dismiss

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SubscriptionMinimalGuideDiagramsView(language: language, compact: true)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(t("subscription_guide_section_logic", "功能逻辑说明"))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 14)
                            .padding(.top, 12)
                            .padding(.bottom, 8)

                        Divider().padding(.leading, 14)

                        guideRow(
                            icon: "circle.grid.2x2",
                            tint: Color.accentColor,
                            title: t("subscription_guide_or_title", "并集匹配与交集筛选"),
                            detail: t("subscription_guide_or_body", "同一清单内的标签与作者为「或（OR）」关系，任一来源的作品都会汇入；如需交集筛选，可在「筛选 → 必须包含」中指定关键词。")
                        )
                        Divider().padding(.leading, 48)

                        guideRow(
                            icon: "bolt.horizontal",
                            tint: Color.accentColor,
                            title: t("subscription_guide_engine_title", "懒加载与防跳动混排"),
                            detail: t("subscription_guide_engine_body", "每次优先随机抽样 3–4 个来源极速出首屏，下滑到底后再按需继续抽样新来源并动态混排，已看过的内容不会跳动。")
                        )
                        Divider().padding(.leading, 48)

                        guideRow(
                            icon: "square.split.2x1",
                            tint: Color.accentColor,
                            title: t("subscription_guide_mode_title", "插画与小说独立模式"),
                            detail: t("subscription_guide_mode_body", "每个清单可独立设为「插画」或「小说」类型，动态页自动匹配对应瀑布流或小说视图；跨类型添加标签时会弹窗二次确认。")
                        )
                        Divider().padding(.leading, 48)

                        guideRow(
                            icon: "square.grid.2x2",
                            tint: Color.accentColor,
                            title: t("subscription_guide_cover_title", "封面拼图与过滤规则"),
                            detail: t("subscription_guide_cover_body", "清单封面会谨慎缓存最多 4 张安全作品拼图（不足 4 张显示单张，空清单显示颜文字）；屏蔽词同时过滤标题与标签，作者来源同样生效。")
                        )
                        Divider().padding(.leading, 48)

                        guideRow(
                            icon: "gearshape",
                            tint: Color.accentColor,
                            title: t("subscription_guide_toggle_title", "实验性功能开关"),
                            detail: t("subscription_guide_toggle_body", "订阅清单当前为实验性功能，可随时在「偏好设置」中关闭，关闭时可选择仅隐藏入口或同时清空清单数据。")
                        )
                    }
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color(uiColor: .separator).opacity(0.18), lineWidth: 0.5)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_lists", "订阅清单"))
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

    private func guideRow(icon: String, tint: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
