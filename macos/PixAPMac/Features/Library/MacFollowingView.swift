import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Following Artists grid:
/// - `公开 / 私密` pill toggle
/// - Centered 2-column responsive grid of authentic artist cards:
///   top 3 seamless `1:1` square thumbnails + bottom `60pt` avatar/name/follow bar + dark shadow `0.22`.
// 用户决策：画师卡顶 3 张无缝 1:1 方图 + 底 60pt 头像栏，深色画师卡阴影 0.22，空态统一「这里什么也没有喵」。
struct MacFollowingView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    let targetUserId: Int?
    let targetUserName: String?

    init(targetUserId: Int? = nil, targetUserName: String? = nil) {
        self.targetUserId = targetUserId
        self.targetUserName = targetUserName
    }

    private struct FollowedArtistEntry: Identifiable, Equatable {
        var id: Int { user.id }
        var user: PixivUser
        var illusts: [PixivIllust]
        var isFollowed: Bool
    }

    @State private var restrict: MacPublicPrivateScope = .publicOnly
    @State private var entries: [FollowedArtistEntry] = []
    @State private var nextURL: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var pendingUserIds: Set<Int> = []
    @State private var fetchGen: UInt64 = 0
    @State private var fetchTask: Task<Void, Never>?

    private var lang: AppLanguage { _ = appState.settingsRevision; return appState.language }
    private var canvasBackground: Color { colorScheme == .dark ? .black : Color(nsColor: .windowBackgroundColor) }

    private var activeSelfUserId: Int? {
        if appState.isDemoMode {
            return Int(appState.activeAccount?.userId ?? "") ?? 1
        }
        guard let raw = appState.activeAccount?.userId, let uid = Int(raw), uid > 0 else { return nil }
        return uid
    }

    private var activeUserId: Int? {
        if let targetUserId, targetUserId > 0 { return targetUserId }
        return activeSelfUserId
    }

    private var isViewingOtherUser: Bool {
        guard let targetUserId, targetUserId > 0 else { return false }
        return targetUserId != activeSelfUserId
    }

    private let gridColumns: [GridItem] = [
        GridItem(.flexible(minimum: 320, maximum: 560), spacing: 18),
        GridItem(.flexible(minimum: 320, maximum: 560), spacing: 18),
    ]

    var body: some View {
        ZStack {
            canvasBackground.ignoresSafeArea()
            if activeUserId == nil {
                loginRequiredPlaceholder
            } else {
                VStack(spacing: 0) {
                    headerBar
                    contentBody
                }
            }
        }
        .navigationTitle(
            isViewingOtherUser
                ? ((targetUserName?.isEmpty == false ? "\(targetUserName!) · " : "") + l10n("quick_view_following", fallback: "关注"))
                : l10n("quick_view_following", fallback: "关注")
        )
        .onAppear {
            if isViewingOtherUser && restrict == .privateOnly { restrict = .publicOnly }
            if !hasLoaded && !isLoading { fetchFollowing(reset: true) }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
        .onChange(of: appState.refreshRevision) { _, _ in fetchFollowing(reset: true) }
        .onChange(of: appState.sectionResetRevision) { _, _ in
            guard appState.selectedSection == .following, !isViewingOtherUser else { return }
            if restrict != .publicOnly {
                restrict = .publicOnly
                fetchFollowing(reset: true)
            }
        }
        .onChange(of: appState.activeAccount?.userId) { _, _ in resetAndReload() }
        .onChange(of: appState.isDemoMode) { _, _ in resetAndReload() }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterExistingEntries()
        }
    }

    // MARK: - Header & Grid Body

    private var headerBar: some View {
        HStack(spacing: 12) {
            if !isViewingOtherUser {
                MacGlassSegmentedCapsule(
                    options: MacPublicPrivateScope.allCases,
                    selection: $restrict,
                    title: { $0.title(language: lang) },
                    onSelect: { _ in fetchFollowing(reset: true) }
                )
            } else if let name = targetUserName, !name.isEmpty {
                Text("\(name) · \(l10n("quick_view_following", fallback: "关注"))")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }

            if !entries.isEmpty {
                Text("\(entries.count)")
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05), in: Capsule())
            }

            Spacer()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(maxWidth: 1180)
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading && entries.isEmpty {
            MacStatusPlaceholderView(state: .loading(), language: lang)
        } else if let errorMessage, entries.isEmpty {
            MacStatusPlaceholderView(state: .error(message: errorMessage, onRetry: { fetchFollowing(reset: true) }), language: lang)
        } else if hasLoaded && entries.isEmpty {
            MacStatusPlaceholderView(state: .empty(symbol: "person.2"), language: lang)
        } else {
            ScrollView {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(entries) { entry in
                        artistCard(entry)
                            .onAppear {
                                if entry.id == entries.last?.id,
                                   let nextURL, !nextURL.isEmpty,
                                   !isLoading, !isLoadingMore {
                                    fetchFollowing(reset: false)
                                }
                            }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: 1180)
                .frame(maxWidth: .infinity)

                if isLoadingMore {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.bottom, 20)
                }
            }
        }
    }

    // MARK: - Authentic 3-Up Artist Card

    private func artistCard(_ entry: FollowedArtistEntry) -> some View {
        MacArtistPreviewCard(
            user: entry.user,
            illusts: entry.illusts,
            language: lang,
            includeArtworkContextMenu: true,
            onOpenArtist: { appState.openArtist(userId: entry.user.id, name: entry.user.name) },
            onOpenIllust: { illust, forceNew in appState.openIllust(illust, forceNewWindow: forceNew) }
        ) {
            followToggleButton(entry)
        }
    }

    private func followToggleButton(_ entry: FollowedArtistEntry) -> some View {
        let isBusy = pendingUserIds.contains(entry.user.id)
        return Button {
            toggleFollow(entry, forcePrivate: nil)
        } label: {
            HStack(spacing: 4) {
                if isBusy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: entry.isFollowed ? "checkmark" : "plus")
                        .font(.system(size: 10, weight: .bold))
                }
                Text(
                    entry.isFollowed
                        ? l10n("followed", fallback: "已关注")
                        : l10n("follow", fallback: "关注")
                )
                .font(.caption.weight(.semibold))
            }
            .foregroundStyle(entry.isFollowed ? Color.primary : Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .glassEffect(
            entry.isFollowed ? .regular.interactive() : .regular.tint(Color.accentColor).interactive(),
            in: .capsule
        )
        .contextMenu {
            if entry.isFollowed {
                Button(role: .destructive) {
                    toggleFollow(entry, forcePrivate: nil)
                } label: {
                    Label(l10n("unfollow", fallback: "取消关注"), systemImage: "person.badge.minus")
                }
            } else {
                Button {
                    toggleFollow(entry, forcePrivate: false)
                } label: {
                    Label(l10n("follow_public", fallback: "公开关注"), systemImage: "person.badge.plus")
                }
            }
            Button {
                toggleFollow(entry, forcePrivate: true)
            } label: {
                Label(l10n("follow_private", fallback: "悄悄关注"), systemImage: "eye.slash")
            }
            Divider()
            Button(role: .destructive) {
                appState.muteUser(userId: entry.user.id, name: entry.user.name)
                withAnimation(.easeInOut(duration: 0.2)) {
                    entries.removeAll { $0.user.id == entry.user.id }
                }
            } label: {
                Label(l10n("mute_user", fallback: "屏蔽该画师"), systemImage: "nosign")
            }
        }
    }

    // MARK: - Placeholders

    private var loginRequiredPlaceholder: some View {
        MacLoginRequiredView(
            symbol: "person.2.circle",
            messageKey: "login_required_following",
            fallbackMessage: "登录 Pixiv 账号以查看关注画师",
            language: lang,
            onLogin: { appState.startOAuthLogin() }
        )
    }

    // MARK: - Data Loading & Actions

    private func resetAndReload() {
        fetchTask?.cancel()
        entries = []
        nextURL = nil
        hasLoaded = false
        errorMessage = nil
        fetchFollowing(reset: true)
    }

    private func fetchFollowing(reset: Bool) {
        guard let uid = activeUserId else { return }
        if reset {
            fetchTask?.cancel()
            fetchGen &+= 1
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURL, !cursor.isEmpty else { return }
            isLoadingMore = true
        }
        let gen = fetchGen
        let cursor = reset ? nil : nextURL
        let restrictParam = isViewingOtherUser ? "public" : restrict.rawValue
        let rt = appState.runtime
        let expected = rt.auth.activeScopeSnapshot

        fetchTask = Task {
            do {
                let resp = try await rt.api.getUserFollowing(
                    userId: uid,
                    restrict: restrictParam,
                    nextURL: cursor
                )
                guard !Task.isCancelled else { return }
                let muteSnap = await rt.makeMuteFilterSnapshot()
                guard !Task.isCancelled else { return }

                let mapped: [FollowedArtistEntry] = resp.userPreviews.compactMap { preview in
                    guard !preview.isMuted, !muteSnap.isUserMuted(userId: preview.user.id) else { return nil }
                    let visibleIllusts = muteSnap.filterMuted(preview.illusts, allowAI: true)
                    return FollowedArtistEntry(
                        user: preview.user,
                        illusts: visibleIllusts,
                        isFollowed: preview.user.isFollowed ?? true
                    )
                }

                await MainActor.run {
                    guard fetchGen == gen, rt.auth.activeScopeSnapshot.matchesActiveSession(expected) else { return }
                    isLoading = false
                    isLoadingMore = false
                    hasLoaded = true
                    nextURL = (resp.nextUrl?.isEmpty == false) ? resp.nextUrl : nil
                    if reset {
                        entries = mapped
                    } else {
                        let seen = Set(entries.map(\.id))
                        entries.append(contentsOf: mapped.filter { !seen.contains($0.id) })
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard fetchGen == gen else { return }
                    isLoading = false
                    isLoadingMore = false
                    hasLoaded = true
                    if entries.isEmpty {
                        errorMessage = error.localizedDescription
                    } else {
                        appState.showToast(error.localizedDescription, isError: true)
                    }
                }
            }
        }
    }

    private func refilterExistingEntries() {
        guard !entries.isEmpty else { return }
        let rt = appState.runtime
        Task {
            let muteSnap = await rt.makeMuteFilterSnapshot()
            let updated: [FollowedArtistEntry] = entries.compactMap { item in
                guard !muteSnap.isUserMuted(userId: item.user.id) else { return nil }
                return FollowedArtistEntry(
                    user: item.user,
                    illusts: muteSnap.filterMuted(item.illusts, allowAI: true),
                    isFollowed: item.isFollowed
                )
            }
            await MainActor.run {
                if updated != entries { entries = updated }
            }
        }
    }

    private func toggleFollow(_ entry: FollowedArtistEntry, forcePrivate: Bool?) {
        let userId = entry.user.id
        guard !pendingUserIds.contains(userId) else { return }
        let targetFollow: Bool
        let targetRestrict: String
        if let forcePrivate {
            targetFollow = true
            targetRestrict = forcePrivate ? "private" : "public"
        } else {
            targetFollow = !entry.isFollowed
            targetRestrict = restrict.rawValue
        }

        pendingUserIds.insert(userId)
        Task { @MainActor in
            defer { pendingUserIds.remove(userId) }
            if await appState.setUserFollow(userId: userId, followed: targetFollow, restrict: targetRestrict) {
                if let idx = entries.firstIndex(where: { $0.id == userId }) {
                    entries[idx].isFollowed = targetFollow
                }
            }
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        macL10n(key, language: lang, fallback: fallback)
    }
}
