import PixAPCore
import SwiftUI
import UIKit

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

                    // 用户决策：调试菜单参考下翻引导，支持重置大图首次翻译查看原文聚光引导标记以便重新触发验证。
                    Button {
                        model.settings.didShowComicTranslationPeekGuide = false
                        model.bumpRevision()
                        PixAPHaptics.notification(.success)
                        NativeHUD.showSuccess(
                            model.l10n(
                                "debug_reset_comic_translation_peek_guide_done",
                                fallback: "已重置图片翻译查看原文引导"
                            )
                        )
                    } label: {
                        SettingsRowLabel(
                            title: model.l10n(
                                "debug_reset_comic_translation_peek_guide",
                                fallback: "重新触发图片翻译查看原文引导"
                            ),
                            symbol: "text.viewfinder"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-debug-reset-comic-translate-guide")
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
