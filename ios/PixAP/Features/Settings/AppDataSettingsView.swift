import PixAPCore
import SwiftUI

// MARK: - App Data Settings

struct AppDataSettingsView: View {
    @ObservedObject var model: MoreSettingsModel
    @State private var showFullExportSheet = false
    @State private var pendingFullExportOptions: AppSettingsStore.FullBackupExportOptions?

    private static func cacheLimitLabel(mb: Int) -> String {
        if mb >= 1024, mb % 1024 == 0 {
            return "\(mb / 1024) GB"
        }
        return "\(mb) MB"
    }

    private static func resolvedCacheLimitPreset(for rawMB: Int) -> Int {
        let presets = AppSettingsStore.imageCacheLimitPresetsMB
        if presets.contains(rawMB) {
            return rawMB
        }
        return presets.min(by: { abs($0 - rawMB) < abs($1 - rawMB) })
            ?? AppSettingsStore.defaultImageCacheLimitMB
    }

    var body: some View {
        let _ = model.settingsRevision

        List {
            // 用户决策：完整设置备份点击导出时弹窗允许勾选一并导出插画浏览历史、小说浏览历史与统计数据，
            // 完整导入自动适配完整备份与各项独立数据格式；统计数据导出入口仅置于本页。
            Section {
                HStack(spacing: 8) {
                    SettingsRowLabel(
                        title: model.l10n("full_settings_backup", fallback: "完整设置与数据备份"),
                        detail: model.l10n("full_settings_backup_detail", fallback: "偏好、标签、屏蔽与搜索历史"),
                        symbol: "externaldrive.badge.timemachine"
                    )
                    Spacer(minLength: 8)
                    Button {
                        model.importSettingsBackup()
                    } label: {
                        Text(model.l10n("import_title"))
                            .font(.footnote)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isPerformingBackupTransfer)

                    Button {
                        model.triggerHaptic()
                        showFullExportSheet = true
                    } label: {
                        Text(model.l10n("export"))
                            .font(.footnote)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isPerformingBackupTransfer)
                    .accessibilityIdentifier("settings-data-full-export")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .settingsRowBackground()
                .accessibilityIdentifier("settings-data-full-backup")
            } header: {
                Text(model.l10n("settings_and_data_backup", fallback: "设置与数据备份"))
            } footer: {
                // 用户决策：直接关闭锁必须验证身份；若通过导入未开启锁的备份文件覆盖数据则允许关锁，并在备份导出界面以红色小字提醒用户妥善保管备份文件。
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.l10n("backup_multi_format_hint", fallback: "支持完整备份、单项记录与旧版备份导入"))
                    Text(model.l10n("backup_export_keep_safe_warning", fallback: "导出的备份文件未加密，请妥善保管。"))
                        .foregroundStyle(.red)
                }
            }

            Section(header: Text(model.l10n("records_and_stats_backup", fallback: "记录与统计备份"))) {
                ForEach(DataBackupKind.allCases) { kind in
                    HStack(spacing: 8) {
                        SettingsRowLabel(
                            title: model.l10n(kind.l10nKey, fallback: kind.fallbackTitle),
                            symbol: kind.symbol
                        )
                        Spacer(minLength: 8)
                        Button {
                            model.importBackup(kind)
                        } label: {
                            Text(model.l10n("import_title"))
                                .font(.footnote)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isPerformingBackupTransfer)

                        Button {
                            model.exportBackup(kind)
                        } label: {
                            Text(model.l10n("export"))
                                .font(.footnote)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isPerformingBackupTransfer)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .settingsRowBackground()
                    .accessibilityIdentifier("settings-data-\(kind.rawValue)")
                }
            }

            Section {
                // 用户决策：图片磁盘缓存上限支持在「应用数据」按 256 MB / 512 MB / 1 GB / 2 GB 档位配置，调整后立即按新上限修剪并刷新显示缓存体积。
                MacCleanMenuPickerRow(
                    title: model.l10n("image_cache_limit_title", fallback: "图片缓存上限"),
                    symbol: "internaldrive",
                    options: AppSettingsStore.imageCacheLimitPresetsMB.map { ($0, Self.cacheLimitLabel(mb: $0)) },
                    selection: Binding(
                        get: { Self.resolvedCacheLimitPreset(for: PixAPRuntime.shared.settings.imageCacheLimitMB) },
                        set: { newLimitMB in
                            model.triggerHaptic()
                            PixAPRuntime.shared.settings.imageCacheLimitMB = newLimitMB
                            model.bumpRevision()
                            Task { @MainActor in
                                await PixAPRuntime.shared.imagePipeline.trimDiskCacheIfNeeded()
                                model.refreshCacheSize()
                            }
                        }
                    )
                )
                .settingsRowBackground()
                .accessibilityIdentifier("settings-data-cache-limit")

                Button(role: .destructive) {
                    model.clearCache()
                } label: {
                    HStack {
                        Image(systemName: "trash")
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.l10n("clear_all_cache"))
                            if let sizeText = model.cacheSizeText, !sizeText.isEmpty {
                                Text(sizeText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .macPlainButtonIfNeeded()
                .settingsRowBackground()
                .accessibilityIdentifier("settings-data-clear")
            }
        }
        .task {
            model.refreshCacheSize()
        }
        .sheet(
            isPresented: $showFullExportSheet,
            onDismiss: {
                if let options = pendingFullExportOptions {
                    pendingFullExportOptions = nil
                    model.exportSettingsBackup(options: options)
                }
            }
        ) {
            FullBackupExportOptionsSheet(model: model) { options in
                pendingFullExportOptions = options
                showFullExportSheet = false
            }
            .macSettingsPolish()
            .macSheetSize(width: 480, height: 420)
            .preferredColorScheme(model.preferredColorScheme)
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .settingsSubpageStyle(
            title: model.l10n("app_data"),
            pageKey: "data",
            preferredColorScheme: model.preferredColorScheme
        )
    }
}

private struct FullBackupExportOptionsSheet: View {
    @ObservedObject var model: MoreSettingsModel
    let onConfirmExport: (AppSettingsStore.FullBackupExportOptions) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var includeIllustHistory = true
    @State private var includeNovelHistory = true
    @State private var includeBrowsingStats = true

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text(model.l10n("backup_export_included_base", fallback: "基础内容"))) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.l10n("full_settings_backup", fallback: "完整设置与数据备份"))
                                .font(.body.weight(.medium))
                            Text(model.l10n("full_settings_backup_detail", fallback: "偏好、标签、屏蔽与搜索历史"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }

                Section(header: Text(model.l10n("backup_export_optional_items", fallback: "同时打包以下数据"))) {
                    Toggle(isOn: $includeIllustHistory) {
                        SettingsRowLabel(
                            title: model.l10n("illust_history", fallback: "插画浏览历史"),
                            symbol: DataBackupKind.illustHistory.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Toggle(isOn: $includeNovelHistory) {
                        SettingsRowLabel(
                            title: model.l10n("novel_history", fallback: "小说浏览历史"),
                            symbol: DataBackupKind.novelHistory.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)

                    Toggle(isOn: $includeBrowsingStats) {
                        SettingsRowLabel(
                            title: model.l10n("browsing_stats_data", fallback: "统计数据"),
                            symbol: DataBackupKind.browsingStats.symbol
                        )
                    }
                    .listRowBackground(Color.pixapCardBackground)
                }
                Section {
                    EmptyView()
                } footer: {
                    Text(model.l10n("backup_export_keep_safe_warning", fallback: "导出的备份文件未加密，请妥善保管。"))
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(PixAPLayoutTokens.settingsSectionSpacing)
            .macSettingsPolish()
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(model.l10n("backup_export_sheet_title", fallback: "选择导出内容"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.l10n("cancel")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(model.l10n("export")) {
                        model.triggerHaptic()
                        onConfirmExport(
                            AppSettingsStore.FullBackupExportOptions(
                                includeIllustHistory: includeIllustHistory,
                                includeNovelHistory: includeNovelHistory,
                                includeBrowsingStats: includeBrowsingStats
                            )
                        )
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("settings-data-full-export-confirm")
                }
            }
        }
    }
}
