import AppKit
import PixAPCore
import SwiftUI

// MARK: - Spotlight-Style Endless Horizontal Progress Bar (Native macOS)

struct MacSpotlightEndlessProgressBar: View {
    var isAnimating: Bool = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))

                if isAnimating {
                    if reduceMotion {
                        Capsule()
                            .fill(Color.accentColor.opacity(0.65))
                            .frame(width: width * 0.42)
                    } else {
                        TimelineView(.animation) { timeline in
                            let t = timeline.date.timeIntervalSinceReferenceDate
                            let period: Double = 1.45
                            let phase = (t.truncatingRemainder(dividingBy: period)) / period
                            // Non-linear ease-in-out sweep matching iOS NonLinearHorizontalProgressBar(.spotlight)
                            let eased = phase < 0.5
                                ? 2 * phase * phase
                                : 1 - pow(-2 * phase + 2, 2) / 2
                            let barFrac = 0.22 + 0.24 * sin(phase * .pi)
                            let barWidth = max(28, width * barFrac)
                            let travel = width + barWidth
                            let x = -barWidth + travel * eased
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.accentColor.opacity(0.55),
                                            Color.accentColor,
                                            Color.accentColor.opacity(0.75),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: barWidth)
                                .offset(x: x)
                        }
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

// MARK: - Square Subscription List Cover (4-Quad Collage / Single / Kaomoji)

struct MacSubscriptionSquareCoverView: View {
    let coverDisplay: SubscriptionCoverDisplay
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    init(coverDisplay: SubscriptionCoverDisplay, cornerRadius: CGFloat = 12) {
        self.coverDisplay = coverDisplay
        self.cornerRadius = cornerRadius
    }

    private var placeholderSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.primary.opacity(0.05)
    }

    var body: some View {
        ZStack {
            placeholderSurface
            switch coverDisplay {
            case let .emptyKaomoji(face):
                Text(face)
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .padding(8)

            case let .single(url):
                MacAsyncImageView(urlString: url, maxPixelSize: 480, contentMode: .fill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()

            case let .quad(urls):
                let safe = Array(urls.prefix(4))
                VStack(spacing: 1.5) {
                    HStack(spacing: 1.5) {
                        quadCell(safe[0])
                        quadCell(safe[1])
                    }
                    HStack(spacing: 1.5) {
                        quadCell(safe[2])
                        quadCell(safe[3])
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
        )
    }

    private func quadCell(_ url: String) -> some View {
        MacAsyncImageView(urlString: url, maxPixelSize: 280, contentMode: .fill)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }
}

// MARK: - Empty Default Onboarding Card

struct MacSubscriptionEmptyOnboardingCard: View {
    let language: AppLanguage
    let onPrimaryAction: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(t("subscription_lists_title", "订阅清单"))
                            .font(.headline)
                        Text(t("subscription_experimental_badge", "实验性"))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                    }
                    Text(t("subscription_onboarding_subtitle", "自由组合喜爱的 Tag 与创作者，打造你的专属信息流"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                guideBullet(icon: "tag.fill", text: t("subscription_guide_tip_sources", "在一个清单中自由混搭多个 Tag 与创作者，支持插画与小说双模式"))
                guideBullet(icon: "line.3.horizontal.decrease.circle.fill", text: t("subscription_guide_tip_filters", "支持屏蔽词、必须包含关键词、人气标签与 AI 筛选条件"))
                guideBullet(icon: "pin.fill", text: t("subscription_guide_tip_mac_pin", "可将常用清单固定到侧边栏，或直接在「动态 → 订阅」一键切换浏览"))
            }

            Button(action: onPrimaryAction) {
                Label(t("subscription_onboarding_cta", "开始配置默认清单"), systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(20)
        .frame(maxWidth: 580, alignment: .leading)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.06) : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
        )
    }

    private func guideBullet(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 16, alignment: .center)
                .padding(.top, 2)
            Text(text)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Native macOS Subscription Feed ViewModel (`@StateObject` with `deinit` Cancellation)

@MainActor
final class MacSubscriptionFeedModel: ObservableObject {
    private final class CancellationBox: @unchecked Sendable {
        private let lock = NSLock()
        private var startTask: Task<Void, Never>?
        private var engine: SubscriptionFeedEngine?

        func replace(startTask: Task<Void, Never>?, engine: SubscriptionFeedEngine?) {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = startTask
                self.engine = engine
                return prev
            }
            oldTask?.cancel()
            if let oldEngine, oldEngine !== engine {
                Task { await oldEngine.cancel() }
            }
        }

        func setStartTask(_ task: Task<Void, Never>?) {
            let old: Task<Void, Never>? = lock.withLock {
                let prev = self.startTask
                self.startTask = task
                return prev
            }
            old?.cancel()
        }

        func cancelAll() {
            let (oldTask, oldEngine): (Task<Void, Never>?, SubscriptionFeedEngine?) = lock.withLock {
                let prev = (self.startTask, self.engine)
                self.startTask = nil
                self.engine = nil
                return prev
            }
            oldTask?.cancel()
            if let oldEngine {
                Task { await oldEngine.cancel() }
            }
        }
    }

    @Published var illusts: [PixivIllust] = []
    @Published var novels: [PixivNovel] = []
    @Published var isPreparingContent = false
    @Published var isRateLimited = false
    @Published var hasMore = false
    @Published var hasLoadedAtLeastOnce = false

    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private var sessionGeneration: UInt64 = 0
    private var lastLoadedSignature: String?
    private var illustIdToEngineIndex: [Int: Int] = [:]
    private var novelIdToEngineIndex: [Int: Int] = [:]
    private var illustBookmarkOverrides: [Int: Bool] = [:]
    private var novelBookmarkOverrides: [Int: Bool] = [:]
    private var emptyFilterBackfillRemaining = 0

    deinit {
        cancellationBox.cancelAll()
    }

    func signature(for list: SubscriptionList, accountKey: String) -> String {
        let tagSig = list.tags.map(\.id).joined(separator: ",")
        let creatorSig = list.creators.map { String($0.userId) }.joined(separator: ",")
        let blockSig = list.blockedKeywords.joined(separator: ",")
        let reqSig = list.filter.mustIncludeKeywords.joined(separator: ",")
        return "\(accountKey)|\(list.id.uuidString)|\(list.mode.rawValue)|\(tagSig)|\(creatorSig)|\(blockSig)|\(reqSig)|\(list.filter.minBookmarks)|\(list.filter.aiFilterType)|\(list.filter.dateRange.rawValue)|\(list.filter.searchTarget)"
    }

    func cancel() {
        // When content is already loaded and idle, preserve `engine` & `lastLoadedSignature`
        // so switching back to `动态 -> 订阅` keeps the loaded feed, scroll position & pagination.
        if !isPreparingContent && (!illusts.isEmpty || !novels.isEmpty) {
            cancellationBox.setStartTask(nil)
            return
        }
        sessionGeneration &+= 1
        engine = nil
        cancellationBox.cancelAll()
        lastLoadedSignature = nil
        isPreparingContent = false
    }

    func invalidateSignature() {
        lastLoadedSignature = nil
    }

    func startIfNeeded(for list: SubscriptionList, runtime: PixAPRuntime, force: Bool) {
        let accountKey = runtime.activeAccountKey
        let sig = signature(for: list, accountKey: accountKey)
        if !force, sig == lastLoadedSignature, engine != nil {
            return
        }
        lastLoadedSignature = sig
        sessionGeneration &+= 1
        let expectedGen = sessionGeneration
        engine = nil
        cancellationBox.cancelAll()
        illusts = []
        novels = []
        illustIdToEngineIndex = [:]
        novelIdToEngineIndex = [:]
        illustBookmarkOverrides = [:]
        novelBookmarkOverrides = [:]
        emptyFilterBackfillRemaining = 3
        isRateLimited = false
        hasMore = false
        hasLoadedAtLeastOnce = false

        guard !list.isEmptySources else {
            isPreparingContent = false
            hasLoadedAtLeastOnce = true
            return
        }

        isPreparingContent = true
        let dataSource = PixivSubscriptionFeedDataSource(api: runtime.api)
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)

        let task = Task { [weak self] in
            guard let self else { return }
            let muteSnapshot = await runtime.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self, self.sessionGeneration == expectedGen, self.engine === newEngine else { return }
                    self.applySnapshot(snap, list: list, runtime: runtime, accountKey: accountKey, expectedGen: expectedGen)
                }
            }
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.start(list: list, muteSnapshot: muteSnapshot)
            guard !Task.isCancelled, self.sessionGeneration == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.applySnapshot(initial, list: list, runtime: runtime, accountKey: accountKey, expectedGen: expectedGen)
        }
        cancellationBox.setStartTask(task)
    }

    func markVisibleIllust(id: Int) {
        guard let engine, let engineIdx = illustIdToEngineIndex[id] else { return }
        Task { await engine.markVisibleMaxIndex(engineIdx) }
    }

    func markVisibleNovel(at displayedIndex: Int) {
        guard let engine, novels.indices.contains(displayedIndex) else { return }
        let id = novels[displayedIndex].id
        if let engineIdx = novelIdToEngineIndex[id] {
            Task { await engine.markVisibleMaxIndex(engineIdx) }
        }
        if displayedIndex >= max(0, novels.count - 6) {
            loadMore()
        }
    }

    func loadMore() {
        guard let engine, hasMore, !isPreparingContent, !isRateLimited else { return }
        let expectedGen = sessionGeneration
        let activeEngine = engine
        Task { [weak self] in
            guard let self, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
            _ = await activeEngine.loadMore()
        }
    }

    func setIllustBookmark(id: Int, isBookmarked: Bool) {
        illustBookmarkOverrides[id] = isBookmarked
        if let idx = illusts.firstIndex(where: { $0.id == id }) {
            illusts[idx].isBookmarked = isBookmarked
        }
    }

    func setNovelBookmark(id: Int, isBookmarked: Bool) {
        novelBookmarkOverrides[id] = isBookmarked
        if let idx = novels.firstIndex(where: { $0.id == id }) {
            novels[idx].isBookmarked = isBookmarked
        }
    }

    func removeMutedIllusts(using runtime: PixAPRuntime, allowAI: Bool) {
        let current = illusts
        let expectedGen = sessionGeneration
        Task {
            let filtered = await runtime.filterMuted(current, allowAI: allowAI)
            await MainActor.run { [weak self] in
                guard let self, self.sessionGeneration == expectedGen else { return }
                self.illusts = filtered
            }
        }
    }

    private func applySnapshot(
        _ snap: SubscriptionFeedSnapshot,
        list: SubscriptionList,
        runtime: PixAPRuntime,
        accountKey: String,
        expectedGen: UInt64
    ) {
        isPreparingContent = snap.isPreparingContent
        isRateLimited = snap.isRateLimited
        hasMore = snap.hasMore
        if !snap.isPreparingContent || snap.itemCount > 0 {
            hasLoadedAtLeastOnce = true
        }

        let allowAI = list.filter.aiFilterType == 2
        let displayedCount: Int

        if list.mode == .illust {
            var mapped: [PixivIllust] = []
            var idMap: [Int: Int] = [:]
            mapped.reserveCapacity(snap.illusts.count)
            for (engineIdx, item) in snap.illusts.enumerated() {
                guard runtime.evaluateContentFilter(for: item, allowAI: allowAI) != .hide else { continue }
                var patched = item
                if let override = illustBookmarkOverrides[item.id] {
                    patched.isBookmarked = override
                }
                mapped.append(patched)
                idMap[item.id] = engineIdx
            }
            illustIdToEngineIndex = idMap
            illusts = mapped
            displayedCount = mapped.count
        } else {
            var mapped: [PixivNovel] = []
            var idMap: [Int: Int] = [:]
            mapped.reserveCapacity(snap.novels.count)
            for (engineIdx, novel) in snap.novels.enumerated() {
                guard MacHomeNovelFilter.contentFilterDecision(for: novel, allowAI: allowAI, runtime: runtime) != .hide else {
                    continue
                }
                var patched = novel
                if let override = novelBookmarkOverrides[novel.id] {
                    patched.isBookmarked = override
                }
                mapped.append(patched)
                idMap[novel.id] = engineIdx
            }
            novelIdToEngineIndex = idMap
            novels = mapped
            displayedCount = mapped.count
        }

        if displayedCount > 0 {
            emptyFilterBackfillRemaining = 0
        } else if !snap.isPreparingContent,
                  !snap.isRateLimited,
                  snap.hasMore,
                  emptyFilterBackfillRemaining > 0,
                  let activeEngine = engine {
            emptyFilterBackfillRemaining -= 1
            Task { [weak self] in
                guard let self, self.sessionGeneration == expectedGen, self.engine === activeEngine else { return }
                _ = await activeEngine.loadMore()
            }
        }

        if !snap.coverCandidateURLs.isEmpty {
            let listId = list.id
            let candidates = snap.coverCandidateURLs
            let store = runtime.subscriptionListStore
            Task.detached(priority: .utility) {
                _ = try? store.updateCoverURLsIfEligible(
                    listId: listId,
                    forAccountKey: accountKey,
                    candidateURLs: candidates
                )
            }
        }
    }
}

// MARK: - Reusable Live Dual-Mode Feed Session View (Used by Dynamic Tab, Pinned Sidebar & Preview)

struct MacSubscriptionFeedSessionView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var model = MacSubscriptionFeedModel()

    let list: SubscriptionList
    let isActive: Bool
    var allowGlobalRefresh: Bool = true
    var refreshToken: Int = 0
    var headerView: AnyView? = nil
    var onEditList: (() -> Void)? = nil

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let allowAI = list.filter.aiFilterType == 2
        ZStack(alignment: .bottom) {
            Group {
                if list.isEmptySources {
                    VStack(spacing: 0) {
                        if let headerView { headerView }
                        emptyState(message: t("subscription_preview_empty_sources", "该清单暂未添加 Tag 或作者，请先编辑添加。"))
                    }
                } else if model.isPreparingContent && displayedCount == 0 {
                    VStack(spacing: 0) {
                        if let headerView { headerView }
                        initialPreparingView
                    }
                } else if model.hasLoadedAtLeastOnce && displayedCount == 0 {
                    VStack(spacing: 0) {
                        if let headerView { headerView }
                        emptyState(
                            message: model.isRateLimited
                                ? t("subscription_rate_limited_hint", "请求过于频繁，请稍后再试")
                                : t("subscription_preview_no_results", "暂未找到符合当前筛选条件的作品")
                        )
                    }
                } else if list.mode == .illust {
                    MacWaterfallCollectionView(
                        illusts: model.illusts,
                        rankOffset: nil,
                        isLoadingMore: model.isPreparingContent || model.isRateLimited,
                        showLoadingFooter: false,
                        allowAI: allowAI,
                        headerView: headerView,
                        onReachEnd: { model.loadMore() },
                        onVisibleMaxIllustIDChanged: { id in model.markVisibleIllust(id: id) },
                        onAction: { action in
                            appState.handleArtworkAction(
                                action,
                                onBookmarkChanged: { id, state in
                                    model.setIllustBookmark(id: id, isBookmarked: state)
                                },
                                onMuted: { _ in
                                    model.removeMutedIllusts(using: appState.runtime, allowAI: allowAI)
                                }
                            )
                        }
                    )
                } else {
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            if let headerView { headerView }
                            MacNovelCardGridView(
                                novels: model.novels,
                                rankOffset: nil,
                                isLoadingMore: model.isPreparingContent || model.isRateLimited,
                                showLoadingFooter: false,
                                onReachEnd: { model.loadMore() },
                                onItemAppear: { idx in model.markVisibleNovel(at: idx) },
                                onAction: { action in
                                    appState.handleNovelAction(action) { id, state in
                                        model.setNovelBookmark(id: id, isBookmarked: state)
                                    }
                                }
                            )
                            .padding(.horizontal, 16)
                            .padding(.bottom, 56)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Floating bottom endless progress bar when loading more or rate limited
            if displayedCount > 0 && (model.isPreparingContent || model.isRateLimited) {
                bottomLoadingRibbon
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: false)
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: false)
            } else {
                model.cancel()
            }
        }
        .onChange(of: list) { _, updated in
            if isActive {
                model.startIfNeeded(for: updated, runtime: appState.runtime, force: false)
            } else {
                model.invalidateSignature()
            }
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            guard isActive && allowGlobalRefresh else { return }
            model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
        }
        .onChange(of: refreshToken) { _, _ in
            guard isActive else { return }
            model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
        }
        .onChange(of: appState.sessionIdentity) { _, _ in
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapIllustBookmarkDidChange)) { note in
            guard let id = note.userInfo?["illustId"] as? Int,
                  let isBookmarked = note.userInfo?["isBookmarked"] as? Bool else { return }
            model.setIllustBookmark(id: id, isBookmarked: isBookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMacNovelBookmarkDidChange)) { note in
            guard let id = note.userInfo?["novelId"] as? Int,
                  let isBookmarked = note.userInfo?["bookmarked"] as? Bool else { return }
            model.setNovelBookmark(id: id, isBookmarked: isBookmarked)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { note in
            let cat = AppSettingsStore.changeCategory(from: note)
            guard cat.requiresFeedRefetch else { return }
            model.invalidateSignature()
            if isActive {
                model.startIfNeeded(for: list, runtime: appState.runtime, force: true)
            }
        }
    }

    private var displayedCount: Int {
        list.mode == .illust ? model.illusts.count : model.novels.count
    }

    private var initialPreparingView: some View {
        VStack(spacing: 12) {
            MacSpotlightEndlessProgressBar(isAnimating: true)
                .frame(maxWidth: 320)
            Text(t("subscription_preparing_content", "准备清单内容…"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private var bottomLoadingRibbon: some View {
        VStack(spacing: 6) {
            if model.isPreparingContent {
                MacSpotlightEndlessProgressBar(isAnimating: true)
                    .frame(width: 240)
                Text(t("subscription_preparing_content", "准备清单内容…"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            } else if model.isRateLimited {
                Label(
                    t("subscription_rate_limited_hint", "请求过于频繁，已自动放慢加载速度"),
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
        .padding(.bottom, 16)
    }

    private func emptyState(message: String) -> some View {
        VStack(spacing: 12) {
            Text(list.emptyKaomoji)
                .font(.system(size: 32, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let onEditList {
                Button(t("subscription_edit_title", "编辑订阅清单"), action: onEditList)
                    .buttonStyle(.glass)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }
}

// MARK: - Dynamic -> Subscriptions Tab View (4th Tab in `MacFeedView`)

struct MacSubscriptionDynamicTabView: View {
    @EnvironmentObject private var appState: MacAppState
    let isActive: Bool

    @State private var lists: [SubscriptionList] = []
    @State private var selectedListId: UUID?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    private var isSingleEmptyDefaultList: Bool {
        lists.count == 1 && lists[0].isEmptySources
    }

    private var activeList: SubscriptionList? {
        if let selectedListId, let hit = lists.first(where: { $0.id == selectedListId }) {
            return hit
        }
        return lists.first
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        Group {
            if isSingleEmptyDefaultList, let defaultList = lists.first {
                ScrollView {
                    HStack {
                        Spacer(minLength: 0)
                        MacSubscriptionEmptyOnboardingCard(language: lang) {
                            appState.pushDestination(.subscriptionEditor(listId: defaultList.id))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(24)
                }
            } else if let list = activeList {
                MacSubscriptionFeedSessionView(
                    list: list,
                    isActive: isActive,
                    allowGlobalRefresh: appState.navigationPath.isEmpty,
                    headerView: AnyView(listSwitcherHeader(activeList: list)),
                    onEditList: {
                        appState.pushDestination(.subscriptionEditor(listId: list.id))
                    }
                )
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { reloadLists() }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in reloadLists() }
        .onChange(of: appState.sessionIdentity) { _, _ in
            selectedListId = nil
            reloadLists()
        }
    }

    private func listSwitcherHeader(activeList: SubscriptionList) -> some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(lists) { item in
                        let selected = item.id == activeList.id
                        MacFeedPillButton(title: item.name, isSelected: selected) {
                            selectedListId = item.id
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Button {
                appState.pushDestination(.subscriptionEditor(listId: activeList.id))
            } label: {
                Label(t("edit", "编辑"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func reloadLists() {
        let rt = appState.runtime
        let loaded = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        lists = loaded
        if let sel = selectedListId, !loaded.contains(where: { $0.id == sel }) {
            selectedListId = loaded.first?.id
        } else if selectedListId == nil {
            selectedListId = loaded.first?.id
        }
    }
}

// MARK: - Single-List Feed View (For Pinned macOS Sidebar Entry & Manager Preview)

struct MacSubscriptionSingleListFeedView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let listId: UUID
    var isPreviewMode: Bool = false

    @State private var list: SubscriptionList?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }

    var body: some View {
        let _ = appState.subscriptionListsRevision
        Group {
            if let list {
                MacSubscriptionFeedSessionView(
                    list: list,
                    isActive: true,
                    allowGlobalRefresh: isPreviewMode || appState.navigationPath.isEmpty,
                    refreshToken: isPreviewMode ? 0 : appState.pinnedSubscriptionRefreshRevision,
                    headerView: AnyView(headerStrip(for: list)),
                    onEditList: {
                        appState.pushDestination(.subscriptionEditor(listId: list.id))
                    }
                )
                .navigationTitle(list.name)
            } else {
                VStack(spacing: 10) {
                    Text("(・ω・)")
                        .font(.system(size: 30, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                    Text(t("subscription_list_not_found", "该订阅清单不存在或已被删除"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { reloadList() }
        .onChange(of: listId) { _, _ in reloadList() }
        .onChange(of: appState.subscriptionListsRevision) { _, _ in reloadList() }
        .onChange(of: appState.sessionIdentity) { _, _ in reloadList() }
    }

    private func headerStrip(for list: SubscriptionList) -> some View {
        HStack(spacing: 10) {
            if isPreviewMode {
                Label(
                    t("subscription_preview_banner_hint", "当前为管理预览视图，日常浏览请前往「动态 → 订阅」"),
                    systemImage: "eye"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: list.mode == .novel ? "text.book.closed" : "photo.on.rectangle.angled")
                        .foregroundStyle(Color.accentColor)
                    Text(list.name)
                        .font(.subheadline.weight(.semibold))
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text("\(list.tags.count) Tag · \(list.creators.count) \(t("subscription_creators_label", "创作者"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            Button {
                togglePin(list)
            } label: {
                Label(
                    list.isPinnedToMacSidebar
                        ? t("subscription_unpin_sidebar", "取消固定")
                        : t("subscription_pin_sidebar", "固定到侧边栏"),
                    systemImage: list.isPinnedToMacSidebar ? "pin.slash" : "pin"
                )
                .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)

            Button {
                appState.pushDestination(.subscriptionEditor(listId: list.id))
            } label: {
                Label(t("edit", "编辑"), systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(colorScheme == .dark ? Color.white.opacity(0.03) : Color.primary.opacity(0.02))
    }

    private func reloadList() {
        let rt = appState.runtime
        let all = (try? rt.subscriptionListStore.lists(
            forAccountKey: rt.activeAccountKey,
            defaultListName: t("subscription_default_list_name", "默认清单")
        )) ?? []
        list = all.first(where: { $0.id == listId })
    }

    private func togglePin(_ current: SubscriptionList) {
        let rt = appState.runtime
        let target = !current.isPinnedToMacSidebar
        do {
            _ = try rt.subscriptionListStore.setPinnedToMacSidebar(
                target,
                listId: current.id,
                forAccountKey: rt.activeAccountKey
            )
            reloadList()
            appState.showToast(
                target
                    ? t("subscription_pinned_toast", "已固定到侧边栏")
                    : t("subscription_unpinned_toast", "已从侧边栏取消固定")
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
