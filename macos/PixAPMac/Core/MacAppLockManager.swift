import AppKit
import Foundation
import LocalAuthentication
import PixAPCore

/// Manages macOS Touch ID / login password authentication for both global App Lock
/// and the dedicated History & Statistics privacy lock.
@MainActor
final class MacAppLockManager: ObservableObject {
    @Published private(set) var isAppLocked: Bool = false
    @Published private(set) var isHistoryStatsUnlocked: Bool = false
    @Published private(set) var isAuthenticating: Bool = false
    @Published private(set) var lastAuthError: String?

    private var resignedAt: Date?
    private var authEpoch: UInt64 = 0
    private var defaultCenterObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private let settingsProvider: () -> AppSettingsStore

    init(settingsProvider: @escaping () -> AppSettingsStore) {
        self.settingsProvider = settingsProvider
        let settings = settingsProvider()
        // Fail-closed whenever App Lock is enabled (never bypass if Touch ID / LAContext is transiently unavailable).
        self.isAppLocked = !settings.isDemoMode && settings.appLockEnabled

        defaultCenterObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleAppDidResignActive()
                }
            }
        )

        defaultCenterObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleAppDidHide()
                }
            }
        )

        defaultCenterObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleAppDidBecomeActive()
                }
            }
        )

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification,
        ] {
            workspaceObservers.append(
                workspaceCenter.addObserver(
                    forName: name,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.lockImmediatelyIfEnabled()
                    }
                }
            )
        }

        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.sessionDidBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { _ in
                PixAPKeychainSupport.clearSessionDeferredMigrationCache()
            }
        )

        distributedObservers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.lockImmediatelyIfEnabled()
                }
            }
        )

        distributedObservers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { _ in
                PixAPKeychainSupport.clearSessionDeferredMigrationCache()
            }
        )
    }

    deinit {
        for observer in defaultCenterObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            workspaceCenter.removeObserver(observer)
        }
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distributedCenter.removeObserver(observer)
        }
    }

    static func canEvaluateDeviceOwnerAuth() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func syncWithSettings(_ settings: AppSettingsStore) {
        if settings.isDemoMode || !settings.appLockEnabled {
            authEpoch &+= 1
            isAppLocked = false
        }
        if settings.isDemoMode || !settings.historyStatsLockEnabled {
            authEpoch &+= 1
            isHistoryStatsUnlocked = false
        }
    }

    // 用户决策：偏好设置→隐私与安全→应用锁下方提供「历史与统计锁」（默认开启），开启时离开历史/统计页或退后台立即重锁；演示模式永不锁定。
    func handleSectionChange(to section: MacSidebarSection) {
        if section != .history && section != .stats {
            authEpoch &+= 1
            isHistoryStatsUnlocked = false
        }
    }

    func requiresHistoryStatsUnlock(for section: MacSidebarSection, settings: AppSettingsStore) -> Bool {
        guard !settings.isDemoMode else { return false }
        guard section == .history || section == .stats else { return false }
        guard settings.historyStatsLockEnabled else { return false }
        return !isHistoryStatsUnlocked
    }

    func unlockApp(language: AppLanguage) {
        guard !isAuthenticating else { return }
        let reason = PixAPL10n.text(
            "app_lock_auth_reason",
            language: language,
            fallback: "验证身份以解锁 PixAP"
        )
        authenticate(reason: reason) { [weak self] success in
            if success {
                self?.isAppLocked = false
                self?.lastAuthError = nil
            }
        }
    }

    func unlockHistoryStats(language: AppLanguage) {
        guard !isAuthenticating else { return }
        let reason = PixAPL10n.text(
            "history_stats_lock_auth_reason",
            language: language,
            fallback: "验证身份以查看浏览历史与统计"
        )
        authenticate(reason: reason) { [weak self] success in
            if success {
                self?.isHistoryStatsUnlocked = true
                self?.lastAuthError = nil
            }
        }
    }

    // MARK: - Lifecycle & LocalAuthentication

    private func handleAppDidResignActive() {
        authEpoch &+= 1
        if resignedAt == nil {
            resignedAt = Date()
        }
        isHistoryStatsUnlocked = false
        let settings = settingsProvider()
        if !settings.isDemoMode, settings.appLockEnabled, settings.appLockTimeoutSeconds == 0 {
            isAppLocked = true
        }
    }

    private func handleAppDidHide() {
        handleAppDidResignActive()
    }

    private func lockImmediatelyIfEnabled() {
        authEpoch &+= 1
        isHistoryStatsUnlocked = false
        resignedAt = nil
        let settings = settingsProvider()
        guard !settings.isDemoMode, settings.appLockEnabled else {
            return
        }
        isAppLocked = true
    }

    private func handleAppDidBecomeActive() {
        let settings = settingsProvider()
        guard !settings.isDemoMode, settings.appLockEnabled else {
            isAppLocked = false
            resignedAt = nil
            return
        }
        if let resignedAt {
            let elapsed = Date().timeIntervalSince(resignedAt)
            if elapsed >= Double(settings.appLockTimeoutSeconds) {
                authEpoch &+= 1
                isAppLocked = true
            }
        }
        resignedAt = nil
    }

    private func authenticate(reason: String, completion: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        var canEvalError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &canEvalError) else {
            // Fail-closed: never unlock when authentication policy evaluation is temporarily unavailable.
            lastAuthError = canEvalError?.localizedDescription
                ?? PixAPL10n.text("app_lock_unavailable", language: settingsProvider().language, fallback: "当前无法验证系统身份，请重试")
            completion(false)
            return
        }

        let capturedEpoch = authEpoch
        isAuthenticating = true
        lastAuthError = nil
        Task {
            do {
                let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                await MainActor.run {
                    self.isAuthenticating = false
                    guard self.authEpoch == capturedEpoch else {
                        completion(false)
                        return
                    }
                    completion(ok)
                }
            } catch {
                await MainActor.run {
                    self.isAuthenticating = false
                    guard self.authEpoch == capturedEpoch else {
                        completion(false)
                        return
                    }
                    let nsError = error as NSError
                    if nsError.code != LAError.userCancel.rawValue && nsError.code != LAError.appCancel.rawValue {
                        self.lastAuthError = error.localizedDescription
                    }
                    completion(false)
                }
            }
        }
    }
}
