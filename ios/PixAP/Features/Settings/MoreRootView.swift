import LocalAuthentication
import PixAPCore
import SwiftUI
import UIKit

enum SettingsDestination: String, Hashable {
    case bookmarks
    case quality
    case theme
    case shield
    case stats
    case data
    case about
    case history
    case jobs
    case board
    case translation
    case novelReader
}

// 用户决策：完整设置备份已覆盖全部偏好设置、收藏数据与屏蔽数据；下方独立数据备份涵盖插画浏览历史、小说浏览历史、统计数据与收藏数据。
enum DataBackupKind: String, CaseIterable, Identifiable {
    case illustHistory = "data_2"
    case novelHistory = "data_3"
    case browsingStats = "data_4"
    case bookmarkIndex = "data_5"

    var id: String { rawValue }

    var l10nKey: String {
        switch self {
        case .illustHistory: return "illust_history"
        case .novelHistory: return "novel_history"
        case .browsingStats: return "browsing_stats_data"
        case .bookmarkIndex: return "bookmark_index_data"
        }
    }

    var fallbackTitle: String {
        switch self {
        case .illustHistory: return "插画浏览历史"
        case .novelHistory: return "小说浏览历史"
        case .browsingStats: return "统计数据"
        case .bookmarkIndex: return "收藏数据"
        }
    }

    var symbol: String {
        switch self {
        case .illustHistory: return "photo.on.rectangle"
        case .novelHistory: return "book"
        case .browsingStats: return "chart.xyaxis.line"
        case .bookmarkIndex: return "heart.text.square"
        }
    }
}

enum AccountSheetOutcome {
    case select(index: Int)
    case delete(id: Int)
    case login
}

struct AccountSheetEntry: Identifiable {
    let id: Int
    let index: Int
    let userId: String
    let name: String
    let email: String
    let active: Bool
    var avatarPath: String?
}

struct AccountsSheetModel: Identifiable {
    let id: UUID
    let title: String
    let loginTitle: String
    let cancelTitle: String
    var accounts: [AccountSheetEntry]
    let onFinish: (AccountSheetOutcome?) -> Void

    init(
        id: UUID = UUID(),
        title: String,
        loginTitle: String,
        cancelTitle: String,
        accounts: [AccountSheetEntry],
        onFinish: @escaping (AccountSheetOutcome?) -> Void
    ) {
        self.id = id
        self.title = title
        self.loginTitle = loginTitle
        self.cancelTitle = cancelTitle
        self.accounts = accounts
        self.onFinish = onFinish
    }
}

@MainActor
final class MoreSettingsModel: ObservableObject {
    // Shell-compatible properties consumed by PhoneTabShellController, PadRailShellController, DemoPreviewHarness.
    @Published var wide = false
    @Published var railInset: CGFloat = 0
    @Published var avatar: String?
    @Published var followingCount: Int?
    var followingCountUserId: String?
    @Published var selected: String? = SettingsDestination.quality.rawValue
    @Published var path: [String] = [] {
        didSet {
            guard path != oldValue else { return }
            if let last = path.last, !last.isEmpty, selected != last { selected = last }
            onNavigationPathChanged?(path)
        }
    }
    var onNavigationPathChanged: (([String]) -> Void)?

    func syncWideMode(_ nextWide: Bool) {
        guard wide != nextWide else { return }
        if nextWide, let last = path.last, !last.isEmpty { selected = last }
        if !path.isEmpty { path = [] }
        wide = nextWide
    }

    // Strongly-typed reactive Settings state.
    @Published var account: AccountRecord?
    @Published var hideEmail = true
    @Published var hasBoardNotices = true
    @Published var accountsSheet: AccountsSheetModel?
    @Published var settingsRevision: Int = 0
    @Published var cacheSizeText: String?
    @Published var isSyncingOfficialMute = false
    @Published var isPerformingBackupTransfer = false

    private let presenter = SettingsSystemPresenter()
    private var observers: [NSObjectProtocol] = []

    private var runtime: PixAPRuntime { PixAPRuntime.shared }
    var settings: AppSettingsStore { runtime.settings }
    var muteStore: MuteStore { runtime.muteStore }
    var isDemoMode: Bool { runtime.isDemoMode }

    var preferredColorScheme: ColorScheme? {
        _ = settingsRevision
        switch settings.themeMode {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }

    init() {
        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: .pixapSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.settingsRevision &+= 1
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapMuteDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.settingsRevision &+= 1
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reload()
                }
            }
        )
        start()
    }

    deinit {
        let nc = NotificationCenter.default
        for observer in observers {
            nc.removeObserver(observer)
        }
    }

    private func start() {
        reload()
        Task { [weak self] in
            guard let self else { return }
            let (_, notices) = await self.runtime.board.fetchNotices(forceRefresh: false)
            self.hasBoardNotices = !notices.isEmpty
        }
    }

    private var avatarRefreshTask: Task<Void, Never>?

    private static let followingCountCachePrefix = "pixap.me_following_count."

    func cachedFollowingCount(forUserId userId: String) -> Int? {
        let s = runtime.auth.activeScopeSnapshot
        let key = "\(Self.followingCountCachePrefix)\(s.isDemoMode ? "demo" : "live").\(userId)"
        guard UserDefaults.standard.object(forKey: key) != nil else { return nil }
        return UserDefaults.standard.integer(forKey: key)
    }

    func storeFollowingCount(_ count: Int, forUserId userId: String) {
        let s = runtime.auth.activeScopeSnapshot
        let key = "\(Self.followingCountCachePrefix)\(s.isDemoMode ? "demo" : "live").\(userId)"
        UserDefaults.standard.set(count, forKey: key)
        if account?.userId == userId {
            followingCountUserId = userId
            if followingCount != count { followingCount = count }
        }
    }

    func reload() {
        settingsRevision &+= 1
        avatarRefreshTask?.cancel()
        avatarRefreshTask = Task { [weak self] in
            guard let self else { return }
            let activeAccount = await self.runtime.auth.activeAccount()
            guard !Task.isCancelled else { return }
            self.account = activeAccount
            if let activeAccount {
                if self.followingCountUserId != activeAccount.userId {
                    self.followingCountUserId = activeAccount.userId
                    self.followingCount = self.cachedFollowingCount(forUserId: activeAccount.userId)
                }
                if let cachedPath = AccountAvatarLoader.cachedAvatarPathSync(for: activeAccount) {
                    self.avatar = cachedPath
                }
            } else {
                self.avatar = nil
                self.followingCount = nil
                self.followingCountUserId = nil
            }
            self.settingsRevision &+= 1

            guard let activeAccount else { return }
            let resolved = await AccountAvatarLoader.resolveAvatarPath(
                for: activeAccount,
                allowProfileRefresh: true
            )
            guard !Task.isCancelled else { return }
            if let resolved {
                self.avatar = resolved
            }
            self.account = await self.runtime.auth.activeAccount() ?? activeAccount
            self.settingsRevision &+= 1
        }
    }

    /// Retries loading the active account's avatar when returning to the More page if it is still missing.
    func ensureAvatarLoadedIfNeeded() {
        guard let account else { return }
        let needsRetry: Bool
        if let path = avatar, !path.isEmpty {
            needsRetry = !FileManager.default.fileExists(atPath: path)
        } else {
            needsRetry = true
        }
        if needsRetry {
            if let cached = AccountAvatarLoader.cachedAvatarPathSync(for: account) {
                avatar = cached
                settingsRevision &+= 1
            } else {
                reload()
            }
        }
    }

    func popToRoot() {
        path = []
    }

    func l10n(_ key: String, fallback: String? = nil) -> String {
        _ = settingsRevision
        return PixAPL10n.text(key, language: runtime.settings.language, fallback: fallback)
    }

    func triggerHaptic() {
        PixAPHaptics.impact(.light)
    }

    func bumpRevision() {
        settingsRevision &+= 1
    }

    // MARK: - More & Account Actions

    func toggleHideEmail() {
        hideEmail.toggle()
    }

    func openProfile() {
        Task { [weak self] in
            guard let self, let uid = await self.runtime.auth.activeAccount()?.userIdInt else { return }
            PixAPNavigationBus.navigate(.userProfile(id: uid))
        }
    }

    func presentAccountsSheet() {
        Task { [weak self] in
            guard let self else { return }
            let accounts = await self.runtime.auth.allAccounts()
            let activeIdx = await self.runtime.auth.activeIndex()
            let sheetID = UUID()
            let entries = accounts.enumerated().map { idx, acc in
                AccountSheetEntry(
                    id: acc.id ?? idx,
                    index: idx,
                    userId: acc.userId,
                    name: acc.name,
                    email: acc.mailAddress,
                    active: idx == activeIdx,
                    avatarPath: AccountAvatarLoader.cachedAvatarPathSync(for: acc)
                )
            }
            self.accountsSheet = AccountsSheetModel(
                id: sheetID,
                title: self.l10n("account_change"),
                loginTitle: self.l10n("login"),
                cancelTitle: self.l10n("cancel"),
                accounts: entries,
                onFinish: { [weak self] outcome in
                    guard let self, let outcome else { return }
                    self.hideEmail = true
                    switch outcome {
                    case .select(let index):
                        Task {
                            // `AuthSessionManager.selectAccount` already posts `.pixapAccountDidChange`,
                            // which triggers `MoreSettingsModel.reload()` and shell refresh once.
                            await self.runtime.auth.selectAccount(at: index)
                        }
                    case .delete(let id):
                        let deletedUserId = accounts.first(where: { $0.id == id })?.userId
                        Task {
                            try? await self.runtime.auth.deleteAccount(id: id)
                            if let deletedUserId {
                                AccountAvatarLoader.removePersistentAvatar(forUserId: deletedUserId)
                            }
                            PixAPNavigationBus.postAccountChanged()
                            self.reload()
                        }
                    case .login:
                        PixAPNavigationBus.navigate(.login)
                    }
                }
            )

            // Hydrate any uncached account avatars in the background while keeping the sheet open.
            for (idx, acc) in accounts.enumerated() where entries[idx].avatarPath == nil {
                Task { @MainActor [weak self] in
                    let resolved = await AccountAvatarLoader.resolveAvatarPath(
                        for: acc,
                        allowProfileRefresh: idx == activeIdx
                    )
                    guard let self,
                          let resolved,
                          var current = self.accountsSheet,
                          current.id == sheetID,
                          current.accounts.indices.contains(idx) else { return }
                    current.accounts[idx].avatarPath = resolved
                    self.accountsSheet = current
                }
            }
        }
    }

    func openLogin() {
        PixAPNavigationBus.navigate(.login)
    }

    func logout() {
        presenter.confirmDestructive(
            title: l10n("logout"),
            message: l10n("logout_message"),
            actionTitle: l10n("logout"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            guard let self else { return }
            Task {
                try? await self.runtime.auth.logoutAll()
                PixAPNavigationBus.postAccountChanged()
                self.reload()
            }
        }
    }

    func openSearchTag(_ tag: String) {
        guard !tag.isEmpty else { return }
        PixAPNavigationBus.navigate(.searchResult(word: tag))
    }

    // MARK: - Quality & Layout Actions

    func setLanguage(_ index: Int) {
        runtime.settings.languageNum = index
        PixAPNavigationBus.postRefreshShellAppearance()
        bumpRevision()
    }

    func setWidgetRecommendType(_ type: String) {
        Task { [weak self] in
            guard let self else { return }
            await self.runtime.widgetPublisher.setRecommendType(type)
            self.bumpRevision()
        }
    }

    func toggleDemoMode(_ enabled: Bool) {
        AppSettingsStore.setDemoModeEnabled(enabled)
        bumpRevision()
    }

    func presentMacSaveFolderOptions() {
        presenter.presentMacSaveFolderOptions(
            isEnglish: runtime.settings.language == .enUS,
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            self?.bumpRevision()
        }
    }

    // MARK: - Theme Actions

    func setThemeMode(_ mode: Int) {
        runtime.settings.themeMode = mode
        PixAPNavigationBus.postRefreshShellAppearance()
        bumpRevision()
    }

    func setSeedColorARGB(_ argb: Int) {
        runtime.settings.seedColorARGB = argb
        PixAPNavigationBus.postRefreshShellAppearance()
        bumpRevision()
    }

    func presentColorPicker() {
        presenter.presentColorPicker(currentARGB: runtime.settings.seedColorARGB) { [weak self] rgb in
            self?.setSeedColorARGB(rgb)
        }
    }

    // MARK: - Shield / Mute Actions

    func presentAIShowSettingsSheet() {
        presenter.presentAIShowSettingsSheet(
            title: l10n("ai_work_display_settings"),
            showTitle: l10n("show"),
            partiallyHiddenTitle: l10n("partially_hidden"),
            cancelTitle: l10n("cancel"),
            errorTitle: l10n("loading_failed_retry_message")
        )
    }

    func presentRestrictedModeSettingsSheet() {
        presenter.presentRestrictedModeSettingsSheet(
            title: l10n("restricted_mode_settings", fallback: "限制模式"),
            enabledTitle: l10n("restricted_mode_enabled", fallback: "开启限制模式"),
            disabledTitle: l10n("restricted_mode_disabled", fallback: "关闭限制模式"),
            cancelTitle: l10n("cancel"),
            errorTitle: l10n("loading_failed_retry_message")
        )
    }

    func syncOfficialMuteList() {
        guard !isSyncingOfficialMute else { return }
        isSyncingOfficialMute = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isSyncingOfficialMute = false }
            do {
                let result = try await self.runtime.syncOfficialMuteListToLocal()
                self.bumpRevision()
                let fmt = self.l10n("sync_official_mute_result", fallback: "已同步 %d 个标签、%d 位画师")
                NativeHUD.showSuccess(String(format: fmt, result.tagsAdded, result.usersAdded))
            } catch {
                NativeHUD.showError(self.l10n("loading_failed_retry_message"))
            }
        }
    }

    func addBanTag(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = try? runtime.muteStore.addBanTag(name: trimmed, translateName: "")
        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
        bumpRevision()
    }

    func removeBanTag(id: Int) {
        try? runtime.muteStore.deleteBanTag(id: id)
        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
        bumpRevision()
    }

    func confirmRemoveBanTag(id: Int, displayName: String) {
        presenter.confirmDestructive(
            title: l10n("delete"),
            message: displayName,
            actionTitle: l10n("delete"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            self?.removeBanTag(id: id)
        }
    }

    func removeBanUser(id: Int) {
        try? runtime.muteStore.deleteBanUser(id: id)
        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
        bumpRevision()
    }

    func confirmRemoveBanUser(id: Int, displayName: String) {
        presenter.confirmDestructive(
            title: l10n("delete"),
            message: displayName,
            actionTitle: l10n("delete"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            self?.removeBanUser(id: id)
        }
    }

    func removeBanIllust(id: Int) {
        try? runtime.muteStore.deleteBanIllust(id: id)
        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
        bumpRevision()
    }

    func confirmRemoveBanIllust(id: Int, displayName: String) {
        presenter.confirmDestructive(
            title: l10n("delete"),
            message: displayName,
            actionTitle: l10n("delete"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            self?.removeBanIllust(id: id)
        }
    }

    func removeBanComment(id: Int) {
        try? runtime.muteStore.deleteBanComment(id: id)
        NotificationCenter.default.post(name: .pixapMuteDidChange, object: nil)
        bumpRevision()
    }

    func confirmRemoveBanComment(id: Int, displayName: String) {
        presenter.confirmDestructive(
            title: l10n("delete"),
            message: displayName,
            actionTitle: l10n("delete"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            self?.removeBanComment(id: id)
        }
    }

    // MARK: - Network Actions

    // 用户决策：OAuth 与 API 网络模式统一合并为一套选择，避免用户误配导致登录 403。
    func setNetworkMode(_ mode: NetworkMode) {
        runtime.settings.networkMode = mode
        refreshNetworkHosts()
    }

    func setPictureSource(_ host: String) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        runtime.settings.rawPictureSource = trimmed
        refreshNetworkHosts()
    }

    private func refreshNetworkHosts() {
        bumpRevision()
        Task { [weak self] in
            guard let self else { return }
            await self.runtime.network.invalidateConnections()
            await self.runtime.hoster.refreshImageHostsIfNeeded(using: self.runtime.network)
        }
    }

    // MARK: - Data Backup & Cache Actions

    private var isSimulatorDemoAuthBypass: Bool {
        #if targetEnvironment(simulator)
        return runtime.isDemoMode
        #else
        return false
        #endif
    }

    private func sensitiveExportAuthReason(language: AppLanguage) -> String {
        switch language {
        case .zhCN:
            return "验证身份以导出浏览历史或统计数据"
        case .zhTW:
            return "驗證身分以匯出瀏覽歷史或統計資料"
        case .enUS:
            return "Authenticate to export browsing history or statistics"
        case .ja:
            return "閲覧履歴または統計データを書き出すため認証してください"
        case .ko:
            return "열람 기록 또는 통계 데이터를 내보내려면 인증해 주세요"
        }
    }

    private func importedAppLockSkippedMessage(language: AppLanguage) -> String {
        switch language {
        case .zhCN:
            return "本机尚未设置系统密码或面容 ID，导入备份时已自动关闭应用锁。"
        case .zhTW:
            return "本機尚未設定系統密碼或 Face ID，匯入備份時已自動關閉應用程式鎖。"
        case .enUS:
            return "App Lock was turned off automatically during import because this device has no passcode or Face ID set up."
        case .ja:
            return "この端末にはパスコードまたは Face ID が設定されていないため、インポート時にアプリロックを自動的にオフにしました。"
        case .ko:
            return "이 기기에 암호 또는 Face ID가 설정되어 있지 않아 가져오기 시 앱 잠금을 자동으로 껐습니다."
        }
    }

    // 用户决策：导出包含非空插画历史、小说历史或统计数据的备份前，若设备支持系统密码/面容 ID（模拟器 DemoMode 除外），
    // 必须强制通过设备主人身份认证，防止经由「应用数据」绕过历史记录与统计页面的隐私屏锁门控。
    private func requiresSensitiveExportAuth(
        includeIllustHistory: Bool,
        includeNovelHistory: Bool,
        includeBrowsingStats: Bool,
        runtime rt: PixAPRuntime
    ) async -> Bool {
        guard includeIllustHistory || includeNovelHistory || includeBrowsingStats else {
            return false
        }
        guard !isSimulatorDemoAuthBypass else {
            return false
        }

        let hasSensitiveData = await Task.detached(priority: .userInitiated) { () -> Bool in
            if includeIllustHistory {
                // Fail closed on read error so sensitive history is never exported unauthenticated.
                let hasIllust = (try? rt.historyStore.hasAnyData()) ?? true
                if hasIllust { return true }
            }
            if includeNovelHistory {
                let hasNovel = (try? rt.novelHistoryStore.hasAnyData()) ?? true
                if hasNovel || NovelSeriesResumeStore.shared.hasAnyEntries(for: rt.auth.activeScopeSnapshot) {
                    return true
                }
            }
            if includeBrowsingStats {
                let hasStats = (try? rt.browsingStatsStore.hasAnyDataAcrossAllAccounts()) ?? true
                if hasStats { return true }
            }
            return false
        }.value

        guard hasSensitiveData else { return false }
        let context = LAContext()
        var authError: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
    }

    private func authenticateForSensitiveExport() async -> Bool {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return true
        }
        let reason = sensitiveExportAuthReason(language: runtime.settings.language)
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .systemCancel, .appCancel:
                break
            default:
                NativeHUD.showError(l10n("lock_minimal_failed", fallback: "验证未通过，请重试"))
            }
            return false
        } catch {
            NativeHUD.showError(l10n("lock_minimal_failed", fallback: "验证未通过，请重试"))
            return false
        }
    }

    func exportBackup(_ kind: DataBackupKind) {
        guard !isPerformingBackupTransfer else { return }
        let rt = self.runtime
        isPerformingBackupTransfer = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isPerformingBackupTransfer = false }

            let needsAuth = await self.requiresSensitiveExportAuth(
                includeIllustHistory: kind == .illustHistory,
                includeNovelHistory: kind == .novelHistory,
                includeBrowsingStats: kind == .browsingStats,
                runtime: rt
            )
            guard rt === self.runtime else { return }
            if needsAuth {
                let authenticated = await self.authenticateForSensitiveExport()
                guard authenticated, rt === self.runtime else { return }
            }

            do {
                let (data, fileName): (Data, String) = try await Task.detached(priority: .userInitiated) {
                    switch kind {
                    case .illustHistory:
                        return (try rt.historyStore.exportJSON(), "illustpersist.json")
                    case .novelHistory:
                        return (try rt.novelHistoryStore.exportJSON(), "novelpersist.json")
                    case .browsingStats:
                        return (try rt.browsingStatsStore.exportJSON(), "browsing_stats.json")
                    case .bookmarkIndex:
                        return (try rt.bookmarkTagIndexStore.exportJSON(), "bookmark_index.json")
                    }
                }.value
                guard rt === self.runtime else { return }
                self.runWhenPresentationReady { [weak self] in
                    self?.presenter.shareExportedData(data, fileName: fileName)
                }
            } catch {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func importBackup(_ kind: DataBackupKind) {
        guard !isPerformingBackupTransfer else { return }
        presenter.pickJSONFile { [weak self] data in
            guard let self, !self.isPerformingBackupTransfer else { return }
            let rt = self.runtime
            self.isPerformingBackupTransfer = true

            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isPerformingBackupTransfer = false }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        switch kind {
                        case .illustHistory:
                            try rt.historyStore.importJSON(data)
                        case .novelHistory:
                            try rt.novelHistoryStore.importJSON(data)
                        case .browsingStats:
                            try rt.browsingStatsStore.importJSON(data)
                        case .bookmarkIndex:
                            try rt.bookmarkTagIndexStore.importJSON(data)
                        }
                    }.value
                    guard rt === self.runtime else { return }
                    if kind == .browsingStats {
                        NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
                    }
                    NativeHUD.showSuccess(self.l10n("import_title"))
                    self.bumpRevision()
                } catch {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    // 用户决策：完整设置备份导出时允许弹窗勾选附带插画历史、小说历史与统计数据；完整导入自动适配全部备份格式。
    func exportSettingsBackup(options: AppSettingsStore.FullBackupExportOptions = .init()) {
        guard !isPerformingBackupTransfer else { return }
        let rt = self.runtime
        isPerformingBackupTransfer = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isPerformingBackupTransfer = false }

            let needsAuth = await self.requiresSensitiveExportAuth(
                includeIllustHistory: options.includeIllustHistory,
                includeNovelHistory: options.includeNovelHistory,
                includeBrowsingStats: options.includeBrowsingStats,
                runtime: rt
            )
            guard rt === self.runtime else { return }
            if needsAuth {
                let authenticated = await self.authenticateForSensitiveExport()
                guard authenticated, rt === self.runtime else { return }
            }

            do {
                let (data, fileName): (Data, String) = try await Task.detached(priority: .userInitiated) {
                    let iso = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
                    var payload = try rt.settings.exportFullBackupJSON(
                        muteStore: rt.muteStore,
                        tagHistoryStore: rt.tagHistoryStore,
                        illustHistoryStore: rt.historyStore,
                        novelHistoryStore: rt.novelHistoryStore,
                        browsingStatsStore: rt.browsingStatsStore, bookmarkTagIndexStore: rt.bookmarkTagIndexStore,
                        options: options
                    )
                    if options.includeNovelHistory {
                        payload = NovelSeriesResumeStore.shared.attachToFullBackupJSON(
                            payload,
                            scope: rt.auth.activeScopeSnapshot
                        )
                    }
                    payload = TranslationSettingsStore.attachToFullBackupJSON(
                        payload,
                        defaults: rt.settings.defaults,
                        demoMode: rt.settings.isDemoMode
                    )
                    return (payload, "pixap_full_backup_\(iso).json")
                }.value
                guard rt === self.runtime else { return }
                self.runWhenPresentationReady { [weak self] in
                    self?.presenter.shareExportedData(data, fileName: fileName)
                }
            } catch {
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func importSettingsBackup() {
        guard !isPerformingBackupTransfer else { return }
        presenter.pickJSONFile { [weak self] data in
            guard let self, !self.isPerformingBackupTransfer else { return }
            let rt = self.runtime
            self.isPerformingBackupTransfer = true

            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isPerformingBackupTransfer = false }
                do {
                    let activeScope = rt.auth.activeScopeSnapshot
                    let summary = try await Task.detached(priority: .userInitiated) {
                        let res = try rt.settings.importFullBackupJSON(
                            data,
                            muteStore: rt.muteStore,
                            tagHistoryStore: rt.tagHistoryStore,
                            illustHistoryStore: rt.historyStore,
                            novelHistoryStore: rt.novelHistoryStore,
                            browsingStatsStore: rt.browsingStatsStore, bookmarkTagIndexStore: rt.bookmarkTagIndexStore
                        )
                        _ = NovelSeriesResumeStore.shared.mergeFromBackupJSONIfPresent(data, scope: activeScope)
                        if res.importedSettings {
                            _ = TranslationSettingsStore.restoreFromBackupJSONIfPresent(
                                data,
                                defaults: rt.settings.defaults,
                                demoMode: rt.settings.isDemoMode
                            )
                        }
                        return res
                    }.value
                    guard rt === self.runtime else { return }

                    if summary.importedSettings {
                        _ = await rt.widgetPublisher.reconcileWithCurrentSettings()
                        TranslationSettingsStore.shared.syncExternalDefaultsIfNeeded()
                        PixAPNavigationBus.postRefreshShellAppearance()
                        self.refreshNetworkHosts()
                        AppDelegate.refreshSupportedInterfaceOrientations(
                            forcePortraitIfLocked: !rt.settings.allowPhoneLandscape
                        )
                    }
                    let toast: String
                    if summary.importedSettings {
                        toast = self.l10n("full_settings_backup_imported", fallback: "已导入完整设置与数据备份")
                    } else if summary.importedBrowsingStats {
                        toast = self.l10n("stats_backup_imported", fallback: "已导入统计数据")
                    } else if summary.importedIllustHistory {
                        toast = self.l10n("illust_history_imported", fallback: "已导入插画浏览历史")
                    } else if summary.importedNovelHistory {
                        toast = self.l10n("novel_history_imported", fallback: "已导入小说浏览历史")
                    } else {
                        toast = self.l10n("full_settings_backup_imported", fallback: "已导入完整设置与数据备份")
                    }
                    NativeHUD.showSuccess(toast)
                    if summary.skippedAppLockDueToUnsupportedDevice {
                        let alertTitle = self.l10n("app_lock_title", fallback: "应用锁")
                        let alertMessage = self.importedAppLockSkippedMessage(language: rt.settings.language)
                        let okTitle = self.l10n("ok", fallback: "好")
                        self.runWhenPresentationReady { [weak self] in
                            self?.presenter.presentAlert(
                                title: alertTitle,
                                message: alertMessage,
                                okTitle: okTitle
                            )
                        }
                    }
                    self.bumpRevision()
                } catch {
                    NativeHUD.showError(error.localizedDescription)
                }
            }
        }
    }

    func refreshCacheSize() {
        if runtime.isDemoMode {
            cacheSizeText = "\(runtime.settings.demoCacheMB) MB"
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let bytes = await self.runtime.imagePipeline.cacheSizeBytes()
            self.cacheSizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        }
    }

    func clearCache() {
        presenter.confirmDestructive(
            title: l10n("clear_all_cache"),
            message: nil,
            actionTitle: l10n("clear"),
            cancelTitle: l10n("cancel")
        ) { [weak self] in
            guard let self else { return }
            Task {
                let rt = self.runtime
                // Clear `imagePipeline` FIRST so any in-flight disk prune touching `ugoiraCacheDirectory`
                // is cancelled and awaited before `UgoiraEngine` rotates/recreates `PixAPUgoira`.
                await rt.imagePipeline.clearCache()
                if !rt.isDemoMode {
                    await rt.ugoira.clearAllCache()
                }
                var widgetPurgeOK = true
                if !rt.isDemoMode {
                    widgetPurgeOK = await rt.widgetPublisher.purgeAll()
                }
                NativeArtworkImageLoader.shared.clearMemoryCache()
                StatsLocalAuthorAvatarView.invalidateCache(clearResolvedImages: true)
                if widgetPurgeOK {
                    NativeHUD.showSuccess(self.l10n("clear_all_cache"))
                } else {
                    NativeHUD.showError(self.l10n("failed", fallback: "操作失败"))
                }
                self.refreshCacheSize()
                self.bumpRevision()
            }
        }
    }

    // MARK: - About & Update Actions

    func updateFrequencyTitle(_ frequency: UpdateCheckFrequency) -> String {
        switch frequency {
        case .everyLaunch:
            return l10n("update_frequency_every_launch", fallback: "每次启动")
        case .sixHours:
            return l10n("update_frequency_six_hours", fallback: "每 6 小时")
        case .oneDay:
            return l10n("update_frequency_one_day", fallback: "一天")
        case .oneWeek:
            return l10n("update_frequency_one_week", fallback: "一周")
        case .never:
            return l10n("update_frequency_never", fallback: "永不")
        }
    }

    // 用户决策：点击更新详情页「在自签工具中更新」或「前往下载」均先关闭弹窗，待弹窗完全收起且宿主控制器无转场时再跳转目标链接/App，避免跳转随弹窗收起一并被关闭。
    func openUpdateDownload(_ info: ReleaseUpdateInfo) {
        if UpdateManager.shared.beginDownload(for: info) == .openImmediately { openExternalURLWhenReady(info.htmlURL) }
    }

    func openUpdateInSideloadApp(_ app: SideloadUpdaterApp) {
        let urlString = app.updateURLString
        if UpdateManager.shared.beginExternalOpen(urlString: urlString) == .openImmediately {
            openExternalURLWhenReady(urlString)
        }
    }

    func openExternalURLWhenReady(_ urlString: String, attempt: Int = 0) {
        // Yield one main runloop tick first so SwiftUI's sheet `onDismiss` finishes UIKit presentation teardown.
        if attempt == 0 {
            DispatchQueue.main.async { [weak self] in
                self?.openExternalURLWhenReady(urlString, attempt: 1)
            }
            return
        }
        guard let visible = AppRootCoordinator.visibleViewController() else {
            if attempt < 25 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.openExternalURLWhenReady(urlString, attempt: attempt + 1)
                }
            } else if let url = URL(string: urlString) {
                UIApplication.shared.open(url)
            }
            return
        }
        let transition = presentationTransitionState(around: visible)
        if transition.isBusy {
            guard attempt < 25 else {
                if let url = URL(string: urlString), visible.isBeingDismissed {
                    UIApplication.shared.open(url)
                } else {
                    presenter.openExternalURL(urlString)
                }
                return
            }
            if let coordinator = transition.coordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.openExternalURLWhenReady(urlString, attempt: attempt + 1)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.openExternalURLWhenReady(urlString, attempt: attempt + 1)
                }
            }
            return
        }
        presenter.openExternalURL(urlString)
    }

    private func runWhenPresentationReady(
        attempt: Int = 0,
        action: @escaping @MainActor () -> Void
    ) {
        if attempt == 0 {
            DispatchQueue.main.async { [weak self] in
                self?.runWhenPresentationReady(attempt: 1, action: action)
            }
            return
        }
        guard let visible = AppRootCoordinator.visibleViewController() else {
            if attempt < 25 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.runWhenPresentationReady(attempt: attempt + 1, action: action)
                }
            }
            return
        }
        let transition = presentationTransitionState(around: visible)
        if transition.isBusy {
            guard attempt < 25 else {
                action()
                return
            }
            if let coordinator = transition.coordinator {
                coordinator.animate(alongsideTransition: nil) { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.runWhenPresentationReady(attempt: attempt + 1, action: action)
                    }
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    self?.runWhenPresentationReady(attempt: attempt + 1, action: action)
                }
            }
            return
        }
        action()
    }

    private func presentationTransitionState(
        around visible: UIViewController
    ) -> (isBusy: Bool, coordinator: UIViewControllerTransitionCoordinator?) {
        if visible.viewIfLoaded?.window == nil {
            return (true, visible.transitionCoordinator)
        }
        var inspected = Set<ObjectIdentifier>()
        var cursor: UIViewController? = visible
        while let vc = cursor, inspected.insert(ObjectIdentifier(vc)).inserted {
            if vc.isBeingDismissed || vc.isBeingPresented || vc.transitionCoordinator != nil {
                return (true, vc.transitionCoordinator)
            }
            if let presented = vc.presentedViewController,
               presented.isBeingDismissed || presented.isBeingPresented || presented.transitionCoordinator != nil {
                return (true, presented.transitionCoordinator ?? vc.transitionCoordinator)
            }
            if let parent = vc.parent {
                cursor = parent
            } else if let presenting = vc.presentingViewController {
                cursor = presenting
            } else {
                break
            }
        }
        return (false, nil)
    }

    func presentOOBEPreviewWithoutMutatingData() {
        guard let host = AppRootCoordinator.visibleViewController() else { return }
        let oobe = NativeOOBEViewController(dryRun: true) { [weak host] in
            host?.dismiss(animated: true)
        }
        host.present(oobe, animated: true)
    }

    func presentAliceNovelSample() {
        guard let host = AppRootCoordinator.visibleViewController() else { return }
        let sample = DebugNovelSamples.aliceInWonderlandJapanese()
        let vc = NovelReaderViewController(
            novelId: sample.novel.id,
            preloadedNovel: sample.novel,
            startInReader: true,
            ephemeralSample: sample
        )
        let nav = UINavigationController(rootViewController: vc)
        nav.setNavigationBarHidden(true, animated: false)
        nav.enableSystemEdgeSwipeBack()
        nav.modalPresentationStyle = .fullScreen
        host.present(nav, animated: true)
    }

    func openRepo() {
        presenter.openExternalURL("https://github.com/Duke486/PixAP")
    }

    func openUpstream() {
        presenter.openExternalURL("https://github.com/Notsfsssf/pixez-flutter")
    }

    func openURL(_ urlString: String) {
        presenter.openExternalURL(urlString)
    }

    // 用户决策：「分享 PixAP」改为直接分享本项目 GitHub 地址 URL，便于系统分享面板按原生链接卡片/复制链接处理。
    func shareApp() {
        if let url = URL(string: "https://github.com/Duke486/PixAP") {
            presenter.shareActivityItems([url])
        }
    }

    static func maskedEmail(_ email: String) -> String {
        guard let at = email.firstIndex(of: "@") else { return "••••••" }
        let local = email[..<at]
        let domain = email[at...]
        let head = local.prefix(2)
        return "\(head)***\(domain)"
    }
}

// MARK: - Root Settings Shell

struct MoreRootView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    @ObservedObject private var updateManager = UpdateManager.shared
    @State private var accountDragOffset: CGFloat = 0
    @State private var pendingAccountSheetOutcome: (sheet: AccountsSheetModel, outcome: AccountSheetOutcome?)?

    private var usesPadSheetStyle: Bool { model.wide || UIDevice.current.isPadOrMac }

    var body: some View {
        let _ = model.settingsRevision
        let preferredScheme = model.preferredColorScheme
        let padSheet = usesPadSheetStyle
        ZStack(alignment: .bottom) {
            // 用户决策：iPad / Mac 宽屏与 iPhone Duo 展开内屏全屏态统一由壳层 `usesFloatingRail` 驱动双栏分屏。
            navigation(wide: model.wide)
            if padSheet, let sheet = model.accountsSheet {
                Color.black.opacity(0.24)
                    .ignoresSafeArea()
                    .onTapGesture { dismissPadAccounts(sheet, outcome: nil) }
                    .transition(.opacity)

                // Requirement #14: True translucent Liquid Glass sheet anchored flush near
                // the bottom edge of the iPad screen (no opaque NavigationStack/List background).
                PadLiquidGlassAccountSheet(sheet: sheet) { outcome in
                    dismissPadAccounts(sheet, outcome: outcome)
                }
                .frame(maxWidth: 460)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: .black.opacity(0.20), radius: 26, y: 8)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
                .offset(y: max(0, accountDragOffset))
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            accountDragOffset = max(0, value.translation.height)
                        }
                        .onEnded { value in
                            if value.translation.height > 72 || value.predictedEndTranslation.height > 180 {
                                dismissPadAccounts(sheet, outcome: nil)
                            } else {
                                withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                                    accountDragOffset = 0
                                }
                            }
                        }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(edges: padSheet && model.accountsSheet != nil ? .bottom : [])
        .animation(.spring(duration: 0.32, bounce: 0.14), value: model.accountsSheet?.id)
        .onChange(of: translationSettings.isFeatureAvailable) { _, available in
            if !available {
                model.path.removeAll { $0 == SettingsDestination.translation.rawValue }
                if model.selected == SettingsDestination.translation.rawValue {
                    model.selected = SettingsDestination.quality.rawValue
                }
            }
        }
        .sheet(
            item: Binding(
                get: { padSheet ? nil : model.accountsSheet },
                set: { if !padSheet { model.accountsSheet = $0 } }
            ),
            onDismiss: {
                if let pending = pendingAccountSheetOutcome {
                    pendingAccountSheetOutcome = nil
                    pending.sheet.onFinish(pending.outcome)
                }
            }
        ) { sheet in
            NativeAccountSwitcherSheet(
                sheet: sheet,
                preferredColorScheme: preferredScheme
            ) { outcome in
                pendingAccountSheetOutcome = (sheet, outcome)
                model.accountsSheet = nil
            }
            .macSheetSize(width: 460, height: 500)
            .preferredColorScheme(preferredScheme)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(
            item: $updateManager.detailSheetInfo,
            onDismiss: { if let urlString = updateManager.consumePendingDownloadURL() { model.openExternalURLWhenReady(urlString) } }
        ) { info in
            UpdateDetailSheetView(
                info: info,
                currentVersion: updateManager.currentVersion,
                language: model.settings.language,
                l10n: { key, fallback in model.l10n(key, fallback: fallback) },
                detectedSideloadApp: SideloadUpdaterApp.detectInstalled(),
                showCopySourceAction: SideloadUpdaterApp.supportsSideloadDetection,
                onIgnoreVersion: { updateManager.ignoreVersion(info) },
                onUpdateInSideloadApp: { app in model.openUpdateInSideloadApp(app) },
                onDownload: { model.openUpdateDownload(info) },
                onDownloadMacPackage: { url in if UpdateManager.shared.beginExternalOpen(urlString: url) == .openImmediately { model.openExternalURLWhenReady(url) } },
                onCopySourceURL: { updateManager.copySideStoreSourceURL() },
                onClose: { updateManager.dismissDetails() },
                preferredColorScheme: preferredScheme
            )
            .macSheetSize(width: 580, height: 660)
            .preferredColorScheme(preferredScheme)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .preferredColorScheme(preferredScheme)
    }

    private func dismissPadAccounts(_ sheet: AccountsSheetModel, outcome: AccountSheetOutcome?) {
        accountDragOffset = 0
        model.accountsSheet = nil
        sheet.onFinish(outcome)
    }

    @ViewBuilder
    private func navigation(wide: Bool) -> some View {
        if wide {
            let inset = model.railInset
            // 用户决策：iPad 分栏「更多」采用无宽度截断的双栏布局，左栏紧贴悬浮 Rail 保持宽裕可读宽度（消除昵称/邮箱截断与左侧多余空白），右栏设置页保持居中阅读列宽。
            GeometryReader { geo in
                let totalWidth = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
                // `model.railInset` is measured from the physical screen edge and already includes
                // `view.safeAreaInsets.left`; subtract SwiftUI's leading safe area to prevent double-counting.
                let effectiveRailPadding = totalWidth >= 600
                    ? max(0, inset - geo.safeAreaInsets.leading)
                    : 0
                let availableWidth = max(0, geo.size.width - effectiveRailPadding)
                let isLandscapeWide = geo.size.width > geo.size.height && geo.size.width >= 960
                let isCompactSplit = availableWidth < 720
                if PixAPPlatformCapabilities.isMacCatalyst {
                    let fixedColumnWidth: CGFloat = isCompactSplit ? 276 : 336
                    ZStack {
                        Color.pixapGroupedBackground.ignoresSafeArea()
                        NavigationSplitView(columnVisibility: .constant(.all)) {
                            MoreMenuListView(model: model, split: true)
                                .navigationSplitViewColumnWidth(fixedColumnWidth)
                                .toolbar(removing: .sidebarToggle)
                        } detail: {
                            NavigationStack {
                                destinationView(model.selected ?? SettingsDestination.quality.rawValue)
                                    .navigationDestination(for: String.self) { destinationView($0) }
                            }
                            .id(model.selected ?? SettingsDestination.quality.rawValue)
                        }
                        .navigationSplitViewStyle(.balanced)
                        .padding(.leading, effectiveRailPadding)
                    }
                } else {
                    let railLead = max(0, effectiveRailPadding - 8)
                    let sidebarContentWidth: CGFloat = isLandscapeWide ? 408 : (isCompactSplit ? 316 : 364)
                    HStack(spacing: 0) {
                        NavigationStack {
                            MoreMenuListView(model: model, split: true)
                        }
                        .padding(.leading, railLead)
                        .frame(width: railLead + sidebarContentWidth)
                        .background(Color.pixapGroupedBackground.ignoresSafeArea())

                        Rectangle()
                            .fill(Color(uiColor: .separator).opacity(0.28))
                            .frame(width: 0.5)
                            .ignoresSafeArea()

                        NavigationStack {
                            destinationView(model.selected ?? SettingsDestination.quality.rawValue)
                                .navigationDestination(for: String.self) { destinationView($0) }
                        }
                        .id(model.selected ?? SettingsDestination.quality.rawValue)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.pixapGroupedBackground.ignoresSafeArea())
                    }
                    .background(Color.pixapGroupedBackground.ignoresSafeArea())
                }
            }
        } else {
            ZStack {
                Color.pixapGroupedBackground.ignoresSafeArea()
                NavigationStack(path: $model.path) {
                    MoreMenuListView(model: model, split: false)
                        .navigationDestination(for: String.self) { destinationView($0) }
                }
            }
        }
    }

    @ViewBuilder
    private func destinationView(_ key: String) -> some View {
        Group {
            switch SettingsDestination(rawValue: key) ?? .quality {
            case .bookmarks:
                NativeBookmarksContainerView(title: model.l10n("me_tile_bookmarks", fallback: "收藏"))
            case .quality:
                QualitySettingsView(model: model)
            case .theme:
                ThemeSettingsView(model: model)
            case .shield:
                ShieldSettingsView(model: model)
            case .stats:
                StatsRootView(model: model)
            case .data:
                AppDataSettingsView(model: model)
            case .about:
                AboutSettingsView(model: model)
            case .history:
                NativeHistoryContainerView(title: model.l10n("history_record"))
            case .jobs:
                NativeJobsView(title: model.l10n("me_tile_downloads", fallback: "下载"))
            case .board:
                NativeBoardView(title: model.l10n("bulletin_board"))
            case .translation:
                if translationSettings.isFeatureAvailable {
                    AITranslationSettingsView()
                } else {
                    QualitySettingsView(model: model)
                }
            case .novelReader:
                NovelReaderSettingsView(model: model)
            }
        }
        .pixapDisableInteractiveContentPop()
    }
}

// MARK: - More Menu List

struct MoreMenuListView: View {
    @ObservedObject var model: MoreSettingsModel
    @ObservedObject private var translationSettings = TranslationSettingsStore.shared
    @ObservedObject private var updateManager = UpdateManager.shared
    let split: Bool

    var body: some View {
        let _ = model.settingsRevision
        List {
            // 用户决策：3.0「我的」页顶部为用户卡片（含蓝色「我的关注 · N」）与融合四宫格（收藏/历史/下载/统计），移除旧版漫画/小说入口与旧「收藏标签」。
            Section {
                VStack(spacing: 12) {
                    MeHeroCardAndTilesView(model: model, split: split) { dest in
                        if split {
                            model.selected = dest.rawValue
                        } else {
                            model.path.append(dest.rawValue)
                        }
                    }

                    if let updateInfo = updateManager.bannerUpdateInfo {
                        MoreUpdateBannerCard(
                            info: updateInfo,
                            l10n: { key, fallback in model.l10n(key, fallback: fallback) },
                            onDismiss: { updateManager.dismissBannerForSession() },
                            onIgnoreVersion: { updateManager.ignoreVersion(updateInfo) },
                            onNeverCheck: { updateManager.neverCheckUpdates() },
                            onShowDetails: { updateManager.openDetails(for: updateInfo) }
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(.spring(duration: 0.28, bounce: 0.1), value: updateManager.bannerUpdateInfo?.tagName)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            Section(header: Text(model.l10n("setting"))) {
                destinationRow(.quality, title: model.l10n("quality_setting"), symbol: "slider.horizontal.3")
                    .accessibilityIdentifier("settings-more-quality")
                // 用户决策：小说阅读设置外提至「更多 → 设置」翻译上方，改名为「阅读器」；主题设置移入「偏好设置」网络下方。
                destinationRow(
                    .novelReader,
                    title: model.l10n("novel_reading_settings", fallback: "阅读器"),
                    symbol: "text.book.closed"
                )
                .accessibilityIdentifier("settings-more-novel-reader")
                if translationSettings.isFeatureAvailable {
                    destinationRow(.translation, title: model.l10n("translation_title", fallback: "翻译"), symbol: "translate")
                        .accessibilityIdentifier("settings-more-ai-translation")
                }
                // 用户决策：内容过滤与屏蔽统一收口于「更多 → 设置」，不在偏好设置重复放置。
                destinationRow(
                    .shield,
                    title: model.l10n("content_filter_and_shield", fallback: "内容过滤与屏蔽"),
                    symbol: "nosign"
                )
                .accessibilityIdentifier("settings-more-shield")
            }

            Section(header: Text(model.l10n("data_and_about", fallback: "数据与关于"))) {
                destinationRow(.data, title: model.l10n("app_data"), symbol: "folder")
                    .accessibilityIdentifier("settings-more-data")

                destinationRow(
                    .about,
                    title: model.l10n("about"),
                    symbol: "info.circle"
                )
                .accessibilityIdentifier("settings-more-about")

                if model.hasBoardNotices {
                    destinationRow(.board, title: model.l10n("bulletin_board"), symbol: "doc.text")
                        .accessibilityIdentifier("settings-more-board")
                }

                #if targetEnvironment(simulator) || DEBUG
                let hideDemoLogout = ProcessInfo.processInfo.environment["PIXAP_DEMO_HIDE_LOGOUT"] == "1"
                #else
                let hideDemoLogout = false
                #endif
                if model.account != nil && !hideDemoLogout {
                    Button(role: .destructive) { model.logout() } label: {
                        HStack(spacing: PixAPPlatformCapabilities.isMacCatalyst ? 11 : 8) {
                            Image(systemName: "rectangle.portrait.and.arrow.right")
                                .font(PixAPPlatformCapabilities.isMacCatalyst ? .system(size: 15, weight: .medium) : .body)
                                .frame(width: PixAPPlatformCapabilities.isMacCatalyst ? 22 : 28)
                            Text(model.l10n("logout")).font(PixAPPlatformCapabilities.isMacCatalyst ? .system(size: 14.5) : .body)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .macPlainButtonIfNeeded().listRowBackground(Color.pixapCardBackground)
                    .accessibilityIdentifier("settings-more-logout")
                }
            }
        }
        .listStyle(.insetGrouped).listSectionSpacing(12).scrollContentBackground(.hidden)
        .background(Color.pixapGroupedBackground.ignoresSafeArea()).macSettingsPolish().macMoreSidebarLayout()
        .accessibilityIdentifier("settings-page-more")
        .navigationTitle(model.l10n("tab_me", fallback: "我的"))
        .macInlineNavigationTitleIfNeeded()
        .toolbarColorScheme(model.preferredColorScheme, for: .navigationBar)
        .onAppear {
            model.ensureAvatarLoadedIfNeeded()
        }
    }

    private func guestLoginRow() -> some View {
        Button {
            model.openLogin()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .resizable().scaledToFit().foregroundStyle(Color.accentColor)
                    .frame(width: PixAPPlatformCapabilities.isMacCatalyst ? 40 : 48, height: PixAPPlatformCapabilities.isMacCatalyst ? 40 : 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.l10n("login"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(model.l10n("more_login_subtitle", fallback: "登录后同步收藏与关注"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func profileRow(account: AccountRecord) -> some View {
        let emailDetail: String? = account.mailAddress.isEmpty
            ? nil
            : (model.hideEmail ? MoreSettingsModel.maskedEmail(account.mailAddress) : account.mailAddress)

        return Button {
            model.openProfile()
        } label: {
            HStack(spacing: 12) {
                AccountAvatarCircleView(path: model.avatar, size: PixAPPlatformCapabilities.isMacCatalyst ? 40 : 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text(account.name)
                        .font(.headline)
                        .lineLimit(1)
                    if let detail = emailDetail, !detail.isEmpty {
                        HStack(spacing: 6) {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Button {
                                model.toggleHideEmail()
                            } label: {
                                Image(systemName: model.hideEmail ? "eye" : "eye.slash")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func destinationRow(
        _ destination: SettingsDestination,
        title: String,
        detail: String? = nil,
        symbol: String
    ) -> some View {
        let isSelected = model.selected == destination.rawValue
        let content = SettingsRowLabel(title: title, detail: detail, symbol: symbol)

        Group {
            if split {
                Button {
                    model.selected = destination.rawValue
                } label: {
                    HStack {
                        content
                            .fontWeight(isSelected ? .semibold : .regular)
                            .foregroundStyle(isSelected ? Color.accentColor : .primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                NavigationLink(value: destination.rawValue) {
                    content
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        }
        .listRowBackground(Color.pixapCardBackground)
    }

    private func featuredEntryCard(
        title: String,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        PixAPMorePortalEntryCard(
            title: title,
            symbol: symbol,
            tint: tint,
            height: PixAPPlatformCapabilities.isMacCatalyst ? 76 : (split ? 90 : 94),
            action: action
        )
    }

    private func actionRow(title: String, detail: String? = nil, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                SettingsRowLabel(title: title, detail: detail, symbol: symbol)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Account Switcher Sheets

private func accountDeleteConfirmTitle(language: AppLanguage) -> String {
    switch language {
    case .zhCN: return "删除账号"
    case .zhTW: return "刪除帳號"
    case .enUS: return "Remove Account"
    case .ja: return "アカウントを削除"
    case .ko: return "계정 삭제"
    }
}

private func accountDeleteConfirmMessage(for account: AccountSheetEntry, language: AppLanguage) -> String {
    if account.active {
        switch language {
        case .zhCN:
            return "确定要删除当前正在使用的账号「\(account.name)」吗？删除后将自动切换至其他账号或退出当前登录状态。"
        case .zhTW:
            return "確定要刪除目前正在使用的帳號「\(account.name)」嗎？刪除後將自動切換至其他帳號或登出目前登入狀態。"
        case .enUS:
            return "Remove the active account \"\(account.name)\"? You will be switched to another saved account or signed out."
        case .ja:
            return "現在使用中のアカウント「\(account.name)」を削除しますか？削除すると別のアカウントに切り替わるか、ログアウトします。"
        case .ko:
            return "현재 사용 중인 계정 '\(account.name)'을(를) 삭제하시겠습니까? 삭제하면 다른 계정으로 전환되거나 로그아웃됩니다."
        }
    } else {
        switch language {
        case .zhCN:
            return "确定要从本机移除账号「\(account.name)」吗？"
        case .zhTW:
            return "確定要從本機移除帳號「\(account.name)」嗎？"
        case .enUS:
            return "Remove account \"\(account.name)\" from this device?"
        case .ja:
            return "この端末からアカウント「\(account.name)」を削除しますか？"
        case .ko:
            return "이 기기에서 계정 '\(account.name)'을(를) 삭제하시겠습니까?"
        }
    }
}

/// Pure translucent Liquid Glass account switcher for iPad (Requirement #14).
/// Avoids opaque `NavigationStack`/`List` backgrounds so the `.glassEffect(.regular)`
/// refraction & translucency shine cleanly through, and anchors flush near the bottom edge.
private struct PadLiquidGlassAccountSheet: View {
    let sheet: AccountsSheetModel
    let complete: (AccountSheetOutcome?) -> Void

    @State private var pendingDeleteAccount: AccountSheetEntry?

    private var language: AppLanguage {
        PixAPRuntime.shared.settings.language
    }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.primary.opacity(0.22))
                .frame(width: 38, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)

            HStack {
                Button(sheet.cancelTitle) {
                    complete(nil)
                }
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)

                Spacer()

                Text(sheet.title)
                    .font(.headline)
                    .foregroundStyle(.primary)

                Spacer()

                Button {
                    complete(.login)
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            Divider().opacity(0.35)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    if !sheet.accounts.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(sheet.accounts.enumerated()), id: \.element.id) { idx, account in
                                if idx > 0 {
                                    Divider().padding(.leading, 56).opacity(0.30)
                                }
                                HStack(spacing: 12) {
                                    Button {
                                        complete(.select(index: account.index))
                                    } label: {
                                        HStack(spacing: 12) {
                                            AccountAvatarCircleView(
                                                path: account.avatarPath,
                                                size: 36,
                                                placeholderTint: Color.accentColor
                                            )
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(account.name)
                                                    .font(.body.weight(.medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                // 用户决策：账号切换弹窗统一脱敏展示邮箱，防止多账号切换或录屏时明文暴露全部账号邮箱。
                                                if !account.email.isEmpty {
                                                    Text(MoreSettingsModel.maskedEmail(account.email))
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            if account.active {
                                                Image(systemName: "checkmark")
                                                    .foregroundStyle(Color.accentColor)
                                                    .fontWeight(.semibold)
                                            }
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)

                                    if !account.active {
                                        Button(role: .destructive) {
                                            pendingDeleteAccount = account
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.subheadline)
                                                .foregroundStyle(.red)
                                                .frame(width: 32, height: 32)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                            }
                        }
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    Button {
                        complete(.login)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.plus")
                                .foregroundStyle(Color.accentColor)
                            Text(sheet.loginTitle)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 18)
            }
            .frame(maxHeight: 360)
        }
        .background(Color.clear)
        .alert(
            accountDeleteConfirmTitle(language: language),
            isPresented: Binding(
                get: { pendingDeleteAccount != nil },
                set: { if !$0 { pendingDeleteAccount = nil } }
            ),
            presenting: pendingDeleteAccount
        ) { target in
            Button(sheet.cancelTitle, role: .cancel) {
                pendingDeleteAccount = nil
            }
            Button(
                PixAPL10n.text("delete", language: language, fallback: "删除"),
                role: .destructive
            ) {
                pendingDeleteAccount = nil
                complete(.delete(id: target.id))
            }
        } message: { target in
            Text(accountDeleteConfirmMessage(for: target, language: language))
        }
    }
}

private struct NativeAccountSwitcherSheet: View {
    let sheet: AccountsSheetModel
    var preferredColorScheme: ColorScheme? = nil
    let complete: (AccountSheetOutcome?) -> Void

    @State private var pendingDeleteAccount: AccountSheetEntry?

    private var language: AppLanguage {
        PixAPRuntime.shared.settings.language
    }

    var body: some View {
        NavigationStack {
            List {
                if !sheet.accounts.isEmpty {
                    Section {
                        ForEach(sheet.accounts) { account in
                            Button {
                                complete(.select(index: account.index))
                            } label: {
                                HStack(spacing: 12) {
                                    AccountAvatarCircleView(
                                        path: account.avatarPath,
                                        size: 36,
                                        placeholderTint: Color.accentColor
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(account.name).font(.body)
                                        // 用户决策：账号切换弹窗统一脱敏展示邮箱，防止多账号切换或录屏时明文暴露全部账号邮箱。
                                        if !account.email.isEmpty {
                                            Text(MoreSettingsModel.maskedEmail(account.email))
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if account.active {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    pendingDeleteAccount = account
                                } label: {
                                    Label(
                                        PixAPL10n.text("delete", language: language, fallback: "删除"),
                                        systemImage: "trash"
                                    )
                                }
                            }
                            .listRowBackground(Color.pixapCardBackground)
                        }
                    }
                }
                Section {
                    Button {
                        complete(.login)
                    } label: {
                        HStack {
                            Label(sheet.loginTitle, systemImage: "person.badge.plus")
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.pixapCardBackground)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(sheet.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(preferredColorScheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(sheet.cancelTitle) { complete(nil) }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        complete(.login)
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .alert(
                accountDeleteConfirmTitle(language: language),
                isPresented: Binding(
                    get: { pendingDeleteAccount != nil },
                    set: { if !$0 { pendingDeleteAccount = nil } }
                ),
                presenting: pendingDeleteAccount
            ) { target in
                Button(sheet.cancelTitle, role: .cancel) {
                    pendingDeleteAccount = nil
                }
                Button(
                    PixAPL10n.text("delete", language: language, fallback: "删除"),
                    role: .destructive
                ) {
                    pendingDeleteAccount = nil
                    complete(.delete(id: target.id))
                }
            } message: { target in
                Text(accountDeleteConfirmMessage(for: target, language: language))
            }
        }
    }
}

private struct AccountAvatarCircleView: View {
    let path: String?
    let size: CGFloat
    var placeholderTint: Color = .secondary

    @State private var asyncImage: UIImage?
    @State private var loadedPath: String?

    private var targetPixelSize: CGFloat {
        max(64, ceil(size * 3))
    }

    private var resolvedImage: UIImage? {
        guard let path, !path.isEmpty else { return nil }
        if loadedPath == path, let asyncImage {
            return asyncImage
        }
        return NativeArtworkImageLoader.shared.cachedImage(
            path: path,
            url: nil,
            maxPixelDimension: targetPixelSize
        )
    }

    var body: some View {
        Group {
            if let image = resolvedImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(placeholderTint.opacity(0.45))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: path) {
            guard let path, !path.isEmpty else {
                asyncImage = nil
                loadedPath = nil
                return
            }
            let maxPx = targetPixelSize
            if let hit = NativeArtworkImageLoader.shared.cachedImage(path: path, url: nil, maxPixelDimension: maxPx) {
                asyncImage = hit
                loadedPath = path
                return
            }
            let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                NativeArtworkImageLoader.shared.cachedOrLocalImage(path: path, url: nil, maxPixelDimension: maxPx)
            }.value
            guard !Task.isCancelled else { return }
            asyncImage = decoded
            loadedPath = path
        }
    }
}
