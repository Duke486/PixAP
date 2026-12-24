import AppKit
import PixAPCore
import SwiftUI

private enum MacDownloadFilter: String, CaseIterable, Identifiable {
    case all
    case active
    case completed
    case failed

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .all:
            return PixAPL10n.text("all", language: language, fallback: "全部")
        case .active:
            return PixAPL10n.text("download_status_active", language: language, fallback: "进行中")
        case .completed:
            return PixAPL10n.text("download_status_completed", language: language, fallback: "已完成")
        case .failed:
            return PixAPL10n.text("download_status_failed", language: language, fallback: "失败")
        }
    }

    func matches(_ statusRaw: Int) -> Bool {
        switch self {
        case .all:
            return true
        case .active:
            return statusRaw == DownloadTaskStatus.running.rawValue || statusRaw == DownloadTaskStatus.queued.rawValue
        case .completed:
            return statusRaw == DownloadTaskStatus.completed.rawValue
        case .failed:
            return statusRaw == DownloadTaskStatus.failed.rawValue
        }
    }
}

/// Native macOS 26 Download Queue Manager backed by `runtime.downloads` and `MacFinderSaveManager`.
struct MacDownloadsView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    @State private var filter: MacDownloadFilter = .all
    @State private var jobs: [DownloadJobSnapshot] = []
    @State private var isLoading = false
    @State private var hasLoaded = false

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }
    private var cardSurface: Color { colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor) }

    private var filteredJobs: [DownloadJobSnapshot] {
        jobs.filter { filter.matches($0.status) }
    }

    private var activeCount: Int {
        jobs.filter { MacDownloadFilter.active.matches($0.status) }.count
    }

    private var completedCount: Int {
        jobs.filter { $0.status == DownloadTaskStatus.completed.rawValue }.count
    }

    private var failedCount: Int {
        jobs.filter { $0.status == DownloadTaskStatus.failed.rawValue }.count
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                headerToolbar
                Divider().opacity(colorScheme == .dark ? 0.25 : 0.35)
                contentBody
            }
        }
        .task(id: "\(appState.refreshRevision)-\(appState.isDemoMode)-\(appState.activeAccount?.userId ?? "")") {
            await pollDownloadQueueLoop()
        }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .downloads else { return }
            filter = .all
        }
    }

    // MARK: - Header Toolbar

    private var headerToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(MacDownloadFilter.allCases) { item in
                    let count = badgeCount(for: item)
                    let label = count > 0 ? "\(item.title(language: lang)) (\(count))" : item.title(language: lang)
                    MacFeedPillButton(title: label, isSelected: filter == item) {
                        withAnimation(.easeInOut(duration: 0.16)) { filter = item }
                    }
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    appState.chooseDownloadFolder()
                } label: {
                    Label(appState.selectedFolderDisplayName, systemImage: "folder")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                }
                .buttonStyle(.glass)
                .help(l10n("mac_choose_download_folder_message", fallback: "选择用于保存作品的文件夹"))

                Button {
                    appState.revealDownloadFolder()
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.subheadline)
                }
                .buttonStyle(.glass)
                .help(l10n("mac_reveal_download_folder", fallback: "在访达中打开下载目录"))

                Button {
                    Task {
                        await appState.runtime.downloads.retryAllFailed()
                        await refreshJobs()
                        appState.showToast(l10n("mac_retrying_failed", fallback: "已重新加入失败任务"))
                    }
                } label: {
                    Label(l10n("mac_retry_failed", fallback: "重试失败"), systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.glass)
                .disabled(failedCount == 0)

                Button {
                    Task {
                        await appState.runtime.downloads.clear(onlyCompleted: true)
                        await refreshJobs()
                        appState.showToast(l10n("mac_cleared_completed", fallback: "已清空已完成记录"))
                    }
                } label: {
                    Label(l10n("mac_clear_completed", fallback: "清空已完成"), systemImage: "checkmark.circle.badge.xmark")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.glass)
                .disabled(completedCount == 0)
            }
        }
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
    }

    // MARK: - Queue List

    @ViewBuilder
    private var contentBody: some View {
        let visible = filteredJobs
        if isLoading && !hasLoaded {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty {
            emptyStateView
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(visible) { job in
                        downloadJobRow(job)
                    }
                }
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
                .padding(.vertical, 14)
                .frame(maxWidth: 1040)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func downloadJobRow(_ job: DownloadJobSnapshot) -> some View {
        let status = DownloadTaskStatus(rawValue: job.status) ?? .queued
        let thumbURL = (job.mediumUrl?.isEmpty == false) ? job.mediumUrl! : job.url

        return HStack(spacing: 14) {
            Button {
                if job.illustId > 0 {
                    appState.openIllust(id: job.illustId, title: job.title)
                }
            } label: {
                thumbnailView(urlString: thumbURL, xRestrict: job.xRestrict ?? 0)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.75)
                    )
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Button {
                        if job.illustId > 0 {
                            appState.openIllust(id: job.illustId, title: job.title)
                        }
                    } label: {
                        Text(job.title.isEmpty ? job.fileName : job.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)

                    statusBadge(for: status)
                }

                HStack(spacing: 8) {
                    if !job.userName.isEmpty {
                        Button {
                            if job.userId > 0 {
                                appState.openArtist(userId: job.userId, name: job.userName)
                            }
                        } label: {
                            Text(job.userName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(job.fileName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if status == .running {
                    let progress = min(max(job.progress ?? 0, 0), 1)
                    HStack(spacing: 8) {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                } else if status == .queued {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text(l10n("download_status_queued", fallback: "等待开始…"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 10)

            rowActions(for: job, status: status)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.06), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func thumbnailView(urlString: String, xRestrict: Int) -> some View {
        let shouldMask = xRestrict > 0 && appState.runtime.settings.r18FilterRule != .show
        ZStack {
            MacAsyncImageView(urlString: urlString, maxPixelSize: 240, contentMode: .fill)
            if shouldMask {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay {
                        Image(systemName: "sparkles")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                    }
            }
        }
    }

    private func statusBadge(for status: DownloadTaskStatus) -> some View {
        let (label, color): (String, Color) = {
            switch status {
            case .completed:
                return (l10n("download_status_completed", fallback: "已完成"), .green)
            case .failed:
                return (l10n("download_status_failed", fallback: "失败"), .red)
            case .running:
                return (l10n("download_status_running", fallback: "下载中"), .accentColor)
            default:
                return (l10n("download_status_waiting", fallback: "等待中"), .secondary)
            }
        }()

        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }

    @ViewBuilder
    private func rowActions(for job: DownloadJobSnapshot, status: DownloadTaskStatus) -> some View {
        HStack(spacing: 6) {
            if status == .completed {
                Button {
                    revealDownloadedJob(job)
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                        .font(.system(size: 15))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass)
                .help(l10n("mac_reveal_in_finder", fallback: "在访达中显示"))
            }

            if status == .failed {
                Button {
                    Task {
                        _ = await appState.runtime.downloads.retry(id: job.id)
                        await refreshJobs()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glass)
                .help(l10n("retry", fallback: "重试"))
            }

            Button {
                Task {
                    _ = await appState.runtime.downloads.delete(id: job.id)
                    await refreshJobs()
                }
            } label: {
                Image(systemName: (status == .running || status == .queued) ? "xmark" : "trash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle((status == .running || status == .queued) ? Color.primary : Color.secondary)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.glass)
            .help(
                (status == .running || status == .queued)
                    ? l10n("cancel", fallback: "取消")
                    : l10n("delete", fallback: "删除记录")
            )
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "arrow.down.circle")
                .font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light))
                .foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Queue Polling & Finder Reveal

    private func pollDownloadQueueLoop() async {
        isLoading = !hasLoaded
        await refreshJobs()
        isLoading = false
        hasLoaded = true

        while !Task.isCancelled {
            let intervalNs: UInt64 = activeCount > 0 ? 750_000_000 : 2_000_000_000
            try? await Task.sleep(nanoseconds: intervalNs)
            guard !Task.isCancelled else { break }
            await refreshJobs()
        }
    }

    private func refreshJobs() async {
        let fetched = await appState.runtime.downloads.jobs()
        await MainActor.run {
            if fetched != jobs {
                jobs = fetched
            }
        }
    }

    private func revealDownloadedJob(_ job: DownloadJobSnapshot) {
        let manager = MacFinderSaveManager.shared
        let sanitizedSegments = job.fileName
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }

        var revealed = false
        do {
            try manager.withDownloadDirectoryAccess { rootURL in
                var target = rootURL
                for seg in sanitizedSegments {
                    target.appendPathComponent(seg, isDirectory: false)
                }
                if FileManager.default.fileExists(atPath: target.path) {
                    manager.revealFile(at: target)
                    revealed = true
                }
            }
        } catch {
            revealed = false
        }

        if !revealed {
            manager.revealDownloadFolder()
        }
    }

    private func badgeCount(for filter: MacDownloadFilter) -> Int {
        switch filter {
        case .all: return jobs.count
        case .active: return activeCount
        case .completed: return completedCount
        case .failed: return failedCount
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
