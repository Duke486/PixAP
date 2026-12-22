import AppKit
import PixAPCore
import SwiftUI

// MARK: - Shared Settings Localization & Small UI Primitives

internal func macSettingsL10n(_ key: String, language: AppLanguage, fallback: String) -> String {
    PixAPL10n.text(key, language: language, fallback: fallback)
}

internal func macSettingsPick(
    _ language: AppLanguage,
    en: String,
    zhCN: String,
    zhTW: String,
    ja: String,
    ko: String
) -> String {
    switch language {
    case .enUS: return en
    case .zhCN: return zhCN
    case .zhTW: return zhTW
    case .ja: return ja
    case .ko: return ko
    }
}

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
        macSettingsL10n(key, language: language, fallback: fallback)
    }

    private var shieldTabTitle: String {
        let fallback: String
        switch language {
        case .zhCN: fallback = "过滤屏蔽"
        case .zhTW: fallback = "過濾封鎖"
        case .ja: fallback = "フィルター"
        case .ko: fallback = "필터 차단"
        case .enUS: fallback = "Filters"
        }
        return t("mac_settings_tab_shield", fallback)
    }

    public var body: some View {
        let _ = appState.settingsRevision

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
        .frame(width: 740, height: 580)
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
