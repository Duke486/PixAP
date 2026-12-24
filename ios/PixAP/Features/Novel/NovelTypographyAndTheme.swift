import CoreText
import PixAPCore
import SwiftUI
import UIKit

// MARK: - Reader Theme & Typography

enum NovelReaderTheme: String, CaseIterable, Identifiable {
    case auto
    case paper
    case sepia
    case sage
    case night

    var id: String { rawValue }

    /// Backward-compatible initializer mapping legacy `"calm"` to `.sage`.
    init(persistedRawValue: String?) {
        switch persistedRawValue {
        case "paper": self = .paper
        case "sepia": self = .sepia
        case "sage", "calm": self = .sage
        case "night": self = .night
        default: self = .auto
        }
    }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .auto: return PixAPL10n.text("novel_theme_auto", language: lang, fallback: "跟随")
        case .paper: return PixAPL10n.text("novel_theme_paper", language: lang, fallback: "纸白")
        case .sepia: return PixAPL10n.text("novel_theme_sepia", language: lang, fallback: "羊皮纸")
        case .sage: return PixAPL10n.text("novel_theme_sage", language: lang, fallback: "护眼绿")
        case .night: return PixAPL10n.text("novel_theme_night", language: lang, fallback: "纯黑")
        }
    }

    var backgroundColor: Color {
        switch self {
        case .auto: return Color.pixapGroupedBackground
        case .paper: return Color(red: 0.992, green: 0.992, blue: 0.985)
        case .sepia: return Color(red: 0.961, green: 0.933, blue: 0.875)
        case .sage: return Color(red: 0.886, green: 0.937, blue: 0.894)
        case .night: return Color.black // OLED pure black
        }
    }

    var surfaceColor: Color {
        switch self {
        case .auto: return Color.pixapCardBackground
        case .paper: return Color(red: 0.955, green: 0.955, blue: 0.962)
        case .sepia: return Color(red: 0.922, green: 0.886, blue: 0.816)
        case .sage: return Color(red: 0.835, green: 0.898, blue: 0.847)
        case .night: return Color(red: 0.075, green: 0.075, blue: 0.086)
        }
    }

    var primaryTextColor: Color {
        switch self {
        case .auto: return .primary
        case .paper: return Color(red: 0.11, green: 0.11, blue: 0.12)
        case .sepia: return Color(red: 0.23, green: 0.18, blue: 0.13)
        case .sage: return Color(red: 0.13, green: 0.20, blue: 0.15)
        case .night: return Color(red: 0.82, green: 0.82, blue: 0.85)
        }
    }

    var secondaryTextColor: Color {
        switch self {
        case .auto: return .secondary
        case .paper: return Color(red: 0.42, green: 0.42, blue: 0.46)
        case .sepia: return Color(red: 0.47, green: 0.40, blue: 0.32)
        case .sage: return Color(red: 0.34, green: 0.44, blue: 0.37)
        case .night: return Color(red: 0.54, green: 0.54, blue: 0.58)
        }
    }

    var primaryUITextColor: UIColor {
        switch self {
        case .auto: return .label
        case .paper: return UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
        case .sepia: return UIColor(red: 0.23, green: 0.18, blue: 0.13, alpha: 1)
        case .sage: return UIColor(red: 0.13, green: 0.20, blue: 0.15, alpha: 1)
        case .night: return UIColor(red: 0.82, green: 0.82, blue: 0.85, alpha: 1)
        }
    }

    var secondaryUITextColor: UIColor {
        switch self {
        case .auto: return .secondaryLabel
        case .paper: return UIColor(red: 0.42, green: 0.42, blue: 0.46, alpha: 1)
        case .sepia: return UIColor(red: 0.47, green: 0.40, blue: 0.32, alpha: 1)
        case .sage: return UIColor(red: 0.34, green: 0.44, blue: 0.37, alpha: 1)
        case .night: return UIColor(red: 0.54, green: 0.54, blue: 0.58, alpha: 1)
        }
    }

    var backgroundUIColor: UIColor {
        switch self {
        case .auto: return .pixapGroupedBackground
        case .paper: return UIColor(red: 0.992, green: 0.992, blue: 0.985, alpha: 1)
        case .sepia: return UIColor(red: 0.961, green: 0.933, blue: 0.875, alpha: 1)
        case .sage: return UIColor(red: 0.886, green: 0.937, blue: 0.894, alpha: 1)
        case .night: return .black
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .paper, .sepia, .sage: return .light
        case .night: return .dark
        }
    }

    var uiUserInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .auto: return .unspecified
        case .paper, .sepia, .sage: return .light
        case .night: return .dark
        }
    }
}

enum NovelFontChoice: String, CaseIterable, Identifiable {
    case system
    case serif
    case kaiti
    case fangsong
    case rounded

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .system: return PixAPL10n.text("novel_font_system", language: lang, fallback: "苹方")
        case .serif: return PixAPL10n.text("novel_font_serif", language: lang, fallback: "宋体")
        case .kaiti: return PixAPL10n.text("novel_font_kaiti", language: lang, fallback: "楷体")
        case .fangsong: return PixAPL10n.text("novel_font_fangsong", language: lang, fallback: "仿宋")
        case .rounded: return PixAPL10n.text("novel_font_rounded", language: lang, fallback: "圆体")
        }
    }

    var previewGlyph: String {
        switch self {
        case .system: return "永"
        case .serif: return "宋"
        case .kaiti: return "楷"
        case .fangsong: return "仿"
        case .rounded: return "圆"
        }
    }

    /// Official Apple Simplified Chinese PostScript font names (preinstalled on macOS,
    /// downloadable on-demand via CoreText on iOS/iPadOS). Never includes Japanese-only
    /// Hiragino fallbacks so Simplified Chinese never splits into 2-3 mixed fonts.
    var regularCandidates: [String] {
        switch self {
        case .system:
            return ["PingFangSC-Regular"]
        case .serif:
            return ["STSongti-SC-Regular", "SongtiSC-Regular", "STSongti-SC-Light"]
        case .kaiti:
            return ["STKaitiSC-Regular", "KaitiSC-Regular"]
        case .fangsong:
            return ["STFangsong", "STFangsong-Regular", "FangSong"]
        case .rounded:
            return ["STYuanti-SC-Regular", "YuantiSC-Regular"]
        }
    }

    var boldCandidates: [String] {
        switch self {
        case .system:
            return ["PingFangSC-Semibold", "PingFangSC-Medium"]
        case .serif:
            return ["STSongti-SC-Bold", "SongtiSC-Bold", "STSongti-SC-Regular"]
        case .kaiti:
            return ["STKaitiSC-Bold", "KaitiSC-Bold", "STKaitiSC-Regular"]
        case .fangsong:
            return ["STFangsong", "STFangsong-Regular", "FangSong"]
        case .rounded:
            return ["STYuanti-SC-Bold", "YuantiSC-Bold", "STYuanti-SC-Regular"]
        }
    }

    /// Primary PostScript descriptors requested from Apple's official on-demand CoreText font catalog.
    var downloadableDescriptorNames: [String] {
        switch self {
        case .system:
            return []
        case .serif:
            return ["STSongti-SC-Regular", "STSongti-SC-Bold"]
        case .kaiti:
            return ["STKaitiSC-Regular", "STKaitiSC-Bold"]
        case .fangsong:
            return ["STFangsong"]
        case .rounded:
            return ["STYuanti-SC-Regular", "STYuanti-SC-Bold"]
        }
    }
}

/// Manages genuine full-coverage CJK fonts and Apple CoreText on-demand font downloads on iOS/iPadOS.
/// Strictly verifies Simplified Chinese glyph coverage so a font is NEVER enabled partially or
/// substituted with a Japanese-only font that creates mixed-typeface sentences.
@MainActor
final class NovelFontManager: ObservableObject {
    static let shared = NovelFontManager()

    private static let persistedDownloadedKey = "pixap.novel.downloaded_font_choices"

    @Published private(set) var installedChoices: Set<NovelFontChoice> = [.system]
    @Published private(set) var downloadingProgress: [NovelFontChoice: Double] = [:]
    @Published private(set) var stalledChoices: Set<NovelFontChoice> = []
    @Published private(set) var reactivatingChoices: Set<NovelFontChoice> = []
    @Published private(set) var persistedDownloadedChoices: Set<NovelFontChoice> = []
    @Published private(set) var lastDownloadErrorChoice: NovelFontChoice?
    @Published private(set) var lastDownloadErrorMessage: String?
    @Published private(set) var fontRevision: Int = 0

    private nonisolated static let coverageCacheLock = NSLock()
    private nonisolated(unsafe) static var coverageCache: [String: Bool] = [:]
    /// Simplified Chinese + CJK probe scalars absent from Japanese-only fonts like Hiragino Mincho.
    private nonisolated static let simplifiedChineseProbeScalars: [UTF32Char] = "这说们为个国学书时来".unicodeScalars.map(\.value)
    private var pendingCompletions: [NovelFontChoice: [@MainActor (Bool) -> Void]] = [:]
    private var activeMatchStates: [NovelFontChoice: CoreTextMatchCallbackState] = [:]
    private var watchdogTasks: [NovelFontChoice: Task<Void, Never>] = [:]

    /// Thread-safe mutable callback state for CoreText's background progress handler closure.
    // 用户决策：阅读器字体下载支持实时百分比进度、停滞检测、超时取消与明确错误提示，避免 CoreText 挂起时无限转圈。
    private final class CoreTextMatchCallbackState: @unchecked Sendable {
        private let lock = NSLock()
        private var didComplete = false
        private var didActuallyDownload = false
        private var isCancelled = false
        private var isStalled = false
        private var hasReceivedByteProgress = false
        private var lastActivityAt: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()

        func markDownloaded() {
            lock.withLock {
                didActuallyDownload = true
                hasReceivedByteProgress = true
                isStalled = false
                lastActivityAt = CFAbsoluteTimeGetCurrent()
            }
        }

        func recordActivity(stalled: Bool = false) {
            lock.withLock {
                isStalled = stalled
                if !stalled {
                    lastActivityAt = CFAbsoluteTimeGetCurrent()
                }
            }
        }

        func shouldContinue() -> Bool {
            lock.withLock { !didComplete && !isCancelled }
        }

        func snapshotStatus() -> (completed: Bool, stalled: Bool, hasProgress: Bool, idleSeconds: CFAbsoluteTime) {
            lock.withLock {
                (didComplete || isCancelled, isStalled, hasReceivedByteProgress, CFAbsoluteTimeGetCurrent() - lastActivityAt)
            }
        }

        func cancelOnce() -> Bool {
            lock.withLock {
                guard !didComplete && !isCancelled else { return false }
                isCancelled = true
                didComplete = true
                return true
            }
        }

        func markCompletedOnce() -> (shouldProceed: Bool, didDownload: Bool) {
            lock.withLock {
                guard !didComplete && !isCancelled else { return (false, didActuallyDownload) }
                didComplete = true
                return (true, didActuallyDownload)
            }
        }
    }

    private init() {
        persistedDownloadedChoices = loadPersistedDownloadedChoices()
        refreshInstalledChoices()
        reactivatePersistedFontsIfNeeded()
    }

    private func loadPersistedDownloadedChoices() -> Set<NovelFontChoice> {
        let rawValues = UserDefaults.standard.stringArray(forKey: Self.persistedDownloadedKey) ?? []
        return Set(rawValues.compactMap { NovelFontChoice(rawValue: $0) }.filter { $0 != .system })
    }

    private func markPersistedDownloaded(_ choice: NovelFontChoice) {
        guard choice != .system else { return }
        if persistedDownloadedChoices.insert(choice).inserted {
            let sorted = persistedDownloadedChoices.map(\.rawValue).sorted()
            UserDefaults.standard.set(sorted, forKey: Self.persistedDownloadedKey)
        }
    }

    private func drainPendingCompletions(for choice: NovelFontChoice, success: Bool) {
        let callbacks = pendingCompletions.removeValue(forKey: choice) ?? []
        for cb in callbacks {
            cb(success)
        }
    }

    private func cleanupTransferTracking(for choice: NovelFontChoice) {
        watchdogTasks.removeValue(forKey: choice)?.cancel()
        activeMatchStates.removeValue(forKey: choice)
        reactivatingChoices.remove(choice)
        downloadingProgress.removeValue(forKey: choice)
        stalledChoices.remove(choice)
    }

    func clearDownloadError(for choice: NovelFontChoice? = nil) {
        if choice == nil || lastDownloadErrorChoice == choice {
            lastDownloadErrorChoice = nil
            lastDownloadErrorMessage = nil
        }
    }

    func isStalled(_ choice: NovelFontChoice) -> Bool {
        stalledChoices.contains(choice)
    }

    func cancelDownload(_ choice: NovelFontChoice) {
        guard let state = activeMatchStates[choice] else {
            cleanupTransferTracking(for: choice)
            drainPendingCompletions(for: choice, success: false)
            return
        }
        _ = state.cancelOnce()
        cleanupTransferTracking(for: choice)
        clearDownloadError(for: choice)
        drainPendingCompletions(for: choice, success: false)
    }

    private nonisolated static func resolvedProgressFraction(
        from dict: NSDictionary,
        previous: Double
    ) -> Double {
        var fraction: Double = 0
        if let pct = dict[kCTFontDescriptorMatchingPercentage as String] as? Double, pct.isFinite, pct > 0 {
            fraction = pct / 100.0
        }
        if let downloaded = dict[kCTFontDescriptorMatchingTotalDownloadedSize as String] as? Double,
           let total = dict[kCTFontDescriptorMatchingTotalAssetSize as String] as? Double,
           downloaded.isFinite, total.isFinite, total > 0, downloaded >= 0 {
            fraction = max(fraction, downloaded / total)
        }
        if fraction <= 0 {
            return max(previous, 0.08)
        }
        return min(0.96, max(previous, fraction))
    }

    private nonisolated static func userFacingErrorMessage(
        for error: NSError?,
        choice: NovelFontChoice
    ) -> String {
        if let error {
            if error.domain == NSURLErrorDomain {
                switch error.code {
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                    return novelSharedL10nFormat(
                        "novel_font_download_offline_format",
                        fallback: "当前无网络连接，无法下载「%@」字体",
                        choice.title
                    )
                case NSURLErrorTimedOut:
                    return novelSharedL10nFormat(
                        "novel_font_download_timeout_format",
                        fallback: "「%@」字体下载超时，请检查网络连接后重试",
                        choice.title
                    )
                default:
                    break
                }
            }
        }
        return novelSharedL10nFormat(
            "novel_font_download_failed_format",
            fallback: "「%@」字体下载失败，请检查网络连接",
            choice.title
        )
    }

    private func startWatchdog(
        for choice: NovelFontChoice,
        state: CoreTextMatchCallbackState,
        isSilentReactivation: Bool
    ) {
        watchdogTasks[choice]?.cancel()
        watchdogTasks[choice] = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.activeMatchStates[choice] === state else { return }
                let status = state.snapshotStatus()
                if status.completed { return }
                let timeoutThreshold: CFAbsoluteTime = (status.stalled || !status.hasProgress) ? 20.0 : 35.0
                if status.idleSeconds >= timeoutThreshold {
                    guard state.cancelOnce() else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    if !isSilentReactivation || hadWaiters {
                        let msg = novelSharedL10nFormat(
                            "novel_font_download_timeout_format",
                            fallback: "「%@」字体下载超时，请检查网络连接后重试",
                            choice.title
                        )
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = msg
                        NativeHUD.showError(msg)
                    }
                    self.drainPendingCompletions(for: choice, success: false)
                    return
                }
            }
        }
    }

    // 用户决策：同步缓存正/负 CJK 字体覆盖探测结果（在刷新或下载完成时失效负缓存），消除未安装字体导致的主线程高频 CoreText 查询。
    nonisolated static func hasFullCJKCoverage(postScriptName: String) -> Bool {
        coverageCacheLock.lock()
        if let cached = coverageCache[postScriptName] {
            coverageCacheLock.unlock()
            return cached
        }
        coverageCacheLock.unlock()

        func storeAndReturn(_ value: Bool) -> Bool {
            coverageCacheLock.lock()
            coverageCache[postScriptName] = value
            coverageCacheLock.unlock()
            return value
        }

        // Verify the font is actually registered/installed (not a synthetic fallback descriptor).
        let attrs = [kCTFontNameAttribute: postScriptName] as CFDictionary
        let desc = CTFontDescriptorCreateWithAttributes(attrs)
        let ctFont: CTFont
        if let matched = CTFontDescriptorCreateMatchingFontDescriptor(desc, nil) {
            ctFont = CTFontCreateWithFontDescriptor(matched, 16, nil)
        } else if let uiFont = UIFont(name: postScriptName, size: 16) {
            ctFont = uiFont as CTFont
        } else {
            return storeAndReturn(false)
        }
        let actualName = CTFontCopyPostScriptName(ctFont) as String
        let normalizedExpected = postScriptName.lowercased().replacingOccurrences(of: "-", with: "")
        let normalizedActual = actualName.lowercased().replacingOccurrences(of: "-", with: "")
        guard actualName.caseInsensitiveCompare(postScriptName) == .orderedSame
                || normalizedActual == normalizedExpected
                || normalizedActual.contains(normalizedExpected) else {
            return storeAndReturn(false)
        }
        let charset = CTFontCopyCharacterSet(ctFont)
        let covered = simplifiedChineseProbeScalars.allSatisfy { CFCharacterSetIsLongCharacterMember(charset, $0) }
        return storeAndReturn(covered)
    }

    nonisolated static func resolveInstalledFontName(for choice: NovelFontChoice, bold: Bool) -> String? {
        let list = bold ? choice.boldCandidates : choice.regularCandidates
        for name in list where hasFullCJKCoverage(postScriptName: name) {
            return name
        }
        return nil
    }

    private nonisolated static func clearCoverageCache(for choice: NovelFontChoice) {
        coverageCacheLock.withLock {
            for n in choice.regularCandidates + choice.boldCandidates {
                coverageCache.removeValue(forKey: n)
            }
        }
    }

    private nonisolated static func clearNegativeCoverageCache() {
        coverageCacheLock.withLock {
            coverageCache = coverageCache.filter { $0.value }
        }
    }

    func refreshInstalledChoices() {
        Self.clearNegativeCoverageCache()
        var next: Set<NovelFontChoice> = [.system]
        for choice in NovelFontChoice.allCases where choice != .system {
            if Self.resolveInstalledFontName(for: choice, bold: false) != nil {
                next.insert(choice)
                markPersistedDownloaded(choice)
            }
        }
        installedChoices = next
    }

    func isInstalled(_ choice: NovelFontChoice) -> Bool {
        installedChoices.contains(choice)
    }

    func isReactivating(_ choice: NovelFontChoice) -> Bool {
        reactivatingChoices.contains(choice)
    }

    /// Re-registers CoreText on-demand fonts cached on disk by iOS MobileAsset into the current app process
    /// so cold launches never lose previously downloaded fonts or flash cloud download icons.
    func reactivatePersistedFontsIfNeeded() {
        var targets = persistedDownloadedChoices
        let savedFamily = PixAPRuntime.shared.settings.novelReaderFontFamily
        if let savedChoice = NovelFontChoice(rawValue: savedFamily), savedChoice != .system {
            targets.insert(savedChoice)
        }
        for choice in targets {
            reactivateIfNeeded(choice)
        }
    }

    /// Silently reactivates a single CoreText on-demand font from local MobileAsset storage if not yet
    /// registered in this process. Only surfaces download progress if iOS actually purged the asset cache.
    func reactivateIfNeeded(_ choice: NovelFontChoice) {
        guard choice != .system,
              !isInstalled(choice),
              !reactivatingChoices.contains(choice),
              downloadingProgress[choice] == nil else {
            return
        }
        guard !choice.downloadableDescriptorNames.isEmpty else { return }
        reactivatingChoices.insert(choice)
        startCoreTextMatch(for: choice, isSilentReactivation: true)
    }

    /// Downloads an Apple-hosted Simplified Chinese font on demand via CoreText if not yet present.
    /// Merges concurrent requests (including taps while `reactivateIfNeeded` is running) so callbacks never drop.
    func ensureInstalled(_ choice: NovelFontChoice, completion: @escaping @MainActor (Bool) -> Void) {
        clearDownloadError()
        if isInstalled(choice) {
            markPersistedDownloaded(choice)
            completion(true)
            return
        }
        guard !choice.downloadableDescriptorNames.isEmpty else {
            completion(false)
            return
        }
        // Merge with any already in-flight download or cold-start reactivation instead of dropping the callback.
        if downloadingProgress[choice] != nil || reactivatingChoices.contains(choice) {
            pendingCompletions[choice, default: []].append(completion)
            if downloadingProgress[choice] == nil {
                downloadingProgress[choice] = 0.05
            }
            return
        }

        refreshInstalledChoices()
        if isInstalled(choice) {
            markPersistedDownloaded(choice)
            completion(true)
            return
        }

        pendingCompletions[choice, default: []].append(completion)
        downloadingProgress[choice] = 0.05
        startCoreTextMatch(for: choice, isSilentReactivation: false)
    }

    private func startCoreTextMatch(for choice: NovelFontChoice, isSilentReactivation: Bool) {
        let names = choice.downloadableDescriptorNames
        let descriptors = names.map { name in
            CTFontDescriptorCreateWithAttributes([kCTFontNameAttribute: name] as CFDictionary)
        } as CFArray

        let callbackState = CoreTextMatchCallbackState()
        activeMatchStates[choice] = callbackState
        startWatchdog(for: choice, state: callbackState, isSilentReactivation: isSilentReactivation)

        let started = CTFontDescriptorMatchFontDescriptorsWithProgressHandler(descriptors, nil) { state, progressParameter in
            guard callbackState.shouldContinue() else { return false }
            let dict = progressParameter as NSDictionary
            switch state {
            case .didBegin:
                callbackState.recordActivity()
                if !isSilentReactivation {
                    Task { @MainActor in
                        guard self.activeMatchStates[choice] === callbackState else { return }
                        let current = self.downloadingProgress[choice] ?? 0.05
                        self.downloadingProgress[choice] = max(current, 0.06)
                    }
                }
            case .willBeginQuerying:
                callbackState.recordActivity()
                if !isSilentReactivation {
                    Task { @MainActor in
                        guard self.activeMatchStates[choice] === callbackState else { return }
                        let current = self.downloadingProgress[choice] ?? 0.06
                        self.downloadingProgress[choice] = max(current, 0.08)
                    }
                }
            case .willBeginDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    let current = self.downloadingProgress[choice] ?? 0.08
                    self.downloadingProgress[choice] = max(current, 0.10)
                }
            case .downloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    let current = self.downloadingProgress[choice] ?? 0.10
                    self.downloadingProgress[choice] = Self.resolvedProgressFraction(from: dict, previous: current)
                }
            case .stalled:
                callbackState.recordActivity(stalled: true)
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.insert(choice)
                }
            case .didFinishDownloading:
                callbackState.markDownloaded()
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    self.stalledChoices.remove(choice)
                    if !isSilentReactivation || self.downloadingProgress[choice] != nil {
                        self.downloadingProgress[choice] = 0.98
                    }
                }
            case .didFailWithError:
                let (shouldProceed, _) = callbackState.markCompletedOnce()
                guard shouldProceed else { return false }
                let nsError = dict[kCTFontDescriptorMatchingError as String] as? NSError
                let message = Self.userFacingErrorMessage(for: nsError, choice: choice)
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    if !isSilentReactivation || hadWaiters {
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = message
                        NativeHUD.showError(message)
                    }
                    self.drainPendingCompletions(for: choice, success: false)
                }
                return false
            case .didFinish:
                let (shouldProceed, downloaded) = callbackState.markCompletedOnce()
                guard shouldProceed else { return true }
                Task { @MainActor in
                    guard self.activeMatchStates[choice] === callbackState else { return }
                    let hadWaiters = !(self.pendingCompletions[choice]?.isEmpty ?? true)
                    self.cleanupTransferTracking(for: choice)
                    Self.clearCoverageCache(for: choice)
                    self.refreshInstalledChoices()
                    let ok = self.isInstalled(choice)
                    if ok {
                        self.clearDownloadError(for: choice)
                        self.markPersistedDownloaded(choice)
                        self.fontRevision &+= 1
                        if !isSilentReactivation || hadWaiters {
                            PixAPHaptics.notification(.success)
                            NativeHUD.showSuccess(
                                downloaded
                                    ? novelSharedL10nFormat("novel_font_downloaded_switched_format", fallback: "已下载并切换为%@", choice.title)
                                    : novelSharedL10nFormat("novel_font_switched_format", fallback: "已切换为%@", choice.title)
                            )
                        }
                    } else if !isSilentReactivation || hadWaiters {
                        let unavailableMsg = novelSharedL10nFormat(
                            "novel_font_unavailable_format",
                            fallback: "当前系统暂不可用「%@」字体",
                            choice.title
                        )
                        self.lastDownloadErrorChoice = choice
                        self.lastDownloadErrorMessage = unavailableMsg
                        NativeHUD.showError(unavailableMsg)
                    }
                    self.drainPendingCompletions(for: choice, success: ok)
                }
            default:
                break
            }
            return callbackState.shouldContinue()
        }

        if !started {
            _ = callbackState.cancelOnce()
            let hadWaiters = !(pendingCompletions[choice]?.isEmpty ?? true)
            cleanupTransferTracking(for: choice)
            if !isSilentReactivation || hadWaiters {
                let msg = novelSharedL10nFormat(
                    "novel_font_download_failed_format",
                    fallback: "「%@」字体下载失败，请检查网络连接",
                    choice.title
                )
                lastDownloadErrorChoice = choice
                lastDownloadErrorMessage = msg
                NativeHUD.showError(msg)
            }
            drainPendingCompletions(for: choice, success: false)
        }
    }
}

enum NovelMarginPreset: String, CaseIterable, Identifiable {
    case narrow
    case standard
    case wide

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .narrow: return PixAPL10n.text("novel_margin_narrow", language: lang, fallback: "窄")
        case .standard: return PixAPL10n.text("novel_margin_standard", language: lang, fallback: "标准")
        case .wide: return PixAPL10n.text("novel_margin_wide", language: lang, fallback: "宽")
        }
    }

    func horizontalPadding(isPadOrMac: Bool) -> CGFloat {
        switch self {
        case .narrow: return isPadOrMac ? 22 : 14
        case .standard: return isPadOrMac ? 38 : 22
        case .wide: return isPadOrMac ? 60 : 34
        }
    }
}

enum NovelParagraphSpacingPreset: String, CaseIterable, Identifiable {
    case compact
    case standard
    case wide

    var id: String { rawValue }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .compact: return PixAPL10n.text("novel_spacing_compact", language: lang, fallback: "紧凑")
        case .standard: return PixAPL10n.text("novel_spacing_standard", language: lang, fallback: "标准")
        case .wide: return PixAPL10n.text("novel_spacing_wide", language: lang, fallback: "宽松")
        }
    }

    var points: CGFloat {
        switch self {
        case .compact: return 4.0
        case .standard: return 10.0
        case .wide: return 20.0
        }
    }

    init(points: Double) {
        if points < 7 {
            self = .compact
        } else if points > 15 {
            self = .wide
        } else {
            self = .standard
        }
    }
}

// 用户决策：提供多种成熟阅读器级翻页动画（仿真、覆盖、平移、淡入、无），并精细调校动效质感与速率。
enum NovelPageTurnStyle: String, CaseIterable, Identifiable {
    case curl
    case cover
    case slide
    case fade
    case none

    var id: String { rawValue }

    init(persistedRawValue: String?) {
        switch persistedRawValue {
        case "curl": self = .curl
        case "cover": self = .cover
        case "slide": self = .slide
        case "fade": self = .fade
        case "none": self = .none
        default: self = .cover
        }
    }

    var title: String {
        let lang = PixAPRuntime.shared.settings.language
        switch self {
        case .curl: return PixAPL10n.text("novel_page_turn_curl", language: lang, fallback: "仿真")
        case .cover: return PixAPL10n.text("novel_page_turn_cover", language: lang, fallback: "覆盖")
        case .slide: return PixAPL10n.text("novel_page_turn_slide", language: lang, fallback: "平移")
        case .fade: return PixAPL10n.text("novel_page_turn_fade", language: lang, fallback: "淡入")
        case .none: return PixAPL10n.text("novel_page_turn_none", language: lang, fallback: "无")
        }
    }

    var segmentIndex: Int {
        Self.allCases.firstIndex(of: self) ?? 1
    }
}

// MARK: - Novel Typography Builder (100% Unified Single-Font Rendering)

enum NovelTypography {
    /// Fast deterministic 64-bit FNV-1a fingerprint combined with UTF-16 length for `NovelTextKit2View` cache keys.
    static func stableTextFingerprint(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        let prime: UInt64 = 0x0000_0100_0000_01b3
        var utf16Count = 0
        for unit in text.utf16 {
            hash ^= UInt64(unit & 0xFF)
            hash &*= prime
            hash ^= UInt64(unit >> 8)
            hash &*= prime
            utf16Count &+= 1
        }
        return "\(utf16Count)-\(String(hash, radix: 36))"
    }

    /// Resolves a guaranteed full-CJK-coverage PostScript font name.
    /// NEVER falls back to Japanese-only fonts for Simplified Chinese; if the requested font
    /// is not yet installed on this device, cleanly falls back to unified `PingFangSC`.
    static func resolvedFontName(for family: String, bold: Bool = false) -> String {
        let choice = NovelFontChoice(rawValue: family) ?? .system
        if choice != .system,
           let installed = NovelFontManager.resolveInstalledFontName(for: choice, bold: bold) {
            return installed
        }
        return bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
    }

    static func swiftUIFont(size: Double, family: String, bold: Bool = false) -> Font {
        let pt = CGFloat(min(max(size, 9.0), 36.0))
        let name = resolvedFontName(for: family, bold: bold)
        // 用户决策：阅读器采用固定点值字体（fixedSize），与 CoreText 排版测量保持 1:1 像素一致，避免系统动态字号造成分页溢出。
        return .custom(name, fixedSize: pt)
    }

    static func font(size: Double, family: String, weight: UIFont.Weight = .regular) -> UIFont {
        let pt = CGFloat(min(max(size, 9.0), 36.0))
        let isBold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        let name = resolvedFontName(for: family, bold: isBold)
        if let custom = UIFont(name: name, size: pt) {
            return custom
        }
        return UIFont.systemFont(ofSize: pt, weight: weight)
    }

    /// Returns `true` when a paragraph line should receive 2em CJK first-line indentation,
    /// skipping lines that already start with full-width space (`\u{3000}`) or CJK dialogue quotes (`「`, `『`, `“`).
    private static func shouldApplyFirstLineIndent(toParagraph line: Substring) -> Bool {
        let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
        guard !trimmedLead.isEmpty else { return false }
        if trimmedLead.hasPrefix("\u{3000}")
            || trimmedLead.hasPrefix("「")
            || trimmedLead.hasPrefix("『")
            || trimmedLead.hasPrefix("“") {
            return false
        }
        return true
    }

    /// Formats paragraphs consistently with optional two-em CJK first-line indentation (`　　`).
    static func formatProse(_ raw: String, firstLineIndent: Bool) -> String {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
        guard firstLineIndent else { return normalized }
        let lines = normalized.components(separatedBy: "\n")
        return lines.map { line in
            let trimmedLead = line.drop(while: { $0 == " " || $0 == "\t" })
            guard !trimmedLead.isEmpty else { return "" }
            if !shouldApplyFirstLineIndent(toParagraph: trimmedLead) {
                return String(trimmedLead)
            }
            return "\u{3000}\u{3000}" + String(trimmedLead)
        }.joined(separator: "\n")
    }

    static func buildAttributedProse(
        segments: [NovelParsedSegment],
        fontSize: Double,
        lineSpacing: Double,
        extraLineSpacingOverride: CGFloat? = nil,
        paragraphSpacing: CGFloat = 0,
        fontFamily: String,
        bold: Bool = false,
        firstLineIndent: Bool = false,
        justified: Bool = false,
        textColor: UIColor = .label,
        secondaryColor: UIColor = .secondaryLabel,
        translatedOverride: String? = nil
    ) -> NSAttributedString {
        let bodyFont = font(size: fontSize, family: fontFamily, weight: bold ? .semibold : .regular)
        let rubyFont = font(size: max(10, fontSize * 0.72), family: fontFamily, weight: .regular)
        let para = NSMutableParagraphStyle()
        // Align exact line spacing metric with SwiftUI's `.lineSpacing(...)` so plain and rich blocks match 1:1.
        para.lineSpacing = extraLineSpacingOverride ?? (CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15)))
        para.paragraphSpacing = paragraphSpacing
        para.lineBreakMode = .byWordWrapping
        para.alignment = justified ? .justified : .natural

        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: para,
        ]

        if let translatedOverride, !translatedOverride.isEmpty {
            let formatted = formatProse(translatedOverride, firstLineIndent: firstLineIndent)
            return NSAttributedString(string: formatted, attributes: baseAttrs)
        }

        let result = NSMutableAttributedString()
        for seg in segments {
            switch seg {
            case let .text(str):
                result.append(NSAttributedString(string: str, attributes: baseAttrs))
            case let .ruby(base, reading):
                result.append(NSAttributedString(string: base, attributes: baseAttrs))
                if !reading.isEmpty {
                    let rubyAttrs: [NSAttributedString.Key: Any] = [
                        .font: rubyFont,
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: para,
                    ]
                    result.append(NSAttributedString(string: "（\(reading)）", attributes: rubyAttrs))
                }
            case let .link(title, urlStr):
                var attrs = baseAttrs
                attrs[.foregroundColor] = UIColor.tintColor
                if let url = URL(string: urlStr) {
                    attrs[.link] = url
                }
                result.append(NSAttributedString(string: title, attributes: attrs))
            case let .pageJump(pageNumber):
                var attrs = baseAttrs
                attrs[.foregroundColor] = UIColor.tintColor
                if let url = URL(string: "pixap-novel://jump/\(pageNumber)") {
                    attrs[.link] = url
                }
                let badge = novelSharedL10nFormat("novel_page_jump_badge_format", fallback: "[跳转至第 %d 页]", pageNumber)
                result.append(NSAttributedString(string: " \(badge) ", attributes: attrs))
            default:
                break
            }
        }

        // 用户决策：含注音/链接的富文本段落与纯文本 formatProse 统一首行缩进规则，逐段跳过已含 \u{3000} 与对话引号（「『“）的行，消除 3em 双重缩进与对话误缩进。
        if firstLineIndent && result.length > 0 {
            let indentedPara = (para.mutableCopy() as? NSMutableParagraphStyle) ?? para
            indentedPara.firstLineHeadIndent = CGFloat(fontSize * 2.0)
            let ns = result.string as NSString
            var cursor = 0
            while cursor < ns.length {
                let paraRange = ns.paragraphRange(for: NSRange(location: cursor, length: 0))
                let lineText = ns.substring(with: paraRange).trimmingCharacters(in: .newlines)
                if shouldApplyFirstLineIndent(toParagraph: Substring(lineText)) {
                    result.addAttribute(.paragraphStyle, value: indentedPara, range: paraRange)
                }
                cursor = NSMaxRange(paraRange)
            }
        }
        return result
    }

    static func buildPlainAttributedProse(
        text: String,
        fontSize: Double,
        lineSpacing: Double,
        extraLineSpacingOverride: CGFloat? = nil,
        paragraphSpacing: CGFloat = 0,
        fontFamily: String,
        bold: Bool = false,
        justified: Bool = false,
        textColor: UIColor = .label
    ) -> NSAttributedString {
        let bodyFont = font(size: fontSize, family: fontFamily, weight: bold ? .semibold : .regular)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = extraLineSpacingOverride ?? (CGFloat(fontSize) * CGFloat(max(0.15, lineSpacing - 1.15)))
        para.paragraphSpacing = paragraphSpacing
        para.lineBreakMode = .byWordWrapping
        para.alignment = justified ? .justified : .natural
        let attrs: [NSAttributedString.Key: Any] = [
            .font: bodyFont,
            .foregroundColor: textColor,
            .paragraphStyle: para,
        ]
        return NSAttributedString(string: text, attributes: attrs)
    }
}
