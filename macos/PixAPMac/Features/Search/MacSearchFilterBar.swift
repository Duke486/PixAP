import AppKit
import PixAPCore
import SwiftUI

/// Search domain selector embedded inside the unified search capsule.
enum MacSearchScope: String, CaseIterable, Identifiable, Hashable, Sendable {
    case illust, manga, novel, artist
    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .illust: return "paintbrush"
        case .manga: return "book.pages"
        case .novel: return "text.book.closed"
        case .artist: return "person.crop.circle"
        }
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust: return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .artist: return PixAPL10n.text("home_tab_artists", language: language, fallback: "画师")
        }
    }
}

/// Sort modes exposed in the post-search filter bar (`按热门 / 按最新 / 按最旧`).
enum MacSearchSortOption: String, CaseIterable, Identifiable, Hashable, Sendable {
    case hot = "estimated"
    case newest = "date_desc"
    case oldest = "date_asc"
    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .hot: return PixAPL10n.text("search_sort_hot", language: language, fallback: "按热门")
        case .newest: return PixAPL10n.text("search_sort_newest", language: language, fallback: "按最新")
        case .oldest: return PixAPL10n.text("search_sort_oldest", language: language, fallback: "按最旧")
        }
    }

    init(storedSort: String) {
        switch storedSort {
        case "date_asc": self = .oldest
        case "estimated", "popular_desc": self = .hot
        default: self = .newest
        }
    }
}

/// Unified post-search filter state persisted optionally via `AppSettingsStore.searchFilterPreferences`.
// 用户决策：搜索页采用紧凑 AI 三态下拉（0 = 全部（含AI），1 = 只看手绘 -> API search_ai_type=0，2 = 只看AI -> API search_ai_type=1 + 客户端多维过滤），并恢复 users入り 胶囊与去重筛选菜单。
struct MacSearchFilterState: Equatable, Sendable {
    static let starPresets: [Int] = [0, 100, 500, 1000, 5000, 10000, 30000, 50000]

    var sort: MacSearchSortOption = .newest
    var starValue: Int = 0
    /// `0` = 全部（含AI）(API `1`), `1` = 只看手绘 (API `0` + `!isAI`), `2` = 只看AI (API `1` + `isAI`).
    var searchAIType: Int = 0
    var searchTarget: String = "partial_match_for_tags"
    /// `0` = 全部, `1` = 仅动图, `2` = 排除动图 (illust scope only).
    var ugoiraFilter: Int = 0
    var rememberSelection: Bool = false

    var hasActiveModifiers: Bool {
        sort != .newest || starValue != 0 || searchAIType != 0
            || searchTarget != "partial_match_for_tags" || ugoiraFilter != 0
    }

    mutating func reset() {
        sort = .newest; starValue = 0; searchAIType = 0
        searchTarget = "partial_match_for_tags"; ugoiraFilter = 0
    }

    static func load(from settings: AppSettingsStore) -> MacSearchFilterState {
        let prefs = settings.searchFilterPreferences
        guard prefs.rememberSelection else { return MacSearchFilterState() }
        return MacSearchFilterState(
            sort: MacSearchSortOption(storedSort: prefs.sort),
            starValue: 0,
            searchAIType: (0...2).contains(prefs.searchAIType) ? prefs.searchAIType : 0,
            searchTarget: prefs.searchTarget.isEmpty ? "partial_match_for_tags" : prefs.searchTarget,
            ugoiraFilter: (0...2).contains(prefs.ugoiraFilter) ? prefs.ugoiraFilter : 0,
            rememberSelection: true
        )
    }

    func persist(to settings: AppSettingsStore) {
        if rememberSelection {
            settings.searchFilterPreferences = SearchFilterPreferences(
                rememberSelection: true, sort: sort.rawValue,
                searchTarget: searchTarget, ugoiraFilter: ugoiraFilter, searchAIType: searchAIType
            )
        } else {
            settings.searchFilterPreferences = SearchFilterPreferences(rememberSelection: false)
        }
    }
}

/// Post-search horizontal filter bar rendered ONLY when a search query is active.
struct MacSearchFilterBar: View {
    @Environment(\.colorScheme) private var colorScheme

    let scope: MacSearchScope
    let language: AppLanguage
    @Binding var filter: MacSearchFilterState
    let onFilterChanged: () -> Void

    var body: some View {
        MacHorizontalScrollView(stepWidth: 240, showsIndicators: false) {
            HStack(spacing: 8) {
                sortMenu
                starMenu
                aiFilterMenu
                extraFilterMenu

                if filter.hasActiveModifiers {
                    Button {
                        filter.reset()
                        onFilterChanged()
                    } label: {
                        Label(PixAPL10n.text("reset", language: language, fallback: "重置"), systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(MacSearchSortOption.allCases) { option in
                menuCheckItem(option.title(language: language), selected: filter.sort == option) {
                    guard filter.sort != option else { return }
                    filter.sort = option; onFilterChanged()
                }
            }
        } label: {
            filterCapsuleLabel(icon: "arrow.up.arrow.down", title: filter.sort.title(language: language), isActive: filter.sort != .newest)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var starMenu: some View {
        Menu {
            ForEach(MacSearchFilterState.starPresets, id: \.self) { count in
                let label = count == 0 ? PixAPL10n.text("unlimited", language: language, fallback: "不限") : "\(count)users入り"
                menuCheckItem(label, selected: filter.starValue == count) {
                    guard filter.starValue != count else { return }
                    filter.starValue = count; onFilterChanged()
                }
            }
        } label: {
            filterCapsuleLabel(icon: "sparkles", title: filter.starValue > 0 ? "\(filter.starValue)users入り" : "users入り", isActive: filter.starValue > 0)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var aiFilterMenu: some View {
        Menu {
            ForEach(0..<3, id: \.self) { state in
                menuCheckItem(aiOptionTitle(state), selected: filter.searchAIType == state) {
                    guard filter.searchAIType != state else { return }
                    filter.searchAIType = state; onFilterChanged()
                }
            }
        } label: {
            filterCapsuleLabel(icon: "cpu", title: aiOptionTitle(filter.searchAIType), isActive: filter.searchAIType != 0)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var extraFilterMenu: some View {
        let hasExtra = filter.searchTarget != "partial_match_for_tags"
            || (scope == .illust && filter.ugoiraFilter != 0) || filter.rememberSelection
        return Menu {
            Section(PixAPL10n.text("search_match_scope", language: language, fallback: "匹配范围")) {
                menuCheckItem(PixAPL10n.text("search_match_partial_tags", language: language, fallback: "标签部分一致"), selected: filter.searchTarget == "partial_match_for_tags") {
                    filter.searchTarget = "partial_match_for_tags"; onFilterChanged()
                }
                menuCheckItem(PixAPL10n.text("search_match_exact_tags", language: language, fallback: "标签完全一致"), selected: filter.searchTarget == "exact_match_for_tags") {
                    filter.searchTarget = "exact_match_for_tags"; onFilterChanged()
                }
                let tcTitle = scope == .novel
                    ? PixAPL10n.text("search_match_title_caption_body", language: language, fallback: "标题、简介与正文")
                    : PixAPL10n.text("search_match_title_caption", language: language, fallback: "标题与简介")
                menuCheckItem(tcTitle, selected: filter.searchTarget == "title_and_caption") {
                    filter.searchTarget = "title_and_caption"; onFilterChanged()
                }
            }
            if scope == .illust {
                Section(PixAPL10n.text("search_ugoira_filter", language: language, fallback: "动图筛选")) {
                    menuCheckItem(PixAPL10n.text("all", language: language, fallback: "全部"), selected: filter.ugoiraFilter == 0) {
                        filter.ugoiraFilter = 0; onFilterChanged()
                    }
                    menuCheckItem(PixAPL10n.text("search_ugoira_only", language: language, fallback: "仅动图"), selected: filter.ugoiraFilter == 1) {
                        filter.ugoiraFilter = 1; onFilterChanged()
                    }
                    menuCheckItem(PixAPL10n.text("search_ugoira_exclude", language: language, fallback: "排除动图"), selected: filter.ugoiraFilter == 2) {
                        filter.ugoiraFilter = 2; onFilterChanged()
                    }
                }
            }
            Divider()
            menuCheckItem(PixAPL10n.text("search_remember_filters", language: language, fallback: "记住当前筛选条件"), selected: filter.rememberSelection) {
                filter.rememberSelection.toggle(); onFilterChanged()
            }
            Button(role: .destructive) {
                filter.reset(); onFilterChanged()
            } label: {
                Label(PixAPL10n.text("search_reset_default_filters", language: language, fallback: "恢复默认筛选"), systemImage: "arrow.counterclockwise")
            }
        } label: {
            filterCapsuleLabel(icon: "line.3.horizontal.decrease.circle", title: PixAPL10n.text("filter", language: language, fallback: "筛选"), isActive: hasExtra)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private func menuCheckItem(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func aiOptionTitle(_ value: Int) -> String {
        switch value {
        case 1: return PixAPL10n.text("search_ai_hand_drawn", language: language, fallback: "隐藏AI")
        case 2: return PixAPL10n.text("search_ai_only", language: language, fallback: "仅限AI")
        default: return PixAPL10n.text("search_ai_all", language: language, fallback: "全部（含AI）")
        }
    }

    private func filterCapsuleLabel(icon: String, title: String, isActive: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.caption.weight(.semibold))
            Text(title).font(.caption.weight(.semibold)).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
        }
        .foregroundStyle(isActive ? Color.white : Color.primary)
        .padding(.horizontal, 11).padding(.vertical, 6)
        .contentShape(Capsule())
        .glassEffect(
            isActive ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
            in: .capsule
        )
    }
}

/// SwiftUI bridge around `MacHolidayCardOverlayNSView` for SwiftUI cards such as Trending Tags.
private struct MacSwiftUIHolidayCardOverlay: NSViewRepresentable {
    let image: NSImage?
    let illustId: Int
    let isR18Artwork: Bool
    let festival: HolidayFestival?
    let isDemoMode: Bool

    func makeNSView(context: Context) -> MacHolidayCardOverlayNSView {
        MacHolidayCardOverlayNSView(frame: .zero)
    }

    func updateNSView(_ nsView: MacHolidayCardOverlayNSView, context: Context) {
        if let image, let festival {
            nsView.configure(
                image: image,
                illustId: illustId,
                isR18Artwork: isR18Artwork,
                festival: festival,
                isDemoMode: isDemoMode
            )
        } else {
            nsView.reset()
        }
    }
}

/// Visual card rendered in the pre-search Trending Tags grid.
struct MacSearchTrendTagCard: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let tag: String
    let translated: String?
    let coverURL: String
    var illustId: Int? = nil
    var isR18Artwork: Bool = false
    var filterDecision: ContentFilterDecision = .show
    var filterSeed: Int = 0
    let onTap: () -> Void

    @State private var loadedCoverRevision: Int = 0

    private static func stableCacheId(for tag: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in tag.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash & 0x3FFF_FFFF) + 900_000_000
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = loadedCoverRevision
        let cleanedTranslated = translated?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasPixivTranslation = !cleanedTranslated.isEmpty
            && cleanedTranslated.caseInsensitiveCompare(tag) != .orderedSame
        let activeHoliday: HolidayFestival? = (filterDecision == .show) ? appState.runtime.settings.activeHoliday() : nil
        let cachedCover: NSImage? = (!coverURL.isEmpty && activeHoliday != nil)
            ? MacImageLoaderCache.shared.cachedImage(for: coverURL, maxPixelSize: 560, isDemoMode: appState.isDemoMode)
            : nil

        Button(action: onTap) {
            Color.clear
                .frame(height: 162)
                .frame(maxWidth: .infinity)
                .overlay {
                    if filterDecision == .replace {
                        Color.clear
                    } else if !coverURL.isEmpty {
                        MacAsyncImageView(urlString: coverURL, maxPixelSize: 560, contentMode: .fill) { _ in
                            loadedCoverRevision &+= 1
                        }
                    } else {
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.32), Color.accentColor.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
                .overlay {
                    if activeHoliday != nil {
                        MacSwiftUIHolidayCardOverlay(
                            image: cachedCover,
                            illustId: illustId ?? Self.stableCacheId(for: coverURL.isEmpty ? tag : coverURL),
                            isR18Artwork: isR18Artwork,
                            festival: activeHoliday,
                            isDemoMode: appState.isDemoMode
                        )
                        .allowsHitTesting(false)
                    }
                }
                .clipped()
                .macContentFilterOverlay(decision: filterDecision, seed: filterSeed)
                .overlay(alignment: .bottomLeading) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(
                            colors: [.clear, .black.opacity(0.28), .black.opacity(0.80)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            if hasPixivTranslation {
                                Text("#\(cleanedTranslated)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(tag)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(1)
                            } else {
                                MacTranslatedText(tag, prefix: "#", priority: .normal, context: .none, debounceMs: 30)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                        }
                        .padding(12)
                    }
                    .allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        .help("#\(tag)")
    }
}

/// Auto-sized search history & autocomplete popover (capped at `maxHeight: 340`).
struct MacSearchSuggestionsPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredRowKey: String?

    let inputText: String
    let language: AppLanguage
    let autocompleteTags: [PixivTag]
    let historyItems: [TagHistoryRecord]
    var highlightedIndex: Int? = nil
    let onSelectQuery: (String, String) -> Void
    let onDeleteHistory: (TagHistoryRecord) -> Void
    let onClearHistory: () -> Void

    var body: some View {
        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        let visibleAutocomplete = trimmed.isEmpty ? [] : Array(autocompleteTags.prefix(10))
        let matchingHistory = trimmed.isEmpty ? historyItems : historyItems.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed) || $0.translatedName.localizedCaseInsensitiveContains(trimmed)
        }
        let visibleHistory = Array(matchingHistory.prefix(10))
        let historyStartIndex = visibleAutocomplete.count

        let bodyContent = VStack(alignment: .leading, spacing: 8) {
            if !visibleAutocomplete.isEmpty {
                Text(PixAPL10n.text("search_suggestions", language: language, fallback: "搜索联想"))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(visibleAutocomplete.enumerated()), id: \.element.name) { idx, tag in
                        let rowKey = "ac_\(tag.name)"
                        let isHovered = hoveredRowKey == rowKey
                        let isHighlighted = highlightedIndex == idx
                        Button { onSelectQuery(tag.name, tag.translatedName ?? "") } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(isHighlighted ? Color.accentColor : .secondary)
                                Text(tag.name)
                                    .font(.system(size: 13.5, weight: isHighlighted ? .semibold : .regular))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                MacTranslatedSecondaryHint(tag.name, existingTranslation: tag.translatedName, priority: .high)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(
                                isHighlighted
                                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                                    : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            if hovering { hoveredRowKey = rowKey }
                            else if hoveredRowKey == rowKey { hoveredRowKey = nil }
                        }
                    }
                }
            }
            if !visibleHistory.isEmpty {
                if !visibleAutocomplete.isEmpty { Divider().opacity(0.4) }
                HStack {
                    Text(PixAPL10n.text("search_history", language: language, fallback: "搜索历史"))
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button(PixAPL10n.text("clear_history", language: language, fallback: "清空历史"), action: onClearHistory)
                        .font(.caption).buttonStyle(.borderless).foregroundStyle(.secondary)
                }.padding(.horizontal, 6)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(visibleHistory.enumerated()), id: \.element.name) { idx, item in
                        let rowKey = "hist_\(item.name)"
                        let isHovered = hoveredRowKey == rowKey
                        let isHighlighted = highlightedIndex == (historyStartIndex + idx)
                        HStack(spacing: 8) {
                            Button { onSelectQuery(item.name, item.translatedName) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "clock").font(.caption).foregroundStyle(isHighlighted ? Color.accentColor : .secondary)
                                    Text(item.name)
                                        .font(.system(size: 13.5, weight: isHighlighted ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    MacTranslatedSecondaryHint(
                                        item.name,
                                        existingTranslation: item.translatedName.isEmpty ? nil : item.translatedName,
                                        priority: .high
                                    )
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { onDeleteHistory(item) } label: {
                                Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(4)
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(
                            isHighlighted
                                ? Color.accentColor.opacity(colorScheme == .dark ? 0.24 : 0.14)
                                : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .onHover { hovering in
                            if hovering { hoveredRowKey = rowKey }
                            else if hoveredRowKey == rowKey { hoveredRowKey = nil }
                        }
                    }
                }
            } else if trimmed.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock").foregroundStyle(.tertiary)
                    Text(PixAPL10n.text("search_history_empty", language: language, fallback: "暂无搜索历史"))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 6).padding(.horizontal, 6)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)

        return ViewThatFits(in: .vertical) {
            bodyContent
            ScrollView(.vertical) { bodyContent }.frame(maxHeight: 340)
        }
        .frame(maxHeight: 340, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.36 : 0.12), radius: 16, y: 6)
    }
}
