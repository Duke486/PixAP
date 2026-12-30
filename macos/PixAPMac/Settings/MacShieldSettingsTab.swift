import AppKit
import LocalAuthentication
import PixAPCore
import SwiftUI

// MARK: - Content Filter & Shield Settings Tab

struct MacShieldSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    @ObservedObject private var filterStats = SmartFilterStatsStore.shared

    @State private var localRevision = 0
    @State private var showAddTagSheet = false
    @State private var newTagInput = ""
    @State private var showAddNovelKeywordSheet = false
    @State private var newNovelKeywordInput = ""
    @State private var isSyncingOfficial = false
    @State private var editingCommentRule: MacCommentKeywordRuleDraft?
    @State private var commentRuleErrorMessage: String?
    @State private var showFilteredRecordsSheet = false
    @State private var showClearSmartFilterConfirm = false

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var muteStore: MuteStore { appState.runtime.muteStore }
    private var language: AppLanguage { settings.language }

    // 用户决策：内容过滤仅保留正常显示、星尘模糊、替换隐藏图与完全屏蔽四档。
    private static let orderedRules: [ContentFilterRule] = [.show, .mask, .replace, .hide]

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private func bump() {
        localRevision &+= 1
    }

    private func ruleLabel(_ rule: ContentFilterRule) -> String {
        switch rule {
        case .show: return t("content_filter_rule_show", "正常显示")
        case .mask: return t("content_filter_rule_mask", "星尘模糊")
        case .replace: return t("content_filter_rule_replace", "替换隐藏图")
        case .hide: return t("content_filter_rule_hide", "完全屏蔽")
        }
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = localRevision

        let sortedTags = muteStore.banTags
            .compactMap { tag in tag.id.map { (id: $0, record: tag) } }
            .sorted { $0.record.name.localizedCaseInsensitiveCompare($1.record.name) == .orderedAscending }
        let sortedNovelKeywords = muteStore.listNovelMutedKeywords()
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let banUsers = muteStore.banUsers
            .compactMap { user in user.id.map { (id: $0, record: user) } }
        let banIllusts = muteStore.banIllusts
            .compactMap { work in work.id.map { (id: $0, record: work) } }
        let commentBlockedUsers = muteStore.commentBlockedUsers
            .compactMap { user in user.id.map { (id: $0, record: user) } }
        let commentKeywordRules = muteStore.commentKeywordRules
            .compactMap { rule in rule.id.map { (id: $0, record: rule) } }
        let legacyBanComments = muteStore.banComments
            .compactMap { comment in comment.id.map { (id: $0, record: comment) } }

        Form {
            contentFilterSection
            smartFilterSection
            officialSyncSection
            mutedTagsSection(sortedTags)
            mutedNovelKeywordsSection(sortedNovelKeywords)
            mutedUsersSection(banUsers)
            mutedWorksSection(banIllusts)
            commentBlockedUsersSection(commentBlockedUsers)
            commentKeywordRulesSection(commentKeywordRules)
            if !legacyBanComments.isEmpty {
                legacyBlockedCommentsSection(legacyBanComments)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            bump()
        }
        .onChange(of: appState.appLockManager.isHistoryStatsUnlocked) { _, unlocked in
            if !unlocked {
                showFilteredRecordsSheet = false
            }
        }
        .sheet(isPresented: $showAddTagSheet) {
            addMutedItemSheet(
                title: t("input", "添加屏蔽标签"),
                hint: t("regex_hint", "支持正则，如 r'关键词'"),
                placeholder: t("input_regexp_hint", "输入标签或 r'正则'"),
                text: $newTagInput
            ) { value in
                addBanTag(value)
            }
        }
        .sheet(isPresented: $showAddNovelKeywordSheet) {
            addMutedItemSheet(
                title: t("add_novel_muted_keyword", "添加小说屏蔽词"),
                hint: t("novel_muted_keyword_placeholder", "输入标题、系列名或简介关键词"),
                placeholder: t("novel_muted_keyword_placeholder", "输入关键词"),
                text: $newNovelKeywordInput
            ) { value in
                addNovelKeyword(value)
            }
        }
        .sheet(item: $editingCommentRule) { draft in
            MacCommentKeywordRuleEditor(
                draft: draft,
                language: language,
                onSave: { saved in saveCommentKeywordRule(saved) },
                onDelete: draft.ruleId.map { ruleId in { deleteCommentKeywordRule(id: ruleId) } }
            )
        }
        .sheet(isPresented: $showFilteredRecordsSheet) {
            MacSmartFilteredRecordsSheet(language: language)
                .environmentObject(appState)
        }
        .alert(
            t("smart_filter_clear_cache_and_records", "清空过滤缓存与记录"),
            isPresented: $showClearSmartFilterConfirm
        ) {
            Button(t("clear", "清空"), role: .destructive) {
                clearSmartFilterCacheAndRecords()
            }
            Button(t("cancel", "取消"), role: .cancel) {}
        }
        .alert(
            t("comment_rule_invalid_title", "规则无效"),
            isPresented: Binding(
                get: { commentRuleErrorMessage != nil },
                set: { if !$0 { commentRuleErrorMessage = nil } }
            )
        ) {
            Button(t("ok", "确定"), role: .cancel) {}
        } message: {
            Text(commentRuleErrorMessage ?? "")
        }
    }

    // MARK: - 4-Dimension Content Filter

    private var contentFilterSection: some View {
        Section(t("content_filter_section", "内容分级与过滤")) {
            rulePicker(
                title: t("filter_dimension_r18", "R-18"),
                selection: Binding(
                    get: { settings.r18FilterRule },
                    set: { settings.r18FilterRule = $0; bump() }
                )
            )
            rulePicker(
                title: t("filter_dimension_r18g", "R-18G"),
                selection: Binding(
                    get: { settings.r18gFilterRule },
                    set: { settings.r18gFilterRule = $0; bump() }
                )
            )
            rulePicker(
                title: t("filter_dimension_spoiler", "剧透"),
                selection: Binding(
                    get: { settings.spoilerFilterRule },
                    set: { settings.spoilerFilterRule = $0; bump() }
                )
            )
            rulePicker(
                title: t("filter_dimension_ai", "AI 生成作品"),
                selection: Binding(
                    get: { settings.aiFilterRule },
                    set: { settings.aiFilterRule = $0; bump() }
                )
            )

            // 用户决策：内容分级与过滤提供「过滤历史记录」开关（默认关闭），开启后对历史记录应用上述规则。
            Toggle(
                t("filter_history_title", "过滤历史记录"),
                isOn: Binding(
                    get: { settings.filterHistoryEnabled },
                    set: { settings.filterHistoryEnabled = $0; bump() }
                )
            )
        }
    }

    private func rulePicker(title: String, selection: Binding<ContentFilterRule>) -> some View {
        Picker(title, selection: selection) {
            ForEach(Self.orderedRules, id: \.self) { rule in
                Text(ruleLabel(rule)).tag(rule)
            }
        }
    }

    // MARK: - Smart Content Filtering

    private var smartFilterSection: some View {
        let transSnapshot = translationSettings.snapshot
        let isAIFilterAvailable = settings.isAIFilterEngineAvailable(translationSnapshot: transSnapshot)
        return Section(t("smart_content_filter_section", "智能过滤")) {
            Toggle(
                isOn: Binding(
                    get: { settings.filterJunkContentEnabled },
                    set: {
                        settings.filterJunkContentEnabled = $0
                        bump()
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("filter_junk_content_title", "过滤垃圾内容"))
                    Text(t("filter_junk_content_subtitle", "隐藏广告、引流、滥发信息等，小概率误伤。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(
                t("filter_offensive_content_title", "过滤攻击内容"),
                isOn: Binding(
                    get: { settings.filterOffensiveContentEnabled },
                    set: {
                        settings.filterOffensiveContentEnabled = $0
                        bump()
                    }
                )
            )

            Toggle(
                isOn: Binding(
                    get: { settings.aiFilterEngineEnabled },
                    set: {
                        guard isAIFilterAvailable else { return }
                        settings.aiFilterEngineEnabled = $0
                        bump()
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("ai_filter_engine_title", "使用 AI 过滤引擎"))
                    Text(t("ai_filter_engine_subtitle", "需开启 AI 翻译，消耗 Token"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!isAIFilterAvailable)
            .opacity(isAIFilterAvailable ? 1.0 : 0.45)

            if settings.filterJunkContentEnabled || settings.filterOffensiveContentEnabled {
                Button {
                    showFilteredRecordsSheet = true
                } label: {
                    HStack(spacing: 8) {
                        macSmartFilterStatsStrip(filterStats.snapshot)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Button(role: .destructive) {
                showClearSmartFilterConfirm = true
            } label: {
                Text(t("smart_filter_clear_cache_and_records", "清空过滤缓存与记录"))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func clearSmartFilterCacheAndRecords() {
        Task {
            await AIContentFilterEngine.shared.clearCache()
            do {
                try await SmartFilterStatsStore.shared.resetAndVerify()
                NotificationCenter.default.postOnMain(name: .pixapMuteDidChange)
                await MainActor.run {
                    appState.showToast(t("smart_filter_clear_done", "已清空过滤缓存与记录"))
                }
            } catch {
                await MainActor.run {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func macSmartFilterStatsStrip(_ snap: SmartFilterStatsStore.Snapshot) -> some View {
        HStack(spacing: 0) {
            macStatCell(
                label: t("smart_filter_stat_junk", "垃圾"),
                value: SmartFilterStatsStore.formatCompact(snap.junkBlocked)
            )
            Divider().frame(height: 22)
            macStatCell(
                label: t("smart_filter_stat_offensive", "攻击"),
                value: SmartFilterStatsStore.formatCompact(snap.offensiveBlocked)
            )
            Divider().frame(height: 22)
            macStatCell(
                label: t("smart_filter_stat_reviewed", "总审查"),
                value: SmartFilterStatsStore.formatCompact(snap.totalReviewed)
            )
            Divider().frame(height: 22)
            macStatCell(
                label: t("smart_filter_stat_tokens", "Token"),
                value: SmartFilterStatsStore.formatCompact(snap.tokensUsed)
            )
        }
        .padding(.vertical, 4)
    }

    private func macStatCell(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Official Sync

    private var officialSyncSection: some View {
        Section(t("pixiv_account_shield_section", "Pixiv 官方屏蔽同步")) {
            HStack {
                Text(t("sync_official_mute_list", "同步 Pixiv 官方屏蔽列表"))
                Spacer()
                if isSyncingOfficial {
                    ProgressView().controlSize(.small)
                }
                Button(t("sync_now", "立即同步")) {
                    syncOfficialMuteList()
                }
                .controlSize(.small)
                .disabled(isSyncingOfficial || appState.isDemoMode)
            }
        }
    }

    // MARK: - Muted Tags

    private func mutedTagsSection(_ items: [(id: Int, record: BanTagRecord)]) -> some View {
        Section {
            if items.isEmpty {
                Text(t("empty_state_meow", "这里什么也没有喵"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.id) { item in
                    HStack {
                        Text(item.record.name)
                            .textSelection(.enabled)
                        Spacer()
                        Button(role: .destructive) {
                            removeBanTag(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help(t("delete", "删除"))
                    }
                    .contextMenu {
                        Button(t("copy", "复制")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(item.record.name, forType: .string)
                            appState.showToast(t("copied_to_clipboard", "已复制到剪贴板"))
                        }
                        Button(t("delete", "删除"), role: .destructive) {
                            removeBanTag(id: item.id)
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text(t("muted_tags_section", language.pick(en: "Muted Tags", zhCN: "已屏蔽标签", zhTW: "已封鎖標籤", ja: "ミュート中のタグ", ko: "차단된 태그")))
                Spacer()
                Button {
                    newTagInput = ""
                    showAddTagSheet = true
                } label: {
                    Label(t("add", "添加"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Muted Novel Keywords

    private func mutedNovelKeywordsSection(_ keywords: [String]) -> some View {
        Section {
            if keywords.isEmpty {
                Text(t("empty_state_meow", "这里什么也没有喵"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(keywords, id: \.self) { keyword in
                    HStack {
                        Text(keyword)
                            .textSelection(.enabled)
                        Spacer()
                        Button(role: .destructive) {
                            muteStore.removeNovelMutedKeyword(keyword)
                            bump()
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help(t("delete", "删除"))
                    }
                }
            }
        } header: {
            HStack {
                Text(t("novel_muted_keywords_section", "屏蔽小说关键词"))
                Spacer()
                Button {
                    newNovelKeywordInput = ""
                    showAddNovelKeywordSheet = true
                } label: {
                    Label(t("add", "添加"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Muted Users

    private func mutedUsersSection(_ users: [(id: Int, record: BanUserRecord)]) -> some View {
        Section(t("muted_users_section", language.pick(en: "Muted Artists", zhCN: "已屏蔽画师", zhTW: "已封鎖畫師", ja: "ミュート中のユーザー", ko: "차단된 작가"))) {
            if users.isEmpty {
                Text(t("empty_state_meow", "这里什么也没有喵"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(users, id: \.id) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.record.name.isEmpty ? item.record.userId : item.record.name)
                            if !item.record.name.isEmpty && !item.record.userId.isEmpty {
                                Text("ID: \(item.record.userId)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            removeBanUser(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help(t("delete", "删除"))
                    }
                }
            }
        }
    }

    // MARK: - Muted Works

    private func mutedWorksSection(_ works: [(id: Int, record: BanIllustRecord)]) -> some View {
        Section(t("muted_works_section", language.pick(en: "Muted Works", zhCN: "已屏蔽作品", zhTW: "已封鎖作品", ja: "ミュート中の作品", ko: "차단된 작품"))) {
            if works.isEmpty {
                Text(t("empty_state_meow", "这里什么也没有喵"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(works, id: \.id) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.record.name.isEmpty ? item.record.illustId : item.record.name)
                                .lineLimit(1)
                            if !item.record.name.isEmpty && !item.record.illustId.isEmpty {
                                Text("ID: \(item.record.illustId)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        Spacer()
                        Button(role: .destructive) {
                            removeBanIllust(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help(t("delete", "删除"))
                    }
                }
            }
        }
    }

    // MARK: - Comment Blocking

    private func commentBlockedUsersSection(_ users: [(id: Int, record: CommentBlockedUserRecord)]) -> some View {
        Section {
            if users.isEmpty {
                Text(t("comment_blocked_users_empty", "暂无被屏蔽的评论用户"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(users, id: \.id) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.record.name.isEmpty ? item.record.userId : item.record.name)
                            Text("ID: \(item.record.userId)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer()
                        Button(role: .destructive) {
                            removeCommentBlockedUser(id: item.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help(t("unblock", "取消屏蔽"))
                    }
                }
            }
        } header: {
            Text(t("comment_blocking_section", "评论屏蔽"))
        } footer: {
            Text(t(
                "comment_blocking_footer",
                "被屏蔽用户的评论、以及命中关键词或正则的评论将整条隐藏。在任意评论上也可直接屏蔽其作者或添加关键词；屏蔽评论者不会隐藏其作品。"
            ))
        }
    }

    private func commentKeywordRulesSection(_ rules: [(id: Int, record: CommentKeywordRuleRecord)]) -> some View {
        Section {
            if rules.isEmpty {
                Text(t("empty_state_meow", "这里什么也没有喵"))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(rules, id: \.id) { item in
                    commentKeywordRuleRow(item)
                }
            }
        } header: {
            HStack {
                Text(t("comment_keyword_rules_section", "评论关键词屏蔽"))
                Spacer()
                Button {
                    editingCommentRule = MacCommentKeywordRuleDraft()
                } label: {
                    Label(t("add", "添加"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
    }

    private func commentKeywordRuleRow(_ item: (id: Int, record: CommentKeywordRuleRecord)) -> some View {
        let record = item.record
        let validation = record.validation
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.pattern)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .foregroundStyle(record.isEnabled && validation.isValid ? .primary : .secondary)
                HStack(spacing: 6) {
                    Text(record.isRegex
                        ? t("comment_rule_kind_regex", "正则")
                        : t("comment_rule_kind_keyword", "关键词"))
                    if !validation.isValid {
                        Text(t("comment_rule_invalid_badge", "无效规则"))
                            .foregroundStyle(.red)
                    } else if !record.isEnabled {
                        Text(t("comment_rule_disabled_badge", "已停用"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(
                "",
                isOn: Binding(
                    get: { record.isEnabled },
                    set: { setCommentKeywordRuleEnabled(id: item.id, isEnabled: $0) }
                )
            )
            .labelsHidden()
            .help(t("comment_rule_enabled", "启用规则"))
            Button {
                editingCommentRule = MacCommentKeywordRuleDraft(record: record)
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.borderless)
            .help(t("edit_comment_keyword_rule", "编辑屏蔽规则"))
            Button(role: .destructive) {
                deleteCommentKeywordRule(id: item.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help(t("delete", "删除"))
        }
        .contextMenu {
            Button(t("copy", "复制")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(record.pattern, forType: .string)
                appState.showToast(t("copied_to_clipboard", "已复制到剪贴板"))
            }
            Button(t("delete", "删除"), role: .destructive) {
                deleteCommentKeywordRule(id: item.id)
            }
        }
    }

    private func legacyBlockedCommentsSection(_ items: [(id: Int, record: BanCommentRecord)]) -> some View {
        Section {
            ForEach(items, id: \.id) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.record.name.isEmpty ? item.record.commentId : item.record.name)
                            .lineLimit(1)
                        Text("ID: \(item.record.commentId)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button(role: .destructive) {
                        removeLegacyBanComment(id: item.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(t("delete", "删除"))
                }
            }
        } header: {
            Text(t("legacy_blocked_comments_section", "已屏蔽的单条评论（旧版）"))
        } footer: {
            Text(t("legacy_blocked_comments_footer", "旧版按单条评论屏蔽的记录仍在生效；删除后该评论恢复显示。"))
        }
    }

    private func removeCommentBlockedUser(id: Int) {
        do {
            try muteStore.deleteCommentBlockedUser(id: id)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeLegacyBanComment(id: Int) {
        do {
            try muteStore.deleteBanComment(id: id)
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: muteStore)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func deleteCommentKeywordRule(id: Int) {
        do {
            try muteStore.deleteCommentKeywordRule(id: id)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func setCommentKeywordRuleEnabled(id: Int, isEnabled: Bool) {
        do {
            try muteStore.setCommentKeywordRuleEnabled(id: id, isEnabled: isEnabled)
        } catch let error as CommentKeywordRuleError {
            commentRuleErrorMessage = macCommentRuleValidationMessage(error.validation) { key, fallback in
                t(key, fallback)
            }
        } catch {
            commentRuleErrorMessage = error.localizedDescription
        }
        bump()
    }

    private func saveCommentKeywordRule(_ draft: MacCommentKeywordRuleDraft) -> CommentKeywordRuleValidation? {
        do {
            if let ruleId = draft.ruleId {
                try muteStore.updateCommentKeywordRule(
                    id: ruleId,
                    pattern: draft.pattern,
                    isRegex: draft.isRegex,
                    isEnabled: draft.isEnabled
                )
            } else {
                _ = try muteStore.addCommentKeywordRule(
                    pattern: draft.pattern,
                    isRegex: draft.isRegex,
                    isEnabled: draft.isEnabled
                )
            }
            bump()
            return nil
        } catch let error as CommentKeywordRuleError {
            return error.validation
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    // MARK: - Sheets & Actions

    private func addMutedItemSheet(
        title: String,
        hint: String,
        placeholder: String,
        text: Binding<String>,
        onCommit: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            Text(hint).font(.callout).foregroundStyle(.secondary)
            TextField("", text: text, prompt: Text(placeholder))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(t("cancel", "取消")) {
                    showAddTagSheet = false
                    showAddNovelKeywordSheet = false
                }
                .keyboardShortcut(.cancelAction)

                Button(t("ok", "确定")) {
                    let trimmed = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    onCommit(trimmed)
                    showAddTagSheet = false
                    showAddNovelKeywordSheet = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func addBanTag(_ raw: String) {
        do {
            _ = try muteStore.addBanTag(name: raw, translateName: raw)
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: muteStore)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func addNovelKeyword(_ raw: String) {
        muteStore.addNovelMutedKeyword(raw)
        bump()
    }

    private func removeBanTag(id: Int) {
        do {
            try muteStore.deleteBanTag(id: id)
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: muteStore)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeBanUser(id: Int) {
        do {
            try muteStore.deleteBanUser(id: id)
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: muteStore)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeBanIllust(id: Int) {
        do {
            try muteStore.deleteBanIllust(id: id)
            NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: muteStore)
            bump()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func syncOfficialMuteList() {
        guard !isSyncingOfficial else { return }
        isSyncingOfficial = true
        let rt = appState.runtime
        Task {
            defer { isSyncingOfficial = false }
            do {
                let res = try await rt.syncOfficialMuteListToLocal()
                bump()
                appState.showToast(
                    String(
                        format: t("sync_official_mute_done_format", "已同步 %d 个标签、%d 位画师"),
                        res.tagsAdded,
                        res.usersAdded
                    )
                )
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

// MARK: - Comment Keyword Rule Editor (macOS)

struct MacCommentKeywordRuleDraft: Identifiable {
    let id = UUID()
    var ruleId: Int?
    var pattern: String
    var isRegex: Bool
    var isEnabled: Bool

    init() {
        self.ruleId = nil
        self.pattern = ""
        self.isRegex = false
        self.isEnabled = true
    }

    init(record: CommentKeywordRuleRecord) {
        self.ruleId = record.id
        self.pattern = record.pattern
        self.isRegex = record.isRegex
        self.isEnabled = record.isEnabled
    }
}

private struct MacCommentKeywordRuleEditor: View {
    let draft: MacCommentKeywordRuleDraft
    let language: AppLanguage
    let onSave: (MacCommentKeywordRuleDraft) -> CommentKeywordRuleValidation?
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var pattern: String
    @State private var isRegex: Bool
    @State private var isEnabled: Bool
    @State private var errorMessage: String?

    init(
        draft: MacCommentKeywordRuleDraft,
        language: AppLanguage,
        onSave: @escaping (MacCommentKeywordRuleDraft) -> CommentKeywordRuleValidation?,
        onDelete: (() -> Void)?
    ) {
        self.draft = draft
        self.language = language
        self.onSave = onSave
        self.onDelete = onDelete
        _pattern = State(initialValue: draft.pattern)
        _isRegex = State(initialValue: draft.isRegex)
        _isEnabled = State(initialValue: draft.isEnabled)
    }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private var validation: CommentKeywordRuleValidation {
        CommentKeywordRuleRecord.validate(pattern: pattern, isRegex: isRegex)
    }

    private var canSave: Bool {
        isEnabled ? validation.isValid : !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.ruleId == nil
                ? t("add_comment_keyword_rule", "添加关键词或正则规则")
                : t("edit_comment_keyword_rule", "编辑屏蔽规则"))
                .font(.headline)

            Picker("", selection: $isRegex) {
                Text(t("comment_rule_kind_keyword", "关键词")).tag(false)
                Text(t("comment_rule_kind_regex", "正则")).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            TextField(
                "",
                text: $pattern,
                prompt: Text(isRegex
                    ? t("comment_rule_regex_placeholder", "输入正则表达式")
                    : t("comment_rule_keyword_placeholder", "输入关键词"))
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)

            Toggle(t("comment_rule_enabled", "启用规则"), isOn: $isEnabled)

            if let errorMessage {
                Text(errorMessage)
                    .font(.callout)
                    .foregroundStyle(.red)
            } else if isEnabled, !validation.isValid,
                      !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(macCommentRuleValidationMessage(validation) { key, fallback in t(key, fallback) })
                    .font(.callout)
                    .foregroundStyle(.red)
            } else {
                Text(isRegex
                    ? t("comment_rule_regex_hint", "正则不区分大小写，最多 200 字；嵌套量词、被量化的分支组、反向引用与过多的可变长片段组合会被拒绝以防卡死。")
                    : t("comment_rule_keyword_hint", "关键词不区分大小写，评论正文包含即整条隐藏，最多 100 字。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if let onDelete {
                    Button(role: .destructive) {
                        onDelete()
                        dismiss()
                    } label: {
                        Label(t("delete", "删除"), systemImage: "trash")
                    }
                }
                Spacer()
                Button(t("cancel", "取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(t("ok", "确定")) {
                    var saved = draft
                    saved.pattern = pattern
                    saved.isRegex = isRegex
                    saved.isEnabled = isEnabled
                    if let failure = onSave(saved) {
                        errorMessage = macCommentRuleValidationMessage(failure) { key, fallback in t(key, fallback) }
                    } else {
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

// MARK: - Recent Filtered Items Sheet (macOS, Disk-Only, No Network, No Thumbnails)

private struct MacSmartFilteredRecordsSheet: View {
    let language: AppLanguage

    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var filterStats = SmartFilterStatsStore.shared
    @State private var records: [SmartFilterBlockedRecord] = []
    @State private var isUnlocked = false
    @State private var isAuthenticating = false
    @State private var authError: String?

    private var requiresPrivacyLock: Bool {
        !appState.isDemoMode && appState.runtime.settings.historyStatsLockEnabled
    }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private func reloadFromDisk() {
        guard !requiresPrivacyLock || isUnlocked else {
            records = []
            return
        }
        let expectedScope = SmartFilterStatsStore.shared.currentScope()
        Task {
            let loaded = await SmartFilterStatsStore.shared.loadRecentBlockedRecordsAsync()
            await MainActor.run {
                guard SmartFilterStatsStore.shared.currentScope() == expectedScope,
                      (!requiresPrivacyLock || isUnlocked) else { return }
                records = loaded
            }
        }
    }

    private func requestUnlock() {
        guard requiresPrivacyLock, !isUnlocked, !isAuthenticating else { return }
        isAuthenticating = true
        authError = nil
        let ctx = LAContext()
        var err: NSError?
        if ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) {
            let reason = t("lock_minimal_hint", "使用屏锁即可查看")
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, error in
                DispatchQueue.main.async {
                    isAuthenticating = false
                    if ok {
                        authError = nil
                        isUnlocked = true
                        reloadFromDisk()
                    } else {
                        authError = error?.localizedDescription ?? t("lock_minimal_failed", "验证未通过，请重试")
                    }
                }
            }
        } else {
            isAuthenticating = false
            authError = err?.localizedDescription ?? t("lock_minimal_failed", "验证未通过，请重试")
        }
    }

    private func openWork(_ record: SmartFilterBlockedRecord) {
        guard record.isNavigable else { return }
        switch record.kind {
        case .illust:
            openWindow(
                id: "artwork-window",
                value: MacArtworkWindowRequest(illustId: record.targetId, title: record.primaryText)
            )
        case .novel:
            openWindow(
                id: "novel-window",
                value: MacNovelWindowRequest(novelId: record.targetId, title: record.primaryText)
            )
        case .comment:
            break
        }
    }

    @ViewBuilder
    private func recordTextContent(_ record: SmartFilterBlockedRecord) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(record.primaryText)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(record.isNavigable ? 2 : 3)
                .multilineTextAlignment(.leading)
            if let secondary = record.secondaryText, !secondary.isEmpty {
                Text(secondary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.vertical, 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("smart_filter_recent_records_title", "最近过滤记录"))
                    .font(.headline)
                Spacer()
                Button(t("done", "完成")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if requiresPrivacyLock && !isUnlocked {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "lock.shield")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(t("history_stats_lock_title", "历史与统计锁"))
                        .font(.headline)
                    if let authError {
                        Text(authError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button {
                        requestUnlock()
                    } label: {
                        Label(t("unlock", "解锁"), systemImage: "touchid")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isAuthenticating)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if records.isEmpty {
                VStack {
                    Spacer()
                    Text(t("empty_state_meow", "这里什么也没有喵"))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(records) { record in
                    if record.isNavigable {
                        Button {
                            openWork(record)
                        } label: {
                            HStack(spacing: 10) {
                                recordTextContent(record)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        recordTextContent(record)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 460, idealWidth: 520, minHeight: 360, idealHeight: 500)
        .onAppear {
            if requiresPrivacyLock {
                if !isUnlocked {
                    requestUnlock()
                } else {
                    reloadFromDisk()
                }
            } else {
                isUnlocked = true
                reloadFromDisk()
            }
        }
        .onDisappear {
            if requiresPrivacyLock {
                isUnlocked = false
                records = []
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            if requiresPrivacyLock {
                isUnlocked = false
                records = []
            }
        }
        .onReceive(filterStats.objectWillChange) { _ in
            DispatchQueue.main.async {
                reloadFromDisk()
            }
        }
    }
}
