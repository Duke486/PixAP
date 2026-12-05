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
    private var accountObserver: NSObjectProtocol?
    private var pendingLaunchURLs: [URL] = []
    private var isShowingRootOOBE = false
    private var statsSessionStartedAt: Date?
    private var statsSessionAccountKey: String?

    deinit {
        if let demoObserver {
            NotificationCenter.default.removeObserver(demoObserver)
        }
        if let settingsObserver {
            NotificationCenter.default.removeObserver(settingsObserver)
        }
        if let accountObserver {
            NotificationCenter.default.removeObserver(accountObserver)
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
                self.endStatsSessionIfActive()
                NovelPresenter.shared.dismissIfPresented()
                PixAPRuntime.resetShared(demoMode: enabled)
                UpdateManager.shared.resetForRuntimeSwitch()
                MacFinderSaveManager.shared.syncDownloadManagerHook()
                self.dismissAppLockOverlay(animated: false)
                self.installInitialRoot(in: win, animated: true)
            }
        }

        accountObserver = NotificationCenter.default.addObserver(
            forName: .pixapAccountDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.endStatsSessionIfActive()
                self.beginStatsSessionIfEligible()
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
                if PixAPRuntime.shared.settings.browsingStatsEnabled {
                    self.beginStatsSessionIfEligible()
                } else {
                    self.endStatsSessionIfActive()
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

    // 用户决策：按页记录每个 OOBE 页完成状态，升级后若存在未完成的新增 OOBE 页，启动时立即展示未完成页。
    private func shouldLaunchDirectlyIntoOOBE() -> Bool {
        let runtime = PixAPRuntime.shared
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if let preview = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] {
            if runtime.isDemoMode {
                return preview == "oobe_root"
            }
            return !runtime.settings.pendingOOBESteps.isEmpty
        }
        #endif
        return !runtime.isDemoMode && !runtime.settings.pendingOOBESteps.isEmpty
    }

    private func installInitialRoot(in window: UIWindow, animated: Bool) {
        let needsOOBE = shouldLaunchDirectlyIntoOOBE()
        isShowingRootOOBE = needsOOBE
        let shell: UIViewController = UIDevice.current.isPadOrMac
            ? PadRailShellController()
            : PhoneTabShellController()
        applyWindowAppearance(to: window)
        setRootViewController(shell, in: window, animated: animated)
        if needsOOBE {
            presentMandatoryOOBEModal(from: shell)
        } else {
            beginStatsSessionIfEligible()
        }
    }

    // 用户决策：OOBE 采用 Apple 原生自下向上模态弹出（iPhone 全屏上升、iPad/Mac 居中弹窗+背景暗化），
    // 非预览模式下点击空白处与手势下滑均不可关闭，未完成前无法使用 App。
    private func presentMandatoryOOBEModal(from shell: UIViewController) {
        isShowingRootOOBE = true
        let steps: [OOBEStep]
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if PixAPRuntime.shared.isDemoMode,
           ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "oobe_root" {
            let env = ProcessInfo.processInfo.environment
            if env["PIXAP_DEMO_OOBE_UPGRADE_ONLY"] == "1" || env["PIXAP_DEMO_OOBE_MODE"] == "upgrade" {
                steps = [.browsingStats]
            } else {
                steps = OOBEStep.allCases
            }
        } else {
            let pending = PixAPRuntime.shared.settings.pendingOOBESteps
            steps = pending.isEmpty ? OOBEStep.allCases : pending
        }
        #else
        let pending = PixAPRuntime.shared.settings.pendingOOBESteps
        steps = pending.isEmpty ? OOBEStep.allCases : pending
        #endif

        let oobe = NativeOOBEViewController(steps: steps, dryRun: false) { [weak self, weak shell] in
            guard let self else { return }
            self.isShowingRootOOBE = false
            shell?.dismiss(animated: true) { [weak self] in
                guard let self else { return }
                self.beginStatsSessionIfEligible()
                self.flushPendingLaunchURLsIfNeeded()
            }
        }

        // Wait until `shell`'s view is attached to a live key window before presenting,
        // preventing UIKit from silently dropping `present(_:animated:)` during cold launch.
        // Hold `oobe` strongly across retries until UIKit actually presents it.
        attemptPresentMandatoryOOBEModal(oobe, from: shell, attempt: 0)
    }

    private func attemptPresentMandatoryOOBEModal(
        _ oobe: NativeOOBEViewController,
        from shell: UIViewController,
        attempt: Int
    ) {
        guard isShowingRootOOBE else { return }
        guard attempt < 25 else { return }

        let delay: TimeInterval = attempt == 0 ? 0.12 : 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak shell] in
            guard let self, self.isShowingRootOOBE, let shell else { return }
            if oobe.presentingViewController != nil {
                return
            }
            guard shell.viewIfLoaded?.window != nil,
                  shell.presentedViewController == nil,
                  !shell.isBeingPresented,
                  !shell.isBeingDismissed else {
                self.attemptPresentMandatoryOOBEModal(oobe, from: shell, attempt: attempt + 1)
                return
            }
            shell.present(oobe, animated: true)

            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            if PixAPRuntime.shared.isDemoMode,
               ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "oobe_root" {
                self.applySimulatorOOBEDemoScript(to: oobe)
            }
            #endif
        }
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
        if let targetStep, targetStep >= 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak controller] in
                guard let controller else { return }
                while controller.model.step < min(targetStep, controller.model.steps.count - 1) {
                    controller.model.advance()
                }
            }
        }
        if autoComplete {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) { [weak controller] in
                guard let controller else { return }
                while !controller.model.isLastStep {
                    controller.model.advance()
                }
                controller.model.advance()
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
        endStatsSessionIfActive()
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
        endStatsSessionIfActive()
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
        } else {
            beginStatsSessionIfEligible()
        }
    }

    // MARK: - Foreground Usage Duration Tracking (Pure Local, Opt-In)

    private func beginStatsSessionIfEligible() {
        guard PixAPRuntime.shared.settings.browsingStatsEnabled,
              !isShowingRootOOBE,
              appLockOverlay == nil,
              statsSessionStartedAt == nil else {
            return
        }
        guard window?.windowScene?.activationState == .foregroundActive || window != nil else {
            return
        }
        let start = Date()
        statsSessionStartedAt = start
        Task { @MainActor [weak self] in
            let key = await PixAPRuntime.shared.currentStatsAccountKey()
            guard let self, self.statsSessionStartedAt == start else { return }
            self.statsSessionAccountKey = key
        }
    }

    private func endStatsSessionIfActive() {
        guard let start = statsSessionStartedAt else { return }
        let accountKey = statsSessionAccountKey
        statsSessionStartedAt = nil
        statsSessionAccountKey = nil
        PixAPRuntime.shared.recordStatsUsageSession(
            startedAt: start,
            endedAt: Date(),
            accountKeyOverride: accountKey
        )
    }

    // MARK: - Global App Lock Overlay

    private func presentAppLockOverlay(in win: UIWindow, autoTriggerBiometrics: Bool) {
        endStatsSessionIfActive()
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
        beginStatsSessionIfEligible()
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
