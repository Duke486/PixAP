import PixAPCore
import SwiftUI
import UIKit

// MARK: - Remote / Demo Thumbnail Loader (Backed by NativeArtworkImageLoader)

struct SubscriptionRemoteThumbnailView: View {
    let urlString: String
    var maxPixelDimension: CGFloat = 360
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?
    @State private var loaderToken: UUID?
    @State private var loadedURL: String?

    var body: some View {
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .onAppear {
                loadIfNeeded()
            }
            .onChange(of: urlString) { _, _ in
                loadIfNeeded()
            }
            .onDisappear {
                cancelLoad()
            }
    }

    private func loadIfNeeded() {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            cancelLoad()
            image = nil
            loadedURL = nil
            return
        }
        if loadedURL == trimmed, image != nil { return }
        cancelLoad()
        loadedURL = trimmed

        let isLocalAsset = trimmed.hasPrefix("assets/demo/")
        let pathArg: String? = isLocalAsset ? trimmed : nil
        let urlArg: String? = isLocalAsset ? nil : trimmed

        if let hit = NativeArtworkImageLoader.shared.cachedImage(
            path: pathArg,
            url: urlArg,
            blurred: false,
            maxPixelDimension: maxPixelDimension
        ) {
            image = hit
            return
        }

        // Clear stale bitmap from previous URL immediately so cells never flash wrong imagery.
        image = nil
        let targetURL = trimmed
        loaderToken = NativeArtworkImageLoader.shared.loadImage(
            path: pathArg,
            url: urlArg,
            blurred: false,
            priority: false,
            maxPixelDimension: maxPixelDimension
        ) { loaded in
            guard loadedURL == targetURL else { return }
            image = loaded
        }
    }

    private func cancelLoad() {
        if let token = loaderToken {
            NativeArtworkImageLoader.shared.cancel(token)
            loaderToken = nil
        }
    }
}

// MARK: - Square Subscription Cover (4-Quad Collage / Single / Empty Kaomoji)

struct SubscriptionSquareCoverView: View {
    let coverDisplay: SubscriptionCoverDisplay
    var cornerRadius: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                switch coverDisplay {
                case .quad(let urls):
                    let half = max(1, (side - 1.5) * 0.5)
                    VStack(spacing: 1.5) {
                        HStack(spacing: 1.5) {
                            SubscriptionRemoteThumbnailView(urlString: urls[0], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                            SubscriptionRemoteThumbnailView(urlString: urls[1], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                        }
                        HStack(spacing: 1.5) {
                            SubscriptionRemoteThumbnailView(urlString: urls[2], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                            SubscriptionRemoteThumbnailView(urlString: urls[3], maxPixelDimension: 260)
                                .frame(width: half, height: half)
                                .clipped()
                        }
                    }
                    .frame(width: side, height: side)
                    .background(Color(uiColor: .separator).opacity(0.22))

                case .single(let url):
                    SubscriptionRemoteThumbnailView(urlString: url, maxPixelDimension: 420)
                        .frame(width: side, height: side)
                        .clipped()

                case .emptyKaomoji(let kaomoji):
                    ZStack {
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.10),
                                Color(uiColor: .secondarySystemFill).opacity(0.75),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Text(kaomoji)
                            .font(.system(size: max(16, min(28, side * 0.17)), weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 8)
                    }
                    .frame(width: side, height: side)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(uiColor: .separator).opacity(0.24), lineWidth: 0.5)
            )
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: - Spotlight-Style Endless Horizontal Progress Bar (SwiftUI Bridge)

struct SpotlightEndlessProgressBarView: UIViewRepresentable {
    var isAnimating: Bool

    func makeUIView(context: Context) -> NonLinearHorizontalProgressBar {
        let bar = NonLinearHorizontalProgressBar(style: .spotlight)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if isAnimating {
            bar.startAnimating()
        }
        return bar
    }

    func updateUIView(_ uiView: NonLinearHorizontalProgressBar, context: Context) {
        if isAnimating {
            uiView.startAnimating()
        } else {
            uiView.stopAnimating(animated: true)
        }
    }
}

// MARK: - Real Subscription Feed Preview View (Powered by SubscriptionFeedEngine)

@MainActor
final class SubscriptionPreviewFeedViewModel: ObservableObject {
    /// Thread-safe handle allowing `deinit` to cancel in-flight tasks and actor sessions cleanly
    /// when the preview sheet is dismissed (including swipe-down), while keeping the engine alive
    /// when `.fullScreen` artwork/novel modals temporarily cover the sheet.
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

    @Published var snapshot: SubscriptionFeedSnapshot?
    @Published var isInitialLoading = false

    private let list: SubscriptionList
    private let accountKey: String
    private var engine: SubscriptionFeedEngine?
    private let cancellationBox = CancellationBox()
    private var generation: UInt64 = 0

    init(list: SubscriptionList, accountKey: String) {
        self.list = list
        self.accountKey = accountKey
    }

    deinit {
        cancellationBox.cancelAll()
    }

    func start(force: Bool = false) {
        if !force, snapshot != nil, engine != nil { return }
        generation &+= 1
        let expectedGen = generation
        engine = nil
        cancellationBox.cancelAll()

        guard !list.isEmptySources else {
            snapshot = SubscriptionFeedSnapshot(
                sessionEpoch: 0,
                listId: list.id,
                mode: list.mode,
                illusts: [],
                novels: [],
                lockedPrefixCount: 0,
                isPreparingContent: false,
                hasMore: false,
                isRateLimited: false,
                completedSourcesCount: 0,
                totalSourcesCount: 0,
                coverCandidateURLs: [],
                lastErrorMessage: nil
            )
            return
        }

        isInitialLoading = true
        let rt = PixAPRuntime.shared
        let dataSource = PixivSubscriptionFeedDataSource(api: rt.api)
        let newEngine = SubscriptionFeedEngine(dataSource: dataSource)
        engine = newEngine
        cancellationBox.replace(startTask: nil, engine: newEngine)

        let task = Task { [weak self] in
            guard let self else { return }
            let muteSnapshot = await rt.makeMuteFilterSnapshot()
            guard !Task.isCancelled, self.generation == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            await newEngine.setUpdateHandler { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self, self.generation == expectedGen, self.engine === newEngine else { return }
                    self.snapshot = snap
                    self.isInitialLoading = snap.isPreparingContent && snap.itemCount == 0
                    self.cacheCoversIfEligible(from: snap)
                }
            }
            guard !Task.isCancelled, self.generation == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            let initial = await newEngine.start(list: self.list, muteSnapshot: muteSnapshot)
            guard !Task.isCancelled, self.generation == expectedGen, self.engine === newEngine else {
                await newEngine.cancel()
                return
            }
            self.snapshot = initial
            self.isInitialLoading = initial.isPreparingContent && initial.itemCount == 0
        }
        cancellationBox.setStartTask(task)
    }

    func markVisible(index: Int) {
        guard let engine else { return }
        Task {
            await engine.markVisibleMaxIndex(index)
        }
    }

    func loadMoreIfNeeded(currentIndex: Int) {
        guard let snap = snapshot, snap.hasMore, !snap.isPreparingContent, !snap.isRateLimited else { return }
        guard currentIndex >= max(0, snap.itemCount - 6), let engine else { return }
        Task {
            _ = await engine.loadMore()
        }
    }

    func cancel() {
        generation &+= 1
        engine = nil
        cancellationBox.cancelAll()
    }

    private func cacheCoversIfEligible(from snap: SubscriptionFeedSnapshot) {
        guard !snap.coverCandidateURLs.isEmpty else { return }
        let listId = list.id
        let acc = accountKey
        let candidates = snap.coverCandidateURLs
        Task.detached(priority: .utility) {
            _ = try? PixAPRuntime.shared.subscriptionListStore.updateCoverURLsIfEligible(
                listId: listId,
                forAccountKey: acc,
                candidateURLs: candidates
            )
        }
    }
}

struct SubscriptionQuickPreviewView: View {
    let list: SubscriptionList
    let language: AppLanguage
    let preferredColorScheme: ColorScheme?

    @StateObject private var vm: SubscriptionPreviewFeedViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(list: SubscriptionList, accountKey: String, language: AppLanguage, preferredColorScheme: ColorScheme?) {
        self.list = list
        self.language = language
        self.preferredColorScheme = preferredColorScheme
        _vm = StateObject(wrappedValue: SubscriptionPreviewFeedViewModel(list: list, accountKey: accountKey))
    }

    private func t(_ key: String, _ fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // Explicit hint clarifying this is a management preview, not the primary Feed entry.
                    HStack(spacing: 8) {
                        Image(systemName: "eye")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(t("subscription_preview_banner", "预览模式 · 日常浏览请前往「动态 → 订阅」"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    if let snap = vm.snapshot, snap.isPreparingContent && snap.itemCount == 0 {
                        preparingBanner
                    }

                    if list.isEmptySources {
                        emptyStateView(
                            kaomoji: list.emptyKaomoji,
                            message: t("subscription_preview_empty_sources", "该清单暂未添加 Tag 或作者，请先编辑添加。")
                        )
                    } else if let snap = vm.snapshot {
                        if snap.itemCount == 0 && !snap.isPreparingContent {
                            emptyStateView(
                                kaomoji: list.emptyKaomoji,
                                message: snap.isRateLimited
                                    ? t("subscription_rate_limited_hint", "请求过于频繁，请稍后再试")
                                    : t("subscription_preview_no_results", "暂未找到符合当前筛选条件的作品")
                            )
                        } else if list.mode == .illust {
                            illustGrid(snap.illusts)
                        } else {
                            novelList(snap.novels)
                        }

                        if snap.isPreparingContent && snap.itemCount > 0 {
                            preparingBanner
                        } else if snap.isRateLimited {
                            Text(t("subscription_rate_limited_hint", "请求过于频繁，已自动放慢加载速度"))
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .padding(.vertical, 12)
                        }
                    }
                }
                .padding(.bottom, 24)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(list.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("close", "关闭")) {
                        vm.cancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        vm.start(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(list.isEmptySources)
                }
            }
        }
        .preferredColorScheme(preferredColorScheme)
        .onAppear { vm.start() }
    }

    private var preparingBanner: some View {
        VStack(spacing: 8) {
            SpotlightEndlessProgressBarView(isAnimating: true)
                .frame(height: 4)
            Text(t("subscription_preparing_content", "准备清单内容…"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func emptyStateView(kaomoji: String, message: String) -> some View {
        VStack(spacing: 10) {
            Text(kaomoji)
                .font(.system(size: 32, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func illustGrid(_ illusts: [PixivIllust]) -> some View {
        let allowAI = list.filter.aiFilterType == 2
        let visibleIllusts = illusts.filter {
            PixAPRuntime.shared.evaluateContentFilter(for: $0, allowAI: allowAI) != .hide
        }
        let cols = sizeClass == .regular ? 3 : 2
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: cols)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(visibleIllusts.enumerated()), id: \.element.id) { idx, illust in
                let decision = PixAPRuntime.shared.evaluateContentFilter(for: illust, allowAI: allowAI)
                let maskMode: String = decision == .show ? "show" : (decision == .mask ? "mask" : "replace")
                let thumbURL = illust.imageUrls.squareMedium.isEmpty ? illust.imageUrls.medium : illust.imageUrls.squareMedium
                Button {
                    openIllust(at: idx, in: visibleIllusts)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ZStack {
                            if maskMode != "replace" {
                                SubscriptionRemoteThumbnailView(
                                    urlString: thumbURL,
                                    maxPixelDimension: 420
                                )
                            } else {
                                Color(uiColor: .secondarySystemFill)
                            }
                            if maskMode != "show" {
                                NovelNsfwStarMaskOverlay(mode: maskMode, seed: illust.id)
                                    .allowsHitTesting(false)
                            }
                        }
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Text(illust.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(illust.user.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .onAppear {
                    vm.markVisible(index: idx)
                    vm.loadMoreIfNeeded(currentIndex: idx)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func novelList(_ novels: [PixivNovel]) -> some View {
        let allowAI = list.filter.aiFilterType == 2
        let visibleNovels = novels.filter {
            NovelContentFilter.decision(for: $0, allowAI: allowAI) != .hide
        }
        let cols = sizeClass == .regular ? 2 : 1
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: cols)
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(visibleNovels.enumerated()), id: \.element.id) { idx, novel in
                let maskMode = NovelContentFilter.coverMaskMode(for: novel, allowAI: allowAI)
                Button {
                    openNovel(novel)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            if maskMode != "replace" {
                                SubscriptionRemoteThumbnailView(
                                    urlString: novel.imageUrls.medium.isEmpty ? novel.imageUrls.squareMedium : novel.imageUrls.medium,
                                    maxPixelDimension: 260
                                )
                            } else {
                                Color(uiColor: .secondarySystemFill)
                            }
                            if maskMode != "show" {
                                NovelNsfwStarMaskOverlay(mode: maskMode, seed: novel.id)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: 68, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                        VStack(alignment: .leading, spacing: 5) {
                            Text(novel.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text(novel.user.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !novel.tags.isEmpty {
                                Text(novel.tags.prefix(4).map { "#\($0.translatedName ?? $0.name)" }.joined(separator: " "))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .frame(height: 118, alignment: .top)
                    .background(Color.pixapCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .onAppear {
                    vm.markVisible(index: idx)
                    vm.loadMoreIfNeeded(currentIndex: idx)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func openIllust(at index: Int, in illusts: [PixivIllust]) {
        let rt = PixAPRuntime.shared
        let allowAI = list.filter.aiFilterType == 2
        let cards: [ArtworkCardItem] = illusts.map { item in
            let previewURL = item.feedPreviewURL(quality: rt.settings.feedPreviewQuality)
            let isDemoAsset = previewURL.hasPrefix("assets/demo/")
            let decision = rt.evaluateContentFilter(for: item, allowAI: allowAI)
            let maskMode: String? = decision == .show ? "show" : (decision == .mask ? "mask" : "replace")
            return ArtworkCardItem(
                id: item.id,
                title: item.title,
                authorName: item.user.name,
                authorId: item.user.id,
                imagePath: isDemoAsset ? previewURL : nil,
                imageUrl: isDemoAsset ? nil : previewURL,
                width: max(1, item.width),
                height: max(1, item.height),
                pageCount: max(1, item.pageCount),
                isBookmarked: item.isBookmarked,
                isAI: item.isAI,
                isUgoira: item.isUgoira,
                isMuted: item.isMuted,
                isNsfw: item.xRestrict > 0 || item.isR18Only || item.isR18G,
                tags: item.tags.map(\.name),
                maskMode: maskMode,
                totalBookmarks: item.totalBookmarks,
                isManga: item.type == "manga",
                isR18G: item.isR18G,
                isSpoiler: item.isSpoiler
            )
        }
        guard let host = AppRootCoordinator.visibleViewController(),
              cards.indices.contains(index) else { return }
        let pager = ArtworkPagerViewController(
            items: cards,
            initialIndex: index,
            nsfwMode: rt.settings.nsfwDisplayMode.rawValue,
            zoomSource: nil
        )
        pager.modalPresentationStyle = .fullScreen
        host.present(pager, animated: true)
    }

    private func openNovel(_ novel: PixivNovel) {
        guard let host = AppRootCoordinator.visibleViewController() else { return }
        let vc = NovelReaderViewController(novelId: novel.id, preloadedNovel: novel)
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .fullScreen
        host.present(nav, animated: true)
    }
}
