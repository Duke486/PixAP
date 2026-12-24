import AppKit
import PixAPCore
import SwiftUI

private enum MacFollowingRestrict: String, CaseIterable, Identifiable {
    case publicOnly = "public"
    case privateOnly = "private"

    var id: String { rawValue }

    // 用户决策：全站私密关注统一称「私密」。
    func title(language: AppLanguage) -> String {
        switch self {
        case .publicOnly:
            return PixAPL10n.text("public", language: language, fallback: "公开")
        case .privateOnly:
            return PixAPL10n.text("private_label", language: language, fallback: "私密")
        }
    }
}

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

    @State private var restrict: MacFollowingRestrict = .publicOnly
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
                HStack(spacing: MacLayoutTokens.segmentItemSpacing) {
                    ForEach(MacFollowingRestrict.allCases) { mode in
                        let selected = restrict == mode
                        Button {
                            guard restrict != mode else { return }
                            withAnimation(.easeInOut(duration: 0.18)) { restrict = mode }
                            fetchFollowing(reset: true)
                        } label: {
                            Text(mode.title(language: lang))
                                .font(.system(size: MacLayoutTokens.segmentFontSize, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .padding(.horizontal, MacLayoutTokens.segmentItemHorizontalPadding)
                                .padding(.vertical, MacLayoutTokens.segmentItemVerticalPadding)
                                .background(selected ? Color.accentColor : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(MacLayoutTokens.segmentTrackPadding)
                .glassEffect(.regular, in: .capsule)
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
        .padding(.horizontal, MacLayoutTokens.pageSideInset)
        .padding(.vertical, MacLayoutTokens.pageHeaderVerticalPadding)
        .frame(maxWidth: 1180)
    }

    @ViewBuilder
    private var contentBody: some View {
        if isLoading && entries.isEmpty {
            VStack { Spacer(); ProgressView(); Spacer() }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, entries.isEmpty {
            errorPlaceholder(errorMessage)
        } else if hasLoaded && entries.isEmpty {
            emptyPlaceholder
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
                .padding(.horizontal, MacLayoutTokens.pageSideInset)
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
        let cardSurface = colorScheme == .dark ? Color(white: 0.085) : Color(nsColor: .controlBackgroundColor)
        let previewIllusts = Array(entry.illusts.prefix(3))

        return VStack(spacing: 0) {
            // Top: 3 seamless 1:1 square thumbnails
            HStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    if previewIllusts.indices.contains(index) {
                        artworkSquareTile(previewIllusts[index], artistId: entry.user.id)
                    } else {
                        Color.clear
                            .aspectRatio(1, contentMode: .fit)
                            .overlay(
                                Rectangle()
                                    .fill(colorScheme == .dark ? Color(white: 0.11) : Color.primary.opacity(0.04))
                            )
                    }
                }
            }

            // Bottom: exact 60pt avatar / name / follow-unfollow bar
            HStack(spacing: 11) {
                Button {
                    appState.openArtist(userId: entry.user.id, name: entry.user.name)
                } label: {
                    HStack(spacing: 10) {
                        MacAsyncImageView(
                            urlString: entry.user.profileImageUrls.medium,
                            maxPixelSize: 160,
                            contentMode: .fill
                        )
                        .frame(width: 38, height: 38)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75)
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.user.name.isEmpty ? "#\(entry.user.id)" : entry.user.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Text(entry.user.account.isEmpty ? "ID \(entry.user.id)" : "@\(entry.user.account)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                followToggleButton(entry)
            }
            .padding(.horizontal, 14)
            .frame(height: 60)
            .background(cardSurface)
        }
        .background(cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06), lineWidth: 0.75)
        )
        // 用户决策：深色画师卡阴影 0.22。
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.08),
            radius: 10,
            y: 4
        )
    }

    private func artworkSquareTile(_ illust: PixivIllust, artistId: Int) -> some View {
        let rawDecision = appState.runtime.evaluateContentFilter(for: illust, allowAI: true)
        let coverDecision: ContentFilterDecision = rawDecision == .hide ? .replace : rawDecision
        let previewURL = illust.imageUrls.squareMedium.isEmpty ? illust.imageUrls.medium : illust.imageUrls.squareMedium

        return Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if coverDecision != .replace {
                    MacAsyncImageView(urlString: previewURL, maxPixelSize: 420, contentMode: .fill)
                }
            }
            .clipped()
            .macContentFilterOverlay(decision: coverDecision, seed: illust.id)
            .contentShape(Rectangle())
            .onTapGesture {
                appState.openIllust(illust, forceNewWindow: NSEvent.modifierFlags.contains(.command))
            }
            .contextMenu {
                Button {
                    appState.openIllust(illust, forceNewWindow: false)
                } label: {
                    Label(l10n("mac_open", fallback: "打开作品"), systemImage: "photo")
                }
                Button {
                    appState.openIllust(illust, forceNewWindow: true)
                } label: {
                    Label(l10n("mac_open_in_new_window", fallback: "在新窗口打开"), systemImage: "macwindow.badge.plus")
                }
                Divider()
                Button {
                    appState.enqueueDownload(for: illust)
                } label: {
                    Label(l10n("download", fallback: "下载原图"), systemImage: "arrow.down.circle")
                }
                Button {
                    appState.copyIllustLink(illust)
                } label: {
                    Label(l10n("copy_link", fallback: "复制链接"), systemImage: "link")
                }
                Divider()
                Button {
                    appState.openArtist(userId: artistId, name: illust.user.name)
                } label: {
                    Label(l10n("artist_profile", fallback: "查看画师主页"), systemImage: "person.crop.circle")
                }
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
                        .font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                }
                Text(
                    entry.isFollowed
                        ? l10n("followed", fallback: "已关注")
                        : l10n("follow", fallback: "关注")
                )
                .font(.caption.weight(.semibold))
            }
            .foregroundStyle(entry.isFollowed ? Color.primary : Color.white)
            .padding(.horizontal, MacLayoutTokens.followHorizontalPadding)
            .padding(.vertical, MacLayoutTokens.followVerticalPadding)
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
        VStack(spacing: 14) {
            Image(systemName: "person.2.circle").font(.system(size: 38)).foregroundStyle(.secondary)
            Text(l10n("login_required_following", fallback: "登录 Pixiv 账号以查看关注画师"))
                .font(.subheadline).foregroundStyle(.secondary)
            Button { appState.startOAuthLogin() } label: {
                Label(l10n("quick_view_login_button", fallback: "登录 Pixiv"), systemImage: "person.crop.circle.badge.plus")
            }
            .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyPlaceholder: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "person.2").font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light)).foregroundStyle(.secondary)
            Text(l10n("empty_state_meow", fallback: "这里什么也没有喵")).font(.subheadline).foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorPlaceholder(_ message: String) -> some View {
        VStack(spacing: MacLayoutTokens.statusErrorSpacing) {
            Spacer()
            Image(systemName: "exclamationmark.triangle").font(.system(size: MacLayoutTokens.statusErrorIconSize)).foregroundStyle(.secondary)
            Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: MacLayoutTokens.statusErrorMessageMaxWidth)
            Button(l10n("retry", fallback: "重试")) { fetchFollowing(reset: true) }.buttonStyle(.glass)
            Spacer()
        }
        .padding(MacLayoutTokens.statusErrorPadding).frame(maxWidth: .infinity, maxHeight: .infinity)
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
        let rt = appState.runtime
        let language = lang
        Task { @MainActor in
            defer { pendingUserIds.remove(userId) }
            do {
                if targetFollow {
                    try await rt.api.postFollowUser(userId: userId, restrict: targetRestrict)
                } else {
                    try await rt.api.postUnfollowUser(userId: userId)
                }
                if let idx = entries.firstIndex(where: { $0.id == userId }) {
                    entries[idx].isFollowed = targetFollow
                }
                let toast: String
                if !targetFollow {
                    toast = PixAPL10n.text("unfollowed", language: language, fallback: "已取消关注")
                } else if targetRestrict == "private" {
                    toast = PixAPL10n.text("followed_private", language: language, fallback: "已悄悄关注")
                } else {
                    toast = PixAPL10n.text("followed", language: language, fallback: "已关注")
                }
                appState.showToast(toast)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func l10n(_ key: String, fallback: String) -> String {
        PixAPL10n.text(key, language: lang, fallback: fallback)
    }
}
