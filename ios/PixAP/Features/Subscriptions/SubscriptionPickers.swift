import PixAPCore
import SwiftUI

// MARK: - Tag Picker Sheet (Distinct Categorized Cards + Raw Input First + Bilingual Autocomplete)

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
    @State private var isSelectedExpanded = false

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

    private var recommendationItems: [SubscriptionTagItem] {
        guard !trimmedQuery.isEmpty else { return [] }
        let rawKey = SubscriptionTagItem.canonicalKey(trimmedQuery)
        let exactTr = autocompleteResults.first(where: { $0.id == rawKey })?.displayName
        let rawItem = SubscriptionTagItem(rawName: trimmedQuery, displayName: exactTr)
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
            if selectedTags.count <= 8 {
                isSelectedExpanded = false
            }
            PixAPHaptics.selection()
            return
        }
        guard selectedTags.count < maxSelectableTags else {
            NativeHUD.showError(
                String(
                    format: t("subscription_source_limit_reached", "单个清单最多添加 %d 个标签或作者"),
                    SubscriptionListLimits.maxSourcesPerList
                )
            )
            return
        }
        selectedTags.append(tag)
        PixAPHaptics.selection()
    }

    private func cachedTranslation(for rawName: String) -> String? {
        let cfg = TranslationService.shared.settings.snapshot
        guard cfg.canTranslate else { return nil }
        let key = TranslationCacheStore.cacheKey(
            text: rawName,
            targetLanguage: cfg.targetLanguage,
            sourceTier: cfg.preferredSourceTier
        )
        if case let .positive(val) = TranslationCacheStore.shared.lookupMemorySync(key: key) {
            let cleaned = OpenAICompatibleClient.sanitizeTranslatedOutput(val, original: rawName)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }

    private func resolvedTranslation(for tag: SubscriptionTagItem) -> String? {
        // Keep the exact same tag consistent across Selected & Trending/History on the same screen.
        if let selectedMatch = selectedTags.first(where: { $0.id == tag.id }),
           let tr = selectedMatch.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tr.isEmpty,
           tr.caseInsensitiveCompare(tag.rawName) != .orderedSame {
            return tr
        }
        if let cached = cachedTranslation(for: tag.rawName) {
            return cached
        }
        if let tr = tag.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tr.isEmpty,
           tr.caseInsensitiveCompare(tag.rawName) != .orderedSame {
            return tr
        }
        return nil
    }

    private func chipDisplayLabel(for tag: SubscriptionTagItem) -> String {
        if let tr = resolvedTranslation(for: tag) {
            return "\(tr) · \(tag.rawName)"
        }
        return tag.rawName
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Search bar
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(
                        t("subscription_tag_search_placeholder", "搜索或输入标签"),
                        text: $queryText
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    if isLoadingAutocomplete {
                        ProgressView().controlSize(.mini)
                    }
                    if !queryText.isEmpty {
                        Button { queryText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemFill), in: Capsule())
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                // Search results jump to TOP while searching so selected chips never push results off-screen.
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !trimmedQuery.isEmpty {
                            recommendationsCard
                        }

                        selectedTagsCard

                        let filteredOther = filterLocally(otherListTags)
                        if !filteredOther.isEmpty {
                            tagCategoryCard(
                                title: t("subscription_section_other_lists", "来自其他清单"),
                                symbol: "square.stack.3d.up",
                                tint: .blue,
                                items: filteredOther,
                                emptyText: t("subscription_section_empty", "空")
                            )
                        }

                        let filteredHistory = filterLocally(historyTags)
                        if !filteredHistory.isEmpty {
                            tagCategoryCard(
                                title: t("subscription_section_searched", "搜索历史"),
                                symbol: "clock",
                                tint: .orange,
                                items: filteredHistory,
                                emptyText: t("subscription_section_empty", "空")
                            )
                        }

                        let filteredTrends = filterLocally(trendTags)
                        if !filteredTrends.isEmpty || isLoadingTrends {
                            tagCategoryCard(
                                title: t("subscription_section_trending", "热门标签"),
                                symbol: "flame",
                                tint: .pink,
                                items: filteredTrends,
                                emptyText: isLoadingTrends
                                    ? t("loading", "加载中…")
                                    : t("subscription_section_empty", "空")
                            )
                        }
                    }
                    .padding(16)
                    // Disable implicit SwiftUI layout/frame drift animations when chips wrap or async pools hydrate.
                    .transaction { $0.animation = nil }
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_add_tags_title", "添加标签"))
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
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: queryText) { _, newValue in
            scheduleAutocomplete(for: newValue)
        }
        .task { await loadInitialTagSections() }
        .onDisappear { autocompleteTask?.cancel() }
    }

    private var selectedTagsCard: some View {
        let collapseLimit = 8
        let displayedTags = isSelectedExpanded ? selectedTags : Array(selectedTags.prefix(collapseLimit))
        let hiddenCount = max(0, selectedTags.count - displayedTags.count)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_selected_section", "已选"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                if !selectedTags.isEmpty {
                    Text("\(selectedTags.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }

            if selectedTags.isEmpty {
                Text(t("subscription_selected_empty", "暂未选择"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(displayedTags) { tag in
                        Button { toggleTag(tag) } label: {
                            HStack(spacing: 4) {
                                Text(chipDisplayLabel(for: tag))
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if hiddenCount > 0 {
                        Button { isSelectedExpanded = true } label: {
                            Text("+\(hiddenCount)")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(.secondary)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("expand", "展开"))
                    } else if isSelectedExpanded && selectedTags.count > collapseLimit {
                        Button { isSelectedExpanded = false } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(.secondary)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("collapse", "收起"))
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
        )
    }

    private var recommendationsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_tag_recommendations", "推荐"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().padding(.leading, 14)

            ForEach(Array(recommendationItems.enumerated()), id: \.element.id) { idx, item in
                let isSelected = selectedKeys.contains(item.id)
                let tr = resolvedTranslation(for: item)
                Button { toggleTag(item) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle")
                            .foregroundStyle(isSelected ? Color.accentColor : (idx == 0 ? Color.accentColor : .secondary))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(idx == 0 ? String(format: t("subscription_add_raw_format", "添加「%@」"), item.rawName) : (tr ?? item.rawName))
                                .font(.subheadline.weight(idx == 0 ? .semibold : .regular))
                                .foregroundStyle(.primary)
                            if let tr, idx > 0 {
                                Text(item.rawName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let tr, idx == 0 {
                                Text(tr)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < recommendationItems.count - 1 {
                    Divider().padding(.leading, 40)
                }
            }
        }
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tagCategoryCard(
        title: String,
        symbol: String,
        tint: Color,
        items: [SubscriptionTagItem],
        emptyText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if items.isEmpty {
                Text(emptyText)
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(items) { item in
                        let isSelected = selectedKeys.contains(item.id)
                        Button { toggleTag(item) } label: {
                            HStack(spacing: 4) {
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                Text(chipDisplayLabel(for: item))
                                    .font(.footnote.weight(isSelected ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.14) : Color(uiColor: .tertiarySystemFill),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isSelected ? Color.accentColor.opacity(0.35) : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
        let isDemo = rt.settings.isDemoMode
        let epoch = await SubscriptionPickerCache.shared.currentEpoch()
        let other = (try? rt.subscriptionListStore.tagsFromOtherLists(excludingListId: excludingListId, forAccountKey: accountKey)) ?? []
        let histRaw = (try? rt.tagHistoryStore.all()) ?? []
        let histMapped = SubscriptionList.deduplicatedTags(
            histRaw.map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName.isEmpty ? nil : $0.translatedName) }
        )
        let cachedTrends = await SubscriptionPickerCache.shared.loadTrendTags(
            accountKey: accountKey,
            mode: mode,
            language: language,
            isDemo: isDemo
        )
        await MainActor.run {
            self.otherListTags = other
            self.historyTags = Array(histMapped.prefix(40))
            if let cachedTrends {
                self.trendTags = cachedTrends.tags
                self.isLoadingTrends = false
            } else {
                self.isLoadingTrends = true
            }
        }
        if let cachedTrends, cachedTrends.isFresh {
            return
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
            let deduped = SubscriptionList.deduplicatedTags(trends)
            await SubscriptionPickerCache.shared.saveTrendTags(
                deduped,
                accountKey: accountKey,
                mode: mode,
                language: language,
                isDemo: isDemo,
                expectedEpoch: epoch
            )
            await MainActor.run {
                self.trendTags = deduped
                self.isLoadingTrends = false
            }
        } catch {
            await MainActor.run { self.isLoadingTrends = false }
        }
    }
}

// MARK: - Creator Picker Sheet (Debounced Search + Pure Numeric ID First + Followed Creators Card)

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
    @State private var hasCompleteInitialFollowSnapshot = false
    @State private var followLoadTask: Task<Void, Never>?
    @State private var isSelectedExpanded = false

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
              val > 0 else { return nil }
        return val
    }

    private var selectedIds: Set<Int> {
        Set(selectedCreators.map(\.userId))
    }

    private var filteredFollowed: [SubscriptionCreatorItem] {
        guard !trimmedQuery.isEmpty else { return followedCreators }
        let needle = trimmedQuery.lowercased()
        return followedCreators.filter {
            $0.name.lowercased().contains(needle) || String($0.userId).contains(needle)
        }
    }

    private func toggleCreator(_ creator: SubscriptionCreatorItem) {
        if let idx = selectedCreators.firstIndex(where: { $0.userId == creator.userId }) {
            selectedCreators.remove(at: idx)
            if selectedCreators.count <= 8 {
                isSelectedExpanded = false
            }
            PixAPHaptics.selection()
            return
        }
        guard selectedCreators.count < maxSelectableCreators else {
            NativeHUD.showError(
                String(
                    format: t("subscription_source_limit_reached", "单个清单最多添加 %d 个标签或作者"),
                    SubscriptionListLimits.maxSourcesPerList
                )
            )
            return
        }
        selectedCreators.append(creator)
        PixAPHaptics.selection()
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(
                        t("subscription_creator_search_placeholder", "全站搜索昵称 / ID"),
                        text: $queryText
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    if isSearching {
                        ProgressView().controlSize(.mini)
                    }
                    if !queryText.isEmpty {
                        Button { queryText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(uiColor: .secondarySystemFill), in: Capsule())
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !trimmedQuery.isEmpty {
                            searchResultsCard
                        }

                        selectedCreatorsCard

                        followedCreatorsCard
                    }
                    .padding(16)
                    .transaction { $0.animation = nil }
                }
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(t("subscription_add_creators_title", "添加作者"))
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
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: queryText) { _, newValue in
            scheduleUserSearch(for: newValue)
        }
        .task { await loadFollowedCreators() }
        .onDisappear {
            searchTask?.cancel()
            followLoadTask?.cancel()
        }
    }

    private var selectedCreatorsCard: some View {
        let collapseLimit = 8
        let displayedCreators = isSelectedExpanded ? selectedCreators : Array(selectedCreators.prefix(collapseLimit))
        let hiddenCount = max(0, selectedCreators.count - displayedCreators.count)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_selected_section", "已选"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                if !selectedCreators.isEmpty {
                    Text("\(selectedCreators.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
            }

            if selectedCreators.isEmpty {
                Text(t("subscription_selected_empty", "暂未选择"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            } else {
                PixAPFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(displayedCreators) { creator in
                        Button { toggleCreator(creator) } label: {
                            HStack(spacing: 4) {
                                Text(creator.name)
                                    .font(.footnote.weight(.medium))
                                    .lineLimit(1)
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(Color.accentColor)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    if hiddenCount > 0 {
                        Button { isSelectedExpanded = true } label: {
                            Text("+\(hiddenCount)")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(.secondary)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("expand", "展开"))
                    } else if isSelectedExpanded && selectedCreators.count > collapseLimit {
                        Button { isSelectedExpanded = false } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .foregroundStyle(.secondary)
                                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("collapse", "收起"))
                    }
                }
                .transaction { $0.animation = nil }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
        )
    }

    private var searchResultsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_creator_search_results", "搜索结果"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().padding(.leading, 14)

            if let uid = numericCreatorId {
                let idItem = SubscriptionCreatorItem(userId: uid, name: "ID \(uid)", avatarURL: nil)
                let isSelected = selectedIds.contains(uid)
                Button { toggleCreator(idItem) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "plus.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(String(format: t("subscription_add_creator_by_id", "添加 ID 为 %d 的作者"), uid))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !searchResults.isEmpty {
                    Divider().padding(.leading, 44)
                }
            }

            if searchResults.isEmpty && !isSearching && numericCreatorId == nil {
                Text(t("subscription_creator_search_empty", "未找到匹配作者"))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else {
                ForEach(Array(searchResults.enumerated()), id: \.element.userId) { idx, creator in
                    creatorRow(creator)
                    if idx < searchResults.count - 1 {
                        Divider().padding(.leading, 58)
                    }
                }
            }
        }
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var followedCreatorsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "person.2")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                Text(t("subscription_section_followed_creators", "已关注"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isLoadingFollowed {
                    ProgressView().controlSize(.mini)
                } else if !filteredFollowed.isEmpty {
                    Text("\(filteredFollowed.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().padding(.leading, 14)

            if isGuest {
                Text(t("subscription_creator_login_hint", "登录后可快速选择已关注作者"))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else if filteredFollowed.isEmpty && !isLoadingFollowed {
                Text(t("subscription_section_empty", "空"))
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else {
                ForEach(Array(filteredFollowed.enumerated()), id: \.element.userId) { idx, creator in
                    creatorRow(creator)
                    if idx < filteredFollowed.count - 1 {
                        Divider().padding(.leading, 58)
                    }
                }

                if (publicNextURL?.isEmpty == false) || (privateNextURL?.isEmpty == false) {
                    Divider().padding(.leading, 14)
                    Button {
                        loadMoreFollowedCreators()
                    } label: {
                        HStack {
                            Spacer()
                            if isLoadingMoreFollowed {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(t("load_more", "加载更多"))
                                    .font(.footnote.weight(.medium))
                            }
                            Spacer()
                        }
                        .padding(.vertical, 10)
                    }
                    .disabled(isLoadingMoreFollowed)
                }
            }
        }
        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func creatorRow(_ creator: SubscriptionCreatorItem) -> some View {
        let isSelected = selectedIds.contains(creator.userId)
        return Button { toggleCreator(creator) } label: {
            HStack(spacing: 10) {
                if let avatar = creator.avatarURL, !avatar.isEmpty {
                    SubscriptionRemoteThumbnailView(urlString: avatar, maxPixelDimension: 100)
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                } else {
                    ZStack {
                        Circle().fill(Color(uiColor: .tertiarySystemFill))
                        Image(systemName: "person.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 34, height: 34)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(creator.name)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("ID \(creator.userId)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color(uiColor: .tertiaryLabel))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private func loadFollowedCreators() async {
        let rt = PixAPRuntime.shared
        let isDemo = rt.settings.isDemoMode
        let epoch = await SubscriptionPickerCache.shared.currentEpoch()
        guard let rawUid = await rt.auth.activeAccount()?.userId,
              let uid = Int(rawUid), uid > 0 else {
            await MainActor.run { isGuest = true }
            return
        }
        let accKey = rt.activeAccountKey
        let cached = await SubscriptionPickerCache.shared.loadFollowedCreators(accountKey: accKey, isDemo: isDemo)
        await MainActor.run {
            isGuest = false
            activeFollowUserId = uid
            if let cached {
                self.followedCreators = cached.entry.creators
                self.publicNextURL = cached.entry.publicNextURL
                self.privateNextURL = cached.entry.privateNextURL
                self.hasCompleteInitialFollowSnapshot = true
                self.isLoadingFollowed = false
            } else {
                self.hasCompleteInitialFollowSnapshot = false
                self.isLoadingFollowed = true
            }
        }
        if let cached, cached.isFresh {
            return
        }

        // Fetch public & private following independently so a transient error on one side
        // never caches an empty failure result for 15 minutes or wipes previously cached creators.
        async let pubResult: Result<PixivUserPreviewsResponse, Error> = {
            do { return .success(try await rt.api.getUserFollowing(userId: uid, restrict: "public")) }
            catch { return .failure(error) }
        }()
        async let privResult: Result<PixivUserPreviewsResponse, Error> = {
            do { return .success(try await rt.api.getUserFollowing(userId: uid, restrict: "private")) }
            catch { return .failure(error) }
        }()
        let (pubRes, privRes) = await (pubResult, privResult)
        guard !Task.isCancelled else { return }

        let pubSuccess: PixivUserPreviewsResponse? = {
            if case let .success(v) = pubRes { return v }
            return nil
        }()
        let privSuccess: PixivUserPreviewsResponse? = {
            if case let .success(v) = privRes { return v }
            return nil
        }()
        guard pubSuccess != nil || privSuccess != nil else {
            await MainActor.run { self.isLoadingFollowed = false }
            return
        }

        var merged: [SubscriptionCreatorItem] = []
        for preview in (pubSuccess?.userPreviews ?? []) + (privSuccess?.userPreviews ?? []) {
            merged.append(
                SubscriptionCreatorItem(
                    userId: preview.user.id,
                    name: preview.user.name,
                    avatarURL: preview.user.profileImageUrls.medium
                )
            )
        }
        let fullySucceeded = (pubSuccess != nil && privSuccess != nil)
        let finalCreators = fullySucceeded
            ? SubscriptionList.deduplicatedCreators(merged)
            : SubscriptionList.deduplicatedCreators(merged + (cached?.entry.creators ?? []))
        let resolvedPubNext = pubSuccess != nil ? pubSuccess?.nextUrl : cached?.entry.publicNextURL
        let resolvedPrivNext = privSuccess != nil ? privSuccess?.nextUrl : cached?.entry.privateNextURL

        // Only update the 15-minute fresh cache when BOTH public & private succeeded cleanly.
        if fullySucceeded {
            await SubscriptionPickerCache.shared.saveFollowedCreators(
                finalCreators,
                publicNextURL: resolvedPubNext,
                privateNextURL: resolvedPrivNext,
                accountKey: accKey,
                isDemo: isDemo,
                expectedEpoch: epoch
            )
        }
        await MainActor.run {
            self.publicNextURL = resolvedPubNext
            self.privateNextURL = resolvedPrivNext
            self.followedCreators = finalCreators
            if fullySucceeded {
                self.hasCompleteInitialFollowSnapshot = true
            }
            self.isLoadingFollowed = false
        }
    }

    private func loadMoreFollowedCreators() {
        guard !isLoadingMoreFollowed, let uid = activeFollowUserId else { return }
        let nextPub = publicNextURL
        let nextPriv = privateNextURL
        guard (nextPub?.isEmpty == false) || (nextPriv?.isEmpty == false) else { return }

        isLoadingMoreFollowed = true
        followLoadTask?.cancel()
        followLoadTask = Task {
            let rt = PixAPRuntime.shared
            let api = rt.api
            let accKey = rt.activeAccountKey
            let isDemo = rt.settings.isDemoMode
            let epoch = await SubscriptionPickerCache.shared.currentEpoch()
            var appended: [SubscriptionCreatorItem] = []
            var newPub: String? = nextPub
            var newPriv: String? = nextPriv
            var anySucceeded = false

            if let u = nextPub, !u.isEmpty {
                do {
                    let resp = try await api.getUserFollowing(userId: uid, restrict: "public", nextURL: u)
                    appended.append(contentsOf: resp.userPreviews.map {
                        SubscriptionCreatorItem(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    })
                    newPub = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    anySucceeded = true
                } catch {
                    // Keep `newPub` intact on transient error so the user can retry.
                }
            }
            if let u = nextPriv, !u.isEmpty {
                do {
                    let resp = try await api.getUserFollowing(userId: uid, restrict: "private", nextURL: u)
                    appended.append(contentsOf: resp.userPreviews.map {
                        SubscriptionCreatorItem(userId: $0.user.id, name: $0.user.name, avatarURL: $0.user.profileImageUrls.medium)
                    })
                    newPriv = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    anySucceeded = true
                } catch {
                    // Keep `newPriv` intact on transient error so the user can retry.
                }
            }
            guard !Task.isCancelled else { return }
            let combined = await MainActor.run { () -> [SubscriptionCreatorItem] in
                self.publicNextURL = newPub
                self.privateNextURL = newPriv
                let updated = SubscriptionList.deduplicatedCreators(self.followedCreators + appended)
                self.followedCreators = updated
                self.isLoadingMoreFollowed = false
                return updated
            }
            if anySucceeded && self.hasCompleteInitialFollowSnapshot {
                await SubscriptionPickerCache.shared.saveFollowedCreators(
                    combined,
                    publicNextURL: newPub,
                    privateNextURL: newPriv,
                    accountKey: accKey,
                    isDemo: isDemo,
                    expectedEpoch: epoch
                )
            }
        }
    }
}
