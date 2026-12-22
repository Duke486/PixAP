import PixAPCore
import SwiftUI

enum RankingMediaType: Int, CaseIterable, Identifiable {
    case illust = 0
    case manga = 1
    case novel = 2

    var id: Int { rawValue }

    func topTabTitle(language: AppLanguage) -> String {
        switch self {
        case .illust: return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga: return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel: return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        }
    }

    func allAvailableModeKeys(settings: AppSettingsStore, isDemoMode: Bool) -> [String] {
        let hideR18 = settings.r18FilterRule == .hide
        let hideR18G = settings.r18gFilterRule == .hide
        let hideAI = settings.aiFilterRule == .hide

        let raw: [String]
        switch self {
        case .illust:
            raw = isDemoMode ? AppSettingsStore.demoRankingModeKeys : AppSettingsStore.allRankingModeKeys
        case .manga:
            raw = isDemoMode ? AppSettingsStore.demoMangaRankingModeKeys : AppSettingsStore.allMangaRankingModeKeys
        case .novel:
            raw = isDemoMode ? AppSettingsStore.demoNovelRankingModeKeys : AppSettingsStore.allNovelRankingModeKeys
        }

        return raw.filter { key in
            if isDemoMode && key == "day_r18" && self == .illust { return true }
            if hideR18G && key.contains("r18g") { return false }
            if hideR18 && key.contains("r18") && !key.contains("r18g") { return false }
            if hideAI && key.contains("ai") { return false }
            return true
        }
    }

    func persistedActiveKeys(settings: AppSettingsStore) -> [String] {
        switch self {
        case .illust: return settings.illustRankingModeList
        case .manga: return settings.mangaRankingModeList
        case .novel: return settings.novelRankingModeList
        }
    }

    func saveActiveKeys(_ keys: [String], settings: AppSettingsStore) {
        switch self {
        case .illust: settings.illustRankingModeList = keys
        case .manga: settings.mangaRankingModeList = keys
        case .novel: settings.novelRankingModeList = keys
        }
    }

    func defaultKeys(isDemoMode: Bool) -> [String] {
        switch self {
        case .illust: return isDemoMode ? AppSettingsStore.demoRankingModeKeys : AppSettingsStore.allRankingModeKeys
        case .manga: return isDemoMode ? AppSettingsStore.demoMangaRankingModeKeys : AppSettingsStore.allMangaRankingModeKeys
        case .novel: return isDemoMode ? AppSettingsStore.demoNovelRankingModeKeys : AppSettingsStore.allNovelRankingModeKeys
        }
    }

    /// Clean, concise sub-mode label without redundant media prefixes (e.g. "日榜" instead of "漫画日榜").
    // 用户决策：3.0 榜单页子标签去除冗余「漫画/小说」前缀，三类作品各自独立重选与拖动排序。
    func cleanModeTitle(for key: String, language: AppLanguage, isDemoMode: Bool) -> String {
        switch self {
        case .illust:
            return PixAPL10n.rankingModeTitle(key: key, language: language, isDemoMode: isDemoMode)
        case .manga:
            switch key {
            case "day_manga": return PixAPL10n.text("manga_rank_day", language: language, fallback: "日榜")
            case "week_manga": return PixAPL10n.text("manga_rank_week", language: language, fallback: "周榜")
            case "month_manga": return PixAPL10n.text("manga_rank_month", language: language, fallback: "月榜")
            case "week_rookie_manga": return PixAPL10n.text("manga_rank_rookie", language: language, fallback: "新人")
            case "day_r18_manga": return PixAPL10n.text("manga_rank_day_r18", language: language, fallback: "日榜 18+")
            case "week_r18_manga": return PixAPL10n.text("manga_rank_week_r18", language: language, fallback: "周榜 18+")
            default: return key
            }
        case .novel:
            switch key {
            case "day": return PixAPL10n.rankingModeTitle(key: "day", language: language)
            case "day_male": return PixAPL10n.rankingModeTitle(key: "day_male", language: language)
            case "day_female": return PixAPL10n.rankingModeTitle(key: "day_female", language: language)
            case "week": return PixAPL10n.rankingModeTitle(key: "week", language: language)
            case "week_ai": return "AI"
            case "day_r18": return PixAPL10n.rankingModeTitle(key: "day_r18", language: language, isDemoMode: false)
            case "week_r18": return PixAPL10n.rankingModeTitle(key: "week_r18", language: language)
            case "week_ai_r18": return "AI 18+"
            case "week_r18g": return PixAPL10n.rankingModeTitle(key: "week_r18g", language: language)
            default: return key
            }
        }
    }
}

/// Interactive drag-to-reorder & enable/disable sheet scoped independently to Illust, Manga, or Novel rankings.
// 用户决策：榜单重选支持 0 项、重置默认，并支持按插画/漫画/小说三类作品独立拖动排序。
struct RankingModeReorderSheetView: View {
    let mediaType: RankingMediaType
    let onApply: ([String]) -> Void
    let onDismiss: () -> Void

    @State private var orderedEntries: [Entry] = []
    @Environment(\.colorScheme) private var colorScheme

    private struct Entry: Identifiable, Equatable {
        let key: String
        var enabled: Bool
        var id: String { key }
    }

    init(mediaType: RankingMediaType, onApply: @escaping ([String]) -> Void, onDismiss: @escaping () -> Void) {
        self.mediaType = mediaType
        self.onApply = onApply
        self.onDismiss = onDismiss
        let settings = PixAPRuntime.shared.settings
        let isDemo = PixAPRuntime.shared.isDemoMode
        let allKeys = mediaType.allAvailableModeKeys(settings: settings, isDemoMode: isDemo)
        let savedActive = mediaType.persistedActiveKeys(settings: settings).filter { allKeys.contains($0) }
        let activeSet = Set(savedActive)
        let disabledRest = allKeys.filter { !activeSet.contains($0) }
        let merged = savedActive.map { Entry(key: $0, enabled: true) }
            + disabledRest.map { Entry(key: $0, enabled: false) }
        _orderedEntries = State(initialValue: merged)
    }

    var body: some View {
        let lang = PixAPRuntime.shared.settings.language
        let isDemo = PixAPRuntime.shared.isDemoMode
        NavigationStack {
            List {
                Section {
                    ForEach($orderedEntries) { $entry in
                        HStack(spacing: 12) {
                            Image(systemName: entry.enabled ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(entry.enabled ? Color.accentColor : .secondary)
                            Text(mediaType.cleanModeTitle(for: entry.key, language: lang, isDemoMode: isDemo))
                                .font(.body.weight(entry.enabled ? .semibold : .regular))
                                .foregroundStyle(entry.enabled ? .primary : .secondary)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
                            entry.enabled.toggle()
                        }
                    }
                    .onMove { from, to in
                        orderedEntries.move(fromOffsets: from, toOffset: to)
                    }
                } header: {
                    Text(mediaType.topTabTitle(language: lang))
                } footer: {
                    Text(PixAPL10n.text("ranking_drag_hint", language: lang, fallback: "拖动右侧手柄排序，点击开关显示"))
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(PixAPL10n.text("reset", language: lang, fallback: "恢复默认")) {
                        let settings = PixAPRuntime.shared.settings
                        let allKeys = mediaType.allAvailableModeKeys(settings: settings, isDemoMode: isDemo)
                        orderedEntries = allKeys.map { Entry(key: $0, enabled: true) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PixAPL10n.text("done", language: lang, fallback: "完成")) {
                        let chosen = orderedEntries.filter(\.enabled).map(\.key)
                        onApply(chosen)
                        onDismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}
