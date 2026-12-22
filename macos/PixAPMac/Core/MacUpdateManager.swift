import Foundation
import PixAPCore
import SwiftUI

/// Native macOS update coordinator matching iOS `UpdateManager` semantics 1:1:
/// - Scheduled silent launch check honoring `settings.updateCheckFrequency` and `lastUpdateCheckAt`.
/// - Sidebar update banner visibility honoring `ignoreUpdateVersion` and session dismissal.
/// - Non-destructive Debug Menu simulation (`debugSimulateUpdate`) so the sidebar banner can be previewed cleanly.
// 用户决策：启动检查更新按偏好设置频率（默认 6 小时）静默执行，有更新时在左侧导航栏设置项上方展示更新提示卡片，支持查看近 5 版日志、本次关闭与忽略此版本。
@MainActor
final class MacUpdateManager: ObservableObject {
    static let shared = MacUpdateManager()

    @Published private(set) var latestRelease: ReleaseUpdateInfo?
    @Published private(set) var isBannerDismissedForSession = false
    @Published var detailSheetInfo: ReleaseUpdateInfo?
    @Published private(set) var debugSimulateUpdate = false
    @Published private var debugBannerDismissed = false
    @Published private var debugIgnoredSimulated = false

    private var hasScheduledLaunchCheck = false
    private var launchTask: Task<Void, Never>?
    private var settingsObserver: NSObjectProtocol?
    private let simulatedPublishedAt = Date()

    private var runtime: PixAPRuntime { PixAPRuntime.shared }
    private var settings: AppSettingsStore { runtime.settings }

    private init() {
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    deinit {
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
    }

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.4.4"
    }

    /// Release info to display in the sidebar update card (`nil` when up-to-date, ignored, or dismissed).
    var visibleBannerInfo: ReleaseUpdateInfo? {
        if debugSimulateUpdate {
            guard !debugBannerDismissed, !debugIgnoredSimulated else { return nil }
            return simulatedReleaseInfo
        }
        guard !runtime.isDemoMode,
              settings.updateCheckFrequency != .never,
              !isBannerDismissedForSession,
              let latest = latestRelease,
              latest.hasUpdate
        else {
            return nil
        }
        if let ignored = settings.ignoreUpdateVersion,
           !ignored.isEmpty,
           ignored == latest.version {
            return nil
        }
        return latest
    }

    var simulatedReleaseInfo: ReleaseUpdateInfo {
        if let latest = runtime.isDemoMode ? nil : latestRelease {
            return latest.asSimulatedUpdate()
        }
        let entries = ReleaseNotesLocalizer.simulatedRecentReleases(latestVersion: currentVersion, count: 5)
        let first = entries[0]
        return ReleaseUpdateInfo(
            tagName: first.tagName,
            version: first.version,
            htmlURL: UpdateClient.latestReleaseWebURL,
            releaseNotes: first.releaseNotes,
            localizedReleaseNotes: first.localizedReleaseNotes,
            recentReleases: entries,
            publishedAt: first.publishedAt ?? simulatedPublishedAt,
            hasUpdate: true,
            resolvedPlatform: .macos
        )
    }

    func scheduleLaunchCheckIfNeeded() {
        guard !hasScheduledLaunchCheck else { return }
        hasScheduledLaunchCheck = true
        guard !runtime.isDemoMode else { return }
        let freq = settings.updateCheckFrequency
        guard freq.shouldCheckOnLaunch(lastCheckAt: settings.lastUpdateCheckAt, isColdLaunch: true) else { return }

        launchTask?.cancel()
        launchTask = Task { @MainActor [weak self] in
            // Let initial UI settle for 2s before background update probe.
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            await self.performSilentCheck()
        }
    }

    func performSilentCheck() async {
        guard !runtime.isDemoMode else { return }
        let current = currentVersion
        let allowAnon = settings.anonymousUsageCountingEnabled
        let (pendingPeriods, bucket) = UpdateClient.pendingAnonymousPeriods(
            lastDay: settings.lastAnonymousCountDay,
            lastWeek: settings.lastAnonymousCountWeek,
            lastMonth: settings.lastAnonymousCountMonth
        )
        do {
            let outcome = try await UpdateClient.checkWithOutcome(
                currentVersion: current,
                allowAnonymousCounting: allowAnon,
                pendingPeriod: allowAnon ? pendingPeriods : [],
                platform: .macos
            )
            settings.lastUpdateCheckAt = Date()
            if outcome.countedViaAnonymousEndpoint && allowAnon {
                settings.recordAnonymousCountBucket(bucket)
            }
            latestRelease = outcome.info
            if outcome.info.hasUpdate {
                isBannerDismissedForSession = false
            }
        } catch {
            // Silent background failure — About tab surfaces explicit errors on manual check.
        }
    }

    func updateCachedRelease(_ info: ReleaseUpdateInfo) {
        latestRelease = info
        settings.lastUpdateCheckAt = Date()
        if info.hasUpdate {
            isBannerDismissedForSession = false
        }
    }

    func dismissBannerForSession() {
        if debugSimulateUpdate {
            debugBannerDismissed = true
        } else {
            isBannerDismissedForSession = true
        }
    }

    func ignoreVersion(_ version: String) {
        if debugSimulateUpdate {
            debugIgnoredSimulated = true
        } else {
            settings.ignoreUpdateVersion = version
        }
        detailSheetInfo = nil
    }

    func setDebugSimulateUpdate(_ enabled: Bool) {
        debugSimulateUpdate = enabled
        if enabled {
            debugBannerDismissed = false
            debugIgnoredSimulated = false
        }
    }
}
