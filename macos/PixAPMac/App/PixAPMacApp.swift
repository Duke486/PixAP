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
        WindowGroup {
            MacMainWindowView()
                .environmentObject(appState)
                .preferredColorScheme(appState.preferredColorScheme)
                .onOpenURL { url in
                    appState.handleOpenURL(url)
                }
        }
        .defaultSize(width: 1280, height: 820)
        .commands {
            PixAPMacCommands(appState: appState)
        }

        WindowGroup(id: "artwork-window", for: MacArtworkWindowRequest.self) { $request in
            if let request {
                MacArtworkWindowView(request: request)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
            } else {
                MacArtworkWindowShellView(request: nil)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
            }
        }
        .defaultSize(width: 1180, height: 820)

        WindowGroup(id: "novel-window", for: MacNovelWindowRequest.self) { $request in
            if let request {
                MacNovelWindowView(request: request)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
            } else {
                MacNovelWindowShellView(request: nil)
                    .environmentObject(appState)
                    .preferredColorScheme(appState.preferredColorScheme)
            }
        }
        .defaultSize(width: 1080, height: 780)

        Settings {
            MacSettingsView()
                .environmentObject(appState)
                .preferredColorScheme(appState.preferredColorScheme)
        }
    }
}

// MARK: - Native Menu Bar Commands

private struct PixAPMacCommands: Commands {
    @ObservedObject var appState: MacAppState

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    var body: some Commands {
        CommandMenu(appState.l10n("mac_menu_navigate", fallback: "前往")) {
            ForEach(MacSidebarSection.allCases) { section in
                if let key = section.shortcutKey {
                    Button(section.title(language: lang)) {
                        appState.selectedSection = section
                    }
                    .keyboardShortcut(key, modifiers: .command)
                } else {
                    Button(section.title(language: lang)) {
                        appState.selectedSection = section
                    }
                }
            }

            Divider()

            Button(appState.l10n("refresh", fallback: "刷新")) {
                appState.requestRefresh()
            }
            .keyboardShortcut("r", modifiers: .command)

            Button(appState.l10n("mac_menu_focus_search", fallback: "聚焦搜索")) {
                appState.requestFocusSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
        }

        CommandGroup(after: .toolbar) {
            Button(appState.l10n("mac_menu_toggle_inspector", fallback: "切换检查器")) {
                appState.inspectorVisible.toggle()
            }
            .keyboardShortcut("i", modifiers: [.option, .command])

            Divider()

            Toggle(
                appState.l10n("demo_mode_title", fallback: "演示模式"),
                isOn: Binding(
                    get: { appState.isDemoMode },
                    set: { appState.toggleDemoMode($0) }
                )
            )
        }
    }
}

// MARK: - Secondary Window Shells (Ready for Phase M3 / M4)

private struct MacArtworkWindowShellView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    let request: MacArtworkWindowRequest?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.artframe")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            if let request {
                Text(request.title ?? "#\(request.illustId)")
                    .font(.title3.weight(.semibold))
                Text("Illust ID: \(request.illustId) · Page \(request.initialPageIndex + 1)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(appState.l10n("home_tab_illust", fallback: "插画"))
                    .font(.title3.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle(request?.title ?? "PixAP")
    }
}

private struct MacNovelWindowShellView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    let request: MacNovelWindowRequest?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "book.pages")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            if let request {
                Text(request.title ?? "#\(request.novelId)")
                    .font(.title3.weight(.semibold))
                Text("Novel ID: \(request.novelId)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(appState.l10n("home_tab_novel", fallback: "小说"))
                    .font(.title3.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor))
        .navigationTitle(request?.title ?? "PixAP")
    }
}
