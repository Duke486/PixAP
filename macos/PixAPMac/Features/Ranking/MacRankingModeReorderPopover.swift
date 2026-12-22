import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shared Ranking Category Mode Catalog Helpers

extension MacRankingCategory {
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

    /// Clean, concise sub-mode label without redundant media prefixes, always resolved live for the active language.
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

// MARK: - Compact Liquid Glass Mode Reorder Popover

/// Compact Liquid Glass chip-grid popover (`400 × 360`) for toggling and drag-reordering
/// visible ranking modes independently for Illust, Manga, or Novel rankings.
// 用户决策：榜单重选采用紧凑胶囊标签流式网格（非长列表），点击开关、拖动标签即可排序，支持 0 项与重置。
struct MacRankingModeReorderPopover: View {
    @EnvironmentObject private var appState: MacAppState

    let category: MacRankingCategory
    let onModesChanged: ([String]) -> Void
    let onDismiss: () -> Void

    fileprivate struct ModeEntry: Identifiable, Equatable {
        let key: String
        var enabled: Bool
        var id: String { key }
    }

    @State private var entries: [ModeEntry] = []
    @State private var draggedKey: String?
    @State private var hasLoaded = false

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var isDemoMode: Bool {
        appState.isDemoMode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                MacRankingChipFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                    ForEach(entries) { entry in
                        let title = category.cleanModeTitle(for: entry.key, language: lang, isDemoMode: isDemoMode)
                        modeChip(entry: entry, title: title)
                            .onDrag {
                                draggedKey = entry.key
                                return NSItemProvider(object: entry.key as NSString)
                            }
                            .onDrop(
                                of: [UTType.plainText],
                                delegate: MacRankingChipDropDelegate(
                                    targetKey: entry.key,
                                    entries: $entries,
                                    draggedKey: $draggedKey,
                                    onReordered: { persistCurrentSelection() }
                                )
                            )
                    }
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)

            footerBar
        }
        .padding(18)
        .frame(width: 400, height: 360)
        .onAppear {
            if !hasLoaded {
                hasLoaded = true
                reloadEntriesFromSettings()
            }
        }
        .onChange(of: category) { _, _ in
            reloadEntriesFromSettings()
        }
    }

    private var headerBar: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序"))
                    .font(.headline)
                Text(PixAPL10n.text("ranking_drag_hint", language: lang, fallback: "点击开关显示，拖动标签调整顺序"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text("\(entries.filter(\.enabled).count)/\(entries.count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }

    private func modeChip(entry: ModeEntry, title: String) -> some View {
        let isDragging = draggedKey == entry.key
        return Button {
            guard let idx = entries.firstIndex(where: { $0.key == entry.key }) else { return }
            withAnimation(.spring(duration: 0.22, bounce: 0.14)) {
                entries[idx].enabled.toggle()
            }
            persistCurrentSelection()
        } label: {
            HStack(spacing: 5) {
                if entry.enabled {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: entry.enabled ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(entry.enabled ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .glassEffect(
            entry.enabled ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
            in: .capsule
        )
        .opacity(isDragging ? 0.45 : 1.0)
        .scaleEffect(isDragging ? 0.96 : 1.0)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            Button {
                let allKeys = category.allAvailableModeKeys(
                    settings: appState.runtime.settings,
                    isDemoMode: isDemoMode
                )
                withAnimation(.spring(duration: 0.24, bounce: 0.10)) {
                    entries = allKeys.map { ModeEntry(key: $0, enabled: true) }
                }
                persistCurrentSelection()
            } label: {
                Text(PixAPL10n.text("reset", language: lang, fallback: "重置"))
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Spacer()

            Button {
                persistCurrentSelection()
                onDismiss()
            } label: {
                Text(PixAPL10n.text("done", language: lang, fallback: "完成"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(Color.accentColor).interactive(), in: .capsule)
        }
    }

    private func reloadEntriesFromSettings() {
        let settings = appState.runtime.settings
        let allKeys = category.allAvailableModeKeys(settings: settings, isDemoMode: isDemoMode)
        let savedActive = category.persistedActiveKeys(settings: settings).filter { allKeys.contains($0) }
        let activeSet = Set(savedActive)
        let disabledRest = allKeys.filter { !activeSet.contains($0) }
        entries = savedActive.map { ModeEntry(key: $0, enabled: true) }
            + disabledRest.map { ModeEntry(key: $0, enabled: false) }
    }

    private func persistCurrentSelection() {
        let chosen = entries.filter(\.enabled).map(\.key)
        category.saveActiveKeys(chosen, settings: appState.runtime.settings)
        onModesChanged(chosen)
    }
}

// MARK: - Drag & Drop Delegate

private struct MacRankingChipDropDelegate: DropDelegate {
    let targetKey: String
    @Binding var entries: [MacRankingModeReorderPopover.ModeEntry]
    @Binding var draggedKey: String?
    let onReordered: () -> Void

    func dropEntered(info: DropInfo) {
        guard let draggedKey, draggedKey != targetKey,
              let fromIndex = entries.firstIndex(where: { $0.key == draggedKey }),
              let toIndex = entries.firstIndex(where: { $0.key == targetKey }) else { return }
        withAnimation(.spring(duration: 0.22, bounce: 0.12)) {
            entries.move(
                fromOffsets: IndexSet(integer: fromIndex),
                toOffset: toIndex > fromIndex ? toIndex + 1 : toIndex
            )
        }
        onReordered()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedKey = nil
        onReordered()
        return true
    }
}

// MARK: - Compact Wrapping Flow Layout

private struct MacRankingChipFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0, currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            maxUsedWidth = max(maxUsedWidth, currentX + size.width)
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        let resolvedWidth = maxWidth.isFinite ? maxWidth : maxUsedWidth
        return CGSize(width: resolvedWidth, height: currentY + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX, currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
