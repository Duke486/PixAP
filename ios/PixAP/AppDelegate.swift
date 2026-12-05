import PixAPCore
import UIKit

/// Pure-Swift application delegate — 100% Apple native (iPhone / iPad / Mac Catalyst).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PixAPRuntime.shared.bootstrap()
        Task { @MainActor in
            MacFinderSaveManager.shared.syncDownloadManagerHook()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    // 用户决策：iPhone 竖屏始终单栏，默认锁定竖屏；开启「允许横屏浏览」开关后允许横屏（横屏时作品详情页为双栏）。
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        if UIDevice.current.userInterfaceIdiom == .phone {
            return PixAPRuntime.shared.settings.allowPhoneLandscape ? .allButUpsideDown : .portrait
        }
        return .all
    }

    @MainActor
    static func refreshSupportedInterfaceOrientations(forcePortraitIfLocked: Bool) {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if forcePortraitIfLocked {
                let prefs = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: .portrait)
                windowScene.requestGeometryUpdate(prefs) { _ in }
            }
        }
    }

    // MARK: - Native macOS & iPad Hardware Keyboard Menu Bar

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }

        let lang = PixAPRuntime.shared.settings.language
        let tabs = PixAPL10n.tabLabels(language: lang)

        let preferencesMenu = UIMenu(
            title: "",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.preferences"),
            options: .displayInline,
            children: [
                UIKeyCommand(
                    title: PixAPL10n.text("setting", language: lang) + "…",
                    action: #selector(PhoneTabShellController.openPreferencesCommand),
                    input: ",",
                    modifierFlags: .command
                )
            ]
        )
        builder.insertChild(preferencesMenu, atStartOfMenu: .application)

        let navCommands: [UIMenuElement] = [
            UIKeyCommand(title: tabs[0], action: #selector(PhoneTabShellController.selectHomeTabCommand), input: "1", modifierFlags: .command),
            UIKeyCommand(title: tabs[1], action: #selector(PhoneTabShellController.selectRankingTabCommand), input: "2", modifierFlags: .command),
            UIKeyCommand(title: tabs[2], action: #selector(PhoneTabShellController.selectQuickViewTabCommand), input: "3", modifierFlags: .command),
            UIKeyCommand(title: tabs[3], action: #selector(PhoneTabShellController.selectSearchTabCommand), input: "4", modifierFlags: .command),
            UIKeyCommand(title: tabs[4], action: #selector(PhoneTabShellController.selectMoreTabCommand), input: "5", modifierFlags: .command),
            UIMenu(title: "", options: .displayInline, children: [
                UIKeyCommand(
                    title: PixAPL10n.text("menu_focus_search", language: lang),
                    action: #selector(PhoneTabShellController.focusSearchCommand),
                    input: "f",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("refresh", language: lang),
                    action: #selector(PhoneTabShellController.refreshActiveTabCommand),
                    input: "r",
                    modifierFlags: .command
                ),
            ]),
        ]
        let navigationMenu = UIMenu(
            title: PixAPL10n.text("menu_navigate", language: lang),
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.navigation"),
            children: navCommands
        )
        builder.insertSibling(navigationMenu, afterMenu: .view)

        let artworkCommands: [UIMenuElement] = [
            UIKeyCommand(
                title: PixAPL10n.text("menu_previous_artwork", language: lang),
                action: #selector(ArtworkPagerViewController.previousArtworkCommand),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: []
            ),
            UIKeyCommand(
                title: PixAPL10n.text("menu_next_artwork", language: lang),
                action: #selector(ArtworkPagerViewController.nextArtworkCommand),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: []
            ),
            UIMenu(title: "", options: .displayInline, children: [
                UIKeyCommand(
                    title: PixAPL10n.text("save", language: lang),
                    action: #selector(ArtworkPagerViewController.saveActiveArtworkCommand),
                    input: "s",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("menu_toggle_bookmark", language: lang),
                    action: #selector(ArtworkPagerViewController.toggleBookmarkActiveArtworkCommand),
                    input: "l",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("menu_close", language: lang),
                    action: #selector(ArtworkPagerViewController.dismissPagerCommand),
                    input: UIKeyCommand.inputEscape,
                    modifierFlags: []
                ),
            ]),
        ]
        let artworkMenu = UIMenu(
            title: PixAPL10n.text("menu_artwork", language: lang),
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.artwork"),
            children: artworkCommands
        )
        builder.insertSibling(artworkMenu, afterMenu: navigationMenu.identifier)
    }
}
