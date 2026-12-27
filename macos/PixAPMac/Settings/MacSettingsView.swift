import AppKit
import PixAPCore
import SwiftUI

// MARK: - Shared Settings Small UI Primitives

internal struct MacExternalLinkGlyph: View {
    var size: CGFloat = 11

    var body: some View {
        Image(systemName: "arrow.up.right.square")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(.secondary)
    }
}

internal enum MacSettingsTab: String, CaseIterable, Hashable {
    case general
    case reader
    case translation
    case shield
    case data
    case about
}

// MARK: - Independent Native macOS Settings Window (`⌘,`)

struct MacSettingsView: View {
    @EnvironmentObject private var appState: MacAppState
    @State private var selectedTab: MacSettingsTab = .general

    init() {}

    private var language: AppLanguage {
        let _ = appState.settingsRevision
        return appState.runtime.settings.language
    }

    // 用户决策：色彩模式固定三档（跟随系统 / 浅色 / 深色），深色即 OLED 纯黑（#000000），不做独立 AMOLED 开关。
    private var resolvedColorScheme: ColorScheme? {
        let _ = appState.settingsRevision
        switch appState.runtime.settings.themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    private func t(_ key: String, _ fallback: String) -> String {
        macL10n(key, language: language, fallback: fallback)
    }

    private var shieldTabTitle: String {
        t(
            "mac_settings_tab_shield",
            language.pick(en: "Filters", zhCN: "过滤屏蔽", zhTW: "過濾封鎖", ja: "フィルター", ko: "필터 차단")
        )
    }

    public var body: some View {
        let _ = appState.settingsRevision
        let isLocked = appState.appLockManager.isAppLocked

        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {
                MacGeneralSettingsTab()
                    .tabItem {
                        Label(t("general", "通用"), systemImage: "gearshape")
                    }
                    .tag(MacSettingsTab.general)

                MacReaderSettingsTab()
                    .tabItem {
                        Label(t("mac_settings_tab_reader", "阅读器"), systemImage: "book")
                    }
                    .tag(MacSettingsTab.reader)

                MacTranslationSettingsTab()
                    .tabItem {
                        Label(t("translation_title", "翻译"), systemImage: "translate")
                    }
                    .tag(MacSettingsTab.translation)

                MacShieldSettingsTab()
                    .tabItem {
                        Label(shieldTabTitle, systemImage: "eye.slash")
                    }
                    .tag(MacSettingsTab.shield)

                MacDataSettingsTab()
                    .tabItem {
                        Label(t("app_data", "数据"), systemImage: "externaldrive")
                    }
                    .tag(MacSettingsTab.data)

                MacAboutSettingsTab()
                    .tabItem {
                        Label(t("about", "关于"), systemImage: "info.circle")
                    }
                    .tag(MacSettingsTab.about)
            }
            .disabled(isLocked)

            if let toast = appState.toast {
                MacToastBannerView(item: toast)
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }

            if isLocked {
                MacAppLockOverlayView()
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.toast?.id)
        .animation(.easeInOut(duration: 0.2), value: isLocked)
        .frame(minWidth: 700, idealWidth: 740, maxWidth: 840, minHeight: 540, idealHeight: 620)
        .preferredColorScheme(resolvedColorScheme)
        #if DEBUG
        .onAppear {
            if let raw = appState.debugDemoSettingsTab, let tab = MacSettingsTab(rawValue: raw) {
                selectedTab = tab
            }
        }
        .onChange(of: appState.debugDemoSettingsTab) { _, raw in
            if let raw, let tab = MacSettingsTab(rawValue: raw) {
                selectedTab = tab
            }
        }
        #endif
    }
}
