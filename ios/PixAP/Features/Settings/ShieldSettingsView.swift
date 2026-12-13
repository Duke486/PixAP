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
        let banComments: [(id: Int, record: BanCommentRecord)] = model.muteStore.banComments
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
                #if !targetEnvironment(macCatalyst)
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
                #endif
            }

            Section(header: Text(model.l10n("pixiv_account_shield_section", fallback: "Pixiv 账号设置"))) {
                Button {
                    model.presentAIShowSettingsSheet()
                } label: {
                    HStack {
                        SettingsRowLabel(title: model.l10n("ai_work_display_settings"), symbol: "sparkles")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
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
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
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

            if !banComments.isEmpty {
                Section(header: Text(model.l10n("banned_comments", fallback: "已屏蔽评论"))) {
                    ForEach(banComments, id: \.id) { item in
                        let display = item.record.name.isEmpty ? "#\(item.record.commentId)" : item.record.name
                        let detail = item.record.name.isEmpty ? nil : "#\(item.record.commentId)"
                        Button {
                            model.confirmRemoveBanComment(id: item.id, displayName: display)
                        } label: {
                            SettingsRowLabel(title: display, detail: detail, symbol: "bubble.left.and.exclamationmark.bubble.right")
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                model.removeBanComment(id: item.id)
                            } label: {
                                Label(model.l10n("delete"), systemImage: "trash")
                            }
                        }
                        .settingsRowBackground()
                        .accessibilityIdentifier("settings-shield-comment-\(item.id)")
                    }
                }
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
        .settingsSubpageStyle(
            title: model.l10n("content_filter_and_shield", fallback: "内容过滤与屏蔽"),
            pageKey: "shield",
            preferredColorScheme: model.preferredColorScheme
        )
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
        Picker(selection: selection) {
            ForEach(Self.orderedFilterRules, id: \.self) { rule in
                Text(filterRuleLabel(rule)).tag(rule)
            }
        } label: {
            SettingsRowLabel(title: title, symbol: symbol)
        }
        .pickerStyle(.menu)
        .settingsRowBackground()
        .accessibilityIdentifier("settings-shield-filter-\(id)")
    }
}
