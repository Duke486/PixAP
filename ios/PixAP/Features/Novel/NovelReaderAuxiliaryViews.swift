import Combine
import PixAPCore
import SwiftUI
import UIKit

private func novelAuxL10n(_ key: String, fallback: String) -> String {
    PixAPL10n.text(key, language: PixAPRuntime.shared.settings.language, fallback: fallback)
}

// MARK: - 1. In-Text Full-Text Search
// 用户决策：小说阅读器顶栏右上角提供文内全文搜索，支持搜索原文与译文并高亮关键词直达定位。

struct NovelInTextSearchMatch: Identifiable, Equatable, Sendable {
    let id: String
    let blockID: Int
    let relativeOffset: Double
    let locationLabel: String
    let chapterTitle: String?
    let prefix: String
    let matchedTerm: String
    let suffix: String
    let isFromTranslation: Bool
}

struct NovelInTextSearchSheet: View {
    let initialQuery: String
    let onSearch: (String) -> [NovelInTextSearchMatch]
    let onSelectMatch: (NovelInTextSearchMatch, String) -> Void
    let onClose: () -> Void

    @State private var query: String
    @State private var matches: [NovelInTextSearchMatch] = []
    @State private var searchDebounceTask: Task<Void, Never>?
    @FocusState private var isSearchFieldFocused: Bool

    init(
        initialQuery: String = "",
        onSearch: @escaping (String) -> [NovelInTextSearchMatch],
        onSelectMatch: @escaping (NovelInTextSearchMatch, String) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialQuery = initialQuery
        self.onSearch = onSearch
        self.onSelectMatch = onSelectMatch
        self.onClose = onClose
        _query = State(initialValue: initialQuery)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchInputBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 10)

                if !trimmedQuery.isEmpty && !matches.isEmpty {
                    HStack(spacing: 8) {
                        Text(String(format: novelAuxL10n("novel_search_matches_count", fallback: "找到 %d 处匹配"), matches.count))
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(novelAuxL10n("novel_search_tap_to_jump", fallback: "轻点直达"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
                }

                contentArea
            }
            .background(Color.pixapGroupedBackground.ignoresSafeArea())
            .navigationTitle(novelAuxL10n("novel_in_text_search_title", fallback: "文内搜索"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(novelAuxL10n("close", fallback: "关闭")) {
                        PixAPHaptics.selection()
                        onClose()
                    }
                }
            }
            .onAppear {
                performSearch(for: query)
            }
            .onDisappear {
                searchDebounceTask?.cancel()
                searchDebounceTask = nil
            }
            .task {
                try? await Task.sleep(for: .milliseconds(80))
                isSearchFieldFocused = true
            }
            .onChange(of: query) { _, newValue in
                searchDebounceTask?.cancel()
                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    matches = []
                    return
                }
                searchDebounceTask = Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    performSearch(for: newValue)
                }
            }
        }
    }

    private var searchInputBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(novelAuxL10n("novel_search_placeholder", fallback: "搜索正文关键词…"), text: $query)
                .macCleanTextField()
                .font(.system(size: 15))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isSearchFieldFocused)
                .onSubmit {
                    searchDebounceTask?.cancel()
                    searchDebounceTask = nil
                    performSearch(for: query)
                    isSearchFieldFocused = false
                }

            if !query.isEmpty {
                Button {
                    PixAPHaptics.selection()
                    searchDebounceTask?.cancel()
                    searchDebounceTask = nil
                    query = ""
                    matches = []
                    isSearchFieldFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(novelAuxL10n("novel_search_clear", fallback: "清空搜索词"))
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, query.isEmpty ? 13 : 6)
        .frame(height: 44)
        .background(
            Color.pixapCardBackground,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    Color.primary.opacity(isSearchFieldFocused ? 0.16 : 0.07),
                    lineWidth: isSearchFieldFocused ? 1 : 0.5
                )
        )
    }

    @ViewBuilder
    private var contentArea: some View {
        if trimmedQuery.isEmpty {
            emptyStateView(
                systemImage: "magnifyingglass",
                message: novelAuxL10n("novel_search_empty_prompt", fallback: "输入人名、地名或台词快速定位")
            )
        } else if matches.isEmpty {
            emptyStateView(
                systemImage: "doc.text.magnifyingglass",
                message: String(format: novelAuxL10n("novel_search_no_results", fallback: "未找到「%@」相关内容"), trimmedQuery)
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(matches) { match in
                        matchRow(match)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func emptyStateView(systemImage: String, message: String) -> some View {
        VStack(spacing: 12) {
            Spacer(minLength: 36)
            Image(systemName: systemImage)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
                .frame(width: 56, height: 56)
                .background(Color.pixapCardBackground, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            Text(message)
                .font(.system(size: 14.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func matchRow(_ match: NovelInTextSearchMatch) -> some View {
        Button {
            PixAPHaptics.impact(.light)
            isSearchFieldFocused = false
            onSelectMatch(match, trimmedQuery)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(match.locationLabel)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())

                    if match.isFromTranslation {
                        Text(novelAuxL10n("novel_preview_translated", fallback: "译文"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                    }

                    if let chapter = match.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !chapter.isEmpty {
                        Text(chapter)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }

                snippetText(for: match)
                    .font(.system(size: 14))
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                Color.pixapCardBackground,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func snippetText(for match: NovelInTextSearchMatch) -> Text {
        let prefix = Text(verbatim: match.prefix)
        let matched: Text = Text(verbatim: match.matchedTerm)
            .bold()
            .foregroundStyle(Color.accentColor)
        let suffix = Text(verbatim: match.suffix)
        return Text("\(prefix)\(matched)\(suffix)")
    }

    private func performSearch(for rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            matches = []
            return
        }
        matches = onSearch(trimmed)
    }
}

// MARK: - 2. Immersive Status Bar Info
// 用户决策：沉浸阅读状态栏信息（时间、电量、章节名）支持自由开关。
// 用户决策：时间与电量统一收敛至单一共享 ObservableObject（NovelStatusClockMonitor），由持有者与 VC 生命周期安全启停并由 deinit 兜底关闭电池监听，彻底消除仿真翻页第 2 页时钟冻结与离屏页定时器/电池监听泄漏。

@MainActor
final class NovelStatusClockMonitor: ObservableObject {
    static let shared = NovelStatusClockMonitor()

    @Published private(set) var timeString: String
    @Published private(set) var batteryLevel: Float = -1
    @Published private(set) var batteryState: UIDevice.BatteryState = .unknown

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var activeTokens: Set<UUID> = []
    private nonisolated(unsafe) var clockTimer: Timer?
    private nonisolated(unsafe) var didBecomeActiveObserver: NSObjectProtocol?
    #if !targetEnvironment(macCatalyst)
    private var priorBatteryMonitoringEnabled: Bool = false
    private nonisolated(unsafe) var batteryLevelObserver: NSObjectProtocol?
    private nonisolated(unsafe) var batteryStateObserver: NSObjectProtocol?
    #endif

    private static func currentDisplayClockString() -> String {
        #if targetEnvironment(simulator) || DEBUG
        if let fixed = ProcessInfo.processInfo.environment["PIXAP_DEMO_FIXED_TIME"], !fixed.isEmpty {
            return fixed
        }
        #endif
        return clockFormatter.string(from: Date())
    }

    private init() {
        self.timeString = Self.currentDisplayClockString()
    }

    @discardableResult
    func acquire(token: UUID = UUID()) -> UUID {
        let wasEmpty = activeTokens.isEmpty
        activeTokens.insert(token)
        if wasEmpty {
            startMonitoring()
        } else {
            refreshNow()
        }
        return token
    }

    func release(token: UUID) {
        guard activeTokens.remove(token) != nil else { return }
        if activeTokens.isEmpty {
            stopMonitoring()
        }
    }

    func refreshNow() {
        let nextTime = Self.currentDisplayClockString()
        if nextTime != timeString {
            timeString = nextTime
        }
        #if !targetEnvironment(macCatalyst)
        if UIDevice.current.isBatteryMonitoringEnabled {
            let lvl = UIDevice.current.batteryLevel
            let st = UIDevice.current.batteryState
            if lvl != batteryLevel { batteryLevel = lvl }
            if st != batteryState { batteryState = st }
        } else if batteryLevel != -1 || batteryState != .unknown {
            batteryLevel = -1
            batteryState = .unknown
        }
        #endif
    }

    private func startMonitoring() {
        let center = NotificationCenter.default
        didBecomeActiveObserver = center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        #if !targetEnvironment(macCatalyst)
        priorBatteryMonitoringEnabled = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryLevelObserver = center.addObserver(
            forName: UIDevice.batteryLevelDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        batteryStateObserver = center.addObserver(
            forName: UIDevice.batteryStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshNow() }
        }
        #endif
        refreshNow()
        clockTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshNow()
            }
        }
        timer.tolerance = 5
        clockTimer = timer
    }

    private func stopMonitoring() {
        clockTimer?.invalidate()
        clockTimer = nil
        if let obs = didBecomeActiveObserver {
            NotificationCenter.default.removeObserver(obs)
            didBecomeActiveObserver = nil
        }
        #if !targetEnvironment(macCatalyst)
        if let obs = batteryLevelObserver {
            NotificationCenter.default.removeObserver(obs)
            batteryLevelObserver = nil
        }
        if let obs = batteryStateObserver {
            NotificationCenter.default.removeObserver(obs)
            batteryStateObserver = nil
        }
        UIDevice.current.isBatteryMonitoringEnabled = priorBatteryMonitoringEnabled
        batteryLevel = -1
        batteryState = .unknown
        #endif
    }
}

/// RAII lease ensuring `NovelStatusClockMonitor.shared` always stops monitoring on `deinit`
/// even if a host view controller or SwiftUI container tears down unexpectedly.
final class NovelStatusClockLease: @unchecked Sendable {
    private let lock = NSLock()
    private var token: UUID?

    @MainActor
    func setActive(_ active: Bool) {
        if active {
            let needsAcquire: Bool = lock.withLock { token == nil }
            guard needsAcquire else { return }
            let newToken = NovelStatusClockMonitor.shared.acquire()
            lock.withLock { token = newToken }
        } else {
            release()
        }
    }

    @MainActor
    func release() {
        let existing: UUID? = lock.withLock {
            defer { token = nil }
            return token
        }
        if let existing {
            NovelStatusClockMonitor.shared.release(token: existing)
        }
    }

    deinit {
        let existing: UUID? = lock.withLock {
            defer { token = nil }
            return token
        }
        if let existing {
            Task { @MainActor in
                NovelStatusClockMonitor.shared.release(token: existing)
            }
        }
    }
}

/// `@StateObject` wrapper around `NovelStatusClockLease` for SwiftUI screens such as `NovelReaderSettingsView`.
@MainActor
final class NovelStatusClockLeaseHolder: ObservableObject {
    private let lease = NovelStatusClockLease()

    func setActive(_ active: Bool) {
        lease.setActive(active)
    }

    func release() {
        lease.release()
    }
}

/// Kept for source compatibility; delegates to `NovelStatusClockMonitor.shared`.
@MainActor
final class NovelBatteryMonitorCoordinator {
    static let shared = NovelBatteryMonitorCoordinator()

    private var tokens: [UUID] = []

    private init() {}

    func acquire() {
        tokens.append(NovelStatusClockMonitor.shared.acquire())
    }

    func release() {
        guard let token = tokens.popLast() else { return }
        NovelStatusClockMonitor.shared.release(token: token)
    }
}

struct NovelImmersiveStatusInfoView: View {
    let fontFamily: String
    let textColor: Color
    let trailingText: String?
    let isLive: Bool

    @ObservedObject private var monitor = NovelStatusClockMonitor.shared

    init(
        fontFamily: String,
        textColor: Color,
        trailingText: String? = nil,
        isLive: Bool = true
    ) {
        self.fontFamily = fontFamily
        self.textColor = textColor
        self.trailingText = trailingText
        self.isLive = isLive
    }

    private var statusFont: Font {
        let name = NovelTypography.resolvedFontName(for: fontFamily, bold: false)
        return .custom(name, fixedSize: 11).monospacedDigit()
    }

    private func batteryPercent(for level: Float) -> Int {
        Int((min(max(level, 0), 1) * 100).rounded())
    }

    private func batterySymbolName(level: Float, state: UIDevice.BatteryState) -> String {
        if state == .charging || state == .full {
            return "battery.100percent.bolt"
        }
        switch level {
        case 0.875...: return "battery.100percent"
        case 0.625..<0.875: return "battery.75percent"
        case 0.375..<0.625: return "battery.50percent"
        case 0.125..<0.375: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var body: some View {
        let level = monitor.batteryLevel
        let state = monitor.batteryState
        HStack(spacing: 6) {
            Text(monitor.timeString)

            #if !targetEnvironment(macCatalyst)
            if level >= 0 {
                HStack(spacing: 3) {
                    Image(systemName: batterySymbolName(level: level, state: state))
                        .font(.system(size: 11, weight: .regular))
                    Text("\(batteryPercent(for: level))%")
                }
            }
            #endif

            if let trailingText, !trailingText.isEmpty {
                Text(trailingText)
            }
        }
        .font(statusFont)
        .foregroundStyle(textColor)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
    }
}

// MARK: - 3. Jump-Return Floating Capsule
// 用户决策：进度拖动、目录或搜索跳转后弹出「返回原位置」悬浮胶囊，一键回到跳转前位置。

struct NovelJumpReturnCapsule: View {
    let originLabel: String
    let onReturn: () -> Void
    let onDismiss: () -> Void

    init(
        originLabel: String,
        onReturn: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.originLabel = originLabel
        self.onReturn = onReturn
        self.onDismiss = onDismiss
    }

    var body: some View {
        HStack(spacing: 0) {
            Button {
                PixAPHaptics.impact(.light)
                onReturn()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(String(format: novelAuxL10n("novel_jump_return_label", fallback: "返回 %@"), originLabel))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(format: novelAuxL10n("novel_jump_return_a11y", fallback: "返回原位置 %@"), originLabel))

            Rectangle()
                .fill(Color.primary.opacity(0.16))
                .frame(width: 0.5, height: 14)

            Button {
                PixAPHaptics.selection()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 4)
            .padding(.trailing, 6)
            .accessibilityLabel(novelAuxL10n("novel_jump_return_dismiss_a11y", fallback: "关闭返回原位置提示"))
        }
        .frame(height: 36)
        .contentShape(Capsule())
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// MARK: - 4. Scroll-Mode Episode Transition Divider Card
// 用户决策：上下滚动模式下系列连载两话之间插入与正文明显区分的美观分隔卡片，支持无缝上下滚。

struct NovelScrollEpisodeDividerCard: View {
    let previousTitle: String?
    let nextTitle: String
    let episodeOrder: Int?
    let fontFamily: String
    let theme: NovelReaderTheme
    let isDarkSurface: Bool

    init(
        previousTitle: String? = nil,
        nextTitle: String,
        episodeOrder: Int? = nil,
        fontFamily: String,
        theme: NovelReaderTheme,
        isDarkSurface: Bool
    ) {
        self.previousTitle = previousTitle
        self.nextTitle = nextTitle
        self.episodeOrder = episodeOrder
        self.fontFamily = fontFamily
        self.theme = theme
        self.isDarkSurface = isDarkSurface
    }

    private var badgeTitle: String {
        if let order = episodeOrder, order > 0 {
            return String(format: novelAuxL10n("novel_episode_divider_order_badge", fallback: "第 %d 话 · 连载续读"), order)
        }
        return novelAuxL10n("novel_next_episode", fallback: "下一话")
    }

    private var normalizedPreviousTitle: String? {
        guard let trimmed = previousTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                ornamentLine(fadingFromLeading: true)
                Image(systemName: "book.pages")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor.opacity(isDarkSurface ? 0.85 : 0.78))
                ornamentLine(fadingFromLeading: false)
            }
            .padding(.horizontal, 8)

            VStack(spacing: 10) {
                Text(badgeTitle)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(
                        Color.accentColor.opacity(isDarkSurface ? 0.20 : 0.12),
                        in: Capsule()
                    )

                Text(nextTitle)
                    .font(NovelTypography.swiftUIFont(size: 18, family: fontFamily, bold: true))
                    .foregroundStyle(theme.primaryTextColor)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)

                if let prev = normalizedPreviousTitle {
                    Text(String(format: novelAuxL10n("novel_episode_continued_from", fallback: "接续自「%@」"), prev))
                        .font(NovelTypography.swiftUIFont(size: 12, family: fontFamily, bold: false))
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity)
            .background(
                theme.surfaceColor,
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        Color.accentColor.opacity(isDarkSurface ? 0.35 : 0.22),
                        lineWidth: 1
                    )
            )
        }
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func ornamentLine(fadingFromLeading: Bool) -> some View {
        let edgeColor = theme.secondaryTextColor.opacity(isDarkSurface ? 0.36 : 0.26)
        return LinearGradient(
            colors: fadingFromLeading ? [.clear, edgeColor] : [edgeColor, .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 0.5)
    }
}

// MARK: - 5. Seamless Episode Transition Tip Pill
// 用户决策：系列连载无缝切入下一话或返回上一话时弹出短暂轻提示。

struct NovelSeamlessEpisodeTipPill: View {
    let message: String
    let systemImage: String

    init(message: String, systemImage: String = "book.pages") {
        self.message = message
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 6) {
            if !systemImage.isEmpty {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .allowsHitTesting(false)
    }
}
