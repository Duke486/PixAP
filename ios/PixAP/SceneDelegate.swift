import LocalAuthentication
#if targetEnvironment(macCatalyst)
import PhotosUI
#endif
import PixAPCore
import UIKit

extension Notification.Name {
    static let pixapOOBEDidComplete = Notification.Name("com.duke486.pixap.oobeDidComplete")
}

/// Pure-Swift `UIWindowSceneDelegate` constructing the native `PadRailShellController` /
/// `PhoneTabShellController` directly on frame 0 with ZERO `FlutterEngine` cold-boot!
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    private struct WeakDelegateBox {
        weak var value: SceneDelegate?
    }

    @MainActor private static var trackedDelegates: [WeakDelegateBox] = []

    @MainActor
    private static func registerDelegate(_ delegate: SceneDelegate) {
        trackedDelegates.removeAll { $0.value == nil || $0.value === delegate }
        trackedDelegates.append(WeakDelegateBox(value: delegate))
    }

    @MainActor
    private static func unregisterDelegate(_ delegate: SceneDelegate) {
        trackedDelegates.removeAll { $0.value == nil || $0.value === delegate }
    }

    /// True if any connected scene is currently protected by the global App Lock.
    @MainActor
    static var isAnySceneLocked: Bool {
        if trackedDelegates.contains(where: { $0.value?.isAppLocked == true }) {
            return true
        }
        return UIApplication.shared.connectedScenes.contains {
            ($0.delegate as? SceneDelegate)?.isAppLocked == true
        }
    }

    /// True while a scene has pending mandatory OOBE steps that are currently presented or awaiting presentation
    /// (including deferred behind App Lock), allowing feed controllers to defer initial requests until OOBE completes.
    @MainActor
    static var isAwaitingMandatoryOOBE: Bool {
        if trackedDelegates.contains(where: { $0.value?.isShowingRootOOBE == true }) {
            return true
        }
        return UIApplication.shared.connectedScenes.contains {
            ($0.delegate as? SceneDelegate)?.isShowingRootOOBE == true
        }
    }

    var window: UIWindow?
    private var privacyCovers: [UIView] = []
    private var appLockWindow: UIWindow?
    private var appLockOverlay: AppLockOverlayView?
    private var lastBackgroundedUptime: TimeInterval?
    #if targetEnvironment(macCatalyst)
    private var lastResignedActiveUptime: TimeInterval?
    #endif
    private var isAppUnlockedForCurrentLaunch = false
    private var isAuthenticatingAppLock = false
    private var hasAutoPromptedBiometricsForCurrentLock = false
    private var demoObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var accountObserver: NSObjectProtocol?
    private var pendingLaunchURLs: [URL] = []
    private var isShowingRootOOBE = false
    private var pendingOOBEAfterUnlock = false
    private var rootInstallGeneration: Int = 0
    private var statsSessionStartedAt: Date?
    private var statsSessionAccountKey: String?

    @MainActor
    var isAppLocked: Bool {
        (!PixAPRuntime.shared.isDemoMode && PixAPRuntime.shared.settings.appLockEnabled && !isAppUnlockedForCurrentLaunch) || appLockWindow != nil
    }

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
        Self.registerDelegate(self)

        #if targetEnvironment(macCatalyst)
        windowScene.title = "PixAP"
        windowScene.sizeRestrictions?.minimumSize = CGSize(width: 680, height: 560)
        if let titlebar = windowScene.titlebar {
            titlebar.titleVisibility = .hidden
            titlebar.toolbar = nil
            titlebar.separatorStyle = .none
        }
        #endif

        // Enforce Global App Lock on cold launch when enabled (bypassed if simulator automated preview specifies a demo page).
        // Resolve lock state BEFORE mounting the root shell so OOBE presentation and stats tracking respect the lock state.
        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        let isPreviewLaunch = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] != nil
        #else
        let isPreviewLaunch = false
        #endif
        let shouldLockOnLaunch = !PixAPRuntime.shared.isDemoMode && PixAPRuntime.shared.settings.appLockEnabled && !isPreviewLaunch
        isAppUnlockedForCurrentLaunch = !shouldLockOnLaunch
        hasAutoPromptedBiometricsForCurrentLock = false

        let win = UIWindow(windowScene: windowScene)
        win.backgroundColor = .pixapGroupedBackground
        self.window = win
        installInitialRoot(in: win, animated: false)
        win.makeKeyAndVisible()

        if shouldLockOnLaunch {
            presentAppLockOverlay(in: windowScene, autoTriggerBiometrics: true)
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
                Task { await NativeCoreService.shared.wireDownloadMetadataProvider(on: PixAPRuntime.shared) }
                self.pendingOOBEAfterUnlock = false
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
                let rt = PixAPRuntime.shared
                if !rt.isDemoMode {
                    let latestScope = rt.auth.activeScopeSnapshot
                    Task {
                        await rt.widgetPublisher.handleAccountDidChange(newScope: latestScope)
                    }
                }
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
                    if let lockWin = self.appLockWindow {
                        self.applyWindowAppearance(to: lockWin)
                    }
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
        // (queued until unlocked AND mandatory OOBE completes).
        let launchURLs = connectionOptions.urlContexts.map(\.url)
        let webURLs = connectionOptions.userActivities
            .filter { $0.activityType == NSUserActivityTypeBrowsingWeb }
            .compactMap(\.webpageURL)
        pendingLaunchURLs.append(contentsOf: launchURLs + webURLs)
        if !isAppLocked && !isShowingRootOOBE {
            flushPendingLaunchURLsIfNeeded()
        }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        endStatsSessionIfActive()
        #if targetEnvironment(macCatalyst)
        lastResignedActiveUptime = nil
        #endif
        appLockWindow?.isHidden = true
        appLockWindow?.rootViewController = nil
        appLockWindow = nil
        appLockOverlay = nil
        Self.unregisterDelegate(self)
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
        rootInstallGeneration &+= 1
        let needsOOBE = shouldLaunchDirectlyIntoOOBE()
        isShowingRootOOBE = needsOOBE
        pendingOOBEAfterUnlock = needsOOBE && isAppLocked

        // 用户决策：统一使用 PadRailShellController 作为壳层（继承自 PhoneTabShellController），
        // 普通 iPhone 与折叠屏外屏懒加载不挂载侧栏零额外开销；iPad / Mac 及 iPhone Duo 展开内屏实时切换为完整左侧液态玻璃悬浮 Rail。
        let shell: UIViewController = PadRailShellController()
        applyWindowAppearance(to: window)
        setRootViewController(shell, in: window, animated: animated)
        if needsOOBE {
            if !isAppLocked {
                presentMandatoryOOBEModal(from: shell)
            }
        } else if !isAppLocked {
            beginStatsSessionIfEligible()
        }
    }

    // 用户决策：OOBE 采用 Apple 原生自下向上模态弹出（iPhone 全屏上升、iPad/Mac 居中弹窗+背景暗化），
    // 非预览模式下点击空白处与手势下滑均不可关闭，未完成前无法使用 App。
    private func presentMandatoryOOBEModal(from shell: UIViewController) {
        if isAppLocked {
            isShowingRootOOBE = true
            pendingOOBEAfterUnlock = true
            return
        }
        isShowingRootOOBE = true
        pendingOOBEAfterUnlock = false
        let generation = rootInstallGeneration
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
            self.pendingOOBEAfterUnlock = false
            let finishOOBE = { [weak self, weak shell] in
                guard let self else { return }
                // iPad/Mac `.formSheet` dismissal does not trigger `viewDidAppear` on the underlying shell,
                // so proactively apply settings and notify feed controllers to refresh immediately.
                (shell as? PhoneTabShellController)?.applySettingsFromCore()
                NotificationCenter.default.post(name: .pixapOOBEDidComplete, object: nil)
                self.beginStatsSessionIfEligible()
                self.flushPendingLaunchURLsIfNeeded()
            }
            if let shell, shell.presentedViewController != nil {
                shell.dismiss(animated: true) {
                    finishOOBE()
                }
            } else {
                finishOOBE()
            }
        }

        // Wait until `shell`'s view is attached to a live key window before presenting,
        // preventing UIKit from silently dropping `present(_:animated:)` during cold launch.
        // Hold `oobe` strongly across retries until UIKit actually presents it.
        attemptPresentMandatoryOOBEModal(oobe, from: shell, generation: generation, attempt: 0)
    }

    private func attemptPresentMandatoryOOBEModal(
        _ oobe: NativeOOBEViewController,
        from shell: UIViewController,
        generation: Int,
        attempt: Int
    ) {
        guard isShowingRootOOBE, generation == rootInstallGeneration else { return }
        if isAppLocked {
            pendingOOBEAfterUnlock = true
            return
        }
        guard attempt < 25 else {
            // Avoid permanently wedging stats sessions and pending deep links if presentation never became possible.
            isShowingRootOOBE = false
            pendingOOBEAfterUnlock = false
            (shell as? PhoneTabShellController)?.applySettingsFromCore()
            NotificationCenter.default.post(name: .pixapOOBEDidComplete, object: nil)
            beginStatsSessionIfEligible()
            flushPendingLaunchURLsIfNeeded()
            return
        }

        let delay: TimeInterval = 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak shell] in
            guard let self, self.isShowingRootOOBE, generation == self.rootInstallGeneration else { return }
            guard let shell else {
                self.isShowingRootOOBE = false
                self.pendingOOBEAfterUnlock = false
                NotificationCenter.default.post(name: .pixapOOBEDidComplete, object: nil)
                self.beginStatsSessionIfEligible()
                self.flushPendingLaunchURLsIfNeeded()
                return
            }
            if self.isAppLocked {
                self.pendingOOBEAfterUnlock = true
                return
            }
            if oobe.presentingViewController != nil {
                return
            }
            guard shell.viewIfLoaded?.window != nil,
                  shell.presentedViewController == nil,
                  !shell.isBeingPresented,
                  !shell.isBeingDismissed else {
                self.attemptPresentMandatoryOOBEModal(oobe, from: shell, generation: generation, attempt: attempt + 1)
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
        guard !isAppLocked, !isShowingRootOOBE, !pendingLaunchURLs.isEmpty else { return }
        let pending = pendingLaunchURLs
        pendingLaunchURLs.removeAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            if self.isAppLocked || self.isShowingRootOOBE {
                self.pendingLaunchURLs.insert(contentsOf: pending, at: 0)
                return
            }
            for url in pending {
                _ = DeepLinkRouter.handle(url: url)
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
            if isAppLocked || isShowingRootOOBE {
                pendingLaunchURLs.append(context.url)
            } else {
                _ = DeepLinkRouter.handle(url: context.url)
            }
        }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb,
              let url = userActivity.webpageURL else { return }
        if isAppLocked || isShowingRootOOBE {
            pendingLaunchURLs.append(url)
        } else {
            _ = DeepLinkRouter.handle(url: url)
        }
    }

    #if targetEnvironment(macCatalyst)
    @MainActor
    private func hasActiveSystemPanelPresented() -> Bool {
        guard var top = window?.rootViewController else { return false }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
            if top is UIDocumentPickerViewController
                || top is PHPickerViewController
                || top is UIActivityViewController {
                return true
            }
        }
        return false
    }
    #endif

    func sceneWillResignActive(_ scene: UIScene) {
        endStatsSessionIfActive()
        // Never stack a redundant privacy cover while the system Face ID / Touch ID prompt is presenting.
        guard !isAuthenticatingAppLock else { return }
        let s = PixAPRuntime.shared.settings
        #if targetEnvironment(macCatalyst)
        if s.appLockEnabled && !isAppLocked && !hasActiveSystemPanelPresented() {
            lastResignedActiveUptime = ProcessInfo.processInfo.systemUptime
        }
        let shouldMaskOnResign = false
        #else
        let shouldMaskOnResign = s.nsfwAppSwitcherMask || s.appLockEnabled
        #endif
        guard shouldMaskOnResign,
              let windowScene = scene as? UIWindowScene, privacyCovers.isEmpty else { return }
        for window in windowScene.windows where !window.isHidden && window !== appLockWindow {
            // Use thick material + high-opacity veil so high-contrast NSFW contours cannot bleed through the App Switcher.
            let cover = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let opaqueVeil = UIView(frame: cover.bounds)
            opaqueVeil.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            opaqueVeil.backgroundColor = UIColor.pixapGroupedBackground.withAlphaComponent(0.72)
            cover.contentView.addSubview(opaqueVeil)
            window.addSubview(cover)
            privacyCovers.append(cover)
        }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        endStatsSessionIfActive()
        lastBackgroundedUptime = ProcessInfo.processInfo.systemUptime
        Task(priority: .utility) {
            await TranslationCacheStore.shared.flushPendingAccessTouchesNow()
        }
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        Task {
            _ = await PixAPRuntime.shared.auth.recoverAccountsIfUnreadable()
        }
        UpdateManager.shared.checkOnAppLaunchIfNeeded(isColdLaunch: false)
        let s = PixAPRuntime.shared.settings
        defer { lastBackgroundedUptime = nil }
        guard s.appLockEnabled, let windowScene = scene as? UIWindowScene else { return }
        if let bgUptime = lastBackgroundedUptime {
            let elapsed = max(0, ProcessInfo.processInfo.systemUptime - bgUptime)
            if elapsed >= Double(s.appLockTimeoutSeconds) {
                isAppUnlockedForCurrentLaunch = false
                hasAutoPromptedBiometricsForCurrentLock = false
                presentAppLockOverlay(in: windowScene, autoTriggerBiometrics: false)
            }
        }
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        privacyCovers.forEach { $0.removeFromSuperview() }
        privacyCovers.removeAll()
        #if targetEnvironment(macCatalyst)
        if let resignedUptime = lastResignedActiveUptime {
            lastResignedActiveUptime = nil
            let s = PixAPRuntime.shared.settings
            if s.appLockEnabled && !isAppLocked,
               let windowScene = scene as? UIWindowScene {
                let elapsed = max(0, ProcessInfo.processInfo.systemUptime - resignedUptime)
                if elapsed >= Double(s.appLockTimeoutSeconds) {
                    isAppUnlockedForCurrentLaunch = false
                    hasAutoPromptedBiometricsForCurrentLock = false
                    presentAppLockOverlay(in: windowScene, autoTriggerBiometrics: true)
                    return
                }
            }
        }
        #endif
        if isAppLocked, let windowScene = scene as? UIWindowScene {
            let shouldAutoPrompt = !hasAutoPromptedBiometricsForCurrentLock
            presentAppLockOverlay(in: windowScene, autoTriggerBiometrics: shouldAutoPrompt)
        } else {
            beginStatsSessionIfEligible()
        }
    }

    // MARK: - Foreground Usage Duration Tracking (Pure Local, Opt-In)

    private func beginStatsSessionIfEligible() {
        guard PixAPRuntime.shared.settings.browsingStatsEnabled,
              !isShowingRootOOBE,
              !isAppLocked,
              statsSessionStartedAt == nil else {
            return
        }
        guard window?.windowScene?.activationState == .foregroundActive else {
            return
        }
        let start = Date()
        statsSessionStartedAt = start
        statsSessionAccountKey = BrowsingStatsAccountScope.key(
            forUserId: PixAPRuntime.shared.auth.activeScopeSnapshot.userId
        )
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

    // MARK: - Global App Lock Overlay (Dedicated Top-Level Window)

    private func presentAppLockOverlay(in windowScene: UIWindowScene, autoTriggerBiometrics: Bool) {
        endStatsSessionIfActive()
        if let lockWin = appLockWindow {
            applyWindowAppearance(to: lockWin)
            lockWin.alpha = 1
            lockWin.isHidden = false
            lockWin.makeKeyAndVisible()
        } else {
            let lockWin = UIWindow(windowScene: windowScene)
            lockWin.windowLevel = .alert + 1
            lockWin.backgroundColor = .clear
            lockWin.accessibilityViewIsModal = true
            applyWindowAppearance(to: lockWin)

            let lockVC = AppLockRootViewController { [weak self] in
                self?.triggerAppUnlockAuthentication(isAutomatic: false)
            }
            lockWin.rootViewController = lockVC
            appLockWindow = lockWin
            appLockOverlay = lockVC.overlayView
            lockWin.makeKeyAndVisible()
            UIMenuSystem.main.setNeedsRevalidate()
        }
        if autoTriggerBiometrics && !hasAutoPromptedBiometricsForCurrentLock {
            hasAutoPromptedBiometricsForCurrentLock = true
            triggerAppUnlockAuthentication(isAutomatic: true)
        }
    }

    private func dismissAppLockOverlay(animated: Bool) {
        let wasLocked = (appLockWindow != nil) || !isAppUnlockedForCurrentLaunch
        isAppUnlockedForCurrentLaunch = true
        hasAutoPromptedBiometricsForCurrentLock = false
        #if targetEnvironment(macCatalyst)
        lastResignedActiveUptime = nil
        #endif
        let lockWin = appLockWindow
        appLockWindow = nil
        appLockOverlay = nil

        guard wasLocked else { return }

        if let mainWin = window {
            mainWin.makeKeyAndVisible()
        }
        UIMenuSystem.main.setNeedsRevalidate()

        if let lockWin {
            let teardown = {
                lockWin.isHidden = true
                lockWin.rootViewController = nil
            }
            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.24, animations: {
                    lockWin.alpha = 0
                }) { _ in
                    teardown()
                }
            } else {
                teardown()
            }
        }

        if pendingOOBEAfterUnlock {
            pendingOOBEAfterUnlock = false
            if shouldLaunchDirectlyIntoOOBE(), let shell = window?.rootViewController {
                presentMandatoryOOBEModal(from: shell)
                return
            } else {
                isShowingRootOOBE = false
            }
        }

        if !isShowingRootOOBE {
            beginStatsSessionIfEligible()
            flushPendingLaunchURLsIfNeeded()
        }
    }

    private func triggerAppUnlockAuthentication(isAutomatic: Bool) {
        guard !isAuthenticatingAppLock, appLockWindow != nil else { return }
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
                PixAPL10n.text(
                    PixAPPlatformCapabilities.appLockUnavailableKey,
                    language: lang,
                    fallback: PixAPPlatformCapabilities.appLockUnavailableFallback
                )
            )
            return
        }

        if isAutomatic {
            hasAutoPromptedBiometricsForCurrentLock = true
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

/// Dedicated root view controller hosted inside the top-level App Lock `UIWindow`
/// so status bar appearance, interface orientations, and VoiceOver modal containment stay isolated.
private final class AppLockRootViewController: UIViewController {
    let overlayView = AppLockOverlayView(frame: .zero)
    private let onUnlockTapped: () -> Void

    init(onUnlockTapped: @escaping () -> Void) {
        self.onUnlockTapped = onUnlockTapped
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var canBecomeFirstResponder: Bool { true }
    override var prefersStatusBarHidden: Bool { false }
    override var preferredStatusBarStyle: UIStatusBarStyle { .default }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        let size = view.window?.bounds.size ?? view.bounds.size
        if !UIDevice.current.isPadOrMac(for: size) {
            return PixAPRuntime.shared.settings.allowPhoneLandscape ? .allButUpsideDown : .portrait
        }
        return UIDevice.current.isNativePadOrMac ? .all : .allButUpsideDown
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true

        overlayView.frame = view.bounds
        overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlayView.accessibilityViewIsModal = true
        overlayView.onUnlockTapped = onUnlockTapped
        view.addSubview(overlayView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    #if targetEnvironment(macCatalyst)
    override var keyCommands: [UIKeyCommand]? {
        [
            UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(handleUnlockKeyCommand)),
            UIKeyCommand(input: " ", modifierFlags: [], action: #selector(handleUnlockKeyCommand)),
        ]
    }

    @objc private func handleUnlockKeyCommand() {
        onUnlockTapped()
    }
    #endif
}

private final class AppLockOverlayView: UIView {
    var onUnlockTapped: (() -> Void)?

    private let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let card = UIVisualEffectView(effect: UIGlassEffect(style: .regular))
    private let statusLabel = UILabel()
    private let unlockButton = UIButton(type: .system)

    private static func biometrySymbolName() -> String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        case .none:
            return "lock.fill"
        @unknown default:
            return "lock.fill"
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityViewIsModal = true
        let lang = PixAPRuntime.shared.settings.language

        backdrop.frame = bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(backdrop)

        // 用户决策：应用锁玻璃卡片使用现代 cornerConfiguration，内部主解锁按钮采用非玻璃 `.filled()` 消除双层玻璃嵌套。
        card.cornerConfiguration = .corners(radius: 30)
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
        title.font = UIFontMetrics(forTextStyle: .title3)
            .scaledFont(for: .systemFont(ofSize: 20, weight: .bold))
        title.adjustsFontForContentSizeCategory = true
        title.textColor = .label
        title.textAlignment = .center
        title.numberOfLines = 0

        statusLabel.text = PixAPL10n.text(
            PixAPPlatformCapabilities.appLockSubtitleKey,
            language: lang,
            fallback: PixAPPlatformCapabilities.appLockSubtitleFallback
        )
        statusLabel.font = UIFontMetrics(forTextStyle: .footnote)
            .scaledFont(for: .systemFont(ofSize: 13.5))
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0

        var cfg = UIButton.Configuration.filled()
        cfg.cornerStyle = .capsule
        cfg.title = PixAPL10n.text("app_lock_unlock", language: lang, fallback: "立即解锁")
        cfg.image = UIImage(
            systemName: Self.biometrySymbolName(),
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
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
