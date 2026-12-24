import PixAPCore
import SwiftUI
import UIKit

// MARK: - Shield / Mute Settings

struct ShieldSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showAddTagPrompt = false
    @State private var newTagInput = ""
    @State private var showAddNovelKeywordPrompt = false
    @State private var newNovelKeywordInput = ""
    @State private var pendingDeleteNovelKeyword: String?
    @State private var editingCommentRule: CommentKeywordRuleDraft?
    @State private var pendingDeleteCommentUser: CommentBlockedUserRecord?
    @State private var pendingDeleteLegacyComment: BanCommentRecord?
    @State private var commentRuleErrorMessage: String?

    // 用户决策：移除「仅显示」选项，仅保留正常显示、星尘模糊、替换隐藏图与完全屏蔽四档。
    private static let orderedFilterRules: [ContentFilterRule] = [.show, .mask, .replace, .hide]
    private static let orderedWidgetNsfwPolicies: [WidgetNsfwPolicy] = [.never, .allowR18, .allowR18G]

    private func widgetNsfwPolicyLabel(_ policy: WidgetNsfwPolicy) -> String {
        switch policy {
        case .never:
            return model.l10n("widget_nsfw_policy_never", fallback: "不显示 R-18")
        case .allowR18:
            return model.l10n("widget_nsfw_policy_allow_r18", fallback: "允许 R-18")
        case .allowR18G:
            return model.l10n("widget_nsfw_policy_allow_r18g", fallback: "允许 R-18G")
        }
    }

    private func filterRuleLabel(_ rule: ContentFilterRule) -> String {
        switch rule {
        case .show:
            return model.l10n("content_filter_rule_show", fallback: "正常显示")
        case .mask:
            return model.l10n("content_filter_rule_mask", fallback: "星尘模糊")
        case .replace:
            return model.l10n("content_filter_rule_replace", fallback: "替换隐藏图")
        case .hide:
            return model.l10n("content_filter_rule_hide", fallback: "完全屏蔽")
        }
    }

    var body: some View {
        let _ = model.settingsRevision
        let s = model.settings
        let sortedTags: [(id: Int, record: BanTagRecord)] = model.muteStore.banTags
            .compactMap { tag in tag.id.map { ($0, tag) } }
            .sorted { $0.record.name.localizedCaseInsensitiveCompare($1.record.name) == .orderedAscending }
        let sortedNovelKeywords: [String] = PixAPRuntime.shared.muteStore.listNovelMutedKeywords()
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let banUsers: [(id: Int, record: BanUserRecord)] = model.muteStore.banUsers
            .compactMap { user in user.id.map { ($0, user) } }
        let banIllusts: [(id: Int, record: BanIllustRecord)] = model.muteStore.banIllusts
            .compactMap { work in work.id.map { ($0, work) } }
        let commentBlockedUsers: [(id: Int, record: CommentBlockedUserRecord)] = model.muteStore.commentBlockedUsers
            .compactMap { user in user.id.map { ($0, user) } }
        let commentKeywordRules: [(id: Int, record: CommentKeywordRuleRecord)] = model.muteStore.commentKeywordRules
            .compactMap { rule in rule.id.map { ($0, rule) } }
        let legacyBanComments: [(id: Int, record: BanCommentRecord)] = model.muteStore.banComments
            .compactMap { comment in comment.id.map { ($0, comment) } }

        List {
            Section(header: Text(model.l10n("content_filter_section", fallback: "内容分级与过滤"))) {
                contentFilterPicker(
                    id: "r18",
                    title: model.l10n("filter_dimension_r18", fallback: "R-18"),
                    symbol: "18.circle",
                    selection: Binding(
                        get: { s.r18FilterRule },
                        set: { model.triggerHaptic(); s.r18FilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "r18g",
                    title: model.l10n("filter_dimension_r18g", fallback: "R-18G"),
                    symbol: "exclamationmark.triangle",
                    selection: Binding(
                        get: { s.r18gFilterRule },
                        set: { model.triggerHaptic(); s.r18gFilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "spoiler",
                    title: model.l10n("filter_dimension_spoiler", fallback: "剧透"),
                    symbol: "eye.slash",
                    selection: Binding(
                        get: { s.spoilerFilterRule },
                        set: { model.triggerHaptic(); s.spoilerFilterRule = $0; model.bumpRevision() }
                    )
                )
                contentFilterPicker(
                    id: "ai",
                    title: model.l10n("filter_dimension_ai", fallback: "AI 生成作品"),
                    symbol: "sparkles",
                    selection: Binding(
                        get: { s.aiFilterRule },
                        set: { model.triggerHaptic(); s.aiFilterRule = $0; model.bumpRevision() }
                    )
                )
                // 用户决策：内容分级与过滤中「桌面小组件」上方新增「过滤历史记录」开关（默认关闭），开启后对历史记录卡片应用上述规则。
                Toggle(
                    isOn: Binding(
                        get: { s.filterHistoryEnabled },
                        set: {
                            model.triggerHaptic()
                            s.filterHistoryEnabled = $0
                            model.bumpRevision()
                        }
                    )
                ) {
                    SettingsRowLabel(
                        title: model.l10n("filter_history_title", fallback: "过滤历史记录"),
                        symbol: "clock.arrow.circlepath"
                    )
                }
                .settingsRowBackground()
                .accessibilityIdentifier("shield-filter-history-toggle")
                // 用户决策：屏蔽页新增「桌面小组件」独立三档策略（永不显示 NSFW（推荐）/ 允许 R-18 / 允许 R-18 怪诞）。
                Picker(
                    selection: Binding(
                        get: { s.widgetNsfwPolicy },
                        set: { newValue in
                            let oldValue = s.widgetNsfwPolicy
                            model.triggerHaptic()
                            s.widgetNsfwPolicy = newValue
                            model.bumpRevision()
                            let rt = PixAPRuntime.shared
                            Task.detached(priority: .utility) {
                                await rt.widgetPublisher.handleNsfwPolicyChanged(from: oldValue, to: newValue)
                            }
                        }
                    )
                ) {
                    ForEach(Self.orderedWidgetNsfwPolicies, id: \.self) { policy in
                        Text(widgetNsfwPolicyLabel(policy)).tag(policy)
                    }
                } label: {
                    SettingsRowLabel(
                        title: model.l10n("widget_nsfw_policy_title", fallback: "桌面小组件"),
                        symbol: "squares.below.rectangle"
                    )
                }
                .pickerStyle(.menu)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-widget_nsfw_policy")
            }

            Section(header: Text(model.l10n("pixiv_account_shield_section", fallback: "Pixiv 账号设置"))) {
                Button {
                    model.presentAIShowSettingsSheet()
                } label: {
                    HStack {
                        SettingsRowLabel(title: model.l10n("ai_work_display_settings"), symbol: "sparkles")
                        Spacer()
                        SettingsRowChevron()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-ai")

                Button {
                    model.presentRestrictedModeSettingsSheet()
                } label: {
                    HStack {
                        SettingsRowLabel(
                            title: model.l10n("restricted_mode_settings", fallback: "限制模式"),
                            symbol: "shield.lefthalf.filled"
                        )
                        Spacer()
                        SettingsRowChevron()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-restricted_mode")

                Button {
                    model.syncOfficialMuteList()
                } label: {
                    HStack {
                        SettingsRowLabel(
                            title: model.l10n("sync_official_mute_list", fallback: "同步 Pixiv 官方屏蔽列表"),
                            symbol: "arrow.triangle.2.circlepath"
                        )
                        Spacer()
                        if model.isSyncingOfficialMute {
                            ProgressView()
                                .controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(model.isSyncingOfficialMute)
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-sync_official")
            }

            Section(header: Text(model.l10n("tag"))) {
                Button {
                    newTagInput = ""
                    showAddTagPrompt = true
                } label: {
                    Label(model.l10n("input"), systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-add")

                ForEach(sortedTags, id: \.id) { item in
                    Button {
                        model.confirmRemoveBanTag(id: item.id, displayName: item.record.name)
                    } label: {
                        SettingsRowLabel(title: item.record.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(model.l10n("copy")) {
                            UIPasteboard.general.string = item.record.name
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            model.removeBanTag(id: item.id)
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-tag-\(item.id)")
                }
            }

            // 用户决策：本地小说关键词屏蔽统一在屏蔽页按标签同款极简样式管理，支持新增与点击/左滑删除，无关键词时隐藏列表且不展示右箭头。
            Section(header: Text(model.l10n("novel_muted_keywords_section", fallback: "屏蔽小说关键词"))) {
                Button {
                    newNovelKeywordInput = ""
                    showAddNovelKeywordPrompt = true
                } label: {
                    Label(
                        model.l10n("add_novel_muted_keyword", fallback: "添加小说屏蔽词"),
                        systemImage: "plus"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-add-novel-keyword")

                if !sortedNovelKeywords.isEmpty {
                    ForEach(sortedNovelKeywords, id: \.self) { keyword in
                        Button {
                            pendingDeleteNovelKeyword = keyword
                        } label: {
                            SettingsRowLabel(title: keyword)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(model.l10n("copy")) {
                                UIPasteboard.general.string = keyword
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                removeNovelMutedKeyword(keyword)
                            } label: {
                                Label(model.l10n("delete"), systemImage: "trash")
                            }
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-shield-novel-keyword-\(keyword)")
                    }
                }
            }

            if !banUsers.isEmpty {
                Section(header: Text(model.l10n("painter"))) {
                    ForEach(banUsers, id: \.id) { item in
                        let display = item.record.name.isEmpty ? item.record.userId : item.record.name
                        Button {
                            model.confirmRemoveBanUser(id: item.id, displayName: display)
                        } label: {
                            SettingsRowLabel(title: display)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                model.removeBanUser(id: item.id)
                            } label: {
                                Label(model.l10n("delete"), systemImage: "trash")
                            }
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-shield-user-\(item.id)")
                    }
                }
            }

            if !banIllusts.isEmpty {
                Section(header: Text(model.l10n("illust"))) {
                    ForEach(banIllusts, id: \.id) { item in
                        let display = item.record.name.isEmpty ? item.record.illustId : item.record.name
                        Button {
                            model.confirmRemoveBanIllust(id: item.id, displayName: display)
                        } label: {
                            SettingsRowLabel(title: display)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                model.removeBanIllust(id: item.id)
                            } label: {
                                Label(model.l10n("delete"), systemImage: "trash")
                            }
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-shield-work-\(item.id)")
                    }
                }
            }

            commentBlockedUsersSection(commentBlockedUsers)
            commentKeywordRulesSection(commentKeywordRules)
            if !legacyBanComments.isEmpty {
                legacyBlockedCommentsSection(legacyBanComments)
            }
        }
        .alert(model.l10n("input"), isPresented: $showAddTagPrompt) {
            TextField(model.l10n("input_regexp_hint"), text: $newTagInput)
            Button(model.l10n("ok")) {
                model.addBanTag(newTagInput)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: {
            Text(model.l10n("regex_hint", fallback: "支持正则，如 r'关键词'"))
        }
        .alert(
            model.l10n("add_novel_muted_keyword", fallback: "添加小说屏蔽词"),
            isPresented: $showAddNovelKeywordPrompt
        ) {
            TextField(
                model.l10n("novel_muted_keyword_placeholder", fallback: "输入标题、系列名或简介关键词"),
                text: $newNovelKeywordInput
            )
            Button(model.l10n("ok")) {
                addNovelMutedKeyword(newNovelKeywordInput)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        }
        .alert(
            model.l10n("delete"),
            isPresented: Binding(
                get: { pendingDeleteNovelKeyword != nil },
                set: { if !$0 { pendingDeleteNovelKeyword = nil } }
            ),
            presenting: pendingDeleteNovelKeyword
        ) { keyword in
            Button(model.l10n("delete"), role: .destructive) {
                removeNovelMutedKeyword(keyword)
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: { keyword in
            Text(keyword)
        }
        .alert(
            model.l10n("unblock", fallback: "取消屏蔽"),
            isPresented: Binding(
                get: { pendingDeleteCommentUser != nil },
                set: { if !$0 { pendingDeleteCommentUser = nil } }
            ),
            presenting: pendingDeleteCommentUser
        ) { record in
            Button(model.l10n("unblock", fallback: "取消屏蔽"), role: .destructive) {
                if let id = record.id { removeCommentBlockedUser(id: id) }
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: { record in
            Text(record.name.isEmpty ? record.userId : record.name)
        }
        .alert(
            model.l10n("delete"),
            isPresented: Binding(
                get: { pendingDeleteLegacyComment != nil },
                set: { if !$0 { pendingDeleteLegacyComment = nil } }
            ),
            presenting: pendingDeleteLegacyComment
        ) { record in
            Button(model.l10n("delete"), role: .destructive) {
                if let id = record.id { removeLegacyBanComment(id: id) }
            }
            Button(model.l10n("cancel"), role: .cancel) {}
        } message: { record in
            Text(record.name.isEmpty ? record.commentId : record.name)
        }
        .alert(
            model.l10n("comment_rule_invalid_title", fallback: "规则无效"),
            isPresented: Binding(
                get: { commentRuleErrorMessage != nil },
                set: { if !$0 { commentRuleErrorMessage = nil } }
            )
        ) {
            Button(model.l10n("ok"), role: .cancel) {}
        } message: {
            Text(commentRuleErrorMessage ?? "")
        }
        .sheet(item: $editingCommentRule) { draft in
            CommentKeywordRuleEditorView(
                model: model,
                draft: draft,
                onSave: { saved in saveCommentKeywordRule(saved) },
                onDelete: draft.ruleId.map { ruleId in { deleteCommentKeywordRule(id: ruleId) } }
            )
        }
        .settingsSubpageStyle(
            title: model.l10n("content_filter_and_shield", fallback: "内容过滤与屏蔽"),
            pageKey: "shield",
            preferredColorScheme: model.preferredColorScheme
        )
    }

    @ViewBuilder
    private func commentBlockedUsersSection(_ users: [(id: Int, record: CommentBlockedUserRecord)]) -> some View {
        Section(
            header: Text(model.l10n("comment_blocking_section", fallback: "评论屏蔽")),
            footer: Text(model.l10n(
                "comment_blocking_footer",
                fallback: "被屏蔽用户的评论、以及命中关键词或正则的评论将整条隐藏。在任意评论上也可直接屏蔽其作者或添加关键词；屏蔽评论者不会隐藏其作品。"
            ))
        ) {
            if users.isEmpty {
                SettingsRowLabel(
                    title: model.l10n("comment_blocked_users_empty", fallback: "暂无被屏蔽的评论用户"),
                    symbol: "person.slash"
                )
                .foregroundStyle(.secondary)
                .settingsRowBackground()
            } else {
                ForEach(users, id: \.id) { item in
                    let display = item.record.name.isEmpty ? item.record.userId : item.record.name
                    Button {
                        pendingDeleteCommentUser = item.record
                    } label: {
                        SettingsRowLabel(
                            title: display,
                            detail: "ID: \(item.record.userId)",
                            symbol: "person.slash"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            removeCommentBlockedUser(id: item.id)
                        } label: {
                            Label(model.l10n("unblock", fallback: "取消屏蔽"), systemImage: "person.crop.circle.badge.checkmark")
                        }
                    }
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-shield-comment-user-\(item.id)")
                }
            }
        }
    }

    @ViewBuilder
    private func commentKeywordRulesSection(_ rules: [(id: Int, record: CommentKeywordRuleRecord)]) -> some View {
        Section(header: Text(model.l10n("comment_keyword_rules_section", fallback: "评论关键词屏蔽"))) {
            Button {
                editingCommentRule = CommentKeywordRuleDraft()
            } label: {
                Label(
                    model.l10n("add_comment_keyword_rule", fallback: "添加关键词或正则规则"),
                    systemImage: "plus"
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .settingsRowBackground()
            .accessibilityIdentifier("settings-shield-add-comment-rule")

            ForEach(rules, id: \.id) { item in
                commentKeywordRuleRow(item)
            }
        }
    }

    @ViewBuilder
    private func legacyBlockedCommentsSection(_ items: [(id: Int, record: BanCommentRecord)]) -> some View {
        Section(
            header: Text(model.l10n("legacy_blocked_comments_section", fallback: "已屏蔽的单条评论（旧版）")),
            footer: Text(model.l10n(
                "legacy_blocked_comments_footer",
                fallback: "旧版按单条评论屏蔽的记录仍在生效；删除后该评论恢复显示。"
            ))
        ) {
            ForEach(items, id: \.id) { item in
                let display = item.record.name.isEmpty ? item.record.commentId : item.record.name
                Button {
                    pendingDeleteLegacyComment = item.record
                } label: {
                    SettingsRowLabel(title: display, detail: "ID: \(item.record.commentId)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        removeLegacyBanComment(id: item.id)
                    } label: {
                        Label(model.l10n("delete"), systemImage: "trash")
                    }
                }
                .settingsRowBackground()
                .accessibilityIdentifier("settings-shield-legacy-comment-\(item.id)")
            }
        }
    }

    @ViewBuilder
    private func commentKeywordRuleRow(_ item: (id: Int, record: CommentKeywordRuleRecord)) -> some View {
        let record = item.record
        let validation = record.validation
        HStack(spacing: 10) {
            Button {
                editingCommentRule = CommentKeywordRuleDraft(record: record)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.pattern)
                        .lineLimit(2)
                        .foregroundStyle(record.isEnabled && validation.isValid ? .primary : .secondary)
                    HStack(spacing: 6) {
                        Text(record.isRegex
                            ? model.l10n("comment_rule_kind_regex", fallback: "正则")
                            : model.l10n("comment_rule_kind_keyword", fallback: "关键词"))
                        if !validation.isValid {
                            Text(model.l10n("comment_rule_invalid_badge", fallback: "无效规则"))
                                .foregroundStyle(.red)
                        } else if !record.isEnabled {
                            Text(model.l10n("comment_rule_disabled_badge", fallback: "已停用"))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Toggle(
                "",
                isOn: Binding(
                    get: { record.isEnabled },
                    set: { setCommentKeywordRuleEnabled(id: item.id, isEnabled: $0) }
                )
            )
            .labelsHidden()
            .accessibilityLabel(model.l10n("comment_rule_enabled", fallback: "启用规则"))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                deleteCommentKeywordRule(id: item.id)
            } label: {
                Label(model.l10n("delete"), systemImage: "trash")
            }
        }
        .contextMenu {
            Button(model.l10n("copy")) {
                UIPasteboard.general.string = record.pattern
            }
            Button(model.l10n("delete"), role: .destructive) {
                deleteCommentKeywordRule(id: item.id)
            }
        }
        .settingsRowBackground()
        .accessibilityIdentifier("settings-shield-comment-rule-\(item.id)")
    }

    private func removeCommentBlockedUser(id: Int) {
        model.triggerHaptic()
        try? model.muteStore.deleteCommentBlockedUser(id: id)
        model.bumpRevision()
    }

    private func removeLegacyBanComment(id: Int) {
        model.triggerHaptic()
        try? model.muteStore.deleteBanComment(id: id)
        NotificationCenter.default.postOnMain(name: .pixapMuteDidChange, object: model.muteStore)
        model.bumpRevision()
    }

    private func deleteCommentKeywordRule(id: Int) {
        model.triggerHaptic()
        try? model.muteStore.deleteCommentKeywordRule(id: id)
        model.bumpRevision()
    }

    private func setCommentKeywordRuleEnabled(id: Int, isEnabled: Bool) {
        model.triggerHaptic()
        do {
            try model.muteStore.setCommentKeywordRuleEnabled(id: id, isEnabled: isEnabled)
        } catch let error as CommentKeywordRuleError {
            commentRuleErrorMessage = ArtworkCommentsSheetController.keywordRuleValidationMessage(
                error.validation
            ) { key, fallback in model.l10n(key, fallback: fallback) }
        } catch {
            commentRuleErrorMessage = error.localizedDescription
        }
        model.bumpRevision()
    }

    private func saveCommentKeywordRule(_ draft: CommentKeywordRuleDraft) -> CommentKeywordRuleValidation? {
        model.triggerHaptic()
        do {
            if let ruleId = draft.ruleId {
                try model.muteStore.updateCommentKeywordRule(
                    id: ruleId,
                    pattern: draft.pattern,
                    isRegex: draft.isRegex,
                    isEnabled: draft.isEnabled
                )
            } else {
                _ = try model.muteStore.addCommentKeywordRule(
                    pattern: draft.pattern,
                    isRegex: draft.isRegex,
                    isEnabled: draft.isEnabled
                )
            }
            model.bumpRevision()
            return nil
        } catch let error as CommentKeywordRuleError {
            return error.validation
        } catch {
            return .invalidRegex(message: error.localizedDescription)
        }
    }

    private func addNovelMutedKeyword(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.triggerHaptic()
        PixAPRuntime.shared.muteStore.addNovelMutedKeyword(trimmed)
        model.bumpRevision()
    }

    private func removeNovelMutedKeyword(_ keyword: String) {
        model.triggerHaptic()
        PixAPRuntime.shared.muteStore.removeNovelMutedKeyword(keyword)
        model.bumpRevision()
    }

    private func contentFilterPicker(
        id: String,
        title: String,
        symbol: String,
        selection: Binding<ContentFilterRule>
    ) -> some View {
        MacCleanMenuPickerRow(
            title: title,
            symbol: symbol,
            options: Self.orderedFilterRules.map { ($0, filterRuleLabel($0)) },
            selection: selection
        )
        .settingsRowBackground()
        .accessibilityIdentifier("settings-shield-filter-\(id)")
    }
}

// MARK: - Comment Keyword Rule Editor

struct CommentKeywordRuleDraft: Identifiable {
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

private struct CommentKeywordRuleEditorView: View {
    @ObservedObject var model: MoreSettingsModel
    let draft: CommentKeywordRuleDraft
    let onSave: (CommentKeywordRuleDraft) -> CommentKeywordRuleValidation?
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var pattern: String
    @State private var isRegex: Bool
    @State private var isEnabled: Bool
    @State private var errorMessage: String?

    init(
        model: MoreSettingsModel,
        draft: CommentKeywordRuleDraft,
        onSave: @escaping (CommentKeywordRuleDraft) -> CommentKeywordRuleValidation?,
        onDelete: (() -> Void)?
    ) {
        self.model = model
        self.draft = draft
        self.onSave = onSave
        self.onDelete = onDelete
        _pattern = State(initialValue: draft.pattern)
        _isRegex = State(initialValue: draft.isRegex)
        _isEnabled = State(initialValue: draft.isEnabled)
    }

    private var validation: CommentKeywordRuleValidation {
        CommentKeywordRuleRecord.validate(pattern: pattern, isRegex: isRegex)
    }

    private var canSave: Bool {
        isEnabled ? validation.isValid : !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var kindIndexBinding: Binding<Int> {
        Binding(
            get: { isRegex ? 1 : 0 },
            set: { isRegex = ($0 == 1) }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                // 视觉铁律：移动端分段切换器统一采用单层真液态玻璃 `LiquidGlassSegmentedBar`。
                Section(header: Text(model.l10n("comment_rule_kind", fallback: "规则类型"))) {
                    LiquidGlassSegmentedBar(
                        titles: [
                            model.l10n("comment_rule_kind_keyword", fallback: "关键词"),
                            model.l10n("comment_rule_kind_regex", fallback: "正则"),
                        ],
                        selectedIndex: kindIndexBinding,
                        apportionsByContent: false,
                        fillsProposedWidth: true
                    )
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                Section {
                    TextField(
                        isRegex
                            ? model.l10n("comment_rule_regex_placeholder", fallback: "输入正则表达式")
                            : model.l10n("comment_rule_keyword_placeholder", fallback: "输入关键词"),
                        text: $pattern,
                        axis: .vertical
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .lineLimit(1...4)
                    .settingsRowBackground()

                    Toggle(
                        model.l10n("comment_rule_enabled", fallback: "启用规则"),
                        isOn: $isEnabled
                    )
                    .settingsRowBackground()
                } footer: {
                    if isEnabled, !validation.isValid,
                       !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(ArtworkCommentsSheetController.keywordRuleValidationMessage(validation) { key, fallback in
                            model.l10n(key, fallback: fallback)
                        })
                        .foregroundStyle(.red)
                    } else {
                        Text(isRegex
                            ? model.l10n(
                                "comment_rule_regex_hint",
                                fallback: "正则大小写不敏感，最多 200 字；嵌套量词、被量化的分支组、反向引用与过多的可变长片段组合会被拒绝以防卡死。"
                            )
                            : model.l10n(
                                "comment_rule_keyword_hint",
                                fallback: "关键词大小写不敏感，评论正文包含即整条隐藏，最多 100 字。"
                            ))
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .settingsRowBackground()
                    }
                }

                if let onDelete {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label(model.l10n("delete"), systemImage: "trash")
                        }
                        .settingsRowBackground()
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(draft.ruleId == nil
                ? model.l10n("add_comment_keyword_rule", fallback: "添加关键词或正则规则")
                : model.l10n("edit_comment_keyword_rule", fallback: "编辑屏蔽规则"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.l10n("ok")) {
                        var saved = draft
                        saved.pattern = pattern
                        saved.isRegex = isRegex
                        saved.isEnabled = isEnabled
                        if let failure = onSave(saved) {
                            errorMessage = ArtworkCommentsSheetController.keywordRuleValidationMessage(failure) { key, fallback in
                                model.l10n(key, fallback: fallback)
                            }
                        } else {
                            dismiss()
                        }
                    }
                    .disabled(!canSave)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
