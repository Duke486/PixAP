import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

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

    /// Clean, concise sub-mode label without redundant media prefixes (e.g. "日榜" instead of "漫画日榜"),
    /// unified strictly under the `🆁18` / `🆁18 AI` / `ranking_mode_week_r18` / `ranking_mode_week_r18g` paradigm.
    // 用户决策：3.0 榜单页子标签去除冗余前缀并统一采用 `🆁18` / `🆁18 AI` 命名范式，三类作品各自独立重选与标签拖拽排序。
    func cleanModeTitle(for key: String, language: AppLanguage, isDemoMode: Bool) -> String {
        switch self {
        case .illust:
            return PixAPL10n.rankingModeTitle(key: key, language: language, isDemoMode: isDemoMode)
        case .manga:
            switch key {
            case "day_manga": return PixAPL10n.rankingModeTitle(key: "day", language: language)
            case "week_manga": return PixAPL10n.rankingModeTitle(key: "week", language: language)
            case "month_manga": return PixAPL10n.rankingModeTitle(key: "month", language: language)
            case "week_rookie_manga": return PixAPL10n.rankingModeTitle(key: "week_rookie", language: language)
            case "day_r18_manga": return PixAPL10n.rankingModeTitle(key: "day_r18", language: language, isDemoMode: false)
            case "week_r18_manga": return PixAPL10n.rankingModeTitle(key: "week_r18", language: language)
            default: return key
            }
        case .novel:
            switch key {
            case "day": return PixAPL10n.rankingModeTitle(key: "day", language: language)
            case "day_male": return PixAPL10n.rankingModeTitle(key: "day_male", language: language)
            case "day_female": return PixAPL10n.rankingModeTitle(key: "day_female", language: language)
            case "week": return PixAPL10n.rankingModeTitle(key: "week", language: language)
            case "week_ai": return PixAPL10n.rankingModeTitle(key: "day_ai", language: language)
            case "day_r18": return PixAPL10n.rankingModeTitle(key: "day_r18", language: language, isDemoMode: false)
            case "week_r18": return PixAPL10n.rankingModeTitle(key: "week_r18", language: language)
            case "week_ai_r18": return PixAPL10n.rankingModeTitle(key: "day_r18_ai", language: language)
            case "week_r18g": return PixAPL10n.rankingModeTitle(key: "week_r18g", language: language)
            default: return key
            }
        }
    }
}

/// Compact tag-chip grid sheet with tap-to-toggle and drag-to-reorder, scoped independently
/// to Illust, Manga, or Novel rankings so all modes stay visible at a glance without scrolling.
// 用户决策：榜单重选采用紧凑胶囊标签流式网格（非长列表），点击开关、拖动标签即可排序，支持 0 项与恢复默认。
struct RankingModeReorderSheetView: View {
    @Environment(\.colorScheme) private var colorScheme
    let mediaType: RankingMediaType
    let onApply: ([String]) -> Void
    let onDismiss: () -> Void

    @State private var orderedEntries: [Entry] = []
    @State private var draggedKey: String?

    fileprivate struct Entry: Identifiable, Equatable {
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
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序"))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    Text(PixAPL10n.text("ranking_drag_hint", language: lang, fallback: "点击开关显示，拖动标签调整顺序"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary.opacity(0.68))
                }
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
            }

            ScrollView(.vertical, showsIndicators: false) {
                PixAPFlowLayout(horizontalSpacing: 10, verticalSpacing: 10) {
                    ForEach(orderedEntries) { entry in
                        let title = mediaType.cleanModeTitle(for: entry.key, language: lang, isDemoMode: isDemo)
                        RankingTagChipView(
                            title: title,
                            enabled: entry.enabled,
                            isDragging: draggedKey == entry.key
                        ) {
                            if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
                            if let idx = orderedEntries.firstIndex(where: { $0.key == entry.key }) {
                                withAnimation(.spring(duration: 0.22, bounce: 0.15)) {
                                    orderedEntries[idx].enabled.toggle()
                                }
                            }
                        }
                        .onDrag {
                            draggedKey = entry.key
                            return NSItemProvider(object: entry.key as NSString)
                        }
                        .onDrop(
                            of: [UTType.plainText],
                            delegate: RankingChipDropDelegate(
                                targetKey: entry.key,
                                entries: $orderedEntries,
                                draggedKey: $draggedKey
                            )
                        )
                    }
                }
                .padding(.vertical, 2)
            }

            HStack {
                Button {
                    if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
                    let settings = PixAPRuntime.shared.settings
                    let allKeys = mediaType.allAvailableModeKeys(settings: settings, isDemoMode: isDemo)
                    withAnimation(.spring(duration: 0.24, bounce: 0.1)) {
                        orderedEntries = allKeys.map { Entry(key: $0, enabled: true) }
                    }
                } label: {
                    Text(PixAPL10n.text("reset", language: lang, fallback: "恢复默认"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer()

                Button {
                    if PixAPHaptics.isEnabled { PixAPHaptics.impact(.light) }
                    let chosen = orderedEntries.filter(\.enabled).map(\.key)
                    onApply(chosen)
                    onDismiss()
                } label: {
                    Text(PixAPL10n.text("done", language: lang, fallback: "完成"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.tint(Color.accentColor).interactive(), in: .capsule)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .onDrop(of: [UTType.plainText], isTargeted: nil) { _ in
            draggedKey = nil
            return false
        }
        .onDisappear {
            draggedKey = nil
        }
    }
}

private struct RankingTagChipView: View {
    let title: String
    let enabled: Bool
    let isDragging: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                if enabled {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 14, weight: enabled ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(enabled ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .buttonStyle(.plain)
        .glassEffect(
            enabled ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
            in: .capsule
        )
        .opacity(isDragging ? 0.45 : 1.0)
        .scaleEffect(isDragging ? 0.96 : 1.0)
    }
}

private struct RankingChipDropDelegate: DropDelegate {
    let targetKey: String
    @Binding var entries: [RankingModeReorderSheetView.Entry]
    @Binding var draggedKey: String?

    func dropEntered(info: DropInfo) {
        guard let draggedKey, draggedKey != targetKey,
              let fromIndex = entries.firstIndex(where: { $0.key == draggedKey }),
              let toIndex = entries.firstIndex(where: { $0.key == targetKey }) else { return }
        if PixAPHaptics.isEnabled { PixAPHaptics.selection() }
        withAnimation(.spring(duration: 0.24, bounce: 0.12)) {
            entries.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedKey = nil
        return true
    }
}

struct RankingNovelListHostView: View {
    @ObservedObject var model: RankingContainerViewController.NovelRankModel
    let onTapNovel: (PixivNovel) -> Void
    let onTapAuthor: (PixivNovel) -> Void
    let onTapSeries: (Int) -> Void
    let onToggleBookmark: (PixivNovel, Bool) -> Void
    let onRetry: () -> Void
    let onLoadMore: () -> Void
    var onScrollOffsetChanged: ((CGFloat) -> Void)? = nil

    var body: some View {
        let _ = model.revision
        let lang = PixAPRuntime.shared.settings.language
        let isWide = model.isWideLayout
        let novelSpacing = model.gridSpacing
        let gridCols = isWide
            ? [GridItem(.flexible(), spacing: novelSpacing, alignment: .top), GridItem(.flexible(), spacing: novelSpacing, alignment: .top)]
            : [GridItem(.flexible())]
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear
                    .frame(height: 0)
                    .id("ranking-novel-top-anchor")
                Group {
                    if model.novels.isEmpty && model.isLoading {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 48)
                    } else if let err = model.errorMessage, model.novels.isEmpty {
                        VStack(spacing: 12) {
                            Text(err).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button(PixAPL10n.text("retry", language: lang, fallback: "重试"), action: onRetry)
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                    } else {
                        // 用户决策：iPad 小说排行榜采用双列大封面等高卡片铺展，消除外层 GeometryReader 杜绝 `.zoom` 转场卡顿。
                        LazyVGrid(columns: gridCols, spacing: novelSpacing) {
                            ForEach(model.novels, id: \.id) { novel in
                                NovelCardRowView(
                                    novel: novel, allowAI: true, isLargeCover: isWide, zoomSourceGroup: "ranking_novel",
                                    onTap: { onTapNovel(novel) },
                                    onTapAuthor: { onTapAuthor(novel) },
                                    onTapSeries: onTapSeries,
                                    onToggleBookmark: { isPrivate in onToggleBookmark(novel, isPrivate) }
                                )
                                .onAppear {
                                    model.viewportTracker.didAppear(novel.id)
                                    if novel.id == model.novels.last?.id && model.hasMore { onLoadMore() }
                                }
                                .onDisappear {
                                    model.viewportTracker.didDisappear(novel.id)
                                }
                            }
                        }
                        .padding(.leading, model.horizontalLeadingInset)
                        .padding(.trailing, model.horizontalTrailingInset)

                        if model.isLoading && !model.novels.isEmpty {
                            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 16)
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 16)
            }
            .refreshable {
                onRetry()
            }
            .onChange(of: model.scrollToTopToken) { _, _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    proxy.scrollTo("ranking-novel-top-anchor", anchor: .top)
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                geo.contentOffset.y + geo.contentInsets.top
            } action: { _, newOffset in
                onScrollOffsetChanged?(newOffset)
            }
        }
    }
}

struct RankingDatePickerSheetView: View {
    @State var selectedDate: Date
    let hasActiveDate: Bool
    let language: AppLanguage
    let onApply: (Date) -> Void
    let onReset: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        let maxDate = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        NavigationStack {
            VStack(spacing: 16) {
                DatePicker(
                    PixAPL10n.text("date", language: language, fallback: "日期"),
                    selection: $selectedDate,
                    in: ...maxDate,
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .padding(.horizontal)
                Spacer(minLength: 0)
            }
            .navigationTitle(PixAPL10n.text("date", language: language, fallback: "选择日期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if hasActiveDate {
                        Button(PixAPL10n.text("reset", language: language, fallback: "恢复最新")) {
                            onReset(); onDismiss()
                        }
                    } else {
                        Button(PixAPL10n.text("cancel", language: language, fallback: "取消")) { onDismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(PixAPL10n.text("done", language: language, fallback: "完成")) {
                        onApply(selectedDate); onDismiss()
                    }.fontWeight(.semibold)
                }
            }
        }
    }
}
