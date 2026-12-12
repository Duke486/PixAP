import PixAPCore
import SwiftUI
import UIKit

// MARK: - Sideload Updater Detection (SideStore / AltStore / Feather)

// 用户决策：应用内「检查更新」弹窗通过 canOpenURL 自动检测本机已安装的自签工具（SideStore / AltStore / Feather）；
// 检测到时优先提供「在 XX 中更新」主按钮并在下方附轻巧「前往下载」文字链接，未检测到时保留「前往下载」主按钮并补充「复制源地址」。
enum SideloadUpdaterApp: String, CaseIterable, Equatable {
    case sideStore = "sidestore"
    case altStore = "altstore"
    case feather = "feather"

    static let sourceURLString = "https://raw.githubusercontent.com/Duke486/PixAP/refs/heads/sidestore/sidestore.json"

    var displayName: String {
        switch self {
        case .sideStore: return "SideStore"
        case .altStore: return "AltStore"
        case .feather: return "Feather"
        }
    }

    var scheme: String { rawValue }

    var updateURLString: String {
        switch self {
        case .sideStore:
            return "sidestore://source?url=\(Self.sourceURLString)"
        case .altStore:
            return "altstore://source?url=\(Self.sourceURLString)"
        case .feather:
            return "feather://source/\(Self.sourceURLString)"
        }
    }

    static var supportsSideloadDetection: Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        return !ProcessInfo.processInfo.isiOSAppOnMac
        #endif
    }

    @MainActor
    static func detectInstalled() -> SideloadUpdaterApp? {
        #if targetEnvironment(simulator) || DEBUG
        if let override = ProcessInfo.processInfo.environment["PIXAP_DEMO_SIDELOAD_TOOL"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !override.isEmpty {
            if override == "none" {
                return nil
            }
            if let matched = SideloadUpdaterApp(rawValue: override) {
                return matched
            }
        }
        #endif
        guard supportsSideloadDetection else { return nil }
        let app = UIApplication.shared
        for candidate in allCases {
            if let probeURL = URL(string: "\(candidate.scheme)://"),
               app.canOpenURL(probeURL) {
                return candidate
            }
        }
        return nil
    }
}

// MARK: - Unified Update Check Manager

enum AboutUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate
    case updateAvailable(ReleaseUpdateInfo)
    case failed
}

/// Centralized update coordinator powering:
/// 1. Scheduled launch checks (default 6h interval, configurable in Preferences).
/// 2. The full-width update banner card in "More" below Manga & Novel.
/// 3. Immediate update checks & status badge in "About".
/// 4. Shared update detail sheet with simple Markdown rendering.
/// 5. Non-destructive Debug Menu simulation ("假装有新版本").
// 用户决策：启动检查更新按偏好设置频率（默认 6 小时）静默执行，有更新时在「更多」漫画/小说卡片下方展示更新长卡片，关于页打开时立即检查更新并在版本号处展示状态。
@MainActor
final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()

    @Published private(set) var latestRelease: ReleaseUpdateInfo?
    @Published private(set) var aboutStatus: AboutUpdateStatus = .idle
    @Published var detailSheetInfo: ReleaseUpdateInfo?
    @Published private(set) var isBannerDismissedForSession = false
    @Published var recentReleases: [ReleaseHistoryEntry] = []
    @Published var isLoadingRecentReleases = false
    @Published var recentReleasesLoadFailed = false
    var recentReleasesTask: Task<Void, Never>?

    // Debug simulation state (ephemeral, never mutates real `ignoreUpdateVersion`).
    @Published private(set) var debugSimulateUpdate = false
    @Published private var debugBannerDismissed = false
    @Published private var debugIgnoredSimulated = false
    @Published private var debugOverrideNeverFrequency = false

    private var isCheckInFlight = false
    private var launchCheckTask: Task<Void, Never>?
    private var isLaunchCheckSleeping = false
    private var activeCheckGeneration: UInt64 = 0
    private var lastObservedFrequency: UpdateCheckFrequency
    let simulatedPublishedAt = Date()
    private var settingsObserver: NSObjectProtocol?
    private var pendingDownloadURL: String?

    private var runtime: PixAPRuntime { PixAPRuntime.shared }
    private var settings: AppSettingsStore { runtime.settings }

    private init() {
        lastObservedFrequency = PixAPRuntime.shared.settings.updateCheckFrequency
        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncObservedFrequencyIfNeeded()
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
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var fallbackSimulatedReleaseInfo: ReleaseUpdateInfo {
        UpdateClient.simulatedRelease(
            currentVersion: currentVersion,
            language: settings.language,
            publishedAt: simulatedPublishedAt
        )
    }

    // 用户决策：调试菜单「假装有新版本」默认把获取到的当前最新版本作为新版来假装；如果无法获取（含离线或演示模式），再展示纯示例性文本。
    var simulatedReleaseInfo: ReleaseUpdateInfo {
        UpdateClient.simulatedRelease(
            fromLatest: runtime.isDemoMode ? nil : latestRelease,
            currentVersion: currentVersion,
            language: settings.language,
            publishedAt: simulatedPublishedAt
        )
    }

    var activeAboutStatus: AboutUpdateStatus {
        if debugSimulateUpdate {
            return .updateAvailable(simulatedReleaseInfo)
        }
        return aboutStatus
    }

    /// Update info to display on the "More" banner card, or `nil` when hidden.
    var bannerUpdateInfo: ReleaseUpdateInfo? {
        if debugSimulateUpdate {
            guard !debugBannerDismissed, !debugIgnoredSimulated else { return nil }
            if !debugOverrideNeverFrequency && settings.updateCheckFrequency == .never {
                return nil
            }
            return simulatedReleaseInfo
        }
        guard let info = latestRelease, info.hasUpdate else { return nil }
        guard !isBannerDismissedForSession else { return nil }
        guard settings.updateCheckFrequency != .never else { return nil }
        guard settings.ignoreUpdateVersion != info.version else { return nil }
        return info
    }

    /// Invoked from the Preferences frequency picker so banner visibility and silent checks stay
    /// bidirectionally synchronized with "永不检查更新".
    func handlePreferenceFrequencyChange(to newValue: UpdateCheckFrequency) {
        let previous = lastObservedFrequency
        if settings.updateCheckFrequency != newValue {
            settings.updateCheckFrequency = newValue
        }
        handleFrequencyChanged(from: previous, to: newValue)
    }

    private func syncObservedFrequencyIfNeeded() {
        let current = settings.updateCheckFrequency
        guard current != lastObservedFrequency else { return }
        let previous = lastObservedFrequency
        handleFrequencyChanged(from: previous, to: current)
    }

    func handleFrequencyChanged(from old: UpdateCheckFrequency, to new: UpdateCheckFrequency) {
        lastObservedFrequency = new
        guard old != new else { return }

        if new == .never {
            if isLaunchCheckSleeping {
                cancelLaunchCheckTask()
            }
            withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
                debugOverrideNeverFrequency = false
            }
            objectWillChange.send()
            return
        }

        if old == .never {
            withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
                isBannerDismissedForSession = false
                debugBannerDismissed = false
            }
            objectWillChange.send()

            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            if ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil {
                return
            }
            #endif
            if !debugSimulateUpdate && latestRelease == nil && !runtime.isDemoMode && settings.guideCompleted {
                startSilentBackgroundCheck(delayForColdLaunch: false)
            }
            return
        }

        objectWillChange.send()
    }

    private func cancelLaunchCheckTask() {
        activeCheckGeneration &+= 1
        launchCheckTask?.cancel()
        launchCheckTask = nil
        isLaunchCheckSleeping = false
        isCheckInFlight = false
    }

    private func performUpdateCheck(currentVersion version: String) async throws -> ReleaseUpdateInfo {
        let allowCounting = settings.anonymousUsageCountingEnabled && !runtime.isDemoMode
        let pending: (periods: AnonymousActivePeriod, bucket: AnonymousActiveBucket)? = allowCounting
            ? UpdateClient.pendingAnonymousPeriods(
                lastDay: settings.lastAnonymousCountDay,
                lastWeek: settings.lastAnonymousCountWeek,
                lastMonth: settings.lastAnonymousCountMonth
            )
            : nil
        let outcome = try await UpdateClient.checkWithOutcome(
            currentVersion: version,
            allowAnonymousCounting: allowCounting,
            pendingPeriod: pending?.periods ?? []
        )
        if outcome.countedViaAnonymousEndpoint,
           let pending,
           !pending.periods.isEmpty,
           settings.anonymousUsageCountingEnabled {
            settings.recordAnonymousCountBucket(pending.bucket)
        }
        return outcome.info
    }

    private func startSilentBackgroundCheck(delayForColdLaunch: Bool) {
        guard !isCheckInFlight else { return }
        let version = currentVersion
        guard !version.isEmpty else { return }

        activeCheckGeneration &+= 1
        let generation = activeCheckGeneration
        isCheckInFlight = true

        launchCheckTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeCheckGeneration == generation {
                    self.isLaunchCheckSleeping = false
                    self.launchCheckTask = nil
                    self.isCheckInFlight = false
                }
            }
            if delayForColdLaunch {
                self.isLaunchCheckSleeping = true
                do {
                    try await Task.sleep(nanoseconds: 1_200_000_000)
                } catch {
                    return
                }
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                self.isLaunchCheckSleeping = false
            }
            guard !self.debugSimulateUpdate,
                  !self.runtime.isDemoMode,
                  self.settings.updateCheckFrequency != .never else {
                return
            }
            do {
                let info = try await self.performUpdateCheck(currentVersion: version)
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                self.settings.lastUpdateCheckAt = Date()
                self.applyFetchedRelease(info)
                if info.hasUpdate && self.settings.ignoreUpdateVersion != info.version {
                    self.isBannerDismissedForSession = false
                }
            } catch {
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                // Silent on scheduled background checks unless About is actively waiting on this check.
                if self.aboutStatus == .checking {
                    self.aboutStatus = .failed
                }
            }
        }
    }

    /// Called on cold launch and foreground return; enforces the configured check interval.
    func checkOnAppLaunchIfNeeded(isColdLaunch: Bool) {
        guard !debugSimulateUpdate else { return }
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil {
            return
        }
        #endif
        guard !runtime.isDemoMode, settings.guideCompleted else { return }
        guard settings.updateCheckFrequency.shouldCheckOnLaunch(
            lastCheckAt: settings.lastUpdateCheckAt,
            now: Date(),
            isColdLaunch: isColdLaunch
        ) else {
            return
        }
        startSilentBackgroundCheck(delayForColdLaunch: isColdLaunch)
    }

    /// Triggered automatically whenever the user opens the About page (or taps version to retry).
    func checkImmediatelyForAbout() {
        if debugSimulateUpdate {
            fetchLatestForDebugSimulationIfNeeded()
            objectWillChange.send()
            return
        }
        if runtime.isDemoMode {
            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            if let demoState = ProcessInfo.processInfo.environment["PIXAP_DEMO_UPDATE"] {
                if demoState == "available" {
                    setDebugSimulateUpdate(true)
                    return
                } else if demoState == "latest" {
                    aboutStatus = .upToDate
                    return
                }
            }
            #endif
            aboutStatus = .upToDate
            return
        }
        if isCheckInFlight {
            if isLaunchCheckSleeping {
                cancelLaunchCheckTask()
            } else {
                aboutStatus = .checking
                return
            }
        }
        let version = currentVersion
        guard !version.isEmpty else {
            aboutStatus = .failed
            return
        }
        activeCheckGeneration &+= 1
        let generation = activeCheckGeneration
        isCheckInFlight = true
        aboutStatus = .checking
        Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeCheckGeneration == generation {
                    self.isCheckInFlight = false
                }
            }
            do {
                let info = try await self.performUpdateCheck(currentVersion: version)
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                self.settings.lastUpdateCheckAt = Date()
                self.applyFetchedRelease(info)
            } catch {
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                self.aboutStatus = .failed
            }
        }
    }

    func dismissBannerForSession() {
        PixAPHaptics.impact(.light)
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
            if debugSimulateUpdate {
                debugBannerDismissed = true
            } else {
                isBannerDismissedForSession = true
            }
        }
    }

    enum DownloadDispatchAction: Equatable {
        case deferredUntilSheetDismiss
        case alreadyQueued
        case openImmediately
    }

    private func applyFetchedRelease(_ info: ReleaseUpdateInfo) {
        let fallbackVersion = fallbackSimulatedReleaseInfo.version
        latestRelease = info
        if !info.recentReleases.isEmpty {
            recentReleases = info.recentReleases
        }
        aboutStatus = info.hasUpdate ? .updateAvailable(info) : .upToDate
        if debugSimulateUpdate,
           let activeDetail = detailSheetInfo,
           activeDetail.version == fallbackVersion {
            detailSheetInfo = simulatedReleaseInfo
        }
    }

    private func fetchLatestForDebugSimulationIfNeeded() {
        guard debugSimulateUpdate, !runtime.isDemoMode, latestRelease == nil else { return }
        if isCheckInFlight {
            if isLaunchCheckSleeping {
                cancelLaunchCheckTask()
            } else {
                return
            }
        }
        let version = currentVersion
        guard !version.isEmpty else { return }

        activeCheckGeneration &+= 1
        let generation = activeCheckGeneration
        isCheckInFlight = true
        let allowAnonymous = settings.anonymousUsageCountingEnabled && !runtime.isDemoMode

        Task { [weak self] in
            guard let self else { return }
            defer {
                if self.activeCheckGeneration == generation {
                    self.isCheckInFlight = false
                }
            }
            do {
                let outcome = try await UpdateClient.checkWithOutcome(
                    currentVersion: version,
                    allowAnonymousCounting: allowAnonymous,
                    pendingPeriod: []
                )
                guard self.activeCheckGeneration == generation, !Task.isCancelled else { return }
                self.applyFetchedRelease(outcome.info)
            } catch {
                // Failed to fetch latest release: keep `latestRelease` nil so `simulatedReleaseInfo`
                // falls back to local placeholder release notes.
            }
        }
    }

    func ignoreVersion(_ info: ReleaseUpdateInfo) {
        PixAPHaptics.impact(.light)
        let lang = settings.language
        pendingDownloadURL = nil
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
            if debugSimulateUpdate {
                debugIgnoredSimulated = true
            } else {
                settings.ignoreUpdateVersion = info.version
            }
            detailSheetInfo = nil
        }
        let fmt = PixAPL10n.text("ignored_version_format", language: lang, fallback: "已忽略版本 %@")
        NativeHUD.showInfo(String(format: fmt, info.tagName))
    }

    func neverCheckUpdates() {
        PixAPHaptics.impact(.light)
        let lang = settings.language
        if isLaunchCheckSleeping {
            cancelLaunchCheckTask()
        }
        pendingDownloadURL = nil
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
            lastObservedFrequency = .never
            settings.updateCheckFrequency = .never
            debugOverrideNeverFrequency = false
            detailSheetInfo = nil
        }
        NativeHUD.showInfo(
            PixAPL10n.text("auto_update_check_disabled", language: lang, fallback: "已关闭自动检查更新")
        )
    }

    func openDetails(for info: ReleaseUpdateInfo) {
        PixAPHaptics.impact(.light)
        pendingDownloadURL = nil
        detailSheetInfo = info
    }

    func dismissDetails() {
        pendingDownloadURL = nil
        detailSheetInfo = nil
    }

    // 用户决策：点击更新详情页「在自签工具中更新」或「前往下载」时先关闭详情弹窗，待弹窗完全收起且宿主控制器就绪后再打开目标链接/App，避免跳转随弹窗收起一并被关闭。
    func beginExternalOpen(urlString: String) -> DownloadDispatchAction {
        if pendingDownloadURL != nil {
            return .alreadyQueued
        }
        PixAPHaptics.impact(.light)
        if detailSheetInfo != nil {
            pendingDownloadURL = urlString
            detailSheetInfo = nil
            return .deferredUntilSheetDismiss
        }
        return .openImmediately
    }

    func beginDownload(for info: ReleaseUpdateInfo) -> DownloadDispatchAction {
        beginExternalOpen(urlString: info.htmlURL)
    }

    func consumePendingDownloadURL() -> String? {
        defer { pendingDownloadURL = nil }
        return pendingDownloadURL
    }

    func copySideStoreSourceURL() {
        PixAPHaptics.impact(.light)
        UIPasteboard.general.string = SideloadUpdaterApp.sourceURLString
        NativeHUD.showSuccess(
            PixAPL10n.text("source_url_copied", language: settings.language, fallback: "已复制订阅源地址")
        )
    }

    func setDebugSimulateUpdate(_ enabled: Bool) {
        let activeSimulatedVersion = simulatedReleaseInfo.version
        let fallbackVersion = fallbackSimulatedReleaseInfo.version
        withAnimation(.spring(duration: 0.28, bounce: 0.1)) {
            debugSimulateUpdate = enabled
            debugBannerDismissed = false
            debugIgnoredSimulated = false
            debugOverrideNeverFrequency = enabled
            if !enabled,
               let activeDetail = detailSheetInfo,
               activeDetail.version == activeSimulatedVersion || activeDetail.version == fallbackVersion {
                pendingDownloadURL = nil
                detailSheetInfo = nil
            }
        }
        if enabled {
            fetchLatestForDebugSimulationIfNeeded()
        } else if !runtime.isDemoMode {
            checkImmediatelyForAbout()
        }
    }

    func resetForRuntimeSwitch() {
        cancelLaunchCheckTask()
        latestRelease = nil
        aboutStatus = .idle
        pendingDownloadURL = nil
        detailSheetInfo = nil
        recentReleasesTask?.cancel(); recentReleasesTask = nil
        recentReleases = []; isLoadingRecentReleases = false; recentReleasesLoadFailed = false
        isBannerDismissedForSession = false
        debugSimulateUpdate = false
        debugBannerDismissed = false
        debugIgnoredSimulated = false
        debugOverrideNeverFrequency = false
        lastObservedFrequency = settings.updateCheckFrequency
    }
}

// MARK: - More Page Update Banner Card

// 用户决策：如有更新，在「更多」界面漫画和小说卡片下方展示更新长卡片，包含新版本号、右上角叉号直接关闭、右下角「忽略 / 显示详情」文本按钮。
struct MoreUpdateBannerCard: View {
    let info: ReleaseUpdateInfo
    let l10n: (String, String?) -> String
    let onDismiss: () -> Void
    let onIgnoreVersion: () -> Void
    let onNeverCheck: () -> Void
    let onShowDetails: () -> Void

    @State private var showIgnoreDialog = false

    private let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(
                        Color.accentColor.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n("update_detected", "发现新版本"))
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(info.tagName)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 32, height: 32, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n("close", "关闭"))
                .accessibilityIdentifier("settings-more-update-close")
            }

            Divider()
                .opacity(0.45)

            HStack(spacing: 18) {
                Spacer(minLength: 0)

                Button {
                    showIgnoreDialog = true
                } label: {
                    Text(l10n("ignore", "忽略"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-more-update-ignore")
                .confirmationDialog(
                    l10n("ignore_update_title", "忽略更新"),
                    isPresented: $showIgnoreDialog,
                    titleVisibility: .visible
                ) {
                    Button(l10n("ignore_this_version", "忽略此版本")) {
                        onIgnoreVersion()
                    }
                    Button(l10n("never_check_updates", "永不检查更新"), role: .destructive) {
                        onNeverCheck()
                    }
                    Button(l10n("cancel", "取消"), role: .cancel) {}
                }

                Button {
                    onShowDetails()
                } label: {
                    Text(l10n("show_details", "显示详情"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings-more-update-details")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pixapCardBackground, in: cardShape)
        .overlay(
            cardShape.strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
        )
        .contentShape(cardShape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("settings-more-update-card")
    }
}

// MARK: - Update Detail Sheet (with Simple Markdown Release Notes)

struct UpdateDetailSheetView: View {
    let info: ReleaseUpdateInfo
    let currentVersion: String
    let language: AppLanguage
    let l10n: (String, String?) -> String
    let detectedSideloadApp: SideloadUpdaterApp?
    let showCopySourceAction: Bool
    let onIgnoreVersion: () -> Void
    let onUpdateInSideloadApp: (SideloadUpdaterApp) -> Void
    let onDownload: () -> Void
    let onCopySourceURL: () -> Void
    let onClose: () -> Void
    var preferredColorScheme: ColorScheme? = nil
    @ObservedObject private var updateManager = UpdateManager.shared

    private var formattedReleaseDate: String? {
        guard let date = info.publishedAt else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language.localeIdentifier)
        formatter.dateStyle = .medium; formatter.timeStyle = .none
        return String(format: l10n("update_release_date_format", "发布日期：%@"), formatter.string(from: date))
    }

    private var resolvedReleaseNotes: String {
        let trimmed = info.resolvedReleaseNotes(for: language)
        return trimmed.isEmpty
            ? String(format: l10n("update_available_message_format", "PixAP %@ 已发布，可前往 GitHub 下载最新安装包。"), info.tagName)
            : trimmed
    }

    private var recentHistoryEntries: [ReleaseHistoryEntry] {
        let direct = info.recentHistoryReleases(excludingLatest: true, limit: 5)
        if !direct.isEmpty { return direct }
        return Array(updateManager.recentReleases.filter { $0.tagName != info.tagName }.prefix(5))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeader
                    notesCard
                    if !recentHistoryEntries.isEmpty {
                        RecentReleasesDividerSection(
                            entries: recentHistoryEntries,
                            currentVersion: currentVersion,
                            language: language,
                            l10n: l10n
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomActionBar }
            .navigationTitle(l10n("update_details_title", "更新详情"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n("close", "关闭")) { onClose() }
                }
            }
            .task {
                if recentHistoryEntries.isEmpty {
                    updateManager.loadRecentReleasesIfNeeded()
                }
            }
        }
        .accessibilityIdentifier("settings-update-detail-sheet")
    }

    private var heroHeader: some View {
        HStack(spacing: 14) {
            Image("PixAPBrandIcon")
                .resizable().interpolation(.high).scaledToFill()
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text("PixAP").font(.title3.weight(.bold)).foregroundStyle(.primary)
                    Text(info.tagName)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }
                if let dateText = formattedReleaseDate {
                    Text(dateText).font(.footnote).foregroundStyle(.secondary)
                }
                Text(String(format: l10n("update_current_version_format", "当前版本 %@"), "v\(currentVersion)"))
                    .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    // 用户决策：更新详情页将「本次新版本更新内容」与「近期历史版本」拆分为独立卡片与明显视觉层级，确保主次泾渭分明。
    private var notesCard: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Text(l10n("update_release_notes", "更新内容"))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)

                Text(info.tagName)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)

            SimpleMarkdownView(markdown: resolvedReleaseNotes, emphasis: .primary)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.pixapCardBackground, in: shape)
                .overlay(shape.strokeBorder(Color.accentColor.opacity(0.24), lineWidth: 1))
        }
    }

    // 用户决策：检测到 SideStore / AltStore / Feather 时主按钮优先提供「在 XX 中更新」并在下方附轻巧「前往下载」文字链接；
    // 未检测到时保留「前往下载」主按钮并在下方补充「复制源地址」。
    private var bottomActionBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.35)
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Button {
                        onIgnoreVersion()
                    } label: {
                        Text(l10n("ignore_this_version", "忽略此版本"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.large)
                    .accessibilityIdentifier("settings-update-detail-ignore")

                    if let sideloadApp = detectedSideloadApp {
                        Button {
                            onUpdateInSideloadApp(sideloadApp)
                        } label: {
                            HStack(spacing: 6) {
                                Text(
                                    String(
                                        format: l10n("update_in_sideload_tool_format", "在 %@ 中更新"),
                                        sideloadApp.displayName
                                    )
                                )
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                PixAPExternalLinkIcon(size: 14, lineWidth: 1.5)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .accessibilityIdentifier("settings-update-detail-sideload")
                    } else {
                        // 用户决策：凡是打开浏览器的行/按钮均使用右上角开口外链箭头矢量图标 PixAPExternalLinkIcon。
                        Button {
                            onDownload()
                        } label: {
                            HStack(spacing: 6) {
                                Text(l10n("go_to_download", "前往下载"))
                                    .font(.subheadline.weight(.semibold))
                                PixAPExternalLinkIcon(size: 14, lineWidth: 1.5)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(.glassProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                        .accessibilityIdentifier("settings-update-detail-download")
                    }
                }

                if detectedSideloadApp != nil {
                    Button {
                        onDownload()
                    } label: {
                        HStack(spacing: 4) {
                            Text(l10n("go_to_download", "前往下载"))
                                .font(.footnote.weight(.medium))
                            PixAPExternalLinkIcon(size: 11.5, lineWidth: 1.25)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-update-detail-download-link")
                } else if showCopySourceAction {
                    Button {
                        onCopySourceURL()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text(l10n("copy_source_url", "复制源地址"))
                                .font(.footnote.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings-update-detail-copy-source")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 10)
        }
        .background(.ultraThinMaterial)
    }
}

// MARK: - Lightweight Simple Markdown Renderer

enum SimpleMarkdownBlock: Equatable, Identifiable {
    case heading(id: Int, level: Int, text: String)
    case bulletItem(id: Int, indent: Int, text: String)
    case numberedItem(id: Int, number: String, text: String)
    case blockquote(id: Int, text: String)
    case codeBlock(id: Int, code: String)
    case divider(id: Int)
    case paragraph(id: Int, text: String)

    var id: Int {
        switch self {
        case let .heading(id, _, _),
             let .bulletItem(id, _, _),
             let .numberedItem(id, _, _),
             let .blockquote(id, _),
             let .codeBlock(id, _),
             let .divider(id),
             let .paragraph(id, _):
            return id
        }
    }

    static func parse(_ source: String) -> [SimpleMarkdownBlock] {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var blocks: [SimpleMarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var inCodeFence = false
        var codeLines: [String] = []
        var nextID = 0

        func makeID() -> Int {
            defer { nextID += 1 }
            return nextID
        }

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n")
            blocks.append(.paragraph(id: makeID(), text: joined))
            paragraphBuffer.removeAll()
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                if inCodeFence {
                    blocks.append(.codeBlock(id: makeID(), code: codeLines.joined(separator: "\n")))
                    codeLines.removeAll()
                    inCodeFence = false
                } else {
                    inCodeFence = true
                }
                continue
            }

            if inCodeFence {
                codeLines.append(rawLine)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            // Horizontal divider: --- / *** / ___
            if isHorizontalRule(trimmed) {
                flushParagraph()
                blocks.append(.divider(id: makeID()))
                continue
            }

            // Headings: # .. ####
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                blocks.append(.heading(id: makeID(), level: heading.level, text: heading.text))
                continue
            }

            // Blockquote: > ...
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var body = String(trimmed.dropFirst())
                if body.hasPrefix(" ") { body = String(body.dropFirst()) }
                blocks.append(.blockquote(id: makeID(), text: body))
                continue
            }

            // Unordered list: - / * / +
            if let bullet = parseBullet(rawLine) {
                flushParagraph()
                blocks.append(.bulletItem(id: makeID(), indent: bullet.indent, text: bullet.text))
                continue
            }

            // Ordered list: 1. ...
            if let ordered = parseNumbered(trimmed) {
                flushParagraph()
                blocks.append(.numberedItem(id: makeID(), number: ordered.number, text: ordered.text))
                continue
            }

            paragraphBuffer.append(trimmed)
        }

        if inCodeFence && !codeLines.isEmpty {
            blocks.append(.codeBlock(id: makeID(), code: codeLines.joined(separator: "\n")))
        }
        flushParagraph()
        return blocks
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let title = rest.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        return (min(hashes, 4), title)
    }

    private static func parseBullet(_ rawLine: String) -> (indent: Int, text: String)? {
        var leadingSpaces = 0
        for ch in rawLine {
            if ch == " " { leadingSpaces += 1 }
            else if ch == "\t" { leadingSpaces += 2 }
            else { break }
        }
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return nil }
        let first = trimmed.first
        let second = trimmed[trimmed.index(after: trimmed.startIndex)]
        guard (first == "-" || first == "*" || first == "+") && second == " " else { return nil }
        let text = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (min(leadingSpaces / 2, 3), text)
    }

    private static func parseNumbered(_ trimmed: String) -> (number: String, text: String)? {
        guard let dotIdx = trimmed.firstIndex(of: ".") else { return nil }
        let numPart = trimmed[..<dotIdx]
        guard !numPart.isEmpty, numPart.allSatisfy(\.isNumber) else { return nil }
        let afterDot = trimmed.index(after: dotIdx)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        let text = trimmed[trimmed.index(after: afterDot)...].trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (String(numPart), text)
    }
}

struct SimpleMarkdownView: View {
    enum Emphasis {
        case primary
        case muted
    }

    let markdown: String
    var emphasis: Emphasis = .primary

    private var blocks: [SimpleMarkdownBlock] {
        SimpleMarkdownBlock.parse(markdown)
    }

    private var isMuted: Bool { emphasis == .muted }
    private var bodyFont: Font { isMuted ? .footnote : .subheadline }
    private var bodyColor: Color { isMuted ? .secondary : .primary }
    private var headingColor: Color { isMuted ? .primary.opacity(0.82) : .primary }
    private var markerColor: Color { isMuted ? .secondary.opacity(0.75) : Color.accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: isMuted ? 8 : 10) {
            ForEach(blocks) { block in
                blockView(block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func blockView(_ block: SimpleMarkdownBlock) -> some View {
        switch block {
        case let .heading(_, level, text):
            inlineText(text)
                .font(headingFont(for: level))
                .foregroundStyle(headingColor)
                .padding(.top, level <= 2 ? (isMuted ? 2 : 4) : (isMuted ? 1 : 2))

        case let .bulletItem(_, indent, text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(indent == 0 ? "•" : "◦")
                    .font(bodyFont.weight(.semibold))
                    .foregroundStyle(markerColor)
                inlineText(text)
                    .font(bodyFont)
                    .foregroundStyle(bodyColor)
                    .lineSpacing(isMuted ? 2.5 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)

        case let .numberedItem(_, number, text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(number).")
                    .font(bodyFont.weight(.semibold).monospacedDigit())
                    .foregroundStyle(markerColor)
                inlineText(text)
                    .font(bodyFont)
                    .foregroundStyle(bodyColor)
                    .lineSpacing(isMuted ? 2.5 : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }

        case let .blockquote(_, text):
            HStack(alignment: .top, spacing: 10) {
                Capsule()
                    .fill(isMuted ? Color.secondary.opacity(0.32) : Color.accentColor.opacity(0.45))
                    .frame(width: 3)
                inlineText(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

        case let .codeBlock(_, code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(bodyColor)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

        case .divider:
            Divider()
                .padding(.vertical, 4)

        case let .paragraph(_, text):
            inlineText(text)
                .font(bodyFont)
                .foregroundStyle(bodyColor)
                .lineSpacing(isMuted ? 2.5 : 3.5)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func headingFont(for level: Int) -> Font {
        if isMuted {
            switch level {
            case 1: return .subheadline.weight(.bold)
            case 2: return .subheadline.weight(.semibold)
            default: return .footnote.weight(.semibold)
            }
        }
        switch level {
        case 1: return .title3.weight(.bold)
        case 2: return .headline.weight(.bold)
        case 3: return .subheadline.weight(.bold)
        default: return .subheadline.weight(.semibold)
        }
    }

    private func inlineText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(raw)
    }
}

// MARK: - About Hidden Debug Menu (10-Tap on Brand Icon)

// 用户决策：在关于界面点击品牌图标 10 次触发调试菜单，支持「假装有新版本」、无副作用立即启动 OOBE、以及加载《爱丽丝梦游仙境》日文开头示例文本启动小说阅读器；菜单项保持极简无小字副标题。
// 用户决策：十连击打开调试菜单后 1 秒内禁止点击空白处误关菜单。
struct AboutDebugMenuSheetView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject var updateManager: UpdateManager
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    let dismissGuardDuration: TimeInterval
    let onClose: () -> Void
    let onLaunchOOBEPreview: () -> Void
    let onLaunchAliceNovelSample: () -> Void

    @State private var isDismissGuardActive: Bool
    @State private var isTestingAnonymousCount = false

    init(
        model: MoreSettingsModel,
        updateManager: UpdateManager,
        dismissGuardDuration: TimeInterval = 1.0,
        onClose: @escaping () -> Void,
        onLaunchOOBEPreview: @escaping () -> Void,
        onLaunchAliceNovelSample: @escaping () -> Void
    ) {
        self._model = ObservedObject(wrappedValue: model)
        self._updateManager = ObservedObject(wrappedValue: updateManager)
        self.dismissGuardDuration = dismissGuardDuration
        self.onClose = onClose
        self.onLaunchOOBEPreview = onLaunchOOBEPreview
        self.onLaunchAliceNovelSample = onLaunchAliceNovelSample
        self._isDismissGuardActive = State(initialValue: dismissGuardDuration > 0)
    }

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(model.l10n("debug_menu_section_update", fallback: "更新"))) {
                    Toggle(
                        isOn: Binding(
                            get: { updateManager.debugSimulateUpdate },
                            set: { enabled in
                                model.triggerHaptic()
                                updateManager.setDebugSimulateUpdate(enabled)
                            }
                        )
                    ) {
                        SettingsRowLabel(
                            title: model.l10n("debug_simulate_update", fallback: "假装有新版本"),
                            symbol: "sparkles"
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-simulate-update")

                    // 用户决策：调试菜单新增「测试用户+1统计功能」，点击立即带 `?debug=1` 请求匿名更新源，
                    // 服务端单独累加调试次数而不污染真实 DAU/WAU/MAU。
                    Button {
                        guard !isTestingAnonymousCount else { return }
                        model.triggerHaptic()
                        isTestingAnonymousCount = true
                        let version = updateManager.currentVersion
                        let startedAt = Date()
                        Task { @MainActor in
                            defer { isTestingAnonymousCount = false }
                            do {
                                let info = try await UpdateClient.checkAnonymousDebugPing(currentVersion: version)
                                let elapsedMs = max(1, Int(Date().timeIntervalSince(startedAt) * 1000))
                                PixAPHaptics.notification(.success)
                                let fmt = model.l10n(
                                    "debug_test_anonymous_user_count_success",
                                    fallback: "调试计数 +1 成功（%@ · %dms）"
                                )
                                NativeHUD.showSuccess(String(format: fmt, info.tagName, elapsedMs))
                            } catch {
                                PixAPHaptics.notification(.error)
                                let fmt = model.l10n(
                                    "debug_test_anonymous_user_count_failed",
                                    fallback: "测试失败：%@"
                                )
                                NativeHUD.showError(String(format: fmt, error.localizedDescription))
                            }
                        }
                    } label: {
                        HStack {
                            SettingsRowLabel(
                                title: model.l10n("debug_test_anonymous_user_count", fallback: "测试用户+1统计功能"),
                                symbol: "person.badge.plus"
                            )
                            Spacer()
                            if isTestingAnonymousCount {
                                ProgressView()
                                    .controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isTestingAnonymousCount)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-test-anonymous-count")
                }

                Section(header: Text(model.l10n("debug_menu_section_ui", fallback: "界面预览"))) {
                    Button {
                        model.triggerHaptic()
                        onLaunchOOBEPreview()
                    } label: {
                        HStack {
                            SettingsRowLabel(
                                title: model.l10n("debug_launch_oobe", fallback: "立即启动 OOBE"),
                                symbol: "hand.wave"
                            )
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-launch-oobe")

                    Button {
                        model.triggerHaptic()
                        onLaunchAliceNovelSample()
                    } label: {
                        HStack {
                            SettingsRowLabel(
                                title: model.l10n("debug_launch_alice_novel", fallback: "立即启动小说阅读器"),
                                symbol: "book.pages"
                            )
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-launch-novel")

                    // 用户决策：调试菜单支持重置插画详情多图下翻引导标记，让应用忘记已引导状态以便重新触发引导。
                    Button {
                        model.settings.didShowMultiPageJumpGuide = false
                        model.bumpRevision()
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(
                            model.l10n("debug_reset_multi_page_jump_guide_done", fallback: "已重置插画详情下翻引导")
                        )
                    } label: {
                        SettingsRowLabel(
                            title: model.l10n("debug_reset_multi_page_jump_guide", fallback: "重新触发插画详情下翻引导"),
                            symbol: "arrow.down.to.line"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-reset-jump-guide")
                }

                // 用户决策：调试菜单提供「暂时替换为虚假丰富的统计数据」（隔离临时模拟库，绝不污染真实数据）
                // 与「忘记统计 OOBE（下次启动生效）」。
                Section(header: Text(model.l10n("stats_title", fallback: "统计"))) {
                    Toggle(
                        isOn: Binding(
                            get: { model.settings.debugMockBrowsingStatsEnabled },
                            set: { enabled in
                                model.triggerHaptic()
                                model.settings.debugMockBrowsingStatsEnabled = enabled
                                model.bumpRevision()
                            }
                        )
                    ) {
                        SettingsRowLabel(
                            title: model.l10n("debug_mock_browsing_stats", fallback: "暂时替换为虚假丰富的统计数据"),
                            symbol: "chart.bar.xaxis"
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-mock-stats")

                    Button {
                        model.settings.forgetOOBEStep(.browsingStats)
                        model.bumpRevision()
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(
                            model.l10n("debug_forget_stats_oobe_done", fallback: "已忘记统计 OOBE，下次启动生效")
                        )
                    } label: {
                        SettingsRowLabel(
                            title: model.l10n("debug_forget_stats_oobe", fallback: "忘记统计 OOBE（下次启动生效）"),
                            symbol: "arrow.counterclockwise"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-forget-stats-oobe")
                }

                // 用户决策：调试菜单提供一次性操作项「下次测试假装不知道DS支持图片」，点击后清除 DS Flash 默认支持状态，
                // 让下一次开启或测试图片支持时完整走一遍真实的图片能力探测流程。
                Section(header: Text(model.l10n("translation_title", fallback: "翻译"))) {
                    Button {
                        model.triggerHaptic()
                        translationSettings.armDebugPretendUnknownDSVisionOnce()
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(
                            model.l10n(
                                "debug_pretend_unknown_ds_vision_once_done",
                                fallback: "已生效，下次开启或检测 DS 图片翻译将强制实测"
                            )
                        )
                    } label: {
                        HStack(spacing: 8) {
                            SettingsRowLabel(
                                title: model.l10n(
                                    "debug_pretend_unknown_ds_vision_once",
                                    fallback: "下次测试假装不知道DS支持图片"
                                ),
                                symbol: "eye.trianglebadge.exclamationmark"
                            )
                            Spacer()
                            if translationSettings.debugPretendUnknownDSVisionOnce {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-pretend-unknown-ds-vision")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(model.l10n("debug_menu_title", fallback: "调试菜单"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("close", fallback: "关闭")) {
                        onClose()
                    }
                }
            }
        }
        .accessibilityIdentifier("settings-debug-menu-sheet")
        .interactiveDismissDisabled(isDismissGuardActive)
        .task {
            guard isDismissGuardActive, dismissGuardDuration > 0 else { return }
            try? await Task.sleep(for: .seconds(dismissGuardDuration))
            guard !Task.isCancelled else { return }
            isDismissGuardActive = false
        }
    }
}

// MARK: - Ephemeral Debug Novel Sample (Alice's Adventures in Wonderland, 2-Episode Japanese Series)

// 用户决策：调试菜单爱丽丝示例加入第二章开篇作为模拟下一话，用于测试系列连载末页无缝续读、上翻回上一话与滚动模式双话衔接。
enum DebugNovelSamples {
    static let aliceSeriesID = -900_100
    static let aliceEpisode1ID = -900_001
    static let aliceEpisode2ID = -900_002

    private static let aliceSeriesTitle = "不思議の国のアリス（連載サンプル）"
    private static let aliceEpisode1Title = "不思議の国のアリス · 第一話"
    private static let aliceEpisode2Title = "不思議の国のアリス · 第二話（涙の池）"

    /// Resolves an ephemeral debug episode by its negative sample novel ID.
    static func ephemeralEpisode(forNovelId id: Int) -> (novel: PixivNovel, webData: PixivNovelWebResponse)? {
        switch id {
        case aliceEpisode1ID:
            return aliceInWonderlandJapanese()
        case aliceEpisode2ID:
            return aliceInWonderlandChapter2Japanese()
        default:
            return nil
        }
    }

    /// Resolves the ordered episode list for an ephemeral debug series by its negative series ID.
    static func ephemeralSeriesEpisodes(forSeriesId seriesId: Int) -> [PixivNovel]? {
        guard seriesId == aliceSeriesID else { return nil }
        return [
            aliceInWonderlandJapanese().novel,
            aliceInWonderlandChapter2Japanese().novel,
        ]
    }

    private static func makeAliceSampleAssets() -> (coverPath: String, avatarPath: String, author: PixivUser) {
        let coverPath = DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 12))
            ?? DemoAssetBundle.canonicalAssetPath(index: 12)
        let avatarPath = DemoAssetBundle.filePath(for: DemoAssetBundle.canonicalAssetPath(index: 33))
            ?? DemoAssetBundle.canonicalAssetPath(index: 33)
        let author = PixivUser(
            id: aliceEpisode1ID,
            name: "Lewis Carroll",
            account: "alice_debug_sample",
            profileImageUrls: PixivProfileImageUrls(medium: avatarPath),
            isFollowed: false
        )
        return (coverPath, avatarPath, author)
    }

    /// Returns Episode 1 of an original AI-drafted Japanese translation prepared directly from the
    /// 1865 public-domain English text of *Alice's Adventures in Wonderland* by Lewis Carroll
    /// (distinct literary plain-form rendering, independent of copyrighted published translations),
    /// formatted with Pixiv novel chapter & ruby tags for UI debugging.
    static func aliceInWonderlandJapanese() -> (novel: PixivNovel, webData: PixivNovelWebResponse) {
        let sampleID = aliceEpisode1ID
        let assets = makeAliceSampleAssets()
        let coverPath = assets.coverPath
        let author = assets.author

        let bodyText = """
        [chapter:第一章　白兎の巣穴をどこまでも]
        川岸の斜面に腰をおろし、姉のそばで手持ち無沙汰にしていたアリスは、そろそろ退屈の極みに達していた。二度ほど姉の手元の書物を横目でのぞいてみたものの、挿絵ひとつ、台詞ひとつ見当たらない。「絵も会話も載っていない本に、いったい何の取り柄があるの？」――アリスは胸の内でつぶやいた。

        陽射しの強い午後のこと、まぶたが重くなるほどぼんやりした頭を働かせながら、彼女は思案した。ヒナギクの冠を編む愉しみは、わざわざ腰を上げて花を摘みに行く面倒に見合うだろうか、と。ちょうどその折、淡紅色の瞳をした一羽の白兎が、目の前をすれすれに駆け抜けたのである。

        それ自体にさほど[[rb:奇妙 > きみょう]]なところはなかった。兎が早口に「まずい、まずいぞ！　間に合わなくなる！」と独りごちるのを耳にしても、その場のアリスは格別おかしいとは感じなかった（後から思い返せばもっと目を丸くしてもよさそうなものだが、当の瞬間にはひどく自然な出来事に思えたのだ）。ところが、その白兎がチョッキの内ポケットから[[rb:懐中時計 > かいちゅうどけい]]を抜き出して盤面を確かめ、一段と足を速めた瞬間、アリスは弾かれたように立ち上がった。チョッキを着込んだ兎も、そこから時計を取り出す兎も、生まれてこのかた見た覚えがないと遅まきながら気づいたのである。

        抑えきれない[[rb:探求心 > たんきゅうしん]]に背中を押され、アリスは草地を突っ切って後を追い、生け垣の根元にぽっかり口を開けた巣穴へ兎がすべり込む姿をぎりぎり見届けた。

        次の瞬間、帰り道の算段など頭をよぎりもせず、アリスもまた同じ穴へと身を躍らせていた。

        巣穴は初めのうち坑道のように水平に延びていたが、不意に足元が途絶え、垂直に切れ落ちていた。あまりに唐突だったため踏みとどまる間もなく、アリスは底なしの縦井戸めいた空間をまっすぐ落ち続けていく。

        井戸が途方もなく深いのか、それとも落下の速度が驚くほど緩やかなのか、宙を漂いながら周囲を観察し、行く末をあれこれ想像する余裕がたっぷりあった。まずは真下をのぞき込んで着地点を探ろうとしたが、闇ばかりで何ひとつ見分けがつかない。そこで視線を壁面へ移すと、そこには[[rb:食器棚 > しょっきだな]]や書棚がびっしりと造り付けられ、所々の留め釘には地図や額装された絵まで吊るされていた。

        通りざまに棚の一つから小瓶をつかみ取ってみると、ラベルには「柑橘マーマレード」と印字されていたが、当てが外れたことに中は空だった。真下に誰かいたら危ないと思い直して手放すのをこらえ、落ち続けながら別の棚の隙間へ器用に収め直した。

        「ふうん！」とアリスは心中でうなずいた。「これだけ長い落下を味わった後なら、階段から転げ落ちるくらい朝飯前ね！　家の人たちもきっと肝っ玉が据わっているって感心するわ。屋根の上から落ちたって、もう泣き言なんか言わないんだから」（もっとも、実際にそんな目に遭えば本当に声も出ないだろうが）。

        落ちても落ちても、底は見えてこない。この旅に終わりは来るのだろうか。「いま何マイルくらい下ったのかしら」とアリスは声に出してみた。「もうすぐ[[rb:地球 > ちきゅう]]のど真ん中に届くはずよ。たしか中心までは四千マイルほどだったかしら――」

        学校の授業で聞きかじった知識だったが、聴き手もいないのに披露する場としてはやや惜しいと思いつつ、おさらいのつもりで言葉を続けた。「ええ、距離はだいたいそんなものね。それにしても、今の緯度と経度はいくつなのかしら？」（アリスは緯度も経度も正確な意味をまるで知らなかったが、口にすると立派な響きがするので気に入っていた）。

        少し間を置いて、彼女はまたつぶやいた。「このまま地球を貫通してしまわないかしら！　逆立ちして暮らす人たちのところへひょっこり顔を出したら、さぞ奇妙な光景ね！　たしか『反対側の国』って呼ぶんだったわ――」

        そんな空想をめぐらせるうち、今夜じぶんが帰らないことに気づいて寂しがるであろう飼い猫ダイナの顔が浮かんだ。「ダイナ、今夜はきっと心細がるわね！　お茶の時間にミルク皿を忘れずに置いてもらえるといいけれど。ダイナ、お前も一緒に落ちてこられたらよかったのに！　空中にはネズミがいないけれど、コウモリなら捕まえられるかもしれないわ。姿もネズミそっくりだし。でも、猫ってコウモリを食べるのかしら？」

        このあたりでアリスは急激に眠気に包まれ、半ば夢うつつで「猫はコウモリを食べる？　猫はコウモリを食べる？」と呪文のように繰り返し、ときどき「コウモリは猫を食べる？」と語順を取り違えたりした。どちらの問いにも答えを持たないのだから、言い回しが入れ替わったところで大差なかったのである。

        いよいよまどろみの淵へ沈みかけ、ダイナと手を携えて歩きながら「ねえダイナ、本当のことを教えて、コウモリを食べたことはある？」と真顔で尋ねる夢を見はじめたその矢先――どさっ！　乾いた小枝と枯れ葉の塚の上へ降り立ち、長かった落下はあっけなく幕を閉じた。
        """

        let novel = PixivNovel(
            id: sampleID,
            title: aliceEpisode1Title,
            caption: "Lewis Carroll『Alice's Adventures in Wonderland』（1865年・パブリックドメイン原著）から独自に新規翻訳した第一章冒頭の日本語サンプルです。小説リーダーの組版・フォント・ページめくり・翻訳表示などの確認に利用できます。",
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: coverPath, medium: coverPath, large: coverPath),
            createDate: "1865-11-26T00:00:00+09:00",
            tags: [
                PixivTag(name: "不思議の国のアリス", translatedName: "爱丽丝梦游仙境"),
                PixivTag(name: "サンプル", translatedName: "示例文本"),
                PixivTag(name: "日本語", translatedName: "日文"),
            ],
            pageCount: 1,
            textLength: bodyText.count,
            user: author,
            series: PixivNovelSeriesRef(id: aliceSeriesID, title: aliceSeriesTitle),
            isBookmarked: false,
            totalBookmarks: 0,
            totalView: 0,
            visible: true,
            totalComments: 0,
            isMuted: false,
            isMypixivOnly: false,
            isXRestricted: false,
            novelAIType: 1
        )

        let seriesNavigation = PixivNovelSeriesNavigation(
            prevNovel: nil,
            nextNovel: PixivNovelNavLink(
                id: aliceEpisode2ID,
                viewable: true,
                contentOrder: "2",
                title: aliceEpisode2Title,
                coverUrl: coverPath
            )
        )

        let webData = PixivNovelWebResponse(
            id: String(sampleID),
            title: novel.title,
            seriesId: aliceSeriesID,
            seriesTitle: aliceSeriesTitle,
            seriesIsWatched: nil,
            userId: String(author.id),
            coverUrl: coverPath,
            tags: novel.tags.map(\.name),
            caption: novel.caption,
            cdate: novel.createDate,
            rating: PixivNovelRating(like: 0, bookmark: 0, view: 0),
            text: bodyText,
            seriesNavigation: seriesNavigation,
            images: [:],
            illusts: [:],
            aiType: 1,
            isOriginal: true
        )

        return (novel, webData)
    }

    /// Returns Episode 2 ("The Pool of Tears") of the original AI-drafted Japanese Alice sample
    /// translated directly from Lewis Carroll's 1865 public-domain English text,
    /// linked back to Episode 1 for testing seamless next/previous chapter transitions.
    static func aliceInWonderlandChapter2Japanese() -> (novel: PixivNovel, webData: PixivNovelWebResponse) {
        let sampleID = aliceEpisode2ID
        let assets = makeAliceSampleAssets()
        let coverPath = assets.coverPath
        let author = assets.author

        let bodyText = """
        [chapter:第二章　涙の水たまり]
        「どんどん[[rb:奇妙 > きみょう]]に、もっと奇妙になっていくわ！」とアリスは思わず声を上げた（驚きが度を越したせいで、まともな言葉遣いさえ頭から抜け落ちてしまったのだ）。「まるで世界一大きな[[rb:望遠鏡 > ぼうえんきょう]]みたいに背が伸びていく！　じゃあね、わたしの両足！」足元を見やると、ふたつの足はかすんで見えなくなりそうなほど遙か下方へ遠ざかっていた。「ああ、気の毒な小さな足たち、これからは誰が靴下と靴を履かせてあげられるの？　わたしの手はもう届きそうもないわ。せめて毎年のクリスマスに、新品の長靴を届けてあげなくちゃ。」

        「自分の足あてに宅配便で贈り物を出すなんて、ずいぶん滑稽な話ね！」とアリスはひとりごちた。「宛名書きまで珍妙になりそう――『アリスさまの右足殿、暖炉の前の敷物にて』――やだ、なんて馬鹿げたことを考えているのかしら！」ちょうどその瞬間、アリスの頭頂部が大広間の天井へごんと当たった。いまや身長は九フィートを優に超えていたのだ。

        アリスはすかさずガラス卓の上から小さな金の鍵をすくい上げ、庭園へ通じる小扉の前へ急いだ。しかし哀れなアリスにかなったのは、床へ横たわって片目だけで美しい庭をのぞくことだけだった。向こう側へ抜け出す望みは以前にも増して遠のいていた。その場に腰を落としたアリスは再び泣きはじめ、何ガロンもの[[rb:涙 > なみだ]]をこぼし続けた末に、ついには広間の半分ほどを占めるほど大きな水たまりをこしらえてしまった。

        ほどなくして、奥の方から小刻みな足音が聞こえてきた。急いで目元を拭って目を凝らすと、晴れ着めいた装いの白兎が戻ってくるではないか。片手には白い子ヤギ革の[[rb:手袋 > てぶくろ]]、もう片手には大ぶりの[[rb:扇子 > せんす]]を抱え、「おお、公爵夫人！　お待たせしてしまってはきっとお怒りになる！」と早口につぶやきながら駆けてくる。アリスがおずおずと「あの、もしよろしければ――」と声を掛けた途端、白兎はびくっと跳ね上がり、手袋も扇子も取り落としたまま薄闇の奥へと一目散に逃げ去ってしまった。
        """

        let novel = PixivNovel(
            id: sampleID,
            title: aliceEpisode2Title,
            caption: "Lewis Carroll『Alice's Adventures in Wonderland』（1865年・パブリックドメイン原著）第二章冒頭から独自に新規翻訳した日本語サンプルです。連載のシームレスな次話・前話遷移やスクロール連続閲覧の確認に利用できます。",
            restrict: 0,
            xRestrict: 0,
            isOriginal: true,
            imageUrls: PixivImageUrls(squareMedium: coverPath, medium: coverPath, large: coverPath),
            createDate: "1865-11-27T00:00:00+09:00",
            tags: [
                PixivTag(name: "不思議の国のアリス", translatedName: "爱丽丝梦游仙境"),
                PixivTag(name: "サンプル", translatedName: "示例文本"),
                PixivTag(name: "日本語", translatedName: "日文"),
            ],
            pageCount: 1,
            textLength: bodyText.count,
            user: author,
            series: PixivNovelSeriesRef(id: aliceSeriesID, title: aliceSeriesTitle),
            isBookmarked: false,
            totalBookmarks: 0,
            totalView: 0,
            visible: true,
            totalComments: 0,
            isMuted: false,
            isMypixivOnly: false,
            isXRestricted: false,
            novelAIType: 1
        )

        let seriesNavigation = PixivNovelSeriesNavigation(
            prevNovel: PixivNovelNavLink(
                id: aliceEpisode1ID,
                viewable: true,
                contentOrder: "1",
                title: aliceEpisode1Title,
                coverUrl: coverPath
            ),
            nextNovel: nil
        )

        let webData = PixivNovelWebResponse(
            id: String(sampleID),
            title: novel.title,
            seriesId: aliceSeriesID,
            seriesTitle: aliceSeriesTitle,
            seriesIsWatched: nil,
            userId: String(author.id),
            coverUrl: coverPath,
            tags: novel.tags.map(\.name),
            caption: novel.caption,
            cdate: novel.createDate,
            rating: PixivNovelRating(like: 0, bookmark: 0, view: 0),
            text: bodyText,
            seriesNavigation: seriesNavigation,
            images: [:],
            illusts: [:],
            aiType: 1,
            isOriginal: true
        )

        return (novel, webData)
    }
}
