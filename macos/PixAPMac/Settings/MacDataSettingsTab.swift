import AppKit
import LocalAuthentication
import PixAPCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - App Data, Backup & Cache Management Tab

struct MacDataSettingsTab: View {
    @EnvironmentObject private var appState: MacAppState

    @State private var localRevision = 0
    @State private var isTransferringBackup = false
    @State private var isAuthenticatingExport = false
    @State private var showFullExportOptions = false
    @State private var includeBrowsingHistory = true
    @State private var includeBrowsingStats = true

    @State private var imageCacheBytes: Int64 = 0
    @State private var ugoiraCacheBytes: Int64 = 0
    @State private var translationCacheBytes: Int64 = 0
    @State private var translationEntryCount: Int = 0
    @State private var webTempCacheBytes: Int64 = 0
    @State private var isClearingCache = false

    private var runtime: PixAPRuntime { appState.runtime }
    private var settings: AppSettingsStore { runtime.settings }
    private var language: AppLanguage { settings.language }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private func bump() {
        localRevision &+= 1
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    private static func cacheLimitLabel(_ mb: Int) -> String {
        (mb >= 1024 && mb % 1024 == 0) ? "\(mb / 1024) GB" : "\(mb) MB"
    }

    private static func resolvedCacheLimitPreset(_ rawMB: Int) -> Int {
        let presets = AppSettingsStore.imageCacheLimitPresetsMB
        if presets.contains(rawMB) { return rawMB }
        return presets.min(by: { abs($0 - rawMB) < abs($1 - rawMB) }) ?? AppSettingsStore.defaultImageCacheLimitMB
    }

    var body: some View {
        let _ = appState.settingsRevision
        let _ = localRevision

        Form {
            fullBackupSection
            standaloneDataSection
            cacheManagementSection
        }
        .formStyle(.grouped)
        .task {
            await refreshAllCacheSizes()
        }
        .sheet(isPresented: $showFullExportOptions) {
            fullExportOptionsSheet
        }
    }

    // MARK: - Full Backup Section

    private var fullBackupSection: some View {
        // 用户决策：完整设置备份与 iOS 端 100% 互通，导出时可勾选插画历史、小说历史与统计数据，并以红色小字提示文件未加密。
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    Button(t("import_title", "导入")) {
                        importFullBackup()
                    }
                    .controlSize(.small)
                    .disabled(isTransferringBackup)

                    Button(t("export", "导出")) {
                        showFullExportOptions = true
                    }
                    .controlSize(.small)
                    .disabled(isTransferringBackup || isAuthenticatingExport)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("full_settings_backup", "完整设置与数据备份"))
                    Text(t("full_settings_backup_detail", "偏好、收藏标签、屏蔽规则、搜索与浏览记录"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(t("settings_and_data_backup", "设置与数据备份"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("backup_multi_format_hint", "支持与 iOS / iPadOS 版 PixAP 完整备份及单项记录互通导入"))
                Text(t("backup_export_keep_safe_warning", "导出的备份文件未加密，请妥善保管。"))
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Standalone Data Backup Section

    private var standaloneDataSection: some View {
        let rt = runtime
        return Section(t("records_and_stats_backup", "独立数据备份")) {
            // 用户决策：应用数据支持独立收藏数据导入导出，导入发生冲突时联网获取的实时数据始终覆盖导入记录。
            LabeledContent {
                HStack(spacing: 8) {
                    Button(t("import_title", "导入")) {
                        importStandaloneBookmarkIndex()
                    }
                    .controlSize(.small)
                    .disabled(isTransferringBackup)

                    Button(t("export", "导出")) {
                        exportStandaloneBookmarkIndex()
                    }
                    .controlSize(.small)
                    .disabled(isTransferringBackup)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("bookmark_index_data", "收藏数据"))
                    Text(t("bookmark_index_conflict_note", "导入冲突时以联网实时数据为准"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // 用户决策：将插画浏览历史与小说浏览历史合并为统一的「历史记录」导出/导入，100% 向下兼容旧版独立 JSON 与完整备份，并保持隐私屏锁前置鉴权。
            standaloneBackupRow(
                title: t("browsing_history_data", "历史记录"),
                defaultFileName: "pixap_browsing_history.json",
                requiresPrivacyUnlockOnExport: true,
                exportAction: {
                    try BrowsingHistoryBackupCodec.exportCombinedJSON(
                        illustStore: rt.historyStore,
                        novelStore: rt.novelHistoryStore
                    )
                },
                importAction: { data in
                    _ = try BrowsingHistoryBackupCodec.importHistoryJSON(
                        data,
                        illustStore: rt.historyStore,
                        novelStore: rt.novelHistoryStore
                    )
                }
            )

            standaloneBackupRow(
                title: t("browsing_stats_data", "统计数据"),
                defaultFileName: "browsing_stats.json",
                requiresPrivacyUnlockOnExport: true,
                exportAction: { try rt.browsingStatsStore.exportJSON() },
                importAction: { data in
                    try rt.browsingStatsStore.importJSON(data)
                    NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
                }
            )
        }
    }

    private func standaloneBackupRow(
        title: String,
        defaultFileName: String,
        requiresPrivacyUnlockOnExport: Bool = false,
        exportAction: @escaping @Sendable () throws -> Data,
        importAction: @escaping @Sendable (Data) throws -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Button(t("import_title", "导入")) {
                    pickJSONFileAndRun { data in
                        try await Task.detached(priority: .userInitiated) {
                            try importAction(data)
                        }.value
                        appState.showToast(t("import_success", language.pick(en: "Import Succeeded", zhCN: "导入成功", zhTW: "匯入成功", ja: "インポート完了", ko: "가져오기 완료")))
                        appState.settingsRevision &+= 1
                        appState.refreshRevision &+= 1
                        bump()
                    }
                }
                .controlSize(.small)
                .disabled(isTransferringBackup)

                Button(t("export", "导出")) {
                    if requiresPrivacyUnlockOnExport {
                        authenticateForProtectedExportIfNeeded(
                            reason: t("history_stats_lock_export_reason", "验证身份以导出受保护的历史或统计数据")
                        ) {
                            exportJSONData(defaultFileName: defaultFileName, producer: exportAction)
                        }
                    } else {
                        exportJSONData(defaultFileName: defaultFileName, producer: exportAction)
                    }
                }
                .controlSize(.small)
                .disabled(isTransferringBackup || isAuthenticatingExport)
            }
        }
    }

    // MARK: - Granular Cache Management

    private var cacheManagementSection: some View {
        Section(t("cache_management_section", "缓存管理")) {
            // 用户决策：图片磁盘缓存上限按 256 MB / 512 MB / 1 GB / 2 GB 档位配置，调整后立即修剪。
            Picker(
                t("image_cache_limit_title", "图片缓存上限"),
                selection: Binding(
                    get: { Self.resolvedCacheLimitPreset(settings.imageCacheLimitMB) },
                    set: { newMB in
                        settings.imageCacheLimitMB = newMB
                        bump()
                        let rt = runtime
                        Task {
                            await rt.imagePipeline.trimDiskCacheIfNeeded()
                            await refreshAllCacheSizes()
                        }
                    }
                )
            ) {
                ForEach(AppSettingsStore.imageCacheLimitPresetsMB, id: \.self) { mb in
                    Text(Self.cacheLimitLabel(mb)).tag(mb)
                }
            }

            cacheItemRow(
                title: t("mac_cache_images", "图片缓存"),
                detail: Self.formatBytes(imageCacheBytes),
                action: {
                    await runtime.imagePipeline.clearCache()
                }
            )

            cacheItemRow(
                title: t("mac_cache_ugoira", "动图缓存"),
                detail: Self.formatBytes(ugoiraCacheBytes),
                action: {
                    await runtime.ugoira.clearAllCache()
                }
            )

            cacheItemRow(
                title: t("translation_local_cache", "翻译缓存"),
                detail: "\(Self.formatBytes(translationCacheBytes)) · \(String(format: t("translation_cache_count_format", "%d 条"), translationEntryCount))",
                action: {
                    await TranslationService.shared.clearCache()
                }
            )

            cacheItemRow(
                title: t("mac_cache_web_temp", "网页与临时缓存"),
                detail: Self.formatBytes(webTempCacheBytes),
                action: {
                    await clearWebAndTempCache()
                }
            )

            HStack {
                Spacer()
                Button(role: .destructive) {
                    clearAllCaches()
                } label: {
                    Label(t("clear_all_cache", "清空全部缓存"), systemImage: "trash")
                }
                .disabled(isClearingCache)
            }
        }
    }

    private func cacheItemRow(
        title: String,
        detail: String,
        action: @escaping () async -> Void
    ) -> some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Text(detail)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Button(t("clear", "清理")) {
                    guard !isClearingCache else { return }
                    isClearingCache = true
                    Task {
                        defer { isClearingCache = false }
                        await action()
                        await refreshAllCacheSizes()
                        appState.showToast("\(t("cache_cleared", language.pick(en: "Cleared", zhCN: "已清理", zhTW: "已清理", ja: "削除済み", ko: "정리됨"))) \(title)")
                    }
                }
                .controlSize(.small)
                .disabled(isClearingCache)
            }
        }
    }

    // MARK: - Full Backup Export Sheet

    private var fullExportOptionsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("backup_export_sheet_title", "选择导出内容"))
                .font(.headline)

            Text(t("full_settings_backup_detail", "默认包含全部偏好设置、收藏标签索引、屏蔽规则与搜索历史。"))
                .font(.callout)
                .foregroundStyle(.secondary)

            Toggle(t("browsing_history_data", "历史记录"), isOn: $includeBrowsingHistory)
            Toggle(t("browsing_stats_data", "统计数据"), isOn: $includeBrowsingStats)

            Text(t("backup_export_keep_safe_warning", "导出的备份文件未加密，请妥善保管。"))
                .font(.caption)
                .foregroundStyle(.red)

            HStack {
                Spacer()
                Button(t("cancel", "取消")) {
                    showFullExportOptions = false
                }
                .keyboardShortcut(.cancelAction)

                Button(t("export", "导出")) {
                    let options = AppSettingsStore.FullBackupExportOptions(
                        includeIllustHistory: includeBrowsingHistory,
                        includeNovelHistory: includeBrowsingHistory,
                        includeBrowsingStats: includeBrowsingStats
                    )
                    showFullExportOptions = false
                    exportFullBackup(options: options)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }

    // MARK: - Backup File Operations (`NSSavePanel` / `NSOpenPanel`)

    private func authenticateForProtectedExportIfNeeded(
        reason: String,
        onAuthorized: @escaping @MainActor () -> Void
    ) {
        guard !isAuthenticatingExport else { return }
        // DemoMode or lock disabled: no authentication required.
        guard !settings.isDemoMode, settings.historyStatsLockEnabled else {
            onAuthorized()
            return
        }
        // Fail closed when history/stats lock is enabled but system authentication is unavailable.
        let context = LAContext()
        var authError: NSError?
        guard MacAppLockManager.canEvaluateDeviceOwnerAuth(),
              context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            appState.showToast(
                t("app_lock_unavailable", "请先在系统设置中启用设备密码或触控 ID"),
                isError: true
            )
            return
        }
        isAuthenticatingExport = true
        Task { @MainActor in
            defer { isAuthenticatingExport = false }
            if let ok = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason), ok {
                onAuthorized()
            }
        }
    }

    private func exportFullBackup(options: AppSettingsStore.FullBackupExportOptions) {
        let performExport: @MainActor () -> Void = {
            let iso = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let rt = runtime
            exportJSONData(defaultFileName: "pixap_full_backup_\(iso).json") {
                var payload = try rt.settings.exportFullBackupJSON(
                    muteStore: rt.muteStore,
                    tagHistoryStore: rt.tagHistoryStore,
                    illustHistoryStore: rt.historyStore,
                    novelHistoryStore: rt.novelHistoryStore,
                    browsingStatsStore: rt.browsingStatsStore,
                    bookmarkTagIndexStore: rt.bookmarkTagIndexStore,
                    subscriptionListStore: rt.subscriptionListStore,
                    options: options
                )
                if options.includeNovelHistory {
                    payload = NovelSeriesResumeStore.shared.attachToFullBackupJSON(
                        payload,
                        scope: rt.auth.activeScopeSnapshot
                    )
                }
                payload = TranslationSettingsStore.attachToFullBackupJSON(
                    payload,
                    defaults: rt.settings.defaults,
                    demoMode: rt.settings.isDemoMode
                )
                return payload
            }
        }

        if options.includeIllustHistory || options.includeNovelHistory || options.includeBrowsingStats {
            authenticateForProtectedExportIfNeeded(
                reason: t("history_stats_lock_export_reason", "验证身份以导出受保护的历史或统计数据"),
                onAuthorized: performExport
            )
        } else {
            performExport()
        }
    }

    private func importFullBackup() {
        let rt = runtime
        pickJSONFileAndRun { data in
            let scope = rt.auth.activeScopeSnapshot
            let summary = try await Task.detached(priority: .userInitiated) {
                let res = try rt.settings.importFullBackupJSON(
                    data,
                    muteStore: rt.muteStore,
                    tagHistoryStore: rt.tagHistoryStore,
                    illustHistoryStore: rt.historyStore,
                    novelHistoryStore: rt.novelHistoryStore,
                    browsingStatsStore: rt.browsingStatsStore,
                    bookmarkTagIndexStore: rt.bookmarkTagIndexStore,
                    subscriptionListStore: rt.subscriptionListStore
                )
                _ = NovelSeriesResumeStore.shared.mergeFromBackupJSONIfPresent(data, scope: scope)
                if res.importedSettings {
                    _ = TranslationSettingsStore.restoreFromBackupJSONIfPresent(
                        data,
                        defaults: rt.settings.defaults,
                        demoMode: rt.settings.isDemoMode
                    )
                }
                return res
            }.value

            if summary.importedSettings {
                TranslationSettingsStore.shared.syncExternalDefaultsIfNeeded()
                Task.detached(priority: .utility) {
                    await rt.network.closeSessions()
                }
            }
            appState.showToast(t("full_settings_backup_imported", "已导入完整设置与数据备份"))
            appState.settingsRevision &+= 1
            appState.refreshRevision &+= 1
            NotificationCenter.default.post(name: Notification.Name("pixap.bookmarkTagIndexDidChange"), object: nil)
            bump()
        }
    }

    private func exportStandaloneBookmarkIndex() {
        let store = runtime.bookmarkTagIndexStore
        exportJSONData(defaultFileName: "bookmark_index.json") {
            try store.exportJSON()
        }
    }

    private func importStandaloneBookmarkIndex() {
        let store = runtime.bookmarkTagIndexStore
        pickJSONFileAndRun { data in
            try await Task.detached(priority: .userInitiated) {
                try store.importJSON(data)
            }.value
            appState.showToast(t("bookmark_index_imported", "已导入收藏数据"))
            appState.settingsRevision &+= 1
            appState.refreshRevision &+= 1
            NotificationCenter.default.post(name: Notification.Name("pixap.bookmarkTagIndexDidChange"), object: nil)
            bump()
        }
    }

    private func exportJSONData(
        defaultFileName: String,
        producer: @escaping @Sendable () throws -> Data
    ) {
        guard !isTransferringBackup else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = defaultFileName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isTransferringBackup = true
        Task {
            defer { isTransferringBackup = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try producer()
                }.value
                try data.write(to: url, options: [.atomic])
                appState.showToast(t("export_success", "导出成功"))
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func pickJSONFileAndRun(_ handler: @escaping (Data) async throws -> Void) {
        guard !isTransferringBackup else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isTransferringBackup = true
        Task {
            defer { isTransferringBackup = false }
            do {
                let data = try Data(contentsOf: url)
                try await handler(data)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    // MARK: - Cache Size & Clearing Helpers

    private func refreshAllCacheSizes() async {
        let locations = runtime.locations
        let isDemo = runtime.isDemoMode
        let demoFallbackBytes = Int64(settings.demoCacheMB) * 1024 * 1024
        let cachesRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let translationDBURL = cachesRoot.appendingPathComponent("pixap_translation.sqlite3")
        let dioTempDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true)
        let urlCacheDisk = Int64(URLCache.shared.currentDiskUsage)

        let sizes = await Task.detached(priority: .utility) { () -> (Int64, Int64, Int64, Int64) in
            let imgRaw: Int64
            if isDemo {
                let measured = Self.directorySize(locations.demoGalleryCacheDirectory) + Self.directorySize(locations.imageCacheDirectory)
                imgRaw = measured > 0 ? measured : demoFallbackBytes
            } else {
                imgRaw = Self.directorySize(locations.imageCacheDirectory)
            }
            let ugoiraBytes = Self.directorySize(locations.ugoiraCacheDirectory)
            let trBytes = Self.fileAndSidecarsSize(translationDBURL)
            let webBytes = urlCacheDisk + Self.directorySize(dioTempDir)
            return (imgRaw, ugoiraBytes, trBytes, webBytes)
        }.value

        imageCacheBytes = sizes.0
        ugoiraCacheBytes = sizes.1
        translationCacheBytes = sizes.2
        webTempCacheBytes = sizes.3
        translationEntryCount = await TranslationService.shared.cacheEntryCount()
    }

    private func clearWebAndTempCache() async {
        URLCache.shared.removeAllCachedResponses()
        let dioDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("dioCache", isDirectory: true)
        await Task.detached(priority: .utility) {
            if FileManager.default.fileExists(atPath: dioDir.path) {
                try? FileManager.default.removeItem(at: dioDir)
            }
        }.value
    }

    private func clearAllCaches() {
        guard !isClearingCache else { return }
        isClearingCache = true
        let rt = runtime
        Task {
            defer { isClearingCache = false }
            // Clear `imagePipeline` FIRST so any active disk prune stops before `UgoiraEngine` rotates its directory.
            await rt.imagePipeline.clearCache()
            await rt.ugoira.clearAllCache()
            await HolidayAnchorCacheStore.shared.clearAll()
            await TranslationService.shared.clearCache()
            await clearWebAndTempCache()
            await refreshAllCacheSizes()
            appState.showToast(t("clear_all_cache", "已清空全部缓存"))
        }
    }

    private nonisolated static func directorySize(_ dir: URL) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path),
              let enumerator = fm.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }

    private nonisolated static func fileAndSidecarsSize(_ baseURL: URL) -> Int64 {
        let fm = FileManager.default
        let paths = [baseURL.path, baseURL.path + "-wal", baseURL.path + "-shm"]
        var total: Int64 = 0
        for path in paths {
            if let attrs = try? fm.attributesOfItem(atPath: path),
               let size = attrs[.size] as? Int64 {
                total += size
            }
        }
        return total
    }
}
