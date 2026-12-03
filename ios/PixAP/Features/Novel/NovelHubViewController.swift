import PixAPCore
import SwiftUI
import UIKit

// MARK: - Novel Hub ViewModel

@MainActor
final class NovelHubViewModel: ObservableObject {
    static let rankingModes: [(key: String, title: String)] = [
        ("day", "每日"),
        ("day_male", "男性向"),
        ("day_female", "女性向"),
        ("week", "每周"),
        ("week_ai", "AI"),
        ("week_ai_r18", "AI R-18"),
        ("day_r18", "日榜 R-18"),
        ("week_r18", "周榜 R-18"),
        ("week_r18g", "R-18G"),
    ]

    @Published var selectedTab: Int = 0 // 0=推荐, 1=排行, 2=动态, 3=搜索

    // Recommended
    @Published var recommended: [PixivNovel] = []
    @Published var recommendedNextURL: String?
    @Published var loadingRecommended = false

    // Ranking
    @Published var selectedRankModeIndex: Int = 0
    @Published var rankDate: Date?
    @Published var ranking: [PixivNovel] = []
    @Published var rankingNextURL: String?
    @Published var loadingRanking = false

    // QuickView / Dynamic (0=收藏, 1=关注动态, 2=书签, 3=追更, 4=历史)
    @Published var selectedQuickSubTab: Int = 0
    @Published var bookmarkPrivate: Bool = false
    @Published var bookmarkedNovels: [PixivNovel] = []
    @Published var bookmarkedNextURL: String?
    @Published var followNovels: [PixivNovel] = []
    @Published var followNextURL: String?
    @Published var markedNovels: [PixivMarkedNovel] = []
    @Published var markersNextURL: String?
    @Published var watchlistSeries: [PixivNovelWatchlistItem] = []
    @Published var watchlistNextURL: String?
    @Published var historyRecords: [NovelHistoryRecord] = []
    @Published var loadingQuick = false
    @Published var loadingMoreQuick = false

    // Search
    @Published var searchText: String = ""
    @Published var trendTags: [PixivNovelTrendTag] = []
    @Published var loadingTrends = false

    func loadInitialIfNeeded(for tab: Int) {
        switch tab {
        case 0 where recommended.isEmpty && !loadingRecommended:
            Task { await refreshRecommended() }
        case 1 where ranking.isEmpty && !loadingRanking:
            Task { await refreshRanking() }
        case 2:
            Task { await refreshQuickView() }
        case 3 where trendTags.isEmpty && !loadingTrends:
            Task { await loadTrendTags() }
        default:
            break
        }
    }

    func refreshRecommended() async {
        loadingRecommended = true
        defer { loadingRecommended = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelRecommended() {
            recommended = resp.novels
            recommendedNextURL = resp.nextUrl
        }
    }

    func loadMoreRecommended() async {
        guard let next = recommendedNextURL, !next.isEmpty, !loadingRecommended else { return }
        loadingRecommended = true
        defer { loadingRecommended = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelRecommended(nextURL: next) {
            let existing = Set(recommended.map(\.id))
            recommended.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            recommendedNextURL = resp.nextUrl
        }
    }

    func refreshRanking() async {
        loadingRanking = true
        defer { loadingRanking = false }
        let mode = Self.rankingModes[min(max(0, selectedRankModeIndex), Self.rankingModes.count - 1)].key
        let dateStr: String? = rankDate.map { date in
            let cal = Calendar(identifier: .gregorian)
            let c = cal.dateComponents([.year, .month, .day], from: date)
            return "\(c.year ?? 2026)-\(c.month ?? 1)-\(c.day ?? 1)"
        }
        if let resp = try? await PixAPRuntime.shared.api.getNovelRanking(mode: mode, date: dateStr) {
            ranking = resp.novels
            rankingNextURL = resp.nextUrl
        }
    }

    func loadMoreRanking() async {
        guard let next = rankingNextURL, !next.isEmpty, !loadingRanking else { return }
        loadingRanking = true
        defer { loadingRanking = false }
        let mode = Self.rankingModes[min(max(0, selectedRankModeIndex), Self.rankingModes.count - 1)].key
        if let resp = try? await PixAPRuntime.shared.api.getNovelRanking(mode: mode, nextURL: next) {
            let existing = Set(ranking.map(\.id))
            ranking.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            rankingNextURL = resp.nextUrl
        }
    }

    func refreshQuickView() async {
        loadingQuick = true
        defer { loadingQuick = false }
        switch selectedQuickSubTab {
        case 0:
            let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
            let userId = Int(uid) ?? 1
            if let resp = try? await PixAPRuntime.shared.api.getUserBookmarkNovels(
                userId: userId,
                restrict: bookmarkPrivate ? "private" : "public"
            ) {
                bookmarkedNovels = resp.novels
                bookmarkedNextURL = resp.nextUrl
            }
        case 1:
            if let resp = try? await PixAPRuntime.shared.api.getNovelFollow(restrict: "all") {
                followNovels = resp.novels
                followNextURL = resp.nextUrl
            }
        case 2:
            if let resp = try? await PixAPRuntime.shared.api.getNovelMarkers() {
                markedNovels = resp.markedNovels
                markersNextURL = resp.nextUrl
            }
        case 3:
            if let resp = try? await PixAPRuntime.shared.api.getWatchlistNovel() {
                watchlistSeries = resp.series
                watchlistNextURL = resp.nextUrl
            }
        case 4:
            historyRecords = (try? PixAPRuntime.shared.novelHistoryStore.all()) ?? []
        default:
            break
        }
    }

    func loadMoreBookmarks() async {
        guard let next = bookmarkedNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        loadingMoreQuick = true
        defer { loadingMoreQuick = false }
        let uid = (await PixAPRuntime.shared.auth.activeAccount())?.userId ?? "1"
        let userId = Int(uid) ?? 1
        if let resp = try? await PixAPRuntime.shared.api.getUserBookmarkNovels(
            userId: userId,
            restrict: bookmarkPrivate ? "private" : "public",
            nextURL: next
        ) {
            let existing = Set(bookmarkedNovels.map(\.id))
            bookmarkedNovels.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            bookmarkedNextURL = resp.nextUrl
        }
    }

    func loadMoreFollowNovels() async {
        guard let next = followNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        loadingMoreQuick = true
        defer { loadingMoreQuick = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelFollow(restrict: "all", nextURL: next) {
            let existing = Set(followNovels.map(\.id))
            followNovels.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            followNextURL = resp.nextUrl
        }
    }

    func loadMoreMarkers() async {
        guard let next = markersNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        loadingMoreQuick = true
        defer { loadingMoreQuick = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelMarkers(nextURL: next) {
            let existing = Set(markedNovels.map(\.id))
            markedNovels.append(contentsOf: resp.markedNovels.filter { !existing.contains($0.id) })
            markersNextURL = resp.nextUrl
        }
    }

    func loadMoreWatchlist() async {
        guard let next = watchlistNextURL, !next.isEmpty, !loadingQuick, !loadingMoreQuick else { return }
        loadingMoreQuick = true
        defer { loadingMoreQuick = false }
        if let resp = try? await PixAPRuntime.shared.api.getWatchlistNovel(nextURL: next) {
            let existing = Set(watchlistSeries.map(\.id))
            watchlistSeries.append(contentsOf: resp.series.filter { !existing.contains($0.id) })
            watchlistNextURL = resp.nextUrl
        }
    }

    func removeMarker(novelId: Int) async {
        let backup = markedNovels
        markedNovels.removeAll { $0.novel.id == novelId }
        do {
            try await PixAPRuntime.shared.api.deleteNovelMarker(novelId: novelId)
            PixAPHaptics.impact(.light)
            let lang = PixAPRuntime.shared.settings.language
            NativeHUD.showInfo(PixAPL10n.text("novel_cloud_marker_removed", language: lang, fallback: "已移除云端书签"))
        } catch {
            markedNovels = backup
            NativeHUD.showError(error.localizedDescription)
        }
    }

    func deleteHistory(novelId: Int) {
        try? PixAPRuntime.shared.novelHistoryStore.delete(novelId: novelId)
        historyRecords.removeAll { $0.novelId == novelId }
    }

    func clearHistory() {
        try? PixAPRuntime.shared.novelHistoryStore.deleteAll()
        historyRecords.removeAll()
    }

    func loadTrendTags() async {
        loadingTrends = true
        defer { loadingTrends = false }
        if let tags = try? await PixAPRuntime.shared.api.getNovelTrendTags() {
            trendTags = tags
        }
    }

    func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        applyLocalBookmark(novelId: novel.id, bookmarked: next)
        do {
            try await PixAPRuntime.shared.api.setNovelBookmark(
                novelId: novel.id,
                bookmarked: next,
                restrict: isPrivate ? "private" : "public"
            )
            NativeHUD.showSuccess(next ? (isPrivate ? "已悄悄收藏" : "已收藏小说") : "已取消收藏")
        } catch {
            applyLocalBookmark(novelId: novel.id, bookmarked: !next)
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func applyLocalBookmark(novelId: Int, bookmarked: Bool) {
        func patch(_ list: inout [PixivNovel]) {
            for idx in list.indices where list[idx].id == novelId {
                list[idx].isBookmarked = bookmarked
                list[idx].totalBookmarks += bookmarked ? 1 : -1
            }
        }
        patch(&recommended)
        patch(&ranking)
        patch(&bookmarkedNovels)
        patch(&followNovels)
    }
}

// MARK: - Novel Hub ViewController (Full Pure-Swift Novel Experience for iPhone, iPad & Mac)

final class NovelHubViewController: UIViewController {
    private let viewModel = NovelHubViewModel()

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack()

        let rootView = NovelHubRootView(
            viewModel: viewModel,
            onBackToArtworks: { [weak self] in self?.dismiss(animated: true) },
            onPickRankDate: { [weak self] in self?.presentRankDatePicker() },
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenMarkedNovel: { [weak self] novel, page in
                guard let self else { return }
                let vc = NovelReaderViewController(
                    novelId: novel.id,
                    preloadedNovel: novel,
                    startInReader: true,
                    initialPage: page
                )
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenNovelId: { [weak self] id in
                guard let self else { return }
                let vc = NovelReaderViewController(novelId: id, preloadedNovel: nil)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenSeries: { [weak self] seriesId in
                guard let self else { return }
                let vc = NovelSeriesViewController(seriesId: seriesId)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onOpenAuthor: { [weak self] userId in
                guard let self else { return }
                let vc = UserProfileViewController(userId: userId)
                let nav = UINavigationController(rootViewController: vc)
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onOpenSearch: { [weak self] keyword in
                guard let self else { return }
                let vc = NovelSearchResultViewController(keyword: keyword)
                self.navigationController?.pushViewController(vc, animated: true)
            }
        )
        let host = UIHostingController(rootView: rootView)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(title: "返回插画", action: #selector(handleEscape), input: UIKeyCommand.inputEscape, modifierFlags: []),
            UIKeyCommand(title: "小说推荐", action: #selector(selectTab0), input: "1", modifierFlags: .command),
            UIKeyCommand(title: "小说排行", action: #selector(selectTab1), input: "2", modifierFlags: .command),
            UIKeyCommand(title: "小说动态", action: #selector(selectTab2), input: "3", modifierFlags: .command),
            UIKeyCommand(title: "小说搜索", action: #selector(selectTab3), input: "4", modifierFlags: .command),
        ]
    }

    @objc private func handleEscape() { dismiss(animated: true) }
    @objc private func selectTab0() { viewModel.selectedTab = 0 }
    @objc private func selectTab1() { viewModel.selectedTab = 1 }
    @objc private func selectTab2() { viewModel.selectedTab = 2 }
    @objc private func selectTab3() { viewModel.selectedTab = 3 }

    private func presentRankDatePicker() {
        let initial = viewModel.rankDate ?? Date()
        guard let picker = RankDatePickerController(
            initial: initial,
            minimum: Calendar(identifier: .gregorian).date(from: DateComponents(year: 2010, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 1_262_304_000),
            maximum: Date(),
            onSelect: { [weak self] picked in
                guard let self, let picked, picked.count >= 3 else { return }
                let comps = DateComponents(year: picked[0], month: picked[1], day: picked[2])
                if let date = Calendar(identifier: .gregorian).date(from: comps) {
                    self.viewModel.rankDate = date
                    Task { await self.viewModel.refreshRanking() }
                }
            }
        ) else { return }
        present(picker, animated: true)
    }
}

private struct NovelHubRootView: View {
    @ObservedObject var viewModel: NovelHubViewModel
    let onBackToArtworks: () -> Void
    let onPickRankDate: () -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onOpenMarkedNovel: (PixivNovel, Int) -> Void
    let onOpenNovelId: (Int) -> Void
    let onOpenSeries: (Int) -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSearch: (String) -> Void

    private var gridColumns: [GridItem] {
        if UIDevice.current.isPadOrMac {
            return [
                GridItem(.flexible(), spacing: 14, alignment: .top),
                GridItem(.flexible(), spacing: 14, alignment: .top),
            ]
        }
        return [GridItem(.flexible(), spacing: 12, alignment: .top)]
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.pixapGroupedBackground
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                Group {
                    switch viewModel.selectedTab {
                    case 0: recommendedTab
                    case 1: rankingTab
                    case 2: quickViewTab
                    default: searchTab
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            viewModel.loadInitialIfNeeded(for: viewModel.selectedTab)
        }
        .onChange(of: viewModel.selectedTab) { _, next in
            viewModel.loadInitialIfNeeded(for: next)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            Button(action: onBackToArtworks) {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .semibold))
                    if UIDevice.current.isPadOrMac {
                        Text("插画")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, UIDevice.current.isPadOrMac ? 14 : 0)
                .frame(minWidth: 40, minHeight: 40)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .capsule)

            Spacer(minLength: 4)

            // 铁律：单层真液态玻璃分段切换器
            LiquidGlassSegmentedBar(
                titles: ["推荐", "排行", "动态", "搜索"],
                selectedIndex: $viewModel.selectedTab,
                height: 40
            )
            .frame(maxWidth: UIDevice.current.isPadOrMac ? 340 : 250)
            .frame(height: 40)

            Spacer(minLength: 4)

            if viewModel.selectedTab == 1 {
                Button(action: onPickRankDate) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(viewModel.rankDate != nil ? Color.accentColor : .primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
            } else {
                Color.clear.frame(width: UIDevice.current.isPadOrMac ? 72 : 40, height: 40)
            }
        }
    }

    // MARK: - Tab 0: Recommended

    private var recommendedTab: some View {
        novelGridScroll(
            novels: viewModel.recommended,
            isLoading: viewModel.loadingRecommended,
            emptyText: "暂无推荐小说",
            onRefresh: { await viewModel.refreshRecommended() },
            onLoadMore: { await viewModel.loadMoreRecommended() }
        )
    }

    // MARK: - Tab 1: Ranking

    private var rankingTab: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassSegmentedBar(
                    titles: NovelHubViewModel.rankingModes.map(\.title),
                    selectedIndex: $viewModel.selectedRankModeIndex,
                    height: 36
                )
                .frame(height: 36)
                .padding(.horizontal, 16)
            }
            .frame(height: 40)
            .onChange(of: viewModel.selectedRankModeIndex) { _, _ in
                Task { await viewModel.refreshRanking() }
            }

            novelGridScroll(
                novels: viewModel.ranking,
                isLoading: viewModel.loadingRanking,
                emptyText: "暂无排行小说",
                onRefresh: { await viewModel.refreshRanking() },
                onLoadMore: { await viewModel.loadMoreRanking() }
            )
        }
    }

    // MARK: - Tab 2: QuickView (收藏 / 关注 / 书签 / 追更 / 历史)

    private var quickViewTab: some View {
        let lang = PixAPRuntime.shared.settings.language
        let subTitles = [
            "收藏",
            "关注",
            PixAPL10n.text("novel_cloud_markers", language: lang, fallback: "书签"),
            "追更",
            "历史",
        ]
        return VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    LiquidGlassSegmentedBar(
                        titles: subTitles,
                        selectedIndex: $viewModel.selectedQuickSubTab,
                        height: 36
                    )
                    .frame(height: 36)

                    if viewModel.selectedQuickSubTab == 0 {
                        LiquidGlassSegmentedBar(
                            titles: ["公开", "私密"],
                            selectedIndex: Binding(
                                get: { viewModel.bookmarkPrivate ? 1 : 0 },
                                set: { viewModel.bookmarkPrivate = ($0 == 1) }
                            ),
                            height: 36
                        )
                        .frame(width: 112, height: 36)
                    } else if viewModel.selectedQuickSubTab == 4 && !viewModel.historyRecords.isEmpty {
                        Button("清空") {
                            viewModel.clearHistory()
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .glassEffect(.regular.interactive(), in: .capsule)
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 40)
            .onChange(of: viewModel.selectedQuickSubTab) { _, _ in
                Task { await viewModel.refreshQuickView() }
            }
            .onChange(of: viewModel.bookmarkPrivate) { _, _ in
                Task { await viewModel.refreshQuickView() }
            }

            switch viewModel.selectedQuickSubTab {
            case 0:
                novelGridScroll(
                    novels: viewModel.bookmarkedNovels,
                    isLoading: viewModel.loadingQuick,
                    emptyText: "暂无收藏的小说",
                    onRefresh: { await viewModel.refreshQuickView() },
                    onLoadMore: { await viewModel.loadMoreBookmarks() }
                )
            case 1:
                novelGridScroll(
                    novels: viewModel.followNovels,
                    isLoading: viewModel.loadingQuick,
                    emptyText: "关注作者暂无新小说",
                    onRefresh: { await viewModel.refreshQuickView() },
                    onLoadMore: { await viewModel.loadMoreFollowNovels() }
                )
            case 2:
                markersListView
            case 3:
                watchlistListView
            default:
                historyListView
            }
        }
    }

    private var markersListView: some View {
        let lang = PixAPRuntime.shared.settings.language
        return ScrollView {
            if viewModel.loadingQuick && viewModel.markedNovels.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.markedNovels.isEmpty {
                ContentUnavailableView(
                    PixAPL10n.text("novel_cloud_markers_empty", language: lang, fallback: "暂无云端小说书签"),
                    systemImage: "bookmark"
                )
                .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.markedNovels) { item in
                        Button {
                            onOpenMarkedNovel(item.novel, item.novelMarker.page)
                        } label: {
                            HStack(alignment: .top, spacing: 14) {
                                NovelAsyncImageView(source: item.novel.imageUrls.medium, contentMode: .fill)
                                    .frame(width: 72, height: 100)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    )

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(item.novel.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)

                                    HStack(spacing: 6) {
                                        NovelAsyncImageView(source: item.novel.user.profileImageUrls.medium, contentMode: .fill)
                                            .frame(width: 18, height: 18)
                                            .clipShape(Circle())
                                        Text(item.novel.user.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }

                                    HStack(spacing: 8) {
                                        Label(
                                            String(
                                                format: PixAPL10n.text("novel_marker_page_badge", language: lang, fallback: "书签 · 第 %d 页"),
                                                item.novelMarker.page
                                            ),
                                            systemImage: "bookmark.fill"
                                        )
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 3.5)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())

                                        Text("\(item.novel.textLength) 字")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 4)
                            }
                            .padding(12)
                            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                onOpenMarkedNovel(item.novel, item.novelMarker.page)
                            } label: {
                                Label(
                                    String(
                                        format: PixAPL10n.text("novel_cloud_marker_jump_page", language: lang, fallback: "跳转到云端书签（第 %d 页）"),
                                        item.novelMarker.page
                                    ),
                                    systemImage: "book.fill"
                                )
                            }
                            Button(role: .destructive) {
                                Task { await viewModel.removeMarker(novelId: item.novel.id) }
                            } label: {
                                Label(
                                    PixAPL10n.text("novel_cloud_marker_remove_action", language: lang, fallback: "移除云端书签"),
                                    systemImage: "bookmark.slash"
                                )
                            }
                        }
                        .onAppear {
                            if item.id == viewModel.markedNovels.last?.id {
                                Task { await viewModel.loadMoreMarkers() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)

                if viewModel.loadingMoreQuick {
                    ProgressView()
                        .padding(.bottom, 24)
                }
            }
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    private var watchlistListView: some View {
        ScrollView {
            if viewModel.loadingQuick && viewModel.watchlistSeries.isEmpty {
                ProgressView().padding(.top, 60)
            } else if viewModel.watchlistSeries.isEmpty {
                ContentUnavailableView("暂无追更小说系列", systemImage: "books.vertical")
                    .padding(.top, 60)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(viewModel.watchlistSeries) { series in
                        Button {
                            onOpenSeries(series.id)
                        } label: {
                            HStack(spacing: 14) {
                                NovelAsyncImageView(source: series.url, contentMode: .fill)
                                    .frame(width: 68, height: 92)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(series.title)
                                        .font(.system(size: 15.5, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    if let author = series.user?.name {
                                        Text(author)
                                            .font(.system(size: 13))
                                            .foregroundStyle(.secondary)
                                    }
                                    HStack(spacing: 8) {
                                        Label("已更 \(series.publishedContentCount) 话", systemImage: "doc.plaintext")
                                        Text(String(series.lastPublishedContentDatetime.prefix(10)))
                                    }
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(12)
                            .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            if series.id == viewModel.watchlistSeries.last?.id {
                                Task { await viewModel.loadMoreWatchlist() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 28)

                if viewModel.loadingMoreQuick {
                    ProgressView()
                        .padding(.bottom, 24)
                }
            }
        }
        .refreshable { await viewModel.refreshQuickView() }
    }

    private var historyListView: some View {
        Group {
            if viewModel.historyRecords.isEmpty {
                ContentUnavailableView("暂无小说阅读记录", systemImage: "clock")
            } else {
                List {
                    ForEach(viewModel.historyRecords) { rec in
                        Button {
                            onOpenNovelId(rec.novelId)
                        } label: {
                            HStack(spacing: 12) {
                                NovelAsyncImageView(source: rec.pictureUrl, contentMode: .fill)
                                    .frame(width: 52, height: 70)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(rec.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                    Text(rec.userName)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                viewModel.deleteHistory(novelId: rec.novelId)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    // MARK: - Tab 3: Search & Trending Novel Tags

    private var searchTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索小说关键词 / 小说 ID / 系列 ID", text: $viewModel.searchText)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .onSubmit {
                            let q = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !q.isEmpty { onOpenSearch(q) }
                        }
                    if !viewModel.searchText.isEmpty {
                        Button {
                            viewModel.searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)

                if let numericID = Int(viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)), numericID > 0 {
                    VStack(spacing: 0) {
                        quickJumpRow(title: "直达小说 #\(numericID)", subtitle: "Novel ID", symbol: "book") {
                            onOpenNovelId(numericID)
                        }
                        Divider().padding(.leading, 48)
                        quickJumpRow(title: "直达系列 #\(numericID)", subtitle: "Series ID", symbol: "books.vertical") {
                            onOpenSeries(numericID)
                        }
                        Divider().padding(.leading, 48)
                        quickJumpRow(title: "查看作者 #\(numericID)", subtitle: "User ID", symbol: "person") {
                            onOpenAuthor(numericID)
                        }
                    }
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(maxWidth: 620)
                    .frame(maxWidth: .infinity)
                }

                Text("热门小说标签")
                    .font(.system(size: 16, weight: .bold))
                    .padding(.horizontal, 4)

                let tagCols = Array(repeating: GridItem(.flexible(), spacing: 12), count: UIDevice.current.isPadOrMac ? 4 : 2)
                LazyVGrid(columns: tagCols, spacing: 12) {
                    ForEach(Array(viewModel.trendTags.enumerated()), id: \.offset) { _, tag in
                        Button {
                            onOpenSearch(tag.tag)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                NovelAsyncImageView(source: tag.coverURL, contentMode: .fill)
                                    .frame(height: 112)
                                    .clipped()
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.68)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("#\(tag.tag)")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    if let tr = tag.translatedName, !tr.isEmpty {
                                        Text(tr)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.white.opacity(0.82))
                                            .lineLimit(1)
                                    }
                                }
                                .padding(10)
                            }
                            .frame(height: 112)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
    }

    private func quickJumpRow(title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .buttonStyle(.plain)
    }

    private func novelGridScroll(
        novels: [PixivNovel],
        isLoading: Bool,
        emptyText: String,
        onRefresh: @escaping () async -> Void,
        onLoadMore: @escaping () async -> Void
    ) -> some View {
        ScrollView {
            if isLoading && novels.isEmpty {
                ProgressView()
                    .padding(.top, 72)
            } else if novels.isEmpty {
                ContentUnavailableView(emptyText, systemImage: "book.closed")
                    .padding(.top, 72)
            } else {
                LazyVGrid(columns: gridColumns, spacing: 12) {
                    ForEach(novels) { novel in
                        NovelCardRowView(
                            novel: novel,
                            onTap: { onOpenNovel(novel) },
                            onTapAuthor: { onOpenAuthor(novel.user.id) },
                            onTapSeries: { onOpenSeries($0) },
                            onToggleBookmark: { isPriv in
                                Task { await viewModel.toggleBookmark(novel: novel, isPrivate: isPriv) }
                            }
                        )
                        .onAppear {
                            if novel.id == novels.last?.id {
                                Task { await onLoadMore() }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
        }
        .refreshable {
            await onRefresh()
        }
    }
}

// MARK: - Novel Search Results Controller

final class NovelSearchResultViewController: UIViewController {
    private let keyword: String

    init(keyword: String) {
        self.keyword = keyword
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack()

        let root = NovelSearchResultRootView(
            initialKeyword: keyword,
            onBack: { [weak self] in
                guard let self else { return }
                if let nav = self.navigationController, nav.viewControllers.count > 1 {
                    nav.popViewController(animated: true)
                } else {
                    self.dismiss(animated: true)
                }
            },
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                self.navigationController?.pushViewController(
                    NovelReaderViewController(novelId: novel.id, preloadedNovel: novel),
                    animated: true
                )
            },
            onOpenAuthor: { [weak self] uid in
                guard let self else { return }
                let nav = UINavigationController(rootViewController: UserProfileViewController(userId: uid))
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onOpenSeries: { [weak self] sid in
                self?.navigationController?.pushViewController(NovelSeriesViewController(seriesId: sid), animated: true)
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
    }
}

private struct NovelSearchResultRootView: View {
    let initialKeyword: String
    let onBack: () -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenSeries: (Int) -> Void

    @State private var keyword: String
    @State private var sortKey = "date_desc"
    @State private var targetKey = "partial_match_for_tags"
    @State private var novels: [PixivNovel] = []
    @State private var nextURL: String?
    @State private var loading = false

    init(
        initialKeyword: String,
        onBack: @escaping () -> Void,
        onOpenNovel: @escaping (PixivNovel) -> Void,
        onOpenAuthor: @escaping (Int) -> Void,
        onOpenSeries: @escaping (Int) -> Void
    ) {
        self.initialKeyword = initialKeyword
        self.onBack = onBack
        self.onOpenNovel = onOpenNovel
        self.onOpenAuthor = onOpenAuthor
        self.onOpenSeries = onOpenSeries
        _keyword = State(initialValue: initialKeyword)
    }

    private var cols: [GridItem] {
        UIDevice.current.isPadOrMac
            ? [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
            : [GridItem(.flexible())]
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索小说", text: $keyword)
                        .textFieldStyle(.plain)
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            HStack(spacing: 10) {
                Menu {
                    Button("最新") { sortKey = "date_desc"; Task { await runSearch() } }
                    Button("从旧到新") { sortKey = "date_asc"; Task { await runSearch() } }
                    Button("按热度") { sortKey = "popular_desc"; Task { await runSearch() } }
                } label: {
                    Label(sortLabel, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Menu {
                    Button("标签部分一致") { targetKey = "partial_match_for_tags"; Task { await runSearch() } }
                    Button("标签完全一致") { targetKey = "exact_match_for_tags"; Task { await runSearch() } }
                    Button("正文匹配") { targetKey = "text"; Task { await runSearch() } }
                    Button("关键词") { targetKey = "keyword"; Task { await runSearch() } }
                } label: {
                    Label(targetLabel, systemImage: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                }
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView {
                if loading && novels.isEmpty {
                    ProgressView().padding(.top, 64)
                } else if novels.isEmpty {
                    ContentUnavailableView("未找到相关小说", systemImage: "magnifyingglass")
                        .padding(.top, 64)
                } else {
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(novels) { novel in
                            NovelCardRowView(
                                novel: novel,
                                onTap: { onOpenNovel(novel) },
                                onTapAuthor: { onOpenAuthor(novel.user.id) },
                                onTapSeries: { onOpenSeries($0) },
                                onToggleBookmark: { isPriv in
                                    Task { await toggleBookmark(novel: novel, isPrivate: isPriv) }
                                }
                            )
                            .onAppear {
                                if novel.id == novels.last?.id {
                                    Task { await loadMore() }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 28)
                }
            }
        }
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .task { await runSearch() }
    }

    private var sortLabel: String {
        switch sortKey {
        case "date_asc": return "从旧到新"
        case "popular_desc": return "按热度"
        default: return "最新"
        }
    }

    private var targetLabel: String {
        switch targetKey {
        case "exact_match_for_tags": return "标签完全一致"
        case "text": return "正文"
        case "keyword": return "关键词"
        default: return "标签部分一致"
        }
    }

    private func runSearch() async {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        loading = true
        defer { loading = false }
        if let resp = try? await PixAPRuntime.shared.api.searchNovels(word: q, sort: sortKey, searchTarget: targetKey) {
            novels = resp.novels
            nextURL = resp.nextUrl
        }
    }

    private func loadMore() async {
        guard let next = nextURL, !next.isEmpty, !loading else { return }
        loading = true
        defer { loading = false }
        if let resp = try? await PixAPRuntime.shared.api.searchNovels(word: keyword, nextURL: next) {
            let ids = Set(novels.map(\.id))
            novels.append(contentsOf: resp.novels.filter { !ids.contains($0.id) })
            nextURL = resp.nextUrl
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
            novels[idx].isBookmarked = next
        }
        try? await PixAPRuntime.shared.api.setNovelBookmark(
            novelId: novel.id,
            bookmarked: next,
            restrict: isPrivate ? "private" : "public"
        )
    }
}

// MARK: - Novel Series Detail Controller

final class NovelSeriesViewController: UIViewController {
    private let seriesId: Int

    init(seriesId: Int) {
        self.seriesId = seriesId
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pixapGroupedBackground
        navigationController?.enableSystemEdgeSwipeBack()

        let root = NovelSeriesRootView(
            seriesId: seriesId,
            onBack: { [weak self] in
                guard let self else { return }
                if let nav = self.navigationController, nav.viewControllers.count > 1 {
                    nav.popViewController(animated: true)
                } else {
                    self.dismiss(animated: true)
                }
            },
            onOpenAuthor: { [weak self] uid in
                guard let self else { return }
                let nav = UINavigationController(rootViewController: UserProfileViewController(userId: uid))
                nav.setNavigationBarHidden(true, animated: false)
                nav.modalPresentationStyle = .overFullScreen
                nav.modalPresentationCapturesStatusBarAppearance = true
                nav.enableSystemEdgeSwipeBack()
                self.present(nav, animated: true)
            },
            onOpenNovel: { [weak self] novel in
                guard let self else { return }
                let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
                self.navigationController?.pushViewController(vc, animated: true)
            },
            onShare: { [weak self] title in
                guard let self else { return }
                let link = "https://www.pixiv.net/novel/series/\(self.seriesId)"
                let av = UIActivityViewController(activityItems: ["\(title)\n\(link)"], applicationActivities: nil)
                if let pop = av.popoverPresentationController {
                    pop.sourceView = self.view
                    pop.sourceRect = CGRect(x: self.view.bounds.midX, y: 72, width: 1, height: 1)
                }
                self.present(av, animated: true)
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        navigationController?.enableSystemEdgeSwipeBack()
    }
}

private struct NovelSeriesRootView: View {
    let seriesId: Int
    let onBack: () -> Void
    let onOpenAuthor: (Int) -> Void
    let onOpenNovel: (PixivNovel) -> Void
    let onShare: (String) -> Void

    @State private var detail: PixivNovelSeriesDetail?
    @State private var novels: [PixivNovel] = []
    @State private var nextURL: String?
    @State private var loading = true
    @State private var loadingMore = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.pixapGroupedBackground.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 56)

                    if let detail {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 10) {
                                Button { onOpenAuthor(detail.user.id) } label: {
                                    HStack(spacing: 8) {
                                        NovelAsyncImageView(source: detail.user.profileImageUrls.medium, contentMode: .fill)
                                            .frame(width: 30, height: 30)
                                            .clipShape(Circle())
                                        Text(detail.user.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.primary)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button {
                                    Task { await toggleWatchlist() }
                                } label: {
                                    Label(
                                        detail.watchlistAdded ? "已在追更" : "加入追更",
                                        systemImage: detail.watchlistAdded ? "checkmark.circle.fill" : "plus.circle"
                                    )
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(detail.watchlistAdded ? Color.primary : Color.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(
                                        detail.watchlistAdded
                                            ? AnyShapeStyle(Color(uiColor: .tertiarySystemFill))
                                            : AnyShapeStyle(Color.accentColor),
                                        in: Capsule()
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            Text(detail.title)
                                .font(.system(size: 20, weight: .bold))
                                .textSelection(.enabled)

                            HStack(spacing: 12) {
                                Label("\(detail.contentCount) 话", systemImage: "doc.plaintext")
                                Label("\(detail.totalCharacterCount) 字", systemImage: "text.alignleft")
                                if detail.isConcluded {
                                    Text("已完结")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.14), in: Capsule())
                                }
                            }
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)

                            if !detail.caption.isEmpty {
                                Text(detail.caption)
                                    .font(.system(size: 14))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(16)
                        .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

                        Text("章节列表")
                            .font(.system(size: 16, weight: .bold))
                            .padding(.horizontal, 4)

                        LazyVStack(spacing: 10) {
                            ForEach(novels) { novel in
                                NovelCardRowView(
                                    novel: novel,
                                    onTap: { onOpenNovel(novel) },
                                    onTapAuthor: { onOpenAuthor(novel.user.id) },
                                    onTapSeries: { _ in },
                                    onToggleBookmark: { isPriv in
                                        Task { await toggleBookmark(novel: novel, isPrivate: isPriv) }
                                    }
                                )
                                .onAppear {
                                    if novel.id == novels.last?.id {
                                        Task { await loadMoreSeries() }
                                    }
                                }
                            }
                            if loadingMore {
                                ProgressView()
                                    .padding(.vertical, 12)
                            }
                        }
                    } else if loading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                    } else {
                        ContentUnavailableView("无法加载系列详情", systemImage: "books.vertical")
                            .padding(.top, 80)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }

            HStack {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)

                Spacer()

                Button {
                    onShare(detail?.title ?? "Pixiv 小说系列")
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
        .task { await loadSeries() }
    }

    private func loadSeries() async {
        loading = true
        defer { loading = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId) {
            detail = resp.novelSeriesDetail
            novels = resp.novels
            nextURL = resp.nextUrl
        }
    }

    private func loadMoreSeries() async {
        guard let next = nextURL, !next.isEmpty, !loading, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        if let resp = try? await PixAPRuntime.shared.api.getNovelSeries(seriesId: seriesId, nextURL: next) {
            let existing = Set(novels.map(\.id))
            novels.append(contentsOf: resp.novels.filter { !existing.contains($0.id) })
            nextURL = resp.nextUrl
        }
    }

    private func toggleWatchlist() async {
        guard var current = detail else { return }
        let next = !current.watchlistAdded
        current.watchlistAdded = next
        detail = current
        do {
            try await PixAPRuntime.shared.api.toggleWatchlistNovel(seriesId: seriesId, add: next)
            NativeHUD.showSuccess(next ? "已加入追更列表" : "已移出追更列表")
        } catch {
            current.watchlistAdded = !next
            detail = current
            NativeHUD.showError(error.localizedDescription)
        }
    }

    private func toggleBookmark(novel: PixivNovel, isPrivate: Bool) async {
        let next = !novel.isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == novel.id }) {
            novels[idx].isBookmarked = next
        }
        try? await PixAPRuntime.shared.api.setNovelBookmark(
            novelId: novel.id,
            bookmarked: next,
            restrict: isPrivate ? "private" : "public"
        )
    }
}
