import PixAPCore
import UIKit

/// Pure-Swift application delegate — ZERO `FlutterAppDelegate` / ZERO `FlutterEngine` on launch!
/// Legacy Novel pages (until P5) spin up `FlutterEngine` lazily on iOS/iPadOS via `LazyFlutterNovelPresenter`.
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

    // MARK: - Native macOS & iPad Hardware Keyboard Menu Bar

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }

        let lang = PixAPRuntime.shared.settings.language
        let tabs = PixAPL10n.tabLabels(language: lang)
        let isEnglish = (lang == .enUS)

        let preferencesMenu = UIMenu(
            title: "",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.preferences"),
            options: .displayInline,
            children: [
                UIKeyCommand(
                    title: PixAPL10n.text("setting", language: lang, fallback: "设置") + "…",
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
                    title: isEnglish ? "Focus Search" : "聚焦搜索",
                    action: #selector(PhoneTabShellController.focusSearchCommand),
                    input: "f",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("refresh", language: lang, fallback: "刷新"),
                    action: #selector(PhoneTabShellController.refreshActiveTabCommand),
                    input: "r",
                    modifierFlags: .command
                ),
            ]),
        ]
        let navigationMenu = UIMenu(
            title: isEnglish ? "Navigate" : "导航",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.navigation"),
            children: navCommands
        )
        builder.insertSibling(navigationMenu, afterMenu: .view)

        let artworkCommands: [UIMenuElement] = [
            UIKeyCommand(
                title: isEnglish ? "Previous Artwork" : "上一张作品",
                action: #selector(ArtworkPagerViewController.previousArtworkCommand),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: []
            ),
            UIKeyCommand(
                title: isEnglish ? "Next Artwork" : "下一张作品",
                action: #selector(ArtworkPagerViewController.nextArtworkCommand),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: []
            ),
            UIMenu(title: "", options: .displayInline, children: [
                UIKeyCommand(
                    title: PixAPL10n.text("save", language: lang, fallback: "保存"),
                    action: #selector(ArtworkPagerViewController.saveActiveArtworkCommand),
                    input: "s",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: isEnglish ? "Toggle Bookmark" : "收藏 / 取消收藏",
                    action: #selector(ArtworkPagerViewController.toggleBookmarkActiveArtworkCommand),
                    input: "l",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: isEnglish ? "Close" : "关闭页面",
                    action: #selector(ArtworkPagerViewController.dismissPagerCommand),
                    input: UIKeyCommand.inputEscape,
                    modifierFlags: []
                ),
            ]),
        ]
        let artworkMenu = UIMenu(
            title: isEnglish ? "Artwork" : "作品",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.artwork"),
            children: artworkCommands
        )
        builder.insertSibling(artworkMenu, afterMenu: navigationMenu.identifier)
    }
}
