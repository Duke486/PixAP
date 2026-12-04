import LocalAuthentication
import PixAPCore
import UIKit

/// Pure-Swift `UIWindowSceneDelegate` constructing the native `PadRailShellController` /
/// `PhoneTabShellController` directly on frame 0 with ZERO `FlutterEngine` cold-boot!
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var privacyCovers: [UIView] = []
    private var appLockOverlay: AppLockOverlayView?
    private var lastBackgroundedAt: Date?
    private var isAppUnlockedForCurrentLaunch = false
    private var isAuthenticatingAppLock = false
    private var demoObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var pendingLaunchURLs: [URL] = []
    private var isShowingRootOOBE = false

    deinit {
        if let demoObserver {
            NotificationCenter.default.removeObserver(demoObserver)
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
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
        win.backgroundColor = .pixapGroupedBackground
        self.window = win
        installInitialRoot(in: win, animated: false)
        win.makeKeyAndVisible()

        // Enforce Global App Lock on cold launch when enabled (bypassed if simulator automated preview specifies a demo page).
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        let isPreviewLaunch = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil
        #else
        let isPreviewLaunch = false
        #endif
        if PixAPRuntime.shared.settings.appLockEnabled && !isPreviewLaunch {
            isAppUnlockedForCurrentLaunch = false
            presentAppLockOverlay(in: win, autoTriggerBiometrics: true)
        } else {
            isAppUnlockedForCurrentLaunch = true
        }

        demoObserver = NotificationCenter.default.addObserver(
            forName: .pixapDemoModeRestartRequested,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let enabled = (note.object as? Bool) ?? AppSettingsStore.isDemoModeEnabled()
            MainActor.assumeIsolated {
                guard let self, let win = self.window else { return }
                NovelPresenter.shared.dismissIfPresented()
                PixAPRuntime.resetShared(demoMode: enabled)
                UpdateManager.shared.resetForRuntimeSwitch()
                MacFinderSaveManager.shared.syncDownloadManagerHook()
                self.dismissAppLockOverlay(animated: false)
                self.installInitialRoot(in: win, animated: true)
            }
        }

        settingsObserver = NotificationCenter.default.addObserver(
            forName: .pixapSettingsDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let win = self.window else { return }
                win.backgroundColor = .pixapGroupedBackground
                let category = AppSettingsStore.changeCategory(from: note)
                if category.contains(.appearance) {
                    self.applyWindowAppearance(to: win)
                }
                if category.contains(.language) {
                    UIMenuSystem.main.setNeedsRebuild()
                }
                if !PixAPRuntime.shared.settings.appLockEnabled {
                    self.dismissAppLockOverlay(animated: true)
                }
            }
        }

        // Route any launch URLs / Universal Links after the root shell finishes mounting
        // (queued until completion if launching directly into first-run OOBE).
        let launchURLs = connectionOptions.urlContexts.map(\.url)
        let webURLs = connectionOptions.userActivities
            .filter { $0.activityType == NSUserActivityTypeBrowsingWeb }
            .compactMap(\.webpageURL)
        pendingLaunchURLs.append(contentsOf: launchURLs + webURLs)
        if !isShowingRootOOBE {
            flushPendingLaunchURLsIfNeeded()
        }
    }

    private func shouldLaunchDirectlyIntoOOBE() -> Bool {
        let runtime = PixAPRuntime.shared
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if let preview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] {
            if runtime.isDemoMode {
                return preview == "oobe_root"
            }
            return !runtime.settings.guideCompleted
        }
        #endif
        return !runtime.isDemoMode && !runtime.settings.guideCompleted
    }

    private func installInitialRoot(in window: UIWindow, animated: Bool) {
        if shouldLaunchDirectlyIntoOOBE() {
            installRootOOBE(in: window, animated: animated)
        } else {
            installRootShell(in: window, animated: animated)
        }
    }

    // 用户决策：首次启动未完成 OOBE 时直接以 OOBE 作为根视图进入，完成后再切换至主界面壳层，避免先展示首页再弹出 OOBE。
    private func installRootOOBE(in window: UIWindow, animated: Bool) {
        isShowingRootOOBE = true
        let oobe = NativeOOBEViewController(dryRun: false, isRootPresentation: true) { [weak self, weak window] in
            guard let self, let window else { return }
            self.isShowingRootOOBE = false
            self.installRootShell(in: window, animated: true)
            self.flushPendingLaunchURLsIfNeeded()
        }
        applyWindowAppearance(to: window)
        setRootViewController(oobe, in: window, animated: animated)

        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if PixAPRuntime.shared.isDemoMode,
           ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "oobe_root" {
            applySimulatorOOBEDemoScript(to: oobe)
        }
        #endif
    }

    private func installRootShell(in window: UIWindow, animated: Bool) {
        isShowingRootOOBE = false
        let shell: UIViewController = UIDevice.current.isPadOrMac
            ? PadRailShellController()
            : PhoneTabShellController()
        applyWindowAppearance(to: window)
        setRootViewController(shell, in: window, animated: animated)
    }

    private func applyWindowAppearance(to window: UIWindow) {
        let settings = PixAPRuntime.shared.settings
        let style: UIUserInterfaceStyle
        switch settings.themeMode {
        case 1: style = .light
        case 2: style = .dark
        default: style = .unspecified
        }
        window.overrideUserInterfaceStyle = style
        let rgb = UInt32(truncatingIfNeeded: settings.seedColorARGB)
        window.tintColor = UIColor(
            red: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )
    }

    private func setRootViewController(_ controller: UIViewController, in window: UIWindow, animated: Bool) {
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(
                with: window,
                duration: 0.28,
                options: [.transitionCrossDissolve, .allowAnimatedContent]
            ) {
                window.rootViewController = controller
            }
        } else {
            window.rootViewController = controller
        }
    }

    private func flushPendingLaunchURLsIfNeeded() {
        guard !pendingLaunchURLs.isEmpty else { return }
        let pending = pendingLaunchURLs
        pendingLaunchURLs.removeAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            for url in pending {
                DeepLinkRouter.handle(url: url)
            }
        }
    }

    #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
    private func applySimulatorOOBEDemoScript(to controller: NativeOOBEViewController) {
        let env = ProcessInfo.processInfo.environment
        let selectLang = env["PIXAP_DEMO_OOBE_SELECT_LANG"].flatMap(Int.init)
        let targetStep = env["PIXAP_DEMO_OOBE_STEP"].flatMap(Int.init)
        let autoComplete = env["PIXAP_DEMO_OOBE_COMPLETE"] == "1"

        if let selectLang {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak controller] in
                controller?.model.selectLanguage(selectLang)
            }
        }
        if targetStep == 1 || autoComplete {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak controller] in
                if controller?.model.step == 0 {
                    controller?.model.advance()
                }
            }
        }
        if autoComplete {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak controller] in
                if controller?.model.step == 1 {
                    controller?.model.advance()
                }
            }
        }
    }
    #endif

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        for context in URLContexts {
            if isShowingRootOOBE {
                pendingLaunchURLs.append(context.url)
            } else {
                DeepLinkRouter.handle(url: context.url)
            }
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return }
        if isShowingRootOOBE {
            pendingLaunchURLs.append(url)
        } else {
            DeepLinkRouter.handle(url: url)
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        let s = PixAPRuntime.shared.settings
        guard (s.nsfwAppSwitcherMask || s.appLockEnabled),
              let windowScene = scene as? UIWindowScene, privacyCovers.isEmpty else { return }
        for window in windowScene.windows where !window.isHidden {
            let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            window.addSubview(cover)
            privacyCovers.append(cover)
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        lastBackgroundedAt = Date()
        Task(priority: .utility) {
            await TranslationCacheStore.shared.flushPendingAccessTouchesNow()
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        UpdateManager.shared.checkOnAppLaunchIfNeeded(isColdLaunch: false)
        let s = PixAPRuntime.shared.settings
        guard s.appLockEnabled, let win = window else { return }
        if let bg = lastBackgroundedAt {
            let elapsed = Date().timeIntervalSince(bg)
            if elapsed >= Double(s.appLockTimeoutSeconds) {
                isAppUnlockedForCurrentLaunch = false
                presentAppLockOverlay(in: win, autoTriggerBiometrics: false)
            }
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        privacyCovers.forEach { $0.removeFromSuperview() }
        privacyCovers.removeAll()
        if PixAPRuntime.shared.settings.appLockEnabled && !isAppUnlockedForCurrentLaunch,
           let win = window {
            presentAppLockOverlay(in: win, autoTriggerBiometrics: true)
        }
    }

    // MARK: - Global App Lock Overlay

    private func presentAppLockOverlay(in win: UIWindow, autoTriggerBiometrics: Bool) {
        if let existing = appLockOverlay {
            win.bringSubviewToFront(existing)
        } else {
            let overlay = AppLockOverlayView(frame: win.bounds)
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.onUnlockTapped = { [weak self] in
                self?.triggerAppUnlockAuthentication()
            }
            win.addSubview(overlay)
            appLockOverlay = overlay
        }
        if autoTriggerBiometrics {
            triggerAppUnlockAuthentication()
        }
    }

    private func dismissAppLockOverlay(animated: Bool) {
        isAppUnlockedForCurrentLaunch = true
        guard let overlay = appLockOverlay else { return }
        appLockOverlay = nil
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.24, animations: {
                overlay.alpha = 0
            }) { _ in
                overlay.removeFromSuperview()
            }
        } else {
            overlay.removeFromSuperview()
        }
    }

    private func triggerAppUnlockAuthentication() {
        guard !isAuthenticatingAppLock, appLockOverlay != nil else { return }
        let context = LAContext()
        var authError: NSError?
        let canAuth = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)

        guard canAuth else {
            #if targetEnvironment(simulator)
            if PixAPRuntime.shared.isDemoMode {
                PixAPHaptics.notification(.success)
                dismissAppLockOverlay(animated: true)
                return
            }
            #endif
            let lang = PixAPRuntime.shared.settings.language
            appLockOverlay?.setStatus(
                PixAPL10n.text("app_lock_unavailable", language: lang, fallback: "请先在系统设置中启用设备密码或面容 ID")
            )
            return
        }

        isAuthenticatingAppLock = true
        let lang = PixAPRuntime.shared.settings.language
        let reason = PixAPL10n.text("app_lock_reason", language: lang, fallback: "验证身份以解锁 PixAP")
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isAuthenticatingAppLock = false
                if success {
                    PixAPHaptics.notification(.success)
                    self.dismissAppLockOverlay(animated: true)
                } else {
                    self.appLockOverlay?.setStatus(
                        PixAPL10n.text("app_lock_failed", language: lang, fallback: "验证未通过，点击下方按钮重试")
                    )
                }
            }
        }
    }

    #if !targetEnvironment(macCatalyst)
    @available(iOS 26.0, *)
    func preferredWindowingControlStyle(for windowScene: UIWindowScene) -> UIWindowScene.WindowingControlStyle {
        .minimal
    }
    #endif
}

private final class AppLockOverlayView: UIView {
    var onUnlockTapped: (() -> Void)?

    private let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let card = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let statusLabel = UILabel()
    private let unlockButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        let lang = PixAPRuntime.shared.settings.language

        backdrop.frame = bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(backdrop)

        card.layer.cornerRadius = 30
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.contentView.addSubview(stack)

        let icon = UIImageView(
            image: UIImage(
                systemName: "lock.shield.fill",
                withConfiguration: UIImage.SymbolConfiguration(pointSize: 38, weight: .semibold)
            )
        )
        icon.tintColor = .tintColor

        let title = UILabel()
        title.text = PixAPL10n.text("app_lock_locked_title", language: lang, fallback: "PixAP 已锁定")
        title.font = .systemFont(ofSize: 20, weight: .bold)
        title.textColor = .label

        statusLabel.text = PixAPL10n.text("app_lock_subtitle", language: lang, fallback: "使用面容 ID、触控 ID 或密码解锁")
        statusLabel.font = .systemFont(ofSize: 13.5)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2

        var cfg = UIButton.Configuration.prominentGlass()
        cfg.cornerStyle = .capsule
        cfg.title = PixAPL10n.text("app_lock_unlock", language: lang, fallback: "立即解锁")
        cfg.image = UIImage(systemName: "faceid", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        cfg.imagePadding = 8
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 26, bottom: 12, trailing: 26)
        unlockButton.configuration = cfg
        unlockButton.applyLiquidGlassButtonStyle()
        unlockButton.addTarget(self, action: #selector(handleUnlock), for: .touchUpInside)

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(statusLabel)
        stack.setCustomSpacing(20, after: statusLabel)
        stack.addArrangedSubview(unlockButton)

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),

            stack.topAnchor.constraint(equalTo: card.contentView.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: card.contentView.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.contentView.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: card.contentView.bottomAnchor, constant: -26),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setStatus(_ message: String) {
        statusLabel.text = message
    }

    @objc private func handleUnlock() {
        onUnlockTapped?()
    }
}
