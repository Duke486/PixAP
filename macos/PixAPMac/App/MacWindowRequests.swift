import AppKit
import Foundation
import PixAPCore
import SwiftUI

enum MacSidebarGroup: String, CaseIterable, Identifiable, Hashable {
    case explore
    case library
    case tools

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .explore:
            return PixAPL10n.text("mac_sidebar_explore", language: language, fallback: "探索")
        case .library:
            return PixAPL10n.text("tab_me", language: language, fallback: "我的")
        case .tools:
            return PixAPL10n.text("mac_sidebar_tools", language: language, fallback: "工具")
        }
    }
}

enum MacSidebarSection: String, CaseIterable, Identifiable, Hashable {
    case home
    case ranking
    case feed
    case search
    case bookmarks
    case following
    case history
    case downloads
    case stats
    case subscriptions
    case reverseSearch

    var id: String { rawValue }

    var group: MacSidebarGroup {
        switch self {
        case .home, .ranking, .feed, .search:
            return .explore
        case .bookmarks, .following, .history, .downloads, .stats, .subscriptions:
            return .library
        case .reverseSearch:
            return .tools
        }
    }

    var systemImage: String {
        switch self {
        case .home: return "house"
        case .ranking: return "chart.bar"
        case .feed: return "safari"
        case .search: return "magnifyingglass"
        case .bookmarks: return "heart"
        case .following: return "person.2"
        case .history: return "clock"
        case .downloads: return "arrow.down.circle"
        case .stats: return "chart.xyaxis.line"
        case .subscriptions: return "square.stack.3d.up"
        case .reverseSearch: return "photo.badge.magnifyingglass"
        }
    }

    var shortcutKey: KeyEquivalent? {
        switch self {
        case .home: return "1"
        case .ranking: return "2"
        case .feed: return "3"
        case .search: return "4"
        case .bookmarks: return "5"
        case .following: return "6"
        case .history: return "7"
        case .downloads: return "8"
        case .stats: return "9"
        case .subscriptions: return nil
        case .reverseSearch: return nil
        }
    }

    var title: String {
        title(language: PixAPRuntime.shared.settings.language)
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .home:
            return PixAPL10n.text("home", language: language, fallback: "首页")
        case .ranking:
            return PixAPL10n.text("tab_ranking", language: language, fallback: "榜单")
        case .feed:
            return PixAPL10n.text("tab_feed", language: language, fallback: "动态")
        case .search:
            return PixAPL10n.text("search", language: language, fallback: "搜索")
        case .bookmarks:
            return PixAPL10n.text("bookmark", language: language, fallback: "收藏")
        case .following:
            return PixAPL10n.text("quick_view_following", language: language, fallback: "关注")
        case .history:
            return PixAPL10n.text("history", language: language, fallback: "历史")
        case .downloads:
            return PixAPL10n.text("me_tile_downloads", language: language, fallback: "下载")
        case .stats:
            return PixAPL10n.text("me_tile_stats", language: language, fallback: "统计")
        case .subscriptions:
            return PixAPL10n.text("subscription_lists_title", language: language, fallback: "订阅清单")
        case .reverseSearch:
            return PixAPL10n.text("reverse_image_search", language: language, fallback: "以图搜图")
        }
    }

    static func sections(in group: MacSidebarGroup, subscriptionsEnabled: Bool = true) -> [MacSidebarSection] {
        allCases.filter { section in
            guard section.group == group else { return false }
            if section == .subscriptions && !subscriptionsEnabled { return false }
            return true
        }
    }
}

// MARK: - Media Sub-Tab Enums

enum MacHomeTab: String, CaseIterable, Identifiable, Hashable {
    case illust
    case manga
    case novel
    case artist

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust:
            return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga:
            return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .artist:
            return PixAPL10n.text("home_tab_artists", language: language, fallback: "画师")
        }
    }
}

enum MacRankingTab: String, CaseIterable, Identifiable, Hashable {
    case illust
    case manga
    case novel

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illust:
            return PixAPL10n.text("home_tab_illust", language: language, fallback: "插画")
        case .manga:
            return PixAPL10n.text("home_tab_manga", language: language, fallback: "漫画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        }
    }
}

enum MacFeedTab: String, CaseIterable, Identifiable, Hashable {
    case illustManga
    case novel
    case watchlist
    case subscriptions

    var id: String { rawValue }

    static func visibleTabs(subscriptionsEnabled: Bool) -> [MacFeedTab] {
        subscriptionsEnabled
            ? [.illustManga, .novel, .watchlist, .subscriptions]
            : [.illustManga, .novel, .watchlist]
    }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illustManga:
            return PixAPL10n.text("tab_illust", language: language, fallback: "插画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .watchlist:
            return PixAPL10n.text("tab_watchlist", language: language, fallback: "追更")
        case .subscriptions:
            return PixAPL10n.text("tab_subscriptions", language: language, fallback: "订阅")
        }
    }
}

enum MacBookmarksTab: String, CaseIterable, Identifiable, Hashable {
    case illustManga
    case novel
    case watchlist

    var id: String { rawValue }

    func title(language: AppLanguage) -> String {
        switch self {
        case .illustManga:
            return PixAPL10n.text("tab_illust", language: language, fallback: "插画")
        case .novel:
            return PixAPL10n.text("home_tab_novel", language: language, fallback: "小说")
        case .watchlist:
            return PixAPL10n.text("tab_watchlist", language: language, fallback: "追更")
        }
    }
}

// MARK: - Secondary Window Requests & Toast

struct MacArtworkWindowRequest: Codable, Hashable, Sendable {
    let illustId: Int
    let title: String?
    let initialPageIndex: Int

    init(illustId: Int, title: String? = nil, initialPageIndex: Int = 0) {
        self.illustId = illustId
        self.title = title
        self.initialPageIndex = max(0, initialPageIndex)
    }
}

struct MacNovelWindowRequest: Codable, Hashable, Sendable {
    let novelId: Int
    let title: String?

    init(novelId: Int, title: String? = nil) {
        self.novelId = novelId
        self.title = title
    }
}

struct MacToastItem: Identifiable, Equatable {
    let id: UUID
    let message: String
    let isError: Bool

    init(id: UUID = UUID(), message: String, isError: Bool = false) {
        self.id = id
        self.message = message
        self.isError = isError
    }
}

// MARK: - Window-Local Navigation, Shared Destinations & Secondary Window Host

private struct MacWindowNavigatorKey: EnvironmentKey {
    static let defaultValue: ((MacNavigationDestination) -> Void)? = nil
}

private struct MacToggleInspectorFocusedKey: FocusedValueKey {
    typealias Value = () -> Void
}

private struct MacNavigateBackFocusedKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    /// Allows views with a window-local inspector (such as `MacNovelReaderView`) to handle the
    /// global `⌥⌘I` command menu action without registering a conflicting duplicate shortcut.
    var macToggleInspector: (() -> Void)? {
        get { self[MacToggleInspectorFocusedKey.self] }
        set { self[MacToggleInspectorFocusedKey.self] = newValue }
    }

    /// Allows the active window (main or secondary) to pop its local `NavigationStack` via `⌘[`.
    var macNavigateBack: (() -> Void)? {
        get { self[MacNavigateBackFocusedKey.self] }
        set { self[MacNavigateBackFocusedKey.self] = newValue }
    }
}

extension EnvironmentValues {
    /// When set by a secondary window (`MacSecondaryWindowHost`), pushing destinations navigates
    /// inside that window's independent `NavigationStack` instead of mutating the main window.
    var macWindowNavigator: ((MacNavigationDestination) -> Void)? {
        get { self[MacWindowNavigatorKey.self] }
        set { self[MacWindowNavigatorKey.self] = newValue }
    }
}

struct MacToastBannerView: View {
    let item: MacToastItem

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: item.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(item.isError ? .red : Color.accentColor)
            Text(item.message)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

struct MacNavigationDestinationView: View {
    let destination: MacNavigationDestination
    let isStandaloneWindow: Bool

    var body: some View {
        switch destination {
        case let .artist(userId, name, sourceMode):
            MacUserProfileView(userId: userId, initialName: name, entrySourceMode: sourceMode)
        case let .illust(id, title, initialPageIndex):
            MacArtworkWorkspaceView(
                illustId: id,
                initialTitle: title,
                initialPageIndex: initialPageIndex,
                isStandaloneWindow: isStandaloneWindow
            )
        case let .novel(id, title):
            MacNovelDetailView(novelId: id, initialTitle: title, isStandaloneWindow: isStandaloneWindow)
        case let .novelReader(id, title):
            MacNovelReaderView(novelId: id, initialTitle: title, isStandaloneWindow: isStandaloneWindow)
        case .following:
            MacFollowingView()
        case let .userFollowing(userId, name):
            MacFollowingView(targetUserId: userId, targetUserName: name)
        case let .mangaSeries(id, title):
            MacSeriesDetailView(kind: .manga, seriesId: id, initialTitle: title)
        case let .novelSeries(id, title):
            MacSeriesDetailView(kind: .novel, seriesId: id, initialTitle: title)
        case let .spotlight(articleId, title):
            MacSpotlightArticleView(articleId: articleId, initialTitle: title)
        case .spotlightList:
            MacSpotlightListView()
        case let .subscriptionEditor(listId):
            MacSubscriptionListEditorView(listId: listId)
        case let .subscriptionNewEditor(draft):
            MacSubscriptionListEditorView(listId: draft.id, pendingNewList: draft)
        case let .subscriptionPreview(listId):
            MacSubscriptionSingleListFeedView(listId: listId, isPreviewMode: true)
        }
    }
}

struct MacAppLockOverlayView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(appState.l10n("app_lock_title", fallback: "应用锁"))
                    .font(.title3.weight(.semibold))
                if let error = appState.appLockManager.lastAuthError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Button {
                    appState.appLockManager.unlockApp(language: lang)
                } label: {
                    Label(appState.l10n("unlock", fallback: "解锁"), systemImage: "touchid")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .disabled(appState.appLockManager.isAuthenticating)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvasBackground)
        }
    }
}

/// Independent secondary macOS 26 window wrapper hosting a root view inside its own
/// `NavigationStack` so navigating to artists, series, artworks, or novels stays scoped to this window.
struct MacSecondaryWindowHost<RootContent: View>: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openWindow) private var openWindow

    @State private var navigationPath = NavigationPath()
    @State private var lastPushedDestination: MacNavigationDestination?
    @State private var lastPushUptime: TimeInterval = 0
    @State private var lastPushPathCount: Int = 0
    @ViewBuilder let rootContent: () -> RootContent

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000）。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            NavigationStack(path: $navigationPath) {
                rootContent()
                    .navigationDestination(for: MacNavigationDestination.self) { destination in
                        MacNavigationDestinationView(destination: destination, isStandaloneWindow: true)
                    }
            }
            .environment(\.macWindowNavigator) { destination in
                let now = ProcessInfo.processInfo.systemUptime
                if lastPushedDestination == destination,
                   navigationPath.count == lastPushPathCount,
                   navigationPath.count > 0,
                   now - lastPushUptime < 0.45 {
                    return
                }
                navigationPath.append(destination)
                lastPushedDestination = destination
                lastPushUptime = now
                lastPushPathCount = navigationPath.count
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(canvasBackground)

            if let toast = appState.toast {
                MacToastBannerView(item: toast)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(20)
            }

            if appState.appLockManager.isAppLocked {
                MacAppLockOverlayView()
                    .transition(.opacity)
                    .zIndex(50)
            }
        }
        .focusedSceneValue(
            \.macNavigateBack,
            navigationPath.isEmpty ? nil : {
                if !navigationPath.isEmpty {
                    navigationPath.removeLast()
                }
            }
        )
        .onChange(of: appState.pendingArtworkRequest) { _, _ in
            guard let request = appState.consumePendingArtworkRequest() else { return }
            openWindow(id: "artwork-window", value: request)
        }
        .onChange(of: appState.pendingNovelRequest) { _, _ in
            guard let request = appState.consumePendingNovelRequest() else { return }
            openWindow(id: "novel-window", value: request)
        }
        .onChange(of: appState.reopenMainWindowRevision) { _, _ in
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        .environment(\.locale, Locale(identifier: lang.localeIdentifier))
    }
}

// MARK: - Account Switcher Popover & Login Helper Sheets

struct MacAccountPopoverView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let activeTitle: String
    let activeSubtitle: String
    let onDismiss: () -> Void
    let onOpenTokenSheet: () -> Void
    let onOpenManualOAuthSheet: () -> Void

    @State private var hoveredAccountID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.allAccounts.isEmpty || appState.isDemoMode {
                HStack(spacing: 10) {
                    MacAccountAvatarCircle(
                        cachedImage: appState.accountAvatarImage,
                        urlString: appState.activeAccount?.userImage ?? "",
                        size: 40
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activeTitle)
                            .font(.headline)
                            .lineLimit(1)
                        Text(activeSubtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if appState.isDemoMode {
                        Text(appState.l10n("demo_mode_title", fallback: "演示模式"))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.16), in: Capsule())
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            if !appState.allAccounts.isEmpty {
                if appState.isDemoMode {
                    Divider()
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(appState.allAccounts, id: \.userId) { account in
                            accountRow(account)
                        }
                    }
                }
                .frame(maxHeight: 220)
            }

            Divider()

            VStack(spacing: 8) {
                Button {
                    onDismiss()
                    appState.startOAuthLogin()
                } label: {
                    HStack(spacing: 6) {
                        if appState.isLoggingIn {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "person.badge.plus")
                        }
                        Text(
                            appState.activeAccount == nil
                                ? appState.l10n("quick_view_login_button", fallback: "登录 Pixiv")
                                : appState.l10n("mac_add_account_web", fallback: "添加账号（网页登录）")
                        )
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .disabled(appState.isLoggingIn || appState.isDemoMode)

                Button {
                    onDismiss()
                    onOpenTokenSheet()
                } label: {
                    Label(
                        appState.l10n("mac_login_add_refresh_token", fallback: "使用 Refresh Token 登录 / 添加"),
                        systemImage: "key"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(appState.isLoggingIn || appState.isDemoMode)

                Button {
                    onDismiss()
                    onOpenManualOAuthSheet()
                } label: {
                    Label(
                        appState.l10n("mac_login_manual_callback", fallback: "手动粘贴回调链接登录"),
                        systemImage: "link.badge.plus"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(appState.isLoggingIn || appState.isDemoMode)

                if let active = appState.activeAccount, !appState.isDemoMode {
                    Divider()
                        .padding(.vertical, 2)

                    if let userId = Int(active.userId), userId > 0 {
                        Button {
                            onDismiss()
                            appState.openArtist(userId: userId, name: active.name)
                        } label: {
                            Label(
                                appState.l10n("mac_view_my_profile", fallback: "查看个人主页"),
                                systemImage: "person.crop.circle"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button(role: .destructive) {
                        onDismiss()
                        appState.signOutActiveAccount()
                    } label: {
                        Label(
                            appState.l10n("logout", fallback: "退出当前账号"),
                            systemImage: "rectangle.portrait.and.arrow.right"
                        )
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.red)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }
        }
        .padding(16)
        .frame(width: 320)
    }

    private func accountRow(_ account: AccountRecord) -> some View {
        let isCurrent = account.userId == appState.activeAccount?.userId
        let isHovered = hoveredAccountID == account.userId
        let displayName = account.name.isEmpty ? (account.account.isEmpty ? "ID \(account.userId)" : account.account) : account.name
        let handleText = account.account.isEmpty ? "ID \(account.userId)" : "@\(account.account)"

        return HStack(spacing: 8) {
            Button {
                if !isCurrent {
                    appState.switchAccount(to: account)
                }
                onDismiss()
            } label: {
                HStack(spacing: 10) {
                    MacAccountAvatarCircle(
                        cachedImage: appState.cachedAvatarImage(for: account),
                        urlString: account.userImage,
                        size: 32
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(displayName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(handleText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !appState.isDemoMode {
                Button(role: .destructive) {
                    appState.removeAccount(account)
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                        .foregroundStyle(isHovered ? Color.red : Color.secondary.opacity(0.6))
                        .padding(5)
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1.0 : 0.45)
                .help(appState.l10n("mac_remove_account", fallback: "移除账号"))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isCurrent
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.10)
                        : (isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06) : Color.clear)
                )
        )
        .onHover { hovering in
            if hovering {
                hoveredAccountID = account.userId
            } else if hoveredAccountID == account.userId {
                hoveredAccountID = nil
            }
        }
    }
}

struct MacAccountAvatarCircle: View {
    let cachedImage: NSImage?
    let urlString: String
    let size: CGFloat

    var body: some View {
        Group {
            if let cachedImage {
                Image(nsImage: cachedImage)
                    .resizable()
                    .scaledToFill()
            } else if !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MacAsyncImageView(urlString: urlString, maxPixelSize: 80, contentMode: .fill)
            } else {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.16))
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct MacTokenLoginSheet: View {
    @EnvironmentObject private var appState: MacAppState
    @Binding var tokenInput: String
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(appState.l10n("login_token_sheet_title", fallback: "使用 Refresh Token 登录")).font(.headline)
            Text(appState.l10n("mac_login_token_hint", fallback: "输入已有 Pixiv Refresh Token 即可登录或添加账号。"))
                .font(.callout)
                .foregroundStyle(.secondary)
            SecureField(
                "",
                text: $tokenInput,
                prompt: Text(appState.l10n("login_token_placeholder", fallback: "粘贴 Refresh Token"))
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button(appState.l10n("cancel", fallback: "取消")) { onDismiss() }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                Button(appState.l10n("login", fallback: "登录")) {
                    let token = tokenInput
                    Task {
                        if await appState.loginWithRefreshToken(token) {
                            onDismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isLoggingIn)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

struct MacManualOAuthSheet: View {
    @EnvironmentObject private var appState: MacAppState
    let onDismiss: () -> Void

    @State private var loginURLString = ""
    @State private var callbackInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(appState.l10n("mac_login_manual_callback", fallback: "手动粘贴回调链接登录"))
                .font(.headline)

            Text(
                appState.l10n(
                    "mac_login_manual_callback_hint",
                    fallback: "1. 在默认浏览器中打开下方登录链接并完成登录。\n2. 登录成功后复制地址栏中以 pixiv://account/login?code=... 开头的回调链接并粘贴到下方。"
                )
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    if let url = URL(string: loginURLString) {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Label(appState.l10n("mac_open_login_in_browser", fallback: "在浏览器中打开登录页"), systemImage: "safari")
                }
                .buttonStyle(.borderedProminent)
                .disabled(loginURLString.isEmpty)

                Button {
                    guard !loginURLString.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(loginURLString, forType: .string)
                    appState.showToast(appState.l10n("copied_to_clipboard", fallback: "已复制到剪贴板"))
                } label: {
                    Label(appState.l10n("mac_copy_login_url", fallback: "复制登录链接"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(loginURLString.isEmpty)

                Spacer()

                Button {
                    Task {
                        loginURLString = await appState.generateManualOAuthURL()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help(appState.l10n("refresh", fallback: "重新生成链接"))
            }

            TextField(
                "",
                text: $callbackInput,
                prompt: Text("pixiv://account/login?code=...")
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .font(.callout.monospaced())

            HStack {
                Spacer()
                Button(appState.l10n("cancel", fallback: "取消")) {
                    onDismiss()
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button {
                    let callback = callbackInput
                    Task {
                        if await appState.completeManualOAuth(callbackURL: callback) {
                            onDismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if appState.isLoggingIn {
                            ProgressView().controlSize(.small)
                        }
                        Text(appState.l10n("mac_complete_login", fallback: "完成登录"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(callbackInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isLoggingIn)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            if loginURLString.isEmpty {
                loginURLString = await appState.generateManualOAuthURL()
            }
        }
    }
}
