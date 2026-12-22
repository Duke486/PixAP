import AppKit
import PixAPCore
import SwiftUI

// MARK: - 5-Language Recent 5 Releases Changelog Sheet

struct MacReleaseChangelogSheet: View {
    let language: AppLanguage
    let currentVersion: String
    let isDemoMode: Bool
    let allowAnonymousEndpoint: Bool
    let cachedInfo: ReleaseUpdateInfo?

    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ReleaseHistoryEntry] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("about_release_notes", "更新日志"))
                    .font(.headline)
                Spacer()
                Button(t("done", "完成")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(t("loading", "正在加载最近 5 个版本…"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, entries.isEmpty {
                ContentUnavailableView(
                    t("update_check_failed", "加载失败"),
                    systemImage: "exclamationmark.triangle",
                    description: Text(errorMessage)
                )
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(entries) { entry in
                            releaseCard(entry)
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(width: 560, height: 520)
        .task {
            await loadEntries()
        }
    }

    private func releaseCard(_ entry: ReleaseHistoryEntry) -> some View {
        let isCurrent = entry.version == currentVersion
        let notes = entry.resolvedReleaseNotes(for: language, platform: .macos)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(entry.tagName)
                    .font(.headline.monospacedDigit())

                if isCurrent {
                    Text(t("current_version_badge", "当前版本"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }

                Spacer()

                if let date = entry.publishedAt {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(notes.isEmpty ? t("release_notes_empty", "暂无更新说明") : notes)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func loadEntries() async {
        if isDemoMode {
            entries = ReleaseNotesLocalizer.simulatedRecentReleases(latestVersion: currentVersion, count: 5)
            isLoading = false
            return
        }
        if let cached = cachedInfo, !cached.recentReleases.isEmpty {
            entries = Array(cached.recentReleases.prefix(5))
            isLoading = false
            return
        }
        do {
            let fetched = try await ReleaseNotesLocalizer.fetchRecentReleases(
                allowAnonymousEndpoint: allowAnonymousEndpoint,
                limit: 5,
                platform: .macos
            )
            entries = Array(fetched.prefix(5))
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - Open Source Licenses Sheet

struct MacOpenSourceLicensesSheet: View {
    let language: AppLanguage
    let onToast: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID = "pixap"

    private struct LicenseItem: Identifiable {
        let id: String
        let name: String
        let badge: String
        let url: String
        let text: () -> String
    }

    private var items: [LicenseItem] {
        [
            .init(id: "pixap", name: "PixAP", badge: "GNU GPL v3.0", url: "https://github.com/Duke486/PixAP/blob/main/LICENSE", text: { OpenSourceLicenseCatalog.gplV3FullText() }),
            .init(id: "pixez", name: "PixEz Flutter", badge: "GNU GPL v3.0", url: "https://github.com/Notsfsssf/pixez-flutter/blob/master/LICENSE", text: { OpenSourceLicenseCatalog.gplV3FullText() }),
            .init(id: "font", name: "Resource Han Rounded", badge: "SIL OFL 1.1", url: "https://github.com/CyanoHao/Resource-Han-Rounded", text: { OpenSourceLicenseCatalog.resourceHanRoundedOFL11Text }),
            .init(id: "sqlite", name: "SQLite 3", badge: "Public Domain", url: "https://www.sqlite.org/copyright.html", text: { OpenSourceLicenseCatalog.sqlitePublicDomainNotice }),
            .init(id: "zlib", name: "zlib", badge: "zlib License", url: "https://zlib.net/zlib_license.html", text: { OpenSourceLicenseCatalog.zlibLicenseText }),
        ]
    }

    private var selectedItem: LicenseItem {
        items.first(where: { $0.id == selectedID }) ?? items[0]
    }

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("about_open_source_licenses", "开放源代码许可"))
                    .font(.headline)
                Spacer()
                Button(t("done", "完成")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            HSplitView {
                List(items, selection: $selectedID) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).font(.callout.weight(.medium))
                        Text(item.badge).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(item.id)
                }
                .frame(minWidth: 170, maxWidth: 200)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(selectedItem.name).font(.headline)
                        Text(selectedItem.badge).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(t("copy", "复制")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(selectedItem.text(), forType: .string)
                            onToast(t("copied_to_clipboard", "已复制到剪贴板"))
                        }
                        .controlSize(.small)
                        Button(t("about_licenses_view_online", "在线查看")) {
                            if let url = URL(string: selectedItem.url) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .controlSize(.small)
                    }

                    ScrollView {
                        Text(selectedItem.text())
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 640, height: 480)
    }
}

// MARK: - 10-Click Hidden Debug Menu Sheet

struct MacAboutDebugMenuSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.dismiss) private var dismiss

    let language: AppLanguage
    let currentVersion: String
    let latestInfo: ReleaseUpdateInfo?
    let onSimulateUpdate: (ReleaseUpdateInfo) -> Void

    @State private var isDismissGuardActive = true
    @State private var isTestingAnonymousPing = false

    private var settings: AppSettingsStore { appState.runtime.settings }

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("debug_menu_title", "调试菜单"))
                    .font(.headline)
                Spacer()
                Button(t("done", "完成")) { dismiss() }
                    .disabled(isDismissGuardActive)
            }
            .padding(16)

            Divider()

            Form {
                Section(t("debug_menu_section_ui", "模式与引导")) {
                    Toggle(
                        t("demo_mode_title", "演示模式"),
                        isOn: Binding(
                            get: { appState.isDemoMode },
                            set: { appState.toggleDemoMode($0) }
                        )
                    )

                    Button(t("debug_launch_oobe", "立即打开 OOBE 引导")) {
                        dismiss()
                        appState.openOOBE()
                    }

                    Toggle(
                        t("debug_mock_browsing_stats", "暂时替换为模拟统计数据"),
                        isOn: Binding(
                            get: { settings.debugMockBrowsingStatsEnabled },
                            set: { settings.debugMockBrowsingStatsEnabled = $0 }
                        )
                    )
                }

                Section(t("debug_menu_section_update", "更新与诊断")) {
                    Toggle(
                        t("debug_simulate_sidebar_update", "假装有新版本（侧边栏更新提示）"),
                        isOn: Binding(
                            get: { MacUpdateManager.shared.debugSimulateUpdate },
                            set: { MacUpdateManager.shared.setDebugSimulateUpdate($0) }
                        )
                    )

                    Button(t("debug_simulate_update", "模拟新版本更新弹窗")) {
                        onSimulateUpdate(buildSimulatedUpdateInfo())
                    }

                    Button {
                        runAnonymousDebugPing()
                    } label: {
                        HStack(spacing: 6) {
                            Text(t("debug_test_anonymous_user_count", "测试匿名用户 +1 计数"))
                            if isTestingAnonymousPing { ProgressView().controlSize(.mini) }
                        }
                    }
                    .disabled(isTestingAnonymousPing)

                    Button(t("debug_pretend_unknown_ds_vision_once", "下次强制实测 DS 图片支持")) {
                        TranslationSettingsStore.shared.armDebugPretendUnknownDSVisionOnce()
                        appState.showToast(t("debug_pretend_unknown_ds_vision_once_done", "已生效"))
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 440, height: 390)
        // 用户决策：十连击打开调试菜单后 1 秒内禁止误关。
        .interactiveDismissDisabled(isDismissGuardActive)
        .task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            isDismissGuardActive = false
        }
    }

    private func buildSimulatedUpdateInfo() -> ReleaseUpdateInfo {
        if let latestInfo {
            return latestInfo.asSimulatedUpdate()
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
            publishedAt: first.publishedAt,
            hasUpdate: true,
            resolvedPlatform: .macos
        )
    }

    private func runAnonymousDebugPing() {
        guard !isTestingAnonymousPing else { return }
        isTestingAnonymousPing = true
        let version = currentVersion
        Task {
            defer { isTestingAnonymousPing = false }
            do {
                let info = try await UpdateClient.checkAnonymousDebugPing(currentVersion: version, platform: .macos)
                appState.showToast("Debug Ping OK (\(info.tagName))")
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }
}

struct MacUpdateDetailsSheet: View {
    let info: ReleaseUpdateInfo
    let language: AppLanguage
    let currentVersion: String
    var onIgnore: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private func t(_ key: String, _ fallback: String) -> String {
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    private var displayedReleases: [ReleaseHistoryEntry] {
        if !info.recentReleases.isEmpty {
            return Array(info.recentReleases.prefix(5))
        }
        return [
            ReleaseHistoryEntry(
                tagName: info.tagName,
                version: info.version,
                htmlURL: info.htmlURL,
                releaseNotes: info.releaseNotes,
                localizedReleaseNotes: info.localizedReleaseNotes,
                publishedAt: info.publishedAt
            )
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("update_available_title", "发现新版本"))
                        .font(.headline)
                    Text("v\(currentVersion) → \(info.tagName)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("done", "关闭")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            // 用户决策：更新弹窗展示近 5 版历史并为当前安装版本标记「当前版本」。
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(displayedReleases) { entry in
                        updateReleaseCard(entry)
                    }
                }
                .padding(16)
            }

            Divider()

            HStack {
                if let onIgnore {
                    Button(t("ignore_this_version", "忽略此版本")) {
                        onIgnore()
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button(t("download_update", "前往下载")) {
                    let target = info.macDownloadURL ?? info.htmlURL
                    dismiss()
                    if let url = URL(string: target) {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 560, height: 520)
    }

    private func updateReleaseCard(_ entry: ReleaseHistoryEntry) -> some View {
        let isCurrent = entry.version == currentVersion
        let notes = entry.resolvedReleaseNotes(for: language, platform: .macos)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(entry.tagName)
                    .font(.headline.monospacedDigit())

                if isCurrent {
                    Text(t("current_version_badge", "当前版本"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                }

                Spacer()

                if let date = entry.publishedAt {
                    Text(date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(notes.isEmpty ? t("release_notes_empty", "暂无更新说明") : notes)
                .font(.callout)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
