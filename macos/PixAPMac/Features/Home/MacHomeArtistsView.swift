import AppKit
import PixAPCore
import SwiftUI

/// Native macOS 26 Infuse-style Artist Recommendations page for Home → 画师.
/// Each artist occupies one clean row with a 52pt avatar, 2-line header, inline `>` & Follow
/// controls placed directly next to the artist name, and a borderless `MacInfuseArtworkShelf`.
// 用户决策：首页「画师」Tab 采用 Infuse 风格无外框横滑栏，一位画师占一行，卡片不重复显示画师名且无多余作品数徽标。
struct MacHomeArtistsView: View {
    @EnvironmentObject private var appState: MacAppState
    @Environment(\.colorScheme) private var colorScheme

    private struct ArtistRow: Identifiable, Equatable {
        var id: Int { user.id }
        var user: PixivUser
        var illusts: [PixivIllust]

        var subtitle: String {
            if let bio = user.comment?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                return bio
                    .replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ")
            }
            let account = user.account.trimmingCharacters(in: .whitespacesAndNewlines)
            return account.isEmpty ? "ID \(user.id)" : "@\(account)"
        }
    }

    @State private var rows: [ArtistRow] = []
    @State private var expandedIllustsByUser: [Int: [PixivIllust]] = [:]
    @State private var loadingUsers: Set<Int> = []
    @State private var nextURL: String?
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var fetchGeneration = 0
    @State private var fetchTask: Task<Void, Never>?
    @State private var followPendingUserIds: Set<Int> = []

    private static let maxExpandedWorksPerArtist = 12

    private var lang: AppLanguage {
        _ = appState.settingsRevision
        return appState.language
    }

    // 用户决策：深色模式默认 OLED 纯黑（#000000），不做独立 AMOLED 开关。
    private var canvasBackground: Color {
        colorScheme == .dark ? Color.black : Color(nsColor: .windowBackgroundColor)
    }

    var body: some View {
        Group {
            if rows.isEmpty && isLoading {
                VStack { Spacer(); ProgressView(); Spacer() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage, rows.isEmpty {
                errorStateView(errorMessage)
            } else if rows.isEmpty {
                emptyStateView
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        ForEach(rows) { row in
                            artistRowView(row)
                                .onAppear {
                                    if row.id == rows.last?.id,
                                       let nextURL, !nextURL.isEmpty,
                                       !isLoading, !isLoadingMore {
                                        loadArtists(reset: false)
                                    }
                                }
                        }

                        if isLoadingMore {
                            HStack {
                                Spacer()
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.vertical, 12)
                                Spacer()
                            }
                        }
                    }
                    .padding(.vertical, 18)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvasBackground)
        .onAppear {
            if rows.isEmpty && !isLoading {
                loadArtists(reset: true)
            }
        }
        .onDisappear {
            fetchTask?.cancel()
            fetchTask = nil
        }
        .onChange(of: appState.refreshRevision) { _, _ in
            loadArtists(reset: true)
        }
        .onChange(of: appState.settingsRevision) { _, _ in
            refilterExistingRows()
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapAccountDidChange)) { _ in
            loadArtists(reset: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pixapMuteDidChange)) { _ in
            refilterExistingRows()
        }
    }

    // MARK: - Artist Row

    private func artistRowView(_ row: ArtistRow) -> some View {
        let isFollowed = row.user.isFollowed == true
        let isBusy = followPendingUserIds.contains(row.user.id)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                Button {
                    appState.openArtist(userId: row.user.id, name: row.user.name)
                } label: {
                    MacAsyncImageView(
                        urlString: row.user.profileImageUrls.medium,
                        maxPixelSize: 160,
                        contentMode: .fill
                    )
                    .frame(width: 52, height: 52)
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    // Inline artist name, `>` chevron, and Follow button right next to the name.
                    HStack(alignment: .center, spacing: 8) {
                        Button {
                            appState.openArtist(userId: row.user.id, name: row.user.name)
                        } label: {
                            HStack(spacing: 4) {
                                Text(row.user.name)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        followControl(for: row.user, isFollowed: isFollowed, isBusy: isBusy)

                        Spacer(minLength: 0)
                    }

                    Text(row.subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, MacLayoutTokens.pageSideInset)

            MacInfuseArtworkShelf(
                illusts: expandedIllustsByUser[row.user.id] ?? row.illusts,
                showAuthor: false,
                onAction: { action in
                    handleArtworkAction(action, rowUserId: row.user.id)
                }
            )
        }
        .task(id: "\(fetchGeneration)-\(row.user.id)") {
            await expandArtistIllustsIfNeeded(for: row)
        }
    }

    private func followControl(for user: PixivUser, isFollowed: Bool, isBusy: Bool) -> some View {
        Button {
            toggleFollow(user: user, forcePrivate: nil)
        } label: {
            HStack(spacing: 4) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: isFollowed ? "checkmark" : "plus")
                        .font(.system(size: MacLayoutTokens.followIconSize, weight: .bold))
                }
                Text(
                    isFollowed
                        ? PixAPL10n.text("followed", language: lang, fallback: "已关注")
                        : PixAPL10n.text("follow", language: lang, fallback: "关注")
                )
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            }
            .foregroundStyle(isFollowed ? Color.primary : Color.white)
            .padding(.horizontal, MacLayoutTokens.followHorizontalPadding)
            .padding(.vertical, MacLayoutTokens.followVerticalPadding)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .glassEffect(
            isFollowed ? .regular.interactive() : .regular.tint(Color.accentColor).interactive(),
            in: .capsule
        )
        .contextMenu {
            if isFollowed {
                Button(role: .destructive) {
                    toggleFollow(user: user, forcePrivate: nil)
                } label: {
                    Label(PixAPL10n.text("unfollow", language: lang, fallback: "取消关注"), systemImage: "person.badge.minus")
                }
            } else {
                Button {
                    toggleFollow(user: user, forcePrivate: false)
                } label: {
                    Label(PixAPL10n.text("follow_public", language: lang, fallback: "公开关注"), systemImage: "person.badge.plus")
                }
            }
            Button {
                toggleFollow(user: user, forcePrivate: true)
            } label: {
                Label(PixAPL10n.text("follow_private", language: lang, fallback: "悄悄关注"), systemImage: "eye.slash")
            }
            Divider()
            Button {
                appState.openArtist(userId: user.id, name: user.name)
            } label: {
                Label(PixAPL10n.text("artist_profile", language: lang, fallback: "查看画师主页"), systemImage: "person.crop.circle")
            }
            Button(role: .destructive) {
                appState.muteUser(userId: user.id, name: user.name)
                withAnimation(.easeInOut(duration: 0.2)) {
                    rows.removeAll { $0.user.id == user.id }
                    expandedIllustsByUser.removeValue(forKey: user.id)
                }
            } label: {
                Label(PixAPL10n.text("mute_user", language: lang, fallback: "屏蔽该画师"), systemImage: "nosign")
            }
        }
    }

    // MARK: - Empty & Error States

    private var emptyStateView: some View {
        VStack(spacing: MacLayoutTokens.statusEmptySpacing) {
            Spacer()
            Image(systemName: "person.2")
                .font(.system(size: MacLayoutTokens.statusEmptyIconSize, weight: .light))
                .foregroundStyle(.secondary)
            Text(PixAPL10n.text("empty_state_generic", language: lang, fallback: "这里什么也没有喵"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(PixAPL10n.text("refresh", language: lang, fallback: "刷新")) {
                loadArtists(reset: true)
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorStateView(_ message: String) -> some View {
        VStack(spacing: MacLayoutTokens.statusErrorSpacing) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: MacLayoutTokens.statusErrorIconSize))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: MacLayoutTokens.statusErrorMessageMaxWidth)
            Button(PixAPL10n.text("retry", language: lang, fallback: "重试")) {
                loadArtists(reset: true)
            }
            .buttonStyle(.glass)
            Spacer()
        }
        .padding(MacLayoutTokens.statusErrorPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Data Loading & Actions

    private func loadArtists(reset: Bool) {
        if reset {
            fetchTask?.cancel()
            fetchGeneration &+= 1
            expandedIllustsByUser.removeAll()
            loadingUsers.removeAll()
            isLoading = true
            isLoadingMore = false
            errorMessage = nil
        } else {
            guard !isLoading, !isLoadingMore, let cursor = nextURL, !cursor.isEmpty else { return }
            isLoadingMore = true
        }

        let gen = fetchGeneration
        let cursor = reset ? nil : nextURL
        let runtime = appState.runtime

        fetchTask = Task { @MainActor in
            do {
                let response = try await runtime.api.getUserRecommended(nextURL: cursor)
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                let filterSnapshot = await runtime.makeMuteFilterSnapshot()
                guard !Task.isCancelled, gen == fetchGeneration else { return }

                let mapped: [ArtistRow] = response.userPreviews.compactMap { preview in
                    guard !preview.isMuted, !filterSnapshot.isUserMuted(userId: preview.user.id) else {
                        return nil
                    }
                    let visibleIllusts = filterSnapshot.filterMuted(preview.illusts, allowAI: false)
                    guard !visibleIllusts.isEmpty else { return nil }
                    return ArtistRow(user: preview.user, illusts: visibleIllusts)
                }

                isLoading = false
                isLoadingMore = false
                nextURL = response.nextUrl
                if reset {
                    rows = mapped
                } else {
                    let existingIds = Set(rows.map(\.id))
                    rows.append(contentsOf: mapped.filter { !existingIds.contains($0.id) })
                }
            } catch {
                guard !Task.isCancelled, gen == fetchGeneration else { return }
                isLoading = false
                isLoadingMore = false
                if rows.isEmpty {
                    errorMessage = error.localizedDescription
                } else {
                    appState.showToast(error.localizedDescription, isError: true)
                }
            }
        }
    }

    /// Lazily expands each recommended artist's 3 preview works into up to 12 latest illustrations.
    private func expandArtistIllustsIfNeeded(for row: ArtistRow) async {
        let userId = row.user.id
        guard userId > 0,
              expandedIllustsByUser[userId] == nil,
              !loadingUsers.contains(userId) else {
            return
        }

        let gen = fetchGeneration
        let runtime = appState.runtime
        loadingUsers.insert(userId)
        defer { loadingUsers.remove(userId) }

        do {
            let response = try await runtime.api.getUserIllusts(userId: userId, type: "illust")
            guard !Task.isCancelled, gen == fetchGeneration else { return }
            let filterSnapshot = await runtime.makeMuteFilterSnapshot()
            guard !Task.isCancelled, gen == fetchGeneration else { return }

            let visibleFetched = filterSnapshot.filterMuted(response.illusts, allowAI: false)
            var merged: [PixivIllust] = []
            var seenIds = Set<Int>()
            for item in row.illusts + visibleFetched {
                if seenIds.insert(item.id).inserted {
                    merged.append(item)
                    if merged.count >= Self.maxExpandedWorksPerArtist { break }
                }
            }
            if !merged.isEmpty {
                expandedIllustsByUser[userId] = merged
            }
        } catch is CancellationError {
            return
        } catch {
            guard gen == fetchGeneration else { return }
            expandedIllustsByUser[userId] = row.illusts
        }
    }

    private func refilterExistingRows() {
        guard !rows.isEmpty else { return }
        let runtime = appState.runtime
        Task { @MainActor in
            let filterSnapshot = await runtime.makeMuteFilterSnapshot()
            let updated: [ArtistRow] = rows.compactMap { row in
                guard !filterSnapshot.isUserMuted(userId: row.user.id) else { return nil }
                let visible = filterSnapshot.filterMuted(row.illusts, allowAI: false)
                guard !visible.isEmpty else { return nil }
                return ArtistRow(user: row.user, illusts: visible)
            }
            if updated != rows {
                rows = updated
            }
            var updatedExpanded: [Int: [PixivIllust]] = [:]
            for (uid, items) in expandedIllustsByUser where !filterSnapshot.isUserMuted(userId: uid) {
                let visible = filterSnapshot.filterMuted(items, allowAI: false)
                if !visible.isEmpty {
                    updatedExpanded[uid] = visible
                }
            }
            if updatedExpanded != expandedIllustsByUser {
                expandedIllustsByUser = updatedExpanded
            }
        }
    }

    private func toggleFollow(user: PixivUser, forcePrivate: Bool?) {
        guard !followPendingUserIds.contains(user.id) else { return }
        let currentlyFollowed = user.isFollowed == true
        let targetFollow: Bool
        let restrict: String
        if let forcePrivate {
            targetFollow = true
            restrict = forcePrivate ? "private" : "public"
        } else {
            targetFollow = !currentlyFollowed
            restrict = "public"
        }

        followPendingUserIds.insert(user.id)
        let runtime = appState.runtime
        let language = lang
        Task { @MainActor in
            defer { followPendingUserIds.remove(user.id) }
            do {
                if targetFollow {
                    try await runtime.api.postFollowUser(userId: user.id, restrict: restrict)
                } else {
                    try await runtime.api.postUnfollowUser(userId: user.id)
                }
                for idx in rows.indices where rows[idx].user.id == user.id {
                    rows[idx].user.isFollowed = targetFollow
                }
                let msg: String
                if !targetFollow {
                    msg = PixAPL10n.text("unfollowed", language: language, fallback: "已取消关注")
                } else if restrict == "private" {
                    msg = PixAPL10n.text("followed_private", language: language, fallback: "已悄悄关注")
                } else {
                    msg = PixAPL10n.text("followed", language: language, fallback: "已关注")
                }
                appState.showToast(msg)
            } catch {
                appState.showToast(error.localizedDescription, isError: true)
            }
        }
    }

    private func handleArtworkAction(_ action: MacArtworkCardAction, rowUserId: Int) {
        appState.handleArtworkAction(
            action,
            onBookmarkChanged: { illustId, bookmarked in
                for rowIdx in rows.indices {
                    for artIdx in rows[rowIdx].illusts.indices where rows[rowIdx].illusts[artIdx].id == illustId {
                        rows[rowIdx].illusts[artIdx].isBookmarked = bookmarked
                    }
                }
                for (uid, items) in expandedIllustsByUser {
                    var mutable = items
                    var changed = false
                    for idx in mutable.indices where mutable[idx].id == illustId {
                        mutable[idx].isBookmarked = bookmarked
                        changed = true
                    }
                    if changed { expandedIllustsByUser[uid] = mutable }
                }
            },
            onMuted: { mutedId in
                withAnimation(.easeInOut(duration: 0.2)) {
                    if mutedId == rowUserId {
                        rows.removeAll { $0.user.id == rowUserId }
                        expandedIllustsByUser.removeValue(forKey: rowUserId)
                    } else {
                        for rowIdx in rows.indices {
                            rows[rowIdx].illusts.removeAll { $0.id == mutedId }
                        }
                        rows.removeAll { $0.illusts.isEmpty }
                        for uid in Array(expandedIllustsByUser.keys) {
                            expandedIllustsByUser[uid]?.removeAll { $0.id == mutedId }
                            if expandedIllustsByUser[uid]?.isEmpty == true {
                                expandedIllustsByUser.removeValue(forKey: uid)
                            }
                        }
                    }
                }
            }
        )
    }
}
