import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Ranking view switching cleanly across Illust (`插画`), Manga (`漫画`), and Novel (`小说`).
/// Features a centered-or-scrollable Liquid Glass mode chip strip, compact graphical DatePicker popover,
/// and independent drag-to-reorder `MacRankingModeReorderPopover`.
// 用户决策：3.0 榜单页顶部分类为「插画 / 漫画 / 小说」，子榜去除冗余前缀，支持按三类作品独立重选与拖动排序。
struct MacRankingView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct CachedIllustPage {
        let items: [PixivIllust]
        let nextURL: String?
    }

    private struct CachedNovelPage {
        let items: [PixivNovel]
        let nextURL: String?
    }

    @State private var activeModesByCategory: [MacRankingCategory: [String]] = [:]
    @State private var selectedModeByCategory: [MacRankingCategory: String] = [:]
    @State private var selectedDate: Date?
    @State private var pickerDraftDate: Date = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
    @State private var showDatePopover = false
    @State private var showReorderPopover = false

    @State private var illusts: [PixivIllust] = []
    @State private var novels: [PixivNovel] = []
    @State private var nextURL: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?

    @State private var illustCache: [String: CachedIllustPage] = [:]
    @State private var novelCache: [String: CachedNovelPage] = [:]
    @State private var hasInitialized = false

    private var category: MacRankingCategory {
        MacRankingCategory(from: appState.rankingTab)
    }

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var isDemoMode: Bool {
        appState.isDemoMode
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立 AMOLED 开关。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    private var currentModes: [String] {
        activeModesByCategory[category] ?? []
    }

    private var currentModeKey: String? {
        let modes = currentModes
        guard !modes.isEmpty else { return nil }
        if let saved = selectedModeByCategory[category], modes.contains(saved) {
            return saved
        }
        return modes.first
    }

    private var currentModeAllowsAI: Bool {
        currentModeKey?.contains("ai") == true
    }

    var body: some View {
        VStack(spacing: 0) {
            topControlBar
            Divider().opacity(colorScheme == .dark ? 0.22 : 0.14)
            contentCanvas
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground)
        .onAppear {
            if !hasInitialized {
                hasInitialized = true
                syncAllModeCatalogs()
                restoreOrFetchCurrentSelection(forceReset: true)
            }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
        .onChange(of: appState.rankingTab) { _, _ in
            syncAllModeCatalogs()
            restoreOrFetchCurrentSelection(forceReset: false)
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            if let key = currentCacheKey() {
                illustCache.removeValue(forKey: key)
                novelCache.removeValue(forKey: key)
            }
            fetchRanking(reset: true)
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            let prevMode = currentModeKey
            syncAllModeCatalogs()
            illustCache.removeAll()
            novelCache.removeAll()
            if prevMode != currentModeKey || (illusts.isEmpty && novels.isEmpty) {
                restoreOrFetchCurrentSelection(forceReset: true)
            } else {
                refilterVisibleItems()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            illustCache.removeAll()
            novelCache.removeAll()
            syncAllModeCatalogs()
            restoreOrFetchCurrentSelection(forceReset: true)
        }
        #if DEBUG
        .onChange(of: appState.debugDemoRankingMode) { _, modeKey in
            guard let modeKey, !modeKey.isEmpty else { return }
            syncAllModeCatalogs()
            if currentModes.contains(modeKey) {
                selectedModeByCategory[category] = modeKey
                restoreOrFetchCurrentSelection(forceReset: true)
            }
        }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            illustCache.removeAll()
            novelCache.removeAll()
            refilterVisibleItems()
        }
    }

    // MARK: - Top Mode Strip & Right Controls

    private var topControlBar: some View {
        HStack(spacing: 12) {
            // Centers chips when total width fits; left-aligns with horizontal scroll when overflowing.
            Group {
                if currentModes.isEmpty {
                    Spacer(minLength: 0)
                } else {
                    ViewThatFits(in: .horizontal) {
                        modeChipRow
                            .fixedSize(horizontal: true, vertical: false)
                        MacHorizontalScrollView(stepWidth: 280, showsIndicators: false) {
                            modeChipRow
                                .padding(.horizontal, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }

            HStack(spacing: 4) {
                datePickerButton
                reorderModesButton
            }
            .fixedSize()
        }
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
    }

    private var modeChipRow: some View {
        #if DEBUG
        let isSnapshotRun = ProcessInfo.processInfo.environment["PIXAP_MAC_DEMO_SNAPSHOT_DIR"] != nil
        #else
        let isSnapshotRun = false
        #endif
        return HStack(spacing: 6) {
            ForEach(currentModes, id: \.self) { modeKey in
                let active = currentModeKey == modeKey
                let title = category.cleanModeTitle(for: modeKey, language: lang, isDemoMode: isDemoMode)
                let chipButton = Button {
                    guard currentModeKey != modeKey else { return }
                    withAnimation(.spring(duration: 0.22, bounce: 0.10)) {
                        selectedModeByCategory[category] = modeKey
                    }
                    restoreOrFetchCurrentSelection(forceReset: false)
                } label: {
                    Text(title)
                        .font(.system(size: MacLayoutTokens.segmentFontSize, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.white : Color.primary)
                        .lineLimit(1)
                        .padding(.horizontal, MacLayoutTokens.segmentItemHorizontalPadding)
                        .padding(.vertical, MacLayoutTokens.segmentItemVerticalPadding)
                }
                .buttonStyle(.plain)

                if isSnapshotRun {
                    chipButton
                        .background(
                            active ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.065),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                active ? Color.clear : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                                lineWidth: 0.75
                            )
                        )
                } else {
                    chipButton
                        .glassEffect(
                            active ? .regular.tint(Color.accentColor).interactive() : .regular.interactive(),
                            in: .capsule
                        )
                }
            }
        }
    }

    private var datePickerButton: some View {
        Button {
            pickerDraftDate = selectedDate ?? Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
            showDatePopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 14, weight: .medium))
                if let dateStr = formattedDate(selectedDate) {
                    Text(dateStr)
                        .font(.caption.monospacedDigit().weight(.medium))
                }
            }
            .foregroundStyle(selectedDate != nil ? Color.accentColor : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(PixAPL10n.text("date", language: lang, fallback: "选择日期"))
        .popover(isPresented: $showDatePopover, arrowEdge: .bottom) {
            datePickerPopoverContent
        }
    }

    private var datePickerPopoverContent: some View {
        let maxDate = Calendar.current.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(PixAPL10n.text("date", language: lang, fallback: "选择日期"))
                    .font(.headline)
                Spacer()
                if selectedDate != nil {
                    Button(PixAPL10n.text("clear_date", language: lang, fallback: "清除日期")) {
                        selectedDate = nil
                        showDatePopover = false
                        restoreOrFetchCurrentSelection(forceReset: true)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption.weight(.medium))
                }
            }

            DatePicker(
                "",
                selection: $pickerDraftDate,
                in: ...maxDate,
                displayedComponents: [.date]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()

            HStack {
                Button(PixAPL10n.text("cancel", language: lang, fallback: "取消")) {
                    showDatePopover = false
                }
                .buttonStyle(.bordered)

                Spacer()

                Button(PixAPL10n.text("done", language: lang, fallback: "完成")) {
                    selectedDate = pickerDraftDate
                    showDatePopover = false
                    restoreOrFetchCurrentSelection(forceReset: true)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 310)
    }

    private var reorderModesButton: some View {
        Button {
            showReorderPopover.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序"))
        .popover(isPresented: $showReorderPopover, arrowEdge: .bottom) {
            MacRankingModeReorderPopover(
                category: category,
                onModesChanged: { updatedKeys in
                    activeModesByCategory[category] = updatedKeys
                    if let cur = selectedModeByCategory[category], !updatedKeys.contains(cur) {
                        selectedModeByCategory[category] = updatedKeys.first
                    } else if selectedModeByCategory[category] == nil {
                        selectedModeByCategory[category] = updatedKeys.first
                    }
                    restoreOrFetchCurrentSelection(forceReset: false)
                },
                onDismiss: { showReorderPopover = false }
            )
            .environmentObject(appState)
        }
    }

    // MARK: - Main Content Canvas

    @ViewBuilder
    private var contentCanvas: some View {
        if currentModes.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(PixAPL10n.text("ranking_empty_modes", language: lang, fallback: "未选择任何榜单，可点右上角重新开启"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Button(PixAPL10n.text("ranking_manage_title", language: lang, fallback: "榜单重选与排序")) {
                    showReorderPopover = true
                }
                .buttonStyle(.glassProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if category == .novel {
            novelRankingBody
        } else {
            artworkRankingBody
        }
    }

    @ViewBuilder
    private var artworkRankingBody: some View {
        if illusts.isEmpty && isLoading {
            loadingPlaceholder
        } else if let errorMessage, illusts.isEmpty {
            errorPlaceholder(errorMessage)
        } else if illusts.isEmpty {
            emptyPlaceholder
        } else {
            MacWaterfallCollectionView(
                illusts: illusts,
                rankOffset: 1,
                isLoadingMore: isLoadingMore,
                allowAI: currentModeAllowsAI,
                headerView: nil,
                onReachEnd: { fetchRanking(reset: false) },
                onAction: handleArtworkAction
            )
        }
    }

    @ViewBuilder
    private var novelRankingBody: some View {
        if novels.isEmpty && isLoading {
            loadingPlaceholder
        } else if let errorMessage, novels.isEmpty {
            errorPlaceholder(errorMessage)
        } else if novels.isEmpty {
            emptyPlaceholder
        } else {
            ScrollView(.vertical) {
                MacNovelCardGridView(
                    novels: novels,
                    rankOffset: 1,
                    isLoadingMore: isLoadingMore,
                    onReachEnd: { fetchRanking(reset: false) },
                    onAction: handleNovelAction
                )
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.top, MacLayoutTokens.gridTopInset)
                .padding(.bottom, 14)
            }
        }
    }

    private var loadingPlaceholder: some View {
        VStack { Spacer(); ProgressView(); Spacer() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "tray")
                .font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light))
                .foregroundStyle(.secondary)
            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(PixAPL10n.text("refresh", language: lang, fallback: "刷新")) {
                fetchRanking(reset: true)
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorPlaceholder(_ message: String) -> some View {
        VStack(spacing: MacLayoutTokens.statusErrorSpacing) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: MacLayoutTokens.statusErrorIconSize))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: MacLayoutTokens.statusErrorMessageMaxWidth)
            Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) {
                fetchRanking(reset: true)
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .padding(MacLayoutTokens.statusErrorPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Catalog & Data Loading

    private func syncAllModeCatalogs() {
        let settings = appState.runtime.settings
        for cat in MacRankingCategory.allCases {
            let allowed = cat.allAvailableModeKeys(settings: settings, isDemoMode: isDemoMode)
            let active = cat.persistedActiveKeys(settings: settings).filter { allowed.contains($0) }
            activeModesByCategory[cat] = active
            if let existing = selectedModeByCategory[cat], active.contains(existing) {
                continue
            }
            selectedModeByCategory[cat] = active.first
        }
    }

    private func formattedDate(_ date: Date?) -> String? {
        guard let date else { return nil }
        let df = DateFormatter()
        df.calendar = Calendar(identifier: .gregorian)
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    private func currentCacheKey() -> String? {
        guard let modeKey = currentModeKey else { return nil }
        return "\(category.rawValue)|\(modeKey)|\(formattedDate(selectedDate) ?? "latest")"
    }

    private func restoreOrFetchCurrentSelection(forceReset: Bool) {
        fetchTask?.cancel()
        fetchTask = nil
        fetchGeneration &+= 1
        isLoading = false
        isLoadingMore = false
        errorMessage = nil

        guard let cacheKey = currentCacheKey() else {
            illusts = []
            novels = []
            nextURL = nil
            return
        }

        if !forceReset {
            if category == .novel, let cached = novelCache[cacheKey], !cached.items.isEmpty {
                novels = cached.items
                nextURL = cached.nextURL
                return
            }
            if category != .novel, let cached = illustCache[cacheKey], !cached.items.isEmpty {
                illusts = cached.items
                nextURL = cached.nextURL
                return
            }
        }

        if category == .novel {
            novels = []
        } else {
            illusts = []
        }
        nextURL = nil
        fetchRanking(reset: true)
    }

    private func fetchRanking(reset: Bool) {
        guard let modeKey = currentModeKey, let cacheKey = currentCacheKey() else { return }
        if reset {
            fetchTask?.cancel()
            fetchGeneration &+= 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURL, !cursor.isEmpty else { return }
            isLoadingMore = true
        }

        let gen = fetchGeneration
        let targetCategory = category
        let dateStr = formattedDate(selectedDate)
        let cursor = reset ? nil : nextURL
        let allowAI = modeKey.contains("ai")
        let runtime = appState.runtime

        fetchTask = Task { @MainActor in
            do {
                if targetCategory == .novel {
                    let resp = try await runtime.api.getNovelRanking(mode: modeKey, date: dateStr, nextURL: cursor)
                    guard !Task.isCancelled, gen == fetchGeneration, currentCacheKey() == cacheKey else { return }
                    let visible = MacHomeNovelFilter.filterNovels(resp.novels, allowAI: allowAI, runtime: runtime)
                    isLoading = false
                    isLoadingMore = false
                    nextURL = resp.nextUrl
                    if reset {
                        novels = visible
                    } else {
                        let seen = Set(novels.map(\.id))
                        novels.append(contentsOf: visible.filter { !seen.contains($0.id) })
                    }
                    novelCache[cacheKey] = CachedNovelPage(items: novels, nextURL: nextURL)
                } else {
                    let resp = try await runtime.api.getIllustRanking(mode: modeKey, date: dateStr, nextURL: cursor)
                    guard !Task.isCancelled, gen == fetchGeneration, currentCacheKey() == cacheKey else { return }
                    let visible = await runtime.filterMuted(resp.illusts, allowAI: allowAI)
                    guard !Task.isCancelled, gen == fetchGeneration, currentCacheKey() == cacheKey else { return }
                    isLoading = false
                    isLoadingMore = false
                    nextURL = resp.nextUrl
                    if reset {
                        illusts = visible
                    } else {
                        let seen = Set(illusts.map(\.id))
                        illusts.append(contentsOf: visible.filter { !seen.contains($0.id) })
                    }
                    illustCache[cacheKey] = CachedIllustPage(items: illusts, nextURL: nextURL)
                }
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration, currentCacheKey() == cacheKey else { return }
                isLoading = false
                isLoadingMore = false
                let isEmpty = targetCategory == .novel ? novels.isEmpty : illusts.isEmpty
                if isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    private func refilterVisibleItems() {
        let runtime = appState.runtime
        let allowAI = currentModeAllowsAI
        if category == .novel {
            novels = MacHomeNovelFilter.filterNovels(novels, allowAI: allowAI, runtime: runtime)
        } else {
            Task { @MainActor in
                let filtered = await runtime.filterMuted(illusts, allowAI: allowAI)
                if filtered != illusts {
                    illusts = filtered
                }
            }
        }
    }

    private func handleArtworkAction(_ action: MacArtworkCardAction) {
        let cacheKey = currentCacheKey()
        appState.handleArtworkAction(
            action,
            onBookmarkChanged: { illustId, bookmarked in
                for idx in illusts.indices where illusts[idx].id == illustId {
                    illusts[idx].isBookmarked = bookmarked
                }
                if let cacheKey { illustCache[cacheKey] = CachedIllustPage(items: illusts, nextURL: nextURL) }
            },
            onMuted: { mutedId in
                illusts.removeAll { $0.id == mutedId || $0.user.id == mutedId }
                if let cacheKey { illustCache[cacheKey] = CachedIllustPage(items: illusts, nextURL: nextURL) }
            }
        )
    }

    private func handleNovelAction(_ action: MacNovelCardAction) {
        let cacheKey = currentCacheKey()
        appState.handleNovelAction(action) { novelId, bookmarked in
            for idx in novels.indices where novels[idx].id == novelId {
                novels[idx].isBookmarked = bookmarked
            }
            if let cacheKey { novelCache[cacheKey] = CachedNovelPage(items: novels, nextURL: nextURL) }
        }
    }
}
