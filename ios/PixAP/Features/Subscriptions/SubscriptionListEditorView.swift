import PixAPCore
import SwiftUI

// MARK: - Subscription List Editor View

struct SubscriptionListEditorView: View {
    let listId: UUID
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    var onDeleted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var draft: SubscriptionList?
    @State private var blockedInput = ""
    @State private var mustIncludeInput = ""
    @State private var showTagPicker = false
    @State private var showCreatorPicker = false
    @State private var showPreviewSheet = false
    @State private var showDeleteConfirm = false
    @State private var loadFailed = false
    @State private var isDeleted = false
    @State private var hasDirtyName = false
    @State private var nameSaveTask: Task<Void, Never>?

    private var accountKey: String {
        PixAPRuntime.shared.activeAccountKey
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var bookmarkThresholds: [(Int, String)] {
        [
            (0, t("all", "全部")),
            (100, "100+"),
            (500, "500+"),
            (1000, "1000+"),
            (5000, "5000+"),
            (10000, "10000+"),
        ]
    }

    private var aiFilterOptions: [(Int, String)] {
        [
            (0, t("search_ai_all", "全部（含AI）")),
            (1, t("search_ai_human_only", "只看手绘")),
            (2, t("search_ai_only", "只看AI")),
        ]
    }

    private var dateRangeOptions: [(SubscriptionDateRangePreset, String)] {
        [
            (.all, t("all", "全部")),
            (.withinDay, t("search_date_day", "一天内")),
            (.withinWeek, t("search_date_week", "一周内")),
            (.withinMonth, t("search_date_month", "一个月内")),
            (.withinHalfYear, t("search_date_half_year", "半年内")),
            (.withinYear, t("search_date_year", "一年内")),
        ]
    }

    private var searchTargetOptions: [(String, String)] {
        [
            ("partial_match_for_tags", t("search_target_partial", "标签部分匹配")),
            ("exact_match_for_tags", t("search_target_exact", "标签完全匹配")),
            ("title_and_caption", t("search_target_title_caption", "标题与简介")),
        ]
    }

    var body: some View {
        Group {
            if let list = draft {
                editorList(list)
            } else if loadFailed {
                VStack(spacing: 12) {
                    Text("(´・ω・`)")
                        .font(.title)
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "未找到该订阅清单"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.pixapGroupedBackground.ignoresSafeArea())
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.pixapGroupedBackground.ignoresSafeArea())
            }
        }
        .navigationTitle(t("subscription_edit_title", "编辑订阅清单"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    flushDirtyNameIfNeeded()
                    showPreviewSheet = true
                } label: {
                    Label(t("subscription_preview_action", "预览"), systemImage: "eye")
                }
                .disabled(draft == nil)
            }
        }
        .task(id: listId) {
            loadList()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                flushDirtyNameIfNeeded()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            isDeleted = true
            nameSaveTask?.cancel()
            dismiss()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSubscriptionListsDidChange)) { _ in
            guard !isDeleted, !hasDirtyName else { return }
            syncFreshCoverAndEnrichment()
        }
        .sheet(isPresented: $showTagPicker) {
            if let list = draft {
                let maxTags = max(list.tags.count, SubscriptionListLimits.maxSourcesPerList - list.creators.count)
                SubscriptionTagPickerSheet(
                    initialTags: list.tags,
                    excludingListId: list.id,
                    mode: list.mode,
                    accountKey: accountKey,
                    maxSelectableTags: maxTags,
                    language: language,
                    preferredColorScheme: preferredColorScheme
                ) { updatedTags in
                    mutateDraft { $0.tags = updatedTags }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showCreatorPicker) {
            if let list = draft {
                let maxCreators = max(list.creators.count, SubscriptionListLimits.maxSourcesPerList - list.tags.count)
                SubscriptionCreatorPickerSheet(
                    initialCreators: list.creators,
                    maxSelectableCreators: maxCreators,
                    language: language,
                    preferredColorScheme: preferredColorScheme
                ) { updatedCreators in
                    mutateDraft { $0.creators = updatedCreators }
                    enrichPlaceholderCreatorsIfNeeded(updatedCreators)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: $showPreviewSheet) {
            if let list = draft {
                SubscriptionQuickPreviewView(
                    list: list,
                    accountKey: accountKey,
                    language: language,
                    preferredColorScheme: preferredColorScheme
                )
            }
        }
        .alert(
            t("subscription_delete_confirm_title", "删除订阅清单"),
            isPresented: $showDeleteConfirm
        ) {
            Button(t("delete", "删除"), role: .destructive) {
                deleteCurrentList()
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        } message: {
            Text(t("subscription_delete_confirm_message", "确定删除这个订阅清单吗？若删除后清单为空，将自动新建一个空的默认清单。"))
        }
        .preferredColorScheme(preferredColorScheme)
    }

    @ViewBuilder
    private func editorList(_ list: SubscriptionList) -> some View {
        let modeIndexBinding = Binding<Int>(
            get: { list.mode == .novel ? 1 : 0 },
            set: { idx in
                let target: SubscriptionListMode = idx == 1 ? .novel : .illust
                guard target != list.mode else { return }
                PixAPHaptics.selection()
                mutateDraft { $0.mode = target }
            }
        )

        List {
            // Mode selector (True single-layer Liquid Glass segmented control) & List Name
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    LiquidGlassSegmentedBar(
                        titles: [
                            t("subscription_mode_illust", "插画模式"),
                            t("subscription_mode_novel", "小说模式"),
                        ],
                        selectedIndex: modeIndexBinding,
                        height: 38,
                        apportionsByContent: false,
                        fillsProposedWidth: true
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)

                    Text(
                        list.mode == .illust
                            ? t("subscription_mode_illust_hint", "将在「动态 → 订阅」中以插画瀑布流展示")
                            : t("subscription_mode_novel_hint", "将在「动态 → 订阅」中以小说列表展示")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.pixapCardBackground)

                HStack(spacing: 10) {
                    Text(t("subscription_list_name", "清单名称"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    TextField(
                        t("subscription_default_list_name", "默认清单"),
                        text: Binding(
                            get: { draft?.name ?? "" },
                            set: { newVal in
                                draft?.name = newVal
                                hasDirtyName = true
                                scheduleDebouncedNameSave()
                            }
                        )
                    )
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
                    .onSubmit {
                        flushDirtyNameIfNeeded()
                    }
                }
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(t("subscription_basic_section", "基本设置"))
            } footer: {
                performanceWarningFooter(for: list)
            }

            // Section 1: Tags
            Section {
                if list.tags.isEmpty {
                    Text(t("subscription_no_tags_yet", "暂未添加 Tag"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.pixapCardBackground)
                } else {
                    PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(list.tags) { tag in
                            removableTagChip(tag) {
                                mutateDraft { $0.tags.removeAll { $0.id == tag.id } }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.pixapCardBackground)
                }

                Button {
                    showTagPicker = true
                } label: {
                    Label(t("subscription_add_tags_title", "添加 Tag"), systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.medium))
                }
                .disabled(list.isAtHardLimit)
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(String(format: t("subscription_tags_section_header", "Tag（%d）"), list.tags.count))
            }

            // Section 2: Creators / Authors
            Section {
                if list.creators.isEmpty {
                    Text(t("subscription_no_creators_yet", "暂未添加作者 / 创作者"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.pixapCardBackground)
                } else {
                    ForEach(list.creators) { creator in
                        HStack(spacing: 10) {
                            if let avatar = creator.avatarURL, !avatar.isEmpty {
                                SubscriptionRemoteThumbnailView(urlString: avatar, maxPixelDimension: 100)
                                    .frame(width: 32, height: 32)
                                    .clipShape(Circle())
                            } else {
                                ZStack {
                                    Circle().fill(Color.accentColor.opacity(0.14))
                                    Image(systemName: "person.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color.accentColor)
                                }
                                .frame(width: 32, height: 32)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(creator.name)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text("ID: \(creator.userId)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                mutateDraft { $0.creators.removeAll { $0.userId == creator.userId } }
                            } label: {
                                Image(systemName: "minus.circle.fill")
                                    .foregroundStyle(.red.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                        .listRowBackground(Color.pixapCardBackground)
                    }
                }

                Button {
                    showCreatorPicker = true
                } label: {
                    Label(t("subscription_add_creators_title", "添加作者 / 创作者"), systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.medium))
                }
                .disabled(list.isAtHardLimit)
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(String(format: t("subscription_creators_section_header", "作者 / 创作者（%d）"), list.creators.count))
            }

            // Section 3: Blocked Keywords (filters Title + Tags)
            Section {
                HStack(spacing: 8) {
                    TextField(
                        t("subscription_blocked_placeholder", "输入要屏蔽的标题或 Tag 关键词…"),
                        text: $blockedInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addBlockedKeyword() }

                    Button(t("add", "添加")) {
                        addBlockedKeyword()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(blockedInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .listRowBackground(Color.pixapCardBackground)

                if !list.blockedKeywords.isEmpty {
                    PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(list.blockedKeywords, id: \.self) { kw in
                            removablePlainChip(kw, tint: .red) {
                                mutateDraft { $0.blockedKeywords.removeAll { $0 == kw } }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.pixapCardBackground)
                }
            } header: {
                Text(t("subscription_blocked_section", "屏蔽词（过滤标题与 Tag）"))
            }

            // Section 4: Filter Settings (aligned with Search filters + Must-Include)
            Section {
                // Must-include keywords (compensates for OR semantics across multiple tags/creators)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField(
                            t("subscription_must_include_placeholder", "必须包含的关键词（匹配标题或 Tag）…"),
                            text: $mustIncludeInput
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { addMustIncludeKeyword() }

                        Button(t("add", "添加")) {
                            addMustIncludeKeyword()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !list.filter.mustIncludeKeywords.isEmpty {
                        PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                            ForEach(list.filter.mustIncludeKeywords, id: \.self) { kw in
                                removablePlainChip(kw, tint: Color.accentColor) {
                                    mutateDraft { $0.filter.mustIncludeKeywords.removeAll { $0 == kw } }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_bookmarks", "收藏数门槛（users入り）"),
                    options: bookmarkThresholds,
                    selection: Binding(
                        get: { list.filter.minBookmarks },
                        set: { val in mutateDraft { $0.filter.minBookmarks = val } }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_ai", "AI 作品"),
                    options: aiFilterOptions,
                    selection: Binding(
                        get: { list.filter.aiFilterType },
                        set: { val in mutateDraft { $0.filter.aiFilterType = val } }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_date", "发布时间"),
                    options: dateRangeOptions,
                    selection: Binding(
                        get: { list.filter.dateRange },
                        set: { val in mutateDraft { $0.filter.dateRange = val } }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_target", "匹配方式"),
                    options: searchTargetOptions,
                    selection: Binding(
                        get: { list.filter.searchTarget },
                        set: { val in mutateDraft { $0.filter.searchTarget = val } }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(t("subscription_filter_section", "筛选设置"))
            } footer: {
                Text(t("subscription_or_relation_hint", "清单内多个 Tag 与创作者之间为并集（OR）关系；如需限定交集条件，请在上方添加「必须包含」关键词。"))
            }

            // Delete list action
            Section {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    HStack {
                        Spacer()
                        Text(t("subscription_delete_list", "删除此清单"))
                        Spacer()
                    }
                }
                .listRowBackground(Color.pixapCardBackground)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .onDisappear {
            flushDirtyNameIfNeeded()
        }
    }

    @ViewBuilder
    private func performanceWarningFooter(for list: SubscriptionList) -> some View {
        let count = list.sourceCount
        let maxCount = SubscriptionListLimits.maxSourcesPerList
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: list.isAtHardLimit ? "exclamationmark.octagon.fill" : (list.isOverSoftWarningLimit ? "exclamationmark.triangle.fill" : "info.circle"))
                .font(.caption)
                .foregroundStyle(list.isAtHardLimit ? .red : (list.isOverSoftWarningLimit ? .orange : .secondary))
            Text(
                list.isAtHardLimit
                    ? String(format: t("subscription_limit_hard_footer", "已达安全上限（%d / %d），请先移除部分 Tag 或创作者再添加。"), count, maxCount)
                    : String(format: t("subscription_limit_soft_footer", "添加太多 Tag 或创作者会显著减慢加载速度（当前 %d / %d）。"), count, maxCount)
            )
            .font(.caption)
            .foregroundStyle(list.isAtHardLimit ? .red : (list.isOverSoftWarningLimit ? .orange : .secondary))
        }
    }

    private func removableTagChip(_ tag: SubscriptionTagItem, onRemove: @escaping () -> Void) -> some View {
        let label = (tag.displayName?.isEmpty == false && tag.displayName?.caseInsensitiveCompare(tag.rawName) != .orderedSame)
            ? "\(tag.displayName!) · \(tag.rawName)"
            : tag.rawName
        return removablePlainChip(label, tint: Color.accentColor, onRemove: onRemove)
    }

    private func removablePlainChip(_ text: String, tint: Color, onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            HStack(spacing: 5) {
                Text(text)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(tint.opacity(0.75))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func addBlockedKeyword() {
        let trimmed = blockedInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        blockedInput = ""
        mutateDraft { $0.blockedKeywords = SubscriptionFilterConfig.sanitizedKeywords($0.blockedKeywords + [trimmed]) }
    }

    private func addMustIncludeKeyword() {
        let trimmed = mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        mustIncludeInput = ""
        mutateDraft { $0.filter.mustIncludeKeywords = SubscriptionFilterConfig.sanitizedKeywords($0.filter.mustIncludeKeywords + [trimmed]) }
    }

    private func loadList() {
        isDeleted = false
        hasDirtyName = false
        nameSaveTask?.cancel()
        do {
            if let loaded = try PixAPRuntime.shared.subscriptionListStore.list(id: listId, forAccountKey: accountKey) {
                draft = loaded
                loadFailed = false
                enrichPlaceholderCreatorsIfNeeded(loaded.creators)
            } else {
                loadFailed = true
            }
        } catch {
            loadFailed = true
        }
    }

    private func syncFreshCoverAndEnrichment() {
        guard let fresh = try? PixAPRuntime.shared.subscriptionListStore.list(id: listId, forAccountKey: accountKey) else {
            return
        }
        if draft?.coverURLs != fresh.coverURLs || draft?.creators != fresh.creators {
            draft?.coverURLs = fresh.coverURLs
            draft?.coverUpdatedAtMs = fresh.coverUpdatedAtMs
            draft?.creators = fresh.creators
        }
    }

    private func scheduleDebouncedNameSave() {
        nameSaveTask?.cancel()
        nameSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            flushDirtyNameIfNeeded()
        }
    }

    private func flushDirtyNameIfNeeded() {
        nameSaveTask?.cancel()
        nameSaveTask = nil
        guard hasDirtyName, !isDeleted else { return }
        hasDirtyName = false
        persistCurrentDraft()
    }

    private func enrichPlaceholderCreatorsIfNeeded(_ creators: [SubscriptionCreatorItem]) {
        let placeholders = creators.filter { $0.name == "ID \($0.userId)" || $0.avatarURL == nil }
        guard !placeholders.isEmpty else { return }
        let targetListId = listId
        let targetAcc = accountKey
        Task.detached(priority: .utility) {
            let rt = PixAPRuntime.shared
            for creator in placeholders {
                if let detail = try? await rt.api.getUserDetail(userId: creator.userId) {
                    let resolved = SubscriptionCreatorItem(
                        userId: creator.userId,
                        name: detail.user.name,
                        avatarURL: detail.user.profileImageUrls.medium
                    )
                    _ = try? rt.subscriptionListStore.updateCreatorMetadataIfPresent(
                        resolved,
                        inListId: targetListId,
                        forAccountKey: targetAcc
                    )
                }
            }
        }
    }

    private func mutateDraft(_ mutate: (inout SubscriptionList) -> Void) {
        guard !isDeleted, var current = draft else { return }
        nameSaveTask?.cancel()
        nameSaveTask = nil
        hasDirtyName = false
        mutate(&current)
        do {
            let saved = try PixAPRuntime.shared.subscriptionListStore.updateList(
                current,
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            draft = saved
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func persistCurrentDraft() {
        guard !isDeleted, let current = draft else { return }
        do {
            let saved = try PixAPRuntime.shared.subscriptionListStore.updateList(
                current,
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            draft = saved
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func deleteCurrentList() {
        isDeleted = true
        hasDirtyName = false
        nameSaveTask?.cancel()
        nameSaveTask = nil
        draft = nil
        do {
            _ = try PixAPRuntime.shared.subscriptionListStore.deleteLists(
                ids: [listId],
                forAccountKey: accountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            onDeleted?()
            dismiss()
        } catch {
            isDeleted = false
            loadList()
            NativeHUD.showError(error.localizedDescription)
        }
    }
}
