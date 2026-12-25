import AppKit
import PixAPCore
import SwiftUI

// MARK: - Tag Picker Sheet (Raw Input First + Bilingual Autocomplete + 3 Scrollable Sections)

struct MacSubscriptionTagPickerSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let mode: SubscriptionListMode
    let currentListId: UUID
    let initialTags: [SubscriptionTagItem]
    let currentCreatorCount: Int
    let onCommit: ([SubscriptionTagItem]) -> Void

    @State private var selectedTags: [SubscriptionTagItem]
    @State private var searchText = ""
    @State private var autocompleteTags: [PixivTag] = []
    @State private var autocompleteTask: Task<Void, Never>?
    @State private var isLoadingAutocomplete = false

    @State private var otherListTags: [SubscriptionTagItem] = []
    @State private var searchedTags: [SubscriptionTagItem] = []
    @State private var trendingTags: [SubscriptionTagItem] = []
    @State private var isLoadingTrending = false
    @State private var limitNotice: String?

    init(
        mode: SubscriptionListMode,
        currentListId: UUID,
        initialTags: [SubscriptionTagItem],
        currentCreatorCount: Int,
        onCommit: @escaping ([SubscriptionTagItem]) -> Void
    ) {
        self.mode = mode
        self.currentListId = currentListId
        self.initialTags = initialTags
        self.currentCreatorCount = currentCreatorCount
        self.onCommit = onCommit
        _selectedTags = State(initialValue: initialTags)
    }

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var maxAllowedTags: Int {
        max(0, SubscriptionListLimits.maxSourcesPerList - currentCreatorCount)
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchFieldRow

            if let limitNotice {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(limitNotice)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !selectedTags.isEmpty {
                selectedStrip
                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !trimmedSearch.isEmpty {
                        recommendationsSection
                    }
                    tagPoolSection(
                        title: t("subscription_tag_section_other_lists", "在其他清单中"),
                        items: filteredPool(otherListTags),
                        emptyText: t("subscription_section_empty", "空")
                    )
                    tagPoolSection(
                        title: t("subscription_tag_section_searched", "搜索过"),
                        items: filteredPool(searchedTags),
                        emptyText: t("subscription_section_empty", "空")
                    )
                    tagPoolSection(
                        title: t("subscription_tag_section_trending", "热门"),
                        items: filteredPool(trendingTags),
                        emptyText: isLoadingTrending
                            ? t("loading", "加载中…")
                            : t("subscription_section_empty", "空")
                    )
                }
                .padding(16)
            }
        }
        .frame(width: 560, height: 600)
        .task {
            loadLocalPools()
            await loadTrendingTags()
        }
        .onChange(of: searchText) { _, next in
            scheduleAutocomplete(for: next)
        }
        .onDisappear {
            autocompleteTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack {
            Text(t("subscription_add_tag_title", "添加 Tag"))
                .font(.headline)
            Spacer()
            Text("\(selectedTags.count + currentCreatorCount)/\(SubscriptionListLimits.maxSourcesPerList)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button(t("cancel", "取消")) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(t("done", "完成")) {
                onCommit(selectedTags)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var searchFieldRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                t("subscription_tag_search_placeholder", "输入 Tag 或关键词（支持自定义词条）"),
                text: $searchText
            )
            .textFieldStyle(.plain)
            if isLoadingAutocomplete {
                ProgressView().controlSize(.mini)
            }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    autocompleteTags = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectedStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(selectedTags) { tag in
                    HStack(spacing: 5) {
                        Text(tagDisplayLabel(tag))
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Button {
                            selectedTags.removeAll { $0.id == tag.id }
                            limitNotice = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var recommendationsSection: some View {
        // 用户决策：推荐第一位永远固定为用户键入的原样内容（自定义词条），随后展示官方双语联想；添加后存日语原名。
        let rawKey = SubscriptionTagItem.canonicalKey(trimmedSearch)
        let exactMatchTranslation = autocompleteTags
            .first(where: { SubscriptionTagItem.canonicalKey($0.name) == rawKey })?
            .translatedName
        let rawItem = SubscriptionTagItem(rawName: trimmedSearch, displayName: exactMatchTranslation)
        let suggestions = autocompleteTags
            .map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
            .filter { $0.id != rawItem.id }

        return VStack(alignment: .leading, spacing: 8) {
            Text(t("subscription_tag_recommendations", "推荐"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 4) {
                recommendationRow(item: rawItem, isRawInput: true)
                ForEach(suggestions) { item in
                    recommendationRow(item: item, isRawInput: false)
                }
            }
        }
    }

    private func recommendationRow(item: SubscriptionTagItem, isRawInput: Bool) -> some View {
        let selected = isSelected(item)
        return Button {
            toggle(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.rawName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    if isRawInput {
                        Text(t("subscription_tag_custom_input_hint", "按原样添加自定义词条"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if let tr = item.displayName, !tr.isEmpty {
                        Text(tr)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func tagPoolSection(title: String, items: [SubscriptionTagItem], emptyText: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if items.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(items) { tag in
                        let selected = isSelected(tag)
                        Button {
                            toggle(tag)
                        } label: {
                            HStack(spacing: 4) {
                                Text(tag.rawName)
                                    .font(.caption.weight(.medium))
                                if let tr = tag.displayName, !tr.isEmpty {
                                    Text(tr)
                                        .font(.caption2)
                                        .foregroundStyle(selected ? Color.white.opacity(0.85) : Color.secondary)
                                }
                            }
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                selected ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func isSelected(_ item: SubscriptionTagItem) -> Bool {
        selectedTags.contains { $0.id == item.id }
    }

    private func toggle(_ item: SubscriptionTagItem) {
        if let idx = selectedTags.firstIndex(where: { $0.id == item.id }) {
            selectedTags.remove(at: idx)
            limitNotice = nil
            return
        }
        guard selectedTags.count < maxAllowedTags else {
            limitNotice = String(
                format: t("subscription_hard_limit_reached_format", "已达到单清单 %d 个来源上限，请先移除部分条目。"),
                SubscriptionListLimits.maxSourcesPerList
            )
            return
        }
        limitNotice = nil
        selectedTags.append(item)
    }

    private func tagDisplayLabel(_ item: SubscriptionTagItem) -> String {
        if let tr = item.displayName, !tr.isEmpty {
            return "\(item.rawName) · \(tr)"
        }
        return item.rawName
    }

    private func filteredPool(_ pool: [SubscriptionTagItem]) -> [SubscriptionTagItem] {
        guard !trimmedSearch.isEmpty else { return pool }
        let q = trimmedSearch.lowercased()
        return pool.filter {
            $0.rawName.lowercased().contains(q)
                || ($0.displayName?.lowercased().contains(q) == true)
        }
    }

    private func loadLocalPools() {
        let rt = appState.runtime
        otherListTags = (try? rt.subscriptionListStore.tagsFromOtherLists(
            excludingListId: currentListId,
            forAccountKey: rt.activeAccountKey
        )) ?? []

        let historyRecords = (try? rt.tagHistoryStore.all()) ?? []
        var seen: Set<String> = []
        var dedupedHistory: [SubscriptionTagItem] = []
        for rec in historyRecords {
            let item = SubscriptionTagItem(rawName: rec.name, displayName: rec.translatedName)
            guard !item.rawName.isEmpty, seen.insert(item.id).inserted else { continue }
            dedupedHistory.append(item)
        }
        searchedTags = dedupedHistory
    }

    private func loadTrendingTags() async {
        isLoadingTrending = true
        defer { isLoadingTrending = false }
        let rt = appState.runtime
        do {
            if mode == .novel {
                let res = try await rt.api.getNovelTrendTags()
                trendingTags = res.map {
                    SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName)
                }
            } else {
                let res = try await rt.api.getIllustTrendTags()
                trendingTags = res.map {
                    SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName)
                }
            }
        } catch {
            trendingTags = []
        }
    }

    private func scheduleAutocomplete(for raw: String) {
        autocompleteTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            autocompleteTags = []
            isLoadingAutocomplete = false
            return
        }
        isLoadingAutocomplete = true
        let api = appState.runtime.api
        autocompleteTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let tags = (try? await api.getSearchAutocomplete(word: q)) ?? []
            guard !Task.isCancelled else { return }
            await MainActor.run {
                autocompleteTags = tags
                isLoadingAutocomplete = false
            }
        }
    }
}

// MARK: - Creator Picker Sheet (Debounced Search + Numeric ID First + Public/Private Followed)

struct MacSubscriptionCreatorPickerSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    let initialCreators: [SubscriptionCreatorItem]
    let currentTagCount: Int
    let onCommit: ([SubscriptionCreatorItem]) -> Void

    @State private var selectedCreators: [SubscriptionCreatorItem]
    @State private var searchText = ""
    @State private var searchResults: [SubscriptionCreatorItem] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    @State private var followedCreators: [SubscriptionCreatorItem] = []
    @State private var publicNextURL: String?
    @State private var privateNextURL: String?
    @State private var isLoadingFollowed = false
    @State private var isLoadingMoreFollowed = false
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var limitNotice: String?

    init(
        initialCreators: [SubscriptionCreatorItem],
        currentTagCount: Int,
        onCommit: @escaping ([SubscriptionCreatorItem]) -> Void
    ) {
        self.initialCreators = initialCreators
        self.currentTagCount = currentTagCount
        self.onCommit = onCommit
        _selectedCreators = State(initialValue: initialCreators)
    }

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var maxAllowedCreators: Int {
        max(0, SubscriptionListLimits.maxSourcesPerList - currentTagCount)
    }

    private var trimmedSearch: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var numericUserId: Int? {
        guard !trimmedSearch.isEmpty, trimmedSearch.allSatisfy(\.isNumber),
              let parsed = Int(trimmedSearch), parsed > 0 else { return nil }
        return parsed
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            searchFieldRow

            if let limitNotice {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(limitNotice)
                }
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !selectedCreators.isEmpty {
                selectedStrip
                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !trimmedSearch.isEmpty {
                        searchResultsSection
                    }
                    followedSection
                }
                .padding(16)
            }
        }
        .frame(width: 560, height: 600)
        .task {
            await loadInitialFollowed()
        }
        .onChange(of: searchText) { _, next in
            scheduleUserSearch(for: next)
        }
        .onDisappear {
            searchTask?.cancel()
            loadMoreTask?.cancel()
        }
    }

    private var headerBar: some View {
        HStack {
            Text(t("subscription_add_creator_title", "添加作者 / 创作者"))
                .font(.headline)
            Spacer()
            Text("\(selectedCreators.count + currentTagCount)/\(SubscriptionListLimits.maxSourcesPerList)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button(t("cancel", "取消")) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(t("done", "完成")) {
                onCommit(selectedCreators)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var searchFieldRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(
                t("subscription_creator_search_placeholder", "搜索作者昵称或输入纯数字 ID"),
                text: $searchText
            )
            .textFieldStyle(.plain)
            if isSearching {
                ProgressView().controlSize(.mini)
            }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.08) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectedStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(selectedCreators) { creator in
                    HStack(spacing: 5) {
                        Text(creator.name)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Button {
                            selectedCreators.removeAll { $0.userId == creator.userId }
                            limitNotice = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.accentColor, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var searchResultsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("subscription_creator_search_results", "搜索推荐"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if let uid = numericUserId {
                let idCreator = SubscriptionCreatorItem(userId: uid, name: "ID \(uid)", avatarURL: nil)
                let selected = isSelected(uid)
                Button {
                    toggle(idCreator)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(String(format: t("subscription_add_creator_by_id_format", "添加 ID 为 %d 的作者"), uid))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if searchResults.isEmpty && !isSearching && numericUserId == nil {
                Text(t("empty_state_generic", "这里什么也没有喵"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(searchResults) { creator in
                    creatorRow(creator)
                }
            }
        }
    }

    private var followedSection: some View {
        let filtered: [SubscriptionCreatorItem] = {
            guard !trimmedSearch.isEmpty else { return followedCreators }
            let q = trimmedSearch.lowercased()
            return followedCreators.filter {
                $0.name.lowercased().contains(q) || String($0.userId).contains(q)
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            Text(t("subscription_creator_followed_section", "已关注的作者"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if isLoadingFollowed && followedCreators.isEmpty {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(t("loading", "加载中…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
            } else if filtered.isEmpty {
                Text(t("subscription_section_empty", "空"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                ForEach(filtered) { creator in
                    creatorRow(creator)
                }

                if publicNextURL != nil || privateNextURL != nil {
                    HStack {
                        Spacer()
                        Button {
                            loadMoreTask?.cancel()
                            loadMoreTask = Task { await loadMoreFollowed() }
                        } label: {
                            if isLoadingMoreFollowed {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(t("load_more", "加载更多"))
                            }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .disabled(isLoadingMoreFollowed)
                        Spacer()
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func creatorRow(_ creator: SubscriptionCreatorItem) -> some View {
        let selected = isSelected(creator.userId)
        return Button {
            toggle(creator)
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(Color.primary.opacity(0.08))
                    if let url = creator.avatarURL, !url.isEmpty {
                        MacAsyncImageView(urlString: url, maxPixelSize: 120, contentMode: .fill)
                            .clipShape(Circle())
                    } else {
                        Image(systemName: "person.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 1) {
                    Text(creator.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("ID \(creator.userId)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.03),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func isSelected(_ userId: Int) -> Bool {
        selectedCreators.contains { $0.userId == userId }
    }

    private func toggle(_ creator: SubscriptionCreatorItem) {
        if let idx = selectedCreators.firstIndex(where: { $0.userId == creator.userId }) {
            selectedCreators.remove(at: idx)
            limitNotice = nil
            return
        }
        guard selectedCreators.count < maxAllowedCreators else {
            limitNotice = String(
                format: t("subscription_hard_limit_reached_format", "已达到单清单 %d 个来源上限，请先移除部分条目。"),
                SubscriptionListLimits.maxSourcesPerList
            )
            return
        }
        limitNotice = nil
        selectedCreators.append(creator)
    }

    private func scheduleUserSearch(for raw: String) {
        searchTask?.cancel()
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        let api = appState.runtime.api
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            let resp = try? await api.searchUsers(word: q)
            guard !Task.isCancelled else { return }
            let mapped = (resp?.userPreviews ?? []).map {
                SubscriptionCreatorItem(
                    userId: $0.user.id,
                    name: $0.user.name,
                    avatarURL: $0.user.profileImageUrls.medium
                )
            }
            await MainActor.run {
                searchResults = mapped
                isSearching = false
            }
        }
    }

    private func loadInitialFollowed() async {
        let rt = appState.runtime
        guard let rawUid = await rt.auth.activeAccount()?.userId,
              let uid = Int(rawUid), uid > 0 else {
            return
        }
        isLoadingFollowed = true
        defer { isLoadingFollowed = false }

        async let pubTask = try? rt.api.getUserFollowing(userId: uid, restrict: "public")
        async let privTask = try? rt.api.getUserFollowing(userId: uid, restrict: "private")
        let (pubResp, privResp) = await (pubTask, privTask)
        guard !Task.isCancelled else { return }

        publicNextURL = pubResp?.nextUrl
        privateNextURL = privResp?.nextUrl

        var merged: [SubscriptionCreatorItem] = []
        var seen: Set<Int> = []
        for preview in (pubResp?.userPreviews ?? []) + (privResp?.userPreviews ?? []) {
            guard seen.insert(preview.user.id).inserted else { continue }
            merged.append(
                SubscriptionCreatorItem(
                    userId: preview.user.id,
                    name: preview.user.name,
                    avatarURL: preview.user.profileImageUrls.medium
                )
            )
        }
        followedCreators = merged
    }

    private func loadMoreFollowed() async {
        guard !isLoadingMoreFollowed else { return }
        isLoadingMoreFollowed = true
        defer { isLoadingMoreFollowed = false }

        let api = appState.runtime.api
        let uid = (await appState.runtime.auth.activeAccount()?.userId).flatMap(Int.init) ?? 0
        var nextItems: [PixivUserPreview] = []
        if let nextPub = publicNextURL, !nextPub.isEmpty {
            if let resp = try? await api.getUserFollowing(userId: uid, restrict: "public", nextURL: nextPub) {
                nextItems.append(contentsOf: resp.userPreviews)
                publicNextURL = resp.nextUrl
            } else {
                publicNextURL = nil
            }
        }
        if let nextPriv = privateNextURL, !nextPriv.isEmpty {
            if let resp = try? await api.getUserFollowing(userId: uid, restrict: "private", nextURL: nextPriv) {
                nextItems.append(contentsOf: resp.userPreviews)
                privateNextURL = resp.nextUrl
            } else {
                privateNextURL = nil
            }
        }
        guard !Task.isCancelled else { return }
        var seen = Set(followedCreators.map(\.userId))
        for preview in nextItems {
            guard seen.insert(preview.user.id).inserted else { continue }
            followedCreators.append(
                SubscriptionCreatorItem(
                    userId: preview.user.id,
                    name: preview.user.name,
                    avatarURL: preview.user.profileImageUrls.medium
                )
            )
        }
    }
}
