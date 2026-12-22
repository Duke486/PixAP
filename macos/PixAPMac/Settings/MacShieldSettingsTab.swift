import AppKit
import PixAPCore
import SwiftUI

// MARK: - Content Filter & Shield Settings Tab

struct MacShieldSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState

    @State private var localRevision = 0
    @State private var showAddTagSheet = false
    @State private var newTagInput = ""
    @State private var showAddNovelKeywordSheet = false
    @State private var newNovelKeywordInput = ""
    @State private var isSyncingOfficial = false

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var muteStore: MuteStore { appState.runtime.muteStore }
    private var language: AppLanguage { settings.language }

    // 用户决策：内容过滤仅保留正常显示、星尘模糊、替换隐藏图与完全屏蔽四档。
    private static let orderedRules: [ContentFilterRule] = [.show, .mask, .replace, .hide]

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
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

        Form {
            contentFilterSection
            officialSyncSection
            mutedTagsSection(sortedTags)
            mutedNovelKeywordsSection(sortedNovelKeywords)
            mutedUsersSection(banUsers)
            mutedWorksSection(banIllusts)
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            bump()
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
                Text(t("muted_tags_section", macSettingsPick(language, en: "Muted Tags", zhCN: "已屏蔽标签", zhTW: "已封鎖標籤", ja: "ミュート中のタグ", ko: "차단된 태그")))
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
        Section(t("muted_users_section", macSettingsPick(language, en: "Muted Artists", zhCN: "已屏蔽画师", zhTW: "已封鎖畫師", ja: "ミュート中のユーザー", ko: "차단된 작가"))) {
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
        Section(t("muted_works_section", macSettingsPick(language, en: "Muted Works", zhCN: "已屏蔽作品", zhTW: "已封鎖作品", ja: "ミュート中の作品", ko: "차단된 작품"))) {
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
