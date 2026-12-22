import PixAPCore
import UIKit

/// Pure-Swift application delegate — 100% Apple native (iPhone / iPad / Mac Catalyst).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        MacCatalystUIPolish.install()
        PixAPRuntime.shared.bootstrapBackground()
        IllustBookmarkSyncCoordinator.shared.start()
        Task { @MainActor in
            TranslationService.shared.onCircuitBreakNotice = { friendly in
                guard let window = UIApplication.shared.connectedScenes
                    .compactMap({ $0 as? UIWindowScene })
                    .flatMap(\.windows)
                    .first(where: \.isKeyWindow) else { return }
                NativeHUD.show(friendly, kind: "warning", actions: [], in: window) { _ in }
            }
            MacFinderSaveManager.shared.syncDownloadManagerHook()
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
        #if targetEnvironment(macCatalyst)
        appMenuItems.append(
            UICommand(
                title: PixAPL10n.text("mac_check_for_updates_menu", language: lang, fallback: "检查更新…"),
                action: #selector(handleCheckForUpdatesCommand)
            )
        )
        #endif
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

        #if targetEnvironment(macCatalyst)
        let closeCommand = UIKeyCommand(
            title: PixAPL10n.text("menu_close", language: lang),
            action: #selector(handleMacCloseCommand),
            input: "w",
            modifierFlags: .command
        )
        if builder.menu(for: .close) != nil {
            builder.replaceChildren(ofMenu: .close) { _ in [closeCommand] }
        } else {
            let closeMenu = UIMenu(
                title: "",
                identifier: UIMenu.Identifier("com.duke486.pixap.menu.close"),
                options: .displayInline,
                children: [closeCommand]
            )
            builder.insertChild(closeMenu, atEndOfMenu: .file)
        }

        let reopenWindowMenu = UIMenu(
            title: "",
            identifier: UIMenu.Identifier("com.duke486.pixap.menu.reopenWindow"),
            options: .displayInline,
            children: [
                UICommand(
                    title: PixAPL10n.text("mac_show_main_window", language: lang, fallback: "显示主窗口"),
                    action: #selector(handleReopenMainWindowCommand)
                )
            ]
        )
        builder.insertChild(reopenWindowMenu, atStartOfMenu: .window)
        #endif
    }

    // MARK: - App Lock Guarded Menu & Keyboard Command Dispatch

    private static let shellCommandSelectors: Set<Selector> = [
        #selector(handleOpenPreferencesCommand),
        #selector(handleCheckForUpdatesCommand),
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

    #if targetEnvironment(macCatalyst)
    private static let macModalBlockedShellSelectors: Set<Selector> = [
        #selector(handleSelectHomeTabCommand),
        #selector(handleSelectRankingTabCommand),
        #selector(handleSelectQuickViewTabCommand),
        #selector(handleSelectSearchTabCommand),
        #selector(handleSelectMoreTabCommand),
        #selector(handleFocusSearchCommand),
    ]
    #endif

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        #if targetEnvironment(macCatalyst)
        if action == #selector(handleReopenMainWindowCommand) {
            return true
        }
        if action == #selector(handleMacCloseCommand) {
            return canPerformMacCloseCommand()
        }
        if Self.shellCommandSelectors.contains(action) {
            guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE,
                  let shell = activeShellController() else {
                return false
            }
            if hasPresentedModal(on: shell) {
                if Self.macModalBlockedShellSelectors.contains(action) {
                    return false
                }
                if action == #selector(handleRefreshActiveTabCommand) {
                    guard let top = topMostViewController() else { return false }
                    return PixAPPlatformCapabilities.canRefreshOnMac(in: top)
                }
            }
            return true
        }
        if Self.artworkCommandSelectors.contains(action) {
            guard !SceneDelegate.isAnySceneLocked else {
                return false
            }
            return activeArtworkZoom() != nil || activeArtworkPager() != nil
        }
        return super.canPerformAction(action, withSender: sender)
        #else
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
        #endif
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        #if targetEnvironment(macCatalyst)
        if command.action == #selector(handleReopenMainWindowCommand) {
            return
        }
        if command.action == #selector(handleMacCloseCommand) {
            if !canPerformMacCloseCommand() {
                command.attributes.insert(.disabled)
            }
            return
        }
        if SceneDelegate.isAnySceneLocked {
            if Self.shellCommandSelectors.contains(command.action)
                || Self.artworkCommandSelectors.contains(command.action) {
                command.attributes.insert(.disabled)
            }
            return
        }
        if Self.shellCommandSelectors.contains(command.action) {
            guard !SceneDelegate.isAwaitingMandatoryOOBE, let shell = activeShellController() else {
                command.attributes.insert(.disabled)
                return
            }
            if hasPresentedModal(on: shell) {
                if Self.macModalBlockedShellSelectors.contains(command.action) {
                    command.attributes.insert(.disabled)
                } else if command.action == #selector(handleRefreshActiveTabCommand) {
                    let canRefresh = topMostViewController().map { PixAPPlatformCapabilities.canRefreshOnMac(in: $0) } ?? false
                    if !canRefresh {
                        command.attributes.insert(.disabled)
                    }
                }
            }
        } else if Self.artworkCommandSelectors.contains(command.action)
            && activeArtworkZoom() == nil
            && activeArtworkPager() == nil {
            command.attributes.insert(.disabled)
        }
        #else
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
        #endif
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

    #if targetEnvironment(macCatalyst)
    @MainActor
    private func topMostViewController() -> UIViewController? {
        guard var top = activeMainWindow()?.rootViewController else { return nil }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    @MainActor
    private func activeArtworkZoom() -> ArtworkZoomViewController? {
        topMostViewController() as? ArtworkZoomViewController
    }

    @MainActor
    private func hasPresentedModal(on shell: PhoneTabShellController) -> Bool {
        if let presented = shell.presentedViewController, !presented.isBeingDismissed {
            return true
        }
        return false
    }

    @MainActor
    private func canPerformMacCloseCommand() -> Bool {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else {
            return false
        }
        guard activeMainWindow() != nil else { return false }
        if let shell = activeShellController(), hasPresentedModal(on: shell), let top = topMostViewController() {
            if top is ArtworkZoomViewController || top is ArtworkPagerViewController {
                return true
            }
            if let nav = top as? UINavigationController, nav.viewControllers.count > 1 {
                return true
            }
            return !top.isModalInPresentation
        }
        return true
    }

    @objc private func handleMacCloseCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        guard let shell = activeShellController() else {
            if let scene = activeMainWindow()?.windowScene {
                UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil, errorHandler: nil)
            }
            return
        }
        if hasPresentedModal(on: shell), let top = topMostViewController() {
            if let zoom = top as? ArtworkZoomViewController {
                zoom.macDismissCommand()
                return
            }
            if let pager = top as? ArtworkPagerViewController {
                pager.dismissPagerCommand()
                return
            }
            if let nav = top as? UINavigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
                return
            }
            if top.isModalInPresentation {
                return
            }
            top.dismiss(animated: true)
            return
        }
        if let selectedNav = shell.selectedViewController as? UINavigationController,
           selectedNav.viewControllers.count > 1 {
            selectedNav.popViewController(animated: true)
            return
        }
        if let scene = shell.view.window?.windowScene ?? activeMainWindow()?.windowScene {
            UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil, errorHandler: nil)
        }
    }

    @objc private func handleReopenMainWindowCommand() {
        let appScenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role == .windowApplication }
        if let existing = appScenes.first {
            UIApplication.shared.requestSceneSessionActivation(
                existing.session,
                userActivity: nil,
                options: nil,
                errorHandler: nil
            )
            existing.windows.first(where: { $0.windowLevel == .normal })?.makeKeyAndVisible()
        } else {
            UIApplication.shared.requestSceneSessionActivation(
                nil,
                userActivity: nil,
                options: nil,
                errorHandler: nil
            )
        }
    }
    #endif

    @objc private func handleOpenPreferencesCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.openPreferencesCommand()
    }

    @objc private func handleCheckForUpdatesCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.openAboutAndCheckUpdatesCommand()
    }

    @objc private func handleSelectHomeTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.selectHomeTabCommand()
        #else
        activeShellController()?.selectHomeTabCommand()
        #endif
    }

    @objc private func handleSelectRankingTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.selectRankingTabCommand()
        #else
        activeShellController()?.selectRankingTabCommand()
        #endif
    }

    @objc private func handleSelectQuickViewTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.selectQuickViewTabCommand()
        #else
        activeShellController()?.selectQuickViewTabCommand()
        #endif
    }

    @objc private func handleSelectSearchTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.selectSearchTabCommand()
        #else
        activeShellController()?.selectSearchTabCommand()
        #endif
    }

    @objc private func handleSelectMoreTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.selectMoreTabCommand()
        #else
        activeShellController()?.selectMoreTabCommand()
        #endif
    }

    @objc private func handleFocusSearchCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        #if targetEnvironment(macCatalyst)
        guard let shell = activeShellController(), !hasPresentedModal(on: shell) else { return }
        shell.focusSearchCommand()
        #else
        activeShellController()?.focusSearchCommand()
        #endif
    }

    @objc private func handleRefreshActiveTabCommand() {
        guard !SceneDelegate.isAnySceneLocked, !SceneDelegate.isAwaitingMandatoryOOBE else { return }
        activeShellController()?.refreshActiveTabCommand()
    }

    @objc private func handlePreviousArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        #if targetEnvironment(macCatalyst)
        if let zoom = activeArtworkZoom() {
            zoom.macPreviousCommand()
            return
        }
        #endif
        activeArtworkPager()?.previousArtworkCommand()
    }

    @objc private func handleNextArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        #if targetEnvironment(macCatalyst)
        if let zoom = activeArtworkZoom() {
            zoom.macNextCommand()
            return
        }
        #endif
        activeArtworkPager()?.nextArtworkCommand()
    }

    @objc private func handleSaveActiveArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        #if targetEnvironment(macCatalyst)
        if let zoom = activeArtworkZoom() {
            zoom.macSaveCommand()
            return
        }
        #endif
        activeArtworkPager()?.saveActiveArtworkCommand()
    }

    @objc private func handleToggleBookmarkActiveArtworkCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        #if targetEnvironment(macCatalyst)
        if let zoom = activeArtworkZoom() {
            zoom.macToggleBookmarkCommand()
            return
        }
        #endif
        activeArtworkPager()?.toggleBookmarkActiveArtworkCommand()
    }

    @objc private func handleDismissPagerCommand() {
        guard !SceneDelegate.isAnySceneLocked else { return }
        #if targetEnvironment(macCatalyst)
        if let zoom = activeArtworkZoom() {
            zoom.macDismissCommand()
            return
        }
        #endif
        activeArtworkPager()?.dismissPagerCommand()
    }
}
