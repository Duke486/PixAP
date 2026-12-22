import Combine
import ImageIO
import PixAPCore
import SwiftUI
import UIKit

private extension DownloadJobSnapshot {
    var stableKey: String {
        "\(id)_\(illustId)_\(fileName)"
    }
}

private extension BoardNotice {
    var stableId: String {
        "\(title)_\(startDate ?? "")"
    }
}

/// Pure SwiftUI Download Task Manager replacing Flutter `JobPage` on both iPhone & iPad.
struct NativeJobsView: View {
    let title: String

    @State private var filterIndex = 0 // 0=all, 1=running, 2=complete, 3=failed
    @State private var ascending = false
    @State private var jobs: [DownloadJobSnapshot] = []
    @State private var loading = false
    @State private var jobsLoadGeneration: UInt64 = 0
    @State private var showClearAllConfirm = false
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var themeMode: Int = PixAPRuntime.shared.settings.themeMode
    @State private var r18FilterRule: ContentFilterRule = PixAPRuntime.shared.settings.r18FilterRule
    @State private var r18gFilterRule: ContentFilterRule = PixAPRuntime.shared.settings.r18gFilterRule

    private var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    private var statusParam: Int {
        switch filterIndex {
        case 1: return DownloadTaskStatus.running.rawValue
        case 2: return DownloadTaskStatus.completed.rawValue
        case 3: return DownloadTaskStatus.failed.rawValue
        default: return DownloadTaskStatus.allFilter.rawValue
        }
    }

    private var hasActiveJobs: Bool {
        jobs.contains { job in
            job.status == DownloadTaskStatus.running.rawValue
                || job.status == DownloadTaskStatus.queued.rawValue
        }
    }

    private var shouldPollActiveJobs: Bool {
        (filterIndex == 0 || filterIndex == 1) && hasActiveJobs
    }

    var body: some View {
        List {
            if loading && jobs.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 20)
                    .listRowBackground(Color.clear)
                }
            } else if jobs.isEmpty {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(l10n("jobs_empty", fallback: "暂无下载任务"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    ForEach(jobs, id: \.stableKey) { job in
                        HStack(spacing: 12) {
                            Button {
                                openArtwork(job)
                            } label: {
                                HStack(spacing: 12) {
                                    // 用户决策：任务进度优先展示本地缓存缩略图，本地不存在时加载小尺寸云端缩略图并走缓存。
                                    DownloadJobThumbnailView(
                                        job: job,
                                        policy: DownloadThumbnailDisplayPolicy.evaluate(
                                            for: job,
                                            r18Rule: r18FilterRule,
                                            r18gRule: r18gFilterRule
                                        )
                                    )
                                    VStack(alignment: .leading, spacing: 3) {
                                        // 用户决策：任务进度页主按钮改用 `.plain` 并使用高对比度语义标签色，避免 `.borderless` 将文字染成低辨识度主题色。
                                        Text(job.title.isEmpty ? job.fileName : job.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(Color(uiColor: .label))
                                            .lineLimit(2)
                                        if !job.userName.isEmpty {
                                            Text(job.userName)
                                                .font(.caption)
                                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                                                .lineLimit(1)
                                        }
                                        if !job.fileName.isEmpty && job.fileName != job.title {
                                            Text(job.fileName)
                                                .font(.caption2)
                                                .foregroundStyle(Color(uiColor: .secondaryLabel))
                                                .lineLimit(1)
                                        }
                                        if job.status == DownloadTaskStatus.running.rawValue,
                                           let p = job.progress, p > 0, p < 1 {
                                            ProgressView(value: p)
                                                .progressViewStyle(.linear)
                                                .padding(.top, 2)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            if job.status == DownloadTaskStatus.failed.rawValue {
                                Button {
                                    retry(job)
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            Color.accentColor.opacity(0.14),
                                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(l10n("retry", fallback: "重试"))
                            }
                        }
                        .listRowBackground(Color.pixapCardBackground)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if job.id > 0 {
                                Button(role: .destructive) { delete(job) } label: { Label(l10n("delete", fallback: "删除"), systemImage: "trash") }
                            }
                            if job.status == DownloadTaskStatus.failed.rawValue {
                                Button { retry(job) } label: { Label(l10n("retry", fallback: "重试"), systemImage: "arrow.clockwise") }.tint(.blue)
                            }
                        }
                        .macJobRowContextMenu(job: job, retryLabel: l10n("retry", fallback: "重试"), openFolderLabel: l10n("mac_open_save_folder_in_finder", fallback: "在访达中打开保存目录"), deleteLabel: l10n("delete", fallback: "删除"), onRetry: { retry(job) }, onDelete: { delete(job) })
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .contentMargins(.top, 6, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .macSettingsPolish().macSettingsDetailContainer()
        // 用户决策：任务进度筛选胶囊置于顶部安全区插槽并收紧内容顶边距，消除 insetGrouped 顶部多余空隙。
        .safeAreaInset(edge: .top, spacing: 0) {
            LiquidGlassSegmentBar(
                titles: [
                    l10n("all", fallback: "全部"),
                    l10n("jobs_filter_running", fallback: "进行中"),
                    l10n("jobs_filter_completed", fallback: "已完成"),
                    l10n("failed", fallback: "失败"),
                ],
                selectedIndex: $filterIndex
            )
            .frame(height: 38)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 6)
        }
        .navigationTitle(l10n("me_tile_downloads", fallback: title.isEmpty ? "下载" : title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        ascending.toggle()
                    } label: {
                        Label(
                            ascending
                                ? l10n("jobs_sort_newest_first", fallback: "最新在前")
                                : l10n("jobs_sort_oldest_first", fallback: "最早在前"),
                            systemImage: "arrow.up.arrow.down"
                        )
                    }
                    Button {
                        retryAllFailed()
                    } label: {
                        Label(l10n("jobs_retry_all_failed", fallback: "重试全部失败任务"), systemImage: "arrow.clockwise")
                    }
                    Button {
                        clearJobs(onlyCompleted: true)
                    } label: {
                        Label(l10n("jobs_clear_completed", fallback: "清除已完成记录"), systemImage: "checkmark.circle")
                    }
                    macOpenSaveFolderToolbarButton()
                    Divider()
                    Button(role: .destructive) {
                        showClearAllConfirm = true
                    } label: {
                        Label(l10n("jobs_clear_all", fallback: "清除全部记录"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .alert(l10n("jobs_clear_all_title", fallback: "清除全部下载记录"), isPresented: $showClearAllConfirm) {
            Button(l10n("cancel", fallback: "取消"), role: .cancel) {}
            Button(l10n("clear", fallback: "清空"), role: .destructive) {
                clearJobs(onlyCompleted: false)
            }
        } message: {
            Text(macClearAllJobsMessageText)
        }
        .onAppear {
            let s = PixAPRuntime.shared.settings
            language = s.language; themeMode = s.themeMode
            r18FilterRule = s.r18FilterRule; r18gFilterRule = s.r18gFilterRule
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            let s = PixAPRuntime.shared.settings
            language = s.language; themeMode = s.themeMode
            r18FilterRule = s.r18FilterRule; r18gFilterRule = s.r18gFilterRule
        }
        .macOnRefreshDetailRequested { Task { await loadJobsAsync() } }
        .environment(\.locale, Locale(identifier: language.localeIdentifier))
        .refreshable {
            await loadJobsAsync()
        }
        .task(id: "\(filterIndex)_\(ascending)") {
            await loadJobsAsync()
        }
        .task(id: "\(filterIndex)_\(ascending)_\(shouldPollActiveJobs)") {
            guard shouldPollActiveJobs else { return }
            while !Task.isCancelled && shouldPollActiveJobs {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled && shouldPollActiveJobs else { break }
                await loadJobsAsync(silent: true)
            }
        }
    }

    @MainActor
    private func loadJobsAsync(silent: Bool = false) async {
        jobsLoadGeneration &+= 1
        let expectedGen = jobsLoadGeneration
        let requestedStatus = statusParam
        let requestedAsc = ascending
        if !silent { loading = true }
        let fetched = await NativeCoreService.shared.fetchDownloadJobs(status: requestedStatus, asc: requestedAsc)
        guard !Task.isCancelled,
              jobsLoadGeneration == expectedGen,
              statusParam == requestedStatus,
              ascending == requestedAsc else { return }
        jobs = fetched
        loading = false
    }

    private func openArtwork(_ job: DownloadJobSnapshot) {
        guard job.illustId > 0 else { return }
        PixAPNavigationBus.navigate(.artwork(
            id: job.illustId,
            title: job.title,
            authorName: job.userName,
            authorId: job.userId
        ))
    }

    private func retry(_ job: DownloadJobSnapshot) {
        Task {
            _ = await NativeCoreService.shared.retryDownloadJob(id: job.id, url: job.url)
            await loadJobsAsync()
        }
    }

    private func retryAllFailed() {
        Task {
            await NativeCoreService.shared.retryFailedDownloadJobs()
            await loadJobsAsync()
        }
    }

    private func delete(_ job: DownloadJobSnapshot) {
        jobs.removeAll { $0.stableKey == job.stableKey }
        Task {
            _ = await NativeCoreService.shared.deleteDownloadJob(id: job.id)
            await loadJobsAsync()
        }
    }

    private func clearJobs(onlyCompleted: Bool) {
        Task {
            await NativeCoreService.shared.clearDownloadJobs(onlyCompleted: onlyCompleted)
            await loadJobsAsync()
        }
    }
}

// MARK: - Download Job Thumbnail (Local Disk Cache First -> Small Cached Cloud Thumbnail)

/// Bounds concurrent off-main `CGImageSource` thumbnail decodes during fast list scrolling.
private actor DownloadJobThumbnailDecodeLimiter {
    static let shared = DownloadJobThumbnailDecodeLimiter()
    private let maxConcurrent = 3
    private var running = 0
    private var waiters: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if running < maxConcurrent {
            running += 1
            return true
        }
        let token = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                if Task.isCancelled {
                    cont.resume(returning: false)
                    return
                }
                waiters.append((token, cont))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: token) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let entry = waiters.remove(at: idx)
            entry.continuation.resume(returning: false)
        }
    }

    func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume(returning: true)
            return
        }
        running = max(0, running - 1)
    }
}

private enum DownloadThumbnailDisplayPolicy {
    case show
    case mask
    case placeholder

    private var strictnessRank: Int {
        switch self {
        case .show: return 0
        case .mask: return 1
        case .placeholder: return 2
        }
    }

    /// Evaluates thumbnail visibility for the user's local download queue.
    /// - v4 tasks carry independent `x_restrict` (`0` safe / `1` R-18 / `2` R-18G) without mutating `sanity_level`.
    /// - Legacy v1–v3 tasks (`xRestrict == nil`) only render unmasked when `sanity_level <= 2` and outside `sanity/`;
    ///   ambiguous legacy rows (`sanity_level >= 4` or `nil`) conservatively adopt the stricter of R-18 / R-18G rules.
    /// - Tag-based Spoiler/AI filters are intentionally excluded here because
    ///   Task Progress displays the user's own queued saves rather than a discovery feed.
    static func evaluate(
        for job: DownloadJobSnapshot,
        r18Rule: ContentFilterRule = PixAPRuntime.shared.settings.r18FilterRule,
        r18gRule: ContentFilterRule = PixAPRuntime.shared.settings.r18gFilterRule
    ) -> DownloadThumbnailDisplayPolicy {
        let r18Policy = mapRule(r18Rule)
        let r18gPolicy = mapRule(r18gRule)

        if let xr = job.xRestrict {
            if xr >= 2 { return r18gPolicy }
            if xr == 1 { return r18Policy }
            return .show
        }

        // Legacy v1–v3 row or restored backup lacking `x_restrict`: Pixiv API always emits real `sanity_level`
        // (`>= 4` for restricted items, `<= 2` for all-ages; the model's `?? 2` is only a malformed-JSON guard).
        // Allowing `<= 2` outside `sanity/` avoids blanking all normal pre-upgrade saves while strictly protecting `>= 4`/`nil`/`sanity/`.
        if let level = job.sanityLevel, level <= 2, !job.fileName.hasPrefix("sanity/") {
            return .show
        }
        return r18gPolicy.strictnessRank >= r18Policy.strictnessRank ? r18gPolicy : r18Policy
    }

    private static func mapRule(_ rule: ContentFilterRule) -> DownloadThumbnailDisplayPolicy {
        switch rule {
        case .show:
            return .show
        case .mask:
            return .mask
        case .replace, .hide:
            return .placeholder
        }
    }
}

private struct DownloadJobThumbnailView: View {
    let job: DownloadJobSnapshot
    let policy: DownloadThumbnailDisplayPolicy

    @State private var thumbnail: UIImage?
    @State private var loaderToken: UUID?
    @State private var decodeTask: Task<Void, Never>?
    @State private var loadGeneration: UInt64 = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let loadIdentity = "\(job.stableKey)|\(job.url)|\(job.mediumUrl ?? "")|\(policy)"
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Color(uiColor: .secondarySystemFill)
                if policy == .placeholder {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.tertiary)
                } else if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: policy == .mask ? 7 : 0)
                        .overlay(policy == .mask ? Color.black.opacity(0.16) : Color.clear)
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))

            statusBadge
                .offset(x: 4, y: 4)
        }
        .frame(width: 50, height: 50)
        .onAppear { loadThumbnail(clearExisting: false) }
        .onChange(of: loadIdentity) { _, _ in loadThumbnail(clearExisting: true) }
        .onDisappear { cancelPendingWork() }
    }

    private func cancelPendingWork() {
        loadGeneration &+= 1
        decodeTask?.cancel()
        decodeTask = nil
        if let loaderToken {
            NativeArtworkImageLoader.shared.cancel(loaderToken)
            self.loaderToken = nil
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        ZStack {
            Circle()
                .fill(Color.pixapCardBackground)
                .frame(width: 20, height: 20)
            switch job.status {
            case DownloadTaskStatus.completed.rawValue:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.green)
            case DownloadTaskStatus.failed.rawValue:
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.red)
            case DownloadTaskStatus.running.rawValue:
                ProgressView()
                    .controlSize(.mini)
            default:
                Image(systemName: "clock.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(.orange)
            }
        }
    }

    private func loadThumbnail(clearExisting: Bool) {
        cancelPendingWork()
        let expected = loadGeneration

        guard policy != .placeholder else {
            thumbnail = nil
            return
        }

        let rawURL = job.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawURL.isEmpty else {
            thumbnail = nil
            return
        }

        if clearExisting {
            thumbnail = nil
        }

        // 1) Local Demo bundled asset
        if (DemoAssetBundle.extractIndex(from: rawURL) != nil || rawURL.hasPrefix("assets/")),
           let filePath = DemoAssetBundle.filePath(for: rawURL) {
            decodeLocalThumbnail(at: URL(fileURLWithPath: filePath), expected: expected, fallbackToCloud: false)
            return
        }

        // 2) Local downloaded disk cache if still present (zero network; skip ugoira `.zip` archives)
        if !Self.isArchiveURL(rawURL) {
            let diskCacheURL = PixAPRuntime.shared.imagePipeline.diskCacheURL(for: rawURL)
            if FileManager.default.fileExists(atPath: diskCacheURL.path) {
                decodeLocalThumbnail(at: diskCacheURL, expected: expected, fallbackToCloud: true)
                return
            }
        }

        // 3) Small cloud thumbnail only (never falls back to full-size `/img-original/` or `.zip` archive)
        loadSmallCloudThumbnail(expected: expected)
    }

    private func loadSmallCloudThumbnail(expected: UInt64) {
        let candidates = Self.smallCloudThumbnailCandidates(rawURL: job.url, mediumURL: job.mediumUrl)
        guard !candidates.isEmpty else {
            thumbnail = nil
            return
        }
        loadSmallCloudThumbnailCandidate(candidates, index: 0, expected: expected)
    }

    /// Bounded TTL negative cache for derived `360x360_70` thumbnail URLs so artworks lacking that CDN variant
    /// immediately skip to persisted `mediumUrl` on subsequent scroll passes without repeating 404 requests.
    @MainActor private static var failedDerivedThumbUntil: [String: TimeInterval] = [:]
    private static let derivedThumbNegativeTTL: TimeInterval = 10 * 60
    private static let maxNegativeEntries = 256

    @MainActor private static func isDerivedThumbNegativelyCached(_ url: String) -> Bool {
        guard url.contains("/c/360x360_70/img-master/") else { return false }
        let now = Date().timeIntervalSince1970
        guard let until = failedDerivedThumbUntil[url] else { return false }
        if now < until { return true }
        failedDerivedThumbUntil.removeValue(forKey: url)
        return false
    }

    @MainActor private static func recordDerivedThumbFailure(_ url: String) {
        guard url.contains("/c/360x360_70/img-master/") else { return }
        let now = Date().timeIntervalSince1970
        if failedDerivedThumbUntil.count >= maxNegativeEntries {
            failedDerivedThumbUntil = failedDerivedThumbUntil.filter { $0.value > now }
            if failedDerivedThumbUntil.count >= maxNegativeEntries,
               let oldest = failedDerivedThumbUntil.min(by: { $0.value < $1.value })?.key {
                failedDerivedThumbUntil.removeValue(forKey: oldest)
            }
        }
        failedDerivedThumbUntil[url] = now + derivedThumbNegativeTTL
    }

    private func loadSmallCloudThumbnailCandidate(_ candidates: [String], index: Int, expected: UInt64) {
        guard candidates.indices.contains(index) else {
            thumbnail = nil
            return
        }
        let url = candidates[index]
        if let cached = NativeArtworkImageLoader.shared.cachedImage(path: nil, url: url, maxPixelDimension: 180) {
            thumbnail = cached
            return
        }
        if Self.isDerivedThumbNegativelyCached(url) {
            loadSmallCloudThumbnailCandidate(candidates, index: index + 1, expected: expected)
            return
        }

        loaderToken = NativeArtworkImageLoader.shared.loadImage(
            path: nil,
            url: url,
            maxPixelDimension: 180
        ) { img in
            guard self.loadGeneration == expected else { return }
            if let img {
                Self.failedDerivedThumbUntil.removeValue(forKey: url)
                self.thumbnail = img
            } else {
                Self.recordDerivedThumbFailure(url)
                self.loadSmallCloudThumbnailCandidate(candidates, index: index + 1, expected: expected)
            }
        }
    }

    private func decodeLocalThumbnail(at fileURL: URL, expected: UInt64, fallbackToCloud: Bool) {
        decodeTask?.cancel()
        // Store the detached task directly so `decodeTask?.cancel()` propagates into the background worker.
        decodeTask = Task.detached(priority: .utility) {
            let acquired = await DownloadJobThumbnailDecodeLimiter.shared.acquire()
            guard acquired else { return }
            defer {
                Task { await DownloadJobThumbnailDecodeLimiter.shared.release() }
            }
            guard !Task.isCancelled else { return }
            let decoded = Self.downsampleImage(at: fileURL, maxPixelSize: 160)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard self.loadGeneration == expected else { return }
                if let decoded {
                    self.thumbnail = decoded
                } else if fallbackToCloud {
                    self.loadSmallCloudThumbnail(expected: expected)
                } else {
                    self.thumbnail = nil
                }
            }
        }
    }

    private nonisolated static func downsampleImage(at fileURL: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private nonisolated static func isArchiveURL(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.contains("/img-zip-ugoira/") || lower.hasSuffix(".zip")
    }

    private nonisolated static func isFullSizeOriginalURL(_ url: String) -> Bool {
        url.contains("/img-original/")
    }

    private nonisolated static func extractPageToken(from url: String) -> String? {
        guard let range = url.range(of: #"_p\d+(?=[_\.])"#, options: .regularExpression) else { return nil }
        return String(url[range])
    }

    /// Returns strictly thumbnail-sized cloud URLs (`360x360_70` derivative first, then page-matched persisted `mediumUrl`).
    /// Deliberately excludes `/img-original/`, ugoira `.zip`, and mismatched manga page numbers (e.g. `_p0` fallback for `_p15`).
    private nonisolated static func smallCloudThumbnailCandidates(rawURL: String, mediumURL: String?) -> [String] {
        var result: [String] = []
        let trimmedRaw = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawPageToken = extractPageToken(from: trimmedRaw)
        if let derived = derivedSmallCloudThumbnailURL(from: trimmedRaw) {
            result.append(derived)
        }
        if let medium = mediumURL?.trimmingCharacters(in: .whitespacesAndNewlines), !medium.isEmpty {
            let mediumPageToken = extractPageToken(from: medium)
            let pageMatches = (rawPageToken == nil || mediumPageToken == nil || rawPageToken == mediumPageToken)
            if pageMatches {
                if let derivedMedium = derivedSmallCloudThumbnailURL(from: medium), !result.contains(derivedMedium) {
                    result.append(derivedMedium)
                }
                if !isArchiveURL(medium), !isFullSizeOriginalURL(medium), !result.contains(medium) {
                    result.append(medium)
                }
            }
        }
        // Only allow rawURL directly when it is already a small non-original, non-archive image URL.
        if result.isEmpty, !trimmedRaw.isEmpty, !isArchiveURL(trimmedRaw), !isFullSizeOriginalURL(trimmedRaw) {
            result.append(trimmedRaw)
        }
        return result
    }

    /// Derives Pixiv's compact `360x360_70` square thumbnail URL from an original/master artwork or ugoira URL.
    private nonisolated static func derivedSmallCloudThumbnailURL(from rawURL: String) -> String? {
        guard var comps = URLComponents(string: rawURL) else { return nil }
        let path = comps.path
        if path.contains("/img-original/img/") {
            let ns = path as NSString
            let stem = ns.deletingPathExtension
            let replaced = stem.replacingOccurrences(
                of: "/img-original/img/",
                with: "/c/360x360_70/img-master/img/"
            )
            comps.path = replaced + "_square1200.jpg"
            return comps.string
        }
        if path.contains("/img-zip-ugoira/img/"),
           let range = path.range(of: #"_ugoira[^/]*\.zip$"#, options: .regularExpression) {
            var replaced = path
            replaced.replaceSubrange(range, with: "_p0_square1200.jpg")
            replaced = replaced.replacingOccurrences(
                of: "/img-zip-ugoira/img/",
                with: "/c/360x360_70/img-master/img/"
            )
            comps.path = replaced
            return comps.string
        }
        return nil
    }
}

// MARK: - Native Bulletin Board View

/// Pure SwiftUI Bulletin Board replacing Flutter `BoardPage`.
struct NativeBoardView: View {
    let title: String

    @State private var items: [BoardNotice] = []
    @State private var renderedContents: [String: AttributedString] = [:]
    @State private var loading = false
    @State private var failed = false
    @State private var language: AppLanguage = PixAPRuntime.shared.settings.language
    @State private var themeMode: Int = PixAPRuntime.shared.settings.themeMode
    @State private var r18FilterRule: ContentFilterRule = PixAPRuntime.shared.settings.r18FilterRule
    @State private var r18gFilterRule: ContentFilterRule = PixAPRuntime.shared.settings.r18gFilterRule

    private var preferredColorScheme: ColorScheme? {
        switch themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    var body: some View {
        List {
            if loading && items.isEmpty {
                Section {
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            } else if failed && items.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Text(l10n("board_load_failed", fallback: "加载失败"))
                            .foregroundStyle(.secondary)
                        Button(l10n("retry", fallback: "重试")) {
                            Task { await load(refresh: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                }
            } else if items.isEmpty {
                Section {
                    Text(l10n("board_empty", fallback: "暂无公告"))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                }
            } else {
                ForEach(items, id: \.stableId) { item in
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(item.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if let start = item.startDate, !start.isEmpty {
                                Text(start)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(renderedContents[item.stableId] ?? renderedAttributedText(from: item.content))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(Color.pixapCardBackground)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea())
        .navigationTitle(l10n("bulletin_board", fallback: title.isEmpty ? "告示板" : title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
        .refreshable {
            await load(refresh: true)
        }
        .task {
            await load(refresh: false)
        }
        .onAppear {
            let s = PixAPRuntime.shared.settings
            language = s.language; themeMode = s.themeMode
            r18FilterRule = s.r18FilterRule; r18gFilterRule = s.r18gFilterRule
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapSettingsDidChange)) { _ in
            let s = PixAPRuntime.shared.settings
            language = s.language; themeMode = s.themeMode
            r18FilterRule = s.r18FilterRule; r18gFilterRule = s.r18gFilterRule
        }
        .macOnRefreshDetailRequested { Task { await load(refresh: true) } }
        .environment(\.locale, Locale(identifier: language.localeIdentifier))
    }

    @MainActor
    private func load(refresh: Bool) async {
        loading = true
        failed = false
        let result = await NativeCoreService.shared.fetchBoardNotices(refresh: refresh)
        items = result.items
        var parsed: [String: AttributedString] = [:]
        parsed.reserveCapacity(result.items.count)
        for item in result.items {
            parsed[item.stableId] = renderedAttributedText(from: item.content)
        }
        renderedContents = parsed
        failed = result.failed
        loading = false
    }

    private static let linkRegex = try? NSRegularExpression(
        pattern: #"(?is)<a\s+[^>]*href\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#
    )
    private static let hexEntityRegex = try? NSRegularExpression(pattern: #"&#x([0-9a-fA-F]+);"#)
    private static let decimalEntityRegex = try? NSRegularExpression(pattern: #"&#(\d+);"#)

    /// Pure-Swift HTML-to-AttributedString parser (zero WebKit / zero RunLoop re-entrancy).
    private func renderedAttributedText(from html: String) -> AttributedString {
        let normalized = html
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</p\s*>"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<p[^>]*>"#, with: "", options: .regularExpression)

        var result = AttributedString()
        var cursor = normalized.startIndex

        if let regex = Self.linkRegex {
            let nsText = normalized as NSString
            let matches = regex.matches(in: normalized, range: NSRange(location: 0, length: nsText.length))
            for match in matches {
                guard let fullRange = Range(match.range, in: normalized),
                      let hrefRange = Range(match.range(at: 1), in: normalized),
                      let labelRange = Range(match.range(at: 2), in: normalized) else { continue }
                if cursor < fullRange.lowerBound {
                    let prefix = stripHtmlTags(String(normalized[cursor..<fullRange.lowerBound]))
                    result.append(AttributedString(prefix))
                }
                let href = decodeEntities(String(normalized[hrefRange])).trimmingCharacters(in: .whitespacesAndNewlines)
                let label = stripHtmlTags(String(normalized[labelRange]))
                var linkAttr = AttributedString(label.isEmpty ? href : label)
                if let url = URL(string: href),
                   let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   let host = url.host, !host.isEmpty {
                    linkAttr.link = url
                    linkAttr.foregroundColor = .accentColor
                }
                result.append(linkAttr)
                cursor = fullRange.upperBound
            }
        }
        if cursor < normalized.endIndex {
            result.append(AttributedString(stripHtmlTags(String(normalized[cursor...]))))
        }
        let plain = String(result.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? AttributedString(stripHtmlTags(html)) : result
    }

    private func stripHtmlTags(_ raw: String) -> String {
        let stripped = raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        return decodeEntities(stripped)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    }

    private func decodeEntities(_ text: String) -> String {
        var result = replaceNumericEntities(in: text, regex: Self.hexEntityRegex, radix: 16)
        result = replaceNumericEntities(in: result, regex: Self.decimalEntityRegex, radix: 10)
        // Decode &amp; last so double-encoded entities like &amp;lt; become &lt; instead of <.
        return result
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private func replaceNumericEntities(in text: String, regex: NSRegularExpression?, radix: Int) -> String {
        guard let regex else { return text }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        guard !matches.isEmpty else { return text }
        var output = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let fullRange = Range(match.range(at: 0), in: output),
                  let codeRange = Range(match.range(at: 1), in: output),
                  let codePoint = UInt32(output[codeRange], radix: radix),
                  let scalar = UnicodeScalar(codePoint) else { continue }
            output.replaceSubrange(fullRange, with: String(scalar))
        }
        return output
    }
}

/// SwiftUI wrapper around `LiquidGlassSegmentedControl` so SwiftUI tool pages also obey
/// the single-layer true Liquid Glass rule (never flat gray `.segmented` Picker).
struct LiquidGlassSegmentBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedIndex: $selectedIndex)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl(items: titles)
        control.apportionsSegmentWidthsByContent = false
        control.preferredControlHeight = 38
        control.selectedSegmentIndex = selectedIndex
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        return control
    }

    func updateUIView(_ uiView: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.selectedIndex = $selectedIndex
        if uiView.titles != titles {
            uiView.configure(titles: titles, selectedIndex: selectedIndex)
        } else if uiView.selectedSegmentIndex != selectedIndex {
            uiView.setSelectedIndex(selectedIndex, animated: true)
        }
    }

    final class Coordinator: NSObject {
        var selectedIndex: Binding<Int>
        init(selectedIndex: Binding<Int>) { self.selectedIndex = selectedIndex }
        @objc func changed(_ sender: LiquidGlassSegmentedControl) {
            selectedIndex.wrappedValue = sender.selectedSegmentIndex
        }
    }
}
