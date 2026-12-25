import AppKit
import PixAPCore
import SwiftUI

// MARK: - Native macOS Subscription List Editor View

struct MacSubscriptionListEditorView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let listId: UUID
    var isModalSheet: Bool = false
    var onDeleted: (() -> Void)? = nil

    @State private var list: SubscriptionList?
    @State private var hasLoadedOnce = false
    @State private var nameDraft = ""
    @FocusState private var isNameFieldFocused: Bool
    @State private var newBlockedKeyword = ""
    @State private var newMustIncludeKeyword = ""
    @State private var showTagPicker = false
    @State private var showCreatorPicker = false
    @State private var showDeleteConfirm = false
    @State private var isDeleted = false
    @State private var nameSaveTask: Task<Void, Never>?

    private static let bookmarkThresholds = [0, 100, 500, 1000, 5000, 10000]

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        Group {
            if let list {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerSummaryCard(list)
                        performanceNoticeBanner(list)
                        tagsSection(list)
                        creatorsSection(list)
                        blockedKeywordsSection(list)
                        filterSettingsSection(list)
                        dangerSection(list)
                    }
                    .padding(20)
                    .frame(maxWidth: 740, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .navigationTitle(list.name)
                .sheet(isPresented: $showTagPicker) {
                    MacSubscriptionTagPickerSheet(
                        mode: list.mode,
                        currentListId: list.id,
                        initialTags: list.tags,
                        currentCreatorCount: list.creators.count,
                        onCommit: { updatedTags in
                            mutateList { $0.tags = updatedTags }
                        }
                    )
                    .environmentObject(appState)
                }
                .sheet(isPresented: $showCreatorPicker) {
                    MacSubscriptionCreatorPickerSheet(
                        initialCreators: list.creators,
                        currentTagCount: list.tags.count,
                        onCommit: { updatedCreators in
                            let newIDs = Set(updatedCreators.map(\.userId)).subtracting(list.creators.map(\.userId))
                            mutateList { $0.creators = updatedCreators }
                            let needEnrich = updatedCreators.filter {
                                newIDs.contains($0.userId) && ($0.avatarURL == nil || $0.name == "ID \($0.userId)")
                            }
                            enrichCreatorsIfNeeded(needEnrich)
                        }
                    )
                    .environmentObject(appState)
                }
                .alert(
                    t("subscription_delete_confirm_title", "删除订阅清单？"),
                    isPresented: $showDeleteConfirm
                ) {
                    Button(t("cancel", "取消"), role: .cancel) {}
                    Button(t("delete", "删除"), role: .destructive) {
                        deleteCurrentList()
                    }
                } message: {
                    Text(t("subscription_delete_confirm_message", "删除后无法撤销。如果所有清单都被删除，系统会自动重建一个空的默认清单。"))
                }
            } else if hasLoadedOnce {
                VStack(spacing: 10) {
                    Text("(・ω・)")
                        .font(.system(size: 30, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "该订阅清单不存在或已被删除"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { loadList() }
        .onDisappear {
            flushPendingNameSave()
        }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in
            if !isDeleted { loadList() }
        }
        .onChange(of: appState.sessionIdentity) { _, _ in
            nameSaveTask?.cancel()
            nameSaveTask = nil
            loadList(resetDraft: true)
        }
    }

    // MARK: - Sections

    private func headerSummaryCard(_ list: SubscriptionList) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                MacSubscriptionSquareCoverView(coverDisplay: list.coverDisplay, cornerRadius: 14)
                    .frame(width: 84, height: 84)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField(t("subscription_list_name_placeholder", "清单名称"), text: $nameDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)
                            .focused($isNameFieldFocused)
                            .onChange(of: nameDraft) { _, next in
                                scheduleNameSave(next)
                            }
                            .onSubmit { flushPendingNameSave() }

                        if isModalSheet {
                            Button(t("done", "完成")) {
                                flushPendingNameSave()
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }

                    // Top mode switcher: 插画模式 | 小说模式
                    HStack(spacing: 10) {
                        MacGlassSegmentedCapsule(
                            options: SubscriptionListMode.allCases,
                            selection: Binding(
                                get: { list.mode },
                                set: { newMode in
                                    guard newMode != list.mode else { return }
                                    mutateList { $0.mode = newMode }
                                }
                            ),
                            spacing: 4,
                            font: .subheadline,
                            horizontalPadding: 14,
                            verticalPadding: 5,
                            title: { mode in
                                mode == .illust
                                    ? t("subscription_mode_illust", "插画模式")
                                    : t("subscription_mode_novel", "小说模式")
                            }
                        )

                        Spacer()

                        Button {
                            togglePin(list)
                        } label: {
                            Label(
                                list.isPinnedToMacSidebar
                                    ? t("subscription_unpin_sidebar", "取消固定")
                                    : t("subscription_pin_sidebar", "固定到侧边栏"),
                                systemImage: list.isPinnedToMacSidebar ? "pin.slash" : "pin"
                            )
                            .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func performanceNoticeBanner(_ list: SubscriptionList) -> some View {
        let count = list.sourceCount
        let isHardFull = count >= SubscriptionListLimits.maxSourcesPerList
        let isSoftHigh = count > SubscriptionListLimits.softWarningSourceCount
        let tint: Color = isHardFull ? .red : (isSoftHigh ? .orange : .secondary)
        let message: String = {
            if isHardFull {
                return String(
                    format: t("subscription_hard_limit_reached_format", "已达到单清单 %d 个来源上限，请先移除部分条目。"),
                    SubscriptionListLimits.maxSourcesPerList
                )
            }
            if isSoftHigh {
                return String(
                    format: t("subscription_soft_limit_warning_format", "当前已添加 %d 个来源，继续增加会明显减慢刷新与混排速度（上限 %d）。"),
                    count,
                    SubscriptionListLimits.maxSourcesPerList
                )
            }
            return String(
                format: t("subscription_speed_hint_format", "提示：添加过多 Tag 或创作者会显著减慢加载速度（当前 %d / %d）。"),
                count,
                SubscriptionListLimits.maxSourcesPerList
            )
        }()

        return HStack(spacing: 8) {
            Image(systemName: isHardFull || isSoftHigh ? "exclamationmark.triangle.fill" : "info.circle")
                .foregroundStyle(tint)
            Text(message)
                .font(.caption)
                .foregroundStyle(isHardFull || isSoftHigh ? tint : .secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            (isHardFull || isSoftHigh ? tint.opacity(0.10) : cardSurface),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func tagsSection(_ list: SubscriptionList) -> some View {
        editorCard(
            title: "\(t("tags", "标签")) (\(list.tags.count))",
            trailing: {
                Button {
                    showTagPicker = true
                } label: {
                    Label(t("subscription_add_tag_action", "添加 Tag"), systemImage: "plus")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(list.sourceCount >= SubscriptionListLimits.maxSourcesPerList)
            }
        ) {
            if list.tags.isEmpty {
                Text(t("subscription_no_tags_hint", "尚未添加任何 Tag"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(list.tags) { tag in
                        HStack(spacing: 5) {
                            Text("#\(tag.rawName)")
                                .font(.caption.weight(.medium))
                            if let tr = tag.displayName, !tr.isEmpty {
                                Text(tr)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Button {
                                mutateList { $0.tags.removeAll { $0.id == tag.id } }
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
    }

    private func creatorsSection(_ list: SubscriptionList) -> some View {
        editorCard(
            title: "\(t("subscription_creators_label", "作者 / 创作者")) (\(list.creators.count))",
            trailing: {
                Button {
                    showCreatorPicker = true
                } label: {
                    Label(t("subscription_add_creator_action", "添加作者"), systemImage: "person.badge.plus")
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .disabled(list.sourceCount >= SubscriptionListLimits.maxSourcesPerList)
            }
        ) {
            if list.creators.isEmpty {
                Text(t("subscription_no_creators_hint", "尚未添加任何作者"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                                mutateList { $0.creators.removeAll { $0.userId == creator.userId } }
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
    }

    private func blockedKeywordsSection(_ list: SubscriptionList) -> some View {
        editorCard(
            title: t("subscription_blocked_keywords_title", "屏蔽词（过滤标题与 Tag）"),
            trailing: { EmptyView() }
        ) {
            HStack(spacing: 8) {
                TextField(t("subscription_blocked_keyword_placeholder", "输入屏蔽词后回车添加"), text: $newBlockedKeyword)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { appendBlockedKeyword() }
                Button(t("add", "添加")) { appendBlockedKeyword() }
                    .buttonStyle(.bordered)
                    .disabled(newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if !list.blockedKeywords.isEmpty {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(list.blockedKeywords, id: \.self) { kw in
                        HStack(spacing: 5) {
                            Text(kw).font(.caption.weight(.medium))
                            Button {
                                mutateList { $0.blockedKeywords.removeAll { $0 == kw } }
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
    }

    private func filterSettingsSection(_ list: SubscriptionList) -> some View {
        editorCard(
            title: t("subscription_filter_settings_title", "筛选设置"),
            trailing: {
                if !list.filter.isDefault {
                    Button(t("reset", "重置")) {
                        mutateList { $0.filter = SubscriptionFilterConfig() }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 12) {
                // Must-include keywords (intersection helper since sources are OR)
                VStack(alignment: .leading, spacing: 6) {
                    Text(t("subscription_must_include_title", "必须包含（标题或 Tag）"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField(t("subscription_must_include_placeholder", "输入必须包含的关键词（OR 源的交集筛选）"), text: $newMustIncludeKeyword)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { appendMustIncludeKeyword() }
                        Button(t("add", "添加")) { appendMustIncludeKeyword() }
                            .buttonStyle(.bordered)
                            .disabled(newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !list.filter.mustIncludeKeywords.isEmpty {
                        MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                            ForEach(list.filter.mustIncludeKeywords, id: \.self) { kw in
                                HStack(spacing: 5) {
                                    Text(kw).font(.caption.weight(.medium))
                                    Button {
                                        mutateList { $0.filter.mustIncludeKeywords.removeAll { $0 == kw } }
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

                Divider().opacity(0.4)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text(t("users_iri_tag_filter", "人气标签 (users入り)"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Picker(
                            "",
                            selection: Binding(
                                get: { Self.bookmarkThresholds.last(where: { $0 <= list.filter.minBookmarks }) ?? 0 },
                                set: { val in mutateList { $0.filter.minBookmarks = val } }
                            )
                        ) {
                            ForEach(Self.bookmarkThresholds, id: \.self) { val in
                                Text(val == 0 ? t("filter_unlimited", "不限") : "\(val) users入り").tag(val)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220, alignment: .leading)
                    }

                    GridRow {
                        Text(t("search_ai_filter", "AI 作品筛选"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Picker(
                            "",
                            selection: Binding(
                                get: { list.filter.aiFilterType },
                                set: { val in mutateList { $0.filter.aiFilterType = val } }
                            )
                        ) {
                            Text(t("search_ai_all", "全部（含AI）")).tag(0)
                            Text(t("search_ai_human_only", "只看手绘")).tag(1)
                            Text(t("search_ai_only", "只看AI")).tag(2)
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220, alignment: .leading)
                    }

                    GridRow {
                        Text(t("search_post_date_menu_title", "投稿时间"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Picker(
                            "",
                            selection: Binding(
                                get: { list.filter.dateRange },
                                set: { val in mutateList { $0.filter.dateRange = val } }
                            )
                        ) {
                            Text(t("search_date_any", "时间不限")).tag(SubscriptionDateRangePreset.all)
                            Text(t("search_date_24h", "24小时")).tag(SubscriptionDateRangePreset.withinDay)
                            Text(t("search_date_week", "1周内")).tag(SubscriptionDateRangePreset.withinWeek)
                            Text(t("search_date_month", "1个月内")).tag(SubscriptionDateRangePreset.withinMonth)
                            Text(t("search_date_6m", "半年内")).tag(SubscriptionDateRangePreset.withinHalfYear)
                            Text(t("search_date_year", "1年内")).tag(SubscriptionDateRangePreset.withinYear)
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220, alignment: .leading)
                    }

                    GridRow {
                        Text(t("search_target", "匹配范围"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Picker(
                            "",
                            selection: Binding(
                                get: { list.filter.searchTarget },
                                set: { val in mutateList { $0.filter.searchTarget = val } }
                            )
                        ) {
                            Text(t("partial_match_for_tags", "标签部分一致")).tag("partial_match_for_tags")
                            Text(t("exact_match_for_tags", "标签完全一致")).tag("exact_match_for_tags")
                            Text(t("title_and_caption", "标题与简介")).tag("title_and_caption")
                        }
                        .labelsHidden()
                        .frame(maxWidth: 220, alignment: .leading)
                    }
                }
            }
        }
    }

    private func dangerSection(_ list: SubscriptionList) -> some View {
        HStack {
            Spacer()
            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                Label(t("subscription_delete_list", "删除此清单"), systemImage: "trash")
            }
            .buttonStyle(.bordered)
        }
        .padding(.top, 4)
    }

    // MARK: - Helpers

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }

    private var subtleBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07)
    }

    private func editorCard<Trailing: View, Content: View>(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                trailing()
            }
            content()
        }
        .padding(16)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func loadList(resetDraft: Bool = false) {
        let rt = appState.runtime
        let all = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        hasLoadedOnce = true
        let previousList = list
        if let found = all.first(where: { $0.id == listId }) {
            list = found
            if previousList == nil || resetDraft || (!isNameFieldFocused && nameSaveTask == nil) {
                nameDraft = found.name
            }
        } else {
            list = nil
            if isModalSheet {
                dismiss()
            }
        }
    }

    private func mutateList(_ transform: (inout SubscriptionList) -> Void) {
        guard !isDeleted, var current = list else { return }
        transform(&current)
        let rt = appState.runtime
        do {
            let saved = try rt.subscriptionListStore.updateList(
                current,
                forAccountKey: rt.activeAccountKey,
                defaultListName: t("subscription_default_list_name", "默认清单")
            )
            list = saved
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func scheduleNameSave(_ draft: String) {
        nameSaveTask?.cancel()
        nameSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            commitNameDraft(draft)
            nameSaveTask = nil
        }
    }

    private func flushPendingNameSave() {
        nameSaveTask?.cancel()
        nameSaveTask = nil
        commitNameDraft(nameDraft)
    }

    private func commitNameDraft(_ raw: String) {
        guard !isDeleted, let current = list else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != current.name else { return }
        mutateList { $0.name = trimmed }
    }

    private func appendBlockedKeyword() {
        let trimmed = newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newBlockedKeyword = ""
        mutateList {
            if !$0.blockedKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                $0.blockedKeywords.append(trimmed)
            }
        }
    }

    private func appendMustIncludeKeyword() {
        let trimmed = newMustIncludeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        newMustIncludeKeyword = ""
        mutateList {
            if !$0.filter.mustIncludeKeywords.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                $0.filter.mustIncludeKeywords.append(trimmed)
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
            loadList()
            appState.showToast(
                target
                    ? t("subscription_pinned_toast", "已固定到侧边栏")
                    : t("subscription_unpinned_toast", "已从侧边栏取消固定")
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteCurrentList() {
        nameSaveTask?.cancel()
        nameSaveTask = nil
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

    /// Atomically enriches newly added numeric-ID creators without resurrecting deleted ones.
    private func enrichCreatorsIfNeeded(_ creators: [SubscriptionCreatorItem]) {
        guard !creators.isEmpty else { return }
        let rt = appState.runtime
        let accountKey = rt.activeAccountKey
        let targetListId = listId
        Task.detached(priority: .utility) {
            for creator in creators {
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
