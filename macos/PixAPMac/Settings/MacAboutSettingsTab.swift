import AppKit
import PixAPCore
import SwiftUI

// MARK: - About, Update Check, Changelog & Hidden Debug Menu Tab

struct MacAboutSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState

    @State private var isCheckingUpdate = false
    @State private var latestUpdateInfo: ReleaseUpdateInfo?
    @State private var updateStatusText: String?
    @State private var updateCheckFailed = false

    @State private var showChangelogSheet = false
    @State private var showLicensesSheet = false
    @State private var showSimulatedUpdateSheet = false
    @State private var simulatedUpdateInfo: ReleaseUpdateInfo?

    // 10-click hidden debug menu state
    @State private var secretTapCount = 0
    @State private var lastSecretTapAt: Date = .distantPast
    @State private var showDebugMenuSheet = false

    private var settings: AppSettingsStore { appState.runtime.settings }
    private var language: AppLanguage { settings.language }

    private var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "3.0.0"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        let _ = appState.settingsRevision

        Form {
            brandHeaderSection
            updateAndProjectSection
            complianceAndCreditsSection
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showChangelogSheet) {
            MacReleaseChangelogSheet(
                language: language,
                currentVersion: shortVersion,
                isDemoMode: appState.isDemoMode,
                allowAnonymousEndpoint: settings.anonymousUsageCountingEnabled,
                cachedInfo: latestUpdateInfo
            )
        }
        .sheet(isPresented: $showLicensesSheet) {
            MacOpenSourceLicensesSheet(language: language) { msg in
                appState.showToast(msg)
            }
        }
        .sheet(isPresented: $showDebugMenuSheet) {
            MacAboutDebugMenuSheet(
                language: language,
                currentVersion: shortVersion,
                latestInfo: latestUpdateInfo,
                onSimulateUpdate: { info in
                    simulatedUpdateInfo = info
                    showDebugMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showSimulatedUpdateSheet = true
                    }
                }
            )
        }
        .sheet(isPresented: $showSimulatedUpdateSheet) {
            if let info = simulatedUpdateInfo {
                MacUpdateDetailsSheet(
                    info: info,
                    language: language,
                    currentVersion: shortVersion
                )
            }
        }
    }

    // MARK: - Brand Header

    private var brandHeaderSection: some View {
        Section {
            HStack(spacing: 16) {
                appIconImage
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 68, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                    .onTapGesture { handleSecretDebugTap() }

                VStack(alignment: .leading, spacing: 5) {
                    Text("PixAP")
                        .font(.title2.weight(.bold))

                    HStack(spacing: 8) {
                        Text("v\(shortVersion) (\(buildNumber))")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .onTapGesture { handleSecretDebugTap() }

                        Text("·")
                            .foregroundStyle(.quaternary)

                        Text("\(t("about_maintainer", "维护者")) Duke486")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    Text(t("about_tagline", "专为 Apple 设计的 Pixiv 体验"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(.vertical, 6)
        }
    }

    private var appIconImage: Image {
        if let icon = NSApp.applicationIconImage {
            return Image(nsImage: icon)
        }
        return Image(systemName: "sparkles.rectangle.stack")
    }

    // MARK: - Update & Project Links

    private var updateAndProjectSection: some View {
        Section(t("about_project_section", "更新与项目")) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("check_for_updates", "检查更新"))
                    if let status = updateStatusText {
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(updateCheckFailed ? Color.orange : Color.secondary)
                    }
                }

                Spacer()

                if let info = latestUpdateInfo, info.hasUpdate {
                    Button(t("download_update", "下载更新")) {
                        openUpdateDownload(info)
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    checkForUpdates()
                } label: {
                    HStack(spacing: 5) {
                        if isCheckingUpdate { ProgressView().controlSize(.mini) }
                        Text(t("check_now", "立即检查"))
                    }
                }
                .controlSize(.small)
                .disabled(isCheckingUpdate)
            }

            Button {
                showChangelogSheet = true
            } label: {
                HStack {
                    Label(t("about_release_notes", "更新日志"), systemImage: "list.bullet.rectangle")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                openExternal("https://github.com/Duke486/PixAP")
            } label: {
                HStack {
                    Label("GitHub · Duke486/PixAP", systemImage: "chevron.left.forwardslash.chevron.right")
                    Spacer()
                    MacExternalLinkGlyph()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                openExternal("https://github.com/Duke486/PixAP/releases")
            } label: {
                HStack {
                    Label(t("mac_about_download_ios", "下载 iOS / iPadOS 版"), systemImage: "ipad.and.iphone")
                    Spacer()
                    MacExternalLinkGlyph()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                showLicensesSheet = true
            } label: {
                HStack {
                    Label(t("about_open_source_licenses", "开放源代码许可"), systemImage: "doc.text")
                    Spacer()
                    Text("GNU GPL v3")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Compliance & Disclaimer

    private var complianceAndCreditsSection: some View {
        Section(t("about_compliance_section", "合规与免责声明")) {
            Text(
                t(
                    "about_compliance_disclaimer",
                    "PixAP 为第三方开源客户端（GNU GPL v3），与 pixiv Inc. 无官方关联。所有业务数据均仅通过用户自有账号授权访问官方接口，不绕过官方年龄与分级开关，请遵守当地法律法规与平台服务条款。"
                )
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Text(
                t(
                    "about_acknowledgments_footer",
                    "本项目源自 PixEz Flutter（Perol_Notsfsssf），由 Duke486 使用原生 Swift 重构维护。对 Pixiv-SwiftUI 与 Hanairo 的致谢仅限于产品思路与体验启发，未复制其源码。"
                )
            )
            .font(.caption)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Actions

    private func handleSecretDebugTap() {
        // 用户决策：连续点击 10 次触发隐藏调试菜单，弹出后 1 秒内防误关。
        guard !showDebugMenuSheet else { return }
        let now = Date()
        if now.timeIntervalSince(lastSecretTapAt) > 2.5 {
            secretTapCount = 0
        }
        lastSecretTapAt = now
        secretTapCount += 1
        if secretTapCount >= 10 {
            secretTapCount = 0
            showDebugMenuSheet = true
        }
    }

    private func checkForUpdates() {
        guard !isCheckingUpdate else { return }
        isCheckingUpdate = true
        updateCheckFailed = false
        updateStatusText = t("checking_for_updates", "正在检查更新…")

        let current = shortVersion
        let allowAnon = settings.anonymousUsageCountingEnabled
        let (pendingPeriods, bucket) = UpdateClient.pendingAnonymousPeriods(
            lastDay: settings.lastAnonymousCountDay,
            lastWeek: settings.lastAnonymousCountWeek,
            lastMonth: settings.lastAnonymousCountMonth
        )

        Task {
            defer { isCheckingUpdate = false }
            do {
                let outcome = try await UpdateClient.checkWithOutcome(
                    currentVersion: current,
                    allowAnonymousCounting: allowAnon,
                    pendingPeriod: allowAnon ? pendingPeriods : [],
                    platform: .macos
                )
                if outcome.countedViaAnonymousEndpoint && allowAnon {
                    settings.recordAnonymousCountBucket(bucket)
                }
                settings.lastUpdateCheckAt = Date()
                latestUpdateInfo = outcome.info
                MacUpdateManager.shared.updateCachedRelease(outcome.info)
                if outcome.info.hasUpdate {
                    updateStatusText = String(format: t("update_available_format", "发现新版本 %@"), outcome.info.tagName)
                } else {
                    updateStatusText = "\(t("version_up_to_date", "已是最新版本"))（\(outcome.info.tagName)）"
                }
            } catch {
                updateCheckFailed = true
                updateStatusText = "\(t("update_check_failed", "检查更新失败"))：\(error.localizedDescription)"
            }
        }
    }

    private func openUpdateDownload(_ info: ReleaseUpdateInfo) {
        let target = info.macDownloadURL ?? info.htmlURL
        openExternal(target)
    }

    private func openExternal(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
