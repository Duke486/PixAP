import PixAPCore
import SwiftUI

// MARK: - Tag Picker Sheet (Custom Raw First + Bilingual Debounced Autocomplete + Sectioned Multi-Select)

struct SubscriptionTagPickerSheet: View {
    let excludingListId: UUID?
    let mode: SubscriptionListMode
    let accountKey: String
    let maxSelectableTags: Int
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    let onCommit: ([SubscriptionTagItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTags: [SubscriptionTagItem]
    @State private var queryText = ""
    @State private var autocompleteResults: [SubscriptionTagItem] = []
    @State private var isLoadingAutocomplete = false
    @State private var autocompleteTask: Task<Void, Never>?

    @State private var otherListTags: [SubscriptionTagItem] = []
    @State private var historyTags: [SubscriptionTagItem] = []
    @State private var trendTags: [SubscriptionTagItem] = []
    @State private var isLoadingTrends = false

    init(
        initialTags: [SubscriptionTagItem],
        excludingListId: UUID?,
        mode: SubscriptionListMode,
        accountKey: String,
        maxSelectableTags: Int,
        language: AppLanguage,
        preferredColorScheme: ColorScheme?,
        onCommit: @escaping ([SubscriptionTagItem]) -> Void
    ) {
        self._selectedTags = State(initialValue: SubscriptionList.deduplicatedTags(initialTags))
        self.excludingListId = excludingListId
        self.mode = mode
        self.accountKey = accountKey
        self.maxSelectableTags = max(0, maxSelectableTags)
        self.language = language
        self.preferredColorScheme = preferredColorScheme
        self.onCommit = onCommit
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var trimmedQuery: String {
        queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var selectedKeys: Set<String> {
        Set(selectedTags.map(\.id))
    }

    /// Always places the user's exact typed string first so pure custom tags/keywords can be added directly.
    private var recommendationItems: [SubscriptionTagItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        let rawItem = SubscriptionTagItem(rawName: trimmedQuery, displayName: nil)
        var out: [SubscriptionTagItem] = [rawItem]
        var seen: Set<String> = [rawItem.id]
        for item in autocompleteResults where seen.insert(item.id).inserted {
            out.append(item)
        }
        return out
    }

    private func filterLocally(_ items: [SubscriptionTagItem]) -> [SubscriptionTagItem] {
        guard !trimmedQuery.isEmpty else { return items }
        let needle = SubscriptionTagItem.canonicalKey(trimmedQuery)
        return items.filter { item in
            SubscriptionTagItem.canonicalKey(item.rawName).contains(needle)
                || (item.displayName.map { SubscriptionTagItem.canonicalKey($0).contains(needle) } ?? false)
        }
    }

    private func toggleTag(_ tag: SubscriptionTagItem) {
        if let idx = selectedTags.firstIndex(where: { $0.id == tag.id }) {
            selectedTags.remove(at: idx)
            PixAPHaptics.selection()
            return
        }
        guard selectedTags.count < maxSelectableTags else {
            NativeHUD.showError(
                t("subscription_source_limit_reached", "单个清单最多添加 \(SubscriptionListLimits.maxSourcesPerList) 个 Tag 或创作者")
            )
            return
        }
        selectedTags.append(tag)
        PixAPHaptics.selection()
    }

    private func bilingualLabel(for tag: SubscriptionTagItem) -> String {
        if let tr = tag.displayName, !tr.isEmpty, tr.caseInsensitiveCompare(tag.rawName) != .orderedSame {
            return "\(tr) · \(tag.rawName)"
        }
        return tag.rawName
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar + capacity indicator
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(
                            t("subscription_tag_search_placeholder", "输入 Tag 或自定义关键词…"),
                            text: $queryText
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        if !queryText.isEmpty {
                            Button {
                                queryText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    HStack {
                        Text(
                            String(
                                format: t("subscription_selected_count_format", "已选 %d / %d"),
                                selectedTags.count,
                                maxSelectableTags
                            )
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(selectedTags.count >= maxSelectableTags ? .red : .secondary)
                        Spacer()
                        Text(t("subscription_tag_bilingual_hint", "推荐显示双语，添加后保存日语原名"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                // Currently selected tags strip
                if !selectedTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(selectedTags) { tag in
                                Button {
                                    toggleTag(tag)
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(bilingualLabel(for: tag))
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .foregroundStyle(.white)
                                    .background(Color.accentColor, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }
                    Divider()
                }

                // Scrollable recommendations & sectioned tag browser
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !trimmedQuery.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Text(t("subscription_tag_recommendations", "推荐 Tag"))
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    if isLoadingAutocomplete {
                                        ProgressView()
                                            .controlSize(.mini)
                                    }
                                }
                                VStack(spacing: 0) {
                                    ForEach(Array(recommendationItems.enumerated()), id: \.element.id) { idx, item in
                                        let isSelected = selectedKeys.contains(item.id)
                                        Button {
                                            toggleTag(item)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                                                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        Text(item.displayName ?? item.rawName)
                                                            .font(.subheadline.weight(idx == 0 ? .semibold : .regular))
                                                            .foregroundStyle(.primary)
                                                        if idx == 0 {
                                                            Text(t("subscription_custom_tag_badge", "自定义原词"))
                                                                .font(.caption2.weight(.medium))
                                                                .foregroundStyle(Color.accentColor)
                                                                .padding(.horizontal, 6)
                                                                .padding(.vertical, 2)
                                                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                                                        }
                                                    }
                                                    if let tr = item.displayName, !tr.isEmpty, tr.caseInsensitiveCompare(item.rawName) != .orderedSame {
                                                        Text(item.rawName)
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                    }
                                                }
                                                Spacer()
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 10)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                        if idx < recommendationItems.count - 1 {
                                            Divider().padding(.leading, 38)
                                        }
                                    }
                                }
                                .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }

                        // Section 1: Tags in other lists
                        tagSection(
                            title: t("subscription_section_other_lists", "在其他清单中"),
                            items: filterLocally(otherListTags),
                            emptyText: t("subscription_section_empty", "空")
                        )

                        // Section 2: Searched history tags
                        tagSection(
                            title: t("subscription_section_searched", "搜索过"),
                            items: filterLocally(historyTags),
                            emptyText: t("subscription_section_empty", "空")
                        )

                        // Section 3: Trending tags (for current mode)
                        tagSection(
                            title: t("subscription_section_trending", "热门"),
                            items: filterLocally(trendTags),
                            emptyText: isLoadingTrends
                                ? t("loading", "加载中…")
                                : t("subscription_section_empty", "空")
                        )
                    }
                    .padding(16)
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_add_tags_title", "添加 Tag"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("cancel", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("done", "完成")) {
                        onCommit(selectedTags)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: queryText) { _, newValue in
            scheduleAutocomplete(for: newValue)
        }
        .task {
            await loadInitialTagSections()
        }
        .onDisappear {
            autocompleteTask?.cancel()
        }
    }

    @ViewBuilder
    private func tagSection(title: String, items: [SubscriptionTagItem], emptyText: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            if items.isEmpty {
                Text(emptyText)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 6)
            } else {
                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(items) { item in
                        let isSelected = selectedKeys.contains(item.id)
                        Button {
                            toggleTag(item)
                        } label: {
                            HStack(spacing: 4) {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                Text(bilingualLabel(for: item))
                                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .foregroundStyle(isSelected ? .white : .primary)
                            .background(
                                isSelected ? Color.accentColor : Color.pixapCardBackground,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.clear : Color(uiColor: .separator).opacity(0.28),
                                        lineWidth: 0.5
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func scheduleAutocomplete(for rawQuery: String) {
        autocompleteTask?.cancel()
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            autocompleteResults = []
            isLoadingAutocomplete = false
            return
        }
        isLoadingAutocomplete = true
        autocompleteTask = Task {
            // Light debounce (250ms) for official bilingual autocomplete while local sections filter immediately.
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let tags = try await PixAPRuntime.shared.api.getSearchAutocomplete(word: q)
                guard !Task.isCancelled else { return }
                let mapped = tags.map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
                await MainActor.run {
                    guard !Task.isCancelled, self.trimmedQuery == q else { return }
                    self.autocompleteResults = SubscriptionList.deduplicatedTags(mapped)
                    self.isLoadingAutocomplete = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard !Task.isCancelled, self.trimmedQuery == q else { return }
                    self.autocompleteResults = []
                    self.isLoadingAutocomplete = false
                }
            }
        }
    }

    private func loadInitialTagSections() async {
        let rt = PixAPRuntime.shared
        let other = (try? rt.subscriptionListStore.tagsFromOtherLists(excludingListId: excludingListId, forAccountKey: accountKey)) ?? []
        let histRaw = (try? rt.tagHistoryStore.all()) ?? []
        let histMapped = SubscriptionList.deduplicatedTags(
            histRaw.map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName.isEmpty ? nil : $0.translatedName) }
        )
        await MainActor.run {
            self.otherListTags = other
            self.historyTags = Array(histMapped.prefix(40))
            self.isLoadingTrends = true
        }

        do {
            let trends: [SubscriptionTagItem]
            if mode == .illust {
                let raw = try await rt.api.getIllustTrendTags()
                trends = raw.map { SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName) }
            } else {
                let raw = try await rt.api.getNovelTrendTags()
                trends = raw.map { SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName) }
            }
            await MainActor.run {
                self.trendTags = SubscriptionList.deduplicatedTags(trends)
                self.isLoadingTrends = false
            }
        } catch {
            await MainActor.run {
                self.isLoadingTrends = false
            }
        }
    }
}

// MARK: - Creator Picker Sheet (Debounced Search + Pure Numeric ID First + Followed Creators Multi-Select)

struct SubscriptionCreatorPickerSheet: View {
    let maxSelectableCreators: Int
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?
    let onCommit: ([SubscriptionCreatorItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCreators: [SubscriptionCreatorItem]
    @State private var queryText = ""
    @State private var searchResults: [SubscriptionCreatorItem] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    @State private var followedCreators: [SubscriptionCreatorItem] = []
    @State private var isLoadingFollowed = false
    @State private var isLoadingMoreFollowed = false
    @State private var isGuest = false
    @State private var activeFollowUserId: Int?
    @State private var publicNextURL: String?
    @State private var privateNextURL: String?
    @State private var followLoadTask: Task<Void, Never>?

    init(
        initialCreators: [SubscriptionCreatorItem],
        maxSelectableCreators: Int,
        language: AppLanguage,
        preferredColorScheme: ColorScheme?,
        onCommit: @escaping ([SubscriptionCreatorItem]) -> Void
    ) {
        self._selectedCreators = State(initialValue: SubscriptionList.deduplicatedCreators(initialCreators))
        self.maxSelectableCreators = max(0, maxSelectableCreators)
        self.language = language
        self.preferredColorScheme = preferredColorScheme
        self.onCommit = onCommit
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var trimmedQuery: String {
        queryText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var numericCreatorId: Int? {
        guard !trimmedQuery.isEmpty,
              trimmedQuery.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
              let val = Int(trimmedQuery),
              val > 0 else {
            return nil
        }
        return val
    }

    private var selectedIds: Set<Int> {
        Set(selectedCreators.map(\.userId))
    }

    private var filteredFollowed: [SubscriptionCreatorItem] {
        guard !trimmedQuery.isEmpty else { return followedCreators }
        let needle = SubscriptionTagItem.canonicalKey(trimmedQuery)
        return followedCreators.filter {
            SubscriptionTagItem.canonicalKey($0.name).contains(needle) || String($0.userId).contains(trimmedQuery)
        }
    }

    private func toggleCreator(_ creator: SubscriptionCreatorItem) {
        if let idx = selectedCreators.firstIndex(where: { $0.userId == creator.userId }) {
            selectedCreators.remove(at: idx)
            PixAPHaptics.selection()
            return
        }
        guard selectedCreators.count < maxSelectableCreators else {
            NativeHUD.showError(
                t("subscription_source_limit_reached", "单个清单最多添加 \(SubscriptionListLimits.maxSourcesPerList) 个 Tag 或创作者")
            )
            return
        }
        selectedCreators.append(creator)
        PixAPHaptics.selection()

        // If added by numeric ID without a resolved display name, enrich asynchronously in background.
        if creator.name == "ID \(creator.userId)" {
            let targetId = creator.userId
            Task {
                if let detail = try? await PixAPRuntime.shared.api.getUserDetail(userId: targetId) {
                    let resolved = SubscriptionCreatorItem(
                        userId: targetId,
                        name: detail.user.name,
                        avatarURL: detail.user.profileImageUrls.medium
                    )
                    await MainActor.run {
                        if let idx = selectedCreators.firstIndex(where: { $0.userId == targetId }) {
                            selectedCreators[idx] = resolved
                        }
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField(
                            t("subscription_creator_search_placeholder", "搜索作者昵称或输入数字 ID…"),
                            text: $queryText
                        )
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        if !queryText.isEmpty {
                            Button {
                                queryText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(uiColor: .secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    HStack {
                        Text(
                            String(
                                format: t("subscription_selected_count_format", "已选 %d / %d"),
                                selectedCreators.count,
                                maxSelectableCreators
                            )
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(selectedCreators.count >= maxSelectableCreators ? .red : .secondary)
                        Spacer()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                if !selectedCreators.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(selectedCreators) { creator in
                                Button {
                                    toggleCreator(creator)
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(creator.name)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .foregroundStyle(.white)
                                    .background(Color.accentColor, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }
                    Divider()
                }

                List {
                    if let numericId = numericCreatorId {
                        Section {
                            let isSelected = selectedIds.contains(numericId)
                            Button {
                                toggleCreator(SubscriptionCreatorItem(userId: numericId, name: "ID \(numericId)"))
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: isSelected ? "checkmark.circle.fill" : "person.badge.plus")
                                        .font(.title3)
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(
                                            String(
                                                format: t("subscription_add_creator_by_id", "添加 ID 为 %d 的作者"),
                                                numericId
                                            )
                                        )
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        Text("ID: \(numericId)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(Color.pixapCardBackground)
                        }
                    }

                    if !trimmedQuery.isEmpty {
                        Section {
                            if isSearching && searchResults.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(t("searching", "搜索中…"))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                                .listRowBackground(Color.pixapCardBackground)
                            } else if searchResults.isEmpty {
                                Text(t("subscription_creator_search_empty", "未找到匹配作者"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .listRowBackground(Color.pixapCardBackground)
                            } else {
                                ForEach(searchResults) { creator in
                                    creatorRow(creator)
                                }
                            }
                        } header: {
                            Text(t("subscription_creator_search_results", "搜索推荐"))
                        }
                    }

                    Section {
                        if isGuest {
                            Text(t("subscription_creator_login_hint", "登录后可从已关注的作者中快速多选"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .listRowBackground(Color.pixapCardBackground)
                        } else if isLoadingFollowed && filteredFollowed.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(t("loading", "加载中…"))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        } else if filteredFollowed.isEmpty {
                            Text(t("subscription_section_empty", "空"))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .listRowBackground(Color.pixapCardBackground)
                        } else {
                            ForEach(filteredFollowed) { creator in
                                creatorRow(creator)
                            }
                            if hasMoreFollowedCreators {
                                Button {
                                    loadMoreFollowedCreators()
                                } label: {
                                    HStack {
                                        Spacer()
                                        if isLoadingMoreFollowed {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Text(t("load_more", "加载更多"))
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(Color.accentColor)
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(isLoadingMoreFollowed)
                                .listRowBackground(Color.pixapCardBackground)
                            }
                        }
                    } header: {
                        Text(t("subscription_section_followed_creators", "已关注的作者"))
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_add_creators_title", "添加作者 / 创作者"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("cancel", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("done", "完成")) {
                        onCommit(selectedCreators)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: queryText) { _, newValue in
            scheduleUserSearch(for: newValue)
        }
        .task {
            await loadFollowedCreators()
        }
        .onDisappear {
            searchTask?.cancel()
            followLoadTask?.cancel()
        }
    }

    @ViewBuilder
    private func creatorRow(_ creator: SubscriptionCreatorItem) -> some View {
        let isSelected = selectedIds.contains(creator.userId)
        Button {
            toggleCreator(creator)
        } label: {
            HStack(spacing: 12) {
                if let avatar = creator.avatarURL, !avatar.isEmpty {
                    SubscriptionRemoteThumbnailView(urlString: avatar, maxPixelDimension: 120)
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                } else {
                    ZStack {
                        Circle().fill(Color.accentColor.opacity(0.14))
                        Image(systemName: "person.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 36, height: 36)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(creator.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("ID: \(creator.userId)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.accentColor : Color(uiColor: .tertiaryLabel))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.pixapCardBackground)
    }

    private func scheduleUserSearch(for rawQuery: String) {
        searchTask?.cancel()
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            // Strict debounce (380ms) so typing never floods `/v1/search/user`.
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            do {
                let resp = try await PixAPRuntime.shared.api.searchUsers(word: q)
                guard !Task.isCancelled else { return }
                let mapped = resp.userPreviews.map {
                    SubscriptionCreatorItem(
                        userId: $0.user.id,
                        name: $0.user.name,
                        avatarURL: $0.user.profileImageUrls.medium
                    )
                }
                await MainActor.run {
                    guard !Task.isCancelled, self.trimmedQuery == q else { return }
                    self.searchResults = SubscriptionList.deduplicatedCreators(mapped)
                    self.isSearching = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard !Task.isCancelled, self.trimmedQuery == q else { return }
                    self.searchResults = []
                    self.isSearching = false
                }
            }
        }
    }

    private var hasMoreFollowedCreators: Bool {
        (publicNextURL?.isEmpty == false) || (privateNextURL?.isEmpty == false)
    }

    private func loadFollowedCreators() async {
        let rt = PixAPRuntime.shared
        let scope = rt.auth.activeScopeSnapshot
        guard let uidStr = scope.userId, let uid = Int(uidStr), uid > 0 else {
            await MainActor.run {
                self.isGuest = !rt.isDemoMode
            }
            if rt.isDemoMode {
                await fetchInitialFollowedPages(userId: 1)
            }
            return
        }
        await MainActor.run {
            self.isGuest = false
            self.activeFollowUserId = uid
        }
        await fetchInitialFollowedPages(userId: uid)
    }

    private func fetchInitialFollowedPages(userId: Int) async {
        await MainActor.run {
            self.isLoadingFollowed = true
            self.activeFollowUserId = userId
        }
        let rt = PixAPRuntime.shared
        var collected: [SubscriptionCreatorItem] = []
        var pubNext: String? = nil
        var privNext: String? = nil

        // Fetch initial pages of BOTH public and private ("悄悄关注") followed creators, honoring cancellation.
        for restrict in ["public", "private"] {
            guard !Task.isCancelled else { break }
            var cursor: String? = nil
            var pages = 0
            while pages < 2, !Task.isCancelled {
                do {
                    let resp = try await rt.api.getUserFollowing(userId: userId, restrict: restrict, nextURL: cursor)
                    guard !Task.isCancelled else { break }
                    let batch = resp.userPreviews.map {
                        SubscriptionCreatorItem(
                            userId: $0.user.id,
                            name: $0.user.name,
                            avatarURL: $0.user.profileImageUrls.medium
                        )
                    }
                    collected.append(contentsOf: batch)
                    pages += 1
                    cursor = (resp.nextUrl?.isEmpty == false && !batch.isEmpty) ? resp.nextUrl : nil
                    if cursor == nil { break }
                } catch {
                    cursor = nil
                    break
                }
            }
            if restrict == "public" {
                pubNext = cursor
            } else {
                privNext = cursor
            }
        }
        guard !Task.isCancelled else { return }
        let deduped = SubscriptionList.deduplicatedCreators(collected)
        await MainActor.run {
            self.followedCreators = deduped
            self.publicNextURL = pubNext
            self.privateNextURL = privNext
            self.isLoadingFollowed = false
        }
    }

    private func loadMoreFollowedCreators() {
        guard !isLoadingMoreFollowed, let uid = activeFollowUserId, hasMoreFollowedCreators else { return }
        isLoadingMoreFollowed = true
        followLoadTask?.cancel()
        let pubCursor = publicNextURL
        let privCursor = privateNextURL
        followLoadTask = Task {
            let rt = PixAPRuntime.shared
            var extra: [SubscriptionCreatorItem] = []
            var nextPub = pubCursor
            var nextPriv = privCursor
            if let pubCursor, !pubCursor.isEmpty, !Task.isCancelled {
                do {
                    let resp = try await rt.api.getUserFollowing(userId: uid, restrict: "public", nextURL: pubCursor)
                    let batch = resp.userPreviews.map {
                        SubscriptionCreatorItem(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    extra.append(contentsOf: batch)
                    nextPub = (resp.nextUrl?.isEmpty == false && !batch.isEmpty) ? resp.nextUrl : nil
                } catch {
                    nextPub = nil
                }
            } else if let privCursor, !privCursor.isEmpty, !Task.isCancelled {
                do {
                    let resp = try await rt.api.getUserFollowing(userId: uid, restrict: "private", nextURL: privCursor)
                    let batch = resp.userPreviews.map {
                        SubscriptionCreatorItem(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    }
                    extra.append(contentsOf: batch)
                    nextPriv = (resp.nextUrl?.isEmpty == false && !batch.isEmpty) ? resp.nextUrl : nil
                } catch {
                    nextPriv = nil
                }
            }
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.followedCreators = SubscriptionList.deduplicatedCreators(self.followedCreators + extra)
                self.publicNextURL = nextPub
                self.privateNextURL = nextPriv
                self.isLoadingMoreFollowed = false
            }
        }
    }
}
