import PixAPCore
import UIKit

/// Pure-Swift application delegate — 100% Apple native (iPhone / iPad / Mac Catalyst).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        PixAPRuntime.shared.bootstrapBackground()
        IllustBookmarkSyncCoordinator.shared.start()
        // Warm TranslationSnapshotBridge on launch so cold-start novel/artwork local junk scoring
        // immediately sees the accurate AI-filter threshold (78 vs 60) on Frame 0.
        _ = TranslationSettingsStore.shared.snapshot
        Task { @MainActor in
            TranslationService.shared.onCircuitBreakNotice = { friendly in
                guard let window = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .flatMap(\.windows)
                    .first(where: \.isKeyWindow) else { return }
                NativeHUD.show(friendly, kind: "warning", actions: [], in: window) { _ in }
            }
            await NativeCoreService.shared.wireDownloadMetadataProvider(on: PixAPRuntime.shared)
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
    // 用户决策：iPhone Duo 展开内屏直接按 iPad 处理，自由支持横竖屏旋转。
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        #if targetEnvironment(simulator)
        if UIDevice.current.userInterfaceIdiom == .pad,
           ProcessInfo.processInfo.environment["PIXAP_DEMO_LANDSCAPE"] == "1" {
            return .landscapeRight
        }
        #endif
        let isPadLike: Bool
        if let size = window?.bounds.size, size.width > 1, size.height > 1 {
            isPadLike = UIDevice.current.isPadOrMac(for: size)
        } else {
            isPadLike = UIDevice.current.isPadOrMac
        }
        if !isPadLike {
            return PixAPRuntime.shared.settings.allowPhoneLandscape ? .allButUpsideDown : .portrait
        }
        return UIDevice.current.isNativePadOrMac ? .all : .allButUpsideDown
    }

    @MainActor
    static func refreshSupportedInterfaceOrientations(forcePortraitIfLocked: Bool) {
        guard !UIDevice.current.isNativePadOrMac else { return }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            let activeSize = windowScene.windows.first(where: {
                $0.windowLevel == .normal && $0.bounds.width > 1 && $0.bounds.height > 1
            })?.bounds.size ?? windowScene.effectiveGeometry.coordinateSpace.bounds.size
            if forcePortraitIfLocked && !UIDevice.current.isPadOrMac(for: activeSize) {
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

        var appMenuItems: [UIMenuElement] = [
            UIKeyCommand(
                title: PixAPL10n.text("setting", language: lang) + "…",
                action: #selector(handleOpenPreferencesCommand),
                input: ",",
                modifierFlags: .command
            )
        ]
        let preferencesMenu = UIMenu(
            title: "",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.preferences"),
            options: .displayInline,
            children: appMenuItems
        )
        builder.insertChild(preferencesMenu, atStartOfMenu: .application)

        let navCommands: [UIMenuElement] = [
            UIKeyCommand(title: tabs[0], action: #selector(handleSelectHomeTabCommand), input: "1", modifierFlags: .command),
            UIKeyCommand(title: tabs[1], action: #selector(handleSelectRankingTabCommand), input: "2", modifierFlags: .command),
            UIKeyCommand(title: tabs[2], action: #selector(handleSelectQuickViewTabCommand), input: "3", modifierFlags: .command),
            UIKeyCommand(title: tabs[3], action: #selector(handleSelectSearchTabCommand), input: "4", modifierFlags: .command),
            UIKeyCommand(title: tabs[4], action: #selector(handleSelectMoreTabCommand), input: "5", modifierFlags: .command),
            UIMenu(title: "", options: .displayInline, children: [
                UIKeyCommand(
                    title: PixAPL10n.text("menu_focus_search", language: lang),
                    action: #selector(handleFocusSearchCommand),
                    input: "f",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("refresh", language: lang),
                    action: #selector(handleRefreshActiveTabCommand),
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
                action: #selector(handlePreviousArtworkCommand),
                input: UIKeyCommand.inputLeftArrow,
                modifierFlags: []
            ),
            UIKeyCommand(
                title: PixAPL10n.text("menu_next_artwork", language: lang),
                action: #selector(handleNextArtworkCommand),
                input: UIKeyCommand.inputRightArrow,
                modifierFlags: []
            ),
            UIMenu(title: "", options: .displayInline, children: [
                UIKeyCommand(
                    title: PixAPL10n.text("save", language: lang),
                    action: #selector(handleSaveActiveArtworkCommand),
                    input: "s",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("menu_toggle_bookmark", language: lang),
                    action: #selector(handleToggleBookmarkActiveArtworkCommand),
                    input: "l",
                    modifierFlags: .command
                ),
                UIKeyCommand(
                    title: PixAPL10n.text("menu_close", language: lang),
                    action: #selector(handleDismissPagerCommand),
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

    // MARK: - App Lock Guarded Menu & Keyboard Command Dispatch

    private static let shellCommandSelectors: Set<Selector> = [
        #selector(handleOpenPreferencesCommand),
        #selector(handleSelectHomeTabCommand),
        #selector(handleSelectRankingTabCommand),
        #selector(handleSelectQuickViewTabCommand),
        #selector(handleSelectSearchTabCommand),
        #selector(handleSelectMoreTabCommand),
        #selector(handleFocusSearchCommand),
        #selector(handleRefreshActiveTabCommand),
    ]

    private static let artworkCommandSelectors: Set<Selector> = [
        #selector(handlePreviousArtworkCommand),
        #selector(handleNextArtworkCommand),
        #selector(handleSaveActiveArtworkCommand),
        #selector(handleToggleBookmarkActiveArtworkCommand),
        #selector(handleDismissPagerCommand),
    ]


    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if Self.shellCommandSelectors.contains(action) {
            guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else {
                return false
            }
            return activeShellController() != nil
        }
        if Self.artworkCommandSelectors.contains(action) {
            guard !SceneDelegate.isAnySceneLocked else {
                return false
            }
            return activeArtworkPager() != nil
        }
        return super.canPerformAction(action, withSender: sender)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        if SceneDelegate.isAnySceneLocked {
            if Self.shellCommandSelectors.contains(command.action)
                || Self.artworkCommandSelectors.contains(command.action) {
                command.attributes.insert(.disabled)
            }
            return
        }
        if Self.shellCommandSelectors.contains(command.action) && SceneDelegate.isAwaitingMandatoryOOBE {
            command.attributes.insert(.disabled)
        } else if Self.artworkCommandSelectors.contains(command.action) && activeArtworkPager() == nil {
            command.attributes.insert(.disabled)
        }
    }

    @MainActor
    private func activeMainWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        if let delegate = activeScene?.delegate as? SceneDelegate, let mainWindow = delegate.window {
            return mainWindow
        }
        return activeScene?.windows.first(where: { $0.rootViewController is PhoneTabShellController })
            ?? activeScene?.windows.first(where: \.isKeyWindow)
    }

    @MainActor
    private func activeShellController() -> PhoneTabShellController? {
        activeMainWindow()?.rootViewController as? PhoneTabShellController
    }

    @MainActor
    private func activeArtworkPager() -> ArtworkPagerViewController? {
        guard var top = activeMainWindow()?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top as? ArtworkPagerViewController
    }


    @objc private func handleOpenPreferencesCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.openPreferencesCommand()
    }

    @objc private func handleSelectHomeTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.selectHomeTabCommand()
    }

    @objc private func handleSelectRankingTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.selectRankingTabCommand()
    }

    @objc private func handleSelectQuickViewTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.selectQuickViewTabCommand()
    }

    @objc private func handleSelectSearchTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.selectSearchTabCommand()
    }

    @objc private func handleSelectMoreTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.selectMoreTabCommand()
    }

    @objc private func handleFocusSearchCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.focusSearchCommand()
    }

    @objc private func handleRefreshActiveTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.refreshActiveTabCommand()
    }

    @objc private func handlePreviousArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        activeArtworkPager()?.previousArtworkCommand()
    }

    @objc private func handleNextArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        activeArtworkPager()?.nextArtworkCommand()
    }

    @objc private func handleSaveActiveArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        activeArtworkPager()?.saveActiveArtworkCommand()
    }

    @objc private func handleToggleBookmarkActiveArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        activeArtworkPager()?.toggleBookmarkActiveArtworkCommand()
    }

    @objc private func handleDismissPagerCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        activeArtworkPager()?.dismissPagerCommand()
    }
}
