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
    private var resignObserver: NSObjectProtocol?
    private var becomeActiveObserver: NSObjectProtocol?
    private let settingsProvider: () -> AppSettingsStore

    init(settingsProvider: @escaping () -> AppSettingsStore) {
        self.settingsProvider = settingsProvider
        let settings = settingsProvider()
        self.isAppLocked = !settings.isDemoMode && settings.appLockEnabled && Self.canEvaluateDeviceOwnerAuth()

        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppDidResignActive()
            }
        }

        becomeActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleAppDidBecomeActive()
            }
        }
    }

    deinit {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
        }
        if let becomeActiveObserver {
            NotificationCenter.default.removeObserver(becomeActiveObserver)
        }
    }

    static func canEvaluateDeviceOwnerAuth() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    func syncWithSettings(_ settings: AppSettingsStore) {
        if settings.isDemoMode || !settings.appLockEnabled {
            isAppLocked = false
        }
        if settings.isDemoMode || !settings.historyStatsLockEnabled {
            isHistoryStatsUnlocked = false
        }
    }

    // 用户决策：偏好设置→隐私与安全→应用锁下方提供「历史与统计锁」（默认开启），开启时离开历史/统计页或退后台立即重锁；演示模式永不锁定。
    func handleSectionChange(to section: MacSidebarSection) {
        if section != .history && section != .stats {
            isHistoryStatsUnlocked = false
        }
    }

    func requiresHistoryStatsUnlock(for section: MacSidebarSection, settings: AppSettingsStore) -> Bool {
        guard !settings.isDemoMode else { return false }
        guard section == .history || section == .stats else { return false }
        guard settings.historyStatsLockEnabled else { return false }
        guard Self.canEvaluateDeviceOwnerAuth() else { return false }
        return !isHistoryStatsUnlocked
    }

    func lockNow() {
        let settings = settingsProvider()
        guard !settings.isDemoMode else {
            isAppLocked = false
            return
        }
        if settings.appLockEnabled && Self.canEvaluateDeviceOwnerAuth() {
            isAppLocked = true
        }
        isHistoryStatsUnlocked = false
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
        resignedAt = Date()
        isHistoryStatsUnlocked = false
    }

    private func handleAppDidBecomeActive() {
        let settings = settingsProvider()
        guard !settings.isDemoMode, settings.appLockEnabled, Self.canEvaluateDeviceOwnerAuth() else {
            isAppLocked = false
            resignedAt = nil
            return
        }
        if let resignedAt {
            let elapsed = Date().timeIntervalSince(resignedAt)
            if elapsed >= Double(settings.appLockTimeoutSeconds) {
                isAppLocked = true
            }
        }
        resignedAt = nil
    }

    private func authenticate(reason: String, completion: @escaping @MainActor (Bool) -> Void) {
        let context = LAContext()
        var canEvalError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &canEvalError) else {
            lastAuthError = canEvalError?.localizedDescription
            completion(true)
            return
        }

        isAuthenticating = true
        lastAuthError = nil
        Task {
            do {
                let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
                await MainActor.run {
                    self.isAuthenticating = false
                    completion(ok)
                }
            } catch {
                await MainActor.run {
                    self.isAuthenticating = false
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
