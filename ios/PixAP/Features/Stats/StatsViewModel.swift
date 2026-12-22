import LocalAuthentication
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Single-Layer Liquid Glass Segmented Control (SwiftUI Bridge)

/// SwiftUI bridge around `LiquidGlassSegmentedControl` so all Stats & Poster segmented controls
/// strictly uphold the project's single-layer Liquid Glass iron rule (never raw `UISegmentedControl`).
struct StatsLiquidGlassSegmentedBar: UIViewRepresentable {
    let titles: [String]
    @Binding var selectedIndex: Int
    var apportionsWidthsByContent: Bool = false
    var height: CGFloat = 38

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedIndex: $selectedIndex)
    }

    func makeUIView(context: Context) -> LiquidGlassSegmentedControl {
        let control = LiquidGlassSegmentedControl(items: titles)
        control.apportionsSegmentWidthsByContent = apportionsWidthsByContent
        control.preferredControlHeight = height
        control.setSelectedIndex(selectedIndex, animated: false)
        control.addTarget(
            context.coordinator,
            action: #selector(Coordinator.valueChanged(_:)),
            for: .valueChanged
        )
        return control
    }

    func updateUIView(_ uiView: LiquidGlassSegmentedControl, context: Context) {
        context.coordinator.selectedIndex = $selectedIndex
        uiView.apportionsSegmentWidthsByContent = apportionsWidthsByContent
        uiView.preferredControlHeight = height
        if uiView.titles != titles {
            uiView.configure(titles: titles, selectedIndex: selectedIndex)
        } else if uiView.selectedSegmentIndex != selectedIndex {
            uiView.setSelectedIndex(selectedIndex, animated: true)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: LiquidGlassSegmentedControl, context: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let width: CGFloat
        if apportionsWidthsByContent {
            width = min(proposal.width ?? intrinsic.width, intrinsic.width)
        } else {
            width = proposal.width ?? max(intrinsic.width, 260)
        }
        return CGSize(width: max(width, 120), height: height)
    }

    final class Coordinator: NSObject {
        var selectedIndex: Binding<Int>

        init(selectedIndex: Binding<Int>) {
            self.selectedIndex = selectedIndex
        }

        @objc func valueChanged(_ sender: LiquidGlassSegmentedControl) {
            let idx = sender.selectedSegmentIndex
            guard idx >= 0 else { return }
            if selectedIndex.wrappedValue != idx {
                PixAPHaptics.selection()
                withAnimation(.spring(duration: 0.30, bounce: 0.08)) {
                    selectedIndex.wrappedValue = idx
                }
            }
        }
    }
}

// MARK: - Formatting & Palette Tokens

enum StatsPalette {
    static let illust = Color(red: 0.20, green: 0.56, blue: 0.98)
    static let manga = Color(red: 0.97, green: 0.56, blue: 0.18)
    static let ugoira = Color(red: 0.66, green: 0.40, blue: 0.96)
    static let novel = Color(red: 0.16, green: 0.74, blue: 0.68)
    static let handDrawn = Color(red: 0.18, green: 0.74, blue: 0.58)
    static let aiGenerated = Color(red: 0.64, green: 0.44, blue: 0.96)

    static func accentFromSettings() -> Color {
        let rgb = UInt32(truncatingIfNeeded: PixAPRuntime.shared.settings.seedColorARGB)
        return Color(
            red: Double((rgb >> 16) & 255) / 255.0,
            green: Double((rgb >> 8) & 255) / 255.0,
            blue: Double(rgb & 255) / 255.0
        )
    }
}

enum StatsFormatters {
    static func l10n(_ key: String, language: AppLanguage, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    static func durationShort(seconds: Int, language: AppLanguage) -> String {
        let safe = max(0, seconds)
        let hours = safe / 3600
        let mins = (safe % 3600) / 60
        if hours > 0 {
            if mins == 0 {
                return language == .enUS ? "\(hours)h" : "\(hours)\(l10n("stats_unit_hour_short", language: language, fallback: "时"))"
            }
            if language == .enUS {
                return "\(hours)h \(mins)m"
            }
            return "\(hours)\(l10n("stats_unit_hour_short", language: language, fallback: "时"))\(mins)\(l10n("stats_unit_min_short", language: language, fallback: "分"))"
        }
        if mins > 0 {
            return language == .enUS ? "\(mins)m" : "\(mins)\(l10n("stats_unit_min_short", language: language, fallback: "分"))"
        }
        if safe > 0 {
            return language == .enUS ? "<1m" : "<1\(l10n("stats_unit_min_short", language: language, fallback: "分"))"
        }
        return language == .enUS ? "0m" : "0\(l10n("stats_unit_min_short", language: language, fallback: "分"))"
    }

    private static let formatterLock = NSLock()
    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    private nonisolated(unsafe) static var weekFormatters: [AppLanguage: DateFormatter] = [:]
    private nonisolated(unsafe) static var monthFormatters: [AppLanguage: DateFormatter] = [:]

    private static func formatWeekRange(start: Date, end: Date, language: AppLanguage) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        let fmt: DateFormatter
        if let cached = weekFormatters[language] {
            fmt = cached
        } else {
            let f = DateFormatter()
            let locale = Locale(identifier: language.localeIdentifier)
            switch language {
            case .enUS:
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "MMM d"
            case .ko:
                f.locale = locale
                f.dateFormat = "M월 d일"
            default:
                f.locale = locale
                f.dateFormat = "M月d日"
            }
            weekFormatters[language] = f
            fmt = f
        }
        return "\(fmt.string(from: start)) – \(fmt.string(from: end))"
    }

    private static func formatMonth(date: Date, language: AppLanguage) -> String {
        formatterLock.lock()
        defer { formatterLock.unlock() }
        let fmt: DateFormatter
        if let cached = monthFormatters[language] {
            fmt = cached
        } else {
            let f = DateFormatter()
            let locale = Locale(identifier: language.localeIdentifier)
            switch language {
            case .enUS:
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "MMMM yyyy"
            case .ko:
                f.locale = locale
                f.dateFormat = "yyyy년 M월"
            default:
                f.locale = locale
                f.dateFormat = "yyyy年M月"
            }
            monthFormatters[language] = f
            fmt = f
        }
        return fmt.string(from: date)
    }

    static func compactCount(_ value: Int, language: AppLanguage) -> String {
        if value >= 100_000 {
            if language == .zhCN || language == .zhTW || language == .ja {
                let wan = Double(value) / 10_000.0
                return String(format: "%.1f%@", wan, language == .zhTW ? "萬" : "万")
            }
            let k = Double(value) / 1_000.0
            return String(format: "%.1fK", k)
        }
        formatterLock.lock()
        defer { formatterLock.unlock() }
        return decimalFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func novelWords(_ words: Int, language: AppLanguage) -> String {
        if words >= 10_000 && (language == .zhCN || language == .zhTW || language == .ja) {
            let wan = Double(words) / 10_000.0
            let unit = language == .zhTW ? "萬字" : (language == .ja ? "万字" : "万字")
            return String(format: "%.1f%@", wan, unit)
        }
        if words >= 1_000 && language == .enUS {
            return String(format: "%.1fK chars", Double(words) / 1_000.0)
        }
        if language == .ko {
            return "\(compactCount(words, language: language))자"
        }
        if language == .enUS {
            return "\(compactCount(words, language: language)) chars"
        }
        return "\(compactCount(words, language: language))字"
    }

    static func periodTitle(scope: StatsTimeScope, anchorDate: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        switch scope {
        case .week:
            var cal = calendar
            cal.firstWeekday = 2
            guard let interval = cal.dateInterval(of: .weekOfYear, for: anchorDate),
                  let end = cal.date(byAdding: .day, value: 6, to: interval.start) else {
                return l10n("stats_scope_week", language: language, fallback: "本周")
            }
            return formatWeekRange(start: interval.start, end: end, language: language)
        case .month:
            return formatMonth(date: anchorDate, language: language)
        case .year:
            let year = calendar.component(.year, from: anchorDate)
            switch language {
            case .enUS: return "\(year)"
            case .ko: return "\(year)년"
            default: return "\(year)年"
            }
        case .all:
            return l10n("stats_scope_all_title", language: language, fallback: "全部时期")
        }
    }

    static func replayTitle(scope: StatsTimeScope, anchorDate: Date, language: AppLanguage, calendar: Calendar = .current) -> String {
        switch scope {
        case .year:
            let year = calendar.component(.year, from: anchorDate)
            return String(format: l10n("stats_replay_year_title", language: language, fallback: "%d 年度回忆"), year)
        case .all:
            return l10n("stats_replay_all_title", language: language, fallback: "全部回忆")
        case .month, .week:
            let period = periodTitle(scope: .month, anchorDate: anchorDate, language: language, calendar: calendar)
            return String(format: l10n("stats_replay_month_title", language: language, fallback: "%@ 回忆"), period)
        }
    }

    static func monthBadgeLabel(_ monthKey: String, language: AppLanguage) -> String {
        let parts = monthKey.split(separator: "-")
        guard parts.count == 2, let y = Int(parts[0]), let m = Int(parts[1]) else { return monthKey }
        switch language {
        case .enUS:
            var cal = Calendar(identifier: .gregorian)
            cal.locale = Locale(identifier: "en_US_POSIX")
            let symbols = cal.shortMonthSymbols
            let mName = (1...12).contains(m) ? symbols[m - 1] : "\(m)"
            return "\(mName) \(String(y).suffix(2))"
        case .ko:
            return "\(m)월"
        default:
            return "\(m)月"
        }
    }

    static func chronotypeTitle(_ type: StatsChronotype, language: AppLanguage) -> String {
        switch type {
        case .earlyBird: return l10n("stats_chrono_early_bird", language: language, fallback: "晨光探索者")
        case .daylight: return l10n("stats_chrono_daylight", language: language, fallback: "午后漫游者")
        case .twilight: return l10n("stats_chrono_twilight", language: language, fallback: "暮色收藏家")
        case .nightOwl: return l10n("stats_chrono_night_owl", language: language, fallback: "深夜画廊漫游者")
        }
    }

    static func chronotypeSymbol(_ type: StatsChronotype) -> String {
        switch type {
        case .earlyBird: return "sunrise.fill"
        case .daylight: return "sun.max.fill"
        case .twilight: return "sunset.fill"
        case .nightOwl: return "moon.stars.fill"
        }
    }
}

// MARK: - Stats ViewModel (Mandatory Biometric Gate + Snapshot Loader)

@MainActor
final class StatsViewModel: ObservableObject {
    enum LockState: Equatable {
        case checking
        case locked
        case authenticating
        case unlocked
    }

    @Published var lockState: LockState = .checking
    @Published var lockStatusMessage: String?
    @Published var deviceHasPasscode: Bool = true
    @Published var hasAnyStoredData: Bool = false

    @Published var scope: StatsTimeScope = .month
    @Published var anchorDate: Date = Date()
    @Published var hideR18: Bool
    @Published var isTrackingEnabled: Bool
    @Published var isUsingMockData: Bool

    @Published var accountKey: String = BrowsingStatsAccountScope.guestKey
    @Published var accountDisplayName: String = ""
    @Published var snapshot: StatsSnapshot?
    @Published var hiddenTags: [StatsHiddenTagRecord] = []
    @Published var isLoading: Bool = false
    @Published var isClearingStats: Bool = false

    private var observers: [NSObjectProtocol] = []
    private var loadTask: Task<Void, Never>?
    private var gateTask: Task<Void, Never>?
    private var pendingMutationTask: Task<Void, Never>?
    private var scheduledCoalescedReload = false
    private var hasAutoPromptedCurrentVisit = false
    private var isViewVisible = false
    private var isAppInBackground = false

    private var runtime: PixAPRuntime { PixAPRuntime.shared }

    init() {
        self.hideR18 = PixAPRuntime.shared.settings.browsingStatsHideR18
        self.isTrackingEnabled = PixAPRuntime.shared.settings.browsingStatsEnabled
        self.isUsingMockData = PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled

        let nc = NotificationCenter.default
        observers.append(
            nc.addObserver(forName: .pixapBrowsingStatsDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncSettingsAndReload()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: .pixapAccountDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    StatsLocalAuthorAvatarView.invalidateCache(clearResolvedImages: true)
                    guard let self else { return }
                    self.relockImmediately(resetDataState: true)
                    if self.isViewVisible && !self.isAppInBackground {
                        self.handleAppear()
                    }
                }
            }
        )
        observers.append(
            nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    StatsLocalAuthorAvatarView.invalidateCache(clearResolvedImages: true)
                }
            }
        )
        // 用户决策：有统计数据时强制受面容 ID / 密码保护，退后台立即重锁（避免使用 willResignActive 与 Face ID 系统弹窗冲突）。
        observers.append(
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleDidEnterBackground()
                }
            }
        )
        observers.append(
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleWillEnterForeground()
                }
            }
        )
    }

    deinit {
        gateTask?.cancel()
        loadTask?.cancel()
        let nc = NotificationCenter.default
        for observer in observers {
            nc.removeObserver(observer)
        }
    }

    var language: AppLanguage {
        runtime.settings.language
    }

    func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: language, fallback: fallback)
    }

    // MARK: - Conditional Biometric / Passcode Gate

    // 用户决策：有统计数据时（无论已开启还是已暂停）进入统计页必须经过 Face ID / 屏锁验证；
    // 无任何统计数据时（含未开启统计）进入无需验证，直接展示对应引导/等待态。
    func handleAppear() {
        let wasAlreadyVisible = isViewVisible
        isViewVisible = true
        guard !isAppInBackground else { return }

        gateTask?.cancel()
        syncSettingsFromStore()

        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if runtime.isDemoMode, let demoPage = ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] {
            if demoPage == "stats_locked" {
                hasAnyStoredData = true
                deviceHasPasscode = true
                lockState = .locked
                lockStatusMessage = nil
                return
            }
            if demoPage == "stats_paused" {
                hasAnyStoredData = true
                isTrackingEnabled = false
                deviceHasPasscode = true
                lockState = .unlocked
                reload()
                return
            }
            if demoPage == "stats_empty_off" {
                hasAnyStoredData = false
                isTrackingEnabled = false
                isUsingMockData = false
                deviceHasPasscode = true
                lockState = .unlocked
                reload()
                return
            }
            if ["stats", "stats_replay", "stats_poster"].contains(demoPage) {
                hasAnyStoredData = true
                deviceHasPasscode = true
                if let scopeStr = ProcessInfo.processInfo.environment["PIXAP_DEMO_STATS_SCOPE"] {
                    switch scopeStr {
                    case "week": scope = .week
                    case "month": scope = .month
                    case "year": scope = .year
                    case "all": scope = .all
                    default: break
                    }
                }
                lockState = .unlocked
                reload()
                return
            }
        }
        #endif

        if lockState == .unlocked {
            reload()
            return
        }

        // 若正在验证中，或统计页未离开仅因退后台重锁并收起全屏子弹窗而再次触发 onAppear，保持当前锁屏态避免闪白或反复弹 Face ID。
        if lockState == .authenticating || (wasAlreadyVisible && lockState == .locked) {
            return
        }

        lockState = .checking
        lockStatusMessage = nil
        let useMock = runtime.settings.debugMockBrowsingStatsEnabled
        let store = runtime.activeStatsDisplayStore

        gateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if let pendingMutation = self.pendingMutationTask {
                await pendingMutation.value
                guard !Task.isCancelled else { return }
            }
            let activeAccount = await self.runtime.auth.activeAccount()
            guard !Task.isCancelled else { return }
            let key = BrowsingStatsAccountScope.key(forUserId: activeAccount?.userId)
            let hasData: Bool
            if useMock {
                hasData = true
            } else {
                hasData = await Task.detached(priority: .userInitiated) {
                    (try? store.hasAnyData(accountKey: key)) ?? false
                }.value
            }
            guard !Task.isCancelled, self.isViewVisible, !self.isAppInBackground else { return }

            self.accountKey = key
            self.hasAnyStoredData = hasData

            let context = LAContext()
            var authError: NSError?
            let canAuthenticate = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError)
            self.deviceHasPasscode = canAuthenticate

            // 用户决策：演示模式永不锁定（显式预览 stats_locked 除外）；当「历史与统计锁」关闭、无统计数据或设备未设密码时直接放行。
            #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
            let forceLockedDemoPreview = self.runtime.isDemoMode
                && ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "stats_locked"
            #else
            let forceLockedDemoPreview = false
            #endif
            if (self.runtime.isDemoMode && !forceLockedDemoPreview)
                || !self.runtime.settings.historyStatsLockEnabled
                || !hasData
                || !canAuthenticate {
                self.lockState = .unlocked
                self.reload()
                return
            }

            self.lockState = .locked
            if !self.hasAutoPromptedCurrentVisit {
                self.hasAutoPromptedCurrentVisit = true
                self.authenticateToUnlock()
            }
        }
    }

    func handleDisappear() {
        isViewVisible = false
        relockImmediately()
    }

    private func handleDidEnterBackground() {
        isAppInBackground = true
        relockImmediately()
    }

    private func handleWillEnterForeground() {
        isAppInBackground = false
        // 无数据或设备无密码时退后台会置为 .checking，回前台且页面仍可见时重新走门控恢复界面（并感知新设密码或数据变化）；
        // 若已处于 .locked，则静静停留在锁屏页由用户点击「解锁」，避免死循环自动弹 Face ID。
        guard isViewVisible, lockState == .checking else { return }
        handleAppear()
    }

    func relockImmediately(resetDataState: Bool = false) {
        gateTask?.cancel()
        gateTask = nil
        loadTask?.cancel()
        loadTask = nil
        scheduledCoalescedReload = false
        isLoading = false
        hasAutoPromptedCurrentVisit = false
        lockStatusMessage = nil
        snapshot = nil
        hiddenTags = []
        if resetDataState {
            hasAnyStoredData = false
            lockState = .checking
        } else if !runtime.isDemoMode && runtime.settings.historyStatsLockEnabled && hasAnyStoredData && deviceHasPasscode {
            lockState = .locked
        } else {
            lockState = .checking
        }
    }

    func authenticateToUnlock() {
        guard lockState != .authenticating else { return }

        #if targetEnvironment(simulator) || (targetEnvironment(macCatalyst) && DEBUG)
        if runtime.isDemoMode, ProcessInfo.processInfo.environment["PIXAP_DEMO_PAGE"] == "stats_locked" {
            // In automated locked-state screenshot preview, stay locked unless user taps Unlock manually.
        }
        #endif

        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            deviceHasPasscode = false
            lockState = .unlocked
            reload()
            return
        }

        deviceHasPasscode = true
        lockState = .authenticating
        lockStatusMessage = nil
        let reason = l10n("stats_auth_reason", fallback: "验证身份以查看本地浏览统计")

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, _ in
            Task { @MainActor [weak self] in
                guard let self, self.lockState == .authenticating else { return }
                if success && self.isViewVisible && !self.isAppInBackground {
                    PixAPHaptics.notification(.success)
                    withAnimation(.spring(duration: 0.34, bounce: 0.08)) {
                        self.lockState = .unlocked
                    }
                    self.lockStatusMessage = nil
                    self.reload()
                } else if !self.isViewVisible || self.isAppInBackground {
                    self.relockImmediately()
                } else {
                    self.lockState = .locked
                    self.lockStatusMessage = self.l10n("lock_minimal_failed", fallback: "验证未通过，请重试")
                }
            }
        }
    }

    // MARK: - Data & Controls

    func syncSettingsFromStore() {
        isTrackingEnabled = runtime.settings.browsingStatsEnabled
        hideR18 = runtime.settings.browsingStatsHideR18
        isUsingMockData = runtime.settings.debugMockBrowsingStatsEnabled
    }

    private func syncSettingsAndReload() {
        syncSettingsFromStore()
        scheduleCoalescedReload()
    }

    private func scheduleCoalescedReload() {
        guard isViewVisible && !isAppInBackground && lockState == .unlocked else { return }
        guard !scheduledCoalescedReload else { return }
        scheduledCoalescedReload = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.scheduledCoalescedReload = false
            guard self.isViewVisible && !self.isAppInBackground && self.lockState == .unlocked else { return }
            self.reload()
        }
    }

    func reload() {
        loadTask?.cancel()
        isLoading = true
        let currentScope = scope
        let currentAnchor = anchorDate
        let currentHideR18 = hideR18

        loadTask = Task { [weak self] in
            guard let self else { return }
            if let pendingMutation = self.pendingMutationTask {
                await pendingMutation.value
                guard !Task.isCancelled else { return }
            }
            let activeAccount = await self.runtime.auth.activeAccount()
            let key = BrowsingStatsAccountScope.key(forUserId: activeAccount?.userId)
            let displayName = activeAccount?.name ?? self.l10n("stats_guest_account", fallback: "游客")
            let useMock = self.runtime.settings.debugMockBrowsingStatsEnabled
            let store = self.runtime.activeStatsDisplayStore

            let result: (StatsSnapshot?, [StatsHiddenTagRecord]) = await Task.detached(priority: .userInitiated) {
                if useMock {
                    store.seedDemoStatsIfNeeded(targetAccountKey: key)
                }
                let snap = try? store.buildSnapshot(
                    accountKey: key,
                    scope: currentScope,
                    anchorDate: currentAnchor,
                    hideR18: currentHideR18
                )
                let hidden = (try? store.hiddenTags(accountKey: key)) ?? []
                return (snap, hidden)
            }.value

            guard !Task.isCancelled, self.lockState == .unlocked, !self.isAppInBackground else { return }
            self.accountKey = key
            self.accountDisplayName = displayName
            self.hasAnyStoredData = result.0?.hasAnyRawDataInAccount ?? false
            withAnimation(.spring(duration: 0.28, bounce: 0.05)) {
                self.snapshot = result.0
                self.hiddenTags = result.1
                self.isLoading = false
            }
        }
    }

    func selectScope(_ newScope: StatsTimeScope) {
        guard scope != newScope else { return }
        scope = newScope
        reload()
    }

    func stepPeriod(by delta: Int) {
        let cal = Calendar.current
        let next: Date?
        switch scope {
        case .week: next = cal.date(byAdding: .weekOfYear, value: delta, to: anchorDate)
        case .month: next = cal.date(byAdding: .month, value: delta, to: anchorDate)
        case .year: next = cal.date(byAdding: .year, value: delta, to: anchorDate)
        case .all: next = nil
        }
        guard let next else { return }
        // Prevent stepping into the future beyond today's period.
        if delta > 0 && isPeriodInFuture(next, scope: scope, calendar: cal) {
            return
        }
        PixAPHaptics.selection()
        anchorDate = min(next, Date())
        reload()
    }

    var canStepForward: Bool {
        guard scope != .all else { return false }
        let cal = Calendar.current
        let next: Date?
        switch scope {
        case .week: next = cal.date(byAdding: .weekOfYear, value: 1, to: anchorDate)
        case .month: next = cal.date(byAdding: .month, value: 1, to: anchorDate)
        case .year: next = cal.date(byAdding: .year, value: 1, to: anchorDate)
        case .all: next = nil
        }
        guard let next else { return false }
        return !isPeriodInFuture(next, scope: scope, calendar: cal)
    }

    private func isPeriodInFuture(_ date: Date, scope: StatsTimeScope, calendar: Calendar) -> Bool {
        let now = Date()
        switch scope {
        case .week:
            var cal = calendar
            cal.firstWeekday = 2
            guard let targetInt = cal.dateInterval(of: .weekOfYear, for: date),
                  let nowInt = cal.dateInterval(of: .weekOfYear, for: now) else { return false }
            return targetInt.start > nowInt.start
        case .month:
            let a = calendar.dateComponents([.year, .month], from: date)
            let b = calendar.dateComponents([.year, .month], from: now)
            return (a.year ?? 0, a.month ?? 0) > (b.year ?? 0, b.month ?? 0)
        case .year:
            return calendar.component(.year, from: date) > calendar.component(.year, from: now)
        case .all:
            return false
        }
    }

    func setTrackingEnabled(_ enabled: Bool) {
        PixAPHaptics.impact(.light)
        let storeWillNotify = runtime.settings.browsingStatsEnabled != enabled
        isTrackingEnabled = enabled
        runtime.settings.browsingStatsEnabled = enabled
        // Setter emits `.pixapBrowsingStatsDidChange` -> `syncSettingsAndReload()`; only trigger manually if store already matched.
        if !storeWillNotify {
            scheduleCoalescedReload()
        }
    }

    func setHideR18(_ hidden: Bool) {
        PixAPHaptics.impact(.light)
        let storeWillNotify = runtime.settings.browsingStatsHideR18 != hidden
        hideR18 = hidden
        runtime.settings.browsingStatsHideR18 = hidden
        if !storeWillNotify {
            scheduleCoalescedReload()
        }
    }

    /// Chains all SQLite write mutations (`hideTag`, `unhideTag`, `clearAccount`, `clearAll`)
    /// into a single FIFO serial task chain so user actions always execute strictly in click order.
    private func enqueueSerialMutation(_ operation: @escaping @MainActor () async -> Void) {
        let previous = pendingMutationTask
        let mutationId = UUID()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await operation()
            if let self, self.latestMutationID == mutationId {
                self.pendingMutationTask = nil
            }
        }
        latestMutationID = mutationId
        pendingMutationTask = task
    }

    private var latestMutationID = UUID()

    func hideTag(_ tagName: String) {
        let key = accountKey
        let store = runtime.activeStatsDisplayStore
        PixAPHaptics.impact(.light)
        enqueueSerialMutation {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.hideTag(accountKey: key, tagName: tagName)
                }.value
                NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
            } catch {
                PixAPHaptics.notification(.error)
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func unhideTag(_ tagName: String) {
        let key = accountKey
        let store = runtime.activeStatsDisplayStore
        PixAPHaptics.impact(.light)
        enqueueSerialMutation {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.unhideTag(accountKey: key, tagName: tagName)
                }.value
                NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
            } catch {
                PixAPHaptics.notification(.error)
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func clearCurrentAccountStats() {
        guard !isClearingStats else { return }
        isClearingStats = true
        loadTask?.cancel()
        loadTask = nil
        let key = accountKey
        let store = runtime.activeStatsDisplayStore

        enqueueSerialMutation { [weak self] in
            defer { self?.isClearingStats = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.clearAccount(key)
                }.value
                let mockChanged = PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled
                if mockChanged {
                    self?.isUsingMockData = false
                    PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled = false
                }
                StatsLocalAuthorAvatarView.invalidateCache(clearResolvedImages: false)
                self?.snapshot = nil
                self?.hiddenTags = []
                self?.hasAnyStoredData = false
                PixAPHaptics.notification(.success)
                NativeHUD.showSuccess(
                    PixAPL10n.text("stats_cleared_toast", language: PixAPRuntime.shared.settings.language, fallback: "已清除统计数据")
                )
                if !mockChanged {
                    NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
                }
            } catch {
                PixAPHaptics.notification(.error)
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    func clearAllAccountsStats() {
        guard !isClearingStats else { return }
        isClearingStats = true
        loadTask?.cancel()
        loadTask = nil
        let store = runtime.activeStatsDisplayStore

        enqueueSerialMutation { [weak self] in
            defer { self?.isClearingStats = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    try store.clearAll()
                }.value
                let mockChanged = PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled
                if mockChanged {
                    self?.isUsingMockData = false
                    PixAPRuntime.shared.settings.debugMockBrowsingStatsEnabled = false
                }
                StatsLocalAuthorAvatarView.invalidateCache(clearResolvedImages: false)
                self?.snapshot = nil
                self?.hiddenTags = []
                self?.hasAnyStoredData = false
                PixAPHaptics.notification(.success)
                NativeHUD.showSuccess(
                    PixAPL10n.text("stats_cleared_toast", language: PixAPRuntime.shared.settings.language, fallback: "已清除统计数据")
                )
                if !mockChanged {
                    NotificationCenter.default.postOnMain(name: .pixapBrowsingStatsDidChange)
                }
            } catch {
                PixAPHaptics.notification(.error)
                NativeHUD.showError(error.localizedDescription)
            }
        }
    }

    /// Asynchronously builds a fresh snapshot tailored for Replay or Poster off the main actor.
    func loadCustomSnapshot(
        scope overrideScope: StatsTimeScope? = nil,
        hideR18 overrideHideR18: Bool? = nil
    ) async -> StatsSnapshot? {
        guard lockState == .unlocked else { return nil }
        let targetScope = overrideScope ?? (scope == .week ? .month : scope)
        let targetHide = overrideHideR18 ?? hideR18
        let targetAccountKey = accountKey
        let targetAnchorDate = anchorDate

        if let existing = snapshot,
           existing.accountKey == targetAccountKey,
           existing.scope == targetScope,
           existing.anchorDate == targetAnchorDate,
           existing.hideR18 == targetHide {
            return existing
        }

        let useMock = runtime.settings.debugMockBrowsingStatsEnabled
        let store = runtime.activeStatsDisplayStore
        let built: StatsSnapshot? = await Task.detached(priority: .userInitiated) {
            if useMock {
                store.seedDemoStatsIfNeeded(targetAccountKey: targetAccountKey)
            }
            return try? store.buildSnapshot(
                accountKey: targetAccountKey,
                scope: targetScope,
                anchorDate: targetAnchorDate,
                hideR18: targetHide
            )
        }.value

        guard !Task.isCancelled, lockState == .unlocked else { return nil }
        return built
    }

    /// Builds a fresh snapshot tailored for Replay or Poster (e.g., if user flips hideR18 inside Poster Studio).
    func buildCustomSnapshot(scope overrideScope: StatsTimeScope? = nil, hideR18 overrideHideR18: Bool? = nil) -> StatsSnapshot? {
        guard lockState == .unlocked else { return nil }
        let targetScope = overrideScope ?? (scope == .week ? .month : scope)
        let targetHide = overrideHideR18 ?? hideR18
        let store = runtime.activeStatsDisplayStore
        if runtime.settings.debugMockBrowsingStatsEnabled {
            store.seedDemoStatsIfNeeded(targetAccountKey: accountKey)
        }
        return try? store.buildSnapshot(
            accountKey: accountKey,
            scope: targetScope,
            anchorDate: anchorDate,
            hideR18: targetHide
        )
    }
}
