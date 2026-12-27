import AppKit
import PixAPCore
import SwiftUI

// MARK: - Tag Picker Sheet (Distinct Separated Category Cards + Raw Input First + Bilingual Autocomplete)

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
    @State private var isSelectedExpanded = false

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
        _selectedTags = State(initialValue: SubscriptionList.deduplicatedTags(initialTags))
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

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }

    private var subtleBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            searchFieldRow

            if let limitNotice {
                Text(limitNotice)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !trimmedSearch.isEmpty {
                        recommendationsCard
                    }

                    selectedTagsCard

                    let otherItems = filteredPool(otherListTags)
                    if !otherItems.isEmpty {
                        tagPoolCard(
                            title: t("subscription_section_other_lists", "来自其他清单"),
                            symbol: "square.stack.3d.up",
                            tint: .blue,
                            items: otherItems,
                            emptyText: t("subscription_section_empty", "空")
                        )
                    }
                    let histItems = filteredPool(searchedTags)
                    if !histItems.isEmpty {
                        tagPoolCard(
                            title: t("subscription_section_searched", "搜索历史"),
                            symbol: "clock",
                            tint: .orange,
                            items: histItems,
                            emptyText: t("subscription_section_empty", "空")
                        )
                    }
                    let trendItems = filteredPool(trendingTags)
                    if !trendItems.isEmpty || isLoadingTrending {
                        tagPoolCard(
                            title: t("subscription_section_trending", "热门标签"),
                            symbol: "flame",
                            tint: .pink,
                            items: trendItems,
                            emptyText: isLoadingTrending
                                ? t("loading", "加载中…")
                                : t("subscription_section_empty", "空")
                        )
                    }
                }
                .padding(16)
                .transaction { $0.animation = nil }
            }
        }
        .frame(width: 540, height: 580)
        .task {
            loadLocalPools()
            await loadTrendingTags()
        }
        .onChange(of: searchText) { _, next in
            scheduleAutocomplete(for: next)
        }
        .onDisappear { autocompleteTask?.cancel() }
    }

    private var headerBar: some View {
        HStack {
            Text(t("subscription_add_tags_title", "添加标签"))
                .font(.headline)
            Spacer()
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
            TextField(t("subscription_tag_search_placeholder", "搜索或输入标签"), text: $searchText)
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
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectedTagsCard: some View {
        let collapseLimit = 8
        let displayed = isSelectedExpanded ? selectedTags : Array(selectedTags.prefix(collapseLimit))
        let hiddenCount = max(0, selectedTags.count - displayed.count)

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
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
            }

            if selectedTags.isEmpty {
                Text(t("subscription_selected_empty", "暂未选择"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(displayed) { tag in
                        HStack(spacing: 5) {
                            Text(tagDisplayLabel(tag))
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Button {
                                selectedTags.removeAll { $0.id == tag.id }
                                if selectedTags.count <= collapseLimit {
                                    isSelectedExpanded = false
                                }
                                limitNotice = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    if hiddenCount > 0 {
                        Button { isSelectedExpanded = true } label: {
                            Text("+\(hiddenCount)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(.secondary)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("expand", "展开"))
                    } else if isSelectedExpanded && selectedTags.count > collapseLimit {
                        Button { isSelectedExpanded = false } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(.secondary)
                                .background(Color.primary.opacity(0.08), in: Capsule())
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
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor.opacity(0.30), lineWidth: 1))
    }

    private var recommendationsCard: some View {
        let rawKey = SubscriptionTagItem.canonicalKey(trimmedSearch)
        let exactMatchTranslation = autocompleteTags
            .first(where: { SubscriptionTagItem.canonicalKey($0.name) == rawKey })?
            .translatedName
        let rawItem = SubscriptionTagItem(rawName: trimmedSearch, displayName: exactMatchTranslation)
        let suggestions = SubscriptionList.deduplicatedTags(
            autocompleteTags.map { SubscriptionTagItem(rawName: $0.name, displayName: $0.translatedName) }
        ).filter { $0.id != rawItem.id }
        let allItems = [rawItem] + suggestions

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Text(t("subscription_tag_recommendations", "推荐"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().opacity(0.4)

            ForEach(Array(allItems.enumerated()), id: \.element.id) { idx, item in
                let selected = isSelected(item)
                let tr = resolvedTranslation(for: item)
                Button { toggle(item) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                            .foregroundStyle(selected || idx == 0 ? Color.accentColor : Color.secondary)
                        VStack(alignment: .leading, spacing: 1) {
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
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < allItems.count - 1 {
                    Divider().opacity(0.35).padding(.leading, 38)
                }
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func tagPoolCard(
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
                Spacer()
                if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            if items.isEmpty {
                Text(emptyText)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(items) { tag in
                        let selected = isSelected(tag)
                        Button { toggle(tag) } label: {
                            HStack(spacing: 4) {
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 9.5, weight: .bold))
                                }
                                Text(tagDisplayLabel(tag))
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? Color.accentColor : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                selected ? Color.accentColor.opacity(0.14) : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        selected ? Color.accentColor.opacity(0.35) : Color.clear,
                                        lineWidth: 0.75
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func resolvedTranslation(for item: SubscriptionTagItem) -> String? {
        if let selectedMatch = selectedTags.first(where: { $0.id == item.id }),
           let tr = selectedMatch.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tr.isEmpty,
           tr.caseInsensitiveCompare(item.rawName) != .orderedSame {
            return tr
        }
        if let cached = MacTranslatedText.cachedSync(item.rawName) {
            return cached
        }
        if let tr = item.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !tr.isEmpty,
           tr.caseInsensitiveCompare(item.rawName) != .orderedSame {
            return tr
        }
        return nil
    }

    private func isSelected(_ item: SubscriptionTagItem) -> Bool {
        selectedTags.contains { $0.id == item.id }
    }

    private func toggle(_ item: SubscriptionTagItem) {
        if let idx = selectedTags.firstIndex(where: { $0.id == item.id }) {
            selectedTags.remove(at: idx)
            if selectedTags.count <= 8 {
                isSelectedExpanded = false
            }
            limitNotice = nil
            return
        }
        guard selectedTags.count < maxAllowedTags else {
            limitNotice = String(
                format: t("subscription_source_limit_reached", "单个清单最多添加 %d 个标签或作者"),
                SubscriptionListLimits.maxSourcesPerList
            )
            return
        }
        limitNotice = nil
        selectedTags.append(item)
    }

    private func tagDisplayLabel(_ item: SubscriptionTagItem) -> String {
        if let tr = resolvedTranslation(for: item) {
            return "\(tr) · \(item.rawName)"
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
        let rt = appState.runtime
        let accKey = rt.activeAccountKey
        let isDemo = rt.settings.isDemoMode
        let epoch = await SubscriptionPickerCache.shared.currentEpoch()
        if let cached = await SubscriptionPickerCache.shared.loadTrendTags(
            accountKey: accKey,
            mode: mode,
            language: lang,
            isDemo: isDemo
        ) {
            trendingTags = cached.tags
            isLoadingTrending = false
            if cached.isFresh { return }
        } else {
            isLoadingTrending = true
        }
        defer { isLoadingTrending = false }
        do {
            let fetched: [SubscriptionTagItem]
            if mode == .novel {
                let res = try await rt.api.getNovelTrendTags()
                fetched = res.map { SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName) }
            } else {
                let res = try await rt.api.getIllustTrendTags()
                fetched = res.map { SubscriptionTagItem(rawName: $0.tag, displayName: $0.translatedName) }
            }
            let deduped = SubscriptionList.deduplicatedTags(fetched)
            await SubscriptionPickerCache.shared.saveTrendTags(
                deduped,
                accountKey: accKey,
                mode: mode,
                language: lang,
                isDemo: isDemo,
                expectedEpoch: epoch
            )
            trendingTags = deduped
        } catch {
            if trendingTags.isEmpty {
                trendingTags = []
            }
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
                guard !Task.isCancelled, self.trimmedSearch == q else { return }
                autocompleteTags = tags
                isLoadingAutocomplete = false
            }
        }
    }
}

// MARK: - Creator Picker Sheet (Debounced Search + Numeric ID First + Followed Card)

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
    @State private var hasCompleteInitialFollowSnapshot = false
    @State private var publicNextURL: String?
    @State private var privateNextURL: String?
    @State private var isLoadingFollowed = false
    @State private var isLoadingMoreFollowed = false
    @State private var isGuest = false
    @State private var loadMoreTask: Task<Void, Never>?
    @State private var limitNotice: String?
    @State private var isSelectedExpanded = false

    init(
        initialCreators: [SubscriptionCreatorItem],
        currentTagCount: Int,
        onCommit: @escaping ([SubscriptionCreatorItem]) -> Void
    ) {
        self.initialCreators = initialCreators
        self.currentTagCount = currentTagCount
        self.onCommit = onCommit
        _selectedCreators = State(initialValue: SubscriptionList.deduplicatedCreators(initialCreators))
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

    private var cardSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor)
    }

    private var subtleBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.07)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            searchFieldRow

            if let limitNotice {
                Text(limitNotice)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !trimmedSearch.isEmpty {
                        searchResultsCard
                    }

                    selectedCreatorsCard

                    followedCard
                }
                .padding(16)
                .transaction { $0.animation = nil }
            }
        }
        .frame(width: 540, height: 580)
        .task { await loadInitialFollowed() }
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
            Text(t("subscription_add_creators_title", "添加作者"))
                .font(.headline)
            Spacer()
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
            TextField(t("subscription_creator_search_placeholder", "全站搜索昵称 / ID"), text: $searchText)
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
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectedCreatorsCard: some View {
        let collapseLimit = 8
        let displayed = isSelectedExpanded ? selectedCreators : Array(selectedCreators.prefix(collapseLimit))
        let hiddenCount = max(0, selectedCreators.count - displayed.count)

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
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                }
            }

            if selectedCreators.isEmpty {
                Text(t("subscription_selected_empty", "暂未选择"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                MacFlowLayout(horizontalSpacing: 7, verticalSpacing: 7) {
                    ForEach(displayed) { creator in
                        HStack(spacing: 5) {
                            Text(creator.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Button {
                                selectedCreators.removeAll { $0.userId == creator.userId }
                                if selectedCreators.count <= collapseLimit {
                                    isSelectedExpanded = false
                                }
                                limitNotice = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }

                    if hiddenCount > 0 {
                        Button { isSelectedExpanded = true } label: {
                            Text("+\(hiddenCount)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(.secondary)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("expand", "展开"))
                    } else if isSelectedExpanded && selectedCreators.count > collapseLimit {
                        Button { isSelectedExpanded = false } label: {
                            Image(systemName: "chevron.up")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .foregroundStyle(.secondary)
                                .background(Color.primary.opacity(0.08), in: Capsule())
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
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.accentColor.opacity(0.30), lineWidth: 1))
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

            Divider().opacity(0.4)

            if let uid = numericUserId {
                let idCreator = SubscriptionCreatorItem(userId: uid, name: "ID \(uid)", avatarURL: nil)
                let selected = isSelected(uid)
                Button { toggle(idCreator) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        Text(String(format: t("subscription_add_creator_by_id", "添加 ID 为 %d 的作者"), uid))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if !searchResults.isEmpty {
                    Divider().opacity(0.35).padding(.leading, 42)
                }
            }

            if searchResults.isEmpty && !isSearching && numericUserId == nil {
                Text(t("subscription_creator_search_empty", "未找到匹配作者"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else {
                ForEach(Array(searchResults.enumerated()), id: \.element.userId) { idx, creator in
                    creatorRow(creator)
                    if idx < searchResults.count - 1 {
                        Divider().opacity(0.35).padding(.leading, 54)
                    }
                }
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private var followedCard: some View {
        let filtered: [SubscriptionCreatorItem] = {
            guard !trimmedSearch.isEmpty else { return followedCreators }
            let q = trimmedSearch.lowercased()
            return followedCreators.filter {
                $0.name.lowercased().contains(q) || String($0.userId).contains(q)
            }
        }()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "person.2")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                Text(t("subscription_section_followed_creators", "已关注"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if isLoadingFollowed {
                    ProgressView().controlSize(.mini)
                } else if !filtered.isEmpty {
                    Text("\(filtered.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Divider().opacity(0.4)

            if isGuest {
                Text(t("subscription_creator_login_hint", "登录后可快速选择已关注作者"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else if filtered.isEmpty && !isLoadingFollowed {
                Text(t("subscription_section_empty", "空"))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(14)
            } else {
                ForEach(Array(filtered.enumerated()), id: \.element.userId) { idx, creator in
                    creatorRow(creator)
                    if idx < filtered.count - 1 {
                        Divider().opacity(0.35).padding(.leading, 54)
                    }
                }

                if publicNextURL != nil || privateNextURL != nil {
                    Divider().opacity(0.35)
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
                        .buttonStyle(.borderless)
                        .font(.caption.weight(.medium))
                        .disabled(isLoadingMoreFollowed)
                        .padding(.vertical, 8)
                        Spacer()
                    }
                }
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(subtleBorder, lineWidth: 0.75))
    }

    private func creatorRow(_ creator: SubscriptionCreatorItem) -> some View {
        let selected = isSelected(creator.userId)
        return Button { toggle(creator) } label: {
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
                .frame(width: 32, height: 32)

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
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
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
            if selectedCreators.count <= 8 {
                isSelectedExpanded = false
            }
            limitNotice = nil
            return
        }
        guard selectedCreators.count < maxAllowedCreators else {
            limitNotice = String(
                format: t("subscription_source_limit_reached", "单个清单最多添加 %d 个标签或作者"),
                SubscriptionListLimits.maxSourcesPerList
            )
            return
        }
        limitNotice = nil
        selectedCreators.append(creator)
        if creator.avatarURL == nil && creator.name == "ID \(creator.userId)" {
            let targetUid = creator.userId
            let api = appState.runtime.api
            Task {
                guard let detail = try? await api.getUserDetail(userId: targetUid) else { return }
                let enriched = SubscriptionCreatorItem(
                    userId: detail.user.id,
                    name: detail.user.name,
                    avatarURL: detail.user.profileImageUrls.medium
                )
                await MainActor.run {
                    if let idx = selectedCreators.firstIndex(where: { $0.userId == targetUid }) {
                        selectedCreators[idx] = enriched
                    }
                }
            }
        }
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
            let mapped = SubscriptionList.deduplicatedCreators(
                (resp?.userPreviews ?? []).map {
                    SubscriptionCreatorItem(
                        userId: $0.user.id,
                        name: $0.user.name,
                        avatarURL: $0.user.profileImageUrls.medium
                    )
                }
            )
            await MainActor.run {
                guard !Task.isCancelled, self.trimmedSearch == q else { return }
                searchResults = mapped
                isSearching = false
            }
        }
    }

    private func loadInitialFollowed() async {
        let rt = appState.runtime
        let isDemo = rt.settings.isDemoMode
        let epoch = await SubscriptionPickerCache.shared.currentEpoch()
        guard let rawUid = await rt.auth.activeAccount()?.userId,
              let uid = Int(rawUid), uid > 0 else {
            isGuest = true
            return
        }
        isGuest = false
        let accKey = rt.activeAccountKey
        let cached = await SubscriptionPickerCache.shared.loadFollowedCreators(accountKey: accKey, isDemo: isDemo)
        if let cached {
            followedCreators = cached.entry.creators
            publicNextURL = cached.entry.publicNextURL
            privateNextURL = cached.entry.privateNextURL
            hasCompleteInitialFollowSnapshot = true
            isLoadingFollowed = false
            if cached.isFresh { return }
        } else {
            hasCompleteInitialFollowSnapshot = false
            isLoadingFollowed = true
        }
        defer { isLoadingFollowed = false }

        async let pubTask: Result<PixivUserPreviewsResponse, Error> = {
            do { return .success(try await rt.api.getUserFollowing(userId: uid, restrict: "public")) }
            catch { return .failure(error) }
        }()
        async let privTask: Result<PixivUserPreviewsResponse, Error> = {
            do { return .success(try await rt.api.getUserFollowing(userId: uid, restrict: "private")) }
            catch { return .failure(error) }
        }()
        let (pubRes, privRes) = await (pubTask, privTask)
        guard !Task.isCancelled else { return }

        let pubResp: PixivUserPreviewsResponse? = {
            if case let .success(v) = pubRes { return v }
            return nil
        }()
        let privResp: PixivUserPreviewsResponse? = {
            if case let .success(v) = privRes { return v }
            return nil
        }()
        guard pubResp != nil || privResp != nil else { return }

        var merged: [SubscriptionCreatorItem] = []
        for preview in (pubResp?.userPreviews ?? []) + (privResp?.userPreviews ?? []) {
            merged.append(
                SubscriptionCreatorItem(
                    userId: preview.user.id,
                    name: preview.user.name,
                    avatarURL: preview.user.profileImageUrls.medium
                )
            )
        }
        let fullySucceeded = (pubResp != nil && privResp != nil)
        let finalCreators = fullySucceeded
            ? SubscriptionList.deduplicatedCreators(merged)
            : SubscriptionList.deduplicatedCreators(merged + (cached?.entry.creators ?? []))
        let resolvedPubNext = pubResp != nil ? pubResp?.nextUrl : cached?.entry.publicNextURL
        let resolvedPrivNext = privResp != nil ? privResp?.nextUrl : cached?.entry.privateNextURL

        publicNextURL = resolvedPubNext
        privateNextURL = resolvedPrivNext
        followedCreators = finalCreators
        if fullySucceeded {
            hasCompleteInitialFollowSnapshot = true
            await SubscriptionPickerCache.shared.saveFollowedCreators(
                finalCreators,
                publicNextURL: resolvedPubNext,
                privateNextURL: resolvedPrivNext,
                accountKey: accKey,
                isDemo: isDemo,
                expectedEpoch: epoch
            )
        }
    }

    private func loadMoreFollowed() async {
        guard !isLoadingMoreFollowed else { return }
        isLoadingMoreFollowed = true
        defer { isLoadingMoreFollowed = false }

        let rt = appState.runtime
        let api = rt.api
        let accKey = rt.activeAccountKey
        let isDemo = rt.settings.isDemoMode
        let epoch = await SubscriptionPickerCache.shared.currentEpoch()
        let uid = (await rt.auth.activeAccount()?.userId).flatMap(Int.init) ?? 0
        var nextItems: [PixivUserPreview] = []
        var anySucceeded = false
        if let nextPub = publicNextURL, !nextPub.isEmpty {
            do {
                let resp = try await api.getUserFollowing(userId: uid, restrict: "public", nextURL: nextPub)
                nextItems.append(contentsOf: resp.userPreviews)
                publicNextURL = resp.nextUrl
                anySucceeded = true
            } catch {
                // Keep `publicNextURL` intact on transient error so user can retry.
            }
        }
        if let nextPriv = privateNextURL, !nextPriv.isEmpty {
            do {
                let resp = try await api.getUserFollowing(userId: uid, restrict: "private", nextURL: nextPriv)
                nextItems.append(contentsOf: resp.userPreviews)
                privateNextURL = resp.nextUrl
                anySucceeded = true
            } catch {
                // Keep `privateNextURL` intact on transient error so user can retry.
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
        if anySucceeded && hasCompleteInitialFollowSnapshot {
            await SubscriptionPickerCache.shared.saveFollowedCreators(
                followedCreators,
                publicNextURL: publicNextURL,
                privateNextURL: privateNextURL,
                accountKey: accKey,
                isDemo: isDemo,
                expectedEpoch: epoch
            )
        }
    }
}
