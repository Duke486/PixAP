import PixAPCore
import SwiftUI

// MARK: - Subscription List Editor View (Explicit Draft + Theme-Colored Save + Unsaved Guard)

struct SubscriptionListEditorView: View {
    let listId: UUID
    /// Non-nil when creating a brand-new unsaved draft list (not persisted until user confirms Save).
    var pendingNewList: SubscriptionList? = nil
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    var isModalSheet: Bool = false
    var onDeleted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var original: SubscriptionList?
    @State private var draft: SubscriptionList?
    @State private var blockedInput = ""
    @State private var blockedSuggestions: [SubscriptionTagItem] = []
    @State private var blockedAutocompleteTask: Task<Void, Never>?
    @State private var mustIncludeInput = ""
    @State private var mustIncludeSuggestions: [SubscriptionTagItem] = []
    @State private var mustIncludeAutocompleteTask: Task<Void, Never>?
    @State private var showTagPicker = false
    @State private var showCreatorPicker = false
    @State private var showDeleteConfirm = false
    @State private var showUnsavedDialog = false
    @State private var loadFailed = false
    @State private var isDeleted = false

    private var accountKey: String {
        PixAPRuntime.shared.activeAccountKey
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var isNewUnsavedList: Bool {
        pendingNewList != nil
    }

    private var hasPendingTypedKeywords: Bool {
        !blockedInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasUnsavedChanges: Bool {
        guard let draft else { return false }
        // 用户决策：新建清单若清空所有标签/作者后直接返回，不保存任何清单且直接返回；
        // 若仍含内容（如从作品 Tag 快捷新建带入的 Tag），返回时弹窗询问「保存 / 放弃更改 / 取消」。
        if isNewUnsavedList {
            return !draft.isEmptySources || hasPendingTypedKeywords
        }
        guard let original else { return false }
        let normOrigName = original.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normDraftName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return normOrigName != normDraftName
            || original.mode != draft.mode
            || original.tags != draft.tags
            || original.creators != draft.creators
            || original.blockedKeywords != draft.blockedKeywords
            || original.filter != draft.filter
            || hasPendingTypedKeywords
    }

    private var bookmarkThresholds: [(Int, String)] {
        [
            (0, t("subscription_filter_any", "不限")),
            (100, "100+"),
            (500, "500+"),
            (1000, "1000+"),
            (5000, "5000+"),
            (10000, "10000+"),
        ]
    }

    private var aiFilterOptions: [(Int, String)] {
        [
            (0, t("subscription_filter_any", "不限")),
            (1, t("subscription_ai_hide", "隐藏 AI")),
            (2, t("subscription_ai_only", "仅看 AI")),
        ]
    }

    private var dateRangeOptions: [(SubscriptionDateRangePreset, String)] {
        [
            (.all, t("subscription_filter_any", "不限")),
            (.withinDay, t("search_date_day", "一天内")),
            (.withinWeek, t("search_date_week", "一周内")),
            (.withinMonth, t("search_date_month", "一个月内")),
            (.withinHalfYear, t("search_date_half_year", "半年内")),
            (.withinYear, t("search_date_year", "一年内")),
        ]
    }

    var body: some View {
        Group {
            if let list = draft {
                editorList(list)
            } else if loadFailed {
                VStack(spacing: 10) {
                    Text("(´・ω・`)")
                        .font(.title2)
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
        .navigationTitle(t("subscription_edit_title", "编辑清单"))
        .navigationBarTitleDisplayMode(.inline)
        // 用户决策：未更改直接返回（支持原生左右侧滑返回）；有更改时拦截返回并询问「保存 / 放弃更改 / 取消」。
        .navigationBarBackButtonHidden(hasUnsavedChanges || isModalSheet)
        .interactiveDismissDisabled(hasUnsavedChanges)
        .pixapEnableRightEdgePop(enabled: !hasUnsavedChanges && !isModalSheet)
        .toolbar {
            if isModalSheet || hasUnsavedChanges {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        handleAttemptBack()
                    } label: {
                        if isModalSheet {
                            Image(systemName: "xmark")
                                .fontWeight(.semibold)
                        } else {
                            Image(systemName: "chevron.left")
                                .fontWeight(.semibold)
                        }
                    }
                    .accessibilityLabel(isModalSheet ? t("cancel", "取消") : t("back", "返回"))
                    // 用户决策：是否保存的确认弹窗直接从左上角叉号/返回按钮气泡弹出。
                    .confirmationDialog(
                        t("subscription_unsaved_changes_title", "是否保存更改？"),
                        isPresented: $showUnsavedDialog,
                        titleVisibility: .visible
                    ) {
                        Button(t("save", "保存")) {
                            saveAndDismiss()
                        }
                        Button(t("subscription_discard_changes", "放弃更改"), role: .destructive) {
                            dismiss()
                        }
                        Button(t("cancel", "取消"), role: .cancel) {}
                    }
                }
            }

            // 用户决策：清单编辑页右上角保存按钮整个按主题色着色。
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    saveAndDismiss()
                } label: {
                    Text(t("save", "保存"))
                        .fontWeight(.semibold)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.accentColor)
                .disabled(draft == nil)
            }
        }
        .task(id: listId) {
            loadList()
        }
        .onDisappear {
            blockedAutocompleteTask?.cancel()
            mustIncludeAutocompleteTask?.cancel()
        }
        .onChange(of: blockedInput) { _, next in
            scheduleBlockedAutocomplete(for: next)
        }
        .onChange(of: mustIncludeInput) { _, next in
            scheduleMustIncludeAutocomplete(for: next)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            isDeleted = true
            dismiss()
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
                    draft?.tags = updatedTags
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
                    draft?.creators = updatedCreators
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .alert(
            t("subscription_delete_confirm_title", "删除清单"),
            isPresented: $showDeleteConfirm
        ) {
            Button(t("delete", "删除"), role: .destructive) {
                deleteCurrentList()
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        } message: {
            Text(t("subscription_delete_confirm_message", "确定删除这个清单吗？"))
        }
        .preferredColorScheme(preferredColorScheme)
    }

    @ViewBuilder
    private func editorList(_ list: SubscriptionList) -> some View {
        List {
            // Combined Name + List Type Section
            Section {
                HStack(spacing: 8) {
                    TextField(
                        t("subscription_list_name_placeholder", "输入清单名称"),
                        text: Binding(
                            get: { draft?.name ?? "" },
                            set: { draft?.name = $0 }
                        )
                    )
                    .submitLabel(.done)

                    if let n = draft?.name, !n.isEmpty {
                        Button {
                            draft?.name = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowBackground(Color.pixapCardBackground)

                VStack(alignment: .leading, spacing: 8) {
                    Text(t("subscription_list_type", "清单类型"))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        listTypeChoiceButton(
                            title: t("tab_illust", "插画"),
                            symbol: "photo",
                            isSelected: list.mode == .illust
                        ) {
                            guard list.mode != .illust else { return }
                            PixAPHaptics.selection()
                            draft?.mode = .illust
                        }

                        listTypeChoiceButton(
                            title: t("home_tab_novel", "小说"),
                            symbol: "book.closed",
                            isSelected: list.mode == .novel
                        ) {
                            guard list.mode != .novel else { return }
                            PixAPHaptics.selection()
                            draft?.mode = .novel
                        }
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(t("subscription_list_name", "清单名称"))
            }

            // Tags
            Section {
                if !list.tags.isEmpty {
                    PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(list.tags) { tag in
                            removableTagChip(tag) {
                                draft?.tags.removeAll { $0.id == tag.id }
                            }
                        }
                    }
                    .transaction { $0.animation = nil }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.pixapCardBackground)
                }

                Button {
                    showTagPicker = true
                } label: {
                    Label(t("add", "添加"), systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                HStack(spacing: 8) {
                    Text(t("tags", "标签"))
                    tagMatchModeSwitcher(selection: list.filter.tagMatchMode) { next in
                        guard draft?.filter.tagMatchMode != next else { return }
                        PixAPHaptics.selection()
                        draft?.filter.tagMatchMode = next
                    }
                    Spacer()
                    if !list.tags.isEmpty {
                        Text("\(list.tags.count)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .textCase(nil)
            }

            // Creators
            Section {
                ForEach(list.creators) { creator in
                    HStack(spacing: 10) {
                        if let avatar = creator.avatarURL, !avatar.isEmpty {
                            SubscriptionRemoteThumbnailView(urlString: avatar, maxPixelDimension: 100)
                                .frame(width: 30, height: 30)
                                .clipShape(Circle())
                        } else {
                            ZStack {
                                Circle().fill(Color(uiColor: .tertiarySystemFill))
                                Image(systemName: "person.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 30, height: 30)
                        }
                        Text(creator.name)
                            .font(.subheadline)
                            .lineLimit(1)
                        Spacer()
                        Button(role: .destructive) {
                            draft?.creators.removeAll { $0.userId == creator.userId }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }

                Button {
                    showCreatorPicker = true
                } label: {
                    Label(t("add", "添加"), systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                }
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                HStack {
                    Text(t("subscription_creators_label", "作者"))
                    if !list.creators.isEmpty {
                        Spacer()
                        Text("\(list.creators.count)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                performanceFooter(for: list)
            }

            // Blocked Keywords
            Section {
                HStack(spacing: 8) {
                    TextField(
                        t("subscription_blocked_placeholder", "屏蔽标题或标签"),
                        text: $blockedInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addBlockedKeyword() }

                    if !blockedInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(t("add", "添加")) { addBlockedKeyword() }
                            .font(.subheadline.weight(.medium))
                    }
                }
                .listRowBackground(Color.pixapCardBackground)

                ForEach(blockedSuggestions.prefix(5)) { item in
                    let distinctTr: String? = {
                        guard let tr = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !tr.isEmpty,
                              tr.caseInsensitiveCompare(item.rawName) != .orderedSame else { return nil }
                        return tr
                    }()
                    Button {
                        addBlockedKeyword(item.rawName)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle")
                                .font(.subheadline)
                                .foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(distinctTr ?? item.rawName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if distinctTr != nil {
                                    Text(item.rawName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                }

                if !list.blockedKeywords.isEmpty {
                    PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(list.blockedKeywords, id: \.self) { kw in
                            removablePlainChip(kw, tint: .red) {
                                draft?.blockedKeywords.removeAll { $0 == kw }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.pixapCardBackground)
                }
            } header: {
                Text(t("subscription_blocked_section", "屏蔽词"))
            }

            // Filters (Clean native rows with crisp row separators + bilingual Tag suggestions for Must-Include)
            Section {
                HStack(spacing: 8) {
                    TextField(
                        t("subscription_must_include_placeholder", "必须包含的关键词"),
                        text: $mustIncludeInput
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { addMustIncludeKeyword() }

                    if !mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(t("add", "添加")) { addMustIncludeKeyword() }
                            .font(.subheadline.weight(.medium))
                    }
                }
                .listRowBackground(Color.pixapCardBackground)

                // Bilingual Tag autocomplete suggestions for Must-Include (vertical rows, zero horizontal scroll)
                ForEach(mustIncludeSuggestions.prefix(5)) { item in
                    let distinctTr: String? = {
                        guard let tr = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                              !tr.isEmpty,
                              tr.caseInsensitiveCompare(item.rawName) != .orderedSame else { return nil }
                        return tr
                    }()
                    Button {
                        addMustIncludeKeyword(item.rawName)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle")
                                .font(.subheadline)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(distinctTr ?? item.rawName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if distinctTr != nil {
                                    Text(item.rawName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                }

                if !list.filter.mustIncludeKeywords.isEmpty {
                    PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(list.filter.mustIncludeKeywords, id: \.self) { kw in
                            removablePlainChip(kw, tint: Color.accentColor) {
                                draft?.filter.mustIncludeKeywords.removeAll { $0 == kw }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.pixapCardBackground)
                }

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_bookmarks", "收藏数"),
                    options: bookmarkThresholds,
                    selection: Binding(
                        get: { list.filter.minBookmarks },
                        set: { draft?.filter.minBookmarks = $0 }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_ai", "AI 作品"),
                    options: aiFilterOptions,
                    selection: Binding(
                        get: { list.filter.aiFilterType },
                        set: { draft?.filter.aiFilterType = $0 }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)

                MacCleanMenuPickerRow(
                    title: t("subscription_filter_date", "时间"),
                    options: dateRangeOptions,
                    selection: Binding(
                        get: { list.filter.dateRange },
                        set: { draft?.filter.dateRange = $0 }
                    )
                )
                .listRowBackground(Color.pixapCardBackground)
            } header: {
                Text(t("filter", "筛选"))
            }

            // Delete (only shown for persisted lists)
            if !isNewUnsavedList {
                Section {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            Spacer()
                            Text(t("subscription_delete_list", "删除清单"))
                            Spacer()
                        }
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .macSettingsDetailContainer()
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
    }

    private func tagMatchModeSwitcher(
        selection: SubscriptionTagMatchMode,
        onSelect: @escaping (SubscriptionTagMatchMode) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            tagMatchPill(
                title: t("subscription_tag_match_any", "满足任一"),
                isSelected: selection == .any
            ) {
                onSelect(.any)
            }
            tagMatchPill(
                title: t("subscription_tag_match_all", "满足全部"),
                isSelected: selection == .all
            ) {
                onSelect(.all)
            }
        }
        .padding(2)
        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
    }

    private func tagMatchPill(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(isSelected ? Color.accentColor : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func listTypeChoiceButton(
        title: String,
        symbol: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.footnote.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                isSelected ? Color.accentColor : Color(uiColor: .tertiarySystemFill),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func performanceFooter(for list: SubscriptionList) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(list.isOverSoftWarningLimit ? .orange : .secondary)
            Text(t("subscription_limit_soft_footer", "添加过多标签或作者可能会降低浏览体验"))
                .foregroundStyle(list.isOverSoftWarningLimit ? .orange : .secondary)
        }
    }

    private func removableTagChip(_ tag: SubscriptionTagItem, onRemove: @escaping () -> Void) -> some View {
        let label: String = {
            if let tr = tag.displayName, !tr.isEmpty, tr.caseInsensitiveCompare(tag.rawName) != .orderedSame {
                return "\(tr) · \(tag.rawName)"
            }
            return tag.rawName
        }()
        return HStack(spacing: 2) {
            Text("#\(label)")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .padding(.leading, 10)
                .padding(.vertical, 6)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("delete", "删除"))
        }
        .padding(.trailing, 2)
        .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
    }

    private func removablePlainChip(_ text: String, tint: Color, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 2) {
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .padding(.leading, 10)
                .padding(.vertical, 6)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(tint.opacity(0.65))
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("delete", "删除"))
        }
        .padding(.trailing, 2)
        .background(tint.opacity(0.10), in: Capsule())
    }

    // MARK: - Actions

    private func loadList() {
        if let pendingNewList {
            original = pendingNewList
            draft = pendingNewList
            loadFailed = false
            return
        }
        let all = (try? PixAPRuntime.shared.subscriptionListStore.lists(
            forAccountKey: accountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        if let found = all.first(where: { $0.id == listId }) {
            original = found
            draft = found
            loadFailed = false
        } else {
            loadFailed = true
        }
    }

    private func handleAttemptBack() {
        if hasUnsavedChanges {
            showUnsavedDialog = true
        } else {
            dismiss()
        }
    }

    private func saveAndDismiss() {
        guard !isDeleted, var pending = draft else { return }
        let trimmedName = pending.name.trimmingCharacters(in: .whitespacesAndNewlines)
        pending.name = trimmedName.isEmpty
            ? (original?.name ?? t("subscription_default_list_name", "默认清单"))
            : trimmedName
        let pendingBlocked = blockedInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pendingBlocked.isEmpty,
           !pending.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(pendingBlocked) == .orderedSame }) {
            pending.blockedKeywords.append(pendingBlocked)
        }
        let pendingMust = mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pendingMust.isEmpty,
           !pending.filter.mustIncludeKeywords.contains(where: { $0.caseInsensitiveCompare(pendingMust) == .orderedSame }) {
            pending.filter.mustIncludeKeywords.append(pendingMust)
        }

        // If a brand-new list has no sources yet and the user explicitly taps Save, tell them clearly instead of vanishing.
        if isNewUnsavedList && pending.isEmptySources {
            NativeHUD.showInfo(t("subscription_save_empty_hint", "请先添加至少一个标签或作者"))
            return
        }

        do {
            let saved: SubscriptionList
            if isNewUnsavedList {
                saved = try PixAPRuntime.shared.subscriptionListStore.insertNewList(
                    pending,
                    forAccountKey: accountKey,
                    defaultListName: t("subscription_default_list_name", "默认清单")
                )
            } else {
                saved = try PixAPRuntime.shared.subscriptionListStore.updateList(
                    pending,
                    forAccountKey: accountKey,
                    defaultListName: t("subscription_default_list_name", "默认清单")
                )
            }
            original = saved
            draft = saved
            blockedInput = ""
            blockedSuggestions = []
            mustIncludeInput = ""
            mustIncludeSuggestions = []
            enrichPlaceholderCreatorsIfNeeded(saved.creators)
            PixAPHaptics.notification(.success)
            dismiss()
        } catch let storeErr as SubscriptionListStoreError {
            NativeHUD.showError(storeErr.localizedMessage(language: language))
        } catch {
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func addBlockedKeyword(_ explicit: String? = nil) {
        let kw = (explicit ?? blockedInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        blockedInput = ""
        blockedSuggestions = []
        blockedAutocompleteTask?.cancel()
        if draft?.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(kw) == .orderedSame }) == false {
            draft?.blockedKeywords.append(kw)
        }
    }

    private func scheduleBlockedAutocomplete(for raw: String) {
        blockedAutocompleteTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            blockedSuggestions = []
            return
        }
        blockedAutocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await PixAPRuntime.shared.api.getSearchAutocomplete(word: q)) ?? []
            guard !Task.isCancelled else { return }
            let mapped = SubscriptionList.deduplicatedTags(
                tags.prefix(8).map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
            )
            await MainActor.run {
                guard !Task.isCancelled,
                      self.blockedInput.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                self.blockedSuggestions = mapped
            }
        }
    }

    private func addMustIncludeKeyword(_ explicit: String? = nil) {
        let kw = (explicit ?? mustIncludeInput).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !kw.isEmpty else { return }
        mustIncludeInput = ""
        mustIncludeSuggestions = []
        mustIncludeAutocompleteTask?.cancel()
        if draft?.filter.mustIncludeKeywords.contains(where: { $0.caseInsensitiveCompare(kw) == .orderedSame }) == false {
            draft?.filter.mustIncludeKeywords.append(kw)
        }
    }

    private func scheduleMustIncludeAutocomplete(for raw: String) {
        mustIncludeAutocompleteTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            mustIncludeSuggestions = []
            return
        }
        mustIncludeAutocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await PixAPRuntime.shared.api.getSearchAutocomplete(word: q)) ?? []
            guard !Task.isCancelled else { return }
            let mapped = SubscriptionList.deduplicatedTags(
                tags.prefix(8).map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
            )
            await MainActor.run {
                guard !Task.isCancelled,
                      self.mustIncludeInput.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                self.mustIncludeSuggestions = mapped
            }
        }
    }

    private func deleteCurrentList() {
        isDeleted = true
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
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func enrichPlaceholderCreatorsIfNeeded(_ creators: [SubscriptionCreatorItem]) {
        let placeholders = creators.filter { $0.avatarURL == nil && $0.name == "ID \($0.userId)" }
        guard !placeholders.isEmpty else { return }
        let targetListId = listId
        let acc = accountKey
        Task.detached(priority: .utility) {
            let rt = PixAPRuntime.shared
            for creator in placeholders {
                guard let detail = try? await rt.api.getUserDetail(userId: creator.userId) else { continue }
                let enriched = SubscriptionCreatorItem(
                    userId: detail.user.id,
                    name: detail.user.name,
                    avatarURL: detail.user.profileImageUrls.medium
                )
                _ = try? rt.subscriptionListStore.updateCreatorMetadataIfPresent(
                    enriched,
                    inListId: targetListId,
                    forAccountKey: acc
                )
            }
        }
    }
}
