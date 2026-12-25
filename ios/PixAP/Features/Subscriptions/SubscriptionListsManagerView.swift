import PixAPCore
import SwiftUI

// MARK: - Subscription Lists Management Page (Me -> Below Preferences)

struct SubscriptionListsManagerView: View {
    @ObservedObject var model: MoreSettingsModel

    @State private var lists: [SubscriptionList] = []
    @State private var isMultiSelecting = false
    @State private var selectedIds = Set<UUID>()
    @State private var editingListId: UUID?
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
            VStack(alignment: .leading, spacing: 18) {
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

                // Empty-space onboarding guide when user only has a single empty default list.
                if isSingleEmptyDefault && !isMultiSelecting {
                    SubscriptionEmptyOnboardingCard(
                        language: language,
                        onPrimaryAction: {
                            if let first = lists.first {
                                editingListId = first.id
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, 28)
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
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
                    .accessibilityLabel(t("subscription_create_new", "新建订阅清单"))

                    Button {
                        isMultiSelecting = true
                        selectedIds.removeAll()
                    } label: {
                        Image(systemName: "checklist")
                    }
                    .accessibilityLabel(t("subscription_multi_select", "多选清单"))

                    Button {
                        showGuideSheet = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel(t("subscription_guide_title", "订阅清单说明"))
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
        .sheet(item: $previewingList) { list in
            SubscriptionQuickPreviewView(
                list: list,
                accountKey: accountKey,
                language: language,
                preferredColorScheme: model.preferredColorScheme
            )
        }
        .sheet(isPresented: $showGuideSheet) {
            SubscriptionGuideSheetView(
                language: language,
                preferredColorScheme: model.preferredColorScheme
            )
            .presentationDetents([.medium, .large])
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
            let created = try PixAPRuntime.shared.subscriptionListStore.createList(
                forAccountKey: accountKey,
                name: nil,
                untitledPrefix: t("subscription_untitled_prefix", "未命名清单"),
                mode: .illust,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            reloadLists()
            editingListId = created.id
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
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }
}

// MARK: - List Card View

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

    private var summaryTokens: [String] {
        var tokens: [String] = []
        for tag in list.tags.prefix(3) {
            let label = tag.displayName ?? tag.rawName
            tokens.append("#\(label)")
        }
        for creator in list.creators.prefix(max(0, 4 - tokens.count)) {
            tokens.append("@\(creator.name)")
        }
        return tokens
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onTapCard) {
                VStack(alignment: .leading, spacing: 9) {
                    ZStack(alignment: .topTrailing) {
                        SubscriptionSquareCoverView(coverDisplay: list.coverDisplay, cornerRadius: 12)

                        if isMultiSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : .white)
                                .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                                .padding(8)
                        } else {
                            Text(list.mode == .illust ? t("tab_illust", "插画") : t("home_tab_novel", "小说"))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.48), in: Capsule())
                                .padding(7)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(list.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if summaryTokens.isEmpty {
                            Text(t("subscription_card_empty_hint", "点击添加 Tag 或作者"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        } else {
                            Text(summaryTokens.joined(separator: " "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .topLeading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isMultiSelecting {
                Divider()
                HStack {
                    Text("\(list.sourceCount)/\(SubscriptionListLimits.maxSourcesPerList)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button(action: onTapPreview) {
                        Label(t("subscription_preview_action", "预览"), systemImage: "eye")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(11)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color(uiColor: .separator).opacity(0.22),
                    lineWidth: isSelected ? 2 : 0.5
                )
        )
    }
}

// MARK: - Empty Onboarding Card & Guide Sheet

struct SubscriptionEmptyOnboardingCard: View {
    let language: AppLanguage
    let onPrimaryAction: () -> Void

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_onboarding_title", "打造你的专属自定义信息流"))
                    .font(.headline)
                Text(t("experimental_badge", "实验性"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
            }

            Text(
                t(
                    "subscription_onboarding_body",
                    "将你喜欢的 Tag 或创作者组合进同一个订阅清单，搭配专属屏蔽词与筛选条件，即可在「动态 → 订阅」里一站式刷取最新全站作品。"
                )
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                guideBullet(icon: "tag", text: t("subscription_onboarding_tip_1", "点按任意作品的 Tag 可直接加入默认清单或新建清单"))
                guideBullet(icon: "person.2", text: t("subscription_onboarding_tip_2", "无需关注也能将喜欢的作者加入清单，按插画或小说模式独立浏览"))
                guideBullet(icon: "line.3.horizontal.decrease.circle", text: t("subscription_onboarding_tip_3", "多源之间自动并集混合，支持「必须包含」关键词与屏蔽词精准过滤"))
            }

            Button(action: onPrimaryAction) {
                Text(t("subscription_onboarding_cta", "去编辑默认清单"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 4)
        }
        .padding(16)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(uiColor: .separator).opacity(0.22), lineWidth: 0.5)
        )
    }

    private func guideBullet(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(Color.accentColor)
                .frame(width: 16, alignment: .center)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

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
                VStack(alignment: .leading, spacing: 16) {
                    guideSection(
                        icon: "sparkles.rectangle.stack",
                        title: t("subscription_guide_q1", "什么是订阅清单？"),
                        body: t("subscription_guide_a1", "订阅清单是实验性的自定义信息流功能。你可以把多个感兴趣的 Tag 和创作者放进同一个清单，在「动态 → 订阅」中集中浏览。")
                    )
                    guideSection(
                        icon: "arrow.triangle.merge",
                        title: t("subscription_guide_q2", "多个 Tag 与筛选如何生效？"),
                        body: t("subscription_guide_a2", "同一清单里的多个 Tag 与创作者为并集（OR）关系，系统会先随机拉取 2–3 个来源迅速呈现首屏，并在你尚未滑动到的下方区域动态混合其余结果。如需交集筛选，可在编辑页筛选设置中添加「必须包含」关键词。")
                    )
                    guideSection(
                        icon: "gauge.with.dots.needle.33percent",
                        title: t("subscription_guide_q3", "为什么建议控制来源数量？"),
                        body: t("subscription_guide_a3", "每个 Tag 和创作者都需要单独向 Pixiv 拉取作品。添加过多来源会显著增加等待时间，因此单个清单上限为 25 项。")
                    )
                    guideSection(
                        icon: "gearshape",
                        title: t("subscription_guide_q4", "如何关闭订阅清单？"),
                        body: t("subscription_guide_a4", "如果不使用此功能，可随时前往「偏好设置 → 其他」关闭订阅清单，并选择仅隐藏入口或同时清空数据。")
                    )
                }
                .padding(18)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_guide_title", "订阅清单说明"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("done", "完成")) { dismiss() }
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
    }

    private func guideSection(icon: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(body)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
