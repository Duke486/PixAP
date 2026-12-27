import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS Subscription List Editor (Draft + Theme Save + Unsaved Guard + Bilingual Must-Include)

struct MacSubscriptionListEditorView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let listId: UUID
    /// Non-nil when creating an unsaved draft list (never written to SQLite until Save).
    var pendingNewList: SubscriptionList? = nil
    var isModalSheet: Bool = false
    var onDeleted: (() -> Void)? = nil

    @State private var original: SubscriptionList?
    @State private var draft: SubscriptionList?
    @State private var hasLoadedOnce = false
    @State private var newBlockedKeyword = ""
    @State private var blockedSuggestions: [SubscriptionTagItem] = []
    @State private var blockedAutocompleteTask: Task<Void, Never>?
    @State private var newMustIncludeKeyword = ""
    @State private var mustIncludeSuggestions: [SubscriptionTagItem] = []
    @State private var mustIncludeAutocompleteTask: Task<Void, Never>?
    @State private var creatorEnrichTask: Task<Void, Never>?
    @State private var showTagPicker = false
    @State private var showCreatorPicker = false
    @State private var showDeleteConfirm = false
    @State private var showUnsavedDialog = false
    @State private var isDeleted = false

    private static let bookmarkThresholds = [0, 100, 500, 1000, 5000, 10000]

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var isNewUnsavedList: Bool {
        pendingNewList != nil
    }

    private var hasPendingTypedKeywords: Bool {
        !newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var hasUnsavedChanges: Bool {
        guard let draft else { return false }
        // 用户决策：新建清单若清空所有标签与作者后直接返回，直接退出且不保存任何清单；
        // 若仍有内容，返回时询问「保存 / 放弃更改 / 取消」。
        if isNewUnsavedList {
            return !draft.isEmptySources || hasPendingTypedKeywords
        }
        guard let original else { return false }
        let normOrig = original.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normDraft = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return normOrig != normDraft
            || original.mode != draft.mode
            || original.tags != draft.tags
            || original.creators != draft.creators
            || original.blockedKeywords != draft.blockedKeywords
            || original.filter != draft.filter
            || hasPendingTypedKeywords
    }

    private var editorTitle: String {
        isNewUnsavedList
            ? t("subscription_menu_create_new", "新建订阅清单")
            : t("subscription_edit_title", "编辑清单")
    }

    var body: some View {
        Group {
            if isModalSheet {
                VStack(spacing: 0) {
                    modalHeaderBar
                    Divider()
                    editorContent
                }
                .overlay(alignment: .bottomTrailing) {
                    if let toast = appState.toast {
                        MacToastBannerView(item: toast)
                            .padding(16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .interactiveDismissDisabled(hasUnsavedChanges)
            } else {
                editorContent
                    .navigationTitle(editorTitle)
                    .navigationBarBackButtonHidden(hasUnsavedChanges)
                    .interactiveDismissDisabled(hasUnsavedChanges)
                    .toolbar {
                        if hasUnsavedChanges {
                            ToolbarItem(placement: .navigation) {
                                Button {
                                    handleAttemptBack()
                                } label: {
                                    Label(t("back", "返回"), systemImage: "chevron.left")
                                }
                                .accessibilityLabel(t("back", "返回"))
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
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                saveAndDismiss()
                            } label: {
                                Text(t("save", "保存"))
                                    .fontWeight(.semibold)
                            }
                            .buttonStyle(.glassProminent)
                            .tint(Color.accentColor)
                            .disabled(draft == nil)
                            .keyboardShortcut("s", modifiers: .command)
                        }
                    }
            }
        }
        .task(id: listId) {
            if !hasLoadedOnce {
                loadList()
            }
        }
        .onDisappear {
            blockedAutocompleteTask?.cancel()
            mustIncludeAutocompleteTask?.cancel()
            creatorEnrichTask?.cancel()
        }
        .onChange(of: newBlockedKeyword) { _, next in
            scheduleBlockedAutocomplete(for: next)
        }
        .onChange(of: newMustIncludeKeyword) { _, next in
            scheduleMustIncludeAutocomplete(for: next)
        }
        .onChange(of: appState.sessionIdentity) { _, _ in
            blockedAutocompleteTask?.cancel()
            mustIncludeAutocompleteTask?.cancel()
            creatorEnrichTask?.cancel()
            isDeleted = true
            dismiss()
        }
    }

    /// Explicit sheet header bar for macOS modal sheets (macOS `.sheet` has no window `NSToolbar`,
    /// so `.toolbar` navigation/primaryAction items do not render inside modal sheets).
    private var modalHeaderBar: some View {
        HStack(spacing: 10) {
            Text(editorTitle)
                .font(.headline)
            Spacer()
            Button(t("cancel", "取消")) {
                handleAttemptBack()
            }
            .buttonStyle(.glass)
            .keyboardShortcut(.cancelAction)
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

            // 用户决策：清单编辑页右上角保存按钮整个按主题色着色。
            Button {
                saveAndDismiss()
            } label: {
                Text(t("save", "保存"))
                    .fontWeight(.semibold)
            }
            .buttonStyle(.glassProminent)
            .tint(Color.accentColor)
            .disabled(draft == nil)
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var editorContent: some View {
        Group {
            if let list = draft {
                editorBody(list)
            } else if hasLoadedOnce {
                VStack(spacing: 10) {
                    Text("(・ω・)")
                        .font(.system(size: 28, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "未找到该订阅清单"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private func editorBody(_ list: SubscriptionList) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Combined List Name + List Type card
                editorCard(
                    title: t("subscription_list_name", "清单名称"),
                    trailing: {
                        if !isNewUnsavedList {
                            Button {
                                togglePin(list)
                            } label: {
                                Label(
                                    list.isPinnedToMacSidebar
                                        ? t("subscription_unpin_short", "取消固定")
                                        : t("subscription_pin_short", "固定"),
                                    systemImage: list.isPinnedToMacSidebar ? "pin.slash" : "pin"
                                )
                                .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    }
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField(
                            t("subscription_list_name_placeholder", "输入清单名称"),
                            text: Binding(
                                get: { draft?.name ?? "" },
                                set: { draft?.name = $0 }
                            )
                        )
                        .textFieldStyle(.roundedBorder)

                        Divider().opacity(0.4)

                        VStack(alignment: .leading, spacing: 7) {
                            Text(t("subscription_list_type", "清单类型"))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            HStack(spacing: 10) {
                                macListTypeChoiceButton(
                                    title: t("tab_illust", "插画"),
                                    symbol: "photo",
                                    isSelected: list.mode == .illust
                                ) {
                                    draft?.mode = .illust
                                }
                                macListTypeChoiceButton(
                                    title: t("home_tab_novel", "小说"),
                                    symbol: "book.closed",
                                    isSelected: list.mode == .novel
                                ) {
                                    draft?.mode = .novel
                                }
                            }
                        }
                    }
                }

                // Tags
                editorCard(
                    title: t("tags", "标签"),
                    count: list.tags.isEmpty ? nil : list.tags.count,
                    headerAccessory: {
                        macTagMatchModeSwitcher(selection: list.filter.tagMatchMode) { next in
                            draft?.filter.tagMatchMode = next
                        }
                    },
                    trailing: {
                        Button { showTagPicker = true } label: {
                            Label(t("add", "添加"), systemImage: "plus")
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                ) {
                    if list.tags.isEmpty {
                        Text(t("subscription_section_empty", "空"))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                            ForEach(list.tags) { tag in
                                let label: String = {
                                    if let tr = tag.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !tr.isEmpty,
                                       tr.caseInsensitiveCompare(tag.rawName) != .orderedSame {
                                        return "\(tr) · \(tag.rawName)"
                                    }
                                    return tag.rawName
                                }()
                                HStack(spacing: 5) {
                                    Text("#\(label)")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                    Button {
                                        draft?.tags.removeAll { $0.id == tag.id }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), in: Capsule())
                            }
                        }
                    }
                }

                // Creators
                VStack(alignment: .leading, spacing: 6) {
                    editorCard(
                        title: t("subscription_creators_label", "作者"),
                        count: list.creators.isEmpty ? nil : list.creators.count,
                        trailing: {
                            Button { showCreatorPicker = true } label: {
                                Label(t("add", "添加"), systemImage: "plus")
                            }
                            .buttonStyle(.glass)
                            .controlSize(.small)
                        }
                    ) {
                        if list.creators.isEmpty {
                            Text(t("subscription_section_empty", "空"))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        } else {
                            MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                                ForEach(list.creators) { creator in
                                    HStack(spacing: 6) {
                                        if let avatar = creator.avatarURL, !avatar.isEmpty {
                                            MacAsyncImageView(urlString: avatar, maxPixelSize: 80, contentMode: .fill)
                                                .frame(width: 20, height: 20)
                                                .clipShape(Circle())
                                        } else {
                                            Image(systemName: "person.circle.fill")
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(creator.name)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Button {
                                            draft?.creators.removeAll { $0.userId == creator.userId }
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), in: Capsule())
                                }
                            }
                        }
                    }

                    performanceFooter(list)
                        .padding(.horizontal, 4)
                }

                // Blocked Keywords
                editorCard(title: t("subscription_blocked_section", "屏蔽词"), trailing: { EmptyView() }) {
                    HStack(spacing: 8) {
                        TextField(t("subscription_blocked_placeholder", "屏蔽标题或标签"), text: $newBlockedKeyword)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { appendBlockedKeyword() }
                        Button(t("add", "添加")) { appendBlockedKeyword() }
                            .buttonStyle(.bordered)
                            .disabled(newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if !blockedSuggestions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(blockedSuggestions) { item in
                                    let distinctTr: String? = {
                                        guard let tr = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                              !tr.isEmpty,
                                              tr.caseInsensitiveCompare(item.rawName) != .orderedSame else { return nil }
                                        return tr
                                    }()
                                    Button {
                                        appendBlockedKeyword(item.rawName)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "plus")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.red)
                                            Text(distinctTr ?? item.rawName)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.primary)
                                            if distinctTr != nil {
                                                Text(item.rawName)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    if !list.blockedKeywords.isEmpty {
                        MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                            ForEach(list.blockedKeywords, id: \.self) { kw in
                                HStack(spacing: 5) {
                                    Text(kw).font(.caption.weight(.medium))
                                    Button {
                                        draft?.blockedKeywords.removeAll { $0 == kw }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .foregroundStyle(.red)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.red.opacity(0.10), in: Capsule())
                            }
                        }
                        .padding(.top, 4)
                    }
                }

                // Filters (Clean separated rows + bilingual Tag suggestions for Must-Include; no Match Scope)
                editorCard(
                    title: t("filter", "筛选"),
                    trailing: {
                        if !list.filter.isDefault {
                            Button(t("reset", "重置")) {
                                draft?.filter = SubscriptionFilterConfig()
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField(t("subscription_must_include_placeholder", "必须包含的关键词"), text: $newMustIncludeKeyword)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit { appendMustIncludeKeyword() }
                                Button(t("add", "添加")) { appendMustIncludeKeyword() }
                                    .buttonStyle(.bordered)
                                    .disabled(newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }

                            if !mustIncludeSuggestions.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(mustIncludeSuggestions) { item in
                                            let distinctTr: String? = {
                                                guard let tr = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
                                                      !tr.isEmpty,
                                                      tr.caseInsensitiveCompare(item.rawName) != .orderedSame else { return nil }
                                                return tr
                                            }()
                                            Button {
                                                appendMustIncludeKeyword(item.rawName)
                                            } label: {
                                                HStack(spacing: 4) {
                                                    Image(systemName: "plus")
                                                        .font(.system(size: 9, weight: .bold))
                                                        .foregroundStyle(Color.accentColor)
                                                    Text(distinctTr ?? item.rawName)
                                                        .font(.caption.weight(.medium))
                                                        .foregroundStyle(.primary)
                                                    if distinctTr != nil {
                                                        Text(item.rawName)
                                                            .font(.caption2)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 4)
                                                .background(Color.primary.opacity(0.06), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if !list.filter.mustIncludeKeywords.isEmpty {
                                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                                    ForEach(list.filter.mustIncludeKeywords, id: \.self) { kw in
                                        HStack(spacing: 5) {
                                            Text(kw).font(.caption.weight(.medium))
                                            Button {
                                                draft?.filter.mustIncludeKeywords.removeAll { $0 == kw }
                                            } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                    }
                                }
                            }
                        }

                        Divider().opacity(0.5)

                        filterMenuRow(title: t("subscription_filter_bookmarks", "收藏数")) {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { Self.bookmarkThresholds.last(where: { $0 <= list.filter.minBookmarks }) ?? 0 },
                                    set: { draft?.filter.minBookmarks = $0 }
                                )
                            ) {
                                ForEach(Self.bookmarkThresholds, id: \.self) { val in
                                    Text(val == 0 ? t("subscription_filter_any", "不限") : "\(val)+").tag(val)
                                }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 180, alignment: .trailing)
                        }

                        Divider().opacity(0.5)

                        filterMenuRow(title: t("subscription_filter_ai", "AI 作品")) {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { list.filter.aiFilterType },
                                    set: { draft?.filter.aiFilterType = $0 }
                                )
                            ) {
                                Text(t("subscription_filter_any", "不限")).tag(0)
                                Text(t("subscription_ai_hide", "隐藏 AI")).tag(1)
                                Text(t("subscription_ai_only", "仅看 AI")).tag(2)
                            }
                            .labelsHidden()
                            .frame(maxWidth: 180, alignment: .trailing)
                        }

                        Divider().opacity(0.5)

                        filterMenuRow(title: t("subscription_filter_date", "时间")) {
                            Picker(
                                "",
                                selection: Binding(
                                    get: { list.filter.dateRange },
                                    set: { draft?.filter.dateRange = $0 }
                                )
                            ) {
                                Text(t("subscription_filter_any", "不限")).tag(SubscriptionDateRangePreset.all)
                                Text(t("search_date_day", "一天内")).tag(SubscriptionDateRangePreset.withinDay)
                                Text(t("search_date_week", "一周内")).tag(SubscriptionDateRangePreset.withinWeek)
                                Text(t("search_date_month", "一个月内")).tag(SubscriptionDateRangePreset.withinMonth)
                                Text(t("search_date_half_year", "半年内")).tag(SubscriptionDateRangePreset.withinHalfYear)
                                Text(t("search_date_year", "一年内")).tag(SubscriptionDateRangePreset.withinYear)
                            }
                            .labelsHidden()
                            .frame(maxWidth: 180, alignment: .trailing)
                        }
                    }
                }

                // Delete (only for persisted lists)
                if !isNewUnsavedList {
                    HStack {
                        Spacer()
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text(t("subscription_delete_list", "删除清单"))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .sheet(isPresented: $showTagPicker) {
            MacSubscriptionTagPickerSheet(
                mode: list.mode,
                currentListId: list.id,
                initialTags: list.tags,
                currentCreatorCount: list.creators.count,
                onCommit: { updatedTags in
                    draft?.tags = updatedTags
                }
            )
            .environmentObject(appState)
        }
        .sheet(isPresented: $showCreatorPicker) {
            MacSubscriptionCreatorPickerSheet(
                initialCreators: list.creators,
                currentTagCount: list.tags.count,
                onCommit: { updatedCreators in
                    draft?.creators = updatedCreators
                    enrichDraftCreatorsIfNeeded(updatedCreators)
                }
            )
            .environmentObject(appState)
        }
        .alert(
            t("subscription_delete_confirm_title", "删除清单"),
            isPresented: $showDeleteConfirm
        ) {
            Button(t("cancel", "取消"), role: .cancel) {}
            Button(t("delete", "删除"), role: .destructive) {
                deleteCurrentList()
            }
        } message: {
            Text(t("subscription_delete_confirm_message", "确定删除这个清单吗？"))
        }
    }

    // MARK: - Helpers

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }

    private var subtleBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }

    private func filterMenuRow<Control: View>(title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title)
                .font(.subheadline)
            Spacer()
            control()
        }
    }

    private func macListTypeChoiceButton(
        title: String,
        symbol: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(
                isSelected
                    ? Color.accentColor
                    : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func performanceFooter(_ list: SubscriptionList) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
                .foregroundStyle(list.isOverSoftWarningLimit ? .orange : .secondary)
            Text(t("subscription_limit_soft_footer", "添加过多标签或作者可能会降低浏览体验"))
                .font(.caption)
                .foregroundStyle(list.isOverSoftWarningLimit ? .orange : .secondary)
        }
    }

    private func macTagMatchModeSwitcher(
        selection: SubscriptionTagMatchMode,
        onSelect: @escaping (SubscriptionTagMatchMode) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            macTagMatchPill(
                title: t("subscription_tag_match_any", "满足任一"),
                isSelected: selection == .any
            ) {
                onSelect(.any)
            }
            macTagMatchPill(
                title: t("subscription_tag_match_all", "满足全部"),
                isSelected: selection == .all
            ) {
                onSelect(.all)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), in: Capsule())
    }

    private func macTagMatchPill(
        title: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isSelected ? Color.accentColor : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func editorCard<HeaderAccessory: View, Trailing: View, Content: View>(
        title: String,
        count: Int? = nil,
        @ViewBuilder headerAccessory: () -> HeaderAccessory,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                headerAccessory()
                if let count {
                    Text("\(count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                trailing()
            }
            content()
        }
        .padding(14)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func editorCard<Trailing: View, Content: View>(
        title: String,
        count: Int? = nil,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        editorCard(title: title, count: count, headerAccessory: { EmptyView() }, trailing: trailing, content: content)
    }

    private func loadList() {
        if let pendingNewList {
            hasLoadedOnce = true
            original = pendingNewList
            draft = pendingNewList
            return
        }
        let rt = appState.runtime
        let all = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        hasLoadedOnce = true
        if let found = all.first(where: { $0.id == listId }) {
            original = found
            draft = found
        } else {
            original = nil
            draft = nil
            if isModalSheet {
                dismiss()
            }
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
        let trimmed = pending.name.trimmingCharacters(in: .whitespacesAndNewlines)
        pending.name = trimmed.isEmpty
            ? (original?.name ?? t("subscription_default_list_name", "默认清单"))
            : trimmed
        let pb = newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pb.isEmpty,
           !pending.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(pb) == .orderedSame }) {
            pending.blockedKeywords.append(pb)
        }
        let pm = newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !pm.isEmpty,
           !pending.filter.mustIncludeKeywords.contains(where: { $0.caseInsensitiveCompare(pm) == .orderedSame }) {
            pending.filter.mustIncludeKeywords.append(pm)
        }

        if isNewUnsavedList && pending.isEmptySources {
            appState.showToast(t("subscription_save_empty_hint", "请先添加至少一个标签或作者"), isError: false)
            return
        }

        let rt = appState.runtime
        do {
            let saved: SubscriptionList
            if isNewUnsavedList {
                saved = try rt.subscriptionListStore.insertNewList(
                    pending,
                    forAccountKey: rt.activeAccountKey,
                    defaultListName: t("subscription_default_list_name", "默认清单")
                )
            } else {
                saved = try rt.subscriptionListStore.updateList(
                    pending,
                    forAccountKey: rt.activeAccountKey,
                    defaultListName: t("subscription_default_list_name", "默认清单")
                )
            }
            original = saved
            draft = saved
            newBlockedKeyword = ""
            blockedSuggestions = []
            newMustIncludeKeyword = ""
            mustIncludeSuggestions = []
            enrichCreatorsIfNeeded(saved.creators)
            dismiss()
        } catch let storeErr as SubscriptionListStoreError {
            appState.showToast(storeErr.localizedMessage(language: lang), isError: true)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func appendBlockedKeyword(_ explicit: String? = nil) {
        let trimmed = (explicit ?? newBlockedKeyword).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newBlockedKeyword = ""
        blockedSuggestions = []
        blockedAutocompleteTask?.cancel()
        if draft?.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) == false {
            draft?.blockedKeywords.append(trimmed)
        }
    }

    private func scheduleBlockedAutocomplete(for raw: String) {
        blockedAutocompleteTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            blockedSuggestions = []
            return
        }
        let api = appState.runtime.api
        blockedAutocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await api.getSearchAutocomplete(word: q)) ?? []
            guard !Task.isCancelled else { return }
            let mapped = SubscriptionList.deduplicatedTags(
                tags.prefix(8).map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
            )
            await MainActor.run {
                guard !Task.isCancelled,
                      self.newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                self.blockedSuggestions = mapped
            }
        }
    }

    private func appendMustIncludeKeyword(_ explicit: String? = nil) {
        let trimmed = (explicit ?? newMustIncludeKeyword).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newMustIncludeKeyword = ""
        mustIncludeSuggestions = []
        mustIncludeAutocompleteTask?.cancel()
        if draft?.filter.mustIncludeKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) == false {
            draft?.filter.mustIncludeKeywords.append(trimmed)
        }
    }

    private func scheduleMustIncludeAutocomplete(for raw: String) {
        mustIncludeAutocompleteTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            mustIncludeSuggestions = []
            return
        }
        let api = appState.runtime.api
        mustIncludeAutocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await api.getSearchAutocomplete(word: q)) ?? []
            guard !Task.isCancelled else { return }
            let mapped = SubscriptionList.deduplicatedTags(
                tags.prefix(8).map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
            )
            await MainActor.run {
                guard !Task.isCancelled,
                      self.newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines) == q else { return }
                self.mustIncludeSuggestions = mapped
            }
        }
    }

    private func togglePin(_ current: SubscriptionList) {
        let rt = appState.runtime
        let target = !current.isPinnedToMacSidebar
        do {
            _ = try rt.subscriptionListStore.setPinnedToMacSidebar(
                target,
                listId: current.id,
                forAccountKey: rt.activeAccountKey
            )
            draft?.isPinnedToMacSidebar = target
            original?.isPinnedToMacSidebar = target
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

    private func deleteCurrentList() {
        isDeleted = true
        let rt = appState.runtime
        do {
            try rt.subscriptionListStore.deleteLists(
                ids: [listId],
                forAccountKey: rt.activeAccountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            onDeleted?()
            dismiss()
        } catch {
            isDeleted = false
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func enrichDraftCreatorsIfNeeded(_ creators: [SubscriptionCreatorItem]) {
        let placeholders = creators.filter { $0.avatarURL == nil && $0.name == "ID \($0.userId)" }
        guard !placeholders.isEmpty else { return }
        creatorEnrichTask?.cancel()
        let api = appState.runtime.api
        creatorEnrichTask = Task {
            for creator in placeholders {
                guard !Task.isCancelled else { return }
                guard let detail = try? await api.getUserDetail(userId: creator.userId) else { continue }
                guard !Task.isCancelled else { return }
                let enriched = SubscriptionCreatorItem(
                    userId: detail.user.id,
                    name: detail.user.name,
                    avatarURL: detail.user.profileImageUrls.medium
                )
                await MainActor.run {
                    guard !Task.isCancelled,
                          let idx = draft?.creators.firstIndex(where: { $0.userId == enriched.userId }) else { return }
                    draft?.creators[idx] = enriched
                }
            }
        }
    }

    private func enrichCreatorsIfNeeded(_ creators: [SubscriptionCreatorItem]) {
        let placeholders = creators.filter { $0.avatarURL == nil && $0.name == "ID \($0.userId)" }
        guard !placeholders.isEmpty else { return }
        let rt = appState.runtime
        let accountKey = rt.activeAccountKey
        let targetListId = listId
        Task.detached(priority: .utility) {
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
                    forAccountKey: accountKey
                )
            }
        }
    }
}
