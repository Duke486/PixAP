import PixAPCore
import UIKit

/// Pure-Swift `UIWindowSceneDelegate` constructing the native `PadRailShellController` /
/// `PhoneTabShellController` directly on frame 0 with ZERO `FlutterEngine` cold-boot!
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var privacyCovers: [UIView] = []
    private var demoObserver: NSObjectProtocol?

    deinit {
        if let demoObserver {
            NotificationCenter.default.removeObserver(demoObserver)
        }
    }

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        #if targetEnvironment(macCatalyst)
        windowScene.title = "PixAP"
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 820, height: 620)
        if let titlebar = windowScene.titlebar {
            titlebar.titleVisibility = .hidden
            titlebar.toolbar = nil
        }
        #endif

        let win = UIWindow(windowScene: windowScene)
        self.window = win
        installRootShell(in: win, animated: false)
        win.makeKeyAndVisible()

        demoObserver = NotificationCenter.default.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let enabled = (note.object as? Bool) ?? AppSettingsStore.isDemoModeEnabled()
            MainActor.assumeIsolated {
                guard let self, let win = self.window else { return }
                LazyFlutterNovelPresenter.shared.dismissIfPresented()
                PixAPRuntime.resetShared(demoMode: enabled)
                MacFinderSaveManager.shared.syncDownloadManagerHook()
                self.installRootShell(in: win, animated: true)
            }
        }

        // Route any launch URLs / Universal Links after the root shell finishes mounting.
        let launchURLs = connectionOptions.urlContexts.map(\.url)
        let webURLs = connectionOptions.userActivities
            .filter { $0.activityType == NSUserActivityTypeBrowsingWeb }
            .compactMap(\.webpageURL)
        let pending = launchURLs + webURLs
        if !pending.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                for url in pending {
                    DeepLinkRouter.handle(url: url)
                }
            }
        }
    }

    private func installRootShell(in window: UIWindow, animated: Bool) {
        let shell: UIViewController = UIDevice.current.isPadOrMac
            ? PadRailShellController()
            : PhoneTabShellController()
        let style: UIUserInterfaceStyle
        switch PixAPRuntime.shared.settings.themeMode {
        case 1: style = .light
        case 2: style = .dark
        default: style = .unspecified
        }
        window.overrideUserInterfaceStyle = style
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(
                with: window,
                duration: 0.28,
                options: [.transitionCrossDissolve, .allowAnimatedContent]
            ) {
                window.rootViewController = shell
            }
        } else {
            window.rootViewController = shell
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            DeepLinkRouter.handle(url: context.url)
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return }
        DeepLinkRouter.handle(url: url)
    }

    func sceneWillResignActive(_ scene: UIScene) {
        guard PixAPRuntime.shared.settings.nsfwAppSwitcherMask,
              let windowScene = scene as? UIWindowScene, privacyCovers.isEmpty else { return }
        for window in windowScene.windows where !window.isHidden {
            let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
            privacyCovers.append(cover)
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        privacyCovers.forEach { $0.removeFromSuperview() }
        privacyCovers.removeAll()
    }

    #if !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    func preferredWindowingControlStyle(for windowScene: UIWindowScene) -> UIWindowScene.WindowingControlStyle {
        .minimal
    }
    #endif
}
