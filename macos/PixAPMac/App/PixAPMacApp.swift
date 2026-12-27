import AppKit
import PixAPCore
import SwiftUI

/// Entry point for the pure native macOS 26.0+ PixAP application.
@main
struct PixAPMacApp: App {
    @StateObject private var appState: MacAppState

    init() {
        MacCatalystDataMigrator.runIfNeeded()
        _appState = StateObject(wrappedValue: MacAppState())
    }

    var body: some Scene {
        Window("PixAP", id: "main") {
            MacMainWindowView()
                .frame(minWidth: 920, minHeight: 620)
                .environmentObject(appState)
                .preferredColorScheme(appState.preferredColorScheme)
                .tint(appState.accentTintColor)
                .onOpenURL { url in
                    appState.handleOpenURL(url)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            PixAPMacCommands(appState: appState, appLockManager: appState.appLockManager)
        }

        WindowGroup(id: "artwork-window", for: MacArtworkWindowRequest.self) { $request in
            if let request {
                MacArtworkWindowView(request: request)
                    .frame(minWidth: 780, minHeight: 560)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
                    .tint(appState.accentTintColor)
                    .onOpenURL { url in
                        appState.handleOpenURL(url)
                    }
            } else {
                MacEmptyWindowPlaceholder(systemImage: "photo.artframe", titleKey: "home_tab_illust", fallback: "插画")
                    .frame(minWidth: 780, minHeight: 560)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
                    .tint(appState.accentTintColor)
                    .onOpenURL { url in
                        appState.handleOpenURL(url)
                    }
            }
        }
        .defaultSize(width: 1180, height: 820)

        WindowGroup(id: "novel-window", for: MacNovelWindowRequest.self) { $request in
            if let request {
                MacNovelWindowView(request: request)
                    .frame(minWidth: 780, minHeight: 560)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
                    .tint(appState.accentTintColor)
                    .onOpenURL { url in
                        appState.handleOpenURL(url)
                    }
            } else {
                MacEmptyWindowPlaceholder(systemImage: "book.pages", titleKey: "home_tab_novel", fallback: "小说")
                    .frame(minWidth: 780, minHeight: 560)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
                    .tint(appState.accentTintColor)
                    .onOpenURL { url in
                        appState.handleOpenURL(url)
                    }
            }
        }
        .defaultSize(width: 1080, height: 780)

        Settings {
            MacSettingsView()
                .environmentObject(appState)
                .preferredColorScheme(appState.preferredColorScheme)
                .tint(appState.accentTintColor)
        }
    }
}

// MARK: - Native Menu Bar Commands

private struct PixAPMacCommands: Commands {
    @ObservedObject var appState: MacAppState
    @ObservedObject var appLockManager: MacAppLockManager
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.macToggleInspector) private var focusedToggleInspector
    @FocusedValue(\.macNavigateBack) private var focusedNavigateBack

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var isLocked: Bool {
        appLockManager.isAppLocked
    }

    var body: some Commands {
        CommandMenu(appState.l10n("mac_menu_navigate", fallback: "前往")) {
            Button(appState.l10n("back", fallback: "返回")) {
                guard !isLocked else { return }
                if let focusedNavigateBack {
                    focusedNavigateBack()
                } else if !appState.navigationPath.isEmpty {
                    appState.navigationPath.removeLast()
                }
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(isLocked || (focusedNavigateBack == nil && appState.navigationPath.isEmpty))

            Divider()

            let subEnabled = appState.runtime.settings.subscriptionListsEnabled
            ForEach(MacSidebarSection.allCases.filter { $0 != .subscriptions || subEnabled }) { section in
                if let key = section.shortcutKey {
                    Button(section.title(language: lang)) {
                        selectOrPopToRoot(section)
                    }
                    .keyboardShortcut(key, modifiers: .command)
                    .disabled(isLocked)
                } else {
                    Button(section.title(language: lang)) {
                        selectOrPopToRoot(section)
                    }
                    .disabled(isLocked)
                }
            }

            Divider()

            Button(appState.l10n("refresh", fallback: "刷新")) {
                guard !isLocked else { return }
                appState.requestRefresh()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(isLocked)

            Button(appState.l10n("mac_menu_focus_search", fallback: "聚焦搜索")) {
                guard !isLocked else { return }
                openWindow(id: "main")
                appState.requestFocusSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(isLocked)
        }

        CommandMenu(appState.l10n("mac_menu_account", fallback: "账号")) {
            if !appState.allAccounts.isEmpty {
                ForEach(appState.allAccounts, id: \.userId) { account in
                    let isCurrent = account.userId == appState.activeAccount?.userId
                    let displayLabel: String = {
                        if !account.name.isEmpty && !account.account.isEmpty {
                            return "\(account.name) (@\(account.account))"
                        }
                        if !account.name.isEmpty { return account.name }
                        if !account.account.isEmpty { return "@\(account.account)" }
                        return "ID \(account.userId)"
                    }()
                    Toggle(
                        displayLabel,
                        isOn: Binding(
                            get: { isCurrent },
                            set: { selected in
                                guard !isLocked else { return }
                                if selected && !isCurrent {
                                    appState.switchAccount(to: account)
                                }
                            }
                        )
                    )
                    .disabled(isLocked || appState.isDemoMode)
                }

                Divider()
            }

            Button(
                appState.activeAccount == nil
                    ? appState.l10n("quick_view_login_button", fallback: "登录 Pixiv…")
                    : appState.l10n("mac_add_account_ellipsis", fallback: "添加账号…")
            ) {
                guard !isLocked else { return }
                appState.startOAuthLogin()
            }
            .disabled(isLocked || appState.isLoggingIn || appState.isDemoMode)

            Button(appState.l10n("mac_login_refresh_token_ellipsis", fallback: "使用 Refresh Token 登录…")) {
                guard !isLocked else { return }
                openWindow(id: "main")
                appState.requestTokenLoginSheet()
            }
            .disabled(isLocked || appState.isLoggingIn || appState.isDemoMode)
        }

        CommandGroup(after: .toolbar) {
            Button(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器")) {
                guard !isLocked else { return }
                if let focusedToggleInspector {
                    focusedToggleInspector()
                } else {
                    appState.inspectorVisible.toggle()
                }
            }
            .keyboardShortcut("i", modifiers: [.option, .command])
            .disabled(isLocked)

            Divider()

            Toggle(
                appState.l10n("demo_mode_title", fallback: "演示模式"),
                isOn: Binding(
                    get: { appState.isDemoMode },
                    set: {
                        guard !isLocked else { return }
                        appState.toggleDemoMode($0)
                    }
                )
            )
            .disabled(isLocked)
        }
    }

    private func selectOrPopToRoot(_ section: MacSidebarSection) {
        guard !isLocked else { return }
        openWindow(id: "main")
        appState.selectOrResetSection(section)
    }
}

// MARK: - Empty Secondary Window Placeholder

private struct MacEmptyWindowPlaceholder: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    let systemImage: String
    let titleKey: String
    let fallback: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(appState.l10n(titleKey, fallback: fallback))
                .font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle("PixAP")
    }
}
